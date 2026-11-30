//! The SEARCH — `AiPlanner.plan_with_rollout` (ai_planner.gd:118-275) and the
//! 1-ply `AiPlanner.plan` (:21-45) it degrades to. This is the top of the solo
//! brain: everything the other modules of this crate port is machinery this file
//! spends.
//!
//! The shape of one activation:
//!   0. `base` — the ROOT's rich-leaf score, the "before" of the expectation;
//!   1. PREFILTER — every un-activated living unit of `player`, in CAPTURE
//!      order, contributes its whole menu (a SHAKEN unit contributes its
//!      recovery hold alone); each candidate is resolved once and priced 1-ply
//!      with the rich leaf. `idx` is the position in this unsorted build order
//!      and is the identity every later stage refers to;
//!   2. SORT by score descending with an EXPLICIT `idx` ascending tiebreak —
//!      Godot's `sort_custom` is not stable, so without that second clause the
//!      order of tied candidates would be an implementation detail of the sort.
//!      There are 277 tied rows in the 25-activation corpus, so this is not a
//!      theoretical worry;
//!   3. POOL — four guarantees, IN ORDER, deduped by candidate IDENTITY:
//!      a. per-unit coverage: every unit's best candidate is rolled out,
//!      b. the global top-K slice,
//!      c. every unit's first PATIENT candidate (R8),
//!      d. every second-wave candidate (D23).
//!      b/c/d rank low 1-ply by construction, which is exactly why they need a
//!      guarantee rather than a cut;
//!   4. ROLLOUT — exactly ONE round rollout per pool candidate, in pool order,
//!      priced by `_blend_score`; the winner is a STRICT first-wins argmax;
//!   5. ARBITRATION — on a CLOSE top-2 the stochastic playout decides. This port
//!      DECLINES that (`Unsupported::PlayoutArbitration`); the recorded corpus
//!      never triggers it (`playout_search` is false on all 25 acts);
//!   6. EMISSION — the pick plus `waits` (own units kept back) and
//!      `rolled_units` (the coverage keys).
//!
//! `_intent` (:279-323) is NOT ported: it is a German/English label for the
//! battle log, not a decision. `Pick` carries the search's own trace fields
//! instead, because a gate that can only compare the final answer cannot say
//! WHERE two searches diverged.

use std::cmp::Ordering;
use std::collections::HashMap;

use crate::acts::{ActStatics, Knobs, MeleeReach, PolicyMode, SearchMode, Sighting};
use crate::arbitration::{arbitrate_bent, ArbBend, Arbitration};
use crate::io::Seams;
use crate::menu::{candidates_tuned, Candidate};
use crate::playout::{other_player, Policy};
use crate::rng::GodotRng;
use crate::rollout::{delayed_action_passer, imagined_round_end, Rollout};
use crate::score::score_with;
use crate::mv::reach::ReachIndex;
use crate::sim::{reach_index_for_state, reply_threat_opts, Scratch, Unsupported};
use crate::state::State;
use crate::terrain::Terrain;
use crate::tree::{self, Node, Step, TreeCfg, TreeTrace};
use crate::unit::UnitStatic;

/// `AiPlanner.ROLLOUT_TOP_K` ai_planner.gd:48 — the rollout budget.
pub const ROLLOUT_TOP_K: i64 = 6;
/// `AiPlanner.playout_close_margin` ai_planner.gd:80 — the blend-score gap that
/// counts as "close" and hands the pick to the stochastic arbitration.
pub const PLAYOUT_CLOSE_MARGIN: f64 = 0.02;

/// One row of the PREFILTER — `plan_with_rollout`'s `scored` entry
/// (ai_planner.gd:139-140). `idx` is this row's position in the UNSORTED build
/// order and never changes; the sort reorders references to rows, not the rows.
#[derive(Debug, Clone)]
pub struct ScoredRow {
    pub idx: usize,
    pub unit_key: String,
    pub cand: Candidate,
    pub score: f64,
}

/// The 1-ply pick — `AiPlanner.plan` ai_planner.gd:42-45. It is a DIFFERENT
/// dictionary from `plan_with_rollout`'s: no `waits`, no `rolled_units`, and the
/// expectation's "after" is a 1-ply score, not a rollout value. Hence its own
/// type rather than a `Pick` with two fields quietly zeroed.
#[derive(Debug, Clone)]
pub struct OnePly {
    pub unit_key: String,
    pub action: Candidate,
    pub expectation_before: f64,
    pub expectation_after: f64,
    /// `(unit_key, action, score)` — empty in the GDScript when only one
    /// candidate was ever scored.
    pub runner_up: Option<(String, Candidate, f64)>,
}

/// What `plan_with_rollout` returns — the pick plus the SEARCH TRACE
/// (`AiPlanner.trace`, ai_planner.gd:97). The trace half exists so the parity
/// gate can compare the prefilter, the pool and the rollout values one stage at
/// a time instead of guessing from a wrong final answer.
#[derive(Debug, Clone)]
pub struct Pick {
    pub unit_key: String,
    pub action: Candidate,
    /// `expectation.before` — the ROOT score.
    pub expectation_before: f64,
    /// `expectation.after` — the WINNER's rollout value, not its 1-ply score.
    pub expectation_after: f64,
    pub runner_up: Option<(String, Candidate, f64)>,
    /// Own un-activated living units that are NOT the winner.
    pub waits: i64,
    /// `covered.keys()` — every unit that got at least one rollout, in the order
    /// the coverage guarantee discovered it.
    pub rolled_units: Vec<String>,
    /// `trace.scored`: `(idx, unit, kind, score)` in RANKED order.
    pub scored: Vec<(i64, String, i64, f64)>,
    /// `trace.pool_idx`: the build-order `idx` of every rolled candidate, in
    /// pool order.
    pub pool_idx: Vec<usize>,
    /// `trace.rs`: `(idx, rollout value)`, index-parallel to `pool_idx`.
    pub rs: Vec<(i64, f64)>,
    /// `trace.best_idx` / `trace.runner_idx`: positions in the SORTED `scored`
    /// array (ai_planner.gd:211, :217), NOT build-order `idx` values.
    pub best_idx: i64,
    pub runner_idx: i64,
    /// `AiPlanner._last_leaf_state` (:213) — the horizon end of the WINNING
    /// rollout, rebound every time the best is replaced. The controller reads it
    /// after the pick, so it is part of the function's answer, not a debug aid.
    ///
    /// NOTE it is NOT rebound by a playout swap: the GDScript sets it inside the
    /// rollout loop only (:213), so after an arbitration swap the leaf belongs to
    /// the branch that LOST. Mirrored, not corrected.
    pub last_leaf: Option<State>,
    /// `trace.arbitration` (:263-264) — `None` unless the playout arbitration
    /// fired on this pick.
    pub arbitration: Option<Arbitration>,
    /// TRUE when the exploration knob FIRED on this pick: the coin said
    /// "explore" and the pick was drawn uniformly from the rolled pool — which
    /// can land on the argmax's own slot, so the flag says the knob decided,
    /// not that the answer differs. The trace fields keep describing the
    /// argmax the pick left.
    pub explored: bool,
    /// The built candidates' CONTENT, in BUILD index order (`scored`'s own
    /// rows, whose `idx` equals their position — prefilter). Expert-iteration
    /// step 1: the pyo3 binding emits this as `trace.cands` under its opt-in,
    /// joined by `trace.scored`'s `idx`; every other consumer ignores it, so
    /// the default answer is byte-identical to what it always was.
    pub cands: Vec<Candidate>,
    /// `(rollouts completed, deadline hit)` — `Some` ONLY when `pool_wall_ms`
    /// is on (the stamp law: a new record key rides only a pick where the knob
    /// is set). `pool_idx` / `rs` then cover exactly the completed rollouts.
    pub pool_completed: Option<(usize, bool)>,
    /// Tree search knob — the search trace, `Some` ONLY on a pick the tree
    /// made (`search_mode: tree`); every default pick carries `None`.
    pub tree: Option<TreeTrace>,
    /// `deadline_us` on a pool pick — `Some` ONLY when the knob is set.
    pub deadline: Option<DeadlineTrace>,
    /// grid-search step 9 — build index where the HAND rows end and the grid rows begin
    /// (`scored.len()` after the prefilter). Equals `scored.len()` when the grid is off.
    pub n_hand: usize,
    /// grid-search step 9 — the grid-widening trace, `Some` ONLY on a pick the `grid_k` knob widened.
    pub grid: Option<GridTrace>,
}

/// The `deadline_us` stamp of a pool pick: rollouts completed, whether the
/// deadline cut the pool, and the fallback that answered when it hit before
/// the first rollout (`None` = the pick came from the completed rollouts).
#[derive(Debug, Clone, PartialEq)]
pub struct DeadlineTrace {
    pub completed: usize,
    pub cut: bool,
    pub fallback: Option<&'static str>,
    /// Microseconds from the planner call to the pick, bookkeeping included.
    pub elapsed_us: u64,
    /// `deadline_after_preselect`: microseconds the root preselection took (the
    /// planner call to the clock start) — `Some` ONLY when that knob is on.
    pub preselect_us: Option<u64>,
}

/// grid-search step 9 — the grid-widening trace, `Some` ONLY on a pick the `grid_k` knob widened.
/// `units` widened (best, runner-up, then pool rank); `reachable` cells offered; `proposed` after
/// the `propose_order` prefix; `deduped` landing duplicates; `landed_far` > 1" from every hand
/// landing; `completed` priced by the leaf; `cut` pool already deadline-cut; `batches` leaf batches.
#[derive(Debug, Clone, PartialEq)]
pub struct GridTrace {
    pub rows: Vec<GridRow>,
    pub units: usize,
    pub reachable: usize,
    pub proposed: usize,
    pub deduped: usize,
    pub landed_far: usize,
    pub completed: usize,
    /// grid-search step 9 F3 — grid cells whose rollout DECLINED (`Err`) and were dropped so one bad
    /// cell costs a row, not the whole act.
    pub dropped: usize,
    pub cut: bool,
    pub batches: usize,
}

/// One widened grid row: build-order `idx` (>= `Pick::n_hand`), cell id, proposer `source`
/// (0 = ring shell, 1 = uniform tail), rank in the proposal order, and the landing distance (in)
/// from the hand landing it was derived from.
#[derive(Debug, Clone, PartialEq)]
pub struct GridRow {
    pub idx: i64,
    pub cell: u16,
    pub source: u8,
    pub rank: usize,
    pub landing: f64,
}

