//! The REFEREE's round end — the four simulation helpers that
//! `rollout::imagined_round_end` calls, so an imagined boundary
//! books the same round end the real game books:
//! `playout_seize` (battle_sim.gd:268-292), `apply_destroy_step` (:405-423),
//! `vp_round_add` (:329-334), `vp_end_bonus` (:337-348) and `vp_score_round`
//! (:358-395).
//!
//! Two things here are order-dependent and both are reproduced verbatim:
//! objectives are walked in LIST order and units in CAPTURE order, and the
//! `sides` set of `playout_seize` is an insertion-ordered set whose SIZE (1 =
//! seized, >1 = neutral, 0 = the owner keeps it) is the whole decision.
//!
//! `control_gap_in` and `can_hold_marker` are not re-ported: `score.rs` already
//! carries them, and the referee and the eval MUST measure a marker the same way
//! (HEAD_QUEUE #12/#13, battle_sim.gd:294-302).

use serde_json::Value;

use crate::acts::{rule_on, PENDING_EPOCH_MISSION_POINTS};
use crate::score::{can_hold_marker, control_gap_in};
use crate::state::{Marker, State};
use crate::{CONTROL_EPS, IN2M, OBJECTIVE_CONTROL_IN};

/// GDScript `int(Variant)` for the two places a recorded number reaches this
/// file: a JSON integer, or a float that `int()` truncates toward zero.
fn gd_int(v: &Value) -> i64 {
    if let Some(i) = v.as_i64() {
        return i;
    }
    v.as_f64().map(|f| f as i64).unwrap_or(0)
}

fn str_of<'a>(flavour: &'a Value, key: &str, fallback: &'a str) -> &'a str {
    flavour.get(key).and_then(|v| v.as_str()).unwrap_or(fallback)
}

/// `BattleSim.playout_seize` battle_sim.gd:268-292 — SIDES PRESENT, not bodies
/// present: one side within the 3" ring seizes the marker, both sides make it
/// NEUTRAL, nobody near leaves the owner as it was. Writes the verdict into
/// BOTH `owners` and the state's objective dicts, because the eval reads the
/// objectives and the VP scorer reads `owners`.
pub fn playout_seize(state: &mut State, owners: &mut [i64]) {
    let round_no = state.round;
    for i in 0..state.objectives.len() {
        if let Some(mk) = state.markers_meta.get(i) {
            if mk.carry && mk.carried_by >= 0 {
                let k = mk.carried_by as usize;
                if k < state.units() && state.alive[k] > 0 && !state.shaken[k] {
                    if i < owners.len() {
                        owners[i] = state.player[k];
                        state.objectives[i].owner = owners[i];
                    }
                    continue;
                }
            }
        }
        let op = state.objectives[i].pos;
        // An insertion-ordered SET of player ids — a `Vec` is the honest shape:
        // it never holds more than two entries and only its size is read.
        let mut sides: Vec<i64> = Vec::new();
        for k in 0..state.units() {
            if !can_hold_marker(state, k, round_no) {
                continue;
            }
            let pid = state.player[k];
            if sides.contains(&pid) {
                continue;
            }
            if control_gap_in(state, k, op) <= OBJECTIVE_CONTROL_IN + CONTROL_EPS {
                sides.push(pid);
            }
        }
        if i < owners.len() {
            if sides.len() == 1 {
                owners[i] = sides[0];
            } else if sides.len() > 1 {
                owners[i] = 0;
            }
            state.objectives[i].owner = owners[i];
        }
    }
}

/// Pick up each newly seized relic with the closest eligible unit; capture order breaks ties.
pub fn apply_carry_step(state: &mut State, owners: &[i64]) {
    for (i, &side) in owners.iter().enumerate().take(state.markers_meta.len().min(state.objectives.len())) {
        if !state.markers_meta[i].carry || state.markers_meta[i].carried_by != -1 {
            continue;
        }
        if side != 1 && side != 2 { continue; }
        if state.markers_meta[i].attacker_only && side != state.attacker { continue; }
        let op = state.objectives[i].pos;
        let mut best = None;
        let mut best_gap = f64::INFINITY;
        for k in 0..state.units() {
            if state.player[k] != side || !can_hold_marker(state, k, state.round) { continue; }
            let gap = control_gap_in(state, k, op);
            if gap < best_gap {
                best = Some(k);
                best_gap = gap;
            }
        }
        if let Some(k) = best {
            state.markers_meta[i].carried_by = k as i64;
            if let Some(&p) = state.positions[k].first() { state.objectives[i].pos = p; }
        }
    }
}

