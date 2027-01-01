//! Unit tests for `crate::round::end_round_full` with mission markers (carry, secret reveal,
//! destructible markers + demolition VP).

use std::rc::Rc;

use serde_json::json;

use crate::acts::PENDING_EPOCH_MISSION_POINTS;
use crate::rollout::imagined_round_end;
use crate::round::{end_round_full, RoundWords};
use crate::state::{Marker, Objective, State};
use crate::IN2M;

fn marker(raw: serde_json::Value) -> Marker {
    serde_json::from_value(raw).expect("valid marker json")
}

fn two_obj_board(round: i64, scoring: &str) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.round = round;
    st.rounds_total = 4;
    st.scoring = Rc::from(scoring);
    st.vp = Some(Rc::new(json!([0, 0])));
    st.objectives = vec![
        Objective { pos: [-IN2M, 0.0, 0.0], owner: 0 },   // side 1 ("a" at 0") within 3"
        Objective { pos: [12.0 * IN2M, 0.0, 0.0], owner: 0 },   // side 2 ("b" at 12") within 3"
    ];
    st
}

#[test]
fn end_round_picks_up_newly_seized_relic() {
    let mut st = two_obj_board(1, "end");
    st.markers_meta = vec![marker(json!({"carry": true})), marker(json!({}))];
    let res = end_round_full(&[], &mut st, &RoundWords::default());
    assert_eq!(res.owners, [1, 2]);
    assert_eq!(res.carried.len(), 1);
    assert_eq!((res.carried[0].index, res.carried[0].unit_id.as_str()), (0, "a"));
    assert_eq!(st.markers_meta[0].carried_by, 0);
    assert!(res.lines.iter().any(|l| l.text.contains("Relic picked up by")));
}

#[test]
fn end_round_measures_lock_reasons_before_relic_carry_moves_marker() {
    let mut st = two_obj_board(2, "end");
    st.objectives[0].pos = [-3.0 * IN2M, 0.0, 0.0];
    st.positions[2] = vec![[-5.5 * IN2M, 0.0, 0.0]]; // "bh" within 3" of original -3" spot, >3" from carrier "a" at 0"
    st.ambush_arrived_round[2] = 2;
    st.markers_meta = vec![marker(json!({"carry": true})), marker(json!({}))];
    let words = RoundWords { labels: vec![(1, "P1".into()), (2, "P2".into())], cite: "GF 3.6".into(), placed_by: vec![] };
    let res = end_round_full(&[], &mut st, &words);
    assert_eq!(res.carried.len(), 1);
    assert!(res.lines.iter().any(|l| l.text.starts_with("Objective 1 seized by P1 — ")
        && l.text.contains("arrived from Ambush this round and cannot seize or contest (GF 3.6)")));
}

#[test]
fn end_round_reveals_secret_markers_and_picks_up_revealed_relic() {
    let mut st = two_obj_board(1, "extract");
    st.attacker = 1;
    st.objectives[1].pos = [1.0 * IN2M, 0.0, 0.0]; // both near side 1
    st.markers_meta = vec![
        marker(json!({"secret": "trap", "revealed": false})),
        marker(json!({"secret": "relic", "revealed": false, "carry": true})),
    ];
    let res = end_round_full(&[], &mut st, &RoundWords::default());
    assert_eq!(res.reveals.len(), 2);
    assert_eq!((res.reveals[0].index, res.reveals[0].secret.as_str()), (0, "trap"));
    assert_eq!((res.reveals[1].index, res.reveals[1].secret.as_str()), (1, "relic"));
    assert!(st.markers_meta[0].destroyed);
    assert_eq!(res.owners[0], 0);
    assert!(!st.markers_meta[1].destroyed);
    assert_eq!(res.carried.len(), 1);
    assert_eq!(res.carried[0].index, 1);
    // Removed trap must not emit an Objective 1 seized line.
    assert!(!res.lines.iter().any(|l| l.text.starts_with("Objective 1 seized")));
}

#[test]
fn end_round_scores_progressive_points_by_round_number_from_269() {
    let mut st = two_obj_board(2, "round_vp");
    st.command_epoch = PENDING_EPOCH_MISSION_POINTS;
    st.vp_flavour = Some(Rc::new(json!({"majority": "end"})));
    st.markers_meta = vec![marker(json!({})), marker(json!({}))];
    let res = end_round_full(&[], &mut st, &RoundWords::default());
    assert_eq!(res.owners, [1, 2]);
    assert_eq!(st.vp.as_deref(), Some(&json!([2, 2])), "round 2 pays 2 per held marker");
    st.round = 4;
    end_round_full(&[], &mut st, &RoundWords::default());
    assert_eq!(st.vp.as_deref(), Some(&json!([6, 6])), "round 4 pays 4 each, no end majority");
}

#[test]
fn imagined_round_end_in_round_four_is_worth_four() {
    let mut st = two_obj_board(4, "round_vp");
    st.command_epoch = PENDING_EPOCH_MISSION_POINTS;
    st.vp_flavour = Some(Rc::new(json!({"majority": "end"})));
    imagined_round_end(&mut st);
    assert_eq!(st.vp.as_deref(), Some(&json!([4, 4])), "round 4 imagined end pays 4 per marker");
}

#[test]
fn end_round_destroys_enemy_held_destructible_marker_and_scores_demolition() {
    let mut st = two_obj_board(2, "round_vp");
    st.vp_flavour = Some(Rc::new(json!({"mode": "demolition", "majority": "none"})));
    st.markers_meta = vec![
        marker(json!({"owned_by": 2, "destructible": true})),   // held by P1 -> destroyed
        marker(json!({"owned_by": 2, "destructible": false})),
    ];
    let res = end_round_full(&[], &mut st, &RoundWords::default());
    assert!(st.markers_meta[0].destroyed);
    assert_eq!(st.destroy_seq, [1]);
    assert!(res.lines.iter().any(|l| l.rule == "mission_destroy" && l.text.contains("Mission marker of P2 DESTROYED by P1 (round 2)")));
    assert!(res.lines.iter().any(|l| l.rule == "mission_vp"));
}
