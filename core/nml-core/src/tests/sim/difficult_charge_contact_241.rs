//! A charge's last step into base contact counts toward the 6" Difficult Terrain cap, from
//! `PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT` (GF / AoF Core Rules v3.6.1, Difficult Terrain). Below that epoch the snap and
//! the close-in contact step were measured outside the cap, so a charge over 6" could take its last step with the base
//! edge into Difficult ground.

use super::charge_finished_landing_199::{board, scene};
use crate::acts::{PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT as NEW, PENDING_EPOCH_TURNED_OVAL_BASE as OLD};
use crate::geom;
use crate::mv::step::{Landing, MoveRules, Mover};
use crate::state::State;
use crate::terrain::{base_in_terrain, is_difficult, Terrain, FOREST};
use crate::IN2M;

const BAND: f64 = 12.0;
const CHARGER: [[f64; 2]; 1] = [[-2.0, 0.0]];
const TARGET: [f64; 2] = [1.5, 6.6];

fn moved_in(from: [f64; 3], to: [f64; 3]) -> f64 {
    (to[0] - from[0]).hypot(to[2] - from[2]) / IN2M
}

fn in_difficult(st: &State, t: &Terrain, p: [f64; 3]) -> bool {
    base_in_terrain([p[0] as f32, 0.0, p[2] as f32], st.radii[0][0], t, is_difficult)
}

/// The computer's charge (the core step path): the landing, the per-model snap and the close-in by the table's step path.
/// Answers whether the declaration gate offers the charge and where the charger ends.
fn computer(st: &State, t: &Terrain, epoch: u32) -> (bool, [f64; 3]) {
    let rules = MoveRules { rules_epoch: epoch };
    let declared = rules.charge_reach(st, t, 0, 1, BAND, true).expect("a board").reaches;
    let mut next = st.clone();
    if let Some(land) = rules.charge_move_direct(st, t, 0, 1, BAND, true, true, crate::mv::FAST_PLANNER_GUARD) {
        land.place(&mut next);
        let arcs = land.arcs();
        let snap = rules.snap_charge_state_per_model(&mut next, t, 0, 1, &arcs, land.budget_in, true);
        if snap.is_some_and(|s| s.0 >= 0.0) {
            rules.charge_close_in_state(&mut next, st, t, 0, 1, &arcs, land.budget_in, true, land.toll());
        }
    }
    (declared, next.positions[0][0])
}

