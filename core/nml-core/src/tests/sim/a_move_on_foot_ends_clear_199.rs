use super::a_flight_ends_clear_199::{ground, pieces, table};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::mv::step::{tests::{clear_ends, units_state}, Landing, MoveRules};
use crate::terrain::Terrain;

// GF / AoF / GFF / AoFS Core Rules v3.6.1 p. 1, Move: outside a charge a unit keeps 1" to every other unit, friend or enemy. The
// planner keeps it for the unit; pulling a model back to its unit at the end of the move did not. Fliers: `a_flight_ends_clear_199`.

/// Base radius of every model here unless a case says so, metres and inches.
const R: f64 = 0.016;
const R_IN: f64 = R / IN2M;

pub(super) fn at(x: f64, z: f64) -> [f32; 3] {
    [(x * IN2M) as f32, 0.0, (z * IN2M) as f32]
}

/// Unit 0 on `own`, one model of another unit on each of `others` (inches from the centre), all of the side `player`.
pub(super) fn stand(own: &[(f64, f64)], others: &[(f64, f64)], player: i64) -> State {
    let mut units = vec![own.iter().map(|&(x, z)| at(x, z)).collect::<Vec<_>>()];
    units.extend(others.iter().map(|&(x, z)| vec![at(x, z)]));
    let radii = units.iter().map(|u| vec![R; u.len()]).collect();
    let n = units.len();
    let mut st = units_state(units, radii, vec![vec![]; n]);
    st.player[1..].fill(player);
    st
}

pub(super) fn walk(t: &Terrain, epoch: u32, st: &State, goal: (f64, f64), band: f64) -> (Landing, State) {
    let land = MoveRules { rules_epoch: epoch }.plain_move(st, t, 0, at(goal.0, goal.1), band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    let mut after = st.clone();
    land.place(&mut after);
    (land, after)
}

/// Base to base, inches: the model of unit 0 nearest to any other unit.
fn gap(st: &State) -> f64 {
    let far = |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[2] - b[2]) / IN2M - 2.0 * R_IN;
    st.positions[0].iter().flat_map(|&p| st.positions[1..].iter().flatten().map(move |&q| far(p, q))).fold(f64::INFINITY, f64::min)
}

/// Inches from the table corner, as the planner reads them.
fn ways<const N: usize>(own: [&[(f32, f32)]; N]) -> Vec<Vec<[f32; 2]>> {
    own.iter().map(|way| way.iter().map(|&(x, z)| [x + 36.0, z + 24.0]).collect()).collect()
}

/// How near a way comes to a point, inches from the centre.
fn nearest(way: &[[f32; 2]], (x, z): (f32, f32)) -> f64 {
    way.windows(2).map(|leg| crate::mv::geom2::point_seg_distance([x + 36.0, z + 24.0], leg[0], leg[1])).fold(f64::INFINITY, f64::min)
}

/// A model pulled back to its unit ends clear of the unit it is pulled past, and the unit stays together.
#[test]
fn a_formation_ends_an_inch_clear_of_every_other_unit() {
    let (pair, row, wedge) = (vec![(0.0, 0.0), (0.0, 2.2)], vec![(0.0, -2.2), (0.0, 0.0), (0.0, 2.2)], vec![(0.0, 0.0), (-1.9, 1.1), (-1.9, -1.1)]);
    for (own, other, goal, band) in [(&pair, (3.0, 1.0), (6.0, 0.0), 6.0), (&pair, (4.0, 0.0), (6.0, 0.0), 12.0), (&row, (3.0, 0.0), (5.0, -4.0), 6.0),
        (&row, (3.0, -1.0), (12.0, 0.0), 6.0), (&wedge, (3.0, 1.0), (6.0, 0.0), 6.0), (&wedge, (4.0, -2.0), (5.0, -4.0), 12.0)] {
        for player in [1, 2] {
            let st = stand(own, &[other], player);
            let (old, (land, new)) = (walk(&table(), 198, &st, goal, band).1, walk(&table(), LIVE, &st, goal, band));
            assert!(gap(&old) < 0.95, "{own:?} past {other:?}: the older reading ends {:.2}\" away", gap(&old));
            assert!(gap(&new) >= 0.999, "{own:?} past {other:?} ends {:.3}\" away", gap(&new));
            assert!(land.arcs().iter().all(|&arc| arc <= band + 0.01), "{:?} of {band}\"", land.arcs());
            for (i, p) in new.positions[0].iter().enumerate() {
                let to = new.positions[0].iter().enumerate().filter(|&(j, _)| j != i)
                    .map(|(_, q)| (p[0] - q[0]).hypot(p[2] - q[2]) / IN2M - 2.0 * R_IN).fold(f64::INFINITY, f64::min);
                assert!((-0.01..=1.01).contains(&to), "{own:?} past {other:?}: model {i} is {to:.3}\" from its unit");
            }
        }
    }
}

