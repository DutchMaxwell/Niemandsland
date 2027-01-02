//! `PENDING_EPOCH_AOFR_POST_MELEE_PIVOT` (AoF: Regiments Advanced Rules v3.6.1, Consolidation Moves, p.11; spec RG-24, RG-24b):
//! a block whose enemy is gone turns or moves as one block. Its owner names the pose, the computer faces the nearest living
//! enemy. Every case is a whole charge from the front that destroys "b"; "a" then stands flush before the empty place.
use super::charge_align::{duel, fight_asking};
use super::*;
use crate::activation::Input;
use crate::acts::PENDING_EPOCH_AOFR_POST_MELEE_PIVOT as NEW;
use crate::regiment::{block, Block};
use crate::terrain::Terrain;

const STAYS: &str = "Consolidation: a stays as it stands";

/// "a" after the charge, with `answer` to the question about its step (`None`: nobody is asked), and the log's lines about it.
fn after(epoch: u32, rules: &[&str], answer: Option<String>) -> (State, Vec<String>) {
    let ask = answer.map(|option| Input::Choice { id: "post_melee:a".into(), option });
    let (st, log) = fight_asking(duel("aofr", 0.0, 8.0, 180.0), epoch, rules, None, ask, |kind, _| if kind == "defense" { 1 } else { 6 });
    assert_eq!(st.alive[1], 0, "the target is destroyed: {log:#?}");
    (st, log.into_iter().filter(|l| l.starts_with("Consolidation") || l.contains("consolidates")).collect())
}

/// Where "a" stands when the question comes: it answered with its own pose.
fn before() -> Block {
    Block { centre: [0.0, 0.0, 0.05], facing_rad: std::f64::consts::PI, frontage: 5, start_frontage: 5, half_extents: [0.0625, 0.025] }
}

/// The table's answer for "a" turned by `deg` about its centre and moved by `x`, `z` inches: single precision, six decimals.
pub(super) fn pose(deg: f64, x: f64, z: f64) -> Option<String> {
    let b = Block { facing_rad: before().facing_rad + deg.to_radians(), centre: [x * IN2M, 0.0, before().centre[2] + z * IN2M], ..before() };
    let front = b.to_world([0.0, b.half_extents[1]]);
    Some(format!("pose:{:.6};{:.6},{:.6}", b.facing_rad as f32, front[0] as f32, front[2] as f32))
}

/// How far block "a" of `st` turned (degrees, clockwise seen from above negative) and moved (inches) from `before`.
pub(super) fn went(st: &State) -> [f64; 3] {
    let (a, b) = (before(), block(st, 0).unwrap());
    let turn = (b.facing_rad - a.facing_rad + std::f64::consts::PI).rem_euclid(std::f64::consts::TAU) - std::f64::consts::PI;
    for (p, slot) in st.positions[0].iter().zip(crate::regiment::slot_offsets(&[[0.025; 2]; 10], 5)) {
        let w = b.to_world(slot);
        assert!((p[0] - w[0]).hypot(p[2] - w[2]) < 1e-4, "every model stands in its slot: {p:?} {w:?}");
    }
    [turn.to_degrees(), (b.centre[0] - a.centre[0]) / IN2M, (b.centre[2] - a.centre[2]) / IN2M].map(|v| (v * 100.0).round() / 100.0 + 0.0)
}

#[test]
fn the_owner_turns_or_moves_the_block_or_leaves_it() {
    for (answer, want, line) in [
        (pose(120.0, 0.0, 0.0), [120.0, 0.0, 0.0], "Consolidation: a turns 120 degrees"),
        (pose(-90.0, 0.0, 0.0), [-90.0, 0.0, 0.0], "Consolidation: a turns 90 degrees"),
        (pose(0.0, 2.0, 0.0), [0.0, 2.0, 0.0], "Consolidation: a moves 2.0\""),
        (pose(0.0, 0.0, 3.0), [0.0, 0.0, 3.0], "Consolidation: a moves 3.0\""),
        (pose(0.0, 0.0, 0.0), [0.0, 0.0, 0.0], STAYS),
        // the last digits of a rounded answer are neither a turn nor a move
        (pose(0.05, 2.0, 0.0), [0.0, 2.0, 0.0], "Consolidation: a moves 2.0\""),
        (pose(90.0, 0.005, 0.0), [90.0, 0.0, 0.0], "Consolidation: a turns 90 degrees"),
    ] {
        let (st, said) = after(NEW, &[], answer.clone());
        assert_eq!(went(&st), want, "{answer:?}");
        assert!(said.len() == 1 && said[0].starts_with(line), "{answer:?}: {said:?}");
        assert_eq!(st.regiment[0].unwrap().frontage, 5);
    }
}

