//! What each model crosses on its way into base contact (GF / AoF Core Rules v3.6.1 p. 2, Flying and Strider; army books v3.6.1, Traversal):
//! Flying units, walls and terrain, Traversal units, Strider Difficult Terrain. A joined Hero and his squad each by their own rules.
use super::joined_allowance::joined;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::mv::close_route::Toll;
use crate::terrain::{CellParams, PlainTerrain, Terrain};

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
        let mut list = st.profiles.list.clone();
        list[0].special_rules = squad.iter().map(|r| r.to_string()).collect();
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        let gap = closed(&st, &wall, true, NEW);
        assert_eq!(gap <= 0.05, touches, "squad {squad:?}, Hero {own:?}: {gap}");
    }
}
