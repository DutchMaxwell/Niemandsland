use super::*;
use crate::acts::PENDING_EPOCH_CASTER_GROUP;
use crate::io::{plain_of, state_from_json_with_epoch, Seams};
use crate::rules::Registries;
use crate::sim::tests::four_unit_line;
use crate::state::{ProfileCache, Profiles, Roster};
use crate::unit::UnitStatic;
use std::collections::HashMap;
use std::rc::Rc;

const E: u32 = PENDING_EPOCH_CASTER_GROUP;

fn profile(system: &str) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": "cult", "name": "Cultists", "quality": 4, "defense": 5, "tough": 1,
        "wounds_max": [1, 1, 1, 1], "model_count": 4,
        "special_rules": ["Caster Group"], "game_system": system,
        "faction_folder": "battle_brothers", "caster_value": 0, "base_radius": 0.016
    }))
    .unwrap()
}

fn foe(system: &str) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": "foe", "name": "Foe", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "special_rules": [], "game_system": system,
        "faction_folder": "goblins", "caster_value": 0, "base_radius": 0.016
    }))
    .unwrap()
}

fn profiles(system: &str) -> Rc<Profiles> {
    let mut index = HashMap::new();
    index.insert("a".to_string(), 0);
    index.insert("ah".to_string(), 1);
    index.insert("b".to_string(), 1);
    index.insert("bh".to_string(), 1);
    Rc::new(Profiles { list: vec![profile(system), foe(system)], index })
}

fn board(system: &str) -> State {
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "ah".to_string(), "b".to_string(), "bh".to_string()];
    let index: HashMap<String, usize> = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 1, 1] });
    st.profiles = profiles(system);
    st.round = 1;
    st.rounds_total = 4;
    st.player = vec![1, 1, 2, 2];
    st.alive = vec![4, 1, 1, 1];
    st.positions = vec![
        (0..4).map(|k| [k as f64 * 0.05, 0.0, 0.0]).collect(),
        vec![[0.05, 0.0, 0.0]],
        vec![[10.0 * crate::IN2M, 0.0, 0.0]],
        vec![[10.05 * crate::IN2M, 0.0, 0.0]],
    ];
    st.wounds = vec![vec![1, 1, 1, 1], vec![1], vec![1], vec![1]];
    st.radii = Rc::new(vec![vec![0.016; 4], vec![0.016], vec![0.016], vec![0.016]]);
    st.casts = vec![4, 0, 0, 0];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    st.caster_bearer = vec![Some(0), None, None, None];
    st.caster_committed = vec![false; 4];
    st.command_epoch = E;
    st
}

fn reload(st: &State, system: &str, epoch: u32, drop_keys: bool) -> State {
    let mut plain = plain_of(st);
    if drop_keys {
        for key in ["a", "ah", "b", "bh"] {
            if let Some(unit) = plain.get_mut("units").and_then(|u| u.get_mut(key)).and_then(|u| u.as_object_mut()) {
                unit.remove("caster_bearer");
                unit.remove("caster_committed");
            }
        }
    }
    let mut cache = ProfileCache::new(profiles(system));
    let mut roster = None;
    state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut roster, epoch).expect("state")
}

fn statics(system: &str) -> Vec<UnitStatic> {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    [profile(system), foe(system)].iter().map(|p| UnitStatic::build_for(&mut reg, p, E)).collect()
}

#[test]
fn a_caster_group_gets_one_live_bearer_and_one_pool_at_deployment() {
    let st = board("aof");
    let loaded = reload(&st, "aof", E, false);
    assert_eq!(bearer(&loaded, 0, E), Some(0), "the default bearer is the first living model");
    assert!(!committed(&loaded, 0, E));
    assert_eq!(loaded.casts[0], 4, "one pool, the unit's living models");
    let recovered = reload(&st, "aof", E, true);
    assert_eq!(bearer(&recovered, 0, E), Some(0), "a new game with no bearer key recovers the same default");
    assert_eq!(recovered.casts[0], 4);
    let old = reload(&st, "aof", E - 1, true);
    assert_eq!(old.caster_bearer[0], None, "below 246 the unit-level reading keeps no bearer");
    assert_eq!(old.casts[0], 4);
}

