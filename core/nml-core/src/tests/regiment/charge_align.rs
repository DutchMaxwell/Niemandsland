//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (AoF: Regiments Advanced Rules v3.6.1, Charge Moves): a charging block moves ahead
//! with one pivot until it reaches the target, then turns to close the gaps and shuffles sideways, so it ends flush on
//! the facing that held most of its front row at declaration. The closing turn and the shuffle cost no distance. One
//! epoch below, and for every unit without a block, the charge stays byte-identical. The end poses are worked out by
//! hand here, not with `regiment_move::charge_pose`.
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;
use crate::mv::step::{Landing, MoveRules};
use crate::regiment::{slot_offsets, Block};
use crate::rules::Registries;
use crate::state::RegimentPose;

const OLD: u32 = NEW - 1;
/// A 25 mm square base (metres).
const BASE: f64 = 0.025;
/// Half the width and half the depth of a block of ten, five wide (metres).
const HALF: [f64; 2] = [2.5 * BASE, BASE];
/// The Charge band (inches).
const BAND: f64 = 12.0;
/// Our slack for "flush" (metres): a tenth of a millimetre.
const FLUSH_M: f64 = 1e-4;

/// Units 0 (charger) and 1 (target) as `system` blocks of ten on 25 mm bases, five wide, the target at the board's centre
/// facing +z, the charger's frame centre at `(x, z)` inches facing `deg`; units 2 and 3 parked far away, nobody joined.
fn duel(system: &str, x_in: f64, z_in: f64, deg: f64) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![Vec::new(); 4]), std::rc::Rc::new(vec![None; 4]));
    let mut list = st.profiles.list.clone();
    for p in list.iter_mut() {
        (p.game_system, p.base_w_mm, p.base_d_mm) = (system.into(), 25.0, 25.0);
    }
    st.profiles = std::rc::Rc::new(Profiles { list, index: Default::default() });
    st.radii = std::rc::Rc::new(vec![vec![BASE / 2.0; 10]; 4]);
    st.regiment = vec![None; 4];
    put(&mut st, 0, x_in, z_in, deg);
    put(&mut st, 1, 0.0, 0.0, 0.0);
    for v in 2..4 {
        put(&mut st, v, 30.0, 20.0 - 10.0 * v as f64, 0.0);
    }
    st
}

/// Unit `u` as a block of ten at `(x, z)` inches facing `deg`, every model in its slot.
fn put(st: &mut State, u: usize, x_in: f64, z_in: f64, deg: f64) {
    let b = frame([x_in * IN2M, z_in * IN2M], deg);
    let front = b.to_world([0.0, HALF[1]]);
    st.regiment[u] = Some(RegimentPose { facing_rad: b.facing_rad, anchor: front, frontage: 5, start_models: 10 });
    st.positions[u] = slots(&b);
    st.alive[u] = 10;
}

fn frame(centre: [f64; 2], deg: f64) -> Block {
    Block { centre: [centre[0], 0.0, centre[1]], facing_rad: deg.to_radians(), frontage: 5, start_frontage: 5, half_extents: HALF }
}

fn slots(b: &Block) -> Vec<[f64; 3]> {
    slot_offsets(&[[BASE, BASE]; 10], 5).into_iter().map(|l| b.to_world(l)).collect()
}

fn board() -> Terrain {
    crate::mv::step::tests::board(vec![])
}

