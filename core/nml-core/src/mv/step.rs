//! NML-1073 — the MOVE as the TABLE executes it, over a `State`: `charge_move`
//! (M5 D5-2, aimed at a target's near face) and `plain_move` (aimed at a
//! destination the caller picked), both through the one `Move::execute` body.
//!
//! The chain on the table is `_charge_move` (solo_controller.gd:8582, the aim)
//! -> `_move_toward` -> `Move::execute` (the band and the passes)
//! -> `Move::build_call` (the `plan_unit_step` call) -> the M4 port. This
//! file is that chain built from a `State` instead of from live `GameUnit`
//! nodes, so the fast core lands a charge where the table lands it and can
//! measure the arc the melee snap has to fit into (`last_move_remaining_in`
//! :8659 = the granted band minus the LONGEST single-model arc).
//!
//! Epoch-6 charges share the table's contact-aware final gate and budgeted snap.
//! Ordinary moves also run stall escalation and the gate-collapse ladder.
//! Epoch-6 ordinary moves also use the table's bounded boxed/sidestep escape.
//! The prewarm cache and regiment tray slide are outside this loose-model port. From `PENDING_EPOCH_AOFR_BLOCK_MOVE` an
//! AoF: Regiments block does not reach it: `plain_move` hands it to the block mover (`mv::block`).
//!
//! WALLS. `plan_unit_step` routes around `TerrainOverlay.get_wall_segments_world()`
//! and the act corpus carried none before rung D5-2a. `Terrain::walls_in` is
//! empty on such a corpus and the route then bends only around Impassable CELLS
//! — the caller says so out loud rather than pretending the board is clear.


use crate::activation::start_step;
use crate::geom::{self, V3};
use crate::sim::{acting_rules, ignores_difficult};
use crate::state::State;
use crate::terrain::{self, Terrain};
use crate::IN2M;
use crate::acts::{rule_on, EPOCH_133_REGROUP_BEST_EFFORT, EPOCH_6_TABLE_RULES, EPOCH_74_CLIMB_COST, EPOCH_8_PLANNER_MENU, EPOCH_73_V36, EPOCH_77_CHARGE_CAP,
    EPOCH_78_FLIER_CUT, EPOCH_87_WALKED_DANGEROUS, EPOCH_92_MELEE_CAUSES, EPOCH_93_DANGER_RULES_RIDER, EPOCH_94_PARITY_BATCH, EPOCH_164_CLIMB_LEDGES};

use super::cost::{
    ledge_cost, ledge_crossings_indexed, polyline_ledge_cost_dedup, trim_polyline_priced,
    trim_polyline_priced_strict, CellSet, Grid, Ledge, Wall, Zone, CLIMB_FREE_IN, LEDGE_CLIMB_MAX_IN, LEDGE_STOP_IN,
};
use super::tier::{tier_crossings, TierKind};
use super::charge_band::ChargeBand;
use super::close_route::Toll;
use super::entry::plan_unit_step_call;
use super::geom2::{self as g2, V2};
use super::io::{CallOpts, MoveCall};

mod way;

/// `SoloController.BOUNDS_MARGIN_M` :16 — models stay a hair inside the edge.
const BOUNDS_MARGIN_M: f64 = 0.02;
/// `SoloController.DIFFICULT_MOVE_CAP_IN` :67 — GF/AoF v3.5.1 p.11.
pub(crate) const DIFFICULT_MOVE_CAP_IN: f64 = 6.0;
/// #3090 (`EPOCH_93_DANGER_RULES_RIDER`): the sideways goal shifts tried, in order (table twin `DANGER_SIDESTEP_IN`).
const DANGER_SIDESTEP_IN: [f64; 24] = [0.5, -0.5, 1.0, -1.0, 1.5, -1.5, 2.0, -2.0, 2.5, -2.5, 3.0, -3.0, 3.5, -3.5,
    4.0, -4.0, 4.5, -4.5, 5.0, -5.0, 5.5, -5.5, 6.0, -6.0];
/// #3090: full plans at most in the sidestep; the rest is the cheap rigid sweep (table twin `DANGER_SIDESTEP_PLANS`).
const DANGER_SIDESTEP_PLANS: usize = 2;
/// #3090: the stop-short reach steps down by this much (table twin `DANGER_STOP_STEP_IN`).
const DANGER_STOP_STEP_IN: f64 = 0.5;
/// #3090 gain proxy: one expected wound is worth this much forward distance (table twin `DANGER_INCHES_PER_WOUND`).
const DANGER_INCHES_PER_WOUND: f64 = 6.0;
/// `SoloController.UNIT_SPACING_IN` :74.
const UNIT_SPACING_IN: f64 = 1.0;
/// `SeparationChecker.DEFAULT_BASE_RADIUS_M` separation_checker.gd:81.
const DEFAULT_BASE_RADIUS_M: f64 = 0.016;
/// `SoloController.OVERLAP_EPS_M` :154 — also the distance-truth trim's slack.
const OVERLAP_EPS_M: f64 = 0.0005;
/// `SoloController.GATE_SLACK_EPS_IN` :159 — the packed-contact epsilon every
/// gate displacement budget carries on top of its band slack.
const GATE_SLACK_EPS_IN: f64 = 0.05;
/// `mv::legal`'s base contact with an enemy (`CONTACT_IN`): a unit this close fights in melee and keeps no 1".
const REGROUP_CONTACT_IN: f64 = 0.05;
/// The furthest a model's landed trail may run past its band: the trim leaves `OVERLAP_EPS_M` (`trim_to_band`) and the
/// gate may still displace a full-band mover by `GATE_SLACK_EPS_IN` (`gate_caps`). The activation step's distance check
/// (`activation::check_move`) accepts exactly this, so a move this door lands is never refused there.
pub const DOOR_BAND_SLACK_IN: f64 = GATE_SLACK_EPS_IN + OVERLAP_EPS_M / IN2M;
/// `SoloController.CHARGE_CAP_MARGIN_IN` / `CHARGE_CAP_BISECT` (#183): a capped charge trail ends strictly inside
/// band + contact epsilon; twelve bisections on the pre-gate -> gated segment.
const CHARGE_CAP_MARGIN_IN: f64 = 0.001;
const CHARGE_CAP_BISECT: usize = 12;
/// `SeparationResolver.RESOLVE_EPSILON_INCHES` — the per-model snap leaves a mover behind below this overlap.
const SNAP_OVERLAP_TOL_IN: f64 = 0.01;
/// Inches below which a model has not moved.
pub(crate) const STANDS_IN: f64 = 0.01;
/// Rules 3.6: a ruin is Unstable for a model whose OWN move is longer than
/// this (an Advance of 6" never triggers it).
pub(super) const UNSTABLE_MOVE_IN: f64 = 6.0;
/// f32 trail coordinates round: a move of exactly 6" must not read as longer.
pub(super) const UNSTABLE_SLACK_IN: f64 = 1e-3;
/// The charge close-in, frozen in the EPOCH 113 BATCH (`acts::EPOCH_113_ZONE_LAYOUT`).
pub const EPOCH_113_CHARGE_CLOSE_IN: u32 = 113;
/// The revive coherency, frozen in the EPOCH 114 BATCH (`acts::EPOCH_114_ARRIVAL_LAYOUT`): a restored model's spot needs
/// coherency by plain distance only, as the book says; the anchor-to-spot wall line and the tier-level refusal of
/// `sim::revive_line_blocked` stop applying.
pub const EPOCH_114_REVIVE_COHERENCY: u32 = 114;
/// The pile-in's allowance (GF / AoF 3.6 Charge Moves), inches.
pub const PILE_IN_MAX_IN: f64 = 3.0;

#[cfg(test)]
thread_local! {
    /// Test-only knob: forces the S6 gate-collapse ladder below off (RED proof). Per thread, since tests run beside each other.
    static LADDER_DISABLED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// Test-only knob: forces the S7 stall escalation below off (RED proof). Per thread.
    static STALL_DISABLED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Whether a test on this thread has switched the S6 ladder off; never outside the test build.
pub(crate) fn ladder_disabled() -> bool {
    #[cfg(test)]
    {
        LADDER_DISABLED.get()
    }
    #[cfg(not(test))]
    {
        false
    }
}

/// Whether a test on this thread has switched the S7 escalation off; never outside the test build.
pub(crate) fn stall_disabled() -> bool {
    #[cfg(test)]
    {
        STALL_DISABLED.get()
    }
    #[cfg(not(test))]
    {
        false
    }
}

/// One model the charge displaces — `SoloController._moving_models` :5375 is the
/// unit's own alive models PLUS its attached heroes', one flat list.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Mover {
    pub unit: usize,
    pub model: usize,
}

/// What the charge move did.
#[derive(Clone, Debug)]
pub struct Landing {
    /// The small-base boxed probe consumed one controller-wide attempt.
    pub sidestep_spent: bool,
    /// False for legacy and charge results.
    pub shorten_covered: bool,
    pub movers: Vec<Mover>,
    /// Per-model resting place, WORLD metres, in `movers` order.
    pub end: Vec<V3>,
    /// `last_move_budget_in` :5060 — the band the move was actually granted
    /// (the p.11 cap may have cut it).
    pub budget_in: f64,
    /// The LONGEST single-model arc, in inches — what :8659 subtracts. The climb is movement spent (GF p.11): it joins the arc.
    pub arc_in: f64,
    /// `last_move_climb_in` — the largest climb any model's route paid over a container edge, 0 when none.
    pub climb_in: f64,
    /// Climb paid per mover, in trail order. Missing entries cost zero.
    pub climbs: Vec<f64>,
    /// `Move::crosses_dangerous` for each trail and radius, in `movers` order:
    /// did this model's ROUTE cross a DANGEROUS cell? Read off the trails at the
    /// same point the table reads them — after the distance-truth trim, BEFORE
    /// `retrace_to` rewrites them toward the gated endpoint. Always
    /// false for a Flying unit, which ignores terrain effects while moving (p.13).
    pub dangerous: Vec<bool>,
    /// The per-model polylines `last_move_paths` publishes: the route RETRACED to the gated endpoint (`retrace_to`).
    pub trails: Vec<Vec<V2>>,
    /// The `plan_unit_step` call this landing was solved from — the LAST one,
    /// so a p.11 re-plan reports the call it actually kept. `None` only when
    /// the bounds-clamped delta was zero and no call was ever made. Kept for
    /// the gate, which holds it against the recorded `moves_calls.jsonl` line.
    pub call: Option<MoveCall>,
    /// #183 (`EPOCH_77_CHARGE_CAP`): the charge arc cap slid at least one model back toward its pre-gate end.
    pub charge_cut: bool,
    /// What the table logs about this move. Metadata only: nothing above reads it.
    pub notes: MoveNotes,
    /// AoF: Regiments (`PENDING_EPOCH_AOFR_BLOCK_MOVE`): the unit and the block pose it ends in (`mv::block`), `None` for
    /// every loose move. `place` writes it with the ends.
    pub pose: Option<(usize, crate::state::RegimentPose)>,
    /// AoF: Regiments (`PENDING_EPOCH_AOFR_CHARGE_ALIGN`): what a block's charge hit (`mv::block`), else `None`.
    pub hit: Option<super::block::ChargeHit>,
}

/// The table's log of one move (see `MoveNotes`): clamp-note counts, the Dangerous count and its causes. Outcome-neutral
/// metadata for the move door; no recorded act reads it (ADR 0002), so it has no epoch of its own.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct MoveNotes {
    /// A marker order's granted band before any terrain cap (`way::marker_band`); the caller handed it the whole band.
    pub marker_band_in: Option<f64>,
    /// `gate::rest_legal_cut`: fliers cut back to their first rest-legal spot (Flying clamp note).
    pub flier_cut: usize,
    /// AIG-L6 `wall_true`: models kept on their own side of a wall (`wall_kept`).
    pub wall_kept: usize,
    /// AIG-L6b: models stopped short of a container or its wall (`container_cut`).
    pub container_cut: usize,
    /// #183: models the charge arc cap held at the band (`charge_cut` counted).
    pub charge_cut: usize,
    /// #183: the charge ended out of Unit Coherency (the "or as close as possible" note).
    pub charge_torn: bool,
    /// #3090 `danger_detour`: the sidestep or stop short the move ran on.
    pub detour: Option<Detour>,
    /// The band, inches, before the whole unit was shortened because its full move was torn or held back (`rescue_should_fire`);
    /// `None` when it was not. Below it the Difficult cap took nothing off. From `EPOCH_199_MARK_GRANTS`, older logs keep their words.
    pub shortened_from: Option<f64>,
    /// The stall escalation took the through-plan (`stall_through`, a `dangerous_why` cause).
    pub stall_through: bool,
    /// `through_toll_verdict` of that through-plan: (expected toll in wounds, cap), `None` when no route tests.
    /// The table refuses an AI crossing at toll >= cap; the core crosses (a free choice, D-PAR1).
    pub stall_toll: Option<(f64, f64)>,
    /// `goal_in_danger`: the goal lies in Dangerous ground, so the route could not go around.
    pub goal_in_danger: bool,
    /// The way to a marker leads through Dangerous ground, the way round costing more than the test is worth.
    pub way_through_danger: bool,
    /// `goal_in_unstable` (rules 3.6): a move over 6" whose rigid targets land in an Unstable ruin.
    pub goal_in_unstable: bool,
    /// `Move::danger_notes`: models that take the p.12 test (route, stood in it at the start, or the carried rule).
    pub dangerous_models: usize,
    /// Of those, models that stood in or at the field at the start (`stood`).
    pub stood: usize,
    /// The unit carries the Dangerous Terrain rule (`dangerous_debuff`).
    pub debuff: bool,
    /// `last_dangerous_dice`: Tough-weighted dice; rules 3.6: one die per wound the joined unit has left.
    pub dangerous_dice: i64,
    /// `last_dangerous_unstable_unit`: every counted model tests only for an Unstable ruin.
    pub unstable: bool,
    /// AoF: Regiments: the battle-log lines of the rules a block's move applied, each with the rule that spoke.
    pub lines: Vec<(&'static str, String)>,
    /// Models the charge close-in moved to finish this landing (`MoveRules::close_charge`).
    pub closed_in: usize,
    /// A charge whose members go each their own distance (`ChargeBand::own`).
    pub own: Vec<(usize, f64)>,
    pub models: Vec<(Mover, f64)>,
    /// Difficult Terrain applies even when the slowest model already had less than six inches.
    pub difficult_cap: bool,
}

/// #3090 `Move::danger_detour`'s clamp note.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Detour {
    /// The sideways goal shift in inches (+ = right of travel); 0 when the unit stops short instead.
    pub shift_in: f64,
    /// The reach the move ran on, of the reach it had (equal for a sidestep).
    pub reach_in: f64,
    pub of_in: f64,
    /// Stop short: the expected toll (wounds) that outweighed the distance given up; 0 for a sidestep.
    pub toll: f64,
    /// Only an Unstable ruin made the planned route Dangerous ("Unstable ruins", else "Dangerous ground").
    pub ruins: bool,
}

/// Answer of `MoveRules::charge_reach` (one-core-move MV-9b): whether the executable charge corridor reaches base
/// contact within the band judged (`band_in_used`, after the Difficult cap), with the measured arc, remaining band,
/// closest residual and the failing clause(s) (empty when reachable).
#[derive(Clone, Debug, PartialEq)]
pub struct ChargeReach {
    pub reaches: bool,
    pub band_in_used: f64,
    pub arc_in: f64,
    pub remaining_in: f64,
    pub residual_in: f64,
    pub failed_clauses: String,
}

impl Landing {
/// What the close-in may cross after this landing: a test it owes already opens the ruins, Dangerous ground only when no
/// other way is left (`MoveRules::close_charge`).
pub(crate) fn toll(&self) -> Toll {
    if self.notes.dangerous_dice > 0 { Toll::Unstable } else { Toll::Free }
}

    /// GF v3.6.1 p.1, Dangerous Terrain. A stationary landing owes no crossing test.
    /// Use the final slots after the gate, snap and close-in. The table measures a 3D
    /// Vector3 length in f32 before comparing it to the half-millimetre tolerance.
    /// None leaves the table untouched. Some(0) lands a move on safe ground.
    pub fn landed_dangerous(&self, state: &State) -> Option<usize> {
        self.movers.iter().zip(&self.end).any(|(&m, &end)| {
            f64::from(geom::length(geom::sub(end, pos_of(state, m)))) > OVERLAP_EPS_M
        }).then_some(self.notes.dangerous_models)
    }

    /// Judge the computer's walk just like a drop. A pivot keeps the facing and loses the tiny leg with its crossing test.
    pub fn settle_block_turn(&mut self, state: &State, declared: i64, rules_epoch: u32) -> bool {
        let Some((u, pose)) = self.pose else { return false };
        let to = crate::activation::BlockPose { anchor: pose.anchor, facing_rad: pose.facing_rad, ranks: None, walk: None };
        let placed: Vec<_> = self.end.iter().copied().map(geom::to_f64).collect();
        let Some((turn, at)) = crate::activation::block_turn::turned(state, u, declared, &placed, Some(to), rules_epoch) else { return false };
        self.pose = Some((u, crate::state::RegimentPose { anchor: turn.anchor, ..pose }));
        self.end = at.into_iter().map(geom::to_f32).collect();
        self.arc_in = 0.0;
        self.climb_in = 0.0;
        self.trails.iter_mut().for_each(Vec::clear);
        self.dangerous.fill(false);
        self.notes.dangerous_models = 0;
        self.notes.dangerous_dice = 0;
        true
    }

    /// Writes this landing into `state`: every mover at its end and, for a regiment block, the pose it ends in.
    pub fn place(&self, state: &mut State) {
        for (m, p) in self.movers.iter().zip(&self.end) {
            state.positions[m.unit][m.model] = geom::to_f64(*p);
        }
        if let Some((u, pose)) = self.pose {
            state.regiment[u] = Some(pose);
        }
    }

    /// After a loss on the way: where each model still standing in `now` stood in `start`, before the move (movers order). A
    /// loss renumbers the models, the spot each landed on tells them apart. `None` when nobody was lost.
    pub(crate) fn origins_left(&self, start: &State, now: &State, si: usize) -> Option<Vec<[f64; 3]>> {
        let left = movers_of(now, si);
        if left.len() == self.movers.len() { return None; }
        left.iter().map(|m| self.movers.iter().zip(&self.end)
            .find(|(o, e)| o.unit == m.unit && geom::to_f64(**e) == now.positions[m.unit][m.model])
            .map(|(o, _)| start.positions[o.unit][o.model])).collect()
    }

    pub(crate) fn landed(&self) -> impl Iterator<Item = (Mover, [f64; 3])> + Clone + '_ {
        self.movers.iter().zip(&self.end).map(|(m, e)| (*m, geom::to_f64(*e)))
    }

    pub(crate) fn spend_sidestep(&self, state: &mut State) {
        if self.sidestep_spent { state.sidestep_budget.spend(state.round); }
    }

    /// Post-charge snap result: None when the stage is not entered.
    pub fn snap_charge(&mut self, state: &State, target: usize, rules_epoch: u32) -> Option<f64> {
        self.snap_charge_with(state, None, 0, target, rules_epoch)
    }

    /// From `PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT`: `snap_charge` with the board, so the last step into contact is held
    /// to the 6" Difficult Terrain cap (`si` = the acting unit of `self.movers`).
    pub fn snap_charge_on(&mut self, state: &State, t: &Terrain, si: usize, target: usize, rules_epoch: u32) -> Option<f64> {
        self.snap_charge_with(state, Some(t), si, target, rules_epoch)
    }

    fn snap_charge_with(&mut self, state: &State, t: Option<&Terrain>, si: usize, target: usize, rules_epoch: u32) -> Option<f64> {
        if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) { return None; }
        if let Some((u, _)) = self.pose {
            let mut landed = state.clone();
            self.place(&mut landed);
            if let Some(snap) = super::block::block_snap(&landed, u, target, rules_epoch) { return Some(snap); }
        }
        let pose = ChargePose { state, positions: &self.end };
        if rule_on(rules_epoch, EPOCH_77_CHARGE_CAP) { // #183: each model spends its OWN leftover (GF 3.6 p.9)
            let (snap, delta, moving) = pose.snap_per_model(&self.movers, &movers_of(state, target), &self.arcs(), &self.band(), t, si, rules_epoch, None)?;
            for (p, _) in self.end.iter_mut().zip(&moving).filter(|(_, m)| **m) { *p = geom::add(*p, delta); }
            return Some(snap);
        }
        let (snap, delta) = pose.snap(&self.movers, &movers_of(state, target), self.remaining_in())?;
        for p in &mut self.end { *p = geom::add(*p, delta); }
        Some(snap)
    }

    /// #183: each mover's own published trail length plus its climb (inches), 0 for a mover without one. A landing the close-in finished has
    /// spent the whole band: every model stands as close as that allows, and the trails do not know its last way.
    pub fn arcs(&self) -> Vec<f64> {
        if self.notes.closed_in > 0 {
            let band = self.band();
            return self.movers.iter().map(|m| band.mover(*m)).collect();
        }
        (0..self.movers.len()).map(|i| {
            self.trails.get(i).map_or(0.0, |t| g2::polyline_length(t)) + self.climbs.get(i).copied().unwrap_or_default()
        }).collect()
    }

    /// How far each mover has gone, the last step into contact (`snap_charge_on`) included, inches.
    fn gone_in(&self, state: &State, t: &Terrain) -> Vec<f64> {
        let last = |i: usize, m: &Mover| self.trails.get(i).and_then(|w| w.last().copied()).unwrap_or_else(|| t.to_inch(pos_of(state, *m)));
        self.arcs().iter().zip(&self.movers).enumerate().map(|(i, (arc, m))| arc + g2::length(g2::sub(t.to_inch(self.end[i]), last(i, m)))).collect()
    }

    /// The distance this landing had, member by member.
    pub fn band(&self) -> ChargeBand { ChargeBand { far_in: self.budget_in, own: self.notes.own.clone(), models: self.notes.models.clone() } }

    /// `SoloController.last_move_remaining_in` :8659-8667.
    pub fn remaining_in(&self) -> f64 {
        (self.budget_in - self.arc_in).max(0.0)
    }
}

fn radius_of(state: &State, m: Mover) -> f64 {
    state.radii[m.unit].get(m.model).copied().unwrap_or(DEFAULT_BASE_RADIUS_M)
}

fn pos_of(state: &State, m: Mover) -> V3 {
    geom::to_f32(state.positions[m.unit][m.model])
}

/// `_moving_models` :5375 — own models first, then each attached hero's.
pub(crate) fn movers_of(state: &State, u: usize) -> Vec<Mover> {
    movers(state, u).collect()
}

pub(crate) fn movers(state: &State, u: usize) -> impl Iterator<Item = Mover> + '_ {
    std::iter::once(u).chain(state.attached[u].iter().copied())
        .flat_map(move |unit| (0..state.positions[unit].len()).map(move |model| Mover { unit, model }))
}

/// `SoloController.unit_centre` :8510 — the unit's OWN alive models, falling
/// back to its attached heroes' when the hero is the sole survivor.
pub(crate) fn unit_centre(state: &State, u: usize) -> V3 {
    if !state.positions[u].is_empty() {
        return geom::centre(&state.positions[u]);
    }
    let mut pts: Vec<[f64; 3]> = Vec::new();
    for &h in state.attached[u].iter() {
        pts.extend_from_slice(&state.positions[h]);
    }
    geom::centre(&pts)
}

/// `SoloController.nearest_charge_vector` :8550 — the smallest base-EDGE gap
/// (inches) over all charger/target model pairs and the unit table-plane
/// direction from that charger model toward that target model.
fn nearest_charge_vector(state: &State, from: &[Mover], to: &[Mover]) -> (f64, V2) {
    ChargePose { state, positions: &[] }.nearest(from, to)
}

/// GF 3.6.1 p.1 Movement 107–112, Difficult Terrain 143–145 and Melee 152–155:
/// a charge reaches base contact only when a charger base is within the band.
/// The declaration gate's probe permission is the table's `gap != INF and
/// dir != ZERO` over the nearest shape pair (`CoreActivation.charge_gate`):
/// missing bases and coincident/tiny centres keep the degenerate fallback.
pub fn charge_needs_probe(state: &State, si: usize, ti: usize) -> bool {
    if si >= state.units() || ti >= state.units() {
        return false;
    }
    let (gap, dir) = nearest_charge_vector(state, &movers_of(state, si), &movers_of(state, ti));
    gap.is_finite() && dir != [0.0, 0.0]
}

/// The same footprint query serves charge aim and the final post-move snap.
struct ChargePose<'a> {
    state: &'a State,
    positions: &'a [V3],
}

impl ChargePose<'_> {
fn nearest(&self, from: &[Mover], to: &[Mover]) -> (f64, V2) {
    let state = self.state;
    let mut best_gap = f64::INFINITY;
    let mut best_dir: V2 = [0.0, 0.0];
    for (i, cm) in from.iter().enumerate() {
        let c = self.positions.get(i).copied().unwrap_or_else(|| pos_of(state, *cm));
        let rc = radius_of(state, *cm);
        let sc = state.shape_at(cm.unit, cm.model);
        for em in to {
            let e = pos_of(state, *em);
            // D5-2b: :8573 asks `SeparationChecker.edge_distance`, i.e. the base
            // SHAPE. The circumscribing circle read an oval target 0.4-1.4"
            // closer than the table did, and `travel = min(band, gap)` below
            // aimed the whole charge that much short. Round bases delegate to
            // the arithmetic this line always ran.
            let gap =
                geom::pair_gap_m(c, rc, sc, e, radius_of(state, *em), state.shape_at(em.unit, em.model))
                    / IN2M;
            if gap < best_gap {
                best_gap = gap;
                best_dir = [e[0] - c[0], e[2] - c[2]];
            }
        }
    }
    if g2::length(best_dir) < 0.00001 {
        return (best_gap, [0.0, 0.0]);
    }
    (best_gap, g2::normalized(best_dir))
}

/// #183 `SoloController.snap_charge_per_model`: the picked model closes its residual, movers whose own leftover covers
/// the snap go with it, one that would land on a staying or foreign base stays (fixed point, lowest index first).
/// `(snap, delta, moving)`; snap < 0 = the residual when no model may close or the picked one must stay. `tried` (a charge put
/// down by hand): the models that had to stay already; the next one whose own step reaches is picked instead.
#[allow(clippy::too_many_arguments)]
fn snap_per_model(&self, from: &[Mover], to: &[Mover], arcs: &[f64], band: &ChargeBand, t: Option<&Terrain>, acting: usize,
    rules_epoch: u32, tried: Option<&[usize]>) -> Option<(f64, V3, Vec<bool>)> {
    let (state, n, eps) = (self.state, from.len(), crate::sim::BASE_CONTACT_EPSILON_IN);
    let at = |i: usize| self.positions.get(i).copied().unwrap_or_else(|| pos_of(state, from[i]));
    let near: Vec<(f64, V2)> = (0..n).map(|i| ChargePose { state, positions: &[at(i)] }.nearest(&from[i..=i], to)).collect();
    let res: Vec<f64> = near.iter().map(|g| g.0).collect();
    let low = res.iter().copied().fold(f64::INFINITY, f64::min);
    if low > crate::sim::MELEE_ENGAGE_IN { return None; }
    let stay = |snap: f64| Some((snap, [0.0; 3], vec![false; n]));
    let bands: Vec<f64> = from.iter().map(|m| band.mover(*m)).collect();
    let mut open = res.clone();
    tried.into_iter().flatten().for_each(|&i| open[i] = f64::INFINITY);
    let Some(p) = snap_pick(&open, arcs, &bands).filter(|&p| near[p].1 != [0.0, 0.0]) else { return stay(-low); };
    let gap = res[p];
    if gap <= eps { return stay(0.0); }
    let delta = geom::mul([near[p].1[0], 0.0, near[p].1[1]], gap * IN2M);
    let mut moving: Vec<bool> = (0..n).map(|i| (bands[i] - arcs.get(i).copied().unwrap_or(0.0)).max(0.0) + eps >= gap).collect();
    let si = from[0].unit;
    let ext: Vec<Mover> = (0..state.units()).filter(|&u| u != si && state.attached_to[u] != Some(si)
        && !state.dormant[u] && !state.aircraft[u]).flat_map(|u| (0..state.positions[u].len()).map(move |model| Mover { unit: u, model })).collect();
    let overlap = |a: V3, ma: Mover, b: V3, mb: Mover| geom::pair_gap_m(a, radius_of(state, ma), state.shape_at(ma.unit, ma.model),
        b, radius_of(state, mb), state.shape_at(mb.unit, mb.model)) / IN2M < -SNAP_OVERLAP_TOL_IN;
    let step_in = geom::length(delta) as f64 / IN2M;
    let gone = |i: usize| arcs.get(i).copied().unwrap_or(0.0);
    let first: Vec<f64> = from.iter().map(|m| start_step::own_of(state, acting, m.unit, rules_epoch)).collect();
    loop {
        let end = |i: usize, mv: &[bool]| if mv[i] { geom::add(at(i), delta) } else { at(i) };
        let crosses = |i: usize, mv: &[bool]| mv[i] && t.is_some_and(|t| start_step::used_up(at(i), geom::add(at(i), delta), first[i] - gone(i), step_in)
            .is_some_and(|from_m| contact_over_difficult_cap(state, t, MoveRules { rules_epoch }.mover_rules(state, acting, &from[i]), from[i], from_m, geom::add(at(i), delta), rules_epoch)));
        let touched = (0..n).any(|i| crosses(i, &moving));
        let own_over = |i: usize| gone(i) + step_in > DIFFICULT_MOVE_CAP_IN + first[i] + eps;
        let over = touched && (0..n).any(|j| if moving[j] { own_over(j) } else { gone(j) > DIFFICULT_MOVE_CAP_IN + first[j] + eps });
        let over_cap = |i: usize| over && crosses(i, &moving);
        let drop = (0..n).find(|&i| i != p && moving[i] && over_cap(i))
            .or_else(|| (0..n).find(|&i| touched && moving[i] && own_over(i)))
            .or_else(|| (0..n).find(|&i| moving[i] && (over_cap(i)
            || (0..n).any(|j| !moving[j] && overlap(end(i, &moving), from[i], at(j), from[j]))
            || ext.iter().any(|e| overlap(end(i, &moving), from[i], pos_of(state, *e), *e)))));
        match drop {
            None => break,
            Some(d) if d == p => return tried.and_then(|tried| self.snap_per_model(from, to, arcs, band, t, acting, rules_epoch, Some(&[tried, &[p]].concat())))
                .filter(|next| next.0 >= 0.0).or_else(|| stay(-gap)),
            Some(d) => moving[d] = false,
        }
    }
    Some((gap, delta, moving))
}

fn snap(&self, from: &[Mover], to: &[Mover], remaining_in: f64) -> Option<(f64, V3)> {
    let (gap, dir) = self.nearest(from, to);
    if gap > crate::sim::MELEE_ENGAGE_IN { return None; }
    let eps = crate::sim::BASE_CONTACT_EPSILON_IN;
    if gap <= eps || !gap.is_finite() || dir == [0.0, 0.0] {
        return Some((0.0, [0.0; 3]));
    }
    if gap > remaining_in + eps { return Some((-gap, [0.0; 3])); }
    Some((gap, geom::mul([dir[0], 0.0, dir[1]], gap * IN2M)))
}
}

/// #183 (`EPOCH_77_CHARGE_CAP`) `SoloController.charge_snap_pick`: among models whose own trail fits the band, within the
/// engage ring and whose OWN leftover covers the residual, the one with the smallest residual.
pub fn snap_pick(residuals: &[f64], arcs: &[f64], bands: &[f64]) -> Option<usize> {
    let eps = crate::sim::BASE_CONTACT_EPSILON_IN;
    let mut best: Option<usize> = None;
    for (i, ((&res, &arc), &band_in)) in residuals.iter().zip(arcs).zip(bands).enumerate() {
        if arc <= band_in + eps && res <= crate::sim::MELEE_ENGAGE_IN && res <= (band_in - arc).max(0.0) + eps
            && best.is_none_or(|b| res < residuals[b]) { best = Some(i); }
    }
    best
}

/// `SoloController._clamp_to_bounds` :8879, `half` in METRES: a point kept 2 cm inside the table edge.
pub fn clamp_to_bounds(p: V3, half: [f64; 2]) -> V3 {
    let cl = |v: f32, lim: f64| -> f32 { v.max(-(lim as f32)).min(lim as f32) };
    [cl(p[0], half[0] - BOUNDS_MARGIN_M), p[1], cl(p[2], half[1] - BOUNDS_MARGIN_M)]
}

/// `SoloController._axis_scale` :8896.
fn axis_scale(start: f64, d: f64, limit: f64) -> f64 {
    let dest = start + d;
    if dest.abs() <= limit || d.abs() < 1e-5 {
        return 1.0;
    }
    let bound = if dest > 0.0 { limit } else { -limit };
    ((bound - start) / d).clamp(0.0, 1.0)
}

/// `SoloController._clamp_delta_to_bounds` :8886.
pub(crate) fn clamp_delta_to_bounds(pos: &[V3], delta: V3, half: [f64; 2]) -> V3 {
    let mut scale = 1.0f64;
    for p in pos {
        scale = scale.min(axis_scale(p[0] as f64, delta[0] as f64, half[0] - BOUNDS_MARGIN_M));
        scale = scale.min(axis_scale(p[2] as f64, delta[2] as f64, half[1] - BOUNDS_MARGIN_M));
    }
    geom::mul(delta, scale.clamp(0.0, 1.0))
}

/// GF 3.6.1 p.2 Aircraft: straight Advance, ignoring units and terrain. The caller chooses
/// the heading and flight budget. Scale the entire formation together at the table edge.
/// Keep both vector multiplies: each rounds to f32 before the next operation.
pub fn aircraft_trails(starts: &[V3], heading: V2, move_in: f64, half_m: [f64; 2]) -> Vec<[V3; 2]> {
    let inches = geom::mul([heading[0], 0.0, heading[1]], move_in);
    let delta = clamp_delta_to_bounds(starts, geom::mul(inches, IN2M), half_m);
    starts.iter().map(|&p| [p, geom::add(p, delta)]).collect()
}

/// Fraction of the straight run available to the whole formation and signed clearance (m)
/// at the requested endpoint. Project each ellipse onto the table axes, including its turn.
pub fn aircraft_lane(bases: &[crate::combat::ContactBase], delta: V3, half: [f64; 2]) -> (f64, f64) {
    let (mut scale, mut margin) = (1.0_f64, f64::INFINITY);
    for b in bases {
        let [rx, rz] = match b.foot {
            geom::Footprint::Round(r) => [r, r],
            geom::Footprint::Rect { sx, sz, yaw } => {
                let (s, c) = f64::from(yaw).sin_cos();
                [sx * c.abs() + sz * s.abs(), sx * s.abs() + sz * c.abs()]
            }
            geom::Footprint::Oval { sx, sz, yaw } => {
                let (s, c) = f64::from(yaw).sin_cos();
                [(sx * c).hypot(sz * s), (sx * s).hypot(sz * c)]
            }
        };
        for (i, limit) in [(0, half[0] - rx), (2, half[1] - rz)] {
            let (p, d) = (b.at[i], f64::from(delta[i]));
            margin = margin.min(limit - (p + d).abs());
            if d != 0.0 { scale = scale.min((limit - p * d.signum()) / d.abs()); }
        }
    }
    (scale.max(0.0), margin)
}

/// Allow a tenth of a micrometre for the rounding of an f32 landing.
pub fn aircraft_on_board(bases: &[crate::combat::ContactBase], half: [f64; 2]) -> bool {
    !bases.is_empty() && aircraft_lane(bases, [0.0; 3], half).1 >= -1e-7
}

pub(crate) fn aircraft_bases(state: &State, u: usize) -> Vec<crate::combat::ContactBase> {
    let movers = movers_of(state, u);
    let placed: Vec<[f64; 3]> = movers.iter().map(|m| state.positions[m.unit][m.model]).collect();
    aircraft_bases_at(state, &movers, &placed)
}

/// The moving bases of `movers` placed at `placed`, as the release check reads an Aircraft on the table.
pub(crate) fn aircraft_bases_at(state: &State, movers: &[Mover], placed: &[[f64; 3]]) -> Vec<crate::combat::ContactBase> {
    movers.iter().zip(placed).map(|(m, &at)| crate::combat::ContactBase {
        at, foot: state.shape_at(m.unit, m.model).footprint(radius_of(state, *m)),
    }).collect()
}

