//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (AoF: Regiments Advanced Rules v3.6.1, Charge Moves; spec RG-16c): a charge a player
//! places passes the same check as the computer's. An end as good as the search's, on the same side with as many models in
//! contact, is taken where the player put it; a pose within 0.1" of one stands exactly on it; any other is refused and
//! nothing moves. The end poses are worked out by hand: the target's frame is 5 bases wide and 2 deep at the centre.
use super::block_move::piece_board;
use super::charge_reach::{facing_off, put, BASE_IN, BASE_M};
use crate::activation::{step_activation, ActStep, BlockPose, Input};
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;
use crate::io::Seams;
use crate::regiment::Block;
use crate::regiment_move::{check, Mode, Pose};
use crate::sim::CHARGE;
use crate::state::State;
use crate::terrain::Terrain;
use crate::unit::UnitStatic;
use crate::IN2M;

/// The charger's frame centre when it stands flush on the target's front: one half depth of each block in front of it.
const FRONT_Z: f64 = 2.0 * BASE_M;

/// A target of ten, five wide, at the centre facing +z, and a charger of `m` models `files` wide at `at` inches facing `deg`.
pub(super) fn duel(m: usize, files: u8, at: [f64; 2], deg: f64) -> State {
    let mut st = facing_off(10, m, files, at, deg);
    let keys = st.roster.keys.clone();
    st.roster = std::rc::Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0; 4] });
    st.player = vec![0, 1, 1, 1];
    st.alive[0] = m as _;
    st.alive[1] = 10;
    let mut list = st.profiles.list.clone();
    list[0].name = "Block".into();
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.radii = std::rc::Rc::new(vec![vec![BASE_M / 2.0; 10]; 4]);
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![]; 4]), std::rc::Rc::new(vec![None; 4]));
    st.bands[0] = crate::state::Bands { advance: 6.0, rush: 12.0, ..Default::default() };
    st
}

/// The activation step of unit 0: with `to` a player drops its block there and declares the Charge, without it the
/// computer declares alone. Every die shows 1.
fn charge(st: &State, to: Option<([f64; 2], f64)>) -> ActStep {
    charge_over(st, &crate::mv::step::tests::board(vec![]), to)
}

fn charge_over(st: &State, terrain: &Terrain, to: Option<([f64; 2], f64)>) -> ActStep {
    charge_rolled(st, terrain, to, 0.0, NEW)
}

/// `rolled`: the inches the unit's Bounding roll gave at the activation's start.
fn charge_rolled(st: &State, terrain: &Terrain, to: Option<([f64; 2], f64)>, rolled: f64, epoch: u32) -> ActStep {
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }; 4];
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Default::default() });
    let target = st.roster.keys[1].clone();
    let mut inputs = vec![Input::Begin];
    if rolled > 0.0 {
        inputs.push(Input::Paid { start: false, dangerous: false, beats: false, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: rolled.into() });
    }
    if let Some(([x, z], deg)) = to {
        let yaw: f64 = deg.to_radians();
        let at = check(st, 0, "Block", Pose { centre: [x, 0.0, z], facing_rad: yaw }, Mode::Charge, 40.0).map_or_else(|_| placed(st, [x, z], deg), |mv| mv.placed);
        let half = crate::regiment::block(st, 0).expect("a block").half_extents[1];
        let pose = BlockPose { anchor: [x + yaw.sin() * half, 0.0, z + yaw.cos() * half], facing_rad: yaw, ranks: None, walk: None };
        inputs.push(Input::Placed { at, trails: vec![], pose: Some(pose), free: false });
    }
    inputs.push(Input::Intent { kind: CHARGE, shoot: None, charge: Some(target), split: None, no_step: true, no_defender_step: true, teleport: None });
    loop {
        match step_activation(&statics, st, &st.roster.keys[0], terrain, seams, &inputs, true) {
            ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![1; faces])),
            done => return done,
        }
    }
}

/// Unit 0's models in their slots of its frame centred at `at` (metres) facing `deg`.
pub(super) fn placed(st: &State, at: [f64; 2], deg: f64) -> Vec<[f64; 3]> {
    let b = crate::regiment::block(st, 0).expect("a block");
    let to = Block { centre: [at[0], 0.0, at[1]], facing_rad: deg.to_radians(), ..b };
    st.positions[0].iter().map(|&p| to.to_world(b.to_local(p))).collect()
}

