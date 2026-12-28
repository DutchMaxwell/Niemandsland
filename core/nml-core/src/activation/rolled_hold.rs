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
    walked_each(state, u, drop, seams, terrain).map_or(f64::INFINITY, |walked| walked.into_iter().map(|w| w.1).fold(0.0, f64::max))
}

/// The same for each model, with the member it belongs to; one entry for a unit that moves by its own rules. `None` proves no step.
fn walked_each(state: &State, u: usize, drop: &Drop, seams: Seams, terrain: &Terrain) -> Option<Vec<(usize, f64)>> {
    if let Some((block, pose)) = crate::regiment::block(state, u).zip(drop.pose) {
        let ((s, c), deep) = (pose.facing_rad.sin_cos(), block.half_extents[1]);
        let centre = [pose.anchor[0] - s * deep, block.centre[1], pose.anchor[2] - c * deep];
        if (centre[0] - block.centre[0]).hypot(centre[2] - block.centre[2]) <= DROP_FLOOR_IN * INCHES_TO_METERS { return Some(vec![(u, 0.0)]); } // a turn on the spot
        let (to, legs) = (crate::regiment_move::Pose { centre, facing_rad: pose.facing_rad }, crate::regiment_move::Mode::Advance);
        let mv = crate::regiment_move::check(state, u, "", to, legs, 1e9).ok()?;
        return crate::regiment_terrain::block_terrain(state, u, "", seams, terrain, &mv).ok().map(|w| vec![(u, w.walked_in.into_iter().fold(0.0, f64::max))]);
    }
    let u = super::standing_member(state, u, seams).unwrap_or(u); // a joined Hero alone is the unit
    // each model by the rules of its own member, the joined Heroes counted in
    let who = crate::model_allowance::owners(state, u, drop.placed.len(), seams.rules_epoch);
    let whole = super::with_heroes(state, u, drop.placed.len(), seams.rules_epoch);
    let state = whole.as_ref().unwrap_or(state);
    if state.positions[u].len() != drop.placed.len() { return None; }
    let mut walk = Walk { who: who.clone(), ..Walk::default() };
    let x = super::walk_models(state, u, "", None, seams, terrain, drop, &mut walk).ok()?.x;
    Some(if who.is_empty() { vec![(u, x)] } else { who.into_iter().zip(walk.used_in).collect() })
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
    let rolled = t.iter().find_map(|x| match x { Input::Paid { bounding_in, .. } => Some(bounding_in.clone()), _ => None }).unwrap_or_default();
    let placed = t.iter().rev().find_map(|x| match x { Input::Placed { at, trails, pose, .. } => Some((at, trails, *pose)), _ => None });
    let Some((placed, trails, pose)) = placed.filter(|_| within_roll(declared, 0.0, rolled.most(), seams.rules_epoch)) else { return Way::Unmeasured };
    let drop = Drop { mode: declared, placed: placed.clone(), trails: trails.clone(), pose, ..Default::default() };
    let Some(walked) = walked_each(state, u, &drop, seams, terrain) else { return Way::Over };
    let most = walked.iter().map(|w| w.1).fold(0.0, f64::max);
    // each model inside the roll of its own member; who rolled nothing has stood
    let inside = |&(who, inches): &(usize, f64)| inches <= DROP_FLOOR_IN || within_roll(declared, inches, rolled.of(state, u, who, seams.rules_epoch), seams.rules_epoch);
    match walked.iter().all(inside) {
        _ if most <= DROP_FLOOR_IN => Way::Unmeasured,
        true => Way::Stepped(most),
        false => Way::Over,
    }
}
