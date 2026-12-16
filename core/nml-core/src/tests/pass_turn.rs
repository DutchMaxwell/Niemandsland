//! Delayed Action in the core's alternation: the table's `delayed_action_pass_choice` cases (the e2e arena suite
//! `e2e_arena_pass_turn_test.gd`, test 1) on `four_unit_line`, re-seated as one carrier against three.

use super::*;
use crate::state::{Profiles, Roster};
use std::rc::Rc;

/// a (0", P2, the carrier, 240 points) against ah (2"), bh (9") and b (12") of P1, nobody joined: P1 has 3 units left
/// to activate, P2 has 1, and bh stands ~7" off the carrier inside the default 12" rush band.
fn one_against_three() -> (Vec<UnitStatic>, State) {
    let mut st = crate::sim::tests::four_unit_line();
    let base = st.profiles.list[0].clone();
    let carrier = crate::state::Profile { cost: 240, name: "Warden".into(), special_rules: vec!["Delayed Action".into()], ..base.clone() };
    st.profiles = Rc::new(Profiles { list: vec![carrier, base], index: Default::default() });
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: Default::default(), profile: vec![0, 1, 1, 1] });
    st.player = vec![2, 1, 1, 1];
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.round = 1;
    let statics = vec![
        UnitStatic { name: "Warden".into(), delayed_action_active: true, ..Default::default() },
        UnitStatic { name: "u".into(), ..Default::default() },
    ];
    (statics, st)
}

fn at(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, ..Seams::default() }
}

#[test]
fn an_outnumbered_threatened_carrier_passes_and_says_the_tables_line() {
    let (statics, mut st) = one_against_three();
    let pass = pass_choice(&statics, &st, 2, at(EPOCH_114_DELAYED_ACTION)).expect("the carrier must pass");
    assert_eq!(pass, DelayedPass { unit: 0, opponent_left: 3, own_left: 1 });
    let line = apply_pass(&statics, &mut st, &pass);
    assert_eq!(
        line.text,
        "Delayed Action: Warden passes the turn — the opponent has 3 units left to activate, you have 1 (Warden may still be activated later)"
    );
    assert_eq!(line.rule, RULE_DELAYED_ACTION);
    assert!(!st.activated[0], "a pass is not an activation");
    assert_eq!(st.delayed_action_round[0], 1);
}

#[test]
fn below_the_epoch_nobody_passes() {
    let (statics, st) = one_against_three();
    assert_eq!(pass_choice(&statics, &st, 2, at(crate::acts::EPOCH_113_ZONE_LAYOUT)), None);
}

#[test]
fn once_per_round_binds_the_carrier_and_a_new_round_frees_it() {
    let (statics, mut st) = one_against_three();
    let pass = pass_choice(&statics, &st, 2, at(EPOCH_114_DELAYED_ACTION)).unwrap();
    apply_pass(&statics, &mut st, &pass);
    assert_eq!(pass_choice(&statics, &st, 2, at(EPOCH_114_DELAYED_ACTION)), None);
    st.round = 2;
    assert!(pass_choice(&statics, &st, 2, at(EPOCH_114_DELAYED_ACTION)).is_some());
}

#[test]
fn no_surplus_no_threat_or_no_carrier_activates_normally() {
    let e = at(EPOCH_114_DELAYED_ACTION);
    // equal counts: 2 against 2 is not "more"
    let (statics, mut st) = one_against_three();
    st.player = vec![2, 2, 1, 1];
    assert_eq!(pass_choice(&statics, &st, 2, e), None);
    // nothing of P1 can reach the prize
    let (statics, mut st) = one_against_three();
    for p in st.positions.iter_mut().skip(1) {
        p[0][0] += 2.0;
    }
    assert_eq!(pass_choice(&statics, &st, 2, e), None);
    // the threat cannot see the prize
    let (statics, mut st) = one_against_three();
    st.los_pairs = Some(Rc::new(vec![false; 16]));
    assert_eq!(pass_choice(&statics, &st, 2, e), None);
    // P1 has no carrier at all
    let (statics, st) = one_against_three();
    assert_eq!(pass_choice(&statics, &st, 1, e), None);
}

#[test]
fn a_joined_hero_brings_the_rule_to_its_host() {
    let (mut statics, mut st) = one_against_three();
    statics[0].delayed_action_active = false;
    statics.push(UnitStatic { name: "Herald".into(), delayed_action_active: true, ..Default::default() });
    // a fifth roster slot is not needed: ah (slot 1) becomes P2's hero joined to the carrier host
    st.player[1] = 2;
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: Default::default(), profile: vec![0, 2, 1, 1] });
    st.profiles = Rc::new(Profiles {
        list: vec![st.profiles.list[0].clone(), st.profiles.list[1].clone(), st.profiles.list[1].clone()],
        index: Default::default(),
    });
    let e = Seams { hero_attach: true, ..at(EPOCH_114_DELAYED_ACTION) };
    let pass = pass_choice(&statics, &st, 2, e).expect("the hero's rule reaches its host");
    assert_eq!(pass, DelayedPass { unit: 0, opponent_left: 2, own_left: 1 });
}

#[test]
fn live_pass_carrier_and_refusal_precedence() {
    assert!(table_carrier(1, &[" Delayed Action (spell) ".into()], false));
    assert!(!table_carrier(0, &["Delayed Action".into()], true));
    assert!(!table_carrier(1, &["Delayed Action Beacon".into()], false));
    assert!(table_carrier(1, &[], true));
    assert!(refusal(false, true, true, 1, 1).starts_with("no model"));
    assert!(refusal(true, true, true, 1, 1).contains("already activated"));
    assert!(refusal(true, false, true, 1, 1).contains("already passed"));
    assert!(refusal(true, false, false, 1, 1).contains("MORE"));
    assert!(refusal(true, false, false, 2, 1).is_empty());
}

#[test]
fn an_accepted_pass_stamps_the_round_and_only_moves_the_active_reply_counter() {
    assert_eq!(settle_pass(3, 1, false, true), (3, 2));
    assert_eq!(settle_pass(3, 1, true, true), (3, 0));
    assert_eq!(settle_pass(3, 0, true, true), (3, 0));
    assert_eq!(settle_pass(3, 2, true, false), (3, 2));
    assert!(pass_spent(3, 3));
    assert!(!pass_spent(3, 4));
}
