//! Where a move without a charge may end. GF / AoF Core Rules v3.6.1 p. 1, Move: outside a charge a unit keeps 1" to every
//! other unit, friend or enemy. The planner's rings hold that distance, but a later stage of the move (the cut to the inches
//! it has, the placement gate) can still leave a model inside one. Pure, all inches: nothing here moves a model.

use super::cost::Zone;
use super::geom2::{distance_to, V2};

/// The circles searched round an end lie this far apart, inches.
const STEP_IN: f64 = 0.1;
/// Spots per circle.
const BEARINGS: usize = 48;
/// A spot found lies this far outside a ring, so that the table's rounding cannot put it back inside, inches.
pub const OUTSIDE_IN: f64 = 0.002;

/// May a model that stood at `from` end at `p`? `spare` inches outside every ring (inside it when negative), or no nearer to its
/// centre than it stood.
pub fn clear(p: V2, from: V2, rings: &[Zone], spare: f64) -> bool {
    rings.iter().all(|z| {
        let d = distance_to(p, z.c);
        d >= z.r + spare || d >= distance_to(from, z.c)
    })
}

/// How far a unit is apart, inches: the model farthest from its next one, and the two models farthest from each other.
pub fn spread(at: &[V2]) -> [f64; 2] {
    let to = |i: usize| (0..at.len()).filter(move |&j| j != i).map(move |j| distance_to(at[i], at[j]));
    let most = |v: &mut dyn Iterator<Item = f64>| v.fold(0.0, f64::max);
    [most(&mut (0..at.len()).filter_map(|i| to(i).reduce(f64::min))), most(&mut (0..at.len()).flat_map(to))]
}

/// The first of `ends`, all shifted alike, that `fits`: the shortest shift up to `reach` inches; on one circle the one closest
/// to the bearing of `way` first.
pub fn nearest_shift(ends: &[V2], way: [f64; 2], reach: f64, fits: impl Fn(&[V2]) -> bool) -> Option<Vec<V2>> {
    let ahead = way[1].atan2(way[0]);
    (1..=(reach / STEP_IN) as usize).flat_map(|circle| (0..BEARINGS).map(move |n| (circle, n))).find_map(|(circle, n)| {
        let turn = (n as f64 / 2.0).ceil() * if n % 2 == 0 { 1.0 } else { -1.0 };
        let (sin, cos) = (ahead + turn * std::f64::consts::TAU / BEARINGS as f64).sin_cos();
        let out = circle as f64 * STEP_IN;
        let at: Vec<V2> = ends.iter().map(|e| [(f64::from(e[0]) + out * cos) as f32, (f64::from(e[1]) + out * sin) as f32]).collect();
        fits(&at).then_some(at)
    })
}
