//! `AiPlanner.candidates` (ai_planner.gd:909-940) and every helper it reaches —
//! the LIVE planner menu, the set the 1-ply search pays a full rollout per entry
//! for. Tactical points, not a grid: hold; hold + best-EV shoot; one rush per
//! objective; one charge on the best hurtable target; one retreat point away
//! from the nearest threat; the patient safe advance; the second wave.
//!
//! Iteration is strictly in the state's CAPTURE order (`enemy_keys`,
//! `nearest_enemy`, `second_wave`'s two unit walks) and every argmax keeps the
//! FIRST winner (`>`, never `>=`) — both are load-bearing, because the GDScript
//! walks Dictionaries whose insertion order is roster order.
//!
//! Two seams the corpus this was gated on does not stamp, mirrored as ABSENT
//! rather than omitted:
//!   * `state["los_blocked"]` — the arena never wires it, so `safe_advance`'s
//!     open-fire-line penalty (ai_planner.gd:773-785) can never fire. It is NOT
//!     ported: it probes sight from an enemy centre to the CANDIDATE POINT, and
//!     no capture records that. See the note at the call site.
//!   * `SoloController.forces_hold` — no unit in the arena corpus carries
//!     Immobile or Artillery, so the early return is ported but ungated.

use serde::Deserialize;

use crate::acts::{rule_on, CURRENT_RULES_EPOCH, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_75_TABLE_FIXES};
use crate::combat::{charge_estimate_gap_in, melee_ev, profile_ev, shoot_ev, SIX_P};
use crate::geom::{self, V3};
use crate::sim::{
    ctx_of, ctx_live, expected_strikes, profiles_of, teleport_probe, Scratch, ADVANCE, CHARGE,
    HOLD, REPOSITION, RUSH,
};
use crate::rules::rule_name_matches;
use crate::state::{State, Weapon};
use crate::terrain::{gives_cover, Terrain};
use crate::unit::{Ctx, ShootProfile, UnitStatic};
use crate::{CONTACT_IN, IN2M};

/// `AiPlanner.RETREAT_GOAL_IN` ai_planner.gd:11 — a far marker; the band clamp
/// in `resolve` turns it into one move away. From epoch 277 see `fall_back_goal`.
pub const RETREAT_GOAL_IN: f64 = 100.0;
/// Ours: a fall back shorter than this (inches) is a Hold and is not offered.
const FALL_BACK_MIN_IN: f64 = 0.5;
/// `AiPlanner.SAFE_LINE_COVER_BONUS_IN` ai_planner.gd:12 (D22).
pub const SAFE_LINE_COVER_BONUS_IN: f64 = 6.0;
/// `AiPlanner.SAFE_LINE_OPEN_LINE_PENALTY_IN` ai_planner.gd:13 (D22).
pub const SAFE_LINE_OPEN_LINE_PENALTY_IN: f64 = 2.0;
/// `SoloController.FUTILE_CHARGE_EV` solo_controller.gd:1390 — the bar a charge
/// target must clear before it may enter the menu at all.
pub const FUTILE_CHARGE_EV: f64 = 0.2;
/// `SeparationChecker.DEFAULT_BASE_RADIUS_M` — `edge_gap_in`'s per-model fallback.
pub const DEFAULT_BASE_RADIUS_M: f64 = 0.016;
/// The half-inch grid `safe_advance` probes safety on.
pub const SAFE_STEP_IN: f64 = 0.5;
/// How many of the safest points the D22 scoring probes (ai_planner.gd:768).
pub const SAFE_FRONTIER: usize = 8;
/// `second_wave`'s three thresholds.
pub const WAVE_RING_IN: f64 = 3.0;
pub const WAVE_FRIEND_MIN_IN: f64 = 4.0;
pub const WAVE_IDLE_MIN_IN: f64 = 9.0;
/// The support distance a second wave stops at: next round's rush plus 2".
pub const WAVE_SUPPORT_SLACK_IN: f64 = 2.0;

/// One planner candidate, in the PLAIN form `AiPlanner._plain_candidates`
/// (ai_planner.gd:108-116) writes into `trace.menus` — a Vector3 `dest`
/// flattened by `BattleSim._plain_vec3` (:1445) and everything else verbatim.
/// `patient` and `wave` are FLAGS the GDScript only stamps on the candidate that
/// carries them; `wave` carries the REASON string, not a bool.
#[derive(Debug, Clone, Default, Deserialize)]
pub struct Candidate {
    pub unit: String,
    pub kind: i64,
    #[serde(default)]
    pub dest: Option<[f64; 3]>,
    #[serde(default)]
    pub shoot: Option<String>,
    #[serde(default)]
    pub charge: Option<String>,
    #[serde(default)]
    pub patient: bool,
    #[serde(default)]
    pub wave: Option<String>,
}

impl Candidate {
    pub fn new(unit: &str, kind: i64) -> Candidate {
        Candidate { unit: unit.to_string(), kind, ..Candidate::default() }
    }
}

/// The two menu constants a parity test has to be able to MOVE, so that green
/// can be shown to be earned rather than accidental. Every shipping call uses
/// `Tuning::default()`, which is the GDScript's own pair of numbers; the tests
/// perturb one at a time and count the candidates that then stop matching.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Tuning {
    /// `AiPlanner.SAFE_LINE_COVER_BONUS_IN` — 6.0 in the game.
    pub cover_bonus_in: f64,
    /// The p.13 Strider/Flying difficult-terrain exemption inside the charge gate.
    pub honour_no_difficult: bool,
    /// Whether the CALLER wired a charge-legality gate at all. `state[
    /// "charge_illegal"]` is a Callable the arena stamps (solo_controller.gd:
    /// 3002) and `tools/core_selfplay.gd` never does — and both menu sites read
    /// it as `illegal_cb.is_valid() and illegal_cb.call(...)` (ai_planner.gd:
    /// 1024/1308), so a gateless caller offers charges the gate would refuse.
    /// `false` reproduces THAT menu; `true` (the default, and every arena
    /// corpus) keeps the gate. The act corpus records the same bit per
    /// activation as `charge_gate` (act_recorder.gd:73).
    pub charge_gate: bool,
    /// NML-1161 — whether the menu's shoot leg asks the RESOLVE's whole
    /// question. `AiPlanner._best_shoot` (ai_planner.gd:1372-1385) tests
    /// `BattleSim.sees` alone, while `BattleSim.resolve` (:770-773) ANDs it
    /// with `State::los_clear`; on the TABLE that costs nothing, because no real game
    /// ever stamps `state["los_blocked"]` and `State::los_clear` is true for every
    /// pair. In self-play it is the whole defect: `tools/core_selfplay.gd:675`
    /// DOES stamp it, so the menu offers shots the resolve then silently drops,
    /// and a dropped volley leaves a state bit-identical to plain HOLD — which
    /// the eval scores equal and the argmax's first-wins tie-break hands to the
    /// do-nothing. `false` (the default, and every corpus) reproduces the
    /// GDScript menu exactly; `true` makes the two legs ask one question.
    pub shoot_los: bool,
    /// W1 (AUDIT_rulebook_flanks_2026-09-02, top-1) — the ADVANCE+shoot leg of
    /// `AiPlanner.candidates_wide` (ai_planner.gd:1145-1157). Every shoot
    /// target in this menu hangs on HOLD, so the search can only fire by
    /// STANDING STILL; the table added this leg on 16.08. for exactly that
    /// reason ("the policy could fire only by standing still ... it moved and
    /// stopped fighting"), and the engine has always resolved the pair
    /// (`sim.rs:3102` fires a volley for HOLD **and** ADVANCE). `true` offers,
    /// per enemy the unit could shoot AFTER its advance, one ADVANCE at that
    /// enemy's centre carrying the shot. Default OFF, so every recorded corpus
    /// replays with the identical menu.
    pub wide_shoot: bool,
    /// aifix action-space lane (finding 7, C1) — `Knobs::menu_all_targets`: the menu offers ONE HOLD+shoot row (the
    /// max-EV target) and the search never saw the unit on the marker or the half-dead one. With k > 0, up to k
    /// MORE HOLD+shoot rows are appended — one per other visible enemy in range with a positive shot, best EV
    /// first (stable on ties by capture order). Appended last, so an OFF menu is byte-identical and every
    /// recorded candidate keeps its index. 0 = off.
    pub all_targets: usize,
    /// aifix action-space lane (finding 7, C3) — `Knobs::menu_advance_obj_shoot`: `ADVANCE` always heads for the enemy
    /// centre or the safe line, never for the marker, so a unit could not "take the marker and still shoot" (GF p.7:
    /// Advance moves 6" and can shoot after moving). With this on, ONE extra ADVANCE row walks toward the nearest
    /// objective (to its control ring, at most the live advance band) and carries the best shot that stays in range
    /// from where the move ends. Appended last; off = byte-identical.
    pub advance_obj_shoot: bool,
    /// Inventory C02 — `Knobs::fire_in_range_only`: the shoot legs price only the models within each weapon's
    /// range (`sim::reach_rescale`). Off = byte-identical.
    pub reach_only: bool,
    /// Inventory C01 — `Knobs::range_by_base_edge`: the shoot legs measure the target distance base edge
    /// to base edge (`sim::range_gap_in`) instead of centre to centre. Off = byte-identical.
    pub range_edge: bool,
    /// aifix F6 (inventory row M20) — `Knobs::charge_needs_path`: drop a charge target the mover cannot walk to
    /// within the live charge band (`charge_path_blocked`). Off = byte-identical.
    pub charge_needs_path: bool,
}