/// NML-1165 R4 (DESIGN_value_net §7) — the LEAF VALUE seam. `Search::run`
/// hands out EVERY leaf state it is about to price with the hand eval — the
/// round boundaries of every pooled candidate's rollout, pool order then
/// boundary order — in ONE call per activation, and blends the answer in at
/// the leaf (`Rollout::blend_score_leaf`).
///
/// ONE call, never one per leaf: the whole point of the seam is that an
/// out-of-crate evaluator (the token value net: torch, Python, an attention
/// net this crate cannot hold) pays one batched forward per activation
/// instead of 34. `Search::run` is two-phase for exactly that reason.
pub trait LeafValue {
    /// One value per leaf, index-parallel to `leaves`. `side` is the searching
    /// player, the frame every leaf is to be judged in.
    fn value(&self, leaves: &[&State], side: i64) -> Result<Vec<f64>, Unsupported>;

    /// The same batch for a search run from ANOTHER seat than the one this hook was built for
    /// (`Knobs::reply_by_net`: the opponent's nested reply search). `opener_seat` is that seat's
    /// `ActStatics::opener_seat`, the token a hook bakes into every leaf. The default DECLINES: a
    /// hook that cannot rebuild its leaves for another seat must not price them as its own.
    fn value_for_seat(&self, leaves: &[&State], side: i64, opener_seat: bool) -> Result<Vec<f64>, Unsupported> {
        let _ = (leaves, side, opener_seat);
        Err(Unsupported::LeafValueBridge("value_for_seat"))
    }
}

/// `Knobs::reply_by_net` — the root's leaf hook asked from the OPPONENT's seat.
struct SeatHook<'h> {
    inner: &'h dyn LeafValue,
    opener_seat: bool,
}

impl LeafValue for SeatHook<'_> {
    fn value(&self, leaves: &[&State], side: i64) -> Result<Vec<f64>, Unsupported> {
        self.inner.value_for_seat(leaves, side, self.opener_seat)
    }
}

/// `Knobs::reply_by_net`'s default grade: the nested reply search's rollout budget and horizon.
pub const REPLY_TOP_K: i64 = 3;
pub const REPLY_HORIZON: i64 = 1;

/// TEST SEAMS. Every shipping call uses `PlanBend::default()`, which is the
/// GDScript. Each field turns ONE load-bearing decision of the search off, so a
/// red proof can count how many activations that decision actually moves
/// instead of asserting green and hoping.
#[derive(Debug, Clone, Copy)]
pub struct PlanBend {
    /// `None` = the recorded knob. `Some(k)` forces a different rollout budget.
    pub top_k: Option<i64>,
    /// `false` drops the explicit `idx` tiebreak from the sort comparator and
    /// sorts UNSTABLY — what a naive port of `sort_custom` would do.
    pub idx_tiebreak: bool,
    /// `true` dedupes the pool by candidate CONTENT instead of by identity.
    pub dedupe_by_value: bool,
    /// `true` runs the global top-K guarantee BEFORE the per-unit coverage.
    pub top_k_first: bool,
    /// The playout arbitration's own seams — see `arbitration::ArbBend`.
    pub arb: ArbBend,
    /// Tree search: `None` = the knob. `Some(n)` forces the leaf budget AND
    /// switches the wall clock off — how a replay reproduces a deadline-cut
    /// record from its stamped `completed`, no clock needed.
    pub tree_budget: Option<i64>,
    /// grid-search step 10 — the grid replay seam: `None` = the knob. `Some(n)`
    /// forces the widen to price exactly n cells and switches the call-start
    /// clock off — how a replay reproduces a deadline-cut grid decision from its
    /// stamped `grid.completed` (the `tree_budget` precedent).
    pub grid_budget: Option<usize>,
    /// Sleeps this many microseconds right after the root preselection (0 =
    /// never), so a red proof can make the preselection outlast an allowance
    /// deterministically (`deadline_after_preselect`).
    pub preselect_delay_us: u64,
}

impl Default for PlanBend {
    fn default() -> Self {
        PlanBend {
            top_k: None,
            idx_tiebreak: true,
            dedupe_by_value: false,
            top_k_first: false,
            arb: ArbBend::default(),
            tree_budget: None,
            grid_budget: None,
            preselect_delay_us: 0,
        }
    }
}

/// One configured search: the rollout (policy + knobs) plus the per-activation
/// class statics the recorder captured, plus the test seams.
#[derive(Clone, Copy)]
pub struct Search<'a> {
    pub roll: Rollout<'a>,
    pub act: &'a ActStatics,
    pub bend: PlanBend,
    /// `AiPlanner._playout_sig(state, player)` (:1305-1307) for THIS activation.
    /// An INPUT, never recomputed — see the module header of `arbitration.rs`.
    /// `None` means the caller cannot supply one, and a close top-2 then declines
    /// with `Unsupported::PlayoutArbitration` instead of inventing a dice stream.
    pub sig: Option<i64>,
    /// NML-1164 (DESIGN_policy_player §6 R4) — ONE logit per PREFILTER row, in
    /// the menu's own build order. Under `policy_mode == Order` the PHASE-2
    /// order becomes descending by THESE numbers instead of by
    /// `Policy::score_menu`, which is what lets an out-of-crate policy (the
    /// token model: torch, Python, an attention net the `policy_net/1` loader
    /// cannot hold) steer the search without being ported. A PARAMETER, not a
    /// net. `None` — every call written before this field existed — is
    /// byte-identical to the recorded behaviour.
    pub cand_logits: Option<&'a [f32]>,
    /// NML-1165 R4 — the leaf value hook, and the weight it enters with.
    /// `None` / `0.0` (every call written before this seam) never asks for a
    /// leaf batch and prices the backup with `blend_score` verbatim.
    pub leaf_value: Option<&'a dyn LeafValue>,
    pub leaf_value_w: f64,
    /// `Knobs::reply_pool_cap` — set by `reply_search` on the NESTED reply search only, 0 everywhere
    /// else: `> 0` = PHASE 3's pool is the top `pool_cap` rows of the prefilter order and nothing else
    /// (`capped_pool`); 0 = `build_pool`'s four guarantees, today's pool.
    pub pool_cap: usize,
    /// `Knobs::reply_menu_restricted` — set by `reply_search` on the NESTED reply search only: the
    /// prefilter offers every unit the scripted brain's menu (`Policy::policy_candidates`).
    pub menu_restricted: bool,
}

/// The three seams `resolve` branches on, off the resolved knobs.
pub fn seams_of(knobs: &Knobs) -> Seams {
    Seams {
        spacing: knobs.seam_spacing,
        cast: knobs.seam_cast,
        hero_last: knobs.hero_last,
        cast_fold: knobs.cast_fold,
        path: knobs.seam_path,
        hero_attach: knobs.hero_attach,
        charge_landing: knobs.charge_landing,
        sighting: knobs.sighting == Sighting::Model,
        movement: knobs.movement,
        move_rigid: knobs.move_rigid,
        no_dangerous: !knobs.dangerous,
        no_engage_fold: !knobs.engage_fold,
        los_model: knobs.los_model,
        melee_reach: knobs.melee_reach == MeleeReach::Table,
        // W1: the menu knob owns BOTH halves. Offering ADVANCE+shoot without
        // this would hand the search a candidate `resolve` declines outright.
        // Either half asks: the wide MENU implies the permission, and a
        // per-seat A/B grants the permission alone to the resolving core.
        moved_shoot: knobs.menu_wide || knobs.moved_shoot,
        dangerous_end_morale: knobs.dangerous_end_morale,
        dangerous_replay: knobs.dangerous_replay,
        morale_by_probability: knobs.morale_by_probability,
        fire_in_range_only: knobs.fire_in_range_only,
        hero_counts_in_size: knobs.hero_counts_in_size,
        fearless_roll_when_shaken: knobs.fearless_roll_when_shaken,
        casualties_bearers_last: knobs.casualties_bearers_last,
        range_by_base_edge: knobs.range_by_base_edge,
        reply_v2: knobs.reply_v2,
        reply_skip_activated: knobs.reply_skip_activated,
        reply_hold_gate: knobs.reply_hold_gate,
        reply_threat_by_speed: knobs.reply_threat_by_speed,
        tray_exact: crate::acts::rule_on(knobs.rules_epoch, crate::acts::EPOCH_70_TRAY_EXACT),
        plain_only: false, // dormant: only the search's root seams will set it (io.rs)
        shelf_sight: false, // dormant: free shelf pieces in sight (io.rs `Seams::shelf_sight`)
        consolidate: knobs.consolidate,
        cond_ap_dice: knobs.cond_ap_dice,
        versatile_reach: knobs.versatile_reach,
        rules_epoch: knobs.rules_epoch,
        bands_prefolded: knobs.bands_prefolded,
        takedown_pick: None,
        charge_direct: false,
    }
}

/// NML-1073 M4-7 — the tier-2 obstacle index for THIS planner call, built once
/// from the root state and shared by every rollout underneath it. `None` unless
/// the path seam is on, which is what keeps a seam-off search byte-identical.
pub fn reach_of(seams: Seams, state: &State, terrain: &Terrain) -> Option<ReachIndex> {
    if !seams.path {
        return None;
    }
    reach_index_for_state(state, terrain)
}

/// The rollout policy for one search — and, since `plan::prefilter` reads the
/// SAME `Policy.tuning` for the root menu, the one place the header's menu
/// knobs are turned into that tuning. NML-1073 M3-5 added `charge_gate` there:
/// a caller that wires no charge-legality gate (tools/core_selfplay.gd) is
/// offered charges the arena's gate refuses, and both menus have to agree on it.
/// `Knobs::route_root` — the search's (playout, root) seams: off, the header's
/// own seams and no root override (today's search); on, rigid playouts and a
/// root on `movement`'s plain routing alone.
pub fn route_root_seams(knobs: &Knobs, seams: Seams) -> (Seams, Option<Seams>) {
    if !knobs.route_root {
        return (seams, None);
    }
    let root = Seams { movement: true, move_rigid: false, plain_only: true, ..seams };
    (Seams { movement: false, ..seams }, Some(root))
}

fn policy_of<'a>(
    statics: &'a [UnitStatic],
    terrain: &'a Terrain,
    seams: Seams,
    reach: Option<&'a ReachIndex>,
    knobs: &Knobs,
) -> Policy<'a> {
    let (seams, root) = route_root_seams(knobs, seams);
    let mut p = Policy::new(statics, terrain, seams);
    p.root_seams = root;
    p.reach = reach;
    p.tuning = tuning_of(knobs);
    p
}

