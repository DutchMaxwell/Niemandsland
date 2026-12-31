//! Army books 3.6.1 (`since_epoch` 216, verified at 222): the AoF:R aura rows and the base rows they
//! grant are present, expand, and feed their named readers (Bravery, Spell Resistance, the Enhanced
//! base forms, Piercing Marksman). Below 216 every row stays invisible and the old replay is unchanged.
use super::*;
use crate::combat::{conditional_ap_bonus_vs, CondApTarget};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"aofr","faction_folder":"FAC",
    "special_rules":[UNIT_RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[WEAPON_RULES]}]}}}"#;

fn list(rules: &[&str]) -> String {
    rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",")
}

fn carrier(faction: &str, unit_rules: &[&str], weapon_rules: &[&str], epoch: u32) -> UnitStatic {
    let tpl = HEADER
        .replace("FAC", faction)
        .replace("UNIT_RULES", &list(unit_rules))
        .replace("WEAPON_RULES", &list(weapon_rules));
    let header = read_act_header(&tpl).expect("HEADER parses");
    let mut reg = Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, header.profiles.get("carrier").expect("carrier"), epoch)
}

fn profile(faction: &str, rules: &[&str]) -> crate::state::Profile {
    let tpl = HEADER
        .replace("FAC", faction)
        .replace("UNIT_RULES", &list(rules))
        .replace("WEAPON_RULES", "");
    let header = read_act_header(&tpl).expect("HEADER parses");
    header.profiles.get("carrier").expect("carrier").clone()
}

fn shot_ap(us: &UnitStatic, t: CondApTarget) -> i64 {
    us.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, false, 12.0, false)).sum()
}

const COMMON: &[&str] = &[
    "Bravery Aura", "Bravery", "Counter in Melee Aura", "Piercing Charge Aura", "Spell Resistance", "Spell Resistance Aura",
];

const FACTION_ROWS: &[(&str, &[&str])] = &[
    ("beastmen", &["Enhanced Bestial Aura", "Enhanced Bestial"]),
    ("sky_city_dwarves", &["Enhanced Buccaneer Aura", "Enhanced Buccaneer"]),
    ("change_disciples", &["Enhanced Changebound Aura"]),
    ("rift_daemons_of_change", &["Enhanced Changebound Aura"]),
    ("ogres", &["Enhanced Destroyer Aura"]),
    ("ghostly_undead", &["Enhanced Empyrean Spirit Aura"]),
    ("dark_elves", &["Enhanced Harassing Aura", "Enhanced Harassing"]),
    ("havoc_dwarves", &["Enhanced Havocbound Aura", "Enhanced Havocbound"]),
    ("havoc_warriors", &["Enhanced Havocbound Aura", "Enhanced Havocbound"]),
    ("high_elves", &["Enhanced Highborn Aura", "Enhanced Highborn"]),
    ("halflings", &["Enhanced Lucky Aura"]),
    ("giant_tribes_lust_disciples", &["Enhanced Lustbound"]),
    ("lust_disciples", &["Enhanced Lustbound", "Enhanced Lustbound Aura"]),
    ("rift_daemons_of_lust", &["Enhanced Lustbound", "Enhanced Lustbound Aura"]),
    ("goblins", &["Enhanced Mischievous Aura", "Enhanced Mischievous"]),
    ("ossified_undead", &["Enhanced Ossified Aura", "Enhanced Ossified"]),
    ("dragon_empire", &["Enhanced Royal Warrior Aura"]),
    ("ratmen", &["Enhanced Scurry Aura", "Enhanced Scurry"]),
    ("shadow_stalkers", &["Enhanced Shadowborn Aura"]),
    ("dwarves", &["Enhanced Sturdy Aura"]),
    ("chivalrous_kingdoms", &["Enhanced Vale Oath Aura", "Enhanced Vale Oath"]),
    ("duchies_of_vinci", &["Enhanced Vinci Tech Aura", "Enhanced Vinci Tech"]),
    ("eternal_wardens", &["Enhanced Warden Aura", "Enhanced Warden"]),
    ("deep_sea_elves", &["Enhanced Wave-Step Aura", "Enhanced Wave-Step"]),
    ("wood_elves", &["Enhanced Wild Veil Aura", "Grounded Defense"]),
    ("volcanic_dwarves", &["Grounded Defense Aura", "Grounded Defense"]),
    ("kingdom_of_angels", &["Piercing Marksman Aura", "Piercing Marksman"]),
    ("orcs", &["Piercing Marksman Aura", "Piercing Marksman"]),
    ("vampiric_undead", &["Piercing Marksman Aura", "Piercing Marksman"]),
];

