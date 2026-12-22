//! `EPOCH_199_MARK_GRANTS`, two token rules of the army books v3.6.1. The +1 to hit of Precision Frenzy (each token) and
//! Precision Growth (every two tokens) names no kind of attack, so it counts on strikes too. An attack removes as many
//! Piercing Spotter tokens from its target as its owner wants, each for AP(+1).
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const OLD: u32 = NEW - 1;

fn at(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, ..exact_seams() }
}

/// What "Att" (Quality 4+) says when it strikes "Def" with `markers` tokens of `rule`.
fn strike(rule: &str, per: [i64; 2], markers: i64, charging: bool, epoch: u32) -> Vec<String> {
    strike_with(|_| {}, rule, per, markers, charging, epoch)
}

fn strike_with(tune: fn(&mut [UnitStatic]), rule: &str, per: [i64; 2], markers: i64, charging: bool, epoch: u32) -> Vec<String> {
    let (mut statics, mut st) = two_unit_melee(3, 5, 1);
    tune(&mut statics);
    (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
    statics[0].growth = vec![GrowthRule { name: rule.into(), hit_per_marker: per[0], hit_per_two: per[1], max_markers: 4, ..Default::default() }];
    st.growth_markers[0] = markers;
    let (mut tray, mut shot) = (Tray::supplied((0..24).map(|_| vec![1u8; 24]).collect()), ShootResult::default());
    strike_phase(&statics, &mut st, 0, 1, charging, 7.0, at(epoch), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// RED: the tokens count for shots only. They count on a charge and on a strike-back, and the line names the rule.
#[test]
fn hit_tokens_count_on_strikes_from_199() {
    for charging in [true, false] {
        for (rule, per, markers, want) in [("Precision Frenzy", [1, 0], 1, "+1 → hits on 3+"), ("Precision Frenzy", [1, 0], 2, "+2 → hits on 2+"), ("Precision Growth", [0, 1], 2, "+1 → hits on 3+")] {
            let lines = strike(rule, per, markers, charging, NEW);
            assert!(lines.contains(&format!("To-hit vs Def: {rule} {want}")), "{lines:?}");
            assert!(strike(rule, per, markers, charging, OLD).iter().all(|l| !l.contains(rule)), "below 199: shots only");
        }
        assert!(strike("Precision Growth", [0, 1], 1, charging, NEW).iter().all(|l| !l.contains("To-hit")), "one token of two is no bonus");
    }
}

/// Unstoppable drops the target's penalty and keeps the striker's own bonus: Evasive's -1 goes, the token's +1 stays.
#[test]
fn an_unstoppable_strike_keeps_its_hit_token_from_199() {
    let lines = strike_with(|s| { s[0].melee[0].unstoppable = true; s[1].ctx.evasive = true; }, "Precision Frenzy", [1, 0], 1, true, NEW);
    assert!(lines.contains(&"To-hit vs Def: Evasive -1, Precision Frenzy +1 → hits on 3+".to_string()), "{lines:?}");
}

/// "tagger" spots "b" in round 1 and again in round 2, then shoots at it: the save's target (Defense 4+) and the log.
fn spotted_twice(epoch: u32) -> (i64, Vec<String>) {
    let (mut st, statics) = tag_line_with_roll("Piercing Spotter", 1, 30.0, 4);
    let hold = |shoot: Option<&str>| Action { kind: HOLD, unit: "a".into(), dest: None, shoot: shoot.map(Into::into), charge: None, patient: false, split: None, traced: None, teleport: None };
    let run = |st: &State, action: &Action| {
        let mut tray = Tray::seeded(1); // the first face is a 4: the spot
        resolve_stochastic_tray_on_board(&statics, st, action, &crate::terrain::Terrain::default(), at(epoch), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
    };
    st = run(&st, &hold(None)).0;
    st.round += 1;
    let shot = run(&st, &hold(Some("b"))).1;
    (shot.rolls.iter().find(|r| r.kind == "defense").expect("a hit to save").target, shot.log)
}

/// RED: one of the two tokens is removed, for AP(+1). Both are, for AP(+2), and the line names the rule and the number.
#[test]
fn an_attack_removes_every_piercing_spotter_token_from_199() {
    let (target, log) = spotted_twice(NEW);
    assert_eq!(target, 6, "Defense 4+ against AP(2): {log:?}");
    assert!(log.contains(&"Piercing Spotter: 2 markers removed — AP(+2) this volley".to_string()), "{log:?}");
    assert_eq!(spotted_twice(OLD).0, 5, "below 199: one token a volley");
}

/// Tokens of both rules on one target (a mixed army): one Piercing Tag token and every Piercing Spotter token go into one
/// volley, each with its own line; the second Tag token stays.
#[test]
fn a_tag_token_and_the_spotter_tokens_are_spent_side_by_side() {
    let (mut st, statics) = buff_line();
    (st.piercing_tag_markers[2], st.piercing_spot_markers[2]) = (2, 2);
    let ActStep::Done { state, lines, .. } = shoot(&statics, &st, None) else { panic!("no choice") };
    assert_eq!((state.piercing_tag_markers[2], state.piercing_spot_markers[2]), (1, 0));
    for want in ["Piercing Tag: one token spent — +1 AP on this volley (1 left)", "Piercing Spotter: 2 markers removed — AP(+2) this volley"] {
        assert!(lines.iter().any(|l| l.text == want), "{want}: {lines:?}");
    }
}

fn shoot(statics: &[UnitStatic], st: &State, answer: Option<&str>) -> ActStep {
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: "spot_markers:a:b:ap".into(), option: o.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, at(NEW), &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 40 steps")
}

/// The attacker's owner names the number, 0 up to all of them; 0 keeps the tokens and says so; no answer removes them all.
#[test]
fn the_attacker_picks_how_many_piercing_spotter_tokens_to_remove() {
    let (mut st, statics) = buff_line();
    st.piercing_spot_markers[2] = 2;
    let ActStep::NeedChoice { id, options, owner, .. } = shoot(&statics, &st, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("spot_markers:a:b:ap", vec!["0".to_string(), "1".into(), "2".into()], "a"));
    for (answer, left, said) in [("0", 2, "no marker removed (2 stay)"), ("1", 1, "1 marker removed — AP(+1) this volley (1 remains)")] {
        let ActStep::Done { state, lines, .. } = shoot(&statics, &st, Some(answer)) else { panic!("{answer} tokens") };
        assert_eq!(state.piercing_spot_markers[2], left);
        assert!(lines.iter().any(|l| l.text == format!("Piercing Spotter: {said}")), "{lines:?}");
    }
    assert!(matches!(shoot(&statics, &st, Some("3")), ActStep::Refused { .. }), "3 is not an option");
    st.piercing_spot_markers[2] = 1;
    let ActStep::Done { lines, .. } = shoot(&statics, &st, Some("0")) else { panic!("0 tokens") };
    assert!(lines.iter().any(|l| l.text == "Piercing Spotter: no marker removed (1 stays)"), "{lines:?}");
}
