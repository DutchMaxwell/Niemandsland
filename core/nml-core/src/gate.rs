//! The CHARGE GATE as a pure function of the capture — the twin of
//! `BattleSim.charge_illegal_plain` (battle_sim.gd:1547-1568), which is itself
//! `SoloController.charge_candidate_illegal` (:1434-1447) read off the recorded
//! inputs. Ported line for line, in the live ORDER, with the live arithmetic.
//!
//! The five per-unit reads come from `State` (`aircraft`, `bands`, `shroud`,
//! `charge_no_difficult`, `charge_probe_r`); the board comes from `Terrain`,
//! the header's `terrain_at` Callable. Only `gap_in` / `from` / `to` are
//! imagined, which is exactly why a recorded root pair matrix cannot answer the
//! gate and this port has to exist.

use crate::acts::{rule_on, EPOCH_73_V36};
use crate::activation::start_step;
use crate::combat::shrouded_reach;
use crate::geom::{self, V3};
use crate::mv::charge_band::ChargeBand;
use crate::model_allowance::{self, Change};
use crate::state::State;
use crate::terrain::{base_in_terrain_at, is_difficult, Terrain, CELL_IN};
use crate::unit::UnitStatic;

/// `SoloController.DIFFICULT_MOVE_CAP_IN` solo_controller.gd:63.
pub const DIFFICULT_MOVE_CAP_IN: f64 = 6.0;
/// `SoloController.INCHES_TO_METERS` solo_controller.gd:20.
pub const INCHES_TO_METERS: f64 = 0.0254;
/// The half-cell detour `_corridor_forced_through` probes on either side —
/// solo_controller.gd:2761 / battle_sim.gd:1585.
pub const CORRIDOR_DETOUR_IN: f64 = 4.0;
/// `BattleSim.charge_illegal_plain` battle_sim.gd:1547-1568.
///
/// `from`/`to` default to the pair's own snapshot centres when `None`, exactly
/// as the GDScript's `Vector3.INF` sentinel does (:1566-1567).
#[allow(clippy::too_many_arguments)] // the table's own call shape, plus the statics the fold reads
pub fn charge_illegal(
    state: &State,
    statics: &[UnitStatic],
    terrain: &Terrain,
    attacker: usize,
    victim: usize,
    gap_in: f64,
    from: Option<V3>,
    to: Option<V3>,
) -> bool {
    charge_illegal_tuned(state, statics, terrain, attacker, victim, gap_in, from, to, true)
}

/// Same gate with the p.13 Strider/Flying exemption switchable — `honour_no_difficult`
/// is `true` in every shipping call. The `false` arm exists so the parity test can
/// PROVE the exemption is load-bearing instead of asserting green against a gate
/// that might be answering "legal" for the wrong reason (solo_controller.gd:2749).
#[allow(clippy::too_many_arguments)]
pub fn charge_illegal_tuned(
    state: &State,
    statics: &[UnitStatic],
    terrain: &Terrain,
    attacker: usize,
    victim: usize,
    gap_in: f64,
    from: Option<V3>,
    to: Option<V3>,
    honour_no_difficult: bool,
) -> bool {
    if state.aircraft[victim] {
        return true;
    }
    let b = to.unwrap_or_else(|| geom::centre(&state.positions[victim]));
    let epoch = statics.get(state.roster.profile[attacker]).map_or(0, |s| s.rules_epoch);
    if model_allowance::varies(state, attacker, epoch) {
        let band = planned_charge(state, statics, Some(terrain), attacker, victim, epoch);
        return !contacts(state, attacker, victim, &band, epoch).any(|(m, gap, inches, start)| gap <= inches
            && !difficult_capped(state, terrain, m, gap, start, b, epoch, honour_no_difficult));
    }
    if crate::model_allowance::by_member(state, attacker, epoch) {
        // One member who gets there with his own distance is enough.
        return !member_charges(state, statics, Some(terrain), attacker, victim).into_iter().any(|(m, gap, band)| gap <= band
            && !difficult_capped(state, terrain, m, gap, geom::centre(&state.positions[m]), b, epoch, honour_no_difficult));
    }
    // evmove — the LIVE charge band: the spend fold's own shape (`sim.rs`'s
    // `band_in` accumulation) — `charge.unwrap_or(rush)` plus the RUSH-kind
    // delta, the charge inheriting the rush band (movement_range_controller
    // .gd:170-187), so a granted Fast/Slow/Rapid Rush prices the gate.
    let gap_in = charge_gap(state, attacker, victim, epoch).unwrap_or(gap_in);
    if gap_in > own_charge_in(state, statics, Some(terrain), attacker, victim) {
        return true;
    }
    let a = from.unwrap_or_else(|| geom::centre(&state.positions[attacker]));
    difficult_capped(state, terrain, attacker, gap_in, a, b, epoch, honour_no_difficult)
}

