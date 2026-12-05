//! The skirmish aura grants (`PENDING_EPOCH_SKIRMISH_AURA_GRANTS`): Ravage Aura (gff Wormhole Daemons of Plague, aofs Rift
//! Daemons of Plague) and Increased Shooting Range with its Aura (gff Elven Jesters) had no skirmish row, so the aura picked
//! nobody and granted nothing. From the epoch they read their sibling's mechanic and pick like the other skirmish auras.
use super::*;
use crate::acts::{EPOCH_113_ZONE_LAYOUT as OLD, PENDING_EPOCH_SKIRMISH_AURA_GRANTS as E};

fn reg() -> Registries { Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))) }

fn unit(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p
}

/// Each aura picks its units from the epoch, as the skirmish text says ("up to 2 friendly units picked before the start
/// of the game"). RED: the rows removed -> nothing picks.
#[test]
fn the_aura_grant_rows_pick_from_the_epoch() {
    assert_eq!(OLD, E - 1, "the old leg is the epoch right below");
    for (system, faction, aura) in [("gff", "wormhole_daemons_of_plague", "Ravage Aura"), ("aofs", "rift_daemons_of_plague", "Ravage Aura"),
        ("gff", "elven_jesters", "Increased Shooting Range Aura")] {
        let p = unit(system, faction, &[aura, "Hero"]);
        assert_eq!(crate::rules::picked_auras(&mut reg(), &p, E), vec![aura.to_string()], "{system} {aura} at {E}");
        assert!(crate::rules::picked_auras(&mut reg(), &p, OLD).is_empty(), "{system} {aura} at {OLD}");
    }
}

/// Ravage Aura grants Ravage(+1) to the bearer's unit from the epoch (one die per model before it strikes, each 6+ a
/// wound). RED: the rows removed -> no Ravage.
#[test]
fn ravage_aura_grants_ravage_from_the_epoch() {
    for (system, faction) in [("gff", "wormhole_daemons_of_plague"), ("aofs", "rift_daemons_of_plague")] {
        let ravage = |e: u32| UnitStatic::build_for(&mut reg(), &unit(system, faction, &["Ravage Aura", "Hero"]), e).ctx.ravage;
        assert_eq!(ravage(E), 1, "{system} at {E}");
        assert_eq!(ravage(OLD), 0, "{system} at {OLD}");
    }
}

/// Increased Shooting Range (+6" range when shooting) and its Aura reach the Elven Jesters' guns from the epoch.
/// RED: the rows removed -> no reach.
#[test]
fn increased_shooting_range_reaches_six_inches_from_the_epoch() {
    for rules in [&["Increased Shooting Range"][..], &["Increased Shooting Range Aura", "Hero"][..]] {
        let reach = |e: u32| UnitStatic::build_for(&mut reg(), &unit("gff", "elven_jesters", rules), e).royal_legion_range_in;
        assert_eq!(reach(E), 6.0, "{rules:?} at {E}");
        assert_eq!(reach(OLD), 0.0, "{rules:?} at {OLD}");
    }
}
