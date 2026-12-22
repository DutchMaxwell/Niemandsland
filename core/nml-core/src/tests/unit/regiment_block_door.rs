//! `PENDING_EPOCH_AOFR_BLOCK_MOVE` (AoF: Regiments Advanced Rules v3.6.1, pp.7-8, General Movement, Pivoting): from the
//! epoch the move door checks a regiment's drop that names its end pose as one block, runs each straight leg through the
//! per-model gates, caps the whole move at 6" once a leg crosses Difficult terrain and keeps every model on the table
//! on its legs and at the end (the pivot is not checked against the edge). One epoch below, the pose is ignored and the
//! placed models are checked as before.
use crate::activation::{check_move, BlockPose, Check, Drop};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as NEW;
use crate::io::Seams;
use crate::sim::{ADVANCE, RUSH};
use crate::terrain::{PlainTerrain, Terrain};
use crate::unit::UnitStatic;
use crate::IN2M;

const OLD: u32 = NEW - 1;
const BASE: f64 = 0.025;

/// Unit 0 as a 10-model block on 25 mm bases, five wide, its frame centre at `(x, z)` inches facing +z; units 1-3 are
/// discs parked off the block's way. Moves 6" Advance and 12" Rush.
fn table(x_in: f64, z_in: f64) -> crate::state::State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    list[0].move_bands = crate::state::MoveBands { advance: 6.0, rush: 12.0, ..Default::default() };
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    let anchor = [x_in * IN2M, 0.0, z_in * IN2M + BASE];
    st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: 0.0, anchor, frontage: 5, start_models: 10 }), None, None, None];
    st.positions[0] = vec![[0.0; 3]; 10];
    let b = crate::regiment::block(&st, 0).unwrap();
    st.positions[0] = (0..10).map(|i| b.to_world([b.half_extents[0] - BASE * ((i % 5) as f64 + 0.5), b.half_extents[1] - BASE * ((i / 5) as f64 + 0.5)])).collect();
    st.alive[0] = 10;
    // the fixture's unit 1 is unit 0's joined Hero: this block stands alone
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    for v in 1..4 {
        st.positions[v] = vec![[(-20.0 + 2.5 * v as f64) * IN2M, 0.0, -20.0 * IN2M]];
    }
    st
}