pub struct TableDrops {
    pub markers: Vec<(usize, f64)>,
    pub placer: i64,
    pub prompt: bool,
}

/// GF Advanced 3.6.0 pp. 25–26, Capture & Hold and The Rescue.
/// The opponent places each marker. The live table queues them in list
/// order with individual reaches, even when several share a carrier.
pub fn table_drops(markers: &[(bool, String, Option<f64>)], carrier: &str, side: i64,
                   human: Option<i64>, batch: bool, both_ai: bool) -> TableDrops {
    TableDrops {
        markers: markers.iter().enumerate().filter_map(|(i, (carry, owner, reach))| {
            (*carry && owner == carrier).then_some((i, reach.unwrap_or(1.0)))
        }).collect(),
        placer: 3 - side,
        prompt: human.is_some_and(|slot| slot != side) && !batch && !both_ai,
    }
}

/// Drop point for a carried marker: `drop_in` inches (default 1", or 6" in The Rescue —
/// GF/AoF Advanced Rulebook v3.6.0 pp. 24-26) past the carrier's first base edge toward the
/// nearest living opposing model horizontally, falling back to +X when no opposing model is
/// horizontally distinct (`d^2 > 1e-6`).
pub fn drop_point(centre: [f64; 3], radius_m: f64, enemies_xz: &[[f64; 2]], drop_in: f64) -> [f64; 3] {
    let mut direction = [1.0, 0.0];
    let mut closest = f64::INFINITY;
    for &[ex, ez] in enemies_xz {
        let dx = ex - centre[0];
        let dz = ez - centre[2];
        let d2 = dx * dx + dz * dz;
        if d2 < closest && d2 > 0.000001 {
            closest = d2;
            let d = d2.sqrt();
            direction = [dx / d, dz / d];
        }
    }
    let radius = if radius_m.is_finite() && radius_m > 0.0 { radius_m } else { 0.0 };
    let reach = if drop_in.is_finite() && drop_in > 0.0 { drop_in } else { 1.0 };
    let distance = radius + reach * IN2M;
    [centre[0] + direction[0] * distance, centre[1], centre[2] + direction[1] * distance]
}

/// Drop every relic held by a unit past its first base edge toward the nearest living opposing model,
/// measured horizontally (plan amendment M-C1): 1 inch, or the marker's own `drop_in` (D14.5, Rescue: 6").
/// The distance is the FIRST held marker's, one drop point serves them all.
pub fn drop_carried(state: &mut State, unit: usize) {
    if unit >= state.units() { return; }
    if !state.markers_meta.iter().any(|m| m.carry && m.carried_by == unit as i64) { return; }
    let Some(&centre) = state.positions[unit].first() else { return; };
    let enemies_xz: Vec<[f64; 2]> = (0..state.units())
        .filter(|&enemy| state.player[enemy] != state.player[unit] && state.alive[enemy] > 0)
        .flat_map(|enemy| state.positions[enemy].iter().take(state.alive[enemy] as usize).map(|p| [p[0], p[2]]))
        .collect();
    let radius = state.radii[unit].first().copied().unwrap_or(0.016);
    let drop_in = state.markers_meta.iter().find(|m| m.carry && m.carried_by == unit as i64).map_or(0.0, |m| m.drop_in);
    let point = drop_point(centre, radius, &enemies_xz, drop_in);
    for i in 0..state.markers_meta.len() {
        if state.markers_meta[i].carry && state.markers_meta[i].carried_by == unit as i64 {
            state.markers_meta[i].carried_by = -1;
            if i < state.objectives.len() { state.objectives[i].pos = point; }
        }
    }
}

/// Keep each held marker at its carrier's first living model after a resolve.
pub fn sync_carried_positions(state: &mut State) {
    for i in 0..state.markers_meta.len().min(state.objectives.len()) {
        let mk = &state.markers_meta[i];
        if !mk.carry || mk.carried_by < 0 { continue; }
        let k = mk.carried_by as usize;
        if let Some(&p) = state.positions.get(k).and_then(|ps| ps.first()) {
            state.objectives[i].pos = p;
        }
    }
}