/// Aircraft run with live bases from epoch 199, legacy `aircraft_trails` otherwise (own models first, then
/// each attached hero's) as a `Landing` the legality checker can judge. `budget_in` is the mandatory length; `arc_in` the
/// longest model shift; no climb, no Dangerous test (GF 3.6.1 p.2 Aircraft: ignores units and terrain while moving and
/// stopping). `trails` stay empty: the door publishes each model's straight start-end pair itself.
pub fn aircraft_landing(state: &State, u: usize, heading: V2, move_in: f64, half_m: [f64; 2],
    bases: Option<&[crate::combat::ContactBase]>) -> Landing {
    let movers = movers_of(state, u);
    let starts: Vec<V3> = movers.iter().map(|&m| pos_of(state, m)).collect();
    let end: Vec<V3> = if let Some(bases) = bases {
        let run = geom::mul(geom::mul([heading[0], 0.0, heading[1]], move_in), IN2M);
        let delta = geom::mul(run, aircraft_lane(bases, run, half_m).0);
        starts.iter().map(|&p| geom::add(p, delta)).collect()
    } else {
        aircraft_trails(&starts, heading, move_in, half_m).into_iter().map(|[_, e]| e).collect()
    };
    let arc_in = starts.iter().zip(&end).map(|(&a, &b)| f64::from(geom::length(geom::sub(b, a))) / IN2M).fold(0.0, f64::max);
    Landing { sidestep_spent: false, shorten_covered: false, dangerous: vec![false; movers.len()], trails: Vec::new(),
        movers, end, budget_in: move_in, arc_in, climb_in: 0.0, climbs: vec![], call: None, charge_cut: false, notes: MoveNotes::default(), pose: None, hit: None }
}

/// `MoveIntent.plan_unit_move` move_intent.gd:49 — anchor, clamp, rigid delta.
fn plan_unit_move(pos: &[V3], target: V3, max_in: f64) -> V3 {
    if pos.is_empty() {
        return [0.0, 0.0, 0.0];
    }
    let owned: Vec<[f64; 3]> = pos.iter().map(|p| geom::to_f64(*p)).collect();
    let anchor = geom::centre(&owned);
    let to: V3 = [target[0] - anchor[0], 0.0, target[2] - anchor[2]];
    let dist = geom::length(to) as f64;
    let max_m = max_in * IN2M;
    let dest = if dist <= max_m || dist < 0.0001 {
        [target[0], anchor[1], target[2]]
    } else {
        geom::add(anchor, geom::mul(geom::normalized(to), max_m))
    };
    [dest[0] - anchor[0], 0.0, dest[2] - anchor[2]]
}

/// `targets_in` with `terrain::is_difficult` or `terrain::is_dangerous` — would the
/// RIGID move's per-model targets land (base edge included) in that class?
fn targets_in(
    pos: &[V3],
    goal: V3,
    reach_in: f64,
    radius_m: f64,
    t: &Terrain,
    half: [f64; 2],
    class: fn(i32) -> bool,
) -> bool {
    if !t.is_valid() {
        return false;
    }
    let delta = clamp_delta_to_bounds(pos, plan_unit_move(pos, goal, reach_in), half);
    pos.iter().any(|p| terrain::base_in_terrain(geom::add(*p, delta), radius_m, t, class))
}

/// #3090 (`EPOCH_93_DANGER_RULES_RIDER`, `goal_in` with `terrain::is_dangerous`): does the unit's own GOAL, its centre at the
/// end of the rigid move, land (base edge included) in that class? One model's rigid corner no longer decides.
fn goal_in(pos: &[V3], goal: V3, reach_in: f64, radius_m: f64, t: &Terrain, half: [f64; 2], class: fn(i32) -> bool) -> bool {
    if !t.is_valid() || pos.is_empty() {
        return false;
    }
    let delta = clamp_delta_to_bounds(pos, plan_unit_move(pos, goal, reach_in), half);
    let owned: Vec<[f64; 3]> = pos.iter().map(|p| geom::to_f64(*p)).collect();
    terrain::base_in_terrain(geom::add(geom::centre(&owned), delta), radius_m, t, class)
}

/// `terrain_cells` — the typed 3" cell grid plus its avoid set.
fn terrain_cells(t: &Terrain, board: [f64; 2], avoid_diff: bool, avoid_dang: bool) -> (Grid, CellSet) {
    let mut grid = Grid::default();
    let mut avoid = CellSet::default();
    if !t.is_valid() {
        return (grid, avoid);
    }
    let nx = ((board[0] / terrain::CELL_IN).ceil() as i64).max(1);
    let ny = ((board[1] / terrain::CELL_IN).ceil() as i64).max(1);
    for cy in 0..ny {
        for cx in 0..nx {
            let c = [
                ((cx as f64 + 0.5) * terrain::CELL_IN) as f32,
                ((cy as f64 + 0.5) * terrain::CELL_IN) as f32,
            ];
            let ty = t.type_at(t.from_inch(c, 0.0));
            if ty == terrain::NONE {
                continue;
            }
            let cell = (cx as i32, cy as i32);
            grid.insert(cell, ty as i64);
            if (avoid_diff && terrain::is_difficult(ty)) || (avoid_dang && terrain::is_dangerous(ty)) {
                avoid.insert(cell);
            }
        }
    }
    (grid, avoid)
}

/// The 1"-cell sweep `avoid_fine` and `forbid_cells` in `Move::build_call`
/// share: the move's own AABB plus a margin, clamped to the board, one
/// predicate per cell CENTRE in world metres.
fn fine_cells(
    mpos: &[V2],
    mdelta: V2,
    board: [f64; 2],
    margin_in: f64,
    t: &Terrain,
    hit: &dyn Fn(V3) -> bool,
) -> CellSet {
    let mut out = CellSet::default();
    if !t.is_valid() || mpos.is_empty() {
        return out;
    }
    let (mut lo, mut hi) = ([f64::INFINITY; 2], [f64::NEG_INFINITY; 2]);
    for p in mpos {
        for q in [*p, g2::add(*p, mdelta)] {
            for a in 0..2 {
                lo[a] = lo[a].min(q[a] as f64);
                hi[a] = hi[a].max(q[a] as f64);
            }
        }
    }
    let cell = super::PLAN_CELL_IN;
    let nx = ((board[0] / cell).ceil() as i64).max(1);
    let ny = ((board[1] / cell).ceil() as i64).max(1);
    let span = |v: f64, n: i64| -> i64 { ((v / cell).floor() as i64).clamp(0, n - 1) };
    let (x0, x1) = (span(lo[0] - margin_in, nx), span(hi[0] + margin_in, nx));
    let (y0, y1) = (span(lo[1] - margin_in, ny), span(hi[1] + margin_in, ny));
    for cy in y0..=y1 {
        for cx in x0..=x1 {
            let c = [((cx as f64 + 0.5) * cell) as f32, ((cy as f64 + 0.5) * cell) as f32];
            if hit(t.from_inch(c, 0.0)) {
                out.insert((cx as i32, cy as i32));
            }
        }
    }
    out
}

/// Every position in a table-era planner call uses the same float32 frame.
/// Mixing slot centres with differently rounded obstacle centres can change
/// the route even when the two centres are only one ULP apart.
fn planner_point(p: V3, t: &Terrain, rules_epoch: u32) -> V2 {
    if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        super::gate::from_world_f32([p[0], p[2]], t.board_in())
    } else {
        t.to_inch(p)
    }
}

/// `_spacing_zones_world` :5232, already in the planner's inch frame: one circle
/// per alive model of every OTHER on-table unit. The charge target and its
/// attached heroes get a BODY-ONLY zone (no 1" buffer) — a charge may end in
/// base contact with its own target but never move through it (p.7). A
/// non-charge move passes `None` (:6187 hands the planner `charge_target if
/// allow_contact else null`) and every unit keeps its full 1" buffer.
fn spacing_zones(
    state: &State,
    t: &Terrain,
    si: usize,
    ci: Option<usize>,
    own_r_m: f64,
    rules_epoch: u32,
) -> Vec<Zone> {
    let member = |u: usize, host: usize| u == host || state.attached_to[u] == Some(host);
    let mut zones = Vec::new();
    for gu in 0..state.units() {
        if member(gu, si) || state.dormant[gu] || state.aircraft[gu] {
            continue;
        }
        let buffer_m =
            if ci.is_some_and(|c| member(gu, c)) { 0.0 } else { UNIT_SPACING_IN * IN2M };
        for m in 0..state.positions[gu].len() {
            let r = radius_of(state, Mover { unit: gu, model: m });
            zones.push(Zone {
                c: planner_point(pos_of(state, Mover { unit: gu, model: m }), t, rules_epoch),
                r: (r + buffer_m + own_r_m) / IN2M,
                whole_leg: rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS),
            });
        }
    }
    zones
}

/// Everything one move's plan passes need that does not change between them —
/// the two passes differ ONLY in the granted band and the avoid-difficult flag
/// (`Move::execute`), so those two stay arguments and the rest lives
/// here instead of in a sixteen-parameter signature. `plan_once` (below) reads
/// none of this as charge-specific, so a future non-charge caller builds one of
/// these too — only `allow_contact` tells `build_call` which move it is.
#[derive(Clone)]
struct Move<'a> {
    /// Individual walk limits in mover order, empty where the common route fits everyone.
    limits: &'a [f64],
    rules_epoch: u32,
    state: &'a State,
    t: &'a Terrain,
    si: usize,
    /// The charge target — `None` for a non-charge move, which has none
    /// (the legacy `charge_target` argument defaults to `null`, see `Move::ci`).
    ci: Option<usize>,
    movers: Vec<Mover>,
    /// `_positions_of(models)` :4772, world metres, in `movers` order.
    pos: Vec<V3>,
    /// `_charge_move`'s aim, already bounds-clamped.
    goal: V3,
    /// The way to a marker goal (`way`); `None` everywhere else, and the move aims at `goal` itself.
    way: Option<way::Way>,
    /// `_move_base_radius_m(_moving_models(unit))` :5195.
    own_r_m: f64,
    avoid_dang: bool,
    flying: bool,
    /// `is_traversal(unit)` :5586 — may move THROUGH friendly and enemy bases.
    /// The plan call reads it as `zones_rest_only`; `mv::gate`'s wall clamp
    /// reads it as the exemption from its base-crossing half.
    traversal: bool,
    ignores_difficult: bool,
    /// The table's half extents in METRES.
    half: [f64; 2],
    fast_planner: bool,
    guard: i64,
    /// A charge may end in base contact with `ci`'s target (p.7); a non-charge
    /// move may not (`MoveCall.allow_contact`, io.rs:339). Charge = true.
    allow_contact: bool,
    /// Player Auto order (one-core-move OD-M1 (a)): never re-aimed around Dangerous ground (`danger_detour` skipped).
    player: bool,
    /// [Difficult, Dangerous or ruined] ground is planned like open ground: the shortest way, through it (`charge_eval`).
    open: [bool; 2],
}

/// `Move::build_call` — the walls the solve sees and the container edges it climbs instead (heights B2,
/// GF p.11). From `EPOCH_73_V36` a container's edges leave the walls and are priced as ledges: a leg over one pays
/// its height, a model never ends mid-climb. Flying ignores walls and climbs alike (:6157).
pub(crate) fn walls_and_ledges_of(t: &Terrain, flying: bool, rules_epoch: u32) -> (Vec<Wall>, Vec<Ledge>) {
    if flying {
        return (Vec::new(), Vec::new());
    }
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return (t.walls_in().to_vec(), Vec::new());
    }
    let (mut walls, edges) = t.walls_and_ledges();
    let mut ledges: Vec<Ledge> = edges.iter().map(|e| Ledge { a: e[0], b: e[1], dy_in: terrain::CONTAINER_HEIGHT_IN }).collect();
    // Heightfield plan step 11 (`EPOCH_94_PARITY_BATCH`, a board with `tiers`): a cliff is a wall both ways, a ladder is a
    // climb priced at its rise (the 3 in cap above joins the walls). A flat board has no tier edges: nothing is added.
    if rule_on(rules_epoch, EPOCH_94_PARITY_BATCH) {
        walls.extend(t.tier_walls_in());
        ledges.extend(t.tier_ledges_in().into_iter().map(|(s, dy_in)| Ledge { a: s[0], b: s[1], dy_in }));
    }
    if rule_on(rules_epoch, EPOCH_164_CLIMB_LEDGES) {
        let (extra_ledges, extra_walls) = t.extra_ledges_world_m();
        walls.extend(extra_walls.into_iter().map(|w| [t.to_inch([w[0][0], 0.0, w[0][1]]), t.to_inch([w[1][0], 0.0, w[1][1]])]));
        ledges.extend(extra_ledges.into_iter().map(|l| Ledge { a: t.to_inch([l.a[0], 0.0, l.a[1]]), b: t.to_inch([l.b[0], 0.0, l.b[1]]), dy_in: l.dy_in }));
    }
    (walls, ledges)
}

/// Each mover's own arc in inches, with its unit, off the landing's trails (table inches), its climbs in it as `arc_in` counts them.
pub(crate) fn arcs_by_mover(land: &Landing, t: &Terrain, flies: impl Fn(usize) -> bool, rules_epoch: u32) -> Vec<(usize, f64)> {
    let ledges = walls_and_ledges_of(t, false, rules_epoch).1;
    let climbed = |u, leg: &[V2]| if flies(u) { 0.0 } else { leg.windows(2).map(|w| ledge_cost(w[0], w[1], &ledges)).sum() };
    land.movers.iter().zip(&land.trails).map(|(m, leg)| (m.unit, g2::polyline_length(leg) + climbed(m.unit, leg))).collect()
}

/// `world_ledges_of` — the climbs in the table's world frame (metres), for the trims, the gate slack and the core's
/// move check. Empty below `EPOCH_74_CLIMB_COST` and for a Flying unit, so every flat trim stays byte-identical.
pub(crate) fn world_ledges_of(t: &Terrain, flying: bool, rules_epoch: u32) -> Vec<Ledge> {
    if !rule_on(rules_epoch, EPOCH_74_CLIMB_COST) {
        return Vec::new();
    }
    let board = t.board_in();
    walls_and_ledges_of(t, flying, rules_epoch).1.iter().map(|l| Ledge {
        a: super::gate::to_world_f32(l.a, board), b: super::gate::to_world_f32(l.b, board), dy_in: l.dy_in,
    }).collect()
}

/// The ledges the models of one move pay for, for those on foot [0] and for those who fly [1]; `flies` = the answer of each model.
pub(crate) fn ledges_by_flight(t: &Terrain, flies: &[bool], rules_epoch: u32) -> [Vec<Ledge>; 2] {
    [false, true].map(|f| if flies.contains(&f) { world_ledges_of(t, f, rules_epoch) } else { Vec::new() })
}

/// A world trail's (XZ metres) walked inches: ground plus every climb its legs pay (GF p.11), and the climb alone.
pub(crate) fn trail_walk_in(trail: &[[f64; 2]], ledges_w: &[Ledge]) -> (f64, f64) {
    let climb = |w: &[[f64; 2]]| ledge_cost([w[0][0] as f32, w[0][1] as f32], [w[1][0] as f32, w[1][1] as f32], ledges_w);
    let walked = trail.windows(2).map(|w| (w[0][0] - w[1][0]).hypot(w[0][1] - w[1][1]) / IN2M + climb(w)).sum();
    (walked, trail.windows(2).map(climb).sum())
}

pub(crate) fn trail_walk_in_epoch(trail: &[[f64; 2]], ledges_w: &[Ledge], rules_epoch: u32) -> (f64, f64) {
    if !rule_on(rules_epoch, EPOCH_164_CLIMB_LEDGES) { return trail_walk_in(trail, ledges_w); }
    let flat: f64 = trail.windows(2).map(|w| (w[0][0] - w[1][0]).hypot(w[0][1] - w[1][1]) / IN2M).sum();
    let pts: Vec<V2> = trail.iter().map(|p| [p[0] as f32, p[1] as f32]).collect();
    let (climb, _) = polyline_ledge_cost_dedup(&pts, ledges_w);
    (flat + climb, climb)
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct PathWalk { pub flat_in: f64, pub climb_in: f64, pub total_in: f64, pub max_step_in: f64, pub blocked_reason: String }

#[derive(Clone, Debug, Default, PartialEq)]
pub struct TrimmedPath { pub points: Vec<V2>, pub walk: PathWalk, pub capped: bool }

pub fn table_world_ledges(t: &Terrain, flying: bool, rules_epoch: u32) -> Vec<Ledge> {
    if flying || !rule_on(rules_epoch, EPOCH_74_CLIMB_COST) { vec![] } else { world_ledges_of(t, false, rules_epoch.max(EPOCH_164_CLIMB_LEDGES)) }
}

#[derive(Clone, Debug)]
enum SegEvKind { Priced(f64), Blocked(String, f64) }

struct TableClimbCtx<'a> { t: &'a Terrain, ledges_w: Vec<Ledge>, extra_w: Vec<Ledge>, flying: bool, skirmish: bool, ui_epoch: u32 }

impl<'a> TableClimbCtx<'a> {
    fn new(t: &'a Terrain, flying: bool, skirmish: bool, rules_epoch: u32) -> Self {
        let (ui_epoch, on) = (rules_epoch.max(EPOCH_164_CLIMB_LEDGES), !flying && rule_on(rules_epoch, EPOCH_74_CLIMB_COST));
        let extra_w = if on { t.extra_ledges_world_m().1.into_iter().map(|w| Ledge { a: w[0], b: w[1], dy_in: 0.0 }).collect() } else { vec![] };
        Self { t, ledges_w: if on { world_ledges_of(t, false, ui_epoch) } else { vec![] }, extra_w, flying, skirmish, ui_epoch }
    }

    fn events(&self, a: V2, b: V2, prev_end: &[usize]) -> Vec<(f64, SegEvKind, Option<usize>)> {
        let (t, leg, m) = (self.t, g2::distance_to(a, b), self.t.in2m());
        if self.flying || leg <= super::EPS { return Vec::new(); }
        let mut ev: Vec<_> = ledge_crossings_indexed(a, b, &self.ledges_w).into_iter()
            .filter(|&(ht, _, li)| !(ht <= 1e-4 && prev_end.contains(&li)))
            .map(|(ht, dy, li)| (ht, SegEvKind::Priced(dy), Some(li))).collect();
        if !t.tier_edges().is_empty() && m > 0.0 {
            let (ai, bi) = ([f64::from(a[0]) / m, f64::from(a[1]) / m], [f64::from(b[0]) / m, f64::from(b[1]) / m]);
            let hits = tier_crossings(ai, bi, t.tier_edges());
            let mut push_cliff = |ct: f64, dy: f64, down: bool| {
                if self.skirmish && down && dy <= LEDGE_CLIMB_MAX_IN + 1e-3 { ev.push((ct, SegEvKind::Priced(dy), None)); }
                else if !(self.skirmish && down && dy <= 6.0 + 1e-3) {
                    ev.push((ct, SegEvKind::Blocked(if self.skirmish && down { format!("{dy:.1}\" step — over 6\", impassable") } else { "cliff: no ladder here".into() }, dy), None));
                }
            };
            for c in hits.iter().filter(|c| c.kind == TierKind::Cliff) { push_cliff(c.t, c.dy_in, c.down); }
            let (la, lb) = (t.tier_in_at(ai[0], ai[1]), t.tier_in_at(bi[0], bi[1]));
            if hits.is_empty() && (la - lb).abs() > CLIMB_FREE_IN + 1e-6 { push_cliff(0.5, (la - lb).abs(), la > lb); }
        }
        let eps = (0.004 / leg).min(0.25);
        for (ht, _, _) in ledge_crossings_indexed(a, b, &self.extra_w) {
            let (p0, p1) = (g2::lerp(a, b, (ht - eps).max(0.0)), g2::lerp(a, b, (ht + eps).min(1.0)));
            let (y0, y1) = (crate::sight::surface_y_m(t, [f64::from(p0[0]), f64::from(p0[1])], self.ui_epoch),
                crate::sight::surface_y_m(t, [f64::from(p1[0]), f64::from(p1[1])], self.ui_epoch));
            let dy = (y1 - y0).abs() / IN2M;
            if dy > LEDGE_CLIMB_MAX_IN + 1e-3 && !(self.skirmish && y1 < y0 - 1e-4 && dy <= 6.0 + 1e-3) {
                ev.push((ht, SegEvKind::Blocked(format!("{dy:.1}\" step — over 3\", impassable"), dy), None));
            }
        }
        ev.sort_by(|x, y| x.0.total_cmp(&y.0));
        ev
    }

    fn trim_path(&self, pts: &[V2], max_len_m: f64, strict: bool) -> TrimmedPath {
        if pts.is_empty() { return TrimmedPath::default(); }
        if pts.len() == 1 || max_len_m <= 0.0 { return TrimmedPath { points: vec![pts[0]], walk: PathWalk::default(), capped: pts.len() > 1 }; }
        let (mut out, mut spent_m, mut flat_m, mut climb_in, mut max_step_in) = (vec![pts[0]], 0.0, 0.0, 0.0, 0.0f64);
        let (mut blocked_reason, mut capped, mut prev_end) = (String::new(), false, Vec::<usize>::new());
        for w in pts.windows(2) {
            let (a, b, leg) = (w[0], w[1], g2::distance_to(w[0], w[1]));
            if leg <= super::EPS { continue; }
            let evs = self.events(a, b, &prev_end);
            let (mut paid_m, mut stop_t, mut leg_cap, mut leg_msg, mut leg_dy) = (0.0, (max_len_m - spent_m) / leg, false, String::new(), 0.0f64);
            for (et, kind, _) in &evs {
                if *et > stop_t + 1e-7 { break; }
                match kind {
                    SegEvKind::Blocked(msg, dy) if strict => { stop_t = stop_t.min(*et - LEDGE_STOP_IN * IN2M / leg); leg_cap = true; leg_msg = msg.clone(); leg_dy = *dy; break; }
                    SegEvKind::Priced(dy) => {
                        let dy_m = dy * IN2M;
                        if max_len_m.is_finite() && *et * leg + paid_m + dy_m >= max_len_m - spent_m - super::EPS {
                            stop_t = ((max_len_m - spent_m - paid_m) / leg).min(*et - LEDGE_STOP_IN * IN2M / leg); leg_cap = true; break;
                        }
                        paid_m += dy_m; stop_t = (max_len_m - spent_m - paid_m) / leg;
                    }
                    _ => {}
                }
            }
            let (full, ct, mut next_end) = (!leg_cap && stop_t >= 1.0 - 1e-9, stop_t.clamp(0.0, 1.0), Vec::new());
            if full || ct > super::EPS {
                let mut seg_climb = 0.0;
                for (et, kind, li) in evs.iter().filter(|(et, _, _)| *et <= if full { 1.0 } else { ct } + 1e-7) {
                    match kind {
                        SegEvKind::Priced(dy) => { seg_climb += *dy; max_step_in = max_step_in.max(*dy); if full && *et >= 1.0 - 1e-4 { next_end.extend(*li); } }
                        SegEvKind::Blocked(msg, dy) if !strict => { max_step_in = max_step_in.max(*dy); if blocked_reason.is_empty() { blocked_reason = msg.clone(); } }
                        _ => {}
                    }
                }
                let f = if full { 1.0 } else { ct };
                out.push(if full { b } else { g2::lerp(a, b, ct) });
                flat_m += leg * f; climb_in += seg_climb; spent_m += leg * f + seg_climb * IN2M;
            }
            if !full { capped = true; if !leg_msg.is_empty() { blocked_reason = leg_msg; max_step_in = max_step_in.max(leg_dy); } break; }
            prev_end = next_end;
        }
        let flat_in = flat_m / IN2M;
        TrimmedPath { points: out, walk: PathWalk { flat_in, climb_in, total_in: flat_in + climb_in, max_step_in, blocked_reason }, capped }
    }
}

pub fn table_trim_path(t: &Terrain, pts: &[V2], max_len_m: f64, flying: bool, skirmish: bool, strict: bool, rules_epoch: u32) -> TrimmedPath {
    TableClimbCtx::new(t, flying, skirmish, rules_epoch).trim_path(pts, max_len_m, strict)
}

pub fn table_range_radii(t: &Terrain, origin: V2, max_len_m: f64, segments: usize, flying: bool, skirmish: bool, rules_epoch: u32) -> Vec<f64> {
    if segments == 0 || max_len_m <= 0.0 { return vec![0.0; segments]; }
    let ctx = TableClimbCtx::new(t, flying, skirmish, rules_epoch);
    (0..segments).map(|i| {
        let a = std::f64::consts::TAU * (i as f64) / (segments as f64);
        ctx.trim_path(&[origin, [origin[0] + (a.cos() * max_len_m) as f32, origin[1] + (a.sin() * max_len_m) as f32]], max_len_m, true)
            .points.last().map_or(0.0, |p| g2::distance_to(origin, *p))
    }).collect()
}

/// One-core P3: the landing of a move the player placed, from its walked paths (`trails`: world XZ metres, the
/// unit's own models in order; `state` already holds the placed ends), so the Dangerous test reads the routes.
pub(crate) fn placed_landing(state: &State, si: usize, t: &Terrain, trails: &[Vec<[f64; 2]>], budget_in: f64, hero_attach: bool, rules_epoch: u32) -> Landing {
    let legs: Vec<Vec<Vec<[f64; 2]>>> = trails.iter().map(|trail| vec![trail.clone()]).collect();
    walked_landing(state, si, t, &legs, budget_in, hero_attach, rules_epoch)
}

/// `placed_landing` for models that walk several separate legs (per mover, each leg its own path): the pivot of a regiment
/// block between two legs is walked by nobody, so every leg is read on its own and their lengths add up.
pub(crate) fn walked_landing(state: &State, si: usize, t: &Terrain, legs: &[Vec<Vec<[f64; 2]>>], budget_in: f64, hero_attach: bool, rules_epoch: u32) -> Landing {
    let over = crate::sim::over_dangerous(state, si, rules_epoch);
    let movers: Vec<Mover> = movers_of(state, si).into_iter().filter(|m| hero_attach || m.unit == si).collect();
    // Who flies climbs nothing: asked of each member where the check of the move asks each, in a unit whose members move by their own rules
    // and in a block.
    let each = crate::model_allowance::by_member(state, si, rules_epoch)
        || (rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN) && crate::regiment::block(state, si).is_some());
    let flies: Vec<bool> = movers.iter().map(|m| acting_rules(state, if each { m.unit } else { si }, rules_epoch).iter().any(|r| r == "Flying")).collect();
    let ledges_w = ledges_by_flight(t, &flies, rules_epoch);
    // `movers` is host first, then each joined hero (`movers_of`), the order a chain placement sends its trails in.
    let legs_of = |i: usize| legs.get(i).map_or(&[][..], |l| l.as_slice());
    let walks: Vec<(f64, f64)> = (0..movers.len()).map(|i| legs_of(i).iter().map(|leg| trail_walk_in_epoch(leg, &ledges_w[usize::from(flies[i])], rules_epoch))
        .fold((0.0, 0.0), |a, w| (a.0 + w.0, a.1 + w.1))).collect();
    let inch: Vec<Vec<Vec<V2>>> = (0..movers.len()).map(|i| legs_of(i).iter()
        .map(|leg| leg.iter().map(|p| t.to_inch([p[0] as f32, 0.0, p[1] as f32])).collect()).collect()).collect();
    Landing {
        sidestep_spent: false,
        shorten_covered: false,
        end: movers.iter().map(|m| pos_of(state, *m)).collect(),
        budget_in,
        arc_in: walks.iter().map(|w| w.0).fold(0.0, f64::max),
        climb_in: walks.iter().map(|w| w.1).fold(0.0, f64::max),
        climbs: if rule_on(rules_epoch, crate::acts::PENDING_EPOCH_CHARGE_CLIMB) && walks.iter().any(|w| w.1 > 0.0) {
            walks.iter().map(|w| w.1).collect()
        } else { vec![] },
        dangerous: inch.iter().enumerate().map(|(i, own)| {
            let r = radius_of(state, movers[i]);
            let crosses = |class: fn(i32) -> bool| own.iter().any(|leg| leg_crosses(leg, r, t, class, rules_epoch));
            // Rules 3.6 (`EPOCH_73_V36`), as the move solver's `crosses_dangerous` and `Landing::dangerous`:
            // a model whose own walked move is over 6" and meets an Unstable ruin takes the same test.
            let walked_in = legs_of(i).iter().flat_map(|leg| leg.windows(2)).map(|w| (w[0][0] - w[1][0]).hypot(w[0][1] - w[1][1])).sum::<f64>() / IN2M;
            !over.contains(&movers[i].unit) && (crosses(terrain::is_dangerous)
                || (rule_on(rules_epoch, EPOCH_73_V36) && walked_in > UNSTABLE_MOVE_IN + UNSTABLE_SLACK_IN && crosses(terrain::is_unstable)))
        }).collect(),
        trails: inch.into_iter().map(|own| own.concat()).collect(),
        movers,
        call: None,
        charge_cut: false,
        notes: MoveNotes::default(),
        pose: None, hit: None,
    }
}

impl Move<'_> {

/// Wall clearance and unit spacing in planner inches, shared by planning and retracing.
fn planner_spacing(&self) -> (f64, Vec<Zone>) {
    let clearance = self.own_r_m / IN2M + super::CLEARANCE_EPS_IN;
    let zones = spacing_zones(self.state, self.t, self.si, self.ci, self.own_r_m, self.rules_epoch);
    (clearance, zones)
}

    /// STANDALONE_SWEEP_A_2026-09-14, row `Difficult Terrain Debuff` — the
    /// FROZEN `EPOCH_27_TERRAIN_DEBUFF`: the granted "Difficult Terrain" the
    /// unit CARRIES caps its move the same way the p.11 cell consult does.
    fn difficult_debuff(&self) -> bool {
        crate::mods::granted_terrain_debuff(
            self.state, self.si, crate::mods::DIFFICULT_TERRAIN_GRANT, self.rules_epoch,
        )
    }

    /// STANDALONE_SWEEP_A_2026-09-14 — the granted terrain debuffs, handed to
    /// the move call's own knobs so `mv::cost`'s cell pricing consults the
    /// carried rule the way it consults the cell.
    fn terrain_debuffs(&self) -> (bool, bool) {
        (
            crate::mods::granted_terrain_debuff(
                self.state, self.si, crate::mods::DANGEROUS_TERRAIN_GRANT, self.rules_epoch,
            ),
            crate::mods::granted_terrain_debuff(
                self.state, self.si, crate::mods::DIFFICULT_TERRAIN_GRANT, self.rules_epoch,
            ),
        )
    }

/// `is_traversal(unit) or flies_through_units(unit)`: the route ignores the other units' spacing zones. A Flying unit does from `EPOCH_94_PARITY_BATCH`
/// (the table since 75); the gate's base-crossing exemption stays Traversal-only (`gate_traversal := is_traversal`).
fn through_units(&self) -> bool {
    self.traversal || (self.flying && rule_on(self.rules_epoch, EPOCH_94_PARITY_BATCH))
}

/// `walls_and_ledges_of` for this move.
fn walls_and_ledges(&self) -> (Vec<Wall>, Vec<Ledge>) {
    walls_and_ledges_of(self.t, self.flying, self.rules_epoch)
}

/// `world_ledges_of` for this move.
fn world_ledges(&self) -> Vec<Ledge> {
    world_ledges_of(self.t, self.flying, self.rules_epoch)
}

/// `Move::priced_len_m` — a world trail's ground length plus the climb it pays (GF p.11), in metres.
fn priced_len_m(world: &[V2], ledges_w: &[Ledge]) -> f64 {
    let climb_in: f64 = world.windows(2).map(|w| ledge_cost(w[0], w[1], ledges_w)).sum();
    g2::polyline_length(world) + climb_in * IN2M
}

/// `Move::build_call` — one `plan_unit_step` call, inputs only.
fn build_call(&self, delta_world: V3, reach_in: f64, avoid_diff: bool, avoid_dang: bool) -> MoveCall {
    let (state, t, si, ci) = (self.state, self.t, self.si, self.ci);
    let (walls, ledges) = self.walls_and_ledges();
    let (movers, own_r_m) = (&self.movers, self.own_r_m);
    let (dang_debuff, diff_debuff) = self.terrain_debuffs();
    let board = t.board_in();
    let mpos: Vec<V2> = movers.iter()
        .map(|m| planner_point(pos_of(state, *m), t, self.rules_epoch)).collect();
    let mdelta: V2 = if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        [delta_world[0] / IN2M as f32, delta_world[2] / IN2M as f32]
    } else {
        [(delta_world[0] as f64 / IN2M) as f32, (delta_world[2] as f64 / IN2M) as f32]
    };
    let radii: Vec<f64> = movers.iter().map(|m| radius_of(state, *m) / IN2M).collect();
    let (mut grid, avoid_cells) = terrain_cells(t, board, avoid_diff, avoid_dang);
    grid.retain(|_, k| !(self.open[0] && terrain::is_difficult(*k as i32) || self.open[1] && terrain::is_dangerous(*k as i32)));
    let margin_in = own_r_m / IN2M + terrain::CELL_IN;
    // :5296 — the fine avoid set exists only when the route avoids something.
    let avoid_fine = if avoid_diff || avoid_dang {
        fine_cells(&mpos, mdelta, board, margin_in, t, &|w| {
            (avoid_diff && terrain::base_in_terrain(w, own_r_m, t, terrain::is_difficult))
                || (avoid_dang && terrain::base_in_terrain(w, own_r_m, t, terrain::is_dangerous))
        })
    } else {
        CellSet::default()
    };
    let forbid_cells = fine_cells(&mpos, mdelta, board, margin_in, t, &|w| {
        let ty = t.type_at(w);
        ty == terrain::CONTAINER || ty == terrain::RUINS || ty == terrain::DANGEROUS
    });
    let tgt_bases: Vec<(V2, f64)> = ci.map_or_else(Vec::new, |c| {
        (0..state.positions[c].len())
            .map(|m| {
                let mv = Mover { unit: c, model: m };
                (planner_point(pos_of(state, mv), t, self.rules_epoch), radius_of(state, mv) / IN2M)
            })
            .collect()
    });
    let charge_slots = if tgt_bases.is_empty() {
        Vec::new()
    } else {
        super::charge::charge_contact_slots(&mpos, &radii, &tgt_bases)
    };
    let (clearance, zones) = self.planner_spacing();
    MoveCall {
        unit: state.key(si).to_string(),
        act: 0,
        round: state.round,
        rung: String::new(),
        model_pos: mpos,
        delta: mdelta,
        // p.13/p.14: Flying ignores walls while moving (:6157).
        walls,
        grid,
        allow_contact: self.allow_contact,
        board_in: board[0],
        opts: CallOpts {
            radii,
            clearance,
            zones,
            avoid_cells,
            avoid_fine,
            forbid_cells,
            board_y_in: board[1],
            dangerous_debuff: dang_debuff,
            difficult_debuff: diff_debuff,
            // rules 3.6: ruin ground is Unstable, but a Flying unit flies over it — no ruin price.
            unstable_danger: rule_on(self.rules_epoch, EPOCH_73_V36) && !self.flying && !self.open[1],
            // where it holds only some of the members, or only a part of the way, `any_slowed` reads whose way it is
            difficult_cap_in: if self.ignores_difficult || self.some_stride() || (0..self.movers.len()).any(|i| self.first_in(i) > 0.0) {
                None
            } else {
                Some(DIFFICULT_MOVE_CAP_IN)
            },
            zones_rest_only: self.through_units(),
            // :6222 — the arc allowance and the body goal are CHARGE-only; a
            // plain move sends neither, so `allowance()` falls back to the
            // straight delta length (io.rs:512).
            charge_allowance: ci.map(|_| reach_in),
            charge_goal: ci.map(|c| planner_point(unit_centre(state, c), t, self.rules_epoch)),
            charge_tgt_bases: tgt_bases,
            charge_slots,
            ledges,
            climb_cost: rule_on(self.rules_epoch, EPOCH_74_CLIMB_COST),
            exact_ways: rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS),
            whole_order: rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_WHOLE_ORDER),
        },
        planned: Vec::new(),
        trails: Vec::new(),
        flow_order: Vec::new(),
        trace: Default::default(),
    }
}

/// `Move::plan_once` — the rigid delta, bounds-clamped, then the solver. A
/// zero delta short-circuits to straight (zero-length) trails, :5136.
fn plan_once(
    &self,
    reach_in: f64,
    avoid_diff: bool,
    avoid_dang: bool,
) -> (Vec<V2>, Vec<Vec<V2>>, Option<MoveCall>) {
    let (state, t) = (self.state, self.t);
    let mpos: Vec<V2> = self.movers.iter().map(|m| t.to_inch(pos_of(state, *m))).collect();
    let aim = self.aim(reach_in, avoid_diff, avoid_dang);
    let delta = clamp_delta_to_bounds(&self.pos, plan_unit_move(&self.pos, aim, reach_in), self.half);
    if delta == [0.0, 0.0, 0.0] {
        let trails = mpos.iter().map(|p| vec![*p, *p]).collect();
        return (mpos, trails, None);
    }
    let mut call = self.build_call(delta, reach_in, avoid_diff, avoid_dang);
    if self.way_for(avoid_diff, avoid_dang).is_some() {
        // the point aimed at may lie round a corner: the route to it has the band, not the straight length
        call.opts.charge_allowance = Some(reach_in);
    }
    match plan_unit_step_call(&call, self.fast_planner, self.guard) {
        Ok(p) => {
            // :6288-6296 — the world trail always ends where the model ends, and
            // a degenerate one-point leg becomes the straight start->end pair.
            let mut trails = p.trails;
            trails.resize(mpos.len(), Vec::new());
            for (i, leg) in trails.iter_mut().enumerate() {
                let end = p.planned.get(i).copied().unwrap_or(mpos[i]);
                if leg.last().map(|b| g2::distance_to(*b, end) * IN2M > OVERLAP_EPS_M).unwrap_or(true)
                {
                    leg.push(end);
                }
                if leg.len() < 2 {
                    *leg = vec![mpos[i], end];
                }
            }
            (p.planned, trails, Some(call))
        }
        Err(_) => (mpos.clone(), mpos.iter().map(|p| vec![*p, *p]).collect(), Some(call)),
    }
}

