//! A unit whose own models are all gone while a joined Hero still stands.

use super::*;

/// The member that stands for unit `si`, `None` once the unit is gone. GF and AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero
/// is part of the unit, so from `EPOCH_199_MARK_GRANTS` its first living Hero is the unit when no own model is left. Older
/// records count the unit's own models alone.
pub(crate) fn standing_member(state: &State, si: usize, seams: Seams) -> Option<usize> {
    if state.alive[si] > 0 {
        return Some(si);
    }
    lone_hero_of(state, si, seams).filter(|_| rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS))
}

/// Does the round stamp `rows` of the unit `at` stands for name this round? From 199 a joined Hero alone shares its unit's stamp.
pub(crate) fn this_round(state: &State, rows: &[i64], at: usize, epoch: u32) -> bool {
    let used = |u: usize| rows[u] == state.round;
    used(at) || (rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) && state.attached_to[at].is_some_and(used))
}

/// Did the unit `at` stands for take its Hit & Run step this round?
pub(crate) fn step_taken(state: &State, at: usize, epoch: u32) -> bool {
    this_round(state, &state.hit_and_run_round, at, epoch)
}

/// `unit` took that step, moved by the member `at`.
pub(crate) fn note_step(state: &mut State, unit: usize, at: usize) {
    for u in [unit, at] {
        state.hit_and_run_round[u] = state.round;
        state.moved_round[u] = state.round;
    }
}
