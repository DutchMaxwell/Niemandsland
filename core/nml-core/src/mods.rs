//! The LIVE modifier ledger — `main._solo_spell_mods` (main.gd:370) as a
//! per-unit record list on `State`, and the role/scope reads that spend it.
//!
//! WHY NOT `State.mods`: that field is the f64 EV stamp of
//! `BattleSim._apply_cast_effect` (battle_sim.gd:1309-1323). The table's own
//! imagination writes it and reads it nowhere — battle_sim.gd:1529 says so
//! ("not wired to a consumer yet") — so the twin must stay blind there or it
//! stops mirroring. This ledger is the DICE path's own bookkeeping, the one
//! the table actually reads back at a roll (`mods::sum` for the unit's own
//! hit modifier and the modifier against the target, the casting sum and
//! the morale sum), and it is written and read on the TRAY path only.

use std::rc::Rc;

use crate::acts::{rule_on, EPOCH_11_SOLO_GRANT_READS, EPOCH_27_TERRAIN_DEBUFF};
use crate::rules::{base_rule_is, base_rule_name};
use crate::state::State;

/// One `_solo_record_spell_mod` record (main.gd:3649-3670), reduced to the
/// fields this core has a consumer for. `range_in` / `advance_in` / `rush_in`
/// are deliberately ABSENT — and `advance_in`/`rush_in` must STAY absent: the
/// table's own move knob (`advance_in`/`rush_in`, main.gd:16980) rides the
/// recorded bands themselves (battle_sim.gd:1707 -> SoloController.sim_move_
/// bands -> move_bands_for_props), so a table-loaded row arrives with its
/// inches already folded into `State.bands`. The core's own move delta
/// (`move_mod` below) is written ONLY on rows this core recorded during its
/// own playout, which is what keeps a replay from double-counting. A field
/// nothing reads is the very gap block B2b exists to close. `def_mod` /
/// `defense_mod` / `ap_mod` are carried since seam 4 step 1 (epoch 7) — the
/// RECORD shape only; their READS are step 2 (PR 2), so nothing here folds
/// them yet.
#[derive(Debug, PartialEq, Clone)]
pub struct LiveMod {
    pub hit_mod: i64,
    pub casting_mod: i64,
    pub morale_mod: i64,
    /// `ap_mod` — the attacker-side AP knob (Piercing Debuff, gf).
    pub ap_mod: i64,
    /// `def_mod` — Defense Buff's flat Defense shift (aof human_empire).
    pub def_mod: i64,
    /// `defense_mod` — Defense Debuff's flat Defense shift (aof/gf ratmen).
    pub defense_mod: i64,
    /// `move_mod` — Great Musician's `+1"` on move actions. NON-ZERO ONLY on
    /// a row THIS core recorded (`sim::record_buff`): `io::PlainBuff`
    /// deliberately leaves the table's `advance_in`/`rush_in` unparsed,
    /// because the recorded `State.bands` already carry them
    /// (battle_sim.gd:1707 -> SoloController.sim_move_bands ->
    /// move_bands_for_props). Parsing them here would double-count every
    /// replay.
    pub move_mod: i64,
    /// `range_in` — CC-8b: shooting range modifier (`Battle Rune` +6",
    /// `AiSpell.mods_for(..., "range", false)`), read by `sim::granted_reach`
    /// and spent by shooting exchanges (`Role::Range`).
    pub range_in: i64,
    /// `grants_rule` — the rule name the record hands the WHOLE joined chain
    /// (`_solo_apply_grant` main.gd:3730), "" for a plain modifier.
    pub grants_rule: Rc<str>,
    /// `effect.scope` — "" / "melee" / "shooting" / "charging", the GDScript's
    /// own strings (`AiSpell.mods_for` ai_spell.gd:390-394).
    pub scope: Rc<str>,
    /// `beneficiary == "attackers"` — the modifier belongs to whoever attacks
    /// the bearer, and never joins the bearer's own net (main.gd:3652).
    pub attackers: bool,
    /// Picked for this one model (`EPOCH_199_MARK_GRANTS`): no other model of its chain reads or spends it.
    pub model: bool,
    /// `duration == "once"` — spent by the first exchange that could have used
    /// it (`_solo_consume_once_mods` main.gd:3823).
    pub once: bool,
    /// `duration == "game"` — persists for the whole game (Precision Target),
    /// never expires at the round change.
    pub game: bool,
    /// Source name from the record's `spell` key. The save log uses it to
    /// identify each Defense modifier, e.g. Shroud Field (+1 to Defense rolls,
    /// GF Goblin Reclaimers v3.6.1). The Defense calculation reads the numeric
    /// fields. The parameter census excludes this label.
    /// SEAM 4 step 2 uses this name only for attribution in the Defense path. No Defense calculation consumes it.
    pub name: Rc<str>,
}

// GF Dwarf Guilds and AoF Dwarves 3.6.1, Speed Debuff. Inches on the next move of a lone model.
pub(crate) const SPEED_DEBUFF: &str = "Speed Debuff";
pub(crate) const SPEED_DEBUFF_ADVANCE_IN: i64 = -2;
pub(crate) const SPEED_DEBUFF_RUSH_IN: i64 = -4;

/// Current live slot and persistent model number within this member.
#[derive(Clone, Copy, Debug, serde::Serialize, serde::Deserialize, PartialEq, Eq)]
pub struct SpeedDebuff(pub usize, pub i64);

impl State {
    // When the table supplied no numbers, freeze the initial slot order before a casualty changes it.
    pub(crate) fn keep_model_numbers(&mut self, u: usize, count: usize) {
        if !rule_on(self.command_epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL) { return; }
        if self.model_numbers.len() <= u { self.model_numbers.resize_with(u + 1, Vec::new); }
        if self.model_numbers[u].is_empty() {
            self.model_numbers[u] = (1..=count as i64).collect();
        }
    }

    pub(crate) fn movement_change(&self, u: usize, model: usize, epoch: u32) -> crate::model_allowance::Change {
        if self.has_movement_change(u, epoch) && self.speed_debuff[u].iter().any(|pick| pick.0 == model) {
            crate::model_allowance::Change { advance: SPEED_DEBUFF_ADVANCE_IN, rush: SPEED_DEBUFF_RUSH_IN }
        } else {
            Default::default()
        }
    }

    pub(crate) fn has_movement_change(&self, u: usize, epoch: u32) -> bool {
        rule_on(epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL) && self.speed_debuff.get(u).is_some_and(|row| !row.is_empty())
    }

    pub(crate) fn mark_speed_debuff(&mut self, u: usize, pick: SpeedDebuff) {
        if !rule_on(self.command_epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL)
            || pick.0 >= self.wounds[u].len() || self.wounds[u][pick.0] <= 0
            || self.speed_model_number(u, pick.0) != pick.1 { return; }
        self.keep_model_numbers(u, self.wounds[u].len());
        if self.speed_debuff.len() <= u { self.speed_debuff.resize_with(u + 1, Vec::new); }
        if !self.speed_debuff[u].contains(&pick) { self.speed_debuff[u].push(pick); }
    }

    pub(crate) fn speed_model_number(&self, u: usize, slot: usize) -> i64 {
        self.model_numbers.get(u).and_then(|n| n.get(slot)).copied().unwrap_or(slot as i64 + 1)
    }
}

