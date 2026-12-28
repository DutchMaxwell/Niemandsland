//! The approach of a charge: ahead, with one pivot of up to 90 degrees at any point, no unit crossed, into base contact.
//! Book: AoF: Regiments Advanced Rules v3.6.1, Charge and Charge Moves; spec RG-08, RG-15, RG-16. Inches throughout: the
//! target's block centre is the origin and it faces +z (its left is +x); 25 mm bases, so a rank of five is 4.92" wide.
use super::*;
use crate::regiment::{block, gap_in, obb_gap_m, slot_offsets, Arc, Block};
use crate::regiment_move::{Band, BlockMove};

/// `regiment_move::charge_reach` over open ground.
pub(super) fn charge_reach(st: &State, charger: usize, target: usize, side: Option<Arc>, name: &str, band: impl Into<Band>) -> Result<BlockMove, String> {
    crate::regiment_move::charge_reach(st, charger, target, side, name, band, None, &|_| Ok(()))
}
use crate::state::RegimentPose;
use crate::terrain::Obb;

pub(super) const BASE_M: f64 = 0.025;
pub(super) const BASE_IN: f64 = BASE_M / IN2M;
/// The contact slack of the move's own snap: 0.01".
pub(super) const TOUCH_IN: f64 = 0.01;

/// Four units of 25 mm bases off the table, none joined.
fn table() -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    (st.positions, st.regiment) = (vec![Vec::new(); 4], vec![None; 4]);
    st
}

/// Stands unit `u` as a block of `n` models, `files` wide, its frame centred on `[x, z]` inches, facing `deg` degrees.
pub(super) fn put(st: &mut State, u: usize, n: usize, files: u8, [x, z]: [f64; 2], deg: f64) {
    let (yaw, ranks) = (deg.to_radians(), n.div_ceil(usize::from(files)) as f64);
    let half_extents = [f64::from(files) * BASE_M / 2.0, ranks * BASE_M / 2.0];
    let frame = Block { centre: [x * IN2M, 0.0, z * IN2M], facing_rad: yaw, frontage: files, start_frontage: files, half_extents };
    st.positions[u] = slot_offsets(&vec![[BASE_M, BASE_M]; n], usize::from(files)).into_iter().map(|l| frame.to_world(l)).collect();
    st.alive[u] = n as _;
    let anchor = frame.to_world([0.0, half_extents[1]]);
    st.regiment[u] = Some(RegimentPose { facing_rad: yaw, anchor, frontage: files, start_models: n as u16 });
}

/// The target 5 files wide with `n` models, and a charger of `m` models, `files` wide.
pub(super) fn facing_off(n: usize, m: usize, files: u8, at: [f64; 2], deg: f64) -> State {
    let mut st = table();
    put(&mut st, 1, n, 5, [0.0, 0.0], 0.0);
    put(&mut st, 0, m, files, at, deg);
    st
}

/// `st` with unit 0 moved rigidly to `[x, z]` metres and yaw `facing_rad`.
fn stood(st: &State, centre: [f64; 3], facing_rad: f64) -> State {
    let (b, mut e) = (block(st, 0).unwrap(), st.clone());
    let to = Block { centre, facing_rad, ..b };
    e.positions[0] = st.positions[0].iter().map(|&p| to.to_world(b.to_local(p))).collect();
    let pose = e.regiment[0].as_mut().unwrap();
    (pose.facing_rad, pose.anchor) = (facing_rad, to.to_world([0.0, b.half_extents[1]]));
    e
}

fn at_end(st: &State, m: &BlockMove) -> State {
    stood(st, m.path.to.centre, m.path.to.facing_rad)
}

/// Whether the charger overlaps unit `v` by more than half a millimetre while it walks both legs, in steps of 0.05".
fn crosses(st: &State, m: &BlockMove, v: usize) -> bool {
    let legs = [(m.path.from.centre, m.path.pivot_m, m.path.from.facing_rad), (m.path.pivot_m, m.path.to.centre, m.path.to.facing_rad)];
    legs.iter().any(|&(a, b, yaw)| (0..=240).any(|k| {
        let t = f64::from(k) / 240.0;
        let c = [a[0] + (b[0] - a[0]) * t, a[1], a[2] + (b[2] - a[2]) * t];
        crate::regiment::overlaps(&stood(st, c, yaw), 0, v, 0.0005).unwrap()
    }))
}

