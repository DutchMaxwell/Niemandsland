//! Army books 3.6.1 (`since_epoch` 216, verified at 222): the AoF:R weapon rows copied from AoF make the
//! printed weapon/unit aliases work under their own names (Bane family, Crack, Disintegrate, Purge,
//! Indirect/Demolish, Piercing Assault). Below 216 every row stays invisible and the old replay is unchanged.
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

fn shot_ap(us: &UnitStatic, t: CondApTarget) -> i64 {
    us.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, false, 12.0, false)).sum()
}

#[test]
fn from_216_aofr_bane_aliases_resolve_through_their_rows_at_222() {
    for (fac, name, cond, low, bypass) in [
        ("giant_tribes_plague_disciples", "Decimate", "above_half_strength", 0, false),
        ("halflings", "Decimate", "above_half_strength", 0, false),
        ("plague_disciples", "Decimate", "above_half_strength", 0, false),
        ("rift_daemons_of_plague", "Decimate", "above_half_strength", 0, false),
        ("ogres", "Fragment", "def_4_6", 4, false),
        ("vampiric_undead", "Fragment", "def_4_6", 4, false),
        ("chivalrous_kingdoms", "Obliterate", "vs_tough_ge", 4, true),
        ("giant_tribes_lust_disciples", "Obliterate", "vs_tough_ge", 4, true),
        ("lust_disciples", "Obliterate", "vs_tough_ge", 4, true),
        ("rift_daemons_of_lust", "Obliterate", "vs_tough_ge", 4, true),
        ("deep_sea_elves", "Reap", "shaken_or_fatigued", 4, false),
        ("ghostly_undead", "Reap", "shaken_or_fatigued", 4, false),
        ("eternal_wardens", "Smash", "over_half_range", 0, false),
        ("wood_elves", "Smash", "over_half_range", 0, false),
    ] {
        let us = carrier(fac, &[], &[name], 222);
        let sp = &us.shoot[0];
        assert!(sp.bane, "{fac}/{name}: the row resolves to the Bane primitive at 222");
        assert_eq!(sp.bane_condition, cond, "{fac}/{name}: condition");
        assert_eq!(sp.bane_alias, name, "{fac}/{name}: log names the book rule");
        assert_eq!(sp.bypass_regen, bypass, "{fac}/{name}: bypass_regen");
        if low > 0 {
            assert_eq!(sp.bane_low, low, "{fac}/{name}: 3.6.1 widened save window");
        }
    }
}

#[test]
fn from_216_a_unit_borne_bane_alias_works_like_the_weapon_borne_one() {
    let us = carrier("giant_tribes_plague_disciples", &["Decimate"], &[], 222);
    assert!(us.shoot[0].bane, "unit-carried Decimate reaches each weapon profile");
    assert_eq!(us.shoot[0].bane_condition, "above_half_strength");
    assert_eq!(us.shoot[0].bane_alias, "Decimate");
}

#[test]
fn from_216_aofr_fracture_and_puncture_rows_stamp_their_facets() {
    let fr = carrier("aofr_common_placeholder", &[], &["Fracture"], 222);
    assert_eq!(fr.shoot[0].on6_ap, 2, "Fracture resolves Crack's on6_ap");
    assert_eq!(fr.shoot[0].on6_rule, "Fracture", "Fracture log line names the book rule");

    let pu = carrier("aofr_common_placeholder", &[], &["Puncture"], 222);
    assert!(pu.shoot[0].cond_ap.iter().any(|c| c.bypass_regen), "Puncture resolves Disintegrate's bypass_regen");
    assert_eq!(pu.shoot[0].regen_bypass_rule, "Puncture", "Regeneration refusal names Puncture");
    let t = CondApTarget::of(&Ctx { tough: 1, defense: 3, ..Default::default() }, 24.0);
    assert_eq!(shot_ap(&pu, t), 2, "Puncture AP(+2) against Defense 3+");
    let t4 = CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0);
    assert_eq!(shot_ap(&pu, t4), 0, "Puncture stays shut against Defense 4");
}

#[test]
fn from_216_aofr_demolish_purge_and_piercing_charge_rows_stamp_their_facets() {
    let de = carrier("dragon_empire", &[], &["Demolish"], 222);
    assert!(de.shoot[0].ignores_cover, "Demolish ignores cover");
    assert_eq!(de.shoot[0].cover_rule, "Demolish", "cover skip names Demolish");
    let base = Ctx { tough: 1, defense: 4, ..Default::default() };
    let near = CondApTarget { near_terrain: true, ..CondApTarget::of(&base, 24.0) };
    let far = CondApTarget { near_terrain: false, ..CondApTarget::of(&base, 24.0) };
    assert_eq!((shot_ap(&de, near), shot_ap(&de, far)), (1, 0), "Demolish AP(+1) near terrain");

    let pu = carrier("giant_tribes_war_disciples", &[], &["Purge"], 222);
    let shaken = CondApTarget { shaken_or_fatigued: true, ..CondApTarget::of(&base, 24.0) };
    let steady = CondApTarget { shaken_or_fatigued: false, ..CondApTarget::of(&base, 24.0) };
    assert_eq!((shot_ap(&pu, shaken), shot_ap(&pu, steady)), (2, 0), "Purge AP(+2) against a shaken/fatigued target");

    let pc = carrier("aofr_common_placeholder", &[], &["Piercing Charge"], 222);
    let t = CondApTarget::of(&base, 24.0);
    let charge = pc.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, true, 12.0, false)).sum::<i64>();
    let no_charge = shot_ap(&pc, t);
    assert_eq!((charge, no_charge), (1, 0), "Piercing Charge AP(+1) only on the charge");
}

#[test]
fn from_216_aofr_piercing_charge_printed_on_a_unit_stamps_the_charge_ap() {
    let us = carrier("giant_tribes_war_disciples", &["Piercing Charge"], &[], 222);
    let t = CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 12.0);
    let ap = |charging: bool| us.shoot[0].cond_ap.iter()
        .map(|c| conditional_ap_bonus_vs(c, &t, charging, 12.0, false)).sum::<i64>();
    assert_eq!((ap(true), ap(false)), (1, 0), "unit-printed Piercing Charge gives AP(+1) on the charge only");
}

#[test]
fn from_216_aofr_common_rows_exist_at_222_and_the_direct_names_keep_working() {
    let names = ["Fracture", "Puncture", "Piercing Charge", "Pierce", "Scourge", "Crossing Strike"];
    let mut reg = Registries::new(&repo_root());
    reg.set_rules_epoch(222);
    for name in names {
        assert!(reg.rules_for("aofr").lookup("common", name).is_some(), "common row {name} exists at 222");
    }
    reg.set_rules_epoch(215);
    for name in names {
        assert!(reg.rules_for("aofr").lookup("common", name).is_none(), "common row {name} invisible below 216");
    }
}

#[test]
fn below_216_the_bane_aliases_stay_unread() {
    for (fac, name) in [("giant_tribes_plague_disciples", "Decimate"), ("ogres", "Fragment"), ("deep_sea_elves", "Reap")] {
        let us = carrier(fac, &[], &[name], 215);
        assert!(!us.shoot[0].bane, "{fac}/{name}: below 216 the row is invisible");
    }
}