/// The menu tuning a header resolves to — see `policy_of`.
pub fn tuning_of(knobs: &Knobs) -> crate::menu::Tuning {
    crate::menu::Tuning {
        charge_gate: knobs.charge_gate,
        shoot_los: knobs.menu_los,
        target_units: knobs.menu_targets,
        holders: knobs.menu_holders,
        wide_shoot: knobs.menu_wide,
        advance_k: knobs.menu_advance_k,
        all_targets: knobs.menu_all_targets,
        advance_obj_shoot: knobs.menu_advance_obj_shoot,
        charge_needs_path: knobs.charge_needs_path,
        rush_k: knobs.playout_rush_k,
        reach_only: knobs.fire_in_range_only,
        range_edge: knobs.range_by_base_edge,
        ..Default::default()
    }
}

/// `plan_with_rollout` with everything default — the entry point the game would
/// call. `knobs` carries the resolved search settings AND the two `resolve`
/// seams, so no environment is read here.
pub fn plan_with_rollout(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    knobs: &Knobs,
    act: &ActStatics,
    player: i64,
) -> Result<Pick, Unsupported> {
    let seams = seams_of(knobs);
    let index = reach_of(seams, state, terrain);
    let roll = Rollout::new(policy_of(statics, terrain, seams, index.as_ref(), knobs), *knobs);
    let mut sc = Scratch::default();
    Search::new(roll, act).run(state, player, &mut sc, None)
}

/// The same entry point WITH the recorded playout signature, which is what a
/// corpus whose acts arbitrated has to be replayed through.
#[allow(clippy::too_many_arguments)]
pub fn plan_with_rollout_sig(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    knobs: &Knobs,
    act: &ActStatics,
    player: i64,
    sig: Option<i64>,
) -> Result<Pick, Unsupported> {
    plan_with_leaf_value(state, terrain, statics, knobs, act, player, sig, None, 0.0)
}

/// The existing search with an optional batched leaf evaluator. The default
/// entry point delegates here with the original unarmed values.
#[allow(clippy::too_many_arguments)]
pub fn plan_with_leaf_value(
    state: &State, terrain: &Terrain, statics: &[UnitStatic], knobs: &Knobs,
    act: &ActStatics, player: i64, sig: Option<i64>,
    leaf_value: Option<&dyn LeafValue>, leaf_value_w: f64,
) -> Result<Pick, Unsupported> {
    let seams = seams_of(knobs);
    let index = reach_of(seams, state, terrain);
    let roll = Rollout::new(policy_of(statics, terrain, seams, index.as_ref(), knobs), *knobs);
    let mut sc = Scratch::default();
    let mut search = Search::new(roll, act);
    search.sig = sig;
    search.leaf_value = leaf_value;
    search.leaf_value_w = leaf_value_w;
    search.run(state, player, &mut sc, None)
}

/// The 1-ply `AiPlanner.plan` (:21-45) on its own, for the `top_k <= 0` branch
/// and for the safety valve the GDScript documents as "byte-identical".
pub fn plan(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    knobs: &Knobs,
    act: &ActStatics,
    player: i64,
) -> Result<Option<OnePly>, Unsupported> {
    let seams = seams_of(knobs);
    let index = reach_of(seams, state, terrain);
    let roll = Rollout::new(policy_of(statics, terrain, seams, index.as_ref(), knobs), *knobs);
    let mut sc = Scratch::default();
    Search::new(roll, act).plan(state, player, &mut sc)
}