#[track_caller]
fn done(step: ActStep) -> (State, Vec<String>) {
    match step {
        ActStep::Done { state, lines, .. } => (state, lines.into_iter().map(|l| l.text).collect()),
        other => panic!("expected a finished charge, got {other:?}"),
    }
}

#[track_caller]
fn refused(step: ActStep) -> String {
    match step {
        ActStep::Refused { reason, .. } => reason,
        other => panic!("expected a refusal, got {other:?}"),
    }
}

/// Unit `u`'s frame centre stands at `at` (metres) facing `deg`, to a tenth of a millimetre.
#[track_caller]
fn stands(st: &State, u: usize, at: [f64; 2], deg: f64) {
    let b = crate::regiment::block(st, u).expect("a block");
    let off = (b.centre[0] - at[0]).hypot(b.centre[2] - at[1]);
    let turned = (b.facing_rad - deg.to_radians()).rem_euclid(std::f64::consts::TAU);
    assert!(off < 1e-4 && turned.min(std::f64::consts::TAU - turned) < 1e-3, "unit {u} stands {off} m off, facing {}", b.facing_rad.to_degrees());
}

#[test]
fn a_dragged_front_charge_lands_and_names_the_side() {
    let st = duel(10, 5, [0.0, 6.0], 180.0);
    let (after, lines) = done(charge(&st, Some(([0.0, FRONT_Z], 180.0))));
    stands(&after, 0, [0.0, FRONT_Z], 180.0);
    assert!(lines.iter().any(|l| l == "Charge: Block hits Block in the FRONT"), "{lines:?}");
}

#[test]
fn a_dragged_flank_charge_is_a_flank_charge() {
    let st = duel(10, 5, [6.0, 0.0], 270.0);
    let (after, lines) = done(charge(&st, Some(([3.5 * BASE_M, 0.0], 270.0))));
    stands(&after, 0, [3.5 * BASE_M, 0.0], 270.0);
    assert!(lines.iter().any(|l| l.starts_with("Charge: Block hits Block in the") && l.ends_with("FLANK")), "{lines:?}");
}

/// RG-16c: 3 files against 5, dropped half a base beside the search's place with all 3 files in contact.
#[test]
fn another_place_as_good_as_the_search_s_is_taken() {
    let st = duel(6, 3, [0.0, 6.0], 180.0);
    let (after, _) = done(charge(&st, Some(([0.5 * BASE_M, FRONT_Z], 180.0))));
    stands(&after, 0, [0.5 * BASE_M, FRONT_Z], 180.0);
}

#[test]
fn a_pose_within_the_tolerance_stands_exactly_on_the_end() {
    let st = duel(10, 5, [0.0, 6.0], 180.0);
    let (after, _) = done(charge(&st, Some(([0.0, FRONT_Z + 0.05 * IN2M], 180.0))));
    stands(&after, 0, [0.0, FRONT_Z], 180.0);
}

/// RG-16c: half an inch short of every legal end.
#[test]
fn a_drop_short_of_every_end_is_refused_with_its_reason() {
    let st = duel(10, 5, [0.0, 6.0], 180.0);
    assert_eq!(refused(charge(&st, Some(([0.0, FRONT_Z + 0.5 * IN2M], 180.0)))),
        "Block: a charge ends in contact. 0 of 5 models in contact. Move 0.5\" closer.");
}

/// A Hero on the near flank stands one base width nearer than the block he joined.
#[test]
fn a_short_charge_measures_to_the_target_s_joined_hero() {
    let mut st = duel(10, 5, [10.0, 0.0], 270.0);
    std::rc::Rc::make_mut(&mut st.attached)[1].push(2);
    std::rc::Rc::make_mut(&mut st.attached_to)[2] = Some(1);
    super::own_base(&mut st, &[2], BASE_M);
    (st.positions[2], st.alive[2], st.wounds[2]) = (vec![[3.0 * BASE_M, 0.0, 0.0]], 1, vec![1]);
    let x = 4.5 * BASE_M + 0.5 * IN2M;
    let why = refused(charge(&st, Some(([x, 0.0], 270.0))));
    assert!(why.ends_with("Move 0.5\" closer."), "{why}");
}

