//! AoF: Regiments v3.6.1, Hold and Pivoting: a Hold turns the block by up to 180 degrees on the spot and what happens
//! during a turn is not movement. Start always declares Advance, so a block whose centre stayed has made a Hold.
use super::{tests::intent, *};
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE as BLOCK;
use crate::sim::tests::volley_landings::volley_line;
use crate::{regiment::block, regiment::Block, state::RegimentPose};

/// A block of two models at (0.3, 0.1) facing +Z with its joined Hero behind it, the enemy "b" 12" in front.
fn line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = volley_line();
    let profile = &mut std::rc::Rc::get_mut(&mut st.profiles).unwrap().list[0];
    profile.game_system = "aofr".into();
    (profile.base_w_mm, profile.base_d_mm) = (25.0, 25.0);
    statics[0].name = "Guard".into();
    statics[0].model_count = 2;
    (st.wounds[0], st.alive[0]) = (vec![1; 2], 2);
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 2];
    st.positions[0] = vec![[0.2875, 0.0, 0.1], [0.3125, 0.0, 0.1]];
    st.positions[1] = vec![[0.3, 0.0, 0.075]];
    st.positions[2] = vec![[0.3, 0.0, 0.1 + 12.0 * INCHES_TO_METERS], [0.33, 0.0, 0.1 + 12.0 * INCHES_TO_METERS]];
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.3, 0.0, 0.1125], frontage: 2, start_models: 2 });
    (st, statics)
}

/// A bare 6x4 table.
fn table() -> Terrain {
    Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS },
        ..Default::default()
    })
}

fn seams(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, tray_exact: true, hero_attach: true, ..Default::default() }
}

/// The block turned by `deg` about its centre and then shifted `east` inches.
fn placed(st: &State, deg: f64, east: f64) -> (Vec<[f64; 3]>, BlockPose) {
    let from = block(st, 0).unwrap();
    let centre = [from.centre[0] + east * INCHES_TO_METERS, from.centre[1], from.centre[2]];
    let to = Block { centre, facing_rad: from.facing_rad + deg.to_radians(), ..from };
    let at = st.positions[0].iter().chain(&st.positions[1]).map(|p| to.to_world(from.to_local(*p))).collect();
    (at, BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None })
}

/// The drop, then End with `declared` (and a shot at "b" where asked).
fn play(st: &State, statics: &[UnitStatic], epoch: u32, declared: i64, deg: f64, east: f64, shoot: bool) -> (Check, ActStep) {
    let (at, pose) = placed(st, deg, east);
    let drop = Drop { mode: declared, placed: at.clone(), pose: Some(pose), ..Default::default() };
    let check = check_move(statics, st, 0, seams(epoch), &table(), &drop, true);
    let order = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }, intent(declared, shoot.then_some("b"))];
    (check, step_activation(statics, st, "a", &table(), seams(epoch), &order, true))
}

#[track_caller]
fn done(step: ActStep) -> (State, Vec<LogLine>, bool) {
    match step {
        ActStep::Done { state, lines, volley_fired, .. } => (state, lines, volley_fired),
        other => panic!("{other:?}"),
    }
}

#[test]
fn a_block_that_only_turned_has_held() {
    let (st, statics) = line();
    for (epoch, declared, deg) in [(BLOCK, ADVANCE, 43.0_f64), (BLOCK, RUSH, 120.0), (222, ADVANCE, -150.0)] {
        let (check, step) = play(&st, &statics, epoch, declared, deg, 0.0, false);
        let Check::Ok { lines } = check else { panic!("{deg}: {check:?}") };
        assert_eq!(lines.iter().map(|l| l.text.clone()).collect::<Vec<_>>(), [format!("Pivot: Guard turns {} degrees (Hold: up to 180)", deg.abs())]);
        let (after, _, _) = done(step);
        assert!(after.moved_round[0] != after.round && after.act_moved_round[0] != after.round, "{deg}: stamped as moved");
        assert!((block(&after, 0).unwrap().facing_rad - deg.to_radians()).abs() < 1e-9, "{deg}");
    }
}

#[test]
fn below_the_block_move_a_turn_stays_a_move() {
    let (st, statics) = line();
    let (after, _, _) = done(play(&st, &statics, BLOCK - 1, ADVANCE, 43.0, 0.0, false).1);
    assert_eq!(after.moved_round[0], after.round);
}