fn charge(st: &State, epoch: u32) -> Landing {
    MoveRules { rules_epoch: epoch }.charge_move_direct(st, &board(), 0, 1, BAND, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing")
}

fn reaches(st: &State, epoch: u32) -> bool {
    MoveRules { rules_epoch: epoch }.charge_reaches_contact(st, &board(), 0, 1, BAND, true)
}

/// The charge is offered, and every model of the charger ends in its slot of the block frame `want`.
fn assert_flush(st: &State, want: &Block, what: &str) {
    assert!(reaches(st, NEW), "{what}: the charge is offered");
    let land = charge(st, NEW);
    for (i, (e, w)) in land.end.iter().zip(slots(want)).enumerate() {
        let off = (f64::from(e[0]) - w[0]).hypot(f64::from(e[2]) - w[2]);
        assert!(off < FLUSH_M, "{what}: model {i} ends {:.2}\" from its flush slot", off / IN2M);
    }
    let (u, pose) = land.pose.expect("a block lands with its pose");
    assert!(u == 0 && (pose.facing_rad - want.facing_rad).sin().abs() < 1e-6, "{what}: {pose:?}");
}

/// Two blocks five wide end front edge on front edge, file on file, from a start 2" to the side and from one that looks
/// 20 degrees past the target: the shuffle and the closing turn are part of the charge.
#[test]
fn a_front_charge_ends_flush_file_on_file() {
    let want = frame([0.0, 2.0 * HALF[1]], 180.0);
    for (x, z, deg) in [(0.0, 8.0, 180.0), (2.0, 8.0, 180.0), (0.0, 8.0, 200.0), (-3.0, 7.0, 160.0)] {
        assert_flush(&duel("aofr", x, z, deg), &want, &format!("front from ({x}, {z}) facing {deg}"));
    }
}

/// Three of the charger's five front-row models stand in the target's left flank arc, two in its front arc: the charge
/// ends flush on the left flank (the target's +x side). The short side lies wholly inside the charger's front.
#[test]
fn a_flank_majority_ends_flush_on_that_flank() {
    let z = 0.09; // metres: the 45 degree ray from the front left corner passes between the third and fourth file
    let st = duel("aofr", 6.0, z / IN2M, -90.0);
    let row: Vec<bool> = st.positions[0][..5].iter().map(|p| p[2] - HALF[1] >= p[0] - HALF[0]).collect();
    assert_eq!(row.iter().filter(|front| !**front).count(), 3, "the setup: three of five in the flank arc");
    // the shuffle stops as soon as the whole flank is covered: the charger's near end level with the flank's far end
    let want = frame([HALF[0] + HALF[1], HALF[0] - HALF[1]], -90.0);
    assert_flush(&st, &want, "left flank");
}

#[test]
fn the_other_flank_and_the_rear_end_flush_too() {
    assert_flush(&duel("aofr", -7.0, 0.0, 90.0), &frame([-HALF[0] - HALF[1], 0.0], 90.0), "right flank");
    assert_flush(&duel("aofr", 1.0, -7.0, 0.0), &frame([0.0, -2.0 * HALF[1]], 0.0), "rear");
}

/// The closing turn and the shuffle cost no distance: the charge is as long as its way to contact.
#[test]
fn the_alignment_costs_no_distance() {
    let st = duel("aofr", 2.0, 8.0, 180.0);
    let straight_in = 8.0 - 2.0 * HALF[1] / IN2M;
    let arc = charge(&st, NEW).arc_in;
    assert!(arc <= straight_in + 0.1, "{arc}\" for a target {straight_in}\" ahead");
}

/// A block goes through nobody and turns once: a unit standing in the way ends the charge, where loose models would file
/// past it. Neither is a target beyond the band offered.
#[test]
fn a_blocked_or_too_distant_charge_is_not_offered() {
    let mut st = duel("aofr", 0.0, 9.0, 180.0);
    put(&mut st, 2, 0.0, 4.5, 0.0);
    assert!(!reaches(&st, NEW), "a block in the way");
    assert!(!reaches(&duel("aofr", 0.0, 16.0, 180.0), NEW), "14\" away with a 12\" band");
}

/// One epoch below, the charge ignores the pose; and a unit of another system with a pose charges the same on both sides.
#[test]
fn below_the_epoch_and_without_a_block_the_charge_stays() {
    for (x, z, deg) in [(2.0, 8.0, 180.0), (6.0, 3.5, -90.0), (1.0, -7.0, 0.0)] {
        let st = duel("aofr", x, z, deg);
        let mut loose = st.clone();
        loose.regiment = Vec::new();
        let (a, b) = (charge(&st, OLD), charge(&loose, OLD));
        assert_eq!((a.end, a.trails, a.pose.is_some()), (b.end, b.trails, false), "aofr at {OLD} from ({x}, {z})");
        let gf = duel("gf", x, z, deg);
        let (a, b) = (charge(&gf, NEW), charge(&gf, OLD));
        assert_eq!((a.end, a.trails, a.pose.is_some()), (b.end, b.trails, false), "gf from ({x}, {z})");
    }
}

/// Unit "a" (0) charges unit "b" (1) through the table's stepper at `epoch`; every die shows a 1, so nobody is hurt and
/// nothing but the charge itself moves a model. Returns the state after the activation and its log.
fn fight(mut st: State, epoch: u32) -> (State, Vec<String>) {
    let system = st.profiles.list[0].game_system.clone();
    let list: Vec<Profile> = ["a", "b"].iter().map(|name| serde_json::from_value(serde_json::json!({
        "unit_id": name, "name": name, "game_system": system, "quality": 4, "defense": 4, "tough": 1, "model_count": 10,
        "wounds_max": vec![1; 10], "base_w_mm": 25.0, "base_d_mm": 25.0,
        "weapons": [{"name": "Blade", "range": 0, "attacks": 1, "count": 10}]
    })).unwrap()).collect();
    let (donor, _) = vr_charge_line(6.0);
    let two = |v: &Vec<Vec<[f64; 3]>>| v[..2].to_vec();
    let (positions, regiment) = (two(&st.positions), st.regiment[..2].to_vec());
    st = donor;
    st.profiles = Rc::new(Profiles { list: list.clone(), index: st.roster.index.clone() });
    (st.positions, st.regiment, st.alive) = (positions, regiment, vec![10, 10]);
    (st.wounds, st.radii) = (vec![vec![1; 10]; 2], Rc::new(vec![vec![BASE / 2.0; 10]; 2]));
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    let mut inputs = vec![Input::Begin, Input::Intent {
        kind: CHARGE, shoot: None, charge: Some("b".into()), split: None, no_step: true, no_defender_step: true, teleport: None,
    }];
    loop {
        match step_activation(&statics, &st, "a", &board(), seams, &inputs, true) {
            ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![1; faces])),
            ActStep::Done { state, lines, .. } => return (state, lines.into_iter().map(|l| l.text).collect()),
            other => panic!("{other:?}"),
        }
    }
}

