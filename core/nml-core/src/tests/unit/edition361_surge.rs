//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Surge aliases (Brutal, Devout, Ferocious, Lucky) pay their extra hits on
//! unmodified 6s only when the model shoots / charges the closest enemy (`Ctx::target_closest`, the Instinctive reading of
//! "closest valid target"), no longer by distance; Enhanced Brutal (a new row) makes Brutal unconditional. RED: the `closest`
//! rows removed -> the 110 stamp reads false; the dice gate ignoring `surge_closest` -> the far-target shot still pays.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::dice::{resolve_shooting_with_tray, Tray};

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

const CARRIERS: [(&str, &str, &str); 6] = [
    ("gf", "blessed_sisters", "Brutal"), ("gf", "blessed_sisters", "Devout"), ("gf", "orc_marauders", "Ferocious"),
    ("aof", "orcs", "Brutal"), ("aof", "orcs", "Ferocious"), ("aof", "halflings", "Lucky"),
];

#[test]
fn from_361_the_surge_aliases_need_the_closest_enemy_and_not_below() {
    for (sys, fac, rule) in CARRIERS {
        let new = &carrier(sys, fac, &[rule], PENDING_EPOCH_EDITION_361).shoot[0];
        assert!(new.surge && new.surge_closest && new.surge_alias_rule == rule, "{sys}/{fac} {rule} at 110");
        assert!(!carrier(sys, fac, &[rule], EPOCH_109_SKIRMISH_SHOT_MODS).shoot[0].surge_closest, "{sys}/{fac} {rule} at 109");
    }
}

#[test]
fn from_361_enhanced_brutal_drops_the_closest_condition() {
    for (sys, fac) in [("gf", "blessed_sisters"), ("gf", "orc_marauders"), ("aof", "halflings"), ("aof", "orcs")] {
        let us = carrier(sys, fac, &["Brutal", "Enhanced Brutal"], PENDING_EPOCH_EDITION_361);
        assert!(us.shoot[0].surge && !us.shoot[0].surge_closest, "{sys}/{fac} Enhanced Brutal at 110");
    }
}

/// Does the Brutal volley say its alias line (it fires) against the closest / another target? 30 attacks always roll a 6.
fn brutal_fires(closest: bool) -> bool {
    let mut p = carrier("gf", "blessed_sisters", &["Brutal"], PENDING_EPOCH_EDITION_361).shoot[0].clone();
    (p.attacks, p.count) = (30, 1);
    let att = Ctx { quality: 4, target_closest: closest, rules_epoch: PENDING_EPOCH_EDITION_361, ..Default::default() };
    let def = Ctx { defense: 4, models: 10, tough: 1, ..Default::default() };
    let r = resolve_shooting_with_tray(&[p], &[0], &[30], &att, &def, 12.0, &mut Tray::seeded(5));
    r.log.iter().any(|l| l.contains("Brutal: shot at the closest enemy"))
}

#[test]
fn from_361_brutal_pays_only_against_the_closest_enemy() {
    assert_eq!((brutal_fires(true), brutal_fires(false)), (true, false));
}
