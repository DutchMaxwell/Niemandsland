use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::spell::{self, CAST_BASE_TARGET, TOKEN_VALUE_EPS};
use crate::{spell_ev, unit::Ctx};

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
