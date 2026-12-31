//! AoF: Regiments: a block's Charge at a named enemy is held to the band at that enemy, as a model's drop is: the
//! target's Melee Shrouding cuts it, Versatile Reach is picked where the block gets there no other way (AoF: Regiments
//! army books v3.6.1, Melee Shrouding, Versatile Reach). The blocks face each other; the gap is the start less 1.97".
use super::block_move::piece_board;
use super::charge_placed::{duel, placed};
use super::charge_reach::BASE_M;
use crate::activation::{block_charge_bands, charge_vs, check_move, step_activation, ActStep, BlockPose, Check, Drop, Input};
use crate::acts::{PENDING_EPOCH_AOFR_BLOCK_MOVE as BLOCK_MOVE, PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW, PENDING_EPOCH_SHADOWBORN_MOVED as SINCE};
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
    drop_on(&st, &statics, seams)
}

fn drop_on(st: &State, statics: &[UnitStatic], seams: Seams) -> ActStep {
    let half = crate::regiment::block(st, 0).expect("a block").half_extents[1];
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z - half], facing_rad: std::f64::consts::PI, ranks: None, walk: None };
    let inputs = [
        Input::Begin,
        Input::Placed { at: placed(st, [0.0, FRONT_Z], 180.0), trails: vec![], pose: Some(pose), free: false },
        Input::Intent { kind: CHARGE, shoot: None, charge: Some(st.roster.keys[1].clone()), split: None, no_step: true, no_defender_step: true, teleport: None },
    ];
    let mut faces = inputs.to_vec();
    loop {
        match step_activation(statics, st, &st.roster.keys[0], &crate::mv::step::tests::board(vec![]), seams, &faces, true) {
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
    assert!(said.iter().any(|l| l == "Versatile Reach: Block picks +2\" when charging (14\" in all)"), "{said:?}");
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
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z - half], facing_rad: std::f64::consts::PI, ranks: None, walk: None };
    let drop = Drop { mode: CHARGE, placed: placed(&st, [0.0, FRONT_Z], 180.0), pose: Some(pose), target: Some(1), ..Default::default() };
    let Check::Ok { lines } = check_move(&statics, &st, 0, seams, &piece_board(0, &[], &[], &[]), &drop, true) else { panic!("refused") };
    assert!(lines.iter().any(|l| l.rule == "melee_shrouding"), "{lines:?}");
}

/// A block moves as one: Versatile Reach adds only what every living member has.
#[test]
fn a_block_with_a_joined_hero_reaches_only_as_far_as_every_member() {
    let (mut st, statics, seams) = facing(15.0, None, None);
    st.attached = std::rc::Rc::new(vec![vec![2], vec![], vec![], vec![]]);
    st.alive[2] = 1;
    let mut roster = (*st.roster).clone();
    roster.profile = vec![0, 0, 1, 0];
    st.roster = std::rc::Rc::new(roster);
    let reach = |squad: Option<f64>, hero: Option<f64>, hero_alive: bool| {
        let (mut st, mut both) = (st.clone(), vec![statics[0].clone(); 2]);
        (both[0].versatile_reach_charge_in, both[1].versatile_reach_charge_in) = (squad, hero);
        st.alive[2] = u8::from(hero_alive).into();
        block_charge_bands(&both, &st, 0, 1, 0.0, seams, &piece_board(0, &[], &[], &[])).reach
    };
    assert_eq!([reach(REACH, None, true), reach(None, REACH, true), reach(REACH, REACH, true)], [0.0, 0.0, 2.0]);
    assert_eq!(reach(REACH, None, false), 2.0, "a fallen Hero takes nothing away");
}

/// The preview shows the band it took, and names Melee Shrouding only where it alone stands in the way.
#[test]
fn the_drag_preview_shows_the_band_it_took_and_names_the_cut() {
    let show = |start_in: f64, reach, shroud, dragged: bool| {
        let (st, statics, seams) = facing(start_in, reach, shroud);
        let to = [Pose { centre: [0.0, 0.0, FRONT_Z], facing_rad: std::f64::consts::PI }];
        let trace: &[Pose] = if dragged { &to } else { &[] };
        preview(&st, 0, &statics, &piece_board(0, &[], &[], &[]), [24.0 * crate::IN2M; 2], Mode::Charge, 0.0, trace, Some(1), seams).unwrap()
    };
    let held = show(12.0, REACH, None, false).left_in;
    assert!((held - show(12.0, None, None, false).left_in).abs() < 1e-9, "Reach is not spent before it is needed: {held}");
    let cut = show(12.0, None, SHROUD, true).reason.expect("10\" against 9\"");
    assert!(cut.ends_with("Melee Shrouding cuts this charge to 9\"."), "{cut}");
    let far = show(20.0, None, SHROUD, true).reason.expect("18\" is out of reach without the cut too");
    assert!(!far.contains("Melee Shrouding"), "{far}");
}

