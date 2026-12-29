//! Marshalling between the Godot `Dictionary` plain form and `nml_core::State`.
//!
//! The plain form is EXACTLY what `BattleSim.state_to_plain` (battle_sim.gd:1255)
//! produces: dynamic per-unit fields verbatim, `positions` as `[x, y, z]` float
//! arrays, one flattened static `profile` per unit, plus the recorded `los_pairs`
//! matrix. The same shape the node corpus carries — the JSONL loader in
//! `nml_core::io` reads it through serde, this module reads it through Variants.
//!
//! Precision: a Godot `Variant` float IS an `f64` (the engine stores doubles in
//! Variants even in single-precision builds), so no value is rounded on the way
//! in or out. `Vector3` never appears in the plain form — `state_to_plain` has
//! already split every position into three floats.

use std::collections::HashMap;
use std::rc::Rc;

use godot::prelude::*;
use godot::builtin::VariantType;

use nml_core::io::{fold_ledger, los_positions, PlainLedger};
use nml_core::state::{Bands, MoveBands, Roster};
use nml_core::terrain::{CellParams, ContainerObb, Obb, PlainTerrain, Slab, TierGrid};
use nml_core::{
    Knobs, Marker, MeleeReach, Mods, Objective, Profile, ProfileDyn, Profiles, Sighting, State,
    Weapon,
};

/// The dynamic per-unit keys `BattleSim._UNIT_DYNAMIC` (battle_sim.gd:1247-1250)
/// writes, minus the two this port does not model (see `DROPPED`). Bit `i` of a
/// capture mask says "the plain form carried key `i`", so `plain_of` writes back
/// exactly the key set that came in — `state_to_plain` is `if su.has(k)` too.
pub const UNIT_KEYS: [&str; 34] = [
    "alive",
    "wounds",
    "radii",
    "in_cover",
    "shaken",
    "fatigued",
    "activated",
    "casts",
    "mods",
    "mods_base",
    "aircraft",
    "ambush_arrived_round",
    "player",
    "morale_bonus",
    "dormant",
    "earliest_arrival_round",
    "wound_frac",
    // NML-1073 S1: appended, never inserted — a mask bit is a POSITION, so an
    // insert would rename every key above it (battle_sim.gd:1353-1354 appends too).
    "attached",
    "attached_to",
    // Wave 3 S4-U3: `state_to_plain` writes `bands` (battle_sim.gd:1837); the
    // node corpus predates it, so the bit keeps its round trip absent there.
    "bands",
    // Parity step 6: the per-model `kits` the table's capture writes (battle_sim.gd `_model_kit`).
    // Appended last (bit 20), so a corpus without them still round-trips without the key. Set only
    // from epoch 75 (`seam_reads_kits`); below it the seam carries none and writes none back.
    "kits",
    // Ruling D16: the command-group bearer's current slot (bit 21); -1 = killed. Absent on every record before it.
    "cmd_bearer",
    // KIT-BEARER-NAME: the Musician's own bearer slot when another model than the Banner's carries it (bit 22); -1 = killed.
    "cmd_musician",
    "facing",
    "anchor",
    "frontage",
    "start_models",
    // The accumulator pool of a caster that is a Spell Accumulator too: appended, no bit moves.
    "lends",
    // M5: per-model base turn in radians (Godot's `rotation.y`); appended, no bit moves.
    "base_turns",
    // The Caster Group bearer's live slot (-1 cleared) and its first-cast lock; appended, no bit moves.
    "caster_bearer",
    "caster_committed",
    // The card's model numbers (1-based), slot-aligned with positions; appended, no bit moves.
    "model_numbers",
    // The owner's real seat when player holds a projected side; appended, no bit moves.
    "owner",
    "speed_debuff",
];

/// A unit's capture mask: bit `i` = `UNIT_KEYS[i]` is in the plain form. `kits` below epoch 75 stays out, so
/// `plain_of` writes none back (the shape a record had before the seam carried them).
fn unit_mask(has_key: impl Fn(&str) -> bool, rules_epoch: u32) -> u64 {
    let mut m = 0u64;
    for (i, k) in UNIT_KEYS.iter().enumerate() {
        if has_key(k) && (*k != "kits" || nml_core::io::seam_reads_kits(rules_epoch)) {
            m |= 1 << i;
        }
    }
    m
}

/// Keys of `_UNIT_DYNAMIC` this SEAM does not read. Reported by
/// `NmlCore.dropped_keys()` rather than silently swallowed. (`State` itself has
/// carried the two since NML-1153 S1, through the JSON loader in `io.rs`; this
/// seam's `UNIT_KEYS` mask has no bit for them, so it declines them here too.)
pub const DROPPED: [&str; 2] = ["dormant_models", "dormant_wounds"];

/// The state-level blobs kept verbatim and handed back by `plain_of` unchanged
/// (both are ALSO parsed into the state, because `score` reads them). The vp
/// ledger is NOT echoed: `plain_of` writes `State.vp`/`vp_flavour`/`vp_memo`,
/// so the read-back shows what the core holds (wave 3 S4-U1).
pub const EXTRA_KEYS: [&str; 2] = ["markers_meta", "destroy_seq"];

// ---------------------------------------------------------------- readers ---

pub fn num(v: &Variant) -> f64 {
    if let Ok(f) = v.try_to::<f64>() {
        return f;
    }
    if let Ok(i) = v.try_to::<i64>() {
        return i as f64;
    }
    if let Ok(b) = v.try_to::<bool>() {
        return if b { 1.0 } else { 0.0 };
    }
    0.0
}

pub fn int(v: &Variant) -> i64 {
    if let Ok(i) = v.try_to::<i64>() {
        return i;
    }
    if let Ok(f) = v.try_to::<f64>() {
        return f as i64;
    }
    if let Ok(b) = v.try_to::<bool>() {
        return b as i64;
    }
    0
}

pub fn flag(v: &Variant) -> bool {
    if let Ok(b) = v.try_to::<bool>() {
        return b;
    }
    if let Ok(i) = v.try_to::<i64>() {
        return i != 0;
    }
    if let Ok(f) = v.try_to::<f64>() {
        return f != 0.0;
    }
    false
}

pub fn text(v: &Variant) -> String {
    v.try_to::<GString>().map(|s| s.to_string()).unwrap_or_default()
}

fn dnum(d: &VarDictionary, k: &str, dflt: f64) -> f64 {
    d.get(k).map(|v| num(&v)).unwrap_or(dflt)
}

fn dint(d: &VarDictionary, k: &str, dflt: i64) -> i64 {
    d.get(k).map(|v| int(&v)).unwrap_or(dflt)
}

fn dflag(d: &VarDictionary, k: &str) -> bool {
    d.get(k).map(|v| flag(&v)).unwrap_or(false)
}

fn dtext(d: &VarDictionary, k: &str) -> String {
    d.get(k).map(|v| text(&v)).unwrap_or_default()
}

/// Reads ANY Godot array as a `VarArray` — untyped `Array`, a TYPED `Array[T]`,
/// or a `Packed*Array`.
///
/// gdext's `try_to::<VarArray>()` is STRICT: an `Array[String]` is not an
/// `Array<Variant>` and the conversion fails, answering an empty array. The
/// JSONL corpus cannot carry that distinction — JSON has one kind of array — so
/// the corpus gate was green while the LIVE seam read
/// `BattleSim._unit_profile`'s `special_rules` (`Array[String]`, game_unit.gd:
/// 245 over opr_api_client.gd:220), every weapon's `rules` and every attached
/// hero's rule list as EMPTY. Measured on a live arena game, NML-1073 M2-5:
/// 56 unit rules, 40 weapon rules and 28 hero rules silently became 0.
/// Every builtin array answers `size()`/`get(i)`, so one reader covers all.
pub fn any_array(v: &Variant) -> VarArray {
    if let Ok(a) = v.try_to::<VarArray>() {
        return a;
    }
    let t = v.get_type();
    let is_array = matches!(
        t,
        VariantType::ARRAY
            | VariantType::PACKED_BYTE_ARRAY
            | VariantType::PACKED_INT32_ARRAY
            | VariantType::PACKED_INT64_ARRAY
            | VariantType::PACKED_FLOAT32_ARRAY
            | VariantType::PACKED_FLOAT64_ARRAY
            | VariantType::PACKED_STRING_ARRAY
            | VariantType::PACKED_VECTOR2_ARRAY
            | VariantType::PACKED_VECTOR3_ARRAY
            | VariantType::PACKED_COLOR_ARRAY
    );
    if !is_array {
        return VarArray::new();
    }
    let n = v.call("size", &[]).try_to::<i64>().unwrap_or(0);
    let mut out = VarArray::new();
    for i in 0..n {
        out.push(&v.call("get", &[i.to_variant()]));
    }
    out
}

fn darr(d: &VarDictionary, k: &str) -> VarArray {
    d.get(k).map(|v| any_array(&v)).unwrap_or_default()
}

/// A sub-dictionary of a plain object — an absent or wrongly typed key answers
/// an EMPTY dictionary, so every reader below sees its own defaults.
pub fn sub_dict(d: &VarDictionary, k: &str) -> VarDictionary {
    ddict(d, k)
}

fn ddict(d: &VarDictionary, k: &str) -> VarDictionary {
    d.get(k)
        .and_then(|v| v.try_to::<VarDictionary>().ok())
        .unwrap_or_default()
}

fn strings(a: &VarArray) -> Vec<String> {
    a.iter_shared().map(|v| text(&v)).collect()
}

/// A unit's `kits` array as (weapon names, equipment, wounds_max) per model; absent = empty.
fn raw_kits(u: &VarDictionary) -> Vec<nml_core::io::RawKit> {
    darr(u, "kits")
        .iter_shared()
        .map(|k| {
            let d = k.try_to::<VarDictionary>().unwrap_or_default();
            (strings(&darr(&d, "weapons")), dint(&d, "equipment", 0) as u16, dint(&d, "wounds_max", 0))
        })
        .collect()
}