impl<'a> Search<'a> {
    pub fn new(roll: Rollout<'a>, act: &'a ActStatics) -> Search<'a> {
        Search { roll, act, bend: PlanBend::default(), sig: None, cand_logits: None,
            leaf_value: None, leaf_value_w: 0.0, pool_cap: 0, menu_restricted: false }
    }

    /// `AiPlanner.top_k_default` ai_planner.gd:52-56 — the recorded knob already
    /// IS the resolved value (`clampi(int(NML_TOP_K), 1, 32)` or the const), so a
    /// corpus that carries no knob answers with the const. Same contract as
    /// `Rollout::horizon`.
    pub fn top_k(&self) -> i64 {
        if let Some(k) = self.bend.top_k {
            return k;
        }
        if self.roll.knobs.top_k > 0 {
            self.roll.knobs.top_k
        } else {
            ROLLOUT_TOP_K
        }
    }

    /// `AiPlanner.close_margin` ai_planner.gd:82-86 — the env override is taken
    /// only when it parses to a NON-negative float; anything else keeps the knob.
    pub fn close_margin(&self) -> f64 {
        let m = self.roll.knobs.playout_margin;
        if m >= 0.0 {
            m
        } else {
            PLAYOUT_CLOSE_MARGIN
        }
    }

    /// The two whole-search declines, checked before any work is paid for.
    ///
    /// `playout_net` stays refused (NML-1142): `AiPlanner._policy_step_net`
    /// (ai_planner.gd:677-709) picks each unit's move with `AiClone.scores` over
    /// `AiClone.menu_tuples` — a POLICY net carrying `row_w1`/`act_dim` out of
    /// `netlab/clone_train.py`, with its own forward, its own action vector and
    /// live terrain/LOS callables. It is not the encoder eval this crate serves,
    /// so approximating it with one would be measuring the wrong brain.
    ///
    /// `fit_mode` is now served — but only with a net actually loaded. An act
    /// recorded under the fitted eval that reaches a search with none would
    /// otherwise be answered by the hand eval, green and wrong.
    ///
    /// NML-1158b step 5 — `policy_mode == Order` is the same contract: an act
    /// that asked for the ORDER re-rank and reaches a search with no policy
    /// net wired declines rather than silently falling back to the hand order.
    fn admissible(&self) -> Result<(), Unsupported> {
        // Tree search knob — the arbitration and the ORDER re-rank are outside
        // the tree's scope: declined by name, never half-applied.
        if self.roll.knobs.search_mode == SearchMode::Tree {
            if self.act.playout_search {
                return Err(Unsupported::TreeOutOfScope("playout_search"));
            }
            if self.act.policy_mode == PolicyMode::Order {
                return Err(Unsupported::TreeOutOfScope("policy_mode order"));
            }
        }
        if !self.act.heuristic_playout() {
            return Err(Unsupported::NetPlayout);
        }
        if self.act.fit_mode && self.roll.policy.fit.is_none() {
            return Err(Unsupported::FittedEval);
        }
        if self.act.policy_mode == PolicyMode::Order
            && self.roll.policy.policy_net.is_none()
            && self.cand_logits.is_none()
        {
            return Err(Unsupported::PolicyOrder);
        }
        // NML-1165 R4 — same contract once more: a caller that armed the leaf
        // blend WEIGHT but wired no evaluator declines rather than quietly
        // playing the hand leaf and reporting a value-net game.
        if self.leaf_value_w != 0.0 && self.leaf_value.is_none() {
            return Err(Unsupported::LeafValueMissing);
        }
        // grid-search step 9 — the grid knobs: the learned prior is declined until step 16, and the
        // grid rows must be priced by the pool's own (opener) leaf, so a hookless search declines.
        if self.roll.knobs.grid_proposer != 0 {
            return Err(Unsupported::GridPriorMissing);
        }
        if self.roll.knobs.grid_k > 0 && self.leaf_value.is_none() {
            return Err(Unsupported::GridNeedsOpenerLeaf);
        }
        // The one-ply's `leaf_opener_only` leaf is priced before the rollout ever asks `reply_by_net`'s nested
        // search (rollout.rs, the early return ahead of `reply.take()`), so the pair would play as the opener leaf
        // alone under a reply-net label.
        let k = &self.roll.knobs;
        if k.search_mode == SearchMode::OnePly && k.reply_by_net && k.leaf_opener_only {
            return Err(Unsupported::KnobPair("reply_by_net + leaf_opener_only"));
        }
        if k.two_move_teacher > 0 {
            for (cond, pair) in [
                (k.search_mode == SearchMode::Tree, "two_move_teacher + tree"),
                (!k.leaf_opener_only, "two_move_teacher without leaf_opener_only"),
                (k.grid_k > 0, "two_move_teacher + grid_k"),
                (self.act.playout_search, "two_move_teacher + playout_search"),
            ] {
                if cond { return Err(Unsupported::KnobPair(pair)); }
            }
        }
        Ok(())
    }

    /// PHASE 0+1 — the ROOT score and the 1-ply prefilter, shared by `plan` and
    /// `plan_with_rollout` (the GDScript writes the same loop twice, :29-39 and
    /// :129-140; one copy here is one thing to keep in step).
    ///
    /// Iteration is CAPTURE order over the state's unit dictionary, and the menu
    /// is taken in BUILD order — both are the contract `idx` rests on.
    fn prefilter(
        &self,
        state: &State,
        player: i64,
        sc: &mut Scratch,
    ) -> Result<(f64, Vec<ScoredRow>), Unsupported> {
        let statics = self.roll.policy.statics;
        let terrain = self.roll.policy.terrain;
        let fit = self.roll.policy.fit;
        let base = score_with(state, statics, player, &reply_threat_opts(statics, state, player, self.roll.policy.seams.reply_opts()), fit);
        let mut scored: Vec<ScoredRow> = Vec::new();
        let hero_attach = self.roll.policy.seams.hero_attach;
        for i in 0..state.units() {
            // D1-B4b: the three-term pool filter, plus — only under
            // `Seams::hero_attach` — "a joined hero has no activation of its own".
            if !state.can_activate(i, player, hero_attach) {
                continue;
            }
            let key = state.key(i);
            // A SHAKEN unit gets its recovery hold and nothing else (:133-134) —
            // the same rule the rollout policy applies inside a playout.
            let menu: Vec<Candidate> = if state.shaken[i] {
                vec![Candidate::hold(key)]
            } else if self.menu_restricted {
                // `Knobs::reply_menu_restricted` (the nested reply search only): the scripted brain's menu.
                self.roll.policy.policy_candidates(state, i, sc)
            } else {
                // The ROOT menu reads the SAME two class constants the rollout
                // policy reads, so it takes the same `Tuning`: one knob in the
                // GDScript must stay one knob here.
                candidates_tuned(state, terrain, statics, i, sc, self.roll.policy.tuning)
            };
            for cand in menu {
                let next = self.roll.policy.resolve_root(state, &cand)?;
                let s =
                    score_with(&next, statics, player, &reply_threat_opts(statics, &next, player, self.roll.policy.seams.reply_opts()), fit);
                scored.push(ScoredRow {
                    idx: scored.len(),
                    unit_key: key.to_string(),
                    cand,
                    score: s,
                });
            }
        }
        Ok((base, scored))
    }

    /// `AiPlanner.plan` ai_planner.gd:21-45 — the 1-ply pick. The argmax runs in
    /// BUILD order with a STRICT `>`, so a tie keeps the first candidate seen;
    /// that is the same winner the sorted array's head names, and the runner-up
    /// is a RUNNING second best, not simply the second-ranked row.
    pub fn plan(
        &self,
        state: &State,
        player: i64,
        sc: &mut Scratch,
    ) -> Result<Option<OnePly>, Unsupported> {
        self.admissible()?;
        let (base, scored) = self.prefilter(state, player, sc)?;
        let mut best: Option<usize> = None;
        let mut runner: Option<usize> = None;
        for i in 0..scored.len() {
            let s = scored[i].score;
            if best.is_none() || s > scored[best.unwrap()].score {
                runner = best;
                best = Some(i);
            } else if runner.is_none() || s > scored[runner.unwrap()].score {
                runner = Some(i);
            }
        }
        let b = match best {
            None => return Ok(None), // `{"used": false}`
            Some(b) => b,
        };
        Ok(Some(OnePly {
            unit_key: scored[b].unit_key.clone(),
            action: scored[b].cand.clone(),
            expectation_before: base,
            expectation_after: scored[b].score,
            runner_up: runner.map(|r| {
                (scored[r].unit_key.clone(), scored[r].cand.clone(), scored[r].score)
            }),
        }))
    }

    /// `AiPlanner.plan_with_rollout` ai_planner.gd:118-275.
    ///
    /// `explore` is the EXPLORATION KNOB (policy wave, NML-1158c): `Some((eps,
    /// rng))` asks the search to leave the argmax with probability eps and land
    /// uniformly on one of the rolled pool candidates. Both draws come from
    /// `rng`, the caller's DEDICATED stream — never the game's or the tray's —
    /// so `None` (every shipping call) is byte-identical to the recorded
    /// behaviour and an explored game stays reproducible from its seed.
    pub fn run(
        &self,
        state: &State,
        player: i64,
        sc: &mut Scratch,
        mut explore: Option<(f64, &mut GodotRng)>,
    ) -> Result<Pick, Unsupported> {
        // `deadline_us` (0 = off) runs from HERE, the planner call, before PHASE 0
        // (`deadline_after_preselect` restarts it after PHASE 3, below).
        let t0 = std::time::Instant::now();
        let deadline = (self.roll.knobs.deadline_us > 0)
            .then(|| t0 + std::time::Duration::from_micros(self.roll.knobs.deadline_us as u64));
        // grid-search step 10 — the widened grid stops at THIS clock, the call-start one;
        // `deadline_after_preselect` restarts the pool's clock below, never the grid's.
        let call_deadline = deadline;
        self.admissible()?;
        let top_k = self.top_k();
        if top_k <= 0 {
            // :126 — the safety valve degrades to `plan()`, which answers with a
            // different dictionary. The caller routes, this function does not lie.
            return Err(Unsupported::OnePlyDegrade);
        }
        let (base, mut scored) = self.prefilter(state, player, sc)?;
        if scored.is_empty() {
            return Err(Unsupported::NoCandidate); // `{"used": false}`
        }
        // F3b (candidate-budget) — the HAND prefilter can itself exceed the token
        // candidate budget (`tokens::build` refuses > `N_CAND` rows at the pyo3
        // boundary): a wide battle yields one row per unit, per objective, per
        // edge. Cap the hand menu the same way the grid tail is capped — keep the
        // top `N_CAND` by the SAME rank the sort uses, restore build order, and
        // renumber `idx` so the pool, the trace and `Pick::cands` stay aligned.
        // A menu that already fits is untouched (byte-identical).
        if scored.len() > crate::tokens::N_CAND {
            let mut keep = rank(&scored, self.bend.idx_tiebreak);
            keep.truncate(crate::tokens::N_CAND);
            keep.sort_unstable();
            scored = keep
                .iter()
                .enumerate()
                .map(|(new_idx, &old)| ScoredRow { idx: new_idx, ..scored[old].clone() })
                .collect();
        }

        // PHASE 2 — the sort.
        let mut order = rank(&scored, self.bend.idx_tiebreak);
        // NML-1158b step 5 — ORDER mode (design §4): re-rank WITHIN each
        // unit's own slots of `order` by the policy net, before the pool is
        // built off it. `admissible` already proved a net is wired whenever
        // this fires, so the fallback branch below is unreached in practice
        // and only guards against a future caller that skips `admissible`.
        if self.act.policy_mode == PolicyMode::Order {
            if let Some(lg) = self.cand_logits {
                // NML-1164 R4 — the CALLER's numbers win over any wired net.
                // A GLOBAL descending sort, so `build_pool`'s top-K slice
                // keeps the top-k BY LOGIT; the hand score still evaluates
                // every pooled row and still decides the pick.
                //
                // DELIBERATE DEVIATION from the net path below, which re-ranks
                // WITHIN each unit's own slots and leaves the cross-unit
                // decision to the hand order (design §1). A vector spans the
                // whole menu, so this one can move which UNIT activates —
                // that is the R4 mode being asked for, not a slip.
                if lg.len() != scored.len() {
                    return Err(Unsupported::CandLogits(lg.len(), scored.len()));
                }
                order.sort_by(|&a, &b| {
                    lg[b].partial_cmp(&lg[a]).unwrap_or(Ordering::Equal).then(a.cmp(&b))
                });
            } else if let Some(net) = self.roll.policy.policy_net {
                order = reorder_within_unit(
                    &scored,
                    &order,
                    state,
                    self.roll.policy.terrain,
                    self.roll.policy.statics,
                    net,
                );
            }
        }
        // `idx_to_pos` (:147) — build-order idx -> rank in the sorted array.
        let mut pos_of = vec![0usize; scored.len()];
        for (r, &i) in order.iter().enumerate() {
            pos_of[i] = r;
        }

        // PHASE 3 — the pool.
        let (mut covered, mut pool) = if self.pool_cap > 0 {
            capped_pool(&scored, &order, self.pool_cap)
        } else {
            build_pool(&scored, &order, top_k, self.bend)
        };
        // The root preselection (PHASES 0-3) ends HERE.
        if self.bend.preselect_delay_us > 0 {
            std::thread::sleep(std::time::Duration::from_micros(self.bend.preselect_delay_us));
        }
        // `deadline_after_preselect` (stage-0 amendment A3): the allowance restarts NOW and bounds the search
        // alone; the preselection's own time rides the trace. Off = the call-start deadline above, unchanged.
        let (deadline, preselect_us) = match deadline {
            Some(_) if self.roll.knobs.deadline_after_preselect => {
                let now = std::time::Instant::now();
                (Some(now + std::time::Duration::from_micros(self.roll.knobs.deadline_us as u64)),
                 Some(now.duration_since(t0).as_micros() as u64))
            }
            d => (d, None),
        };
        // Tree search knob — absent from every recorded corpus and shipped
        // game, so nothing below moves unless a header asked for the tree.
        if self.roll.knobs.search_mode == SearchMode::Tree {
            return self.tree_pick(state, player, base, &scored, &order, &pos_of, &pool, (t0, deadline, preselect_us), sc);
        }

        // PHASE 4 — exactly ONE rollout per pool candidate, in pool order.
        //
        // NML-1165 R4: the loop is TWO-PHASE so the leaf value seam can price a
        // whole activation's leaves in ONE call. 4a expands every rollout and
        // KEEPS its boundaries, 4b hands them out as one flat batch, 4c backs
        // the values up. `rollout_boundaries` is called in the same order with
        // the same `Scratch` as before and `blend_score` reads no scratch at
        // all, so splitting the loop moves nothing — with no hook wired 4b is
        // skipped and 4c prices exactly what the single loop priced.
        let mut ends_of: Vec<Vec<State>> = Vec::with_capacity(pool.len());
        // `pool_wall_ms` (off = 0): the SAFETY deadline on this pass. The first
        // rollout always completes, so there is always a pick; a hit drops the
        // unrolled tail of the pool and the pick is over the completed rows.
        // `deadline_us` overrides it and checks before EVERY rollout, the first
        // included; a hit before the first answers with `deadline_fallback`.
        let wall = if deadline.is_some() { 0 } else { self.roll.knobs.pool_wall_ms };
        let started = std::time::Instant::now();
        let mut pool_completed = None;
        for &i in &pool {
            if wall > 0 && !ends_of.is_empty() && started.elapsed().as_millis() as i64 >= wall {
                break;
            }
            if deadline.is_some_and(|d| std::time::Instant::now() >= d) {
                break;
            }
            ends_of.push(self.rollout_of(state, &scored[i].cand, player, sc)?);
        }
        if deadline.is_some() && ends_of.is_empty() {
            return Ok(self.deadline_fallback(state, player, base, &scored, &order, "deadline_before_first_rollout", t0,
                                             preselect_us));
        }
        let cut = ends_of.len() < pool.len();
        let deadline_trace =
            deadline.map(|_| DeadlineTrace { completed: ends_of.len(), cut, fallback: None, elapsed_us: 0, preselect_us });
        if wall > 0 {
            pool_completed = Some((ends_of.len(), cut));
        }
        if cut {
            pool.truncate(ends_of.len());
            covered.retain(|k| pool.iter().any(|&i| scored[i].unit_key == *k));
        }
        let mut leaf_vals: Vec<f64> = Vec::new();
        if let Some(h) = self.leaf_value.filter(|_| self.leaf_value_w != 0.0) {
            let leaves: Vec<&State> = ends_of.iter().flatten().collect();
            leaf_vals = h.value(&leaves, player)?;
            if leaf_vals.len() != leaves.len() {
                return Err(Unsupported::LeafValue(leaf_vals.len(), leaves.len()));
            }
        }
        let mut best: Option<(usize, f64)> = None;
        let mut runner: Option<(usize, f64)> = None;
        let mut best_idx: i64 = -1;
        let mut runner_idx: i64 = -1;
        let mut rs: Vec<(i64, f64)> = Vec::with_capacity(pool.len());
        let mut last_leaf: Option<State> = None;
        let mut cut = 0usize;
        for (k, &i) in pool.iter().enumerate() {
            let (ends, seat) = (&ends_of[k], self.act.opener_seat);
            let vals = if leaf_vals.is_empty() { &[][..] } else { &leaf_vals[cut..] };
            cut += ends.len();
            let v = self.roll.blend_score_leaf(ends, player, seat, vals, self.leaf_value_w);
            rs.push((i as i64, v));
            if best.is_none_or(|(_, b)| v > b) {
                // The OLD best becomes the runner, with its OLD sorted position
                // (:207-208) — `runner_idx` is set BEFORE `best_idx` moves.
                runner = best;
                runner_idx = best_idx;
                best = Some((i, v));
                best_idx = pos_of[i] as i64;
                if let Some(e) = ends.last() {
                    last_leaf = Some(e.clone());
                }
            } else if runner.is_none_or(|(_, r)| v > r) {
                runner = Some((i, v));
                runner_idx = pos_of[i] as i64;
            }
        }
        if self.roll.knobs.two_move_teacher > 0 {
            (best, runner, best_idx, runner_idx, last_leaf) =
                self.two_move_reprice(player, &pos_of, &ends_of, &mut pool, &mut rs, sc)?;
            covered.retain(|k| pool.iter().any(|&i| scored[i].unit_key == *k));
        }
        // grid-search step 9 — widen the chosen units with reachable 1-inch cells (default off).
        let n_hand = scored.len();
        let pool_cut = deadline_trace.as_ref().is_some_and(|d| d.cut);
        let grid = if self.roll.knobs.grid_k > 0 {
            self.widen(state, player, sc, &mut scored, &mut order, &mut pos_of, &mut pool, &mut rs,
                       &mut best, &mut runner, &mut best_idx, &mut runner_idx, &mut last_leaf, pool_cut, call_deadline)?
        } else {
            None
        };
        let (bi, brs) = best.expect("a non-empty scored array always yields a non-empty pool");

        // PHASE 5 — the stochastic arbitration (ai_planner.gd:231-265).
        let mut bi = bi;
        let mut brs = brs;
        let mut arbitration = None;
        if self.act.playout_search {
            if let Some((ri, r)) = runner {
                if (brs - r).abs() < self.close_margin() {
                    let Some(sig) = self.sig else {
                        // No recorded signature: the seeds cannot be built, and a
                        // guessed stream would be a silent lie. Decline instead.
                        return Err(Unsupported::PlayoutArbitration);
                    };
                    let arb = arbitrate_bent(
                        &self.roll,
                        state,
                        &scored[bi].cand,
                        &scored[ri].cand,
                        player,
                        sig,
                        self.bend.arb,
                        sc,
                    )?;
                    if arb.swapped {
                        // The whole record swaps, `expectation.after` included:
                        // the GDScript exchanges the two rolled DICTIONARIES
                        // (:258-261), so the winner carries the runner's rollout
                        // value. `best_idx`/`runner_idx` were written BEFORE this
                        // block (:219-220) and do NOT swap.
                        runner = Some((bi, brs));
                        bi = ri;
                        brs = r;
                    }
                    arbitration = Some(arb);
                }
            }
        }

        // PHASE 5.5 — the exploration knob (NML-1158c). The pool IS the rolled
        // candidate set the top-K budget built (the coverage/patient/wave
        // guarantees may add rows on top of `top_k`, so it can be longer);
        // `rs` is index-parallel to it. The coin fires per activation, the
        // index per explored activation; both from the dedicated stream. An
        // eps <= 0 takes ZERO draws, so a knob passed at 0 is bit-identical to
        // no knob at all. `expectation.after` becomes the PICKED candidate's
        // own rollout value; the trace keeps describing the argmax the pick
        // left, which is exactly what the `explored` flag is there to say.
        let mut explored = false;
        if let Some((eps, xr)) = explore.as_mut() {
            if *eps > 0.0 && xr.randf() < *eps {
                let j = xr.randi_range(0, pool.len() as i64 - 1) as usize;
                bi = pool[j];
                brs = rs[j].1;
                explored = true;
            }
        }

        // PHASE 6 — emission.
        let unit_key = scored[bi].unit_key.clone();
        let mut waits = 0i64;
        for i in 0..state.units() {
            if state.can_activate(i, player, self.roll.policy.seams.hero_attach)
                && state.key(i) != unit_key
            {
                waits += 1;
            }
        }
        Ok(Pick {
            unit_key,
            action: scored[bi].cand.clone(),
            expectation_before: base,
            expectation_after: brs,
            runner_up: runner
                .map(|(r, v)| (scored[r].unit_key.clone(), scored[r].cand.clone(), v)),
            waits,
            rolled_units: covered,
            scored: order
                .iter()
                .map(|&i| {
                    (i as i64, scored[i].unit_key.clone(), scored[i].cand.kind, scored[i].score)
                })
                .collect(),
            pool_idx: pool,
            rs,
            best_idx,
            runner_idx,
            last_leaf,
            arbitration,
            explored,
            cands: scored.iter().map(|r| r.cand.clone()).collect(),
            pool_completed,
            n_hand,
            grid,
            tree: None,
            deadline: deadline_trace.map(|d| DeadlineTrace { elapsed_us: t0.elapsed().as_micros() as u64, ..d }),
        })
    }

    /// PHASE 4a's rollout of ONE pool candidate: `Rollout::rollout_boundaries`, or with
    /// `Knobs::reply_by_net` the same rollout whose first opponent reply is `reply_pick`'s.
    pub fn rollout_of(&self, state: &State, cand: &Candidate, player: i64, sc: &mut Scratch)
                      -> Result<Vec<State>, Unsupported> {
        if !self.roll.knobs.reply_by_net {
            return self.roll.rollout_boundaries(state, cand, player, -1, sc);
        }
        let mut reply = |st: &State, opp: i64, sc: &mut Scratch| self.reply_pick(st, opp, sc);
        Ok(self.roll.rollout_traced_reply(state, cand, player, -1, sc, Some(&mut reply))?.0)
    }

    /// `reply_by_net`'s grade, `(top_k, horizon)` — `REPLY_TOP_K` / `REPLY_HORIZON` for an unset knob.
    pub fn reply_grade(&self) -> (i64, i64) {
        let k = &self.roll.knobs;
        (if k.reply_top_k > 0 { k.reply_top_k } else { REPLY_TOP_K },
         if k.reply_horizon > 0 { k.reply_horizon } else { REPLY_HORIZON })
    }

    /// `Knobs::reply_by_net` — the opponent's answer on `st` by THIS search's own machinery, run for
    /// `opp` at `reply_grade`: the full root menu, the pool, one rollout per pooled row, and the
    /// leaf hook (when wired, same weight) asked from the opponent's seat with its `opener_seat`
    /// flipped (same round). One level only (its rollouts reply by script), no arbitration, no
    /// ORDER re-rank, no exploration, no clock. The nested search cannot share the root's leaf
    /// batch (PHASE 4b runs after every rollout, the reply is needed inside one), so it asks the
    /// hook in its own sequential call. `None` = the opponent has nothing left to activate.
    pub fn reply_pick(&self, st: &State, opp: i64, sc: &mut Scratch) -> Result<Option<Candidate>, Unsupported> {
        match self.reply_search(st, opp, sc) {
            Ok(p) => Ok(Some(p.action)),
            Err(Unsupported::NoCandidate) => Ok(None),
            Err(e) => Err(e),
        }
    }

    /// `reply_pick`'s nested search with its whole `Pick` (prefilter, pool, rs) — what a test reads.
    /// `Knobs::reply_pool_cap` caps ITS pool (`pool_cap`), `Knobs::reply_menu_restricted` gives it the
    /// playout menu on the playout seams (`menu_restricted`, no `root_seams`); the root search is
    /// untouched by either. Borrowed from the root, never rebuilt: the statics, the board, the tier-2
    /// reach index with its route memo (`Policy::reach`), the menu tuning, the scratch and the leaf
    /// hook. Rebuilt per nested search: the opponent's prefilter (its menu, one resolve and one hand
    /// score per row) and a copy of the `ActStatics` with the seat flipped.
    pub fn reply_search(&self, st: &State, opp: i64, sc: &mut Scratch) -> Result<Pick, Unsupported> {
        let (top_k, horizon) = self.reply_grade();
        let knobs = Knobs { top_k, horizon, reply_by_net: false, search_mode: SearchMode::OnePly, deadline_us: 0,
                            deadline_after_preselect: false, pool_wall_ms: 0, ..self.roll.knobs };
        let act = ActStatics { opener_seat: !self.act.opener_seat, playout_search: false,
                               policy_mode: PolicyMode::Off, ..self.act.clone() };
        let seat = self.leaf_value.map(|inner| SeatHook { inner, opener_seat: act.opener_seat });
        let policy = if self.roll.knobs.reply_menu_restricted {
            Policy { root_seams: None, ..self.roll.policy }
        } else {
            self.roll.policy
        };
        let mut nested = Search::new(Rollout::new(policy, knobs), &act);
        nested.pool_cap = self.roll.knobs.reply_pool_cap.max(0) as usize;
        nested.menu_restricted = self.roll.knobs.reply_menu_restricted;
        nested.leaf_value = seat.as_ref().map(|h| h as &dyn LeafValue);
        nested.leaf_value_w = self.leaf_value_w;
        nested.run(st, opp, sc, None)
    }

    /// Pruned two-move teacher (`Knobs::two_move_teacher`): advance the top `K` one-move rows by
    /// the next activation in turn order (booking round end if dry) and pick strictly among them.
    #[allow(clippy::type_complexity)]
    fn two_move_reprice(
        &self, player: i64, pos_of: &[usize], ends_of: &[Vec<State>],
        pool: &mut Vec<usize>, rs: &mut Vec<(i64, f64)>, sc: &mut Scratch,
    ) -> Result<(Option<(usize, f64)>, Option<(usize, f64)>, i64, i64, Option<State>), Unsupported> {
        let mut top: Vec<usize> = (0..pool.len()).collect();
        top.sort_by(|&a, &b| rs[b].1.partial_cmp(&rs[a].1).unwrap_or(Ordering::Equal).then(a.cmp(&b)));
        top.truncate(self.roll.knobs.two_move_teacher.min(pool.len()));
        let mut leaves = Vec::with_capacity(top.len());
        for &p in &top {
            let (st, booked) = self.teacher_step(ends_of[p][0].clone(), player, sc)?;
            leaves.push((pool[p], st, booked));
        }
        let vals = if let Some(h) = self.leaf_value.filter(|_| self.leaf_value_w != 0.0) {
            let refs: Vec<&State> = leaves.iter().map(|(_, s, _)| s).collect();
            let v = h.value(&refs, player)?;
            if v.len() != refs.len() { return Err(Unsupported::LeafValue(v.len(), refs.len())); }
            v
        } else { Vec::new() };
        let roll_booked = Rollout::new(self.roll.policy, Knobs { leaf_opener_only: false, ..self.roll.knobs });
        let (mut best, mut runner, mut best_idx, mut runner_idx, mut last_leaf) = (None, None, -1, -1, None);
        pool.clear();
        rs.clear();
        for (k, (i, st, booked)) in leaves.into_iter().enumerate() {
            let sl = if vals.is_empty() { &[][..] } else { &vals[k..k + 1] };
            let r = if booked { &roll_booked } else { &self.roll };
            let v = r.blend_score_leaf(std::slice::from_ref(&st), player, self.act.opener_seat, sl, self.leaf_value_w);
            pool.push(i);
            rs.push((i as i64, v));
            if best.is_none_or(|(_, b)| v > b) {
                (runner, runner_idx, best, best_idx, last_leaf) = (best, best_idx, Some((i, v)), pos_of[i] as i64, Some(st));
            } else if runner.is_none_or(|(_, rv)| v > rv) {
                (runner, runner_idx) = (Some((i, v)), pos_of[i] as i64);
            }
        }
        Ok((best, runner, best_idx, runner_idx, last_leaf))
    }

    fn teacher_step(&self, mut cur: State, player: i64, sc: &mut Scratch) -> Result<(State, bool), Unsupported> {
        let (statics, seams) = (self.roll.policy.statics, self.roll.policy.seams);
        let can_move = |st: &State, p: i64| (0..st.units()).any(|u| st.can_activate(u, p, seams.hero_attach));
        let mut turn = other_player(&cur, player);
        while let Some(pi) = delayed_action_passer(statics, &cur, turn, seams) {
            cur.delayed_action_round[pi] = cur.round;
            turn = other_player(&cur, turn);
        }
        let other = other_player(&cur, turn);
        let mover = if can_move(&cur, turn) { Some(turn) } else { can_move(&cur, other).then_some(other) };
        if let Some(m) = mover {
            let knobs = Knobs {
                top_k: self.top_k().max(128), leaf_opener_only: true, two_move_teacher: 0,
                reply_by_net: false, search_mode: SearchMode::OnePly, grid_k: 0,
                deadline_us: 0, deadline_after_preselect: false, pool_wall_ms: 0, ..self.roll.knobs
            };
            let opener_seat = if m == player { self.act.opener_seat } else { !self.act.opener_seat };
            let act = ActStatics { opener_seat, playout_search: false, policy_mode: PolicyMode::Off, ..self.act.clone() };
            let seat = self.leaf_value.map(|inner| SeatHook { inner, opener_seat });
            let mut nested = Search::new(Rollout::new(self.roll.policy, knobs), &act);
            nested.leaf_value = if m == player { self.leaf_value } else { seat.as_ref().map(|h| h as &dyn LeafValue) };
            nested.leaf_value_w = self.leaf_value_w;
            match nested.run(&cur, m, sc, None) {
                Ok(pick) => if let Some(leaf) = pick.last_leaf { cur = leaf; },
                Err(Unsupported::NoCandidate) => {}
                Err(e) => return Err(e),
            }
        }
        let booked = !can_move(&cur, player) && !can_move(&cur, other_player(&cur, player));
        if booked { imagined_round_end(&mut cur); }
        Ok((cur, booked))
    }

    /// grid-search step 9 — widen the chosen units with reachable 1-inch cells (priced by the pool's
    /// own leaf); a deadline-cut pool is skipped and stamped (`cut: true`).
    #[allow(clippy::too_many_arguments)]
    fn widen(
        &self, state: &State, player: i64, sc: &mut Scratch,
        scored: &mut Vec<ScoredRow>, order: &mut Vec<usize>, pos_of: &mut Vec<usize>,
        pool: &mut Vec<usize>, rs: &mut Vec<(i64, f64)>,
        best: &mut Option<(usize, f64)>, runner: &mut Option<(usize, f64)>,
        best_idx: &mut i64, runner_idx: &mut i64, last_leaf: &mut Option<State>, pool_cut: bool,
        deadline: Option<std::time::Instant>,
    ) -> Result<Option<GridTrace>, Unsupported> {
        let empty = |cut: bool| Some(GridTrace { rows: Vec::new(), units: 0, reachable: 0, proposed: 0,
            deduped: 0, landed_far: 0, completed: 0, dropped: 0, cut, batches: 0 });
        if pool_cut {
            return Ok(empty(true));
        }
        // grid-search step 10 — the replay seam: `grid_budget` (PlanBend override, else the header
        // knob) forces the widen to price exactly n cells and switches the call-start clock off, so a
        // deadline-cut decision replays identically from its stamped `grid.completed` (the
        // `tree_budget` precedent).
        let budget = self.bend.grid_budget.or_else(|| {
            (self.roll.knobs.grid_budget > 0).then_some(self.roll.knobs.grid_budget)
        });
        let deadline = if budget.is_some() { None } else { deadline };
        let Some(hook) = self.leaf_value else {
            return Err(Unsupported::GridNeedsOpenerLeaf);
        };
        let (statics, terrain, fit, tuning, seams) = (self.roll.policy.statics, self.roll.policy.terrain,
            self.roll.policy.fit, self.roll.policy.tuning, self.roll.policy.seams);
        let owned = if self.roll.policy.reach.is_none() {
            crate::sim::reach_index_for_state(state, terrain)
        } else {
            None
        };
        let Some(reach) = self.roll.policy.reach.or(owned.as_ref()) else { return Ok(empty(false)) };
        let want = self.roll.knobs.grid_units.max(1);
        let mut cand_idx: Vec<usize> = Vec::new();
        cand_idx.push(best.as_ref().map_or(0, |&(i, _)| i));
        if let Some(&(i, _)) = runner.as_ref() {
            cand_idx.push(i);
        }
        cand_idx.extend(pool.iter().copied());
        let mut units: Vec<usize> = Vec::new();
        for i in cand_idx {
            if units.len() >= want {
                break;
            }
            let Some(&u) = state.roster.index.get(&scored[i].unit_key) else { continue };
            if units.contains(&u) || state.shaken[u]
                || crate::menu::holds_only(state, statics, u)
                || crate::menu::cumbersome_at(state, statics, u)
                || crate::menu::starts_incoherent(state, terrain, u, seams.rules_epoch)
            {
                continue;
            }
            units.push(u);
        }
        let mut hand_cells: Vec<u16> = Vec::new();
        for row in scored.iter() {
            if let Some(c) = row.cand.dest
                .and_then(|d| crate::grid::cell_of(terrain, [d[0] as f32, d[1] as f32, d[2] as f32]))
            {
                hand_cells.push(c);
            }
        }
        let nx = crate::grid::grid_nx(terrain);
        let mut grid_rows: Vec<ScoredRow> = Vec::new();
        let mut ends_of: Vec<Vec<State>> = Vec::new();
        let mut meta: Vec<GridRow> = Vec::new();
        let (mut reachable, mut proposed, mut deduped, mut landed_far, mut dropped) =
            (0usize, 0usize, 0usize, 0usize, 0usize);
        let n_hand = scored.len();
        // grid-search step 10 — the ANYTIME clock, part 1: bound the ROLLOUT construction (one
        // `rollout_of` per cell) at the call-start deadline too, so the expensive rollout work stops
        // with the pricing below (batching off = today, no clock).
        let batch = self.roll.knobs.grid_batch;
        let mut cut = false;
        'outer: for &u in &units {
            let key = state.key(u).to_string();
            let ps = state.positions[u].clone();
            if ps.is_empty() {
                continue;
            }
            let centre = crate::geom::centre(&ps);
            let (adv, rush) = crate::sim::live_bands_of(statics, state, u);
            for (kind, band) in [(crate::sim::ADVANCE, adv), (crate::sim::RUSH, rush)] {
                let cells = crate::grid::reachable_cells(state, statics, terrain, reach, u, band);
                reachable += cells.len();
                let seed = crate::grid_order::grid_seed(state, u, kind);
                let order_cells = crate::grid_order::propose_order(&cells, &hand_cells, seed, nx);
                let mut seen: Vec<[f64; 3]> = scored.iter().filter_map(|r| r.cand.dest).collect();
                for (rank, &(cell, source)) in order_cells.iter().enumerate().take(self.roll.knobs.grid_k) {
                    // grid-search step 9 F3 — cap the widened rows so hand + grid stays under the
                    // token candidate budget (N_CAND), leaving the usual headroom.
                    if grid_rows.len() >= crate::tokens::N_CAND.saturating_sub(n_hand).saturating_sub(4) {
                        break;
                    }
                    if batch > 0 && grid_rows.len().is_multiple_of(batch)
                        && deadline.is_some_and(|d| std::time::Instant::now() >= d) {
                        cut = true;
                        break 'outer;
                    }
                    proposed += 1;
                    let p = crate::grid::cell_centre(terrain, cell, centre[1]);
                    let dest = [p[0] as f64, p[1] as f64, p[2] as f64];
                    let (dx, dz) = (dest[0] - centre[0] as f64, dest[2] - centre[2] as f64);
                    let moved: Vec<[f64; 3]> = ps.iter().map(|q| [q[0] + dx, q[1], q[2] + dz]).collect();
                    if seen.iter().any(|d| (d[0] - dest[0]).abs() < 1e-6 && (d[2] - dest[2]).abs() < 1e-6) {
                        deduped += 1;
                        continue;
                    }
                    let mut cand = Candidate::new(&key, kind);
                    cand.dest = Some(dest);
                    if kind == crate::sim::ADVANCE && seams.moved_shoot {
                        if let Some(e) = crate::menu::best_shoot_from(state, statics, u, &moved, sc, tuning) {
                            // grid-search step 9 F1 — mirror the hand: the moved-cell LOS probe
                            // rides ONLY under `shoot_los`; a wall otherwise keeps the row (the hand
                            // never re-probes from the moved point), and a blocked line drops it.
                            let blocked = tuning.shoot_los && terrain.is_valid() && terrain.los_blocked_at(
                                crate::geom::centre(&moved), crate::geom::centre(&state.positions[e]),
                                seams.rules_epoch);
                            if blocked {
                                continue;
                            }
                            cand.shoot = Some(state.key(e).to_string());
                        }
                    }
                    let Ok(next) = self.roll.policy.resolve_root(state, &cand) else { continue };
                    let s = score_with(&next, statics, player,
                        &reply_threat_opts(statics, &next, player, seams.reply_opts()), fit);
                    // grid-search step 9 F3 — one grid cell the recruiter cannot roll costs a ROW,
                    // never the whole act: count it and move on.
                    let ends = match self.rollout_of(state, &cand, player, sc) {
                        Ok(e) => e,
                        Err(_) => {
                            dropped += 1;
                            continue;
                        }
                    };
                    let landing = (dest[0] - centre[0] as f64).hypot(dest[2] - centre[2] as f64) / crate::IN2M;
                    let far = scored.iter().filter_map(|r| r.cand.dest)
                        .all(|d| (dest[0] - d[0]).hypot(dest[2] - d[2]) / crate::IN2M > 1.0);
                    if far {
                        landed_far += 1;
                    }
                    seen.push(dest);
                    meta.push(GridRow { idx: grid_rows.len() as i64, cell, source, rank, landing });
                    grid_rows.push(ScoredRow { idx: scored.len() + grid_rows.len(), unit_key: key.clone(), cand, score: s });
                    ends_of.push(ends);
                }
            }
        }
        // `grid_budget` forces the completed count: keep only the first `n` collected cells (the
        // priority prefix) and stamp the cut, so the pick is the argmax over the hand plus that prefix.
        if let Some(n) = budget {
            if grid_rows.len() > n {
                cut = true;
            }
            grid_rows.truncate(n);
            ends_of.truncate(n);
            meta.truncate(n);
        }
        // grid-search step 10 — price the collected cells in batches of `grid_batch` (0 = one batch,
        // step 9's single leaf call). Before EACH batch check the call-start deadline: the batch's
        // leaf call + blend are the per-cell cost, so a hit stops pricing; the collected-but-unpriced
        // cells are dropped and never enter the ranking, and `completed` counts only priced cells.
        let batch = self.roll.knobs.grid_batch;
        let n = if batch == 0 { ends_of.len().max(1) } else { batch };
        let mut priced = 0usize;
        while priced < ends_of.len() {
            if batch > 0 && deadline.is_some_and(|d| std::time::Instant::now() >= d) {
                cut = true;
                break;
            }
            let e = (priced + n).min(ends_of.len());
            self.grid_price_batch(&grid_rows, &ends_of, priced, e, player, pool, rs, best, runner, last_leaf, hook)?;
            priced = e;
        }
        let completed = priced;
        grid_rows.truncate(completed);
        meta.truncate(completed);
        let batches = if batch == 0 { 1 } else { completed.div_ceil(n) };
        for row in grid_rows {
            scored.push(row);
        }
        *order = rank(scored, self.bend.idx_tiebreak);
        pos_of.clear();
        pos_of.resize(scored.len(), 0);
        for (r, &i) in order.iter().enumerate() {
            pos_of[i] = r;
        }
        *best_idx = pos_of[best.as_ref().expect("a widened pool still has a best").0] as i64;
        *runner_idx = runner.as_ref().map_or(-1, |&(i, _)| pos_of[i] as i64);
        Ok(Some(GridTrace { rows: meta, units: units.len(), reachable, proposed, deduped, landed_far,
            completed, dropped, cut, batches }))
    }

    /// grid-search step 10 — price ONE batch `[from, to)` of the widened cells: one leaf call for
    /// the batch, the per-cell blend (and the PREREG_C shuffle), then the best/runner update. The
    /// `grid_batch` widen calls this per batch so the deadline can stop between them; `grid_batch` 0
    /// calls it once and is byte-identical to step 9.
    #[allow(clippy::too_many_arguments)]
    fn grid_price_batch(
        &self, grid_rows: &[ScoredRow], ends_of: &[Vec<State>], from: usize, to: usize, player: i64,
        pool: &mut Vec<usize>, rs: &mut Vec<(i64, f64)>,
        best: &mut Option<(usize, f64)>, runner: &mut Option<(usize, f64)>,
        last_leaf: &mut Option<State>, hook: &dyn LeafValue,
    ) -> Result<(), Unsupported> {
        if from >= to {
            return Ok(());
        }
        let mut vals: Vec<f64> = Vec::new();
        if self.leaf_value_w != 0.0 {
            let leaves: Vec<&State> = ends_of[from..to].iter().flatten().collect();
            vals = hook.value(&leaves, player)?;
            if vals.len() != leaves.len() {
                return Err(Unsupported::LeafValue(vals.len(), leaves.len()));
            }
        }
        let mut off = 0usize;
        let mut cell_v: Vec<f64> = Vec::with_capacity(to - from);
        for ends in &ends_of[from..to] {
            let slice: &[f64] = if vals.is_empty() { &[] } else { &vals[off..] };
            cell_v.push(self.roll.blend_score_leaf(ends, player, self.act.opener_seat, slice, self.leaf_value_w));
            off += ends.len();
        }
        if self.roll.knobs.grid_shuffle != 0 && cell_v.len() > 1 {
            let mut rng = GodotRng::new((self.roll.knobs.grid_shuffle as i64) ^ self.sig.unwrap_or(0));
            for i in (1..cell_v.len()).rev() {
                cell_v.swap(i, rng.randi_range(0, i as i64) as usize);
            }
        }
        for (k, ends) in ends_of[from..to].iter().enumerate() {
            let v = cell_v[k];
            let i = grid_rows[from + k].idx;
            let adj = v - self.roll.knobs.grid_margin;
            pool.push(i);
            rs.push((i as i64, v));
            if best.as_ref().is_none_or(|&(_, b)| adj > b) {
                *runner = *best;
                *best = Some((i, v));
                if let Some(e) = ends.last() {
                    *last_leaf = Some(e.clone());
                }
            } else if runner.as_ref().is_none_or(|&(_, r)| adj > r) {
                *runner = Some((i, v));
            }
        }
        Ok(())
    }

    /// The `deadline_us` fallback when the deadline hit before the first
    /// rollout: the prefilter's top row (deterministic, already scored,
    /// legal), valued at its prefilter score, with no rollout trace.
    #[allow(clippy::too_many_arguments)]
    fn deadline_fallback(&self, state: &State, player: i64, base: f64, scored: &[ScoredRow], order: &[usize],
                         fallback: &'static str, t0: std::time::Instant, preselect_us: Option<u64>) -> Pick {
        let (top, hero_attach) = (order[0], self.roll.policy.seams.hero_attach);
        let unit_key = scored[top].unit_key.clone();
        Pick {
            waits: (0..state.units())
                .filter(|&i| state.can_activate(i, player, hero_attach) && state.key(i) != unit_key)
                .count() as i64,
            unit_key,
            action: scored[top].cand.clone(),
            expectation_before: base,
            expectation_after: scored[top].score,
            runner_up: None,
            rolled_units: Vec::new(),
            scored: order.iter().map(|&i| (i as i64, scored[i].unit_key.clone(), scored[i].cand.kind, scored[i].score)).collect(),
            pool_idx: Vec::new(),
            rs: Vec::new(),
            best_idx: 0,
            runner_idx: -1,
            last_leaf: None,
            arbitration: None,
            explored: false,
            cands: scored.iter().map(|r| r.cand.clone()).collect(),
            pool_completed: None,
            n_hand: scored.len(),
            grid: None,
            tree: None,
            deadline: Some(DeadlineTrace {
                completed: 0, cut: true, fallback: Some(fallback), elapsed_us: t0.elapsed().as_micros() as u64,
                preselect_us,
            }),
        }
    }

    /// Tree search knob — PHASES 4-5.5 replaced by `tree::run` over the
    /// prefilter's own rows (root children: the pool first, then the rest of
    /// the ranked order). `pool_idx`/`rs` are the opened root children and
    /// their means, `best_idx`/`runner_idx` sorted positions as always,
    /// `expectation.after` the winner's mean, `last_leaf` the state the
    /// winner leads to, `tree` the trace. The explore knob does not apply
    /// (`explored` stays false); the Terminal playouts draw from a stream
    /// seeded by `sig` (0 without one).
    #[allow(clippy::too_many_arguments)]
    fn tree_pick(&self, state: &State, player: i64, base: f64, scored: &[ScoredRow], order: &[usize],
                 pos_of: &[usize], pool: &[usize],
                 clock: (std::time::Instant, Option<std::time::Instant>, Option<u64>),
                 sc: &mut Scratch) -> Result<Pick, Unsupported> {
        let k = &self.roll.knobs;
        // A replay's forced budget switches every clock off; `deadline_us` overrides the wall.
        let (t0, deadline, preselect_us) = (clock.0, clock.1.filter(|_| self.bend.tree_budget.is_none()), clock.2);
        let cfg = TreeCfg {
            leaf: k.tree_leaf, dice: k.tree_dice, samples: k.tree_samples.max(1) as usize,
            batch: k.tree_batch.max(1) as usize, opp_batch: k.tree_opp_batch.max(0) as usize,
            opp_shuffle: k.tree_opp_shuffle,
            budget: self.bend.tree_budget.unwrap_or(k.tree_budget).max(1) as usize,
            wall_ms: if self.bend.tree_budget.is_some() || deadline.is_some() { 0 } else { k.tree_wall_ms.max(0) as u64 },
            deadline, widen: k.tree_widen, puct: k.tree_puct, player,
            opener_seat: self.act.opener_seat, sig: self.sig, hook: self.leaf_value, w: self.leaf_value_w,
        };
        let mut root = Node::new(state.clone(), Step::Mover(player), player);
        root.children = tree::root_children(scored, order, pool);
        if k.tree_puct > 0.0 {
            if let Some(lg) = self.cand_logits {
                if lg.len() != scored.len() {
                    return Err(Unsupported::CandLogits(lg.len(), scored.len()));
                }
                tree::apply_root_prior(&mut root, &tree::softmax_prior(lg));
            }
        }
        let mut rng = GodotRng::new(self.sig.unwrap_or(0));
        let (best, mut trace) = tree::run(&self.roll, &cfg, &mut root, &mut rng, sc)?;
        trace.preselect_us = preselect_us;
        if trace.root.is_empty() {
            // The deadline hit before the first batch: root child 0 = the prefilter's top row.
            let fallback = "deadline_before_first_batch";
            trace.fallback = Some(fallback);
            let p = self.deadline_fallback(state, player, base, scored, order, fallback, t0, preselect_us);
            trace.elapsed_us = t0.elapsed().as_micros() as u64;
            return Ok(Pick { tree: Some(trace), deadline: None, ..p });
        }
        let rs: Vec<(i64, f64)> = trace.root.iter().map(|&(i, _, m)| (i as i64, m)).collect();
        let mut runner: Option<usize> = None;
        for j in (0..rs.len()).filter(|&j| j != best) {
            if runner.is_none_or(|r| rs[j].1 > rs[r].1) {
                runner = Some(j);
            }
        }
        let (bi, hero_attach) = (trace.root[best].0, self.roll.policy.seams.hero_attach);
        let unit_key = scored[bi].unit_key.clone();
        let mut rolled_units: Vec<String> = Vec::new();
        for &(i, _, _) in &trace.root {
            if !rolled_units.contains(&scored[i].unit_key) {
                rolled_units.push(scored[i].unit_key.clone());
            }
        }
        let row = |i: usize| (scored[i].unit_key.clone(), scored[i].cand.clone());
        trace.elapsed_us = t0.elapsed().as_micros() as u64; // the pick's bookkeeping above counts
        Ok(Pick {
            waits: (0..state.units())
                .filter(|&i| state.can_activate(i, player, hero_attach) && state.key(i) != unit_key)
                .count() as i64,
            unit_key,
            action: scored[bi].cand.clone(),
            expectation_before: base,
            expectation_after: rs[best].1,
            runner_up: runner.map(|r| { let (u, c) = row(trace.root[r].0); (u, c, rs[r].1) }),
            rolled_units,
            scored: order.iter().map(|&i| (i as i64, scored[i].unit_key.clone(), scored[i].cand.kind, scored[i].score)).collect(),
            pool_idx: trace.root.iter().map(|r| r.0).collect(),
            rs,
            best_idx: pos_of[bi] as i64,
            runner_idx: runner.map_or(-1, |r| pos_of[trace.root[r].0] as i64),
            last_leaf: root.children[best].nodes.first().map(|x| x.state.clone()),
            arbitration: None,
            explored: false,
            cands: scored.iter().map(|r| r.cand.clone()).collect(),
            pool_completed: None,
            n_hand: scored.len(),
            grid: None,
            tree: Some(trace),
            deadline: None,
        })
    }
}

