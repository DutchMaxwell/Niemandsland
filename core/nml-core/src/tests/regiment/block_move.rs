//! `PENDING_EPOCH_AOFR_BLOCK_MOVE` (AoF: Regiments Advanced Rules v3.6.1, pp.7-8): a regiment moves as one block, in
//! straight legs with at most one pivot, every model in its slot of the end pose. From the epoch `plain_move` lands an
//! aofr block on a pose the block check (`regiment_move::check`) admits, with every model at `slot_offsets` of that
//! pose. One epoch below, and for every unit without a block, the loose-model move stays byte-identical.
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as NEW;
use crate::mv::step::{Landing, MoveRules};
use crate::regiment::{block, slot_offsets, Block};
use crate::regiment_move::{check, Mode, Pose};
use crate::state::{Profiles, RegimentPose, State};
use crate::terrain::Terrain;
use crate::IN2M;

const OLD: u32 = NEW - 1;
/// A 25 mm square base (metres).
const BASE: f64 = 0.025;
/// Our slack for "the same place" (metres): a micrometre.
const SAME_M: f64 = 1e-6;

/// Unit 0 as a `system` block of `models` on 25 mm bases, five wide, its frame centre at the board's centre facing +z,
/// each model in its book slot; units 1-3 are 1"-radius discs parked far away, nobody joined to anybody.
fn table(system: &str, models: usize) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![Vec::new(); 4]), std::rc::Rc::new(vec![None; 4]));
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = (system.into(), 25.0, 25.0);
    st.profiles = std::rc::Rc::new(Profiles { list, index: Default::default() });
    let half_depth = models.div_ceil(5) as f64 * BASE / 2.0;
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor: [0.0, 0.0, half_depth], frontage: 5, start_models: models as u16 }), None, None, None];
    let frame = Block { centre: [0.0; 3], facing_rad: 0.0, frontage: 5, start_frontage: 5, half_extents: [2.5 * BASE, half_depth] };
    st.positions[0] = slots(&frame, models);
    st.alive[0] = models as i64;
    for v in 1..4 {
        put(&mut st, v, 30.0 + 5.0 * v as f64, 20.0);
    }
    st
}

fn put(st: &mut State, v: usize, x_in: f64, z_in: f64) {
    st.positions[v] = vec![[x_in * IN2M, 0.0, z_in * IN2M]];
}

/// The world place of every slot of a block of `models` 25 mm bases five wide standing at `frame`.
fn slots(frame: &Block, models: usize) -> Vec<[f64; 3]> {
    slot_offsets(&vec![[BASE, BASE]; models], 5).into_iter().map(|l| frame.to_world(l)).collect()
}

fn board() -> Terrain {
    crate::mv::step::tests::board(vec![])
}

