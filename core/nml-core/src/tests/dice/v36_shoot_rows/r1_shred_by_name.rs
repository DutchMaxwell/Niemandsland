//! R-1 (OPEN DEFECT, pinned as it is today): a weapon's own Shred and a differently named unit-level extra-wound rule
//! (Warbound, a gf war_disciples Shred alias) pay as ONE roll in the core: the unit rule adds nothing beside the
//! weapon's Shred. The book (GF Advanced Rulebook 3.6.0, "Rules priority & stacking effects") stacks only differently
//! named rules, so this pin records today's behaviour until the fix lands; it replaces the table's
//! `test/v36/r1_shred_by_name_test.gd`, which drove the deleted table save batch.
use super::super::*;
use crate::acts::EPOCH_73_V36;

const R1_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "warbound_shred":{"unit_id":"warbound_shred","name":"Warbound Shred","quality":4,"defense":3,"tough":1,
    "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,
    "game_system":"gf","faction_folder":"war_disciples","special_rules":["Warbound"],
    "item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":8,"count":1,"ap":0,"rules":["Shred"]}]},
  "warbound":{"unit_id":"warbound","name":"Warbound","quality":4,"defense":3,"tough":1,
    "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,
    "game_system":"gf","faction_folder":"war_disciples","special_rules":["Warbound"],
    "item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":8,"count":1,"ap":0,"rules":[]}]},
  "shred":{"unit_id":"shred","name":"Shred","quality":4,"defense":3,"tough":1,
    "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,
    "game_system":"gf","faction_folder":"war_disciples","special_rules":[],
    "item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":8,"count":1,"ap":0,"rules":["Shred"]}]},
  "plain":{"unit_id":"plain","name":"Plain","quality":4,"defense":3,"tough":1,
    "wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,
    "game_system":"gf","faction_folder":"war_disciples","special_rules":[],
    "item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":8,"count":1,"ap":0,"rules":[]}]}}}"#;

fn rifle_wounds(id: &str, seed: i64) -> i64 {
    let header = read_act_header(R1_HEADER).expect("header");
    let mut reg = Registries::new(&repo_root());
    let us = UnitStatic::build_for(&mut reg, header.profiles.get(id).expect(id), EPOCH_73_V36);
    let p = [us.shoot[0].clone()];
    let r = resolve_volley_with_tray(&[striker(&p, &[0], &[8], &us.ctx)], &defender(4, 5), "Target", 10.0, 10.0, true, true,
        true, true, &mut Tray::seeded(seed));
    r.wounds
}

/// A 10" shot (the Warbound gate is open): the weapon's Shred pays over the plain rifle, and the Warbound carrier with the
/// same Shred rifle deals exactly the Shred rifle's wounds on every seed - one roll, not two.
#[test]
fn a_weapons_shred_and_a_warbound_unit_pay_as_one_roll_today() {
    let (mut shred, mut plain, mut warbound) = (0, 0, 0);
    for seed in 1..=20 {
        let (w, s, p) = (rifle_wounds("warbound_shred", seed), rifle_wounds("shred", seed), rifle_wounds("plain", seed));
        assert_eq!(w, s, "seed {seed}: the Warbound carrier adds nothing beside the weapon's Shred today");
        shred += s;
        plain += p;
        warbound += rifle_wounds("warbound", seed);
    }
    assert!(warbound > plain, "the Warbound gate is open at 10\" ({warbound} vs {plain}): the unit rule is live, not absent");
    assert!(shred > plain, "the weapon's Shred pays over the plain rifle ({shred} vs {plain}): the fixture rolls 1s");
}