/// PHASE 2 — `scored.sort_custom(...)` ai_planner.gd:143-146: score DESCENDING,
/// with an EXPLICIT `idx` ASCENDING tiebreak. Returns the build-order indices in
/// ranked order.
///
/// `sort_unstable_by` is deliberate. With the idx clause the comparator is a
/// TOTAL order, so stability cannot matter and the result is the only one any
/// correct sort can reach — which is what makes it safe to compare against
/// Godot's `sort_custom`, whose stability is not specified. Rust's STABLE sort
/// would give the right answer even with the clause removed, hiding the missing
/// tiebreak behind its own stability and making the red proof vacuous.
pub fn rank(scored: &[ScoredRow], idx_tiebreak: bool) -> Vec<usize> {
    let mut order: Vec<usize> = (0..scored.len()).collect();
    if idx_tiebreak {
        order.sort_unstable_by(|&a, &b| {
            let (sa, sb) = (scored[a].score, scored[b].score);
            if sa != sb {
                sb.partial_cmp(&sa).unwrap_or(Ordering::Equal)
            } else {
                a.cmp(&b)
            }
        });
    } else {
        order.sort_unstable_by(|&a, &b| {
            scored[b].score.partial_cmp(&scored[a].score).unwrap_or(Ordering::Equal)
        });
    }
    order
}