impl Default for Tuning {
    fn default() -> Self {
        Tuning {
            cover_bonus_in: SAFE_LINE_COVER_BONUS_IN,
            honour_no_difficult: true,
            charge_gate: true,
            shoot_los: false,
            wide_shoot: false,
            all_targets: 0,
            advance_obj_shoot: false,
            reach_only: false,
            range_edge: false,
            charge_needs_path: false,
        }
    }
}

/// `SoloController.forces_hold` solo_controller.gd:6867-6872 — Immobile and
/// Artillery may only Hold (p.13/p.57), so the menu for a carrier ends after
/// its two holds.
pub fn forces_hold(unit_rules: &[String]) -> bool {
    // Exact names (NML-1112): a label that merely starts alike is another rule. No name in the rules maps or the books extends either word, so no recorded unit moves.
    unit_rules.iter().any(|r| rule_name_matches(r, "Immobile") || rule_name_matches(r, "Artillery"))
}

/// `forces_hold` at a rules epoch: from `EPOCH_73_V36` on (rules 3.6) Artillery
/// may move like any unit, so only Immobile still keeps a unit to Hold.
pub fn forces_hold_at(unit_rules: &[String], rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return forces_hold(unit_rules);
    }
    unit_rules.iter().any(|r| rule_name_matches(r, "Immobile"))
}

/// The one hold-only read every planner surface shares — the menu gate, the
/// grid pool (`plan.rs`) and the enemy reply model (`sim.rs`): the unit's names
/// at the epoch its static was built under (`SoloController.forces_hold`).
pub fn holds_only(state: &State, statics: &[UnitStatic], u: usize) -> bool {
    let epoch = statics.get(state.roster.profile[u]).map_or(0, |s| s.rules_epoch);
    forces_hold_at(&state.profile(u).special_rules, epoch)
}

/// Rules 3.6 (SHO-16) — `unit_rule_active(.., "Cumbersome")` from
/// `EPOCH_73_V36` on: such a unit may only Hold or Advance, and fires no volley
/// after moving. Read off the static's own build epoch, like `holds_only`.
pub(crate) fn cumbersome_at(state: &State, statics: &[UnitStatic], u: usize) -> bool {
    match statics.get(state.roster.profile[u]) {
        Some(s) => s.cumbersome && rule_on(s.rules_epoch, EPOCH_73_V36),
        None => false,
    }
}

/// `AiArchetype.max_range_inches` ai_archetype.gd:60-64 over `_range`
/// (:69-75), which reads `range_value` — the very number
/// `BattleSim._unit_profile` (:1466) writes as the profile weapon's `range`.
/// A unit whose source is not an OPR unit has no weapons in its profile either,
/// so the `w = []` guard of the original `safe_advance` needs no
/// separate port.
pub fn max_range_inches(weapons: &[Weapon]) -> i64 {
    let mut best = 0i64;
    for w in weapons {
        best = best.max(w.range as i64);
    }
    best
}

/// `AiPlanner._enemy_keys` ai_planner.gd:1217-1224 — living units of the other
/// side, in the state's own iteration (capture) order.
pub fn enemy_keys(state: &State, i: usize) -> Vec<usize> {
    let player = state.player[i];
    (0..state.units()).filter(|&k| state.player[k] != player && state.on_field(i) && state.on_field(k)).collect()
}

/// `AiPlanner._below_half` ai_planner.gd:1203-1206 — v0: model count against the
/// snapshot's POSITION SLOTS, deliberately conservative.
fn below_half(state: &State, i: usize) -> bool {
    state.alive[i] * 2 <= state.positions[i].len() as i64
}

/// `AiPlanner._gap_m` ai_planner.gd:790-796 — smallest model-to-model distance
/// (metres) after shifting `a` by `offset`. `minf` is an f64 min over f32 lengths.
fn gap_m(a: &[[f64; 3]], offset: V3, b: &[[f64; 3]]) -> f64 {
    let mut best = f64::INFINITY;
    for pa in a {
        let pa = geom::add(geom::to_f32(*pa), offset);
        for pb in b {
            let d = geom::length(geom::sub(pa, geom::to_f32(*pb))) as f64;
            if d < best {
                best = d;
            }
        }
    }
    best
}

/// `AiPlanner._best_shoot` ai_planner.gd:1227-1243 — best-EV visible target.
/// `best_ev` starts at 0.0 and the comparison is strict, so a pairing worth
/// exactly nothing never becomes the pick.
///
/// `shoot_los` (NML-1161) adds the resolve's second half, `State::los_clear`,
/// so the menu cannot offer a target the resolve will refuse. See
/// `Tuning::shoot_los` for why the GDScript needs no such switch and the
///
/// The EV arms price the LIVE unit (families 2-4 of the blindness report,
/// 15.09.): the root choice ctx is built through `ctx_live`, so a live
/// utility-buff knob, combat grant or Shielded-family defense grant on
/// EITHER side is priced, not stamped over. `rules_epoch` rides
/// `CURRENT_RULES_EPOCH` at every shipping caller — the EV is not replayed
/// by recorded games, and a captured state's ledger is always empty
/// (`State::buffs` is deliberately not serialised), so the fold is a no-op
/// on every corpus and no frozen gate is needed.
/// Wave 6 (`lead/menutargets`): `qualify` filters the enemy loop BEFORE the
/// sight gate — the table's holder qualifier. Shipping callers pass `None`,
/// which keeps the loop byte-exact.
pub fn best_shoot(
    state: &State,
    statics: &[UnitStatic],
    i: usize,
    sc: &mut Scratch,
    tuning: Tuning,
    rules_epoch: u32,
    qualify: Option<&dyn Fn(usize) -> bool>,
) -> Option<usize> {
    let us = &statics[state.roster.profile[i]];
    let mut best = None;
    let mut best_ev = 0.0f64;
    for e in enemy_keys(state, i) {
        if let Some(q) = qualify {
            if !q(e) {
                continue;
            }
        }
        if !offers_shot(state, us, i, e, tuning) {
            continue;
        }
        let ut = &statics[state.roster.profile[e]];
        let d = if tuning.range_edge {
            crate::sim::range_gap_in(state, &state.positions[i], i, e)
        } else {
            geom::dist_in(&state.positions[i], &state.positions[e])
        };
        profiles_of(us, state.alive[i], d, sc);
        if tuning.reach_only {
            crate::sim::reach_rescale(us, state.alive[i], &state.positions[i], &state.positions[e], 0.0, sc);
        }
        let mut att = ctx_live(ctx_of(us, state, i), statics, state, i, false, rules_epoch);
        att.unstoppable_mark |= rule_on(rules_epoch, crate::acts::EPOCH_193_UNSTOPPABLE_RANGE_CUTS) && crate::mods::granted_vs_shooting(state, e, "Unstoppable");
        // HOLD+shoot leg: the shot follows a Hold (SHO-06e reads `held` for the Artillery +1).
        att.held = true;
        att.target_closest = warbound_target(state, us, i, e, sc);
        let def = ctx_live(ctx_of(ut, state, e), statics, state, e, false, rules_epoch);
        let ev = shoot_ev(&us.shoot, &sc.keep, &sc.attacks, &att, &def, d);
        if ev > best_ev {
            best_ev = ev;
            best = Some(e);
        }
    }
    best
}

/// Is enemy `e` a shot the menu may offer unit `i`: the recorded sight row (plus the resolve's own matrix under
/// `Tuning::shoot_los`) and, for a Regiments block, a model with it in its front arc (AoF: Regiments Advanced Rules v3.6.1,
/// Who Can Shoot), read like the sight where the unit stands now. The arc follows the unit's own epoch, as `holds_only`.
fn offers_shot(state: &State, us: &UnitStatic, i: usize, e: usize, tuning: Tuning) -> bool {
    state.sees_idx(i, e) && (!tuning.shoot_los || state.los_clear(i, e)) && crate::regiment::front_arc_open(state, i, e, us.rules_epoch)
}

fn warbound_target(s: &State, us: &UnitStatic, i: usize, e: usize, sc: &Scratch) -> bool {
    if !sc.keep.iter().any(|&k| us.shoot[k].shred_aura) { return false; }
    let range = sc.keep.iter().map(|&k| us.shoot[k].range as f64).fold(0.0, f64::max);
    crate::sim::closest_valid_target(s, i, e, us.rules_epoch,
        |t| crate::sim::valid_shot_target(s, i, t, range, us.rules_epoch))
}