/// The p.11 difficult cap on a charge (GF / AoF 3.6 Difficult Terrain: a unit whose model moves in or through difficult
/// terrain may not move more than 6"): a gap over the 6" cap whose straight corridor AND both 4" doglegs cross difficult
/// ground cannot reach. Strider / Flying ignore difficult terrain (`charge_no_difficult`, the `honour` arm). The probe
/// radius is the mover's base (`charge_probe_r`); from `EPOCH_73_V36` the corridor ends at the contact point.
#[allow(clippy::too_many_arguments)]
pub fn difficult_capped(state: &State, terrain: &Terrain, attacker: usize, gap_in: f64, from: V3, to: V3,
    rules_epoch: u32, honour_no_difficult: bool) -> bool {
    let first_in = start_step::own_of(state, state.attached_to[attacker].unwrap_or(attacker), attacker, rules_epoch);
    if gap_in <= DIFFICULT_MOVE_CAP_IN + first_in || gap_in.is_infinite() {
        return false;
    }
    if honour_no_difficult && crate::sim::ignores_difficult(state, attacker, rules_epoch) {
        return false;
    }
    // G4-T8: from `EPOCH_73_V36` the corridor ends at the CONTACT point, not the target's centre.
    let to = if rule_on(rules_epoch, EPOCH_73_V36) { charge_probe_end(from, to, gap_in) } else { to };
    let far_in = geom::length(geom::sub(to, from)) as f64 / crate::IN2M;
    start_step::used_up(from, to, first_in, far_in).is_some_and(|from| corridor_forced_through(from, to, state.charge_probe_r[attacker], terrain, rules_epoch))
}

/// NML-1038, the move-to-point twin of [`difficult_capped`] (the table's `reach_capped_by_difficult`): a move of
/// `dist_in` from `from` toward `to` whose straight corridor and both 4" doglegs cross difficult ground is capped at 6"
/// (GF / AoF 3.6 Difficult Terrain); Strider / Flying ignore it. The corridor runs to `to` itself.
pub fn reach_capped(state: &State, terrain: &Terrain, unit: usize, dist_in: f64, from: V3, to: V3, rules_epoch: u32) -> bool {
    reach_held_in(state, terrain, unit, dist_in, from, to, rules_epoch).is_some()
}

/// The inches that move is capped at: 6" after those rolled at the start of its activation (`State::walk_start`). `None`: it is not. Where
/// rough ground holds one of the members, all go together, so the least that any of them rolled counts, who flies too.
pub fn reach_held_in(state: &State, terrain: &Terrain, unit: usize, dist_in: f64, from: V3, to: V3, rules_epoch: u32) -> Option<f64> {
    let (way_in, host) = (geom::length(geom::sub(to, from)) as f64 / crate::IN2M, state.attached_to[unit].unwrap_or(unit));
    let least = model_allowance::members(state, unit, rules_epoch).into_iter().map(|m| start_step::own_of(state, host, m, rules_epoch)).reduce(f64::min);
    let most = DIFFICULT_MOVE_CAP_IN + least.unwrap_or(0.0);
    (dist_in > most && !dist_in.is_infinite() && model_allowance::held_ways(state, unit, from, to, rules_epoch).into_iter().any(|([a, b], r, first)|
        start_step::used_up(a, b, first, way_in).is_some_and(|a| corridor_forced_through(a, b, r, terrain, rules_epoch)))).then_some(most)
}

