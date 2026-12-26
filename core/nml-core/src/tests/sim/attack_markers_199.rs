//! `EPOCH_199_MARK_GRANTS`, two token rules of the army books v3.6.1. The +1 to hit of Precision Frenzy (each token) and
//! Precision Growth (every two tokens) names no kind of attack, so it counts on strikes too. An attack removes as many
//! Piercing Spotter tokens from its target as its owner wants, each for AP(+1). The tokens of all four marker rules, and the
//! standing Piercing Target, help an attack of any kind: a volley, a charge, a strike-back and a Counter strike.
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
    assert!(lines.contains(&"To-hit vs Def: Precision Frenzy +1 → hits on 3+".to_string()), "{lines:?}");
    assert!(lines.contains(&"Unstoppable: negative to-hit modifiers ignored".to_string()), "{lines:?}");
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
    shoot_at(statics, st, "spot_markers:a:b:ap", answer, NEW)
}

fn shoot_at(statics: &[UnitStatic], st: &State, id: &str, answer: Option<&str>, epoch: u32) -> ActStep {
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: id.into(), option: o.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, at(epoch), &t, false) {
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

/// RED: an owner who keeps every Precision Spotter token on the target gets no line.
#[test]
fn keeping_the_precision_spotter_tokens_is_named_from_199() {
    let (mut st, statics) = buff_line();
    st.spot_markers[2] = 2;
    for (epoch, said) in [(NEW, 1), (OLD, 0)] {
        let ActStep::Done { state, lines, .. } = shoot_at(&statics, &st, "spot_markers:a:b", Some("0"), epoch) else { panic!("0 tokens") };
        assert_eq!(state.spot_markers[2], 2);
        assert_eq!(lines.iter().filter(|l| l.text == "Precision Spotter: no marker removed (2 stay)").count(), said, "{epoch}: {lines:?}");
    }
}

/// From 199 a Tag token goes only if the attacker says so (0 or 1, the Spotter's question); no answer spends it, and below
/// 199 it goes whatever is said.
#[test]
fn a_tag_token_goes_only_if_its_owner_says_so_from_199() {
    let (mut st, statics) = buff_line();
    (st.piercing_tag_markers[2], st.tag_markers[2]) = (2, 2);
    let pools = |s: &State| (s.piercing_tag_markers[2], s.tag_markers[2]);
    let ActStep::NeedChoice { id, options, owner, .. } = shoot_at(&statics, &st, "spot_markers:a:b:tag", Some(""), NEW) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("spot_markers:a:b:tag", vec!["0".to_string(), "1".into()], "a"));
    for (id, rule, kept) in [("spot_markers:a:b:tag:ap", "Piercing Tag", (2, 1)), ("spot_markers:a:b:tag", "Precision Tag", (1, 2))] {
        let after = |answer: &str, epoch: u32| match shoot_at(&statics, &st, id, Some(answer), epoch) {
            ActStep::Done { state, lines, .. } => (pools(&state), lines),
            _ => panic!("{id}: {answer} at {epoch} did not finish"),
        };
        let (left, lines) = after("0", NEW);
        assert_eq!(left, kept, "{id}");
        assert!(lines.iter().any(|l| l.text == format!("{rule}: no marker removed (2 stay)")), "{lines:?}");
        assert_eq!(after("1", NEW).0, (1, 1), "{id}");
        assert_eq!(after("", OLD).0, (1, 1), "below 199 the token goes, nobody is asked");
        assert!(matches!(shoot_at(&statics, &st, id, Some("0"), OLD), ActStep::Refused { .. }), "no such question below 199");
        assert!(matches!(shoot_at(&statics, &st, id, Some("2"), NEW), ActStep::Refused { .. }), "one token at most");
    }
    let ActStep::Done { state, .. } = shoot(&statics, &st, None) else { panic!("no choice") };
    assert_eq!(pools(&state), (1, 1), "nobody asked: the computer keeps spending");
}

