//! GF Soul-Snatcher Cults v3.6.1 Deep Hypnosis and AoF Vampiric Undead v3.6.1 Seductive Invocation: the caster chooses
//! one enemy unit within 18" in line of sight; it must take a Morale Test. If that fails, the caster may move it up to
//! 6" in a straight line in any direction, and each unit can be moved this way only once per round. GF/AoF Core Rules
//! v3.6.1 Morale: a failed Morale Test leaves the unit Shaken. From `EPOCH_169_MORALE_TEST_SPELLS` a hit runs the Mind
//! Control test and push
//! (`sim::mind_control_on`); below it the cast lands without an effect.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_169_MORALE_TEST_SPELLS};
use crate::activation::CastInput;
use crate::dice::ShootResult;
use crate::rules::Spell;
use crate::sim::{tray_cast, CastEnd};

fn morale_spell(name: &str) -> Spell {
    Spell {
        name: name.into(),
        status: "castable".into(),
        threshold: 1,
        range_in: 18.0,
        needs_los: true,
        target_count: 1,
        effect_kind: "utility".into(),
        ..Default::default()
    }
}

/// `four_unit_line` with the key index built: caster "a" (Quality 4, one token) at 0", its enemy "b" (Quality 4) at 12".
fn line(spell: &str) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    st.casts = vec![2, 0, 0, 0];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    st.wounds = vec![vec![1], vec![1], vec![1], vec![1]];
    let r = &*st.roster;
    let index = r.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index, profile: vec![0, 1, 2, 3] });
    let unit = |name: &str| {
        let mut u = UnitStatic { name: name.into(), ..UnitStatic::default() };
        u.ctx.quality = 4;
        u
    };
    let mut caster = unit("Mystic");
    (caster.is_caster, caster.spells, caster.casts_per_round) = (true, vec![morale_spell(spell)], 2);
    (st, vec![caster, unit("Mystic Guard"), unit("Target"), unit("Target Guard")])
}

/// One tray cast of `spell` at "b": the cast die, then the target's morale die. Returns the end, the state, the tray lines.
fn cast(st: &mut State, statics: &[UnitStatic], spell: &str, faces: Vec<Vec<u8>>, epoch: u32) -> (CastEnd, Vec<String>, Vec<Landing>) {
    let c = CastInput { seq: 0, caster: "a".into(), spell: spell.into(), targets: vec!["b".into()], base: 4, threshold: 1, ..Default::default() };
    let mut tray = Tray::supplied(faces);
    let mut shot = ShootResult::default();
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let end = tray_cast(statics, st, 0, &c, &[("a".into(), 1)], Cover::Recorded(None), seams, &mut tray, &mut shot);
    (end, tray.all_lines().into_iter().map(|l| l.text).collect(), tray.all_landings())
}

fn x_in(st: &State, u: usize) -> f64 {
    st.positions[u][0][0] / IN2M
}

/// Deep Hypnosis at the new epoch: the failed test (a 1 against Quality 4+) leaves the target Shaken and pushes it the full 6"
/// away from the caster (no objective to deny), the push its own landing; below the epoch the same dice land nothing.
#[test]
fn deep_hypnosis_shakes_and_pushes_a_failed_target_at_the_morale_test_spells_epoch() {
    let (mut st, statics) = line("Deep Hypnosis");
    let (end, lines, landings) = cast(&mut st, &statics, "Deep Hypnosis", vec![vec![6], vec![1]], CURRENT_RULES_EPOCH);
    assert_eq!(end, CastEnd::Landed);
    assert!(st.shaken[2], "the failed Morale Test leaves the target Shaken: {lines:?}");
    assert!((x_in(&st, 2) - 18.0).abs() < 1e-3, "pushed 6\" away from the caster: at {}", x_in(&st, 2));
    assert!(lines.iter().any(|l| l == "Deep Hypnosis: Mystic forces a morale test on Target — FAILED"), "{lines:?}");
    assert!(lines.iter().any(|l| l == "Deep Hypnosis: Target fails the morale test — Shaken, moved 6\" in a straight line (away from the marker)"), "{lines:?}");
    assert_eq!(landings.iter().filter(|l| l.unit == 2 && !l.moved_to.is_empty()).count(), 1, "one push landing");
    assert_eq!(st.mind_control_moved_round[2], st.round, "the once-per-round stamp");

    let (mut old, statics) = line("Deep Hypnosis");
    let (end, lines, _) = cast(&mut old, &statics, "Deep Hypnosis", vec![vec![6], vec![1]], EPOCH_169_MORALE_TEST_SPELLS - 1);
    assert_eq!(end, CastEnd::Landed);
    assert!(!old.shaken[2] && (x_in(&old, 2) - 12.0).abs() < 1e-9, "below the epoch the cast lands without an effect");
    assert!(!lines.iter().any(|l| l.contains("morale")), "{lines:?}");
}

