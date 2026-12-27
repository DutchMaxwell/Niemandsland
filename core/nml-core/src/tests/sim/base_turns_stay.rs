use super::*;

/// Two models of an oval-base unit with recorded turns, plus three untouched units.
fn oval_line(turns: Vec<f64>) -> State {
    let mut st = four_unit_line();
    let n = turns.len();
    let mut p = st.profiles.list[0].clone();
    p.wounds_max = vec![1; n];
    p.model_count = n as i64;
    p.base_shape = "oval".into();
    p.base_w_mm = 60.0;
    p.base_d_mm = 35.0;
    st.profiles = Rc::new(Profiles { list: vec![p], index: HashMap::new() });
    st.positions[0] = vec![[0.0, 0.0, 0.0], [2.0 * IN2M, 0.0, 0.0]];
    st.wounds[0] = vec![1; n];
    st.radii = Rc::new(vec![vec![IN2M; n], vec![IN2M], vec![IN2M], vec![IN2M]]);
    st.base_turns = Rc::new(vec![turns, Vec::new(), Vec::new(), Vec::new()]);
    st.alive[0] = n as i64;
    st
}

#[test]
fn casualty_removes_its_turn_with_its_model() {
    let mut st = oval_line(vec![0.4, -0.9]);
    land_wounds(&mut st, 0, 1);
    assert_eq!(st.positions[0].len(), 1);
    assert_eq!(st.radii[0].len(), 1);
    assert_eq!(st.base_turns[0], vec![-0.9]);
}

#[test]
fn revived_model_lands_straight_with_a_kept_turn_list() {
    let mut st = oval_line(vec![0.4, -0.9]);
    land_wounds(&mut st, 0, 1);
    restore_model(&mut st, 0, [0.5, 0.0, 0.5], IN2M, 1);
    assert_eq!(st.base_turns[0], vec![0.0, -0.9]);
}

#[test]
fn an_empty_turn_list_stays_empty_through_casualty_and_revival() {
    let mut st = oval_line(Vec::new());
    land_wounds(&mut st, 0, 1);
    assert!(st.base_turns[0].is_empty());
    restore_model(&mut st, 0, [0.5, 0.0, 0.5], IN2M, 1);
    assert!(st.base_turns[0].is_empty());
}

#[test]
fn shape_at_turns_an_oval_only_from_epoch_240_and_only_with_turns() {
    let mut st = oval_line(vec![0.4, -0.9]);
    st.command_epoch = crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE;
    assert_eq!(st.shape_at(0, 0), geom::BaseShape::Oval { w_mm: 60.0, d_mm: 35.0, yaw: 0.4 });
    assert_eq!(st.shape_at(0, 1), geom::BaseShape::Oval { w_mm: 60.0, d_mm: 35.0, yaw: -0.9 });
    assert_eq!(st.shape_at(1, 0), st.base_shape(1), "no recorded turns: unturned");
    st.command_epoch = crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE - 1;
    assert_eq!(st.shape_at(0, 0), st.base_shape(0), "below 240 the shape is the unturned base_shape");
}

#[test]
fn withdrawal_clears_turns_and_arrival_comes_back_straight() {
    let mut st = oval_line(vec![0.4, -0.9]);
    crate::deployment::withdraw_as_destroyed(&mut st, 0, 1);
    assert!(st.base_turns[0].is_empty());
    assert!(st.radii[0].is_empty());
    let us = UnitStatic { base_radius: IN2M, ..Default::default() };
    crate::deployment::arrive_unit(&mut st, 0, (0.0, 0.0), 2, &us, &[(0.0, 0.0), (0.0, 0.0)], 240);
    assert_eq!(st.radii[0].len(), 2);
    assert!(st.base_turns[0].is_empty(), "fresh models stand straight");
}

#[test]
fn a_minted_slot_starts_with_no_models_and_no_turns() {
    let mut st = oval_line(vec![0.4, -0.9]);
    let j = crate::rollout::mint_template_slot(&[], &mut st, 0, 0, "spawn");
    assert_eq!(j, 4);
    assert_eq!(st.radii.len(), 5);
    assert_eq!(st.base_turns.len(), 5);
    assert!(st.base_turns[j].is_empty());
}
