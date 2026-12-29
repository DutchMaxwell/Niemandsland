//! Lead ruling R2 (`EPOCH_110_EDITION_361`, army books 3.6.1 "as long as they haven't activated and moved during their
//! activation this round"): only a move made during the unit's OWN activation counts. `State::act_moved_round` is stamped by
//! the unit's own executed moves (its move, its charge, its consolidation as the active unit); a Hit & Run step (lead
//! ruling R2: it does not count) and a consolidation by the winner of a fight it did not start (another unit's activation)
//! stamp `moved_round` (Entrenched / Artillery: any move) but not `act_moved_round`. RED: the consolidation keeping no own-stamp -> the defender's act_moved_round reads this round.
use super::*;

/// Consolidation after `si` charged `ti`: one side wiped (`wipe`), the survivor consolidates toward a neutral objective.
fn consolidate(wipe: usize) -> State {
    let (mut st, statics) = buff_line();
    st.alive[wipe] = 0;
    st.objectives = vec![crate::state::Objective { pos: [3.0 * IN2M, 0.0, 0.0], owner: -1 }];
    let terrain = small_board();
    let seams = Seams { consolidate: true, rules_epoch: crate::acts::EPOCH_110_EDITION_361, ..Default::default() };
    let mut next = st.clone();
    consolidate_after_melee(&mut next, &statics, Cover::Board(&terrain), seams, 0, 2, None);
    next
}

#[test]
fn the_active_units_consolidation_is_its_own_move() {
    let next = consolidate(2);
    assert_eq!((next.moved_round[0], next.act_moved_round[0]), (next.round, next.round), "the charger's consolidation: both stamps");
}

#[test]
fn a_defenders_consolidation_is_not_a_move_in_its_own_activation() {
    let next = consolidate(0);
    assert_eq!(next.moved_round[2], next.round, "any executed move still stamps moved_round (Entrenched, Artillery)");
    assert_eq!(next.act_moved_round[2], -1, "the defender won in the charger's activation: no own-activation stamp");
}

/// The Ctx read: a unit stamped moved this round only outside its activation is still "not activated and moved".
#[test]
fn the_not_moved_test_reads_the_own_activation_stamp() {
    let outside = Ctx { moved_round: 2, act_moved_round: 1, round: 2, ..Default::default() };
    assert!(outside.unmoved_this_round(), "moved only in another unit's activation: unmoved");
    let own = Ctx { moved_round: 2, act_moved_round: 2, round: 2, ..Default::default() };
    assert!(!own.unmoved_this_round(), "moved in its own activation: moved");
}

/// Lead ruling R2: the Hit & Run step is not a move "during their activation" for the 3.6.1 not-moved rules.
#[test]
fn a_hit_and_run_step_is_not_an_own_activation_move() {
    let (mut st, statics) = har_line();
    tray_hit_and_run(&statics, &mut st, 0, Seams::default(), Cover::Recorded(None), false);
    assert_eq!(st.moved_round[0], st.round, "the step still stamps moved_round");
    assert_eq!(st.act_moved_round[0], -1, "but not the own-activation stamp");
}

/// The inches unit 0's models moved past the front of its block, which stood at the origin.
fn front_lag(before: &State, after: &State) -> f64 {
    let by = |i: usize| after.positions[0][0][i] - before.positions[0][0][i] - after.regiment[0].unwrap().anchor[i];
    by(0).hypot(by(2)) / IN2M
}

/// AoF: Regiments: the straight stand-ins for a solved move (no board, the search's playouts) take the front along too.
#[test]
fn a_straight_stand_in_move_takes_the_block_front_along() {
    let epoch = crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE;
    let (mut st, statics) = har_line();
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 1, start_models: 1 });
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut kited = st.clone();
    tray_hit_and_run(&statics, &mut kited, 0, seams, Cover::Recorded(None), false);
    assert!(kited.positions[0] != st.positions[0], "fixture: the step is taken");
    assert!(front_lag(&st, &kited) < 1e-4, "Hit and Run: {}\"", front_lag(&st, &kited));
    let mut walked = advance_to(6.0);
    walked.unit = st.key(0).to_string();
    let index = st.roster.keys.iter().cloned().enumerate().map(|(i, k)| (k, i)).collect();   // the fixture names no index
    st.roster = Rc::new(crate::state::Roster { keys: st.roster.keys.clone(), index, profile: st.roster.profile.clone() });
    let next = resolve_on_board(&statics, &st, &walked, &small_board(), seams).expect("the walk resolves");
    assert!(next.positions[0] != st.positions[0], "fixture: the unit walks");
    assert!(front_lag(&st, &next) < 1e-4, "walk: {}\"", front_lag(&st, &next));
}
