//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): Fragment, Reap and Obliterate re-roll successful Defense results of 4-6
//! (3.6.0: 5-6), Fragment against Defense 4+..6+ targets (3.6.0: 5+..6+), and none of the three names a distance - read
//! through the REAL gf / aof catalogues (`"next"` rows, `rules::Entry::next`). Below the gate the 3.6.0 read stays byte-exact,
//! including its 9" default on Fragment / Obliterate's widened window. RED: the `next` rows removed -> the 110 legs read 5.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::combat::{cond_met, CondApTarget};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":["RULE"],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

/// (window low, window distance gate, condition) of the carrier's rifle at `epoch`.
fn window(system: &str, faction: &str, rule: &str, epoch: u32) -> (i64, f64, String) {
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULE", rule);
    let header = read_act_header(&tpl).expect("HEADER parses");
    let mut reg = Registries::new(&repo_root());
    let us = UnitStatic::build_for(&mut reg, header.profiles.get("carrier").expect("carrier"), epoch);
    (us.shoot[0].bane_low, us.shoot[0].bane_over_in, us.shoot[0].bane_condition.clone())
}

const CARRIERS: [(&str, &str, &str); 6] = [
    ("gf", "alien_hives", "Fragment"), ("gf", "rebel_guerrillas", "Reap"), ("gf", "lust_disciples", "Obliterate"),
    ("aof", "ogres", "Fragment"), ("aof", "deep_sea_elves", "Reap"), ("aof", "chivalrous_kingdoms", "Obliterate"),
];

#[test]
fn from_361_fragment_reap_and_obliterate_re_roll_4_to_6_at_any_distance() {
    for (sys, fac, rule) in CARRIERS {
        let (low, over, cond) = window(sys, fac, rule, PENDING_EPOCH_EDITION_361);
        assert_eq!((low, over), (4, -1.0), "{sys}/{fac} {rule} at 110");
        if rule == "Fragment" {
            assert_eq!(cond, "def_4_6", "{sys}/{fac} Fragment's target band at 110");
        }
    }
}

#[test]
fn below_361_the_3_6_0_window_stays() {
    for (sys, fac, rule) in CARRIERS {
        let (low, over, cond) = window(sys, fac, rule, EPOCH_109_SKIRMISH_SHOT_MODS);
        let want_over = if rule == "Reap" { -1.0 } else { 9.0 };
        assert_eq!((low, over), (5, want_over), "{sys}/{fac} {rule} at 109");
        if rule == "Fragment" {
            assert_eq!(cond, "def_5_6", "{sys}/{fac} Fragment's target band at 109");
        }
    }
}

#[test]
fn the_def_4_6_band_opens_from_defense_4() {
    let c = CondAp { condition: "def_4_6".into(), ..Default::default() };
    let open = |defense: i64| cond_met(&c, &CondApTarget { defense, ..Default::default() }, false, 12.0, false);
    assert_eq!((open(3), open(4), open(6)), (false, true, true));
}
