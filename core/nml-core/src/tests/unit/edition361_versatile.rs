//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Versatile pick of Versatile Warrior, Watchborn and Vinci Tech (AP(+1) or +1
//! to hit) pays when the unit shoots / charges the closest enemy, no longer over 9"/6" (`Ctx::versatile_gate_open`); Enhanced
//! Versatile Warrior (new rows) pays always. RED: the `closest` rows removed -> the 110 stamp reads false and the far shot at
//! the closest enemy stays shut.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn ctx(system: &str, faction: &str, rules: &[&str], epoch: u32) -> Ctx {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &printed);
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch).ctx
}

/// (open at 3" vs the closest enemy, open at 12" vs another enemy).
fn opens(c: Ctx) -> (bool, bool) {
    (Ctx { target_closest: true, ..c }.versatile_gate_open(3.0, 9.0), Ctx { target_closest: false, ..c }.versatile_gate_open(12.0, 9.0))
}

#[test]
fn from_361_the_versatile_pick_needs_the_closest_enemy() {
    for (sys, fac, rule) in [("gf", "watch_brothers", "Watchborn"), ("gf", "machine_cults", "Versatile Warrior"),
                             ("aof", "duchies_of_vinci", "Vinci Tech"), ("aof", "human_empire", "Versatile Warrior")] {
        assert_eq!(opens(ctx(sys, fac, &[rule], PENDING_EPOCH_EDITION_361)), (true, false), "{sys}/{fac} {rule} at 110");
        assert_eq!(opens(ctx(sys, fac, &[rule], EPOCH_109_SKIRMISH_SHOT_MODS)), (false, true), "{sys}/{fac} {rule} at 109: the gap");
    }
}

#[test]
fn from_361_enhanced_versatile_warrior_pays_always() {
    let c = ctx("gf", "watch_brothers", &["Versatile Warrior", "Enhanced Versatile Warrior"], PENDING_EPOCH_EDITION_361);
    assert_eq!(opens(c), (true, true));
}
