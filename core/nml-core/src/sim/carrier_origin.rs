//! GF/GFF and AoF/AoFS army books 3.6.1. Measure from carrier bases without changing casualty slots.
use super::*;

pub(super) fn rule_origin<'a>(state: &'a State, u: usize, rule: &str, epoch: u32) -> Cow<'a, State> {
    if !rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || !matches!(rule, "Precision Spotter" | "Piercing Spotter" | "Precision Target" | "Piercing Target"
            | "Precision Tag" | "Piercing Tag" | "Mend" | "Spell Drain" | "Spell Conduit" | "Spell Accumulator"
            | "Stealth Buff" | "Precision Fighter Buff" | "Versatile Warrior Buff" | "Enhanced Angelic Blessing Buff"
            | "Precision Debuff" | "Morale Debuff") {
        return Cow::Borrowed(state);
    }
    let count = state.carrier_count(u, rule) as usize;
    if (count == 0 && state.carried_at_start(u, rule) == 0) || count == state.positions[u].len()
        || !matches!(state.profile(u).game_system.as_str(), "gf" | "gff" | "aof" | "aofs")
    {
        return Cow::Borrowed(state);
    }
    let mut source = state.clone();
    source.positions[u] = state.carrier_slots(u, rule).filter_map(|s| state.positions[u].get(s).copied()).collect();
    Rc::make_mut(&mut source.radii)[u] = state.carrier_slots(u, rule)
        .map(|s| state.radii[u].get(s).copied().unwrap_or(DEFAULT_BASE_RADIUS_M)).collect();
    Cow::Owned(source)
}

pub(super) fn spell_origin(state: &State, caster: usize, from: usize, epoch: u32) -> Cow<'_, State> {
    if caster == from { Cow::Borrowed(state) } else { rule_origin(state, from, "Spell Conduit", epoch) }
}