/// `BattleSim.apply_destroy_step` battle_sim.gd:405-423 — an owned destructible
/// marker the ENEMY alone holds at a round end falls on the spot and never
/// scores again; `owners[i]` is zeroed so no later scorer counts a ghost.
///
/// `seq` is the state's shared one-element counter. An EMPTY vector is the case
/// `BattleSim.clone_state` (:523) cannot produce — it only writes `destroy_seq`
/// alongside `markers_meta` — so it is seeded here rather than panicking.
pub fn apply_destroy_step(markers: &mut [Marker], owners: &mut [i64], seq: &mut Vec<i64>) {
    for i in 0..markers.len() {
        if !markers[i].destructible || markers[i].destroyed {
            continue;
        }
        let owner_side = markers[i].owned_by;
        if owner_side <= 0 || i >= owners.len() {
            continue;
        }
        if owners[i] == 3 - owner_side {
            markers[i].destroyed = true;
            if seq.is_empty() {
                seq.push(0);
            }
            seq[0] += 1;
            markers[i].destroyed_seq = seq[0];
            owners[i] = 0;
        }
    }
}

/// `BattleSim.vp_round_add` battle_sim.gd:329-334 — 1 VP per controlled marker.
pub fn vp_round_add(owners: &[i64], vp: &mut [i64; 2]) {
    for &o in owners {
        if o == 1 {
            vp[0] += 1;
        } else if o == 2 {
            vp[1] += 1;
        }
    }
}

/// `BattleSim.vp_end_bonus` battle_sim.gd:337-348 — +1 VP for holding MORE
/// markers; an exact tie pays nobody.
pub fn vp_end_bonus(owners: &[i64], vp: &mut [i64; 2]) {
    let (mut m1, mut m2) = (0i64, 0i64);
    for &o in owners {
        if o == 1 {
            m1 += 1;
        } else if o == 2 {
            m2 += 1;
        }
    }
    if m1 > m2 {
        vp[0] += 1;
    } else if m2 > m1 {
        vp[1] += 1;
    }
}

/// The printed 3.6.1 progressive points (epoch 269): X VP per marker held,
/// X = round number; no majority bonus; Mosh Pit pays X once to the first
/// seizer; Demolition pays X while the own marker stands and X once in the
/// round the enemy marker is destroyed.
fn vp_score_round_361(
    owners: &[i64],
    vp: &mut [i64; 2],
    flavour: &Value,
    memo: &mut serde_json::Map<String, Value>,
    markers: &[Marker],
    round_no: i64,
) {
    if str_of(flavour, "mode", "") == "demolition" {
        for side in [1i64, 2] {
            let mut own_alive = false;
            let mut enemy_destroyed = false;
            for mk in markers {
                if mk.owned_by == side {
                    own_alive = !mk.destroyed;
                } else if mk.owned_by == 3 - side {
                    enemy_destroyed = mk.destroyed;
                }
            }
            if own_alive {
                vp[(side - 1) as usize] += round_no;
            }
            let key = format!("demolition_enemy_paid_{side}");
            let paid = memo.get(&key).and_then(|v| v.as_bool()).unwrap_or(false);
            if enemy_destroyed && !paid {
                vp[(side - 1) as usize] += round_no;
                memo.insert(key, Value::from(true));
            }
        }
        return;
    }
    for &o in owners {
        if o == 1 || o == 2 {
            vp[(o - 1) as usize] += round_no;
        }
    }
    let first_seize = flavour.get("first_seize").and_then(|v| v.as_bool()).unwrap_or(false);
    let claimed = memo.get("first_seizer").map(gd_int).unwrap_or(0);
    if first_seize && claimed == 0 {
        for &o in owners {
            if o == 1 || o == 2 {
                memo.insert("first_seizer".to_string(), Value::from(o));
                vp[(o - 1) as usize] += round_no;
                break;
            }
        }
    }
}

