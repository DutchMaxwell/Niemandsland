//! The shipped AI preset, pinned as ONE named bundle. `fixtures/shipped_preset.json` is the `knobs` block
//! a real game's header stamps (`tools/shipped_base_dump.gd` with the shipped hero fold on), minus
//! `rules_epoch`, which follows `CURRENT_RULES_EPOCH`. A knob cleanup may delete a switch only when this
//! bundle still parses to the same search; a folded knob leaves its line here together with its field.

use nml_core::{read_act_header, retired_knob_lines};

fn preset() -> serde_json::Value {
    let text = include_str!("fixtures/shipped_preset.json");
    serde_json::from_str(text).expect("shipped_preset.json parses")
}

#[test]
fn the_shipped_preset_parses_to_the_shipped_search() {
    let text = serde_json::json!({"profiles": {}, "knobs": preset()}).to_string();
    let k = read_act_header(&text).expect("the shipped header parses").knobs;
    assert!(k.dangerous_end_morale, "dangerous_end_morale");
    assert!(k.engage_fold, "engage_fold");
    assert!(k.hero_attach, "hero_attach");
    assert!(k.legal_roots, "legal_roots");
    assert_eq!(k.playout_margin, 0.02, "playout_margin");
    assert!(k.playout_rich, "playout_rich");
    assert_eq!(k.rule_vocab_version, 10, "rule_vocab_version");
    assert!(!k.seam_cast, "seam_cast");
    assert!(k.seam_spacing, "seam_spacing");
    assert_eq!(k.top_k, 128, "top_k");
}

#[test]
fn the_shipped_preset_stamps_no_retired_knob() {
    assert_eq!(retired_knob_lines(&preset()), Vec::<String>::new());
}
