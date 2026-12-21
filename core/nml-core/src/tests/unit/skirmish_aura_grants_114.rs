//! The skirmish aura grants (`EPOCH_114_SKIRMISH_AURA_GRANTS`): Ravage Aura (gff Wormhole Daemons of Plague, aofs Rift
//! Daemons of Plague) and Increased Shooting Range with its Aura (gff Elven Jesters) had no skirmish row, so the aura picked
//! nobody and granted nothing. From the epoch they read their sibling's mechanic and pick like the other skirmish auras.
use super::*;
use crate::acts::{EPOCH_113_ZONE_LAYOUT as OLD, EPOCH_114_SKIRMISH_AURA_GRANTS as E};

#[test]
fn aura_start_preserves_choices_and_projects_only_missing_grants() {
    let rows = vec![
        ("self".into(), 1, true, [0., 0.]), ("foe".into(), 2, true, [1., 0.]),
        ("dead".into(), 1, false, [1., 0.]), ("near".into(), 1, true, [3., 0.]),
        ("alpha".into(), 1, true, [-3., 0.]), ("far".into(), 1, true, [20., 0.]),
    ];
    let start = |picks, marked: &[&str]| crate::unit::battle_aura_picks(
        "self", "Piercing Charge Aura", picks, 1, [0., 0.], &rows,
        |key, grant| marked.contains(&key) && grant == "Piercing Charge (aura)",
    );
    let first = start(vec!["far".into()], &["far"]);
    assert_eq!(first.picks, ["far", "alpha"]);
    assert_eq!(first.grant, "Piercing Charge (aura)");
    assert_eq!(first.add, ["alpha"]);
    let again = start(first.picks, &["far", "alpha"]);
    assert_eq!(again.picks, ["far", "alpha"]);
    assert!(again.add.is_empty());
    assert_eq!(start(vec!["alpha".into()], &[]).picks, ["alpha", "near"]);
}

/// GFF / AoFS 3.6.1 "<X> Aura" ("up to 2 friendly units picked before the start of the game"):
/// an owner pick list longer than 2 keeps the first 2 picks, grants only those 2, and logs each dropped pick.
#[test]
fn aura_start_caps_owner_picks_at_two_and_logs_dropped_picks() {
    let rows = vec![
        ("self".into(), 1, true, [0., 0.]),
        ("near".into(), 1, true, [3., 0.]),
        ("alpha".into(), 1, true, [-3., 0.]),
        ("far".into(), 1, true, [20., 0.]),
    ];
    let plan = crate::unit::battle_aura_picks(
        "self", "Piercing Charge Aura",
        vec!["far".into(), "alpha".into(), "near".into()],
        1, [0., 0.], &rows, |_, _| false,
    );
    assert_eq!(plan.picks, ["far", "alpha"], "keeps the first two owner picks");
    assert_eq!(plan.add, ["far", "alpha"], "grants only the kept two picks");
    assert_eq!(plan.log.len(), 1, "one log line per dropped pick: {:?}", plan.log);
    assert!(
        plan.log[0].contains("Piercing Charge Aura") && plan.log[0].contains("near"),
        "log line names the aura and the dropped pick: {:?}",
        plan.log
    );

    let two = crate::unit::battle_aura_picks(
        "self", "Piercing Charge Aura",
        vec!["far".into(), "alpha".into()],
        1, [0., 0.], &rows, |_, _| false,
    );
    assert!(two.log.is_empty(), "two picks emit no drop log: {:?}", two.log);
}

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
