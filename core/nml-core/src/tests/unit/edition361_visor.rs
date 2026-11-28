//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1, hotfix note "DAO/SCD army-wide rule"): Targeting Visor (gf DAO Union) and
//! Buccaneer (aof Sky-City Dwarves) turn from +1 to hit over 9" into extra hits on unmodified 6s when SHOOTING the closest
//! enemy; Brutal Gunner (3.6.1's name for Precision Marksman, new rows) reads the same; the Enhanced forms pay always. RED:
//! the `next` rows removed -> the 110 legs keep the old +1 over 9".
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn rifle(system: &str, faction: &str, rules: &[&str], epoch: u32) -> ShootProfile {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &printed);
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch).shoot[0].clone()
}

const CARRIERS: [(&str, &str, &str); 4] = [("gf", "dao_union", "Targeting Visor"), ("aof", "sky_city_dwarves", "Buccaneer"),
    ("gf", "dao_union", "Brutal Gunner"), ("aof", "sky_city_dwarves", "Brutal Gunner")];

#[test]
fn from_361_the_rules_are_surge_against_the_closest_enemy() {
    for (sys, fac, rule) in CARRIERS {
        let p = rifle(sys, fac, &[rule], PENDING_EPOCH_EDITION_361);
        assert!(p.surge && p.surge_closest && p.hit_bonus_over9 == 0, "{sys}/{fac} {rule} at 110: {}/{}/{}", p.surge, p.surge_closest, p.hit_bonus_over9);
        let e = format!("Enhanced {rule}");
        let enh = rifle(sys, fac, &[rule, &e], PENDING_EPOCH_EDITION_361);
        assert!(enh.surge && !enh.surge_closest && enh.hit_bonus_over9 == 0, "{sys}/{fac} {e} at 110");
    }
}

#[test]
fn below_361_the_3_6_0_reading_stays() {
    for (sys, fac, rule) in &CARRIERS[..2] {
        let p = rifle(sys, fac, &[rule], EPOCH_109_SKIRMISH_SHOT_MODS);
        assert!(!p.surge && p.hit_bonus_over9 == 1, "{sys}/{fac} {rule} at 109");
    }
    assert!(!rifle("gf", "dao_union", &["Brutal Gunner"], EPOCH_109_SKIRMISH_SHOT_MODS).surge, "109: Brutal Gunner had no row");
}
