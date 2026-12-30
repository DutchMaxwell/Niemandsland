//! A Charge clicked after the player already walked the block by hand (AoF: Regiments Advanced Rules v3.6.1, Charge Moves):
//! the approach is the way walked, with its one pivot, and then straight ahead into contact. The boards are worked out by
//! hand: the target is 5 bases wide and 2 deep at the centre, facing +z, and the charger comes from +z.
use super::charge_placed::duel;
use super::charge_reach::{put, BASE_M};
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;
use crate::io::Seams;
use crate::regiment_move::trace::{preview, Preview};
use crate::regiment_move::{Mode, Pose};
use crate::terrain::{self, CellParams, Obb, PlainTerrain, Terrain};
use crate::state::State;
use crate::unit::UnitStatic;
use crate::IN2M;

/// The poses a hand leaves, one per pick-up: `steps` of (degrees turned on the spot, inches walked ahead) from where
/// unit 0 stands.
fn walk(st: &State, steps: &[(f64, f64)]) -> Vec<Pose> {
    let b = crate::regiment::block(st, 0).expect("a block");
    let mut at = Pose { centre: b.centre, facing_rad: b.facing_rad };
    steps.iter().map(|&(turn, ahead)| {
        at.facing_rad += turn.to_radians();
        at.centre[0] += at.facing_rad.sin() * ahead * IN2M;
        at.centre[2] += at.facing_rad.cos() * ahead * IN2M;
        at
    }).collect()
}

fn click(st: &State, trace: &[Pose], target: Option<usize>) -> Preview {
    let mut st = st.clone();
    st.command_epoch = NEW;
    st.bands[0].charge = Some(12.0);
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }; 4];
    let terrain = crate::mv::step::tests::board(vec![]);
    preview(&st, 0, &statics, &terrain, [1.0; 2], Mode::Charge, 0.0, trace, target, Seams { rules_epoch: NEW, ..Default::default() })
        .expect("a charge preview")
}

/// The charge is taken, and its approach keeps the way walked: the same facing, straight ahead of the last pose.
#[track_caller]
fn goes_on_from(st: &State, trace: &[Pose]) {
    let hit = click(st, trace, Some(1));
    assert_eq!(hit.reason, None);
    let (walked, approach) = (trace.last().unwrap(), hit.accepted.last().unwrap());
    let (s, c) = walked.facing_rad.sin_cos();
    let (dx, dz) = (approach.centre[0] - walked.centre[0], approach.centre[2] - walked.centre[2]);
    assert!((approach.facing_rad - walked.facing_rad).abs() < 1e-6, "turned again: {approach:?} after {walked:?}");
    assert!((dx * c - dz * s).abs() < 1e-4, "not straight on: {approach:?} after {walked:?}");
    assert!(dx * s + dz * c > -1e-4, "went back: {approach:?} after {walked:?}");
}

#[test]
fn a_turn_of_18_degrees_and_7_inches_then_the_charge() {
    let st = duel(5, 5, [3.0, 12.0], 180.0);
    goes_on_from(&st, &walk(&st, &[(18.0, 0.0), (0.0, 7.0)]));
}

#[test]
fn four_inches_a_turn_of_75_degrees_two_inches_then_the_charge() {
    let st = duel(5, 5, [7.0, 8.0], 180.0);
    goes_on_from(&st, &walk(&st, &[(0.0, 4.0), (75.0, 0.0), (0.0, 2.0)]));
}

#[test]
fn a_turn_at_the_very_start_then_the_charge() {
    let st = duel(5, 5, [3.0, 12.0], 180.0);
    goes_on_from(&st, &walk(&st, &[(18.0, 0.0)]));
}

/// A block in the way ends the straight leg 3.1 inches ahead: the pivot can only stand there, between two quarter inches.
#[test]
fn the_end_of_a_walked_leg_is_a_place_to_pivot() {
    let mut st = duel(5, 5, [6.0, 8.0], 180.0);
    put(&mut st, 2, 1, 1, [8.2, 8.0 - 3.1 - BASE_M / IN2M - 0.05], 0.0);
    let trace = walk(&st, &[(0.0, 3.1)]);
    let hit = click(&st, &trace, Some(1));
    assert_eq!(hit.reason, None);
}

