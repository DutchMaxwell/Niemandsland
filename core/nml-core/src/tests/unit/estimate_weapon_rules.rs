use crate::acts::{EPOCH_198_GRANT_SCOPE, EPOCH_199_MARK_GRANTS, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::estimate::{
    alias_gate_fires, bane_applies, lacerate_only, over_in_gate, parry_cancels,
    stamp_map_cover_regen, stamp_profile_basics, stamp_profile_surge, stamp_profile_tail,
    stamp_weapon_bane_alias, takedown_rule_for_profile, EstimateUnit, Fields,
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
fn estimate_shred_when_shooting_always_fires_but_warbound_needs_the_closest_target() {
    let hunters = unit(&["Warbound", "Shred when Shooting"], 1);
    let mut read = lookup_from(&[
        ("Warbound", entry("Shred", json!({"closest": true}))),
        ("Shred when Shooting", entry("Shred", json!({"shooting_only": true}))),
    ]);
    let profile = fields(&[("range", json!(12)), ("attacks", json!(1))]);
    let mut profiles = vec![profile.clone()];
    stamp_profile_tail(&hunters, &mut profiles, 199, &mut read);
    for closest in [false, true] {
        let def = fields(&[("attacker_closest", json!(closest))]);
        let ev = |p| crate::profile_ev::estimate_profile_ev(p, &fields(&[]), &def, 8.0, false, 199);
        let bonus = ev(&profiles[0]) - ev(&profile);
        assert!((bonus - (1.0 + f64::from(closest)) / 12.0).abs() < 1e-9, "{closest} {bonus}");
    }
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


const STAMP_ALIAS_VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_stamp_alias_vectors.jsonl"
));

fn stamp_alias_rows(section: &str) -> Vec<Value> {
    STAMP_ALIAS_VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|r| r["section"].as_str() == Some(section))
        .collect()
}

fn fixture_entries(v: &Value) -> std::collections::HashMap<String, Entry> {
    v["entries"]
        .as_object()
        .unwrap()
        .iter()
        .filter_map(|(name, e)| {
            let obj = e.as_object()?;
            if obj.is_empty() {
                return None;
            }
            let primitive = obj.get("primitive").and_then(Value::as_str).map(str::to_string);
            let params = obj.get("params").cloned().unwrap_or(Value::Null);
            Some((name.clone(), Entry { primitive, params, ..Default::default() }))
        })
        .collect()
}

fn fixture_profile(v: &Value) -> Fields {
    Fields(v.as_object().unwrap().iter().map(|(k, x)| (k.clone(), x.clone())).collect())
}

fn fixture_unit(view: &Value) -> EstimateUnit {
    let mut names = Vec::new();
    let mut printed = Vec::new();
    for r in view["special_rules"].as_array().unwrap() {
        let s = r.as_str().map(str::to_string).unwrap_or_else(|| {
            r.get("name").and_then(Value::as_str).unwrap_or("").to_string()
        });
        names.push(s.clone());
        if r.is_string() {
            printed.push(s);
        } else {
            printed.push(String::new());
        }
    }
    let mut grants = Vec::new();
    for list in view["item_grants"].as_array().unwrap() {
        match list.as_array() {
            Some(a) => grants.extend(a.iter().filter_map(Value::as_str).map(str::to_string)),
            None => grants.push(list.as_str().unwrap_or("").to_string()),
        }
    }
    EstimateUnit {
        printed,
        names,
        grants,
        alive: view["alive"].as_f64().unwrap_or(0.0) as i64,
        book_empty: view["book_empty"].as_bool().unwrap_or(false),
    }
}

#[test]
fn stamp_weapon_bane_alias_matches_the_frozen_script_vectors() {
    let rows = stamp_alias_rows("stamp_bane_alias");
    assert_eq!(rows.len(), 15);
    for r in rows {
        let v = &r["result"];
        let map = fixture_entries(v);
        let mut read = |name: &str| map.get(name).cloned();
        let mut p = fixture_profile(&v["profile"]);
        stamp_weapon_bane_alias(&mut p, v["epoch"].as_u64().unwrap() as u32, &mut read);
        let got: serde_json::Map<String, Value> = p.0.into_iter().collect();
        assert_eq!(Value::Object(got), v["result"], "{}", r["name"]);
    }
}

#[test]
fn stamp_map_cover_regen_matches_the_frozen_script_vectors() {
    let rows = stamp_alias_rows("stamp_map_cover_regen");
    assert_eq!(rows.len(), 16);
    for r in rows {
        let v = &r["result"];
        let map = fixture_entries(v);
        let mut read = |name: &str| map.get(name).cloned();
        let mut p = fixture_profile(&v["profile"]);
        let unit = fixture_unit(&v["view"]);
        stamp_map_cover_regen(&unit, &mut p, &mut read);
        let got: serde_json::Map<String, Value> = p.0.into_iter().collect();
        assert_eq!(Value::Object(got), v["result"], "{}", r["name"]);
    }
}


const STAMP_BASICS_VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_stamp_basics_vectors.jsonl"
));

