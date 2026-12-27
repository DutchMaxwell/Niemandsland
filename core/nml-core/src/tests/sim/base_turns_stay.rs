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
