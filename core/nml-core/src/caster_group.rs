//! Caster Group (GF / AoF army books v3.6.1): one living model of a Caster Group unit is its caster bearer. The unit
//! keeps one spell-token pool (`State::casts`), which moves with the bearer and retires with the last one; this group's
//! first cast attempt locks the bearer for the game. The skirmish books' Caster Group (Caster(1), accumulating pool) stays on
//! the unit-level reading and never takes a bearer. Gated by `PENDING_EPOCH_CASTER_GROUP`.

use crate::acts::{rule_on, PENDING_EPOCH_CASTER_GROUP};
use crate::rules::{book, has_special_rule};
use crate::state::{Profile, State};
use std::rc::Rc;

pub const CLEARED: usize = usize::MAX;

/// Whether `profile` is a Caster Group unit this rule reads: `gf`, `aof` or `aofr`, from the pending epoch on.
pub fn eligible(profile: &Profile, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, PENDING_EPOCH_CASTER_GROUP)
        && matches!(book(&profile.game_system).system, "gf" | "aof" | "aofr")
        && has_special_rule(&profile.special_rules, "Caster Group")
}

/// Whether unit `unit` of `state` is an eligible Caster Group unit at `rules_epoch`.
pub fn unit_eligible(state: &State, unit: usize, rules_epoch: u32) -> bool {
    state.roster.profile.get(unit).and_then(|&pi| state.profiles.list.get(pi)).is_some_and(|p| eligible(p, rules_epoch))
}

fn alive_slot(state: &State, unit: usize, slot: usize) -> bool {
    state.wounds.get(unit).and_then(|w| w.get(slot)).is_some_and(|&w| w > 0)
}

/// The card's model number for `slot` (`model_numbers` is slot-aligned before a removal); `None` for a returned model
/// without a known card number, and `Some(slot + 1)` when the unit supplied no number list.
pub fn model_number(state: &State, unit: usize, slot: usize) -> Option<i64> {
    match state.model_numbers.get(unit) {
        Some(n) if !n.is_empty() => n.get(slot).copied().filter(|&n| n > 0),
        _ => Some((slot + 1) as i64),
    }
}

/// The card's model number from the board's own slot-aligned list; `None` when no list was supplied, so a
/// caller that locks a model never guesses `slot + 1` after a model may have fallen.
pub fn supplied_model_number(state: &State, unit: usize, slot: usize) -> Option<i64> {
    state.model_numbers.get(unit).and_then(|n| n.get(slot)).copied().filter(|&n| n > 0)
}

pub fn model_label(state: &State, unit: usize, slot: usize) -> String {
    match model_number(state, unit, slot) {
        Some(n) => format!("model {n}"),
        None => "a returned model".into(),
    }
}

fn living_slot(state: &State, unit: usize) -> Option<usize> {
    state.wounds.get(unit).and_then(|w| w.iter().position(|&w| w > 0))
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
    sync_after(state, unit, rules_epoch, None);
}

fn sync_after(state: &mut State, unit: usize, rules_epoch: u32, fallen: Option<usize>) {
    if !unit_eligible(state, unit, rules_epoch) {
        return;
    }
    if state.caster_bearer.len() <= unit {
        state.caster_bearer.resize(unit + 1, None);
    }
    if state.caster_committed.len() <= unit {
        state.caster_committed.resize(unit + 1, false);
    }
    let cur = state.caster_bearer[unit];
    let old = fallen.or_else(|| cur.filter(|&slot| slot != CLEARED && !alive_slot(state, unit, slot)));
    let tokens = state.casts.get(unit).copied().unwrap_or(0);
    let living = living_slot(state, unit);
    if let Some(new_slot) = living {
        let keep = if fallen.is_some() {
            None
        } else {
            cur.filter(|&slot| slot == CLEARED || alive_slot(state, unit, slot))
        };
        let new = keep.or(Some(new_slot));
        state.caster_bearer[unit] = new;
        if let (Some(old), Some(new_slot)) = (old, new) {
            if fallen.is_some() || new_slot != old {
                let new_slot = match fallen {
                    Some(removed) if new_slot >= removed => new_slot + 1,
                    _ => new_slot,
                };
                let name = state.profile(unit).name.clone();
                let line = format!(
                    "Caster Group: {name} - {} fell, {} takes over with {tokens} spell token{}.",
                    model_label(state, unit, old), model_label(state, unit, new_slot), if tokens == 1 { "" } else { "s" }
                );
                say_group(state, unit, line);
            }
        }
        return;
    }
    state.caster_bearer[unit] = None;
    if let Some(c) = state.casts.get_mut(unit) {
        *c = 0;
    }
    if old.is_some() || tokens > 0 {
        let name = state.profile(unit).name.clone();
        let line = match old {
            Some(old) => format!(
                "Caster Group: {name} - {} fell and the pool of {tokens} spell token{} retired.",
                model_label(state, unit, old), if tokens == 1 { "" } else { "s" }
            ),
            None => format!(
                "Caster Group: {name} - the last caster fell and the pool of {tokens} spell token{} retired.",
                if tokens == 1 { "" } else { "s" }
            ),
        };
        say_group(state, unit, line);
    }
}

fn say_group(state: &mut State, unit: usize, line: String) {
    if !rule_on(state.command_epoch, PENDING_EPOCH_CASTER_GROUP) {
        return;
    }
    let side = state.player.get(unit).copied().unwrap_or(0);
    state.cast_events.push(Rc::new(serde_json::json!({ "rule": "Caster Group", "log": line, "side": side })));
}

/// Add the Caster Group log lines raised since `before` to the tray, so the table's battle log shows each once.
pub(crate) fn emit_logs(before: &State, after: &State, tray: &mut crate::dice::Tray) {
    for e in after.cast_events.iter().skip(before.cast_events.len()) {
        if e.get("rule").and_then(|v| v.as_str()) != Some("Caster Group") {
            continue;
        }
        let Some(text) = e.get("log").and_then(|v| v.as_str()) else { continue };
        let side = e.get("side").and_then(|v| v.as_i64()).unwrap_or(0);
        let text = text.to_string();
        tray.say(|| crate::logline::LogLine {
            rule: "Caster Group", category: crate::logline::Category::General, side, text: text.clone(), detail: None,
        });
    }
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

/// Shift the bearer past a model removed from `unit` at `removed`; a bearer removed there hands over at once (or the
/// pool retires with the last model) from the pending epoch on. Every removal passes through `State::kit_remove`.
pub fn compact(state: &mut State, unit: usize, removed: usize) {
    let old = state.caster_bearer.get(unit).copied().flatten();
    let fallen = old.filter(|&s| s != CLEARED && s == removed);
    if let Some(entry) = state.caster_bearer.get_mut(unit) {
        *entry = entry.and_then(|s| if s == CLEARED { Some(s) } else if s == removed { None } else { Some(s - usize::from(s > removed)) });
    }
    sync_after(state, unit, state.command_epoch, fallen);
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
