//! D7 — `arrival_next`, the one source of the round-start arrival order, and `may_arrive`, the arrival window.
//! Book text: GF Advanced Rulebook v3.6 p.13 (Ambush): "At the start of any round after the first, you may place
//! the unit anywhere on the table over 9" away from enemy units. [...] Players alternate in placing Ambush units,
//! starting with the player that activates next." Army books 3.6: Rapid Ambush "may be deployed at the start of
//! any round, including the first"; Ambush Re-Deployment "deploy it as if it had Ambush at the beginning of the
//! next round".

use crate::deployment::{arrival_next, arrival_opener, arrival_round, may_arrive, ArrivalStep, ArrivalTurn, HeldReserve};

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
fn the_side_that_did_not_take_the_last_activation_opens_the_arrivals() {
    // p.7: "On each new round the player that finished activating first on the last round gets the first turn".
    assert_eq!((arrival_opener(1), arrival_opener(2)), (2, 1));
    for (last_activator, opener) in [(1u8, 2u8), (2, 1)] {
        for stale in [0u8, 1, 2] {
            let mut t = turn(2, stale, [vec![ambush("a1"), ambush("a2")], vec![ambush("b1"), ambush("b2")]]);
            t.last_activator = Some(last_activator);
            let slots: Vec<u8> = drive(t).iter().map(|p| p.0).collect();
            assert_eq!(slots, vec![opener, 3 - opener, opener, 3 - opener], "the fact names the opener, `opener` is not read");
        }
    }
    let mut t = turn(2, 1, [vec![], vec![ambush("b1")]]);
    t.last_activator = Some(1);
    assert_eq!(arrival_next(&t).slot, Some(2), "the opener lands when it holds a ready unit");
    t.last_activator = Some(2);
    assert_eq!(arrival_next(&t).slot, Some(2), "an opener with nothing ready is skipped");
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

#[test]
fn the_window_opens_in_the_round_the_snapshot_carries() {
    let back = HeldReserve { rapid: true, return_round: 4, ..ambush("w") };
    let rolled = HeldReserve { mission_round: Some(3), ..ambush("m") };
    let missed = HeldReserve { rapid: true, mission_round: Some(0), ..ambush("n") };
    assert_eq!(arrival_round(&ambush("a")), 2, "p.13: any round after the first");
    assert_eq!(arrival_round(&HeldReserve { rapid: true, ..ambush("r") }), 1, "Rapid Ambush: including the first");
    assert_eq!(arrival_round(&back), 4, "a Re-Deployment returns at the beginning of the next round, even with Rapid Ambush");
    assert_eq!(arrival_round(&rolled), 3, "a mission reserve arrives in the round its roll succeeded");
    assert_eq!(arrival_round(&missed), -1, "no winning roll yet: no date");
    for u in [ambush("a"), HeldReserve { rapid: true, ..ambush("r") }, back, rolled, missed] {
        let first = (1..=6).find(|&r| may_arrive(&u, r)).unwrap_or(-1);
        assert_eq!(arrival_round(&u), first, "{}: the window opens where may_arrive first says yes", u.key);
    }
}

#[test]
fn two_human_tables_reoffer_successful_placements_only_from_143() {
    use crate::acts::{EPOCH_142_SOLO_ARRIVAL_BLOCKERS, EPOCH_143_AMBUSH_ALTERNATION};
    for mode in ["hotseat", "online"] {
        for opener in [1_u8, 2] {
            let slots = |epoch: u32, other_passed: bool| {
                let mut t: ArrivalTurn = serde_json::from_value(serde_json::json!({
                    "round": 2, "opener": opener, "mode": mode, "rules_epoch": epoch,
                    "held": [[{"key": "a"}, {"key": "b"}], [{"key": "c"}, {"key": "d"}]]
                })).unwrap();
                t.passed[usize::from(2 - opener)] = other_passed;
                drive(t).into_iter().map(|(slot, _)| slot).collect::<Vec<_>>()
            };
            let other = 3 - opener;
            assert_eq!(slots(EPOCH_142_SOLO_ARRIVAL_BLOCKERS, false), [opener, other]);
            assert_eq!(slots(EPOCH_143_AMBUSH_ALTERNATION, false), [opener, other, opener, other]);
            assert_eq!(slots(EPOCH_142_SOLO_ARRIVAL_BLOCKERS, true), [opener]);
            assert_eq!(slots(EPOCH_143_AMBUSH_ALTERNATION, true), [opener, opener]);
        }
    }
}

#[test]
fn two_human_tables_consume_an_offer_even_when_the_held_list_does_not_change() {
    for mode in ["hotseat", "online"] {
        for opener in [1, 2] {
            let mut t: ArrivalTurn = serde_json::from_value(serde_json::json!({
                "round": 2, "opener": opener, "mode": mode,
                "held": [[{"key": "a"}, {"key": "b"}], [{"key": "c"}, {"key": "d"}]]
            })).unwrap();
            assert_eq!(arrival_next(&t).slot, Some(opener));
            t.last = Some(opener);
            let other = usize::from(2 - opener);
            t.held[other].remove(0);
            let next = arrival_next(&t);
            assert_eq!(next.slot, Some(3 - opener));
            assert_eq!(next.ready, vec![t.held[other][0].key.clone()]);
            assert!(next.alone);
            t.last = next.slot;
            assert_eq!(arrival_next(&t), ArrivalStep::default());
            t.last = None;
            t.held[other].clear();
            assert_eq!(arrival_next(&t).slot, Some(opener));
            t.last = Some(opener);
            assert_eq!(arrival_next(&t), ArrivalStep::default(), "timeout or pass with no opponent");
        }
    }
}

/// The objective lies near an end of the line, outside the legacy centre disc.
#[test]
fn solo_handover_keeps_the_old_landing_only_before_epoch_142() {
    use crate::acts::{EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT, EPOCH_142_SOLO_ARRIVAL_BLOCKERS};
    use crate::deployment::{arrival_projection, arrive_one_in, ArrivalZone, FieldUnit, Occupied, Rect};

    fn gap(epoch: u32) -> f64 {
        let board = super::empty_board();
        let half = 24.0 * crate::IN2M;
        let zone = ArrivalZone::Rect(Rect::new(-half, -half, 2.0 * half, 2.0 * half));
        let r = 0.016;
        let models = (-3..=3).map(|i| ((f64::from(i) * 0.04, 0.0), r, true)).collect();
        let line = FieldUnit { alive: true, models, ..FieldUnit::default() };
        let turn = ArrivalTurn { solo_epoch: Some(epoch), ..ArrivalTurn::default() };
        let (mut occupied, enemies) = if turn.refresh_solo_blockers() {
            let bases = line.models.iter().map(|&(pos, radius, _)| Occupied { pos, radius }).collect();
            (bases, arrival_projection(std::slice::from_ref(&line)).enemies)
        } else {
            (vec![Occupied { pos: (0.0, 0.0), radius: 0.05 }], vec![])
        };
        let (x, y) = arrive_one_in(&zone, None, &[(0.10, 0.0)], &mut occupied, &enemies, &[], 9.0 * crate::IN2M,
            &board, r, &[], r, false, epoch);
        assert!(x.is_finite() && y.is_finite());
        line.models.iter().map(|&((a, b), radius, _)| (x - a).hypot(y - b) - r - radius).fold(f64::INFINITY, f64::min)
    }

    assert!(gap(EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT) < 0.0, "the old landing overlaps the line");
    assert!(gap(EPOCH_142_SOLO_ARRIVAL_BLOCKERS) > 9.0 * crate::IN2M, "every new base projects its distance");
}