/// Flush on the front but with fewer models than the block can bring there: not as good, refused.
#[test]
fn a_drop_with_fewer_models_in_contact_is_refused() {
    let st = duel(10, 5, [0.0, 6.0], 180.0);
    assert_eq!(refused(charge(&st, Some(([3.0 * BASE_M, FRONT_Z], 180.0)))),
        "Block: a charge ends in contact. 2 of 5 models in contact. Slide along the edge to reach more models.");
}

/// The computer's charge and a player's drop on the same end leave the same table.
#[test]
fn the_computer_s_end_dragged_by_a_player_gives_the_same_table() {
    let st = duel(10, 5, [1.5, 6.0], 160.0);
    let (computer, _) = done(charge(&st, None));
    let b = crate::regiment::block(&computer, 0).expect("a block");
    let (player, _) = done(charge(&st, Some(([b.centre[0], b.centre[2]], b.facing_rad.to_degrees()))));
    for u in 0..2 {
        let far = computer.positions[u].iter().zip(&player.positions[u]).map(|(a, z)| (a[0] - z[0]).hypot(a[2] - z[2])).fold(0.0, f64::max);
        assert!(far < 1e-4, "unit {u}: a model stands {far} m off the computer's");
    }
}

/// RG-16c: 3 files against 5. Beyond two base widths off the middle one file stands past the target; a drop within 0.1"
/// of the last place with all three takes that place, one beyond does not.
#[test]
fn a_drop_beside_the_last_place_with_every_model_takes_it() {
    let st = duel(6, 3, [0.0, 6.0], 180.0);
    let edge = 2.0 * BASE_M;
    let (after, _) = done(charge(&st, Some(([edge + 0.04 * IN2M, FRONT_Z], 180.0))));
    stands(&after, 0, [edge, FRONT_Z], 180.0);
    assert_eq!(refused(charge(&st, Some(([edge + 0.11 * IN2M, FRONT_Z], 180.0)))),
        "Block: a charge ends in contact. 2 of 3 models in contact. Slide along the edge to reach more models.");
}

/// RG-16c: two thin walls, each with a gap a hair wider than one base, that only a way on one slope passes. The search
/// samples its aims and misses it; the player's own end is judged by itself, with its own approach and slide.
#[test]
fn a_way_the_search_misses_does_not_refuse_the_player_s_own_end() {
    let mut st = duel(1, 1, [0.0, 6.0], 0.0);
    put(&mut st, 0, 1, 1, [0.0, 0.0], 0.0);
    put(&mut st, 1, 1, 1, [0.0, 13.0], 180.0);
    st.bands[0].rush = 13.0;
    let half_gap = (BASE_IN * 1.00125 + 0.01) / 2.0;
    let walls: Vec<[[f64; 2]; 2]> = [(3.0, 0.15), (10.5, 0.525)].iter()
        .flat_map(|&(z, x)| [[-20.0, x - half_gap], [x + half_gap, 20.0]].map(|[a, b]| [[a * IN2M, z * IN2M], [b * IN2M, z * IN2M]]))
        .collect();
    let t = piece_board(0, &[], &walls, &[]);
    assert!(crate::mv::block::block_charge(&st, &t, 0, 1, 13.0, NEW).expect("a block").is_err(), "the search misses the way");
    let end = [0.6 * IN2M, 13.0 * IN2M - BASE_M];
    let (after, _) = done(charge_over(&st, &t, Some((end, 0.0))));
    stands(&after, 0, end, 0.0);
}

/// RG-07: the inches rolled at the start count for a placed charge too, on the check and on the landing.
#[test]
fn a_placed_charge_reaches_as_far_as_its_rolled_inches() {
    let st = duel(10, 5, [0.0, FRONT_Z / IN2M + 13.0], 180.0);
    let board = crate::mv::step::tests::board(vec![]);
    let at = Some(([0.0, FRONT_Z], 180.0));
    assert!(matches!(charge_over(&st, &board, at), ActStep::Refused { .. }), "13\" is beyond the 12\" band");
    let (after, _) = done(charge_rolled(&st, &board, at, 2.0, NEW));
    let pose = after.regiment[0].expect("a block");
    assert!((pose.anchor[2] - BASE_M).abs() < 1e-6, "the landing stands flush on the front: {pose:?}");
}