/// `BattleSim.vp_score_round` battle_sim.gd:358-395 — one entry point for every
/// `round_vp` mission flavour. An ABSENT flavour is the v1 rule: 1 VP per
/// marker, the majority bonus deferred to game end, no first-seize bounty.
///
/// From `PENDING_EPOCH_MISSION_POINTS` (269) the printed 3.6.1 progressive
/// points apply: `round_no` VP per marker held, no majority bonus, Mosh Pit's
/// first seize worth `round_no` once, and Demolition paying `round_no` while
/// the own marker stands plus `round_no` in the round the enemy marker is
/// destroyed. Below 269 the old count stays byte-identical.
#[allow(clippy::too_many_arguments)] // the table's five ledger inputs plus the round and the rules epoch
pub fn vp_score_round(
    owners: &[i64],
    vp: &mut [i64; 2],
    flavour: &Value,
    memo: &mut serde_json::Map<String, Value>,
    markers: &[Marker],
    round_no: i64,
    rules_epoch: u32,
) {
    if rule_on(rules_epoch, PENDING_EPOCH_MISSION_POINTS) {
        vp_score_round_361(owners, vp, flavour, memo, markers, round_no);
        return;
    }
    if str_of(flavour, "mode", "") == "demolition" {
        // Demolition: 1 VP per round while the OWN marker stands; once both are
        // gone, the side whose marker fell FIRST collects from that round on.
        for side in [1i64, 2] {
            let mut own_alive = false;
            let mut own_seq = 0i64;
            let mut enemy_destroyed = false;
            let mut enemy_seq = 0i64;
            for mk in markers {
                if mk.owned_by == side {
                    own_alive = !mk.destroyed;
                    own_seq = mk.destroyed_seq;
                } else if mk.owned_by == 3 - side {
                    enemy_destroyed = mk.destroyed;
                    enemy_seq = mk.destroyed_seq;
                }
            }
            if own_alive || (enemy_destroyed && own_seq < enemy_seq) {
                vp[(side - 1) as usize] += 1;
            }
        }
        return;
    }
    vp_round_add(owners, vp);
    if str_of(flavour, "majority", "end") == "round" {
        vp_end_bonus(owners, vp);
    }
    let first_seize = flavour.get("first_seize").and_then(|v| v.as_bool()).unwrap_or(false);
    let claimed = memo.get("first_seizer").map(gd_int).unwrap_or(0);
    if first_seize && claimed == 0 {
        for &o in owners {
            if o == 1 || o == 2 {
                memo.insert("first_seizer".to_string(), Value::from(o));
                vp[(o - 1) as usize] += 1;
                break;
            }
        }
    }
}

/// Reads a recorded `vp` blob back as the two-slot ledger. Anything that is not
/// a two-element array is `[0, 0]` — `vp_of` keeps the original guard
/// for `rollout::imagined_round_end`.
pub fn vp_of(v: Option<&Value>) -> [i64; 2] {
    match v.and_then(|v| v.as_array()) {
        Some(a) if a.len() == 2 => [gd_int(&a[0]), gd_int(&a[1])],
        _ => [0, 0],
    }
}

/// `BattleSim.vp_score_end` battle_sim.gd:395-397 — the book's game-end bonus,
/// paid only when the flavour defers the majority to the END (the default).
/// From `PENDING_EPOCH_MISSION_POINTS` (269) no majority bonus is paid at all.
pub fn vp_score_end(owners: &[i64], vp: &mut [i64; 2], flavour: &Value, rules_epoch: u32) {
    if rule_on(rules_epoch, PENDING_EPOCH_MISSION_POINTS) {
        return;
    }
    if str_of(flavour, "majority", "end") == "end" {
        vp_end_bonus(owners, vp);
    }
}

/// `BattleSim.sabotage_winner` battle_sim.gd:428-440 — you win by destroying
/// THEIR marker whilst keeping YOURS; anything else is a draw.
///
/// The GDScript walks a `{1: false, 2: false}` dictionary and OVERWRITES the
/// entry per marker, so with several markers on a side the LAST one decides.
/// That is mirrored, not corrected.
pub fn sabotage_winner(markers: &[Marker]) -> &'static str {
    let mut alive = [false, false];
    for mk in markers {
        let side = mk.owned_by;
        if side == 1 || side == 2 {
            alive[(side - 1) as usize] = !mk.destroyed;
        }
    }
    if alive[0] && !alive[1] {
        return "p1";
    }
    if alive[1] && !alive[0] {
        return "p2";
    }
    "draw"
}

