//! Round end and round begin in the table's wording: seize, secret reveals, relic pickups,
//! destructible markers, round/end VP, and next-round opener.

use std::rc::Rc;

use serde_json::{json, Value};

use crate::dice::{Morale, ShootResult};
use crate::io::Seams;
use crate::landing::Landing;
use crate::logline::{Category, LogLine};
use crate::mission::{apply_carry_step, apply_destroy_step, apply_reveal_step, playout_seize, vp_of, vp_score_end, vp_score_round};
use crate::rollout::cross_round;
use crate::score::control_gap_in;
use crate::state::State;
use crate::step::{step_with, Step};
use crate::unit::UnitStatic;
use crate::{CONTROL_EPS, OBJECTIVE_CONTROL_IN};

/// What the table words a round end with that the State does not hold: each side's label (`_solo_player_label`), the
/// rules cite of the seize-lock reason (`OPRApiClient.rules_cite`), and per roster key the rule that placed a unit this
/// round ("Spawn" / "Split", the unit's `origin`); a unit that arrived this round and is not listed came from Ambush.
#[derive(Default)]
pub struct RoundWords {
    pub labels: Vec<(i64, String)>,
    pub cite: String,
    pub placed_by: Vec<(String, String)>,
}

/// `_solo_player_label` (main.gd): the label the table gave `pid`, else "P<n>".
fn label_of(labels: &[(i64, String)], pid: i64) -> String {
    labels.iter().find(|(p, _)| *p == pid).map_or_else(|| format!("P{pid}"), |(_, l)| l.clone())
}

fn general(rule: &'static str, text: String) -> LogLine {
    LogLine { rule, category: Category::General, side: 0, text, detail: None }
}

/// `lock_reasons` builds `locked_near` for objective `i`: each unit that arrived this round, is neither Shaken nor an
/// Aircraft and has a base edge within 3" of it says why it cannot seize or contest, joined by "; " ("" = none).
fn lock_reasons(state: &State, i: usize, words: &RoundWords) -> String {
    let op = state.objectives[i].pos;
    let mut out: Vec<String> = Vec::new();
    for k in 0..state.units() {
        if state.alive[k] <= 0 || state.shaken[k] || state.aircraft[k] || state.ambush_arrived_round[k] != state.round
            || control_gap_in(state, k, op) > OBJECTIVE_CONTROL_IN + CONTROL_EPS
        {
            continue;
        }
        let (name, cite) = (&state.profile(k).name, &words.cite);
        out.push(match words.placed_by.iter().find(|(key, _)| key == state.key(k)) {
            Some((_, rule)) => format!("{name} was placed by {rule} this round and cannot seize or contest ({cite})"),
            None => format!("{name} arrived from Ambush this round and cannot seize or contest ({cite})"),
        });
    }
    out.join("; ")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RevealOut { pub index: usize, pub secret: String, pub unit_id: String }
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CarryOut { pub index: usize, pub unit_id: String }
#[derive(Debug, Default)]
pub struct RoundEndOut { pub lines: Vec<LogLine>, pub reveals: Vec<RevealOut>, pub carried: Vec<CarryOut>, pub owners: Vec<i64> }

/// The table's round end (`end_round_full` handles seizure and mission scoring): seize, secret reveals,
/// relic pickups, seize/lock lines, destructible markers, and round/end VP.
/// Secret `"trap"` reveals pass `tray = None` here so no trap hits are rolled inside the core;
/// the caller rolls D6+1 trap hits for every `RevealOut` with `secret == "trap"`.
pub fn end_round(state: &mut State, words: &RoundWords) -> Result<Vec<LogLine>, &'static str> {
    Ok(end_round_full(&[], state, words).lines)
}

pub fn end_round_full(statics: &[UnitStatic], state: &mut State, words: &RoundWords) -> RoundEndOut {
    let before: Vec<i64> = state.objectives.iter().map(|o| o.owner).collect();
    let mut owners = before.clone();
    playout_seize(state, &mut owners);
    // Measure arrival-lock reasons before `apply_carry_step` moves any objective onto its carrier.
    let near: Vec<String> = (0..owners.len()).map(|i| lock_reasons(state, i, words)).collect();
    let (mut lines, mut reveals, mut carried, mut hidden) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    if !state.markers_meta.is_empty() {
        let (revs, _) = apply_reveal_step(statics, state, &mut owners, None);
        for ev in revs {
            let kind = if ev.secret.is_empty() { "empty".to_string() } else { ev.secret.to_uppercase() };
            lines.push(general("secret_reveal", format!("Secret marker {} revealed by {}: {kind}", ev.index + 1, state.profile(ev.unit).name)));
            if ev.secret != "relic" {
                hidden.push(ev.index);
                if ev.index < state.objectives.len() { state.objectives[ev.index].owner = 0; }
            }
            reveals.push(RevealOut { index: ev.index, secret: ev.secret, unit_id: state.key(ev.unit).to_string() });
        }
        let c_before: Vec<i64> = state.markers_meta.iter().map(|m| m.carried_by).collect();
        apply_carry_step(state, &owners);
        for (i, mk) in state.markers_meta.iter().enumerate() {
            if c_before[i] < 0 && mk.carried_by >= 0 {
                let k = mk.carried_by as usize;
                lines.push(general("relic_carry", format!("Relic picked up by {}", state.profile(k).name)));
                carried.push(CarryOut { index: i, unit_id: state.key(k).to_string() });
            }
        }
    }
    for (i, (&was, &now)) in before.iter().zip(&owners).enumerate() {
        if now == was || hidden.contains(&i) {
            continue;
        }
        let why = if near[i].is_empty() { String::new() } else { format!(" — {}", near[i]) };
        let text = if now == 0 {
            format!("Objective {} contested — goes neutral{why}", i + 1)
        } else {
            format!("Objective {} seized by {}{why}", i + 1, label_of(&words.labels, now))
        };
        lines.push(general("objective_seize", text));
    }
    for (i, why) in near.iter().enumerate().filter(|(i, why)| !why.is_empty() && (before[*i] == owners[*i] || hidden.contains(i))) {
        lines.push(general("objective_seize", format!("Objective {}: {why}", i + 1)));
    }
    let seize_owners = owners.clone();
    if !state.markers_meta.is_empty() {
        let d_before: Vec<bool> = state.markers_meta.iter().map(|m| m.destroyed).collect();
        apply_destroy_step(&mut state.markers_meta, &mut owners, &mut state.destroy_seq);
        for (i, mk) in state.markers_meta.iter().enumerate() {
            if !d_before[i] && mk.destroyed {
                lines.push(general("mission_destroy", format!("Mission marker of P{} DESTROYED by P{} (round {})",
                    mk.owned_by, seize_owners.get(i).copied().unwrap_or(0), state.round)));
            }
        }
    }
    if &*state.scoring == "round_vp" {
        let mut vp = vp_of(state.vp.as_deref());
        let mut memo = state.vp_memo.as_deref().and_then(Value::as_object).cloned().unwrap_or_default();
        let flavour = state.vp_flavour.as_deref().cloned().unwrap_or(Value::Null);
        vp_score_round(&owners, &mut vp, &flavour, &mut memo, &state.markers_meta, state.round, state.command_epoch);
        if final_round(state.round, state.rounds_total) {
            vp_score_end(&owners, &mut vp, &flavour, state.command_epoch);
        }
        state.vp = Some(Rc::new(json!([vp[0], vp[1]])));
        state.vp_memo = Some(Rc::new(Value::Object(memo)));
        let text = format!("Mission VP after round {}: P1 {} — P2 {}", state.round, vp[0], vp[1]);
        lines.push(general("mission_vp", text));
    }
    RoundEndOut { lines, reveals, carried, owners: seize_owners }
}

