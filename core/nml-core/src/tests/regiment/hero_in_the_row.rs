//! A block with a fitting Hero in its front row (AoF: Regiments Advanced Rules v3.6.1, p.6, Heroes & Units with Mixed Base
//! Sizes; spec RG-01b, RG-05, RG-29): its frame ends behind the last rank the Hero pushed back, and after a move everybody
//! stands on a place of their own. 25 mm bases, five files.
use crate::acts::{PENDING_EPOCH_AOFR_BLOCK_MOVE as MOVE, PENDING_EPOCH_AOFR_HERO_FRONT_ROW as FRONT};
use crate::mv::step::MoveRules;
use crate::deployment::regiment_block_seats;
use crate::regiment::{block, hero_block_slots, own_slots, slot_offsets};
use crate::state::{Profiles, RegimentPose, State};
use crate::IN2M;
use std::rc::Rc;

const BASE: f64 = 0.025;

/// Unit 0 of `n` models with Hero unit 1 on a `hero` base (metres) in its front row, the front edge's middle at the
/// board's centre, facing +z; units 2 and 3 far away.
fn with_hero(n: usize, hero: [f64; 2]) -> State {
    let mut st = crate::sim::tests::four_unit_line();
    let own = vec![st.profiles.list[0].clone(); 4];
    let mut list = own;
    for (u, [w, d]) in [(0, [BASE; 2]), (1, hero)] {
        (list[u].game_system, list[u].base_w_mm, list[u].base_d_mm) = ("aofr".into(), w * 1000.0, d * 1000.0);
    }
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    st.roster = Rc::new(crate::state::Roster { keys: st.roster.keys.clone(), index: st.roster.index.clone(), profile: vec![0, 1, 2, 3] });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    let slots = hero_block_slots([BASE; 2], n, &[hero], 5);
    let front = slots.iter().take(n).map(|s| s[1]).fold(f64::MIN, f64::max) + BASE / 2.0;
    let at = |s: &[f64; 2]| [s[0], 0.0, s[1] - front];
    (st.positions[0], st.positions[1]) = (slots[..n].iter().map(at).collect(), vec![at(&slots[n])]);
    st.positions[2] = vec![[30.0 * IN2M, 0.0, 20.0 * IN2M]];
    st.positions[3] = vec![[-30.0 * IN2M, 0.0, 20.0 * IN2M]];
    (st.alive, st.wounds) = (vec![n as i64, 1, 1, 1], vec![vec![1; n], vec![1], vec![1], vec![1]]);
    st.radii = Rc::new(vec![vec![BASE / 2.0; n], vec![hero[0] / 2.0], vec![BASE / 2.0], vec![BASE / 2.0]]);
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 5, start_models: 10 }), None, None, None];
    st
}

/// The frame ends at the last occupied rank: ten models and a Hero on one place stand in three ranks, and so do ten and a
/// Hero on four; nine and a Hero fill two.
#[test]
fn the_frame_ends_behind_the_rank_the_hero_pushed_back() {
    for (n, hero, ranks) in [(10, [BASE; 2], 3.0), (9, [BASE; 2], 2.0), (10, [2.0 * BASE; 2], 3.0), (2, [2.0 * BASE; 2], 2.0), (10, [0.032; 2], 2.0)] {
        let b = block(&with_hero(n, hero), 0).unwrap();
        assert!((2.0 * b.half_extents[1] - ranks * BASE).abs() < 1e-9, "{n} models, Hero {hero:?}: {} ranks deep", 2.0 * b.half_extents[1] / BASE);
        assert!((b.centre[2] + ranks * BASE / 2.0).abs() < 1e-9, "{n} models, Hero {hero:?}: centre {}", b.centre[2]);
    }
}

/// The table gets the depth with the places, and it is the frame's: half of it ahead of the slots' origin lies the front
/// edge, where the foremost base ends. Losses that empty a rank make it shallower, and a Hero wider than the row the unit
/// started with stands beside it here too; before its epoch there is no answer.
#[test]
fn the_door_hands_out_the_frames_depth_with_the_places() {
    let four_wide = [4.0 * BASE, BASE];
    for (start, n, hero) in [(10, 10, [BASE; 2]), (10, 9, [BASE; 2]), (10, 10, [2.0 * BASE; 2]), (10, 2, [2.0 * BASE; 2]), (10, 10, [0.032; 2]),
        (10, 3, four_wide), (3, 3, four_wide), (3, 1, [2.0 * BASE; 2])] {
        let mut st = with_hero(n, hero);
        st.regiment[0].as_mut().unwrap().start_models = start as u16;
        let b = block(&st, 0).unwrap();
        let (slots, depth) = regiment_block_seats([BASE; 2], n, start, &[hero], 5, FRONT).unwrap();
        assert_eq!(slots[..n], own_slots(&st, 0, &b)[..], "{n} of {start} models, Hero {hero:?}");
        assert!((depth - 2.0 * b.half_extents[1]).abs() < 1e-9, "{n} of {start} models, Hero {hero:?}: {depth}");
        let ends = slots.iter().enumerate().map(|(i, s)| s[1] + if i < n { BASE } else { hero[1] } / 2.0).fold(f64::MIN, f64::max);
        assert!((ends - depth / 2.0).abs() < 1e-6, "{n} models, Hero {hero:?}: the front edge at {ends}, half the depth {}", depth / 2.0);
    }
    let alone = |n| regiment_block_seats([BASE; 2], n, 15, &[], 5, FRONT).unwrap().1 / BASE;
    assert_eq!([15, 11, 10, 5, 1].map(|n| alone(n).round()), [3.0, 3.0, 2.0, 1.0, 1.0], "a block without a Hero");
    let riders = regiment_block_seats([BASE, 2.0 * BASE], 10, 10, &[], 5, FRONT).unwrap().1;
    assert!((riders - 4.0 * BASE).abs() < 1e-9, "two ranks on bases twice as deep as wide: {riders}");
    assert!(regiment_block_seats([BASE; 2], 10, 10, &[[BASE; 2]], 5, FRONT - 1).is_none());
}

