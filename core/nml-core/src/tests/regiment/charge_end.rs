//! A whole charge: the approach, then flush on the charged facing; the target realigns when another unit stands in the way.
//! Book: AoF: Regiments Advanced Rules v3.6.1, Charge Moves; spec RG-15, RG-16. Inches; the target's block centre is the
//! origin and it faces +z (its left is +x); 25 mm bases, so a rank of five is 4.92" wide and 0.98" deep.
use super::charge_reach::{facing_off, put, BASE_IN, BASE_M, TOUCH_IN};
use super::*;
use crate::regiment::{block, gap_in, obb_gap_m, overlaps, Arc, Block};
use crate::regiment_move::{charge_pose, ChargeEnd, Ground, Pose};

/// `regiment_move::charge_end` over open ground.
fn charge_end(st: &State, charger: usize, target: usize, name: &str, band: f64, holds: bool, table: &Obb) -> Result<ChargeEnd, String> {
    let ground = Ground { table: table.clone(), way: &|_| Ok(false), stands: &|_, _| true, sweeps: &|_, _, _| true, walked: None };
    crate::regiment_move::charge_end(st, charger, target, name, band, holds, &ground)
}
use crate::terrain::Obb;

const OVERLAP_M: f64 = 0.0005;
/// A 6 x 4 foot table, wide enough that no charge here ends near its edge.
const TABLE: Obb = Obb { c: [0.0; 2], he: [36.0 * IN2M, 24.0 * IN2M], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };

/// `st` with unit `u` (and its joined Heroes) carried to `to`.
fn carried(st: &State, u: usize, to: Pose) -> State {
    let (b, mut e) = (block(st, u).unwrap(), st.clone());
    let frame = Block { centre: to.centre, facing_rad: to.facing_rad, ..b };
    for m in std::iter::once(u).chain(st.attached[u].iter().copied()) {
        e.positions[m] = st.positions[m].iter().map(|&p| frame.to_world(b.to_local(p))).collect();
    }
    let pose = e.regiment[u].as_mut().unwrap();
    (pose.facing_rad, pose.anchor) = (to.facing_rad, frame.to_world([0.0, b.half_extents[1]]));
    e
}

/// The board after `end`.
fn after(st: &State, end: &ChargeEnd) -> State {
    let e = carried(st, 0, end.charger);
    end.target.map_or(e.clone(), |t| carried(&e, 1, t))
}

/// How many models of unit `u` stand in base contact with unit `v`, both square blocks.
fn in_contact(st: &State, u: usize, v: usize) -> usize {
    let bases = |u: usize| -> Vec<Obb> {
        let yaw = block(st, u).unwrap().facing_rad;
        st.positions[u].iter().map(|p| Obb { c: [p[0], p[2]], he: [BASE_M / 2.0; 2], yaw, kind: crate::terrain::NONE, slabs: Vec::new() }).collect()
    };
    bases(u).iter().filter(|a| bases(v).iter().any(|b| obb_gap_m(a, b) <= TOUCH_IN * IN2M)).count()
}

fn clear(st: &State) -> bool {
    [(0, 1), (0, 2), (0, 3), (1, 2), (1, 3)].iter().all(|&(u, v)| st.positions[v].is_empty() || overlaps(st, u, v, OVERLAP_M) != Some(true))
}

/// The spec's front charge, from straight ahead and from askew: both front edges flush, five models of each in contact.
#[test]
fn a_front_charge_ends_with_five_models_of_each_in_contact() {
    for (x, deg) in [(0.0, 180.0), (3.0, 215.0), (-2.0, 140.0)] {
        let st = facing_off(10, 10, 5, [x, 10.0], deg);
        let end = charge_end(&st, 0, 1, "A", 12.0, false, &TABLE).unwrap();
        let e = after(&st, &end);
        assert_eq!((end.side, end.target), (Some(Arc::Front), None), "{x} {deg}: {end:?}");
        assert_eq!((in_contact(&e, 0, 1), in_contact(&e, 1, 0)), (5, 5), "{x} {deg}: {end:?}");
        assert!(clear(&e) && ((end.charger.facing_rad - std::f64::consts::PI).sin()).abs() < 1e-9, "{x} {deg}: {end:?}");
    }
}

