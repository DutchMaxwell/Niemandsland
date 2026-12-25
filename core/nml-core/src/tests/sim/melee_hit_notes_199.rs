//! Melee and strike-back to-hit rules (and Unstoppable mark/aura clamp in shooting and melee)
//! name themselves from `EPOCH_199_MARK_GRANTS` only, keep dice identical, and stay silent when a
//! modifier has no effect (fatigued, non-charge, lifted by Unstoppable, or already at cap).
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::unit::ShotModNote;
use crate::Weapon;

const OLD: u32 = NEW - 1;

fn build_profile(system: &str, faction: &str, quality: i64, rules: &[&str], melee_rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"Att"}"#).unwrap();
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.quality = quality;
    p.defense = 4;
    p.tough = 1;
    p.model_count = 1;
    p.wounds_max = vec![1];
    p.special_rules = rules.iter().map(|r| (*r).into()).collect();
    p.weapons = vec![Weapon {
        name: "Blade".into(),
        range: 0.0,
        attacks: 2,
        ap: 0,
        rules: melee_rules.iter().map(|r| (*r).into()).collect(),
        count: 1,
    }];
    p
}

fn live_mod(name: &str, hit_mod: i64, grant: &str, scope: &str, attackers: bool) -> crate::mods::LiveMod {
    crate::mods::LiveMod {
        hit_mod,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod: 0,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0,
        range_in: 0,
        grants_rule: Rc::from(grant),
        scope: Rc::from(scope),
        model: false,
        attackers,
        once: true,
        game: false,
        name: Rc::from(name),
    }
}

