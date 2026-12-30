//! Loader for the node corpus written by the original AI planner.
//! Line 1 is `{"profiles": {key: profile}}`, every line
//! after it is one rollout node.
//!
//! The `units` object carries CAPTURE ORDER in its key order, and serde's
//! `MapAccess` hands entries over in document order — that is why the units are
//! read through `Ordered<T>` into a `Vec` and never through `serde_json::Value`
//! (whose default map sorts).

use std::collections::HashMap;
use std::fmt;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::rc::Rc;

use serde::de::{MapAccess, Visitor};
use serde::{Deserialize, Deserializer};

use crate::acts::{rule_on, EPOCH_67_MARKERS_BURSTS, EPOCH_75_TABLE_FIXES, EPOCH_7_TABLE_RULES, EPOCH_8_PLANNER_MENU};
use crate::mods::LiveMod;
use crate::rules::spawn_target_rule;
use crate::state::{
    Bands, Kit, Marker, Mods, Objective, Profile, ProfileCache, ProfileDyn, Profiles, Roster, State,
};

/// Tray-exact series S1 — one model's `kits` entry as the capture writes it.
#[derive(Debug, Default, Deserialize)]
pub(crate) struct PlainKit {
    #[serde(default)]
    weapons: Vec<String>,
    #[serde(default)]
    equipment: u16,
    #[serde(default)]
    wounds_max: i64,
    /// `State::bearers`; absent on every model that carries none and in every older record.
    #[serde(default)]
    auras: Vec<String>,
    /// The other rules this model's item gives (`State::bearers`); same list, same absence.
    #[serde(default)]
    carries: Vec<String>,
}

/// Tray-exact S1b: how many parsed units carried a `kits` list that did not cover exactly their
/// positions (a GDScript-simulated node after casualties — that sim never touches kits). Such a
/// list is refused (none carried) and logged on stderr, the 1st hit and every power of two after.
pub(crate) static KIT_MISMATCHES: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

/// A unit's kits with the same refusal as the loader: a list that does not cover exactly
/// `n_models` is dropped (none carried), counted in `KIT_MISMATCHES` and logged.
fn carry_plain_kits(ui: usize, plain: Vec<PlainKit>, n_models: usize) -> (Vec<Kit>, Vec<String>) {
    let (mut kits, names) = intern_kits(plain);
    if !kits.is_empty() && kits.len() != n_models {
        let n = KIT_MISMATCHES.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
        if n.is_power_of_two() {
            eprintln!("[core-kits] unit #{ui}: {} kits for {n_models} models - none carried (hit #{n})", kits.len());
        }
        kits.clear();
    }
    (kits, names)
}

/// One model's kit as (weapon names, equipment, wounds_max) - the Godot seam's `kits` entry.
pub type RawKit = (Vec<String>, u16, i64);

/// `EPOCH_75_TABLE_FIXES`: the Godot seam hands the table's per-model kits to the core. A game recorded at 74 or below
/// was played while the seam carried none (casualties in slot order), so it replays through the seam without them.
/// Only the seam is gated: the JSON loader has always read `kits`. Also the key-mask gate for `plain_of`'s `kits` write-back.
pub fn seam_reads_kits(rules_epoch: u32) -> bool {
    rule_on(rules_epoch, EPOCH_75_TABLE_FIXES)
}

/// Intern raw per-model kits into unit-local weapon ids (shared by `carry_kits` and `casualty`).
pub(crate) fn intern_raw_kits(raw: Vec<RawKit>) -> (Vec<Kit>, Vec<String>) {
    let plain = raw.into_iter().map(|(weapons, equipment, wounds_max)| PlainKit { weapons, equipment, wounds_max, auras: Vec::new(), carries: Vec::new() }).collect();
    intern_kits(plain)
}

/// The Godot seam's reader of a unit's `kits`: same interning and mismatch refusal as the loader; none below epoch 75.
pub fn carry_kits(ui: usize, raw: Vec<RawKit>, n_models: usize, rules_epoch: u32) -> (Vec<Kit>, Vec<String>) {
    if !seam_reads_kits(rules_epoch) {
        return (Vec::new(), Vec::new());
    }
    let plain = raw.into_iter().map(|(weapons, equipment, wounds_max)| PlainKit { weapons, equipment, wounds_max, auras: Vec::new(), carries: Vec::new() }).collect();
    carry_plain_kits(ui, plain, n_models)
}

/// `State::bearers` of one unit from its models' `auras` lists; none where the unit carries no `kits`.
pub fn bearers_of(kits: &[Kit], auras: Vec<Vec<String>>) -> Rc<Vec<(usize, String)>> {
    let named = auras.into_iter().take(kits.len()).enumerate();
    Rc::new(named.flat_map(|(slot, names)| names.into_iter().map(move |aura| (slot, aura))).collect())
}

/// `State::carried_rules` of one unit: what its entry says, else the carries of its kits (every model of a new game lives).
pub fn carried_of(said: std::collections::BTreeMap<String, i64>, bearers: &[(usize, String)]) -> Rc<std::collections::BTreeMap<String, i64>> {
    let mut start = said;
    if start.is_empty() {
        for (_, rule) in bearers.iter().filter(|b| !b.1.ends_with(" Aura")) {
            *start.entry(rule.clone()).or_insert(0) += 1;
        }
    }
    Rc::new(start)
}

/// The auras slot `slot` of unit `u` lends, as its `kits` entry writes them.
pub fn auras_at(st: &State, u: usize, slot: usize) -> Vec<String> {
    lent_at(st, u, slot, true)
}

/// The `carries` of slot `slot` of unit `u`, as its `kits` entry writes them.
pub fn carries_at(st: &State, u: usize, slot: usize) -> Vec<String> {
    lent_at(st, u, slot, false)
}

fn lent_at(st: &State, u: usize, slot: usize, auras: bool) -> Vec<String> {
    st.bearers.get(u).map_or_else(Vec::new, |a| a.iter().filter(|b| b.0 == slot && b.1.ends_with(" Aura") == auras).map(|b| b.1.clone()).collect())
}

/// The inverse of `carry_kits`, for the seam's `plain_of` (names resolved from the unit table).
pub fn kits_back(kits: &[Kit], names: &[String]) -> Vec<RawKit> {
    kits.iter()
        .map(|k| (k.weapons.iter().map(|&w| names.get(w as usize).cloned().unwrap_or_default()).collect(), k.equipment, k.wounds_max))
        .collect()
}

/// The unit's kits with weapon names interned to unit-local ids, plus the name table.
pub(crate) fn intern_kits(plain: Vec<PlainKit>) -> (Vec<Kit>, Vec<String>) {
    let mut names: Vec<String> = Vec::new();
    let kits = plain
        .into_iter()
        .map(|k| Kit {
            weapons: k.weapons.into_iter().map(|w| match names.iter().position(|n| *n == w) {
                Some(i) => i as u16,
                None => {
                    names.push(w);
                    (names.len() - 1) as u16
                }
            }).collect(),
            equipment: k.equipment,
            wounds_max: k.wounds_max,
        })
        .collect();
    (kits, names)
}

/// A JSON object read as an ordered `Vec` of entries.
pub(crate) struct Ordered<T>(pub(crate) Vec<(String, T)>);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Ordered<T> {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        struct V<T>(std::marker::PhantomData<T>);
        impl<'de, T: Deserialize<'de>> Visitor<'de> for V<T> {
            type Value = Ordered<T>;
            fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
                f.write_str("a JSON object")
            }
            fn visit_map<A: MapAccess<'de>>(self, mut m: A) -> Result<Ordered<T>, A::Error> {
                let mut out = Vec::with_capacity(m.size_hint().unwrap_or(16));
                while let Some((k, v)) = m.next_entry::<String, T>()? {
                    out.push((k, v));
                }
                Ok(Ordered(out))
            }
        }
        d.deserialize_map(V(std::marker::PhantomData))
    }
}

fn neg_one() -> i64 {
    -1
}

#[derive(Deserialize)]
pub(crate) struct PlainUnit {
    #[serde(default)]
    player: i64,
    #[serde(default)] owner: Option<i64>,
    #[serde(default)]
    alive: i64,
    #[serde(default)]
    activated: bool,
    #[serde(default)]
    shaken: bool,
    #[serde(default)]
    fatigued: bool,
    #[serde(default)]
    in_cover: bool,
    #[serde(default)]
    aircraft: bool,
    #[serde(default)]
    dormant: bool,
    /// The tray strength of a DORMANT unit (`battle_sim.gd:1539-1543`): the
    /// living-model count and their current wounds, written by the recorder
    /// only inside its `if dormant:` arm. `#[serde(default)]` because every
    /// corpus recorded before this reader carries neither key on ANY unit.
    #[serde(default)]
    dormant_models: i64,
    #[serde(default)]
    dormant_wounds: Vec<i64>,
    #[serde(default)]
    casts: i64,
    #[serde(default)]
    lends: i64,
    #[serde(default)]
    morale_bonus: i64,
    #[serde(default = "neg_one")]
    ambush_arrived_round: i64,
    #[serde(default = "neg_one")]
    earliest_arrival_round: i64,
    #[serde(default)]
    wound_frac: f64,
    #[serde(default)]
    positions: Vec<[f64; 3]>,
    #[serde(default)]
    wounds: Vec<i64>,
    #[serde(default)]
    radii: Vec<f64>,
    /// Per-model base turn in radians (Godot's `rotation.y`), slot-aligned with `positions`;
    /// absent/empty = every model stands straight (0).
    #[serde(default)]
    base_turns: Vec<f64>,
    /// Tray-exact series S1, slot-aligned with `positions`; absent = none carried.
    #[serde(default)]
    kits: Vec<PlainKit>,
    /// Ruling D16: the command-group bearer's current slot, -1 = killed; absent = never set (a command group then starts
    /// with its last slot, `State::initial_cmd_bearer`; every other unit has none, as every record before it).
    #[serde(default)]
    cmd_bearer: Option<i64>,
    /// KIT-BEARER-NAME: the Musician's own bearer slot when another model carries it, -1 = killed; absent = it rides with
    /// `cmd_bearer`.
    #[serde(default)]
    cmd_musician: Option<i64>,
    /// Caster Group (pending epoch 246): the bearer's current slot, -1 = cleared/none; absent = never set (the core names
    /// the default bearer for an eligible new game).
    #[serde(default)]
    caster_bearer: Option<i64>,
    /// Caster Group: true once this group's first cast attempt committed the bearer; absent = false.
    #[serde(default)]
    caster_committed: bool,
    /// Caster Group: the card's model numbers (1-based) slot-aligned with `positions`; absent = none supplied.
    #[serde(default)]
    model_numbers: Vec<i64>,
    #[serde(default)]
    speed_debuff: Vec<crate::mods::SpeedDebuff>,
    /// `State::carried_rules`; absent = counted off the kits (a game's first state), none without kits.
    #[serde(default)]
    carried_rules: std::collections::BTreeMap<String, i64>,
    /// AoF: Regiments (RG-01, design L14): the tray's yaw (radians, Godot `rotation.y`), the centre of its front edge
    /// (metres), its files and its starting size. All four absent = no regiment pose (every other unit, every record
    /// before them); `start_models` absent = the models on the table.
    #[serde(default)]
    facing: Option<f64>,
    #[serde(default)]
    anchor: Option<[f64; 3]>,
    #[serde(default)]
    frontage: Option<u8>,
    #[serde(default)]
    start_models: Option<u16>,
    #[serde(default)]
    mods: Mods,
    #[serde(default)]
    mods_base: Mods,
    /// NML-1073 S1 attachment keys (battle_sim.gd:1249-1258). Absent on a corpus
    /// recorded before that commit, which is what the defaults answer.
    #[serde(default)]
    attached: Vec<String>,
    #[serde(default)]
    attached_to: String,
    #[serde(default)]
    los: Option<HashMap<String, bool>>,
    /// NML-1073 M2-0c/M2-0d gate reads — present on the ACT corpus only
    /// (`AiActRecorder._stamp_gate_reads`, battle_sim.gd:1402). The node corpus
    /// carries none of them, which is what the defaults answer.
    /// ABSENT on the node corpus, which is why this is an `Option`: the
    /// fallback is the unit's PROFILE `move_bands` (also a
    /// `SoloController.sim_move_bands` reading, taken once per game), not
    /// `Bands::default()` — a defaulted 6"/12" would answer for a Slow unit
    /// that the profile already reads as 4"/8".
    #[serde(default)]
    bands: Option<Bands>,
    #[serde(default)]
    shroud: Option<Vec<f64>>,
    #[serde(default)]
    charge_no_difficult: bool,
    #[serde(default = "default_probe_r")]
    charge_probe_r: f64,
    /// NML-1073 M2-5b — the DYNAMIC half of the unit's profile AS OF THIS
    /// ACTIVATION (`BattleSim.unit_profile_dyn`, stamped by
    /// `AiActRecorder._stamp_gate_reads`). `None` on the node corpus and on any
    /// act corpus recorded before M2-5b, where the header's deployment reading
    /// is all there is.
    #[serde(default)]
    prof: Option<ProfileDyn>,
    /// NML-1152 step 10 — the per-unit ledger the table keeps BETWEEN
    /// activations (`AiActRecorder._ledger_of`, act_recorder.gd). `None`
    /// (`#[serde(default)]`, no special-cased fallback) for a corpus recorded
    /// before this key exists on ANY unit — `state_of` then touches nothing
    /// it did not touch before, byte-identical on an old corpus. `Some({})`
    /// (this port's own "nothing recorded" reading) is NOT the same signal:
    /// it still folds, onto the same -1/0/empty values the struct already
    /// carries, because a `ledger`-aware corpus's silence is itself data (see
    /// `growth_round`'s derivation below).
    #[serde(default)]
    ledger: Option<PlainLedger>,
}

/// One `_solo_record_spell_mod` record (main.gd:3649-3670) as the table wrote it
/// verbatim into `unit_properties["spell_records"]` — only the fields this core
/// has a `LiveMod` consumer for are read; the rest (`range_in`,
/// `advance_in`, `rush_in`, `granted_to`) are ignored by serde, not an error,
/// so the table can grow the record without breaking this reader. The three
/// ap/def knobs are read since seam 4 step 1 (epoch 7); `state_of`'s gate
/// keeps a record stamped below 7 ignoring them. `spell` (the record's own
/// name) joined at seam 4 step 2 — rules-must-log names each firing record
/// by it (main.gd:5560); no fold reads it. `advance_in`/`rush_in` STAY
/// ignored on purpose — the anti-double-count rule of the Great Musician
/// port (epoch 12): the table's move knob is already inside the recorded
/// `State.bands` (battle_sim.gd:1707 -> SoloController.sim_move_bands ->
/// move_bands_for_props), so a table-loaded `LiveMod` must carry
/// `move_mod == 0` by construction and only the core's own rows add a
/// delta. No field is parsed for them here, ever.
#[derive(Deserialize)]
pub(crate) struct PlainBuff {
    #[serde(default)]
    pub(crate) spell: String,
    #[serde(default)]
    pub(crate) hit_mod: i64,
    #[serde(default)]
    pub(crate) casting_mod: i64,
    #[serde(default)]
    pub(crate) morale_mod: i64,
    #[serde(default)]
    pub(crate) ap_mod: i64,
    #[serde(default)]
    pub(crate) def_mod: i64,
    #[serde(default)]
    pub(crate) defense_mod: i64,
    #[serde(default)]
    pub(crate) range_in: i64,
    #[serde(default)]
    pub(crate) grants_rule: String,
    #[serde(default)]
    pub(crate) scope: String,
    #[serde(default)]
    pub(crate) beneficiary: String,
    #[serde(default)]
    pub(crate) duration: String,
    /// `offered` — the table's mark on a lent rule whose move the core left to the unit's player (`State::step_offered`).
    #[serde(default)]
    pub(crate) offered: bool,
    /// `LiveMod::model`.
    #[serde(default)]
    pub(crate) model: bool,
}

