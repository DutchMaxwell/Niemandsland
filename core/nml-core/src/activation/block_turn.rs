//! AoF: Regiments v3.6.1, Hold and Pivoting: a Hold turns the block by up to 180 degrees on the spot, and what happens
//! during a turn is not movement. The player never picks Hold (Start always declares Advance), so from the block-move
//! epoch the block's centre says it.
use super::{placed_chain_len, rule_on, BlockPose, DROP_FLOOR_IN, INCHES_TO_METERS};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE;
use crate::regiment::{block, Block};
use crate::sim::{ADVANCE, HOLD, RUSH};
use crate::state::State;

/// The block of `u` that a declared Hold, Advance or Rush can turn on the spot, from the block-move epoch. A Shaken unit
/// only idles (p.12): it never takes this way.
pub(super) fn open(state: &State, u: usize, declared: i64, rules_epoch: u32) -> Option<Block> {
    block(state, u).filter(|_| rule_on(rules_epoch, PENDING_EPOCH_AOFR_BLOCK_MOVE) && matches!(declared, HOLD | ADVANCE | RUSH)
        && !crate::sim::whole_unit_shaken(state, u, rules_epoch))
}

/// `Some` when `placed`, a joined Hero's models among them (he turns with the block at every epoch), only turned about the
/// centre of `u`'s block, within the drop floor: that turn about the START's centre and the models where it puts them,
/// whatever the hand drifted. It is a Hold, and every judge and landing takes this pose instead of the drop.
pub(crate) fn turned(state: &State, u: usize, declared: i64, placed: &[[f64; 3]], pose: Option<BlockPose>, rules_epoch: u32)
    -> Option<(BlockPose, Vec<[f64; 3]>)> {
    let held = crate::regiment::walked(state, u, pose);   // a rank lost on the way moves no centre of the turn
    let state = held.as_ref();
    let (from, pose) = open(state, u, declared, rules_epoch).zip(pose)?;
    let to = Block { facing_rad: pose.facing_rad, ..from };
    let near = |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[2] - b[2]) <= DROP_FLOOR_IN * INCHES_TO_METERS;
    let heroes = state.attached[u].iter().filter(|_| placed.len() == placed_chain_len(state, u));
    let start: Vec<&[f64; 3]> = std::iter::once(&u).chain(heroes).flat_map(|&m| &state.positions[m]).collect();
    let at: Vec<[f64; 3]> = start.iter().map(|&&p| { let w = to.to_world(from.to_local(p)); [w[0], p[1], w[2]] }).collect();
    let anchor = to.to_world([0.0, from.half_extents[1]]);
    let held = near(pose.anchor, anchor) && at.len() == placed.len() && at.iter().zip(placed).all(|(a, b)| near(*a, *b));
    held.then_some((BlockPose { anchor, ..pose }, at))
}