/// `Move::gate_caps`, in INCHES: how far the gate may still displace
/// each model past its planned endpoint before the RETRACED trail (which
/// appends the correction) would exceed the model's legal band. Budget = the
/// granted reach, p.11-capped for a model whose OWN leg entered difficult
/// terrain; slack = budget minus the walked arc, plus the packed-contact
/// epsilon a full-band mover in a deploy-packed line always needs.
/// The two unit rules `mv::gate`'s wall clamp asks about (:6392-6393).
fn gate_flags(&self) -> super::gate::GateFlags<'_> {
    super::gate::GateFlags { flying: self.flying, traversal: self.traversal,
        start_world: &self.pos, rules_epoch: self.rules_epoch, ..Default::default() }
}

/// G4-C7b: does the unit START this move out of coherency? The movers' own start footprint against the acting unit's
/// chain length (6" skirmish, else 9"): the predicate the final placement gate leaves behind (`coherent_placement`).
fn starts_torn(&self, starts: &[V2], radii_m: &[f64]) -> bool {
    let radii_in: Vec<f64> = radii_m.iter().map(|r| r / IN2M).collect();
    let shapes: Vec<_> = self.movers.iter().map(|m| self.state.shape_at(m.unit, m.model)).collect();
    let chain = if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        self.state.book(self.si).chain_in_at(self.rules_epoch)
    } else {
        super::MAX_CHAIN_IN
    };
    !super::gate::coherent_placement(starts, &radii_in,
        super::gate::GateFlags { shapes: &shapes, coherent_chain_in: chain, ..Default::default() })
}

/// The gate starts from the planner's world endpoints; trimming may replace them.
fn world_endpoints(&self, planned: &[V2]) -> Vec<V3> {
    planned.iter().enumerate().map(|(i, p)| {
        let [x, z] = super::gate::to_world_f32(*p, self.t.board_in());
        [x, self.pos[i][1], z]
    }).collect()
}

fn limit_in(&self, i: usize, reach_in: f64) -> f64 {
    self.limits.get(i).map_or(reach_in, |&cap| reach_in.min(cap))
}

/// Trim in the table's world frame and retain both inch and world endpoints.
/// The historical inch cut remains unchanged before epoch 6.
fn trim_to_band(&self, i: usize, leg: &mut Vec<V2>, reach_in: f64) -> Option<(V2, V2)> {
    let reach_in = self.limit_in(i, reach_in);
    if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        let board = self.t.board_in();
        let world: Vec<V2> = leg.iter()
            .map(|p| super::gate::to_world_f32(*p, board)).collect();
        let budget_m = reach_in * IN2M;
        // A climb is movement spent (GF p.11): the trim pays it and stops short of a ledge it cannot pay.
        let ledges_w = self.world_ledges();
        if Self::priced_len_m(&world, &ledges_w) <= budget_m + OVERLAP_EPS_M {
            return None;
        }
        let cut = if rule_on(self.rules_epoch, EPOCH_164_CLIMB_LEDGES) {
            trim_polyline_priced_strict(&world, budget_m, &ledges_w, IN2M)
        } else {
            trim_polyline_priced(&world, budget_m, &ledges_w, IN2M)
        };
        // Nearest inch-grid representation of each trimmed world point. The
        // add-then-divide planner input conversion would round twice here.
        *leg = cut.iter().map(|p| [
            (p[0] as f64 / IN2M + board[0] * 0.5) as f32,
            (p[1] as f64 / IN2M + board[1] * 0.5) as f32,
        ]).collect();
        return Some((*leg.last()?, *cut.last()?));
    } else {
        if g2::polyline_length(leg) * IN2M <= reach_in * IN2M + OVERLAP_EPS_M {
            return None;
        }
        *leg = g2::trim_polyline(leg, reach_in);
    }
    leg.last().copied().map(|p| (p, super::gate::to_world_f32(p, self.t.board_in())))
}

/// Does mover `i` have one of `rules` himself, where the members of the unit move by their own?
fn himself(&self, i: usize, rules: &[&str]) -> bool {
    crate::model_allowance::by_member(self.state, self.si, self.rules_epoch)
        && self.movers.get(i).is_some_and(|m| acting_rules(self.state, m.unit, self.rules_epoch).iter().any(|r| rules.contains(&r.as_str())))
}

/// Does Difficult Terrain hold only some of the members, each moving by his own rules?
fn some_stride(&self) -> bool {
    !self.ignores_difficult && (0..self.movers.len()).any(|i| self.himself(i, &["Flying", "Strider"]))
}

/// The inches mover `i` rolled at the start: a move of its own, so Difficult Terrain limits only what follows (`start_step`).
fn first_in(&self, i: usize) -> f64 {
    self.movers.get(i).map_or(0.0, |m| start_step::own_of(self.state, self.si, m.unit, self.rules_epoch))
}

/// How far the unit goes together where Difficult Terrain holds it: 6" and what each of its models rolled.
fn cap_in(&self) -> f64 {
    DIFFICULT_MOVE_CAP_IN + (0..self.movers.len()).map(|i| self.first_in(i)).reduce(f64::min).unwrap_or(0.0)
}

/// `leg` from where the rolled inches of mover `i` are walked, a climb paid as `gate_caps` pays it.
fn after_start<'a>(&self, i: usize, leg: &'a [V2]) -> std::borrow::Cow<'a, [V2]> {
    let first = self.first_in(i);
    if first <= 0.0 { return leg.into(); }
    let (ledges, board) = (self.world_ledges(), self.t.board_in());
    let narrow = |way: &[[f64; 2]]| way.iter().map(|p| p.map(|v| v as f32)).collect::<Vec<V2>>();
    let paid = |way: &[[f64; 2]]| {
        let world: Vec<V2> = narrow(way).into_iter().map(|p| super::gate::to_world_f32(p, board)).collect();
        Self::priced_len_m(&world, &ledges) / IN2M
    };
    let wide: Vec<[f64; 2]> = leg.iter().map(|p| p.map(f64::from)).collect();
    narrow(&start_step::after(&wide, first, paid)).into()
}

/// Does mover `i` on the way `leg` enter Difficult Terrain that holds him? A joined member who only stands in it has moved through nothing.
fn slows(&self, i: usize, leg: &[V2], r: f64) -> bool {
    let leg = &*self.after_start(i, leg);
    !self.ignores_difficult && leg_crosses(leg, r, self.t, terrain::is_difficult, self.rules_epoch) && !self.himself(i, &["Flying", "Strider"])
        && !(g2::polyline_length(leg) <= STANDS_IN && crate::model_allowance::by_member(self.state, self.si, self.rules_epoch))
}

fn any_slowed(&self, trails: &[Vec<V2>], radii_m: &[f64]) -> bool {
    trails.iter().enumerate().any(|(i, leg)| self.slows(i, leg, radii_m.get(i).copied().unwrap_or(0.0)))
}

/// #183 `Move::charge_band_in`: the model's band — the granted reach, 6" when its own route entered difficult (p.11).
fn charge_band_in(&self, i: usize, leg: &[V2], r: f64, reach_in: f64) -> f64 {
    if self.slows(i, leg, r) { reach_in.min(DIFFICULT_MOVE_CAP_IN + self.first_in(i)) } else { reach_in }
}

fn gate_caps(&self, trails: &[Vec<V2>], radii_m: &[f64], reach_in: f64) -> Vec<f64> {
    let ledges_w = self.world_ledges();
    trails
        .iter()
        .enumerate()
        .map(|(i, leg)| {
            let r = radii_m.get(i).copied().unwrap_or(0.0);
            let mut budget = self.limit_in(i, reach_in);
            if self.slows(i, leg, r) {
                budget = budget.min(DIFFICULT_MOVE_CAP_IN + self.first_in(i));
            }
            // `Move::gate_caps` measures the routed world trail, then
            // converts that length to inches before computing the remainder.
            let walked = if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
                let world: Vec<V2> = leg.iter()
                    .map(|p| super::gate::to_world_f32(*p, self.t.board_in())).collect();
                Self::priced_len_m(&world, &ledges_w) / IN2M // a climb paid is walked (GF p.11)
            } else {
                g2::polyline_length(leg)
            };
            (budget - walked).max(0.0) + GATE_SLACK_EPS_IN
        })
        .collect()
}

/// GF / AoF Core Rules v3.6.1 p. 1, Move (`EPOCH_199_MARK_GRANTS`): every unit ends a move without a charge 1" clear of the others,
/// also one that may pass over them. When an end came newly inside a ring, that model takes the nearest clear spot; if the
/// unit would come apart, the whole unit shifts together; without such a spot it stays where it stood. Every spot is one the move
/// itself could reach, and `trails` keeps the way really taken.
fn end_clear(&self, starts: &[V2], radii_m: &[f64], band_in: f64, trails: &mut [Vec<V2>], ends: &mut Vec<V2>) {
    use super::end_clear::{clear, nearest_shift, spread, OUTSIDE_IN};
    if self.allow_contact || crate::regiment::block(self.state, self.si).is_some()
        || !rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) || trails.len() != ends.len() {
        return;
    }
    let (clearance, rings) = self.planner_spacing();
    // The rings are as wide as the unit's largest base asks; a smaller one may stand this much further in.
    let own = |i: usize| (radii_m[i] - self.own_r_m) / IN2M;
    let inside: Vec<usize> = (0..ends.len()).filter(|&i| !clear(ends[i], starts[i], &rings, own(i) - super::legal::ENEMY_EPS_IN)).collect();
    if inside.is_empty() {
        return;
    }
    let (walls, ledges) = self.walls_and_ledges();
    let radii_in: Vec<f64> = radii_m.iter().map(|r| r / IN2M).collect();
    let shapes: Vec<_> = self.movers.iter().map(|m| self.state.shape_at(m.unit, m.model)).collect();
    let flags = super::gate::GateFlags { shapes: &shapes, coherent_chain_in: self.state.book(self.si).chain_in_at(self.rules_epoch), ..Default::default() };
    let (whole, had) = (super::gate::coherent_placement(ends, &radii_in, flags), spread(ends));
    let slow = |way: &Vec<V2>, i: usize| self.slows(i, way, radii_m[i]);
    // On foot a way comes no nearer to another unit than 1", or than the model's own way did.
    let near = |way: &[V2], c: V2| way.windows(2).map(|leg| g2::point_seg_distance(c, leg[0], leg[1]))
        .fold(way.first().map_or(f64::INFINITY, |p| g2::distance_to(*p, c)), f64::min);
    let round = |way: &[V2], i: usize| self.through_units() || rings.iter().all(|z| near(way, z.c) + super::legal::ENEMY_EPS_IN
        >= (z.r + own(i)).min(near(&trails[i], z.c)));
    // The way of model `i` to `q`: along its own way and off it, else straight there. Not longer than the move, its base off every
    // wall and other unit, into no slow or Dangerous ground its own way kept out of.
    let way_to = |i: usize, q: V2| [retrace_to(&trails[i], starts[i], q), vec![starts[i], q]].into_iter().find(|way| {
        let climb: f64 = way.windows(2).map(|w| ledge_cost(w[0], w[1], &ledges)).sum();
        g2::polyline_length(way) + climb <= band_in + OVERLAP_EPS_M / IN2M && round(way, i)
            && !way.windows(2).any(|leg| walls.iter().any(|w| super::cost::wall_blocks(leg[0], leg[1], w[0], w[1], clearance)))
            && (band_in <= self.cap_in() || slow(&trails[i], i) || !slow(way, i))
            && (self.crosses_dangerous(i, &trails[i], radii_m[i]) || !self.crosses_dangerous(i, way, radii_m[i]))
    });
    // May model `i` of the placement `at` end there?
    let stands = |i: usize, at: &[V2]| {
        let (q, world) = (at[i], self.t.from_inch(at[i], 0.0));
        clear(q, starts[i], &rings, own(i) + OUTSIDE_IN)
            && [(world[0], self.half[0]), (world[2], self.half[1])].iter().all(|&(c, half)| f64::from(c).abs() + radii_m[i] <= half)
            && (0..at.len()).all(|j| j == i || g2::distance_to(q, at[j]) >= radii_in[i] + radii_in[j])
            && !super::gate::rest_forbidden([f64::from(q[0]), f64::from(q[1])], radii_in[i], self.t)
            && way_to(i, q).is_some()
    };
    // A unit that comes apart anyway is not pulled further apart.
    let together = |at: &[V2]| if whole { super::gate::coherent_placement(at, &radii_in, flags) }
        else { spread(at).iter().zip(had).all(|(now, had)| *now <= had + OVERLAP_EPS_M / IN2M) };
    let all = |at: &[V2]| (0..at.len()).all(|i| stands(i, at)) && together(at);
    let (a, b) = (super::centroid(starts), super::centroid(ends));
    let way = [f64::from(b[0] - a[0]), f64::from(b[1] - a[1])];
    let reach = way[0].hypot(way[1]);
    let mut at = ends.clone();
    let alone = inside.iter().all(|&i| {
        let with = |q: V2| at.iter().enumerate().map(|(j, &p)| if j == i { q } else { p }).collect::<Vec<V2>>();
        let spot = nearest_shift(&ends[i..=i], way, reach, |q| { let next = with(q[0]); stands(i, &next) && together(&next) });
        let next = spot.map(|q| with(q[0]));
        next.map(|n| at = n).is_some()
    });
    if !alone {
        at = nearest_shift(ends, way, reach, all).unwrap_or_else(|| starts.to_vec());
    }
    let ways: Vec<Vec<V2>> = (0..at.len()).map(|i| if at[i] == ends[i] { trails[i].clone() } else { way_to(i, at[i]).unwrap_or_else(|| vec![starts[i]]) }).collect();
    trails.clone_from_slice(&ways);
    *ends = at;
}

/// `Move::external_discs` — every OTHER on-table unit's alive-model
/// base, in the planner's inch frame. Excluded exactly as the GDScript does it:
/// the moving unit and its attached heroes (coherency owns their spacing), any
/// Ambush reserve (off table) and any Aircraft (its base blocks nothing).
fn external_discs(&self) -> Vec<super::gate::Disc> {
    let state = self.state;
    let member = |u: usize| u == self.si || state.attached_to[u] == Some(self.si);
    let mut out = Vec::new();
    for gu in 0..state.units() {
        if member(gu) || state.dormant[gu] || state.aircraft[gu] {
            continue;
        }
        for model in 0..state.positions[gu].len() {
            let mv = Mover { unit: gu, model };
            let c = self.t.to_inch(pos_of(state, mv));
            out.push(super::gate::Disc {
                c: [c[0] as f64, c[1] as f64],
                r: radius_of(state, mv) / IN2M,
                shape: state.shape_at(gu, model),
            });
        }
    }
    out
}

/// `EPOCH_133_REGROUP_BEST_EFFORT`: every on-table enemy base, in the planner's inch frame, that the Regroup pull keeps
/// 1" from (p.7). A unit already in base contact with an enemy (`mv::legal`'s melee reading) keeps no such distance.
fn enemy_discs(&self) -> Vec<super::gate::Disc> {
    let state = self.state;
    let mut out = Vec::new();
    for gu in (0..state.units()).filter(|&u| state.player[u] != state.player[self.si] && !state.dormant[u] && state.alive[u] > 0) {
        for model in 0..state.positions[gu].len() {
            let mv = Mover { unit: gu, model };
            let c = self.t.to_inch(pos_of(state, mv));
            out.push(super::gate::Disc { c: [c[0] as f64, c[1] as f64], r: radius_of(state, mv) / IN2M, shape: state.shape_at(gu, model) });
        }
    }
    let own: Vec<super::gate::Disc> = self.movers.iter().map(|&m| {
        let c = self.t.to_inch(pos_of(state, m));
        super::gate::Disc { c: [c[0] as f64, c[1] as f64], r: radius_of(state, m) / IN2M, shape: state.shape_at(m.unit, m.model) }
    }).collect();
    let engaged = own.iter().any(|a| out.iter().any(|b| super::gate::edge_in(a, b) <= REGROUP_CONTACT_IN));
    if engaged { Vec::new() } else { out }
}

/// `Move::has_lateral_room`: an eight-point perimeter probe around the original anchor.
/// Own models move together; attached units are absent from the obstacle list.
fn has_lateral_room(&self, reach_in: f64) -> bool {
    if self.through_units() { return true; }
    let anchor = geom::div(self.pos.iter().fold([0.0; 3], |a, p| geom::add(a, *p)), self.pos.len() as f64);
    let probe = reach_in * 0.5 * IN2M;
    let others: Vec<V2> = (0..self.state.units()).filter(|&u|
        u != self.si && !self.state.joined(u))
        .flat_map(|u| self.state.positions[u].iter().map(|p| [p[0] as f32, p[2] as f32])).collect();
    (0..8).any(|k| {
        let angle = std::f64::consts::TAU * k as f64 / 8.0;
        let at = [(anchor[0] as f64 + angle.cos() * probe) as f32,
            (anchor[2] as f64 + angle.sin() * probe) as f32];
        others.iter().all(|p| g2::distance_to(at, *p) >= self.own_r_m + 0.5 * IN2M)
    })
}

/// The model's OWN move in inches, measured the way `trim_to_band` measures
/// the p.11 budget: the epoch-6 world frame, the raw inch polyline before it.
fn trail_inches(&self, leg: &[V2]) -> f64 {
    if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        let board = self.t.board_in();
        let world: Vec<V2> = leg.iter().map(|p| super::gate::to_world_f32(*p, board)).collect();
        g2::polyline_length(&world) / IN2M
    } else {
        g2::polyline_length(leg)
    }
}

/// The p.12 crossing flag: the route entered a DANGEROUS cell, plus (rules 3.6)
/// an Unstable ruin when this model's own move is longer than 6".
fn crosses_dangerous(&self, i: usize, leg: &[V2], r: f64) -> bool {
    if self.flying || self.himself(i, &["Flying"]) {
        return false;
    }
    if leg_crosses(leg, r, self.t, terrain::is_dangerous, self.rules_epoch) {
        return true;
    }
    rule_on(self.rules_epoch, EPOCH_73_V36)
        && self.trail_inches(leg) > UNSTABLE_MOVE_IN + UNSTABLE_SLACK_IN
        && leg_crosses(leg, r, self.t, terrain::is_unstable, self.rules_epoch)
}

/// `Move::execute` from the pass-1 plan onward — the p.11 cap
/// re-plan, the distance-truth trim, the p.12 crossing flags and the retrace.
/// The table runs ONE body here for a charge and for a plain move; everything
/// the two disagree about was already decided when `Move` was built, so the
/// two entries below must not each carry their own copy of this ordering.
fn execute(&self, band_in: f64, mut avoid_diff: bool, radii_m: &[f64]) -> Landing {
    let t = self.t;
    let mut reach = band_in;
    let mut capped = false;
    // ground that holds only some of the members is like open ground as long as none of those sets foot in it
    let through = self.some_stride().then(|| Move { open: [true, self.open[1]], ..self.clone() }.plan_once(reach, false, self.avoid_dang))
        .filter(|(_, trails, _)| !self.any_slowed(trails, radii_m) && !self.difficult_debuff());
    avoid_diff &= through.is_none();
    let (mut planned, mut trails, mut call) = through.unwrap_or_else(|| self.plan_once(reach, avoid_diff, self.avoid_dang));
    // :4816-4820 — the ROUTE entered difficult terrain, so p.11 caps the whole
    // move at 6" and it is re-planned THROUGH (dangerous is still avoided).
    if !self.ignores_difficult
        && (self.any_slowed(&trails, radii_m) || self.difficult_debuff())
    {
        reach = band_in.min(self.cap_in());
        capped = true;
        let re = self.plan_once(reach, false, self.avoid_dang);
        planned = re.0;
        trails = re.1;
        call = re.2;
    }
    // #3090 (`EPOCH_93_DANGER_RULES_RIDER`, `Move::execute`): a plan that still crosses Dangerous ground
    // first tries a sideways goal shift, then stopping short (`danger_detour`). A player's Auto order is never re-aimed.
    if !self.player && rule_on(self.rules_epoch, EPOCH_93_DANGER_RULES_RIDER) && self.avoid_dang && !self.flying && !self.allow_contact
        && self.any_dangerous(&trails, radii_m)
    {
        let check_diff = !self.ignores_difficult && !capped;
        if let Some((mv, r, plan, shift_in)) = self.danger_detour(band_in, reach, avoid_diff && !capped, check_diff, radii_m) {
            let ruins = !trails.iter().zip(radii_m).any(|(leg, r)| leg_crosses(leg, *r, t, terrain::is_dangerous, self.rules_epoch));
            let toll = if shift_in == 0.0 { self.wounds_now() as f64 / 6.0 } else { 0.0 };
            let mut land = mv.execute_from(band_in, avoid_diff, radii_m, (r, plan.0, plan.1, plan.2));
            land.notes.detour = Some(Detour { shift_in, reach_in: r, of_in: reach, toll, ruins });
            return self.goal_notes(land, band_in);
        }
    }
    let mut land = self.execute_from(band_in, avoid_diff, radii_m, (reach, planned, trails, call));
    land.notes.difficult_cap = capped;
    self.goal_notes(land, band_in)
}

/// `goal_in_danger` / `goal_in_unstable` of `Move::execute`, read before any detour re-aims the goal.
fn goal_notes(&self, mut land: Landing, band_in: f64) -> Landing {
    land.notes.way_through_danger = self.way.as_ref().is_some_and(|w| w.through_danger);
    land.notes.goal_in_danger = !self.flying && !self.avoid_dang && !land.notes.way_through_danger;
    let d = clamp_delta_to_bounds(&self.pos, plan_unit_move(&self.pos, self.goal, band_in), self.half);
    land.notes.goal_in_unstable = rule_on(self.rules_epoch, EPOCH_73_V36) && !self.flying
        && (d[0] as f64).hypot(d[2] as f64) > (UNSTABLE_MOVE_IN + UNSTABLE_SLACK_IN) * IN2M
        && targets_in(&self.pos, self.goal, band_in, self.own_r_m, self.t, self.half, terrain::is_unstable);
    land
}

/// The joined unit's wounds left, one per living model at least (`dangerous_dice_for` from rules 3.6, `Move::wounds_now`).
fn wounds_now(&self) -> i64 {
    self.movers.iter().map(|m| self.state.wounds[m.unit].get(m.model).copied().unwrap_or(1).max(1)).sum()
}

/// One model's Tough value (`maxi(1, wounds_max)`); casualties come off the front, as `sim::dangerous_dice` reads it.
fn tough(&self, m: Mover) -> i64 {
    let w = &self.state.profile(m.unit).wounds_max;
    w.get(w.len().saturating_sub(self.state.positions[m.unit].len()) + m.model).copied().unwrap_or(1).max(1)
}

/// `through_toll_verdict`'s numbers for a through-plan's `trails`: (expected toll, cap), `None` when no route tests.
fn stall_toll(&self, trails: &[Vec<V2>], radii_m: &[f64]) -> Option<(f64, f64)> {
    let tough: i64 = self.movers.iter().zip(trails).zip(radii_m).enumerate()
        .filter(|(i, ((_, leg), r))| self.crosses_dangerous(*i, leg, **r)).map(|(_, ((m, _), _))| self.tough(*m)).sum();
    let now = self.wounds_now();
    let dice = if rule_on(self.rules_epoch, EPOCH_73_V36) { now } else { tough };
    (tough > 0).then(|| (dice as f64 / 6.0, (0.1 * now as f64).max(1.0)))
}

/// `Move::danger_notes` after the move: who takes the p.12 test and the dice the table rolls (`Move::execute_from` reads the
/// walked, retraced `trails` from `EPOCH_87_WALKED_DANGEROUS`, the chosen route below it).
fn danger_notes(&self, notes: &mut MoveNotes, trails: &[Vec<V2>], radii_m: &[f64]) {
    if self.flying { return; }
    notes.debuff = self.terrain_debuffs().0;
    let (mut other, mut dice) = (notes.debuff, 0i64);
    for (i, m) in self.movers.iter().enumerate() {
        let (r, leg) = (radii_m.get(i).copied().unwrap_or(0.0), trails.get(i).map_or(&[][..], |l| l.as_slice()));
        let stood = self.t.is_valid() && !self.himself(i, &["Flying"]) && terrain::base_in_terrain(self.pos[i], terrain::standing_radius(r, self.rules_epoch), self.t, terrain::is_dangerous);
        let crossed = self.crosses_dangerous(i, leg, r);
        other |= stood || (crossed && leg_crosses(leg, r, self.t, terrain::is_dangerous, self.rules_epoch));
        if crossed || stood || notes.debuff {
            (notes.dangerous_models, notes.stood, dice) = (notes.dangerous_models + 1, notes.stood + stood as usize, dice + self.tough(*m));
        }
    }
    let whole = notes.dangerous_models > 0 && rule_on(self.rules_epoch, EPOCH_73_V36);
    notes.dangerous_dice = if whole { self.wounds_now() } else { dice };
    notes.unstable = notes.dangerous_models > 0 && !other;
}

/// #3090 (`Move::rigid_sweep_dangerous`): how many models' RIGID straight legs toward `goal` (reach `reach_in`)
/// would take the p.12 test? Cheap: one straight leg per model, no planner.
fn rigid_sweep_dangerous(&self, goal: V3, reach_in: f64, radii_m: &[f64]) -> usize {
    let d = clamp_delta_to_bounds(&self.pos, plan_unit_move(&self.pos, goal, reach_in), self.half);
    self.pos.iter().enumerate().filter(|(i, p)| {
        let leg = [self.t.to_inch(**p), self.t.to_inch(geom::add(**p, d))];
        self.crosses_dangerous(*i, &leg, radii_m.get(*i).copied().unwrap_or(0.0))
    }).count()
}

/// #3090 (`EPOCH_93_DANGER_RULES_RIDER`, `Move::danger_detour`): the planned route still crosses Dangerous ground.
/// A: shift the goal sideways (+ = right of travel); rank the `DANGER_SIDESTEP_IN` shifts by how many models' rigid
/// straight sweep crosses (fewest first, then list order), full-plan the best `DANGER_SIDESTEP_PLANS`, first clean wins. C: else stop at the farthest
/// clear rigid reach (`DANGER_STOP_STEP_IN` steps) when the expected toll (whole unit, one die per wound left, 1/6 each)
/// times `DANGER_INCHES_PER_WOUND` is at least the distance given up. Clean = no Dangerous crossing and, when
/// `check_diff` (uncapped move), no difficult crossing. Answers the move to run on, its reach, its plan and the goal
/// shift in inches (0 = stop short).
#[allow(clippy::type_complexity)]
fn danger_detour(&self, band_in: f64, reach: f64, avoid_diff: bool, check_diff: bool, radii_m: &[f64])
    -> Option<(Self, f64, (Vec<V2>, Vec<Vec<V2>>, Option<MoveCall>), f64)> {
    let clean = |tr: &[Vec<V2>]| !self.any_dangerous(tr, radii_m) && !(check_diff && self.any_slowed(tr, radii_m));
    let aim = self.aim(reach, avoid_diff, true);
    let d = clamp_delta_to_bounds(&self.pos, plan_unit_move(&self.pos, aim, band_in), self.half);
    let (sx, sz) = (-d[2], d[0]); // Vector2(-delta.z, delta.x).normalized(), f32 like the table's
    let lensq = sx * sx + sz * sz;
    let shift = |k: f64| {
        let (s, side) = ((k * IN2M) as f32, [sx / lensq.sqrt(), sz / lensq.sqrt()]);
        [aim[0] + side[0] * s, aim[1], aim[2] + side[1] * s]
    };
    // crossers * 1000 + list index, as the table's `ranked`: fewest crossers first, ties in list order.
    let mut ranked: Vec<usize> = if lensq == 0.0 { Vec::new() } else {
        DANGER_SIDESTEP_IN.iter().enumerate()
            .map(|(i, k)| self.rigid_sweep_dangerous(shift(*k), reach, radii_m) * 1000 + i).collect()
    };
    ranked.sort_unstable();
    for key in ranked.into_iter().take(DANGER_SIDESTEP_PLANS) {
        let goal = shift(DANGER_SIDESTEP_IN[key % 1000]);
        let shifted = Self { goal, way: None, ..self.clone() };
        let plan = shifted.plan_once(reach, avoid_diff, true);
        if clean(&plan.1) {
            return Some((shifted, reach, plan, DANGER_SIDESTEP_IN[key % 1000]));
        }
    }
    let dice = self.wounds_now();
    let mut steps = 1.0f64;
    while reach - steps * DANGER_STOP_STEP_IN >= DANGER_STOP_STEP_IN
        && self.rigid_sweep_dangerous(aim, reach - steps * DANGER_STOP_STEP_IN, radii_m) > 0
    {
        steps += 1.0;
    }
    let r_free = reach - steps * DANGER_STOP_STEP_IN;
    if r_free < DANGER_STOP_STEP_IN || dice as f64 / 6.0 * DANGER_INCHES_PER_WOUND < reach - r_free {
        return None;
    }
    let plan = self.plan_once(r_free, avoid_diff, true);
    clean(&plan.1).then(|| (self.clone(), r_free, plan, 0.0))
}

/// Does any model's routed trail take the p.12 test (`Move::any_dangerous` over `Move::crosses_dangerous`)?
fn any_dangerous(&self, trails: &[Vec<V2>], radii_m: &[f64]) -> bool {
    trails.iter().enumerate().any(|(i, leg)| self.crosses_dangerous(i, leg, radii_m.get(i).copied().unwrap_or(0.0)))
}