/// One spell record expired at the round change (`begin_round`): its 0-based index in the unit's
/// pre-expiry `State::buffs` list, its spell name, and its scope.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExpiredBuff {
    pub index: usize,
    pub spell: String,
    pub scope: String,
}

#[derive(Debug, Default)]
pub struct RoundBeginOut {
    pub opener: i64,
    pub lines: Vec<LogLine>,
    /// Tired members before the refresh, in roster order.
    pub fatigue_resets: Vec<String>,
    /// Per unit (roster key -> expired records in ascending index order); only units that lost at
    /// least one record appear.
    pub expired_buffs: Vec<(String, Vec<ExpiredBuff>)>,
}

/// GF 3.6.1 p.1, Fatigue ends with the round. The table toggles markers, so return
/// only transitions, preserving the input order for peers and including joined heroes.
pub fn fatigue_resets<K>(members: impl Iterator<Item = (K, bool)>) -> impl Iterator<Item = K> {
    members.filter_map(|(id, tired)| tired.then_some(id))
}

/// Expire every round-scoped spell record on `state` (`!r.once && !r.game`), keeping `"once"` and
/// `"game"` records. A lent rule whose move after a volley nobody made ends too (`State::step_offered`): that move is once per round. Returns `(unit_key, expired_records)` for each unit that lost at least one.
fn expire_round_buffs(state: &mut State) -> Vec<(String, Vec<ExpiredBuff>)> {
    let mut out = Vec::new();
    let mut offers = std::mem::take(&mut state.step_offered);
    for u in 0..state.units() {
        let mut gone = Vec::new();
        let mut kept = Vec::with_capacity(state.buffs[u].len());
        for (index, r) in state.buffs[u].drain(..).enumerate() {
            let offer = offers.iter().position(|o| o.0 == u && o.1 == r).map(|at| offers.swap_remove(at));
            if offer.is_none() && (r.once || r.game) {
                kept.push(r);
            } else {
                gone.push(ExpiredBuff { index, spell: r.name.to_string(), scope: r.scope.to_string() });
            }
        }
        state.buffs[u] = kept;
        if !gone.is_empty() {
            out.push((state.key(u).to_string(), gone));
            crate::mods::sync_lent(state, u);
        }
    }
    out
}

/// Saved reply state for one human unit. Older saves used flags instead of round numbers.
pub enum ReplyMark {
    Absent,
    Legacy(bool),
    Round(i64),
}

/// GF 3.6.1 p.1, alternating activations. Re-marking the same activation does not buy
/// another answer. A remote round advance can leave the prior round's stamp in place.
pub fn replied_this_round(mark: ReplyMark, round: i64) -> bool {
    match mark {
        ReplyMark::Absent => false,
        ReplyMark::Legacy(replied) => replied,
        ReplyMark::Round(saved) => saved == round,
    }
}

/// GF Human Defense Force 3.6.1, Coordinate. The input is the friendly activation pool
/// in army order, measured from the bearer by the table's melee gap query. Preserve that
/// order for the human offer and for equal AI scores. A spent bearer is outside the pool.
pub fn coordinate_receivers(alive: bool, bearer: Option<usize>, reach: f64, gaps: &[f64]) -> Vec<usize> {
    if !alive {
        return Vec::new();
    }
    gaps.iter()
        .enumerate()
        .filter_map(|(i, &gap)| (Some(i) != bearer && gap <= reach).then_some(i))
        .collect()
}

pub struct CoordinateReservation {
    pub via_coordinate: bool,
    pub hold: i64,
    pub forced: i64,
}

/// GF Human Defense Force v3.6.1, Coordinate. Reserve the actual pick from the offer,
/// without another selection or die draw. Both seats stamp the receiver immediately.
/// A human holds the reply until it acts. The AI forces its next activation within this beat.
/// IDs are opaque and may be negative. Zero means no unit.
pub fn coordinate_reservation(offered: &[i64], chosen: i64, ai: bool) -> Option<CoordinateReservation> {
    if chosen == 0 || !offered.contains(&chosen) {
        return None;
    }
    let (hold, forced) = if ai { (0, chosen) } else { (chosen, 0) };
    Some(CoordinateReservation { via_coordinate: true, hold, forced })
}

/// GF Human Defense Force 3.6.1, Coordinate. Return the remaining hold and whether
/// to revoke the stamp. Polls have no actor. Only bypassing a still available
/// receiver forfeits the hand-off. Its own activation must keep the no-chain stamp.
pub fn coordinate_hold(id: i64, alive: bool, acted: bool, reserve: bool, actor: Option<i64>) -> (i64, bool) {
    if id == 0 || !alive || acted || reserve {
        (0, false)
    } else if actor.is_some_and(|other| other != id) {
        (0, true)
    } else {
        (id, false)
    }
}

/// GF 3.6.1 p. 1, alternating activations. An immediate activation rides
/// the bearer's turn, whose reply has already been booked.
pub fn coordinate_reply_debt(via_coordinate: bool) -> i64 {
    i64::from(!via_coordinate)
}

