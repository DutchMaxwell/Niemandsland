use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::estimate::{
    alias_gate_fires, bane_applies, lacerate_only, over_in_gate, parry_cancels,
    takedown_rule_for_profile, EstimateUnit, Fields,
};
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

const VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_gates_vectors.jsonl"
));

fn frozen(section: &str) -> Vec<Value> {
    VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|r| r["section"].as_str() == Some(section))
        .collect()
}

#[test]
fn parry_cancels_matches_the_frozen_script_vectors() {
    let rows = frozen("parry");
    assert_eq!(rows.len(), 13);
    for r in rows {
        let v = &r["result"];
        let got = parry_cancels(&v["def_ctx"], v["hits"].as_f64().unwrap(), v["epoch"].as_u64().unwrap() as u32);
        assert!((got - v["value"].as_f64().unwrap()).abs() <= 1e-9, "{}: {got}", r["name"]);
    }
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

#[test]
fn alias_gate_fires_matches_the_frozen_script_vectors() {
    let rows = frozen("alias_gate");
    assert_eq!(rows.len(), 42);
    for r in rows {
        let v = &r["result"];
        let got = alias_gate_fires(
            v["melee"].as_bool().unwrap(),
            v["dist_in"].as_f64().unwrap(),
            v["epoch"].as_u64().unwrap() as u32,
        );
        assert_eq!(got, v["value"].as_bool().unwrap(), "{}", r["name"]);
    }
}

#[test]
fn bane_applies_matches_the_frozen_script_vectors() {
    let rows = frozen("bane");
    assert_eq!(rows.len(), 37);
    for r in rows {
        let v = &r["result"];
        let obj = v["profile"].as_object().unwrap();
        let p = Fields(obj.iter().map(|(k, x)| (k.clone(), x.clone())).collect());
        let got = bane_applies(&p, v["target_tough"].as_i64().unwrap(), v["target_defense"].as_i64().unwrap(),
            v["dist_in"].as_f64().unwrap(), v["melee"].as_bool().unwrap(), &v["target"]);
        assert_eq!(got, v["value"].as_bool().unwrap(), "{}", r["name"]);
    }
}