/// "Att" strikes "Def" once, or strikes back at it (`charging` false), with the dice of the first seed that hits: the state
/// after it, what was said and the save's target. A seeded tray says nothing, so its dice are played again on a supplied one.
fn melee(set: fn(&mut State), charging: bool, epoch: u32) -> (State, Vec<String>, i64) {
    let run = |tray: &mut Tray| {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
        set(&mut st);
        let mut shot = ShootResult::default();
        strike_phase(&statics, &mut st, 0, 1, charging, 7.0, at(epoch), tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        (st, shot.rolls)
    };
    let rolls = (0..40).map(|seed| run(&mut Tray::seeded(seed)).1).find(|r| r.iter().any(|r| r.kind == "defense")).expect("a hit in 40 seeds");
    let save = rolls.iter().find(|r| r.kind == "defense").map_or(0, |r| r.target);
    let mut tray = Tray::supplied(rolls.into_iter().map(|r| r.faces).collect());
    let st = run(&mut tray).0;
    (st, tray.all_lines().into_iter().map(|l| l.text).collect(), save)
}

/// RED: the tokens help volleys only. Each kind helps a charge and a strike-back, is removed as its own text says, and
/// names itself.
#[test]
fn every_marker_kind_counts_in_melee_from_199() {
    type Kind = (fn(&mut State), fn(&State) -> i64, i64, &'static str, &'static str, i64); // tokens, pool, left, line, to-hit line, save
    let kinds: [Kind; 5] = [
        (|s| s.spot_markers[1] = 2, |s| s.spot_markers[1], 0, "Precision Spotter: 2 markers removed — +2 to hit this attack", "To-hit vs Def: Spotted +2 → hits on 2+", 4),
        (|s| s.tag_markers[1] = 2, |s| s.tag_markers[1], 1, "Precision Tag: one token spent — +1 to hit this attack (1 left)", "To-hit vs Def: Tagged +1 → hits on 3+", 4),
        (|s| s.piercing_spot_markers[1] = 2, |s| s.piercing_spot_markers[1], 0, "Piercing Spotter: 2 markers removed — AP(+2) this attack", "", 6),
        (|s| s.piercing_tag_markers[1] = 2, |s| s.piercing_tag_markers[1], 1, "Piercing Tag: one token spent — +1 AP on this attack (1 left)", "", 5),
        (|s| { s.piercing_tag_markers[1] = 1; s.piercing_tag_persistent[1] = true; }, |s| s.piercing_tag_markers[1], 1, "Piercing Target: +1 (Target) stands while Def lives", "", 5),
    ];
    for charging in [true, false] {
        for (set, pool, left, spend, to_hit, save) in kinds {
            let (st, lines, target) = melee(set, charging, NEW);
            assert_eq!((pool(&st), target), (left, save), "{spend}: {lines:?}");
            assert!(lines.iter().filter(|l| *l == spend).count() == 1, "{spend}: {lines:?}");
            assert!(to_hit.is_empty() || lines.iter().any(|l| l == to_hit), "{to_hit}: {lines:?}");
            let (mut before, (st, lines, target)) = (two_unit_melee(3, 5, 1).1, melee(set, charging, OLD));
            set(&mut before);
            assert_eq!((pool(&st), target), (pool(&before), 4), "below 199: volleys only, {lines:?}");
        }
    }
}

/// A Fatigued unit hits on an unmodified 6 only: the tokens for its hits stay on the target and the log says why; the
/// tokens for AP still help it.
#[test]
fn a_fatigued_unit_keeps_the_tokens_that_would_help_it_to_hit() {
    let (st, lines, save) = melee(|s| { s.fatigued[0] = true; (s.spot_markers[1], s.tag_markers[1], s.piercing_spot_markers[1]) = (1, 1, 1); }, false, NEW);
    assert_eq!((st.spot_markers[1], st.tag_markers[1], st.piercing_spot_markers[1], save), (1, 1, 0, 5), "{lines:?}");
    assert!(lines.contains(&"Precision tokens stay: Att is Fatigued and hits on an unmodified 6 only".to_string()), "{lines:?}");
}

/// Counter weapons strike first and the rest strike back later, but it is ONE attack: one Tag token for both halves, and
/// both hit better. The charger strikes in between.
#[test]
fn a_counter_strike_and_the_strike_back_share_one_spend() {
    let (mut statics, mut st) = two_unit_melee(5, 5, 3);
    for s in &mut statics { (s.ctx.rules_epoch, s.ctx.v36_rules) = (NEW, true); }
    let spear = ShootProfile { name: "Spear".into(), attacks: 1, count: 1, counter: true, ..Default::default() };
    statics[1].melee.insert(0, spear);
    st.tag_markers[0] = 2;
    let (mut tray, mut shot) = (Tray::supplied((0..40).map(|_| vec![1u8; 40]).collect()), ShootResult::default());
    tray_charge(&statics, &mut st, 0, 1, at(NEW), &mut tray, &mut shot, 7.0, Cover::Recorded(None));
    let lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    assert_eq!(st.tag_markers[0], 1, "{lines:?}");
    assert_eq!(lines.iter().filter(|l| l.starts_with("Precision Tag:")).count(), 1, "{lines:?}");
    assert_eq!(lines.iter().filter(|l| *l == "To-hit vs Att: Tagged +1 → hits on 3+").count(), 2, "Spear and Blade: {lines:?}");
}

/// `buff_line` with "ah" detached as a second friendly bearer: "a" and "ah" each carry the same marker rule at 18"
/// (one marker per placement), both standing in reach of the enemy "b" (Defense 4, Tough 1, three models). "a" also
/// carries a ranged and a melee weapon.
fn two_bearers_line(precision_target: bool) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions = vec![
        vec![[5.0 * IN2M, 0.0, 0.0], [5.02 * IN2M, 0.0, 0.0]],
        vec![[6.2 * IN2M, 0.0, 2.0 * IN2M]],
        vec![[6.2 * IN2M, 0.0, 0.0], [6.22 * IN2M, 0.0, 0.0], [6.24 * IN2M, 0.0, 0.0]],
        vec![],
    ];
    st.radii = Rc::new(vec![vec![IN2M; 2], vec![IN2M], vec![IN2M; 3], vec![]]);
    st.wounds = vec![vec![1; 2], vec![1], vec![1; 3], vec![]];
    st.alive = vec![2, 1, 3, 0];
    statics[0].shoot = vec![gun("Rifle", 12, 24)];
    statics[0].melee = vec![gun("CCW", 12, 0)];
    if precision_target {
        let buff = || UtilityBuff {
            bonus: "per_placed_marker".into(),
            markers: 1,
            uses_per_game: 1,
            range_in: 18.0,
            target: "enemy".into(),
            ..ub("Precision Target")
        };
        statics[0].utility_buffs = vec![buff()];
        statics[1].utility_buffs = vec![buff()];
    } else {
        let tag = || PiercingTagEntry { name: "Piercing Target".into(), markers: 1, range_in: 18.0, needs_los: true, place_roll: 0 };
        statics[0].piercing_tags = vec![tag()];
        statics[1].piercing_tags = vec![tag()];
    }
    (st, statics)
}

