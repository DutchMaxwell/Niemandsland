//! AoF: Regiments v3.6.1, Hold and Pivoting: a Hold turns the block by up to 180 degrees on the spot, and what happens
//! during a turn is not movement. The player never picks Hold (Start always declares Advance), so from the block-move
//! epoch the block's centre says it.
use super::{placed_chain_len, rule_on, BlockPose, DROP_FLOOR_IN, INCHES_TO_METERS};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE;
use crate::regiment::{block, Block};
use crate::sim::{ADVANCE, HOLD, RUSH};
use crate::state::State;

/// HOLD for a declared Advance or Rush whose `placed` models, a joined Hero's among them (he turns with the block at every
/// epoch), only turned about the centre of `u`'s block; else `declared`.
pub(super) fn kind(state: &State, u: usize, declared: i64, placed: &[[f64; 3]], pose: Option<BlockPose>, rules_epoch: u32) -> i64 {
    let open = rule_on(rules_epoch, PENDING_EPOCH_AOFR_BLOCK_MOVE) && matches!(declared, ADVANCE | RUSH);
    let Some((from, pose)) = block(state, u).zip(pose).filter(|_| open) else { return declared };
    let to = Block { facing_rad: pose.facing_rad, ..from };
    let near = |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[2] - b[2]) <= DROP_FLOOR_IN * INCHES_TO_METERS;
    let heroes = state.attached[u].iter().filter(|_| placed.len() == placed_chain_len(state, u));
    let start: Vec<&[f64; 3]> = std::iter::once(&u).chain(heroes).flat_map(|&m| &state.positions[m]).collect();
    let turned_only = near(pose.anchor, to.to_world([0.0, from.half_extents[1]])) && start.len() == placed.len()
        && start.into_iter().zip(placed).all(|(a, b)| near(to.to_world(from.to_local(*a)), *b));
    if turned_only { HOLD } else { declared }
}