/// Nobody is asked, or the owner leaves it to the core: the block turns toward "c", which stands 30" to its left.
#[test]
fn the_computer_faces_the_nearest_living_enemy() {
    for answer in [None, Some("auto".to_string())] {
        let (st, said) = after(NEW, &[], answer);
        let [turn, x, z] = went(&st);
        assert!((turn + 86.0).abs() < 1.0 && x == 0.0 && z == 0.0, "{turn} {x} {z}");
        assert_eq!(said, ["Consolidation: a turns 86 degrees"]);
    }
}

/// One epoch below, the models consolidate as they always did: toward the enemy, and the line is the old one.
#[test]
fn one_epoch_below_the_models_consolidate_up_to_three_inches() {
    let (_, said) = after(NEW - 1, &[], None);
    assert!(said.len() == 1 && said[0].contains("consolidates up to 3\""), "{said:?}");
}

/// There the owner sets the models down one by one, and no two of them on one spot.
#[test]
#[should_panic(expected = "illegal post-melee position (overlap)")]
fn one_epoch_below_no_model_is_set_down_on_its_neighbour() {
    let next_to = before().to_world(crate::regiment::slot_offsets(&[[0.025; 2]; 10], 5)[1]);
    after(NEW - 1, &[], Some(format!("0:{:.6},0,{:.6}", next_to[0], next_to[2])));
}

#[test]
#[should_panic(expected = "[\"3\", \"consolidate\", \"block\"]")]
fn the_question_says_that_a_block_steps() {
    after(NEW, &[], Some(String::new()));
}

#[test]
#[should_panic(expected = "after a melee a block turns or moves, never both")]
fn an_answer_that_turns_and_moves_is_refused() {
    after(NEW, &[], pose(45.0, 1.0, 0.0));
}

#[test]
#[should_panic(expected = "after a melee a block moves up to 3")]
fn an_answer_four_inches_off_is_refused() {
    after(NEW, &[], pose(0.0, 0.0, 4.0));
}

#[test]
#[should_panic(expected = "is no place for a block")]
fn an_answer_for_single_models_is_refused() {
    after(NEW, &[], Some("0:0.1,0,0.1".into()));
}

/// `n` living models of "a" in their slots behind the front edge it has in `before`, "b" destroyed, "c" and "d" far away.
pub(super) fn standing(n: usize) -> State {
    let mut st = duel("aofr", 0.0, 0.0, 180.0);
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: before().facing_rad, anchor: before().to_world([0.0, 0.025]), frontage: 5, start_models: 10 });
    (st.alive[0], st.alive[1], st.positions[1], st.wounds) = (n as i64, 0, Vec::new(), vec![vec![1; n], Vec::new(), vec![1; 10], vec![1; 10]]);
    st.positions[0] = vec![[0.0; 3]; n];
    let b = block(&st, 0).unwrap();
    st.positions[0] = crate::regiment::slot_offsets(&vec![[0.025; 2]; n], 5).into_iter().map(|l| b.to_world(l)).collect();
    (st.player, st.round) = (vec![0, 1, 1, 1], 2);
    st
}

/// The step by itself, "a" as in `st`: `answer` as above, or the computer's own; `faces` = its Dangerous test, `active`: the melee
/// was in the activation of "a", else in the one of the unit it destroyed.
fn step(t: &Terrain, mut st: State, answer: Option<String>, faces: Vec<u8>, active: bool) -> (State, ShootResult, Tray) {
    let us = UnitStatic { name: "a".into(), model_count: 10, wounds_max: vec![1; 10], ..UnitStatic::default() };
    let mut tray = Tray::supplied(vec![faces]);
    let key = st.roster.keys[0].clone();
    if answer.is_some() { tray.offer_free(format!("post_melee:{key}"), answer); }
    let mut shot = ShootResult::default();
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, movement: true, ..Seams::default() };
    let (si, ti) = if active { (0, 1) } else { (1, 0) };
    consolidate_after_melee(&mut st, &vec![us; 4], Cover::Board(t), seams, si, ti, Some((&mut tray, &mut shot)));
    (st, shot, tray)
}

