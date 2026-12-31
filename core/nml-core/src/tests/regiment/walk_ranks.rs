//! A block that loses a rank to the Dangerous test of the walk it just made (AoF: Regiments Advanced Rules v3.6.1,
//! Dangerous Terrain): the walk keeps the depth it was judged with, named in its pose (`BlockPose::ranks`). Without the
//! number the block is as deep as its living models stand. 25 mm bases, five files, six models in two ranks.
use crate::activation::{step_activation, ActStep, BlockPose, Input};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as MOVE;
use crate::regiment::hero_block_slots;
use crate::sim::ADVANCE;
use crate::state::{Profiles, RegimentPose, State};
use crate::IN2M;
use std::rc::Rc;

const BASE: f64 = 0.025;
const FRONT_Z: f64 = -0.2;

/// Unit 0: six models five wide, the front edge's middle at `(0, FRONT_Z)` facing +z, with Hero unit 1 on a `hero` base
/// when one is given; units 2 and 3 away from it.
fn six(hero: Option<f64>) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = vec![st.profiles.list[0].clone(); 4];
    for (u, w) in [(0, BASE), (1, hero.unwrap_or(BASE))] {
        (list[u].game_system, list[u].base_w_mm, list[u].base_d_mm) = ("aofr".into(), w * 1000.0, w * 1000.0);
    }
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let bases: Vec<[f64; 2]> = hero.iter().map(|&w| [w; 2]).collect();
    let slots = hero_block_slots([BASE; 2], 6, &bases, 5);
    let front = slots.iter().take(6).map(|s| s[1]).fold(f64::MIN, f64::max) + BASE / 2.0;
    let at = |s: &[f64; 2]| [s[0], 0.0, FRONT_Z + s[1] - front];
    st.positions[0] = slots[..6].iter().map(at).collect();
    st.positions[1] = hero.map(|_| vec![at(&slots[6])]).unwrap_or_default();
    st.positions[2] = vec![[30.0 * IN2M, 0.0, 20.0 * IN2M]];
    st.positions[3] = vec![[-30.0 * IN2M, 0.0, 20.0 * IN2M]];
    let n = i64::from(hero.is_some());
    st.alive = vec![6, n, 1, 1];
    st.wounds = vec![vec![1; 6], vec![1; n as usize], vec![1], vec![1]];
    st.radii = Rc::new(vec![vec![BASE / 2.0; 6], vec![hero.unwrap_or(BASE) / 2.0; n as usize], vec![BASE / 2.0], vec![BASE / 2.0]]);
    let led = hero.map(|_| vec![1]).unwrap_or_default();
    (st.attached, st.attached_to) = (Rc::new(vec![led, vec![], vec![], vec![]]), Rc::new(vec![None, hero.map(|_| 0), None, None]));
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor: [0.0, 0.0, FRONT_Z], frontage: 5, start_models: 6 }), None, None, None];
    st.bands[0] = crate::state::Bands { advance: 8.0, rush: 12.0, ..Default::default() };
    st.player = vec![0, 0, 1, 1];
    st
}

