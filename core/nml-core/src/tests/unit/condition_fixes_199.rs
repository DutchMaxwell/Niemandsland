//! Epoch 199 condition-fix rows: names and numbers only, old vs new at 198/199.
use super::*;
use crate::acts::read_act_header;

const NEW: u32 = 199;
const OLD: u32 = 198;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[ITEMS],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
      {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

fn names(rules: &[&str]) -> String {
    rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",")
}

fn profile(system: &str, faction: &str, rules: &[&str], items: &[&str]) -> Profile {
    let tpl = HEADER
        .replace("SYS", system)
        .replace("FAC", faction)
        .replace("RULES", &names(rules))
        .replace("ITEMS", &names(items));
    let header = read_act_header(&tpl).expect("header parses");
    header.profiles.get("carrier").expect("carrier").clone()
}

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let p = profile(system, faction, rules, &[]);
    UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch)
}

fn weapon_carrier(system: &str, faction: &str, rule: &str, epoch: u32) -> UnitStatic {
    let tpl = HEADER
        .replace("SYS", system)
        .replace("FAC", faction)
        .replace("RULES", "")
        .replace("ITEMS", "")
        .replace("\"rules\":[]", &format!("\"rules\":[\"{rule}\"]"));
    let header = read_act_header(&tpl).expect("header parses");
    let p = header.profiles.get("carrier").expect("carrier");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), p, epoch)
}

fn capture(system: &str, faction: &str, rules: &[&str], epoch: u32) -> CaptureReads {
    let p = profile(system, faction, rules, &[]);
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(epoch);
    capture_reads_for_epoch(&mut reg, &p, epoch)
}

fn bands(us: &UnitStatic) -> (f64, f64, Option<f64>) {
    let b = us.move_rule_mods.expect("move band");
    (b.advance, b.rush, b.charge)
}

fn buff<'a>(us: &'a UnitStatic, name: &str) -> &'a UtilityBuff {
    us.utility_buffs.iter().find(|b| b.name == name).unwrap_or_else(|| panic!("missing buff {name}"))
}

#[test]
fn highborn_is_royal_legion_and_enhanced_is_a_delta_at_199() {
    for (sys, fac) in [("gff", "high_elf_fleets"), ("aofs", "high_elves")] {
        let old = carrier(sys, fac, &["Highborn"], OLD);
        assert_eq!(bands(&old), (2.0, 2.0, None), "{sys} Highborn 198");
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (0.0, 0.0));
        let new = carrier(sys, fac, &["Highborn"], NEW);
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (4.0, 2.0));

        let old = carrier(sys, fac, &["Highborn", "Enhanced Highborn"], OLD);
        assert_eq!(bands(&old), (6.0, 6.0, None), "{sys} Enhanced Highborn 198");
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (0.0, 0.0));
        let new = carrier(sys, fac, &["Highborn", "Enhanced Highborn"], NEW);
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (8.0, 4.0));
    }
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(NEW);
    let highborn = reg.rules_for("gff").lookup("high_elf_fleets", "Highborn").expect("Highborn row").clone();
    let folded = crate::activation::registry_move_bands(
        crate::activation::PrintedMovement::default(),
        [("Highborn".into(), highborn)],
        -1, 0, NEW, [0, 0], |_| unreachable!(),
    );
    assert_eq!(folded.bands, [6, 12, 14], "Highborn keeps Rush 12 and adds +2 to Charge only");
}

#[test]
fn lustbound_is_quick_and_enhanced_is_a_delta_at_199() {
    for (sys, fac) in [("gff", "lust_disciples"), ("gff", "wormhole_daemons_of_lust"),
                       ("aofs", "lust_disciples"), ("aofs", "rift_daemons_of_lust")] {
        let old = carrier(sys, fac, &["Lustbound"], OLD);
        assert_eq!(bands(&old), (0.0, 2.0, None), "{sys}/{fac} Lustbound 198");
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (4.0, 2.0));
        let new = carrier(sys, fac, &["Lustbound"], NEW);
        assert_eq!(bands(&new), (1.0, 2.0, None), "{sys}/{fac} Lustbound 199");
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (0.0, 0.0));

        let old = carrier(sys, fac, &["Lustbound", "Enhanced Lustbound"], OLD);
        assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (8.0, 6.0));
        let new = carrier(sys, fac, &["Lustbound", "Enhanced Lustbound"], NEW);
        assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (0.0, 0.0));
    }
}

