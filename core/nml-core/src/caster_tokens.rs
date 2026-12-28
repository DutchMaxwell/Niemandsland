//! A unit's spell tokens: its income per round, its starting tokens and the round refill. The table asks here
//! (`NmlCore.caster_tokens`), the core's round start refills through `refill` (`rollout::round_start_refresh`).
//!
//! Sources: GF / AoF Core Rules v3.6.1, Caster(X) (X tokens per round, at most 6 held); army books v3.6.1, Caster
//! Group (one model of the unit gains Caster with X = the unit's carriers, unspent tokens lost at the round's end); GF:
//! Firefight / AoF: Skirmish army books v3.6.1, Caster Group (counts as Caster(1)); Spell Accumulator(X) (X
//! accumulator tokens per round, at most 6 held).

use crate::acts::{rule_on, PENDING_EPOCH_CASTER_GROUP};
use crate::rules::{book, has_special_rule, unit_rating};

/// Most spell or accumulator tokens a unit can hold at once (Core Rules v3.6.1).
pub const CASTER_POINTS_CAP: i64 = 6;

/// Whether the unit's tokens reset to its bearer count each round (Caster Group) instead of accumulating.
pub fn is_group(rules: &[String]) -> bool {
    has_special_rule(rules, "Caster Group")
}

/// The rating X of the unit's Caster(X): its printed Caster(X), else a Caster Group's living carriers (the skirmish
/// books count it as Caster(1) from their epoch on), else its Spell Accumulator(X); 0 for any other unit.
pub fn value(rules: &[String], alive: i64, system: &str, rules_epoch: u32) -> i64 {
    match unit_rating(rules, "Caster") {
        x if x > 0 => x,
        _ if is_group(rules) => if book(system).caster_group_one_at(rules_epoch) { 1 } else { alive.max(0) },
        _ => unit_rating(rules, "Spell Accumulator"),
    }
}

fn capped_group(alive: i64, rules_epoch: u32) -> i64 {
    if rule_on(rules_epoch, PENDING_EPOCH_CASTER_GROUP) { alive.clamp(0, CASTER_POINTS_CAP) } else { alive.max(0) }
}

/// The tokens the unit gets per round and starts with: its rating, with a mass-battle Caster Group pool cut to
/// `CASTER_POINTS_CAP` from the pending Caster Group epoch.
pub fn income(rules: &[String], alive: i64, system: &str, rules_epoch: u32) -> i64 {
    let raw = value(rules, alive, system, rules_epoch);
    if is_group(rules) && !book(system).caster_group_one_at(rules_epoch) { capped_group(raw, rules_epoch) } else { raw }
}

/// The Spell Accumulator(X) income of a model that has caster tokens too: those tokens are a pool of their own beside
/// `value`. 0 for a model with one of the two rules only.
pub fn lends_value(rules: &[String]) -> i64 {
    if unit_rating(rules, "Caster") > 0 || is_group(rules) { unit_rating(rules, "Spell Accumulator") } else { 0 }
}

/// The tokens after the round-start refill: a Caster Group resets to its living models (the skirmish books accumulate its
/// Caster(1) instead; from the pending Caster Group epoch the mass-battle group caps at `CASTER_POINTS_CAP`), any other
/// unit with an income adds it up to the cap, a unit without one keeps what it holds.
pub fn refill(current: i64, per_round: i64, group: bool, alive: i64, system: &str, rules_epoch: u32) -> i64 {
    if group && !book(system).caster_group_one_at(rules_epoch) {
        capped_group(alive, rules_epoch)
    } else if per_round > 0 {
        (current + per_round).min(CASTER_POINTS_CAP)
    } else {
        current
    }
}

#[cfg(test)]
#[path = "tests/caster_tokens.rs"]
mod tests;