#[test]
fn a_turn_past_90_with_a_step_is_refused() {
    let (st, statics) = line();
    let (check, step) = play(&st, &statics, BLOCK, ADVANCE, 120.0, 2.0, false);
    let Check::Refused { reason } = check else { panic!("{check:?}") };
    assert!(reason.contains("up to 90"), "{reason}");
    assert!(matches!(step, ActStep::Refused { .. }), "{step:?}");
}

#[test]
fn a_block_turned_under_rush_may_shoot() {
    let (st, statics) = line();
    let (at, pose) = placed(&st, 30.0, 0.0);
    let t = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }];
    assert_eq!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &t, Seams { rules_epoch: BLOCK, ..Default::default() }, &Default::default()), None);
    assert!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &t, Seams { rules_epoch: BLOCK - 1, ..Default::default() }, &Default::default()).is_some(), "below the block move the Rush stands");
    // the shot is open: the core asks the tray for the attack dice
    let step = play(&st, &statics, BLOCK, RUSH, 30.0, 0.0, true).1;
    assert!(matches!(&step, ActStep::NeedRoll { kind, .. } if *kind == "attack"), "{step:?}");
    let held_to_rush = play(&st, &statics, BLOCK - 1, RUSH, 30.0, 0.0, true).1;
    assert!(matches!(held_to_rush, ActStep::Refused { .. }), "{held_to_rush:?}");
}

/// The hand shakes while it turns: up to the drop floor the turn is taken about the start's centre, past it the block moved.
#[test]
fn a_drift_inside_the_drop_floor_lands_on_the_turns_place() {
    for hero in [true, false] {
        let (mut st, statics) = line();
        if !hero {
            st.positions[1].clear();
            (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
        }
        for (declared, deg) in [(ADVANCE, 60.0), (RUSH, 120.0)] {
            let (check, step) = play(&st, &statics, BLOCK, declared, deg, 0.09, false);
            assert!(matches!(check, Check::Ok { .. }), "{hero} {deg}: {check:?}");
            let (after, _, _) = done(step);
            let want = placed(&st, deg, 0.0).0;
            let got: Vec<_> = after.positions[0].iter().chain(&after.positions[1]).collect();
            assert!(got.len() == want.len() && got.iter().zip(&want).all(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) < 1e-9), "{hero} {deg}: {got:?} {want:?}");
            assert!(after.moved_round[0] != after.round, "{hero} {deg}: stamped as moved");
        }
        let (after, _, _) = done(play(&st, &statics, BLOCK, ADVANCE, 60.0, 0.11, false).1);
        assert_eq!(after.moved_round[0], after.round, "{hero}: 0.11 is a move");
        let (check, step) = play(&st, &statics, BLOCK, ADVANCE, 120.0, 0.11, false);
        assert!(matches!(check, Check::Refused { .. }) && matches!(step, ActStep::Refused { .. }), "{hero}: {check:?} {step:?}");
    }
}

/// A Shaken block keeps its 90 degrees, with the same drift.
#[test]
fn a_shaken_block_takes_the_same_drift_and_keeps_90_degrees() {
    let (mut st, statics) = line();
    st.shaken[0] = true;
    for (deg, east, ok) in [(60.0, 0.09, true), (60.0, 0.11, false), (120.0, 0.0, false)] {
        let (check, step) = play(&st, &statics, 222, ADVANCE, deg, east, false);
        assert_eq!((matches!(check, Check::Ok { .. }), matches!(step, ActStep::Done { .. })), (ok, ok), "{deg} {east}: {check:?} {step:?}");
    }
}

/// An untouched block has held as well: its Indirect gun fires at an enemy it cannot see.
#[test]
fn a_block_nobody_touched_has_held_for_indirect() {
    let (mut st, mut statics) = line();
    (statics[0].shoot[0].indirect, statics[0].shoot[0].indirect_los_needs_hold) = (true, true);
    st.los[0] = Some(std::rc::Rc::new([("b".to_string(), false)].into_iter().collect()));
    st.rebuild_sees();
    let seams = Seams { sighting: true, ..seams(BLOCK) };
    for (epoch, held) in [(BLOCK, true), (BLOCK - 1, false)] {
        let order = [Input::Begin, intent(ADVANCE, Some("b"))];
        let step = step_activation(&statics, &st, "a", &table(), Seams { rules_epoch: epoch, ..seams }, &order, true);
        assert_eq!(matches!(&step, ActStep::NeedRoll { kind, .. } if *kind == "attack"), held, "{epoch}: {step:?}");
    }
}

