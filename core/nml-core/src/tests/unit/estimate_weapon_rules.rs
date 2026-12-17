use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::estimate::{lacerate_only, over_in_gate, takedown_rule_for_profile, EstimateUnit, Fields};
use crate::rules::Entry;
use serde_json::{json, Value};

fn entry(primitive: &str, params: Value) -> Entry {
    Entry { primitive: Some(primitive.to_string()), params, ..Default::default() }
}

fn fields(pairs: &[(&str, Value)]) -> Fields {
    Fields(pairs.iter().map(|(k, v)| ((*k).to_string(), v.clone())).collect())
}

fn lookup_from(rows: &[(&str, Entry)]) -> impl FnMut(&str) -> Option<Entry> {
    let map: std::collections::HashMap<String, Entry> =
        rows.iter().map(|(n, e)| ((*n).to_string(), e.clone())).collect();
    move |name: &str| map.get(name).cloned()
}

fn unit(printed: &[&str], alive: i64) -> EstimateUnit {
    let printed: Vec<String> = printed.iter().map(|s| (*s).to_string()).collect();
    EstimateUnit { names: printed.clone(), printed, grants: vec![], alive, book_empty: false }
}

#[test]
fn lacerate_only_and_over_in_gate_are_gated_by_the_epoch() {
    let lac = fields(&[("rules", json!(["Lacerate"]))]);
    // epoch+1 because lacerate_only takes a profile; fields below
    assert!(!lacerate_only(&lac, EPOCH_72_PLAYTEST_RULES - 1));
    assert!(lacerate_only(&lac, EPOCH_72_PLAYTEST_RULES));
    assert!(!lacerate_only(&fields(&[("rules", json!(["Bane"]))]), EPOCH_73_V36));

    assert_eq!(over_in_gate(&json!({"over_in": 0}), EPOCH_72_PLAYTEST_RULES), 9.0);
    assert_eq!(over_in_gate(&json!({"over_in": 0}), EPOCH_73_V36), -1.0);
    assert_eq!(over_in_gate(&json!({"over_in": 3}), EPOCH_73_V36), 3.0);
    assert_eq!(over_in_gate(&json!({}), EPOCH_73_V36), 9.0);
}

#[test]
fn takedown_rule_for_profile_skips_the_extra_attack_form_and_honours_the_facet() {
    let mut read = lookup_from(&[
        ("Takedown when Shooting", entry("Takedown", json!({"shooting_only": true}))),
        ("Takedown Strike", entry("Takedown", json!({"extra_attack_q": 2}))),
    ]);
    let u = unit(&["Takedown Strike", "Takedown when Shooting"], 1);
    assert_eq!(takedown_rule_for_profile(&u, 12, &mut read), "Takedown when Shooting");
    assert_eq!(takedown_rule_for_profile(&u, 0, &mut read), "");
}
