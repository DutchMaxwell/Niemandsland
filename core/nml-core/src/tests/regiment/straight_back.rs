//! `PENDING_EPOCH_AOFR_RIGID_SEPARATION` (AoF: Regiments Advanced Rules v3.6.1, Consolidation Moves, p.11; spec RG-26): when
//! both sides stand after a melee, the charging block steps straight back to 1", its facing kept. There is nothing to choose, so
//! its owner is not asked.
use super::charge_align::{duel, fight_asking};
use super::*;
use crate::activation::Input;
use crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION as NEW;
use crate::regiment::block;

/// The whole charge of "a" into the front of "b" that hurts nobody, while the table would like to ask about the step back.
fn undecided(system: &str, epoch: u32) -> (State, Vec<String>) {
    let ask = Input::Choice { id: "post_melee:a".into(), option: String::new() };
    fight_asking(duel(system, 0.0, 8.0, 180.0), epoch, &[], None, Some(ask), |_, _| 1)
}

#[test]
fn the_block_steps_straight_back_and_nobody_is_asked() {
    let (st, log) = undecided("aofr", NEW);
    let b = block(&st, 0).unwrap();
    // flush before "b" its centre is 50 mm away; 1" further back, the front still toward "b"
    let want = [0.0, 0.05 + IN2M];
    assert!((b.centre[0] - want[0]).hypot(b.centre[2] - want[1]) < 1e-3, "{:?}", b.centre);
    assert!((b.facing_rad.abs() - std::f64::consts::PI).abs() < 1e-9, "{}", b.facing_rad);
    assert!(log.iter().any(|l| l.starts_with("Consolidation: a moves back 1")), "{log:#?}");
}

#[test]
#[should_panic(expected = "pullback")]
fn one_epoch_below_the_owner_is_asked() {
    undecided("aofr", NEW - 1);
}

#[test]
#[should_panic(expected = "pullback")]
fn loose_models_of_another_system_are_still_asked() {
    undecided("aof", NEW);
}
