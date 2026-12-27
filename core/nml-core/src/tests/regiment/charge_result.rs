//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (AoF: Regiments Advanced Rules v3.6.1, Charge Moves; spec RG-11, RG-16d): the pose of
//! every block a charge turned or moved reaches the activation's result, the target's too, and the log says when an
//! Immobile target did not turn although turning would have brought more models into contact.
use super::charge_align::{duel, fight_rolling, no_room_in_front};
use super::charge_reach::{facing_off, BASE_IN};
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

/// A player reads the other unit's printed name, never its internal key: every refusal that names one.
#[test]
fn a_refusal_names_the_other_unit_as_printed() {
    use crate::regiment::Arc;
    use crate::regiment_move::{charge_reach, check, Mode, Pose};
    let mut st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
    let mut printed = list[roster.profile[1]].clone();
    printed.name = "Peasant Bowmen".into();
    roster.profile[1] = list.len();
    list.push(printed);
    (st.profiles, st.roster) = (std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() }), std::rc::Rc::new(roster));
    let to = |z_in: f64, mode| check(&st, 0, "Block", Pose { centre: [0.0, 0.0, z_in * IN2M], facing_rad: std::f64::consts::PI }, mode, 24.0).unwrap_err();
    assert_eq!(to(0.0, Mode::Charge), "Block: the block would end on Peasant Bowmen");
    assert_eq!(to(-10.0, Mode::Charge), "Block: a block may never move through another unit (Peasant Bowmen)");
    let short = to(2.0 * BASE_IN + 0.5, Mode::Advance);
    assert!(short.starts_with("Block: ends 0.50\" from Peasant Bowmen - "), "{short}");
    let behind = charge_reach(&st, 0, 1, Some(Arc::Rear), "Block", 12.0, None, &|_| Ok(())).unwrap_err();
    assert_eq!(behind, "Block: found no way onto the charged side of Peasant Bowmen within the Charge move");
}