/// 8.8" through a wood with 3" rolled; a turn on the way is free and wins the block an inch, not two. RED: held to 6" in all, by the check, the landing and the ruler alike.
#[test]
fn a_placed_charge_has_six_inches_after_its_rolled_ones() {
    use crate::acts::PENDING_EPOCH_START_STEP_LIMIT as OWN;
    let mut st = duel(10, 5, [0.0, FRONT_Z / IN2M + 8.8], 180.0);
    let wood = piece_board(crate::terrain::FOREST, &[[11.0, 13.0], [12.0, 13.0], [10.0, 13.0], [13.0, 13.0]], &[], &[]);
    let at = Some(([0.0, FRONT_Z], 180.0));
    let (after, _) = done(charge_rolled(&st, &wood, at, 3.0, OWN));
    // it was fought, and the block stepped its inch back
    let back_in = (after.regiment[0].expect("a block").anchor[2] - BASE_M) / IN2M;
    assert!((back_in - 1.0).abs() < 1e-2 && after.walk_start.is_none(), "{back_in}");
    for (rolled, epoch) in [(1.0, OWN), (3.0, OWN - 1)] {
        assert!(matches!(charge_rolled(&st, &wood, at, rolled, epoch), ActStep::Refused { .. }), "{rolled}\" rolled at {epoch}");
    }
    let statics = [UnitStatic { name: "Block".into(), ..Default::default() }];
    let mut shown = |rolled: f64, epoch: u32| {
        st.command_epoch = epoch;
        let seams = Seams { rules_epoch: epoch, ..Default::default() };
        crate::regiment_move::trace::preview(&st, 0, &statics, &wood, [0.9144, 0.6096], Mode::Charge, rolled, &[], Some(1), seams).unwrap().reason
    };
    assert_eq!(shown(3.0, OWN), None);
    assert!(shown(1.0, OWN).is_some() && shown(3.0, OWN - 1).is_some());
}

#[test]
fn charge_after_a_pickup_must_match_the_unrestricted_contact() {
    use crate::regiment_move::trace::preview;
    let terrain = crate::mv::step::tests::board(vec![]);
    let seams = Seams { rules_epoch: 222, ..Default::default() };
    let statics = [UnitStatic { name: "Block".into(), ..Default::default() }];
    let turned_at = |x: f64, deg: f64| {
        let mut st = duel(10, 5, [x, 7.], 180.);
        st.command_epoch = 222;
        let pickup = Pose { centre: [x * IN2M, 0., 7. * IN2M], facing_rad: deg.to_radians() };
        (preview(&st, 0, &statics, &terrain, [0.9144, 0.6096], Mode::Charge, 0., &[pickup], Some(1), seams).unwrap(), pickup)
    };
    // the walked way is the one candidate: straight on from the turn and the closing slide bring all five
    assert_eq!(turned_at(5., 199.9391084).0.reason, None);
    // from here the same way brings three of the five a free approach brings: only taking the turn back helps
    let (hit, pickup) = turned_at(7., 195.);
    assert_eq!(hit.reason.as_deref(), Some("Block: a charge ends in contact. 3 of 5 models in contact. Take the turn back to reach more models."));
    assert_eq!(hit.accepted, [pickup]);
    assert_eq!(hit.pose, pickup);
    assert!(hit.target_pose.is_none());
}