/// A model of a third unit stands where the right end of the charger would come to rest: the charger closes up beside it
/// with as many models in contact as fit. RED: only the unhindered place tried.
#[test]
fn the_shuffle_stops_beside_another_unit() {
    let mut st = facing_off(10, 10, 5, [-1.0, 10.0], 180.0);
    put(&mut st, 2, 1, 1, [2.2, 2.4], 0.0);
    let end = charge_end(&st, 0, 1, "A", 12.0, true, &TABLE).unwrap();
    let e = after(&st, &end);
    assert_eq!((end.side, end.target), (Some(Arc::Front), None), "{end:?}");
    assert!((end.charger.centre[0] / IN2M - (2.2 - 3.0 * BASE_IN)).abs() < 1e-6, "right beside it: {end:?}");
    assert!(clear(&e) && gap_in(&e, 0, 2).unwrap() < 1e-6 && gap_in(&e, 0, 1).unwrap() < 1e-6);
}

/// The target's rear stands half an inch from the table's edge, and one rank of five comes along the edge onto its left
/// flank. Its closing turn would swing the rank over the edge, which no turn may (AoF: Regiments Advanced Rules v3.6.1,
/// General Movement), so it stays as it came into contact, and the charge still lands. RED: the turn not read.
#[test]
fn the_closing_turn_never_swings_over_the_table_edge() {
    let (half, deep) = (2.5 * BASE_IN, 0.5 * BASE_IN);
    let edge_in = TABLE.he[1] / IN2M;
    let mut st = facing_off(10, 5, 5, [0.0, 0.0], 0.0);
    put(&mut st, 1, 10, 5, [0.0, -edge_in + 0.5 + BASE_IN], 0.0);
    // 15 degrees off the edge's own direction, its near front corner 0.2" before the flank
    let (s, c) = (-15.0_f64).to_radians().sin_cos();
    let x = half + 0.2 + half * c - deep * s;
    put(&mut st, 0, 5, 5, [x, -edge_in + 1.3], -15.0);
    let end = charge_end(&st, 0, 1, "A", 12.0, true, &TABLE).unwrap();
    assert_eq!((end.side, end.target), (Some(Arc::FlankLeft), None), "{end:?}");
    assert_eq!(end.charger, end.approach.path.to, "no closing turn over the edge");
    assert!(end.approach.rects.iter().all(|r| crate::regiment::obb_inside(r, &TABLE)), "the way itself stays on the table");
}

/// A rank of five stands an inch before the target's front, so no block fits flush between them. The charger comes past
/// it onto the target's corner and the target realigns onto the charger (design L8); an Immobile target does not (L9) and
/// the charger takes the next facing, its left flank. RED: no realignment; Immobile ignored; only the charged facing tried.
#[test]
fn the_target_realigns_when_the_charger_cannot_and_an_immobile_one_is_charged_elsewhere() {
    let mut st = facing_off(10, 10, 5, [5.5, 8.0], 205.0);
    put(&mut st, 2, 5, 5, [0.0, 2.5 * BASE_IN], 0.0);
    let end = charge_end(&st, 0, 1, "A", 12.0, false, &TABLE).unwrap();
    let e = after(&st, &end);
    let turned = end.target.expect("the target realigns");
    assert_eq!((end.side, end.charger), (Some(Arc::Front), end.approach.path.to), "{end:?}");
    assert!(((turned.facing_rad - end.charger.facing_rad - std::f64::consts::PI).sin()).abs() < 1e-9, "square to the charger");
    assert!(clear(&e) && gap_in(&e, 0, 1).unwrap() < 1e-6 && in_contact(&e, 0, 1) > 1, "{end:?}");
    let held = charge_end(&st, 0, 1, "A", 12.0, true, &TABLE).unwrap();
    let e = after(&st, &held);
    assert_eq!((held.side, held.target), (Some(Arc::FlankLeft), None), "{held:?}");
    assert!(clear(&e) && in_contact(&e, 0, 1) > 1, "{held:?}");
}

