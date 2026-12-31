//! `PENDING_EPOCH_AOFR_BLOCK_MOVE` (AoF: Regiments Advanced Rules v3.6.1, pp.7-8, General Movement, Pivoting): from the
//! epoch the move door checks a regiment's drop that names its end pose as one block, runs each straight leg through the
//! per-model gates, caps the whole move at 6" once a leg crosses Difficult terrain and keeps every model on the table
//! on its legs and at the end (the pivot is not checked against the edge). One epoch below, the pose is ignored and the
//! placed models are checked as before.
use crate::activation::{check_move, step_activation, ActStep, BlockPose, Check, Drop, Input};
use crate::regiment_move::{check, Mode, Pose};
use crate::state::State;
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as NEW;
use crate::io::Seams;
use crate::sim::{ADVANCE, HOLD, RUSH};
use crate::terrain::{PlainTerrain, Terrain};
use crate::unit::UnitStatic;
use crate::IN2M;

const OLD: u32 = NEW - 1;
const BASE: f64 = 0.025;

/// Unit 0 as a 10-model block on 25 mm bases, five wide, its frame centre at `(x, z)` inches facing +z; units 1-3 are
/// discs parked off the block's way. Moves 6" Advance and 12" Rush.
fn table(x_in: f64, z_in: f64) -> crate::state::State {
    table_facing(x_in, z_in, 0.0)
}

fn table_facing(x_in: f64, z_in: f64, deg: f64) -> crate::state::State {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    let BlockPose { anchor, facing_rad, .. } = pose(x_in, z_in, deg);
    st.regiment = vec![Some(crate::state::RegimentPose { facing_rad, anchor, frontage: 5, start_models: 10 }), None, None, None];
    st.positions[0] = vec![[0.0; 3]; 10];
    let b = crate::regiment::block(&st, 0).unwrap();
    st.positions[0] = (0..10).map(|i| b.to_world([b.half_extents[0] - BASE * ((i % 5) as f64 + 0.5), b.half_extents[1] - BASE * ((i / 5) as f64 + 0.5)])).collect();
    st.alive[0] = 10;
    // the step looks units up by their roster key
    let keys = st.roster.keys.clone();
    st.roster = std::rc::Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0; 4] });
    st.bands[0] = crate::state::Bands { advance: 6.0, rush: 12.0, ..Default::default() };
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![BASE / 2.0; 10];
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
    painted(crate::terrain::FOREST, forest, |_| {})
}

