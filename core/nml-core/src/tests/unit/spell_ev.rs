use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::spell::{self, CAST_BASE_TARGET, TOKEN_VALUE_EPS};
use crate::spell_ev::{self, EvProfile, SpellEffect};
use crate::unit::{Ctx, ShootProfile};

#[test]
fn grant_facet_and_pick_order_match_script_vectors() {
    for (input, want) in [
        ("Furious", "furious"), ("Relentless", "relentless"), ("Rending", "rending"),
        ("Surge", "surge"), ("Indirect", "indirect"), ("Shred", "shred"), ("Bane", "bane"),
        ("  Bane  ", "bane"), ("Bane in Melee", "bane"), ("Bane when Shooting", "bane"),
        ("Indirect when Shooting", "indirect"), ("Primal Boost", ""), ("Furious Boost", ""),
        ("Bane Aura", ""), ("Hit & Run Fighter Aura", ""), ("Unstoppable", ""),
        ("Unstoppable in Melee", ""), ("Quick Shot", ""), ("Steadfast", ""),
        ("Unknown Rule", ""), ("", ""),
    ] { assert_eq!(spell_ev::grant_facet(input), want, "grant_facet({input:?})"); }
    for (size, d3, cx, want) in [
        (0, 2, 1, vec![]), (-3, 2, 1, vec![]), (1, 1, 0, vec![0]),
        (6, 1, 2, vec![2, 3, 4, 5, 0, 1]), (6, 3, 3, vec![5, 0, 1, 2, 3, 4]),
        (4, 3, 3, vec![1, 2, 3, 0]), (5, 0, 1, vec![1, 2, 3, 4, 0]),
        (5, 9, 1, vec![3, 4, 0, 1, 2]), (5, 2, -2, vec![1, 2, 3, 4, 0]),
    ] { assert_eq!(spell_ev::official_pick_order(size, d3, cx), want); }
}

#[test]
fn plan_boost_and_boost_value_match_frozen_and_script_vectors() {
    let eps = TOKEN_VALUE_EPS;
    for (v, a, i, b, m, w) in [
        (0.0, 5, 0, 4, eps, 0), (0.01, 5, 0, 4, eps, 1), (0.29999, 5, 0, 4, eps, 1),
        (0.3, 5, 0, 4, eps, 2), (0.30001, 5, 0, 4, eps, 2), (0.01, 5, 0, 3, eps, 0),
        (0.29999, 5, 0, 3, eps, 0), (0.3, 5, 0, 3, eps, 1), (0.01, 5, 1, 4, eps, 2),
        (0.29999, 5, 1, 4, eps, 2), (0.3, 5, 1, 4, eps, 3), (0.01, 5, 0, 3, 0.0, 1),
        (0.2, 4, 1, CAST_BASE_TARGET, eps, 2), (3.0, 4, 0, 2, eps, 0),
        (3.0, 4, 0, CAST_BASE_TARGET, eps, 2), (-1.0, 4, 0, 4, eps, 0),
        (3.0, 0, 0, 4, eps, 0), (3.0, -2, 0, 4, eps, 0), (0.5, 4, 0, 3, 0.2, 0), (1.5, 4, 0, 3, 0.2, 1),
    ] { assert_eq!(spell_ev::plan_boost(v, a, i, b, m), w); }
    for (input, want) in [
        (0.0, 0.01), (-0.0, 0.01), (-1.0, 0.01), (1e-12, 1e-12), (0.01, 0.01),
        (0.05, 0.05), (0.099999999, 0.099999999), (0.3, 0.3), (1.0, 1.0),
        (3.3333333333333335, 3.3333333333333335),
    ] { assert_eq!(spell_ev::boost_value_of(input), want); }
}