/// The player's Auto charge over the table door (`movecall::charge_landing`): `charge_move`, the snap and the close-in.
fn door(st: &State, t: &Terrain, epoch: u32) -> [f64; 3] {
    let rules = MoveRules { rules_epoch: epoch };
    let mut land = rules.charge_move(st, t, 0, 1, BAND, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
    land.snap_charge_on(st, t, 0, 1, epoch);
    rules.close_charge(st, t, &mut land, 0, 1);
    geom::to_f64(land.end[0])
}

/// Only the last 0.25" of a charge of 6.21" touches the Difficult cell x 0..3", z 6..9": below the epoch the snap takes it
/// and the base ends in Difficult over the cap; from the epoch the last step is held to the cap, by the computer and by
/// the player's Auto move alike.
#[test]
fn last_step_into_difficult_ground_is_held_to_the_cap_241() {
    let t = board(&[[15, 17, FOREST]]);
    let (st, _) = scene(&CHARGER, TARGET);
    let (old_declared, old_end) = computer(&st, &t, OLD);
    assert!(old_declared, "below the epoch the charge is offered");
    assert!(in_difficult(&st, &t, old_end) && moved_in(st.positions[0][0], old_end) > 6.0 + 0.01,
        "below the epoch the last step enters Difficult over the cap: {old_end:?}");
    let (declared, end) = computer(&st, &t, NEW);
    assert!(declared && !in_difficult(&st, &t, end),
        "epoch {NEW}: the charge takes another spot outside Difficult: declared={declared} end={end:?}");
    let by_door = door(&st, &t, NEW);
    assert!(!in_difficult(&st, &t, by_door),
        "epoch {NEW}: the player's Auto charge takes another spot outside Difficult: {by_door:?}");
}

/// A unit that ignores Difficult ground (Strider or Flying, the table's `charge_no_difficult` stamp) keeps its last step
/// into the cell, as below the epoch.
#[test]
fn a_unit_that_ignores_difficult_ground_keeps_its_last_step_241() {
    let t = board(&[[15, 17, FOREST]]);
    let (mut st, _) = scene(&CHARGER, TARGET);
    st.charge_no_difficult[0] = true;
    let (declared, end) = computer(&st, &t, NEW);
    assert!(declared && in_difficult(&st, &t, end) && moved_in(st.positions[0][0], end) > 6.0,
        "the exempt writer keeps its last step: declared={declared} end={end:?}");
}

/// The 6" cap belongs to the whole unit: A walked 5" and its 0.21" last step takes its base edge into the forest, while B
/// walked 8" over clear ground; neither may take the step, by the computer's snap and by the door's alike.
#[test]
fn the_cap_is_the_whole_unit_s_way_241() {
    let t = board(&[[15, 17, FOREST]]);
    let (dx, dz) = (TARGET[0] + 2.0, TARGET[1]);
    let len = (dx * dx + dz * dz).sqrt();
    let a_end = [-2.0 + 6.0 * dx / len, 6.0 * dz / len];
    let b_end = [-2.0, 5.0];
    let (st, _) = scene(&[a_end, b_end], TARGET);
    let end = vec![geom::to_f32([a_end[0] * IN2M, 0.0, a_end[1] * IN2M]), geom::to_f32([b_end[0] * IN2M, 0.0, b_end[1] * IN2M])];
    let land = || Landing { sidestep_spent: false, shorten_covered: true, movers: vec![Mover { unit: 0, model: 0 }, Mover { unit: 0, model: 1 }],
        end: end.clone(), budget_in: BAND, arc_in: 8.0, climb_in: 0.0, dangerous: vec![false; 2],
        trails: vec![vec![[0.0, 0.0], [5.0, 0.0]], vec![[0.0, 0.0], [8.0, 0.0]]], call: None, charge_cut: false, notes: Default::default(), pose: None, hit: None };
    let (rules, old) = (MoveRules { rules_epoch: NEW }, MoveRules { rules_epoch: OLD });
    let (mut pc, mut oc, mut l1, mut l2) = (st.clone(), st.clone(), land(), land());
    let (snap_pc, snap_door) = (rules.snap_charge_state_per_model(&mut pc, &t, 0, 1, &l1.arcs(), BAND, true), l1.snap_charge_on(&st, &t, 0, 1, NEW));
    assert!(snap_pc.is_some_and(|s| s.0 < 0.0) && snap_door.is_some_and(|s| s < 0.0), "whole-unit cap: pc={snap_pc:?} door={snap_door:?}");
    assert_eq!(pc.positions[0], st.positions[0], "no model takes the step into Difficult ground");
    assert!(old.snap_charge_state_per_model(&mut oc, &t, 0, 1, &l2.arcs(), BAND, true).is_some_and(|s| s.0 > 0.0)
        && l2.snap_charge_on(&st, &t, 0, 1, OLD).is_some_and(|s| s > 0.0), "below the epoch the step fits A's own way");
    assert!(in_difficult(&st, &t, oc.positions[0][0]), "below the epoch A's base ends in the forest");
}

/// The mover whose own part of the step breaks the cap stays first: A walked 5.0" and its step enters the forest, B walked
/// 5.9" on clear ground and its step would take it over 6". B stays, A makes contact, by the computer and the door alike.
#[test]
fn the_mover_over_the_cap_stays_and_the_other_closes_in_241() {
    let t = board(&[[15, 17, FOREST]]);
    let (dx, dz) = (TARGET[0] + 2.0, TARGET[1]);
    let len = (dx * dx + dz * dz).sqrt();
    let a_end = [-2.0 + 6.0 * dx / len, 6.0 * dz / len];
    let (st, _) = scene(&[a_end, [-2.0, 5.0]], TARGET);
    let end = vec![geom::to_f32([a_end[0] * IN2M, 0.0, a_end[1] * IN2M]), geom::to_f32([-2.0 * IN2M, 0.0, 5.0 * IN2M])];
    let land = || Landing { sidestep_spent: false, shorten_covered: true, movers: vec![Mover { unit: 0, model: 0 }, Mover { unit: 0, model: 1 }],
        end: end.clone(), budget_in: BAND, arc_in: 5.9, climb_in: 0.0, dangerous: vec![false; 2],
        trails: vec![vec![[0.0, 0.0], [5.0, 0.0]], vec![[0.0, 0.0], [5.9, 0.0]]], call: None, charge_cut: false, notes: Default::default(), pose: None, hit: None };
    let rules = MoveRules { rules_epoch: NEW };
    let (mut pc, l1, mut l2) = (st.clone(), land(), land());
    let (snap_pc, snap_door) = (rules.snap_charge_state_per_model(&mut pc, &t, 0, 1, &l1.arcs(), BAND, true), l2.snap_charge_on(&st, &t, 0, 1, NEW));
    assert!(snap_pc.is_some_and(|s| s.0 > 0.0) && snap_door.is_some_and(|s| s > 0.0), "A still makes contact: pc={snap_pc:?} door={snap_door:?}");
    assert!(pc.positions[0][0] != st.positions[0][0] && pc.positions[0][1] == st.positions[0][1], "A moves, B stays: {:?}", pc.positions[0]);
    assert!(l2.end[0] != l1.end[0] && l2.end[1] == l1.end[1], "the door moves A and leaves B: {:?}", l2.end);
    assert!(in_difficult(&st, &t, pc.positions[0][0]), "A's last step still enters the forest");
}