/// The same board when the charge is carried out: the way walked says where the block went, not how much contact is enough.
#[test]
fn a_walked_way_with_less_contact_is_not_carried_out() {
    use crate::regiment_move::{charge_end, check, Band, Ground, Mode as Legs};
    let terrain = crate::mv::step::tests::board(vec![]);
    let mut st = duel(10, 5, [7., 7.], 180.);
    st.command_epoch = 222;
    let pickup = Pose { centre: [7. * IN2M, 0., 7. * IN2M], facing_rad: 195f64.to_radians() };
    let walked = check(&st, 0, "Block", pickup, Legs::Charge, Band::Stepping(1e9)).expect("a leg").path;
    let own = crate::mv::block::with_charge_ground(&st, &terrain, 0, 1, 12.0, 222, |ground, name, holds| {
        charge_end(&st, 0, 1, name, 12.0, holds, &Ground { table: ground.table.clone(), walked: Some(walked), ..ground })
    }).expect("the walked way reaches the target");
    let b = crate::regiment::block(&st, 0).expect("a block");
    let front = |p: Pose| {
        let at = crate::regiment::Block { centre: p.centre, facing_rad: p.facing_rad, ..b };
        (at.to_world([0.0, at.half_extents[1]]), at.facing_rad)
    };
    let (anchor, facing_rad) = front(own.charger);
    let pose = crate::activation::BlockPose { anchor, facing_rad, ranks: None, walk: Some(front(pickup)) };
    let why = crate::mv::block::placed_charge(&st, &terrain, 0, 1, &pose, 12.0, 222).expect("a block").expect_err("too little contact");
    assert!(why.contains("3 of 5"), "{why}");
}

/// Spec RG-15d's scene: a charger 5 wide, 6" from its target, and between them two units that leave `gap_in` open.
fn walls(gap_in: f64) -> State {
    let mut st = duel(10, 5, [0.0, 8.0], 180.0);
    for (u, side) in [(2, -1.0), (3, 1.0)] {
        put(&mut st, u, 5, 5, [side * (gap_in + 5.0 * BASE_IN) / 2.0, 4.0], 0.0);
        st.alive[u] = 5;
    }
    st
}

/// The frame centre of the charger standing against those walls (metres).
const AT_WALLS: f64 = (4.0 + 1.5 * BASE_IN) * IN2M;

/// RG-15d: one model has a way through the gap, the block has none. The player's charge stands as close as the block can
/// come, is logged, and no melee follows. The computer is offered none.
#[test]
fn a_charge_with_no_way_into_contact_ends_as_close_as_the_block_can_come() {
    let st = walls(1.2);
    let (after, lines) = done(charge(&st, Some(([0.0, AT_WALLS], 180.0))));
    let pose = after.regiment[0].expect("a block");
    assert!((pose.anchor[2] - (AT_WALLS - BASE_M)).abs() < 1e-6, "{pose:?}");
    assert!(lines.iter().any(|l| l == "Block: no way into contact - the charge ends short of Block, no melee"), "{lines:?}");
    assert_eq!((after.alive[0], after.alive[1]), (st.alive[0], st.alive[1]), "nobody strikes");
    let statics = vec![UnitStatic { name: "Block".into(), ..Default::default() }];
    let offered = crate::menu::charge_executes_at(&st, &crate::mv::step::tests::board(vec![]), &statics, 0, 1, NEW);
    assert!(!offered, "the computer is offered no such charge");
}

#[test]
fn a_charge_short_of_where_it_could_stand_is_refused() {
    let st = walls(1.2);
    assert_eq!(refused(charge(&st, Some(([0.0, AT_WALLS + 2.0 * IN2M], 180.0)))),
        "Block: no way into contact - the charge ends square on the front of Block, as close as the block can come");
}

/// With the gap narrower than one base no model has a way: there is no charge to declare.
#[test]
fn without_a_way_for_any_model_no_charge_is_declared() {
    let why = refused(charge(&walls(0.5), Some(([0.0, AT_WALLS], 180.0))));
    assert!(!why.contains("as close as the block can come"), "{why}");
}

/// RG-16c: a pose within 0.1" of the closest end counts, and the block then stands on that end, not where it was let go.
#[test]
fn a_short_charge_dropped_a_little_off_stands_on_the_exact_end() {
    let st = walls(1.2);
    for (dx, dz) in [(0.0, 0.05), (0.05, 0.0)] {
        let step = charge(&st, Some(([dx * IN2M, AT_WALLS + dz * IN2M], 180.0)));
        assert!(matches!(step, ActStep::Done { .. }), "{dx} {dz}: {step:?}");
        let (after, _) = done(step);
        let pose = after.regiment[0].expect("a block");
        // beside: a block that does not turn cannot end there, so it stands on the closest end itself
        assert!((pose.anchor[2] - (AT_WALLS - BASE_M)).abs() < 1e-6 && pose.anchor[0].abs() < 1e-6, "{dx} {dz}: {pose:?}");
    }
    assert!(refused(charge(&st, Some(([0.0, AT_WALLS + 0.11 * IN2M], 180.0)))).contains("as close as the block can come"));
}