impl PlainBuff {
    /// CC-8b: convert a table-shaped `PlainBuff` into a `LiveMod` — shared by `fold_ledger` (capture) and `sim::tray_cast`
    /// (core-resolved buff/debuff spells) so both paths build the exact same record.
    pub(crate) fn to_live_mod(&self, rules_epoch: u32) -> LiveMod {
        let epoch7 = rule_on(rules_epoch, EPOCH_7_TABLE_RULES);
        LiveMod {
            hit_mod: self.hit_mod,
            casting_mod: self.casting_mod,
            morale_mod: self.morale_mod,
            ap_mod: if epoch7 { self.ap_mod } else { 0 },
            def_mod: if epoch7 { self.def_mod } else { 0 },
            defense_mod: if epoch7 { self.defense_mod } else { 0 },
            // The Great Musician port's anti-double-count rule: a table-loaded row NEVER carries the move knob —
            // the table's `advance_in`/`rush_in` are unparsed and their inches already ride the recorded `bands`.
            move_mod: 0,
            range_in: if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) { self.range_in } else { 0 },
            grants_rule: Rc::from(self.grants_rule.as_str()),
            scope: Rc::from(self.scope.as_str()),
            // `EPOCH_199_MARK_GRANTS`: Unwieldy is the picked unit's own handicap, not a gain of whoever attacks it.
            attackers: self.beneficiary == "attackers" && !(rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && self.grants_rule == "Unwieldy"),
            model: self.model,
            once: self.duration == "once",
            game: self.duration == "game",
            name: Rc::from(self.spell.as_str()),
        }
    }
}

/// `AiActRecorder._ledger_of` (act_recorder.gd) — `{}` for a unit with nothing
/// recorded, which is exactly what `PlainLedger`'s own field defaults answer, so
/// no special casing is needed for the "empty object, not missing" convention.
/// `growth` is the unit's SINGLE marker counter (`unit_properties["growth_
/// <rule>"]` summed, main.gd:16979) — no "round" of its own; `state_of` derives
/// `growth_round` from facts already on the unit (see below). `pub` because the
/// Godot seam (`nml-core-godot` plain.rs) deserializes the same record and
/// folds it through `fold_ledger`.
#[derive(Deserialize)]
pub struct PlainLedger {
    #[serde(default)]
    buffs: Vec<PlainBuff>,
    #[serde(default = "neg_one")]
    hit_and_run_round: i64,
    #[serde(default = "neg_one")]
    fired_round: i64,
    #[serde(default = "neg_one")]
    dash_round: i64,
    /// Wave 4 — `unit_properties["delayed_action_round"]`
    /// (`SoloController.delayed_action_stamp`, solo_controller.gd:7969), the
    /// once-per-ROUND Pass Turn stamp. Absent from every corpus recorded before
    /// this key, and `-1` there — so an old act replays with the pass unspent,
    /// exactly as it did.
    #[serde(default = "neg_one")]
    delayed_action_round: i64,
    /// Wave 4 — `unit_properties["activated_via_coordinate"]`
    /// (`GameUnit.mark_activated_via_coordinate`, game_unit.gd:323), the
    /// anti-chain stamp of a unit that took its activation from somebody
    /// else's Coordinate hand-off. A BOOL on the wire because that is what the
    /// table keeps and erases per round; the fold below turns it into the
    /// state's round stamp. Absent (and `false`) in every corpus recorded
    /// before this key, which replays exactly as it did.
    #[serde(default)]
    activated_via_coordinate: bool,
    #[serde(default = "neg_one")]
    vs_mark_round: i64,
    #[serde(default)]
    growth: i64,
    /// The part of `growth` earned by ignoring wounds. Absent in older recordings.
    #[serde(default)]
    growth_regenerative_strength: i64,
    /// Wave 4 follow-up — `unit_properties["vengeance_markers"]` (main.gd:
    /// 5898), the Vengeance marker pool ON the unit (the destroyer's bank).
    /// Absent from every corpus recorded before this key, and `0` there — an
    /// old act replays unmarked, exactly as it did.
    #[serde(default)]
    vengeance_markers: i64,
    /// Wave 6 (`EPOCH_61_PRECISION_MARKERS`) — `unit_properties["spot_markers"]
    /// (main.gd:10067) and `["tag_markers"]`: the Precision Spotter/Tag marker
    /// pools ON the unit. Absent from every corpus recorded before this key,
    /// and `0` there — an old act replays unmarked, exactly as it did.
    #[serde(default)]
    spot_markers: i64,
    #[serde(default)]
    tag_markers: i64,
    /// `unit_properties["spotted_round"]` (main.gd:10182) — the spotter's
    /// once-per-ACTIVATION round stamp; `-1` (absent) on every older corpus.
    #[serde(default = "neg_one")]
    spot_round: i64,
    /// The Precision family's once-per-game latches (the `storm_used` shape):
    /// the DISPLAY names whose `precision_tag_used`/`precision_target_used`
    /// flag stands (act_recorder.gd `_ledger_of`). Empty on every older corpus.
    #[serde(default)]
    precision_used: Vec<String>,
    /// Block B8 — `unit_properties["second_wind_used"]` (solo_controller.gd:
    /// 10474), per unit, ONCE per game (no "round" derivation, unlike growth).
    #[serde(default)]
    second_wind_used: bool,
    #[serde(default)]
    second_wind_start: Option<i64>,
    #[serde(default)]
    second_wind_uses: i64,
    /// D19 (a), `EPOCH_67_MARKERS_BURSTS` — `unit_properties["surprise_attack_used"]`
    /// (`sim::tray_surprise_attack`), the "first activation" latch,
    /// per unit, ONCE per game (the `second_wind_used` shape). Absent from
    /// every corpus recorded before this key, and `false` there — an old act
    /// replays with the burst unspent, exactly as it did.
    #[serde(default)]
    surprise_attack_used: bool,
    /// Wave 4 — `unit_properties["reinforcement_spent"]` (main.gd:10344), the
    /// S5 withdraw-and-recreate promise, once per unit and never reset. Absent
    /// from every corpus recorded before this key, and `false` there — so an
    /// old act replays with the rule unspent, exactly as it did. Without the
    /// row a replayed act would let a unit the TABLE already returned withdraw
    /// a second time: the `#493`/`#498` divergence shape.
    #[serde(default)]
    reinforcement_used: bool,
    /// Wave 3 — the Storm Attack family's once-per-game flags (main.gd:17244
    /// writes `storm_used_<snake>`), recorded as the DISPLAY names whose flag
    /// stands (act_recorder.gd `_ledger_of`). Empty on every older corpus.
    #[serde(default)]
    storm_used: Vec<String>,
    /// Wave 5 group (b) — the once-per-game FEAT latch (the Storm Attack
    /// shape): the DISPLAY names whose `speed_feat_used_<snake>` /
    /// `takedown_bonus_used_<snake>` flag stands (solo_controller.gd:1712,
    /// main.gd:17021 — FEAT PR 2 adds the Takedown family), folded into
    /// `State.feats_used` so a later act replays with the latch CLOSED.
    /// Empty on every older corpus.
    #[serde(default)]
    feats_used: Vec<String>,
    /// G4-H-LIM (`EPOCH_73_V36`) — `unit_properties["limited_used"]`
    /// (`SoloController.mark_limited_used`): the weapon names this unit has
    /// already fired under Limited (once per game), written by act_recorder.gd
    /// `_ledger_of`. Absent from every corpus recorded before this key, and
    /// empty there — an old act replays with every Limited weapon fresh.
    #[serde(default)]
    limited_used: Vec<String>,
    /// G4-H-MOVED (`EPOCH_73_V36`) — `unit_properties["moved_round"]` (main.gd `_solo_animate_move`): the
    /// round the unit last executed a move, written by act_recorder.gd `_ledger_of`. Absent from every
    /// corpus recorded before this key — an old act replays with every unit "never moved" (-1).
    #[serde(default)]
    moved_round: Option<i64>,
    /// Lead ruling R2 (`EPOCH_110_EDITION_361`): the round of the unit's last move in its OWN activation
    /// (`unit_properties["act_moved_round"]`), written by act_recorder.gd `_ledger_of` from that epoch; absent = -1.
    #[serde(default)]
    act_moved_round: Option<i64>,
    /// Wave 5 (PR 1's recorder): the `{"used", "to"}` block; `to` arrives as the `"(x, y)"` Vector2 string.
    #[serde(default)]
    teleport: Option<PlainTeleport>,
    /// Wave 3 batch D (`EPOCH_67_MARKERS_BURSTS`, D42 a) —
    /// `unit_properties["piercing_tag_markers"]` / `["piercing_tag_source"]`
    /// (act_recorder.gd `_ledger_of`): the Piercing-Tag family's marker pool
    /// ON the tagged unit, and which name placed it last.
    /// `piercing_tag_source == "Piercing Target"` is what keeps
    /// `fold_ledger` from marking the pool spend-whole (see
    /// `State.piercing_tag_persistent`). Absent from every corpus recorded
    /// before this key, and `0`/`""` there — an old act replays unmarked,
    /// exactly as it did.
    #[serde(default)]
    piercing_tag_markers: i64,
    #[serde(default)]
    piercing_tag_source: String,
    /// `EPOCH_199_MARK_GRANTS` — `unit_properties["piercing_spot_markers"]`; absent and 0 in every older corpus.
    #[serde(default)]
    piercing_spot_markers: i64,
    /// C-12 — `unit_properties["piercing_tag_used"]` (`sim::tray_piercing_tag`): the bearer's
    /// once-per-game placement latch, the `second_wind_used` shape. Absent from every corpus recorded
    /// before this key, and `false` there — an old act replays with the tag unplaced, exactly as it did.
    #[serde(default)]
    piercing_tag_used: bool,
}

/// The `teleport` block; `to` is a `[x, y]` pair or a `"(x, y)"` string.
#[allow(dead_code)] // deserialize-only: serde fills these, no reader needs them
#[derive(Deserialize)]
pub(crate) struct PlainTeleport { #[serde(default)] used: bool, to: Vec2Wire }

#[allow(dead_code)] // deserialize-only: the variants only exist so serde can parse the block
#[derive(Debug, Clone, Deserialize)]
#[serde(untagged)]
enum Vec2Wire { Pair([f64; 2]), Str(String) }

/// `SeparationChecker.DEFAULT_BASE_RADIUS_M` — the fallback
/// `BattleSim.charge_illegal_plain` (battle_sim.gd:1563) reads for an absent key.
fn default_probe_r() -> f64 {
    0.016
}

/// One `markers_meta` entry as either writer spells its carrier: the core as a
/// roster index (`plain_of`), the table as the unit KEY, "" for none
/// (`BattleSim.state_to_plain` passes `SoloController.mission_markers` through).
/// `state_of` resolves a key against the roster — the twin of plain.rs's mapping
/// for the Godot seam; a key the roster does not hold reads as no carrier.
#[derive(Deserialize)]
pub(crate) struct PlainMarker {
    #[serde(default)]
    carried_by: Option<serde_json::Value>,
    #[serde(flatten)]
    marker: Marker,
}

impl PlainMarker {
    fn resolve(self, roster: &Roster) -> Marker {
        let carried_by = match self.carried_by {
            Some(serde_json::Value::String(key)) => roster.index.get(&key).map_or(-1, |&i| i as i64),
            Some(v) => v.as_i64().unwrap_or(-1),
            None => -1,
        };
        Marker { carried_by, ..self.marker }
    }
}

#[derive(Deserialize)]
pub(crate) struct PlainState {
    #[serde(default)]
    sidestep_budget: crate::state::SidestepBudget,
    round: i64,
    rounds_total: i64,
    #[serde(default)]
    scoring: String,
    #[serde(default)]
    objectives: Vec<Objective>,
    #[serde(deserialize_with = "units_in_capture_order")]
    units: Ordered<PlainUnit>,
    #[serde(default)]
    markers_meta: Vec<PlainMarker>,
    #[serde(default)]
    destroy_seq: Vec<i64>,
    #[serde(default)]
    attacker: i64,
    #[serde(default)]
    vp: Option<serde_json::Value>,
    #[serde(default)]
    vp_flavour: Option<serde_json::Value>,
    #[serde(default)]
    vp_memo: Option<serde_json::Value>,
    #[serde(default)]
    cast_events: Vec<serde_json::Value>,
    /// One string per unit in capture order, one character per unit: "1" = the
    /// line of fire is clear (`State::los_clear`). Written by
    /// `BattleSim.state_to_plain`; absent when the state has no los_blocked seam.
    #[serde(default)]
    los_pairs: Option<Vec<String>>,
}

/// One rollout action from `Policy::policy_candidates` in playout.rs.
#[derive(Debug, Clone, Deserialize)]
pub struct Action {
    pub kind: i64,
    pub unit: String,
    #[serde(default)]
    pub dest: Option<[f64; 3]>,
    #[serde(default)]
    pub shoot: Option<String>,
    #[serde(default)]
    pub charge: Option<String>,
    /// "patient" is a FLAG on the ADVANCE candidate (ai_planner.gd:517-545), not a key.
    #[serde(default)]
    pub patient: bool,
    /// NML-1150 — SPLIT FIRE's aim, when the act carries it: per (member,
    /// weapon) the target key the table resolved that shot at
    /// (`_solo_pick_overlay_target` main.gd:4011). The act's `shoot` key is the
    /// PLANNER's one pick and cannot hold this, so a replay gate reads the
    /// table's own per-shot record and hands it over. AIMING only: every die
    /// count and face stays port-computed. Absent = the act's one target.
    #[serde(default)]
    pub split: Option<Vec<SplitShot>>,
    /// Wave 5 — the record's landing centroid (joined off the NEXT act's ledger).
    #[serde(default)]
    pub teleport: Option<[f64; 2]>,
    /// NML-1152 B14 step 1 (Bounding) — the table's own controller-seeded
    /// placement roll(s) for THIS activation, joined on from `act_recorder.gd`'s
    /// `AiActRecorder.traced` line the same way `split` is joined from
    /// shots.jsonl (the roll happens inside `_act()`, after the pick's own act
    /// line already flushed, so it can never ride the act line itself). Absent
    /// = no traced draw this activation — every corpus recorded before this,
    /// and every self-play game (no table die to record), replay unchanged.
    #[serde(default)]
    pub traced: Option<Vec<TracedRoll>>,
}

/// One entry of `Action::traced` — a controller-seeded (non-tray) rule roll the
/// table recorded for this activation. `faces`/`plus` are the table's own
/// draw; `bonus_in` rides along for human/debug reading only — the twin
/// derives the band bonus itself (`sim::bounding_bonus_in`) rather than
/// trusting a redundant number.
#[derive(Debug, Clone, Deserialize)]
pub struct TracedRoll {
    pub tag: String,
    #[serde(default)]
    pub faces: Vec<i64>,
    #[serde(default)]
    pub plus: i64,
    /// The member who rolled, where squad and joined Hero roll each for himself; absent = the unit.
    #[serde(default)]
    pub unit: Option<String>,
}

/// One entry of `Action::split` — the table's own record of one shot
/// (shots.jsonl's `member`/`weapon`/`target`, the target mapped to a key).
#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct SplitShot {
    pub member: String,
    pub weapon: String,
    pub target: String,
}

#[derive(Deserialize)]
struct PlainNode {
    state_before: PlainState,
    action: Action,
    state_after: PlainState,
    score: f64,
    player: i64,
    /// The mover's cover at its destination — `resolve`'s recorded `terrain_at`
    /// answer; absent on a node whose action has no dest.
    #[serde(default)]
    cover_dest: Option<bool>,
    /// Which leaf priced this node: RICH (`score + reply_threat`) or CHEAP
    /// (`score` alone) — `Policy::policy_step` in playout.rs.
    #[serde(default)]
    rich: bool,
}

#[derive(Debug)]
pub struct Node {
    pub state_before: State,
    pub action: Action,
    pub state_after: State,
    /// The score `AiMissionEval.score` returned for `state_after` in the game.
    pub score: f64,
    pub player: i64,
    /// `resolve`'s terrain answer for this node; `None` when the action has no dest.
    pub cover_dest: Option<bool>,
    /// True when the recorded score carries the reply threat (the RICH leaf).
    pub rich: bool,
}

