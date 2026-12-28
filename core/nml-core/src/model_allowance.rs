//! What each model of a unit with a joined Hero may move. In Grimdark Future and Age of Fantasy the Hero is part of the unit but keeps
//! his own rules (Core Rules v3.6.1 p. 2, Hero), so from `PENDING_EPOCH_JOINED_MOVEMENT` squad and Hero answer each out of their own
//! entry; below it, and in every other game, the squad's distance holds for all. Specification: `openspec/changes/joined-model-movement`.
use crate::acts::{rule_on, PENDING_EPOCH_JOINED_MOVEMENT};
use crate::activation::{allowance, Allowance};
use crate::io::Seams;
use crate::mv::charge_band::ChargeBand;
use crate::sim::BandParts;
use crate::state::State;
use crate::terrain::Terrain;
use crate::unit::UnitStatic;

/// Inches the Musician gives on every move action (AoF army books 3.6.1, Musician).
const MUSICIAN_IN: f64 = 1.0;

/// Does unit `u`, a squad or a joined Hero, belong to a joined unit whose members move by their own rules? A Hero who is the only one
/// left is asked under his squad's index and moves by his own rules since `EPOCH_199_MARK_GRANTS` (`sim::standing_member`).
pub(crate) fn by_member(state: &State, u: usize, rules_epoch: u32) -> bool {
    let host = state.attached_to[u].unwrap_or(u);
    rule_on(rules_epoch, PENDING_EPOCH_JOINED_MOVEMENT)
        && matches!(state.profile(u).game_system.as_str(), "gf" | "aof")
        && !state.attached[host].is_empty() && state.alive[host] > 0
}

/// The living members of the unit `u` belongs to, the squad first: `u` alone where they do not answer one by one.
pub(crate) fn members(state: &State, u: usize, rules_epoch: u32) -> Vec<usize> {
    if !by_member(state, u, rules_epoch) { return vec![u]; }
    let host = state.attached_to[u].unwrap_or(u);
    std::iter::once(host).chain(state.attached[host].iter().copied()).filter(|&m| state.alive[m] > 0).collect()
}

/// Does unit `u` have one of `rules` for a way it goes together? Where the members move by their own rules every living one needs it (GF /
/// AoF Core Rules v3.6.1 p. 2, Hero), else the acting member answers for all.
pub(crate) fn all_have(state: &State, u: usize, rules: &[&str], rules_epoch: u32) -> bool {
    members(state, u, rules_epoch).into_iter().all(|m| crate::sim::acting_rules(state, m, rules_epoch).iter().any(|r| rules.contains(&r.as_str())))
}

/// Does Difficult Terrain hold no member of unit `u`?
pub(crate) fn all_ignore_difficult(state: &State, u: usize, rules_epoch: u32) -> bool {
    members(state, u, rules_epoch).into_iter().all(|m| crate::sim::ignores_difficult(state, m, rules_epoch))
}

/// The straight ways of unit `u` that Difficult Terrain could hold when it moves as `from` to `to`, each with the radius of the base on it:
/// one for the whole unit, none where nobody is held, and where it holds only some of the members, one for each of their models.
pub(crate) fn held_ways(state: &State, u: usize, from: crate::geom::V3, to: crate::geom::V3, rules_epoch: u32) -> Vec<([crate::geom::V3; 2], f64)> {
    let (who, r) = (members(state, u, rules_epoch), state.charge_probe_r[u]);
    let held: Vec<usize> = who.iter().copied().filter(|&m| !crate::sim::ignores_difficult(state, m, rules_epoch)).collect();
    if held.len() == who.len() { return vec![([from, to], r)]; }
    let way = crate::geom::sub(to, from);
    held.into_iter().flat_map(|m| state.positions[m].iter().enumerate().map(move |(i, p)| {
        let p = crate::geom::to_f32(*p);
        ([p, crate::geom::add(p, way)], state.radii[m].get(i).copied().unwrap_or(r))
    })).collect()
}

/// The distance of `u`'s charge from `own`, the inches per member a caller hands over: exactly the living `members`, each once; a unit with
/// one distance may name itself. The error says who is missing or named twice, or who has fallen, is a stranger or has no distance of his own.
pub fn charge_of_members(state: &State, u: usize, rules_epoch: u32, own: Vec<(usize, f64)>) -> Result<ChargeBand, String> {
    let living = members(state, u, rules_epoch);
    if let Some(o) = own.iter().find(|o| !living.contains(&o.0)) { return Err(format!("{} does not charge with {}", state.key(o.0), state.key(u))); }
    if let Some(m) = living.iter().find(|m| own.iter().all(|o| o.0 != **m)) { return Err(format!("no distance for {}", state.key(*m))); }
    if own.len() != living.len() { return Err(format!("more than one distance for a member of {}", state.key(u))); }
    Ok(if own.len() == 1 { own[0].1.into() } else { ChargeBand { far_in: own.iter().map(|o| o.1).fold(0.0, f64::max), own } })
}

