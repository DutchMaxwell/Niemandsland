//! What each model crosses on its way into base contact (GF / AoF Core Rules v3.6.1 p. 2, Flying and Strider; army books v3.6.1, Traversal):
//! Flying units, walls and terrain, Traversal units, Strider Difficult Terrain. A joined Hero and his squad each by their own rules.
use super::joined_allowance::joined;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::mv::close_route::Toll;
use crate::mv::step::{Landing, Mover};
use crate::terrain::{CellParams, PlainTerrain, Terrain};

/// The rules of the units, and who ignores Difficult Terrain as the table stamps it on every one of them.
fn ruled(st: &mut State, rules: impl Fn(usize, &mut Profile)) {
    let mut list = st.profiles.list.clone();
    list.iter_mut().enumerate().for_each(|(u, p)| rules(u, p));
    st.charge_no_difficult = list.iter().map(|p| crate::unit::charge_ignores_difficult(&p.special_rules)).collect();
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
}

/// Bases of one inch. The mover (`hero`: the joined Hero, else a plain unit's only model) stands three inches before the enemy; a friend's
/// base halfway in the only straight line, on both sides of it no room for a way round within three inches.
fn table(rules: &[&str], hero: bool, epoch: u32) -> State {
    let (squad, own) = if hero { (&[][..], rules) } else { (rules, &[][..]) };
    let (mut st, _) = joined("gf", "robot_legions", squad, own, epoch);
    // the squad of a joined Hero stays beside the line, within an inch of his first place and of his last
    let mover = [0.0, 0.0, 0.0];
    if hero {
        st.positions[1] = vec![mover];
        (st.positions[0], st.alive[0], st.wounds[0]) = (vec![[1.5 * IN2M, 0.0, -1.3 * IN2M]], 1, vec![1]);
    } else {
        (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
        (st.positions[0], st.alive[0], st.wounds[0]) = (vec![mover], 1, vec![1]);
        (st.positions[1], st.alive[1], st.wounds[1]) = (vec![], 0, vec![]);
    }
    (st.positions[2], st.alive[2], st.wounds[2]) = (vec![[4.0 * IN2M, 0.0, 0.0]], 1, vec![1]);
    (st.positions[3], st.alive[3], st.wounds[3]) = (vec![[1.5 * IN2M, 0.0, 0.0]], 1, vec![1]);
    st.radii = Rc::new((0..4).map(|u| vec![0.5 * IN2M; st.positions[u].len()]).collect());
    ruled(&mut st, |_, _| ());
    st
}

fn board(walls: Vec<[[f64; 2]; 2]>, cells: Vec<[f64; 3]>) -> Terrain {
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    Terrain::build(&PlainTerrain { walls, cells, cell_params, ..Default::default() })
}

/// The mover's gap to the enemy after a close-in with three inches for him and none for his squad.
fn closed(st: &State, t: &Terrain, hero: bool, epoch: u32) -> f64 {
    let mut end = st.clone();
    let from: Vec<[f64; 3]> = if hero { st.positions[..2].concat() } else { st.positions[0].clone() };
    crate::mv::step::MoveRules { rules_epoch: epoch }.charge_close_in_from(&mut end, t, 0, 2, from, if hero { vec![0.0, 3.0] } else { vec![3.0] }, 12.0, true, Toll::Free);
    let who = usize::from(hero);
    let friend = |u: usize| geom::edge_gap_in(&end.positions[u], &end.radii[u], &end.positions[3], &end.radii[3], DEFAULT_BASE_RADIUS_M);
    assert!(friend(who) > -0.002, "nobody ends on the friend: {:?}", end.positions[who]);
    geom::edge_gap_in(&end.positions[who], &end.radii[who], &end.positions[2], &end.radii[2], DEFAULT_BASE_RADIUS_M)
}

/// A friend in the way stops a walker. Flying and Traversal go through him, a plain unit and a joined Hero alike; one epoch below nobody did.
#[test]
fn flying_and_traversal_go_through_a_unit() {
    for hero in [false, true] {
        for (rules, through) in [(&[][..], false), (&["Flying"], true), (&["Traversal"], true), (&["Strider"], false)] {
            for (epoch, touches) in [(NEW - 1, false), (NEW, through)] {
                let gap = closed(&table(rules, hero, epoch), &board(vec![], vec![]), hero, epoch);
                assert_eq!(gap <= 0.05, touches, "{rules:?}, Hero {hero}, epoch {epoch}: {gap}");
            }
        }
    }
}

/// A wall stops everybody but Flying, and his squad's Flying carries no Hero across.
#[test]
fn only_his_own_flying_carries_a_model_over_a_wall() {
    let wall = board(vec![[[2.0 * IN2M, -4.0 * IN2M], [2.0 * IN2M, 4.0 * IN2M]]], vec![]);
    for (squad, own, touches) in [(&[][..], &["Flying"][..], true), (&["Flying"], &[], false), (&[], &["Traversal"], false), (&[], &[], false)] {
        let mut st = table(own, true, NEW);
        st.positions[3] = vec![[1.5 * IN2M, 0.0, 20.0 * IN2M]]; // nobody in the way but the wall
        ruled(&mut st, |u, p| if u == 0 { p.special_rules = squad.iter().map(|r| r.to_string()).collect() });
        let gap = closed(&st, &wall, true, NEW);
        assert_eq!(gap <= 0.05, touches, "squad {squad:?}, Hero {own:?}: {gap}");
    }
}

/// A way through a wood is open to Flying and Strider. Everybody else would have to be held to six inches first, his neighbour's rule helps him nothing.
#[test]
fn only_his_own_rule_opens_the_wood() {
    let wood = board(vec![], (5..25).map(|z| [15.0, f64::from(z), f64::from(crate::terrain::FOREST)]).collect());
    for (squad, own, touches) in [(&[][..], &["Strider"][..], true), (&[], &["Flying"], true), (&["Strider"], &[], false), (&["Flying"], &[], false),
        (&[], &["Traversal"], false), (&[], &[], false)] {
        let mut st = table(own, true, NEW);
        st.positions[3] = vec![[1.5 * IN2M, 0.0, 20.0 * IN2M]];
        ruled(&mut st, |u, p| if u == 0 { p.special_rules = squad.iter().map(|r| r.to_string()).collect() });
        let gap = closed(&st, &wood, true, NEW);
        assert_eq!(gap <= 0.05, touches, "squad {squad:?}, Hero {own:?}: {gap}");
    }
}

/// The other games stay as they were.
#[test]
fn in_the_other_games_a_unit_still_stops_everybody() {
    for system in ["gff", "aofs", "aofr"] {
        for rule in ["Flying", "Traversal"] {
            let mut st = table(&[rule], false, NEW);
            ruled(&mut st, |_, p| p.game_system = system.into());
            let gap = closed(&st, &board(vec![], vec![]), false, NEW);
            assert!(gap > 0.05, "{rule} in {system}: {gap}");
        }
    }
}

/// Hero and squad side by side, the enemy nine inches before the Hero: where they start, and landed 7.5 inches on, half an inch before him.
fn side_by_side(squad: &[&str], own: &[&str], epoch: u32) -> (State, State) {
    let (mut start, _) = joined("gf", "robot_legions", squad, own, epoch);
    (start.positions[0], start.alive[0], start.wounds[0]) = (vec![[0.0, 0.0, -0.8 * IN2M]], 1, vec![1]);
    start.positions[1] = vec![[0.0, 0.0, 0.8 * IN2M]];
    (start.positions[2], start.alive[2], start.wounds[2]) = (vec![[9.0 * IN2M, 0.0, 0.8 * IN2M]], 1, vec![1]);
    start.radii = Rc::new((0..4).map(|u| vec![0.5 * IN2M; start.positions[u].len()]).collect());
    ruled(&mut start, |_, _| ());
    let mut landed = start.clone();
    landed.positions[..2].iter_mut().flatten().for_each(|p| p[0] += 7.5 * IN2M);
    (start, landed)
}

/// Who walks through a wood holds the whole charge to six inches, unless he himself has Strider or Flying. The wood lies before the Hero
/// alone: on his way (the close-in looks back at it, for a unit on the table and for a planned landing) or where he takes the last half
/// inch. One epoch below the squad's rule spoke for both.
#[test]
fn the_wood_is_asked_of_the_one_who_walks_through_it() {
    let rows = [(&["Strider"][..], &[][..], true, false), (&[], &["Strider"], false, true), (&[], &["Flying"], false, true),
        (&[], &[], false, false), (&["Strider"], &["Strider"], true, true)];
    for (squad, own, below, now) in rows {
        for (epoch, touches) in [(NEW - 1, below), (NEW, now)] {
            let on = crate::mv::step::MoveRules { rules_epoch: epoch };
            let wood = |x: f64| board(vec![], vec![[x, 15.0, f64::from(crate::terrain::FOREST)]]);
            let (start, mut end) = side_by_side(squad, own, epoch);
            on.charge_close_in_state(&mut end, &start, &wood(16.0), 0, 2, &[7.5, 7.5], 12.0, true, Toll::Free);
            let gap = geom::edge_gap_in(&end.positions[1], &end.radii[1], &end.positions[2], &end.radii[2], DEFAULT_BASE_RADIUS_M);
            assert_eq!(gap <= 0.05, touches, "close-in, squad {squad:?}, Hero {own:?}, epoch {epoch}: {gap}");
            let landed = side_by_side(squad, own, epoch).1;
            let mut land = Landing { sidestep_spent: false, shorten_covered: true, movers: vec![Mover { unit: 0, model: 0 }, Mover { unit: 1, model: 0 }],
                end: landed.positions[..2].iter().map(|p| geom::to_f32(p[0])).collect(), budget_in: 12.0, arc_in: 7.5, climb_in: 0.0, dangerous: vec![false; 2],
                trails: start.positions[..2].iter().zip(&landed.positions).map(|(a, b)| vec![[a[0][0] as f32, a[0][2] as f32], [b[0][0] as f32, b[0][2] as f32]]).collect(),
                call: None, charge_cut: false, notes: Default::default(), pose: None, hit: None };
            on.close_charge(&start, &wood(16.0), &mut land, 0, 2);
            let to = [geom::to_f64(land.end[1])];
            let gap = geom::edge_gap_in(&to, &start.radii[1], &start.positions[2], &start.radii[2], DEFAULT_BASE_RADIUS_M);
            assert_eq!(gap <= 0.05, touches, "planned landing, squad {squad:?}, Hero {own:?}, epoch {epoch}: {gap}");
            let mut end = side_by_side(squad, own, epoch).1;
            let snap = on.snap_charge_state_per_model(&mut end, &wood(17.0), 0, 2, &[7.5, 7.5], 12.0, true);
            assert_eq!(snap.is_some_and(|s| s.0 >= 0.0), touches, "last step, squad {squad:?}, Hero {own:?}, epoch {epoch}: {snap:?}");
        }
    }
}