fn vec3(v: &Variant) -> [f64; 3] {
    if let Ok(p) = v.try_to::<Vector3>() {
        return [p.x as f64, p.y as f64, p.z as f64];
    }
    let a = any_array(v);
    let mut out = [0.0f64; 3];
    for (i, slot) in out.iter_mut().enumerate() {
        if i < a.len() {
            *slot = num(&a.at(i));
        }
    }
    out
}

/// One table spell record (`main._solo_spell_rec`) as `AiSpell`'s readers read it: absent keys read 0 / "".
pub fn table_mod(d: &VarDictionary) -> nml_core::mods::TableMod {
    nml_core::mods::TableMod {
        hit_mod: dint(d, "hit_mod", 0),
        def_mod: dint(d, "def_mod", 0),
        casting_mod: dint(d, "casting_mod", 0),
        morale_mod: dint(d, "morale_mod", 0),
        range_in: dint(d, "range_in", 0),
        advance_in: dint(d, "advance_in", 0),
        rush_in: dint(d, "rush_in", 0),
        ap_mod: dint(d, "ap_mod", 0),
        spell: dtext(d, "spell"),
        grants_rule: dtext(d, "grants_rule"),
        scope: dtext(d, "scope"),
        attackers: dtext(d, "beneficiary") == "attackers",
        duration: dtext(d, "duration"),
        used: dflag(d, "used"),
        offered: dflag(d, "offered"),
    }
}

/// A list of table spell records (any array; a non-dictionary entry is skipped) as `table_mod`s.
pub fn table_mods(records: &Variant) -> Vec<nml_core::mods::TableMod> {
    any_array(records).iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok()).map(|d| table_mod(&d)).collect()
}

fn mods_of(d: &VarDictionary) -> Mods {
    Mods {
        hit: dnum(d, "hit", 0.0),
        def: dnum(d, "def", 0.0),
        morale: dnum(d, "morale", 0.0),
        // Below the snapshot gate the slot is always 0 — the table's `mods`
        // dict carries no casting key yet, the default keeps that reading.
        casting: dnum(d, "casting", 0.0),
        range_in: dnum(d, "range_in", 0.0),
        advance: dnum(d, "advance", 0.0),
        rush: dnum(d, "rush", 0.0),
    }
}

/// `BattleSim._unit_profile` battle_sim.gd:1304-1330, read off a Variant.
pub fn profile_of(d: &VarDictionary) -> Profile {
    let bands = ddict(d, "move_bands");
    Profile {
        unit_id: dtext(d, "unit_id"),
        name: dtext(d, "name"),
        quality: dint(d, "quality", 0),
        defense: dint(d, "defense", 0),
        tough: dint(d, "tough", 0),
        // The army list's own points cost (base + upgrades); absent on a
        // pre-knob header, so the default keeps the raw-wounds eval.
        cost: dint(d, "cost", 0),
        wounds_max: darr(d, "wounds_max").iter_shared().map(|v| int(&v)).collect(),
        model_count: dint(d, "model_count", 0),
        weapons: darr(d, "weapons")
            .iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok())
            .map(|w| Weapon {
                name: dtext(&w, "name"),
                range: dnum(&w, "range", 0.0),
                attacks: dint(&w, "attacks", 0),
                count: dint(&w, "count", 0),
                ap: dint(&w, "ap", 0),
                rules: strings(&darr(&w, "rules")),
            })
            .collect(),
        special_rules: strings(&darr(d, "special_rules")),
        // Ruling D16: the deployer's command-group picks; absent = none.
        command_picks: strings(&darr(d, "command_picks")),
        // Each skirmish aura rule's own picks (rule -> unit ids); absent = none.
        aura_picks: ddict(d, "aura_picks").iter_shared()
            .map(|(k, v)| (k.to_string(), strings(&v.try_to::<VarArray>().unwrap_or_default())))
            .collect(),
        caster_value: dint(d, "caster_value", 0),
        base_radius: dnum(d, "base_radius", 0.0),
        // D5-4b (#447): the shape the radius cannot carry. Read here so the
        // GDExtension's profile table is the recorder's, field for field; the
        // resolver only consults it under `charge_landing`/`movement`, both of
        // which `seams_now` pins OFF in-game.
        base_shape: dtext(d, "base_shape"),
        base_w_mm: dnum(d, "base_w_mm", 0.0),
        base_d_mm: dnum(d, "base_d_mm", 0.0),
        game_system: dtext(d, "game_system"),
        faction_folder: dtext(d, "faction_folder"),
        item_grants: strings(&darr(d, "item_grants")),
        attached_hero_rules: darr(d, "attached_hero_rules")
            .iter_shared()
            .map(|v| strings(&any_array(&v)))
            .collect(),
        move_bands: MoveBands {
            advance: dnum(&bands, "advance", 0.0),
            // The original presence calculation reads `bands.get("rush", 12)`.
            rush: dnum(&bands, "rush", 12.0),
            ..Default::default()
        },
    }
}

/// One member of the AI estimate's unit view (`AiEv._facts_member`): the profile keys `profile_of` reads plus `alive`,
/// the member's living model count.
pub fn table_member(d: &VarDictionary) -> nml_core::unit::TableMember {
    nml_core::unit::TableMember { p: profile_of(d), alive: dint(d, "alive", 0) }
}

/// One member of the table's rules view (`AiEv.rules_view`): `alive` and the rule list, a `{"name": ...}` entry read by
/// its name the way `GameUnit.has_special_rule` reads it (imported units carry both shapes).
pub fn rules_member(d: &VarDictionary) -> nml_core::unit::TableMember {
    let mut m = table_member(d);
    m.p.special_rules = darr(d, "special_rules")
        .iter_shared()
        .map(|v| v.try_to::<VarDictionary>().map(|e| dtext(&e, "name")).unwrap_or_else(|_| text(&v)))
        .collect();
    m
}

/// The joined unit of a rules view: the host member and one member per entry of its `heroes` array.
pub fn rules_unit(view: &VarDictionary) -> (nml_core::unit::TableMember, Vec<nml_core::unit::TableMember>) {
    let heroes = darr(view, "heroes")
        .iter_shared()
        .map(|h| rules_member(&h.try_to::<VarDictionary>().unwrap_or_default()))
        .collect();
    (rules_member(view), heroes)
}

/// NML-1073 M2-5b — this activation's DYNAMIC profile reading per unit, in the
/// state's own key order (= roster order).
///
/// `AiActRecorder._stamp_gate_reads` (act_recorder.gd) stamps it under the unit
/// key `"prof"`; the live seam calls the very same function before it hands the
/// state over, so the corpus the gate replays and the dictionary the game sends
/// are one shape. A unit without the key keeps the header's deployment reading.
pub fn dyn_profiles(plain: &VarDictionary) -> Vec<Option<ProfileDyn>> {
    let units = ddict(plain, "units");
    units
        .keys_array()
        .iter_shared()
        .map(|k| {
            let u = units.get(&k).and_then(|v| v.try_to::<VarDictionary>().ok())?;
            let d = u.get("prof").and_then(|v| v.try_to::<VarDictionary>().ok())?;
            Some(ProfileDyn {
                special_rules: strings(&darr(&d, "special_rules")),
                tough: dint(&d, "tough", 0),
                caster_value: dint(&d, "caster_value", 0),
                item_grants: strings(&darr(&d, "item_grants")),
                attached_hero_rules: darr(&d, "attached_hero_rules")
                    .iter_shared()
                    .map(|v| strings(&any_array(&v)))
                    .collect(),
                joined: darr(&d, "joined").iter_shared().map(|v| joined_row(&any_array(&v))).collect(),
            })
        })
        .collect()
}

/// One member of `ProfileDyn::joined` (`nml_core::losses::Row`): `[key, living models, rules, aura names, [[item rules, [lives]]]]`.
fn joined_row(row: &VarArray) -> nml_core::losses::Row {
    let at = |i: usize| any_array(&row.at(i));
    let item = |i: VarArray| (strings(&any_array(&i.at(0))), any_array(&i.at(1)).iter_shared().map(|c| c.booleanize()).collect());
    nml_core::losses::settled((text(&row.at(0)), int(&row.at(1)), strings(&at(2)), strings(&at(3)), at(4).iter_shared().map(|v| item(any_array(&v))).collect()))
}

/// What one `capture_plain` call produced, beyond the state itself.
pub struct Captured {
    pub state: State,
    /// The state-level blobs, verbatim, for `plain_of` to hand back.
    pub extras: VarDictionary,
    /// Per unit, bit `i` = `UNIT_KEYS[i]` was present in the plain form.
    /// `state_to_plain` writes `if su.has(k)` PER UNIT (battle_sim.gd:1262-1264),
    /// so the key set is not uniform across a state and a union mask would
    /// invent keys on the units that never had them.
    pub mask: Vec<u64>,
    /// Any unit carried a `los` row (`BattleSim.sees`).
    pub has_los: bool,
    /// Keys of `DROPPED` seen in the input; empty is the normal case.
    pub dropped: Vec<String>,
}

/// Reads the ordered unit keys of a plain state — Godot dictionaries iterate in
/// INSERTION order, which is the capture order `BattleSim.capture()` wrote.
pub fn unit_keys(plain: &VarDictionary) -> Vec<String> {
    ddict(plain, "units").keys_array().iter_shared().map(|k| text(&k)).collect()
}