/// The scene of the joined Hero: four models and their Hero in one row charge from `at_z` inches, one unit of two groups stands in
/// front of them and leaves 1.2" open just where the Hero is, and each unit has its own rules.
fn hero_walls(at_z: f64, host_rule: &str, hero_rule: &str) -> State {
    let mut st = duel(4, 5, [0.0, at_z], 180.0);
    let mut list = vec![st.profiles.list[0].clone(); 4];
    (list[0].special_rules, list[3].special_rules) = (vec![host_rule.into()], vec![hero_rule.into()]);
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    let keys = st.roster.keys.clone();
    st.roster = std::rc::Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![3], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, None, None, Some(0)]));
    let (slots, depth) = crate::regiment::hero_block_seats([BASE_M; 2], 4, 9, &[[BASE_M; 2]], 5);
    let world = |s: &[f64; 2]| [-s[0], 0.0, at_z * IN2M - s[1]];
    (st.positions[0], st.positions[3]) = (slots[..4].iter().map(world).collect(), vec![world(&slots[4])]);
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: std::f64::consts::PI, anchor: [0.0, 0.0, at_z * IN2M - depth / 2.0], frontage: 5, start_models: 9 });
    (st.alive[0], st.alive[3], st.wounds[0], st.wounds[3]) = (4, 1, vec![1; 4], vec![1]);
    put(&mut st, 2, 10, 5, [0.0, 4.0], 0.0);
    st.alive[2] = 10;
    let hero_x = st.positions[3][0][0];
    for (i, p) in st.positions[2].iter_mut().enumerate() {
        let side = if i < 5 { -1.0 } else { 1.0 };
        *p = [hero_x + side * ((0.6 + 0.5 * BASE_IN + (i % 5) as f64 * BASE_IN) * IN2M), 0.0, 4.0 * IN2M];
    }
    st.radii = std::rc::Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    st
}

/// RG-15d: one model's way is judged by that model's own rules. Behind the opening lies a wall (only Flying crosses it)
/// or a forest (6" at most, unless Strider or Flying).
#[test]
fn a_joined_hero_s_way_is_asked_by_the_hero_s_own_rules() {
    let st = hero_walls(8.0, "", "");
    let x = st.positions[3][0][0] / IN2M;
    let wall = piece_board(0, &[], &[[[(x - 1.5) * IN2M, 2.5 * IN2M], [(x + 1.5) * IN2M, 2.5 * IN2M]]], &[]);
    let forest = piece_board(crate::terrain::FOREST, &[[(x / 3.0).floor() + 12.0, 12.0]], &[], &[]);
    let short = |at_z: f64, t: &Terrain, host: &str, hero: &str| {
        let st = hero_walls(at_z, host, hero);
        matches!(charge_over(&st, t, Some(([0.0, (4.0 + BASE_IN) * IN2M], 180.0))), ActStep::Done { .. })
    };
    assert!(!short(8.0, &wall, "", ""), "a wall bars the only way");
    assert!(short(8.0, &wall, "Flying", ""), "the host's own models fly over the units and the wall");
    assert!(short(8.0, &wall, "", "Flying"), "the Hero flies");
    let (near, far) = (5.0 + 1.5 * BASE_IN, 8.0 + 1.5 * BASE_IN);
    assert!(short(near, &forest, "", ""), "5\" through the forest is a way");
    assert!(!short(far, &forest, "", ""), "8\" through the forest is none");
    assert!(short(far, &forest, "", "Strider"), "unless the Hero is a Strider");
    assert!(!short(far, &forest, "Strider", ""), "the host's Strider does not carry the Hero");
}