/// Seductive Invocation at the new epoch: a passed test (a 6) leaves the target where it stands, not Shaken; a failed one
/// pushes it once, and a second failed cast in the same round shakes but does not move it again ("once per round in this
/// way"). Below the epoch nothing happens.
#[test]
fn seductive_invocation_moves_a_failed_target_once_per_round_at_the_morale_test_spells_epoch() {
    let spell = "Seductive Invocation";
    let (mut st, statics) = line(spell);
    let (_, lines, _) = cast(&mut st, &statics, spell, vec![vec![6], vec![6]], CURRENT_RULES_EPOCH);
    assert!(!st.shaken[2] && (x_in(&st, 2) - 12.0).abs() < 1e-9, "a passed test: no Shaken, no push");
    assert!(lines.iter().any(|l| l == "Seductive Invocation: Mystic forces a morale test on Target — passed"), "{lines:?}");

    let (_, _, _) = cast(&mut st, &statics, spell, vec![vec![6], vec![1]], CURRENT_RULES_EPOCH);
    assert!(st.shaken[2] && (x_in(&st, 2) - 18.0).abs() < 1e-3, "a failed test: Shaken, pushed 6\"");
    st.shaken[2] = false;
    let (_, lines, _) = cast(&mut st, &statics, spell, vec![vec![6], vec![1]], CURRENT_RULES_EPOCH);
    assert!(st.shaken[2], "the second failed test still shakes");
    assert!((x_in(&st, 2) - 18.0).abs() < 1e-3, "but moves it no further this round: at {}", x_in(&st, 2));
    assert!(lines.iter().any(|l| l == "Seductive Invocation: Target was already moved by this spell this round — it stays put"), "{lines:?}");

    let (mut old, statics) = line(spell);
    cast(&mut old, &statics, spell, vec![vec![6], vec![1]], EPOCH_169_MORALE_TEST_SPELLS - 1);
    assert!(!old.shaken[2] && (x_in(&old, 2) - 12.0).abs() < 1e-9, "below the epoch the cast lands without an effect");
}

/// The expectation path: from the new epoch the pick takes the mapped spell and lands the Shaken whole on the nearest enemy
/// ("bh" at 9", the debuff convention; the push declined); below it the name stays skipped, so nothing is cast.
#[test]
fn the_expectation_cast_lands_the_shaken_only_from_the_morale_test_spells_epoch() {
    for spell in ["Deep Hypnosis", "Seductive Invocation"] {
        let run = |epoch: u32| {
            let (mut st, statics) = line(spell);
            let los = vec![true; st.units()];
            cast_phase(&statics, &mut st, 0, &los, Seams { rules_epoch: epoch, cast_fold: true, hero_attach: true, ..Seams::default() }, None);
            (st.cast_events.len(), st.shaken[3], (x_in(&st, 3) - 9.0).abs() < 1e-9)
        };
        let (events, shaken, still) = run(CURRENT_RULES_EPOCH);
        assert!(events >= 1 && shaken && still, "{spell}: cast, Shaken, not moved ({events}, {shaken}, {still})");
        assert_eq!(run(EPOCH_169_MORALE_TEST_SPELLS - 1), (0, false, true), "{spell}: below the epoch the name stays skipped");
    }
}

/// Terrifying Fury and Searing Heat (GF, GF: Firefight, AoF, AoF: Skirmish v3.6.1: one enemy unit in sight within 18" takes a
/// morale test; failed = Fatigued, and Shaken as every failed morale test). From `EPOCH_185_TRAY_FATIGUE_TEST` the table's
/// cast rolls that test on the target's tray: a 1 against Quality 4+ leaves it Shaken and Fatigued with the named lines, a 6
/// leaves it as it was. One below the gate the same dice land nothing and roll no morale die.
#[test]
fn the_fatigue_spells_roll_the_morale_test_on_the_tray_from_their_pending_epoch() {
    let e = crate::acts::EPOCH_185_TRAY_FATIGUE_TEST;
    for spell in ["Terrifying Fury", "Searing Heat"] {
        let (mut st, statics) = line(spell);
        let (end, lines, _) = cast(&mut st, &statics, spell, vec![vec![6], vec![1]], e);
        assert_eq!(end, CastEnd::Landed);
        assert!(st.shaken[2] && st.fatigued[2], "{spell}: the failed test leaves the target Shaken and Fatigued: {lines:?}");
        assert!(!st.fatigued[0] && !st.fatigued[3], "{spell}: only the target");
        assert!(lines.iter().any(|l| *l == format!("{spell}: Mystic forces a morale test on Target — FAILED")), "{lines:?}");
        assert_eq!(lines.iter().filter(|l| **l == format!("{spell}: Target is FATIGUED (melee hits only on unmodified 6s)")).count(), 1, "{lines:?}");

        let (mut st, statics) = line(spell);
        let (_, lines, _) = cast(&mut st, &statics, spell, vec![vec![6], vec![6]], e);
        assert!(!st.shaken[2] && !st.fatigued[2], "{spell}: a passed test leaves it as it was");
        assert!(lines.iter().any(|l| *l == format!("{spell}: Mystic forces a morale test on Target — passed")), "{lines:?}");

        let (mut joined, statics) = line(spell);
        (joined.attached, joined.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
        cast(&mut joined, &statics, spell, vec![vec![6], vec![1]], e);
        assert!(joined.fatigued[2] && joined.fatigued[3], "{spell}: the Hero joined to the target is fatigued with it (the cast lists only the target)");

        let (mut old, statics) = line(spell);
        let (end, lines, _) = cast(&mut old, &statics, spell, vec![vec![6], vec![1]], e - 1);
        assert_eq!(end, CastEnd::Landed);
        assert!(!old.shaken[2] && !old.fatigued[2], "{spell}: below {e} the cast lands without an effect");
        assert!(!lines.iter().any(|l| l.contains("morale")), "{lines:?}");
    }
}
