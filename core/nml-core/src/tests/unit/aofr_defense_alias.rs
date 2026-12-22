//! `PENDING_EPOCH_AOFR_DEFENSE_ALIAS` (AoF: Regiments army books 3.6.1): the Regiments `Defense(X)` is the old Armor rule
//! under a new name, "Counts as having Defense X+" (it keeps Armor's rule id), while every other system's `Defense(X)`
//! stays the Shielded kind, "+X to Defense rolls". From the epoch an aofr carrier saves on X+ and the battle log names
//! the rule `Defense`; one epoch below, and in AoF at the epoch, the old +X read stays byte-identical.
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_DEFENSE_ALIAS as NEW;

const OLD: u32 = NEW - 1;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":6,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"dwarves",
    "special_rules":["Defense(3)"],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Axe","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

/// A five-model Defense 6+ carrier of `Defense(3)` in `system`'s dwarves book, built at `epoch`.
fn carrier(system: &str, epoch: u32) -> Ctx {
    let header = read_act_header(&HEADER.replace("SYS", system)).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch).ctx
}

/// The armor line the volley says for the carrier (empty when it says none).
fn armor_line(ctx: &Ctx) -> Vec<String> {
    let mut tray = crate::dice::Tray::supplied(vec![]);
    crate::dice::say_armor(&mut tray, ctx, "Carrier");
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// AoFR army books 3.6.1, Defense: "Counts as having Defense X+." From the epoch the carrier saves on 3+ and the log says
/// so by the rule's own name; no Shielded +3 rides on top.
#[test]
fn an_aofr_defense_rule_sets_the_save_from_the_epoch() {
    let new = carrier("aofr", NEW);
    assert_eq!((new.defense, new.shielded_rating), (3, 0), "aofr at {NEW}: Defense 3+, no +X");
    assert_eq!(armor_line(&new), vec!["Carrier has Defense(3): counts as Defense 3+".to_string()]);
}

/// One epoch below, the old read: printed Defense 6+, the rating folds +3 as the Shielded kind, no armor line.
#[test]
fn an_aofr_defense_rule_keeps_the_old_bonus_below_the_epoch() {
    let old = carrier("aofr", OLD);
    assert_eq!((old.defense, old.shielded_rating), (6, 3), "aofr at {OLD}");
    assert!(armor_line(&old).is_empty());
}

/// AoF 3.6.1, Defense: "This model gets +X to Defense rolls." The sibling keeps the Shielded read at the epoch.
#[test]
fn an_aof_defense_rule_stays_a_bonus_at_the_epoch() {
    for epoch in [OLD, NEW] {
        let aof = carrier("aof", epoch);
        assert_eq!((aof.defense, aof.shielded_rating), (6, 3), "aof at {epoch}");
        assert!(armor_line(&aof).is_empty());
    }
}