/// Run one melee strike phase on both a supplied tray (logs on) and a seeded tray (logs off, parity check).
fn run_melee(
    epoch: u32,
    charging: bool,
    fatigued: bool,
    build: impl Fn(&mut [UnitStatic], &mut State),
) -> (Vec<String>, Vec<crate::dice::Roll>, Vec<String>) {
    let make = || {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        (statics[1].ctx.defense, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (4, epoch, true);
        statics[0].melee[0].name = "Blade".into();
        st.fatigued[0] = fatigued;
        build(&mut statics, &mut st);
        (statics, st)
    };
    let (statics_s, mut st_s) = make();
    let mut shot_s = ShootResult::default();
    let mut seeded = Tray::seeded(17);
    let seams = Seams { rules_epoch: epoch, ..exact_seams() };
    let cc = ChargeClosest::uniform(charging);
    strike_phase_closest(&statics_s, &mut st_s, 0, 1, charging, 7.0, &cc, seams, &mut seeded, &mut shot_s, StrikeSet::All, Cover::Recorded(None));

    let (statics_t, mut st_t) = make();
    let mut shot_t = ShootResult::default();
    let mut tray = Tray::supplied(shot_s.rolls.iter().map(|r| r.faces.clone()).collect());
    strike_phase_closest(&statics_t, &mut st_t, 0, 1, charging, 7.0, &cc, seams, &mut tray, &mut shot_t, StrikeSet::All, Cover::Recorded(None));

    // Identical dice, targets, hits and saves whether or not notes are built.
    assert_eq!(shot_t.rolls, shot_s.rolls, "rolls changed when logging notes");
    assert_eq!(shot_t.wounds, shot_s.wounds, "wounds changed when logging notes");
    (tray.all_lines().into_iter().map(|l| l.text).collect(), shot_t.rolls, shot_t.log)
}

/// Melee and strike-back to-hit modifiers name the carried rule from epoch 199 only, stay silent below 199,
/// stay silent when fatigued, and keep dice identical.
#[test]
fn melee_to_hit_notes_name_carried_rules_from_199_only() {
    type Setup = Box<dyn Fn(&mut [UnitStatic], &mut State, u32)>;
    let cases: Vec<(&str, bool, Setup, &str, Option<&str>)> = vec![
        (
            "Good Fighter (charge)", true,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("aofs", "human_empire", 5, &["Good Fighter"], &[]), e);
            }),
            "Good Fighter +1", None,
        ),
        (
            "Good Fighter (strike-back)", false,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("aofs", "human_empire", 5, &["Good Fighter"], &[]), e);
            }),
            "Good Fighter +1", None,
        ),
        (
            "Precision Fighter (charge)", true,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("gff", "jackals", 4, &["Precision Fighter"], &[]), e);
            }),
            "Precision Fighter +1", None,
        ),
        (
            "Precision Fighter Aura stands down base", true,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("gf", "eternal_dynasty", 4, &["Precision Fighter Aura", "Precision Fighter"], &[]), e);
            }),
            "Precision Fighter Aura +1", Some("Precision Fighter +1"),
        ),
        (
            "Precision Charge (charge)", true,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("aofs", "dwarves", 3, &["Precision Charge"], &[]), e);
            }),
            "Precision Charge +1", None,
        ),
        (
            "Precision Charge Aura (charge)", true,
            Box::new(|s, _, e| {
                let mut reg = crate::rules::Registries::new(&repo_root());
                s[0] = UnitStatic::build_for(&mut reg, &build_profile("aof", "dwarves", 3, &["Precision Charge Aura", "Precision Charge"], &[]), e);
            }),
            "Precision Charge Aura +1", Some("Precision Charge +1"),
        ),
        (
            "live hit_mod Precision Fighter Buff (strike-back)", false,
            Box::new(|_, st, _| {
                st.buffs[0].push(live_mod("Precision Fighter Buff", 1, "", "melee", false));
            }),
            "Precision Fighter Buff +1", None,
        ),
        (
            "live hit_mod Precision Debuff (charge)", true,
            Box::new(|_, st, _| {
                st.buffs[0].push(live_mod("Precision Debuff", -1, "", "", false));
            }),
            "Precision Debuff -1", None,
        ),
        (
            "live vs_hit_mod Precision Fighting Mark (charge)", true,
            Box::new(|_, st, _| {
                st.buffs[1].push(live_mod("Precision Fighting Mark", 1, "", "melee", true));
            }),
            "Precision Fighting Mark +1", None,
        ),
        (
            "live vs_hit_mod Vengeance (strike-back)", false,
            Box::new(|_, st, _| {
                st.vengeance_markers[1] = 2;
            }),
            "Vengeance +2", None,
        ),
        (
            "Instinctive (charge closest)", true,
            Box::new(|s, _, _| {
                s[0].ctx.instinctive_hit_bonus = 1;
                s[0].ctx.instinctive_name = "Instinctive";
            }),
            "Instinctive +1 (closest target)", None,
        ),
        (
            "Infiltrating Precision Strike (charge on arrival round)", true,
            Box::new(|s, st, _| {
                s[0].infiltrating_precision_strike = true;
                st.ambush_arrived_round[0] = st.round;
            }),
            "Infiltrating Precision Strike +1", None,
        ),
    ];

    for (label, charging, setup, want, forbid) in &cases {
        let (lines_new, _, _) = run_melee(NEW, *charging, false, |s, st| setup(s, st, NEW));
        let to_hit: Vec<&String> = lines_new.iter().filter(|l| l.starts_with("To-hit vs Def:")).collect();
        assert!(to_hit.iter().any(|l| l.contains(want)), "{label} @199 missing {want:?} in {lines_new:?}");
        if let Some(bad) = forbid {
            assert!(to_hit.iter().all(|l| !l.contains(bad)), "{label} @199 must not contain {bad:?} in {lines_new:?}");
        }
        // Silent in tray below 199.
        let (lines_old, _, _) = run_melee(OLD, *charging, false, |s, st| setup(s, st, OLD));
        assert!(lines_old.iter().all(|l| !l.contains(want)), "{label} @198 must stay silent, got {lines_old:?}");
        // Fatigued striker hits on 6 only -> never named.
        let (lines_fat, _, _) = run_melee(NEW, *charging, true, |s, st| setup(s, st, NEW));
        assert!(lines_fat.iter().all(|l| !l.contains(want)), "{label} fatigued must stay silent, got {lines_fat:?}");
    }

    // Precision Charge stays silent on a strike-back.
    let (sb_lines, _, _) = run_melee(NEW, false, false, |s, _| {
        let mut reg = crate::rules::Registries::new(&repo_root());
        s[0] = UnitStatic::build_for(&mut reg, &build_profile("aofs", "dwarves", 3, &["Precision Charge"], &[]), NEW);
    });
    assert!(sb_lines.iter().all(|l| !l.contains("Precision Charge")), "Precision Charge on strike-back must stay silent: {sb_lines:?}");
}

