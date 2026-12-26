//! U23a prove-only: the drag guards' Rust answer matches today's live GDScript answer.
use super::*;

fn base() -> DragInput {
    DragInput { playing: true, automatic: true, on_turn: 1, owner: 1, replacing: false, finished: false,
        arrival: false, lifecycle: true, open_self: false, open_host: false, activated: false, enforce: true,
        for_drag: true, name: "Squad".into(), in_reserve: false, mission_reserve: false }
}

#[test]
fn off_turn_and_reserve_answers_hold_the_live_order_and_words() {
    let mut x = base();
    x.playing = false;
    assert_eq!(drag_admission(&x).off_reason, "not_playing");
    x.playing = true; x.replacing = true; x.owner = 2;
    let a = drag_admission(&x);
    assert_eq!((a.off_turn, a.off_reason), (false, "replacing"));
    x.replacing = false;
    let a = drag_admission(&x);
    assert_eq!((a.off_turn, a.off_reason), (true, "turn"));
    x.owner = 1;
    assert_eq!(drag_admission(&x).off_reason, "on_turn");
    x.automatic = false; x.owner = 2;
    let a = drag_admission(&x);
    assert_eq!((a.off_turn, a.off_reason), (false, "on_turn"));
    x.automatic = true; x.owner = 1; x.name = "Hero".into(); x.in_reserve = true;
    assert_eq!(drag_admission(&x).reserve, "Hero is in Ambush reserve — it arrives at the start of a round, from the tray");
    x.mission_reserve = true;
    assert_eq!(drag_admission(&x).reserve, "Hero is a Mission Reserve — it arrives at the start of a round after a winning arrival roll");
    x.in_reserve = false;
    assert_eq!(drag_admission(&x).reserve, "");
}

#[test]
fn drag_gate_reports_the_first_admission_reason() {
    let mut x = base();
    x.finished = true; x.replacing = true;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (true, "finished"));
    x.finished = false; x.arrival = true;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (false, "replacing"));
    x.replacing = false; x.lifecycle = false;
    assert_eq!(drag_admission(&x).drag_reason, "arrival");
    x.arrival = false; x.open_self = true; x.open_host = true;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (false, "not_lifecycle"));
    x.lifecycle = true;
    assert_eq!(drag_admission(&x).drag_reason, "open_self");
    x.open_self = false;
    assert_eq!(drag_admission(&x).drag_reason, "open_host");
    x.open_host = false; x.owner = 2;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (false, "turn"));
    x.owner = 1; x.activated = true; x.enforce = false;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (false, "loose"));
    x.enforce = true;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (true, "unopened"));
    x.activated = false; x.for_drag = false;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.drag_reason), (true, "unopened"));
}

#[test]
fn only_the_offered_reserve_can_land_before_the_turn_opens() {
    let mut x = base();
    x.on_turn = 0;
    x.in_reserve = true;
    x.arrival = true;
    let a = drag_admission(&x);
    assert_eq!((a.blocked, a.off_turn, a.off_reason), (false, false, "arrival"));
    x.arrival = false;
    assert!(drag_admission(&x).off_turn);
}
