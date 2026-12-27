//! The step of a block whose enemy is gone after a melee.
//! Book: AoF: Regiments Advanced Rules v3.6.1, Consolidation Moves (p.11) and Pivoting (p.8).
use super::*;
use crate::regiment::{block, slot_offsets, Block};
use crate::regiment_move::Pose;
use crate::state::{Profiles, RegimentPose};
use crate::sim::post_melee_block::post_melee_block;
use crate::terrain::Terrain;

pub(super) fn open() -> Terrain {
    crate::mv::step::tests::board(vec![])
}

pub(super) fn seams() -> crate::Seams {
    crate::Seams { movement: true, hero_attach: true, ..Default::default() }
}

const BASE: f64 = 0.025;
pub(super) const HALF_DEPTH: f64 = 0.025;

/// Four regiment units, all out of the way; `block_at` stands the ones a case needs.
pub(super) fn table() -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    for p in list.iter_mut() {
        (p.game_system, p.base_w_mm, p.base_d_mm) = ("aofr".into(), 25.0, 25.0);
    }
    st.profiles = std::rc::Rc::new(Profiles { list, index: Default::default() });
    st.radii = std::rc::Rc::new(vec![vec![BASE / 2.0; 10]; 4]);
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![Vec::new(); 4]), std::rc::Rc::new(vec![None; 4]));
    st.regiment = vec![None; 4];
    for u in 0..4 {
        st.positions[u].clear();
        st.alive[u] = 0;
    }
    st
}

/// Unit `u` as a block of ten (5 x 2) centred at `x`, `z` inches, facing +Z.
pub(super) fn block_at(st: &mut State, u: usize, x: f64, z: f64) {
    let b = Block { centre: [x * IN2M, 0.0, z * IN2M], facing_rad: 0.0, frontage: 5, start_frontage: 5, half_extents: [2.5 * BASE, BASE] };
    st.regiment[u] = Some(RegimentPose { facing_rad: 0.0, anchor: b.to_world([0.0, BASE]), frontage: 5, start_models: 10 });
    st.positions[u] = slot_offsets(&[[BASE, BASE]; 10], 5).into_iter().map(|l| b.to_world(l)).collect();
    st.alive[u] = 10;
}

/// Unit 0 (a 5 x 2 block, 25 mm bases; unit 1 is its own side, units 2 and 3 are the enemy) stands alone at the table's centre facing +Z; the others are far off.
pub(super) fn alone() -> State {
    let mut st = table();
    block_at(&mut st, 0, 0.0, 0.0);
    st
}

/// Unit 0's step: turned by `deg` and/or moved by `x`, `z` inches.
fn step(st: &State, t: &Terrain, deg: f64, x: f64, z: f64) -> Result<(State, Vec<String>), String> {
    let b = block(st, 0).unwrap();
    let to = Pose { centre: [b.centre[0] + x * IN2M, 0.0, b.centre[2] + z * IN2M], facing_rad: b.facing_rad + deg.to_radians() };
    post_melee_block(st, 0, "A", to, seams(), t)
}

#[test]
fn a_block_turns_moves_or_stays() {
    let (st, t) = (alone(), open());
    let (turned, lines) = step(&st, &t, 180.0, 0.0, 0.0).unwrap();
    assert_eq!(lines, ["Consolidation: A turns 180 degrees"]);
    let (was, is) = (block(&st, 0).unwrap(), block(&turned, 0).unwrap());
    assert!((is.centre[2] - was.centre[2]).abs() < 1e-9, "the centre stays");
    assert!((turned.positions[0][0][0] + st.positions[0][0][0]).abs() < 1e-9, "the first model is mirrored: {:?}", turned.positions[0][0]);

    let (moved, lines) = step(&st, &t, 0.0, -2.0, -2.0).unwrap();
    assert_eq!(lines, ["Consolidation: A moves 2.8\""]);
    for (a, b) in st.positions[0].iter().zip(&moved.positions[0]) {
        assert!((b[0] - a[0] + 2.0 * IN2M).abs() < 1e-9 && (b[2] - a[2] + 2.0 * IN2M).abs() < 1e-9, "every model moves alike");
    }
    assert!((block(&moved, 0).unwrap().centre[0] - was.centre[0] + 2.0 * IN2M).abs() < 1e-9, "the anchor comes along");

    let (same, lines) = step(&st, &t, 0.0, 0.0, 0.0).unwrap();
    assert!(lines.is_empty() && same.positions[0] == st.positions[0]);
}

