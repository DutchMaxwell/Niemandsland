//! Army books 3.6.1 (`since_epoch` 216, verified at 222): the remaining AoF:R rows — Spell Drain, Dodge,
//! Precision Charge, Versatile Expert, the four Buff rows, Enhanced Primal, Takedown when Shooting and
//! Enhanced Cursed Undead — exist and feed their readers. Below 216 every row is invisible.
use super::*;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"aofr","faction_folder":"FAC",
    "special_rules":[UNIT_RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
               {"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn list(rules: &[&str]) -> String {
    rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",")
}

fn carrier(faction: &str, unit_rules: &[&str], epoch: u32) -> UnitStatic {
    let tpl = HEADER.replace("FAC", faction).replace("UNIT_RULES", &list(unit_rules));
    let header = read_act_header(&tpl).expect("HEADER parses");
    let mut reg = Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, header.profiles.get("carrier").expect("carrier"), epoch)
}

fn buff<'a>(us: &'a UnitStatic, name: &str) -> &'a crate::unit::UtilityBuff {
    us.utility_buffs.iter().find(|b| b.name == name).unwrap_or_else(|| panic!("buff {name} stamped, got {:?}", us.utility_buffs.iter().map(|b| &b.name).collect::<Vec<_>>()))
}

const COMMON: &[&str] = &["Dodge", "Precision Charge", "Versatile Expert"];
const FACTION_ROWS: &[(&str, &[&str])] = &[
    ("beastmen", &["Spell Drain"]),
    ("rift_daemons_of_change", &["Spell Drain"]),
    ("sky_city_dwarves", &["Spell Drain"]),
    ("human_empire", &["Enhanced Hold the Line Buff"]),
    ("kingdom_of_angels", &["Enhanced Angelic Blessing Buff"]),
    ("saurians", &["Enhanced Primal", "Enhanced Primal Buff", "Takedown when Shooting"]),
    ("vampiric_undead", &["Enhanced Cursed Undead", "Enhanced Cursed Undead Buff"]),
];

#[test]
fn from_216_aofr_cut3_rows_exist_at_222_and_stay_invisible_below() {
    assert_eq!(COMMON.len() + FACTION_ROWS.iter().map(|(_, r)| r.len()).sum::<usize>(), 13);
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(222);
    for name in COMMON {
        let e = reg.rules_for("aofr").lookup("common", name).unwrap_or_else(|| panic!("common {name} at 222"));
        assert_eq!(e.since_epoch, Some(216), "common {name}");
    }
    for (fac, names) in FACTION_ROWS {
        for name in *names {
            let e = reg.rules_for("aofr").lookup(fac, name).unwrap_or_else(|| panic!("{fac}/{name} at 222"));
            assert_eq!(e.since_epoch, Some(216), "{fac}/{name}");
        }
    }
    reg.set_rules_epoch(215);
    for name in COMMON {
        assert!(reg.rules_for("aofr").lookup("common", name).is_none(), "common {name} below 216");
    }
    for (fac, names) in FACTION_ROWS {
        for name in *names {
            assert!(reg.rules_for("aofr").lookup(fac, name).is_none(), "{fac}/{name} below 216");
        }
    }
}

#[test]
fn from_216_aofr_spell_drain_stamps_its_enemy_buff_at_222() {
    for fac in ["beastmen", "rift_daemons_of_change", "sky_city_dwarves"] {
        let us = carrier(fac, &["Spell Drain"], 222);
        let b = buff(&us, "Spell Drain");
        assert_eq!((b.spell_token_drain, b.target.as_str(), b.range_in, b.once, b.needs_los), (2, "enemy", 18.0, true, true), "{fac}");
    }
}

#[test]
fn from_216_aofr_dodge_precision_charge_and_versatile_expert_feed_their_contexts() {
    let dodge = carrier("beastmen", &["Dodge"], 222);
    assert!(dodge.ctx.dodge, "Dodge row stamps the melee -1 context flag");
    let charge = carrier("beastmen", &["Precision Charge"], 222);
    assert_eq!(charge.ctx.melee_hit_bonus_charge, 1, "Precision Charge +1 to hit on the charge");
    assert!(charge.ctx.precision_charge_base, "Precision Charge names its base");
    let expert = carrier("beastmen", &["Versatile Expert"], 222);
    assert!(expert.ctx.versatile_no_gate, "Versatile Expert opens the pick's distance gate");
    assert_eq!(expert.shoot[0].versatile_name, "Versatile Expert", "shooting pick logs the book rule");
    assert_eq!(expert.melee[0].versatile_name, "Versatile Expert", "melee pick logs the book rule");
}

#[test]
fn from_216_aofr_the_four_enhanced_buffs_stamp_their_grants_at_222() {
    for (fac, name, grant) in [
        ("human_empire", "Enhanced Hold the Line Buff", "Enhanced Hold the Line"),
        ("kingdom_of_angels", "Enhanced Angelic Blessing Buff", "Enhanced Angelic Blessing"),
        ("saurians", "Enhanced Primal Buff", "Enhanced Primal"),
        ("vampiric_undead", "Enhanced Cursed Undead Buff", "Enhanced Cursed Undead"),
    ] {
        let us = carrier(fac, &[name], 222);
        let b = buff(&us, name);
        assert_eq!(b.grants_rule, grant, "{fac}/{name} grants");
        assert_eq!((b.target.as_str(), b.range_in, b.once), ("friendly", 12.0, true), "{fac}/{name} shape");
    }
}

#[test]
fn from_216_aofr_takedown_when_shooting_and_enhanced_primal_stamp_their_facets() {
    let td = carrier("saurians", &["Takedown when Shooting"], 222);
    assert!(td.shoot[0].takedown, "shooting profile gets Takedown");
    assert_eq!(td.shoot[0].takedown_rule, "Takedown when Shooting");
    assert!(!td.melee[0].takedown, "shooting_only leaves melee plain");
    let pr = carrier("saurians", &["Primal", "Enhanced Primal"], 222);
    assert!(pr.shoot[0].surge_attack, "Primal gives the extra-attack Surge");
    assert_eq!(pr.shoot[0].surge_attack_low, 5, "Enhanced Primal widens the Surge window to 5+");
}

#[test]
fn from_216_aofr_enhanced_cursed_undead_lowers_regeneration_to_five() {
    let us = carrier("vampiric_undead", &["Cursed Undead", "Enhanced Cursed Undead"], 222);
    assert_eq!(us.ctx.regen_target, 5, "Enhanced Cursed Undead ignore_target 5+");
}
