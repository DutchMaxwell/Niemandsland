//! Split fire: the attacker's questions of BOTH targets come before the first die (GFF v3.6.1 p.8 Multiple Weapon Types, `sim::split_ask`).
use super::*;
use crate::activation::{step_activation, ActStep, Input};

/// "a" fires its Rifle at "b", its joined Hero "ah" its Pistol at "bh": two enemy units, 12" and 15" away, 24" guns.
fn two_targets() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = split_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[3] = vec![[15.0 * IN2M, 0.0, 0.0]];
    statics[0] = UnitStatic { name: "a".into(), model_count: 1, shoot: vec![gun("Rifle", 2, 24)], ..Default::default() };
    statics[1] = UnitStatic { name: "ah".into(), model_count: 1, shoot: vec![gun("Pistol", 2, 24)], ..Default::default() };
    (st, statics)
}

/// The shot with sixes on every die until the core asks or is done, and how many throws came before that.
fn ask(st: &State, statics: &[UnitStatic], epoch: u32, split: bool, choices: &[(&str, &str)]) -> (ActStep, usize) {
    ask_with(st, statics, epoch, split, choices, 6)
}

/// `ask` with `save` on every die after the first throw (1: whatever the first volley hits falls).
fn ask_with(st: &State, statics: &[UnitStatic], epoch: u32, split: bool, choices: &[(&str, &str)], save: u8) -> (ActStep, usize) {
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Default::default() };
    let aim = split.then(|| vec![split_shot("a", "Rifle", "b"), split_shot("ah", "Pistol", "bh")]);
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: aim, charge: None,
        no_step: false, no_defender_step: false, teleport: None }];
    t.extend(choices.iter().map(|&(id, option)| Input::Choice { id: id.into(), option: option.into() }));
    for throws in 0..40 {
        match step_activation(statics, st, "a", &Default::default(), seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![if throws == 0 { 6 } else { save }; faces])),
            other => return (other, throws),
        }
    }
    panic!("the shot did not finish")
}

fn asked(step: &(ActStep, usize)) -> (&str, usize) {
    match step {
        (ActStep::NeedChoice { id, .. }, throws) => (id, *throws),
        other => panic!("no question: {other:?}"),
    }
}

#[test]
fn markers_on_the_second_target_only_are_asked_before_the_first_die() {
    let (st, statics) = two_targets();
    for (kind, id) in ["spot_markers:a:bh", "spot_markers:a:bh:ap", "spot_markers:a:bh:tag", "spot_markers:a:bh:tag:ap"].into_iter().enumerate() {
        let mut st = st.clone();
        [&mut st.spot_markers, &mut st.piercing_spot_markers, &mut st.tag_markers, &mut st.piercing_tag_markers][kind][3] = 2;
        assert_eq!(asked(&ask(&st, &statics, 199, true, &[(id, "")])), (id, 0));
        let (ActStep::Done { state, .. }, _) = ask(&st, &statics, 199, true, &[(id, "0")]) else { panic!("{id}: the answer ends the shot") };
        let left = [state.spot_markers[3], state.piercing_spot_markers[3], state.tag_markers[3], state.piercing_tag_markers[3]][kind];
        assert_eq!(left, 2, "{id}: the owner keeps them");
    }
    // Below the epoch the question keeps its old place, after the first target's dice.
    let mut st = st;
    st.spot_markers[3] = 2;
    let (id, throws) = ("spot_markers:a:bh", asked(&ask(&st, &statics, 198, true, &[("spot_markers:a:bh", "")])).1);
    assert!(throws > 0, "{id}: {throws}");
}

#[test]
fn both_targets_are_asked_first_and_take_different_answers() {
    let (mut st, statics) = two_targets();
    (st.spot_markers[2], st.spot_markers[3]) = (2, 2);
    let (b, bh) = ("spot_markers:a:b", "spot_markers:a:bh");
    assert_eq!(asked(&ask(&st, &statics, 199, true, &[(b, ""), (bh, "")])), (b, 0));
    assert_eq!(asked(&ask(&st, &statics, 199, true, &[(b, "0"), (bh, "")])), (bh, 0));
    let (ActStep::Done { state, lines, .. }, _) = ask(&st, &statics, 199, true, &[(b, "0"), (bh, "1")]) else { panic!("both answered") };
    assert_eq!((state.spot_markers[2], state.spot_markers[3]), (2, 1));
    let said = |text: &str| lines.iter().filter(|l| l.text == text).count();
    assert_eq!(said("Precision Spotter: no marker removed (2 stay)"), 1);
    assert_eq!(said("Precision Spotter: 1 marker removed — +1 to hit this volley (1 remains)"), 1);
    // One target: asked where it was, before its own dice.
    assert_eq!(asked(&ask(&st, &statics, 199, false, &[(b, ""), (bh, "")])), (b, 0));
}

