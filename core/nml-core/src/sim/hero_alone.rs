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

/// The member whose printed rules unit `si` acts by: from `EPOCH_199_MARK_GRANTS` what a fallen squad prints no longer answers
/// for its lone Hero (GF and AoF Core Rules v3.6.1 p. 2, Hero). AoF: Regiments keeps its reading.
pub(crate) fn rules_member(state: &State, si: usize, rules_epoch: u32) -> usize {
    let heroes = &state.attached[si];
    let k = crate::unit::rules_holder(&state.profile(si).game_system, state.alive[si], heroes.iter().map(|&h| state.alive[h]), rules_epoch);
    if k == 0 { si } else { heroes[k - 1] }
}

/// The printed rules of that member.
pub(crate) fn acting_rules(state: &State, si: usize, rules_epoch: u32) -> &[String] {
    &state.profile(rules_member(state, si, rules_epoch)).special_rules
}

/// Does Difficult Terrain not hold that member's move (Strider, Flying: the read the table stamps on every unit)?
pub(crate) fn ignores_difficult(state: &State, si: usize, rules_epoch: u32) -> bool {
    let at = rules_member(state, si, rules_epoch);
    state.charge_no_difficult.get(at).copied().unwrap_or_else(|| state.profile(at).special_rules.iter().any(|r| r == "Flying"))
}

/// Does Dangerous Terrain not touch a member of a joined unit, who flies himself (`own`) or whose acting member does (`acting`)?
/// AoF: Regiments Advanced Rules v3.6.1 p.16: Flying is the member's that has it, so in a block each answers for itself (`each`) from
/// `PENDING_EPOCH_AOFR_POST_MELEE_PIVOT`; one that does trigger the test puts it on the whole unit (p.14). So does each member of a
/// unit whose members move by their own rules. Everywhere else the acting member answers for all.
pub(crate) fn flies_over_dangerous(each: bool, own: bool, acting: bool, rules_epoch: u32) -> bool {
    if each && rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_POST_MELEE_PIVOT) { own } else { acting }
}

/// The members of the joined unit `si` that Dangerous Terrain does not touch.
pub(crate) fn over_dangerous(state: &State, si: usize, rules_epoch: u32) -> Vec<usize> {
    let flies = |rules: &[String]| rules.iter().any(|r| r == "Flying");
    let own = crate::regiment::block(state, si).is_some() || crate::model_allowance::by_member(state, si, rules_epoch);
    let acting = flies(acting_rules(state, si, rules_epoch));
    std::iter::once(si).chain(state.attached[si].iter().copied())
        .filter(|&u| flies_over_dangerous(own, flies(&state.profile(u).special_rules), acting, rules_epoch)).collect()
}

/// Does the round stamp `rows` of the unit `at` stands for name this round? From 199 a joined Hero alone shares its unit's stamp.
pub(crate) fn this_round(state: &State, rows: &[i64], at: usize, epoch: u32) -> bool {
    let used = |u: usize| rows[u] == state.round;
    used(at) || (rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) && state.attached_to[at].is_some_and(used))
}

/// Did the unit `at` stands for take its Hit & Run step this round? Where each member has his own, did `at`: no use passes to a survivor.
pub(crate) fn step_taken(state: &State, at: usize, epoch: u32) -> bool {
    if crate::start_rolls::each_for_himself(state, at, epoch) { state.hit_and_run_round[at] == state.round } else { this_round(state, &state.hit_and_run_round, at, epoch) }
}

/// `who` took that step: the unit and the member that moved it, or each member that moved. `own`: in the unit's own activation.
pub(crate) fn note_step(state: &mut State, who: &[usize], own: bool) {
    for &u in who {
        state.hit_and_run_round[u] = state.round;
        state.moved_round[u] = state.round;
        if own { state.act_moved_round[u] = state.round; }
    }
}

/// The move marks a step has set, as the table writes them: (unit, mark, round).
pub type MoveMarks = Vec<(usize, &'static str, i64)>;
pub(super) fn marks_set(before: &State, after: &State) -> MoveMarks {
    [("moved_round", &before.moved_round, &after.moved_round), ("act_moved_round", &before.act_moved_round, &after.act_moved_round)].into_iter()
        .flat_map(|(mark, was, is)| (0..is.len()).filter(|&u| is[u] != was[u]).map(move |u| (u, mark, is[u]))).collect()
}

/// The marker tokens of a unit and its joined Hero count together (GF and AoF Core Rules v3.6.1 p. 2, Hero): when an attack at `ti`
/// begins, those on the others of its unit go over to it. So the Hero that is all that is left has its unit's, and a unit that
/// comes back has what its Hero kept. The Piercing Tag's token and a standing Piercing Target never share a pool: where one of the
/// two lies on either of them, the other member keeps its own and is the answer, so the attack reads it there.
pub(super) fn take_over_tokens(state: &mut State, ti: usize, epoch: u32) -> Option<usize> {
    let unit = state.attached_to[ti].unwrap_or(ti);
    if !rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) || unit != ti && state.alive[unit] > 0 {
        return None;
    }
    let (heroes, mut stands) = (Rc::clone(&state.attached), None);
    for &other in std::iter::once(&unit).chain(&heroes[unit]).filter(|&&u| u != ti) {
        for pool in [&mut state.spot_markers, &mut state.tag_markers, &mut state.piercing_spot_markers] {
            pool[ti] += std::mem::take(&mut pool[other]);
        }
        if !state.piercing_tag_persistent[other] && !state.piercing_tag_persistent[ti] {
            state.piercing_tag_markers[ti] += std::mem::take(&mut state.piercing_tag_markers[other]);
        } else if state.piercing_tag_markers[other] > 0 {
            stands = Some(other);
        }
    }
    stands
}
