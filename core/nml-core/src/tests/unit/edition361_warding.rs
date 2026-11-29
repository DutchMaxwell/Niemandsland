//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): Warding, Knightborn and Angelic Blessing ignore non-spell wounds on 6+ while
//! the unit has not activated and moved this round - no longer "shot / charged from over 9"/6"" (`Ctx::regen_gap_shut`). The
//! spell leg is unchanged. RED: the `unmoved` rows removed -> the 110 stamp reads false and the near shot stays shut.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::dice::{resolve_shooting_with_tray, Tray};

fn ctx(system: &str, faction: &str, rule: &str, epoch: u32) -> Ctx {
    let tpl = r#"{"kind":"header","knobs":{},"profiles":{
      "kb":{"unit_id":"kb","name":"Squad","quality":4,
        "defense":4,"tough":1,"wounds_max":[1,1,1,1],"model_count":4,"caster_value":0,
        "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
        "special_rules":["RULE"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#
        .replace("SYS", system).replace("FAC", faction).replace("RULE", rule);
    let header = read_act_header(&tpl).expect("header");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("kb").expect("kb"), epoch).ctx
}

const CARRIERS: [(&str, &str, &str); 3] =
    [("gf", "knight_brothers", "Knightborn"), ("gf", "knight_brothers", "Warding"), ("aof", "kingdom_of_angels", "Angelic Blessing")];

#[test]
fn from_361_the_six_plus_leg_holds_while_unmoved_at_any_distance() {
    for (sys, fac, rule) in CARRIERS {
        let c = ctx(sys, fac, rule, PENDING_EPOCH_EDITION_361);
        assert!(c.regen_gate_unmoved, "{sys}/{fac} {rule} stamps the 3.6.1 gate");
        let (unmoved, moved) = (Ctx { moved_round: 1, act_moved_round: 1, round: 2, ..c }, Ctx { moved_round: 2, act_moved_round: 2, round: 2, ..c });
        assert_eq!((unmoved.regen_gap_shut(3.0, 9.0), unmoved.regen_gap_shut(12.0, 9.0)), (false, false), "{rule}: unmoved, open");
        assert_eq!((moved.regen_gap_shut(3.0, 9.0), moved.regen_gap_shut(12.0, 9.0)), (true, true), "{rule}: moved, shut");
        let old = ctx(sys, fac, rule, EPOCH_109_SKIRMISH_SHOT_MODS);
        assert!(!old.regen_gate_unmoved);
        assert_eq!((old.regen_gap_shut(3.0, 9.0), old.regen_gap_shut(12.0, 9.0)), (true, false), "{rule} at 109: the 9\" gap");
    }
}

/// The volley's Warding verdict line against the Knightborn squad, last moved in `moved_round` of round 2, shot from 3".
fn verdict(moved_round: i64) -> String {
    let def = Ctx { moved_round, act_moved_round: moved_round, round: 2, models: 4, ..ctx("gf", "knight_brothers", "Knightborn", PENDING_EPOCH_EDITION_361) };
    let att = Ctx { quality: 2, ..Default::default() };
    let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 12, count: 1, ..Default::default() }];
    let r = resolve_shooting_with_tray(&rifle, &[0], &[12], &att, &def, 3.0, &mut Tray::seeded(5));
    r.log.iter().find(|l| l.starts_with("Warding:")).cloned().unwrap_or_default()
}

#[test]
fn from_361_the_verdict_line_names_the_not_moved_state() {
    assert!(verdict(1).contains("ignores wounds on 6+ (has not activated and moved this round)"), "{}", verdict(1));
    assert!(verdict(2).contains("no 6+ ignore") && verdict(2).contains("activated and moved this round"), "{}", verdict(2));
}
