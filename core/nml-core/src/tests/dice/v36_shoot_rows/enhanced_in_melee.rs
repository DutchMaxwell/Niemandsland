//! `EPOCH_199_MARK_GRANTS`, army books 3.6.1: the Enhanced forms of the Shred and Bane families and the two Shred auras
//! hold in melee and on a strike-back. "Enhanced Warbound ... always take wounds on unmodified results of 1" (not only on a
//! charge at the closest target); "Enhanced Bestial ... must re-roll successful unmodified Defense results of 5-6" (no
//! distance or weapon condition); "Shred in Melee / when Shooting" is plain Shred on that kind of weapon. Below 199 the
//! older readings replay.
use super::super::*;
use crate::acts::EPOCH_199_MARK_GRANTS;

const NOW: u32 = EPOCH_199_MARK_GRANTS;
const BEFORE: u32 = EPOCH_199_MARK_GRANTS - 1;

fn stat(sys: &str, fac: &str, rules: &str, epoch: u32) -> UnitStatic {
    let profile = format!(r#""u":{{"unit_id":"u","name":"u","quality":4,"defense":3,"tough":1,
      "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"{sys}",
      "faction_folder":"{fac}","special_rules":[{rules}],"item_grants":[],"attached_hero_rules":[],
      "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[
      {{"name":"Blade","range":0,"attacks":12,"count":1,"ap":0,"rules":[]}},
      {{"name":"Rifle","range":24,"attacks":12,"count":1,"ap":0,"rules":[]}}]}}"#);
    let header = read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{profile}}}}}"#)).expect("header");
    let mut reg = Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, header.profiles.get("u").expect("u"), epoch)
}

fn shot(us: &UnitStatic, seed: i64) -> i64 {
    let p = [us.shoot[0].clone()];
    resolve_volley_with_tray(&[striker(&p, &[0], &[12], &us.ctx)], &defender(4, 5), "Target", 6.0, 6.0,
        true, true, true, true, &mut Tray::seeded(seed)).wounds
}

/// A strike-back (`charging` false) or a 4" charge.
fn strike(us: &UnitStatic, charging: bool, seed: i64) -> i64 {
    let p = [us.melee[0].clone()];
    resolve_melee_leg(&[striker(&p, &[0], &[12], &us.ctx)], &defender(4, 5), "Target", charging, true, true,
        false, if charging { 4.0 } else { 0.0 }, false, false, false, false, false, &mut Tray::seeded(seed)).wounds
}

fn total(f: impl Fn(i64) -> i64) -> i64 {
    (0..80).map(f).sum()
}

const SHRED: [(&str, &str, &str, &str); 4] = [
    ("gf", "war_disciples", "Warbound", "Enhanced Warbound"),
    ("aof", "ogres", "Destroyer", "Enhanced Destroyer"),
    ("gf", "infected_colonies", "Infected", "Enhanced Infected"),
    ("gff", "badland_nomads", "Badlands Hunter", "Enhanced Badlands Hunter"),
];
const BANE: [(&str, &str, &str, &str); 4] = [
    ("aof", "beastmen", "Bestial", "Enhanced Bestial"),
    ("gf", "goblin_reclaimers", "Mischievous", "Enhanced Mischievous"),
    ("gf", "jackals", "Scrapper", "Enhanced Scrapper"),
    ("aofs", "outskirt_raiders", "Raider", "Enhanced Raider"),
];

