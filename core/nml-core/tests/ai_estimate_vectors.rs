//! Snapshot pins read from AiEv and AiSpell at 511e43bfa (ADR 0005).
//! These compare the public estimate APIs, including the script's use of core math helpers.

use nml_core::acts::{
    EPOCH_145_GROWTH_BALANCES, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36,
    PENDING_EPOCH_FATIGUED_IMPACT_EV,
};
use nml_core::unit::{Ctx, ShootProfile};
use nml_core::{combat, spell};

fn defender() -> Ctx {
    Ctx { defense: 4, models: 3, tough: 1, rules_epoch: 73, ..Ctx::default() }
}

#[test]
fn profile_ev_at_the_relentless_boundary() {
    let att = Ctx { quality: 4, models: 1, rules_epoch: 73, ..Ctx::default() };
    let p = ShootProfile { range: 24, attacks: 6, relentless: true, ..ShootProfile::default() };
    for (attacks, distance, script) in [(6, 8.999, 1.5), (6, 9.0, 1.5), (6, 9.001, 2.0), (0, 10.0, 0.0)] {
        let ev = combat::profile_ev(&p, attacks, &att, &defender(), distance, false);
        assert_eq!(ev, script, "attacks={attacks} distance={distance}");
    }
}

#[test]
fn versatile_returns_hit_modifier_then_ap() {
    // At 2 vs 6 both options hit the probability clamps. The script breaks the tie toward AP.
    for (hit, defense, script) in [(2, 6, (0, 1)), (4, 4, (0, 1)), (5, 4, (1, 0)), (4, 5, (1, 0))] {
        assert_eq!(combat::versatile_best_mode(hit, defense, 0, false), script);
    }
}

#[test]
fn spell_facets_and_damage_at_the_epoch_boundary() {
    for (rule, epoch, script, damage) in [
        ("AP(0)", 73, (0, 0, 0, false, false), 3.0),
        ("Unknown(+8)", 73, (0, 0, 0, false, false), 3.0),
        ("AP(+1)", 73, (1, 0, 0, false, false), 4.0),
        ("Destructive", 72, (0, 4, 0, false, false), 3.33333333333333),
        ("Destructive", 73, (0, 0, 1, false, false), 3.0),
        ("Lacerate", 73, (0, 0, 0, true, false), 3.5),
    ] {
        let f = spell::spell_facets(&[rule.into()], epoch);
        assert_eq!((f.ap, f.on6_ap, f.ap_vs_above_half, f.bane, f.ignores_regen), script, "{rule} at {epoch}");
        let ev = spell::spell_damage_ev(6, &defender(), &f);
        assert!((ev - damage).abs() < 1e-12, "{rule} at {epoch}: {ev}");
    }
}

#[test]
fn boost_spending_at_the_floating_point_threshold() {
    // Script columns use (base target, interference) of (4,0), (3,0), (4,1).
    // Only the default gain floor is representable here. Preserve the rounded 0.3 result.
    for (value, script) in [
        (0.0, [0, 0, 0]),
        (0.01, [1, 0, 2]),
        (0.29999, [1, 0, 2]),
        (0.3, [2, 1, 3]),
        (0.30001, [2, 1, 3]),
    ] {
        assert_eq!([0, 1, -1].map(|net| spell::plan_boost(value, 5, net)), script, "{value}");
    }
    assert_eq!(spell::boost_value_of(0.0), 0.01);
    assert_eq!(spell::cast_target(0, 0, 0), 2);
    assert!(spell::official_pick_order(0, 0, 0).is_empty());
}

#[test]
fn known_non_equivalent_inputs() {
    // Script int("2x") gives 2. The strict integer parser rejects that malformed rating.
    let f = spell::spell_facets(&["AP(2x)".into()], 73);
    let parsed = (f.ap, spell::spell_damage_ev(6, &defender(), &f));
    assert_ne!(parsed, (2, 5.0));
    assert_eq!(parsed, (0, 3.0));

    // AiSpell.plan_boost(0.01, 5, 0, 3, 0.0) spends one. Rust has no min_gain argument.
    assert_eq!(spell::plan_boost(0.01, 5, 1), 0);
}

