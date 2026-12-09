//! R-1 (`EPOCH_124_SHRED_STACKS`): a weapon's own Shred and a differently named unit-level extra-wound rule (Warbound, a
//! gf war_disciples Shred alias) are two rules. The book (GF Advanced Rulebook 3.6.0, "Rules priority & stacking
//! effects": "Effects from multiple instances of the same special rule or spell don't stack") keeps only the SAME rule
//! from stacking, so from epoch 124 each unmodified 1 deals both extra wounds. Below it they paid as ONE roll (pinned,
//! replays byte-exact).
use super::super::*;
use crate::acts::{EPOCH_123_PLACE_NO_STACK, EPOCH_124_SHRED_STACKS, EPOCH_73_V36};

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

fn rifle_wounds(id: &str, seed: i64, epoch: u32) -> i64 {
    let header = read_act_header(R1_HEADER).expect("header");
    let mut reg = Registries::new(&repo_root());
    let us = UnitStatic::build_for(&mut reg, header.profiles.get(id).expect(id), epoch);
    let p = [us.shoot[0].clone()];
    // From 3.6.1 (epoch 110) the Warbound family gates on the closest valid target: this shot is at it.
    let mut ctx = us.ctx;
    ctx.target_closest = true;
    let r = resolve_volley_with_tray(&[striker(&p, &[0], &[8], &ctx)], &defender(4, 5), "Target", 10.0, 10.0, true, true,
        true, true, &mut Tray::seeded(seed));
    r.wounds
}

/// A 10" shot (the Warbound gate is open): below epoch 124 the Warbound carrier with a Shred rifle deals exactly the Shred
/// rifle's wounds on every seed - one roll, not two (records stamped 73..=123 replay so).
#[test]
fn a_weapons_shred_and_a_warbound_unit_pay_as_one_roll_below_124() {
    for epoch in [EPOCH_73_V36, EPOCH_123_PLACE_NO_STACK] {
        let (mut shred, mut plain, mut warbound) = (0, 0, 0);
        for seed in 1..=20 {
            let (w, s, p) = (rifle_wounds("warbound_shred", seed, epoch), rifle_wounds("shred", seed, epoch), rifle_wounds("plain", seed, epoch));
            assert_eq!(w, s, "epoch {epoch} seed {seed}: the Warbound carrier adds nothing beside the weapon's Shred");
            shred += s;
            plain += p;
            warbound += rifle_wounds("warbound", seed, epoch);
        }
        assert!(warbound > plain, "the Warbound gate is open at 10\" ({warbound} vs {plain}): the unit rule is live, not absent");
        assert!(shred > plain, "the weapon's Shred pays over the plain rifle ({shred} vs {plain}): the fixture rolls 1s");
    }
}

/// From epoch 124 the two rules stack: on the same dice the Warbound carrier with a Shred rifle deals the plain rifle's
/// wounds plus one extra wound per unmodified 1 for EACH rule (= shred + (shred - plain)); the lone Warbound carrier and
/// the lone Shred rifle are unchanged. RED: drop the `own` pay in `save_batch` -> the carrier equals the Shred rifle.
#[test]
fn from_124_a_weapons_shred_and_a_warbound_unit_both_pay() {
    let mut extra = 0;
    for seed in 1..=20 {
        let e = EPOCH_124_SHRED_STACKS;
        let (w, s, p) = (rifle_wounds("warbound_shred", seed, e), rifle_wounds("shred", seed, e), rifle_wounds("plain", seed, e));
        assert_eq!(w, s + (s - p), "seed {seed}: each 1 pays the weapon's Shred AND Warbound");
        assert_eq!(s, rifle_wounds("shred", seed, EPOCH_123_PLACE_NO_STACK), "seed {seed}: the lone Shred rifle is unchanged");
        assert_eq!(rifle_wounds("warbound", seed, e), rifle_wounds("warbound", seed, EPOCH_123_PLACE_NO_STACK), "seed {seed}: lone Warbound unchanged");
        extra += s - p;
    }
    assert!(extra > 0, "the fixture rolls unmodified 1s");
}
