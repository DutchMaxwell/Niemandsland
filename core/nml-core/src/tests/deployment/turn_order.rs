//! D6 — `deploy_next`, the one source of the deployment's turn order (both core loops and the table's FSM follow
//! it). Book text: GF Advanced Rulebook v3.6 p.6 "the players continue alternating in placing one unit each, until
//! all units have been deployed"; Scouts deploy after all other units, alternating from the roll-off winner; the
//! Attack & Defend mission sheets deploy in phases ("the defender must first deploy half of its units").

use crate::deployment::{deploy_next, DeployStage, TurnState, TurnStep};

fn st(first: u8, main: [usize; 2], scouts: [usize; 2]) -> TurnState {
    TurnState { first, main_total: main, scouts_total: scouts, ..TurnState::default() }
}

/// Drives `deploy_next` the way the core loops do and returns the (slot, stage) of every single placement.
fn drive(mut s: TurnState) -> (Vec<(u8, DeployStage)>, TurnStep) {
    let mut out = Vec::new();
    loop {
        let step = deploy_next(&s);
        let Some(slot) = step.slot else { return (out, step) };
        let k = usize::from(slot - 1);
        for _ in 0..step.owed {
            out.push((slot, step.stage));
            if step.stage == DeployStage::Scout { s.scouts_placed[k] += 1 } else { s.main_placed[k] += 1 }
        }
        let same = s.stage == DeployStage::Phase && s.phase_i == step.phase_i;
        s.phase_done = if same { s.phase_done } else { 0 } + step.owed;
        (s.stage, s.last, s.phase_i) = (step.stage, Some(slot), step.phase_i);
    }
}

fn slots(v: &[(u8, DeployStage)]) -> Vec<u8> {
    v.iter().map(|p| p.0).collect()
}

#[test]
fn the_roll_off_winner_places_first_and_the_sides_alternate_one_unit_each() {
    let (v, end) = drive(st(2, [3, 3], [0, 0]));
    assert_eq!(slots(&v), vec![2, 1, 2, 1, 2, 1], "p.6: alternating one unit each, the winner first");
    assert_eq!(end.stage, DeployStage::Done);
    let (v, _) = drive(st(1, [1, 4], [0, 0]));
    assert_eq!(slots(&v), vec![1, 2, 2, 2, 2], "a dry side is skipped; the longer roster finishes alone");
    assert_eq!(deploy_next(&st(1, [0, 4], [0, 0])).owed, 4, "a side alone owes all it has left in one turn");
}

#[test]
fn scouts_deploy_after_every_main_unit_alternating_from_the_roll_off_winner() {
    let (v, _) = drive(st(1, [2, 1], [1, 2]));
    let main: Vec<_> = v.iter().filter(|p| p.1 == DeployStage::Main).map(|p| p.0).collect();
    let scout: Vec<_> = v.iter().filter(|p| p.1 == DeployStage::Scout).map(|p| p.0).collect();
    assert_eq!(main, vec![1, 2, 1]);
    assert_eq!(scout, vec![1, 2, 2], "slot 1 placed the last main unit, yet the Scout stage starts with the winner");
    let s = TurnState { last: Some(1), ..st(1, [0, 0], [0, 1]) };
    assert_eq!(deploy_next(&s).slot, Some(2), "the winner without scouts is skipped");
    assert_eq!(drive(st(2, [1, 1], [0, 0])).1.stage, DeployStage::Done, "no scouts: no Scout stage");
}

#[test]
fn a_hand_over_of_several_units_still_gives_the_other_side_one_turn() {
    // the table's warn-and-allow (KNOWN DEVIATION from one-by-one): slot 1 put 3 units down in its turn
    let s = TurnState { last: Some(1), main_placed: [3, 0], ..st(1, [5, 5], [0, 0]) };
    let step = deploy_next(&s);
    assert_eq!((step.slot, step.owed), (Some(2), 1));
}

