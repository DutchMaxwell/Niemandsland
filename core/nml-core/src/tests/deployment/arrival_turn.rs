//! D7 — `arrival_next`, the one source of the round-start arrival order, and `may_arrive`, the arrival window.
//! Book text: GF Advanced Rulebook v3.6 p.13 (Ambush): "At the start of any round after the first, you may place
//! the unit anywhere on the table over 9" away from enemy units. [...] Players alternate in placing Ambush units,
//! starting with the player that activates next." Army books 3.6: Rapid Ambush "may be deployed at the start of
//! any round, including the first"; Ambush Re-Deployment "deploy it as if it had Ambush at the beginning of the
//! next round".

use crate::deployment::{arrival_next, may_arrive, ArrivalStep, ArrivalTurn, HeldReserve};

fn ambush(key: &str) -> HeldReserve {
    HeldReserve { key: key.to_string(), ..HeldReserve::default() }
}

fn turn(round: i64, opener: u8, held: [Vec<HeldReserve>; 2]) -> ArrivalTurn {
    ArrivalTurn { round, opener, held, ..ArrivalTurn::default() }
}

/// Drives `arrival_next` the way the table's loop does: the side named lands its first ready unit, then hands over.
fn drive(mut t: ArrivalTurn) -> Vec<(u8, String)> {
    let mut out = Vec::new();
    loop {
        let step = arrival_next(&t);
        let Some(slot) = step.slot else { return out };
        let key = step.ready[0].clone();
        t.held[usize::from(slot - 1)].retain(|u| u.key != key);
        out.push((slot, key));
        t.last = Some(slot);
    }
}

#[test]
fn the_side_that_activates_next_places_first_and_the_sides_alternate() {
    let v = drive(turn(2, 2, [vec![ambush("a1"), ambush("a2")], vec![ambush("b1"), ambush("b2"), ambush("b3")]]));
    let slots: Vec<u8> = v.iter().map(|p| p.0).collect();
    assert_eq!(slots, vec![2, 1, 2, 1, 2], "p.13: alternate, starting with the player that activates next");
    assert_eq!(arrival_next(&turn(2, 1, [vec![], vec![]])), ArrivalStep::default(), "nothing held: no arrival step");
}

#[test]
fn plain_ambush_waits_for_round_two_and_rapid_ambush_may_land_in_round_one() {
    let rapid = HeldReserve { rapid: true, ..ambush("r") };
    assert!(!may_arrive(&ambush("a"), 1), "p.13: any round after the first");
    assert!(may_arrive(&ambush("a"), 2) && may_arrive(&ambush("a"), 5));
    assert!(may_arrive(&rapid, 1), "Rapid Ambush: including the first");
    let step = arrival_next(&turn(1, 1, [vec![ambush("a")], vec![rapid]]));
    assert_eq!(step, ArrivalStep { slot: Some(2), ready: vec!["r".into()], alone: true }, "round 1: only Rapid Ambush");
}

#[test]
fn a_re_deployment_returns_in_its_one_round_and_a_mission_reserve_in_its_rolled_round() {
    let back = HeldReserve { return_round: 3, ..ambush("w") };
    assert_eq!([2, 3, 4].map(|r| may_arrive(&back, r)), [false, true, false], "the beginning of the next round only");
    let rolled = HeldReserve { mission_round: Some(4), ..ambush("m") };
    let missed = HeldReserve { mission_round: Some(0), ..ambush("n") };
    assert_eq!([3, 4].map(|r| may_arrive(&rolled, r)), [false, true], "only in the round its roll succeeded");
    assert!(!may_arrive(&missed, 4), "a failed roll stays off the table");
}

#[test]
fn a_side_that_passed_is_dry_and_the_other_side_lands_alone() {
    let mut t = turn(2, 1, [vec![ambush("a1"), ambush("a2")], vec![ambush("b1")]]);
    t.passed = [true, false];
    let step = arrival_next(&t);
    assert_eq!(step, ArrivalStep { slot: Some(2), ready: vec!["b1".into()], alone: true }, "a passed side is skipped");
    t.passed = [false, true];
    t.last = Some(1);
    let step = arrival_next(&t);
    assert_eq!((step.slot, step.alone), (Some(1), true), "after its own landing a side lands again when the other is dry");
    t.passed = [true, true];
    assert_eq!(arrival_next(&t).slot, None, "both passed: the round's arrivals are over");
}
