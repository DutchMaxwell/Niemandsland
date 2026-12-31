//! AoF: Regiments v3.6.1, General Movement: a unit comes within 1" of another unit only when it charges. A block that
//! already stands closer (after a melee, or because somebody charged up beside it) may stay, turn or step away: only
//! coming closer than it stood is refused.
use super::{tests::intent, *};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as BLOCK;
use crate::sim::tests::volley_landings::volley_line;
use crate::{regiment::block, regiment::rects_gap_m, regiment::Block, regiment_move::standing_rects, state::RegimentPose};

const IN: f64 = INCHES_TO_METERS;
/// The block's front edge and its centre on the table (metres).
const FRONT: f64 = 0.1125;
const CENTRE_Z: f64 = 0.1;

/// A block of two 25 mm models at (0.3, 0.1) facing +Z, nobody joined, and the unit `v` (1: a friend, 2: the enemy the
/// volley is aimed at) `gap_in` inches in front of it. The enemy stands 12" off unless it is `v`.
fn close(v: usize, gap_in: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = volley_line();
    let profile = &mut std::rc::Rc::get_mut(&mut st.profiles).unwrap().list[0];
    profile.game_system = "aofr".into();
    (profile.base_w_mm, profile.base_d_mm) = (25.0, 25.0);
    statics[0].name = "Guard".into();
    statics[0].model_count = 2;
    (st.wounds[0], st.alive[0]) = (vec![1; 2], 2);
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 2];
    st.positions[0] = vec![[0.2875, 0.0, CENTRE_Z], [0.3125, 0.0, CENTRE_Z]];
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.3, 0.0, FRONT], frontage: 2, start_models: 2 });
    st.positions[1] = vec![[1.0, 0.0, -0.5]];
    st.positions[2] = vec![[0.3, 0.0, CENTRE_Z + 12.0 * IN], [0.33, 0.0, CENTRE_Z + 12.0 * IN]];
    near(&mut st, v, [0.3, FRONT + gap_in * IN + 0.0125]);
    (st, statics)
}

/// Unit `v` as discs of half a 25 mm base, its first one at `[x, z]`.
fn near(st: &mut State, v: usize, [x, z]: [f64; 2]) {
    let n = st.positions[v].len();
    std::rc::Rc::make_mut(&mut st.radii)[v] = vec![0.0125; n];
    st.positions[v] = (0..n).map(|i| [x + 0.03 * i as f64, 0.0, z]).collect();
}

fn gap_in(st: &State, v: usize) -> f64 {
    rects_gap_m(&standing_rects(st, 0), st, v) / IN
}

fn table() -> Terrain {
    Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN },
        ..Default::default()
    })
}

fn seams() -> Seams {
    Seams { rules_epoch: BLOCK, tray_exact: true, hero_attach: true, ..Default::default() }
}

/// The block turned by `deg` about its centre and then walked `ahead` inches.
fn placed(st: &State, deg: f64, ahead: f64) -> (Vec<[f64; 3]>, BlockPose) {
    let from = block(st, 0).unwrap();
    let centre = [from.centre[0], from.centre[1], from.centre[2] + ahead * IN];
    let to = Block { centre, facing_rad: from.facing_rad + deg.to_radians(), ..from };
    let at = st.positions[0].iter().map(|p| to.to_world(from.to_local(*p))).collect();
    (at, BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None })
}

/// The door's answer to the drop, and the activation that follows it with a shot at "b".
fn play(st: &State, statics: &[UnitStatic], declared: i64, at: Vec<[f64; 3]>, pose: BlockPose) -> (Check, ActStep) {
    let drop = Drop { mode: declared, placed: at.clone(), pose: Some(pose), ..Default::default() };
    let check = check_move(statics, st, 0, seams(), &table(), &drop, true);
    let order = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }, intent(declared, Some("b"))];
    (check, step_activation(statics, st, "a", &table(), seams(), &order, true))
}

#[track_caller]
fn fires(st: &State, statics: &[UnitStatic], declared: i64, (at, pose): (Vec<[f64; 3]>, BlockPose)) {
    let (check, step) = play(st, statics, declared, at, pose);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
    assert!(matches!(step, ActStep::NeedRoll { kind: "attack", .. }), "the volley is rolled: {step:?}");
}