/// Which A/B seams `resolve()` branched on while the corpus was played —
/// header line 1's `"seams"` (ai_planner.gd:483-489, added with M1-3).
/// A corpus recorded before that (the M1-2 one) has no key and defaults to
/// both OFF, which is what it was probed to be.
#[derive(Debug, Clone, Copy, Default, PartialEq, Deserialize)]
pub struct Seams {
    /// `BattleSim.spacing_enabled()` — NML_SIM_SPACING, battle_sim.gd:25-31.
    #[serde(default)]
    pub spacing: bool,
    /// `BattleSim.cast_phase_enabled()` — NML_SIM_CAST, battle_sim.gd:37-42.
    #[serde(default)]
    pub cast: bool,
    /// NML-1157 — a combat intent aimed at a JOINED HERO resolves to its HOST
    /// while the host still has living models, the way `main._solo_combat_unit`
    /// (:8452) resolves it and GF v3.5.1 p.14 writes it. See `sim::combat_unit`.
    ///
    /// Default OFF, and it must stay off for every RECORDED corpus: the table
    /// itself let 352 of `qbg_ref`+`qag_ref`'s 16 043 acts name a joined hero,
    /// so a bundle replayed with the rule ON would part from its own dice.
    #[serde(default)]
    pub hero_last: bool,
    /// NML-1157 — the CASTER is read off the whole activating chain (host plus
    /// its alive attached heroes), not off the host alone. `Caster(X)` is a hero
    /// rule, a joined hero never activates on its own, and both cast paths read
    /// `statics[profile[si]].is_caster` / `state.casts[si]` — so on
    /// `~/selfplay_out/gen0_teacher` all 13 caster units are attached heroes and
    /// **0 of 52** chain activations ever cast, with `cast` on or off. See
    /// `sim::caster_of`.
    ///
    /// Default OFF: it moves the LEGACY spell rider's volley EV as well as the
    /// sub-phase, so every corpus recorded before it replays unchanged.
    #[serde(default)]
    pub cast_fold: bool,
    /// NML-1073 M4-7 — NML_SIM_PATH: the imagined move follows a tier-2
    /// `mv::reach` route instead of a straight line. No corpus was ever
    /// recorded with it, so it defaults OFF and every recorded rollout replays
    /// digest-identical.
    #[serde(default)]
    pub path: bool,
    /// NML-1073 M5 D1-B4b — the trainer plays `hero_attach="table"`, so a
    /// JOINED HERO is folded into its host the way the live game folds it:
    /// the host's activation marks the hero activated too
    /// (`SoloController.can_activate` solo_controller.gd:411 — a joined hero
    /// never activates alone) and the hero's models take the host's
    /// displacement (`_moving_models` :5319-5321 walks
    /// `get_alive_models_with_attached()`).
    ///
    /// A SEAM and not a plain rule, because `BattleSim` — the parity authority
    /// for every planner gate — does neither: `ai_planner.gd:27/131/645`
    /// filters on player/activated/alive only, and `battle_sim.gd:699-700`
    /// moves `su["positions"]` and nothing else. A table RECORDING carries
    /// attachment on every host, so folding it in unconditionally would move
    /// the recorded rollout values and redden GATE G5. Default OFF: no corpus
    /// moves. `selfplay.play_game(hero_attach="table")` turns it on, which is
    /// what stops an attached hero from both firing in its host's volley
    /// (D1-B4b) and spending a full activation of its own.
    #[serde(default)]
    pub hero_attach: bool,
    /// NML-1073 M5 D5-1 — the trainer plays `charge_landing="table"`, so a
    /// CHARGE fights only when the table would have fought it.
    ///
    /// Landing within `MELEE_ENGAGE_IN` is only the FIRST question
    /// the AI melee check asks. The second is whether the
    /// SNAP that closes the residual base gap still fits the move budget the
    /// charge left over: `snap_charge(unit, target, last_move_remaining_in())`
    /// returning negative is a falls-short and no fight (main.gd:8015-8022,
    /// solo_controller.gd:8639/8644/8659). On `~/selfplay_out/qbe_ref` that one
    /// gate accounts for 53 of the 116 recorded charges the table never fought,
    /// all of them landed within an inch — median residual 0.14".
    ///
    /// WHAT THIS SEAM DOES NOT DO, so the number is not read as more than it
    /// is: the port's move is still a rigid translation toward the planner's
    /// `dest`, so its spent arc is a LOWER bound on the table's bent route and
    /// the gate under-refuses. Routing the move is D5-2 and it needs the exact
    /// solver — the tier-2 `mv::reach` route was measured here and is WORSE
    /// (its coarse arc starves charges the table lands).
    ///
    /// Default OFF: every corpus recorded before this replays unchanged.
    #[serde(default)]
    pub charge_landing: bool,
    /// NML-1073 M5 D6a-B4 — `Knobs::sighting == Model`: the tray volley counts
    /// its shooters per model and per weapon instead of taking the unit's
    /// `alive`. Scoped to the TRAY resolver on purpose: the planner's EV must
    /// keep scaling by `alive` on both sides, because the table itself is
    /// asymmetric — it plans in `alive` (`AiEv.shoot_ev` via
    /// `sim::profiles_of`) and resolves in `sighted`.
    #[serde(default)]
    pub sighting: bool,
    /// NML-1073 M5 D5-2 — the trainer plays `movement="table"`, so a CHARGE
    /// MOVES the way the table moves it: per model, routed by the M4 movement
    /// port (`mv::step::charge_move`) around walls and terrain on the table's
    /// own arc budget, instead of one rigid translation of the whole unit.
    ///
    /// It is the other half of `charge_landing`: D5-1's second engage gate asks
    /// whether the snap still fits the leftover budget, and with a rigid delta
    /// that leftover is a LOWER bound on the table's bent route. With this seam
    /// the arc is measured off the SOLVER's own per-model trails
    /// (`last_move_remaining_in` solo_controller.gd:8659), so the gate finally
    /// asks the table's question with the table's number.
    ///
    /// Default OFF: every corpus recorded before this replays unchanged, and a
    /// `BattleSim` rollout keeps its cheap straight-line imagination.
    #[serde(default)]
    pub movement: bool,
    /// NML-1152 S3 — the RED switch for the NON-charge half of `movement`: with
    /// it on, ADVANCE/RUSH fall back to the rigid translation while CHARGE still
    /// goes through the port, so a gate can prove the numbers S3 moved come back
    /// (`--red-move-rigid`). Default OFF, so nothing replays differently.
    #[serde(default)]
    pub move_rigid: bool,
    /// `movement` limited to its plain ADVANCE/RUSH routing: the CHARGE port
    /// (aim, arc budget, falls-short snap), the oval engage gaps and the Hit &
    /// Run kite keep their rigid / radius readings. The seam the search's ROOT
    /// moves are to use under `route_root` (the measured cheap form of table
    /// thinking: the routing alone carried the strength, the other pieces
    /// nothing). DORMANT: no header sets it; tests do.
    #[serde(default)]
    pub plain_only: bool,
    /// NML-1073 M5 D1-B8 — the RED switch for the p.12 DANGEROUS-terrain test,
    /// and inverted on purpose: the test is not a research seam but a rule, so
    /// `false` (the `Default`, and every corpus's) RUNS it. It fires only on the
    /// `dice="table"` path, which is why an EV planner seat can leave it alone.
    #[serde(default)]
    pub no_dangerous: bool,
    /// NML-1073 M5 D5-4 — the RED switch for the attached-hero fold of the
    /// engage test, inverted on purpose: the fold is not a research seam of its
    /// own but the second half of `hero_attach`, so `false` (the `Default`, and
    /// every corpus's) FOLDS. It can only ever matter where `hero_attach` is on.
    #[serde(default)]
    pub no_engage_fold: bool,
    /// NML-1160 — `Knobs::los_model`: the state's sight seams carry the table's
    /// per-MODEL answer (`sight::sight_matrix`), re-stamped between activations
    /// by the caller the way `BattleSim.capture` re-runs `_has_los` every time.
    /// `sim::refresh_los_pairs` then leaves the matrix alone, because a clone
    /// inherits `los` untouched on the table too (battle_sim.gd:1644-1651) and
    /// rewriting a moved row with the CENTRE probe would swap the answer back.
    #[serde(default)]
    pub los_model: bool,
    /// W2 S0 — `Knobs::melee_reach == MeleeReach::Table`: a strike phase scales
    /// its attacks by the models within the p.9 2" reach of an enemy model
    /// (`combat::striking_models`) instead of the whole unit's `alive` count.
    /// Default OFF: every corpus recorded before this replays byte-identical.
    #[serde(default)]
    pub melee_reach: bool,
    /// W1 — whether `resolve` will resolve a MOVED unit's volley at all.
    /// `sim.rs` has always had the ADVANCE arm, and has always declined it two
    /// lines later (`Unsupported::MovedShootLos`): `sees` and `State::los_clear` are read
    /// off rows recorded for the PRE-move centre, and no recorder ever wrote
    /// the post-move answer, because the recorded policy candidates never paired a shoot
    /// with a move. `menu_wide` puts that pairing in the menu, so the resolve
    /// has to be able to answer — from the BOARD, `Terrain::los_blocked` on the
    /// post-move centres, which is the same source `tools/core_selfplay.gd:675`
    /// stamps `los_pairs` from and the same probe `menu::safe_advance` already
    /// makes. Default OFF: the decline stands, so every recorded corpus is
    /// byte-identical and nothing that replays today changes its answer.
    #[serde(default)]
    pub moved_shoot: bool,
    /// `Knobs::dangerous_end_morale` (DEFECT_LEDGER #12) passed straight
    /// through, not inverted: a NEW rule, so `false` (the `Default`, and
    /// every corpus recorded before it) SKIPS the p.10 test, matching the
    /// bug this replaces exactly for corpora that predate it.
    #[serde(default)]
    pub dangerous_end_morale: bool,
    /// `Knobs::dangerous_replay` (G4R5 R1) passed straight through: replay gates only, None in play.
    #[serde(default)]
    pub dangerous_replay: Option<(i64, i64)>,
    /// aifix D1 — the imagined morale test fails with its probability (a
    /// deterministic dither) instead of the 50 % cliff. Default OFF.
    #[serde(default)]
    pub morale_by_probability: bool,
    /// Inventory C02 — see `Knobs::fire_in_range_only`: the imagined volley prices only the models within a
    /// weapon's range. Default OFF.
    #[serde(default)]
    pub fire_in_range_only: bool,
    /// Inventory C12 — see `Knobs::hero_counts_in_size`: a joined hero counts in the unit size for half
    /// strength and morale. Needs `hero_attach`. Default OFF.
    #[serde(default)]
    pub hero_counts_in_size: bool,
    /// Inventory C08 — see `Knobs::fearless_roll_when_shaken`: a Shaken Fearless unit keeps its 4+ roll in the
    /// imagined morale test. Default OFF.
    #[serde(default)]
    pub fearless_roll_when_shaken: bool,
    /// Inventory C03 — see `Knobs::casualties_bearers_last`: special-weapon bearers fall last in the imagined
    /// volley. Default OFF.
    #[serde(default)]
    pub casualties_bearers_last: bool,
    /// Inventory C01/C27 — see `Knobs::range_by_base_edge`: the imagined volley measures range and
    /// the over-9" modifiers base edge to base edge. Default OFF.
    #[serde(default)]
    pub range_by_base_edge: bool,
    /// aifix D2 — the reply threat also prices charges (`melee_threat`, inside
    /// 12") and skips Shaken enemies. Default OFF.
    #[serde(default)]
    pub reply_v2: bool,
    /// aifix E5 — mid-round the reply threat skips enemies that already activated. Default OFF.
    #[serde(default)]
    pub reply_skip_activated: bool,
    /// aifix D2c — Immobile/Artillery enemies neither advance-shoot nor charge in the v2 reply.
    /// Default OFF.
    #[serde(default)]
    pub reply_hold_gate: bool,
    /// Inventory T03-T06 — see `Knobs::reply_threat_by_speed`: the v2 reply prices the enemy's charge and
    /// advance by its own live bands, the base-edge gap, and never charges an Aircraft. Default OFF.
    #[serde(default)]
    pub reply_threat_by_speed: bool,
    /// Tray-exact series (maintainer D151 = B, 03.10.): ON from `EPOCH_70_TRAY_EXACT`.
    /// The two builders that read a header (`plan::seams_of`, the trainer's
    /// `nml-core-py` seam) derive it from `rules_epoch`, so a record below 70
    /// replays the old slot order and flags byte-exact. Tests set it directly.
    #[serde(default)]
    pub tray_exact: bool,
    /// Fantasy-table S2 — DORMANT: with it, the table-style sight sweep also reads
    /// the header's freely placed shelf pieces as boxes (`sight::zones_of_with`), the
    /// way the table reads sandbox volumes. No header sets it: every corpus
    /// and rollout reads painted cells only, as recorded. Tests set it.
    #[serde(default)]
    pub shelf_sight: bool,

    /// GF Advanced Rules v3.5.1 p.9 "Consolidation Moves" — `consolidate=
    /// "table"` in the header: after a melee that wipes one side, the survivor
    /// may move up to 3" via `mv::step::plain_move`, toward the nearest
    /// objective its side doesn't already control, else the nearest living
    /// enemy — `SoloController.consolidate_after_melee_win`
    /// solo_controller.gd:4603. Default OFF: no corpus recorded before it
    /// moves, and neither side destroyed (the p.9 1" separation instead) is
    /// not ported here.
    #[serde(default)]
    pub consolidate: bool,
    /// `Knobs::cond_ap_dice` (rung I, DEFECT_LEDGER row 31) — whether the
    /// tray resolvers (`dice::resolve_volley_with_tray` / `resolve_melee_
    /// with_tray`) fold `ShootProfile.cond_ap` into the save AP. Default OFF:
    /// every corpus recorded before this seam replays byte-identical.
    #[serde(default)]
    pub cond_ap_dice: bool,
    /// `Knobs::versatile_reach` — gates `sim::versatile_reach_charge_in`
    /// (PR #582's charge-distance bonus). Default OFF: 2.25 % of the
    /// 143,548-game Gen-0 corpus (recorded before #582) no longer replays
    /// byte-identical against an ungated build
    /// (INVESTIGATION_gen0_replay_drift_2026-09-03.md); OFF keeps it
    /// byte-identical.
    #[serde(default)]
    pub versatile_reach: bool,
    /// `Knobs::rules_epoch` — the CLASS FIX (external review 03.09. item 3 /
    /// F9). Default `0`: every corpus recorded before this field existed (or
    /// silent on it) reads back the Gen-0 rule set. See `acts::rule_on` and
    /// `acts::CURRENT_RULES_EPOCH`.
    #[serde(default)]
    pub rules_epoch: u32,
    /// `Knobs::bands_prefolded` — the replay-aware half of
    /// `EPOCH_19_MOVE_GRANTS_FOLD`: the header carried `"books"` (a TABLE
    /// recording, `act_recorder.gd:266-268`), so the record's `bands` already
    /// fold every move grant and `sim::solo_move_grant_delta_in` returns 0.0
    /// at the spend. Default OFF: every core-written record and fixture
    /// predates the key.
    #[serde(default)]
    pub bands_prefolded: bool,
    /// One-core P4.0-5 — an ANSWER, not a rule switch, in the style of `dangerous_replay`: the model slot
    /// (in the target unit's capture order) that takes the FIRST Takedown group of this one exchange,
    /// supplied through the step API's `Input::Choice` (`takedown_model:<target>`). `None` (the `Default`,
    /// and every caller that supplies no choice) keeps `sim::takedown_pick`'s automatic pick, so every
    /// replayed transcript resolves exactly as before.
    #[serde(default)]
    pub takedown_pick: Option<usize>,
    /// From `EPOCH_180_TAKEDOWN_HERO`: the joined Hero (its roster index) the step API's answer `hero:<key>` names for
    /// the FIRST Takedown group, in place of a host slot. `None` keeps `takedown_pick` / the automatic pick.
    #[serde(default)]
    pub takedown_hero: Option<usize>,
    /// DS-GMC2: executed step-path CHARGE (`activation::step_activation`) runs `_charge_move` directly without
    /// `#857`'s replay-only `plain_move` fallback when `charge_cut && !overlap_free`. Default OFF: every recorded
    /// replay and search rollout stays byte-identical.
    #[serde(default)]
    pub charge_direct: bool,
    /// The search's ROOT menu only (`Policy::resolve_root_legal`): an Advance or Rush whose landing the move door would refuse
    /// (`mv::legal::move_new_illegal`) answers `Unsupported::IllegalLanding` instead of a state. Default OFF: every
    /// recorded replay, rollout ply and step stays byte-identical.
    #[serde(default)]
    pub legal_landing: bool,
    /// `EPOCH_130_SPEED_FEAT_FAMILY`: the seats a person plays (bit `p` = player `p`), set per game by the table on the step
    /// doors only (`NmlCore.set_human_seats`). A human seat's Speed Feat is the player's choice (the spend door), never the
    /// endgame auto-spend. 0 (the `Default`, the search and every recorded replay) = every seat keeps the auto-spend.
    #[serde(default)]
    pub human_seats: u32,
}