#[test]
fn stamp_profile_basics_matches_the_frozen_script_vectors() {
    let rows: Vec<Value> = STAMP_BASICS_VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .collect();
    assert_eq!(rows.len(), 19);
    for r in rows {
        let v = &r["result"];
        let map = fixture_entries(v);
        let mut read = |name: &str| map.get(name).cloned();
        let unit = fixture_unit(&v["view"]);
        let mut profiles: Vec<Fields> = v["profiles"].as_array().unwrap().iter().map(fixture_profile).collect();
        stamp_profile_basics(
            &unit,
            &mut profiles,
            v["epoch"].as_u64().unwrap() as u32,
            v["versatile_enabled"].as_bool().unwrap(),
            &mut read,
        );
        let got: Vec<Value> = profiles.into_iter().map(|p| Value::Object(p.0.into_iter().collect())).collect();
        assert_eq!(Value::Array(got), v["result"], "{}", r["name"]);
    }
}


const STAMP_SURGE_VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_stamp_surge_vectors.jsonl"
));

#[test]
fn stamp_profile_surge_matches_the_frozen_script_vectors() {
    let rows: Vec<Value> = STAMP_SURGE_VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .collect();
    assert_eq!(rows.len(), 26);
    for r in rows {
        let v = &r["result"];
        let map = fixture_entries(v);
        let mut read = |name: &str| map.get(name).cloned();
        let unit = fixture_unit(&v["view"]);
        let epoch = v["epoch"].as_u64().unwrap() as u32;
        let mut profiles: Vec<Fields> = v["profiles"].as_array().unwrap().iter().map(fixture_profile).collect();
        stamp_profile_basics(&unit, &mut profiles, epoch, true, &mut read);
        stamp_profile_surge(&unit, &mut profiles, epoch, &mut read);
        let got: Vec<Value> = profiles.into_iter().map(|p| Value::Object(p.0.into_iter().collect())).collect();
        assert_eq!(Value::Array(got), v["result"], "{}", r["name"]);
    }
}


const STAMP_TAIL_VECTORS: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/estimate_stamp_tail_vectors.jsonl"
));

#[test]
fn stamp_profile_tail_matches_the_frozen_script_vectors() {
    let rows: Vec<Value> = STAMP_TAIL_VECTORS
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .collect();
    assert_eq!(rows.len(), 26);
    for r in rows {
        let v = &r["result"];
        let map = fixture_entries(v);
        let mut read = |name: &str| map.get(name).cloned();
        let unit = fixture_unit(&v["view"]);
        let epoch = v["epoch"].as_u64().unwrap() as u32;
        let mut profiles: Vec<Fields> = v["profiles"].as_array().unwrap().iter().map(fixture_profile).collect();
        stamp_profile_basics(&unit, &mut profiles, epoch, true, &mut read);
        stamp_profile_surge(&unit, &mut profiles, epoch, &mut read);
        stamp_profile_tail(&unit, &mut profiles, epoch, &mut read);
        let got: Vec<Value> = profiles.into_iter().map(|p| Value::Object(p.0.into_iter().collect())).collect();
        assert_eq!(Value::Array(got), v["result"], "{}", r["name"]);
    }
}

/// Epoch 199: the table's estimate remembers a weapon's own Surge before Ferocious stamps `surge_alias` over it.
#[test]
fn the_weapons_own_surge_is_remembered_before_an_alias_stamps_over_it() {
    let stamp = |surge: bool, epoch: u32| {
        let mut profiles = vec![fields(&[("range", json!(24)), ("surge", json!(surge))])];
        let mut read = lookup_from(&[]);
        let ferocious = unit(&["Ferocious"], 1);
        stamp_profile_basics(&ferocious, &mut profiles, epoch, true, &mut read);
        stamp_profile_surge(&ferocious, &mut profiles, epoch, &mut read);
        profiles[0].0.iter().any(|(k, v)| k == "surge_own" && v == &json!(true))
    };
    assert!(stamp(true, EPOCH_199_MARK_GRANTS), "the weapon's own Surge under Ferocious");
    assert!(!stamp(false, EPOCH_199_MARK_GRANTS), "no Surge on the weapon, nothing to remember");
    assert!(!stamp(true, EPOCH_198_GRANT_SCOPE), "recorded games stay");
}

#[test]
fn sergeant_estimate_credits_the_mount_but_not_the_single_replacement_after_losses() {
    for (epoch, expected) in [(198, None), (199, Some(json!(1)))] {
        let mut read = lookup_from(&[("Sergeant", entry("Sergeant", json!({"ap_bonus":1})))]);
        let mut profiles = [4, 5, 1].map(|n| fields(&[("count", json!(n)), ("attacks", json!(n * 2))]));
        stamp_profile_tail(&unit(&["Sergeant"], 1), &mut profiles, epoch, &mut read);
        assert_eq!(profiles[0].get("sergeant_ap"), Some(&json!(1)));
        assert_eq!(profiles[1].get("sergeant_ap"), expected.as_ref());
        assert!(!profiles[2].has("sergeant_ap"));
    }
}