#[test]
fn a_rule_only_the_second_targets_shooter_carries_is_asked_before_the_first_die() {
    let (st, statics) = two_targets();
    let set = |i: usize| {
        let mut s = statics.clone();
        match i {
            0 => s[1].precision_feat_hit = 1,
            1 => s[1].piercing_feat_ap = 1,
            _ => s[1].shoot[0].versatile_attack = true,
        }
        s
    };
    for (i, (id, option)) in [("feat:precision:shoot:a", "use"), ("feat:piercing:shoot:a", "use"), ("versatile_mode:a", "ap")].into_iter().enumerate() {
        let s = set(i);
        assert_eq!(asked(&ask(&st, &s, 199, true, &[(id, "")])), (id, 0));
        let (ActStep::Done { state, lines, .. }, _) = ask(&st, &s, 199, true, &[(id, option)]) else { panic!("{id} answered") };
        assert_eq!(state.feats_used[1].len(), usize::from(i < 2), "{id}");
        assert_eq!(lines.iter().filter(|l| l.text.contains(" uses P") || l.text.contains(" picks ")).count(), 1, "{id}: {lines:?}");
    }
}

/// Army books 3.6.1: this Versatile pays against the closest enemy only. "bh" stands `gap_in` away, "b" 12".
fn closest_only(gap_in: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = two_targets();
    st.positions[3] = vec![[gap_in * IN2M, 0.0, 0.0]];
    statics[1].shoot[0].versatile_attack = true;
    statics[1].ctx.versatile_closest = true;
    (st, statics)
}

#[test]
fn a_mode_that_needs_the_closest_enemy_is_asked_before_the_first_die() {
    let id = "versatile_mode:a";
    let (st, statics) = closest_only(9.0);
    assert_eq!(asked(&ask(&st, &statics, 199, true, &[(id, "")])), (id, 0));
    let (ActStep::Done { lines, .. }, _) = ask(&st, &statics, 199, true, &[(id, "ap")]) else { panic!("answered") };
    assert_eq!(lines.iter().filter(|l| l.text.contains(" picks ")).count(), 1, "{lines:?}");
    // The second enemy is not the closest one: nothing to choose.
    let (st, statics) = closest_only(15.0);
    assert!(matches!(ask(&st, &statics, 199, true, &[(id, "")]).0, ActStep::Done { .. }));
}

#[test]
fn a_first_target_that_falls_does_not_make_the_second_one_the_closest() {
    let id = "versatile_mode:a";
    let (st, statics) = closest_only(15.0);
    let (step, throws) = ask_with(&st, &statics, 199, true, &[(id, "")], 1);
    let ActStep::Done { state, .. } = step else { panic!("after {throws} throws: {step:?}") };
    assert_eq!(state.alive[2], 0, "the first target fell");
}

#[test]
fn a_second_target_out_of_reach_asks_nothing_and_keeps_its_markers() {
    let (mut st, mut statics) = two_targets();
    st.spot_markers[3] = 2;
    statics[1].shoot[0].range = 6;
    statics[0].shoot[0].range = 12;
    statics[3].ctx = Ctx { ranged_shrouding: true, ranged_shroud_penalty_in: 12.0, ranged_shroud_floor_in: 0.0, ..Default::default() };
    let (step, _) = ask(&st, &statics, 199, true, &[("spot_markers:a:bh", "")]);
    let ActStep::Done { state, .. } = step else { panic!("{step:?}") };
    assert_eq!(state.spot_markers[3], 2);
}

/// The second target is a unit of which only its joined Hero is left: its tokens and the Hero's are one question before the first
/// die. RED: the tokens on the unit are not counted.
#[test]
fn the_tokens_of_a_unit_are_asked_for_when_its_hero_is_the_second_target() {
    let (mut st, mut statics) = two_targets();
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    st.player = st.player.iter().enumerate().map(|(u, &p)| if u == 1 { st.player[2] } else { p }).collect();
    (st.alive[2], st.wounds[2], st.positions[2]) = (0, vec![], vec![]);
    Rc::make_mut(&mut st.radii)[2] = vec![];
    st.positions[1] = vec![[12.0 * IN2M, 0.0, 6.0 * IN2M]];
    statics[0].shoot.push(gun("Pistol", 2, 24));
    let seams = Seams { rules_epoch: 199, hero_attach: true, ..Default::default() };
    let shot = |kind: usize, id: &str, answer: &str| {
        let mut st = st.clone();
        for at in [2, 3] {
            [&mut st.spot_markers, &mut st.piercing_spot_markers, &mut st.tag_markers, &mut st.piercing_tag_markers][kind][at] = 1;
        }
        let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("ah".into()), charge: None, no_step: false,
            split: Some(vec![split_shot("a", "Rifle", "ah"), split_shot("a", "Pistol", "b")]), no_defender_step: false, teleport: None },
            Input::Choice { id: id.into(), option: answer.into() }];
        for throws in 0..40 {
            match step_activation(&statics, &st, "a", &Default::default(), seams, &t, false) {
                ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
                other => return (other, throws),
            }
        }
        panic!("the shot did not finish")
    };
    for (kind, id, most) in [(0, "spot_markers:a:bh", 2), (1, "spot_markers:a:bh:ap", 2), (2, "spot_markers:a:bh:tag", 1), (3, "spot_markers:a:bh:tag:ap", 1)] {
        let (ActStep::NeedChoice { options, .. }, 0) = shot(kind, id, "") else { panic!("{id}: {:?}", shot(kind, id, "")) };
        assert_eq!(options.len(), most + 1, "{id}: {options:?}");
        let (ActStep::Done { state, .. }, _) = shot(kind, id, "1") else { panic!("{id}: the answer ends the shot") };
        let pool = [&state.spot_markers, &state.piercing_spot_markers, &state.tag_markers, &state.piercing_tag_markers][kind];
        assert_eq!(pool[2] + pool[3], 1, "{id}: one of two is gone");
    }
}