const SCRIPT_EPOCH: u32 = 144;

fn ai_ctx() -> Ctx {
    Ctx {
        quality: 4,
        defense: 4,
        models: 3,
        tough: 1,
        held: true,
        rules_epoch: SCRIPT_EPOCH,
        v36_rules: true,
        modifier_sum: true,
        playtest_rules: true,
        regen_target: 5,
        regen_target_spell: 5,
        ranged_shroud_penalty_in: 6.0,
        ranged_shroud_floor_in: 6.0,
        ..Ctx::default()
    }
}

fn prof(range: i64, attacks: i64) -> ShootProfile {
    ShootProfile { range, attacks, ..ShootProfile::default() }
}

fn rule_set(rules: &[&str]) -> Vec<String> {
    rules.iter().map(|r| (*r).to_string()).collect()
}

fn close(got: f64, want: f64, label: &str) {
    assert!((got - want).abs() < 1e-9, "{label}: got {got}, want {want}");
}

type ShootCase = (&'static str, Vec<ShootProfile>, Vec<usize>, Vec<i64>, Ctx, Ctx, f64, f64);
type MeleeCase = (&'static str, Vec<ShootProfile>, Vec<i64>, Ctx, Ctx, bool, f64, f64);

#[test]
fn frozen_versatile_best_mode_vectors() {
    for (label, hit, defense, ap, bane, script) in [
        ("V1", 4, 4, 0, false, (0, 1)),
        ("V2", 2, 4, 0, false, (0, 1)),
        ("V3", 6, 4, 0, false, (1, 0)),
        ("V4", 4, 2, 0, false, (0, 1)),
        ("V5", 4, 6, 0, false, (1, 0)),
        ("V6", 4, 4, 1, false, (1, 0)),
        ("V7", 4, 4, 3, false, (1, 0)),
        ("V8", 4, 4, 0, true, (0, 1)),
        ("V9", 4, 6, 2, true, (1, 0)),
        ("V10", 6, 6, 0, false, (1, 0)),
        ("V11", 0, 9, 5, false, (0, 1)),
        ("V12", -2, 0, -2, false, (0, 1)),
    ] {
        let got = combat::versatile_best_mode(hit, defense, ap, bane);
        assert_eq!(got, script, "{label}: hit={hit} defense={defense} ap={ap}");
    }
}

#[test]
fn frozen_profile_ev_vectors() {
    let mut bane = prof(24, 6);
    bane.bane = true;
    bane.bypass_regen = true;
    let mut versatile = prof(24, 4);
    versatile.versatile_attack = true;
    let mut ap_reaches = prof(24, 4);
    ap_reaches.ap = 2;
    let mut ap_passes = prof(24, 4);
    ap_passes.ap = 4;
    let mut blast = prof(24, 4);
    blast.blast = 3;
    let mut deadly = prof(24, 4);
    deadly.deadly = 2;
    let mut rending = prof(24, 6);
    rending.rending = true;
    let mut relentless = prof(24, 6);
    relentless.relentless = true;
    let mut melee_specials = prof(0, 6);
    melee_specials.thrust = true;
    let mut out_of_range = prof(24, 4);
    out_of_range.ap = -2;
    out_of_range.rules = rule_set(&["Mystery Special(99)"]);
    let rows = [
        ("PE1", prof(24, 4), 4, ai_ctx(), ai_ctx(), 12.0, false, 1.0),
        ("PE2", prof(24, 4), 4, Ctx { quality: 2, ..ai_ctx() }, Ctx { defense: 2, ..ai_ctx() }, 12.0, false, 0.555_555_555_555_555_5),
        ("PE3", prof(24, 4), 4, Ctx { quality: 6, ..ai_ctx() }, Ctx { defense: 6, ..ai_ctx() }, 12.0, false, 0.555_555_555_555_555_6),
        ("PE4", ap_reaches, 4, ai_ctx(), ai_ctx(), 12.0, false, 1.666_666_666_666_666_7),
        ("PE5", ap_passes, 4, ai_ctx(), ai_ctx(), 12.0, false, 1.666_666_666_666_666_7),
        ("PE6", blast, 4, ai_ctx(), Ctx { models: 2, ..ai_ctx() }, 12.0, false, 2.0),
        ("PE7", deadly, 4, ai_ctx(), Ctx { tough: 3, ..ai_ctx() }, 12.0, false, 2.0),
        ("PE8", rending, 6, ai_ctx(), ai_ctx(), 12.0, false, 1.833_333_333_333_333_5),
        ("PE9", relentless, 6, ai_ctx(), ai_ctx(), 10.0, false, 2.0),
        ("PE10", melee_specials, 6, Ctx { furious: true, ..ai_ctx() }, ai_ctx(), 5.0, true, 2.5),
        ("PE11", bane, 6, ai_ctx(), Ctx { defense: 6, regeneration: true, regen_target: 5, ..ai_ctx() }, 12.0, false, 2.916_666_666_666_666_5),
        ("PE12", versatile, 4, ai_ctx(), ai_ctx(), 10.0, false, 1.333_333_333_333_333_5),
        ("PE13", prof(24, 0), 0, ai_ctx(), ai_ctx(), 12.0, false, 0.0),
        ("PE14", prof(24, 0), 0, ai_ctx(), ai_ctx(), 12.0, false, 0.0),
        ("PE15", out_of_range, 4, Ctx { quality: 9, ..ai_ctx() }, Ctx { defense: 9, ..ai_ctx() }, 12.0, false, 0.555_555_555_555_555_6),
    ];
    for (label, p, attacks, att, def, dist, charging, script) in rows {
        let got = combat::profile_ev(&p, attacks, &att, &def, dist, charging);
        close(got, script, label);
    }
}

#[test]
fn frozen_shoot_ev_vectors() {
    let shrouded = Ctx { ranged_shrouding: true, ..ai_ctx() };
    let cases: Vec<ShootCase> = vec![
        ("S1", vec![prof(24, 4)], vec![0], vec![4], ai_ctx(), ai_ctx(), 12.0, 1.0),
        ("S2", vec![prof(24, 4)], vec![0], vec![4], ai_ctx(), ai_ctx(), 24.0, 1.0),
        ("S3", vec![prof(24, 4)], vec![0], vec![4], ai_ctx(), ai_ctx(), 24.1, 0.0),
        ("S4", vec![prof(24, 4), prof(12, 4)], vec![0, 1], vec![4, 4], ai_ctx(), ai_ctx(), 18.0, 1.0),
        ("S5", vec![prof(24, 4), prof(24, 2)], vec![0, 1], vec![4, 2], ai_ctx(), ai_ctx(), 12.0, 1.5),
        ("S6", vec![prof(10, 6)], vec![0], vec![6], ai_ctx(), shrouded, 6.0, 1.5),
        ("S7", vec![prof(10, 6)], vec![0], vec![6], ai_ctx(), shrouded, 7.0, 0.0),
        ("S8", vec![prof(0, 6)], vec![0], vec![6], ai_ctx(), ai_ctx(), 5.0, 0.0),
        ("S9", vec![prof(24, 0)], vec![0], vec![0], ai_ctx(), ai_ctx(), 12.0, 0.0),
        ("S10", vec![prof(24, 0)], vec![0], vec![0], ai_ctx(), ai_ctx(), 12.0, 0.0),
        ("S11", vec![prof(24, 4)], vec![0], vec![4], Ctx { quality: 6, ..ai_ctx() }, Ctx { defense: 6, ..ai_ctx() }, 12.0, 0.555_555_555_555_555_6),
        ("S12", vec![ShootProfile { rules: rule_set(&["Mystery(99)"]), ..prof(24, 4) }], vec![0], vec![4], Ctx { quality: 9, ..ai_ctx() }, Ctx { defense: 6, ..ai_ctx() }, 12.0, 0.555_555_555_555_555_6),
    ];
    for (label, profiles, keep, attacks, att, def, dist, script) in cases {
        let got = combat::shoot_ev(&profiles, &keep, &attacks, &att, &def, dist);
        close(got, script, label);
    }
}

#[test]
fn frozen_melee_ev_vectors() {
    let mut thrust = prof(0, 3);
    thrust.thrust = true;
    let mut versatile = prof(0, 4);
    versatile.versatile_attack = true;
    let mut unknown = prof(0, 4);
    unknown.rules = rule_set(&["Mystery(99)"]);
    let cases: Vec<MeleeCase> = vec![
        ("M1", vec![prof(0, 4)], vec![4], ai_ctx(), ai_ctx(), false, 0.0, 1.0),
        ("M2", vec![thrust], vec![3], ai_ctx(), ai_ctx(), true, 5.0, 1.0),
        ("M3", vec![prof(0, 6)], vec![6], Ctx { furious: true, ..ai_ctx() }, ai_ctx(), true, 5.0, 2.0),
        ("M4", vec![prof(0, 4), prof(24, 4)], vec![4, 4], ai_ctx(), ai_ctx(), false, 0.0, 1.0),
        ("M5", vec![prof(0, 4)], vec![4], Ctx { impact: 2, ..ai_ctx() }, ai_ctx(), true, 5.0, 3.5),
        ("M6", vec![prof(0, 4)], vec![4], Ctx { impact: 1, heavy_impact: 1, ..ai_ctx() }, ai_ctx(), true, 5.0, 3.916_666_666_666_667),
        ("M7", vec![prof(0, 0)], vec![0], Ctx { ravage: 2, ..ai_ctx() }, ai_ctx(), false, 0.0, 1.0),
        ("M8", vec![prof(0, 0)], vec![0], Ctx { ravage: 2, ..ai_ctx() }, Ctx { regeneration: true, regen_target: 5, ..ai_ctx() }, false, 0.0, 0.666_666_666_666_666_7),
        ("M9", vec![prof(0, 4)], vec![4], Ctx { fatigued: true, ravage: 2, ..ai_ctx() }, ai_ctx(), false, 0.0, 0.333_333_333_333_333_3),
        ("M10", vec![prof(0, 0)], vec![0], Ctx { models: 0, impact: 0, ravage: 0, ..ai_ctx() }, ai_ctx(), true, 5.0, 0.0),
        ("M11", vec![versatile], vec![4], ai_ctx(), ai_ctx(), true, 7.0, 1.333_333_333_333_333_5),
        ("M12", vec![unknown], vec![4], Ctx { quality: 9, ..ai_ctx() }, Ctx { defense: 9, ..ai_ctx() }, false, 0.0, 0.555_555_555_555_555_6),
    ];
    for (label, profiles, attacks, att, def, charging, charge_from, script) in cases {
        let got = combat::melee_ev(&profiles, &attacks, &att, &def, charging, charge_from);
        close(got, script, label);
    }
}

#[test]
fn frozen_impact_ev_vectors() {
    let braced = Ctx { brace_models: 1, brace_impact_per_model: Some(2), ..ai_ctx() };
    let braced_big = Ctx { brace_models: 1, brace_impact_per_model: Some(5), ..ai_ctx() };
    let cases = [
        ("I1", Ctx { impact: 2, ..ai_ctx() }, ai_ctx(), 2.5),
        ("I2", Ctx { heavy_impact: 1, ..ai_ctx() }, ai_ctx(), 1.666_666_666_666_667),
        ("I3", Ctx { impact: 1, heavy_impact: 1, ..ai_ctx() }, ai_ctx(), 2.916_666_666_666_667),
        ("I4", Ctx { impact: 2, ..ai_ctx() }, braced, 1.666_666_666_666_666_7),
        ("I5", Ctx { impact: 1, models: 2, ..ai_ctx() }, braced_big, 0.0),
        ("I6", Ctx { impact: 2, ..ai_ctx() }, Ctx { fatigued: true, ..braced }, 2.5),
        ("I7", Ctx { impact: 2, ..ai_ctx() }, Ctx { counter_models: 2, ..ai_ctx() }, 2.5),
        ("I8", Ctx { impact: 2, models: 0, ..ai_ctx() }, ai_ctx(), 0.0),
        ("I9", Ctx { ..ai_ctx() }, ai_ctx(), 0.0),
        ("I10", Ctx { impact: 2, ..ai_ctx() }, Ctx { regeneration: true, regen_target: 5, ..ai_ctx() }, 1.666_666_666_666_667),
        ("I11", Ctx { impact: 2, ..ai_ctx() }, Ctx { parry_dice: 2, ..ai_ctx() }, 2.5),
        ("I12", Ctx { impact: 2, ..ai_ctx() }, Ctx { defense: 6, ..ai_ctx() }, 4.166_666_666_666_667),
        ("I13", Ctx { impact: 2, ..ai_ctx() }, Ctx { defense: 2, shielded: true, ..ai_ctx() }, 0.833_333_333_333_333_1),
        ("I14", Ctx { impact: -1, heavy_impact: -1, ..ai_ctx() }, ai_ctx(), 0.0),
        ("I15", Ctx { impact: 2, ..ai_ctx() }, Ctx { defense: 9, ..ai_ctx() }, 4.166_666_666_666_667),
        ("I16", Ctx { fatigued: true, impact: 2, rules_epoch: PENDING_EPOCH_FATIGUED_IMPACT_EV, ..ai_ctx() }, ai_ctx(), 0.0),
        ("I17", Ctx { fatigued: true, heavy_impact: 1, rules_epoch: PENDING_EPOCH_FATIGUED_IMPACT_EV, ..ai_ctx() }, ai_ctx(), 0.0),
    ];
    for (label, att, def, script) in cases {
        let got = combat::impact_ev(&att, &def);
        close(got, script, label);
    }
}

#[test]
fn fatigued_ravage_counter_and_impact_epoch_gates() {
    let melee_prof = [prof(0, 4)];
    let fatigued_ravager_72 = Ctx { fatigued: true, ravage: 2, rules_epoch: EPOCH_72_PLAYTEST_RULES, ..ai_ctx() };
    let fatigued_ravager_73 = Ctx { rules_epoch: EPOCH_73_V36, ..fatigued_ravager_72 };
    close(combat::ravage_ev(&fatigued_ravager_72, &ai_ctx()), 1.0, "ravage fatigued at 72");
    close(combat::ravage_ev(&fatigued_ravager_73, &ai_ctx()), 0.0, "ravage fatigued at 73");
    close(combat::melee_ev(&melee_prof, &[4], &fatigued_ravager_72, &ai_ctx(), false, 0.0), 1.333_333_333_333_333_3, "M9 at 72");
    close(combat::melee_ev(&melee_prof, &[4], &fatigued_ravager_73, &ai_ctx(), false, 0.0), 0.333_333_333_333_333_3, "M9 at 73");

    let charger = Ctx { impact: 2, ..ai_ctx() };
    let counter_def_72 = Ctx { counter_models: 2, rules_epoch: EPOCH_72_PLAYTEST_RULES, ..ai_ctx() };
    let counter_def_73 = Ctx { rules_epoch: EPOCH_73_V36, ..counter_def_72 };
    close(combat::impact_ev(&charger, &counter_def_72), 1.666_666_666_666_666_7, "I7 counter cut at 72");
    close(combat::impact_ev(&charger, &counter_def_73), 2.5, "I7 counter ignored at 73");

    // Fatigued charger Impact/Heavy Impact stays byte-identical below PENDING_EPOCH_FATIGUED_IMPACT_EV (161).
    for epoch in [EPOCH_73_V36, EPOCH_145_GROWTH_BALANCES, PENDING_EPOCH_FATIGUED_IMPACT_EV - 1] {
        let att_plain = Ctx { fatigued: true, impact: 2, rules_epoch: epoch, ..ai_ctx() };
        let att_heavy = Ctx { fatigued: true, heavy_impact: 1, rules_epoch: epoch, ..ai_ctx() };
        close(combat::impact_ev(&att_plain, &ai_ctx()), 2.5, &format!("impact fatigued kept at {epoch}"));
        close(combat::impact_ev(&att_heavy, &ai_ctx()), 1.666_666_666_666_667, &format!("heavy impact fatigued kept at {epoch}"));
    }
    let att_both_161 = Ctx { fatigued: true, impact: 1, heavy_impact: 1, rules_epoch: PENDING_EPOCH_FATIGUED_IMPACT_EV, ..ai_ctx() };
    close(combat::impact_ev(&att_both_161, &ai_ctx()), 0.0, "impact + heavy impact fatigued zeroed at 161");
}

#[test]
fn fatigued_charger_impact_ev_zeroed_at_pending_epoch_161() {
    let att_plain = Ctx { fatigued: true, impact: 2, rules_epoch: PENDING_EPOCH_FATIGUED_IMPACT_EV, ..ai_ctx() };
    let att_heavy = Ctx { fatigued: true, heavy_impact: 1, rules_epoch: PENDING_EPOCH_FATIGUED_IMPACT_EV, ..ai_ctx() };
    close(combat::impact_ev(&att_plain, &ai_ctx()), 0.0, "fatigued Impact(2) at 161");
    close(combat::impact_ev(&att_heavy, &ai_ctx()), 0.0, "fatigued Heavy Impact(1) at 161");
}

#[test]
fn frozen_spell_damage_ev_vectors() {
    let regen_def = Ctx { defense: 6, regeneration: true, regen_target: 5, regen_target_spell: 5, ..ai_ctx() };
    let cases: Vec<(&str, i64, Ctx, Vec<String>, f64)> = vec![
        ("SP1", 6, ai_ctx(), rule_set(&[]), 3.0),
        ("SP2", 6, Ctx { defense: 2, ..ai_ctx() }, rule_set(&[]), 0.999_999_999_999_999_8),
        ("SP3", 6, Ctx { defense: 6, ..ai_ctx() }, rule_set(&[]), 5.0),
        ("SP4", 6, ai_ctx(), rule_set(&["AP(2)"]), 5.0),
        ("SP5", 6, ai_ctx(), rule_set(&["AP(4)"]), 5.0),
        ("SP6", 4, Ctx { models: 2, ..ai_ctx() }, rule_set(&["Blast(3)"]), 4.0),
        ("SP7", 6, Ctx { tough: 3, ..ai_ctx() }, rule_set(&["Deadly(2)"]), 6.0),
        ("SP8", 6, regen_def, rule_set(&["Bane"]), 5.833_333_333_333_333),
        ("SP9", 6, regen_def, rule_set(&["Lacerate"]), 3.888_888_888_888_889_3),
        ("SP10", 6, Ctx { above_half_strength: true, ..ai_ctx() }, rule_set(&["Destructive"]), 4.0),
        ("SP11", 6, ai_ctx(), rule_set(&["Surge"]), 3.5),
        ("SP12", 6, ai_ctx(), rule_set(&["Crack", "Shred"]), 4.333_333_333_333_334),
        ("SP13", 0, ai_ctx(), rule_set(&[]), 0.0),
        ("SP14", -3, ai_ctx(), rule_set(&[]), 0.0),
        ("SP15", 6, ai_ctx(), rule_set(&["Mystery(9)"]), 3.0),
    ];
    for (label, hits, def, rules, script) in cases {
        let f = spell::spell_facets(&rules, SCRIPT_EPOCH);
        let got = spell::spell_damage_ev(hits, &def, &f);
        close(got, script, label);
    }
}

#[test]
fn frozen_boost_value_of_vectors() {
    for (label, input, script) in [
        ("B1", 0.0, 0.01),
        ("B2", -0.0, 0.01),
        ("B3", -1.0, 0.01),
        ("B4", 1e-12, 0.000000000001),
        ("B5", 0.01, 0.01),
        ("B6", 0.05, 0.05),
        ("B7", 0.099999999, 0.099999999),
        ("B8", 0.3, 0.3),
        ("B9", 1.0, 1.0),
        ("B10", 3.3333333333333335, 3.333_333_333_333_333_5),
    ] {
        close(spell::boost_value_of(input), script, label);
    }
}