#[test]
fn a_side_that_declares_it_is_out_is_dry_for_that_stage_only() {
    let s = TurnState { last: Some(2), out: [true, false], ..st(1, [9, 3], [1, 0]) };
    let step = deploy_next(&s);
    assert_eq!((step.stage, step.slot, step.owed), (DeployStage::Main, Some(2), 3), "the other side places its rest");
    let s = TurnState { out: [true, false], main_placed: [0, 3], ..s };
    let step = deploy_next(&s);
    assert_eq!((step.stage, step.slot), (DeployStage::Scout, Some(1)), "out of main units is not out of scouts");
    let s = TurnState { stage: DeployStage::Scout, scouts_out: [true, false], ..s };
    assert_eq!(deploy_next(&s).stage, DeployStage::Done);
}

fn phased(phases: &[(usize, &str)], main: [usize; 2], reserve: [bool; 2]) -> TurnState {
    TurnState {
        stage: DeployStage::Phase,
        phases: phases.iter().map(|&(k, s)| (k, s.to_string())).collect(),
        reserve,
        ..st(1, main, [1, 1])
    }
}

#[test]
fn phases_owe_their_share_in_order_then_the_scouts_alternate() {
    // Ambush: defender (slot 2) half, attacker (slot 1) all, defender the rest
    let (v, end) = drive(phased(&[(1, "half"), (0, "all"), (1, "rest")], [3, 5], [false, false]));
    assert_eq!(slots(&v), vec![2, 2, 1, 1, 1, 2, 2, 2, 1, 2], "half = floor(5 / 2), all, rest, then scouts from first");
    assert_eq!(end.reserved, [0, 0]);
    let s = TurnState { phase_done: 1, main_placed: [0, 1], ..phased(&[(1, "half"), (0, "all")], [3, 5], [false, false]) };
    let step = deploy_next(&s);
    assert_eq!((step.phase_i, step.slot, step.owed), (0, Some(2), 1), "mid-phase: what the phase still owes");
    let s = TurnState { phase_done: 3, main_placed: [0, 3], ..s };
    assert_eq!((deploy_next(&s).phase_i, deploy_next(&s).slot), (1, Some(1)), "over-paid: the next phase");
}

#[test]
fn a_phase_owing_nothing_is_passed_and_a_reserve_side_sets_its_leftovers_aside() {
    // The Rescue: both sides deploy half, the other half goes into reserve
    let (v, end) = drive(phased(&[(1, "half"), (0, "half")], [5, 1], [true, true]));
    assert_eq!(slots(&v), vec![1, 1, 1, 2], "slot 2's half of 1 is 0: passed; then the scouts");
    assert_eq!(end.reserved, [3, 1], "the leftovers are set aside, never placed");
    let (v, end) = drive(phased(&[(1, "half")], [2, 4], [false, false]));
    assert_eq!(slots(&v), vec![2, 2, 1, 1, 2, 2, 1, 2], "no reserve: the tail places the leftovers, slot 1 first");
    assert_eq!(end.reserved, [0, 0]);
}

#[test]
fn the_answer_says_when_a_side_places_alone_and_which_phase_it_opens_or_passes() {
    let s = TurnState { last: Some(1), ..st(1, [3, 3], [0, 0]) };
    assert!(!deploy_next(&s).alone, "both sides have units: the turns alternate");
    let s = TurnState { out: [false, true], ..s };
    let step = deploy_next(&s);
    assert!(step.alone && step.owed == 3, "the other side is out: this side places its rest");
    // The Rescue with a one-unit defender (slot 2): its half of 1 is 0, passed; the attacker's half opens
    let s = phased(&[(1, "half"), (0, "half")], [5, 1], [true, true]);
    let step = deploy_next(&s);
    assert_eq!((step.phase_i, step.skipped.clone(), step.opens, step.owed), (1, vec![0], true, 2));
    let s = TurnState { phase_i: 1, phase_done: 1, main_placed: [1, 0], ..s };
    let step = deploy_next(&s);
    assert_eq!((step.opens, step.owed, step.skipped.len()), (false, 1, 0), "the phase goes on: not opened again");
    let s = TurnState { phase_done: 2, main_placed: [2, 0], ..s };
    let step = deploy_next(&s);
    assert_eq!((step.stage, step.reserved, step.skipped.len()), (DeployStage::Scout, [3, 1], 0), "a paid phase is not passed");
}