/// A Hero joined to the block turns with it; one drawn alone is a move of the unit.
#[test]
fn a_joined_hero_turns_with_the_block_or_the_unit_has_moved() {
    let (st, statics) = line();
    let from = block(&st, 0).unwrap();
    let to = Block { facing_rad: std::f64::consts::FRAC_PI_2, ..from };
    let turn = |p: &[f64; 3]| to.to_world(from.to_local(*p));
    let pose = BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None };
    for (hero, held) in [(turn(&st.positions[1][0]), true), ([0.3 + 3.0 * INCHES_TO_METERS, 0.0, 0.075], false)] {
        let at: Vec<_> = st.positions[0].iter().map(turn).chain([hero]).collect();
        let t = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }];
        for epoch in [BLOCK, 222] {
            assert_eq!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &t, Seams { rules_epoch: epoch, ..Default::default() }, &Default::default()).is_none(), held, "{hero:?} at {epoch}");
        }
    }
}

/// Before the Shaken pivot a Shaken block answers a turn as it did without the block's Hold: past 90 degrees it is refused.
#[test]
fn a_shaken_block_never_holds_by_turning() {
    let (mut st, statics) = line();
    st.shaken[0] = true;
    for epoch in [BLOCK, 213] {
        let (check, _) = play(&st, &statics, epoch, ADVANCE, 120.0, 0.0, false);
        assert!(matches!(check, Check::Refused { .. }), "{epoch}: {check:?}");
    }
}

/// Only the joined Hero is Shaken: the whole unit is, so the turn is its pivot and nothing else is allowed.
#[test]
fn a_unit_with_a_shaken_hero_pivots_and_does_nothing_else() {
    let (mut st, statics) = line();
    st.shaken[1] = true;
    for (deg, east, ok) in [(45.0, 0.0, true), (120.0, 0.0, false), (0.0, 2.0, false)] {
        let (at, pose) = placed(&st, deg, east);
        for enforce in [true, false] {
            let drop = Drop { mode: ADVANCE, placed: at.clone(), pose: Some(pose), ..Default::default() };
            let check = check_move(&statics, &st, 0, seams(214), &table(), &drop, enforce);
            assert_eq!(matches!(check, Check::Ok { .. }), ok, "{deg} {east} {enforce}: {check:?}");
            let order = [Input::Begin, Input::Placed { pose: Some(pose), at: at.clone(), trails: vec![], free: false }, intent(ADVANCE, None)];
            let step = step_activation(&statics, &st, "a", &table(), seams(214), &order, enforce);
            assert_eq!(matches!(step, ActStep::Done { .. }), ok, "{deg} {east} {enforce}: {step:?}");
            if let ActStep::Done { state, lines, .. } = step {
                assert!(!state.shaken[0] && !state.shaken[1], "the unit recovers");
                assert!(lines.iter().any(|l| l.text == "Shaken: Guard turns 45 degrees and stays idle"), "{lines:?}");
            }
        }
    }
}