/// Reliable in melee/strike-back and Thrust grants on charge name themselves from 199 only,
/// and stay silent when they have no effect.
#[test]
fn melee_reliable_and_thrust_grant_name_themselves_from_199_only() {
    // Reliable (charge + strike-back on Q4+, silent on Q2+, silent when fatigued, silent at 198).
    for (charging, q, fatigued, epoch, expect) in [
        (true, 4, false, NEW, true),
        (false, 4, false, NEW, true),
        (true, 2, false, NEW, false),
        (true, 4, true, NEW, false),
        (true, 4, false, OLD, false),
    ] {
        let (lines, _, _) = run_melee(epoch, charging, fatigued, |s, _| {
            s[0].ctx.quality = q;
            s[0].melee[0].reliable = true;
        });
        let has = lines.iter().any(|l| l == "Reliable: Att strikes at Quality 2+");
        assert_eq!(has, expect, "Reliable charging={charging} Q{q}+ fatigued={fatigued} epoch={epoch}: {lines:?}");
    }

    // Thrust in Melee Buff grant (charge without own Thrust -> named; with own Thrust -> silent; strike-back -> silent;
    // fatigued charge -> AP(+1) only; epoch 198 -> silent).
    for (charging, own_thrust, fatigued, epoch, want) in [
        (true, false, false, NEW, Some("Thrust in Melee Buff: Att gets +1 to hit and AP(+1) with Blade on the charge")),
        (true, false, true, NEW, Some("Thrust in Melee Buff: Att gets AP(+1) with Blade on the charge")),
        (true, true, false, NEW, None),
        (false, false, false, NEW, None),
        (true, false, false, OLD, None),
    ] {
        let (lines, _, _) = run_melee(epoch, charging, fatigued, |s, st| {
            s[0].melee[0].thrust = own_thrust;
            st.buffs[0].push(live_mod("Thrust in Melee Buff", 0, "Thrust", "melee", false));
        });
        match want {
            Some(w) => assert!(lines.iter().any(|l| l == w), "missing {w:?} in {lines:?}"),
            None => assert!(lines.iter().all(|l| !l.starts_with("Thrust in Melee Buff:")), "unexpected grant line in {lines:?}"),
        }
    }
}

