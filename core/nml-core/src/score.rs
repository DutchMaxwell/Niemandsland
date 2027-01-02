//! The HAND mission score, ported line by line from
//! the original mission evaluation (`score`, `score_hand`, `objective_p`,
//! `presence`) plus the two
//! `BattleSim` helpers it calls: `control_gap_in` (:277-292) and
//! `can_hold_marker` (:297-302).
//!
//! Operation order matters and is reproduced verbatim: units accumulate in
//! CAPTURE order into two separate sums (`mine`, `theirs`), objectives
//! accumulate in list order into `total`, wounds accumulate in array order.
//!
//! `AiMissionEval.fit_mode` (:324) selects the E4.2 BLEND instead — see
//! `score_with`, whose fitted half lives in `fitted.rs` (NML-1142). `score()`
//! is that call with no net, i.e. `fit_mode == false`.

use crate::acts::{rule_on, PENDING_EPOCH_MISSION_POINTS};
use crate::fitted::{FitMode, Fitted};
use crate::mission::vp_of;
use crate::state::State;
use crate::unit::UnitStatic;
use crate::{CONTROL_EPS, DESTROY_DEFENCE_WEIGHT, DISCOUNT, IN2M, OBJECTIVE_CONTROL_IN};

/// `incoming` (ai_mission_eval.gd:344) — expected reply wounds per unit, indexed
/// by CAPTURE order instead of by key. An empty slice is the GDScript `{}`
/// default: `incoming.get(str(key), 0.0)` reads 0 for every unit.
pub type Incoming<'a> = &'a [f64];

pub const NO_INCOMING: Incoming<'static> = &[];

#[inline]
fn threat_of(incoming: Incoming, i: usize) -> f64 {
    incoming.get(i).copied().unwrap_or(0.0)
}

/// `BattleSim.control_gap_in` battle_sim.gd:277-292 — nearest BASE EDGE gap to
/// the marker in inches, measured HORIZONTALLY (y dropped before the length). A block's bases are its real ones from epoch 279
/// (`regiment::marker_gap_in`).
pub fn control_gap_in(state: &State, i: usize, obj_pos: [f64; 3]) -> f64 {
    if let Some(gap) = crate::regiment::marker_gap_in(state, i, obj_pos, state.command_epoch) {
        return gap;
    }
    let ps = &state.positions[i];
    if ps.is_empty() {
        return f64::INFINITY;
    }
    let radii = &state.radii[i];
    let mut best = f64::INFINITY;
    for (pi, p) in ps.iter().enumerate() {
        let dx = p[0] - obj_pos[0];
        let dz = p[2] - obj_pos[2];
        let d_in = (dx * dx + dz * dz).sqrt() / IN2M;
        let r_in = if pi < radii.len() { radii[pi] / IN2M } else { 0.0 };
        best = best.min(d_in - r_in);
    }
    best
}

/// `BattleSim.can_hold_marker` battle_sim.gd:297-302 — the referee's
/// eligibility set for holding a marker at a round end.
pub fn can_hold_marker(state: &State, i: usize, round_no: i64) -> bool {
    if state.alive[i] <= 0 || state.shaken[i] {
        return false;
    }
    if state.aircraft[i] {
        return false;
    }
    state.ambush_arrived_round[i] != round_no
}

/// One remembered `control_gap_in` answer: the marker's (x, z) and the unit's model (x, z), base radii and real bases (a block's
/// facing, width and depth) it was computed from, bit for bit, plus the gap.
#[derive(Default)]
struct GapEnt {
    obj: [u64; 2],
    xz: Vec<[u64; 2]>,
    radii: Vec<u64>,
    bases: Option<[u64; 3]>,
    gap: f64,
}

thread_local! {
    /// Per unit index, up to `GAP_SLOTS` remembered markers.
    static GAP_MEMO: std::cell::RefCell<Vec<Vec<GapEnt>>> = const { std::cell::RefCell::new(Vec::new()) };
}

const GAP_SLOTS: usize = 8;

/// `control_gap_in(state, i, obj_pos)` remembered across score calls. The gap is a pure function of the marker's (x, z), the
/// unit's model (x, z), its base radii and a block's real bases (y is dropped, `radii` beyond the model count are never read); an entry is reused
/// only when ALL of those equal the stored copy bit for bit, so a hit is the value a fresh call returns whatever state, game
/// or candidate it was computed in. A policy step scores many candidates that differ in one mover: every other unit hits.
/// Units under three models are cheaper to compute than to compare.
pub(crate) fn control_gap_memo(state: &State, i: usize, obj_pos: [f64; 3]) -> f64 {
    let ps = &state.positions[i];
    if ps.len() < 3 {
        return control_gap_in(state, i, obj_pos);
    }
    let radii = &state.radii[i];
    let obj = [obj_pos[0].to_bits(), obj_pos[2].to_bits()];
    let bases = crate::regiment::marker_bases(state, i, state.command_epoch).map(|b| b.map(f64::to_bits));
    GAP_MEMO.with(|g| {
        let mut g = g.borrow_mut();
        if g.len() <= i {
            g.resize_with(i + 1, Vec::new);
        }
        let slots = &mut g[i];
        let same = |e: &GapEnt| {
            e.bases == bases
                && e.xz.len() == ps.len()
                && e.radii.len() == radii.len()
                && e.xz.iter().zip(ps).all(|(a, p)| a[0] == p[0].to_bits() && a[1] == p[2].to_bits())
                && e.radii.iter().zip(radii).all(|(a, r)| *a == r.to_bits())
        };
        let at = slots.iter().position(|e| e.obj == obj);
        if let Some(k) = at {
            if same(&slots[k]) {
                return slots[k].gap;
            }
        }
        let gap = control_gap_in(state, i, obj_pos);
        let k = at.unwrap_or_else(|| {
            if slots.len() >= GAP_SLOTS {
                slots.clear();
            }
            slots.push(GapEnt::default());
            slots.len() - 1
        });
        let e = &mut slots[k];
        e.obj = obj;
        e.xz.clear();
        e.xz.extend(ps.iter().map(|p| [p[0].to_bits(), p[2].to_bits()]));
        e.radii.clear();
        e.radii.extend(radii.iter().map(|r| r.to_bits()));
        (e.bases, e.gap) = (bases, gap);
        gap
    })
}

/// The first and later Rush bands of each unit, read ONCE per score call. `activations_needed` asks `live_bands_of(i)` for every
/// (unit, marker) pair, but the answer depends only on the state and the unit, never on the marker: with 3-6 markers
/// that was 3-6 identical reads per unit (the grant fold walks the unit's mods). The cache lives for ONE score call on
/// ONE immutable state, so a hit is the same value a fresh read returns. `off()` reads through (the `presence` entry
/// point used by feature reconstruction).
pub(crate) struct RushCache(Option<std::cell::RefCell<Vec<[f64; 2]>>>);

impl RushCache {
    fn new(units: usize) -> Self {
        RushCache(Some(std::cell::RefCell::new(vec![[f64::NAN; 2]; units])))
    }

    fn off() -> Self {
        RushCache(None)
    }

    #[inline]
    fn rush(&self, state: &State, statics: &[UnitStatic], i: usize) -> [f64; 2] {
        let read = || {
            let later = crate::sim::live_bands_of(statics, state, i).1;
            let first = crate::sim::marked_move_in(statics, state, i, crate::sim::RUSH).unwrap_or(later);
            [first, later]
        };
        match &self.0 {
            Some(c) => {
                let mut c = c.borrow_mut();
                if c[i][0].is_nan() {
                    c[i] = read();
                }
                c[i]
            }
            None => read(),
        }
    }
}

/// The activation count `presence` needs to put
/// unit `i` inside marker `obj_pos`'s ring, or `None` for every case that
/// function drops to zero before it ever reads the unit's wounds. Extracted
/// VERBATIM out of `presence` — same order, same comparisons, same saturation —
/// so `presence` below is unchanged to the bit and variant 1 can ask the same
/// reachability question without a second, drifting copy of it.
fn activations_needed(
    state: &State, statics: &[UnitStatic], i: usize, obj_pos: [f64; 3], rc: &RushCache,
) -> Option<i64> {
    if state.alive[i] <= 0 {
        return None;
    }
    if state.aircraft[i] {
        return None;
    }
    let rounds_total = state.rounds_total;
    let round_now = state.round;
    let arrived_now = state.ambush_arrived_round[i] == round_now;
    if arrived_now && round_now >= rounds_total {
        return None;
    }
    let d = control_gap_memo(state, i, obj_pos);
    // `float(SoloController.sim_move_bands(su["unit"]).get("rush", 12))`
    // (ai_mission_eval.gd:602) — the LIVE read, which is what `State.bands`
    // carries (io.rs falls back to the profile's copy of the same call when a
    // corpus predates the per-activation stamp). Reading the profile directly
    // would answer 12" for a unit that picked up a `Slow` aura mid-game.
    // evmove — and the granted solo family's delta rides the same read
    // (`sim::live_bands_of`, quiet): a Slow/Fast grant moves the reach.
    let [first, rush] = rc.rush(state, statics, i);
    // An empty position array gives d = INF; the cast then saturates at i64::MAX
    // and `needed > moves_left` drops the unit — the same answer GDScript's
    // int(ceil(INF)) path produces.
    let mut needed: i64 = 0;
    if d > OBJECTIVE_CONTROL_IN + CONTROL_EPS {
        let distance = d - OBJECTIVE_CONTROL_IN;
        needed = if first == rush {
            (distance / rush.max(1.0)).ceil() as i64
        } else {
            // Count the shortened first Rush once. Later moves have their usual reach.
            1_i64.saturating_add(((distance - first).max(0.0) / rush.max(1.0)).ceil() as i64)
        };
    }
    if arrived_now {
        needed = needed.max(1);
    }
    if state.shaken[i] {
        needed += 1;
    }
    let moves_left = rounds_total - round_now + if state.activated[i] { 0 } else { 1 };
    if needed > moves_left {
        return None;
    }
    Some(needed)
}

/// afpoints P1 — one unit's hold strength: its remaining wounds, or (with
/// `by_points`) its Army Forge cost times the remaining-wounds fraction
/// (`cost * remaining / max`). `UnitStatic.cost`/`wounds_max` come from the
/// army list; empty statics or a woundless unit fall back to the raw reading.
fn unit_strength(state: &State, statics: &[UnitStatic], i: usize, by_points: bool) -> f64 {
    let mut strength = 0.0f64;
    for w in &state.wounds[i] {
        strength += *w as f64;
    }
    if !by_points {
        return strength;
    }
    let max: i64 = statics.get(i).map_or(0, |s| s.wounds_max.iter().sum());
    if max > 0 {
        statics[i].cost as f64 * strength / max as f64
    } else {
        strength
    }
}

/// `presence` — one unit's projected
/// hold strength at one marker, discounted per future activation still needed.
pub fn presence(
    state: &State, statics: &[UnitStatic], i: usize, obj_pos: [f64; 3], threat: f64,
) -> f64 {
    presence_weighted(state, statics, i, obj_pos, threat, false, &RushCache::off())
}

/// `presence` with the strength term switchable — afpoints P1's
/// `strength_by_points` arm reads it with `by_points = true`.
// The strength switch (`by_points`) travels as an argument next to the other eval inputs.
#[allow(clippy::too_many_arguments)]
fn presence_weighted(
    state: &State, statics: &[UnitStatic], i: usize, obj_pos: [f64; 3], threat: f64,
    by_points: bool, rc: &RushCache,
) -> f64 {
    let Some(needed) = activations_needed(state, statics, i, obj_pos, rc) else {
        return 0.0;
    };
    (unit_strength(state, statics, i, by_points) - threat).max(0.0) * DISCOUNT.powf(needed as f64)
}