/// Check the anti-chain clause even with an empty pool. A dead bearer takes precedence; a bearer that started its
/// activation Shaken is refused from EPOCH_199_MARK_GRANTS (the same reading as Dash), before the empty-pool answer.
pub fn coordinate_refusal(alive: bool, via_coordinate: bool, candidates: i64, shaken: bool, rules_epoch: u32) -> &'static str {
    match (alive, via_coordinate, candidates) {
        (false, _, _) => "dead",
        (_, true, _) => "chain",
        (_, _, _) if shaken && crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) => "shaken",
        (_, _, ..=0) => "none",
        _ => "",
    }
}

/// The next round's opener (GF / AoF Advanced Rulebook v3.6.0, "Playing the Game": "On each new round the player that
/// finished activating first on the last round gets the first turn"): `finished_first` (side 1 or 2), unless it has no
/// unit on the table and the other side has one. `has_first` / `has_other` count units ON the table only: a unit still in
/// reserve is not there. The table asks it after the round-start arrivals have landed (`round_opener` door).
pub fn round_opener(finished_first: i64, has_first: bool, has_other: bool) -> i64 {
    if !has_first && has_other { 3 - finished_first } else { finished_first }
}

/// Who is on turn at a round start, asked after the round-start arrivals landed: `round_opener`, or 0 when neither side
/// has a unit on the table (GF / AoF Advanced Rulebook v3.6.0, "Playing the Game": "This continues until all units have
/// activated, at which point the round ends"; nobody can activate, so nobody is on turn).
pub fn first_turn(finished_first: i64, has_first: bool, has_other: bool) -> i64 {
    if has_first || has_other { round_opener(finished_first, has_first, has_other) } else { 0 }
}

/// GF v3.6.1 p.2 Hero and Battle Brothers, Battleborn. A Shaken joined unit rolls on the host alone.
pub fn battleborn_host(shaken: bool, attached: bool) -> bool {
    shaken && !attached
}

/// Battleborn rolls one die at round start (4+ in Battle Brothers, the printed target for aliases).
/// The owner's tray supplies it. A missing reply cannot recover the unit or draw a replacement here.
pub fn battleborn_recovered(faces: &[i64], target: i64) -> bool {
    faces.first().is_some_and(|&face| {
        crate::dice::faces_to_hits(&[face.clamp(0, 255) as u8], target.clamp(0, 255) as u8) == 1
    })
}

/// The beats at the start of every round after the first, in the order the table runs them (the round-1 opening is its
/// own path). The book fixes one step of it: Reinforcement places its copy "at the beginning of the next round after
/// Ambushers have been deployed" (army book, Reinforcement, 3.5.3). The rest happen "at the beginning of each round"
/// (Growth, Battleborn / Steadfast, the VIP Escort marker, Ambush "at the start of any round after the first"); GF / AoF
/// Advanced Rulebook v3.6.0 p.13: when several special rules trigger together and their order is unclear, if only one
/// player's rules are involved, that player chooses the sequence. Below
/// `EPOCH_136_ROUND_START_ORDER` this is the order the table always ran (`ROUND_START_BEATS_BEFORE_136`); from 136 it is the
/// owner's order (`ROUND_START_BEATS`): a growth marker only helps its owner, so recovery and the arrivals come first and a
/// unit that recovered or arrived gets its marker. One source for every seat that runs a round start.
pub const ROUND_START_BEATS: [&str; 5] = ["mobile_marker", "recovery", "ambush", "reinforcement", "growth"];
pub const ROUND_START_BEATS_BEFORE_136: [&str; 5] = ["growth", "mobile_marker", "recovery", "ambush", "reinforcement"];

/// The round-start beat order for a record stamped `rules_epoch`, asked by the table through the `round_start_beats` door.
pub fn round_start_beats(rules_epoch: u32) -> &'static [&'static str] {
    if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_136_ROUND_START_ORDER) {
        &ROUND_START_BEATS
    } else {
        &ROUND_START_BEATS_BEFORE_136
    }
}

/// Whether the round-1 opening sweeps the growth markers AFTER the Rapid Ambush arrivals (from
/// `EPOCH_136_ROUND_START_ORDER`, the same p.13 owner's order) instead of before them.
pub fn opening_growth_after_arrivals(rules_epoch: u32) -> bool {
    crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_136_ROUND_START_ORDER)
}

/// Snapshot at the Growth beat. Arrival order is already resolved by the round schedule.
#[derive(Clone, Copy, Default)]
pub struct GrowthCarrier {
    pub alive: bool,
    pub reserve: bool,
    pub attached: bool,
    pub shaken: bool,
    pub host_shaken: bool,
    /// The rule asks for most models (`growth_needs_most`) and most living models of the unit do not have it.
    pub minority: bool,
}

/// The Growth Markers rules that gate on a majority of models carrying them (GF / AoF army books 3.6.1), from
/// `EPOCH_199_MARK_GRANTS`. Precision and Piercing Growth and Frenzy have no such words: one carrier is enough.
pub fn growth_needs_most(rule: &str, epoch: u32) -> bool {
    crate::acts::rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) && matches!(rule, "Defensive Frenzy" | "Fortified Growth")
}

/// GF Alien Hives 3.6.1, Piercing Growth. One ordered rule entry on one carrier.
/// The recorded table used a literal epoch comparison, including for epoch zero.
/// No answer means no log and no award. Shaken takes precedence even at the cap.
pub fn growth_round_award(
    epoch: u32, opening: bool, carrier: GrowthCarrier, per_round: bool, before: i64, cap: i64,
) -> Option<(&'static str, i64)> {
    if !carrier.alive || carrier.reserve || !per_round
        || ((opening || carrier.attached) && epoch < crate::acts::EPOCH_73_V36)
    {
        return None;
    }
    Some(if carrier.shaken || (carrier.attached && carrier.host_shaken) {
        ("shaken", before)
    } else if carrier.minority {
        ("minority", before)
    } else if before >= cap {
        ("cap", before)
    } else {
        ("gain", before + 1)
    })
}

/// Game length (GF Advanced Rulebook v3.6.0: 4 rounds; a mission sets its own
/// count): whether round `round` is the last of a `rounds_total`-round game, so the game ends when it does.
pub fn final_round(round: i64, rounds_total: i64) -> bool {
    round >= rounds_total
}

/// Rounds still to play including `round` (1 on the final round or beyond), from the game's
/// configured length (`final_round`: GF/AoF Core Rules v3.6.1 p. 1, 4 rounds; Advanced v3.6.0
/// pp. 24-26, 4 or 6 rounds).
pub fn rounds_left(round: i64, rounds_total: i64) -> i64 {
    rounds_total.saturating_sub(round).saturating_add(1).max(1)
}