impl LiveMod {
    /// Older records and joined targets carry a Slow grant instead.
    pub(crate) fn speed_debuff(&self) -> bool {
        self.once && self.grants_rule.is_empty() && &*self.name == SPEED_DEBUFF
    }

    /// Table records already include both changes in their bands, so their zero stays zero.
    pub(crate) fn move_in(&self, rush: bool) -> i64 {
        if rush && self.move_mod != 0 && self.speed_debuff() { SPEED_DEBUFF_RUSH_IN } else { self.move_mod }
    }
}

/// `AiSpell.mods_for`'s `role` argument (ai_spell.gd:346-355). The "range"
/// role this port has no seam for yet is absent for the same reason its
/// field is. `Defense` is the GDScript's own "defense" role
/// (ai_spell.gd:352) — its record knob `def_mod` is a "+/-X to defense rolls"
/// ROLL bonus, so the Defense target folds it as `base - bonus`.
/// `Ap` is the attacker-side family of "attacker_own" for the flat AP knob
/// Piercing Debuff carries ("loses AP(+1) when attacking"). `Speed` is the
/// GDScript's own "speed" role (the Great Musician port, epoch 12).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    AttackerOwn,
    VsTarget,
    Casting,
    Morale,
    Grant,
    GrantVs,
    Ap,
    Defense,
    Speed,
    /// End on the table after the core resolved the activation. Only the core knows which move was made.
    SpeedAfterCore,
    Range,
    /// The attackers records' reach: the picked unit's, read by whoever shoots it.
    RangeVs,
    /// A lent rule for a move the core offered its player after a volley, `TableMod::offered`: the table asks when the offer ends.
    Offered,
}

/// `AiSpell.mods_for` ai_spell.gd:364-400, one record.
pub fn matches(r: &LiveMod, role: Role, melee: bool) -> bool {
    // "charging" is never applied here — the GDScript's own v1 limitation.
    match (&*r.scope, melee) {
        ("charging", _) | ("melee", false) | ("shooting", true) => return false,
        _ => {}
    }
    match role {
        Role::AttackerOwn => !r.attackers && r.hit_mod != 0,
        Role::VsTarget => r.attackers && r.hit_mod != 0,
        Role::Casting => r.casting_mod != 0,
        Role::Morale => r.morale_mod != 0,
        Role::Grant => !r.attackers && !r.grants_rule.is_empty(),
        Role::GrantVs => r.attackers && !r.grants_rule.is_empty(),
        Role::Ap => !r.attackers && r.ap_mod != 0,
        Role::Defense => !r.attackers && (r.def_mod != 0 || r.defense_mod != 0),
        // NO `attackers` filter — this mirrors `AiSpell.mods_for`'s "speed"
        // arm exactly (ai_spell.gd:396-398, which appends regardless of
        // `beneficiary`). The Utility-Buff call site hard-codes
        // `beneficiary: ""` (main.gd:16541) so the two readings cannot
        // diverge in practice; match the GDScript anyway.
        Role::Speed => r.move_mod != 0 || r.speed_debuff(),
        // Mirrors `AiSpell.mods_for`'s "range" arm (ai_spell.gd:496-498): no `attackers` filter, scope-filtered above.
        // `EPOCH_199_MARK_GRANTS` drops the attackers records at the read and the spend (`RangeVs` carries them).
        Role::Range => r.range_in != 0,
        Role::RangeVs => r.attackers && r.range_in != 0,
        Role::Offered | Role::SpeedAfterCore => false,
    }
}

/// One TABLE spell record (`main._solo_spell_rec`, the `spell_records` dictionaries) as `AiSpell`'s readers read it:
/// each knob through GDScript's `int()`, `spell` the record's name, `attackers` = `beneficiary == "attackers"`.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct TableMod {
    pub hit_mod: i64,
    pub def_mod: i64,
    pub casting_mod: i64,
    pub morale_mod: i64,
    pub range_in: i64,
    pub advance_in: i64,
    pub rush_in: i64,
    /// `ap_mod` — the own-weapon AP once-record (`spell::utility_ap_once`, `EPOCH_186_TRAY_AP_ONCE`); 0 on every other record.
    pub ap_mod: i64,
    pub spell: String,
    pub grants_rule: String,
    pub scope: String,
    pub attackers: bool,
    /// `duration` — the "once" rows are the spend pick's key; "" / "round" / "game" never spend.
    pub duration: String,
    /// `used` — from `EPOCH_73_V36` an unused once Regeneration grant is kept by the spend pick.
    pub used: bool,
    /// `offered` — the core named the record in a delta's `buffs_offered`.
    pub offered: bool,
}

/// A mechanical table record keeps the full beneficiary and duration strings
/// for save and peer round trips. Token placement is independent of this record.
pub struct SpellRecord {
    pub fields: TableMod,
    pub beneficiary: String,
    pub duration: String,
    pub used: Option<bool>,
    pub no_live_grant: bool,
}

/// GF 3.6.1 p.2 Caster and Dwarf Guilds Battle Rune (range alone is an effect).
pub fn spell_record(fields: TableMod, beneficiary: String, duration: String,
    used: bool, no_live_grant: bool, rules_epoch: u32) -> Option<SpellRecord> {
    let values = [fields.hit_mod, fields.def_mod, fields.casting_mod, fields.morale_mod,
        fields.range_in, fields.advance_in, fields.rush_in, fields.ap_mod];
    if fields.grants_rule.is_empty() && values == [0; 8] { return None; }
    let track = rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && duration == "once"
        && regen_rule(&fields.grants_rule);
    Some(SpellRecord { fields, beneficiary, duration, used: track.then_some(used), no_live_grant })
}

/// Two complete spell records are the same effect when every field agrees
/// except the live grant recipients and the spent flag.
fn same_spell_record(want: &serde_json::Map<String, serde_json::Value>, old: &serde_json::Map<String, serde_json::Value>) -> bool {
    let mechanical = |key: &str| key != "used" && key != "granted_to";
    want.iter().all(|(k, v)| !mechanical(k) || old.get(k).is_some_and(|o| same_value(o, v)))
        && old.keys().all(|k| !mechanical(k) || want.contains_key(k))
}

/// Record values agree with numbers compared by value: a save writes JSON, and a
/// reloaded whole number comes back as a float (1 -> 1.0) while a fresh cast says 1.
fn same_value(a: &serde_json::Value, b: &serde_json::Value) -> bool {
    use serde_json::Value;
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => x == y || x.as_f64().is_some_and(|f| Some(f) == y.as_f64()),
        (Value::Array(x), Value::Array(y)) => x.len() == y.len() && x.iter().zip(y).all(|(p, q)| same_value(p, q)),
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len() && x.iter().all(|(k, v)| y.get(k).is_some_and(|w| same_value(v, w)))
        }
        _ => a == b,
    }
}

/// A repeated spell keeps the original effect from epoch 95. Compare the
/// complete records, including extension fields. Only local grant recipients
/// and the spent flag may differ. An effect without a record still gets a token.
pub fn spell_refreshed(rec: &serde_json::Value, held: &[serde_json::Value], rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_95_PARITY_BATCH) {
        return false;
    }
    let Some(want) = rec.as_object().filter(|r| !r.is_empty()) else { return false; };
    held.iter().filter_map(|r| r.as_object()).any(|old| same_spell_record(want, old))
}