/// Builds the immutable profile table + roster for one plain state. Fails when a
/// unit carries no `profile` sub-dictionary (`state_to_plain(state, false)`).
pub fn build_roster(plain: &VarDictionary) -> Result<(Profiles, Roster), String> {
    let units = ddict(plain, "units");
    let mut profiles = Profiles::default();
    let mut roster = Roster::default();
    for k in units.keys_array().iter_shared() {
        let key = text(&k);
        let u = units.get(&k).and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default();
        let pd = match u.get("profile").and_then(|v| v.try_to::<VarDictionary>().ok()) {
            Some(p) => p,
            None => return Err(format!("unit {key} carries no \"profile\" — capture needs state_to_plain(state, true)")),
        };
        roster.index.insert(key.clone(), roster.keys.len());
        roster.profile.push(profiles.list.len());
        profiles.index.insert(key.clone(), profiles.list.len());
        profiles.list.push(profile_of(&pd));
        roster.keys.push(key);
    }
    Ok((profiles, roster))
}

/// C-10: the table latches `AiActRecorder._ledger_of` does not carry (it is a recorded corpus format and the AI search's input, so it
/// stays byte-identical), sent per unit under `step_ledger` by the live door's capture only. A key the table never wrote keeps the
/// fresh-game default the `State` already holds.
#[derive(Debug, PartialEq)]
pub struct StepLedger {
    pub versatile_pick_round: i64,
    pub versatile_pick_mode: i64,
    pub reckless_rolled_round: i64,
    pub reckless_ap_round: i64,
    pub reckless_backfire_round: i64,
    pub retreating_strike_round: i64,
    pub mind_control_moved_round: i64,
    pub growth_strike_round: i64,
    pub piercing_spot_round: i64,
    pub act_moved_round: i64,
}

impl StepLedger {
    fn read(d: &VarDictionary) -> StepLedger {
        StepLedger {
            versatile_pick_round: dint(d, "versatile_pick_round", -1),
            versatile_pick_mode: dint(d, "versatile_pick_mode", 0),
            reckless_rolled_round: dint(d, "reckless_rolled_round", -1),
            reckless_ap_round: dint(d, "reckless_ap_round", -1),
            reckless_backfire_round: dint(d, "reckless_backfire_round", -1),
            retreating_strike_round: dint(d, "retreating_strike_round", -1),
            mind_control_moved_round: dint(d, "mind_control_moved_round", -1),
            growth_strike_round: dint(d, "growth_strike_round", -1),
            piercing_spot_round: dint(d, "piercing_spot_round", -1),
            act_moved_round: dint(d, "act_moved_round", -1),
        }
    }

    pub fn apply(&self, st: &mut State, ui: usize) {
        st.versatile_pick_round[ui] = self.versatile_pick_round;
        st.versatile_pick_mode[ui] = self.versatile_pick_mode;
        st.reckless_rolled_round[ui] = self.reckless_rolled_round;
        st.reckless_ap_round[ui] = self.reckless_ap_round;
        st.reckless_backfire_round[ui] = self.reckless_backfire_round;
        st.retreating_strike_round[ui] = self.retreating_strike_round;
        st.mind_control_moved_round[ui] = self.mind_control_moved_round;
        st.growth_strike_round[ui] = self.growth_strike_round;
        st.piercing_spot_round[ui] = self.piercing_spot_round;
        st.act_moved_round[ui] = self.act_moved_round;
    }
}