#[test]
fn an_enhanced_shred_form_pays_on_a_strike_back_from_199() {
    for (sys, fac, base, enhanced) in SHRED {
        let rules = format!(r#""{base}","{enhanced}""#);
        let (now, plain) = (stat(sys, fac, &rules, NOW), stat(sys, fac, "", NOW));
        assert!(total(|s| strike(&now, false, s)) > total(|s| strike(&plain, false, s)), "{enhanced}: strike-back at 199");
        let (old, old_plain) = (stat(sys, fac, &rules, BEFORE), stat(sys, fac, "", BEFORE));
        assert!((0..80).all(|s| strike(&old, false, s) == strike(&old_plain, false, s)), "{enhanced}: 198 replays");
    }
}

#[test]
fn an_enhanced_bane_form_rerolls_five_and_six_at_any_distance_and_in_melee_from_199() {
    for (sys, fac, base, enhanced) in BANE {
        let both = format!(r#""{base}","{enhanced}""#);
        let (now, only_base) = (stat(sys, fac, &both, NOW), stat(sys, fac, &format!(r#""{base}""#), NOW));
        assert!(total(|s| shot(&now, s)) > total(|s| shot(&only_base, s)), "{enhanced}: a 6in shot at 199");
        assert!(total(|s| strike(&now, false, s)) > total(|s| strike(&only_base, false, s)), "{enhanced}: a strike-back at 199");
        let (old, old_base) = (stat(sys, fac, &both, BEFORE), stat(sys, fac, &format!(r#""{base}""#), BEFORE));
        assert!((0..80).all(|s| strike(&old, false, s) == strike(&old_base, false, s)), "{enhanced}: 198 replays in melee");
    }
}

#[test]
fn a_shred_aura_without_warbound_is_plain_shred_on_its_kind_of_weapon_from_199() {
    for (sys, fac, aura, melee) in [("aof", "high_elves", "Shred in Melee Aura", true), ("aof", "deep_sea_elves", "Shred when Shooting Aura", false)] {
        let rules = format!(r#""{aura}""#);
        let (now, plain) = (stat(sys, fac, &rules, NOW), stat(sys, fac, "", NOW));
        let shot_more = total(|s| shot(&now, s)) > total(|s| shot(&plain, s));
        let back_more = total(|s| strike(&now, false, s)) > total(|s| strike(&plain, false, s));
        let charge_more = total(|s| strike(&now, true, s)) > total(|s| strike(&plain, true, s));
        assert_eq!((shot_more, back_more, charge_more), (!melee, melee, melee), "{aura}: (6in shot, strike-back, 4in charge)");
    }
}

#[test]
fn an_enhanced_stealth_form_costs_the_attacker_a_hit_on_a_strike_back_from_199() {
    for (sys, fac, base, enhanced) in [("aof", "change_disciples", "Changebound", "Enhanced Changebound"),
        ("aofs", "hidden_syndicates", "Gloom-Mist", "Enhanced Gloom-Mist")]
    {
        let plain = stat(sys, fac, "", NOW);
        let into = |def: &Ctx, seed: i64| {
            let p = [plain.melee[0].clone()];
            resolve_melee_leg(&[striker(&p, &[0], &[12], &plain.ctx)], def, "Target", false, true, true,
                false, 0.0, true, false, false, false, false, &mut Tray::seeded(seed)).wounds
        };
        let rules = format!(r#""{base}","{enhanced}""#);
        let (now, old) = (stat(sys, fac, &rules, NOW).ctx, stat(sys, fac, &rules, BEFORE).ctx);
        assert!(total(|s| into(&now, s)) < total(|s| into(&plain.ctx, s)), "{enhanced}: strike-back at 199");
        assert!((0..80).all(|s| into(&old, s) == into(&plain.ctx, s)), "{enhanced}: 198 replays");
    }
}

#[test]
fn the_ranged_slayer_of_361_pays_on_a_hold_shot_and_not_for_distance_from_199() {
    let (sys, fac, aura) = ("aof", "chivalrous_kingdoms", r#""Ranged Slayer Aura""#);
    let big = Ctx { tough: 3, ..defender(4, 5) };
    let fire = |us: &UnitStatic, held: bool, dist: f64, seed: i64| {
        let p = [us.shoot[0].clone()];
        let att = Ctx { held, ..us.ctx };
        resolve_volley_with_tray(&[striker(&p, &[0], &[12], &att)], &big, "Target", dist, dist,
            true, true, true, true, &mut Tray::seeded(seed)).wounds
    };
    let (now, plain) = (stat(sys, fac, aura, NOW), stat(sys, fac, "", NOW));
    assert!(total(|s| fire(&now, true, 6.0, s)) > total(|s| fire(&plain, true, 6.0, s)), "a 6in Hold shot at 199");
    assert!((0..80).all(|s| fire(&now, false, 12.0, s) == fire(&plain, false, 12.0, s)), "no Hold, no AP at 199");
    let old = stat(sys, fac, aura, BEFORE);
    assert!(total(|s| fire(&old, false, 12.0, s)) > total(|s| fire(&plain, false, 12.0, s)), "198: over 9in");
    assert!((0..80).all(|s| fire(&old, true, 6.0, s) == fire(&plain, true, 6.0, s)), "198: nothing at 6in");
}

/// What the table writes: the strike-back replayed on a supplied tray, which keeps the lines a door prints.
fn said(att: &UnitStatic, def: &Ctx, needle: &str) -> bool {
    said_in(att, def, false, needle)
}

/// `said` for a strike-back (`charging` false) or a 4" charge.
fn said_in(att: &UnitStatic, def: &Ctx, charging: bool, needle: &str) -> bool {
    let p = [att.melee[0].clone()];
    let back = |tray: &mut Tray| resolve_melee_leg(&[striker(&p, &[0], &[12], &att.ctx)], def, "Target", charging, true, true,
        false, if charging { 4.0 } else { 0.0 }, !charging, false, false, false, false, tray);
    (0..80).any(|s| {
        let faces = back(&mut Tray::seeded(s)).rolls.iter().map(|r| r.faces.clone()).collect();
        let mut tray = Tray::supplied(faces);
        back(&mut tray);
        tray.lines.iter().any(|(_, l)| l.text.contains(needle))
    })
}

#[test]
fn each_form_names_itself_in_the_battle_log_on_a_strike_back() {
    let armoured = defender(4, 5);
    for (sys, fac, base, enhanced) in SHRED.into_iter().chain(BANE) {
        let us = stat(sys, fac, &format!(r#""{base}","{enhanced}""#), NOW);
        assert!(said(&us, &armoured, &format!("{enhanced}:")), "{enhanced}: names itself");
    }
    assert!(said(&stat("aof", "high_elves", r#""Shred in Melee Aura""#, NOW), &armoured, "Shred in Melee:"), "aura");
    let sneaky = stat("aof", "change_disciples", r#""Changebound","Enhanced Changebound""#, NOW).ctx;
    assert!(said(&stat("aof", "change_disciples", "", NOW), &sneaky, "Enhanced Changebound"), "stealth");
}

#[test]
fn the_ranged_slayer_names_itself_in_the_battle_log() {
    let us = stat("aof", "chivalrous_kingdoms", r#""Ranged Slayer Aura""#, NOW);
    let big = Ctx { tough: 3, ..defender(4, 5) };
    let p = [us.shoot[0].clone()];
    let att = Ctx { held: true, ..us.ctx };
    let log = resolve_volley_with_tray(&[striker(&p, &[0], &[12], &att)], &big, "Target", 6.0, 6.0,
        true, true, true, true, &mut Tray::seeded(7)).log;
    assert!(log.iter().any(|l| l.contains("Ranged Slayer")), "{log:?}");
}

#[test]
fn the_slayer_aura_of_gff_and_aofs_pays_on_a_hold_shot_from_199() {
    for (sys, fac) in [("gff", "dao_union"), ("aofs", "chivalrous_kingdoms")] {
        let big = Ctx { tough: 3, ..defender(4, 5) };
        let fire = |us: &UnitStatic, held: bool, dist: f64, seed: i64| {
            let p = [us.shoot[0].clone()];
            let att = Ctx { held, ..us.ctx };
            resolve_volley_with_tray(&[striker(&p, &[0], &[12], &att)], &big, "Target", dist, dist,
                true, true, true, true, &mut Tray::seeded(seed)).wounds
        };
        let (now, plain) = (stat(sys, fac, r#""Ranged Slayer Aura""#, NOW), stat(sys, fac, "", NOW));
        assert!(total(|s| fire(&now, true, 6.0, s)) > total(|s| fire(&plain, true, 6.0, s)), "{sys}: a 6in Hold shot at 199");
        assert!((0..80).all(|s| fire(&now, false, 12.0, s) == fire(&plain, false, 12.0, s)), "{sys}: no Hold, no AP at 199");
    }
}

#[test]
fn an_enhanced_stealth_form_needs_its_base_on_most_models() {
    for (sys, fac, base, enhanced) in [("aof", "change_disciples", "Changebound", "Enhanced Changebound"),
        ("aofs", "hidden_syndicates", "Gloom-Mist", "Enhanced Gloom-Mist"), ("gf", "change_disciples", "Screened", "Enhanced Screened")]
    {
        let plain = stat(sys, fac, "", NOW);
        let into = |def: &Ctx, seed: i64| {
            let p = [plain.shoot[0].clone()];
            resolve_volley_with_tray(&[striker(&p, &[0], &[12], &plain.ctx)], def, "Target", 6.0, 6.0,
                true, true, true, true, &mut Tray::seeded(seed)).wounds
        };
        let alone = stat(sys, fac, &format!(r#""{enhanced}""#), NOW).ctx;
        assert!((0..80).all(|s| into(&alone, s) == into(&plain.ctx, s)), "{enhanced} without {base}: no -1");
        let with = stat(sys, fac, &format!(r#""{base}","{enhanced}""#), NOW).ctx;
        assert!(total(|s| into(&with, s)) < total(|s| into(&plain.ctx, s)), "{enhanced} with {base}: -1 at 6in");
    }
}

#[test]
fn a_shred_aura_beside_warbound_is_named_in_the_battle_log() {
    for rules in [r#""Warbound","Shred in Melee Aura""#, r#""Shred in Melee Aura","Warbound""#] {
        let us = stat("gf", "war_disciples", rules, NOW);
        // Warbound pays on a charge at the closest enemy only: a strike-back has the aura alone, that charge both.
        for (charging, closest, warbound) in [(false, true, false), (true, false, false), (true, true, true)] {
            let att = UnitStatic { ctx: Ctx { target_closest: closest, ..us.ctx }, ..us.clone() };
            let case = format!("{rules}, charging {charging}, closest {closest}");
            assert!(said_in(&att, &defender(4, 5), charging, "Shred in Melee:"), "{case}: the aura");
            assert_eq!(said_in(&att, &defender(4, 5), charging, "Warbound:"), warbound, "{case}: Warbound");
            assert!(!said_in(&att, &defender(4, 5), charging, "weapon's own Shred"), "{case}: the blade has no Shred");
        }
    }
}

/// "If most models in this unit have Machine-Fog, enemies attacking them always get -1": a plain joined Hero does not
/// switch it off, and the Enhanced form without its base gives nothing.
#[test]
fn an_enhanced_evasive_form_needs_its_base_on_most_models_from_199() {
    for (sys, fac, base, enhanced) in [("gf", "machine_cults", "Machine-Fog", "Enhanced Machine-Fog"),
        ("aof", "ghostly_undead", "Empyrean Spirit", "Enhanced Empyrean Spirit")]
    {
        let unit = |rules: &str, epoch: u32| {
            let profile = format!(r#""u":{{"unit_id":"u","name":"u","quality":4,"defense":3,"tough":1,
              "wounds_max":[1,1,1,1],"model_count":4,"caster_value":0,"base_radius":0.016,"game_system":"{sys}",
              "faction_folder":"{fac}","special_rules":[{rules}],"item_grants":[],"attached_hero_rules":[["Tough(3)"]],
              "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#);
            let header = read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{profile}}}}}"#)).expect("header");
            let mut reg = Registries::new(&repo_root());
            UnitStatic::build_for(&mut reg, header.profiles.get("u").expect("u"), epoch).ctx
        };
        let both = format!(r#""{base}","{enhanced}""#);
        assert_eq!(unit(&both, NOW).melee_hit_penalty(0.0), 1, "{enhanced}: most models, on a strike-back");
        assert_eq!(unit(&both, BEFORE).melee_hit_penalty(0.0), 0, "{enhanced}: 198 asks every model");
        assert_eq!(unit(&format!(r#""{enhanced}""#), NOW).melee_hit_penalty(0.0), 0, "{enhanced}: without its base");
    }
}

/// The AoFS spell Wild Hunt lends Melee Slayer to an Outskirt Raiders unit: the rule needs its row there
/// (army book 3.6.1: AP(+2) on a charge at Tough(9) or higher).
#[test]
fn outskirt_raiders_have_the_melee_slayer_row_from_199() {
    let row = |epoch: u32| stat("aofs", "outskirt_raiders", r#""Melee Slayer""#, epoch).melee[0].cond_ap.clone();
    let now = row(NOW);
    assert_eq!((now.len(), now[0].threshold, now[0].ap_bonus, now[0].charge_only), (1, 9, 2, true));
    assert!(row(BEFORE).is_empty(), "198 replays");
}