/// Every visible enemy `best_shoot` would accept (same gates, same strict `ev > 0` bar), best EV first, stable on
/// ties by capture order — the all-targets leg's source (`Tuning::all_targets`).
pub fn ranked_shoots(
    state: &State,
    statics: &[UnitStatic],
    i: usize,
    sc: &mut Scratch,
    tuning: Tuning,
    rules_epoch: u32,
) -> Vec<usize> {
    let us = &statics[state.roster.profile[i]];
    let mut rows: Vec<(usize, f64)> = Vec::new();
    for e in enemy_keys(state, i) {
        if !offers_shot(state, us, i, e, tuning) {
            continue;
        }
        let ut = &statics[state.roster.profile[e]];
        let d = if tuning.range_edge {
            crate::sim::range_gap_in(state, &state.positions[i], i, e)
        } else {
            geom::dist_in(&state.positions[i], &state.positions[e])
        };
        profiles_of(us, state.alive[i], d, sc);
        if tuning.reach_only {
            crate::sim::reach_rescale(us, state.alive[i], &state.positions[i], &state.positions[e], 0.0, sc);
        }
        let mut att = ctx_live(ctx_of(us, state, i), statics, state, i, false, rules_epoch);
        att.unstoppable_mark |= rule_on(rules_epoch, crate::acts::EPOCH_193_UNSTOPPABLE_RANGE_CUTS) && crate::mods::granted_vs_shooting(state, e, "Unstoppable");
        // HOLD+shoot leg: the shot follows a Hold (SHO-06e reads `held` for the Artillery +1).
        att.held = true;
        att.target_closest = warbound_target(state, us, i, e, sc);
        let def = ctx_live(ctx_of(ut, state, e), statics, state, e, false, rules_epoch);
        let ev = shoot_ev(&us.shoot, &sc.keep, &sc.attacks, &att, &def, d);
        if ev > 0.0 {
            rows.push((e, ev));
        }
    }
    rows.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    rows.into_iter().map(|r| r.0).collect()
}

/// The extra HOLD+shoot rows of `Tuning::all_targets`: the ranked targets minus the ones the menu already carries
/// as a HOLD+shoot row, capped at `all_targets`.
fn all_target_rows(
    state: &State, statics: &[UnitStatic], unit: usize, sc: &mut Scratch, tuning: Tuning, out: &[Candidate],
) -> Vec<Candidate> {
    if tuning.all_targets == 0 {
        return Vec::new();
    }
    let key = state.key(unit);
    let have = |e: usize| out.iter().any(|c| c.kind == HOLD && c.shoot.as_deref() == Some(state.key(e)));
    ranked_shoots(state, statics, unit, sc, tuning, CURRENT_RULES_EPOCH)
        .into_iter()
        .filter(|&e| !have(e))
        .take(tuning.all_targets)
        .map(|e| {
            let mut c = Candidate::new(key, HOLD);
            c.shoot = Some(state.key(e).to_string());
            c
        })
        .collect()
}

/// The ring the walk toward a marker stops at, inches from its centre (inside the 3" control ring).
const OBJ_STOP_IN: f64 = 2.0;

/// `Tuning::advance_obj_shoot`: ONE ADVANCE row toward the nearest objective with a shot. The unit's models are
/// displaced by the straight step (at most the live advance band, stopping `OBJ_STOP_IN` from the marker); the
/// best target by `shoot_ev` from the displaced models (same sight gates and `ev > 0` bar as `best_shoot`) rides
/// the row. No target in range after the move = no row (RUSH already covers walking without a shot).
/// The shoot leg's enemy pick, scored from an arbitrary `moved` formation: the best enemy key whose
/// `shoot_ev` is highest under the HOLD-shoot gates (`State::sees`, plus `State::los_clear` under
/// `Tuning::shoot_los`). `advance_objective_shoot` calls it with its post-advance `moved`; the grid
/// knob (step 9) will call it with a candidate cell's formation. Pure extraction — no behaviour change.
pub(crate) fn best_shoot_from(
    state: &State, statics: &[UnitStatic], unit: usize, moved: &[[f64; 3]], sc: &mut Scratch, tuning: Tuning,
) -> Option<usize> {
    let us = &statics[state.roster.profile[unit]];
    let (mut best, mut best_ev) = (None, 0.0f64);
    let after = us.shoot.iter().any(|p| p.shred_aura).then(|| {
        let mut next = state.clone();
        next.positions[unit] = moved.to_vec();
        next
    });
    for e in enemy_keys(state, unit) {
        if !offers_shot(state, us, unit, e, tuning) {
            continue;
        }
        let d = if tuning.range_edge {
            crate::sim::range_gap_in(state, moved, unit, e)
        } else {
            geom::dist_in(moved, &state.positions[e])
        };
        profiles_of(us, state.alive[unit], d, sc);
        if tuning.reach_only {
            crate::sim::reach_rescale(us, state.alive[unit], moved, &state.positions[e], 0.0, sc);
        }
        let mut att = ctx_live(ctx_of(us, state, unit), statics, state, unit, false, CURRENT_RULES_EPOCH);
        if let Some(s) = &after { att.target_closest = warbound_target(s, us, unit, e, sc); }
        let def = ctx_live(
            ctx_of(&statics[state.roster.profile[e]], state, e), statics, state, e, false, CURRENT_RULES_EPOCH,
        );
        let ev = shoot_ev(&us.shoot, &sc.keep, &sc.attacks, &att, &def, d);
        if ev > best_ev {
            best_ev = ev;
            best = Some(e);
        }
    }
    best
}

fn advance_objective_shoot(
    state: &State, statics: &[UnitStatic], unit: usize, sc: &mut Scratch, tuning: Tuning,
) -> Option<Candidate> {
    if !tuning.advance_obj_shoot || state.positions[unit].is_empty() {
        return None;
    }
    let ps = &state.positions[unit];
    let n = ps.len() as f64;
    let (cx, cz) = (ps.iter().map(|p| p[0]).sum::<f64>() / n, ps.iter().map(|p| p[2]).sum::<f64>() / n);
    let obj = state.objectives.iter().min_by(|a, b| {
        let da = (a.pos[0] - cx).hypot(a.pos[2] - cz);
        let db = (b.pos[0] - cx).hypot(b.pos[2] - cz);
        da.partial_cmp(&db).unwrap_or(std::cmp::Ordering::Equal)
    })?;
    let (dx, dz) = (obj.pos[0] - cx, obj.pos[2] - cz);
    let dist_in = dx.hypot(dz) / IN2M;
    let advance_in = crate::sim::estimated_advance_in(statics, state, unit);
    let step_in = advance_in.min(dist_in - OBJ_STOP_IN);
    if step_in < 0.5 {
        return None;
    }
    let k = step_in * IN2M / dx.hypot(dz);
    let moved: Vec<[f64; 3]> = ps.iter().map(|p| [p[0] + dx * k, p[1], p[2] + dz * k]).collect();
    let e = best_shoot_from(state, statics, unit, &moved, sc, tuning)?;
    let mut c = Candidate::new(state.key(unit), ADVANCE);
    c.dest = Some([cx + dx * k, ps[0][1], cz + dz * k]);
    c.shoot = Some(state.key(e).to_string());
    Some(c)
}

/// W1 — `AiPlanner.candidates_wide`'s ADVANCE+shoot leg (ai_planner.gd:
/// 1145-1157), the one action this menu has never been able to express: every
/// shoot target hangs on HOLD, so a search that wants to fire has to stand
/// still. The table added this leg on 16.08. after measuring the cost (the
/// clone stood still in 3.5 % of activations, rushed in 85 %, and its
/// clone-vs-clone games ended with a median 62 survivors against tree-vs-tree's
/// 54 — "it moved and stopped fighting"), and `sim::resolve` has always fired
/// the volley for ADVANCE as well as HOLD (`sim.rs:3102`).
///
/// Which enemies come back: those the HOLD-shoot leg's own two gates accept —
/// `State::sees`, plus `State::los_clear` under `Tuning::shoot_los` — scored
/// from the POST-ADVANCE distance instead of the standing one. The GDScript
/// gate is `_can_shoot_at(su, tu, max(gap - advance_in, 0))` (ai_planner.gd:
/// 1154-1155): the OPTIMISTIC gap, closing straight in at the full band, worst
/// case on purpose so the menu never deletes a shot the move could have set up.
/// `best_shoot`'s own bar (`shoot_ev > 0`, strict) is the bar here, so a target
/// out of every barrel's reach after the move scores 0 and never enters.
///
/// Sight is NOT re-probed at the destination: `sees`/`los_pairs` are recorded
/// per unit PAIR, not per point, so the post-advance answer does not exist in
/// the state. The estimated Advance includes grants and any model penalty
/// on the next move (`sim::estimated_advance_in`). The GDScript adds
/// `max_activation_advance_bonus_in` (Bounding/Quick/Teleport) on
/// top, which this crate does not model at all; the effect is a slightly
/// TIGHTER gate than the table's, i.e. this never offers a shot the GDScript
/// would refuse.
///
/// Capture order, first-wins, one entry per enemy — the same iteration every
/// other leg of this menu uses.
///
/// The root ctx prices through `ctx_live` like every other EV arm (families
/// 2-4 of the blindness report): the imagined part of this leg is the
/// post-advance DISTANCE only — the unit ctx is the root state's, ledger
/// included.
pub fn advance_shoots(
    state: &State,
    statics: &[UnitStatic],
    i: usize,
    sc: &mut Scratch,
    tuning: Tuning,
    rules_epoch: u32,
) -> Vec<usize> {
    let us = &statics[state.roster.profile[i]];
    let advance_in = crate::sim::estimated_advance_in(statics, state, i);
    let mut out = Vec::new();
    for e in enemy_keys(state, i) {
        if !offers_shot(state, us, i, e, tuning) {
            continue;
        }
        let gap = if tuning.range_edge {
            crate::sim::range_gap_in(state, &state.positions[i], i, e)
        } else {
            geom::dist_in(&state.positions[i], &state.positions[e])
        };
        let d = (gap - advance_in).max(0.0);
        profiles_of(us, state.alive[i], d, sc);
        let mut att = ctx_live(ctx_of(us, state, i), statics, state, i, false, rules_epoch);
        att.unstoppable_mark |= rule_on(rules_epoch, crate::acts::EPOCH_193_UNSTOPPABLE_RANGE_CUTS) && crate::mods::granted_vs_shooting(state, e, "Unstoppable");
        let def = ctx_live(
            ctx_of(&statics[state.roster.profile[e]], state, e),
            statics, state, e, false, rules_epoch,
        );
        if shoot_ev(&us.shoot, &sc.keep, &sc.attacks, &att, &def, d) > 0.0 {
            out.push(e);
        }
    }
    out
}

