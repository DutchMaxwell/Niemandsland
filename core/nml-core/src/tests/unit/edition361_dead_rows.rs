//! `PENDING_EPOCH_EDITION_361`: rules the 3.6.1 gf / aof books carry that no catalogue row had - dead on a 3.6.1 import - get
//! their siblings' rows from 110: Enhanced Screened ("always", the Enhanced Changebound shape) and Enhanced Warding ("always 6+",
//! the Enhanced Knightborn shape). RED: the rows removed -> the 110 legs read nothing.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

fn ctx(system: &str, faction: &str, rules: &[&str], epoch: u32) -> Ctx {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = r#"{"kind":"header","knobs":{},"profiles":{
      "u":{"unit_id":"u","name":"U","quality":4,"defense":4,"tough":1,"wounds_max":[1,1,1],"model_count":3,"caster_value":0,
        "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC","special_rules":[RULES],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#
        .replace("SYS", system).replace("FAC", faction).replace("RULES", &printed);
    let header = read_act_header(&tpl).expect("header");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("u").expect("u"), epoch).ctx
}

#[test]
fn from_361_enhanced_screened_is_always_on() {
    for (sys, fac) in [("gf", "change_disciples"), ("aof", "ghostly_undead")] {
        let c = ctx(sys, fac, &["Screened", "Enhanced Screened"], PENDING_EPOCH_EDITION_361);
        assert!(c.stealth_alias_penalty == 1 && !c.stealth_alias_unmoved && c.stealth_alias_over_in == 0.0, "{sys}/{fac} at 110");
    }
}

#[test]
fn from_361_enhanced_warding_drops_the_gate() {
    for (sys, fac) in [("gf", "knight_brothers"), ("aof", "kingdom_of_angels")] {
        let c = ctx(sys, fac, &["Warding", "Enhanced Warding"], PENDING_EPOCH_EDITION_361);
        assert_eq!((c.regen_target, c.regen_gate_over_in, c.regen_gate_charge_in), (6, 0.0, 0.0), "{sys}/{fac} at 110");
        let old = ctx(sys, fac, &["Warding", "Enhanced Warding"], EPOCH_109_SKIRMISH_SHOT_MODS);
        assert!(old.regen_gate_over_in > 0.0, "{sys}/{fac} at 109: Warding's gate, the Enhanced name unread");
    }
}
