//! D7 (M3, M6) — `reserve_claim`, the one Ambush reserve claim, and `may_ambush_redeploy`.
//! Book text: GF Advanced Rulebook v3.6 (Ambush): "May be set aside before deployment. At the start of any round after
//! the first, may be deployed anywhere over 9" away from enemy units." Army books 3.6: Rapid Ambush "Counts as having
//! Ambush, but may be deployed at the start of any round, including the first"; Surprise Attack "Counts as having
//! Infiltrate"; Ambush Re-Deployment "Once per game, when a unit where all models have this rule ends its activation,
//! you may immediately remove it from the table [...] and deploy it as if it had Ambush at the beginning of the next
//! round" (the unit itself deploys normally).

use crate::acts::CURRENT_RULES_EPOCH;
use crate::deployment::{may_ambush_redeploy, reserve_claim, ReserveClaim};
use crate::rules::Registries;
use crate::state::Profile;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn profile(system: &str, faction: &str, rules: &[&str], grants: &[&str], heroes: &[&[&str]]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": system, "faction_folder": faction,
        "special_rules": rules, "item_grants": grants, "attached_hero_rules": heroes}))
    .unwrap()
}

fn claim(system: &str, faction: &str, rules: &[&str]) -> ReserveClaim {
    reserve_claim(&mut Registries::new(&repo_root()), &profile(system, faction, rules, &[], &[]), CURRENT_RULES_EPOCH)
}

fn alias(rule: &str, counts_as: &str, infiltrate_alias: bool) -> ReserveClaim {
    ReserveClaim { reserve: true, alias: rule.to_string(), counts_as: counts_as.to_string(), infiltrate_alias }
}

#[test]
fn the_three_literal_names_are_set_aside_without_an_alias() {
    for r in ["Ambush", "Infiltrate", "Rapid Ambush", "Scout", "Ambush(1)"] {
        let want = r != "Scout";
        assert_eq!(claim("gf", "dark_brothers", &[r]).reserve, want, "{r}");
        assert_eq!(claim("gf", "dark_brothers", &[r]).alias, "", "{r}: a literal is no alias");
    }
}

#[test]
fn an_alias_claims_by_counts_as_or_a_family_grant() {
    assert_eq!(claim("gf", "alien_hives", &["Surprise Attack"]), alias("Surprise Attack", "Infiltrate", true));
    assert_eq!(claim("aofr", "goblins", &["Surprise Attack"]), alias("Surprise Attack", "Ambush", true));
    assert_eq!(claim("gf", "elven_jesters", &["Infiltrating Precision Strike"]), alias("Infiltrating Precision Strike", "Infiltrate", true));
    assert_eq!(claim("gff", "dwarf_guilds", &["Infiltrate Aura"]), alias("Infiltrate Aura", "Ambush", true));
    assert_eq!(claim("gf", "jackals", &["Ambushing Piercing Shot"]), alias("Ambushing Piercing Shot", "Ambush", false));
    // The literal gate and the alias line are independent: an Infiltrate carrier still names its alias.
    assert_eq!(claim("gf", "alien_hives", &["Infiltrate", "Surprise Attack"]), alias("Surprise Attack", "Infiltrate", true));
    // The first alias names the log line (Ambush primitive first); any Infiltrate-primitive alias sets the ring.
    assert_eq!(claim("gf", "human_inquisition", &["Surprise Attack", "Ambushing Piercing Shot"]),
        alias("Ambushing Piercing Shot", "Ambush", true));
}

#[test]
fn a_rule_that_only_rides_the_ambush_primitive_deploys_normally() {
    assert_eq!(claim("gf", "dao_union", &["Ambush Beacon"]), ReserveClaim::default());
    assert_eq!(claim("gf", "elven_jesters", &["Ambush Re-Deployment"]), ReserveClaim::default());
    // An alias the faction's map does not field claims nothing.
    assert_eq!(claim("gf", "dao_union", &["Surprise Attack"]), ReserveClaim::default());
}

#[test]
fn an_item_granted_rule_counts_as_the_units_own() {
    let mut reg = Registries::new(&repo_root());
    let p = profile("gf", "alien_hives", &["Fearless"], &["Surprise Attack"], &[]);
    assert_eq!(reserve_claim(&mut reg, &p, CURRENT_RULES_EPOCH), alias("Surprise Attack", "Infiltrate", true));
    let p = profile("gf", "dark_brothers", &[], &["Ambush"], &[]);
    assert!(reserve_claim(&mut reg, &p, CURRENT_RULES_EPOCH).reserve);
}

#[test]
fn ambush_redeploy_needs_the_rule_on_every_model_and_an_unspent_use() {
    const R: &str = "Ambush Re-Deployment";
    let unit = profile("gf", "elven_jesters", &[R], &[], &[]);
    assert!(may_ambush_redeploy(&unit, true, false, false, false));
    assert!(!may_ambush_redeploy(&unit, false, false, false, false), "a destroyed unit");
    assert!(!may_ambush_redeploy(&unit, true, true, false, false), "once per game");
    assert!(!may_ambush_redeploy(&unit, true, false, true, false), "already off the table");
    assert!(!may_ambush_redeploy(&unit, true, false, false, true), "an attached hero has no activation of its own");
    assert!(!may_ambush_redeploy(&profile("gf", "elven_jesters", &["Ambush"], &[], &[]), true, false, false, false));
    assert!(may_ambush_redeploy(&profile("gf", "elven_jesters", &[], &[R], &[]), true, false, false, false), "item grant");
    assert!(may_ambush_redeploy(&profile("gf", "elven_jesters", &[R], &[], &[&[R]]), true, false, false, false));
    assert!(
        !may_ambush_redeploy(&profile("gf", "elven_jesters", &[R], &[], &[&["Hero"]]), true, false, false, false),
        "a joined hero without the rule: not ALL models have it"
    );
}