#[test]
fn a_turn_that_leaves_the_enemy_behind_says_to_take_it_back() {
    let st = duel(5, 5, [0.0, 8.0], 180.0);
    let why = click(&st, &walk(&st, &[(90.0, 0.0)]), Some(1)).reason.expect("no way");
    assert!(why.contains("take the turn back"), "{why}");
    assert!(!why.contains("earlier leg"), "{why}");
}

/// Four models and their joined Hero in one row, facing the target from `at_z` inches.
fn with_hero(at_z: f64) -> State {
    let mut st = duel(4, 5, [0.0, at_z], 180.0);
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![3], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, None, None, Some(0)]));
    let (slots, depth) = crate::regiment::hero_block_seats([BASE_M; 2], 4, 9, &[[BASE_M; 2]], 5);
    let world = |s: &[f64; 2]| [-s[0], 0.0, at_z * IN2M - s[1]];
    (st.positions[0], st.positions[3]) = (slots[..4].iter().map(world).collect(), vec![world(&slots[4])]);
    (st.alive[0], st.alive[3], st.wounds[0], st.wounds[3]) = (4, 1, vec![1; 4], vec![1]);
    let pose = st.regiment[0].as_mut().expect("a block");
    pose.anchor = [0.0, 0.0, at_z * IN2M - depth / 2.0];
    st
}

#[test]
fn a_joined_hero_in_the_front_row_charges_after_a_turn() {
    let st = with_hero(10.0);
    goes_on_from(&st, &walk(&st, &[(10.0, 0.0), (0.0, 5.0)]));
}

#[test]
fn the_same_way_without_a_target_stands_as_it_was() {
    let st = duel(5, 5, [3.0, 12.0], 180.0);
    let trace = walk(&st, &[(18.0, 0.0), (0.0, 7.0)]);
    let plain = click(&st, &trace, None);
    assert_eq!(plain.reason, None);
    assert!((plain.spent_in - 7.0).abs() < 1e-3, "{}", plain.spent_in);
    let (end, walked) = (plain.accepted.last().unwrap(), trace.last().unwrap());
    assert!((end.centre[0] - walked.centre[0]).abs() + (end.centre[2] - walked.centre[2]).abs() < 1e-9, "{end:?}");
}

/// The charge carried out goes on from the walk, so the ground under it counts. 10 degrees and 7 inches take the outer files
/// more than an inch to the side: a Dangerous strip there lies beside the straight way from the start and under the walked one.
#[test]
fn the_charge_carried_out_keeps_the_walked_way() {
    let mut st = duel(5, 5, [0.0, 10.0 + 2.0 * BASE_M / IN2M], 180.0);
    let trace = walk(&st, &[(10.0, 0.0), (0.0, 7.0)]);
    let hit = click(&st, &trace, Some(1));
    assert_eq!(hit.reason, None);
    (st.command_epoch, st.bands[0].charge) = (NEW, Some(12.0));
    let b = crate::regiment::block(&st, 0).expect("a block");
    let front = |p: Pose| {
        let at = crate::regiment::Block { centre: p.centre, facing_rad: p.facing_rad, ..b };
        (at.to_world([0.0, at.half_extents[1]]), at.facing_rad)
    };
    let strip = Obb { c: [-3.45 * IN2M, b.centre[2] - 4.0 * IN2M], he: [0.2 * IN2M, 4.0 * IN2M], yaw: 0.0, kind: terrain::DANGEROUS, slabs: Vec::new() };
    let ground = Terrain::build(&PlainTerrain {
        sandbox: vec![strip],
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let tested = |walk: Option<([f64; 3], f64)>| {
        let (anchor, facing_rad) = front(hit.pose);
        let pose = crate::activation::BlockPose { anchor, facing_rad, ranks: None, walk };
        let land = crate::mv::block::placed_charge(&st, &ground, 0, 1, &pose, 12.0, NEW).expect("a block").expect("a charge");
        land.dangerous.iter().filter(|&&d| d).count()
    };
    assert_eq!(tested(None), 0, "the strip lies beside the straight way");
    assert!(tested(Some(front(*trace.last().expect("walked")))) > 0, "the walked way crosses it");
}
