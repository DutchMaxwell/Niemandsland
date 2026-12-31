//! A regiment's block that is set down before the attack (army books v3.6.1: Ethereal, Teleport) is asked at its end what a walk of it is
//! asked (AoF: Regiments Advanced Rules v3.6.1, General Movement): on no other unit, an inch from it, every base on the table and on
//! ground that bears it. The unit it charges may be touched, never stood upon.
use super::charge_reach::{put, BASE_M};
use super::front_rows_strike::fight;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;
use crate::regiment_move::{check, Mode, Pose};
use crate::terrain::Terrain;
use crate::unit::{TeleportSpec, UnitStatic};

/// The depth and half the width of a block of ten, five wide, in inches.
const DEEP: f64 = 2.0 * BASE_M / IN2M;
const HALF: f64 = 2.5 * BASE_M / IN2M;

/// The placed block of ten at the middle of the table, facing +x, and unit 1, a rank of five, `gap` inches ahead of where six inches on the
/// block's front would stand. It turns `deg` against it.
fn table(gap: f64, deg: f64, friend: bool, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = fight("aofr", 10);
    let r = &*st.roster;
    let index = r.keys.iter().cloned().zip(0..).collect();
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index, profile: r.profile.clone() });
    put(&mut st, 0, 10, 5, [0.0, 0.0], 90.0);
    let (s, c) = (deg.to_radians().sin().abs(), deg.to_radians().cos().abs());
    let reach = HALF * s + BASE_M / 2.0 / IN2M * c; // how far unit 1 reaches back towards the block
    put(&mut st, 1, 5, 5, [6.0 + DEEP / 2.0 + gap + reach, 0.0], 270.0 + deg);
    if friend { st.player[1] = st.player[0]; }
    statics[0].teleport = Some(TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// The placement of `kind` that takes the block `d` inches on: where its middle ends, in inches from where it stood, and the log.
fn set_down((st, statics): &(State, Vec<UnitStatic>), kind: i64, d: [f64; 2], board: &Terrain, epoch: u32) -> ([f64; 2], Vec<String>) {
    let middle = |st: &State| { let c = geom::centre(&st.positions[0]); [f64::from(c[0]) / IN2M, f64::from(c[2]) / IN2M] };
    let (mut next, mut act, at) = (st.clone(), buff_action(None), middle(st));
    (act.kind, act.teleport) = (kind, Some([(at[0] + d[0]) * IN2M, (at[1] + d[1]) * IN2M]));
    if kind == CHARGE { act.charge = Some(st.key(1).to_string()); }
    let (mut tray, mut shot) = (Tray::seeded(1), ShootResult::default());
    teleport_beat(statics, &mut next, 0, &act, Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() }, Some(&mut (&mut tray, &mut shot)), Cover::Board(board));
    let end = middle(&next);
    ([end[0] - at[0], end[1] - at[1]].map(|v| (v * 100.0).round() / 100.0 + 0.0), shot.log)
}

/// Friend and enemy, straight and turned: the inch counts between the bases, and nobody is stood upon. A walk to the same end is refused for
/// the same reason, word for word.
#[test]
fn a_placed_block_keeps_its_inch_like_a_walk() {
    let board = small_board();
    for (deg, friend) in [(0.0, true), (0.0, false), (30.0, false)] {
        for (gap, why) in [(1.1, None), (0.9, Some("ends 0.90\" from")), (0.1, Some("ends 0.10\" from")), (-0.3, Some("the block would end on"))] {
            let on = table(gap, deg, friend, NEW);
            let (went, log) = set_down(&on, HOLD, [6.0, 0.0], &board, NEW);
            assert_eq!(went[0], if why.is_none() { 6.0 } else { 0.0 }, "{deg} {friend} {gap}: {log:?}");
            let b = crate::regiment::block(&on.0, 0).unwrap();
            let end = Pose { centre: [b.centre[0] + 6.0 * IN2M, b.centre[1], b.centre[2]], facing_rad: b.facing_rad };
            let walk = check(&on.0, 0, "x", end, Mode::Advance, 6.0);
            let Some(why) = why else { assert!(walk.is_ok(), "{walk:?}"); continue };
            let said = walk.unwrap_err();
            assert!(said.starts_with(&format!("x: {why}")), "{said}");
            assert_eq!(log, [format!("a: Ethereal keeps its position - {}", &said[3..])]);
        }
    }
    // one epoch below nobody asked
    assert_eq!(set_down(&table(-0.3, 0.0, false, NEW - 1), HOLD, [6.0, 0.0], &board, NEW - 1).0, [6.0, 0.0]);
}

