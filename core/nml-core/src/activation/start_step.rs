//! The move at the start of an activation has a Difficult Terrain limit of its own (`PENDING_EPOCH_START_STEP_LIMIT`).
use super::{cliff_drop_in, has, jumps_on, ruin_floor_y, rule_on, slab_priced_in, Seams, State, Terrain, DIFFICULT_MOVE_CAP_IN};
use crate::acts::{EPOCH_94_PARITY_BATCH, PENDING_EPOCH_START_STEP_LIMIT};
use crate::geom::{self, V3};
use crate::start_rolls::StartInches;
use std::borrow::Cow;

/// The rolled inches that are a move of their own.
pub(crate) fn own_move_in(rolled_in: f64, rules_epoch: u32) -> f64 {
    if rule_on(rules_epoch, PENDING_EPOCH_START_STEP_LIMIT) { rolled_in.max(0.0) } else { 0.0 }
}

/// The same of the member `u` of unit `si`, while the walk of an activation is judged (`State::walk_start`).
pub(crate) fn own_of(state: &State, si: usize, u: usize, rules_epoch: u32) -> f64 {
    if state.walk_start.is_none() { 0.0 } else { own_move_in(state.walk_start.of(state, si, u, rules_epoch), rules_epoch) }
}

/// What each member of unit `si` may go in all where Difficult Terrain holds the unit, as (unit index, inches).
pub(crate) fn caps(state: &State, si: usize, rules_epoch: u32) -> Vec<(usize, f64)> {
    std::iter::once(si).chain(state.attached[si].iter().copied()).map(|u| (u, DIFFICULT_MOVE_CAP_IN + own_of(state, si, u, rules_epoch))).collect()
}

/// `state` while a move with these rolled inches is judged on it.
pub(crate) fn walking<'a>(state: &'a State, rolled: &StartInches, rules_epoch: u32) -> Cow<'a, State> {
    if rolled.is_none() || !rule_on(rules_epoch, PENDING_EPOCH_START_STEP_LIMIT) { return Cow::Borrowed(state); }
    Cow::Owned(State { walk_start: rolled.clone(), ..state.clone() })
}

/// Where a model that goes straight from `from` to `to` in `walked_in` inches has used up the `left_in` rolled ones among them.
/// `None`: not before the end, so no part of this way is under the limit.
pub(crate) fn used_up(from: V3, to: V3, left_in: f64, walked_in: f64) -> Option<V3> {
    if left_in <= 0.0 { return Some(from); }
    (left_in < walked_in).then(|| geom::add(from, geom::mul(geom::sub(to, from), left_in / walked_in)))
}

/// The limit's two parts, for the sentence that names it.
pub(crate) fn said(own_in: f64) -> String {
    if own_in > 0.0 { format!(" ({DIFFICULT_MOVE_CAP_IN:.0}\" and the {own_in:.1}\" rolled)") } else { String::new() }
}

/// The whole limit with its two parts, one decimal where the sum is not whole.
pub(crate) fn most(own_in: f64) -> String {
    let all = DIFFICULT_MOVE_CAP_IN + own_in;
    let places = usize::from((all - all.round()).abs() >= 0.05);
    format!("{all:.places$}\"{}", said(own_in))
}

/// What is left of each model's path (world XZ metres) after its first `first_in` inches, climbs and paid drops counted as the walk
/// counts them. A model that went no further has none. `first_in` empty: the paths as they are. `who` = the member of each model.
pub(crate) fn rest<'a>(state: &State, si: usize, who: &[usize], terrain: &Terrain, paths: &'a [Vec<[f64; 2]>], first_in: &[f64], seams: Seams) -> Cow<'a, [Vec<[f64; 2]>]> {
    if first_in.iter().all(|f| *f <= 0.0) { return Cow::Borrowed(paths); }
    let flies: Vec<bool> = (0..paths.len()).map(|i| has(state, who.get(i).copied().unwrap_or(si), "Flying")).collect();
    let ledges_of = crate::mv::step::ledges_by_flight(terrain, &flies, seams.rules_epoch);
    let drops = state.book(si).vertical_moves;
    Cow::Owned(paths.iter().enumerate().map(|(i, path)| {
        let floor_y = ruin_floor_y(seams, &state.positions[si][i]).filter(|_| drops);
        let paid = |way: &[[f64; 2]]| {
            let fell = if flies[i] || !rule_on(seams.rules_epoch, EPOCH_94_PARITY_BATCH) { 0.0 } else {
                cliff_drop_in(terrain, way, drops, jumps_on(state, si, seams), floor_y).map_or(0.0, |d| d.0) - slab_priced_in(terrain, way, floor_y, seams)
            };
            fell.max(0.0) + crate::mv::step::trail_walk_in_epoch(way, &ledges_of[usize::from(flies[i])], seams.rules_epoch).0
        };
        after(path, first_in.get(i).copied().unwrap_or(0.0), paid)
    }).collect())
}

/// `path` from where `first_in` inches of it are `paid`.
pub(crate) fn after(path: &[[f64; 2]], first_in: f64, paid: impl Fn(&[[f64; 2]]) -> f64) -> Vec<[f64; 2]> {
    if first_in <= 0.0 { return path.to_vec(); }
    let Some(k) = (1..path.len()).find(|&k| paid(&path[..=k]) > first_in) else { return Vec::new() };
    let (a, b) = (path[k - 1], path[k]);
    let at = |t: f64| [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
    let (mut from, mut to) = (0.0, 1.0);
    for _ in 0..20 {
        let mid = (from + to) / 2.0;
        let way: Vec<_> = path[..k].iter().copied().chain([at(mid)]).collect();
        if paid(&way) <= first_in { from = mid } else { to = mid }
    }
    std::iter::once(at(from)).chain(path[k..].iter().copied()).collect()
}