/// A unit bars the whole way. Who passes other units by his own rules still has a way, over it or through it, and the charge ends short
/// because the rest of the block has none.
#[test]
fn a_model_that_passes_units_has_a_way_over_a_closed_line() {
    let open = piece_board(0, &[], &[], &[]);
    let short = |host: &str, hero: &str| {
        let mut st = hero_walls(8.0, host, hero);
        let hero_x = st.positions[3][0][0];
        for (i, p) in st.positions[2].iter_mut().enumerate() { p[0] = hero_x + (i as f64 - 4.5) * BASE_M; }
        charge_over(&st, &open, Some(([0.0, (4.0 + BASE_IN) * IN2M], 180.0)))
    };
    assert!(matches!(short("", ""), ActStep::Refused { .. }), "nobody has a way");
    for (host, hero) in [("Flying", ""), ("", "Flying"), ("Traversal", ""), ("", "Traversal")] {
        let (_, lines) = done(short(host, hero));
        assert!(lines.iter().any(|l| l.contains("no way into contact")), "host {host:?}, Hero {hero:?}: {lines:?}");
    }
}

/// Immobile and Cumbersome units may not Charge: naming a target for a placed block does not get around that, neither on a
/// straight charge nor on one that would end short (spec RG-16c).
#[test]
fn a_block_that_may_not_charge_is_refused_with_its_target_named() {
    use crate::activation::{check_move, Check, Drop};
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Default::default() });
    let board = crate::mv::step::tests::board(vec![]);
    for (st, centre_z) in [(duel(10, 5, [0.0, 6.0], 180.0), FRONT_Z), (walls(1.2), AT_WALLS)] {
        let pose = BlockPose { anchor: [0.0, 0.0, centre_z - BASE_M], facing_rad: std::f64::consts::PI, ranks: None, walk: None };
        let drop = Drop { mode: CHARGE, pose: Some(pose), target: Some(1), ..Default::default() };
        let ask = |statics: &[UnitStatic]| check_move(statics, &st, 0, seams, &board, &drop, true);
        let free = UnitStatic { name: "Block".into(), ..Default::default() };
        assert!(matches!(ask(&vec![free.clone(); 4]), Check::Ok { .. }), "{:?}", ask(&vec![free.clone(); 4]));
        for (slow, why) in [(UnitStatic { unmovable: true, ..free.clone() }, "Immobile"), (UnitStatic { cumbersome: true, ..free.clone() }, "Cumbersome")] {
            let answer = ask(&vec![slow; 4]);
            assert!(matches!(&answer, Check::Refused { reason } if reason.starts_with(&format!("Block: {why} - may only Hold"))), "{why}: {answer:?}");
        }
    }
}

/// `st`'s target is a single model that is no block, `x` inches along its old front rank: a joined Hero whose unit fell.
fn lone(mut st: State, x: f64) -> State {
    let p = st.positions[1][2];
    st.positions[1] = vec![[p[0] + x * IN2M, p[1], p[2]]];
    st.wounds[1].truncate(1);
    st.alive[1] = 1;
    st.regiment[1] = None;
    st
}

/// Spec RG-15d, a target without a block: the block stands against the walls, as close as it can come.
#[test]
fn a_charge_with_no_way_to_a_lone_model_ends_as_close_as_the_block_can_come() {
    let st = lone(walls(1.2), 0.0);
    let (after, lines) = done(charge(&st, Some(([0.0, AT_WALLS], 180.0))));
    assert!((after.regiment[0].expect("a block").anchor[2] - (AT_WALLS - BASE_M)).abs() < 1e-6);
    assert!(lines.iter().any(|l| l == "Block: no way into contact - the charge ends short of Block, no melee"), "{lines:?}");
    assert_eq!((after.alive[0], after.alive[1]), (st.alive[0], st.alive[1]), "nobody strikes");
    assert_eq!(refused(charge(&st, Some(([0.0, AT_WALLS + 2.0 * IN2M], 180.0)))),
        "Block: no way into contact - the charge ends as close to Block as the block can come");
}