/// `AiEv.charge_score` ai_ev.gd:537-553 — the charge matchup tie-break: wounds
/// we deal (thinned first-order by the defender's Counter strike-first) minus
/// the wounds their strike-back deals, risk-weighted by our Fearless and Banner.
///
/// Rules 3.6 (`EPOCH_73_V36`): `AiEv.charge_score` (ai_ev.gd:1107) reads
/// `them["counter_strikes_first"]`, stamped by `SoloController.
/// counter_strikes_first` (solo_controller.gd:8921): only a defender that will
/// actually strike back Counters first. Below the wave the old unconditional
/// read stays. The GDScript passes a dictionary; this twin keeps the flat
/// argument list, hence the count allow.
#[allow(clippy::too_many_arguments)]
pub(crate) fn charge_score(
    ours: &[ShootProfile],
    our_attacks: &[i64],
    us: &Ctx,
    theirs: &[ShootProfile],
    their_attacks: &[i64],
    them: &Ctx,
    charge_from_in: f64,
    rules_epoch: u32,
    counter_strikes_first: bool,
) -> f64 {
    let mut dealt = melee_ev(ours, our_attacks, us, them, true, charge_from_in);
    let mut counter_first = 0.0f64;
    if rules_epoch < EPOCH_73_V36 || counter_strikes_first {
        for (k, p) in theirs.iter().enumerate() {
            if p.range <= 0 && p.counter {
                counter_first += profile_ev(p, their_attacks[k], them, us, 0.0, false);
            }
        }
    }
    let pool = (us.models as f64 * us.tough.max(1) as f64).max(1.0);
    dealt *= (1.0 - counter_first / pool).clamp(0.0, 1.0);
    let taken = melee_ev(theirs, their_attacks, them, us, false, 0.0);
    let mut risk_weight = if us.fearless { 0.5 } else { 1.0 };
    // `EPOCH_75_TABLE_FIXES` (`AiEv.charge_score`): the estimate's family share includes the Valiant
    // part, which drops inside the 6" charge band; a negative distance is unknown and keeps it.
    let mut morale_bonus = us.morale_bonus;
    if rule_on(rules_epoch, EPOCH_75_TABLE_FIXES) && charge_from_in >= 0.0
        && crate::unit::valiant_inside_band(true, None, Some(charge_from_in)) {
        morale_bonus -= us.valiant_bonus.min(morale_bonus);
    }
    risk_weight *= (1.0 - morale_bonus as f64 * SIX_P).max(0.0);
    dealt - taken * risk_weight
}

/// What each living Hero joined to `i` strikes a charge's target with: his index, profiles and attacks. From `PENDING_EPOCH_CHARGE_COUNT`
/// in Grimdark Future, Age of Fantasy and AoF: Regiments the choice of a charge counts him beside his squad (Core Rules v3.6.1 p. 2, Hero;
/// Regiments Advanced Rules v3.6.1, Hero and Who Can Strike: in the front row, or beside the block as one model).
fn hero_strikes(state: &State, statics: &[UnitStatic], i: usize, sc: &mut Scratch, rules_epoch: u32) -> Vec<(usize, Vec<ShootProfile>, Vec<i64>)> {
    let strikes_along = crate::model_allowance::by_member(state, i, rules_epoch) || crate::regiment::block(state, i).is_some();
    if !rule_on(rules_epoch, crate::acts::PENDING_EPOCH_CHARGE_COUNT) || !strikes_along { return Vec::new(); }
    let mut own = |h: usize| {
        let us = &statics[state.roster.profile[h]];
        expected_strikes(us, state, h, rules_epoch, sc);
        let (profiles, attacks) = crate::sim::ev_melee_set(&us.melee, &sc.attacks, &state.limited_used[h], rules_epoch);
        (h, profiles.to_vec(), attacks.to_vec())
    };
    state.attached[i].iter().filter(|&&h| state.alive[h] > 0).map(|&h| own(h)).filter(|o| !o.1.is_empty()).collect()
}

/// The wounds those Heroes add to a charge at `them`.
fn hero_ev(state: &State, statics: &[UnitStatic], heroes: &[(usize, Vec<ShootProfile>, Vec<i64>)], them: &Ctx, from_in: f64, rules_epoch: u32) -> f64 {
    heroes.iter().map(|(h, profiles, attacks)| {
        let us = ctx_live(ctx_of(&statics[state.roster.profile[*h]], state, *h), statics, state, *h, true, rules_epoch);
        melee_ev(profiles, attacks, &us, them, true, from_in)
    }).sum()
}

/// `SoloController.counter_strikes_first` (solo_controller.gd:8921) — the policy
/// `AiEv.charge_score` (ai_ev.gd:1107) reads. From `EPOCH_73_V36` a defender
/// Counters first only when it is not Fatigued/Shaken and has a usable melee
/// weapon; a Counter profile whose entry opts out of the strike-first slot
/// (`strikes_first: false`) does not thin our charge either. Below the wave the
/// old unconditional read stays, so the caller's epoch gate alone decides.
pub(crate) fn counter_strikes_first(
    state: &State,
    e: usize,
    theirs: &[ShootProfile],
    rules_epoch: u32,
) -> bool {
    if rules_epoch < EPOCH_73_V36 {
        return true;
    }
    if state.fatigued[e] || state.shaken[e] || theirs.is_empty() {
        return false;
    }
    theirs.iter().all(|p| !p.counter || p.counter_strikes_first.unwrap_or(true))
}

