//! Mission reserves (Attack & Defend D8a, Last Stand D11a): the arrival die, the reserves a side loses with
//! nothing on the table, and the one recycled copy of a destroyed unit. The table asks these through the door.

use crate::deployment::{mission_arrivals, mission_recycle_due, mission_reserves_lost};

#[test]
fn a_held_unit_arrives_on_the_target_or_more_and_never_before_the_first_round() {
    assert_eq!(mission_arrivals(&[3, 4, 6], 2, 2, 4), vec![false, true, true], "4+ from round 2");
    assert_eq!(mission_arrivals(&[6, 6], 1, 2, 4), vec![false, false], "round 1 is before from_round");
    assert!(mission_arrivals(&[], 3, 2, 4).is_empty(), "nothing held, nothing rolls");
}

#[test]
fn reserves_are_lost_only_with_nothing_on_the_table_in_a_recycle_mission() {
    assert!(mission_reserves_lost(true, 2, 2, 0, 3));
    assert!(!mission_reserves_lost(true, 2, 2, 1, 3), "one unit standing keeps them");
    assert!(!mission_reserves_lost(true, 1, 2, 0, 3), "before from_round");
    assert!(!mission_reserves_lost(false, 2, 2, 0, 3), "not a recycle mission");
    assert!(!mission_reserves_lost(true, 2, 2, 0, 0), "nothing held");
}

#[test]
fn a_destroyed_unit_comes_back_once() {
    assert!(mission_recycle_due(true, true, false, false, false));
    assert!(!mission_recycle_due(true, true, true, false, false), "the copy's own destruction is final");
    assert!(!mission_recycle_due(true, true, false, true, false), "a held reserve is not destroyed on the table");
    assert!(!mission_recycle_due(true, true, false, false, true), "one copy per unit");
    assert!(!mission_recycle_due(true, false, false, false, false), "the side is not covered");
    assert!(!mission_recycle_due(false, true, false, false, false), "not a recycle mission");
}