/// The dynamic layer: everything but the profile table and the roster, which the
/// caller supplies (they are interned across every node of one game).
/// `rules_epoch` is the header's (0 without one), for the ledger fold's gates.
pub fn build_state(
    plain: &VarDictionary,
    profiles: Rc<Profiles>,
    roster: Rc<Roster>,
    rules_epoch: u32,
) -> Result<Captured, String> {
    let units = ddict(plain, "units");
    let n = roster.keys.len();
    if units.len() != n {
        return Err(format!("roster mismatch: {} units, roster has {n}", units.len()));
    }
    let mut extras = VarDictionary::new();
    for k in EXTRA_KEYS {
        if let Some(v) = plain.get(k) {
            extras.set(k, &v);
        }
    }
    let markers_meta: Vec<Marker> = darr(plain, "markers_meta")
        .iter_shared()
        .filter_map(|v| v.try_to::<VarDictionary>().ok())
        .map(|m| Marker {
            owned_by: dint(&m, "owned_by", 0),
            destructible: dflag(&m, "destructible"),
            destroyed: dflag(&m, "destroyed"),
            // `BattleSim.apply_destroy_step` (:405-423) stamps the destruction
            // ORDER here; `vp_score_round` reads it back.
            destroyed_seq: dint(&m, "destroyed_seq", 0),
            carry: dflag(&m, "carry"),
            mobile: dflag(&m, "mobile"),
            deploy_edge: dint(&m, "deploy_edge", 0),
            secret: m.get("secret").map(|v| text(&v)),
            revealed: dflag(&m, "revealed"),
            secret_hidden: dflag(&m, "secret_hidden"),
            drop_in: m.get("drop_in").map(|v| num(&v)).unwrap_or(0.0),
            attacker_only: dflag(&m, "attacker_only"),
            carried_by: match m.get("carried_by") {
                Some(v) if v.try_to::<GString>().is_ok() =>
                    roster.index.get(&text(&v)).map(|&i| i as i64).unwrap_or(-1),
                Some(v) => int(&v),
                None => -1,
            },
        })
        .collect();
    // NML-1073 seam: the matrix is KEY-SORTED (`state_to_plain` sorts it
    // explicitly, battle_sim.gd:1492-1506) while `roster` above is the live
    // dictionary's INSERTION order, i.e. capture order. Same two orders
    // `io::state_of` tells apart, same helper — under eleven units a side the
    // mapping is the identity, and past it row i answers for another unit.
    let pos = los_positions(&roster.keys);
    let los_pairs = plain.get("los_pairs").map(|v| any_array(&v)).filter(|r| !r.is_empty()).map(|rows| {
        // Read in the matrix's own (key-sorted) order, STORE in roster order,
        // so `State::los_clear` can index it with roster indices.
        let raw: Vec<Vec<u8>> = rows.iter_shared().map(|r| text(&r).into_bytes()).collect();
        let mut m = Vec::with_capacity(n * n);
        for i in 0..n {
            for j in 0..n {
                let (ri, rj) = (pos[i], pos[j]);
                m.push(raw.get(ri).and_then(|r| r.get(rj)).copied() == Some(b'1'));
            }
        }
        Rc::new(m)
    });
    let prof_table = Rc::clone(&profiles);
    let mut st = State {
        teleport_used: vec![false; roster.keys.len()],
        roster: Rc::clone(&roster),
        profiles,
        round: dint(plain, "round", 0),
        rounds_total: dint(plain, "rounds_total", 0),
        scoring: Rc::from(dtext(plain, "scoring").as_str()),
        objectives: darr(plain, "objectives")
            .iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok())
            .map(|o| Objective {
                pos: o.get("pos").map(|p| vec3(&p)).unwrap_or([0.0; 3]),
                owner: dint(&o, "owner", 0),
            })
            .collect(),
        markers_meta,
        destroy_seq: darr(plain, "destroy_seq").iter_shared().map(|v| int(&v)).collect(),
        attacker: dint(plain, "attacker", 0),
        // Wave 3 S4-U1: the live mission ledger (battle_sim.gd:1789-1792 sends it
        // on round_vp missions); absent = None, as `io::state_of` reads it.
        vp: plain.get("vp").map(|v| Rc::new(crate::mvcall::flat(&v))),
        vp_flavour: plain.get("vp_flavour").map(|v| Rc::new(crate::mvcall::flat(&v))),
        vp_memo: plain.get("vp_memo").map(|v| Rc::new(crate::mvcall::flat(&v))),
        cast_events: Vec::new(),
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
        caster_bearer: Vec::new(),
        caster_committed: Vec::new(),
        model_numbers: Vec::new(),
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
        second_wind_used: vec![false; n],
        surprise_attack_used: vec![false; n],
        reinforcement_used: vec![false; n],
        second_wind_start: Default::default(),
        second_wind_round: -1,
        second_wind_uses: Default::default(),
        walk_ranks: None,
        walk_start: plain.get("walk_start").map_or_else(Default::default, |v| crate::actcall::start_inches(v)),
        sidestep_budget: nml_core::state::SidestepBudget {
            round: dint(&sub_dict(plain, "sidestep_budget"), "round", 0),
            used: dint(&sub_dict(plain, "sidestep_budget"), "used", 0),
        },
        limited_used: Rc::new(vec![Vec::new(); n]),
        // Wave 3 — the Piercing-Tag ledger keys start empty/false: the Godot
        // host never writes them (the recorder stamps neither key yet).
        piercing_tag_used: vec![false; n],
        piercing_tag_markers: vec![0; n],
        piercing_tag_persistent: vec![false; n],
        piercing_spot_markers: vec![0; n],
        piercing_spot_round: vec![-1; n],
        spot_markers: vec![0; n], tag_markers: vec![0; n], spot_round: vec![-1; n], precision_used: Rc::new(vec![Vec::new(); n]),
        spells_tried: Rc::new(vec![Vec::new(); n]),
        // Precision marker trio (epoch 61): the same fresh-game shape doctrine.rs:181-183 builds.
        storm_used: Rc::new(vec![Vec::new(); n]),
        feats_used: Rc::new(vec![Vec::new(); n]),
        los_pairs,
    };
    let mut mask: Vec<u64> = Vec::with_capacity(n);
    let mut has_los = false;
    let mut dropped: Vec<String> = Vec::new();
    // The attachment keys only resolve once every unit key is known.
    let mut attached_keys: Vec<Vec<String>> = Vec::with_capacity(n);
    let mut host_keys: Vec<String> = Vec::with_capacity(n);
    let mut ledgers: Vec<Option<PlainLedger>> = Vec::with_capacity(n);
    let mut step_ledgers: Vec<Option<StepLedger>> = Vec::with_capacity(n);
    for key in roster.keys.iter() {
        let u = units
            .get(key.as_str())
            .and_then(|v| v.try_to::<VarDictionary>().ok())
            .ok_or_else(|| format!("unit {key} vanished between roster and state"))?;
        mask.push(unit_mask(|k| u.contains_key(k), rules_epoch));
        for k in DROPPED {
            if u.contains_key(k) && !dropped.iter().any(|d| d == k) {
                dropped.push(k.to_string());
            }
        }
        st.player.push(dint(&u, "player", 0));
        st.owner.push(dint(&u, "owner", *st.player.last().unwrap()));
        st.alive.push(dint(&u, "alive", 0));
        st.activated.push(dflag(&u, "activated"));
        st.shaken.push(dflag(&u, "shaken"));
        st.fatigued.push(dflag(&u, "fatigued"));
        st.in_cover.push(dflag(&u, "in_cover"));
        st.aircraft.push(dflag(&u, "aircraft"));
        st.dormant.push(dflag(&u, "dormant"));
        // The two DROPPED keys stay dropped ON THIS SEAM: the state carries the
        // fields since NML-1153 S1, but `plain_of`'s key mask (`UNIT_KEYS`) has
        // no bit for them, so reading them here would let a round trip through
        // this seam silently LOSE them again. Filled at the reader's default so
        // every per-unit vector keeps length `n`; `dropped_keys()` is still the
        // honest report. Wiring them is the S4 fixture's job, not S1's.
        st.dormant_models.push(0);
        st.dormant_wounds.push(Vec::new());
        st.casts.push(dint(&u, "casts", 0));
        st.lends.push(dint(&u, "lends", 0));
        st.morale_bonus.push(dint(&u, "morale_bonus", 0));
        st.ambush_arrived_round.push(dint(&u, "ambush_arrived_round", -1));
        st.earliest_arrival_round.push(dint(&u, "earliest_arrival_round", -1));
        st.wound_frac.push(dnum(&u, "wound_frac", 0.0));
        st.positions.push(darr(&u, "positions").iter_shared().map(|v| vec3(&v)).collect());
        st.wounds.push(darr(&u, "wounds").iter_shared().map(|v| int(&v)).collect());
        Rc::make_mut(&mut st.radii).push(darr(&u, "radii").iter_shared().map(|v| num(&v)).collect());
        Rc::make_mut(&mut st.base_turns).push(darr(&u, "base_turns").iter_shared().map(|v| num(&v)).collect());
        // Tray-exact S2: the capture writes `kits` (aligned with positions); same refusal as io.rs.
        // From epoch 75 only (`seam_reads_kits`): an older record replays without them, as it was played.
        let (kits, kit_names) = nml_core::io::carry_kits(st.kits.len(), raw_kits(&u), st.model_slots(st.kits.len()), rules_epoch);
        let auras = darr(&u, "kits").iter_shared().map(|k| { let k = k.try_to().unwrap_or_default(); [strings(&darr(&k, "auras")), strings(&darr(&k, "carries"))].concat() }).collect();
        st.bearers.push(nml_core::io::bearers_of(&kits, auras));
        let said = ddict(&u, "carried_rules").iter_shared().map(|(k, v)| (k.to_string(), int(&v))).collect();
        st.carried_rules.push(nml_core::io::carried_of(said, &st.bearers[st.bearers.len() - 1]));
        st.kits.push(Rc::new(kits));
        st.kit_names.push(Rc::new(kit_names));
        // Ruling D16: absent = never set (a command group starts with its last slot), -1 = killed.
        let bearer = match u.get("cmd_bearer").map(|v| int(&v)) {
            None => st.initial_cmd_bearer(st.cmd_bearer.len()),
            Some(b) if b < 0 => None,
            Some(b) => Some(b as usize),
        };
        st.cmd_bearer.push(bearer);
        // KIT-BEARER-NAME: absent = the Musician rides with the Banner's bearer
        st.cmd_musician.push(match u.get("cmd_musician").map(|v| int(&v)) {
            None => bearer,
            Some(b) if b < 0 => None,
            Some(b) => Some(b as usize),
        });
        st.caster_bearer.push(match u.get("caster_bearer").map(|v| int(&v)) {
            None => None,
            Some(b) if b < 0 => Some(nml_core::caster_group::CLEARED),
            Some(b) => Some(b as usize),
        });
        st.caster_committed.push(dflag(&u, "caster_committed"));
        let numbers: Vec<i64> = darr(&u, "model_numbers").iter_shared().map(|v| int(&v)).collect();
        st.model_numbers.push(if numbers.len() == st.wounds[st.wounds.len() - 1].len() { numbers } else { Vec::new() });
        for v in darr(&u, "speed_debuff").iter_shared() {
            let pair = any_array(&v);
            if let (Some(slot), Some(number)) = (pair.get(0), pair.get(1)) {
                st.mark_speed_debuff(st.wounds.len() - 1, nml_core::mods::SpeedDebuff(int(&slot) as usize, int(&number)));
            }
        }
        st.regiment.push(match (
            u.get("facing").map(|v| num(&v)),
            u.get("anchor").map(|v| vec3(&v)),
            u.get("frontage").map(|v| int(&v)),
        ) {
            (Some(facing_rad), Some(anchor), Some(frontage)) if (1..=255).contains(&frontage) => Some(nml_core::state::RegimentPose {
                facing_rad, anchor, frontage: frontage as u8,
                start_models: u.get("start_models").map_or(st.positions[st.regiment.len()].len() as u16, |v| int(&v) as u16),
            }),
            _ => None,
        });
        st.mods.push(mods_of(&ddict(&u, "mods")));
        st.mods_base.push(Rc::new(mods_of(&ddict(&u, "mods_base"))));
        attached_keys.push(strings(&darr(&u, "attached")));
        host_keys.push(dtext(&u, "attached_to"));
        // NML-1073 M2-0c/M2-0d gate reads (`AiActRecorder._stamp_gate_reads`,
        // battle_sim.gd:1402). `state_to_plain` always writes `bands`; the three
        // charge-gate reads are stamped by the recorder / by the M2-5 seam. An
        // ABSENT `bands` falls back to the PROFILE's copy of the same
        // `SoloController.sim_move_bands` call, exactly as `io::state_of` does —
        // a defaulted 6"/12" would answer for a Slow unit the profile reads as 4"/8".
        st.bands.push(match u.get("bands").and_then(|v| v.try_to::<VarDictionary>().ok()) {
            // Wave 3 S4-U3: a distinct charge reach (Rapid Charge) rides `charge`.
            Some(b) => Bands {
                advance: dnum(&b, "advance", 6.0),
                rush: dnum(&b, "rush", 12.0),
                charge: b.get("charge").map(|v| num(&v)),
            },
            None => {
                let mb = prof_table.list[roster.profile[st.bands.len()]].move_bands;
                Bands { advance: mb.advance, rush: mb.rush, ..Default::default() }
            }
        });
        // The input to `gate::melee_shroud_charge_in` takes the pair only
        // when the recorded array holds BOTH numbers; anything shorter is "absent".
        st.shroud.push(match u.get("shroud").and_then(|v| v.try_to::<VarArray>().ok()) {
            Some(a) if a.len() >= 2 => Some([num(&a.at(0)), num(&a.at(1))]),
            _ => None,
        });
        st.charge_no_difficult.push(dflag(&u, "charge_no_difficult"));
        // `SeparationChecker.DEFAULT_BASE_RADIUS_M` — the fallback
        // `BattleSim.charge_illegal_plain` (battle_sim.gd:1563) reads.
        st.charge_probe_r.push(dnum(&u, "charge_probe_r", 0.016));
        // Wave 3 S4-U2: the table's per-unit ledger (`AiActRecorder._ledger_of`,
        // stamped live by `_stamp_gate_reads`), folded after the roster resolve.
        // Whole floats go back to ints first (a save/load reads every number as
        // float); a ledger that still fails to parse is reported, not folded.
        ledgers.push(u.get("ledger").and_then(|l| {
            let parsed = serde_json::from_value::<PlainLedger>(integral(crate::mvcall::flat(&l))).ok();
            if parsed.is_none() && !dropped.iter().any(|d| d == "ledger") {
                dropped.push("ledger".to_string());
            }
            parsed
        }));
        step_ledgers.push(u.get("step_ledger").and_then(|v| v.try_to::<VarDictionary>().ok()).map(|d| StepLedger::read(&d)));
        match u.get("los").and_then(|v| v.try_to::<VarDictionary>().ok()) {
            Some(m) => {
                has_los = true;
                let mut row: HashMap<String, bool> = HashMap::with_capacity(m.len());
                for k in m.keys_array().iter_shared() {
                    let name = text(&k);
                    let val = m.get(&k).map(|v| flag(&v)).unwrap_or(true);
                    row.insert(name, val);
                }
                st.los.push(Some(Rc::new(row)));
            }
            None => st.los.push(None),
        }
    }
    // A key the roster does not carry is dropped — the original unit-group walk
    // (now `sim::in_unit_group`) puts it in its key set too, but the obstacle walk over
    // `next["units"]` can never match it. `plain_of` therefore writes back the
    // keys it could resolve; an unresolvable one does not survive the round trip.
    st.attached = Rc::new(
        attached_keys
            .iter()
            .map(|ks| ks.iter().filter_map(|k| roster.index.get(k.as_str()).copied()).collect())
            .collect(),
    );
    st.attached_to =
        Rc::new(host_keys.iter().map(|k| roster.index.get(k.as_str()).copied()).collect());
    // `io::state_of`'s own fold; `is_attached` is the unit's `attached_to` key, as there.
    for (ui, l) in ledgers.iter().enumerate() {
        if let Some(l) = l {
            let (alive, arrived) = (st.alive[ui], st.ambush_arrived_round[ui]);
            fold_ledger(&mut st, ui, l, rules_epoch, alive, !host_keys[ui].is_empty(), arrived);
        }
    }
    for (ui, sl) in step_ledgers.iter().enumerate() {
        if let Some(sl) = sl {
            sl.apply(&mut st, ui);
        }
    }
    // C-10: Second Wind's army-wide grants of the round (`SoloController._second_wind_round_uses`), the cap the core reads.
    let sw = sub_dict(plain, "second_wind");
    if !sw.is_empty() {
        if nml_core::acts::rule_on(rules_epoch, nml_core::acts::EPOCH_199_MARK_GRANTS) {
            for (player, uses) in sub_dict(&sw, "by_player").iter_shared() {
                st.set_second_wind_uses(rules_epoch, int(&player), int(&uses));
            }
        } else {
            st.set_second_wind_uses(rules_epoch, -1, dint(&sw, "uses", 0));
        }
        st.second_wind_round = dint(&sw, "round", st.second_wind_round);
    }
    if st.owner == st.player { st.owner.clear(); }
    if st.regiment.iter().all(Option::is_none) {
        st.regiment.clear();
    }
    st.outfits = nml_core::returned_gear::at_start(&st, rules_epoch);
    st.rebuild_sees();
    Ok(Captured { state: st, extras, mask, has_los, dropped })
}

