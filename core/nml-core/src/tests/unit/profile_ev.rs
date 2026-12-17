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