/// The door takes the drop. (A volley after a move needs sight rows this fixture does not carry.)
#[track_caller]
fn allowed(st: &State, statics: &[UnitStatic], declared: i64, (at, pose): (Vec<[f64; 3]>, BlockPose)) {
    let (check, _) = play(st, statics, declared, at, pose);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
}

#[track_caller]
fn refused(st: &State, statics: &[UnitStatic], declared: i64, (at, pose): (Vec<[f64; 3]>, BlockPose), why: &str) {
    let (check, _) = play(st, statics, declared, at, pose);
    assert!(format!("{check:?}").contains(why), "{check:?}");
}

#[test]
fn a_block_that_stands_close_may_stay_and_shoot() {
    for v in [2, 1] {
        let (st, statics) = close(v, 0.5);
        assert!((gap_in(&st, v) - 0.5).abs() < 0.02, "{}", gap_in(&st, v));
        fires(&st, &statics, ADVANCE, placed(&st, 0.0, 0.0));
    }
}

#[test]
fn a_block_that_stands_close_may_turn_in_place_where_that_brings_it_no_closer() {
    for v in [2, 1] {
        let (st, statics) = close(v, 0.5);
        fires(&st, &statics, HOLD, placed(&st, 180.0, 0.0));
        // a quarter turn swings the long side toward the neighbour
        refused(&st, &statics, HOLD, placed(&st, 90.0, 0.0), "never within 1");
    }
}

#[test]
fn a_block_that_stands_close_may_step_back_and_stop_within_an_inch() {
    for v in [2, 1] {
        let (st, statics) = close(v, 0.5);
        allowed(&st, &statics, ADVANCE, placed(&st, 0.0, -0.3));
        refused(&st, &statics, ADVANCE, placed(&st, 0.0, 0.2), "never within 1");
        refused(&st, &statics, ADVANCE, placed(&st, 0.0, 0.6), "would end on");
    }
}

#[test]
fn a_block_that_stands_close_to_one_unit_comes_within_an_inch_of_no_other() {
    for v in [2, 1] {
        let (mut st, statics) = close(v, 0.5);
        // unit 3, 2" behind the block: a step of 1.1" back would leave it 0.9" away
        let back = CENTRE_Z - 0.0125;
        near(&mut st, 3, [0.2875, back - 2.0 * IN - 0.0125]);
        assert!((gap_in(&st, 3) - 2.0).abs() < 0.02, "{}", gap_in(&st, 3));
        refused(&st, &statics, ADVANCE, placed(&st, 0.0, -1.1), "never within 1");
    }
}

/// The neighbour is one unit with its joined Hero: a step back that nears the Hero but keeps farther from the unit than the
/// block stood is a step away.
#[test]
fn a_joined_hero_is_part_of_the_neighbour_the_block_steps_away_from() {
    let (mut st, statics) = close(2, 0.5);
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![], vec![], vec![3], vec![]]), std::rc::Rc::new(vec![None, None, None, Some(2)]));
    near(&mut st, 3, [0.2875, CENTRE_Z - 0.0125 - 1.2 * IN - 0.0125]);
    allowed(&st, &statics, ADVANCE, placed(&st, 0.0, -0.3));
    refused(&st, &statics, ADVANCE, placed(&st, 0.0, -0.9), "never within 1");
}

/// As the computer does it: a goal behind the block, `block_landing` finds no better place and answers with the pose it
/// stands in, and the activation's volley is fired from there.
#[test]
fn the_computers_held_block_keeps_its_shots() {
    let (st, statics) = close(2, 0.5);
    let goal = [0.3_f32, 0.0, (CENTRE_Z - 6.0 * IN) as f32];
    let land = crate::mv::block::block_landing(&st, &table(), 0, goal, 6.0, BLOCK).expect("a landing");
    let (_, pose) = land.pose.expect("a block's pose");
    let at = land.end.iter().map(|&p| p.map(f64::from)).collect();
    assert!((pose.anchor[2] - FRONT).abs() < 1e-6 && pose.facing_rad == 0.0, "it holds: {pose:?}");
    fires(&st, &statics, ADVANCE, (at, BlockPose { anchor: pose.anchor, facing_rad: pose.facing_rad, ranks: None, walk: None }));
}