/// The charge declaration gate's rule clauses for one attacker/victim pair, each judged on its own (the table's
/// `charge_illegal_why` words the first that fails; the AI's activation reads the cap alone). `band_in` is the caller's
/// charge reach with Melee Shrouding and the attackers-side Rapid Charge Mark already folded; `gap_in` the nearest
/// base-to-base gap; `from` / `to` the two unit centres (world metres).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChargeClauses {
    /// The victim is an Aircraft: it cannot be charged.
    pub aircraft: bool,
    /// The gap exceeds the band.
    pub out_of_band: bool,
    /// [`difficult_capped`].
    pub difficult: bool,
}

#[allow(clippy::too_many_arguments)]
pub fn charge_clauses(state: &State, terrain: &Terrain, attacker: usize, victim: usize, band: impl Into<ChargeBand>, gap_in: f64,
    from: V3, to: V3, rules_epoch: u32) -> ChargeClauses {
    let (band, who): (ChargeBand, _) = (band.into(), crate::model_allowance::members(state, attacker, rules_epoch));
    let clauses = |who: usize, band_in: f64, gap_in: f64, from: V3| ChargeClauses {
        aircraft: state.aircraft[victim],
        out_of_band: gap_in > band_in,
        difficult: difficult_capped(state, terrain, who, gap_in, from, to, rules_epoch, true),
    };
    if model_allowance::varies(state, attacker, rules_epoch) {
        if band.models.is_empty() && model_allowance::individual(state, attacker, rules_epoch) { return clauses(attacker, 0.0, f64::INFINITY, from); }
        return contacts(state, attacker, victim, &band, rules_epoch).map(|(m, gap, inches, start)| clauses(m, inches, gap, start))
            .min_by_key(|c| (c.out_of_band, c.difficult)).unwrap_or_else(|| clauses(attacker, 0.0, f64::INFINITY, from));
    }
    // Where the members move by their own rules, the one with the fewest clauses against him answers, also where all have one distance.
    let own = who.iter().filter(|_| crate::model_allowance::by_member(state, attacker, rules_epoch)).map(|&m| clauses(m, band.of(m), own_gap_in(state, m, victim, rules_epoch), geom::centre(&state.positions[m])));
    own.min_by_key(|c| (c.out_of_band, c.difficult)).unwrap_or_else(|| clauses(attacker, band.far_in, charge_gap(state, attacker, victim, rules_epoch).unwrap_or(gap_in), from))
}

/// The gap from the models of `member` alone, a squad or a joined Hero, to `victim` in inches.
pub(crate) fn own_gap_in(state: &State, member: usize, victim: usize, rules_epoch: u32) -> f64 {
    charge_gap(state, member, victim, rules_epoch)
        .unwrap_or_else(|| crate::sim::unit_gap_in(state, member, victim, rules_epoch).max(0.0))
}

fn charge_gap(state: &State, member: usize, victim: usize, epoch: u32) -> Option<f64> {
    let mut gap = crate::sim::block_target_gap(state, member, None, victim, epoch)?;
    if !model_allowance::by_member(state, member, epoch) {
        for &hero in &state.attached[member] {
            if state.alive[hero] > 0 {
                gap = gap.min(crate::sim::block_target_gap(state, hero, None, victim, epoch).unwrap_or(f64::INFINITY));
            }
        }
    }
    Some(gap)
}

/// G4-T8 (`EPOCH_73_V36`; table twin `SoloController.charge_probe_end`): the far end of the cap gate corridor,
/// `gap_in` along the line from `a` toward `b` — the contact point — or `b` itself when the target is nearer.
pub fn charge_probe_end(a: V3, b: V3, gap_in: f64) -> V3 {
    let dist = v2_length([b[0] - a[0], b[2] - a[2]]) as f64;
    let reach = gap_in * INCHES_TO_METERS;
    if dist <= reach { b } else { lerp(a, b, reach / dist) }
}

