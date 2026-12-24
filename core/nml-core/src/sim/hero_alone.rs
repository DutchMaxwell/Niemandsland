//! A unit whose own models are all gone while a joined Hero still stands.

use super::*;

/// The member that stands for unit `si`, `None` once the unit is gone. GF and AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero
/// is part of the unit, so from `EPOCH_199_MARK_GRANTS` its first living Hero is the unit when no own model is left. Older
/// records count the unit's own models alone.
pub(super) fn standing_member(state: &State, si: usize, seams: Seams) -> Option<usize> {
    if state.alive[si] > 0 {
        return Some(si);
    }
    lone_hero_of(state, si, seams).filter(|_| rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS))
}