/// The side to name locally and the correction to send for an off-turn activation.
#[derive(Debug, PartialEq, Eq)]
pub struct SeatRefusal {
    pub message: String,
    pub side: i64,
    pub activated: bool,
    pub round: i64,
}

/// GF Core Rules v3.6.1 p.1, Playing the Game. The automatic two-human table
/// alternates by the turn token. Manual play and solo have no such veto.
pub fn seat_refusal(automatic: bool, on_turn: i64, owner: i64, placing: i64) -> Option<SeatRefusal> {
    (automatic && on_turn != owner).then(|| SeatRefusal {
        message: if placing != 0 {
            format!("P{placing} is still placing from Ambush.")
        } else if on_turn == 0 {
            "Wait for the round to start.".to_string()
        } else {
            format!("It is P{on_turn}'s turn")
        },
        side: on_turn,
        activated: false,
        round: 0,
    })
}

/// GF Core Rules v3.6.1 p.1, Playing the Game, p.2 Hero and Transport. Both human seats count the live table rows
/// directly. A Hero counts with its unit while that lives. A passenger counts by itself, unless its transport waits in reserve.
/// Each row is owner, activated, living models, living models of the unit it is joined to (-1 none), held in
/// reserve, its transport (-1 none, 0 deployed, 1 held in reserve).
pub fn hotseat_round(rows: &[[i64; 6]]) -> ([usize; 2], bool) {
    let mut left = [0; 2];
    for &[owner, spent, alive, host, reserve, ride] in rows {
        let host = (host >= 0).then_some(host);
        if (1..=2).contains(&owner)
            && crate::state::live_unit_eligible(spent != 0, alive, host, reserve != 0 || ride > 0, None, false)
        {
            left[(owner - 1) as usize] += 1;
        }
    }
    (left, next_on_turn(1, left[0], left[1]) == 0)
}

/// The side on turn after `just_acted` (side 1 or 2) finished an activation (GF / AoF Advanced Rulebook v3.6.0, "Playing
/// the Game": once an action is used that player's turn ends and the opponent's begins, repeating until every unit has
/// activated): the other side while it has a unit left to activate, else `just_acted` again (it keeps
/// activating), else 0 (the round is over). `left_own` / `left_other` are read after the activation.
pub fn next_on_turn(just_acted: i64, left_own: usize, left_other: usize) -> i64 {
    if left_other > 0 {
        3 - just_acted
    } else if left_own > 0 {
        just_acted
    } else {
        0
    }
}

/// Stable values for SoloController.AltStep.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i64)]
pub enum SoloTurn {
    Wait = 0,
    Reply = 1,
    Tail = 2,
    EndRound = 3,
}

/// GF v3.6.1 p.1, Playing the Game. Alternate until both sides are spent.
/// Unlike `next_on_turn`, solo can owe a reply before either side has acted
/// (the AI opens). Pay it before the tail, but only with an eligible unit.
pub fn solo_turn(pending: i64, human: i64, ai: i64) -> SoloTurn {
    match (ai > 0, pending > 0, human > 0) {
        (false, _, false) => SoloTurn::EndRound,
        (true, true, _) => SoloTurn::Reply,
        (true, false, false) => SoloTurn::Tail,
        _ => SoloTurn::Wait,
    }
}

/// The table's round begin (`_solo_end_round` after `advance_round()`, main.gd): expire round-scoped
/// spell records (`!once && !game`), then `cross_round` - the next round, every unit refreshed, the
/// opener - and "Round %d begins". `finished_first` = the side that finished activating first last
/// round (it did NOT take the last activation): it opens, unless it has no unit left on the table and the other side
/// has one (`ai_opens_next_round`, GF and AoF). With no unit on either side it stays the opener (the table names the
/// human side there; nothing can activate in that round). `None` = `cross_round`'s head count.
pub fn begin_round(statics: &[UnitStatic], state: &mut State, finished_first: Option<i64>) -> RoundBeginOut {
    let fatigue_resets = fatigue_resets(state.fatigued.iter().copied().enumerate())
        .map(|i| state.key(i).to_owned()).collect();
    let expired_buffs = expire_round_buffs(state);
    let mut opener = cross_round(statics, state, finished_first);
    let has = |side: i64| (0..state.units()).any(|k| state.player[k] == side && state.alive[k] > 0 && !state.dormant[k]);
    if finished_first.is_some() {
        opener = round_opener(opener, has(opener), has(3 - opener));
    }
    // GF v3.6.1 pp.1-2, Playing the Game and Ambush. Arrivals can change which side has
    // a unit to activate. Defer the opener and its announcement, keeping the refresh above.
    if state.dormant.contains(&true) {
        return RoundBeginOut { opener: 0, lines: Vec::new(), fatigue_resets, expired_buffs };
    }
    RoundBeginOut {
        opener,
        fatigue_resets,
        lines: vec![general("round_begin", format!("Round {} begins", state.round))],
        expired_buffs,
    }
}

/// Inputs for a standalone morale test (`step_morale`), mirroring the table's morale test. `land` (doors only): the test lands its
/// No Retreat self-wounds and its rout on the chain and says the outcome line (`Done::landings`); `human_owner` offers the owner
/// the self-wounds' allocation (`wound_alloc:morale:<unit>:0`), `alloc` its answer ("" = ask, "auto", "slot:<n>,..").
/// `charged_side` (AoF: Regiments): the side of the unit's block the enemy's charge hit (`regiment::flanking_morale`).
pub struct MoraleArgs {
    pub melee: bool, pub charged_by_enemy: bool, pub cause: Option<String>,
    pub over_in: Option<f64>, pub charge_from_in: Option<f64>, pub use_hero: bool, pub ask_hero_morale: bool,
    pub land: bool, pub human_owner: bool, pub alloc: String, pub charged_side: Option<crate::regiment::Arc>,
}
impl Default for MoraleArgs {
    fn default() -> Self {
        Self { melee: false, charged_by_enemy: true, cause: None, over_in: None, charge_from_in: None, use_hero: true, ask_hero_morale: false,
            land: false, human_owner: false, alloc: String::new(), charged_side: None }
    }
}

