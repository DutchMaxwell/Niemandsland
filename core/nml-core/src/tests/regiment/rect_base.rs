//! A rectangular base (25 x 50 mm) in the block geometry: the front arc opens from its own corners and a Charge ends in
//! contact on its own width and depth (AoF: Regiments Advanced Rules v3.6.1, Line of Sight; Charge Moves).
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING as ARC;
use crate::regiment::{block, gap_in, shooting_arc, slot_offsets, Arc, Block};
use crate::regiment_move::charge_reach;
use crate::state::RegimentPose;

const W_M: f64 = 0.025;
const D_M: f64 = 0.050;

/// Four units on `w` x `d` mm bases off the table, none joined.
fn table(w: f64, d: f64) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), w, d);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    (st.positions, st.regiment) = (vec![Vec::new(); 4], vec![None; 4]);
    st
}

/// Unit `u` as a block of ten 25 x 50 mm models, five wide, its frame centred on `z` metres, facing `deg` degrees.
fn put(st: &mut State, u: usize, z: f64, deg: f64) {
    let (yaw, half_extents) = (deg.to_radians(), [2.5 * W_M, D_M]);
    let frame = Block { centre: [0.0, 0.0, z], facing_rad: yaw, frontage: 5, start_frontage: 5, half_extents };
    st.positions[u] = slot_offsets(&[[W_M, D_M]; 10], 5).into_iter().map(|l| frame.to_world(l)).collect();
    st.alive[u] = 10;
    st.regiment[u] = Some(RegimentPose { facing_rad: yaw, anchor: frame.to_world([0.0, half_extents[1]]), frontage: 5, start_models: 10 });
}

/// The corner ray of a 25 x 50 base starts 12.5 mm to the side and 25 mm ahead of its centre: a point 205 mm ahead and
/// 200 mm to the side lies outside it, though a 50 x 50 base (the longer side for both) would hold it.
#[test]
fn a_rectangular_bases_front_arc_opens_from_its_own_corners() {
    let holds = |w: f64, d: f64, z: f64| {
        let mut st = table(w, d);
        put(&mut st, 0, 0.0, 0.0);
        shooting_arc(&st, 0, ARC).expect("an aofr block").holds([0.0; 3], [0.2, 0.0, z], 0.0)
    };
    assert!(!holds(25.0, 50.0, 0.205) && holds(50.0, 50.0, 0.205));
    assert!(holds(25.0, 50.0, 0.215));
}

/// A straight Charge of one rectangular block at another ends with the front ranks touching.
#[test]
fn a_rectangular_charge_ends_in_base_contact() {
    let mut st = table(25.0, 50.0);
    put(&mut st, 1, 0.0, 0.0);
    put(&mut st, 0, 10.0 * IN2M, 180.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    let to = Block { centre: m.path.to.centre, facing_rad: m.path.to.facing_rad, ..block(&st, 0).unwrap() };
    let from = block(&st, 0).unwrap();
    let mut end = st.clone();
    end.positions[0] = st.positions[0].iter().map(|&p| to.to_world(from.to_local(p))).collect();
    end.regiment[0].as_mut().unwrap().anchor = to.to_world([0.0, from.half_extents[1]]);
    assert!((from.half_extents[0] - 2.5 * W_M).abs() < 1e-12 && (from.half_extents[1] - D_M).abs() < 1e-12, "{from:?}");
    assert!(gap_in(&end, 0, 1).unwrap() <= 0.01, "{:?}", gap_in(&end, 0, 1));
    assert!((m.path.to.centre[2] - 2.0 * D_M).abs() < 0.001, "two half depths apart: {:?}", m.path.to.centre);
}