/// GDScript truthiness of a held record's `used` flag (`bool(record.get("used", false))`).
fn record_used(old: &serde_json::Map<String, serde_json::Value>) -> bool {
    match old.get("used") {
        None | Some(serde_json::Value::Null) => false,
        Some(serde_json::Value::Bool(b)) => *b,
        Some(serde_json::Value::Number(n)) => n.as_f64().is_some_and(|v| v != 0.0),
        Some(serde_json::Value::String(s)) => !s.is_empty(),
        Some(serde_json::Value::Array(a)) => !a.is_empty(),
        Some(serde_json::Value::Object(o)) => !o.is_empty(),
    }
}

/// `AiSpell._already_active`: whether `rec` matches an unspent record the target already holds — only a
/// matching unspent record proves a repeat has no benefit (GF 3.6.1 p.2 Caster "on 4+ resolve the spell's
/// effect"; the same spell does not stack from EPOCH_95_PARITY_BATCH). Always false below that epoch.
pub fn spell_already_active(rec: &serde_json::Value, held: &[serde_json::Value], rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_95_PARITY_BATCH) {
        return false;
    }
    let Some(want) = rec.as_object().filter(|r| !r.is_empty()) else { return false; };
    held.iter().filter_map(|r| r.as_object()).filter(|old| !record_used(old))
        .any(|old| same_spell_record(want, old))
}

/// GF 3.6.1 p.2 Caster ("on 4+ resolve the spell's effect") and the epoch 95
/// SPELL_NO_STACK boundary: the copies in `requested` (the table records built
/// from `step_activation`'s `beat_buffs_left`) still to land on a unit holding
/// `held`. From epoch 95 an identical record already held refreshes in place
/// and adds no copy; below it the missing copies are added up to the requested
/// count. Returns the first index of each identical requested record, repeated
/// as often as copies remain to land, in request order.
pub fn beat_buffs_to_land(requested: &[serde_json::Value], held: &[serde_json::Value], rules_epoch: u32) -> Vec<usize> {
    let wanted: Vec<(usize, &serde_json::Map<String, serde_json::Value>)> = requested.iter().enumerate()
        .filter_map(|(i, r)| r.as_object().filter(|o| !o.is_empty()).map(|o| (i, o))).collect();
    let got: Vec<&serde_json::Map<String, serde_json::Value>> = held.iter()
        .filter_map(|r| r.as_object().filter(|o| !o.is_empty())).collect();
    let mut out = Vec::new();
    let mut seen: Vec<&serde_json::Map<String, serde_json::Value>> = Vec::new();
    for &(i, want) in &wanted {
        if seen.iter().any(|old| same_spell_record(old, want)) {
            continue;
        }
        seen.push(want);
        let want_n = wanted.iter().filter(|(_, r)| same_spell_record(r, want)).count();
        let held_n = got.iter().filter(|r| same_spell_record(r, want)).count();
        if held_n >= want_n || (held_n > 0 && rule_on(rules_epoch, crate::acts::EPOCH_95_PARITY_BATCH)) {
            continue;
        }
        out.extend(std::iter::repeat_n(i, want_n - held_n));
    }
    out
}

/// The net of a unit's live spell and token modifiers, the table snapshot's `mods` (`SoloController.active_mod_net_of`).
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct TableNet {
    pub hit: i64,
    pub def: i64,
    pub morale: i64,
    pub range_in: i64,
    pub advance: i64,
    pub rush: i64,
}

/// The net of `records` (each the table record's mechanical fields and the complete record): per role, every record
/// either attack type reads (`table_matches`, melee or not), and the same effect once. GF Advanced Rulebook v3.6.0,
/// Rules Priority & Stacking Effects: repeated instances of one special rule or spell do not stack unless the rule's
/// name carries (X); no spell record has such a name, so an identical record
/// (`same_spell_record`, the placement's own test) counts once.
pub fn table_net(records: &[(TableMod, serde_json::Map<String, serde_json::Value>)]) -> TableNet {
    let read = |role: Role, f: &dyn Fn(&TableMod) -> i64| -> i64 {
        let mut seen: Vec<&serde_json::Map<String, serde_json::Value>> = Vec::new();
        let mut sum = 0;
        for (m, raw) in records {
            let reads = table_matches(m, role, false, false) || table_matches(m, role, true, false);
            if reads && !seen.iter().any(|old| same_spell_record(raw, old)) {
                seen.push(raw);
                sum += f(m);
            }
        }
        sum
    };
    TableNet {
        hit: read(Role::AttackerOwn, &|m| m.hit_mod),
        def: read(Role::Defense, &|m| m.def_mod),
        morale: read(Role::Morale, &|m| m.morale_mod),
        range_in: read(Role::Range, &|m| if m.attackers { 0 } else { m.range_in }),
        advance: read(Role::Speed, &|m| m.advance_in),
        rush: read(Role::Speed, &|m| m.rush_in),
    }
}

/// `AiSpell.mods_for`'s role names; an unknown name reads nothing (the table's `match` has no arm for it).
pub fn table_role(name: &str) -> Option<Role> {
    Some(match name {
        "attacker_own" => Role::AttackerOwn,
        "vs_target" => Role::VsTarget,
        "defense" => Role::Defense,
        "casting" => Role::Casting,
        "morale" => Role::Morale,
        "range" => Role::Range,
        "speed" => Role::Speed,
        "speed_after_core" => Role::SpeedAfterCore,
        "grant" => Role::Grant,
        "grant_vs" => Role::GrantVs,
        "offered" => Role::Offered,
        _ => return None,
    })
}

/// `AiSpell.mods_for`, one record, read the TABLE's way (the AI estimate and the table's record spends ask it).
/// `matches` above is the core's own recorded reading and stays as it is; the two differ on three arms. Defense:
/// `def_mod` alone (the table's record writer folds a Defense Debuff's `defense_mod` into `def_mod`). Speed: the
/// record's own `advance_in`/`rush_in` (a table row's `LiveMod::move_mod` is zero by design). `spell` (the read
/// serves a spell hit): a "melee"- or "shooting"-scoped record stays out whatever `melee` says, since a spell hit
/// is neither. `Role::Ap` has no table role and reads nothing.
pub fn table_matches(r: &TableMod, role: Role, melee: bool, spell: bool) -> bool {
    let scope = r.scope.as_str();
    let out = scope == "charging"
        || if spell { scope == "melee" || scope == "shooting" } else { (scope == "melee" && !melee) || (scope == "shooting" && melee) };
    if out {
        return false;
    }
    match role {
        Role::AttackerOwn => !r.attackers && r.hit_mod != 0,
        Role::VsTarget => r.attackers && r.hit_mod != 0,
        Role::Defense => !r.attackers && r.def_mod != 0,
        Role::Casting => r.casting_mod != 0,
        Role::Morale => r.morale_mod != 0,
        Role::Range => r.range_in != 0,
        Role::RangeVs => r.attackers && r.range_in != 0,
        // The round stamp also counts extra steps and earlier activations. buffs_spent owns Speed Debuff.
        Role::Speed | Role::SpeedAfterCore => (r.advance_in != 0 || r.rush_in != 0)
            && (role == Role::Speed || r.spell != SPEED_DEBUFF),
        Role::Grant => !r.attackers && !r.grants_rule.is_empty(),
        Role::GrantVs => r.attackers && !r.grants_rule.is_empty(),
        Role::Ap => false,
        Role::Offered => r.offered,
    }
}

