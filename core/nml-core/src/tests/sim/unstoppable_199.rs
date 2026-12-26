//! `EPOCH_199_MARK_GRANTS`: Unstoppable ignores the penalties to hit of others (GF Core Rules v3.6.1) and nothing else. A bonus from a
//! token, a mark or a spell stays; before, it cancelled out against a penalty and was lost.
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const OLD: u32 = NEW - 1;

/// The number "a" (Quality 4+, an Unstoppable weapon or not) needs to hit an Evasive "b" that carries `tokens` Precision
/// Spotter tokens, and what the log says.
fn shot(unstoppable: bool, tokens: i64, epoch: u32) -> (i64, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
    statics[0].shoot[0].unstoppable = unstoppable;
    statics[2].ctx.evasive = true;
    st.spot_markers[2] = tokens;
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied((0..8).map(|_| vec![1u8; 8]).collect());
    let out = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), Seams { rules_epoch: epoch, ..exact_seams() },
        &mut crate::rng::GodotRng::new(0), &mut tray).unwrap().1;
    (out.rolls.iter().find(|r| r.kind == "attack").expect("a shot").target, tray.all_lines().into_iter().map(|l| l.text).collect())
}

/// A strike of "Att" (Quality 4+) at "Def" (Defense 4+) with the dice of the first seed that hits: the number it needs to hit,
/// the number the save needs and the log. A seeded tray says nothing, so its dice are played again on a supplied one.
fn strike(set: impl Fn(&mut [UnitStatic], &mut State), epoch: u32) -> (i64, i64, Vec<String>) {
    let run = |tray: &mut Tray| {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
        set(&mut statics, &mut st);
        let mut out = ShootResult::default();
        strike_phase(&statics, &mut st, 0, 1, true, 7.0, Seams { rules_epoch: epoch, ..exact_seams() }, tray, &mut out, StrikeSet::All, Cover::Recorded(None));
        out.rolls
    };
    let rolls = (0..40).map(|seed| run(&mut Tray::seeded(seed))).find(|r| r.iter().any(|r| r.kind == "defense")).expect("a hit in 40 seeds");
    let target = |kind: &str| rolls.iter().find(|r| r.kind == kind).map_or(0, |r| r.target);
    let (hit, save) = (target("attack"), target("defense"));
    let mut tray = Tray::supplied(rolls.into_iter().map(|r| r.faces).collect());
    run(&mut tray);
    (hit, save, tray.all_lines().into_iter().map(|l| l.text).collect())
}

/// One live AP record of `ap` on the attacker, unit 0 (Piercing Debuff's shape).
fn ap_record(st: &mut State, ap: i64) {
    push_precision_target(st, 0, 0, "Piercing Debuff");
    (st.buffs[0][0].ap_mod, st.buffs[0][0].attackers) = (ap, false);
}

/// RED: the token's +1 and Evasive's -1 cancel out, so the Unstoppable weapon hits on 4+. It keeps the +1: 3+.
#[test]
fn an_unstoppable_weapon_keeps_a_friendly_bonus_against_a_penalty_from_199() {
    for (unstoppable, tokens, new, old) in [(true, 1, 3, 4), (true, 2, 2, 3), (true, 0, 4, 4), (false, 1, 4, 4), (false, 0, 5, 5)] {
        assert_eq!((shot(unstoppable, tokens, NEW).0, shot(unstoppable, tokens, OLD).0), (new, old), "shot, Unstoppable {unstoppable}, {tokens} tokens");
        let at = |epoch| strike(|u, s| {
            (u[0].melee[0].unstoppable, u[1].ctx.evasive) = (unstoppable, true);
            push_precision_target(s, 1, tokens, "Precision Target");
        }, epoch).0;
        assert_eq!((at(NEW), at(OLD)), (new, old), "strike, Unstoppable {unstoppable}, +{tokens}");
    }
}

/// The log names what the rule did, once, also when a bonus stays.
#[test]
fn the_ignored_penalty_is_named_beside_a_kept_bonus() {
    let (_, lines) = shot(true, 1, NEW);
    assert_eq!(lines.iter().filter(|l| *l == "Unstoppable: negative to-hit modifiers ignored").count(), 1, "{lines:?}");
}

/// The save's target (Defense 4+) and the log when "a" shoots at "b" with an AP(1) weapon and one AP record of `ap` on itself.
fn save(unstoppable: bool, ap: i64, epoch: u32) -> (i64, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
    (statics[0].shoot[0].unstoppable, statics[0].shoot[0].ap, statics[2].ctx.defense) = (unstoppable, 1, 4);
    ap_record(&mut st, ap);
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, ..exact_seams() };
    let board = crate::terrain::Terrain::default();
    let rolls = (0..40).map(|seed| resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(seed)).unwrap().1.rolls)
        .find(|r| r.iter().any(|r| r.kind == "defense")).expect("a hit in 40 seeds");
    let target = rolls.iter().find(|r| r.kind == "defense").map_or(0, |r| r.target);
    let mut tray = Tray::supplied(rolls.into_iter().map(|r| r.faces).collect());
    resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    (target, tray.all_lines().into_iter().map(|l| l.text).collect())
}

/// RED: Piercing Debuff takes AP(1) from an Unstoppable weapon. It ignores that, a bonus stays, and the log says so once.
#[test]
fn an_unstoppable_weapon_ignores_a_foreign_ap_penalty_from_199() {
    for (unstoppable, ap, new, old) in [(true, -1, 5, 4), (true, 1, 6, 6), (false, -1, 4, 4)] {
        let (target, lines) = save(unstoppable, ap, NEW);
        assert_eq!((target, save(unstoppable, ap, OLD).0), (new, old), "Unstoppable {unstoppable}, AP {ap:+}");
        assert_eq!(lines.iter().filter(|l| *l == "Unstoppable: Rifle ignores AP(-1)").count(), usize::from(unstoppable && ap < 0), "{lines:?}");
    }
}

/// The same in melee. Fortified on the target still takes AP(1) away: it changes the hits, not the weapon.
#[test]
fn an_unstoppable_strike_ignores_a_foreign_ap_penalty_but_not_fortified_from_199() {
    for (unstoppable, ap, fortified, new, old) in [(true, -1, false, 5, 4), (true, 1, false, 6, 6), (false, -1, false, 4, 4), (true, 0, true, 4, 4)] {
        let at = |epoch| strike(|u, s| {
            (u[0].melee[0].unstoppable, u[0].melee[0].ap, u[1].ctx.fortified) = (unstoppable, 1, fortified);
            ap_record(s, ap);
        }, epoch);
        let (_, save, lines) = at(NEW);
        assert_eq!((save, at(OLD).1), (new, old), "Unstoppable {unstoppable}, AP {ap:+}, Fortified {fortified}");
        assert_eq!(lines.iter().filter(|l| *l == "Unstoppable: Blade ignores AP(-1)").count(), usize::from(unstoppable && ap < 0), "{lines:?}");
    }
}