/// `board` with `cells` of type `kind`, and `more` laid on the plain terrain before it is built.
fn painted(kind: i32, cells: &[[f64; 2]], more: impl Fn(&mut PlainTerrain)) -> Terrain {
    let cells: Vec<[f64; 3]> = cells.iter().map(|c| [c[0], c[1], f64::from(kind)]).collect();
    let mut p: PlainTerrain = serde_json::from_value(serde_json::json!({"cells": cells, "sandbox": [],
        "cell_params": {"table_size_feet": [4.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0,
            "inches_to_meters": IN2M}})).unwrap();
    more(&mut p);
    Terrain::build(&p)
}

/// The block's end pose: its frame centre at `(x, z)` inches facing `deg`, as the table sends it (the front edge).
fn pose(x_in: f64, z_in: f64, deg: f64) -> BlockPose {
    let (s, c) = deg.to_radians().sin_cos();
    BlockPose { anchor: [x_in * IN2M + s * BASE, 0.0, z_in * IN2M + c * BASE], facing_rad: deg.to_radians(), ranks: None, walk: None }
}

fn go(st: &crate::state::State, t: &Terrain, epoch: u32, mode: i64, placed: Vec<[f64; 3]>, to: BlockPose) -> Check {
    enforced(st, t, epoch, mode, placed, to, true)
}

fn enforced(st: &crate::state::State, t: &Terrain, epoch: u32, mode: i64, placed: Vec<[f64; 3]>, to: BlockPose, enforce: bool) -> Check {
    ruled(UnitStatic::default(), st, t, epoch, mode, placed, to, enforce)
}

#[allow(clippy::too_many_arguments)]
fn ruled(rules: UnitStatic, st: &crate::state::State, t: &Terrain, epoch: u32, mode: i64, placed: Vec<[f64; 3]>, to: BlockPose, enforce: bool) -> Check {
    let statics = vec![UnitStatic { name: "Block".into(), ..rules }];
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    check_move(&statics, st, 0, seams, t, &Drop { mode, placed, pose: Some(to), ..Default::default() }, enforce)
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

/// Quick Shot in AoF: Regiments (`PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH`): a Rush may move sideways or back, up to half.
#[test]
fn a_quick_shot_block_may_rush_sideways_or_back_up_to_half_from_its_epoch() {
    const QS: u32 = crate::acts::PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH;
    let quick = || UnitStatic { quick_shot_active: true, ..Default::default() };
    let (st, t) = (table(0.0, 0.0), board(&[]));
    let rush = |rules: UnitStatic, epoch: u32, x: f64, z: f64| ruled(rules, &st, &t, epoch, RUSH, shifted(&st, x, z), pose(x, z, 0.0), true);
    let lines = |c: Check| match c {
        Check::Ok { lines } => lines,
        refused => panic!("{refused:?}"),
    };
    let side = lines(rush(quick(), QS, 4.0, 0.0));
    assert!(side.iter().any(|l| l.rule == "quick_shot" && l.text == "Quick Shot: Block rushes sideways or back, up to half its move"), "{side:?}");
    assert!(matches!(rush(quick(), QS, 0.0, -6.0), Check::Ok { .. }), "straight back at half of 12\"");
    assert!(refused(rush(quick(), QS, 7.0, 0.0)).contains("half"), "past half the Rush move");
    assert!(lines(rush(quick(), QS, 0.0, 9.0)).iter().all(|l| l.rule != "quick_shot"), "ahead names nothing");
    assert!(refused(rush(quick(), QS - 1, 4.0, 0.0)).contains("Rush moves ahead only"), "one epoch below");
    assert!(refused(rush(UnitStatic::default(), QS, 4.0, 0.0)).contains("Rush moves ahead only"), "without Quick Shot");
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

/// A leg through a forest caps the whole move at 6": one 9" leg through it is refused, and so are 3" through it, a pivot
/// and 4" more, though each leg is under 6"; 5" through it and 9" on an open table pass.
#[test]
fn a_leg_through_difficult_terrain_caps_the_whole_move_at_six_inches() {
    let st = table(0.0, -9.0);
    // cells 11 and 12 span x -3" to 3", cell 10 spans z -6" to -3": every leg of the block crosses it
    let forest = board(&[[11.0, 10.0], [12.0, 10.0]]);
    assert_eq!(refused(go(&st, &forest, NEW, RUSH, vec![], pose(0.0, 0.0, 0.0))), "Block: the block moved 9.0\" - the Rush allowance is 6.0\" in Difficult terrain.");
    assert_eq!(refused(go(&st, &forest, NEW, RUSH, vec![], pose(4.0, -6.0, 90.0))), "Block: the block moved 7.0\" - the Rush allowance is 6.0\" in Difficult terrain.");
    assert!(matches!(go(&st, &forest, NEW, RUSH, vec![], pose(0.0, -4.0, 0.0)), Check::Ok { .. }));
    assert!(matches!(go(&st, &board(&[]), NEW, RUSH, vec![], pose(0.0, 0.0, 0.0)), Check::Ok { .. }));
}

/// From 199 Strider names itself when it made the difference: past 6" on a way through Difficult terrain, model by model
/// and as a block. A move of 6" or less, open ground, a flyer and one epoch below say nothing.
#[test]
fn strider_names_itself_when_it_carried_a_move_past_the_difficult_cap() {
    let with = |rules: &[&str]| {
        let mut st = table(0.0, -9.0);
        let mut list = st.profiles.list.clone();
        list[0].special_rules = rules.iter().map(|r| r.to_string()).collect();
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
        st
    };
    let (strider, forest, now) = (with(&["Strider"]), board(&[[11.0, 10.0], [12.0, 10.0]]), crate::acts::CURRENT_RULES_EPOCH);
    let said = |c: Check| match c {
        Check::Ok { lines } => lines.into_iter().filter(|l| l.rule == "strider").map(|l| l.text).collect::<Vec<_>>(),
        refused => panic!("expected a legal move, got {refused:?}"),
    };
    let loose = |st: &State, t: &Terrain, epoch: u32, dz: f64| {
        let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
        let drop = Drop { mode: RUSH, placed: shifted(st, 0.0, dz), ..Default::default() };
        said(check_move(&statics, st, 0, Seams { rules_epoch: epoch, ..Seams::default() }, t, &drop, true))
    };
    let line = ["Strider: Block moves 9.0\" through Difficult terrain, not held to 6\""];
    let none = Vec::<String>::new();
    assert_eq!(loose(&strider, &forest, now, 9.0), line);
    assert_eq!(said(go(&strider, &forest, NEW, RUSH, vec![], pose(0.0, 0.0, 0.0))), line);
    assert_eq!(loose(&strider, &forest, now, 6.0), none);
    assert_eq!(loose(&strider, &board(&[]), now, 9.0), none);
    assert_eq!(loose(&with(&["Strider", "Flying"]), &forest, now, 9.0), none);
    assert_eq!(loose(&strider, &forest, now - 1, 9.0), none);
}

/// Enforce off: a move whose allowance is 6" anyway was spared nothing, so Strider stays silent. And a Strider joined Hero
/// does not speak for a block whose unit lacks the rule.
#[test]
fn strider_is_silent_where_the_allowance_was_never_above_the_cap() {
    let now = crate::acts::CURRENT_RULES_EPOCH;
    let mut st = table(0.0, -9.0);
    let mut list = st.profiles.list.clone();
    list[0].special_rules = vec!["Strider".into()];
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    let rules = |c: Check| match c {
        Check::Ok { lines } => lines.into_iter().map(|l| l.rule).collect::<Vec<_>>(),
        refused => panic!("enforce off accepts, got {refused:?}"),
    };
    // loose models: a 7" walk on a 6" Advance
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
    let drop = Drop { mode: ADVANCE, placed: shifted(&st, 0.0, 7.0), ..Default::default() };
    let seams = Seams { rules_epoch: now, ..Seams::default() };
    assert_eq!(rules(check_move(&statics, &st, 0, seams, &board(&[[11.0, 10.0], [12.0, 10.0]]), &drop, false)), ["move_overrun"]);
    // a block sideways: half of its 6" Advance
    let beside = board(&[[13.0, 9.0], [14.0, 9.0]]);
    assert_eq!(rules(enforced(&st, &beside, NEW, ADVANCE, vec![], pose(7.0, -9.0, 0.0), false)), ["move_overrun"]);
    // the unit lacks Strider, its joined Hero has it: the cap holds and nothing claims otherwise
    let mut mixed = table(0.0, -9.0);
    let mut list = mixed.profiles.list.clone();
    let mut hero = list[0].clone();
    hero.special_rules = vec!["Hero".into(), "Strider".into()];
    list.push(hero);
    mixed.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    mixed.roster = std::rc::Rc::new(crate::state::Roster { index: mixed.roster.index.clone(), keys: mixed.roster.keys.clone(), profile: vec![0, 1, 0, 0] });
    (mixed.attached, mixed.attached_to) = (std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    mixed.positions[1] = vec![mixed.positions[0][0]];
    std::rc::Rc::make_mut(&mut mixed.radii)[1] = vec![BASE / 2.0];
    let ahead = board(&[[11.0, 10.0], [12.0, 10.0]]);
    assert_eq!(rules(enforced(&mixed, &ahead, NEW, RUSH, vec![], pose(0.0, 0.0, 0.0), false)), ["move_overrun"]);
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

/// A Hold turns the block in place up to 180 degrees and names the pivot (RG-06); it may not step. One epoch below, a
/// drop on Hold stays what it was: no declared move.
#[test]
fn a_hold_turns_the_block_in_place_and_may_not_step() {
    let (st, t) = (table(0.0, 0.0), board(&[]));
    match go(&st, &t, NEW, HOLD, vec![], pose(0.0, 0.0, 150.0)) {
        Check::Ok { lines } => assert_eq!(lines.iter().map(|l| (l.rule, l.text.as_str())).collect::<Vec<_>>(), [("pivot", "Pivot: Block turns 150 degrees (Hold: up to 180)")]),
        no => panic!("{no:?}"),
    }
    assert_eq!(refused(go(&st, &t, NEW, HOLD, vec![], pose(0.0, 1.0, 0.0))), "Block: Hold - the block may only turn in place");
    assert_eq!(refused(go(&st, &t, OLD, HOLD, vec![], pose(0.0, 0.0, 150.0))), "movement mode not declared");
}

/// The pose a pivot ends in is a legal standing place for every model (RG-09): not on a container, neither at the end
/// of the move nor between its two legs. The same turns pass on an open table.
#[test]
fn a_pivot_never_ends_on_ground_no_model_may_stand_on() {
    // the block spans z 0.32" to 2.28"; turned by 90 degrees its files reach z 3.76", over the cell at x 0" to 3", z 3" to 6"
    let (st, open, box_) = (table(1.5, 1.3), board(&[]), painted(crate::terrain::CONTAINER, &[[12.0, 13.0]], |_| {}));
    for (mode, to, what) in [(HOLD, pose(1.5, 1.3, 90.0), "a Hold"), (ADVANCE, pose(1.5, 1.3, 90.0), "an Advance"), (ADVANCE, pose(7.0, 1.3, 90.0), "between two legs")] {
        assert!(matches!(go(&st, &open, NEW, mode, vec![], to), Check::Ok { .. }), "{what}, open table");
        assert_eq!(refused(go(&st, &box_, NEW, mode, vec![], to)), "Block: a model would stand on impassable terrain or on a wall", "{what}");
    }
}

/// `enforce` off (the table's movement limit is off): a move past its band, past half of it sideways, or past the 6"
/// Difficult cap is accepted with one line; what is no question of length stays refused.
#[test]
fn an_unenforced_overrun_is_accepted_with_one_line() {
    let (st, open, forest) = (table(0.0, -9.0), board(&[]), board(&[[11.0, 10.0], [12.0, 10.0]]));
    let over = |t: &Terrain, mode, to| match enforced(&st, t, NEW, mode, vec![], to, false) {
        Check::Ok { lines } => lines.iter().filter(|l| l.rule != "pivot").map(|l| format!("{}: {}", l.rule, l.text)).collect::<Vec<_>>(),
        no => panic!("{no:?}"),
    };
    assert_eq!(over(&open, ADVANCE, pose(0.0, -1.0, 0.0)), ["move_overrun: Block: the block moved 8.0\" - the Advance allowance is 6.0\"."]);
    assert_eq!(over(&open, ADVANCE, pose(4.0, -9.0, 0.0)), ["move_overrun: Block: the block moved 4.0\" - the Advance allowance is 3.0\" sideways or back."]);
    assert_eq!(over(&forest, RUSH, pose(4.0, -6.0, 90.0)), ["move_overrun: Block: the block moved 7.0\" - the Rush allowance is 6.0\" in Difficult terrain."]);
    assert_eq!(over(&open, RUSH, pose(0.0, 3.0, 0.0)), [""; 0]);
    assert_eq!(refused(enforced(&st, &open, NEW, RUSH, vec![], pose(2.0, -9.0, 0.0), false)), "Block: Rush moves ahead only");
}

/// Climbs count toward the whole move over both legs: 9" ahead over a container (2.5" at each of its walls, as the door
/// prices them), a pivot and 3" more is 17" of a 16" Rush, though each leg alone fits. On an open table the path is 12".
#[test]
fn a_climb_on_one_leg_counts_toward_the_whole_move() {
    let mut st = table(0.0, 0.0);
    st.bands[0].rush = 16.0;
    let ring = [[-6.0, 3.0], [6.0, 3.0], [6.0, 6.0], [-6.0, 6.0], [-6.0, 3.0]].map(|p: [f64; 2]| p.map(|v| v * IN2M));
    let box_ = painted(crate::terrain::CONTAINER, &[[10.0, 13.0], [11.0, 13.0], [12.0, 13.0], [13.0, 13.0]], |p| {
        p.walls = ring.windows(2).map(|w| [w[0], w[1]]).collect();
    });
    assert!(matches!(go(&st, &board(&[]), NEW, RUSH, vec![], pose(3.0, 9.0, 90.0)), Check::Ok { .. }));
    let first = go(&st, &box_, NEW, RUSH, vec![], pose(0.0, 9.0, 90.0));
    assert!(matches!(first, Check::Ok { .. }), "the first leg alone fits, 14\": {first:?}");
    assert_eq!(refused(go(&st, &box_, NEW, RUSH, vec![], pose(3.0, 9.0, 90.0))), "Block: the block moved 17.0\" - the Rush allowance is 16.0\".");
}

/// A joined Hero in the front row walks its own file: the house in that file stops the block, though no model of the
/// host touches it.
#[test]
fn a_joined_hero_walks_through_no_building() {
    let mut st = table(1.5, 0.0);
    let hero = st.positions[0][4];
    st.positions[0].truncate(4);
    st.alive[0] = 4;
    st.positions[1] = vec![hero];
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    // tier cell 9 * 16 + 7 spans x -3" to 0", z 3" to 6": the Hero stands at x -0.47", the next model at x 0.52"
    let house = painted(crate::terrain::FOREST, &[], |p| {
        p.tiers = Some(crate::terrain::TierGrid { nx: 16, nz: 16, cell_in: 3.0, level_in: vec![0.0; 256], ladders: vec![], stairs: vec![] });
        p.solid_cells = vec![9 * 16 + 7];
    });
    assert!(matches!(go(&st, &board(&[]), NEW, RUSH, vec![], pose(1.5, 9.0, 0.0)), Check::Ok { .. }));
    assert_eq!(refused(go(&st, &house, NEW, RUSH, vec![], pose(1.5, 9.0, 0.0))), "Block: a building is impassable");
}

/// The door reads the unit's own Immobile and Cumbersome (RG-11): Immobile only turns on a Hold, Cumbersome never Rushes.
#[test]
fn immobile_only_turns_and_cumbersome_never_rushes() {
    let (st, t) = (table(0.0, 0.0), board(&[]));
    let rules = |unmovable, cumbersome, mode, to| ruled(UnitStatic { unmovable, cumbersome, ..Default::default() }, &st, &t, NEW, mode, vec![], to, true);
    assert_eq!(refused(rules(true, false, ADVANCE, pose(0.0, 1.0, 0.0))), "Block: Immobile - may only Hold");
    assert!(matches!(rules(true, false, HOLD, pose(0.0, 0.0, 90.0)), Check::Ok { .. }));
    assert_eq!(refused(rules(false, true, RUSH, pose(0.0, 1.0, 0.0))), "Block: Cumbersome - may only Hold or Advance");
    assert!(matches!(rules(false, true, ADVANCE, pose(0.0, 1.0, 0.0)), Check::Ok { .. }));
}

/// Where the table's tray puts every model for the end pose `(x, z, deg)`: the block check's own rigid frame.
fn tray(st: &State, x_in: f64, z_in: f64, deg: f64) -> Vec<[f64; 3]> {
    let to = Pose { centre: [x_in * IN2M, 0.0, z_in * IN2M], facing_rad: deg.to_radians() };
    check(st, 0, "Block", to, Mode::Advance, 40.0).expect("a legal path").placed
}

/// The activation step over a placed block: begin, the drop with its pose, the declared mode.
fn step(st: &State, epoch: u32, mode: i64, at: Vec<[f64; 3]>, to: BlockPose) -> ActStep {
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Default::default() };
    let t = [Input::Begin, Input::Placed { at, trails: vec![], pose: Some(to), free: false },
        Input::Intent { kind: mode, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    step_activation(&statics, st, &st.roster.keys[0], &board(&[]), seams, &t, true)
}

#[track_caller]
fn done(step: ActStep) -> (State, Vec<String>) {
    match step {
        ActStep::Done { state, lines, .. } => (state, lines.iter().map(|l| l.text.clone()).collect()),
        other => panic!("expected a finished activation, got {other:?}"),
    }
}

#[track_caller]
fn step_refused(step: ActStep) -> String {
    match step {
        ActStep::Refused { reason, .. } => reason,
        other => panic!("expected a refusal, got {other:?}"),
    }
}

/// The pose a landed block stands in afterwards: facing and front-edge centre.
#[track_caller]
fn stands_at(st: &State, to: BlockPose) {
    let pose = st.regiment[0].expect("a block keeps its pose");
    assert!((pose.facing_rad - to.facing_rad).abs() < 1e-6, "facing {pose:?}");
    assert!((pose.anchor[0] - to.anchor[0]).abs() < 1e-6 && (pose.anchor[2] - to.anchor[2]).abs() < 1e-6, "anchor {pose:?}");
}

/// The activation step reads a placed block as one block: an Advance with a pivot whose outer model travels further than
/// the band is legal, the block stands in its new pose and the pivot is logged. The old reading refuses it.
#[test]
fn the_step_accepts_a_legal_pivot_and_moves_the_block_pose() {
    let st = table(0.0, 0.0);
    let (s, c) = 60f64.to_radians().sin_cos();
    let (x, z) = (3.0 * s, 3.0 + 3.0 * c);
    let to = pose(x, z, 60.0);
    let (after, lines) = done(step(&st, NEW, ADVANCE, tray(&st, x, z, 60.0), to));
    stands_at(&after, to);
    assert!(lines.iter().any(|l| l == "Pivot: Block turns 60 degrees (Advance: up to 90)"), "{lines:?}");
}

/// A Hold turns the block: its models stand in the new frame, the pose moves with them and the unit counts as not moved.
#[test]
fn the_step_turns_a_block_on_a_hold_without_stamping_a_move() {
    let st = table(0.0, 0.0);
    let to = pose(0.0, 0.0, 90.0);
    let at = check(&st, 0, "Block", Pose { centre: [0.0; 3], facing_rad: to.facing_rad }, Mode::Hold, 0.0).unwrap().placed;
    let (after, lines) = done(step(&st, NEW, HOLD, at.clone(), to));
    stands_at(&after, to);
    assert_eq!(after.positions[0], at);
    assert_eq!((after.moved_round[0], after.act_moved_round[0]), (st.moved_round[0], st.act_moved_round[0]));
    assert!(lines.iter().any(|l| l == "Pivot: Block turns 90 degrees (Hold: up to 180)"), "{lines:?}");
}

/// An illegal block move is refused by the step as by the drop: a sideways Rush, and models that do not stand where the
/// pose puts them (the table's drop may not move them apart from the block).
#[test]
fn the_step_refuses_an_illegal_block_move() {
    let st = table(0.0, 0.0);
    let why = step_refused(step(&st, NEW, RUSH, shifted(&st, 2.0, 0.0), pose(2.0, 0.0, 0.0)));
    assert!(why.contains("Rush moves ahead only"), "{why}");
    let why = step_refused(step(&st, NEW, ADVANCE, shifted(&st, 0.0, 1.0), pose(0.0, 3.0, 0.0)));
    assert!(why.contains("do not stand where the block's pose puts them"), "{why}");
    let why = step_refused(step(&st, NEW, ADVANCE, vec![], pose(0.0, 3.0, 0.0)));
    assert!(why.contains("placement does not match the unit's models"), "{why}");
}

/// One epoch below, the pose is not read: the placement is checked model by model and the block's pose stays.
#[test]
fn below_the_epoch_the_step_ignores_the_pose() {
    let st = table(0.0, 0.0);
    let (after, _) = done(step(&st, OLD, RUSH, shifted(&st, 2.0, 0.0), pose(2.0, 0.0, 0.0)));
    assert_eq!(after.regiment[0], st.regiment[0]);
}

/// A wall across x from -10" to 10" at `z_in` inches.
fn walled(z_in: f64) -> Terrain {
    painted(crate::terrain::FOREST, &[], |p| p.walls = vec![[[-10.0 * IN2M, z_in * IN2M], [10.0 * IN2M, z_in * IN2M]]])
}

/// RED on main: a straight leg that crosses a wall is refused, for the whole block and at both ends of the path.
#[test]
fn a_leg_through_a_wall_is_refused() {
    let st = table(0.0, -9.0);
    let wall = walled(-4.0);
    assert_eq!(refused(go(&st, &wall, NEW, RUSH, vec![], pose(0.0, 0.0, 0.0))), "Block: a block's move may not cross a wall");
    assert!(matches!(go(&st, &wall, NEW, RUSH, vec![], pose(0.0, -6.5, 0.0)), Check::Ok { .. }), "stopping short is legal");
    assert!(matches!(go(&st, &walled(3.0), NEW, RUSH, vec![], pose(0.0, -2.0, 0.0)), Check::Ok { .. }), "a wall beyond the end");
    assert!(matches!(go(&st, &wall, OLD, RUSH, shifted(&st, 0.0, 9.0), pose(0.0, 0.0, 0.0)), Check::Ok { .. }), "one epoch below, as before");
}

/// The pivot is walked by nobody: a wall stub only the turning corners sweep does not refuse the turn.
#[test]
fn a_wall_only_the_pivot_sweeps_does_not_refuse_it() {
    let st = table(0.0, 0.0);
    let stub = painted(crate::terrain::FOREST, &[], |p| p.walls = vec![[[1.6 * IN2M, 1.7 * IN2M], [1.8 * IN2M, 1.7 * IN2M]]]);
    assert!(matches!(go(&st, &stub, NEW, HOLD, vec![], pose(0.0, 0.0, 90.0)), Check::Ok { .. }));
}

/// A Flying block moves through terrain (walls too), as the loose move does.
#[test]
fn a_flying_block_crosses_a_wall() {
    let mut st = table(0.0, -9.0);
    let mut list = st.profiles.list.clone();
    list[0].special_rules = vec!["Flying".into()];
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    assert!(matches!(go(&st, &walled(-4.0), NEW, RUSH, vec![], pose(0.0, 0.0, 0.0)), Check::Ok { .. }));
}

/// RG-07: the inches rolled at the activation's start (Bounding) are part of a block's move band; a Hold gets none.
#[test]
fn the_rolled_inches_count_for_a_blocks_move_too() {
    let (st, t) = (table(0.0, 0.0), board(&[]));
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
    let seams = Seams { rules_epoch: NEW, ..Seams::default() };
    let go = |mode: i64, z: f64, bounding_in: f64| {
        check_move(&statics, &st, 0, seams, &t, &Drop { mode, pose: Some(pose(0.0, z, 0.0)), bounding_in: bounding_in.into(), ..Default::default() }, true)
    };
    assert!(refused(go(ADVANCE, 8.0, 0.0)).contains("beyond the Advance move"));
    assert!(matches!(go(ADVANCE, 8.0, 2.0), Check::Ok { .. }), "6\" and 2\" rolled");
    assert!(matches!(go(RUSH, 14.0, 2.0), Check::Ok { .. }), "12\" and 2\" rolled");
    assert!(matches!(go(HOLD, 1.0, 2.0), Check::Refused { .. }), "a Hold steps nowhere");
}
