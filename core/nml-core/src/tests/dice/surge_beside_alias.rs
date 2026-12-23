//! `EPOCH_199_MARK_GRANTS` — a weapon's own Surge and a differently named rule that pays an extra hit on a 6 (Ferocious) are
//! two rules: both pay (GF Advanced Rules v3.6.1, only instances of the SAME rule do not stack), and the closest-enemy
//! condition belongs to Ferocious alone, never to the weapon. RED before: one extra hit at the closest enemy, none elsewhere.
use super::*;
use crate::rules::Registries;
use crate::unit::UnitStatic;
use crate::acts::{EPOCH_198_GRANT_SCOPE as BELOW, EPOCH_199_MARK_GRANTS as FROM};
use crate::combat::profile_ev;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "both":{"unit_id":"both","name":"Both","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"aof","faction_folder":"orcs","special_rules":["Ferocious"],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":12,"count":1,"ap":0,"rules":["Surge"]},
      {"name":"Blade","range":0,"attacks":12,"count":1,"ap":0,"rules":["Surge"]}]},
  "weapon_only":{"unit_id":"weapon_only","name":"Weapon only","quality":4,"defense":3,"tough":1,"wounds_max":[1],
    "model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"orcs","special_rules":[],
    "item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":12,"count":1,"ap":0,"rules":["Surge"]},
      {"name":"Blade","range":0,"attacks":12,"count":1,"ap":0,"rules":["Surge"]}]}}}"#;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn unit(id: &str, epoch: u32) -> UnitStatic {
    let header = read_act_header(HEADER).expect("header");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get(id).expect(id), epoch)
}

/// (extra hits per unmodified 6, log): the hit dice decide the successes, the save dice count every hit.
fn extras(r: &ShootResult) -> i64 {
    let sixes = r.rolls[0].faces.iter().filter(|&&f| f == 6).count() as i64;
    let successes = r.rolls[0].faces.iter().filter(|&&f| f >= 4).count() as i64;
    assert!(sixes > 0, "the seed must roll a 6: {:?}", r.rolls[0].faces);
    let extra = r.rolls[1].count - successes;
    assert_eq!(extra % sixes, 0, "{extra} extra hits from {sixes} sixes: {r:?}");
    extra / sixes
}

fn shot(id: &str, epoch: u32, closest: bool) -> ShootResult {
    let us = unit(id, epoch);
    let att = Ctx { target_closest: closest, ..us.ctx.clone() };
    let p = [us.shoot[0].clone()];
    resolve_volley_with_tray(
        &[striker(&p, &[0], &[12], &att)], &defender(4, 5), "Target", 12.0, 12.0, true, true, true, true, &mut Tray::seeded(9),
    )
}

fn strike(id: &str, epoch: u32, charging: bool, closest: bool) -> ShootResult {
    let us = unit(id, epoch);
    let att = Ctx { target_closest: closest, ..us.ctx.clone() };
    let p = [us.melee[0].clone()];
    resolve_melee_leg(
        &[striker(&p, &[0], &[12], &att)], &defender(4, 5), "Target", charging, true, true, false,
        if charging { 7.0 } else { 0.0 }, false, false, false, false, false, &mut Tray::seeded(9),
    )
}

fn said(r: &ShootResult, what: &str) -> bool {
    r.log.iter().any(|l| l.contains(what))
}

#[test]
fn a_shot_pays_the_weapons_surge_everywhere_and_ferocious_on_top_at_the_closest_enemy() {
    let (near, far) = (shot("both", FROM, true), shot("both", FROM, false));
    assert_eq!((extras(&near), extras(&far)), (2, 1), "near {near:?} far {far:?}");
    assert!(said(&near, "Ferocious: shot at the closest enemy") && said(&near, "the weapon's own Surge"), "{:?}", near.log);
    assert!(!said(&far, "Ferocious") && said(&far, "the weapon's own Surge"), "{:?}", far.log);
    assert_eq!((extras(&shot("both", BELOW, true)), extras(&shot("both", BELOW, false))), (1, 0), "recorded games stay");
    assert_eq!(extras(&shot("weapon_only", FROM, false)), 1, "a weapon's Surge alone is unchanged");
}

#[test]
fn a_charge_pays_both_at_the_closest_enemy_and_a_strike_back_the_weapons_surge() {
    let (near, far) = (strike("both", FROM, true, true), strike("both", FROM, true, false));
    assert_eq!((extras(&near), extras(&far)), (2, 1), "near {near:?} far {far:?}");
    assert!(said(&near, "Ferocious: charged the closest enemy") && said(&near, "the weapon's own Surge"), "{:?}", near.log);
    let back = strike("both", FROM, false, true);
    assert_eq!(extras(&back), 1, "a strike-back: the weapon's own Surge, not Ferocious {back:?}");
    assert!(!said(&back, "Ferocious"), "{:?}", back.log);
    assert_eq!((extras(&strike("both", BELOW, true, true)), extras(&strike("both", BELOW, false, true))), (1, 0));
}

/// The computer's estimate: from 199 the weapon's own Surge counts inside Ferocious' distance condition and beside it outside.
#[test]
fn the_estimate_counts_the_same_sum() {
    let ev = |id: &str, epoch: u32, d: f64| {
        let us = unit(id, epoch);
        profile_ev(&us.shoot[0], 12, &us.ctx, &defender(4, 5), d, false)
    };
    let plain = ev("weapon_only", FROM, 6.0);
    assert!((ev("both", FROM, 6.0) - plain).abs() < 1e-9, "at 6\" the weapon's own Surge: {} vs {plain}", ev("both", FROM, 6.0));
    assert!(ev("both", FROM, 12.0) > ev("weapon_only", FROM, 12.0) + 1e-9, "at 12\" both");
    assert!(ev("both", BELOW, 6.0) < plain - 1e-9, "recorded games stay");
}
