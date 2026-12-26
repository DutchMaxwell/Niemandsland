use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::mv::step::{tests::units_state, Landing, MoveRules};
use crate::terrain::{CellParams, PlainTerrain, Terrain};

// GF / AoF / GFF / AoFS Core Rules v3.6.1 p. 1, Move, and Flying: a unit that may pass over other units still keeps 1" to them
// where it ends a move without a charge, friend or enemy. Up to 198 only the bases were kept from overlapping.

pub(super) fn table() -> Terrain {
    ground(vec![], vec![])
}

/// Dangerous pieces (centre and half size) and walls (both ends), inches from the centre.
pub(super) fn ground(mines: Vec<[f64; 4]>, walls: Vec<[[f64; 2]; 2]>) -> Terrain {
    pieces(crate::terrain::DANGEROUS, mines, walls)
}

pub(super) fn pieces(kind: i32, mines: Vec<[f64; 4]>, walls: Vec<[[f64; 2]; 2]>) -> Terrain {
    let m = |v: f64| v * IN2M;
    Terrain::build(&PlainTerrain {
        sandbox: mines.iter().map(|o| crate::terrain::Obb { c: [m(o[0]), m(o[1])], he: [m(o[2]), m(o[3])], yaw: 0.0,
            kind, slabs: Vec::new() }).collect(),
        walls: walls.iter().map(|w| w.map(|e| e.map(m))).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// A lone model with `rule` on a 50 mm base at the origin, another unit's model `gap` inches ahead of it (base to base),
/// `aside` inches off its line, on the side of `player`.
fn stand(rule: &str, gap: f64, aside: f64, player: i64) -> State {
    let (r, x) = (0.025, 2.0 * 0.025 + gap * IN2M);
    let mut st = units_state(vec![vec![[0.0; 3]], vec![[x as f32, 0.0, (aside * IN2M) as f32]]], vec![vec![r], vec![r]], vec![vec![], vec![]]);
    st.player[1] = player;
    ruled(st, rule)
}

/// Unit 1 has no rule, every other one `rule`.
fn ruled(mut st: State, rule: &str) -> State {
    let mut list = vec![st.profiles.list[0].clone(); 2];
    list[0].special_rules = vec![rule.into()];
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: st.profiles.index.clone() });
    let n = st.units();
    std::rc::Rc::make_mut(&mut st.roster).profile = (0..n).map(|u| usize::from(u == 1)).collect();
    st
}

fn fly(epoch: u32, st: &State, band: f64) -> (Landing, State) {
    fly_over(&table(), epoch, st, band)
}

fn fly_over(t: &Terrain, epoch: u32, st: &State, band: f64) -> (Landing, State) {
    let land = MoveRules { rules_epoch: epoch }.plain_move(st, t, 0, [(band * IN2M) as f32, 0.0, 0.0], band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    let mut after = st.clone();
    land.place(&mut after);
    (land, after)
}

/// The way of the first model, inches from the centre of the 72 x 48" table.
fn way(land: &Landing) -> Vec<[f32; 2]> {
    land.trails[0].iter().map(|p| [p[0] - 36.0, p[1] - 24.0]).collect()
}

fn gap(st: &State) -> f64 {
    let (a, b) = (st.positions[0][0], st.positions[1][0]);
    (a[0] - b[0]).hypot(a[2] - b[2]) / IN2M - (st.radii[0][0] + st.radii[1][0]) / IN2M
}

#[test]
fn a_flight_ends_an_inch_clear_of_every_other_unit() {
    for player in [1, 2] {
        for rule in ["Flying", "Traversal"] {
            for (ahead, aside) in [(10.0, 0.0), (9.0, 1.0), (8.5, -1.5), (11.5, 0.5)] {
                let st = stand(rule, ahead, aside, player);
                let (land, after) = fly(LIVE, &st, 12.0);
                assert!(gap(&after) >= 0.999, "{rule}, side {player}, {ahead} ahead, {aside} aside: ends {:.3}\" away", gap(&after));
                assert!(land.arcs()[0] <= 12.02, "never further than the move");
                let far = after.positions[0][0][0].hypot(after.positions[0][0][2]) / IN2M;
                // The ring is 2.97" wide: the nearest clear spot costs at most that half of it that lies on the way.
                assert!(far > 10.5, "{rule}, {ahead} ahead: only {far:.2}\" of 12\" left");
            }
        }
    }
}

#[test]
fn older_games_and_a_model_that_stood_close_keep_their_end() {
    let near = |epoch| [(10.0, 0.0), (9.0, 1.0), (11.5, 0.5)].map(|(ahead, aside)| gap(&fly(epoch, &stand("Flying", ahead, aside, 2), 12.0).1) < 0.99);
    assert_eq!((near(198), near(LIVE)), ([true; 3], [false; 3]));
    // It stood half an inch away and hops across: no further out than it has to be, never nearer than it stood.
    let st = stand("Flying", 0.5, 0.0, 2);
    assert!(gap(&fly(LIVE, &st, 3.0).1) >= 0.499);
    // It ends 0.7" away on the other side, further than it stood: that end stays.
    let ends = |epoch| fly(epoch, &st, 5.137).1;
    assert_eq!(ends(LIVE).positions[0], ends(198).positions[0]);
    assert!((gap(&ends(LIVE)) - 0.7).abs() < 0.06, "{:.3}", gap(&ends(LIVE)));
}

/// Three fliers in a row whose middle one would land beside another unit: all end clear, no base on another, still one unit.
#[test]
fn several_fliers_end_clear_and_together() {
    let (r, foe) = (0.016, 10.0 * IN2M);
    let row = [-1.0, 0.0, 1.0].map(|n: f64| [0.0, 0.0, (n * (2.0 * r + 0.01)) as f32]).to_vec();
    let st = ruled(units_state(vec![row, vec![[foe as f32, 0.0, 0.0]]], vec![vec![r; 3], vec![r]], vec![vec![], vec![]]), "Flying");
    let (_, after) = fly(LIVE, &st, 10.0);
    let gap_in = |a: [f64; 3], b: [f64; 3]| ((a[0] - b[0]).hypot(a[2] - b[2]) - 2.0 * r) / IN2M;
    let own = &after.positions[0];
    assert!(own.iter().all(|&p| gap_in(p, after.positions[1][0]) >= 0.999), "{own:?}");
    for (i, &p) in own.iter().enumerate() {
        let to = own.iter().enumerate().filter(|&(j, _)| j != i).map(|(_, &q)| gap_in(p, q)).fold(f64::INFINITY, f64::min);
        assert!((-0.001..=1.001).contains(&to), "model {i} is {to:.3}\" from its unit");
    }
}

/// Each model keeps the distance with its own base: one on a small base whose joined Hero stands on a large one keeps an end that
/// is clear for itself, also one just at the inch.
#[test]
fn a_joined_hero_on_a_larger_base_does_not_push_the_others() {
    let (small, large, foe) = (0.0125, 0.03, 0.016);
    let with_foe = |x: f64, z: f64| ruled(units_state(vec![vec![[0.0; 3]], vec![[x as f32, 0.0, z as f32]], vec![[0.0, 0.0, -0.05]]],
        vec![vec![small], vec![foe], vec![large]], vec![vec![2], vec![], vec![]]), "Flying");
    let free = fly(LIVE, &with_foe(-0.8, 0.5), 12.0).1.positions;
    let ahead = |gap_in: f64| fly(LIVE, &with_foe(free[0][0][0] + small + foe + gap_in * IN2M, free[0][0][2]), 12.0).1.positions;
    for gap_in in [1.3, 0.995] {
        let after = ahead(gap_in);
        assert_eq!((&after[0], &after[2]), (&free[0], &free[2]), "{gap_in}\" is clear");
    }
    let after = ahead(0.5);
    let gap_in = |u: usize, r: f64| ((after[u][0][0] - after[1][0][0]).hypot(after[u][0][2] - after[1][0][2]) - r - foe) / IN2M;
    assert!(gap_in(0, small) >= 0.999 && gap_in(2, large) >= 0.999, "{:.3} {:.3}", gap_in(0, small), gap_in(2, large));
    assert!(after[0][0][0] > free[0][0][0] - 1.0 * IN2M, "no further back than it has to be: {after:?}");
}

/// The spot it takes instead is one its own way leads to: Traversal passes over units, not over a wall.
#[test]
fn the_other_spot_is_not_behind_a_wall() {
    let lane = ground(vec![], vec![[[7.0, 1.2], [16.0, 1.2]], [[7.0, -1.2], [16.0, -1.2]]]);
    let st = stand("Traversal", 10.0, 0.0, 2);
    let (land, after) = fly_over(&lane, LIVE, &st, 12.0);
    assert!(gap(&after) >= 0.999, "ends {:.3}\" away", gap(&after));
    assert!(land.arcs()[0] <= 12.02);
    assert_eq!(way(&land)[0], [0.0; 2]);
    for leg in way(&land).windows(2) {
        for z in [1.2, -1.2] {
            assert!(!crate::mv::geom2::segments_cross(leg[0], leg[1], [7.0, z], [16.0, z]), "{:?}", way(&land));
        }
    }
}

/// The way to the other spot keeps the base off a wall as well, not only its centre: past the ends of two walls its straight way
/// to either side would scrape.
#[test]
fn the_other_way_keeps_its_base_off_a_wall() {
    let ends = [[[6.0, 2.1], [6.0, 9.0]], [[6.0, -2.1], [6.0, -9.0]]];
    let v2 = |p: [f64; 2]| p.map(|v| v as f32);
    let (land, after) = fly_over(&ground(vec![], ends.to_vec()), LIVE, &stand("Traversal", 10.0, 0.0, 2), 12.0);
    assert!(gap(&after) >= 0.999, "ends {:.3}\" away", gap(&after));
    let near = way(&land).windows(2).flat_map(|leg| ends.map(|w| crate::mv::geom2::seg_seg_distance(leg[0], leg[1], v2(w[0]), v2(w[1]))))
        .fold(f64::INFINITY, f64::min);
    assert!(near >= 0.98, "the base passes {near:.3}\" from a wall: {:?}", way(&land));
}

/// Both nearest spots lie in slow, Dangerous or impassable ground its own way keeps out of: it takes another one.
#[test]
fn the_other_spot_is_on_ground_the_way_kept_to() {
    use crate::terrain::{CONTAINER, DANGEROUS, FOREST};
    for (rule, kind) in [("Traversal", DANGEROUS), ("Traversal", FOREST), ("Flying", CONTAINER)] {
        let t = pieces(kind, vec![[11.4, 3.2, 1.2, 1.2], [11.4, -3.2, 1.2, 1.2]], vec![]);
        let (land, after) = fly_over(&t, LIVE, &stand(rule, 10.0, 0.0, 2), 12.0);
        let at = after.positions[0][0].map(|c| c / IN2M);
        assert!(gap(&after) >= 0.999, "{rule}: ends {:.3}\" away", gap(&after));
        let beside = |z: f64| (at[0] - 11.4).abs().max((at[2] - z).abs()) < 1.2 + 0.7;
        assert!(!beside(3.2) && !beside(-3.2), "{rule}: ends in the ground at {at:?}");
        assert!(!land.dangerous[0] && land.arcs()[0] <= 12.02, "{rule}");
    }
}

/// The nearest clear spot lies off the table: it takes one on it.
#[test]
fn the_other_spot_is_on_the_table() {
    let at = |x: f64| vec![[(x * IN2M) as f32, 0.0, 0.0]];
    let st = ruled(units_state(vec![at(25.0), at(33.5)], vec![vec![0.025]; 2], vec![vec![], vec![]]), "Flying");
    let land = MoveRules { rules_epoch: LIVE }.plain_move(&st, &table(), 0, [(35.0 * IN2M) as f32, 0.0, 0.0], 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    let mut after = st.clone();
    land.place(&mut after);
    assert!(gap(&after) >= 0.999, "ends {:.3}\" away", gap(&after));
    assert!(after.positions[0][0][0] / IN2M <= 36.0 - 0.984 + 0.001, "off the table: {:?}", after.positions[0]);
}

/// Other units stand so thick that no spot in reach is clear: it stays where it stood, goes no way and owes no test for the mines
/// on the way it gave up.
#[test]
fn without_a_clear_spot_it_stays() {
    let at = |n: i32| ((f64::from(n) + 0.5) * 3.0 * IN2M) as f32;
    let crowd: Vec<[f32; 3]> = (-4..=4).flat_map(|i| (-4..=4).map(move |j| [at(i), 0.0, at(j)])).collect();
    let n = crowd.len();
    let st = ruled(units_state(vec![vec![[0.0; 3]], crowd], vec![vec![0.025], vec![0.025; n]], vec![vec![], vec![]]), "Traversal");
    for inches in [3.0, 3.04] {   // the spots searched lie 0.1" apart: only from the first end one of them is the start itself
        let run = |epoch| fly_over(&ground(vec![[2.4, 0.0, 0.3, 20.0]], vec![]), epoch, &st, inches);
        let ((old, _), (land, after)) = (run(198), run(LIVE));
        assert!(old.dangerous[0] && old.arcs()[0] > 2.9);
        assert_eq!((&after.positions[0], land.arcs()[0], land.dangerous[0]), (&st.positions[0], 0.0, false), "{inches}");
    }
}

/// Three models with Traversal cross mines on a full move and only the first one ends too close: it alone is shifted; the two others
/// keep their end, their whole way and the test for the mines.
#[test]
fn who_ends_clear_keeps_its_way() {
    let mines = ground(vec![[5.0, 0.0, 0.3, 20.0]], vec![]);
    for aim in 0..12 {
        let aim = f64::from(aim) * 0.31;
        let run = |foe: [f64; 2]| {
            let row = [0.0f32, 0.042, 0.084].map(|z| [0.0, 0.0, z]).to_vec();
            let st = ruled(units_state(vec![row, vec![[foe[0] as f32, 0.0, foe[1] as f32]]], vec![vec![0.016; 3], vec![0.016]], vec![vec![], vec![]]), "Traversal");
            let goal = [(20.0 * IN2M) as f32, 0.0, (aim * IN2M) as f32];
            MoveRules { rules_epoch: LIVE }.plain_move_player(&st, &mines, 0, goal, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap()
        };
        let free = run([-0.8, 0.5]);
        let near = run([f64::from(free.end[0][0]), f64::from(free.end[0][2]) - 1.96 * IN2M]);
        assert_ne!(free.end[0], near.end[0], "aim {aim}: the first one is shifted");
        for i in [1, 2] {
            assert_eq!((free.end[i], &free.trails[i], free.arcs()[i]), (near.end[i], &near.trails[i], near.arcs()[i]), "aim {aim}, model {i}");
            assert!(near.dangerous[i] && near.arcs()[i] > 11.9, "aim {aim}, model {i}: {} {:.3}", near.dangerous[i], near.arcs()[i]);
        }
    }
}

/// Dangerous ground counts on the way really taken: mines it crosses count, mines under the spot it gave up do not. A player's
/// way, which does not go round them.
#[test]
fn dangerous_ground_counts_on_the_way_it_takes() {
    let st = stand("Traversal", 10.0, 0.0, 2);
    let dangerous = |epoch, mine: [f64; 4]| MoveRules { rules_epoch: epoch }
        .plain_move_player(&st, &ground(vec![mine], vec![]), 0, [(12.0 * IN2M) as f32, 0.0, 0.0], 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap().dangerous[0];
    let (across, under) = ([5.0, 0.0, 0.3, 20.0], [12.0, 0.0, 1.0, 1.0]);
    assert_eq!((dangerous(198, across), dangerous(198, under)), (true, true));
    assert_eq!((dangerous(LIVE, across), dangerous(LIVE, under)), (true, false));
}

/// AoF: Regiments keeps its reading.
#[test]
fn a_regiment_is_not_shifted() {
    let ends = |epoch| {
        let mut st = stand("Flying", 10.0, 0.0, 2);
        let mut list = st.profiles.list.clone();
        list[0].game_system = crate::regiment::REGIMENTS.into();
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: st.profiles.index.clone() });
        st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 1, start_models: 1 }), None];
        assert!(crate::regiment::block(&st, 0).is_some());
        fly(epoch, &st, 12.0).1
    };
    assert_eq!(ends(LIVE).positions[0], ends(198).positions[0]);
    assert!(gap(&ends(LIVE)) < 0.99, "the end is one the step would shift");
}