/// `AiMissionEval._objective_p` ai_mission_eval.gd:415-431 — the soft control
/// ratio at one marker; an unreachable marker keeps its owner (seize rule).
/// `carry_term` = the C7 carrier branch; only `eval_variant = 2` turns it off.
// 8 arguments: the per-call Rush cache rides the same list as the other eval inputs (a parameter struct here would touch every variant arm).
#[allow(clippy::too_many_arguments)]
fn objective_p(
    state: &State, statics: &[UnitStatic], obj_index: usize, player: i64, incoming: Incoming,
    carry_term: bool, by_points: bool, rc: &RushCache,
) -> f64 {
    let obj = state.objectives[obj_index];
    if let Some(marker) = state.markers_meta.get(obj_index).filter(|_| carry_term) {
        if marker.carry && marker.carried_by >= 0 {
            let carrier = marker.carried_by as usize;
            if carrier < state.units() {
                let strength: f64 = state.wounds[carrier].iter().map(|&w| w as f64).sum();
                let holds = if state.alive[carrier] > 0 && !state.shaken[carrier] && strength > 0.0 {
                    ((strength - threat_of(incoming, carrier)) / strength).clamp(0.0, 1.0)
                } else { 0.0 };
                return if state.player[carrier] == player { holds } else { 1.0 - holds };
            }
        }
    }
    let mut mine = 0.0f64;
    let mut theirs = 0.0f64;
    for i in 0..state.units() {
        let p = presence_weighted(state, statics, i, obj.pos, threat_of(incoming, i), by_points, rc);
        if state.player[i] == player {
            mine += p;
        } else {
            theirs += p;
        }
    }
    if mine + theirs <= 0.0 {
        return if obj.owner == 0 {
            0.5
        } else if obj.owner == player {
            1.0
        } else {
            0.0
        };
    }
    mine / (mine + theirs)
}

/// D13 / plan D2-2: the table the role terms measure on, inches. The state carries no table, so the eval reads the
/// scored side's rules book default board (`Book::default_board_in`: 72 x 48 for gf/aof/aofr, 48 x 48 for gff/aofs).
fn role_table_in(state: &State, player: i64) -> [f64; 2] {
    let unit = (0..state.player.len()).find(|&u| state.player[u] == player).unwrap_or(0);
    state.book(unit).default_board_in
}
/// D13: the share of the score the role term carries; the rest is the reserve-aware control mean.
const ROLE_TERM_WEIGHT: f64 = 0.5;

/// D12c: what stepping on an unknown marker may cost the attacker, in value units — the trap's
/// D6+1 hits, spread over the `n` hidden markers (each is the trap with probability 1/n).
const TRAP_COST: f64 = 0.1;

/// D13: a unit still in reserve projects `strength x DISCOUNT x rounds_left / rounds_total` of
/// future presence at every marker (it arrives next round and holds from then on).
fn reserve_presence(state: &State, i: usize) -> f64 {
    if !state.dormant[i] {
        return 0.0;
    }
    let strength: f64 = state.dormant_wounds[i].iter().map(|&w| w as f64).sum();
    let left = (state.rounds_total - state.round).max(0) as f64;
    strength * DISCOUNT * left / (state.rounds_total.max(1) as f64)
}

/// D13: `objective_p` with the reserves counted — twin of `AiMissionEval._objective_p_roles`.
// The strength switch (`by_points`) travels as an argument next to the other eval inputs.
#[allow(clippy::too_many_arguments)]
fn objective_p_roles(
    state: &State, statics: &[UnitStatic], i: usize, player: i64, incoming: Incoming,
    by_points: bool, rc: &RushCache,
) -> f64 {
    if state.markers_meta.get(i).is_some_and(|m| m.carry && m.carried_by >= 0) {
        return objective_p(state, statics, i, player, incoming, true, by_points, rc);
    }
    let obj = state.objectives[i];
    let (mut mine, mut theirs) = (0.0f64, 0.0f64);
    for u in 0..state.units() {
        let p = presence_weighted(state, statics, u, obj.pos, threat_of(incoming, u), by_points, rc)
            + reserve_presence(state, u);
        if state.player[u] == player { mine += p } else { theirs += p }
    }
    if mine + theirs <= 0.0 {
        return if obj.owner == 0 { 0.5 } else if obj.owner == player { 1.0 } else { 0.0 };
    }
    mine / (mine + theirs)
}

/// D13: the role term. `escort`: the DEFENDER's value is `1 - dist(marker, target edge) / depth`
/// (the target edge is opposite `deploy_edge`), the attacker's the mirror. `extract`: the ATTACKER's
/// value is `1 - dist(relic, nearest edge) / half depth` (the relic = the `secret: relic` marker,
/// else every live marker; the best one counts), the defender's the mirror. Carried markers are
/// measured at the carrier's base edge (R11a). `None` = not a role mission.
pub(crate) fn role_term(state: &State, player: i64) -> Option<f64> {
    let att = state.attacker;
    if (att != 1 && att != 2) || !matches!(&*state.scoring, "escort" | "extract") {
        return None;
    }
    let [table_w_in, table_d_in] = role_table_in(state, player);
    let live: Vec<([f64; 2], [f64; 2], bool)> = (0..state.markers_meta.len())
        .filter_map(|i| {
            let (p, r) = crate::mission::marker_point_in(state, i)?;
            Some((p, r, state.markers_meta[i].secret.as_deref() == Some("relic")))
        })
        .collect();
    let attacker_side = player == att;
    if &*state.scoring == "escort" {
        let edge = state.markers_meta.iter().find(|m| m.mobile).map_or(0, |m| m.deploy_edge);
        if edge == 0 {
            return Some(0.5);
        }
        let axis = crate::mission::vip_axis(edge);
        let span = [table_w_in, table_d_in][axis];
        let target = -(edge.signum() as f64);
        let defender_value = live
            .iter()
            .map(|(p, r, _)| (1.0 - (span / 2.0 - target * p[axis] - r[axis]) / span).clamp(0.0, 1.0))
            .fold(0.0f64, f64::max);
        return Some(if attacker_side { 1.0 - defender_value } else { defender_value });
    }
    let value_at = |p: &[f64; 2], r: [f64; 2]| {
        let gap = (table_w_in / 2.0 - p[0].abs() - r[0]).min(table_d_in / 2.0 - p[1].abs() - r[1]);
        (1.0 - gap / (table_d_in / 2.0)).clamp(0.0, 1.0)
    };
    let any_relic = live.iter().any(|m| m.2);
    // R9a fog: the attacker cannot tell the hidden markers apart, so while no relic is known each is
    // the relic with probability 1/n (the MEAN value) and the trap with probability 1/n (TRAP_COST/n).
    let hidden: Vec<f64> = (0..state.markers_meta.len())
        .filter(|&i| state.markers_meta[i].secret_hidden && !state.markers_meta[i].destroyed)
        .filter_map(|i| crate::mission::marker_point_in(state, i).map(|(p, r)| value_at(&p, r)))
        .collect();
    let attacker_value = if attacker_side && !any_relic && !hidden.is_empty() {
        let n = hidden.len() as f64;
        (hidden.iter().sum::<f64>() / n - TRAP_COST / n).clamp(0.0, 1.0)
    } else {
        live.iter().filter(|m| m.2 || !any_relic).map(|(p, r, _)| value_at(p, *r)).fold(0.0f64, f64::max)
    };
    Some(if attacker_side { attacker_value } else { 1.0 - attacker_value })
}

/// `AiMissionEval._is_destroy_mission` ai_mission_eval.gd:413-416.
fn is_destroy_mission(state: &State) -> bool {
    if &*state.scoring == "sabotage" {
        return true;
    }
    state
        .vp_flavour
        .as_deref()
        .and_then(|v| v.get("mode"))
        .and_then(|v| v.as_str())
        .map(|m| m == "demolition")
        .unwrap_or(false)
}

/// `score_hand` computes the hand-written mission score.
pub fn score_hand(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming,
) -> f64 {
    score_hand_carry(state, statics, player, incoming, true, false)
}

/// `score_hand` with the C7 carry term switchable — `eval_variant = 2` (wave C
/// G-AB, plan amendment C9-gate) is `carry_term = false`: a carried marker is
/// priced by presence like any other, the hand eval exactly as before C7.
fn score_hand_carry(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, carry_term: bool,
    by_points: bool,
) -> f64 {
    if state.objectives.is_empty() {
        return 0.5;
    }
    let rc = &RushCache::new(state.units());
    if !state.markers_meta.is_empty() && is_destroy_mission(state) {
        // NML-1010 W3b: destroy missions score my grip on THEIR marker minus
        // their grip on MINE, destroyed states locked at 1/0.
        let mut att = 0.0f64;
        let mut deff = 0.0f64;
        for i in 0..state.objectives.len().min(state.markers_meta.len()) {
            let meta = &state.markers_meta[i];
            let ob = meta.owned_by;
            if ob == 0 {
                continue;
            }
            if meta.destroyed {
                if ob == player {
                    deff = 1.0;
                } else {
                    att = 1.0;
                }
                continue;
            }
            let pctrl = objective_p(state, statics, i, player, incoming, carry_term, by_points, rc);
            if ob == player {
                deff = 1.0 - pctrl;
            } else {
                att = pctrl;
            }
        }
        return (0.5 + 0.5 * (att - DESTROY_DEFENCE_WEIGHT * deff)).clamp(0.0, 1.0);
    }
    if let Some(role) = role_term(state, player) {
        let n = state.objectives.len() as f64;
        let control: f64 = (0..state.objectives.len())
            .map(|i| objective_p_roles(state, statics, i, player, incoming, by_points, rc))
            .sum::<f64>() / n;
        return ROLE_TERM_WEIGHT * role + (1.0 - ROLE_TERM_WEIGHT) * control;
    }
    let mut total = 0.0f64;
    for i in 0..state.objectives.len() {
        total += objective_p(state, statics, i, player, incoming, carry_term, by_points, rc);
    }
    total / state.objectives.len() as f64
}

/// `AiMissionEval.score` ai_mission_eval.gd:344-354 with `fit_mode == false`.
/// The doctrine arm — an EMPTY statics slice keeps its signature, and the
/// helper's `.get` guard reads the static band there: the synth states carry
/// no buffs, so nothing could fold anyway.
pub fn score(state: &State, player: i64, incoming: Incoming) -> f64 {
    score_hand(state, &[], player, incoming)
}

/// Variant 1's per-unit half — the probability that unit `i` is one of the
/// bodies the REFEREE finds inside marker `obj_pos`'s ring at the deciding
/// round end. `activations_needed` is `presence`'s own reachability, so
/// `can_hold_marker`'s shaken refusal (`battle_sim.gd:297-302`) falls out
/// without a second rule: shaken already costs one activation, and a shaken
/// unit that has spent its activation in the final round has `moves_left = 0`,
/// so the `needed > moves_left` drop answers `None`. `survive` is the same
/// `incoming` reply threat `presence` subtracts, read as "will any model of
/// this unit still be standing" instead of "how much strength is left".
fn hold_p(
    state: &State, statics: &[UnitStatic], i: usize, obj_pos: [f64; 3], threat: f64, rc: &RushCache,
) -> f64 {
    let Some(needed) = activations_needed(state, statics, i, obj_pos, rc) else {
        return 0.0;
    };
    let mut strength = 0.0f64;
    for w in &state.wounds[i] {
        strength += *w as f64;
    }
    if strength <= 0.0 {
        return 0.0;
    }
    let survive = (((strength - threat).max(0.0)) / strength).min(1.0);
    survive * DISCOUNT.powf(needed as f64)
}

/// Variant 1's per-marker half — `mission::playout_seize` (mission.rs:41-69) in
/// EXPECTATION. That function reads the SET of sides inside the ring, never the
/// count of bodies: one side alone seizes, both sides make the marker NEUTRAL
/// (worth nothing to either), nobody leaves the current owner in place. With
/// `A`/`B` the chance each side puts at least one eligible unit in the ring,
/// the referee's three outcomes are `A(1-B)`, `B(1-A)` and `(1-A)(1-B)`, and
/// the contested mass `A*B` is priced at zero — its honest value in a marker
/// COUNT difference. `A(1-B) - B(1-A)` collapses to `A - B`, which is why mass
/// cancels here exactly the way `mission_winner` (mission.rs:247-257) cancels
/// it. Same [0, 1] scale as `objective_p`, 0.5 = level.
/// The absence product of `player` and of the other side at one marker.
fn absence_products(
    state: &State, statics: &[UnitStatic], obj_index: usize, player: i64, incoming: Incoming, rc: &RushCache,
) -> (f64, f64) {
    let obj = state.objectives[obj_index];
    let mut mine_absent = 1.0f64;
    let mut theirs_absent = 1.0f64;
    for i in 0..state.units() {
        let q = hold_p(state, statics, i, obj.pos, threat_of(incoming, i), rc).clamp(0.0, 1.0);
        if state.player[i] == player {
            mine_absent *= 1.0 - q;
        } else {
            theirs_absent *= 1.0 - q;
        }
    }
    (mine_absent, theirs_absent)
}

