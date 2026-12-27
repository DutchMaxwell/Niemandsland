//! The rolled inches of an activation move on a Hold (`PENDING_EPOCH_BOUNDING_ON_HOLD`): the unit keeps its Hold and has moved.
use super::{rule_on, Drop, Input, Seams, State, Terrain, Walk, DROP_FLOOR_IN, INCHES_TO_METERS};
use crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
use crate::sim::{ADVANCE, HOLD, RUSH};

/// Does a move declared as `declared` (a Hold too: the table's shot declares it for a unit that stepped) that walked `walked_in` inches, its furthest model, stay a Hold on `rolled_in` rolled inches?
pub(crate) fn within_roll(declared: i64, walked_in: f64, rolled_in: f64, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_BOUNDING_ON_HOLD) && matches!(declared, HOLD | ADVANCE | RUSH) && rolled_in > 0.0 && walked_in <= rolled_in + DROP_FLOOR_IN
}

/// The inches `u`'s move to `drop.placed` walked, as the drop's judge counts them (`walk_models`: the furthest model's trail,
/// climbs and paid drops in, an uncounted jump out; no trail: the straight line). A block placed by its pose walks what its
/// centre does (a turn is no walk). A placement that does not match, or a way the judge refuses, proves no step.
pub(crate) fn walked_in(state: &State, u: usize, drop: &Drop, seams: Seams, terrain: &Terrain) -> f64 {
    if let Some((block, pose)) = crate::regiment::block(state, u).zip(drop.pose) {
        let ((s, c), deep) = (pose.facing_rad.sin_cos(), block.half_extents[1]);
        return (block.centre[0] - pose.anchor[0] + s * deep).hypot(block.centre[2] - pose.anchor[2] + c * deep) / INCHES_TO_METERS;
    }
    if state.positions[u].len() != drop.placed.len() {
        return f64::INFINITY;
    }
    super::walk_models(state, u, "", None, seams, terrain, drop, &mut Walk::default()).map_or(f64::INFINITY, |w| w.x)
}

/// The inches walked when the declared move of transcript `t` moved and stayed inside the inches rolled at the start.
pub(super) fn step(state: &State, u: usize, declared: i64, t: &[Input], seams: Seams, terrain: &Terrain) -> Option<f64> {
    let rolled = t.iter().find_map(|x| match x { Input::Paid { bounding_in, .. } => Some(*bounding_in), _ => None })?;
    let (placed, trails, pose) = t.iter().rev().find_map(|x| match x { Input::Placed { at, trails, pose } => Some((at, trails, *pose)), _ => None })?;
    if !within_roll(declared, 0.0, rolled, seams.rules_epoch) {
        return None; // nothing to measure: below the epoch, without a roll, or no move that could keep a Hold
    }
    let drop = Drop { mode: declared, placed: placed.clone(), trails: trails.clone(), pose, bounding_in: rolled, ..Default::default() };
    let walked = walked_in(state, u, &drop, seams, terrain);
    (walked > DROP_FLOOR_IN && within_roll(declared, walked, rolled, seams.rules_epoch)).then_some(walked)
}