/// `BattleSim.mission_winner` battle_sim.gd:450-471 — THE end-of-game referee,
/// branch order intact: sabotage by its own verdict, a progressive mission by
/// the `round_vp` ledger, every other mission by markers held, and a board with
/// NO markers at all by surviving models.
pub fn mission_winner(
    scoring: &str,
    owners: &[i64],
    vp: [i64; 2],
    markers: &[Marker],
    alive1: i64,
    alive2: i64,
) -> &'static str {
    if scoring == "sabotage" {
        return sabotage_winner(markers);
    }
    if scoring == "round_vp" {
        return if vp[0] != vp[1] {
            if vp[0] > vp[1] {
                "p1"
            } else {
                "p2"
            }
        } else {
            "draw"
        };
    }
    let (mut p1, mut p2) = (0i64, 0i64);
    for &o in owners {
        if o == 1 {
            p1 += 1;
        } else if o == 2 {
            p2 += 1;
        }
    }
    if p1 != p2 {
        return if p1 > p2 { "p1" } else { "p2" };
    }
    if owners.is_empty() && alive1 != alive2 {
        return if alive1 > alive2 { "p1" } else { "p2" };
    }
    "draw"
}

/// R11a: a marker's horizontal point in inches — a CARRIED marker sits at its
/// carrier's first model, less that model's base radius (the carrier's nearest
/// base edge, the same measure as `control_gap_in`); a free one at its spot. The second pair is how far that base reaches along x and along z:
/// its radius, in a block from epoch 279 the half extents of the real, turned base.
pub(crate) fn marker_point_in(state: &State, i: usize) -> Option<([f64; 2], [f64; 2])> {
    let mk = state.markers_meta.get(i)?;
    if mk.destroyed {
        return None;
    }
    if mk.carry && mk.carried_by >= 0 {
        let k = mk.carried_by as usize;
        let p = *state.positions.get(k)?.first()?;
        let r = state.radii.get(k).and_then(|rs| rs.first()).copied().unwrap_or(0.0);
        let reach = crate::regiment::marker_bases(state, k, state.command_epoch).map_or([r; 2], |[yaw, w, d]| {
            let (s, c) = (yaw.sin().abs(), yaw.cos().abs());
            [(w * c + d * s) / 2.0, (w * s + d * c) / 2.0]
        });
        return Some(([p[0] / IN2M, p[2] / IN2M], reach.map(|m| m / IN2M)));
    }
    let p = state.objectives.get(i)?.pos;
    Some(([p[0] / IN2M, p[2] / IN2M], [0.0; 2]))
}

/// Table coordinates are [x, z]. Keep the original +/-1 for the z edges in saved games.
pub(crate) fn vip_axis(edge: i64) -> usize {
    if matches!(edge, -2 | 2) { 0 } else { 1 }
}

/// The defender wins within 6" of the edge opposite the starting edge. No roles = draw.
pub fn escort_winner(state: &State, deploy_edge: i64, span_in: f64) -> &'static str {
    let axis = vip_axis(deploy_edge);
    let att = state.attacker;
    if (att != 1 && att != 2) || deploy_edge == 0 {
        return "draw";
    }
    let target = -(deploy_edge.signum() as f64);
    let home = (0..state.markers_meta.len()).filter_map(|i| marker_point_in(state, i)).any(
        |(p, r)| span_in / 2.0 - target * p[axis] - r[axis] <= 6.0 + CONTROL_EPS,
    );
    if home { if att == 1 { "p2" } else { "p1" } } else if att == 1 { "p1" } else { "p2" }
}

/// Smash & Grab / Rescue verdict: a marker within 6" of ANY table edge means
/// the attacker wins, otherwise the defender. No roles = draw.
pub fn extract_winner(state: &State, table_w_in: f64, table_d_in: f64) -> &'static str {
    let att = state.attacker;
    if att != 1 && att != 2 {
        return "draw";
    }
    let out = (0..state.markers_meta.len()).filter_map(|i| marker_point_in(state, i)).any(|(p, r)| {
        let gap = (table_w_in / 2.0 - p[0].abs() - r[0]).min(table_d_in / 2.0 - p[1].abs() - r[1]);
        gap <= 6.0 + CONTROL_EPS
    });
    if out == (att == 1) { "p1" } else { "p2" }
}