/// `AiSpell.BRIDGE_FLAGS`: a granted rule -> the attack-profile flag the table's shooter seam sets for it. Only rules
/// whose flag is read after target commitment (the extra-hit pass, the save-wound path, the negative-modifier clamp).
pub const BRIDGE_FLAGS: [(&str, &str); 8] = [
    ("Relentless", "relentless"),
    ("Furious", "furious"),
    ("Rending", "rending"),
    ("Surge", "surge"),
    ("Bane", "bane"),
    ("Shred", "shred"),
    ("Unstoppable", "unstoppable"),
    ("Indirect", "indirect"),
];

/// `AiSpell.bridge_flag_for`: the profile flag of a granted rule, "" when it is not bridgeable. A scope suffix
/// ("Bane in Melee", "Indirect when Shooting") names the same rule.
pub fn bridge_flag(grant: &str) -> &'static str {
    let g = grant.trim();
    let named = |b: &str| g == b || g.strip_prefix(b).is_some_and(|t| t.starts_with(" in ") || t.starts_with(" when "));
    BRIDGE_FLAGS.iter().find(|(b, _)| !g.is_empty() && named(b)).map_or("", |(_, f)| f)
}

/// GF 3.6.1 Hero and Caster. A grant to the unit goes on each missing member.
/// None leaves the record untouched (e.g. Head Bang grants Rending to attackers).
/// Some([]) records a live grant that added nothing. IDs are local to this table.
pub fn live_grant_targets(
    r: &TableMod, no_live_grant: bool, members: &[(i64, Vec<String>)],
) -> Option<Vec<i64>> {
    if r.grants_rule.is_empty() || r.attackers || no_live_grant {
        return None;
    }
    // Both sides use the table's strip_edges and exact name before a qualifier.
    let base = crate::rules::movement_rule_base_name;
    let rule = base(&r.grants_rule);
    Some(members.iter().filter(|(_, rules)| !rules.iter().any(|name| base(name) == rule))
        .map(|(id, _)| *id).collect())
}

/// `AiSpell.attacker_grants_from_target`: the rules a target's records hand whoever attacks it (beneficiary
/// "attackers", a non-empty `grants_rule`), in placement order, scope-blind.
pub fn table_grants_vs(records: &[TableMod]) -> Vec<&str> {
    records.iter().filter(|r| r.attackers && !r.grants_rule.is_empty()).map(|r| r.grants_rule.as_str()).collect()
}

/// `AiSpell.attacker_grant_source`: the name of the first attackers-side record that grants `rule` (case-insensitive),
/// "" when none does.
pub fn table_grant_source<'a>(records: &'a [TableMod], rule: &str) -> &'a str {
    let needle = rule.to_lowercase();
    let hit = records.iter().find(|r| !rule.is_empty() && r.attackers && r.grants_rule.to_lowercase() == needle);
    hit.map_or("", |r| r.spell.as_str())
}

/// `AiSpell.granted_rules_of`: the rules an attacker's next attack carries from spell grants: its own records
/// (beneficiary not "attackers") and its target's attackers-side records, scoped by `shooting` ("melee" records stay
/// out of a volley, "shooting" ones out of melee), as base names (rating and " when " / " in " suffix cut), deduped,
/// in placement order.
pub fn table_granted_rules(own: &[TableMod], target: &[TableMod], shooting: bool) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for (records, attackers) in [(own, false), (target, true)] {
        for r in records.iter().filter(|r| r.attackers == attackers) {
            if (r.scope == "shooting" && !shooting) || (r.scope == "melee" && shooting) {
                continue;
            }
            let base = base_rule_name(&r.grants_rule);
            let cut = base.find(" when ").or_else(|| base.find(" in ")).unwrap_or(base.len());
            let base = &base[..cut];
            if !base.is_empty() && !out.iter().any(|o| o == base) {
                out.push(base.to_string());
            }
        }
    }
    out
}

fn regen_rule(rule: &str) -> bool {
    base_rule_is(rule, "Regeneration")
}

fn attacked_only_rule(rule: &str) -> bool {
    base_rule_is(rule, "Evasive") || base_rule_is(rule, "Melee Evasion")
}

/// GF 3.6.1 Battle Brothers Evasive, War Disciples Melee Evasion and Infected Colonies
/// Regeneration Buff. Return the original once-record indices, including repeated grants.
pub fn defensive_grants(records: &[(String, String)], epoch: u32) -> (Vec<usize>, Vec<usize>) {
    let (mut attacked, mut regen) = (Vec::new(), Vec::new());
    if rule_on(epoch, crate::acts::EPOCH_73_V36) {
        for (i, (rule, duration)) in records.iter().enumerate() {
            if duration != "once" { continue; }
            if attacked_only_rule(rule) { attacked.push(i); }
            if regen_rule(rule) { regen.push(i); }
        }
    }
    (attacked, regen)
}

/// `CoreActivation.land_late_once_records`' per-unit pick: the unit's "once" records that the
/// capture with handle `seen_h` did not hold, as ORIGINAL record indices in record order, for the
/// spend query that follows (`spend_once_ids` with these records as `only`). `known` is the unit's
/// signature list at capture and `sigs` each current record's signature (the table's `rec_sig`).
/// The difference keeps occurrences: each known signature answers for ONE current record, the first
/// equal one in record order, so a copy added after the capture beside an equal known one is late.
/// A record of a spell in `skip` (a cast placed it; the cast lane spends it) is never late, but it
/// still answers a known signature. A zero handle or a stale capture (`seen_h != h`) says nothing.
/// GF 3.6.1 p. 2: a once effect is spent once; the core spends what it captured, the table the rest.
pub fn late_once_ids(
    h: i64, seen_h: i64, known: &[String], sigs: &[String], records: &[TableMod], skip: &[String],
) -> Vec<usize> {
    if h == 0 || seen_h != h {
        return Vec::new();
    }
    let mut left: Vec<&String> = known.iter().collect();
    let mut late = Vec::new();
    for (i, (r, sig)) in records.iter().zip(sigs).enumerate() {
        if r.duration != "once" { continue; }
        if let Some(at) = left.iter().position(|k| *k == sig) {
            left.remove(at);
        } else if !skip.contains(&r.spell) {
            late.push(i);
        }
    }
    late
}

/// Human activation gate for the speed role of `spend_once_ids`. GF 3.6.1 p.1 Actions:
/// Hold does not move. AoF Ogres 3.6.1 Great Musician applies on the next move.
/// Use the activating member's stamp for the whole chain, independent of Speed Feat.
pub fn spend_moved_speed_once(current_round: i64, moved_round: i64) -> bool {
    moved_round == current_round
}

