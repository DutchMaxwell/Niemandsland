//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): Havocbound and Piercing Warrior give the model's weapons AP(+1) when it shoots /
//! charges the closest enemy (`CondApTarget::attacker_closest`), no longer by distance; their Enhanced forms (Enhanced Piercing
//! Warrior is a new row) give it always, never twice. Below the gate both keep their two 3.6.0 legs (charge, shot over 9").
//! RED: the `closest` arm removed from `cond_met` -> the closest legs read 0.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::combat::{conditional_ap_bonus_vs, CondApTarget};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &printed);
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

/// The rifle's summed conditional AP on a shot from 12", the attacker at / not at the closest enemy.
fn shot_ap(us: &UnitStatic, closest: bool) -> i64 {
    let t = CondApTarget { attacker_closest: closest, ..CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0) };
    us.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, false, 12.0, false)).sum()
}

#[test]
fn from_361_havocbound_and_piercing_warrior_need_the_closest_enemy() {
    for (sys, fac, rule) in [("gf", "havoc_brothers", "Havocbound"), ("gf", "havoc_brothers", "Piercing Warrior"),
                             ("aof", "havoc_dwarves", "Havocbound"), ("aof", "havoc_warriors", "Piercing Warrior")] {
        let us = carrier(sys, fac, &[rule], PENDING_EPOCH_EDITION_361);
        assert_eq!((shot_ap(&us, true), shot_ap(&us, false)), (1, 0), "{sys}/{fac} {rule} at 110");
    }
}

#[test]
fn from_361_the_enhanced_forms_give_ap_once_at_any_target() {
    for (sys, fac, rule) in [("gf", "havoc_brothers", "Havocbound"), ("aof", "havoc_dwarves", "Piercing Warrior")] {
        let us = carrier(sys, fac, &[rule, &format!("Enhanced {rule}")], PENDING_EPOCH_EDITION_361);
        assert_eq!((shot_ap(&us, true), shot_ap(&us, false)), (1, 1), "{sys}/{fac} Enhanced {rule} at 110");
    }
}

#[test]
fn below_361_the_3_6_0_reading_stays() {
    let pw = carrier("gf", "havoc_brothers", &["Piercing Warrior"], EPOCH_109_SKIRMISH_SHOT_MODS);
    assert_eq!((shot_ap(&pw, true), shot_ap(&pw, false)), (1, 1), "109: Piercing Warrior's shot leg reads the 9\" gap");
    let hb = carrier("gf", "havoc_brothers", &["Havocbound"], EPOCH_109_SKIRMISH_SHOT_MODS);
    assert_eq!((shot_ap(&hb, true), shot_ap(&hb, false)), (1, 1), "109: Havocbound's shot leg reads the 9\" gap (12\" opens it)");
}