/// The `escort` / `extract` scoring ids of `BattleSim.mission_winner`; `None`
/// for every other id, which keeps its own referee.
pub fn role_winner(scoring: &str, state: &State, deploy_edge: i64, table_w_in: f64, table_d_in: f64) -> Option<&'static str> {
    match scoring {
        "escort" => Some(escort_winner(state, deploy_edge, [table_w_in, table_d_in][vip_axis(deploy_edge)])),
        "extract" => Some(extract_winner(state, table_w_in, table_d_in)),
        _ => None,
    }
}

pub struct VipSetup {
    pub pos: (f64, f64),
    pub deploy_edge: i64,
    pub owner: i64,
    pub radius_in: f64,
}

/// VIP Escort (GF Advanced Rules v3.6.0 p.26): the defender deploys within 12" of the marker.
/// The Map Tool has already checked the band. On cancel keep the AI's chosen edge and point.
/// In overlapping corner bands the nearer edge wins. A tie keeps the legacy z edge.
pub fn vip_setup(defender: i64, start: (f64, f64), edge: i64, picked: Option<(f64, f64)>, board: (f64, f64)) -> VipSetup {
    let deploy_edge = picked.map_or(edge, |(x, z)| {
        if board.0 / 2.0 - x.abs() + CONTROL_EPS < board.1 / 2.0 - z.abs() {
            if x > 0.0 { 2 } else { -2 }
        } else if z > 0.0 { 1 } else { -1 }
    });
    VipSetup { pos: picked.unwrap_or(start), deploy_edge, owner: defender, radius_in: 12.0 }
}

/// Walk only along the starting axis, up to 12" per round. World position in metres, board in inches.
pub fn vip_walk(mut pos: [f64; 3], deploy_edge: i64, board: [f64; 2]) -> [f64; 3] {
    let axis = vip_axis(deploy_edge);
    let coord = 2 * axis;
    pos[coord] = vip_walk_z(pos[coord] / IN2M, deploy_edge, board[axis]) * IN2M;
    pos
}

/// Signed progress on the selected axis, stopping 6" from the opposite edge.
pub fn vip_walk_z(z_in: f64, deploy_edge: i64, depth_in: f64) -> f64 {
    let dir = -(deploy_edge.signum() as f64);
    let to_stop = (depth_in / 2.0 - 6.0) * dir - z_in;
    z_in + dir * (to_stop * dir).clamp(0.0, 12.0)
}

/// D10b: whether a mission marker walks at this round start: a mobile, undestroyed marker with a deploy edge that the
/// DEFENDER (`3 - attacker`, attacker side 1 or 2) controls (`owner`). The table asks it through the `marker_walks` door.
pub fn marker_walks(mobile: bool, destroyed: bool, deploy_edge: i64, owner: i64, attacker: i64) -> bool {
    (attacker == 1 || attacker == 2) && mobile && !destroyed && deploy_edge != 0 && owner == 3 - attacker
}

/// D10b: the round-START move of every mobile marker the DEFENDER (`3 - attacker`)
/// controls, before any activation. No roles, no table depth or no deploy edge = no move.
pub fn apply_marker_move(state: &mut State, table_d_in: f64) {
    let att = state.attacker;
    if (att != 1 && att != 2) || table_d_in <= 0.0 {
        return;
    }
    for i in 0..state.markers_meta.len().min(state.objectives.len()) {
        let mk = &state.markers_meta[i];
        if !marker_walks(mk.mobile, mk.destroyed, mk.deploy_edge, state.objectives[i].owner, att) {
            continue;
        }
        let board = [state.book(0).default_board_in[0], table_d_in];
        state.objectives[i].pos = vip_walk(state.objectives[i].pos, mk.deploy_edge, board);
    }
}

/// Smash & Grab (GF Advanced v3.6.0 p.26): roll D3+2 via `objectives::count_of` (or read a fixed
/// count) and judge the defender's hand-placed count against it (`secret` enforces >= 2 markers).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MarkerCountCheck { pub required: i64, pub placed: i64, pub delta: i64, pub status: &'static str }