/// Whether the end stands on the target's `side`, given as the segment `[x, z]` half extents round `[x, z]` (inches).
fn on_side(end: &State, c: [f64; 2], he: [f64; 2]) -> bool {
    let side = Obb { c: c.map(|v| v * IN2M), he: he.map(|v| v * IN2M), yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    let yaw = block(end, 0).unwrap().facing_rad;
    end.positions[0].iter().any(|p| obb_gap_m(&Obb { c: [p[0], p[2]], he: [BASE_M / 2.0; 2], yaw, ..side.clone() }, &side) <= TOUCH_IN * IN2M)
}

#[test]
fn straight_ahead_ends_in_base_contact_without_a_pivot() {
    let st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    assert_eq!((m.path.turn_rad, m.lines.len()), (0.0, 0), "no pivot, no pivot line");
    assert!((m.path.distance_in - (10.0 - 2.0 * BASE_IN)).abs() < 1e-6, "{}", m.path.distance_in);
    assert!(gap_in(&at_end(&st, &m), 0, 1).unwrap() < 1e-6);
}

/// The band counts to the contact: a gap of exactly 12" is charged, 12.1" is not. RED: the band ignored.
#[test]
fn the_charge_band_counts_to_the_contact() {
    let at = |gap: f64| facing_off(10, 10, 5, [0.0, gap + 2.0 * BASE_IN], 180.0);
    assert!((charge_reach(&at(12.0), 0, 1, Some(Arc::Front), "A", 12.0).unwrap().path.distance_in - 12.0).abs() < 1e-6);
    assert_eq!(charge_reach(&at(12.1), 0, 1, Some(Arc::Front), "A", 12.0).unwrap_err(), "A: beyond the Charge move");
}

/// Askew by 80 degrees the one pivot turns it in; facing away from the target no pivot of up to 90 does.
#[test]
fn one_pivot_of_up_to_ninety_degrees_turns_the_charger_in() {
    let st = facing_off(10, 10, 5, [0.0, 10.0], 260.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    assert!((m.path.turn_rad.to_degrees() + 80.0).abs() < 1e-6, "{}", m.path.turn_rad.to_degrees());
    assert_eq!(m.lines, ["Pivot: A turns 80 degrees (Charge: up to 90)"]);
    let away = facing_off(10, 10, 5, [0.0, 10.0], 0.0);
    assert_eq!(charge_reach(&away, 0, 1, Some(Arc::Front), "A", 12.0).unwrap_err(), "A: one pivot of up to 90 degrees (Charge)");
}

/// From every direction, two distances and five facings, against a target with a short last rank: the approach reaches
/// the side it charges within the band, in contact and never through the target.
#[test]
fn every_open_start_reaches_the_charged_side() {
    for (r, a, off) in [6.0, 11.0].into_iter().flat_map(|r| (0..36).flat_map(move |a| [-60.0, -20.0, 0.0, 20.0, 60.0].map(|o| (r, a, o)))) {
        let (s, c) = (f64::from(a) * 10.0).to_radians().sin_cos();
        let st = facing_off(7, 10, 5, [r * s, r * c], f64::from(a) * 10.0 + 180.0 + off);
        let b = block(&st, 0).unwrap();
        let side = crate::regiment::arc_of(&block(&st, 1).unwrap(), b.to_world([0.0, b.half_extents[1]]));
        let m = charge_reach(&st, 0, 1, Some(side), "A", 12.0).unwrap_or_else(|e| panic!("{r} {a} {off}: {e}"));
        let end = at_end(&st, &m);
        assert!(gap_in(&end, 0, 1).unwrap() <= TOUCH_IN && m.path.distance_in <= 12.0 + 1e-6, "{r} {a} {off}: {m:?}");
        let (c, he) = match side {
            Arc::Front => ([0.0, BASE_IN], [2.5 * BASE_IN, 0.0]),
            Arc::Rear => ([0.0, -BASE_IN], [2.5 * BASE_IN, 0.0]),
            Arc::FlankLeft => ([2.5 * BASE_IN, 0.0], [0.0, BASE_IN]),
            Arc::FlankRight => ([-2.5 * BASE_IN, 0.0], [0.0, BASE_IN]),
        };
        assert!(on_side(&end, c, he), "{r} {a} {off}: not on {side:?}: {m:?}");
    }
}

/// A one-file charger in the left flank arc whose straight way ends on the front edge, short of the corner: charging the
/// flank it pivots onto the flank. RED: the side ignored.
#[test]
fn the_contact_is_on_the_charged_side() {
    let (s, c) = 57.0_f64.to_radians().sin_cos();
    let st = facing_off(10, 1, 1, [8.0 * s, 8.0 * c], 237.0);
    let flank = |m: &BlockMove| on_side(&at_end(&st, m), [2.5 * BASE_IN, 0.0], [0.0, BASE_IN]);
    let any = charge_reach(&st, 0, 1, None, "A", 12.0).unwrap();
    assert!(any.path.turn_rad == 0.0 && !flank(&any), "any side: straight ahead onto the front");
    let m = charge_reach(&st, 0, 1, Some(Arc::FlankLeft), "A", 12.0).unwrap();
    assert!(m.path.turn_rad != 0.0 && flank(&m), "{m:?}");
}

/// A single model of a third unit beside the straight way: the charger pivots past it; in the middle of the way it blocks
/// every approach, and the refusal names it. RED: other units ignored.
#[test]
fn no_unit_is_crossed_on_the_way() {
    let mut st = facing_off(10, 10, 5, [0.0, 11.0], 180.0);
    put(&mut st, 2, 1, 1, [2.6, 6.0], 0.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    assert!(m.path.turn_rad != 0.0 && !crosses(&st, &m, 2), "{m:?}");
    put(&mut st, 2, 1, 1, [0.0, 6.0], 0.0);
    let blocker = &st.profile(2).name;
    assert_eq!(charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap_err(), format!("A: a block may never move through another unit ({blocker})"));
}

/// A rank of three stands between the charger and the flank it charges: only ahead past it, then the pivot, reaches the
/// flank. RED: a pivot on the spot only.
#[test]
fn the_pivot_may_come_at_any_point() {
    let mut st = facing_off(10, 1, 1, [6.0, 8.0], 180.0);
    put(&mut st, 2, 3, 3, [4.0, 4.0], 0.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::FlankLeft), "A", 12.0).unwrap();
    let first_in = (m.path.pivot_m[2] - m.path.from.centre[2]).abs() / IN2M;
    assert!(first_in > 1.0 && !crosses(&st, &m, 2), "{m:?}");
    assert!(on_side(&at_end(&st, &m), [2.5 * BASE_IN, 0.0], [0.0, BASE_IN]), "{m:?}");
}

/// Two ranks of five leave a gap 1.22" wide, off the straight way; a base of 0.98" passes it only at the angle that just
/// clears a corner, and none of the plain aims has it. RED: the ways past a corner dropped.
#[test]
fn a_narrow_gap_between_two_units_is_found() {
    let mut st = facing_off(10, 1, 1, [0.0, 10.0], 180.0);
    let side = 0.61 + 2.5 * BASE_IN;
    put(&mut st, 2, 5, 5, [1.0 + side, 5.0], 0.0);
    put(&mut st, 3, 5, 5, [1.0 - side, 5.0], 0.0);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    assert!(!crosses(&st, &m, 2) && !crosses(&st, &m, 3), "{m:?}");
    assert!(gap_in(&at_end(&st, &m), 0, 1).unwrap() <= TOUCH_IN, "{m:?}");
}

/// A target without a block (a lone Hero on a round base) is charged like any other, whatever side is asked for: also
/// when only the charger's front corner meets the round base. RED: a block demanded; a round base read as its square.
#[test]
fn a_target_without_a_block_is_reached_too() {
    for x in [0.0, 2.5 * BASE_IN + 0.3] {
        let mut st = facing_off(1, 10, 5, [x, 8.0], 180.0);
        st.regiment[1] = None;
        assert!(st.radii[1][0] / IN2M > 0.35, "the corner case needs a base wider than its offset");
        for side in [None, Some(Arc::Front)] {
            let m = charge_reach(&st, 0, 1, side, "A", 12.0).unwrap();
            assert!(m.path.turn_rad == 0.0 && gap_in(&at_end(&st, &m), 0, 1).unwrap().abs() < 1e-6, "x {x} {side:?}: {m:?}");
        }
    }
}

/// A joined Hero standing half an inch ahead of the front rank meets the target first. RED: joined Heroes ignored.
#[test]
fn a_joined_hero_in_front_makes_the_contact() {
    let mut st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    let (b, r) = (block(&st, 0).unwrap(), st.radii[2][0]);
    super::own_base(&mut st, &[2], 2.0 * r); // his printed base is the one his radius reads
    (st.positions[2], st.alive[2]) = (vec![b.to_world([0.0, b.half_extents[1] + 0.5 * IN2M - r])], 1);
    let m = charge_reach(&st, 0, 1, Some(Arc::Front), "A", 12.0).unwrap();
    assert!((gap_in(&at_end(&st, &m), 0, 1).unwrap() - 0.5).abs() < 1e-6, "{m:?}");
}

/// A Hero joined to the target is part of it: standing beside the left flank it covers that side, and a charge onto the
/// flank ends in contact with the Hero. RED: the target's Hero read as another unit; only the block's own edge counted.
#[test]
fn a_hero_joined_to_the_target_is_charged_with_it() {
    let mut st = facing_off(10, 10, 5, [10.0, 0.0], 270.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![], vec![2], vec![], vec![]]), Rc::new(vec![None, None, Some(1), None]));
    let (t, r) = (block(&st, 1).unwrap(), st.radii[2][0]);
    super::own_base(&mut st, &[2], 2.0 * r); // his printed base is the one his radius reads
    (st.positions[2], st.alive[2]) = (vec![t.to_world([t.half_extents[0] + r, 0.0])], 1);
    let m = charge_reach(&st, 0, 1, Some(Arc::FlankLeft), "A", 12.0).unwrap();
    assert!(m.path.turn_rad == 0.0 && gap_in(&at_end(&st, &m), 0, 2).unwrap().abs() < 1e-6, "{m:?}");
}

