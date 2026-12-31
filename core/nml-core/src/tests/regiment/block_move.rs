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
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![BASE / 2.0; models];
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

/// The open board with one Dangerous piece, its centre `c` and half size `he` in metres.
pub(super) fn dangerous_board(c: [f64; 2], he: [f64; 2]) -> Terrain {
    let plain: crate::terrain::PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "walls": [], "sandbox": [{"c": c, "he": he, "yaw": 0.0, "type": crate::terrain::DANGEROUS}],
        "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": IN2M},
    })).expect("plain terrain");
    Terrain::build(&plain)
}

/// Unit 0's whole Advance toward `dest` (inches) on `t` at `epoch`, resolved with dice: the lines it logs.
fn advance_log(st: &State, t: &Terrain, epoch: u32, dest: [f64; 2]) -> Vec<String> {
    resolve_walk(st, t, epoch, dest, crate::sim::ADVANCE).1.log
}

fn walk_fixture(st: &State, epoch: u32) -> (State, Vec<crate::unit::UnitStatic>, crate::sim::Seams) {
    let mut st = st.clone();
    let n = st.positions[0].len();
    let radii: Vec<Vec<f64>> = (0..4).map(|u| if u == 0 { vec![BASE / 2.0; n] } else { st.radii[u].clone() }).collect();
    (st.radii, st.wounds[0]) = (std::rc::Rc::new(radii), vec![1; n]);
    let keys = st.roster.keys.clone();
    let index = keys.iter().cloned().enumerate().map(|(i, k)| (k, i)).collect();
    st.roster = std::rc::Rc::new(crate::state::Roster { keys, index, profile: st.roster.profile.clone() });
    let statics: Vec<crate::unit::UnitStatic> = st.profiles.list.iter()
        .map(|p| crate::unit::UnitStatic { name: p.name.clone(), rules_epoch: epoch, wounds_max: vec![1; n], ..Default::default() }).collect();
    let seams = crate::sim::Seams { rules_epoch: epoch, movement: true, hero_attach: true, ..Default::default() };
    (st, statics, seams)
}