impl Seams {
    /// Whether `player` is a seat a person plays (`human_seats`).
    pub fn human_seat(&self, player: i64) -> bool {
        (0..32).contains(&player) && self.human_seats & (1 << player) != 0
    }

    /// The reply-threat readings these seams ask for (`sim::reply_threat_opts`).
    pub fn reply_opts<'a>(&self, board: Option<&'a crate::terrain::Terrain>) -> crate::sim::ReplyOpts<'a> {
        crate::sim::ReplyOpts {
            board,
            v2: self.reply_v2,
            skip_activated: self.reply_skip_activated,
            hold_gate: self.reply_hold_gate,
            reach_only: self.fire_in_range_only,
            by_speed: self.reply_threat_by_speed,
            range_edge: self.range_by_base_edge,
        }
    }
}

impl Node {
    /// The caster's line-of-sight row for the CAST sub-phase — the answers
    /// `sim::best_spell_target` needs from the recorded line-of-fire check (`State::los_clear`)
    /// with the POST-move centres, which `state_before.los_pairs` (a pre-move
    /// matrix) cannot supply. Read off `state_after.los_pairs`, the same
    /// recorded-Callable-answer trick `cover_dest` uses for terrain.
    ///
    /// CAVEAT, stated rather than hidden: `state_after` is the end of the whole
    /// activation, so on a node where the cast or a melee removed models the
    /// centres have moved on again. `None` when the state carries no matrix.
    pub fn cast_los(&self) -> Option<&[bool]> {
        let m = self.state_after.los_pairs.as_ref()?;
        let si = *self.state_after.roster.index.get(self.action.unit.as_str())?;
        let n = self.state_after.units();
        m.get(si * n..si * n + n)
    }
}

#[derive(Debug)]
pub struct NodeCorpus {
    pub profiles: Rc<Profiles>,
    pub nodes: Vec<Node>,
    pub seams: Seams,
}

/// Builds (or reuses) the roster for one plain state. Every node of one game has
/// the same unit keys in the same order, so the roster is interned across nodes.
pub(crate) fn roster_of(
    plain: &PlainState,
    profiles: &Profiles,
    cache: &mut Option<Rc<Roster>>,
) -> Result<Rc<Roster>, String> {
    if let Some(r) = cache.as_ref() {
        if r.keys.len() == plain.units.0.len()
            && r.keys.iter().zip(&plain.units.0).all(|(a, (b, _))| a == b)
        {
            return Ok(Rc::clone(r));
        }
    }
    let mut roster = Roster::default();
    for (k, _) in &plain.units.0 {
        let pi = *profiles
            .index
            .get(k.as_str())
            .ok_or_else(|| format!("no profile for unit key {k}"))?;
        roster.index.insert(k.clone(), roster.keys.len());
        roster.profile.push(pi);
        roster.keys.push(k.clone());
    }
    let rc = Rc::new(roster);
    *cache = Some(Rc::clone(&rc));
    Ok(rc)
}

/// The optional `spawn_profiles` header map (SPAWN_DESIGN_2026-09-08 §3.1),
/// indexed into the SAME immutable `Profiles` table the roster reads — the
/// record's closed profile table simply carries the NAMED templates too.
/// Absent = nothing to add. The whole read is gated on
/// `EPOCH_8_PLANNER_MENU`: below the gate the map is ignored entirely, so an
/// epoch-7 record replays byte-identically to before the gate existed.
pub(crate) fn index_spawn_profiles(
    profiles: &mut Profiles,
    map: Option<Ordered<Profile>>,
    origin: &str,
    rules_epoch: u32,
) -> Result<(), String> {
    if !rule_on(rules_epoch, EPOCH_8_PLANNER_MENU) {
        return Ok(());
    }
    let Some(map) = map else {
        return Ok(());
    };
    for (k, p) in map.0 {
        if profiles.index.contains_key(&k) {
            return Err(format!("{origin}:1 spawn_profiles key {k} collides with a profile"));
        }
        profiles.index.insert(k, profiles.list.len());
        profiles.list.push(p);
    }
    Ok(())
}

/// The load-time twin of `roster_of`'s unknown-key error (the ruling of
/// record): at epoch >= 8 a STANDING unit carrying a parametrised
/// `Spawn(<name> [<n>])` string MUST find its
/// `spawn:<carrier_key>:<rule_string>` template in the header map, else the
/// record is REFUSED at load. No silent fallback to the carrier's own
/// profile — that fallback is exactly the #823 fidelity break. Deliberately
/// over-strict (documented, not hidden): the loader cannot ask the rules
/// registry whether the beat would really fire (no repo root here), so a
/// record whose standing carrier could never act still demands its template.
pub(crate) fn spawn_templates_of(
    plain: &PlainState,
    profiles: &Profiles,
    rules_epoch: u32,
) -> Result<(), String> {
    if !rule_on(rules_epoch, EPOCH_8_PLANNER_MENU) {
        return Ok(());
    }
    for (k, u) in &plain.units.0 {
        if u.alive <= 0 || u.dormant {
            continue; // not standing — the beat's own carrier precondition
        }
        let Some(&pi) = profiles.index.get(k.as_str()) else {
            continue; // roster_of refuses unknown keys on its own
        };
        if let Some((raw, _, _)) = spawn_target_rule(&profiles.list[pi].special_rules) {
            let key = format!("spawn:{k}:{raw}");
            if !profiles.index.contains_key(&key) {
                return Err(format!("no spawn_profiles template for unit key {k} ({raw})"));
            }
        }
    }
    Ok(())
}
/// `(side, index)` of a recorder-shaped unit id `p<player>_<index>_<token>`, or
/// `None` for an id this port did not shape.
fn natural_key(id: &str) -> Option<(i64, i64)> {
    let mut it = id.split('_');
    let side = it.next()?.strip_prefix('p')?.parse::<i64>().ok()?;
    let index = it.next()?.parse::<i64>().ok()?;
    Some((side, index))
}

/// The `units` object, read in CAPTURE order whatever order the document holds.
///
/// `BattleSim.capture()` (battle_sim.gd:1128-1240) says it outright: "units are
/// a Dict — INSERTION ORDER is roster order and load-bearing". Two writers lose
/// that order on the way out and neither can be asked to keep it:
/// `JSON.stringify(rec, "", true, true)` key-SORTS the recorded corpus
/// (ai_planner.gd:505), and `plain_of` below builds the object in a
/// `serde_json::Map`, i.e. a `BTreeMap`, which sorts it again on every
/// `state.plain()` round-trip of the Python trainer.
///
/// While no side fields ten units the two orders agree and this is a no-op. The
/// moment one does they come apart — "p1_10_..." sorts BEFORE "p1_1_..." — and
/// the roster, the board rows the trainer logs, the activation pool order and
/// the `los_pairs` mapping all read one slot off. An id shape this port did not
/// write leaves the document order alone, which is what a hand-built state and
/// every pre-recorder corpus need.
fn units_in_capture_order<'de, D: Deserializer<'de>>(
    d: D,
) -> Result<Ordered<PlainUnit>, D::Error> {
    let mut units = Ordered::<PlainUnit>::deserialize(d)?;
    let mut keyed: Vec<(i64, i64, usize)> = Vec::with_capacity(units.0.len());
    for (i, (k, _)) in units.0.iter().enumerate() {
        match natural_key(k) {
            Some((s, x)) => keyed.push((s, x, i)),
            None => return Ok(units), // unknown id shape -> document order
        }
    }
    keyed.sort();
    if keyed.iter().enumerate().all(|(row, &(_, _, i))| row == i) {
        return Ok(units);
    }
    let mut slots: Vec<Option<(String, PlainUnit)>> = units.0.into_iter().map(Some).collect();
    units = Ordered(
        keyed
            .into_iter()
            .map(|(_, _, i)| slots[i].take().expect("each index taken once"))
            .collect(),
    );
    Ok(units)
}

/// The row/column each ROSTER index owns in the `los_pairs` matrix.
///
/// The matrix is written KEY-SORTED by both writers that produce one:
/// `BattleSim.state_to_plain` sorts explicitly (battle_sim.gd:1492-1506,
/// `los_keys.sort()` — "row i is one character per unit KEY-SORTED"), and
/// `Terrain::los_pairs` (terrain.rs:295) ports that sort. The ROSTER, however,
/// is the capture order `units_in_capture_order` restores, because that is the
/// order `AiPlanner`'s root loop walks (`for key in state["units"]`).
///
/// The two agree only while every unit id sorts the way it was captured. They
/// come apart the moment a side fields eleven units: the ids are
/// `p<player>_<index>_<token>`, and lexically "p1_10_..." sorts BEFORE
/// "p1_1_...", so twelve of a twenty-unit matrix's rows land on the wrong unit
/// — and the sight gate of `reply_threat` (battle_sim.gd:1013-1014) and of
/// `resolve`'s shoot branch (:629) then answers for the wrong pair.
///
/// `pub` because the IN-GAME seam needs the identical mapping: the Variant
/// marshaller (`nml-core-godot/src/plain.rs`) is handed the very same plain
/// form straight from `state_to_plain`, so it reads the very same key-sorted
/// matrix against a capture-ordered roster.
pub fn los_positions(keys: &[String]) -> Vec<usize> {
    let n = keys.len();
    let mut sorted: Vec<(&str, usize)> =
        keys.iter().enumerate().map(|(i, k)| (k.as_str(), i)).collect();
    sorted.sort();
    let mut pos = vec![0usize; n];
    for (row, &(_, roster_i)) in sorted.iter().enumerate() {
        pos[roster_i] = row;
    }
    pos
}

impl PlainState {
    /// NML-1073 M2-5b — this activation's dynamic profile reading per unit, in
    /// DOCUMENT order, which is roster order (`roster_of` walks the same list).
    /// Read BEFORE `state_of` consumes the plain state, because the effective
    /// profile table it produces is what `state_of` must be handed.
    pub(crate) fn dyn_profiles(&self) -> Vec<Option<ProfileDyn>> {
        self.units.0.iter().map(|(_, u)| u.prof.clone()).collect()
    }
}

