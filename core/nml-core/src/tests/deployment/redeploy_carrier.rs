//! `redeploy_carrier`, the table's carrier read (`redeploy_carrier_of` + its two `RulesRegistry` reads) as one core
//! answer: the host leg must equal `unit::unit_rule_active` / `unit::re_deployment_max_units_of` (the stamps behind
//! `UnitStatic.re_deployment_max_units`), the hero leg the first living attached hero whose list carries the rule in
//! the `redeploy_carrier_of` order (solo_controller.gd:8760-8762), `(-1, 0)` when nobody does. Book text: 3.6.1 army
//! books, Re-Deployment "you may remove up to two friendly units from the table and deploy them again".

use crate::acts::CURRENT_RULES_EPOCH;
use crate::deployment::redeploy_carrier;
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::{re_deployment_max_units_of, unit_rule_active};

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn profile(system: &str, faction: &str, rules: &[&str], heroes: &[Vec<String>]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": system, "faction_folder": faction,
        "special_rules": rules, "attached_hero_rules": heroes}))
    .unwrap()
}

#[test]
fn the_door_agrees_with_the_internal_carrier_reads() {
    let reg = &mut Registries::new(&repo_root());
    let epoch = CURRENT_RULES_EPOCH;
    // The host leg IS the internal read: member 0 exactly where `unit_rule_active` says the unit carries the rule,
    // and `max_units` exactly what the `UnitStatic` stamp computes (the entry's own `max_units`, 2 here).
    for (system, faction, rules) in [("gf", "dark_brothers", vec!["Re-Deployment".to_string()]),
            ("gf", "alien_hives", vec!["Re-Deployment".to_string()]), ("aof", "orcs", vec!["Re-Deployment".to_string()]),
            ("gf", "dark_brothers", vec!["Fearless".to_string()])] {
        let p = profile(&system, &faction, &rules.iter().map(String::as_str).collect::<Vec<_>>(), &[]);
        let active = unit_rule_active(reg, &p, "Re-Deployment");
        let (member, max_units) = redeploy_carrier(reg, &p, epoch);
        assert_eq!(member, if active { 0 } else { -1 }, "{system}/{faction} {rules:?}: the door names the host where the internal read does");
        if active {
            assert_eq!(max_units, re_deployment_max_units_of(reg, &p, epoch), "{system}/{faction}: the cap is the stamped read");
        } else {
            assert_eq!((member, max_units), (-1, 0), "{system}/{faction} {rules:?}: nobody carries");
        }
    }
    // A hero carrier: the door walks `attached_hero_rules` (ALIVE heroes only, attach order) and reports its index;
    // the cap comes off the carrier's entry ungated, like the table's `RulesRegistry.unit_param(carrier, ...)` read.
    let joined_heroes: Vec<Vec<String>> = vec![vec![], vec!["Re-Deployment".into()], vec!["Hero".into(), "Re-Deployment".into()]];
    let joined = profile("gf", "dark_brothers", &["Fearless"], &joined_heroes);
    assert_eq!(redeploy_carrier(reg, &joined, epoch), (2, 2), "the second living attached hero carries it");
    let none_heroes: Vec<Vec<String>> = vec![vec![], vec![]];
    let none = profile("gf", "dark_brothers", &["Fearless"], &none_heroes);
    assert_eq!(redeploy_carrier(reg, &none, epoch), (-1, 0), "living heroes without the rule do not carry it");
    let aof_heroes: Vec<Vec<String>> = vec![vec!["Re-Deployment".into()]];
    let aof_joined = profile("aof", "orcs", &[], &aof_heroes);
    assert_eq!(redeploy_carrier(reg, &aof_joined, epoch), (-1, 0), "a book without the entry fields no carrier");
    // The host comes first, as the old walk did: its own rule wins over a carrying hero.
    let both_heroes: Vec<Vec<String>> = vec![vec!["Re-Deployment".into()]];
    let both = profile("gf", "dark_brothers", &["Re-Deployment"], &both_heroes);
    assert_eq!(redeploy_carrier(reg, &both, epoch).0, 0, "the host leg answers first");
}