fn contacts<'a>(state: &'a State, attacker: usize, victim: usize, band: &'a ChargeBand, epoch: u32) -> impl Iterator<Item = (usize, f64, f64, V3)> + 'a {
    crate::mv::step::movers(state, attacker).map(move |m| {
        (m.unit, crate::sim::mover_gap_in(state, m, victim, epoch), band.mover(m), geom::to_f32(state.positions[m.unit][m.model]))
    })
}

/// Compare each gap with the same base's final reach, both before and after the optional pick.
/// The table keeps these limits for the declaration, landing and close-in.
pub(crate) fn charge_contact(state: &State, statics: &[UnitStatic], u: usize, target: usize, raw: f64, epoch: u32,
    mut record: impl FnMut(crate::mv::step::Mover, f64)) -> (f64, f64, f64) {
    let us = &statics[state.roster.profile[u]];
    let bonus = us.versatile_reach_charge_in.filter(|_| !us.melee.is_empty()).unwrap_or_default();
    let cut = |b| melee_shroud_charge_in(b, state, statics, target);
    let mut helps = false;
    if model_allowance::individual(state, state.attached_to[u].unwrap_or(u), epoch) {
        let joined = model_allowance::by_member(state, u, epoch);
        let best = crate::mv::step::movers(state, u).filter(|m| !joined || m.unit == u).map(|m| {
            let gap = crate::sim::mover_gap_in(state, m, target, epoch);
            let change = state.movement_change(m.unit, m.model, epoch);
            let charge = change.apply(raw, crate::sim::CHARGE);
            let limit = cut(charge);
            record(m, limit);
            helps |= bonus > 0.0 && gap <= cut(change.apply(raw + bonus, crate::sim::CHARGE));
            (gap, charge, limit - gap)
        }).max_by(|a, b| a.2.total_cmp(&b.2));
        if let Some((gap, charge, spare)) = best { return (gap, charge, if spare < 0.0 && helps { bonus } else { 0.0 }); }
    }
    let gap = own_gap_in(state, u, target, epoch);
    let change = model_allowance::group_change(state, u, epoch);
    let charge = change.apply(raw, crate::sim::CHARGE);
    let reaches = |b| gap <= if model_allowance::varies(state, u, epoch) { cut(b) } else { b };
    (gap, charge, if !reaches(charge) && reaches(change.apply(raw + bonus, crate::sim::CHARGE)) { bonus } else { 0.0 })
}

pub(crate) fn planned_charge(state: &State, statics: &[UnitStatic], board: Option<&Terrain>, u: usize, victim: usize, epoch: u32) -> ChargeBand {
    let mut band = model_allowance::charge_band(state, u, epoch, |m| own_charge_in(state, statics, board, m, victim));
    model_allowance::per_mover(state, u, epoch, &mut band, |m, change| adjusted_charge(state, statics, board, m, victim, change));
    band
}

/// Each member of `attacker`'s unit (`model_allowance::members`): his index, his own models' gap to `victim` and how far his own charge at
/// it may go, in inches.
pub(crate) fn member_charges(state: &State, statics: &[UnitStatic], board: Option<&Terrain>, attacker: usize, victim: usize) -> Vec<(usize, f64, f64)> {
    let epoch = statics.get(state.roster.profile[attacker]).map_or(0, |s| s.rules_epoch);
    if model_allowance::varies(state, attacker, epoch) {
        let band = planned_charge(state, statics, board, attacker, victim, epoch);
        return contacts(state, attacker, victim, &band, epoch).map(|(m, gap, inches, _)| (m, gap, inches)).collect();
    }
    crate::model_allowance::members(state, attacker, epoch).into_iter().map(|m| (m, own_gap_in(state, m, victim, epoch), own_charge_in(state, statics, board, m, victim))).collect()
}