/// A 4 ft x 4 ft table of 3" cells, board-centred; `forest` paints those `[x, z]` cells (the type grid spans the
/// table's diagonal, 24 cells: cell `i` spans `3 (i - 12)` to `3 (i - 11)` inches).
fn board(forest: &[[f64; 2]]) -> Terrain {
    let cells: Vec<[f64; 3]> = forest.iter().map(|c| [c[0], c[1], f64::from(crate::terrain::FOREST)]).collect();
    let p: PlainTerrain = serde_json::from_value(serde_json::json!({"cells": cells, "sandbox": [],
        "cell_params": {"table_size_feet": [4.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0,
            "inches_to_meters": IN2M}})).unwrap();
    Terrain::build(&p)
}

/// The block's end pose: its frame centre at `(x, z)` inches facing `deg`, as the table sends it (the front edge).
fn pose(x_in: f64, z_in: f64, deg: f64) -> BlockPose {
    let (s, c) = deg.to_radians().sin_cos();
    BlockPose { anchor: [x_in * IN2M + s * BASE, 0.0, z_in * IN2M + c * BASE], facing_rad: deg.to_radians() }
}

fn go(st: &crate::state::State, t: &Terrain, epoch: u32, mode: i64, placed: Vec<[f64; 3]>, to: BlockPose) -> Check {
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    check_move(&statics, st, 0, seams, t, &Drop { mode, placed, pose: Some(to), ..Default::default() }, true)
}

/// Every model `dx, dz` inches from where it stands (the old door's reading of a translated drop).
fn shifted(st: &crate::state::State, dx: f64, dz: f64) -> Vec<[f64; 3]> {
    st.positions[0].iter().map(|p| [p[0] + dx * IN2M, p[1], p[2] + dz * IN2M]).collect()
}

fn refused(c: Check) -> String {
    match c {
        Check::Refused { reason } => reason,
        ok => panic!("expected a refusal, got {ok:?}"),
    }
}

/// RED on main: the old leg checks each model's own 2" and passes a sideways Rush; the block leg refuses it.
#[test]
fn a_sideways_rush_passes_the_old_leg_and_the_block_leg_refuses_it() {
    let (st, t) = (table(0.0, 0.0), board(&[]));
    assert!(matches!(go(&st, &t, OLD, RUSH, shifted(&st, 2.0, 0.0), pose(2.0, 0.0, 0.0)), Check::Ok { .. }));
    assert!(refused(go(&st, &t, NEW, RUSH, shifted(&st, 2.0, 0.0), pose(2.0, 0.0, 0.0))).contains("Rush moves ahead only"));
}

/// Ahead, pivot, ahead: legal, and the pivot names itself in the battle log.
#[test]
fn an_advance_with_a_pivot_logs_the_pivot() {
    let (st, t) = (table(0.0, 0.0), board(&[]));
    let (s, c) = 60f64.to_radians().sin_cos();
    let lines = match go(&st, &t, NEW, ADVANCE, vec![], pose(3.0 * s, 3.0 + 3.0 * c, 60.0)) {
        Check::Ok { lines } => lines,
        refused => panic!("{refused:?}"),
    };
    assert!(lines.iter().any(|l| l.rule == "pivot" && l.text == "Pivot: Block turns 60 degrees (Advance: up to 90)"), "{lines:?}");
}

/// A leg through a forest caps the whole move at 6": one 9" leg through it is refused by the per-model gate; 3" through
/// it, a pivot and 4" more are refused by the whole-move cap, though each leg is under 6"; 5" through it and 9" on an
/// open table pass.
#[test]
fn a_leg_through_difficult_terrain_caps_the_whole_move_at_six_inches() {
    let st = table(0.0, -9.0);
    // cells 11 and 12 span x -3" to 3", cell 10 spans z -6" to -3": every leg of the block crosses it
    let forest = board(&[[11.0, 10.0], [12.0, 10.0]]);
    assert!(refused(go(&st, &forest, NEW, RUSH, vec![], pose(0.0, 0.0, 0.0))).contains("the Rush allowance is 6.0\" in Difficult terrain"));
    let why = refused(go(&st, &forest, NEW, RUSH, vec![], pose(4.0, -6.0, 90.0)));
    assert!(why.contains("the block moved 7.0\" - Difficult terrain caps the whole move at 6\""), "{why}");
    assert!(matches!(go(&st, &forest, NEW, RUSH, vec![], pose(0.0, -4.0, 0.0)), Check::Ok { .. }));
    assert!(matches!(go(&st, &board(&[]), NEW, RUSH, vec![], pose(0.0, 0.0, 0.0)), Check::Ok { .. }));
}

/// No part of a model ever leaves the table on a leg or at the end; a pivot whose corners swing past the edge but end
/// inside is no movement and passes (lead reading L18).
#[test]
fn a_block_never_leaves_the_table_but_its_pivot_may_swing_past_the_edge() {
    let t = board(&[]);
    // 10 models, 5 wide: half width 2.46", half depth 0.98", corner 2.65"
    let st = table(0.0, 20.0);
    assert!(refused(go(&st, &t, NEW, RUSH, vec![], pose(0.0, 23.5, 0.0))).contains("no part of a model may ever leave the table"));
    assert!(matches!(go(&st, &t, NEW, RUSH, vec![], pose(0.0, 23.0, 0.0)), Check::Ok { .. }), "front edge at 23.98in");
    let edge = table(0.0, 21.4);
    assert!(matches!(go(&edge, &t, NEW, ADVANCE, vec![], pose(0.0, 21.4, 90.0)), Check::Ok { .. }), "the corners swing to 24.05in: {:?}", go(&edge, &t, NEW, ADVANCE, vec![], pose(0.0, 21.4, 90.0)));
    let off = table(0.0, 22.0);
    assert!(refused(go(&off, &t, NEW, ADVANCE, vec![], pose(0.0, 22.0, 90.0))).contains("leave the table"), "ends at 24.46in");
}