fn alone(t: &Terrain, answer: Option<String>, immobile: bool, active: bool) -> (State, ShootResult, Vec<String>) {
    let mut st = standing(10);
    if immobile {
        let mut list = st.profiles.list.clone();
        list.iter_mut().for_each(|p| p.special_rules = vec!["Immobile".into()]);
        st.profiles = Rc::new(Profiles { list, index: Default::default() });
    }
    let (st, shot, tray) = step(t, st, answer, vec![6; 10], active);
    let said = tray.all_lines().into_iter().map(|l| l.text).collect();
    (st, shot, said)
}

/// One survivor that turns about its own centre leaves its base where it was: only the pose in its landing tells the table. The
/// computer's turn says it too, in both activations; a block that stays as it stands lands no pose.
#[test]
fn a_turn_in_place_reaches_the_table_as_a_pose() {
    let t = crate::mv::step::tests::board(vec![]);
    for (n, active) in [(1, true), (1, false), (10, false)] {
        let start = standing(n);
        let b = block(&start, 0).unwrap();
        let answer = |deg: f64| {
            let b = Block { facing_rad: b.facing_rad + deg.to_radians(), ..b };
            let front = b.to_world([0.0, b.half_extents[1]]);
            Some(format!("pose:{:.6};{:.6},{:.6}", b.facing_rad as f32, front[0] as f32, front[2] as f32))
        };
        for (answer, turns) in [(answer(90.0), true), (None, true), (answer(0.0), false)] {
            let (st, _, tray) = step(&t, start.clone(), answer.clone(), Vec::new(), active);
            let poses: Vec<_> = tray.landings_upto(usize::MAX).into_iter().filter(|l| l.pose.is_some()).collect();
            assert_eq!(poses.len(), usize::from(turns), "{n} models, {answer:?}, own activation {active}");
            let Some(landed) = poses.first() else { continue };
            assert_eq!((landed.unit, landed.pose, &landed.moved_to), (0, st.regiment[0], &st.positions[0]));
            assert!((st.regiment[0].unwrap().facing_rad - b.facing_rad).abs() > 1.0, "{answer:?}");
            let same = st.positions[0].iter().zip(&start.positions[0]).all(|(p, q)| (p[0] - q[0]).hypot(p[2] - q[2]) < 1e-6);
            assert_eq!(same, n == 1, "one base stays where it was, ten do not");
        }
    }
}

/// A move over Dangerous ground that costs a model: the block's new place reaches the table before the wound that names a spot in it.
#[test]
fn the_new_place_lands_before_the_wounds_of_the_move() {
    let mut faces = vec![6; 10];
    faces[0] = 1;
    let start = standing(10);
    let (st, _, tray) = step(&crate::mv::step::tests::dangerous_board(), start.clone(), pose(0.0, 2.0, 0.0), faces, false);
    let landings = tray.landings_upto(usize::MAX);
    assert_eq!((st.alive[0], crate::landing::wounds_name_their_spots(&start, &landings)), (9, 1), "{landings:#?}");
    assert!(landings[0].pose.is_some() && landings[0].models.is_empty(), "{landings:#?}");
}

/// Dangerous ground: a move over it tests the unit and counts as a move; a turn on it does neither. In the enemy's activation
/// the move keeps the unit's own "has not moved".
#[test]
fn a_move_tests_dangerous_ground_and_a_turn_does_not() {
    let t = crate::mv::step::tests::dangerous_board();
    let tests = |shot: &ShootResult| shot.log.iter().filter(|l| l.starts_with("Dangerous terrain: a takes one test for the whole unit (10 dice)")).count();
    let (st, shot, said) = alone(&t, pose(0.0, 2.0, 0.0), false, true);
    assert_eq!((went(&st)[1], tests(&shot), st.act_moved_round[0] == 2), (2.0, 1, true), "{said:?}");
    let (st, shot, said) = alone(&t, pose(0.0, 2.0, 0.0), false, false);
    assert_eq!((went(&st)[1], tests(&shot), st.moved_round[0], st.act_moved_round[0] == 2), (2.0, 1, 2, false), "{said:?}");
    let (st, shot, said) = alone(&t, pose(90.0, 0.0, 0.0), false, true);
    assert_eq!((went(&st)[0], tests(&shot), st.act_moved_round[0] == 2), (90.0, 0, false), "{said:?}");
}

/// An Immobile block neither turns nor moves after a melee, whoever plays it.
#[test]
fn an_immobile_block_of_the_computer_stays() {
    let (st, shot, said) = alone(&crate::mv::step::tests::board(vec![]), None, true, true);
    assert_eq!(went(&st), [0.0; 3]);
    assert_eq!(said, ["Consolidation: a: Immobile - neither turns nor moves after a melee"]);
    assert_eq!(shot.log, said, "the engine's log says the same");
}
