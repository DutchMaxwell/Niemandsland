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
    assert!(k.casualties_bearers_last, "casualties_bearers_last");
    assert!(k.charge_needs_path, "charge_needs_path");
    assert!(k.dangerous_end_morale, "dangerous_end_morale");
    assert_eq!(k.depth_discount, 0.5, "depth_discount");
    assert!(k.engage_fold, "engage_fold");
    assert_eq!(k.eval_variant, 4, "eval_variant");
    assert!(k.fearless_roll_when_shaken, "fearless_roll_when_shaken");
    assert!(k.fire_in_range_only, "fire_in_range_only");
    assert!(k.hero_attach, "hero_attach");
    assert!(k.hero_counts_in_size, "hero_counts_in_size");
    assert_eq!(k.horizon, 3, "horizon");
    assert!(k.imagined_round_end, "imagined_round_end");
    assert!(k.leaf_opener_only, "leaf_opener_only");
    assert_eq!(k.menu_advance_k, 1, "menu_advance_k");
    assert!(k.menu_advance_obj_shoot, "menu_advance_obj_shoot");
    assert_eq!(k.menu_all_targets, 3, "menu_all_targets");
    assert!(!k.menu_holders, "menu_holders");
    assert!(k.menu_wide, "menu_wide");
    assert!(k.morale_by_probability, "morale_by_probability");
    assert!(k.no_end_threat, "no_end_threat");
    assert!(k.opener_by_finish, "opener_by_finish");
    assert_eq!(k.playout_margin, 0.02, "playout_margin");
    assert!(k.playout_rich, "playout_rich");
    assert_eq!(k.playout_rush_k, 1, "playout_rush_k");
    assert!(k.range_by_base_edge, "range_by_base_edge");
    assert!(k.reply_hold_gate, "reply_hold_gate");
    assert!(k.reply_skip_activated, "reply_skip_activated");
    assert!(k.reply_threat_by_speed, "reply_threat_by_speed");
    assert!(k.reply_v2, "reply_v2");
    assert!(k.route_root, "route_root");
    assert_eq!(k.rule_vocab_version, 9, "rule_vocab_version");
    assert!(!k.seam_cast, "seam_cast");
    assert!(k.seam_spacing, "seam_spacing");
    assert_eq!(k.seat_mode, 0, "seat_mode");
    assert!(k.strength_by_points, "strength_by_points");
    assert_eq!(k.tail_cap_p1, 0, "tail_cap_p1");
    assert_eq!(k.tail_cap_p2, 0, "tail_cap_p2");
    assert_eq!(k.top_k, 128, "top_k");
}

#[test]
fn the_shipped_preset_stamps_no_retired_knob() {
    assert_eq!(retired_knob_lines(&preset()), Vec::<String>::new());
}
