//! D7-R12/R10 + R8 — `reinforcement_zone` (where and when a Reinforcement copy lands) and `reinforcement_place_outcome`
//! (the whole copy or the return is lost). Army books 3.6.1, Reinforcement: "At the beginning of the next round after a
//! unit where all models have this rule is destroyed, after Ambushers have been deployed, you may place a new copy of it
//! fully within 9" of any table edge, over 9" away from enemy units."

use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_73_V36};
use crate::deployment::{reinforcement_place_outcome, reinforcement_zone, ReinforcementPlace, AMBUSH_MIN_ENEMY_DIST_M};
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::UnitStatic;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn stat(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let p: Profile = serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4,
        "tough": 1, "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": system, "faction_folder": faction,
        "special_rules": rules}))
    .unwrap();
    UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch)
}

/// Every rules-map entry of the rule (the same list `reinforcement_band_systems_test.gd` walks).
const CARRIERS: [(&str, &str); 12] = [("gf", "ratmen_clans"), ("gf", "soul_snatcher_cults"), ("gff", "ratmen_clans"),
    ("gff", "soul_snatcher_cults"), ("gff", "worker_unions"), ("aof", "ratmen"), ("aof", "volcanic_dwarves"),
    ("aofs", "ratmen"), ("aofs", "merchant_unions"), ("aofs", "volcanic_dwarves"), ("aofr", "ratmen"),
    ("aofr", "volcanic_dwarves")];

#[test]
fn every_carrier_lands_fully_within_9_inches_of_a_table_edge() {
    for (system, faction) in CARRIERS {
        for epoch in [EPOCH_73_V36 - 1, EPOCH_73_V36, CURRENT_RULES_EPOCH] {
            let z = reinforcement_zone(&stat(system, faction, &["Reinforcement"], epoch), 2, epoch);
            assert!((z.edge_m - 9.0 * crate::IN2M).abs() < 1e-12, "{system}/{faction} at {epoch}: {}", z.edge_m);
        }
    }
}

#[test]
fn a_unit_without_a_rules_map_entry_is_no_carrier() {
    for (system, faction, rules) in [("gf", "ratmen_clans", &[][..]), ("aof", "orcs", &["Reinforcement"][..]),
        ("gf", "", &["Reinforcement"][..])] {
        let z = reinforcement_zone(&stat(system, faction, rules, CURRENT_RULES_EPOCH), 2, CURRENT_RULES_EPOCH);
        assert_eq!(z.edge_m, 0.0, "{system}/{faction:?} {rules:?}");
    }
}

#[test]
fn the_enemy_ring_is_the_ambush_9_inches_from_the_v36_epoch() {
    let s = stat("gf", "ratmen_clans", &["Reinforcement"], CURRENT_RULES_EPOCH);
    assert_eq!(reinforcement_zone(&s, 1, EPOCH_73_V36 - 1).ring_m, 0.0, "3.5 named no enemy distance");
    assert_eq!(reinforcement_zone(&s, 1, EPOCH_73_V36).ring_m, AMBUSH_MIN_ENEMY_DIST_M);
    assert_eq!(reinforcement_zone(&s, 1, CURRENT_RULES_EPOCH).ring_m, AMBUSH_MIN_ENEMY_DIST_M);
}

#[test]
fn the_copy_arrives_at_the_beginning_of_the_next_round() {
    let s = stat("gf", "ratmen_clans", &["Reinforcement"], CURRENT_RULES_EPOCH);
    for round in [1, 3, 5] {
        assert_eq!(reinforcement_zone(&s, round, CURRENT_RULES_EPOCH).arrival_round, round + 1);
    }
}

#[test]
fn the_copy_is_the_whole_unit_or_the_return_is_lost() {
    assert_eq!(reinforcement_place_outcome(5, 5), ReinforcementPlace::Arrive);
    assert_eq!(reinforcement_place_outcome(4, 5), ReinforcementPlace::Lost, "a short copy is never placed");
    assert_eq!(reinforcement_place_outcome(0, 5), ReinforcementPlace::Lost, "declined or no room");
}
