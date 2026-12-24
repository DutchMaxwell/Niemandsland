#[test]
fn a_passenger_is_neither_near_an_objective_nor_near_a_candidate_move() {
    let (mut state, statics) = fixture();
    state.command_epoch = 199;
    state.positions[1].clear();
    let obj = objective_token(&state, 1, &statics, 0);
    let (cand, _, _) = candidate_token(&state, 1, &terrain_fixture(), &HashMap::new(), &cands_fixture()[0], 0, 0);
    assert_eq!([obj[7], cand[18], cand[19]], [999.0 / 30.0; 3]);
}