/// A JSON number that is a whole float becomes an integer, recursively: the
/// ledger's integer fields refuse `1.0`, which is what a Godot float reads as.
pub(crate) fn integral(v: serde_json::Value) -> serde_json::Value {
    use serde_json::Value;
    match v {
        Value::Number(n) => match n.as_f64() {
            Some(f) if !n.is_i64() && !n.is_u64() && f.fract() == 0.0 && f.abs() < 9.0e15 => {
                Value::from(f as i64)
            }
            _ => Value::Number(n),
        },
        Value::Array(a) => Value::Array(a.into_iter().map(integral).collect()),
        Value::Object(m) => Value::Object(m.into_iter().map(|(k, e)| (k, integral(e))).collect()),
        other => other,
    }
}

// ---------------------------------------------------------------- writers ---

fn vec3_out(p: &[f64; 3]) -> VarArray {
    let mut a = VarArray::new();
    a.push(&p[0].to_variant());
    a.push(&p[1].to_variant());
    a.push(&p[2].to_variant());
    a
}

fn mods_out(m: &Mods) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("hit", m.hit);
    d.set("def", m.def);
    d.set("morale", m.morale);
    d.set("range_in", m.range_in);
    d.set("advance", m.advance);
    d.set("rush", m.rush);
    d
}

/// The inverse of `mvcall::flat` for the JSON blobs `State` keeps (`vp`,
/// `vp_flavour`, `vp_memo`): an integer stays an `int`, every other number a
/// `float`, arrays and objects recurse.
pub(crate) fn variant_of(v: &serde_json::Value) -> Variant {
    use serde_json::Value;
    match v {
        Value::Null => Variant::nil(),
        Value::Bool(b) => b.to_variant(),
        Value::Number(n) => match n.as_i64() {
            Some(i) => i.to_variant(),
            None => n.as_f64().unwrap_or(0.0).to_variant(),
        },
        Value::String(s) => GString::from(s.as_str()).to_variant(),
        Value::Array(a) => {
            let mut out = VarArray::new();
            for e in a {
                out.push(&variant_of(e));
            }
            out.to_variant()
        }
        Value::Object(m) => {
            let mut d = VarDictionary::new();
            for (k, e) in m {
                d.set(k.as_str(), &variant_of(e));
            }
            d.to_variant()
        }
    }
}

/// The inverse of `build_state` — the plain form `BattleSim.state_to_plain(state,
/// false)` would have written for this state, key set included (`mask`).
pub fn plain_of(cap: &Captured) -> VarDictionary {
    let st = &cap.state;
    let mut out = VarDictionary::new();
    if st.sidestep_budget.used > 0 {
        let mut budget = VarDictionary::new();
        budget.set("round", st.sidestep_budget.round);
        budget.set("used", st.sidestep_budget.used);
        out.set("sidestep_budget", &budget);
    }
    out.set("round", st.round);
    out.set("rounds_total", st.rounds_total);
    let mut units = VarDictionary::new();
    for i in 0..st.units() {
        let mut u = VarDictionary::new();
        let bits = cap.mask.get(i).copied().unwrap_or(0);
        let has = |k: &str| -> bool {
            UNIT_KEYS.iter().position(|x| *x == k).map(|b| bits & (1 << b) != 0).unwrap_or(false)
        };
        if has("alive") {
            u.set("alive", st.alive[i]);
        }
        if has("wounds") {
            let mut a = VarArray::new();
            for w in &st.wounds[i] {
                a.push(&w.to_variant());
            }
            u.set("wounds", &a);
        }
        if has("radii") {
            let mut a = VarArray::new();
            for r in &st.radii[i] {
                a.push(&r.to_variant());
            }
            u.set("radii", &a);
        }
        if has("base_turns") {
            let mut a = VarArray::new();
            for t in st.base_turns.get(i).map(Vec::as_slice).unwrap_or(&[]) {
                a.push(&t.to_variant());
            }
            u.set("base_turns", &a);
        }
        if has("in_cover") {
            u.set("in_cover", st.in_cover[i]);
        }
        if has("shaken") {
            u.set("shaken", st.shaken[i]);
        }
        if has("fatigued") {
            u.set("fatigued", st.fatigued[i]);
        }
        if has("activated") {
            u.set("activated", st.activated[i]);
        }
        if has("casts") {
            u.set("casts", st.casts[i]);
        }
        if has("lends") {
            u.set("lends", st.lends[i]);
        }
        if has("mods") {
            u.set("mods", &mods_out(&st.mods[i]));
        }
        if has("mods_base") {
            u.set("mods_base", &mods_out(&st.mods_base[i]));
        }
        if has("aircraft") {
            u.set("aircraft", st.aircraft[i]);
        }
        if has("ambush_arrived_round") {
            u.set("ambush_arrived_round", st.ambush_arrived_round[i]);
        }
        if has("player") {
            u.set("player", st.player[i]);
        }
        if has("owner") { u.set("owner", st.owner_of(i)); }
        if has("morale_bonus") {
            u.set("morale_bonus", st.morale_bonus[i]);
        }
        if has("dormant") {
            u.set("dormant", st.dormant[i]);
        }
        if has("earliest_arrival_round") {
            u.set("earliest_arrival_round", st.earliest_arrival_round[i]);
        }
        if has("cmd_bearer") {
            u.set("cmd_bearer", st.cmd_bearer.get(i).copied().flatten().map_or(-1, |b| b as i64));
        }
        if has("cmd_musician") {
            u.set("cmd_musician", st.cmd_musician.get(i).copied().flatten().map_or(-1, |b| b as i64));
        }
        if let Some(b) = st.caster_bearer.get(i).copied().flatten() {
            u.set("caster_bearer", if b == nml_core::caster_group::CLEARED { -1 } else { b as i64 });
        }
        if st.caster_committed.get(i).copied().unwrap_or(false) {
            u.set("caster_committed", true);
        }
        if let Some(numbers) = st.model_numbers.get(i).filter(|n| !n.is_empty()) {
            let mut a = VarArray::new();
            for n in numbers {
                a.push(*n);
            }
            u.set("model_numbers", &a);
        }
        if let Some(picks) = st.speed_debuff.get(i).filter(|p| !p.is_empty()) {
            u.set("speed_debuff", &variant_of(&serde_json::json!(picks)));
        }
        if let Some(c) = st.carried_rules.get(i).filter(|c| !c.is_empty()) {
            let mut d = VarDictionary::new();
            for (rule, n) in c.iter() {
                d.set(rule.as_str(), *n);
            }
            u.set("carried_rules", &d);
        }
        if let Some(p) = st.regiment.get(i).copied().flatten() {
            u.set("facing", p.facing_rad);
            u.set("anchor", &vec3_out(&p.anchor));
            u.set("frontage", p.frontage);
            u.set("start_models", p.start_models);
        }
        if has("kits") {
            let mut a = VarArray::new();
            for (slot, (w, e, m)) in nml_core::io::kits_back(&st.kits[i], &st.kit_names[i]).into_iter().enumerate() {
                let mut k = VarDictionary::new();
                let mut ws = VarArray::new();
                for n in &w {
                    ws.push(&GString::from(n.as_str()).to_variant());
                }
                k.set("weapons", &ws);
                k.set("equipment", e as i64);
                k.set("wounds_max", m);
                for (key, names) in [("auras", nml_core::io::auras_at(st, i, slot)), ("carries", nml_core::io::carries_at(st, i, slot))] {
                    if !names.is_empty() {
                        k.set(key, &names.iter().map(|n| n.to_variant()).collect::<VarArray>());
                    }
                }
                a.push(&k.to_variant());
            }
            u.set("kits", &a);
        }
        if has("attached") {
            let mut a = VarArray::new();
            for &h in &st.attached[i] {
                a.push(&GString::from(st.key(h)).to_variant());
            }
            u.set("attached", &a);
        }
        if has("attached_to") {
            let host = st.attached_to[i].map(|h| st.key(h)).unwrap_or("");
            u.set("attached_to", &GString::from(host));
        }
        if has("bands") {
            let b = &st.bands[i];
            let mut d = VarDictionary::new();
            d.set("advance", b.advance);
            d.set("rush", b.rush);
            if let Some(c) = b.charge {
                d.set("charge", c);
            }
            u.set("bands", &d);
        }
        // `sim::apply_expected_wounds` CREATES the key on
        // the target the first time a volley lands, so a state that had none can
        // grow one; a zero carry it also writes is indistinguishable from "never
        // touched" here and stays absent (the checker reports that separately).
        if has("wound_frac") || st.wound_frac[i] != 0.0 {
            u.set("wound_frac", st.wound_frac[i]);
        }
        let mut pos = VarArray::new();
        for p in &st.positions[i] {
            pos.push(&vec3_out(p).to_variant());
        }
        u.set("positions", &pos);
        if let Some(row) = &st.los[i] {
            let mut m = VarDictionary::new();
            for (k, v) in row.iter() {
                m.set(k.as_str(), *v);
            }
            u.set("los", &m);
        }
        units.set(st.key(i), &u);
    }
    out.set("units", &units);
    out.set("scoring", &*st.scoring);
    let mut objs = VarArray::new();
    for o in &st.objectives {
        let mut od = VarDictionary::new();
        od.set("pos", &vec3_out(&o.pos));
        od.set("owner", o.owner);
        objs.push(&od.to_variant());
    }
    out.set("objectives", &objs);
    for k in EXTRA_KEYS {
        if let Some(v) = cap.extras.get(k) {
            out.set(k, &v);
        }
    }
    for (k, v) in [("vp", &st.vp), ("vp_flavour", &st.vp_flavour), ("vp_memo", &st.vp_memo)] {
        if let Some(v) = v {
            out.set(k, &variant_of(v));
        }
    }
    if st.attacker != 0 {
        out.set("attacker", st.attacker);
    }
    if let Some(m) = &st.los_pairs {
        // Written back KEY-SORTED, the one order `state_to_plain` produces and
        // the reader above expects — the state carries it in ROSTER order.
        let n = st.units();
        let pos = los_positions(&st.roster.keys);
        let mut at = vec![0usize; n];
        for (i, &row) in pos.iter().enumerate() {
            at[row] = i;
        }
        let mut rows = VarArray::new();
        for &i in &at {
            let mut s = String::with_capacity(n);
            for &j in &at {
                s.push(if m[i * n + j] { '1' } else { '0' });
            }
            rows.push(&GString::from(s.as_str()).to_variant());
        }
        out.set("los_pairs", &rows);
    }
    out
}