/// Two ranks of three stand close before an Immobile target's front, on both sides of the charger's way: it reaches the front
/// with a corner, but no block fits flush on any side, so it stays as it came into contact. RED: such a charge refused.
#[test]
fn where_nothing_fits_the_charger_stays_as_it_came_into_contact() {
    let mut st = facing_off(10, 10, 5, [-3.0, 5.5], 107.0);
    put(&mut st, 2, 3, 3, [1.5, 2.75], 135.0);
    put(&mut st, 3, 3, 3, [-4.25, 1.0], 180.0);
    let end = charge_end(&st, 0, 1, "A", 12.0, true, &TABLE).unwrap();
    let e = after(&st, &end);
    assert_eq!((end.side, end.charger, end.target), (Some(Arc::Front), end.approach.path.to, None), "{end:?}");
    assert!(clear(&e) && gap_in(&e, 0, 1).unwrap() <= TOUCH_IN, "{end:?}");
}

/// A Hero joined to the target covers its left flank, one joined to the charger stands proud of its front: the flush pose
/// touches with the Heroes and puts no base on another. RED on the block frames alone.
#[test]
fn a_flush_pose_makes_room_for_joined_heroes() {
    let mut st = facing_off(10, 10, 5, [10.0, 0.0], 270.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![3], vec![2], vec![], vec![]]), Rc::new(vec![None, None, Some(1), Some(0)]));
    let r = st.radii[2][0];
    super::own_base(&mut st, &[2, 3], 2.0 * r); // no whole number of 25 mm bases: neither Hero stands in a row
    let (a, t) = (block(&st, 0).unwrap(), block(&st, 1).unwrap());
    (st.positions[2], st.alive[2]) = (vec![t.to_world([t.half_extents[0] + r, 0.0])], 1);
    (st.positions[3], st.alive[3]) = (vec![a.to_world([0.0, a.half_extents[1] + 0.5 * IN2M - r])], 1);
    let to = charge_pose(&st, 0, 1, Arc::FlankLeft).unwrap();
    let e = carried(&st, 0, to);
    let hero_gap = ((e.positions[3][0][0] - e.positions[2][0][0]).hypot(e.positions[3][0][2] - e.positions[2][0][2]) - 2.0 * r) / IN2M;
    assert!(hero_gap.abs() < 1e-6, "the two Heroes touch: {hero_gap}");
    assert!((to.centre[0] / IN2M - (2.5 * BASE_IN + 2.0 * r / IN2M + 0.5 + BASE_IN)).abs() < 1e-6, "{to:?}");
}

/// A target without a block has no facing: the charger stays as it came into contact. One no facing of which can be
/// reached is not charged at all, and the reason is the charged facing's.
#[test]
fn a_lone_target_keeps_the_contact_pose_and_an_unreachable_one_is_refused() {
    let mut st = facing_off(1, 10, 5, [0.0, 8.0], 180.0);
    st.regiment[1] = None;
    let end = charge_end(&st, 0, 1, "A", 12.0, false, &TABLE).unwrap();
    assert_eq!((end.side, end.charger, end.target), (None, end.approach.path.to, None));
    let mut blocked = facing_off(10, 10, 5, [0.0, 11.0], 180.0);
    put(&mut blocked, 2, 1, 1, [0.0, 6.0], 0.0);
    let why = format!("A: a block may never move through another unit ({})", blocked.profile(2).name);
    assert_eq!(charge_end(&blocked, 0, 1, "A", 12.0, false, &TABLE).unwrap_err(), why);
}

