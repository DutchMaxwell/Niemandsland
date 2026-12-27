//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (AoF: Regiments Advanced Rules v3.6.1, Charge Moves; spec RG-11, RG-16d): the pose of
//! every block a charge turned or moved reaches the activation's result, the target's too, and the log says when an
//! Immobile target did not turn although turning would have brought more models into contact.
use super::charge_align::{duel, fight_rolling, no_room_in_front};
use super::*;
use crate::activation::delta_of;
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;

const STILL: &str = "Immobile: b does not turn to meet the charge";

/// The charge of "a" on "b" with "b"'s special `rules`: the state before, after and the log.
fn charge(start: State, rules: &[&str]) -> (State, State, Vec<String>) {
    let (after, log) = fight_rolling(start.clone(), NEW, rules, None, |_, _| 1);
    let mut before = after.clone(); // the fight keeps its own units only: where they stood before the charge
    (before.positions, before.regiment) = (start.positions[..3].to_vec(), start.regiment[..3].to_vec());
    (before, after, log)
}

/// The pose the result hands the table for unit `key`.
fn handed(before: &State, after: &State, key: &str) -> Option<crate::state::RegimentPose> {
    delta_of(before, after).into_iter().find(|d| d.key == key).and_then(|d| d.pose)
}

#[test]
fn both_blocks_end_poses_reach_the_result_and_the_target_that_turned_too() {
    let (before, after, log) = charge(no_room_in_front(), &[]);
    assert_ne!(after.regiment[1], before.regiment[1], "the target turns: {log:#?}");
    assert_eq!(handed(&before, &after, "a"), after.regiment[0], "{log:#?}");
    assert_eq!(handed(&before, &after, "b"), after.regiment[1], "{log:#?}");
    assert_eq!(handed(&before, &after, "c"), None, "a block that stayed hands over nothing");
    assert!(!log.iter().any(|l| l.starts_with("Immobile")), "{log:#?}");
}

#[test]
fn an_immobile_target_keeps_its_pose_and_the_log_says_why() {
    let (before, after, log) = charge(no_room_in_front(), &["Immobile"]);
    assert_eq!(after.regiment[1], before.regiment[1], "{log:#?}");
    assert_eq!(handed(&before, &after, "b"), None, "{log:#?}");
    assert_eq!(log.iter().filter(|l| *l == STILL).count(), 1, "{log:#?}");
}

/// Where turning would bring nobody more into contact, Immobile decided nothing and is not said.
#[test]
fn an_immobile_target_that_had_no_reason_to_turn_is_not_mentioned() {
    let (_, _, log) = charge(duel("aofr", 0.0, 8.0, 180.0), &["Immobile"]);
    assert!(!log.iter().any(|l| l.starts_with("Immobile")), "{log:#?}");
}