// -------------------------------------------------- the M2-5 game header ---

/// `AiActRecorder._header_line`'s `"profiles"` (act_recorder.gd:120-126) — the
/// per-unit STATIC table, written ONCE per game and keyed by the unit key. The
/// insertion order of the Godot dictionary is the capture order the recorder
/// walked, so the profile INDEX of a unit is its position here.
pub fn profiles_of_header(d: &VarDictionary) -> Profiles {
    let mut profiles = Profiles::default();
    for k in d.keys_array().iter_shared() {
        let key = text(&k);
        let pd = d.get(&k).and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default();
        profiles.index.insert(key, profiles.list.len());
        profiles.list.push(profile_of(&pd));
    }
    profiles
}

/// `io::roster_of` for the live seam: the roster is the STATE's key order, each
/// unit pointing at the HEADER's profile of the same key. A key with no profile
/// is a header that does not belong to this game, and is refused rather than
/// defaulted.
pub fn roster_of_keys(keys: &[String], profiles: &Profiles) -> Result<Roster, String> {
    let mut roster = Roster::default();
    for k in keys {
        let pi = *profiles
            .index
            .get(k.as_str())
            .ok_or_else(|| format!("no profile for unit key {k} — stale game header"))?;
        roster.index.insert(k.clone(), roster.keys.len());
        roster.profile.push(pi);
        roster.keys.push(k.clone());
    }
    Ok(roster)
}

/// A unit that joins the game AFTER its header was sent (a Spawn or Split unit, a Reinforcement copy, a Last Stand
/// recycle copy) has no profile there. The header's table with every key of `extra` it lacks appended, in `extra`'s
/// order: the profile index of every unit already in the header stays what it was. `None` when nothing is new.
pub fn profiles_joined(base: &Profiles, extra: Profiles) -> Option<Profiles> {
    let mut order: Vec<(usize, String)> = extra.index.into_iter().map(|(k, i)| (i, k)).collect();
    order.sort();
    let mut extra_list: Vec<Option<Profile>> = extra.list.into_iter().map(Some).collect();
    let mut out = Profiles { list: base.list.clone(), index: base.index.clone() };
    for (i, key) in order {
        if out.index.contains_key(&key) {
            continue;
        }
        let Some(p) = extra_list.get_mut(i).and_then(Option::take) else { continue };
        out.index.insert(key, out.list.len());
        out.list.push(p);
    }
    (out.list.len() > base.list.len()).then_some(out)
}

/// `AiActRecorder._terrain_line` (act_recorder.gd:136-154) read off a Variant.
pub fn terrain_of(d: &VarDictionary) -> PlainTerrain {
    let cells: Vec<[f64; 3]> = darr(d, "cells")
        .iter_shared()
        .map(|v| {
            let a = any_array(&v);
            let mut out = [0.0f64; 3];
            for (i, slot) in out.iter_mut().enumerate() {
                if i < a.len() {
                    *slot = num(&a.at(i));
                }
            }
            out
        })
        .collect();
    let pair = |a: &VarArray| -> [f64; 2] {
        [
            if a.is_empty() { 0.0 } else { num(&a.at(0)) },
            if a.len() < 2 { 0.0 } else { num(&a.at(1)) },
        ]
    };
    let sandbox: Vec<Obb> = darr(d, "sandbox")
        .iter_shared()
        .filter_map(|v| v.try_to::<VarDictionary>().ok())
        .map(|s| Obb {
            c: pair(&darr(&s, "c")),
            he: pair(&darr(&s, "he")),
            yaw: dnum(&s, "yaw", 0.0),
            kind: dint(&s, "type", 0) as i32,
            slabs: darr(&s, "slabs")
                .iter_shared()
                .filter_map(|v| v.try_to::<VarDictionary>().ok())
                .map(|b| Slab { c: pair(&darr(&b, "c")), he: pair(&darr(&b, "he")), yaw: dnum(&b, "yaw", 0.0),
                    y0: dnum(&b, "y0", 0.0), y1: dnum(&b, "y1", 0.0) })
                .collect(),
        })
        .collect();
    // NML-1073 M5 D5-2a — the overlay's wall segments, world metres.
    let walls: Vec<[[f64; 2]; 2]> = darr(d, "walls")
        .iter_shared()
        .map(|v| {
            let a = any_array(&v);
            [
                if a.is_empty() { [0.0; 2] } else { pair(&any_array(&a.at(0))) },
                if a.len() < 2 { [0.0; 2] } else { pair(&any_array(&a.at(1))) },
            ]
        })
        .collect();
    let cp = ddict(d, "cell_params");
    PlainTerrain {
        cells,
        sandbox,
        // NML-1163 — the BANK's drawing list is a self-play seam
        // (`selfplay.load_board`); the live overlay hands its shapes as
        // `sandbox`, so nothing here reads a `pieces` key.
        pieces: Vec::new(),
        // F-CONT (rules 3.6) — `AiActRecorder._container_boxes`; no key = no boxes (a header below `EPOCH_73_V36`).
        containers: darr(d, "containers")
            .iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok())
            .map(|b| ContainerObb { c: pair(&darr(&b, "c")), he: pair(&darr(&b, "he")), yaw: dnum(&b, "yaw", 0.0) })
            .collect(),
        walls,
        // Heightfield plan step 1 - the generated tier board; no key = none (every header the table writes today).
        tiers: tiers_of(d),
        // L-RF1 - the solid tier cells (intact houses); no key = none.
        solid_cells: darr(d, "solid_cells").iter_shared().map(|v| int(&v).clamp(0, i64::from(u16::MAX)) as u16).collect(),
        cell_params: CellParams {
            table_size_feet: pair(&darr(&cp, "table_size_feet")),
            grid_rotation_degrees: dnum(&cp, "grid_rotation_degrees", 0.0),
            grid_size_inches: dnum(&cp, "grid_size_inches", 3.0),
            inches_to_meters: dnum(&cp, "inches_to_meters", 0.0254),
        },
    }
}

/// The terrain object's optional `tiers` key (`TierGrid`): absent or not a dictionary = `None`.
fn tiers_of(d: &VarDictionary) -> Option<TierGrid> {
    let t = d.get("tiers")?.try_to::<VarDictionary>().ok()?;
    let idx = |v: i64| v.clamp(0, i64::from(u16::MAX)) as u16;
    let pairs = |k: &str| -> Vec<[u16; 2]> {
        darr(&t, k)
            .iter_shared()
            .map(|v| {
                let a = any_array(&v);
                let at = |i: usize| if i < a.len() { idx(int(&a.at(i))) } else { 0 };
                [at(0), at(1)]
            })
            .collect()
    };
    Some(TierGrid {
        nx: idx(dint(&t, "nx", 0)),
        nz: idx(dint(&t, "nz", 0)),
        cell_in: dnum(&t, "cell_in", 3.0),
        level_in: darr(&t, "level_in").iter_shared().map(|v| num(&v)).collect(),
        ladders: pairs("ladders"),
        stairs: pairs("stairs"),
    })
}