/// The table's once-record spend for a requested face: the roles the spend query takes and the
/// spell it keeps. Only the morale test die spends the morale once-mods; a Great Banner the test
/// did not count is kept (GF 3.6.1 pp. 1-2, Morale Tests and Limited). A rule lent once goes with the die it is for
/// (`lent::morale_roles`). Every other face spends nothing.
pub fn morale_face_spend(statics: &[UnitStatic], state: &State, i: usize, kind: &str, skip_great_banner: bool) -> (Vec<String>, &'static str) {
    let mut roles = crate::lent::morale_roles(statics, state, i, kind);
    if kind == "morale" {
        roles.insert(0, "morale".to_string());
    }
    (roles, if kind == "morale" && skip_great_banner { "Great Banner" } else { "" })
}

/// One step of a standalone morale test on supplied dice faces.
#[derive(Debug)]
pub enum MoraleStep {
    NeedRoll { index: usize, faces: usize, kind: &'static str, count: i64, target: i64, owner: String, skip_great_banner: bool, spend_roles: Vec<String>, keep_spell: &'static str, lines: Vec<LogLine> },
    NeedChoice { id: String, options: Vec<String>, owner: String, wounds: i64, lines: Vec<LogLine>, landings: Vec<Landing> },
    Done { outcome: &'static str, self_wounds: i64, already_shaken: bool, skip_great_banner: bool, lines: Vec<LogLine>, landings: Vec<Landing> },
    Refused(String),
}

/// Run one step of the core morale resolver on `state` for roster key `key` with `supplied` dice groups.
pub fn step_morale(statics: &[UnitStatic], state: &State, key: &str, args: &MoraleArgs, seams: Seams, supplied: &[Vec<u8>]) -> MoraleStep {
    let Some(i) = state.roster.keys.iter().position(|k| k == key) else { return MoraleStep::Refused("unknown unit".into()) };
    if args.ask_hero_morale && !crate::sim::unit_shaken(state, i, seams) && crate::sim::hero_morale_available(statics, state, i, seams) {
        return MoraleStep::NeedChoice { id: format!("hero_morale:{key}"), options: vec!["hero".into(), "unit".into()], owner: key.into(), wounds: 0, lines: Vec::new(), landings: Vec::new() };
    }
    let skip_gb = crate::sim::skip_great_banner(args.cause.as_deref(), seams.rules_epoch);
    let alloc_id = format!("wound_alloc:morale:{key}:0");
    let alloc_in = match crate::dangerous::parse_alloc(if args.land && args.human_owner { &args.alloc } else { "auto" }, &alloc_id) {
        Ok(a) => a,
        Err(r) => return MoraleStep::Refused(r),
    };
    match step_with(supplied, |tray| {
        let (mut st, mut shot) = (state.clone(), ShootResult::default());
        alloc_in.offer(tray, &alloc_id);
        let run = crate::sim::tray_morale_step(&mut st, statics, i, args, true, seams, tray, &mut shot);
        crate::caster_group::emit_logs(state, &st, tray);
        (run, shot, crate::dangerous::pending_alloc(tray, &alloc_id))
    }, |(_, s, _)| &s.rolls) {
        Step::NeedRoll { index, faces, kind, count, target, owner, lines, .. } => {
            let (spend_roles, keep_spell) = morale_face_spend(statics, state, i, kind, skip_gb);
            MoraleStep::NeedRoll { index, faces, kind, count, target, owner, skip_great_banner: skip_gb, spend_roles, keep_spell, lines }
        }
        Step::Done((_, _, Some(Err(bad))), ..) => MoraleStep::Refused(bad),
        Step::Done((r, _, Some(Ok(ask))), ..) => {
            let (options, lines, landings) = *ask;
            MoraleStep::NeedChoice { id: alloc_id, options, owner: key.into(), wounds: r.self_wounds, lines, landings }
        }
        Step::Done((r, _, None), lines, landings) => MoraleStep::Done {
            outcome: match r.outcome { Morale::Passed => "passed", Morale::Shaken => "shaken", Morale::Routed => "routed" },
            self_wounds: r.self_wounds, already_shaken: r.already_shaken, skip_great_banner: r.skip_great_banner, lines, landings,
        },
        Step::Refused { reason, .. } => MoraleStep::Refused(reason),
    }
}

#[cfg(test)]
#[path = "tests/step_morale.rs"]
mod morale_tests;

#[cfg(test)]
#[path = "tests/step_morale_golden_twins.rs"]
mod morale_golden_twins;

#[cfg(test)]
#[path = "tests/round_markers.rs"]
mod marker_tests;

#[cfg(test)]
mod tests {
    #[test]
    fn coordinate_only_forfeits_a_live_hold_to_another_activation() {
        use super::{coordinate_hold, coordinate_reply_debt};
        assert_eq!(coordinate_hold(-5, true, false, false, None), (-5, false));
        assert_eq!(coordinate_hold(-5, true, false, false, Some(-5)), (-5, false));
        for actor in [0, 7] {
            assert_eq!(coordinate_hold(-5, true, false, false, Some(actor)), (0, true));
            assert_eq!(coordinate_hold(-5, false, false, false, Some(actor)), (0, false));
            assert_eq!(coordinate_hold(-5, true, true, false, Some(actor)), (0, false));
            assert_eq!(coordinate_hold(-5, true, false, true, Some(actor)), (0, false));
            assert_eq!(coordinate_hold(0, true, false, false, Some(actor)), (0, false));
        }
        assert_eq!(coordinate_reply_debt(true), 0);
        assert_eq!(coordinate_reply_debt(false), 1);
    }

    #[test]
    fn coordinate_reserves_only_the_chosen_receiver_and_stamps_both_paths() {
        use super::coordinate_reservation;
        for ai in [false, true] {
            let r = coordinate_reservation(&[32, -5, 11], -5, ai).unwrap();
            assert!(r.via_coordinate);
            assert_eq!(r.hold, if ai { 0 } else { -5 });
            assert_eq!(r.forced, if ai { -5 } else { 0 });
            assert!(coordinate_reservation(&[32, 11], -5, ai).is_none());
            assert!(coordinate_reservation(&[], -5, ai).is_none());
            assert!(coordinate_reservation(&[0], 0, ai).is_none());
        }
    }