/// Only the joined Hero, on the larger base, stands too close: it gives way and the models it joined keep their ends.
#[test]
fn a_joined_hero_gives_way_alone() {
    let large = 0.03;
    let mut st = units_state(vec![vec![at(0.0, 0.0), at(0.0, 1.5)], vec![at(9.0, -1.6)], vec![at(0.0, -2.0)]],
        vec![vec![R; 2], vec![R], vec![large]], vec![vec![2], vec![], vec![]]);
    st.player[1] = 2;
    let own = ways([&[(0.0, 0.0), (6.75, 0.0)], &[(0.0, 1.5), (6.75, 1.5)], &[(0.0, -2.0), (6.5, -2.0)]]);
    let (ends, taken) = clear_ends(&table(), &st, false, &own, 12.0);
    let to = |i: usize, r: f64| nearest(&[ends[i], ends[i]], (9.0, -1.6)) - (r + R) / IN2M;
    assert!((to(0, large)) < 1.0, "with the Hero's base the first model would stand too close");
    assert_eq!((&taken[0], &taken[1]), (&own[0], &own[1]));
    assert!(to(0, R) >= 0.999 && to(2, large) >= 0.999, "{:.3} {:.3}", to(0, R), to(2, large));
    assert!(ends[2] != own[2][1] && nearest(&[ends[2], ends[2]], (6.5, -2.0)) < 1.0, "the Hero moves no further than it has to: {:?}", ends[2]);
}

/// A model that stood within 1" may end as near as it stood, and no nearer.
#[test]
fn a_model_that_stood_close_comes_no_nearer() {
    let other = (2.0 * R_IN + 0.5, 0.0);
    let st = stand(&[(0.0, 0.0)], &[other], 2);
    let beside = |gap: f64| ways([&[(0.0, 0.0), (other.0 as f32, (2.0 * R_IN + gap) as f32)]]);
    let gap = |own: &Vec<Vec<[f32; 2]>>| {
        let (ends, _) = clear_ends(&table(), &st, false, own, 6.0);
        (ends[0] == own[0][1], nearest(&[ends[0], ends[0]], (other.0 as f32, 0.0)) - 2.0 * R_IN)
    };
    assert!(gap(&beside(0.6)).0, "it ends further away than it stood");
    let (kept, left) = gap(&beside(0.3));
    assert!(!kept && left >= 0.499, "it stood 0.5\" away and ends {left:.3}\" away");
}

/// A unit that starts within 1" of one unit and ends too close to a second still makes its move: the start holds back no way.
#[test]
fn a_unit_that_starts_beside_another_still_walks() {
    let (left, met) = ((0.0, -2.0 * R_IN - 0.5), (9.5, 0.4));
    let st = stand(&[(0.0, 0.0)], &[left, met], 2);
    let own = ways([&[(0.0, 0.0), (7.5, 0.0)]]);
    let to = |end: [f32; 2]| nearest(&[end; 2], (met.0 as f32, met.1 as f32)) - 2.0 * R_IN;
    assert!(to(own[0][1]) < 0.95, "its own end is too close to the second unit");
    let (ends, taken) = clear_ends(&table(), &st, false, &own, 12.0);
    assert!(to(ends[0]) >= 0.999, "{:.3}\" away", to(ends[0]));
    assert!(crate::mv::geom2::distance_to(ends[0], own[0][0]) > 6.0, "it walks on: {taken:?}");
}

/// Ground no model may stand on behind it, its unit ahead: the nearest clear spot for the first model lies past the other unit,
/// along a way that comes nearer to that unit than the model's own way did. On foot it does not go there, the unit ends clear
/// further back; a flier passes over.
#[test]
fn the_other_way_comes_no_nearer_to_the_other_unit() {
    let small = 0.0125;
    let mut st = units_state(vec![vec![at(-8.0, 1.72), at(-5.76, 1.76)], vec![at(0.0, 0.0)]], vec![vec![R; 2], vec![small]], vec![vec![]; 2]);
    st.player[1] = 2;
    let own = ways([&[(-8.0, 1.72), (-1.04, 1.72)], &[(-5.76, 1.76), (1.2, 1.76)]]);
    let t = pieces(crate::terrain::CONTAINER, vec![[0.0, 3.4, 12.0, 1.0]], vec![]);
    let (keep, other) = ((R + small) / IN2M + 1.0, (0.0, 0.0));
    assert!(nearest(&[own[0][1]; 2], other) < keep - 0.05 && nearest(&[own[1][1]; 2], other) > keep, "only the first model ends too close");
    for flying in [false, true] {
        let (ends, taken) = clear_ends(&t, &st, flying, &own, 12.0);
        assert!(ends.iter().all(|&end| nearest(&[end; 2], other) >= keep - 0.001), "flying {flying}: {ends:?}");
        assert!(crate::mv::geom2::distance_to(ends[0], ends[1]) <= 2.0 * R_IN + 1.01, "flying {flying}, together: {ends:?}");
        let nearer = nearest(&taken[0], other) < nearest(&own[0], other) - 0.011;
        assert_eq!(nearer, flying, "{:.2}\" from the other unit: {taken:?}", nearest(&taken[0], other) - keep + 1.0);
    }
}