/// NML-1158b step 5 — ORDER mode (design §4, §1's "cross-menu logits are NOT
/// calibrated" rule made concrete). `order` already ranks every candidate of
/// every unit on one CALIBRATED axis, the hand blend score — which unit owns
/// which rank-position in it is the cross-unit decision, and this function
/// never touches it. What it DOES touch: within the set of positions one
/// unit's own candidates already occupy, it refills them with that unit's
/// candidates sorted by the policy net's logit (descending, build-`idx`
/// ascending tiebreak — `rank`'s own tiebreak) instead of by hand score. A
/// unit whose menu has one candidate is a no-op; `build_pool`'s per-unit
/// coverage and top-K slice read the result exactly as they read `order`.
pub fn reorder_within_unit(
    scored: &[ScoredRow],
    order: &[usize],
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    net: &crate::policy::Policy,
) -> Vec<usize> {
    // Build-order candidates, grouped by unit (first-seen order) — `scored`
    // IS build order, so each group is already in the order `score_menu`
    // wants (ai_planner.gd:139-140 build the menu the same way).
    let mut units: Vec<&str> = Vec::new();
    let mut idx_by_unit: HashMap<&str, Vec<usize>> = HashMap::new();
    for (i, row) in scored.iter().enumerate() {
        idx_by_unit.entry(row.unit_key.as_str()).or_insert_with(|| {
            units.push(row.unit_key.as_str());
            Vec::new()
        }).push(i);
    }
    let mut logit_of: HashMap<usize, f64> = HashMap::with_capacity(scored.len());
    for key in &units {
        let idxs = &idx_by_unit[key];
        let menu: Vec<Candidate> = idxs.iter().map(|&i| scored[i].cand.clone()).collect();
        for (&i, l) in idxs.iter().zip(net.score_menu(state, terrain, statics, &menu)) {
            logit_of.insert(i, l);
        }
    }
    // The SET of positions each unit occupies in `order` — untouched below.
    let mut positions_by_unit: HashMap<&str, Vec<usize>> = HashMap::new();
    for (pos, &i) in order.iter().enumerate() {
        positions_by_unit.entry(scored[i].unit_key.as_str()).or_default().push(pos);
    }
    let mut result = order.to_vec();
    for key in &units {
        let positions = &positions_by_unit[key];
        let mut idxs = idx_by_unit[key].clone();
        idxs.sort_unstable_by(|&a, &b| {
            logit_of[&b].partial_cmp(&logit_of[&a]).unwrap_or(Ordering::Equal).then(a.cmp(&b))
        });
        for (&p, i) in positions.iter().zip(idxs) {
            result[p] = i;
        }
    }
    result
}

