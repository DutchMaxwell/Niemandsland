//! The computer's turn toward the nearest living enemy, after a melee or while a Shaken block recovers.
//! Book: AoF: Regiments Advanced Rules v3.6.1, Pivoting (p.8).
use super::post_melee_block::{alone, block_at, open, seams, HALF_DEPTH};
use super::*;
use crate::regiment_face::face_nearest;

#[test]
fn the_computer_turns_toward_the_nearest_living_enemy() {
    let t = open();
    let faced = |st: &State, limit: f64| face_nearest(st, 0, "A", limit, seams(), &t).map(|p| p.facing_rad.to_degrees().round());
    let mut st = alone();
    block_at(&mut st, 2, 12.0, 0.0);
    assert_eq!(faced(&st, 180.0), Some(90.0), "it lies to the block's left");
    assert_eq!(faced(&st, 45.0), Some(45.0), "as far as the limit allows");
    block_at(&mut st, 2, 1.0, -12.0);
    assert_eq!(faced(&st, 90.0), Some(90.0), "behind: the limit, the short way round");
    // a nearer enemy that is destroyed does not count
    block_at(&mut st, 3, -6.0, 0.0);
    st.alive[3] = 0;
    block_at(&mut st, 2, 12.0, 0.0);
    assert_eq!(faced(&st, 180.0), Some(90.0));
    assert_eq!(faced(&alone(), 180.0), None, "no enemy");
}

/// An obstructed turn is no turn.
#[test]
fn an_obstructed_turn_is_none() {
    let t = open();
    let mut st = alone();
    block_at(&mut st, 2, 12.0, 0.0);
    assert!(face_nearest(&st, 0, "A", 180.0, seams(), &t).is_some(), "free, it turns");
    // a model of its own side right behind the flank of the turned block
    (st.positions[1], st.alive[1]) = (vec![[0.0, 0.0, -HALF_DEPTH - 0.055]], 1);
    assert!(face_nearest(&st, 0, "A", 180.0, seams(), &t).is_none());
}