/// `Move::execute_from` from the stall escalation onward, on the pass-1 plan `first` = (reach, planned, trails, call).
fn execute_from(&self, band_in: f64, mut avoid_diff: bool, radii_m: &[f64],
    first: (f64, Vec<V2>, Vec<Vec<V2>>, Option<MoveCall>)) -> Landing {
    let (state, t) = (self.state, self.t);
    let mut avoid_dang = self.avoid_dang;
    let starts: Vec<V2> = self.movers.iter().map(|m| t.to_inch(pos_of(state, *m))).collect();
    let (mut reach, mut planned, mut trails, mut call) = first;
    let mut notes = MoveNotes::default();
    // :4829-4850 STALL ESCALATION (S7), its OWN gate — not chained onto the
    // p.11 branch above (Windows playtest bug 4b: chaining made it unreachable
    // whenever that branch fired). A route hemmed in by its own avoided cells
    // can collapse to a token step; going THROUGH is always legal (p.11 caps
    // it, p.12 tests it) — try it before conceding to the gate-collapse ladder.
    if !stall_disabled()
        && !self.allow_contact
        && (avoid_diff || avoid_dang)
        && achieved_in(&starts, &planned) < reach * 0.25
    {
        let (mut p2, mut t2, mut c2) = self.plan_once(reach, false, false);
        let mut r2 = reach;
        if !self.ignores_difficult
            && (self.any_slowed(&t2, radii_m) || self.difficult_debuff())
        {
            r2 = band_in.min(self.cap_in());
            (p2, t2, c2) = self.plan_once(r2, false, false);
        }
        if achieved_in(&starts, &p2) > achieved_in(&starts, &planned) + 0.01 / IN2M {
            (notes.stall_through, notes.stall_toll) = (true, self.stall_toll(&t2, radii_m));
            (reach, planned, trails, call) = (r2, p2, t2, c2);
            (avoid_diff, avoid_dang) = (false, false); // NML-1027: keep THROUGH for the ladder below.
        }
    }
    // :4838-4847 — distance truth: no model's polyline may exceed the budget.
    let granted_reach = reach; // freeze the post-p.11/stall band before the forward ladder
    let mut sidestep_spent = false;
    let mut budget_in = reach; // `mut`: the ladder below may shorten it (:5075).
    let mut arc_in = 0.0f64;
    let mut dangerous: Vec<bool> = Vec::with_capacity(trails.len());
    let mut planned_world = self.world_endpoints(&planned);
    for (i, leg) in trails.iter_mut().enumerate() {
        if let Some((fin, world)) = self.trim_to_band(i, leg, budget_in) {
            if i < planned.len() {
                planned[i] = fin;
                planned_world[i] = [world[0], self.pos[i][1], world[1]];
            }
        }
        // :5051 — the p.12 crossing flag is read HERE, on the routed trail, and
        // not after the retrace below: the table counts the cells the model
        // actually traversed even when the gate nudges its resting spot.
        let r = radii_m.get(i).copied().unwrap_or(0.0);
        dangerous.push(self.crosses_dangerous(i, leg, r));
    }
    // `EPOCH_78_FLIER_CUT` (`gate::rest_legal_cut`, #2827): Flying moves through terrain but may not END
    // on it. A flier whose end rests on forbidden ground is cut back along its OWN route to the first rest-legal spot,
    // BEFORE the gate, so the gate sees legal ends and keeps the formation instead of shortening it whole.
    if self.flying && !self.allow_contact && rule_on(self.rules_epoch, EPOCH_78_FLIER_CUT) {
        for (i, leg) in trails.iter_mut().enumerate().take(planned.len()) {
            let r_in = radii_m.get(i).copied().unwrap_or(0.0) / IN2M;
            if !super::gate::rest_forbidden([planned[i][0] as f64, planned[i][1] as f64], r_in, t) { continue; }
            if let Some(cut) = super::gate::rest_legal_cut(leg, r_in, t) {
                if let Some(&end) = cut.last() {
                    let world = super::gate::to_world_f32(end, t.board_in());
                    (planned[i], planned_world[i]) = (end, [world[0], self.pos[i][1], world[1]]);
                }
                *leg = cut;
                notes.flier_cut += 1;
            }
        }
    }
    // :4858-4866 — nothing actually moved: the table returns BEFORE the gate,
    // so a unit already stacked where it stands is not re-arranged for free.
    let walked = planned
        .iter()
        .enumerate()
        .any(|(i, p)| g2::distance_to(*p, starts[i]) * IN2M > OVERLAP_EPS_M);
    // G4-C7b (Regroup, `EPOCH_73_V36`): the legacy `_act_regroup` hands `gate::finalize_placement` the UNMOVED positions, so a unit
    // that starts torn still runs the gate when its centre goes nowhere. It never enters the table counterpart of `Move::execute`, so it
    // spends no sidestep attempt either (the boxed escape below is skipped).
    let regroup = !walked
        && rule_on(self.rules_epoch, EPOCH_73_V36)
        && !self.allow_contact
        && self.starts_torn(&starts, radii_m);
    let regroup_133 = regroup && rule_on(self.rules_epoch, EPOCH_133_REGROUP_BEST_EFFORT);
    let stirred = walked || regroup;
    // :4884-4885 — THE HARD FINAL PLACEMENT GATE, applied HERE, after the trim,
    // so the trim can never cut a gate-corrected endpoint off its trail. Passes
    // 1-4, the epoch-gated whole-unit shorten and the wall clamp are ported
    // (`mv::gate`). Epoch-6 charges enter the uncapped contact-aware arm;
    // the collapse ladder remains exclusive to ordinary movement.
    let mut pre_gate: Vec<V2> = Vec::new(); // #183: the charge arc cap slides back toward these
    if stirred && (!self.allow_contact || rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES)) {
        let planned_in = achieved_in(&starts, &planned);
        let radii_in: Vec<f64> = radii_m.iter().map(|r| r / IN2M).collect();
        let ext = self.external_discs();
        let shapes: Vec<_> = self.movers.iter().map(|m| state.shape_at(m.unit, m.model)).collect();
        let targets: Vec<_> = self.ci.into_iter().flat_map(|ci| movers_of(state, ci))
            .map(|m| (pos_of(state, m), radius_of(state, m))).collect();
        // `CoherencyChecker.is_skirmish_system` :64 — ONE answer per acting
        // unit, read by both gate arms (:6491, :6503) and by the ladder's own
        // coherency predicates (:4846, :4941, :4966).
        let chain = if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
            state.book(self.si).chain_in_at(self.rules_epoch)
        } else {
            super::MAX_CHAIN_IN
        };
        let enemies = regroup_133.then(|| self.enemy_discs());
        let flags = super::gate::GateFlags { shapes: &shapes, radii_m,
            planned_world: &planned_world, regroup_enemies: enemies.as_deref(),
            charge_targets: self.allow_contact.then_some(targets.as_slice()),
            chain_in: chain, coherent_chain_in: chain, ..self.gate_flags() };
        let caps = self.gate_caps(&trails, radii_m, budget_in);
        let (mut fixed, _rep) = super::gate::finalize_placement(
            &planned,
            &radii_in,
            &ext,
            &caps,
            t.board_in(),
            Some(t),
            flags,
        );
        // EPOCH_133_REGROUP_BEST_EFFORT (GF / AoF 3.6 p.12): a Regroup pull IS the unit's move; the planner never ran
        // on the zero delta, so `trails` held only zero-length start legs. Read each pull segment with the move's own
        // Difficult check and cap the whole regroup band at 6" when any pull enters Difficult terrain.
        if regroup_133 && !self.ignores_difficult && budget_in > self.cap_in() {
            let pulls: Vec<Vec<V2>> = starts.iter().zip(&fixed).map(|(&a, &b)| vec![a, b]).collect();
            if self.any_slowed(&pulls, radii_m) {
                budget_in = budget_in.min(self.cap_in());
                let caps = self.gate_caps(&trails, radii_m, budget_in);
                fixed = super::gate::finalize_placement(
                    &planned,
                    &radii_in,
                    &ext,
                    &caps,
                    t.board_in(),
                    Some(t),
                    flags,
                ).0;
            }
        }
        if self.allow_contact { pre_gate = std::mem::replace(&mut planned, fixed); } else { planned = fixed; }
        // :4890-4931 GATE-COLLAPSE LADDER (S6): re-plan shorter when the gate
        // nearly erased pass 1 (`rescue_should_fire`); a coherent rung always
        // beats a torn one, and more distance wins within a class.
        let mut best_ach = achieved_in(&starts, &planned);
        let mut best_coherent = super::gate::coherent_placement(&planned, &radii_in, flags);
        let start_coherent = super::gate::coherent_placement(&starts, &radii_in, flags);
        let goal_gap_in = g2::distance_to(super::centroid(&starts), t.to_inch(self.aim(budget_in, avoid_diff, avoid_dang)));
        if !self.allow_contact && !ladder_disabled()
            && rescue_should_fire(
                best_ach, planned_in, best_coherent, start_coherent, goal_gap_in, budget_in,
            )
        {
            let (mut best_pos, mut best_trails) = (planned.clone(), trails.clone());
            let (mut best_reach, mut best_call) = (budget_in, call.clone());
            for frac in [0.75, 0.5, 0.25] {
                let r3 = budget_in * frac;
                let (mut p3, mut t3, c3) = self.plan_once(r3, avoid_diff, avoid_dang);
                let mut world3 = self.world_endpoints(&p3);
                for (i, leg) in t3.iter_mut().enumerate() {
                    if let Some((fin, world)) = self.trim_to_band(i, leg, r3) {
                        if i < p3.len() {
                            p3[i] = fin;
                            world3[i] = [world[0], self.pos[i][1], world[1]];
                        }
                    }
                }
                let caps3 = self.gate_caps(&t3, radii_m, r3);
                let (p3, _rep3) =
                    super::gate::finalize_placement(&p3, &radii_in, &ext, &caps3, t.board_in(),
                        Some(t), super::gate::GateFlags { planned_world: &world3, ..flags });
                let a3 = achieved_in(&starts, &p3);
                let c3ok = super::gate::coherent_placement(&p3, &radii_in, flags);
                // Lexicographic tie-break, same as the table: coherent beats
                // torn at ANY displacement; within a class more distance wins.
                if (c3ok && !best_coherent) || (c3ok == best_coherent && a3 > best_ach + 0.005 / IN2M)
                {
                    (best_pos, best_trails, best_reach) = (p3, t3, r3);
                    (best_call, best_ach, best_coherent) = (c3, a3, c3ok);
                }
                if a3 >= r3 * 0.75 && c3ok {
                    break;
                }
            }
            // :4986-4999 — TORN AT EVERY REACH from a coherent start: movement
            // may never CREATE a tear, so the table counterpart of `Move::execute_from` returns 0 and the unit
            // holds where it stands, publishing no path. A unit that already
            // started torn keeps its best-effort move instead of freezing.
            // It returns BEFORE the boxed reposition, so no sidestep attempt is
            // spent, and it publishes no path, so no model can take a dangerous
            // test for a move it never made.
            if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) && !best_coherent && start_coherent {
                return Landing { sidestep_spent: false, shorten_covered: true, budget_in: 0.0,
                    movers: self.movers.clone(), end: self.pos.clone(), arc_in: 0.0, climb_in: 0.0, climbs: vec![],
                    dangerous: vec![false; self.movers.len()], trails: Vec::new(), call: best_call, charge_cut: false, notes, pose: None, hit: None };
            }
            if best_reach < budget_in && rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { notes.shortened_from = Some(budget_in); }
            (planned, trails, budget_in, call) = (best_pos, best_trails, best_reach, best_call);
        }
        // The forward lane being jammed does not reduce the legal lateral band.
        let big = self.own_r_m >= 1.5 * IN2M;
        if !self.allow_contact && !regroup && rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES)
            && granted_reach >= 2.0 && achieved_in(&starts, &planned) < 1.0
            && (big || state.sidestep_budget.available(state.round))
            && self.has_lateral_room(granted_reach)
        {
            sidestep_spent = !big; // the table spends the attempt even if no candidate wins
            let anchor = geom::div(self.pos.iter().fold([0.0; 3], |a, p| geom::add(a, *p)), self.pos.len() as f64);
            let aim = self.aim(granted_reach, avoid_diff, avoid_dang);
            let to_goal = [aim[0] - anchor[0], aim[2] - anchor[2]];
            if g2::length(to_goal) > 0.001 {
                let compare = flags; // the ladder already carries this unit's chain
                let mut best_ach = achieved_in(&starts, &planned);
                let mut best_coherent = super::gate::coherent_placement(&planned, &radii_in, compare);
                let angles: &[f64] = if big { &[35.0, 70.0, 110.0, 145.0, 180.0] } else { &[55.0, 110.0] };
                for mag in angles {
                    for side in [1.0, -1.0] {
                        let angle = (mag * side).to_radians() as f32;
                        let (sin, cos) = angle.sin_cos();
                        let rotated = [to_goal[0] * cos - to_goal[1] * sin,
                            to_goal[0] * sin + to_goal[1] * cos];
                        let trial = Self { goal: clamp_to_bounds([anchor[0] + rotated[0],
                            aim[1], anchor[2] + rotated[1]], self.half), way: None, ..self.clone() };
                        let (mut p4, mut t4, c4) = trial.plan_once(granted_reach, avoid_diff, avoid_dang);
                        let mut world4 = self.world_endpoints(&p4);
                        for (i, leg) in t4.iter_mut().enumerate() {
                            if let Some((fin, world)) = self.trim_to_band(i, leg, granted_reach) {
                                p4[i] = fin;
                                world4[i] = [world[0], self.pos[i][1], world[1]];
                            }
                        }
                        let caps4 = self.gate_caps(&t4, radii_m, granted_reach);
                        let (p4, _) = super::gate::finalize_placement(&p4, &radii_in, &ext,
                            &caps4, t.board_in(), Some(t),
                            super::gate::GateFlags { planned_world: &world4, ..flags });
                        let ach = achieved_in(&starts, &p4);
                        let coherent = super::gate::coherent_placement(&p4, &radii_in, compare);
                        if (coherent && !best_coherent) || (coherent == best_coherent && ach > best_ach + 0.005 / IN2M) {
                            (planned, trails, call, budget_in, notes.shortened_from) = (p4, t4, c4, granted_reach, None);
                            (best_ach, best_coherent) = (ach, coherent);
                        }
                        if !big && best_coherent && best_ach >= 1.0 { break; }
                    }
                    if (big && best_ach >= 2.0) || (!big && best_coherent && best_ach >= 1.0) { break; }
                }
            }
        }
    }
    self.end_clear(&starts, radii_m, budget_in, &mut trails, &mut planned);
    // Dangerous follows the CHOSEN route, before the final retrace, as on the table.
    if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        dangerous = trails.iter().enumerate().map(|(i, leg)|
            self.crosses_dangerous(i, leg, radii_m.get(i).copied().unwrap_or(0.0))).collect();
    }
    let (walls, ledges) = self.walls_and_ledges();
    let mut climb_in = 0.0f64;
    let mut climbs = Vec::new();
    // The retrace and the AIG-L6/L6b wall truth (`wall_true`) as one step, so the #183 cap can
    // re-run it on a shortened end. Returns the published polyline, the end it lands on and whether a container cut it.
    let wall_true = |leg: &[V2], i: usize, gated: V2| -> (Vec<V2>, V2, bool) {
        let mut trail = retrace_to(leg, starts[i], gated);
        let mut end_p = gated;
        // AIG-L6 (`EPOCH_73_V36`, `wall_true`): the retrace closes the trimmed route with ONE
        // straight leg, which can run through a wall the route bent around once the gate moved the end off the
        // route (a charge's coherency pull). That model keeps its route-true endpoint; walls here are the
        // planner's own (container edges are climbs, a Flying unit has none).
        let n = trail.len();
        if rule_on(self.rules_epoch, EPOCH_73_V36) && n >= 2
            && walls.iter().any(|w| g2::segments_cross(trail[n - 2], trail[n - 1], w[0], w[1])) {
            if let Some(&end) = leg.last() {
                end_p = end;
                trail = leg.to_vec();
            }
        } else if rule_on(self.rules_epoch, EPOCH_73_V36) && !self.flying && n >= 2 && leg.len() >= 2 {
            // AIG-L6b (`EPOCH_73_V36`, `wall_true`): a model never ends with its base where it may
            // not rest (a container, its wall). The gate's push-out is reverted by the wall clamp when it starts
            // inside the wall clearance, so a climber that came down a container edge stayed ON it: it stops at the
            // first rest-legal point of its own route instead.
            let r_in = radii_m.get(i).copied().unwrap_or(0.0) / IN2M;
            if super::gate::overlaps_block([end_p[0] as f64, end_p[1] as f64], r_in, t) {
                if let Some(cut) = super::gate::rest_legal_cut(leg, r_in, t) {
                    end_p = *cut.last().unwrap_or(&end_p);
                    trail = cut;
                    return (trail, end_p, true);
                }
            }
        }
        (trail, end_p, false)
    };
    let priced = |tr: &[V2]| g2::polyline_length(tr) + tr.windows(2).map(|w| ledge_cost(w[0], w[1], &ledges)).sum::<f64>();
    let cap = self.allow_contact && rule_on(self.rules_epoch, EPOCH_77_CHARGE_CAP) && pre_gate.len() == planned.len();
    let mut charge_cut = false;
    let route = (!rule_on(self.rules_epoch, EPOCH_87_WALKED_DANGEROUS)).then(|| trails.clone()); // the count's trails
    let mut edge_spacing = None;
    for (i, leg) in trails.iter_mut().enumerate() {
        let trail = if i < planned.len() {
            let (mut tr, mut end_p, boxed) = wall_true(leg, i, planned[i]);
            // #183 (`EPOCH_77_CHARGE_CAP`, `Move::execute_from` charge cap): a gate correction that stretched the trail
            // past band + contact epsilon slides back along pre-gate -> gated to the farthest end that still fits.
            let limit = if cap { self.charge_band_in(i, leg, radii_m.get(i).copied().unwrap_or(0.0), budget_in)
                + crate::sim::BASE_CONTACT_EPSILON_IN - CHARGE_CAP_MARGIN_IN } else { f64::INFINITY };
            let cost = priced(&tr);
            if cost > limit {
                (tr, end_p, _) = wall_true(leg, i, pre_gate[i]);
                let (mut lo, mut hi) = (0.0f64, 1.0f64);
                for _ in 0..CHARGE_CAP_BISECT {
                    let mid = (lo + hi) * 0.5;
                    let c = wall_true(leg, i, g2::lerp(pre_gate[i], planned[i], mid));
                    if priced(&c.0) <= limit { lo = mid; (tr, end_p, _) = c; } else { hi = mid; }
                }
                charge_cut = true;
                notes.charge_cut += 1;
            } else if end_p != planned[i] {
                *(if boxed { &mut notes.container_cut } else { &mut notes.wall_kept }) += 1;
            } else if !self.allow_contact && cost > budget_in + DOOR_BAND_SLACK_IN && tr.len() > 2
                && rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
                // The outer grid cells can take the route past the placement margin.
                // Keep both ends and bring the bends inside it too, so the final hop
                // back to the gated end is paid for within the same band.
                let edge = BOUNDS_MARGIN_M / IN2M;
                let high = t.board_in().map(|side| (side - edge) as f32);
                let mut bounded = tr.clone();
                if bounded.last() != Some(&end_p) { bounded.push(end_p); }
                let last = bounded.len() - 1;
                let clamp = |p: V2| [p[0].clamp(edge as f32, high[0]), p[1].clamp(edge as f32, high[1])];
                for (p, &prev) in bounded[1..last].iter_mut().zip(&tr) {
                    let projected = clamp(*p);
                    if projected == *p { continue; }
                    // Meet the margin along the original approach. Moving the entire
                    // leg inward can cut through a neighbour's spacing zone.
                    if clamp(prev) == prev {
                        let mut fraction = 1.0_f64;
                        for axis in 0..2 {
                            if projected[axis] != p[axis] {
                                fraction = fraction.min((projected[axis] - prev[axis]) as f64
                                    / (p[axis] - prev[axis]) as f64);
                            }
                        }
                        *p = clamp(g2::lerp(prev, *p, fraction));
                    } else {
                        *p = projected;
                    }
                }
                let r = radii_m.get(i).copied().unwrap_or(0.0);
                let (clearance, zones) = edge_spacing.get_or_insert_with(|| self.planner_spacing());
                let step = super::cost::StepOpts::new(*clearance, if self.through_units() { &[] } else { zones });
                if priced(&bounded) <= budget_in
                    && !bounded.windows(2).any(|s| super::cost::step_blocked(s[0], s[1], &walls, &step))
                    && (self.ignores_difficult || budget_in <= self.cap_in()
                        || !leg_crosses(&self.after_start(i, &bounded), r, t, terrain::is_difficult, self.rules_epoch)) {
                    tr = bounded;
                }
            }
            planned[i] = end_p;
            tr
        } else {
            retrace_to(leg, starts[i], starts[i])
        };
        *leg = trail;
        // :6317-6322 — the climb is movement spent: it joins the arc, and the largest one is logged.
        let climb: f64 = leg.windows(2).map(|w| ledge_cost(w[0], w[1], &ledges)).sum();
        arc_in = arc_in.max(g2::polyline_length(leg) + climb);
        climb_in = climb_in.max(climb);
        if climb > 0.0 && rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_CHARGE_CLIMB) {
            climbs.resize(i + 1, 0.0);
            climbs[i] = climb;
        }
    }
    if cap && planned.len() > 1 {
        let shapes: Vec<_> = self.movers.iter().map(|m| state.shape_at(m.unit, m.model)).collect();
        let radii_in: Vec<f64> = radii_m.iter().map(|r| r / IN2M).collect();
        let chain = state.book(self.si).chain_in_at(self.rules_epoch);
        notes.charge_torn = !super::gate::coherent_placement(&planned, &radii_in,
            super::gate::GateFlags { shapes: &shapes, coherent_chain_in: chain, ..Default::default() });
    }
    if regroup_133 {
        // EPOCH_133_REGROUP_BEST_EFFORT (GF / AoF 3.6 p.12): `dangerous` above read the zero-length start trails;
        // re-read it over the settled pull segments now that `wall_true` has finalised `planned`.
        dangerous = starts.iter().zip(&planned).enumerate().map(|(i, (&a, &b))|
            self.crosses_dangerous(i, &[a, b], radii_m.get(i).copied().unwrap_or(0.0))).collect();
    }
    if walked && rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_DANGEROUS_WALKED_PATH) {
        dangerous = trails.iter().enumerate().map(|(i, leg)|
            self.crosses_dangerous(i, leg, radii_m.get(i).copied().unwrap_or(0.0))).collect();
    }
    if walked || (regroup_133 && arc_in * IN2M > OVERLAP_EPS_M) {
        self.danger_notes(&mut notes, route.as_ref().unwrap_or(&trails), radii_m);
    }
    let end: Vec<V3> = self
        .movers
        .iter()
        .enumerate()
        .map(|(i, m)| {
            let p = planned.get(i).copied().unwrap_or_else(|| t.to_inch(pos_of(state, *m)));
            // DS-GMC2 (`EPOCH_92_MELEE_CAUSES`, `gate::to_world_f32`): moved endpoints use the same
            // `to_world_f32` multiply-then-subtract as every intermediate step and the table (avoiding 1-ULP `from_inch`
            // drift that flips exact contact/separation tie-breaks); unmoved (`!stirred`) models keep `self.pos[i]`.
            let w = if rule_on(self.rules_epoch, EPOCH_92_MELEE_CAUSES) {
                if !stirred {
                    self.pos[i]
                } else {
                    let [x, z] = super::gate::to_world_f32(p, t.board_in());
                    [x, 0.0, z]
                }
            } else {
                t.from_inch(p, 0.0)
            };
            // G4R5 R3 + R3b (`EPOCH_73_V36`, table twin `_apply_model_positions`): a model stands where its route ends:
            // on the roof of the container footprint it ends on, else on the table, so one that walks off a roof is back
            // at y 0. Below epoch 73 it keeps the start height.
            let y = if rule_on(self.rules_epoch, EPOCH_73_V36) {
                crate::sight::surface_y_m(t, [w[0] as f64, w[2] as f64], self.rules_epoch) as f32
            } else { self.pos[i][1] };
            [w[0], y, w[2]]
        })
        .collect();
    Landing { sidestep_spent, shorten_covered: !self.allow_contact && rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES),
        movers: self.movers.clone(), end, budget_in, arc_in, climb_in, climbs, dangerous, trails, call, charge_cut, notes, pose: None, hit: None }
}
}

/// `retrace_to` — THE step the arc measure lives or dies
/// on. `last_move_paths` (:5062) does not publish the solver's routed polyline;
/// it publishes the route RETRACED to the gated endpoint, i.e. trimmed to the
/// STRAIGHT-LINE displacement plus one hop to the end. So the arc
/// `last_move_remaining_in` :8659 subtracts is bounded by twice the
/// displacement, not by the bent route's length — a charge that walked 16" of
/// arc to move 9" can still have budget left for the snap. Measuring the routed
/// arc instead starves every bent charge and is what an earlier draft of this
/// rung got wrong.
fn retrace_to(route: &[V2], start: V2, gated: V2) -> Vec<V2> {
    let straight = g2::distance_to(start, gated);
    if straight * IN2M < OVERLAP_EPS_M {
        return vec![start];
    }
    if route.len() < 2 {
        return vec![start, gated];
    }
    let mut trimmed = g2::trim_polyline(route, straight);
    if trimmed.is_empty() {
        trimmed = vec![start];
    }
    if g2::distance_to(*trimmed.last().unwrap(), gated) * IN2M > OVERLAP_EPS_M {
        trimmed.push(gated);
    }
    trimmed
}

/// `_achieved_m` :5140 — centroid displacement, kept in INCHES like the rest
/// of this file (only the caller's absolute thresholds convert from metres).
fn achieved_in(before: &[V2], after: &[V2]) -> f64 {
    g2::distance_to(super::centroid(before), super::centroid(after))
}

/// `rescue_should_fire` :1526 — collapse, a self-inflicted tear, or a
/// committed distant move that lost over 20% of its plan to the gate.
fn rescue_should_fire(
    ach_in: f64,
    planned_in: f64,
    post_coherent: bool,
    start_coherent: bool,
    goal_gap_in: f64,
    reach_in: f64,
) -> bool {
    if planned_in <= 0.01 / IN2M {
        return false;
    }
    if ach_in < planned_in * 0.25 || (!post_coherent && start_coherent) {
        return true;
    }
    ach_in < planned_in * 0.8 && goal_gap_in > reach_in
}

/// ONE trail against ONE terrain class — `_path_crosses_terrain` :6963 leg by
/// leg, at half-cell steps, with the base EDGE included (`base_in_terrain`). From
/// `EPOCH_199_MARK_GRANTS` each leg is measured whole (`Terrain::way_crosses`).
pub(crate) fn leg_crosses(leg: &[V2], r: f64, t: &Terrain, class: fn(i32) -> bool, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return leg.windows(2).any(|w| t.way_crosses(t.from_inch(w[0], 0.0), t.from_inch(w[1], 0.0), r, class));
    }
    let cell_m = terrain::CELL_IN * IN2M;
    for w in leg.windows(2) {
        let (a, b) = (t.from_inch(w[0], 0.0), t.from_inch(w[1], 0.0));
        let span = g2::distance_to(w[0], w[1]) * IN2M;
        let steps = ((span / (cell_m * 0.5)).ceil() as i64).max(1);
        for k in 0..=steps {
            let f = k as f64 / steps as f64;
            if terrain::base_in_terrain(geom::add(a, geom::mul(geom::sub(b, a), f)), r, t, class) {
                return true;
            }
        }
    }
    false
}

/// From `PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT`: does the last step into contact `from` -> `to` (world metres) enter
/// Difficult ground with the whole base while the unit (`over_cap`: the longest way of all its movers, their part of
/// this step included) would pass the 6" cap? A unit that ignores Difficult ground (Strider or Flying,
/// `sim::ignores_difficult`) is never held.
fn contact_over_difficult_cap(state: &State, t: &Terrain, acting: usize, m: Mover, from: V3, to: V3,
    rules_epoch: u32) -> bool {
    rule_on(rules_epoch, crate::acts::PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT)
        && !ignores_difficult(state, acting, rules_epoch)
        && leg_crosses(&[t.to_inch(from), t.to_inch(to)], radius_of(state, m), t, terrain::is_difficult, rules_epoch)
}

/// `SoloController._charge_move` through `Move::execute`, for ONE
/// charge. `None` = the port declines and the caller keeps its rigid move: no
/// board, no models on one side, or a target with nothing left to charge.
#[allow(clippy::too_many_arguments)]
pub fn charge_move(
    state: &State,
    t: &Terrain,
    si: usize,
    ci: usize,
    band_in: f64,
    hero_attach: bool,
    fast_planner: bool,
    guard: i64,
) -> Option<Landing> {
    MoveRules::default().charge_move(state, t, si, ci, band_in, hero_attach, fast_planner, guard)
}

/// `SoloController._move_toward` -> `Move::execute` for a NON-charge
/// move (ADVANCE, RUSH, the post-melee consolidation, Hit & Run's step): the
/// same two passes and the same distance truth as a charge, aimed at a
/// destination the caller already picked instead of at a target's near face.
/// `None` = the port declines and the caller keeps its rigid translation.
///
/// The boxed/sidestep escape :4960 (S8), `gate::finalize_placement`,
/// the stall escalation :4820 (S7) and the gate-collapse ladder :4890
/// (S6) are all entered below. Epoch-6 charges share final placement but
/// retain the table's exclusion from stall, ladder and boxed retries.
#[allow(clippy::too_many_arguments)]
pub fn plain_move(
    state: &State,
    t: &Terrain,
    si: usize,
    dest: V3,
    band_in: f64,
    hero_attach: bool,
    fast_planner: bool,
    guard: i64,
) -> Option<Landing> {
    MoveRules::default().plain_move(state, t, si, dest, band_in, hero_attach, fast_planner, guard)
}

/// Rule context for movement callers; the original free function preserves epoch 0.
#[derive(Clone, Copy, Debug, Default)]
pub struct MoveRules {
    pub rules_epoch: u32,
}

/// True when a charge mover that has `gone_in` inches ends in Difficult ground or its way from `from` to `to` crosses it; from 241 the
/// whole unit is held to the 6" cap because the cap belongs to the unit. A model that only stands there has moved through nothing.
#[allow(clippy::too_many_arguments)]
fn way_enters_difficult(state: &State, t: &Terrain, acting: usize, m: Mover, gone_in: f64, from: [f64; 3], to: [f64; 3],
    rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT) || gone_in <= STANDS_IN
        || ignores_difficult(state, acting, rules_epoch) || !t.is_valid() { return false; }
    let (to_m, r) = (geom::to_f32(to), radius_of(state, m));
    // the rolled inches are a move of their own: only what follows them is held to the cap
    let first = start_step::own_of(state, state.attached_to[m.unit].unwrap_or(m.unit), m.unit, rules_epoch);
    let Some(from_m) = start_step::used_up(geom::to_f32(from), to_m, first, gone_in) else { return false };
    terrain::base_in_terrain(to_m, r, t, terrain::is_difficult)
        || leg_crosses(&[t.to_inch(from_m), t.to_inch(to_m)], r, t, terrain::is_difficult, rules_epoch)
}

impl MoveRules {
/// Apply the same snap to the simulator's surviving models, after movement hazards.
/// #183 (`EPOCH_77_CHARGE_CAP`): `snap_charge_state` with each mover's own trail length (`Landing::arcs`, movers order).
/// Answers the snap and how many models stayed at their band (the table's `last_snap_stayed`).
#[allow(clippy::too_many_arguments)]
pub(crate) fn snap_charge_state_per_model(self, state: &mut State, t: &Terrain, si: usize, ci: usize, arcs: &[f64], band: impl Into<ChargeBand>,
    hero_attach: bool) -> Option<(f64, usize)> {
    self.snap_own_steps(state, t, si, ci, arcs, &band.into(), hero_attach, None)
}

/// The same for a charge the player put down by hand: where the nearest model may not take its step, the next one is asked.
#[allow(clippy::too_many_arguments)]
pub(crate) fn snap_placed_charge(self, state: &mut State, t: &Terrain, si: usize, ci: usize, arcs: &[f64], band: &ChargeBand,
    hero_attach: bool) -> Option<(f64, usize)> {
    self.snap_own_steps(state, t, si, ci, arcs, band, hero_attach, Some(&[]))
}

#[allow(clippy::too_many_arguments)]
fn snap_own_steps(self, state: &mut State, t: &Terrain, si: usize, ci: usize, arcs: &[f64], band: &ChargeBand, hero_attach: bool,
    tried: Option<&[usize]>) -> Option<(f64, usize)> {
    if let Some(snap) = super::block::block_snap(state, si, ci, self.rules_epoch) { return Some((snap, 0)); }
    let (mut from, mut to) = (movers_of(state, si), movers_of(state, ci));
    if !hero_attach { from.retain(|m| m.unit == si); to.retain(|m| m.unit == ci); }
    let (snap, delta, moving) = ChargePose { state, positions: &[] }.snap_per_model(&from, &to, arcs, band, Some(t), si, self.rules_epoch, tried)?;
    for (m, _) in from.iter().zip(&moving).filter(|(_, mv)| **mv) {
        state.positions[m.unit][m.model] = geom::to_f64(geom::add(pos_of(state, *m), delta));
    }
    crate::sim::stamp_moved(state, si, hero_attach, self.rules_epoch);
    Some((snap, moving.iter().filter(|m| !**m).count()))
}

pub(crate) fn snap_charge_state(self, state: &mut State, si: usize, ci: usize,
    remaining_in: f64, hero_attach: bool) -> Option<f64> {
    if !rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) { return None; }
    if let Some(snap) = super::block::block_snap(state, si, ci, self.rules_epoch) { return Some(snap); }
    let mut from = movers_of(state, si);
    let mut to = movers_of(state, ci);
    if !hero_attach { from.retain(|m| m.unit == si); to.retain(|m| m.unit == ci); }
    let (snap, delta) = ChargePose { state, positions: &[] }.snap(&from, &to, remaining_in)?;
    for m in from {
        state.positions[m.unit][m.model] = geom::to_f64(geom::add(pos_of(state, m), delta));
    }
    // Wave 4 (port-entrenched) — the engage snap is an EXECUTED move.
    crate::sim::stamp_moved(state, si, hero_attach, self.rules_epoch);
    Some(snap)
}

/// The charge close-in (`EPOCH_113_CHARGE_CLOSE_IN`, table twin `SoloController.charge_close_in`): once the charge has
/// engaged and snapped, every charging model not yet in base contact is re-placed from where it stood BEFORE the charge
/// (`start`): into base contact with a target model, or as close as possible, by a route that fits the band and keeps
/// the unit coherent (`close_in::CloseIn`). When the unit lost models on the way (a Dangerous test), the start no longer
/// lines up and each model moves from where it stands by its own leftover (`band_in - arcs[i]`). Returns the models moved.
#[allow(clippy::too_many_arguments)]
pub(crate) fn charge_close_in_state(self, state: &mut State, start: &State, t: &Terrain, si: usize, ti: usize, arcs: &[f64],
    band: impl Into<ChargeBand>, hero_attach: bool, toll: Toll) -> usize {
    if !rule_on(self.rules_epoch, EPOCH_113_CHARGE_CLOSE_IN) || !t.is_valid() { return 0; }
    let (mut from, mut to, mut was) = (movers_of(state, si), movers_of(state, ti), movers_of(start, si));
    if !hero_attach { from.retain(|m| m.unit == si); to.retain(|m| m.unit == ti); was.retain(|m| m.unit == si); }
    let lined = was.len() == from.len() && was.iter().zip(&from).all(|(a, b)| a.unit == b.unit && a.model == b.model);
    let origin: Vec<[f64; 3]> = if lined { was.iter().map(|m| start.positions[m.unit][m.model]).collect() }
        else { from.iter().map(|m| state.positions[m.unit][m.model]).collect() };
    let (mut band, gone) = (band.into(), (0..from.len()).map(|i| arcs.get(i).copied().unwrap_or(f64::INFINITY)).collect::<Vec<_>>());
    if from.iter().enumerate().any(|(i, m)| way_enters_difficult(state, t, self.mover_rules(state, si, m), *m, gone[i], origin[i], state.positions[m.unit][m.model], self.rules_epoch)) {
        band = band.held(state, si, self.rules_epoch);
    }
    self.close_in_or_held(state, t, (si, ti), (&origin, &gone, lined), &band, hero_attach, toll)
}

/// The close-in of a charge from `origin` within `band`, each mover having `gone` so far (`lined`: all of the band counts from there, else
/// what is left of it). No way leads into Difficult ground then for a model it slows. From 241, where such a model misses the enemy with that
/// ground in reach and nobody has gone more than 6", once more with everybody held to 6", which opens it: taken when more models touch, or as
/// many and one ends closer while nobody ends further off.
#[allow(clippy::too_many_arguments)]
fn close_in_or_held(self, state: &mut State, t: &Terrain, (si, ti): (usize, usize), (origin, gone, lined): (&[[f64; 3]], &[f64], bool),
    band: &ChargeBand, hero_attach: bool, toll: Toll) -> usize {
    let (mut from, mut to, caps) = (movers_of(state, si), movers_of(state, ti), start_step::caps(state, si, self.rules_epoch));
    let over = |(m, gone): (&Mover, &f64)| caps.iter().any(|c| c.0 == m.unit && *gone > c.1 + STANDS_IN);
    if !hero_attach { from.retain(|m| m.unit == si); to.retain(|m| m.unit == ti); }
    let run = |end: &mut State, band: &ChargeBand| {
        let left = |(m, gone): (&Mover, &f64)| if lined { band.mover(*m) } else { (band.mover(*m) - gone).max(0.0) };
        self.charge_close_in_from(end, t, si, ti, origin.to_vec(), from.iter().zip(gone).map(left).collect(), band, hero_attach, toll)
    };
    if !rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT) || band.is_held(state, si, self.rules_epoch) || from.iter().zip(gone).any(over) {
        return run(state, band);
    }
    let mut held = state.clone();
    let n = run(state, band);
    // how far each charger ends from the enemy, `reach` where he touches
    let reach = crate::sim::BASE_CONTACT_EPSILON_IN;
    let gaps = |s: &State| -> Vec<f64> { from.iter().map(|m| to.iter().map(|e| geom::pair_gap_m(pos_of(s, *m), radius_of(s, *m), s.shape_at(m.unit, m.model),
        pos_of(s, *e), radius_of(s, *e), s.shape_at(e.unit, e.model)) / IN2M).fold(f64::INFINITY, f64::min).max(reach)).collect() };
    let first = gaps(state);
    let missing: Vec<V3> = from.iter().zip(origin).zip(&first).filter(|((m, _), gap)| **gap > reach && !ignores_difficult(state, self.mover_rules(state, si, m), self.rules_epoch))
        .map(|((_, p), _)| geom::to_f32(*p)).collect();
    let foes: Vec<V3> = to.iter().map(|m| pos_of(state, *m)).collect();
    let bases = [&from, &to].map(|u| u.iter().map(|m| radius_of(state, *m)).fold(0.0, f64::max));
    let cap = caps.iter().map(|c| c.1).fold(0.0, f64::max);
    if missing.is_empty() || !t.within_reach(&missing, &foes, cap * IN2M, bases, terrain::is_difficult) { return n; }
    let (k, second) = (run(&mut held, &band.held(state, si, self.rules_epoch)), gaps(&held));
    let touching = |gaps: &[f64]| gaps.iter().filter(|gap| **gap <= reach).count();
    let closer = first.iter().zip(&second).all(|(a, b)| *b <= a + STANDS_IN) && first.iter().zip(&second).any(|(a, b)| *b < a - STANDS_IN);
    if touching(&second) < touching(&first) || touching(&second) == touching(&first) && !closer { return n; }
    *state = held;
    k
}

/// Adds to `arcs` the last step into contact each mover of `si` took from `before` to `after`, from 241.
pub(crate) fn pay_snap(self, arcs: &mut [f64], before: &State, after: &State, si: usize) {
    if !rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT) { return; }
    for (arc, m) in arcs.iter_mut().zip(movers_of(before, si)) { *arc += f64::from(geom::length(geom::sub(pos_of(after, m), pos_of(before, m)))) / IN2M; }
}

/// `[Flying, Traversal]` of a way the whole unit goes together. A Flying member and one with Traversal both pass other units.
pub(crate) fn passes(self, state: &State, si: usize) -> (bool, bool) {
    let all = |rules: &[&str]| crate::model_allowance::all_have(state, si, rules, self.rules_epoch);
    let flying = all(&["Flying"]);
    (flying, all(&["Traversal"]) || (!flying && all(&["Flying", "Traversal"])))
}

/// The unit whose rules mover `m` of unit `si` goes by: his own where a joined Hero and his squad move each by their own, else the unit's.
fn mover_rules(self, state: &State, si: usize, m: &Mover) -> usize {
    if crate::model_allowance::by_member(state, si, self.rules_epoch) { m.unit } else { si }
}

/// What each mover's way crosses. Flying and Traversal cross other units from `PENDING_EPOCH_JOINED_MOVEMENT` (GF / AoF Core Rules
/// v3.6.1 p. 2, Flying; army books v3.6.1, Traversal); `held`: the move is held to 6", so Difficult ground is open to everybody.
fn passages(self, state: &State, si: usize, movers: &[Mover], held: bool) -> Vec<super::close_in::Passage> {
    let crosses = rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_JOINED_MOVEMENT) && matches!(state.profile(si).game_system.as_str(), "gf" | "aof");
    movers.iter().map(|m| {
        let at = self.mover_rules(state, si, m);
        let has = |rule: &str| acting_rules(state, at, self.rules_epoch).iter().any(|r| r == rule);
        let flying = has("Flying");
        let difficult_in = if held || ignores_difficult(state, at, self.rules_epoch) { f64::INFINITY } else { start_step::own_of(state, si, m.unit, self.rules_epoch) };
        super::close_in::Passage { flying, units: crosses && (flying || has("Traversal")), difficult_in }
    }).collect()
}

/// `charge_close_in_state` with the origins (WORLD metres, movers order) and the allowances (inches) given - what the table's
/// door (`close_in::table_charge_close_in`) hands in from its own move paths; `band` = the charge's granted band (one that `is_held`
/// means the unit is already held to the Difficult cap). Returns the models moved.
#[allow(clippy::too_many_arguments)]
pub(crate) fn charge_close_in_from(self, state: &mut State, t: &Terrain, si: usize, ti: usize, origin: Vec<[f64; 3]>,
    budget: Vec<f64>, band: impl Into<ChargeBand>, hero_attach: bool, toll: Toll) -> usize {
    if !rule_on(self.rules_epoch, EPOCH_113_CHARGE_CLOSE_IN) || !t.is_valid() { return 0; }
    if super::block::closes_as_block(state, si, self.rules_epoch) { return 0; }
    let (mut from, mut to) = (movers_of(state, si), movers_of(state, ti));
    if !hero_attach { from.retain(|m| m.unit == si); to.retain(|m| m.unit == ti); }
    if origin.len() != from.len() || budget.len() != from.len() { return 0; }
    let n = super::close_in::CloseIn {
        ways: self.passages(state, si, &from, band.into().is_held(state, si, self.rules_epoch)),
        t, movers: from.iter().map(|m| (m.unit, m.model)).collect(), foes: to.iter().map(|m| (m.unit, m.model)).collect(),
        origin, budget, chain_in: state.book(si).chain_in_at(self.rules_epoch),
        whole_base: rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS), toll,
    }.run(state);
    if n > 0 { crate::sim::stamp_moved(state, si, hero_attach, self.rules_epoch); }
    n
}