/// How far the charge of `u` at `victim` goes, as the charge itself counts it: what this target and this `board` add included
/// (`sim::landing_charge_in`). Below `PENDING_EPOCH_CHARGE_COUNT` that held only where the members move each by their own rules; of
/// everybody else `charge_band_in`.
pub(crate) fn own_charge_in(state: &State, statics: &[UnitStatic], board: Option<&Terrain>, u: usize, victim: usize) -> f64 {
    let epoch = statics.get(state.roster.profile[u]).map_or(0, |s| s.rules_epoch);
    adjusted_charge(state, statics, board, u, victim, model_allowance::group_change(state, u, epoch))
}

fn adjusted_charge(state: &State, statics: &[UnitStatic], board: Option<&Terrain>, u: usize, victim: usize, change: Change) -> f64 {
    let epoch = statics.get(state.roster.profile[u]).map_or(0, |s| s.rules_epoch);
    if !model_allowance::varies(state, u, epoch) && change == Change::default() && !crate::model_allowance::by_member(state, u, epoch) && !rule_on(epoch, crate::acts::PENDING_EPOCH_CHARGE_COUNT) {
        return charge_band_in(state, statics, u, victim);
    }
    melee_shroud_charge_in(crate::sim::landing_charge_in(statics, state, board, u, victim, change), state, statics, victim)
}

/// The live charge reach of `attacker` against `victim` in inches: the spend fold's band (`charge` or the Rush band
/// with the RUSH-kind delta) with Melee Shrouding folded — the number `charge_illegal_tuned` compares the gap with.
pub(crate) fn charge_band_in(state: &State, statics: &[UnitStatic], attacker: usize, victim: usize) -> f64 {
    let bands = &state.bands[attacker];
    let (_, rush_in) = crate::sim::live_bands_of(statics, state, attacker);
    let band = bands.charge.map_or(rush_in, |c| c + rush_in - bands.rush);
    melee_shroud_charge_in(band, state, statics, victim)
}

/// `melee_shroud_charge_in` reads the recorded pair — an absent
/// pair means the victim carries no rule of the family, so the reach is the raw
/// band.
pub(crate) fn melee_shroud_charge_in(rush_in: f64, state: &State, statics: &[UnitStatic], victim: usize) -> f64 {
    // Army books 3.6.1: a moved unit's shrouding is gone for the round (`UnitStatic::melee_shroud_unmoved`).
    let epoch = statics.get(state.roster.profile[victim]).map_or(0, |u| u.rules_epoch);
    let moved = statics.get(state.roster.profile[victim]).is_some_and(|u| u.melee_shroud_unmoved) && state.act_moved_round[victim] == state.round
        && !crate::buff_grants::enhanced_shadowborn(statics, state, victim, epoch);
    let shroud = crate::sim::live_darkborn(statics, state, victim, epoch).map_or(state.shroud[victim], |s| s.melee);
    match shroud.filter(|_| !moved) {
        None => rush_in,
        Some([pen, floor]) => shrouded_reach(rush_in, pen, floor),
    }
}

/// `BattleSim._corridor_forced_through_plain` battle_sim.gd:1580-1594 — the
/// straight line AND both 4"-offset detours cross difficult ground.
pub fn corridor_forced_through(from: V3, to: V3, probe_r: f64, terrain: &Terrain, rules_epoch: u32) -> bool {
    corridor_forced(from, to, &|a, b| crosses_difficult(a, b, probe_r, terrain, rules_epoch))
}

/// The corridor probe over any terrain class and any board sampler (the recorded `Terrain` or the table's live
/// `terrain_type_at`): the straight line AND both 4"-offset detours cross `class` ground, so the move cannot skirt it.
pub fn corridor_forced_through_at(from: V3, to: V3, probe_r: f64, class: fn(i32) -> bool, type_at: &impl Fn(V3) -> i32) -> bool {
    corridor_forced(from, to, &|a, b| crosses_at(a, b, probe_r, class, type_at))
}