/// `rules_epoch` is the corpus's own stamp (`Header.seams.rules_epoch` /
/// `ActHeader.knobs.rules_epoch`) — the reader gate on the three ap/def buff
/// knobs keys on it. The compatibility loader `state_from_json` passes 0;
/// `state_from_json_with_epoch` carries the caller's explicit header stamp.
pub(crate) fn state_of(
    plain: PlainState,
    profiles: &Rc<Profiles>,
    roster: Rc<Roster>,
    rules_epoch: u32,
) -> State {
    let n = roster.keys.len();
    // Roster index -> its row/column in the KEY-SORTED matrix; see `los_positions`.
    let cap = los_positions(&roster.keys);
    let markers_meta = plain.markers_meta.into_iter().map(|m| m.resolve(&roster)).collect();
    let mut st = State {
        roster,
        profiles: Rc::clone(profiles),
        round: plain.round,
        rounds_total: plain.rounds_total,
        scoring: Rc::from(plain.scoring.as_str()),
        objectives: plain.objectives,
        markers_meta,
        destroy_seq: plain.destroy_seq,
        attacker: plain.attacker,
        vp: plain.vp.map(Rc::new),
        vp_flavour: plain.vp_flavour.map(Rc::new),
        vp_memo: plain.vp_memo.map(Rc::new),
        cast_events: plain.cast_events.into_iter().map(Rc::new).collect(),
        player: Vec::with_capacity(n),
        owner: Vec::with_capacity(n),
        alive: Vec::with_capacity(n),
        activated: Vec::with_capacity(n),
        shaken: Vec::with_capacity(n),
        fatigued: Vec::with_capacity(n),
        in_cover: Vec::with_capacity(n),
        near_terrain: Vec::new(),
        aircraft: Vec::with_capacity(n),
        dormant: Vec::with_capacity(n),
        dormant_models: Vec::with_capacity(n),
        dormant_wounds: Vec::with_capacity(n),
        casts: Vec::with_capacity(n),
        lends: Vec::with_capacity(n),
        morale_bonus: Vec::with_capacity(n),
        ambush_arrived_round: Vec::with_capacity(n),
        earliest_arrival_round: Vec::with_capacity(n),
        wound_frac: Vec::with_capacity(n),
        positions: Vec::with_capacity(n),
        wounds: Vec::with_capacity(n),
        radii: Rc::new(Vec::with_capacity(n)),
        base_turns: Rc::new(Vec::with_capacity(n)),
        kits: Vec::with_capacity(n),
        kit_names: Vec::with_capacity(n),
        command_epoch: rules_epoch,
        cmd_bearer: Vec::with_capacity(n),
        cmd_musician: Vec::with_capacity(n),
        caster_bearer: Vec::with_capacity(n),
        caster_committed: Vec::with_capacity(n),
        model_numbers: Vec::with_capacity(n),
        speed_debuff: Vec::new(),
        bearers: Vec::with_capacity(n),
        carried_rules: Vec::with_capacity(n),
        outfits: Rc::default(),
        regiment: Vec::new(),
        mods: Vec::with_capacity(n),
        mods_base: Vec::with_capacity(n),
        attached: Rc::new(Vec::new()),
        attached_to: Rc::new(Vec::new()),
        los: Vec::with_capacity(n),
        sees_tab: None,
        bands: Vec::with_capacity(n),
        shroud: Vec::with_capacity(n),
        charge_no_difficult: Vec::with_capacity(n),
        charge_probe_r: Vec::with_capacity(n),
        buffs: vec![Vec::new(); n],
        cast_buffs: Vec::new(), beat_buffs: Vec::new(), beat_teleported: Vec::new(), step_offered: Vec::new(), lent_late: Vec::new(), casualty_f32: false,
        vs_mark_round: vec![-1; n],
        hit_and_run_round: vec![-1; n],
        fired_round: vec![-1; n],
        dash_round: vec![-1; n],
        moved_round: vec![-1; n],
        act_moved_round: vec![-1; n],
        delayed_action_round: vec![-1; n],
        coordinate_via_round: vec![-1; n],
        // Reckless Piercing's round stamps are NOT recorded corpora inputs
        // either: the handler rolls and stamps live at the activation (see
        // the piercing-tag note below), and no epoch-7 corpus exists yet.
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
        spot_markers: vec![0; n],
        tag_markers: vec![0; n],
        spot_round: vec![-1; n],
        precision_used: Rc::new(vec![Vec::new(); n]),
        spells_tried: Rc::new(vec![Vec::new(); n]),
        growth_round: vec![-1; n],
        growth_strike_round: vec![-1; n],
        second_wind_used: vec![false; n],
        surprise_attack_used: vec![false; n],
        reinforcement_used: vec![false; n],
        second_wind_start: Default::default(),
        second_wind_round: -1,
        second_wind_uses: Default::default(),
        walk_ranks: None,
        walk_start: Default::default(),
        sidestep_budget: plain.sidestep_budget,
        limited_used: Rc::new(vec![Vec::new(); n]),
        // C-12: the `used` flag folds from the ledger below (the bearer's once-per-game placement
        // latch); the fresh literal here is only the pre-fold default for a unit whose record carries
        // no `ledger` key. `markers`/`persistent` fold the same way (batch D, D42 a).
        piercing_tag_used: vec![false; n],
        piercing_tag_markers: vec![0; n],
        piercing_tag_persistent: vec![false; n],
        piercing_spot_markers: vec![0; n],
        piercing_spot_round: vec![-1; n],
        storm_used: Rc::new(vec![Vec::new(); n]),
        feats_used: Rc::new(vec![Vec::new(); n]),
        teleport_used: vec![false; n],
        los_pairs: plain.los_pairs.as_ref().map(|rows| {
            // Read the matrix in its own (key-sorted) order and STORE it in
            // roster order, so `State::los_clear` can index it with roster
            // indices.
            let raw: Vec<&[u8]> = rows.iter().map(|r| r.as_bytes()).collect();
            let mut m = Vec::with_capacity(n * n);
            for i in 0..n {
                for j in 0..n {
                    let (ri, rj) = (cap[i], cap[j]);
                    m.push(raw.get(ri).and_then(|r| r.get(rj)).copied() == Some(b'1'));
                }
            }
            Rc::new(m)
        }),
    };
    // The attachment keys can only be resolved once every unit key is known, so
    // they are collected here and mapped after the per-unit loop.
    let mut attached_keys: Vec<Vec<String>> = Vec::with_capacity(n);
    let mut host_keys: Vec<String> = Vec::with_capacity(n);
    for (ui, (_, u)) in plain.units.0.into_iter().enumerate() {
        let caster_group = crate::caster_group::unit_eligible(&st, ui, rules_epoch);
        attached_keys.push(u.attached);
        // Read before the move below — the growth-round derivation further
        // down needs "is this unit currently attached", the same string.
        let is_attached = !u.attached_to.is_empty();
        host_keys.push(u.attached_to);
        st.player.push(u.player);
        st.owner.push(u.owner.unwrap_or(u.player));
        st.alive.push(u.alive);
        st.activated.push(u.activated);
        st.shaken.push(u.shaken);
        st.fatigued.push(u.fatigued);
        st.in_cover.push(u.in_cover);
        st.aircraft.push(u.aircraft);
        st.dormant.push(u.dormant);
        st.dormant_models.push(u.dormant_models);
        st.dormant_wounds.push(u.dormant_wounds);
        st.casts.push(if caster_group { u.casts.min(crate::caster_tokens::CASTER_POINTS_CAP) } else { u.casts });
        st.lends.push(u.lends);
        st.morale_bonus.push(u.morale_bonus);
        st.ambush_arrived_round.push(u.ambush_arrived_round);
        st.earliest_arrival_round.push(u.earliest_arrival_round);
        st.wound_frac.push(u.wound_frac);
        st.positions.push(u.positions);
        let alive = u.alive.max(0) as usize;
        let mut wounds = u.wounds;
        if wounds.is_empty() && alive > 0 && caster_group {
            let wm = &st.profiles.list[st.roster.profile[ui]].wounds_max;
            let d = wm.len().saturating_sub(alive);
            wounds = wm.get(d..).map(|s| s.to_vec()).unwrap_or_default();
            if wounds.len() < alive { wounds.resize(alive, 1); }
        }
        st.wounds.push(wounds);
        Rc::make_mut(&mut st.radii).push(u.radii);
        Rc::make_mut(&mut st.base_turns).push(u.base_turns);
        let auras = u.kits.iter().map(|k| [k.auras.clone(), k.carries.clone()].concat()).collect();
        let (kits, kit_names) = carry_plain_kits(ui, u.kits, st.model_slots(ui));
        st.bearers.push(bearers_of(&kits, auras));
        st.carried_rules.push(carried_of(u.carried_rules, &st.bearers[ui]));
        st.kits.push(Rc::new(kits));
        st.kit_names.push(Rc::new(kit_names));
        st.cmd_bearer.push(match u.cmd_bearer {
            None => st.initial_cmd_bearer(ui),
            Some(b) if b < 0 => None,
            Some(b) => Some(b as usize),
        });
        st.cmd_musician.push(match u.cmd_musician {
            None => st.cmd_bearer[ui],
            Some(b) if b < 0 => None,
            Some(b) => Some(b as usize),
        });
        st.caster_bearer.push(match u.caster_bearer {
            Some(b) if b < 0 => Some(crate::caster_group::CLEARED),
            Some(b) => Some(b as usize),
            None => None,
        });
        st.caster_committed.push(u.caster_committed);
        st.model_numbers.push(if u.model_numbers.len() == st.wounds[ui].len() { u.model_numbers } else { Vec::new() });
        for pick in u.speed_debuff { st.mark_speed_debuff(ui, pick); }
        st.regiment.push(match (u.facing, u.anchor, u.frontage) {
            (Some(facing_rad), Some(anchor), Some(frontage)) if frontage > 0 => Some(crate::state::RegimentPose {
                facing_rad, anchor, frontage,
                start_models: u.start_models.unwrap_or(st.positions[ui].len() as u16),
            }),
            _ => None,
        });
        st.mods.push(u.mods);
        st.mods_base.push(Rc::new(u.mods_base));
        st.los.push(u.los.map(Rc::new));
        // `SoloController.sim_move_bands(su["unit"])` — the LIVE read
        // `sim::resolve_with` and `score::presence` take
        // on every call. The act corpus stamps it per activation because the
        // dict it derives from GROWS during a game (battle_sim.gd:1391-1401);
        // the node corpus predates that stamp, and its profile copy of the SAME
        // call (battle_sim.gd:1471) is the closest reading there is.
        st.bands.push(u.bands.unwrap_or_else(|| {
            let mb = st.profiles.list[st.roster.profile[ui]].move_bands;
            Bands { advance: mb.advance, rush: mb.rush, charge: mb.charge }
        }));
        // The input to `gate::melee_shroud_charge_in` takes the pair only
        // when the recorded array holds BOTH numbers; anything shorter is "absent".
        st.shroud.push(match u.shroud {
            Some(v) if v.len() >= 2 => Some([v[0], v[1]]),
            _ => None,
        });
        st.charge_no_difficult.push(u.charge_no_difficult);
        st.charge_probe_r.push(u.charge_probe_r);
        // NML-1152 step 10 — the ledger fold. `None` (a corpus recorded
        // before the `ledger` key exists, on ANY unit) is a no-op: `st`
        // already carries the exact -1/0/empty literal it started with
        // above, so an old corpus's `growth_round`/`growth_markers` stay
        // untouched too — proof 3's byte-identity turns on that.
        if let Some(ledger) = u.ledger {
            fold_ledger(&mut st, ui, &ledger, rules_epoch, u.alive, is_attached, u.ambush_arrived_round);
        }
    }
    if st.owner == st.player { st.owner.clear(); }
    if st.regiment.iter().all(Option::is_none) {
        st.regiment.clear(); // no regiment pose: the state every record before them builds
    }
    let cast_log = st.cast_events.len();
    for i in 0..n {
        crate::caster_group::sync(&mut st, i, rules_epoch);
    }
    st.cast_events.truncate(cast_log);
    st.attached = Rc::new(
        attached_keys
            .iter()
            .map(|ks| ks.iter().filter_map(|k| st.roster.index.get(k.as_str()).copied()).collect())
            .collect(),
    );
    st.attached_to = Rc::new(
        host_keys.iter().map(|k| st.roster.index.get(k.as_str()).copied()).collect(),
    );
    st.outfits = crate::returned_gear::at_start(&st, rules_epoch);
    st.rebuild_sees();
    st
}

/// NML-1152 step 10 — one unit's `ledger` folded into `st` at roster index
/// `ui`: the body `state_of` runs per unit, shared with the Godot seam
/// (`nml-core-godot` plain.rs `build_state`), so both readers fold the
/// same record the same way. `alive`, `is_attached` and
/// `ambush_arrived_round` are the unit's own facts `growth_round` derives from.
/// The live records a ledger's `buffs` (the unit's `spell_records`) fold into at `rules_epoch`, in their order.
pub fn ledger_buffs(ledger: &PlainLedger, rules_epoch: u32) -> Vec<LiveMod> {
    ledger.buffs.iter().map(|b| b.to_live_mod(rules_epoch)).collect()
}

pub fn fold_ledger(
    st: &mut State,
    ui: usize,
    ledger: &PlainLedger,
    rules_epoch: u32,
    alive: i64,
    is_attached: bool,
    ambush_arrived_round: i64,
) {
    st.buffs[ui].extend(ledger_buffs(ledger, rules_epoch));
    st.step_offered.extend(ledger.buffs.iter().filter(|b| b.offered).map(|b| (ui, b.to_live_mod(rules_epoch), false)));
    st.hit_and_run_round[ui] = ledger.hit_and_run_round;
    st.fired_round[ui] = ledger.fired_round;
    st.dash_round[ui] = ledger.dash_round;
    st.delayed_action_round[ui] = ledger.delayed_action_round;
    // The table's bool is round-scoped by its own erase, so a stamp that
    // is present at all belongs to the act's own round.
    if ledger.activated_via_coordinate {
        st.coordinate_via_round[ui] = st.round;
    }
    st.vs_mark_round[ui] = ledger.vs_mark_round;
    st.second_wind_used[ui] = ledger.second_wind_used;
    if let Some(count) = ledger.second_wind_start.filter(|_| crate::sim::tracks_second_wind_start(rules_epoch)) {
        let owner = st.owner_of(ui);
        Rc::make_mut(&mut st.second_wind_start).insert(owner, count);
        st.set_second_wind_uses(rules_epoch, owner, ledger.second_wind_uses);
    }
    st.surprise_attack_used[ui] = ledger.surprise_attack_used;
    st.reinforcement_used[ui] = ledger.reinforcement_used;
    Rc::make_mut(&mut st.storm_used)[ui] = ledger.storm_used.clone();
    Rc::make_mut(&mut st.feats_used)[ui] = ledger.feats_used.clone();
    // Limited: the table's spent weapons ride the act state from EPOCH_73_V36; below it every Limited weapon replays fresh.
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        Rc::make_mut(&mut st.limited_used)[ui] = ledger.limited_used.clone();
    }
    // Moved: the table's own stamp rides the act state from EPOCH_73_V36, so Artillery's -1, Entrenched and
    // the stationary alias penalty read the round the unit really moved in; below it every unit reads -1.
    if let (true, Some(r)) = (rule_on(rules_epoch, crate::acts::EPOCH_73_V36), ledger.moved_round) {
        st.moved_round[ui] = r;
    }
    if let (true, Some(r)) = (rule_on(rules_epoch, crate::acts::EPOCH_110_EDITION_361), ledger.act_moved_round) {
        st.act_moved_round[ui] = r;
    }
    st.teleport_used[ui] = ledger.teleport.as_ref().map(|t| t.used).unwrap_or(false);
    let wounds = if rule_on(rules_epoch, crate::acts::EPOCH_145_GROWTH_BALANCES) {
        ledger.growth_regenerative_strength.min(ledger.growth).max(0)
    } else {
        0
    };
    st.growth_markers[ui] = ledger.growth - wounds;
    st.growth_regenerative_strength[ui] = wounds;
    st.vengeance_markers[ui] = ledger.vengeance_markers;
    st.spot_markers[ui] = ledger.spot_markers;
    st.tag_markers[ui] = ledger.tag_markers;
    st.spot_round[ui] = ledger.spot_round;
    // D42 (a), EPOCH_67_MARKERS_BURSTS: the Piercing-Tag pool folds from the
    // ledger; whether it stands (never spends) is read off WHICH name placed
    // it, gated on the record's own epoch (Amendment B1) so a corpus below
    // the gate keeps the old spend-whole reading even if a future recorder
    // ever backfills the source key onto it.
    st.piercing_tag_markers[ui] = ledger.piercing_tag_markers;
    st.piercing_spot_markers[ui] = ledger.piercing_spot_markers;
    st.piercing_tag_persistent[ui] =
        rule_on(rules_epoch, EPOCH_67_MARKERS_BURSTS) && ledger.piercing_tag_source == "Piercing Target";
    // C-12: the bearer's once-per-game latch folds too, so a replayed activation does not place the
    // tag the table already placed. Below EPOCH_6_TABLE_RULES the placement never reads it (dead data).
    st.piercing_tag_used[ui] = ledger.piercing_tag_used;
    Rc::make_mut(&mut st.precision_used)[ui] = ledger.precision_used.clone();
    // `growth_round` has no key of its own on the wire (see
    // `_ledger_of`'s doc comment, act_recorder.gd): it is DERIVED
    // here from facts every act already carries. `_solo_growth_
    // round_start` (main.gd:16984) sweeps every alive, unattached,
    // on-table unit ONCE at true round start, before any activation
    // — so by the time ANY act's state_before is captured this
    // round, that sweep already ran for such a unit, grower or not
    // (`sim.rs::growth_round_start` is a no-op for a non-grower
    // either way — see the fixture below). Excluded below
    // EPOCH_136_ROUND_START_ORDER: a unit that arrived (ambush) THIS
    // round was still in reserve when the sweep ran, so it was skipped
    // there too; from 136 the sweep runs after the arrivals
    // (`round::round_start_beats`), so it is swept like any unit. A
    // JOINED hero is swept like any unit from EPOCH_73_V36 (the table
    // ticks his own rule at the round start); below 73 an attached unit
    // stays never swept.
    if alive > 0
        && (!is_attached || rule_on(rules_epoch, crate::acts::EPOCH_73_V36))
        && (ambush_arrived_round != st.round || rule_on(rules_epoch, crate::acts::EPOCH_136_ROUND_START_ORDER))
    {
        st.growth_round[ui] = st.round;
    }
}

#[derive(Deserialize)]
struct Header {
    profiles: Ordered<Profile>,
    /// S5 (SPAWN_DESIGN_2026-09-08 §3.1) — the recorder's resolved NAMED-unit
    /// profiles, keyed `spawn:<carrier_key>:<rule_string>`, in the same unit
    /// shape `profiles` uses. Optional: absent in every record written before
    /// the map existed, and in every record with no Spawn carrier.
    #[serde(default)]
    spawn_profiles: Option<Ordered<Profile>>,
    #[serde(default)]
    seams: Seams,
}

/// Reads `nodes.jsonl` into the immutable profile table and the node list.
pub fn load_nodes(path: &str) -> Result<NodeCorpus, String> {
    let file = File::open(path).map_err(|e| format!("{path}: {e}"))?;
    read_nodes(BufReader::new(file), path)
}

/// Same, from any reader — `origin` only labels the error messages.
pub fn read_nodes<R: BufRead>(reader: R, origin: &str) -> Result<NodeCorpus, String> {
    let path = origin;
    let mut lines = reader.lines();
    let head = lines
        .next()
        .ok_or_else(|| format!("{path}: empty file"))?
        .map_err(|e| e.to_string())?;
    let header: Header =
        serde_json::from_str(&head).map_err(|e| format!("{path}:1 profiles header: {e}"))?;
    let seams = header.seams;
    let mut profiles = Profiles::default();
    for (k, p) in header.profiles.0 {
        profiles.index.insert(k, profiles.list.len());
        profiles.list.push(p);
    }
    index_spawn_profiles(&mut profiles, header.spawn_profiles, path, seams.rules_epoch)?;
    let profiles = Rc::new(profiles);
    let mut cache: Option<Rc<Roster>> = None;
    let mut nodes = Vec::new();
    for (i, line) in lines.enumerate() {
        let line = line.map_err(|e| e.to_string())?;
        if line.trim().is_empty() {
            continue;
        }
        let pn: PlainNode =
            serde_json::from_str(&line).map_err(|e| format!("{path}:{}: {e}", i + 2))?;
        let rb = roster_of(&pn.state_before, &profiles, &mut cache)?;
        let ra = roster_of(&pn.state_after, &profiles, &mut cache)?;
        spawn_templates_of(&pn.state_before, &profiles, seams.rules_epoch)?;
        spawn_templates_of(&pn.state_after, &profiles, seams.rules_epoch)?;
        nodes.push(Node {
            state_before: state_of(pn.state_before, &profiles, rb, seams.rules_epoch),
            action: pn.action,
            state_after: state_of(pn.state_after, &profiles, ra, seams.rules_epoch),
            score: pn.score,
            player: pn.player,
            cover_dest: pn.cover_dest,
            rich: pn.rich,
        });
    }
    Ok(NodeCorpus { profiles, nodes, seams })
}

/// Reads ONE plain state — the object the ACT corpus carries under `"state"`,
/// i.e. exactly `BattleSim.state_to_plain` plus the M2-0c/M2-0d gate reads and
/// the M2-5b per-unit `prof` block.
///
/// It takes JSON TEXT rather than a `serde_json::Value` on purpose: `units`
/// carries CAPTURE ORDER in its key order, and `serde_json::Value`'s map is a
/// `BTreeMap` that would sort it away. `roster_cache` interns the roster across
/// calls and `profiles` interns the per-activation table — the same two caches,
/// used the same way, as `read_acts`. A caller that skipped `ProfileCache` here
/// would replay every activation on the DEPLOYMENT reading, which is exactly
/// the staleness M2-5b removed.
/// This compatibility entry point reads epoch 0. Callers with a stamped
/// header should use `state_from_json_with_epoch`.
pub fn state_from_json(
    text: &str,
    profiles: &mut ProfileCache,
    roster_cache: &mut Option<Rc<Roster>>,
) -> Result<State, String> {
    state_from_json_with_epoch(text, profiles, roster_cache, 0)
}