/// G4-C8b (`EPOCH_73_V36`) — `SoloController.pile_in` (solo_controller.gd:11000), which the table runs once the charger
/// has stood: each defender model without base contact steps up to 3" toward its own `charge_contact_slots` slot, the
/// model nearest its slot first, on the longest of eleven fractions of the step that clears the walls and overlaps no
/// base; the longest that also keeps the defender coherent wins. Returns the models moved. Not ported: the regiment
/// skip, oval bases in the coherency preference (round discs, as the placement ladder's round arm).
pub(crate) fn pile_in_state(self, state: &mut State, t: &Terrain, si: usize, ti: usize, hero_attach: bool) -> usize {
    if super::block::closes_as_block(state, ti, self.rules_epoch) { return 0; }
    let (mut dm, mut cm) = (movers_of(state, ti), movers_of(state, si));
    if !hero_attach { dm.retain(|m| m.unit == ti); cm.retain(|m| m.unit == si); }
    // `EPOCH_113_CHARGE_CLOSE_IN`: the book pile-in - each defender model not in contact moves up to 3" by the same
    // close-in as the chargers (any free contact point on any charging model, routed around walls and bases).
    if rule_on(self.rules_epoch, EPOCH_113_CHARGE_CLOSE_IN) {
        if !t.is_valid() { return 0; }
        return super::close_in::CloseIn {
            // a 3" step never passes the 6" of Difficult and Unstable ground
            ways: self.passages(state, ti, &dm, true),
            t, movers: dm.iter().map(|m| (m.unit, m.model)).collect(), foes: cm.iter().map(|m| (m.unit, m.model)).collect(),
            origin: dm.iter().map(|m| state.positions[m.unit][m.model]).collect(), budget: vec![PILE_IN_MAX_IN; dm.len()], chain_in: state.book(ti).chain_in_at(self.rules_epoch),
            whole_base: rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS), toll: Toll::Unstable,
        }.run(state);
    }
    let inch = |p: V3| [p[0] / IN2M as f32, p[2] / IN2M as f32];
    let radii: Vec<f64> = dm.iter().map(|m| radius_of(state, *m) / IN2M).collect();
    let mpos: Vec<V2> = dm.iter().map(|m| inch(pos_of(state, *m))).collect();
    let tgt: Vec<(V2, f64)> = cm.iter().map(|m| (inch(pos_of(state, *m)), radius_of(state, *m) / IN2M)).collect();
    let slots = super::charge::charge_contact_slots(&mpos, &radii, &tgt);
    let to_slot = |i: usize| slots.get(i).map_or(f64::INFINITY, |s| g2::distance_to(mpos[i], *s));
    let mut order: Vec<usize> = (0..dm.len()).collect();
    order.sort_by(|&a, &b| if (to_slot(a) - to_slot(b)).abs() > 0.0001 { to_slot(a).total_cmp(&to_slot(b)) } else { a.cmp(&b) });
    let flying = acting_rules(state, ti, self.rules_epoch).iter().any(|r| r == "Flying");
    // L-RF1 F6: a house (solid tier cell) is a wall to a walker; a flier crosses it but may not end over it
    let houses = t.solid_walls_world_m();
    let walls: Vec<[[f32; 2]; 2]> = if flying { Vec::new() } else { t.walls_world_m().iter().copied().chain(houses.iter().copied()).collect() };
    let on_house = |c: V3, r: f64| t.solid_at(f64::from(c[0]) / t.in2m(), f64::from(c[2]) / t.in2m())
        || houses.iter().any(|w| g2::point_seg_distance([c[0], c[2]], w[0], w[1]) < r + 0.001);
    let chain = state.book(ti).chain_in_at(self.rules_epoch);
    let mut moved = 0;
    for i in order {
        let (m, p, r) = (dm[i], pos_of(state, dm[i]), radius_of(state, dm[i]));
        let gap = |q: V3, rq: f64| (p[0] - q[0]).hypot(p[2] - q[2]) as f64 - r - rq;
        let near = cm.iter().map(|c| gap(pos_of(state, *c), radius_of(state, *c))).fold(f64::INFINITY, f64::min);
        let Some(slot) = slots.get(i).filter(|_| near > crate::sim::BASE_CONTACT_EPSILON_IN * IN2M) else { continue };
        let to = [slot[0] as f64 * IN2M - p[0] as f64, slot[1] as f64 * IN2M - p[2] as f64];
        let len = to[0].hypot(to[1]);
        let full = (3.0 * IN2M).min((len - 0.001).max(0.0));
        if len <= 0.0005 || full <= 0.0005 { continue; }
        let (mut legal, mut chosen) = (None, None);
        for frac in [1.0, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1, 0.05] {
            let c: V3 = [p[0] + (to[0] / len * full * frac) as f32, p[1], p[2] + (to[1] / len * full * frac) as f32];
            let blocked = walls.iter().any(|w| g2::seg_seg_distance([p[0], p[2]], [c[0], c[2]], w[0], w[1]) < r + 0.001);
            let overlaps = (0..state.units()).any(|u| (0..state.positions[u].len()).any(|k| {
                !(u == m.unit && k == m.model) && (c[0] - state.positions[u][k][0] as f32).hypot(c[2] - state.positions[u][k][2] as f32) as f64
                    - r - radius_of(state, Mover { unit: u, model: k }) < -0.0005
            }));
            if blocked || overlaps || on_house(c, r) { continue; }
            legal.get_or_insert(c);
            let cfg: Vec<V2> = dm.iter().map(|d| if d.unit == m.unit && d.model == m.model { inch(c) } else { inch(pos_of(state, *d)) }).collect();
            if dm.len() <= 1 || (super::components_r(&cfg, &radii).len() == 1 && super::max_edge_spread_r(&cfg, &radii) <= chain) {
                chosen = Some(c);
                break;
            }
        }
        if let Some(c) = chosen.or(legal) {
            state.positions[m.unit][m.model] = geom::to_f64(c);
            moved += 1;
        }
    }
    moved
}

#[allow(clippy::too_many_arguments)]
pub fn charge_move(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: impl Into<ChargeBand>, hero_attach: bool, fast_planner: bool, guard: i64) -> Option<Landing> {
    let band = band.into();
    let (land, short) = self.charge_landing(state, t, si, ci, &band, hero_attach, fast_planner, guard)?;
    if short {
        return self.plain_move(state, t, si, unit_centre(state, ci),
            band.slowest_in(), hero_attach, fast_planner, guard);
    }
    Some(land)
}

/// DS-GMC2: table-direct charge move (`SoloController._charge_move`) — executes the charge landing directly
/// without `#857`'s replay-only `plain_move` fallback. Used on the step path (`Seams::charge_direct`).
#[allow(clippy::too_many_arguments)]
pub fn charge_move_direct(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: impl Into<ChargeBand>, hero_attach: bool, fast_planner: bool, guard: i64) -> Option<Landing> {
    self.charge_landing(state, t, si, ci, &band.into(), hero_attach, fast_planner, guard).map(|(land, _)| land)
}

/// G4-C2 (c): would the table's declaration probe (`charge_path_probe`) accept this charge? False when the whole
/// formation, planned the way `Move::execute` plans it, still ends short of the engage ring. `true` when the port
/// declines (no board, no models): it has no opinion then.
pub fn charge_reaches_contact(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: impl Into<ChargeBand>, hero_attach: bool) -> bool {
    self.charge_reach(state, t, si, ci, band, hero_attach).is_none_or(|r| r.reaches)
}

/// One-core-move MV-9b: the charge declaration gate's full answer over the same predicate `charge_reaches_contact`
/// uses (`fast_planner = true`, `FAST_PLANNER_GUARD`). `None` when the board or models are absent.
pub fn charge_reach(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: impl Into<ChargeBand>, hero_attach: bool) -> Option<ChargeReach> {
    let band = band.into();
    let (land, short, closest, failed_clauses) =
        self.charge_eval(state, t, si, ci, &band, hero_attach, true, crate::mv::FAST_PLANNER_GUARD)?;
    Some(ChargeReach {
        reaches: !short,
        band_in_used: land.budget_in,
        arc_in: land.arc_in,
        remaining_in: land.remaining_in(),
        residual_in: if closest.is_finite() { closest } else { -1.0 },
        failed_clauses,
    })
}

/// From `EPOCH_199_MARK_GRANTS`: the landing a declared charge really takes. When the snap closes it and the judge agrees, it is
/// `land` as solved. A snap that a friend blocks, or that ends on a forbidden spot, is replaced by the close-in, so the
/// declaration, the search and the door read one landing. `None`: no legal way into contact, the charge is not declared.
fn landed_charge(self, state: &State, t: &Terrain, land: &Landing, si: usize, ci: usize) -> Option<Landing> {
    let (mut snapped, mut closed) = (land.clone(), land.clone());
    let paid = snapped.snap_charge_on(state, t, si, ci, self.rules_epoch).is_some_and(|s| s >= 0.0);
    if paid && !self.past_the_cap(state, t, &snapped, si) && self.charge_allowed(state, t, &snapped) { return Some(land.clone()); }
    let cap = self.cap_after_snap(state, t, &snapped, si);
    let done = self.close_charge_capped(state, t, &mut closed, si, ci, cap)
        && closed.snap_charge_on(state, t, si, ci, self.rules_epoch).is_some_and(|s| s >= 0.0) && !self.past_the_cap(state, t, &closed, si);
    done.then_some(closed)
}

/// Does Difficult ground that the way of `land` entered, its last step into contact included, hold the whole unit to 6" from 241?
pub(crate) fn cap_after_snap(self, state: &State, t: &Terrain, land: &Landing, si: usize) -> bool {
        rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT) && land.movers.iter().zip(land.gone_in(state, t)).zip(&land.end).any(|((m, gone_in), to)|
            way_enters_difficult(state, t, self.mover_rules(state, si, m), *m, gone_in, state.positions[m.unit][m.model], geom::to_f64(*to), self.rules_epoch))
    }

/// Has a model of `land` gone further than the 6" such ground holds the whole unit to? The plan within them is asked then (`charge_eval`).
fn past_the_cap(self, state: &State, t: &Terrain, land: &Landing, si: usize) -> bool {
    let caps = start_step::caps(state, si, self.rules_epoch);
    land.arcs().iter().zip(&land.movers).any(|(gone, m)| caps.iter().any(|c| c.0 == m.unit && *gone > c.1 + STANDS_IN)) && self.cap_after_snap(state, t, land, si)
}

/// Is this charge asked for free contact spots when its plan ends short, and for its coherency? Where the members go each their own
/// distance, and from `PENDING_EPOCH_CHARGE_SEEKS_CONTACT` everywhere.
fn seeks_contact(self, land: &Landing) -> bool {
    !land.notes.models.is_empty() || !land.notes.own.is_empty() || rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_CHARGE_SEEKS_CONTACT)
}

/// Does the judge (`legal::move_new_illegal`) accept this charge landing? One that `seeks_contact` must also end together, unless the
/// unit started apart.
fn charge_allowed(self, state: &State, t: &Terrain, land: &Landing) -> bool {
    let coherent = |s: &State| self.unit_coherent_now(s, t, land.movers[0].unit, true);
    let landed = || { let mut after = state.clone(); land.place(&mut after); after };
    super::legal::move_new_illegal(state, t, land, true, false, self.rules_epoch).1.is_empty()
        && (!self.seeks_contact(land) || coherent(&landed()) || !coherent(state))
}

/// The close-in on a charge's landing, on ground that costs nothing first; while the judge refuses the landing either way,
/// again through ruins and then across Dangerous ground (from `EPOCH_199_MARK_GRANTS`), and the unit takes its one Dangerous
/// test for this charge (GF / AoF 3.6.1). Counts the models moved in `notes.closed_in`; false = not taken, `land` as it was.
pub fn close_charge(self, state: &State, t: &Terrain, land: &mut Landing, si: usize, ti: usize) -> bool {
    let capped = self.cap_after_snap(state, t, land, si);
    self.close_charge_capped(state, t, land, si, ti, capped)
}

fn close_charge_capped(self, state: &State, t: &Terrain, land: &mut Landing, si: usize, ti: usize, capped: bool) -> bool {
    let (before, owed) = (land.end.clone(), land.toll());
    for toll in [Toll::Free, Toll::Unstable, Toll::Dangerous].into_iter().filter(|x| *x >= owed) {
        if toll > owed && (!rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) || self.charge_allowed(state, t, land)) { break; }
        let n = self.charge_close_in_at(state, t, land, si, ti, toll, capped);
        if self.charge_allowed(state, t, land) {
            land.notes.closed_in = land.notes.closed_in.max(n);
            if toll > owed {
                land.dangerous.fill(true);
                (land.notes.dangerous_models, land.notes.unstable) = (land.movers.len(), toll == Toll::Unstable);
                land.notes.dangerous_dice = land.movers.iter().map(|m| state.wounds[m.unit].get(m.model).copied().unwrap_or(1).max(1)).sum();
            }
            return true;
        }
        land.end.clone_from(&before);
    }
    false
}

/// The close-in (`close_in::table_charge_close_in`) on `land`: the charger stands at the landing on a copy of `state`, each
/// model starts from where it stood before the move with the charge's granted band, and the models it moves are written
/// back into `land.end` (the published trails then end there too). Returns the models moved.
#[allow(clippy::too_many_arguments)]
fn charge_close_in_at(self, state: &State, t: &Terrain, land: &mut Landing, si: usize, ti: usize, toll: Toll, capped: bool) -> usize {
    let mut landed = state.clone();
    for (m, p) in land.movers.iter().zip(&land.end) { landed.positions[m.unit][m.model] = geom::to_f64(*p); }
    let origins: Vec<[f64; 3]> = land.movers.iter().map(|m| state.positions[m.unit][m.model]).collect();
    let band = if capped { land.band().held(state, si, self.rules_epoch) } else { land.band() };
    let n = self.close_in_or_held(&mut landed, t, (si, ti), (&origins, &land.gone_in(state, t), true), &band, true, toll);
    for (m, p) in land.movers.iter().zip(land.end.iter_mut()) { *p = pos_of(&landed, *m); }
    n
}

/// `SoloController.unit_coherent_now` :10632 — is the unit's CURRENT configuration (its own models plus the attached
/// heroes') one coherent chain? The chain length is the acting unit's own (6" skirmish, else 9"). `true` when there is no
/// board or at most one model: no opinion then.
pub fn unit_coherent_now(self, state: &State, t: &Terrain, si: usize, hero_attach: bool) -> bool {
    let mut movers = movers_of(state, si);
    if !hero_attach { movers.retain(|m| m.unit == si); }
    if movers.len() <= 1 || !t.is_valid() { return true; }
    let starts: Vec<V2> = movers.iter().map(|m| t.to_inch(pos_of(state, *m))).collect();
    let radii_in: Vec<f64> = movers.iter().map(|m| radius_of(state, *m) / IN2M).collect();
    let shapes: Vec<_> = movers.iter().map(|m| state.shape_at(m.unit, m.model)).collect();
    let chain = if rule_on(self.rules_epoch, EPOCH_6_TABLE_RULES) {
        state.book(si).chain_in_at(self.rules_epoch)
    } else {
        super::MAX_CHAIN_IN
    };
    super::gate::coherent_placement(&starts, &radii_in,
        super::gate::GateFlags { shapes: &shapes, coherent_chain_in: chain, ..Default::default() })
}

/// The charge landing and whether it ENDS SHORT (#857): the table re-gates such a charge to a Rush.
#[allow(clippy::too_many_arguments)]
fn charge_landing(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: &ChargeBand, hero_attach: bool, fast_planner: bool, guard: i64) -> Option<(Landing, bool)> {
    self.charge_eval(state, t, si, ci, band, hero_attach, fast_planner, guard).map(|(l, s, _, _)| (l, s))
}

/// `charge_by` as the planner prefers it, round Difficult and Dangerous ground. From `EPOCH_199_MARK_GRANTS`, only while no such
/// way reaches the target, through the ground: Difficult terrain within its 6" cap, then Dangerous ground with the unit's one
/// test, then both (GF / AoF 3.6.1 Difficult and Dangerous Terrain: neither forbids the charge). None reaches it: the first
/// answer stands.
#[allow(clippy::too_many_arguments)]
fn charge_eval(self, state: &State, t: &Terrain, si: usize, ci: usize,
    band: &ChargeBand, hero_attach: bool, fast_planner: bool, guard: i64) -> Option<(Landing, bool, f64, String)> {
    if band.models.is_empty() && crate::model_allowance::individual(state, si, self.rules_epoch) { return None; }
    let by = |open| self.charge_by(state, t, si, ci, band, hero_attach, fast_planner, guard, open);
    let first = by([false; 2])?;
    if !first.1 || !hero_attach || !rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || super::block::closes_as_block(state, si, self.rules_epoch) { return Some(first); }
    [[true, false], [false, true], [true, true]].into_iter().find_map(|x| by(x).filter(|c| !c.1)).or(Some(first))
}

/// One plan of the charge, `open` as in `Move::open`. `None` without a board or models, and when no such ground lies on any way
/// within the band, so that the first plan stands.
#[allow(clippy::too_many_arguments)]
fn charge_by(self, state: &State, t: &Terrain, si: usize, ci: usize, band: &ChargeBand, hero_attach: bool, fast_planner: bool,
    guard: i64, open: [bool; 2]) -> Option<(Landing, bool, f64, String)> {
    let (board, band_in) = (t.board_in(), band.slowest_in());
    if !t.is_valid() || board[0] <= 0.0 || board[1] <= 0.0 {
        return None;
    }
    // AoF: Regiments p.10: a block charges as one block (`mv::block`). Out of reach, it moves toward the target instead.
    if rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN) {
        if let Some(charge) = super::block::block_charge(state, t, si, ci, band_in, self.rules_epoch) {
            return match charge {
                Ok(land) => Some((land, false, 0.0, String::new())),
                Err(why) => super::block::block_landing(state, t, si, unit_centre(state, ci), band_in, self.rules_epoch).map(|land| (land, true, f64::INFINITY, why)),
            };
        }
    }
    let half = [board[0] * 0.5 * IN2M, board[1] * 0.5 * IN2M];
    // The gate's model list is `_moving_models` (:5375) on BOTH sides; without
    // the hero_attach seam the port's own model arrays are host-only and the
    // hero must stay out of the plan too, or the landing and the engage gate
    // would measure two different units (D5-4 / G4).
    let mut movers = movers_of(state, si);
    let tgt = movers_of(state, ci);
    if !hero_attach {
        movers.retain(|m| m.unit == si);
    }
    if movers.is_empty() || tgt.is_empty() {
        return None;
    }
    let pos: Vec<V3> = movers.iter().map(|m| pos_of(state, *m)).collect();
    // :8582-8596 — aim the nearest model at the target's contact BOUNDARY; the
    // degenerate case (:8586) falls back to the old aim at the target centre.
    let (gap, dir) = nearest_charge_vector(state, &movers, &tgt);
    let goal = if !gap.is_finite() || dir == [0.0, 0.0] {
        unit_centre(state, ci)
    } else {
        let travel = band_in.min(gap);
        geom::add(unit_centre(state, si), geom::mul([dir[0], 0.0, dir[1]], travel * IN2M))
    };
    let goal = clamp_to_bounds(goal, half);
    let own_r_m = state
        .charge_probe_r
        .get(si)
        .copied()
        .filter(|r| *r > 0.0)
        .unwrap_or_else(|| pos.iter().enumerate().fold(DEFAULT_BASE_RADIUS_M, |acc, (i, _)| {
            acc.max(radius_of(state, movers[i]))
        }));
    let radii_m: Vec<f64> = movers.iter().map(|m| radius_of(state, *m)).collect();
    let (flying, traversal) = self.passes(state, si);
    let ignores_difficult = crate::model_allowance::all_ignore_difficult(state, si, self.rules_epoch);
    // :4791-4797 — pass 1 routes AROUND difficult/dangerous unless the targets
    // themselves lie in it (then going around is impossible).
    let avoid_diff = !ignores_difficult
        && !targets_in(&pos, goal, band_in, own_r_m, t, half, terrain::is_difficult);
    let avoid_dang =
        !flying && !targets_in(&pos, goal, band_in, own_r_m, t, half, terrain::is_dangerous);
    let far = |cap: f64, class: fn(i32) -> bool| gap > cap || {
        let to: Vec<V3> = tgt.iter().map(|m| pos_of(state, *m)).collect();
        let bases = [&movers, &tgt].map(|u| u.iter().map(|m| radius_of(state, *m)).fold(0.0, f64::max));
        !t.within_reach(&pos, &to, (cap + crate::sim::BASE_CONTACT_EPSILON_IN) * IN2M, bases, class)
    };
    let cap = start_step::caps(state, si, self.rules_epoch).iter().map(|c| c.1).fold(0.0, f64::max);
    if open[0] && far(if ignores_difficult { band.far_in } else { cap }, terrain::is_difficult)
        || open[1] && far(band.far_in, |k| terrain::is_dangerous(k) || terrain::is_unstable(k)) { return None; }
    let (avoid_diff, avoid_dang) = (avoid_diff && !open[0], avoid_dang && !open[1]);
    let ch = Move {
        limits: &[],
        rules_epoch: self.rules_epoch,
        state,
        t,
        si,
        ci: Some(ci),
        movers,
        pos,
        goal,
        way: None,
        own_r_m,
        avoid_dang,
        flying,
        traversal,
        ignores_difficult,
        half,
        fast_planner,
        guard,
        allow_contact: true,
        player: false,
        open,
    };
    let mut land = ch.execute(band_in, avoid_diff, &radii_m);
    // After the shared approach, each base has its own distance left. Difficult ground caps each at six.
    if !band.models.is_empty() || !band.own.is_empty() {
        let capped = land.budget_in < band_in || land.notes.difficult_cap
            || (!ignores_difficult && self.cap_after_snap(state, t, &land, si));
        if !capped || !band.models.is_empty() || cap > DIFFICULT_MOVE_CAP_IN {
            let band = if capped { band.held(state, si, self.rules_epoch) } else { band.clone() };
            (land.budget_in, land.notes.models, land.notes.own) = (band.far_in, band.models, band.own);
        }
    }
    let ext = if land.charge_cut { ch.external_discs() } else { Vec::new() };
    // #857. The table RE-GATES a charge whose executable corridor cannot reach
    // base contact within the band to a RUSH (`charge_illegal_why` :1473 ->
    // `charge_path_probe` :8764) and then runs `_move_toward` toward the target
    // centre. Mirror it at the epoch that added the probe: a charge that ends
    // SHORT of the engage ring rides the plain approach vector, not the
    // contact-aimed one. A charge that reaches the ring is untouched.
    let (mut short, mut closest, mut failed) = (false, f64::INFINITY, String::new());
    if rule_on(self.rules_epoch, EPOCH_8_PLANNER_MENU) {
        let to = movers_of(state, ci);
        let mut res = vec![f64::INFINITY; land.movers.len()];
        for (i, m) in land.movers.iter().enumerate() {
            let p = land.end[i];
            let (rc, sc) = (radius_of(state, *m), state.shape_at(m.unit, m.model));
            for e in &to {
                let gap = geom::pair_gap_m(p, rc, sc, pos_of(state, *e),
                    radius_of(state, *e), state.shape_at(e.unit, e.model)) / IN2M;
                res[i] = res[i].min(gap);
                if gap < closest { closest = gap; }
            }
        }
        let remaining = land.remaining_in();
        let eps = crate::sim::BASE_CONTACT_EPSILON_IN;
        let over_band = land.arc_in > land.budget_in + eps;
        let over_engage = closest > crate::sim::MELEE_ENGAGE_IN;
        let over_rem = closest > remaining + eps;
        short = over_engage || over_rem || (rule_on(self.rules_epoch, EPOCH_73_V36) && over_band);
        // #183 (`EPOCH_77_CHARGE_CAP`, table twin `charge_snap_pick`): clause 1 stays; the closing model's OWN leftover
        // pays its snap (GF 3.6 p.9), not the unit's shared remainder.
        if rule_on(self.rules_epoch, EPOCH_77_CHARGE_CAP) {
            short = over_band || snap_pick(&res, &land.arcs(), &land.band().each(state, si)).is_none();
        }
        // #183 (`EPOCH_77_CHARGE_CAP`): a charge has no ladder to settle debts, so
        // an end the arc cap slid back onto another base is not declared. Coherency is not asked (log-only default).
        let overlap_fail = land.charge_cut && !super::gate::overlap_free(&land.movers.iter()
            .zip(&land.end).map(|(m, p)| { let c = t.to_inch(*p); super::gate::Disc { c: [c[0] as f64, c[1] as f64],
                r: radius_of(state, *m) / IN2M, shape: state.shape_at(m.unit, m.model) } }).collect::<Vec<_>>(), &ext);
        short |= overlap_fail;
        if overlap_fail {
            failed.push_str("overlap");
        } else if short {
            let mut clauses = Vec::new();
            if over_band { clauses.push("arc_over_band"); }
            if over_engage { clauses.push("residual_over_engage"); }
            if over_rem { clauses.push("residual_over_remaining"); }
            if clauses.is_empty() { clauses.push("residual_over_remaining"); }
            failed = clauses.join(",");
        }
        // The plan sends every model to a spot of its own round the target, and one that runs out of inches on the way may end where
        // the next one should stand. The close-in then looks for the free spots.
        if hero_attach && (!short || self.seeks_contact(&land)) && rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            match self.landed_charge(state, t, &land, si, ci) {
                Some(l) => (land, short, failed) = (l, false, String::new()),
                None if short => {}
                None => (short, failed) = (true, "no_way_into_contact".into()),
            }
        }
    }
    Some((land, short, closest, failed))
}

