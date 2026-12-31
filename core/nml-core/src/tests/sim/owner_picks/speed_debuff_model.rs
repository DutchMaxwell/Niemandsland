use super::*;
use crate::activation::ActStep;
use crate::io::plain_of;

const EPOCH: u32 = 247;

fn line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = speed_debuff_line(true);
    st.command_epoch = EPOCH;
    st.profiles = Rc::new(Profiles { list: st.profiles.list.clone(), index: st.roster.index.clone() });
    st.positions[1][0][2] = -6. * IN2M;
    statics[0].utility_buffs[0].range_in = 18.0;
    statics[0].utility_buffs[0].needs_los = true;
    st.positions[2] = [12., 22., 24.].map(|x| [x * IN2M, 0., 0.]).to_vec();
    st.wounds[2] = vec![1; 3];
    st.alive[2] = 3;
    Rc::make_mut(&mut st.radii)[2] = vec![IN2M; 3];
    statics[2].model_count = 3;
    statics[2].wounds_max = vec![1; 3];
    st.positions[3] = vec![[0., 0., 12. * IN2M]];
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    st.owner = vec![3, 4, 2, 2];
    (st, statics)
}

#[test]
fn the_owner_can_pick_the_front_model_or_its_hero_but_not_the_back() {
    let (mut st, statics) = line();
    let ActStep::NeedChoice { options, owner, .. } = declare_at(EPOCH, &st, &statics, Some("")) else {
        panic!("the host and Hero are separate choices");
    };
    assert_eq!(options, ["max:1", "b#0#1", "bh#0#1"]);
    assert_eq!(st.owner_of(st.roster.index[&owner]), 3);
    for pick in ["b#1#2", "ah#0#1", "b", "b#0#1,bh#0#1"] {
        assert!(matches!(declare_at(EPOCH, &st, &statics, Some(pick)), ActStep::Refused { .. }), "{pick}");
    }
    let ActStep::Done { state, lines, .. } = declare_at(EPOCH, &st, &statics, Some("bh#0#1")) else { panic!() };
    assert!(state.buffs[2].is_empty() && state.buffs[3].is_empty());
    assert_eq!(lines.iter().filter(|l| l.text.contains("Speed Debuff")).count(), 1);
    let units = &plain_of(&state)["units"];
    assert_eq!(units["bh"]["speed_debuff"], serde_json::json!([[0, 1]]));
    assert!(units["b"].get("speed_debuff").is_none());
    st.positions[3][0][2] = 30. * IN2M;
    assert!(matches!(declare_at(EPOCH, &st, &statics, Some("bh#0#1")), ActStep::Refused { .. }));
}

#[test]
fn repeat_applications_and_losses_keep_only_surviving_marks() {
    let (mut st, statics) = line();
    st.positions[2][1][0] = 14. * IN2M;
    st.positions[2][2][0] = 16. * IN2M;
    for pick in ["b#1#2", "b#1#2", "b#2#3"] {
        let ActStep::Done { state, .. } = declare_at(EPOCH, &st, &statics, Some(pick)) else { panic!() };
        st = state;
        st.activated[0] = false;
    }
    let marks = |s: &State| plain_of(s)["units"]["b"]["speed_debuff"].clone();
    assert_eq!(marks(&st), serde_json::json!([[1, 2], [2, 3]]));
    land_wounds_in_order(&mut st, 2, 1, vec![0]);
    assert_eq!(marks(&st), serde_json::json!([[0, 2], [1, 3]]));
    let saved = plain_of(&st).to_string();
    let mut profiles = crate::state::ProfileCache::new(st.profiles.clone());
    let mut load = |epoch| crate::io::state_from_json_with_epoch(&saved, &mut profiles, &mut None, epoch).unwrap();
    assert!(marks(&load(EPOCH - 1)).is_null());
    st = load(EPOCH);
    assert_eq!(marks(&st), serde_json::json!([[0, 2], [1, 3]]));
    land_wounds_in_order(&mut st, 2, 1, vec![0]);
    assert_eq!(marks(&st), serde_json::json!([[0, 3]]));
    land_wounds_in_order(&mut st, 2, 1, vec![0]);
    assert!(marks(&st).is_null());
}