#[test]
fn killing_an_earlier_model_compacts_and_the_bearer_is_replaced_on_death() {
    let mut st = board("gf");
    st.caster_bearer[0] = Some(2);
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(1), "the bearer moved down one slot with the living model");
    assert_eq!(st.casts[0], 4, "the pool did not change");
    assert_eq!(st.alive[0], 3);

    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(0), "a dead bearer is replaced at once, before commitment");
    assert!(!committed(&st, 0, E));
    assert_eq!(st.casts[0], 4, "the balance moved to the replacement");

    assert!(commit(&mut st, 0, E));
    assert!(committed(&st, 0, E));
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(0), "a locked bearer is replaced too");
    assert!(committed(&st, 0, E), "the commitment flag is preserved");
    assert_eq!(st.casts[0], 4, "all remaining tokens stay on the unit's one pool");

    st.wounds[0].insert(0, 1);
    st.positions[0].insert(0, [0.0, 0.0, 0.0]);
    inserted_front(&mut st, 0);
    sync(&mut st, 0, E);
    assert_eq!(bearer(&st, 0, E), Some(1), "a revived model at the front does not take the replacement's place");
    assert_eq!(st.casts[0], 4);
}

#[test]
fn losing_the_bearer_before_commitment_gives_the_next_model_the_same_pool() {
    let mut st = board("gf");
    let successor = st.positions[0][1];
    assert_eq!(bearer(&st, 0, E), Some(0));
    assert!(!committed(&st, 0, E));

    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(st.alive[0], 3);
    assert_eq!(st.positions[0][0], successor, "the old bearer fell and the next model moved up");
    assert_eq!(bearer(&st, 0, E), Some(0), "the survivor takes over immediately");
    assert!(!committed(&st, 0, E));
    assert_eq!(st.casts[0], 4, "losing the bearer does not spend or refill the pool");
}

#[test]
fn round_start_keeps_the_locked_bearer_and_refills_only_for_living_carriers() {
    let mut st = board("aof");
    let statics = statics("aof");
    st.caster_bearer[0] = Some(2);
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(1));
    let chosen = st.positions[0][1];
    let successor = st.positions[0][2];
    assert!(commit(&mut st, 0, E));
    st.casts[0] = 1;

    st.round += 1;
    crate::rollout::round_start_refresh(&statics, &mut st, 0);
    assert_eq!(bearer(&st, 0, E), Some(1), "the chosen bearer keeps the role across rounds");
    assert_eq!(st.positions[0][1], chosen);
    assert!(committed(&st, 0, E));
    assert_eq!(st.casts[0], 3, "only the three living carriers count");

    crate::sim::land_wounds_with(&mut st, 0, 2, true, E);
    assert_eq!(st.positions[0], [successor], "the chosen bearer has fallen");
    st.round += 1;
    crate::rollout::round_start_refresh(&statics, &mut st, 0);
    assert_eq!(bearer(&st, 0, E), Some(0));
    assert_eq!(st.positions[0], [successor], "the dead bearer does not return");
    assert!(committed(&st, 0, E));
    assert_eq!(st.casts[0], 1);
}

#[test]
fn the_last_bearers_death_retires_the_pool() {
    let mut st = board("gf");
    st.casts[0] = 3;
    assert!(commit(&mut st, 0, E));
    for _ in 0..4 {
        crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    }
    assert_eq!(st.alive[0], 0);
    assert_eq!(bearer(&st, 0, E), None);
    assert_eq!(st.casts[0], 0, "the pool retires with the last bearer");
    assert!(committed(&st, 0, E), "the commitment flag is preserved");
}

#[test]
fn the_first_cast_attempt_locks_the_bearer_even_when_it_fails() {
    let mut st = board("aof");
    st.caster_bearer[0] = Some(2);
    let statics = statics("aof");
    let c = crate::activation::CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "bolt".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    let end = crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(end, crate::sim::CastEnd::Failed);
    assert_eq!(bearer(&st, 0, E), Some(2), "the designated bearer stays");
    assert!(committed(&st, 0, E), "the failed attempt still locks the bearer");
    assert_eq!(st.casts[0], 3, "the cast was paid from the one pool");
    assert!(tray.all_lines().iter().any(|l| l.rule == "cast" && l.text == "Caster Group: model 3 of Cultists is the caster for the rest of the game."));
    assert_eq!(tray.feed().and_then(|f| f.caster_of(0)), Some(2), "the cast row names the bearer slot it rolled from");
    assert_eq!(tray.feed().and_then(|f| f.caster_model_of(0)), None, "no model list: no guessed model number");
}