#[allow(clippy::too_many_arguments)]
pub fn plain_move(
    self,
    state: &State,
    t: &Terrain,
    si: usize,
    dest: V3,
    band_in: f64,
    hero_attach: bool,
    fast_planner: bool,
    guard: i64,
) -> Option<Landing> {
    self.plain_move_with_limits(state, t, si, dest, band_in, hero_attach, fast_planner, guard, &[])
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn plain_move_with_limits(
    self, state: &State, t: &Terrain, si: usize, dest: V3, band_in: f64, hero_attach: bool,
    fast_planner: bool, guard: i64, limits: &[f64],
) -> Option<Landing> {
    super::plain_memo::run(self.rules_epoch, state, t, si, dest, band_in, hero_attach, fast_planner, guard, limits, || {
        self.plain_move_fresh(state, t, si, dest, band_in, hero_attach, fast_planner, guard, false, limits)
    })
}

/// One-core-move OD-M1 (a): a player's Auto move — never re-aimed around Dangerous ground (`danger_detour` skipped),
/// bypassing the AI search memo.
#[allow(clippy::too_many_arguments)]
pub fn plain_move_player(
    self,
    state: &State,
    t: &Terrain,
    si: usize,
    dest: V3,
    band_in: f64,
    hero_attach: bool,
    fast_planner: bool,
    guard: i64,
) -> Option<Landing> {
    self.plain_move_fresh(state, t, si, dest, band_in, hero_attach, fast_planner, guard, true, &[])
}

#[allow(clippy::too_many_arguments)]
fn plain_move_fresh(
    self,
    state: &State,
    t: &Terrain,
    si: usize,
    dest: V3,
    band_in: f64,
    hero_attach: bool,
    fast_planner: bool,
    guard: i64,
    player: bool,
    limits: &[f64],
) -> Option<Landing> {
    let board = t.board_in();
    if !t.is_valid() || board[0] <= 0.0 || board[1] <= 0.0 {
        return None;
    }
    let half = [board[0] * 0.5 * IN2M, board[1] * 0.5 * IN2M];
    // AoF: Regiments pp.7-8: a block moves as one block (`mv::block`); every other unit keeps the loose move below.
    if rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE) && crate::regiment::block(state, si).is_some() {
        let (goal, epoch) = (clamp_to_bounds(dest, half), self.rules_epoch);
        let marker_in = way::marker_band(state, si, goal, half, band_in, None, epoch);
        let land = super::block::block_landing(state, t, si, goal, marker_in.unwrap_or(band_in), epoch);
        return land.map(|mut l| { l.notes.marker_band_in = marker_in; l });
    }
    let mut movers = movers_of(state, si);
    if !hero_attach {
        movers.retain(|m| m.unit == si);
    }
    if movers.is_empty() {
        return None;
    }
    let pos: Vec<V3> = movers.iter().map(|m| pos_of(state, *m)).collect();
    // Every caller hands `Move::execute` a bounds-clamped goal.
    let goal = clamp_to_bounds(dest, half);
    // `_move_base_radius_m` :5209 — the LARGEST moving base is the clearance.
    let own_r_m =
        movers.iter().fold(DEFAULT_BASE_RADIUS_M, |acc, m| acc.max(radius_of(state, *m)));
    let radii_m: Vec<f64> = movers.iter().map(|m| radius_of(state, *m)).collect();
    let (flying, traversal) = self.passes(state, si);
    // :4790 — Strider ignores Difficult but NOT Dangerous (p.13/p.14).
    let ignores_difficult = crate::model_allowance::all_have(state, si, &["Flying", "Strider"], self.rules_epoch);
    // :4805-4809 — pass 1 routes AROUND both classes unless the rigid targets
    // land in them, in which case going around is impossible.
    let avoid_diff = !ignores_difficult
        && !targets_in(&pos, goal, band_in, own_r_m, t, half, terrain::is_difficult);
    // #3090 (`EPOCH_93_DANGER_RULES_RIDER`): the exception reads the unit's goal, not one model's rigid corner.
    let goal_in_danger = if rule_on(self.rules_epoch, EPOCH_93_DANGER_RULES_RIDER) {
        goal_in(&pos, goal, band_in, own_r_m, t, half, terrain::is_dangerous)
    } else {
        targets_in(&pos, goal, band_in, own_r_m, t, half, terrain::is_dangerous)
    };
    let avoid_dang = !flying && !goal_in_danger;
    let mut mv = Move {
        limits,
        rules_epoch: self.rules_epoch,
        state,
        t,
        si,
        ci: None,
        movers,
        pos,
        goal,
        way: None,
        own_r_m,
        avoid_dang,
        flying,
        traversal,
        ignores_difficult,
        half,
        fast_planner,
        guard,
        allow_contact: false,
        player,
        open: [false; 2],
    };
    mv.way = mv.way_to_marker(avoid_diff);
    (mv.avoid_dang, mv.open[1]) = mv.way.as_ref().map_or((mv.avoid_dang, false), |w| (w.avoid_dang, w.through_danger));
    let avoid_diff = avoid_diff && !mv.way.as_ref().is_some_and(|w| w.through_difficult);
    let marker_in = way::marker_band(state, si, goal, half, band_in, mv.way.as_ref(), self.rules_epoch);
    let mut land = mv.execute(marker_in.unwrap_or(band_in), avoid_diff, &radii_m);
    land.notes.marker_band_in = marker_in;
    Some(land)
}
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::state::{Bands, Mods, MoveBands, Profile, Profiles, Roster};
    use crate::terrain::{CellParams, Obb, PlainTerrain};
    use std::collections::HashMap;
    use std::rc::Rc;

    /// The smallest two-unit `State` `nearest_charge_vector`/`charge_move` can
    /// read: unit 0 (the charger) at `pos_a`, unit 1 (the target) at `pos_b`,
    /// both 1"-radius bases, no attachment, no terrain gate reads.
    pub(crate) fn two_unit_state(pos_a: Vec<V3>, pos_b: Vec<V3>) -> State {
        let radii = vec![vec![IN2M; pos_a.len()], vec![IN2M; pos_b.len()]];
        units_state(vec![pos_a, pos_b], radii, vec![vec![], vec![]])
    }

    /// The same `State`, with as many units as the caller needs and a real base
    /// radius (METRES) per model — what a recorded call has to be rebuilt from.
    /// `attached[u]` lists the hero units riding with `u`.
    pub(crate) fn units_state(
        pos: Vec<Vec<V3>>,
        radii_m: Vec<Vec<f64>>,
        attached: Vec<Vec<usize>>,
    ) -> State {
        let n = pos.len();
        let profile = Profile {
            cost: 0,
            unit_id: "u".into(),
            name: "u".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![],
            model_count: 1,
            weapons: vec![],
            special_rules: vec![],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: String::new(),
            faction_folder: String::new(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let profiles = Rc::new(Profiles { list: vec![profile], index: HashMap::new() });
        let roster = Rc::new(Roster {
            keys: (0..n).map(|i| format!("u{i}")).collect(),
            index: HashMap::new(),
            profile: vec![0; n],
        });
        let mut attached_to = vec![None; n];
        for (host, hs) in attached.iter().enumerate() {
            for &h in hs {
                attached_to[h] = Some(host);
            }
        }
        State {
            roster,
            profiles,
            round: 0,
            rounds_total: 1,
            scoring: Rc::from(""),
            objectives: vec![],
            markers_meta: vec![],
            destroy_seq: vec![],
            attacker: 0,
            vp: None,
            vp_flavour: None,
            vp_memo: None,
            cast_events: vec![],
            player: (0..n).map(|i| i as i64).collect(),
            owner: Vec::new(),
            alive: vec![1; n],
            activated: vec![false; n],
            shaken: vec![false; n],
            fatigued: vec![false; n],
            in_cover: vec![false; n],
            near_terrain: Vec::new(),
            aircraft: vec![false; n],
            dormant: vec![false; n],
            dormant_models: vec![0; n],
            dormant_wounds: vec![Vec::new(); n],
            casts: vec![0; n],
            lends: vec![0; n],
            morale_bonus: vec![0; n],
            ambush_arrived_round: vec![-1; n],
            earliest_arrival_round: vec![-1; n],
            wound_frac: vec![1.0; n],
            wounds: pos.iter().map(|u| vec![1; u.len()]).collect(),
            positions: pos
                .iter()
                .map(|u| u.iter().map(|p| geom::to_f64(*p)).collect())
                .collect(),
            radii: Rc::new(radii_m),
            base_turns: Rc::new(vec![Vec::new(); n]),
            kits: Vec::new(),
            kit_names: Vec::new(),
            command_epoch: crate::acts::CURRENT_RULES_EPOCH,
            cmd_bearer: Vec::new(),
            cmd_musician: Vec::new(),
            caster_bearer: Vec::new(),
            caster_committed: Vec::new(),
            model_numbers: Vec::new(),
            speed_debuff: Vec::new(),
            bearers: Vec::new(),
            carried_rules: Vec::new(),
            outfits: Rc::default(),
            regiment: Vec::new(),
            mods: vec![Mods::default(); n],
            mods_base: (0..n).map(|_| Rc::new(Mods::default())).collect(),
            attached: Rc::new(attached),
            attached_to: Rc::new(attached_to),
            los: vec![None; n],
            sees_tab: None,
            los_pairs: None,
            bands: vec![Bands::default(); n],
            shroud: vec![None; n],
            charge_no_difficult: vec![false; n],
            charge_probe_r: vec![0.0; n],
            buffs: (0..n).map(|_| Vec::new()).collect(),
            cast_buffs: Vec::new(), beat_buffs: Vec::new(), beat_teleported: Vec::new(), step_offered: Vec::new(), lent_late: Vec::new(), casualty_f32: false,
            vs_mark_round: vec![-1; n],
            hit_and_run_round: vec![-1; n],
            fired_round: vec![-1; n],
            dash_round: vec![-1; n],
            moved_round: vec![-1; n],
            act_moved_round: vec![-1; n],
            delayed_action_round: vec![-1; n],
            coordinate_via_round: vec![-1; n],
            reckless_rolled_round: vec![-1; n],
            reckless_ap_round: vec![-1; n],
            reckless_backfire_round: vec![-1; n],
            versatile_pick_round: vec![-1; n],
            versatile_pick_mode: vec![0; n],
            retreating_strike_round: vec![-1; n],
            mind_control_moved_round: vec![-1; n],
            growth_markers: vec![0; n],
            growth_regenerative_strength: vec![0; n],
            vengeance_markers: vec![0; n],
            growth_round: vec![-1; n],
            growth_strike_round: vec![-1; n],
            second_wind_used: vec![false; n], surprise_attack_used: vec![false; n], teleport_used: vec![false; n],
            reinforcement_used: vec![false; n],
            second_wind_start: Default::default(),
            second_wind_round: -1,
            second_wind_uses: Default::default(),
            walk_ranks: None,
            walk_start: Default::default(),
            sidestep_budget: Default::default(),
            limited_used: Rc::new(vec![Vec::new(); n]),
            piercing_tag_used: vec![false; n],
            piercing_tag_markers: vec![0; n],
            piercing_tag_persistent: vec![false; n],
            piercing_spot_markers: vec![0; n],
            piercing_spot_round: vec![-1; n],
            spot_markers: vec![0; n],
            tag_markers: vec![0; n],
            spot_round: vec![-1; n],
            precision_used: Rc::new(vec![Vec::new(); n]),
            spells_tried: Rc::new(vec![Vec::new(); n]),
            storm_used: Rc::new(vec![Vec::new(); n]),
            feats_used: Rc::new(vec![Vec::new(); n]),
        }
    }

    /// A 6x4 ft board with no cells and the given wall segments (world metres).
    pub(crate) fn board(walls: Vec<[[f64; 2]; 2]>) -> Terrain {
        Terrain::build(&PlainTerrain {
            cells: vec![],
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls,
            cell_params: CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }

    // The last grid column lies outside the placement margin. Replay an Advance
    // and a bent Rush there, starting from the planner's paid route in inches.
    fn edge_landing(t: &Terrain, band: f64, route: &[V2], rules_epoch: u32, other: Option<V2>) -> Landing {
        let start = route[0];
        let pos = t.from_inch(start, 0.0);
        let mut units = vec![vec![pos]];
        if let Some(centre) = other { units.push(vec![t.from_inch(centre, 0.0)]); }
        let count = units.len();
        let state = units_state(units, vec![vec![0.0125]; count], vec![vec![]; count]);
        let goal = *route.last().unwrap();
        let mv = Move {
            limits: &[], rules_epoch, state: &state, t, si: 0, ci: None, movers: movers_of(&state, 0),
            pos: vec![pos], goal: t.from_inch(goal, 0.0), way: None, own_r_m: DEFAULT_BASE_RADIUS_M,
            avoid_dang: false, flying: false, traversal: false, ignores_difficult: false,
            half: t.board_in().map(|side| side * IN2M / 2.0), fast_planner: true,
            guard: crate::mv::FAST_PLANNER_GUARD, allow_contact: false, player: false, open: [false; 2],
        };
        mv.execute_from(band, false, &[0.0125], (band, vec![goal], vec![route.to_vec()], None))
    }

    fn check_board_edge(band: f64, route: &[V2]) {
        let t = board(vec![]);
        let start = route[0];
        let land = |epoch| edge_landing(&t, band, route, epoch, None);
        let old = land(crate::acts::EPOCH_198_GRANT_SCOPE);
        assert!(old.arc_in > band + DOOR_BAND_SLACK_IN, "{band}: {}", old.arc_in);
        let now = land(crate::acts::EPOCH_199_MARK_GRANTS);
        assert_eq!(now.end, old.end);
        let world = |p| crate::mv::gate::to_world_f32(p, t.board_in()).map(f64::from);
        let path: Vec<_> = now.trails[0].iter().copied().map(world).collect();
        assert_eq!(path[0], world(start));
        assert_eq!(path.last(), Some(&[now.end[0][0] as f64, now.end[0][2] as f64]));
        let walked = trail_walk_in_epoch(&path, &[], crate::acts::EPOCH_199_MARK_GRANTS).0;
        assert!(walked <= band, "{band}: walked {walked} via {path:?}");
        assert!(now.arc_in > g2::distance_to(start, *now.trails[0].last().unwrap()), "lost the bend");
        assert!(now.arc_in <= band, "{band}: {}", now.arc_in);
    }

    #[test]
    fn board_edge_return_hop_advance() {
        check_board_edge(6.0, &[[2.0, 24.0], [0.5, 29.809475]]);
    }

    #[test]
    fn board_edge_return_hop_bent_rush() {
        check_board_edge(12.0, &[[2.0, 24.0], [0.5, 26.0], [0.5, 35.5]]);
    }

    #[test]
    fn board_edge_return_hop_keeps_the_clear_approach_to_the_margin() {
        let t = board(vec![]);
        let route = &[[2.5, 24.0], [0.65, 29.7]];
        let other = [3.98, 26.35];
        let land = |epoch| edge_landing(&t, 6.0, route, epoch, Some(other));
        let old = land(crate::acts::EPOCH_198_GRANT_SCOPE);
        let now = land(crate::acts::EPOCH_199_MARK_GRANTS);
        assert!(old.arc_in > 6.0 + DOOR_BAND_SLACK_IN);
        assert_eq!(now.end, old.end);
        assert!(now.arc_in <= 6.0, "{}", now.arc_in);
        let radius = UNIT_SPACING_IN + (DEFAULT_BASE_RADIUS_M + 0.0125) / IN2M;
        assert!(now.trails[0].windows(2).all(|s| !crate::mv::cost::zone_blocks(s[0], s[1], other, radius)));
    }

    fn check_edge_obstacle(t: &Terrain, other: Option<V2>) {
        let route = &[[2.0, 24.0], [0.5, 26.0], [0.5, 35.5]];
        let land = |epoch| edge_landing(t, 12.0, route, epoch, other);
        let old = land(crate::acts::EPOCH_198_GRANT_SCOPE);
        let now = land(crate::acts::EPOCH_199_MARK_GRANTS);
        assert!(old.arc_in > 12.0 + DOOR_BAND_SLACK_IN);
        assert_eq!(now.trails, old.trails);
    }

    #[test]
    fn board_edge_return_hop_cannot_cut_through_a_wall() {
        // The wall crosses the margin at y = 29 in, leaving the original route clear.
        let t = board(vec![[[-35.3 * IN2M, 5.0 * IN2M], [-35.1 * IN2M, 5.0 * IN2M]]]);
        check_edge_obstacle(&t, None);
    }

    #[test]
    fn board_edge_return_hop_keeps_a_base_clear_of_a_parallel_wall() {
        // The wall at x = 1.26 in stays 0.76 in from the outer lane. Moving the
        // bend to the margin leaves only 0.47 in, less than a 25 mm base radius.
        let t = board(vec![[[-34.74 * IN2M, 4.0 * IN2M], [-34.74 * IN2M, 8.0 * IN2M]]]);
        check_edge_obstacle(&t, None);
    }

    #[test]
    fn board_edge_return_hop_preserves_another_units_spacing() {
        // Bases clear each other on both paths. Only the inward shift takes
        // the edge-to-edge gap below one inch halfway along the long leg.
        check_edge_obstacle(&board(vec![]), Some([2.7, 30.0]));
    }

    /// THE conversion the two wall sources disagree about. The act header writes
    /// `get_wall_segments_world()` in WORLD METRES centred on the origin;
    /// `plan_unit_step` wants the planner's 0-origin INCH frame. A segment from
    /// the board's centre to one inch along +x therefore lands at (36, 24) and
    /// (37, 24) on a 72"x48" table — and nowhere else.
    #[test]
    fn wall_segments_cross_the_metre_to_inch_frame_exactly_once() {
        let t = board(vec![[[0.0, 0.0], [IN2M, 0.0]], [[-36.0 * IN2M, -24.0 * IN2M], [0.0, 0.0]]]);
        assert_eq!(t.board_in(), [72.0, 48.0]);
        let w = t.walls_in();
        assert_eq!(w.len(), 2);
        assert!((w[0][0][0] - 36.0).abs() < 1e-4 && (w[0][0][1] - 24.0).abs() < 1e-4, "{w:?}");
        assert!((w[0][1][0] - 37.0).abs() < 1e-4 && (w[0][1][1] - 24.0).abs() < 1e-4, "{w:?}");
        // The board's corner is the frame's origin.
        assert!(w[1][0][0].abs() < 1e-3 && w[1][0][1].abs() < 1e-3, "{w:?}");
        // A board with no `walls` key has none — and that is NOT "no ruins".
        assert!(board(vec![]).walls_in().is_empty());
    }

    /// A 6x4 ft board with ONE painted DANGEROUS cell at the origin. `type_at`
    /// indexes `floor(x / cell_m + half_grid)`, and a 72"x48" table's grid is 30
    /// cells wide, so the cell holding world (0, 0) is (15, 15).
    pub(crate) fn dangerous_board() -> Terrain {
        Terrain::build(&PlainTerrain {
            cells: vec![[15.0, 15.0, terrain::DANGEROUS as f64]],
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: vec![],
            cell_params: CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }

    /// The p.12 trigger's CROSSING half, on the real polyline — `_path_crosses_
    /// terrain` :6963 with the base edge included. GREEN: a leg that walks over
    /// the painted cell is a crossing. RED: the same leg 12" to the side is not,
    /// so the flag is reading the board and not returning true on principle.
    #[test]
    fn a_trail_over_a_dangerous_cell_is_a_crossing_and_one_beside_it_is_not() {
        let t = dangerous_board();
        // The board's inch frame is 0-origin, so the painted centre cell is (36, 24).
        for epoch in [198, crate::acts::EPOCH_199_MARK_GRANTS] {
            let over: Vec<V2> = vec![[30.0, 24.0], [42.0, 24.0]];
            let beside: Vec<V2> = vec![[30.0, 12.0], [42.0, 12.0]];
            assert!(leg_crosses(&over, 0.0, &t, terrain::is_dangerous, epoch));
            assert!(!leg_crosses(&beside, 0.0, &t, terrain::is_dangerous, epoch));
            // Edge-aware (`base_in_terrain`): the painted cell spans 36..39" x 24..27",
            // so a leg half an inch short of its edge is a crossing for a 1" base...
            let short = vec![[30.0, 23.5], [42.0, 23.5]];
            assert!(leg_crosses(&short, IN2M, &t, terrain::is_dangerous, epoch));
            // ...and the same leg for a POINT (radius 0) is not.
            assert!(!leg_crosses(&short, 0.0, &t, terrain::is_dangerous, epoch));
        }
    }

    /// `sim::dangerous_dice` — WHAT the test rolls. THE FIXTURE the brief
    /// asks for: a 3-model unit whose route crossed one dangerous cell draws 3
    /// dice, and a Tough(3) model draws 3 on its own.
    #[test]
    fn the_dangerous_test_rolls_one_die_per_tough_point_of_every_affected_model() {
        use crate::sim::{dangerous_dice, dangerous_wounds};
        use crate::unit::UnitStatic;
        let t = dangerous_board();
        // Three models parked 12" off the painted cell — nobody is STANDING in it,
        // so every die below has to come from the route.
        let away = [0.0f32, 0.0, 12.0 * IN2M as f32];
        let st = two_unit_state(vec![away, away, away], vec![[1.0, 0.0, 0.0]]);
        let movers: Vec<Mover> = (0..3).map(|model| Mover { unit: 0, model }).collect();
        let land = |dang: Vec<bool>| Landing {
            sidestep_spent: false,
            shorten_covered: false,
            movers: movers.clone(),
            end: vec![away; 3],
            budget_in: 6.0,
            arc_in: 0.0,
            climb_in: 0.0, climbs: vec![],
            dangerous: dang,
            trails: Vec::new(),
            call: None,
            charge_cut: false,
            notes: MoveNotes::default(),
            pose: None, hit: None,
        };
        let tough1 = vec![UnitStatic { wounds_max: vec![1, 1, 1], ..Default::default() }];
        let mut shot = crate::dice::ShootResult::default();
        let seams = crate::io::Seams::default();
        let call = |statics: &[UnitStatic], l: &Landing, shot: &mut crate::dice::ShootResult| {
            dangerous_dice(statics, &st, &st, 0, seams, Some(l), crate::sim::Cover::Board(&t), shot, false)
        };
        // Tough(1) x 3, all three routes crossing: three dice.
        assert_eq!(call(&tough1, &land(vec![true, true, true]), &mut shot), 3);
        // One model crossed: one die. The count is per MODEL, not per unit.
        assert_eq!(call(&tough1, &land(vec![true, false, false]), &mut shot), 1);
        // RED: nobody crossed and nobody stands in it — no test at all.
        assert_eq!(call(&tough1, &land(vec![false, false, false]), &mut shot), 0);
        // Tough(3) weighting (p.12 "as many dice as Tough"): one crossing model
        // with 3 wounds rolls 3, which is `maxi(1, wounds_max)` and not `1`.
        let tough3 = vec![UnitStatic { wounds_max: vec![3, 3, 3], ..Default::default() }];
        assert_eq!(call(&tough3, &land(vec![true, false, false]), &mut shot), 3);
        // A profile that carries no per-model list still rolls the floor of one.
        let bare = vec![UnitStatic::default()];
        assert_eq!(call(&bare, &land(vec![true, true, false]), &mut shot), 2);
        // And the wound rule is the ONE, not the target: 6 is what the tray shows.
        assert_eq!(dangerous_wounds(&[1, 6, 3, 1]), 2);
        assert_ne!(dangerous_wounds(&[6, 6, 6]), 3, "counting 6s is the RED reading");
    }

    /// #183 twin parity: the same deterministic grid the table's `solo_charge_band_cap_test.gd` sums over
    /// `charge_snap_pick` gives the same checksum here (`(pick + 2) * running index`, -1 = none).
    #[test]
    fn snap_pick_grid_checksum_matches_the_table() {
        let (mut sum, mut k) = (0i64, 0i64);
        for band in [3.0f64, 6.0, 12.0] {
            for ra in 0..13 { for rb in 0..13 { for aa in 0..14 { for ab in 0..14 {
                k += 1;
                let pick = snap_pick(&[ra as f64 * 0.1, rb as f64 * 0.1],
                    &[aa as f64 * band / 12.0, ab as f64 * band / 12.0], &[band; 2]).map_or(-1, |p| p as i64);
                sum += (pick + 2) * k;
            } } } }
        }
        assert_eq!(sum, PICK_GRID_CHECKSUM, "the table pins the same number");
        // The closing model's OWN budget: model 1 is nearer but spent its band, model 0 affords its 0.8".
        assert_eq!(snap_pick(&[0.8, 0.3], &[1.5, 11.9], &[12.0; 2]), Some(0));
        assert_eq!(snap_pick(&[1.2, 0.3], &[1.5, 11.9], &[12.0; 2]), None);
    }
    const PICK_GRID_CHECKSUM: i64 = 11_715_374_026;

    /// `retrace_to` is the whole arc measure, so it gets its own red-green.
    /// GREEN: a route that walks 3" of arc to displace 1" is republished trimmed
    /// to that 1" plus ONE hop to the endpoint — strictly shorter than the route,
    /// which is why a bent charge can still have budget left for its snap.
    /// RED: measuring the polyline the solver returned instead reads the full 3",
    /// and that is NOT the number `last_move_remaining_in` subtracts.
    #[test]
    fn the_retrace_republishes_a_shorter_trail_than_the_route_it_walked() {
        let route: Vec<V2> = vec![[0.0, 0.0], [0.0, 1.0], [1.0, 1.0], [1.0, 0.0]];
        assert!((g2::polyline_length(&route) - 3.0).abs() < 1e-6, "the RED reading");
        let out = retrace_to(&route, [0.0, 0.0], [1.0, 0.0]);
        let arc = g2::polyline_length(&out);
        assert!(arc < 3.0 - 0.5, "the retraced trail is shorter than the route: {arc}");
        assert!(arc >= 1.0, "and never shorter than the straight line: {arc}");
        assert_eq!(*out.last().unwrap(), [1.0, 0.0], "it ends where the model ends");
        // A straight route is republished unchanged, hop and all.
        let straight: Vec<V2> = vec![[0.0, 0.0], [4.0, 0.0]];
        assert!((g2::polyline_length(&retrace_to(&straight, [0.0, 0.0], [4.0, 0.0])) - 4.0).abs()
            < 1e-6);
        // A model that did not move publishes no glide at all (:6914).
        assert_eq!(retrace_to(&route, [0.0, 0.0], [0.0, 0.0]), vec![[0.0, 0.0]]);
    }

    /// `nearest_charge_vector` :8550 — the smallest BASE-EDGE gap and the unit
    /// direction from that charger model toward that target model. Two 1"-radius
    /// bases 10" apart centre to centre are 8" apart edge to edge, and the
    /// direction points from the charger straight at the target.
    #[test]
    fn the_charge_aim_measures_base_edges_and_points_at_the_nearest_pair() {
        let a: V3 = [0.0, 0.0, 0.0];
        let b: V3 = [10.0 * IN2M as f32, 0.0, 0.0];
        let flat: V3 = [a[0] - b[0], 0.0, a[2] - b[2]];
        let want_gap = (geom::length(flat) as f64 - IN2M - IN2M) / IN2M;
        let state = two_unit_state(vec![a], vec![b]);
        let from = [Mover { unit: 0, model: 0 }];
        let to = [Mover { unit: 1, model: 0 }];
        let (gap, dir) = nearest_charge_vector(&state, &from, &to);
        assert!((gap - want_gap).abs() < 1e-6, "{gap} vs {want_gap}");
        assert!((gap - 8.0).abs() < 1e-4, "{gap}");
        assert!((dir[0] - 1.0).abs() < 1e-6 && dir[1].abs() < 1e-6, "{dir:?}");
    }

    #[test]
    fn aircraft_trails_share_one_edge_scale_and_preserve_height() {
        let start = [[0.0, 0.1, 0.0], [0.2, 0.3, 0.1]];
        let half = [0.62, 0.62];
        let trails = aircraft_trails(&start, [0.8, 0.6], 30.0, half);
        assert_eq!(trails.len(), 2);
        for ([from, end], p) in trails.iter().zip(start) {
            assert_eq!(*from, p);
            assert_eq!(end[1], p[1]);
            assert!((end[0] - p[0] - 0.4).abs() < 1e-6);
            assert!((end[2] - p[2] - 0.3).abs() < 1e-6);
        }
        let full = aircraft_trails(&start, [-1.0, 0.0], 24.0, [1.0, 1.0]);
        assert_eq!(full[0][1], [(-24.0 * IN2M) as f32, 0.1, 0.0]);
        assert!(aircraft_trails(&[], [0.0, 1.0], 30.0, half).is_empty());
    }

    /// `_clamp_delta_to_bounds` :8886 — a move that would carry a model off the
    /// table is scaled back for the WHOLE unit, not clipped per model.
    #[test]
    fn the_bounds_clamp_scales_the_whole_unit_back_onto_the_table() {
        let half = [36.0 * IN2M, 24.0 * IN2M];
        let pos: Vec<V3> = vec![[0.0, 0.0, 0.0], [(30.0 * IN2M) as f32, 0.0, 0.0]];
        let want: V3 = [(10.0 * IN2M) as f32, 0.0, 0.0];
        let got = clamp_delta_to_bounds(&pos, want, half);
        // The second model may only reach 36" less the 0.02 m margin.
        assert!(got[0] < want[0], "the delta shrank: {got:?}");
        assert!((pos[1][0] + got[0]) as f64 <= half[0] - BOUNDS_MARGIN_M + 1e-6, "{got:?}");
        // A move that stays on the table is untouched.
        let small: V3 = [(0.5 * IN2M) as f32, 0.0, 0.0];
        assert_eq!(clamp_delta_to_bounds(&pos, small, half), small);
    }

    /// ONE recorded non-charge activation from the reference corpus, rebuilt
    /// from its inputs: the moving unit (3 models plus one attached hero), the
    /// 84 spacing zones the table saw, the board's cells and its ruin walls.
    /// The recorder wrote TWO `plan_unit_step` calls for it and no more — pass 1
    /// at the full 12" band routing AROUND difficult terrain, then the p.11
    /// re-plan at 6" going THROUGH it. So the act isolates the cap branch: no
    /// stall escalation ran (a third call would have been recorded) and every
    /// capped route fits inside the 6" budget, which makes the distance-truth
    /// trim a no-op here and lets the recorded plan BE the landing.
    ///
    /// RED: delete the cap branch in `Move::execute` and `plain_move` keeps
    /// pass 1, whose endpoints the last assertion measures at 8.56" from the
    /// recorded ones — 171 times the 0.05" this asserts within.
    #[test]
    fn the_p11_cap_replan_lands_the_recorded_plain_move() {
        use serde_json::Value;
        let raw = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/mv_plain_move_call.json"
        ))
        .expect("the recorded call");
        let fx: Value = serde_json::from_str(&raw).expect("valid JSON");
        let f = |v: &Value| v.as_f64().expect("number");
        let v2 = |v: &Value| -> V2 { [f(&v[0]) as f32, f(&v[1]) as f32] };
        let arr = |v: &Value| v.as_array().expect("array").clone();

        let tr = &fx["terrain"];
        let cp = &tr["cell_params"];
        let t = Terrain::build(&PlainTerrain {
            cells: arr(&tr["cells"]).iter().map(|c| [f(&c[0]), f(&c[1]), f(&c[2])]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: arr(&tr["walls"])
                .iter()
                .map(|w| [[f(&w[0][0]), f(&w[0][1])], [f(&w[1][0]), f(&w[1][1])]])
                .collect(),
            cell_params: CellParams {
                table_size_feet: [f(&cp["table_size_feet"][0]), f(&cp["table_size_feet"][1])],
                grid_rotation_degrees: f(&cp["grid_rotation_degrees"]),
                grid_size_inches: f(&cp["grid_size_inches"]),
                inches_to_meters: f(&cp["inches_to_meters"]),
            },
            ..Default::default()
        });

        // `_moving_models` :5375 lists the unit's own models first and the
        // attached hero's last, and the hero here is the one 40 mm base.
        let mradii = arr(&fx["radii_in"]);
        let world: Vec<V3> =
            arr(&fx["model_pos_in"]).iter().map(|p| t.from_inch(v2(p), 0.0)).collect();
        let h = world.len() - 1;
        let others = arr(&fx["others"]);
        let state = units_state(
            vec![
                world[..h].to_vec(),
                vec![world[h]],
                others.iter().map(|o| t.from_inch(v2(&o["c"]), 0.0)).collect(),
            ],
            vec![
                mradii[..h].iter().map(|r| f(r) * IN2M).collect(),
                vec![f(&mradii[h]) * IN2M],
                others.iter().map(|o| f(&o["r_in"]) * IN2M).collect(),
            ],
            vec![vec![1], vec![], vec![]],
        );

        let land = plain_move(
            &state,
            &t,
            0,
            t.from_inch(v2(&fx["goal_in"]), 0.0),
            f(&fx["band_in"]),
            true,
            true,
            crate::mv::FAST_PLANNER_GUARD,
        )
        .expect("the board is real and the unit has models");

        // The band it kept is the CAPPED one: 6", not the granted 12".
        assert!((land.budget_in - f(&fx["budget_in"])).abs() < 1e-9, "{}", land.budget_in);
        // And it is a plain move, so the call carries no charge arc allowance.
        let call = land.call.as_ref().expect("a call was made");
        assert!(!call.allow_contact && call.opts.charge_allowance.is_none());
        assert!(call.opts.charge_goal.is_none() && call.opts.charge_slots.is_empty());

        let want: Vec<V2> = arr(&fx["planned_capped_in"]).iter().map(v2).collect();
        let pass1: Vec<V2> = arr(&fx["planned_pass1_in"]).iter().map(v2).collect();
        assert_eq!(land.end.len(), want.len());
        let worst = want.iter().enumerate().fold(0.0f64, |a, (i, w)| {
            a.max(g2::distance_to(t.to_inch(land.end[i]), *w) as f64)
        });
        assert!(worst < 0.05, "landing {worst}\" off the recorded plan");
        // The tolerance has teeth: the UNCAPPED plan is nowhere near it.
        let gap = want
            .iter()
            .zip(&pass1)
            .fold(0.0f64, |a, (w, p)| a.max(g2::distance_to(*w, *p)));
        assert!(gap > 0.05 * 20.0, "pass 1 only {gap}\" away — the fixture proves nothing");
    }

    /// ONE recorded RUSH from the reference corpus (`Hive Swarms` + its
    /// attached hero, 12" band) whose recorded reach COLLAPSED 12 -> 9 -> 6 ->
    /// 3": the full-band gate left the unit almost where it started, and only
    /// the smallest rung found a legal, coherent end state. `others` is the
    /// 61 spacing discs the move actually reads, reconstructed from the same
    /// call `Move::build_call` itself produces (so this fixture needs no
    /// terrain-frame reasoning beyond `others`' own inch-frame centres).
    ///
    /// RED: with `LADDER_DISABLED` forced on, `plain_move` keeps pass 1's own
    /// post-gate result, which the last assertion measures far outside the
    /// 0.05" bar every model lands within once the ladder runs.
    #[test]
    fn the_gate_collapse_ladder_lands_the_recorded_rush() {
        use serde_json::Value;
        let raw = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/mv_ladder_move_call.json"
        ))
        .expect("the recorded call");
        let fx: Value = serde_json::from_str(&raw).expect("valid JSON");
        let f = |v: &Value| v.as_f64().expect("number");
        let v2 = |v: &Value| -> V2 { [f(&v[0]) as f32, f(&v[1]) as f32] };
        let v3 = |v: &Value| -> V3 { [f(&v[0]) as f32, 0.0, f(&v[2]) as f32] };
        let arr = |v: &Value| v.as_array().expect("array").clone();

        let tr = &fx["terrain"];
        let cp = &tr["cell_params"];
        let t = Terrain::build(&PlainTerrain {
            cells: arr(&tr["cells"]).iter().map(|c| [f(&c[0]), f(&c[1]), f(&c[2])]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: arr(&tr["walls"])
                .iter()
                .map(|w| [[f(&w[0][0]), f(&w[0][1])], [f(&w[1][0]), f(&w[1][1])]])
                .collect(),
            cell_params: CellParams {
                table_size_feet: [f(&cp["table_size_feet"][0]), f(&cp["table_size_feet"][1])],
                grid_rotation_degrees: f(&cp["grid_rotation_degrees"]),
                grid_size_inches: f(&cp["grid_size_inches"]),
                inches_to_meters: f(&cp["inches_to_meters"]),
            },
            ..Default::default()
        });

        let mradii = arr(&fx["radii_in"]);
        let world: Vec<V3> = arr(&fx["model_pos_world"]).iter().map(v3).collect();
        let h = world.len() - 1;
        let others = arr(&fx["others"]);
        let mut state = units_state(
            vec![
                world[..h].to_vec(),
                vec![world[h]],
                others.iter().map(|o| t.from_inch(v2(&o["c"]), 0.0)).collect(),
            ],
            vec![
                mradii[..h].iter().map(|r| f(r) * IN2M).collect(),
                vec![f(&mradii[h]) * IN2M],
                others.iter().map(|o| f(&o["r_in"]) * IN2M).collect(),
            ],
            vec![vec![1], vec![], vec![]],
        );
        // `Hive Swarms`' own profile carries Strider (ignores the p.11 cap,
        // GF/AoF v3.5.1 p.13) — without it this fixture's route crosses
        // difficult terrain the real unit was exempt from.
        Rc::get_mut(&mut state.profiles).unwrap().list[0].special_rules = vec!["Strider".into()];
        let dest = v3(&fx["dest_world"]);
        let band = f(&fx["band_in"]);
        let want: Vec<V3> = arr(&fx["final_world"]).iter().map(v3).collect();

        let land = plain_move(&state, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the board is real and the unit has models");
        assert!((land.budget_in - f(&fx["budget_in"])).abs() < 1e-6, "{}", land.budget_in);
        let worst = want.iter().enumerate().fold(0.0f64, |acc, (i, w)| {
            acc.max((geom::length(geom::sub(land.end[i], *w)) as f64) / IN2M)
        });
        assert!(worst < 0.05, "landing {worst}\" off the recorded final positions");

        LADDER_DISABLED.set(true);
        let off = plain_move(&state, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("same inputs, same decline rule");
        LADDER_DISABLED.set(false);
        let worst_off = want.iter().enumerate().fold(0.0f64, |acc, (i, w)| {
            acc.max((geom::length(geom::sub(off.end[i], *w)) as f64) / IN2M)
        });
        assert!(worst_off > 0.05 * 10.0, "ladder forced off should miss badly, got {worst_off}\"");
    }

    /// ONE recorded RUSH from the reference corpus (`Heavy Annihilator`, a lone
    /// Strider tank, 12" band) whose pass 1 avoided a dangerous field and
    /// stalled at 1.39" of a 12" band; the table's own next call went straight
    /// through and covered 9.76". `others` is every OTHER on-table model's own
    /// base, reconstructed straight from the recorded `State` — the same
    /// selection `external_discs`/`spacing_zones` make.
    ///
    /// RED: with `STALL_DISABLED` forced on, `plain_move` keeps pass 1's own
    /// stalled result, which the last assertion measures far outside the
    /// 0.05" bar the escalated landing matches the recorded position within.
    #[test]
    fn the_stall_escalation_lands_the_recorded_through_plan() {
        let (state, t, dest, band, want) = stall_fixture();
        let land = plain_move(&state, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the board is real and the unit has models");
        let worst = want.iter().enumerate().fold(0.0f64, |acc, (i, w)| {
            acc.max((geom::length(geom::sub(land.end[i], *w)) as f64) / IN2M)
        });
        assert!(worst < 0.05, "landing {worst}\" off the recorded final positions");

        STALL_DISABLED.set(true);
        let off = plain_move(&state, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("same inputs, same decline rule");
        STALL_DISABLED.set(false);
        let worst_off = want.iter().enumerate().fold(0.0f64, |acc, (i, w)| {
            acc.max((geom::length(geom::sub(off.end[i], *w)) as f64) / IN2M)
        });
        assert!(worst_off > 0.05 * 10.0, "escalation forced off should miss badly, got {worst_off}\"");
    }

    /// The recorded stall call of the test above: state, terrain, dest, band and the table's final positions.
    pub(crate) fn stall_fixture() -> (State, Terrain, V3, f64, Vec<V3>) {
        use serde_json::Value;
        let raw = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/mv_stall_move_call.json"
        ))
        .expect("the recorded call");
        let fx: Value = serde_json::from_str(&raw).expect("valid JSON");
        let f = |v: &Value| v.as_f64().expect("number");
        let v2 = |v: &Value| -> V2 { [f(&v[0]) as f32, f(&v[1]) as f32] };
        let v3 = |v: &Value| -> V3 { [f(&v[0]) as f32, 0.0, f(&v[2]) as f32] };
        let arr = |v: &Value| v.as_array().expect("array").clone();

        let tr = &fx["terrain"];
        let cp = &tr["cell_params"];
        let t = Terrain::build(&PlainTerrain {
            cells: arr(&tr["cells"]).iter().map(|c| [f(&c[0]), f(&c[1]), f(&c[2])]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: arr(&tr["walls"])
                .iter()
                .map(|w| [[f(&w[0][0]), f(&w[0][1])], [f(&w[1][0]), f(&w[1][1])]])
                .collect(),
            cell_params: CellParams {
                table_size_feet: [f(&cp["table_size_feet"][0]), f(&cp["table_size_feet"][1])],
                grid_rotation_degrees: f(&cp["grid_rotation_degrees"]),
                grid_size_inches: f(&cp["grid_size_inches"]),
                inches_to_meters: f(&cp["inches_to_meters"]),
            },
            ..Default::default()
        });

        let mradii = arr(&fx["radii_in"]);
        let world: Vec<V3> = arr(&fx["model_pos_world"]).iter().map(v3).collect();
        let others = arr(&fx["others"]);
        let mut state = units_state(
            vec![world.clone(), others.iter().map(|o| t.from_inch(v2(&o["c"]), 0.0)).collect()],
            vec![
                mradii.iter().map(|r| f(r) * IN2M).collect(),
                others.iter().map(|o| f(&o["r_in"]) * IN2M).collect(),
            ],
            vec![vec![], vec![]],
        );
        // Strider (GF/AoF v3.5.1 p.13): ignores the p.11 cap but NOT dangerous
        // terrain — without it this fixture's pass 1 would also hit the cap.
        Rc::get_mut(&mut state.profiles).unwrap().list[0].special_rules = vec!["Strider".into()];
        let dest = v3(&fx["dest_world"]);
        let band = f(&fx["band_in"]);
        let want: Vec<V3> = arr(&fx["final_world"]).iter().map(v3).collect();
        (state, t, dest, band, want)
    }

    /// The decline path: no board, no charge move — the caller keeps its rigid
    /// translation rather than planning on a table that does not exist.
    #[test]
    fn a_charge_declines_without_a_board() {
        assert_eq!(Terrain::absent().board_in(), [0.0, 0.0]);
        let state = two_unit_state(vec![[0.0, 0.0, 0.0]], vec![[5.0 * IN2M as f32, 0.0, 0.0]]);
        let land = charge_move(
            &state,
            &Terrain::absent(),
            0,
            1,
            12.0,
            false,
            true,
            crate::mv::FAST_PLANNER_GUARD,
        );
        assert!(land.is_none(), "no board, no charge move: {land:?}");
    }

    // ---- plain_move memo (mv/plain_memo.rs) ----

    /// RED with process-wide knobs: the two tests that switch one changed the moves of every test beside them.
    #[test]
    fn a_knob_switched_here_is_off_on_every_other_thread() {
        LADDER_DISABLED.set(true);
        STALL_DISABLED.set(true);
        let beside = std::thread::spawn(|| (ladder_disabled(), stall_disabled())).join().expect("the thread only reads");
        assert_eq!((ladder_disabled(), stall_disabled(), beside), (true, true, (false, false)));
        LADDER_DISABLED.set(false);
        STALL_DISABLED.set(false);
    }

    /// The recorded cap fixture of `the_p11_cap_replan_lands_the_recorded_plain_move`: state, terrain, dest, band.
    fn memo_fixture() -> (State, Terrain, V3, f64) {
        use serde_json::Value;
        let raw = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/mv_plain_move_call.json"
        ))
        .expect("the recorded call");
        let fx: Value = serde_json::from_str(&raw).expect("valid JSON");
        let f = |v: &Value| v.as_f64().expect("number");
        let v2 = |v: &Value| -> V2 { [f(&v[0]) as f32, f(&v[1]) as f32] };
        let arr = |v: &Value| v.as_array().expect("array").clone();
        let tr = &fx["terrain"];
        let cp = &tr["cell_params"];
        let t = Terrain::build(&PlainTerrain {
            cells: arr(&tr["cells"]).iter().map(|c| [f(&c[0]), f(&c[1]), f(&c[2])]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: arr(&tr["walls"])
                .iter()
                .map(|w| [[f(&w[0][0]), f(&w[0][1])], [f(&w[1][0]), f(&w[1][1])]])
                .collect(),
            cell_params: CellParams {
                table_size_feet: [f(&cp["table_size_feet"][0]), f(&cp["table_size_feet"][1])],
                grid_rotation_degrees: f(&cp["grid_rotation_degrees"]),
                grid_size_inches: f(&cp["grid_size_inches"]),
                inches_to_meters: f(&cp["inches_to_meters"]),
            },
            ..Default::default()
        });
        let mradii = arr(&fx["radii_in"]);
        let world: Vec<V3> =
            arr(&fx["model_pos_in"]).iter().map(|p| t.from_inch(v2(p), 0.0)).collect();
        let h = world.len() - 1;
        let others = arr(&fx["others"]);
        let state = units_state(
            vec![
                world[..h].to_vec(),
                vec![world[h]],
                others.iter().map(|o| t.from_inch(v2(&o["c"]), 0.0)).collect(),
            ],
            vec![
                mradii[..h].iter().map(|r| f(r) * IN2M).collect(),
                vec![f(&mradii[h]) * IN2M],
                others.iter().map(|o| f(&o["r_in"]) * IN2M).collect(),
            ],
            vec![vec![1], vec![], vec![]],
        );
        let dest = t.from_inch(v2(&fx["goal_in"]), 0.0);
        (state, t, dest, f(&fx["band_in"]))
    }

    /// `plain_memo::run` with a stub that counts how often the real work ran.
    #[allow(clippy::too_many_arguments)]
    fn memo_probe(s: &State, t: &Terrain, si: usize, dest: V3, band: f64, hero: bool, fast: bool, guard: i64,
        epoch: u32, ran: &std::cell::Cell<u32>) {
        let _ = crate::mv::plain_memo::run(epoch, s, t, si, dest, band, hero, fast, guard, &[], || {
            ran.set(ran.get() + 1);
            None
        });
    }

    /// Every INPUT of `plain_move`, changed alone, must miss; the unchanged call must hit.
    /// RED: drop any field from `plain_memo::Args`, or from the comparison of the two states, and the matching line fails.
    #[test]
    fn plain_memo_every_single_input_change_misses() {
        let (base, t, dest, band) = memo_fixture();
        let ran = std::cell::Cell::new(0u32);
        // counted by the memo itself: a debug build works every hit out again to compare, so `ran` cannot tell a hit from a miss there
        let hits = || crate::mv::plain_memo::stats().1;
        crate::mv::plain_memo::begin_game();
        let g = crate::mv::FAST_PLANNER_GUARD;
        memo_probe(&base, &t, 0, dest, band, true, true, g, 0, &ran);
        memo_probe(&base, &t, 0, dest, band, true, true, g, 0, &ran);
        assert_eq!(hits(), 1, "the identical call must be a hit");
        // arguments
        type Call<'a> = Box<dyn Fn(&std::cell::Cell<u32>) + 'a>;
        let mut args: Vec<(&str, Call)> = Vec::new();
        let (b, t2) = (&base, &t);
        args.push(("si", Box::new(move |r| memo_probe(b, t2, 1, dest, band, true, true, g, 0, r))));
        args.push(("dest.x", Box::new(move |r| memo_probe(b, t2, 0, [dest[0] + 0.01, dest[1], dest[2]], band, true, true, g, 0, r))));
        args.push(("dest.y", Box::new(move |r| memo_probe(b, t2, 0, [dest[0], dest[1] + 0.01, dest[2]], band, true, true, g, 0, r))));
        args.push(("dest.z", Box::new(move |r| memo_probe(b, t2, 0, [dest[0], dest[1], dest[2] + 0.01], band, true, true, g, 0, r))));
        args.push(("band_in", Box::new(move |r| memo_probe(b, t2, 0, dest, band + 0.5, true, true, g, 0, r))));
        args.push(("hero_attach", Box::new(move |r| memo_probe(b, t2, 0, dest, band, false, true, g, 0, r))));
        args.push(("fast_planner", Box::new(move |r| memo_probe(b, t2, 0, dest, band, true, false, g, 0, r))));
        args.push(("guard", Box::new(move |r| memo_probe(b, t2, 0, dest, band, true, true, g + 1, 0, r))));
        args.push(("rules_epoch", Box::new(move |r| memo_probe(b, t2, 0, dest, band, true, true, g, 1, r))));
        args.push(("limits", Box::new(move |r| {
            let _ = crate::mv::plain_memo::run(0, b, t2, 0, dest, band, true, true, g, &[6.0], || { r.set(r.get() + 1); None });
        })));
        let t_other = memo_fixture().1;
        args.push(("terrain", Box::new(move |r| memo_probe(b, &t_other, 0, dest, band, true, true, g, 0, r))));
        for (name, call) in &args {
            let before = hits();
            call(&ran);
            assert_eq!(hits(), before, "argument `{name}` changed alone must miss");
            call(&ran);
            assert_eq!(hits(), before + 1, "argument `{name}`: its own repeat must hit");
        }
        // state fields: every one, each changed alone. A field of `State` without a line here does not compile.
        type Edit = Box<dyn Fn(&mut State)>;
        macro_rules! every_field {
            ($s:ident => $($field:ident: $change:expr),* $(,)?) => {{
                let State { $($field: _),* } = &base;
                vec![$((stringify!($field), Box::new(|$s: &mut State| $change) as Edit)),*]
            }};
        }
        fn live() -> crate::mods::LiveMod {
            crate::mods::LiveMod {
                hit_mod: 1, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
                grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from("")
            }
        }
        let mut edits: Vec<(&str, Edit)> = every_field! { s =>
            sidestep_budget: s.sidestep_budget.used += 1,
            roster: Rc::make_mut(&mut s.roster).keys[2].push('x'),
            profiles: {
                let mut list = s.profiles.list.clone();
                list[0].special_rules.push("Flying".into());
                s.profiles = Rc::new(Profiles { list, index: s.profiles.index.clone() });
            },
            round: s.round += 1,
            rounds_total: s.rounds_total += 1,
            scoring: s.scoring = Rc::from("x"),
            objectives: s.objectives.push(crate::state::Objective { pos: [1.0, 0.0, 1.0], owner: 0 }),
            markers_meta: s.markers_meta.push(Default::default()),
            destroy_seq: s.destroy_seq.push(1),
            attacker: s.attacker += 1,
            vp: s.vp = Some(Rc::new(serde_json::json!(1))),
            vp_flavour: s.vp_flavour = Some(Rc::new(serde_json::json!(1))),
            vp_memo: s.vp_memo = Some(Rc::new(serde_json::json!(1))),
            cast_events: s.cast_events.push(Rc::new(serde_json::json!(1))),
            player: s.player.push(1),
            owner: s.owner.push(1),
            alive: s.alive.push(1),
            activated: s.activated.push(true),
            shaken: s.shaken.push(true),
            fatigued: s.fatigued.push(true),
            in_cover: s.in_cover.push(true),
            near_terrain: s.near_terrain.push(crate::state::Near { beside: true, seen: None }),
            aircraft: s.aircraft.push(true),
            dormant: s.dormant.push(true),
            dormant_models: s.dormant_models.push(1),
            dormant_wounds: s.dormant_wounds[0].push(1),
            casts: s.casts.push(1),
            lends: s.lends.push(1),
            morale_bonus: s.morale_bonus.push(1),
            ambush_arrived_round: s.ambush_arrived_round.push(1),
            earliest_arrival_round: s.earliest_arrival_round.push(1),
            wound_frac: s.wound_frac[0] += 0.5,
            positions: s.positions[0][0][0] += 1e-9,
            wounds: s.wounds[0][0] = 7,
            radii: Rc::make_mut(&mut s.radii)[2][0] += 1e-9,
            base_turns: Rc::make_mut(&mut s.base_turns)[2].push(0.5),
            kits: s.kits.push(Rc::new(vec![Default::default()])),
            kit_names: s.kit_names.push(Rc::default()),
            command_epoch: s.command_epoch += 1,
            cmd_bearer: s.cmd_bearer.push(None),
            cmd_musician: s.cmd_musician.push(None),
            caster_bearer: s.caster_bearer.push(None),
            caster_committed: s.caster_committed.push(true),
            model_numbers: s.model_numbers.push(Vec::new()),
            speed_debuff: s.speed_debuff.push(Vec::new()),
            bearers: s.bearers.push(Rc::default()),
            carried_rules: s.carried_rules.push(Rc::default()),
            outfits: Rc::make_mut(&mut s.outfits).push(Default::default()),
            regiment: s.regiment.push(None),
            walk_ranks: s.walk_ranks = Some((0, 1)),
            walk_start: s.walk_start = 1.0.into(),
            mods: s.mods[0].range_in = 1.0,
            mods_base: Rc::make_mut(&mut s.mods_base[0]).range_in = 1.0,
            attached: Rc::make_mut(&mut s.attached)[2].push(0),
            attached_to: Rc::make_mut(&mut s.attached_to)[2] = Some(0),
            los: s.los[0] = Some(Rc::default()),
            sees_tab: s.sees_tab = Some(Rc::default()),
            los_pairs: s.los_pairs = Some(Rc::new(vec![true; 9])),
            bands: s.bands[0].advance += 1.0,
            shroud: s.shroud[0] = Some([0.0; 2]),
            charge_no_difficult: s.charge_no_difficult.push(true),
            charge_probe_r: s.charge_probe_r[0] += 0.5,
            buffs: s.buffs[0].push(live()),
            cast_buffs: s.cast_buffs.push((0, live(), false)),
            beat_buffs: s.beat_buffs.push((0, live(), false)),
            beat_teleported: s.beat_teleported.push(1),
            step_offered: s.step_offered.push((0, live(), false)),
            lent_late: s.lent_late.push((0, live())),
            casualty_f32: s.casualty_f32 = !s.casualty_f32,
            vs_mark_round: s.vs_mark_round.push(1),
            hit_and_run_round: s.hit_and_run_round.push(1),
            fired_round: s.fired_round.push(1),
            dash_round: s.dash_round.push(1),
            moved_round: s.moved_round.push(1),
            act_moved_round: s.act_moved_round.push(1),
            delayed_action_round: s.delayed_action_round.push(1),
            coordinate_via_round: s.coordinate_via_round.push(1),
            reckless_rolled_round: s.reckless_rolled_round.push(1),
            reckless_ap_round: s.reckless_ap_round.push(1),
            reckless_backfire_round: s.reckless_backfire_round.push(1),
            versatile_pick_round: s.versatile_pick_round.push(1),
            versatile_pick_mode: s.versatile_pick_mode.push(1),
            retreating_strike_round: s.retreating_strike_round.push(1),
            mind_control_moved_round: s.mind_control_moved_round.push(1),
            growth_markers: s.growth_markers.push(1),
            growth_regenerative_strength: s.growth_regenerative_strength.push(1),
            growth_round: s.growth_round.push(1),
            growth_strike_round: s.growth_strike_round.push(1),
            vengeance_markers: s.vengeance_markers.push(1),
            second_wind_used: s.second_wind_used.push(true),
            surprise_attack_used: s.surprise_attack_used.push(true),
            reinforcement_used: s.reinforcement_used.push(true),
            second_wind_round: s.second_wind_round += 1,
            second_wind_uses: { Rc::make_mut(&mut s.second_wind_uses).insert(1, 1); },
            second_wind_start: { Rc::make_mut(&mut s.second_wind_start).insert(1, 1); },
            limited_used: Rc::make_mut(&mut s.limited_used).push(vec!["x".into()]),
            piercing_tag_used: s.piercing_tag_used.push(true),
            piercing_tag_markers: s.piercing_tag_markers.push(1),
            piercing_tag_persistent: s.piercing_tag_persistent.push(true),
            piercing_spot_markers: s.piercing_spot_markers.push(1),
            piercing_spot_round: s.piercing_spot_round.push(1),
            storm_used: Rc::make_mut(&mut s.storm_used).push(vec!["x".into()]),
            feats_used: Rc::make_mut(&mut s.feats_used).push(vec!["x".into()]),
            teleport_used: s.teleport_used.push(true),
            spot_markers: s.spot_markers.push(1),
            tag_markers: s.tag_markers.push(1),
            spot_round: s.spot_round.push(1),
            precision_used: Rc::make_mut(&mut s.precision_used).push(vec!["x".into()]),
            spells_tried: Rc::make_mut(&mut s.spells_tried).push(vec!["x".into()]),
        };
        edits.push(("positions (other unit)", Box::new(|s| s.positions[2][0][2] += 1e-9)));
        for (name, edit) in &edits {
            let mut s2 = base.clone();
            edit(&mut s2);
            assert!(s2 != base, "edit `{name}` did not change the state: the test would prove nothing");
            let before = hits();
            memo_probe(&s2, &t, 0, dest, band, true, true, g, 0, &ran);
            assert_eq!(hits(), before, "state field `{name}` changed alone must miss");
            memo_probe(&s2, &t, 0, dest, band, true, true, g, 0, &ran);
            assert_eq!(hits(), before + 1, "state field `{name}`: its own repeat must hit");
        }
        // 0.0 and -0.0 compare `==` but are different inputs: positions are checked by bit pattern (a unit other than the
        // mover, so the bucket hash, which only reads the mover's models, cannot hide a missing check).
        let mut z = base.clone();
        z.positions[2][0][0] = 0.0;
        let mut nz = z.clone();
        nz.positions[2][0][0] = -0.0;
        assert!(z == nz, "the premise: `==` cannot tell the two zeros apart");
        let before = hits();
        memo_probe(&z, &t, 0, dest, band, true, true, g, 0, &ran);
        memo_probe(&nz, &t, 0, dest, band, true, true, g, 0, &ran);
        assert_eq!(hits(), before, "0.0 vs -0.0 in positions must miss");
        for (what, facing_rad, anchor) in [("the base pose", 0.0, [0.0; 3]), ("facing", -0.0, [0.0; 3]), ("anchor", 0.0, [0.0, 0.0, -0.0])] {
            let mut s2 = base.clone();
            s2.regiment = vec![Some(crate::state::RegimentPose { facing_rad, anchor, frontage: 5, start_models: 10 })];
            memo_probe(&s2, &t, 0, dest, band, true, true, g, 0, &ran);
            assert_eq!(hits(), before, "0.0 vs -0.0 in a block's {what} must miss");
        }
        crate::mv::plain_memo::disarm();
    }

    /// Memo answer == fresh answer, on the recorded fixture and a spread of dests/bands; the repeat is a hit.
    #[test]
    fn plain_memo_answers_equal_fresh_on_recorded_fixture() {
        let (state, t, dest, band) = memo_fixture();
        let rules = MoveRules::default();
        let g = crate::mv::FAST_PLANNER_GUARD;
        crate::mv::plain_memo::begin_game();
        let mut n = 0;
        for (k, (dx, dz, b)) in [(0.0f32, 0.0f32, 0.0f64), (0.3, 0.0, 0.0), (0.0, -0.4, -2.0), (1.5, 1.5, -6.0)].iter().enumerate() {
            for hero in [true, false] {
                let d = [dest[0] + dx, dest[1], dest[2] + dz];
                let fresh = rules.plain_move_fresh(&state, &t, 0, d, band + b, hero, true, g, false, &[]);
                let first = rules.plain_move(&state, &t, 0, d, band + b, hero, true, g);
                let (c0, h0) = crate::mv::plain_memo::stats();
                let again = rules.plain_move(&state, &t, 0, d, band + b, hero, true, g);
                let (c1, h1) = crate::mv::plain_memo::stats();
                assert_eq!((c1, h1), (c0 + 1, h0 + 1), "variant {k}/{hero}: the repeat must be a hit");
                assert_eq!(format!("{fresh:?}"), format!("{first:?}"), "variant {k}/{hero}: first call != fresh");
                assert_eq!(format!("{fresh:?}"), format!("{again:?}"), "variant {k}/{hero}: hit != fresh");
                n += 1;
            }
        }
        assert_eq!(n, 8);
        crate::mv::plain_memo::disarm();
    }

    /// The store has an upper bound: full it still answers, and one question more than it holds drops all of them.
    /// Counted by the memo itself, because a debug build works every hit out again.
    #[test]
    fn plain_memo_never_holds_more_than_its_bound() {
        use crate::mv::plain_memo::{disarm, one_decision, stats, MAX_ENTRIES};
        let (state, t, dest, band) = memo_fixture();
        let ran = std::cell::Cell::new(0u32);
        let hits_after = |k: usize| { memo_probe(&state, &t, 0, dest, band + k as f64, true, true, 0, 0, &ran); stats().1 };
        disarm();
        let _kept = one_decision();
        assert_eq!((0..MAX_ENTRIES).map(hits_after).max(), Some(0), "the premise: every question is another one");
        assert_eq!(hits_after(0), 1, "full, the store still knows the first question");
        assert_eq!(hits_after(MAX_ENTRIES), 1, "one question more is a new one");
        assert_eq!(hits_after(MAX_ENTRIES), 2, "and it is kept");
        assert_eq!(hits_after(0), 2, "the first question was dropped with the rest");
    }

    /// A board that changes is another board: every way to change one gives it a new id.
    #[test]
    fn a_changed_board_has_a_new_id() {
        let mut t = Terrain::build(&PlainTerrain { containers: vec![crate::terrain::ContainerObb { c: [0.0; 2], he: [0.1; 2], yaw: 0.0 }], ..Default::default() });
        let mut ids = vec![t.uid()];
        t.block_containers(0.1);
        ids.push(t.uid());
        t.set_walls_world_m(&[[[0.0, 0.0], [0.1, 0.0]]]);
        ids.push(t.uid());
        t.set_bank_props(&[], &[], &[]);
        ids.push(t.uid());
        ids.dedup();
        assert_eq!(ids.len(), 4, "{ids:?}");
    }

    /// One decision works a walk out once and then forgets it; inside a game-scoped memo the guard leaves everything as it was.
    #[test]
    fn plain_memo_keeps_a_walk_for_one_decision() {
        use crate::mv::plain_memo::{begin_game, disarm, one_decision, stats};
        let (state, t, dest, band) = memo_fixture();
        let ran = std::cell::Cell::new(0u32);
        let ask = || { memo_probe(&state, &t, 0, dest, band, true, true, 0, 0, &ran); ran.get() };
        disarm();
        let kept = one_decision();
        assert_eq!((ask(), stats()), (1, (1, 0)));
        drop(kept);
        assert_eq!((ask(), stats()), (2, (1, 0)), "after the decision the walk is worked out anew");
        begin_game();
        ask();
        drop(one_decision());
        ask();
        assert_eq!(stats(), (2, 1), "the game's memo outlives a decision in it");
        disarm();
    }

    /// A disarmed memo (the default, and what every other caller sees) never stores or answers.
    #[test]
    fn plain_memo_disarmed_by_default() {
        let (state, t, dest, band) = memo_fixture();
        let ran = std::cell::Cell::new(0u32);
        crate::mv::plain_memo::disarm();
        memo_probe(&state, &t, 0, dest, band, true, true, 0, 0, &ran);
        memo_probe(&state, &t, 0, dest, band, true, true, 0, 0, &ran);
        assert_eq!(ran.get(), 2);
    }

    /// G4-C7b (rules 3.6, the Regroup rule): the table's regroup hands `gate::finalize_placement` the UNMOVED positions, so
    /// a torn unit is gathered although its centre goes nowhere. One unit, three models in a row at 2.5" steps then
    /// 5": the last stands 3" past its neighbour's edge, past the 1" link.
    fn torn_row() -> (State, Terrain) {
        let (r, s) = (IN2M, IN2M as f32);
        let pos = vec![vec![[0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [7.5 * s, 0.0, 0.0]]];
        (units_state(pos, vec![vec![r, r, r]], vec![vec![]]), board(vec![]))
    }

    /// Largest edge gap between consecutive models of the row, in inches (the chain's weakest link).
    fn widest_link_in(end: &[V3]) -> f64 {
        end.windows(2).map(|w| geom::length(geom::sub(w[1], w[0])) as f64 / IN2M - 2.0).fold(f64::MIN, f64::max)
    }

    /// `EPOCH_78_FLIER_CUT` (`gate::rest_legal_cut`, #2827): a lone flier whose 12" end lies inside a
    /// container (x 3..6") stops at the last rest-legal spot of its OWN route before the box. Below 78 the old reading.
    #[test]
    fn a_flier_never_ends_inside_a_container() {
        let t = container_board();
        let mut state = units_state(vec![vec![[(-7.5 * IN2M) as f32, 0.0, 0.0]]], vec![vec![0.5 * IN2M]], vec![vec![]]);
        Rc::get_mut(&mut state.profiles).expect("the test owns its profiles").list[0].special_rules = vec!["Flying".into()];
        let run = |epoch: u32| -> (bool, f64) {
            let land = MoveRules { rules_epoch: epoch }
                .plain_move(&state, &t, 0, [(5.5 * IN2M) as f32, 0.0, 0.0], 12.0, true, true, crate::mv::FAST_PLANNER_GUARD)
                .expect("a real board");
            let c = t.to_inch(land.end[0]);
            (super::super::gate::rest_forbidden([c[0] as f64, c[1] as f64], 0.5, &t), land.end[0][0] as f64 / IN2M)
        };
        let (old_forbidden, old_x) = run(crate::acts::EPOCH_77_CHARGE_CAP);
        let (forbidden, x) = run(crate::acts::EPOCH_78_FLIER_CUT);
        assert!(!forbidden, "the flier ended inside the container at x={x:.2}\"");
        assert!((2.0..=2.6).contains(&x), "the flier stops at the last legal spot before the box, x={x:.2}\"");
        assert!(old_forbidden || (old_x - x).abs() > 0.1, "77 keeps the old reading");
    }

    /// Heightfield plan step 10 (`EPOCH_94_PARITY_BATCH`): a unit that advances onto a 6 in tier ends standing at 6 in, and
    /// the same move one epoch below ends at 0, as before. Red before: `Landing.end` took its y from `surface_y_m`,
    /// which knew containers only, so the model stayed at 0 inside the block. The unit flies: from step 11 a walker
    /// stops at the sheer face of a tier with no ladder, a flier ignores walls and climbs alike.
    #[test]
    fn a_model_moved_onto_a_6in_tier_stands_at_6in() {
        let level_in = (0..16).map(|i| if i % 4 >= 2 { 6.0 } else { 0.0 }).collect();
        let t = terrain::tier_board_for_test(4, 4, level_in, Vec::new());
        let mut state = units_state(vec![vec![[(-4.0 * IN2M) as f32, 0.0, 0.0]]], vec![vec![0.5 * IN2M]], vec![vec![]]);
        Rc::get_mut(&mut state.profiles).expect("the test owns its profiles").list[0].special_rules = vec!["Flying".into()];
        let run = |epoch: u32| {
            MoveRules { rules_epoch: epoch }
                .plain_move(&state, &t, 0, [(2.0 * IN2M) as f32, 0.0, 0.0], 6.0, true, true, crate::mv::FAST_PLANNER_GUARD)
                .expect("the port moves the unit")
                .end[0]
        };
        let (up, flat) = (run(crate::acts::EPOCH_94_PARITY_BATCH), run(crate::acts::EPOCH_94_PARITY_BATCH - 1));
        assert!(up[0] as f64 / IN2M > 0.0, "the unit stands on the tier side, x={:.2}\"", up[0] as f64 / IN2M);
        assert_eq!(up[1], (6.0 * IN2M) as f32, "6 in up at the gate");
        assert_eq!(flat[1], 0.0, "one epoch below the gate the board plays flat");
    }

    /// A 4 x 4 board of 3 in cells (x and z from -6 to 6 in): the two columns at x >= 0 stand 3 in high, one ladder joins
    /// the ground to the tier in the row z -3..0 (cells 5 and 6); the rest of the border at x = 0 is a cliff.
    fn laddered() -> Terrain {
        terrain::tier_board_for_test(4, 4, (0..16).map(|i| if i % 4 >= 2 { 3.0 } else { 0.0 }).collect(), vec![[5, 6]])
    }

    /// One 0.5 in model at (`from`) advancing to (`to`) (inches, board-centred) on `t`, `band_in` of move.
    fn advance_on(t: &Terrain, epoch: u32, from: [f64; 2], to: [f64; 2], band_in: f64) -> Landing {
        let state = units_state(vec![vec![[(from[0] * IN2M) as f32, 0.0, (from[1] * IN2M) as f32]]], vec![vec![0.5 * IN2M]], vec![vec![]]);
        MoveRules { rules_epoch: epoch }
            .plain_move(&state, t, 0, [(to[0] * IN2M) as f32, 0.0, (to[1] * IN2M) as f32], band_in, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the port moves the unit")
    }

    #[test]
    fn charge_climb_leaves_no_half_inch_for_contact() {
        let t = terrain::tier_board_for_test(6, 4, (0..24).map(|i| if i % 6 >= 3 { 2.0 } else { 0.0 }).collect(), vec![[8, 9]]);
        let up = |epoch| advance_on(&t, epoch, [-2.0, -1.5], [6.0, -1.5], 8.0);
        let landed = up(257);
        assert!((landed.arc_in - 8.0).abs() < 0.05 && (landed.climb_in - 2.0).abs() < 1e-6);
        assert_eq!(snap_pick(&[0.5], &up(256).arcs(), &[8.0]), Some(0));
        assert_eq!(snap_pick(&[0.5], &landed.arcs(), &[8.0]), None);
    }

    #[test]
    fn charge_climb_only_costs_the_mover_who_climbed() {
        let t = laddered();
        let state = units_state(vec![vec![[0.0; 3]; 2]], vec![vec![0.5 * IN2M; 2]], vec![vec![]]);
        let leg = |x: f64| vec![vec![[x * IN2M, -1.5 * IN2M], [(x + 4.0) * IN2M, -1.5 * IN2M]]];
        let land = walked_landing(&state, 0, &t, &[leg(-2.0), leg(-5.0)], 7.0, true, 257);
        assert_eq!(land.climb_in, 3.0);
        assert_eq!(snap_pick(&[0.25, 0.5], &land.arcs(), &[7.0; 2]), Some(1));
    }

    /// Heightfield plan step 11. Red before: the planner saw no tier edge, so the ladder cost nothing and the end stood
    /// at the ground height of the start.
    #[test]
    fn a_ladder_costs_3_in() {
        let t = laddered();
        // The planner is handed the delta to the goal (here 6.5 in), and a climb is paid out of it (GF p.11): 3.5 in of
        // ground and the 3 in ladder, so the unit is across and stands at 3.5 - 2 = 1.5 in on the tier.
        let up = advance_on(&t, EPOCH_94_PARITY_BATCH, [-2.0, -1.5], [4.5, -1.5], 8.0);
        assert!((up.climb_in - 3.0).abs() < 1e-6, "the ladder is a 3 in climb, got {}", up.climb_in);
        assert!((up.arc_in - 6.5).abs() < 0.05, "3.5 in of ground and 3 in of ladder, got {}", up.arc_in);
        let x = up.end[0][0] as f64 / IN2M;
        assert!((x - 1.5).abs() < 0.1, "the unit climbed and walked on: x={x:.2}\"");
        assert_eq!(up.end[0][1], (3.0 * IN2M) as f32, "and stands on the 3 in tier");
        // a goal 4 in away cannot pay the 3 in ladder: the unit halts short of it, nobody ends mid-climb
        let short = advance_on(&t, EPOCH_94_PARITY_BATCH, [-2.0, -1.5], [2.0, -1.5], 8.0);
        assert!(short.end[0][0] as f64 / IN2M < 0.0 && short.climb_in == 0.0, "x={:.2}\"", short.end[0][0] as f64 / IN2M);
        // one epoch below the gate the same board is flat: no climb at all
        let flat = advance_on(&t, EPOCH_94_PARITY_BATCH - 1, [-2.0, -1.5], [4.5, -1.5], 8.0);
        assert_eq!((flat.climb_in, flat.end[0][1]), (0.0, 0.0));
    }

    #[test]
    fn a_cliff_is_not_crossed() {
        let t = laddered();
        // the row z 0..3 has no ladder: the border at x = 0 is a sheer wall, and the ladder is 3 in around the corner
        let blocked = advance_on(&t, EPOCH_94_PARITY_BATCH, [-2.0, 1.5], [2.0, 1.5], 6.0);
        assert!(blocked.end[0][0] as f64 / IN2M < 0.0, "stopped at the cliff: x={:.2}\"", blocked.end[0][0] as f64 / IN2M);
        assert_eq!(blocked.end[0][1], 0.0, "still on the ground");
        let flat = advance_on(&t, EPOCH_94_PARITY_BATCH - 1, [-2.0, 1.5], [2.0, 1.5], 6.0);
        assert!(flat.end[0][0] as f64 / IN2M > 0.0, "one epoch below the gate the board is flat and the unit walks on");
    }

    /// The planner's view: a cliff is a wall (the 4 sheer runs, merged), a ladder one ledge of its rise; below the
    /// gate, and for a flier, nothing is added.
    #[test]
    fn the_tier_edges_join_the_planner_view_at_the_gate_only() {
        let t = laddered();
        let (walls, ledges) = walls_and_ledges_of(&t, false, EPOCH_94_PARITY_BATCH);
        assert_eq!((walls.len(), ledges.len()), (2, 1), "cliff z -6..-3, cliff z 0..6, ladder z -3..0");
        assert_eq!(ledges[0].dy_in, 3.0);
        assert_eq!(walls_and_ledges_of(&t, false, EPOCH_94_PARITY_BATCH - 1), (Vec::new(), Vec::new()));
        assert_eq!(walls_and_ledges_of(&t, true, EPOCH_94_PARITY_BATCH), (Vec::new(), Vec::new()), "a flier ignores walls and climbs alike");
    }

    fn stay_put(rules_epoch: u32, state: &State, t: &Terrain) -> Landing {
        let here = geom::centre(&state.positions[0]);
        MoveRules { rules_epoch }
            .plain_move(state, t, 0, here, 6.0, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the board is real and the unit has models")
    }

    #[test]
    fn only_a_displaced_landing_pays_the_move_dangerous_count() {
        let st = two_unit_state(vec![[0.0; 3]], vec![[0.6, 0.0, 0.0]]);
        let mut land = stay_put(EPOCH_73_V36, &st, &dangerous_board());
        land.notes.dangerous_models = 1;
        let edge = 0.0005_f32;
        // A Vector3 component is f32. Its nearest half millimetre widens just above the f64 cutoff.
        for (x, expected) in [(0.0, None), (edge.next_down(), None), (edge, Some(1)), (edge.next_up(), Some(1))] {
            land.end[0] = [x, 0.0, 0.0];
            assert_eq!(land.landed_dangerous(&st), expected, "{x:?}");
        }
        land.end[0] = [0.0, 0.001, 0.0];
        land.notes.dangerous_models = 0;
        assert_eq!(land.landed_dangerous(&st), Some(0));
    }

    #[test]
    fn red_a_torn_unit_that_stays_put_is_gathered_from_rules_3_6() {
        let (state, t) = torn_row();
        let land = stay_put(EPOCH_73_V36, &state, &t);
        let link = widest_link_in(&land.end);
        assert!(link <= 1.0 + 1e-3, "the gather must close the 3\" gap to the 1\" link, widest link {link}\"");
        // Only the straggler walks: the two coherent models stay where they stand.
        for i in 0..2 {
            let off = geom::length(geom::sub(land.end[i], pos_of(&state, Mover { unit: 0, model: i }))) as f64 / IN2M;
            assert!(off < 0.05, "model {i} moved {off}\"");
        }
    }

    /// A gap of 1.5" is a half-inch pull: short enough that the boxed escape's own guard (a move under 1") would fire.
    /// The table's regroup never enters the old equivalent of `Move::execute`, so it spends no sidestep attempt.
    #[test]
    fn red_the_gather_spends_no_sidestep_attempt() {
        let (r, s) = (IN2M, IN2M as f32);
        let pos = vec![vec![[0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [6.0 * s, 0.0, 0.0]]];
        let (state, t) = (units_state(pos, vec![vec![r, r, r]], vec![vec![]]), board(vec![]));
        let land = stay_put(EPOCH_73_V36, &state, &t);
        assert!(widest_link_in(&land.end) <= 1.0 + 1e-3, "the half-inch gap is closed");
        assert!(!land.sidestep_spent, "a regroup spends no sidestep attempt");
    }

    #[test]
    fn below_rules_3_6_a_torn_unit_that_stays_put_stays_torn() {
        let (state, t) = torn_row();
        let land = stay_put(EPOCH_73_V36 - 1, &state, &t);
        assert!(widest_link_in(&land.end) > 2.9, "epoch 72 is byte-identical: the early return before the gate stands");
    }

    /// `stay_put` with an action band of `band_in` (an Advance 6", a Rush 12").
    fn stay_put_band(rules_epoch: u32, state: &State, t: &Terrain, band_in: f64) -> Landing {
        let here = geom::centre(&state.positions[0]);
        MoveRules { rules_epoch }
            .plain_move(state, t, 0, here, band_in, true, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the board is real and the unit has models")
    }

    /// Three 1" bases at 0, 2.5 and 12.5": the straggler stands 8" past its neighbour's edge, more than an Advance.
    fn far_torn_row(enemy: Option<[f32; 2]>) -> State {
        let (r, s) = (IN2M, IN2M as f32);
        let mut pos = vec![vec![[0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [12.5 * s, 0.0, 0.0]]];
        let mut radii = vec![vec![r, r, r]];
        if let Some(e) = enemy {
            pos[0][2] = [7.5 * s, 0.0, 0.0];
            pos.push(vec![[e[0] * s, 0.0, e[1] * s]]);
            radii.push(vec![r]);
        }
        let attached = vec![vec![]; pos.len()];
        units_state(pos, radii, attached)
    }

    /// EPOCH 133 (GF / AoF 3.6 p.7, back into coherency "or as close as possible"; "no part of their bases move further
    /// than the total movement distance"): an Advance gathers the 8" straggler as far as its 6" band allows, the unit
    /// stays torn by about 2" and the models in the chain stay put. Red at 132: the gate shortened the whole unit back to
    /// the torn start, so nobody moved.
    #[test]
    fn red_an_advance_regroup_pulls_the_straggler_as_far_as_its_band() {
        let (state, t) = (far_torn_row(None), board(vec![]));
        let start = pos_of(&state, Mover { unit: 0, model: 2 });
        let land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 6.0);
        let pulled = geom::length(geom::sub(land.end[2], start)) as f64 / IN2M;
        assert!((5.5..=6.06).contains(&pulled), "the straggler walks its band toward the unit, moved {pulled:.2}\"");
        let link = widest_link_in(&land.end);
        assert!((1.9..=2.6).contains(&link), "as close as possible: the gap shrinks from 8\" to about 2\", got {link:.2}\"");
        for i in 0..2 {
            let off = geom::length(geom::sub(land.end[i], pos_of(&state, Mover { unit: 0, model: i }))) as f64 / IN2M;
            assert!(off < 0.05, "model {i} moved {off}\"");
        }
        let old = stay_put_band(crate::acts::EPOCH_132_INFILTRATE_AURA_RING, &state, &t, 6.0);
        assert!(widest_link_in(&old.end) > 7.9, "132 replays the old gate: the whole unit holds at its torn start");
    }

    /// The same unit asked for a Rush band (the AI's pick when the Advance stays torn) closes the gap: the band is the
    /// caller's, so the 12" pull reaches the link (already so at 132; the AI's escalation leans on it).
    #[test]
    fn a_rush_regroup_closes_the_8in_gap() {
        let (state, t) = (far_torn_row(None), board(vec![]));
        let land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 12.0);
        assert!(widest_link_in(&land.end) <= 1.0 + 1e-3, "a 12\" band reaches the 1\" link, widest {}\"", widest_link_in(&land.end));
    }

    /// EPOCH 133 (p.7, "or as close as possible", and no base may overlap another): two stragglers 8" out pull toward
    /// the same neighbour and both reach their 3" band cap 1.5" apart, so their 2" bases overlap and the capped overlap
    /// push leaves it. One backs off along its own pull until clear; neither returns to its start. Red without the
    /// settle: the landing kept the overlap, a step the move door refuses, so the unit held torn.
    #[test]
    fn red_two_capped_regroup_stragglers_settle_without_overlap() {
        let (r, s) = (IN2M, IN2M as f32);
        let pos = vec![vec![[0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [5.0 * s, 0.0, 0.0], [15.0 * s, 0.0, 1.1 * s],
            [15.0 * s, 0.0, -1.1 * s]]];
        let state = units_state(pos, vec![vec![r; 5]], vec![vec![]]);
        let t = board(vec![]);
        let land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 3.0);
        for i in 0..5 {
            for j in i + 1..5 {
                let d = geom::length(geom::sub(land.end[i], land.end[j])) as f64 / IN2M;
                assert!(d >= 2.0 - 1e-3, "models {i} and {j} overlap: centres {d:.3}\" apart (2\" bases)");
            }
        }
        for i in 3..5 {
            let moved = geom::length(geom::sub(land.end[i], pos_of(&state, Mover { unit: 0, model: i }))) as f64 / IN2M;
            assert!(moved > 1.0, "straggler {i} keeps its best effort, moved {moved:.2}\"");
        }
    }

    /// EPOCH 133 (p.7, "never within 1" of models from other units"): the gather spot of a 3" straggler lies 0.7" from an
    /// enemy base, so the pull stops short of the enemy's 1" (about 1.35" left to the link) instead of landing inside it.
    /// Red at 132: the straggler ended 0.7" from the enemy, a landing the move door refuses, so the unit held at its start.
    #[test]
    fn red_a_regroup_pull_stops_short_of_an_enemys_inch() {
        let (state, t) = (far_torn_row(Some([4.5, 2.7])), board(vec![]));
        let enemy = pos_of(&state, Mover { unit: 1, model: 0 });
        let gap = |p: V3| geom::length(geom::sub(p, enemy)) as f64 / IN2M - 2.0;
        let land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 6.0);
        assert!(gap(land.end[2]) >= 1.0, "the straggler keeps 1\" from the enemy, got {:.2}\"", gap(land.end[2]));
        let x = land.end[2][0] as f64 / IN2M;
        assert!((5.8..=6.2).contains(&x), "it walks as far as the enemy's inch allows: x={x:.2}\"");
        let old = stay_put_band(crate::acts::EPOCH_132_INFILTRATE_AURA_RING, &state, &t, 6.0);
        assert!(gap(old.end[2]) < 1.0, "132 replays the old pull into the enemy's inch, got {:.2}\"", gap(old.end[2]));
    }

    /// A 6x4 ft board with ONE painted terrain cell `(cx, cy)` of `kind` (cell `[15, 15]` covers x 0..3", z 0..3").
    fn cell_board(cx: f64, cy: f64, kind: i32) -> Terrain {
        Terrain::build(&PlainTerrain {
            cells: vec![[cx, cy, kind as f64]],
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: vec![],
            cell_params: CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }

    /// EPOCH 133 (GF / AoF 3.6 p.12, "If any model moves in or through difficult terrain, then the unit may not move
    /// more than 6\""): two stragglers start 8" out on clear ground (x = -10" and x = 12.5"), while a Forest cell at
    /// [17, 15] (x 6..9") sits in the east straggler's pull path. On a 12" Rush band, the pull segment through Forest
    /// caps the WHOLE unit's regroup band at 6", so both stragglers stop at ~6" instead of pulling 7" to the 1" link.
    /// Strider ignores Difficult and keeps its 12" band; epoch 132 replays the old pull unchanged.
    #[test]
    fn red_a_regroup_pull_through_difficult_caps_the_whole_band_at_6in() {
        let (r, s) = (IN2M, IN2M as f32);
        let pos = vec![vec![[-10.0 * s, 0.0, 0.0], [0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [12.5 * s, 0.0, 0.0]]];
        let state = units_state(pos, vec![vec![r; 4]], vec![vec![]]);
        let t = cell_board(17.0, 15.0, terrain::FOREST);
        let pulled = |land: &Landing, i: usize| {
            geom::length(geom::sub(land.end[i], pos_of(&state, Mover { unit: 0, model: i }))) as f64 / IN2M
        };
        let land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 12.0);
        assert_eq!(land.budget_in, DIFFICULT_MOVE_CAP_IN, "entering Difficult must cap the regroup budget at 6\"");
        for i in [0usize, 3] {
            let d = pulled(&land, i);
            assert!((5.5..=6.06).contains(&d), "straggler {i} must be capped at 6\" (whole unit), moved {d:.2}\"");
        }
        assert!(widest_link_in(&land.end) > 1.5, "capped at 6\", the 8\" stragglers cannot close the 7\" pull");
        // Strider ignores Difficult terrain (p.13): keeps the 12" band and closes both 7" pulls.
        let mut strider = state.clone();
        let mut sp = strider.profiles.list[0].clone();
        sp.special_rules = vec!["Strider".into()];
        strider.profiles = Rc::new(Profiles { list: vec![sp], index: HashMap::new() });
        let s_land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &strider, &t, 12.0);
        assert_eq!(s_land.budget_in, 12.0, "Strider keeps its 12\" regroup band through Forest");
        assert!(widest_link_in(&s_land.end) <= 1.0 + 1e-3, "Strider closes the 8\" gap through Forest");
        // Epoch 132 replays the old gate: the pull segment was not read for Difficult.
        let old = stay_put_band(crate::acts::EPOCH_132_INFILTRATE_AURA_RING, &state, &t, 12.0);
        assert_eq!(old.budget_in, 12.0, "132 keeps the old uncapped pull");
        assert!(widest_link_in(&old.end) <= 1.0 + 1e-3, "132 replays the old 7\" pull through Forest");
    }

    /// EPOCH 133 (GF / AoF 3.6 p.12, Dangerous terrain): a straggler pulled from clear ground through a Dangerous cell
    /// at [17, 15] (x 6..9") triggers the Dangerous test on both `Landing::dangerous` (sim) and `Landing::notes` (move
    /// door), with one die per remaining wound of the whole unit at rules 3.6; Flying ignores terrain while moving and
    /// epoch 132 replays the old zero-length start trail check.
    #[test]
    fn red_a_regroup_pull_through_dangerous_sets_the_dangerous_test() {
        let (state, t) = (far_torn_row(None), cell_board(17.0, 15.0, terrain::DANGEROUS));
        let rush = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 12.0);
        assert_eq!(rush.budget_in, 12.0, "Dangerous alone does not cap the regroup band");
        assert_eq!(rush.dangerous, vec![false, false, true], "the straggler's pull crosses Dangerous");
        assert_eq!((rush.notes.dangerous_models, rush.notes.stood, rush.notes.dangerous_dice, rush.notes.unstable),
            (1, 0, 3, false), "move-door notes count the straggler and roll 1 die per wound left: {:?}", rush.notes);
        let adv = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &state, &t, 6.0);
        assert_eq!(adv.dangerous, vec![false, false, true], "a 6\" Advance pull into Dangerous also tests");
        assert_eq!((adv.notes.dangerous_models, adv.notes.dangerous_dice), (1, 3), "Advance notes: {:?}", adv.notes);
        // Flying ignores terrain effects while moving (p.13): no Dangerous test on a pull through Dangerous.
        let mut flyer = state.clone();
        let mut fp = flyer.profiles.list[0].clone();
        fp.special_rules = vec!["Flying".into()];
        flyer.profiles = Rc::new(Profiles { list: vec![fp], index: HashMap::new() });
        let f_land = stay_put_band(EPOCH_133_REGROUP_BEST_EFFORT, &flyer, &t, 12.0);
        assert_eq!(f_land.dangerous, vec![false, false, false], "Flying takes no Dangerous test");
        assert_eq!(f_land.notes.dangerous_models, 0, "Flying notes report 0 dangerous models");
        // Epoch 132 replays the old zero-length start trail check: no Dangerous test from the pull segment.
        let old = stay_put_band(crate::acts::EPOCH_132_INFILTRATE_AURA_RING, &state, &t, 12.0);
        assert_eq!(old.dangerous, vec![false, false, false], "132 replays the old zero-length trail check");
        assert_eq!(old.notes.dangerous_models, 0, "132 keeps notes.dangerous_models at 0");
    }

    #[test]
    fn a_coherent_unit_that_stays_put_is_not_rearranged_for_free() {
        let (r, s) = (IN2M, IN2M as f32);
        let pos = vec![vec![[0.0, 0.0, 0.0], [2.5 * s, 0.0, 0.0], [5.0 * s, 0.0, 0.0]]];
        let (state, t) = (units_state(pos, vec![vec![r, r, r]], vec![vec![]]), board(vec![]));
        let land = stay_put(EPOCH_73_V36, &state, &t);
        for i in 0..3 {
            let off = geom::length(geom::sub(land.end[i], pos_of(&state, Mover { unit: 0, model: i }))) as f64 / IN2M;
            assert!(off < 1e-6, "model {i} moved {off}\" although the unit was coherent");
        }
    }

    /// A 6x4 ft board with one long container, x 3..6", z -18..18": its four OBB edges are walls on painted container
    /// ground, so from `EPOCH_73_V36` the two long edges are 2.5" climbs (heights B2, GF p.11).
    pub(crate) fn container_board() -> Terrain {
        let e = |ax: f64, az: f64, bx: f64, bz: f64| [[ax * IN2M, az * IN2M], [bx * IN2M, bz * IN2M]];
        Terrain::build(&PlainTerrain {
            cells: (9..=20).map(|j| [16.0, j as f64, terrain::CONTAINER as f64]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: vec![e(3.0, -18.0, 6.0, -18.0), e(6.0, -18.0, 6.0, 18.0), e(6.0, 18.0, 3.0, 18.0), e(3.0, 18.0, 3.0, -18.0)],
            cell_params: CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }

    /// The most any published route of a multi-model `band_in` move toward `dest` spends, ground + climb, and the
    /// largest climb, at `rules_epoch`. Models are 0.5"-radius bases, 1.2" apart in rows of three from `at`.
    fn multi_model_rush(rules_epoch: u32, n: usize, at: [f64; 2], dest: [f64; 2], band_in: f64) -> (f64, f64, f64) {
        let t = container_board();
        let pos: Vec<V3> = (0..n)
            .map(|k| [((at[0] + (k % 3) as f64 * 1.2) * IN2M) as f32, 0.0, ((at[1] + (k / 3) as f64 * 1.2) * IN2M) as f32])
            .collect();
        let state = units_state(vec![pos], vec![vec![0.5 * IN2M; n]], vec![vec![]]);
        let dest = [(dest[0] * IN2M) as f32, 0.0, (dest[1] * IN2M) as f32];
        let land = (MoveRules { rules_epoch })
            .plain_move(&state, &t, 0, dest, band_in, false, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("the port moves the unit");
        (land.budget_in, land.arc_in, land.climb_in)
    }

    /// The routes of six Rushes over the container (each sent a model over a ledge it had no movement left for) that
    /// spend more than their band as ground + climb at `rules_epoch`, and whether any route climbed at all.
    fn routes_over_their_band(rules_epoch: u32) -> (bool, Vec<String>) {
        let cases = [
            (3, [-1.0, 0.0], [13.0, 1.0], 8.0),
            (4, [-1.0, -4.0], [13.0, -4.0], 8.0),
            (5, [-0.5, 3.0], [13.5, 4.0], 8.0),
            (3, [-1.2, -2.1], [12.8, -1.0], 12.0),
            (4, [-2.0, 2.0], [12.0, 3.0], 12.0),
            (5, [-1.0, -6.0], [13.0, -6.0], 12.0),
        ];
        let (mut climbed, mut over) = (false, Vec::new());
        for (n, at, dest, band) in cases {
            let (budget, arc, climb) = multi_model_rush(rules_epoch, n, at, dest, band);
            climbed |= climb > 0.0;
            if arc > budget + 0.03 {
                over.push(format!("{n} models from {at:?}: a route spent {arc:.2}\" (ground + climb) of a {budget:.1}\" band"));
            }
        }
        (climbed, over)
    }

    /// `EPOCH_74_CLIMB_COST`: a climb is movement spent (GF p.11), so a multi-model Rush over the container may not
    /// spend more than its band as ground + climb on any model's route. The walk priced the climb, but the coherency
    /// pull, the untangle re-route, the solver leg, the distance-truth trim and the gate slack measured flat length.
    #[test]
    fn at_epoch_74_a_multi_model_move_over_a_container_never_spends_more_than_its_band() {
        let (climbed, over) = routes_over_their_band(EPOCH_74_CLIMB_COST);
        assert!(climbed, "no case climbed: the test proves nothing");
        assert!(over.is_empty(), "{}", over.join("\n"));
    }

    /// `EPOCH_73_V36` (the old leg): records stamped 73 were made with the flat trims, so the same Rushes still
    /// replay the recorded behaviour - at least one route climbs past its band, exactly as before the port.
    #[test]
    fn at_epoch_73_the_trims_after_the_walk_stay_flat() {
        let (climbed, over) = routes_over_their_band(EPOCH_73_V36);
        assert!(climbed, "no case climbed: the test proves nothing");
        assert!(!over.is_empty(), "at epoch 73 every route kept its band: the climb cost leaked below its gate");
    }

    /// Control (passes before and after): a Rush beside the container climbs nothing and keeps its whole band.
    #[test]
    fn a_multi_model_move_beside_the_container_keeps_its_band() {
        let (budget, arc, climb) = multi_model_rush(EPOCH_74_CLIMB_COST, 4, [-1.0, -21.5], [20.0, -21.5], 8.0);
        assert_eq!(climb, 0.0);
        assert!(arc > 7.9 && arc <= budget + 0.03, "arc {arc:.2} of {budget:.1}");
    }

    /// DS-GMC2 Cause 1 (`EPOCH_92_MELEE_CAUSES`): `Move::execute` converts moved endpoints via `to_world_f32`
    /// (matching `gate::to_world_f32`'s table arithmetic), eliminating the 1-ULP `from_inch` drift that flips exact
    /// base-contact/separation tie-breaks on Versatile Reach and Fast, while keeping `!stirred` models verbatim
    /// and preserving legacy `from_inch` below the epoch gate (91).
    #[test]
    fn epoch_92_endpoints_match_to_world_f32_and_91_stays_frozen() {
        let t = board(vec![]);
        let r = 0.63 * IN2M;
        let att: Vec<V3> = (0..5).map(|i| [0.0, 0.0, (i as f64 * 1.3 * IN2M) as f32]).collect();
        let def: Vec<V3> = (0..8).map(|i| [(14.0 * IN2M) as f32, 0.0, (i as f64 * 1.3 * IN2M) as f32]).collect();
        let state = units_state(vec![att, def], vec![vec![r; 5], vec![r; 8]], vec![vec![], vec![]]);
        let run = |ep: u32| {
            (MoveRules { rules_epoch: ep })
                .charge_move(&state, &t, 0, 1, 14.0, false, true, crate::mv::FAST_PLANNER_GUARD)
                .expect("charge lands")
        };
        let old = run(crate::acts::EPOCH_91_JOINED_HERO_FATIGUE);
        let new = run(EPOCH_92_MELEE_CAUSES);
        let mut ulp_fixed = 0usize;
        for (i, tr) in new.trails.iter().enumerate() {
            let p = *tr.last().expect("trail end");
            let [wx, wz] = crate::mv::gate::to_world_f32(p, t.board_in());
            assert_eq!([new.end[i][0], new.end[i][2]], [wx, wz], "model {i} must match to_world_f32 bit-exact");
            let leg = t.from_inch(p, 0.0);
            assert_eq!([old.end[i][0], old.end[i][2]], [leg[0], leg[2]], "legacy epoch must keep from_inch");
            if [old.end[i][0], old.end[i][2]] != [wx, wz] {
                ulp_fixed += 1;
            }
        }
        assert!(ulp_fixed > 0, "fixture must exercise at least one 1-ULP from_inch vs to_world_f32 difference");
        // Unmoved (!stirred) coherent unit keeps exact original world positions at EPOCH_92_MELEE_CAUSES.
        let stay_pos = vec![vec![[0.0, 0.0, 0.0], [(1.5 * IN2M) as f32, 0.0, 0.0], [(3.0 * IN2M) as f32, 0.0, 0.0]]];
        let stay_st = units_state(stay_pos, vec![vec![0.5 * IN2M; 3]], vec![vec![]]);
        let stay = stay_put(EPOCH_92_MELEE_CAUSES, &stay_st, &t);
        for i in 0..3 {
            assert_eq!(stay.end[i], pos_of(&stay_st, Mover { unit: 0, model: i }), "unmoved model {i} drifted");
        }
    }

    /// #3090 part 2 board: ONE Dangerous patch, x `x0`..`x0`+3", z `z0`..`z0`+4" (table twin
    /// `test/solo_danger_sidestep_test.gd`, same geometry), on an otherwise empty 6x4 ft table.
    pub(crate) fn patch_board(x0: f64, z0: f64) -> Terrain {
        Terrain::build(&PlainTerrain {
            cells: vec![],
            sandbox: vec![Obb { c: [(x0 + 1.5) * IN2M, (z0 + 2.0) * IN2M], he: [1.5 * IN2M, 2.0 * IN2M], yaw: 0.0,
                kind: terrain::DANGEROUS, slabs: vec![] }],
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: vec![],
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0,
                inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    /// A 5-wide line (1.5" apart, 32 mm bases) Rushes 12" toward (0, 14"): (any route crosses Dangerous, centroid x").
    fn rush_past_patch(rules_epoch: u32, x0: f64, z0: f64) -> (bool, f64) {
        let (crossed, cx, _) = rush_rows(rules_epoch, 5, x0, z0);
        (crossed, cx)
    }

    /// `n` models in rows of 5 (1.5" apart, rows 1.5" back) Rush 12" toward (0, 14"): (crosses, centroid x", front z").
    fn rush_rows(rules_epoch: u32, n: usize, x0: f64, z0: f64) -> (bool, f64, f64) {
        let t = patch_board(x0, z0);
        let pos: Vec<V3> = (0..n)
            .map(|k| [((((k % 5) as f64) - 2.0) * 1.5 * IN2M) as f32, 0.0, (-((k / 5) as f64) * 1.5 * IN2M) as f32])
            .collect();
        let state = units_state(vec![pos], vec![vec![0.016; n]], vec![vec![]]);
        let land = MoveRules { rules_epoch }
            .plain_move(&state, &t, 0, [0.0, 0.0, (14.0 * IN2M) as f32], 12.0, false, true, crate::mv::FAST_PLANNER_GUARD)
            .expect("a real board");
        let cx = land.end.iter().map(|p| p[0] as f64).sum::<f64>() / land.end.len() as f64 / IN2M;
        let front = land.end.iter().map(|p| p[2] as f64 / IN2M).fold(f64::MIN, f64::max);
        (land.dangerous.iter().any(|d| *d), cx, front)
    }

    /// #3090 part 2, option C (`EPOCH_93_DANGER_RULES_RIDER`): ten models, a patch dead ahead mid-route that no sideways
    /// shift clears. The expected toll (10 dice, 1.67 wounds, x 6") outweighs the ~8.6" given up, so the unit stops
    /// short of the patch instead of walking through. RED below the gate (crosses), GREEN at it.
    #[test]
    fn a_big_unit_stops_short_of_a_patch_it_cannot_skirt() {
        let (old, _, _) = rush_rows(EPOCH_93_DANGER_RULES_RIDER - 1, 10, -1.5, 4.0);
        let (new, _, front) = rush_rows(EPOCH_93_DANGER_RULES_RIDER, 10, -1.5, 4.0);
        assert!(old, "below the gate the unit walks through");
        assert!(!new && front < 4.0, "at the gate it stops short of the patch, front z {front:.2}\"");
    }

    /// #3090 part 2, cause 2 (`EPOCH_93_DANGER_RULES_RIDER`): the right-hand model's own route clips a patch mid-route
    /// although the unit could skirt it. RED below the gate (today: crosses); GREEN at it: a sideways goal shift clears.
    #[test]
    fn a_line_sidesteps_a_dangerous_patch_mid_route() {
        let (old, old_cx) = rush_past_patch(EPOCH_93_DANGER_RULES_RIDER - 1, 2.5, 4.0);
        let (new, cx) = rush_past_patch(EPOCH_93_DANGER_RULES_RIDER, 2.5, 4.0);
        assert!(old, "below the gate the route still crosses (centroid x {old_cx:.2}\")");
        assert!(!new, "at the gate the sidestep clears the patch (centroid x {cx:.2}\")");
        assert!(cx < old_cx - 0.5, "the unit stepped LEFT, away from the patch: {old_cx:.2}\" -> {cx:.2}\"");
    }

    /// #3090 part 2, cause 1: one edge model's rigid end clips a patch at the destination. Below the gate that switched
    /// avoidance off for the whole unit; at the gate the goal (unit centre) is clear, so the unit routes around.
    #[test]
    fn one_clipped_corner_no_longer_switches_avoidance_off() {
        let (old, _) = rush_past_patch(EPOCH_93_DANGER_RULES_RIDER - 1, 2.5, 10.0);
        let (new, cx) = rush_past_patch(EPOCH_93_DANGER_RULES_RIDER, 2.5, 10.0);
        assert!(old, "below the gate the clipped corner walks in");
        assert!(!new, "at the gate the unit keeps out (centroid x {cx:.2}\")");
    }

    /// Firefight step 5: `generated-skirmish-chain` through `MoveRules` reads `rules::book(..).chain_in`.
    /// Forcing `gff` chain to 9 turns this test red.
    #[test]
    fn skirmish_chain_reads_book_on_generated_fixture() {
        let fixtures: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../test/fixtures/position_parity/cases.json"
        )).unwrap();
        let case = fixtures["cases"].as_array().unwrap().iter()
            .find(|c| c["id"] == "generated-skirmish-chain").unwrap();
        let unit = &case["units"][0];
        assert_eq!(unit["game_system"], "gff");
        let pos: Vec<V3> = unit["positions"].as_array().unwrap().iter()
            .map(|p| [p[0].as_f64().unwrap() as f32, p[1].as_f64().unwrap() as f32, p[2].as_f64().unwrap() as f32])
            .collect();
        let radii: Vec<f64> = unit["radii"].as_array().unwrap().iter()
            .map(|r| r.as_f64().unwrap()).collect();
        let make = |sys: &str| {
            let mut st = units_state(vec![pos.clone()], vec![radii.clone()], vec![vec![]]);
            let mut p = st.profiles.list[0].clone();
            p.game_system = sys.to_string();
            st.profiles = Rc::new(Profiles { list: vec![p], index: HashMap::new() });
            st
        };
        let t = board(vec![]);
        let gff = make("gff");
        let gf = make("gf");
        assert!(!MoveRules { rules_epoch: EPOCH_6_TABLE_RULES }.unit_coherent_now(&gff, &t, 0, true),
            "7.24 in spread is incoherent under gff 6 in chain");
        assert!(MoveRules { rules_epoch: EPOCH_6_TABLE_RULES }.unit_coherent_now(&gf, &t, 0, true),
            "7.24 in spread is coherent under gf 9 in chain");
        assert!(MoveRules { rules_epoch: EPOCH_6_TABLE_RULES - 1 }.unit_coherent_now(&gff, &t, 0, true),
            "below epoch 6 keeps 9 in chain");
        let ad = case["action"]["dest"].as_array().unwrap();
        let dest = [ad[0].as_f64().unwrap() as f32, ad[1].as_f64().unwrap() as f32, ad[2].as_f64().unwrap() as f32];
        let band = case["action"]["band_in"].as_f64().unwrap();
        let gff_land = MoveRules { rules_epoch: EPOCH_6_TABLE_RULES }
            .plain_move(&gff, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        let gf_land = MoveRules { rules_epoch: EPOCH_6_TABLE_RULES }
            .plain_move(&gf, &t, 0, dest, band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        let moved_in = |l: &Landing| geom::length(geom::sub(l.end[0], pos[0])) as f64 / IN2M;
        assert!(moved_in(&gff_land) < 0.05, "gff collapses to start: moved {:.3} in", moved_in(&gff_land));
        assert!(moved_in(&gf_land) > 5.0, "gf keeps its advance: moved {:.3} in", moved_in(&gf_land));
    }

    /// Firefight step 5 (reviewer): the two chain sites the fixture above does not reach. Five models in a row at
    /// 2.5" steps link at 0.5" and spread 8" edge to edge: torn under gff's 6" chain, whole under gf's 9".
    fn five_in_a_row(sys: &str, extra: Vec<V3>) -> State {
        let (r, s) = (IN2M, IN2M as f32);
        let row: Vec<V3> = (0..5).map(|i| [2.5 * i as f32 * s, 0.0, 0.0]).collect();
        let (pos, radii) = if extra.is_empty() { (vec![row], vec![vec![r; 5]]) } else { (vec![extra.clone(), row], vec![vec![r; extra.len()], vec![r; 5]]) };
        let mut st = units_state(pos, radii, vec![vec![]; if extra.is_empty() { 1 } else { 2 }]);
        let mut p = st.profiles.list[0].clone();
        p.game_system = sys.to_string();
        st.profiles = Rc::new(Profiles { list: vec![p], index: HashMap::new() });
        st
    }

    /// The Regroup start check (`starts_torn`) reads the book. Asked directly: the gate cannot repair a spread tear, so
    /// the landing alone would look the same for both chains.
    #[test]
    fn regroup_start_check_reads_book_chain() {
        let torn = |sys: &str| {
            let (st, t) = (five_in_a_row(sys, vec![]), board(vec![]));
            let movers = movers_of(&st, 0);
            let pos: Vec<V3> = movers.iter().map(|m| pos_of(&st, *m)).collect();
            let starts: Vec<V2> = pos.iter().map(|p| t.to_inch(*p)).collect();
            let mv = Move { limits: &[], rules_epoch: EPOCH_73_V36, state: &st, t: &t, si: 0, ci: None, movers, pos, way: None, goal: [0.0; 3], own_r_m: IN2M,
                avoid_dang: false, flying: false, traversal: false, ignores_difficult: false, half: [1.0, 1.0], fast_planner: true,
                guard: 0, allow_contact: false, player: false, open: [false; 2] };
            mv.starts_torn(&starts, &[IN2M; 5])
        };
        assert!(torn("gff"), "8 in of spread is torn under gff's 6 in chain");
        assert!(!torn("gf"), "8 in of spread is whole under gf's 9 in chain");
    }

    /// `end_clear` asked directly: unit 0 of `st` ends at `ends` after the ways `trails` (inches). Answers the ends and the ways.
    pub(crate) fn clear_ends(t: &Terrain, st: &State, flying: bool, trails: &[Vec<V2>], band_in: f64) -> (Vec<V2>, Vec<Vec<V2>>) {
        let movers = movers_of(st, 0);
        let pos: Vec<V3> = movers.iter().map(|m| pos_of(st, *m)).collect();
        let radii: Vec<f64> = movers.iter().map(|m| radius_of(st, *m)).collect();
        let (starts, mut ends): (Vec<V2>, Vec<V2>) = trails.iter().map(|way| (way[0], way[way.len() - 1])).unzip();
        let mut ways = trails.to_vec();
        let mv = Move { limits: &[], rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, state: st, t, si: 0, ci: None, movers, pos, way: None, goal: [0.0; 3],
            own_r_m: radii.iter().copied().fold(0.0, f64::max), avoid_dang: false, flying, traversal: false, ignores_difficult: flying,
            half: [0.9144, 0.6096], fast_planner: true, guard: 0, allow_contact: false, player: false, open: [false; 2] };
        mv.end_clear(&starts, &radii, band_in, &mut ways, &mut ends);
        (ends, ways)
    }

    /// A unit that ends apart (the planner closes such a unit up or leaves it, so asked directly): the model that has to give way
    /// does not end further from the other one than it would, though the nearest clear spot lies there.
    #[test]
    fn a_torn_unit_is_not_torn_further() {
        let at = |x: f64, z: f64| [(x * IN2M) as f32, 0.0, (z * IN2M) as f32];
        let st = units_state(vec![vec![at(0.0, 0.0), at(0.0, 8.0)], vec![at(6.0, 0.6)]], vec![vec![0.016; 2], vec![0.016]], vec![vec![]; 2]);
        let trails = [[36.0, 24.0], [36.0, 32.0]].map(|s: V2| vec![s, [s[0] + 6.0, s[1]]]);
        let (ends, ways) = clear_ends(&board(vec![]), &st, true, &trails, 12.0);
        assert_ne!(ends[0], trails[0][1], "it stood 0.6\" from the middle of another base");
        assert!(g2::distance_to(ends[0], ends[1]) <= 8.02, "8\" apart before, {:.2}\" now", g2::distance_to(ends[0], ends[1]));
        assert_eq!((ends[1], &ways[1]), (trails[1][1], &trails[1]));
    }

    /// The defender's pile-in prefers the longest step that keeps it coherent for ITS chain. A charger 4" past the
    /// row's end pulls the nearest model out: a 3" step would spread the row to 11" (over gf's 9"), so gf takes a
    /// short step; gff is already over 6" at every step, no step is coherent, and it takes the full 3".
    #[test]
    fn pile_in_coherence_reads_book_chain() {
        let stepped = |sys: &str| {
            let mut st = five_in_a_row(sys, vec![[16.0 * IN2M as f32, 0.0, 0.0]]);
            MoveRules { rules_epoch: EPOCH_73_V36 }.pile_in_state(&mut st, &board(vec![]), 0, 1, true);
            (st.positions[1][4][0] as f64 - 10.0 * IN2M) / IN2M
        };
        let (gf, gff) = (stepped("gf"), stepped("gff"));
        assert!(gf > 0.0 && gf < 1.5, "gf takes a short coherent step: {gf:.2} in");
        assert!((gff - 3.0).abs() < 0.05, "gff takes the full 3 in step: {gff:.2} in");
    }

    /// From `EPOCH_98_FIREFIGHT_CHAIN` a gff unit chains at 9 in; one epoch below it keeps the recorded 6 in. gf
    /// reads 9 in and aofs 6 in on both sides. Five in a row spread 8 in: torn under 6 in, whole under 9 in.
    #[test]
    fn firefight_chain_is_nine_inches_from_its_epoch() {
        let e = crate::acts::EPOCH_98_FIREFIGHT_CHAIN;
        let whole = |sys: &str, epoch: u32| {
            MoveRules { rules_epoch: epoch }.unit_coherent_now(&five_in_a_row(sys, vec![]), &board(vec![]), 0, true)
        };
        assert!(!whole("gff", e - 1), "one epoch below: torn under the recorded 6 in");
        assert!(whole("gff", e), "from the epoch: whole under 9 in");
        assert!(whole("gf", e - 1) && whole("gf", e), "gf: 9 in on both sides");
        assert!(!whole("aofs", e - 1) && !whole("aofs", e), "aofs: 6 in on both sides");
    }

    /// L-RF1 F6: a defender west of a house (tier cell 5 of a 1 ft board, x -3..0 in) piles in toward a charger east of it.
    /// Red before: the pile-in read only the ruin walls, so its 3 in step ended at x -1.5 in, inside the house. A walker
    /// stops short of the house wall; a flier may not end over it either. Without `solid_cells` it still walks in (planted).
    #[test]
    fn a_pile_in_never_ends_in_a_house() {
        let piled = |solid: Vec<u16>, flying: bool| {
            let s = IN2M as f32;
            let mut st = units_state(vec![vec![[2.0 * s, 0.0, -1.5 * s]], vec![[-4.5 * s, 0.0, -1.5 * s]]], vec![vec![IN2M], vec![IN2M]], vec![vec![]; 2]);
            if flying {
                let mut p = st.profiles.list[0].clone();
                p.special_rules.push("Flying".into());
                st.profiles = Rc::new(Profiles { list: vec![p], index: HashMap::new() });
            }
            let mut p = PlainTerrain { cells: vec![], sandbox: vec![], cell_params: CellParams { table_size_feet: [1.0, 1.0], grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0, inches_to_meters: IN2M }, ..Default::default() };
            p.tiers = Some(crate::terrain::TierGrid { nx: 4, nz: 4, cell_in: 3.0, level_in: vec![0.0; 16], ladders: vec![], stairs: vec![] });
            p.solid_cells = solid;
            MoveRules { rules_epoch: EPOCH_73_V36 }.pile_in_state(&mut st, &Terrain::build(&p), 0, 1, true);
            st.positions[1][0][0] / IN2M
        };
        assert!(piled(vec![5], false) <= -4.0 + 1e-6, "a walker stops a base radius short of the house: {}", piled(vec![5], false));
        assert!(piled(vec![5], true) <= -4.0 + 1e-6, "a flier may not end over the house: {}", piled(vec![5], true));
        assert!(piled(vec![], false) > -3.0, "planted: no solid cell, the step walks in: {}", piled(vec![], false));
    }

    /// L-RF1 F7 review: a walker's pile-in STEP may not clip a house corner even when its end is clear. The defender at
    /// (-4.5, 0.3) in piles toward a charger north-east of the house (tier cell 5, x -3..0, z -3..0): the full 3 in step
    /// ends 1.5 in north of the house, clear, but its 1 in base sweeps within 0.87 in of the corner (-3, 0). The step must
    /// stay a base radius off the corner. Red: with the house outline left out of the step walls (end check only) the full
    /// step is taken.
    #[test]
    fn a_pile_in_step_never_clips_a_house_corner() {
        let s = IN2M as f32;
        let start = [-4.5f32, 0.3];
        let mut st = units_state(vec![vec![[1.5 * s, 0.0, 2.9 * s]], vec![[start[0] * s, 0.0, start[1] * s]]], vec![vec![IN2M], vec![IN2M]], vec![vec![]; 2]);
        let mut p = PlainTerrain { cells: vec![], sandbox: vec![], cell_params: CellParams { table_size_feet: [1.0, 1.0], grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0, inches_to_meters: IN2M }, ..Default::default() };
        p.tiers = Some(crate::terrain::TierGrid { nx: 4, nz: 4, cell_in: 3.0, level_in: vec![0.0; 16], ladders: vec![], stairs: vec![] });
        p.solid_cells = vec![5];
        MoveRules { rules_epoch: EPOCH_73_V36 }.pile_in_state(&mut st, &Terrain::build(&p), 0, 1, true);
        let end = [st.positions[1][0][0] as f32 / s, st.positions[1][0][2] as f32 / s];
        assert!(end != start, "the defender still piles in (a shorter step): {end:?}");
        let clip = g2::point_seg_distance([-3.0, 0.0], start, end);
        assert!(clip >= 1.0, "the step sweeps {clip:.2} in from the house corner (base radius 1 in): {end:?}");
    }

    #[test]
    fn plain_move_player_skips_danger_detour_where_ai_sidesteps() {
        let s = IN2M as f32;
        let line: Vec<V3> = (0..5).map(|i| [(i as f32 - 2.0) * 1.5 * s, 0.0, 0.0]).collect();
        let st = units_state(vec![line, vec![[0.0, 0.0, 22.0 * s]]], vec![vec![0.016; 5], vec![0.016]], vec![vec![]; 2]);
        let patch = Obb { c: [4.0 * IN2M, 6.0 * IN2M], he: [1.5 * IN2M, 2.0 * IN2M], yaw: 0.0, kind: terrain::DANGEROUS, slabs: vec![] };
        let t = Terrain::build(&PlainTerrain { sandbox: vec![patch], cell_params: CellParams {
            table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default() });
        let rules = MoveRules { rules_epoch: EPOCH_93_DANGER_RULES_RIDER };
        let ai = rules.plain_move(&st, &t, 0, [0.0, 0.0, 14.0 * s], 12.0, true, false, 0).unwrap();
        let pl = rules.plain_move_player(&st, &t, 0, [0.0, 0.0, 14.0 * s], 12.0, true, false, 0).unwrap();
        assert!(ai.notes.detour.is_some() && ai.notes.dangerous_models == 0, "AI detours: {:?}", ai.notes);
        assert!(pl.notes.detour.is_none() && pl.notes.dangerous_models > 0, "player crosses without re-aim: {:?}", pl.notes);
    }

    #[test]
    fn charge_reach_matches_charge_reaches_contact_and_reports_effective_band() {
        let s = IN2M as f32;
        let st = units_state(vec![vec![[0.0, 0.0, 0.0]], vec![[8.0 * s, 0.0, 0.0]]],
            vec![vec![0.016], vec![0.016]], vec![vec![]; 2]);
        let cp = CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
        let rules = MoveRules { rules_epoch: EPOCH_94_PARITY_BATCH };
        let open = Terrain::build(&PlainTerrain { cell_params: cp.clone(), ..Default::default() });
        let r_open = rules.charge_reach(&st, &open, 0, 1, 12.0, true).unwrap();
        assert!(r_open.reaches && (r_open.band_in_used - 12.0).abs() < 1e-6 && r_open.failed_clauses.is_empty());
        assert_eq!(r_open.reaches, rules.charge_reaches_contact(&st, &open, 0, 1, 12.0, true));

        let wall = Terrain::build(&PlainTerrain { walls: vec![[[0.10, -0.60], [0.10, 0.60]]],
            cell_params: cp.clone(), ..Default::default() });
        let r_wall = rules.charge_reach(&st, &wall, 0, 1, 12.0, true).unwrap();
        assert!(!r_wall.reaches && (r_wall.band_in_used - 12.0).abs() < 1e-6 && !r_wall.failed_clauses.is_empty());
        assert_eq!(r_wall.reaches, rules.charge_reaches_contact(&st, &wall, 0, 1, 12.0, true));

        let forest = Obb { c: [0.0, 0.0], he: [24.0 * IN2M, 24.0 * IN2M], yaw: 0.0, kind: terrain::FOREST, slabs: vec![] };
        let diff = Terrain::build(&PlainTerrain { sandbox: vec![forest], cell_params: cp, ..Default::default() });
        let r_diff = rules.charge_reach(&st, &diff, 0, 1, 12.0, true).unwrap();
        assert!(!r_diff.reaches && (r_diff.band_in_used - 6.0).abs() < 1e-6);
        assert_eq!(r_diff.reaches, rules.charge_reaches_contact(&st, &diff, 0, 1, 12.0, true));
    }

    #[test]
    fn table_climb_helpers_price_hand_built_steps_and_stop_short_at_zero_clearance() {
        let cp = CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
        let step_at = |x_in: f64| {
            let sl = terrain::Slab { c: [(x_in + 4.0) * IN2M, 0.0], he: [4.0 * IN2M, 4.0 * IN2M], yaw: 0.0, y0: 0.0, y1: 2.0 * IN2M };
            Terrain::build(&PlainTerrain {
                cell_params: cp.clone(),
                sandbox: vec![Obb { c: sl.c, he: sl.he, yaw: 0.0, kind: terrain::RUINS, slabs: vec![sl] }],
                ..Default::default()
            })
        };
        let t3 = step_at(3.0);
        // Live epoch (145) table UI sees hand-built slab ledges immediately.
        let live = crate::acts::CURRENT_RULES_EPOCH;
        let mid = table_trim_path(&t3, &[[0.0, 0.0], [(3.5 * IN2M) as f32, 0.0]], 6.0 * IN2M, false, false, true, live);
        assert!(!mid.capped);
        assert!((mid.walk.flat_in - 3.5).abs() < 1e-3 && (mid.walk.climb_in - 2.0).abs() < 1e-3 && (mid.walk.total_in - 5.5).abs() < 1e-3);

        let past = table_trim_path(&t3, &[[0.0, 0.0], [(5.5 * IN2M) as f32, 0.0]], 6.0 * IN2M, false, false, true, live);
        assert!(past.capped);
        assert!((f64::from(past.points.last().unwrap()[0]) / IN2M - 4.0).abs() < 1e-3);
        assert!((past.walk.total_in - 6.0).abs() < 1e-3);

        // Drawn range along +x (index 0) is 4.0", along -x (index 4) is 6.0".
        let radii = table_range_radii(&t3, [0.0, 0.0], 6.0 * IN2M, 8, false, false, live);
        assert!((radii[0] / IN2M - 4.0).abs() < 1e-3, "toward step: {}", radii[0] / IN2M);
        assert!((radii[4] / IN2M - 6.0).abs() < 1e-3, "open ground: {}", radii[4] / IN2M);

        // Flying ignores the step.
        let fly = table_trim_path(&t3, &[[0.0, 0.0], [(5.5 * IN2M) as f32, 0.0]], 6.0 * IN2M, true, false, true, live);
        assert!(!fly.capped && fly.walk.climb_in == 0.0 && (fly.walk.total_in - 5.5).abs() < 1e-3);

        // 4" lead-in to a 2" step stops LEDGE_STOP_IN short (3.95").
        let t4 = step_at(4.0);
        let tie = table_trim_path(&t4, &[[0.0, 0.0], [(5.5 * IN2M) as f32, 0.0]], 6.0 * IN2M, false, false, true, live);
        assert!(tie.capped);
        assert!((f64::from(tie.points.last().unwrap()[0]) / IN2M - (4.0 - LEDGE_STOP_IN)).abs() < 1e-3);
        let r4 = table_range_radii(&t4, [0.0, 0.0], 6.0 * IN2M, 8, false, false, live);
        assert!((r4[0] / IN2M - (4.0 - LEDGE_STOP_IN)).abs() < 1e-3);
    }
}

#[cfg(test)]
#[path = "../tests/charge_probe.rs"]
mod charge_probe_tests;