/// The walk as `(inches, degrees)` legs from the start, each leg's heading turned about the block's centre first: the
/// activation's Advance after `lost` of the six died to the test the table paid. The end was made with a block `made`
/// ranks deep, and the pose names `ranks`.
fn walk(hero: Option<f64>, legs: &[(f64, f64)], lost: usize, made: f64, ranks: Option<u8>) -> ActStep {
    let mut st = six(hero);
    let from = [0.0, FRONT_Z - made * BASE / 2.0];
    let (mut centre, mut facing) = (from, 0.0_f64);
    for &(inches, degrees) in legs {
        facing = degrees.to_radians();
        centre = [centre[0] + facing.sin() * inches * IN2M, centre[1] + facing.cos() * inches * IN2M];
    }
    let (s, c) = facing.sin_cos();
    let moved = |p: &[f64; 3]| {
        let (x, z) = (p[0] - from[0], p[2] - from[1]);
        [centre[0] + x * c + z * s, 0.0, centre[1] - x * s + z * c]
    };
    let left = 6 - lost;
    st.positions[0].truncate(left);
    st.alive[0] = left as i64;
    st.wounds[0].truncate(left);
    Rc::make_mut(&mut st.radii)[0].truncate(left);
    let at: Vec<[f64; 3]> = st.positions[0].iter().chain(&st.positions[1]).map(moved).collect();
    let anchor = [centre[0] + s * made * BASE / 2.0, 0.0, centre[1] + c * made * BASE / 2.0];
    let pose = BlockPose { anchor, facing_rad: facing, ranks, walk: None };
    let statics = vec![crate::unit::UnitStatic { name: "Block".into(), ..Default::default() }; 4];
    let seams = crate::plan::table_step_seams(crate::io::Seams { rules_epoch: MOVE, tray_exact: true, hero_attach: true, ..Default::default() });
    let paid = Input::Paid { start: true, dangerous: true, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let inputs = [Input::Begin, paid, Input::Placed { at, trails: vec![], pose: Some(pose), free: false },
        Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    step_activation(&statics, &st, "a", &crate::mv::step::tests::board(vec![]), seams, &inputs, true)
}

/// The walk stands: the front edge ends where the drop put it, and the block is read as deep as its living models stand.
#[track_caller]
fn stands(step: ActStep, facing_deg: f64) {
    let ActStep::Done { state, .. } = step else { panic!("the walk stands: {step:?}") };
    let pose = state.regiment[0].expect("a block");
    assert!((pose.facing_rad - facing_deg.to_radians()).abs() < 1e-6, "{pose:?}");
    let b = crate::regiment::block(&state, 0).expect("a block");
    let ranks = (b.half_extents[1] * 2.0 / BASE).round();
    assert_eq!(ranks, (state.alive[0] as f64 / 5.0).ceil().max(1.0), "the depth of now after the walk: {b:?}");
}

#[track_caller]
fn refused(step: ActStep) {
    assert!(matches!(step, ActStep::Refused { .. }), "{step:?}");
}

/// A Hero in the front row (its own 25 mm), one beside the block (too wide to stand in it), and none.
const HEROES: [Option<f64>; 3] = [None, Some(BASE), Some(0.032)];

/// A quarter turn on the spot, then 6" ahead on an 8" Advance, then the rear rank dies.
#[test]
fn a_quarter_turn_and_walk_stands_after_its_test_took_the_rear_rank() {
    for hero in [None, Some(BASE)] {
        stands(walk(hero, &[(6.0, 90.0)], 2, 2.0, Some(2)), 90.0);
        refused(walk(hero, &[(6.0, 90.0)], 2, 2.0, None));
    }
}

#[test]
fn a_turned_walk_stands_with_and_without_a_hero() {
    for hero in HEROES {
        let lost = if hero.is_some() { 2 } else { 1 };
        stands(walk(hero, &[(6.0, 35.0)], lost, 2.0, Some(2)), 35.0);
    }
}

/// Six alive: an end that only a third rank would explain has no number that says so, and stays refused.
#[test]
fn an_end_that_needs_a_rank_nobody_had_stays_refused() {
    refused(walk(None, &[(6.0, 90.0)], 0, 3.0, None));
}

/// Straight ahead, then a rank is lost, then the one turn: the second drop was made with the depth of now.
#[test]
fn a_turn_after_a_straight_walk_and_a_loss_reads_the_depth_of_now() {
    stands(walk(None, &[(2.0, 0.0), (4.0, 35.0)], 2, 1.0, None), 35.0);
}

/// The turn, then a rank is lost, then on: the second drop keeps the depth the turn was made with.
#[test]
fn a_walk_on_after_a_turn_and_a_loss_keeps_the_depth_of_the_turn() {
    let legs = [(3.0, 35.0), (3.0, 35.0)];
    stands(walk(None, &legs, 2, 2.0, Some(2)), 35.0);
    refused(walk(None, &legs, 2, 2.0, None));
}

/// A number past what the unit ever stood in ranks is not taken as given.
#[test]
fn a_number_no_block_of_this_unit_ever_had_is_not_taken() {
    refused(walk(None, &[(6.0, 90.0)], 0, 3.0, Some(3)));
}

/// Six models, five wide, charge a target's front after a 45 degree turn; two die to Dangerous ground on the way, so the
/// block has one rank when the charge lands.
fn charge(ranks: Option<u8>) -> ActStep {
    let (start, facing) = ([0.0, 8.0 * IN2M], 225.0_f64);
    let mut st = super::charge_placed::duel(6, 5, [0.0, 8.0], facing);
    let b = crate::regiment::block(&st, 0).expect("a block");
    // flush on the target's front: one half depth of each block in front of the target's centre
    let end = crate::regiment::Block { centre: [0.0, 0.0, 2.0 * BASE], facing_rad: std::f64::consts::PI, ..b };
    assert_eq!([b.centre[0], b.centre[2]].map(|v| (v * 1e6).round()), start.map(|v| (v * 1e6).round()), "the start");
    st.positions[0].truncate(4);
    st.alive[0] = 4;
    drop_and_charge(st, b, end, ranks)
}

/// The activation of `st`'s unit 0: its block, read as `b` at the start, dropped as `end` with `ranks` named in the pose,
/// then the Charge on unit 1.
fn drop_and_charge(st: State, b: crate::regiment::Block, end: crate::regiment::Block, ranks: Option<u8>) -> ActStep {
    let at: Vec<[f64; 3]> = st.positions[0].iter().map(|&p| end.to_world(b.to_local(p))).collect();
    let pose = BlockPose { anchor: end.to_world([0.0, b.half_extents[1]]), facing_rad: end.facing_rad, ranks, walk: None };
    let statics = vec![crate::unit::UnitStatic { name: "Block".into(), ..Default::default() }];
    // from this epoch the block also steps back as one after the melee
    let epoch = crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION;
    let seams = crate::plan::table_step_seams(crate::io::Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Default::default() });
    let paid = Input::Paid { start: true, dangerous: true, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let target = Some(st.roster.keys[1].clone());
    let mut inputs = vec![Input::Begin, paid, Input::Placed { at, trails: vec![], pose: Some(pose), free: false },
        Input::Intent { kind: crate::sim::CHARGE, shoot: None, charge: target, split: None, no_step: true, no_defender_step: true, teleport: None }];
    loop {
        match step_activation(&statics, &st, &st.roster.keys[0], &crate::mv::step::tests::board(vec![]), seams, &inputs, true) {
            ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![6; faces])),   // morale passed: the block stays
            done => return done,
        }
    }
}

