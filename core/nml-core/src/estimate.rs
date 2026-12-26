//! The AI estimate's weapon-rule stamp (`AiEv.stamp_sergeant`) and its small rule facts.
//!
//! The estimate reads the same rules the dice path reads, but the table builds its profiles as plain
//! dictionaries. These functions are pure: the caller supplies the live table lookup, so probe books and
//! system/faction aliases stay the table's own (`RulesRegistry.lookup`).

use serde_json::{Map, Value};

use crate::acts::{
    rule_on, EPOCH_17_SURGE_SCOPE, EPOCH_44_SURGE_MARK, EPOCH_50_SURGE_LOW,
    EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36,
};
use crate::combat::{cond_met, CondApTarget};
use crate::rules::{base_rule_name, has_special_rule, primitive_rows, Entry};
use crate::unit::{facet_applies, has_exact_rule, CondAp};

/// The unit facts the table's estimate stamp reads. `printed` keeps the raw lines (Ferocious is an exact
/// line compare), `names` the name each line carries (a `{"name"}` entry yields its name), `grants` the
/// flattened item grants.
#[derive(Clone, Debug, Default)]
pub struct EstimateUnit {
    pub printed: Vec<String>,
    pub names: Vec<String>,
    pub grants: Vec<String>,
    pub alive: i64,
    pub book_empty: bool,
}

/// One table profile as ordered fields. Order and key presence are kept: the stamp adds keys in the
/// table's order and erases `destructive`, never rewriting untouched fields.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Fields(pub Vec<(String, Value)>);

impl Fields {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn get(&self, key: &str) -> Option<&Value> {
        self.0.iter().find(|(k, _)| k == key).map(|(_, v)| v)
    }

    pub fn has(&self, key: &str) -> bool {
        self.get(key).is_some()
    }

    pub fn set(&mut self, key: &str, value: Value) {
        if let Some((_, v)) = self.0.iter_mut().find(|(k, _)| k == key) {
            *v = value;
        } else {
            self.0.push((key.to_string(), value));
        }
    }

    pub fn erase(&mut self, key: &str) {
        self.0.retain(|(k, _)| k != key);
    }

    fn bool(&self, key: &str, default: bool) -> bool {
        self.get(key).map_or(default, gd_bool)
    }

    fn int(&self, key: &str, default: i64) -> i64 {
        self.get(key).map_or(default, gd_int)
    }

    pub fn bool_value(&self, key: &str, default: bool) -> bool {
        self.bool(key, default)
    }

    pub fn string(&self, key: &str, default: &str) -> String {
        self.text(key, default)
    }

    fn text(&self, key: &str, default: &str) -> String {
        self.get(key).map_or_else(|| default.to_string(), gd_text)
    }

    pub fn strings(&self, key: &str) -> Vec<String> {
        match self.get(key) {
            Some(Value::Array(a)) => a.iter().map(gd_text).collect(),
            Some(v) => vec![gd_text(v)],
            None => Vec::new(),
        }
    }
}

fn gd_bool(v: &Value) -> bool {
    match v {
        Value::Bool(b) => *b,
        Value::Null => false,
        Value::Number(n) => n.as_f64().unwrap_or(0.0) != 0.0,
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(m) => !m.is_empty(),
    }
}

fn gd_int(v: &Value) -> i64 {
    match v {
        Value::Bool(b) => i64::from(*b),
        Value::Number(n) => n.as_f64().unwrap_or(0.0) as i64,
        Value::String(s) => s
            .trim()
            .parse::<i64>()
            .ok()
            .or_else(|| s.trim().parse::<f64>().ok().map(|f| f as i64))
            .unwrap_or(0),
        _ => 0,
    }
}

pub(crate) fn gd_float(v: &Value) -> f64 {
    match v {
        Value::Bool(b) => i64::from(*b) as f64,
        Value::Number(n) => n.as_f64().unwrap_or(0.0),
        Value::String(s) => s.trim().parse::<f64>().unwrap_or(0.0),
        _ => 0.0,
    }
}

