//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN`: the closing turn and slide of a block's charge are moves as ruled (AoF: Regiments
//! Advanced Rules v3.6.1, Charge Moves, Pivoting and Terrain). A turn may cross units and terrain, never the table edge; a
//! slide crosses no wall, no building and no unit; one member in Difficult terrain holds the whole unit to 6". Inches;
//! 25 mm bases, five wide, the target faces +z unless a case moves it.
use super::block_move::piece_board;
use super::charge_ground::{charge, holding, EDGE_IN};
use super::charge_reach::{facing_off, put, BASE_IN, BASE_M};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;
use crate::io::Seams;
use crate::mv::step::Landing;
use crate::regiment_move::{check, Mode, Pose};
use crate::regiment_terrain::{block_terrain, may_stand};
use crate::terrain::{Terrain, DANGEROUS, FOREST};

fn metres(wall: [[f64; 2]; 2]) -> Terrain {
    piece_board(0, &[], &[wall.map(|p| p.map(|v| v * IN2M))], &[])
}

fn mean(points: &[[f64; 2]]) -> [f64; 2] {
    points.iter().fold([0.0, 0.0], |m, p| [m[0] + p[0] / points.len() as f64, m[1] + p[1] / points.len() as f64])
}

/// Where the ten charging models stood when the approach ended: the last points of their trails, from the board's middle.
fn approached(land: &Landing) -> [f64; 2] {
    mean(&land.trails.iter().take(10).filter_map(|t| t.last()).map(|p| [f64::from(p[0]) - EDGE_IN, f64::from(p[1]) - EDGE_IN]).collect::<Vec<_>>())
}

/// Whether the closing move of a block from the centre `from` to the poses its models end in (`ends`, turned by `yaw`)
/// meets `wall`: in from the turned place along `ahead` (the charger's facing), then along the contact edge. Measured here,
/// apart from the code under test.
fn closing_meets(from: [f64; 2], ends: &[[f64; 2]], yaw: f64, ahead: f64, wall: [[f64; 2]; 2]) -> bool {
    let (to, half) = (mean(ends), BASE_IN / 2.0 - 0.05);
    let edge = [ahead.cos(), -ahead.sin()];
    let along = (to[0] - from[0]) * edge[0] + (to[1] - from[1]) * edge[1];
    let turned = [to[0] - edge[0] * along, to[1] - edge[1] * along];
    let (s, c) = yaw.sin_cos();
    ends.iter().any(|e| [(from, turned), (turned, to)].iter().any(|&(a, b)| (0..=200).any(|n| {
        let at = [0, 1].map(|i| e[i] - to[i] + a[i] + (b[i] - a[i]) * f64::from(n) / 200.0);
        (0..=16).any(|m| {
            let w = [0, 1].map(|i| wall[0][i] + (wall[1][i] - wall[0][i]) * f64::from(m) / 16.0 - at[i]);
            (w[0] * c - w[1] * s).abs() < half && (w[0] * s + w[1] * c).abs() < half
        })
    })))
}

/// RED: the closing slide started inside a wall beside the approach and walked out of it.
#[test]
fn the_closing_slide_never_starts_inside_a_wall() {
    let mut st = facing_off(10, 10, 5, [0.0, 6.0], 190.0);
    put(&mut st, 1, 10, 5, [1.0, 0.0], 0.0);
    let wall = [[-3.0, 1.05], [-3.0, 1.6]];
    let land = charge(&st, &metres(wall)).unwrap();
    let hit = land.hit.unwrap();
    assert_eq!(hit.target, None);
    let yaw = land.pose.unwrap().1.facing_rad;
    let ends: Vec<[f64; 2]> = land.end.iter().take(10).map(|p| [f64::from(p[0]) / IN2M, f64::from(p[2]) / IN2M]).collect();
    assert!(!closing_meets(approached(&land), &ends, yaw, yaw, wall), "slid through the wall: {:?} to {ends:?}", approached(&land));
}

/// RED: a target that shows its flank slid along the charger's front straight through a wall; its travel was read across
/// the contact edge. Without the wall it turns as before.
#[test]
fn a_target_showing_its_flank_never_slides_through_a_wall() {
    let mut st = facing_off(10, 10, 5, [8.0, -1.0], 270.0);
    put(&mut st, 2, 1, 1, [3.0, 2.5], 0.0);
    put(&mut st, 3, 1, 1, [3.0, -2.5], 0.0);
    let turned = |t: &Terrain| {
        let land = charge(&st, t).unwrap();
        let to = land.hit.and_then(|h| h.target);
        to.map(|to| (to, land.pose.unwrap().1.facing_rad))
    };
    assert!(turned(&piece_board(0, &[], &[], &[])).is_some(), "on open ground the target turns");
    let wall = [[-1.5, 1.5], [-1.1, 1.5]];
    if let Some((to, ahead)) = turned(&metres(wall)) {
        let after = crate::regiment_move::stood(&st, 1, to).unwrap();
        let ends: Vec<[f64; 2]> = after.positions[1].iter().map(|p| [p[0] / IN2M, p[2] / IN2M]).collect();
        assert!(!closing_meets([0.0, 0.0], &ends, to.facing_rad, ahead, wall), "the target slid through the wall to {ends:?}");
    }
}

