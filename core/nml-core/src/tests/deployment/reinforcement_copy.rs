//! D7 — `reinforcement_copy_drop`: the lines a returning Reinforcement copy does NOT keep. Army books 3.6,
//! Reinforcement: "this rule doesn't apply to the new copy of the unit". The cross-check is the refusal judge: a list the
//! answer was applied to no longer carries the rule, and every other line survives.

use crate::deployment::{reinforcement_copy_drop, reinforcement_refusal, ReinforcementRefusal};

fn v(lines: &[&str]) -> Vec<String> {
    lines.iter().map(|s| s.to_string()).collect()
}

#[test]
fn only_the_exact_rule_line_is_dropped() {
    assert_eq!(reinforcement_copy_drop(&v(&["Tough(3)", "Reinforcement", "Fearless"])), vec![1]);
    assert_eq!(reinforcement_copy_drop(&v(&["Reinforcement"])), vec![0]);
    assert_eq!(reinforcement_copy_drop(&v(&["Reinforcement", "Reinforcement"])), vec![0, 1]);
    assert_eq!(reinforcement_copy_drop(&v(&["  Reinforcement  "])), vec![0], "the trimmed name is the rule");
}

#[test]
fn a_family_name_is_not_the_rule() {
    assert!(reinforcement_copy_drop(&v(&["Grounded Reinforcement", "Reinforcement Aura"])).is_empty());
    assert!(reinforcement_copy_drop(&v(&["Tough(3)", "Fearless"])).is_empty());
}

#[test]
fn the_dropped_copy_no_longer_carries_the_rule_and_keeps_every_other_line() {
    let own = v(&["Tough(3)", "Reinforcement", "Fearless"]);
    let dropped = reinforcement_copy_drop(&own);
    let copy: Vec<String> =
        own.iter().enumerate().filter(|(i, _)| !dropped.contains(i)).map(|(_, r)| r.clone()).collect();
    assert_eq!(copy, v(&["Tough(3)", "Fearless"]), "the answer drops the rule and nothing else");
    // The internal value the answer must agree with: the refusal judge, asked of the original and of the copy.
    assert_eq!(reinforcement_refusal(&own, &[], false, false, true, false), None);
    assert_eq!(reinforcement_refusal(&copy, &[], false, false, true, false), Some(ReinforcementRefusal::NoRule));
}