/// The corridor itself, over the way test `crosses`.
fn corridor_forced(from: V3, to: V3, crosses: &impl Fn(V3, V3) -> bool) -> bool {
    if !crosses(from, to) {
        return false;
    }
    // `Vector2(to.x - from.x, to.z - from.z)` — the Variant subtraction is f64,
    // the `Vector2` constructor narrows it back to real_t.
    let dirv: [f32; 2] = [
        (to[0] as f64 - from[0] as f64) as f32,
        (to[2] as f64 - from[2] as f64) as f32,
    ];
    if v2_length(dirv) < 0.001 {
        return false;
    }
    let perp = v2_normalized([-dirv[1], dirv[0]]);
    let mid = geom::mul(geom::add(from, to), 0.5);
    for side in [1.0f64, -1.0] {
        // `perp * (4.0 * INCHES_TO_METERS) * float(side)` — two separate f32
        // scalar multiplies, left to right.
        let scaled = v2_mul(perp, CORRIDOR_DETOUR_IN * INCHES_TO_METERS);
        let off = v2_mul(scaled, side);
        let m2: V3 = [
            (mid[0] as f64 + off[0] as f64) as f32,
            mid[1],
            (mid[2] as f64 + off[1] as f64) as f32,
        ];
        if !crosses(from, m2) && !crosses(m2, to) {
            return false;
        }
    }
    true
}

/// `crosses_difficult` is the recorded-terrain equivalent of
/// `SoloController._path_crosses_terrain` (:6481) for `PathCheck.DIFFICULT`:
/// half-a-cell steps, edge-aware base probe, no terrain seam = never crosses.
/// From `EPOCH_199_MARK_GRANTS` the way is measured whole (`Terrain::way_crosses`).
pub fn crosses_difficult(a: V3, b: V3, radius_m: f64, terrain: &Terrain, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return terrain.way_crosses(a, b, radius_m, is_difficult);
    }
    terrain.is_valid() && crosses_at(a, b, radius_m, is_difficult, &|p| terrain.type_at(p))
}

/// The straight path a->b crosses `class` ground: half-a-cell steps, the base EDGE included (`base_in_terrain_at`;
/// a zero radius reads the centre alone).
pub fn crosses_at(a: V3, b: V3, radius_m: f64, class: fn(i32) -> bool, type_at: &impl Fn(V3) -> i32) -> bool {
    let span = v2_length([
        (b[0] as f64 - a[0] as f64) as f32,
        (b[2] as f64 - a[2] as f64) as f32,
    ]) as f64;
    let cell_m = CELL_IN * INCHES_TO_METERS;
    let steps = ((span / (cell_m * 0.5)).ceil() as i64).max(1);
    for i in 0..=steps {
        if base_in_terrain_at(lerp(a, b, i as f64 / steps as f64), radius_m, class, type_at) {
            return true;
        }
    }
    false
}

/// `Vector3::lerp` — `res.x += weight * (to.x - x)` in real_t; the f64 weight
/// narrows at the call boundary.
#[inline]
fn lerp(a: V3, b: V3, w: f64) -> V3 {
    let w = w as f32;
    [
        a[0] + w * (b[0] - a[0]),
        a[1] + w * (b[1] - a[1]),
        a[2] + w * (b[2] - a[2]),
    ]
}

#[inline]
fn v2_length(a: [f32; 2]) -> f32 {
    (a[0] * a[0] + a[1] * a[1]).sqrt()
}

#[inline]
fn v2_normalized(a: [f32; 2]) -> [f32; 2] {
    let lensq = a[0] * a[0] + a[1] * a[1];
    if lensq == 0.0 {
        return [0.0, 0.0];
    }
    let len = lensq.sqrt();
    [a[0] / len, a[1] / len]
}

#[inline]
fn v2_mul(a: [f32; 2], s: f64) -> [f32; 2] {
    let s = s as f32;
    [a[0] * s, a[1] * s]
}