#[test]
fn a_charge_that_loses_a_rank_on_the_way_still_lands_and_fights() {
    let ActStep::Done { state, lines, .. } = charge(Some(2)) else { panic!("the charge stands: {:?}", charge(Some(2))) };
    let lines: Vec<String> = lines.into_iter().map(|l| l.text).collect();
    assert!(lines.iter().any(|t| t == "Charge: Block hits Block in the FRONT"), "{lines:?}");
    let b = crate::regiment::block(&state, 0).expect("a block");
    assert_eq!((b.half_extents[1] * 2.0 / BASE).round(), 1.0, "one rank stands");
    let front = b.to_world([0.0, b.half_extents[1]]);
    // flush on the target's front, then the drawn melee's 1" separation
    assert!(front[0].hypot(front[2] - BASE - IN2M) < 1e-4, "{front:?}");
    // the player's own 45 degrees; without the number the block is read as shallow as it stands now and turns 48
    assert!(lines.iter().any(|t| t == "Pivot: Block turns 45 degrees (up to 90)"), "{lines:?}");
    let ActStep::Done { lines, .. } = charge(None) else { panic!("the charge stands: {:?}", charge(None)) };
    assert!(lines.iter().any(|t| t.text == "Pivot: Block turns 48 degrees (up to 90)"), "no number");
}

