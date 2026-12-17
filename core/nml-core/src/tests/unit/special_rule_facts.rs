//! The special-rule facts the table asks through `NmlCore.rules_chain_has`, `flies_through_units`,
//! `teleport_rule_name`, `shot_feat_spent`, `aura_token_draw` and `climb_on`: the rule facts of GF / AoF Core
//! Rules 3.6.1 p.2 (Flying "May move through units and terrain...", Caster(X) spell tokens, Limited "May only be
//! used once per game") and the table's epoch forks (`EPOCH_70_TRAY_EXACT`, `EPOCH_75_TABLE_FIXES`, `EPOCH_73_V36`).
use super::*;
use crate::acts::{climb_on, EPOCH_70_TRAY_EXACT, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_75_TABLE_FIXES};
use crate::spell::draw_aura_tokens;

fn member(rules: &[&str], alive: i64) -> TableMember {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    TableMember { p, alive }
}

fn bearer(system: &str, faction: &str, rules: &[&str], grants: &[&str]) -> Profile {
    let mut p = member(rules, 1).p;
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p.item_grants = grants.iter().map(|r| r.to_string()).collect();
    p
}

/// The joined chain read: the host or any attached hero carries the rule, living or dead, no item grants.
#[test]
fn the_chain_read_is_the_host_then_every_hero_without_an_alive_gate() {
    let plain = member(&["Hero"], 1);
    assert!(table_chain_has_special_rule(&member(&["Dangerous Terrain"], 2), &[], "Dangerous Terrain"));
    assert!(table_chain_has_special_rule(&member(&["Hero"], 2), &[member(&["Dangerous Terrain (spell)"], 1)], "Dangerous Terrain"));
    assert!(table_chain_has_special_rule(&member(&["Hero"], 2), &[member(&["Dangerous Terrain"], 0)], "Dangerous Terrain"));
    assert!(!table_chain_has_special_rule(&member(&["Dangerous Terrain Aura"], 2), &[plain], "Dangerous Terrain"));
}

/// Flying: the table has ignored other units' spacing at 75; the core's own route gate (94) is not this answer.
#[test]
fn flying_moves_through_units_on_the_table_from_75_only() {
    let flying = vec!["Flying".to_string()];
    let marked = vec!["Flying (spell)".to_string()];
    assert!(!table_flies_through_units(&flying, EPOCH_75_TABLE_FIXES - 1));
    assert!(table_flies_through_units(&flying, EPOCH_75_TABLE_FIXES));
    assert!(table_flies_through_units(&marked, EPOCH_75_TABLE_FIXES));
    assert!(!table_flies_through_units(&["Flying Aura".to_string()], EPOCH_75_TABLE_FIXES));
    assert!(!table_flies_through_units(&["Hero".to_string()], EPOCH_75_TABLE_FIXES));
}

/// Heights B2: climb on from epoch 70; every older record keeps the walled, y-preserving route.
#[test]
fn climb_starts_at_epoch_70() {
    assert!(!climb_on(EPOCH_70_TRAY_EXACT - 1));
    assert!(climb_on(EPOCH_70_TRAY_EXACT));
    assert!(climb_on(crate::acts::CURRENT_RULES_EPOCH));
}

/// Teleport rule name: "Teleport" when its printed rule resolves for the unit's book, else the first other
/// Teleport-primitive alias (Ethereal); an unregistered Teleport name answers nothing.
#[test]
fn teleport_rule_name_reads_teleport_then_the_primitive_alias() {
    let mut reg = Registries::new(&repo_root());
    assert_eq!(teleport_rule_name(&mut reg, &bearer("gf", "daemons_of_change", &["Teleport"], &[]), EPOCH_73_V36), "Teleport");
    assert_eq!(teleport_rule_name(&mut reg, &bearer("aof", "ghostly_undead", &["Ethereal"], &[]), EPOCH_73_V36), "Ethereal");
    assert_eq!(teleport_rule_name(&mut reg, &bearer("gf", "battle_brothers", &["Teleport"], &[]), EPOCH_73_V36), "");
    assert_eq!(teleport_rule_name(&mut reg, &bearer("gf", "battle_brothers", &["Hero"], &[]), EPOCH_73_V36), "");
    assert_eq!(teleport_rule_name(&mut reg, &bearer("gf", "daemons_of_change", &[], &["Teleport"]), EPOCH_73_V36), "");
}

/// The once-per-game shot-feat latch is spent only from rules 3.6 and only for an entry with `uses_per_game`.
#[test]
fn a_shot_feat_is_spent_from_73_with_uses_and_a_standing_latch() {
    assert!(!shot_feat_spent(EPOCH_73_V36 - 1, 1, true));
    assert!(!shot_feat_spent(EPOCH_73_V36, 0, true));
    assert!(!shot_feat_spent(EPOCH_73_V36, 1, false));
    assert!(!shot_feat_spent(EPOCH_72_PLAYTEST_RULES, 1, true));
    assert!(shot_feat_spent(EPOCH_73_V36, 1, true));
    assert!(shot_feat_spent(crate::acts::CURRENT_RULES_EPOCH, 2, true));
}

/// Caster(X): tokens are drawn in helper order, each up to its held count, until the total is met.
#[test]
fn the_aura_draw_pays_in_order_until_the_total_is_met() {
    assert_eq!(draw_aura_tokens(&[], 3), Vec::<i64>::new());
    assert_eq!(draw_aura_tokens(&[1, 2, 2], 4), vec![1, 2, 1]);
    assert_eq!(draw_aura_tokens(&[1, 2, 2], 0), vec![0, 0, 0]);
    assert_eq!(draw_aura_tokens(&[1, 2, 2], 10), vec![1, 2, 2]);
    assert_eq!(draw_aura_tokens(&[-2, 3], 2), vec![0, 2]);
}