fn gd_text(v: &Value) -> String {
    match v {
        Value::Null => "<null>".to_string(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.to_string(),
        Value::String(s) => s.clone(),
        Value::Array(_) | Value::Object(_) => serde_json::to_string(v).unwrap_or_default(),
    }
}
fn entry_text(e: &Entry, key: &str, default: &str) -> String {
    e.params.get(key).map_or_else(|| default.to_string(), gd_text)
}

fn active(
    unit: &EstimateUnit,
    name: &str,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) -> bool {
    let printed = has_special_rule(&unit.names, name);
    printed && (unit.book_empty || lookup(name).is_some_and(|e| e.has_primitive()))
}

fn rows(
    unit: &EstimateUnit,
    primitive: &str,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) -> Vec<(String, i64, Entry)> {
    primitive_rows(&unit.names, &unit.grants, primitive, |name| {
        lookup(name).map(|e| (e.primitive.clone().unwrap_or_default(), e))
    })
}
/// A1: the profile prints Lacerate and no Bane, so its `bypass_regen` defaults to OFF from epoch 72.
pub fn lacerate_only(profile: &Fields, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES) {
        return false;
    }
    crate::unit::lacerate_only(&profile.strings("rules"))
}

/// Rules 3.6 (DAT-12b-fix): an explicit `over_in: 0` means no distance condition from epoch 73.
pub fn over_in_gate(params: &Value, rules_epoch: u32) -> f64 {
    let gate = params.get("over_in").map_or(9.0, gd_float);
    crate::unit::v36_over_in(gate, rules_epoch)
}

/// Rules 3.6 (`EPOCH_73_V36`): the expected hits a Parry(X) defender cancels from a strike,
/// `min(X * living models, expected hits) / 6`. A Parry weapon's dice cap at `parry_carrier_dice`
/// when positive. 0 below the wave and without Parry.
pub fn parry_cancels(def_ctx: &Value, hits: f64, rules_epoch: u32) -> f64 {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return 0.0;
    }
    let models = def_ctx.get("models").map_or(1, gd_int).max(1) as f64;
    let mut dice = def_ctx.get("parry_dice").map_or(0, gd_int) as f64 * models;
    let carrier = def_ctx.get("parry_carrier_dice").map_or(0, gd_int);
    if carrier > 0 {
        dice = dice.min(carrier as f64);
    }
    if dice <= 0.0 {
        return 0.0;
    }
    dice.min(hits) / 6.0
}

/// SHO-18e (`EPOCH_73_V36`): the Surge/Shred alias families pay only from a shot over 9" or a
/// charge over 6". Below the wave the old unconditional read stands.
pub fn alias_gate_fires(melee: bool, dist_in: f64, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return true;
    }
    let gate = if melee {
        crate::combat::charge_gate_in(rules_epoch)
    } else {
        crate::combat::LONG_RANGE_IN
    };
    dist_in > gate
}

/// SHO-10: does this profile's stamped Bane re-roll window open against THIS target? No stamped
/// condition (the only shipped shape) always opens. `target` carries the target-state keys
/// (`above_half_strength`, `shaken_or_fatigued`, `near_terrain`, ...); an absent key is false.
pub fn bane_applies(
    profile: &Fields,
    target_tough: i64,
    target_defense: i64,
    dist_in: f64,
    melee: bool,
    target: &Value,
) -> bool {
    let Some(Value::Object(bc)) = profile.get("bane_condition") else {
        return true;
    };
    if bc.is_empty() {
        return true;
    }
    let condition = bc.get("condition").map(gd_text).unwrap_or_default();
    let threshold = bc.get("threshold").map_or(0, gd_int);
    let flag = |key: &str| target.get(key).is_some_and(gd_bool);
    let spec = CondAp { condition, threshold, ..Default::default() };
    let view = CondApTarget {
        tough: target_tough,
        defense: target_defense,
        weapon_range_in: profile.get("range").map_or(0.0, gd_float),
        shooter_held: flag("held"),
        above_half_strength: flag("above_half_strength"),
        shaken_or_fatigued: flag("shaken_or_fatigued"),
        near_terrain: flag("near_terrain"),
        attacker_closest: flag("attacker_closest"),
    };
    cond_met(&spec, &view, false, dist_in, melee)
}

/// The Takedown rule a weapon reach carries: the first unit Takedown row with `extra_attack_q <= 0`
/// whose facet applies to the profile.
pub fn takedown_rule_for_profile(
    unit: &EstimateUnit,
    profile_range: i64,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) -> String {
    rows(unit, "Takedown", lookup)
        .into_iter()
        .find(|(_, _, e)| {
            e.param_i("extra_attack_q", 0) <= 0
                && facet_applies(
                    e.param_b("melee_only"),
                    e.param_b("shooting_only"),
                    profile_range,
                )
        })
        .map_or_else(String::new, |(name, _, _)| name)
}


