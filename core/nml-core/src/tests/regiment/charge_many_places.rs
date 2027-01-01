//! Where a target turns to help its charger it looks at every quarter inch of the charger's front, at the places the files of both reach, and
//! beside every corner of every other unit: on a full table more than a hundred. Many lie so close together that only rounding tells them
//! apart. A comparison that called two such places equal stopped the whole answer ("does not correctly implement a total order"), and the
//! charge was never made. AoF: Regiments Advanced Rules v3.6.1, Charge Moves. Inches; the target stands on the origin and faces +z.
use super::charge_reach::{facing_off, put, BASE_M};
use super::*;
use crate::regiment::Arc;
use crate::regiment_move::{charge_end, BlockMove, ChargeEnd, Ground};
use crate::terrain::Obb;

/// Unit 0 charges unit 1 straight ahead, on a table where the charger may come to rest where `stands` says and slide if `slides`.
fn straight(st: &State, target_holds: bool, slides: bool, stands: &dyn Fn(&State, usize) -> bool) -> ChargeEnd {
    let table = Obb { c: [0.0; 2], he: [36.0 * IN2M, 24.0 * IN2M], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    let way = |mv: &BlockMove| (mv.path.turn_rad == 0.0).then_some(false).ok_or_else(|| "not this way".to_string());
    charge_end(st, 0, 1, "A", 12.0, target_holds, &Ground { table, way: &way, stands, sweeps: &|_, u, _| slides || u != 0, walked: None }).unwrap()
}

/// Two blocks five wide, the charger 3" beside the target and unable to slide, so the target moves over to it. Far behind it stand `n` loose
/// models `step_m` apart, whose corners give as many places halfway.
fn beside_a_crowd(n: usize, step_m: f64) -> ChargeEnd {
    let mut st = facing_off(10, 10, 5, [3.0, 10.0], 180.0);
    put(&mut st, 2, 1, 1, [0.0, 0.0], 0.0);
    st.regiment[2] = None;
    st.positions[2] = (0..n).map(|k| [1.5 * IN2M + 3.0 * BASE_M + step_m * k as f64, 0.0, -10.0 * IN2M]).collect();
    st.alive[2] = n as _;
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    straight(&st, false, false, &|_, _| true)
}

/// RED: places less than a thousandth of a millimetre apart. However many there are, the charge ends where it does beside one of them: the
/// target stands square before the charger, all five models of each in contact.
#[test]
fn many_places_almost_alike_stop_no_charge() {
    for (n, step_m) in [(1, 0.0), (20, 3e-8), (20, 1e-7), (20, 2e-7), (30, 1e-7), (30, 2.2e-7)] {
        let end = beside_a_crowd(n, step_m);
        assert_eq!((end.side, end.models), (Some(Arc::Front), 5), "{n} {step_m}");
        assert!((end.target.unwrap().centre[0] - 3.0 * IN2M).abs() < 1e-9, "{n} {step_m}: {end:?}");
    }
}

/// Two places with as many models and as much front in contact, one file to either side of the middle, which is no ground to rest on: the block
/// takes the nearer one. It comes in half an inch beside the middle.
#[test]
fn of_two_places_alike_the_nearer_is_taken() {
    for side in [-1.0, 1.0] {
        let end = straight(&facing_off(10, 10, 5, [0.5 * side, 10.0], 180.0), true, true, &|st, _| st.regiment[0].unwrap().anchor[0].abs() > 0.9 * IN2M);
        assert!((end.charger.centre[0] - side * BASE_M).abs() < 1e-6, "{side}: {end:?}");
    }
}

/// Five files onto a side two bases deep: wherever the block stands, the whole side is in contact. It comes in with a seam between two files on
/// the middle of the side, so two models touch; it slides on until three do.
#[test]
fn more_models_go_before_a_shorter_way() {
    let end = straight(&facing_off(10, 10, 5, [10.0, BASE_M / 2.0 / IN2M], 270.0), true, true, &|_, _| true);
    let slid = (end.charger.centre[2] - end.via.centre[2]).abs();
    assert_eq!((end.side, end.models), (Some(Arc::FlankLeft), 3), "{end:?}");
    assert!(slid > 0.0 && slid <= BASE_M / 2.0 + 1e-6, "{slid}: {end:?}");
}