fn resolve_walk(st: &State, t: &Terrain, epoch: u32, dest: [f64; 2], kind: i64) -> (State, crate::dice::ShootResult) {
    let (st, statics, seams) = walk_fixture(st, epoch);
    let act = crate::io::Action { kind, unit: st.roster.keys[0].clone(), dest: Some([dest[0] * IN2M, 0.0, dest[1] * IN2M]),
        shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let (mut tray, mut rng) = (crate::dice::Tray::seeded(11), crate::rng::GodotRng::new(0));
    crate::sim::resolve_stochastic_tray_on_board(&statics, &st, &act, t, seams, &mut rng, &mut tray).expect("the walk resolves")
}

fn turn_start() -> State {
    let mut st = table("aofr", 10);
    (st.round, st.moved_round[0], st.act_moved_round[0]) = (2, 1, 1);
    st
}

// A computer Rush with the same small turn as the Ghost Revenants in round two.
fn computer_turn(inches: f64, t: &Terrain) -> (State, crate::dice::ShootResult) {
    let st = turn_start();
    let angle = 1.8_f64.to_radians();
    let (s, c) = angle.sin_cos();
    let (end, shot) = resolve_walk(&st, t, NEW, [s * inches, c * inches], crate::sim::RUSH);
    let frame = block(&end, 0).unwrap();
    assert!((frame.facing_rad - angle).abs() < 1e-6, "retain the facing: {frame:?}");
    (end, shot)
}

#[test]
fn computer_turn_holds_inside_the_drop_floor() {
    let (end, shot) = computer_turn(0.04, &board());
    assert_eq!((end.moved_round[0], end.act_moved_round[0]), (1, 1));
    let frame = block(&end, 0).unwrap();
    assert!(frame.centre[0].hypot(frame.centre[2]) < SAME_M);
    assert_eq!(shot.speed_move, None);
    assert!(shot.log.iter().any(|line| line.contains("holds")), "{:?}", shot.log);
    for (p, slot) in end.positions[0].iter().zip(slots(&frame, 10)) {
        assert!((p[0] - slot[0]).hypot(p[2] - slot[2]) < SAME_M);
    }
}

#[test]
fn a_turn_keeps_the_speed_feat_for_the_next_rush() {
    use crate::sim::{HOLD, RUSH};
    let play = |epoch, kind, inches| {
        let (mut st, mut statics, seams) = walk_fixture(&turn_start(), epoch);
        (st.round, st.rounds_total, st.bands[0].rush) = (3, 4, 12.0);
        statics[0].speed_feat = Some(crate::unit::SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 });
        let (s, c) = 1.8_f64.to_radians().sin_cos();
        let run = |start: &State, kind, distance: f64| {
            let act = crate::io::Action { kind, unit: start.roster.keys[0].clone(),
                dest: (kind == RUSH).then_some([s * distance * IN2M, 0.0, c * distance * IN2M]),
                shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
            let (mut tray, mut rng) = (crate::dice::Tray::seeded(11), crate::rng::GodotRng::new(0));
            crate::sim::resolve_stochastic_tray_on_board(&statics, start, &act, &board(), seams, &mut rng, &mut tray).unwrap()
        };
        let (mut next, shot) = run(&st, kind, inches);
        let spent = next.feats_used[0].clone();
        let announced = shot.log.iter().any(|line| line.starts_with("Speed Feat:"));
        if epoch == OLD {
            return (spent, announced, 0);
        }
        // Aim beyond either band in round four. Measure the actual legal landing.
        (next.round, next.activated[0]) = (4, false);
        let from = block(&next, 0).unwrap().centre;
        let (end, _) = run(&next, RUSH, 19.0);
        let to = block(&end, 0).unwrap().centre;
        assert_eq!(end.feats_used[0], ["Speed Feat"]);
        (spent, announced, ((to[0] - from[0]).hypot(to[2] - from[2]) / IN2M).round() as i32)
    };
    assert_eq!(play(OLD, RUSH, 0.04), (vec![String::from("Speed Feat")], true, 0));
    assert_eq!(play(NEW, RUSH, 0.2), (vec![String::from("Speed Feat")], true, 12));
    let hold = play(NEW, HOLD, 0.0);
    assert_eq!(hold, (vec![], false, 16));
    assert_eq!(play(NEW, RUSH, 0.04), hold);
}

// No attacks on this board. A Dangerous test is the first roll, if any.
fn hold_dice(t: &Terrain) -> i64 {
    resolve_walk(&turn_start(), t, NEW, [0.0; 2], crate::sim::HOLD).1.rolls.first().map_or(0, |r| r.count)
}

#[test]
fn a_hold_after_a_hop_keeps_both_dangerous_endpoints() {
    let (st, mut statics, seams) = walk_fixture(&turn_start(), NEW);
    statics[st.roster.profile[0]].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
    let mut act = crate::sim::tests::buff_action(None);
    act.unit = st.key(0).to_string();
    let hop = 4.0 * IN2M;
    let patch = |z| dangerous_board([0.0, z], [0.01; 2]);
    let dice = hold_dice(&patch(0.0));
    assert!(dice > 0);
    for (z, expected) in [(0.0, dice), (hop / 2.0, 0), (hop, dice)] {
        let (t, mut landed) = (patch(z), st.clone());
        act.teleport = Some([0.0, hop]);
        assert!(crate::sim::teleport_beat(&statics, &mut landed, 0, &act, seams, None, crate::sim::Cover::Board(&t)));
        // Replay the completed hop as a placement with no walked path. The Hold must see both ends.
        act.teleport = None;
        let pose = landed.regiment[0].unwrap();
        let mut tray = crate::dice::Tray::supplied(vec![vec![6; dice as usize]]);
        tray.place(landed.positions[0].clone(), vec![]);
        tray.place_pose(crate::activation::BlockPose { anchor: pose.anchor, facing_rad: pose.facing_rad, ranks: None, walk: None });
        let (end, shot) = crate::sim::resolve_stochastic_tray_on_board(&statics, &st, &act, &t, seams,
            &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        assert_eq!(end.moved_round[0], st.moved_round[0]);
        assert!((block(&end, 0).unwrap().centre[2] - hop).abs() < SAME_M);
        assert_eq!(shot.rolls.first().map_or(0, |r| r.count), expected, "Dangerous at z={z}");
    }
}

fn turn_dice(inches: f64, t: &Terrain) -> i64 {
    computer_turn(inches, t).1.rolls.first().map_or(0, |r| r.count)
}

fn player_turn_dice(t: &Terrain) -> [i64; 2] {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    use crate::activation::{step_activation, ActStep, BlockPose, Input};
    let (st, statics, seams) = walk_fixture(&turn_start(), NEW);
    let end = computer_turn(0.04, &board()).0;
    let pose = end.regiment[0].unwrap();
    let pose = BlockPose { anchor: pose.anchor, facing_rad: pose.facing_rad, ranks: None, walk: None };
    let inputs = [Input::Begin, Input::Placed { at: end.positions[0].clone(), trails: vec![], pose: Some(pose), free: false },
        Input::Intent { kind: crate::sim::ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    let activation = match step_activation(&statics, &st, &st.roster.keys[0], t, seams, &inputs, true) {
        ActStep::NeedRoll { kind: "dangerous", count, .. } => count,
        ActStep::Done { .. } => 0,
        other => panic!("expected a Hold or its Dangerous test: {other:?}"),
    };
    let args = DangerousArgs { walked: Some((end.positions[0].clone(), vec![])), pose: Some(pose), ..Default::default() };
    let standalone = match step_dangerous(&statics, &st, &st.roster.keys[0], t, &args, seams, &[], "auto") {
        DangerousStep::NeedRoll { kind: "dangerous", count, .. } => count,
        DangerousStep::Done { .. } => 0,
        other => panic!("expected a standalone Dangerous test or none: {other:?}"),
    };
    [activation, standalone]
}

#[test]
fn computer_turn_tests_dangerous_like_a_hold() {
    let patch = dangerous_board([0.0, 0.0], [0.2, 0.2]);
    let dice = hold_dice(&patch);
    assert!(dice > 0);
    assert!(turn_dice(0.2, &patch) > 0);
    assert_eq!(player_turn_dice(&patch), [dice; 2]);
    assert_eq!(turn_dice(0.04, &patch), dice);
}

#[test]
fn computer_turn_ignores_dangerous_under_the_swing_of_a_corner() {
    // The front left base swings out beyond the front edge at 25 mm.
    let patch = dangerous_board([-0.05, 0.0265], [0.003, 0.0007]);
    assert_eq!(hold_dice(&patch), 0);
    assert!(turn_dice(0.2, &patch) > 0);
    assert_eq!(turn_dice(0.04, &patch), 0);
    assert_eq!(player_turn_dice(&patch), [0; 2]);
}

#[test]
fn computer_turn_walks_outside_the_drop_floor() {
    let (end, shot) = computer_turn(0.2, &board());
    assert_eq!((end.moved_round[0], end.act_moved_round[0]), (2, 2));
    let centre = block(&end, 0).unwrap().centre;
    assert!((centre[0].hypot(centre[2]) - 0.2 * IN2M).abs() < 1e-4, "{centre:?}");
    assert_eq!(shot.speed_move, Some(crate::sim::RUSH));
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

/// AoF: Regiments pp.7-8 and RG-09 (openspec aofr-361): a pivot turns about the centre, costs no distance and ignores
/// terrain, so each model walks only the straight leg from where it stands after the turn. Every model's route is as
/// long as the block's leg, and a turn in place walks nothing.
#[test]
fn the_walked_route_starts_after_the_pivot() {
    let st = table("aofr", 10);
    let land = moved(&st, NEW, [12.0, 0.0], 6.0);
    for (i, arc) in land.arcs().into_iter().enumerate() {
        assert!((arc - 6.0).abs() < 1e-3, "model {i} walks {arc}\" of a 6\" Advance");
    }
    assert!((land.arc_in - 6.0).abs() < 1e-3, "{}", land.arc_in);
    let turned = moved(&st, NEW, [0.0, -12.0], 6.0);
    assert_eq!(turned.pose.map(|(_, p)| p.facing_rad.abs()), Some(std::f64::consts::FRAC_PI_2), "a goal behind: a turn in place");
    assert_eq!((turned.arc_in, turned.arcs()), (0.0, vec![0.0; 10]), "a turn in place walks nothing");
}

/// Does unit 0's Advance toward `dest` on `t` take the Dangerous Terrain test?
fn tests_dangerous(st: &State, t: &Terrain, dest: [f64; 2]) -> bool {
    advance_log(st, t, NEW, dest).iter().any(|l| l.starts_with("Dangerous terrain:"))
}

/// Dangerous terrain (AoF Core Rules v3.6.1) reads the route walked. A deep block turns
/// 90 degrees and moves ahead: a piece beside its lane, on the straight line from a model's old place to its new one, is
/// crossed by nobody.
#[test]
fn dangerous_ground_beside_the_lane_is_not_crossed_by_the_pivot() {
    let mut deep = table("aofr", 12);
    let frame = Block { centre: [0.0; 3], facing_rad: 0.0, frontage: 3, start_frontage: 3, half_extents: [1.5 * BASE, 2.0 * BASE] };
    deep.positions[0] = slot_offsets(&[[BASE, BASE]; 12], 3).into_iter().map(|l| frame.to_world(l)).collect();
    deep.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.0, 0.0, 2.0 * BASE], frontage: 3, start_models: 12 });
    let beside = dangerous_board([0.075, -0.0475], [0.030, 0.006]);
    assert!(!tests_dangerous(&deep, &beside, [12.0, 0.0]), "three wide, the lane ends 1.5 bases from the middle");
    assert!(!tests_dangerous(&deep, &beside, [0.0, -12.0]), "a turn in place crosses nothing");
}

/// The other way round: a piece in the lane is crossed by the outer file, also where the straight line from a model's old
/// place to its new one would miss it.
#[test]
fn dangerous_ground_in_the_lane_is_crossed_after_the_pivot() {
    let in_lane = dangerous_board([0.055, 0.057], [0.012, 0.0065]);
    assert!(tests_dangerous(&table("aofr", 10), &in_lane, [12.0, 0.0]), "five wide, the outer file walks through the piece");
}

/// Every applied rule writes its line: the pivot is named with its degrees, once; a move straight ahead names none, and
/// neither does the loose move below the epoch.
#[test]
fn a_pivot_is_named_in_the_battle_log() {
    let st = table("aofr", 10);
    let name = &st.profile(0).name;
    let pivots = |epoch, dest| advance_log(&st, &board(), epoch, dest).into_iter().filter(|l| l.starts_with("Pivot:")).collect::<Vec<_>>();
    assert_eq!(pivots(NEW, [12.0, 12.0]), vec![format!("Pivot: {name} turns 45 degrees (up to 90)")]);
    assert_eq!(pivots(NEW, [0.0, 12.0]), Vec::<String>::new(), "straight ahead");
    assert_eq!(pivots(OLD, [12.0, 12.0]), Vec::<String>::new(), "loose models do not pivot");
}

/// The step after an attack (Hit & Run) is a move of its own: when it turns the block, it hands out the same line.
#[test]
fn the_step_after_an_attack_names_its_pivot_too() {
    let mut st = table("aofr", 10);
    put(&mut st, 2, -8.0, 0.0); // the enemy stands to the right (-x), so the step away from it goes left (+x)
    let statics = vec![crate::unit::UnitStatic { rules_epoch: NEW, hit_and_run_active: true, ..Default::default() }; 1];
    let seams = crate::sim::Seams { rules_epoch: NEW, movement: true, hero_attach: true, ..Default::default() };
    let (mut said, t) = (crate::sim::late_move::Walked::default(), board());
    assert!(crate::sim::tray_hit_and_run_said(&statics, &mut st, 0, seams, crate::sim::Cover::Board(&t), true, &mut said), "the unit steps");
    assert_eq!(said.lines, vec![("pivot", format!("Pivot: {} turns 90 degrees (up to 90)", st.profile(0).name))]);
    let b = block(&st, 0).unwrap();
    assert!(b.centre[0] > 1.0 * IN2M && b.centre[2].abs() < 1e-4, "the block stepped to its left: {b:?}");
}

/// From 263 the step keeps the facing: nothing says that it pivots (AoF: Regiments Advanced Rules v3.6.1, p.8). The block goes straight away
/// from the enemy, as far as it finds a place, or stays.
#[test]
fn the_step_after_an_attack_does_not_turn_the_block() {
    use crate::acts::PENDING_EPOCH_REGIMENT_STEP_WITHOUT_TURN as STRAIGHT;
    let step = |epoch: u32, after_shoot: bool, wall_in: Option<f64>, dangerous: bool| {
        let mut st = table("aofr", 10);
        st.wounds[0] = vec![1; 10];
        put(&mut st, 2, -8.0, 0.0);
        let faced = block(&st, 0).unwrap().facing_rad;
        let half = block(&st, 0).unwrap().half_extents[0] / IN2M;
        let walls: Vec<_> = wall_in.iter().map(|x| [[(half + x) * IN2M, -6.0 * IN2M], [(half + x) * IN2M, 6.0 * IN2M]]).collect();
        let under: &[[f64; 2]] = if dangerous { &[[11.0, 11.0], [12.0, 11.0], [11.0, 12.0], [12.0, 12.0]] } else { &[] }; // the whole block stands on it
        let t = piece_board(crate::terrain::DANGEROUS, under, &walls, &[]);
        let statics = vec![crate::unit::UnitStatic { rules_epoch: epoch, hit_and_run_active: true, ..Default::default() }; 1];
        let seams = crate::sim::Seams { rules_epoch: epoch, movement: true, hero_attach: true, tray_exact: true, ..Default::default() };
        let mut said = crate::sim::late_move::Walked::default();
        let went = crate::sim::tray_hit_and_run_said(&statics, &mut st, 0, seams, crate::sim::Cover::Board(&t), after_shoot, &mut said);
        let b = block(&st, 0).unwrap();
        let turned = (b.facing_rad - faced).sin().abs() > 1e-6;
        (went, turned, (b.centre[0] / IN2M * 100.0).round() / 100.0, b.centre[2].abs() < 1e-6, said)
    };
    for after_shoot in [true, false] {
        let (went, turned, x, straight, said) = step(STRAIGHT, after_shoot, None, false);
        assert_eq!((went, turned, x, straight), (true, false, 3.0, true), "after a volley {after_shoot}");
        assert_eq!((said.lines.len(), said.pose.is_some(), said.dice), (0, after_shoot, 0));
        assert_eq!(step(STRAIGHT, after_shoot, None, true).4.dice, 10, "one test for the whole unit, a die for each wound it has left");
        assert!(step(STRAIGHT - 1, after_shoot, None, false).1, "one epoch below it turns");
    }
    let (went, turned, x, ..) = step(STRAIGHT, true, Some(1.6), false);
    assert!(went && !turned && x > 1.0 && x < 1.6, "a wall ahead shortens the step: {x}");
    let (went, turned, x, ..) = step(STRAIGHT, true, Some(0.1), false);
    assert_eq!((went, turned, x), (false, false, 0.0), "no room at all");
}

/// The 4 ft board of 3" cells with `cells` of `kind` (cell `i` spans `3 (i - 12)` to `3 (i - 11)` inches) and `walls`.
/// `solid` lists tier-grid cells (16 x 16 of 3", row-major, cell (8, 8) from the centre outward) as an intact building.
pub(super) fn piece_board(kind: i32, cells: &[[f64; 2]], walls: &[[[f64; 2]; 2]], solid: &[u16]) -> Terrain {
    let typed: Vec<[f64; 3]> = cells.iter().map(|c| [c[0], c[1], f64::from(kind)]).collect();
    let mut plain: crate::terrain::PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": typed, "sandbox": [], "walls": walls,
        "cell_params": {"table_size_feet": [4.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": IN2M},
    })).expect("plain terrain");
    if !solid.is_empty() {
        plain.tiers = Some(crate::terrain::TierGrid { nx: 16, nz: 16, cell_in: 3.0, level_in: vec![0.0; 256], ladders: vec![], stairs: vec![] });
        plain.solid_cells = solid.to_vec();
    }
    Terrain::build(&plain)
}

/// How far (inches) the block's centre moved along +z, and the lines its move logs.
fn advanced_on(st: &State, t: &Terrain, band_in: f64, z_in: f64) -> (f64, Vec<String>) {
    let to = [0.0, 0.0, (z_in * IN2M) as f32];
    let land = MoveRules { rules_epoch: NEW }.plain_move(st, t, 0, to, band_in, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
    let n = st.positions[0].len();
    let end = land.end[..n].iter().map(|p| f64::from(p[2])).sum::<f64>() / n as f64;
    let start = st.positions[0].iter().map(|p| p[2]).sum::<f64>() / n as f64;
    ((end - start) / IN2M, land.notes.lines.iter().map(|(_, text)| text.clone()).collect())
}

/// RED on main: the mover walks through a wall. It now stops short of it, at the furthest step the front rank clears, and
/// says why.
#[test]
fn a_block_stops_short_of_a_wall() {
    let st = table("aofr", 10);
    let wall = [[[-10.0 * IN2M, 4.0 * IN2M], [10.0 * IN2M, 4.0 * IN2M]]];
    let (moved_in, lines) = advanced_on(&st, &piece_board(0, &[], &wall, &[]), 6.0, 10.0);
    assert!((moved_in - 3.0).abs() < 1e-6, "{moved_in}");
    assert!(lines.iter().any(|l| l.starts_with("Terrain: ") && l.contains("may not cross a wall")), "{lines:?}");
}

/// RED on main: Difficult ground caps the block's whole move at 6", and it names itself.
#[test]
fn a_block_crossing_difficult_ground_moves_at_most_six_inches() {
    let st = table("aofr", 10);
    let forest = piece_board(crate::terrain::FOREST, &[[11.0, 13.0], [12.0, 13.0]], &[], &[]);
    let (moved_in, lines) = advanced_on(&st, &forest, 12.0, 20.0);
    assert!((moved_in - 6.0).abs() < 1e-6, "{moved_in}");
    assert!(lines.iter().any(|l| l == "Difficult Terrain: u moves at most 6\""), "{lines:?}");
}

/// RED: the line named the limit of a leg that was given up, 9" beside a way of 13". It belongs to the leg that was taken.
#[test]
fn a_block_that_never_came_to_the_wood_stops_short_of_it() {
    let mut st = table("aofr", 10);
    st.walk_start = 3.0.into();
    let limit = crate::acts::PENDING_EPOCH_START_STEP_LIMIT;
    let short = "Difficult Terrain: u stops short of it";
    // a wood from 2" and one from 14" before the front rank
    for (rules_epoch, row, went_in, said) in [(limit, 13.0, 9.0, "Difficult Terrain: u moves at most 9\" (6\" and the 3.0\" rolled)"),
        (limit - 1, 13.0, 6.0, "Difficult Terrain: u moves at most 6\""), (limit, 17.0, 13.125, short), (limit - 1, 17.0, 13.125, short)] {
        let forest = piece_board(crate::terrain::FOREST, &[[11.0, row], [12.0, row]], &[], &[]);
        let to = [0.0, 0.0, (20.0 * IN2M) as f32];
        let land = MoveRules { rules_epoch }.plain_move(&st, &forest, 0, to, 15.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert!((land.arc_in - went_in).abs() < 1e-3, "at {rules_epoch}, row {row}: {}", land.arc_in);
        assert!(land.arc_in <= land.budget_in, "{} of {}", land.arc_in, land.budget_in);
        assert_eq!(land.notes.lines, [("difficult_terrain", said.to_string())], "at {rules_epoch}, row {row}");
    }
}

/// RED: a way shorter than the limit still named it, though the block never came to the wood. The wood is in the lane of the walking
/// Hero, 6.5" ahead; a short wall 5.5" ahead lies under a flying model of the squad, which may cross it but not stand on it.
#[test]
fn a_block_held_by_a_wall_before_the_wood_names_no_limit() {
    use super::charge_reach::{put as stand, BASE_IN};
    let mut st = table("aofr", 5);
    // the rank's front at -0.5", the wood's squares 0.1" inside the Hero's base
    let (hero_x, z) = (BASE_IN / 2.0 - 0.1, -0.5 - BASE_IN / 2.0);
    stand(&mut st, 1, 1, 1, [hero_x, z], 0.0);
    st.regiment[1] = None;
    stand(&mut st, 0, 5, 5, [hero_x - 2.0 * BASE_IN, z], 0.0);
    let outer = (0..5).max_by(|&a, &b| st.positions[0][a][0].total_cmp(&st.positions[0][b][0])).unwrap();
    st.positions[0].remove(outer);
    (st.alive[0], st.attached, st.attached_to) = (4, std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    std::rc::Rc::make_mut(&mut st.radii)[..2].clone_from_slice(&[vec![BASE / 2.0; 4], vec![BASE / 2.0]]);
    super::charge_closing::flying(&mut st, 0);
    let under = hero_x - 2.0 * BASE_IN;
    let wall = [[[(under - 0.3) * IN2M, 5.0 * IN2M], [(under + 0.3) * IN2M, 5.0 * IN2M]]];
    let forest = piece_board(crate::terrain::FOREST, &[[12.0, 14.0]], &wall, &[]);
    let limit = crate::acts::PENDING_EPOCH_START_STEP_LIMIT;
    for rules_epoch in [limit, limit - 1] {
        let to = [(under * IN2M) as f32, 0.0, (30.0 * IN2M) as f32];
        let land = MoveRules { rules_epoch }.plain_move(&st, &forest, 0, to, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert!((land.arc_in - 4.5).abs() < 1e-3, "at {rules_epoch}: {} {:?}", land.arc_in, land.notes.lines);
        assert_eq!(land.notes.lines, [("difficult_terrain", "Difficult Terrain: u stops short of it".to_string()), ("terrain", "Terrain: u stops short - a model would stand on impassable terrain or on a wall".to_string())], "at {rules_epoch}");
    }
}

/// RED on main: an intact building is Impassable; the block stops short of it.
#[test]
fn a_block_stops_short_of_a_building() {
    let st = table("aofr", 10);
    let house = piece_board(0, &[], &[], &[151, 152]);
    let (moved_in, lines) = advanced_on(&st, &house, 12.0, 20.0);
    assert!(moved_in < 3.0, "the house starts 3\" ahead: {moved_in}");
    assert!(lines.iter().any(|l| l.starts_with("Terrain: ")), "{lines:?}");
}

/// RED: a joined Hero beside the block counts with his printed base. The square around his half diagonal stood 0.6" out
/// beyond a 25 x 50 mm base, so a legal end 1.2" from a neighbour or 0.1" inside the table was refused.
#[test]
fn a_hero_beside_the_block_counts_with_his_printed_base() {
    const SMALL: f64 = 0.020; // no whole number of these fits into the Hero's base, so he stands beside the block
    let (hero_w, hero_d) = (0.025, 0.050);
    // a block of ten on 20 mm bases, five wide, its frame centre `x` along the table, the Hero's front level with its own
    let at = |x: f64| {
        let mut st = table("aofr", 10);
        let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
        (list[0].base_w_mm, list[0].base_d_mm) = (20.0, 20.0);
        let mut hero = list[0].clone();
        (hero.base_w_mm, hero.base_d_mm) = (25.0, 50.0);
        roster.profile = vec![0, list.len(), 0, 0];
        list.push(hero);
        (st.roster, st.profiles) = (std::rc::Rc::new(roster), std::rc::Rc::new(Profiles { list, index: Default::default() }));
        (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![1], Vec::new(), Vec::new(), Vec::new()]), std::rc::Rc::new(vec![None, Some(0), None, None]));
        let frame = Block { centre: [x, 0.0, 0.0], facing_rad: 0.0, frontage: 5, start_frontage: 5, half_extents: [2.5 * SMALL, SMALL] };
        st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [x, 0.0, SMALL], frontage: 5, start_models: 10 });
        st.positions[0] = slot_offsets(&[[SMALL, SMALL]; 10], 5).into_iter().map(|l| frame.to_world(l)).collect();
        st.positions[1] = vec![frame.to_world([2.5 * SMALL + hero_w / 2.0, SMALL - hero_d / 2.0])];
        let radii = std::rc::Rc::make_mut(&mut st.radii);
        (radii[0], radii[1], radii[2]) = (vec![SMALL / 2.0; 10], vec![(hero_w / 2.0).hypot(hero_d / 2.0)], vec![IN2M]);
        st
    };
    // how far the printed base of the Hero reaches from the frame centre
    let reach = 2.5 * SMALL + hero_w;
    let ahead = |x: f64| Pose { centre: [x, 0.0, 3.0 * IN2M], facing_rad: 0.0 };

    let mut st = at(0.0);
    put(&mut st, 2, (reach + 2.2 * IN2M) / IN2M, 3.0);
    let near = check(&st, 0, "a", ahead(0.0), Mode::Advance, 6.0);
    assert!(near.is_ok(), "1.2\" from the neighbour: {near:?}");

    let edge = 36.0 * IN2M - reach - 0.1 * IN2M;
    let st = at(edge);
    let mv = check(&st, 0, "a", ahead(edge), Mode::Advance, 6.0).unwrap();
    let seams = crate::sim::Seams { rules_epoch: NEW, ..Default::default() };
    let inside = crate::regiment_terrain::block_terrain(&st, 0, "a", seams, &board(), &mv, 0.0).map(|_| ());
    assert!(inside.is_ok(), "0.1\" inside the table: {inside:?}");
}

/// Two ranks on each side. The objective requires a straight Rush, the enemy may face either way.
pub(super) fn menu_table(z: f64, yaw: f64, special: &[&str]) -> (State, crate::unit::UnitStatic) {
    use crate::state::{Objective, Weapon};
    let mut st = table("aofr", 10);
    st.command_epoch = crate::acts::PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH;
    super::charge_reach::put(&mut st, 2, 10, 5, [0., z], yaw);
    st.alive = vec![10, 0, 10, 0];
    for i in [1, 3] {
        st.positions[i].clear();
    }
    st.wounds = vec![vec![1; 10], vec![], vec![1; 10], vec![]];
    st.radii = std::rc::Rc::new(vec![vec![BASE / 2.; 10], vec![], vec![BASE / 2.; 10], vec![]]);
    st.objectives.push(Objective { pos: [0., 0., 4. * IN2M], owner: -1 });
    let mut list = st.profiles.list.clone();
    let p = &mut list[0];
    p.model_count = 10;
    p.wounds_max = vec![1; 10];
    p.special_rules = special.iter().map(|r| r.to_string()).collect();
    p.weapons = [("Bow", 24.), ("Sword", 0.)].map(|(name, range)| Weapon {
        name: name.into(), range, attacks: 1, count: 10, ap: 0, rules: vec![],
    }).to_vec();
    p.move_bands.advance = 6.;
    p.move_bands.rush = 12.;
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let us = crate::unit::UnitStatic::build_for(&mut reg, p, st.command_epoch);
    st.profiles = std::rc::Rc::new(Profiles { list, index: Default::default() });
    (st, us)
}

#[test]
fn menu_block_shooting_requires_the_front_and_immobile_never_walks() {
    for z in [9., -9.] {
        let (st, us) = menu_table(z, 180., &["Immobile"]);
        let rows = crate::menu::candidates(&st, &board(), &[us], 0);
        assert!(!rows.is_empty() && rows.iter().all(|c| c.kind == crate::sim::HOLD));
        assert_eq!(rows.iter().any(|c| c.shoot.as_deref() == Some("b")), z > 0.);
    }
}

#[test]
fn menu_block_walks_pass_the_door_and_a_sideways_rush_requires_quick_shot() {
    use crate::regiment_move::trace::preview;
    let t = board();
    for quick in [false, true] {
        let (st, mut us) = menu_table(-9., 0., &[]);
        us.quick_shot_active = quick;
        let seams = crate::io::Seams { rules_epoch: st.command_epoch, ..Default::default() };
        let path = |mode, rolled, to| preview(&st, 0, std::slice::from_ref(&us), &t, [36. * IN2M, 24. * IN2M], mode, rolled, &[to], None, seams).unwrap();
        let side = |x| path(Mode::Rush, 0., Pose { centre: [x * IN2M, 0., 0.], facing_rad: 0. });
        assert_eq!(side(6.).reason.is_none(), quick);
        assert!(side(6.1).reason.is_some());
        let rows = crate::menu::candidates(&st, &t, std::slice::from_ref(&us), 0);
        let mut seen = [false; 2];
        for row in rows {
            let (mode, band, index) = match row.kind {
                crate::sim::ADVANCE => (Mode::Advance, 6., 0),
                crate::sim::RUSH => (Mode::Rush, 12., 1),
                _ => continue,
            };
            let dest = row.dest.unwrap();
            let land = moved(&st, st.command_epoch, [dest[0] / IN2M, dest[2] / IN2M], band);
            let pose = pose_of(&land.end.iter().map(|p| p.map(f64::from)).collect::<Vec<_>>());
            assert_in_slots(&st, &land, pose, "computer walk");
            let reply = path(mode, band, pose);
            assert_eq!(reply.reason, None, "{dest:?}");
            seen[index] |= reply.spent_in > 0.;
        }
        assert_eq!(seen, [true; 2]);
    }
}