#[test]
fn spell_damage_ev_matches_epoch_and_regen_script_vectors() {
    let base = |e: u32| Ctx {
        defense: 4, models: 1, tough: 1, regen_target: 5, regen_target_spell: 5,
        playtest_rules: e >= EPOCH_72_PLAYTEST_RULES, ..Ctx::default()
    };
    type Case = (&'static str, u32, i64, Ctx, &'static [&'static str], f64);
    let cases: [Case; 13] = [
        ("E71_lac", 71, 6, Ctx { regeneration: true, ..base(71) }, &["Lacerate"], 3.4999999999999996),
        ("E72_lac", 72, 6, Ctx { regeneration: true, ..base(72) }, &["Lacerate"], 2.3333333333333335),
        ("E71_d3", 71, 6, Ctx { regeneration: true, ..base(71) }, &["Deadly(3)"], 2.0),
        ("E72_d3", 72, 6, Ctx { regeneration: true, ..base(72) }, &["Deadly(3)"], 2.8888888888888884),
        ("E72_twin", 72, 6, Ctx { regeneration: true, regen_target_spell: 2, ..base(72) }, &[], 0.5),
        ("E72_reg", 72, 6, Ctx { regeneration: true, ..base(72) }, &[], 2.0),
        ("E73_purge", EPOCH_73_V36, 6, Ctx { shaken_or_fatigued: true, ..base(73) }, &["Purge"], 5.0),
        ("E73_reap", EPOCH_73_V36, 6, Ctx { shaken_or_fatigued: true, ..base(73) }, &["Reap"], 4.0),
        ("E73_frag", EPOCH_73_V36, 6, Ctx { defense: 5, ..base(73) }, &["Fragment"], 5.333333333333334),
        ("E73_oblit", EPOCH_73_V36, 6, Ctx { defense: 5, tough: 3, regeneration: true, ..base(73) }, &["Obliterate"], 5.333333333333334),
        ("E73_blast0", EPOCH_73_V36, 2, Ctx { models: 0, ..base(73) }, &["Blast(3)"], 1.0),
        ("E73_shcov", EPOCH_73_V36, 4, Ctx { models: 5, shielded: true, in_cover: true, ..base(73) }, &[], 2.0),
        ("E73_empty", EPOCH_73_V36, 6, base(73), &[], 3.0),
    ];
    for (label, epoch, hits, def, rules, want) in cases {
        let owned: Vec<String> = rules.iter().map(|r| (*r).to_string()).collect();
        let got = spell_ev::spell_damage_ev(hits, &def, &spell::spell_facets(&owned, epoch));
        assert!((got - want).abs() <= 1e-12, "{label}: got {got}, want {want}");
    }
}

#[test]
fn spell_modifier_delta_and_side_ev_match_script_vectors() {
    let ctx = |ep: u32| Ctx {
        quality: 4, defense: 4, models: 1, tough: 1, held: true,
        rules_epoch: ep, v36_rules: ep >= EPOCH_73_V36, playtest_rules: ep >= EPOCH_72_PLAYTEST_RULES,
        modifier_sum: true, regen_target: 5, regen_target_spell: 5,
        ranged_shroud_penalty_in: 6.0, ranged_shroud_floor_in: 6.0, ..Ctx::default()
    };
    let ep = |p: ShootProfile| EvProfile { profile: p, ..EvProfile::default() };
    let melee = || vec![ep(ShootProfile { attacks: 6, range: 0, ..ShootProfile::default() })];
    let ranged = || vec![ep(ShootProfile { attacks: 4, range: 18, ..ShootProfile::default() })];
    let eff = |scope: &str, hm: Option<i64>, dm: Option<i64>, g: &str| SpellEffect {
        scope: scope.into(), hit_mod: hm, def_mod: dm, grants_rule: g.into(),
    };
    let reg = |e: u32| Ctx { regeneration: true, ..ctx(e) };
    let nobypass = vec![EvProfile {
        profile: ShootProfile { attacks: 6, ..ShootProfile::default() },
        explicit_bypass_regen: Some(false), ..EvProfile::default()
    }];
    let mixed = || vec![
        ep(ShootProfile { attacks: 4, range: 18, ..ShootProfile::default() }),
        ep(ShootProfile { attacks: 6, range: 0, ap: 1, ..ShootProfile::default() }),
    ];
    type ModCase = (&'static str, Vec<EvProfile>, Ctx, Ctx, SpellEffect, bool, f64, bool, f64, f64);
    let cases: Vec<ModCase> = vec![
        ("empty", vec![], ctx(148), ctx(148), eff("", Some(1), None, ""), true, 12.0, false, 0.0, 0.0),
        ("scope_ml", ranged(), ctx(148), ctx(148), eff("melee", Some(1), None, ""), true, 12.0, false, 0.0, 1.0),
        ("scope_sh", melee(), ctx(148), ctx(148), eff("shooting", Some(1), None, ""), false, 0.0, true, 0.0, 1.5),
        ("scope_ch0", melee(), ctx(148), ctx(148), eff("charging", Some(1), None, ""), false, 0.0, false, 0.0, 1.5),
        ("scope_ch1", melee(), ctx(148), ctx(148), eff("charging", Some(1), None, ""), false, 0.0, true, 0.5, 1.5),
        ("hit+1", melee(), ctx(148), ctx(148), eff("", Some(1), None, ""), false, 0.0, false, 0.5, 1.5),
        ("hit-1", melee(), ctx(148), ctx(148), eff("", Some(-1), None, ""), false, 0.0, false, -0.5, 1.5),
        ("hit_stk", melee(), Ctx { hit_mod: 1, ..ctx(148) }, ctx(148), eff("", Some(1), None, ""), false, 0.0, false, 0.5, 2.0),
        ("hit_fat", melee(), Ctx { fatigued: true, ..ctx(148) }, ctx(148), eff("", Some(2), None, ""), false, 0.0, false, 0.0, 0.5),
        ("def+1", melee(), ctx(148), ctx(148), eff("", None, Some(1), ""), false, 0.0, false, -0.5, 1.5),
        ("def-1_imp", melee(), Ctx { models: 3, impact: 2, ..ctx(148) }, ctx(148), eff("", None, Some(-1), ""), false, 0.0, true, 4.0 / 3.0, 4.0),
        ("def_cl2", melee(), ctx(148), Ctx { defense: 2, ..ctx(148) }, eff("", None, Some(2), ""), false, 0.0, false, 0.0, 0.5),
        ("def_cl6", melee(), ctx(148), Ctx { defense: 6, ..ctx(148) }, eff("", None, Some(-2), ""), false, 0.0, false, 0.0, 2.5),
        ("g_bane", melee(), ctx(148), ctx(148), eff("", None, None, "Bane"), false, 0.0, false, 0.25, 1.5),
        ("g_bane_reg", melee(), ctx(148), reg(148), eff("", None, None, "Bane"), false, 0.0, false, 0.75, 1.0),
        ("g_bane_nb", nobypass, ctx(148), reg(148), eff("", None, None, "Bane"), false, 0.0, false, 1.0 / 6.0, 1.0),
        ("g_shred", melee(), ctx(148), ctx(148), eff("", None, None, "Shred"), false, 0.0, false, 0.5, 1.5),
        ("g_fur_ch", melee(), ctx(148), ctx(148), eff("", None, None, "Furious"), false, 0.0, true, 0.5, 1.5),
        ("g_fur_no", melee(), ctx(148), ctx(148), eff("", None, None, "Furious"), false, 0.0, false, 0.0, 1.5),
        ("g_fur_rng", ranged(), ctx(148), ctx(148), eff("", None, None, "Furious"), true, 12.0, false, 0.0, 1.0),
        ("g_rel_12", ranged(), ctx(148), ctx(148), eff("", None, None, "Relentless"), true, 12.0, false, 1.0 / 3.0, 1.0),
        ("g_rel_9", ranged(), ctx(148), ctx(148), eff("", None, None, "Relentless"), true, 9.0, false, 0.0, 1.0),
        ("g_srg_72", melee(), Ctx { fatigued: true, ..ctx(72) }, ctx(72), eff("", None, None, "Surge"), false, 0.0, false, 0.5, 0.5),
        ("g_srg_73", melee(), Ctx { fatigued: true, ..ctx(73) }, ctx(73), eff("", None, None, "Surge"), false, 0.0, false, 0.0, 0.5),
        ("g_rnd_reg", melee(), ctx(148), reg(148), eff("", None, None, "Rending"), false, 0.0, false, 5.0 / 6.0, 1.0),
        ("g_ind_cov", ranged(), ctx(148), Ctx { in_cover: true, ..ctx(148) }, eff("", None, None, "Indirect"), true, 12.0, false, 1.0 / 3.0, 2.0 / 3.0),
        ("g_ind_no", ranged(), ctx(148), ctx(148), eff("", None, None, "Indirect"), true, 12.0, false, 0.0, 1.0),
        ("g_unpr", melee(), ctx(148), ctx(148), eff("", None, None, "Primal Boost"), false, 0.0, true, 0.0, 1.5),
        ("combo", ranged(), ctx(148), Ctx { in_cover: true, ..ctx(148) }, eff("", Some(1), Some(-1), "Indirect"), true, 12.0, false, 10.0 / 9.0, 2.0 / 3.0),
        ("shroud_in", vec![ep(ShootProfile { attacks: 6, range: 14, ..ShootProfile::default() })], ctx(148), Ctx { ranged_shrouding: true, ..ctx(148) }, eff("", Some(1), None, ""), true, 8.0, false, 0.5, 1.5),
        ("shroud_out", vec![ep(ShootProfile { attacks: 6, range: 14, ..ShootProfile::default() })], ctx(148), Ctx { ranged_shrouding: true, ..ctx(148) }, eff("", Some(1), None, ""), true, 8.1, false, 0.0, 0.0),
        ("parry", melee(), ctx(148), Ctx { parry_dice: 2, ..ctx(148) }, eff("", Some(1), None, ""), false, 0.0, false, 0.5, 4.0 / 3.0),
        ("d3_reg71", vec![ep(ShootProfile { attacks: 6, deadly: 3, ..ShootProfile::default() })], ctx(71), reg(71), eff("", Some(1), None, ""), false, 0.0, false, 1.0 / 3.0, 1.0),
        ("d3_reg72", vec![ep(ShootProfile { attacks: 6, deadly: 3, ..ShootProfile::default() })], ctx(72), reg(72), eff("", Some(1), None, ""), false, 0.0, false, 13.0 / 27.0, 13.0 / 9.0),
        ("mix_rng", mixed(), ctx(148), ctx(148), eff("", Some(1), None, ""), true, 12.0, false, 1.0 / 3.0, 1.0),
        ("mix_ml", mixed(), ctx(148), ctx(148), eff("", Some(1), None, ""), false, 0.0, false, 2.0 / 3.0, 2.0),
    ];
    for (lbl, ps, att, def, e, r, d, ch, want_d, want_s) in cases {
        let got_d = spell_ev::spell_modifier_delta(&ps, &att, &def, &e, r, d, ch);
        let got_s = spell_ev::side_ev(&ps, &att, &def, r, d, ch);
        assert!((got_d - want_d).abs() <= 1e-12, "{lbl} delta: got {got_d}, want {want_d}");
        assert!((got_s - want_s).abs() <= 1e-12, "{lbl} side: got {got_s}, want {want_s}");
    }
}

/// RED: a -1 to hit cast on an attacker with a +1 and an Unstoppable weapon was priced as if it took the +1 away. The weapon
/// ignores it, so it is worth nothing; a plain weapon loses the hits.
#[test]
fn a_to_hit_debuff_is_worth_nothing_against_an_unstoppable_weapon() {
    let epoch = crate::acts::EPOCH_199_MARK_GRANTS;
    let att = Ctx { quality: 4, models: 1, hit_mod: 1, held: true, rules_epoch: epoch, v36_rules: true, modifier_sum: true, ..Ctx::default() };
    let def = Ctx { hit_mod: 0, defense: 4, tough: 1, ..att };
    let hex = SpellEffect { scope: String::new(), hit_mod: Some(-1), def_mod: None, grants_rule: String::new() };
    for (range, ranged) in [(18, true), (0, false)] {
        for unstoppable in [true, false] {
            let gun = EvProfile { profile: ShootProfile { attacks: 6, range, unstoppable_ev: unstoppable, ..ShootProfile::default() }, ..EvProfile::default() };
            let worth = spell_ev::spell_modifier_delta(&[gun], &att, &def, &hex, ranged, 9.0, !ranged);
            assert_eq!(worth == 0.0, unstoppable, "range {range}, Unstoppable {unstoppable}: {worth}");
        }
    }
}