const AURAS: &[(&str, &str, &str)] = &[
    ("beastmen", "Enhanced Bestial Aura", "Enhanced Bestial"),
    ("sky_city_dwarves", "Enhanced Buccaneer Aura", "Enhanced Buccaneer"),
    ("change_disciples", "Enhanced Changebound Aura", "Enhanced Changebound"),
    ("rift_daemons_of_change", "Enhanced Changebound Aura", "Enhanced Changebound"),
    ("ogres", "Enhanced Destroyer Aura", "Enhanced Destroyer"),
    ("ghostly_undead", "Enhanced Empyrean Spirit Aura", "Enhanced Empyrean Spirit"),
    ("dark_elves", "Enhanced Harassing Aura", "Enhanced Harassing"),
    ("havoc_dwarves", "Enhanced Havocbound Aura", "Enhanced Havocbound"),
    ("havoc_warriors", "Enhanced Havocbound Aura", "Enhanced Havocbound"),
    ("high_elves", "Enhanced Highborn Aura", "Enhanced Highborn"),
    ("halflings", "Enhanced Lucky Aura", "Enhanced Lucky"),
    ("lust_disciples", "Enhanced Lustbound Aura", "Enhanced Lustbound"),
    ("rift_daemons_of_lust", "Enhanced Lustbound Aura", "Enhanced Lustbound"),
    ("goblins", "Enhanced Mischievous Aura", "Enhanced Mischievous"),
    ("ossified_undead", "Enhanced Ossified Aura", "Enhanced Ossified"),
    ("dragon_empire", "Enhanced Royal Warrior Aura", "Enhanced Royal Warrior"),
    ("ratmen", "Enhanced Scurry Aura", "Enhanced Scurry"),
    ("shadow_stalkers", "Enhanced Shadowborn Aura", "Enhanced Shadowborn"),
    ("dwarves", "Enhanced Sturdy Aura", "Enhanced Sturdy"),
    ("chivalrous_kingdoms", "Enhanced Vale Oath Aura", "Enhanced Vale Oath"),
    ("duchies_of_vinci", "Enhanced Vinci Tech Aura", "Enhanced Vinci Tech"),
    ("eternal_wardens", "Enhanced Warden Aura", "Enhanced Warden"),
    ("deep_sea_elves", "Enhanced Wave-Step Aura", "Enhanced Wave-Step"),
    ("wood_elves", "Enhanced Wild Veil Aura", "Enhanced Wild Veil"),
    ("volcanic_dwarves", "Grounded Defense Aura", "Grounded Defense"),
    ("kingdom_of_angels", "Piercing Marksman Aura", "Piercing Marksman"),
    ("orcs", "Piercing Marksman Aura", "Piercing Marksman"),
    ("vampiric_undead", "Piercing Marksman Aura", "Piercing Marksman"),
    ("common", "Counter in Melee Aura", "Counter in Melee"),
    ("common", "Piercing Charge Aura", "Piercing Charge"),
    ("common", "Spell Resistance Aura", "Spell Resistance"),
];

