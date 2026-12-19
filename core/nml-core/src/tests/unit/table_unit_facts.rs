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

/// MOR-09 Valiant (army books 3.6.1: "+1 to morale test rolls ... if most models in this unit have this rule") and the
/// skirmish Battle-Hardened, which reads like Valiant from the skirmish catalogue epoch: the best living member's share.
#[test]
fn valiant_is_the_best_living_share_under_the_most_models_count() {
    let host = member(&["Valiant"], 2, &[]);
    assert_eq!(facts(&host, &[member(&["Hero"], 1, &[])], false, EPOCH_73_V36).valiant_bonus, 1, "two of three models");
    let one = member(&["Valiant"], 1, &[]);
    assert_eq!(facts(&one, &[member(&["Hero"], 1, &[])], false, EPOCH_73_V36).valiant_bonus, 0, "a half is not most");
    assert_eq!(facts(&one, &[member(&["Hero"], 0, &[])], false, EPOCH_73_V36).valiant_bonus, 1, "a dead hero is not counted");
    let mut hardened = member(&["Battle-Hardened"], 5, &[]);
    hardened.p.game_system = "aofs".into();
    hardened.p.faction_folder = "mercenaries".into();
    assert_eq!(facts(&hardened, &[], false, crate::acts::CURRENT_RULES_EPOCH).valiant_bonus, 1);
}

/// Battle-Hardened's own "if most models in this unit have this rule" (AoF Skirmish army books 3.6.1) counts like
/// Valiant's: each living joined hero is one model, and a hero carrier prices its share through its own profile.
#[test]
fn battle_hardened_needs_most_living_models_with_heroes_counted() {
    let hardened = |alive: i64| {
        let mut m = member(&["Battle-Hardened"], alive, &[]);
        m.p.game_system = "aofs".into();
        m.p.faction_folder = "mercenaries".into();
        m
    };
    let epoch = crate::acts::CURRENT_RULES_EPOCH;
    let plain_hero = [member(&["Hero"], 1, &[])];
    assert_eq!(facts(&hardened(1), &plain_hero, false, epoch).valiant_bonus, 0, "one of two models is not most");
    assert_eq!(facts(&hardened(2), &plain_hero, false, epoch).valiant_bonus, 1, "two of three models");
    let plain_host = member(&["Hero"], 1, &[]);
    assert_eq!(facts(&plain_host, &[hardened(1), hardened(1)], false, epoch).valiant_bonus, 1, "two hero carriers of three");
}

/// The Morale(X) rating (`params.rating == "X"`, the carried X): the best of the living members, no epoch gate.
#[test]
fn the_morale_rating_is_the_best_living_members_x() {
    let host = member(&["Morale(1)"], 3, &[]);
    assert_eq!(facts(&host, &[member(&["Morale(2)"], 1, &[])], false, EPOCH_72_PLAYTEST_RULES).morale_rating, 2);
    assert_eq!(facts(&host, &[member(&["Morale(2)"], 0, &[])], false, EPOCH_73_V36).morale_rating, 1, "a dead hero brings none");
    assert_eq!(facts(&member(&[], 3, &[]), &[], false, EPOCH_73_V36).morale_rating, 0);
}

/// A joined unit's starting size is the host's models plus each joined hero's (GF / AoF Core Rules v3.6.1 p.2, Hero).
#[test]
fn the_starting_size_counts_every_joined_hero() {
    assert_eq!(combined_total(5, [1, 1]), 7);
    assert_eq!(combined_total(3, []), 3);
}

/// The estimate's Brace input follows the engine (`EPOCH_166_BRACE_STACKS`): the sum of X over the LIVING carriers
/// of the host and its joined heroes; below the epoch the single best X.
#[test]
fn the_brace_input_sums_living_carriers_at_the_stacking_epoch() {
    use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_166_BRACE_STACKS};
    let levy = member(&[], 10, &[(0.0, 10, &["Counter", "Brace(1)"])]);
    assert_eq!(facts(&levy, &[], false, EPOCH_166_BRACE_STACKS).brace_models, 10, "ten Brace(1) spears");
    assert_eq!(facts(&levy, &[], false, CURRENT_RULES_EPOCH).brace_models, 10,
        "live epoch ({CURRENT_RULES_EPOCH}) must stack Brace(1) across living carriers");
    assert_eq!(facts(&levy, &[], false, EPOCH_166_BRACE_STACKS - 1).brace_models, 1, "below: the one best X");
    let thinned = member(&[], 4, &[(0.0, 10, &["Counter", "Brace(1)"])]);
    assert_eq!(facts(&thinned, &[], false, EPOCH_166_BRACE_STACKS).brace_models, 4, "six carriers died");
    let hero = member(&[], 1, &[(0.0, 1, &["Brace(2)"])]);
    assert_eq!(facts(&thinned, &[hero], false, EPOCH_166_BRACE_STACKS).brace_models, 6, "4 x 1 + the hero's 1 x 2");
    let rule = member(&["Brace in Melee"], 3, &[]);
    assert_eq!(facts(&rule, &[], false, EPOCH_166_BRACE_STACKS).brace_models, 3, "a unit rule makes every living model a carrier");
}

#[test]
fn drag_difficult_override_unifies_aircraft_and_debuff_from_epoch_172() {
    let aircraft = vec!["Aircraft".to_string()];
    let debuff = vec!["Difficult Terrain (spell)".to_string()];
    let strider = vec!["Strider".to_string()];
    assert_eq!(drag_difficult_override(&strider, crate::acts::EPOCH_166_BRACE_STACKS), Some(false));
    assert_eq!(drag_difficult_override(&aircraft, crate::acts::EPOCH_166_BRACE_STACKS), None);
    assert_eq!(drag_difficult_override(&debuff, crate::acts::EPOCH_166_BRACE_STACKS), None);
    assert_eq!(drag_difficult_override(&aircraft, crate::acts::EPOCH_172_DRAG_DIFFICULT_UNIFY - 1), None);
    assert_eq!(drag_difficult_override(&debuff, crate::acts::EPOCH_172_DRAG_DIFFICULT_UNIFY - 1), None);
    assert_eq!(drag_difficult_override(&aircraft, crate::acts::CURRENT_RULES_EPOCH), Some(false));
    assert_eq!(drag_difficult_override(&debuff, crate::acts::CURRENT_RULES_EPOCH), Some(true));
    assert_eq!(drag_difficult_override(&aircraft, crate::acts::EPOCH_172_DRAG_DIFFICULT_UNIFY), Some(false));
    assert_eq!(drag_difficult_override(&debuff, crate::acts::EPOCH_172_DRAG_DIFFICULT_UNIFY), Some(true));
}
