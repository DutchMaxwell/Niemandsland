//! One-core P3: one activation as the ordered inputs the table sends, the
//! answers the core gives, the order rules on the inputs, and
//! `step_activation`, which resolves the activation through the step API.

use crate::acts::{rule_on, EPOCH_94_PARITY_BATCH};
use crate::dice::{CastDebits, CastMark, CastPayments, FreeChoice, TakedownModel, Tray};
use crate::gate::INCHES_TO_METERS;
use crate::io::{Action, Seams, SplitShot};
use crate::landing::Landing;
use crate::logline::{Category, LogLine};
use crate::model_allowance::{self, group_change, Change};
use crate::mods::LiveMod;
use crate::mv::charge_band::ChargeBand;
use crate::mv::step::{leg_crosses, MoveRules, DIFFICULT_MOVE_CAP_IN, DOOR_BAND_SLACK_IN};
use crate::mv::tier::{tier_crossings, TierKind};
use crate::rng::GodotRng;
use crate::sim::{band_parts, standing_member, ReanimationSkip, resolve_stochastic_tray_on_board, BandParts, Cover, ADVANCE, CHARGE, HOLD, REANIMATION_CHOICE, REPOSITION, RUSH};
use crate::start_rolls::StartInches;
use crate::state::State;
use crate::step::{step_with_check, step_with_check_mark, Step};
use crate::terrain::{is_difficult, Terrain};
use crate::unit::UnitStatic;

pub(crate) mod past_units;
pub(crate) mod rolled_hold;
pub(crate) mod start_step;
pub mod drag_price;
pub use drag_price::{drag_price, DragAnswer, DragAsk};
use rolled_hold::Way;
pub(crate) mod block_turn;
pub(crate) mod shaken;

/// One thing the table tells the core during an activation, in order.
#[derive(Debug, Clone, PartialEq)]
pub enum Input {
    /// "Activate" on the unit's card starts the activation.
    Begin,
    /// The declared action (`sim::HOLD` ..); `shoot` is `Some` when it shoots. `split` is split fire's aim,
    /// per (member, weapon) the target key it fires at; `None` (or empty) = the one `shoot` target.
    /// `charge` is a `sim::CHARGE`'s target key (the core lands the charge with `charge_move`, then strikes).
    /// Step 20: `no_step` = the core takes no Hit & Run step after the attack (a human bearer's player drags it).
    /// `no_defender_step` = the core takes no Hit & Run step for the charged unit (its player drags it; `EPOCH_117_DEFENDER_STEP`).
    /// `teleport` = optional Teleport / Ethereal landing centroid `[x, z]` (world metres) decided by the AI planner.
    Intent { kind: i64, shoot: Option<String>, split: Option<Vec<SplitShot>>, charge: Option<String>, no_step: bool, no_defender_step: bool, teleport: Option<[f64; 2]> },
    /// The original footprint, exclusions and origin for a live proposal. Absent for recorded centroids.
    TeleportSpace { from: crate::geom::V3, table: crate::sim::TeleportClearance, who: Vec<String> },
    /// One thrown face group, in the order the core asked for them.
    Faces(Vec<u8>),
    /// The unit's model positions after a drag (`at`) and each model's walked path this
    /// activation (world XZ metres, in the order of `at`; empty = none).
    /// `pose` (AoF: Regiments): the block's end pose, which the core checks as a block from `PENDING_EPOCH_AOFR_BLOCK_MOVE`.
    /// `free`: the players had the movement limit off, so the last step of a Charge costs nothing (`PENDING_EPOCH_PLACED_CHARGE_STEP`).
    Placed { at: Vec<[f64; 3]>, trails: Vec<Vec<[f64; 2]>>, pose: Option<BlockPose>, free: bool },
    /// "Cancel", allowed until the first die of the activation.
    Cancel,
    /// The unit left its transport by its own exit in this activation: that was its Advance (`EPOCH_199_MARK_GRANTS`).
    Exited,
    /// End after a drag under Charge without a fight. Its walk used the Charge allowance. `Some`: the enemy the drop
    /// touched (AoF: Regiments), whose band judges that walk (`Drop::reach_at`).
    MissedCharge(Option<String>),
    /// P4.0-5: one answer to a `NeedChoice`, by the choice's stable `id` and an option id. An EMPTY
    /// `option` asks the core what it is waiting for: the next answer is `ActStep::NeedChoice`.
    /// A transcript without a `Choice` keeps the core's automatic pick (the default policy).
    Choice { id: String, option: String },
    /// CC-3: one planned cast, in plan order, after the `Intent` and before the first `Faces`. The core does not resolve it yet.
    Cast(CastInput),
    /// meleefix: one melee unit's consolidation inputs from the table's AI round planner (`ConsolidatePlan`); read from
    /// `EPOCH_96_PARITY_BATCH` on, ignored below it. Absent = the core's own goal.
    Consolidate(ConsolidatePlan),
    /// D-PAR3 14a: what the table already resolved this activation before it captured the core's board, so the core does
    /// not resolve it again: `start` = the activation-start triggers (Reanimation, Surprise Attack), `dangerous` = the move's
    /// Dangerous terrain test, `beats` = the pre-attack phase. Only directly after `Begin`. `surprise` = the Surprise Attack burst
    /// alone (the start's other trigger): the seams read an absent key as `start`, so an old transcript reads as it always did.
    /// `pre_melee` = the wounds that table part dealt [the activating unit, its charge target] before the capture (its Dangerous
    /// test, casts, beats): the board holds the losses, the melee result (rules 3.6) adds them to the core's own pre-melee tally.
    /// [0, 0] = none. `wounds_start` = the activating unit's combined wounds (its models and joined heroes) at its activation start,
    /// as the table snapshotted them (a fact; `None` = no snapshot): the core counts what the unit took since from its own board
    /// (`taken_before_capture`), and `pre_melee[0]` is then the table's Dangerous wounds alone.
    /// `bounding_in` = the inches the table rolled at the start for the unit's Bounding family rule (`UnitStatic::bounding_place`:
    /// Bounding, Wolfborn, Wave-Step, Rapid Blink ...); the unit moves by them on top of its band. 0 = none rolled. Squad and joined Hero may have
    /// each their own (`StartInches`).
    Paid { start: bool, dangerous: bool, beats: bool, surprise: bool, pre_melee: [i64; 2], wounds_start: Option<i64>, bounding_in: StartInches },
    /// The activation start alone, only directly after `Begin` and followed only by `Faces` and `Choice`: the core resolves
    /// Reanimation on the fed faces and stops (`step_activation`). Surprise Attack and the start's latch clears ride the action.
    Start,
    /// The activation's casts alone, only directly after `Begin` and followed only by `Cast` (before the first die), `Faces` and
    /// `Choice`: a Hold whose start and Dangerous test the table paid, on the board as it stands; the core resolves the planned
    /// casts and stops after the cast slot (no beat, no attack, no `activated` mark, no Second Wind). The table runs the rest.
    Casts,
}

/// One push: the target unit's key, its model's slot (`state.positions` order) and where the attacker moves it. Step 29d
/// (D-29-R2): the attacker decides AFTER the dice, through the choices `push:<attacker>:<target>` (push | no) and
/// `push_to:<attacker>:<target>` (`<slot>:<x>,<y>,<z>`, world metres); a supplied `Tray::offer_push` is the same answer.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct PushInput { pub target: String, pub model: usize, pub to: [f64; 3] }

/// meleefix: what the table's goal for a melee winner's "may move up to 3 in" reads besides the board
/// (`SoloController.consolidate_after_melee_win` -> `_nearest_uncontrolled_objective`): whether the unit's side runs the
/// round planner (NML-210), the unit's task this round (`seize` with its marker index and lane spread, `fight`, or none) and
/// the greedy's inputs (the endgame spread switch and each objective's runner count, in objective order). The core reads the
/// board itself after the fight, so the goal is the table's for the state the winner really stands in.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ConsolidatePlan {
    pub unit: String,
    pub planner: bool,
    pub task: String,
    pub marker: i64,
    pub lane: bool,
    pub spread: bool,
    pub runners: Vec<i64>,
}

/// One planned cast: the planner's picks (spell, targets, boost and interference with their payers, the conduit, the
/// eligible interferers) and the table's readings (`base` = the caster's cast target, `once` = the book text's reading).
/// `seq` is the cast's 0-based ordinal in the activation (every choice id will carry it); the `*_sources` / `pools` lists
/// are `(unit key, tokens)` in spend order, `pools` per foe slot. `open`: the foe's owner may still interfere.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct CastInput {
    pub seq: i64,
    pub caster: String,
    pub spell: String,
    pub targets: Vec<String>,
    pub base: i64,
    pub threshold: i64,
    /// The part of `threshold` Spell Accumulators of other friendly units pay (`sim::cast_payers`); the caster pays the rest.
    pub lent: Vec<(String, i64)>,
    pub boost: i64,
    pub boost_sources: Vec<(String, i64)>,
    pub interference: i64,
    pub interference_sources: Vec<(String, i64)>,
    pub conduit: String,
    pub conduit_shaken: Vec<String>,
    pub pools: Vec<(i64, Vec<(String, i64)>)>,
    pub once: bool,
    pub open: bool,
}

/// The core's answer to the inputs so far. `Done` and `Cancelled` are the
/// two terminal states of an activation in the core.
#[derive(Debug)]
// One per step call, never stored in bulk: `State` by value (the plan's API) costs nothing here.
#[allow(clippy::large_enum_variant)]
pub enum ActStep {
    /// Roll `faces` dice and send them as the next `Faces`; `lines` and
    /// `landings` are only those before the starved draw. `owner` is the rolling unit's name (a label), `owner_key`
    /// its roster key (who rolls; "" when the core cannot tell, see `owner_key_of`). `strike` as `Feed::strike_roll` says it.
    /// `caster_slot` is the bearer the cast row rolled from; `caster_model` its 1-based card number when the board supplied one.
    NeedRoll { index: usize, faces: usize, kind: &'static str, count: i64, target: i64, owner: String, owner_key: String, caster_slot: Option<usize>, caster_model: Option<i64>, strike: Option<usize>, lines: Vec<LogLine>, line_casters: Vec<Option<String>>, landings: Vec<Landing>, cast_over: Option<usize>, cast_landings: Option<usize> },
    /// The activation is open and waits for the next input.
    Open,
    /// P4.0-5 / CC-9a: the core needs one answer before it can resolve (`option: ""` asked). `id` and every
    /// option are stable ids (a target unit key and `slot:<n>` model slots, or `"0".."pool"` for interference),
    /// `owner` is the roster key of the unit whose side answers. `lines` and `landings` are only those before
    /// the choice point (cumulative, like `NeedRoll`). `wounds` = how many an allocation the core opened itself places, else 0.
    /// Answer with `Input::Choice { id, option }`; `auto` = no answer to a question the core opened itself: its own pick stands.
    NeedChoice { id: String, options: Vec<String>, owner: String, wounds: i64, deadly: Vec<i64>, lines: Vec<LogLine>, line_casters: Vec<Option<String>>, landings: Vec<Landing>, parry: Option<Box<crate::parry_choice::Question>>, payers: Vec<(String, i64)>, cast_over: Option<usize>, cast_landings: Option<usize> },
    /// Input `index` breaks an order rule; `reason` is the sentence the player sees.
    Refused { index: usize, reason: String },
    /// The activation was cancelled before its first die; the state is untouched
    /// and the table puts the models back. `lines` is the one cancel sentence.
    Cancelled { lines: Vec<LogLine> },
    /// `unported`: the resolver's own `ShootResult.unported` marks (dice.rs `mark`), so a core that
    /// knows it diverged from the table says so; `[]` on a fully ported volley. `revived`: each casualty Reanimation stood back
    /// up, `(member unit, casualty ordinal at the start)` in restore order (`ShootResult.revived`, `restored_of`). `volley_fired`:
    /// a weapon rolled attacks at a declared target, or in a strike of the move (`ShootResult.struck`): the unit has shot.
    Done { state: State, lines: Vec<LogLine>, line_casters: Vec<Option<String>>, landings: Vec<Landing>, unported: Vec<&'static str>, revived: Vec<(usize, usize)>, reanimation_skip: Option<ReanimationSkip>, volley_fired: bool, speed_move: Option<i64>, cast_over: Option<usize>, cast_landings: Option<usize> },
}

/// The order rules, checked in their numbered order on each input; the error
/// is the first offending input's index and its sentence. `name` is the unit's.
pub fn order_check(name: &str, t: &[Input]) -> Result<(), (usize, String)> {
    let (mut declared, mut shot, mut rolled, mut over, mut alone, mut casts_alone) = (false, false, false, false, false, false);
    let mut last_seq: Option<i64> = None;
    let mut consolidated: Vec<&str> = Vec::new();
    for (i, x) in t.iter().enumerate() {
        let why = match x {
            _ if i == 0 && *x != Input::Begin => Some("the activation was not started".to_string()),
            Input::Begin if i > 0 => Some("the activation is already started".to_string()),
            Input::Paid { .. } if i != 1 => Some("what the table paid is said right after the start".to_string()),
            Input::Start if i != 1 => Some("the activation start alone is asked right after the start".to_string()),
            _ if alone && !matches!(x, Input::Faces(_) | Input::Choice { .. }) => Some("the activation start alone takes only dice and choices".to_string()),
            Input::Casts if !matches!(t[1..i], [] | [Input::Placed { .. } | Input::Exited] | [Input::Exited, Input::Placed { .. }]) => Some("the activation's casts alone are asked right after the start".to_string()),
            _ if casts_alone && !matches!(x, Input::Cast(_) | Input::Faces(_) | Input::Choice { .. }) => Some("the activation's casts alone take only casts, dice and choices".to_string()),
            _ if over => Some("the activation is over".to_string()),
            Input::Cancel if rolled => Some("cancel is not possible after the first die".to_string()),
            Input::Faces(_) if !declared => Some("faces before the action was declared".to_string()),
            // Reckless Piercing is decided at "Activate": its answer is given ahead and waits for the die.
            Input::Choice { id, .. } if !declared && !id.starts_with(RECKLESS_PIERCING) => Some("the choice was answered before the action was declared".to_string()),
            Input::Cast(_) if !declared => Some("a cast before the action was declared".to_string()),
            Input::Cast(_) if rolled => Some("a cast after the first die".to_string()),
            // meleefix: the planner's consolidation inputs ride with the declared action, before the first die, once per unit, so a
            // growing transcript cannot change a goal between two steps.
            Input::Consolidate(_) if !declared => Some("consolidation inputs before the action was declared".to_string()),
            Input::Consolidate(_) if rolled => Some("consolidation inputs after the first die".to_string()),
            Input::Consolidate(c) if consolidated.contains(&c.unit.as_str()) => Some(format!("consolidation inputs for {} twice", c.unit)),
            Input::Cast(c) if c.seq < last_seq.map_or(0, |p| p + 1) => Some(format!("cast seq {} is too low: seq is 0 or more and higher than the cast before", c.seq)),
            Input::TeleportSpace { .. } if !matches!(t.get(i + 1), Some(Input::Intent { teleport: Some(_), .. })) =>
                Some("landing geometry must precede a teleport destination".to_string()),
            Input::Intent { .. } if declared => Some("one action per activation".to_string()),
            Input::Placed { .. } if shot => Some(format!("{name} has already shot this round — it cannot move now")),
            Input::Intent { kind, .. } if *kind == REPOSITION => Some("not on the step path yet".to_string()),
            Input::Intent { kind, charge: None, .. } if *kind == CHARGE => Some("a charge names its target".to_string()),
            _ => None,
        };
        if let Some(reason) = why {
            return Err((i, reason));
        }
        match x {
            Input::Intent { shoot, .. } => (declared, shot) = (true, shoot.is_some()),
            Input::Start => (declared, alone) = (true, true), // the start stands for the action: its dice and choices may follow
            Input::Casts => (declared, casts_alone) = (true, true), // a Hold: its casts, their dice and their choices may follow
            Input::Faces(_) => rolled = true,
            Input::Cancel => over = true,
            Input::Cast(c) => last_seq = Some(c.seq),
            Input::Consolidate(c) => consolidated.push(c.unit.as_str()),
            _ => {}
        }
    }
    Ok(())
}

/// The start spot of each model left in `after` (a subsequence of `placed`: casualties only remove models, in order), so a cast
/// measured from the placement hands back a board whose models still stand where the activation started.
fn back_to_start(after: &[[f64; 3]], placed: &[[f64; 3]], start: &[[f64; 3]]) -> Vec<[f64; 3]> {
    let mut j = 0;
    after.iter().map(|q| {
        while j < placed.len() && placed[j] != *q {
            j += 1;
        }
        j += 1;
        start.get(j - 1).copied().unwrap_or(*q)
    }).collect()
}

/// `begin_check`'s refusal: the player-facing `reason` and the battle-log `line` the door records.
#[derive(Debug, Clone, PartialEq)]
pub struct BeginRefused {
    pub reason: String,
    pub line: LogLine,
}

/// O5 + Firefight step 7: a unit may begin only when no other unit's activation is open (`Some(a)`)
/// and the table does not mix game systems (`systems`, normalised through `rules::book`).
/// Refusals carry both a player-facing reason and a `LogLine`.
pub fn begin_check(open_elsewhere: Option<&str>, systems: &[&str]) -> Result<(), BeginRefused> {
    if let Some(a) = open_elsewhere {
        let reason = format!("Finish {a}'s activation first.");
        let line = LogLine { rule: "begin_check", category: Category::General, side: 0, text: reason.clone(), detail: None };
        return Err(BeginRefused { reason, line });
    }
    let mut books: Vec<&'static str> = systems.iter().map(|s| crate::rules::book(s).system).collect();
    books.sort_unstable();
    books.dedup();
    if books.len() > 1 {
        let reason = if books.len() == 2 {
            format!("cannot start a game with lists of two game systems ({}, {})", books[0], books[1])
        } else {
            format!("cannot start a game with lists of {} game systems ({})", books.len(), books.join(", "))
        };
        let line = LogLine { rule: "mixed_systems", category: Category::General, side: 0, text: reason.clone(), detail: None };
        return Err(BeginRefused { reason, line });
    }
    Ok(())
}

/// The table's own drop floor in inches (`main.gd` `_on_units_dropped`, the
/// `<= 0.1` skip): a model that moved no more than this did not move.
pub const DROP_FLOOR_IN: f64 = 0.1;

/// GF 3.6.1 p.1, Actions. A volley spends the action even when the player
/// rolls it by hand. A refusal leaves the action open, as does a held charge.
pub struct HumanAttackOutcome {
    pub free_roll: bool,
    pub hold_charge: bool,
    pub shot: bool,
    pub complete_and_close: bool,
}

/// The target belongs to this attempt only if the attack was handled.
/// A declined Auto volley follows the same manual path as an unsupported shot.
pub fn human_attack_outcome(melee: bool, handled: bool, target_matches: bool) -> HumanAttackOutcome {
    let free_roll = !handled && !melee;
    let complete_and_close = free_roll || (handled && target_matches);
    HumanAttackOutcome {
        free_roll,
        hold_charge: !handled && melee,
        shot: complete_and_close && !melee,
        complete_and_close,
    }
}

/// GF 3.6.1 p.1: one action per activation. Cancelling an ordinary target pick
/// spends nothing. Declining the optional shot after a move still ends that action.
pub struct HumanAttackCompletion {
    pub activate: bool,
    pub hold_fire: bool,
    pub pump: bool,
}

pub fn human_attack_completion(spent: bool, cancelled: bool, optional_shot: bool) -> HumanAttackCompletion {
    let hold_fire = cancelled && optional_shot;
    // Even an already marked attacker may have died to strike-back, leaving only the AI to act.
    let pump = !cancelled || hold_fire;
    HumanAttackCompletion { activate: pump && !spent, hold_fire, pump }
}

/// GF 3.6.1 p.1, activation order. A stale picker reports the spent activation
/// first. Only two-human automatic tables supply a turn token.
pub fn targeting_refusal(activated: bool, owner: i64, on_turn: Option<i64>) -> &'static str {
    if activated { "activated" }
    else if on_turn.is_some_and(|side| side != owner) { "turn" }
    else { "" }
}

/// GF Core Rules v3.6.1 p.1, Shaken: a Shaken unit spends its activation idle and casts no spell. `host_shaken` is
/// the host's flag and `hero_shaken` a living joined Hero's; from EPOCH_199_MARK_GRANTS the joined Hero blocks too.
pub fn shaken_idle_refusal(host_shaken: bool, hero_shaken: bool, rules_epoch: u32) -> &'static str {
    if host_shaken || (hero_shaken && rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)) {
        "Shaken units must stay idle for one activation to recover"
    } else {
        ""
    }
}

/// U23a prove-only: facts of one drag and the ordered answers of the table's guards.
#[derive(Debug, Clone, PartialEq)]
pub struct DragInput {
    pub playing: bool, pub automatic: bool, pub on_turn: i64, pub owner: i64, pub replacing: bool, pub finished: bool,
    pub arrival: bool, pub lifecycle: bool, pub open_self: bool, pub open_host: bool, pub activated: bool,
    pub enforce: bool, pub for_drag: bool, pub name: String, pub in_reserve: bool, pub mission_reserve: bool,
}
#[derive(Debug, Clone, PartialEq)]
pub struct DragAdmission {
    pub off_turn: bool, pub off_reason: &'static str, pub reserve: String, pub blocked: bool, pub drag_reason: &'static str,
}
/// GF 3.6.1 pp. 1-2 (Playing the Game: players alternate activating one unit; Activation: only a unit that has not
/// activated yet; Ambush: arrives at a round start). The live order stays: finished, replacement, arrival pool,
/// lifecycle/session, turn owner, loose post-activation drag, then unopened.
pub fn drag_admission(x: &DragInput) -> DragAdmission {
    let off_reason = if !x.playing { "not_playing" }
        else if x.replacing { "replacing" }
        else if x.arrival { "arrival" }
        else if crate::round::seat_refusal(x.automatic, x.on_turn, x.owner, 0).is_none() { "on_turn" }
        else { "turn" };
    let reserve = if !x.in_reserve { String::new() }
        else if x.mission_reserve { format!("{} is a Mission Reserve — it arrives at the start of a round after a winning arrival roll", x.name) }
        else { format!("{} is in Ambush reserve — it arrives at the start of a round, from the tray", x.name) };
    let drag_reason = if x.finished { "finished" }
        else if x.replacing { "replacing" }
        else if x.for_drag && x.arrival { "arrival" }
        else if !x.lifecycle { "not_lifecycle" }
        else if x.open_self { "open_self" }
        else if x.open_host { "open_host" }
        else if x.for_drag && crate::round::seat_refusal(x.automatic, x.on_turn, x.owner, 0).is_some() { "turn" }
        else if x.for_drag && x.activated && !x.enforce { "loose" }
        else { "unopened" };
    DragAdmission { off_turn: off_reason == "turn", off_reason, reserve,
        blocked: matches!(drag_reason, "finished" | "unopened"), drag_reason }
}

/// Membership for two distinct units, before any shot or melee validation.
/// A designated computer target has always bypassed the human seat filters.
pub fn targeting_enemy(owner: i64, other: i64, ai: bool, automatic: bool, alive: i64, reserve: bool) -> bool {
    ai || (automatic && owner != other && alive > 0 && !reserve)
}

/// GF Core 3.6.1 p.1, Shooting. A split needs distinct targets.
/// Once declared, neither pick changes until the player cancels.
#[derive(Debug, PartialEq, Eq)]
pub enum SplitTargetPick { Locked, Duplicate, Accept }

pub fn split_target_pick(declared: bool, first: i64, candidate: i64) -> SplitTargetPick {
    if declared { SplitTargetPick::Locked }
    else if first == candidate { SplitTargetPick::Duplicate }
    else { SplitTargetPick::Accept }
}

/// A foreign save can lack either printed stat (zero). The table accepts only 2+ through 6+ for both.
pub fn has_statline(quality: i64, defense: i64) -> bool {
    (2..=6).contains(&quality) && (2..=6).contains(&defense)
}

/// After losses, a surviving attached Hero keeps the unit in play (GF 3.6.1 p.2, Hero).
/// Recordings before epoch 73 checked only the host.
pub fn activation_unit_gone(host_alive: i64, heroes_alive: impl IntoIterator<Item = i64>, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        crate::unit::combined_alive(host_alive, heroes_alive) <= 0
    } else {
        host_alive == 0
    }
}

/// The Rush restriction alone. An activation supplies its effective kind, a Regroup its chosen gather.
pub fn rush_blocks_shooting(kind: i64) -> bool {
    kind == RUSH
}

/// Target-independent preview for an open human activation. Match the resolver's last placement
/// and the simulator's native (including aura) and live grants. No intent, roll or state change.
pub fn rush_shot_refusal(statics: &[UnitStatic], state: &State, si: usize, declared: i64, t: &[Input]) -> Option<String> {
    rush_shot_refusal_at(statics, state, si, declared, t, Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Default::default() }, &Terrain::default())
}

/// The kind the open placement of `t` makes of `declared`: the way walked under a rolled activation move first
/// (`rolled_hold`: a walk out and home again is a move too), else the two ends (`effective_kind`).
fn placed_kind(state: &State, si: usize, declared: i64, t: &[Input], seams: Seams, terrain: &Terrain) -> (i64, Way) {
    let placed = t.iter().rev().find_map(|x| match x { Input::Placed { at, pose, .. } => Some((at.as_slice(), *pose)), _ => None });
    // AoF: Regiments: a block that only turned has held and has not moved (`block_turn`).
    if placed.is_some_and(|(p, pose)| block_turn::turned(state, si, declared, p, pose, seams.rules_epoch).is_some()) {
        return (HOLD, Way::Unmeasured);
    }
    // A Hero's trail can end back at its start. Compare the same models as step_recorded.
    let whole = placed.and_then(|(p, _)| with_heroes(state, si, p.len(), seams.rules_epoch));
    let joined = whole.as_ref().unwrap_or(state);
    let way = rolled_hold::way(state, si, declared, t, seams, terrain);
    let kind = match way {
        Way::Stepped(..) => HOLD,
        Way::Over => declared,
        Way::Unmeasured => effective_kind(declared, &joined.positions[si], placed.map(|p| p.0)),
    };
    (kind, way)
}

/// Is the open placement of `t` a step inside the inches rolled at the start, so the unit still holds? The table asks it
/// too: its sight and aim answers follow the Hold.
pub fn stepped_on_hold(state: &State, si: usize, declared: i64, t: &[Input], seams: Seams, terrain: &Terrain) -> bool {
    matches!(placed_kind(state, si, declared, t, seams, terrain).1, Way::Stepped(..))
}

pub fn rush_shot_refusal_at(statics: &[UnitStatic], state: &State, si: usize, declared: i64, t: &[Input], seams: Seams, terrain: &Terrain) -> Option<String> {
    let (kind, rules_epoch) = (placed_kind(state, si, declared, t, seams, terrain).0, seams.rules_epoch);
    let profile = &statics[state.roster.profile[si]];
    if !rush_blocks_shooting(kind)
        || !crate::sim::rush_shooters(statics, state, si, rules_epoch).0.is_empty()
        || crate::sim::any_enemy_quick_shot_marked(state, si, rules_epoch)
    {
        return None;
    }
    Some(format!("{} rushed this activation - it cannot shoot.", profile.name))
}

/// Not moving is Hold: the core reads the declaration from the selector, never
/// from distance. ADVANCE or RUSH with no placement, or with every model within
/// `DROP_FLOOR_IN` (horizontal, the table's measure) of its start, is HOLD;
/// every other case is `declared`. A placement that does not match the unit's
/// models is not proven still, so it stays `declared` for the move check.
pub fn effective_kind(declared: i64, start: &[[f64; 3]], placed: Option<&[[f64; 3]]>) -> i64 {
    if (declared == ADVANCE || declared == RUSH) && placed.is_none_or(|p| stood_still(start, p)) {
        HOLD
    } else {
        declared
    }
}

/// AoF: Regiments (Advanced Rules v3.6.1 p.12): does unit `u` recover from Shaken as a block, which may turn in its idle activation
/// (`PENDING_EPOCH_AOFR_SHAKEN_PIVOT`)? The table asks it too, before it lets a unit recover without the core.
pub fn recovers_as_block(state: &State, u: usize, rules_epoch: u32) -> bool {
    crate::sim::whole_unit_shaken(state, u, rules_epoch) && shaken::block_at(state, u, rules_epoch).is_some()
}

/// Does every model of `placed` stand within `DROP_FLOOR_IN` (horizontal) of its `start`?
fn stood_still(start: &[[f64; 3]], placed: &[[f64; 3]]) -> bool {
    placed.len() == start.len() && placed.iter().zip(start).all(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) / INCHES_TO_METERS <= DROP_FLOOR_IN)
}

/// Is a model's trail (world XZ, metres) a way? The table sends an empty one for a model that did not walk; the floor is the drop's.
fn walked(trail: &[[f64; 2]]) -> bool {
    trail.windows(2).map(|w| (w[0][0] - w[1][0]).hypot(w[0][1] - w[1][1])).sum::<f64>() / INCHES_TO_METERS > DROP_FLOOR_IN
}

/// What a unit may move this activation per declared mode, in inches: the parts the real move
/// spends (`sim::band_parts`), one number for both. `widened_by` = the rules whose part is non-zero.
#[derive(Debug, Clone, PartialEq)]
pub struct Allowance { pub advance: f64, pub rush: f64, pub charge: f64, pub widened_by: Vec<String> }

/// The unit's `Allowance` at its activation start in `state`; Bounding is 0.0 here (gap G2).
pub fn allowance(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain) -> Allowance {
    let parts = [ADVANCE, RUSH, CHARGE].map(|k| band_parts(statics, state, state, si, k, None, 0.0, Cover::Board(terrain), seams, false));
    let grants: Vec<&str> = ["Fast", "Rapid Advance", "Rapid Rush", "Slow"].into_iter().filter(|g| crate::mods::granted(state, si, g)).collect();
    let names: [&[&str]; 8] = [&["Bounding"], &["Versatile Reach"], &["Grounded Speed"], &["Speed Feat"], &["Great Musician"], &grants, &["Rapid Charge"], &["Musician"]];
    // a Musician inch taken back with its bearer widens nothing, so only a given one is named
    let on = |i: usize| parts.iter().any(|p| {
        let v = [p.bounding, p.vr, p.gs, p.feat, p.buff, p.grant, p.rapid_mark, p.cmd][i];
        if i == 7 { v > 0.0 } else { v != 0.0 }
    });
    let mut widened_by: Vec<String> = (0..8).filter(|&i| on(i)).flat_map(|i| names[i].iter().map(|n| n.to_string())).collect();
    let mut advance = parts[0].total();
    // GF Core Rules v3.6.1 pp.1–2, Shaken and Aircraft. Idle contributes no ordinary movement.
    if rule_on(seams.rules_epoch, crate::acts::EPOCH_152_AIRCRAFT_ADVANCE) && state.aircraft[si] {
        advance = if state.shaken[si] { 30.0 } else { advance + 30.0 };
        widened_by.push("Aircraft".into());
    }
    Allowance { advance, rush: parts[1].total(), charge: parts[2].total(), widened_by }
}

/// Apply one positive increment in inches to all three bands in their original numeric type.
fn add_band_bonus<T>(raw: [T; 3], bonus: T) -> Option<[T; 3]>
where
    T: Copy + From<u8> + PartialOrd + std::ops::Add<Output = T>,
{
    (bonus > T::from(0)).then(|| raw.map(|band| band + bonus))
}

/// Human rings and drag limits start from raw whole inches. Truncate each addition separately.
/// Musician comes first, then the best Bounding reach without rolling a die.
pub fn human_preview_bands(raw: [i64; 3], musician: f64, bounding: f64) -> Option<[i64; 3]> {
    let first = add_band_bonus(raw, musician as i64);
    add_band_bonus(first.unwrap_or(raw), bounding as i64).or(first)
}

/// Simulation and recording add the bearer's Musician bonus once to the raw bands.
/// None leaves the original dictionary intact, including absent keys and integer values.
pub fn simulation_bands(raw: crate::state::Bands, bonus: f64) -> Option<[f64; 3]> {
    add_band_bonus([raw.advance, raw.rush, raw.charge.unwrap_or(raw.rush)], bonus)
}

/// The bands `[advance, rush, charge]` (inches) a unit of `system` / `faction` with `rules` is captured with: the fold of the
/// table's `move_bands_for_props` and `sim_move_bands`, for a caller without a table (self-play's list import). No spell, no
/// placement and no board, so Ethereal and Grounded Speed give what they give there.
pub fn captured_move_bands(reg: &mut crate::rules::Registries, system: &str, faction: &str, rules: &[String], rules_epoch: u32) -> [f64; 3] {
    let names: Vec<String> = rules.iter()
        .map(|r| crate::rules::movement_rule_base_name(&crate::unit::move_rule_read(reg, system, faction, r, rules_epoch)).to_string()).collect();
    let map = reg.rules_for(system);
    let row = |name: &str| map.lookup(faction, name).cloned().unwrap_or_default();
    let owned = |list: Vec<&str>| list.into_iter().map(str::to_owned).collect();
    let (delta, consumed, applied) = map.printed_movement(&names);
    let printed = PrintedMovement { delta, consumed: owned(consumed), applied: owned(applied) };
    let bands = registry_move_bands(printed, names.iter().map(|n| (n.clone(), row(n))), -1, 0, rules_epoch, [0, 0], |_| None).bands;
    let musician = crate::unit::musician_move_bonus_in(rules, map.empty, &row("Musician"));
    let raw = bands.map(|b| b as f64);
    add_band_bonus(raw, musician).unwrap_or(raw)
}

/// The final band assembly of the table's raw-props pass (`move_bands_for_props`,
/// `scripts/movement_range_controller.gd:220-226`, `NmlCore.fold_move_bands`): the active spell movement offsets join the
/// printed Advance/Rush bands, the Rush offset also feeds the Charge band, the charge-only extra is added BEFORE the
/// independent floor, and every band floors at 0. Pure arithmetic over the numbers the table already folded — it decides
/// no rule and reads no state, so a missing offset is simply 0. `[advance, rush, charge]` in inches.
pub fn fold_move_bands(advance: i64, rush: i64, charge_extra: i64, spell_advance: i64, spell_rush: i64) -> [i64; 3] {
    let advance = advance + spell_advance;
    let rush = rush + spell_rush;
    [advance.max(0), rush.max(0), (rush + charge_extra).max(0)]
}

/// Printed bonuses come first. Use each registry row's own widening verdict so that
/// opposing modifiers can cancel without silencing a contributor.
pub fn move_band_rules<'a>(printed: &'a [String], registry: &'a [String], widened: &[u8]) -> Vec<&'a str> {
    let extra = registry.iter().zip(widened).filter_map(|(name, &yes)| (yes != 0).then_some(name));
    let mut names = Vec::new();
    for name in printed.iter().chain(extra).map(String::as_str) {
        if !name.is_empty() && !names.contains(&name) { names.push(name); }
    }
    names
}

/// First pass over the printed names. A cancelled Slow is consumed but never logged.
#[derive(Default)]
pub struct PrintedMovement {
    pub delta: [i32; 3],
    pub consumed: Vec<String>,
    pub applied: Vec<String>,
}

pub struct RegistryBands {
    pub bands: [i64; 3],
    pub applied: Vec<String>,
    pub band_trace: String,
}

/// Fold ordered base names paired with their registry entries. Ask for terrain only after
/// eligibility and placement. No sample differs from a clear board: only the latter logs.
pub fn registry_move_bands(
    printed: PrintedMovement, entries: impl IntoIterator<Item = (String, crate::rules::Entry)>,
    teleport_activation: i64, activation_serial: i64, rules_epoch: u32, spell: [i64; 2],
    mut grounded: impl FnMut(f64) -> Option<bool>,
) -> RegistryBands {
    use crate::unit::{ethereal_band_gate, movement_entry, permanent_move_band_key};
    let base = crate::state::Bands::default();
    let [a, r, mut extra] = printed.delta.map(i64::from);
    let (mut advance, mut rush) = (base.advance as i64 + a, base.rush as i64 + r);
    let mut keys = printed.consumed;
    let (mut names, mut widened, mut trace) = (Vec::new(), Vec::new(), String::new());
    for (name, entry) in entries {
        let Some(key) = permanent_move_band_key(&name, &entry, &keys) else { continue };
        let (a, r) = (entry.param_i("advance_mod", 0), entry.param_i("rush_mod", 0));
        let eth = ethereal_band_gate(&name, teleport_activation, activation_serial, a, r, rules_epoch);
        if !eth.trace.is_empty() { trace = eth.trace; }
        if !eth.apply { continue; }
        let within = entry.param_f("terrain_within_in", 0.0);
        let in_terrain = if within > 0.0 {
            let verdict = grounded(within);
            if let Some(near) = verdict {
                trace = if near {
                    format!("{name}: within {}\" of terrain -> +{a}\"/+{r}\"", within as i64)
                } else {
                    format!("{name}: in the open -> no bonus")
                };
            }
            verdict.unwrap_or(false)
        } else { true };
        let charge = entry.params.get("charge_mod").map(|_| entry.param_i("charge_mod", 0));
        let delta = movement_entry(a, r, charge, entry.param_b("charge_only"), in_terrain, false, false);
        advance += delta.advance;
        rush += delta.rush;
        extra += delta.charge_extra();
        names.push(name);
        widened.push(u8::from(delta.widened));
        keys.push(key);
    }
    let bands = fold_move_bands(advance, rush, extra, spell[0], spell[1]);
    let applied = move_band_rules(&printed.applied, &names, &widened).into_iter().map(str::to_owned).collect();
    RegistryBands { bands, applied, band_trace: trace }
}

/// One AI activation's working bands against its target, the table's `_act` reading (`NmlCore.activation_bands`).
/// `reach` is the charge band without the target's Rapid Charge Mark (the adopted-charge re-gate band from
/// `EPOCH_73_V36`), `charge` with it, `charge_band` that charge with the target's Melee Shrouding folded; `shroud` is
/// the `[penalty_in, floor_in]` that applied, `None` when none did. `lines`: the band verdicts the activation logs
/// (rules-must-log; the table writes them): Grounded Speed's terrain verdict on a board, Ethereal's (rules 3.6) unplaced
/// band - the band read comes before the activation's before-attack placement, so no penalty rides it.
#[derive(Debug, Clone, PartialEq)]
pub struct ActBands {
    pub advance: f64, pub rush: f64, pub reach: f64, pub rapid_mark: f64, pub charge: f64, pub charge_band: f64, pub shroud: Option<[f64; 2]>,
    /// Advance and Rush at capture, before any activation choices or grants. A Regroup capture already sampled terrain.
    pub gather: [f64; 2],
    pub lines: Vec<String>,
    /// Where a joined Hero and his squad go each their own distance: each member's `reach`, and with a target what `charge_vs` makes of it.
    /// The charge numbers above are then those of the member with the most to spare.
    pub reach_own: Vec<(usize, f64)>, pub versus: Option<ChargeVs>,
}

/// Pass `None` to preview the chosen bands before choosing a target. No target can grant a mark or shrouding then.
/// `si`'s `ActBands` against `ti` in `state`: the `band_parts` of each mode with the activation's choices handed in.
/// `bounding_in` is the inches its Bounding roll gave (`unit::bounding_roll`; never rolled here), `feat` the Speed Feat
/// `[advance, rush]` the seat chose to spend (the core's own endgame spend stays out), `vr_in` the Versatile Reach charge
/// inches its pick took (0.0: the range half or no pick). The target's Rapid Charge grant is the core's own read inside
/// `band_parts` (`sim::rapid_charge_mark_bonus_in`); its Melee Shrouding is `target_shroud`.
#[allow(clippy::too_many_arguments)]
pub fn activation_bands(statics: &[UnitStatic], state: &State, si: usize, ti: impl Into<Option<usize>>, bounding_in: impl Into<StartInches>, feat: [f64; 2], vr_in: f64,
    seams: Seams, terrain: &Terrain) -> ActBands {
    let (ti, rolled) = (ti.into(), bounding_in.into());
    let si = standing_member(state, si, seams).unwrap_or(si);
    let us = &statics[state.roster.profile[si]];
    // Versatile Reach moves only the models that have it, where the members move by their own rules.
    let reaches = |u: usize| !model_allowance::by_member(state, u, seams.rules_epoch)
        || statics[state.roster.profile[u]].versatile_reach_charge_in.is_some();
    let own = |k: i64, u: usize| BandParts {
        feat: if u != si { 0.0 } else if k == ADVANCE { feat[0] } else { feat[1] },
        vr: if k == CHARGE && reaches(u) { vr_in } else { 0.0 },
        ..band_parts(statics, state, state, u, k, ti, rolled.of(state, si, u, seams.rules_epoch), Cover::Board(terrain), seams, false)
    };
    let distance = |k, u, parts: BandParts| group_change(state, u, seams.rules_epoch).apply(parts.total(), k);
    let at = |k: i64| model_allowance::slowest(state, si, seams.rules_epoch, |u| distance(k, u, own(k, u)));
    let (a, r, c) = (at(ADVANCE), at(RUSH), at(CHARGE));
    let (advance, rush, charge) = (own(ADVANCE, a), own(RUSH, r), own(CHARGE, c));
    let shroud = ti.and_then(|target| target_shroud(statics, state, target, seams.rules_epoch));
    let total = distance(CHARGE, c, charge);
    let raw = BandParts::raw_charge;
    let reach_own = if !model_allowance::by_member(state, si, seams.rules_epoch) && !model_allowance::varies(state, si, seams.rules_epoch) { Vec::new() } else {
        model_allowance::members(state, si, seams.rules_epoch).into_iter().map(|u| (u, raw(own(CHARGE, u)))).collect()
    };
    let versus = ti.filter(|_| !reach_own.is_empty()).map(|t| charge_vs(statics, state, si, t, ChargeBand { far_in: f64::INFINITY, own: reach_own.clone(), ..Default::default() }, seams.rules_epoch));
    let mut lines = Vec::new();
    if let Some(g) = statics[state.roster.profile[a]].grounded_speed.as_ref().filter(|_| terrain.is_valid()) {
        lines.push(if advance.gs != 0.0 || rush.gs != 0.0 {
            format!("Grounded Speed: within {}\" of terrain -> +{}\"/+{}\"", g.terrain_within_in, g.advance_mod, g.rush_mod)
        } else {
            "Grounded Speed: in the open -> no bonus".to_string()
        });
    }
    if rule_on(seams.rules_epoch, crate::acts::EPOCH_73_V36) && us.teleport.as_ref().is_some_and(|t| t.name == "Ethereal") {
        lines.push("Ethereal: not placed — no movement penalty this activation".to_string());
    }
    let mut bands = ActBands {
        gather: [advance.base, rush.base],
        advance: distance(ADVANCE, a, advance), rush: distance(RUSH, r, rush), reach: raw(charge), rapid_mark: charge.rapid_mark,
        charge: total, charge_band: shroud.map_or(total, |[pen, floor]| crate::combat::shrouded_reach(total, pen, floor)), shroud, lines, reach_own, versus,
    };
    if let Some(v) = &bands.versus {
        (bands.reach, bands.rapid_mark, bands.charge, bands.charge_band) = (v.charge - v.rapid_mark, v.rapid_mark, v.charge, v.charge_band);
    }
    bands
}

/// The Melee Shrouding `[penalty_in, floor_in]` that cuts a charge against `ti` (`None`: none applies): the captured pair,
/// dropped under army books 3.6.1 (`EPOCH_110_EDITION_361`) for a target that moved in its own activation this round when
/// every shrouding row it carries says so.
fn target_shroud(statics: &[UnitStatic], state: &State, ti: usize, rules_epoch: u32) -> Option<[f64; 2]> {
    // from 266 a granted Enhanced Shadowborn keeps the cut of a moved target, as `gate::melee_shroud_charge_in` reads it
    let kept = rule_on(rules_epoch, crate::acts::PENDING_EPOCH_SHADOWBORN_MOVED)
        && crate::buff_grants::enhanced_shadowborn(statics, state, ti, rules_epoch);
    let moved = rule_on(rules_epoch, crate::acts::EPOCH_110_EDITION_361) && statics[state.roster.profile[ti]].melee_shroud_unmoved
        && state.act_moved_round[ti] == state.round && !kept;
    crate::sim::live_darkborn(statics, state, ti, rules_epoch).map_or(state.shroud[ti], |s| s.melee).filter(|_| !moved)
}

/// A charge band of `si` against `ti` (`NmlCore.charge_vs_board`, the table's charge reads outside `_act`): `rapid_mark` the
/// target's attackers-side Rapid Charge grant as the core's charge reads it (`sim::rapid_charge_mark_bonus_in`), `charge`
/// = `band_in` + it, `charge_band` that charge cut by the target's Melee Shrouding (`shroud`, `None` when none applied);
/// `versatile` = the Versatile Reach inches that would reach it from there, in none of the bands (the pick is the caller's).
#[derive(Debug, Clone, PartialEq)]
pub struct ChargeVs {
    pub rapid_mark: f64, pub charge: f64, pub charge_band: f64, pub shroud: Option<[f64; 2]>, pub versatile: f64,
    /// Where a joined Hero and his squad go each their own distance: the charge band of each, and the numbers above are those of the one
    /// with the most to spare, `gap` inches from the target. `picked`: the caller's band of each once the bearers of Versatile Reach pick it.
    pub models: Vec<(crate::mv::step::Mover, f64)>,
    pub own: Vec<(usize, f64)>, pub picked: Vec<(usize, f64)>, pub gap: Option<f64>,
}

/// Unit `si`'s charge band against enemy `e` with `bounding_in` rolled inches, uncut: every rule of a charge at that enemy counts
/// (its attackers-side Rapid Charge grant, Versatile Reach); and the Versatile Reach inches in it.
fn charge_band_at(statics: &[UnitStatic], state: &State, si: usize, e: usize, bounding_in: f64, seams: Seams, terrain: &Terrain) -> (f64, f64) {
    let p = band_parts(statics, state, state, si, CHARGE, Some(e), bounding_in, Cover::Board(terrain), seams, false);
    (p.total(), p.vr)
}

/// `full` cut by `e`'s Melee Shrouding.
fn shrouded(statics: &[UnitStatic], state: &State, e: usize, full: f64, seams: Seams) -> f64 {
    target_shroud(statics, state, e, seams.rules_epoch).map_or(full, |[pen, floor]| crate::combat::shrouded_reach(full, pen, floor))
}

/// The longest charge unit `si` has against any living enemy (`NmlCore.charge_most`, the player's drag cap on Charge).
/// Where the members of a joined unit move by their own rules, `si` may name the squad or a Hero and the answer is that one's own.
pub fn charge_most(statics: &[UnitStatic], state: &State, si: usize, bounding_in: impl Into<StartInches>, seams: Seams, terrain: &Terrain) -> f64 {
    charge_most_for(statics, state, (si, group_change(state, si, seams.rules_epoch)), bounding_in.into(), seams, terrain)
}

fn charge_most_for(statics: &[UnitStatic], state: &State, (si, change): (usize, Change), bounding_in: StartInches, seams: Seams, terrain: &Terrain) -> f64 {
    let rolled = bounding_in.of(state, state.attached_to[si].unwrap_or(si), si, seams.rules_epoch);
    // AoF: Regiments: a block's longest Charge is judged as its named Charge is (Versatile Reach only where every member has it)
    let block = rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE) && crate::regiment::block(state, si).is_some();
    let most = |e: usize| {
        if block { return block_charge_bands(statics, state, si, e, rolled, seams, terrain).cut[1]; }
        let full = charge_band_at(statics, state, si, e, rolled, seams, terrain).0;
        shrouded(statics, state, e, change.apply(full, CHARGE), seams)
    };
    (0..state.units()).filter(|&e| state.player[e] != state.player[si] && state.alive[e] > 0 && !state.positions[e].is_empty())
        .map(most).fold(0.0, f64::max)
}

/// Movement rings from take-off, keyed by the model's number even after earlier losses.
/// Where no model changes the band the table keeps its ordinary unit preview.
pub fn mover_preview(statics: &[UnitStatic], state: &State, (member, number): (usize, i64), more: f64, seams: Seams, terrain: &Terrain) -> Option<[f64; 3]> {
    let host = state.attached_to[member].unwrap_or(member);
    let epoch = seams.rules_epoch;
    if !crate::model_allowance::varies(state, host, epoch) { return None; }
    let si = if crate::model_allowance::by_member(state, member, epoch) { member } else { host };
    let change = if crate::model_allowance::individual(state, host, epoch) {
        let slot = (0..state.wounds[member].len()).find(|&s| state.speed_model_number(member, s) == number)?;
        state.movement_change(member, slot, epoch)
    } else {
        crate::model_allowance::rigid_change(state, si, epoch)
    };
    let a = allowance(statics, state, si, seams, terrain);
    let most = charge_most_for(statics, state, (si, change), more.into(), seams, terrain);
    Some([change.apply(a.advance + more, ADVANCE), change.apply(a.rush + more, RUSH), most.max(change.apply(a.charge + more, CHARGE))])
}

/// The band a placed CHARGE is held to: the best one against an enemy it touches (the declared `target` alone when the step
/// knows it), and its Versatile Reach inches; `None` when it touches none. Melee Shrouding cuts a player's drop, and again
/// when the player names one of the touched enemies (`Drop::named`), never the step: it judges what a drop accepted, so a
/// recorded charge is not refused by the cut.
fn charge_touching(statics: &[UnitStatic], state: &State, (si, who, change): (usize, usize, Change), drop: &Drop, seams: Seams, terrain: &Terrain) -> Option<(f64, f64)> {
    let after = placed_state(state, si, &drop.placed, seams);
    (0..state.units()).filter(|&e| drop.target.map_or(state.player[e] != state.player[si], |t| t == e) && state.alive[e] > 0 && !state.positions[e].is_empty())
        .filter(|&e| crate::sim::engage_gap_in(&after, si, e, seams) <= crate::sim::MELEE_ENGAGE_IN)
        .map(|e| {
            let (full, vr) = charge_band_at(statics, state, who, e, drop.bounding_in.of(state, si, who, seams.rules_epoch), seams, terrain);
            let full = change.apply(full, CHARGE);
            (if drop.target.is_none() || drop.named { shrouded(statics, state, e, full, seams) } else { full }, vr)
        }).max_by(|a, b| a.0.total_cmp(&b.0))
}

/// AoF: Regiments: `si`'s block stands at `pose`, its files as they were (`PENDING_EPOCH_AOFR_BLOCK_MOVE`).
fn stand_block(state: &mut State, si: usize, pose: Option<BlockPose>, rules_epoch: u32) {
    let pose = pose.filter(|_| rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE));
    if let (Some(p), Some(block)) = (pose, state.regiment.get_mut(si).and_then(Option::as_mut)) {
        (block.anchor, block.facing_rad) = (p.anchor, p.facing_rad);
    }
}

/// Place the entire passenger on exit, host first and joined Heroes next, from epoch 199. A block brings its front.
pub fn stand_after_exit(state: &State, unit: &str, mut remaining: &[[f64; 3]], pose: Option<BlockPose>, seams: Seams, terrain: &Terrain) -> Option<State> {
    let si = *state.roster.index.get(unit)?;
    if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { return None; }
    let mut after = state.clone();
    for u in std::iter::once(si).chain(state.attached[si].iter().copied()) {
        let (places, rest) = remaining.split_at_checked(state.model_slots(u))?;
        after.positions[u] = places.to_vec();
        remaining = rest;
    }
    stand_block(&mut after, si, pose, seams.rules_epoch);
    // Leaving a transport is the unit's Advance for the round (`moved_round` and `act_moved_round`, both sides), stamped
    // before the sight is measured again.
    let chain: Vec<usize> = std::iter::once(si).chain(after.attached[si].iter().copied()).collect();
    for u in chain {
        after.moved_round[u] = after.round;
        after.act_moved_round[u] = after.round;
    }
    // The table stamped both directions false while aboard. The exiting models can also block other shots.
    let zones = crate::sight::zones_of_with_at(terrain, seams.shelf_sight, seams.rules_epoch);
    for (i, row) in state.los.iter().enumerate() {
        let Some(row) = row else { continue };
        let sees = |&j| crate::sight::unit_sees(&after, &zones, i, j, seams.rules_epoch);
        let fresh = row.iter().map(|(key, &old)| (key.clone(), state.roster.index.get(key).map_or(old, sees)));
        after.los[i] = Some(std::rc::Rc::new(fresh.collect()));
    }
    after.rebuild_sees();
    remaining.is_empty().then_some(after)
}

/// `state` with unit `si` (and its joined Heroes, when `placed` names them too) standing at `placed`.
pub(crate) fn placed_state(state: &State, si: usize, placed: &[[f64; 3]], seams: Seams) -> State {
    let mut after = state.clone();
    let mut at = after.positions[si].len();
    if seams.hero_attach && placed.len() == placed_chain_len(&after, si) {
        for h in after.attached[si].clone() {
            let n = after.positions[h].len();
            after.positions[h] = placed[at..at + n].to_vec();
            at += n;
        }
    }
    after.positions[si] = placed.iter().take(state.positions[si].len()).copied().collect();
    after
}

/// `si`'s `ChargeVs` against `ti` in `state` for the caller's `band` at `rules_epoch`: inches for the whole unit, or each member's own. Of
/// a joined unit whose members move by their own rules one number is the squad's, and the Hero's differs by what the two entries print.
pub fn charge_vs(statics: &[UnitStatic], state: &State, si: usize, ti: usize, band: impl Into<ChargeBand>, rules_epoch: u32) -> ChargeVs {
    let band = band.into();
    let shroud = target_shroud(statics, state, ti, rules_epoch);
    let cut = |b| shroud.map_or(b, |[pen, floor]| crate::combat::shrouded_reach(b, pen, floor));
    let printed = |u: usize| state.bands[u].charge.unwrap_or(state.bands[u].rush) + model_allowance::musician_beside_in(state, u, rules_epoch);
    // The table returns the picked distances as input. Only the final limit carries a model adjustment.
    let raw = |u: usize| if band.own.is_empty() { band.far_in + (printed(u) - printed(si)) } else { band.of(u) };
    let mut models = Vec::new();
    let separate = model_allowance::by_member(state, si, rules_epoch) || model_allowance::varies(state, si, rules_epoch);
    let mut one = |u: usize| {
        let rapid_mark = crate::sim::rapid_charge_mark_bonus_in(statics, state, u, Some(ti), CHARGE, rules_epoch);
        let (gap, charge, versatile) = crate::gate::charge_contact(state, statics, u, ti, raw(u) + rapid_mark, rules_epoch, |m, b| models.push((m, b)));
        ChargeVs { rapid_mark, charge, charge_band: cut(charge), shroud, versatile,
            models: Vec::new(), own: Vec::new(), picked: Vec::new(), gap: separate.then_some(gap) }
    };
    if !separate { return one(si); }
    let all: Vec<_> = model_allowance::members(state, si, rules_epoch).into_iter().map(|u| (u, one(u))).collect();
    let spare = |c: &ChargeVs| c.charge_band - c.gap.expect("member gap");
    let (_, best) = all.iter().max_by(|p, q| spare(&p.1).total_cmp(&spare(&q.1))).expect("a member lives");
    // Versatile Reach is picked only where nobody gets there without it.
    let versatile = if spare(best) >= 0.0 { 0.0 } else { all.iter().map(|(_, c)| c.versatile).fold(0.0, f64::max) };
    let bears = |u: usize| statics[state.roster.profile[u]].versatile_reach_charge_in.is_some();
    let picked = all.iter().map(|(u, _)| (*u, raw(*u) + if bears(*u) { versatile } else { 0.0 })).collect();
    let own = all.iter().map(|&(u, ref c)| (u, models.iter().filter(|(m, _)| m.unit == u).map(|p| p.1).fold(c.charge_band, f64::max))).collect();
    ChargeVs { versatile, picked, models, own, ..best.clone() }
}

/// One drop: the declared mode, each model's position (`state.positions` order) and each model's
/// walked path this activation (world XZ metres, same order; empty = none). Literals: `..Default::default()`.
/// `pose`: an AoF: Regiments block's end pose, which the core checks as a block from `PENDING_EPOCH_AOFR_BLOCK_MOVE`.
/// `bounding_in`: the inches rolled at the activation's start (`Input::Paid`), on top of every band. `target`: the unit a
/// CHARGE was declared at, known to the activation step; a player's drop has none, its target is the enemy it touches,
/// until the player names one of them (`named`, `Drop::against`).
#[derive(Debug, Clone, Default)]
pub struct Drop { pub mode: i64, pub placed: Vec<[f64; 3]>, pub trails: Vec<Vec<[f64; 2]>>, pub pose: Option<BlockPose>, pub bounding_in: StartInches, pub target: Option<usize>, pub named: bool, pub exited: bool,
    /// What the activation is where it is not `mode`: after its own exit a declared Rush is an Advance, and a step on a Hold is a Hold.
    pub acts: Option<i64>,
    /// AoF: Regiments: the enemy a block's Charge drop touches and names no charge at. Its band judges the walk (Melee
    /// Shrouding, the Rapid Charge grant); how the block stands to it is judged only when the charge is declared.
    pub reach_at: Option<usize>,
    /// How many points of its trail each model had walked before this drag picked it up (none: all of the trail is this drag's).
    pub gone: Vec<usize> }

impl Drop {
    /// This drop as a charge at `target`, the enemy the player names for it (`named`).
    pub fn against(self, state: &State, target: &str, seams: Seams) -> Drop {
        let t = state.roster.index.get(target).map(|&i| crate::sim::charge_target_unit(state, i, seams));
        Drop { target: t, named: t.is_some(), ..self }
    }

    /// This drop with the band of the enemy it touches (`reach_at`).
    pub fn reaching(self, state: &State, enemy: &str, seams: Seams) -> Drop {
        let at = state.roster.index.get(enemy).map(|&i| crate::sim::charge_target_unit(state, i, seams));
        Drop { reach_at: at, ..self }
    }
}

/// A regiment block's pose on the table: its front edge's centre (world metres) and the tray's Godot yaw.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct BlockPose {
    pub anchor: [f64; 3],
    pub facing_rad: f64,
    /// The ranks the block was judged with when this walk was accepted; `None` = as deep as its living models stand.
    pub ranks: Option<u8>,
    /// A Charge after a walk by hand: the front anchor and yaw the walk stood at. The Charge goes on from there (`None` = from the start).
    pub walk: Option<([f64; 3], f64)>,
}

/// `check_move`'s answer: accepted (with the overrun line when not enforced) or refused.
#[derive(Debug, Clone, PartialEq)]
pub enum Check { Ok { lines: Vec<LogLine> }, Refused { reason: String } }

/// The move check of one drop against the unit's start in `state`: (1) a declared mode, (2) one
/// position per model, (3) every model's walked path (its trail when it has 2+ points, which must
/// run from its start to its placed position within 0.01"; else the straight segment from start to end once the model
/// moved more than `DROP_FLOOR_IN`), plus every climb its legs pay, within the mode's allowance (+0.01" float noise), at
/// most 6" for every model once any model's path crosses Difficult terrain or the unit carries the Difficult debuff (not
/// for Flying or Strider). An
/// overrun is refused with the O3 sentence when `enforce`, else accepted with that sentence as one log line.
/// The model count of a placement that also moves the unit's joined heroes: the host's models, then each attached
/// hero's in `attached` order (the table's `get_alive_models_with_attached`).
pub fn placed_chain_len(state: &State, si: usize) -> usize {
    state.positions[si].len() + state.attached[si].iter().map(|&h| state.positions[h].len()).sum::<usize>()
}

/// Heightfield plan steps 13 / 13b: the inches a walked path (world XZ metres) drops down the cliffs of a tier board, or
/// `None` when it crosses a cliff it may not. A tier edge without a ladder is a sheer face: never climbed; a DROP of up to
/// 3 in is regular movement where the book prints drops (`drops`: gff / aofs, BG36 p.15) and counts its height (D4), every
/// other drop is refused. A leg through a grid vertex, where the segment test sees no edge, counts as the cliff it grazed
/// when the tier level changes on it with no ladder. A flat board has no edges and no levels: `Some(0.0)`. With `jumps`
/// (the skirmish Jumping rule) a drop over 3 in and up to 6 in is a jump: it is listed in the second field and its height
/// is not counted in the first.
///
/// Plan step 27-pre-R R2: `floor_y` (the walker's start height, world metres; `Some` from `EPOCH_107_RUIN_LEDGES`) adds
/// the drops off a free ruin's floors (`Terrain::slab_drops`) to the same walk-ordered edges, so every band above applies.
fn cliff_drop_in(terrain: &Terrain, path: &[[f64; 2]], drops: bool, jumps: bool, floor_y: Option<f64>) -> Option<(f64, Vec<Jump>)> {
    let at = |p: [f64; 2]| [p[0] / terrain.in2m(), p[1] / terrain.in2m()];
    // Every cliff the path takes, in walking order.
    let mut ev: Vec<Edge> = Vec::new();
    let mut walked = 0.0;
    for w in path.windows(2) {
        let (a, b) = (at(w[0]), at(w[1]));
        let hits = tier_crossings(a, b, terrain.tier_edges());
        let cliffs: Vec<_> = hits.iter().filter(|c| c.kind == TierKind::Cliff).collect();
        let (la, lb) = (terrain.tier_in_at(a[0], a[1]), terrain.tier_in_at(b[0], b[1]));
        let grazed = cliffs.is_empty() && la != lb && !hits.iter().any(|c| c.kind == TierKind::Ladder);
        // (rise of the step, down?, where on the leg) per cliff the leg takes
        let steps: Vec<(f64, bool, f64)> = if grazed { vec![((la - lb).abs(), la > lb, 0.5)] } else { cliffs.iter().map(|c| (c.dy_in, c.down, c.t)).collect() };
        let (d, len) = ([w[1][0] - w[0][0], w[1][1] - w[0][1]], (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]));
        for (dy, down, t) in steps {
            ev.push(Edge { s: walked + len * t, dy, down, at: [w[0][0] + d[0] * t, w[0][1] + d[1] * t], dir: [d[0] / len.max(1e-12), d[1] / len.max(1e-12)] });
        }
        walked += len;
    }
    if let Some(y) = floor_y {
        ev.extend(terrain.slab_drops(path, y).into_iter().map(|d| Edge { s: d.s, dy: d.dy_in, down: true, at: d.at, dir: d.dir }));
        ev.sort_by(|a, b| a.s.total_cmp(&b.s));
    }
    let (mut dropped, mut jumped) = (0.0, Vec::new());
    let mut k = 0;
    while k < ev.len() {
        let Edge { s, dy, down, at, dir } = ev[k];
        // A gap (3.6 skirmish p.15): down an edge and straight back up to the same height - a jump across, one die per inch of
        // width (1 in free); the gap's depth is never walked.
        if let (true, true, Some(&Edge { s: s2, dy: dy2, down: false, .. })) = (jumps, down, ev.get(k + 1)) {
            if (dy2 - dy).abs() < 1e-6 {
                if let crate::mv::jump::JumpKind::Jump { dice } = crate::mv::jump::gap_kind((s2 - s) / terrain.in2m()) {
                    jumped.push(Jump { dy, dice, gap_in: Some((s2 - s) / terrain.in2m()), at, dir });
                }
                k += 2;
                continue;
            }
        }
        // the plain-drop band read where the jump band is read (`mv::jump::drop_kind`, with its tolerance): a floor's
        // 3.00000014 in (float32 heights) is the 3 in drop it was built as, not a cliff (found by the R3 ruin e2e)
        if drops && down && matches!(crate::mv::jump::drop_kind(dy), crate::mv::jump::JumpKind::Free) {
            dropped += dy;
        } else if let (true, true, crate::mv::jump::JumpKind::Jump { dice }) = (jumps, down, crate::mv::jump::drop_kind(dy)) {
            jumped.push(Jump { dy, dice, gap_in: None, at, dir });
        } else {
            return None;
        }
        k += 1;
    }
    Some((dropped, jumped))
}

/// One cliff a walked path takes: metres walked to it, its rise (in), down?, where (world XZ) and the leg's direction.
#[derive(Debug, Clone, Copy)]
struct Edge { s: f64, dy: f64, down: bool, at: [f64; 2], dir: [f64; 2] }

/// One jump on a walked path: its height (in; a gap's depth), its dice before Strider, a gap's width (in), where the path
/// crosses the (first) edge and the path's direction there (world XZ).
#[derive(Debug, Clone, Copy)]
struct Jump { dy: f64, dice: u32, gap_in: Option<f64>, at: [f64; 2], dir: [f64; 2] }

/// Ruling D13: where model `m` of unit `si` lands when its jump at `j` fails - the first legal spot on its own path past the
/// edge, from where its base clears the edge out to 2 in from it: on the low side, not solid, overlapping no other model
/// (its unit's others where `placed` puts them, every other unit where it stands). `None`: no room, the jump is refused.
fn jump_foot(state: &State, si: usize, m: usize, terrain: &Terrain, placed: &[[f64; 3]], j: &Jump) -> Option<[f64; 3]> {
    let (r, i2m) = (state.radii[si][m], terrain.in2m());
    // the height the model drops from: the tier behind the edge, or - off a ruin's floor (27-pre-R), where the tier grid is
    // flat - the ground past the edge plus the drop; on a tier cliff both are the same height
    let past = terrain.tier_in_at(j.at[0] / i2m + j.dir[0] * 0.01, j.at[1] / i2m + j.dir[1] * 0.01);
    let high = terrain.tier_in_at(j.at[0] / i2m - j.dir[0] * 0.01, j.at[1] / i2m - j.dir[1] * 0.01).max(past + j.dy);
    let clear = |p: [f64; 2], q: [f64; 3], rq: f64| (p[0] - q[0]).hypot(p[1] - q[2]) >= r + rq - 1e-6;
    (0..=40).map(|k| r + 0.01 * i2m + k as f64 * 0.05 * i2m).take_while(|&d| d <= 2.0 * i2m + 1e-9).find_map(|d| {
        let p = [j.at[0] + j.dir[0] * d, j.at[1] + j.dir[1] * d];
        let low = terrain.tier_in_at(p[0] / i2m, p[1] / i2m);
        let free = !terrain.solid_at(p[0] / i2m, p[1] / i2m) && low < high - 0.01
            && placed.iter().enumerate().filter(|&(k, _)| k != m).all(|(k, q)| clear(p, *q, state.radii[si].get(k).copied().unwrap_or(r)))
            && (0..state.positions.len()).filter(|&u| u != si && state.alive[u] > 0)
                .all(|u| state.positions[u].iter().zip(state.radii[u].iter()).all(|(q, &rq)| clear(p, *q, rq)));
        free.then_some([p[0], low * i2m, p[1]])
    })
}

/// The dice one model rolls for its jumps: one per inch begun, halved rounding up with Strider.
fn jump_dice_for(state: &State, si: usize, jumps: &[Jump]) -> u32 {
    let strider = state.profile(si).special_rules.iter().any(|r| r == "Strider");
    jumps.iter().map(|j| crate::mv::jump::jump_dice(j.dice, false, strider)).sum()
}

/// Whether the skirmish Jumping rule holds for unit `si` at this epoch (the books that print drops).
/// Plan step 27-pre-R R2: the walker's height for the ruin-floor ledges (`cliff_drop_in`'s `floor_y`), from
/// `EPOCH_107_RUIN_LEDGES` on; `None` below it, so a record before it replays without them.
fn ruin_floor_y(seams: Seams, at: &[f64; 3]) -> Option<f64> {
    rule_on(seams.rules_epoch, crate::acts::EPOCH_107_RUIN_LEDGES).then_some(at[1])
}

/// The inches of the slab drops on `path` that the ledges charge already (`EPOCH_164_CLIMB_LEDGES`).
fn slab_priced_in(terrain: &Terrain, path: &[[f64; 2]], floor_y: Option<f64>, seams: Seams) -> f64 {
    let Some(y) = floor_y.filter(|_| rule_on(seams.rules_epoch, crate::acts::EPOCH_164_CLIMB_LEDGES)) else { return 0.0 };
    terrain.slab_drops(path, y).into_iter()
        .filter(|d| d.dy_in > crate::mv::cost::CLIMB_FREE_IN + 1e-6 && d.dy_in <= crate::mv::cost::LEDGE_CLIMB_MAX_IN + 1e-3).map(|d| d.dy_in).sum()
}

fn jumps_on(state: &State, si: usize, seams: Seams) -> bool {
    state.book(si).vertical_moves && rule_on(seams.rules_epoch, crate::acts::EPOCH_100_SKIRMISH_JUMP)
}

/// The jumps a drop that `check_move` accepts asks of unit `si`: per host model (`state.positions` order) that jumps, its
/// dice, the inches it jumps down (a fall's height, step 17) and where it lands if it falls (`jump_foot`, ruling D13; the
/// first jump's foot). Flying never jumps; empty below the Jumping epoch and in every book without drops.
pub fn jump_dice_of(state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop) -> Vec<(usize, u32, f64, [f64; 3])> {
    if !jumps_on(state, si, seams) || aircraft_passage(state.aircraft[si], seams.rules_epoch) || state.profile(si).special_rules.iter().any(|r| r == "Flying") {
        return Vec::new();
    }
    state.positions[si].iter().zip(&drop.placed).enumerate().filter_map(|(i, (a, b))| {
        let path = walked_path([a[0], a[2]], [b[0], b[2]], drop.trails.get(i).filter(|t| t.len() >= 2));
        let jumps = cliff_drop_in(terrain, &path, true, true, ruin_floor_y(seams, a))?.1;
        let dice = jump_dice_for(state, si, &jumps);
        let foot = jump_foot(state, si, i, terrain, &drop.placed, jumps.first()?)?;
        (dice > 0).then(|| (i, dice, jumps.iter().map(|j| j.dy).sum(), foot))
    }).collect()
}

/// Every throw the way of model `i` of `drop` asks for, in whole dice: the Dangerous test, the jump, and the fall when it fails (one roll for
/// all its drops together). Whoever compares two ways compares these lists, so a throw a way can ask for one day belongs in here.
pub(crate) fn throws_of(state: &State, si: usize, seams: Seams, t: &Terrain, drop: &Drop, i: usize) -> Vec<(&'static str, u32)> {
    let own: Vec<_> = drop.trails.iter().enumerate().map(|(k, w)| if k == i { w.clone() } else { Vec::new() }).collect();
    let tested = crate::mv::step::placed_landing(state, si, t, &own, 0.0, seams.hero_attach, seams.rules_epoch).dangerous.get(i) == Some(&true);
    let jumps = jump_dice_of(state, si, seams, t, drop).into_iter().filter(|j| j.0 == i).flat_map(|(_, dice, fall_in, _)| [("jump", dice), ("fall", crate::mv::jump::inches_up(fall_in))]);
    tested.then_some(("dangerous", 1)).into_iter().chain(jumps).collect()
}

/// L-RF1 (GF BG 3.6 p.11-12: a building is Impassable): does a walked path (world XZ metres) touch a solid tier cell? Sampled
/// every 0.1 in, so a leg through a house corner, where the cliff test sees no crossing, counts too. No solid cell: `false`.
fn enters_solid(terrain: &Terrain, path: &[[f64; 2]]) -> bool {
    let m = terrain.in2m();
    if !terrain.has_solid() || m <= 0.0 {
        return false; // a board without solid cells (and a bare `Terrain::default`, scale 0) has nothing to sample
    }
    path.windows(2).any(|w| {
        let d = [w[1][0] - w[0][0], w[1][1] - w[0][1]];
        let n = (d[0].hypot(d[1]) / m / 0.1).ceil().max(1.0) as usize;
        (0..=n).any(|k| { let f = k as f64 / n as f64; terrain.solid_at((w[0][0] + d[0] * f) / m, (w[0][1] + d[1] * f) / m) })
    })
}

/// A model's walked path for the move check (world XZ metres): its trail when it has 2+ points, else (R3: no chord bypass)
/// the straight segment [start, end] once it moved past the drop floor; a model that stayed has none.
fn walked_path(a: [f64; 2], b: [f64; 2], trail: Option<&Vec<[f64; 2]>>) -> Vec<[f64; 2]> {
    match trail {
        Some(t) => t.clone(),
        None if (a[0] - b[0]).hypot(a[1] - b[1]) / INCHES_TO_METERS > DROP_FLOOR_IN => vec![a, b],
        None => Vec::new(),
    }
}

/// GF p.11: Difficult terrain caps the WHOLE unit once any model's path crosses it (or the unit carries the Difficult
/// debuff); Flying and Strider ignore it (read as `mv::step` reads them). `paths` = per model, world XZ metres; `who` = the member each
/// one belongs to (`model_allowance::owners`), empty where `si` answers for all.
pub(crate) fn difficult_caps(state: &State, si: usize, who: &[usize], terrain: &Terrain, paths: &[Vec<[f64; 2]>], rules_epoch: u32) -> bool {
    let held = |u: usize| !has(state, u, "Flying") && !has(state, u, "Strider");
    let of = |i: usize| who.get(i).map_or_else(|| held(si), |&u| held(u) && walks(&paths[i]));
    (if who.is_empty() { held(si) } else { who.iter().any(|&u| held(u)) }) && meets_difficult(state, si, terrain, paths, rules_epoch, of)
}

/// A joined model that only stands in the wood has moved through nothing.
fn walks(path: &[[f64; 2]]) -> bool {
    path.windows(2).map(|w| (w[0][0] - w[1][0]).hypot(w[0][1] - w[1][1])).sum::<f64>() / INCHES_TO_METERS > crate::mv::step::STANDS_IN
}

fn has(state: &State, u: usize, rule: &str) -> bool {
    state.profile(u).special_rules.iter().any(|r| r == rule)
}

/// Would the paths of the models `of` be held to the cap with neither Flying nor Strider?
fn meets_difficult(state: &State, si: usize, terrain: &Terrain, paths: &[Vec<[f64; 2]>], rules_epoch: u32, of: impl Fn(usize) -> bool) -> bool {
    let crosses = |t: &Vec<[f64; 2]>, r: &f64| {
        let leg: Vec<[f32; 2]> = t.iter().map(|p| terrain.to_inch([p[0] as f32, 0.0, p[1] as f32])).collect();
        leg_crosses(&leg, *r, terrain, is_difficult, rules_epoch)
    };
    // A bare `Terrain::default` has scale 0: an endless leg to sample, and no ground on it (as `enters_solid`).
    paths.iter().zip(&state.radii[si]).enumerate().any(|(i, (t, r))| of(i) && terrain.in2m() > 0.0 && crosses(t, r))
        || crate::mods::granted_terrain_debuff(state, si, crate::mods::DIFFICULT_TERRAIN_GRANT, crate::acts::EPOCH_27_TERRAIN_DEBUFF)
}

/// Does `check_move` hold this drop to the 6" Difficult cap? The same paths and the same test, read without the
/// refusals, so the table's drag band shrinks exactly where the drop check would cap it (a display question only).
pub fn drop_difficult(state: &State, si: usize, terrain: &Terrain, drop: &Drop, seams: Seams) -> bool {
    drop_difficult_left(state, si, terrain, drop, &[], seams).is_some()
}

/// How far the models in the hand may go on together under that cap: the least any of them has left, each after its own rolled inches.
/// `spent_in` = what each model had walked when it was picked up, below 0 = not in the hand; empty = all that walk, from their start.
pub fn drop_difficult_left(state: &State, si: usize, terrain: &Terrain, drop: &Drop, spent_in: &[f64], seams: Seams) -> Option<f64> {
    let si = standing_member(state, si, seams).unwrap_or(si);
    let who = model_allowance::owners(state, si, drop.placed.len(), seams.rules_epoch);
    let whole = with_heroes(state, si, drop.placed.len(), seams.rules_epoch);
    let state = whole.as_ref().unwrap_or(state);
    if aircraft_passage(state.aircraft[si], seams.rules_epoch) { return None; }
    let paths: Vec<Vec<[f64; 2]>> = state.positions[si].iter().zip(&drop.placed).enumerate()
        .map(|(i, (a, b))| walked_path([a[0], a[2]], [b[0], b[2]], drop.trails.get(i).filter(|t| t.len() >= 2)))
        .collect();
    let first: Vec<f64> = (0..paths.len()).map(|i| start_step::own_move_in(
        drop.bounding_in.of(state, si, who.get(i).copied().unwrap_or(si), seams.rules_epoch), seams.rules_epoch)).collect();
    let rest = start_step::rest(state, si, &who, terrain, &paths, &first, seams);
    let spent = |i: usize| if spent_in.is_empty() { walks(&paths[i]).then_some(0.0) } else { spent_in.get(i).copied().filter(|s| *s >= 0.0) };
    let least = (0..first.len()).filter_map(|i| Some(first[i] - spent(i)?)).reduce(f64::min).unwrap_or(0.0);
    difficult_caps(state, si, &who, terrain, &rest, seams.rules_epoch).then_some((DIFFICULT_MOVE_CAP_IN + least).max(0.0))
}

/// GF Core Rules v3.6.1 p.2, Aircraft. Earlier recordings retain the ground checks on a placed flight.
pub fn aircraft_passage(aircraft: bool, epoch: u32) -> bool {
    aircraft && rule_on(epoch, crate::acts::EPOCH_154_AIRCRAFT_PASSAGE)
}

const AIRCRAFT_ADVANCE_ONLY: &str = "Aircraft may only Advance.";

// Project each pickup on the start-to-end line. A collinear reversal is not forward flight.
fn straight_flight(path: &[[f64; 2]]) -> bool {
    let (a, b) = (path[0], path[path.len() - 1]);
    let (x, z) = (b[0] - a[0], b[1] - a[1]);
    let (len, tol) = (x.hypot(z), PLAYER_DROP_SLACK_IN * INCHES_TO_METERS);
    let mut furthest = 0.0_f64;
    path.iter().all(|p| {
        let (dx, dz) = (p[0] - a[0], p[1] - a[1]);
        if len <= tol { return dx.hypot(dz) <= tol; }
        let along = (dx * x + dz * z) / len;
        furthest = furthest.max(along);
        (dx * z - dz * x).abs() <= tol * len && along + tol >= furthest
    })
}

/// Float noise of the distance check, in inches (the trail arrives as f32 world points).
pub(crate) const MOVE_NOISE_IN: f64 = 1e-3;
/// A player's own drop: the book gives no tolerance, 0.01" is float noise only.
pub(crate) const PLAYER_DROP_SLACK_IN: f64 = 0.01;

/// How far a placed model may stand from where the block's end pose puts it (our tray-layout slack).
const PLACED_OFF_POSE_IN: f64 = 0.1;
/// The rounding of a pose on its way through the table (metres, radians): a block within it has not moved.
const UNMOVED: f64 = 1e-6;

/// The check of a PLAYER's drop (`NmlCore.check_move`, `CoreActivation.place`): the allowance plus float noise, no more.
pub fn check_move(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, enforce: bool) -> Check {
    check_move_ways(statics, state, si, seams, terrain, drop, enforce).0
}

/// `check_move`, and where models went round other units (`past_units`) the trail of each model, world XZ metres; no trails where all
/// went as drawn.
pub fn check_move_ways(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, enforce: bool) -> (Check, Vec<Vec<[f64; 2]>>) {
    if drop.exited && enforce && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return (Check::Refused { reason: exited_refusal(&statics[state.roster.profile[si]].name) }, Vec::new());
    }
    let whole = drop.pose.is_none().then(|| with_heroes(state, si, drop.placed.len(), seams.rules_epoch)).flatten();
    let board = whole.as_ref().unwrap_or(state);
    let judged = |drop: &Drop| check_move_within(statics, state, board, si, seams, terrain, drop, enforce, PLAYER_DROP_SLACK_IN, &mut Walk::default());
    let me = standing_member(state, si, seams).unwrap_or(si);
    let drawn = judged(drop);
    // A drop that breaks another rule is refused for that one, whoever is in the way.
    if matches!(drawn, Check::Refused { .. }) { return (drawn, Vec::new()); }
    match past_units::ask(statics, state, board, me, seams, terrain, drop, enforce, |d| matches!(judged(d), Check::Ok { .. })) {
        None => (drawn, Vec::new()),
        Some(Err(v)) => {
            let name = |u: usize| &statics[state.roster.profile[u]].name;
            (Check::Refused { reason: format!("{}: {} is in the way. No way round was found - if you see one, draw it by hand.", name(me), name(v)) }, Vec::new())
        }
        Some(Ok(past)) => match if past.detour { judged(&past.drop) } else { drawn } {
            Check::Ok { lines } => (Check::Ok { lines: past.lines.into_iter().chain(lines).collect() }, if past.detour { past.drop.trails } else { Vec::new() }),
            refused => (refused, Vec::new()),
        },
    }
}

/// From 199 a joined Hero moves with his unit in the books that join them (GF, AoF; AoF: Regiments from
/// `PENDING_EPOCH_AOFR_JOINED_AURA`; Core Rules v3.6.1 p. 2, Hero). Where a placement of `models`
/// models carries the Heroes after the unit's own, this is the board with them counted as the unit's models, so each of them
/// is measured like every other. His own move rules are a later step: he has the unit's allowance.
pub(crate) fn with_heroes(state: &State, si: usize, models: usize, rules_epoch: u32) -> Option<State> {
    let own = state.positions[si].len();
    let system = state.profile(si).game_system.as_str();
    let joins = state.book(si).hero_aura_at(rules_epoch).joins
        && (system != crate::regiment::REGIMENTS || rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA));
    if !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) || !joins
        || own == 0 || models <= own || models != placed_chain_len(state, si) {
        return None;
    }
    let mut all = state.clone();
    for h in state.attached[si].clone() {
        let (own_len, hero_len) = (all.positions[si].len(), all.positions[h].len());
        let at = std::mem::take(&mut all.positions[h]);
        all.positions[si].extend(at);
        let radii = std::rc::Rc::make_mut(&mut all.radii);
        let base = std::mem::take(&mut radii[h]);
        radii[si].extend(base);
        let own_t = all.base_turns.get(si).map_or(0, Vec::len);
        let hero_t = all.base_turns.get(h).map_or(0, Vec::len);
        if own_t > 0 || hero_t > 0 {
            if all.base_turns.len() < all.radii.len() {
                std::rc::Rc::make_mut(&mut all.base_turns).resize(all.radii.len(), Vec::new());
            }
            let turns = std::rc::Rc::make_mut(&mut all.base_turns);
            let mut merged = std::mem::take(&mut turns[si]);
            merged.resize(own_len, 0.0);
            let mut hero = std::mem::take(&mut turns[h]);
            hero.resize(hero_len, 0.0);
            merged.extend(hero);
            turns[si] = merged;
        }
    }
    Some(all)
}

/// The action after disembarking and whether the exit spent the move. Keep a Charge for the refusal below.
fn after_exit(declared: i64, kind: i64, recorded: bool, rules_epoch: u32) -> (i64, bool) {
    let exited = recorded && rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    (if exited && declared != CHARGE { ADVANCE } else { kind }, exited)
}

/// The landing ring previews an intent with a teleport, so the declared action stands until the exit is applied.
pub fn teleport_reach_in(rule: &str, declared: i64, exited: bool, rules_epoch: u32) -> f64 {
    let (kind, _) = after_exit(declared, declared, exited, rules_epoch);
    if rule == "Teleport" && kind == HOLD {
        return 0.0;
    }
    crate::unit::teleport_cap_in(rule, kind == RUSH)
}

/// Leaving a transport spends the unit's move action: no second move and no charge remain.
fn exited_refusal(name: &str) -> String {
    format!("{name} left its transport - the exit was its Advance, it cannot move or charge.")
}

/// The check of the placement an activation STEP carries: a move the move door landed may run `DOOR_BAND_SLACK_IN` past
/// its band (the door's own trim and gate), so the step accepts exactly that - a landed move is never refused here. A
/// player's drag reached the step through `check_move` first and is held to its tighter bound there. Where the members move by their own
/// rules, it measures the joined Heroes as that check does.
pub fn check_landed_move(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, enforce: bool) -> Check {
    let each = drop.pose.is_none() && (model_allowance::by_member(state, si, seams.rules_epoch) || model_allowance::varies(state, si, seams.rules_epoch));
    let whole = each.then(|| with_heroes(state, si, drop.placed.len(), seams.rules_epoch)).flatten();
    check_move_within(statics, state, whole.as_ref().unwrap_or(state), si, seams, terrain, drop, enforce, DOOR_BAND_SLACK_IN + MOVE_NOISE_IN, &mut Walk::default())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn check_move_within(statics: &[UnitStatic], state: &State, moved: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, enforce: bool, slack_in: f64, walk: &mut Walk) -> Check {
    if drop.exited && enforce && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return Check::Refused { reason: exited_refusal(&statics[state.roster.profile[si]].name) };
    }
    let si = standing_member(state, si, seams).unwrap_or(si); // a joined Hero alone is the unit: its models, its rules
    if let Some(pose) = drop.pose.filter(|_| recovers_as_block(state, si, seams.rules_epoch)) {
        let name = &statics[state.roster.profile[si]].name;
        return match shaken::turn_by_hand(state, si, name, pose, (&drop.placed, &drop.trails), seams, terrain) {
            Ok(_) => Check::Ok { lines: Vec::new() }, // the End names the turn, as for the answered question
            Err(reason) => Check::Refused { reason },
        };
    }
    let held = crate::regiment::walked(state, si, drop.pose);
    let state = held.as_ref();
    if let Some(pose) = drop.pose.filter(|_| rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE)) {
        if let Some(b) = crate::regiment::block(state, si) {
            let (mut held, mut pose, mut mode) = (drop.clone(), pose, drop.mode);
            if let Some((turn, at)) = block_turn::turned(state, si, mode, &drop.placed, Some(pose), seams.rules_epoch) {
                (held.placed, pose, mode) = (at, turn, HOLD);
            }
            return check_block_move(statics, state, si, seams, terrain, &held, (&b, pose, mode), enforce, slack_in);
        }
    }
    let check = check_models(statics, state, moved, si, seams, terrain, drop, enforce, slack_in, walk);
    let Check::Ok { lines } = check else { return check };
    let named = drop.target.filter(|_| enforce && drop.named);
    match named.and_then(|t| Some((t, PlacedCharge::of(statics, state, si, seams, terrain, drop)?))) {
        Some((t, by_hand)) => by_hand.answer(statics, &start_step::walking(state, &drop.bounding_in, seams.rules_epoch), si, t, seams, terrain, lines),
        None => Check::Ok { lines },
    }
}

/// A Charge the player put on the table by hand, from `PENDING_EPOCH_PLACED_CHARGE_STEP`: where each model stands, the inches it walked
/// there and what each member of the unit may go, with Versatile Reach and without (`unpicked`). The step from there into base contact
/// belongs to the same charge.
pub(crate) struct PlacedCharge { ends: Vec<[f64; 3]>, used_in: Vec<f64>, difficult: bool, pub(crate) band: ChargeBand, unpicked: ChargeBand }

impl PlacedCharge {
    /// `drop` as such a charge at its target. `None` below the epoch, and for a block, whose own end is judged.
    pub(crate) fn of(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop) -> Option<Self> {
        if drop.mode != CHARGE || !rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_PLACED_CHARGE_STEP)
            || crate::mv::block::closes_as_block(state, si, seams.rules_epoch) { return None; }
        // The table names no joined Hero who stayed: he stands where he stood and has all his inches.
        let mut drop = drop.clone();
        drop.placed.extend(crate::mv::step::movers_of(state, si).iter().skip(drop.placed.len()).map(|m| state.positions[m.unit][m.model]));
        let whole = with_heroes(state, si, drop.placed.len(), seams.rules_epoch);
        let (moved, si, mut walk) = (whole.as_ref().unwrap_or(state), standing_member(state, si, seams).unwrap_or(si), Walk::default());
        check_models(statics, state, moved, si, seams, terrain, &drop, false, 0.0, &mut walk);
        (walk.used_in.len() == drop.placed.len()).then_some(PlacedCharge { ends: drop.placed, used_in: walk.used_in, difficult: walk.difficult,
            band: walk.bands, unpicked: walk.unpicked })
    }

    /// The step into base contact with `ti` on `after`, the board the charge stands on: the inches it took (below zero: nobody could pay
    /// or make it) and how many models stayed. A model a fall or a loss moved elsewhere has nothing left.
    pub(crate) fn step(&self, after: &mut State, si: usize, ti: usize, seams: Seams, terrain: &Terrain) -> Option<(f64, usize)> {
        let used = |at: [f64; 3]| self.ends.iter().position(|e| *e == at).map_or(f64::INFINITY, |i| (self.used_in[i] - PLAYER_DROP_SLACK_IN).max(0.0));
        let arcs: Vec<f64> = crate::mv::step::movers_of(after, si).iter().map(|m| used(after.positions[m.unit][m.model])).collect();
        let mut band = self.band.clone();
        band.survivors(after, si, self.band.models.iter().map(|p| p.0).zip(self.ends.iter().copied()));
        MoveRules { rules_epoch: seams.rules_epoch }.snap_placed_charge(after, terrain, si, ti, &arcs, &band, seams.hero_attach)
    }

    /// The accepted drop with this step asked too: why the charge ends short of `ti`, or its `lines`, Versatile Reach among them where
    /// only the step needs it.
    #[allow(clippy::too_many_arguments)]
    fn answer(&self, statics: &[UnitStatic], state: &State, si: usize, ti: usize, seams: Seams, terrain: &Terrain, mut lines: Vec<LogLine>) -> Check {
        let there = placed_state(state, si, &self.ends, seams);
        let mut after = there.clone();
        let step = self.step(&mut after, si, ti, seams, terrain).map_or(0.0, |s| s.0);
        let name = |u: usize| &statics[state.roster.profile[u]].name;
        let models = || crate::mv::step::movers_of(state, si).into_iter().zip(&self.used_in);
        if step < 0.0 {
            let wood = self.difficult || self.step(&mut there.clone(), si, ti, seams, &Terrain::default()).is_some_and(|s| s.0 >= 0.0);
            let own = |m: crate::mv::step::Mover| start_step::own_of(state, si, m.unit, seams.rules_epoch);
            let most = |m| if wood { DIFFICULT_MOVE_CAP_IN + own(m) } else { f64::INFINITY };
            let each: Vec<(f64, f64)> = models().map(|(m, used)| (self.band.mover(m).min(most(m)) - used, own(m))).collect();
            let left = each.iter().map(|m| m.0).fold(f64::NEG_INFINITY, f64::max);
            // among those who have as much left, one who rolled names the limit
            let rolled = each.iter().filter(|m| m.0 >= left - PLAYER_DROP_SLACK_IN).map(|m| m.1).fold(0.0, f64::max);
            let limit = if rolled > 0.0 { start_step::said(rolled) } else { format!(" ({DIFFICULT_MOVE_CAP_IN:.0}\" in all)") };
            let why = if wood { format!(" in Difficult terrain{limit}") } else { String::new() };
            return Check::Refused { reason: format!("{}: {:.1}\" short of {} - at most {:.1}\" of the Charge is left{why}.", name(si), -step, name(ti), left.max(0.0)) };
        }
        let picks = models().find(|(m, used)| after.positions[m.unit][m.model] != there.positions[m.unit][m.model]
            && *used + step > self.unpicked.mover(*m) + PLAYER_DROP_SLACK_IN + crate::sim::BASE_CONTACT_EPSILON_IN);
        if let Some((m, _)) = picks.filter(|_| lines.iter().all(|l| l.rule != "versatile_reach")) {
            lines.push(versatile_line(state, si, name(m.unit), self.band.mover(m) - self.unpicked.mover(m)));
        }
        Check::Ok { lines }
    }
}

/// Rules-must-log: Versatile Reach names its pick and the inches.
fn versatile_line(state: &State, si: usize, name: &str, inches: f64) -> LogLine {
    LogLine { rule: "versatile_reach", category: Category::Movement, side: state.player[si], text: format!("Versatile Reach: {name} picks +{inches:.0}\" when charging"), detail: None }
}

/// What the models of one checked drop walked: each one's inches (climbs and drops included), whether Difficult
/// terrain caps the move, and whether only Strider keeps a walking unit out of that cap. `bands`: the inches each member
/// of the unit was allowed, `unpicked` the same without Versatile Reach. `passing`, set by the caller: the walk goes on from where it
/// ends (a block turns there), so a Flying model does not come to rest.
#[derive(Default)]
pub(crate) struct Walk {
    pub used_in: Vec<f64>,
    /// The part of `used_in` that is a climb, per model.
    pub climb_in: Vec<f64>,
    pub difficult: bool,
    /// Why the walk was refused, where the walk knows it: `"difficult"`, `"climb"` or `"over budget"`; empty = none/other.
    pub why: &'static str,
    /// The member whose walk refused it, beside `why`.
    pub refused_by: Option<usize>,
    /// The members that only Strider keeps out of the cap.
    pub strode: Vec<usize>,
    /// Asked: the member each model belongs to (`model_allowance::owners`), empty where the unit's own rules hold for all.
    pub who: Vec<usize>,
    /// Asked: how far each model was placed on beyond its trail, in inches at most; empty where `hop_in` holds for all.
    pub hops: Vec<f64>,
    /// Asked: the first inches of each model that are a move of their own (`start_step`); empty where nobody has any.
    pub first_in: Vec<f64>,
    pub bands: ChargeBand,
    pub unpicked: ChargeBand,
    pub plain: ChargeBand,
    pub passing: bool,
    /// Asked: check only this model's path; other models stand still as placeholders (a price hint, never the answer).
    pub only: Option<usize>,
    /// Asked: terrain ledges worked out once for the whole price, so every step does not look them up again.
    pub ledges: Option<[Vec<crate::mv::cost::Ledge>; 2]>,
}

/// Rules-must-log: from 199 Strider names itself when the furthest model walked past the cap it was spared (6" and its rolled inches),
/// `sure_in` = what it walked for certain and by its own limit.
pub(crate) fn strider_line(state: &State, si: usize, name: &str, seams: Seams, sure_in: f64, x: f64, cap_in: f64) -> Option<LogLine> {
    (sure_in > cap_in && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)).then(|| LogLine {
        rule: "strider", category: Category::Movement, side: state.player[si], detail: None,
        text: format!("Strider: {name} moves {x:.1}\" through Difficult terrain, not held to {cap_in}\""),
    })
}

/// `walk_models`' answer beside `Walk`: the furthest model's inches, the highest drop and flight, the lines it logs.
pub(crate) struct Walked { x: f64, dropped: f64, flown: f64, pub lines: Vec<LogLine>, flight_error: Option<&'static str> }

/// The per-model walk of a checked move: trails, buildings, cliffs, drops, jumps, climbs and the Difficult crossing, the
/// same for a player's drop and for each leg of a regiment's block. `hop_in` = the teleport reach a trail may stop short
/// of its end by; `Err` is the player's reason.
#[allow(clippy::too_many_arguments)]
pub(crate) fn walk_models(state: &State, si: usize, name: &str, hop_in: Option<f64>, seams: Seams, terrain: &Terrain, drop: &Drop, walk: &mut Walk) -> Result<Walked, String> {
    let start = &state.positions[si];
    let inch = |p: [f64; 2], q: [f64; 2]| (p[0] - q[0]).hypot(p[1] - q[1]) / INCHES_TO_METERS;
    let aircraft = aircraft_passage(state.aircraft[si], seams.rules_epoch);
    let mut flight_error = (aircraft && drop.mode != ADVANCE).then_some(AIRCRAFT_ADVANCE_ONLY);
    // The climbs the AI's move pays (GF p.11), in the trail's world frame.
    let who = std::mem::take(&mut walk.who);
    let flies: Vec<bool> = (0..start.len()).map(|i| has(state, who.get(i).copied().unwrap_or(si), "Flying")).collect();
    let above: Vec<bool> = flies.iter().map(|f| *f || aircraft).collect();
    let ledges_of = walk.ledges.clone().unwrap_or_else(|| crate::mv::step::ledges_by_flight(terrain, &above, seams.rules_epoch));
    let (mut x, mut dropped, mut flown) = (0.0f64, 0.0f64, 0.0f64);
    let mut jump_lines: Vec<LogLine> = Vec::new();
    // Each model's path: its trail, else (R3: no chord bypass) the straight segment [start, end] once it moved past the
    // drop floor, so its climbs and its Difficult crossing count all the same; a model that stayed has none.
    let mut paths: Vec<Vec<[f64; 2]>> = Vec::with_capacity(start.len());
    for (i, (a, b)) in start.iter().zip(&drop.placed).enumerate() {
        if walk.only.is_some_and(|o| o != i) {
            walk.used_in.push(0.0);
            walk.climb_in.push(0.0);
            paths.push(Vec::new());
            continue;
        }
        let (a, b) = ([a[0], a[2]], [b[0], b[2]]);
        let (flying, ledges) = (flies[i], &ledges_of[usize::from(above[i])]);
        let trail = drop.trails.get(i).filter(|t| t.len() >= 2);
        if trail.is_some_and(|t| inch(t[0], a) > 0.01 || inch(t[t.len() - 1], b) > walk.hops.get(i).copied().or(hop_in).unwrap_or(0.0) + 0.01) {
            return Err("trail does not match the placed model".to_string());
        }
        let path = walked_path(a, b, trail);
        if aircraft {
            if path.len() > 2 && !straight_flight(&path) {
                flight_error = Some("Aircraft must Advance in a straight line.");
            }
            let flew = inch(a, b);
            walk.used_in.push(flew);
            walk.climb_in.push(0.0);
            paths.push(Vec::new());
            x = x.max(flew);
            continue;
        }
        // L-RF1: nobody walks through or ends on a building (an intact house); Flying crosses it but may not end on it.
        let ends_inside = !(flying && walk.passing) && terrain.solid_at(b[0] / terrain.in2m(), b[1] / terrain.in2m());
        if ends_inside || (!flying && enters_solid(terrain, &path)) {
            return Err(format!("{name}: a building is impassable"));
        }
        // Heightfield plan steps 13 / 13b (`EPOCH_94_PARITY_BATCH`): the AI planner never walks a cliff, a placed move is stopped
        // the same way unless it is a drop the book allows, which pays its height. A Flying unit ignores the edges.
        let floor_y = ruin_floor_y(seams, &state.positions[si][i]).filter(|_| state.book(si).vertical_moves);
        let drop_in = match (rule_on(seams.rules_epoch, EPOCH_94_PARITY_BATCH) && !flying).then(|| cliff_drop_in(terrain, &path, state.book(si).vertical_moves, jumps_on(state, si, seams), floor_y)) {
            Some(None) => {
                walk.why = "climb";
                walk.refused_by = (!who.is_empty()).then_some(who.get(i).copied().unwrap_or(si));
                return Err(format!("{name}: cliff: no ladder here"));
            }
            Some(Some((d, jumps))) => {
                // Jumping (3.6 skirmish p.15): one line per jumping model; the jump's height is not counted toward the move.
                let dice = jump_dice_for(state, si, &jumps);
                if dice > 0 && jump_foot(state, si, i, terrain, &drop.placed, &jumps[0]).is_none() {
                    return Err(format!("{name}: model {} has no room to land at the foot of the drop", i + 1));
                }
                if dice > 0 {
                    jump_lines.push(LogLine { rule: "jump", category: Category::Movement, side: state.player[si], detail: None,
                        text: format!("{}: model {} jumps {} - {dice} dice at 2+, the jump does not count toward the move",
                            name, i + 1, jumps.iter().map(|j| match j.gap_in {
                                Some(w) => format!("a {w:.0} in gap"),
                                None => format!("down {:.0} in", j.dy),
                            }).collect::<Vec<_>>().join(" and ")) });
                }
                d
            }
            None => 0.0,
        };
        dropped = dropped.max(drop_in);
        // #3858 (rules-must-log): Flying passes the drop and jump rules (3.6 skirmish p.14); the height it flew down names
        // itself below. Read as the tier levels under the start and the end, only where the book has drops and jumps.
        if flying && rule_on(seams.rules_epoch, EPOCH_94_PARITY_BATCH) && jumps_on(state, si, seams) {
            let level = |p: [f64; 2]| terrain.tier_in_at(p[0] / terrain.in2m(), p[1] / terrain.in2m());
            flown = flown.max(level(a) - level(b));
        }
        // From EPOCH_164_CLIMB_LEDGES, <=3" slab drops are already priced in `world_ledges_of`: avoid charging twice.
        let slab_priced = if flying { 0.0 } else { slab_priced_in(terrain, &path, floor_y, seams) };
        let (walked, climbed) = if path.is_empty() {
            (inch(a, b), 0.0)
        } else {
            crate::mv::step::trail_walk_in_epoch(&path, ledges, seams.rules_epoch)
        };
        let descent = (drop_in - slab_priced).max(0.0);
        walk.used_in.push(descent + walked);
        walk.climb_in.push(climbed + descent);
        x = x.max(walk.used_in[walk.used_in.len() - 1]);
        paths.push(path);
    }
    let paths = start_step::rest(state, si, &who, terrain, &paths, &walk.first_in, seams);
    walk.difficult = !aircraft && difficult_caps(state, si, &who, terrain, &paths, seams.rules_epoch);
    let mut members = if who.is_empty() { vec![si] } else { who.clone() };
    members.dedup();
    walk.strode = members.into_iter().filter(|&u| !aircraft && !has(state, u, "Flying") && has(state, u, "Strider")
        && meets_difficult(state, si, terrain, &paths, seams.rules_epoch, |i| who.get(i).is_none_or(|&m| m == u && walks(&paths[i])))).collect();
    Ok(Walked { x, dropped, flown, lines: jump_lines, flight_error })
}

#[allow(clippy::too_many_arguments)]
/// `moved` is the board the walk is measured on (`with_heroes`, a player's drop); the allowance and the charge band are
/// the unit's own, read on `state` as the ruler and the step read them.
fn check_models(statics: &[UnitStatic], state: &State, moved: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, enforce: bool, slack_in: f64, walk: &mut Walk) -> Check {
    let (mode, m) = match drop.mode {
        ADVANCE => ("Advance", 0),
        RUSH => ("Rush", 1),
        CHARGE => ("Charge", 2),
        _ => return Check::Refused { reason: "movement mode not declared".to_string() },
    };
    let start = &moved.positions[si];
    // S1: the placement may carry the joined heroes' models after the host's (`placed_chain_len`); the allowance below
    // reads the host's models (the zip stops there), as the table measures the unit's own move.
    if drop.placed.len() != start.len() && drop.placed.len() != placed_chain_len(moved, si) {
        return Check::Refused { reason: "placement does not match the unit's models".to_string() };
    }
    let name = &statics[state.roster.profile[si]].name;
    // Teleport / Ethereal (army book): once per activation, before attacking, the unit is PLACED within the rule's reach of
    // where it stands - a placement, not a walk. The table pays it before the core call (`teleport_used`), so a trail ends
    // where the walk ended and the hop on to the placed model is held to the reach, never to the move allowance.
    // The table notes it on the unit, also where the Hero alone is left; where each has a mark of his own, his is from before the squad fell.
    let mine = state.teleport_used[si] && !(state.attached_to[si].is_some() && crate::start_rolls::each_for_himself(state, si, seams.rules_epoch));
    let hopped = mine || state.attached_to[si].is_some_and(|h| state.teleport_used[h]);
    let acts = drop.acts.unwrap_or(drop.mode);
    let hop_in = statics[state.roster.profile[si]].teleport.as_ref().filter(|_| hopped)
        .map(|s| crate::unit::teleport_cap_in(&s.name, acts == RUSH));
    walk.who = model_allowance::owners(state, si, start.len(), seams.rules_epoch);
    let by_member = !walk.who.is_empty();
    if crate::start_rolls::asks_each(state, si, seams.rules_epoch) {
        let own = crate::placement::bearers(statics, state, si, acts, seams);
        let placed = |u: usize| state.teleport_used[u] && own.iter().any(|b| b.0 == u);
        let least = own.iter().filter(|b| placed(b.0)).map(|b| b.1).fold(f64::INFINITY, f64::min); // they were set down together
        let hop = |u: &usize| if placed(*u) { least } else { 0.0 };
        walk.hops = walk.who.iter().map(hop).collect();
    }
    let rolled = |who: usize| start_step::own_move_in(drop.bounding_in.of(state, si, who, seams.rules_epoch), seams.rules_epoch);
    walk.first_in = (0..start.len()).map(|i| rolled(walk.who.get(i).copied().unwrap_or(si))).collect();
    let Walked { x, dropped, flown, lines: mut jump_lines, flight_error } = match walk_models(moved, si, name, hop_in, seams, terrain, drop, walk) {
        Ok(walked) => walked,
        Err(reason) => return Check::Refused { reason },
    };
    if let Some(reason) = flight_error {
        if enforce { return Check::Refused { reason: reason.into() }; }
        jump_lines.push(LogLine { rule: "aircraft", category: Category::Movement, side: state.player[si], text: reason.into(), detail: None });
    }
    let difficult = walk.difficult;
    // The limit of one member: its allowance, the charge inches among them, and whether Difficult terrain cuts it.
    let limit = |who: usize, change: Change| {
        let a = allowance(statics, state, who, seams, terrain);
        let plain = change.apply([a.advance, a.rush, a.charge][m] + drop.bounding_in.of(state, si, who, seams.rules_epoch), drop.mode);
        let (full, vr_in) = if walk.passing {
            let widest = if drop.mode == CHARGE {
                let most = charge_most_for(statics, state, (who, change), drop.bounding_in.clone(), seams, terrain);
                most.max(plain)
            } else { plain };
            (widest, 0.0)
        } else if drop.mode == CHARGE {
            charge_touching(statics, state, (si, who, change), drop, seams, terrain).unwrap_or((plain, 0.0))
        } else { (plain, 0.0) };
        let cap = DIFFICULT_MOVE_CAP_IN + rolled(who);
        let capped = difficult && full > cap;
        (who, a, vr_in, capped, if capped { cap } else { full }, if difficult && plain > cap { cap } else { plain })
    };
    // The drop is judged by the model furthest past its own limit; where one distance holds for all, by the furthest one.
    let walked = model_allowance::walks(state, si, start.len(), &walk.used_in, x, seams.rules_epoch);
    let judged: Vec<_> = walked.iter().map(|&(who, change, x)| (x, limit(who, change))).collect();
    let band = |picked: bool, plain: bool| {
        let inches = |full, capped, vr, base| if plain { base } else if picked || capped { full } else { full - vr };
        let mut own: Vec<_> = judged.iter().map(|(_, l)| (l.0, inches(l.4, l.3, l.2, l.5))).collect();
        own.dedup_by_key(|b| b.0);
        let mut band = ChargeBand::of_members(own);
        model_allowance::per_mover(state, si, seams.rules_epoch, &mut band, |who, change| {
            if let Some(i) = walked.iter().position(|&(w, c, _)| (w, c) == (who, change)) {
                let l = &judged[i].1;
                return inches(l.4, l.3, l.2, l.5);
            }
            let l = limit(who, change);
            inches(l.4, l.3, l.2, l.5)
        });
        band
    };
    walk.bands = band(true, false);
    walk.unpicked = band(false, false);
    walk.plain = band(false, true);
    let mut noted = None;
    let strode: Vec<LogLine> = judged.iter().filter(|(_, l)| walk.strode.contains(&l.0)).filter_map(|(x, l)| {
        if noted == Some(l.0) { return None; }
        let line = strider_line(state, si, &statics[state.roster.profile[l.0]].name, seams, l.4.min(*x - slack_in), *x, DIFFICULT_MOVE_CAP_IN + rolled(l.0))?;
        noted = Some(l.0);
        Some(line)
    }).collect();
    let (x, (who, a, vr_in, capped, y, _)) = judged.into_iter()
        .max_by(|p, q| (p.0 - p.1.4).total_cmp(&(q.0 - q.1.4))).expect("at least the unit itself");
    let name = &statics[state.roster.profile[who]].name;
    // Rules-must-log: the drop names itself once (the biggest of the unit's models).
    let drop_line = (dropped > 0.0).then(|| LogLine { rule: "drop", category: Category::Movement, side: state.player[si],
        text: format!("{}: Drop {dropped:.0} in - a drop is regular movement and counts its height", statics[state.roster.profile[si]].name), detail: None });
    let flying_line = (flown > 0.01).then(|| LogLine { rule: "flying", category: Category::Movement, side: state.player[si],
        text: format!("{}: Flying - down {flown:.0} in with no drop or jump test", statics[state.roster.profile[si]].name), detail: None });
    let vr_line = ((drop.target.is_none() || drop.named) && vr_in > 0.0 && x > y - vr_in + slack_in).then(|| versatile_line(state, si, name, vr_in));
    let drop_line = drop_line.into_iter().chain(flying_line).chain(vr_line).chain(strode);
    if x <= y + slack_in {
        return Check::Ok { lines: drop_line.chain(jump_lines).collect() };
    }
    // The Difficult cap names itself: "the Rush allowance is 6.0"" alone read as a wrong Rush band to the player.
    let against = drop.target.filter(|_| drop.named).map_or(String::new(), |t| format!(" against {}", statics[state.roster.profile[t]].name));
    let why = if capped { format!(" in Difficult terrain{}", start_step::said(rolled(who))) } else { against };
    let text = format!("{name}: a model moved {x:.1}\" - the {mode} allowance is {y:.1}\"{why}.");
    if enforce {
        walk.why = if capped { "difficult" } else { "over budget" };
        walk.refused_by = by_member.then_some(who);
        return Check::Refused { reason: text };
    }
    let detail = if capped { Some("Difficult terrain".to_string()) } else { (!a.widened_by.is_empty()).then(|| a.widened_by.join(", ")) };
    Check::Ok { lines: drop_line.chain(jump_lines).chain([LogLine { rule: "move_overrun", category: Category::Movement, side: state.player[si], text, detail }]).collect() }
}

/// Is unit `si`'s placed Charge judged by the block search (spec RG-16c)? The search needs the board.
pub(crate) fn judged_as_block_charge(state: &State, si: usize, seams: Seams, terrain: &Terrain) -> bool {
    terrain.is_valid() && crate::mv::block::closes_as_block(state, si, seams.rules_epoch)
}

/// AoF: Regiments: a block's Charge at one enemy, in inches: `cut` = the band `[without, with]` Versatile Reach after the
/// target's Melee Shrouding, `uncut` before it, `unmarked` = `cut` without the target's Rapid Charge grant; `reach` = the
/// printed inches the pick adds (0 where the block has none).
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct BlockCharge { pub cut: [f64; 2], pub uncut: [f64; 2], pub unmarked: [f64; 2], pub reach: f64 }

/// Unit `si`'s `BlockCharge` at `ti` with `rolled_in` inches rolled: every rule of a Charge at that enemy counts, as for a
/// model's drop. A block moves as one, so Versatile Reach adds only what every living member of it has.
pub(crate) fn block_charge_bands(statics: &[UnitStatic], state: &State, si: usize, ti: usize, rolled_in: f64, seams: Seams, terrain: &Terrain) -> BlockCharge {
    let (full, vr) = charge_band_at(statics, state, si, ti, rolled_in, seams, terrain);
    let us = &statics[state.roster.profile[si]];
    let reach = std::iter::once(si).chain(state.attached[si].iter().copied()).filter(|&u| state.alive[u] > 0)
        .map(|u| statics[state.roster.profile[u]].versatile_reach_charge_in.unwrap_or_default()).reduce(f64::min)
        .filter(|_| !us.melee.is_empty()).unwrap_or_default();
    let change = group_change(state, si, seams.rules_epoch);
    let mark = crate::sim::rapid_charge_mark_bonus_in(statics, state, si, Some(ti), CHARGE, seams.rules_epoch);
    let bands = |less: f64| [full - vr, full - vr + reach].map(|b| change.apply(b - less, CHARGE));
    let cut = |b: [f64; 2]| b.map(|b| shrouded(statics, state, ti, b, seams));
    BlockCharge { cut: cut(bands(0.0)), uncut: bands(0.0), unmarked: cut(bands(mark)), reach }
}

/// The inches block `si` may Charge `ti`: the band `check_move` holds a drop at that enemy to, Versatile Reach and the
/// target's Melee Shrouding in it. `started` = the inches rolled at its activation's start.
pub fn block_charge_reach(statics: &[UnitStatic], state: &State, si: usize, ti: usize, started: &StartInches, seams: Seams, terrain: &Terrain) -> f64 {
    block_charge_bands(statics, state, si, ti, started.of(state, si, si, seams.rules_epoch), seams, terrain).cut[1]
}

/// The log lines of a block Charge at `ti`; `picked` = it needs Versatile Reach, `marked` = it needs the target's Rapid
/// Charge grant. Melee Shrouding is named where it cuts.
fn block_charge_lines(statics: &[UnitStatic], state: &State, (si, ti): (usize, usize), charge: BlockCharge, (picked, marked): (bool, bool), rules_epoch: u32) -> Vec<LogLine> {
    let name = |u: usize| &statics[state.roster.profile[u]].name;
    let at = usize::from(picked);
    let cut = (charge.cut[at] < charge.uncut[at]).then(|| LogLine { rule: "melee_shrouding", category: Category::Movement, side: state.player[ti],
        text: format!("Melee Shrouding: the charge at {} is cut to {:.0}\"", name(ti), charge.cut[at]), detail: None });
    let pick = picked.then(|| LogLine { rule: "versatile_reach", category: Category::Movement, side: state.player[si],
        text: format!("Versatile Reach: {} picks +{:.0}\" when charging ({:.0}\" in all)", name(si), charge.reach, charge.cut[1]), detail: None });
    let grant = crate::sim::rapid_charge_grant_on(state, ti, rules_epoch).filter(|_| marked).map(|g| LogLine { rule: "rapid_charge", category: Category::Movement, side: state.player[si],
        text: format!("{}: +{:.0}\" charge reach against {}", g.name, statics[state.roster.profile[si]].rapid_charge_grant_in, name(ti)), detail: None });
    cut.into_iter().chain(pick).chain(grant).collect()
}

/// The sentence a refusal ends on when only the target's Melee Shrouding stands in the way.
pub(crate) fn shroud_cause(charge: BlockCharge) -> String {
    format!("Melee Shrouding cuts this charge to {:.0}\".", charge.cut[1])
}

/// The block search's Charge at `ti` ending in `pose`, for the check and the landing alike: judged without Versatile Reach
/// first, which is picked only where the block gets there no other way. Then `(picked, marked)`: what it needed.
#[allow(clippy::too_many_arguments)]
pub(crate) fn judge_block_charge(state: &State, terrain: &Terrain, (si, ti): (usize, usize), pose: &BlockPose, charge: BlockCharge, slack_in: f64, rules_epoch: u32)
    -> Option<(Result<crate::mv::step::Landing, String>, (bool, bool))> {
    let judge = |band| crate::mv::block::placed_charge(state, terrain, si, ti, pose, band + slack_in, rules_epoch);
    let [plain, with] = charge.cut;
    let (end, picked) = match judge(plain) {
        Some(Err(_)) if with > plain => (judge(with)?, true),
        other => (other?, false),
    };
    let end = end.map_err(|why| if charge.uncut[1] > with && matches!(judge(charge.uncut[1]), Some(Ok(_))) { format!("{why} {}", shroud_cause(charge)) } else { why });
    let at = usize::from(picked);
    let marked = charge.unmarked[at] < charge.cut[at] && !matches!(judge(charge.unmarked[at]), Some(Ok(_)));
    Some((end, (picked, marked)))
}

/// AoF: Regiments: block `b` of unit `si` moves to `pose` by `kind` (a Hold only turns in place). The core checks it as
/// one block (`regiment_move::check`), then asks the block's terrain (`regiment_terrain::block_terrain`, the mover's
/// reading too). The host's walk over both legs, climbs included, is held to the
/// allowance (half of it sideways or back) and to 6" once a leg crosses Difficult terrain. No part of a model leaves the
/// table on a leg or at the end; the pivot is not checked against the edge (AoF: Regiments Advanced Rules v3.6.1,
/// General Movement, Pivoting).
#[allow(clippy::too_many_arguments)]
fn check_block_move(statics: &[UnitStatic], state: &State, si: usize, seams: Seams, terrain: &Terrain, drop: &Drop, (b, pose, kind): (&crate::regiment::Block, BlockPose, i64), enforce: bool, slack_in: f64) -> Check {
    use crate::regiment_move::{check, Band, Mode, Pose};
    let us = &statics[state.roster.profile[si]];
    let (al, rolled) = (allowance(statics, state, si, seams, terrain), drop.bounding_in.of(state, si, si, seams.rules_epoch));
    // spec RG-07: the inches rolled at the activation's start (Bounding) are part of every move band
    let (mode, full) = match kind {
        HOLD => (Mode::Hold, 0.0),
        ADVANCE => (Mode::Advance, al.advance + rolled),
        RUSH => (Mode::Rush, al.rush + rolled),
        CHARGE => (Mode::Charge, al.charge + rolled),
        _ => return Check::Refused { reason: "movement mode not declared".to_string() },
    };
    let full = group_change(state, si, seams.rules_epoch).apply(full, kind);
    // a named Charge is held to the band at that enemy, and so is a drop that touches one
    let at = drop.target.or(drop.reach_at).filter(|_| kind == CHARGE).map(|t| (t, block_charge_bands(statics, state, si, t, rolled, seams, terrain)));
    let full = at.map_or(full, |(_, charge)| charge.cut[1]);
    let ((s, c), a, deep) = (pose.facing_rad.sin_cos(), pose.anchor, b.half_extents[1]);
    let to = Pose { centre: [a[0] - s * deep, a[1], a[2] - c * deep], facing_rad: pose.facing_rad };
    // a drop that also names where the models stand must stand them where the pose puts them
    let off = |(a, z): (&[f64; 3], &[f64; 3])| (a[0] - z[0]).hypot(a[2] - z[2]) > PLACED_OFF_POSE_IN * INCHES_TO_METERS;
    let stray = |want: &[[f64; 3]]| !drop.placed.is_empty() && (drop.placed.len() != want.len() || drop.placed.iter().zip(want).any(off));
    let astray = || Check::Refused { reason: format!("{}: the models do not stand where the block's pose puts them", us.name) };
    // From 205 a player's charge is judged as the computer's own: the search's end, or one as good (spec RG-16c). A unit
    // that may not Charge takes the way below, which refuses it.
    if let Some(ti) = drop.target.filter(|_| kind == CHARGE && !us.unmovable && !us.cumbersome && judged_as_block_charge(state, si, seams, terrain)) {
        let charge = block_charge_bands(statics, state, si, ti, rolled, seams, terrain);
        match judge_block_charge(&start_step::walking(state, &drop.bounding_in, seams.rules_epoch), terrain, (si, ti), &pose, charge, slack_in, seams.rules_epoch) {
            Some((Ok(land), needed)) => {
                if crate::regiment_move::stood(state, si, to).is_some_and(|st| stray(&std::iter::once(si).chain(state.attached[si].iter().copied()).flat_map(|u| st.positions[u].clone()).collect::<Vec<_>>())) {
                    return astray();
                }
                let lines = block_charge_lines(statics, state, (si, ti), charge, needed, seams.rules_epoch);
                let new_ids = rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_LOG_LINES);
                let notes = land.notes.lines.into_iter().map(|(rule, text)| LogLine {
                    rule: if new_ids { rule } else { "pivot" },
                    category: Category::Movement, side: state.player[si], text, detail: None,
                });
                return Check::Ok { lines: lines.into_iter().chain(notes).collect() };
            }
            Some((Err(reason), _)) if enforce => return Check::Refused { reason },
            _ => {}
        }
    }
    // not enforced: the path is solved at any length, the overrun below names itself in one line
    let reach = if enforce { full + slack_in } else { f64::MAX };
    // AoF: Regiments army books 3.6.1, Quick Shot: a Rush may move sideways or back too, up to half its move
    let quick = mode == Mode::Rush && rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH)
        && crate::sim::has_quick_shot(us, state, si);
    let stepped = rolled_hold::anybody(state, si, drop.mode, &drop.bounding_in, seams.rules_epoch) && rolled_hold::walked_each(state, si, drop, seams, terrain)
        .is_some_and(|walked| rolled_hold::all_inside(state, si, drop.mode, &walked, &drop.bounding_in, seams.rules_epoch));
    let band = if us.unmovable { Band::Immobile } else if us.cumbersome { Band::Cumbersome(reach) } else if stepped { Band::Stepping(reach) } else if quick { Band::Quick(reach) } else { Band::Normal(reach) };
    // A block that stays where it stands, with no way walked out and back, ends no move, so its place is not judged anew: the computer's deployment can leave one
    // over the edge or on another unit, and every later Hold was refused there, its volley with it. What the mode itself
    // forbids stays refused.
    let turned = pose.facing_rad - b.facing_rad;
    let left_alone = kind != CHARGE && !drop.trails.iter().any(|w| walked(w)) && (to.centre[0] - b.centre[0]).hypot(to.centre[2] - b.centre[2]) <= UNMOVED
        && turned.sin().abs() <= UNMOVED && turned.cos() > 0.0 && crate::regiment_move::decompose(Pose::from(b), to, mode, band).is_ok()
        && !stray(&std::iter::once(si).chain(state.attached[si].iter().copied()).flat_map(|u| state.positions[u].clone()).collect::<Vec<_>>());
    let refused = |reason| if left_alone { Check::Ok { lines: Vec::new() } } else { Check::Refused { reason } };
    let mv = match check(state, si, &us.name, to, mode, band) {
        Ok(mv) => mv,
        Err(reason) => return refused(reason),
    };
    // half of the rolled inches sideways or back, as of the move they lengthen
    let own = start_step::own_move_in(if mv.path.ahead() { rolled } else { rolled / 2.0 }, seams.rules_epoch);
    let walk = match crate::regiment_terrain::block_terrain(state, si, &us.name, seams, terrain, &mv, own) {
        Ok(walk) => walk,
        Err(reason) => return refused(reason),
    };
    if stray(&mv.placed) {
        return astray();
    }
    let (mut lines, walked, difficult, strode) = (walk.lines, walk.walked_in, walk.difficult, walk.strode);
    let (x, ahead) = (walked.into_iter().fold(0.0, f64::max), mv.path.ahead());
    let y = if ahead { full } else { full / 2.0 };
    let cap = DIFFICULT_MOVE_CAP_IN + own;
    let capped = difficult && y > cap;
    let y = if capped { cap } else { y };
    if x > y + slack_in {
        let why = if capped { format!(" in Difficult terrain{}", start_step::said(own)) } else if ahead { String::new() } else { " sideways or back".into() };
        let text = format!("{}: the block moved {x:.1}\" - the {mode:?} allowance is {y:.1}\"{why}.", us.name);
        if enforce {
            return Check::Refused { reason: text };
        }
        lines.push(LogLine { rule: "move_overrun", category: Category::Movement, side: state.player[si], text, detail: capped.then(|| "Difficult terrain".into()) });
    }
    lines.extend(strider_line(state, si, &us.name, seams, if strode { y.min(x - slack_in) } else { 0.0 }, x, cap));
    let passed = crate::regiment_move::passage::lines(state, terrain, si, &mv.rects, &mv.of, seams.rules_epoch);
    lines.extend(mv.lines.into_iter().map(|text| ("pivot", text)).chain(passed)
        .map(|(rule, text)| LogLine { rule, category: Category::Movement, side: state.player[si], text, detail: None }));
    if quick && !mv.path.ahead() {
        let text = format!("Quick Shot: {} rushes sideways or back, up to half its move", us.name);
        lines.push(LogLine { rule: "quick_shot", category: Category::Movement, side: state.player[si], text, detail: None });
    }
    lines.extend(at.into_iter().flat_map(|(t, charge)| {
        let picked = x > charge.cut[0] + slack_in && charge.cut[1] > charge.cut[0];
        block_charge_lines(statics, state, (si, t), charge, (picked, x > charge.unmarked[usize::from(picked)] + slack_in), seams.rules_epoch)
    }));
    Check::Ok { lines }
}

/// The Takedown model pick (`sim::takedown_pick`'s
/// automatic answer). `Some((id, options, owner))` when the activation shoots a Takedown weapon at a
/// target with 2+ living models: `id` = `takedown_model:<shooter key>:<target key>`, `options` = the
/// target's living capture slots as `slot:<n>`, `owner` = the shooter's roster key (its side answers,
/// as on the table). `None` otherwise, so every other transcript sees no choice at all.
/// From `EPOCH_180_TAKEDOWN_HERO` the target's living joined Heroes follow the host slots as `hero:<key>`
/// ("pick any model in the target unit"), and a host of one model with a joined Hero opens the choice too.
/// From `EPOCH_192_TAKEDOWN_JOINED_HERO_PICK` a volley NAMED at a joined Hero (which hits its host, `sim::combat_unit`)
/// asks the host's pick too; the id keeps the key the table named, which is the key it probes with, and each slot option
/// names the unit it belongs to (`slot:<n>:<host key>`), so the table maps a click by option, never by the named key.
fn takedown_choice(statics: &[UnitStatic], state: &State, si: usize, shoot: Option<&str>, seams: Seams, shot_use: Option<bool>, group: Option<&crate::sim::SplitGroup>) -> Option<(String, Vec<String>, String)> {
    let target = shoot?;
    let epoch = seams.rules_epoch;
    let named = *state.roster.index.get(target)?;
    let ti = if rule_on(epoch, crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK) { crate::sim::combat_unit(state, named, seams) } else { named };
    let living: Vec<usize> = (0..state.wounds[ti].len()).filter(|&i| state.wounds[ti][i] > 0).collect();
    let heroes: Vec<&str> = if rule_on(epoch, crate::acts::EPOCH_180_TAKEDOWN_HERO) {
        state.attached[ti].iter().filter(|&&h| state.alive[h] > 0).map(|&h| state.roster.keys[h].as_str()).collect()
    } else {
        Vec::new()
    };
    // GF v3.6.1 p.2, Hero and Takedown. The same living members as the volley
    // can supply the profile. The host still owns the single choice.
    let mut members = std::iter::once(&si).chain(&state.attached[si]);
    if living.len() + heroes.len() < 2 || !members.any(|&m| {
        state.alive[m] > 0 && statics[state.roster.profile[m]].shoot.iter().enumerate().any(|(pi, p)| {
            p.takedown && group.is_none_or(|g| g.aims(m, pi)) && (p.extra_attack_q <= 0 || p.name != "Takedown Shot" || shot_use.is_none_or(|use_now| {
                use_now && !state.feats_used[m].contains(&p.name)
            }))
        })
    }) {
        return None;
    }
    let owner = state.roster.keys[si].clone();
    let id = format!("takedown_model:{owner}:{target}");
    let host = (ti != named).then(|| state.roster.keys[ti].as_str());
    let slot = |i: &usize| host.map_or_else(|| format!("slot:{i}"), |k| format!("slot:{i}:{k}"));
    let options = living.iter().map(slot).chain(heroes.iter().map(|h| format!("hero:{h}"))).collect();
    Some((id, options, owner))
}

/// CC-5a: the spell kinds the core will resolve (damage; buff and debuff as a modifier or a grant). CC-13f: `utility` too - the table
/// resolves a utility spell as announce + token + the book's manual note, nothing mechanical (every utility entry of the spell books
/// is `{"kind": "utility"}`, no modifier, no grant), which is exactly an effect-less buff here (`sim::tray_spell_effect`).
const CAST_KINDS: [&str; 4] = ["damage", "buff", "debuff", "utility"];

/// CC-5a/9c: why one planned cast cannot be taken (`Err`), or its ordered `cast_payment` debits (`Ok`). The caster and
/// every target are units of the roster, the caster holds a spell of that EXACT name (and has not already tried it this
/// activation from `EPOCH_179_CASTER_ONCE_PER_SPELL`), the spell's kind is one the core resolves, and `open` (a foe's
/// owner may still answer) requires an interference probe or answer (`interference:<seq>:<caster>:<slot>`) in the
/// transcript plus valid pool payers.
fn cast_break(statics: &[UnitStatic], state: &State, left: &mut [i64], tried: &mut [Vec<String>], c: &CastInput, t: &[Input],
    seams: Seams) -> Result<CastDebits, String> {
    let rules_epoch = seams.rules_epoch;
    let Some(&ci) = state.roster.index.get(c.caster.as_str()) else { return Err(format!("cast {}: {} is no unit of this game", c.seq, c.caster)) };
    let host = state.attached_to.get(ci).copied().flatten().unwrap_or(ci);
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && crate::sim::whole_unit_shaken_in(state, host, seams) {
        let hero_shaken = state.attached.get(host).is_some_and(|hs| hs.iter().any(|&h|
            h != host && state.alive.get(h).copied().unwrap_or(0) > 0 && state.shaken.get(h).copied().unwrap_or(false)));
        return Err(format!("cast {}: {}", c.seq, shaken_idle_refusal(state.shaken[host], hero_shaken, rules_epoch)));
    }
    let caster = &statics[state.roster.profile[ci]];
    let Some(spell) = caster.spells.iter().find(|s| s.name == c.spell) else { return Err(format!("cast {}: {} has no spell named {}", c.seq, caster.name, c.spell)) };
    if rule_on(rules_epoch, crate::acts::EPOCH_179_CASTER_ONCE_PER_SPELL) {
        if let Some(seen) = tried.get_mut(ci) {
            if seen.iter().any(|s| s == &c.spell) {
                return Err(format!("cast {}: {} has already tried {} this activation (only one try per spell)", c.seq, caster.name, c.spell));
            }
            seen.push(c.spell.clone());
        }
    }
    if !CAST_KINDS.contains(&spell.effect_kind.as_str()) {
        return Err(format!("cast {}: the core does not resolve {} spells yet ({})", c.seq, spell.effect_kind, c.spell));
    }
    if c.targets.is_empty() && spell.target_count > 0 {
        return Err(format!("cast {}: {} has no targets", c.seq, c.spell));
    }
    if let Some(k) = c.targets.iter().find(|k| !state.roster.index.contains_key(k.as_str())) {
        return Err(format!("cast {}: {k} is no unit of this game (a target of {})", c.seq, c.spell));
    }
    if c.open {
        for (_, payers) in &c.pools {
            for (key, n) in payers {
                let Some((i, _)) = crate::sim::payer_of(state, key) else {
                    return Err(format!("cast {}: {key} is no unit of this game (an interference pool for {})", c.seq, c.spell));
                };
                if *n < 0 {
                    return Err(format!("cast {}: {} has a negative interference pool ({n}) for {}", c.seq, statics[state.roster.profile[i]].name, c.spell));
                }
            }
        }
        let prefix = format!("{INTERFERENCE}{}:{}:", c.seq, c.caster);
        let needed: Vec<i64> = c.pools.iter().filter(|(_, p)| p.iter().any(|(_, n)| *n > 0)).map(|(s, _)| *s).collect();
        let covered = if needed.is_empty() {
            t.iter().any(|x| matches!(x, Input::Choice { id, .. } if id.starts_with(&prefix)))
        } else {
            needed.iter().all(|&slot| t.iter().any(|x| matches!(x, Input::Choice { id, .. } if *id == format!("{prefix}{slot}"))))
        };
        if !covered {
            return Err(format!("cast {}: a foe's answer to {} cannot be asked yet", c.seq, c.spell));
        }
    }
    if let Some(k) = (!c.conduit.is_empty()).then_some(&c.conduit).into_iter().chain(&c.conduit_shaken).find(|k| !state.roster.index.contains_key(k.as_str())) {
        return Err(format!("cast {}: {k} is no unit of this game (a conduit for {})", c.seq, c.spell));
    }
    // 3.6.1 token-drain reservation: a target unit cannot spend the N spell tokens at risk to interfere.
    let drain = crate::spell::token_drain_of(&spell.name, &spell.effect_kind, rules_epoch);
    if drain > 0 && !c.interference_sources.is_empty() {
        let mut seen = Vec::new();
        for tk in &c.targets {
            let Some(&ti) = state.roster.index.get(tk.as_str()) else { continue };
            let host = state.attached_to.get(ti).copied().flatten().unwrap_or(ti);
            if seen.contains(&host) { continue; }
            seen.push(host);
            let members = crate::sim::caster_members_of(statics, state, host, true);
            let max_spend = (members.iter().map(|&m| left[m].max(0)).sum::<i64>() - drain).max(0);
            let spent: i64 = c.interference_sources.iter()
                .filter_map(|(pk, n)| state.roster.index.get(pk.as_str()).filter(|i| members.contains(i)).map(|_| *n))
                .sum();
            if spent > max_spend {
                return Err(format!("cast {}: {} cannot spend the spell tokens targeted by {} to interfere",
                    c.seq, statics[state.roster.profile[host]].name, c.spell));
            }
        }
    }
    let named = |key: &str| crate::sim::payer_of(state, key).map_or_else(|| key.to_string(), |(i, _)| statics[state.roster.profile[i]].name.clone());
    // GF v3.6.1 Spell Accumulator: only one that may lend to this caster pays a part of the price (the reach is `cast_payers`').
    if let Some((k, _)) = c.lent.iter().find(|(k, _)| crate::sim::payer_of(state, k).is_none_or(|(u, lent)|
        lent != crate::sim::own_tokens(statics, state, u) || !crate::sim::lends_price(statics, state, u, ci, rules_epoch))) {
        return Err(format!("cast {}: {} may not lend {} spell tokens for {}", c.seq, named(k), caster.name, c.spell));
    }
    let purse = |key: &str| crate::sim::payer_of(state, key).map(|(i, lent)| if lent { state.units() + i } else { i });
    // CC-5b: check the threshold at the game's epoch, then pay boost and interference in listed order.
    let debits = match crate::spell::cast_payment(spell.threshold, &c.caster, c.threshold, &c.lent, c.boost,
        &c.boost_sources, c.interference, &c.interference_sources, rules_epoch, |key| purse(key).map(|i| left[i])) {
        Ok(debits) => debits,
        Err(err) => return Err(format!("cast {}: {}", c.seq, err.message(&c.spell, named))),
    };
    for (key, n) in &debits {
        if let Some(i) = purse(key) { left[i] -= n; }
    }
    if spell.effect_kind == "damage" {
        if let Some(why) = damage_break(c, spell) {
            return Err(format!("cast {}: {why}", c.seq));
        }
    }
    Ok(debits)
}

/// CC-6a/6b/7a/7b + one-core-cast K2 (W1/W2/W3): why the core cannot resolve a damage spell's hits, `None` when it can.
/// Weapon rules: all ported damage-spell facets (`AP`, `Deadly`, `Surge`, `Hazardous`, `Crack`, `Blast`, `Bane`, `Lacerate`,
/// `Shred`, `Destructive`, `Fracture`, `Puncture`, `Disintegrate`, `Shatter`, `Tear`, `Purge`, `Decimate`, `Obliterate`,
/// `Reap`, `Fragment`, `Pierce`, `Smash`, `Demolish`, `Scourge`); unknown rules stay refused. Every target rule and live
/// record (Armor, Shielded, Guarded, Fortified, growth markers, Regeneration family, live buffs/debuffs including records
/// placed by earlier casts of the same activation) is resolved by `sim::tray_spell_damage`.
fn damage_break(c: &CastInput, spell: &crate::rules::Spell) -> Option<String> {
    let rule = spell.weapon_rules.iter().find(|r| r.split('(').next().is_none_or(|n| !matches!(
        n.trim(),
        "AP" | "Deadly" | "Surge" | "Hazardous" | "Crack" | "Blast" | "Bane" | "Lacerate" | "Shred"
            | "Destructive" | "Fracture" | "Puncture" | "Disintegrate" | "Shatter" | "Tear"
            | "Purge" | "Decimate" | "Obliterate" | "Reap" | "Fragment"
            | "Pierce" | "Smash" | "Demolish" | "Scourge"
    )))?;
    Some(format!("the core does not resolve the {rule} rule of {} yet", c.spell))
}

/// Spell names `caster` has already tried in the open activation (`State::spells_tried`).
/// Empty below `EPOCH_179_CASTER_ONCE_PER_SPELL` or when `caster` is unknown.
pub fn tried_spells<'a>(state: &'a State, caster: &str, rules_epoch: u32) -> &'a [String] {
    if !rule_on(rules_epoch, crate::acts::EPOCH_179_CASTER_ONCE_PER_SPELL) {
        return &[];
    }
    state.roster.index.get(caster)
        .and_then(|&ci| state.spells_tried.get(ci))
        .map_or(&[], Vec::as_slice)
}

/// CC-5a: the first planned cast in the transcript that `cast_break` refuses, as (its input index, the sentence), or the
/// ordered `cast_payment` debits of every planned cast in plan order (U50: the tray applies these, not a re-derivation).
fn cast_check(statics: &[UnitStatic], state: &State, t: &[Input], seams: Seams) -> Result<CastPayments, (usize, String)> {
    let rules_epoch = seams.rules_epoch;
    let mut left = [&state.casts[..], &state.lends[..]].concat();
    let mut tried = if rule_on(rules_epoch, crate::acts::EPOCH_179_CASTER_ONCE_PER_SPELL) {
        (*state.spells_tried).clone()
    } else {
        Vec::new()
    };
    let mut payments = Vec::new();
    for (i, x) in t.iter().enumerate() {
        if let Input::Cast(c) = x {
            match cast_break(statics, state, &mut left, &mut tried, c, t, seams) {
                Ok(debits) => payments.push(debits),
                Err(why) => return Err((i, why)),
            }
        }
    }
    Ok(payments)
}

/// P4.0-5: the ids of the Takedown model-pick choice (`takedown_model:<shooter>:<target>`) start with this.
const TAKEDOWN_MODEL: &str = "takedown_model:";
/// The ids of the wound-allocation choice (`wound_alloc:<shooter>:<target>:<group>`) start with this.
const WOUND_ALLOC: &str = "wound_alloc:";
/// CC-9b/9c: the ids of the cast-interference choice (`interference:<seq>:<caster>:<slot>`) start with this.
const INTERFERENCE: &str = "interference:";
/// The player's spot-marker offer (`spot_markers:<shooter>:<target>`, options "0".."N", the attacker's count of the target's Precision
/// Spotter markers to remove; with `:ap` behind it the Piercing Spotter's): an interference-shaped count choice; no answer
/// takes all of them (the AI's rule).
const SPOT_MARKERS: &str = "spot_markers:";
/// The owner's Precision Spotter target (`spot_target:<bearer>`, a free answer: an enemy key in the entry's range and sight, the core
/// refuses any other); no answer spots the nearest (the AI's rule).
const SPOT_TARGET: &str = "spot_target:";
/// The owner's Precision Tag target (`tag_target:<bearer>`, a free answer: one enemy key to stack X tokens, or at 3.6+ 2..=X
/// comma-separated enemy keys to spread 1 token each); `auto` (the card's Automatic) or no answer keeps the automatic
/// `tag_picks` rule (AI and recorded games).
const TAG_TARGET: &str = "tag_target:";
/// E-24: the ids of the defender's strike-back choice (`strike_back:<charger>:<defender>`, options `strike` / `hold`) start with this.
const STRIKE_BACK: &str = "strike_back:";
/// Step 29b: the ids of the defender's Blast split choice (`blast_split:<shooter>:<target>`) start with this.
const BLAST_SPLIT: &str = "blast_split:";
/// Step 29d: the attacker's push (`push:<attacker>:<target>`, push | no) and its spot (`push_to:<attacker>:<target>`).
const PUSH: &str = "push:";
const PUSH_TO: &str = "push_to:";
/// Owner's straight-line push spot for Mind Control and its spell twins (`mind_control:<bearer>:<target>`).
const MIND_CONTROL: &str = "mind_control:";
/// Step 29d-2: the defender's own placement of the pushed unit's other models (`push_replace:<target>`).
const PUSH_REPLACE: &str = "push_replace:";
/// Post-melee consolidation or 1" pull-back (`post_melee:<unit>`), answered by the moving unit's owner.
const POST_MELEE: &str = "post_melee:";
/// Step 22a (OD-2: a player's own pick is asked of the player): the ids of the Versatile mode choice
/// (`versatile_mode:<activating unit>`, options `ap` / `hit`) start with this. It rides the strike-back list (a two-way choice).
const VERSATILE_MODE: &str = "versatile_mode:";
/// The defending unit chooses once before the dice for each incoming attack.
const VERSATILE_DEFENSE: &str = "versatile_defense:";
/// Human owner choice of whether a living Hero tests morale for its unit (`hero_morale:<unit>`, options `hero` / `unit`).
const HERO_MORALE: &str = "hero_morale:";
/// Whether the unit that may roll for Reckless Piercing does (`reckless_piercing:<unit>`, options `roll` / `skip`).
const RECKLESS_PIERCING: &str = "reckless_piercing:";

/// One activation through the step API: the order rules, then the declared
/// action (not moving = Hold) on the supplied faces and the LAST placement (`check_move` first).
/// A new entry: the AI's resolver path is untouched. `NeedRoll.index` is the
/// roll's, not the transcript's; a refusal of the whole transcript is at `t.len()`.
pub fn step_activation(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool) -> ActStep {
    step_recorded(statics, state, unit, terrain, seams, t, enforce, false, &std::cell::RefCell::default(), false, &std::cell::RefCell::default())
}

/// The read-only volley_shots query: `step_activation` over `t` (the session's transcript plus the shoot intent) on a
/// throw-away run, answered with the weapons the volley's own selection seam kept (`dice::VolleyShot`, roll order)
/// and the step it reached. `state` is only read: no slot, no ledger and no die changes. It runs the tray in check
/// mode: dice not supplied yet are answered neutrally and do not make a weapon inexact. A caller asks for each
/// target alone; no split is sent here.
pub fn volley_shots(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool) -> (ActStep, Vec<crate::dice::VolleyShot>) {
    let shots = std::cell::RefCell::default();
    let step = step_recorded(statics, state, unit, terrain, seams, t, enforce, true, &shots, false, &std::cell::RefCell::default());
    (step, shots.take())
}

/// [`volley_shots`] with the read-only refusal detail (`shot_refusal::ShotRefusal`), asked only when the volley
/// answered "nothing fires": every living member's guns and their first stop.
pub fn volley_shots_detail(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool) -> (ActStep, Vec<crate::dice::VolleyShot>, Option<crate::shot_refusal::ShotRefusal>) {
    let (shots, refusals) = (std::cell::RefCell::default(), std::cell::RefCell::default());
    let step = step_recorded(statics, state, unit, terrain, seams, t, enforce, true, &shots, true, &refusals);
    let refusal = if matches!(step, ActStep::Refused { .. }) { None } else { refusals.take().map(|guns| crate::shot_refusal::ShotRefusal { guns }) };
    (step, shots.take(), refusal)
}

/// GF/AoF Advanced Rulebook v3.6.0 p.10, Melee Morale: "the number of wounds each unit took during this activation", the part the
/// activating unit `at` took before the table captured the board: the wounds its unit (the host and the host's joined heroes) lost
/// since `start`, its combined wounds at the activation start as the table snapshotted them, or `dangerous`, what the table's
/// Dangerous test on the move cost it, whichever is more. `None` start (no snapshot) or no unit = the Dangerous wounds alone.
pub fn taken_before_capture(state: &State, at: Option<usize>, start: Option<i64>, dangerous: i64) -> i64 {
    let (Some(i), Some(start)) = (at, start) else { return dangerous.max(0) };
    let host = state.attached_to.get(i).copied().flatten().unwrap_or(i);
    let chain = std::iter::once(host).chain(state.attached.get(host).into_iter().flatten().copied());
    let now: i64 = chain.map(|u| state.wounds.get(u).map_or(0, |w| w.iter().sum::<i64>())).sum();
    (start - now).max(dangerous).max(0)
}

#[allow(clippy::too_many_arguments)]
fn step_recorded(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool,
    check: bool, shots: &std::cell::RefCell<Vec<crate::dice::VolleyShot>>, detail: bool,
    refusals: &std::cell::RefCell<Option<Vec<crate::shot_refusal::RefusalGun>>>) -> ActStep {
    let at = state.roster.index.get(unit).copied();
    let name = at.map_or(unit, |i| statics[state.roster.profile[i]].name.as_str());
    if let Err((index, reason)) = order_check(name, t) {
        return ActStep::Refused { index, reason };
    }
    // one-core-cast DOOR (Q1): `[Begin, Exited?, Placed?, Casts, ..]` is a player's cast mid-activation: it is measured from where the
    // caster stands (the placement, else where it left its transport), and the answer's board puts the caster chain back on its start, so the activation's later intent still
    // sees the whole move. Indices of a refusal are the caller's.
    if let (Some(casts), Some(si)) = (t.iter().position(|x| *x == Input::Casts).filter(|&c| c > 1), at) {
        let p = if let Input::Placed { at, .. } = &t[casts - 1] { at } else { &state.positions[si] };
        let chain: Vec<usize> = std::iter::once(si).chain(state.attached[si].iter().copied().filter(|_| p.len() == placed_chain_len(state, si))).collect();
        if p.len() != state.positions[si].len() && p.len() != placed_chain_len(state, si) {
            return ActStep::Refused { index: casts - 1, reason: format!("the placement has {} models, {name} has {}", p.len(), state.positions[si].len()) };
        }
        let mut moved = state.clone();
        let mut k = 0;
        for &u in &chain {
            let n = moved.positions[u].len();
            moved.positions[u] = p[k..k + n].to_vec();
            k += n;
        }
        // "Once": the move used the speed spell the unit carried, so the same spell cast now is a new one, no second of the same.
        let used = late_speed_spell(statics, state, unit, t, seams.rules_epoch)
            .and_then(|(u, spell, _)| moved.buffs[u].iter().position(|b| *b.name == *spell).map(|i| (u, i, moved.buffs[u].remove(i))));
        let rest: Vec<Input> = std::iter::once(Input::Begin).chain(t[casts..].iter().cloned()).collect();
        return match step_recorded(statics, &moved, unit, terrain, seams, &rest, enforce, check, shots, detail, refusals) {
            ActStep::Done { state: mut s, mut lines, mut line_casters, landings, unported, revived, reanimation_skip, volley_fired, speed_move, cast_over, cast_landings } => {
                let said = s.lent_late.len() > state.lent_late.len(); // a rule for the start of the activation: its line is there
                if left_start(state, si, &t[..casts]) {
                    s.bands[si] = state.bands[si];
                    s.lent_late.clone_from(&state.lent_late);
                }
                if let Some(spell) = waiting_speed_spell(statics, state, &s, unit, t, seams.rules_epoch) {
                    let landed = s.cast_buffs.iter().find(|b| b.0 == si && *b.1.name == *spell).map(|b| (si, b.1.clone()));
                    s.lent_late.extend(landed);
                    let text = format!("{spell} on {name}: cast after the move, it counts for the next one");
                    lines.extend((!said).then(|| LogLine { rule: "cast", category: Category::Combat, side: state.player[si], text, detail: None }));
                    if !said { line_casters.push(late_speed_spell(statics, state, unit, t, seams.rules_epoch).map(|(_, _, caster)| caster.to_string())); }
                } else if let Some((u, i, first)) = used {
                    let at = i.min(s.buffs[u].len());
                    s.buffs[u].insert(at, first);
                }
                for &u in &chain {
                    s.positions[u] = back_to_start(&s.positions[u], &moved.positions[u], &state.positions[u]);
                }
                ActStep::Done { state: s, lines, line_casters, landings, unported, revived, reanimation_skip, volley_fired, speed_move, cast_over, cast_landings }
            }
            ActStep::Refused { index, reason } => ActStep::Refused { index: if index == 0 { 0 } else { index + casts - 1 }, reason },
            other => other,
        };
    }
    // CC-5a: the static checks come first, each break with its own sentence at its cast's index, before any resolver: so before the
    // Dangerous die and before any token is spent.
    let cast_payments = match cast_check(statics, state, t, seams) {
        Ok(payments) => payments,
        Err((index, reason)) => return ActStep::Refused { index, reason },
    };
    if t.get(1) == Some(&Input::Start) {
        return start_alone(statics, state, unit, terrain, seams, t, check);
    }
    // D-PAR3 14a/14b: `order_check` keeps a `Paid` at index 1; the start and the beats ride the tray, the Dangerous test the seams.
    // `Input::Casts`: the table paid the start (including Surprise Attack) and the Dangerous test; the tray stops after the cast slot, before the beats.
    let casts_alone = t.get(1) == Some(&Input::Casts);
    let (paid_start, paid_dangerous, paid_beats, paid_surprise, paid_pre_melee) = match t.get(1) {
        Some(Input::Paid { start, dangerous, beats, surprise, pre_melee, wounds_start, .. }) => (*start, *dangerous, *beats, *surprise,
            [taken_before_capture(state, at, *wounds_start, pre_melee[0]), pre_melee[1]]),
        Some(Input::Casts) => (true, true, false, true, [0, 0]),
        _ => (false, false, false, false, [0, 0]),
    };
    let paid_bounding_in = if let Some(Input::Paid { bounding_in, .. }) = t.get(1) { bounding_in.clone() } else { StartInches::default() };
    let casts: Vec<CastInput> = t.iter().filter_map(|x| if let Input::Cast(c) = x { Some(c.clone()) } else { None }).collect();
    if paid_beats && !casts.is_empty() {
        return ActStep::Refused { index: 1, reason: "the table paid the pre-attack phase, so it cast already: no cast input".to_string() };
    }
    let consolidate: Vec<ConsolidatePlan> = t.iter().filter_map(|x| if let Input::Consolidate(c) = x { Some(c.clone()) } else { None }).collect();
    // Before any resolver runs: no die is drawn and no state is resolved. A `Placed` in the
    // transcript is simply dropped (the table puts the models back).
    if t.last() == Some(&Input::Cancel) {
        let side = at.map_or(0, |i| state.player[i]);
        let text = format!("{name} cancelled its activation - back at its start.");
        return ActStep::Cancelled { lines: vec![LogLine { rule: "activation_cancel", category: Category::Movement, side, text, detail: None }] };
    }
    let declared = if casts_alone { Some((1, HOLD, None, None, None, (false, false), None)) } else { t.iter().enumerate().find_map(|(i, x)| match x {
        Input::Intent { kind, shoot, split, charge, no_step, no_defender_step, teleport } => Some((i, *kind, shoot.clone(), split.clone(), charge.clone(), (*no_step, *no_defender_step), *teleport)),
        _ => None,
    }) };
    let Some((at_intent, declared, shoot, split, charge, (no_step, no_defender_step), teleport)) = declared else {
        return ActStep::Open;
    };
    if teleport.is_some_and(|p| !p[0].is_finite() || !p[1].is_finite()) {
        return ActStep::Refused { index: at_intent, reason: "teleport destination is not finite".to_string() };
    }
    let placed = t.iter().rev().find_map(|x| match x {
        Input::Placed { at, trails, .. } => Some((at.clone(), trails.clone())),
        _ => None,
    });
    // AoF: Regiments (p.12): a Shaken block the player turned by hand has made its pivot with that turn. Nothing is placed;
    // the turn is taken, logged and replayed as the answer to the pivot question.
    let by_hand = at.filter(|&i| recovers_as_block(state, i, seams.rules_epoch)).and_then(|i| {
        let pi = t.iter().rposition(|x| matches!(x, Input::Placed { .. }))?;
        let Input::Placed { at: spots, trails, pose: Some(pose), .. } = &t[pi] else { return None };
        let deg = shaken::turn_by_hand(state, i, name, *pose, (spots, trails), seams, terrain).ok()?;
        Some((pi, format!("pivot:{deg}")))
    });
    let placed = placed.filter(|_| by_hand.is_none());
    // AoF: Regiments: a block that only turned has held, and so has one nobody touched (that is also the Hold an Indirect
    // waiver asks for). The turn lands about the start's centre, whatever the hand drifted.
    let raw_pose = t.iter().rev().find_map(|x| match x { Input::Placed { pose, .. } => Some(*pose), _ => None }).flatten();
    let turned = at.zip(placed.as_ref()).and_then(|(i, (p, _))| block_turn::turned(state, i, declared, p, raw_pose, seams.rules_epoch));
    let untouched = placed.is_none() && teleport.is_none() && !t.contains(&Input::Exited)
        && at.is_some_and(|i| block_turn::open(state, i, declared, seams.rules_epoch).is_some());
    let stood = if turned.is_some() || untouched { HOLD } else { declared };
    let block_pose = turned.as_ref().map(|x| x.0).or(raw_pose);
    let placed = turned.map(|x| (x.1, Vec::new())).or(placed);
    // A placement that carries the joined Heroes is compared with where all of them started: a Hero drawn alone is a move of
    // the unit, and a unit that stays with its Hero is a Hold.
    let whole = at.zip(placed.as_ref()).and_then(|(i, (p, _))| with_heroes(state, i, p.len(), seams.rules_epoch));
    let start = at.map_or(&[][..], |i| whole.as_ref().unwrap_or(state).positions[i].as_slice());
    // A step inside the inches rolled at the start: the unit keeps its Hold and has moved (`activation::rolled_hold`).
    let (kind, way) = match at {
        Some(i) if teleport.is_none() && placed.is_some() && !t.contains(&Input::Exited) => placed_kind(state, i, declared, t, seams, terrain),
        _ => (if teleport.is_some() { declared } else { effective_kind(stood, start, placed.as_ref().map(|(p, _)| p.as_slice())) }, Way::Unmeasured),
    };
    let stepped = match way { Way::Stepped(who, inches) => Some((who, inches)), _ => None };
    // After its own exit the unit has made an Advance: it may shoot, never as a Hold, and it cannot charge.
    let (kind, exited) = after_exit(declared, kind, t.contains(&Input::Exited), seams.rules_epoch);
    if exited && declared == CHARGE && enforce {
        return ActStep::Refused { index: at_intent, reason: exited_refusal(name) };
    }
    // The exit was that Advance: it uses up the lent rules an Advance uses up.
    let mut left = None;
    if let (true, Some(i)) = (exited, at) {
        crate::lent::moved(statics, left.insert(state.clone()), i, ADVANCE);
    }
    let state = left.as_ref().unwrap_or(state);
    let recovering = at.is_some_and(|i| recovers_as_block(state, i, seams.rules_epoch));
    // Count the walk to the take-off point, even when a trail returns to the start.
    let walked_path = (teleport.is_some() || recovering) && placed.as_ref().is_some_and(|(p, trails)| !stood_still(start, p) || trails.iter().any(|w| walked(w)));
    let hop_only = teleport.is_some() && !walked_path;
    // `kind`, not `declared`: the table declares Advance at every Start, and a unit that did not move stayed idle.
    if recovering && (kind != HOLD || shoot.is_some() || split.as_ref().is_some_and(|s| !s.is_empty())
        || charge.is_some() || teleport.is_some() || !casts.is_empty()
        || walked_path)
    {
        return ActStep::Refused { index: at_intent, reason: format!("Shaken: {name} must stay idle.") };
    }
    if rush_blocks_shooting(kind) && shoot.is_some() {
        let own_qs = rule_on(seams.rules_epoch, crate::acts::EPOCH_149_HUMAN_QUICK_SHOT)
            && at.is_some_and(|si| !crate::sim::rush_shooters(statics, state, si, seams.rules_epoch).0.is_empty());
        let mark_qs = !own_qs && at.is_some_and(|si| {
            let marked = |key: &str| {
                state.roster.index.get(key).copied()
                    .map(|t| crate::sim::combat_unit(state, t, seams))
                    .is_some_and(|ti| crate::sim::quick_shot_marked(state, si, ti, seams.rules_epoch))
            };
            marked(shoot.as_deref().unwrap_or(""))
                && split.as_deref().unwrap_or(&[]).iter().all(|s| marked(&s.target))
        });
        if !own_qs && !mark_qs {
            return ActStep::Refused { index: at_intent, reason: format!("{name} rushed this activation - it cannot shoot.") };
        }
    }
    // CC-9b: route every `Choice` by id prefix (`takedown_model:`, `wound_alloc:`, `interference:`); any other prefix is
    // refused with a sentence. Within each kind the last entry per id wins; without one the core's automatic pick stands.
    let mut takedown: Vec<(usize, &str, &str)> = Vec::new();
    let mut wound: Vec<(usize, String, Option<Vec<usize>>)> = Vec::new();
    let mut interference: Vec<(usize, String, Option<i64>)> = Vec::new();
    let mut strike_back: Vec<(usize, String, Option<bool>)> = Vec::new();
    let mut automatic = Vec::new();
    let mut blast: Vec<(usize, String, Option<Vec<String>>)> = Vec::new();
    let mut free: Vec<(usize, String, Option<String>)> = Vec::new();
    for (i, x) in t.iter().enumerate() {
        let Input::Choice { id, option } = x else { continue };
        // A core-opened choice reappears on each step. An explicit decline keeps the automatic result.
        if option == "auto" && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            && [WOUND_ALLOC, BLAST_SPLIT, VERSATILE_DEFENSE, HERO_MORALE].iter().any(|prefix| id.starts_with(prefix))
        {
            automatic.push(id);
            continue;
        }
        if id.starts_with(TAKEDOWN_MODEL) && (id.ends_with(":melee") || id.contains(":cast:")) {
            // From `EPOCH_192_TAKEDOWN_JOINED_HERO_PICK` a joined Hero answers `hero:<key>`, carried as its pick token
            // (`sim::takedown_hero_token`); the melee offers it only from 192, so an older transcript's answer is refused there.
            let hero = option.strip_prefix("hero:").and_then(|k| state.roster.index.get(k)).map(|&h| crate::sim::takedown_hero_token(h));
            let slot = option.strip_prefix("slot:").and_then(|s| s.parse::<usize>().ok()).or(hero);
            if !option.is_empty() && slot.is_none() {
                return ActStep::Refused { index: i, reason: format!("{option} is not a slot (slot:<n>) or a joined Hero (hero:<key>) for {id}") };
            }
            wound.retain(|w| w.1 != *id);
            wound.push((i, id.clone(), slot.map(|n| vec![n])));
        } else if id.starts_with(TAKEDOWN_MODEL) {
            takedown.retain(|c| c.1 != id);
            takedown.push((i, id, option));
        } else if id.starts_with(WOUND_ALLOC) {
            let slots = option.split(',').map(|s| s.strip_prefix("slot:")?.parse::<usize>().ok()).collect::<Option<Vec<_>>>();
            if !option.is_empty() && slots.is_none() {
                return ActStep::Refused { index: i, reason: format!("{option} is not a slot list (slot:<n>,..) for {id}") };
            }
            wound.retain(|w| w.1 != *id);
            wound.push((i, id.clone(), slots.filter(|_| !option.is_empty())));
        } else if id.starts_with(INTERFERENCE) || id.starts_with(SPOT_MARKERS) {
            let count = if option.is_empty() {
                None
            } else {
                let plain = option.bytes().all(|b| b.is_ascii_digit()) && (option.len() == 1 || !option.starts_with('0'));
                let Some(n) = plain.then(|| option.parse::<i64>().ok()).flatten() else {
                    return ActStep::Refused { index: i, reason: format!("{option} is not a token count (0..N) for {id}") };
                };
                Some(n)
            };
            interference.retain(|w| w.1 != *id);
            interference.push((i, id.clone(), count));
        } else if id.starts_with(STRIKE_BACK) {
            let answer = match option.as_str() {
                "" => None,
                "strike" => Some(true),
                "hold" => Some(false),
                _ => return ActStep::Refused { index: i, reason: format!("{option} is not an option of {id} (options: strike, hold)") },
            };
            strike_back.retain(|w| w.1 != *id);
            strike_back.push((i, id.clone(), answer));
        } else if id.starts_with(PUSH) {
            let answer = match option.as_str() {
                "" => None,
                "push" => Some(true),
                "no" => Some(false),
                _ => return ActStep::Refused { index: i, reason: format!("{option} is not an option of {id} (options: push, no)") },
            };
            strike_back.retain(|w| w.1 != *id);
            strike_back.push((i, id.clone(), answer));
        } else if id.starts_with(PUSH_TO) || id.starts_with(PUSH_REPLACE) || id.starts_with(POST_MELEE) || id.starts_with(SPOT_TARGET) || id.starts_with(TAG_TARGET) || id.starts_with(MIND_CONTROL)
            || id.starts_with(VERSATILE_DEFENSE) || (rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_PARRY_PICK) && id.starts_with("parry_pick:"))
            || (rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && id.starts_with("feat:"))
            || (recovering && *id == shaken::pivot_id(unit)) {
            free.retain(|w| w.1 != *id);
            free.push((i, id.clone(), (id.starts_with("parry_pick:") || !option.is_empty()).then(|| option.clone())));
        } else if id.starts_with(BLAST_SPLIT) {
            blast.retain(|w| w.1 != *id);
            blast.push((i, id.clone(), (!option.is_empty()).then(|| option.split(',').map(String::from).collect())));
        } else if id.starts_with(VERSATILE_MODE) {
            if *id != format!("{VERSATILE_MODE}{unit}") {
                return ActStep::Refused { index: i, reason: format!("the open choice is {VERSATILE_MODE}{unit}, not {id}") };
            }
            let answer = match option.as_str() {
                "" => None,
                "ap" => Some(true),
                "hit" => Some(false),
                _ => return ActStep::Refused { index: i, reason: format!("{option} is not an option of {id} (options: ap, hit)") },
            };
            strike_back.retain(|w| w.1 != *id);
            strike_back.push((i, id.clone(), answer));
        } else if id.starts_with(RECKLESS_PIERCING) {
            let answer = match option.as_str() { "" => None, "roll" => Some(true), "skip" => Some(false),
                _ => return ActStep::Refused { index: i, reason: format!("{option} is not an option of {id} (options: roll, skip)") } };
            strike_back.retain(|w| w.1 != *id);
            strike_back.push((i, id.clone(), answer));
        } else if id.starts_with(HERO_MORALE) {
            let answer = match option.as_str() { "" => None, "hero" => Some(true), "unit" => Some(false),
                _ => return ActStep::Refused { index: i, reason: format!("{option} is not an option of {id} (options: hero, unit)") } };
            strike_back.retain(|w| w.1 != *id);
            strike_back.push((i, id.clone(), answer));
        } else if id.starts_with(REANIMATION_CHOICE) {
            return ActStep::Refused { index: i, reason: format!("{id} is answered in the activation start alone, never in an action") };
        } else {
            return ActStep::Refused {
                index: i,
                reason: format!("unknown choice kind {id} (expected {TAKEDOWN_MODEL}, {WOUND_ALLOC}, {INTERFERENCE}, {SPOT_MARKERS}, {SPOT_TARGET}, {TAG_TARGET}, {STRIKE_BACK}, {BLAST_SPLIT}, {PUSH}, {PUSH_TO}, {PUSH_REPLACE}, {POST_MELEE}, {MIND_CONTROL}, {RECKLESS_PIERCING} or {VERSATILE_MODE})"),
            };
        }
    }
    if let Some((pi, option)) = by_hand.clone() {
        free.retain(|w| w.1 != shaken::pivot_id(unit));
        free.push((pi, shaken::pivot_id(unit), Some(option)));
    }
    let mut seams = seams;
    seams.no_dangerous |= paid_dangerous; // D-PAR3 14b: the table rolled this move's test (its end morale is the table's too)
    // An empty probe where the core opens no Takedown pick (fewer than two options) asks nothing: the automatic pick stands,
    // so the table probes without counting models or mirroring the epoch.
    // A bonus-only pick waits for Use. Ordinary Takedown weapons still pick on Keep.
    let shot_use = free.iter().find(|c| c.1 == crate::dice::Feat::TakedownShot.id("shoot", unit))
        .map(|c| c.2.as_deref() == Some("use"));
    // From 199 each target of a split has its own Choice entry. Reuse the volley's assignment
    // of weapons to targets, including its pooled fallback. Distances play no part in this lookup.
    let groups = at.filter(|_| !takedown.is_empty() && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS))
        .and_then(|si| crate::sim::split_plan(split.as_ref(), statics, state, si, shoot.as_deref()?, seams, false).0);
    let mut picks = Vec::new();
    // Older recordings and unsplit fire read just the last answer for the whole volley.
    let skip = if groups.is_none() { takedown.len().saturating_sub(1) } else { 0 };
    for (i, id, option) in takedown.into_iter().skip(skip) {
        let group = groups.as_ref().and_then(|gs| gs.iter().find(|g| id == format!("{TAKEDOWN_MODEL}{unit}:{}", g.key)));
        let target = if groups.is_some() { group.map(|g| g.key.as_str()) } else { shoot.as_deref() };
        let open = at.and_then(|si| takedown_choice(statics, state, si, target, seams, shot_use, group));
        // A missing or dead slot leaves this group on automatic. A forged Hero is still refused.
        let slot = option.strip_prefix("slot:").and_then(|n| n.split(':').next()?.parse::<usize>().ok());
        let listed = open.as_ref().is_some_and(|(_, options, _)| options.iter().any(|o| o == option));
        if group.is_some() && slot.is_some() && !listed {
            continue;
        }
        let Some((want, options, owner)) = open else {
            if option.is_empty() {
                continue;
            }
            return ActStep::Refused { index: i, reason: format!("no choice is open in this activation (got {id})") };
        };
        if id != want {
            return ActStep::Refused { index: i, reason: format!("the open choice is {want}, not {id}") };
        }
        if option.is_empty() {
            return ActStep::NeedChoice { id: want, options, owner, wounds: 0, deadly: Vec::new(), lines: Vec::new(), line_casters: Vec::new(), landings: Vec::new(), parry: None, payers: Vec::new(), cast_over: None, cast_landings: None };
        }
        let model = if let Some(hero) = option.strip_prefix("hero:").filter(|_| listed).and_then(|k| state.roster.index.get(k)) {
            TakedownModel::Hero(*hero)
        } else {
            let Some(slot) = slot.filter(|_| listed) else {
                return ActStep::Refused { index: i, reason: format!("{option} is not an option of {want} (options: {})", options.join(", ")) };
            };
            TakedownModel::Slot(slot)
        };
        if let Some(g) = group {
            picks.push((g.key.as_str(), model));
        } else {
            match model {
                TakedownModel::Slot(slot) => seams.takedown_pick = Some(slot),
                TakedownModel::Hero(hero) => seams.takedown_hero = Some(hero),
            }
        }
    }
    if let Some((i, id, _)) = interference.iter().find(|c| c.2.is_some() && casts.is_empty() && c.1.starts_with(INTERFERENCE)) {
        return ActStep::Refused { index: *i, reason: format!("no interference choice is open in this activation (got {id})") };
    }
    // A charge on the step path is the TABLE's charge (the move, the snap, the pile-in), whatever the header's
    // search knobs say: the ported movement is ON and the plain-only imagination OFF. Without it the resolver skips the move,
    // finds no contact and answers a fightless `Done` (measured at the Godot door: empty lines, empty delta).
    if kind == CHARGE {
        seams = Seams { movement: true, plain_only: false, charge_direct: true, ..seams };
    }
    let mut moved = Vec::new();
    let aircraft = at.is_some_and(|i| aircraft_passage(state.aircraft[i], seams.rules_epoch));
    if declared == CHARGE {
        let target = charge.as_ref().and_then(|k| state.roster.index.get(k)).map(|&i| crate::sim::charge_target_unit(state, i, seams));
        if aircraft || target.is_some_and(|i| aircraft_passage(state.aircraft[i], seams.rules_epoch)) {
            return ActStep::Refused { index: at_intent, reason: "Aircraft cannot charge or be charged.".into() };
        }
    }
    // AoF: Regiments: the placed block's end pose, read from `PENDING_EPOCH_AOFR_BLOCK_MOVE` for a unit with a block.
    let pose = block_pose
        .filter(|_| by_hand.is_none() && rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE) && at.is_some_and(|i| crate::regiment::block(state, i).is_some()));
    // The sim moves every model of the block by the placement, so it names all of them.
    if let (Some(_), Some((p, _)), Some(si)) = (pose, &placed, at) {
        if p.len() != placed_chain_len(state, si) {
            return ActStep::Refused { index: at_intent, reason: "placement does not match the unit's models".to_string() };
        }
    }
    // AoF: Regiments: a block's models set down somewhere else name its pose, else its front stays behind.
    if let (None, Some((p, _)), Some(si)) = (block_pose, &placed, at) {
        let after = placed_state(state, si, p, seams);
        let off = std::iter::once(si).chain(state.attached[si].iter().copied()).any(|u| !stood_still(&state.positions[u], &after.positions[u]));
        if off && rule_on(seams.rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE) && crate::regiment::block(state, si).is_some() {
            return ActStep::Refused { index: at_intent, reason: format!("{name}: a block is set down with its pose") };
        }
    }
    // A placed Advance can end where it began. Check its route even when effective_kind reports Hold; a block's turn
    // on a Hold is checked too.
    let check_path = kind != HOLD || stepped.is_some() || pose.is_some() || (aircraft && matches!(declared, ADVANCE | RUSH) && placed.is_some());
    if let Some(si) = at.filter(|&i| aircraft && !casts_alone && !check_path && declared != ADVANCE && !state.shaken[i]) {
        let reason = AIRCRAFT_ADVANCE_ONLY;
        if enforce { return ActStep::Refused { index: at_intent, reason: reason.into() }; }
        moved.push(LogLine { rule: "aircraft", category: Category::Movement, side: state.player[si], text: reason.into(), detail: None });
    }
    // A Hold goes no further than the inches rolled for it; past them the unit had to declare the move.
    if let (Way::Over, HOLD, Some(index), Some(si)) = (way, declared, t.iter().rposition(|x| matches!(x, Input::Placed { .. })), at) {
        let reason = format!("{name}: a Hold moves no further than the inches rolled for it");
        if enforce { return ActStep::Refused { index, reason }; }
        moved.push(LogLine { rule: "bounding", category: Category::Movement, side: state.player[si], text: reason, detail: None });
    }
    // a move goes by the inches the table rolled for it at the start, as a recorded act carries them
    let mut traced = if matches!(kind, ADVANCE | RUSH | CHARGE) { paid_bounding_in.traced() } else { Vec::new() };
    if let Some(Input::TeleportSpace { who, .. }) = t.get(at_intent - 1) { traced.extend(who.iter().map(|k| crate::placement::chosen(k))); }
    let traced = Some(traced).filter(|list| !list.is_empty());
    let action = Action { kind, unit: unit.to_string(), dest: None, shoot, charge, patient: false, split, traced, teleport };
    if let (true, Some((p, trails)), Some(pi), Some(si)) = (check_path, &placed, t.iter().rposition(|x| matches!(x, Input::Placed { .. })), at) {
        // A Hold with a rolled step has no mode of its own for the walk: it is checked as the Advance it could have been.
        // A missed charge used Charge inches for the walk. Its action and Teleport still follow the Rush.
        let missed = declared == RUSH && kind == RUSH && action.shoot.is_none() && action.split.is_none()
            && action.charge.is_none() && t[..at_intent].iter().any(|x| matches!(x, Input::MissedCharge(_)));
        let touched = t[..at_intent].iter().find_map(|x| match x { Input::MissedCharge(enemy) => enemy.clone(), _ => None });
        let mode = if missed { CHARGE } else if stepped.is_some() && declared == HOLD { ADVANCE } else { declared };
        let drop = Drop { mode, placed: p.clone(), trails: trails.clone(), pose, bounding_in: paid_bounding_in, exited: false,
            acts: (missed || crate::start_rolls::each_for_himself(state, si, seams.rules_epoch)).then_some(kind),
            target: action.charge.as_deref().filter(|_| kind == CHARGE).and_then(|k| state.roster.index.get(k)).map(|&i| crate::sim::charge_target_unit(state, i, seams)), named: false, reach_at: None, gone: Vec::new() };
        let drop = match touched.filter(|_| missed) {
            Some(enemy) => drop.reaching(state, &enemy, seams),
            None => drop,
        };
        match check_landed_move(statics, state, si, seams, terrain, &drop, enforce) {
            Check::Refused { reason } => return ActStep::Refused { index: pi, reason },
            Check::Ok { lines } => moved = lines,
        }
        if let Some((who, inches)) = stepped {
            let us = &statics[state.roster.profile[who]];
            let (rule, name) = (crate::start_rolls::rule_of(us), &us.name);
            moved.push(LogLine { rule: "bounding", category: Category::Movement, side: state.player[si], detail: None,
                text: format!("{rule}: {name} moves {inches:.1}\" and still holds") });
        }
        // From 199 an Advance or Rush that ends within 1" of another unit is named; the move stands (warn and allow).
        if (matches!(kind, ADVANCE | RUSH) || stepped.is_some()) && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            if let Some(v) = crate::mv::legal::crowded(state, &placed_state(state, si, p, seams), si, None, seams.rules_epoch) {
                let other = &statics[state.roster.profile[v]].name;
                moved.push(LogLine { rule: "unit-spacing", category: Category::Movement, side: state.player[si], detail: None,
                    text: format!("{name} ends its move within 1\" of {other} without charging ({{cite}}); the move stands") });
            }
        }
        // From `EPOCH_115_PLACED_CHARGE` the placed CHARGE is the landing (sim.rs), so it must reach base contact; below it
        // the core makes its own charge move and the placement is not checked for contact (recorded replays unchanged).
        // A block's charge passed the search's own check above; its target may still have to close up, so no gap is read here.
        let searched = enforce && pose.is_some() && judged_as_block_charge(state, si, seams, terrain);
        if kind == CHARGE && !searched && rule_on(seams.rules_epoch, crate::acts::EPOCH_115_PLACED_CHARGE) {
            if let Some(tid) = action.charge.as_deref().and_then(|k| state.roster.index.get(k).copied()) {
                let mut trial = placed_state(state, si, p, seams);
                stand_block(&mut trial, si, pose, seams.rules_epoch);   // the hop below is judged from where the block stands
                // Only live placement brings landing geometry. Check contact after the same validated jump as combat.
                if let (false, Some(Input::TeleportSpace { from, table, .. })) = (paid_beats, t.get(at_intent - 1)) {
                    let mut tray = Tray::supplied(Vec::new());
                    tray.teleport_space(*from, table);
                    crate::sim::teleport_beat(statics, &mut trial, si, &action, seams, Some(&mut (&mut tray, &mut crate::dice::ShootResult::default())), Cover::Board(terrain));
                }
                let target = crate::sim::charge_target_unit(&trial, tid, seams);
                if crate::sim::engage_gap_in(&trial, si, target, seams) > crate::sim::MELEE_ENGAGE_IN {
                    return ActStep::Refused {
                        index: pi,
                        reason: format!("{name}: move at least one model into base contact to charge."),
                    };
                }
            }
        }
    }
    if let Some(si) = at.filter(|_| !casts_alone && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)) {
        let board = terrain.is_valid().then_some(terrain);
        let trial = placed.as_ref().map(|(p, _)| placed_state(state, si, p, seams));
        let check_st = if kind != CHARGE && !crate::sim::instinctive_has_valid(statics, state, board, si, false, seams) {
            trial.as_ref().unwrap_or(state)
        } else {
            state
        };
        let mut attacked = false;
        let keys = if kind == CHARGE { action.charge.as_deref() } else { action.shoot.as_deref() };
        for k in keys.into_iter().chain(action.split.iter().flatten().map(|s| s.target.as_str())) {
            attacked = true;
            if let Some(&ti) = check_st.roster.index.get(k) {
                if let Some(reason) = crate::sim::instinctive_target_refusal(statics, check_st, board, si, kind, ti, seams) {
                    return ActStep::Refused { index: at_intent, reason };
                }
            }
        }
        if !attacked {
            if let Some(text) = crate::sim::instinctive_declined_line(statics, state, board, si, seams)
                .or_else(|| trial.as_ref().and_then(|tr| crate::sim::instinctive_declined_line(statics, tr, board, si, seams)))
            {
                moved.push(LogLine { rule: "instinctive", category: Category::Combat, side: state.player[si], text, detail: None });
            }
        }
    }
    let faces: Vec<Vec<u8>> = t.iter().filter_map(|x| if let Input::Faces(f) = x { Some(f.clone()) } else { None }).collect();
    // The spike's non-tray seed: a plain activation never draws from it.
    let reached_wound = std::cell::RefCell::new(Vec::new());
    let reached_int = std::cell::RefCell::new(Vec::new());
    let reached_back = std::cell::RefCell::new(Vec::new());
    let reached_blast = std::cell::RefCell::new(Vec::new());
    let reached_free = std::cell::RefCell::new(Vec::new());
    let reached_casters = std::cell::RefCell::new(Vec::new());
    let cast_refused = std::cell::RefCell::new(None);
    let reached_shots = std::cell::RefCell::new(Vec::new());
    let reached_refusals = std::cell::RefCell::new(None);
    let reached_cast_over = std::cell::Cell::new(None::<CastMark>);
    let run = |statics: &[UnitStatic]| {
        let resolve = |tray: &mut Tray| {
            if detail { tray.refusals = Some(Vec::new()); }
            tray.committed_move = Some(if exited { ADVANCE }
                else if hop_only || recovering || stepped.is_some() { HOLD } else { stood });
            tray.indirect_held = crate::unit::indirect_hold(if stepped.is_some() { HOLD } else { stood }, seams.rules_epoch);
            for &(target, model) in &picks {
                tray.offer_split_takedown(target, model);
            }
            if let Some((p, trails)) = placed.clone() {
                tray.place(p, trails);
                if way != Way::Unmeasured {
                    tray.keep_way();
                }
                tray.place_free(t.iter().rev().find_map(|x| match x { Input::Placed { free, .. } => Some(*free), _ => None }).unwrap_or(false));
                if let Some(pose) = pose {
                    tray.place_pose(pose);
                }
            }
            if let Some(Input::TeleportSpace { from, table, .. }) = t.get(at_intent - 1) {
                tray.teleport_space(*from, table);
            }
            tray.pay(paid_start, paid_beats, paid_surprise, paid_pre_melee);
            tray.stop_after_casts(casts_alone);
            tray.hold_step(no_step);
            tray.hold_defender_step(no_defender_step);
            for (_, id, answer) in &wound {
                tray.offer_wound_alloc(id.clone(), answer.clone());
            }
            for (_, id, answer) in &interference {
                tray.offer_interference(id.clone(), *answer);
            }
            for (_, id, answer) in &strike_back {
                tray.offer_strike_back(id.clone(), *answer);
            }
            for (_, id, answer) in &blast {
                tray.offer_blast_split(id.clone(), answer.clone());
            }
            tray.offer_casts(casts.clone());
            tray.offer_cast_payments(cast_payments.clone());
            for (_, id, answer) in &free {
                let defender = id.strip_prefix(VERSATILE_DEFENSE).and_then(|key| state.roster.keys.iter().position(|k| k == key));
                tray.offer_free_for(id.clone(), answer.clone(), defender);
            }
            tray.offer_consolidation(consolidate.clone());
            let out = resolve_stochastic_tray_on_board(statics, state, &action, terrain, seams, &mut GodotRng::new(0), tray);
            if let Some(line) = tray.cumbersome_block.take() { tray.block_cumbersome_shots(&line); }
            *reached_refusals.borrow_mut() = tray.refusals.take();
            if let Ok((end, _)) = &out {
                crate::caster_group::emit_logs(state, end, tray);
            }
            *reached_wound.borrow_mut() = tray.feed().map(|f| f.wound_choices.clone()).unwrap_or_default();
            *reached_int.borrow_mut() = tray.feed().map(|f| f.interference_choices.clone()).unwrap_or_default();
            *reached_back.borrow_mut() = tray.feed().map(|f| f.strike_back_choices.clone()).unwrap_or_default();
            *reached_blast.borrow_mut() = tray.feed().map(|f| f.blast_choices.clone()).unwrap_or_default();
            *reached_free.borrow_mut() = tray.feed().map(|f| f.free_choices.clone()).unwrap_or_default();
            *cast_refused.borrow_mut() = tray.feed().and_then(|f| f.cast_refused.clone());
            *reached_shots.borrow_mut() = tray.shots().to_vec();
            *reached_casters.borrow_mut() = tray.stamped_line_casters();
            out
        };
        let (step, over) = step_with_check_mark(&faces, check, resolve, |r| r.as_ref().map_or(&[][..], |(_, s)| s.rolls.as_slice()));
        reached_cast_over.set(over);
        step
    };
    let first = run(statics);
    let first_over = reached_cast_over.take();
    *shots.borrow_mut() = reached_shots.take();
    *refusals.borrow_mut() = reached_refusals.take();
    let first_casters = reached_casters.take();
    // Every reached choice (interference and wound_alloc) in (draw, reach) order, before the first
    // starved roll and before any cast refusal that came after it: a bad option is refused, an unanswered ask is NeedChoice
    // with the lines and landings before that choice point. Unreached answered choices are refused on Done.
    let at_wound = |id: &str| wound.iter().find(|w| w.1 == id).map_or(0, |w| w.0);
    let at_int = |id: &str| interference.iter().find(|w| w.1 == id).map_or(0, |w| w.0);
    let wound_choices = reached_wound.take();
    let int_choices = reached_int.take();
    let back_choices = reached_back.take();
    let blast_choices = reached_blast.take();
    let free_choices = reached_free.take();
    enum Pending {
        Refuse(usize, String),
        Ask { id: String, options: Vec<String>, owner: String, lines: Vec<LogLine>, line_casters: Vec<Option<String>>, landings: Vec<Landing>, parry: Option<Box<crate::parry_choice::Question>>, payers: Vec<(String, i64)> },
    }
    let mut events: Vec<(usize, usize, Pending)> = Vec::new();
    for c in &int_choices {
        let Some((at, pool, owner)) = &c.reached else { continue };
        if let Some(n) = c.bad {
            events.push((*at, c.order, Pending::Refuse(at_int(&c.id), format!("{n} is not an option of {} (options: 0..={pool})", c.id))));
        } else if c.answer.is_none() {
            events.push((*at, c.order, Pending::Ask {
                id: c.id.clone(),
                options: (0..=*pool).map(|n| n.to_string()).collect(),
                owner: owner.clone(),
                lines: c.lines.clone(),
                line_casters: c.line_casters.clone(),
                landings: c.landings.clone(),
                parry: None,
                payers: c.payers.clone(),
            }));
        }
    }
    for c in &wound_choices {
        let Some((at, options, owner)) = &c.reached else { continue };
        if let Some(why) = &c.bad {
            events.push((*at, c.order, Pending::Refuse(at_wound(&c.id), why.clone())));
        } else if c.answer.is_none() {
            events.push((*at, c.order, Pending::Ask {
                id: c.id.clone(),
                options: options.iter().map(|&s| match crate::sim::takedown_hero_of(s) {
                    Some(h) => format!("hero:{}", state.roster.keys[h]),
                    None => format!("slot:{s}"),
                }).collect(),
                owner: owner.clone(),
                lines: c.lines.clone(),
                line_casters: c.line_casters.clone(),
                landings: c.landings.clone(),
                parry: None,
                payers: Vec::new(),
            }));
        }
    }
    for c in back_choices.iter().filter(|c| c.answer.is_none()) {
        let Some((at, owner)) = &c.reached else { continue };
        let options = if c.id.starts_with(VERSATILE_MODE) {
            ["ap", "hit"]
        } else if c.id.starts_with(PUSH) {
            ["push", "no"]
        } else if c.id.starts_with(HERO_MORALE) {
            ["hero", "unit"]
        } else if c.id.starts_with(RECKLESS_PIERCING) {
            ["roll", "skip"]
        } else {
            ["strike", "hold"]
        }.map(String::from).to_vec();
        events.push((*at, c.order, Pending::Ask { id: c.id.clone(), options, owner: owner.clone(), lines: c.lines.clone(), line_casters: c.line_casters.clone(), landings: c.landings.clone(), parry: None, payers: Vec::new() }));
    }
    // Step 29d: a free answer (`push_to:`) has no option list; a spot the core refuses is refused at its input with the reason.
    for c in &free_choices {
        let Some((at, owner)) = &c.reached else { continue };
        let index = free.iter().find(|w| w.1 == c.id).map_or(0, |w| w.0);
        if let Some(why) = &c.bad {
            events.push((*at, c.order, Pending::Refuse(index, why.clone())));
        } else if c.answer.is_none() {
            events.push((*at, c.order, Pending::Ask { id: c.id.clone(), options: c.hints.clone(), owner: owner.clone(), lines: c.lines.clone(), line_casters: c.line_casters.clone(), landings: c.landings.clone(), parry: c.parry.clone().map(Box::new), payers: Vec::new() }));
        }
    }
    for c in &blast_choices {
        let Some((at, options, owner)) = &c.reached else { continue };
        let index = blast.iter().find(|w| w.1 == c.id).map_or(0, |w| w.0);
        if c.bad {
            let got = c.answer.as_ref().map(|a| a.join(",")).unwrap_or_default();
            events.push((*at, c.order, Pending::Refuse(index, format!("{got} is not an option of {} (options: {})", c.id, options.join(" | ")))));
        } else if c.answer.is_none() {
            events.push((*at, c.order, Pending::Ask { id: c.id.clone(), options: options.clone(), owner: owner.clone(), lines: c.lines.clone(), line_casters: c.line_casters.clone(), landings: c.landings.clone(), parry: None, payers: Vec::new() }));
        }
    }
    events.sort_by_key(|(at, order, _)| (*at, *order));
    for (at, order, ev) in events {
        if matches!(&ev, Pending::Ask { id, .. } if automatic.contains(&id)) { continue; }
        if matches!(first, Step::NeedRoll { index, .. } if index < at) {
            continue;
        }
        if matches!(&*cast_refused.borrow(), Some((refused_at, _, _)) if *refused_at <= at) {
            break;
        }
        return match ev {
            Pending::Refuse(index, reason) => ActStep::Refused { index, reason },
            Pending::Ask { id, options, owner, lines, line_casters, landings, parry, payers } => {
                let (wounds, deadly) = wound_choices.iter().find(|c| c.id == id).map_or((0, Vec::new()), |c| (c.wounds, c.deadly.clone()));
                let pad = moved.len();
                let over = first_over.filter(|m| m.line <= lines.len() && (m.draw, m.choice) <= (at, order));
                let cast_over = over.map(|m| m.line + pad);
                let cast_landings = over.map(|m| m.landings);
                ActStep::NeedChoice { id, options, owner, wounds, deadly, lines: [moved, lines].concat(), line_casters: [vec![None; pad], line_casters].concat(), landings, parry, payers, cast_over, cast_landings }
            }
        };
    }
    // CC-5c/8b: a cast refused during resolution (unhandled spell kind, or CC-6a hazard 2: an earlier cast in the same
    // activation placed a record on a damage spell's target) is refused at its own input unless an earlier roll starved.
    if let Some((at, seq, reason)) = cast_refused.take() {
        if !matches!(first, Step::NeedRoll { index, .. } if index < at) {
            let index = t.iter().position(|x| matches!(x, Input::Cast(c) if c.seq == seq)).unwrap_or(0);
            return ActStep::Refused { index, reason };
        }
    }
    if matches!(first, Step::Done(..)) {
        if let Some(c) = int_choices.iter().find(|c| c.reached.is_none() && c.answer.is_some()) {
            let kind = if c.id.starts_with(SPOT_MARKERS) { "spot-marker offer" } else { "interference choice" };
            return ActStep::Refused { index: at_int(&c.id), reason: format!("no {kind} is open in this activation (got {})", c.id) };
        }
        // Reckless Piercing's answer was given at "Activate": a die never reached (the unit fell first) leaves it unused.
        if let Some((i, id, _)) = strike_back.iter().find(|w| w.2.is_some() && !w.1.starts_with(RECKLESS_PIERCING) && back_choices.iter().any(|c| c.id == w.1 && c.reached.is_none())) {
            let kind = if id.starts_with(VERSATILE_MODE) { "Versatile mode" } else { "strike-back" };
            return ActStep::Refused { index: *i, reason: format!("no {kind} choice is open in this activation (got {id})") };
        }
        if let Some(c) = free_choices.iter().find(|c| c.id.starts_with("feat:") && c.reached.is_none() && c.answer.is_some()) {
            let index = free.iter().find(|w| w.1 == c.id).map_or(0, |w| w.0);
            return ActStep::Refused { index, reason: format!("no Feat choice is open for {}", c.id) };
        }
        if let Some(c) = free_choices.iter().find(|c| c.id.starts_with("parry_pick:") && c.reached.is_none() && c.answer.is_some()) {
            let index = free.iter().find(|w| w.1 == c.id).map_or(0, |w| w.0);
            return ActStep::Refused { index, reason: format!("no Parry choice is open in this activation (got {})", c.id) };
        }
        if let Some(c) = wound_choices.iter().find(|c| c.reached.is_none() && c.answer.is_some()) {
            return ActStep::Refused { index: at_wound(&c.id), reason: format!("no wound allocation is open in this activation (got {})", c.id) };
        }
    }
    match first {
        Step::NeedRoll { index, faces, kind, count, target, owner, owner_unit, caster_slot, caster_model, strike, lines, landings } => {
            let owner_key = owner_key_of(statics, state, &owner, owner_unit, |keyed| match run(keyed) {
                Step::NeedRoll { index: i, kind: k, count: c, target: g, owner, .. } if (i, k, c, g) == (index, kind, count, target) => Some(owner),
                _ => None,
            });
            let pad = moved.len();
            let casters: Vec<Option<String>> = first_casters.iter().filter(|(at, _)| *at <= index).map(|(_, c)| c.clone()).collect();
            let cast_over = first_over.map(|m| m.line + pad);
            let cast_landings = first_over.map(|m| m.landings);
            ActStep::NeedRoll { index, faces, kind, count, target, owner, owner_key, caster_slot, caster_model, strike, lines: [moved, lines].concat(), line_casters: [vec![None; pad], casters].concat(), landings, cast_over, cast_landings }
        }
        Step::Refused { reason, .. } => ActStep::Refused { index: t.len(), reason },
        Step::Done(Ok((end, shot)), lines, landings) => {
            // LANDING-INVARIANT (off by default; CI turns it on): every wound the core landed must reach the table as a landing -
            // the table lands wounds and losses ONLY from them. `strict` panics (the core test step), any other value says
            // "LANDING-GAP" on stderr (the gdUnit shards fail on that word). The self-play cast sub-phase (`seams.cast`) is
            // left out: the table never runs it (it hands its casts in, `cast: false`), so its landings reach no table.
            if let (Some(mode), false) = (std::env::var_os("NML_LANDING_INVARIANT"), seams.cast) {
                let gaps = crate::landing::landing_gaps(state, &end, &landings);
                assert!(mode != "strict" || gaps.is_empty(), "LANDING-GAP {unit}: {gaps:?}");
                for gap in gaps {
                    eprintln!("LANDING-GAP {unit}: {gap}");
                }
            }
            let pad = moved.len();
            let casters: Vec<Option<String>> = first_casters.into_iter().map(|(_, c)| c).collect();
            let cast_over = first_over.map(|m| m.line + pad);
            let cast_landings = first_over.map(|m| m.landings);
            ActStep::Done { state: end, lines: [moved, lines].concat(), line_casters: [vec![None; pad], casters].concat(), landings, unported: shot.unported, revived: shot.revived, reanimation_skip: None, volley_fired: shot.volley_fired || shot.struck, speed_move: shot.speed_move, cast_over, cast_landings }
        }
        Step::Done(Err(u), ..) => ActStep::Refused { index: t.len(), reason: format!("{u:?}") },
    }
}

/// GF Robot Legions v3.6.1, Reanimation and Reanimation Aura. A name anywhere
/// in the chain can request Start, including a fallen aura bearer whose expiry
/// needs reporting. Only start_alone and sim::reanimation_gate authorize a roll.
pub fn reanimation_start_candidate(lines: &[String], book_empty: bool, mapped: bool) -> bool {
    (book_empty || mapped) && lines.iter().any(|line| {
        // Match the live table's strip_edges and optional qualifier exactly.
        matches!(crate::rules::movement_rule_base_name(line), "Reanimation" | "Reanimation Aura")
    })
}

/// GF/AoF 3.6.1 p. 1 (Activation: one activation per unit per round) and p. 2 Reanimation (Robot Legions /
/// Vampiric Undead army books: activating a unit whose models all carry the rule lets its owner roll as many dice as the
/// most models or wounds it could restore): a start rolls for a unit at most once per round. The table
/// stamps `reanimated_round` when a start rolled or was skipped (Shaken); a stamp that names `current_round`
/// closes the second start. A missing stamp is -1. One definition: the table asks this door with the stamp and
/// round it reads instead of comparing the two numbers itself.
pub fn reanimation_round_open(reanimated_round: i64, current_round: i64) -> bool {
    reanimated_round != current_round
}

/// `[Begin, Start, Faces..]`: the activation start alone, so a door can resolve it before it captures the action's board. Only
/// Reanimation (`sim::tray_reanimation`) runs, on a fed tray: `NeedRoll` kind "reanimation" (count = pool), or `Done` with the
/// start's end state (`restored_of` lists what it restored). Surprise Attack, the latch clears and `Paid` belong to the action.
/// A Shaken carrier says why it stays idle, in the table's order (`sim::tray_reanimation`): the joined-model and Aura-bearer
/// bars first, each with its line only when something is missing, else the Shaken line, also at full strength.
/// Its one choice is the owner's spend of the successes, `reanimation:<unit>` (`sim::tray_reanimation`), and no action carries it.
/// `reckless_piercing:<unit>` with no answer is asked here too, at "Activate", while the die is open; its answer rides the action.
fn line_casters_for(lines: &[LogLine]) -> Vec<Option<String>> { vec![None; lines.len()] }

fn start_alone(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], check: bool) -> ActStep {
    let Some(&si) = state.roster.index.get(unit) else { return ActStep::Refused { index: 1, reason: format!("{unit} is no unit of this game") } };
    let die = format!("{RECKLESS_PIERCING}{unit}");
    if let [_, _, Input::Choice { id, option }] = t {
        if *id == die {
            return if option.is_empty() && crate::sim::reckless_die_asked(statics, state, si, seams) {
                ActStep::NeedChoice { id: die, options: vec!["roll".into(), "skip".into()], owner: state.roster.keys[si].clone(), wounds: 0, deadly: Vec::new(), lines: Vec::new(), line_casters: Vec::new(), landings: Vec::new(), parry: None, payers: Vec::new(), cast_over: None, cast_landings: None }
            } else {
                ActStep::Done { state: state.clone(), lines: Vec::new(), line_casters: Vec::new(), landings: Vec::new(), unported: Vec::new(), revived: Vec::new(), reanimation_skip: None, volley_fired: false, speed_move: None, cast_over: None, cast_landings: None }
            };
        }
    }
    let id = format!("{REANIMATION_CHOICE}{unit}");
    let mut answer: Option<(usize, Option<String>)> = None; // the last answer wins; "" only asks
    for (i, x) in t.iter().enumerate() {
        let Input::Choice { id: got, option } = x else { continue };
        if *got != id {
            return ActStep::Refused { index: i, reason: format!("the activation start asks only {id} (got {got})") };
        }
        answer = Some((i, (!option.is_empty()).then(|| option.clone())));
    }
    let reached = std::cell::RefCell::new(None);
    let faces: Vec<Vec<u8>> = t.iter().filter_map(|x| if let Input::Faces(f) = x { Some(f.clone()) } else { None }).collect();
    let (name, side) = (statics[state.roster.profile[si]].name.as_str(), state.player[si]);
    let at = crate::sim::rules_member(state, si, seams.rules_epoch); // a Hero left alone starts by his own Reanimation
    let carrier = statics[state.roster.profile[at]].reanimation.is_some() && rule_on(seams.rules_epoch, crate::acts::EPOCH_7_TABLE_RULES);
    let resolve = |tray: &mut Tray| {
        let (mut next, mut shot) = (state.clone(), crate::dice::ShootResult::default());
        tray.set_zero_draws(rule_on(seams.rules_epoch, crate::acts::EPOCH_67_MARKERS_BURSTS));
        tray.name_next("reanimation");
        if let Some((_, a)) = &answer {
            tray.offer_free(id.clone(), a.clone());
        }
        let reanimation_skip = if carrier && state.shaken[at] {
            let (_, missing, bar) = crate::sim::reanimation_gate(statics, state, si, seams);
            let skip = match bar.filter(|_| rule_on(seams.rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH)) {
                Some(reason) => missing.then_some(reason),
                None => Some(ReanimationSkip::Shaken),
            };
            if let Some(reason) = skip {
                let category = if reason == ReanimationSkip::Shaken { Category::General } else { Category::Combat };
                tray.say(|| LogLine { rule: "reanimation", category, side, text: reason.text(name), detail: None });
            }
            skip
        } else {
            crate::sim::tray_reanimation(statics, &mut next, si, seams, tray, &mut shot, terrain.is_valid().then_some(terrain))
        };
        *reached.borrow_mut() = tray.feed().and_then(|f| f.free_choices.first().cloned());
        (next, shot, reanimation_skip)
    };
    match step_with_check(&faces, check, resolve, |(_, shot, _)| shot.rolls.as_slice()) {
        Step::NeedRoll { index, faces, kind, count, target, owner, caster_slot, caster_model, lines, landings, .. } =>
            ActStep::NeedRoll { index, faces, kind, count, target, owner, owner_key: state.roster.keys[si].clone(), caster_slot, caster_model, strike: None, line_casters: line_casters_for(&lines), lines, landings, cast_over: None, cast_landings: None },
        Step::Refused { reason, .. } => ActStep::Refused { index: t.len(), reason },
        // A bad answer is refused at its input; an ask the spend reached is NeedChoice with the lines before it; an answer to a choice
        // never opened (it does not matter: one candidate, or successes for all) is refused; an ask never reached is done automatic.
        Step::Done((next, shot, reanimation_skip), lines, landings) => match (answer, reached.take()) {
            (Some((i, _)), Some(FreeChoice { bad: Some(reason), .. })) => ActStep::Refused { index: i, reason },
            (Some((_, None)), Some(FreeChoice { reached: Some((_, owner)), hints, lines, landings, .. })) =>
                ActStep::NeedChoice { id, options: hints, owner, wounds: 0, deadly: Vec::new(), line_casters: line_casters_for(&lines), lines, landings, parry: None, payers: Vec::new(), cast_over: None, cast_landings: None },
            (Some((i, Some(_))), Some(FreeChoice { reached: None, .. })) =>
                ActStep::Refused { index: i, reason: format!("no Reanimation choice is open in this activation start (got {id})") },
            _ => ActStep::Done { state: next, line_casters: line_casters_for(&lines), lines, landings, unported: Vec::new(), revived: shot.revived, reanimation_skip, volley_fired: false, speed_move: None, cast_over: None, cast_landings: None },
        },
    }
}

/// One model the activation start stood back up: its unit's key, which casualty it is (`dead`: the ordinal among the unit's
/// casualties at the start, as `dead:<key>:<k>` names it), its wounds and its spot (world metres).
#[derive(Debug, Clone, PartialEq)]
pub struct Revived { pub key: String, pub dead: usize, pub wounds: i64, pub at: [f64; 3] }

/// One standing model the activation start healed: its unit's key, its slot (capture order) and its wounds now.
#[derive(Debug, Clone, PartialEq)]
pub struct Healed { pub key: String, pub slot: usize, pub wounds_left: i64 }

/// What a `Start`'s `Done` restored, per unit in roster order: `tray_reanimation` heals in place, then inserts each revived model
/// at slot 0, so the first `after - before` slots are the revived (listed in restore order) and the rest are the capture's slots.
/// `ids` is the `Done`'s `revived` (restore order), which names each revived casualty. The door lands both lists itself; a start
/// answers no delta row.
pub fn restored_of(before: &State, after: &State, ids: &[(usize, usize)]) -> (Vec<Revived>, Vec<Healed>) {
    let (mut revived, mut healed) = (Vec::new(), Vec::new());
    for (u, key) in before.roster.keys.iter().enumerate() {
        let back = after.positions[u].len().saturating_sub(before.positions[u].len());
        let mut named = ids.iter().filter(|i| i.0 == u).map(|i| i.1);
        for k in (0..back).rev() {
            let dead = named.next().unwrap_or(usize::MAX); // never unnamed: every restore records its casualty
            revived.push(Revived { key: key.clone(), dead, wounds: after.wounds[u].get(k).copied().unwrap_or(0), at: after.positions[u][k] });
        }
        let now = after.wounds[u].get(back..).unwrap_or(&[]);
        for (slot, (_, &a)) in before.wounds[u].iter().zip(now).enumerate().filter(|(_, (b, a))| a != b) {
            healed.push(Healed { key: key.clone(), slot, wounds_left: a });
        }
    }
    (revived, healed)
}

/// The roster key of the unit whose name a roll's `owner` is: the unit the supplied tray stamped for this draw (4.0-9),
/// else the one unit carrying that name, else (two units share it, as in a mirror match) the owner of the same roll when
/// `replay` runs the activation again with every unit named by its own key. A name decides no rule on this path, so the
/// replay draws the same rolls; one that asks for a different roll, or a name no unit carries, gives "" (the core cannot
/// tell). Never by the roll's kind: a unit can owe a defence or morale die for its own move (Dangerous terrain).
fn owner_key_of(statics: &[UnitStatic], state: &State, owner: &str, owner_unit: Option<usize>, replay: impl FnOnce(&[UnitStatic]) -> Option<String>) -> String {
    if let Some(u) = owner_unit.filter(|&u| u < state.units() && statics[state.roster.profile[u]].name == owner) {
        return state.roster.keys[u].clone();
    }
    let named: Vec<usize> = (0..state.units()).filter(|&u| statics[state.roster.profile[u]].name == owner).collect();
    match named[..] {
        [] => String::new(),
        [u] => state.roster.keys[u].clone(),
        _ => {
            let mut keyed = statics.to_vec();
            for (u, key) in state.roster.keys.iter().enumerate() {
                keyed[state.roster.profile[u]].name = key.clone();
            }
            replay(&keyed).filter(|k| named.iter().any(|&u| state.roster.keys[u] == *k)).unwrap_or_default()
        }
    }
}

/// What one activation did to one unit: the table's final cross-check of the
/// per-step landings (which carry the per-model news). `shaken` and `alive`
/// are the unit's values AFTER; `unknown` marks a unit that both moved and
/// lost models (not reachable on the plain path; the driver refuses it).
#[derive(Debug, Clone, PartialEq)]
pub struct UnitDelta {
    pub key: String,
    /// Indices into `before.positions[u]` (capture order) of the models that are gone.
    pub removed: Vec<usize>,
    pub shaken: bool,
    pub alive: i64,
    pub moved: bool,
    pub unknown: bool,
    /// HR-POS: the unit's surviving model positions AFTER (world metres), in capture slot order with the dead left out
    /// (removal keeps the survivors' order), carried whenever the unit moved. The core's own steps (the Hit & Run
    /// sidestep after a volley) move models the table never placed; `land_delta` puts each surviving model there. A unit
    /// can lose models in the same activation and still step (Hazardous self-wounds land in the volley, `sim.rs`
    /// `land_hazardous_self`, before `tray_hit_and_run`): its survivors ride too. Empty when nothing moved.
    pub positions: Vec<[f64; 3]>,
    /// AoF: Regiments (spec RG-16d): the pose of a living block that turned or moved, for the table's tray.
    pub pose: Option<crate::state::RegimentPose>,
    /// P4.0-4d: the table-owned per-activation ledger AFTER — the fatigue flag and the unspent spell
    /// tokens. A plain activation changes neither; carrying them makes a table/core split visible.
    pub fatigued: bool,
    pub casts: i64,
    pub lends: i64,
    /// P4.0-4e: the per-unit once-per-round stamps AFTER (inventory class (a)), keyed by the `State`
    /// field name; `land_delta` maps the two names the table spells differently.
    /// A placed cast omits unchanged movement stamps on the activating unit and its joined heroes.
    pub stamps: Vec<(&'static str, i64)>,
    /// P4.0-4f: the per-unit marker pools AFTER (inventory class (a)), keyed by the table's own
    /// property name (every name is 1:1; absent on the table reads 0).
    pub pools: Vec<(&'static str, i64)>,
    /// P4.0-4g: the latched Versatile pick AFTER (inventory class (a)): 0 = none, 1 = +1 to hit,
    /// 2 = AP(+1). `land_delta` maps it onto the table's `versatile_pick` Dictionary.
    pub versatile_pick_mode: i64,
    /// The once-per-game feat latches this activation SPENT (inventory class (a)): the names `State::feats_used`
    /// gained, in the order they were spent. `land_delta` closes the table's flag for each, so the next capture sends it back.
    pub feats_used: Vec<String>,
    /// C-11: the once-per-game name lists this activation SPENT (inventory class (a)), the `feats_used` shape: the names
    /// `State::limited_used` / `storm_used` / `precision_used` gained, in the order they were spent. `land_delta` closes the
    /// table's latch for each (the weapon through `mark_limited_used`, the other two through their flag).
    pub limited_used: Vec<String>,
    pub storm_used: Vec<String>,
    pub precision_used: Vec<String>,
    pub speed_debuff: Option<Vec<crate::mods::SpeedDebuff>>,
    /// Total Growth markers after the activation. See `growth_by_rule` for the individual balances.
    pub growth_markers: i64,
    /// C-12: the Piercing-Tag bearer's once-per-game placement latch AFTER (inventory row of the same name):
    /// the core's placement closed its own copy; `land_delta` closes the table's flag, so the next capture
    /// sends it back and neither side places the tag twice.
    pub piercing_tag_used: bool,
    /// C-12: whether the unit's Piercing-Tag pool STANDS after the activation (`State::piercing_tag_persistent`,
    /// the "Piercing Target" name). The table keeps the NAME that placed it (`piercing_tag_source`);
    /// `land_delta` maps the bool onto that name.
    pub piercing_tag_persistent: bool,
    /// D19 (a): the unit's once-per-game Surprise Attack latch AFTER (`State::surprise_attack_used`, the
    /// "first time this unit is activated" trigger). The core fires the burst from its own copy; `land_delta`
    /// closes the table's flag with the writer its own beat uses, so a replay neither bursts twice nor
    /// re-opens a burned latch.
    pub surprise_attack_used: bool,
    /// C-15: the once buffs this activation SPENT (inventory class (b)): per record its own name (the table's `spell`) and scope, in
    /// `before`'s order. The core spends in its own copy of the ledger; `land_delta` spends the matching table records. CAST-O7: then
    /// the once records this activation's own casts placed and its spends took (never in `before`), in placement order. Records the
    /// core ADDED any other way (a pre-attack placement) are not carried.
    pub buffs_spent: Vec<(String, String)>,
    /// The lent rules for the move after a volley that this unit's player may now make (`State::step_offered`), as in `buffs_spent`.
    /// `land_delta` marks the matching table records; the table asks for the role "offered" when the offer ends.
    pub buffs_offered: Vec<(String, String)>,
    /// CC-8c: the spell names of the buff / debuff effects this activation's casts landed on this unit and that it still holds at
    /// the end (the table's `_solo_place_spell_tokens` names), in placement order; a record placed and spent by the same
    /// activation is in `buffs_spent` only (no news for the table: it lands the effect itself and spends it). Report only:
    /// the door lands each name from its own spell entry (`CoreActivation._land_spell_buffs`), the core pushes nothing.
    pub buffs_gained: Vec<String>,
    /// Newly placed, unspent one-use Marks for friendly attackers, as (record name, scope, granted rule).
    /// From epoch 199 the table also needs shooting and unscoped Marks on enemies the bearer did not attack.
    pub marks_left: Vec<(String, String, String)>,
    /// Pre-attack beat buff / debuff records this activation placed (`record_buff`, `push_precision_target`) and left standing
    /// on this unit at the end of the activation. The door lands them by count difference (`CoreActivation._land_beat_buffs`).
    pub beat_buffs_left: Vec<BeatBuff>,
    /// Whether this activation executed a Teleport / Ethereal reposition on this unit (`State::beat_teleported`).
    pub teleport_used: bool,
}

/// One pre-attack beat buff / debuff record left standing on a unit at activation end (`UnitDelta::beat_buffs_left`).
#[derive(Debug, Clone, PartialEq)]
pub struct BeatBuff {
    pub name: String,
    pub hit_mod: i64,
    pub casting_mod: i64,
    pub morale_mod: i64,
    pub def_mod: i64,
    pub move_mod: i64,
    pub rush_in: i64,
    pub grants_rule: String,
    pub scope: String,
    pub beneficiary: String,
    pub duration: String,
    pub model: bool,
}

/// The once buffs of `before` that `after` no longer holds, as (record name, scope). Each record is first matched to an identical
/// one in `after`, so a buff the activation did not touch is never named. CAST-O7: then the once records this activation's casts
/// placed on unit `u` and its spends took (`State::cast_buffs`) - never in `before`, so the diff cannot see them - in placement
/// order. Records the core added any other way (a pre-attack mark) are still not carried.
fn spent_buffs(before: &[LiveMod], after: &State, u: usize) -> Vec<(String, String)> {
    let mut kept: Vec<&LiveMod> = after.buffs[u].iter().collect();
    let mut out = Vec::new();
    for b in before {
        match kept.iter().position(|a| *a == b) {
            Some(i) => {
                kept.remove(i);
            }
            None if b.once => out.push((b.name.to_string(), b.scope.to_string())),
            None => {}
        }
    }
    out.extend(cast_spent_of(after, u).map(|r| (r.name.to_string(), r.scope.to_string())));
    out
}

/// Match prior records one for one. Older games only handed melee Marks to the table.
fn marks_left(before: &[LiveMod], after: &State, u: usize) -> Vec<(String, String, String)> {
    let mut known: Vec<&LiveMod> = before.iter().collect();
    let mut out = Vec::new();
    let all_scopes = rule_on(after.command_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    for r in after.buffs[u].iter().filter(|r| r.attackers && r.once && (all_scopes || &*r.scope == "melee")) {
        // A numeric Mark reaches the table with its hit modifier in beat_buffs_left, once.
        if all_scopes && r.hit_mod != 0 && after.beat_buffs.iter().any(|(i, b, spent)| *i == u && !spent && b == r) {
            continue;
        }
        match known.iter().position(|b| *b == r) {
            Some(i) => {
                known.remove(i);
            }
            None => out.push((r.name.to_string(), r.scope.to_string(), r.grants_rule.to_string())),
        }
    }
    out
}

/// CAST-O7: the once records this activation's casts placed on unit `u` that its spends took.
fn cast_spent_of(after: &State, u: usize) -> impl Iterator<Item = &LiveMod> {
    after.cast_buffs.iter().filter(move |(cu, _, spent)| *cu == u && *spent).map(|(_, r, _)| r)
}

/// CC-8c: the effects this activation's casts landed on unit `u` and nothing spent, in placement order.
fn cast_gained_of(after: &State, u: usize) -> impl Iterator<Item = &LiveMod> {
    after.cast_buffs.iter().filter(move |(cu, _, spent)| *cu == u && !*spent).map(|(_, r, _)| r)
}

/// Pre-attack beat records this activation placed on unit `u` and left standing at the end, in placement order.
fn beat_buffs_left_of(after: &State, u: usize) -> Vec<BeatBuff> {
    after.beat_buffs.iter().filter(|(bu, _, spent)| *bu == u && !*spent).map(|(_, r, _)| BeatBuff {
        name: r.name.to_string(),
        hit_mod: r.hit_mod,
        casting_mod: r.casting_mod,
        morale_mod: r.morale_mod,
        def_mod: r.def_mod + r.defense_mod,
        move_mod: r.move_mod,
        rush_in: r.move_in(true),
        grants_rule: r.grants_rule.to_string(),
        scope: r.scope.to_string(),
        beneficiary: if r.attackers { "attackers".to_string() } else { String::new() },
        duration: if r.once { "once" } else if r.game { "game" } else { "round" }.to_string(),
        model: r.model,
    }).collect()
}

/// The names `after` holds that `before` did not, in `after`'s order.
fn gained(before: &[String], after: &[String]) -> Vec<String> {
    after.iter().filter(|n| !before.contains(n)).cloned().collect()
}

/// P4.0-4f: the marker pools the inventory marks table-owned, in `State` declaration order, AFTER.
fn pools_of(s: &State, u: usize) -> Vec<(&'static str, i64)> {
    vec![
        ("spot_markers", s.spot_markers[u]),
        ("tag_markers", s.tag_markers[u]),
        ("piercing_tag_markers", s.piercing_tag_markers[u]),
        ("piercing_spot_markers", s.piercing_spot_markers[u]),
        ("vengeance_markers", s.vengeance_markers[u]),
    ]
}

/// P4.0-4e: every round stamp the inventory marks table-owned, in `State` declaration order, AFTER.
fn stamps_of(s: &State, u: usize) -> Vec<(&'static str, i64)> {
    vec![
        ("vs_mark_round", s.vs_mark_round[u]),
        ("hit_and_run_round", s.hit_and_run_round[u]),
        ("dash_round", s.dash_round[u]),
        ("moved_round", s.moved_round[u]),
        ("act_moved_round", s.act_moved_round[u]),
        ("reckless_rolled_round", s.reckless_rolled_round[u]),
        ("reckless_ap_round", s.reckless_ap_round[u]),
        ("reckless_backfire_round", s.reckless_backfire_round[u]),
        ("versatile_pick_round", s.versatile_pick_round[u]),
        ("retreating_strike_round", s.retreating_strike_round[u]),
        ("mind_control_moved_round", s.mind_control_moved_round[u]),
        ("growth_strike_round", s.growth_strike_round[u]),
        ("spot_round", s.spot_round[u]),
        ("piercing_spot_round", s.piercing_spot_round[u]),
    ]
}

/// Name both balances for a bearer of Regenerative Strength, even when one is zero.
/// Two other Growth rules would still share the unit counter. Leave that ambiguity visible.
pub fn growth_by_rule<'a>(
    statics: &'a [UnitStatic], state: &State, key: &str, rules_epoch: u32,
) -> Vec<(&'a str, i64)> {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_145_GROWTH_BALANCES) {
        return Vec::new();
    }
    let Some(&i) = state.roster.index.get(key) else { return Vec::new() };
    let rules = &statics[state.roster.profile[i]].growth;
    if rules.len() > 2 || !rules.iter().any(|g| g.name == "Regenerative Strength") {
        return Vec::new();
    }
    rules.iter().map(|g| {
        let count = if g.name == "Regenerative Strength" {
            state.growth_regenerative_strength[i]
        } else {
            state.growth_markers[i]
        };
        (g.name.as_str(), count)
    }).collect()
}

/// Whether a block move only turned about its start centre (a Hold, AoF: Regiments v3.6.1): reuses `block_turn::turned`.
pub fn block_only_turned(state: &State, u: usize, declared: i64, placed: &[[f64; 3]], pose: Option<BlockPose>, rules_epoch: u32) -> bool {
    block_turn::turned(state, u, declared, placed, pose, rules_epoch).is_some()
}

/// Every unit whose alive, shaken, positions or moved_round changed. `removed`
/// holds the positions of `before` that no longer appear in `after`, by exact
/// f64 equality: removal shifts slots but never edits a survivor.
pub fn delta_of(before: &State, after: &State) -> Vec<UnitDelta> {
    unit_deltas(before, after, None, None)
}

/// A placed cast measures from the drop, then restores the start for the later intent (see `step_recorded`).
/// Its unchanged movement stamps still describe that start. Only report actual changes until the move resolves.
/// A charge always lands the charger's end positions and pose (and its joined Heroes'), even when a 1" step-back
/// returns it to its route-start coordinates while `moved_round` was already stamped by the pre-charge glide.
pub fn step_delta(before: &State, after: &State, unit: &str, t: &[Input]) -> Vec<UnitDelta> {
    let host = before.roster.index.get(unit).map(|&i| before.attached_to[i].unwrap_or(i));
    let pending = match t {
        [Input::Begin, Input::Placed { .. }, Input::Casts, ..] | [Input::Begin, Input::Exited, Input::Placed { .. }, Input::Casts, ..] => host,
        _ => None,
    };
    let charger = t.iter().any(|x| matches!(x, Input::Intent { charge: Some(_), .. })).then_some(host).flatten();
    unit_deltas(before, after, pending, charger)
}

/// Whether `si` moved before its cast (`made` = the inputs up to it): it left its transport, or a placement (its models, then its
/// joined Heroes') takes a model off its start.
fn left_start(state: &State, si: usize, made: &[Input]) -> bool {
    let start = || std::iter::once(&si).chain(&state.attached[si]).flat_map(|&u| &state.positions[u]);
    made.iter().any(|x| match x {
        Input::Placed { at, .. } => start().zip(at).any(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) > DROP_FLOOR_IN * INCHES_TO_METERS),
        _ => *x == Input::Exited,
    })
}

/// The speed spell a player casts after the acting unit's move (`t` = `[Begin, Exited?, Placed?, Casts, Cast, ..]`), hit or miss, and that unit.
fn late_speed_spell<'a>(statics: &[UnitStatic], before: &State, unit: &str, t: &'a [Input], epoch: u32) -> Option<(usize, &'a str, &'a str)> {
    if !rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) { return None; }
    let casts = t.iter().position(|x| *x == Input::Casts)?;
    let Some(Input::Cast(c)) = t.get(casts + 1) else { return None };
    let (&si, &ci) = (before.roster.index.get(unit)?, before.roster.index.get(c.caster.as_str())?);
    let s = statics[before.roster.profile[ci]].spells.iter().find(|s| s.name == c.spell)?;
    let speeds = (s.modifier.advance_in, s.modifier.rush_in) != (0.0, 0.0) || crate::lent::for_a_move(&statics[before.roster.profile[si]], &s.grants_rule);
    (speeds && left_start(before, si, &t[..casts])).then_some((si, c.spell.as_str(), c.caster.as_str()))
}

/// The `late_speed_spell` that landed on the acting unit. GF v3.6.1 p.2 Caster(X) and the spells' "once (next time the effect would
/// apply)": that is the next move, so the End of this one keeps it.
pub fn waiting_speed_spell(statics: &[UnitStatic], before: &State, after: &State, unit: &str, t: &[Input], epoch: u32) -> Option<String> {
    let (si, spell, _) = late_speed_spell(statics, before, unit, t, epoch)?;
    after.cast_buffs.iter().any(|b| b.0 == si && *b.1.name == *spell).then(|| spell.to_string())
}

fn unit_deltas(before: &State, after: &State, pending: Option<usize>, charger: Option<usize>) -> Vec<UnitDelta> {
    let mut out = Vec::new();
    for (u, key) in before.roster.keys.iter().enumerate() {
        let (b, a) = (&before.positions[u], &after.positions[u]);
        let (mut removed, mut j) = (Vec::new(), 0);
        for (i, p) in b.iter().enumerate() {
            if a.get(j) == Some(p) {
                j += 1;
            } else {
                removed.push(i);
            }
        }
        // `a` is not `b` minus some entries: a survivor was edited, i.e. a model moved.
        let charged = charger.is_some_and(|host| u == host || before.attached[host].contains(&u));
        let moved = j < a.len() || before.moved_round.get(u) != after.moved_round.get(u) || charged;
        let unknown = moved && a.len() < b.len();
        if j < a.len() || unknown {
            removed.clear();
        }
        let old_marks = before.speed_debuff.get(u).map(Vec::as_slice).unwrap_or_default();
        let marks = after.speed_debuff.get(u).map(Vec::as_slice).unwrap_or_default();
        let stamps_changed = stamps_of(before, u) != stamps_of(after, u) || before.fired_round[u] != after.fired_round[u];
        let pools_changed = pools_of(before, u) != pools_of(after, u);
        let beat_buffs_left = beat_buffs_left_of(after, u);
        let teleport_used = after.beat_teleported.contains(&u);
        let offered: Vec<_> = after.step_offered.iter().filter(|o| o.0 == u && o.2).map(|(_, r, _)| (r.name.to_string(), r.scope.to_string())).collect();
        if b != a || before.regiment.get(u) != after.regiment.get(u) || before.alive[u] != after.alive[u] || before.shaken[u] != after.shaken[u] || moved
            || before.fatigued[u] != after.fatigued[u] || before.casts[u] != after.casts[u] || before.lends[u] != after.lends[u]
            || old_marks != marks || stamps_changed || pools_changed || !offered.is_empty()
            || before.versatile_pick_mode[u] != after.versatile_pick_mode[u]
            || before.feats_used[u] != after.feats_used[u]
            || before.limited_used[u] != after.limited_used[u]
            || before.storm_used[u] != after.storm_used[u]
            || before.precision_used[u] != after.precision_used[u]
            || before.growth_markers[u] != after.growth_markers[u]
            || before.growth_regenerative_strength[u] != after.growth_regenerative_strength[u]
            || before.piercing_tag_used[u] != after.piercing_tag_used[u]
            || before.piercing_tag_persistent[u] != after.piercing_tag_persistent[u]
            || before.surprise_attack_used[u] != after.surprise_attack_used[u]
            || teleport_used
            || before.buffs[u] != after.buffs[u]
            || cast_spent_of(after, u).next().is_some()
            || cast_gained_of(after, u).next().is_some()
            || !beat_buffs_left.is_empty()
        {
            let mut stamps = stamps_of(after, u);
            // not where nobody ever wrote it; -1 where it was emptied
            if before.fired_round[u].max(after.fired_round[u]) >= 0 { stamps.push(("fired_round", after.fired_round[u])); }
            if pending.is_some_and(|host| u == host || before.attached[host].contains(&u)) {
                stamps.retain(|&(key, value)| match key {
                    "moved_round" => value != before.moved_round[u],
                    "act_moved_round" => value != before.act_moved_round[u],
                    _ => true,
                });
            }
            out.push(UnitDelta {
                key: key.clone(),
                removed,
                shaken: after.shaken[u],
                alive: after.alive[u],
                moved,
                unknown,
                positions: if moved { a.clone() } else { Vec::new() },
                pose: after.regiment.get(u).copied().flatten().filter(|_| (before.regiment.get(u) != after.regiment.get(u) || charged) && after.alive[u] > 0),
                fatigued: after.fatigued[u],
                casts: after.casts[u],
                lends: after.lends[u],
                stamps,
                pools: pools_of(after, u),
                versatile_pick_mode: after.versatile_pick_mode[u],
                feats_used: gained(&before.feats_used[u], &after.feats_used[u]),
                limited_used: gained(&before.limited_used[u], &after.limited_used[u]),
                storm_used: gained(&before.storm_used[u], &after.storm_used[u]),
                speed_debuff: (old_marks != marks).then(|| marks.to_vec()),
                precision_used: gained(&before.precision_used[u], &after.precision_used[u]),
                growth_markers: after.growth_total(u),
                piercing_tag_used: after.piercing_tag_used[u],
                piercing_tag_persistent: after.piercing_tag_persistent[u],
                surprise_attack_used: after.surprise_attack_used[u],
                buffs_spent: spent_buffs(&before.buffs[u], after, u),
                buffs_offered: offered.clone(),
                buffs_gained: cast_gained_of(after, u).map(|r| r.name.to_string()).collect(),
                marks_left: marks_left(&before.buffs[u], after, u),
                beat_buffs_left,
                teleport_used,
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::step::step_with;
    use Input::{Begin, Cancel, Faces};

    #[test]
    fn human_attack_outcome_only_stamps_resolved_or_free_shots() {
        for melee in [false, true] {
            let refused = human_attack_outcome(melee, true, false);
            assert!(!refused.complete_and_close && !refused.shot && !refused.free_roll && !refused.hold_charge);
            let resolved = human_attack_outcome(melee, true, true);
            assert!(resolved.complete_and_close && !resolved.free_roll && !resolved.hold_charge);
            assert_eq!(resolved.shot, !melee);
        }
        for last_matches in [false, true] {
            let free = human_attack_outcome(false, false, last_matches);
            assert!(free.free_roll && free.shot && free.complete_and_close && !free.hold_charge);
            let hold = human_attack_outcome(true, false, last_matches);
            assert!(hold.hold_charge && !hold.shot && !hold.complete_and_close && !hold.free_roll);
        }
    }

    #[test]
    fn human_attack_completion_keeps_cancellation_distinct_from_declining_a_shot() {
        for spent in [false, true] {
            let cancel = human_attack_completion(spent, true, false);
            assert!(!cancel.activate && !cancel.hold_fire && !cancel.pump);
            for (cancelled, optional) in [(false, false), (true, true)] {
                let end = human_attack_completion(spent, cancelled, optional);
                assert_eq!(end.activate, !spent);
                assert_eq!(end.hold_fire, cancelled);
                assert!(end.pump, "a strike-back can leave only the computer to act");
            }
        }
    }

    #[test]
    fn split_target_pick_locks_both_targets_after_declaration() {
        use SplitTargetPick::*;
        assert_eq!(split_target_pick(false, 7, 7), Duplicate);
        assert_eq!(split_target_pick(false, 7, 8), Accept);
        assert_eq!(split_target_pick(true, 7, 7), Locked);
        assert_eq!(split_target_pick(true, 7, 8), Locked);
    }

    #[test]
    fn targeting_checks_spent_before_turn_and_keeps_the_ai_shortcut() {
        assert_eq!(targeting_refusal(true, 2, Some(1)), "activated");
        assert_eq!(targeting_refusal(false, 2, Some(1)), "turn");
        assert_eq!(targeting_refusal(false, 2, Some(2)), "");
        assert_eq!(targeting_refusal(false, 2, None), "");
        assert!(targeting_enemy(1, 2, false, true, 1, false));
        assert!(!targeting_enemy(1, 1, false, true, 1, false));
        assert!(!targeting_enemy(1, 2, false, true, 0, false));
        assert!(!targeting_enemy(1, 2, false, true, 1, true));
        assert!(!targeting_enemy(1, 2, false, false, 1, false));
        assert!(targeting_enemy(1, 1, true, false, 0, true));
    }

    #[test]
    fn volley_guards_bound_both_stats_and_keep_a_living_hero_from_epoch_73() {
        for value in [i64::MIN, 0, 1, 2, 4, 6, 7, i64::MAX] {
            let legal = matches!(value, 2 | 4 | 6);
            assert_eq!(has_statline(value, 6), legal);
            assert_eq!(has_statline(2, value), legal);
        }
        assert!(activation_unit_gone(0, [0, 1], 72));
        assert!(!activation_unit_gone(0, [0, 1], 73));
        assert!(activation_unit_gone(0, [0, 0], 73));
        assert!(!activation_unit_gone(1, [], 72));
        assert!(!activation_unit_gone(1, [], 73));
    }

    /// A `Placed` without walked paths.
    fn placed(at: Vec<[f64; 3]>) -> Input {
        Input::Placed { pose: None, free: false, at, trails: Vec::new() }
    }

    pub(super) fn intent(kind: i64, shoot: Option<&str>) -> Input {
        Input::Intent { kind, shoot: shoot.map(String::from), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }
    }

    /// A planned cast with the given `seq` and every other field at its default.
    fn cast(seq: i64) -> Input {
        Input::Cast(CastInput { seq, caster: "a".into(), spell: "Bolt".into(), targets: vec!["b".into()], threshold: 1, ..Default::default() })
    }

    fn refused(t: &[Input], index: usize, reason: &str) {
        assert_eq!(order_check("Squad", t), Err((index, reason.to_string())), "{t:?}");
    }

    #[test]
    fn rule1_the_first_input_must_be_begin() {
        refused(&[intent(ADVANCE, None)], 0, "the activation was not started");
    }

    #[test]
    fn rule2_a_second_begin_is_refused() {
        refused(&[Begin, placed(vec![]), Begin], 2, "the activation is already started");
    }

    #[test]
    fn rule3_nothing_after_a_cancel() {
        refused(&[Begin, Cancel, placed(vec![])], 2, "the activation is over");
    }

    #[test]
    fn rule4_cancel_only_until_the_first_die() {
        refused(&[Begin, intent(ADVANCE, None), Faces(vec![3]), Cancel], 3, "cancel is not possible after the first die");
    }

    #[test]
    fn rule5_faces_need_a_declared_action() {
        refused(&[Begin, placed(vec![]), Faces(vec![4])], 2, "faces before the action was declared");
    }

    #[test]
    fn rule6_one_action_per_activation() {
        refused(&[Begin, intent(HOLD, None), intent(ADVANCE, None)], 2, "one action per activation");
    }

    #[test]
    fn rule7_no_move_after_the_unit_shot() {
        let t = [Begin, intent(ADVANCE, Some("Rifles")), Faces(vec![5]), placed(vec![[0.0; 3]])];
        refused(&t, 3, "Squad has already shot this round — it cannot move now");
        assert_eq!(order_check("Squad", &[Begin, intent(ADVANCE, None), placed(vec![])]), Ok(()));
    }

    #[test]
    fn rule8_reposition_is_not_on_the_step_path_and_a_charge_names_its_target() {
        refused(&[Begin, placed(vec![]), intent(REPOSITION, None)], 2, "not on the step path yet");
        refused(&[Begin, intent(CHARGE, None)], 1, "a charge names its target");
        let charge = Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None };
        assert_eq!(order_check("Squad", &[Begin, charge, Faces(vec![4])]), Ok(()));
    }

    /// CC-3: a cast sits after the declared action and before the first die; `seq` starts at 0 or more and rises.
    /// RED: the `Cast` arms removed from `order_check` -> every refusal below is `Ok`.
    #[test]
    fn rule9_a_cast_sits_after_the_intent_and_before_the_first_die_with_a_rising_seq() {
        let low = "is too low: seq is 0 or more and higher than the cast before";
        refused(&[Begin, cast(0)], 1, "a cast before the action was declared");
        refused(&[Begin, intent(HOLD, Some("b")), Faces(vec![3]), cast(0)], 3, "a cast after the first die");
        refused(&[Begin, intent(HOLD, Some("b")), cast(0), cast(0)], 3, &format!("cast seq 0 {low}"));
        refused(&[Begin, intent(HOLD, Some("b")), cast(1), cast(0)], 3, &format!("cast seq 0 {low}"));
        refused(&[Begin, intent(HOLD, Some("b")), cast(-1)], 2, &format!("cast seq -1 {low}"));
        refused(&[Begin, intent(HOLD, Some("b")), cast(0), Cancel, cast(1)], 4, "the activation is over");
        let ok = [Begin, placed(vec![]), intent(ADVANCE, None), cast(0), placed(vec![]), cast(1), cast(5), Faces(vec![4])];
        assert_eq!(order_check("Squad", &ok[..]), Ok(()));
    }

    #[test]
    fn moves_before_the_shooting_intent_are_fine() {
        let t = [Begin, placed(vec![[1.0, 0.0, 0.0]]), placed(vec![[2.0, 0.0, 0.0]]), intent(ADVANCE, Some("Rifles"))];
        assert_eq!(order_check("Squad", &t), Ok(()));
    }

    #[test]
    fn cancel_after_a_move_is_fine() {
        assert_eq!(order_check("Squad", &[Begin, placed(vec![[1.0, 0.0, 0.0]]), Cancel]), Ok(()));
    }

    #[test]
    fn begin_names_the_open_activation() {
        let err = begin_check(Some("A"), &[]).unwrap_err();
        assert_eq!(err.reason, "Finish A's activation first.");
        assert_eq!(err.line.rule, "begin_check");
        assert_eq!(err.line.text, err.reason);
        assert_eq!(begin_check(None, &[]), Ok(()));
    }

    /// Firefight step 7: `begin_check` refuses mixed game systems with reason + log line;
    /// same-system tables (including `gff` + `gff`) open.
    #[test]
    fn begin_refuses_mixed_systems_and_opens_same_system() {
        assert_eq!(begin_check(None, &["gff", "gff"]), Ok(()));
        assert_eq!(begin_check(None, &["gf", ""]), Ok(()));
        assert_eq!(begin_check(None, &["GF", "gf"]), Ok(()));
        let err = begin_check(None, &["gf", "gff"]).unwrap_err();
        assert!(err.reason.contains("lists of two game systems"), "reason: {}", err.reason);
        assert!(err.reason.contains("gf") && err.reason.contains("gff"), "reason: {}", err.reason);
        assert_eq!(err.line.rule, "mixed_systems");
        assert_eq!(err.line.category, Category::General);
        assert_eq!(err.line.text, err.reason);
        assert!(begin_check(None, &["aof", "gff"]).is_err());
    }

    /// Two models at the origin and 1 m east, the second one moved `dx` inches east and `dy` up.
    fn shifted(dx: f64, dy: f64) -> Vec<[f64; 3]> {
        vec![[0.0, 0.0, 0.0], [1.0 + dx * INCHES_TO_METERS, dy * INCHES_TO_METERS, 0.0]]
    }

    #[test]
    fn not_moving_is_hold() {
        let start = shifted(0.0, 0.0);
        assert_eq!(effective_kind(ADVANCE, &start, None), HOLD);
        assert_eq!(effective_kind(ADVANCE, &start, Some(&shifted(0.05, 0.0))), HOLD, "inside the 0.1\" floor");
        assert_eq!(effective_kind(ADVANCE, &start, Some(&shifted(0.0, 3.0))), HOLD, "height is not horizontal");
        assert_eq!(effective_kind(ADVANCE, &start, Some(&shifted(0.5, 0.0))), ADVANCE);
        assert_eq!(effective_kind(RUSH, &start, Some(&shifted(0.5, 0.0))), RUSH);
        assert_eq!(effective_kind(RUSH, &start, None), HOLD);
    }

    #[test]
    fn only_advance_and_rush_fall_back_to_hold() {
        let start = shifted(0.0, 0.0);
        assert_eq!(effective_kind(HOLD, &start, Some(&shifted(0.5, 0.0))), HOLD);
        assert_eq!(effective_kind(CHARGE, &start, None), CHARGE);
        assert_eq!(effective_kind(ADVANCE, &start, Some(&start[..1])), ADVANCE, "a short placement is not proven still");
    }

    // ---- step 11: a whole activation through the step API ----

    use crate::dice::Roll;
    use crate::sim::tests::volley_landings::volley_line;
    use crate::unit::ShootProfile;

    fn seams() -> Seams {
        Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() }
    }

    /// The step-1 driver loop: roll each `NeedRoll` from the seeded tray `seed`
    /// and append it; returns the last answer and the roll records it asked for.
    fn drive(statics: &[UnitStatic], st: &State, mut t: Vec<Input>, seed: i64) -> (ActStep, Vec<Roll>) {
        let (mut dice, mut rolls) = (Tray::seeded(seed), Vec::new());
        dice.set_zero_draws(true); // exactly the faces asked for: the feed already applied the epoch
        loop {
            match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { faces, kind, count, target, owner, .. } => {
                    let f = dice.roll(faces);
                    rolls.push(Roll { kind, count, target, faces: f.clone(), owner });
                    t.push(Faces(f));
                }
                other => return (other, rolls),
            }
        }
    }

    /// C-1: the step answer keeps the resolver's `unported` marks. A Strafing rifle in a normal volley
    /// (dice.rs `mark("strafing")`, the per-model split is not ported) answers `["strafing"]`, the
    /// plain rifle `[]` (RED: drop the field at the `Step::Done` arm and the Strafing side reads `[]`).
    #[test]
    fn a_done_step_answers_the_unported_marks() {
        let (st, mut statics) = volley_line();
        let marks = |statics: &[UnitStatic]| match drive(statics, &st, vec![Begin, intent(HOLD, Some("b"))], 7).0 {
            ActStep::Done { unported, .. } => unported,
            other => panic!("{other:?}"),
        };
        assert_eq!(marks(&statics), Vec::<&str>::new());
        statics[0].shoot[0].strafing = true;
        assert_eq!(marks(&statics), vec!["strafing"]);
    }

    /// The stepped activation equals one straight seeded run, state and roll records alike; the
    /// straight run's non-tray stream differs (seed vs 0), so a draw from it would show here too.
    #[test]
    fn a_stepped_activation_equals_the_seeded_run() {
        let (st, statics) = volley_line();
        let (mut killed, mut shaken, mut morale) = (0, 0, 0);
        for seed in 0..200i64 {
            let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
            let (want, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &Terrain::default(), seams(), &mut GodotRng::new(seed), &mut Tray::seeded(seed)).unwrap();
            let (got, rolls) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let ActStep::Done { state, .. } = got else { panic!("seed {seed}: {got:?}") };
            assert_eq!((&state.alive, &state.shaken), (&want.alive, &want.shaken), "seed {seed}");
            // The step asks for the morale die as "morale" (the table's kind); its record keeps the replay's "attack".
            morale += rolls.iter().filter(|r| r.kind == "morale").count();
            let fold = |r: Roll| Roll { kind: if r.kind == "morale" { "attack" } else { r.kind }, ..r };
            assert_eq!(rolls.into_iter().map(fold).collect::<Vec<_>>(), shot.rolls, "seed {seed}");
            assert_eq!(state, want, "seed {seed}");
            (killed, shaken) = (killed + (want.alive[2] < st.alive[2]) as i32, shaken + want.shaken[2] as i32);
        }
        assert!(killed > 0 && shaken > 0 && morale > 0, "fixture must kill, shake and test morale: {killed} {shaken} {morale}");
    }

    /// `volley_line` with split fire's second target: "bh" stands alone (not attached) 10" north of "a", which
    /// now carries a second weapon; the rifle's aim is "b", the pistol's is "bh".
    pub(super) fn split_line() -> (State, Vec<UnitStatic>, Vec<SplitShot>) {
        let (mut st, mut statics) = volley_line();
        st.attached = std::rc::Rc::new(vec![Vec::new(); 4]);
        st.attached_to = std::rc::Rc::new(vec![None; 4]);
        st.positions[3] = vec![[0.0, 0.0, 10.0 * INCHES_TO_METERS]];
        statics[0].shoot.push(crate::unit::ShootProfile { name: "pistol".into(), attacks: 4, count: 1, range: 24, ..Default::default() });
        (statics[3].model_count, statics[3].wounds_max, statics[3].ctx.defense) = (1, vec![1], 4);
        let aim = |weapon: &str, target: &str| SplitShot { member: "a".into(), weapon: weapon.into(), target: target.into() };
        (st, statics, vec![aim("rifle", "b"), aim("pistol", "bh")])
    }

    /// S1 shadow soak (a joined hero's weapons missing from the core's volley): "a" (at 0") advances 4" with its joined
    /// hero "ah" (at 2", a 6" pistol) and shoots "b" (at 12"). The table moves the hero with the host, so it stands 5" from
    /// "b" and fires; a placement that carries the hero's model after the host's does the same in the core. A host-only
    /// placement leaves "ah" behind at 10" and its pistol silent (the soak's mismatch). RED: drop the hero half of the
    /// placement in `resolve_with` -> the chain placement's volley has no "ah" roll either.
    #[test]
    fn a_chain_placement_moves_the_joined_hero_and_its_weapon_fires() {
        let (mut st, mut statics) = volley_line();
        let p = st.profiles.list[0].clone();
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list: vec![p; 4], index: Default::default() }); // one per roster slot
        statics[1].shoot = vec![ShootProfile { name: "pistol".into(), attacks: 1, count: 1, range: 6, ..Default::default() }];
        let seams = Seams { hero_attach: true, moved_shoot: true, ..seams() };
        let x = |v: f64| [v * INCHES_TO_METERS, 0.0, 0.0];
        let hero_rolls = |at: Vec<[f64; 3]>| {
            let mut t = vec![Begin, Input::Placed { pose: None, free: false, at, trails: Vec::new() }, intent(ADVANCE, Some("b"))];
            let mut n = 0;
            loop {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
                    ActStep::NeedRoll { faces, owner, .. } => {
                        n += (owner == "ah") as i32;
                        t.push(Faces(vec![6; faces]));
                    }
                    ActStep::Done { .. } => return n,
                    other => panic!("{other:?}"),
                }
            }
        };
        assert_eq!(hero_rolls(vec![x(4.0)]), 0, "host-only placement: the hero stays at 10\" and its pistol is out of range");
        assert_eq!(hero_rolls(vec![x(4.0), x(7.0)]), 1, "the chain placement moves the hero to 5\": its pistol fires");
    }

    /// Split fire on the step API: an intent that carries `split` equals one straight seeded run with the
    /// same `Action.split`, state, roll records and lines alike, over 200 seeds. RED: carry `split: None` into the
    /// action (both targets are then pooled on "b", "bh" is never fired at and the rolls differ).
    #[test]
    fn a_split_fire_intent_equals_the_seeded_run_with_the_same_aim() {
        let (st, statics, aim) = split_line();
        let (mut both, mut pooled_differs) = (0, 0);
        for seed in 0..200i64 {
            let split = |split: Option<Vec<SplitShot>>| Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split, traced: None, teleport: None };
            let (want, shot) = resolve_stochastic_tray_on_board(&statics, &st, &split(Some(aim.clone())), &Terrain::default(), seams(), &mut GodotRng::new(seed), &mut Tray::seeded(seed)).unwrap();
            let (got, rolls) = drive(&statics, &st, vec![Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: Some(aim.clone()), charge: None, no_step: false, no_defender_step: false, teleport: None }], seed);
            let ActStep::Done { state, lines, .. } = got else { panic!("seed {seed}: {got:?}") };
            let fold = |r: Roll| Roll { kind: if r.kind == "morale" { "attack" } else { r.kind }, ..r };
            assert_eq!(rolls.into_iter().map(fold).collect::<Vec<_>>(), shot.rolls, "seed {seed}");
            assert_eq!(state, want, "seed {seed}");
            // The step's own lines name each aimed target's volley, in the aim's group order.
            let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).filter(|t| t.starts_with("a fires at ")).collect();
            assert_eq!(said, ["a fires at b", "a fires at bh"], "seed {seed}");
            // The aim bites: both targets lose something here, and the pooled run (no aim) is another run.
            both += (want.wounds[2] != st.wounds[2] && want.alive[3] < st.alive[3]) as i32;
            let pooled = resolve_stochastic_tray_on_board(&statics, &st, &split(None), &Terrain::default(), seams(), &mut GodotRng::new(seed), &mut Tray::seeded(seed)).unwrap().0;
            pooled_differs += (pooled != want) as i32;
        }
        assert!(both > 0 && pooled_differs > 0, "fixture must hurt both targets and differ from the pooled run: {both} {pooled_differs}");
    }

    // ---- P4.0-5: NeedChoice in the step API ----

    /// `volley_line` with "a" carrying one Takedown sniper shot into "b" (two Tough(3) models).
    fn takedown_line() -> (State, Vec<UnitStatic>) {
        let (st, mut statics) = volley_line();
        statics[0].shoot = vec![ShootProfile { name: "sniper".into(), takedown: true, attacks: 1, count: 1, range: 24, ..Default::default() }];
        (st, statics)
    }

    /// The fixture's choice id: stable (the shooter's and the target's roster keys).
    const TAKEDOWN_ID: &str = "takedown_model:a:b";

    #[test]
    fn a_joined_hero_supplies_the_host_pick_and_hits_the_chosen_model() {
        let (mut st, mut statics) = takedown_line();
        statics[1].shoot = std::mem::take(&mut statics[0].shoot);
        statics[1].ctx.quality = 2;
        let ask = |st: &State| {
            let t = [Begin, intent(HOLD, Some("b")), Input::Choice { id: TAKEDOWN_ID.into(), option: String::new() }];
            step_activation(&statics, st, "a", &Terrain::default(), seams(), &t, true)
        };
        match ask(&st) {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), (TAKEDOWN_ID, "a"));
                assert_eq!(options, ["slot:0", "slot:1", "hero:bh"]);
            }
            other => panic!("missing joined pick: {other:?}"),
        }
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Choice { id: TAKEDOWN_ID.into(), option: "slot:0".into() }];
        loop {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { kind, faces, .. } => t.push(Faces(vec![if kind == "attack" { 6 } else { 1 }; faces])),
                ActStep::Done { state, .. } => {
                    assert_eq!(state.wounds[2], [2, 3]);
                    break;
                }
                other => panic!("expected the joined volley: {other:?}"),
            }
        }
        // No pick open (the bearer dead, or target down to one model with no living joined hero): the empty probe asks nothing and refuses nothing.
        let silent = |s: ActStep| !matches!(s, ActStep::NeedChoice { .. } | ActStep::Refused { .. });
        st.alive[1] = 0;
        assert!(silent(ask(&st)));
        st.alive[1] = 1;
        st.wounds[2] = vec![3, 0];
        st.alive[3] = 0;
        assert!(silent(ask(&st)));
    }

    /// From `EPOCH_192_TAKEDOWN_JOINED_HERO_PICK` a volley NAMED at a joined Hero (which hits its host from 181) asks the
    /// host's Takedown pick: the table probes with the key it named ("bh"), the core asks with the host's slots and the
    /// Hero, and the answer lands. At 181 (recorded games) the empty probe still asks nothing and the automatic pick
    /// stands. RED on main: the pick read the raw key (the Hero alone, one model) at every epoch.
    #[test]
    fn a_takedown_volley_named_at_a_joined_hero_asks_the_host_pick() {
        let (st, mut statics) = takedown_line();
        statics[1].shoot = std::mem::take(&mut statics[0].shoot);
        statics[1].ctx.quality = 2;
        const ID: &str = "takedown_model:a:bh";
        let live = Seams { hero_attach: true, rules_epoch: crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK, ..seams() };
        let run = |seams: Seams, option: &str| {
            let mut t = vec![Begin, intent(HOLD, Some("bh")), Input::Choice { id: ID.into(), option: option.into() }];
            loop {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
                    ActStep::NeedRoll { kind, faces, .. } => t.push(Faces(vec![if kind == "attack" { 6 } else { 1 }; faces])),
                    other => return other,
                }
            }
        };
        match run(live, "") {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), (ID, "a"));
                assert_eq!(options, ["slot:0:b", "slot:1:b", "hero:bh"]);
            }
            other => panic!("a human naming the joined Hero is never asked the Takedown pick: {other:?}"),
        }
        let ActStep::Done { state, .. } = run(live, "slot:0:b") else { panic!("the answered pick must resolve") };
        assert_eq!(state.wounds[2], [2, 3], "the human's pick (slot 0) takes the Takedown wound");
        for epoch in [crate::acts::EPOCH_181_JOINED_HERO_TARGET_HOST, crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK - 1] {
            let recorded = Seams { rules_epoch: epoch, ..live };
            assert!(!matches!(run(recorded, ""), ActStep::NeedChoice { .. } | ActStep::Refused { .. }), "at {epoch} nothing is asked");
        }
    }

    /// One choice point: without a `Choice` the automatic pick stands (the last living slot); with
    /// `Input::Choice` answered, the OTHER model takes the Takedown wound. RED: drop the answer ->
    /// both runs equal; accept any slot -> the default's model is named again.
    #[test]
    fn a_takedown_choice_answered_explicitly_differs_from_the_default() {
        let (st, statics) = takedown_line();
        for seed in 0..200i64 {
            let (auto, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let answer = [Begin, intent(HOLD, Some("b")), Input::Choice { id: TAKEDOWN_ID.into(), option: "slot:0".into() }];
            let (explicit, _) = drive(&statics, &st, answer.to_vec(), seed);
            let (ActStep::Done { state: a, .. }, ActStep::Done { state: e, .. }) = (&auto, &explicit) else { continue };
            if a.wounds[2] == e.wounds[2] {
                continue; // no Takedown group landed on this seed
            }
            assert_eq!(a.wounds[2], vec![3, 2], "seed {seed}: the automatic pick is the last living slot");
            assert_eq!(e.wounds[2], vec![2, 3], "seed {seed}: the answer names slot 0");
            assert_eq!(a.alive[2], e.alive[2], "seed {seed}: the group is nonlethal, only the pick differs");
            return;
        }
        panic!("no seed in 0..200 landed a Takedown group");
    }

    /// The empty option asks the open choice: stable id, every living slot as an option, the answering
    /// unit's key as `owner`.
    #[test]
    fn an_empty_option_asks_the_choice_with_its_stable_id_and_slots() {
        let (st, statics) = takedown_line();
        let t = [Begin, intent(HOLD, Some("b")), Input::Choice { id: TAKEDOWN_ID.into(), option: String::new() }];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), (TAKEDOWN_ID, "a"));
                assert_eq!(options, vec!["slot:0".to_string(), "slot:1".to_string(), "hero:bh".to_string()]);
            }
            other => panic!("expected NeedChoice, got {other:?}"),
        }
    }

    /// An empty probe where no Takedown pick is open (a shooter without Takedown) asks nothing: the step equals the run
    /// without the probe, so the table probes without counting models. A real answer there is still refused.
    /// (RED: keep the refusal for an empty probe -> `Refused { index: 2 }`.)
    #[test]
    fn an_empty_probe_where_no_pick_is_open_asks_nothing() {
        let (st, statics) = volley_line();
        let run = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        let probe = Input::Choice { id: TAKEDOWN_ID.into(), option: String::new() };
        let bare = run(&[Begin, intent(HOLD, Some("b"))]);
        assert_eq!(format!("{:?}", run(&[Begin, intent(HOLD, Some("b")), probe])), format!("{bare:?}"));
        let answer = Input::Choice { id: TAKEDOWN_ID.into(), option: "slot:0".into() };
        assert!(matches!(run(&[Begin, intent(HOLD, Some("b")), answer]), ActStep::Refused { index: 2, .. }));
    }

    /// A wrong id and a wrong option are refusals at the choice's input, never a silent acceptance
    /// (RED: drop the option check -> a bogus `slot:9` resolves as the automatic pick).
    #[test]
    fn a_wrong_choice_id_or_option_is_refused() {
        let (st, statics) = takedown_line();
        let ask = |id: &str, option: &str| {
            let t = [Begin, intent(HOLD, Some("b")), Input::Choice { id: id.into(), option: option.into() }];
            step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true)
        };
        match ask("takedown_model:a:zzz", "slot:0") {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains(TAKEDOWN_ID), "{reason}"),
            other => panic!("a wrong id must be refused, got {other:?}"),
        }
        match ask(TAKEDOWN_ID, "slot:9") {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains("slot:9"), "{reason}"),
            other => panic!("a wrong option must be refused, got {other:?}"),
        }
    }

    // ---- the wound-allocation choice ----

    use crate::state::Kit;
    const ALLOC_ID: &str = "wound_alloc:a:b:0";

    /// `volley_line` with "b" a mixed-kit unit: two Tough(3) models (6 wounds) carrying different weapons; "a" fires 4 shots.
    fn mixed_line() -> (State, Vec<UnitStatic>) {
        let (mut st, statics) = volley_line();
        let kit = |w: u16| Kit { weapons: vec![w], equipment: 0, wounds_max: 3 };
        st.kits = vec![Rc::new(Vec::new()), Rc::new(Vec::new()), Rc::new(vec![kit(1), kit(2)]), Rc::new(Vec::new())];
        (st, statics)
    }

    /// The activation to its next answer: 4 hits, every save fails (4 unsaved wounds on "b"), morale passes; `choice` is the
    /// option of the wound-allocation `Choice` sent first (`Some("")` = only asked, `None` = no choice in the transcript).
    fn alloc(st: &State, statics: &[UnitStatic], choice: Option<&str>) -> ActStep {
        let mut t = vec![Begin, intent(HOLD, Some("b"))];
        t.extend(choice.map(|o| Input::Choice { id: ALLOC_ID.into(), option: o.into() }));
        loop {
            match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { faces, kind, .. } => t.push(Faces(vec![if kind == "defense" { 1 } else { 6 }; faces])),
                other => return other,
            }
            assert!(t.len() < 12, "{t:?}");
        }
    }

    /// No `Choice` in the transcript is today's landing, mixed kits or not: the stepped activation equals the seeded run.
    #[test]
    fn without_a_wound_allocation_choice_the_landing_is_the_automatic_one() {
        let (st, statics) = mixed_line();
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        for seed in 0..200i64 {
            let (want, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &Terrain::default(), seams(), &mut GodotRng::new(seed), &mut Tray::seeded(seed)).unwrap();
            let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let ActStep::Done { state, .. } = got else { panic!("seed {seed}: {got:?}") };
            assert_eq!(state, want, "seed {seed}");
        }
    }

    /// The ask is answered once the saves are in (the wounds are unknown before): `NeedChoice` with the stable id, the target's
    /// living slots and the target as owner; asked before the dice, the dice come first.
    #[test]
    fn a_wound_allocation_ask_opens_after_the_saves() {
        let (st, statics) = mixed_line();
        match alloc(&st, &statics, Some("")) {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), (ALLOC_ID, "b"));
                assert_eq!(options, vec!["slot:0".to_string(), "slot:1".to_string()]);
            }
            other => panic!("expected NeedChoice, got {other:?}"),
        }
        let t = [Begin, intent(HOLD, Some("b")), Input::Choice { id: ALLOC_ID.into(), option: String::new() }];
        let first = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        assert!(matches!(first, ActStep::NeedRoll { index: 0, .. }), "{first:?}");
    }

    /// The answer lands on the named slots, in order, a slot repeating (one wound each); the automatic landing (no choice
    /// in the transcript, today's) leaves the OTHER model standing. RED: ignore the answer -> both runs equal.
    #[test]
    fn an_answered_wound_allocation_lands_on_the_named_slots() {
        let (st, statics) = mixed_line();
        let survivor = |step: ActStep| match step {
            ActStep::Done { state, lines, .. } => (state.positions[2].clone(), state.wounds[2].clone(), lines),
            other => panic!("expected Done, got {other:?}"),
        };
        let (auto_at, auto_wounds, _) = survivor(alloc(&st, &statics, None));
        assert_eq!((auto_at.len(), auto_wounds.iter().sum::<i64>()), (1, 2), "fixture: auto kills one model, wounds the other");
        // Three wounds kill one model, the fourth wounds the other: kill the one the automatic order spares.
        let against = if auto_at[0] == st.positions[2][0] { "slot:0,slot:0,slot:0,slot:1" } else { "slot:1,slot:1,slot:1,slot:0" };
        let (at, wounds, lines) = survivor(alloc(&st, &statics, Some(against)));
        assert_ne!(at, auto_at, "the answer, not the automatic order, decides who survives");
        assert_eq!((at.len(), wounds), (1, vec![2]));
        assert!(lines.iter().any(|l| l.rule == "wound_alloc" && l.text == "b: the owner allocates 4 wounds"), "{lines:?}");
    }

    /// D-PAR1: the Surprise Attack burst's wounds are the target owner's to place, as the volley's are. "a" bursts 4 dice at the
    /// activation start (`paid {start, surprise: false}`) and holds with no shot; 4 hits, every save fails. Offered unanswered, the
    /// core asks `wound_alloc:a:b:surprise` of "b" after the saves; answered, the wounds land on the named slots (the automatic
    /// order spares the other model). RED: land the burst by the core's casualty order alone -> no ask, the answer changes nothing.
    #[test]
    fn the_surprise_burst_asks_its_target_owner_for_the_wound_allocation() {
        const ID: &str = "wound_alloc:a:b:surprise";
        let (st, mut statics) = mixed_line();
        statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 4, range_in: 60.0, trigger: 2, ap: 1, needs_los: false });
        let burst = |choice: Option<&str>| {
            let mut t = vec![Begin, Input::Paid { start: true, dangerous: false, beats: false, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }, intent(HOLD, None)];
            t.extend(choice.map(|o| Input::Choice { id: ID.into(), option: o.into() }));
            loop {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { faces, kind, .. } => t.push(Faces(vec![if kind == "defense" { 1 } else { 6 }; faces])),
                    other => return other,
                }
                assert!(t.len() < 12, "{t:?}");
            }
        };
        match burst(Some("")) {
            ActStep::NeedChoice { id, options, owner, .. } => assert_eq!((id.as_str(), owner.as_str(), options.len()), (ID, "b", 2)),
            other => panic!("expected the burst's NeedChoice, got {other:?}"),
        }
        let survivor = |step: ActStep| match step {
            ActStep::Done { state, lines, .. } => (state.positions[2].clone(), state.wounds[2].clone(), lines),
            other => panic!("expected Done, got {other:?}"),
        };
        let (auto_at, auto_wounds, _) = survivor(burst(None));
        assert_eq!((auto_at.len(), auto_wounds.iter().sum::<i64>()), (1, 2), "fixture: the burst kills one model, wounds the other");
        let against = if auto_at[0] == st.positions[2][0] { "slot:0,slot:0,slot:0,slot:1" } else { "slot:1,slot:1,slot:1,slot:0" };
        let (at, wounds, lines) = survivor(burst(Some(against)));
        assert_ne!(at, auto_at, "the owner's answer, not the core's order, decides who survives the burst");
        assert_eq!((at.len(), wounds), (1, vec![2]));
        assert!(lines.iter().any(|l| l.rule == "wound_alloc" && l.text == "b: the owner allocates 4 wounds"), "{lines:?}");
    }

    /// D-PAR1: the pre-attack beats' pool wounds are the target owner's to place, as the Surprise burst's are. "a" holds with no
    /// shot and its beat lands on the mixed-kit "b" (every save fails); offered unanswered the core asks `id` of "b"; answered, the
    /// named slots take the wounds (the model the automatic order spares); not offered, no ask.
    /// RED: land the beat by `land_wounds_with` alone (no `land_beat_alloc`) -> no ask, the answer changes nothing.
    fn beat_alloc_case(statics: &[UnitStatic], st: &State, id: &str) {
        let run = |choice: Option<&str>| {
            let mut t = vec![Begin, Input::Paid { start: true, dangerous: false, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }, intent(HOLD, None)];
            t.extend(choice.map(|o| Input::Choice { id: id.into(), option: o.into() }));
            loop {
                match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { faces, kind, .. } => t.push(Faces(vec![if kind == "defense" { 1 } else { 6 }; faces])),
                    other => return other,
                }
                assert!(t.len() < 12, "{id}: {t:?}");
            }
        };
        match run(Some("")) {
            ActStep::NeedChoice { id: got, options, owner, .. } => assert_eq!((got.as_str(), owner.as_str(), options.len()), (id, "b", 2)),
            other => panic!("{id}: expected the beat's NeedChoice, got {other:?}"),
        }
        let end = |step: ActStep| match step {
            ActStep::Done { state, .. } => state.wounds[2].clone(),
            other => panic!("{id}: expected Done, got {other:?}"),
        };
        let auto = end(run(None));
        assert_eq!(auto.iter().sum::<i64>(), 4, "{id}: fixture: two wounds land, piled on one model: {auto:?}");
        // p.15 (`EPOCH_137_TOUGH_OWNER_PICKS`): the owner may not spread them over two Tough models, but may pile them on the other.
        let spared = auto.iter().position(|&w| w == 3).expect("the automatic order spares one model");
        let mut want = vec![3, 3];
        want[spared] = 1;
        assert_eq!(end(run(Some(&format!("slot:{spared},slot:{spared}")))), want, "{id}: the owner's answer piles them on the spared model");
    }

    /// The core names the Utility Buff family on the step path in the table's words (`sim::tray_utility_buff`): the pick line
    /// and the Precision Debuff's own line, so a taken activation needs no table beat to log the rule. RED: drop the `say` -> no
    /// "Precision Debuff:" line on the step path.
    #[test]
    fn the_utility_buff_says_its_table_lines_on_the_step_path() {
        let (st, mut statics) = mixed_line();
        statics[0].utility_buffs = vec![crate::unit::UtilityBuff { name: "Precision Debuff".into(), target: "enemy".into(), range_in: 60.0,
            max_targets: 1, hit_mod: -1, once: true, ..Default::default() }];
        let mut t = vec![Begin, Input::Paid { start: true, dangerous: false, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }, intent(HOLD, None)];
        let lines = loop {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { faces, .. } => t.push(Faces(vec![6; faces])),
                ActStep::Done { lines, .. } => break lines,
                other => panic!("{other:?}"),
            }
        };
        let said: Vec<&str> = lines.iter().filter(|l| l.rule == "utility_buff").map(|l| l.text.as_str()).collect();
        assert_eq!(said, vec!["Precision Debuff on b is ACTIVE: -1 to hit — applies ONCE", "Precision Debuff: a → b (-1 to hit, once)",
            "Precision Debuff: -1 to hit on b until end of round"], "{lines:?}");
    }

    #[test]
    fn the_breath_attack_asks_its_target_owner_for_the_wound_allocation() {
        let (mut st, mut statics) = mixed_line();
        st.positions[2] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0], [4.0 * INCHES_TO_METERS, 0.0, 2.5 * INCHES_TO_METERS]];
        // From rules epoch 119 the breath's sight is asked on the board (`sim::rule_sight`), which reads every unit's profile.
        let n = st.roster.profile.iter().copied().max().map_or(0, |m| m + 1);
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list: vec![st.profiles.list[0].clone(); n.max(st.profiles.list.len())], index: std::collections::HashMap::new() });
        statics[0].breath_attack_active = true;
        beat_alloc_case(&statics, &st, "wound_alloc:a:b:breath");
    }

    #[test]
    fn the_storm_attack_asks_its_target_owner_per_success() {
        let (st, mut statics) = mixed_line();
        statics[0].storm = vec![crate::unit::StormSpec { name: "Storm of Fire".into(), dice: 1, trigger: 2, range_in: 60.0, hits: 2,
            facet: crate::unit::StormFacet::Ap1 }];
        beat_alloc_case(&statics, &st, "wound_alloc:a:b:storm:0");
    }

    /// A slot that is no option, and an answer that is no slot list, are refused at the choice's input (RED: accept any slot ->
    /// the bogus pick lands nothing and the activation is `Done`).
    #[test]
    fn a_bad_wound_allocation_answer_is_refused() {
        let (st, statics) = mixed_line();
        for (option, said) in [("slot:5", "slot:5 is not an option of wound_alloc:a:b:0"), ("slot:0,slot:7", "slot:7 is not an option"), ("b", "is not a slot list")] {
            match alloc(&st, &statics, Some(option)) {
                ActStep::Refused { index: 2, reason } => assert!(reason.contains(said), "{option}: {reason}"),
                other => panic!("{option}: expected a refusal, got {other:?}"),
            }
        }
    }

    /// `alloc` at rules epoch `epoch`: "a"'s 4 shots hit, every save fails, the owner's `choice` answers the allocation.
    fn alloc_at(st: &State, statics: &[UnitStatic], choice: &str, epoch: u32) -> ActStep {
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Choice { id: ALLOC_ID.into(), option: choice.into() }];
        let seams = Seams { rules_epoch: epoch, ..seams() };
        loop {
            match step_activation(statics, st, "a", &Terrain::default(), seams, &t, true) {
                ActStep::NeedRoll { faces, kind, .. } => t.push(Faces(vec![if kind == "defense" { 1 } else { 6 }; faces])),
                other => return other,
            }
            assert!(t.len() < 12, "{t:?}");
        }
    }

    /// GF/AoF Advanced Rulebook 3.6.0 p.15, Tough(X): wounds keep going onto the unit's most-wounded Tough model until
    /// it dies before any reach another Tough model. From `EPOCH_137_TOUGH_OWNER_PICKS`
    /// the owner's pick binds to it: a pick on a fresh Tough model while another Tough model of the unit is wounded is refused
    /// at the choice's input with the reason; finishing the wounded model first is answered. RED: no check in
    /// `land_pool_picked` -> the illegal answers land (`Done`).
    #[test]
    fn an_owner_pick_on_a_fresh_tough_model_while_one_is_wounded_is_refused_from_epoch_137() {
        let new = crate::acts::EPOCH_137_TOUGH_OWNER_PICKS;
        let (mut st, statics) = mixed_line();
        st.wounds[2] = vec![2, 3]; // slot 0 took a wound in an earlier volley
        match alloc_at(&st, &statics, "slot:1,slot:1,slot:1,slot:0", new) {
            ActStep::Refused { index: 2, reason } => {
                assert!(reason.contains("slot:1") && reason.contains("slot:0") && reason.contains("p.15"), "{reason}")
            }
            other => panic!("a fresh Tough model before the wounded one must be refused, got {other:?}"),
        }
        match alloc_at(&st, &statics, "slot:0,slot:0,slot:1,slot:1", new) {
            ActStep::Done { state, .. } => assert_eq!((state.positions[2].clone(), state.wounds[2].clone()), (vec![st.positions[2][1]], vec![1])),
            other => panic!("finishing the wounded model first is legal, got {other:?}"),
        }
        // The owner's own first pick wounds slot 0: the second pick may not start on slot 1.
        let (st, statics) = mixed_line();
        match alloc_at(&st, &statics, "slot:0,slot:1,slot:1,slot:1", new) {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains("Tough"), "{reason}"),
            other => panic!("the second pick starts a fresh Tough model, got {other:?}"),
        }
    }

    /// Heroes last, even if already wounded (p.15): a wounded joined Tough hero is not the model the host's wounds must
    /// finish, and a pick on it while the host stands still lands nothing on it. "bh" (Tough(3), one wound left) is joined to
    /// "b" (slot 0 wounded): finishing slot 0 is legal and the hero is untouched; starting on slot 1 is refused naming
    /// the host's slot 0, not the hero's slot 2.
    #[test]
    fn heroes_take_wounds_last_even_if_wounded_from_epoch_137() {
        let new = crate::acts::EPOCH_137_TOUGH_OWNER_PICKS;
        let (mut st, statics) = mixed_line();
        st.wounds[2] = vec![2, 3];
        st.positions[3] = vec![[12.0 * INCHES_TO_METERS, 0.0, 5.0 * INCHES_TO_METERS]];
        (st.wounds[3], st.alive[3], st.kits[3]) = (vec![1], 1, Rc::new(vec![Kit { weapons: vec![3], equipment: 0, wounds_max: 3 }]));
        match alloc_at(&st, &statics, "slot:2,slot:0,slot:0,slot:1", new) {
            ActStep::Done { state, .. } => {
                assert_eq!(state.wounds[3], vec![1], "the hero takes no wound while the host stands");
                assert_eq!(state.wounds[2], vec![1], "slot 0 died, slot 1 took the rest");
            }
            other => panic!("heroes last, host finished first: legal, got {other:?}"),
        }
        match alloc_at(&st, &statics, "slot:1,slot:0,slot:0,slot:0", new) {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains("slot:0") && !reason.contains("slot:2"), "{reason}"),
            other => panic!("expected the refusal naming the host's wounded model, got {other:?}"),
        }
    }

    /// Recorded games below `EPOCH_137_TOUGH_OWNER_PICKS` replay as recorded: at 136 (and at main's `EPOCH_133_REGROUP_BEST_EFFORT`)
    /// the same illegal answer lands on the named slots, slot 1 dies and slot 0 keeps its one wound left.
    #[test]
    fn owner_picks_at_epoch_136_replay_as_recorded() {
        let (mut st, statics) = mixed_line();
        st.wounds[2] = vec![2, 3];
        for old in [crate::acts::EPOCH_137_TOUGH_OWNER_PICKS - 1, crate::acts::EPOCH_133_REGROUP_BEST_EFFORT] {
            match alloc_at(&st, &statics, "slot:1,slot:1,slot:1,slot:0", old) {
                ActStep::Done { state, .. } => {
                    assert_eq!((state.positions[2].clone(), state.wounds[2].clone()), (vec![st.positions[2][0]], vec![1]), "epoch {old}")
                }
                other => panic!("epoch {old}: the old picks land as answered, got {other:?}"),
            }
        }
    }

    /// The owner places a Deadly(2) volley's wounds too: a wound goes to the next pick and deals X there; the next one stays on the
    /// already-wounded Tough model, whatever the pick names, and spends it (before 199 it spent none). Two unsaved wounds, pick slot 0: slot 0 takes
    /// 2 of its 3, then the forced second wound finishes it - slot 1 stands; the automatic landing spares the other model
    /// (from `EPOCH_183_CHAIN_CASUALTY_COUNT` the joined "bh" makes "b" a group of three, so the coherency pick takes slot 1).
    /// With no pool wound the ask still opens. RED: land Deadly by the automatic pick -> both runs equal.
    #[test]
    fn a_deadly_volley_lands_on_the_owners_picks_and_a_forced_wound_stays() {
        let (mut st, mut statics) = mixed_line();
        // Deadly reads the dynamic `Profile` of every roster entry (the fixture has one).
        st.profiles = Rc::new(crate::state::Profiles { list: vec![st.profiles.list[0].clone(); 4], index: Default::default() });
        statics[0].shoot = vec![crate::unit::ShootProfile { name: "lance".into(), attacks: 2, count: 1, range: 24, deadly: 2, ..Default::default() }];
        let ask = alloc(&st, &statics, Some(""));
        assert!(matches!(ask, ActStep::NeedChoice { ref id, .. } if id == ALLOC_ID), "{ask:?}");
        let end = |choice: Option<&str>| match alloc(&st, &statics, choice) {
            ActStep::Done { state, lines, .. } => (state.positions[2].clone(), state.wounds[2].clone(), lines),
            other => panic!("expected Done, got {other:?}"),
        };
        let (auto_at, ..) = end(None);
        let (at, wounds, lines) = end(Some("slot:0,slot:1"));
        assert_eq!((at.clone(), wounds), (vec![st.positions[2][1]], vec![3]), "slot 0 died, slot 1 stands untouched");
        assert_eq!(auto_at, vec![st.positions[2][0]], "the automatic landing (coherency pick, 183) kills slot 1");
        assert!(lines.iter().any(|l| l.text == "b: the owner allocates 2 wounds"), "the forced wound spends its pick: {lines:?}");
        let old = alloc_at(&st, &statics, "slot:0,slot:1", crate::acts::EPOCH_199_MARK_GRANTS - 1);
        let ActStep::Done { state, lines, .. } = old else { panic!("{old:?}") };
        assert_eq!((state.positions[2].clone(), state.wounds[2].clone()), (at, vec![3]));
        assert!(lines.iter().any(|l| l.text == "b: the owner allocates 1 wound"), "below 199 it took no pick: {lines:?}");
    }

    /// A split volley has one choice per target group, the group's place in the plan in its id. Two mixed-kit
    /// targets, the rifle aimed at "b" (group 0) and the pistol at "bh" (group 1): each answer lands on its own target, and an
    /// answer under the wrong group index is no answer (RED: id every group `:0` -> the "bh" answer is never read).
    #[test]
    fn a_split_volley_has_one_choice_per_target_group() {
        let (mut st, mut statics) = mixed_line();
        let kit = |w: u16| Kit { weapons: vec![w], equipment: 0, wounds_max: 3 };
        st.attached = Rc::new(vec![Vec::new(); 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.positions[3] = vec![[12.0 * INCHES_TO_METERS, 0.0, 10.0 * INCHES_TO_METERS], [12.0 * INCHES_TO_METERS, 0.0, 12.5 * INCHES_TO_METERS]];
        (st.wounds[3], st.alive[3], st.kits[3]) = (vec![3, 3], 2, Rc::new(vec![kit(1), kit(2)]));
        Rc::make_mut(&mut st.radii)[3] = vec![INCHES_TO_METERS; 2];
        statics[3] = UnitStatic { name: "bh".into(), ..statics[2].clone() };
        statics[0].shoot.push(ShootProfile { name: "pistol".into(), attacks: 4, count: 1, range: 24, ..Default::default() });
        let aim = |weapon: &str, target: &str| crate::io::SplitShot { member: "a".into(), weapon: weapon.into(), target: target.into() };
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: Some(vec![aim("rifle", "b"), aim("pistol", "bh")]), traced: None, teleport: None };
        // Every attack hits, every save fails, morale passes: run the activation to its end under the given answers.
        let run = |answers: &[(&str, &str)]| {
            let (mut faces, choices) = (Vec::<Vec<u8>>::new(), std::cell::RefCell::new(Vec::new()));
            loop {
                let resolve = |tray: &mut Tray| {
                    for (id, o) in answers {
                        tray.offer_wound_alloc((*id).into(), Some(o.split(',').map(|s| s[5..].parse().unwrap()).collect()));
                    }
                    let out = resolve_stochastic_tray_on_board(&statics, &st, &action, &Terrain::default(), seams(), &mut GodotRng::new(0), tray);
                    *choices.borrow_mut() = tray.feed().unwrap().wound_choices.clone();
                    out
                };
                match step_with(&faces, resolve, |r| r.as_ref().map_or(&[][..], |(_, s)| s.rolls.as_slice())) {
                    Step::NeedRoll { faces: n, kind, .. } => faces.push(vec![if kind == "defense" { 1 } else { 6 }; n]),
                    Step::Done(Ok((state, _)), ..) => return (state, choices.take()),
                    other => panic!("{other:?}"),
                }
            }
        };
        // Both groups: three wounds kill slot 1, the fourth wounds slot 0 - slot 0 is the survivor, one wound down.
        let (id0, id1, against) = ("wound_alloc:a:b:0", "wound_alloc:a:bh:1", "slot:1,slot:1,slot:1,slot:0");
        let (end, seen) = run(&[(id0, against), (id1, against)]);
        for u in [2, 3] {
            assert_eq!((&end.positions[u], &end.wounds[u]), (&vec![st.positions[u][0]], &vec![2]), "unit {u}");
        }
        let reached: Vec<_> = seen.iter().filter_map(|c| c.reached.as_ref().map(|r| (c.id.as_str(), r.1.clone()))).collect();
        assert_eq!(reached, vec![(id0, vec![0, 1]), (id1, vec![0, 1])]);
        // The pistol's group is group 1: an answer under index 0 is never read, so "bh" lands automatically (slot 1 survives).
        let (end, seen) = run(&[(id0, against), ("wound_alloc:a:bh:0", against)]);
        assert_eq!(end.positions[3], vec![st.positions[3][1]]);
        assert!(seen[1].reached.is_none(), "{seen:?}");
    }

    /// An answer no landing asked for - the unit has no real choice here - is refused, not dropped (RED: ignore a stale answer ->
    /// `Done`).
    #[test]
    fn a_wound_allocation_answer_nobody_asked_for_is_refused() {
        let (mut st, statics) = mixed_line();
        let plain = Kit { weapons: vec![1], equipment: 0, wounds_max: 1 };
        st.kits[2] = Rc::new(vec![plain.clone(), plain]);
        match alloc(&st, &statics, Some("slot:0")) {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains("no wound allocation is open"), "{reason}"),
            other => panic!("expected a refusal, got {other:?}"),
        }
    }

    /// No choice where nothing is chosen: one kit and no Tough, or an answer that would wipe the unit. The ask finds nothing
    /// to open and the activation just ends.
    #[test]
    fn a_wound_allocation_ask_without_a_real_choice_just_resolves() {
        let (mut st, statics) = mixed_line();
        let plain = Kit { weapons: vec![1], equipment: 0, wounds_max: 1 };
        st.kits[2] = Rc::new(vec![plain.clone(), plain]);
        assert!(matches!(alloc(&st, &statics, Some("")), ActStep::Done { .. }), "one kit, no Tough");
        let (mut st, statics) = mixed_line();
        st.wounds[2] = vec![2, 2];
        assert!(matches!(alloc(&st, &statics, Some("")), ActStep::Done { .. }), "4 wounds kill both models: nothing to choose");
        let (st, statics) = mixed_line();
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Choice { id: ALLOC_ID.into(), option: String::new() }];
        for faces in [vec![6; 4], vec![6; 4]] {
            t.push(Faces(faces)); // every attack hits, every save holds: no wound to allocate
        }
        let end = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        assert!(matches!(end, ActStep::Done { .. }), "no unsaved wound, no choice: {end:?}");
    }

    #[test]
    fn the_rush_restriction_reads_the_supplied_action() {
        assert!(rush_blocks_shooting(RUSH));
        assert!(!rush_blocks_shooting(ADVANCE));
        assert!(!rush_blocks_shooting(effective_kind(RUSH, &[[0.; 3]], None)));
    }

    #[test]
    fn rush_shot_offer_reads_the_latest_placement_and_quick_shot() {
        let (mut st, mut statics) = volley_line();
        let shift = |inches: f64| placed(st.positions[0].iter().map(|p| [p[0] + inches * INCHES_TO_METERS, p[1], p[2]]).collect());
        let moved = [Begin, shift(8.0)];
        let ask = |kind, t: &[Input]| rush_shot_refusal(&statics, &st, 0, kind, t);
        assert_eq!(ask(RUSH, &moved).as_deref(), Some("a rushed this activation - it cannot shoot."));
        assert_eq!(ask(ADVANCE, &moved), None);
        assert_eq!(ask(RUSH, &[Begin]), None);
        assert_eq!(ask(RUSH, &[Begin, shift(8.0), shift(0.05)]), None);
        statics[0].quick_shot_active = true;
        assert_eq!(rush_shot_refusal(&statics, &st, 0, RUSH, &moved), None);
        statics[0].quick_shot_active = false;
        st.buffs[0].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
            move_mod: 0, range_in: 0, grants_rule: Rc::from("Quick Shot"), scope: Rc::from("shooting"), model: false, attackers: false, once: false, game: false, name: Rc::from("Gift") });
        assert_eq!(rush_shot_refusal(&statics, &st, 0, RUSH, &moved), None);
    }

    /// O3: a unit that moved as a Rush cannot shoot (RED: drop the Rush check).
    #[test]
    fn a_rush_cannot_shoot() {        let (st, statics) = volley_line();
        let moved: Vec<[f64; 3]> = st.positions[0].iter().map(|p| [p[0] + 3.0 * INCHES_TO_METERS, p[1], p[2]]).collect();
        let t = [Begin, placed(moved), intent(RUSH, Some("b"))];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::Refused { index, reason } => assert_eq!((index, reason.as_str()), (2, "a rushed this activation - it cannot shoot.")),
            other => panic!("expected the O3 refusal, got {other:?}"),
        }
    }

    fn indirect_line(reg: &mut crate::rules::Registries, system: &str, epoch: u32) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.positions[1] = vec![[-0.5, 0.0, 0.0]];
        st.positions[3] = vec![[0.6, 0.0, 0.0]];
        st.positions[2][2][2] = 4.0 * INCHES_TO_METERS;
        st.positions[0] = vec![[0.0; 3]];
        let header = crate::read_act_header(&r#"{"kind":"header","knobs":{},"profiles":{
            "a":{"unit_id":"a","name":"a","quality":2,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,
            "caster_value":0,"base_radius":0.016,"game_system":"SYSTEM","faction_folder":"ratmen",
            "special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
            "weapons":[{"name":"Mortar","range":24,"attacks":1,"count":1,"ap":0,"rules":["Indirect","Limited"]}]}}}"#
            .replace("SYSTEM", system)).unwrap();
        let profile = header.profiles.get("a").unwrap();
        Rc::get_mut(&mut st.profiles).unwrap().list[0] = profile.clone();
        statics[0] = UnitStatic::build_for(reg, profile, epoch);
        statics[2].ctx.rules_epoch = epoch;
        statics[0].quick_shot_active = true;
        (st, statics)
    }

    fn indirect_screen(width: f64) -> Terrain {
        Terrain::build(&crate::terrain::PlainTerrain {
            sandbox: vec![crate::terrain::Obb { c: [6.0 * INCHES_TO_METERS, 0.0], he: [0.01, width],
                yaw: 0.0, kind: crate::terrain::CONTAINER, slabs: vec![] }], ..Default::default()
        })
    }

    // GF and AoF 3.6.1 p.2, Indirect. Exercise the table query and the actual supplied dice.
    #[test]
    fn indirect_declared_hold_is_live_from_epoch_157_and_open_at_156() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let (st, statics) = indirect_line(&mut reg, "gf", 157);
        let hidden = indirect_screen(0.2);
        let ask = |rules_epoch| {
            let t = vec![Begin, placed(st.positions[0].clone()), intent(ADVANCE, Some("b"))];
            volley_shots(&statics, &st, "a", &hidden,
                Seams { sighting: true, shelf_sight: true, moved_shoot: true, rules_epoch, ..seams() }, &t, true)
        };
        assert!(matches!(ask(crate::acts::EPOCH_157_INDIRECT_DECLARED_HOLD - 1).0, ActStep::Done { volley_fired: true, .. }), "156 keeps the zero-move waiver");
        assert!(matches!(ask(crate::acts::EPOCH_157_INDIRECT_DECLARED_HOLD).0, ActStep::Done { volley_fired: false, .. }), "157 refuses stationary Advance");
        assert!(matches!(ask(crate::acts::CURRENT_RULES_EPOCH).0, ActStep::Done { volley_fired: false, .. }),
            "live epoch ({}) must require declared Hold for Indirect", crate::acts::CURRENT_RULES_EPOCH);
    }

    // GF and AoF 3.6.1 p.2, Indirect. Exercise the table query and the actual supplied dice.
    #[test]
    fn indirect_requires_declared_hold_at_epoch_157() {
        let epoch = 157;
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        for system in crate::rules::SYSTEMS {
            let (st, statics) = indirect_line(&mut reg, system, epoch);
            let order = crate::unit::solo_hold_instruction(&st.profile(0).weapons, 24, 8.0, true, ADVANCE, false);
            assert_eq!((order.action, order.shoot), (HOLD, true));
            let hidden = indirect_screen(0.2);
            let partial = indirect_screen(0.035); // two of three models behind the container
            let ask = |state: &State, board: &Terrain, kind, rules_epoch, hit| {
                let mut t = vec![Begin, placed(st.positions[0].clone()), intent(kind, Some("b"))];
                if let Some(face) = hit {
                    t.push(Input::Faces(vec![face]));
                }
                volley_shots(&statics, state, "a", board,
                    Seams { sighting: true, shelf_sight: true, moved_shoot: true, rules_epoch, ..seams() }, &t, true)
            };
            assert!(matches!(ask(&st, &hidden, order.action, epoch, None).0, ActStep::Done { volley_fired: true, .. }));
            for kind in [ADVANCE, RUSH] {
                assert!(matches!(ask(&st, &hidden, kind, epoch - 1, None).0, ActStep::Done { volley_fired: true, .. }));
                let (step, rows) = ask(&st, &hidden, kind, epoch, None);
                let ActStep::Done { state, volley_fired: false, .. } = step else {
                    panic!("{system}: zero-inch action {kind} should not roll: {rows:?}");
                };
                assert!(rows.iter().any(|r| r.hold_lost && r.attacks == 0));
                assert!(state.limited_used[0].is_empty());
                let (shot, _) = ask(&state, &hidden, HOLD, epoch, Some(1));
                let ActStep::Done { state, volley_fired: true, .. } = shot else { panic!("{system}: Hold after refusal") };
                assert!(state.limited_used[0].contains(&"Mortar".to_string()));
                assert!(matches!(ask(&state, &hidden, HOLD, epoch, None).0, ActStep::Done { volley_fired: false, .. }));
            }
            for (kind, terrain, save) in [(ADVANCE, false, 3), (RUSH, false, 3), (HOLD, false, 4), (HOLD, true, 3)] {
                let mut visible = st.clone();
                visible.in_cover[2] = terrain;
                let (step, rows) = ask(&visible, &partial, kind, epoch, Some(6));
                assert!(matches!(step, ActStep::Done { volley_fired: true, .. }), "{system}: visible {kind}: {rows:?}");
                let t = vec![Begin, placed(st.positions[0].clone()), intent(kind, Some("b")), Input::Faces(vec![6])];
                let step = step_activation(&statics, &visible, "a", &partial,
                    Seams { sighting: true, shelf_sight: true, moved_shoot: true, rules_epoch: epoch, ..seams() }, &t, true);
                let ActStep::NeedRoll { target, lines, .. } = step else { panic!("{system}: visible {kind}: {rows:?}") };
                assert_eq!(target, save, "{system}: {kind}, terrain {terrain}: {lines:?}");
                assert_eq!(lines.iter().any(|l| l.text.contains("did not Hold")), kind != HOLD);
            }
        }
    }

    /// An eight-inch human Rush that declares a shot, with `rule` printed on the runner, finished at `rules_epoch`.
    fn human_rush_step(rule: &str, rules_epoch: u32) -> ActStep {
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        let printed = if rule.is_empty() { String::new() } else { format!("\"{rule}\"") };
        let header = crate::read_act_header(&r#"{"kind":"header","knobs":{},"profiles":{
            "a":{"unit_id":"a","name":"Runner","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,
            "caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"lust_disciples",
            "special_rules":[RULE],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
            "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#.replace("RULE", &printed)).unwrap();
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        statics[0] = UnitStatic::build_for(&mut reg, header.profiles.get("a").unwrap(), rules_epoch);
        assert_eq!(statics[0].quick_shot_active, !rule.is_empty());
        st.positions[0] = vec![[0.0; 3]];
        let t = vec![Begin, placed(vec![[0.0, 0.0, -8.0 * INCHES_TO_METERS]]), intent(RUSH, Some("b"))];
        // The human step binding enables moved shooting and asks the board for sight.
        finish_with(&statics, &st, Seams { rules_epoch, moved_shoot: true, sighting: true, ..seams() }, t)
    }

    fn human_rush_shot(rule: &str, allowed: bool) {
        let epoch = crate::acts::EPOCH_149_HUMAN_QUICK_SHOT;
        let run = |rules_epoch| human_rush_step(rule, rules_epoch);
        let refused = |step: ActStep| match step {
            ActStep::Refused { index, reason } => assert_eq!((index, reason.as_str()), (2, "Runner rushed this activation - it cannot shoot.")),
            other => panic!("expected Rush refusal, got {other:?}"),
        };
        refused(run(epoch - 1));
        let step = run(epoch);
        if !allowed {
            return refused(step);
        }
        let ActStep::Done { state, lines, .. } = step else { panic!("{rule}: {step:?}") };
        assert_eq!(state.alive[2], 2, "one hit on a supplied 6 and a failed save on 1");
        assert_eq!(lines.iter().filter(|l| l.text == "Quick Shot: Runner shoots after its Rush action").count(), 1);
    }

    #[test]
    fn human_rush_shot_native() { human_rush_shot("Quick Shot", true); }

    #[test]
    fn human_rush_shot_aura() { human_rush_shot("Quick Shot Aura", true); }

    #[test]
    fn human_rush_shot_plain() { human_rush_shot("", false); }

    /// Release pin: a Quick Shot carrier's Rush shot is refused at 148, allowed at 149 and at the live epoch.
    #[test]
    fn human_quick_shot_is_live_from_epoch_149_and_refused_at_148() {
        let shoots = |rules_epoch| matches!(human_rush_step("Quick Shot", rules_epoch), ActStep::Done { .. });
        assert!(!shoots(crate::acts::EPOCH_149_HUMAN_QUICK_SHOT - 1), "recordings through 148 keep the blanket Rush refusal");
        assert!(shoots(crate::acts::EPOCH_149_HUMAN_QUICK_SHOT), "from 149 a Quick Shot carrier shoots after its Rush");
        assert!(shoots(crate::acts::CURRENT_RULES_EPOCH), "the live epoch ships human Quick Shot");
    }

    /// Not moving is Hold: a Rush with no placement resolves as the Hold run, die for die.
    #[test]
    fn a_rush_that_never_moved_is_the_hold_run() {
        let (st, statics) = volley_line();
        for seed in 0..20i64 {
            let (hold, hold_rolls) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let (rush, rush_rolls) = drive(&statics, &st, vec![Begin, intent(RUSH, Some("b"))], seed);
            let (ActStep::Done { state: h, .. }, ActStep::Done { state: r, .. }) = (&hold, &rush) else { panic!("seed {seed}: {hold:?} {rush:?}") };
            assert_eq!((h, &hold_rolls), (r, &rush_rolls), "seed {seed}");
        }
    }

    #[test]
    fn open_until_the_intent() {
        let (st, statics) = volley_line();
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        assert!(matches!(ask(&[Begin]), ActStep::Open));
        assert!(matches!(ask(&[intent(HOLD, None)]), ActStep::Refused { index: 0, .. }));
    }

    /// CC-3/CC-5c: a cast that SUCCEEDED has an effect the core does not resolve yet (a buff or debuff; a damage spell's hits are
    /// CC-5c/8b: a buff cast that succeeded now lands (CC-8b), so after its die the activation moves on to the volley
    /// (`NeedRoll` for the shot); a cancel before any die is the usual one; an order break still reads first.
    #[test]
    fn a_cast_that_succeeded_is_refused_at_its_index_until_the_core_resolves_effects() {
        let (st, statics) = caster_line(); // CC-5a: the cast must pass the static checks to get here
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        let start = [Begin, intent(HOLD, Some("b"))];
        let hit = [&start[..], &[Input::Cast(ward(0)), Faces(vec![6])]].concat();
        assert!(matches!(ask(&hit), ActStep::NeedRoll { kind: "attack", .. }), "CC-8b: buff resolves and moves on to the volley");
        let two = [&start[..], &[Input::Cast(bolt(0)), Input::Cast(ward(1)), Faces(vec![1]), Faces(vec![6])]].concat();
        assert!(matches!(ask(&two), ActStep::NeedRoll { kind: "attack", .. }), "CC-8b: second cast (buff) resolves too");
        assert!(matches!(ask(&[Begin, intent(HOLD, None), cast(0), Cancel]), ActStep::Cancelled { .. }), "no die yet: the usual cancel");
        assert!(matches!(ask(&[Begin, cast(0)]), ActStep::Refused { index: 1, reason } if reason == "a cast before the action was declared"));
        // the same transcript without the cast is untouched
        assert!(matches!(ask(&[Begin, intent(HOLD, Some("b"))]), ActStep::NeedRoll { .. }));
    }

    // ---- CC-5a: the static checks on a planned cast ----

    /// "a" holds a damage spell ("Bolt"), a kind the core does not know ("Mend All"), a buff ("Ward") and a utility spell ("Dread");
    /// everything else is `volley_line`'s.
    fn caster_line() -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = volley_line();
        let spell = |name: &str, kind: &str| crate::rules::Spell { name: name.into(), effect_kind: kind.into(), threshold: 1, target_count: 1, ..Default::default() };
        for u in [0, 1] {
            (statics[u].is_caster, statics[u].spells) = (true, vec![spell("Bolt", "damage"), spell("Mend All", "heal"), spell("Ward", "buff"), spell("Dread", "utility")]);
        }
        st.casts = vec![3, 3, 0, 1];
        (st, statics)
    }

    fn bolt(seq: i64) -> CastInput {
        CastInput { seq, caster: "a".into(), spell: "Bolt".into(), targets: vec!["b".into()], threshold: 1, ..Default::default() }
    }

    /// The buff: its effect is CC-8b's, so a hit on its die is still refused.
    fn ward(seq: i64) -> CastInput {
        CastInput { spell: "Ward".into(), ..bolt(seq) }
    }

    /// CC-5a: a cast the core cannot take is refused with its OWN sentence at its input's index, and a bad cast behind a good
    /// one is still found (the checks run before the "not resolved yet" refusal). RED: a check removed -> the case reads the
    /// "casts are not resolved by the core yet" sentence instead; compared by exact name (`bolt` is not `Bolt`).
    #[test]
    fn a_cast_the_core_cannot_take_is_refused_with_its_own_sentence_at_its_index() {
        let (st, statics) = caster_line();
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        let start = [Begin, intent(HOLD, Some("b"))];
        for (c, why) in [
            (CastInput { caster: "zz".into(), ..bolt(0) }, "cast 0: zz is no unit of this game"),
            (CastInput { spell: "bolt".into(), ..bolt(0) }, "cast 0: a has no spell named bolt"),
            (CastInput { spell: "Mend All".into(), ..bolt(0) }, "cast 0: the core does not resolve heal spells yet (Mend All)"),
            (CastInput { targets: vec!["b".into(), "zz".into()], ..bolt(0) }, "cast 0: zz is no unit of this game (a target of Bolt)"),
            (CastInput { open: true, ..bolt(0) }, "cast 0: a foe's answer to Bolt cannot be asked yet"),
            (CastInput { targets: vec![], ..bolt(0) }, "cast 0: Bolt has no targets"),
            (CastInput { conduit: "zz".into(), ..bolt(0) }, "cast 0: zz is no unit of this game (a conduit for Bolt)"),
        ] {
            let ActStep::Refused { index, reason } = ask(&[&start[..], &[Input::Cast(c.clone())]].concat()) else { panic!("{c:?}") };
            assert_eq!((index, reason.as_str()), (2, why), "{c:?}");
        }
        // a valid cast asks its die (CC-5c); a bad one BEHIND it is found first, at its own index
        assert!(matches!(ask(&[&start[..], &[Input::Cast(bolt(0))]].concat()), ActStep::NeedRoll { kind: "cast", .. }));
        let t = [&start[..], &[Input::Cast(bolt(0)), Input::Cast(CastInput { spell: "Nope".into(), ..bolt(1) })]].concat();
        assert!(matches!(ask(&t), ActStep::Refused { index: 3, reason } if reason == "cast 1: a has no spell named Nope"));
    }

    /// The board of the casts that end before any die: "b" is wiped out (a fizzle for anyone casting at it), "ah" is down (a skip for
    /// its casts); "a" holds 3 tokens, "ah" 3, "bh" 1.
    fn wiped_line() -> (State, Vec<UnitStatic>) {
        let (mut st, statics) = caster_line();
        st.casts = vec![3, 3, 0, 1];
        for u in [1, 2] {
            (st.alive[u], st.positions[u], st.wounds[u]) = (0, Vec::new(), Vec::new());
        }
        (st, statics)
    }

    /// CC-5b: casts that end before any die are TAKEN, and their tokens are spent exactly as the lists say, in plan order: "a"
    /// pays threshold 1 for a cast at the wiped-out "b" (a fizzle, one line) with "ah" paying a boost of 1 and "bh" the interference
    /// of 1; then the downed "ah" "casts" (a silent skip) and still pays its threshold. RED: the boost payers ignored in the spend
    /// -> "ah" keeps a token it paid.
    #[test]
    fn a_cast_that_ends_before_any_die_is_taken_and_spends_its_tokens_exactly() {
        let (st, statics) = wiped_line();
        let fizzle = CastInput { threshold: 1, boost: 1, boost_sources: vec![("ah".into(), 1)], interference: 1, interference_sources: vec![("bh".into(), 1)], ..bolt(0) };
        let skip = CastInput { caster: "ah".into(), threshold: 1, ..bolt(1) };
        let t = [Begin, intent(HOLD, None), Input::Cast(fizzle), Input::Cast(skip)];
        let ActStep::Done { state, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("taken") };
        assert_eq!(state.casts, vec![2, 1, 0, 0], "a paid 1, ah 1 (boost) + 1 (its own threshold), bh 1");
        let said: Vec<_> = lines.iter().map(|l| (l.rule, l.side, l.text.as_str())).collect();
        assert_eq!(said, [("cast", 0, "a's Bolt fizzles — no target remains")], "the skip says nothing");
    }

    /// The core names the caster of every line of a cast beside the lines: a boost or interference line on a payer's side
    /// still names the casting unit, and two casters in one answer each keep their own key.
    #[test]
    fn every_cast_line_names_its_caster() {
        let (mut st, mut statics) = caster_line();
        statics[1].is_caster = false;
        (statics[1].spell_accumulator, statics[3].spell_accumulator) = (true, true);
        (st.casts[1], st.casts[3]) = (1, 1);
        let key = |u: usize| st.key(u).to_string();
        let (a, ah, bh) = (key(0), key(1), key(3));
        let c = CastInput { base: 4, threshold: 1, boost: 1, boost_sources: vec![(ah.clone(), 1)],
            interference: 1, interference_sources: vec![(bh.clone(), 1)], ..bolt(0) };
        let t = [Begin, intent(HOLD, None), Input::Cast(c), Faces(vec![1])];
        let ActStep::Done { lines, line_casters, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("taken") };
        assert_eq!(line_casters, vec![Some(a.clone()); lines.len()], "{lines:?}");
        for want in ["Spell Accumulator: ", "lends 1 token(s) to ", "lends 1 token(s) against ", "casts Bolt at ", ": cast roll "] {
            assert!(lines.iter().any(|l| l.text.contains(want)), "missing {want:?} in {lines:?}");
        }

        let (mut st, statics) = caster_line();
        (st.alive[2], st.positions[2], st.wounds[2]) = (0, Vec::new(), Vec::new());
        let ah = st.key(1).to_string();
        let (one, two) = (CastInput { base: 4, threshold: 1, ..bolt(0) }, CastInput { base: 4, caster: ah.clone(), threshold: 1, ..bolt(1) });
        let t = [Begin, intent(HOLD, None), Input::Cast(one), Input::Cast(two)];
        let ActStep::Done { lines, line_casters, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("taken") };
        assert_eq!(line_casters, vec![Some(a), Some(ah)], "{lines:?}");
    }

    /// GF v3.6.1 Spell Accumulator: `lent` pays its part of the price before the die, the caster the rest, and one line names
    /// both. One that may not lend is refused at the cast's index, nothing spent; below 199 every one is.
    #[test]
    fn an_accumulator_pays_its_part_of_the_price_and_the_line_names_both_payers() {
        let (mut st, mut statics) = caster_line();
        for u in [0, 1] { statics[u].spells[0].threshold = 3; }
        for u in [1, 3] { statics[u].name = format!("Lender {u}"); }
        (statics[1].is_caster, statics[1].spell_accumulator) = (false, true);
        st.attached = Rc::new(vec![vec![]; st.units()]);
        st.attached_to = Rc::new(vec![None; st.units()]);
        st.casts = vec![1, 3, 0, 1];
        let ask = |st: &State, own: i64, lent: &[(&str, i64)], epoch: u32, die: &[u8]| {
            let c = CastInput { base: 4, threshold: own + lent.iter().map(|p| p.1).sum::<i64>(), lent: lent.iter().map(|p| (p.0.to_string(), p.1)).collect(), ..bolt(0) };
            let t = [vec![Begin, intent(HOLD, None), Input::Cast(c)], die.iter().map(|&d| Faces(vec![d])).collect()].concat();
            step_activation(&statics, st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, &t, true)
        };
        let key = |u: usize| st.key(u).to_string();
        let ActStep::Done { state, lines, .. } = ask(&st, 1, &[(&key(1), 2)], 199, &[1]) else { panic!("{:?}", ask(&st, 1, &[(&key(1), 2)], 199, &[1])) };
        assert_eq!(state.casts, vec![0, 1, 0, 1], "a failed cast stays paid: 1 own, 2 lent");
        let said = format!("Spell Accumulator: {} pays Bolt with 1 own token(s) and 2 from {}", statics[0].name, statics[1].name);
        assert_eq!(lines.iter().filter(|l| l.text == said).count(), 1, "{lines:?}");
        let mut shaken = st.clone();
        shaken.shaken[1] = true;
        for (what, st, lent, said, epoch) in [("Shaken", &shaken, key(1), "Lender 1", 199), ("no accumulator", &st, key(3), "Lender 3", 199),
                ("unknown", &st, "zz".into(), "zz", 199), ("below 199", &st, key(1), "Lender 1", 198)] {
            let ActStep::Refused { index: 2, reason } = ask(st, 1, &[(&lent, 2)], epoch, &[]) else { panic!("{what}") };
            assert_eq!(reason, format!("cast 0: {said} may not lend {} spell tokens for Bolt", statics[0].name), "{what}");
        }
        let ActStep::Refused { reason, .. } = ask(&st, -1, &[(&key(1), 4)], 199, &[]) else { panic!("more lent than the price") };
        assert_eq!(reason, "cast 0: a holds 1 token(s) but Bolt asks -1 of it");
    }

    /// GF v3.6.1: a lender that is Caster(X) and Spell Accumulator(X) at once has two pools. `<key>+` pays from its accumulator
    /// tokens, for the price, for a boost and against an open foe's Spell; its own tokens pay no price. RED: one pool.
    #[test]
    fn a_lender_with_two_pools_pays_each_part_from_the_named_one() {
        let (mut st, mut statics) = caster_line();
        for u in [0, 1] { statics[u].spells[0].threshold = 3; }
        (statics[1].spell_accumulator, statics[1].lends_per_round) = (true, 1);
        statics[1].name = "Lender".into();
        st.attached = Rc::new(vec![vec![]; st.units()]);
        st.attached_to = Rc::new(vec![None; st.units()]);
        (st.casts, st.lends) = (vec![1, 3, 0, 1], vec![0, 3, 0, 0]);
        let (own, pool) = (st.key(1).to_string(), format!("{}+", st.key(1)));
        let ask = |lent: &str, boost: &str| {
            let c = CastInput { base: 4, threshold: 3, lent: vec![(lent.into(), 2)], boost: 1, boost_sources: vec![(boost.into(), 1)], ..bolt(0) };
            let t = [Begin, intent(HOLD, None), Input::Cast(c), Faces(vec![1])];
            step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch: 199, ..seams() }, &t, true)
        };
        for (boost, casts, lends) in [(&own, 2, 1), (&pool, 3, 0)] {
            let ActStep::Done { state, lines, .. } = ask(&pool, boost) else { panic!("{:?}", ask(&pool, boost)) };
            assert_eq!((state.casts[0], state.casts[1], state.lends[1]), (0, casts, lends), "boost from {boost}");
            let delta = delta_of(&st, &state).into_iter().find(|d| d.key == own).expect("the lender is in the delta");
            assert_eq!((delta.casts, delta.lends), (casts, lends));
            let said = format!("Spell Accumulator: {} pays Bolt with 1 own token(s) and 2 from {}", statics[0].name, statics[1].name);
            assert_eq!(lines.iter().filter(|l| l.text == said).count(), 1, "{lines:?}");
        }
        let ActStep::Refused { index: 2, reason } = ask(&own, &own) else { panic!("a caster's own tokens pay no other unit's price") };
        assert_eq!(reason, format!("cast 0: Lender may not lend {} spell tokens for Bolt", statics[0].name));
        st.lends[1] = 1;
        let c = CastInput { base: 4, threshold: 3, lent: vec![(pool.clone(), 2)], ..bolt(0) };
        let t = [Begin, intent(HOLD, None), Input::Cast(c)];
        let ActStep::Refused { reason, .. } = step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch: 199, ..seams() }, &t, true) else { panic!("its own 3 tokens do not fill the pool") };
        assert_eq!(reason, format!("cast 0: {} holds 1 token(s) but Bolt asks 2 of it", statics[1].name));
    }

    /// The same foe answers an open cast from both of its pools, each up to what the pool row names. RED: the `<key>+` row unread.
    #[test]
    fn an_open_interference_takes_from_both_pools_of_one_foe() {
        let (mut st, mut statics) = die_line();
        (statics[2].is_caster, statics[2].spell_accumulator) = (true, true);
        (st.casts, st.lends) = (vec![4, 0, 1, 0], vec![0, 0, 3, 0]);
        let c = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("b".into(), 1), ("b+".into(), 2)])], ..bolt(0) };
        let t = [Begin, intent(HOLD, None), Input::Cast(c), Input::Choice { id: "interference:0:a:1".into(), option: "3".into() }, Faces(vec![1])];
        let step = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        let ActStep::Done { state, .. } = step else { panic!("{step:?}") };
        assert_eq!((state.casts[2], state.lends[2]), (0, 1), "one own token, two of the pool");
    }

    /// GF v3.6.1 Spell Accumulator: one that pays a boost, a planned or an answered interference is named in a line of its own,
    /// on its owner's side. No line for a caster's own tokens or below 199; the accumulator pool of a caster is named.
    #[test]
    fn an_accumulator_that_boosts_or_interferes_is_named() {
        let (mut st, mut statics) = caster_line();
        for (u, name) in [(0, "Seer"), (1, "Throne"), (3, "Idol")] { statics[u].name = name.into(); }
        for u in [1, 3] { (statics[u].is_caster, statics[u].spell_accumulator) = (false, true); }
        st.attached = Rc::new(vec![vec![]; st.units()]);
        st.attached_to = Rc::new(vec![None; st.units()]);
        st.casts = vec![3, 3, 0, 3];
        let key = |u: usize| st.key(u).to_string();
        let ask = |statics: &[UnitStatic], st: &State, c: CastInput, epoch: u32| {
            let answer = if c.open { vec![Input::Choice { id: "interference:0:a:1".into(), option: "2".into() }] } else { vec![] };
            let t = [vec![Begin, intent(HOLD, None), Input::Cast(c)], answer, vec![Faces(vec![1])]].concat();
            let step = step_activation(statics, st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, &t, true);
            let ActStep::Done { lines, .. } = step else { panic!("{step:?}") };
            lines.iter().filter(|l| l.text.starts_with("Spell Accumulator: ")).map(|l| (l.side, l.text.clone())).collect::<Vec<_>>()
        };
        let one = CastInput { base: 4, threshold: 1, ..bolt(0) };
        let boost = |from: Vec<(String, i64)>| CastInput { boost: from.iter().map(|p| p.1).sum(), boost_sources: from, ..one.clone() };
        let planned = CastInput { interference: 1, interference_sources: vec![(key(3), 1)], ..one.clone() };
        let open = CastInput { open: true, pools: vec![(1, vec![(key(3), 3)])], ..one.clone() };
        let line = |side: i64, text: &str| vec![(side, format!("Spell Accumulator: {text}"))];
        for (what, c, want) in [
            ("a boost", boost(vec![(key(0), 1), (key(1), 2)]), line(0, "Throne lends 2 token(s) to Seer")),
            ("own tokens", boost(vec![(key(0), 1)]), vec![]),
            ("a planned interference", planned, line(1, "Idol lends 1 token(s) against Seer's Bolt")),
            ("an answered interference", open, line(1, "Idol lends 2 token(s) against Seer's Bolt")),
        ] {
            assert_eq!(ask(&statics, &st, c.clone(), 199), want, "{what}");
            assert_eq!(ask(&statics, &st, c, 198), vec![], "{what} below 199");
        }
        let (mut both, mut two) = (statics.clone(), st.clone());
        for u in [1, 3] { both[u].is_caster = true; }
        two.lends = vec![0, 2, 0, 2];
        let pool = |u: usize| format!("{}+", key(u));
        let planned = CastInput { interference: 1, interference_sources: vec![(pool(3), 1)], ..one.clone() };
        let open = |k: String| CastInput { open: true, pools: vec![(1, vec![(k, 2)])], ..one.clone() };
        for (what, c, want) in [
            ("a boost", boost(vec![(key(1), 1), (pool(1), 2)]), line(0, "Throne lends 2 token(s) to Seer")),
            ("a planned interference", planned, line(1, "Idol lends 1 token(s) against Seer's Bolt")),
            ("an answered interference", open(pool(3)), line(1, "Idol lends 2 token(s) against Seer's Bolt")),
            ("a foe's own tokens", open(key(3)), vec![]),
        ] {
            assert_eq!(ask(&both, &two, c, 199), want, "{what} of a caster with both rules");
        }
    }

    /// CC-5b: a cast the core cannot pay is refused at its input's index before any die, with the payer named: the caster short of its
    /// threshold, a payer short of its share, the SECOND cast short because the first took the tokens, an unknown payer, a payer
    /// list that does not add up to the boost / interference named, a negative spend.
    #[test]
    fn a_cast_the_core_cannot_pay_for_is_refused_at_its_index() {
        let (mut st, statics) = wiped_line();
        st.casts = vec![3, 1, 0, 1]; // "ah" holds ONE token
        let ask = |casts: Vec<CastInput>| {
            let t = [vec![Begin, intent(HOLD, None)], casts.into_iter().map(Input::Cast).collect()].concat();
            step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true)
        };
        let pay = |key: &str, n: i64| vec![(key.to_string(), n)];
        for (c, why) in [
            (CastInput { caster: "ah".into(), threshold: 2, ..bolt(0) }, "cast 0: ah holds 1 token(s) but Bolt asks 2 of it"),
            (CastInput { boost: 1, boost_sources: pay("b", 1), ..bolt(0) }, "cast 0: b holds 0 token(s) but Bolt asks 1 of it"),
            (CastInput { interference: 1, interference_sources: pay("zz", 1), ..bolt(0) }, "cast 0: zz is no unit of this game (a payer for Bolt)"),
            (CastInput { boost: 2, boost_sources: pay("ah", 1), ..bolt(0) }, "cast 0: Bolt has boost 2 but its payers give 1"),
            (CastInput { interference: 1, ..bolt(0) }, "cast 0: Bolt has interference 1 but its payers give 0"),
            (CastInput { threshold: -1, ..bolt(0) }, "cast 0: a holds 3 token(s) but Bolt asks -1 of it"),
        ] {
            let got = ask(vec![c.clone()]);
            let ActStep::Refused { index, reason } = got else { panic!("{c:?}: {got:?}") };
            assert_eq!((index, reason.as_str()), (2, why), "{c:?}");
        }
        // "ah" holds ONE token: the first cast takes it, the second (distinct spell from EPOCH_179) finds it gone (refused at ITS index, 3)
        let (first, second) = (CastInput { caster: "ah".into(), threshold: 1, ..bolt(0) }, CastInput { caster: "ah".into(), threshold: 1, ..ward(1) });
        assert!(matches!(ask(vec![first, second]), ActStep::Refused { index: 3, reason } if reason == "cast 1: ah holds 0 token(s) but Ward asks 1 of it"));
    }

    #[test]
    fn refusing_a_free_cast_depends_on_the_recorded_epoch() {
        let (st, statics) = wiped_line();
        let t = [Begin, intent(HOLD, None), Input::Cast(CastInput { threshold: 0, ..bolt(0) })];
        let ask = |rules_epoch| {
            step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch, ..seams() }, &t, true)
        };
        let pending = crate::acts::EPOCH_160_CAST_UNDERPAID;
        assert!(matches!(ask(pending - 1), ActStep::Done { .. }));
        assert!(matches!(ask(pending), ActStep::Refused { index: 2, reason } if reason == "cast 0: Bolt costs 1 token(s) but the plan asks 0"));
    }

    /// The board of the cast die: "a" is the caster "Mystic" (4 tokens), "b" the target "Foe", "ah" a friendly unit "Hero" joined to "a".
    fn die_line() -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = caster_line();
        (statics[0].name, statics[2].name, statics[1].name) = ("Mystic".into(), "Foe".into(), "Hero".into());
        st.casts = vec![4, 2, 0, 0];
        (st, statics)
    }

    /// Asks `t` through the core and answers each `NeedRoll` with the next of `faces`; the last answer and how many rolls were asked.
    fn answer_dice(statics: &[UnitStatic], st: &State, mut t: Vec<Input>, faces: &[u8]) -> (ActStep, usize) {
        let mut next = faces.iter();
        let mut asked = 0;
        loop {
            match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { .. } if next.len() > 0 => {
                    asked += 1;
                    t.push(Faces(vec![*next.next().unwrap()]));
                }
                other => return (other, asked),
            }
        }
    }

    /// One declaration before the die. A joined hero owns the roll and names its host.
    #[test]
    fn a_cast_asks_its_die_and_says_the_tables_lines_up_to_it() {
        let (mut st, statics) = die_line();
        let spell = |c: CastInput| [Begin, intent(HOLD, None), Input::Cast(CastInput { base: 4, threshold: c.threshold.max(1), ..c })];
        // The declaration includes cost and target before the first roll.
        let ActStep::NeedRoll { index, faces, kind, count, target, owner, owner_key, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &spell(bolt(0)), true) else { panic!("asks the die") };
        let said = lines.iter().map(|l| (l.rule, l.side, l.text.as_str())).collect::<Vec<_>>();
        assert_eq!((index, faces, kind, count, target, owner.as_str(), owner_key.as_str()), (0, 1, "cast", 1, 4, "Mystic", "a"));
        assert_eq!(said, [("cast", 0, "Mystic casts Bolt at Foe \u{2014} needs 4+ (1 token)")]);
        // a failed die is taken: the result line, the tokens paid, nothing else changes
        let (done, asked) = answer_dice(&statics, &st, spell(bolt(0)).to_vec(), &[1]);
        let ActStep::Done { state, lines, .. } = done else { panic!("a failed cast is taken: {done:?}") };
        assert_eq!(lines.iter().filter(|l| l.text.contains(": cast roll ")).count(), 1);
        assert_eq!(lines.last().map(|l| l.text.as_str()), Some("Bolt: cast roll 1 vs 4+ \u{2014} FAILED"));
        assert_eq!((state.casts.clone(), asked), (vec![3, 2, 0, 0], 1));
        // CC-8b: an effect-less buff resolves to Done; a damage spell without hits is taken too
        assert!(matches!(answer_dice(&statics, &st, spell(ward(0)).to_vec(), &[6]).0, ActStep::Done { .. }));
        assert!(matches!(answer_dice(&statics, &st, spell(bolt(0)).to_vec(), &[6]).0, ActStep::Done { .. }), "hits 0: nothing to save");
        // A joined hero casts with its host named once; boost and interference move the target 4 -> 3
        let hero = CastInput { caster: "ah".into(), boost: 2, boost_sources: vec![("ah".into(), 2)], interference: 1, interference_sources: vec![("bh".into(), 1)], threshold: 2, ..bolt(0) };
        st.casts = vec![4, 4, 0, 1];
        let ActStep::NeedRoll { target, owner, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &spell(hero), true) else { panic!("asks the die") };
        assert_eq!((target, owner.as_str()), (3, "Hero"));
        assert_eq!(lines.iter().map(|l| l.text.as_str()).collect::<Vec<_>>(), ["Hero (with Mystic) casts Bolt at Foe \u{2014} needs 3+ (2 tokens, +2 boost, -1 interference)"]);
    }

    #[test]
    fn one_declaration_names_every_standing_target_in_order() {
        let (st, mut statics) = die_line();
        statics[0].spells[0].target_count = 2;
        statics[3].name = "Guard".into();
        let cast = CastInput { targets: vec!["b".into(), "bh".into()], base: 4, threshold: 1, ..bolt(0) };
        let (done, asked) = answer_dice(&statics, &st, vec![Begin, intent(HOLD, None), Input::Cast(cast)], &[1]);
        let ActStep::Done { lines, .. } = done else { panic!("{done:?}") };
        assert_eq!(asked, 1);
        assert_eq!(lines.iter().map(|l| l.text.as_str()).collect::<Vec<_>>(), [
            "Mystic casts Bolt at Foe, Guard — needs 4+ (1 token)", "Bolt: cast roll 1 vs 4+ — FAILED",
        ]);
    }

    /// The archived casts also printed a short announcement directly before the same
    /// declaration with its cost. Keep every other line, including the complete declaration.
    fn cast_golden_lines(mut lines: Vec<String>) -> Vec<String> {
        if let Some(i) = lines.windows(2).position(|pair| {
            pair[0].contains(" casts ") && pair[1].starts_with(&format!("{} — needs ", pair[0]))
        }) {
            lines.remove(i);
        }
        lines
    }

    /// The declaration, modifiers and die still match the recorded casts before the roll.
    #[test]
    fn the_lines_before_the_die_equal_the_cc2_goldens() {
        use crate::mods::LiveMod;
        let golden: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(format!("{}/../../test/fixtures/one_core/golden_cast_effects.json", env!("CARGO_MANIFEST_DIR"))).expect("the CC-2 golden")).unwrap();
        let focus = LiveMod { move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 1, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: true, game: false, name: Rc::from("Focus") };
        let me = |c: CastInput| CastInput { caster: "a".into(), spell: "Warding Chant".into(), targets: vec!["a".into()], base: 4, threshold: c.threshold.max(1), ..c };
        let mut seen = 0;
        for (scenario, cast, buffs, roll) in [
            ("buff_self", me(bolt(0)), vec![], "cast|attack|1x4+|AI (Mystic)|"),
            ("boost_interference", me(CastInput { threshold: 2, boost: 2, boost_sources: vec![("a".into(), 2)], interference: 1, interference_sources: vec![("bh".into(), 1)], ..bolt(0) }), vec![], "cast|attack|1x3+|AI (Mystic)|"),
            ("casting_once", me(bolt(0)), vec![focus], "cast|attack|1x3+|AI (Mystic)|"),
        ] {
            let case = golden["cases"].as_array().unwrap().iter().find(|c| c["scenario"] == scenario).unwrap();
            let (mut st, mut statics) = die_line();
            (statics[0].spells[0].name, statics[0].spells[0].effect_kind) = ("Warding Chant".into(), "buff".into()); // the golden's spell is a buff
            (statics[2].name, st.casts, st.buffs[0]) = ("Foe".into(), vec![6, 0, 0, 1], buffs);
            let t = [Begin, intent(HOLD, None), Input::Cast(cast)];
            let ActStep::NeedRoll { count, target, owner, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("{scenario}: asks the die") };
            let ours: Vec<String> = lines.iter().map(|l| format!("COMBAT|{}", l.text)).collect();
            let want: Vec<String> = case["lines"].as_array().unwrap().iter().map(|l| l.as_str().unwrap().to_string()).take_while(|l| !l.starts_with("COMBAT|AI (")).collect();
            assert_eq!(ours, cast_golden_lines(want), "{scenario}");
            assert!(case["extra"]["rolls"][0].as_str().unwrap().starts_with(roll), "{scenario}: {:?}", case["extra"]["rolls"]);
            assert_eq!(format!("cast|attack|{count}x{target}+|AI ({owner})|"), roll, "{scenario}");
            seen += 1;
        }
        assert_eq!(seen, 3);
    }

    /// CC-5c: the casting net moves the BASE first and is clamped to 2..6, boost and interference move the clamped result (the
    /// table's double clamp: base 4, net +3, interference 2 is 4+, not the single clamp's 3+). The line names the notes in the
    /// table's order: the caster's records, then the Spell Amplifier; the once-record is spent by the roll even when it fails.
    #[test]
    fn the_casting_net_moves_the_base_and_the_once_record_is_spent_by_the_roll() {
        use crate::mods::LiveMod;
        let (mut st, mut statics) = die_line();
        statics[0].spell_amplifier_casting_mod = 2;
        let focus = LiveMod { move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 1, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: true, game: false, name: Rc::from("Focus") };
        st.buffs[0] = vec![focus];
        let cast = |c: CastInput| [Begin, intent(HOLD, None), Input::Cast(CastInput { base: 4, threshold: 1, ..c })];
        let ActStep::NeedRoll { target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &cast(bolt(0)), true) else { panic!("asks the die") };
        assert_eq!(target, 2, "4 - 3 clamps to 2");
        assert_eq!(lines[0].text, "+3 to casting rolls (Focus +1, Spell Amplifier +2) \u{2014} Mystic casts on 2+ (base 4+)");
        let counter = CastInput { interference: 2, interference_sources: vec![("bh".into(), 2)], ..bolt(0) };
        st.casts = vec![4, 0, 0, 2];
        let ActStep::NeedRoll { target, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &cast(counter.clone()), true) else { panic!("asks the die") };
        assert_eq!(target, 4, "clamp(4 - 3) = 2, then + 2 interference");
        let (done, _) = answer_dice(&statics, &st, cast(counter).to_vec(), &[1]);
        let ActStep::Done { state, .. } = done else { panic!("a failed cast is taken") };
        assert!(state.buffs[0].is_empty(), "the Focus once-record is spent by the roll: {:?}", state.buffs[0]);
    }

    /// CC-5c: the cast comes AFTER the activation's own Dangerous test (the core's order), and a Shaken friendly battery that
    /// cannot lend says so before the announce. RED: the cast slot before the Dangerous test -> the first roll is the cast.
    #[test]
    fn the_cast_die_follows_the_dangerous_test_and_a_shaken_battery_says_so() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, mut statics) = die_line();
        st.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0], [5.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.wounds[0], st.alive[0]) = (vec![1, 1], 2);
        Rc::make_mut(&mut st.radii)[0] = vec![INCHES_TO_METERS / 2.0; 2];
        (statics[1].is_caster, statics[1].spell_accumulator) = (false, true);
        st.shaken[1] = true;
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let t = vec![Begin, intent(HOLD, None), Input::Cast(CastInput { base: 4, threshold: 1, ..bolt(0) })];
        let first = step_activation(&statics, &st, "a", &board, Seams { dangerous_end_morale: true, ..seams() }, &t, true);
        assert!(matches!(&first, ActStep::NeedRoll { kind: "dangerous", owner_key, count: 2, .. } if owner_key == "a"), "the Dangerous test first, named for its count-the-1s line: {first:?}");
        let t = [t, vec![Faces(vec![6, 6])]].concat();
        let ActStep::NeedRoll { kind: "cast", lines, .. } = step_activation(&statics, &st, "a", &board, Seams { dangerous_end_morale: true, ..seams() }, &t, true) else { panic!("then the cast die") };
        assert_eq!(lines.iter().map(|l| l.text.as_str()).next(), Some("Spell Accumulator: Hero is Shaken \u{2014} its tokens do not feed friendly casters"));
    }

    /// CC-5d (item 1): a cast with `conduit != ""` is resolved instead of refused — shaken conduits and the active conduit log in
    /// the table's exact format (`main.gd:5633-5641`, centre via `geom::centre` in Godot's `str(Vector3)` format), the conduit mod
    /// joins the casting net first (`Spell Conduit +1`), and unknown conduit keys are refused at the cast's index.
    #[test]
    fn a_conduit_cast_applies_its_mod_and_logs_the_tables_lines() {
        use crate::mods::LiveMod;
        let (mut st, mut statics) = die_line();
        (statics[1].name, statics[1].spell_conduit, statics[1].spell_conduit_casting_mod) = ("Relay".into(), true, 1);
        st.positions[1] = vec![[0.0, 0.0, 0.0], [1.016, 0.0, 0.6096]]; // f32 centre = (0.508, 0.0, 0.3048)
        (st.wounds[1], st.alive[1]) = (vec![1, 1], 2);
        statics[3].name = "ShakenRelay".into();
        let c = CastInput { base: 4, threshold: 1, conduit: "ah".into(), conduit_shaken: vec!["bh".into()], ..bolt(0) };
        let t = vec![Begin, intent(HOLD, None), Input::Cast(c.clone())];
        let ActStep::NeedRoll { kind: "cast", target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("conduit cast asks its die") };
        assert_eq!(target, 3, "base 4 - conduit +1 = 3+");
        let got: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        assert_eq!(got, [
            "Spell Conduit: ShakenRelay is Shaken \u{2014} its conduit does not help Mystic cast",
            // main.gd:5639 prints "(%s)" around str(Vector3), which carries its own parens
            "Spell Conduit: Mystic casts as if standing at Relay ((0.508, 0.0, 0.3048))",
            "+1 to casting rolls (Spell Conduit +1) \u{2014} Mystic casts on 3+ (base 4+)",
            "Mystic casts Bolt at Foe \u{2014} needs 3+ (1 token)",
        ]);
        assert!(matches!(answer_dice(&statics, &st, t.clone(), &[1]).0, ActStep::Done { .. }), "a failed conduit cast is taken");
        // conduit note precedes casting records and Spell Amplifier (`caster_casting_net` solo_controller.gd:5228-5240)
        statics[0].spell_amplifier_casting_mod = 1;
        let focus = LiveMod { move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 1, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: true, game: false, name: Rc::from("Focus") };
        st.buffs[0] = vec![focus];
        let ActStep::NeedRoll { target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("conduit + amp") };
        assert_eq!(target, 2, "4 - 3 clamps to 2+");
        assert_eq!(lines[2].text, "+3 to casting rolls (Spell Conduit +1, Focus +1, Spell Amplifier +1) \u{2014} Mystic casts on 2+ (base 4+)");
        // unknown conduit / shaken conduit is refused at its input index
        for bad in [CastInput { conduit: "zz".into(), ..c.clone() }, CastInput { conduit_shaken: vec!["zz".into()], ..c }] {
            let bt = vec![Begin, intent(HOLD, None), Input::Cast(bad)];
            assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &bt, true), ActStep::Refused { index: 2, .. }));
        }
    }

    /// CC-5d (item 2): a CastInput with empty `targets` is refused at its input index when the spell takes targets (`target_count > 0`),
    /// instead of fizzling via vacuous `all()`; an untargeted spell (`target_count == 0`) with empty `targets` is not refused.
    #[test]
    fn an_empty_target_list_is_refused_unless_the_spell_is_untargeted() {
        let (mut st, mut statics) = die_line();
        statics[0].spells.push(crate::rules::Spell { name: "Aura".into(), effect_kind: "buff".into(), threshold: 1, target_count: 0, ..Default::default() });
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        let empty = CastInput { targets: vec![], threshold: 1, ..bolt(0) };
        let ActStep::Refused { index, reason } = ask(&[Begin, intent(HOLD, None), Input::Cast(empty)]) else { panic!("targeted spell with no targets must be refused") };
        assert_eq!((index, reason.as_str()), (2, "cast 0: Bolt has no targets"));
        let untargeted = CastInput { spell: "Aura".into(), targets: vec![], threshold: 1, ..bolt(0) };
        assert!(!matches!(ask(&[Begin, intent(HOLD, None), Input::Cast(untargeted)]), ActStep::Refused { .. }), "untargeted spell is not refused");
        let _ = &mut st;
    }

    /// CC-5d (item 3): the Shaken-battery line ports `solo_controller.shaken_lenders` (`solo_controller.gd:5802-5822`): reserve units
    /// are skipped, destroyed hosts are skipped (their living attached hero only appears at its own entry), and each surviving host
    /// walks `[host] + attached` in table unit order rather than plain roster order.
    #[test]
    fn the_shaken_battery_line_follows_the_tables_order_reserve_and_destroyed_rules() {
        let (mut st, statics) = die_line();
        let mut s_host = UnitStatic { name: "Host".into(), ..Default::default() };
        let s_bat = |n: &str| UnitStatic { name: n.into(), spell_accumulator: true, ..Default::default() };
        let s_caster = statics[0].clone();
        let s_foe = statics[2].clone();
        s_host.model_count = 1;
        let statics = vec![s_host, s_bat("ReserveBat"), s_bat("MidBat"), s_bat("HeroBat"), s_caster, s_foe];
        let keys: Vec<String> = ["h", "r", "m", "hb", "c", "f"].into_iter().map(String::from).collect();
        let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
        let n = keys.len();
        st.roster = Rc::new(crate::state::Roster { keys, index, profile: (0..n).collect() });
        st.profiles = Rc::new(crate::state::Profiles { list: vec![st.profiles.list[0].clone(); n], index: std::collections::HashMap::new() });
        st.player = vec![0, 0, 0, 0, 0, 1];
        st.alive = vec![1; n];
        st.activated = vec![false; n];
        st.shaken = vec![false, true, true, true, false, false];
        st.fatigued = vec![false; n];
        st.in_cover = vec![false; n];
        st.aircraft = vec![false; n];
        st.dormant = vec![false, true, false, false, false, false]; // ReserveBat is in reserve
        st.dormant_models = vec![0; n];
        st.dormant_wounds = vec![Vec::new(); n];
        st.casts = vec![0, 2, 2, 2, 4, 0];
        st.lends = vec![0; n];
        st.morale_bonus = vec![0; n];
        st.ambush_arrived_round = vec![-1; n];
        st.earliest_arrival_round = vec![-1; n];
        st.wound_frac = vec![1.0; n];
        st.positions = (0..n).map(|i| vec![[i as f64 * INCHES_TO_METERS, 0.0, 0.0]]).collect();
        st.wounds = vec![vec![1]; n];
        st.radii = Rc::new(vec![vec![INCHES_TO_METERS]; n]);
        st.mods = vec![crate::state::Mods::default(); n];
        st.mods_base = (0..n).map(|_| Rc::new(crate::state::Mods::default())).collect();
        st.attached = Rc::new(vec![vec![3], vec![], vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, None, None, Some(0), None, None]);
        st.los = vec![None; n];
        st.bands = vec![crate::state::Bands::default(); n];
        st.shroud = vec![None; n];
        st.charge_no_difficult = vec![false; n];
        st.charge_probe_r = vec![0.0; n];
        st.buffs = vec![Vec::new(); n];
        st.vs_mark_round = vec![-1; n];
        st.hit_and_run_round = vec![-1; n];
        st.fired_round = vec![-1; n];
        st.dash_round = vec![-1; n];
        st.moved_round = vec![-1; n];
        st.act_moved_round = vec![-1; n];
        st.delayed_action_round = vec![-1; n];
        st.coordinate_via_round = vec![-1; n];
        st.reckless_rolled_round = vec![-1; n];
        st.reckless_ap_round = vec![-1; n];
        st.reckless_backfire_round = vec![-1; n];
        st.versatile_pick_round = vec![-1; n];
        st.versatile_pick_mode = vec![0; n];
        st.retreating_strike_round = vec![-1; n];
        st.mind_control_moved_round = vec![-1; n];
        st.growth_markers = vec![0; n];
        st.growth_regenerative_strength = vec![0; n];
        st.vengeance_markers = vec![0; n];
        st.growth_round = vec![-1; n];
        st.growth_strike_round = vec![-1; n];
        st.second_wind_used = vec![false; n];
        st.surprise_attack_used = vec![false; n];
        st.teleport_used = vec![false; n];
        st.reinforcement_used = vec![false; n];
        st.limited_used = Rc::new(vec![Vec::new(); n]);
        st.piercing_tag_used = vec![false; n];
        st.piercing_tag_markers = vec![0; n];
        st.piercing_tag_persistent = vec![false; n];
        st.piercing_spot_markers = vec![0; n];
        st.piercing_spot_round = vec![-1; n];
        st.spot_markers = vec![0; n];
        st.tag_markers = vec![0; n];
        st.spot_round = vec![-1; n];
        st.precision_used = Rc::new(vec![Vec::new(); n]);
        st.spells_tried = Rc::new(vec![Vec::new(); n]);
        st.storm_used = Rc::new(vec![Vec::new(); n]);
        st.feats_used = Rc::new(vec![Vec::new(); n]);
        let cast = CastInput { seq: 0, caster: "c".into(), spell: "Bolt".into(), targets: vec!["f".into()], base: 4, threshold: 1, ..Default::default() };
        let t = vec![Begin, intent(HOLD, None), Input::Cast(cast)];
        let shaken_names = |state: &State| -> Vec<String> {
            let ActStep::NeedRoll { kind: "cast", lines, .. } = step_activation(&statics, state, "c", &Terrain::default(), seams(), &t, true) else { panic!("asks die") };
            lines.iter().filter_map(|l| l.text.strip_prefix("Spell Accumulator: ")?.split(" is Shaken").next().map(String::from)).collect()
        };
        // Host alive: Host's members emit HeroBat BEFORE MidBat, ReserveBat is skipped, HeroBat's own entry emits it again.
        assert_eq!(shaken_names(&st), ["HeroBat", "MidBat", "HeroBat"]);
        // Host destroyed: Host is skipped, so HeroBat only appears at its own entry AFTER MidBat.
        let mut dead_host = st.clone();
        dead_host.alive[0] = 0;
        assert_eq!(shaken_names(&dead_host), ["MidBat", "HeroBat"]);
        // Host in reserve (captured with its attached hero dormant too): neither Host nor HeroBat appears.
        let mut res_host = st.clone();
        (res_host.dormant[0], res_host.dormant[3]) = (true, true);
        assert_eq!(shaken_names(&res_host), ["MidBat"]);
    }

    /// CC-5d: Godot's `str(Vector3)` format (6 decimals, minus `floor(log10|x|)` when `|x| > 10`, trailing zeros trimmed, `".0"` kept).
    #[test]
    fn godot_vec3_matches_godots_str_vector3_format() {
        for (v, want) in [
            ([0.508, 0.0, 0.3048], "(0.508, 0.0, 0.3048)"),
            (crate::geom::to_f32([-0.12345678, 12.345678, 100.123456]), "(-0.123457, 12.34568, 100.1235)"),
            ([0.0, 0.0, 0.0], "(0.0, 0.0, 0.0)"),
            ([1.0e-7, -1.0e-7, 0.0], "(0.0, 0.0, 0.0)"),
            ([10.0, -10.5, 1_000_000.0], "(10.0, -10.5, 1000000.0)"),
        ] {
            assert_eq!(crate::geom::godot_vec3(v), want, "{v:?}");
        }
    }

    /// CC-5a: the refusal comes before ANY roll. "a" stands in Dangerous terrain, so its activation owes the Dangerous test
    /// first (the plain transcript asks it); the same transcript with an unknown spell is refused and asks nothing. RED: the
    /// check moved behind the first draw (only when faces are supplied) -> this transcript asks the Dangerous roll.
    #[test]
    fn an_unknown_spell_is_refused_while_a_dangerous_test_is_owed_and_no_roll_is_asked() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, statics) = caster_line();
        st.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0], [5.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.wounds[0], st.alive[0]) = (vec![1, 1], 2);
        Rc::make_mut(&mut st.radii)[0] = vec![INCHES_TO_METERS / 2.0; 2];
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &board, Seams { dangerous_end_morale: true, ..seams() }, t, true);
        let start = vec![Begin, intent(HOLD, Some("b"))];
        assert!(matches!(ask(&start), ActStep::NeedRoll { owner_key, .. } if owner_key == "a"), "fixture: the Dangerous test is owed first");
        let t = [&start[..], &[Input::Cast(CastInput { spell: "Nope".into(), ..bolt(0) })]].concat();
        assert!(matches!(ask(&t), ActStep::Refused { index: 2, reason } if reason == "cast 0: a has no spell named Nope"));
    }

    // ---- CC-6a: a damage spell's hits ----

    /// CC-2's damage board (`golden_witness_harness.gd` `cast_damage_scenarios`): "a" = Mystic with one token and "Test Bolt" (`hits`
    /// fixed hits, weapon `rules`), "b" = Foe, `foes` one-wound models in a line 1.3" apart, Defense 4+, Quality 4+, no kit loadout.
    fn bolt_board(hits: i64, rules: &[&str], foes: usize) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = die_line();
        st.profiles = Rc::new(crate::state::Profiles { list: vec![st.profiles.list[0].clone(); 4], index: Default::default() }); // one per unit: the casualty order reads the host's profile
        statics[0].spells = vec![crate::rules::Spell { name: "Test Bolt".into(), effect_kind: "damage".into(), effect_hits: hits, weapon_rules: rules.iter().map(|r| r.to_string()).collect(), threshold: 1, range_in: 12.0, ..Default::default() }];
        (st.casts, st.attached, st.attached_to) = (vec![1, 0, 0, 0], Rc::new(vec![Vec::new(); 4]), Rc::new(vec![None; 4])); // no joined heroes
        (statics[2].model_count, statics[2].wounds_max) = (foes as i64, vec![1; foes]);
        statics[2].ctx = crate::unit::Ctx { defense: 4, quality: 4, tough: 1, modifier_sum: true, ..Default::default() };
        // The line is symmetric, so every outermost pair ties on the casualty order's distance to the centroid and the table broke each
        // tie by Godot's unstable sort (the shared casualty fixture "carries no exact ties"). Slots 4 and 2 are nudged 0.001" out so the
        // core's order is the one the golden recorded (slots 0 and 5, then 4, 1, 2, 3); what is pinned is the landing, not tie-breaking.
        let nudge = |i: usize| [0.0, 0.0, -0.001, 0.0, 0.001, 0.0].get(i).copied().unwrap_or(0.0);
        st.positions[2] = (0..foes).map(|i| [8.0 * INCHES_TO_METERS, 0.0, (1.3 * i as f64 + nudge(i)) * INCHES_TO_METERS]).collect();
        (st.wounds[2], st.alive[2]) = (vec![1; foes], foes as i64);
        Rc::make_mut(&mut st.radii)[2] = vec![0.63 * INCHES_TO_METERS; foes];
        st.kits = vec![Rc::new(Vec::new()), Rc::new(Vec::new()), Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 1 }; foes]), Rc::new(Vec::new())];
        (st, statics)
    }

    fn test_bolt() -> CastInput {
        CastInput { spell: "Test Bolt".into(), base: 2, threshold: 1, ..bolt(0) }
    }

    /// Answers each roll `NeedRoll` asks with the next of `groups`; the final answer and the rolls asked as "kind|CxT+|owner".
    fn replay(statics: &[UnitStatic], st: &State, cast: CastInput, groups: &[Vec<u8>]) -> (ActStep, Vec<String>) {
        replay_at(statics, st, cast, groups, seams())
    }

    fn replay_at(statics: &[UnitStatic], st: &State, cast: CastInput, groups: &[Vec<u8>], s: Seams) -> (ActStep, Vec<String>) {
        let mut t = vec![Begin, intent(HOLD, None), Input::Cast(cast)];
        let mut asked = Vec::new();
        for g in groups {
            match step_activation(statics, st, "a", &Terrain::default(), s, &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len(), "{kind}: the golden's group has the faces the core asks");
                    asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g.clone()));
                }
                other => return (other, asked),
            }
        }
        (step_activation(statics, st, "a", &Terrain::default(), s, &t, true), asked)
    }

    /// CC-6a/8a: the plain damage cases of CC-2's golden (`golden_cast_damage.json`, recorded from the table with the core off), replayed
    /// through the step path on the recorded faces: the same rolls in the same order (the die is `cast`, the saves `spell_defense`,
    /// the post-damage morale `spell_morale`; the table's save target is unclamped, the core's 2..6), the same lines but for the tray's
    /// own "AI (...)" dice lines, the same models dead in the same slots (the volley's casualty order) and the same shaken state.
    /// RED: Cover folded into the save (the in-cover test below), the AP dropped (the `morale` scenario saves at 4+), the landing
    /// report left out (no wound lines), the saves' kind left as `defense`, or morale skipped / moved out of table order (CC-8a).
    #[test]
    fn the_plain_damage_cases_of_the_cc2_golden_replay_roll_for_roll_and_line_for_line() {
        let golden: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(format!("{}/../../test/fixtures/one_core/golden_cast_damage.json", env!("CARGO_MANIFEST_DIR"))).expect("the CC-2 golden")).unwrap();
        let text = |v: &serde_json::Value| v.as_str().unwrap().to_string();
        let mut seen = std::collections::BTreeMap::new();
        for case in golden["cases"].as_array().unwrap() {
            let (name, seed) = (text(&case["scenario"]), case["seed"].as_i64().unwrap());
            let (st, statics) = match name.as_str() {
                "bolt_saves" => bolt_board(6, &[], 6),
                "bolt_morale" => bolt_board(6, &["AP(1)"], 6),
                "bolt_kill" => bolt_board(12, &["AP(4)"], 3),
                other => panic!("a scenario this test does not know: {other}"),
            };
            // the recorded rolls "leg|kind|CxT+|owner|faces": cast die, spell saves, and spell morale (CC-8a)
            let rolls: Vec<Vec<String>> = case["extra"]["rolls"].as_array().unwrap().iter().map(|r| text(r).split('|').map(String::from).collect::<Vec<_>>()).collect();
            let groups: Vec<Vec<u8>> = rolls.iter().map(|r| r[4].split(',').map(|f| f.parse().unwrap()).collect()).collect();
            let want_rolls: Vec<String> = rolls.iter().map(|r| {
                let (count, target) = r[2].trim_end_matches('+').split_once('x').map(|(c, t)| (c.to_string(), t.parse::<i64>().unwrap())).unwrap();
                let (kind, target) = match (r[0].as_str(), r[1].as_str()) {
                    ("cast", _) => ("cast", target),
                    ("spell", "morale") => ("spell_morale", target),
                    _ => ("spell_defense", target.clamp(2, 6)),
                };
                format!("{kind}|{count}x{target}+|{}", r[3].trim_start_matches("AI (").trim_end_matches(')'))
            }).collect();
            let (done, asked) = replay(&statics, &st, test_bolt(), &groups);
            let ActStep::Done { state, lines, landings, .. } = done else { panic!("{name} {seed}: taken, got {done:?}") };
            assert_eq!(asked, want_rolls, "{name} {seed}: the rolls");
            let ours: Vec<String> = lines.iter().map(|l| format!("COMBAT|{}", l.text)).collect();
            let want: Vec<String> = case["lines"].as_array().unwrap().iter().map(text).filter(|l| !l.starts_with("COMBAT|AI (")).collect();
            assert_eq!(ours, cast_golden_lines(want), "{name} {seed}: the lines");
            let foe = &case["final"][1];
            let mut dead: Vec<i64> = landings.iter().filter(|l| l.unit == 2).flat_map(|l| l.models.iter().filter(|m| m.dead).map(|m| m.slot as i64)).collect();
            dead.sort();
            let gone: Vec<i64> = foe["slots"].as_array().unwrap().iter().filter(|s| !s[1].as_bool().unwrap()).map(|s| s[0].as_i64().unwrap()).collect();
            assert_eq!(
                (state.alive[2], state.shaken[2], dead, state.casts[0]),
                (foe["alive"].as_i64().unwrap(), foe["shaken"].as_bool().unwrap(), gone, 0),
                "{name} {seed}: alive, shaken, the slots that fell, the token paid"
            );
            *seen.entry(name).or_insert(0) += 1;
        }
        assert_eq!(seen.values().copied().collect::<Vec<_>>(), [8, 8, 8], "all 24 cases: {seen:?}");
    }

    /// CC-6a: Cover is for shots: a target in cover saves a spell at its own Defense, and says so before the save line (NML-104, the
    /// table's old spell-defense line, deleted with one-core-cast D5). The same faces as the golden's `bolt_saves` seed 0 (4+: 3 blocks of 6, then morale 6).
    /// RED: the cover folded in (`defense - 1`) -> the save asks 3+ and blocks 4.
    #[test]
    fn a_target_in_cover_saves_a_spell_at_its_own_defense_and_says_so() {
        let (mut st, statics) = bolt_board(6, &[], 6);
        st.in_cover[2] = true;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 3, 1, 4, 1, 6], vec![6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|6x4+|Foe", "spell_morale|1x4+|Foe"]);
        let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).skip(2).collect();
        assert_eq!(said, ["Cover does not apply to spell damage (its +1 is against shooting) \u{2014} Foe saves on 4+", "Foe saves on 4+", "Foe takes 3 wounds (3/6)", "Foe loses 3 models (3/6)", "Foe passes morale"]);
        assert_eq!((state.alive[2], state.shaken[2]), (3, false));
    }

    /// CC-6a/6b + one-core-cast K2: every ported damage weapon rule (incl. Pierce, Smash, Demolish, Scourge) and every
    /// target rule or live record (Armor, Shielded, Guarded, Fortified, growth markers, live records on the target or its
    /// joined host) asks the cast die; only an unknown weapon rule stays refused at its cast's index before any die.
    #[test]
    fn a_damage_spell_or_target_the_core_cannot_resolve_exactly_is_refused_before_the_die() {
        let ask = |st: &State, statics: &[UnitStatic]| step_activation(statics, st, "a", &Terrain::default(), seams(), &[Begin, intent(HOLD, None), Input::Cast(test_bolt())], true);
        let (st, statics) = bolt_board(6, &["AP(1)"], 6);
        assert!(matches!(ask(&st, &statics), ActStep::NeedRoll { kind: "cast", .. }), "control: the plain board asks the die");
        let mut cases: Vec<(&str, State, Vec<UnitStatic>, String)> = Vec::new();
        for rule in ["Blast(3)", "Deadly(3)", "Hazardous", "Surge", "Crack", "Bane", "Pierce", "Smash", "Demolish", "Scourge", "AP", "UnknownFacet"] {
            let (st, statics) = bolt_board(6, &["AP(1)", rule], 6);
            let ok = rule != "UnknownFacet";
            cases.push((rule, st, statics, if ok { String::new() } else { format!("the core does not resolve the {rule} rule of Test Bolt yet") }));
        }
        let ward = LiveMod { move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 1, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from("melee"), model: false, attackers: false, once: false, game: false, name: Rc::from("Shield Wall") };
        let host = |mut st: State, mut statics: Vec<UnitStatic>, how: &str| {
            match how {
                "record" => st.buffs[2] = vec![ward.clone()],
                "markers" => st.growth_markers[2] = 1,
                "Regeneration" => statics[2].ctx.regeneration = true,
                "Shielded" => statics[2].ctx.shielded = true,
                "Guarded" => statics[2].ctx.guarded = true,
                "Fortified" => statics[2].ctx.fortified = true,
                _ => {}
            }
            (st, statics)
        };
        for how in ["record", "markers", "Regeneration", "Shielded", "Guarded", "Fortified"] {
            let (st, statics) = host(bolt_board(6, &[], 6).0, bolt_board(6, &[], 6).1, how);
            cases.push((how, st, statics, String::new()));
        }
        let (mut st, statics) = bolt_board(6, &[], 6);
        let mut list = st.profiles.list.clone();
        list[2].special_rules = vec!["Armor(3)".into()];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        cases.push(("Armor", st, statics, String::new()));
        for (what, st, statics, why) in cases {
            match ask(&st, &statics) {
                ActStep::Refused { index: 2, reason } => assert_eq!(reason, format!("cast 0: {why}"), "{what}"),
                ActStep::NeedRoll { kind: "cast", .. } if why.is_empty() => {}
                other => panic!("{what}: {other:?}"),
            }
        }
        // a joined hero as the target meets its HOST's records too and now asks the cast die
        let (mut st, statics) = bolt_board(6, &[], 6);
        (st.attached_to, st.buffs[2]) = (Rc::new(vec![None, None, None, Some(2)]), vec![ward.clone()]);
        let hero = [Begin, intent(HOLD, None), Input::Cast(CastInput { targets: vec!["bh".into()], ..test_bolt() })];
        assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &hero, true), ActStep::NeedRoll { kind: "cast", .. }));
    }

    /// CC-6a/8a: every standing target of the spell takes its hits, in list order, each saved on its own dice (and testing morale
    /// right after its own damage when at or below half); the golden's one-model board gains a second target "bh" (two models,
    /// Defense 4+, Quality 4+). RED: only the first target hit -> the second save is never asked.
    #[test]
    fn every_standing_target_takes_the_spells_hits_in_list_order() {
        let (mut st, mut statics) = bolt_board(2, &[], 6);
        statics[3] = UnitStatic { name: "Guard".into(), model_count: 2, wounds_max: vec![1, 1], ctx: crate::unit::Ctx { defense: 4, quality: 4, tough: 1, modifier_sum: true, ..Default::default() }, ..Default::default() };
        st.positions[3] = vec![[20.0 * INCHES_TO_METERS, 0.0, 0.0], [20.0 * INCHES_TO_METERS, 0.0, 1.3 * INCHES_TO_METERS]];
        (st.wounds[3], st.alive[3]) = (vec![1, 1], 2);
        Rc::make_mut(&mut st.radii)[3] = vec![0.63 * INCHES_TO_METERS; 2];
        let cast = CastInput { targets: vec!["b".into(), "bh".into()], ..test_bolt() };
        let (done, asked) = replay(&statics, &st, cast, &[vec![6], vec![1, 1], vec![6, 1], vec![5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_defense|2x4+|Guard", "spell_morale|1x4+|Guard"]);
        assert_eq!(lines.iter().map(|l| l.text.as_str()).skip(2).collect::<Vec<_>>(), ["Foe saves on 4+", "Foe takes 2 wounds (4/6)", "Foe loses 2 models (4/6)", "Guard saves on 4+", "Guard takes 1 wound (1/2)", "Guard loses a model (1/2)", "Guard passes morale"]);
        assert_eq!((state.alive[2], state.alive[3], state.shaken[3]), (4, 1, false));
    }

    // ---- CC-8a: morale after spell damage (table timing O2, kind spell_morale) ----

    /// CC-8a (O2): morale runs RIGHT AFTER that target's spell damage, never deferred to the activation's end. Two proofs:
    /// (1) Cast + Hold volley in one activation: Test Bolt drops Foe to 3/6 -> `spell_morale` is asked BEFORE the volley's
    ///     `attack` die, and Foe is already Shaken before the volley lands.
    /// (2) Two-target cast: Test Bolt drops Foe (target 1) to 2/4 -> Foe's `spell_morale` is asked BEFORE Guard's `spell_defense`.
    /// Planted fault: moving spell morale to the activation's end pushes `spell_morale` behind `attack` / Guard's `spell_defense` -> RED.
    #[test]
    fn spell_damage_morale_runs_right_after_that_targets_damage_before_later_rolls() {
        // (1) Cast + volley: Mystic casts Test Bolt (6 hits) at Foe AND shoots a 1-shot Rifle at Foe.
        let (st, mut statics) = bolt_board(6, &[], 6);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Cast(test_bolt())];
        let mut asked = Vec::new();
        for g in [vec![6u8], vec![4, 3, 1, 4, 1, 6], vec![1], vec![1]] {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len(), "{kind}");
                    asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("expected Done") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|6x4+|Foe", "spell_morale|1x4+|Foe", "attack|1x4+|Mystic"], "O2: spell_morale precedes the volley's attack die");
        assert_eq!((state.alive[2], state.shaken[2]), (3, true));
        let morale_at = lines.iter().position(|l| l.text == "Foe fails morale — Shaken").expect("spell morale line");
        let volley_at = lines.iter().position(|l| l.text == "Mystic fires at Foe").expect("volley announce line");
        assert!(morale_at < volley_at, "O2: spell morale line before volley announce");

        // (2) Two-target cast: target 1 ("b", 4 models) drops to 2/4 -> its spell_morale runs BEFORE target 2 ("bh") saves.
        let (mut st, mut statics) = bolt_board(2, &[], 4);
        statics[3] = UnitStatic { name: "Guard".into(), model_count: 4, wounds_max: vec![1; 4], ctx: crate::unit::Ctx { defense: 4, quality: 4, tough: 1, modifier_sum: true, ..Default::default() }, ..Default::default() };
        st.positions[3] = (0..4).map(|i| [20.0 * INCHES_TO_METERS, 0.0, 1.3 * i as f64 * INCHES_TO_METERS]).collect();
        (st.wounds[3], st.alive[3]) = (vec![1; 4], 4);
        Rc::make_mut(&mut st.radii)[3] = vec![0.63 * INCHES_TO_METERS; 4];
        let cast = CastInput { targets: vec!["b".into(), "bh".into()], ..test_bolt() };
        let (done, asked) = replay(&statics, &st, cast, &[vec![6], vec![1, 1], vec![2], vec![6, 6]]);
        let ActStep::Done { state, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_morale|1x4+|Foe", "spell_defense|2x4+|Guard"]);
        assert_eq!((state.alive[2], state.shaken[2], state.alive[3], state.shaken[3]), (2, true, 4, false));
    }

    /// CC-8a: spell morale carries the spell name as its cause (so Banner does not add +1 and says so), skips the die when the
    /// target is already Shaken, and triggers on a single Tough model wounded to half with the table's tough-value line.
    #[test]
    fn spell_morale_drops_banner_skips_shaken_die_and_triggers_on_half_tough() {
        // Banner (+1) dropped because cause = "Test Bolt" (only shooting or melee).
        let (mut st, statics) = bolt_board(6, &[], 6);
        st.morale_bonus[2] = 1;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 3, 1, 4, 1, 6], vec![3]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|6x4+|Foe", "spell_morale|1x4+|Foe"]);
        assert!(lines.iter().any(|l| l.text == "Banner: Foe gets no +1 against Test Bolt (only shooting or melee)"), "{lines:?}");
        assert!(state.shaken[2], "3 fails 4+ because Banner did not apply");

        // Already Shaken: no morale die drawn, still prints the failure line.
        let (mut st, statics) = bolt_board(6, &[], 6);
        st.shaken[2] = true;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 3, 1, 4, 1, 6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|6x4+|Foe"]);
        assert!(lines.iter().any(|l| l.text == "Foe fails morale — Shaken"), "{lines:?}");
        assert!(state.shaken[2]);

        // Single Tough(4) model taking 2 wounds -> 2/4 triggers morale with the tough-value line.
        let (mut st, mut statics) = bolt_board(2, &[], 1);
        (statics[2].wounds_max, statics[2].ctx.tough) = (vec![4], 4);
        st.wounds[2] = vec![4];
        st.kits[2] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 4 }]);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![1, 1], vec![6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("taken, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_morale|1x4+|Foe"]);
        assert!(lines.iter().any(|l| l.text.starts_with("Foe is at half its tough value or less (2/4) — morale test")), "{lines:?}");
        assert_eq!((state.wounds[2][0], state.shaken[2]), (2, false));
    }

    // ---- CC-6b: Deadly per model, Regeneration / Resistance at spell threshold, bypass, wound_alloc ----

    /// CC-6b: the Deadly cases of the table's volley golden (`golden_shoot_volley.json` scenario `deadly`: 10 Tough(3) models,
    /// Defense 4+, Quality 4+, Deadly(3)), replayed as a Deadly(3) spell named "Rifle" on the recorded save and morale faces:
    /// exact roll order, exact save/Deadly/loss/morale lines, exact alive/wounds/shaken state.
    #[test]
    fn the_deadly_golden_cases_replay_through_a_deadly_spell() {
        let golden: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(format!("{}/../../test/fixtures/one_core/golden_shoot_volley.json", env!("CARGO_MANIFEST_DIR"))).expect("the shoot volley golden")).unwrap();
        let mut replayed = 0;
        for case in golden["cases"].as_array().unwrap().iter().filter(|c| c["scenario"] == "deadly") {
            let lines: Vec<&str> = case["lines"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect();
            let Some(def_line) = lines.iter().find(|l| l.starts_with("COMBAT|AI (Def) defends: ")) else { continue };
            let parse_faces = |s: &str| -> Vec<u8> {
                s.split(':').nth(1).unwrap().split('→').next().unwrap().split_whitespace().map(|x| x.parse().unwrap()).collect()
            };
            let save_faces = parse_faces(def_line);
            let morale_faces = lines.iter().find(|l| l.starts_with("COMBAT|AI (Def): ")).map(|l| parse_faces(l));
            let (mut st, mut statics) = bolt_board(save_faces.len() as i64, &["Deadly(3)"], 10);
            statics[0].spells[0].name = "Rifle".into();
            statics[2].name = "Def".into();
            (statics[2].wounds_max, statics[2].ctx.tough) = (vec![3; 10], 3);
            let mut list = st.profiles.list.clone();
            list[2].wounds_max = vec![3; 10];
            st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
            st.wounds[2] = vec![3; 10];
            st.kits[2] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }; 10]);
            let mut groups = vec![vec![6u8], save_faces.clone()];
            let mut want_rolls = vec!["cast|1x2+|Mystic".into(), format!("spell_defense|{}x4+|Def", save_faces.len())];
            if let Some(mf) = morale_faces {
                groups.push(mf);
                want_rolls.push("spell_morale|1x4+|Def".into());
            }
            let cast = CastInput { spell: "Rifle".into(), ..test_bolt() };
            let (done, asked) = replay(&statics, &st, cast, &groups);
            let ActStep::Done { state, lines: got_lines, .. } = done else { panic!("seed {}: {done:?}", case["seed"]) };
            assert_eq!(asked, want_rolls, "seed {}: rolls", case["seed"]);
            let ours: Vec<String> = got_lines.iter().skip(2).map(|l| format!("COMBAT|{}", l.text)).collect();
            let save_at = lines.iter().position(|l| *l == "COMBAT|Def saves on 4+").unwrap();
            let want: Vec<String> = lines[save_at..].iter().filter(|l| !l.starts_with("COMBAT|AI (")).map(|l| (*l).to_string()).collect();
            assert_eq!(ours, want, "seed {}: lines", case["seed"]);
            let def_end = &case["final"][1];
            assert_eq!(
                (state.alive[2], state.wounds[2].iter().sum::<i64>(), state.shaken[2]),
                (def_end["alive"].as_i64().unwrap(), def_end["wounds"].as_i64().unwrap(), def_end["shaken"].as_bool().unwrap()),
                "seed {}: state", case["seed"]
            );
            replayed += 1;
        }
        assert_eq!(replayed, 3, "the 3 hitting Deadly golden cases (seeds 0, 17, 49)");
    }

    /// CC-6b: Regeneration and Resistance roll at the SPELL threshold (`regen_target_spell`, e.g. 2+ for Resistance instead of
    /// its weapon threshold 6+), and Deadly(X) rolls all X dice per unsaved wound before the model's Tough cap (A4: "Drei Wuerfe
    /// muessen gelingen"). Planted fault: using the weapon threshold `regen_target` (6+) instead of `regen_target_spell` (2+) -> RED.
    #[test]
    fn spell_regeneration_and_resistance_use_the_spell_threshold_including_deadly_a4() {
        // (1) Plain spell vs Resistance (6+ vs weapons, 2+ vs spells): 4 unsaved -> asks 4x2+, faces [2, 3, 4, 1] ignore 3 -> 1 dies.
        let (st, mut statics) = bolt_board(4, &[], 6);
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 6;
        statics[2].ctx.regen_target_spell = 2;
        statics[2].ctx.regen_named = false;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![1, 1, 1, 1], vec![2, 3, 4, 1]]);
        let ActStep::Done { state, .. } = done else { panic!("plain resistance: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x4+|Foe", "spell_attack|4x2+|Foe"], "Resistance rolls at spell threshold 2+, not weapon 6+");
        assert_eq!(state.alive[2], 5, "3 of 4 wounds ignored at 2+");

        // (2) Deadly(3) vs 1-wound Resistance models (A4): 2 unsaved -> two separate 3-die rolls at 2+.
        // Roll 1 [2, 2, 2] ignores all 3 (survives); Roll 2 [2, 2, 1] lets 1 through (kills 1 model, no carry-over).
        let (st, mut statics) = bolt_board(2, &["Deadly(3)"], 6);
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 6;
        statics[2].ctx.regen_target_spell = 2;
        statics[2].ctx.regen_named = false;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![1, 1], vec![2, 2, 2], vec![2, 2, 1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("deadly resistance: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_attack|3x2+|Foe", "spell_attack|3x2+|Foe"]);
        assert_eq!(state.alive[2], 5);
        assert!(lines.iter().any(|l| l.text == "Deadly(3): 2 unsaved \u{00d7}3, no carry-over \u{2192} 1 wound dealt (Test Bolt)"), "{lines:?}");

        // (3) Deadly(3) vs Tough(2) Regeneration (5+): 1 unsaved rolls ALL 3 dice, overkill capped at 2 (no carry-over).
        let (mut st, mut statics) = bolt_board(1, &["Deadly(3)"], 3);
        (statics[2].wounds_max, statics[2].ctx.tough) = (vec![2; 3], 2);
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 5;
        statics[2].ctx.regen_target_spell = 5;
        statics[2].ctx.regen_named = true;
        let mut list = st.profiles.list.clone();
        list[2].wounds_max = vec![2; 3];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.wounds[2] = vec![2; 3];
        st.kits[2] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 2 }; 3]);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![1], vec![1, 1, 1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("deadly tough2 regen: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|1x4+|Foe", "spell_attack|3x5+|Foe"]);
        assert_eq!((state.alive[2], &state.wounds[2]), (2, &vec![2, 2]), "Tough(2) cap loses overkill 1, no carry-over");
        assert!(lines.iter().any(|l| l.text == "Deadly(3): 1 unsaved \u{00d7}3, no carry-over \u{2192} 2 wounds dealt (Test Bolt)"), "{lines:?}");
    }

    /// CC-6b: `ignores_regen` (Bane / Disintegrate facets) skips Regeneration (named), while Resistance (not named Regeneration)
    /// still rolls at its spell threshold (2+) from EPOCH_82_IGNORE_BY_NAME (R-1), both plain and Deadly(3).
    #[test]
    fn spell_ignores_regen_bypasses_regeneration_but_not_resistance_at_v36() {
        use crate::dice::ShootResult;
        use crate::sim::tray_cast;
        let run = |rules: &[&str], regen_named: bool, target_w: i64, target_sp: i64, faces: Vec<Vec<u8>>| {
            let (mut st, mut statics) = bolt_board(2, rules, 6);
            statics[2].ctx.regeneration = true;
            statics[2].ctx.regen_target = target_w;
            statics[2].ctx.regen_target_spell = target_sp;
            statics[2].ctx.regen_named = regen_named;
            let mut tray = Tray::supplied(faces);
            let mut shot = ShootResult::default();
            tray_cast(&statics, &mut st, 0, &test_bolt(), &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams(), &mut tray, &mut shot);
            (st.alive[2], shot.rolls)
        };
        // Regeneration (named) bypassed by Disintegrate: only cast + save (no regen roll), 2 die.
        let (alive, rolls) = run(&["Disintegrate"], true, 5, 5, vec![vec![6], vec![1, 1]]);
        assert_eq!((alive, rolls.len()), (4, 2), "Disintegrate skips Regeneration (plain): {rolls:?}");
        // Deadly(3) + Disintegrate vs Regeneration (named): skips regen roll, kills 2 1-wound models.
        let (alive, rolls) = run(&["Deadly(3)", "Disintegrate"], true, 5, 5, vec![vec![6], vec![1, 1]]);
        assert_eq!((alive, rolls.len()), (4, 2), "Disintegrate skips Regeneration (Deadly): {rolls:?}");
        // Resistance (not named Regeneration) + Disintegrate at epoch 90: STILL rolls 2+ (plain: 2 dice at 2+).
        let (alive, rolls) = run(&["Disintegrate"], false, 6, 2, vec![vec![6], vec![1, 1], vec![2, 2]]);
        assert_eq!((alive, rolls.len(), rolls[2].target), (6, 3, 2), "Resistance still rolls at 2+ against bypass (plain)");
        // Resistance + Deadly(3) + Disintegrate at epoch 90: STILL rolls 3 dice per unsaved wound at 2+.
        let (alive, rolls) = run(&["Deadly(3)", "Disintegrate"], false, 6, 2, vec![vec![6], vec![1, 1], vec![2, 2, 2], vec![2, 2, 1]]);
        assert_eq!((alive, rolls.len(), rolls[2].target, rolls[3].target), (5, 4, 2, 2), "Resistance still rolls 3x2+ per wound against Deadly bypass");
    }

    /// CC-6b: when the wound_alloc choice switch is ON, a damage spell opens `wound_alloc:<caster>:<target>:cast:<seq>` after
    /// the saves and lands Deadly (a second wound stays on the already-wounded Tough model) and plain wounds on the owner's picks.
    #[test]
    fn a_damage_spell_opens_and_honours_wound_alloc_for_plain_and_deadly() {
        let board = |rules: &[&str]| {
            let (mut st, mut statics) = bolt_board(2, rules, 2);
            (statics[2].wounds_max, statics[2].ctx.tough) = (vec![3, 3], 3);
            let mut list = st.profiles.list.clone();
            list[2].wounds_max = vec![3, 3];
            st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
            st.wounds[2] = vec![3, 3];
            st.kits[2] = Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 3 }, Kit { weapons: vec![2], equipment: 0, wounds_max: 3 }]);
            (st, statics)
        };
        let id = "wound_alloc:a:b:cast:0";
        let run = |rules: &[&str], choice: Option<&str>| {
            let (st, statics) = board(rules);
            let mut t = vec![Begin, intent(HOLD, None), Input::Cast(test_bolt())];
            t.extend(choice.map(|o| Input::Choice { id: id.into(), option: o.into() }));
            for g in [vec![6u8], vec![1, 1], vec![6]] {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { faces, .. } => {
                        assert_eq!(faces, g.len());
                        t.push(Faces(g));
                    }
                    other => return (other, st),
                }
            }
            (step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true), st)
        };
        // Deadly(2): unanswered ask opens NeedChoice after the saves, naming slot:0 and slot:1 for owner "b".
        let (ask, _) = run(&["Deadly(2)"], Some(""));
        assert!(matches!(ask, ActStep::NeedChoice { ref id, ref options, ref owner, .. } if id == "wound_alloc:a:b:cast:0" && options == &["slot:0", "slot:1"] && owner == "b"), "{ask:?}");
        // Deadly(2) auto (no choice) kills slot 0; answered "slot:1,slot:0" puts wound 1 on slot 1 (2/3) and FORCES wound 2 onto slot 1 -> slot 0 stands untouched.
        let (ActStep::Done { state: auto_st, .. }, start) = run(&["Deadly(2)"], None) else { panic!("auto") };
        assert_eq!(auto_st.positions[2], vec![start.positions[2][1]], "auto kills lead slot 0");
        let (ActStep::Done { state: picked_st, lines, .. }, _) = run(&["Deadly(2)"], Some("slot:1,slot:0")) else { panic!("picked") };
        assert_eq!((&picked_st.positions[2], &picked_st.wounds[2]), (&vec![start.positions[2][0]], &vec![3]), "picked kills slot 1, slot 0 untouched");
        assert!(lines.iter().any(|l| l.text == "Deadly(2): 2 unsaved \u{00d7}2, no carry-over \u{2192} 3 wounds dealt (Test Bolt)"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text.starts_with("Deadly(2): 1 wound goes to the already-wounded Tough model first")), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "b: the owner allocates 2 wounds"), "the forced wound spends its pick: {lines:?}");

        // Plain spell (non-Deadly): "slot:1,slot:1" wounds slot 1 (leaving slot 0 at 3, slot 1 at 1) instead of automatic slot 0.
        let (ActStep::Done { state: plain_picked, lines: plain_lines, .. }, _) = run(&[], Some("slot:1,slot:1")) else { panic!("plain picked") };
        assert_eq!(plain_picked.wounds[2], vec![3, 1], "plain spell honours owner wound_alloc picks");
        assert!(plain_lines.iter().any(|l| l.text == "b: the owner allocates 2 wounds"), "{plain_lines:?}");
    }

    // ---- CC-7a: trigger roll (Surge, on-6 AP batch first, Hazardous to host), caster / unit death ----

    /// CC-7a: the trigger roll (`spell_attack`, `hits x 6+`, caster owner) drives Surge (+1 hit per 6) and on-6 AP (the upgraded
    /// batch saves FIRST with its line before the normal batch, then one shared Regeneration / Resistance landing).
    /// Planted fault: on-6 AP dropped -> Batch 1 saves at 4+ instead of 6+ and blocks the 5s -> RED.
    #[test]
    fn spell_trigger_roll_handles_surge_and_on6_ap_batch_first() {
        // (1) Surge: 4 printed hits, trigger [6, 6, 3, 1] -> 6 hits saved at 4+.
        let (st, statics) = bolt_board(4, &["Surge"], 6);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 6, 3, 1], vec![4, 4, 4, 4, 1, 1]]);
        let ActStep::Done { state, .. } = done else { panic!("surge: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_attack|4x6+|Mystic", "spell_defense|6x4+|Foe"]);
        assert_eq!(state.alive[2], 4, "4 + 2 surge hits, 4 blocked -> 2 models lost");

        // (2) On-6 AP batch first (Crack = AP(+2) on 6s) on AP(1) vs Defense 3+:
        // 4 hits, trigger [6, 2, 6, 4] -> 2 upgraded hits save FIRST at 6+ (Def 3+, AP 3), then 2 plain at 4+ (Def 3+, AP 1).
        // Faces [5, 5] fail 6+ (2 wounds), [4, 4] block 4+ (0 wounds). Dropping on-6 AP makes [5, 5] save at 4+ -> 0 wounds.
        let (st, mut statics) = bolt_board(4, &["AP(1)", "Crack"], 6);
        statics[2].ctx.defense = 3;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 2, 6, 4], vec![5, 5], vec![4, 4]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("crack: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_attack|4x6+|Mystic", "spell_defense|2x6+|Foe", "spell_defense|2x4+|Foe"]);
        assert_eq!(state.alive[2], 4, "both on-6 hits penetrate 5s at 6+, normal batch blocked on 4+");
        let on6_at = lines.iter().position(|l| l.text == "Test Bolt: 2 hits on a 6 \u{2192} AP(+2)").expect("on-6 AP line");
        let hi_save_at = lines.iter().position(|l| l.text == "Foe saves on 6+ (Def 3+, AP 3)").expect("on-6 save line");
        let lo_save_at = lines.iter().position(|l| l.text == "Foe saves on 4+ (Def 3+, AP 1)").expect("plain save line");
        assert!(on6_at < hi_save_at && hi_save_at < lo_save_at, "on-6 AP line -> on-6 batch -> plain batch: {lines:?}");

        // (3) Surge + Crack vs Resistance (2+ vs spells): 3 hits, trigger [6, 3, 2] -> 4 total hits, 1 upgraded (6+) + 3 plain (4+),
        // 1 unsaved from Batch 1 + 1 unsaved from Batch 2 -> ONE shared 2-die Resistance roll at 2+.
        let (st, mut statics) = bolt_board(3, &["AP(1)", "Surge", "Crack"], 6);
        statics[2].ctx.defense = 3;
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 6;
        statics[2].ctx.regen_target_spell = 2;
        statics[2].ctx.regen_named = false;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 3, 2], vec![5], vec![4, 4, 1], vec![2, 1]]);
        let ActStep::Done { state, .. } = done else { panic!("surge+crack+res: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_attack|3x6+|Mystic", "spell_defense|1x6+|Foe", "spell_defense|3x4+|Foe", "spell_attack|2x2+|Foe"]);
        assert_eq!(state.alive[2], 5, "2 unsaved combined -> 1 ignored by Resistance -> 1 model lost");
    }

    /// CC-7a (wipe case + multi-cast skip): a Hazardous spell's trigger 1s wound the caster's host (no save, no regen),
    /// emit the host's wound/destroyed lines + landings and the Hazardous trigger line BEFORE target morale; when the host
    /// (with no living joined hero) is wiped, any later planned cast still spends its tokens and skips silently, and the
    /// activation ends there with NO volley.
    #[test]
    fn hazardous_spell_wounds_host_and_wipe_ends_the_activation() {
        let (mut st, mut statics) = bolt_board(4, &["Hazardous"], 6);
        (statics[0].model_count, statics[0].wounds_max) = (2, vec![1, 1]);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 2, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.3 * INCHES_TO_METERS]];
        (st.wounds[0], st.alive[0], st.casts[0]) = (vec![1, 1], 2, 2);
        Rc::make_mut(&mut st.radii)[0] = vec![0.63 * INCHES_TO_METERS; 2];
        st.kits[0] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 1 }; 2]);
        // Two planned casts (distinct spells from EPOCH_179) by Mystic + Hold volley at Foe: cast 0's Hazardous trigger [1, 4, 1, 5] wipes Mystic (2 wounds).
        // Cast 1 must still spend its token and skip silently; the Rifle volley must NEVER fire.
        let mut bolt2 = statics[0].spells[0].clone();
        bolt2.name = "Test Bolt 2".into();
        statics[0].spells.push(bolt2);
        let mut t = vec![
            Begin, intent(HOLD, Some("b")),
            Input::Cast(test_bolt()),
            Input::Cast(CastInput { seq: 1, spell: "Test Bolt 2".into(), ..test_bolt() }),
        ];
        let mut asked = Vec::new();
        for g in [vec![6u8], vec![1, 4, 1, 5], vec![6, 3, 2, 1], vec![5]] {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len(), "{kind}");
                    asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state, lines, landings, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("expected Done") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_attack|4x6+|Mystic", "spell_defense|4x6+|Foe", "spell_morale|1x4+|Foe"], "Hazardous AP(4) saves on 6 only; wiped host skips cast 1 and volley");
        assert_eq!((state.alive[0], state.casts[0], state.alive[2], state.shaken[2]), (0, 0, 3, false), "both tokens spent, host wiped, foe took 3 and passed morale");
        let host_dead = landings.iter().filter(|l| l.unit == 0).flat_map(|l| l.models.iter().filter(|m| m.dead).map(|m| m.slot)).collect::<Vec<_>>();
        assert_eq!(host_dead.len(), 2, "both host models landed dead");
        let haz_at = lines.iter().position(|l| l.text == "Test Bolt: 2 trigger rolls of 1 \u{2014} Mystic takes 2 wounds").expect("Hazardous line");
        let host_wipe_at = lines.iter().position(|l| l.text == "Mystic destroyed").expect("host destroyed line");
        let morale_at = lines.iter().position(|l| l.text == "Foe passes morale").expect("foe morale line");
        assert!(host_wipe_at < haz_at && haz_at < morale_at, "host wounds/destroyed -> Hazardous line -> foe morale: {lines:?}");
    }

    /// CC-7a (hero-alive cases):
    /// (1) Joined hero casts a Hazardous spell: wounds go to the HOST first (heroes last), killing the 1-wound host while the
    ///     Tough(3) hero survives (with spill onto the hero on a second 1); the activation GOES ON and the hero fires its volley.
    /// (2) Dangerous terrain kills the host before casts while the joined hero lives: logs the hero-lives line, skips the dead
    ///     host's cast (tokens still spent), runs the living hero's cast, and goes on to the volley.
    #[test]
    fn hazardous_wounds_go_to_host_and_living_joined_hero_goes_on() {
        // (1) Joined hero "ah" (Tough 3, Rifle 24" A1) casts Hazardous spell -> 2 trigger 1s kill host "a" (1W) and spill 1W onto "ah" (2/3W).
        let (mut st, mut statics) = bolt_board(2, &["Hazardous"], 6);
        statics[0].name = "Host".into();
        statics[0].spells.clear();
        statics[1] = UnitStatic {
            name: "Hero".into(), model_count: 1, wounds_max: vec![3], is_caster: true,
            ctx: crate::unit::Ctx { defense: 4, quality: 4, tough: 3, modifier_sum: true, ..Default::default() },
            shoot: vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }],
            spells: vec![crate::rules::Spell { name: "Test Bolt".into(), effect_kind: "damage".into(), effect_hits: 2, weapon_rules: vec!["Hazardous".into()], threshold: 1, range_in: 12.0, ..Default::default() }],
            ..Default::default()
        };
        let mut list = st.profiles.list.clone();
        list[1].wounds_max = vec![3];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        st.positions[1] = vec![[0.0, 0.0, 1.3 * INCHES_TO_METERS]];
        (st.wounds[1], st.alive[1], st.casts) = (vec![3], 1, vec![0, 1, 0, 0]);
        Rc::make_mut(&mut st.radii)[1] = vec![0.63 * INCHES_TO_METERS];
        st.kits[1] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }]);
        let hero_seams = Seams { hero_attach: true, ..seams() };
        let hero_cast = CastInput { caster: "ah".into(), ..test_bolt() };
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Cast(hero_cast.clone())];
        let mut asked = Vec::new();
        for g in [vec![6u8], vec![1, 1], vec![6, 6], vec![1]] {
            match step_activation(&statics, &st, "a", &Terrain::default(), hero_seams, &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len(), "{kind}");
                    asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), hero_seams, &t, true) else { panic!("expected Done") };
        assert_eq!(asked, ["cast|1x2+|Hero", "spell_attack|2x6+|Hero", "spell_defense|2x6+|Foe", "attack|1x4+|Hero"], "host dies to Hazardous, hero lives and fires its volley");
        assert_eq!((state.alive[0], state.alive[1], state.wounds[1][0]), (0, 1, 2), "wound 1 kills host, wound 2 spills onto hero");
        assert!(lines.iter().any(|l| l.text == "Test Bolt: 2 trigger rolls of 1 \u{2014} Host takes 2 wounds"), "{lines:?}");

        // (2) Dangerous terrain kills the host before casts while joined hero lives: logs hero-lives line, skips host's cast (token spent), hero casts & shoots.
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let mut st2 = st.clone();
        let mut statics2 = statics.clone();
        statics2[0].spells = vec![crate::rules::Spell { name: "Test Bolt".into(), effect_kind: "damage".into(), effect_hits: 2, weapon_rules: vec![], threshold: 1, range_in: 12.0, ..Default::default() }];
        statics2[1].spells[0].weapon_rules.clear();
        st2.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0]];
        st2.positions[1] = vec![[1.0 * INCHES_TO_METERS, 0.0, 0.0]]; // outside dangerous tile
        st2.casts = vec![1, 1, 0, 0];
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let mut t2 = vec![
            Begin, intent(HOLD, Some("b")),
            Input::Cast(CastInput { seq: 0, caster: "a".into(), ..test_bolt() }),
            Input::Cast(CastInput { seq: 1, caster: "ah".into(), ..test_bolt() }),
        ];
        let mut asked2 = Vec::new();
        let dang_seams = Seams { dangerous_end_morale: true, ..hero_seams };
        // Dangerous roll [1, 6, 6, 6] (1 Host + 3 Hero Tough) -> 1 wound kills Host -> hero lives line -> Host cast 0 skipped (token spent) -> Hero cast 1 rolls -> saves -> Hero volley.
        for g in [vec![1u8, 6, 6, 6], vec![6], vec![6, 6], vec![1]] {
            match step_activation(&statics2, &st2, "a", &board, dang_seams, &t2, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len(), "{kind}");
                    asked2.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t2.push(Faces(g));
                }
                other => panic!("dangerous hero-alive: expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state: s2, lines: l2, .. } = step_activation(&statics2, &st2, "a", &board, dang_seams, &t2, true) else { panic!("expected Done") };
        assert_eq!(asked2, ["dangerous|4x6+|Host", "cast|1x2+|Hero", "spell_defense|2x4+|Foe", "attack|1x4+|Hero"]);
        assert_eq!((s2.alive[0], s2.alive[1], s2.casts[0], s2.casts[1]), (0, 1, 0, 0), "host dead (cast 0 token still spent), hero alive");
        assert!(l2.iter().any(|l| l.text == "Host is destroyed but its joined hero lives - the unit is not destroyed and goes on"), "{l2:?}");
    }

    // ---- CC-7b: Blast fan-out with target_kind, bane window, applied facets line ----

    /// CC-7b: Blast(X) fan-out replays the hitting Blast cases of `golden_shoot_volley.json` (seeds 0, 17, 49) as a Blast(3)
    /// spell, caps by `combined_alive` (including a joined hero) for `"unit"` targets, and suppresses fan-out (`1`) for
    /// `"model"` targets. Planted fault: fanning out on a `"model"` target asks 6 saves instead of 2 -> RED.
    #[test]
    fn blast_spell_replays_golden_shoot_blast_and_respects_model_target_kind() {
        let golden: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(format!("{}/../../test/fixtures/one_core/golden_shoot_volley.json", env!("CARGO_MANIFEST_DIR"))).expect("shoot volley golden")).unwrap();
        let mut replayed = 0;
        for case in golden["cases"].as_array().unwrap().iter().filter(|c| c["scenario"] == "blast") {
            let lines: Vec<&str> = case["lines"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect();
            let Some(def_line) = lines.iter().find(|l| l.starts_with("COMBAT|AI (Def) defends: ")) else { continue };
            let save_faces: Vec<u8> = def_line.split(':').nth(1).unwrap().split('\u{2192}').next().unwrap().split_whitespace().map(|x| x.parse().unwrap()).collect();
            let base_hits = (save_faces.len() / 3) as i64;
            let (st, mut statics) = bolt_board(base_hits, &["Blast(3)"], 10);
            statics[0].spells[0].target_kind = "unit".into();
            statics[2].name = "Def".into();
            let pre199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1, ..seams() };
            let (done, asked) = replay_at(&statics, &st, test_bolt(), &[vec![6], save_faces.clone()], pre199);
            let ActStep::Done { state, lines: got_lines, .. } = done else { panic!("seed {}: {done:?}", case["seed"]) };
            assert_eq!(asked, ["cast|1x2+|Mystic".into(), format!("spell_defense|{}x4+|Def", save_faces.len())]);
            let ours: Vec<String> = got_lines.iter().skip(2).map(|l| format!("COMBAT|{}", l.text)).collect();
            let save_at = lines.iter().position(|l| *l == "COMBAT|Def saves on 4+").unwrap();
            let want: Vec<String> = lines[save_at..].iter().filter(|l| !l.starts_with("COMBAT|AI (")).map(|l| (*l).to_string()).collect();
            assert_eq!(ours, want, "seed {}: lines", case["seed"]);
            let def_end = &case["final"][1];
            assert_eq!((state.alive[2], state.wounds[2].iter().sum::<i64>(), state.shaken[2]), (def_end["alive"].as_i64().unwrap(), def_end["wounds"].as_i64().unwrap(), def_end["shaken"].as_bool().unwrap()));
            replayed += 1;
        }
        assert_eq!(replayed, 3, "all 3 hitting blast golden cases (seeds 0, 17, 49)");

        // target_kind == "model" on a 6-model target: Blast(3) does NOT fan out (2 hits -> 2 saves, not 6).
        let (st, mut statics) = bolt_board(2, &["Blast(3)"], 6);
        statics[0].spells[0].target_kind = "model".into();
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 1]]);
        let ActStep::Done { state, .. } = done else { panic!("model target: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe"], "model target must not fan out Blast(3)");
        assert_eq!(state.alive[2], 5);

        // target_kind == "unit" caps Blast(3) by combined_alive: 2 host models -> 4 hits; 2 host + 1 joined hero -> 6 hits.
        let (st_two, mut statics_two) = bolt_board(2, &["Blast(3)"], 2);
        statics_two[0].spells[0].target_kind = "unit".into();
        let (_, asked_two) = replay(&statics_two, &st_two, test_bolt(), &[vec![6], vec![4, 4, 4, 4]]);
        assert_eq!(asked_two, ["cast|1x2+|Mystic", "spell_defense|4x4+|Foe"], "2-model unit caps Blast(3) at x2");

        let (mut st_chain, statics_chain) = (st_two, statics_two);
        (st_chain.attached, st_chain.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
        (st_chain.alive[3], st_chain.wounds[3]) = (1, vec![1]);
        let mut t = vec![Begin, intent(HOLD, None), Input::Cast(test_bolt())];
        let mut asked_chain = Vec::new();
        for g in [vec![6u8], vec![4, 4, 4, 4, 4, 4]] {
            match step_activation(&statics_chain, &st_chain, "a", &Terrain::default(), Seams { hero_attach: true, ..seams() }, &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len());
                    asked_chain.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g));
                }
                other => panic!("chain blast: {other:?}"),
            }
        }
        assert_eq!(asked_chain, ["cast|1x2+|Mystic", "spell_defense|6x4+|Foe"], "combined_alive 2+1 caps Blast(3) at x3");
    }

    /// CC-7b: Bane, Lacerate, widened bane windows (Obliterate, Reap, Fragment, Decimate) and Shred resolve through
    /// `resolve_spell_hits_with_tray` with the table's re-roll dice (`spell_defense`), log lines, and Regeneration bypass rules.
    #[test]
    fn spell_bane_window_and_shred_resolve_on_tray() {
        // (1) Bane: unmodified 6 re-rolls as `spell_defense`, says Bane line, bypasses named Regeneration.
        let (st, mut statics) = bolt_board(3, &["Bane"], 6);
        (statics[2].ctx.regeneration, statics[2].ctx.regen_target, statics[2].ctx.regen_target_spell, statics[2].ctx.regen_named) = (true, 5, 5, true);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 4, 2], vec![2]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("bane: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|3x4+|Foe", "spell_defense|1x4+|Foe"], "Bane re-rolls 6 and skips named Regeneration");
        assert_eq!(state.alive[2], 4);
        assert!(lines.iter().any(|l| l.text == "Bane: Foe re-rolls 1 unmodified Defense 6"), "{lines:?}");

        // (2) Lacerate: unmodified 6 re-rolls with Lacerate line, does NOT bypass named Regeneration (A1).
        let (st, mut statics) = bolt_board(2, &["Lacerate"], 6);
        (statics[2].ctx.regeneration, statics[2].ctx.regen_target, statics[2].ctx.regen_target_spell, statics[2].ctx.regen_named) = (true, 5, 5, true);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 4], vec![2], vec![5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("lacerate: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_defense|1x4+|Foe", "spell_attack|1x5+|Foe"]);
        assert_eq!(state.alive[2], 6, "Regeneration ignores the 1 wound on a 5");
        assert!(lines.iter().any(|l| l.text == "Lacerate: Foe re-rolls 1 unmodified Defense 6"), "{lines:?}");

        // (3) Obliterate vs Tough(3)+ (named Regeneration): 4+ window at 199 re-rolls 6, 5 and 4, bypasses Regeneration, says applied-facets line.
        let (mut st, mut statics) = bolt_board(4, &["Obliterate"], 3);
        (statics[2].wounds_max, statics[2].ctx.tough) = (vec![3; 3], 3);
        (statics[2].ctx.regeneration, statics[2].ctx.regen_target, statics[2].ctx.regen_target_spell, statics[2].ctx.regen_named) = (true, 5, 5, true);
        let mut list = st.profiles.list.clone();
        list[2].wounds_max = vec![3; 3];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.wounds[2] = vec![3; 3];
        st.kits[2] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }; 3]);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5, 4, 2], vec![1, 1, 5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("obliterate tough3: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x4+|Foe", "spell_defense|3x4+|Foe"]);
        assert_eq!(state.alive[2], 2, "3 unsaved wounds kill 1 Tough(3) model; Regeneration bypassed");
        assert!(lines.iter().any(|l| l.text == "Test Bolt: Obliterate \u{2014} save window 4+ vs Tough(3)+, Regeneration bypassed"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Bane: Foe re-rolls 3 unmodified Defense rolls of 4+"), "{lines:?}");

        // Obliterate vs Tough(1): condition fails -> no Obliterate line and no Bane re-roll.
        let (st1, statics1) = bolt_board(2, &["Obliterate"], 6);
        let (done1, asked1) = replay(&statics1, &st1, test_bolt(), &[vec![6], vec![6, 5]]);
        let ActStep::Done { lines: l1, .. } = done1 else { panic!("obliterate tough1") };
        assert_eq!(asked1, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe"]);
        assert!(!l1.iter().any(|l| l.text.contains("Obliterate")), "{l1:?}");

        // (4) Purge + Reap vs Shaken + Fatigued (Def 3+ -> AP +2 -> 5+, window 5+ re-rolls 6 and 5).
        let (mut st, mut statics) = bolt_board(3, &["Purge", "Reap"], 6);
        statics[2].ctx.defense = 3;
        (st.shaken[2], st.fatigued[2]) = (true, true);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5, 4], vec![1, 1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("purge+reap: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|3x5+|Foe", "spell_defense|2x5+|Foe"]);
        assert_eq!(state.alive[2], 3, "all 3 unsaved (4 failed 5+, 6 and 5 re-rolled to 1s); already shaken draws no morale die");
        assert!(lines.iter().any(|l| l.text == "Test Bolt: Purge +2 AP vs Shaken + Fatigued, Reap \u{2014} save window 4+ vs Shaken + Fatigued"), "{lines:?}");

        // (5) Fragment vs Defense 5+ (re-rolls successful 6 and 5 at 4+ window); Def 4+ triggers too at 199.
        let (st, mut statics) = bolt_board(3, &["Fragment"], 6);
        statics[2].ctx.defense = 5;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5, 4], vec![1, 6]]);
        let ActStep::Done { lines, .. } = done else { panic!("fragment def5: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|3x5+|Foe", "spell_defense|2x5+|Foe"]);
        assert!(lines.iter().any(|l| l.text == "Test Bolt: Fragment \u{2014} save window 4+ vs Defense 4+"), "{lines:?}");

        // (6) Decimate: above half -> re-rolls 6s + line; at half (3/6) -> silent, no re-roll.
        let (st, statics) = bolt_board(2, &["Decimate"], 6);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 4], vec![1]]);
        let ActStep::Done { lines, .. } = done else { panic!("decimate above: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe", "spell_defense|1x4+|Foe"]);
        assert!(lines.iter().any(|l| l.text == "Test Bolt: Decimate \u{2014} Bane vs a target above half"), "{lines:?}");

        let (mut st_half, statics_half) = bolt_board(2, &["Decimate"], 6);
        (st_half.alive[2], st_half.wounds[2]) = (3, vec![1; 3]);
        st_half.positions[2].truncate(3);
        let (done_h, asked_h) = replay(&statics_half, &st_half, test_bolt(), &[vec![6], vec![6, 4]]);
        let ActStep::Done { lines: lh, .. } = done_h else { panic!("decimate half") };
        assert_eq!(asked_h, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe"]);
        assert!(!lh.iter().any(|l| l.text.contains("Decimate")), "{lh:?}");

        // (7) Shred: unmodified Defense 1 adds +1 wound and says the Shred line.
        let (st, statics) = bolt_board(2, &["Shred"], 6);
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("shred: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe"]);
        assert_eq!(state.alive[2], 4, "1 unsaved + 1 Shred extra wound = 2 wounds");
        assert!(lines.iter().any(|l| l.text == "Shred: 1 Defense roll of 1 \u{2192} +1 wound"), "{lines:?}");
    }

    /// CC-7b: applied-facets lines and conditional AP (`effective_ap`) match the table's old spell-damage resolver, deleted with
    /// one-core-cast D5 (Destructive above/at
    /// half, Fracture, Shatter, Puncture, Disintegrate, Tear).
    #[test]
    fn spell_applied_facets_line_and_conditional_ap_match_table() {
        // Destructive above half -> +1 AP (4+ -> 5+); at half -> not applied (4+).
        let (st, statics) = bolt_board(2, &["Destructive"], 6);
        let (ActStep::Done { lines, .. }, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 4]]) else { panic!("destructive above") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x5+|Foe"]);
        assert!(lines.iter().any(|l| l.text == "Test Bolt: Destructive +1 AP (above half)"), "{lines:?}");

        let (mut st_h, statics_h) = bolt_board(2, &["Destructive"], 6);
        (st_h.alive[2], st_h.wounds[2]) = (3, vec![1; 3]);
        st_h.positions[2].truncate(3);
        let (ActStep::Done { lines: lh, .. }, asked_h) = replay(&statics_h, &st_h, test_bolt(), &[vec![6], vec![4, 4]]) else { panic!("destructive half") };
        assert_eq!(asked_h, ["cast|1x2+|Mystic", "spell_defense|2x4+|Foe"]);
        assert!(lh.iter().any(|l| l.text == "Test Bolt: Destructive not applied (target at or below half)"), "{lh:?}");

        // Fracture (v36: sixes get AP(+2)) & Shatter (v36: sixes get AP(+3)) say their applied-facets line BEFORE trigger roll.
        let (st_f, statics_f) = bolt_board(2, &["Fracture"], 6);
        let (ActStep::Done { lines: lf, .. }, asked_f) = replay(&statics_f, &st_f, test_bolt(), &[vec![6], vec![6, 2], vec![5], vec![4]]) else { panic!("fracture") };
        assert_eq!(asked_f, ["cast|1x2+|Mystic", "spell_attack|2x6+|Mystic", "spell_defense|1x6+|Foe", "spell_defense|1x4+|Foe"]);
        assert!(lf.iter().any(|l| l.text == "Test Bolt: Fracture \u{2014} sixes get AP(+2)"), "{lf:?}");

        let (st_s, statics_s) = bolt_board(2, &["Shatter"], 6);
        let (ActStep::Done { lines: ls, .. }, asked_s) = replay(&statics_s, &st_s, test_bolt(), &[vec![6], vec![6, 2], vec![6], vec![4]]) else { panic!("shatter") };
        assert_eq!(asked_s, ["cast|1x2+|Mystic", "spell_attack|2x6+|Mystic", "spell_defense|1x6+|Foe", "spell_defense|1x4+|Foe"]);
        assert!(ls.iter().any(|l| l.text == "Test Bolt: Shatter \u{2014} sixes get AP(+3)"), "{ls:?}");

        // Puncture vs Def 3+ (+2 AP -> 5+); Disintegrate vs Tough(3)+ (+2 AP -> 6+); Tear vs Tough(9)+ (+4 AP -> 6 only, silent).
        let (st_p, mut statics_p) = bolt_board(2, &["Puncture"], 6);
        statics_p[2].ctx.defense = 3;
        let (ActStep::Done { lines: lp, .. }, asked_p) = replay(&statics_p, &st_p, test_bolt(), &[vec![6], vec![5, 5]]) else { panic!("puncture") };
        assert_eq!(asked_p, ["cast|1x2+|Mystic", "spell_defense|2x5+|Foe"]);
        assert!(lp.iter().any(|l| l.text == "Test Bolt: Puncture \u{2014} ignores Regeneration, AP(+2) vs Defense 3 or less"), "{lp:?}");

        let (st_d, mut statics_d) = bolt_board(2, &["Disintegrate"], 6);
        statics_d[2].ctx.tough = 3;
        let (ActStep::Done { lines: ld, .. }, asked_d) = replay(&statics_d, &st_d, test_bolt(), &[vec![6], vec![6, 6]]) else { panic!("disintegrate") };
        assert_eq!(asked_d, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert!(ld.iter().any(|l| l.text == "Test Bolt: Disintegrate \u{2014} ignores Regeneration, AP(+2) vs Tough(3)+"), "{ld:?}");

        let (st_t, mut statics_t) = bolt_board(2, &["Tear"], 1);
        statics_t[2].ctx.tough = 9;
        let (ActStep::Done { lines: lt, .. }, asked_t) = replay(&statics_t, &st_t, test_bolt(), &[vec![6], vec![6, 6]]) else { panic!("tear") };
        assert_eq!(asked_t, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert!(lt.iter().any(|l| l.text == "Foe saves on 6 only (Def 4+, AP 4 \u{2014} a natural 6 always saves)"), "{lt:?}");

        // Direct pub(crate) smoke on spell::effective_ap and spell::bane_window.
        let f_ob = crate::spell::spell_facets(&["Obliterate".into(), "Purge".into()], crate::acts::CURRENT_RULES_EPOCH);
        let d_ctx = crate::unit::Ctx { defense: 4, tough: 3, shaken_or_fatigued: true, ..Default::default() };
        assert_eq!(crate::spell::effective_ap(&f_ob, &d_ctx), 2);
        assert_eq!(crate::spell::bane_window(&f_ob, &d_ctx), (true, 4));
    }

    // ---- CC-8b: modifier / grant effects through PlainBuff, granted reach, effect-less spells, CC-6a hazard 2 ----

    /// CC-8b: all 26 cases of CC-2's golden (`golden_cast_effects.json`: `buff_self`, `debuff_foe`, `fizzle`,
    /// `boost_interference`, `casting_once`) replay end-to-end through `step_activation`: exact rolls, exact core lines,
    /// and exact resulting `LiveMod` records on Mystic and Foe (table landing lines stay on the table, CC-12a).
    #[test]
    fn cc8b_the_effects_cases_of_the_cc2_golden_replay_roll_for_roll_and_mod_for_mod() {
        use crate::rules::{Spell, SpellModifier};
        let golden: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(format!("{}/../../test/fixtures/one_core/golden_cast_effects.json", env!("CARGO_MANIFEST_DIR"))).expect("the CC-2 golden")).unwrap();
        let text = |v: &serde_json::Value| v.as_str().unwrap().to_string();
        let fmt_mod = |r: &LiveMod| format!("{}|hit {}|def {}|cast {}|morale {}|grants {}|{}", r.name, r.hit_mod, r.def_mod, r.casting_mod, r.morale_mod, r.grants_rule, if r.once { "once" } else { "round" });
        let is_table_line = |l: &str| {
            l.starts_with("COMBAT|AI (")
                || l.contains(" takes effect on ")
                || l.contains(" token placed on ")
                || l.contains(" is ACTIVE: ")
                || l.contains(" is consumed (")
        };
        let mut seen = std::collections::BTreeMap::new();
        for case in golden["cases"].as_array().unwrap() {
            let (name, seed) = (text(&case["scenario"]), case["seed"].as_i64().unwrap());
            let (mut st, mut statics) = die_line();
            let warding = Spell { name: "Warding Chant".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, grants_rule: "Fearless".into(), ..Default::default() };
            let withering = Spell { name: "Withering Gaze".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() };
            statics[0].spells = vec![warding, withering];
            st.casts = vec![6, 0, 0, 1];
            let cast = match name.as_str() {
                "buff_self" => CastInput { spell: "Warding Chant".into(), targets: vec!["a".into()], base: 4, threshold: 1, once: true, ..bolt(0) },
                "debuff_foe" => CastInput { spell: "Withering Gaze".into(), targets: vec!["b".into()], base: 4, threshold: 1, once: false, ..bolt(0) },
                "fizzle" => {
                    (st.alive[2], st.wounds[2], st.positions[2]) = (0, Vec::new(), Vec::new());
                    CastInput { spell: "Warding Chant".into(), targets: vec!["b".into()], base: 4, threshold: 1, once: true, ..bolt(0) }
                }
                "boost_interference" => CastInput { spell: "Warding Chant".into(), targets: vec!["a".into()], base: 4, threshold: 2, boost: 2, boost_sources: vec![("a".into(), 2)], interference: 1, interference_sources: vec![("bh".into(), 1)], once: true, ..bolt(0) },
                "casting_once" => {
                    st.buffs[0] = vec![serde_json::from_value::<crate::io::PlainLedger>(serde_json::json!({"buffs":[{"spell":"Focus","casting_mod":1,"duration":"once"}]})).unwrap()].into_iter().next().map(|l| {
                        let mut tmp = st.clone();
                        crate::io::fold_ledger(&mut tmp, 0, &l, crate::acts::CURRENT_RULES_EPOCH, 1, false, -1);
                        tmp.buffs[0].pop().unwrap()
                    }).into_iter().collect();
                    CastInput { spell: "Warding Chant".into(), targets: vec!["a".into()], base: 4, threshold: 1, once: true, ..bolt(0) }
                }
                other => panic!("unknown scenario {other}"),
            };
            let rolls: Vec<Vec<String>> = case["extra"]["rolls"].as_array().unwrap().iter().map(|r| text(r).split('|').map(String::from).collect()).collect();
            let groups: Vec<Vec<u8>> = rolls.iter().map(|r| r[4].split(',').map(|f| f.parse().unwrap()).collect()).collect();
            let want_rolls: Vec<String> = rolls.iter().map(|r| format!("cast|{}|{}", r[2], r[3].trim_start_matches("AI (").trim_end_matches(')'))).collect();
            let (done, asked) = replay(&statics, &st, cast, &groups);
            let ActStep::Done { state, lines, .. } = done else { panic!("{name} {seed}: expected Done, got {done:?}") };
            assert_eq!(asked, want_rolls, "{name} {seed}: rolls");
            let ours: Vec<String> = lines.iter().map(|l| format!("COMBAT|{}", l.text)).collect();
            let want: Vec<String> = case["lines"].as_array().unwrap().iter().map(text).filter(|l| !is_table_line(l)).collect();
            assert_eq!(ours, cast_golden_lines(want), "{name} {seed}: lines");
            let mods_arr = case["extra"]["mods"].as_array().unwrap();
            let want_a: Vec<String> = mods_arr[0][1].as_array().unwrap().iter().map(text).collect();
            let want_b: Vec<String> = mods_arr[1][1].as_array().unwrap().iter().map(text).collect();
            let got_a: Vec<String> = state.buffs[0].iter().map(fmt_mod).collect();
            let got_b: Vec<String> = state.buffs[2].iter().map(fmt_mod).collect();
            assert_eq!((got_a, got_b), (want_a, want_b), "{name} {seed}: LiveMods");
            *seen.entry(name).or_insert(0) += 1;
        }
        assert_eq!(seen.values().copied().collect::<Vec<_>>(), [6, 6, 6, 6, 2], "all 26 golden_cast_effects cases: {seen:?}");
    }

    /// The tray path's spell tokens left, `[off: cast + volley, off: plain volley, on: cast + volley, on: plain volley]`,
    /// for a caster holding 4 tokens: a planned Ward cast (costs 1) and a "Big Bolt" damage spell the legacy volley rider
    /// could still buy (cost 1, in range), at `rules_epoch`. "off"/"on" is `seam_cast`.
    fn rider_tokens(rules_epoch: u32) -> [i64; 4] {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 6);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        statics[0].spells = vec![
            Spell { name: "Ward".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, def_mod: 1.0, ..Default::default() }, ..Default::default() },
            Spell { name: "Big Bolt".into(), effect_kind: "damage".into(), effect_hits: 3, weapon_rules: vec![], threshold: 1, range_in: 24.0, target_count: 1, ..Default::default() },
        ];
        st.casts[0] = 4; // spare tokens: the planned cast costs 1, the volley's rider could still buy "Big Bolt"
        let ward = CastInput { spell: "Ward".into(), targets: vec!["a".into()], base: 2, threshold: 1, ..bolt(0) };
        let tokens_after = |on: bool, t: Vec<Input>| {
            let s = Seams { cast: on, rules_epoch, ..seams() };
            let ActStep::Done { state, .. } = finish_with(&statics, &st, s, t) else { panic!("seam_cast {on}: the activation ends") };
            state.casts[0]
        };
        let with_cast = vec![Begin, intent(HOLD, Some("b")), Input::Cast(ward.clone())];
        let plain = vec![Begin, intent(HOLD, Some("b"))];
        [
            tokens_after(false, with_cast.clone()), tokens_after(false, plain.clone()),
            tokens_after(true, with_cast), tokens_after(true, plain),
        ]
    }

    /// `EPOCH_93_DANGER_RULES_RIDER` (found by the CAST-O7 probe): with `seam_cast` OFF (every shipped header) the volley's legacy spell
    /// rider (sim.rs `resolve`, the `!seams.cast` branch) spent tokens on the tray path too: a caster with SPARE tokens and
    /// an affordable damage spell in range paid for a cast it never makes, on top of the tokens its planned casts paid. The
    /// table has no rider (its casts are the planned ones, paid at plan time), so the shadow read `casts` core 0 vs table 2.
    /// From 93 the off side keeps the table's 3 and 4. RED: the gate removed -> the 93 row reads `[2, 3, 3, 2]`.
    #[test]
    fn rider_off_93_the_volleys_spell_rider_spends_no_token_on_the_tray_path() {
        // The ON side is untouched (its plain volley reads 2 because the core's own cast sub-phase fires when no tray cast
        // is offered, the seam's intended self-play meaning): only the OFF side moves, to the table's numbers.
        assert_eq!(rider_tokens(crate::acts::EPOCH_93_DANGER_RULES_RIDER), [3, 4, 3, 2], "[off cast+volley, off plain, on cast+volley, on plain]");
    }

    /// Below 93 the rider stays byte-identical: the OFF side pays 1 more token than the table (the old reading).
    #[test]
    fn rider_off_93_below_93_the_legacy_rider_still_spends_a_token() {
        assert_eq!(rider_tokens(crate::acts::EPOCH_93_DANGER_RULES_RIDER - 1), [2, 3, 3, 2], "[off cast+volley, off plain, on cast+volley, on plain]");
    }

    #[test]
    fn a_shot_after_the_exit_is_an_advance_and_no_hold_from_199() {
        let (st, mut statics) = bolt_board(0, &[], 6);
        let hold_ap = crate::unit::CondAp { ap_bonus: 1, condition: "always".into(), gate: "hold_or_charge".into(), ..Default::default() };
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, cond_ap: vec![hold_ap], ..Default::default() }];
        statics[0].ctx.quality = 4;
        // The Defense target of one hit: a Hold-only AP(+1) raises it by one.
        let save = |exited: bool, seams: Seams| {
            let mut t = vec![Begin];
            if exited { t.push(Input::Exited); }
            t.extend([intent(HOLD, Some("b")), Faces(vec![6])]);
            let ActStep::NeedRoll { kind: "defense", target, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true)
                else { panic!("expected the save") };
            target
        };
        assert_eq!(save(true, seams()), save(false, seams()) - 1, "no Hold bonus after the exit");
        assert_eq!(save(true, Seams { rules_epoch: 198, ..seams() }), save(false, Seams { rules_epoch: 198, ..seams() }), "198 replays");
    }

    #[test]
    fn shooting_hit_records_change_the_die_and_name_the_source() {
        // 3.6.1 GFF Shadow Leagues, Rebel Guerrillas, AoFS High Elves and Outskirt Raiders.
        let mut missing = vec![];
        for (name, bearer, delta, scope, markers, need) in [
            ("Dark Mist", 0, -1, "", 0, 5),
            ("Deep Meditation", 0, 1, "shooting", 0, 3),
            ("Eagle-Eyed Focus", 2, 1, "shooting", 0, 3),
            ("Vengeance", 2, 0, "", 2, 2),
        ] {
            let (mut st, mut statics) = bolt_board(0, &[], 6);
            statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
            statics[0].ctx.quality = 4;
            if markers > 0 {
                st.vengeance_markers[2] = markers;
            } else {
                st.buffs[bearer].push(crate::mods::LiveMod {
                    hit_mod: delta, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
                    move_mod: 0, range_in: 0, grants_rule: "".into(), scope: scope.into(),
                    model: false, attackers: bearer == 2, once: true, game: false, name: name.into(),
                });
            }
            let mut t = vec![Begin, intent(HOLD, Some("b"))];
            let step = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
            let ActStep::NeedRoll { kind, target, count, .. } = step(&t) else { panic!("{name}: expected attack") };
            assert_eq!((kind, target, count), ("attack", need, 1), "{name}");
            t.push(Faces(vec![need as u8]));
            assert!(matches!(step(&t), ActStep::NeedRoll { kind: "defense", count: 1, .. }), "{name} on {need}");
            t.push(Faces(vec![6]));
            let ActStep::Done { state, lines, .. } = step(&t) else { panic!("{name}: expected done") };
            assert!(state.buffs[bearer].is_empty(), "{name} spent");
            assert_eq!(state.vengeance_markers[2], markers);
            let note = format!("To-hit vs Foe: {name} {:+} → hits on {need}+", delta + markers);
            if lines.iter().filter(|l| l.text.contains(&note)).count() != 1 {
                missing.push((need, note, lines));
            }
        }
        assert!(missing.is_empty(), "{missing:#?}");
    }

    /// CC-8b: a debuff placed by a cast is read by the SAME activation's volley, and obeys `scope` (a melee-scoped debuff
    /// stays out of the shooting volley and stays unspent; an attackers-beneficiary hit buff improves the volley's to-hit).
    /// Planted fault: dropping `scope` makes the melee-scoped debuff fire on shooting (5+ instead of 4+) and spend -> RED.
    #[test]
    fn cc8b_a_debuff_is_read_by_the_same_activations_volley_and_obeys_scope() {
        use crate::rules::{Spell, SpellModifier};
        let (st, mut statics) = bolt_board(0, &[], 6);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        statics[0].spells = vec![
            Spell { name: "Withering".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() },
            Spell { name: "Crippling".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, scope: "melee".into(), modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() },
            Spell { name: "Marked".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), beneficiary: "attackers".into(), modifier: SpellModifier { present: true, hit_mod: 1.0, ..Default::default() }, ..Default::default() },
        ];
        let run_cast_shoot = |spell_name: &str, once: bool, groups: &[Vec<u8>]| {
            let cast = CastInput { spell: spell_name.into(), base: 2, threshold: 1, once, ..bolt(0) };
            let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Cast(cast)];
            let mut asked = Vec::new();
            for g in groups {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                        assert_eq!(faces, g.len(), "{spell_name} {kind}");
                        asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                        t.push(Faces(g.clone()));
                    }
                    other => panic!("{spell_name}: expected NeedRoll, got {other:?}"),
                }
            }
            (step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true), asked)
        };
        // (1) Shooting-scoped def_mod -1 (once): Foe saves on 5+ (4 fails -> 1 dead) and the once-debuff is spent.
        let (done, asked) = run_cast_shoot("Withering", true, &[vec![6], vec![4], vec![4]]);
        let ActStep::Done { state, .. } = done else { panic!("Withering: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "attack|1x4+|Mystic", "defense|1x5+|Foe"]);
        assert_eq!((state.alive[2], state.buffs[2].len()), (5, 0), "5+ fails on 4 and once-debuff is spent");
        // (2) Melee-scoped def_mod -1 (once): stays out of shooting -> Foe saves on 4+ (4 passes -> 0 dead) and debuff persists.
        let (done, asked) = run_cast_shoot("Crippling", true, &[vec![6], vec![4], vec![4]]);
        let ActStep::Done { state, .. } = done else { panic!("Crippling: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "attack|1x4+|Mystic", "defense|1x4+|Foe"]);
        assert_eq!(state.alive[2], 6, "melee-scoped debuff must not degrade shooting save");
        assert_eq!(state.buffs[2].len(), 1, "melee-scoped debuff must stay unspent after shooting");
        assert_eq!(&*state.buffs[2][0].scope, "melee");
        // (3) Attackers-beneficiary hit_mod +1 (shooting, once): Mystic hits on 3+ and spends the mark.
        let (done, asked) = run_cast_shoot("Marked", true, &[vec![6], vec![3], vec![6]]);
        let ActStep::Done { state, .. } = done else { panic!("Marked: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "attack|1x3+|Mystic", "defense|1x4+|Foe"]);
        assert!(state.buffs[2].is_empty(), "attackers once-mark spent by the volley");
    }

    /// CAST-O7 (lead ruling O7, 20.11.): a once-grant spell cast in an activation BEFORE its own attack is spent by that same
    /// activation's volley (casting precedes attacking; the table's `_solo_spend_once_mods` does the same). The record is placed
    /// and spent inside one call, so it is in neither the capture nor the end board: the delta must still name it in
    /// `buffs_spent` (name, scope), on the unit that held it, even when that unit changed in nothing else. A once record the
    /// volley does not spend (melee scope), a round record and a record placed by NO cast (the old before/after diff) stay as they
    /// were. RED: `delta_of` reading only before vs after -> every "spent" row below is empty.
    #[test]
    fn cast_o7_a_once_buff_cast_before_the_volley_and_spent_by_it_is_in_the_delta() {
        use crate::rules::{Spell, SpellModifier};
        let (st, mut statics) = bolt_board(0, &[], 6);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        let spell = |name: &str, kind: &str, scope: &str, who: &str, m: SpellModifier| Spell {
            name: name.into(), effect_kind: kind.into(), threshold: 1, target_count: 1, scope: scope.into(), beneficiary: who.into(), modifier: m, ..Default::default()
        };
        let m = |hit: f64, def: f64, cast: f64, range: f64| SpellModifier { present: true, hit_mod: hit, def_mod: def, casting_mod: cast, range_in: range, ..Default::default() };
        statics[0].spells = vec![
            spell("Marked", "debuff", "shooting", "attackers", m(1.0, 0.0, 0.0, 0.0)),
            spell("Withering", "debuff", "shooting", "", m(0.0, -1.0, 0.0, 0.0)),
            spell("Crippling", "debuff", "melee", "", m(0.0, -1.0, 0.0, 0.0)),
            spell("Battle Rune", "buff", "shooting", "", m(0.0, 0.0, 0.0, 6.0)),
            spell("Focus", "buff", "", "", m(0.0, 0.0, 1.0, 0.0)),
            spell("Ward", "buff", "", "", m(0.0, 1.0, 0.0, 0.0)),
        ];
        // `miss`: every attack die fails (the foe's row would not exist without the spent record); otherwise every hit lands.
        let run = |casts: &[(&str, &str, bool)], tokens: i64, miss: bool| {
            let mut st = st.clone();
            st.casts[0] = tokens;
            let mut t = vec![Begin, intent(HOLD, Some("b"))];
            t.extend(casts.iter().enumerate().map(|(i, (name, at, once))| Input::Cast(CastInput { seq: i as i64, spell: (*name).into(), targets: vec![(*at).into()], base: 2, threshold: 1, once: *once, ..bolt(0) })));
            loop {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { kind, faces, .. } => t.push(Faces(vec![if (kind == "attack" && miss) || kind == "defense" { 1 } else { 6 }; faces])),
                    ActStep::Done { state, .. } => return (st.clone(), state),
                    other => panic!("{casts:?}: {other:?}"),
                }
            }
        };
        let spent = |st: &State, after: &State, key: &str| delta_of(st, after).into_iter().find(|d| d.key == key).map(|d| d.buffs_spent);
        let pair = |n: &str, scope: &str| vec![(n.to_string(), scope.to_string())];
        // (1) a debuff on the foe the volley's save reads (def role), and the attackers-side mark its to-hit reads (vs-target role)
        let (before, after) = run(&[("Withering", "b", true)], 1, false);
        assert!(after.buffs[2].is_empty(), "the core spent it (the old behaviour)");
        assert_eq!(spent(&before, &after, "b"), Some(pair("Withering", "shooting")), "defense debuff spent by the volley");
        let (before, after) = run(&[("Marked", "b", true)], 1, true);
        assert_eq!(spent(&before, &after, "b"), Some(pair("Marked", "shooting")), "vs-target mark: the foe changed in nothing else, its row still names the spend");
        // (2) the caster's own buff (range) on itself
        let (before, after) = run(&[("Battle Rune", "a", true)], 1, false);
        assert_eq!(spent(&before, &after, "a"), Some(pair("Battle Rune", "shooting")), "the caster's own once buff");
        // (3) a casting once-record spent by the NEXT cast's roll, not by the volley
        let (before, after) = run(&[("Focus", "a", true), ("Ward", "a", false)], 2, false);
        assert_eq!(spent(&before, &after, "a"), Some(pair("Focus", "")), "Focus is spent by the second cast's die, the round Ward stays");
        assert_eq!(after.buffs[0].len(), 1, "only the round Ward is held at the end");
        // (4) what is NOT spent is not reported: a melee-scoped once record, a round record
        let (before, after) = run(&[("Crippling", "b", true)], 1, false);
        assert_eq!((after.buffs[2].len(), spent(&before, &after, "b").map_or(0, |v| v.len())), (1, 0), "melee scope stays out of the volley");
        let (before, after) = run(&[("Withering", "b", false)], 1, false);
        assert_eq!((after.buffs[2].len(), spent(&before, &after, "b").map_or(0, |v| v.len())), (1, 0), "a round record is never spent");
        // (5) a record the capture already held (no cast): the old before/after diff still names it, once
        let mut held = st.clone();
        held.buffs[2] = vec![LiveMod { attackers: true, ..once_buff("Marked", "shooting", true) }];
        let ActStep::Done { state: after, .. } = finish_with(&statics, &held, seams(), vec![Begin, intent(HOLD, Some("b"))]) else { panic!("a plain volley") };
        assert_eq!(spent(&held, &after, "b"), Some(pair("Marked", "shooting")), "a captured once record spent by the volley");
        // (6) a record in the capture AND an identical one cast on it: the volley spends both and both are named
        held.casts[0] = 1;
        let cast = Input::Cast(CastInput { seq: 0, spell: "Marked".into(), targets: vec!["b".into()], base: 2, threshold: 1, once: true, ..bolt(0) });
        // below the epoch 95 batch (SPELL_NO_STACK) the two stack and the volley spends both; from 95 the cast refreshes the captured record
        let below = Seams { rules_epoch: crate::acts::EPOCH_95_PARITY_BATCH - 1, ..seams() };
        let ActStep::Done { state: after, .. } = finish_with(&statics, &held, below, vec![Begin, intent(HOLD, Some("b")), cast.clone()]) else { panic!("a cast and a volley") };
        assert_eq!(spent(&held, &after, "b"), Some([pair("Marked", "shooting"), pair("Marked", "shooting")].concat()), "below 95 the captured record and the cast one are two spends");
        let ActStep::Done { state: after, .. } = finish_with(&statics, &held, seams(), vec![Begin, intent(HOLD, Some("b")), cast]) else { panic!("a cast and a volley") };
        assert_eq!(spent(&held, &after, "b"), Some(pair("Marked", "shooting")), "from 95 the identical cast refreshes the captured record: one spend");
    }

    /// CC-8c: the delta's `buffs_gained` names, per unit and in placement order, the effects this activation's casts landed
    /// and the activation did not spend: once and round records, a record the volley never reads (melee scope), and an
    /// effect-less spell (no modifier, no grant: nothing on the board, the table still announces it and places its token).
    /// A record placed and spent inside the activation is in `buffs_spent` only; a failed cast gains nothing; a plain
    /// activation reports no gain. RED: `cast_gained_of` returning nothing -> every "gained" below is empty; the old early
    /// return for an effect-less spell -> the "Lore" case is empty; spent records counted as gained -> the "Withering" case.
    #[test]
    fn cc8c_the_delta_names_the_effects_the_casts_landed_and_nothing_spent() {
        use crate::rules::{Spell, SpellModifier};
        let (st, mut statics) = bolt_board(0, &[], 6);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        let spell = |name: &str, kind: &str, scope: &str, m: SpellModifier| Spell {
            name: name.into(), effect_kind: kind.into(), threshold: 1, target_count: 1, scope: scope.into(), modifier: m, ..Default::default()
        };
        let m = |def: f64| SpellModifier { present: true, def_mod: def, ..Default::default() };
        statics[0].spells = vec![
            spell("Crippling", "debuff", "melee", m(-1.0)),
            spell("Withering", "debuff", "shooting", m(-1.0)),
            spell("Ward", "buff", "", m(1.0)),
            spell("Lore", "buff", "", SpellModifier::default()),
            Spell { name: "Fearless Chant".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, grants_rule: "Fearless".into(), ..Default::default() },
        ];
        // `ok`: the cast die passes (6) or fails (1); the volley's attack dice always hit, its saves always fail.
        let run = |casts: &[(&str, &str, bool)], ok: bool| {
            let mut st = st.clone();
            st.casts[0] = 5;
            let mut t = vec![Begin, intent(HOLD, Some("b"))];
            t.extend(casts.iter().enumerate().map(|(i, (name, at, once))| Input::Cast(CastInput { seq: i as i64, spell: (*name).into(), targets: vec![(*at).into()], base: 2, threshold: 1, once: *once, ..bolt(0) })));
            loop {
                match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { kind, faces, .. } => t.push(Faces(vec![if kind == "defense" || (kind == "cast" && !ok) { 1 } else { 6 }; faces])),
                    ActStep::Done { state, .. } => return (st.clone(), state),
                    other => panic!("{casts:?}: {other:?}"),
                }
            }
        };
        let gained = |st: &State, after: &State, key: &str| delta_of(st, after).into_iter().find(|d| d.key == key).map(|d| d.buffs_gained);
        let names = |v: &[&str]| Some(v.iter().map(|n| n.to_string()).collect::<Vec<_>>());
        // (1) kept: a melee-scope once debuff (the volley never reads it), a round buff on the caster, a grant
        let (b, a) = run(&[("Crippling", "b", true)], true);
        assert_eq!(gained(&b, &a, "b"), names(&["Crippling"]), "a once record the volley leaves");
        let (b, a) = run(&[("Ward", "a", false)], true);
        assert_eq!(gained(&b, &a, "a"), names(&["Ward"]), "a round record");
        let (b, a) = run(&[("Fearless Chant", "a", false)], true);
        assert_eq!(gained(&b, &a, "a"), names(&["Fearless Chant"]), "a granted rule");
        // (2) an effect-less spell: nothing on the board, still named
        let (b, a) = run(&[("Lore", "b", false)], true);
        assert!(a.buffs[2].is_empty(), "nothing was pushed on the board");
        assert_eq!(gained(&b, &a, "b"), names(&["Lore"]), "effect-less spells are named too");
        // (3) placement order across casts on one unit
        let (b, a) = run(&[("Ward", "a", false), ("Fearless Chant", "a", false)], true);
        assert_eq!(gained(&b, &a, "a"), names(&["Ward", "Fearless Chant"]), "placement order");
        // (4) placed and spent by this activation's own volley: spent only, not gained (no news for the table)
        let (b, a) = run(&[("Withering", "b", true)], true);
        let row = delta_of(&b, &a).into_iter().find(|d| d.key == "b").expect("the foe's row");
        assert_eq!((row.buffs_gained.clone(), row.buffs_spent.len()), (Vec::new(), 1), "{row:?}");
        // (5) a failed cast lands nothing; an activation without a cast reports no gain
        let (b, a) = run(&[("Ward", "a", false)], false);
        assert_eq!(gained(&b, &a, "a").map_or(0, |v| v.len()), 0, "a failed cast gains nothing");
        let ActStep::Done { state: a, .. } = finish_with(&statics, &st, seams(), vec![Begin, intent(HOLD, Some("b"))]) else { panic!("a plain volley") };
        assert!(delta_of(&st, &a).iter().all(|d| d.buffs_gained.is_empty()), "no cast, no gain");
    }

    /// CAST-O7: answers every die the core asks, a success for the shooter and a failed save for the foe, to the end.
    fn finish_with(statics: &[UnitStatic], st: &State, seams: Seams, mut t: Vec<Input>) -> ActStep {
        loop {
            match step_activation(statics, st, "a", &Terrain::default(), seams, &t, true) {
                ActStep::NeedRoll { kind, faces, .. } => t.push(Faces(vec![if kind == "defense" { 1 } else { 6 }; faces])),
                other => return other,
            }
        }
    }

    /// CC-8b: a reach spell cast in the same activation widens the activation's volley — both a `modifier.range_in` buff
    /// (`Battle Rune` +6", scope "shooting") and a Royal Legion-family `grants_rule` buff (`Path to Glory` -> `Enhanced Highborn` +8").
    /// Planted fault: dropping `scope` makes a melee-scoped `range_in` buff wrongly widen shooting -> RED.
    #[test]
    fn cc8b_granted_reach_widens_the_same_activations_volley() {
        use crate::rules::{Spell, SpellModifier};
        let sight_seams = Seams { sighting: true, ..seams() };
        let drive_sight = |statics: &[UnitStatic], st: &State, mut t: Vec<Input>, groups: &[Vec<u8>]| {
            let mut asked = Vec::new();
            for g in groups {
                match step_activation(statics, st, "a", &Terrain::default(), sight_seams, &t, true) {
                    ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                        assert_eq!(faces, g.len(), "{kind}");
                        asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                        t.push(Faces(g.clone()));
                    }
                    other => return (other, asked),
                }
            }
            (step_activation(statics, st, "a", &Terrain::default(), sight_seams, &t, true), asked)
        };
        // (1) modifier.range_in +6" (`Battle Rune`, scope "shooting", once): 24" rifle reaches Foe parked 28" away.
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        statics[0].ctx.quality = 4;
        statics[0].spells = vec![
            Spell { name: "Battle Rune".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), modifier: SpellModifier { present: true, range_in: 6.0, ..Default::default() }, ..Default::default() },
            Spell { name: "Melee Reach".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, scope: "melee".into(), modifier: SpellModifier { present: true, range_in: 6.0, ..Default::default() }, ..Default::default() },
        ];
        st.positions[0] = vec![[0.0, 0.0, 0.0]];
        st.positions[1] = vec![[-2.0 * INCHES_TO_METERS, 0.0, 5.0 * INCHES_TO_METERS]];
        st.positions[2] = vec![[28.0 * INCHES_TO_METERS, 0.0, 0.0]; 3];
        st.positions[3] = vec![[-2.0 * INCHES_TO_METERS, 0.0, -5.0 * INCHES_TO_METERS]];
        // Control: without casting, the 24" rifle cannot reach 28".
        let (ctrl, asked) = drive_sight(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], &[]);
        assert!(matches!(ctrl, ActStep::Done { .. }) && asked.is_empty(), "control: out of 24\" reach ({asked:?})");
        // With Battle Rune (shooting, once): reaches 28", rolls attack, then spends the once-buff.
        let cast_rune = CastInput { spell: "Battle Rune".into(), targets: vec!["a".into()], base: 2, threshold: 1, once: true, ..bolt(0) };
        let (done, asked) = drive_sight(&statics, &st, vec![Begin, intent(HOLD, Some("b")), Input::Cast(cast_rune)], &[vec![6], vec![1]]);
        let ActStep::Done { state, .. } = done else { panic!("Battle Rune: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "attack|1x4+|Mystic"], "24 + 6 reaches 28\"");
        assert!(state.buffs[0].is_empty(), "once range buff spent by the shooting volley");
        // Scope control: melee-scoped range_in does NOT widen shooting.
        let cast_melee = CastInput { spell: "Melee Reach".into(), targets: vec!["a".into()], base: 2, threshold: 1, once: true, ..bolt(0) };
        let (done, asked) = drive_sight(&statics, &st, vec![Begin, intent(HOLD, Some("b")), Input::Cast(cast_melee)], &[vec![6]]);
        assert!(matches!(done, ActStep::Done { .. }), "melee reach: {done:?}");
        assert_eq!(asked, ["cast|1x2+|Mystic"], "melee-scoped range_in must not widen shooting");

        // (2) Royal Legion grant (`Path to Glory` -> `Enhanced Highborn`, +8"): 24" rifle reaches Foe parked 30" away.
        let header = crate::read_act_header(r#"{"kind":"header","knobs":{},"profiles":{"shooter":{"unit_id":"shooter","name":"Mystic","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":1,"base_radius":0.016,"game_system":"aof","faction_folder":"high_elves","special_rules":["Caster(1)"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#).unwrap();
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        statics[0] = UnitStatic::build_for(&mut reg, header.profiles.get("shooter").unwrap(), crate::acts::CURRENT_RULES_EPOCH);
        st.positions[2] = vec![[30.0 * INCHES_TO_METERS, 0.0, 0.0]; 3];
        st.casts[0] = 2;
        let cast_path = CastInput { spell: "Path to Glory".into(), targets: vec!["a".into()], base: 2, threshold: 1, once: true, ..bolt(0) };
        let (done, asked) = drive_sight(&statics, &st, vec![Begin, intent(HOLD, Some("b")), Input::Cast(cast_path)], &[vec![6], vec![1]]);
        let ActStep::Done { state, .. } = done else { panic!("Path to Glory: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "attack|1x4+|Mystic"], "24 + 8 reaches 30\"");
        assert!(state.buffs[0].is_empty(), "Path to Glory once-grant spent by the shooting volley");
    }

    /// CC-8b: a capture of the landed table record (`unit_properties["spell_records"]` folded through `PlainLedger` /
    /// `fold_ledger`) equals the core's `LiveMod` from `tray_cast`, field for field — including `scope`, `beneficiary`,
    /// `once`, `range_in` and a speed-only spell whose advance/rush stay unparsed (`move_mod == 0`).
    /// Planted fault: dropping `scope` breaks equality on every scoped case -> RED.
    #[test]
    fn cc8b_a_capture_of_the_landed_table_record_equals_the_cores_live_mod() {
        use crate::rules::{Spell, SpellModifier};
        let cases: Vec<(Spell, bool, serde_json::Value)> = vec![
            (
                Spell { name: "Withering Gaze".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() },
                false,
                serde_json::json!({"spell":"Withering Gaze","hit_mod":0,"def_mod":-1,"casting_mod":0,"morale_mod":0,"range_in":0,"advance_in":0,"rush_in":0,"grants_rule":"","scope":"shooting","beneficiary":"","duration":"round"}),
            ),
            (
                Spell { name: "Advanced Sight".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), beneficiary: "attackers".into(), grants_rule: "Unstoppable".into(), ..Default::default() },
                true,
                serde_json::json!({"spell":"Advanced Sight","hit_mod":0,"def_mod":0,"casting_mod":0,"morale_mod":0,"range_in":0,"advance_in":0,"rush_in":0,"grants_rule":"Unstoppable","scope":"shooting","beneficiary":"attackers","duration":"once"}),
            ),
            (
                Spell { name: "Battle Rune".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, scope: "shooting".into(), modifier: SpellModifier { present: true, range_in: 6.0, ..Default::default() }, ..Default::default() },
                true,
                serde_json::json!({"spell":"Battle Rune","hit_mod":0,"def_mod":0,"casting_mod":0,"morale_mod":0,"range_in":6,"advance_in":0,"rush_in":0,"grants_rule":"","scope":"shooting","beneficiary":"","duration":"once"}),
            ),
            (
                Spell { name: "Fleet".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, advance_in: 2.0, rush_in: 4.0, ..Default::default() }, ..Default::default() },
                false,
                serde_json::json!({"spell":"Fleet","hit_mod":0,"def_mod":0,"casting_mod":0,"morale_mod":0,"range_in":0,"advance_in":2,"rush_in":4,"grants_rule":"","scope":"","beneficiary":"","duration":"round"}),
            ),
        ];
        for (spell, once, table_rec) in cases {
            let name = spell.name.clone();
            let (st, mut statics) = bolt_board(0, &[], 3);
            statics[0].spells = vec![spell];
            let cast = CastInput { spell: name.clone(), targets: vec!["b".into()], base: 2, threshold: 1, once, ..bolt(0) };
            let (ActStep::Done { state, .. }, _) = replay(&statics, &st, cast, &[vec![6]]) else { panic!("{name}: expected Done") };
            assert_eq!(state.buffs[2].len(), 1, "{name}: one LiveMod landed");
            let ledger: crate::io::PlainLedger = serde_json::from_value(serde_json::json!({"buffs": [table_rec]})).unwrap();
            let mut captured = st.clone();
            crate::io::fold_ledger(&mut captured, 2, &ledger, crate::acts::CURRENT_RULES_EPOCH, 3, false, -1);
            assert_eq!(state.buffs[2], captured.buffs[2], "{name}: core LiveMod must equal captured table record");
        }
    }

    /// GF v3.6.1 p.2 Caster(X): a speed spell on the caster's own unit counts for the move of the same activation: the board after
    /// the cast allows +2" Advance and +4" Rush / Charge. Not twice, not after a miss, not once the unit has moved, not for
    /// another unit's record, not before epoch 199.
    #[test]
    fn a_speed_spell_widens_the_move_of_its_own_activation() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.casts[0] = 3;
        statics[0].spells = vec![Spell { name: "Fleet".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1,
            modifier: SpellModifier { present: true, advance_in: 2.0, rush_in: 4.0, ..Default::default() }, ..Default::default() }];
        let bands = |st: &State, epoch: u32| {
            let a = allowance(&statics, st, 0, Seams { rules_epoch: epoch, ..seams() }, &Terrain::default());
            [a.advance, a.rush, a.charge]
        };
        let cast = |st: &State, target: &str, epoch: u32, face: u8, step_in: f64| {
            let c = CastInput { spell: "Fleet".into(), targets: vec![target.into()], base: 4, threshold: 1, once: true, ..bolt(0) };
            let mut t = vec![Begin, Input::Casts, Input::Cast(c), Faces(vec![face])];
            if step_in > 0.0 {
                t.insert(1, placed(st.positions[0].iter().map(|p| [p[0] - step_in * INCHES_TO_METERS, p[1], p[2]]).collect()));
            }
            match step_activation(&statics, st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, &t, true) {
                ActStep::Done { state, .. } => state,
                other => panic!("expected Done, got {other:?}"),
            }
        };
        let now = crate::acts::EPOCH_199_MARK_GRANTS;
        let plain = bands(&st, now);
        let wide = [plain[0] + 2.0, plain[1] + 4.0, plain[2] + 4.0];
        let after = cast(&st, "a", now, 6, 0.0);
        assert_eq!(bands(&after, now), wide);
        assert_eq!(bands(&cast(&st, "a", now, 1, 0.0), now), plain, "a failed cast");
        assert_eq!(bands(&cast(&st, "a", now, 6, 3.0), now), plain, "cast after the move: the next move");
        assert_eq!(bands(&cast(&st, "b", now, 6, 0.0), now), plain, "cast on another unit");
        assert_eq!(bands(&cast(&st, "a", now - 1, 6, 0.0), now - 1), plain, "recorded games");
        let mut again = after.clone();
        again.spells_tried = st.spells_tried.clone();
        assert_eq!(bands(&cast(&again, "a", now, 6, 0.0), now), wide, "the same spell does not add up");
        let mut reach = st.clone();
        reach.bands[0].charge = Some(9.0);
        assert_eq!(bands(&cast(&reach, "a", now, 6, 0.0), now)[2], bands(&reach, now)[2] + 4.0, "a charge reach of its own");
    }

    /// GF v3.6.1 p.2 Caster(X), "once (next time the effect would apply)": a speed spell cast after the move waits for the next
    /// move, and one line says so. Not when the unit stands on its start, after a miss, on another unit, for a spell without
    /// inches, or before epoch 199.
    #[test]
    fn a_speed_spell_cast_after_the_move_waits_for_the_next_one() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.casts[0] = 1;
        let spell = |name: &str, inches: f64| Spell { name: name.into(), effect_kind: "buff".into(), threshold: 1, target_count: 1,
            modifier: SpellModifier { present: true, advance_in: inches, rush_in: 2.0 * inches, def_mod: 1.0, ..Default::default() }, ..Default::default() };
        statics[0].spells = vec![spell("Fleet", 2.0), spell("Ward", 0.0)];
        let ask = |name: &str, target: &str, step_in: f64, face: u8, epoch: u32| {
            let c = CastInput { spell: name.into(), targets: vec![target.into()], base: 4, threshold: 1, once: true, ..bolt(0) };
            let at = placed(st.positions[0].iter().map(|p| [p[0] - step_in * INCHES_TO_METERS, p[1], p[2]]).collect());
            let t = [Begin, at, Input::Casts, Input::Cast(c), Faces(vec![face])];
            let step = step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, &t, true);
            let ActStep::Done { state, lines, line_casters, .. } = step else { panic!("{step:?}") };
            let said = lines.iter().filter(|l| l.text.contains("cast after the move, it counts for the next one")).count();
            let keys: Vec<_> = lines.iter().zip(&line_casters).filter(|(l, _)| l.rule == "cast").map(|(_, c)| c.clone()).collect();
            assert!(keys.iter().all(|k| k.as_deref() == Some("a")), "{name}: {keys:?}");
            (waiting_speed_spell(&statics, &st, &state, "a", &t, epoch), said)
        };
        assert_eq!(ask("Fleet", "a", 3.0, 6, 199), (Some("Fleet".to_string()), 1));
        for (what, got) in [("on its start", ask("Fleet", "a", 0.0, 6, 199)), ("a failed cast", ask("Fleet", "a", 3.0, 1, 199)), ("another unit", ask("Fleet", "b", 3.0, 6, 199)),
            ("no speed spell", ask("Ward", "a", 3.0, 6, 199)), ("recorded games", ask("Fleet", "a", 3.0, 6, 198))] {
            assert_eq!(got, (None, 0), "{what}");
        }
    }

    /// Leaving a transport was the unit's Advance (`Input::Exited`): a speed spell cast after it waits for the next move, with or
    /// without a drag since. A drop within `DROP_FLOOR_IN` of the start is no move. A refusal names the caller's own input.
    #[test]
    fn a_speed_spell_cast_after_leaving_a_transport_waits_for_the_next_move() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.casts[0] = 2;
        statics[0].spells = vec![Spell { name: "Fleet".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1,
            modifier: SpellModifier { present: true, advance_in: 2.0, rush_in: 4.0, ..Default::default() }, ..Default::default() }];
        let at = |step_in: f64| placed(st.positions[0].iter().map(|p| [p[0] - step_in * INCHES_TO_METERS, p[1], p[2]]).collect());
        let fleet = |spell: &str| [Input::Casts, Input::Cast(CastInput { spell: spell.into(), targets: vec!["a".into()], base: 4, threshold: 1, once: true, ..bolt(0) })];
        let step = |st: &State, t: &[Input], epoch: u32| step_activation(&statics, st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, t, true);
        let ask = |st: &State, made: &[Input], epoch: u32| {
            let t: Vec<Input> = [&[Begin], made, &fleet("Fleet"), &[Faces(vec![6])]].concat();
            let ActStep::Done { state, lines, .. } = step(st, &t, epoch) else { panic!("{made:?}: {:?}", step(st, &t, epoch)) };
            let said = lines.iter().filter(|l| l.text.contains("cast after the move, it counts for the next one")).count();
            let rows = step_delta(st, &state, "a", &t).len();
            ((waiting_speed_spell(&statics, st, &state, "a", &t, epoch).is_some(), said, state.bands[0] == st.bands[0], state.buffs[0].len()), rows, state)
        };
        let waits = (true, 1, true, 1);
        for made in [vec![Input::Exited], vec![Input::Exited, at(0.0)], vec![Input::Exited, at(3.0)]] {
            assert_eq!(ask(&st, &made, 199).0, waits, "{made:?}");
            assert_eq!(ask(&st, &made, 198).0, (false, 0, true, 1), "{made:?}: recorded games");
        }
        assert_eq!(ask(&st, &[Input::Exited, at(3.0)], 199).1, ask(&st, &[at(3.0)], 199).1, "the delta names no move that is still open");
        let mut carried = ask(&st, &[], 199).2;
        carried.spells_tried = st.spells_tried.clone();
        assert_eq!(ask(&carried, &[Input::Exited], 199).0, waits, "the exit used the first one");
        assert_eq!(ask(&st, &[at(0.05)], 199).0, (false, 0, false, 1), "a nudge is no move");
        let refused = |made: &[Input], spell: &str| match step(&st, &[&[Begin], made, &fleet(spell)].concat(), 199) {
            ActStep::Refused { index, .. } => index,
            other => panic!("{made:?}: {other:?}"),
        };
        assert_eq!([refused(&[Input::Exited], "Nothing"), refused(&[Input::Exited, at(3.0)], "Nothing"), refused(&[Input::Exited, placed(vec![])], "Fleet")], [3, 4, 2]);
        assert_eq!(refused(&[at(3.0), Input::Exited], "Fleet"), 3, "the exit comes first");
    }

    /// A unit that was aboard at its Start stands where it left its transport, and its joined Hero does: a Pierce spell with 24" range
    /// cast 8" away gets no bonus for the way to the army tray. Not below 199, and not for a wrong number of models.
    #[test]
    fn after_the_exit_the_board_has_the_unit_where_it_stands() {
        let (mut st, mut statics) = bolt_board(2, &["AP(1)", "Pierce"], 3);
        statics[0].spells[0].range_in = 24.0;
        let near = [st.positions[0].clone(), vec![[0.0, 0.0, -2.0 * INCHES_TO_METERS]]].concat();
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        (st.positions[0], st.positions[1]) = (vec![[-60.0 * INCHES_TO_METERS, 0.0, 0.0]], vec![[-60.0 * INCHES_TO_METERS, 0.0, 0.1]]);
        let stand = |at: &[[f64; 3]], epoch: u32| stand_after_exit(&st, "a", at, None, Seams { rules_epoch: epoch, ..seams() }, &Terrain::default());
        let far = |st: &State| {
            let t = [Begin, Input::Exited, Input::Casts, Input::Cast(test_bolt()), Faces(vec![6]), Faces(vec![6, 6])];
            match step_activation(&statics, st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::Done { state, lines, .. } => (lines.iter().any(|l| l.text.contains("Pierce +1 AP")), [state.positions[0].clone(), state.positions[1].clone()].concat()),
                other => panic!("{other:?}"),
            }
        };
        assert!(far(&st).0, "measured from the tray");
        let stood = stand(&near, 199).expect("the core takes the spots");
        assert_eq!(far(&stood), (false, near.clone()), "and both stay where they are");
        assert!(stand(&near, 198).is_none() && stand(&near[1..], 199).is_none());
    }

    /// Leaving a transport is the unit's Advance (army books 3.6.1, Transport): the open activation's state takes the exit's
    /// `moved_round` and `act_moved_round` for the unit and its joined Hero, so a later cast keeps them and Melee Shrouding ends.
    #[test]
    fn after_the_exit_the_board_stamps_the_unit_and_its_hero_as_moved_this_round() {
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.round = 2;
        st.shroud = vec![Some([2.0, 6.0]), None, None, None];
        statics[0].melee_shroud_unmoved = true;
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        (st.positions[0], st.positions[1]) = (vec![[-60.0 * INCHES_TO_METERS, 0.0, 0.0]], vec![[-60.0 * INCHES_TO_METERS, 0.0, 0.1]]);
        let near = [st.positions[0].clone(), vec![[0.0, 0.0, -2.0 * INCHES_TO_METERS]]].concat();
        assert_eq!(crate::gate::melee_shroud_charge_in(12.0, &st, &statics, 0), 10.0, "unmoved: the cut stands");
        let stood = stand_after_exit(&st, "a", &near, None, seams(), &Terrain::default()).expect("the core takes the spots");
        assert_eq!((stood.moved_round[0], stood.act_moved_round[0]), (2, 2), "the unit moved on its exit");
        assert_eq!((stood.moved_round[1], stood.act_moved_round[1]), (2, 2), "and its joined Hero moved with it");
        assert_eq!((stood.moved_round[2], stood.act_moved_round[2]), (-1, -1), "another unit keeps no stamp");
        assert_eq!(crate::gate::melee_shroud_charge_in(12.0, &stood, &statics, 0), 12.0, "moved this round: no cut");
    }

    /// GF v3.6.1 p.2 Caster(X), "once (next time the effect would apply)": the move used the speed spell cast before it, so the same
    /// spell by a second caster after the move waits for the next move. One record stays; a miss leaves the first as it was.
    #[test]
    fn the_same_speed_spell_after_the_move_is_a_new_one() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        st.casts[0] = 2;
        statics[0].spells = vec![Spell { name: "Fleet".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1,
            modifier: SpellModifier { present: true, advance_in: 2.0, rush_in: 4.0, ..Default::default() }, ..Default::default() }];
        let ask = |st: &State, step_in: f64, face: u8, epoch: u32| {
            let c = CastInput { spell: "Fleet".into(), targets: vec!["a".into()], base: 4, threshold: 1, once: true, ..bolt(0) };
            let at = placed(st.positions[0].iter().map(|p| [p[0] - step_in * INCHES_TO_METERS, p[1], p[2]]).collect());
            let t = [Begin, at, Input::Casts, Input::Cast(c), Faces(vec![face])];
            let step = step_activation(&statics, st, "a", &Terrain::default(), Seams { rules_epoch: epoch, ..seams() }, &t, true);
            let ActStep::Done { mut state, lines, .. } = step else { panic!("{step:?}") };
            let said = lines.iter().filter(|l| l.text == format!("Fleet on {}: cast after the move, it counts for the next one", statics[0].name)).count();
            let waits = waiting_speed_spell(&statics, st, &state, "a", &t, epoch);
            state.spells_tried = st.spells_tried.clone();
            (waits, said, state)
        };
        let (_, _, first) = ask(&st, 0.0, 6, 199);
        assert_eq!(first.buffs[0].len(), 1, "the first cast stands before the move");
        let (waits, said, after) = ask(&first, 3.0, 6, 199);
        assert_eq!((waits, said), (Some("Fleet".to_string()), 1));
        assert_eq!((&after.buffs[0], &after.bands[0]), (&first.buffs[0], &first.bands[0]), "one record, no second allowance for this move");
        assert!(delta_of(&first, &after).iter().all(|d| d.buffs_spent.is_empty()), "the record of the second cast stays");
        for (what, step_in, face, epoch) in [("a miss", 3.0, 1, 199), ("no move yet", 0.0, 6, 199), ("recorded games", 3.0, 6, 198)] {
            let (waits, said, after) = ask(&first, step_in, face, epoch);
            assert_eq!((waits, said, &after.buffs[0]), (None, 0, &first.buffs[0]), "{what}");
        }
    }

    /// CC-8b: an effect-less buff/debuff spell (no modifier and no grant, or an all-zero modifier dict) is RESOLVED (not
    /// refused) with nothing pushed to `state.buffs`; a multi-target buff lands on every standing target and skips dead ones.
    #[test]
    fn cc8b_effectless_spells_resolve_cleanly_and_multi_target_lands_on_every_standing_target() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(0, &[], 3);
        statics[0].spells = vec![
            Spell { name: "Empty Buff".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, ..Default::default() },
            Spell { name: "Zero Mod".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, ..Default::default() }, ..Default::default() },
            Spell { name: "Mass Ward".into(), effect_kind: "buff".into(), threshold: 1, target_count: 2, grants_rule: "Fearless".into(), ..Default::default() },
            // CC-13f: a utility spell is the table's announce + token + manual note: effect-less here (no record), named in the ledger
            Spell { name: "Dread".into(), effect_kind: "utility".into(), threshold: 1, target_count: 1, ..Default::default() },
        ];
        for name in ["Empty Buff", "Zero Mod", "Dread"] {
            let cast = CastInput { spell: name.into(), targets: vec!["a".into()], base: 2, threshold: 1, once: false, ..bolt(0) };
            let (ActStep::Done { state, .. }, asked) = replay(&statics, &st, cast, &[vec![6]]) else { panic!("{name}: expected Done") };
            assert_eq!(asked, ["cast|1x2+|Mystic"], "{name}");
            assert!(state.buffs[0].is_empty(), "{name}: no LiveMod pushed");
            assert_eq!(state.casts[0], 0, "{name}: token paid");
            assert_eq!(state.cast_buffs.len(), 1, "{name}: the delta names the landing (buffs_gained)");
        }
        // Multi-target: "a" and "ah" stand, "b" is dead -> lands on "a" and "ah" only.
        (st.alive[1], st.wounds[1], st.positions[1]) = (1, vec![1], vec![[1.0, 0.0, 0.0]]);
        (st.alive[2], st.wounds[2], st.positions[2]) = (0, Vec::new(), Vec::new());
        let multi = CastInput { spell: "Mass Ward".into(), targets: vec!["a".into(), "b".into(), "ah".into()], base: 2, threshold: 1, once: true, ..bolt(0) };
        let (ActStep::Done { state, .. }, _) = replay(&statics, &st, multi, &[vec![6]]) else { panic!("Mass Ward: expected Done") };
        assert_eq!((state.buffs[0].len(), state.buffs[1].len(), state.buffs[2].len()), (1, 1, 0), "lands on standing targets only");
        assert_eq!((&*state.buffs[0][0].grants_rule, &*state.buffs[1][0].grants_rule), ("Fearless", "Fearless"));
    }

    /// CC-13e lifted (one-core-cast K2 W3): a record an earlier cast of the SAME activation places on the target (or its
    /// joined host) is now read by the following damage cast and resolves `Done` (no refusal before or after the die).
    #[test]
    fn cc13e_damage_cast_after_an_earlier_record_resolves_with_the_new_record() {
        use crate::rules::{Spell, SpellModifier};
        let (mut st, mut statics) = bolt_board(2, &[], 6);
        st.casts = vec![4, 0, 0, 0];
        let debuff = Spell { name: "Withering".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() };
        statics[0].spells.push(debuff);
        let first = |target: &str| CastInput { seq: 0, spell: "Withering".into(), targets: vec![target.into()], base: 2, threshold: 1, once: false, ..bolt(0) };
        let drive = |statics: &[UnitStatic], st: &State, c0: CastInput, c1: CastInput, groups: &[Vec<u8>]| {
            let mut t = vec![Begin, intent(HOLD, None), Input::Cast(c0), Input::Cast(c1)];
            let mut asked = Vec::new();
            for g in groups {
                match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                    ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                        assert_eq!(faces, g.len());
                        asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                        t.push(Faces(g.clone()));
                    }
                    other => panic!("expected NeedRoll, got {other:?}"),
                }
            }
            (step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true), asked)
        };
        // Cast 0 places Withering (-1 def) on Foe, Cast 1 lands Test Bolt at 5+ (Def 4+ worsened by -1).
        let (done, asked) = drive(&statics, &st, first("b"), CastInput { seq: 1, ..test_bolt() }, &[vec![6], vec![6], vec![4, 5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("expected Done, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "cast|1x2+|Mystic", "spell_defense|2x5+|Foe"]);
        assert_eq!(state.alive[2], 5);
        assert!(lines.iter().any(|l| l.text == "-1 defense vs spell damage \u{2014} Withering (Foe saves on 5+)"), "{lines:?}");

        // Joined hero: cast 0 places Withering on host "b", cast 1 targets attached hero "bh": host record is read and resolves Done.
        statics[3] = UnitStatic { name: "Guard".into(), model_count: 1, wounds_max: vec![2], ctx: crate::unit::Ctx { defense: 4, quality: 4, tough: 2, modifier_sum: true, ..Default::default() }, ..Default::default() };
        st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
        st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
        (st.alive[3], st.wounds[3], st.positions[3]) = (1, vec![2], vec![[8.0 * INCHES_TO_METERS, 0.0, 0.0]]);
        Rc::make_mut(&mut st.radii)[3] = vec![0.63 * INCHES_TO_METERS];
        let hero = CastInput { seq: 1, targets: vec!["bh".into()], ..test_bolt() };
        let (done_h, asked_h) = drive(&statics, &st, first("b"), hero, &[vec![6], vec![6], vec![4, 5], vec![6]]);
        let ActStep::Done { state: sh, lines: lh, .. } = done_h else { panic!("expected Done for hero, got {done_h:?}") };
        assert_eq!(asked_h, ["cast|1x2+|Mystic", "cast|1x2+|Mystic", "spell_defense|2x5+|Guard", "spell_morale|1x4+|Guard"]);
        assert_eq!(sh.wounds[3], vec![1]);
        assert!(lh.iter().any(|l| l.text == "-1 defense vs spell damage \u{2014} Withering (Guard saves on 5+)"), "{lh:?}");
    }

    // ---- CC-9a: NeedChoice carries lines and landings ----

    /// CC-9a: `ActStep::NeedChoice` carries the lines said and landings made BEFORE the choice point, never the
    /// speculative automatic landing's wounds or loss lines. Here "a" stands in Dangerous terrain (1 dies, producing
    /// a prior landing) and shoots mixed-kit "b" with `wound_alloc` probed: `NeedChoice` carries the Dangerous landing
    /// and the volley's pre-allocation lines, and NONE of "b"'s automatic wound/loss lines or landings.
    #[test]
    fn a_need_choice_carries_lines_and_landings_before_the_choice_only() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, statics) = mixed_line();
        st.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0], [5.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.wounds[0], st.alive[0]) = (vec![1, 1], 2);
        Rc::make_mut(&mut st.radii)[0] = vec![INCHES_TO_METERS / 2.0; 2];
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let mut t = vec![Begin, intent(HOLD, Some("b")), Input::Choice { id: ALLOC_ID.into(), option: String::new() }];
        let mut step_n = 0;
        let ask = loop {
            match step_activation(&statics, &st, "a", &board, Seams { dangerous_end_morale: true, ..seams() }, &t, true) {
                ActStep::NeedRoll { faces, kind, .. } => {
                    step_n += 1;
                    // Roll 1 = Dangerous on "a" ([1, 6] kills 1 of "a" -> prior landing); roll 2 = attack (6s); roll 3 = defense (1s).
                    let g = if step_n == 1 { vec![1, 6] } else if kind == "defense" { vec![1; faces] } else { vec![6; faces] };
                    t.push(Faces(g));
                }
                other => break other,
            }
            assert!(t.len() < 12, "{t:?}");
        };
        let ActStep::NeedChoice { id, lines, landings, .. } = ask else { panic!("expected NeedChoice, got {ask:?}") };
        assert_eq!(id, ALLOC_ID);
        assert!(lines.iter().any(|l| l.text.contains("saves on")), "pre-choice lines must be present: {lines:?}");
        assert!(lines.iter().all(|l| !l.text.contains("b takes ") && !l.text.contains("b loses ")), "speculative automatic landing lines must not leak: {lines:?}");
        assert!(landings.iter().any(|l| l.unit == 0), "prior Dangerous landing on unit 0 must be present: {landings:?}");
        assert!(landings.iter().all(|l| l.unit != 2), "speculative automatic landing on target 2 must not leak: {landings:?}");
    }

    // ---- CC-9b: choices routed by id prefix ----

    /// CC-9b: `step_activation` routes `Input::Choice` by id prefix (`takedown_model:`, `wound_alloc:`, `interference:`);
    /// an unknown prefix is refused with its own sentence (never misrouted to Takedown), and an `interference:` id is
    /// never treated as a Takedown answer. RED before CC-9b: `!id.starts_with(WOUND_ALLOC)` routes both to Takedown.
    #[test]
    fn choices_are_routed_by_prefix_and_unknown_prefixes_are_refused() {
        let (st, statics) = takedown_line();
        let ask = |id: &str, option: &str| {
            let t = [Begin, intent(HOLD, Some("b")), Input::Choice { id: id.into(), option: option.into() }];
            step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true)
        };
        for bad in ["bogus:a:b", "plain_id", "takedown_model"] {
            match ask(bad, "slot:0") {
                ActStep::Refused { index: 2, reason } => {
                    assert!(reason.contains("unknown choice"), "{bad}: {reason}");
                    assert!(reason.contains(bad), "{bad}: {reason}");
                }
                other => panic!("{bad}: expected unknown-prefix Refused, got {other:?}"),
            }
        }
        // An `interference:` probe on a Takedown shooter board is NOT routed to Takedown (never says "the open choice is takedown_model:...").
        let probe = ask("interference:0:a:1", "");
        assert!(!matches!(&probe, ActStep::Refused { reason, .. } if reason.contains("takedown_model")), "must not route interference: to takedown: {probe:?}");
        // A non-integer `interference:` answer is refused as a bad interference option, never routed to Takedown.
        match ask("interference:0:a:1", "slot:0") {
            ActStep::Refused { index: 2, reason } => assert!(reason.contains("token count"), "{reason}"),
            other => panic!("expected interference refusal, got {other:?}"),
        }
        // Takedown + wound_alloc together: Takedown answers cleanly while wound_alloc is also probed.
        let t = [
            Begin,
            intent(HOLD, Some("b")),
            Input::Choice { id: TAKEDOWN_ID.into(), option: "slot:0".into() },
            Input::Choice { id: ALLOC_ID.into(), option: String::new() },
        ];
        assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true), ActStep::NeedRoll { index: 0, .. }));
    }

    // ---- CC-9c: cast interference NeedChoice from pools ----

    /// CC-9c: an `open` cast is refused while no interference probe/answer is present; with a probe it opens
    /// `NeedChoice { id: "interference:<seq>:<caster>:<slot>", options: "0".."pool", owner: first_pool_unit, lines, landings }`
    /// carrying the cast declaration; answering 1 spends in list order, logs the table's interference line
    /// and raises the target by +1; answering 2 spills to the second payer in list order; answering 0 leaves target and
    /// tokens unchanged (O3); bad / out-of-range options are refused at the Choice's index.
    #[test]
    fn an_open_cast_opens_interference_choice_and_spends_in_list_order_raising_the_target() {
        let (mut st, mut statics) = die_line();
        statics[3].name = "FoeHero".into();
        st.casts = vec![4, 2, 1, 2]; // Mystic=4, Hero=2, Foe=1, FoeHero=2
        let open_cast = CastInput {
            base: 4,
            threshold: 1,
            open: true,
            pools: vec![(1, vec![("b".into(), 1), ("bh".into(), 2)])],
            ..bolt(0)
        };
        let id = "interference:0:a:1";
        let start = vec![Begin, intent(HOLD, None), Input::Cast(open_cast.clone())];

        // 1. Open with no probe/answer -> refused at the cast's index before any roll.
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &start, true) {
            ActStep::Refused { index: 2, reason } => assert_eq!(reason, "cast 0: a foe's answer to Bolt cannot be asked yet"),
            other => panic!("open cast without probe must be refused, got {other:?}"),
        }

        // 2. Probed -> NeedChoice with id carrying seq, options "0".."3", owner "b", pre-choice cast lines.
        let mut probed = start.clone();
        probed.push(Input::Choice { id: id.into(), option: String::new() });
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &probed, true) {
            ActStep::NeedChoice { id: got_id, options, owner, lines, landings, .. } => {
                assert_eq!((got_id.as_str(), owner.as_str()), (id, "b"));
                assert_eq!(options, vec!["0", "1", "2", "3"]);
                assert!(landings.is_empty());
                assert_eq!(
                    lines.iter().map(|l| l.text.as_str()).collect::<Vec<_>>(),
                    ["Mystic casts Bolt at Foe \u{2014} needs 4+ (1 token)"]
                );
            }
            other => panic!("expected interference NeedChoice, got {other:?}"),
        }

        // 3. Answer "1" -> target 4+ -> 5+, spends 1 from "b" only, logs the interference line, face 4 fails.
        let with_opt = |opt: &str| {
            let mut t = start.clone();
            t.push(Input::Choice { id: id.into(), option: opt.into() });
            t
        };
        let t1 = with_opt("1");
        let ActStep::NeedRoll { kind: "cast", target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t1, true) else {
            panic!("expected cast die after interference answer 1");
        };
        assert_eq!(target, 5, "1 interference raises 4+ to 5+");
        assert_eq!(
            lines.last().map(|l| l.text.as_str()),
            Some("Interference: Foe \u{00d7}1 spends 1 token \u{2014} the cast roll worsens to 5+ (casters within 18\", no line of sight needed)")
        );
        let (done1, _) = answer_dice(&statics, &st, t1, &[4]);
        let ActStep::Done { state: s1, lines: l1, .. } = done1 else { panic!("face 4 fails 5+, got {done1:?}") };
        assert_eq!(s1.casts, vec![3, 2, 0, 2], "only Foe spent 1 token; FoeHero untouched");
        assert_eq!(l1.last().map(|l| l.text.as_str()), Some("Bolt: cast roll 4 vs 5+ \u{2014} FAILED"));

        // 4. Answer "2" -> spends in list order (1 from Foe, 1 from FoeHero), plural verb "spend", target 6+.
        let t2 = with_opt("2");
        let ActStep::NeedRoll { kind: "cast", target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t2, true) else {
            panic!("expected cast die after interference answer 2");
        };
        assert_eq!(target, 6, "2 interference raises 4+ to 6+");
        assert_eq!(
            lines.last().map(|l| l.text.as_str()),
            Some("Interference: Foe \u{00d7}1, FoeHero \u{00d7}1 spend 2 tokens \u{2014} the cast roll worsens to 6+ (casters within 18\", no line of sight needed)")
        );
        let (done2, _) = answer_dice(&statics, &st, t2, &[5]);
        let ActStep::Done { state: s2, .. } = done2 else { panic!("face 5 fails 6+, got {done2:?}") };
        assert_eq!(s2.casts, vec![3, 2, 0, 1], "Foe spent 1, FoeHero spent 1");

        // 5. Answer "0" (including O3 no-answer path) -> target stays 4+, no foe tokens spent, no spend line.
        let t0 = with_opt("0");
        let ActStep::NeedRoll { kind: "cast", target, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t0, true) else {
            panic!("expected cast die after interference answer 0");
        };
        assert_eq!(target, 4);
        assert!(lines.iter().all(|l| !l.text.starts_with("Interference:")), "{lines:?}");
        let (done0, _) = answer_dice(&statics, &st, t0, &[1]);
        let ActStep::Done { state: s0, .. } = done0 else { panic!("face 1 fails 4+, got {done0:?}") };
        assert_eq!(s0.casts, vec![3, 2, 1, 2]);

        // 6. Bad / out-of-range options refused at the Choice's index (3).
        for (bad, want) in [("4", "is not an option"), ("-1", "token count"), ("abc", "token count"), ("+1", "token count"), ("01", "token count")] {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &with_opt(bad), true) {
                ActStep::Refused { index: 3, reason } => assert!(reason.contains(want) && reason.contains(bad), "{bad}: {reason}"),
                other => panic!("{bad}: expected Refused at 3, got {other:?}"),
            }
        }
    }

    /// CC-9c: live pool shrinks across casts (`seq` 0 -> `seq` 1), multi-slot pools ask in order (carrying slot 1's
    /// interference line in slot 2's `NeedChoice`), an empty pool logs the table's "no caster of P<slot>" line when
    /// that side holds caster tokens elsewhere, and bad pool keys / unreached answers are refused.
    #[test]
    fn interference_respects_seq_live_tokens_multi_slot_and_empty_pool() {
        let (mut st, mut statics) = die_line();
        statics[2].is_caster = true;
        statics[3].name = "FoeTwo".into();
        st.casts = vec![4, 0, 2, 1];

        // (1) Two open casts (distinct spells from EPOCH_179) in one activation: cast 0 spends 1 of Foe's 2 -> cast 1's pool is live-capped to 1.
        let c0 = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("b".into(), 2)])], ..bolt(0) };
        let c1 = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("b".into(), 2)])], ..ward(1) };
        let t = vec![
            Begin,
            intent(HOLD, None),
            Input::Cast(c0),
            Input::Cast(c1),
            Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
            Input::Choice { id: "interference:1:a:1".into(), option: String::new() },
            Faces(vec![1]), // cast 0 fails 5+
        ];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::NeedChoice { id, options, owner, lines, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), ("interference:1:a:1", "b"));
                assert_eq!(options, vec!["0", "1"], "only 1 token remains after cast 0 spent 1");
                assert!(lines.iter().any(|l| l.text.contains("FAILED")), "cast 0's result line precedes cast 1's choice: {lines:?}");
            }
            other => panic!("expected cast 1 NeedChoice, got {other:?}"),
        }

        // (2) Multi-slot co-op pools: slot 1 then slot 2; slot 2's NeedChoice carries slot 1's interference line.
        st.player[3] = 2;
        let multi = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("b".into(), 1)]), (2, vec![("bh".into(), 1)])], ..bolt(0) };
        let t_multi = vec![
            Begin,
            intent(HOLD, None),
            Input::Cast(multi.clone()),
            Input::Choice { id: "interference:0:a:1".into(), option: String::new() },
            Input::Choice { id: "interference:0:a:2".into(), option: String::new() },
        ];
        assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_multi, true), ActStep::NeedChoice { ref id, .. } if id == "interference:0:a:1"));
        let t_slot2 = vec![
            Begin,
            intent(HOLD, None),
            Input::Cast(multi.clone()),
            Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
            Input::Choice { id: "interference:0:a:2".into(), option: String::new() },
        ];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_slot2, true) {
            ActStep::NeedChoice { id, options, owner, lines, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), ("interference:0:a:2", "bh"));
                assert_eq!(options, vec!["0", "1"]);
                assert!(lines.iter().any(|l| l.text.starts_with("Interference: Foe")), "{lines:?}");
            }
            other => panic!("expected slot 2 NeedChoice, got {other:?}"),
        }
        let t_both = vec![
            Begin,
            intent(HOLD, None),
            Input::Cast(multi),
            Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
            Input::Choice { id: "interference:0:a:2".into(), option: "1".into() },
        ];
        assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_both, true), ActStep::NeedRoll { kind: "cast", target: 6, .. }));

        // (3) Empty pool when foe slot 1 has a caster with tokens elsewhere -> logs "no caster of P1", asks cast die directly.
        let empty_pool = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![])], ..bolt(0) };
        let t_empty = vec![Begin, intent(HOLD, None), Input::Cast(empty_pool), Input::Choice { id: "interference:0:a:1".into(), option: String::new() }];
        let ActStep::NeedRoll { kind: "cast", target: 4, lines, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_empty, true) else {
            panic!("empty pool goes straight to cast die");
        };
        assert!(lines.iter().any(|l| l.text == "Bolt: no caster of P1 within 18\", no line of sight needed \u{2014} no interference"), "{lines:?}");

        // (4) Unknown pool unit key -> refused at the cast's index.
        let bad_pool = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("zz".into(), 1)])], ..bolt(0) };
        let t_bad = vec![Begin, intent(HOLD, None), Input::Cast(bad_pool), Input::Choice { id: "interference:0:a:1".into(), option: String::new() }];
        assert!(matches!(step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_bad, true), ActStep::Refused { index: 2, ref reason } if reason.contains("zz")));

        // (5) Fizzled open cast with an unreached interference answer -> refused on Done; an unreached probe resolves cleanly.
        let mut dead_target = st.clone();
        (dead_target.alive[2], dead_target.positions[2], dead_target.wounds[2]) = (0, Vec::new(), Vec::new());
        let fizz = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("bh".into(), 1)])], ..bolt(0) };
        let t_fizz_ans = vec![Begin, intent(HOLD, None), Input::Cast(fizz.clone()), Input::Choice { id: "interference:0:a:1".into(), option: "1".into() }];
        assert!(matches!(step_activation(&statics, &dead_target, "a", &Terrain::default(), seams(), &t_fizz_ans, true), ActStep::Refused { index: 3, ref reason } if reason.contains("no interference choice is open")));
        let t_fizz_probe = vec![Begin, intent(HOLD, None), Input::Cast(fizz), Input::Choice { id: "interference:0:a:1".into(), option: String::new() }];
        assert!(matches!(step_activation(&statics, &dead_target, "a", &Terrain::default(), seams(), &t_fizz_probe, true), ActStep::Done { .. }));
    }

    // ---- step 12: cancel ----

    /// The one cancel sentence (O15 (3)); `side` is the unit's player slot.
    fn cancel_line(name: &str, side: i64) -> LogLine {
        LogLine { rule: "activation_cancel", category: Category::Movement, side, text: format!("{name} cancelled its activation - back at its start."), detail: None }
    }

    /// A cancel before the first die ends the activation with exactly that line and leaves the
    /// state alone, with or without a drag or an intent in front of it (RED: cancel arm deleted ->
    /// `Refused`; cancel arm behind the resolver -> `Open`, `NeedRoll` or the O3 refusal instead).
    #[test]
    fn a_cancel_before_the_first_die_is_cancelled() {
        let (st, statics) = volley_line();
        let moved: Vec<[f64; 3]> = st.positions[0].iter().map(|p| [p[0] + 3.0 * INCHES_TO_METERS, p[1], p[2]]).collect();
        let before = st.clone();
        let ask = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), seams(), t, true);
        for t in [
            vec![Begin, Cancel],
            vec![Begin, placed(moved.clone()), Cancel],
            vec![Begin, intent(HOLD, Some("b")), Cancel],
            vec![Begin, placed(moved), intent(RUSH, Some("b")), Cancel], // the O3 refusal never shows: nothing was resolved
        ] {
            let ActStep::Cancelled { lines } = ask(&t) else { panic!("{t:?}") };
            assert_eq!(lines, vec![cancel_line("a", 0)], "{t:?}");
        }
        // the other seat's unit: its own name and player slot on the line
        let ActStep::Cancelled { lines } = step_activation(&statics, &st, "b", &Terrain::default(), seams(), &[Begin, Cancel], true) else { panic!("b") };
        assert_eq!(lines, vec![cancel_line("b", 1)]);
        assert_eq!(st, before, "the caller's state is untouched");
    }

    /// After the first die a cancel stays refused with rule 4's sentence.
    #[test]
    fn a_cancel_after_the_first_die_is_refused() {
        let (st, statics) = volley_line();
        let t = [Begin, intent(HOLD, Some("b")), Faces(vec![5, 5, 5, 5]), Cancel];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
            ActStep::Refused { index, reason } => assert_eq!((index, reason.as_str()), (3, "cancel is not possible after the first die")),
            other => panic!("expected rule 4, got {other:?}"),
        }
    }
    /// The delta of a plain Hold+shoot names exactly the models that died: as many as the target
    /// lost, and every survivor is an untouched start position (RED: `removed = 0..n_dead`).
    #[test]
    fn the_delta_names_the_models_that_died_and_nothing_else() {
        let (st, statics) = volley_line();
        let (mut hit, mut first_alive) = (0, 0);
        for seed in 0..200i64 {
            let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let ActStep::Done { state, .. } = got else { panic!("seed {seed}: {got:?}") };
            let d = delta_of(&st, &state);
            assert!(d.iter().all(|x| x.key == "b"), "seed {seed}: only the target changes: {d:?}");
            let lost = st.alive[2] - state.alive[2];
            let Some(b) = d.first() else {
                assert_eq!((lost, state.shaken[2]), (0, false), "seed {seed}: a changed target must have a delta");
                continue;
            };
            assert_eq!((b.removed.len() as i64, b.alive, b.shaken, b.moved, b.unknown), (lost, state.alive[2], state.shaken[2], false, false), "seed {seed}");
            for (i, p) in st.positions[2].iter().enumerate() {
                assert_eq!(b.removed.contains(&i), !state.positions[2].contains(p), "seed {seed}: slot {i}");
            }
            assert!(state.positions[2].iter().all(|p| st.positions[2].contains(p)), "seed {seed}: a survivor moved");
            (hit, first_alive) = (hit + (lost > 0) as i32, first_alive + (lost > 0 && b.removed[0] > 0) as i32);
        }
        assert!(hit > 0, "fixture must kill");
        println!("delta fixture: {hit} seeds lost a model, {first_alive} of them not slot 0 first");
    }
    /// The seeded fixture kills slot 0 first on every seed, so slot order proves little there: pin
    /// the other cases by hand (RED: `removed = 0..n_dead` fails the slot-1 case).
    #[test]
    fn the_delta_tells_a_removal_from_a_move() {
        let (st, _) = volley_line();
        let one = |f: &dyn Fn(&mut State)| {
            let mut after = st.clone();
            f(&mut after);
            delta_of(&st, &after)
        };
        let shift = |p: &mut [f64; 3]| p[0] += 3.0 * INCHES_TO_METERS;
        assert_eq!(one(&|_| {}), vec![]);
        for dead in 0..2 {
            let d = one(&|s| (s.positions[2].remove(dead), s.alive[2] -= 1).1);
            assert_eq!(d.len(), 1);
            assert_eq!((d[0].key.as_str(), &d[0].removed[..], d[0].alive, d[0].moved, d[0].unknown), ("b", &[dead][..], 1, false, false));
        }
        let d = one(&|s| s.positions[0].iter_mut().for_each(shift));
        assert_eq!((d[0].key.as_str(), d[0].removed.len(), d[0].moved, d[0].unknown), ("a", 0, true, false));
        let d = one(&|s| (shift(&mut s.positions[2][0]), s.positions[2].remove(1), s.alive[2] -= 1).0);
        assert_eq!((d[0].removed.len(), d[0].moved, d[0].unknown), (0, true, true));
        assert!(one(&|s| s.moved_round[3] += 1)[0].moved);
        assert!(one(&|s| s.shaken[2] = true)[0].shaken);
    }
    /// P4.0-4d: a unit whose ONLY change is the table-owned ledger (fatigue, casts) still gets a row, and
    /// the row carries both values AFTER (RED: drop the ledger term -> no row; drop a field -> the default).
    #[test]
    fn the_delta_carries_the_ledger_a_plain_activation_cannot_change() {
        let (st, _) = volley_line();
        let one = |f: &dyn Fn(&mut State)| {
            let mut after = st.clone();
            f(&mut after);
            delta_of(&st, &after)
        };
        assert_eq!(one(&|_| {}), vec![], "no change, no row");
        let d = one(&|s| {
            s.fatigued[2] = true;
            s.casts[2] = 3;
        });
        assert_eq!(d.len(), 1);
        assert_eq!((d[0].key.as_str(), d[0].fatigued, d[0].casts), ("b", true, 3));
        assert_eq!((d[0].shaken, d[0].moved, d[0].removed.len()), (false, false, 0), "no board news");
    }
    /// P4.0-4e: a unit whose only change is a round stamp gets a row carrying all fourteen (R2's act_moved_round and 198's dash_round joined), AFTER;
    /// a core-resolved volley's rows carry them too (RED: drop the stamp term -> no row; drop a pair -> the count is 13).
    #[test]
    fn the_delta_carries_the_round_stamps() {
        let (st, statics) = volley_line();
        let mut after = st.clone();
        after.spot_round[2] = 4;
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1);
        assert_eq!(d[0].stamps.len(), 14);
        assert!(d[0].stamps.contains(&("spot_round", 4)));
        assert!(d[0].stamps.contains(&("moved_round", st.moved_round[2])));
        let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], 7);
        let ActStep::Done { state, .. } = got else { panic!("seed 7: {got:?}") };
        assert!(delta_of(&st, &state).iter().all(|x| x.stamps.len() == 14), "a core row carries the stamps");
    }
    /// HR-POS: a unit whose models moved carries its surviving AFTER positions in slot order (the Hit & Run step the core
    /// takes after a volley), also when it lost models; a unit that only lost models carries none, its losses ride
    /// `removed`. RED: drop the field from the push -> empty, the table's landing has nothing to put the stepped models on.
    #[test]
    fn the_delta_carries_the_stepped_positions() {
        let (st, _) = volley_line();
        let mut after = st.clone();
        for p in after.positions[0].iter_mut() {
            p[0] += 0.0762;
        }
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1, "a step is a change: {d:?}");
        assert!(d[0].moved);
        assert_eq!(d[0].positions, after.positions[0], "the stepped positions ride the row, slot by slot");
        let mut lost = st.clone();
        lost.positions[2].remove(0);
        lost.alive[2] -= 1;
        let d = delta_of(&st, &lost);
        assert_eq!((d.len(), d[0].removed.len()), (1, 1), "{d:?}");
        assert!(d[0].positions.is_empty(), "a loss is no step: {d:?}");
        // Lost a model (a Hazardous self-wound) AND stepped: the survivor's new spot rides, in order.
        let mut both = lost.clone();
        both.positions[2][0][0] += 0.0762;
        let d = delta_of(&st, &both);
        assert!(d[0].moved && d[0].unknown, "{d:?}");
        assert_eq!(d[0].positions, both.positions[2], "the survivors' stepped positions ride the row");
    }
    /// P4.0-4g: a core-resolved Versatile volley carries the latched pick in its delta (the int mode the table's
    /// `versatile_pick` Dictionary is built from). RED: drop `versatile_pick_mode` from the push -> 0, no pick.
    #[test]
    fn a_core_versatile_volley_carries_the_pick_mode() {
        let (st, mut statics) = volley_line();
        statics[0].shoot[0].versatile_attack = true;
        let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], 7);
        let ActStep::Done { state, .. } = got else { panic!("seed 7: {got:?}") };
        assert!(matches!(state.versatile_pick_mode[0], 1 | 2), "the core picked: {:?}", state.versatile_pick_mode);
        assert_eq!(state.versatile_pick_round[0], state.round);
        assert_eq!(delta_of(&st, &state)[0].versatile_pick_mode, state.versatile_pick_mode[0], "the delta carries the pick");
    }
    /// P4.0-4f: a unit whose only change is a marker pool gets a row carrying all five, AFTER; a core-resolved
    /// volley's rows carry them too (RED: drop the pool term -> no row; drop a pair -> the count is 4).
    #[test]
    fn the_delta_carries_the_marker_pools() {
        let (st, statics) = volley_line();
        let mut after = st.clone();
        after.tag_markers[2] = 2;
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1);
        assert_eq!(d[0].pools.len(), 5);
        assert!(d[0].pools.contains(&("tag_markers", 2)));
        let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], 7);
        let ActStep::Done { state, .. } = got else { panic!("seed 7: {got:?}") };
        assert!(delta_of(&st, &state).iter().all(|x| x.pools.len() == 5), "a core row carries the pools");
    }

    /// A unit whose only change is a spent feat gets a row naming the feat; a latch already spent in `before` is no news.
    /// RED: drop the `feats_used` term from the change test -> no row; drop the field from the push -> an empty list.
    #[test]
    fn the_delta_carries_the_spent_feats() {
        let (st, _) = volley_line();
        let mut after = st.clone();
        std::rc::Rc::make_mut(&mut after.feats_used)[2].push("Protection Feat".to_string());
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1, "a spent feat is a change: {d:?}");
        assert_eq!(d[0].feats_used, vec!["Protection Feat".to_string()]);
        assert!(delta_of(&st, &st).is_empty(), "no spend, no row");
        let again = delta_of(&after, &after);
        assert!(again.is_empty(), "a latch that was already spent is no news: {again:?}");
    }

    /// C-12: a unit whose only change is a Piercing-Tag latch gets a row carrying both AFTER: the bearer's
    /// once-per-game `piercing_tag_used` and the target's standing-pool flag `piercing_tag_persistent`.
    /// RED: drop a term from the change test -> no row; drop a field from the push -> the false default.
    #[test]
    fn the_delta_carries_the_piercing_tag_latches() {
        let (st, _) = volley_line();
        let mut after = st.clone();
        after.piercing_tag_used[0] = true;
        after.piercing_tag_persistent[2] = true;
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 2, "each latch is a change: {d:?}");
        assert!(d[0].piercing_tag_used, "the bearer's latch rides its row");
        assert!(!d[0].piercing_tag_persistent);
        assert!(d[1].piercing_tag_persistent, "the standing flag rides the target's row");
        assert!(!d[1].piercing_tag_used);
        assert!(delta_of(&st, &st).is_empty(), "no placement, no row");
        let again = delta_of(&after, &after);
        assert!(again.is_empty(), "a latch already closed is no news: {again:?}");
    }

    /// D19 (a): a unit whose only change is the Surprise Attack latch gets a row carrying it AFTER (`tray_surprise_attack`
    /// stamps the bearer before the candidate search, so a bearer with no target burns it too). RED: drop the change term ->
    /// no row; plant `false` in the push -> the false default.
    #[test]
    fn the_delta_carries_the_surprise_attack_latch() {
        let (st, _) = volley_line();
        let mut after = st.clone();
        after.surprise_attack_used[0] = true;
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1, "the latch is a change: {d:?}");
        assert!(d[0].surprise_attack_used, "the burned latch rides its row");
        assert!(delta_of(&st, &st).is_empty(), "no burst, no row");
        let again = delta_of(&after, &after);
        assert!(again.is_empty(), "a latch already closed is no news: {again:?}");
    }

    /// C-11: a unit whose only change is a spent Limited weapon / Storm Attack / Precision latch gets a row naming each; a name
    /// already spent in `before` is no news. RED: drop a term from the change test -> no row; drop a field from the push -> [].
    #[test]
    fn the_delta_carries_the_spent_once_lists() {
        let (st, _) = volley_line();
        for (field, set) in [("limited_used", 0), ("storm_used", 1), ("precision_used", 2)] {
            let mut after = st.clone();
            let list = match set {
                0 => &mut after.limited_used,
                1 => &mut after.storm_used,
                _ => &mut after.precision_used,
            };
            std::rc::Rc::make_mut(list)[2].push("Spent Rule".to_string());
            let d = delta_of(&st, &after);
            assert_eq!(d.len(), 1, "{field}: a spend is a change: {d:?}");
            let named = [&d[0].limited_used, &d[0].storm_used, &d[0].precision_used];
            assert_eq!(named[set], &vec!["Spent Rule".to_string()], "{field}");
            assert_eq!(named.iter().map(|l| l.len()).sum::<usize>(), 1, "{field}: only its own list names it");
            assert!(delta_of(&after, &after).is_empty(), "{field}: already spent is no news");
        }
    }
    /// C-11: a core-resolved volley of a Limited weapon spends it in the core's state and its delta says so (the table path
    /// writes it through `mark_limited_used`, a core door must land it). RED: drop `limited_used` from the push -> [].
    #[test]
    fn a_core_limited_volley_carries_its_spend() {
        let (st, mut statics) = volley_line();
        statics[0].shoot[0].limited = true;
        let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], 7);
        let ActStep::Done { state, .. } = got else { panic!("seed 7: {got:?}") };
        assert_eq!(state.limited_used[0], vec!["rifle".to_string()], "the core spent it");
        let d = delta_of(&st, &state);
        assert_eq!(d.iter().find(|x| x.key == "a").map(|x| x.limited_used.clone()), Some(vec!["rifle".to_string()]), "{d:?}");
    }

    #[test]
    fn separate_growth_wound_only_changes_return_the_total() {
        let (st, _) = volley_line();
        let mut after = st.clone();
        after.growth_regenerative_strength[2] = 5;
        let d = delta_of(&st, &after);
        assert_eq!(d.len(), 1);
        assert_eq!(d[0].growth_markers, 5);
        after.growth_markers[2] = 2;
        assert_eq!(delta_of(&st, &after)[0].growth_markers, 7);
    }

    /// C-13: a unit whose only change is its Growth marker count gets a row carrying the count AFTER; a core volley that fully
    /// destroys a target spends the kill into the shooter's counter and the row says so (the table's `_solo_growth_on_kill` did not
    /// run on that path). RED: drop the term from the change test -> no row; drop the field from the push -> 0.
    #[test]
    fn the_delta_carries_the_growth_markers() {
        let (st, mut statics) = volley_line();
        let mut after = st.clone();
        after.growth_markers[2] = 3;
        let d = delta_of(&st, &after);
        assert_eq!((d.len(), d[0].growth_markers), (1, 3), "{d:?}");
        assert!(delta_of(&st, &st).is_empty());
        statics[0].growth = vec![crate::unit::GrowthRule { name: "Frenzy".into(), on_kill: true, max_markers: 2, ..Default::default() }];
        let mut st = st;
        (st.wounds[2], statics[2].wounds_max, statics[2].ctx.tough) = (vec![1, 1], vec![1, 1], 1);
        let mut kills = 0;
        for seed in 0..40i64 {
            let (got, _) = drive(&statics, &st, vec![Begin, intent(HOLD, Some("b"))], seed);
            let ActStep::Done { state, .. } = got else { panic!("seed {seed}: {got:?}") };
            if state.alive[2] == 0 {
                kills += 1;
                assert_eq!(state.growth_markers[0], 1, "seed {seed}: the kill banks a marker");
                assert_eq!(delta_of(&st, &state).iter().find(|x| x.key == "a").map(|x| x.growth_markers), Some(1), "seed {seed}");
            }
        }
        assert!(kills > 0, "no seed destroyed the target: the volley proves nothing");
    }

    fn once_buff(name: &str, scope: &str, once: bool) -> LiveMod {
        LiveMod {
            hit_mod: 1, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
            grants_rule: "".into(), scope: scope.into(), model: false, attackers: false, once, game: false, name: name.into(),
        }
    }
    /// C-15: a unit whose only change is a spent once buff gets a row naming it (name, scope); a buff it still holds, a round buff
    /// and a buff the core ADDED are no spend. A core volley spends the shooter's own once hit mod and says so.
    /// RED: drop the `buffs` term from the change test -> no row; drop the field from the push -> [].
    #[test]
    fn the_delta_carries_the_spent_once_buffs() {
        let (mut st, statics) = volley_line();
        st.buffs[0] = vec![once_buff("Fury", "shooting", true), once_buff("Fury", "shooting", true), once_buff("Round", "", false)];
        let mut after = st.clone();
        after.buffs[0].remove(0);
        let d = delta_of(&st, &after);
        assert_eq!((d.len(), d[0].buffs_spent.clone()), (1, vec![("Fury".to_string(), "shooting".to_string())]), "{d:?}");
        after.buffs[0] = vec![once_buff("Fury", "shooting", true)];
        let d = delta_of(&st, &after);
        assert_eq!(d[0].buffs_spent.len(), 1, "one Fury is spent and one kept; the removed round buff is no spend: {d:?}");
        let mut added = st.clone();
        added.buffs[0].push(once_buff("New", "melee", true));
        assert!(delta_of(&st, &added)[0].buffs_spent.is_empty(), "an addition is not a spend");
        let (got, _) = drive(&statics, &{ let mut s = st.clone(); s.buffs[0] = vec![once_buff("Fury", "shooting", true)]; s }, vec![Begin, intent(HOLD, Some("b"))], 7);
        let ActStep::Done { state, .. } = got else { panic!("seed 7: {got:?}") };
        assert!(state.buffs[0].is_empty(), "the core spent the once hit mod on its volley");
    }

    // ---- step 14: allowance and move check ----

    use crate::state::{Bands, Roster};
    use std::rc::Rc;

    mod speed_debuff_move {
        include!("tests/speed_debuff_move.rs");
    }

    /// `four_unit_line` with its roster indexed; every unit reads the one static "Squad". Unit "a"
    /// is one model at the origin.
    fn squad_line() -> (State, Vec<UnitStatic>) {
        let mut st = crate::sim::tests::four_unit_line();
        let keys = st.roster.keys.clone();
        st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0; 4] });
        (st, vec![UnitStatic { name: "Squad".into(), ..Default::default() }])
    }

    /// Unit "a"'s one model dropped `d` inches east of its start.
    fn east(d: f64) -> Vec<[f64; 3]> {
        vec![[d * INCHES_TO_METERS, 0.0, 0.0]]
    }

    fn check(st: &State, statics: &[UnitStatic], mode: i64, placed: Vec<[f64; 3]>, enforce: bool) -> Check {
        check_move(statics, st, 0, seams(), &Terrain::default(), &Drop { mode, placed, ..Default::default() }, enforce)
    }

    fn refusal(reason: &str) -> Check {
        Check::Refused { reason: reason.to_string() }
    }

    const OK: Check = Check::Ok { lines: Vec::new() };

    #[test]
    fn teleport_reach_after_exit_uses_the_action_the_unit_took() {
        assert_eq!(teleport_reach_in("Teleport", HOLD, false, 199), 0.0);
        assert_eq!(teleport_reach_in("Teleport", HOLD, true, 199), 3.0);
        assert_eq!(teleport_reach_in("Teleport", RUSH, true, 199), 3.0);
        assert_eq!(teleport_reach_in("Teleport", RUSH, false, 199), 6.0);
        assert_eq!(teleport_reach_in("Teleport", RUSH, true, 198), 6.0);
        assert_eq!(teleport_reach_in("Ethereal", RUSH, true, 199), 6.0);
    }

    #[test]
    fn a_drop_after_the_exit_from_a_transport_is_refused_from_199() {
        let (st, statics) = squad_line();
        let drop = Drop { mode: ADVANCE, placed: east(1.0), exited: true, ..Default::default() };
        let at = |seams: Seams, enforce: bool| check_move(&statics, &st, 0, seams, &Terrain::default(), &drop, enforce);
        assert_eq!(at(seams(), true), refusal(&exited_refusal("Squad")), "one inch is already a second move");
        assert_eq!(at(seams(), false), OK, "Enforce Movement Limit off stays the escape hatch");
        assert_eq!(at(Seams { rules_epoch: 198, ..seams() }, true), OK, "198 replays");
    }

    #[test]
    fn a_unit_that_exited_cannot_charge_and_never_holds_from_199() {
        let (st, statics) = squad_line();
        let step = |seams: Seams, kind: i64, exited: bool| {
            let mut t = vec![Input::Begin];
            if exited { t.push(Input::Exited); }
            t.push(Input::Intent { kind, shoot: None, split: None, charge: (kind == CHARGE).then(|| "b".into()), no_step: false, no_defender_step: false, teleport: None });
            step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true)
        };
        let said = |s: ActStep| matches!(s, ActStep::Refused { reason, .. } if reason == exited_refusal("Squad"));
        assert!(said(step(seams(), CHARGE, true)), "the exit was the move");
        assert!(!said(step(seams(), CHARGE, false)), "a unit that only rode along may charge");
        assert!(!said(step(Seams { rules_epoch: 198, ..seams() }, CHARGE, true)), "198 replays");
    }

    #[test]
    fn a_plain_unit_s_allowance_is_its_printed_band() {
        let (st, statics) = squad_line();
        let want = Allowance { advance: 6.0, rush: 12.0, charge: 12.0, widened_by: vec![] };
        assert_eq!(allowance(&statics, &st, 0, seams(), &Terrain::default()), want);
    }

    /// A placed CHARGE is held to its band against the enemy it touches: Versatile Reach adds its 2" there and nowhere else, the
    /// rolled inches come on top, Melee Shrouding cuts a player's drop but never the step, and the drag cap is the longest of
    /// these bands. RED: the plain band for every drop -> 13" into contact refused; the bonus without the contact test ->
    /// 13" into the open accepted; the cut in the step too -> a recorded 11" charge refused.
    #[test]
    fn a_placed_charge_is_held_to_its_band_against_the_enemy_it_touches() {
        let (mut st, mut statics) = squad_line();
        let b = st.roster.index["b"];
        st.player = (0..st.units()).map(|u| i64::from(u == b)).collect();
        for u in 0..st.units() { st.positions[u] = vec![[0.0, 0.0, if u == b { 0.0 } else { u as f64 }]]; st.alive[u] = i64::from(u == 0 || u == b); }
        statics[0].melee = vec![ShootProfile::default()];
        let base = 2.0 * crate::menu::DEFAULT_BASE_RADIUS_M;
        st.radii = Rc::new(vec![vec![base / 2.0]; st.units()]);
        // (-1 refused, else the lines of the accepted drop; the drag cap)
        let at = |st: &mut State, statics: &[UnitStatic], gap_in: f64, side: bool, bounding_in: f64, target: Option<usize>| {
            st.positions[b] = vec![[gap_in * INCHES_TO_METERS + base, 0.0, 0.0]];
            let d = gap_in * INCHES_TO_METERS;
            let drop = Drop { mode: CHARGE, placed: vec![if side { [0.0, 0.0, d] } else { [d, 0.0, 0.0] }], bounding_in: bounding_in.into(), target, ..Default::default() };
            let said = match check_move(statics, st, 0, seams(), &Terrain::default(), &drop, true) { Check::Ok { lines } => lines.len() as i64, _ => -1 };
            (said, charge_most(statics, st, 0, bounding_in, seams(), &Terrain::default()))
        };
        assert_eq!(at(&mut st, &statics, 13.0, false, 0.0, None), (-1, 12.0), "no rule");
        assert_eq!((at(&mut st, &statics, 13.0, false, 1.0, None), at(&mut st, &statics, 13.0, true, 1.0, None)), ((0, 13.0), (0, 13.0)), "a rolled inch counts anywhere");
        statics[0].versatile_reach_charge_in = Some(2.0);
        assert_eq!(at(&mut st, &statics, 13.0, false, 0.0, None), (1, 14.0), "13\" into contact, one line names the pick");
        assert_eq!(at(&mut st, &statics, 13.0, false, 0.0, Some(b)), (0, 14.0), "the step does not say it again");
        assert_eq!(at(&mut st, &statics, 13.0, true, 0.0, None), (-1, 14.0), "13\" into the open");
        assert_eq!(at(&mut st, &statics, 14.5, false, 0.0, None), (-1, 12.0), "past the bonus");
        assert_eq!(at(&mut st, &statics, 15.5, false, 2.0, None), (1, 16.0), "12\" + 2\" rolled + 2\"");
        assert_eq!(at(&mut st, &statics, 11.0, false, 0.0, None), (0, 12.0), "within the band nothing is picked");
        st.shroud[b] = Some([3.0, 6.0]);
        assert_eq!(at(&mut st, &statics, 11.0, false, 0.0, None), (-1, 9.0), "Melee Shrouding cuts the drop to 9\"");
        assert_eq!(at(&mut st, &statics, 11.0, false, 0.0, Some(b)).0, 0, "the step judges what a drop accepted");
    }

    /// A drop may touch two enemies and is held to the longer of the two bands. The enemy the player then names holds it to the
    /// band against that one. RED: without the cut for a `named` target an 11" charge at the shrouded enemy (9") goes through.
    #[test]
    fn a_drop_that_touches_two_enemies_is_held_to_the_band_of_the_one_the_player_names() {
        let (mut st, mut statics) = squad_line();
        let b = st.roster.index["b"];
        let (veiled, c) = st.roster.index.iter().map(|(k, &i)| (k.to_string(), i)).find(|(_, i)| ![0, b].contains(i)).unwrap();
        let (base, d) = (2.0 * crate::menu::DEFAULT_BASE_RADIUS_M, 11.0 * INCHES_TO_METERS);
        st.player = (0..st.units()).map(|u| i64::from(u == b || u == c)).collect();
        for u in 0..st.units() { st.positions[u] = vec![[0.0, 0.0, -1.0]]; st.alive[u] = i64::from([0, b, c].contains(&u)); }
        (st.positions[0], st.positions[b], st.positions[c]) = (vec![[0.0; 3]], vec![[d + base, 0.0, 0.0]], vec![[d, 0.0, base]]);
        st.radii = Rc::new(vec![vec![base / 2.0]; st.units()]);
        st.shroud[c] = Some([3.0, 6.0]);
        statics[0].melee = vec![ShootProfile::default()];
        let drop = || Drop { mode: CHARGE, placed: vec![[d, 0.0, 0.0]], ..Default::default() };
        let check = |drop: Drop| check_move(&statics, &st, 0, seams(), &Terrain::default(), &drop, true);
        assert_eq!(check(drop()), OK, "12\" against the plain enemy");
        assert_eq!(check(drop().against(&st, "b", seams())), OK, "the plain enemy named");
        let said = format!("{}: a model moved 11.0\" - the Charge allowance is 9.0\" against {}.", statics[0].name, statics[st.roster.profile[c]].name);
        assert_eq!(check(drop().against(&st, &veiled, seams())), refusal(&said), "the shrouded enemy named");
        assert_eq!(check(Drop { target: Some(c), ..drop() }), OK, "a recorded step is not refused by the cut");
    }

    /// The AI activation's bands door adds what the activation chose (Bounding inches, the spent Speed Feat, the Versatile
    /// Reach pick) and what its target carries (the Rapid Charge Mark, Melee Shrouding gone once a 3.6.1 not-moved target
    /// moved), never its own feat or witness pick (RED: drop the `feat`/`vr` override -> the core's endgame feat and VR
    /// witness; drop the `moved` read -> 6.0 for the moved target).
    #[test]
    fn the_activation_bands_take_the_choices_and_read_the_target() {
        let (mut st, mut statics) = squad_line();
        let b = st.roster.index["b"];
        let ab = |st: &State, statics: &[UnitStatic], bounding, feat, vr| activation_bands(statics, st, 0, b, bounding, feat, vr, seams(), &Terrain::default());
        let plain = ab(&st, &statics, 0.0, [0.0, 0.0], 0.0);
        assert_eq!(plain.gather, [6.0, 12.0]);
        assert_eq!((plain.advance, plain.rush, plain.reach, plain.charge, plain.charge_band, plain.shroud), (6.0, 12.0, 12.0, 12.0, 12.0, None));
        let chose = ab(&st, &statics, 3.0, [2.0, 4.0], 2.0);
        assert_eq!(chose.gather, plain.gather, "Bounding and a spent feat must never widen the gather");
        assert_eq!((chose.advance, chose.rush, chose.reach, chose.charge), (11.0, 19.0, 21.0, 21.0), "D3 3 + feat 2/4 + VR 2 on the charge");
        statics[0].rapid_charge_grant_in = 4.0;
        st.buffs[b].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
            range_in: 0, grants_rule: Rc::from("Rapid Charge"), scope: Rc::from(""), model: false, attackers: true, once: true, game: false, name: Rc::from("World of Pain") });
        st.shroud[b] = Some([3.0, 6.0]);
        let marked = ab(&st, &statics, 0.0, [0.0, 0.0], 0.0);
        assert_eq!(marked.gather, plain.gather, "charge-only modifiers leave both gather bands alone");
        assert_eq!((marked.reach, marked.rapid_mark, marked.charge, marked.charge_band, marked.shroud), (12.0, 4.0, 16.0, 13.0, Some([3.0, 6.0])));
        let preview = activation_bands(&statics, &st, 0, None, 3.0, [2.0, 4.0], 2.0, seams(), &Terrain::default());
        assert_eq!(preview, chose, "an unselected target contributes neither Rapid Charge Mark nor Melee Shrouding");
        statics[0].melee_shroud_unmoved = true;
        st.act_moved_round[b] = st.round;
        assert_eq!(ab(&st, &statics, 0.0, [0.0, 0.0], 0.0).charge_band, 16.0, "3.6.1: the moved target's shrouding is gone");
        assert!(plain.lines.is_empty(), "no band verdict to log: {:?}", plain.lines);
        statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
        assert_eq!(ab(&st, &statics, 0.0, [0.0, 0.0], 0.0).lines, ["Ethereal: not placed — no movement penalty this activation"]);
    }

    /// The table's charge reads outside `_act` ask `charge_vs`: the caller's band plus the target's Rapid Charge grant as the
    /// core's charge reads it (a Mark's scope "melee" record and a spell debuff's scope-less one), then Melee Shrouding, gone
    /// for a 3.6.1 not-moved target that moved (RED: drop the grant -> 12.0 / 9.0; drop the shroud -> 16.0 unmoved).
    #[test]
    fn a_charge_band_against_a_target_reads_its_grant_and_its_shrouding() {
        let (mut st, mut statics) = squad_line();
        let b = st.roster.index["b"];
        let epoch = seams().rules_epoch;
        assert_eq!(charge_vs(&statics, &st, 0, b, 12.0, epoch), ChargeVs { rapid_mark: 0.0, charge: 12.0, charge_band: 12.0, shroud: None, versatile: 0.0,
            models: Vec::new(), own: Vec::new(), picked: Vec::new(), gap: None });
        statics[0].rapid_charge_grant_in = 4.0;
        for (scope, name) in [("", "World of Pain"), ("melee", "Rapid Charge Mark")] {
            st.buffs[b] = vec![crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
                move_mod: 0, range_in: 0, grants_rule: Rc::from("Rapid Charge"), scope: Rc::from(scope), model: false, attackers: true, once: true,
                game: false, name: Rc::from(name) }];
            let got = charge_vs(&statics, &st, 0, b, 12.0, epoch);
            assert_eq!((got.rapid_mark, got.charge, got.charge_band), (4.0, 16.0, 16.0), "{name}");
        }
        st.shroud[b] = Some([3.0, 6.0]);
        assert_eq!(charge_vs(&statics, &st, 0, b, 12.0, epoch).charge_band, 13.0, "Melee Shrouding -3\"");
        assert_eq!(charge_vs(&statics, &st, 0, b, 5.0, epoch).charge_band, 6.0, "the 6\" floor");
        statics[0].melee_shroud_unmoved = true;
        st.act_moved_round[b] = st.round;
        assert_eq!(charge_vs(&statics, &st, 0, b, 12.0, epoch).charge_band, 16.0, "3.6.1: the moved target's shrouding is gone");
        assert_eq!(charge_vs(&statics, &st, 0, b, 12.0, crate::acts::EPOCH_110_EDITION_361 - 1).charge_band, 13.0, "before 3.6.1 it stays (the Mark reads at every epoch since 66)");
    }

    #[test]
    fn a_missed_charge_keeps_its_inches_and_ends_as_a_rush() {
        let (mut st, statics) = squad_line();
        st.bands[0].charge = Some(16.0);
        let end = |st: &State, inches, missed, enforce| {
            let mut t = vec![Begin, placed(east(inches))];
            if missed { t.push(Input::MissedCharge(None)); }
            t.push(intent(RUSH, None));
            step_activation(&statics, st, "a", &Terrain::default(), seams(), &t, enforce)
        };
        assert!(matches!(end(&st, 15.0, false, true), ActStep::Refused { index: 1, .. }), "ordinary Rush");
        assert!(matches!(end(&st, 17.0, true, true), ActStep::Refused { index: 1, .. }), "beyond Charge");
        let landed = |answer| match answer {
            ActStep::Done { state, lines, .. } => (state, lines),
            other => panic!("expected End, got {other:?}"),
        };
        let walked = landed(end(&st, 15.0, true, true));
        assert_eq!(landed(end(&st, 15.0, true, false)), walked);
        assert!(landed(end(&st, 17.0, true, false)).1.iter().any(|l| l.rule == "move_overrun"));
        assert_eq!(landed(end(&st, 0.0, true, true)), landed(end(&st, 0.0, false, true)));
        st.bands[0].rush = 16.0;
        let mut normal = landed(end(&st, 15.0, false, true));
        normal.0.bands[0].rush = 12.0;
        assert_eq!(walked, normal);
    }

    /// Each model's horizontal straight line against the declared mode's allowance, refused with
    /// the O3 sentence when enforced (RED: drop the distance check -> 6.2" Advance and 12.2" Rush Ok).
    #[test]
    fn an_enforced_move_past_the_allowance_is_refused() {
        let (st, statics) = squad_line();
        let go = |mode, placed| check(&st, &statics, mode, placed, true);
        assert_eq!(go(ADVANCE, east(5.9)), OK);
        assert_eq!(go(ADVANCE, east(6.009)), OK, "inside the 0.01\" float noise");
        assert_eq!(go(ADVANCE, east(6.2)), refusal("Squad: a model moved 6.2\" - the Advance allowance is 6.0\"."));
        assert_eq!(go(RUSH, east(6.2)), OK);
        assert_eq!(go(RUSH, east(12.2)), refusal("Squad: a model moved 12.2\" - the Rush allowance is 12.0\"."));
        assert_eq!(go(CHARGE, east(12.2)), refusal("Squad: a model moved 12.2\" - the Charge allowance is 12.0\"."));
        assert_eq!(go(ADVANCE, vec![[0.0, 9.0 * INCHES_TO_METERS, 0.0]]), OK, "height is not horizontal");
        assert_eq!(go(HOLD, east(1.0)), refusal("movement mode not declared"));
        assert_eq!(go(ADVANCE, vec![]), refusal("placement does not match the unit's models"));
    }

    #[test]
    fn aircraft_advance_adds_thirty_even_when_shaken_from_epoch_152() {
        let (mut st, statics) = squad_line();
        let epoch = crate::acts::EPOCH_152_AIRCRAFT_ADVANCE;
        let fly = |st: &State, e, inches| go_at(st, &statics, &Terrain::default(), e, ADVANCE, east(inches)[0]);
        let old = refusal("Squad: a model moved 30.0\" - the Advance allowance is 6.0\".");
        assert_eq!(fly(&st, epoch, 30.0), old, "ordinary unit");
        st.aircraft[0] = true;
        assert_eq!(fly(&st, epoch - 1, 30.0), old);
        assert_eq!(fly(&st, epoch, 36.0), OK);
        assert_eq!(fly(&st, epoch, 37.0), refusal("Squad: a model moved 37.0\" - the Advance allowance is 36.0\"."));
        st.bands[0] = Bands { advance: 8.0, rush: 16.0, charge: None };
        let a = allowance(&statics, &st, 0, Seams { rules_epoch: epoch, ..seams() }, &Terrain::default());
        assert_eq!((a.advance, a.rush, a.charge), (38.0, 16.0, 16.0));
        assert_eq!(a.widened_by, ["Aircraft"]);

        st.bands[0] = Bands { advance: 6.0, rush: 12.0, charge: None };
        st.shaken[0] = true;
        assert_eq!(fly(&st, epoch - 1, 30.0), old);
        assert_eq!(fly(&st, epoch, 30.0), OK);
        assert_eq!(fly(&st, epoch, 31.0), refusal("Squad: a model moved 31.0\" - the Advance allowance is 30.0\"."));
    }

    /// Release pin: an Aircraft unit's Advance allowance is its own at 151 and gains 30" at 152 and at the live epoch.
    #[test]
    fn aircraft_advance_is_live_from_epoch_152_and_ordinary_at_151() {
        let (mut st, statics) = squad_line();
        st.aircraft[0] = true;
        let advance = |rules_epoch| allowance(&statics, &st, 0, Seams { rules_epoch, ..seams() }, &Terrain::default()).advance;
        assert_eq!(advance(crate::acts::EPOCH_152_AIRCRAFT_ADVANCE - 1), 6.0, "recordings through 151 keep the ordinary Advance");
        assert_eq!(advance(crate::acts::EPOCH_152_AIRCRAFT_ADVANCE), 36.0, "from 152 Aircraft add 30 inches");
        assert_eq!(advance(crate::acts::CURRENT_RULES_EPOCH), 36.0, "the live epoch ships the Aircraft Advance");
    }

    /// Release pin: an Aircraft flight may end on occupied ground from 154 and at the live epoch; 153 keeps the ground checks.
    #[test]
    fn aircraft_passage_is_live_from_epoch_154_and_ground_bound_at_153() {
        let (mut st, _) = squad_line();
        st.aircraft[0] = true;
        st.positions[0] = east(4.0);
        st.positions[2] = east(4.0);
        let t = container_board();
        let overlaps = |rules_epoch| crate::mv::legal::rest_illegal(&st, &t, &[0], rules_epoch).iter().any(|i| i.kind == "overlap");
        assert!(overlaps(crate::acts::EPOCH_154_AIRCRAFT_PASSAGE - 1), "recordings through 153 keep the ground checks");
        assert!(!overlaps(crate::acts::EPOCH_154_AIRCRAFT_PASSAGE), "from 154 an Aircraft passes over units");
        assert!(!overlaps(crate::acts::CURRENT_RULES_EPOCH), "the live epoch ships the Aircraft passage");
    }

    #[test]
    fn aircraft_passage_may_share_ground_but_not_leave_the_table() {
        let (mut st, _) = squad_line();
        st.aircraft[0] = true;
        st.positions[0] = east(4.0);
        st.positions[2] = east(4.0);
        let t = container_board();
        let illegal = |st: &State, epoch| crate::mv::legal::rest_illegal(st, &t, &[0], epoch);
        let old = illegal(&st, 153);
        assert!(old.iter().any(|i| i.kind == "overlap"));
        assert!(old.iter().any(|i| i.kind == "forbidden_rest"));
        assert!(illegal(&st, 154).is_empty());
        st.positions[0] = east(38.0);
        assert!(illegal(&st, 154).iter().any(|i| i.kind == "off_board"));
    }

    #[test]
    fn aircraft_passage_requires_an_advance() {
        let (mut st, stats) = squad_line();
        st.aircraft[0] = true;
        for kind in [HOLD, RUSH] {
            let inputs = [Begin, intent(kind, None)];
            let ask = |rules_epoch| step_activation(&stats, &st, "a", &Terrain::default(), Seams { rules_epoch, ..seams() }, &inputs, true);
            assert!(matches!(ask(153), ActStep::Done { .. }));
            assert!(matches!(ask(154), ActStep::Refused { reason, .. } if reason.contains("Aircraft")));
        }
    }

    #[test]
    fn aircraft_passage_checks_the_joined_route() {
        let (mut st, stats) = squad_line();
        st.aircraft[0] = true;
        let go = |mid, rules_epoch, enforce| check_move(&stats, &st, 0, Seams { rules_epoch, ..seams() }, &Terrain::default(),
            &Drop { mode: ADVANCE, placed: east(4.0), trails: vec![trail(&[[0.0, 0.0], mid, [4.0, 0.0]])], ..Default::default() }, enforce);
        assert_eq!(go([2.0, 0.0], 154, true), OK);
        let back = Input::Placed { pose: None, free: false, at: east(0.0), trails: vec![trail(&[[0.0, 0.0], [2.0, 0.0], [0.0, 0.0]])] };
        let steps = [Begin, back, intent(ADVANCE, None)];
        let ask = |rules_epoch| step_activation(&stats, &st, "a", &Terrain::default(), Seams { rules_epoch, ..seams() }, &steps, true);
        assert!(matches!(ask(153), ActStep::Done { .. }));
        assert!(matches!(ask(154), ActStep::Refused { reason, .. } if reason.contains("Aircraft")));
        for mid in [[2.0, 1.0], [5.0, 0.0]] {
            assert_eq!(go(mid, 153, true), OK);
            assert!(matches!(go(mid, 154, true), Check::Refused { reason } if reason.contains("Aircraft")));
            assert!(matches!(go(mid, 154, false), Check::Ok { lines } if lines.iter().any(|l| l.text.contains("Aircraft"))));
        }
    }

    #[test]
    fn aircraft_passage_ignores_climbs_difficult_and_solid_landings() {
        use crate::terrain::{CellParams, PlainTerrain, TierGrid};
        let (mut st, stats) = squad_line();
        st.aircraft[0] = true;
        let house = Terrain::build(&PlainTerrain {
            tiers: Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] }),
            solid_cells: vec![8 * 24 + 13],
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS, grid_rotation_degrees: 0.0 },
            ..Default::default()
        });
        for (t, d) in [(&house, 4.0), (&house, 8.0), (&container_board(), 36.0), (&forest_bar_board(), 8.0)] {
            let go = |e| go_at(&st, &stats, t, e, ADVANCE, east(d)[0]);
            assert!(matches!(go(153), Check::Refused { .. }), "fixture {d}");
            assert_eq!(go(154), OK);
        }
    }

    #[test]
    fn aircraft_passage_ignores_dangerous_on_a_placed_move() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, stats) = squad_line();
        st.aircraft[0] = true;
        let t = Terrain::build(&PlainTerrain {
            cells: vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]],
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS, grid_rotation_degrees: 0.0 },
            ..Default::default()
        });
        let ask = |rules_epoch| step_activation(&stats, &st, "a", &t, Seams { rules_epoch, ..seams() },
            &[Begin, placed(east(4.0)), intent(ADVANCE, None)], true);
        assert!(matches!(ask(153), ActStep::NeedRoll { kind: "dangerous", .. }));
        assert!(matches!(ask(154), ActStep::Done { .. }));
    }

    /// Heightfield plan step 13. A 4 x 4 board of 3 in cells (x, z from -6 to 6 in): the columns at x >= 0 are a 3 in tier, a
    /// ladder joins it in the row z -3..0, the rest of the border at x = 0 is a cliff. Unit "a" starts 2 in west of it.
    fn laddered_start(z_in: f64) -> (State, Vec<UnitStatic>, Terrain) {
        let (mut st, statics) = squad_line();
        st.positions[0] = vec![[-2.0 * INCHES_TO_METERS, 0.0, z_in * INCHES_TO_METERS]];
        let t = crate::terrain::tier_board_for_test(4, 4, (0..16).map(|i| if i % 4 >= 2 { 3.0 } else { 0.0 }).collect(), vec![[5, 6]]);
        (st, statics, t)
    }

    fn go_at(st: &State, statics: &[UnitStatic], t: &Terrain, epoch: u32, mode: i64, to: [f64; 3]) -> Check {
        let seams = Seams { rules_epoch: epoch, ..seams() };
        check_move(statics, st, 0, seams, t, &Drop { mode, placed: vec![to], ..Default::default() }, true)
    }

    /// Red before: the check measured the ground only, so a placement up a sheer face was accepted.
    #[test]
    fn a_placed_move_up_a_cliff_is_refused() {
        let (st, statics, t) = laddered_start(1.5);
        let to = [2.0 * INCHES_TO_METERS, 0.0, 1.5 * INCHES_TO_METERS];
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, to), refusal("Squad: cliff: no ladder here"));
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, RUSH, to), refusal("Squad: cliff: no ladder here"), "every mode");
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH - 1, ADVANCE, to), OK, "one epoch below the gate the board is flat");
        // a move that stays on the ground side of the cliff is no crossing
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, [-4.0 * INCHES_TO_METERS, 0.0, 1.5 * INCHES_TO_METERS]), OK);
    }

    /// Pins what step 11 already gives: the ladder is a climb, so 4 in of ground + 3 in of ladder is a 7 in move.
    #[test]
    fn a_placed_move_up_a_ladder_pays_3_in() {
        let (st, statics, t) = laddered_start(-1.5);
        let to = [2.0 * INCHES_TO_METERS, 0.0, -1.5 * INCHES_TO_METERS];
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, to), refusal("Squad: a model moved 7.0\" - the Advance allowance is 6.0\"."));
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, RUSH, to), OK, "the Rush band pays it");
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH - 1, ADVANCE, to), OK, "no climb below the gate: 4 in of ground");
    }

    /// Heightfield plan step 13b (lead call L-3): a drop of up to 3 in is regular movement where the book prints drops (gff,
    /// aofs) and counts its height; the mass-battle books refuse every cliff, and a drop over 3 in or a climb is refused
    /// everywhere. Unit "a" stands on the 3 in tier, 1 in east of the cliff; the row z 0..3 has no ladder.
    #[test]
    fn a_placed_drop_of_3_in_is_regular_movement_in_gff_only() {
        let (mut st, statics, t) = laddered_start(1.5);
        st.positions[0] = vec![[1.0 * INCHES_TO_METERS, 3.0 * INCHES_TO_METERS, 1.5 * INCHES_TO_METERS]];
        let to = |x_in: f64| [x_in * INCHES_TO_METERS, 0.0, 1.5 * INCHES_TO_METERS];
        let go = |st: &State, x_in: f64| go_at(st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, to(x_in));
        assert_eq!(go(&st, -1.0), refusal("Squad: cliff: no ladder here"), "gf: a cliff is impassable both ways");
        Rc::get_mut(&mut st.profiles).expect("owned").list[0].game_system = "gff".into();
        let line = LogLine { rule: "drop", category: Category::Movement, side: 0,
            text: "Squad: Drop 3 in - a drop is regular movement and counts its height".into(), detail: None };
        assert_eq!(go(&st, -1.0), Check::Ok { lines: vec![line] }, "gff: 2 in of ground + the 3 in drop = 5 in, one line");
        assert_eq!(go(&st, -3.5), refusal("Squad: a model moved 7.5\" - the Advance allowance is 6.0\"."), "4.5 in + the 3 in drop pays its height");
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH - 1, ADVANCE, to(-1.0)), OK, "below the gate the board is flat: no drop, no line");
        // the other way is a climb: refused in gff too; a 6 in face is no drop either
        let (up_st, ..) = laddered_start(1.5);
        let mut up_st = up_st;
        Rc::get_mut(&mut up_st.profiles).expect("owned").list[0].game_system = "gff".into();
        assert_eq!(go(&up_st, 2.0), refusal("Squad: cliff: no ladder here"));
        let tall = crate::terrain::tier_board_for_test(4, 4, (0..16).map(|i| if i % 4 >= 2 { 6.0 } else { 0.0 }).collect(), Vec::new());
        assert_eq!(go_at(&st, &statics, &tall, EPOCH_94_PARITY_BATCH, ADVANCE, to(-1.0)), refusal("Squad: cliff: no ladder here"), "6 in");
    }

    /// A leg through the grid vertex where the ladder ends and the cliff begins crosses no edge in the segment test; the
    /// level change on the leg still makes it a cliff. A Flying unit goes over.
    #[test]
    fn a_leg_through_a_grid_vertex_is_no_way_up_and_a_flier_ignores_cliffs() {
        let (mut st, mut statics, t) = laddered_start(-1.5);
        st.positions[0] = vec![[-1.5 * INCHES_TO_METERS, 0.0, -1.5 * INCHES_TO_METERS]];
        let to = [1.5 * INCHES_TO_METERS, 0.0, 1.5 * INCHES_TO_METERS];
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, to), refusal("Squad: cliff: no ladder here"), "through (0, 0)");
        statics[0].name = "Flier".into();
        Rc::get_mut(&mut st.profiles).expect("owned").list[0].special_rules = vec!["Flying".into()];
        assert_eq!(go_at(&st, &statics, &t, EPOCH_94_PARITY_BATCH, ADVANCE, to), OK);
    }

    /// Enforce off: the drop stands and exactly one line names the overrun (O3 verbatim).
    #[test]
    fn an_overrun_without_enforce_is_accepted_with_one_line() {
        let (st, statics) = squad_line();
        let text = "Squad: a model moved 6.2\" - the Advance allowance is 6.0\".".to_string();
        let line = LogLine { rule: "move_overrun", category: Category::Movement, side: 0, text, detail: None };
        assert_eq!(check(&st, &statics, ADVANCE, east(6.2), false), Check::Ok { lines: vec![line] });
    }

    /// Fast rides the printed band (8"/16", step 13's fixture), so it names no rule.
    #[test]
    fn a_fast_unit_moves_its_wider_band() {
        let (mut st, statics) = squad_line();
        st.bands[0] = Bands { advance: 8.0, rush: 16.0, charge: None };
        let want = Allowance { advance: 8.0, rush: 16.0, charge: 16.0, widened_by: vec![] };
        assert_eq!(allowance(&statics, &st, 0, seams(), &Terrain::default()), want);
        assert_eq!(check(&st, &statics, ADVANCE, east(7.9), true), OK);
    }

    /// A live Great Musician row (the `ev_move_grants.rs` row with `move_mod` 1) is +1" over the
    /// printed band, and the overrun line names it (RED: read `live_bands_of` -> a buff row is no
    /// grant, the no-grants shortcut answers the printed 6").
    #[test]
    fn a_great_musician_row_widens_the_allowance() {
        let (mut st, statics) = squad_line();
        st.buffs[0].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
            move_mod: 1, range_in: 0, grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from("Great Musician") });
        let a = allowance(&statics, &st, 0, seams(), &Terrain::default());
        assert_eq!((a.advance, a.rush, &a.widened_by[..]), (7.0, 13.0, &["Great Musician".to_string()][..]));
        assert_eq!(check(&st, &statics, ADVANCE, east(6.9), true), OK);
        let Check::Ok { lines } = check(&st, &statics, ADVANCE, east(7.2), false) else { panic!("enforce off accepts") };
        assert_eq!(lines.len(), 1);
        assert_eq!((lines[0].text.as_str(), lines[0].detail.as_deref()), ("Squad: a model moved 7.2\" - the Advance allowance is 7.0\".", Some("Great Musician")));
    }

    /// A trail in world XZ metres from inch points.
    fn trail(points: &[[f64; 2]]) -> Vec<[f64; 2]> {
        points.iter().map(|p| [p[0] * INCHES_TO_METERS, p[1] * INCHES_TO_METERS]).collect()
    }

    /// With a trail of 2+ points the check measures the walked path, which must run from the
    /// model's start to its placed position (RED: measure the chord when a trail exists -> the
    /// 4"+4" walk, chord 5.66", turns Ok; skip the start check -> the 1"-off trail, 5.1" long, Ok).
    #[test]
    fn the_check_measures_the_walked_path() {
        let (st, statics) = squad_line();
        let go = |placed: Vec<[f64; 3]>, trails: Vec<Vec<[f64; 2]>>| {
            check_move(&statics, &st, 0, seams(), &Terrain::default(), &Drop { mode: ADVANCE, placed, trails, ..Default::default() }, true)
        };
        let corner = vec![[4.0 * INCHES_TO_METERS, 0.0, 4.0 * INCHES_TO_METERS]];
        assert_eq!(go(corner.clone(), vec![trail(&[[0.0, 0.0], [4.0, 0.0], [4.0, 4.0]])]), refusal("Squad: a model moved 8.0\" - the Advance allowance is 6.0\"."));
        assert_eq!(go(corner.clone(), vec![]), OK, "no trail: the chord, 5.66\"");
        assert_eq!(go(corner, vec![trail(&[[4.0, 4.0]])]), OK, "one point is no path: the chord");
        assert_eq!(go(east(5.9), vec![trail(&[[0.0, 0.0], [5.9, 0.0]])]), OK);
        assert_eq!(go(east(6.2), vec![]), refusal("Squad: a model moved 6.2\" - the Advance allowance is 6.0\"."));
        let mismatch = refusal("trail does not match the placed model");
        assert_eq!(go(east(5.0), vec![trail(&[[0.0, 1.0], [5.0, 0.0]])]), mismatch, "starts 1\" off the start");
        assert_eq!(go(east(5.0), vec![trail(&[[0.0, 0.0], [4.0, 0.0]])]), mismatch, "ends 1\" short of the placement");
    }

    /// The move door lands a full-band mover up to `DOOR_BAND_SLACK_IN` past its band (the trim's slack plus the gate's
    /// packed-contact displacement). The step's check (`check_landed_move`) accepts that landing and nothing longer (RED on
    /// the old 0.01" bound: the 6.05" trail is refused and the AI's volley after a landed move is held). A player's own drop
    /// (`check_move`) keeps the tight bound: 6.05" on a 6" band is refused (RED: route it through the door's slack).
    #[test]
    fn a_door_landed_trail_is_inside_the_allowance_and_a_players_drop_is_not() {
        let (st, statics) = squad_line();
        let drop = |d: f64| Drop { mode: ADVANCE, placed: east(d), trails: vec![trail(&[[0.0, 0.0], [d, 0.0]])], ..Default::default() };
        let landed = |d: f64, enforce| check_landed_move(&statics, &st, 0, seams(), &Terrain::default(), &drop(d), enforce);
        let dragged = |d: f64, enforce| check_move(&statics, &st, 0, seams(), &Terrain::default(), &drop(d), enforce);
        let over = |x: &str| refusal(&format!("Squad: a model moved {x}\" - the Advance allowance is 6.0\"."));
        assert_eq!(landed(6.05, true), OK, "the gate's 0.05\" displacement of a full-band mover");
        assert_eq!(landed(6.0 + DOOR_BAND_SLACK_IN, true), OK, "the door's furthest landing");
        assert_eq!(landed(6.0 + DOOR_BAND_SLACK_IN, false), OK, "and no overrun line for it");
        assert_eq!(landed(6.08, true), over("6.1"), "past the door's slack");
        assert_eq!(dragged(6.05, true), over("6.1"), "a player's drop: no door slack");
        assert_eq!(dragged(6.009, true), OK, "float noise only");
        assert!(matches!(dragged(6.05, false), Check::Ok { lines } if lines.len() == 1), "unenforced: the overrun line stays");
    }

    /// An Ethereal unit the table already placed this activation (`teleport_used`): its trail ends where the walk ended and
    /// the model stands up to 6" further on; the walk is measured, the hop is held to the reach (RED on the old check: the
    /// hop reads "trail does not match the placed model" and the AI's volley is held). Without the latch, past the reach,
    /// or for a plain Teleport off an Advance past its 3" reach, the mismatch still refuses.
    #[test]
    fn a_teleported_model_stands_off_its_trail_end() {
        let (mut st, mut statics) = squad_line();
        let go = |st: &State, statics: &[UnitStatic], mode, placed: Vec<[f64; 3]>| {
            let trails = vec![trail(&[[0.0, 0.0], [4.0, 0.0]])];
            check_move(statics, st, 0, seams(), &Terrain::default(), &Drop { mode, placed, trails, ..Default::default() }, true)
        };
        let mismatch = refusal("trail does not match the placed model");
        statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
        assert_eq!(go(&st, &statics, ADVANCE, east(9.0)), mismatch, "no latch: the table did not place it");
        st.teleport_used[0] = true;
        assert_eq!(go(&st, &statics, ADVANCE, east(9.0)), OK, "4\" walked, placed 5\" on");
        assert_eq!(go(&st, &statics, ADVANCE, vec![[4.0 * INCHES_TO_METERS, 0.0, 6.0 * INCHES_TO_METERS]]), OK, "6\" sideways");
        assert_eq!(go(&st, &statics, ADVANCE, east(10.2)), mismatch, "6.2\" past the walk's end");
        statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Teleport".into(), standalone_reposition: false });
        assert_eq!(go(&st, &statics, ADVANCE, east(9.0)), mismatch, "Teleport reaches 3\" off an Advance");
        assert_eq!(go(&st, &statics, RUSH, east(9.0)), OK, "and 6\" off a Rush");
    }

    /// `mv::step`'s climb board: one long container, x 3..6", z -18..18", on a 6x4 ft table; its two
    /// long edges are 2.5" climbs from epoch 73, priced from epoch 74.
    fn container_board() -> Terrain {
        use crate::terrain::{CellParams, Obb, PlainTerrain};
        let e = |ax: f64, az: f64, bx: f64, bz: f64| [[ax * INCHES_TO_METERS, az * INCHES_TO_METERS], [bx * INCHES_TO_METERS, bz * INCHES_TO_METERS]];
        Terrain::build(&PlainTerrain {
            cells: (9..=20).map(|j| [16.0, j as f64, crate::terrain::CONTAINER as f64]).collect(),
            sandbox: Vec::<Obb>::new(),
            pieces: Vec::new(),
            containers: Vec::new(),
            walls: vec![e(3.0, -18.0, 6.0, -18.0), e(6.0, -18.0, 6.0, 18.0), e(6.0, 18.0, 3.0, 18.0), e(3.0, 18.0, 3.0, -18.0)],
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS },
            ..Default::default()
        })
    }

    /// A trail that walks 4.0" east from the origin climbs onto the container over one edge: 4.0 +
    /// 2.5 = 6.5" (RED: skip the climb sum -> 4.0", Advance Ok; ignore Flying -> the Flying case
    /// refused). Epoch 73 has the ledge but does not price it, as for the AI.
    #[test]
    fn check_pays_the_climb() {
        let (mut st, statics) = squad_line();
        let t = container_board();
        let go = |st: &State, mode, epoch| {
            let drop = Drop { mode, placed: east(4.0), trails: vec![trail(&[[0.0, 0.0], [4.0, 0.0]])], ..Default::default() };
            check_move(&statics, st, 0, Seams { rules_epoch: epoch, ..seams() }, &t, &drop, true)
        };
        assert_eq!(go(&st, ADVANCE, 75), refusal("Squad: a model moved 6.5\" - the Advance allowance is 6.0\"."));
        assert_eq!(go(&st, RUSH, 75), OK);
        assert_eq!(go(&st, ADVANCE, 73), OK, "epoch 73: the ledge is not priced");
        let mut p = st.profiles.list[0].clone();
        p.special_rules.push("Flying".into());
        st.profiles = Rc::new(crate::state::Profiles { list: vec![p], index: Default::default() });
        assert_eq!(go(&st, ADVANCE, 75), OK, "Flying climbs nothing");
    }

    /// `sim::tests::forest_bar_board`: a 72" x 48" board with Difficult forest at x 3..6", z -3..3".
    fn forest_bar_board() -> Terrain {
        use crate::terrain::{CellParams, PlainTerrain, FOREST};
        let cells = vec![[16.0, 14.0, FOREST as f64], [16.0, 15.0, FOREST as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() })
    }

    /// RUSH: model A's trail clips the forest, so EVERY model is capped at 6" and B's 8" in the open
    /// is refused (RED: cap only the model whose trail crosses -> B's 8" passes; drop the Strider
    /// exemption -> the Strider case refused). A trail that stops short of the forest caps nothing.
    #[test]
    fn check_difficult_caps_every_model() {
        let (mut st, statics) = squad_line();
        st.positions[0] = vec![[0.0; 3], [0.0, 0.0, 6.0 * INCHES_TO_METERS]];
        Rc::make_mut(&mut st.radii)[0] = vec![INCHES_TO_METERS; 2];
        let t = forest_bar_board();
        let go = |st: &State, a: f64, b: f64, enforce| {
            let placed = vec![[a * INCHES_TO_METERS, 0.0, 0.0], [b * INCHES_TO_METERS, 0.0, 6.0 * INCHES_TO_METERS]];
            let trails = vec![trail(&[[0.0, 0.0], [a, 0.0]]), trail(&[[0.0, 6.0], [b, 6.0]])];
            check_move(&statics, st, 0, seams(), &t, &Drop { mode: RUSH, placed, trails, ..Default::default() }, enforce)
        };
        let over = "Squad: a model moved 8.0\" - the Rush allowance is 6.0\" in Difficult terrain.";
        assert_eq!(go(&st, 5.0, 8.0, true), refusal(over));
        assert_eq!(go(&st, 5.9, 5.9, true), OK);
        assert_eq!(go(&st, 1.5, 8.0, true), OK, "A stops short of the forest: no cap");
        let Check::Ok { lines } = go(&st, 5.0, 8.0, false) else { panic!("enforce off accepts") };
        assert_eq!((lines.len(), lines[0].text.as_str(), lines[0].detail.as_deref()), (1, over, Some("Difficult terrain")));
        let mut debuffed = st.clone();
        debuffed.buffs[0].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
            move_mod: 0, range_in: 0, grants_rule: Rc::from("Difficult Terrain"), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from("Debuff") });
        assert_eq!(go(&debuffed, 1.5, 8.0, true), refusal(over), "the carried debuff caps without forest");
        let mut p = st.profiles.list[0].clone();
        p.special_rules.push("Strider".into());
        st.profiles = Rc::new(crate::state::Profiles { list: vec![p], index: Default::default() });
        let Check::Ok { lines } = go(&st, 5.0, 8.0, true) else { panic!("Strider ignores Difficult") };
        assert_eq!(lines.iter().map(|l| l.text.as_str()).collect::<Vec<_>>(), ["Strider: Squad moves 8.0\" through Difficult terrain, not held to 6\""]);
    }

    /// The last `Placed`'s walked paths reach the move check: a 4"+4" walk (chord 5.66") is refused
    /// at that `Placed` (RED: build the check's `Drop` without them -> the chord passes, `Done`).
    #[test]
    fn step_activation_checks_the_last_placement_s_trails() {
        let (st, statics) = squad_line();
        let walk = Input::Placed { pose: None, free: false, at: vec![[4.0 * INCHES_TO_METERS, 0.0, 4.0 * INCHES_TO_METERS]], trails: vec![trail(&[[0.0, 0.0], [4.0, 0.0], [4.0, 4.0]])] };
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &[Begin, walk, intent(ADVANCE, None)], true) {
            ActStep::Refused { index, reason } => assert_eq!((index, reason.as_str()), (1, "Squad: a model moved 8.0\" - the Advance allowance is 6.0\".")),
            other => panic!("expected the walked-path refusal, got {other:?}"),
        }
    }

    /// The activation checks its last placement: an enforced overrun is refused at that `Placed`
    /// (RED: skip the check in `step_activation` -> the moving shot resolves on to the resolver's
    /// `Refused { index: 3, "MovedShootLos" }`, this fixture carries no LOS). Without a shot, enforce
    /// off resolves with the overrun line first, and a move inside the band is the same either way.
    #[test]
    fn step_activation_checks_the_last_placement() {
        let (st, statics) = squad_line();
        let ask = |d: f64, shoot, enforce| step_activation(&statics, &st, "a", &Terrain::default(), seams(), &[Begin, placed(east(d)), intent(ADVANCE, shoot)], enforce);
        match ask(6.2, Some("b"), true) {
            ActStep::Refused { index, reason } => assert_eq!((index, reason.as_str()), (1, "Squad: a model moved 6.2\" - the Advance allowance is 6.0\".")),
            other => panic!("expected the overrun refusal, got {other:?}"),
        }
        let r = ask(6.2, None, false);
        let ActStep::Done { lines, .. } = r else { panic!("enforce off resolves: {r:?}") };
        assert_eq!(lines.iter().filter(|l| l.rule == "move_overrun").count(), 1);
        assert_eq!(lines[0].rule, "move_overrun");
        let (ActStep::Done { state: a, lines: la, .. }, ActStep::Done { state: b, lines: lb, .. }) = (ask(5.9, None, true), ask(5.9, None, false)) else { panic!("5.9\" resolves") };
        assert!(la.iter().all(|l| l.rule != "move_overrun"));
        assert_eq!((a, la), (b, lb));
    }

    /// The inches rolled at the activation's start (`Input::Paid { bounding_in }`: Bounding, Wolfborn, Wave-Step, Rapid Blink)
    /// come on top of the band, and Difficult ground still caps the whole move at 6". RED: the check without them -> the 8"
    /// Advance with 2" rolled is refused; the inches added after the cap -> 8" through the forest passes.
    #[test]
    fn step_activation_takes_the_inches_rolled_at_the_start() {
        let (st, statics) = squad_line();
        let ask = |d: f64, bounding_in: f64, t: &Terrain| step_activation(&statics, &st, "a", t, seams(), &[Begin,
            Input::Paid { start: true, dangerous: false, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: bounding_in.into() },
            placed(east(d)), intent(ADVANCE, None)], true);
        let refused = |r: ActStep, reason: &str| match r {
            ActStep::Refused { index, reason: got } => assert_eq!((index, got.as_str()), (2, reason)),
            other => panic!("expected {reason:?}, got {other:?}"),
        };
        let open = Terrain::default();
        assert!(matches!(ask(8.0, 2.0, &open), ActStep::Done { .. }), "6\" and the 2\" rolled");
        refused(ask(8.2, 2.0, &open), "Squad: a model moved 8.2\" - the Advance allowance is 8.0\".");
        refused(ask(8.0, 0.0, &open), "Squad: a model moved 8.0\" - the Advance allowance is 6.0\".");
        refused(ask(8.0, -2.0, &open), "Squad: a model moved 8.0\" - the Advance allowance is 6.0\".");
        refused(ask(8.0, 2.0, &forest_bar_board()), "Squad: a model moved 8.0\" - the Advance allowance is 6.0\" in Difficult terrain.");
    }

    /// R2: "a" and "b" both named "Riflemen" (a mirror match). "a" stands in Dangerous terrain (x 3..6") with two
    /// one-wound models, holds and shoots "b"; its test kills one, so after "b"'s saves and morale the activation ends
    /// with "a"'s OWN morale test. Every roll names its unit by roster key (RED: the first unit carrying the name ->
    /// "a" owns "b"'s dice; morale and saves by kind to the target -> "b" owns "a"'s last die; no replay -> "").
    #[test]
    fn every_roll_names_its_unit_by_key_when_two_units_share_a_name() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, mut statics) = volley_line();
        (statics[0].name, statics[2].name) = ("Riflemen".into(), "Riflemen".into());
        st.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0], [5.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.wounds[0], st.alive[0]) = (vec![1, 1], 2);
        Rc::make_mut(&mut st.radii)[0] = vec![INCHES_TO_METERS / 2.0; 2];
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let seams = Seams { dangerous_end_morale: true, ..seams() };
        let (mut t, mut asked) = (vec![Begin, intent(HOLD, Some("b"))], Vec::new());
        while let ActStep::NeedRoll { faces, kind, owner, owner_key, .. } = step_activation(&statics, &st, "a", &board, seams, &t, true) {
            assert_eq!(owner, "Riflemen", "the label stays the name");
            asked.push((kind, owner_key));
            // the Dangerous test kills one of "a", every hit lands, every save fails, both morale tests pass
            t.push(Faces(match asked.len() { 1 => vec![1, 6], 3 => vec![1; faces], _ => vec![6; faces] }));
            assert!(asked.len() < 8, "{asked:?}");
        }
        let want = [("dangerous", "a"), ("attack", "a"), ("defense", "b"), ("morale", "b"), ("morale", "a")];
        assert_eq!(asked, want.map(|(k, o)| (k, o.to_string())));
    }

    /// P4.0-9: the same duplicate name without the Dangerous detour. Two units are both "Riflemen"; "a" holds and
    /// shoots "b". Every asked roll names its owner by roster key per step: the attack die is the shooter's ("a"), the
    /// saves and the morale die the target's ("b"). The step answers from the draw's stamped unit, never a second
    /// resolve — the keys pin both readings. (RED: name-only owner gives "a" for the saves; first named unit too.)
    #[test]
    fn a_duplicate_name_keeps_the_attack_with_the_shooter_and_the_saves_with_the_target() {
        let (st, mut statics) = volley_line();
        (statics[0].name, statics[2].name) = ("Riflemen".into(), "Riflemen".into());
        let (mut t, mut asked) = (vec![Begin, intent(HOLD, Some("b"))], Vec::new());
        while let ActStep::NeedRoll { faces, kind, owner, owner_key, .. } =
            step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true)
        {
            assert_eq!(owner, "Riflemen", "the label stays the name");
            asked.push((kind, owner_key));
            t.push(Faces(match kind { "attack" => vec![6; faces], "defense" => vec![1; faces], _ => vec![6; faces] }));
            assert!(asked.len() < 8, "{asked:?}");
        }
        let want = [("attack", "a"), ("defense", "b"), ("morale", "b")];
        assert_eq!(asked, want.map(|(k, o)| (k, o.to_string())));
    }

    /// R3: a model that moved without a 2+ point trail is checked as its straight segment [start, end]: a trail-less
    /// (or one-point) 4" drop onto the container pays the 2.5" climb (6.5" > the 6" Advance), and a trail-less 8" Rush
    /// across the forest strip is capped at 6" (RED: the bare chord, 4.0" and no crossing -> both accepted). Open ground
    /// and a model that stayed are unchanged.
    #[test]
    fn a_trailless_drop_is_checked_along_its_straight_line() {
        let (st, statics) = squad_line();
        let go = |t: &Terrain, mode, placed, trails| check_move(&statics, &st, 0, seams(), t, &Drop { mode, placed, trails, ..Default::default() }, true);
        let climb = refusal("Squad: a model moved 6.5\" - the Advance allowance is 6.0\".");
        assert_eq!(go(&container_board(), ADVANCE, east(4.0), vec![]), climb);
        assert_eq!(go(&container_board(), ADVANCE, east(4.0), vec![trail(&[[0.0, 0.0]])]), climb, "one point is no trail");
        assert_eq!(go(&forest_bar_board(), RUSH, east(8.0), vec![]), refusal("Squad: a model moved 8.0\" - the Rush allowance is 6.0\" in Difficult terrain."));
        assert_eq!(go(&Terrain::default(), ADVANCE, east(5.9), vec![]), OK, "open ground: the straight line");
        assert_eq!(go(&forest_bar_board(), RUSH, east(0.05), vec![]), OK, "a model that stayed crosses nothing");
    }

    // ---- `Input::Casts`: the activation's casts alone ----

    /// `Casts` sits right after `Begin` and only casts (before the first die), dice and choices follow it.
    /// RED: the `Casts` arms removed from `order_check` -> the intent, placement, cancel and second `Casts` below are `Ok`.
    #[test]
    fn the_casts_alone_sit_right_after_begin_and_take_only_casts_dice_and_choices() {
        let only = "the activation's casts alone take only casts, dice and choices";
        let choice = Input::Choice { id: "interference:0:a:1".into(), option: "1".into() };
        assert_eq!(order_check("Squad", &[Begin, Input::Casts, cast(0), cast(1), choice.clone(), Faces(vec![4]), choice]), Ok(()));
        refused(&[Input::Casts], 0, "the activation was not started");
        refused(&[Begin, intent(HOLD, None), Input::Casts], 2, "the activation's casts alone are asked right after the start");
        refused(&[Begin, Input::Casts, Input::Casts], 2, "the activation's casts alone are asked right after the start");
        refused(&[Begin, Input::Paid { start: true, dangerous: true, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }, Input::Casts], 2, "the activation's casts alone are asked right after the start");
        refused(&[Begin, Input::Casts, Input::Paid { start: true, dangerous: true, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }], 2, "what the table paid is said right after the start");
        refused(&[Begin, Input::Casts, intent(HOLD, None)], 2, only);
        refused(&[Begin, Input::Casts, placed(vec![])], 2, only);
        refused(&[Begin, Input::Casts, Cancel], 2, only);
        refused(&[Begin, Input::Casts, cast(0), Faces(vec![3]), cast(1)], 4, "a cast after the first die");
    }

    /// Drives `head` to `Done` through `step_activation`: each `NeedRoll` takes the next of `groups` (then a fixed cycle of
    /// faces), each `NeedChoice` its answer in `answers` (else its first option). The end state, the lines and the landings.
    fn drive_done(statics: &[UnitStatic], st: &State, head: Vec<Input>, groups: &[Vec<u8>], answers: &[(&str, &str)]) -> (State, Vec<LogLine>, Vec<Landing>) {
        let (mut t, mut next, mut k) = (head, groups.iter(), 0usize);
        for _ in 0..MAX_TEST_STEPS {
            match step_activation(statics, st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { faces, .. } => {
                    k += 1;
                    t.push(Faces(next.next().cloned().unwrap_or_else(|| (0..faces).map(|i| [6, 1, 4, 2, 5, 3][(k + i) % 6]).collect())));
                }
                ActStep::NeedChoice { id, options, .. } => {
                    let option = answers.iter().find(|a| a.0 == id).map_or(options[0].clone(), |a| a.1.to_string());
                    t.push(Input::Choice { id, option });
                }
                ActStep::Done { state, lines, landings, .. } => return (state, lines, landings),
                other => panic!("{t:?}: {other:?}"),
            }
        }
        panic!("{t:?}: no end after {MAX_TEST_STEPS} steps")
    }
    const MAX_TEST_STEPS: usize = 32;

    /// One casts-alone case: its name, board, statics, planned casts, face groups and choice answers.
    type CastCase = (&'static str, State, Vec<UnitStatic>, Vec<CastInput>, Vec<Vec<u8>>, Vec<(&'static str, &'static str)>);

    /// one-core-cast K1.1: `[Begin, Casts, Cast..]` resolves exactly what `[Begin, intent Hold, Cast..]` resolves - the same lines, landings and
    /// delta (wounds, deaths, Shaken, tokens, buffs gained and spent) on the same dice and answers - and stops there: the unit is
    /// NOT marked activated (the table's activation goes on). Every cast shape of this file: a damage bolt, a buff and a once
    /// debuff, a hero cast with boost and interference payers, a conduit with a Shaken lender, a fizzle and a skip, a Hazardous
    /// wipe, an interference answer and a wound allocation. RED: the `stop_after_casts` flag ignored in `resolve_with` ->
    /// `activated` is set; `spend_cast_tokens` skipped on the casts-alone path -> the tokens differ.
    #[test]
    fn the_casts_alone_resolve_as_the_hold_does_and_leave_the_activation_open() {
        use crate::rules::{Spell, SpellModifier};
        let mut cases: Vec<CastCase> = Vec::new();
        let (st, statics) = bolt_board(4, &[], 6);
        cases.push(("bolt", st, statics, vec![test_bolt()], vec![vec![6], vec![1, 2, 5, 6], vec![2]], vec![]));
        let (mut st, mut statics) = bolt_board(0, &[], 6);
        let m = |def: f64| SpellModifier { present: true, def_mod: def, ..Default::default() };
        let spell = |name: &str, kind: &str, scope: &str, m: SpellModifier| Spell { name: name.into(), effect_kind: kind.into(), threshold: 1, target_count: 1, scope: scope.into(), modifier: m, ..Default::default() };
        statics[0].spells = vec![spell("Crippling", "debuff", "melee", m(-1.0)), spell("Ward", "buff", "", m(1.0))];
        st.casts[0] = 5;
        let on = |seq: i64, name: &str, at: &str, once: bool| CastInput { seq, spell: name.into(), targets: vec![at.into()], base: 2, threshold: 1, once, ..bolt(0) };
        cases.push(("buffs", st, statics, vec![on(0, "Crippling", "b", true), on(1, "Ward", "a", false)], vec![vec![6], vec![6]], vec![]));
        let (mut st, statics) = die_line();
        st.casts = vec![4, 4, 0, 1];
        let hero = CastInput { caster: "ah".into(), base: 4, boost: 2, boost_sources: vec![("ah".into(), 2)], interference: 1, interference_sources: vec![("bh".into(), 1)], threshold: 2, ..bolt(0) };
        cases.push(("hero_boost_interference", st, statics, vec![hero], vec![vec![2]], vec![]));
        let (mut st, mut statics) = die_line();
        (statics[1].name, statics[1].spell_conduit, statics[1].spell_conduit_casting_mod) = ("Relay".into(), true, 1);
        (st.positions[1], st.wounds[1], st.alive[1]) = (vec![[0.0, 0.0, 0.0], [1.016, 0.0, 0.6096]], vec![1, 1], 2);
        statics[3].name = "ShakenRelay".into();
        cases.push(("conduit", st, statics, vec![CastInput { base: 4, threshold: 1, conduit: "ah".into(), conduit_shaken: vec!["bh".into()], ..bolt(0) }], vec![vec![3]], vec![]));
        let (st, statics) = wiped_line();
        let fizzle = CastInput { threshold: 1, boost: 1, boost_sources: vec![("ah".into(), 1)], interference: 1, interference_sources: vec![("bh".into(), 1)], ..bolt(0) };
        cases.push(("fizzle_skip", st, statics, vec![fizzle, CastInput { caster: "ah".into(), threshold: 1, ..bolt(1) }], vec![], vec![]));
        let (mut st, mut statics) = bolt_board(4, &["Hazardous"], 6);
        (statics[0].model_count, statics[0].wounds_max) = (2, vec![1, 1]);
        st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.3 * INCHES_TO_METERS]];
        (st.wounds[0], st.alive[0], st.casts[0]) = (vec![1, 1], 2, 2);
        Rc::make_mut(&mut st.radii)[0] = vec![0.63 * INCHES_TO_METERS; 2];
        st.kits[0] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 1 }; 2]);
        let mut bolt2 = statics[0].spells[0].clone();
        bolt2.name = "Test Bolt 2".into();
        statics[0].spells.push(bolt2);
        cases.push(("hazardous_wipe", st, statics, vec![test_bolt(), CastInput { seq: 1, spell: "Test Bolt 2".into(), ..test_bolt() }], vec![vec![6], vec![1, 4, 1, 5], vec![6, 3, 2, 1], vec![5]], vec![]));
        let (mut st, mut statics) = die_line();
        statics[3].name = "FoeHero".into();
        st.casts = vec![4, 2, 1, 2];
        let open = CastInput { base: 4, threshold: 1, open: true, pools: vec![(1, vec![("b".into(), 1), ("bh".into(), 2)])], ..bolt(0) };
        cases.push(("interference", st, statics, vec![open], vec![vec![6]], vec![("interference:0:a:1", "2")]));
        let (mut st, mut statics) = bolt_board(2, &["Deadly(2)"], 2);
        (statics[2].wounds_max, statics[2].ctx.tough) = (vec![3, 3], 3);
        let mut list = st.profiles.list.clone();
        list[2].wounds_max = vec![3, 3];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.wounds[2] = vec![3, 3];
        st.kits[2] = Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 3 }, Kit { weapons: vec![2], equipment: 0, wounds_max: 3 }]);
        cases.push(("wound_alloc", st, statics, vec![test_bolt()], vec![vec![6], vec![1, 1], vec![6]], vec![("wound_alloc:a:b:cast:0", "slot:1,slot:0")]));
        for (name, st, statics, casts, groups, answers) in &cases {
            let probes: Vec<Input> = casts.iter().filter(|c| c.open).flat_map(|c| c.pools.iter().map(move |(slot, _)| Input::Choice { id: format!("{INTERFERENCE}{}:{}:{slot}", c.seq, c.caster), option: String::new() })).collect();
            let head = |first: Input| [vec![Begin, first], casts.iter().cloned().map(Input::Cast).collect(), probes.clone()].concat();
            let (alone, alone_lines, alone_landings) = drive_done(statics, st, head(Input::Casts), groups, answers);
            let (hold, hold_lines, hold_landings) = drive_done(statics, st, head(intent(HOLD, None)), groups, answers);
            let text = |l: &[LogLine]| l.iter().map(|l| format!("{}|{}", l.rule, l.text)).collect::<Vec<_>>();
            assert_eq!(text(&alone_lines), text(&hold_lines), "{name}: lines");
            assert_eq!(alone_landings, hold_landings, "{name}: landings");
            assert_eq!(delta_of(st, &alone), delta_of(st, &hold), "{name}: delta");
            assert_eq!((alone.wounds.clone(), alone.casts.clone(), format!("{:?}", alone.buffs)), (hold.wounds.clone(), hold.casts.clone(), format!("{:?}", hold.buffs)), "{name}: board");
            assert!(!alone.activated[0] && hold.activated[0], "{name}: the casts alone leave the activation open ({} / {})", alone.activated[0], hold.activated[0]);
            assert_ne!(st.casts, alone.casts, "{name}: the casts were paid");
        }
        assert_eq!(cases.len(), 8);
    }

    /// When table Dangerous already killed the host before `Input::Casts` (`state.alive[si] == 0`) while a joined hero lives,
    /// `sim.rs` must NOT emit a duplicate "joined hero lives" line (the table already logged it); when `state.alive[si] > 0`
    /// and a Dangerous self-wound in this call kills the host, the line is still emitted once.
    #[test]
    fn casts_alone_skips_duplicate_joined_hero_lives_line_when_host_already_dead() {
        use crate::terrain::{CellParams, PlainTerrain, DANGEROUS};
        let (mut st, mut statics) = bolt_board(2, &[], 6);
        statics[0].name = "Host".into();
        statics[0].spells.clear();
        statics[1] = UnitStatic {
            name: "Hero".into(), model_count: 1, wounds_max: vec![3], is_caster: true,
            ctx: crate::unit::Ctx { defense: 4, quality: 4, tough: 3, modifier_sum: true, ..Default::default() },
            spells: vec![crate::rules::Spell { name: "Test Bolt".into(), effect_kind: "damage".into(), effect_hits: 2, threshold: 1, range_in: 12.0, ..Default::default() }],
            ..Default::default()
        };
        let mut list = st.profiles.list.clone();
        list[1].wounds_max = vec![3];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        st.positions[0] = vec![[4.0 * INCHES_TO_METERS, 0.0, 0.0]];
        st.positions[1] = vec![[1.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.wounds[1], st.alive[1], st.casts) = (vec![3], 1, vec![0, 1, 0, 0]);
        Rc::make_mut(&mut st.radii)[1] = vec![0.63 * INCHES_TO_METERS];
        st.kits[1] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }]);
        let hero_seams = Seams { hero_attach: true, dangerous_end_morale: true, ..seams() };
        let hero_cast = CastInput { seq: 0, caster: "ah".into(), ..test_bolt() };
        let hero_line = "Host is destroyed but its joined hero lives - the unit is not destroyed and goes on";

        // (1) Host already dead at capture (`state.alive[0] == 0`): `Input::Casts` resolves hero cast with NO duplicate hero-lives line.
        let mut dead_host = st.clone();
        (dead_host.alive[0], dead_host.wounds[0], dead_host.positions[0]) = (0, vec![], vec![]);
        let mut t1 = vec![Begin, Input::Casts, Input::Cast(hero_cast.clone())];
        for g in [vec![6u8], vec![6, 6]] {
            match step_activation(&statics, &dead_host, "a", &Terrain::default(), hero_seams, &t1, true) {
                ActStep::NeedRoll { faces, .. } => {
                    assert_eq!(faces, g.len());
                    t1.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state: s1, lines: l1, .. } = step_activation(&statics, &dead_host, "a", &Terrain::default(), hero_seams, &t1, true) else { panic!("expected Done") };
        assert_eq!((s1.alive[0], s1.alive[1], s1.casts[1], s1.activated[0]), (0, 1, 0, false));
        assert_eq!(l1.iter().filter(|l| l.text == hero_line).count(), 0, "must not duplicate joined-hero-lives line when host was already dead: {l1:?}");

        // (2) Host alive at capture (`state.alive[0] == 1`) and Dangerous kills host in this call: line is emitted once.
        let cells = vec![[16.0, 14.0, DANGEROUS as f64], [16.0, 15.0, DANGEROUS as f64]];
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        let mut t2 = vec![Begin, intent(HOLD, None), Input::Cast(hero_cast)];
        for g in [vec![1u8, 6, 6, 6], vec![6], vec![6, 6]] {
            match step_activation(&statics, &st, "a", &board, hero_seams, &t2, true) {
                ActStep::NeedRoll { faces, .. } => {
                    assert_eq!(faces, g.len());
                    t2.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state: s2, lines: l2, .. } = step_activation(&statics, &st, "a", &board, hero_seams, &t2, true) else { panic!("expected Done") };
        assert_eq!((s2.alive[0], s2.alive[1], s2.casts[1]), (0, 1, 0));
        assert_eq!(l2.iter().filter(|l| l.text == hero_line).count(), 1, "must still emit joined-hero-lives line once when this call kills the host: {l2:?}");
    }

    // ---- one-core-cast DOOR (Q1): a player's cast after its move, `[Begin, Placed, Casts, ..]` ----

    /// The placement may sit right before `Casts` (a player who moved, then casts); nothing else may.
    /// RED on main: `[Begin, Placed, Casts]` refused at 2 ("asked right after the start").
    #[test]
    fn door_q1_a_placement_may_sit_right_before_the_casts_alone() {
        assert_eq!(order_check("Squad", &[Begin, placed(vec![]), Input::Casts, cast(0), Faces(vec![4])]), Ok(()));
        refused(&[Begin, placed(vec![]), placed(vec![]), Input::Casts], 3, "the activation's casts alone are asked right after the start");
        refused(&[Begin, placed(vec![]), Input::Casts, placed(vec![])], 3, "the activation's casts alone take only casts, dice and choices");
    }

    /// A caster that moved before it casts is measured from where it stands: Pierce's "over half range" reads the placement (5" from
    /// the target: no AP+1), not the start (10": AP+1). The answer's board keeps the caster on its START, so the later intent still
    /// sees the whole move (R-RULES F4-1). RED on main: refused. PLANT: drop the `back_to_start` restore -> the position assert fails.
    #[test]
    fn door_q1_a_moved_caster_casts_from_its_placement_and_the_board_keeps_its_start() {
        let (mut st, mut statics) = bolt_board(4, &["AP(1)", "Pierce"], 6);
        statics[0].spells[0].range_in = 12.0;
        for p in &mut st.positions[0] { p[0] = 0.0; }
        for p in &mut st.positions[2] { p[0] = 10.0 * INCHES_TO_METERS; }
        let start = st.positions[0].clone();
        let to: Vec<[f64; 3]> = start.iter().map(|p| [5.0 * INCHES_TO_METERS, p[1], p[2]]).collect();
        let head = |from: Option<Vec<[f64; 3]>>| {
            let mut t = vec![Begin];
            t.extend(from.map(placed));
            t.extend([Input::Casts, Input::Cast(test_bolt())]);
            t
        };
        let (still, still_lines, _) = drive_done(&statics, &st, head(None), &[vec![6], vec![5, 5, 5, 5], vec![6]], &[]);
        assert!(still_lines.iter().any(|l| l.text.contains("Pierce +1 AP (over half range)")), "from the start: {still_lines:?}");
        assert_eq!(still.positions[0], start);
        let placed_cast = head(Some(to));
        let (moved, lines, _) = drive_done(&statics, &st, placed_cast.clone(), &[vec![6], vec![5, 5, 5, 5], vec![6]], &[]);
        assert!(!lines.iter().any(|l| l.text.contains("Pierce +1 AP")), "from the placement (5\"): {lines:?}");
        assert_eq!(moved.positions[0], start, "the board keeps the caster on its start for the later intent");
        assert!(moved.casts[0] < st.casts[0], "the cast's tokens are spent on the answer's board");
        let rows = step_delta(&st, &moved, "a", &placed_cast);
        let caster = rows.iter().find(|row| row.key == "a").unwrap();
        assert!(!caster.stamps.iter().any(|(key, _)| matches!(*key, "moved_round" | "act_moved_round" | "fired_round")), "nobody fired: no mark in the row");
        assert_eq!(caster.stamps.len(), stamps_of(&st, 0).len() - 2);
        let stationary = step_delta(&st, &still, "a", &head(None));
        assert_eq!(stationary.iter().find(|row| row.key == "a").unwrap().stamps, stamps_of(&still, 0));
        let mut changed = moved.clone();
        changed.act_moved_round[0] += 1;
        changed.shaken[2] = !st.shaken[2];
        let rows = step_delta(&st, &changed, "a", &placed_cast);
        let caster = rows.iter().find(|row| row.key == "a").unwrap();
        assert!(caster.stamps.contains(&("act_moved_round", changed.act_moved_round[0])));
        assert!(!caster.stamps.iter().any(|(key, _)| *key == "moved_round"));
        assert_eq!(rows.iter().find(|row| row.key == st.roster.keys[2]).unwrap().stamps, stamps_of(&changed, 2));
        let ActStep::Refused { index, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &head(Some(vec![[0.0; 3]; 9])), true) else {
            panic!("a placement of the wrong size is refused")
        };
        assert_eq!(index, 1);
    }

    /// `back_to_start` follows casualties: the models a cast removed are skipped, the rest go back to their own start spot.
    #[test]
    fn door_q1_back_to_start_skips_the_models_a_cast_removed() {
        let (placed_at, start) = (vec![[1.0, 0.0, 0.0], [2.0, 0.0, 0.0], [3.0, 0.0, 0.0]], vec![[0.1, 0.0, 0.0], [0.2, 0.0, 0.0], [0.3, 0.0, 0.0]]);
        assert_eq!(back_to_start(&[[1.0, 0.0, 0.0], [3.0, 0.0, 0.0]], &placed_at, &start), vec![[0.1, 0.0, 0.0], [0.3, 0.0, 0.0]]);
        assert_eq!(back_to_start(&[[2.0, 0.0, 0.0]], &placed_at, &start), vec![[0.2, 0.0, 0.0]]);
    }

    // ---- one-core-cast K2 (W1 + W2 + W3): every lifted weapon rule, target defense rule and live record ----

    #[test]
    fn k2_w1_pierce_over_half_range_from_caster_or_conduit_and_ignores_positive_def_mods() {
        let (mut st, mut statics) = bolt_board(4, &["AP(1)", "Pierce"], 6);
        statics[0].spells[0].range_in = 12.0;
        // (1) At 10" of 12" (edge gap 8.74" > 6"): Pierce adds AP+1 -> saves on 6+ (Def 4+, AP 2).
        for p in &mut st.positions[2] { p[0] = 10.0 * INCHES_TO_METERS; }
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![5, 5, 5, 5], vec![6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("expected Done, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x6+|Foe", "spell_morale|1x4+|Foe"]);
        assert_eq!(state.alive[2], 2, "5s fail 6+ save with Pierce AP+1");
        assert!(lines.iter().any(|l| l.text.contains("Pierce +1 AP (over half range)")), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Foe saves on 6+ (Def 4+, AP 2)"), "{lines:?}");

        // (2) At 5" of 12" (edge gap 3.74" <= 6"): NO AP+1, but Pierce ignores positive +1 Ward while keeping -1 Hex.
        for p in &mut st.positions[2] { p[0] = 5.0 * INCHES_TO_METERS; }
        let mk_mod = |name: &str, d: i64| LiveMod {
            move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0,
            def_mod: d, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from(""),
            model: false, attackers: false, once: false, game: false, name: Rc::from(name),
        };
        st.buffs[2] = vec![mk_mod("Ward", 1), mk_mod("Hex", -1)];
        let (done2, asked2) = replay(&statics, &st, test_bolt(), &[vec![6], vec![5, 5, 6, 6]]);
        let ActStep::Done { state: s2, lines: l2, .. } = done2 else { panic!("expected Done, got {done2:?}") };
        assert_eq!(asked2, ["cast|1x2+|Mystic", "spell_defense|4x6+|Foe"]);
        assert_eq!(s2.alive[2], 4, "Hex -1 kept (Def 5+ + AP 1 = 6+), Ward +1 ignored");
        assert!(l2.iter().any(|l| l.text == "Pierce: Test Bolt ignores Ward +1"), "{l2:?}");
        assert!(l2.iter().any(|l| l.text == "-1 defense vs spell damage \u{2014} Hex (Foe saves on 5+)"), "{l2:?}");
        assert!(!l2.iter().any(|l| l.text.contains("Pierce +1 AP")), "under half range: {l2:?}");

        // (3) Same 5" caster-to-target, cast through Conduit at -4" (edge gap 7.74" > 6"): over half range FROM CONDUIT -> AP+1!
        st.buffs[2].clear();
        statics[1].name = "Conduit".into();
        statics[1].spell_conduit = true;
        statics[1].spell_conduit_casting_mod = 1;
        st.positions[1] = vec![[-4.0 * INCHES_TO_METERS, 0.0, 0.0]];
        (st.alive[1], st.wounds[1]) = (1, vec![1]);
        Rc::make_mut(&mut st.radii)[1] = vec![0.63 * INCHES_TO_METERS];
        let cast_c = CastInput { conduit: "ah".into(), ..test_bolt() };
        let (done3, asked3) = replay(&statics, &st, cast_c, &[vec![6], vec![5, 5, 6, 6]]);
        let ActStep::Done { state: s3, lines: l3, .. } = done3 else { panic!("expected Done, got {done3:?}") };
        assert_eq!(asked3, ["cast|1x2+|Mystic", "spell_defense|4x6+|Foe"]);
        assert_eq!(s3.alive[2], 4, "conduit puts target over half range: AP(2) -> 6+");
        assert!(l3.iter().any(|l| l.text.contains("Pierce +1 AP (over half range)")), "{l3:?}");
    }

    #[test]
    fn k2_w1_smash_rerolls_save_sixes_over_half_range_without_bypassing_regen() {
        let (mut st, mut statics) = bolt_board(4, &["AP(1)", "Smash"], 6);
        statics[0].spells[0].range_in = 24.0;
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 5;
        statics[2].ctx.regen_target_spell = 5;
        // (1) Over half range (14" of 24"): unmodified save 6s re-roll with Smash line, Regeneration STILL rolls.
        for p in &mut st.positions[2] { p[0] = 14.0 * INCHES_TO_METERS; }
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5, 4, 4], vec![1], vec![5, 1, 1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("expected Done, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x5+|Foe", "spell_defense|1x5+|Foe", "spell_attack|3x5+|Foe"]);
        assert_eq!(state.alive[2], 4, "3 unsaved (re-rolled 6 failed), 1 regenerated -> 2 wounds");
        assert!(lines.iter().any(|l| l.text.contains("Smash \u{2014} Bane over half range")), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Smash: Foe re-rolls 1 unmodified Defense 6"), "{lines:?}");

        // (2) Under half range (8" of 24"): no re-roll, no Smash line.
        for p in &mut st.positions[2] { p[0] = 8.0 * INCHES_TO_METERS; }
        let (done2, asked2) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5, 4, 4], vec![1, 1]]);
        let ActStep::Done { state: s2, lines: l2, .. } = done2 else { panic!("expected Done, got {done2:?}") };
        assert_eq!(asked2, ["cast|1x2+|Mystic", "spell_defense|4x5+|Foe", "spell_attack|2x5+|Foe"]);
        assert_eq!(s2.alive[2], 4);
        assert!(!l2.iter().any(|l| l.text.contains("Smash")), "{l2:?}");
    }

    #[test]
    fn k2_w1_demolish_adds_ap_near_terrain_from_board_only() {
        use crate::terrain::{CellParams, PlainTerrain, FOREST};
        let (mut st, mut statics) = bolt_board(4, &["Demolish"], 6);
        statics[0].spells[0].range_in = 12.0;
        // Foe at x = 8", z = 0..6.5" -> on a 6x4 ft square 3"-cell grid (half_grid = 15): x=8" is col 17, z=0..6.5" is rows 15..17.
        let mut cells = Vec::new();
        for cx in 16..=19 {
            for cz in 14..=18 {
                cells.push([cx as f64, cz as f64, FOREST as f64]);
            }
        }
        let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS };
        let board = Terrain::build(&PlainTerrain { cells, sandbox: vec![], pieces: vec![], containers: Vec::new(), walls: vec![], cell_params, ..Default::default() });
        st.in_cover[2] = true;
        let run_on = |st: &State, terrain: &Terrain, faces: &[Vec<u8>]| {
            let mut t = vec![Begin, intent(HOLD, None), Input::Cast(test_bolt())];
            let mut asked = Vec::new();
            for g in faces {
                match step_activation(&statics, st, "a", terrain, seams(), &t, true) {
                    ActStep::NeedRoll { kind, count, target, owner, faces: n, .. } => {
                        assert_eq!(n, g.len());
                        asked.push(format!("{kind}|{count}x{target}+|{owner}"));
                        t.push(Faces(g.clone()));
                    }
                    other => return (other, asked),
                }
            }
            (step_activation(&statics, st, "a", terrain, seams(), &t, true), asked)
        };
        let (done, asked) = run_on(&st, &board, &[vec![6], vec![4, 4, 5, 5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("expected Done, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x5+|Foe"]);
        assert_eq!(state.alive[2], 4, "near terrain -> Demolish AP+1 -> 4s fail 5+");
        assert!(lines.iter().any(|l| l.text.contains("Demolish +1 AP (near terrain)")), "{lines:?}");
        assert!(lines.iter().any(|l| l.text.contains("Cover does not apply to spell damage")), "{lines:?}");

        // In the open (empty board): no Demolish AP+1 -> saves on 4+.
        st.in_cover[2] = false;
        let (done2, asked2) = run_on(&st, &Terrain::default(), &[vec![6], vec![4, 4, 5, 5]]);
        let ActStep::Done { state: s2, lines: l2, .. } = done2 else { panic!("expected Done, got {done2:?}") };
        assert_eq!(asked2, ["cast|1x2+|Mystic", "spell_defense|4x4+|Foe"]);
        assert_eq!(s2.alive[2], 6, "in the open -> no Demolish AP+1 -> 4s save");
        assert!(!l2.iter().any(|l| l.text.contains("Demolish")), "{l2:?}");
    }

    #[test]
    fn k2_w1_scourge_phantom_wounds_decide_spell_morale() {
        let (st, statics) = bolt_board(4, &["Scourge"], 6);
        // 4 hits at 4+: faces [4, 3, 1, 4] -> 2 blocks, 2 real wounds (4/6 left, above half), 1 unmodified 1 -> 2 phantom wounds -> tips morale!
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![4, 3, 1, 4], vec![1]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("expected Done, got {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|4x4+|Foe", "spell_morale|1x4+|Foe"]);
        assert_eq!((state.alive[2], state.shaken[2]), (4, true));
        assert!(lines.iter().any(|l| l.text == "Scourge: 2 phantom wounds count against Foe \u{2014} they decide its morale test"), "{lines:?}");
    }

    #[test]
    fn k2_w2_spell_damage_handles_armor_shielded_guarded_fortified_and_growth_markers() {
        // (1) Armor(4) on Defense 6+ -> counts as 4+ (+ AP 2 = 6+), logs Armor line.
        let (st, mut statics) = bolt_board(2, &["AP(2)"], 6);
        statics[2].ctx.defense = 4;
        statics[2].ctx.armor_line = 4;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("Armor: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert_eq!(state.alive[2], 5);
        assert!(lines.iter().any(|l| l.text == "Foe has Armor(4): counts as Defense 4+"), "{lines:?}");

        // (2) Shielded does NOT apply to spells -> saves at 4+ (+ AP 2 = 6+), logs negative Shielded line.
        let (st, mut statics) = bolt_board(2, &["AP(2)"], 6);
        statics[2].ctx.shielded = true;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![5, 6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("Shielded: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert_eq!(state.alive[2], 5, "Shielded must not improve save to 5+");
        assert!(lines.iter().any(|l| l.text == "Shielded does not apply to spell damage (\"hits that are not from spells\") \u{2014} Foe saves on 4+"), "{lines:?}");

        // (3) Guarded does NOT apply to spells -> saves at 4+ (+ AP 2 = 6+), logs negative Guarded line.
        let (st, mut statics) = bolt_board(2, &["AP(2)"], 6);
        statics[2].ctx.guarded = true;
        statics[2].ctx.guarded_name = "Guarded";
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![5, 6]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("Guarded: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert_eq!(state.alive[2], 5);
        assert!(lines.iter().any(|l| l.text == "Guarded does not apply to spell damage (its +1 is for being shot or charged from over 9\") \u{2014} Foe saves on 4+"), "{lines:?}");

        // (4) Fortified reduces AP(2) to AP(1) -> saves at 5+, logs Fortified line.
        let (st, mut statics) = bolt_board(2, &["AP(2)"], 6);
        statics[2].ctx.fortified = true;
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![5, 4]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("Fortified: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x5+|Foe"]);
        assert_eq!(state.alive[2], 5, "5 saves at 5+ with Fortified AP(1)");
        assert!(lines.iter().any(|l| l.text == "Fortified: Foe takes the hits at AP(1) instead of AP(2) \u{2014} saves on 5+"), "{lines:?}");

        // (5) Growth markers (Defensive Growth +1/marker, Fortified Growth -1 AP/2 markers) with 2 markers -> Def 2+, AP 1 -> saves on 3+.
        let (mut st, mut statics) = bolt_board(2, &["AP(2)"], 6);
        st.growth_markers[2] = 2;
        statics[2].growth = vec![
            crate::unit::GrowthRule { name: "Defensive Growth".into(), defense_per_marker: 1, ..Default::default() },
            crate::unit::GrowthRule { name: "Fortified Growth".into(), enemy_ap_per_two: -1, ..Default::default() },
        ];
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![3, 2]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("Growth: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x3+|Foe"]);
        assert_eq!(state.alive[2], 5, "3 saves at 3+ with Defensive Growth +2 and Fortified Growth AP(-1)");
        assert!(lines.iter().any(|l| l.text == "+2 defense vs spell damage \u{2014} Defensive Growth (Foe saves on 2+)"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Fortified Growth: Foe takes the hits at AP(1) instead of AP(2) \u{2014} saves on 3+"), "{lines:?}");
    }

    #[test]
    fn k2_w3_spell_damage_reads_live_records_scopes_and_earlier_cast_records() {
        use crate::rules::{Spell, SpellModifier};
        let mk_mod = |name: &str, d: i64, scope: &str| LiveMod {
            move_mod: 0, range_in: 0, hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0,
            def_mod: d, defense_mod: 0, grants_rule: Rc::from(""), scope: Rc::from(scope),
            model: false, attackers: false, once: false, game: false, name: Rc::from(name),
        };
        // (1) Live unscoped -1 debuff + melee-scoped +1 buff: Hex applies (Def 5+), melee buff does NOT apply.
        let (mut st, statics) = bolt_board(2, &["AP(2)"], 6);
        st.buffs[2] = vec![mk_mod("Hex", -1, ""), mk_mod("Shield Wall", 1, "melee"), mk_mod("Dust Screen", 1, "shooting")];
        let (done, asked) = replay(&statics, &st, test_bolt(), &[vec![6], vec![6, 5]]);
        let ActStep::Done { state, lines, .. } = done else { panic!("live mods: {done:?}") };
        assert_eq!(asked, ["cast|1x2+|Mystic", "spell_defense|2x6+|Foe"]);
        assert_eq!(state.alive[2], 5);
        assert!(lines.iter().any(|l| l.text == "-1 defense vs spell damage \u{2014} Hex (Foe saves on 5+)"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Shield Wall does not apply to spell damage (its modifier is scoped to melee) \u{2014} Foe saves on 5+"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Dust Screen does not apply to spell damage (its modifier is scoped to shooting) \u{2014} Foe saves on 5+"), "{lines:?}");
        assert!(lines.iter().any(|l| l.text == "Foe saves on 6 only (Def 5+, AP 2 \u{2014} a natural 6 always saves)"), "{lines:?}");

        // (2) Earlier cast in the SAME activation (CC-13e): cast 0 places Withering (-1 def) on Foe, cast 1 (Test Bolt) reads it and resolves Done!
        let (mut st, mut statics) = bolt_board(2, &[], 6);
        st.casts = vec![4, 0, 0, 0];
        statics[0].spells.push(Spell { name: "Withering".into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, modifier: SpellModifier { present: true, def_mod: -1.0, ..Default::default() }, ..Default::default() });
        let c0 = CastInput { seq: 0, spell: "Withering".into(), targets: vec!["b".into()], base: 2, threshold: 1, once: false, ..bolt(0) };
        let c1 = CastInput { seq: 1, ..test_bolt() };
        let mut t = vec![Begin, intent(HOLD, None), Input::Cast(c0), Input::Cast(c1)];
        let mut asked2 = Vec::new();
        for g in [vec![6u8], vec![6], vec![4, 5]] {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) {
                ActStep::NeedRoll { kind, count, target, owner, faces, .. } => {
                    assert_eq!(faces, g.len());
                    asked2.push(format!("{kind}|{count}x{target}+|{owner}"));
                    t.push(Faces(g));
                }
                other => panic!("expected NeedRoll, got {other:?}"),
            }
        }
        let ActStep::Done { state: s2, lines: l2, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true) else { panic!("expected Done") };
        assert_eq!(asked2, ["cast|1x2+|Mystic", "cast|1x2+|Mystic", "spell_defense|2x5+|Foe"]);
        assert_eq!(s2.alive[2], 5, "4 fails 5+ save because cast 0 placed Withering -1 on Foe");
        assert!(l2.iter().any(|l| l.text == "-1 defense vs spell damage \u{2014} Withering (Foe saves on 5+)"), "{l2:?}");
    }
}

#[cfg(test)]
#[path = "tests/activation_skirmish_vertical.rs"]
mod skirmish_vertical_tests;

#[cfg(test)]
#[path = "tests/activation_blast_choice.rs"]
mod blast_choice_tests;

#[cfg(test)]
#[path = "tests/activation_push_choice.rs"]
mod push_choice_tests;

#[cfg(test)]
#[path = "tests/activation_dead_resolution.rs"]
mod dead_resolution_tests;

#[cfg(test)]
#[path = "tests/activation_beats_delta_teleport.rs"]
mod beats_delta_teleport_tests;

#[cfg(test)]
#[path = "tests/activation_human_charge.rs"]
mod human_charge_tests;

#[cfg(test)]
#[path = "tests/activation_volley_shots.rs"]
mod volley_shots_tests;

#[cfg(test)]
#[path = "tests/activation_drag_admission.rs"]
mod drag_admission_tests;

#[cfg(test)]
#[path = "tests/activation_caster_once.rs"]
mod caster_once_tests;

#[cfg(test)]
#[path = "tests/activation_token_drain.rs"]
mod token_drain_tests;

#[cfg(test)]
#[path = "tests/activation_shaken_pivot.rs"]
mod shaken_pivot_tests;

#[cfg(test)]
#[path = "tests/activation_block_turn.rs"]
mod block_turn_tests;

#[cfg(test)]
#[path = "tests/activation_block_stands.rs"]
mod block_stands_tests;

#[cfg(test)]
#[path = "tests/activation_split_takedown.rs"]
mod split_takedown_tests;

#[cfg(test)]
mod ruin_ledge_tests {
    use super::*;
    use crate::terrain::{CellParams, Obb, PlainTerrain, Slab, TierGrid};
    const I: f64 = crate::IN2M;

    /// A 2 x 1 board of 3 in cells, board-centred: cell 0 (x in -3..0 in) and cell 1 (0..3 in). `tier` raises cell 0 to
    /// `h`; else cell 0 carries a free ruin's floor `h` up.
    fn board(h: f64, tier: bool) -> Terrain {
        let slab = Slab { c: [-1.5 * I, 0.0], he: [1.5 * I, 1.5 * I], yaw: 0.0, y0: h * I - 0.01, y1: h * I };
        Terrain::build(&PlainTerrain {
            cell_params: CellParams { table_size_feet: [0.5, 0.25], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: I },
            tiers: Some(TierGrid { nx: 2, nz: 1, cell_in: 3.0, level_in: if tier { vec![h, 0.0] } else { vec![0.0, 0.0] }, ladders: vec![], stairs: vec![] }),
            sandbox: if tier { vec![] } else { vec![Obb { c: slab.c, he: slab.he, yaw: 0.0, kind: 0, slabs: vec![slab] }] },
            ..Default::default()
        })
    }

    /// What `cliff_drop_in` makes of a skirmish walk from cell 0 to cell 1: the height dropped as movement, and each jump's
    /// (height, dice) - `None` when it refuses.
    fn walk(t: &Terrain, h: f64, floor: bool) -> Option<(f64, Vec<(f64, u32)>)> {
        cliff_drop_in(t, &[[-1.5 * I, 0.0], [1.5 * I, 0.0]], true, true, floor.then_some(h * I))
            .map(|(d, j)| ((d * 1000.0).round() / 1000.0, j.iter().map(|x| ((x.dy * 1000.0).round() / 1000.0, x.dice)).collect()))
    }

    /// Lead 26.11.: no restated thresholds - the same drop off a tier cliff and off a ruin floor ends the same way at
    /// 3.5, 4, 6 and 6.5 in (and at 2 in, a plain drop), because both are edges of one walk.
    #[test]
    fn a_ruin_floor_drops_like_a_tier_cliff() {
        for h in [2.0, 3.5, 4.0, 6.0, 6.5] {
            assert_eq!(walk(&board(h, false), h, true), walk(&board(h, true), h, false), "{h} in");
        }
        assert!(walk(&board(6.5, true), 6.5, false).is_none(), "over 6 in: refused on both");
        assert_eq!(walk(&board(4.0, true), 4.0, false).map(|w| w.1.len()), Some(1), "4 in: a jump on both");
    }

    /// The old leg: below `EPOCH_107_RUIN_LEDGES` the walker's height is not read, so a ruin floor is no ledge (as every
    /// record before it played); from it, it is.
    #[test]
    fn ruin_ledges_ride_their_epoch() {
        let e = crate::acts::EPOCH_107_RUIN_LEDGES;
        let old = crate::acts::EPOCH_106_CORE_TIERS;   // the old leg: a record at 106 replays as recorded
        assert_eq!(e, 107);
        assert!(rule_on(crate::acts::CURRENT_RULES_EPOCH, e), "a fresh play_game() stamps it on");
        let seams = |epoch: u32| Seams { rules_epoch: epoch, ..Seams::default() };
        assert_eq!(ruin_floor_y(seams(old), &[0.0, 0.1, 0.0]), None);
        assert_eq!(ruin_floor_y(seams(e), &[0.0, 0.1, 0.0]), Some(0.1));
        let t = board(4.0, false);
        let path = [[-1.5 * I, 0.0], [1.5 * I, 0.0]];
        assert_eq!(cliff_drop_in(&t, &path, true, true, ruin_floor_y(seams(old), &[0.0, 4.0 * I, 0.0])).map(|r| r.1.len()), Some(0));
        assert_eq!(cliff_drop_in(&t, &path, true, true, ruin_floor_y(seams(e), &[0.0, 4.0 * I, 0.0])).map(|r| r.1.len()), Some(1));
    }
}

#[cfg(test)]
mod ruin_floor_geometry_tests {
    use super::*;
    use crate::terrain::{CellParams, Obb, PlainTerrain, Slab};

    /// The three-storey sandbox ruin as the table hands it (`ruin_large_3f` at the origin, read off a real e2e): two 3 in
    /// arms and two 6 in arms, heights as float32 metres.
    fn ruin() -> Terrain {
        let s = |c: [f64; 2], he: [f64; 2], y0: f64, y1: f64| Slab { c, he, yaw: 0.0, y0, y1 };
        let (lo, hi) = (f64::from(0.0762f32), f64::from(0.1524f32));
        let slabs = vec![s([-0.0381, -0.04445], [0.0762, 0.03175], lo - 0.01, lo), s([-0.08255, -0.0254], [0.03175, 0.0508], lo - 0.01, lo),
            s([-0.075438, -0.04445], [0.038862, 0.03175], hi - 0.01, hi), s([-0.08255, -0.050292], [0.03175, 0.025908], hi - 0.01, hi)];
        Terrain::build(&PlainTerrain {
            cell_params: CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 1.0, inches_to_meters: crate::IN2M },
            sandbox: vec![Obb { c: [0.0, 0.0], he: [0.1143, 0.0762], yaw: 0.0, kind: 1, slabs }],
            ..Default::default()
        })
    }

    /// Off the top floor over the 3 in floor: two plain 3 in drops (float32 puts the first at 3.00000014 in - still the
    /// 3 in drop, not a cliff); off the top floor's other side straight to the ground: one 6 in jump.
    #[test]
    fn a_real_ruin_steps_down_floor_by_floor_or_jumps_to_the_ground() {
        let (t, hi) = (ruin(), f64::from(0.1524f32));
        let down = |to: [f64; 2]| cliff_drop_in(&t, &[[-0.075438, -0.04445], to], true, true, Some(hi))
            .map(|(d, j)| ((d * 1000.0).round() / 1000.0, j.len()));
        assert_eq!(down([-0.075438, 0.0635]), Some((6.0, 0)), "two plain drops, 3 in each");
        assert_eq!(down([-0.075438, -0.1270]), Some((0.0, 1)), "one 6 in jump");
    }
}

#[cfg(test)]
mod move_band_fold_tests {
    use super::fold_move_bands;
    use super::{registry_move_bands, PrintedMovement};

    fn row(name: &str, primitive: &str, params: serde_json::Value) -> (String, crate::rules::Entry) {
        (name.into(), crate::rules::Entry { primitive: Some(primitive.into()), params, ..Default::default() })
    }

    #[test]
    fn registry_preserves_printed_keys_charge_overrides_order_and_spell_floor() {
        use serde_json::json;
        let printed = PrintedMovement {
            delta: [2, 8, -6], consumed: ["Quick", "Slow", "Rapid Rush"].map(String::from).into(),
            applied: vec!["Quick".into(), "Rapid Rush".into()],
        };
        let rows = [
            row("Slow Aura", "Slow", json!({"advance_mod": -2, "terrain_within_in": 1})),
            row("Quick", "Quick", json!({"rush_mod": 2})),
            row("Speed Feat", "Fast", json!({"uses_per_game": 1, "rush_mod": 10})),
            row("Other", "Fast Aura", json!({"advance_mod": 3})),
            row("Agile Aura", "Quick", json!({"advance_mod": 1.9, "rush_mod": 3, "charge_mod": 0})),
            row("Agile", "Quick", json!({"advance_mod": 1})),
            row("Lustbound", "Royal Legion", json!({"rush_mod": 5, "charge_only": true})),
            row("Penalty", "Slow", json!({"advance_mod": -2, "rush_mod": -1})),
        ];
        let result = registry_move_bands(printed, rows, -1, 0, 76, [-8, -17], |_| panic!("skipped terrain"));
        assert_eq!(result.bands, [0, 5, 1]);
        assert_eq!(result.applied, ["Quick", "Rapid Rush", "Agile Aura", "Lustbound"]);
        assert!(result.band_trace.is_empty());
    }

    #[test]
    fn registry_unplaced_ethereal_leaves_its_key_for_the_next_alias() {
        use serde_json::json;
        let read = |stamp, epoch| registry_move_bands(PrintedMovement::default(), [
            row("Ethereal", "Teleport", json!({"advance_mod": -6, "rush_mod": -6})),
            row("Ethereal Aura", "Quick", json!({"advance_mod": 1})),
        ], stamp, 9, epoch, [0; 2], |_| unreachable!());
        let stale = read(8, 73);
        assert_eq!(stale.bands, [7, 12, 12]);
        assert_eq!(stale.applied, ["Ethereal Aura"]);
        assert_eq!(stale.band_trace, "Ethereal: not placed — no movement penalty this activation");
        let placed = read(9, 73);
        assert_eq!(placed.bands, [0, 6, 6]);
        assert!(placed.applied.is_empty());
        assert_eq!(placed.band_trace, "Ethereal: placed — -6\"/-6\" for this activation");
        assert_eq!(read(8, 72).bands, [0, 6, 6]);
        assert!(read(8, 72).band_trace.is_empty());
    }

    #[test]
    fn registry_missing_sample_preserves_the_previous_trace_and_terrain_misses_consume_the_key() {
        use serde_json::json;
        let read = |answer| {
            let mut asks = Vec::new();
            let result = registry_move_bands(PrintedMovement::default(), [
                row("Ethereal", "Teleport", json!({"advance_mod": -6, "rush_mod": -6, "terrain_within_in": 9})),
                row("Grounded Speed", "Fast", json!({"advance_mod": 2, "rush_mod": 4, "terrain_within_in": 1.5})),
                row("Grounded Speed Aura", "Fast", json!({"advance_mod": 9, "terrain_within_in": 2})),
            ], -1, 7, 76, [0; 2], |within| { asks.push(within); answer });
            assert_eq!(asks, [1.5]);
            result
        };
        let missing = read(None);
        assert_eq!(missing.bands, [6, 12, 12]);
        assert_eq!(missing.band_trace, "Ethereal: not placed — no movement penalty this activation");
        let open = read(Some(false));
        assert_eq!(open.bands, [6, 12, 12]);
        assert!(open.applied.is_empty());
        assert_eq!(open.band_trace, "Grounded Speed: in the open -> no bonus");
        let near = read(Some(true));
        assert_eq!(near.bands, [8, 16, 16]);
        assert_eq!(near.applied, ["Grounded Speed"]);
        assert_eq!(near.band_trace, "Grounded Speed: within 1\" of terrain -> +2\"/+4\"");
    }

    #[test]
    fn preview_truncates_each_bonus_before_adding_only_positive_inches() {
        let raw = [4, 8, 8];
        assert_eq!(super::human_preview_bands(raw, 0.75, -1.0), None);
        assert_eq!(super::human_preview_bands(raw, 1.75, 3.75), Some([8, 12, 12]));
        assert_eq!(super::human_preview_bands(raw, 1.0, -3.0), Some([5, 9, 9]));
        assert_eq!(super::human_preview_bands(raw, -1.0, 3.0), Some([7, 11, 11]));
    }

    #[test]
    fn recorded_bands_apply_only_a_positive_bonus_to_the_original_values() {
        use crate::state::Bands;
        let raw = Bands { advance: 3.5, rush: 9.0, charge: None };
        assert_eq!(super::simulation_bands(raw, 0.25), Some([3.75, 9.25, 9.25]));
        assert_eq!(super::simulation_bands(Bands { charge: Some(0.0), ..raw }, 1.0), Some([4.5, 10.0, 1.0]));
        for bonus in [0.0, -0.5] {
            assert_eq!(super::simulation_bands(raw, bonus), None);
        }
    }

    #[test]
    fn widening_names_keep_first_exact_spelling_and_skip_non_bonuses() {
        let printed = ["Quick", "", "Quick", "Rapid Rush"].map(String::from);
        let registry = ["Slow", "Quick", "Agile Aura", "Agile", "quick", "", "Agile Aura", "Slow"].map(String::from);
        assert_eq!(super::move_band_rules(&printed, &registry, &[0, 1, 1, 1, 1, 1, 1, 1]),
            ["Quick", "Rapid Rush", "Agile Aura", "Agile", "quick", "Slow"]);
    }

    /// `move_bands_for_props`'s final assembly (`NmlCore.fold_move_bands`): the spell offsets join the printed bands,
    /// a missing/zero offset changes nothing, opposite signs land on their own band, the Rush offset also feeds Charge,
    /// and the charge-only extra is added BEFORE the independent floor (a negative raw Rush with a positive extra
    /// still floors the Charge band at 0, not at the extra).
    #[test]
    fn the_fold_joins_spell_offsets_and_floors_charge_after_the_extra() {
        // missing and zero offsets: the printed 6"/12" bands, Charge equal to Rush.
        assert_eq!(fold_move_bands(6, 12, 0, 0, 0), [6, 12, 12]);
        // opposite signs: each offset lands on its own band, Charge follows the Rush offset.
        assert_eq!(fold_move_bands(6, 12, 0, 2, -4), [8, 8, 8]);
        // the Rush offset feeds Charge (+4 on both), never Advance.
        assert_eq!(fold_move_bands(6, 12, 0, 0, 4), [6, 16, 16]);
        // negative raw Rush with a positive charge-only extra: the Charge floor is independent of the Rush floor.
        assert_eq!(fold_move_bands(6, -8, 4, 0, 0), [6, 0, 0]);
        // and the extra still widens a nonnegative raw Rush before the floor.
        assert_eq!(fold_move_bands(6, 12, 4, 0, 0), [6, 12, 16]);
    }
}