#[test]
fn carrier_range_and_sight_must_agree_and_an_old_slot_cannot_retarget() {
    let (mut st, mut statics) = line();
    st.bearers = vec![Rc::default(); 4];
    st.bearers[0] = Rc::new(vec![(1, "Speed Debuff".to_owned())]);
    st.positions[0][1] = [-30. * IN2M, 0., 0.];
    let duplicate = statics[0].utility_buffs[0].clone();
    statics[0].utility_buffs.push(duplicate);
    let ActStep::Done { state, lines, .. } = declare_at(EPOCH, &st, &statics, Some("")) else { panic!() };
    assert_eq!(lines.iter().filter(|l| l.text.contains("Speed Debuff")).count(), 1);
    assert!(plain_of(&state)["units"]["b"].get("speed_debuff").is_none());
    st.positions[0][1] = [0., 0., 0.];
    st.positions[2][1][0] = 15. * IN2M;
    land_wounds_in_order(&mut st, 2, 1, vec![0]);
    assert!(matches!(declare_at(EPOCH, &st, &statics, Some("b#0#1")), ActStep::Refused { .. }));
    let ActStep::Done { state, .. } = declare_at(EPOCH, &st, &statics, Some("b#0#2")) else { panic!() };
    assert_eq!(plain_of(&state)["units"]["b"]["speed_debuff"], serde_json::json!([[0, 2]]));
}

#[test]
fn two_sources_hit_the_same_model_once_and_old_games_keep_the_whole_unit() {
    let (mut st, mut statics) = line();
    st.command_epoch = EPOCH - 1;
    let ActStep::Done { state, .. } = declare_at(EPOCH - 1, &st, &statics, Some("")) else { panic!() };
    assert!(!state.buffs[2].is_empty());
    assert!(plain_of(&state)["units"]["b"].get("speed_debuff").is_none());
    st.command_epoch = EPOCH;
    statics[1].utility_buffs = statics[0].utility_buffs.clone();
    st.positions[3][0][2] = 30. * IN2M;
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    for source in [0, 1] {
        tray_utility_buff(&statics, &mut st, source, seams, Cover::Recorded(None), None);
        assert_eq!(plain_of(&st)["units"]["b"]["speed_debuff"], serde_json::json!([[0, 1]]));
    }
}

#[test]
fn seeing_the_joined_hero_does_not_reveal_models_behind_the_wood() {
    let (mut st, statics) = line();
    let board = super::super::rule_sight::board(true);
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    tray_utility_buff(&statics, &mut st, 0, seams, Cover::Board(&board), None);
    let units = &plain_of(&st)["units"];
    assert_eq!(units["bh"]["speed_debuff"], serde_json::json!([[0, 1]]));
    assert!(units["b"].get("speed_debuff").is_none());
}

#[test]
fn returning_bases_shift_the_live_slot_and_do_not_inherit_the_pick() {
    let (mut st, statics) = line();
    st.model_numbers = vec![vec![], vec![], vec![8, 20, 22], vec![1]];
    let ActStep::Done { mut state, .. } = declare_at(EPOCH, &st, &statics, Some("b#0#8")) else { panic!() };
    for _ in 0..2 {
        restore_model(&mut state, 2, None, [10. * IN2M, 0., 0.], IN2M, 1);
    }
    assert_eq!(plain_of(&state)["units"]["b"]["speed_debuff"], serde_json::json!([[2, 8]]));
    assert_ne!(state.model_numbers[2][0], state.model_numbers[2][1]);
}

#[test]
fn a_hidden_base_cannot_borrow_its_joined_heros_height() {
    let (mut st, statics) = line();
    for (u, x, z, diameter) in [(0, 0., 0., 32.), (1, 7., 0., 40.), (2, 14., 0., 32.), (3, 14., 2., 60.)] {
        st.positions[u] = vec![[x * IN2M, 0., z * IN2M]];
        Rc::make_mut(&mut st.radii)[u] = vec![diameter / 2000.];
        st.wounds[u] = vec![1];
        st.alive[u] = 1;
    }
    let ActStep::Done { state, .. } = declare_at(EPOCH, &st, &statics, Some("")) else {
        panic!("only the Hero is visible above the blocker");
    };
    assert_eq!(plain_of(&state)["units"]["bh"]["speed_debuff"], serde_json::json!([[0, 1]]));
    assert!(plain_of(&state)["units"]["b"].get("speed_debuff").is_none());
}

#[test]
fn a_first_mark_without_radii_or_numbers_survives_loss_and_reload() {
    let (mut st, _) = line();
    st.positions[2].truncate(2);
    st.wounds[2].truncate(2);
    st.alive[2] = 2;
    Rc::make_mut(&mut st.radii)[2].clear();
    st.model_numbers.clear();
    st.mark_speed_debuff(2, mods::SpeedDebuff(1, 2));
    land_wounds_in_order(&mut st, 2, 1, vec![0]);
    let saved = plain_of(&st).to_string();
    let mut profiles = crate::state::ProfileCache::new(st.profiles.clone());
    let loaded = crate::io::state_from_json_with_epoch(&saved, &mut profiles, &mut None, EPOCH).unwrap();
    assert_eq!(plain_of(&loaded)["units"]["b"]["speed_debuff"], serde_json::json!([[0, 2]]));
}