#[test]
fn enhanced_royal_legion_is_a_royal_legion_delta_at_199() {
    let old = carrier("aofs", "mummified_undead", &["Royal Legion", "Enhanced Royal Legion"], OLD);
    assert_eq!((old.royal_legion_range_in, old.royal_legion_charge_in), (4.0, 4.0));
    let new = carrier("aofs", "mummified_undead", &["Royal Legion", "Enhanced Royal Legion"], NEW);
    assert_eq!((new.royal_legion_range_in, new.royal_legion_charge_in), (8.0, 4.0));
}

#[test]
fn scurry_is_quick_and_enhanced_is_a_delta_at_199() {
    for (sys, fac) in [("gff", "ratmen_clans"), ("aofs", "ratmen")] {
        let old = carrier(sys, fac, &["Scurry"], OLD);
        assert_eq!(bands(&old), (2.0, 2.0, None), "{sys} Scurry 198");
        let new = carrier(sys, fac, &["Scurry"], NEW);
        assert_eq!(bands(&new), (1.0, 2.0, None), "{sys} Scurry 199");
        let old = carrier(sys, fac, &["Scurry", "Enhanced Scurry"], OLD);
        assert_eq!(bands(&old), (6.0, 6.0, None), "{sys} Enhanced Scurry 198");
        let new = carrier(sys, fac, &["Scurry", "Enhanced Scurry"], NEW);
        assert_eq!(bands(&new), (2.0, 4.0, None), "{sys} Enhanced Scurry 199");
    }
}

#[test]
fn fortified_aliases_are_always_ap_minus_one_at_199() {
    for (sys, fac, rule) in [("gff", "custodian_brothers", "Guardian"),
                             ("gff", "prime_brothers", "Primeborn"),
                             ("aofs", "ossified_undead", "Ossified"),
                             ("aofs", "eternal_wardens", "Warden")] {
        let old = carrier(sys, fac, &[rule], OLD).ctx;
        assert_eq!((old.fortified_boost_ap, old.fortified_alias_ap, old.fortified_alias_over_in),
                   (0, 1, 9.0), "{sys}/{fac} {rule} 198");
        let new = carrier(sys, fac, &[rule], NEW).ctx;
        assert_eq!((new.fortified_boost_ap, new.fortified_alias_ap, new.fortified_alias_over_in),
                   (1, 0, 0.0), "{sys}/{fac} {rule} 199");
    }
    let hired = carrier("aofs", "hired_guards", &["Guardian"], NEW).ctx;
    assert_eq!((hired.fortified_boost_ap, hired.fortified_alias_ap), (1, 0));
}

#[test]
fn shatter_is_on_six_ap_three_at_199() {
    for (sys, fac) in [("gff", "jackals"), ("aofs", "outskirt_raiders")] {
        let old = weapon_carrier(sys, fac, "Shatter", OLD);
        assert_eq!(old.melee[0].on6_ap, 0, "{sys}/{fac} Shatter 198");
        let new = weapon_carrier(sys, fac, "Shatter", NEW);
        assert_eq!(new.melee[0].on6_ap, 3, "{sys}/{fac} Shatter 199");
        assert_eq!(new.melee[0].on6_rule, "Shatter");
    }
}

#[test]
fn disintegrate_is_tough_nine_at_199() {
    let old = weapon_carrier("aofs", "hired_guards", "Disintegrate", OLD);
    assert!(old.melee[0].cond_ap.iter().any(|c| c.condition == "vs_armor" && c.threshold == 3));
    let new = weapon_carrier("aofs", "hired_guards", "Disintegrate", NEW);
    assert!(new.melee[0].cond_ap.iter().any(|c| c.condition == "vs_tough_ge" && c.threshold == 9 && c.bypass_regen));
}