/// Reads one plain state under its header's rule epoch, including the
/// epoch-gated ledger fields used by the activation and node readers.
pub fn state_from_json_with_epoch(
    text: &str,
    profiles: &mut ProfileCache,
    roster_cache: &mut Option<Rc<Roster>>,
    rules_epoch: u32,
) -> Result<State, String> {
    let plain: PlainState = serde_json::from_str(text).map_err(|e| e.to_string())?;
    let roster = roster_of(&plain, profiles.base(), roster_cache)?;
    spawn_templates_of(&plain, profiles.base(), rules_epoch)?;
    let eff = profiles.effective(&roster, &plain.dyn_profiles());
    Ok(state_of(plain, &eff, roster, rules_epoch))
}

/// The cast-ATTEMPT events of a state — the entries carrying a `spell`, the
/// table's cast-phase shape (`sim::cast_phase`). Log lines
/// (`rule`/`log`) are not attempts and are not compared.
fn cast_attempts(st: &State) -> Vec<&serde_json::Value> {
    st.cast_events.iter().map(|e| &**e).filter(|e| e.get("spell").is_some()).collect()
}

/// Parity of the cast-attempt events: `None` when `got` and `want` agree,
/// else a message naming the first differing field. Every field is exact
/// except `p_success` and an `origin.position`, compared within 1e-9.
pub fn cast_attempts_diff(got: &State, want: &State) -> Option<String> {
    let (g, w) = (cast_attempts(got), cast_attempts(want));
    if g.len() != w.len() {
        return Some(format!("cast_events: {} attempt(s), want {}", g.len(), w.len()));
    }
    let near = |a: &serde_json::Value, b: &serde_json::Value| match (a.as_f64(), b.as_f64()) {
        (Some(x), Some(y)) => (x - y).abs() <= 1e-9,
        _ => a == b,
    };
    for (i, (a, b)) in g.iter().zip(&w).enumerate() {
        for k in ["spell", "kind", "cost", "target", "boost", "interference"] {
            if a.get(k) != b.get(k) {
                return Some(format!("cast_events[{i}].{k}: {:?}, want {:?}", a.get(k), b.get(k)));
            }
        }
        if !near(&a["p_success"], &b["p_success"]) {
            return Some(format!("cast_events[{i}].p_success: {}, want {}", a["p_success"], b["p_success"]));
        }
        if a.get("origin").is_some() != b.get("origin").is_some() || a["origin"]["unit"] != b["origin"]["unit"] {
            return Some(format!("cast_events[{i}].origin: {:?}, want {:?}", a.get("origin"), b.get("origin")));
        }
        if let (Some(pa), Some(pb)) = (a["origin"]["position"].as_array(), b["origin"]["position"].as_array()) {
            if pa.len() != pb.len() || pa.iter().zip(pb).any(|(x, y)| !near(x, y)) {
                return Some(format!("cast_events[{i}].origin.position: {pa:?}, want {pb:?}"));
            }
        }
    }
    None
}

/// The inverse of `state_from_json` (NML-1073 M3-2) — the plain form
/// `BattleSim.state_to_plain(state, false)` would have written for this state.
/// Mirrors `core/nml-core-godot/src/plain.rs:418-548`, with one difference that
/// is stated rather than hidden: the Godot seam replays the CAPTURED key mask,
/// this one has no mask and writes a key whenever the value can be told apart
/// from "the sim never carried it" —
///
///   * `dormant` (and with it `dormant_models`/`dormant_wounds`, the recorder's
///     own one-arm grouping) only when true, `earliest_arrival_round` only when it is not
///     the `-1` the reader defaults to, `wound_frac` only when non-zero (the
///     same rule plain.rs:508 applies), `los`/`shroud` only when present;
///   * `ambush_arrived_round`, `bands`, `charge_no_difficult` and
///     `charge_probe_r` unconditionally — the act corpus always carries them;
///   * state-level `markers_meta`, `destroy_seq`, `cast_events` only when
///     non-empty and the three `vp` blobs only when present.
///
/// So `plain_of(state_from_json(x)) == x` holds for a state written by the act
/// recorder, and a state that GREW a key inside `resolve` reports it.
///
/// TWO keys are deliberately not written: the M2-5b `prof` block, and (NML-1152
/// step 10) `ledger`. Neither is state this port derives — `prof` is a recorded
/// READ (two of its seven fields are not modelled at all, see `ProfileDyn`),
/// and `ledger` is the RAW table record `state_of` already folded into
/// `buffs`/`hit_and_run_round`/`vs_mark_round`; nothing downstream of a
/// resolved state reads the ledger shape again; the GATE's own LEDGER line
/// reads the RECORDED corpus, never a replayed `plain()`. A writer that
/// invented either would claim a coverage the port does not have. A caller
/// that has to hand the plain form back whole keeps the blocks it read, the
/// way the Godot seam keeps its captured key mask (`nml-core-godot/src/
/// plain.rs`, `Captured`).
pub fn plain_of(st: &State) -> serde_json::Value {
    use serde_json::{Map, Value};
    let n = st.units();
    let mut units = Map::new();
    for i in 0..n {
        let mut u = Map::new();
        u.insert("player".into(), st.player[i].into());
        if st.owner_of(i) != st.player[i] { u.insert("owner".into(), st.owner_of(i).into()); }
        u.insert("alive".into(), st.alive[i].into());
        u.insert("activated".into(), st.activated[i].into());
        u.insert("shaken".into(), st.shaken[i].into());
        u.insert("fatigued".into(), st.fatigued[i].into());
        u.insert("in_cover".into(), st.in_cover[i].into());
        u.insert("aircraft".into(), st.aircraft[i].into());
        u.insert("casts".into(), st.casts[i].into());
        if st.lends[i] != 0 { u.insert("lends".into(), st.lends[i].into()); }
        u.insert("morale_bonus".into(), st.morale_bonus[i].into());
        u.insert("ambush_arrived_round".into(), st.ambush_arrived_round[i].into());
        if st.dormant[i] {
            u.insert("dormant".into(), true.into());
            // battle_sim.gd:1540-1543 writes all three keys in ONE `if dormant:`
            // arm, so the flag is the condition for the strength too — a unit
            // whose models are all gone still gets `0` / `[]` written, and a
            // LIVE unit gets none of the three. Gating on the values instead
            // would drop that first case and diverge from the recorder.
            u.insert("dormant_models".into(), st.dormant_models[i].into());
            u.insert(
                "dormant_wounds".into(),
                Value::Array(st.dormant_wounds[i].iter().map(|&w| w.into()).collect()),
            );
        }
        if st.earliest_arrival_round[i] != -1 {
            u.insert("earliest_arrival_round".into(), st.earliest_arrival_round[i].into());
        }
        // `sim::apply_expected_wounds` CREATES the key the
        // first time a volley lands; a zero carry is indistinguishable from
        // "never touched" and stays absent — plain.rs:506-509 says the same.
        if st.wound_frac[i] != 0.0 {
            u.insert("wound_frac".into(), st.wound_frac[i].into());
        }
        u.insert(
            "positions".into(),
            Value::Array(
                st.positions[i]
                    .iter()
                    .map(|p| Value::Array(p.iter().map(|&x| x.into()).collect()))
                    .collect(),
            ),
        );
        u.insert("wounds".into(), Value::Array(st.wounds[i].iter().map(|&w| w.into()).collect()));
        u.insert("radii".into(), Value::Array(st.radii[i].iter().map(|&r| r.into()).collect()));
        if let Some(turns) = st.base_turns.get(i).filter(|t| !t.is_empty()) {
            u.insert("base_turns".into(), Value::Array(turns.iter().map(|&t| t.into()).collect()));
        }
        // Tray-exact S1: written only when carried, so an old corpus keeps its bytes.
        if let (Some(kits), Some(names)) = (st.kits.get(i).filter(|k| !k.is_empty()), st.kit_names.get(i)) {
            let named = |w: u16| names.get(w as usize).cloned().unwrap_or_default();
            u.insert("kits".into(), Value::Array(kits.iter().enumerate().map(|(slot, k)| {
                let mut kit = serde_json::json!({
                    "weapons": k.weapons.iter().map(|&w| named(w)).collect::<Vec<_>>(),
                    "equipment": k.equipment, "wounds_max": k.wounds_max,
                });
                let auras = auras_at(st, i, slot);
                if !auras.is_empty() {
                    kit["auras"] = auras.into();
                }
                let carries = carries_at(st, i, slot);
                if !carries.is_empty() {
                    kit["carries"] = carries.into();
                }
                kit
            }).collect()));
        }
        // Ruling D16: a command group's bearer slot, -1 once killed; no key for any other unit, so a record without one keeps
        // its bytes.
        match st.cmd_bearer.get(i).copied().flatten() {
            Some(b) => {
                u.insert("cmd_bearer".into(), b.into());
            }
            None if st.carries_command(i) => {
                u.insert("cmd_bearer".into(), (-1).into());
            }
            None => {}
        }
        // KIT-BEARER-NAME: the Musician's own bearer, only where it is not the Banner's (a record without one keeps its bytes)
        if let Some(m) = st.cmd_musician.get(i).copied().filter(|m| Some(*m) != st.cmd_bearer.get(i).copied()) {
            u.insert("cmd_musician".into(), m.map_or(-1, |b| b as i64).into());
        }
        let caster = crate::caster_group::unit_eligible(st, i, st.command_epoch);
        if caster {
            if let Some(b) = st.caster_bearer.get(i).copied().flatten() {
                u.insert("caster_bearer".into(), if b == crate::caster_group::CLEARED { -1 } else { b as i64 }.into());
            }
            if st.caster_committed.get(i).copied().unwrap_or(false) {
                u.insert("caster_committed".into(), true.into());
            }
        }
        let speed = crate::acts::rule_on(st.command_epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL);
        if speed {
            if let Some(picks) = st.speed_debuff.get(i).filter(|p| !p.is_empty()) {
                u.insert("speed_debuff".into(), serde_json::json!(picks));
            }
        }
        if caster || speed {
            if let Some(numbers) = st.model_numbers.get(i).filter(|n| !n.is_empty()) {
                u.insert("model_numbers".into(), serde_json::json!(numbers));
            }
        }
        if let Some(c) = st.carried_rules.get(i).filter(|c| !c.is_empty()) {
            u.insert("carried_rules".into(), serde_json::json!(**c));
        }
        // AoF: Regiments: the pose, only where one is carried (a record without one keeps its bytes).
        if let Some(p) = st.regiment.get(i).copied().flatten() {
            u.insert("facing".into(), p.facing_rad.into());
            u.insert("anchor".into(), serde_json::json!(p.anchor));
            u.insert("frontage".into(), p.frontage.into());
            u.insert("start_models".into(), p.start_models.into());
        }
        u.insert("mods".into(), serde_json::to_value(st.mods[i]).unwrap_or(Value::Null));
        u.insert("mods_base".into(), serde_json::to_value(*st.mods_base[i]).unwrap_or(Value::Null));
        u.insert(
            "attached".into(),
            Value::Array(st.attached[i].iter().map(|&h| st.key(h).into()).collect()),
        );
        u.insert(
            "attached_to".into(),
            st.attached_to[i].map(|h| st.key(h)).unwrap_or("").into(),
        );
        if let Some(row) = &st.los[i] {
            let mut m = Map::new();
            for (k, v) in row.iter() {
                m.insert(k.clone(), (*v).into());
            }
            u.insert("los".into(), Value::Object(m));
        }
        let mut bm = serde_json::Map::new();
        bm.insert("advance".into(), st.bands[i].advance.into());
        bm.insert("rush".into(), st.bands[i].rush.into());
        // `Some(0.0)` (an explicit zero reach) is a REAL value and must
        // survive the round trip; `None` writes NO key, so an old record's
        // bands dict stays byte-identical.
        if let Some(c) = st.bands[i].charge {
            bm.insert("charge".into(), c.into());
        }
        u.insert("bands".into(), Value::Object(bm));
        if let Some(s) = st.shroud[i] {
            u.insert("shroud".into(), Value::Array(vec![s[0].into(), s[1].into()]));
        }
        u.insert("charge_no_difficult".into(), st.charge_no_difficult[i].into());
        u.insert("charge_probe_r".into(), st.charge_probe_r[i].into());
        units.insert(st.roster.keys[i].clone(), Value::Object(u));
    }
    let mut out = Map::new();
    if st.sidestep_budget.used > 0 {
        out.insert("sidestep_budget".into(), serde_json::to_value(st.sidestep_budget).unwrap());
    }
    out.insert("round".into(), st.round.into());
    out.insert("rounds_total".into(), st.rounds_total.into());
    out.insert("scoring".into(), Value::String(st.scoring.to_string()));
    out.insert(
        "objectives".into(),
        serde_json::to_value(&st.objectives).unwrap_or(Value::Array(Vec::new())),
    );
    out.insert("units".into(), Value::Object(units));
    if !st.markers_meta.is_empty() {
        out.insert(
            "markers_meta".into(),
            serde_json::to_value(&st.markers_meta).unwrap_or(Value::Array(Vec::new())),
        );
    }
    if st.attacker != 0 {
        out.insert("attacker".into(), st.attacker.into());
    }
    if !st.destroy_seq.is_empty() {
        out.insert(
            "destroy_seq".into(),
            Value::Array(st.destroy_seq.iter().map(|&s| s.into()).collect()),
        );
    }
    if let Some(v) = &st.vp {
        out.insert("vp".into(), (**v).clone());
    }
    if let Some(v) = &st.vp_flavour {
        out.insert("vp_flavour".into(), (**v).clone());
    }
    if let Some(v) = &st.vp_memo {
        out.insert("vp_memo".into(), (**v).clone());
    }
    if !st.cast_events.is_empty() {
        out.insert(
            "cast_events".into(),
            Value::Array(st.cast_events.iter().map(|e| (**e).clone()).collect()),
        );
    }
    if let Some(m) = &st.los_pairs {
        // KEY-SORTED, which is the one order `state_to_plain` writes and
        // `state_of` reads — the state carries it in ROSTER order.
        let pos = los_positions(&st.roster.keys);
        let mut at = vec![0usize; n];
        for (i, &row) in pos.iter().enumerate() {
            at[row] = i;
        }
        let mut rows = Vec::with_capacity(n);
        for &i in &at {
            let mut s = String::with_capacity(n);
            for &j in &at {
                s.push(if m[i * n + j] { '1' } else { '0' });
            }
            rows.push(Value::String(s));
        }
        out.insert("los_pairs".into(), Value::Array(rows));
    }
    Value::Object(out)
}

#[cfg(test)]
mod tests {
    use super::{los_positions, plain_of, read_nodes, state_from_json, units_in_capture_order};
    use crate::acts::read_act_header;
    use crate::state::ProfileCache;