/// `best_charge` — best hurtable melee target
/// by `charge_score`, with the controller's charge-legality gate and the futile
/// bar applied first.
///
/// NML-1073 S1d: the gate's `gap_in` is the RAW base-edge gap, clamped at 0 and
/// nothing subtracted — exactly what the TABLE's own charge re-gate passes
/// (`charge_illegal_why` -> `nearest_melee_gap_in`, solo_controller.gd:1406 /
/// :8042). S1b took `CHARGE_CONTACT_MARGIN_IN` off here, which widened the
/// menu's band by 0.25" against the body's and shifted the 6" difficult-cap
/// verdict inside the (5.75", 6.25"] window. The GDScript dropped that
/// subtraction at both menu sites (ai_planner.gd:1029-1030, :1303-1304); this
/// twin follows it.
///
/// The charge EV prices the LIVE root ctx like every other arm (families
/// 2-4 of the blindness report) — a granted Furious, Shielded-family
/// defense or utility-buff knob on either side moves the score.
///
/// Wave 6 (`lead/menutargets`): `qualify` filters the enemy loop BEFORE the
/// legality gate — the table's holder qualifier. Shipping callers pass
/// `None`, which keeps the loop byte-exact.
pub fn best_charge(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    i: usize,
    sc: &mut Scratch,
    tuning: Tuning,
    rules_epoch: u32,
    qualify: Option<&dyn Fn(usize) -> bool>,
) -> Option<usize> {
    let us_static = &statics[state.roster.profile[i]];
    let heroes = hero_strikes(state, statics, i, sc, rules_epoch);
    if us_static.melee.is_empty() && heroes.is_empty() {
        return None;
    }
    expected_strikes(us_static, state, i, rules_epoch, sc);
    let our_sc_attacks = sc.attacks.clone();
    // MEL-02e: a Limited profile the unit already spent brings no strikes, so the charge
    // estimate skips it from `EPOCH_73_V36` (the table's `filter_limited`). Nothing left to
    // strike with means no charge to price, exactly like an empty melee set above.
    let (our_profiles, our_attacks) =
        crate::sim::ev_melee_set(&us_static.melee, &our_sc_attacks, &state.limited_used[i], rules_epoch);
    if our_profiles.is_empty() && heroes.is_empty() {
        return None;
    }
    // EV_VOCAB_2026-09-15 §4: a live Dangerous Terrain debuff prices the
    // dice/6 expectation of its own movement into the charge — the loss is
    // per-unit constant, so it rides BOTH the futile bar and the score.
    let (_, danger_loss) = crate::sim::terrain_debuff_folds(statics, state, i);
    let centre_us = geom::centre(&state.positions[i]);
    let path_ix = tuning.charge_needs_path.then(|| crate::sim::walled_reach_index_for_state(state, terrain, rules_epoch)).flatten();
    let mut best = None;
    let mut best_score = f64::NEG_INFINITY;
    for e in enemy_keys(state, i) {
        if let Some(q) = qualify {
            if !q(e) {
                continue;
            }
        }
        // The recording determines the physical gap even when the scoring policy is pinned.
        let gap_in = crate::sim::unit_gap_in(state, i, e, state.command_epoch).max(0.0);
        let centre_them = geom::centre(&state.positions[e]);
        if tuning.charge_gate
            && crate::gate::charge_illegal_tuned(
                state,
                statics,
                terrain,
                i,
                e,
                gap_in,
                Some(centre_us),
                Some(centre_them),
                tuning.honour_no_difficult,
            )
        {
            continue;
        }
        if path_ix.as_ref().is_some_and(|ix| charge_paths_blocked(state, terrain, statics, ix, i, e)) {
            continue;
        }
        let ut = &statics[state.roster.profile[e]];
        let us = ctx_live(ctx_of(us_static, state, i), statics, state, i, true, rules_epoch);
        let them = ctx_live(ctx_of(ut, state, e), statics, state, e, true, rules_epoch);
        // D-GATE6: the charge is priced at the pre-charge edge gap from `EPOCH_73_V36`.
        let charge_from_in = charge_estimate_gap_in(rules_epoch, || gap_in);
        let beside = hero_ev(state, statics, &heroes, &them, charge_from_in, rules_epoch);
        let raw = melee_ev(&our_profiles, &our_attacks, &us, &them, true, charge_from_in) + beside;
        if raw - danger_loss < FUTILE_CHARGE_EV {
            continue;
        }
        expected_strikes(ut, state, e, rules_epoch, sc);
        let (their_profiles, their_attacks) =
            crate::sim::ev_melee_set(&ut.melee, &sc.attacks, &state.limited_used[e], rules_epoch);
        let counter_strikes_first = counter_strikes_first(state, e, &their_profiles, rules_epoch);
        let s = charge_score(
            &our_profiles,
            &our_attacks,
            &us,
            &their_profiles,
            &their_attacks,
            &them,
            charge_from_in,
            rules_epoch,
            counter_strikes_first,
        ) + beside - danger_loss;
        if s > best_score {
            best_score = s;
            best = Some(e);
        }
    }
    best
}

/// `charge_path_blocked` for the whole unit: one member with a path of his own is enough (`model_allowance::members`).
fn charge_paths_blocked(state: &State, terrain: &Terrain, statics: &[UnitStatic], ix: &crate::mv::reach::ReachIndex, i: usize, e: usize) -> bool {
    let epoch = statics.get(state.roster.profile[i]).map_or(0, |s| s.rules_epoch);
    let members = crate::model_allowance::members(state, i, epoch);
    // A group path omits which model has the shorter allowance. Ask the contact planner on the live board.
    if crate::model_allowance::varies(state, i, state.command_epoch) {
        return !charge_executes_at(state, terrain, statics, i, e, state.command_epoch);
    }
    // The disc index cannot pick the closest pair or the contact point of a turned oval.
    if rule_on(state.command_epoch, crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE)
        && members.iter().chain([&e]).any(|&u| matches!(state.base_shape(u), geom::BaseShape::Oval { .. }))
    {
        return !charge_executes_at(state, terrain, statics, i, e, state.command_epoch);
    }
    members.into_iter().all(|m| charge_path_blocked(state, terrain, statics, ix, m, e))
}

/// aifix F6 (inventory row M20, p.9 "a clear path to reach it") — true when the mover cannot walk to `e` within the
/// live charge band. The question goes to the tier-2 reach index the rollouts already use: from the nearest model
/// pair, a route to the target model's CENTRE may spend the charge band plus the two base radii (the last stretch of
/// that route is the contact itself), around Container cells, the board's ruin walls (MEL-PAR-F8) and the units in
/// the way (`foe` = the victim's group, no obstacle). Lenient by construction: it asks one model, with the whole unit's largest radius as clearance.
fn charge_path_blocked(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    ix: &crate::mv::reach::ReachIndex,
    i: usize,
    e: usize,
) -> bool {
    let model_r = |u: usize, k: usize| state.radii[u].get(k).copied().unwrap_or(DEFAULT_BASE_RADIUS_M);
    let mut best = (f64::INFINITY, 0usize, 0usize);
    for (a, pa) in state.positions[i].iter().enumerate() {
        for (b, pb) in state.positions[e].iter().enumerate() {
            let gap = ((pa[0] - pb[0]).hypot(pa[2] - pb[2])) - model_r(i, a) - model_r(e, b);
            if gap < best.0 {
                best = (gap, a, b);
            }
        }
    }
    if !best.0.is_finite() {
        return false;
    }
    let (_, a, b) = best;
    let group = |u: usize| {
        let mut m = crate::mv::reach::owner_bit(u);
        for h in state.attached[u].iter() {
            m |= crate::mv::reach::owner_bit(*h);
        }
        m
    };
    let mut mover = group(i);
    if let Some(host) = state.attached_to[i] {
        mover |= crate::mv::reach::owner_bit(host);
    }
    let r_mover_in = state.radii[i].iter().copied().fold(DEFAULT_BASE_RADIUS_M, f64::max) / IN2M;
    let radius = r_mover_in + crate::mv::CLEARANCE_EPS_IN;
    let start = terrain.to_inch(geom::to_f32(state.positions[i][a]));
    let centre = terrain.to_inch(geom::to_f32(state.positions[e][b]));
    // The victim's body is an obstacle at its own radius, so the route ends at the CONTACT point: on the line to the
    // mover, one victim radius + the mover's clearance (+ a hair) out from the victim model's centre.
    let stand_off = model_r(e, b) / IN2M + radius + 0.05;
    let (dx, dy) = ((start[0] - centre[0]) as f64, (start[1] - centre[1]) as f64);
    let d = dx.hypot(dy);
    if d <= stand_off {
        return false;
    }
    let target = [(centre[0] as f64 + dx / d * stand_off) as f32, (centre[1] as f64 + dy / d * stand_off) as f32];
    let q = crate::mv::reach::ReachQuery {
        start,
        target,
        radius,
        band: crate::gate::own_charge_in(state, statics, Some(terrain), i, e),
        cap_in: 0.0,
        mover,
        foe: group(e),
    };
    !ix.query_memo(&q).reachable
}

/// G4-C2 (c) — can the core's own move port execute this charge? The table's declaration probe re-gates a charge whose
/// formation still ends short of the engage ring to a Rush (`charge_path_probe`); `charge_reaches_contact` is that
/// verdict on the port. Rules 3.6 (`EPOCH_73_V36`, the RECORDING's epoch like `forces_hold`); below it, or without a
/// board, the pick stands as before.
fn charge_executes(state: &State, terrain: &Terrain, statics: &[UnitStatic], i: usize, e: usize) -> bool {
    let epoch = statics.get(state.roster.profile[i]).map_or(0, |s| s.rules_epoch);
    charge_executes_at(state, terrain, statics, i, e, epoch)
}

pub(crate) fn charge_executes_at(
    state: &State, terrain: &Terrain, statics: &[UnitStatic], i: usize, e: usize, epoch: u32,
) -> bool {
    if !rule_on(epoch, EPOCH_73_V36) || !terrain.is_valid() {
        return true;
    }
    let band = crate::gate::planned_charge(state, statics, Some(terrain), i, e, epoch);
    crate::mv::step::MoveRules { rules_epoch: epoch }.charge_reaches_contact(state, terrain, i, e, band, true)
}