    #[test]
    fn coordinate_keeps_eligible_order_and_checks_the_bearer_first() {
        use super::{coordinate_receivers, coordinate_refusal};
        let gaps = [12.0, 0.0, 12.000_001, 4.0, f64::INFINITY, 4.0];
        assert_eq!(coordinate_receivers(true, Some(1), 12.0, &gaps), [0, 3, 5]);
        assert_eq!(coordinate_receivers(true, None, 4.0, &gaps), [1, 3, 5]);
        assert!(coordinate_receivers(false, None, 12.0, &gaps).is_empty());
        assert!(coordinate_receivers(true, None, 12.0, &[]).is_empty());
        let gate = crate::acts::EPOCH_199_MARK_GRANTS;
        assert_eq!(coordinate_refusal(false, true, 0, false, gate), "dead");
        assert_eq!(coordinate_refusal(true, true, 0, false, gate), "chain");
        assert_eq!(coordinate_refusal(true, true, 2, false, gate), "chain");
        assert_eq!(coordinate_refusal(true, false, 0, false, gate), "none");
        assert_eq!(coordinate_refusal(true, false, 1, false, gate), "");
        assert_eq!(coordinate_refusal(true, false, 2, true, gate), "shaken");
        assert_eq!(coordinate_refusal(true, false, 0, true, gate), "shaken");
        assert_eq!(coordinate_refusal(true, true, 2, true, gate), "chain");
        assert_eq!(coordinate_refusal(false, false, 2, true, gate), "dead");
        assert_eq!(coordinate_refusal(true, false, 2, true, gate - 1), "", "below 199 a Shaken bearer keeps the old answer");
    }

    use super::{begin_round, end_round, final_round, first_turn, next_on_turn, round_opener, round_start_beats, opening_growth_after_arrivals, RoundWords};
    use crate::state::{Objective, State};
    use crate::unit::UnitStatic;
    use crate::IN2M;
    use serde_json::json;
    use std::rc::Rc;

    #[test]
    fn battleborn_one_host_and_one_supplied_die() {
        assert!(super::battleborn_host(true, false));
        assert!(!super::battleborn_host(true, true));
        assert!(!super::battleborn_host(false, false));
        assert!(!super::battleborn_recovered(&[], 4));
        assert!(!super::battleborn_recovered(&[4, 6], 5));
        assert!(super::battleborn_recovered(&[5, 6], 5));
    }

    /// `four_unit_line` as a round-VP game at 2 - 3 VP: side 1 = a (0") and ah (2"), side 2 = bh (9") and b (12"),
    /// every base 1" in radius. Objective 1 at -3" (a's base edge 2" off, side 2 at least 11"); objective 2 at
    /// `obj2` inches, owned by `owner2`.
    fn board(round: i64, obj2: f64, owner2: i64) -> State {
        let mut st = crate::sim::tests::four_unit_line();
        st.player = vec![1, 1, 2, 2];
        (st.round, st.rounds_total, st.scoring, st.vp) = (round, 4, Rc::from("round_vp"), Some(Rc::new(json!([2, 3]))));
        st.objectives = vec![Objective { pos: [-3.0 * IN2M, 0.0, 0.0], owner: 0 }, Objective { pos: [obj2 * IN2M, 0.0, 0.0], owner: owner2 }];
        st
    }

    fn run(st: &mut State) -> (Vec<i64>, Vec<String>) {
        let words = RoundWords { labels: vec![(1, "P1 (Alpha)".into()), (2, "P2 (Beta)".into())], ..RoundWords::default() };
        let lines = end_round(st, &words).expect("a plain mission is ported");
        (st.objectives.iter().map(|o| o.owner).collect(), lines.into_iter().map(|l| l.text).collect())
    }

    /// Side 1 alone within 3" of objective 1, nobody near objective 2: [1, 0], one seize line and the VP line.
    #[test]
    fn a_plain_round_end_seizes_and_books_the_round_vp_in_the_tables_words() {
        let (owners, text) = run(&mut board(2, 30.0, 0));
        assert_eq!(owners, [1, 0]);
        assert_eq!(text, ["Objective 1 seized by P1 (Alpha)", "Mission VP after round 2: P1 3 — P2 3"]);
    }

    /// The last round: objective 2 at 5.5" has ah and bh within 3" (contested, side 2 loses it), and the game-end
    /// majority bonus goes to side 1 on top of its round VP.
    #[test]
    fn the_last_round_pays_the_end_bonus() {
        let (owners, text) = run(&mut board(4, 5.5, 2));
        assert_eq!(owners, [1, 0]);
        assert_eq!(text, ["Objective 1 seized by P1 (Alpha)", "Objective 2 contested — goes neutral", "Mission VP after round 4: P1 4 — P2 3"]);
    }

    /// A unit that arrived this round cannot seize or contest, and the lines say why: ah (placed by Spawn) stands near
    /// both objectives, bh (from Ambush) near objective 2. Objective 1 goes to a, its line carries ah's reason;
    /// objective 2 keeps its owner (nobody else near) and gets a line of its own naming both, in capture order. A Shaken
    /// arrival is not named, as on the table.
    #[test]
    fn a_unit_that_arrived_this_round_is_named_in_the_seize_lines() {
        let words = RoundWords { labels: vec![(1, "P1 (Alpha)".into())], cite: "GF 3.5".into(), placed_by: vec![("ah".into(), "Spawn".into())] };
        let spawn = "u was placed by Spawn this round and cannot seize or contest (GF 3.5)";
        let ambush = "; u arrived from Ambush this round and cannot seize or contest (GF 3.5)";
        for (bh_shaken, tail) in [(false, ambush), (true, "")] {
            let mut st = board(2, 5.5, 2);
            (st.scoring, st.objectives[0].pos, st.ambush_arrived_round) = (Rc::from(""), [IN2M, 0.0, 0.0], vec![-1, 2, -1, 2]);
            st.shaken[3] = bh_shaken;
            let lines = end_round(&mut st, &words).expect("a plain mission is ported");
            assert_eq!(st.objectives.iter().map(|o| o.owner).collect::<Vec<_>>(), [1, 2]);
            let want = [format!("Objective 1 seized by P1 (Alpha) — {spawn}"), format!("Objective 2: {spawn}{tail}")];
            assert_eq!(lines.into_iter().map(|l| l.text).collect::<Vec<_>>(), want);
        }
    }

    #[test]
    fn fatigue_resets_follow_roster_order_and_never_repeat() {
        let statics = [UnitStatic::default()];
        let mut st = board(1, 30.0, 0);
        st.fatigued = vec![false, true, false, true];
        let tired = [st.key(1).to_owned(), st.key(3).to_owned()];
        assert_eq!(begin_round(&statics, &mut st, Some(2)).fatigue_resets, tired);
        assert_eq!(st.fatigued, [false; 4]);
        assert!(begin_round(&statics, &mut st, Some(1)).fatigue_resets.is_empty());
    }