/// AI-G2 (`EPOCH_73_V36`): a weapon rule the map resolves to the Bane primitive (Smash, Reap,
/// Decimate) re-rolls Defense 6s like printed Bane, under its entry's own condition, and cuts
/// Regeneration only when the entry prints `bypass_regen`. A profile that already banes keeps its
/// own ungated window.
pub fn stamp_weapon_bane_alias(
    p: &mut Fields,
    rules_epoch: u32,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) {
    if p.bool("bane", false) {
        return;
    }
    let range = p.int("range", 0);
    for r in p.strings("rules") {
        let n = base_rule_name(&r);
        let Some(e) = lookup(&n) else {
            continue;
        };
        if e.primitive.as_deref() != Some("Bane")
            || !e.param_b("reroll_save_sixes")
            || n.starts_with("Bane")
            || n.ends_with("Aura")
            || !facet_applies(
                e.param_b("melee_only"),
                e.param_b("shooting_only"),
                range,
            )
        {
            continue;
        }
        p.set("bane", Value::Bool(true));
        let bypass = p.bool("bypass_regen", false) || e.param_b("bypass_regen");
        p.set("bypass_regen", Value::Bool(bypass));
        p.set("bane_alias", Value::String(n.clone()));
        if e.params.get("condition").is_some() {
            let mut m = Map::new();
            m.insert(
                "condition".to_string(),
                Value::String(entry_text(&e, "condition", "")),
            );
            m.insert("threshold".to_string(), Value::from(e.param_i("threshold", 0)));
            p.set("bane_condition", Value::Object(m));
        }
        let low = e
            .param_i("reroll_save_low", 0)
            .max(e.param_i("reroll_save_from", 0));
        if low > 1 {
            p.set("bane_low", Value::from(low));
            p.set("bane_over_in", Value::from(over_in_gate(&e.params, rules_epoch)));
        }
        return;
    }
}

/// AI-08a (`EPOCH_73_V36`): a weapon rule read through its map entry, not its 3.5 name; the
/// profile keeps the rule's name for the log line, a unit's cover-only rule too.
pub fn stamp_map_cover_regen(
    unit: &EstimateUnit,
    p: &mut Fields,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) {
    let range = p.int("range", 0);
    for r in p.strings("rules") {
        let n = base_rule_name(&r);
        let Some(e) = lookup(&n) else {
            continue;
        };
        let on = facet_applies(
            e.param_b("melee_only"),
            e.param_b("shooting_only"),
            range,
        );
        let prim = if on { e.primitive.as_deref().unwrap_or("") } else { "" };
        if prim == "Indirect"
            && n != "Indirect"
            && range > 0
            && e.param_b("cover_only")
            && e.param_b("ignores_cover")
        {
            p.set("ignores_cover", Value::Bool(true));
            p.set("cover_rule", Value::String(n));
        } else if prim == "Lacerate"
            && !n.starts_with("Lacerate")
            && e.param_b("bypass_regen")
        {
            p.set("bypass_regen", Value::Bool(true));
            p.set("regen_bypass_rule", Value::String(n));
        }
    }
    if p.text("cover_rule", "").is_empty() && p.bool("ignores_cover", false) && range > 0 {
        for (name, _, e) in rows(unit, "Indirect", lookup) {
            if name != "Indirect" && e.param_b("cover_only") && e.param_b("ignores_cover") {
                p.set("cover_rule", Value::String(name));
                break;
            }
        }
    }
}


/// The leading passes of `AiEv.stamp_sergeant`: the 3.6 destructive erase, Takedown, Versatile
/// Attack (with the map's no-gate switch from epoch 73) and the exact-line Ferocious facet.
pub fn stamp_profile_basics(
    unit: &EstimateUnit,
    profiles: &mut [Fields],
    rules_epoch: u32,
    versatile_enabled: bool,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) {
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    if v36 {
        for p in profiles.iter_mut() {
            p.erase("destructive");
        }
    }
    for p in profiles.iter_mut() {
        let takedown = takedown_rule_for_profile(unit, p.int("range", 0), lookup);
        if !takedown.is_empty() {
            p.set("takedown", Value::Bool(true));
            let mut rules = p.strings("rules");
            if !rules.iter().any(|r| r == &takedown) {
                rules.push(takedown);
            }
            p.set(
                "rules",
                Value::Array(rules.into_iter().map(Value::String).collect()),
            );
        }
    }
    if versatile_enabled {
        let vrows = rows(unit, "Versatile Attack", lookup);
        if has_special_rule(&unit.names, "Versatile Attack") || !vrows.is_empty() {
            let no_gate = v36 && vrows.iter().any(|(_, _, e)| e.param_b("no_gate_v36"));
            for p in profiles.iter_mut() {
                p.set("versatile_attack", Value::Bool(true));
                if no_gate {
                    p.set("versatile_no_gate", Value::Bool(true));
                }
            }
        }
    }
    if unit.printed.iter().any(|r| r.trim() == "Ferocious") {
        for p in profiles.iter_mut() {
            remember_own_surge(p, rules_epoch);
            p.set("surge", Value::Bool(true));
            p.set("surge_alias", Value::Bool(true));
        }
    }
}