/// NML-1157 — the nearest enemy this unit could actually REACH: the smallest
/// base-edge gap among the targets the charge gate and the futile bar both
/// accept. `best_charge` answers "who is the best matchup"; with one candidate
/// per unit that is the only question the search ever gets asked, and the
/// answer is a far hero. This answers "who is standing in front of me", and
/// `candidates_tuned` carries BOTH so there is a target decision to make.
///
/// The gate runs unconditionally here, not under `Tuning::charge_gate`: this
/// candidate is new, so it has no gateless GDScript to reproduce, and without
/// the gate "reachable" would not mean anything — `charge_illegal_tuned`
/// (`gate.rs:47`) is what carries the rush band, Melee Shrouding and the p.11
/// difficult corridor.
///
/// The futile bar prices the LIVE root ctx like every other arm (families
/// 2-4 of the blindness report).
pub fn nearest_chargeable(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    i: usize,
    sc: &mut Scratch,
    tuning: Tuning,
    rules_epoch: u32,
) -> Option<usize> {
    let us_static = &statics[state.roster.profile[i]];
    let heroes = hero_strikes(state, statics, i, sc, rules_epoch);
    if us_static.melee.is_empty() && heroes.is_empty() {
        return None;
    }
    expected_strikes(us_static, state, i, rules_epoch, sc);
    let our_attacks = sc.attacks.clone();
    let us = ctx_live(ctx_of(us_static, state, i), statics, state, i, true, rules_epoch);
    let path_ix = tuning.charge_needs_path.then(|| crate::sim::walled_reach_index_for_state(state, terrain, rules_epoch)).flatten();
    let mut best = None;
    let mut best_gap = f64::INFINITY;
    for e in enemy_keys(state, i) {
        let gap_in = crate::sim::unit_gap_in(state, i, e, rules_epoch).max(0.0);
        if gap_in >= best_gap {
            continue;
        }
        if crate::gate::charge_illegal_tuned(
            state,
            statics,
            terrain,
            i,
            e,
            gap_in,
            None,
            None,
            tuning.honour_no_difficult,
        ) {
            continue;
        }
        if path_ix.as_ref().is_some_and(|ix| charge_paths_blocked(state, terrain, statics, ix, i, e)) {
            continue;
        }
        let them = ctx_live(
            ctx_of(&statics[state.roster.profile[e]], state, e),
            statics, state, e, true, rules_epoch,
        );
        let charge_from_in = charge_estimate_gap_in(rules_epoch, || gap_in);
        if melee_ev(&us_static.melee, &our_attacks, &us, &them, true, charge_from_in)
            + hero_ev(state, statics, &heroes, &them, charge_from_in, rules_epoch) < FUTILE_CHARGE_EV {
            continue;
        }
        best_gap = gap_in;
        best = Some(e);
    }
    best
}

/// `AiPlanner._nearest_enemy` ai_planner.gd:1285-1294.
pub fn nearest_enemy(state: &State, i: usize) -> Option<usize> {
    let mut best = None;
    let mut best_d = f64::INFINITY;
    for e in enemy_keys(state, i) {
        let d = geom::dist_in(&state.positions[i], &state.positions[e]);
        if d < best_d {
            best_d = d;
            best = Some(e);
        }
    }
    best
}

/// One enemy's threat footprint inside `safe_advance`.
struct Threat<'a> {
    positions: &'a [[f64; 3]],
    reach: f64,
}

/// `safe_advance` — the PATIENT advance:
/// toward the nearest objective, stopped at the strongest safety still
/// available (tier 1: outside every gun's reach; tier 2: outside every charge
/// reach). Returns the frontier's best destination (first wins on ties by
/// frontier order); empty when even charge safety is
/// already lost or there is nothing to walk toward.
pub fn safe_advances(state: &State, terrain: &Terrain, i: usize, tuning: Tuning) -> Vec<Candidate> {
    safe_advances_at(state, terrain, i, tuning, EPOCH_72_PLAYTEST_RULES)
}

/// `safe_advances` as the game at `rules_epoch` reads the board: the open-fire-line probe (and so the patience
/// of the advance) follows the same rules-3.6 reading every other sight seam takes.
pub fn safe_advances_at(
    state: &State,
    terrain: &Terrain,
    i: usize,
    tuning: Tuning,
    rules_epoch: u32,
) -> Vec<Candidate> {
    let dests = crate::safe_memo::run(state, terrain, i, tuning, rules_epoch, || {
        safe_advances_fresh_at(state, terrain, i, tuning, rules_epoch)
            .iter()
            .filter_map(|c| c.dest)
            .collect()
    });
    dests.into_iter().map(|d| advance_candidate(state, i, d)).collect()
}

fn advance_candidate(state: &State, i: usize, dest: [f64; 3]) -> Candidate {
    let mut c = Candidate::new(state.key(i), ADVANCE);
    c.dest = Some(dest);
    c.patient = true;
    c
}

/// The pre-3.6 reading for the safe-advance memo's own tests (no shipping caller: `candidates_tuned` asks
/// `safe_advances_at` with the acting unit's epoch, and the memo's `run` goes through it).
#[cfg(test)]
pub(crate) fn safe_advances_fresh(state: &State, terrain: &Terrain, i: usize, tuning: Tuning) -> Vec<Candidate> {
    safe_advances_fresh_at(state, terrain, i, tuning, EPOCH_72_PLAYTEST_RULES)
}

pub(crate) fn safe_advances_fresh_at(
    state: &State,
    terrain: &Terrain,
    i: usize,
    tuning: Tuning,
    rules_epoch: u32,
) -> Vec<Candidate> {
    let centre = geom::centre(&state.positions[i]);
    let mut best_d = f64::INFINITY;
    let mut goal: V3 = [0.0, 0.0, 0.0];
    for o in &state.objectives {
        let d = geom::length(geom::sub(geom::to_f32(o.pos), centre)) as f64;
        if d < best_d {
            best_d = d;
            goal = geom::to_f32(o.pos);
        }
    }
    if best_d.is_infinite() || best_d < 0.001 {
        return Vec::new();
    }
    let dir = geom::normalized(geom::sub(goal, centre));
    let band_m = state.bands[i].advance * IN2M;
    let mut full: Vec<Threat> = Vec::new();
    let mut charge_only: Vec<Threat> = Vec::new();
    for e in enemy_keys(state, i) {
        let w = &state.profile(e).weapons;
        let bands = state.bands[e];
        let charge_in = bands.rush + CONTACT_IN;
        full.push(Threat {
            positions: &state.positions[e],
            reach: (max_range_inches(w) as f64 + bands.advance).max(charge_in) * IN2M,
        });
        charge_only.push(Threat { positions: &state.positions[e], reach: charge_in * IN2M });
    }
    if full.is_empty() {
        return Vec::new();
    }
    let positions = &state.positions[i];
    for threats in [&full, &charge_only] {
        let zero: V3 = [0.0, 0.0, 0.0];
        if threats.iter().any(|e| gap_m(positions, zero, e.positions) <= e.reach) {
            continue; // this tier's safety is already lost — try the weaker tier
        }
        // D22 (grill 15.08.): among SAFE points, cover earns a bonus and every
        // OPEN enemy fire line beyond the first costs. Safety stays a half-inch
        // grid; the scoring probes only the safe frontier.
        let step = SAFE_STEP_IN * IN2M;
        let mut safe_ts: Vec<f64> = Vec::new();
        // The GDScript accumulates `t += step` in f64 — NOT `i * step`; the two
        // drift apart within a dozen steps and would move the frontier slice.
        let mut t = step;
        while t <= band_m + 0.0001 {
            let off = geom::mul(dir, t);
            if !threats.iter().any(|e| gap_m(positions, off, e.positions) <= e.reach) {
                safe_ts.push(t);
            }
            t += step;
        }
        if safe_ts.is_empty() {
            continue;
        }
        let frontier = &safe_ts[safe_ts.len().saturating_sub(SAFE_FRONTIER)..];
        // Score every frontier point ONCE, in frontier order. The stable
        // descending sort below is the tie-break: `sort_by` keeps the frontier
        // order of equal scores, so the head is exactly the first-wins argmax.
        let mut scored: Vec<(f64, f64)> = Vec::with_capacity(frontier.len());
        for &ft in frontier {
            let pnt = geom::add(centre, geom::mul(dir, ft));
            let mut s = ft / IN2M;
            if terrain.is_valid() && gives_cover(terrain.type_at(pnt)) {
                s += tuning.cover_bonus_in;
            }
            // OPEN-FIRE-LINE PENALTY, ai_planner.gd:773-785. It probes
            // `los_blocked(_centre(enemy), pnt)` — the PROBE POINT, which no
            // capture records, so until NML-1073 M3-5 this branch was absent
            // (the arena never stamps the seam and its corpora carry no
            // `los_pairs` at all). With the board in hand the probe is a
            // question the terrain can answer directly, which is the same
            // source `state["los_blocked"]` reads in `tools/core_selfplay.gd`.
            // Guarded exactly as the GDScript guards it — `los_blocked.
            // is_valid()`, i.e. a state that carries a sight matrix at all —
            // so a corpus without the seam keeps the old, penalty-free menu.
            if state.los_pairs.is_some() && terrain.is_valid() {
                let mut open_lines = 0i64;
                for e in enemy_keys(state, i) {
                    if !terrain.los_blocked_at(geom::centre(&state.positions[e]), pnt, rules_epoch) {
                        open_lines += 1;
                    }
                    if open_lines >= 4 {
                        break;
                    }
                }
                s -= SAFE_LINE_OPEN_LINE_PENALTY_IN * (open_lines - 1).max(0) as f64;
            }
            scored.push((s, ft));
        }
        if scored.is_empty() {
            continue;
        }
        scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
        let k = scored.len().min(1);
        let mut out = Vec::with_capacity(k);
        for &(_, ft) in scored.iter().take(k) {
            if ft <= 0.001 {
                continue; // the old `best_t > 0.001` guard: a null move is no candidate
            }
            out.push(advance_candidate(state, i, geom::to_f64(geom::add(centre, geom::mul(dir, ft)))));
        }
        return out;
    }
    Vec::new()
}