/// `AiActRecorder._header_line`'s `"knobs"` (act_recorder.gd:126-133). Every
/// default is the one `acts::Knobs::default()` carries, so an absent key answers
/// what a corpus without that knob answers.
pub fn knobs_of(d: &VarDictionary) -> Knobs {
    let dflt = Knobs::default();
    for (name, _) in nml_core::RETIRED_KNOBS {
        if let Some(v) = d.get(*name) {
            godot_print!("[knobs] retired knob {name}={v} ignored (the core no longer has it)");
        }
    }
    Knobs {
        top_k: dint(d, "top_k", dflt.top_k),
        playout_margin: dnum(d, "playout_margin", dflt.playout_margin),
        playout_rich: d.get("playout_rich").map(|v| flag(&v)).unwrap_or(dflt.playout_rich),
        seam_cast: dflag(d, "seam_cast"),
        seam_spacing: dflag(d, "seam_spacing"),
        // NML-1073 M4-7. No recorder writes this key yet (ai_planner.gd:607
        // stamps only spacing and cast); `NmlCore::plan_inner` ORs the
        // NML_SIM_PATH environment on top, so the seam is reachable from a
        // shipped build without a GDScript change.
        seam_path: dflag(d, "seam_path"),
        // NML-1157. No recorder writes the key yet, so an absent one answers
        // `Knobs::default()` — OFF, which is what every corpus carries.
        hero_last: dflag(d, "hero_last"),
        cast_fold: dflag(d, "cast_fold"),
        // NML-1073 M3-5. The GDScript seam runs INSIDE the game, whose
        // SoloController always wires `state["charge_illegal"]` — so the gate
        // is on, which is also `Knobs::default()`. The knob exists for the
        // Godot-free harness, whose GDScript twin (tools/core_selfplay.gd)
        // wires no gate; a header that carries the key is honoured either way.
        charge_gate: d.get("charge_gate").map(|v| flag(&v)).unwrap_or(dflt.charge_gate),
        // NML-1160. No recorder writes this key: an ARENA state already carries
        // the per-unit `los` rows `BattleSim.capture` fills, and stamps no
        // `los_pairs` at all — the knob exists for the Godot-free trainer,
        // whose twin (tools/core_selfplay.gd) is the other way round.
        los_model: dflag(d, "los_model"),
        // NML-1073 M5 D1-B4b/BUG-3. The recorder NOW writes this key
        // (act_recorder.gd `_header_line`, from `BattleSim.hero_fold_enabled()`),
        // so an in-game seam under the `hero_fold` knob folds the joined hero
        // exactly as the GDScript pool does. Absent (every corpus recorded
        // before the knob) it is `Knobs::default()` = OFF, so no recorded
        // rollout moves.
        hero_attach: d.get("hero_attach").map(|v| flag(&v)).unwrap_or(dflt.hero_attach),
        // NML-1073 M5 D5-1. No recorder writes this key: the SHIPPED table is
        // where the rule comes from, so the in-game seam must never turn it on
        // — a `BattleSim` that refused a landed charge would move every
        // recorded rollout. Absent = `Knobs::default()` = OFF, and honoured if
        // a header ever does carry it.
        charge_landing: d.get("charge_landing").map(|v| flag(&v)).unwrap_or(dflt.charge_landing),
        // NML-1073 M5 D6a-B4. A header key, like every seam above: `"model"`
        // gives the tray volley the table's own per-model, per-weapon die
        // count. Anything else — including the absent key of every corpus
        // recorded before it — is `Sighting::Unit`, today's behaviour.
        sighting: match d.get("sighting").map(|v| v.to_string()).as_deref() {
            Some("model") => Sighting::Model,
            _ => dflt.sighting,
        },
        movement: d.get("movement").map(|v| flag(&v)).unwrap_or(dflt.movement),
        // NML-1152 S3. The RED half of `movement`, header-only like its parent;
        // absent (every corpus) = `Knobs::default()` = OFF, so the non-charge arm
        // follows `movement` unless a gate writes this key.
        move_rigid: d.get("move_rigid").map(|v| flag(&v)).unwrap_or(dflt.move_rigid),
        // NML-1073 M5 D1-B8. Not a seam: the p.12 test belongs to `dice="table"`
        // and defaults ON. Absent (every corpus) = `Knobs::default()` = true, and
        // a gate that writes `false` gets the RED reading.
        dangerous: d.get("dangerous").map(|v| flag(&v)).unwrap_or(dflt.dangerous),
        // NML-1073 M5 D5-4. The engage test's hero fold rides `hero_attach`,
        // and the recorder writes this key (act_recorder.gd `_header_line`,
        // from `BattleSim.hero_fold_enabled()`) — so a live header always says.
        // Absent = a corpus recorded BEFORE the fold existed = `Knobs::default()`
        // = OFF, the reading `BattleSim.engage_fold_vintage` and the Python
        // gates' `vintage_knobs()` always had; a gate that writes `false` gets
        // the RED.
        engage_fold: d.get("engage_fold").map(|v| flag(&v)).unwrap_or(dflt.engage_fold),
        // DEFECT_LEDGER #12: a NEW rule, like `engage_fold` above. Absent =
        // `Knobs::default()` = OFF, so a corpus recorded before it is untouched.
        dangerous_end_morale: d.get("dangerous_end_morale").map(|v| flag(&v))
            .unwrap_or(dflt.dangerous_end_morale),
        dangerous_replay: dflt.dangerous_replay, // G4R5 R1: replay gates only, never read from the game's dictionary
        // NML-1134. The recorder writes this key (act_recorder.gd `_header_line`,
        // from `BattleSim.RULE_VOCAB_VERSION`); absent = `Knobs::default()` = the
        // pre-stamp version 2. INERT for the in-game seam — nothing in
        // nml-core-godot builds encoder rows — and carried so a header round-trips.
        rule_vocab_version: dint(d, "rule_vocab_version", dflt.rule_vocab_version),
        // W2 S0. Header-only, like `sighting`: no recorder writes this key yet,
        // so an absent one is `Knobs::default()` = `MeleeReach::All`.
        melee_reach: match d.get("melee_reach").map(|v| v.to_string()).as_deref() {
            Some("table") => MeleeReach::Table,
            _ => dflt.melee_reach,
        },
        // GF v3.5.1 p.9 "Consolidation Moves". No recorder writes this key
        // yet, so an absent one answers `Knobs::default()` = OFF, the melee
        // every recorded corpus resolves without a post-melee move.
        consolidate: dflag(d, "consolidate"),
        // Rung I (DEFECT_LEDGER row 31). No recorder writes this key yet, so
        // an absent one answers `Knobs::default()` = OFF: the in-game AI
        // search's dice-tray resolver stays blind to `cond_ap` until
        // `act_recorder.gd` is taught to stamp it, matching every seam above.
        cond_ap_dice: dflag(d, "cond_ap_dice"),
        // PR #582 shipped this bonus with no legacy gate. No recorder writes
        // this key yet, so an absent one answers `Knobs::default()` = OFF:
        // the in-game AI search's charge-band computation stays blind to
        // Versatile Reach until `act_recorder.gd` is taught to stamp it,
        // matching every seam above.
        versatile_reach: dflag(d, "versatile_reach"),
        // The CLASS FIX (external review 03.09. item 3 / F9). No recorder
        // writes this key yet, so an absent one answers `Knobs::default()` =
        // 0, the same Gen-0/Gen-1 rule set the in-game AI search has always
        // read — `act_recorder.gd` would need to stamp it for this to move.
        rules_epoch: dint(d, "rules_epoch", dflt.rules_epoch as i64) as u32,
        // The replay-aware half of `EPOCH_19_MOVE_GRANTS_FOLD` (`Knobs::
        // bands_prefolded`). The knob itself is never written: the live header
        // (`AiActRecorder._header_line`) carries `books`, and `set_game_header`
        // stamps the flag from that, the rule `acts::header_of` applies.
        bands_prefolded: dflag(d, "bands_prefolded"),
        pool_wall_ms: dint(d, "pool_wall_ms", dflt.pool_wall_ms),
        deadline_us: dint(d, "deadline_us", dflt.deadline_us),
        legal_roots: dflag(d, "legal_roots"),
        // Stage-0 amendment A3, a lab knob: absent (every shipped header) = OFF.
        deadline_after_preselect: d
            .get("deadline_after_preselect")
            .map(|v| flag(&v))
            .unwrap_or(dflt.deadline_after_preselect),
        // grid-search step 9 — the grid-widening knobs. Header/lab only, default
        // OFF; nothing reads them yet (step 9b), so an absent key is
        // `Knobs::default()` = off and every pick stays byte-identical.
    }
}

/// One menu candidate as the GDScript builds it (`AiPlanner.candidates`
/// ai_planner.gd:951-985): the OPTIONAL keys exist only when they carry
/// something, because `_solve_planner` (solo_controller.gd:3423-3428) and
/// `_describe` (:930-941) branch on `has()`, not on the value.
pub fn candidate_out(c: &nml_core::Candidate) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("unit", &GString::from(c.unit.as_str()));
    d.set("kind", c.kind);
    if let Some(p) = c.dest {
        d.set("dest", &vec3_out(&p));
    }
    if let Some(s) = &c.shoot {
        d.set("shoot", &GString::from(s.as_str()));
    }
    if let Some(s) = &c.charge {
        d.set("charge", &GString::from(s.as_str()));
    }
    if c.patient {
        d.set("patient", true);
    }
    if let Some(w) = &c.wave {
        d.set("wave", &GString::from(w.as_str()));
    }
    d
}

/// `plain_of` for a state the caller did not capture — the winning rollout's
/// LEAF. It has the same roster and the same per-unit key set as the root it
/// grew from (a rollout only ever writes values), so the root's mask and its
/// verbatim state-level blobs are the right ones to write it back with.
pub fn plain_of_derived(state: &State, root: &Captured) -> VarDictionary {
    plain_of(&Captured {
        state: state.clone(),
        extras: root.extras.clone(),
        mask: root.mask.clone(),
        has_los: root.has_los,
        dropped: Vec::new(),
    })
}

#[cfg(test)]
mod tests {
    use nml_core::acts::{read_act_header, EPOCH_74_CLIMB_COST, EPOCH_75_TABLE_FIXES};
    use nml_core::io::{carry_kits, kits_back, seam_reads_kits, RawKit};
    use nml_core::state::{ProfileCache, State};

