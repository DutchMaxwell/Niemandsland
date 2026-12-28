//! What a block passes on its way. Each model goes by its own unit's rules: with Flying it goes over other units, walls and buildings
//! (AoF: Regiments Advanced Rules v3.6.1 p. 16), with Traversal through other units (army books v3.6.1). That covers the straight
//! legs, the place where the block turns and the slide that closes a charge. Where the block ends, everything counts for everybody.
use super::{Obb, State};
use crate::terrain::Terrain;

/// Do unit `m`'s models pass walls and buildings?
pub(crate) fn flies(state: &State, m: usize) -> bool {
    has(state, m, "Flying")
}

/// Do unit `m`'s models pass other units?
pub(crate) fn passes_units(state: &State, m: usize) -> bool {
    flies(state, m) || has(state, m, "Traversal")
}

fn has(state: &State, m: usize, rule: &str) -> bool {
    state.profile(m).special_rules.iter().any(|r| r == rule)
}

/// Block unit `u`, then the Heroes joined to it: the order in which a block lists its bases.
pub(crate) fn members(state: &State, u: usize) -> impl Iterator<Item = usize> + '_ {
    std::iter::once(u).chain(state.attached[u].iter().copied())
}

/// The unit of every base of block `u`, in that order.
pub(crate) fn owners(state: &State, u: usize) -> Vec<usize> {
    members(state, u).flat_map(|m| state.positions[m].iter().map(move |_| m)).collect()
}

/// Those of `rects` that other units stop; `of` names the unit of each, round after round.
pub(crate) fn stopped_by_units(state: &State, rects: &[Obb], of: &[usize]) -> Vec<Obb> {
    rects.iter().zip(of.iter().cycle()).filter(|(_, &m)| !passes_units(state, m)).map(|(r, _)| r.clone()).collect()
}

/// The member of block `u` whose own bases on `rects` unit `v` stops.
pub(crate) fn stopped_at(state: &State, u: usize, v: usize, rects: &[Obb], of: &[usize]) -> Option<usize> {
    let own = |m: usize| rects.iter().zip(of.iter().cycle()).filter(|(_, &o)| o == m).map(|(r, _)| r.clone()).collect::<Vec<_>>();
    members(state, u).find(|&m| !passes_units(state, m) && crate::regiment::rects_hit(&own(m), state, v, super::OVERLAP_M))
}

/// One line per rule that let block `u` (named `name`) pass something on `rects`, with what it passed: the rule and its sentence.
pub(crate) fn lines(state: &State, t: &Terrain, u: usize, rects: &[Obb], of: &[usize], rules_epoch: u32) -> Vec<(&'static str, String)> {
    let others = super::others(state, u);
    [("flying", "Flying", "over"), ("traversal", "Traversal", "through")].into_iter().filter_map(|(id, rule, how)| {
        let own: Vec<Obb> = rects.iter().zip(of.iter().cycle()).filter(|(_, &m)| has(state, m, rule) && flies(state, m) == (rule == "Flying")).map(|(r, _)| r.clone()).collect();
        let mut met: Vec<String> = others.iter().filter(|&&v| crate::regiment::rects_hit(&own, state, v, super::OVERLAP_M)).map(|&v| state.profile(v).name.clone()).collect();
        if rule == "Flying" {
            met.extend(crate::regiment_terrain::ground_met(t, &own, rules_epoch).map(String::from));
        }
        (!met.is_empty()).then(|| (id, format!("{rule}: {} moves {how} {}", state.profile(u).name, met.join(", "))))
    }).collect()
}
