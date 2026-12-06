//! `gate_break`: a mission's distance gates for a unit a player placed, judged by the core (`SoloController.gate_violation`
//! asks it): enemy and marker minimums base edge to base edge, the friend reach for every unit after the side's first.

use crate::deployment::{gate_break, GateBreak, Occupied};

const IN: f64 = crate::IN2M;

fn at(x_in: f64) -> Occupied {
    Occupied { pos: (x_in * IN, 0.0), radius: 0.5 * IN }
}

#[test]
fn the_enemy_gate_is_base_edge_to_base_edge() {
    let me = [at(0.0)];
    assert_eq!(gate_break(&me, 12.0, 0.0, 0.0, &[at(12.9)], &[], &[]), Some(GateBreak::FromEnemy(12.0)), "11.9 in edge to edge");
    assert_eq!(gate_break(&me, 12.0, 0.0, 0.0, &[at(13.1)], &[], &[]), None, "12.1 in clears it");
}

#[test]
fn a_marker_is_a_point_and_the_friend_gate_spares_the_first_unit() {
    let me = [at(0.0)];
    assert_eq!(gate_break(&me, 0.0, 6.0, 0.0, &[], &[(6.4 * IN, 0.0)], &[]), Some(GateBreak::FromMarker(6.0)));
    assert_eq!(gate_break(&me, 0.0, 6.0, 0.0, &[], &[(6.6 * IN, 0.0)], &[]), None);
    assert_eq!(gate_break(&me, 0.0, 0.0, 6.0, &[], &[], &[]), None, "the side's first unit");
    assert_eq!(gate_break(&me, 0.0, 0.0, 6.0, &[], &[], &[at(20.0)]), Some(GateBreak::FromFriend(6.0)));
    assert_eq!(gate_break(&me, 0.0, 0.0, 6.0, &[], &[], &[at(6.5)]), None, "5.5 in edge to edge");
}

#[test]
fn the_enemy_gate_is_read_first() {
    assert_eq!(gate_break(&[at(0.0)], 12.0, 6.0, 6.0, &[at(5.0)], &[(1.0 * IN, 0.0)], &[at(30.0)]), Some(GateBreak::FromEnemy(12.0)));
}