/// A Hero beside the target makes its row stand off centre; the target's help is counted on the charger's front. The charger may not slide, the target not on the straight way.
#[test]
fn a_target_with_an_off_centre_row_is_brought_to_the_charger_s_front() {
    let mut st = facing_off(10, 10, 5, [4.9, 10.0], 180.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![], vec![2], vec![], vec![]]), Rc::new(vec![None, None, Some(1), None]));
    let r = 0.02;
    super::own_base(&mut st, &[2], 2.0 * r); // no whole number of 25 mm bases: the Hero stands beside the block
    let t = block(&st, 1).unwrap();
    (st.positions[2], st.alive[2]) = (vec![t.to_world([t.half_extents[0] + r, t.half_extents[1] - r])], 1);
    st.radii = Rc::new((0..4).map(|u| vec![if u == 2 { r } else { BASE_M / 2.0 }; st.positions[u].len()]).collect());
    // the charger may not slide at all and comes in off the target's right end, two of its five on the front
    let straight = std::cell::Cell::new(false);
    let way = |mv: &crate::regiment_move::BlockMove| {
        let off = (mv.path.to.centre[0] / IN2M).abs();
        straight.set(mv.path.turn_rad == 0.0);
        (straight.get() || (3.4..3.8).contains(&off)).then_some(false).ok_or_else(|| "not this way".to_string())
    };
    let aside = |o: &Obb| straight.get() && (o.c[0] - o.he[0] < -2.47 * IN2M || o.c[0] + o.he[0] > 6.5 * IN2M);
    let ground = Ground { table: TABLE.clone(), way: &way, stands: &|_, _| true, sweeps: &|swept, u, _| u != 0 && !swept.iter().any(aside), walked: None };
    let end = crate::regiment_move::charge_end(&st, 0, 1, "A", 12.0, false, &ground).unwrap();
    let e = after(&st, &end);
    assert!(end.target.is_some(), "{end:?}");
    // what the turn is for: all five models of the charger's front touch, on the Hero's side of the row too
    assert_eq!(touching_chargers(&e), 5, "{end:?}");
}

/// The models of the charger's front row that share a stretch of edge with a target model, not only a corner.
fn touching_chargers(st: &State) -> usize {
    let charger = block(st, 0).unwrap();
    let theirs: Vec<([f64; 2], f64)> = std::iter::once(1).chain(st.attached[1].iter().copied())
        .flat_map(|u| st.positions[u].iter().map(move |&p| (charger.to_local(p), st.radii[u][0]))).collect();
    st.positions[0].iter().filter(|&&p| {
        let [across, ahead] = charger.to_local(p);
        theirs.iter().any(|&([x, z], half)| (x - across).abs() < BASE_M / 2.0 + half - 1e-6 && (z - ahead - BASE_M / 2.0 - half).abs() <= TOUCH_IN * IN2M)
    }).count()
}

/// RED: the target's help was taken because more of ITS models touched, though the charger gained none. Two 50 mm bases
/// reach the target's front with one model, over two of the target's; neither block may slide.
#[test]
fn a_target_does_not_help_when_the_charger_gains_nothing() {
    let big = 0.05;
    let mut st = facing_off(10, 4, 2, [2.53, 10.0], 180.0);
    super::own_base(&mut st, &[0], big);
    let frame = Block { half_extents: [big, big], ..block(&st, 0).unwrap() };
    st.positions[0] = crate::regiment::slot_offsets(&[[big, big]; 4], 2).into_iter().map(|l| frame.to_world(l)).collect();
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    st.regiment[0].as_mut().unwrap().anchor = frame.to_world([0.0, big]);
    let way = |mv: &crate::regiment_move::BlockMove| (mv.path.turn_rad == 0.0).then_some(false).ok_or_else(|| "not this way".to_string());
    let ground = Ground { table: TABLE.clone(), way: &way, stands: &|_, _| true,
        sweeps: &|swept, u, _| u == 1 && swept.iter().all(|o| o.c[0] + o.he[0] < 2.47 * IN2M), walked: None };
    let end = crate::regiment_move::charge_end(&st, 0, 1, "A", 12.0, false, &ground).unwrap();
    assert_eq!(end.target, None, "{end:?}");
}