/// RED: the first way ended where a wall stub keeps the block from closing up; another way ends on the near side of it.
/// The charger takes that one, the target stays.
#[test]
fn another_way_is_taken_before_the_charger_settles_for_less_contact() {
    let st = facing_off(10, 10, 5, [4.5, 8.0], 180.0);
    let land = charge(&st, &metres([[1.9, 1.0], [1.9, 2.0]])).unwrap();
    assert_eq!(land.hit.map(|h| h.target), Some(None));
    let touching = land.end.iter().take(5).filter(|p| (f64::from(p[0]) / IN2M).abs() < 2.5 * BASE_IN + BASE_IN / 2.0 - 0.01).count();
    assert_eq!(touching, 5, "{:?}", land.end);
}

fn with_hero(gap: f64) -> State {
    let z = gap + 2.0 * BASE_IN;
    let mut st = facing_off(10, 10, 5, [0.0, z], 180.0);
    put(&mut st, 2, 1, 1, [3.2, z - BASE_IN / 2.0], 180.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    st
}

/// RED: only the Hero beside the block walks through Difficult ground; the whole unit is held to 6". Forest stands on
/// both sides of a 6" lane, so no way keeps all of them out of it.
#[test]
fn a_hero_beside_the_block_in_difficult_ground_holds_the_unit_to_six_inches() {
    let lanes: Vec<[f64; 2]> = [10.0, 13.0].iter().flat_map(|&i| [12.0, 13.0, 14.0].map(|j| [i, j])).collect();
    let t = piece_board(FOREST, &lanes, &[], &[]);
    // a free pivot swings a corner up to 2" ahead, so 10" of gap stay longer than 6" whatever way is taken
    let why = charge(&with_hero(10.0), &t).unwrap_err();
    assert!(why.contains("Difficult terrain"), "{why}");
    assert!(charge(&with_hero(5.0), &t).is_ok());
}

/// A charger 3" left of its target closes up by sliding to the right; the ground of kind `kind` lies from x = 6" on.
fn slides_right_onto(kind: i32, gap: f64) -> Landing {
    let mut st = facing_off(10, 10, 5, [1.5, gap + 2.0 * BASE_IN], 180.0);
    put(&mut st, 1, 10, 5, [4.5, 0.0], 0.0);
    charge(&st, &piece_board(kind, &[[14.0, 12.0], [14.0, 13.0]], &[], &[])).unwrap()
}

fn right_edge(land: &Landing) -> f64 {
    land.end.iter().map(|p| f64::from(p[0]) / IN2M + BASE_IN / 2.0).fold(f64::NEG_INFINITY, f64::max)
}

/// RED: Difficult ground reached only by the slide. After a way of more than 6" the slide stops in front of it and the
/// charge stands; after a shorter way it goes in.
#[test]
fn a_long_charge_does_not_slide_into_difficult_ground() {
    let long = slides_right_onto(FOREST, 8.0);
    assert!(long.hit.is_some(), "the charge does not fail over its slide");
    assert!(right_edge(&long) <= 6.03, "the right end stands at {}", right_edge(&long));
    assert!(right_edge(&slides_right_onto(FOREST, 5.0)) > 6.5);
}

/// RED: Dangerous ground touched by the slide counts for the unit's test, like the way before it.
#[test]
fn dangerous_ground_under_the_slide_is_tested() {
    let land = slides_right_onto(DANGEROUS, 5.0);
    assert!(right_edge(&land) > 6.5);
    assert!(land.dangerous.iter().any(|&d| d), "{:?}", land.dangerous);
}

/// RED: 2.5" from the edge a block of five by two fits both ways round a quarter turn, and its corner reaches 2.65"
/// during it.
#[test]
fn a_pivot_never_swings_a_corner_over_the_table_edge() {
    let at = |x: f64| {
        let mut st = facing_off(10, 10, 5, [x, 0.0], 0.0);
        put(&mut st, 1, 10, 5, [0.0, -12.0], 0.0);
        st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
        let to = Pose { centre: [x * IN2M, 0.0, 0.0], facing_rad: 90.0_f64.to_radians() };
        let mv = check(&st, 0, "a", to, Mode::Advance, 6.0).unwrap();
        block_terrain(&st, 0, "a", Seams { rules_epoch: NEW, ..Seams::default() }, &piece_board(0, &[], &[], &[]), &mv, 0.0).map(|_| ())
    };
    assert!(at(21.0).is_ok(), "{:?}", at(21.0));
    let why = at(21.5).unwrap_err();
    assert!(why.contains("leave the table"), "{why}");
}

/// RED: a base turned by 45 degrees reaches into a building with its corner only; the circle test stays clear of it.
#[test]
fn a_corner_alone_on_impassable_ground_is_no_place_to_stand() {
    let t = piece_board(0, &[], &[], &[153]);
    let stands = |x: f64| {
        let mut st = facing_off(10, 1, 1, [x, 4.5], 45.0);
        st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
        may_stand(&st, 0, Seams { rules_epoch: NEW, ..Seams::default() }, &t)
    };
    assert!(stands(2.25));
    assert!(!stands(2.4), "the corner is 0.1\" inside the building");
}

/// RED: after its turn the block was read at its old facing, so a corner the turn swings into a building went unseen.
#[test]
fn a_turn_in_place_never_ends_with_a_corner_on_impassable_ground() {
    let turn = |x: f64| {
        let mut st = facing_off(10, 1, 1, [x, 4.5], 0.0);
        st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
        let to = Pose { centre: [x * IN2M, 0.0, 4.5 * IN2M], facing_rad: 45.0_f64.to_radians() };
        let mv = check(&st, 0, "a", to, Mode::Advance, 6.0).unwrap();
        block_terrain(&st, 0, "a", Seams { rules_epoch: NEW, ..Seams::default() }, &piece_board(0, &[], &[], &[153]), &mv, 0.0).map(|_| ())
    };
    assert!(turn(2.25).is_ok(), "{:?}", turn(2.25));
    assert!(turn(2.4).is_err(), "the corner is 0.1\" inside the building");
}

/// RED: the closing is two legs, in to the contact line and along it; Dangerous ground at the bend was missed and ground
/// on the straight line between the ends was tested.
#[test]
fn dangerous_ground_is_read_on_both_legs_of_the_closing() {
    let mut st = facing_off(10, 10, 5, [0.0, 12.0], 180.0);
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    let b = crate::regiment::block(&st, 0).unwrap();
    let at = |x: f64, z: f64| Pose { centre: [x * IN2M, 0.0, z * IN2M], facing_rad: std::f64::consts::PI };
    let start = Pose::from(&b);
    let z = start.centre[2] / IN2M - 3.0;
    let mv = check(&st, 0, "a", at(0.0, z), Mode::Charge, 12.0).unwrap();
    // 4" in to the line, then 8" along it
    let tested = |x: f64, z: f64| {
        let t = super::block_move::dangerous_board([x * IN2M, z * IN2M], [0.3 * IN2M; 2]);
        crate::mv::block::land(&st, &t, 0, &b, &mv, (at(0.0, z - 4.0), at(8.0, z - 4.0)), 12.0, NEW).dangerous.iter().any(|&d| d)
    };
    let bend = z - 4.0;
    assert!(tested(-2.0, bend), "where the leg in ends and the leg along begins");
    assert!(!tested(4.0, z - 2.0), "on the straight line between the ends, off both legs");
}

/// Unit 0 gets Strider, its joined Hero does not.
fn striding(st: &mut State) {
    let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
    let mut strides = list[roster.profile[0]].clone();
    strides.special_rules.push("Strider".into());
    roster.profile[0] = list.len();
    list.push(strides);
    (st.profiles, st.roster) = (Rc::new(crate::state::Profiles { list, index: Default::default() }), Rc::new(roster));
}

/// RED: a unit with Strider was held in front of Difficult ground after a long way, because it had met none before, and
/// went round through it instead. A joined Hero without Strider that would enter it holds the whole unit as before.
#[test]
fn a_strider_slides_into_difficult_ground_after_a_long_way() {
    let land = |strider: bool, hero: bool| {
        let mut st = facing_off(10, 10, 5, [1.5, 8.0 + 2.0 * BASE_IN], 180.0);
        put(&mut st, 1, 10, 5, [4.5, 0.0], 0.0);
        if hero {
            // on the side the slide goes: every base asks its own unit
            put(&mut st, 2, 1, 1, [1.5 + 3.0 * BASE_IN, 8.0 + 1.5 * BASE_IN], 180.0);
            (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
        }
        if strider {
            striding(&mut st);
        }
        charge(&st, &piece_board(FOREST, &[[14.0, 12.0], [14.0, 13.0]], &[], &[])).unwrap()
    };
    let alone = land(true, false);
    let first = &alone.trails[0];
    assert!((first[0][0] - first[first.len() - 1][0]).abs() < 0.05, "straight ahead: {first:?}");
    assert!(right_edge(&alone) > 6.5, "the right end stands at {}", right_edge(&alone));
    let (held, plain) = (land(true, true), land(false, true));
    assert_eq!((&held.end, &held.trails), (&plain.end, &plain.trails));
}

/// RED: the closing's first leg ran from where the charge had begun, straight across the corner the pivot goes round.
#[test]
fn the_closing_starts_where_the_approach_ended() {
    let mut st = facing_off(10, 1, 1, [0.0, 0.0], 0.0);
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    put(&mut st, 1, 10, 5, [20.0, 20.0], 0.0);
    let b = crate::regiment::block(&st, 0).unwrap();
    let at = |x: f64, z: f64| Pose { centre: [x * IN2M, 0.0, z * IN2M], facing_rad: std::f64::consts::FRAC_PI_2 };
    // 4" ahead, a pivot, 4" to the side
    let mv = check(&st, 0, "a", at(4.0, 4.0), Mode::Charge, 12.0).unwrap();
    let tested = |x: f64, z: f64| {
        let t = super::block_move::dangerous_board([x * IN2M, z * IN2M], [0.3 * IN2M; 2]);
        crate::mv::block::land(&st, &t, 0, &b, &mv, (at(4.0, 4.0), at(4.0, 4.25)), 12.0, NEW).dangerous.iter().any(|&d| d)
    };
    assert!(tested(0.0, 2.0), "on the way");
    assert!(!tested(2.0, 2.0), "in the corner the block went round");
}

/// RED: the closing slide asked only the block's own unit. Every base asks its own (ADV p.14, Flying): a walking Hero is
/// not carried into Difficult ground or through a wall by a flying block, and a flying Hero is not held by a walking one.
#[test]
fn every_base_of_the_slide_asks_its_own_unit() {
    let land = |hero_flies: bool, t: &Terrain| {
        let mut st = facing_off(10, 10, 5, [1.5, 10.0 + 2.0 * BASE_IN], 180.0);
        put(&mut st, 1, 10, 5, [4.5, 0.0], 0.0);
        holding(&mut st);
        // the Hero stands right beside the block, on the side the slide goes
        put(&mut st, 2, 1, 1, [1.5 + 3.0 * BASE_IN, 10.0 + 1.5 * BASE_IN], 180.0);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
        flying(&mut st, if hero_flies { 2 } else { 0 });
        charge(&st, t).unwrap()
    };
    let hero_edge = |l: &Landing| f64::from(l.end[10][0]) / IN2M + BASE_IN / 2.0;
    let forest = piece_board(FOREST, &[[14.0, 12.0], [14.0, 13.0]], &[], &[]);
    let wall = metres([[6.0, -1.0], [6.0, 3.0]]);
    let (walking_hero, flying_hero) = (land(false, &forest), land(true, &forest));
    assert!(hero_edge(&walking_hero) <= 6.02, "the Hero on foot in the forest at {}", hero_edge(&walking_hero));
    assert!(hero_edge(&flying_hero) > 6.5, "the flying Hero at {}", hero_edge(&flying_hero));
    // a wall: a flying block passes it, the Hero on foot beside it does not
    let behind = land(false, &wall);
    assert!(hero_edge(&behind) <= 6.02, "the Hero on foot through the wall at {}", hero_edge(&behind));
}

/// Unit `u` gets Flying, the others do not.
pub(super) fn flying(st: &mut State, u: usize) {
    let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
    let mut flies = list[roster.profile[u]].clone();
    flies.special_rules.push("Flying".into());
    roster.profile[u] = list.len();
    list.push(flies);
    (st.profiles, st.roster) = (Rc::new(crate::state::Profiles { list, index: Default::default() }), Rc::new(roster));
}

/// RED: after a loss the landing seated the survivors on fresh places while the move's check left them where they stood,
/// so the two answers differed by half a base. A block's models keep their places when it moves.
#[test]
fn after_a_loss_the_landing_leaves_the_survivors_where_the_check_puts_them() {
    let mut st = facing_off(10, 3, 3, [0.0, 8.0], 180.0);
    st.positions[0].remove(0);
    st.alive[0] = 2;
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    let b = crate::regiment::block(&st, 0).unwrap();
    let to = Pose { centre: [b.centre[0], 0.0, b.centre[2] - 3.0 * IN2M], facing_rad: b.facing_rad };
    let mv = check(&st, 0, "a", to, Mode::Advance, 6.0).unwrap();
    let land = crate::mv::block::land(&st, &metres([[30.0, 0.0], [30.0, 1.0]]), 0, &b, &mv, (mv.path.to, mv.path.to), 6.0, NEW);
    for (end, want) in land.end.iter().zip(&mv.placed) {
        assert!((f64::from(end[0]) - want[0]).hypot(f64::from(end[2]) - want[2]) < 1e-5, "{end:?} against {want:?}");
    }
}