/// `EPOCH_199_MARK_GRANTS`: a weapon's own Surge is remembered before an alias stamps `surge_alias` over it, so both pay.
fn remember_own_surge(p: &mut Fields, rules_epoch: u32) {
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && p.bool("surge", false) && !p.bool("surge_alias", false) {
        p.set("surge_own", Value::Bool(true));
    }
}

/// The Surge-family data aliases of `AiEv.stamp_sergeant`: Devout, Point-Blank Surge,
/// Bloodborn/Primal extra attacks, the Surge Mark pre-44 self-buff and the Boost upgrades.
pub fn stamp_profile_surge(
    unit: &EstimateUnit,
    profiles: &mut [Fields],
    rules_epoch: u32,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) {
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let surge_rows = rows(unit, "Surge", lookup);
    for (name, _, e) in &surge_rows {
        if name == "Surge" || name == "Ferocious" {
            continue;
        }
        if !entry_text(e, "upgrades", "").is_empty() {
            continue;
        }
        if name == "Great Sergeant" && v36 {
            continue;
        }
        let mut melee_only = e.param_b("melee_only");
        let mut shooting_only = e.param_b("shooting_only");
        if (name == "Surge when Shooting" && !rule_on(rules_epoch, EPOCH_17_SURGE_SCOPE))
            || (name == "Surge when Shooting Aura"
                && !rule_on(rules_epoch, crate::acts::EPOCH_198_GRANT_SCOPE))
        {
            melee_only = false;
            shooting_only = false;
        }
        for p in profiles.iter_mut() {
            if !facet_applies(melee_only, shooting_only, p.int("range", 0)) {
                continue;
            }
            if e.param_b("extra_attack") {
                p.set("surge_attack", Value::Bool(true));
                p.set("surge_attack_rule", Value::String(name.clone()));
            } else {
                remember_own_surge(p, rules_epoch);
                p.set("surge", Value::Bool(true));
                p.set("surge_alias", Value::Bool(true));
                if name.starts_with("Surge") && p.bool("surge_own", false) {
                    p.set("surge_own", Value::Bool(false));
                }
                p.set(
                    "bonus_hits_per_six",
                    Value::from(e.param_i("bonus_hits_per_six", 1)),
                );
                let within = e.param_f("within_in", 0.0);
                if within > 0.0 {
                    p.set("surge_within_in", Value::from(within));
                }
                if rule_on(rules_epoch, EPOCH_50_SURGE_LOW) {
                    p.set("surge_low", Value::from(e.param_i("surge_low", 6)));
                    p.set("surge_over_in", Value::from(e.param_f("over_in", -1.0)));
                }
            }
        }
    }
    if active(unit, "Surge Mark", lookup) && !rule_on(rules_epoch, EPOCH_44_SURGE_MARK) {
        for p in profiles.iter_mut() {
            p.set("surge", Value::Bool(true));
        }
    }
    for (_, _, e) in &surge_rows {
        let base_rule = entry_text(e, "upgrades", "");
        if base_rule.is_empty() || !has_exact_rule(&unit.names, &base_rule) {
            continue;
        }
        for p in profiles.iter_mut() {
            if e.param_b("extra_attack") && p.bool("surge_attack", false) {
                p.set(
                    "surge_attack_low",
                    Value::from(e.param_i("surge_low", 5)),
                );
            } else if p.bool("surge", false) {
                let mut low = e.param_i("surge_low", 5);
                if v36 && e.param_f("over_in", 9.0) == 0.0 {
                    low = lookup(&base_rule).map_or(6, |b| b.param_i("surge_low", 6));
                }
                p.set("surge_low", Value::from(low));
                p.set("surge_over_in", Value::from(over_in_gate(&e.params, rules_epoch)));
            }
        }
    }
}

