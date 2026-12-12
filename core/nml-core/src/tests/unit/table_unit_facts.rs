//! `unit::table_unit_facts` — the AI estimate's unit facts (`AiEv.ctx_for`), read the table's way: the quantifiers count
//! the LIVING host models and each living joined hero as one model at the call.
use super::*;
use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_75_TABLE_FIXES};

fn member(rules: &[&str], alive: i64, weapons: &[(f64, i64, &[&str])]) -> TableMember {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    p.game_system = "gf".into();
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p.weapons = weapons
        .iter()
        .map(|(range, count, wr)| Weapon { name: "W".into(), range: *range, attacks: 1, count: *count, ap: 0, rules: wr.iter().map(|r| r.to_string()).collect() })
        .collect();
    TableMember { p, alive }
}

fn facts(host: &TableMember, heroes: &[TableMember], fatigued: bool, epoch: u32) -> TableUnitFacts {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    table_unit_facts(&mut reg, host, heroes, fatigued, epoch)
}

#[test]
fn a_dead_host_neither_withholds_nor_grants_an_all_models_rule() {
    let host = member(&["Shielded"], 0, &[]);
    assert!(facts(&host, &[member(&["Shielded"], 1, &[])], false, EPOCH_72_PLAYTEST_RULES).shielded);
    assert!(!facts(&host, &[member(&["Hero"], 1, &[])], false, EPOCH_72_PLAYTEST_RULES).shielded);
    assert!(!facts(&host, &[], false, EPOCH_72_PLAYTEST_RULES).shielded, "nobody alive: not on");
}

#[test]
fn the_defence_family_needs_most_living_models_from_73() {
    let host = member(&["Shielded"], 2, &[]);
    let plain = [member(&["Hero"], 1, &[])];
    assert!(facts(&host, &plain, false, EPOCH_73_V36).shielded, "two of three models");
    assert!(!facts(&host, &plain, false, EPOCH_72_PLAYTEST_RULES).shielded, "every model below 73");
    assert!(!facts(&member(&["Shielded"], 1, &[]), &plain, false, EPOCH_73_V36).shielded, "an exact half is not most");
}

#[test]
fn dodge_holds_only_while_the_unit_is_not_fatigued() {
    let host = member(&["Dodge"], 5, &[]);
    assert!(facts(&host, &[], false, EPOCH_73_V36).melee_evasion);
    assert!(!facts(&host, &[], true, EPOCH_73_V36).melee_evasion);
    assert!(!facts(&host, &[], false, EPOCH_72_PLAYTEST_RULES).melee_evasion, "a most-models entry reads from 73 only");
}

#[test]
fn parry_reads_the_unit_rating_else_the_melee_weapons() {
    let rated = member(&["Parry(2)"], 3, &[(0.0, 3, &["Parry(1)"])]);
    let f = facts(&rated, &[], false, EPOCH_75_TABLE_FIXES);
    assert_eq!((f.parry_dice, f.parry_carrier_dice), (2, 0));
    let carried = member(&[], 3, &[(0.0, 2, &["Parry(1)"]), (0.0, 1, &["Parry(3)"]), (24.0, 5, &["Parry(4)"])]);
    let f = facts(&carried, &[], false, EPOCH_75_TABLE_FIXES);
    assert_eq!((f.parry_dice, f.parry_carrier_dice), (3, 5), "best melee rating; X per carrier, ranged ignored");
    let f = facts(&carried, &[], false, EPOCH_73_V36);
    assert_eq!((f.parry_dice, f.parry_carrier_dice), (3, 0), "carrier dice from 75");
    assert_eq!(facts(&carried, &[], false, EPOCH_72_PLAYTEST_RULES).parry_dice, 0);
}

#[test]
fn brace_is_the_best_rating_of_the_living_members() {
    let host = member(&[], 5, &[(0.0, 5, &["Brace"])]);
    assert_eq!(facts(&host, &[member(&[], 1, &[(0.0, 1, &["Brace(3)"])])], false, EPOCH_73_V36).brace_models, 3);
    assert_eq!(facts(&host, &[member(&[], 0, &[(0.0, 1, &["Brace(3)"])])], false, EPOCH_73_V36).brace_models, 1, "a dead hero brings none");
    assert_eq!(facts(&host, &[], false, EPOCH_72_PLAYTEST_RULES).brace_models, 0);
}

#[test]
fn regeneration_reads_its_map_target_and_aircraft_its_penalty_from_73() {
    let f = facts(&member(&["Regeneration"], 3, &[]), &[], false, EPOCH_73_V36);
    assert_eq!((f.regen_target, f.regen_target_spell), (5, 5));
    assert_eq!(facts(&member(&[], 3, &[]), &[], false, EPOCH_73_V36).regen_target, 0);
    assert_eq!(facts(&member(&["Aircraft"], 1, &[]), &[], false, EPOCH_72_PLAYTEST_RULES).aircraft_hit_penalty, 0);
}

/// The `ev_brace_unit_rule` door's answer (`unit::table_brace_unit_rule`) against the internal value on a small
/// fixture: the leg `table_unit_facts` used to compute inline, and the `brace_models` it folds into.
#[test]
fn the_door_matches_the_internal_leg_on_a_brace_member() {
    let host = member(&["Brace in Melee"], 3, &[]);
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let (name, x) = table_brace_unit_rule(&mut reg, &host.p).unwrap();
    assert_eq!(name, "Brace in Melee");
    let (_, params, rating) = table_hits(&mut reg, &host.p, "Brace").into_iter().next().unwrap();
    assert_eq!(x, table_param_i(&params, "rating").unwrap_or(0).max(rating).max(1), "the entry's rating or the carried X");
    assert_eq!(table_unit_facts(&mut reg, &host, &[], false, EPOCH_73_V36).brace_models, x, "the facts leg folds the same X");
    let rated = member(&["Brace in Melee(2)"], 1, &[]);
    assert_eq!(table_brace_unit_rule(&mut reg, &rated.p), Some(("Brace in Melee".to_string(), 2)), "a printed X beats the entry's own rating");
    assert!(table_brace_unit_rule(&mut reg, &member(&["Shielded"], 1, &[]).p).is_none(), "no Brace-primitive rule: none");
}
