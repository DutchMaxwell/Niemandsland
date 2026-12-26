//! `deploy_unit_kind`, the deployment facts the AI placement and the finish are fed. Book text: GF / AoF v3.6 core rules,
//! Strider "may ignore the effects of difficult terrain when moving", Flying "may move through all obstacles and ignore
//! terrain effects"; army books 3.6, Vanguard "after all other units are deployed, may be placed anywhere fully within
//! 9" of its position"; the Skirmish book's 6" coherency chain (beginner's guide p.7), Firefight's 9" from
//! `EPOCH_98_FIREFIGHT_CHAIN` (6" below it).

use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_98_FIREFIGHT_CHAIN};
use crate::deployment::{deploy_unit_kind, DeployUnitKind};
use crate::rules::Registries;
use crate::state::Profile;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn profile(system: &str, faction: &str, rules: &[&str], grants: &[&str]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": system, "faction_folder": faction,
        "special_rules": rules, "item_grants": grants}))
    .unwrap()
}

fn kind_at(system: &str, faction: &str, rules: &[&str], grants: &[&str], epoch: u32) -> DeployUnitKind {
    deploy_unit_kind(&mut Registries::new(&repo_root()), &profile(system, faction, rules, grants), epoch)
}

fn kind(system: &str, faction: &str, rules: &[&str], grants: &[&str]) -> DeployUnitKind {
    kind_at(system, faction, rules, grants, CURRENT_RULES_EPOCH)
}

#[test]
fn book_199_hired_guards_offer_vanguard_placement() {
    let at = |epoch| kind_at("aofs", "hired_guards", &["Vanguard"], &[], epoch);
    assert!(!at(198).vanguard);
    let kind = at(199);
    assert!(kind.vanguard);
    assert_eq!(kind.place_in_in, 9.0);
}

#[test]
fn a_plain_unit_is_nothing_special() {
    let want = DeployUnitKind { ignores_terrain: false, vanguard: false, place_in_in: 9.0, skirmish: false };
    assert_eq!(kind("gf", "dark_brothers", &["Fearless"], &[]), want);
    assert_eq!(kind("aof", "orcs", &[], &[]), want);
}

#[test]
fn strider_and_flying_ignore_terrain_by_their_own_rules() {
    assert!(kind("gf", "dark_brothers", &["Strider"], &[]).ignores_terrain);
    assert!(kind("aof", "high_elves", &["Flying"], &[]).ignores_terrain);
    assert!(kind("gf", "dark_brothers", &["Strider(1)"], &[]).ignores_terrain, "the parenthesised form names the rule");
    assert!(!kind("gf", "dark_brothers", &["Striders"], &[]).ignores_terrain, "a bare prefix is another rule");
    assert!(!kind("gf", "dark_brothers", &[], &["Flying"]).ignores_terrain, "an item grant is not read (the table's has_special_rule)");
}

#[test]
fn vanguard_by_name_where_the_book_fields_it_or_by_its_primitive() {
    let v = kind("gf", "dark_brothers", &["Vanguard"], &[]);
    assert!(v.vanguard);
    assert_eq!(v.place_in_in, 9.0);
    assert!(!kind("gf", "alien_hives", &["Vanguard"], &[]).vanguard, "a book without the entry does not field it");
    assert!(kind("aof", "volcanic_dwarves", &["Drakesworn"], &[]).vanguard, "Drakesworn rides the Vanguard primitive");
    assert!(kind("gf", "soul_snatcher_cults", &[], &["Fanatic"]).vanguard, "an item-granted alias counts");
    assert!(kind("gff", "worker_unions", &["Union Assault"], &[]).vanguard);
    assert!(!kind("gf", "dark_brothers", &["Scout"], &[]).vanguard);
}

#[test]
fn skirmish_is_a_book_chain_of_six_inches_or_less() {
    assert!(kind("aofs", "orcs", &[], &[]).skirmish, "the Skirmish book prints 6\"");
    assert!(!kind("gff", "dark_brothers", &[], &[]).skirmish, "Firefight 3.6 prints 9\"");
    assert!(kind_at("gff", "dark_brothers", &[], &[], EPOCH_98_FIREFIGHT_CHAIN - 1).skirmish, "the recorded 6\" below 98");
    assert!(!kind("gf", "dark_brothers", &[], &[]).skirmish);
    assert!(!kind("aofr", "orcs", &[], &[]).skirmish);
}

#[test]
fn book_199_security_forces_offer_vanguard_placement() {
    let at = |epoch| kind_at("gff", "security_forces", &["Vanguard"], &[], epoch);
    assert!(!at(198).vanguard);
    let kind = at(199);
    assert!(kind.vanguard);
    assert_eq!(kind.place_in_in, 9.0);
}
