//! `terrain::majority_in_cover` and `unit::chain_holder` — the cover read and the joined chain's model holder the table
//! asks through `NmlCore.cover_majority_in` / `rules_chain_holder` (GF/AoF Advanced Rulebook v3.6.0 p.12 Cover Terrain).
use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::terrain::{majority_in_cover, FOREST, NONE, RUINS};
use crate::unit::{chain_holder, rules_holder};

/// Cover from x = 0 on: forest, ruins from x = 1 m on.
fn board(p: [f32; 3]) -> i32 {
    if p[0] >= 1.0 { RUINS } else if p[0] >= 0.0 { FOREST } else { NONE }
}

#[test]
fn a_squad_is_in_cover_when_most_of_its_bases_are_fully_inside() {
    let r = [0.016; 3];
    assert!(majority_in_cover(&[[0.1, 0.0, 0.0], [0.2, 0.0, 0.0], [-0.5, 0.0, 0.0]], &r, 3, board), "two of three");
    assert!(!majority_in_cover(&[[0.1, 0.0, 0.0], [-0.2, 0.0, 0.0], [-0.5, 0.0, 0.0]], &r, 3, board), "one of three");
    assert!(!majority_in_cover(&[[0.1, 0.0, 0.0], [-0.2, 0.0, 0.0]], &r[..2], 2, board), "half is no majority");
    // A base whose centre stands inside but whose rim crosses the edge is not FULLY inside.
    assert!(!majority_in_cover(&[[0.01, 0.0, 0.0], [0.005, 0.0, 0.0], [0.5, 0.0, 0.0]], &r, 3, board), "two straddle");
    assert!(majority_in_cover(&[[1.5, 0.0, 0.0], [0.5, 0.0, 0.0]], &[0.016], 2, board), "ruins count, a missing radius is the default base");
    assert!(!majority_in_cover(&[], &[], 3, board), "no living model");
}

#[test]
fn a_unit_built_with_one_model_reads_its_centre() {
    assert!(majority_in_cover(&[[0.01, 0.0, 0.0]], &[0.05], 1, board), "mostly inside: the centre");
    assert!(!majority_in_cover(&[[-0.01, 0.0, 0.0]], &[0.05], 1, board));
    // The last survivor of a squad is still a multi-model unit: its whole base must be inside.
    assert!(!majority_in_cover(&[[0.01, 0.0, 0.0]], &[0.05], 5, board));
    assert!(majority_in_cover(&[[0.1, 0.0, 0.0]], &[0.05], 5, board));
}

#[test]
fn the_holder_is_the_host_until_its_models_are_gone() {
    assert_eq!(chain_holder(3, [1, 1], EPOCH_73_V36), Some(0), "a living host holds");
    assert_eq!(chain_holder(0, [0, 2, 1], EPOCH_73_V36), Some(2), "the first living hero");
    assert_eq!(chain_holder(0, [0, 0], EPOCH_73_V36), None, "nobody left");
    assert_eq!(chain_holder(0, [], EPOCH_73_V36), None);
    assert_eq!(chain_holder(0, [1], EPOCH_72_PLAYTEST_RULES), Some(0), "below the epoch the host, always");
}

/// GF / AoF Core Rules v3.6.1 p. 2, Hero: the printed rules that answer for a joined unit are those of the member that holds its models.
#[test]
fn the_printed_rules_come_from_the_member_that_stands() {
    let e = crate::acts::EPOCH_199_MARK_GRANTS;
    for system in ["gf", "aof", "gff", "aofs"] {
        assert_eq!(rules_holder(system, 1, [1, 1], e), 0, "{system}: one model of the squad lives");
        assert_eq!(rules_holder(system, 0, [0, 1], e), 2, "{system}: the first living Hero");
        assert_eq!(rules_holder(system, 0, [0, 0], e), 0, "{system}: nobody left");
        assert_eq!(rules_holder(system, 0, [1], e - 1), 0, "{system}: below the epoch the host");
    }
    assert_eq!(rules_holder(crate::regiment::REGIMENTS, 0, [1], e), 0, "AoF: Regiments keeps the host");
}

/// Melee Shrouding is counted on the living models: with the squad gone its Hero alone answers. Right before and after.
#[test]
fn the_shrouding_of_a_fallen_squad_protects_its_hero_no_longer() {
    use crate::unit::{captured_melee_shroud, TableMember};
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let member = |rules: &[&str], alive: i64| TableMember { alive, p: serde_json::from_value(serde_json::json!({
        "unit_id": "u", "name": "U", "game_system": "gf", "faction_folder": "dark_brothers", "special_rules": rules })).unwrap() };
    let mut on = |squad: &[&str], hero: &[&str], alive| captured_melee_shroud(&mut reg, &member(squad, alive), &[member(hero, 1)], 199).is_some();
    let rule = &["Melee Shrouding"][..];
    assert_eq!([on(rule, &["Hero"], 0), on(rule, &["Hero"], 3)], [false, true], "the squad prints it");
    assert_eq!([on(&[], rule, 0), on(&[], rule, 3)], [true, false], "the Hero prints it");
}