/// `_solo_spend_once_mods` (main.gd:5863-5886) as a pure answer: per role in order the records
/// `AiSpell.mods_for` reads (an unknown name reads nothing), minus `keep_spell`'s own spell, minus
/// everything outside a non-empty `only`, and — while `attacking` — the attacked-only grants and
/// an unused Regeneration (GF 3.6.1 p.2, gated at `EPOCH_73_V36`). Only "once" rows go, equal rows
/// once, as the ORIGINAL record indices in spend order.
pub fn spend_once_ids(
    records: &[TableMod], roles: &[String], melee: bool, keep_spell: &str, attacking: bool,
    only: &[TableMod], epoch: u32,
) -> Vec<usize> {
    let mut spent: Vec<usize> = Vec::new();
    // `EPOCH_199_MARK_GRANTS`: a range record on a picked unit waits for the volley at it - its own shot ("range") keeps it,
    // and the attacked side, the one asking for "grant_vs", spends it with the volley.
    let picked_only = rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let attacked_side = picked_only && !melee && roles.iter().any(|n| n == "grant_vs");
    let extra = attacked_side.then_some((None, Some(Role::RangeVs)));
    for (rule, role) in roles.iter().map(|n| (n.strip_prefix(crate::lent::RULE_ROLE).filter(|_| picked_only), table_role(n))).chain(extra) {
        let matching: Vec<usize> = records.iter().enumerate()
            .filter(|(_, r)| rule.is_some_and(|n| !r.attackers && r.grants_rule == n)
                || role.is_some_and(|x| table_matches(r, x, melee, false) && !(picked_only && x == Role::Range && r.attackers)))
            .map(|(i, _)| i).collect();
        if matching.is_empty() { continue; }
        let rows: Vec<_> = matching.iter()
            .map(|&i| (records[i].grants_rule.clone(), records[i].duration.clone())).collect();
        let (attacked, regen) = defensive_grants(&rows, epoch);
        for (mi, &i) in matching.iter().enumerate() {
            let r = &records[i];
            if !keep_spell.is_empty() && r.spell == keep_spell { continue; }
            if !only.is_empty() && !only.contains(r) { continue; }
            if attacking && attacked.contains(&mi) { continue; }
            if r.duration == "once" && !spent.iter().any(|&s| records[s] == *r) {
                if regen.contains(&mi) && !r.used { continue; }
                spent.push(i);
            }
        }
    }
    spent
}

/// DAT-17a — the "Regeneration Buff" once-grant and its spell siblings carry
/// `grants_rule: "Regeneration"`. From `EPOCH_73_V36` the grant is spent by the
/// FIRST exchange that brings a wound in to its holder: a roll that ignores
/// every wound still spends it (the wounds came in), a zero-wound exchange does
/// not. The holder's own attack keeps it. Below 73 the old unconditional spend
/// answers for both sides.
pub fn is_regen_grant(r: &LiveMod) -> bool {
    r.once && regen_rule(&r.grants_rule)
}

/// G4-T10 (`EPOCH_73_V36`, lead ruling on the 3.6 once-grants):
/// a once grant is spent the next time its effect actually applies. Evasive (and Melee Evasion) works when
/// its bearer is ATTACKED, so the bearer's own strike or volley keeps it; the defender side still spends it.
pub fn attacked_only_grant(r: &LiveMod) -> bool {
    r.once && attacked_only_rule(&r.grants_rule)
}

/// `is_regen_grant` as a `spend_once_except` keep predicate: the grant survives
/// only while no wound came in to its holder this exchange (both sides at 73).
pub fn keep_regen(r: &LiveMod, wounded: bool) -> bool {
    is_regen_grant(r) && !wounded
}

/// Live table stamps only. Captured replay bands already include movement.
#[derive(Debug, PartialEq, Eq)]
pub struct SpellStamps {
    pub movement: Option<(i64, i64)>,
    pub range: Option<i64>,
}

/// Each member supplies its own records once. Keep the table's non-melee scope
/// and clear each property separately when its net returns to zero.
pub fn spell_stamps(members: &[Vec<TableMod>]) -> SpellStamps {
    let (mut advance, mut rush, mut range) = (0_i64, 0_i64, 0_i64);
    for r in members.iter().flatten() {
        if table_matches(r, Role::Speed, false, false) {
            advance = advance.wrapping_add(r.advance_in);
            rush = rush.wrapping_add(r.rush_in);
        }
        // An attackers record lengthens the shot AT its unit, never the unit's own preview.
        if table_matches(r, Role::Range, false, false) && !r.attackers {
            range = range.wrapping_add(r.range_in);
        }
    }
    SpellStamps {
        movement: (advance != 0 || rush != 0).then_some((advance, rush)),
        range: (range != 0).then_some(range),
    }
}

/// The net of one role over the joined chain (`mods::sum`) — the unit's
/// OWN records plus its host's, because a joined hero shares the unit's tokens.
pub fn sum(state: &State, i: usize, role: Role, melee: bool, f: impl Fn(&LiveMod) -> i64) -> i64 {
    let mut total = 0;
    for u in [Some(i), state.attached_to[i]].into_iter().flatten() {
        for r in &state.buffs[u] {
            if matches(r, role, melee) {
                total += f(r);
            }
        }
    }
    total
}

/// The live morale tokens of one unit's chain, `(spell, morale_mod)` per record in `sum`'s order — the table's `AiSpell.mods_for(.., "morale", ..)`
/// rows its morale line lists.
pub fn morale_tokens(state: &State, i: usize, melee: bool) -> Vec<(Rc<str>, i64)> {
    [Some(i), state.attached_to[i]].into_iter().flatten()
        .flat_map(|u| state.buffs[u].iter())
        .filter(|r| matches(r, Role::Morale, melee))
        .map(|r| (r.name.clone(), r.morale_mod))
        .collect()
}

/// SEAM 4 step 2 — `sum` with the rules-must-log line on every FIRING record:
/// `[utility-buff] <name> — <kind> <+/-n> on <unit>` (the trace_rule shape,
/// NML_TRACE_RULES=1). `sum`'s own callers stay silent — the hit/casting/
/// morale reads predate the logging rule and their parity is pinned without
/// stderr.
pub fn sum_logged(
    state: &State,
    i: usize,
    role: Role,
    melee: bool,
    unit: &str,
    kind: &str,
    f: impl Fn(&LiveMod) -> i64,
) -> i64 {
    let mut total = 0;
    for u in [Some(i), state.attached_to[i]].into_iter().flatten() {
        for r in &state.buffs[u] {
            if matches(r, role, melee) {
                let v = f(r);
                if v != 0 {
                    total += v;
                    crate::sim::trace_rule("utility-buff", &r.name, &format!("{kind} {v:+} on {unit}"));
                }
            }
        }
    }
    total
}

/// Does ANY record on `i`'s joined chain (bearer, host, attached heroes) carry a `grants_rule`? When not,
/// every `granted*` read for `i` is false by construction (each requires a non-empty `grants_rule`).
pub fn chain_has_grants(state: &State, i: usize) -> bool {
    std::iter::once(i)
        .chain(state.attached_to[i])
        .chain(state.attached[i].iter().copied())
        .any(|u| state.buffs[u].iter().any(|r| !r.grants_rule.is_empty()))
}

