use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use std::rc::Rc;

const SHOOTER: &str = "a";

fn line() -> (State, Vec<UnitStatic>, Vec<SplitShot>) {
    let (mut st, mut units, aim) = tests::split_line();
    for gun in &mut units[0].shoot {
        gun.takedown = true;
        gun.attacks = 1;
    }
    // Two Tough models to the east, three to the north. One hit leaves the slot visible.
    st.positions[3] = (0..3).map(|i| [i as f64 * 2.5 * INCHES_TO_METERS, 0.0, 10.0 * INCHES_TO_METERS]).collect();
    Rc::make_mut(&mut st.radii)[3] = vec![INCHES_TO_METERS; 3];
    (st.wounds[3], st.alive[3]) = (vec![3; 3], 3);
    (units[3].model_count, units[3].wounds_max, units[3].ctx.tough) = (3, vec![3; 3], 3);
    (st, units, aim)
}

fn settings(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, tray_exact: true, hero_attach: true, ..Seams::default() }
}

fn play(st: &State, units: &[UnitStatic], aim: &[SplitShot], picks: &[(&str, &str)], epoch: u32) -> ActStep {
    let mut t = vec![Input::Begin, Input::Intent {
        kind: HOLD, shoot: Some(aim[0].target.clone()), split: Some(aim.to_vec()), charge: None,
        no_step: false, no_defender_step: false, teleport: None,
    }];
    for (key, option) in picks {
        t.push(Input::Choice { id: format!("takedown_model:{SHOOTER}:{key}"), option: option.to_string() });
    }
    loop {
        match step_activation(units, st, SHOOTER, &Terrain::default(), settings(epoch), &t, true) {
            ActStep::NeedRoll { kind, faces, .. } => t.push(Input::Faces(vec![match kind { "attack" => 6, "defense" => 3, _ => 1 }; faces])),
            ActStep::NeedChoice { .. } if t.iter().any(|x| matches!(x, Input::Faces(_))) => panic!("late Takedown choice"),
            other => return other,
        }
    }
}

fn asked(step: ActStep, key: &str, want: &[&str]) {
    let ActStep::NeedChoice { id, owner, options, .. } = step else { panic!("no pick for {key}: {step:?}") };
    assert_eq!(id, format!("takedown_model:{SHOOTER}:{key}"));
    assert_eq!(owner, SHOOTER);
    assert_eq!(options, want);
}

fn done(step: ActStep) -> State {
    let ActStep::Done { state, .. } = step else { panic!("expected resolution: {step:?}") };
    state
}

#[test]
fn each_probe_names_its_own_living_models_before_any_dice() {
    let (st, units, mut aim) = line();
    for _ in 0..2 {
        asked(play(&st, &units, &aim, &[("b", ""), ("bh", "")], LIVE), "b", &["slot:0", "slot:1"]);
        asked(play(&st, &units, &aim, &[("b", "slot:0"), ("bh", "")], LIVE), "bh", &["slot:0", "slot:1", "slot:2"]);
        aim.reverse();
    }
}

#[test]
fn the_two_answers_follow_the_targets_when_the_groups_swap() {
    let (st, units, mut aim) = line();
    for _ in 0..2 {
        let after = done(play(&st, &units, &aim, &[("b", "slot:0"), ("bh", "slot:1")], LIVE));
        assert_eq!(after.wounds[2], [2, 3]);
        assert_eq!(after.wounds[3], [3, 2, 3]);
        aim.reverse();
    }
}

#[test]
fn one_recorded_answer_stays_global_before_199_and_is_local_from_199() {
    let (st, units, aim) = line();
    for epoch in [LIVE - 1, LIVE] {
        let after = done(play(&st, &units, &aim, &[("b", "slot:0")], epoch));
        assert_eq!(after.wounds[2], [2, 3]);
        assert_eq!(after.wounds[3], if epoch < LIVE { [2, 3, 3] } else { [3, 3, 2] });
    }
}

#[test]
fn a_missing_slot_defaults_only_at_its_target() {
    let (st, units, aim) = line();
    for picks in [vec![("bh", "slot:0")], vec![("bh", "slot:0"), ("b", "slot:2")]] {
        let after = done(play(&st, &units, &aim, &picks, LIVE));
        assert_eq!(after.wounds[2], [3, 2]);
        assert_eq!(after.wounds[3], [2, 3, 3]);
    }
}

#[test]
fn dead_slots_keep_their_indices_and_are_not_valid_picks() {
    let (mut st, units, aim) = line();
    st.alive[3] = 2;
    st.wounds[3][0] = 0;
    asked(play(&st, &units, &aim, &[("bh", "")], LIVE), "bh", &["slot:1", "slot:2"]);
    let after = done(play(&st, &units, &aim, &[("b", "slot:0"), ("bh", "slot:0")], LIVE));
    assert_eq!(after.wounds[2], [2, 3]);
    assert_eq!(after.wounds[3], [0, 3, 2]);
}

