//! A unit's spell tokens: its income per round, its starting tokens and the round refill. The table asks here
//! (`NmlCore.caster_tokens`), the core's round start refills through `refill` (`rollout::round_start_refresh`).
//!
//! GF / AoF Core Rules v3.6.1, Caster(X): "Gets X spell tokens at the start of each round, but can't have more than 6 at
//! once." Army books v3.6.1, Caster Group: "Pick one model with this rule in this unit to have Caster(X), where X is the
//! total number of models with this rule in this unit. ... The caster loses all unspent spell tokens at the end of the
//! round." GF: Firefight / AoF: Skirmish army books v3.6.1, Caster Group: the model counts as Caster(1). Spell
//! Accumulator(X): "Gets X accumulator tokens at the start of each round, but can't hold more than 6 tokens at once."

use crate::rules::{book, has_special_rule, unit_rating};

/// Caster(X) / Spell Accumulator(X): "can't have more than 6 at once".
pub const CASTER_POINTS_CAP: i64 = 6;

/// Whether the unit's tokens reset to its bearer count each round (Caster Group) instead of accumulating.
pub fn is_group(rules: &[String]) -> bool {
    has_special_rule(rules, "Caster Group")
}

/// The tokens the unit gets per round: its Caster(X), else a Caster Group's living models (every model of a Caster Group
/// unit carries the rule; the skirmish books count it as Caster(1) from their epoch on), else its Spell Accumulator(X);
/// 0 for any other unit. This is also its starting tokens.
pub fn value(rules: &[String], alive: i64, system: &str, rules_epoch: u32) -> i64 {
    match unit_rating(rules, "Caster") {
        x if x > 0 => x,
        _ if is_group(rules) => if book(system).caster_group_one_at(rules_epoch) { 1 } else { alive.max(0) },
        _ => unit_rating(rules, "Spell Accumulator"),
    }
}

/// The Spell Accumulator(X) income of a model that has caster tokens too: those tokens are a pool of their own beside
/// `value`. 0 for a model with one of the two rules only.
pub fn lends_value(rules: &[String]) -> i64 {
    if unit_rating(rules, "Caster") > 0 || is_group(rules) { unit_rating(rules, "Spell Accumulator") } else { 0 }
}

/// The tokens after the round-start refill: a Caster Group resets to its living models (the skirmish books accumulate its
/// Caster(1) instead), any other unit with an income adds it up to the cap, a unit without one keeps what it holds.
pub fn refill(current: i64, per_round: i64, group: bool, alive: i64, system: &str, rules_epoch: u32) -> i64 {
    if group && !book(system).caster_group_one_at(rules_epoch) {
        alive
    } else if per_round > 0 {
        (current + per_round).min(CASTER_POINTS_CAP)
    } else {
        current
    }
}

#[cfg(test)]
#[path = "tests/caster_tokens.rs"]
mod tests;
