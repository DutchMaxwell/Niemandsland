//! The rolled inches of an activation move on a Hold (`PENDING_EPOCH_BOUNDING_ON_HOLD`): the unit keeps its Hold and has moved.
use super::{rule_on, Drop, Input, Seams, State, Terrain, Walk, DROP_FLOOR_IN, INCHES_TO_METERS};
use crate::{acts::PENDING_EPOCH_BOUNDING_ON_HOLD, sim::{ADVANCE, HOLD, RUSH}};

/// Does a move declared as `declared` (a Hold too: the table's shot declares it for a unit that stepped) that walked `walked_in` inches, its furthest model, stay a Hold on `rolled_in` rolled inches?
pub(crate) fn within_roll(declared: i64, walked_in: f64, rolled_in: f64, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_BOUNDING_ON_HOLD) && matches!(declared, HOLD | ADVANCE | RUSH) && rolled_in > 0.0 && walked_in <= rolled_in + DROP_FLOOR_IN
}

/// The inches `u`'s move to `drop.placed` walked, as the drop's judge counts them (`walk_models`: the furthest model's trail,
/// climbs and paid drops in, an uncounted jump out; no trail: the straight line). A block placed by its pose spends what its two
/// legs cost its models (paid ground in; the turn between them is no walk). A placement that does not match, or a way the judge refuses, proves no step.
pub(crate) fn walked_in(state: &State, u: usize, drop: &Drop, seams: Seams, terrain: &Terrain) -> f64 {
    let held = crate::regiment::walked(state, u, drop.pose);   // a rank lost on the way changes no measured inch
    let state = held.as_ref();
    if let Some((block, pose)) = crate::regiment::block(state, u).zip(drop.pose) {
        let ((s, c), deep) = (pose.facing_rad.sin_cos(), block.half_extents[1]);
        let centre = [pose.anchor[0] - s * deep, block.centre[1], pose.anchor[2] - c * deep];
        if (centre[0] - block.centre[0]).hypot(centre[2] - block.centre[2]) <= DROP_FLOOR_IN * INCHES_TO_METERS { return 0.0; } // a turn on the spot
        let (to, legs) = (crate::regiment_move::Pose { centre, facing_rad: pose.facing_rad }, crate::regiment_move::Mode::Advance);
        let Ok(mv) = crate::regiment_move::check(state, u, "", to, legs, 1e9) else { return f64::INFINITY };
        return crate::regiment_terrain::block_terrain(state, u, "", seams, terrain, &mv).map_or(f64::INFINITY, |w| w.walked_in.into_iter().fold(0.0, f64::max));
    }
    let u = super::standing_member(state, u, seams).unwrap_or(u); // a joined Hero alone is the unit
    // each model by the rules of its own member, the joined Heroes counted in
    let who = crate::model_allowance::owners(state, u, drop.placed.len(), seams.rules_epoch);
    let whole = super::with_heroes(state, u, drop.placed.len(), seams.rules_epoch);
    let state = whole.as_ref().unwrap_or(state);
    if state.positions[u].len() != drop.placed.len() { return f64::INFINITY; }
    super::walk_models(state, u, "", None, seams, terrain, drop, &mut Walk { who, ..Walk::default() }).map_or(f64::INFINITY, |w| w.x)
}

/// What the open placement walked, read against the inches rolled.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(super) enum Way {
    /// Nothing walked, or no roll to read it against: the two ends speak (`effective_kind`).
    Unmeasured,
    /// Inside the roll: the unit keeps its Hold and has moved.
    Stepped(f64),
    /// Past the roll: the declared move, also when it ends where it started.
    Over,
}

pub(super) fn way(state: &State, u: usize, declared: i64, t: &[Input], seams: Seams, terrain: &Terrain) -> Way {
    let rolled = t.iter().find_map(|x| match x { Input::Paid { bounding_in, .. } => Some(*bounding_in), _ => None }).unwrap_or(0.0);
    let placed = t.iter().rev().find_map(|x| match x { Input::Placed { at, trails, pose, .. } => Some((at, trails, *pose)), _ => None });
    let Some((placed, trails, pose)) = placed.filter(|_| within_roll(declared, 0.0, rolled, seams.rules_epoch)) else { return Way::Unmeasured };
    let drop = Drop { mode: declared, placed: placed.clone(), trails: trails.clone(), pose, bounding_in: rolled, ..Default::default() };
    match walked_in(state, u, &drop, seams, terrain) {
        walked if walked <= DROP_FLOOR_IN => Way::Unmeasured,
        walked if within_roll(declared, walked, rolled, seams.rules_epoch) => Way::Stepped(walked),
        _ => Way::Over,
    }
}