#[test]
fn the_log_names_only_what_the_charge_used() {
    let said = lines(drop_flush(10.0, None, Some([3.0, 12.0])));
    assert!(said.iter().all(|l| !l.starts_with("Melee Shrouding")), "the floor leaves the band whole: {said:?}");
    let (mut st, mut statics, seams) = facing(17.0, None, None);
    statics.iter_mut().for_each(|u| u.rapid_charge_grant_in = 4.0);
    st.buffs[1].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
        range_in: 0, grants_rule: "Rapid Charge".into(), scope: "".into(), model: false, attackers: true, once: true, game: false, name: "Rapid Charge Mark".into() });
    let said = lines(drop_on(&st, &statics, seams));
    assert_eq!(said.iter().filter(|l| l.as_str() == "Rapid Charge Mark: +4\" charge reach against Block").count(), 1, "{said:?}");
    assert_eq!(said.iter().filter(|l| l.contains("charge reach against")).count(), 1, "{said:?}");
    let mut close = facing(12.0, None, None).0;
    close.buffs[1] = st.buffs[1].clone();
    let near = lines(drop_on(&close, &statics, seams));
    assert!(near.iter().all(|l| !l.contains("charge reach against")), "{near:?}");
}

/// Versatile Reach is taken in the preview only where it gets the block further: into contact or along more of the drag.
#[test]
fn the_drag_preview_keeps_the_plain_band_where_reach_gets_no_further() {
    let left = |start_in: f64, turned_at_in: f64| {
        let (st, statics, seams) = facing(start_in, REACH, None);
        let trace = [180.0_f64, 90.0].map(|deg| Pose { centre: [0.0, 0.0, turned_at_in * crate::IN2M], facing_rad: deg.to_radians() });
        let shown = preview(&st, 0, &statics, &piece_board(0, &[], &[], &[]), [24.0 * crate::IN2M; 2], Mode::Charge, 0.0, &trace, Some(1), seams).unwrap();
        assert!(shown.reason.is_some(), "turned away from the enemy: no contact");
        shown.left_in
    };
    let kept = left(12.0, 10.0);
    assert!((kept - 10.0).abs() < 1e-6, "2\" walked of 12: {kept}");
    let taken = left(20.0, 7.0);
    assert!((taken - 1.0).abs() < 1e-6, "13\" walked needs the 14 with Reach: {taken}");
}

/// Before a target is named a block's drag goes as far as its longest Charge against any enemy: the drop names it then.
#[test]
fn a_drag_without_a_name_goes_as_far_as_the_longest_charge_against_any_enemy() {
    let left = |reach, shroud| {
        let (st, statics, seams) = facing(30.0, reach, shroud);
        preview(&st, 0, &statics, &piece_board(0, &[], &[], &[]), [24.0 * crate::IN2M; 2], Mode::Charge, 0.0, &[], None, seams).unwrap().left_in
    };
    let plain = left(None, None);
    assert!((left(REACH, None) - plain - 2.0).abs() < 1e-9, "the pick that reaches an enemy counts");
    assert!((left(None, SHROUD) - plain + 3.0).abs() < 1e-9, "the only enemy cuts every charge there is");
}

/// The longest Charge of a block is a block's: Versatile Reach only where every living member has it.
#[test]
fn the_longest_charge_of_a_block_picks_reach_only_where_every_member_has_it() {
    let (mut st, statics, seams) = facing(15.0, None, None);
    st.attached = std::rc::Rc::new(vec![vec![2], vec![], vec![], vec![]]);
    st.alive[2] = 1;
    let mut roster = (*st.roster).clone();
    roster.profile = vec![0, 0, 1, 0];
    st.roster = std::rc::Rc::new(roster);
    let most = |squad: Option<f64>, hero: Option<f64>| {
        let mut both = vec![statics[0].clone(); 2];
        (both[0].versatile_reach_charge_in, both[1].versatile_reach_charge_in) = (squad, hero);
        crate::activation::charge_most(&both, &st, 0, 0.0, seams, &piece_board(0, &[], &[], &[]))
    };
    let plain = most(None, None);
    assert_eq!([most(REACH, None) - plain, most(None, REACH) - plain, most(REACH, REACH) - plain], [0.0, 0.0, 2.0]);
}