/// Six on 25 mm bases, five wide: the rear model fell to the walk's Dangerous test, the pose still names two ranks. The
/// five that stand turn about the centre of those two ranks (Advanced Rules v3.6.1, Hold and Pivoting).
#[test]
fn a_turn_after_a_lost_rank_is_still_a_hold() {
    let (mut st, mut statics) = line();
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    statics[0].model_count = 6;
    (st.wounds[0], st.alive[0]) = (vec![1; 5], 5);
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 5];
    st.positions[0] = (0..5).map(|i| [0.25 + 0.025 * f64::from(i), 0.0, 0.1]).collect();
    st.positions[1] = vec![[1.0, 0.0, -0.5]];   // the Hero, on his own here, stands far off
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.3, 0.0, 0.1125], frontage: 5, start_models: 6 });
    let deep = BlockPose { anchor: [0.0; 3], facing_rad: 0.0, ranks: Some(2), walk: None };
    let from = block(&crate::regiment::walked(&st, 0, Some(deep)), 0).unwrap();
    for (deg, shoot) in [(90.0_f64, false), (30.0, true)] {
        let to = Block { facing_rad: deg.to_radians(), ..from };
        let at: Vec<_> = st.positions[0].iter().map(|p| to.to_world(from.to_local(*p))).collect();
        let pose = BlockPose { anchor: to.to_world([0.0, from.half_extents[1]]), facing_rad: to.facing_rad, ranks: Some(2), walk: None };
        let order = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }, intent(RUSH, shoot.then_some("b"))];
        let lines = match step_activation(&statics, &st, "a", &table(), seams(BLOCK), &order, true) {
            ActStep::NeedRoll { kind: "attack", lines, .. } if shoot => lines,   // Rush refuses nothing: the volley is rolled
            step => {
                let (after, lines, _) = done(step);
                assert!(!shoot, "{deg}: nothing fired, {lines:?}");
                assert!(after.moved_round[0] != after.round && after.act_moved_round[0] != after.round, "{deg}: stamped as moved");
                lines
            }
        };
        assert!(lines.iter().any(|l| l.text == format!("Pivot: Guard turns {deg} degrees (Hold: up to 180)")), "{deg}: {lines:?}");
    }
}

/// The same lost rank, then the step and turn a rolled activation move allows a Hold: its inches are measured with the two
/// ranks the walk was made with (0.2 inches forward, then 30 degrees: shorter than the lost half rank).
#[test]
fn a_rolled_step_after_a_lost_rank_is_measured_at_the_walks_depth() {
    let (mut st, _) = line();
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    (st.wounds[0], st.alive[0]) = (vec![1; 5], 5);
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 5];
    st.positions[0] = (0..5).map(|i| [0.25 + 0.025 * f64::from(i), 0.0, 0.1]).collect();
    st.positions[1] = vec![[1.0, 0.0, -0.5]];
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.3, 0.0, 0.1125], frontage: 5, start_models: 6 });
    let deep = BlockPose { anchor: [0.0; 3], facing_rad: 0.0, ranks: Some(2), walk: None };
    let from = block(&crate::regiment::walked(&st, 0, Some(deep)), 0).unwrap();
    let to = Block { centre: [from.centre[0], from.centre[1], from.centre[2] + 0.2 * INCHES_TO_METERS], facing_rad: 30.0_f64.to_radians(), ..from };
    let placed = st.positions[0].iter().map(|p| to.to_world(from.to_local(*p))).collect();
    let pose = BlockPose { anchor: to.to_world([0.0, from.half_extents[1]]), facing_rad: to.facing_rad, ranks: Some(2), walk: None };
    let drop = Drop { mode: ADVANCE, placed, pose: Some(pose), ..Default::default() };
    let walked = super::rolled_hold::walked_each(&st, 0, &drop, seams(BLOCK), &table()).expect("a way the judge takes")[0].1;
    assert!((walked - 0.2).abs() < 0.02, "walked {walked}");
}

/// The Dangerous test of a turned block takes its last squad model before the attack: what was a Hold when the block
/// turned stays one for the Hero who is left (AoF: Regiments Advanced Rules v3.6.1, Hold and Pivoting).
#[test]
fn a_loss_after_the_turn_keeps_the_hold() {
    let (mut st, statics) = line();
    (st.wounds[0], st.alive[0]) = (vec![1], 1);
    st.positions[0].truncate(1);
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125];
    let bad = Terrain::build(&crate::terrain::PlainTerrain {
        cells: (0..24).flat_map(|x| (0..16).map(move |y| [f64::from(x), f64::from(y), crate::terrain::DANGEROUS as f64])).collect(),
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCHES_TO_METERS },
        ..Default::default()
    });
    let (at, pose) = placed(&st, 37.0, 0.0);
    let args = crate::dangerous::DangerousArgs { walked: Some((at.clone(), vec![Vec::new(); 2])), pose: Some(pose), ..Default::default() };
    let faces: Vec<u8> = std::iter::once(1).chain(std::iter::repeat_n(6, 11)).collect();
    let step = |faces: &[Vec<u8>]| crate::dangerous::step_dangerous(&statics, &st, "a", &bad, &args, seams(BLOCK), faces, "");
    let crate::dangerous::DangerousStep::NeedRoll { count, .. } = step(&[]) else { panic!("the turn is taken in Dangerous Terrain") };
    let crate::dangerous::DangerousStep::Done { state: next, .. } = step(&[faces[..count as usize].to_vec()]) else { panic!("done") };
    assert!(next.positions[0].is_empty() && next.positions[1].len() == 1, "the squad is gone, the Hero is left");
    let paid = Input::Paid { start: true, dangerous: true, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let order = [Input::Begin, paid, Input::Placed { pose: Some(pose), at: vec![at[1]], trails: vec![], free: false }, intent(ADVANCE, None)];
    let (end, _, _) = done(step_activation(&statics, &next, "a", &bad, seams(BLOCK), &order, true));
    for u in [0, 1] {
        assert_eq!((end.moved_round[u], end.act_moved_round[u]), (st.moved_round[u], st.act_moved_round[u]), "unit {u}");
    }
    assert!((end.positions[1][0][0] - at[1][0]).abs() + (end.positions[1][0][2] - at[1][2]).abs() < 1e-6, "the Hero stands where the turn put him");
}

