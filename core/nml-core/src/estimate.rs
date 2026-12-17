//! The AI estimate's weapon-rule stamp (`AiEv.stamp_sergeant`) and its small rule facts.
//!
//! The estimate reads the same rules the dice path reads, but the table builds its profiles as plain
//! dictionaries. These functions are pure: the caller supplies the live table lookup, so probe books and
//! system/faction aliases stay the table's own (`RulesRegistry.lookup`).

use serde_json::Value;

use crate::acts::{rule_on, EPOCH_72_PLAYTEST_RULES};
use crate::rules::{primitive_rows, Entry};
use crate::unit::facet_applies;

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