pub fn defender_marker_plan(seed: i64, count_spec: &serde_json::Value, placed: i64, secret: bool) -> MarkerCountCheck {
    let rolled = crate::objectives::count_of(count_spec, &mut crate::rng::GodotRng::new(seed));
    let (required, placed) = (if secret { rolled.max(2) } else { rolled.max(1) }, placed.max(0));
    let delta = required - placed;
    let status = if placed == 0 { "empty" } else if delta > 0 { "short" } else if delta < 0 { "excess" } else { "ready" };
    MarkerCountCheck { required, placed, delta, status }
}

/// Smash & Grab (GF Advanced Rulebook v3.6.0 p.26): hide a trap and a relic on distinct markers.
/// The Map Tool supplies a valid index. The defender chooses the relic first.
pub fn secret_pick(relic: i64, index: i64) -> &'static str {
    if relic < 0 { "relic" } else if index == relic { "duplicate" } else { "trap" }
}

/// A partial, duplicate, or out-of-range pick keeps the entire default assignment. Return only
/// the prefix to update, with a flag to install a carryable relic and clear its carrier.
pub fn secret_setup(count: usize, defaults: &[String], relic: i64, trap: i64) -> Vec<(&str, bool)> {
    if relic < 0 || trap < 0 || relic == trap || relic as usize >= count || trap as usize >= count {
        return defaults.iter().take(count).map(|k| (k.as_str(), k == "relic")).collect();
    }
    (0..count).map(|i| {
        let kind = if i == relic as usize { "relic" } else if i == trap as usize { "trap" } else { "" };
        (kind, kind == "relic")
    }).collect()
}

/// One secret marker turned up by `apply_reveal_step`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Reveal {
    pub index: usize,
    pub secret: String,
    pub unit: usize,
}

/// D12b — the round-end reveal, the twin of `SoloController.secret_reveal_step` plus the trap's
/// dice. Every unrevealed secret marker the ATTACKER holds (`owners`) is turned up by its nearest
/// eligible attacker unit (`can_hold_marker`, strict `<` in capture order): a relic stays (the carry
/// step picks it up next); a trap or an empty marker is removed (`destroyed`, owner zeroed). A trap
/// then hits the revealing unit: 2D3 from 155, D6+1 earlier, saved on the same tray and landed. Without
/// a tray (expected-value dice) the trap costs nothing — the tray path only, like Mend.
pub fn apply_reveal_step(
    statics: &[crate::unit::UnitStatic],
    state: &mut State,
    owners: &mut [i64],
    mut tray: Option<&mut crate::dice::Tray>,
) -> (Vec<Reveal>, Vec<crate::dice::Roll>) {
    let att = state.attacker;
    let (mut events, mut rolls) = (Vec::new(), Vec::new());
    if att != 1 && att != 2 {
        return (events, rolls);
    }
    for i in 0..state.markers_meta.len().min(state.objectives.len()) {
        let mk = &state.markers_meta[i];
        let Some(kind) = mk.secret.clone() else { continue };
        if mk.revealed || mk.destroyed || owners.get(i).copied() != Some(att) {
            continue;
        }
        let obj = state.objectives[i].pos;
        let mut best: Option<(usize, f64)> = None;
        for k in 0..state.units() {
            if state.player[k] != att || !can_hold_marker(state, k, state.round) {
                continue;
            }
            let gap = control_gap_in(state, k, obj);
            if best.is_none_or(|(_, g)| gap < g) {
                best = Some((k, gap));
            }
        }
        let Some((unit, _)) = best else { continue };
        state.markers_meta[i].revealed = true;
        if kind != "relic" {
            state.markers_meta[i].destroyed = true;
            owners[i] = 0;
        }
        events.push(Reveal { index: i, secret: kind.clone(), unit });
        if kind != "trap" {
            continue;
        }
        let Some(t) = tray.as_deref_mut() else { continue };
        let us = &statics[state.roster.profile[unit]];
        let (faces, hits) = crate::effect::roll_hits(t, Some(us.rules_epoch));
        rolls.push(crate::dice::Roll { kind: "attack", count: faces.len() as i64, target: 1, faces, owner: us.name.to_string() });
        let def = crate::sim::ctx_of(us, state, unit);
        let mut out = crate::dice::resolve_storm_hits_with_tray(hits, 0, false, false, &def, &us.name, t);
        rolls.extend(out.rolls.iter().cloned());
        crate::sim::land_wounds(state, unit, out.wounds);
        crate::sim::growth_from_effect(statics, state, unit, out.caused - out.wounds, us.rules_epoch, t, &mut out);
    }
    (events, rolls)
}