/// The remaining passes of `AiEv.stamp_sergeant`: Rending/Shred/Bane aliases, the Bane condition
/// boost, Indirect cover, the 3.6 map aliases and the Sergeant / Great Sergeant AP share.
pub fn stamp_profile_tail(
    unit: &EstimateUnit,
    profiles: &mut [Fields],
    rules_epoch: u32,
    lookup: &mut dyn FnMut(&str) -> Option<Entry>,
) {
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    for (name, _, e) in rows(unit, "Rending", lookup) {
        if name == "Rending" {
            continue;
        }
        for p in profiles.iter_mut() {
            if facet_applies(
                e.param_b("melee_only"),
                e.param_b("shooting_only"),
                p.int("range", 0),
            ) {
                p.set("rending", Value::Bool(true));
            }
        }
    }
    let shred = rows(unit, "Shred", lookup);
    let pair = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && shred.iter().any(|(n, _, _)| n == "Warbound")
        && shred.iter().any(|(n, _, _)| matches!(n.as_str(), "Shred when Shooting" | "Shred when Shooting Aura"));
    for (_, _, e) in shred {
        for p in profiles.iter_mut() {
            if facet_applies(
                e.param_b("melee_only"),
                e.param_b("shooting_only"),
                p.int("range", 0),
            ) {
                p.set("shred", Value::Bool(true));
                p.set("shred_alias", Value::Bool(true));
                if pair && p.int("range", 0) > 0 {
                    p.set("shred_aura", Value::Bool(true));
                }
            }
        }
    }
    for (name, _, e) in rows(unit, "Bane", lookup) {
        if name.starts_with("Bane") || name.ends_with("Aura") || !e.param_b("reroll_save_sixes") {
            continue;
        }
        for p in profiles.iter_mut() {
            if !facet_applies(
                e.param_b("melee_only"),
                e.param_b("shooting_only"),
                p.int("range", 0),
            ) {
                continue;
            }
            let default_bypass = !lacerate_only(p, rules_epoch);
            let existing_bypass = p.bool("bane", false) && p.bool("bypass_regen", default_bypass);
            p.set("bane", Value::Bool(true));
            p.set(
                "bypass_regen",
                Value::Bool(existing_bypass || e.param_b("bypass_regen")),
            );
        }
    }
    for (_, _, e) in rows(unit, "Bane", lookup) {
        let low = e
            .param_i("reroll_save_low", 0)
            .max(e.param_i("reroll_save_from", 0));
        if low <= 1
            || e.params.get("condition").is_none()
            || !v36
            || !has_exact_rule(&unit.names, &entry_text(&e, "upgrades", ""))
        {
            continue;
        }
        let mut m = Map::new();
        m.insert(
            "condition".to_string(),
            Value::String(entry_text(&e, "condition", "")),
        );
        m.insert(
            "threshold".to_string(),
            Value::from(e.param_i("threshold", 0)),
        );
        let condition = Value::Object(m);
        for p in profiles.iter_mut() {
            p.set("bane_condition", condition.clone());
        }
    }
    for (name, _, e) in rows(unit, "Indirect", lookup) {
        if name != "Indirect" && e.param_b("cover_only") && e.param_b("ignores_cover") {
            for p in profiles.iter_mut() {
                if p.int("range", 0) > 0 {
                    p.set("ignores_cover", Value::Bool(true));
                }
            }
        }
    }
    if v36 {
        for p in profiles.iter_mut() {
            stamp_map_cover_regen(unit, p, lookup);
            stamp_weapon_bane_alias(p, rules_epoch, lookup);
        }
    }
    if active(unit, "Indirect when Shooting", lookup) {
        for p in profiles.iter_mut() {
            if p.int("range", 0) > 0 {
                p.set("indirect", Value::Bool(true));
            }
        }
    }
    let sgt_rule = if v36 && active(unit, "Great Sergeant", lookup) {
        "Great Sergeant"
    } else {
        "Sergeant"
    };
    if !active(unit, sgt_rule, lookup) {
        return;
    }
    let alive = f64::from(unit.alive.max(1) as i32);
    // The estimate only has the live count. A shared weapon can still show the original size.
    let models = profiles.iter().map(|p| p.int("count", 1)).max().unwrap_or(1).max(unit.alive);
    for (i, p) in profiles.iter_mut().filter(|p| p.int("attacks", 0) > 0).enumerate() {
        if !crate::unit::sergeant_weapon(i, p.int("count", 1), models, rules_epoch) {
            continue;
        }
        let attacks = p.int("attacks", 0);
        let share = ((attacks as f64 / alive).round() as i64).max(1);
        if v36 {
            let ap = lookup(sgt_rule).map_or(1, |e| e.param_i("ap_bonus", 1));
            p.set("sergeant_ap_attacks", Value::from(share));
            p.set("sergeant_ap", Value::from(ap));
            p.set("sergeant_rule", Value::String(sgt_rule.to_string()));
        } else {
            p.set("sergeant_attacks", Value::from(share));
        }
    }
}