    const LEDGER_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "p1_0_a":{"unit_id":"p1_0_a","name":"A","quality":4,"defense":3,"tough":3,
        "wounds_max":[3],"model_count":1,"caster_value":0,"base_radius":0.016,
        "game_system":"gf","faction_folder":"robot_legions","special_rules":[],
        "item_grants":[],"attached_hero_rules":[],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]},
      "p2_0_b":{"unit_id":"p2_0_b","name":"B","quality":5,"defense":4,"tough":1,
        "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,
        "game_system":"gf","faction_folder":"blessed_sisters","special_rules":[],
        "item_grants":[],"attached_hero_rules":[],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;

    /// `p1_0_a` carries a ledger (one buff, both once-per-round flags set),
    /// `p2_0_b` carries none — the "empty object, not missing" shape
    /// `AiActRecorder._ledger_of` writes for a unit with nothing recorded.
    const LEDGER_PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end",
      "units":{
        "p1_0_a":{"player":1,"alive":1,"wounds":[3],"radii":[0.016],
          "positions":[[0.0,0.0,0.0]],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
          "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0},
          "ledger":{"buffs":[{"hit_mod":1,"scope":"melee","beneficiary":"",
            "duration":"once"}],"hit_and_run_round":2,"vs_mark_round":1,"growth":2}},
        "p2_0_b":{"player":2,"alive":1,"wounds":[1],"radii":[0.016],
          "positions":[[-0.254,0.0,0.0]],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
          "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0}}}}"#;

    /// NML-1152 step 10 GREEN — a unit's `ledger` object folds into
    /// `State.buffs`/`hit_and_run_round`/`vs_mark_round`/`growth_markers`;
    /// `growth_round` derives to the state's own round (A is alive, unattached,
    /// and did not just arrive by ambush). A unit with no `ledger` key at all
    /// (B) keeps every one of those fields at its pre-existing -1/0/empty
    /// default — the byte-identity an old corpus (no "ledger" on ANY unit)
    /// leans on.
    #[test]
    fn a_units_ledger_folds_into_the_matching_state_fields_absent_stays_default() {
        let header = read_act_header(LEDGER_HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let state = state_from_json(LEDGER_PLAIN, &mut cache, &mut roster).expect("state");
        assert_eq!(state.buffs[0].len(), 1);
        assert_eq!(state.buffs[0][0].hit_mod, 1);
        assert_eq!(state.buffs[0][0].scope.as_ref(), "melee");
        assert!(state.buffs[0][0].once, "duration \"once\" -> once == true");
        assert_eq!(state.hit_and_run_round[0], 2);
        assert_eq!(state.vs_mark_round[0], 1);
        assert_eq!(state.growth_markers[0], 2);
        assert_eq!(state.growth_round[0], state.round, "eligible -> already ticked this round");
        assert!(state.buffs[1].is_empty(), "no ledger key -> the pre-existing default");
        assert_eq!(state.hit_and_run_round[1], -1);
        assert_eq!(state.vs_mark_round[1], -1);
        assert_eq!(state.growth_markers[1], 0);
        assert_eq!(state.growth_round[1], -1);
    }

    /// A grower that just arrived by ambush THIS round was still in reserve
    /// when `_solo_growth_round_start` swept the board, so it was skipped
    /// there too — `growth_round` must NOT derive to "already ticked" for it,
    /// or a real per-round tick the table still owes it would silently vanish
    /// on replay.
    #[test]
    fn a_units_own_arrival_round_never_reads_as_already_ticked() {
        let header = read_act_header(LEDGER_HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let plain = LEDGER_PLAIN.replacen("\"ambush_arrived_round\":-1", "\"ambush_arrived_round\":2", 1);
        let state = state_from_json(&plain, &mut cache, &mut roster).expect("state");
        assert_eq!(state.growth_markers[0], 2, "the recorded count still folds");
        assert_eq!(state.growth_round[0], -1, "arrived this round -> not yet swept");
    }

    /// EPOCH_136_ROUND_START_ORDER: from 136 the round start sweeps the growth markers AFTER the Ambush / Reinforcement
    /// arrivals (`round::round_start_beats`), so a grower that arrived THIS round was swept with the rest; below 136 it was
    /// not (old leg pinned at 135).
    #[test]
    fn an_arrival_this_round_reads_as_swept_from_epoch_136_only() {
        let header = read_act_header(LEDGER_HEADER).expect("header");
        let plain = LEDGER_PLAIN.replacen("\"ambush_arrived_round\":-1", "\"ambush_arrived_round\":2", 1);
        let mut cache = ProfileCache::new(header.profiles.clone());
        let mut roster = None;
        let old = super::state_from_json_with_epoch(&plain, &mut cache, &mut roster, crate::acts::EPOCH_135_MISSION_RESERVE_BASE)
            .expect("state");
        assert_eq!(old.growth_round[0], -1, "below 136 the sweep ran before the arrival");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let new = super::state_from_json_with_epoch(&plain, &mut cache, &mut roster, crate::acts::EPOCH_136_ROUND_START_ORDER)
            .expect("state");
        assert_eq!(new.growth_round[0], new.round, "from 136 the sweep ran after the arrival");
        assert_eq!(new.growth_markers[0], 2, "the recorded count still folds");
    }

    #[test]
    fn growth_input_separates_the_bearers_ignored_wounds_from_unit_kills() {
        let mut st = state_of(LEDGER_PLAIN);
        let mixed: super::PlainLedger = serde_json::from_str(
            r#"{"growth":3,"growth_regenerative_strength":1}"#,
        ).unwrap();
        super::fold_ledger(&mut st, 1, &mixed, 144, 1, false, -1);
        assert_eq!((st.growth_markers[1], st.growth_regenerative_strength[1]), (3, 0));
        let epoch = crate::acts::EPOCH_145_GROWTH_BALANCES;
        super::fold_ledger(&mut st, 1, &mixed, epoch, 1, false, -1);
        assert_eq!(st.growth_markers[1], 2);
        assert_eq!(st.growth_regenerative_strength[1], 1);
        assert_eq!(st.growth_regenerative_strength[0], 0);
        assert_eq!(st.growth_markers[0], 2, "the other bearer keeps its own count");
    }

    /// Wave 3 step 2 — `fold_ledger` on its own (the Godot seam calls it
    /// outside `state_of`): a spell buff, the once-per-game latches and the
    /// marker pools land on the named unit, the other unit's fold stays put,
    /// and an attached unit never derives `growth_round`.
    #[test]
    fn fold_ledger_folds_buffs_latches_and_markers() {
        let mut st = state_of(LEDGER_PLAIN);
        let ledger: super::PlainLedger = serde_json::from_str(
            r#"{"buffs":[{"hit_mod":1,"spell":"X","duration":"once"}],"second_wind_used":true,
            "spot_markers":2,"tag_markers":1,"piercing_spot_markers":3,"spot_round":2,"storm_used":["Storm Attack"],
            "teleport":{"used":true,"to":[0.1,0.2]},"growth":3}"#,
        )
        .expect("ledger");
        super::fold_ledger(&mut st, 1, &ledger, crate::acts::CURRENT_RULES_EPOCH, 1, false, -1);
        assert_eq!(st.buffs[1].len(), 1);
        assert_eq!(st.buffs[1][0].hit_mod, 1);
        assert_eq!(st.buffs[1][0].name.as_ref(), "X");
        assert!(st.buffs[1][0].once);
        assert!(st.second_wind_used[1]);
        assert_eq!(st.spot_markers[1], 2);
        assert_eq!(st.tag_markers[1], 1);
        assert_eq!(st.piercing_spot_markers[1], 3);
        assert_eq!(st.spot_round[1], 2);
        assert_eq!(st.storm_used[1], vec!["Storm Attack".to_string()]);
        assert!(st.teleport_used[1]);
        assert_eq!(st.growth_markers[1], 3);
        assert_eq!(st.growth_round[1], st.round);
        assert_eq!(st.hit_and_run_round[1], -1, "absent key -> the -1 default");
        assert_eq!(st.buffs[0].len(), 1, "unit 0's own fold is untouched");
        let mut hosted = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut hosted, 1, &ledger, crate::acts::CURRENT_RULES_EPOCH, 1, true, -1);
        assert_eq!(hosted.growth_round[1], hosted.round, "attached at 73 -> swept by the table's round start like any unit");
        let mut old = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut old, 1, &ledger, crate::acts::EPOCH_72_PLAYTEST_RULES, 1, true, -1);
        assert_eq!(old.growth_round[1], -1, "below 73 an attached unit stays never swept");
    }

    /// G4-H-MOVED (`EPOCH_73_V36`) — the table's `moved_round` stamp rides the act ledger: `fold_ledger`
    /// reads it from 73 on, an act without the key keeps -1 ("never moved"), and below 73 it is not read.
    #[test]
    fn fold_ledger_reads_the_moved_round_stamp_from_epoch_73_only() {
        let ledger: super::PlainLedger = serde_json::from_str(r#"{"moved_round":1}"#).expect("ledger");
        let none: super::PlainLedger = serde_json::from_str("{}").expect("ledger");
        let mut st = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut st, 1, &ledger, crate::acts::EPOCH_73_V36, 1, false, -1);
        assert_eq!(st.moved_round[1], 1, "the stamp lands on the named unit");
        assert_eq!(st.moved_round[0], -1, "unit 0 is untouched");
        let mut old = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut old, 1, &ledger, crate::acts::EPOCH_72_PLAYTEST_RULES, 1, false, -1);
        assert_eq!(old.moved_round[1], -1, "below 73 the key is not read");
        let mut absent = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut absent, 1, &none, crate::acts::EPOCH_73_V36, 1, false, -1);
        assert_eq!(absent.moved_round[1], -1, "an act without the key keeps -1");
    }

    /// C-12 — the Piercing-Tag bearer's once-per-game placement latch rides the act ledger
    /// (`piercing_tag_used`, act_recorder.gd `_ledger_of`, the `second_wind_used` shape): `fold_ledger`
    /// closes the core's own flag so a replayed activation does not place the tag the table already
    /// placed. An act without the key keeps the latch open — every corpus recorded before this key
    /// replays exactly as it did.
    #[test]
    fn fold_ledger_reads_the_piercing_tag_latch() {
        let ledger: super::PlainLedger = serde_json::from_str(r#"{"piercing_tag_used":true}"#).expect("ledger");
        let none: super::PlainLedger = serde_json::from_str("{}").expect("ledger");
        let mut st = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut st, 1, &ledger, crate::acts::CURRENT_RULES_EPOCH, 1, false, -1);
        assert!(st.piercing_tag_used[1], "the latch lands on the named unit");
        assert!(!st.piercing_tag_used[0], "unit 0 is untouched");
        let mut absent = state_of(LEDGER_PLAIN);
        super::fold_ledger(&mut absent, 1, &none, crate::acts::CURRENT_RULES_EPOCH, 1, false, -1);
        assert!(!absent.piercing_tag_used[1], "an act without the key keeps the latch open");
    }

    /// `p1_0_a` on the tray: the shape `battle_sim.gd:1477-1489` + `:1539-1543`
    /// write for a unit `SoloController.unit_in_reserve` answers true for —
    /// zero table presence (`alive: 0`, no positions/wounds/radii) and its
    /// strength parked in `dormant_models`/`dormant_wounds`, DAMAGED (one model
    /// at 2 of 3 wounds, the Ambush Re-Deployment case of `:9951-9958`).
    const DORMANT_PLAIN: &str = r#"{"round":1,"rounds_total":4,"scoring":"end",
      "units":{
        "p1_0_a":{"player":1,"alive":0,"wounds":[],"radii":[],
          "positions":[],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":true,"dormant_models":3,
          "dormant_wounds":[2,3,3],"ambush_arrived_round":-1,
          "earliest_arrival_round":2,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0}},
        "p2_0_b":{"player":2,"alive":1,"wounds":[1],"radii":[0.016],
          "positions":[[-0.254,0.0,0.0]],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
          "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0}}}}"#;

    fn state_of(plain: &str) -> crate::state::State {
        let header = read_act_header(LEDGER_HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        state_from_json(plain, &mut cache, &mut roster).expect("state")
    }

    /// `p1_0_a` carries a ledger whose ONLY buff key is `def_mod` — the shape
    /// `main._solo_record_spell_mod` (main.gd:3649-3670) writes for a Defense
    /// Buff at the table, and exactly what serde IGNORED before seam 4 step 1.
    const DEF_MOD_PLAIN: &str = r#"{"round":2,"rounds_total":4,"scoring":"end",
      "units":{
        "p1_0_a":{"player":1,"alive":1,"wounds":[3],"radii":[0.016],
          "positions":[[0.0,0.0,0.0]],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
          "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0},
          "ledger":{"buffs":[{"def_mod":1}],"hit_and_run_round":2,"vs_mark_round":1,"growth":2}},
        "p2_0_b":{"player":2,"alive":1,"wounds":[1],"radii":[0.016],
          "positions":[[-0.254,0.0,0.0]],"in_cover":false,"shaken":false,
          "fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
          "aircraft":false,"dormant":false,"ambush_arrived_round":-1,
          "earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},
          "bands":{"advance":6.0,"rush":12.0}}}}"#;

    /// SEAM 4 step 1 — the reader gate (design §4(c), epoch 7): a recorded
    /// `{"def_mod": 1}` row carries the knob ONLY from `seams.rules_epoch` 7;
    /// below 7 the row still lands (the fold has no all-zero guard) but keeps
    /// ignoring the knob — exactly today's reading, byte-identical. Asserted
    /// through the record's own `Debug`: the READS are PR 2.
    #[test]
    fn a_recorded_def_mod_row_carries_only_from_epoch_7() {
        for (epoch, carried) in [(7u32, true), (6, false)] {
            // read_nodes is JSONL: the raw-string fixtures are compacted onto
            // one line each, the way the recorder writes them.
            let header = LEDGER_HEADER.replace(r#""knobs":{}"#,
                &format!(r#""knobs":{{}},"seams":{{"rules_epoch":{epoch}}}"#))
                .replace('\n', "");
            let line = format!(r#"{{"state_before":{DEF_MOD_PLAIN},"action":{{"kind":0,"unit":"p1_0_a"}},"state_after":{DEF_MOD_PLAIN},"score":0.0,"player":1}}"#)
                .replace('\n', "");
            let corpus = read_nodes(std::io::Cursor::new(format!("{header}\n{line}\n")), "inline").expect("loads");
            let rows = &corpus.nodes[0].state_before.buffs[0];
            assert_eq!(rows.len(), 1, "epoch {epoch}: the recorded row lands");
            let dbg = format!("{:?}", rows[0]);
            assert_eq!(dbg.contains("def_mod: 1"), carried, "epoch {epoch}: {dbg}");
        }
    }

    #[test]
    fn standalone_state_import_preserves_the_stamped_buff_epoch() {
        let plain = DEF_MOD_PLAIN.replace(
            r#"{"def_mod":1}"#,
            r#"{"hit_mod":1,"ap_mod":-1,"def_mod":1,"defense_mod":-2}"#,
        );
        let header = read_act_header(LEDGER_HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        for epoch in [0, 6, 7, crate::CURRENT_RULES_EPOCH, 0] {
            let state = super::state_from_json_with_epoch(&plain, &mut cache, &mut roster, epoch)
                .expect("state");
            let row = &state.buffs[0][0];
            assert_eq!(row.hit_mod, 1, "existing buffs survive at every epoch");
            let expected = if epoch >= 7 { (-1, 1, -2) } else { (0, 0, 0) };
            assert_eq!((row.ap_mod, row.def_mod, row.defense_mod), expected, "epoch {epoch}");
        }
        let legacy = state_from_json(&plain, &mut cache, &mut roster).expect("legacy state");
        let row = &legacy.buffs[0][0];
        assert_eq!((row.hit_mod, row.ap_mod, row.def_mod, row.defense_mod), (1, 0, 0, 0));
    }

    /// NML-1153 S1 RED/GREEN — the tray strength survives `plain -> State ->
    /// plain`. Before this step `PlainUnit` had no field for either key, so
    /// serde dropped both without a word and the arrival step would have had to
    /// rebuild a damaged unit from `wounds_max` (i.e. heal it). Break either
    /// half of the carry — the `PlainUnit` field, the `st.dormant_*.push`, or
    /// the `plain_of` insert — and this fails.
    #[test]
    fn a_dormant_units_tray_strength_survives_the_round_trip() {
        let st = state_of(DORMANT_PLAIN);
        assert!(st.dormant[0], "p1_0_a is the reserve unit");
        assert_eq!(st.alive[0], 0, "zero table presence, per battle_sim.gd:1477-1489");
        assert_eq!(st.dormant_models[0], 3);
        assert_eq!(st.dormant_wounds[0], vec![2, 3, 3]);
        assert_eq!(st.dormant_models[1], 0, "a live unit carries the reader default");
        assert!(st.dormant_wounds[1].is_empty());
        let back = plain_of(&st);
        let u = &back["units"]["p1_0_a"];
        assert_eq!(u["dormant_models"], serde_json::json!(3));
        assert_eq!(u["dormant_wounds"], serde_json::json!([2, 3, 3]));
        assert_eq!(u["earliest_arrival_round"], serde_json::json!(2));
    }

    /// Ruling D16 / S3b: with no key, an AoF: Skirmish unit with Banner starts with its LAST slot as the bearer and writes it
    /// back; -1 reads as killed and is written as -1; the same Banner in gf (no command-group limit) gets no bearer and no key.
    #[test]
    fn a_command_group_starts_with_its_last_slot_and_a_killed_bearer_stays_killed() {
        let state_in = |sys: &str, bearer: Option<i64>, epoch| {
            let header = LEDGER_HEADER.replacen(r#""game_system":"gf","faction_folder":"robot_legions","special_rules":[]"#,
                &format!(r#""game_system":"{sys}","faction_folder":"robot_legions","special_rules":["Banner"]"#), 1);
            let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
            if let Some(b) = bearer {
                v["units"]["p1_0_a"]["cmd_bearer"] = serde_json::json!(b);
            }
            let mut cache = ProfileCache::new(read_act_header(&header).expect("header").profiles);
            super::state_from_json_with_epoch(&v.to_string(), &mut cache, &mut None, epoch).expect("state")
        };
        let st = state_in("aofs", None, 0);
        let ui = st.roster.index["p1_0_a"];
        assert_eq!(st.cmd_bearer[ui], Some(st.positions[ui].len() - 1), "the last slot");
        assert_eq!(plain_of(&st)["units"]["p1_0_a"]["cmd_bearer"], serde_json::json!(st.positions[ui].len() - 1));
        let st = state_in("aofs", Some(-1), 0);
        assert_eq!(st.cmd_bearer[ui], None, "killed stays killed");
        assert_eq!(plain_of(&st)["units"]["p1_0_a"]["cmd_bearer"], serde_json::json!(-1));
        let st = state_in("gf", None, 0);
        assert_eq!(st.cmd_bearer[ui], None);
        assert!(plain_of(&st)["units"]["p1_0_a"].get("cmd_bearer").is_none(), "no command groups in gf: no key");
        let old = state_in("gff", None, 198);
        assert_eq!(old.cmd_bearer[ui], None);
        assert!(plain_of(&old)["units"]["p1_0_a"].get("cmd_bearer").is_none());
        let live = state_in("gff", None, 199);
        assert_eq!(live.cmd_bearer[ui], Some(live.positions[ui].len() - 1));
        let killed = state_in("gff", Some(-1), 199);
        assert_eq!(plain_of(&killed)["units"]["p1_0_a"]["cmd_bearer"], -1);
    }

    /// AoF: Regiments (RG-01, design L14): a regiment's pose round-trips through the plain state and gives the unit a
    /// block; a plain state without the keys builds no pose and writes none back, so every other record keeps its bytes.
    #[test]
    fn a_regiment_pose_round_trips_and_a_plain_state_without_one_keeps_its_bytes() {
        let state_in = |sys: &str, pose: bool| {
            let header = LEDGER_HEADER.replacen(r#""game_system":"gf","faction_folder":"robot_legions","special_rules":[]"#,
                &format!(r#""game_system":"{sys}","faction_folder":"robot_legions","special_rules":[]"#), 1);
            let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
            if pose {
                let u = &mut v["units"]["p1_0_a"];
                u["facing"] = serde_json::json!(0.5);
                u["anchor"] = serde_json::json!([1.0, 0.0, 2.0]);
                u["frontage"] = serde_json::json!(5);
                u["start_models"] = serde_json::json!(10);
            }
            let mut cache = ProfileCache::new(read_act_header(&header).expect("header").profiles);
            state_from_json(&v.to_string(), &mut cache, &mut None).expect("state")
        };
        let st = state_in("aofr", true);
        let ui = st.roster.index["p1_0_a"];
        let want = crate::state::RegimentPose { facing_rad: 0.5, anchor: [1.0, 0.0, 2.0], frontage: 5, start_models: 10 };
        assert_eq!(st.regiment[ui], Some(want));
        assert!(crate::regiment::block(&st, ui).is_some(), "a posed aofr unit has a block");
        let back = plain_of(&st);
        let u = &back["units"]["p1_0_a"];
        assert_eq!((&u["facing"], &u["anchor"], &u["frontage"], &u["start_models"]),
            (&serde_json::json!(0.5), &serde_json::json!([1.0, 0.0, 2.0]), &serde_json::json!(5), &serde_json::json!(10)));
        assert!(crate::regiment::block(&state_in("gf", true), ui).is_none(), "a pose on another system gives no block");
        let plain = state_in("gf", false);
        assert!(plain.regiment.is_empty(), "no pose anywhere: the field stays empty");
        let out = plain_of(&plain).to_string();
        assert!(!["\"facing\"", "\"anchor\"", "\"frontage\"", "\"start_models\""].iter().any(|k| out.contains(k)), "{out}");
    }

    /// KIT-BEARER-NAME: a Musician with its own model round-trips as `cmd_musician` (-1 = killed); absent, it rides with
    /// the Banner's bearer and writes no key back, so a record without one keeps its bytes.
    #[test]
    fn a_musician_with_its_own_model_round_trips_and_absent_rides_with_the_banner() {
        let state_in = |musician: Option<i64>| {
            let header = LEDGER_HEADER.replacen(r#""game_system":"gf","faction_folder":"robot_legions","special_rules":[]"#,
                r#""game_system":"aofs","faction_folder":"robot_legions","special_rules":["Banner","Musician"]"#, 1);
            let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
            v["units"]["p1_0_a"]["cmd_bearer"] = serde_json::json!(1);
            if let Some(m) = musician {
                v["units"]["p1_0_a"]["cmd_musician"] = serde_json::json!(m);
            }
            let mut cache = ProfileCache::new(read_act_header(&header).expect("header").profiles);
            state_from_json(&v.to_string(), &mut cache, &mut None).expect("state")
        };
        let st = state_in(None);
        let ui = st.roster.index["p1_0_a"];
        assert_eq!(st.musician_bearer(ui), Some(Some(1)), "rides with the Banner's bearer");
        assert!(plain_of(&st)["units"]["p1_0_a"].get("cmd_musician").is_none(), "no key written back");
        let st = state_in(Some(0));
        assert_eq!(st.musician_bearer(ui), Some(Some(0)));
        assert_eq!(plain_of(&st)["units"]["p1_0_a"]["cmd_musician"], serde_json::json!(0));
        let st = state_in(Some(-1));
        assert_eq!(st.musician_bearer(ui), Some(None), "killed");
        assert_eq!(plain_of(&st)["units"]["p1_0_a"]["cmd_musician"], serde_json::json!(-1));
    }

    /// Ruling D16: the command-group bearer's slot survives `plain -> State -> plain`; a record without the key reads no
    /// bearer and writes none back (byte identity); a killed bearer is written as absent.
    #[test]
    fn a_cmd_bearer_survives_the_round_trip_and_an_old_record_gets_none() {
        let old: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
        let st = state_of(&old.to_string());
        assert!(st.cmd_bearer.iter().all(Option::is_none));
        assert_eq!(plain_of(&st), plain_of(&state_of(LEDGER_PLAIN)));
        assert!(plain_of(&st)["units"].as_object().unwrap().values().all(|u| u.get("cmd_bearer").is_none()), "an old record gets no key");
        let mut v = old.clone();
        v["units"]["p1_0_a"]["cmd_bearer"] = serde_json::json!(0);
        let mut st = state_of(&v.to_string());
        let ui = st.roster.index["p1_0_a"];
        assert_eq!(st.cmd_bearer[ui], Some(0));
        assert_eq!(plain_of(&st)["units"]["p1_0_a"]["cmd_bearer"], serde_json::json!(0));
        st.kit_remove(ui, 0);
        assert!(plain_of(&st)["units"]["p1_0_a"].get("cmd_bearer").is_none(), "killed: absent");
    }

    /// Tray-exact series S1 RED/GREEN — the per-model `kits` survive `plain ->
    /// State -> plain` (weapon names interned per unit, duplicates kept), and a
    /// corpus recorded without the key gets none back (byte identity).
    #[test]
    fn a_units_kits_survive_the_round_trip_and_an_old_corpus_gets_none() {
        let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
        let (key, n) = ("p1_0_a".to_string(), 2usize);
        let u = &mut v["units"][&key]; // the fixture's one model, plus a second at 1"
        let p0 = u["positions"][0].clone();
        u["positions"].as_array_mut().unwrap().push(serde_json::json!([p0[0].as_f64().unwrap() + crate::IN2M, p0[1], p0[2]]));
        let (w0, r0) = (u["wounds"][0].clone(), u["radii"][0].clone());
        u["wounds"].as_array_mut().unwrap().push(w0);
        u["radii"].as_array_mut().unwrap().push(r0);
        u["alive"] = serde_json::json!(2);
        let mut kits: Vec<serde_json::Value> = (0..n).map(|i| serde_json::json!({
            "weapons": if i == 0 { vec!["Rifle", "Missile Launcher"] } else { vec!["Rifle"] },
            "equipment": i % 2, "wounds_max": 1 + i % 2})).collect();
        kits[1]["auras"] = serde_json::json!(["Courage Aura"]); // the model with the banner; the other one has no key
        v["units"][&key]["kits"] = serde_json::Value::Array(kits.clone());
        let st = state_of(&v.to_string());
        let ui = st.roster.index[&key];
        assert_eq!((st.kits[ui].len(), st.kits[ui][0].weapons.clone()), (n, vec![0, 1]));
        assert_eq!(st.kit_names[ui].as_slice(), ["Rifle", "Missile Launcher"]);
        assert_eq!(*st.bearers[ui], vec![(1, "Courage Aura".to_string())]);
        assert_eq!(plain_of(&st)["units"][&key]["kits"], serde_json::Value::Array(kits));
        assert!(!plain_of(&state_of(LEDGER_PLAIN)).to_string().contains("\"kits\""));
    }

    /// M5: each model's base turn survives the JSON door; a state without the key keeps its bytes.
    #[test]
    fn base_turns_survive_the_round_trip_and_an_old_state_keeps_its_bytes() {
        let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
        let key = "p1_0_a";
        let u = &mut v["units"][key];
        let p0 = u["positions"][0].clone();
        u["positions"].as_array_mut().unwrap().push(serde_json::json!([p0[0].as_f64().unwrap() + crate::IN2M, p0[1], p0[2]]));
        let (w0, r0) = (u["wounds"][0].clone(), u["radii"][0].clone());
        u["wounds"].as_array_mut().unwrap().push(w0);
        u["radii"].as_array_mut().unwrap().push(r0);
        u["alive"] = serde_json::json!(2);
        u["base_turns"] = serde_json::json!([0.25, -0.75]);
        let st = state_of(&v.to_string());
        assert_eq!(plain_of(&st)["units"][key]["base_turns"], serde_json::json!([0.25, -0.75]));
        let old = plain_of(&state_of(LEDGER_PLAIN));
        assert!(old["units"].as_object().unwrap().values().all(|u| u.get("base_turns").is_none()), "an old record gets no key");
        assert!(!old.to_string().contains("base_turns"));
    }

    /// Tray-exact S1b: a `kits` list that does not cover exactly the unit's positions (a
    /// GDScript-simulated node after casualties: that sim never touches kits) is refused — none
    /// carried — and counted in `KIT_MISMATCHES`, which the stderr line rides on.
    #[test]
    fn a_misaligned_kits_list_is_refused_and_counted() {
        let mut v: serde_json::Value = serde_json::from_str(LEDGER_PLAIN).unwrap();
        let k = serde_json::json!({"weapons": ["Rifle"], "equipment": 0, "wounds_max": 1});
        v["units"]["p1_0_a"]["kits"] = serde_json::json!([k.clone(), k]); // one model, two kits
        let before = super::KIT_MISMATCHES.load(std::sync::atomic::Ordering::Relaxed);
        let st = state_of(&v.to_string());
        assert!(st.kits[st.roster.index["p1_0_a"]].is_empty(), "{:?}", st.kits);
        assert!(super::KIT_MISMATCHES.load(std::sync::atomic::Ordering::Relaxed) > before, "refused silently");
    }

    /// The byte-identity half: the qbg/qag bundles were recorded before either
    /// key existed and carry no dormant unit at all, so `plain_of` must write
    /// NEITHER name anywhere — a new key on every unit would move every replayed
    /// state and with it the gates that diff them.
    #[test]
    fn a_corpus_without_the_tray_keys_gets_neither_key_back() {
        let back = plain_of(&state_of(LEDGER_PLAIN)).to_string();
        assert!(!back.contains("dormant_models"), "{back}");
        assert!(!back.contains("dormant_wounds"), "{back}");
        assert!(!back.contains("\"dormant\""), "no unit is dormant, so no flag either");
    }

    /// GATE Q-A-2 (NML-1073) — a `units` OBJECT is key-sorted by both writers
    /// that produce one (`JSON.stringify(.., sort_keys)` for the corpus,
    /// `plain_of`'s `serde_json::Map` on every `state.plain()` round-trip), and
    /// on a side of eleven units that is NOT the capture order. Read back, the
    /// eleventh unit has to be eleventh again — the first assertion here is the
    /// RED half: it states what the document order actually is.
    #[test]
    fn a_key_sorted_units_object_is_read_back_in_capture_order() {
        let mut keys: Vec<String> = (0..11).map(|i| format!("p1_{i}_a")).collect();
        keys.sort();
        assert_eq!(keys[1], "p1_10_a", "sorted document order puts p1_10 second");
        let doc = format!(
            "{{{}}}",
            keys.iter().map(|k| format!("\"{k}\":{{}}")).collect::<Vec<_>>().join(",")
        );
        let mut de = serde_json::Deserializer::from_str(&doc);
        let units = units_in_capture_order(&mut de).expect("plain units");
        let read: Vec<&str> = units.0.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(read[1], "p1_1_a", "capture order puts p1_1 second");
        assert_eq!(read[10], "p1_10_a", "captured LAST — the eleventh unit");
    }

    /// Ten units a side and fewer: the two orders agree, and the read must not
    /// move a single entry — the 1000/1500pt corpora ride on that.
    #[test]
    fn under_ten_units_a_side_the_document_order_is_kept() {
        let mut keys: Vec<String> = (0..9)
            .map(|i| format!("p1_{i}_a"))
            .chain((0..9).map(|i| format!("p2_{i}_b")))
            .collect();
        keys.sort();
        let doc = format!(
            "{{{}}}",
            keys.iter().map(|k| format!("\"{k}\":{{}}")).collect::<Vec<_>>().join(",")
        );
        let mut de = serde_json::Deserializer::from_str(&doc);
        let units = units_in_capture_order(&mut de).expect("plain units");
        let read: Vec<String> = units.0.iter().map(|(k, _)| k.clone()).collect();
        assert_eq!(read, keys);
    }

    /// Red-green for the `los_pairs` mapping: while no side fields eleven
    /// units the KEY-SORTED matrix order IS the capture order, and the mapping
    /// must stay the identity — anything else would move the 1000/1500pt
    /// corpora.
    #[test]
    fn nine_units_a_side_keep_the_identity_mapping() {
        let keys: Vec<String> = (0..9)
            .map(|i| format!("p1_{i}_aaa"))
            .chain((0..9).map(|i| format!("p2_{i}_bbb")))
            .collect();
        assert_eq!(los_positions(&keys), (0..18).collect::<Vec<_>>());
    }

    /// The case the 2000pt lists field: "p2_10_..." sorts BEFORE "p2_1_...", so
    /// the CAPTURE-ordered roster and the KEY-SORTED matrix come apart — the
    /// eleventh p2 unit owns row 3, not the row its roster index names.
    #[test]
    fn a_two_digit_unit_index_moves_the_matrix_rows() {
        // capture order — what `units_in_capture_order` restores
        let keys: Vec<String> = (0..2)
            .map(|i| format!("p1_{i}_aaa"))
            .chain((0..11).map(|i| format!("p2_{i}_bbb")))
            .collect();
        let pos = los_positions(&keys);
        let at = |id: &str| pos[keys.iter().position(|k| k == id).unwrap()];
        assert_eq!(at("p2_10_bbb"), 3, "sorted order puts p2_10 straight after p2_0");
        assert_eq!(at("p2_1_bbb"), 4);
        assert_eq!(at("p2_9_bbb"), 12);
        assert_eq!(at("p1_0_aaa"), 0);
        let mut seen = pos.clone();
        seen.sort();
        assert_eq!(seen, (0..13).collect::<Vec<_>>(), "still a permutation");
    }

    /// An id shape this port did not write keeps the DOCUMENT order, so a
    /// hand-built state degrades to the pre-fix reading instead of guessing.
    #[test]
    fn an_unparsable_id_keeps_the_document_order() {
        let doc = "{\"hero\":{},\"p1_0_aaa\":{}}";
        let mut de = serde_json::Deserializer::from_str(doc);
        let units = units_in_capture_order(&mut de).expect("plain units");
        let read: Vec<&str> = units.0.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(read, vec!["hero", "p1_0_aaa"]);
    }
}
