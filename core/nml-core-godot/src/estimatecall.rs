//! Table/extension marshalling for the AI estimate's weapon-rule facts (`nml_core::estimate`).

use godot::prelude::*;

use nml_core::estimate::{EstimateUnit, Fields};
use nml_core::rules::Entry;

use crate::plain;

/// One table profile as ordered fields, keeping key order and int/float/bool/string types.
pub(crate) fn fields_of(d: &VarDictionary) -> Fields {
    Fields(
        d.iter_shared()
            .map(|(k, v)| (plain::text(&k), crate::mvcall::flat(&v)))
            .collect(),
    )
}

/// Apply a stamp result to the live table dictionary in place: erase removed keys, then write only
/// the fields whose value changed (untouched values keep their original Variant and position).
pub(crate) fn apply_fields(d: &mut VarDictionary, before: &Fields, after: &Fields) {
    for (k, _) in &before.0 {
        if !after.has(k) {
            d.remove(k.as_str());
        }
    }
    for (k, v) in &after.0 {
        if before.get(k) != Some(v) {
            d.set(k.as_str(), &plain::variant_of(v));
        }
    }
}

/// The estimate unit view: the rule names the table's lookups read, the raw printed lines Ferocious
/// matches exactly, flattened item grants, living model count and whether the system book is absent.
pub(crate) fn unit_of(view: &VarDictionary) -> EstimateUnit {
    let special = view
        .get("special_rules")
        .map(|v| plain::any_array(&v))
        .unwrap_or_default();
    let mut names = Vec::new();
    let mut printed = Vec::new();
    for v in special.iter_shared() {
        match v.try_to::<VarDictionary>() {
            Ok(d) => {
                names.push(d.get("name").map(|n| n.to_string()).unwrap_or_default());
                printed.push(String::new());
            }
            Err(_) => {
                let s = v.to_string();
                names.push(s.clone());
                printed.push(s);
            }
        }
    }
    let grant_values = view
        .get("item_grants")
        .map(|v| plain::any_array(&v))
        .unwrap_or_default();
    let mut grants = Vec::new();
    for list in grant_values.iter_shared() {
        if matches!(
            list.get_type(),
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
        ) {
            grants.extend(plain::any_array(&list).iter_shared().map(|v| v.to_string()));
        } else {
            grants.push(list.to_string());
        }
    }
    EstimateUnit {
        printed,
        names,
        grants,
        alive: view.get("alive").map_or(0, |v| plain::int(&v)),
        book_empty: view.get("book_empty").is_some_and(|v| plain::flag(&v)),
    }
}

/// Read one rule entry through the table's own `RulesRegistry.lookup` callback (system/faction aliases
/// and probe books included). An empty dictionary is the table's absent answer.
pub(crate) fn lookup_entry(lookup: &Callable, name: &str) -> Option<Entry> {
    let v = lookup.call(&[GString::from(name).to_variant()]);
    let d = v.try_to::<VarDictionary>().ok()?;
    if d.is_empty() {
        None
    } else {
        Some(crate::registry_entry(&d))
    }
}
