//! The step after an attack in a unit with a joined Hero (army books v3.6.1: Hit & Run, Guerrilla, Harassing, Hit & Run Shooter, Hit & Run
//! Fighter; GF / AoF Core Rules v3.6.1 p. 2, Hero): from `PENDING_EPOCH_JOINED_EXTRA_MOVES` each surviving bearer has his own, once per
//! round for all five names, after he fired himself or was in the melee. Below it, and in every other game, the unit steps as one.
use super::*;

/// The squad and its Heroes, the fallen too, where each has a step of his own: nobody below 249, in another game or without a Hero.
pub(super) fn own_steps(state: &State, u: usize, epoch: u32) -> Vec<usize> {
    let host = state.attached_to[u].unwrap_or(u);
    if state.attached[host].is_empty() || !crate::start_rolls::each_for_himself(state, u, epoch) { return Vec::new(); }
    std::iter::once(host).chain(state.attached[host].iter().copied()).collect()
}

/// A volley of `si`'s unit begins: only who fires in it has fired.
pub(super) fn forget_shots(state: &mut State, si: usize, epoch: u32) {
    for u in own_steps(state, si, epoch) { state.fired_round[u] = -1; }
}

/// These members rolled attacks in it, a miss counts. It stays theirs when others fall.
pub(super) fn note_shots(state: &mut State, who: &[usize], epoch: u32) {
    for &u in who { if own_steps(state, u, epoch).contains(&u) { state.fired_round[u] = state.round; } }
}
