use super::*;

fn passengers() -> (State, Vec<UnitStatic>) {
    let (mut state, mut units) = storm_line("Storm of War", "daemons_of_war", 199);
    state.command_epoch = 199;
    state.positions[2].clear();
    units[2].is_caster = true;
    state.casts[2] = 2;
    (state, units)
}

#[test]
fn a_passenger_is_no_anchor_even_when_it_is_the_last_enemy() {
    let (state, units) = passengers();
    assert!(state.can_activate(2, 1, true, 199));
    for from in [0, 2] {
        assert_eq!(
            (nearest_enemy_of(&state, from), nearest_enemy_reposition(&units, &state, from),
                nearest_enemy_by_gap(&state, from), crate::menu::enemy_keys(&state, from)),
            (None, None, None, vec![])
        );
    }
}

#[test]
fn the_centre_of_the_board_is_not_the_passengers_position() {
    let (state, _) = passengers();
    let gap = |from, to, epoch| modifier_distance_in(&state, from, to, Seams { rules_epoch: epoch, ..Seams::default() });
    assert!(gap(0, 2, 199).is_infinite() && gap(2, 0, 199).is_infinite());
    assert_eq!(gap(0, 2, 198), 0.0);
}

#[test]
fn the_casting_pool_follows_the_exit() {
    let (state, units) = passengers();
    assert!(!side_has_caster_tokens(&units, &state, 1));
    let seams = Seams { rules_epoch: 199, ..Seams::default() };
    let stand = |places: &[[f64; 3]]| crate::activation::stand_after_exit(&state, "b", places, seams, &crate::terrain::Terrain::default());
    let at = [[5.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 0.0], [7.0 * IN2M, 0.0, 0.0]];
    assert!(stand(&at[..2]).is_none() && stand(&[[0.0; 3]; 4]).is_none());
    let after = stand(&at).unwrap();
    assert_eq!(after.positions[2], at);
    assert!(side_has_caster_tokens(&units, &after, 1));
    assert_eq!(nearest_enemy_of(&after, 0), Some(2));
    assert_eq!(nearest_enemy_reposition(&units, &after, 0), Some(2));
    assert_eq!(nearest_enemy_by_gap(&after, 0).unwrap().0, 2);
    assert_eq!(crate::menu::enemy_keys(&after, 0), vec![2]);
}

#[test]
fn second_wave_does_not_head_for_a_shaken_passenger() {
    let (mut state, _) = passengers();
    state.player[2] = state.player[0];
    state.shaken[2] = true;
    state.positions[0] = vec![[25.0 * IN2M, 0.0, 0.0]];
    state.objectives.clear();
    assert!(crate::menu::second_wave(&state, 0).is_none());
}

#[test]
fn sight_is_checked_both_ways_from_the_exit() {
    let (mut state, _) = passengers();
    state.los[0] = Some(std::rc::Rc::new(HashMap::from([("b".to_string(), false)])));
    state.los[2] = Some(std::rc::Rc::new(HashMap::from([("a".to_string(), false)])));
    state.rebuild_sees();
    let seams = Seams { rules_epoch: 199, ..Seams::default() };
    let board = forest_bar_board();
    for (x, expected) in [(-12.0, true), (12.0, false)] {
        let at = [[x * IN2M, 0.0, 0.0]; 3];
        let outside = crate::activation::stand_after_exit(&state, "b", &at, seams, &board).unwrap();
        for (i, j) in [(0, 2), (2, 0)] {
            assert!(!state.sees_idx(i, j));
            assert_eq!(outside.sees_idx(i, j), expected);
            assert_eq!(outside.sees(i, state.key(j)), expected);
        }
    }
}
