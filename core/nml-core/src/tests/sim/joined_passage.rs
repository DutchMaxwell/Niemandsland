//! What each model crosses on its way into base contact (GF / AoF Core Rules v3.6.1 p. 2, Flying and Strider; army books v3.6.1, Traversal):
//! Flying units, walls and terrain, Traversal units, Strider Difficult Terrain. A joined Hero and his squad each by their own rules.
use super::joined_allowance::joined;
use super::*;
use crate::acts::{PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT as HELD, PENDING_EPOCH_JOINED_MOVEMENT as NEW};
use crate::mv::charge_band::ChargeBand;
use crate::mv::close_route::Toll;
use crate::mv::step::{Landing, Mover};
use crate::terrain::{CellParams, PlainTerrain, Terrain};

/// The rules of the units, and who ignores Difficult Terrain as the table stamps it on every one of them.
pub(super) fn ruled(st: &mut State, rules: impl Fn(usize, &mut Profile)) {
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

pub(super) fn board(walls: Vec<[[f64; 2]; 2]>, cells: Vec<[f64; 3]>) -> Terrain {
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

/// A charge that has landed, for unit 0 (`hero`: its last model is the joined Hero, else all are the plain unit's): where it started and where
/// it stands. Every model walked its `arcs` inches straight ahead to `ends`; bases of one inch, the enemy's one at `foe`.
fn landed(rules: (&[&str], &[&str]), hero: bool, ends: &[[f64; 2]], arcs: &[f64], foe: [f64; 2], epoch: u32) -> (State, State) {
    let (mut start, _) = joined("gf", "robot_legions", rules.0, rules.1, epoch);
    let at = |i: usize, back: f64| [(ends[i][0] - back) * IN2M, 0.0, ends[i][1] * IN2M];
    let squad = ends.len() - usize::from(hero);
    if !hero { (start.attached, start.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4])); }
    let mut end = start.clone();
    for (st, back) in [(&mut start, true), (&mut end, false)] {
        let mut models = (0..ends.len()).map(|i| at(i, if back { arcs[i] } else { 0.0 })).collect::<Vec<_>>();
        st.positions[1] = models.split_off(squad);
        (st.positions[0], st.positions[2]) = (models, vec![[foe[0] * IN2M, 0.0, foe[1] * IN2M]]);
        st.positions[3] = vec![[30.0 * IN2M, 0.0, 20.0 * IN2M]];
        st.alive = st.positions.iter().map(|p| p.len() as _).collect();
        st.wounds = st.positions.iter().map(|p| vec![1; p.len()]).collect();
        st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
        ruled(st, |_, _| ());
    }
    (start, end)
}

/// The gap of every charger to the enemy after the close-in of that charge: as the unit on the table takes it, and as a planned landing does.
/// `step_in`: the last inches of the first charger were his step into contact, which no trail shows. An arc below zero came from the far side.
fn both_ways((start, end): &(State, State), (arcs, step_in): (&[f64], f64), band: &ChargeBand, t: &Terrain, epoch: u32) -> [Vec<f64>; 2] {
    let on = crate::mv::step::MoveRules { rules_epoch: epoch };
    let foe = start.positions[2][0];
    let gaps = |ps: Vec<[f64; 3]>| ps.iter().map(|p| (p[0] - foe[0]).hypot(p[2] - foe[2]) / IN2M - 1.0).collect::<Vec<f64>>();
    let (mut table, mut before, mut trails) = (end.clone(), end.clone(), arcs.iter().map(|a| a.abs()).collect::<Vec<_>>());
    before.positions[0][0][0] -= step_in * IN2M;
    trails[0] -= step_in;
    on.pay_snap(&mut trails, &before, end, 0);
    on.charge_close_in_state(&mut table, start, t, 0, 2, &trails, band, true, Toll::Free);
    let movers: Vec<Mover> = (0..2).flat_map(|unit| (0..start.positions[unit].len()).map(move |model| Mover { unit, model })).collect();
    let flat = |st: &State| st.positions[..2].concat().iter().map(|p| geom::to_f32(*p)).collect::<Vec<_>>();
    let mut land = Landing { sidestep_spent: false, shorten_covered: true, end: flat(end), budget_in: band.far_in, arc_in: arcs.iter().map(|a| a.abs()).fold(0.0, f64::max),
        climb_in: 0.0, climbs: vec![], dangerous: vec![false; movers.len()], movers, call: None, charge_cut: false, pose: None, hit: None,
        trails: flat(start).iter().zip(flat(&before)).map(|(a, b)| vec![t.to_inch(*a), t.to_inch(b)]).collect(),
        notes: crate::mv::step::MoveNotes { own: band.own.clone(), ..Default::default() } };
    on.close_charge(start, t, &mut land, 0, 2);
    [gaps(table.positions[..2].concat()), gaps(land.end.iter().map(|p| geom::to_f64(*p)).collect())]
}

