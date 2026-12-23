//! Army books 3.6.1: only several instances of the SAME rule do not stack, so two different rules of one unit that each give
//! enemies -1 to hit give -2 (Machine-Fog + Stealth, Entrenched + Stealth, Grounded Evasion + Machine-Fog / Gloom-Mist,
//! Dodge + Melee Evasion, Evasive + Melee Evasion), on the dice, in the note and in the computer's estimate. Read through the
//! real registries, Quality 4 attackers. RED: `EPOCH_199_MARK_GRANTS` off (the 198 legs) - the best rule pays alone.
use super::*;
use super::melee_landing_gaps::two_unit_melee;
use crate::acts::{read_act_header, EPOCH_199_MARK_GRANTS};
use crate::dice::resolve_shooting_with_tray;

const NOW: u32 = EPOCH_199_MARK_GRANTS;
const BEFORE: u32 = EPOCH_199_MARK_GRANTS - 1;
type Army = (&'static str, &'static str);
const CULTS: Army = ("gf", "machine_cults");
const GUARD: Army = ("gf", "human_defense_force");
const SYNDICATE: Army = ("aofs", "hidden_syndicates");
const ELVES: Army = ("aof", "wood_elves");
const CLANS: Army = ("gff", "ratmen_clans");

fn carrier((system, faction): Army, rules: &[&str], epoch: u32) -> UnitStatic {
    let list = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let header = read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{"c":{{"unit_id":"c","name":"Def","quality":4,
        "defense":4,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,"base_radius":0.016,"game_system":"{system}",
        "faction_folder":"{faction}","special_rules":[{list}],"item_grants":[],"attached_hero_rules":[],
        "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}}}}}"#)).expect("header");
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    UnitStatic::build_for(&mut crate::rules::Registries::new(&root), header.profiles.get("c").expect("c"), epoch)
}

/// A shot from `dist_in` at an unmoved carrier, `near` terrain or in the open: its to-hit target.
fn shot(army: Army, rules: &[&str], epoch: u32, dist_in: f64, near: bool, unstoppable: bool) -> i64 {
    shot_said(army, rules, epoch, dist_in, near, unstoppable).0
}

/// `shot` with the to-hit line it says.
fn shot_said(army: Army, rules: &[&str], epoch: u32, dist_in: f64, near: bool, unstoppable: bool) -> (i64, String) {
    let mut def = Ctx { moved_round: 1, act_moved_round: 1, round: 2, rules_epoch: epoch, ..carrier(army, rules, epoch).ctx };
    def.fold_stealth_alias_unmoved();
    def.hit_rules.iter_mut().filter(|h| h.near).for_each(|h| h.near_ok = near);
    if def.stealth_alias_near_terrain && !near { def.stealth_alias_penalty = 0; }
    let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 10, count: 1, unstoppable, ..Default::default() }];
    let att = Ctx { quality: 4, rules_epoch: epoch, ..Default::default() };
    let mut tray = Tray::supplied((0..24).map(|_| vec![1u8; 24]).collect());
    let target = resolve_shooting_with_tray(&rifle, &[0], &[10], &att, &def, dist_in, &mut tray).rolls[0].target;
    let mut lines = tray.all_lines().into_iter().filter_map(|l| Some(l.text.strip_prefix("To-hit vs ")?.split_once(": ")?.1.to_string()));
    let said = lines.next().unwrap_or_default();
    assert_eq!(lines.next(), None, "one to-hit line per volley");
    (target, said)
}

#[test]
fn a_shot_names_every_rule_that_counts() {
    let unmoved = "(has not activated and moved this round)";
    for (army, rules, dist_in, near, said) in [
        (CULTS, &["Machine-Fog", "Stealth"][..], 12.0, false, format!("Stealth -1, Machine-Fog -1 {unmoved} → hits on 6+")),
        (GUARD, &["Entrenched", "Stealth"], 14.0, false, "Stealth -1, Entrenched -1 over 12\" → hits on 6+".into()),
        (CULTS, &["Machine-Fog", "Grounded Evasion"], 12.0, true, format!("Machine-Fog -1 {unmoved}, Grounded Evasion -1 (within 1\" of terrain) → hits on 6+")),
        (CULTS, &["Machine-Fog", "Grounded Evasion"], 12.0, false, format!("Machine-Fog -1 {unmoved} → hits on 5+")),
    ] {
        assert_eq!(shot_said(army, rules, NOW, dist_in, near, false).1, said, "{rules:?} from {dist_in} in, near {near}");
    }
}

struct Strike { epoch: u32, from_in: f64, near: bool, fatigued: bool, unstoppable: bool }
const CHARGE: Strike = Strike { epoch: NOW, from_in: 7.0, near: false, fatigued: false, unstoppable: false };

/// A strike at the unmoved carrier through the real melee, on a board (`near`: a ruin under every model): its to-hit target
/// and the note of the to-hit line. `from_in` 0.0 = a strike back.
fn strike(army: Army, rules: &[&str], how: Strike) -> (i64, String) {
    let (mut statics, mut st) = two_unit_melee(3, 5, 1);
    statics[0].ctx.rules_epoch = how.epoch;
    statics[0].melee[0].unstoppable = how.unstoppable;
    statics[1].ctx = Ctx { quality: 4, defense: 4, tough: 1, models: 5, rules_epoch: how.epoch, ..carrier(army, rules, how.epoch).ctx };
    (st.round, st.fatigued[1]) = (2, how.fatigued);
    let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cells: if how.near { (15..18).map(|z| [17.0, z as f64, crate::terrain::RUINS as f64]).collect() } else { vec![] },
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let seams = Seams { rules_epoch: how.epoch, tray_exact: true, ..Seams::default() };
    let (mut hit, mut tray) = (ShootResult::default(), Tray::supplied((0..24).map(|_| vec![1u8; 24]).collect()));
    strike_phase(&statics, &mut st, 0, 1, how.from_in > 0.0, how.from_in, seams, &mut tray, &mut hit, StrikeSet::All, Cover::Board(&board));
    let note = tray.all_lines().into_iter().find_map(|l| Some(l.text.strip_prefix("To-hit vs Def: ")?.split(" \u{2192}").next()?.to_string()));
    (hit.rolls.iter().find(|r| r.kind == "attack").expect("a strike").target, note.unwrap_or_default())
}

#[test]
fn two_different_rules_both_count_on_a_shot_and_below_199_the_best_one() {
    for (army, rules, dist_in, near, now, before) in [
        (CULTS, &["Machine-Fog", "Stealth"][..], 12.0, false, 6, 5), (GUARD, &["Entrenched", "Stealth"], 14.0, false, 6, 5),
        (CULTS, &["Grounded Evasion", "Machine-Fog"], 12.0, true, 6, 5), (SYNDICATE, &["Grounded Evasion", "Gloom-Mist"], 12.0, true, 6, 5),
        // each alone, or where the other does not hold: one -1, as ever
        (CULTS, &["Machine-Fog"], 12.0, false, 5, 5), (CULTS, &["Machine-Fog", "Stealth"], 6.0, false, 5, 5), (GUARD, &["Entrenched", "Stealth"], 10.0, false, 5, 5),
        (CLANS, &["Evasive", "Melee Evasion"], 12.0, false, 5, 5), (CULTS, &["Grounded Evasion"], 12.0, false, 4, 4),
    ] {
        assert_eq!((shot(army, rules, NOW, dist_in, near, false), shot(army, rules, BEFORE, dist_in, near, false)), (now, before), "{rules:?} from {dist_in} in, near {near}");
        assert_eq!(shot(army, rules, NOW, dist_in, near, true), 4, "Unstoppable ignores every one of {rules:?}");
    }
}

/// In the open Grounded Evasion does not hold. Listed first it pushed Machine-Fog / Gloom-Mist out (the first of two equal rules
/// won), so two rules gave less than one.
#[test]
fn a_rule_that_does_not_hold_leaves_the_other_alone() {
    for (army, other) in [(CULTS, "Machine-Fog"), (SYNDICATE, "Gloom-Mist")] {
        let pair = ["Grounded Evasion", other];
        assert_eq!((shot(army, &pair, NOW, 12.0, false, false), shot(army, &pair, BEFORE, 12.0, false, false)), (5, 4), "a shot at {pair:?} in the open");
        assert_eq!((strike(army, &pair, CHARGE).0, strike(army, &pair, Strike { epoch: BEFORE, ..CHARGE }).0), (5, 4), "a charge at {pair:?} in the open");
    }
}

#[test]
fn two_different_rules_both_count_in_melee_and_each_is_named() {
    let unmoved = "(has not activated and moved this round)";
    for (army, rules, near, target, note) in [
        (ELVES, &["Dodge", "Melee Evasion"][..], false, 6, "Melee Evasion -1, Dodge -1".to_string()), (CLANS, &["Evasive", "Melee Evasion"], false, 6, "Evasive -1, Melee Evasion -1".into()),
        (CULTS, &["Machine-Fog", "Grounded Evasion"], true, 6, format!("Machine-Fog -1 {unmoved}, Grounded Evasion -1 (within 1\" of terrain)")),
        (ELVES, &["Dodge"], false, 5, "Dodge -1".into()), (CULTS, &["Machine-Fog", "Stealth"], false, 5, format!("Machine-Fog -1 {unmoved}")),
    ] {
        assert_eq!(strike(army, rules, Strike { near, ..CHARGE }), (target, note), "{rules:?}");
        assert_eq!(strike(army, rules, Strike { near, epoch: BEFORE, ..CHARGE }).0, 5, "{rules:?} below 199");
        assert_eq!(strike(army, rules, Strike { near, unstoppable: true, ..CHARGE }).0, 4, "Unstoppable ignores every one of {rules:?}");
    }
}

#[test]
fn a_fatigued_defender_keeps_melee_evasion_and_loses_dodge() {
    assert_eq!(strike(ELVES, &["Dodge", "Melee Evasion"], Strike { fatigued: true, ..CHARGE }), (5, "Melee Evasion -1".into()));
}

/// Grounded Evasion holds "when attacking them": on a strike back too, unlike the rules that name a charge.
#[test]
fn grounded_evasion_holds_against_every_strike_near_terrain() {
    let back = |rules: &[&str], near| strike(CULTS, rules, Strike { from_in: 0.0, near, ..CHARGE }).0;
    assert_eq!((back(&["Grounded Evasion"], true), back(&["Grounded Evasion"], false), back(&["Machine-Fog"], true)), (5, 4, 4));
}

/// The unit's rule list may name them in any order: same number on a shot, a charge and a strike back, near terrain and in the
/// open. Below 199 the first of two equal rules won, so Grounded Evasion before Machine-Fog gave another number than after it.
#[test]
fn the_order_of_the_rule_list_does_not_matter() {
    let all = |army: Army, rules: &[&str], epoch: u32, near: bool| (shot(army, rules, epoch, 12.0, near, false),
        strike(army, rules, Strike { epoch, near, ..CHARGE }).0, strike(army, rules, Strike { epoch, near, from_in: 0.0, ..CHARGE }).0);
    for (army, rules) in [
        (CULTS, &["Machine-Fog", "Stealth"][..]), (GUARD, &["Entrenched", "Stealth"]), (CULTS, &["Grounded Evasion", "Machine-Fog"]),
        (SYNDICATE, &["Grounded Evasion", "Gloom-Mist"]), (ELVES, &["Dodge", "Melee Evasion"]), (CLANS, &["Evasive", "Melee Evasion"]),
        (CULTS, &["Machine-Fog", "Enhanced Machine-Fog", "Stealth"]), (CULTS, &["Stealth", "Stealth Aura"]),
    ] {
        let turned: Vec<&str> = rules.iter().rev().copied().collect();
        for near in [false, true] {
            assert_eq!(all(army, rules, NOW, near), all(army, &turned, NOW, near), "{rules:?} and {turned:?}, near {near}");
        }
    }
    let below = |rules: &[&str]| shot(CULTS, rules, BEFORE, 12.0, false, false);
    assert_eq!((below(&["Grounded Evasion", "Machine-Fog"]), below(&["Machine-Fog", "Grounded Evasion"])), (4, 5), "below 199 it did");
}

#[test]
fn the_same_rule_counts_once() {
    for (army, rules, target) in [
        (CULTS, &["Stealth", "Stealth Aura"][..], 5), (CULTS, &["Machine-Fog", "Machine-Fog"], 5), (("gf", "change_disciples"), &["Screened", "Enhanced Screened"], 5),
        // the Enhanced form replaces its own base only
        (CULTS, &["Machine-Fog", "Enhanced Machine-Fog"], 5), (CULTS, &["Machine-Fog", "Enhanced Machine-Fog", "Stealth"], 6),
    ] {
        assert_eq!(shot(army, rules, NOW, 12.0, false, false), target, "{rules:?}");
    }
}

/// The computer's estimate pays the same sum: hits on 6+ instead of 4+ are a third, on 5+ two thirds of a plain target's.
#[test]
fn the_estimate_pays_the_same_sum() {
    let ev = |army: Army, rules: &[&str], range: i64| {
        let p = ShootProfile { name: "W".into(), range, attacks: 6, count: 1, ..Default::default() };
        let att = Ctx { quality: 4, rules_epoch: NOW, ..Default::default() };
        let def = Ctx { moved_round: 1, act_moved_round: 1, round: 2, ..carrier(army, rules, NOW).ctx };
        crate::combat::profile_ev(&p, 6, &att, &def, 12.0, range == 0)
    };
    for (army, rules, range, share) in [
        (CULTS, &["Machine-Fog", "Stealth"][..], 24, 1.0 / 3.0), (GUARD, &["Entrenched"], 24, 1.0), (CULTS, &["Machine-Fog"], 24, 2.0 / 3.0),
        (ELVES, &["Dodge", "Melee Evasion"], 0, 1.0 / 3.0), (CLANS, &["Evasive", "Melee Evasion"], 0, 1.0 / 3.0), (ELVES, &["Dodge"], 0, 2.0 / 3.0),
    ] {
        let got = ev(army, rules, range) / ev(army, &[], range);
        assert!((got - share).abs() < 1e-9, "{rules:?} range {range}: {got} of a plain target's, expected {share}");
    }
}
