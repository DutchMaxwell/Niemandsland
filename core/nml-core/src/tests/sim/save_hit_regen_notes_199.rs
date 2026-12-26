//! Non-volley defense lines, spell Surge/Blast, Storm Surge, Bloodthirsty follow-up hits,
//! and weapon/spell Bane & Rending Regeneration bypass name themselves from `EPOCH_199_MARK_GRANTS` only,
//! keep dice/hits/saves identical, and stay silent below 199 or when a rule has no effect.
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::rules::Spell;
use crate::unit::{StormFacet, StormSpec};

const OLD: u32 = NEW - 1;

/// Non-volley/non-strike save paths (Impact, Breath, Storm, Retaliate, Crossing Strike) name Armor/Defense,
/// Shielded, Defensive Growth, Guarded, and defense tokens from 199 only, and stay silent below 199.
#[test]
fn non_volley_save_paths_name_defense_modifiers_from_199_only() {
    let make_def = |epoch: u32, armor_by_defense: bool| Ctx {
        defense: 4,
        armor_line: 4,
        armor_by_defense,
        shielded: true,
        guarded: true,
        guarded_name: "Guarded",
        guarded_charge_over_in: 6.0,
        round: 1,
        growth_def_mod: 1,
        growth_def_parts: "Defensive Growth +1",
        defense_mod: -1,
        defense_mod_parts: "Defense Buff\t+1",
        rules_epoch: epoch,
        v36_rules: true,
        modifier_sum: true,
        ..Default::default()
    };

    for (label, run_fn, want_guarded) in [
        (
            "Impact",
            (|d: &Ctx, t: &mut Tray| {
                crate::dice::impact_saves_with_tray(2, 0, d, "Def", Some((8.0, true)), t);
            }) as fn(&Ctx, &mut Tray),
            true,
        ),
        (
            "Breath",
            (|d: &Ctx, t: &mut Tray| {
                crate::dice::resolve_breath_attack_with_tray(2, 0, d, "Def", t);
            }) as fn(&Ctx, &mut Tray),
            false,
        ),
        (
            "Storm",
            (|d: &Ctx, t: &mut Tray| {
                crate::dice::resolve_storm_hits_with_tray(2, 0, false, false, d, "Def", t);
            }) as fn(&Ctx, &mut Tray),
            false,
        ),
        (
            "Retaliate",
            (|d: &Ctx, t: &mut Tray| {
                let mut rolls = Vec::new();
                crate::dice::retaliate_saves_with_tray(2, d, "Def", t, &mut rolls);
            }) as fn(&Ctx, &mut Tray),
            false,
        ),
    ] {
        for (by_def, want_armor) in [
            (false, "Def has Armor(4): counts as Defense 4+"),
            (true, "Def has Defense(4): counts as Defense 4+"),
        ] {
            let mut t_new = Tray::supplied(vec![vec![1, 1]]);
            run_fn(&make_def(NEW, by_def), &mut t_new);
            let l_new: Vec<String> = t_new.all_lines().into_iter().map(|l| l.text).collect();
            assert_eq!(l_new.iter().filter(|l| l.as_str() == want_armor).count(), 1, "{label} @199 {want_armor}: {l_new:?}");
            assert!(l_new.iter().any(|l| l.starts_with("Def is Shielded:")), "{label} @199 missing Shielded: {l_new:?}");
            assert!(l_new.iter().any(|l| l.starts_with("Def is Defensive Growth:")), "{label} @199 missing Growth: {l_new:?}");
            assert!(l_new.iter().any(|l| l.starts_with("Def is Defense Buff:")), "{label} @199 missing Defense Buff: {l_new:?}");
            if want_guarded {
                assert!(l_new.iter().any(|l| l.starts_with("Def (Guarded):")), "{label} @199 missing Guarded: {l_new:?}");
            }
        }

        let mut t_old = Tray::supplied(vec![vec![1, 1]]);
        run_fn(&make_def(OLD, false), &mut t_old);
        let l_old: Vec<String> = t_old.all_lines().into_iter().map(|l| l.text).collect();
        assert!(
            l_old.iter().all(|l| !l.contains("Armor(4)") && !l.contains("Shielded") && !l.contains("Defensive Growth") && !l.contains("Defense Buff")),
            "{label} @198 must stay silent: {l_old:?}",
        );

        // Enhanced Sturdy replacement fires only where Guarded can count (Impact), not on Breath/Storm/Retaliate.
        let mut sturdy_def = make_def(NEW, false);
        sturdy_def.shielded_alias = crate::unit::ShieldedAlias::SturdyBoost;
        sturdy_def.guarded_name = "Sturdy";
        sturdy_def.sturdy_boost_gates_guarded = true;
        let mut t_sturdy = Tray::supplied(vec![vec![1, 1]]);
        run_fn(&sturdy_def, &mut t_sturdy);
        let has_replaces = t_sturdy.all_lines().iter().any(|l| l.text.contains("replaces Sturdy"));
        assert_eq!(has_replaces, want_guarded, "{label} Sturdy replacement: {:?}", t_sturdy.all_lines());
    }

    // Crossing Strike (tray_strafing) names Armor and Shielded from 199 only.
    let run_crossing = |epoch: u32| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        (statics[2].ctx.defense, statics[2].ctx.armor_line, statics[2].ctx.shielded) = (4, 4, true);
        (statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (epoch, true);
        let mut bomb = statics[0].shoot[0].clone();
        bomb.name = "Bombs".into();
        bomb.strafing = true;
        statics[0].strafe_shoot = vec![bomb];
        let before = st.clone();
        st.positions[0] = vec![[20.0 * IN2M, 0.0, 0.0], [20.02 * IN2M, 0.0, 0.0]];
        let mut tray = Tray::supplied(vec![vec![6], vec![1]]);
        let mut shot = ShootResult::default();
        tray_strafing(&statics, &before, &mut st, 0, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, Cover::Recorded(None));
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let c_new = run_crossing(NEW);
    assert!(c_new.iter().any(|l| l == "b has Armor(4): counts as Defense 4+"), "{c_new:?}");
    assert!(c_new.iter().any(|l| l.starts_with("b is Shielded:")), "{c_new:?}");
    let c_old = run_crossing(OLD);
    assert!(c_old.iter().all(|l| !l.contains("Armor(4)") && !l.contains("Shielded")), "{c_old:?}");
}

/// Spell Surge, Spell Blast(X) without spread, StormFacet::Surge, and Bloodthirsty follow-up Surge/extra attacks
/// name themselves from 199 only, stay silent below 199, and keep model-target Blast silent.
#[test]
fn spell_storm_and_bloodthirsty_hits_name_themselves_from_199_only() {
    let run_spell = |epoch: u32, target_kind: &str, rules: &[&str], hits: i64, faces: Vec<Vec<u8>>| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
        (statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (epoch, true);
        let spell = Spell {
            name: "Hex".into(),
            status: "ok".into(),
            threshold: 4,
            range_in: 18.0,
            target_count: 1,
            effect_kind: "damage".into(),
            effect_hits: hits,
            weapon_rules: rules.iter().map(|r| (*r).into()).collect(),
            beneficiary: String::new(),
            target_kind: target_kind.into(),
            ..Default::default()
        };
        let mut tray = Tray::supplied(faces);
        let mut shot = ShootResult::default();
        tray_spell_damage(&statics, &mut st, 0, 0, 0, 2, 0, &spell, None, Cover::Recorded(None), Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot);
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };

    let s_surge_new = run_spell(NEW, "enemy", &["Surge"], 2, vec![vec![6, 2], vec![6, 6, 6]]);
    assert!(s_surge_new.iter().any(|l| l == "Surge: +1 hit (unmodified 6s)"), "{s_surge_new:?}");
    let s_surge_old = run_spell(OLD, "enemy", &["Surge"], 2, vec![vec![6, 2], vec![6, 6, 6]]);
    assert!(s_surge_old.iter().all(|l| !l.starts_with("Surge:")), "{s_surge_old:?}");

    let s_blast_new = run_spell(NEW, "enemy", &["Blast(3)"], 1, vec![vec![6, 6, 6]]);
    assert!(s_blast_new.iter().any(|l| l == "Blast(3): 1 hit ×3 → 3 hits"), "{s_blast_new:?}");
    let s_blast_old = run_spell(OLD, "enemy", &["Blast(3)"], 1, vec![vec![6, 6, 6]]);
    assert!(s_blast_old.iter().all(|l| !l.starts_with("Blast(3):")), "{s_blast_old:?}");
    let s_blast_model = run_spell(NEW, "model", &["Blast(3)"], 2, vec![vec![6, 6]]);
    assert!(s_blast_model.iter().all(|l| !l.starts_with("Blast(3):")), "model target has no Blast fan-out: {s_blast_model:?}");

    let run_storm = |epoch: u32| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
        (statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (epoch, true);
        statics[0].storm.push(StormSpec { name: "Storm of Fire".into(), dice: 1, trigger: 2, range_in: 18.0, hits: 2, facet: StormFacet::Surge });
        let mut tray = Tray::supplied(vec![vec![6], vec![6, 2], vec![6, 6, 6]]);
        let mut shot = ShootResult::default();
        tray_storm_attack(&statics, &mut st, 0, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, Cover::Recorded(None));
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let st_new = run_storm(NEW);
    assert!(st_new.iter().any(|l| l == "Surge: +1 hit (unmodified 6s)"), "{st_new:?}");
    let st_old = run_storm(OLD);
    assert!(st_old.iter().all(|l| !l.starts_with("Surge:")), "{st_old:?}");

    let run_bt = |epoch: u32| {
        let (mut statics, mut st) = two_unit_melee(1, 5, 1);
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        (statics[1].ctx.defense, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (4, epoch, true);
        let p = &mut statics[0].melee[0];
        p.attacks = 1;
        p.bloodthirsty_rule = "Bloodthirsty Fighter".into();
        p.surge = true;
        p.surge_attack = true;
        p.surge_attack_low = 6;
        p.surge_attack_rule = "Bloodborn".into();
        let mut tray = Tray::supplied(vec![vec![4], vec![1], vec![6], vec![4], vec![6, 6, 6]]);
        let mut shot = ShootResult::default();
        let cc = ChargeClosest::uniform(true);
        strike_phase_closest(&statics, &mut st, 0, 1, true, 7.0, &cc, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let bt_new = run_bt(NEW);
    assert!(bt_new.iter().any(|l| l == "Surge: +1 hit (unmodified 6s)"), "{bt_new:?}");
    assert!(bt_new.iter().any(|l| l == "Bloodborn: 1 extra attack from unmodified 6s — 1 hit"), "{bt_new:?}");
    let bt_old = run_bt(OLD);
    assert!(bt_old.iter().all(|l| !l.starts_with("Surge:") && !l.starts_with("Bloodborn:")), "{bt_old:?}");
}

/// Weapon and spell Bane/Rending name their Regeneration bypass from 199 only (even with 0 sixes rolled),
/// across two-weapon orders and with roll/wound parity against seeded resolution.
#[test]
fn bane_and_rending_name_regeneration_bypass_from_199_only() {
    let run_two_weapon_shoot = |epoch: u32, rule: &str, is_bane: bool, bypass_first: bool| {
        let make = || {
            let (st, mut statics) = buff_line();
            (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
            (statics[2].ctx.defense, statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (4, epoch, true);
            (statics[2].ctx.regeneration, statics[2].ctx.regen_named, statics[2].ctx.regen_target) = (true, true, 5);
            let mut w1 = statics[0].shoot[0].clone();
            let mut w2 = statics[0].shoot[0].clone();
            w1.name = "First".into();
            w2.name = "Second".into();
            let target_w = if bypass_first { &mut w1 } else { &mut w2 };
            target_w.rules = vec![rule.into()];
            target_w.bane = is_bane;
            target_w.bypass_regen = is_bane;
            target_w.rending = !is_bane;
            statics[0].shoot = vec![w1, w2];
            (statics, st)
        };
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let seams = Seams { rules_epoch: epoch, ..exact_seams() };
        let board = crate::terrain::Terrain::default();
        // Each weapon rolls [attack=4 (hit, zero sixes), save=1 (fail)], then plain weapon's 1 wound rolls Regeneration [1].
        let (statics_t, st_t) = make();
        let mut tray = Tray::supplied(vec![vec![4], vec![1], vec![4], vec![1], vec![1], vec![6]]);
        let (next_t, _) = resolve_stochastic_tray_on_board(&statics_t, &st_t, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        // Parity check against seeded resolution.
        let (statics_s, st_s) = make();
        let (next_s, shot_s) = resolve_stochastic_tray_on_board(&statics_s, &st_s, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(19)).unwrap();
        let (statics_p, st_p) = make();
        let mut tray_p = Tray::supplied(shot_s.rolls.iter().map(|r| r.faces.clone()).collect());
        let (next_p, shot_p) = resolve_stochastic_tray_on_board(&statics_p, &st_p, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_p).unwrap();
        assert_eq!((shot_p.rolls, next_p.alive[2]), (shot_s.rolls, next_s.alive[2]), "parity");
        assert_eq!(next_t.alive[2], 1, "both weapons should wound (1 bypassed, 1 failed regen)");
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };

    for (rule, is_bane) in [("Bane", true), ("Rending", false)] {
        let want = format!("{rule}: Regeneration ignored");
        for bypass_first in [true, false] {
            let l_new = run_two_weapon_shoot(NEW, rule, is_bane, bypass_first);
            assert_eq!(l_new.iter().filter(|l| *l == &want).count(), 1, "{rule} bypass_first={bypass_first} @199: {l_new:?}");
            let l_old = run_two_weapon_shoot(OLD, rule, is_bane, bypass_first);
            assert!(l_old.iter().all(|l| l != &want), "{rule} @198 must stay silent: {l_old:?}");
        }
    }

    // Spell Regeneration bypass names the token that set `Facets::ignores_regen` (Bane, Puncture, Disintegrate,
    // Obliterate) from 199 only on caster_side; non-bypass tokens (Rending, Unstoppable) never hijack or print.
    let def_regen = |epoch: u32| Ctx { side: 1, defense: 4, regeneration: true, regen_named: true, regen_target: 5, rules_epoch: epoch, v36_rules: true, ..Default::default() };
    for rule in ["Bane", "Puncture", "Disintegrate", "Obliterate"] {
        let want = format!("{rule}: Regeneration ignored");
        let rules = vec![rule.into()];
        let facets = crate::spell::spell_facets(&rules, NEW);
        assert!(facets.ignores_regen && facets.ignores_regen_rule == rule, "{rule}: {facets:?}");
        let mut t_new = Tray::supplied(vec![vec![1]]);
        crate::dice::resolve_spell_hits_with_tray(1, 0, 0, 0, 0, facets.ignores_regen, (facets.bane, 6), false, &rules, "Hex", 0, &def_regen(NEW), "Def", &mut t_new);
        assert!(t_new.all_lines().iter().any(|l| l.text == want && l.side == 0), "spell {rule} @199 caster side 0: {:?}", t_new.all_lines());
        let mut t_old = Tray::supplied(vec![vec![1]]);
        crate::dice::resolve_spell_hits_with_tray(1, 0, 0, 0, 0, facets.ignores_regen, (facets.bane, 6), false, &rules, "Hex", 0, &def_regen(OLD), "Def", &mut t_old);
        assert!(t_old.all_lines().iter().all(|l| l.text != want), "spell {rule} @198: {:?}", t_old.all_lines());
    }
    let mixed = vec!["Rending".into(), "Bane".into()];
    let mut t_mix = Tray::supplied(vec![vec![1]]);
    crate::dice::resolve_spell_hits_with_tray(1, 0, 0, 0, 0, true, (true, 6), false, &mixed, "Hex", 0, &def_regen(NEW), "Def", &mut t_mix);
    assert!(t_mix.all_lines().iter().any(|l| l.text == "Bane: Regeneration ignored"), "{:?}", t_mix.all_lines());
    assert!(t_mix.all_lines().iter().all(|l| !l.text.contains("Rending:")), "{:?}", t_mix.all_lines());
    for non_spell in ["Rending", "Unstoppable"] {
        let mut t_no = Tray::supplied(vec![vec![1]]);
        crate::dice::resolve_spell_hits_with_tray(1, 0, 0, 0, 0, true, (false, 6), false, &[non_spell.into()], "Hex", 0, &def_regen(NEW), "Def", &mut t_no);
        assert!(t_no.all_lines().iter().all(|l| !l.text.contains("Regeneration ignored")), "{non_spell}: {:?}", t_no.all_lines());
    }
}

/// Storm prints defense lines once per attack and target (not per success), spilled Blast prints base defense lines
/// once per neighbour (not per weapon), and widened extra-attack rules (`surge_attack_low 5`) say `5s and 6s` from 199.
#[test]
fn storm_once_per_target_blast_spill_base_defense_and_widened_extra_attacks_199() {
    // (3) Storm: 2 successes hitting the same target print Armor/Shielded once, not twice.
    let (mut st, mut statics) = buff_line();
    (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (NEW, true);
    (statics[2].ctx.defense, statics[2].ctx.armor_line, statics[2].ctx.shielded) = (4, 4, true);
    (statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (NEW, true);
    statics[0].storm.push(StormSpec { name: "Storm".into(), dice: 2, trigger: 2, range_in: 18.0, hits: 1, facet: StormFacet::Ap1 });
    let mut tray = Tray::supplied(vec![vec![6, 6], vec![6], vec![6]]);
    let mut shot = ShootResult::default();
    tray_storm_attack(&statics, &mut st, 0, Seams { rules_epoch: NEW, ..exact_seams() }, &mut tray, &mut shot, Cover::Recorded(None));
    let storm_lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    assert_eq!(storm_lines.iter().filter(|l| l.as_str() == "b has Armor(4): counts as Defense 4+").count(), 1, "{storm_lines:?}");
    assert_eq!(storm_lines.iter().filter(|l| l.starts_with("b is Shielded:")).count(), 1, "{storm_lines:?}");

    // (4) Spilled Blast: two weapons spilling onto one neighbour print its base defense lines once from 199, silent at 198.
    let run_spill = |epoch: u32| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
        (statics[2].ctx.defense, statics[2].ctx.armor_line, statics[2].ctx.shielded) = (4, 4, true);
        (statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (epoch, true);
        let mut w1 = statics[0].shoot[0].clone();
        w1.name = "Cannon A".into();
        let mut w2 = w1.clone();
        w2.name = "Cannon B".into();
        statics[0].shoot = vec![w1, w2];
        let parts = vec![(0usize, Scratch { keep: vec![0, 1], attacks: vec![1, 1], ..Default::default() }, Ctx { side: 0, rules_epoch: epoch, v36_rules: true, ..Default::default() })];
        let spill = vec![
            crate::dice::BlastSpill { shooter: 0, profile: 0, hits: vec![1] },
            crate::dice::BlastSpill { shooter: 0, profile: 1, hits: vec![1] },
        ];
        let mut t = Tray::supplied(vec![vec![6], vec![6]]);
        let mut s = ShootResult::default();
        land_blast_spill(&statics, &mut st, 0, &parts, &spill, &[2], (12.0, 12.0), false, 0, Seams { rules_epoch: epoch, ..exact_seams() }, &mut t, &mut s);
        t.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let sp_new = run_spill(NEW);
    assert_eq!(sp_new.iter().filter(|l| l.as_str() == "b has Armor(4): counts as Defense 4+").count(), 1, "{sp_new:?}");
    assert_eq!(sp_new.iter().filter(|l| l.starts_with("b is Shielded:")).count(), 1, "{sp_new:?}");
    let sp_old = run_spill(OLD);
    assert!(sp_old.iter().all(|l| !l.contains("Armor(4)") && !l.contains("Shielded")), "{sp_old:?}");

    // (6) Extra attacks with `surge_attack_low 5` say "5s and 6s" from 199 when 5s count, and "6s" at 198 or Q6+.
    let run_extra = |epoch: u32, quality: i64, low: i64| {
        let (st, mut statics) = buff_line();
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (quality, epoch, true);
        (statics[2].ctx.defense, statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (4, epoch, true);
        statics[0].shoot[0].surge_attack = true;
        statics[0].shoot[0].surge_attack_low = low;
        statics[0].shoot[0].surge_attack_rule = "Primal".into();
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let mut t = Tray::supplied(vec![vec![5], vec![6], vec![6, 6]]);
        resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), Seams { rules_epoch: epoch, ..exact_seams() }, &mut crate::rng::GodotRng::new(0), &mut t).unwrap();
        t.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let ex_new = run_extra(NEW, 4, 5);
    assert!(ex_new.iter().any(|l| l == "Primal: 1 extra attack from unmodified 5s and 6s — 1 hit"), "{ex_new:?}");
    let ex_old = run_extra(OLD, 4, 5);
    assert!(ex_old.iter().any(|l| l == "Primal: 1 extra attack from unmodified 6s — 1 hit"), "{ex_old:?}");
    let ex_q6 = run_extra(NEW, 6, 5);
    assert!(ex_q6.iter().all(|l| !l.contains("5s and 6s")), "at Q6+ a 5 does not trigger: {ex_q6:?}");
}