/// The single best safe advance — the greedy playout's one-option menu, and
/// nothing else. `safe_advances(...).into_iter().next()` keeps ONE scoring
/// routine behind both sites.
pub fn safe_advance(state: &State, terrain: &Terrain, i: usize, tuning: Tuning) -> Option<Candidate> {
    safe_advance_at(state, terrain, i, tuning, EPOCH_72_PLAYTEST_RULES)
}

/// `safe_advance` as the game at `rules_epoch` reads the board (`safe_advances_at`).
pub fn safe_advance_at(
    state: &State,
    terrain: &Terrain,
    i: usize,
    tuning: Tuning,
    rules_epoch: u32,
) -> Option<Candidate> {
    safe_advances_at(state, terrain, i, tuning, rules_epoch).into_iter().next()
}

/// `second_wave` (D21/D23) — a follow-up move
/// toward where it is needed: a contested marker first, then a battered friend,
/// then the nearest FAR marker for an idle rear unit. The stop point is support
/// distance, so next round's rush reaches the goal.
pub fn second_wave(state: &State, i: usize) -> Option<Candidate> {
    let centre = geom::centre(&state.positions[i]);
    let me = state.player[i];
    let mut goal: Option<V3> = None;
    let mut why = "";
    let mut best_d = f64::INFINITY;
    let ring = WAVE_RING_IN * IN2M;
    for o in &state.objectives {
        let op = geom::to_f32(o.pos);
        let (mut friend_in, mut enemy_in) = (false, false);
        for f in 0..state.units() {
            if state.alive[f] <= 0 || f == i {
                continue;
            }
            let near = state.positions[f]
                .iter()
                .any(|pp| geom::length(geom::sub(geom::to_f32(*pp), op)) as f64 <= ring);
            if near {
                if state.player[f] == me {
                    friend_in = true;
                } else {
                    enemy_in = true;
                }
            }
        }
        if friend_in && enemy_in {
            let d = geom::length(geom::sub(op, centre)) as f64;
            if d < best_d {
                best_d = d;
                goal = Some(op);
                why = "contested marker";
            }
        }
    }
    if goal.is_none() {
        for f in 0..state.units() {
            if f == i || state.player[f] != me || !state.on_field(f) {
                continue;
            }
            if state.shaken[f] || below_half(state, f) {
                let fc = geom::centre(&state.positions[f]);
                let d2 = geom::length(geom::sub(fc, centre)) as f64;
                if d2 > WAVE_FRIEND_MIN_IN * IN2M && d2 < best_d {
                    best_d = d2;
                    goal = Some(fc);
                    why = "battered friend";
                }
            }
        }
    }
    if goal.is_none() {
        for o in &state.objectives {
            let op = geom::to_f32(o.pos);
            let d3 = geom::length(geom::sub(op, centre)) as f64;
            if d3 / IN2M > WAVE_IDLE_MIN_IN && d3 < best_d {
                best_d = d3;
                goal = Some(op);
                why = "idle reserve moves up";
            }
        }
    }
    let goal = goal?;
    let rush_in = state.bands[i].rush;
    let dist_in = geom::length(geom::sub(goal, centre)) as f64 / IN2M;
    if dist_in <= 0.001 {
        return None;
    }
    let stop_in = (dist_in - (rush_in + WAVE_SUPPORT_SLACK_IN)).max(0.0);
    // `goal - (goal - centre).normalized() * stop_in * IN2M` — TWO f32 scalar
    // multiplies, left to right, then an f32 subtract.
    let step = geom::mul(geom::mul(geom::normalized(geom::sub(goal, centre)), stop_in), IN2M);
    let mut c = Candidate::new(state.key(i), ADVANCE);
    c.dest = Some(geom::to_f64(geom::sub(goal, step)));
    c.wave = Some(why.to_string());
    Some(c)
}

/// `AiPlanner.candidates` ai_planner.gd:909-940 — the live planner menu, in
/// build order. `unit` is the ROSTER index of the activating unit.
///
/// The GDScript reads `state["terrain_at"]` and `state["charge_illegal"]` off
/// the state; here they arrive as the header-built `Terrain` and the pure
/// `gate::charge_illegal`, which is the same truth by construction (NML-1073
/// M2-0d). `Knobs` is deliberately absent: the menu reads no search knob.
pub fn candidates(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    unit: usize,
) -> Vec<Candidate> {
    let mut sc = Scratch::default();
    candidates_in(state, terrain, statics, unit, &mut sc)
}

/// Same menu against a caller-owned scratch buffer, so a sweep over a whole act
/// allocates once instead of per unit.
pub fn candidates_in(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    unit: usize,
    sc: &mut Scratch,
) -> Vec<Candidate> {
    candidates_tuned(state, terrain, statics, unit, sc, Tuning::default())
}

/// G4-C7 (`EPOCH_73_V36`, the Regroup rule): a unit that STARTS its activation out of coherency may only take the action
/// that restores it, so every menu (the hand menu, the rollout menu, the grid widening) shrinks to the one gather pick.
/// Mirrors the table's `_act` check before any plan (solo_controller.gd:1853): more than one model and not coherent now.
pub(crate) fn starts_incoherent(state: &State, terrain: &Terrain, unit: usize, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, EPOCH_73_V36)
        && !state.positions[unit].is_empty()
        && !(crate::mv::step::MoveRules { rules_epoch }).unit_coherent_now(state, terrain, unit, true)
}

/// The gather pick `_act_regroup` makes (:2933): an ADVANCE that stays where it stands, so the placement gate pulls the
/// stragglers in, and the post-move volley the table still allows (`shoot`, the best target now). The caller hands `shoot`
/// over only where the resolver can answer a MOVED volley (`wide_shoot` / `moved_shoot`); otherwise the resolve declines.
pub(crate) fn regroup_menu(state: &State, unit: usize, shoot: Option<usize>) -> Vec<Candidate> {
    let mut c = Candidate::new(state.key(unit), ADVANCE);
    c.dest = Some(geom::to_f64(geom::centre(&state.positions[unit])));
    c.shoot = shoot.map(|e| state.key(e).to_string());
    vec![c]
}

/// The goal of "fall back": straight away from the nearest enemy, activated or not. In range: where the gun still reaches him, so the
/// volley after the move stays. Out of range: where the first model meets the table edge. All ways are measured across the table, and
/// "in range" as the shot after the move reads it (`range_gap_in`), by the longest reach among the unit's OWN guns: of two guns the
/// longer one counts, a joined Hero's gun does not. `None`: nobody to fall back from, or no way to go.
/// Below `PENDING_EPOCH_FALL_BACK_GOAL` a far marker; `resolve` owns the band.
pub(crate) fn fall_back_goal(state: &State, terrain: &Terrain, statics: &[UnitStatic], unit: usize, rules_epoch: u32) -> Option<[f64; 3]> {
    let (centre, near) = (geom::centre(&state.positions[unit]), nearest_enemy(state, unit)?);
    let mut away = geom::sub(centre, geom::centre(&state.positions[near]));
    let named = rule_on(rules_epoch, crate::acts::PENDING_EPOCH_FALL_BACK_GOAL);
    if named { away[1] = 0.0; }
    if geom::length(away) as f64 <= 0.001 { return None; }
    let mut step_in = RETREAT_GOAL_IN;
    if named {
        // a joined Hero and his unit are one target: the shot counts to the nearer of the two
        let (target, chain) = (state.attached_to[near].unwrap_or(near), crate::Seams { rules_epoch, hero_attach: true, ..Default::default() });
        let gap_in = crate::sim::chain_gap_in(state, target, chain, |t| crate::sim::range_gap_in(state, &state.positions[unit], unit, t));
        let board = terrain.board_in();
        let reach_in = statics[state.roster.profile[unit]].shoot.iter().map(|w| w.range as f64 + w.reach_bonus_in).fold(0.0, f64::max);
        if gap_in <= reach_in { step_in = (reach_in - gap_in - crate::sim::KITE_RANGE_MARGIN_IN).max(0.0); }
        if board.iter().all(|&b| b > 0.0) {
            let models: Vec<V3> = state.positions[unit].iter().map(|&p| geom::to_f32(p)).collect();
            let way = geom::mul(geom::normalized(away), step_in * IN2M);
            step_in = geom::length(crate::mv::step::clamp_delta_to_bounds(&models, way, board.map(|b| b * 0.5 * IN2M))) as f64 / IN2M;
        }
        if step_in < FALL_BACK_MIN_IN { return None; }
    }
    // `away.normalized() * step_in * IN2M`: two f32 scalar multiplies.
    Some(geom::to_f64(geom::add(centre, geom::mul(geom::mul(geom::normalized(away), step_in), IN2M))))
}