fn hold_action(unit: &str) -> Action {
    Action { kind: HOLD, unit: unit.into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None }
}

fn run_hold(st: &State, statics: &[UnitStatic], unit: &str, epoch: u32) -> State {
    let terrain = crate::terrain::Terrain::default();
    let mut tray = Tray::seeded(27);
    resolve_stochastic_tray_on_board(statics, st, &hold_action(unit), &terrain, at(epoch), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap().0
}

fn volley_at_b(st: &State, statics: &[UnitStatic], epoch: u32) -> (State, ShootResult) {
    let terrain = crate::terrain::Terrain::default();
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::seeded(27);
    resolve_stochastic_tray_on_board(statics, st, &action, &terrain, at(epoch), &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

fn melee_save_at_b(st: &State, statics: &[UnitStatic], epoch: u32) -> (i64, Vec<String>) {
    for seed in 0..40 {
        let mut tray = Tray::seeded(seed);
        let mut next = st.clone();
        let mut shot = ShootResult::default();
        strike_phase(statics, &mut next, 0, 2, true, 7.0, at(epoch), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        if let Some(def) = shot.rolls.iter().find(|r| r.kind == "defense") {
            return (def.target, shot.log);
        }
    }
    panic!("no defense roll in 40 seeds");
}

/// RED: the standing Piercing Target pool returned only one token at 199, so two bearers marking the same enemy gave AP(+1).
/// From 199 it returns the whole pool: a volley and a melee attack both get AP(+2). Below 199 (198) one token still gives
/// AP(+1), and one bearer alone stays +1.
#[test]
fn piercing_target_from_two_bearers_stacks_from_199() {
    let (st, statics) = two_bearers_line(false);
    let marked = run_hold(&run_hold(&st, &statics, "a", NEW), &statics, "ah", NEW);
    assert_eq!((marked.piercing_tag_markers[2], marked.piercing_tag_persistent[2]), (2, true), "two bearers each place one standing token");

    let (_, old) = volley_at_b(&marked, &statics, OLD);
    let old_save = old.rolls.iter().find(|r| r.kind == "defense").expect("a hit to save on the 198 volley").target;
    assert_eq!(old_save, 5, "198: one standing token, AP(+1)");
    assert!(old.log.iter().any(|l| l == "Piercing Target: +1 (Target) stands while b lives"), "{:?}", old.log);

    let (_, new) = volley_at_b(&marked, &statics, NEW);
    let new_save = new.rolls.iter().find(|r| r.kind == "defense").expect("a hit to save on the 199 volley").target;
    assert_eq!(new_save, 6, "199: the standing pool is +2 AP");
    assert!(new.log.iter().any(|l| l == "Piercing Target: +2 AP from 2 markers stands while b lives"), "{:?}", new.log);

    let (melee_save, melee_log) = melee_save_at_b(&marked, &statics, NEW);
    assert_eq!(melee_save, 6, "199 melee: the same standing pool is +2 AP: {melee_log:?}");
    assert!(melee_log.iter().any(|l| l == "Piercing Target: +2 AP from 2 markers stands while b lives"), "{melee_log:?}");

    let (one, statics) = two_bearers_line(false);
    let one = run_hold(&one, &statics, "a", NEW);
    assert_eq!(one.piercing_tag_markers[2], 1, "one bearer places one token");
    let (_, one_volley) = volley_at_b(&one, &statics, NEW);
    let one_save = one_volley.rolls.iter().find(|r| r.kind == "defense").expect("a hit to save on the one-bearer volley").target;
    assert_eq!(one_save, 5, "one bearer stays +1");
}

/// Control: Precision Target's persistent records already add up when two bearers mark the same enemy (+2 to hit).
#[test]
fn precision_target_from_two_bearers_adds_to_plus_two() {
    let (st, statics) = two_bearers_line(true);
    let marked = run_hold(&run_hold(&st, &statics, "a", NEW), &statics, "ah", NEW);
    assert_eq!(marked.buffs[2].iter().map(|b| b.hit_mod).sum::<i64>(), 2, "two persistent +1 records, one per bearer");
    let (next, volley) = volley_at_b(&marked, &statics, NEW);
    assert_eq!(volley.rolls[0].target, 2, "Quality 4 with +2 to hit");
    assert_eq!(next.buffs[2].iter().map(|b| b.hit_mod).sum::<i64>(), 2, "Target records are never spent");
}
