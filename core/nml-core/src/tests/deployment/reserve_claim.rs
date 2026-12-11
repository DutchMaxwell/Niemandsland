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
    ReserveClaim { reserve: true, alias: rule.to_string(), counts_as: counts_as.to_string(), infiltrate_alias, ..Default::default() }
}

/// Army books 3.6 Rapid Ambush: "Counts as having Ambush, but may be deployed at the start of any round, including the
/// first". The exact name, own or item-granted, rating stripped; a name that only starts with it is another rule.
#[test]
fn rapid_ambush_is_flagged_by_its_exact_name_own_or_granted() {
    let mut reg = Registries::new(&repo_root());
    for (rules, grants, want) in [
        (&["Rapid Ambush"][..], &[][..], true),
        (&[], &["Rapid Ambush"], true),
        (&["Rapid Ambush(1)"], &[], true),
        (&[" Rapid Ambush "], &[], true),
        (&["Ambush"], &[], false),
        (&["Infiltrate"], &[], false),
        (&["Rapid Ambushers"], &[], false),
    ] {
        let c = reserve_claim(&mut reg, &profile("gf", "dark_brothers", rules, grants, &[]), CURRENT_RULES_EPOCH);
        assert_eq!(c.rapid, want, "{rules:?} {grants:?}");
        assert!(!want || c.reserve, "{rules:?}: Rapid Ambush counts as having Ambush");
    }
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

/// D7 (D4): the withdrawal returns "at the beginning of the next round" and only when the rule may be used now.
#[test]
fn an_ambush_redeploy_withdrawal_returns_next_round() {
    use crate::deployment::ambush_redeploy_return_round as due;
    const R: &str = "Ambush Re-Deployment";
    let unit = profile("gf", "elven_jesters", &[R], &[], &[]);
    assert_eq!(due(&unit, true, false, false, false, 2), 3, "round 2 -> back at the start of round 3");
    assert_eq!(due(&unit, true, true, false, false, 2), 0, "once per game: no second withdrawal");
    assert_eq!(due(&unit, true, false, true, false, 2), 0, "already off the table");
    assert_eq!(due(&profile("gf", "elven_jesters", &[R], &[], &[&["Hero"]]), true, false, false, false, 4), 0);
}

/// D7 (D4): the Reinforcement judge. Army books 3.6: "When a unit where all models have this rule is Shaken or fully
/// destroyed, you may remove it from the table as destroyed and place a new copy of it [...] this rule doesn't apply to
/// the new copy of the unit."
#[test]
fn the_reinforcement_judge_names_the_first_unmet_condition() {
    use crate::deployment::{reinforcement_refusal as judge, ReinforcementRefusal as R};
    let v = |r: &[&str]| r.iter().map(|s| s.to_string()).collect::<Vec<String>>();
    let (rule, plain) = (v(&["Reinforcement"]), v(&["Fearless"]));
    assert_eq!(judge(&rule, &[], false, false, true, false), None, "a Shaken carrier may");
    assert_eq!(judge(&rule, &[], false, false, false, true), None, "a destroyed carrier may");
    assert_eq!(judge(&rule, &[], false, false, false, false), Some(R::NotShakenNorDestroyed));
    assert_eq!(judge(&plain, &[], false, false, true, false), Some(R::NoRule));
    assert_eq!(judge(&v(&["Reinforcement Aura"]), &[], false, false, true, false), Some(R::NoRule), "exact name only");
    assert_eq!(judge(&v(&[" Reinforcement "]), &[], false, false, true, false), None, "a padded line is the rule");
    assert_eq!(judge(&rule, &[rule.clone(), plain.clone()], false, false, true, false), Some(R::HeroLacks(1)));
    assert_eq!(judge(&rule, std::slice::from_ref(&rule), false, false, true, false), None, "a joined hero with the rule");
    assert_eq!(judge(&rule, &[], true, true, true, false), Some(R::OnTheWay), "its copy is due: named before spent");
    assert_eq!(judge(&rule, &[], false, true, true, false), Some(R::Spent));
    assert_eq!(judge(&plain, std::slice::from_ref(&plain), true, true, false, false), Some(R::NoRule), "the rule is checked first");
}

/// The golden of the twin sweep (`test/one_core/reserve_claim_twin_test.gd`, 5,744 cases, 0 differences against the
/// table's five GDScript claim twins): every rule name every unit of every GF and AoF army book carries
/// (`test/fixtures/book_rule_carriers_v36.json`), under every system of the family. These are exactly the names that
/// claim the reserve as an ALIAS; every other name claims nothing (the three literals aside). It outlives the twins.
#[test]
fn the_army_book_sweep_claims_exactly_the_golden_aliases() {
    const GOLDEN: [&str; 22] = [
        "aof/goblins/Surprise Attack", "aof/halflings/Surprise Attack", "aof/mummified_undead/Surprise Attack",
        "aofr/goblins/Surprise Attack", "aofr/halflings/Surprise Attack", "aofr/mummified_undead/Surprise Attack",
        "aofs/goblins/Surprise Attack", "aofs/halflings/Surprise Attack",
        "gf/alien_hives/Surprise Attack", "gf/elven_jesters/Ambushing Piercing Shot",
        "gf/elven_jesters/Infiltrating Precision Strike", "gf/human_inquisition/Surprise Attack",
        "gf/jackals/Ambushing Piercing Shot", "gf/rebel_guerrillas/Ambushing Piercing Shot",
        "gf/robot_legions/Ambushing Piercing Shot",
        "gff/dwarf_guilds/Infiltrate Aura", "gff/elven_jesters/Ambushing Piercing Shot",
        "gff/elven_jesters/Infiltrating Precision Strike", "gff/human_inquisition/Surprise Attack",
        "gff/jackals/Ambushing Piercing Shot", "gff/rebel_guerrillas/Ambushing Piercing Shot",
        "gff/robot_legions/Ambushing Piercing Shot",
    ];
    let text = std::fs::read_to_string(format!("{}/test/fixtures/book_rule_carriers_v36.json", repo_root())).unwrap();
    let books: serde_json::Value = serde_json::from_str(&text).unwrap();
    let mut reg = Registries::new(&repo_root());
    let (mut claimers, mut cases) = (Vec::new(), 0);
    for (family, systems) in [("gf", ["gf", "gff"].as_slice()), ("aof", ["aof", "aofs", "aofr"].as_slice())] {
        for (faction, names) in books[family].as_object().unwrap() {
            for system in systems {
                for n in names.as_array().unwrap().iter().filter_map(|v| v.as_str()) {
                    let c = reserve_claim(&mut reg, &profile(system, faction, &[n], &[], &[]), CURRENT_RULES_EPOCH);
                    cases += 1;
                    if ["Ambush", "Infiltrate", "Rapid Ambush"].contains(&n) {
                        assert!(c.reserve && c.alias.is_empty(), "{system}/{faction}/{n}");
                        continue;
                    }
                    assert_eq!(c.reserve, !c.alias.is_empty(), "{system}/{faction}/{n}");
                    assert_eq!(c.infiltrate_alias, c.reserve && n != "Ambushing Piercing Shot", "{system}/{faction}/{n}");
                    if c.reserve {
                        claimers.push(format!("{system}/{faction}/{n}"));
                    }
                }
            }
        }
    }
    claimers.sort();
    assert!(cases > 2000, "the sweep read the fixture ({cases} cases)");
    assert_eq!(claimers, GOLDEN);
}
