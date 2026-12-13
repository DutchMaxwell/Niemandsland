//! Snapshot pins read from AiEv and AiSpell at 511e43bfa (ADR 0005).
//! These compare the public estimate APIs, including the script's use of core math helpers.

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
