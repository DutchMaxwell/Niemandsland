//! Delayed Action ("Pass Turn") in the core's own alternation (ticket CORE-DELAYED-ACTION).
//!
//! The table offers the pass step in both of its alternations: the human-facing pump and the both-AI arena driver
//! (`main._solo_run_both_ai_round`, which asks `_solo_ai_delayed_action_pass` before every activation of the side
//! whose turn it really is). The core's played game loop (`selfplay._play_round`) never asked, so every headless game
//! played without the rule. This module is the decision and the bookkeeping; the loop asks it once per turn.
//!
//! THE RULE, paraphrased: once per round, while the opponent has strictly more units left to activate than you, a unit
//! with a Delayed Action model may hand the turn over instead of activating; it stays un-activated and acts later.
//!
//! THE AI CHOICE is the table's `SoloController.delayed_action_pass_choice`, step for step:
//!   1. carriers = own un-activated units (on the table, not a joined hero) with a living Delayed Action member (the
//!      unit or a joined hero) that have not passed this round (`delayed_action_round`);
//!   2. the surplus guard: opponent left > own left, strictly (antisymmetric, so two sides never pass back and forth);
//!   3. the prize = the most valuable own un-activated unit (points, else living models; first wins a tie);
//!   4. a threat = the first opposing un-activated unit that sees the prize and reaches it (base-edge gap within the
//!      larger of its rush band and its longest weapon range plus its range bonus);
//!   5. the passer = the prize when it is a carrier, else the first carrier.
//!
//! DECLARED SIMPLIFICATIONS (stated, not silent): the reach reads the core's evaluator bands (`live_bands_of`) and the
//! profile weapons plus the Royal Legion range stamp, not a live spell range token; the gap is the engage gap of the
//! core's charge test (no 4" vertical filter); sight is the state's own `sees` row AND the `los_pairs` matrix.
//!
//! Gated on `EPOCH_114_DELAYED_ACTION`: a game below it plays exactly as before (no pass is ever offered).

use crate::acts::rule_on;
use crate::io::Seams;
use crate::logline::{Category, LogLine};
use crate::state::State;
use crate::unit::UnitStatic;

/// The epoch from which the core's alternation carries the pass step, frozen in the EPOCH 114 BATCH
/// (`acts::EPOCH_114_ARRIVAL_LAYOUT`; copy: `AiActRecorder.EPOCH_114_DELAYED_ACTION`, act_recorder.gd). The table plays the rule at every epoch.
pub const EPOCH_114_DELAYED_ACTION: u32 = 114;

/// The book's rule name, the battle-log tag of an applied pass.
pub const RULE_DELAYED_ACTION: &str = "Delayed Action";

/// GF Human Inquisition v3.6.1, Delayed Action. A living bearer brings
/// the pass to its unit. The table also supplies item grants and registry aliases.
pub fn table_carrier(alive: i64, rules: &[String], alias: bool) -> bool {
    alive > 0 && (alias || rules.iter().any(|r| crate::rules::movement_rule_base_name(r) == RULE_DELAYED_ACTION))
}

/// GF Human Inquisition v3.6.1, Delayed Action: once per carrier each round.
pub fn pass_spent(stamp: i64, round: i64) -> bool {
    stamp == round
}

/// Settle an accepted pass without spending an activation (GF v3.6.1 p.1, Playing the Game).
/// Return the carrier's round stamp and outstanding AI replies. The arena alternates sides itself.
pub fn settle_pass(round: i64, pending: i64, ai: bool, advance_replies: bool) -> (i64, i64) {
    let replies = if !advance_replies {
        pending
    } else if ai {
        (pending - 1).max(0)
    } else {
        pending + 1
    };
    (round, replies)
}

/// Strict comparison prevents the two sides from passing back and forth.
pub fn surplus(opponent: i64, own: i64) -> bool {
    opponent > own
}

/// A pass replaces an activation and leaves the carrier available later.
/// Report the first failing condition in the order used by the radial menu.
pub fn refusal(carrier: bool, activated: bool, used: bool, opponent: i64, own: i64) -> String {
    if !carrier {
        return "no model in the unit has Delayed Action".into();
    }
    if activated {
        return "it has already activated this round — a pass replaces an activation, it cannot follow one".into();
    }
    if used {
        return "it already passed a turn this round — Delayed Action is once per round".into();
    }
    if !surplus(opponent, own) {
        return format!("your opponent has {opponent} units left to activate, you have {own} — the rule needs them to have MORE than you");
    }
    String::new()
}

