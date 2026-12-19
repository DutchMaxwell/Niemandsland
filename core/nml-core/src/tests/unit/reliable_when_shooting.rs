//! `EPOCH_177_RELIABLE_WHEN_SHOOTING`: AoFS v3.6.1 Saurians, Reliable when Shooting - the model's weapons are Reliable
//! when shooting. From 177 (live in `CURRENT_RULES_EPOCH`) every ranged profile stamps `reliable` (with the log-only `reliable_alias`), whether the rule is
//! printed or granted by the item; melee profiles (`UnitStatic::melee`) and earlier recordings stay unread. RED: the stamp's
//! gate dropped -> the 176 leg reads Reliable; the stamp reaching the melee profiles too -> the Spear reads it.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_177_RELIABLE_WHEN_SHOOTING as REL};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"aofs","faction_folder":"saurians",
    "special_rules":[RULES],"item_grants":[ITEMS],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Bow","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},
               {"name":"Spear","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

fn carrier(rules: &str, items: &str, epoch: u32) -> UnitStatic {
    let header = read_act_header(&HEADER.replace("RULES", rules).replace("ITEMS", items)).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

/// (ranged reliable, ranged alias, melee reliable).
fn reads(us: &UnitStatic) -> (bool, bool, bool) {
    let ranged = us.shoot.iter().find(|s| s.range > 0).expect("the Bow");
    let melee = us.melee.iter().find(|s| s.name == "Spear").expect("the Spear").reliable;
    (ranged.reliable, ranged.reliable_alias, melee)
}

#[test]
fn reliable_when_shooting_makes_the_ranged_weapons_reliable_from_177() {
    let rule = "\"Reliable when Shooting\"";
    for (rules, items) in [(rule, ""), ("", rule)] {
        for ep in [REL, CURRENT_RULES_EPOCH] {
            assert_eq!(reads(&carrier(rules, items, ep)), (true, true, false), "rules [{rules}] items [{items}] at {ep}");
        }
        assert_eq!(reads(&carrier(rules, items, REL - 1)), (false, false, false), "rules [{rules}] items [{items}] at 176");
    }
}

#[test]
fn a_unit_without_the_rule_is_untouched() {
    assert_eq!(reads(&carrier("", "", CURRENT_RULES_EPOCH)), (false, false, false));
}