/// Unit 0's move toward `dest` (inches) with `band_in` at `epoch`.
fn moved(st: &State, epoch: u32, dest: [f64; 2], band_in: f64) -> Landing {
    let to = [(dest[0] * IN2M) as f32, 0.0, (dest[1] * IN2M) as f32];
    MoveRules { rules_epoch: epoch }.plain_move(st, &board(), 0, to, band_in, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing")
}

/// The block pose `ends` stands on: its centre (the mean of the slots) and the facing that maps the slots onto `ends`.
fn pose_of(ends: &[[f64; 3]]) -> Pose {
    let n = ends.len() as f64;
    let c = ends.iter().fold([0.0; 3], |a, p| [a[0] + p[0] / n, 0.0, a[2] + p[2] / n]);
    // the first file of the front rank against the last one: the front row's own left-right axis (local +x)
    let ([ax, _, az], [bx, _, bz]) = (ends[0], ends[4]);
    let facing_rad = (-(bz - az)).atan2(bx - ax);
    Pose { centre: c, facing_rad }
}

fn assert_in_slots(st: &State, land: &Landing, pose: Pose, what: &str) {
    let b = block(st, 0).unwrap();
    let want = slots(&Block { centre: pose.centre, facing_rad: pose.facing_rad, ..b }, st.positions[0].len());
    let got: Vec<[f64; 3]> = land.movers.iter().zip(&land.end).filter(|(m, _)| m.unit == 0).map(|(_, e)| e.map(f64::from)).collect();
    assert_eq!(got.len(), want.len(), "{what}");
    for (g, w) in got.iter().zip(&want) {
        assert!((g[0] - w[0]).hypot(g[2] - w[2]) < 1e-4, "{what}: {got:?} vs the slots {want:?}");
    }
}

/// AoF: Regiments pp.7-8: a block Advancing toward a point 45 degrees to its right front pivots to face it and moves
/// straight ahead for its full 6"; every model ends in its slot, and the block check admits the pose.
#[test]
fn at_the_epoch_an_advance_pivots_and_moves_the_block_into_its_slots() {
    let st = table("aofr", 10);
    let land = moved(&st, NEW, [12.0, 12.0], 6.0);
    let (s, c) = std::f64::consts::FRAC_PI_4.sin_cos();
    let want = Pose { centre: [6.0 * IN2M * s, 0.0, 6.0 * IN2M * c], facing_rad: std::f64::consts::FRAC_PI_4 };
    assert_in_slots(&st, &land, want, "the 45 degree Advance");
    let got = pose_of(&land.end.iter().map(|e| e.map(f64::from)).collect::<Vec<_>>());
    assert!(check(&st, 0, "A", got, Mode::Advance, 6.0).is_ok(), "the block check admits the end pose {got:?}");
}

/// A Rush straight ahead toward a unit 4" in front stops a full 1" short of it (General Movement), still in its slots.
#[test]
fn at_the_epoch_a_rush_stops_an_inch_short_of_another_unit() {
    let mut st = table("aofr", 10);
    put(&mut st, 1, 0.0, 6.0);
    let land = moved(&st, NEW, [0.0, 12.0], 12.0);
    let ends: Vec<[f64; 3]> = land.end.iter().map(|e| e.map(f64::from)).collect();
    let got = pose_of(&ends);
    assert!(got.facing_rad.abs() < SAME_M && got.centre[0].abs() < 1e-4, "straight ahead: {got:?}");
    assert!(check(&st, 0, "A", got, Mode::Rush, 12.0).is_ok(), "the block check admits the end pose {got:?}");
    let front_in = ends.iter().map(|p| p[2]).fold(f64::MIN, f64::max) / IN2M + BASE / 2.0 / IN2M;
    assert!(front_in > 1.5, "the block moved: front edge at {front_in}\"");
    assert_in_slots(&st, &land, got, "the Rush");
}

/// One epoch below, the block's models move as loose models: byte-identical to the same move with no pose at all.
/// From the epoch, a unit of another system with the same pose (no block) moves as it did below the epoch.
#[test]
fn below_the_epoch_and_without_a_block_the_loose_move_stays() {
    let st = table("aofr", 10);
    let mut loose = st.clone();
    loose.regiment = Vec::new();
    for (dest, band) in [([12.0, 12.0], 6.0), ([0.0, 12.0], 12.0), ([-3.0, -9.0], 6.0)] {
        assert_eq!(moved(&st, OLD, dest, band).end, moved(&loose, OLD, dest, band).end, "aofr at {OLD} to {dest:?}");
        let gf = table("gf", 10);
        assert_eq!(moved(&gf, NEW, dest, band).end, moved(&gf, OLD, dest, band).end, "gf at {NEW} to {dest:?}");
    }
}

/// The landing carries the end pose, and `Landing::place` writes it with the ends: the block then stands where its
/// models stand, so a second Advance starts from there (the pose is the block's, never rebuilt from its models).
#[test]
fn the_landing_carries_the_pose_and_a_second_move_starts_from_it() {
    let mut st = table("aofr", 10);
    moved(&st, NEW, [0.0, 12.0], 6.0).place(&mut st);
    let b = block(&st, 0).unwrap();
    assert!(b.facing_rad.abs() < SAME_M && b.centre[0].abs() < SAME_M && (b.centre[2] - 6.0 * IN2M).abs() < 1e-4, "{b:?}");
    let second = moved(&st, NEW, [0.0, 24.0], 6.0);
    assert_in_slots(&st, &second, Pose { centre: [0.0, 0.0, 12.0 * IN2M], facing_rad: 0.0 }, "the second Advance");
    assert_eq!(moved(&st, OLD, [0.0, 12.0], 6.0).pose, None, "a loose move carries no pose");
}


/// A Hero joined to the block lands with it even when the older `hero_attach` fold is off: the block check judged the
/// pose with the Hero in it, so leaving the Hero behind could put a rear rank onto it.
#[test]
fn a_joined_hero_moves_with_the_block_even_with_the_fold_off() {
    let mut st = table("aofr", 10);
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    put(&mut st, 1, 0.0, -1.5);
    let to = [0.0, 0.0, (12.0 * IN2M) as f32];
    for fold in [true, false] {
        let land = MoveRules { rules_epoch: NEW }.plain_move(&st, &board(), 0, to, 6.0, fold, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        let hero = land.movers.iter().zip(&land.end).find(|(m, _)| m.unit == 1).map(|(_, e)| f64::from(e[2]) / IN2M);
        assert!(hero.is_some_and(|z| (z - 4.5).abs() < 1e-3), "fold {fold}: the Hero ends 6\" ahead of its start, {hero:?}");
    }
}