/// PHASE 3 — the four pool guarantees, ai_planner.gd:156-185, IN ORDER. Returns
/// `(covered, pool)`: the coverage keys (the pick's `rolled_units`) and the
/// build-order `idx` of every candidate that gets a rollout, in pool order.
///
/// The order of the four passes is itself load-bearing: the pool is played out
/// front to back and the winner is a FIRST-WINS argmax, so two candidates with
/// the same rollout value are settled by which guarantee put them in the pool.
pub fn build_pool(
    scored: &[ScoredRow],
    order: &[usize],
    top_k: i64,
    bend: PlanBend,
) -> (Vec<String>, Vec<usize>) {
    // Both per-unit ledgers are filled in ONE pass over the RANKED order,
    // exactly where the GDScript fills them (:163-169).
    let mut covered: Vec<String> = Vec::new();
    let mut coverage: Vec<usize> = Vec::new(); // build idx of each unit's best
    let mut patient_units: Vec<&str> = Vec::new();
    let mut patient_of: Vec<usize> = Vec::new();
    for &i in order {
        let key = scored[i].unit_key.as_str();
        if !covered.iter().any(|k| k == key) {
            covered.push(key.to_string());
            coverage.push(i);
        }
        if scored[i].cand.patient && !patient_units.contains(&key) {
            patient_units.push(key);
            patient_of.push(i);
        }
    }
    let mut pool: Vec<usize> = Vec::new();
    let slice = &order[..(top_k.max(0) as usize).min(order.len())];
    // a. per-unit coverage. The GDScript appends here WITHOUT a dedupe check
    //    (:164-166): `covered` already guarantees each unit appears once.
    // b. the global top-K slice.
    if bend.top_k_first {
        for &i in slice {
            push_pool(&mut pool, scored, i, bend.dedupe_by_value);
        }
        for &i in &coverage {
            push_pool(&mut pool, scored, i, bend.dedupe_by_value);
        }
    } else {
        pool.extend_from_slice(&coverage);
        for &i in slice {
            push_pool(&mut pool, scored, i, bend.dedupe_by_value);
        }
    }
    // c. R8 — every unit's first PATIENT candidate (:177-179).
    for &i in &patient_of {
        push_pool(&mut pool, scored, i, bend.dedupe_by_value);
    }
    // d. D23 — every SECOND-WAVE candidate (:182-185).
    for &i in order {
        if scored[i].cand.wave.as_deref().unwrap_or("").is_empty() {
            continue;
        }
        push_pool(&mut pool, scored, i, bend.dedupe_by_value);
    }
    (covered, pool)
}