/// Target AI army points for both roles of an asymmetric Attack & Defend mission
/// (GF/AoF Advanced Rulebook v3.6.0 p. 26: The Raid, Smash & Grab, The Rescue grant
/// the attacker +25% points over the defender).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PointsAdvice {
    pub ai_defends: i64,
    pub ai_attacks: i64,
}

/// Rounded AI army target points for both roles from the mission's attacker points factor
/// and the human list's points. Non-positive or non-finite inputs yield `(0, 0)`.
pub fn points_advice(factor: f64, human_points: i64) -> PointsAdvice {
    if !factor.is_finite() || factor <= 0.0 || human_points <= 0 {
        return PointsAdvice { ai_defends: 0, ai_attacks: 0 };
    }
    let pts = human_points as f64;
    PointsAdvice {
        ai_defends: (pts / factor).round() as i64,
        ai_attacks: (pts * factor).round() as i64,
    }
}

/// Assigned attacker and defender slots for an Attack & Defend mission
/// (GF/AoF Advanced Rulebook v3.6.0 p. 24: the deployment roll-off winner picks
/// attacker or defender, and the opponent takes the other role).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MissionRoles {
    pub attacker: i64,
    pub defender: i64,
}

pub fn roles_assign(winner_slot: i64, other_slot: i64, winner_role: &str) -> MissionRoles {
    if winner_role == "attacker" {
        MissionRoles { attacker: winner_slot, defender: other_slot }
    } else {
        MissionRoles { attacker: other_slot, defender: winner_slot }
    }
}

/// Marker count from a mission's marker specification. Missing `"count"` defaults to 2;
/// non-numeric dice terms (such as `"d3+2"`) remain unsized until markers are placed.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum MarkerCount {
    #[default]
    Default,
    Fixed(i64),
    Unsized,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct MarkerSpec {
    pub count: MarkerCount,
    pub owned: bool,
    pub destructible: bool,
    pub carry: bool,
    pub drop_in: Option<f64>,
    pub carry_by: String,
    pub secret: bool,
    pub mobile: bool,
    pub deploy_edge: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct OwnedMeta {
    pub owned_by: i64,
    pub destructible: bool,
    pub destroyed: bool,
    pub destroyed_seq: i64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CarryMeta {
    pub drop_in: Option<f64>,
    pub attacker_only: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct MarkerMeta {
    pub owned: Option<OwnedMeta>,
    pub carry: Option<CarryMeta>,
    pub secret: bool,
    pub mobile_deploy_edge: Option<i64>,
}

/// GF/AoF Advanced Rulebook v3.6.0 pp. 24-26 (Extra Missions): initial per-marker metadata
/// in marker order from a mission's marker specification. Plain objective missions and
/// unsized dice-term counts return an empty list.
pub fn marker_metadata(spec: &MarkerSpec) -> Vec<MarkerMeta> {
    if !spec.owned && !spec.carry && !spec.mobile && !spec.secret {
        return Vec::new();
    }
    let count = match spec.count {
        MarkerCount::Default => 2,
        MarkerCount::Fixed(n) => n.max(0) as usize,
        MarkerCount::Unsized => 0,
    };
    let attacker_only = spec.carry_by == "attacker";
    (0..count)
        .map(|i| MarkerMeta {
            owned: spec.owned.then_some(OwnedMeta {
                owned_by: (i + 1) as i64,
                destructible: spec.destructible,
                destroyed: false,
                destroyed_seq: 0,
            }),
            carry: spec.carry.then_some(CarryMeta {
                drop_in: spec.drop_in,
                attacker_only,
            }),
            secret: spec.secret,
            mobile_deploy_edge: spec.mobile.then_some(spec.deploy_edge),
        })
        .collect()
}
