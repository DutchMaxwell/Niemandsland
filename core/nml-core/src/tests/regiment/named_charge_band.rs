//! AoF: Regiments: a block's Charge at a named enemy is held to the band at that enemy, as a model's drop is: the
//! target's Melee Shrouding cuts it, Versatile Reach is picked where the block gets there no other way (AoF: Regiments
//! army books v3.6.1, Melee Shrouding, Versatile Reach). The blocks face each other; the gap is the start less 1.97".
use super::block_move::piece_board;
use super::charge_placed::{duel, placed};
use super::charge_reach::BASE_M;
use crate::activation::{check_move, step_activation, ActStep, BlockPose, Check, Drop, Input};
use crate::acts::{PENDING_EPOCH_AOFR_BLOCK_MOVE as BLOCK_MOVE, PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW};
use crate::io::Seams;
use crate::regiment_move::{trace::preview, Mode, Pose};
use crate::sim::CHARGE;
use crate::state::State;
use crate::unit::{ShootProfile, UnitStatic};

/// The charger's frame centre when it stands flush on the target's front.
const FRONT_Z: f64 = 2.0 * BASE_M;
const SHROUD: Option<[f64; 2]> = Some([3.0, 6.0]);
const REACH: Option<f64> = Some(2.0);

/// The charger `start_in` inches up the target's front; `reach` = its Versatile Reach inches, `shroud` = the target's pair.
fn facing(start_in: f64, reach: Option<f64>, shroud: Option<[f64; 2]>) -> (State, Vec<UnitStatic>, Seams) {
    let mut st = duel(10, 5, [0.0, start_in], 180.0);
    st.shroud[1] = shroud;
    st.command_epoch = NEW;
    let us = UnitStatic { name: "Block".into(), versatile_reach_charge_in: reach, melee: vec![ShootProfile::default()], ..Default::default() };
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Default::default() });
    (st, vec![us; 4], seams)
}

/// The player drags the block flush onto the target's front and declares the Charge.
fn drop_flush(start_in: f64, reach: Option<f64>, shroud: Option<[f64; 2]>) -> ActStep {
    let (st, statics, seams) = facing(start_in, reach, shroud);
    let half = crate::regiment::block(&st, 0).expect("a block").half_extents[1];
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z - half], facing_rad: std::f64::consts::PI, ranks: None };
    let inputs = [
        Input::Begin,
        Input::Placed { at: placed(&st, [0.0, FRONT_Z], 180.0), trails: vec![], pose: Some(pose), free: false },
        Input::Intent { kind: CHARGE, shoot: None, charge: Some(st.roster.keys[1].clone()), split: None, no_step: true, no_defender_step: true, teleport: None },
    ];
    let mut faces = inputs.to_vec();
    loop {
        match step_activation(&statics, &st, &st.roster.keys[0], &crate::mv::step::tests::board(vec![]), seams, &faces, true) {
            ActStep::NeedRoll { faces: n, .. } => faces.push(Input::Faces(vec![1; n])),
            done => return done,
        }
    }
}

#[track_caller]
fn lines(step: ActStep) -> Vec<String> {
    match step {
        ActStep::Done { lines, .. } => lines.into_iter().map(|l| l.text).collect(),
        other => panic!("expected a finished charge, got {other:?}"),
    }
}

#[test]
fn melee_shrouding_cuts_a_named_block_charge() {
    match drop_flush(12.0, None, SHROUD) {
        ActStep::Refused { reason, .. } => assert!(reason.contains("Melee Shrouding"), "{reason}"),
        other => panic!("10\" gap against a 9\" band: {other:?}"),
    }
    let said = lines(drop_flush(10.0, None, SHROUD));
    assert!(said.iter().any(|l| l == "Melee Shrouding: the charge at Block is cut to 9\""), "{said:?}");
}

#[test]
fn versatile_reach_is_picked_only_where_the_block_needs_it() {
    assert!(matches!(drop_flush(15.0, None, None), ActStep::Refused { .. }), "13\" gap, no reach");
    let said = lines(drop_flush(15.0, REACH, None));
    assert!(said.iter().any(|l| l == "Versatile Reach: Block picks +2\" when charging"), "{said:?}");
    let said = lines(drop_flush(12.0, REACH, None));
    assert!(said.iter().all(|l| !l.starts_with("Versatile Reach")), "{said:?}");
}

/// The drag preview stops where the step would refuse, and nowhere earlier.
#[test]
fn the_drag_preview_holds_the_same_band() {
    for (start_in, reach, shroud, open) in [(12.0, None, None, true), (12.0, None, SHROUD, false), (15.0, REACH, None, true)] {
        let (st, statics, seams) = facing(start_in, reach, shroud);
        let terrain = piece_board(0, &[], &[], &[]);
        let to = Pose { centre: [0.0, 0.0, FRONT_Z], facing_rad: std::f64::consts::PI };
        let shown = preview(&st, 0, &statics, &terrain, [24.0 * crate::IN2M; 2], Mode::Charge, 0.0, &[to], Some(1), seams).unwrap();
        assert_eq!(shown.reason.is_none(), open, "{start_in}\" {reach:?} {shroud:?}: {:?}", shown.reason);
    }
}

/// Below the block search (epoch 201) the walk check holds the same band, and the log still names the rule.
#[test]
fn the_walk_check_names_the_rule_too() {
    let (mut st, statics, mut seams) = facing(10.0, REACH, SHROUD);
    (st.command_epoch, seams.rules_epoch) = (BLOCK_MOVE, BLOCK_MOVE);
    let half = crate::regiment::block(&st, 0).expect("a block").half_extents[1];
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z - half], facing_rad: std::f64::consts::PI, ranks: None };
    let drop = Drop { mode: CHARGE, placed: placed(&st, [0.0, FRONT_Z], 180.0), pose: Some(pose), target: Some(1), ..Default::default() };
    let Check::Ok { lines } = check_move(&statics, &st, 0, seams, &piece_board(0, &[], &[], &[]), &drop, true) else { panic!("refused") };
    assert!(lines.iter().any(|l| l.rule == "melee_shrouding"), "{lines:?}");
}