/// The play-time granted rules the core plays on the unit that RECEIVES them, by these exact names: a Utility Buff
/// record handing an enemy "Dangerous Terrain" / "Difficult Terrain" (`granted_terrain_debuff`) or the Increased Shooting
/// Range Mark's "+6\" shooting range" (`granted_vs`). The readers ask these constants, and `PLAY_TIME_GRANTS` lists them
/// for the table (`NmlCore.play_time_grants`): its solo "not automated" note stays silent for a live grant only when
/// the name is here. A grant the core does not read by its name is NOT listed, so its note stays.
pub const DANGEROUS_TERRAIN_GRANT: &str = "Dangerous Terrain";
pub const DIFFICULT_TERRAIN_GRANT: &str = "Difficult Terrain";
pub const RANGE_MARK_GRANT: &str = "+6\" shooting range";
pub const PLAY_TIME_GRANTS: [&str; 3] = [DANGEROUS_TERRAIN_GRANT, DIFFICULT_TERRAIN_GRANT, RANGE_MARK_GRANT];

/// Does unit `i` carry a live rule GRANT of `rule`? The overlay
/// `_solo_apply_grant` (main.gd:3730) writes the granted name onto the whole
/// JOINED CHAIN — bearer, host and attached heroes — so the read walks all
/// three, one hop wider than `sum`'s self+host. Scope-BLIND, like the overlay
/// itself. Name comparison is `AiEv.has_exact_rule` (ai_ev.gd:92-99): the base
/// name, so "Unstoppable (spell)" answers "Unstoppable" and "Unstoppable Mark"
/// does not. `beneficiary == "attackers"` records are NOT the bearer's own
/// grants (main.gd:3652 — they never join the bearer's own net): `granted_vs`
/// reads them for whoever attacks the bearer instead.
pub fn granted(state: &State, i: usize, rule: &str) -> bool {
    chain_grant(state, i, rule, false)
}

/// `AiSpell.attacker_grants_from_target` (ai_spell.gd:454-465) — the
/// `beneficiary == "attackers"` records on the TARGET's joined chain belong to
/// whoever ATTACKS it, never to the bearer itself (main.gd:3652). The
/// roll-seam half of `_solo_bridge_granted_flags` (main.gd:16676-16685):
/// called with the attack's target, it hands the striker the target's
/// attackers-side grants.
pub fn granted_vs(state: &State, target: usize, rule: &str) -> bool {
    chain_grant(state, target, rule, true)
}

/// The name of the record behind a grant to `i`'s attacks (the table's `AiSpell.attacker_grant_source`): the target's attackers-side record, or the
/// Mark the core placed on the shooter itself (the legacy placement of a Mark); "" when there is none.
pub fn grant_source(state: &State, i: usize, target: usize, rule: &str) -> &'static str {
    let chain = std::iter::once(target).chain(state.attached_to[target]).chain(state.attached[target].iter().copied());
    let on_target = chain.into_iter().find_map(|u| state.buffs[u].iter().find(|r| r.attackers && !r.grants_rule.is_empty() && base_rule_is(&r.grants_rule, rule)));
    let own = || state.buffs[i].iter().find(|r| r.once && !r.attackers && r.name.ends_with(" Mark") && base_rule_is(&r.grants_rule, rule));
    on_target.or_else(own).map_or("", |r| crate::rules::intern(&r.name))
}

/// `SoloController.granted_indirect_of` (`EPOCH_94_PARITY_BATCH`): an Indirect handed to the shooter's OWN unit. Only the unit's own records
/// count (not the joined chain's), never an attackers-side mark (that one rides the target) and never a melee-scoped one; a `... when ...`
/// qualifier is cut off the name, as the table does.
pub fn granted_own_indirect(state: &State, i: usize) -> bool {
    state.buffs[i].iter().any(|r| {
        let base = r.grants_rule.trim().split('(').next().unwrap_or("").trim();
        !r.attackers && &*r.scope != "melee" && base.split(" when ").next() == Some("Indirect")
    })
}

/// STANDALONE_SWEEP_A_2026-09-14, rows `Dangerous Terrain Debuff` /
/// `Difficult Terrain Debuff` — the unit-level terrain debuffs. The hazard
/// the debuff promises is a property of the UNIT, not of the ground it
/// crosses, so the readers that used to consult only the CELL — the
/// once-per-move Dangerous test (`sim::dangerous_dice`), the p.11 cap and the
/// movement cost (`mv::step` / `mv::cost`, carried on the move call's own
/// debuff knobs) — fold the grant through the SAME `granted()` chain read
/// every other granted base rule rides. Gate: `EPOCH_27_TERRAIN_DEBUFF` — a
/// rules_epoch below 27 reads nothing.
pub fn granted_terrain_debuff(state: &State, i: usize, rule: &str, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, EPOCH_27_TERRAIN_DEBUFF) && granted(state, i, rule)
}

/// `EPOCH_184_TRAY_TERRAIN_MARK`: a carried terrain once-mark ("counts as being in Difficult / Dangerous Terrain once"),
/// spent by the move that applies it (`sim::spend_terrain_marks`), never by an attack.
pub fn terrain_once_mark(r: &LiveMod) -> bool {
    r.once && !r.attackers && matches!(&*r.grants_rule, DANGEROUS_TERRAIN_GRANT | DIFFICULT_TERRAIN_GRANT)
}

/// EPOCH 23 INERT MARKS — the exact-string twin of `granted`: the Piercing
/// marks' `grants_rule` values ("AP(+1) in melee" / "AP(+1) when shooting")
/// name the EFFECT, not a registry rule, so `base_rule_name`'s split at the
/// first '(' would shred both to "AP" and the base-name read could never
/// match them. Same joined-chain walk, same attackers-side split, full-string
/// comparison.
pub fn granted_exact(state: &State, i: usize, rule: &str) -> bool {
    chain_grant_exact(state, i, rule, false)
}

/// `granted_exact`'s attackers-side half: the records on the TARGET's chain that belong to whoever attacks it (`granted_vs` with the full-string compare).
pub fn granted_vs_exact(state: &State, target: usize, rule: &str) -> bool {
    chain_grant_exact(state, target, rule, true)
}

fn chain_grant_exact(state: &State, i: usize, rule: &str, attackers: bool) -> bool {
    let mut who: Vec<usize> = vec![i];
    if let Some(h) = state.attached_to[i] {
        who.push(h);
    }
    who.extend(state.attached[i].iter().copied());
    who.iter().any(|&u| {
        state.buffs[u]
            .iter()
            .any(|r| r.attackers == attackers && !r.grants_rule.is_empty() && &*r.grants_rule == rule)
    })
}

/// EPOCH 37 UNSTOPPABLE AURA — the scope-aware twin of `granted`: the record's
/// own `scope` decides the half, the way the table's
/// `AiSpell._granted_rules_into` (ai_spell.gd:490-512) reads it. A record with
/// no scope answers BOTH halves; a "shooting"/"melee"-scoped record answers
/// only its own — so the "Unstoppable when Shooting" aura stops reaching the
/// melee reads through the scope-blind walk. Same joined-chain walk, same
/// base-name match, same attackers-side split.
pub fn granted_in_scope(state: &State, i: usize, rule: &str, shooting: bool) -> bool {
    chain_grant_where(state, i, rule, false, |s| {
        s.is_empty() || (s == "shooting") == shooting
    })
}

