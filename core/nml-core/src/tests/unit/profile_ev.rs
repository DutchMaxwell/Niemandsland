//! The AI's save and Versatile estimate math in the core (`combat::block_chance`, `block_chance_from`,
//! `versatile_best_mode`) against the GDScript AiEv answers frozen on the table before the move
//! (`test/fixtures/ai_estimate_math_vectors.json`, captured from AiEv on main). Floats compare exactly.

const VECTORS: &str = include_str!("../../../../../test/fixtures/ai_estimate_math_vectors.json");

fn rows(key: &str) -> Vec<Vec<serde_json::Value>> {
    let all: serde_json::Value = serde_json::from_str(VECTORS).expect("vector fixture");
    serde_json::from_value(all[key].clone()).expect("vector rows")
}

fn int(v: &serde_json::Value) -> i64 {
    v.as_i64().expect("int column")
}

#[test]
fn block_chance_matches_every_frozen_script_answer() {
    let rows = rows("block_chance");
    assert_eq!(rows.len(), 180);
    for r in rows {
        let got = crate::combat::block_chance(int(&r[0]), int(&r[1]), r[2].as_bool().unwrap());
        assert_eq!(got, r[3].as_f64().unwrap(), "block_chance{:?}", &r[..3]);
    }
}

#[test]
fn block_chance_from_matches_every_frozen_script_answer() {
    let rows = rows("block_chance_from");
    assert_eq!(rows.len(), 280);
    for r in rows {
        let got = crate::combat::block_chance_from(int(&r[0]), int(&r[1]), r[2].as_bool().unwrap(), int(&r[3]));
        assert_eq!(got, r[4].as_f64().unwrap(), "block_chance_from{:?}", &r[..4]);
    }
}

#[test]
fn versatile_best_mode_matches_every_frozen_script_answer() {
    let rows = rows("versatile_best_mode");
    assert_eq!(rows.len(), 560);
    for r in rows {
        let got = crate::combat::versatile_best_mode(int(&r[0]), int(&r[1]), int(&r[2]), r[3].as_bool().unwrap());
        assert_eq!(got, (int(&r[4]), int(&r[5])), "versatile_best_mode{:?}", &r[..4]);
    }
}

/// `AiEv.profile_ev` over 1200 seeded random stamped dictionaries, 200 at each of the epochs 60, 72, 73, 109,
/// 110 and 148 (`test/fixtures/ai_profile_ev_vectors.json`, captured from AiEv on main). Floats compare exactly.
const PROFILE_VECTORS: &str = include_str!("../../../../../test/fixtures/ai_profile_ev_vectors.json");

fn fields_of(v: &serde_json::Value) -> crate::estimate::Fields {
    let m = v.as_object().expect("dictionary column");
    crate::estimate::Fields(m.iter().map(|(k, v)| (k.clone(), v.clone())).collect())
}

#[test]
fn profile_ev_matches_every_frozen_script_answer() {
    let rows: Vec<serde_json::Value> = serde_json::from_str(PROFILE_VECTORS).expect("profile vector fixture");
    assert_eq!(rows.len(), 1200);
    let mut off = Vec::new();
    for (i, r) in rows.iter().enumerate() {
        let got = crate::profile_ev::estimate_profile_ev(
            &fields_of(&r["profile"]),
            &fields_of(&r["att"]),
            &fields_of(&r["def"]),
            r["dist_in"].as_f64().unwrap(),
            r["charging"].as_bool().unwrap(),
            r["epoch"].as_u64().unwrap() as u32,
        );
        let want = r["ev"].as_f64().unwrap();
        if got != want {
            off.push(format!("row {i}: script {want} core {got} {r}"));
        }
    }
    assert!(off.is_empty(), "{} of {} rows differ:\n{}", off.len(), rows.len(), off.join("\n"));
}

/// `AiEv.shoot_ev`, `melee_ev`, `ravage_ev` and `impact_ev` over 800 seeded random sides (one to three
/// profiles), 100 at each of the epochs 60, 72, 73, 74, 75, 110, 149 and 161
/// (`test/fixtures/ai_ev_totals_vectors.json`, captured from AiEv on main). Floats compare exactly.
const TOTAL_VECTORS: &str = include_str!("../../../../../test/fixtures/ai_ev_totals_vectors.json");

#[test]
fn side_totals_match_every_frozen_script_answer() {
    use crate::profile_ev::{estimate_impact_ev, estimate_melee_ev, estimate_ravage_ev, estimate_shoot_ev};
    let rows: Vec<serde_json::Value> = serde_json::from_str(TOTAL_VECTORS).expect("totals vector fixture");
    assert_eq!(rows.len(), 800);
    let mut off = Vec::new();
    for (i, r) in rows.iter().enumerate() {
        let profiles: Vec<_> = r["profiles"].as_array().unwrap().iter().map(fields_of).collect();
        let (att, def) = (fields_of(&r["att"]), fields_of(&r["def"]));
        let epoch = r["epoch"].as_u64().unwrap() as u32;
        let charging = r["charging"].as_bool().unwrap();
        let got = [
            ("shoot_ev", estimate_shoot_ev(&profiles, &att, &def, r["dist_in"].as_f64().unwrap(), epoch)),
            ("melee_ev", estimate_melee_ev(&profiles, &att, &def, charging, r["charge_dist_in"].as_f64().unwrap(), epoch)),
            ("ravage_ev", estimate_ravage_ev(&att, &def, epoch)),
            ("impact_ev", estimate_impact_ev(&att, &def, epoch)),
        ];
        for (key, value) in got {
            if value != r[key].as_f64().unwrap() {
                off.push(format!("row {i} {key}: script {} core {value} {r}", r[key]));
            }
        }
    }
    assert!(off.is_empty(), "{} answers differ:\n{}", off.len(), off.join("\n"));
}
