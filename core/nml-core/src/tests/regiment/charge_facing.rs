//! Which facing a charge hits and the pose the charger ends in. Book: AoF: Regiments Advanced Rules
//! v3.6.1, Charge Moves (ADV 737-748); design readings L4 (majority, a tie by the middle of the front edge) and L13 (on-ray).
use super::*;
use crate::regiment::{arc_of, block, footprint, obb_gap_m, obbs_overlap, slot_offsets, Arc, Block};
use crate::regiment_move::{charge_pose, charged_arc, voters, Pose};
use crate::state::RegimentPose;

const BASE_M: f64 = 0.025; // a 25 mm square base

/// Four AoF: Regiments units of 25 mm bases, none joined; `posed` lists `(unit, models, frontage, anchor [x, z] metres,
/// yaw)`: each listed unit stands in its slots behind its front-edge anchor, the others are off the table.
fn table(posed: &[(usize, usize, u8, [f64; 2], f64)]) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions = vec![Vec::new(); 4];
    st.regiment = vec![None; 4];
    for &(u, n, frontage, [ax, az], yaw) in posed {
        let ranks = n.div_ceil(usize::from(frontage));
        let half_depth = ranks as f64 * BASE_M / 2.0;
        let (s, c) = yaw.sin_cos();
        let centre = [ax - s * half_depth, az - c * half_depth];
        st.positions[u] = slot_offsets(&vec![[BASE_M, BASE_M]; n], usize::from(frontage))
            .iter()
            .map(|&[x, z]| [centre[0] + x * c + z * s, 0.0, centre[1] - x * s + z * c])
            .collect();
        st.regiment[u] = Some(RegimentPose { facing_rad: yaw, anchor: [ax, 0.0, az], frontage, start_models: n as u16 });
    }
    st
}

/// The target: unit 1, a 5 x 2 block whose front edge centre is the origin, facing world +Z (its left is world +X).
const TARGET: (usize, usize, u8, [f64; 2], f64) = (1, 10, 5, [0.0, 0.0], 0.0);
const PI: f64 = std::f64::consts::PI;

/// Unit 2 as a Hero joined to unit 0, his one base centred at `at`; a wide base puts that centre far behind the edge.
fn join_hero(st: &mut State, at: [f64; 2]) {
    let (mut attached, mut attached_to) = (vec![vec![]; 4], vec![None; 4]);
    (attached[0], attached_to[2]) = (vec![2], Some(0));
    (st.attached, st.attached_to) = (Rc::new(attached), Rc::new(attached_to));
    st.positions[2] = vec![[at[0], 0.0, at[1]]];
}

/// The Hero beside the block has one vote however deep his base is (75 mm here: its centre is a base and a
/// half behind the edge). Two front and two flank without him, three to two with him. RED: heroes counted only within
/// one rank's depth.
#[test]
fn a_hero_beside_the_block_votes_once_however_deep_his_base_is() {
    let mut st = table(&[TARGET, (0, 4, 4, [0.080, 0.003], PI)]);
    join_hero(&mut st, [0.080 - 0.050 - 0.0375, 0.003 + 0.0375]);
    assert_eq!(charged_arc(&st, 0, 1), Some(Arc::Front));
}

/// A Hero in front can deepen the block's frame by a rank the other models do not fill. The front row stays one base
/// deep: across the target's front corner its five models vote two to three, without the second rank. RED: the frame's
/// depth shared out over the ranks of the other models (one and a half bases here), which lets ten vote five to five.
#[test]
fn the_front_row_is_one_base_deep_in_a_deeper_frame() {
    let st = table(&[TARGET, (0, 10, 5, [0.090, 0.003], PI)]);
    let mut deeper = block(&st, 0).unwrap();
    deeper.half_extents[1] += BASE_M / 2.0; // three ranks behind the same front edge
    deeper.centre = deeper.to_world([0.0, -BASE_M / 2.0]);
    let tb = block(&st, 1).unwrap();
    let arcs: Vec<Arc> = voters(&st, 0, &deeper).into_iter().map(|p| arc_of(&tb, p)).collect();
    let count = |arc| arcs.iter().filter(|&&a| a == arc).count();
    assert_eq!((arcs.len(), count(Arc::Front), count(Arc::FlankLeft)), (5, 2, 3));
}

/// A 5 x 1 charger 10" out on each side of the target, facing it: the whole front row is in that arc.
#[test]
fn a_charger_square_to_a_side_hits_that_side() {
    let d = 10.0 * IN2M;
    for (anchor, yaw, want) in [
        ([0.0, d], PI, Arc::Front),
        ([0.0, -0.05 - d], 0.0, Arc::Rear),
        ([d, -0.025], -PI / 2.0, Arc::FlankLeft),
        ([-d, -0.025], PI / 2.0, Arc::FlankRight),
    ] {
        let st = table(&[TARGET, (0, 5, 5, anchor, yaw)]);
        assert_eq!(charged_arc(&st, 0, 1), Some(want), "{anchor:?}");
    }
}