#[test]
fn both_too_far_and_immobile_are_refused() {
    let (mut st, t) = (alone(), open());
    assert!(step(&st, &t, 30.0, 1.0, 0.0).unwrap_err().contains("never both"));
    assert!(step(&st, &t, 0.0, 0.0, 4.0).unwrap_err().contains("up to 3\""));
    let mut list = st.profiles.list.clone();
    list[0].special_rules.push("Immobile".into());
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    assert!(step(&st, &t, 90.0, 0.0, 0.0).unwrap_err().contains("Immobile"));
    assert!(step(&st, &t, 0.0, 1.0, 0.0).unwrap_err().contains("Immobile"));
    assert!(step(&st, &t, 0.0, 0.0, 0.0).is_ok(), "it may stay");
}

/// A move never goes through a unit or a wall, and no end stands on or within 1" of a unit.
#[test]
fn units_and_walls_stop_a_move_but_not_a_turn() {
    let (mut st, t) = (alone(), open());
    // a block 1.2" of free ground ahead: a 3" move crosses into it, half an inch ends within 1"
    let gap = (2.0 * HALF_DEPTH) / IN2M + 1.2;
    block_at(&mut st, 1, 0.0, gap);
    assert!(step(&st, &t, 0.0, 0.0, 3.0).unwrap_err().contains("would end on"));
    assert!(step(&st, &t, 0.0, 0.0, 0.5).unwrap_err().contains("within 1\""));
    // a single model right ahead: the end of a 3" move is clear of it, the way is not
    let mut passed = alone();
    (passed.positions[1], passed.alive[1]) = (vec![[0.0, 0.0, 0.0375]], 1);
    assert!(step(&passed, &t, 0.0, 0.0, 3.0).unwrap_err().contains("through"));
    let wall = crate::mv::step::tests::board(vec![[[-0.3, 1.0 * IN2M], [0.3, 1.0 * IN2M]]]);
    assert!(step(&alone(), &wall, 0.0, 0.0, 2.0).unwrap_err().contains("wall"));
    assert!(step(&alone(), &wall, 180.0, 0.0, 0.0).is_ok(), "a turn crosses it");
}

/// The way is read without holes: a diagonal move of 1.95", and the tip of a wall that the block's rear corner brushes by
/// 0.7 mm half way between two readings a tenth of an inch apart. Both ends are clear of it.
#[test]
fn the_tip_of_a_wall_beside_the_way_stops_a_move() {
    let away = 1.95 * IN2M / 2f64.sqrt(); // on each axis
    let at = away * 10.5 / 20.0;
    let tip = [2.5 * BASE + at - 0.0007, -BASE + at + 0.0007];
    let wall = |inset: f64| {
        let tip = [tip[0] + inset, tip[1] - inset];
        crate::mv::step::tests::board(vec![[tip, [tip[0] + 0.1, tip[1] - 0.1]]])
    };
    let go = |t: &Terrain| step(&alone(), t, 0.0, away / IN2M, away / IN2M);
    assert!(go(&wall(0.0)).unwrap_err().contains("wall"));
    assert!(go(&wall(0.0015)).is_ok(), "a wall that ends beside the way stops nothing");
}

/// No part of a base leaves the table, at the end or anywhere on the circle of a turn.
#[test]
fn the_table_edge_stops_a_move_and_a_turn() {
    let t = open();
    let mut st = table();
    block_at(&mut st, 0, 0.0, 22.9); // the front edge a tenth of an inch inside the far edge
    assert!(step(&st, &t, 0.0, 0.0, 1.0).unwrap_err().contains("leave the table"));
    // half a turn ends where it began, but on the way the corners circle 1.5" beyond the table, either way round
    assert!(step(&st, &t, 180.0, 0.0, 0.0).unwrap_err().contains("leave the table"));
}

/// A board header without a table size has no edge to leave and no ground to read.
#[test]
fn a_board_without_a_size_stops_nothing() {
    let t = Terrain::default();
    assert!(step(&alone(), &t, 90.0, 0.0, 0.0).is_ok());
    assert!(step(&alone(), &t, 0.0, 0.0, 2.0).is_ok());
}