    /// Round 2 ends with every unit activated; side 2 finished first and opens round 3, every unit is fresh. With side
    /// 1's units all dead, side 1 finishing first still hands the opening to side 2, the side with units left.
    #[test]
    fn the_side_that_finished_first_opens_the_next_round_unless_it_has_no_unit_left() {
        let statics = [UnitStatic::default()];
        let mut st = board(2, 30.0, 0);
        st.activated = vec![true; 4];
        let res = begin_round(&statics, &mut st, Some(2));
        assert_eq!((res.opener, st.round, st.activated.clone()), (2, 3, vec![false; 4]));
        assert_eq!(res.lines.into_iter().map(|l| l.text).collect::<Vec<_>>(), ["Round 3 begins"]);
        assert!(res.expired_buffs.is_empty());
        let mut st = board(2, 30.0, 0);
        st.alive = vec![0, 0, 1, 1];
        assert_eq!(begin_round(&statics, &mut st, Some(1)).opener, 2);
        st.alive = vec![1, 1, 1, 1];
        assert_eq!(begin_round(&statics, &mut st, Some(1)).opener, 1);
    }

    #[test]
    fn a_held_reserve_defers_only_the_opener_and_its_announcement() {
        let statics = [UnitStatic::default()];
        for first in [1, 2] {
            let mut st = board(2, 30.0, 0);
            st.dormant[0] = true;
            st.alive[0] = 0;
            st.fatigued[1] = true;
            let out = begin_round(&statics, &mut st, Some(first));
            assert_eq!(out.opener, 0);
            assert!(out.lines.is_empty());
            assert_eq!(st.round, 3);
            assert_eq!(out.fatigue_resets, [st.key(1)]);
            assert_eq!(first_turn(first, true, true), first);
            assert_eq!(first_turn(first, false, true), 3 - first);
        }
    }

    #[test]
    fn the_opener_is_the_side_that_finished_first_unless_it_has_no_unit_on_the_table() {
        assert_eq!(round_opener(1, true, true), 1);
        assert_eq!(round_opener(2, true, false), 2);
        assert_eq!(round_opener(1, false, true), 2, "a wiped side yields the first turn");
        assert_eq!(round_opener(2, false, true), 1);
        assert_eq!(round_opener(1, false, false), 1, "nobody left: the side that finished first stays named");
    }

    #[test]
    fn hotseat_counts_only_unspent_living_units_outside_reserve_on_the_two_seats() {
        let mut rows = vec![[1, 0, 3, -1, 1, -1], [1, 1, 4, -1, 0, -1], [2, 0, 0, -1, 0, -1], [3, 0, 2, -1, 0, -1]];
        assert_eq!(super::hotseat_round(&rows), ([0, 0], true));
        rows.push([2, 0, 2, -1, 0, -1]);
        assert_eq!(super::hotseat_round(&rows), ([0, 1], false));
        rows.extend([[1, 0, 1, -1, 0, -1], [1, 0, 5, -1, 0, -1]]);
        assert_eq!(super::hotseat_round(&rows), ([2, 1], false));
    }

    #[test]
    fn hotseat_counts_a_hero_with_its_unit_and_a_passenger_with_its_transport() {
        let left = |row: [i64; 6]| super::hotseat_round(&[row]).0[1];
        assert_eq!(left([2, 0, 1, 5, 0, -1]), 0, "its unit lives, here or in reserve: that row counts");
        assert_eq!(left([2, 0, 1, 0, 0, -1]), 1, "the Hero is all that is left of its unit");
        assert_eq!(left([2, 0, 5, -1, 0, 1]), 0, "its transport waits in reserve");
        assert_eq!(left([2, 0, 5, -1, 0, 0]), 1, "a passenger on the table may still get out");
    }

    #[test]
    fn a_reply_mark_only_covers_its_round_unless_it_is_a_legacy_flag() {
        use super::{replied_this_round, ReplyMark};
        assert!(replied_this_round(ReplyMark::Round(2), 2));
        assert!(!replied_this_round(ReplyMark::Round(1), 2));
        assert!(replied_this_round(ReplyMark::Legacy(true), 2));
        assert!(!replied_this_round(ReplyMark::Legacy(false), 2));
        assert!(!replied_this_round(ReplyMark::Absent, 2));
    }

    #[test]
    fn solo_turn_only_pays_a_reply_with_an_eligible_unit() {
        use super::{solo_turn, SoloTurn::{EndRound, Reply, Tail, Wait}};
        assert_eq!(solo_turn(3, 0, 0), EndRound);
        assert_eq!(solo_turn(1, 1, 0), Wait);
        assert_eq!(solo_turn(1, 0, 2), Reply);
        assert_eq!(solo_turn(0, 0, 2), Tail);
        assert_eq!(solo_turn(0, 1, 2), Wait);
        assert_eq!(solo_turn(1, 1, 2), Reply);
    }

    #[test]
    fn round_start_has_no_player_on_turn() {
        for owner in [1, 2] {
            let refusal = super::seat_refusal(true, 0, owner, 0).unwrap();
            assert_eq!(refusal.message, "Wait for the round to start.");
            assert!(!refusal.activated);
            assert_eq!(refusal.round, 0);
            assert_eq!(super::seat_refusal(false, 0, owner, 0), None);
            for placing in [1, 2] {
                let named = super::seat_refusal(true, 0, owner, placing).unwrap();
                assert_eq!(named.message, format!("P{placing} is still placing from Ambush."));
            }
        }
    }

    #[test]
    fn only_the_other_seat_on_an_automatic_table_gets_a_correction() {
        use super::{seat_refusal, SeatRefusal};
        for side in [1, 2] {
            assert_eq!(seat_refusal(false, side, 3 - side, 0), None);
            assert_eq!(seat_refusal(true, side, side, 0), None);
            assert_eq!(
                seat_refusal(true, side, 3 - side, 0),
                Some(SeatRefusal {
                    side,
                    activated: false,
                    round: 0,
                    message: format!("It is P{side}'s turn"),
                })
            );
        }
    }

    #[test]
    fn the_turn_alternates_and_a_spent_side_lets_the_other_keep_activating() {
        assert_eq!(next_on_turn(1, 3, 2), 2);
        assert_eq!(next_on_turn(2, 0, 1), 1);
        assert_eq!(next_on_turn(1, 2, 0), 1, "the other side has no unit left: the same side keeps going");
        assert_eq!(next_on_turn(2, 0, 0), 0, "nobody left: the round is over");
    }

