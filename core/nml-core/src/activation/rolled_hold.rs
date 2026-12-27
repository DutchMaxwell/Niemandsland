//! The rolled inches of an activation move on a Hold (`PENDING_EPOCH_BOUNDING_ON_HOLD`): the unit keeps its Hold and has moved.
use super::{rule_on, BlockPose, Input, State, DROP_FLOOR_IN, INCHES_TO_METERS};
use crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
use crate::sim::{ADVANCE, HOLD, RUSH};

/// Does a move declared as `declared` (a Hold too: the table's shot declares it for a unit that stepped) that walked `walked_in` inches, its furthest model, stay a Hold on `rolled_in` rolled inches?
pub(crate) fn within_roll(declared: i64, walked_in: f64, rolled_in: f64, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_BOUNDING_ON_HOLD) && matches!(declared, HOLD | ADVANCE | RUSH) && rolled_in > 0.0 && walked_in <= rolled_in + DROP_FLOOR_IN
}

/// The inches `u`'s placement walked, its furthest model: each trail, else the straight line from `start`; a block placed by its
/// pose walks what its centre does (a turn is no walk). A placement that does not match its start proves nothing.
pub(crate) fn walked_in(state: &State, u: usize, start: &[[f64; 3]], placed: &[[f64; 3]], trails: &[Vec<[f64; 2]>], pose: Option<BlockPose>) -> f64 {
    let far = |a: [f64; 2], b: [f64; 2]| (a[0] - b[0]).hypot(a[1] - b[1]) / INCHES_TO_METERS;
    if let Some((block, pose)) = crate::regiment::block(state, u).zip(pose) {
        let ((s, c), deep) = (pose.facing_rad.sin_cos(), block.half_extents[1]);
        return far([block.centre[0], block.centre[2]], [pose.anchor[0] - s * deep, pose.anchor[2] - c * deep]);
    }
    if start.len() != placed.len() {
        return f64::INFINITY;
    }
    let way = |i: usize| match trails.get(i).filter(|t| t.len() > 1) {
        Some(t) => t.windows(2).map(|w| far(w[0], w[1])).sum(),
        None => far([start[i][0], start[i][2]], [placed[i][0], placed[i][2]]),
    };
    (0..placed.len()).map(way).fold(0.0, f64::max)
}

/// The inches walked when the declared move of transcript `t` moved and stayed inside the inches rolled at the start.
pub(super) fn step(state: &State, u: usize, declared: i64, start: &[[f64; 3]], t: &[Input], rules_epoch: u32) -> Option<f64> {
    let rolled = t.iter().find_map(|x| match x { Input::Paid { bounding_in, .. } => Some(*bounding_in), _ => None })?;
    let (placed, trails, pose) = t.iter().rev().find_map(|x| match x { Input::Placed { at, trails, pose } => Some((at, trails, *pose)), _ => None })?;
    let walked = walked_in(state, u, start, placed, trails, pose);
    (walked > DROP_FLOOR_IN && within_roll(declared, walked, rolled, rules_epoch)).then_some(walked)
}