fn objective_own(
    state: &State, statics: &[UnitStatic], obj_index: usize, player: i64, incoming: Incoming, rc: &RushCache,
) -> f64 {
    let obj = state.objectives[obj_index];
    let (mine_absent, theirs_absent) = absence_products(state, statics, obj_index, player, incoming, rc);
    let a = 1.0 - mine_absent;
    let b = 1.0 - theirs_absent;
    let keep = if obj.owner == 0 {
        0.0
    } else if obj.owner == player {
        1.0
    } else {
        -1.0
    };
    (0.5 + 0.5 * ((a - b) + mine_absent * theirs_absent * keep)).clamp(0.0, 1.0)
}

/// `eval_variant = 4` (aifix A3) COMPOSES with variant 3: a plain `round_vp`
/// mission keeps the VP-aware leaf whole (its `objective_own` already carries
/// the held-marker `keep` term), every state variant 3 hands back to the hand
/// eval gets the held-marker rule below instead.
fn score_hand_vp_hold(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, by_points: bool,
) -> f64 {
    if !state.objectives.is_empty()
        && &*state.scoring == "round_vp"
        && (!is_destroy_mission(state)
            || rule_on(state.command_epoch, PENDING_EPOCH_MISSION_POINTS))
    {
        return score_hand_vp(state, statics, player, incoming, by_points);
    }
    score_hand_hold(state, statics, player, incoming, by_points)
}

/// The hand eval with a held marker that stays
/// held until contested (GF v3.5.1 p.6: markers stay under the player's control
/// even if the unit moves away). `objective_p` reads `owner` only when nobody
/// can reach, so a marker I stand on drops below 0.5 the moment an enemy mob
/// could walk there. Here the owner's side keeps at least half of it, and the
/// other side's owner at most half; presence only moves it past 0.5 for the
/// side that out-weighs the owner. Destroy and role missions are handed back
/// to variant 0 whole.
fn score_hand_hold(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, by_points: bool,
) -> f64 {
    if state.objectives.is_empty()
        || (!state.markers_meta.is_empty() && is_destroy_mission(state))
        || role_term(state, player).is_some()
    {
        return score_hand_carry(state, statics, player, incoming, true, by_points);
    }
    let rc = &RushCache::new(state.units());
    let total: f64 = (0..state.objectives.len())
        .map(|i| hold_owner_p(state, objective_p(state, statics, i, player, incoming, true, by_points, rc), i, player))
        .sum();
    total / state.objectives.len() as f64
}

/// Variant 4's per-marker rule: the owner keeps at least half until contested.
fn hold_owner_p(state: &State, share: f64, obj_index: usize, player: i64) -> f64 {
    let carried = state.markers_meta.get(obj_index).is_some_and(|m| m.carry && m.carried_by >= 0);
    match state.objectives[obj_index].owner {
        _ if carried => share,
        0 => share,
        o if o == player => share.max(0.5),
        _ => share.min(0.5),
    }
}

/// `eval_variant = 1` (ledger row 7) — the marker term the REFEREE would book,
/// blended into the frozen mean share by how much game is left. `w` rises from
/// `1/rounds_total` at the opening round to 1.0 at the round that decides the
/// game, so the search keeps `objective_p`'s continuous gradient early and is
/// priced by `playout_seize`'s own verdict where it counts. The destroy /
/// sabotage branch is NOT this rung's business and is handed back to variant 0
/// whole.
fn score_hand_majority(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, by_points: bool,
) -> f64 {
    if state.objectives.is_empty() {
        return 0.5;
    }
    if !state.markers_meta.is_empty() && is_destroy_mission(state) {
        return score_hand_carry(state, statics, player, incoming, true, by_points);
    }
    let total_rounds = state.rounds_total.max(1) as f64;
    let left = (state.rounds_total - state.round).max(0) as f64;
    let w = (1.0 - left / total_rounds).clamp(0.0, 1.0);
    let rc = &RushCache::new(state.units());
    let mut total = 0.0f64;
    for i in 0..state.objectives.len() {
        let share = objective_p(state, statics, i, player, incoming, true, by_points, rc);
        let own = objective_own(state, statics, i, player, incoming, rc);
        total += (1.0 - w) * share + w * own;
    }
    total / state.objectives.len() as f64
}

/// The sum of the round numbers still to come and the current round's number (0 past the last round).
fn remaining_round_weight(state: &State) -> (f64, f64) {
    let first = state.round;
    let last = state.rounds_total;
    if first > last {
        return (0.0, 0.0);
    }
    let count = last - first + 1;
    (((first + last) * count / 2) as f64, first as f64)
}

/// Demolition at epoch 269: each standing marker yields for its owner with the
/// chance the other side leaves it standing, and pays the coming round's
/// number as bounty when that side takes it.
fn score_hand_vp_demolition_269(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming,
) -> f64 {
    let vp = vp_of(state.vp.as_deref());
    let banked = (if player == 1 { vp[0] - vp[1] } else { vp[1] - vp[0] }) as f64;
    let (weight_sum, coming) = remaining_round_weight(state);
    let rc = &RushCache::new(state.units());
    let memo = state.vp_memo.as_deref();
    let paid = |side: i64| {
        let key = format!("demolition_enemy_paid_{side}");
        memo.and_then(|m| m.get(key.as_str())).and_then(|v| v.as_bool()).unwrap_or(false)
    };
    let mut yield_sum = 0.0f64;
    let mut bounty_sum = 0.0f64;
    // Demolition has one marker per side by the book; two markers of one side are not a rules case.
    for i in 0..state.objectives.len().min(state.markers_meta.len()) {
        let meta = &state.markers_meta[i];
        let owner = meta.owned_by;
        if owner != 1 && owner != 2 {
            continue;
        }
        let enemy_side = 3 - owner;
        if meta.destroyed {
            if !paid(enemy_side) {
                if enemy_side == player {
                    bounty_sum += coming;
                } else {
                    bounty_sum -= coming;
                }
            }
            continue;
        }
        let (att_absent, def_absent) = absence_products(state, statics, i, enemy_side, incoming, rc);
        let p = (1.0 - att_absent) * def_absent;
        if owner == player {
            yield_sum += (1.0 - p) * weight_sum;
            bounty_sum -= p * coming;
        } else {
            yield_sum -= (1.0 - p) * weight_sum;
            bounty_sum += p * coming;
        }
    }
    let denom = (weight_sum + coming + banked.abs()).max(1.0);
    0.5 + 0.5 * ((banked + yield_sum + bounty_sum) / denom).clamp(-1.0, 1.0)
}

/// `eval_variant = 3` (mission-play lane, step 2; DESIGN_missions §8) — the
/// currency the `round_vp` referee books, in EXPECTATION: the VP already
/// banked (`state.vp`, the ledger the table's round end `round::end_round`
/// books; the rollout no longer writes it) plus the rounds still to be scored
/// times each marker's expected
/// yield (`2 * objective_own - 1`, the referee's three-way seize). Below
/// `PENDING_EPOCH_MISSION_POINTS` the old count stays: `left` counts the
/// rounds the referee has NOT booked yet (a booked round end arrives with every
/// unit activated and its round already in the ledger, a mid-round leaf still
/// has this round to score), the majority bonus the flavour pays is added, and
/// everything that is not a plain `round_vp` mission — END scoring, sabotage,
/// the demolition flavour, no markers — is handed back to variant 0 whole.
/// From that epoch the printed 3.6.1 pricing weighs the current and every
/// remaining round by its own number (no booking inference: the shipped
/// rollout books nothing before the leaf), drops the majority term, pays first
/// seize the current round's number once, prices Demolition's standing markers
/// by the chance the other side takes them, and adds |banked| to the divisor so
/// the clamp never flattens a leaf.
fn score_hand_vp(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, by_points: bool,
) -> f64 {
    let modern = rule_on(state.command_epoch, PENDING_EPOCH_MISSION_POINTS);
    if state.objectives.is_empty()
        || &*state.scoring != "round_vp"
        || (is_destroy_mission(state) && !modern)
    {
        return score_hand_carry(state, statics, player, incoming, true, by_points);
    }
    if modern && is_destroy_mission(state) {
        return score_hand_vp_demolition_269(state, statics, player, incoming);
    }
    let n = state.objectives.len() as f64;
    let vp = vp_of(state.vp.as_deref());
    let banked = (if player == 1 { vp[0] - vp[1] } else { vp[1] - vp[0] }) as f64;
    let rc = &RushCache::new(state.units());
    let mut sum = 0.0f64;
    for i in 0..state.objectives.len() {
        sum += 2.0 * objective_own(state, statics, i, player, incoming, rc) - 1.0;
    }
    let lead = (sum / n).clamp(-1.0, 1.0);
    let flavour = state.vp_flavour.as_deref();
    let first_seize =
        flavour.and_then(|v| v.get("first_seize")).and_then(|v| v.as_bool()).unwrap_or(false);
    let claimed = state
        .vp_memo
        .as_deref()
        .and_then(|m| m.get("first_seizer"))
        .and_then(|v| v.as_f64())
        .unwrap_or(0.0);
    if modern {
        let (weight_sum, coming) = remaining_round_weight(state);
        let (bounty, bounty_max) = if first_seize && claimed == 0.0 {
            (lead * coming, coming)
        } else {
            (0.0, 0.0)
        };
        let denom = (n * weight_sum + bounty_max + banked.abs()).max(1.0);
        return 0.5 + 0.5 * ((banked + weight_sum * sum + bounty) / denom).clamp(-1.0, 1.0);
    }
    let open = (0..state.units()).any(|i| state.alive[i] > 0 && !state.activated[i]);
    let left = ((state.rounds_total - state.round).max(0) + i64::from(open)) as f64;
    let majority = flavour.and_then(|v| v.get("majority")).and_then(|v| v.as_str()).unwrap_or("end");
    let (bonus, bonus_max) = match majority {
        "round" => (left * lead, left),
        "end" => (lead, 1.0),
        _ => (0.0, 0.0),
    };
    let (bounty, bounty_max) = if first_seize && claimed == 0.0 { (lead, 1.0) } else { (0.0, 0.0) };
    let denom = (n * left + bonus_max + bounty_max).max(1.0);
    0.5 + 0.5 * ((banked + left * sum + bonus + bounty) / denom).clamp(-1.0, 1.0)
}

/// The evolved-hand-eval registry (NML-1073 evolved-eval lane, step 2). Every
/// call site keeps calling `score_hand`/`score_with` at variant 0 unchanged;
/// only `Rollout::blend_score` reads `Knobs::eval_variant` and comes through
/// here. Arm 1 (ledger row 7) is the marker term above, arm 2 the wave-C
/// no-carry ablation, arm 3 the `round_vp` currency; every value past the
/// registered arms is refused by `acts::read_act_header` before a header is
/// ever played, so the fallback arm is an invariant, not a live path.
pub fn score_hand_variant(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, eval_variant: i64,
) -> f64 {
    score_hand_variant_pts(state, statics, player, incoming, eval_variant, false)
}

/// `score_hand_variant` with the points weighting (`strength_by_points`)
/// COMPOSED onto whichever arm 0-4 is selected: `by_points` swaps the unit
/// strength inside the presence term for the Army Forge cost, nothing else.
/// Arms 1 and 3 price the marker by `hold_p` (reach, not strength), so only
/// their hand-eval fallbacks and arm 1's share half move. `by_points = false`
/// is the frozen path bit for bit. Arm 5 stays as an internal alias for
/// (arm 0, `by_points = true`); no header can reach it.
pub fn score_hand_variant_pts(
    state: &State, statics: &[UnitStatic], player: i64, incoming: Incoming, eval_variant: i64,
    by_points: bool,
) -> f64 {
    match eval_variant {
        0 => score_hand_carry(state, statics, player, incoming, true, by_points),
        1 => score_hand_majority(state, statics, player, incoming, by_points),
        2 => score_hand_carry(state, statics, player, incoming, false, by_points),
        3 => score_hand_vp(state, statics, player, incoming, by_points),
        4 => score_hand_vp_hold(state, statics, player, incoming, by_points),
        5 => score_hand_carry(state, statics, player, incoming, true, true),
        other => unreachable!("eval_variant {other}: read_act_header should have refused this"),
    }
}