/// The unit it charges may be touched, and only that one.
#[test]
fn a_charge_waives_the_inch_to_its_target_alone() {
    let board = small_board();
    let lands = |st: (State, Vec<UnitStatic>)| set_down(&st, CHARGE, [6.0, 0.0], &board, NEW).0[0] > 0.0;
    assert_eq!([0.5, 0.0, -0.3].map(|gap| lands(table(gap, 0.0, false, NEW))), [true, true, false]);
    let mut beside = table(0.5, 0.0, false, NEW);
    put(&mut beside.0, 3, 5, 5, [6.0, HALF + 0.5 + BASE_M / 2.0 / IN2M], 0.0);
    Rc::make_mut(&mut beside.0.radii)[3] = vec![BASE_M / 2.0; 5];
    beside.0.wounds[3] = vec![1; 5];
    assert!(!lands(beside), "another unit half an inch beside the landing");
}

/// A block that stands too close already may be set down where it comes no closer.
#[test]
fn a_block_too_close_already_may_step_away() {
    let board = small_board();
    let on = table(-5.5, 0.0, false, NEW); // half an inch before its front
    assert_eq!([[-2.0, 0.0], [0.0, 0.5], [0.3, 0.0]].map(|d| set_down(&on, HOLD, d, &board, NEW).0), [[-2.0, 0.0], [0.0, 0.5], [0.0, 0.0]]);
}

/// Every base stays on the table, the corners of a turned block too, and no base rests on a container.
#[test]
fn a_placed_block_stays_on_the_table_and_on_ground_that_bears_it() {
    let board = small_board();
    let half = board.board_in()[0] / 2.0;
    let mut on = table(20.0, 0.0, false, NEW);
    (on.0.alive[1], on.0.positions[1], on.0.wounds[1]) = (0, Vec::new(), Vec::new());
    // straight, and turned by 45 degrees with a corner ahead: it leaves the table before a round base in its place would
    for (deg, ahead) in [(90.0, DEEP / 2.0), (45.0, (DEEP / 2.0 + HALF) * std::f64::consts::FRAC_1_SQRT_2)] {
        put(&mut on.0, 0, 10, 5, [half - 5.0 - ahead, 0.0], deg);
        let far = [4.9, 5.1].map(|d| set_down(&on, HOLD, [d, 0.0], &board, NEW));
        assert_eq!((far[0].0, far[1].0), ([4.9, 0.0], [0.0, 0.0]), "{deg} degrees");
        assert_eq!(far[1].1, ["a: Ethereal keeps its position - no part of a model may ever leave the table"]);
    }
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let cells = (4..20).map(|z| [18.0, f64::from(z), f64::from(crate::terrain::CONTAINER)]).collect();
    let yard = Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    let edge = (0..400).map(|k| f64::from(k) * 0.05).find(|x| yard.type_at([(x * IN2M) as f32, 0.0, 0.0]) == crate::terrain::CONTAINER).expect("a container ahead");
    put(&mut on.0, 0, 10, 5, [edge - 3.0 - DEEP / 2.0, 0.0], 90.0);
    let near = [2.9, 3.4].map(|d| set_down(&on, HOLD, [d, 0.0], &yard, NEW));
    assert_eq!((near[0].0, near[1].0), ([2.9, 0.0], [0.0, 0.0]), "{near:?}");
    assert_eq!(near[1].1, ["a: Ethereal keeps its position - a model would stand on impassable terrain or on a wall"]);
}