/// Twenty models five wide turn a quarter on the spot and charge 11.6" of their 12", then three of their four ranks are
/// gone. Read one rank deep the same end would lie 13" away: the landing needs the number too, or no side is hit.
#[test]
fn a_charge_at_the_end_of_its_band_lands_on_its_side_after_three_ranks_are_lost() {
    let mut st = super::charge_placed::duel(20, 5, [0.0, 14.5], 270.0);
    st.wounds[0] = vec![1; 20];
    Rc::make_mut(&mut st.radii)[0] = vec![BASE / 2.0; 20];
    let b = crate::regiment::block(&st, 0).expect("a block");
    let end = crate::regiment::Block { centre: [0.0, 0.0, BASE + b.half_extents[1]], facing_rad: std::f64::consts::PI, ..b };
    st.positions[0].truncate(5);
    st.alive[0] = 5;
    st.wounds[0].truncate(5);
    Rc::make_mut(&mut st.radii)[0].truncate(5);
    let step = drop_and_charge(st, b, end, Some(4));
    let ActStep::Done { lines, .. } = step else { panic!("the charge stands: {step:?}") };
    let lines: Vec<String> = lines.into_iter().map(|l| l.text).collect();
    assert!(lines.iter().any(|t| t == "Charge: Block hits Block in the FRONT"), "{lines:?}");
}

/// Whether a drop turned the block is asked of the path the check accepts: a wobble walked straight is no turn.
#[test]
fn a_wobble_that_is_walked_straight_is_no_turn() {
    let st = six(None);
    let drop = |facing_rad: f64, hold| {
        let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z + 2.0 * IN2M], facing_rad, ranks: None, walk: None };
        crate::regiment::drop_turns(&st, 0, pose, hold)
    };
    assert!(!drop(0.001, false), "a corner moves less than 0.01\"");
    assert!(drop(35f64.to_radians(), false));
    assert!(drop(120f64.to_radians(), true), "a turn in place");
}

/// The ranks a pose naming `named` is read with: `alive` of `n` guards five wide, with a Hero on a `hero` base who is
/// alive or dead.
fn read_with(n: usize, alive: usize, hero: Option<(f64, bool)>, named: u8) -> u8 {
    let mut st = six(hero.map(|(w, _)| w));
    let one = st.positions[0][0];
    st.positions[0] = vec![one; alive];
    st.alive[0] = alive as i64;
    if hero.is_some_and(|(_, lives)| !lives) {
        st.positions[1].clear();
        st.alive[1] = 0;
    }
    if let Some(pose) = st.regiment[0].as_mut() {
        pose.start_models = n as u16;
    }
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z], facing_rad: 0.0, ranks: Some(named), walk: None };
    crate::regiment::ranks(&crate::regiment::walked(&st, 0, Some(pose)), 0).expect("a block")
}

/// The most a number can say is the full block: everybody who started, every joined Hero in the row seated too.
#[test]
fn a_number_is_cut_to_the_full_block() {
    // a 75 mm Hero stands three ranks deep among five guards; with the Hero dead one rank is left
    assert_eq!(read_with(5, 5, Some((0.075, false)), 3), 3);
    assert_eq!(read_with(5, 5, Some((0.075, false)), 255), 3);
    // ten guards never stood deeper than two ranks, however many are dead
    assert_eq!([3, 255].map(|named| read_with(10, 9, None, named)), [2, 2]);
    // a Hero too wide to stand in the ranks adds none
    assert_eq!(read_with(5, 5, Some((0.032, false)), 2), 1);
}

/// A number below the depth of now is read as the depth of now.
#[test]
fn a_number_is_never_below_the_ranks_that_stand() {
    assert_eq!(read_with(10, 9, None, 1), 2);
}

/// A cast reads the block's start from the table again, so a straight row noted before it may be a wobble off the new
/// start. That is no turn, and the walk is not read at that row's depth.
#[test]
fn a_row_a_wobble_off_the_start_names_no_depth() {
    let mut st = six(None);
    st.regiment[0].as_mut().expect("a block").facing_rad = 0.001;
    let row = |facing_rad: f64| BlockPose { anchor: [0.0, 0.0, FRONT_Z], facing_rad, ranks: Some(2), walk: None };
    let read = |facing_rad: f64| crate::regiment::turned_with(&st, 0, &[row(facing_rad)]).and_then(|p| p.ranks);
    assert_eq!(read(0.0), None, "a corner moves less than 0.01\"");
    assert_eq!(read(35f64.to_radians()), Some(2), "a turn still names its depth");
}