/// NML-1158a — the RESIDUAL combination, the one scale definition in the crate:
/// the net's sigmoid `p` ships as `(delta + 1) / 2` where `delta` is the
/// trained residual `outcome - f(hand)` on the [0, 1] hand scale, so `delta =
/// 2*p - 1` (neutral at 0.5) and the played score is `hand + delta`, clamped
/// back into the hand eval's range. `p_scaled` is the net's answer times the
/// red-proof `scale` (`score_fit` returns exactly that), hence `scale*(2p-1) =
/// 2*p_scaled - scale` — the scale multiplies the DELTA here (in Blend it
/// multiplies the net's probability; `scale = 0` is pure hand in both). The
/// trainer's base is THIS crate's own `score()` on the state passed to
/// `score_with` — the corpus `value` field is the same hand eval, and `f` is
/// only its calibration onto the outcome scale — so the rolled-forward
/// arrival gap is absorbed by the residual itself. A residual can un-lock the
/// destroy branch's locked 1/0 scores; that is its job.
fn combine_residual(hand: f64, p_scaled: f64, scale: f64) -> f64 {
    (hand + 2.0 * p_scaled - scale).clamp(0.0, 1.0)
}

/// `AiMissionEval.score` ai_mission_eval.gd:344-354 in FULL (NML-1142): with a
/// net, the E4.2 blend `(1 - fb) * hand + fb * fit`; NML-1158a adds the
/// RESIDUAL mode, `hand + delta` (see `combine_residual`) — the net can only
/// add what the hand eval misses. Without a net, the hand eval alone.
/// `fit == None` IS `fit_mode == false` — the caller decides, because the
/// GDScript's `fit_mode` is a per-activation static and the net is not.
pub fn score_with(
    state: &State,
    statics: &[UnitStatic],
    player: i64,
    incoming: Incoming,
    fit: Option<&Fitted>,
) -> f64 {
    score_with_variant(state, statics, player, incoming, fit, 0, false)
}