#[test]
fn a_unit_that_cannot_charge_is_told_why() {
    let mut st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    let why = |st: &State, band: Band| charge_reach(st, 0, 1, Some(Arc::Front), "A", band).unwrap_err();
    assert_eq!(why(&st, Band::Immobile), "A: Immobile - may only Hold");
    assert_eq!(why(&st, Band::Cumbersome(12.0)), "A: Cumbersome - may only Hold or Advance");
    let target = st.positions[1].split_off(0);
    assert_eq!(why(&st, Band::Normal(12.0)), "A: beyond the Charge move", "a target that left the table");
    (st.positions[1], st.regiment[0]) = (target, None);
    assert_eq!(why(&st, Band::Normal(12.0)), "A: not a regiment block");
}

#[test]
fn menu_block_charges_reach_the_offered_face_with_both_headings_intact() {
    use crate::regiment_move::{charged_arc, trace::preview, Mode, Pose};
    let terrain = crate::mv::step::tests::board(vec![]);
    for (yaw, face) in [(180., Arc::Front), (90., Arc::FlankLeft), (-90., Arc::FlankRight)] {
        let (st, us) = super::block_move::menu_table(9., yaw, &[]);
        let rows = crate::menu::candidates(&st, &terrain, std::slice::from_ref(&us), 0);
        let mut offered = false;
        for row in rows.iter().filter(|c| c.kind == crate::sim::CHARGE) {
            assert_eq!(row.charge.as_deref(), Some("b"));
            assert_eq!(charged_arc(&st, 0, 2), Some(face));
            let seams = crate::io::Seams { rules_epoch: st.command_epoch, ..Default::default() };
            let end = preview(&st, 0, std::slice::from_ref(&us), &terrain, [36. * IN2M, 24. * IN2M], Mode::Charge, 0., &[], Some(2), seams).unwrap();
            assert_eq!(end.reason, None, "target at {yaw} degrees");
            let target = block(&st, 2).unwrap();
            let final_target = end.target_pose.unwrap_or_else(|| Pose::from(&target));
            assert!((final_target.facing_rad - target.facing_rad).sin().abs() < 1e-6);
            assert!((final_target.facing_rad - target.facing_rad).cos() > 0.);
            assert!(end.pose.facing_rad.abs() < 1e-6);
            assert_eq!(crate::regiment::arc_of(&target, end.pose.centre), face);
            offered = true;
        }
        assert!(offered, "no charge at {yaw} degrees");
    }
}