/// The furthest one model may go this activation, per declared mode (inches): `model` of `member`, the squad's or the Hero's index.
/// A model that has fallen or never was goes nowhere.
/// All living models of one member have one answer: no army book of 3.6.1 lets a unit of several models buy an item with a movement
/// rule for only some of them, so the one wearer who differs from the unit is the Hero.
pub fn model_allowance(statics: &[UnitStatic], state: &State, member: usize, model: usize, seams: Seams, terrain: &Terrain) -> Allowance {
    if state.wounds[member].get(model).is_none_or(|&w| w <= 0) {
        return Allowance { advance: 0.0, rush: 0.0, charge: 0.0, widened_by: Vec::new() };
    }
    allowance(statics, state, member, seams, terrain)
}

/// The inch of a Musician in another member of `u`'s unit. AoF army books 3.6.1: the model that has it and its unit move an inch more. His
/// own entry has the inch in its bands already, so nobody gets it twice. With its last bearer the rule leaves the entry (`losses`).
pub(crate) fn musician_beside_in(state: &State, u: usize, rules_epoch: u32) -> f64 {
    let plays = |m: usize| state.profile(m).game_system == "aof" && state.profile(m).special_rules.iter().any(|r| r == "Musician");
    if !plays(u) && members(state, u, rules_epoch).into_iter().any(|m| m != u && plays(m)) { MUSICIAN_IN } else { 0.0 }
}

/// The member whose `inches` are the fewest: a unit that moves in one piece goes no further than he may.
pub(crate) fn slowest(state: &State, u: usize, rules_epoch: u32, inches: impl Fn(usize) -> f64) -> usize {
    members(state, u, rules_epoch).into_iter().min_by(|&a, &b| inches(a).total_cmp(&inches(b))).unwrap_or(u)
}

/// The members whose way a rule lengthened and by how many inches, for the log. What the rule gives to several alike stands once, for the
/// first of them.
pub(crate) fn each_once(ways: &[(usize, BandParts)], inches: impl Fn(&BandParts) -> f64) -> Vec<(usize, f64)> {
    let mut once: Vec<(usize, f64)> = Vec::new();
    for (u, own) in ways.iter().map(|(u, parts)| (*u, inches(parts))).filter(|way| way.1 != 0.0) {
        if once.iter().all(|way| way.1 != own) { once.push((u, own)); }
    }
    once
}

/// How far a charge of `u`'s unit may go: what `inches` says of each member who moves by his own rules, or of `u` alone.
pub(crate) fn charge_band(state: &State, u: usize, rules_epoch: u32, inches: impl Fn(usize) -> f64) -> ChargeBand {
    ChargeBand::of_members(members(state, u, rules_epoch).into_iter().map(|m| (m, inches(m))).collect())
}

/// The member each model of a checked drop belongs to, the squad's models first, then each Hero's. Empty where the acting member answers
/// for all of them, or the drop leaves the Heroes out.
pub(crate) fn owners(state: &State, si: usize, models: usize, rules_epoch: u32) -> Vec<usize> {
    if !by_member(state, si, rules_epoch) { return Vec::new(); }
    let who: Vec<usize> = std::iter::once(si).chain(state.attached[si].iter().copied()).flat_map(|u| vec![u; state.positions[u].len()]).collect();
    if who.len() == models { who } else { Vec::new() }
}

/// Each member of `si`'s unit on a checked drop of `models` models: its index, its furthest model and that model's inches. The squad's
/// models come first in `used_in`, then each Hero's. `None` where one distance holds for all, or the drop leaves the Heroes out.
pub(crate) fn walked_by_member(state: &State, si: usize, models: usize, used_in: &[f64], rules_epoch: u32) -> Option<Vec<(usize, usize, f64)>> {
    if !by_member(state, si, rules_epoch) || used_in.len() != models { return None; }
    let mut from = 0;
    let mut out = Vec::new();
    for u in std::iter::once(si).chain(state.attached[si].iter().copied()) {
        let own = used_in.get(from..from + state.positions[u].len())?;
        from += own.len();
        out.extend(own.iter().copied().enumerate().max_by(|a, b| a.1.total_cmp(&b.1)).map(|(model, x)| (u, model, x)));
    }
    (from == models && !out.is_empty()).then_some(out)
}
