//! The AI estimate's weapon-rule stamp (`AiEv.stamp_sergeant`) and its small rule facts.
//!
//! The estimate reads the same rules the dice path reads, but the table builds its profiles as plain
//! dictionaries. These functions are pure: the caller supplies the live table lookup, so probe books and
//! system/faction aliases stay the table's own (`RulesRegistry.lookup`).

use serde_json::Value;

use crate::acts::{rule_on, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::combat::{cond_met, CondApTarget};
use crate::rules::{primitive_rows, Entry};
use crate::unit::{facet_applies, CondAp};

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