/// Game 43009 R4 (Elite Weapon Masters): charger starts with `moved_round == round` already stamped by the
/// pre-charge glide, charges 1" into contact, loses a host model, and steps back 1" to the exact route-start
/// coordinates and pose. `step_delta` must still mark charger + joined Hero as `moved` with `positions` and `pose`,
/// so `_land_positions` moves the table back out of contact.
#[test]
fn a_charge_returning_to_start_still_sends_positions_and_pose() {
    let (mut before, _) = line();
    before.round = 4;
    before.moved_round[0] = 4;
    before.moved_round[1] = 4;
    let mut after = before.clone();
    // Charger loses 1 host model in melee, steps back to exact route-start spot & pose.
    after.positions[0].pop();
    after.wounds[0].pop();
    after.alive[0] = 1;
    let charge_t = [
        Input::Begin,
        Input::Intent { kind: CHARGE, shoot: None, charge: Some("b".into()), split: None, teleport: None, no_step: false, no_defender_step: false },
    ];
    let rows = step_delta(&before, &after, "a", &charge_t);
    let host = rows.iter().find(|r| r.key == "a").expect("charger row");
    assert!(host.moved, "charger must be marked moved even when end matches start");
    assert_eq!(host.positions, after.positions[0], "charger end positions must be sent");
    assert_eq!(host.pose, after.regiment[0], "charger end pose must be sent");
    let hero = rows.iter().find(|r| r.key == before.roster.keys[1]).expect("joined hero row");
    assert!(hero.moved, "joined hero of charger must be marked moved");
    assert_eq!(hero.positions, after.positions[1], "joined hero end positions must be sent");
}

/// Game 43009 R2 (Scorchers + Harbinger of Change) and a single block without a Hero: a pure turn about the start
/// centre reports `block_only_turned == true` (a Hold, no `moved_round` stamp), while translating or charging is `false`.
#[test]
fn a_block_turn_only_is_reported_with_and_without_hero() {
    let (st_hero, _) = line();
    let (at_turn, pose_turn) = placed(&st_hero, 4.0, 0.0);
    assert!(block_only_turned(&st_hero, 0, ADVANCE, &at_turn, Some(pose_turn), BLOCK), "hero-joined 4 deg turn is Hold");
    assert!(!block_only_turned(&st_hero, 0, CHARGE, &at_turn, Some(pose_turn), BLOCK), "Charge is never turn-only");
    let (at_walk, pose_walk) = placed(&st_hero, 4.0, 2.0);
    assert!(!block_only_turned(&st_hero, 0, ADVANCE, &at_walk, Some(pose_walk), BLOCK), "2 in translation is moved");

    // Single block without a joined Hero (previously skipped by `alive.size() > 1`).
    let (mut st_solo, _) = line();
    (st_solo.attached, st_solo.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    let from = block(&st_solo, 0).unwrap();
    let to = Block { facing_rad: from.facing_rad + 45.0_f64.to_radians(), ..from };
    let at_solo: Vec<_> = st_solo.positions[0].iter().map(|p| to.to_world(from.to_local(*p))).collect();
    let pose_solo = BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None };
    assert!(block_only_turned(&st_solo, 0, ADVANCE, &at_solo, Some(pose_solo), BLOCK), "single block 45 deg turn is Hold");
}