/// The whole charge: the core names the facing, both blocks fight in their slots (no snap, close-in or pile-in pulls a
/// model out), and the target never moves.
#[test]
fn a_whole_charge_keeps_both_blocks_and_names_the_facing() {
    for (x, z, deg, facing, end) in [
        (2.0, 8.0, 180.0, "FRONT", frame([0.0, 2.0 * HALF[1]], 180.0)),
        (-7.0, 0.0, 90.0, "RIGHT FLANK", frame([-HALF[0] - HALF[1], 0.0], 90.0)),
        (1.0, -7.0, 0.0, "REAR", frame([0.0, -2.0 * HALF[1]], 0.0)),
    ] {
        let start = duel("aofr", x, z, deg);
        let (after, log) = fight(start.clone(), NEW);
        let line = format!("Charge: a hits b in the {facing}");
        assert!(log.contains(&line), "{facing}: {line:?} is missing in {log:#?}");
        assert_eq!(after.positions[1], start.positions[1], "{facing}: the target stands still");
        // the units part after the melee as whole blocks: one shift for every model
        let want = slots(&end);
        let shift = |i: usize| [after.positions[0][i][0] - want[i][0], after.positions[0][i][2] - want[i][2]];
        for i in 1..10 {
            let (a, b) = (shift(0), shift(i));
            assert!((a[0] - b[0]).hypot(a[1] - b[1]) < FLUSH_M, "{facing}: model {i} left its slot, {a:?} vs {b:?}");
        }
    }
    let (_, log) = fight(duel("aofr", 2.0, 8.0, 180.0), OLD);
    assert!(!log.iter().any(|l| l.starts_with("Charge: a hits b in the")), "no facing line at {OLD}: {log:#?}");
}