/// EPOCH 37 UNSTOPPABLE AURA — the SHOOTING-SCOPED part of a grant: only
/// records whose scope names "shooting" answer. The aura's own read at the
/// SHOOTING to-hit clamp (the unscoped mark grant arms it through #951's
/// `unstoppable_mark` instead), so an aura record and a mark record on the same
/// bearer each name their own rules-must-log line.
pub fn granted_shooting_scoped(state: &State, i: usize, rule: &str) -> bool {
    chain_grant_where(state, i, rule, false, |s| s == "shooting")
}

/// Target-side `beneficiary == "attackers"` grant usable by a shooting attack (`""`, `"shooting"`, or `"attacking"`).
pub fn granted_vs_shooting(state: &State, target: usize, rule: &str) -> bool {
    chain_grant_where(state, target, rule, true, |s| s.is_empty() || s == "shooting" || s == "attacking")
}

/// `EPOCH_198_GRANT_SCOPE` (198): whether a grant record's `scope` applies in this attack phase.
/// `"shooting"` answers only shooting (`!melee`), `"melee"` answers only melee (`melee`);
/// `""` and `"attacking"` keep both-phase behaviour.
fn scope_matches_phase(scope: &str, melee: bool) -> bool {
    !matches!((scope, melee), ("melee", false) | ("shooting", true))
}

/// `EPOCH_198_GRANT_SCOPE` (198): phase-aware `granted`. `"shooting"` answers only shooting (`!melee`),
/// `"melee"` answers only melee (`melee`); `""` and `"attacking"` stay active in both phases.
pub fn granted_for_phase(state: &State, i: usize, rule: &str, melee: bool) -> bool {
    chain_grant_where(state, i, rule, false, |s| scope_matches_phase(s, melee))
}

/// Name of the first live record granting `rule` on `i`'s joined chain for this phase (`EPOCH_199_MARK_GRANTS`, tray only).
pub fn grant_name_for_phase<'a>(state: &'a State, i: usize, rule: &str, melee: bool, attackers: bool) -> Option<&'a str> {
    let chain = std::iter::once(i).chain(state.attached_to[i]).chain(state.attached[i].iter().copied());
    chain.flat_map(|u| state.buffs[u].iter().map(move |r| (u, r))).find(|&(u, r)| {
        r.attackers == attackers && !(r.model && u != i) && !r.grants_rule.is_empty()
            && base_rule_is(&r.grants_rule, rule)
            && (attackers || r.scope.as_ref() != "shooting") && scope_matches_phase(&r.scope, melee)
    }).map(|(_, r)| r.name.as_ref())
}

/// `EPOCH_198_GRANT_SCOPE` (198): phase-aware `granted_vs`. Same phase-scope rule as `granted_for_phase`.
pub fn granted_vs_for_phase(state: &State, target: usize, rule: &str, melee: bool) -> bool {
    chain_grant_where(state, target, rule, true, |s| scope_matches_phase(s, melee))
}

/// `EPOCH_198_GRANT_SCOPE` (198): phase-aware non-shooting grant for `unstoppable_mark` — excludes
/// `"shooting"` (which rides `unstoppable_aura`), keeps `"melee"` out of shooting, and preserves `""` and
/// `"attacking"` in both phases.
pub fn granted_mark_for_phase(state: &State, i: usize, rule: &str, melee: bool) -> bool {
    chain_grant_where(state, i, rule, false, |s| s != "shooting" && scope_matches_phase(s, melee))
}

/// The chain walk behind the scope-aware grant reads: `scope_ok` filters each
/// record by its own `scope` ("", "melee", "shooting" — `LiveMod::scope`).
fn chain_grant_where(
    state: &State,
    i: usize,
    rule: &str,
    attackers: bool,
    scope_ok: impl Fn(&str) -> bool,
) -> bool {
    // bearer, host, attached heroes — walked without a `Vec` (this runs once per rule per `ctx_live`)
    let chain = std::iter::once(i).chain(state.attached_to[i]).chain(state.attached[i].iter().copied());
    chain.into_iter().any(|u| {
        state.buffs[u].iter().any(|r| {
            r.attackers == attackers
                && !r.grants_rule.is_empty()
                && base_rule_is(&r.grants_rule, rule)
                && scope_ok(&r.scope)
        })
    })
}

/// `EPOCH_199_MARK_GRANTS`: the reach the spells hand whoever shoots `target` (the attackers records on its joined chain), and
/// the first such record's name.
pub fn attackers_range(state: &State, target: usize) -> (f64, &str) {
    let chain = std::iter::once(target).chain(state.attached_to[target]).chain(state.attached[target].iter().copied());
    chain.flat_map(|u| &state.buffs[u]).filter(|r| matches(r, Role::RangeVs, false))
        .fold((0.0, ""), |(sum, name), r| (sum + r.range_in as f64, if name.is_empty() { &r.name } else { name }))
}

/// An own-side record the rule `name` put on `i`'s joined chain.
pub fn lent_by(state: &State, i: usize, name: &str) -> bool {
    let mut chain = std::iter::once(i).chain(state.attached_to[i]).chain(state.attached[i].iter().copied());
    chain.any(|u| state.buffs[u].iter().any(|r| !r.attackers && &*r.name == name))
}

/// `EPOCH_96_PARITY_BATCH`: an attackers-side record on the TARGET's joined chain that a mark of exactly this NAME placed (its
/// `grants_rule` "Bane" is shared with the spell grants, which this read leaves alone).
pub fn marked_vs(state: &State, target: usize, mark: &str) -> bool {
    let mut who: Vec<usize> = vec![target];
    who.extend(state.attached_to[target]);
    who.extend(state.attached[target].iter().copied());
    who.iter().any(|&u| state.buffs[u].iter().any(|r| r.attackers && &*r.name == mark))
}

/// `EPOCH_96_PARITY_BATCH`: spends ONE such mark record on the target's joined chain (a seam with no exchange spend: the strafe).
pub fn spend_mark_vs(state: &mut State, target: usize, mark: &str) {
    let mut who: Vec<usize> = vec![target];
    who.extend(state.attached_to[target]);
    who.extend(state.attached[target].iter().copied());
    for u in who {
        if let Some(k) = state.buffs[u].iter().position(|r| r.attackers && &*r.name == mark) {
            state.buffs[u].remove(k);
            return;
        }
    }
}

fn chain_grant(state: &State, i: usize, rule: &str, attackers: bool) -> bool {
    chain_grant_where(state, i, rule, attackers, |_| true)
}

/// CENSUS rows 1-5 (maintainer decision 13.09., semantics §11.2): the SOLO
/// move-grant family as EVIDENCE-ONLY accessor reads. The recorded dynamic
/// band already carries each grant (movement_range_controller.gd:83-135), so
/// nothing here folds (semantics §2(a)); the caller logs. From
/// `EPOCH_19_MOVE_GRANTS_FOLD` the family folds for real at the move spend
/// (`sim.rs::solo_move_grant_delta_in`) and this accessor's caller stays
/// silent — a FRESH core-simulated game has no recorded band to carry the
/// grant. Gate: `EPOCH_11_SOLO_GRANT_READS` — a rules_epoch below 11 reads
/// nothing.
pub fn solo_move_grants(state: &State, i: usize, rules_epoch: u32) -> Vec<&'static str> {
    if !rule_on(rules_epoch, EPOCH_11_SOLO_GRANT_READS) {
        return Vec::new();
    }
    let mut out = Vec::new();
    if granted(state, i, "Slow") {
        out.push("Slow");
    }
    if granted(state, i, "Fast") {
        out.push("Fast");
    }
    if granted(state, i, "Swift") {
        out.push("Swift");
    }
    if granted(state, i, "Rapid Advance") {
        out.push("Rapid Advance");
    }
    if granted(state, i, "Rapid Rush") {
        out.push("Rapid Rush");
    }
    out
}