/// After an Advance straight ahead every model and the Hero stand six inches further, each on its own place.
#[test]
fn a_move_keeps_everybody_on_a_place_of_their_own() {
    for (n, hero) in [(10, [BASE; 2]), (9, [BASE; 2]), (10, [2.0 * BASE; 2]), (3, [2.0 * BASE; 2]), (10, [0.032; 2])] {
        let st = with_hero(n, hero);
        let land = MoveRules { rules_epoch: MOVE }.plain_move(&st, &crate::mv::step::tests::board(vec![]), 0, [0.0, 0.0, (12.0 * IN2M) as f32], 6.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert_eq!(land.movers.len(), n + 1);
        for (m, e) in land.movers.iter().zip(&land.end) {
            let from = st.positions[m.unit][m.model];
            assert!((f64::from(e[0]) - from[0]).abs() < 1e-4 && (f64::from(e[2]) - from[2] - 6.0 * IN2M).abs() < 1e-4,
                "{n} models, Hero {hero:?}: unit {} model {} from {from:?} to {e:?}", m.unit, m.model);
        }
    }
}

/// Frame and places ask one fit: a Hero four bases wide does not fit a unit that started with three models, whatever its
/// row could hold, so he pushes nobody back.
#[test]
fn a_hero_wider_than_the_starting_row_pushes_nobody_back() {
    let mut st = with_hero(3, [4.0 * BASE, BASE]);
    st.regiment[0].as_mut().unwrap().start_models = 3;
    let b = block(&st, 0).unwrap();
    assert!((2.0 * b.half_extents[1] - BASE).abs() < 1e-9, "one rank deep");
    assert_eq!(own_slots(&st, 0, &b), slot_offsets(&[[BASE; 2]; 3], 5));
}

/// A block with a joined Hero that stays where it is has not moved, and ground only its Hero's base would cover is taken
/// ground: read as one block through the drop's pose, from the block epoch to the joined-Aura one.
#[test]
fn a_still_block_with_its_hero_has_not_moved_and_the_hero_s_base_counts() {
    use crate::activation::{check_move, step_activation, ActStep, BlockPose, Check, Drop, Input};
    use crate::sim::ADVANCE;
    let statics = vec![crate::unit::UnitStatic { name: "Block".into(), ..Default::default() }; 4];
    let board = crate::mv::step::tests::board(vec![]);
    let hero = [2.0 * BASE; 2];
    for epoch in [MOVE, crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA] {
        let mut st = with_hero(10, hero);
        st.bands[0] = crate::state::Bands { advance: 6.0, rush: 12.0, ..Default::default() };
        let keys = st.roster.keys.clone();
        st.roster = Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
        st.player = vec![0, 0, 1, 1];
        let seams = crate::io::Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Default::default() };
        let chain: Vec<[f64; 3]> = st.positions[0].iter().chain(&st.positions[1]).copied().collect();
        let pose = BlockPose { anchor: st.regiment[0].unwrap().anchor, facing_rad: 0.0, ranks: None, walk: None };
        let inputs = [Input::Begin, Input::Placed { at: chain.clone(), trails: vec![], pose: Some(pose), free: false },
            Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        let ActStep::Done { state: after, .. } = step_activation(&statics, &st, "a", &board, seams, &inputs, true) else { panic!("epoch {epoch}: the step finishes") };
        assert_eq!((after.moved_round[0], after.act_moved_round[0]), (-1, -1), "epoch {epoch}: nobody moved");
        // 3" ahead, a unit stands where only the Hero's wide base comes to rest
        let mut near = st.clone();
        near.positions[2] = vec![[st.positions[1][0][0] - hero[0] / 2.0 - BASE / 2.0 + 0.004, 0.0, st.positions[1][0][2] + 3.0 * IN2M]];
        let drop = Drop { mode: ADVANCE, placed: chain.iter().map(|p| [p[0], p[1], p[2] + 3.0 * IN2M]).collect(),
            pose: Some(BlockPose { anchor: [pose.anchor[0], pose.anchor[1], pose.anchor[2] + 3.0 * IN2M], facing_rad: 0.0, ranks: None, walk: None }), ..Default::default() };
        assert!(matches!(check_move(&statics, &st, 0, seams, &board, &drop, true), Check::Ok { .. }), "epoch {epoch}: the way is free");
        let why = check_move(&statics, &near, 0, seams, &board, &drop, true);
        assert!(matches!(&why, Check::Refused { reason } if reason.contains("would end on")), "epoch {epoch}: {why:?}");
    }
}
