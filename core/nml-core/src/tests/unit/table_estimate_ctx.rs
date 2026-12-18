//! `unit::table_estimate_ctx`: the AI estimate context's rule facts (`AiEv.ctx_for`) against frozen GDScript vectors.
use super::*;
use serde_json::{json, Value};

const VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_ctx_vectors.jsonl"
));

fn member(v: &Value) -> CounterMember {
    let p: Profile = serde_json::from_value(v.clone()).expect("fixture member profile");
    CounterMember {
        member: TableMember { p, alive: v["alive"].as_i64().unwrap_or(0) },
        limited_used: v["limited_used"]
            .as_array()
            .map(|a| a.iter().filter_map(Value::as_str).map(str::to_string).collect())
            .unwrap_or_default(),
    }
}

fn ctx_json(f: &TableEstimateCtx) -> Value {
    json!({
        "defense": f.defense,
        "morale_bonus": f.morale_bonus,
        "valiant_bonus": f.valiant_bonus,
        "tough": f.tough,
        "artillery": f.artillery,
        "artillery_shooter_over_in": f.artillery_shooter_over_in,
        "artillery_shooter_needs_hold": f.artillery_shooter_needs_hold,
        "artillery_target_over_in": f.artillery_target_over_in,
        "artillery_target_hit_penalty_v36": f.artillery_target_hit_penalty_v36,
        "artillery_target_most_models": f.artillery_target_most_models,
        "furious": f.furious,
        "fearless": f.fearless,
        "impact": f.impact,
        "heavy_impact": f.heavy_impact,
        "ravage": f.ravage,
        "stealth": f.stealth,
        "evasive": f.evasive,
        "melee_evasion": f.melee_evasion,
        "fortified": f.fortified,
        "fortified_over_in": f.fortified_over_in,
        "guarded": f.guarded,
        "guarded_charge_over_in": f.guarded_charge_over_in,
        "ranged_shrouding": f.ranged_shrouding,
        "shielded": f.shielded,
        "counter_strikes_first": f.counter_strikes_first,
        "brace_models": f.brace_models,
        "parry_dice": f.parry_dice,
        "parry_carrier_dice": f.parry_carrier_dice,
        "regeneration": f.regeneration,
        "regen_target": f.regen_target,
        "regen_target_spell": f.regen_target_spell,
        "aircraft_hit_penalty": f.aircraft_hit_penalty,
    })
}

#[test]
fn table_estimate_ctx_matches_the_frozen_script_vectors() {
    let rows: Vec<Value> = VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .collect();
    assert_eq!(rows.len(), 44);
    let mut reg = Registries::new(&repo_root());
    let mut checked = 0;
    for r in rows {
        if r["view"].as_object().is_none_or(|v| v.is_empty()) {
            continue;
        }
        let view = &r["view"];
        let mut members = vec![member(view)];
        for h in view["heroes"].as_array().into_iter().flatten() {
            members.push(member(h));
        }
        let got = ctx_json(&table_estimate_ctx(
            &mut reg,
            &members,
            view["fatigued"].as_bool().unwrap_or(false),
            view["shaken"].as_bool().unwrap_or(false),
            r["epoch"].as_u64().unwrap() as u32,
        ));
        let expected = r["result"].as_object().expect("result object");
        for (key, value) in got.as_object().unwrap() {
            assert_eq!(Some(value), expected.get(key), "{}: {key}", r["name"]);
        }
        checked += 1;
    }
    assert_eq!(checked, 43, "one frozen row per non-null ctx_for case");
}