#[test]
fn from_216_aofr_cut2_rows_exist_at_222_and_stay_invisible_below() {
    assert_eq!(COMMON.len() + FACTION_ROWS.iter().map(|(_, rows)| rows.len()).sum::<usize>(), 55);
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
fn from_216_aofr_aura_rows_are_aura_channels_at_222() {
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(222);
    for (fac, aura, base) in AURAS {
        let p = profile(fac, &[aura]);
        let hits = crate::unit::aura_channel_hits(&mut reg, &p);
        assert!(hits.iter().any(|(a, b)| a == aura && b == base), "{fac}/{aura} grants {base}, got {hits:?}");
    }
    reg.set_rules_epoch(215);
    for (fac, aura, _) in AURAS {
        let p = profile(fac, &[aura]);
        assert!(crate::unit::aura_channel_hits(&mut reg, &p).is_empty(), "{fac}/{aura} below 216");
    }
}

#[test]
fn from_216_aofr_bravery_aura_and_base_add_morale_at_222() {
    let aura = carrier("beastmen", &["Bravery Aura"], &[], 222);
    assert_eq!(aura.ctx.bravery_bonus, 1, "Bravery Aura row feeds the direct anger/morale cause branch");
    assert_eq!(aura.ctx.morale_bonus, 1, "Bravery Aura adds one to the Banner share");
    let base = carrier("beastmen", &["Bravery"], &[], 222);
    assert_eq!(base.ctx.morale_bonus, 1, "the Bravery base row is the Banner-family base the aura grants");
}

#[test]
fn from_216_aofr_spell_resistance_feeds_the_wound_ignore_thresholds() {
    let us = carrier("beastmen", &["Spell Resistance"], &[], 222);
    assert_eq!(us.ctx.regen_target, 6, "Spell Resistance ignore_target 6+");
    assert_eq!(us.ctx.regen_target_spell, 2, "Spell Resistance spell ignore 2+");
}

#[test]
fn from_216_aofr_enhanced_base_rows_feed_their_named_readers() {
    for (fac, base, boost) in [
        ("beastmen", "Bestial", "Enhanced Bestial"),
        ("goblins", "Mischievous", "Enhanced Mischievous"),
    ] {
        let us = carrier(fac, &[base, boost], &[], 222);
        assert_eq!(us.shoot[0].bane_low, 5, "{fac}/{boost} widens the save re-roll window");
    }
    let harass = carrier("dark_elves", &["Harassing", "Enhanced Harassing"], &[], 222);
    assert_eq!(harass.hit_and_run_move_in, 6.0, "Enhanced Harassing moves 6\"");
    let havoc = carrier("havoc_dwarves", &["Havocbound", "Enhanced Havocbound"], &[], 222);
    let t = CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0);
    assert_eq!(shot_ap(&havoc, t), 1, "Enhanced Havocbound AP(+1) always");
    assert!(havoc.shoot[0].cond_ap.iter().any(|c| c.name == "Enhanced Havocbound" && c.condition == "always"));
    let high = carrier("high_elves", &["Highborn", "Enhanced Highborn"], &[], 222);
    assert_eq!(high.royal_legion_range_in, 8.0, "Enhanced Highborn range +8\"");
    let scurry = carrier("ratmen", &["Scurry", "Enhanced Scurry"], &[], 222);
    let mods = scurry.move_rule_mods.expect("Scurry move mods");
    assert_eq!((mods.advance, mods.rush), (2.0, 4.0), "Enhanced Scurry adds +1/+2 to Scurry's +1/+2");
    let lust = carrier("lust_disciples", &["Lustbound", "Enhanced Lustbound"], &[], 222);
    let mods = lust.move_rule_mods.expect("Lustbound move mods");
    assert_eq!((mods.advance, mods.rush), (1.0, 2.0), "Enhanced Lustbound keeps the same 3.6.1 Quick +1/+2, never twice");
}

#[test]
fn from_216_aofr_piercing_marksman_resolves_in_the_three_new_factions() {
    let t = CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0);
    for fac in ["kingdom_of_angels", "orcs", "vampiric_undead", "havoc_dwarves"] {
        let us = carrier(fac, &[], &["Piercing Marksman"], 222);
        assert_eq!(shot_ap(&us, t), 1, "{fac}: AP(+1) over 9\"");
    }
    let near = cond_ap_at_dist("orcs", 5.0);
    assert_eq!(near, 0, "under 9\" Piercing Marksman stays shut");
}

fn cond_ap_at_dist(fac: &str, dist: f64) -> i64 {
    let us = carrier(fac, &[], &["Piercing Marksman"], 222);
    let t = CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0);
    us.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, false, dist, false)).sum()
}