/// A charger standing just ahead of the target's end file: by the corner rays all three of its front models are in
/// the FRONT (3 mm ahead of the edge, the outer one 12.5 mm past the side); a 45-degree line from the target's centre
/// would put two of them in the flank. RED: a centre-apex arc.
#[test]
fn a_charger_ahead_of_the_end_file_hits_the_front() {
    let st = table(&[TARGET, (0, 3, 3, [0.05, 0.003], PI)]);
    assert_eq!(charged_arc(&st, 0, 1), Some(Arc::Front));
}

/// A 5-wide row across a lone model's front: one model in each flank, three in front -> FRONT by majority, though the
/// row's first model stands in a flank. RED: first-model-wins.
#[test]
fn the_majority_of_the_front_row_picks_the_facing() {
    let st = table(&[(1, 1, 1, [0.0, 0.0], 0.0), (0, 5, 5, [0.0, 0.003], PI)]);
    assert_eq!(charged_arc(&st, 0, 1), Some(Arc::Front));
}

/// Two in front, two in the left flank: the tie goes to the arc holding the middle of the row's front EDGE,
/// here the flank. RED: the tie to the first arc in order (front); the voters' mean, half a base behind the edge (it is
/// still in the front at x = 0.070); every rank counted.
#[test]
fn a_tie_goes_to_the_arc_of_the_front_edges_middle() {
    let st = table(&[TARGET, (0, 4, 4, [0.080, 0.003], PI)]);
    assert_eq!(charged_arc(&st, 0, 1), Some(Arc::FlankLeft));
    let near = table(&[TARGET, (0, 4, 4, [0.070, 0.003], PI)]);
    assert_eq!(charged_arc(&near, 0, 1), Some(Arc::FlankLeft), "the same tie: the edge's middle is past the ray, the voters' mean is not");
    let deep = table(&[TARGET, (0, 8, 4, [0.080, 0.003], PI)]);
    assert_eq!(charged_arc(&deep, 0, 1), Some(Arc::FlankLeft), "only the front row counts: the rear rank would make it 5 to 3 front");
}

#[test]
fn without_two_blocks_there_is_no_charged_facing() {
    let st = table(&[TARGET]);
    assert_eq!(charged_arc(&st, 0, 1), None);
    assert_eq!(charge_pose(&st, 0, 1, Arc::Front), None);
}

/// The charger's block at `pose`.
fn at(b: Block, pose: Pose) -> Block {
    Block { centre: pose.centre, facing_rad: pose.facing_rad, ..b }
}

/// For each facing, from 10" out and askew: the end pose stands in that arc, faces the target, touches it (gap 0) and
/// does not overlap it.
#[test]
fn the_end_pose_is_flush_on_the_charged_side() {
    let d = 10.0 * IN2M;
    let st = table(&[TARGET, (0, 6, 3, [0.02, d], 2.6)]);
    let (cb, tb) = (block(&st, 0).unwrap(), block(&st, 1).unwrap());
    for arc in [Arc::Front, Arc::FlankLeft, Arc::FlankRight, Arc::Rear] {
        let end = at(cb, charge_pose(&st, 0, 1, arc).unwrap());
        assert_eq!(crate::regiment::arc_of(&tb, end.centre), arc, "{arc:?}: in that arc");
        assert_eq!(crate::regiment::arc_of(&end, tb.centre), Arc::Front, "{arc:?}: facing the target");
        assert!(obb_gap_m(&footprint(&end), &footprint(&tb)).abs() < 1e-9, "{arc:?}: touching");
        assert!(!obbs_overlap(&footprint(&end), &footprint(&tb), 1e-9), "{arc:?}: not overlapping");
    }
}

/// The shuffle: a 3-wide charger keeps its place along a 5-wide front while all of it is in contact, and stops at the
/// end file when it stood past it; a 5-wide charger on a 3-wide front covers the whole front with the least shuffle.
/// RED: no clamp.
#[test]
fn the_shuffle_moves_only_as_far_as_the_most_frontage_needs() {
    let d = 10.0 * IN2M;
    let along = |st: &State| charge_pose(st, 0, 1, Arc::Front).unwrap().centre[0];
    assert!((along(&table(&[TARGET, (0, 3, 3, [0.010, d], PI)])) - 0.010).abs() < 1e-12);
    assert!((along(&table(&[TARGET, (0, 3, 3, [0.100, d], PI)])) - 0.025).abs() < 1e-12, "3 files on 5: at most 1 file off");
    assert!((along(&table(&[TARGET, (0, 3, 3, [-0.100, d], PI)])) + 0.025).abs() < 1e-12);
    let wide = |x: f64| along(&table(&[(1, 3, 3, [0.0, 0.0], 0.0), (0, 5, 5, [x, d], PI)]));
    assert!(wide(0.0).abs() < 1e-12 && (wide(0.040) - 0.025).abs() < 1e-12, "5 files on 3: the front stays covered");
}