#[test]
fn a_plain_rifle_opens_no_pick_even_when_the_pistol_has_takedown() {
    let (st, mut units, aim) = line();
    units[0].shoot[0].takedown = false;
    done(play(&st, &units, &aim, &[("b", "")], LIVE));
    asked(play(&st, &units, &aim, &[("b", ""), ("bh", "")], LIVE), "bh", &["slot:0", "slot:1", "slot:2"]);
}

fn joined_line() -> (State, Vec<UnitStatic>, Vec<SplitShot>) {
    let (mut st, mut units, aim) = line();
    st.player[1] = st.player[3];
    st.positions[1] = vec![[-2.5 * INCHES_TO_METERS, 0.0, 10.0 * INCHES_TO_METERS]];
    st.wounds[1] = vec![3];
    (units[1].ctx.defense, units[1].ctx.tough, units[1].wounds_max) = (4, 3, vec![3]);
    Rc::make_mut(&mut st.attached)[3] = vec![1];
    Rc::make_mut(&mut st.attached_to)[1] = Some(3);
    (st, units, aim)
}

#[test]
fn a_joined_hero_belongs_only_to_the_group_aimed_at_its_host() {
    let (st, mut units, aim) = joined_line();
    asked(play(&st, &units, &aim, &[("bh", "")], LIVE), "bh", &["slot:0", "slot:1", "slot:2", "hero:ah"]);
    let after = done(play(&st, &units, &aim, &[("b", "slot:0"), ("bh", "hero:ah")], LIVE));
    assert_eq!(after.wounds[1], [2]);
    assert_eq!(after.wounds[2], [2, 3]);
    assert_eq!(after.wounds[3], [3, 3, 3]);
    assert!(matches!(play(&st, &units, &aim, &[("b", "hero:ah")], LIVE), ActStep::Refused { .. }));

    // The same defense die of 3 now saves the Hero. The host still needs 4.
    units[1].ctx.defense = 3;
    let saved = done(play(&st, &units, &aim, &[("b", "slot:0"), ("bh", "hero:ah")], LIVE));
    assert_eq!(saved.wounds[1], [3]);
    assert_eq!(saved.wounds[2], [2, 3]);
    assert_eq!(saved.wounds[3], [3, 3, 3]);
}

#[test]
fn a_group_named_at_the_joined_hero_can_pick_a_host_slot() {
    let (st, units, mut aim) = joined_line();
    aim[1].target = "ah".into();
    asked(play(&st, &units, &aim, &[("ah", "")], LIVE), "ah", &["slot:0:bh", "slot:1:bh", "slot:2:bh", "hero:ah"]);
    let after = done(play(&st, &units, &aim, &[("b", "slot:0"), ("ah", "slot:1:bh")], LIVE));
    assert_eq!(after.wounds[1], [3]);
    assert_eq!(after.wounds[2], [2, 3]);
    assert_eq!(after.wounds[3], [3, 2, 3]);
}

#[test]
fn a_stale_host_slot_at_a_named_hero_defaults_at_that_host() {
    let (st, units, mut aim) = joined_line();
    aim[1].target = "ah".into();
    for answers in [vec![("b", "slot:0")], vec![("b", "slot:0"), ("ah", "slot:9:bh")]] {
        let after = done(play(&st, &units, &aim, &answers, LIVE));
        assert_eq!(after.wounds[1], [3]);
        assert_eq!(after.wounds[2], [2, 3]);
        assert_eq!(after.wounds[3], [3, 3, 2]);
    }
}

#[test]
fn one_target_keeps_its_pick() {
    let (st, mut units, mut aim) = line();
    units[0].shoot.truncate(1);
    aim.truncate(1);
    asked(play(&st, &units, &aim, &[("b", "")], LIVE), "b", &["slot:0", "slot:1"]);
    let after = done(play(&st, &units, &aim, &[("b", "slot:0")], LIVE));
    assert_eq!(after.wounds[2], [2, 3]);
    assert_eq!(after.wounds[3], [3, 3, 3]);
}

#[test]
fn computer_fire_uses_each_targets_own_automatic_pick() {
    let (st, units, aim) = line();
    let action = Action { kind: HOLD, unit: SHOOTER.into(), dest: None, shoot: Some("b".into()), charge: None,
        patient: false, split: Some(aim), traced: None, teleport: None };
    let seed = 5; // Both guns wound.
    let shoot = |seams| resolve_stochastic_tray_on_board(&units, &st, &action, &Terrain::default(), seams,
        &mut GodotRng::new(seed), &mut Tray::seeded(seed)).unwrap().0;
    let after = shoot(settings(LIVE));
    assert_eq!(after.wounds[2], [3, 2]);
    assert_eq!(after.wounds[3], [3, 3, 2]);

    // Replaying the legacy single slot in Seams still uses it across the volley.
    let replay = shoot(Seams { takedown_pick: Some(0), ..settings(LIVE - 1) });
    assert_eq!(replay.wounds[2], [2, 3]);
    assert_eq!(replay.wounds[3], [2, 3, 3]);
}
