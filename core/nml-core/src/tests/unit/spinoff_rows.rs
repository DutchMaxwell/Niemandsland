//! `EPOCH_176_SPINOFF_ROWS`: the gff / aofs rows the skirmish-only factions never got. Each base X reads its GF / AoF
//! twin's 3.6.1 edition and "Enhanced X" answers from 176 (live in `CURRENT_RULES_EPOCH`); the four names the core reads by literal join their seams (the
//! Shielded alias, the move-band fold, the Versatile no-gate check, the Bane Boost stamp). RED: a seam's name removed or
//! its gate dropped -> the 176 leg reads the 175 answer, or the 175 leg already reads the new one.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_176_SPINOFF_ROWS as SPIN};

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

#[test]
fn enhanced_safety_gear_and_tenacious_are_the_sturdy_kind_from_176() {
    for (sys, fac, base, alias) in [("gff", "shortling_federations", "Safety Gear", ShieldedAlias::EnhancedSafetyGear),
                                    ("aofs", "shortling_alliances", "Tenacious", ShieldedAlias::EnhancedTenacious)] {
        let enhanced = format!("Enhanced {base}");
        for ep in [SPIN, CURRENT_RULES_EPOCH] {
            let on = carrier(sys, fac, &[base, &enhanced], ep).ctx;
            assert_eq!(on.shielded_alias, alias, "{sys}/{fac} at {ep}");
            assert_eq!((on.shielded_alias.name(), on.shielded_alias.replaced_rule()), (enhanced.as_str(), base), "rules-must-log");
            assert!(on.shielded_alias.is_sturdy_kind());
        }
        let off = carrier(sys, fac, &[base, &enhanced], SPIN - 1).ctx;
        assert_ne!(off.shielded_alias, alias, "{sys}/{fac} at 175: the name is unread");
    }
}

#[test]
fn runner_reads_scurrys_band_and_enhanced_runner_doubles_it_from_176() {
    for (sys, fac) in [("gff", "city_runners"), ("aofs", "treasure_hunters")] {
        for ep in [SPIN, CURRENT_RULES_EPOCH] {
            let base = carrier(sys, fac, &["Runner"], ep).move_rule_mods.expect("Runner's band at live epoch");
            assert_eq!((base.advance, base.rush), (1.0, 2.0), "{sys}/{fac}: +1\" Advance, +2\" Rush/Charge");
            let both = carrier(sys, fac, &["Runner", "Enhanced Runner"], ep).move_rule_mods.expect("both at live epoch");
            assert_eq!((both.advance, both.rush), (2.0, 4.0), "{sys}/{fac}: +2\" Advance, +4\" Rush/Charge");
        }
        assert_eq!(carrier(sys, fac, &["Runner", "Enhanced Runner"], SPIN - 1).move_rule_mods, None, "{sys}/{fac} at 175");
    }
}

/// (open at 3" vs the closest enemy, open at 12" vs another enemy).
fn opens(c: Ctx) -> (bool, bool) {
    (Ctx { target_closest: true, ..c }.versatile_gate_open(3.0, 9.0), Ctx { target_closest: false, ..c }.versatile_gate_open(12.0, 9.0))
}

#[test]
fn exotic_gear_needs_the_closest_enemy_and_its_enhanced_form_pays_always_from_176() {
    let (sys, fac) = ("aofs", "trade_federations");
    for ep in [SPIN, CURRENT_RULES_EPOCH] {
        assert_eq!(opens(carrier(sys, fac, &["Exotic Gear"], ep).ctx), (true, false), "the base at {ep}");
        assert_eq!(opens(carrier(sys, fac, &["Exotic Gear", "Enhanced Exotic Gear"], ep).ctx), (true, true), "Enhanced at {ep}");
    }
    assert_eq!(opens(carrier(sys, fac, &["Exotic Gear"], SPIN - 1).ctx), (false, true), "the base at 175: 3.5's over 9\"");
}

#[test]
fn enhanced_raider_rerolls_five_and_six_at_any_distance_from_176() {
    let (sys, fac) = ("aofs", "outskirt_raiders");
    for ep in [SPIN, CURRENT_RULES_EPOCH] {
        let on = carrier(sys, fac, &["Raider", "Enhanced Raider"], ep);
        assert_eq!((on.shoot[0].bane_low, on.shoot[0].bane_rule), (5, "Enhanced Raider"), "the widened window, named");
        assert!(on.shoot[0].bane_over_in < 0.0, "no distance gate");
    }
    let off = carrier(sys, fac, &["Raider", "Enhanced Raider"], SPIN - 1);
    assert_eq!(off.shoot[0].bane_low, 0, "175: Raider's 6s only");
}

#[test]
fn a_generic_enhanced_row_answers_from_176_only() {
    let (sys, fac) = ("gff", "badland_nomads");
    for ep in [SPIN, CURRENT_RULES_EPOCH] {
        let on = carrier(sys, fac, &["Badlands Hunter", "Enhanced Badlands Hunter"], ep);
        assert!(on.shoot[0].shred_alias && on.shoot[0].shred_any_distance, "Enhanced Badlands Hunter fires always at {ep}");
    }
    let off = carrier(sys, fac, &["Badlands Hunter", "Enhanced Badlands Hunter"], SPIN - 1);
    assert!(!off.shoot[0].shred_any_distance, "175: the Enhanced row is invisible");
}