/// The computer's deployment can leave a block over the table edge or on another unit. Holding there moves
/// nothing, so the place is not judged as the end of a move: the activation and its volley go through.
#[test]
fn a_block_that_stays_where_it_stands_may_hold_there() {
    use crate::activation::{check_move, BlockPose, Check, Drop};
    let board = crate::mv::step::tests::board(vec![]);
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let judge = |(st, statics): &(State, Vec<UnitStatic>), mode: i64, aside_in: f64, out_in: f64| {
        let pose = st.regiment[0].unwrap();
        let d = [pose.facing_rad.cos() * aside_in * IN2M, -pose.facing_rad.sin() * aside_in * IN2M];
        let shift = |p: [f64; 3]| [p[0] + d[0], p[1], p[2] + d[1]];
        let at = Some(BlockPose { anchor: shift(pose.anchor), facing_rad: pose.facing_rad, ranks: None, walk: None });
        let way = |p: &[f64; 3]| vec![[p[0], p[2]], [p[0] + out_in * IN2M, p[2]], [p[0], p[2]]];
        let trails = if out_in == 0.0 { vec![] } else { st.positions[0].iter().map(way).collect() };
        let drop = Drop { mode, placed: st.positions[0].iter().map(|&p| shift(p)).collect(), pose: at, trails, ..Default::default() };
        check_move(statics, st, 0, seams, &board, &drop, true)
    };
    let mut over = table(1.1, 0.0, false, NEW);
    put(&mut over.0, 0, 10, 5, [-(36.0 - DEEP / 2.0 + 0.03), 0.0], 90.0); // the rear rank 0.03" past the table's edge
    for (what, on, why) in [("over the edge", over, "leave the table"), ("on another unit", table(-6.3, 0.0, false, NEW), "would end on")] {
        let held = judge(&on, HOLD, 0.0, 0.0);
        assert!(matches!(held, Check::Ok { .. }), "{what}: {held:?}");
        // a way walked out and back ends where it began, and is a move all the same
        let back = judge(&on, HOLD, 0.0, 1.0);
        assert!(matches!(&back, Check::Refused { reason } if reason.contains(why)), "{what}: {back:?}");
        // a block that does move is judged as ever: half an inch to the side it is still there
        let moved = judge(&on, ADVANCE, 0.5, 0.0);
        assert!(matches!(&moved, Check::Refused { reason } if reason.contains(why)), "{what}: {moved:?}");
    }
}

/// The same for a Shaken block: recovering without a turn moves nothing either.
#[test]
fn a_shaken_block_that_does_not_turn_recovers_wherever_it_stands() {
    use crate::activation::{check_move, step_activation, ActStep, BlockPose, Check, Drop, Input};
    let board = crate::mv::step::tests::board(vec![]);
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let mut over = table(1.1, 0.0, false, NEW);
    put(&mut over.0, 0, 10, 5, [-(36.0 - DEEP / 2.0 + 0.03), 0.0], 90.0);
    for (what, (mut st, statics)) in [("over the edge", over), ("on another unit", table(-6.3, 0.0, false, NEW))] {
        st.shaken[0] = true;
        let pose = st.regiment[0].unwrap();
        let judge = |deg: f64| {
            let at = Some(BlockPose { anchor: pose.anchor, facing_rad: pose.facing_rad + deg.to_radians(), ranks: None, walk: None });
            let b = crate::regiment::block(&st, 0).unwrap();
            let at = at.map(|p| BlockPose { anchor: [b.centre[0] + p.facing_rad.sin() * b.half_extents[1], p.anchor[1], b.centre[2] + p.facing_rad.cos() * b.half_extents[1]], ..p });
            check_move(&statics, &st, 0, seams, &board, &Drop { mode: HOLD, pose: at, ..Default::default() }, true)
        };
        assert!(matches!(judge(0.0), Check::Ok { .. }), "{what}: {:?}", judge(0.0));
        let turned = judge(10.0);
        assert!(matches!(turned, Check::Refused { .. }), "{what}: a turn is judged as ever: {turned:?}");
        // the step itself: dropped where it stands it stays idle, walked an inch and back it does not
        let step = |out_in: f64| {
            let b = crate::regiment::block(&st, 0).unwrap();
            let anchor = [b.centre[0] + pose.facing_rad.sin() * b.half_extents[1], pose.anchor[1], b.centre[2] + pose.facing_rad.cos() * b.half_extents[1]];
            let at = st.positions[0].clone();
            let trails = at.iter().map(|p| if out_in == 0.0 { vec![] } else { vec![[p[0], p[2]], [p[0] + out_in * IN2M, p[2]], [p[0], p[2]]] }).collect();
            let pose = Some(BlockPose { anchor, facing_rad: pose.facing_rad, ranks: None, walk: None });
            let t = [Input::Begin, Input::Placed { at, trails, pose, free: false },
                Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
            step_activation(&statics, &st, "a", &board, seams, &t, true)
        };
        assert!(matches!(step(0.0), ActStep::Done { .. }), "{what}: dropped where it stands");
        assert!(matches!(step(1.0), ActStep::Refused { ref reason, .. } if reason.contains("idle")), "{what}: walked out and back");
    }
}