#[test]
fn a_block_that_arrives_stands_with_its_front() {
    let (mut held, statics) = line();
    held.positions[0] = Vec::new();   // held in reserve
    (held.dormant_models, held.dormant_wounds) = (vec![0; held.positions.len()], vec![Vec::new(); held.positions.len()]);
    (held.dormant_models[0], held.dormant_wounds[0]) = (2, vec![1; 2]);
    let arrive = |epoch| {
        let mut st = held.clone();
        crate::deployment::arrive_unit(&mut st, 0, (0.3, 0.6), 2, &statics[0], &[(0.0, 0.0), (0.025, 0.0)], epoch);
        let mid = st.positions[0].iter().fold([0.0, 0.0], |a, p| [a[0] + p[0] / 2.0, a[1] + p[2] / 2.0]);
        let centre = crate::regiment::block(&st, 0).unwrap().centre;
        ((centre[0] - mid[0]).hypot(centre[2] - mid[1]) / INCHES_TO_METERS, st.regiment[0].unwrap().anchor)
    };
    let (off, _) = arrive(BLOCK);
    assert!(off < 0.01, "the front stayed {off:.1}\" behind");
    assert_eq!(arrive(BLOCK - 1).1, held.regiment[0].unwrap().anchor);
}

/// A short last rank and a Hero in the front row move the models' mean off the middle of the block.
#[test]
fn an_arriving_block_with_a_short_last_rank_keeps_its_front() {
    for hero in [false, true] {
        let (mut held, statics) = line();
        held.positions[0] = Vec::new();   // held in reserve
        (held.dormant_models, held.dormant_wounds) = (vec![0; held.positions.len()], vec![Vec::new(); held.positions.len()]);
        (held.dormant_models[0], held.dormant_wounds[0]) = (7, vec![1; 7]);
        held.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [0.3, 0.0, 0.1125], frontage: 5, start_models: 7 });
        if !hero {
            held.attached = std::rc::Rc::new(vec![vec![]; 4]);
        }
        let of_hero = held.roster.profile[1];
        let profile = &mut std::rc::Rc::get_mut(&mut held.profiles).unwrap().list[of_hero];
        (profile.base_w_mm, profile.base_d_mm) = (25.0, 25.0);
        // the models land on the block's own places around the spot
        let heroes = vec![[0.025, 0.025]; usize::from(hero)];
        let places: Vec<(f64, f64)> = crate::regiment::hero_block_slots([0.025, 0.025], 7, &heroes, 5)[..7].iter().map(|s| (s[0], s[1])).collect();
        crate::deployment::arrive_unit(&mut held, 0, (0.3, 0.6), 2, &statics[0], &places, BLOCK);
        let centre = block(&held, 0).unwrap().centre;
        let off = (centre[0] - 0.3).hypot(centre[2] - 0.6) / INCHES_TO_METERS;
        assert!(off < 0.01, "hero {hero}: the block stands {off:.2}\" off its models");
    }
}

/// Models set down without the block's pose would leave its front where it stood.
#[test]
fn a_block_placed_without_its_pose_is_refused() {
    let (st, statics) = line();
    let step = |epoch, east: f64| {
        let (at, _) = placed(&st, 0.0, east);
        let order = [Input::Begin, Input::Placed { pose: None, at, trails: vec![], free: false }, intent(ADVANCE, None)];
        step_activation(&statics, &st, "a", &table(), seams(epoch), &order, true)
    };
    let refused = |s| matches!(s, ActStep::Refused { reason, .. } if reason == "Guard: a block is set down with its pose");
    assert!(refused(step(BLOCK, 3.0)));
    done(step(BLOCK, 0.0));   // the rows of a cast or a charge name where the models stand
    assert!(!refused(step(BLOCK - 1, 3.0)));
    let (mut at, _) = placed(&st, 0.0, 0.0);
    at.last_mut().unwrap()[0] += 3.0 * INCHES_TO_METERS;   // the joined Hero walked alone, the squad stood
    let order = [Input::Begin, Input::Placed { pose: None, at, trails: vec![], free: false }, intent(ADVANCE, None)];
    assert!(refused(step_activation(&statics, &st, "a", &table(), seams(BLOCK), &order, true)), "a Hero moves the block too");
}

#[path = "activation_block_placed.rs"]
mod placed;