/// Dangerous Terrain counts on the way really taken, with the last leg to the new spot and without the one given up.
#[test]
fn dangerous_ground_counts_on_the_way_a_formation_takes() {
    let st = stand(&[(0.0, 0.0), (0.0, 2.2)], &[(3.0, 1.0)], 2);
    let (goal, band, half) = ((6.0, 0.0), 6.0, 0.3);
    let crossed = |way: &[[f32; 2]], (x, z): (f64, f64)| (0..=400).map(|n| {
        let p = crate::mv::geom2::trim_polyline(way, crate::mv::geom2::polyline_length(way) * f64::from(n) / 400.0);
        let p = p[p.len() - 1];
        ((f64::from(p[0]) - 36.0 - x).abs() - half).max(0.0).hypot(((f64::from(p[1]) - 24.0 - z).abs() - half).max(0.0)) - R_IN
    }).fold(f64::INFINITY, f64::min);
    let (mut owed, mut spared) = (0, 0);
    for x in [0.0, 1.0, 1.5, 2.0, 2.5, 3.0] { for z in [0.5, 1.5, 2.5, 3.5, 4.5] {
        let t = ground(vec![[x, z, half, half]], vec![]);
        let ((old, stood), (land, after)) = (walk(&t, 198, &st, goal, band), walk(&t, LIVE, &st, goal, band));
        assert!(gap(&after) >= 0.999, "mines at {x},{z}: {:.3}", gap(&after));
        for i in 0..2 {   // a model whose end the step left alone still owes for its planned way, as before
            let near = crossed(&land.trails[i], (x, z));
            if near.abs() < 0.05 || after.positions[0][i] == stood.positions[0][i] { continue; }
            assert_eq!(land.dangerous[i], near < 0.0, "mines at {x},{z}: model {i} comes {near:.2}\" near them on {:?}", land.trails[i]);
            owed += usize::from(land.dangerous[i]);
            spared += usize::from(old.dangerous[i] && !land.dangerous[i]);
        }
    } }
    assert!(owed > 0 && spared > 0, "{owed} ways cross the mines, {spared} no longer do");
}

/// On foot the way to the new spot keeps out of Difficult and Dangerous ground its own way kept out of.
#[test]
fn the_other_spot_on_foot_is_on_ground_the_way_kept_to() {
    let st = stand(&[(0.0, 0.0)], &[(9.5, 0.4)], 2);
    let own = ways([&[(0.0, 0.0), (7.5, 0.0)]]);
    let free = clear_ends(&table(), &st, false, &own, 12.0).0[0];
    let c = [f64::from(free[0]) - 36.0, f64::from(free[1]) - 24.0];
    let beside = [c[0], c[1] - R_IN + 0.06 - 0.1];   // under the base there, beside the base on its own way
    let half = 0.1;
    let near = |way: &[[f32; 2]]| way.windows(2).flat_map(|leg| (0..=50).map(move |n| leg.iter().copied().reduce(|a, b| {
        let part = n as f32 / 50.0;
        [a[0] + (b[0] - a[0]) * part, a[1] + (b[1] - a[1]) * part]
    }).unwrap())).map(|p| ((f64::from(p[0]) - 36.0 - beside[0]).abs() - half).max(0.0)
        .hypot(((f64::from(p[1]) - 24.0 - beside[1]).abs() - half).max(0.0)) - R_IN).fold(f64::INFINITY, f64::min);
    assert!(near(&own[0]) > 0.02 && near(&[free; 2]) < -0.02, "{:.2} {:.2}", near(&own[0]), near(&[free; 2]));
    for kind in [crate::terrain::DANGEROUS, crate::terrain::FOREST] {
        let (ends, taken) = clear_ends(&pieces(kind, vec![[beside[0], beside[1], half, half]], vec![]), &st, false, &own, 12.0);
        assert!(near(&taken[0]) > 0.0, "kind {kind}: {taken:?}");
        assert!(ends[0] != own[0][1] && nearest(&[ends[0]; 2], (9.5, 0.4)) >= 2.0 * R_IN + 0.999, "kind {kind}: {ends:?}");
    }
}

/// No move, no shift: a unit that holds beside another one stays; and an Aircraft of another unit is not kept away from.
#[test]
fn a_unit_that_holds_stays_and_aircraft_are_no_neighbours() {
    let mut st = stand(&[(0.0, 0.0)], &[(2.0 * R_IN + 0.4, 0.0)], 2);
    let hold = ways([&[(0.0, 0.0), (0.0, 0.0)]]);
    assert_eq!(clear_ends(&table(), &st, false, &hold, 6.0), (vec![hold[0][1]], hold.clone()));
    let past = ways([&[(0.0, 0.0), (0.2, 0.0)]]);
    assert_ne!(clear_ends(&table(), &st, false, &past, 6.0).0[0], past[0][1]);
    st.aircraft[1] = true;
    assert_eq!(clear_ends(&table(), &st, false, &past, 6.0), (vec![past[0][1]], past.clone()));
}