/// Who walks through a wood holds the whole charge to six inches, unless he himself has Strider or Flying. The wood lies before the Hero
/// alone: on his way (the close-in looks back at it) or where he takes the last half inch. One epoch below the squad's rule spoke for both.
#[test]
fn the_wood_is_asked_of_the_one_who_walks_through_it() {
    let rows = [(&["Strider"][..], &[][..], true, false), (&[], &["Strider"], false, true), (&[], &["Flying"], false, true),
        (&[], &[], false, false), (&["Strider"], &["Strider"], true, true)];
    let (ends, arcs) = ([[7.5, -0.8], [7.5, 0.8]], [7.5, 7.5]);
    for (squad, own, below, now) in rows {
        for (epoch, touches) in [(NEW - 1, below), (NEW, now)] {
            let wood = |x: f64| board(vec![], vec![[x, 15.0, f64::from(crate::terrain::FOREST)]]);
            let charge = landed((squad, own), true, &ends, &arcs, [9.0, 0.8], epoch);
            for gaps in both_ways(&charge, (&arcs, 0.0), &12.0.into(), &wood(16.0), epoch) {
                assert_eq!(gaps[1] <= 0.05, touches, "squad {squad:?}, Hero {own:?}, epoch {epoch}: {gaps:?}");
            }
            let mut end = charge.1.clone();
            let snap = crate::mv::step::MoveRules { rules_epoch: epoch }.snap_charge_state_per_model(&mut end, &wood(17.0), 0, 2, &arcs, 12.0, true);
            assert_eq!(snap.is_some_and(|s| s.0 >= 0.0), touches, "last step, squad {squad:?}, Hero {own:?}, epoch {epoch}: {snap:?}");
        }
    }
}

/// A base that only stands in a wood triggers nothing (GF / AoF Core Rules v3.6.1 p. 1, Difficult Terrain: who moves in it or through it). One
/// charger touches, the second has half an inch to go after its six, the third stands in the wood. Its first half inch in there holds
/// everybody, where it has no Strider. A plain unit reads the same.
#[test]
fn who_only_stands_in_a_wood_holds_nobody() {
    let wood = board(vec![], vec![[17.0, 14.0, f64::from(crate::terrain::FOREST)]]);
    let ends = [[7.5, 1.5], [6.0, 0.5], [6.6, -1.0]];
    for (squad, own, hero) in [(&["Strider"][..], &[][..], true), (&[], &["Strider"], true), (&[], &[], true), (&[], &[], false), (&["Strider"], &[], false)] {
        for epoch in [HELD - 1, HELD, NEW - 1, NEW] {
            for walked in [0.0, 0.5] {
                let arcs = [5.5, 6.0, walked];
                let of_third = if hero && epoch >= NEW { own } else { squad };
                let touches = epoch < HELD || walked == 0.0 || of_third.contains(&"Strider");
                let charge = landed((squad, own), hero, &ends, &arcs, [7.5, 0.5], epoch);
                let band = if hero { ChargeBand { far_in: 12.0, own: vec![(0, 12.0), (1, walked)], ..Default::default() } } else { 12.0.into() };
                for gaps in both_ways(&charge, (&arcs, 0.0), &band, &wood, epoch) {
                    assert_eq!(gaps[1] <= 0.05, touches, "squad {squad:?}, third (Hero: {hero}) {own:?}, {walked} walked, epoch {epoch}: {gaps:?}");
                }
            }
        }
    }
}