/// The same with the model off to the block's side, behind a gap one base wide: a block that turns at it comes closer
/// than one that keeps its own facing.
#[test]
fn a_short_charge_on_a_lone_model_may_turn_at_it() {
    let mut st = lone(duel(10, 5, [0.0, 8.0], 180.0), 0.0);
    st.positions[1] = vec![[10.0 * IN2M, 0.0, 8.0 * IN2M]];
    for (u, side) in [(2, -1.0), (3, 1.0)] {
        put(&mut st, u, 5, 5, [6.0, 8.0 + side * (1.6 + 5.0 * BASE_IN) / 2.0], 90.0);
        st.alive[u] = 5;
    }
    assert_eq!(refused(charge(&st, Some(([0.0, 8.0 * IN2M], 180.0)))),
        "Block: no way into contact - the charge ends as close to Block as the block can come", "where it stands is not as close");
    // turned at the model, the furthest legal place along that line, a tenth of a millimetre at a time
    let way = |x: f64| check(&st, 0, "Block", Pose { centre: [x, 0.0, 8.0 * IN2M], facing_rad: std::f64::consts::FRAC_PI_2 }, Mode::Charge, 12.0).is_ok();
    assert!(way(0.0), "the block may turn at the model where it stands");
    let far = (1..).map(|k| f64::from(k) * 1e-4).take_while(|&x| way(x)).last().expect("it can come closer");
    let (after, _) = done(charge(&st, Some(([far, 8.0 * IN2M], 90.0))));
    let pose = after.regiment[0].expect("a block");
    assert!((pose.facing_rad - std::f64::consts::FRAC_PI_2).abs() < 1e-3, "{pose:?}");
}

/// Spec RG-16c: a drop flush beside the place the search found counts for a lone model too.
#[test]
fn a_flush_drop_beside_a_lone_model_is_taken() {
    let st = lone(duel(10, 5, [0.0, 6.0], 180.0), 0.0);
    for x in [0.0, 1.0, 1.9] {
        let (after, _) = done(charge(&st, Some(([x * IN2M, 2.0 * BASE_M], 180.0))));
        assert!((after.regiment[0].expect("a block").anchor[0] - x * IN2M).abs() < 1e-3, "{x}");
    }
}

/// From the new epoch an accepted player block charge keeps the charge's own rule id, and its pivot keeps "pivot".
#[test]
fn an_accepted_player_block_charge_keeps_its_rule_ids_from_265() {
    let open = crate::mv::step::tests::board(vec![]);
    let st = walls(1.2);
    let ActStep::Done { lines: old, .. } = charge_rolled(&st, &open, Some(([0.0, AT_WALLS], 180.0)), 0.0, 264) else {
        panic!("the old charge lands short");
    };
    assert_eq!(old.iter().find(|l| l.text.contains("no way into contact")).map(|l| l.rule), Some("pivot"), "{old:?}");
    let step = charge_rolled(&st, &open, Some(([0.0, AT_WALLS], 180.0)), 0.0, 265);
    let ActStep::Done { lines, .. } = step else { panic!("the charge lands short: {step:?}") };
    let contact = lines.iter().find(|l| l.text.contains("no way into contact")).expect("the charge line");
    assert_eq!((contact.rule, contact.text.as_str()),
        ("charge", "Block: no way into contact - the charge ends short of Block, no melee"), "{lines:?}");

    let turning = lone(duel(10, 5, [0.0, 8.0], 180.0), 0.0);
    let mut turning = turning;
    turning.positions[1] = vec![[10.0 * IN2M, 0.0, 8.0 * IN2M]];
    for (u, side) in [(2, -1.0), (3, 1.0)] {
        put(&mut turning, u, 5, 5, [6.0, 8.0 + side * (1.6 + 5.0 * BASE_IN) / 2.0], 90.0);
        turning.alive[u] = 5;
    }
    let way = |x: f64| check(&turning, 0, "Block", Pose { centre: [x, 0.0, 8.0 * IN2M], facing_rad: std::f64::consts::FRAC_PI_2 }, Mode::Charge, 12.0).is_ok();
    let far = (1..).map(|k| f64::from(k) * 1e-4).take_while(|&x| way(x)).last().expect("it can come closer");
    let ActStep::Done { lines, .. } = charge_rolled(&turning, &open, Some(([far, 8.0 * IN2M], 90.0)), 0.0, 265) else {
        panic!("the charge ends short");
    };
    let pivot = lines.iter().find(|l| l.text.starts_with("Pivot:")).expect("the pivot line");
    assert_eq!(pivot.rule, "pivot", "{lines:?}");
}