/// The player drags the block flush onto the target's front and presses End without a fight; `touched` = the enemy the
/// table saw the drop touch.
fn end_after_drag(start_in: f64, reach: Option<f64>, shroud: Option<[f64; 2]>, touched: bool) -> ActStep {
    let (st, statics, seams) = facing(start_in, reach, shroud);
    let half = crate::regiment::block(&st, 0).expect("a block").half_extents[1];
    let pose = BlockPose { anchor: [0.0, 0.0, FRONT_Z - half], facing_rad: std::f64::consts::PI, ranks: None, walk: None };
    let inputs = [
        Input::Begin,
        Input::Placed { at: placed(&st, [0.0, FRONT_Z], 180.0), trails: vec![], pose: Some(pose), free: false },
        Input::MissedCharge(touched.then(|| st.roster.keys[1].clone())),
        Input::Intent { kind: crate::sim::RUSH, shoot: None, charge: None, split: None, no_step: true, no_defender_step: true, teleport: None },
    ];
    step_activation(&statics, &st, &st.roster.keys[0], &crate::mv::step::tests::board(vec![]), seams, &inputs, true)
}

#[test]
fn end_without_a_fight_holds_the_walk_to_the_band_at_the_touched_enemy() {
    assert!(matches!(end_after_drag(12.0, None, SHROUD, false), ActStep::Done { .. }), "10\" walk, plain 12\"");
    match end_after_drag(12.0, None, SHROUD, true) {
        ActStep::Refused { reason, .. } => assert!(reason.contains("beyond the Charge move"), "{reason}"),
        other => panic!("10\" walk against a 9\" band: {other:?}"),
    }
    assert!(matches!(end_after_drag(15.0, REACH, None, false), ActStep::Refused { .. }), "13\" walk, no enemy named");
    let said = lines(end_after_drag(15.0, REACH, None, true));
    assert!(said.iter().any(|l| l == "Versatile Reach: Block picks +2\" when charging (14\" in all)"), "{said:?}");
}

/// Army books 3.6.1: moving ends a Shadowborn cut for the round, but not one a live grant has made Enhanced. The named reads
/// say what the gate says: the drop, the block's band and the table's loose-model read.
#[test]
fn a_moved_target_with_a_granted_enhanced_shadowborn_keeps_its_cut() {
    let (mut st, mut statics, seams) = facing(13.0, None, Some([2.0, 6.0]));   // an 11" gap
    let target = &mut statics[st.roster.profile[1]];
    (target.melee_shroud_unmoved, target.ctx.ranged_shroud_name) = (true, "Shadowborn");
    target.rules_epoch = SINCE;   // a unit on the table is built at the epoch it plays
    st.act_moved_round[1] = st.round;
    let read = |st: &State, epoch: u32| {
        let seams = Seams { rules_epoch: epoch, ..seams };
        let block = block_charge_bands(&statics, st, 0, 1, 0.0, seams, &crate::mv::step::tests::board(vec![])).cut[0];
        (block, charge_vs(&statics, st, 0, 1, 12.0, epoch).charge_band)
    };
    assert_eq!(read(&st, SINCE), (12.0, 12.0), "moved and not granted: no cut");
    st.buffs[1] = vec![crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
        move_mod: 0, range_in: 0, grants_rule: "Enhanced Shadowborn".into(), scope: "".into(), model: false, attackers: false,
        once: false, game: false, name: "Sparkle".into() }];
    assert_eq!(read(&st, SINCE), (10.0, 10.0), "the grant keeps the cut after the move");
    assert_eq!(read(&st, SINCE - 1), (12.0, 12.0), "recorded games replay as they were played");
    st.command_epoch = SINCE;
    match drop_on(&st, &statics, Seams { rules_epoch: SINCE, ..seams }) {
        ActStep::Refused { reason, .. } => assert!(reason.contains("Melee Shrouding"), "{reason}"),
        other => panic!("11\" gap against a 10\" band: {other:?}"),
    }
}
