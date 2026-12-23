//! Epoch 199 GF/AoF condition-fix rows: old vs new at 198/199.
use super::*;
use crate::acts::read_act_header;
use crate::rules::Registries;

const NEW: u32 = 199;
const OLD: u32 = 198;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],"attached_hero_rules":[],
    "move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
      {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

fn names(rules: &[&str]) -> String {
    rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",")
}

fn profile(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &names(rules));
    let header = read_act_header(&tpl).expect("header parses");
    header.profiles.get("carrier").expect("carrier").clone()
}

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let p = profile(system, faction, rules);
    UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch)
}

fn bands(us: &UnitStatic) -> (f64, f64, Option<f64>) {
    let b = us.move_rule_mods.expect("move band");
    (b.advance, b.rush, b.charge)
}

fn row(system: &str, faction: &str, name: &str, epoch: u32) -> crate::rules::Entry {
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(epoch);
    reg.rules_for(system).lookup(faction, name).unwrap_or_else(|| panic!("{system}/{faction}/{name} row")).clone()
}

#[test]
fn highborn_and_enhanced_highborn_are_royal_legion_delta_at_199() {
    for (sys, fac) in [("gf", "high_elf_fleets"), ("aof", "high_elves")] {
        let base_old = carrier(sys, fac, &["Highborn"], OLD);
        assert_eq!((base_old.royal_legion_range_in, base_old.royal_legion_charge_in), (4.0, 2.0));
        let base_new = carrier(sys, fac, &["Highborn"], NEW);
        assert_eq!((base_new.royal_legion_range_in, base_new.royal_legion_charge_in), (4.0, 2.0));

        let old = carrier(sys, fac, &["Highborn", "Enhanced Highborn"], OLD);
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (4.0, 2.0));
        let new = carrier(sys, fac, &["Highborn", "Enhanced Highborn"], NEW);
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (8.0, 4.0));
    }
}

#[test]
fn lustbound_and_enhanced_lustbound_are_quick_delta_at_199() {
    for (sys, fac) in [("gf", "lust_disciples"), ("gf", "titan_lords_lust_disciples"),
                       ("gf", "daemons_of_lust"), ("aof", "giant_tribes_lust_disciples"),
                       ("aof", "lust_disciples"), ("aof", "daemons_of_lust")] {
        let base_old = carrier(sys, fac, &["Lustbound"], OLD);
        assert_eq!(bands(&base_old), (1.0, 2.0, None), "{sys}/{fac} Lustbound 198");
        let base_new = carrier(sys, fac, &["Lustbound"], NEW);
        assert_eq!(bands(&base_new), (1.0, 2.0, None), "{sys}/{fac} Lustbound 199");

        let old = carrier(sys, fac, &["Lustbound", "Enhanced Lustbound"], OLD);
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (8.0, 4.0));
        let new = carrier(sys, fac, &["Lustbound", "Enhanced Lustbound"], NEW);
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (0.0, 0.0));
    }
}

#[test]
fn enhanced_scurry_is_a_quick_delta_at_199() {
    for (sys, fac) in [("gf", "ratmen_clans"), ("aof", "ratmen")] {
        let base_old = carrier(sys, fac, &["Scurry"], OLD);
        assert_eq!(bands(&base_old), (1.0, 2.0, None), "{sys} Scurry 198");
        let base_new = carrier(sys, fac, &["Scurry"], NEW);
        assert_eq!(bands(&base_new), (1.0, 2.0, None), "{sys} Scurry 199");
        let old = carrier(sys, fac, &["Scurry", "Enhanced Scurry"], OLD);
        assert_eq!(bands(&old), (5.0, 6.0, None), "{sys} Enhanced Scurry 198");
        let new = carrier(sys, fac, &["Scurry", "Enhanced Scurry"], NEW);
        assert_eq!(bands(&new), (2.0, 4.0, None), "{sys} Enhanced Scurry 199");
    }
}

#[test]
fn enhanced_royal_legion_is_a_royal_legion_delta_at_199() {
    let base_old = carrier("aof", "mummified_undead", &["Royal Legion"], OLD);
    assert_eq!((base_old.royal_legion_range_in, base_old.royal_legion_charge_in), (4.0, 2.0));
    let base_new = carrier("aof", "mummified_undead", &["Royal Legion"], NEW);
    assert_eq!((base_new.royal_legion_range_in, base_new.royal_legion_charge_in), (4.0, 2.0));
    let old = carrier("aof", "mummified_undead", &["Royal Legion", "Enhanced Royal Legion"], OLD);
    assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (4.0, 4.0));
    let new = carrier("aof", "mummified_undead", &["Royal Legion", "Enhanced Royal Legion"], NEW);
    assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (8.0, 4.0));
}

#[test]
fn enhanced_royal_legion_aura_is_an_aura_channel_at_199() {
    let old = row("aof", "mummified_undead", "Enhanced Royal Legion Aura", OLD);
    assert_eq!(old.primitive.as_deref(), Some("Royal Legion"));
    assert_eq!(old.param_f("range_bonus_in", 0.0), 4.0);
    assert_eq!(old.param_f("charge_mod", 0.0), 2.0);
    let new = row("aof", "mummified_undead", "Enhanced Royal Legion Aura", NEW);
    assert_eq!(new.primitive.as_deref(), Some("Aura Channel"));
    assert_eq!(new.param_s("grants"), "Enhanced Royal Legion");
    assert!(!new.param_b("aura_expand"), "mass battle aura carries no aura_expand");
    let base_old = carrier("aof", "mummified_undead", &["Enhanced Royal Legion Aura"], OLD);
    assert_eq!((base_old.royal_legion_range_in, base_old.royal_legion_charge_in), (4.0, 2.0));
    let base_new = carrier("aof", "mummified_undead", &["Enhanced Royal Legion Aura"], NEW);
    assert_eq!((base_new.royal_legion_range_in, base_new.royal_legion_charge_in), (8.0, 2.0));
    let three_old = carrier("aof", "mummified_undead",
        &["Royal Legion", "Enhanced Royal Legion Aura", "Enhanced Royal Legion"], OLD);
    assert_eq!((three_old.royal_legion_range_in, three_old.royal_legion_charge_in), (4.0, 6.0));
    let three_new = carrier("aof", "mummified_undead",
        &["Royal Legion", "Enhanced Royal Legion Aura", "Enhanced Royal Legion"], NEW);
    assert_eq!((three_new.royal_legion_range_in, three_new.royal_legion_charge_in), (8.0, 4.0));
    let base_aura_old = carrier("aof", "mummified_undead",
        &["Royal Legion", "Enhanced Royal Legion Aura"], OLD);
    assert_eq!((base_aura_old.royal_legion_range_in, base_aura_old.royal_legion_charge_in), (4.0, 4.0));
    let base_aura_new = carrier("aof", "mummified_undead",
        &["Royal Legion", "Enhanced Royal Legion Aura"], NEW);
    assert_eq!((base_aura_new.royal_legion_range_in, base_aura_new.royal_legion_charge_in), (8.0, 4.0));
}