/// `score_with` at an explicit `eval_variant` — the evolved-eval lane's other
/// read site (`Rollout::blend_score`). Every other caller keeps calling
/// `score_with` above, unchanged, so this function existing moves nothing
/// until something passes a nonzero variant.
// The strength switch (`by_points`) travels as an argument next to the other eval inputs.
#[allow(clippy::too_many_arguments)]
pub fn score_with_variant(
    state: &State,
    statics: &[UnitStatic],
    player: i64,
    incoming: Incoming,
    fit: Option<&Fitted>,
    eval_variant: i64,
    by_points: bool,
) -> f64 {
    let Some(fit) = fit else {
        return score_hand_variant_pts(state, statics, player, incoming, eval_variant, by_points);
    };
    match fit.mode {
        FitMode::Residual => combine_residual(
            score_hand_variant_pts(state, statics, player, incoming, eval_variant, by_points),
            fit.score_fit(state, statics, player, incoming),
            fit.scale,
        ),
        FitMode::Blend => {
            let fb = fit.blend;
            (1.0 - fb) * score_hand_variant_pts(state, statics, player, incoming, eval_variant, by_points)
                + fb * fit.score_fit(state, statics, player, incoming)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{combine_residual, score_hand, score_hand_variant, NO_INCOMING};
    use crate::acts::read_act_header;
    use crate::io::state_from_json;
    use crate::rules::Registries;
    use crate::state::ProfileCache;
    use crate::unit::UnitStatic;

    /// The tiny test net's constant answer (`test_fitted.py::FIT`, the
    /// sigmoid(2) any state with a living own unit scores) — the arithmetic
    /// the Python-side divergence gate rides on.
    const FIT: f64 = 0.880_797_077_977_882_3;

    /// The evolved-eval seam's RED proof — variant 0 is exactly `score_hand`,
    /// nothing routed through the seam. One unit, no objectives, so
    /// `score_hand` takes its trivial 0.5 branch (io.rs's own tests build the
    /// identical minimal fixture): the point here is the DISPATCH, not the
    /// arithmetic.
    #[test]
    fn variant_0_is_exactly_score_hand() {
        const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
          "p1_0_a":{"unit_id":"p1_0_a","name":"A","quality":4,"defense":3,"tough":3,
            "wounds_max":[3],"model_count":1,"caster_value":0,"base_radius":0.016,
            "game_system":"gf","faction_folder":"robot_legions","special_rules":[],
            "item_grants":[],"attached_hero_rules":[],
            "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
        const PLAIN: &str = r#"{"round":1,"rounds_total":4,"scoring":"end",
          "units":{"p1_0_a":{"player":1,"alive":1,"wounds":[3],"radii":[0.016],
            "positions":[[0.0,0.0,0.0]],"in_cover":false,"shaken":false,
            "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
            "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
            "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
            "bands":{"advance":6.0,"rush":12.0}}}}"#;
        let header = read_act_header(HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let state = state_from_json(PLAIN, &mut cache, &mut roster).expect("state");
        let direct = score_hand(&state, &[], 1, NO_INCOMING);
        let via_seam = score_hand_variant(&state, &[], 1, NO_INCOMING, 0);
        assert_eq!(direct, via_seam, "variant 0 must be byte-identical to the direct call");
        assert_eq!(direct, 0.5, "no objectives -> score_hand's trivial branch");
    }

    /// afpoints step 1 — the Army Forge points cost rides the profile into the
    /// `UnitStatic` closure, the value the `strength_by_points` eval arm reads.
    /// RED before the plumb: `UnitStatic` had no `cost` at all.
    #[test]
    fn the_profile_cost_reaches_unit_static() {
        const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
          "p1_0_a":{"unit_id":"p1_0_a","name":"A","quality":4,"defense":3,"tough":3,
            "cost":123,"wounds_max":[3],"model_count":1,"caster_value":0,"base_radius":0.016,
            "game_system":"gf","faction_folder":"robot_legions","special_rules":[],
            "item_grants":[],"attached_hero_rules":[],
            "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
        let header = read_act_header(HEADER).expect("header");
        let mut reg = Registries::default();
        let statics: Vec<UnitStatic> =
            header.profiles.list.iter().map(|p| UnitStatic::build(&mut reg, p)).collect();
        assert_eq!(statics[0].cost, 123, "the list cost reaches UnitStatic.cost");
    }

    /// afpoints P1 RED — the audit's sisters/tank fixture: ten one-wound levy
    /// models (100 pts) against one Tough(9) tank (600 pts). Raw wounds give
    /// the levy 10/(10+9) = 0.53; arm 5 prices the army-list cost instead.
    #[test]
    fn strength_by_points_weighs_the_tank_over_the_levy() {
        let mut st = marker_state(
            &[U("p1_0_a", 1, 0.0, 1, false, false), U("p2_0_a", 2, 0.0, 9, false, false)],
            0, 4,
        );
        st.wounds[0] = vec![1; 10];
        let statics = [
            UnitStatic { cost: 100, wounds_max: vec![1; 10], ..Default::default() },
            UnitStatic { cost: 600, wounds_max: vec![9], ..Default::default() },
        ];
        let raw = score_hand_variant(&st, &statics, 1, NO_INCOMING, 0);
        let pts = score_hand_variant(&st, &statics, 1, NO_INCOMING, 5);
        assert!((raw - 10.0 / 19.0).abs() < 1e-9, "raw wounds share, got {raw}");
        assert!(pts < raw, "the 600-pt tank must outweigh 100 pts of levy: {pts} vs {raw}");
        assert!((pts - 100.0 / 700.0).abs() < 1e-9, "points share, got {pts}");
    }

    /// S02 helper: one arm with the points weighting composed on top.
    fn at(st: &crate::state::State, statics: &[UnitStatic], var: i64, pts: bool) -> f64 {
        super::score_hand_variant_pts(st, statics, 1, NO_INCOMING, var, pts)
    }

    /// S02 fixture: my weak unit (cost 100) on a marker I hold, a strong enemy (cost 600) in reach.
    fn held_fixture() -> (crate::state::State, [UnitStatic; 2]) {
        let mut st = vp_state(
            &[U("p1_0_a", 1, 0.0, 1, false, false), U("p2_0_a", 2, 0.3, 6, false, false)],
            &[0.0], 2, "end", "{}", [0, 0],
        );
        st.objectives[0].owner = 1;
        let statics = [
            UnitStatic { cost: 100, wounds_max: vec![1], ..Default::default() },
            UnitStatic { cost: 600, wounds_max: vec![6], ..Default::default() },
        ];
        (st, statics)
    }

    /// S02 (a)+(b): points OFF is the frozen path for arms 0-4; points ON + arm 0 is today's arm 5.
    #[test]
    fn points_compose_identity_off_and_arm_0() {
        let (st, statics) = held_fixture();
        assert_eq!(at(&st, &statics, 0, false), score_hand(&st, &statics, 1, NO_INCOMING));
        assert_eq!(at(&st, &statics, 2, false), super::score_hand_carry(&st, &statics, 1, NO_INCOMING, false, false));
        assert_eq!(at(&st, &statics, 3, false), super::score_hand_vp(&st, &statics, 1, NO_INCOMING, false));
        assert_eq!(at(&st, &statics, 4, false), super::score_hand_vp_hold(&st, &statics, 1, NO_INCOMING, false));
        assert_eq!(at(&st, &statics, 1, false), super::score_hand_majority(&st, &statics, 1, NO_INCOMING, false));
        assert_eq!(
            at(&st, &statics, 0, true),
            super::score_hand_carry(&st, &statics, 1, NO_INCOMING, true, true),
            "points ON + arm 0 is the old arm 5"
        );
    }

    /// S02 (c) RED: points ON must keep arm 4's held-marker rule, not collapse to arm 0.
    #[test]
    fn points_on_keeps_the_arm_4_hold_term() {
        let (st, statics) = held_fixture();
        let off = at(&st, &statics, 4, false) - at(&st, &statics, 0, false);
        assert!(off.abs() > 1e-6, "fixture must make the hold term non-zero: {off}");
        let on = at(&st, &statics, 4, true) - at(&st, &statics, 0, true);
        assert!(on.abs() > 1e-6, "points ON dropped the hold term: arm 4 == arm 0 ({on})");
    }

    /// Wave C G-AB: variant 2 is variant 0 WITHOUT the C7 carry term. My unit
    /// carries the one relic 0.9 m off the marker's stale spot, the enemy
    /// stands on that spot. With the term the carrier holds it outright (1.0);
    /// without it the marker is priced by presence at the spot, where the
    /// enemy is (< 0.5). With nothing carried, 2 and 0 are the same number.
    #[test]
    fn variant_2_prices_a_carried_marker_without_the_carry_term() {
        let mut st = marker_state(
            &[U("p1_0_a", 1, 0.9, 6, false, false), U("p2_0_a", 2, 0.02, 6, false, false)],
            1, 1,
        );
        let plain_eq = score_hand_variant(&st, &[], 1, NO_INCOMING, 2)
            == score_hand_variant(&st, &[], 1, NO_INCOMING, 0);
        assert!(plain_eq, "nothing carried: variant 2 must equal variant 0");
        st.markers_meta = vec![crate::state::Marker { carry: true, carried_by: 0, ..Default::default() }];
        assert_eq!(score_hand_variant(&st, &[], 1, NO_INCOMING, 0), 1.0);
        assert!(score_hand_variant(&st, &[], 1, NO_INCOMING, 2) < 0.5);
    }

    /// A 4-round PROGRESSIVE fixture for the mission-play arm: the given units
    /// on the x axis (`U`, metres), neutral markers at `marker_x`, the flavour
    /// blob and the banked ledger, through the real reader like `marker_state`.
    fn vp_state(
        units: &[U], marker_x: &[f64], round: i64, scoring: &str, flavour: &str, vp: [i64; 2],
    ) -> crate::state::State {
        let profiles: Vec<String> = units
            .iter()
            .map(|u| {
                format!(
                    r#""{id}":{{"unit_id":"{id}","name":"U","quality":4,"defense":3,"tough":6,
                     "wounds_max":[6],"model_count":1,"caster_value":0,"base_radius":0.016,
                     "game_system":"gf","faction_folder":"robot_legions","special_rules":[],
                     "item_grants":[],"attached_hero_rules":[],
                     "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#,
                    id = u.0
                )
            })
            .collect();
        let plain_units: Vec<String> = units
            .iter()
            .map(|u| {
                format!(
                    r#""{id}":{{"player":{p},"alive":1,"wounds":[{w}],"radii":[0.016],
                     "positions":[[{x},0.0,0.0]],"in_cover":false,"shaken":{sh},
                     "fatigued":false,"activated":{ac},"casts":0,"morale_bonus":0,
                     "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
                     "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{{}},"mods_base":{{}},
                     "bands":{{"advance":6.0,"rush":12.0}}}}"#,
                    id = u.0, p = u.1, x = u.2, w = u.3, sh = u.4, ac = u.5
                )
            })
            .collect();
        let markers: Vec<String> =
            marker_x.iter().map(|x| format!(r#"{{"pos":[{x},0.0,0.0],"owner":0}}"#)).collect();
        let head = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{}}}}}"#, profiles.join(","));
        let plain = format!(
            r#"{{"round":{round},"rounds_total":4,"scoring":"{scoring}","vp":[{},{}],
             "vp_flavour":{flavour},"vp_memo":{{}},"objectives":[{}],"units":{{{}}}}}"#,
            vp[0], vp[1], markers.join(","), plain_units.join(",")
        );
        let header = read_act_header(&head).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        state_from_json(&plain, &mut cache, &mut roster).expect("state")
    }

    /// aifix A3 composes with variant 3: on a `round_vp` mission variant 4 IS
    /// variant 3 (the banked VP lead still moves the score), not variant 0.
    #[test]
    fn variant_4_keeps_the_vp_term_of_variant_3() {
        let units = [U("p1_0_a", 1, 0.0, 6, false, false), U("p2_0_a", 2, 5.0, 6, false, false)];
        let behind = vp_state(&units, &[0.0], 2, "round_vp", r#"{"majority":"end"}"#, [0, 9]);
        let ahead = vp_state(&units, &[0.0], 2, "round_vp", r#"{"majority":"end"}"#, [9, 0]);
        for st in [&behind, &ahead] {
            assert_eq!(
                score_hand_variant(st, &[], 1, NO_INCOMING, 4),
                score_hand_variant(st, &[], 1, NO_INCOMING, 3),
                "round_vp: variant 4 is variant 3 to the bit"
            );
        }
        let (b, a) = (score_hand_variant(&behind, &[], 1, NO_INCOMING, 4), score_hand_variant(&ahead, &[], 1, NO_INCOMING, 4));
        assert!(b < 0.5 && a > 0.5, "variant 4 still reads the ledger: {b} vs {a}");
    }

    /// aifix A3 RED: a marker I hold, my weak unit on it, a strong enemy mob in
    /// reach — variant 0 scores it below half for me (owner read only when
    /// nobody can reach), variant 4 keeps it mine until contested and leaves the
    /// enemy's side at most half.
    #[test]
    fn variant_4_keeps_a_held_marker_mine_until_contested() {
        let mut st = vp_state(
            &[U("p1_0_a", 1, 0.0, 1, false, false), U("p2_0_a", 2, 0.3, 6, false, false)],
            &[0.0], 2, "end", "{}", [0, 0],
        );
        st.objectives[0].owner = 1;
        let v = |st: &crate::state::State, p, var| score_hand_variant(st, &[], p, NO_INCOMING, var);
        let v = |p, var| v(&st, p, var);
        assert!(v(1, 0) < 0.5, "variant 0 today: {}", v(1, 0));
        assert_eq!(v(1, 4), 0.5);
        assert!(v(2, 4) <= 0.5 && v(2, 0) > 0.5);
        st.objectives[0].owner = 0;
        let unowned = |var| score_hand_variant(&st, &[], 1, NO_INCOMING, var);
        assert_eq!(unowned(4), unowned(0), "an unowned marker is priced as before");
    }

    /// RED-1 (mission-play step 2): my unit holds the one marker, theirs is far
    /// out of reach, round 2 of a `round_vp` game. Variant 0 scores the same
    /// board whether I am 9 VP behind or 9 ahead — it never reads the ledger;
    /// variant 3 must price the deficit below the lead.
    #[test]
    fn variant_3_reads_the_banked_vp_where_variant_0_is_blind() {
        let units = [U("p1_0_a", 1, 0.0, 6, false, false), U("p2_0_a", 2, 5.0, 6, false, false)];
        let behind = vp_state(&units, &[0.0], 2, "round_vp", r#"{"majority":"end"}"#, [0, 9]);
        let ahead = vp_state(&units, &[0.0], 2, "round_vp", r#"{"majority":"end"}"#, [9, 0]);
        let v0 = (
            score_hand_variant(&behind, &[], 1, NO_INCOMING, 0),
            score_hand_variant(&ahead, &[], 1, NO_INCOMING, 0),
        );
        assert_eq!(v0.0, v0.1, "variant 0 is VP-blind by construction");
        let v3 = (
            score_hand_variant(&behind, &[], 1, NO_INCOMING, 3),
            score_hand_variant(&ahead, &[], 1, NO_INCOMING, 3),
        );
        assert!(v3.0 < v3.1, "variant 3 must read the ledger: behind {} vs ahead {}", v3.0, v3.1);
        assert!(v3.0 < 0.5 && v3.1 > 0.5, "9 VP down is losing, 9 up is winning: {v3:?}");
    }

    /// NULL: off the `round_vp` currency (END scoring, the demolition flavour)
    /// variant 3 hands the whole state to variant 0 — the same bits, so every
    /// face-off and destroy corpus replays unchanged under the new arm.
    #[test]
    fn variant_3_is_variant_0_off_the_round_vp_currency() {
        let units = [U("p1_0_a", 1, 0.0, 6, false, false), U("p2_0_a", 2, 0.3, 6, false, false)];
        let end = vp_state(&units, &[0.0, 0.5], 3, "end", "{}", [0, 4]);
        assert_eq!(
            score_hand_variant(&end, &[], 1, NO_INCOMING, 3),
            score_hand_variant(&end, &[], 1, NO_INCOMING, 0),
            "END scoring: variant 3 must be variant 0 to the bit"
        );
        let demo = vp_state(&units, &[0.0, 0.5], 3, "round_vp", r#"{"mode":"demolition"}"#, [0, 4]);
        assert_eq!(
            score_hand_variant(&demo, &[], 1, NO_INCOMING, 3),
            score_hand_variant(&demo, &[], 1, NO_INCOMING, 0),
            "demolition flavour: variant 3 must be variant 0 to the bit"
        );
    }

    /// ROUND: three markers nobody can reach (every yield 0), 1 VP banked for
    /// me, majority at the end. A BOOKED final boundary (all activated, round
    /// 4) has nothing left to score: 1 VP over a 1-VP bonus denominator = 1.0.
    /// The same board mid-round (one unit free) still scores this round:
    /// denominator 3 + 1, so 0.625; one round earlier 6 + 1, so 0.5 + 1/14.
    #[test]
    fn variant_3_counts_the_rounds_the_referee_has_not_booked() {
        let far = [U("p1_0_a", 1, 5.0, 6, false, true), U("p2_0_a", 2, -5.0, 6, false, true)];
        let open = [U("p1_0_a", 1, 5.0, 6, false, false), U("p2_0_a", 2, -5.0, 6, false, true)];
        let markers = [0.0, 0.5, 1.0];
        let fl = r#"{"majority":"end"}"#;
        let booked = score_hand_variant(&vp_state(&far, &markers, 4, "round_vp", fl, [1, 0]), &[], 1, NO_INCOMING, 3);
        let last = score_hand_variant(&vp_state(&open, &markers, 4, "round_vp", fl, [1, 0]), &[], 1, NO_INCOMING, 3);
        let third = score_hand_variant(&vp_state(&open, &markers, 3, "round_vp", fl, [1, 0]), &[], 1, NO_INCOMING, 3);
        assert!((booked - 1.0).abs() < 1e-12, "booked final boundary: {booked}");
        assert!((last - 0.625).abs() < 1e-12, "open final round: {last}");
        assert!((third - (0.5 + 0.5 / 7.0)).abs() < 1e-12, "open round 3: {third}");
    }

    /// One held marker (yield +1) and one unreachable neutral marker (yield 0)
    /// in round 2 of 4, with 1 VP banked for me.
    fn weighted_fixture(flavour: &str) -> crate::state::State {
        let units = [U("p1_0_a", 1, 0.0, 6, false, false), U("p2_0_a", 2, -5.0, 6, false, false)];
        vp_state(&units, &[0.0, 5.0], 2, "round_vp", flavour, [1, 0])
    }

    fn set_epoch(st: &mut crate::state::State, epoch: u32) {
        st.command_epoch = epoch;
    }

    fn set_memo(st: &mut crate::state::State, memo: serde_json::Value) {
        st.vp_memo = Some(std::rc::Rc::new(serde_json::Value::Object(memo.as_object().cloned().unwrap_or_default())));
    }

    /// Exact copy of the pre-269 `score_hand_vp` arithmetic on the test fixtures.
    fn old_vp_formula(st: &crate::state::State, player: i64) -> f64 {
        let n = st.objectives.len() as f64;
        let vp = crate::mission::vp_of(st.vp.as_deref());
        let banked = (if player == 1 { vp[0] - vp[1] } else { vp[1] - vp[0] }) as f64;
        let open = (0..st.units()).any(|i| st.alive[i] > 0 && !st.activated[i]);
        let left = ((st.rounds_total - st.round).max(0) + i64::from(open)) as f64;
        let rc = &super::RushCache::new(st.units());
        let mut sum = 0.0f64;
        for i in 0..st.objectives.len() {
            sum += 2.0 * super::objective_own(st, &[], i, player, NO_INCOMING, rc) - 1.0;
        }
        let lead = (sum / n).clamp(-1.0, 1.0);
        let flavour = st.vp_flavour.as_deref();
        let majority = flavour.and_then(|v| v.get("majority")).and_then(|v| v.as_str()).unwrap_or("end");
        let (bonus, bonus_max) = match majority {
            "round" => (left * lead, left),
            "end" => (lead, 1.0),
            _ => (0.0, 0.0),
        };
        let first_seize =
            flavour.and_then(|v| v.get("first_seize")).and_then(|v| v.as_bool()).unwrap_or(false);
        let claimed = st
            .vp_memo
            .as_deref()
            .and_then(|m| m.get("first_seizer"))
            .and_then(|v| v.as_f64())
            .unwrap_or(0.0);
        let (bounty, bounty_max) = if first_seize && claimed == 0.0 { (lead, 1.0) } else { (0.0, 0.0) };
        let denom = (n * left + bonus_max + bounty_max).max(1.0);
        0.5 + 0.5 * ((banked + left * sum + bonus + bounty) / denom).clamp(-1.0, 1.0)
    }

    /// From 269 the current and every round still to come weigh their own
    /// number: round 2 of 4 is 2 + 3 + 4 = 9; below 269 the old count stays.
    #[test]
    fn variant_3_weights_remaining_rounds_by_their_number_at_269() {
        let mut st = weighted_fixture(r#"{"majority":"end"}"#);
        set_epoch(&mut st, 268);
        let old = score_hand_variant(&st, &[], 1, NO_INCOMING, 3);
        assert!((old - 23.0 / 28.0).abs() < 1e-12, "below 269: {old}");
        set_epoch(&mut st, 269);
        let new = score_hand_variant(&st, &[], 1, NO_INCOMING, 3);
        assert!((new - 29.0 / 38.0).abs() < 1e-12, "round 2: {new}");
    }

    /// No majority term at all from 269 — the same board scores the same
    /// whatever the flavour defers, while below 269 the bonus still moves it.
    #[test]
    fn variant_3_drops_the_majority_term_at_269() {
        let mut st = weighted_fixture(r#"{"majority":"none"}"#);
        set_epoch(&mut st, 269);
        let none = score_hand_variant(&st, &[], 1, NO_INCOMING, 3);
        assert!((none - 29.0 / 38.0).abs() < 1e-12, "no majority: {none}");
        for fl in [r#"{"majority":"end"}"#, r#"{"majority":"round"}"#] {
            let mut other = weighted_fixture(fl);
            set_epoch(&mut other, 269);
            assert_eq!(
                score_hand_variant(&other, &[], 1, NO_INCOMING, 3), none,
                "{fl}: no majority term at 269"
            );
            set_epoch(&mut other, 268);
            let old = score_hand_variant(&other, &[], 1, NO_INCOMING, 3);
            assert!((old - none).abs() > 1e-6, "{fl}: below 269 the bonus still counts");
        }
    }

    /// First seizing is worth the current round's number, once, and only
    /// while nobody has seized yet; the current round counts even when every
    /// unit is activated (the shipped rollout books nothing before the leaf).
    /// Below 269 the old 1-VP bounty stays, booked rows included.
    #[test]
    fn variant_3_first_seize_is_the_coming_round_once_at_269() {
        let fl = r#"{"majority":"none","first_seize":true}"#;
        let mut unclaimed = weighted_fixture(fl);
        set_epoch(&mut unclaimed, 269);
        let got = score_hand_variant(&unclaimed, &[], 1, NO_INCOMING, 3);
        assert!((got - 16.0 / 21.0).abs() < 1e-12, "round 2, coming 2: {got}");
        set_memo(&mut unclaimed, serde_json::json!({"first_seizer": 2}));
        let claimed = score_hand_variant(&unclaimed, &[], 1, NO_INCOMING, 3);
        assert!((claimed - 29.0 / 38.0).abs() < 1e-12, "already claimed: {claimed}");
        set_memo(&mut unclaimed, serde_json::json!({}));
        set_epoch(&mut unclaimed, 268);
        let old = score_hand_variant(&unclaimed, &[], 1, NO_INCOMING, 3);
        assert!((old - 23.0 / 28.0).abs() < 1e-12, "below 269: {old}");

        let booked_units = [U("p1_0_a", 1, 0.0, 6, false, true), U("p2_0_a", 2, -5.0, 6, false, true)];
        let mut booked = vp_state(&booked_units, &[0.0, 5.0], 2, "round_vp", fl, [1, 0]);
        set_epoch(&mut booked, 269);
        let got = score_hand_variant(&booked, &[], 1, NO_INCOMING, 3);
        assert!((got - 16.0 / 21.0).abs() < 1e-12, "all activated round 2 still counts: {got}");
        set_epoch(&mut booked, 268);
        let old = score_hand_variant(&booked, &[], 1, NO_INCOMING, 3);
        assert!((old - 0.85).abs() < 1e-12, "booked first seize below 269: {old}");
    }

    fn demolition_fixture(destroyed: [bool; 2], memo: serde_json::Value, epoch: u32) -> crate::state::State {
        let mut st = weighted_fixture(r#"{"mode":"demolition"}"#);
        set_epoch(&mut st, epoch);
        set_memo(&mut st, memo);
        st.markers_meta = vec![
            crate::state::Marker { owned_by: 1, destructible: true, destroyed: destroyed[0], ..Default::default() },
            crate::state::Marker { owned_by: 2, destructible: true, destroyed: destroyed[1], ..Default::default() },
        ];
        st
    }

    /// Demolition at 269 with the given unit x positions and marker x positions
    /// (marker 0 owned by P1, marker 1 owned by P2), no banked VP.
    fn demolition_positions(p1_x: f64, p2_x: f64, own_x: f64, enemy_x: f64) -> crate::state::State {
        let units = [U("p1_0_a", 1, p1_x, 6, false, false), U("p2_0_a", 2, p2_x, 6, false, false)];
        let mut st = vp_state(
            &units, &[own_x, enemy_x], 2, "round_vp", r#"{"mode":"demolition"}"#, [0, 0],
        );
        set_epoch(&mut st, 269);
        st.markers_meta = vec![
            crate::state::Marker { owned_by: 1, destructible: true, ..Default::default() },
            crate::state::Marker { owned_by: 2, destructible: true, ..Default::default() },
        ];
        st
    }

    /// Demolition from 269 prices its standing markers (each side has one
    /// marker that pays; the divisor is weight_sum + coming + |banked|), and the
    /// enemy-destroyed bounty is worth the current round once; below 269 the
    /// state still falls back to variant 0.
    #[test]
    fn variant_3_prices_demolitions_standing_marker_at_269() {
        let standing = demolition_fixture([false, false], serde_json::json!({}), 269);
        let v3 = score_hand_variant(&standing, &[], 1, NO_INCOMING, 3);
        assert!((v3 - 13.0 / 24.0).abs() < 1e-12, "both standing: {v3}");
        assert_ne!(v3, score_hand_variant(&standing, &[], 1, NO_INCOMING, 0));

        let destroyed = demolition_fixture([false, true], serde_json::json!({}), 269);
        let v3 = score_hand_variant(&destroyed, &[], 1, NO_INCOMING, 3);
        assert!((v3 - 1.0).abs() < 1e-12, "enemy destroyed, coming 2: {v3}");
        let paid = demolition_fixture([false, true], serde_json::json!({"demolition_enemy_paid_1": true}), 269);
        let v3 = score_hand_variant(&paid, &[], 1, NO_INCOMING, 3);
        assert!((v3 - 11.0 / 12.0).abs() < 1e-12, "enemy bounty already paid: {v3}");

        let lost = demolition_fixture([true, false], serde_json::json!({}), 269);
        let v3 = score_hand_variant(&lost, &[], 1, NO_INCOMING, 3);
        assert!((v3 - 1.0 / 12.0).abs() < 1e-12, "own destroyed, enemy bounty pending: {v3}");

        let old = demolition_fixture([false, false], serde_json::json!({}), 268);
        assert_eq!(
            score_hand_variant(&old, &[], 1, NO_INCOMING, 3),
            score_hand_variant(&old, &[], 1, NO_INCOMING, 0),
            "below 269 demolition still falls back to variant 0 to the bit"
        );
    }

    /// My unit in reach of the enemy's standing marker must score
    /// higher than out of reach, because taking it at the coming round end is
    /// worth the bounty and denies his yield.
    #[test]
    fn demolition_269_prices_the_chance_to_take_a_standing_marker() {
        let in_reach = demolition_positions(0.1, -20.0, 20.0, 0.0);
        let out_of_reach = demolition_positions(-20.0, -20.0, 20.0, 0.0);
        let v = |st: &crate::state::State| score_hand_variant(st, &[], 1, NO_INCOMING, 3);
        assert!((v(&in_reach) - 0.75).abs() < 1e-12, "his marker in reach: {}", v(&in_reach));
        assert!((v(&out_of_reach) - 0.5).abs() < 1e-12, "out of reach: {}", v(&out_of_reach));
        assert!(v(&in_reach) > v(&out_of_reach), "in reach must beat out of reach");
    }

    /// The seizure chance is the attacker's presence alone,
    /// A * (1 - B), regardless of the marker's current owner; a held marker
    /// with nobody near and my unit half in reach gives p = 0.5, not 0.
    #[test]
    fn demolition_269_uses_attacker_alone_presence_for_a_held_marker() {
        let mut held = demolition_positions(0.1, -20.0, 20.0, 0.0);
        held.objectives[1].owner = 2;
        let v = score_hand_variant(&held, &[], 1, NO_INCOMING, 3);
        assert!((v - 0.75).abs() < 1e-12, "held by its owner's side, attacker half in reach: {v}");
    }

    /// My own standing marker under threat scores lower, because
    /// the enemy's chance to take it costs me my yield and pays him the bounty.
    #[test]
    fn demolition_269_lowers_my_standing_marker_when_the_enemy_can_take_it() {
        let threatened = demolition_positions(-20.0, 0.1, 0.0, 20.0);
        let safe = demolition_positions(-20.0, -20.0, 0.0, 20.0);
        let v = |st: &crate::state::State| score_hand_variant(st, &[], 1, NO_INCOMING, 3);
        assert!((v(&threatened) - 0.25).abs() < 1e-12, "own marker threatened: {}", v(&threatened));
        assert!((v(&safe) - 0.5).abs() < 1e-12, "own marker safe: {}", v(&safe));
        assert!(v(&threatened) < v(&safe), "threat must lower my score");
    }

    /// Demolition is zero-sum in every row — the two sides' values
    /// add up to 1.
    #[test]
    fn demolition_269_mirrors_to_one_in_every_row() {
        let held = {
            let mut st = demolition_positions(0.1, -20.0, 20.0, 0.0);
            st.objectives[1].owner = 2;
            st
        };
        let rows = [
            demolition_fixture([false, false], serde_json::json!({}), 269),
            demolition_fixture([false, true], serde_json::json!({}), 269),
            demolition_fixture([false, true], serde_json::json!({"demolition_enemy_paid_1": true}), 269),
            demolition_fixture([true, false], serde_json::json!({}), 269),
            demolition_positions(0.1, -20.0, 20.0, 0.0),
            demolition_positions(-20.0, -20.0, 20.0, 0.0),
            demolition_positions(-20.0, 0.1, 0.0, 20.0),
            demolition_positions(-20.0, -20.0, 0.0, 20.0),
            held,
        ];
        for (i, st) in rows.iter().enumerate() {
            let v1 = score_hand_variant(st, &[], 1, NO_INCOMING, 3);
            let v2 = score_hand_variant(st, &[], 2, NO_INCOMING, 3);
            assert!((v1 + v2 - 1.0).abs() < 1e-12, "row {i}: P1 {v1} + P2 {v2} != 1");
        }
    }

    /// A banked lead widens the divisor instead of clamping;
    /// banked +6 in round 4 still separates losing, neutral and holding, and
    /// the mirror sums to 1.
    #[test]
    fn epoch_269_keeps_a_banked_lead_from_flattening_the_leaf() {
        let units = [U("p1_0_a", 1, 20.0, 6, false, false), U("p2_0_a", 2, -20.0, 6, false, false)];
        let leaf = |owner: i64| {
            let mut st = vp_state(&units, &[0.0], 4, "round_vp", r#"{"majority":"none"}"#, [6, 0]);
            set_epoch(&mut st, 269);
            st.objectives[0].owner = owner;
            st
        };
        let losing = leaf(2);
        let neutral = leaf(0);
        let holding = leaf(1);
        let v = |st: &crate::state::State, p| score_hand_variant(st, &[], p, NO_INCOMING, 3);
        let (l, n, h) = (v(&losing, 1), v(&neutral, 1), v(&holding, 1));
        assert!((l - 0.6).abs() < 1e-12, "losing: {l}");
        assert!((n - 0.8).abs() < 1e-12, "neutral: {n}");
        assert!((h - 1.0).abs() < 1e-12, "holding: {h}");
        assert!(l < n && n < h, "losing < neutral < holding: {l} < {n} < {h}");
        for (name, st) in [("losing", &losing), ("neutral", &neutral), ("holding", &holding)] {
            let (v1, v2) = (v(st, 1), v(st, 2));
            assert!((v1 + v2 - 1.0).abs() < 1e-12, "{name}: mirror {v1} + {v2}");
        }
    }

    /// Take and stay run from the SAME root through the real
    /// rollout (opener + hand-off, no round-end booking), in round 2 and 4.
    /// The leaf must leave VP and vp_memo alone; with a one-point deficit, no
    /// threat, no bonus and sole control, taking scores 9/10 (round 2) and
    /// 4/5 (round 4). The exact numbers turn a weight of 7 instead of 9 red.
    #[test]
    fn rollout_leaf_counts_the_current_round_for_the_last_activation_at_269() {
        use crate::menu::Candidate;
        use crate::sim::{Scratch, ADVANCE};
        let knobs = crate::acts::Knobs::default();
        let terrain = crate::terrain::Terrain::absent();
        let seams = crate::plan::seams_of(&knobs);
        let statics = [crate::unit::UnitStatic::default(), crate::unit::UnitStatic::default()];
        let roll = crate::rollout::Rollout::new(
            crate::playout::Policy::new(&statics, &terrain, seams),
            knobs,
        );
        let mut sc = Scratch::default();
        for round in [2, 4] {
            let root = {
                let units = [U("p1_0_a", 1, 5.0 * crate::IN2M, 6, false, false), U("p2_0_a", 2, -5.0, 6, false, true)];
                let mut st = vp_state(&units, &[0.0], round, "round_vp", r#"{"majority":"none"}"#, [0, 1]);
                set_epoch(&mut st, 269);
                set_memo(&mut st, serde_json::json!({"probe": 1}));
                st
            };
            let take = Candidate {
                unit: "p1_0_a".to_string(),
                kind: ADVANCE,
                dest: Some([0.0, 0.0, 0.0]),
                ..Default::default()
            };
            let stay = Candidate::hold("p1_0_a");
            let taken = roll.rollout_boundaries(&root, &take, 1, &mut sc).expect("take rollout");
            let away = roll.rollout_boundaries(&root, &stay, 1, &mut sc).expect("stay rollout");
            assert_eq!(taken.len(), 1, "round {round}: one leaf");
            assert_eq!(away.len(), 1, "round {round}: one leaf");
            for (name, leaf) in [("taking", &taken[0]), ("staying", &away[0])] {
                assert_eq!(leaf.vp, root.vp, "round {round}: {name} changed VP at the leaf");
                assert_eq!(leaf.vp_memo, root.vp_memo, "round {round}: {name} changed vp_memo at the leaf");
            }
            assert!(taken[0].activated.iter().all(|&a| a), "round {round}: both activations spent");
            let vt = roll.blend_score(&taken, 1);
            let va = roll.blend_score(&away, 1);
            let want = if round == 2 { 0.9 } else { 0.8 };
            assert!(
                (vt - want).abs() < 1e-12,
                "round {round}: taking with sole control scores {want} (9/10 in round 2, 4/5 in round 4), got {vt}"
            );
            assert!(vt >= va, "round {round}: taking {vt} must not score below staying {va}");
        }
    }

    /// Below 269 the demolition flavour and the progressive
    /// flavours keep the main bits exactly (assert_eq against the old formula).
    #[test]
    fn below_269_keeps_the_main_bits_for_demolition_and_progressive() {
        for fl in [
            r#"{"majority":"none"}"#,
            r#"{"majority":"end"}"#,
            r#"{"majority":"round"}"#,
            r#"{"majority":"none","first_seize":true}"#,
        ] {
            let mut st = weighted_fixture(fl);
            set_epoch(&mut st, 268);
            let got = score_hand_variant(&st, &[], 1, NO_INCOMING, 3);
            let main = old_vp_formula(&st, 1);
            assert_eq!(got, main, "{fl}: below 269 must equal the main arithmetic to the bit");
        }
        let booked_units = [U("p1_0_a", 1, 0.0, 6, false, true), U("p2_0_a", 2, -5.0, 6, false, true)];
        let mut booked = vp_state(
            &booked_units, &[0.0, 5.0], 2, "round_vp", r#"{"majority":"none","first_seize":true}"#, [1, 0],
        );
        set_epoch(&mut booked, 268);
        let got = score_hand_variant(&booked, &[], 1, NO_INCOMING, 3);
        assert_eq!(got, old_vp_formula(&booked, 1), "booked first seize below 269 must stay bit-identical");
        let demo = demolition_fixture([false, false], serde_json::json!({}), 268);
        let v0 = score_hand_variant(&demo, &[], 1, NO_INCOMING, 0);
        assert_eq!(score_hand_variant(&demo, &[], 1, NO_INCOMING, 3), v0);
        assert_eq!(score_hand_variant(&demo, &[], 1, NO_INCOMING, 4), v0);
        assert_eq!(v0, 0.75, "main demolition value bit for bit");
    }

    /// Variant 4 keeps variant 3's demolition pricing from 269.
    #[test]
    fn variant_4_prices_demolition_at_269() {
        let st = demolition_fixture([false, true], serde_json::json!({}), 269);
        let v4 = score_hand_variant(&st, &[], 1, NO_INCOMING, 4);
        assert!((v4 - 1.0).abs() < 1e-12, "variant 4 prices demolition: {v4}");
        assert_eq!(
            v4,
            score_hand_variant(&st, &[], 1, NO_INCOMING, 3),
            "variant 4 is variant 3 for demolition from 269"
        );
    }

    /// One one-model unit for the ledger-row-7 fixtures: id, player, x in
    /// METRES (the state's own unit), remaining wounds, shaken, activated.
    struct U(&'static str, i64, f64, i64, bool, bool);

    /// A 4-round face-off with ONE marker at the origin and the given units on
    /// the x axis, built through the real `read_act_header` / `state_from_json`
    /// path so the fixture cannot drift from what a corpus produces.
    fn marker_state(units: &[U], marker_owner: i64, round: i64) -> crate::state::State {
        let profiles: Vec<String> = units
            .iter()
            .map(|u| {
                format!(
                    r#""{id}":{{"unit_id":"{id}","name":"U","quality":4,"defense":3,"tough":6,
                     "wounds_max":[6],"model_count":1,"caster_value":0,"base_radius":0.016,
                     "game_system":"gf","faction_folder":"robot_legions","special_rules":[],
                     "item_grants":[],"attached_hero_rules":[],
                     "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#,
                    id = u.0
                )
            })
            .collect();
        let plain_units: Vec<String> = units
            .iter()
            .map(|u| {
                format!(
                    r#""{id}":{{"player":{p},"alive":1,"wounds":[{w}],"radii":[0.016],
                     "positions":[[{x},0.0,0.0]],"in_cover":false,"shaken":{sh},
                     "fatigued":false,"activated":{ac},"casts":0,"morale_bonus":0,
                     "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
                     "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{{}},"mods_base":{{}},
                     "bands":{{"advance":6.0,"rush":12.0}}}}"#,
                    id = u.0, p = u.1, x = u.2, w = u.3, sh = u.4, ac = u.5
                )
            })
            .collect();
        let head = format!(
            r#"{{"kind":"header","knobs":{{}},"profiles":{{{}}}}}"#,
            profiles.join(",")
        );
        let plain = format!(
            r#"{{"round":{round},"rounds_total":4,"scoring":"end",
             "objectives":[{{"pos":[0.0,0.0,0.0],"owner":{marker_owner}}}],
             "units":{{{}}}}}"#,
            plain_units.join(",")
        );
        let header = read_act_header(&head).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        state_from_json(&plain, &mut cache, &mut roster).expect("state")
    }

    /// The Rush-band cache is a pure read-once: for units with DIFFERENT live Rush bands and several markers,
    /// every objective term and hold probability through ONE shared cache equals the uncached read bit for bit.
    /// RED: a cache that serves another unit's band (or keeps the first marker's) changes `needed` and fails here.
    #[test]
    fn the_rush_cache_answers_exactly_like_a_fresh_read_for_every_unit_and_marker() {
        let mut st = marker_state(
            &[
                U("p1_0_a", 1, 0.9, 5, false, false),
                U("p1_1_a", 1, 1.6, 4, false, false),
                U("p2_0_a", 2, 2.2, 6, false, true),
                U("p2_1_a", 2, 3.1, 3, true, false),
                U("p2_2_a", 2, 0.4, 2, false, false),
            ],
            0,
            2,
        );
        for (i, b) in st.bands.iter_mut().enumerate() {
            b.rush = 6.0 + 3.5 * i as f64; // 6, 9.5, 13, 16.5, 20: every unit reaches a marker in a different number of moves
        }
        for (x, z) in [(14.0, 2.0), (-20.0, 6.0), (40.0, -8.0)] {
            st.objectives.push(crate::state::Objective { pos: [x * crate::IN2M, 0.0, z * crate::IN2M], owner: 0 });
        }
        let inc = threat_on_p2(&st, 1.5);
        let cache = super::RushCache::new(st.units());
        for pass in 0..2 {
            for o in 0..st.objectives.len() {
                for player in [1, 2] {
                    let hot = super::objective_p(&st, &[], o, player, &inc, true, false, &cache);
                    let cold = super::objective_p(&st, &[], o, player, &inc, true, false, &super::RushCache::off());
                    assert_eq!(hot.to_bits(), cold.to_bits(), "objective_p marker {o} player {player} pass {pass}");
                    let own_hot = super::objective_own(&st, &[], o, player, &inc, &cache);
                    let own_cold = super::objective_own(&st, &[], o, player, &inc, &super::RushCache::off());
                    assert_eq!(own_hot.to_bits(), own_cold.to_bits(), "objective_own marker {o} player {player} pass {pass}");
                }
            }
        }
        // the rush bands really differ and really matter here (otherwise the test could not fail)
        let needs: Vec<_> = (0..st.units()).map(|u| super::activations_needed(&st, &[], u, st.objectives[3].pos, &super::RushCache::off())).collect();
        assert!(needs.windows(2).any(|w| w[0] != w[1]), "{needs:?}");
    }

    /// `control_gap_memo` always equals a fresh `control_gap_in`: cold, warm, after one model steps in x or in z, after a base
    /// radius changes, for another marker, for a unit of another size in the same slot, and for tiny units.
    /// RED: a memo that ignores the z coordinate, or the radii, serves a stale gap here.
    #[test]
    fn the_control_gap_memo_always_equals_a_fresh_control_gap_in() {
        let mut st = marker_state(
            &[
                U("p1_0_a", 1, 0.9, 5, false, false),
                U("p2_0_a", 2, 2.2, 6, false, false),
            ],
            0,
            2,
        );
        let want = |st: &crate::state::State, u: usize, o: [f64; 3]| super::control_gap_in(st, u, o).to_bits();
        let o1 = [0.3, 0.0, 0.2];
        let o2 = [-0.5, 0.0, 0.9];
        for round in 0..3 {
            st.positions[0] = vec![[0.9, 0.0, 0.1], [1.0, 0.0, 0.4], [1.2, 0.0, 0.2], [0.8, 0.0, 0.7]];
            std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.016, 0.02, 0.016, 0.03];
            for o in [o1, o2] {
                assert_eq!(super::control_gap_memo(&st, 0, o).to_bits(), want(&st, 0, o), "cold/warm r{round}");
            }
            let mut prev = want(&st, 0, o1);
            let mut moved = |st: &crate::state::State, what: &str| {
                let now = want(st, 0, o1);
                assert_ne!(now, prev, "{what} must change the gap, or the check proves nothing");
                prev = now;
                assert_eq!(super::control_gap_memo(st, 0, o1).to_bits(), now, "{what} r{round}");
            };
            st.positions[0][0][2] += 0.5; // z only, on the nearest model
            moved(&st, "z step");
            st.positions[0][0][0] -= 0.4; // x only
            moved(&st, "x step");
            std::rc::Rc::make_mut(&mut st.radii)[0][0] = 0.2; // a radius only
            moved(&st, "radius");
            st.positions[0].push([0.5, 0.0, 0.5]); // another size, radii shorter than models
            assert_eq!(super::control_gap_memo(&st, 0, o1).to_bits(), want(&st, 0, o1), "size r{round}");
            st.positions[1] = vec![[3.0, 0.0, 0.0], [3.1, 0.0, 0.0]]; // tiny unit: direct
            assert_eq!(super::control_gap_memo(&st, 1, o1).to_bits(), want(&st, 1, o1), "tiny r{round}");
            st.positions[1] = Vec::new();
            assert_eq!(super::control_gap_memo(&st, 1, o1).to_bits(), want(&st, 1, o1), "empty r{round}");
        }
    }

    /// The reply threat `presence` and `hold_p` both subtract, addressed by
    /// SIDE rather than by index so the fixture does not depend on capture
    /// order: every enemy model is expected to lose `threat` wounds.
    fn threat_on_p2(state: &crate::state::State, threat: f64) -> Vec<f64> {
        (0..state.units())
            .map(|i| if state.player[i] == 2 { threat } else { 0.0 })
            .collect()
    }

    /// RED, ledger row 7. ONE contested marker in the deciding round: my
    /// 3-wound unit and their 6-wound unit both stand on it, and their unit is
    /// expected to lose 3 of those wounds to the reply. The frozen eval reads
    /// the MASS SHARE 3/(3+3) = exactly 0.5 — the "contested = 0.5" the ledger
    /// names. `playout_seize` (mission.rs:41-69) never weighs mass; it asks who
    /// is STILL THERE, and a unit half expected to die is a coin flip, so
    /// variant 1 reads 0.75. Doubling my mass then moves the frozen eval and
    /// leaves variant 1 exactly where it was: the referee counts sides.
    #[test]
    fn a_contested_marker_is_priced_by_presence_not_by_mass() {
        let light = marker_state(
            &[
                U("p1_0_a", 1, 0.0, 3, false, false),
                U("p2_0_a", 2, 0.0, 6, false, false),
            ],
            0,
            4,
        );
        let inc = threat_on_p2(&light, 3.0);
        let old = score_hand_variant(&light, &[], 1, &inc, 0);
        let new = score_hand_variant(&light, &[], 1, &inc, 1);
        assert_eq!(old, 0.5, "the frozen eval's mass share on a contested marker");
        assert!((new - 0.75).abs() < 1e-12, "variant 1 prices presence, got {new}");

        let heavy = marker_state(
            &[
                U("p1_0_a", 1, 0.0, 3, false, false),
                U("p1_1_a", 1, 0.0, 3, false, false),
                U("p2_0_a", 2, 0.0, 6, false, false),
            ],
            0,
            4,
        );
        let inc = threat_on_p2(&heavy, 3.0);
        let old_heavy = score_hand_variant(&heavy, &[], 1, &inc, 0);
        let new_heavy = score_hand_variant(&heavy, &[], 1, &inc, 1);
        assert!(old_heavy > old, "the frozen eval pays for mass: {old} -> {old_heavy}");
        assert!(
            (new_heavy - new).abs() < 1e-12,
            "variant 1 must not pay for mass: {new} -> {new_heavy}"
        );
    }

    /// RED — `can_hold_marker` (battle_sim.gd:297-302, score.rs) refuses a
    /// SHAKEN unit, so variant 1 must refuse it too: a body inside the ring is
    /// not a holder. Deciding round, the marker theirs, my only unit already
    /// activated and standing on it, their unit 30" away and out of reach.
    /// Shaken, my unit cannot recover in time and the owner keeps the marker;
    /// clear the one flag on the same fixture and the identical unit seizes it.
    #[test]
    fn a_shaken_unit_does_not_hold_the_marker() {
        const FAR: f64 = 0.762; // 30" in metres
        let shaken = marker_state(
            &[
                U("p1_0_a", 1, 0.0, 3, true, true),
                U("p2_0_a", 2, FAR, 3, false, false),
            ],
            2,
            4,
        );
        let steady = marker_state(
            &[
                U("p1_0_a", 1, 0.0, 3, false, true),
                U("p2_0_a", 2, FAR, 3, false, false),
            ],
            2,
            4,
        );
        assert_eq!(
            score_hand_variant(&shaken, &[], 1, NO_INCOMING, 1),
            0.0,
            "a shaken holder cannot hold: the owner keeps the marker"
        );
        assert_eq!(
            score_hand_variant(&steady, &[], 1, NO_INCOMING, 1),
            1.0,
            "the same unit, unshaken, seizes it"
        );
    }

    /// The end-of-game weighting: with rounds still to play, variant 1 is a
    /// BLEND of the frozen share and the referee's verdict, so an opening-round
    /// read sits strictly between the two and the search keeps its gradient.
    #[test]
    fn the_ownership_term_rises_as_the_rounds_run_out() {
        let units = || {
            [
                U("p1_0_a", 1, 0.0, 3, false, false),
                U("p2_0_a", 2, 0.0, 6, false, false),
            ]
        };
        let early = marker_state(&units(), 0, 1);
        let late = marker_state(&units(), 0, 4);
        let inc = threat_on_p2(&early, 3.0);
        let share = score_hand_variant(&early, &[], 1, &inc, 0);
        let blended = score_hand_variant(&early, &[], 1, &inc, 1);
        let decided = score_hand_variant(&late, &[], 1, &inc, 1);
        assert!(
            share < blended && blended < decided,
            "round 1 must sit between the share {share} and the verdict {decided}, got {blended}"
        );
    }

    #[test]
    fn residual_is_hand_plus_the_centred_delta() {
        // delta = 2*sigmoid(2) - 1; the score moves the hand value by exactly
        // that while the sum stays inside [0, 1].
        let delta = 2.0 * FIT - 1.0;
        assert!((combine_residual(0.2, FIT, 1.0) - (0.2 + delta)).abs() < 1e-12);
        assert!((combine_residual(0.1, FIT, 1.0) - (0.1 + delta)).abs() < 1e-12);
        // p = 0.5 (the trainer's "hand is right") leaves the hand value alone.
        assert_eq!(combine_residual(0.5, 0.5, 1.0), 0.5);
        // The red-proof scale multiplies the DELTA, not the score.
        assert!((combine_residual(0.5, 0.5 * FIT, 0.5) - (0.5 + 0.5 * delta)).abs() < 1e-12);
        // Clamped into the hand range at both ends (0.5 + delta = 1.26).
        assert_eq!(combine_residual(0.5, FIT, 1.0), 1.0);
        assert_eq!(combine_residual(0.0, 0.0, 1.0), 0.0);
    }

    /// D13 fixture: both units activated in the LAST round and far from the marker, so no one can
    /// project presence and the control mean is the neutral 0.5 — the score is then
    /// `0.5 * role + 0.25`, which isolates the role term.
    fn role_state(scoring: &str, att: i64, x_in: f64, z_in: f64, marker: crate::state::Marker) -> crate::state::State {
        let mut st = vp_state(
            &[U("p1_0_a", 1, 5.0, 6, false, true), U("p2_0_a", 2, -5.0, 6, false, true)],
            &[0.0], 4, scoring, "{}", [0, 0],
        );
        st.attacker = att;
        st.objectives[0].pos = [x_in * crate::IN2M, 0.0, z_in * crate::IN2M];
        st.markers_meta = vec![marker];
        st
    }

    fn hand(st: &crate::state::State, player: i64) -> f64 {
        score_hand(st, &[], player, NO_INCOMING)
    }

    /// escort: defender value `1 - dist / depth` to the edge opposite the deploy edge, the
    /// attacker the mirror.
    #[test]
    fn escort_prices_the_defenders_progress_toward_the_target_edge() {
        let vip = crate::state::Marker { mobile: true, deploy_edge: 1, ..Default::default() };
        let near = role_state("escort", 1, 0.0, -18.0, vip.clone());
        assert_eq!(hand(&near, 2), 0.5 * 0.875 + 0.25, "defender: 6\" from the target edge");
        assert_eq!(hand(&near, 1), 0.5 * 0.125 + 0.25, "attacker: the mirror");
        let centre = role_state("escort", 1, 0.0, 0.0, vip.clone());
        assert_eq!(hand(&centre, 2), 0.5, "mid-table: even");
        let home = role_state("escort", 1, 0.0, 20.0, vip);
        assert!(hand(&home, 2) < 0.5 && hand(&home, 1) > 0.5, "still at home: the attacker leads");
    }

    #[test]
    fn escort_prices_progress_across_the_width() {
        let vip = crate::state::Marker { mobile: true, deploy_edge: -2, ..Default::default() };
        let near = role_state("escort", 1, 27.0, 0.0, vip);
        assert_eq!(hand(&near, 2), 0.5 * 0.875 + 0.25);
        assert_eq!(hand(&near, 1), 0.5 * 0.125 + 0.25);
    }

    /// extract: attacker value `1 - dist(relic, nearest edge) / half depth`; the relic marker is the
    /// one that counts when a marker is flagged `secret: relic`.
    #[test]
    fn extract_prices_the_relics_distance_to_the_nearest_edge() {
        let relic = crate::state::Marker { secret: Some("relic".into()), ..Default::default() };
        let out = role_state("extract", 1, 30.0, 0.0, relic.clone());
        assert_eq!(hand(&out, 1), 0.5 * 0.75 + 0.25, "attacker: 6\" from the +x edge");
        assert_eq!(hand(&out, 2), 0.5 * 0.25 + 0.25, "defender: the mirror");
        let mid = role_state("extract", 1, 0.0, 0.0, relic);
        assert_eq!(hand(&mid, 1), 0.25, "table centre: no progress");
        let mut two = role_state("extract", 1, 0.0, 0.0, crate::state::Marker { secret: Some("trap".into()), ..Default::default() });
        two.objectives.push(crate::state::Objective { pos: [30.0 * crate::IN2M, 0.0, 0.0], owner: 0 });
        two.markers_meta.push(crate::state::Marker { secret: Some("relic".into()), ..Default::default() });
        assert_eq!(hand(&two, 1), 0.5 * 0.75 + 0.25, "only the relic counts, not the trap at the edge-far spot");
    }

    /// A destroyed marker (the plain/trap one) and no roles both leave the old arithmetic alone.
    #[test]
    fn role_term_stands_down_without_roles_or_live_markers() {
        let relic = crate::state::Marker { secret: Some("relic".into()), ..Default::default() };
        let mut gone = role_state("extract", 1, 30.0, 0.0, relic.clone());
        gone.markers_meta[0].destroyed = true;
        assert_eq!(hand(&gone, 1), 0.25, "no live marker: the attacker has nothing to extract");
        let no_roles = role_state("extract", 0, 30.0, 0.0, relic);
        assert_eq!(hand(&no_roles, 1), 0.5, "attacker 0: the generic control mean alone");
    }

    /// Reserves are future presence: `strength x DISCOUNT x rounds_left / rounds_total`.
    #[test]
    fn a_reserve_counts_as_rounds_left_weighted_future_presence() {
        let relic = crate::state::Marker { secret: Some("relic".into()), ..Default::default() };
        let mut st = role_state("extract", 1, 0.0, 0.0, relic);
        st.round = 1;
        for a in st.activated.iter_mut() { *a = false; }
        st.positions[1] = vec![[100.0, 0.0, 0.0]];
        st.positions[0] = vec![[100.0, 0.0, 0.0]];
        let before = hand(&st, 2);
        st.alive[1] = 0;
        st.dormant[1] = true;
        st.dormant_wounds[1] = vec![6];
        assert_eq!(super::reserve_presence(&st, 1), 6.0 * 0.5 * 3.0 / 4.0);
        assert!(hand(&st, 2) > before, "the arriving reserve lifts its side's control share");
        assert_eq!(hand(&st, 2) + hand(&st, 1), 1.0 + 0.0, "a zero-sum pair");
    }

    /// D12c: the attacker's fogged view prices the hidden markers at 1/n relic value (the mean) minus
    /// 1/n trap cost, not at the best marker as if it were the known relic.
    #[test]
    fn hidden_markers_are_priced_at_one_over_n_relic_and_one_over_n_trap() {
        let hidden = crate::state::Marker { secret_hidden: true, ..Default::default() };
        let mut st = role_state("extract", 1, 30.0, 0.0, hidden.clone());
        for (x, z) in [(0.0, 0.0), (0.0, 18.0)] {
            st.objectives.push(crate::state::Objective { pos: [x * crate::IN2M, 0.0, z * crate::IN2M], owner: 0 });
            st.markers_meta.push(hidden.clone());
        }
        let mean = (0.75 + 0.0 + 0.75) / 3.0;
        let want = 0.5 * (mean - super::TRAP_COST / 3.0) + 0.25;
        assert!((hand(&st, 1) - want).abs() < 1e-12, "{} vs {want}", hand(&st, 1));
        assert!(want < 0.5 * 0.75 + 0.25, "less than the peeking value of the nearest marker");
        st.markers_meta[0].secret = Some("relic".into());
        st.markers_meta[0].secret_hidden = false;
        assert_eq!(hand(&st, 1), 0.5 * 0.75 + 0.25, "a known relic ends the guessing");
        let mut one = role_state("extract", 1, 30.0, 0.0, hidden);
        one.attacker = 1;
        assert!((hand(&one, 1) - (0.5 * (0.75 - super::TRAP_COST) + 0.25)).abs() < 1e-12, "n = 1: the marker IS the relic or the trap");
    }

    #[test]
    fn secret_hidden_round_trips_and_stays_out_of_older_records() {
        let mut st = role_state("extract", 1, 0.0, 0.0, crate::state::Marker::default());
        assert!(crate::io::plain_of(&st)["markers_meta"][0].get("secret_hidden").is_none());
        st.markers_meta[0].secret_hidden = true;
        assert_eq!(crate::io::plain_of(&st)["markers_meta"][0]["secret_hidden"], serde_json::json!(true));
    }

    /// Plan D2-2: the role terms measure on the scored side's book board. An extract relic 2 in from the right edge on a
    /// gff table (48 x 48) is 2 in from its nearest edge, not 14 (the 72 x 48 default); a gf table scores byte-identical.
    #[test]
    fn d2_2_the_role_term_reads_the_book_board() {
        use crate::state::{Marker, Objective, Profiles};
        use crate::IN2M;
        use std::rc::Rc;
        let board = |sys: &str| {
            let mut st = crate::sim::tests::four_unit_line();
            st.player = vec![1, 1, 2, 2];
            st.scoring = Rc::from("extract");
            st.attacker = 1;
            st.objectives = vec![Objective { pos: [22.0 * IN2M, 0.0, 0.0], owner: 0 }];
            st.markers_meta = vec![Marker::default()];
            let mut p = st.profiles.list[0].clone();
            p.game_system = sys.into();
            st.profiles = Rc::new(Profiles { list: vec![p], index: Default::default() });
            st
        };
        let gff = super::role_term(&board("gff"), 1).unwrap();
        assert!((gff - (1.0 - 2.0 / 24.0)).abs() < 1e-12, "48 x 48: gap 2 in: {gff}");
        let gf = super::role_term(&board("gf"), 1).unwrap();
        assert!((gf - (1.0 - 14.0 / 24.0)).abs() < 1e-12, "72 x 48 as before: gap 14 in: {gf}");
        let def = super::role_term(&board("aofs"), 2).unwrap();
        assert!((def - 2.0 / 24.0).abs() < 1e-12, "the defender's mirror on aofs 48 x 48: {def}");
        // A mixed table: side 1 plays gff, side 2 gf - each side measures on its own book's board.
        let mut mixed = board("gff");
        let mut gf = mixed.profiles.list[0].clone();
        gf.game_system = "gf".into();
        let gff = mixed.profiles.list[0].clone();
        mixed.profiles = Rc::new(Profiles { list: vec![gff, gf], index: Default::default() });
        let r = &*mixed.roster;
        mixed.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile: vec![0, 0, 1, 1] });
        assert!((super::role_term(&mixed, 1).unwrap() - (1.0 - 2.0 / 24.0)).abs() < 1e-12, "side 1 on its gff 48 x 48");
        assert!((super::role_term(&mixed, 2).unwrap() - 14.0 / 24.0).abs() < 1e-12, "side 2 on its gf 72 x 48");
    }
}
