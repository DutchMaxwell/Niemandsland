//! How far the computer goes for a near goal: from epoch 280 the search gives its first move the way to the goal, as the table does, and no
//! inch more; only a marker keeps the whole Advance or Rush. All places in inches from the start of the unit.
use super::fall_back::{both, line, same, table, Ends, FAR};
use super::*;
use crate::acts::PENDING_EPOCH_NEAR_GOAL_BAND as NEW;
use crate::terrain::Terrain;

/// One model with a 24" rifle in the middle, the enemy 20" to its left, and a marker at `marker`.
fn go(board: &Terrain, kind: i64, goal: [f64; 2], marker: Option<[f64; 2]>, epoch: u32) -> Ends {
    let (mut st, mut statics) = line(&[24], [0.0, 0.0], [-20.0, 0.0], FAR, false);
    st.command_epoch = epoch;
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    st.objectives = marker.map(|m| crate::state::Objective { pos: [m[0] * IN2M, 0.0, m[1] * IN2M], owner: -1 }).into_iter().collect();
    both(&st, &statics, board, kind, [goal[0] * IN2M, 0.0, goal[1] * IN2M], epoch)
}

/// Dangerous ground round a goal nearer than the whole move: with the inches left over the search stepped on across it, the table stops before it.
#[test]
fn a_near_goal_gets_the_way_to_it_and_no_inch_more() {
    let mines = |x: f64| super::a_flight_ends_clear_199::pieces(crate::terrain::DANGEROUS, vec![[x, 0.0, 1.5, 3.0]], vec![]);
    for (what, kind, goal) in [("an Advance", ADVANCE, 3.75), ("a Rush", RUSH, 8.0)] {
        let board = mines(goal);
        let (old, new) = (go(&board, kind, [goal, 0.0], None, NEW - 1), go(&board, kind, [goal, 0.0], None, NEW));
        assert!(old.apart > 0.5 && same(old.table, new.table), "{what}: the search stood elsewhere before: {old:.2?}, now {new:.2?}");
        assert!(new.apart < 0.01 && new.search[0] <= goal, "{what}: {new:.2?}");
        // the same goal with a marker on it keeps the whole move, on both sides and at both epochs
        let on = [NEW - 1, NEW].map(|e| go(&board, kind, [goal, 0.0], Some([goal, 0.0]), e));
        assert!(on.iter().all(|e| e.apart < 0.01 && same(e.search, on[0].search)), "{what} to a marker: {on:.2?}");
    }
}

/// In the open and for a goal further off than the move nothing changes.
#[test]
fn an_open_or_a_far_goal_ends_where_it_did() {
    for (kind, goal, want) in [(ADVANCE, [0.3, 0.0], [0.3, 0.0]), (ADVANCE, [3.0, 1.0], [3.0, 1.0]),
        (ADVANCE, [0.0, 9.0], [0.0, 6.0]), (RUSH, [5.0, -5.0], [5.0, -5.0]), (RUSH, [15.0, 0.0], [12.0, 0.0])] {
        for epoch in [NEW - 1, NEW] {
            let e = go(&table(&[]), kind, goal, None, epoch);
            assert!(e.apart < 0.01 && same(e.search, want), "{goal:?} at {epoch}: {e:.2?}");
        }
    }
}