    #[test]
    fn the_first_turn_is_the_openers_and_nobody_is_on_turn_without_a_unit() {
        assert_eq!(first_turn(1, true, true), 1);
        assert_eq!(first_turn(2, true, false), 2);
        assert_eq!(first_turn(1, false, true), 2, "a wiped opener yields the first turn");
        assert_eq!(first_turn(2, false, true), 1);
        assert_eq!(first_turn(1, false, false), 0, "neither side has a unit: nobody is on turn");
    }

    #[test]
    fn growth_awards_follow_carrier_presence_and_the_opening_epoch() {
        use super::{growth_round_award, GrowthCarrier};
        let unit = GrowthCarrier { alive: true, ..Default::default() };
        let award = |epoch, opening, carrier| growth_round_award(epoch, opening, carrier, true, 2, 4);
        for epoch in [0, 72] {
            assert_eq!(award(epoch, true, unit), None);
            assert_eq!(award(epoch, false, unit), Some(("gain", 3)));
            assert_eq!(award(epoch, false, GrowthCarrier { attached: true, ..unit }), None);
        }
        assert_eq!(award(73, true, unit), Some(("gain", 3)));
        assert_eq!(award(136, true, GrowthCarrier::default()), None);
        assert_eq!(award(136, true, GrowthCarrier { reserve: true, ..unit }), None);
        assert_eq!(growth_round_award(136, false, unit, false, 2, 4), None);
        assert_eq!(growth_round_award(136, false, unit, true, 2, 2), Some(("cap", 2)));
        let hero = GrowthCarrier { attached: true, host_shaken: true, ..unit };
        assert_eq!(growth_round_award(136, false, hero, true, 2, 2), Some(("shaken", 2)));
    }

    #[test]
    fn the_round_start_beats_below_epoch_136_keep_the_tables_old_order() {
        let old = round_start_beats(crate::acts::EPOCH_135_MISSION_RESERVE_BASE);
        assert_eq!(old, ["growth", "mobile_marker", "recovery", "ambush", "reinforcement"]);
        assert!(!opening_growth_after_arrivals(crate::acts::EPOCH_135_MISSION_RESERVE_BASE), "round 1: growth, then Rapid Ambush");
    }

    #[test]
    fn the_round_start_beats_from_epoch_136_run_recovery_and_arrivals_before_growth() {
        let new = round_start_beats(crate::acts::EPOCH_136_ROUND_START_ORDER);
        assert_eq!(new, ["mobile_marker", "recovery", "ambush", "reinforcement", "growth"]);
        assert!(opening_growth_after_arrivals(crate::acts::EPOCH_136_ROUND_START_ORDER), "round 1: Rapid Ambush, then growth");
        for beats in [new, round_start_beats(0)] {
            let at = |b: &str| beats.iter().position(|x| *x == b).unwrap();
            assert!(at("ambush") < at("reinforcement"), "a Reinforcement copy is placed after Ambushers have been deployed");
        }
    }

    #[test]
    fn the_game_ends_with_its_last_round() {
        assert!(!final_round(3, 4));
        assert!(final_round(4, 4), "After 4 rounds have been played, the game ends");
        assert!(final_round(5, 4));
        assert!(!final_round(4, 6) && final_round(6, 6), "a mission's own round count");
    }

    #[test]
    fn rounds_left_counts_remaining_rounds_including_current_with_floor_one() {
        assert_eq!(super::rounds_left(1, 4), 4);
        assert_eq!(super::rounds_left(2, 4), 3);
        assert_eq!(super::rounds_left(3, 4), 2);
        assert_eq!(super::rounds_left(4, 4), 1);
        assert_eq!(super::rounds_left(5, 4), 1);
        assert_eq!(super::rounds_left(1, 6), 6);
        assert_eq!(super::rounds_left(5, 6), 2);
        assert_eq!(super::rounds_left(6, 6), 1);
        assert_eq!(super::rounds_left(1, 0), 1);
        for total in 1..=6 {
            for r in 1..=8 {
                assert_eq!(final_round(r, total), super::rounds_left(r, total) == 1);
            }
        }
    }

    #[test]
    fn round_begin_expires_round_spell_records_and_keeps_once_and_game() {
        let statics = [UnitStatic::default()];
        let mut st = board(2, 30.0, 0);
        let ledger: crate::io::PlainLedger = serde_json::from_value(json!({
            "buffs": [
                {"spell": "Once Buff", "grants_rule": "Shred", "duration": "once"},
                {"spell": "Round Buff", "def_mod": 1, "grants_rule": "Poison", "scope": "melee", "duration": "round"},
                {"spell": "Precision Target", "hit_mod": 1, "beneficiary": "attackers", "duration": "game"},
                {"spell": "Implicit Round", "hit_mod": -1}
            ]
        })).expect("valid ledger");
        let keep_only: crate::io::PlainLedger = serde_json::from_value(json!({
            "buffs": [
                {"spell": "Hold Once", "hit_mod": 1, "duration": "once"},
                {"spell": "Hold Game", "hit_mod": 1, "duration": "game"}
            ]
        })).expect("valid ledger");
        crate::io::fold_ledger(&mut st, 0, &ledger, crate::acts::EPOCH_73_V36, 1, false, -1);
        crate::io::fold_ledger(&mut st, 2, &keep_only, crate::acts::EPOCH_73_V36, 1, false, -1);
        let res = begin_round(&statics, &mut st, Some(1));
        let names: Vec<&str> = st.buffs[0].iter().map(|r| &*r.name).collect();
        assert_eq!(names, vec!["Once Buff", "Precision Target"],
            "round-scoped records must expire at round begin while once and game records survive");
        assert_eq!(st.buffs[2].len(), 2, "unit holding only once and game records keeps all of them");
        assert_eq!(res.expired_buffs, vec![(
            st.key(0).to_string(),
            vec![
                super::ExpiredBuff { index: 1, spell: "Round Buff".into(), scope: "melee".into() },
                super::ExpiredBuff { index: 3, spell: "Implicit Round".into(), scope: String::new() },
            ],
        )]);
        let res2 = begin_round(&statics, &mut st, Some(2));
        assert!(res2.expired_buffs.is_empty(), "second round_begin has no round records left to expire");
        assert_eq!(st.buffs[0].len(), 2, "once and game records survive subsequent rounds too");
    }
}
