//! Caster Group (GF / AoF army books v3.6.1): one living model of a Caster Group unit is its caster bearer. The unit
//! keeps one spell-token pool (`State::casts`), which moves with the bearer and retires with the last one; this group's
//! first cast attempt locks the bearer for the game. The skirmish books' Caster Group (Caster(1), accumulating pool) stays on
//! the unit-level reading and never takes a bearer. Gated by `PENDING_EPOCH_CASTER_GROUP`.

use crate::acts::{rule_on, PENDING_EPOCH_CASTER_GROUP};
use crate::rules::{book, has_special_rule};
use crate::state::{Profile, State};

pub(crate) const CLEARED: usize = usize::MAX;

/// Whether `profile` is a Caster Group unit this rule reads: `gf` or `aof` only, from the pending epoch on.
pub fn eligible(profile: &Profile, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_CASTER_GROUP)
        && matches!(book(&profile.game_system).system, "gf" | "aof")
        && has_special_rule(&profile.special_rules, "Caster Group")
}

/// Whether unit `unit` of `state` is an eligible Caster Group unit at `rules_epoch`.
pub fn unit_eligible(state: &State, unit: usize, rules_epoch: u32) -> bool {
    state.roster.profile.get(unit).and_then(|&pi| state.profiles.list.get(pi)).is_some_and(|p| eligible(p, rules_epoch))
}

fn alive_slot(state: &State, unit: usize, slot: usize) -> bool {
    slot < state.positions.get(unit).map_or(0, Vec::len)
        && state.wounds.get(unit).and_then(|w| w.get(slot)).is_none_or(|&w| w > 0)
}

/// The live caster bearer of `unit`, or `None` when the unit is not eligible or its last model has fallen.
pub fn bearer(state: &State, unit: usize, rules_epoch: u32) -> Option<usize> {
    if !unit_eligible(state, unit, rules_epoch) {
        return None;
    }
    state.caster_bearer.get(unit).copied().flatten().filter(|&slot| alive_slot(state, unit, slot))
}

/// Keep the bearer of `unit` alive: a missing, dead or out-of-range bearer falls back to the default bearer; a unit
/// with no living model retires its token pool. The commitment flag is preserved. A no-op for every other unit.
pub fn sync(state: &mut State, unit: usize, rules_epoch: u32) {
    if !unit_eligible(state, unit, rules_epoch) {
        return;
    }
    if state.caster_bearer.len() <= unit {
        state.caster_bearer.resize(unit + 1, None);
    }
    if state.caster_committed.len() <= unit {
        state.caster_committed.resize(unit + 1, false);
    }
    if state.positions.get(unit).is_none_or(|p| p.is_empty()) {
        state.caster_bearer[unit] = None;
        if let Some(c) = state.casts.get_mut(unit) {
            *c = 0;
        }
        return;
    }
    let cur = state.caster_bearer[unit].filter(|&slot| slot == CLEARED || alive_slot(state, unit, slot));
    state.caster_bearer[unit] = cur.or_else(|| (0..state.positions[unit].len()).find(|&slot| alive_slot(state, unit, slot)));
}

/// Lock the bearer on this group's first committed cast attempt (its cast die is rolled), even if it fails.
/// Returns true only on the attempt that sets the flag.
pub fn commit(state: &mut State, unit: usize, rules_epoch: u32) -> bool {
    if !unit_eligible(state, unit, rules_epoch) {
        return false;
    }
    if state.caster_committed.len() <= unit {
        state.caster_committed.resize(unit + 1, false);
    }
    if state.caster_committed[unit] {
        return false;
    }
    sync(state, unit, rules_epoch);
    let ok = bearer(state, unit, rules_epoch).is_some();
    state.caster_committed[unit] = ok;
    ok
}

/// Whether the bearer of `unit` is locked (the first cast attempt has committed).
pub fn committed(state: &State, unit: usize, rules_epoch: u32) -> bool {
    unit_eligible(state, unit, rules_epoch) && state.caster_committed.get(unit).copied().unwrap_or(false)
}

/// Shift the bearer past a model removed from `unit` at `removed`; a bearer removed there is left for `sync` to replace.
pub fn compact(state: &mut State, unit: usize, removed: usize) {
    if let Some(entry) = state.caster_bearer.get_mut(unit) {
        *entry = entry.and_then(|s| if s == CLEARED { Some(s) } else if s == removed { None } else { Some(s - usize::from(s > removed)) });
    }
}

/// Shift the bearer past a model restored at the front of `unit` (slot 0): the same living model stays the bearer.
pub fn inserted_front(state: &mut State, unit: usize) {
    if let Some(Some(slot)) = state.caster_bearer.get_mut(unit) {
        *slot += usize::from(*slot != CLEARED);
    }
}

#[cfg(test)]
#[path = "tests/caster_group.rs"]
mod tests;