#[test]
fn slayer_rows_read_tough_nine_at_199() {
    for (sys, fac, rule, condition) in [
        ("gff", "badland_nomads", "Melee Slayer", "vs_tough_ge"),
        ("aofs", "beastmen", "Melee Slayer", "vs_tough_ge"),
        ("gff", "dao_union", "Ranged Slayer", "vs_tough_ge"),
        ("aofs", "chivalrous_kingdoms", "Ranged Slayer", "vs_tough_ge"),
        ("gff", "dao_union", "Slayer", "vs_tough_ge"),
        ("aofs", "chivalrous_kingdoms", "Slayer", "vs_tough_ge"),
    ] {
        let old = carrier(sys, fac, &[rule], OLD);
        let profile = if rule == "Ranged Slayer" { &old.shoot[0] } else { &old.melee[0] };
        assert!(profile.cond_ap.iter().any(|c| c.condition == condition && c.threshold == 3),
                "{sys}/{fac} {rule} 198");
        let new = carrier(sys, fac, &[rule], NEW);
        let profile = if rule == "Ranged Slayer" { &new.shoot[0] } else { &new.melee[0] };
        assert!(profile.cond_ap.iter().any(|c| c.condition == condition && c.threshold == 9),
                "{sys}/{fac} {rule} 199");
    }
}

#[test]
fn shrouding_auras_play_like_the_printed_rule_at_199() {
    let melee_old = capture("gff", "battle_brothers", &["Melee Shrouding Aura"], OLD);
    assert_eq!(melee_old.shroud, Some([3.0, 6.0]));
    let melee_new = capture("gff", "battle_brothers", &["Melee Shrouding Aura"], NEW);
    let printed_new = capture("gff", "battle_brothers", &["Melee Shrouding"], NEW);
    assert_eq!(melee_new.shroud, Some([2.0, 6.0]));
    assert_eq!(melee_new.shroud, printed_new.shroud);
}
#[test]
fn hold_the_line_and_hive_bond_are_the_same_banner_shape_at_199() {
    let hold = carrier("gff", "human_defense_force", &["Hold the Line"], NEW);
    let hive = carrier("gff", "alien_hives", &["Hive Bond"], NEW);
    let aofs_hold = carrier("aofs", "human_empire", &["Hold the Line"], NEW);
    assert_eq!((hold.ctx.morale_bonus, hold.ctx.valiant_bonus, hold.ctx.valiant_always),
               (hive.ctx.morale_bonus, hive.ctx.valiant_bonus, hive.ctx.valiant_always));
    assert_eq!((hold.ctx.morale_bonus, hold.ctx.valiant_bonus, hold.ctx.valiant_always),
               (aofs_hold.ctx.morale_bonus, aofs_hold.ctx.valiant_bonus, aofs_hold.ctx.valiant_always));
    assert_eq!((hold.ctx.morale_bonus, hold.ctx.valiant_bonus), (1, 1));
}

#[test]
fn max_targets_rows_read_the_book_counts_at_199() {
    for (sys, fac, rule, old, new) in [
        ("gff", "psycho_cults", "Bane Mark", 1, 3),
        ("gff", "security_forces", "Surge Mark", 1, 3),
        ("gff", "worker_unions", "Slayer Mark", 4, 3),
        ("gff", "human_defense_force", "Morale Debuff", 4, 3),
        ("aofs", "hidden_syndicates", "Slayer Mark", 4, 3),
        ("aofs", "orcs", "Speed Debuff", 4, 1),
        ("aofs", "merchant_unions", "Relentless Mark", 1, 3),
        ("aofs", "crazed_zealots", "Unpredictable Fighter Mark", 1, 3),
    ] {
        let old_us = carrier(sys, fac, &[rule], OLD);
        assert_eq!(buff(&old_us, rule).max_targets, old, "{sys}/{fac} {rule} 198");
        let new_us = carrier(sys, fac, &[rule], NEW);
        assert_eq!(buff(&new_us, rule).max_targets, new, "{sys}/{fac} {rule} 199");
    }
}

#[test]
fn aircraft_has_the_minus_one_to_hit_at_199() {
    for sys in ["gff", "aofs"] {
        assert_eq!(carrier(sys, "robot_legions", &["Aircraft"], OLD).ctx.aircraft_hit_penalty, 0, "{sys} 198");
        assert_eq!(carrier(sys, "robot_legions", &["Aircraft"], NEW).ctx.aircraft_hit_penalty, 1, "{sys} 199");
    }
}

#[test]
fn orcs_ravage_aura_grants_the_rated_rule_at_199() {
    assert_eq!(carrier("aofs", "orcs", &["Ravage Aura"], OLD).ctx.ravage, 0);
    assert_eq!(carrier("aofs", "orcs", &["Ravage Aura"], NEW).ctx.ravage, 1);
}