/// One CHARGE candidate aimed at `e`, built the way both menu sites build it:
/// the destination is the TARGET UNIT'S CENTRE (`ai_planner.gd:1035`), which is
/// what `resolve`'s rigid arm then walks toward.
fn charge_at(state: &State, key: &str, e: usize) -> Candidate {
    let mut c = Candidate::new(key, CHARGE);
    c.dest = Some(geom::to_f64(geom::centre(&state.positions[e])));
    c.charge = Some(state.key(e).to_string());
    c
}

/// The same menu with the parity `Tuning` exposed — see `Tuning`. Shipping code
/// calls `candidates`/`candidates_in`; only the red proofs pass anything else.
///
/// The EV arms inside run at `CURRENT_RULES_EPOCH` (families 2-4 of the
/// blindness report): the EV is not replayed by recorded games and a
/// captured state's grant ledger is always empty, so every recorded menu
/// replays byte-exact. See `best_shoot`.
pub fn candidates_tuned(
    state: &State,
    terrain: &Terrain,
    statics: &[UnitStatic],
    unit: usize,
    sc: &mut Scratch,
    tuning: Tuning,
) -> Vec<Candidate> {
    let key = state.key(unit);
    // The board probes (the advance's open-fire-line penalty) read the unit's own rules epoch, exactly as
    // `holds_only` / `cumbersome_at` read it — so a game at 72 keeps the pre-3.6 walls and a game at 73
    // sees through a ruin.
    let rules_epoch = statics.get(state.roster.profile[unit]).map_or(0, |s| s.rules_epoch);
    if state.positions[unit].is_empty() && rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { return vec![Candidate::new(key, HOLD)]; }
    // Rules 3.6 Aircraft (`EPOCH_73_V36`): the table flies a plane whatever is picked (:1847): ONE Advance row, shot priced there.
    if rule_on(rules_epoch, EPOCH_73_V36) && state.aircraft[unit] {
        if let Some(d) = crate::sim::aircraft_delta(statics, state, unit, terrain, false, rules_epoch) {
            let moved: Vec<[f64; 3]> = state.positions[unit].iter().map(|p| geom::to_f64(geom::add(geom::to_f32(*p), d))).collect();
            let mut c = Candidate::new(key, ADVANCE);
            c.dest = Some(geom::to_f64(geom::add(geom::centre(&state.positions[unit]), d)));
            let tuning = Tuning { range_edge: tuning.range_edge || crate::sim::aircraft_volley_by_edge(rules_epoch), ..tuning };
            c.shoot = best_shoot_from(state, statics, unit, &moved, sc, tuning).map(|e| state.key(e).to_string());
            return vec![c];
        }
    }
    let mut out = vec![Candidate::new(key, HOLD)];
    let shoot = best_shoot(state, statics, unit, sc, tuning, CURRENT_RULES_EPOCH, None);
    if let Some(e) = shoot {
        let mut c = Candidate::new(key, HOLD);
        c.shoot = Some(state.key(e).to_string());
        out.push(c);
    }
    if starts_incoherent(state, terrain, unit, rules_epoch) {
        return regroup_menu(state, unit, shoot.filter(|_| tuning.wide_shoot));
    }
    // NML-1020 lab half: Immobile/Artillery may only Hold (p.13/p.57) — the menu
    // for carriers ends here, so no playout can ever imagine them moving.
    if holds_only(state, statics, unit)
        && statics[state.roster.profile[unit]].hold_only.unwrap_or(true)
    {
        // hold-only carriers may still fire at any target
        let extra = all_target_rows(state, statics, unit, sc, tuning, &out);
        out.extend(extra);
        apply_instinctive_menu(state, terrain, statics, unit, rules_epoch, &mut out);
        return out;
    }
    // Rules 3.6 (SHO-16): a Cumbersome unit may only Hold or Advance, and fires
    // no volley after moving. Its menu is the hold rows plus one plain Advance
    // per objective — never a RUSH, a CHARGE or an ADVANCE that carries a shot.
    if cumbersome_at(state, statics, unit) {
        let extra = all_target_rows(state, statics, unit, sc, tuning, &out);
        out.extend(extra);
        for o in &state.objectives {
            let mut c = Candidate::new(key, ADVANCE);
            c.dest = Some(o.pos);
            out.push(c);
        }
        apply_instinctive_menu(state, terrain, statics, unit, rules_epoch, &mut out);
        return out;
    }
    for o in &state.objectives {
        let mut c = Candidate::new(key, RUSH);
        c.dest = Some(o.pos);
        out.push(c);
    }
    // G4-C2 (c): the core's own move port has the last word on every charge pick the menu offers (rules 3.6).
    let executes = |e: usize| charge_executes(state, terrain, statics, unit, e);
    let scored = best_charge(state, terrain, statics, unit, sc, tuning, CURRENT_RULES_EPOCH, None)
        .filter(|&e| executes(e));
    if let Some(e) = scored {
        out.push(charge_at(state, key, e));
    }
    if let Some(goal) = fall_back_goal(state, terrain, statics, unit, rules_epoch) {
        let mut c = Candidate::new(key, ADVANCE);
        c.dest = Some(goal);
        out.push(c);
    }
    for c in safe_advances_at(state, terrain, unit, tuning, rules_epoch) {
        out.push(c);
    }
    if let Some(c) = second_wave(state, unit) {
        out.push(c);
    }
    // W1: appended LAST, so an OFF menu is byte-identical and an ON menu only
    // ever GROWS at the tail — every recorded candidate keeps its index, which
    // is the imitation label the policy corpus trains on. The count is one per
    // shootable enemy and the search's `top_k` bounds what any of them cost.
    if tuning.wide_shoot {
        for e in advance_shoots(state, statics, unit, sc, tuning, CURRENT_RULES_EPOCH) {
            let mut c = Candidate::new(key, ADVANCE);
            c.dest = Some(geom::to_f64(geom::centre(&state.positions[e])));
            c.shoot = Some(state.key(e).to_string());
            out.push(c);
        }
    }
    // Wave 5 (#816 PR 2): ONE Reposition candidate per bearer, appended LAST (the W1
    // tail-growth precedent). Gated on `EPOCH_8_PLANNER_MENU` by construction
    // (#831's epoch-8 move): the spec read `teleport_of` is epoch-8-gated, so
    // below 8 no bearer carries a spec and the menu is byte-exact unchanged.
    let seams = crate::io::Seams { rules_epoch, hero_attach: true, ..Default::default() }; // a joined hero's landing is checked too (L-RF1 F7)
    let bearers = crate::placement::bearers(statics, state, unit, REPOSITION, seams);
    let offered = |&(at, cap_in): &(usize, f64)| statics[state.roster.profile[at]].teleport.as_ref().is_some_and(|s| s.standalone_reposition).then_some((at, cap_in));
    if let Some((at, cap_in)) = bearers.first().and_then(offered) {
        if let Some(to) = teleport_probe(state, (unit, &bearers), cap_in, Some(terrain), seams, None) {
            let mut c = Candidate::new(key, REPOSITION);
            c.dest = Some([to[0], state.positions[at][0][1], to[1]]);
            out.push(c);
        }
    }
    // aifix all_targets: the extra HOLD+shoot rows, appended after every other leg.
    let extra = all_target_rows(state, statics, unit, sc, tuning, &out);
    out.extend(extra);
    out.extend(advance_objective_shoot(state, statics, unit, sc, tuning));
    apply_instinctive_menu(state, terrain, statics, unit, rules_epoch, &mut out);
    out
}

/// `EPOCH_199_MARK_GRANTS` (199): Instinctive computer menu — pre-move closest valid attacks only.
fn apply_instinctive_menu(
    state: &State, terrain: &Terrain, statics: &[UnitStatic], unit: usize, rules_epoch: u32, out: &mut Vec<Candidate>,
) {
    if !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || state.shaken[unit] || statics[state.roster.profile[unit]].ctx.instinctive_hit_bonus <= 0
    {
        return;
    }
    let seams = crate::Seams { rules_epoch, ..crate::Seams::default() };
    let board = terrain.is_valid().then_some(terrain);
    out.retain(|c| {
        let Some(tk) = c.charge.as_deref().or(c.shoot.as_deref()) else { return true };
        let k = if c.charge.is_some() { CHARGE } else { c.kind };
        state.roster.index.get(tk)
            .is_some_and(|&ti| crate::sim::instinctive_target_refusal(statics, state, board, unit, k, ti, seams).is_none())
    });
    let is_atk = |c: &Candidate| c.shoot.is_some() || c.charge.is_some();
    if !out.iter().any(is_atk) {
        if let Some((kind, e)) = crate::sim::instinctive_mandatory_attack(statics, state, board, unit, seams) {
            let mut c = if kind == CHARGE { charge_at(state, state.key(unit), e) } else { Candidate::new(state.key(unit), HOLD) };
            if kind == HOLD { c.shoot = Some(state.key(e).to_string()); }
            out.push(c);
        }
    }
    if out.iter().any(is_atk) {
        out.retain(is_atk);
    }
}

#[cfg(test)]
#[path = "tests/menu/mod.rs"]
mod tests;
