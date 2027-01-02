//! GF/GFF and AoF/AoFS army books 3.6.1. Measure from carrier bases without changing casualty slots.
use super::*;

pub(super) fn rule_origin<'a>(state: &'a State, u: usize, rule: &str, epoch: u32) -> Cow<'a, State> {
    let speed = speed_debuff::by_model(rule, epoch);
    if !speed && (!rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || !matches!(rule, "Precision Spotter" | "Piercing Spotter" | "Precision Target" | "Piercing Target"
            | "Precision Tag" | "Piercing Tag" | "Mend" | "Spell Drain" | "Spell Conduit" | "Spell Accumulator"
            | "Stealth Buff" | "Precision Fighter Buff" | "Versatile Warrior Buff" | "Enhanced Angelic Blessing Buff"
            | "Precision Debuff" | "Morale Debuff")) {
        return Cow::Borrowed(state);
    }
    let count = state.carrier_count(u, rule) as usize;
    if (count == 0 && state.carried_at_start(u, rule) == 0) || count == state.positions[u].len()
        || !speed && !matches!(state.profile(u).game_system.as_str(), "gf" | "gff" | "aof" | "aofs") && !base_ranges(state, u, u, epoch)
    {
        return Cow::Borrowed(state);
    }
    let mut source = state.clone();
    let slots: Vec<usize> = state.carrier_slots(u, rule).collect();
    narrow(state, &mut source, u, &slots);
    Cow::Owned(source)
}

pub(super) fn narrow(state: &State, source: &mut State, u: usize, slots: &[usize]) {
    source.positions[u] = slots.iter().filter_map(|&s| state.positions[u].get(s).copied()).collect();
    Rc::make_mut(&mut source.radii)[u] = slots.iter()
        .map(|&s| state.radii[u].get(s).copied().unwrap_or(DEFAULT_BASE_RADIUS_M)).collect();
    if state.base_turns.get(u).is_some_and(|t| !t.is_empty()) {
        let old = state.base_turns[u].clone();
        Rc::make_mut(&mut source.base_turns)[u] = slots.iter().map(|&s| old.get(s).copied().unwrap_or(0.0)).collect();
    }
}

pub(super) fn narrow_casters<'a>(state: &'a State, mut source: Cow<'a, State>, units: &[usize], epoch: u32) -> Cow<'a, State> {
    for &u in units {
        let Some(slot) = crate::caster_group::bearer(state, u, epoch) else { continue; };
        let Some(&p) = state.positions.get(u).and_then(|v| v.get(slot)) else { continue; };
        if matches!(source, Cow::Borrowed(_)) { source = Cow::Owned(state.clone()); }
        if let Cow::Owned(s) = &mut source {
            s.positions[u] = vec![p];
            Rc::make_mut(&mut s.radii)[u] = vec![state.radii.get(u).and_then(|r| r.get(slot)).copied().unwrap_or(DEFAULT_BASE_RADIUS_M)];
            if state.base_turns.get(u).is_some_and(|t| !t.is_empty()) {
                let old = state.base_turns[u].clone();
                Rc::make_mut(&mut s.base_turns)[u] = vec![old.get(slot).copied().unwrap_or(0.0)];
            }
        }
    }
    source
}

pub(super) fn casters_origin<'a>(state: &'a State, first: usize, second: usize, epoch: u32) -> Cow<'a, State> {
    narrow_casters(state, Cow::Borrowed(state), &[first, second], epoch)
}

pub(super) fn accumulator_origin<'a>(state: &'a State, caster: usize, accumulator: usize, epoch: u32) -> Cow<'a, State> {
    let source = rule_origin(state, accumulator, "Spell Accumulator", epoch);
    narrow_casters(state, source, &[caster], epoch)
}

pub(super) fn spell_origin<'a>(state: &'a State, caster: usize, from: usize, epoch: u32) -> Cow<'a, State> {
    let source = if caster == from { Cow::Borrowed(state) } else { rule_origin(state, from, "Spell Conduit", epoch) };
    narrow_casters(state, source, &[caster], epoch)
}
