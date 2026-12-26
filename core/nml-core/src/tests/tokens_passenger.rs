#[test]
fn a_passenger_is_neither_near_an_objective_nor_near_a_candidate_move() {
    let (mut state, statics) = fixture();
    state.command_epoch = 199;
    state.positions[1].clear();
    let obj = objective_token(&state, 1, &statics, 0);
    let (cand, _, _) = candidate_token(&state, 1, &terrain_fixture(), &HashMap::new(), &cands_fixture()[0], 0, 0);
    assert_eq!([obj[7], cand[18], cand[19]], [999.0 / 30.0; 3]);
}

#[test]
fn the_passenger_has_no_board_row_or_policy_target() {
    let (mut state, statics) = fixture();
    state.positions[1].clear();
    let mut enc = RowEncoder::new(&repo_root());
    let terrain = terrain_fixture();
    let cands = cands_fixture();
    for stamp in [198, 199] {
        state.command_epoch = stamp;
        let board = enc.board_rows(&state, &statics);
        let tokens = build(&state, 1, &statics, &terrain, &mut enc, &cands, 0, false, false, stamp).unwrap();
        let attack = crate::policy::menu_tuples_at(&state, &terrain, 0, &cands, stamp)[2];
        let (live, target, foes) = if stamp == 198 { (2, 1, 1) } else { (1, -1, 0) };
        assert_eq!(crate::board_row_indices(&state), (0..live as i64).collect::<Vec<_>>());
        assert_eq!(board.len(), live + state.objectives.len() + 1);
        assert_eq!(tokens.units_mask[..2], [1, foes as u8]);
        assert_eq!(tokens.target[2], target as i16);
        assert_eq!((attack.victim_row, attack.seen_of), (target, foes));
    }
}

#[test]
fn a_passenger_as_actor_has_no_policy_row_and_the_next_unit_is_row_zero() {
    let (mut state, statics) = fixture();
    state.command_epoch = 199;
    state.positions[0].clear();
    let mut enc = RowEncoder::new(&repo_root());
    let terrain = terrain_fixture();
    let hold = [Candidate::new(state.key(0), HOLD)];
    let token = build(&state, 1, &statics, &terrain, &mut enc, &hold, 0, false, false, 199).unwrap();
    let actor = crate::policy::menu_tuples_at(&state, &terrain, 0, &hold, 199)[0];
    let other = [Candidate::new(state.key(1), HOLD)];
    let next = crate::policy::menu_tuples_at(&state, &terrain, 1, &other, 199)[0];
    assert_eq!(
        (actor.unit_row, actor.seen_of, token.actor[0], next.unit_row, crate::board_row_indices(&state)),
        (-1, 0, -1, 0, vec![1])
    );
}