#[test]
fn the_cast_row_names_the_live_bearer_after_a_loss() {
    let mut st = board("gf");
    st.caster_bearer[0] = Some(2);
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(1));
    let statics = statics("gf");
    let c = crate::activation::CastInput {
        seq: 0, caster: "a".into(), spell: "bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(tray.feed().and_then(|f| f.caster_of(0)), Some(1), "the row names the surviving bearer's slot");
}

#[test]
fn a_failed_cast_after_the_designated_bearer_fell_names_the_survivor() {
    let mut st = board("gf");
    st.model_numbers = vec![vec![3, 5, 7, 9], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(0);
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(bearer(&st, 0, E), Some(0), "the successor takes over before the cast");
    assert!(!committed(&st, 0, E), "the loss does not commit the group");
    let statics = statics("gf");
    let c = crate::activation::CastInput {
        seq: 0, caster: "a".into(), spell: "bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    let end = crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(end, crate::sim::CastEnd::Failed);
    assert_eq!(bearer(&st, 0, E), Some(0), "the surviving bearer stays");
    assert!(committed(&st, 0, E), "the failed cast still locks the surviving bearer");
    assert_eq!(tray.feed().and_then(|f| f.caster_of(0)), Some(0), "the row names the survivor");
    assert_eq!(tray.feed().and_then(|f| f.caster_model_of(0)), Some(5), "the row carries the survivor's card number");
    assert!(tray.all_lines().iter().any(|l| l.rule == "cast"
        && l.text == "Caster Group: model 5 of Cultists is the caster for the rest of the game."));
}

#[test]
fn a_two_model_group_that_lost_its_first_model_answers_model_two() {
    let mut st = board("aof");
    st.wounds[0] = vec![1, 1];
    st.positions[0].truncate(2);
    st.alive[0] = 2;
    st.model_numbers = vec![vec![1, 2], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(0);
    crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    assert_eq!(st.model_numbers[0], vec![2]);
    let statics = statics("aof");
    let c = crate::activation::CastInput {
        seq: 0, caster: "a".into(), spell: "bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(tray.feed().and_then(|f| f.caster_model_of(0)), Some(2));
}

#[test]
fn the_lock_and_hand_over_lines_name_the_cards_model_numbers() {
    let mut st = board("aof");
    st.model_numbers = vec![vec![7, 8, 9, 10], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(2);
    let statics = statics("aof");
    let c = crate::activation::CastInput {
        seq: 0, caster: "a".into(), spell: "bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert!(tray.all_lines().iter().any(|l| l.rule == "cast" && l.text == "Caster Group: model 9 of Cultists is the caster for the rest of the game."));
    let before = st.cast_events.len();
    crate::sim::land_wounds_with(&mut st, 0, 3, false, E);
    let logs: Vec<String> = st.cast_events.iter().skip(before).filter_map(|e| e.get("log").and_then(|v| v.as_str()).map(str::to_string)).collect();
    assert_eq!(logs, vec!["Caster Group: Cultists - model 9 fell, model 10 takes over with 3 spell tokens."]);
    assert_eq!(st.model_numbers[0], vec![10]);
}

#[test]
fn model_numbers_round_trip_in_the_plain_state() {
    let st = board("gf");
    assert!(!plain_of(&st)["units"]["a"].as_object().unwrap().contains_key("model_numbers"));
    let mut with = board("gf");
    with.model_numbers = vec![vec![2, 5, 8, 11], vec![], vec![], vec![]];
    assert_eq!(plain_of(&with)["units"]["a"]["model_numbers"], serde_json::json!([2, 5, 8, 11]));
    assert_eq!(reload(&with, "gf", E, false).model_numbers[0], vec![2, 5, 8, 11]);
}

#[test]
fn the_skirmish_books_keep_the_unit_level_caster_group() {
    for system in ["gff", "aofs"] {
        let mut st = board(system);
        st.casts[0] = 1;
        let mut loaded = reload(&st, system, E, true);
        assert_eq!(bearer(&loaded, 0, E), None, "{system}: no bearer");
        assert!(!committed(&loaded, 0, E), "{system}: no lock");
        assert_eq!(loaded.casts[0], 1, "{system}: Caster(1) income unchanged");
        assert!(!commit(&mut loaded, 0, E), "{system}: no bearer to lock");
    }
}

#[test]
fn an_explicitly_cleared_bearer_stays_cleared() {
    let st = board("gf");
    let mut plain = plain_of(&st);
    plain["units"]["a"]["caster_bearer"] = serde_json::json!(-1);
    let mut cache = ProfileCache::new(profiles("gf"));
    let mut roster = None;
    let mut loaded = state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut roster, E).expect("state");
    assert_eq!(bearer(&loaded, 0, E), None, "an explicit clear is not replaced by the default");
    sync(&mut loaded, 0, E);
    assert_eq!(bearer(&loaded, 0, E), None, "a cleared choice stays cleared across a sync");
}

#[test]
fn a_joined_hero_without_the_rule_never_takes_the_pool_or_bearer() {
    let mut st = board("gf");
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.casts[1] = 2;
    for _ in 0..4 {
        crate::sim::land_wounds_with(&mut st, 0, 1, true, E);
    }
    assert_eq!(st.alive[0], 0);
    assert_eq!(st.alive[1], 1, "the joined Hero still stands");
    assert_eq!(bearer(&st, 0, E), None, "the host has no carrier left");
    assert_eq!(st.casts[0], 0, "the group's pool retires with its last carrier");
    assert_eq!(bearer(&st, 1, E), None, "the Hero is not the group's bearer");
    assert_eq!(st.casts[1], 2, "the Hero's own tokens stay apart from the group's pool");
}

#[test]
fn a_passenger_keeps_its_bearer_pool_and_lock_through_a_round_change_and_disembark() {
    let mut st = board("aof");
    st.positions[0].clear();
    st.wounds[0] = vec![1, 1, 1];
    st.alive[0] = 3;
    st.casts[0] = 2;
    st.caster_bearer[0] = Some(1);
    st.caster_committed[0] = true;
    let mut loaded = reload(&st, "aof", E, false);
    let plain = plain_of(&loaded);
    assert_eq!(plain["units"]["a"]["caster_bearer"], serde_json::json!(1), "the writer saves the passenger's bearer");
    assert_eq!(plain["units"]["a"]["caster_committed"], serde_json::json!(true), "and its lock");
    crate::rollout::round_start_refresh(&statics("aof"), &mut loaded, 0);
    assert_eq!(bearer(&loaded, 0, E), Some(1), "a passenger keeps its bearer through the round change");
    assert_eq!(loaded.casts[0], 3, "the round's balance is the living models, not zero");
    assert!(committed(&loaded, 0, E), "the lock survives");
    let plain = plain_of(&loaded);
    assert_eq!(plain["units"]["a"]["caster_bearer"], serde_json::json!(1), "the round writer keeps the bearer");
    loaded.positions[0] = vec![[0.0, 0.0, 0.0], [0.05, 0.0, 0.0], [0.10, 0.0, 0.0]];
    sync(&mut loaded, 0, E);
    let out = reload(&loaded, "aof", E, false);
    assert_eq!(bearer(&out, 0, E), Some(1), "disembarked, the same model is still the bearer");
    assert_eq!(out.casts[0], 3);
    assert!(committed(&out, 0, E));
    let old = reload(&st, "aof", E - 1, false);
    assert_eq!(old.caster_bearer[0], Some(1), "at 245 the old reading stays on the unit");
    assert_eq!(old.casts[0], 2);
}

#[test]
fn a_passenger_without_the_caster_fields_takes_the_first_living_slot() {
    let mut st = board("aof");
    st.positions[0].clear();
    st.wounds[0] = vec![1, 1, 1];
    st.alive[0] = 3;
    st.casts[0] = 2;
    let mut loaded = reload(&st, "aof", E, true);
    assert_eq!(bearer(&loaded, 0, E), Some(0), "a passenger with no fields still gets its default bearer");
    assert_eq!(loaded.casts[0], 2, "the pool does not retire");
    assert!(!committed(&loaded, 0, E));
    let plain = plain_of(&loaded);
    assert_eq!(plain["units"]["a"]["caster_bearer"], serde_json::json!(0));
    loaded.positions[0] = vec![[0.0, 0.0, 0.0], [0.05, 0.0, 0.0], [0.10, 0.0, 0.0]];
    sync(&mut loaded, 0, E);
    let out = reload(&loaded, "aof", E, false);
    assert_eq!(bearer(&out, 0, E), Some(0), "out of the transport the default bearer stands");
    assert_eq!(out.casts[0], 2);
}

#[test]
fn a_mage_council_regiment_is_a_caster_group_at_246() {
    let st = board("aofr");
    let loaded = reload(&st, "aofr", E, false);
    assert!(unit_eligible(&loaded, 0, E), "aofr is a Caster Group book");
    assert_eq!(bearer(&loaded, 0, E), Some(0), "a Mage Council has its bearer like the other books");
    assert_eq!(loaded.casts[0], 4);
    let old = reload(&st, "aofr", E - 1, false);
    assert!(!unit_eligible(&old, 0, E - 1), "below 246 the book is unchanged");
    assert_eq!(old.casts[0], 4);
}

fn three_carriers(system: &str, epoch: u32) -> State {
    let mut st = board(system);
    st.wounds[0] = vec![1, 1, 1];
    st.positions[0].truncate(3);
    st.alive[0] = 3;
    st.casts[0] = 3;
    st.caster_bearer[0] = Some(0);
    st.caster_committed[0] = true;
    st.command_epoch = epoch;
    st
}

fn group_logs(st: &State) -> Vec<String> {
    st.cast_events.iter().filter_map(|e| {
        if e.get("rule").and_then(|v| v.as_str()) == Some("Caster Group") {
            e.get("log")?.as_str().map(String::from)
        } else {
            None
        }
    }).collect()
}

#[test]
fn a_volley_that_kills_every_carrier_retires_the_pool_at_once() {
    let mut st = three_carriers("gf", E);
    crate::sim::land_wounds_with(&mut st, 0, 3, false, E);
    assert_eq!(st.alive[0], 0);
    assert_eq!(bearer(&st, 0, E), None, "the dead group keeps no bearer");
    assert_eq!(st.casts[0], 0, "the dead group keeps no pool");
    assert!(committed(&st, 0, E), "the commitment flag is preserved");
    assert!(st.cast_events.iter().any(|e| {
        e.get("rule").and_then(|v| v.as_str()) == Some("Caster Group")
            && e.get("log").and_then(|v| v.as_str()).is_some_and(|l| l.contains("retired"))
    }), "the retirement is logged: {:?}", st.cast_events);

    let mut old = three_carriers("gf", E - 1);
    crate::sim::land_wounds_with(&mut old, 0, 3, false, E - 1);
    assert_eq!(old.casts[0], 3, "below 246 the unit-level pool stays");
    assert_eq!(old.caster_bearer[0], None, "the removed bearer slot stays cleared");
}

#[test]
fn a_rout_of_two_living_carriers_retires_the_pool_at_once() {
    let rout = |epoch: u32| {
        let mut st = board("aof");
        st.wounds[0] = vec![1, 1];
        st.positions[0].truncate(2);
        st.alive[0] = 2;
        st.casts[0] = 2;
        st.caster_bearer[0] = Some(0);
        st.caster_committed[0] = true;
        st.command_epoch = epoch;
        st.wounds[0].clear();
        st.positions[0].clear();
        st.clear_models(0);
        st.kits_drop(0);
        st.alive[0] = 0;
        st
    };
    let st = rout(E);
    assert_eq!(bearer(&st, 0, E), None);
    assert_eq!(st.casts[0], 0);
    assert!(committed(&st, 0, E));
    assert!(st.cast_events.iter().any(|e| {
        e.get("rule").and_then(|v| v.as_str()) == Some("Caster Group")
            && e.get("log").and_then(|v| v.as_str()).is_some_and(|l| l.contains("retired"))
    }), "the rout is logged: {:?}", st.cast_events);

    let old = rout(E - 1);
    assert_eq!(old.caster_bearer[0], Some(0), "below 246 sync stays idle");
    assert_eq!(old.casts[0], 2);
}

#[test]
fn a_replacement_line_names_both_models_and_the_moved_tokens() {
    let mut st = board("gf");
    st.caster_bearer[0] = Some(0);
    st.caster_committed[0] = true;
    st.casts[0] = 3;
    let before = st.clone();
    let mut tray = crate::dice::Tray::supplied(vec![]);
    crate::sim::land_wounds_with(&mut st, 0, 1, false, E);
    assert_eq!(bearer(&st, 0, E), Some(0), "the next living model takes over");
    let logs: Vec<String> = st.cast_events.iter().filter_map(|e| {
        if e.get("rule").and_then(|v| v.as_str()) == Some("Caster Group") { e.get("log")?.as_str().map(String::from) } else { None }
    }).collect();
    assert_eq!(logs.len(), 1, "one replacement line: {:?}", logs);
    assert!(logs[0].contains("model 1") && logs[0].contains("model 2")
        && logs[0].contains("3 spell tokens"), "{:?}", logs[0]);
    emit_logs(&before, &st, &mut tray);
    let lines = tray.all_lines();
    assert_eq!(lines.len(), 1, "the tray carries the core line once: {:?}", lines);
    assert_eq!(lines[0].rule, "Caster Group");
    assert_eq!(lines[0].text, logs[0]);
}

#[test]
fn a_record_without_wounds_fills_the_living_rows_in_the_reader() {
    let st = board("aof");
    let mut plain = plain_of(&st);
    plain["units"]["a"].as_object_mut().unwrap().remove("wounds");
    plain["units"]["a"]["alive"] = serde_json::json!(3);
    let mut cache = ProfileCache::new(profiles("aof"));
    let mut roster = None;
    let loaded = state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut roster, E).expect("state");
    assert_eq!(loaded.wounds[0], vec![1, 1, 1], "the reader fills one row per living model");
    assert_eq!(bearer(&loaded, 0, E), Some(0), "the missing bearer recovers on those rows");
    assert_eq!(loaded.casts[0], 4);
}

#[test]
fn the_reader_makes_up_wound_rows_only_at_246_for_an_eligible_caster_group() {
    let mut plain = plain_of(&board("aof"));
    plain["units"]["a"].as_object_mut().unwrap().remove("wounds");
    plain["units"]["a"]["alive"] = serde_json::json!(3);
    plain["units"]["ah"].as_object_mut().unwrap().remove("wounds");
    plain["units"]["ah"]["alive"] = serde_json::json!(1);
    let reload_at = |epoch: u32| {
        let mut cache = ProfileCache::new(profiles("aof"));
        let mut roster = None;
        state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut roster, epoch).expect("state")
    };
    let at_246 = reload_at(E);
    assert_eq!(at_246.wounds[0], vec![1, 1, 1], "the eligible group gets its living rows");
    assert_eq!(at_246.wounds[1], Vec::<i64>::new(), "an ordinary unit keeps its old empty wounds");
    assert_eq!(plain_of(&at_246)["units"]["ah"]["wounds"], serde_json::json!([]));
    let at_245 = reload_at(E - 1);
    assert_eq!(at_245.wounds[0], Vec::<i64>::new(), "at 245 the caster group keeps its old empty wounds");
    assert_eq!(plain_of(&at_245)["units"]["a"]["wounds"], serde_json::json!([]));
    assert_eq!(plain_of(&at_245)["units"]["ah"]["wounds"], serde_json::json!([]));
}

#[test]
fn a_loaded_pool_above_six_is_cut_only_at_246() {
    let mut st = board("gf");
    st.wounds[0] = vec![1; 10];
    st.positions[0] = (0..10).map(|k| [k as f64 * 0.05, 0.0, 0.0]).collect();
    st.alive[0] = 10;
    st.casts[0] = 10;
    let loaded = reload(&st, "gf", E, false);
    assert_eq!(loaded.casts[0], 6, "the held balance is cut to six at 246");
    assert_eq!(loaded.alive[0], 10, "the living survivors are untouched");
    let old = reload(&st, "gf", E - 1, false);
    assert_eq!(old.casts[0], 10, "at 245 the held balance stays ten");
    let mut loaded = loaded;
    crate::sim::land_wounds_with(&mut loaded, 0, 1, false, E);
    let logs = group_logs(&loaded);
    assert_eq!(logs.len(), 1, "one replacement line: {:?}", logs);
    assert_eq!(logs[0], "Caster Group: Cultists - model 1 fell, model 2 takes over with 6 spell tokens.");
}

fn hero_profile(system: &str) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": "hero", "name": "Acolyte", "quality": 4, "defense": 5, "tough": 1,
        "wounds_max": [1], "model_count": 1, "special_rules": ["Hero", "Caster(2)"],
        "game_system": system, "faction_folder": "battle_brothers", "caster_value": 2, "base_radius": 0.016
    }))
    .unwrap()
}