/// The last half inch of three leads the second charger into a wood. That is legal while everybody stays within six inches, and closed to
/// him, without a Strider of his own, once his companion has gone seven.
#[test]
fn a_short_way_into_the_wood_is_open_while_nobody_has_gone_further_than_six() {
    let wood = board(vec![], (16..19).flat_map(|x| (15..18).map(move |z| [f64::from(x), f64::from(z), f64::from(crate::terrain::FOREST)])).collect());
    let ends = [[3.75, -0.55], [2.25, 0.45]]; // the companion just beside the wood
    for (squad, own, hero) in [(&["Strider"][..], &[][..], true), (&[], &["Strider"], true), (&[], &[], true), (&[], &[], false), (&["Strider"], &[], false)] {
        for epoch in [HELD - 1, HELD, NEW - 1, NEW] {
            for (companion, step_in) in [(2.5, 0.0), (5.9, 0.4), (6.2, 0.4), (7.0, 0.0)] {
                let arcs = [companion, 2.5];
                let his = if hero && epoch >= NEW { own } else { squad };
                let touches = his.contains(&"Strider") || epoch >= HELD && companion <= 6.0;
                let charge = landed((squad, own), hero, &ends, &arcs, [3.75, 0.45], epoch);
                for gaps in both_ways(&charge, (&arcs, step_in), &12.0.into(), &wood, epoch) {
                    assert_eq!(gaps[1] <= 0.05, touches, "squad {squad:?}, second (Hero: {hero}) {own:?}, companion {companion}, epoch {epoch}: {gaps:?}");
                }
            }
        }
    }
}

/// Where contact is out of reach within six inches, the closer legal place is taken all the same: a quarter inch from the enemy inside the
/// wood, not half an inch before it. Once the companion has gone seven the second charger stays out.
#[test]
fn a_place_closer_to_the_enemy_in_the_wood_is_taken_too() {
    let wood = board(vec![], (16..19).flat_map(|x| (15..18).map(move |z| [f64::from(x), f64::from(z), f64::from(crate::terrain::FOREST)])).collect());
    for (squad, own, hero) in [(&["Strider"][..], &[][..], true), (&[], &["Strider"], true), (&[], &[], true), (&[], &[], false)] {
        for epoch in [HELD - 1, HELD, NEW - 1, NEW] {
            for companion in [5.9, 7.0] {
                let arcs = [companion, 5.7];
                let his = if hero && epoch >= NEW { own } else { squad };
                let ends = if his.contains(&"Strider") { 0.0 } else if epoch >= HELD && companion <= 6.0 { 0.25 } else { 0.5 };
                let charge = landed((squad, own), hero, &[[3.9, -0.55], [2.4, 0.45]], &arcs, [3.9, 0.45], epoch);
                for gaps in both_ways(&charge, (&arcs, 0.0), &12.0.into(), &wood, epoch) {
                    assert!((gaps[1] - ends).abs() < 0.06, "squad {squad:?}, second (Hero: {hero}) {own:?}, companion {companion}, epoch {epoch}: {gaps:?}, not {ends}");
                }
            }
        }
    }
}

/// The wood is not opened for one charger when another would end further off for it: the Strider from the far side needs 6.3 inches to touch,
/// the Hero 5.9 through the wood. With 5.9 for both, both touch.
#[test]
fn nobody_falls_back_so_that_another_enters_the_wood() {
    let wood = board(vec![], (16..19).flat_map(|x| (15..18).map(move |z| [f64::from(x), f64::from(z), f64::from(crate::terrain::FOREST)])).collect());
    for (far_side, ends) in [(-5.9, [0.0, 0.5]), (-5.5, [0.0, 0.0])] {
        let arcs = [5.0, far_side, 5.4];
        let charge = landed((&["Strider"], &[]), true, &[[3.9, -0.55], [5.3, 0.45], [2.4, 0.45]], &arcs, [3.9, 0.45], NEW);
        for gaps in both_ways(&charge, (&arcs, 0.0), &12.0.into(), &wood, NEW) {
            assert!((gaps[1] - ends[0]).abs() < 0.06 && (gaps[2] - ends[1]).abs() < 0.06, "from the far side {far_side}: {gaps:?}, not {ends:?}");
        }
    }
}