    const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{"p1_0_a":{"unit_id":"p1_0_a","name":"A",
      "quality":4,"defense":3,"tough":1,"wounds_max":[1,1,1],"model_count":3,"caster_value":0,"base_radius":0.016,
      "game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],
      "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
    const PLAIN: &str = r#"{"round":1,"rounds_total":4,"scoring":"end","units":{"p1_0_a":{"player":1,"alive":3,
      "wounds":[1,1,1],"radii":[0.016,0.016,0.016],"positions":[[0.0,0.0,0.0],[0.05,0.0,0.0],[0.5,0.0,0.0]]}}}"#;

    /// Slot 0 carries the rare Sniper and two equipment items (the unit's most valuable model).
    fn raw() -> Vec<RawKit> {
        (0..3u16)
            .map(|i| (vec!["Rifle".to_string(), if i == 0 { "Sniper" } else { "Rifle" }.to_string()], if i == 0 { 2 } else { 0 }, 1))
            .collect()
    }

    fn state_with_kits(rules_epoch: u32) -> State {
        let mut cache = ProfileCache::new(read_act_header(HEADER).unwrap().profiles);
        let mut st = nml_core::io::state_from_json(PLAIN, &mut cache, &mut None).unwrap();
        let (kits, names) = carry_kits(0, raw(), 3, rules_epoch);
        st.kits[0] = std::rc::Rc::new(kits);
        st.kit_names[0] = std::rc::Rc::new(names);
        st
    }

    /// The seam's kits (as the table writes them) reach the core: names interned, written
    /// back unchanged, and `casualty_order` is `Some` (red on main: the seam pushed none).
    #[test]
    fn the_seams_kits_reach_the_core_from_epoch_75() {
        assert!(seam_reads_kits(EPOCH_75_TABLE_FIXES));
        let (kits, names) = carry_kits(0, raw(), 3, EPOCH_75_TABLE_FIXES);
        assert_eq!(kits_back(&kits, &names), raw());
        let st = state_with_kits(EPOCH_75_TABLE_FIXES);
        assert!(nml_core::casualty::casualty_order(&st, 0).is_some());
        // The most valuable model (slot 0) soaks last: one wound lands on the far, plain slot 2.
        let mut st = st;
        nml_core::sim::land_wounds_with(&mut st, 0, 1, true, EPOCH_75_TABLE_FIXES);
        assert_eq!(st.positions[0], vec![[0.0, 0.0, 0.0], [0.05, 0.0, 0.0]]);
    }

    /// A record stamped 74 replays as it was played: no kits through the seam, casualties in slot order,
    /// and no `kits` key written back (the mask gate is the same `seam_reads_kits`). Epoch 0 = no header.
    #[test]
    fn the_seams_kits_are_not_carried_at_epoch_74() {
        assert!(!seam_reads_kits(EPOCH_74_CLIMB_COST) && !seam_reads_kits(0));
        let (kits, names) = carry_kits(0, raw(), 3, EPOCH_74_CLIMB_COST);
        assert!(kits.is_empty() && names.is_empty());
        let mut st = state_with_kits(EPOCH_74_CLIMB_COST);
        assert!(nml_core::casualty::casualty_order(&st, 0).is_none());
        nml_core::sim::land_wounds_with(&mut st, 0, 1, true, EPOCH_74_CLIMB_COST);
        assert_eq!(st.positions[0], vec![[0.05, 0.0, 0.0], [0.5, 0.0, 0.0]]);
    }

    /// C-10: a step ledger writes the nine table latches onto its unit and no other; an unsent one is the fresh-game default.
    /// RED: drop a line from `apply` -> that field stays at the default.
    #[test]
    fn a_step_ledger_lands_on_its_unit_only() {
        let mut st = state_with_kits(EPOCH_75_TABLE_FIXES);
        let before = st.clone();
        let sl = super::StepLedger {
            versatile_pick_round: 3, versatile_pick_mode: 2, reckless_rolled_round: 4, reckless_ap_round: 5, reckless_backfire_round: 6,
            retreating_strike_round: 7, mind_control_moved_round: 8, growth_strike_round: 9, piercing_spot_round: 10,
            act_moved_round: 11,
        };
        sl.apply(&mut st, 0);
        let got = (st.versatile_pick_round[0], st.versatile_pick_mode[0], st.reckless_rolled_round[0], st.reckless_ap_round[0],
            st.reckless_backfire_round[0], st.retreating_strike_round[0], st.mind_control_moved_round[0], st.growth_strike_round[0],
            st.piercing_spot_round[0]);
        assert_eq!(got, (3, 2, 4, 5, 6, 7, 8, 9, 10));
        assert_eq!(st.act_moved_round[0], 11, "R2: the own-activation move stamp lands too");
        // The all-default ledger is what a fresh capture already holds: applying it changes nothing.
        let mut fresh = before.clone();
        super::StepLedger { versatile_pick_round: -1, versatile_pick_mode: 0, reckless_rolled_round: -1, reckless_ap_round: -1,
            reckless_backfire_round: -1, retreating_strike_round: -1, mind_control_moved_round: -1, growth_strike_round: -1,
            piercing_spot_round: -1, act_moved_round: -1 }.apply(&mut fresh, 0);
        assert_eq!(fresh.versatile_pick_round, before.versatile_pick_round);
        assert_eq!(fresh.reckless_rolled_round, before.reckless_rolled_round);
        assert_eq!(fresh.piercing_spot_round, before.piercing_spot_round);
    }

    /// The capture mask carries the `kits` bit (bit 20) from epoch 75 and not below it; no other bit moves.
    #[test]
    fn the_capture_mask_has_the_kits_bit_from_epoch_75_only() {
        let all = u64::MAX >> (64 - super::UNIT_KEYS.len() as u32);
        let kits_bit = 1u64 << 20;
        assert_eq!(super::UNIT_KEYS[20], "kits");
        assert_eq!(super::unit_mask(|_| true, EPOCH_75_TABLE_FIXES), all);
        assert_eq!(super::unit_mask(|_| true, EPOCH_74_CLIMB_COST), all & !kits_bit);
        assert_eq!(super::unit_mask(|k| k == "kits", EPOCH_74_CLIMB_COST), 0);
    }

    /// A kits list that does not cover the models is refused; an absent one stays empty (old corpora).
    #[test]
    fn a_misaligned_or_absent_kits_list_carries_none() {
        let two = vec![(vec!["Rifle".to_string()], 0, 1); 2];
        assert!(carry_kits(0, two, 3, EPOCH_75_TABLE_FIXES).0.is_empty());
        assert!(carry_kits(0, Vec::new(), 3, EPOCH_75_TABLE_FIXES).0.is_empty());
    }
}

#[cfg(test)]
mod joined_unit_tests {
    use super::*;

    fn table(keys: &[&str]) -> Profiles {
        let mut p = Profiles::default();
        for k in keys {
            let prof: Profile = serde_json::from_value(serde_json::json!({"unit_id": k, "name": k, "quality": 4,
                "defense": 4, "tough": 1, "wounds_max": [1], "model_count": 1, "weapons": []})).unwrap();
            p.index.insert(k.to_string(), p.list.len());
            p.list.push(prof);
        }
        p
    }

    fn keys(ks: &[&str]) -> Vec<String> {
        ks.iter().map(|k| k.to_string()).collect()
    }

    /// RED before `profiles_joined`: a unit added after the header is refused as a stale header for the rest of the game.
    #[test]
    fn a_unit_that_joins_after_the_header_gets_a_profile_and_the_old_indices_stay() {
        let header = table(&["a", "b"]);
        let after = keys(&["a", "b", "spawned"]);
        assert!(roster_of_keys(&after, &header).unwrap_err().contains("stale game header"), "the gap this closes");
        let joined = profiles_joined(&header, table(&["b", "spawned"])).expect("one unit is new");
        assert_eq!(joined.list.len(), 3);
        assert_eq!((joined.index["a"], joined.index["b"], joined.index["spawned"]), (0, 1, 2), "old indices stay");
        assert_eq!(joined.list[2].unit_id, "spawned");
        let roster = roster_of_keys(&after, &joined).unwrap();
        assert_eq!(roster.profile, vec![0, 1, 2]);
    }

    #[test]
    fn nothing_new_changes_nothing() {
        assert!(profiles_joined(&table(&["a", "b"]), table(&["b"])).is_none());
        assert!(profiles_joined(&table(&["a"]), Profiles::default()).is_none());
    }
}

#[cfg(test)]
mod cmd_bearer_tests {
    use super::*;

    /// Ruling D16: the command-group bearer rides the capture mask as its own key (bit 21, after `kits`), at every epoch.
    #[test]
    fn the_capture_mask_carries_cmd_bearer_as_its_own_bit() {
        assert_eq!(UNIT_KEYS[21], "cmd_bearer");
        assert_eq!(unit_mask(|k| k == "cmd_bearer", 0), 1u64 << 21);
        assert_eq!(unit_mask(|k| k != "cmd_bearer", 0) & (1u64 << 21), 0, "absent key, absent bit");
        assert_eq!(UNIT_KEYS[22], "cmd_musician", "KIT-BEARER-NAME: appended after cmd_bearer, no bit moves");
        assert_eq!((UNIT_KEYS[7], UNIT_KEYS[26], UNIT_KEYS[27]), ("casts", "start_models", "lends"), "the second pool is appended");
        assert_eq!(unit_mask(|k| k == "cmd_musician", 0), 1u64 << 22);
        assert_eq!((UNIT_KEYS[32], unit_mask(|k| k == "owner", 0), unit_mask(|k| k != "owner", 0) & (1u64 << 32)), ("owner", 1u64 << 32, 0));
    }

    #[test]
    fn the_caster_and_model_number_keys_take_the_last_three_bits() {
        assert_eq!(&UNIT_KEYS[29..32], ["caster_bearer", "caster_committed", "model_numbers"]);
        assert_eq!(unit_mask(|k| k == "caster_bearer", 0), 1u64 << 29);
        assert_eq!(unit_mask(|k| k == "caster_committed", 0), 1u64 << 30);
        assert_eq!(unit_mask(|k| k == "model_numbers", 0), 1u64 << 31);
    }
}
