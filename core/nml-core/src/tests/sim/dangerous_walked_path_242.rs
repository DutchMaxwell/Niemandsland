//! The Dangerous Terrain test follows the final walked path, including the last correction, from
//! `PENDING_EPOCH_DANGEROUS_WALKED_PATH` (GF / AoF Core Rules v3.6.1, Dangerous Terrain). Below that epoch the
//! per-model crossing flag was read before the wall/container retrace, so a model nudged at the end of its move was
//! tested for the planned way: one false test and one missed test are pinned here at both epochs.

use super::a_flight_ends_clear_199::ground;
use super::a_move_on_foot_ends_clear_199::{stand, walk};
use crate::acts::PENDING_EPOCH_DANGEROUS_WALKED_PATH as NEW;
use crate::mv::step::{leg_crosses, Landing};
use crate::state::State;
use crate::terrain::{is_dangerous, Terrain};

const OLD: u32 = NEW - 1;

fn crossed(land: &Landing, t: &Terrain, st: &State, i: usize, epoch: u32) -> bool {
    leg_crosses(&land.trails[i], st.radii[0][i], t, is_dangerous, epoch)
}

/// The move ends clear of the mine at 6.5", 1" after the gate retraces its last step; below the epoch the planned
/// crossing is still flagged, from the epoch the flag follows the final way.
#[test]
fn a_nudged_move_is_not_tested_for_a_way_it_no_longer_walks_242() {
    let st = stand(&[(0.0, 0.0)], &[(30.0, 30.0)], 2);
    let t = ground(vec![[6.5, 1.0, 0.5, 0.5]], vec![]);
    let (old, _) = walk(&t, OLD, &st, (6.0, 0.0), 8.0);
    assert!(old.dangerous[0] && !crossed(&old, &t, &st, 0, OLD),
        "below the epoch the planned crossing is flagged though the final way is clear: flag={} trail={:?}",
        old.dangerous[0], old.trails[0]);
    let (new, _) = walk(&t, NEW, &st, (6.0, 0.0), 8.0);
    assert!(!new.dangerous[0] && !crossed(&new, &t, &st, 0, NEW),
        "epoch {NEW}: the final way is clear and no test is flagged: flag={} trail={:?}", new.dangerous[0], new.trails[0]);
}

/// The retrace takes the nudged end of the move near the other unit across the mine at 2", 2"; below the epoch the
/// crossing is missed, from the epoch the flag follows the final way.
#[test]
fn a_nudged_move_is_tested_for_the_way_it_walks_242() {
    let st = stand(&[(0.0, 0.0)], &[(2.0, -1.0)], 2);
    let t = ground(vec![[2.0, 2.0, 0.6, 0.6]], vec![]);
    let (old, _) = walk(&t, OLD, &st, (8.0, 0.0), 8.0);
    assert!(!old.dangerous[0] && crossed(&old, &t, &st, 0, OLD),
        "below the epoch the final crossing is missed: flag={} trail={:?}", old.dangerous[0], old.trails[0]);
    let (new, _) = walk(&t, NEW, &st, (8.0, 0.0), 8.0);
    assert!(new.dangerous[0] && crossed(&new, &t, &st, 0, NEW),
        "epoch {NEW}: the final way crosses and the test is flagged: flag={} trail={:?}", new.dangerous[0], new.trails[0]);
}