/// `_solo_spend_once_mods` main.gd:3844-3869 — every `once` record on the unit
/// AND its host that matches one of `roles` goes. Removing the record IS the
/// grant revocation here: this port keeps no second overlay to strip.
pub fn spend_once(state: &mut State, i: usize, roles: &[Role], melee: bool) {
    spend_once_except(state, i, roles, melee, |_| false);
}

/// `spend_once` with a keep predicate: a record the predicate accepts survives
/// the spend. The 3.6 Great Banner skip uses it so a one-shot the test never
/// counted is not burned by that test (MOR-19).
pub fn spend_once_except(
    state: &mut State, i: usize, roles: &[Role], melee: bool, keep: impl Fn(&LiveMod) -> bool,
) {
    spend_once_owned(state, i, roles, melee, |_, r| keep(r));
}

/// `spend_once_except` whose predicate is also told which unit carries the record.
pub fn spend_once_owned(state: &mut State, i: usize, roles: &[Role], melee: bool, keep: impl Fn(usize, &LiveMod) -> bool) {
    let host = state.attached_to[i];
    // From 199 the roles that are read on the whole joined unit (`chain_grant`, `sync_lent`, `attackers_range`, `sim::granted_reach`) are
    // used up on its heroes too. Every other role is read on the acting member and its host only (`sum`), and stays theirs.
    let shared = rule_on(state.command_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    // A Hero left alone acts under his unit's name: from 199 that name spends what sits on him, whatever it reads.
    let alone = (shared && state.alive[i] <= 0).then(|| state.attached[i].iter().copied().find(|&h| state.alive[h] > 0)).flatten();
    // CAST-O7: a record this activation's casts or pre-attack beats placed is marked spent here (`State::cast_buffs`, `State::beat_buffs`).
    let track = !state.cast_buffs.is_empty() || !state.beat_buffs.is_empty();
    for u in chain(state, i) {
        let own = u == i || Some(u) == host || Some(u) == alone;
        let mut gone: Vec<LiveMod> = Vec::new();
        state.buffs[u].retain(|r| {
            let goes = |role: &Role| matches(r, *role, melee) && (own || shared && matches!(role, Role::Grant | Role::GrantVs | Role::Range | Role::RangeVs));
            // A record that belongs to one model is used up by that model alone, whatever the role.
            let spend = r.once && (u == i || Some(u) == alone || !r.model) && roles.iter().any(goes) && !keep(u, r);
            if spend && track {
                gone.push(r.clone());
            }
            !spend
        });
        for r in gone {
            if let Some(e) = state.cast_buffs.iter_mut().find(|(cu, cr, spent)| *cu == u && !*spent && *cr == r) {
                e.2 = true;
            } else if let Some(e) = state.beat_buffs.iter_mut().find(|(cu, cr, spent)| *cu == u && !*spent && *cr == r) {
                e.2 = true;
            }
        }
    }
    sync_lent(state, i);
}

/// The rules a game can lend a unit, one sorted list per army book (`Profiles::lend`): what the casters among `profiles` can
/// cast and what the printed Buffs of its units give. A rule lent for shooting or for melee only stays with its readers, and so
/// do one lent to whoever attacks the unit and one that changes the inches of a move: the board's bands and
/// `sim::solo_move_grant_mods` read those. `sync_lent` finds no entry for a rule that is not in here. Empty below 199.
pub fn lent_by_spells(reg: &mut crate::Registries, profiles: &crate::state::Profiles, rules_epoch: u32) -> Vec<Vec<String>> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return Vec::new();
    }
    reg.set_rules_epoch(rules_epoch); // `RulesMap::lookup` answers with the row of the game's epoch
    let caster = |p: &crate::state::Profile| ["Caster", "Caster Group"].iter().any(|r| crate::rules::has_special_rule(&p.special_rules, r));
    let mut books: std::collections::BTreeMap<(&String, &String), std::collections::BTreeSet<String>> = Default::default();
    for p in &profiles.list {
        let mut lent = crate::unit::buff_lends(reg, p, rules_epoch);
        if caster(p) {
            lent.extend(reg.spells_for(&p.game_system, &p.faction_folder).iter()
                .filter(|s| s.beneficiary != "attackers" && s.scope.is_empty() && !s.grants_rule.is_empty())
                .map(|s| s.grants_rule.clone()));
        }
        books.entry((&p.game_system, &p.faction_folder)).or_default()
            .extend(lent.iter().map(|g| crate::rules::movement_rule_base_name(g).to_string()));
    }
    for ((system, faction), lent) in &mut books {
        let book = reg.rules_for(system);
        lent.retain(|rule| rule != "Swift" && book.lookup(faction, rule).is_none_or(|e| e.move_band_mods() == (0.0, 0.0)));
    }
    books.into_values().filter(|r| !r.is_empty()).map(|r| r.into_iter().collect()).collect()
}

/// Puts a record on unit `i` in play. A rule it lends is the unit's own from here on.
pub fn place(state: &mut State, i: usize, record: LiveMod) {
    state.buffs[i].push(record);
    sync_lent(state, i);
}

/// The unit `i` belongs to, then its joined heroes.
pub fn chain(state: &State, i: usize) -> Vec<usize> {
    let host = state.attached_to[i].unwrap_or(i);
    std::iter::once(host).chain(state.attached[host].iter().copied()).collect()
}

/// Moves `i`, its host and the joined heroes to the entries that carry exactly the rules their records lend now
/// (`Profiles::lend`). Called where such a record comes or goes; a table without lent entries is left alone.
pub fn sync_lent(state: &mut State, i: usize) {
    if !state.profiles.has_lent_entries() {
        return;
    }
    let chain = chain(state, i);
    let rules: std::collections::BTreeSet<&str> = chain.iter().flat_map(|&u| &state.buffs[u])
        .filter(|r| !r.attackers && r.scope.is_empty() && !r.grants_rule.is_empty())
        .map(|r| crate::rules::movement_rule_base_name(&r.grants_rule)).collect();
    let entry = |u: usize| {
        let left = crate::losses::entry(state, u, &chain)?;
        Some((u, rules.iter().fold(left, |e, rule| state.profiles.lent_entry(e, rule).unwrap_or(e))))
    };
    let entries: Vec<(usize, usize)> = chain.iter().filter_map(|&u| entry(u)).filter(|&(u, e)| state.roster.profile[u] != e).collect();
    for (u, e) in entries {
        Rc::make_mut(&mut state.roster).profile[u] = e;
    }
}

#[cfg(test)]
#[path = "tests/mods_table.rs"]
mod table_tests;