/// Unstoppable Mark and Unstoppable when Shooting Aura name their to-hit clamp in shooting
/// and melee from 199 only, and penalties lifted by Unstoppable are not listed as -1 in `To-hit vs`.
#[test]
fn unstoppable_mark_and_aura_name_clamp_and_suppress_lifted_penalties_from_199() {
    // Melee: Unstoppable Mark lifts Evasive -1 and Precision Debuff -1 while keeping Precision Fighter +1.
    let (m_new, _, _) = run_melee(NEW, true, false, |s, st| {
        let mut reg = crate::rules::Registries::new(&repo_root());
        s[0] = UnitStatic::build_for(&mut reg, &build_profile("gff", "jackals", 4, &["Precision Fighter"], &[]), NEW);
        s[1].ctx.evasive = true;
        st.buffs[0].push(live_mod("Unstoppable Mark", 0, "Unstoppable", "", false));
        st.buffs[0].push(live_mod("Precision Debuff", -1, "", "", false));
    });
    assert!(m_new.iter().any(|l| l == "Unstoppable Mark: negative to-hit modifiers ignored (once)"), "{m_new:?}");
    let m_hit = m_new.iter().find(|l| l.starts_with("To-hit vs Def:")).expect("kept +1 note");
    assert!(m_hit.contains("Precision Fighter +1"), "{m_hit}");
    assert!(!m_hit.contains("Evasive -1") && !m_hit.contains("Precision Debuff -1"), "lifted penalties must not be listed: {m_hit}");

    // Melee: no penalty to lift -> Unstoppable Mark stays silent.
    let (m_none, _, _) = run_melee(NEW, true, false, |_, st| {
        st.buffs[0].push(live_mod("Unstoppable Mark", 0, "Unstoppable", "", false));
    });
    assert!(m_none.iter().all(|l| !l.starts_with("Unstoppable Mark:")), "nothing to lift: {m_none:?}");

    // Melee @198: no new tray line.
    let (m_old, _, _) = run_melee(OLD, true, false, |s, st| {
        s[1].ctx.evasive = true;
        st.buffs[0].push(live_mod("Unstoppable Mark", 0, "Unstoppable", "", false));
    });
    assert!(m_old.iter().all(|l| !l.starts_with("Unstoppable Mark:")), "@198 must stay silent: {m_old:?}");

    // Shooting: Unstoppable Mark and Unstoppable when Shooting Aura name their clamp and drop lifted Stealth -1,
    // and Unstoppable when Shooting Aura names its Regeneration bypass from 199 only.
    let shoot = |epoch: u32, scope: &str, name: &str, stealth: bool, regen: i64| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        statics[0].shoot[0].hit_bonus = 1;
        statics[0].ctx.shot_mod_notes[0] = ShotModNote { name: "Good Shot", bonus: 1, over_in: 0.0, kind: 0 };
        statics[2].ctx.stealth = stealth;
        statics[2].ctx.regeneration = regen > 0;
        statics[2].ctx.regen_named = regen > 0;
        statics[2].ctx.regen_target = regen;
        st.positions[2] = vec![[18.0 * IN2M, 0.0, 0.0], [18.02 * IN2M, 0.0, 0.0], [18.04 * IN2M, 0.0, 0.0]];
        st.buffs[0].push(live_mod(name, 0, "Unstoppable", scope, false));
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![1]]);
        resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(),
            Seams { rules_epoch: epoch, ..exact_seams() }, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };

    for (scope, name, want) in [
        ("", "Unstoppable Mark", "Unstoppable Mark: negative to-hit modifiers ignored (once)"),
        ("shooting", "Unstoppable when Shooting Aura", "Unstoppable when Shooting Aura: negative to-hit modifiers ignored"),
    ] {
        let l_new = shoot(NEW, scope, name, true, 0);
        assert!(l_new.iter().any(|l| l == want), "missing {want:?} in {l_new:?}");
        let s_hit = l_new.iter().find(|l| l.starts_with("To-hit vs")).expect("kept Good Shot note");
        assert!(s_hit.contains("Good Shot +1") && !s_hit.contains("Stealth -1"), "lifted Stealth must not be listed: {s_hit}");
        let l_none = shoot(NEW, scope, name, false, 0);
        assert!(l_none.iter().all(|l| l != want), "nothing to lift: {l_none:?}");
        let l_old = shoot(OLD, scope, name, true, 0);
        assert!(l_old.iter().all(|l| l != want), "@198 must stay silent: {l_old:?}");
    }

    let aura_regen_new = shoot(NEW, "shooting", "Unstoppable when Shooting Aura", false, 5);
    assert!(aura_regen_new.iter().any(|l| l == "Unstoppable when Shooting Aura: Regeneration ignored"), "{aura_regen_new:?}");
    let aura_regen_old = shoot(OLD, "shooting", "Unstoppable when Shooting Aura", false, 5);
    assert!(aura_regen_old.iter().all(|l| !l.contains("Unstoppable when Shooting Aura: Regeneration ignored")), "{aura_regen_old:?}");

    // Spell loans name the actual lending spell (e.g. Wolf Sight on target in shooting, Drain Spirit on attacker in melee),
    // both on the to-hit clamp and on the Regeneration bypass from 199.
    let shoot_target_loan = |epoch: u32, loan_name: &str, scope: &str, stealth: bool, regen: i64| {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        statics[2].ctx.stealth = stealth;
        statics[2].ctx.regeneration = regen > 0;
        statics[2].ctx.regen_named = regen > 0;
        statics[2].ctx.regen_target = regen;
        st.positions[2] = vec![[18.0 * IN2M, 0.0, 0.0], [18.02 * IN2M, 0.0, 0.0], [18.04 * IN2M, 0.0, 0.0]];
        st.buffs[2].push(live_mod(loan_name, 0, "Unstoppable", scope, true));
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![1]]);
        resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(),
            Seams { rules_epoch: epoch, ..exact_seams() }, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let sight_new = shoot_target_loan(NEW, "Wolf Sight", "shooting", true, 5);
    assert!(sight_new.iter().any(|l| l == "Wolf Sight: negative to-hit modifiers ignored (once)"), "{sight_new:?}");
    assert!(sight_new.iter().any(|l| l == "Wolf Sight: a — Regeneration is ignored (once)"), "{sight_new:?}");
    let sight_old = shoot_target_loan(OLD, "Wolf Sight", "shooting", true, 5);
    assert!(sight_old.iter().all(|l| !l.starts_with("Wolf Sight:")), "{sight_old:?}");

    let (drain_new, _, _) = run_melee(NEW, true, false, |s, st| {
        s[1].ctx.evasive = true;
        (s[1].ctx.regeneration, s[1].ctx.regen_named, s[1].ctx.regen_target) = (true, true, 5);
        st.buffs[0].push(live_mod("Drain Spirit", 0, "Unstoppable", "melee", false));
    });
    assert!(drain_new.iter().any(|l| l == "Drain Spirit: negative to-hit modifiers ignored (once)"), "{drain_new:?}");
    assert!(drain_new.iter().any(|l| l == "Drain Spirit: Att — Regeneration is ignored (once)"), "{drain_new:?}");
    let (drain_old, _, _) = run_melee(OLD, true, false, |s, st| {
        s[1].ctx.evasive = true;
        (s[1].ctx.regeneration, s[1].ctx.regen_named, s[1].ctx.regen_target) = (true, true, 5);
        st.buffs[0].push(live_mod("Drain Spirit", 0, "Unstoppable", "melee", false));
    });
    assert!(drain_old.iter().all(|l| !l.starts_with("Drain Spirit:")), "{drain_old:?}");
}

/// Two melee weapons where only one carries Unstoppable: in both orders, the penalty the non-Unstoppable
/// weapon takes is named in `To-hit vs` and the Unstoppable weapon's cleared penalty is named separately.
#[test]
fn melee_second_weapon_names_penalty_when_first_weapon_is_unstoppable() {
    for unstop_first in [true, false] {
        let (lines, _, _) = run_melee(NEW, true, false, |s, _| {
            s[1].ctx.evasive = true;
            let mut w1 = s[0].melee[0].clone();
            let mut w2 = s[0].melee[0].clone();
            w1.name = "Axe".into();
            w2.name = "Sword".into();
            w1.unstoppable = unstop_first;
            w2.unstoppable = !unstop_first;
            s[0].melee = vec![w1, w2];
        });
        assert!(lines.iter().any(|l| l == "To-hit vs Def: Evasive -1 → hits on 5+"), "unstop_first={unstop_first}: {lines:?}");
        assert!(lines.iter().any(|l| l == "Unstoppable: negative to-hit modifiers ignored"), "unstop_first={unstop_first}: {lines:?}");
    }
}