fn hero_board_and_statics(system: &str) -> (State, Vec<UnitStatic>) {
    let mut st = board(system);
    let keys = vec!["a".to_string(), "ah".to_string(), "b".to_string(), "bh".to_string()];
    let index: HashMap<String, usize> = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index: index.clone(), profile: vec![0, 1, 2, 2] });
    let list = vec![profile(system), hero_profile(system), foe(system)];
    let idx = HashMap::from([("a".to_string(), 0), ("ah".to_string(), 1), ("b".to_string(), 2), ("bh".to_string(), 2)]);
    st.profiles = Rc::new(Profiles { list, index: idx });
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.casts = vec![2, 2, 0, 0];
    st.caster_bearer[0] = Some(1);
    st.caster_committed[0] = true;
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics = st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, E)).collect();
    (st, statics)
}

#[test]
fn a_whole_unit_retirement_announces_the_fallen_models_card_number() {
    let mut st = board("aof");
    st.wounds[0] = vec![1, 1];
    st.positions[0].truncate(2);
    st.alive[0] = 2;
    st.casts[0] = 2;
    st.model_numbers = vec![vec![3, 5], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(1);
    st.caster_committed[0] = true;
    st.wounds[0].clear();
    st.positions[0].clear();
    st.clear_models(0);
    st.kits_drop(0);
    st.alive[0] = 0;
    assert_eq!(group_logs(&st).iter().filter(|l| *l == "Caster Group: Cultists - model 5 fell and the pool of 2 spell tokens retired.").count(), 1,
        "{:?}", group_logs(&st));

    let mut withdrawn = board("aof");
    withdrawn.wounds[0] = vec![1, 1];
    withdrawn.positions[0].truncate(2);
    withdrawn.alive[0] = 2;
    withdrawn.casts[0] = 2;
    withdrawn.model_numbers = vec![vec![3, 5], vec![], vec![], vec![]];
    withdrawn.caster_bearer[0] = Some(1);
    withdrawn.caster_committed[0] = true;
    crate::deployment::withdraw_as_destroyed(&mut withdrawn, 0, 1);
    assert_eq!(group_logs(&withdrawn).iter().filter(|l| *l == "Caster Group: Cultists - model 5 fell and the pool of 2 spell tokens retired.").count(), 1,
        "{:?}", group_logs(&withdrawn));
}

#[test]
fn a_returned_model_without_a_card_number_is_named_as_such() {
    let mut st = board("aof");
    st.wounds[0] = vec![1, 1];
    st.positions[0].truncate(2);
    st.alive[0] = 2;
    st.casts[0] = 2;
    st.model_numbers = vec![vec![1, 0], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(0);
    st.wounds[0][0] = 0;
    sync(&mut st, 0, E);
    assert_eq!(group_logs(&st).iter().filter(|l| l.contains("model 1 fell, a returned model takes over")).count(), 1,
        "{:?}", group_logs(&st));

    let mut fallen = board("aof");
    fallen.wounds[0] = vec![1, 1];
    fallen.positions[0].truncate(2);
    fallen.alive[0] = 2;
    fallen.casts[0] = 2;
    fallen.model_numbers = vec![vec![0, 1], vec![], vec![], vec![]];
    fallen.caster_bearer[0] = Some(0);
    fallen.wounds[0][0] = 0;
    sync(&mut fallen, 0, E);
    assert_eq!(group_logs(&fallen).iter().filter(|l| l.contains("a returned model fell, model 1 takes over")).count(), 1,
        "{:?}", group_logs(&fallen));
}

#[test]
fn a_crooked_number_list_is_treated_as_absent() {
    let st = board("gf");
    let mut plain = plain_of(&st);
    plain["units"]["a"]["model_numbers"] = serde_json::json!([2, 7]);
    let mut cache = ProfileCache::new(profiles("gf"));
    let mut roster = None;
    let loaded = state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut roster, E).expect("state");
    assert!(loaded.model_numbers[0].is_empty(), "a list that does not match the wounds is no list");
    assert_eq!(model_number(&loaded, 0, 0), Some(1), "an absent list keeps slot + 1");
}

#[test]
fn the_writer_omits_an_absent_bearer_and_keeps_what_the_core_learned() {
    let mut st = board("aof");
    st.caster_bearer = vec![None, None, None, None];
    st.caster_committed = vec![false; 4];
    let plain = plain_of(&st);
    assert!(!plain["units"]["a"].as_object().unwrap().contains_key("caster_bearer"),
        "None is no key at all, never -1");
    let mut learned = board("aof");
    learned.caster_bearer.clear();
    learned.caster_committed.clear();
    assert!(commit(&mut learned, 0, E));
    let plain = plain_of(&learned);
    assert_eq!(plain["units"]["a"]["caster_bearer"], serde_json::json!(0));
    assert_eq!(plain["units"]["a"]["caster_committed"], serde_json::json!(true));
}

#[test]
fn a_standalone_dangerous_test_says_the_caster_group_line() {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    let mut st = board("aof");
    st.wounds[0] = vec![1, 1];
    st.positions[0].truncate(2);
    st.alive[0] = 2;
    st.casts[0] = 2;
    st.model_numbers = vec![vec![3, 5], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(0);
    st.caster_committed[0] = true;
    let statics = statics("aof");
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let args = DangerousArgs { dice: 1, ..Default::default() };
    let terrain = crate::terrain::Terrain::absent();
    match step_dangerous(&statics, &st, "a", &terrain, &args, seams, &[vec![1]], "auto") {
        DangerousStep::Done { lines, .. } => {
            assert_eq!(lines.iter().filter(|l| l.rule == "Caster Group"
                && l.text == "Caster Group: Cultists - model 3 fell, model 5 takes over with 2 spell tokens.").count(), 1,
                "{:?}", lines.iter().map(|l| (&l.rule, &l.text)).collect::<Vec<_>>());
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

#[test]
fn a_standalone_morale_test_says_the_caster_group_line() {
    use crate::round::{step_morale, MoraleArgs, MoraleStep};
    let mut st = board("aof");
    st.wounds[0] = vec![1];
    st.positions[0].truncate(1);
    st.alive[0] = 1;
    st.casts[0] = 2;
    st.model_numbers = vec![vec![5], vec![], vec![], vec![]];
    st.caster_bearer[0] = Some(0);
    st.caster_committed[0] = true;
    let statics = statics("aof");
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let args = MoraleArgs { melee: true, land: true, ..Default::default() };
    match step_morale(&statics, &st, "a", &args, seams, &[vec![2]]) {
        MoraleStep::Done { lines, .. } => {
            assert_eq!(lines.iter().filter(|l| l.rule == "Caster Group"
                && l.text == "Caster Group: Cultists - model 5 fell and the pool of 2 spell tokens retired.").count(), 1,
                "{:?}", lines.iter().map(|l| (&l.rule, &l.text)).collect::<Vec<_>>());
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

#[test]
fn a_hero_with_its_own_caster_keeps_its_pool_through_a_group_cast_and_a_round_change() {
    let (mut st, statics) = hero_board_and_statics("aof");
    let c = crate::activation::CastInput {
        seq: 0, caster: "a".into(), spell: "bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    };
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let mut tray = crate::dice::Tray::supplied(vec![vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    let end = crate::sim::tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], crate::sim::Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(end, crate::sim::CastEnd::Failed);
    assert_eq!(st.casts[0], 1, "the group pays from its own pool");
    assert_eq!(st.casts[1], 2, "the Hero's Caster(X) pool is untouched");
    assert_eq!(bearer(&st, 0, E), Some(1));
    st.wounds[0] = vec![1, 1, 1];
    st.alive[0] = 3;
    st.caster_bearer[0] = Some(0);
    crate::rollout::round_start_refresh(&statics, &mut st, 0);
    crate::rollout::round_start_refresh(&statics, &mut st, 1);
    assert_eq!(st.casts[0], 3, "the group refills to its three living carriers");
    assert_eq!(st.casts[1], 4, "the Hero refills its own Caster(2) pool");
    assert_eq!(bearer(&st, 0, E), Some(0));
}