/// `Knobs::reply_pool_cap` — the NESTED reply search's PHASE 3: the top `cap` rows of the ranked order
/// and nothing on top (no coverage, patient or second-wave guarantee). `covered` = their units, in
/// the order the pool meets them.
pub fn capped_pool(scored: &[ScoredRow], order: &[usize], cap: usize) -> (Vec<String>, Vec<usize>) {
    let pool: Vec<usize> = order.iter().copied().take(cap).collect();
    let mut covered: Vec<String> = Vec::new();
    for &i in &pool {
        if !covered.contains(&scored[i].unit_key) {
            covered.push(scored[i].unit_key.clone());
        }
    }
    (covered, pool)
}

/// `if not pool.has(cand): pool.append(cand)` — the pool's dedupe.
///
/// Each candidate dictionary carries its own `idx`, so CONTENT equality and
/// reference equality coincide on them: whichever of the two Godot's
/// `Array.has` uses, no two distinct rows can ever compare equal, and `idx` is
/// therefore the safe port of the check. `by_value` is the test seam that
/// compares the candidate's content with `idx` REMOVED — what a port that
/// reasons about "the same move" instead of "the same row" would do, and the
/// only reading of the check that can behave differently.
fn push_pool(pool: &mut Vec<usize>, scored: &[ScoredRow], i: usize, by_value: bool) {
    let dup = if by_value {
        pool.iter().any(|&j| same_value(&scored[j], &scored[i]))
    } else {
        pool.contains(&i)
    };
    if !dup {
        pool.push(i);
    }
}

/// Content equality of two prefilter rows, `idx` excluded. Floats compare BY
/// BITS: this is a dedupe, not a parity bar.
fn same_value(a: &ScoredRow, b: &ScoredRow) -> bool {
    a.unit_key == b.unit_key
        && a.score.to_bits() == b.score.to_bits()
        && a.cand.kind == b.cand.kind
        && a.cand.unit == b.cand.unit
        && a.cand.shoot == b.cand.shoot
        && a.cand.charge == b.cand.charge
        && a.cand.patient == b.cand.patient
        && a.cand.wave == b.cand.wave
        && match (&a.cand.dest, &b.cand.dest) {
            (None, None) => true,
            (Some(x), Some(y)) => (0..3).all(|k| x[k].to_bits() == y[k].to_bits()),
            _ => false,
        }
}
