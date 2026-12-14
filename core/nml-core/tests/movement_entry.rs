use nml_core::rules::{Entry, Registries};
use nml_core::unit::{movement_entry, permanent_move_band_key, PERMANENT_MOVE_BAND_PRIMITIVES};
use serde_json::json;

#[test]
fn charge_inherits_printed_rush_only_for_a_missing_override() {
    for (charge, only, rush, reach, widened) in [
        (None, false, 4, 4, true),
        (None, true, 0, 4, true),
        (Some(0), false, 4, 0, true),
        (Some(0), true, 0, 0, false),
        (Some(-2), true, 0, -2, false),
    ] {
        let entry = movement_entry(-1, 4, charge, only, true, false, false);
        assert_eq!((entry.advance, entry.rush, entry.charge, entry.widened), (-1, rush, reach, widened));
        assert_eq!(entry.rush + entry.charge_extra(), reach);
    }
}

#[test]
fn terrain_and_already_counted_channels_gate_increments() {
    for (near, advance_done, rush_done, expected) in [
        (false, false, false, (0, 0, 0, false)),
        (true, false, true, (1, 0, 0, true)),
        (true, true, false, (0, -2, 0, false)),
        (true, true, true, (0, 0, 0, false)),
    ] {
        let entry = movement_entry(1, -2, Some(0), false, near, advance_done, rush_done);
        assert_eq!((entry.advance, entry.rush, entry.charge, entry.widened), expected);
    }
}

#[test]
fn permanent_move_band_key_checks_primitives_aura_suffix_duplicates_and_uses_per_game() {
    let mk = |prim: Option<&str>, params: serde_json::Value| Entry {
        primitive: prim.map(String::from),
        params,
        ..Default::default()
    };

    // Every accepted permanent movement primitive passes; non-movement or missing primitives are rejected.
    for prim in PERMANENT_MOVE_BAND_PRIMITIVES {
        assert_eq!(permanent_move_band_key("Sample", &mk(Some(prim), json!({})), &[]), Some("Sample".into()));
    }
    for rejected in [None, Some(""), Some("Bounding"), Some("Musician"), Some("Flying"), Some("Scout"), Some("Strider")] {
        assert_eq!(permanent_move_band_key("Sample", &mk(rejected, json!({})), &[]), None);
    }

    // Aura suffix strips exact trailing " Aura" so bare X and "X Aura" collide on key "X".
    let fast = mk(Some("Fast"), json!({"advance_mod": 2, "rush_mod": 4}));
    assert_eq!(permanent_move_band_key("Fast Aura", &fast, &[]), Some("Fast".into()));
    assert_eq!(permanent_move_band_key("Fast Aura", &fast, &["Fast".into()]), None);
    assert_eq!(permanent_move_band_key("Fast", &fast, &["Fast".into()]), None);
    assert_eq!(permanent_move_band_key("FastAura", &fast, &["Fast".into()]), Some("FastAura".into()));
    assert_eq!(permanent_move_band_key("Fast Aura ", &fast, &["Fast".into()]), Some("Fast Aura ".into()));

    // Once-per-game feats (uses_per_game > 0) are excluded; explicit 0 or negative stay permanent.
    assert_eq!(permanent_move_band_key("Speed Feat", &mk(Some("Quick"), json!({"uses_per_game": 1})), &[]), None);
    assert_eq!(permanent_move_band_key("Speed Feat Aura", &mk(Some("Quick"), json!({"uses_per_game": 1})), &[]), None);
    assert_eq!(permanent_move_band_key("Agile", &mk(Some("Quick"), json!({"uses_per_game": 0})), &[]), Some("Agile".into()));
    assert_eq!(permanent_move_band_key("Agile", &mk(Some("Quick"), json!({"uses_per_game": -1})), &[]), Some("Agile".into()));
}

#[test]
fn permanent_move_band_key_matches_live_registry_speed_feat_and_faction_aliases() {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = Registries::new(&root);
    reg.set_rules_epoch(nml_core::acts::CURRENT_RULES_EPOCH);

    for (sys, faction, rule) in [
        ("gf", "orc_marauders", "Speed Feat"),
        ("aof", "orcs", "Speed Feat"),
        ("gff", "orc_marauders", "Speed Feat Aura"),
        ("aofs", "orcs", "Speed Feat Aura"),
    ] {
        let entry = reg.rules_for(sys).lookup(faction, rule).expect("Speed Feat row present");
        assert_eq!(permanent_move_band_key(rule, entry, &[]), None, "{sys}/{faction}/{rule} must not leak");
    }

    let fast_aura = reg.rules_for("gf").lookup("blessed_sisters", "Fast Aura").expect("Fast Aura row present");
    assert_eq!(permanent_move_band_key("Fast Aura", fast_aura, &[]), Some("Fast".into()));
    assert_eq!(permanent_move_band_key("Fast Aura", fast_aura, &["Fast".into()]), None);
    assert!(reg.rules_for("aof").lookup("ratmen", "Scurry").is_some());
    assert!(reg.rules_for("gf").lookup("battle_brothers", "Scurry").is_none());
}