/// One applied pass: the unit that passes and the two counts the condition was measured on.
#[derive(Debug, Clone, PartialEq)]
pub struct DelayedPass {
    pub unit: usize,
    pub opponent_left: i64,
    pub own_left: i64,
}

/// A unit that still owes an activation this round, as the table's `is_eligible` reads it (alive, not activated, not a
/// joined hero — but a lone hero whose host is wiped counts from `EPOCH_139_LONE_HERO_ACTIVATES`, as the table's
/// "fights on alone" does — and not held in reserve).
fn owes_activation(state: &State, i: usize, player: i64, seams: Seams) -> bool {
    state.can_activate(i, player, seams.hero_attach, seams.rules_epoch) && !state.dormant[i]
}

/// `SoloController.delayed_action_member_of`: the unit itself or a living joined hero carries the rule.
fn carries(statics: &[UnitStatic], state: &State, i: usize) -> bool {
    std::iter::once(i)
        .chain(state.attached[i].iter().copied())
        .any(|m| state.alive[m] > 0 && statics[state.roster.profile[m]].delayed_action_active)
}

/// `SoloController.delayed_action_worth`: points, else living models.
fn worth(state: &State, i: usize) -> i64 {
    let cost = state.profile(i).cost;
    if cost > 0 { cost } else { state.alive[i] }
}

/// `SoloController.delayed_action_reach_in`: the larger of the rush band and the longest weapon range plus its bonus.
fn reach_in(statics: &[UnitStatic], state: &State, e: usize) -> f64 {
    let rush = crate::sim::live_bands_of(statics, state, e).1;
    let shoot = crate::menu::max_range_inches(&state.profile(e).weapons) as f64
        + statics[state.roster.profile[e]].royal_legion_range_in;
    rush.max(shoot)
}

/// `SoloController.delayed_action_pass_choice` for `player`, the side whose turn it is. `None` = activate normally
/// (below the epoch, no carrier, no surplus, or nothing to wait out).
pub fn pass_choice(statics: &[UnitStatic], state: &State, player: i64, seams: Seams) -> Option<DelayedPass> {
    if !rule_on(seams.rules_epoch, EPOCH_114_DELAYED_ACTION) {
        return None;
    }
    let own: Vec<usize> = (0..state.units()).filter(|&i| owes_activation(state, i, player, seams)).collect();
    let carriers: Vec<usize> = own
        .iter()
        .copied()
        .filter(|&i| !pass_spent(state.delayed_action_round[i], state.round) && carries(statics, state, i))
        .collect();
    let first = *carriers.first()?;
    let opp: Vec<usize> = (0..state.units())
        .filter(|&i| state.player[i] != player && state.player[i] > 0 && owes_activation(state, i, state.player[i], seams))
        .collect();
    let (opponent_left, own_left) = (opp.len() as i64, own.len() as i64);
    if !surplus(opponent_left, own_left) {
        return None;
    }
    let mut prize = own[0];
    for &u in &own[1..] {
        if worth(state, u) > worth(state, prize) {
            prize = u;
        }
    }
    let threatened = opp.iter().any(|&e| {
        let reach = reach_in(statics, state, e);
        let gap = crate::sim::engage_gap_in(state, e, prize, seams);
        state.sees_idx(e, prize) && state.los_clear(e, prize) && reach > 0.0 && gap <= reach
    });
    if !threatened {
        return None;
    }
    let unit = if carriers.contains(&prize) { prize } else { first };
    Some(DelayedPass { unit, opponent_left, own_left })
}

/// Apply `pass`: stamp the carrier's once-per-round use and say the table's battle-log line. No unit is activated.
pub fn apply_pass(statics: &[UnitStatic], state: &mut State, pass: &DelayedPass) -> LogLine {
    state.delayed_action_round[pass.unit] = state.round;
    let name = &statics[state.roster.profile[pass.unit]].name;
    LogLine {
        rule: RULE_DELAYED_ACTION,
        category: Category::General,
        side: state.player[pass.unit],
        text: format!(
            "Delayed Action: {name} passes the turn — the opponent has {} units left to activate, you have {} ({name} may still be activated later)",
            pass.opponent_left, pass.own_left
        ),
        detail: None,
    }
}

#[cfg(test)]
#[path = "tests/pass_turn.rs"]
mod tests;
