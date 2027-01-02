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
pub(super) const HALF: [f64; 2] = [2.5 * BASE, BASE];
/// The Charge band (inches).
const BAND: f64 = 12.0;
/// Our slack for "flush" (metres): a tenth of a millimetre.
const FLUSH_M: f64 = 1e-4;

/// Units 0 (charger) and 1 (target) as `system` blocks of ten on 25 mm bases, five wide, the target at the board's centre
/// facing +z, the charger's frame centre at `(x, z)` inches facing `deg`; units 2 and 3 parked far away, nobody joined.
pub(super) fn duel(system: &str, x_in: f64, z_in: f64, deg: f64) -> State {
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
pub(super) fn put(st: &mut State, u: usize, x_in: f64, z_in: f64, deg: f64) {
    let b = frame([x_in * IN2M, z_in * IN2M], deg);
    let front = b.to_world([0.0, HALF[1]]);
    st.regiment[u] = Some(RegimentPose { facing_rad: b.facing_rad, anchor: front, frontage: 5, start_models: 10 });
    st.positions[u] = slots(&b);
    st.alive[u] = 10;
}

pub(super) fn frame(centre: [f64; 2], deg: f64) -> Block {
    Block { centre: [centre[0], 0.0, centre[1]], facing_rad: deg.to_radians(), frontage: 5, start_frontage: 5, half_extents: HALF }
}

pub(super) fn slots(b: &Block) -> Vec<[f64; 3]> {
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
    // the shuffle starts where the block came into contact: there it covers the whole flank already, so only the closing
    // turn is left (p.10: once the target is reached, pivot, then shuffle for the most frontage)
    let met = super::charge_reach::charge_reach(&st, 0, 1, Some(crate::regiment::Arc::FlankLeft), "a", BAND).unwrap().path.to;
    assert!(met.centre[2].abs() < HALF[0] - HALF[1], "the whole flank is covered at contact: {met:?}");
    assert_flush(&st, &frame([HALF[0] + HALF[1], met.centre[2]], -90.0), "left flank");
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

/// Unit "a" (0) charges unit "b" (1) through the table's stepper at `epoch`, unit "c" (2) stands by; every die shows a 1, so
/// nobody is hurt and nothing but the charge itself moves a model. Returns the state after the activation and its log.
fn fight(st: State, epoch: u32) -> (State, Vec<String>) {
    fight_with(st, epoch, &[])
}

/// `fight` with special rules on unit "b".
fn fight_with(st: State, epoch: u32, rules: &[&str]) -> (State, Vec<String>) {
    fight_on(st, epoch, rules, &board())
}

/// `fight_with` over ground `t`.
fn fight_on(st: State, epoch: u32, rules: &[&str], t: &Terrain) -> (State, Vec<String>) {
    fight_as(st, epoch, rules, t, false)
}

/// As `fight_on`; with `hero` unit 3 stands in the fight too, joined to the target.
fn fight_as(st: State, epoch: u32, rules: &[&str], t: &Terrain, hero: bool) -> (State, Vec<String>) {
    let (after, log, _) = fight_out(st, epoch, rules, t, hero.then_some(1), [None, None], |_, _, faces| {
        let mut rolled = vec![1; faces];
        if hero && faces == 11 {
            rolled[10] = 6; // the test of the joined Hero passes, so he is left standing
        }
        rolled
    });
    (after, log)
}

/// `fight_with` where `face(kind, target)` names what every die of a roll shows; `placed` is the player's own drop of "a".
pub(super) fn fight_rolling(st: State, epoch: u32, rules: &[&str], placed: Option<Input>, face: impl FnMut(&str, i64) -> u8) -> (State, Vec<String>) {
    fight_asking(st, epoch, rules, placed, None, face)
}

/// `fight_rolling` where the table also names a question of the melee (`ask`), after the declaration.
pub(super) fn fight_asking(st: State, epoch: u32, rules: &[&str], placed: Option<Input>, ask: Option<Input>, mut face: impl FnMut(&str, i64) -> u8) -> (State, Vec<String>) {
    let (after, log, _) = fight_out(st, epoch, rules, &board(), None, [placed, ask], |kind, target, faces| vec![face(kind, target); faces]);
    (after, log)
}

/// The fight behind all of these: `around` holds the inputs before and after the declaration, `roll(kind, target, faces)`
/// the dice of one roll; `hero` is the unit that unit "d" (3) is joined to. Returns the state after it, its log and what the table is told to
/// stand anew.
pub(super) fn fight_out(mut st: State, epoch: u32, rules: &[&str], t: &Terrain, hero: Option<usize>, around: [Option<Input>; 2], mut roll: impl FnMut(&str, i64, usize) -> Vec<u8>) -> (State, Vec<String>, Vec<crate::sim::Landing>) {
    const NAMES: [&str; 4] = ["a", "b", "c", "d"];
    let n = if hero.is_some() { 4 } else { 3 };
    let system = st.profiles.list[0].game_system.clone();
    let models: Vec<usize> = st.positions[..n].iter().map(Vec::len).collect();
    let list: Vec<Profile> = NAMES[..n].iter().zip(&models).map(|(name, n)| serde_json::from_value(serde_json::json!({
        "unit_id": name, "name": name, "game_system": system, "quality": 4, "defense": 4, "tough": 1, "model_count": n,
        "wounds_max": vec![1; *n], "base_w_mm": 25.0, "base_d_mm": 25.0, "special_rules": if *name == "b" { rules } else { &[] },
        "faction_folder": if rules.contains(&"Hit & Run") { "wood_elves" } else { "" }, // a rule of an army book
        "weapons": [{"name": "Blade", "range": 0, "attacks": 1, "count": n, "rules": if *name == "b" && rules.contains(&"Counter") { vec!["Counter"] } else { vec![] }}]
    })).unwrap()).collect();
    let (donor, _) = vr_charge_line(6.0);
    let (positions, regiment) = (st.positions[..n].to_vec(), st.regiment[..n].to_vec());
    st = donor;
    st.roster = Rc::new(Roster { keys: NAMES[..n].iter().map(|k| k.to_string()).collect(), index: NAMES[..n].iter().enumerate().map(|(i, k)| (k.to_string(), i)).collect(), profile: (0..n).collect() });
    st.profiles = Rc::new(Profiles { list: list.clone(), index: st.roster.index.clone() });
    (st.player, st.attached, st.attached_to) = (vec![0, 1, 1, 1][..n].to_vec(), Rc::new(vec![vec![]; n]), Rc::new(vec![None; n]));
    if let Some(host) = hero {
        Rc::make_mut(&mut st.attached)[host] = vec![3];
        Rc::make_mut(&mut st.attached_to)[3] = Some(host);
        st.player[3] = st.player[host];
    }
    st.command_epoch = epoch;
    (st.positions, st.regiment, st.alive) = (positions, regiment, models.iter().map(|&n| n as _).collect());
    (st.wounds, st.radii) = (models.iter().map(|&n| vec![1; n]).collect(), Rc::new(models.iter().map(|&n| vec![BASE / 2.0; n]).collect()));
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    let intent = Input::Intent {
        kind: CHARGE, shoot: None, charge: Some("b".into()), split: None, no_step: true, no_defender_step: true, teleport: None,
    };
    let [placed, ask] = around;
    let mut inputs: Vec<Input> = std::iter::once(Input::Begin).chain(placed).chain([intent]).chain(ask).collect();
    loop {
        match step_activation(&statics, &st, "a", t, seams, &inputs, true) {
            ActStep::NeedRoll { faces, kind, target, .. } => inputs.push(Input::Faces(roll(kind, target, faces))),
            ActStep::Done { state, lines, landings, .. } => return (state, lines.into_iter().map(|l| l.text).collect(), landings),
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

/// The way to contact may be ahead, a pivot, and ahead again. A model walks the two straight legs; the turn between them
/// is walked by nobody (RG-09), so a Dangerous piece that only the line across the turn meets is not tested.
#[test]
fn dangerous_ground_is_read_leg_by_leg() {
    use crate::regiment_move::{check, Mode, Pose};
    let mut st = duel("aofr", 0.0, 0.0, 0.0);
    put(&mut st, 1, -20.0, -10.0, 0.0);
    let b = crate::regiment::block(&st, 0).unwrap();
    let end = Pose { centre: [4.0 * IN2M, 0.0, 3.0 * IN2M], facing_rad: std::f64::consts::FRAC_PI_2 };
    let mv = check(&st, 0, "A", end, Mode::Charge, BAND).expect("3\" ahead, a quarter turn, 4\" ahead");
    let crossed = |c: [f64; 2], he: f64| {
        let t = super::block_move::dangerous_board(c, [he; 2]);
        let land = crate::mv::block::land(&st, &t, 0, &b, &mv, (mv.path.to, mv.path.to), BAND, NEW);
        assert!((land.arc_in - 7.0).abs() < 1e-3, "3\" and 4\", nothing for the turn: {}", land.arc_in);
        land.dangerous.iter().any(|d| *d)
    };
    assert!(!crossed([-0.029, 3.0 * IN2M + 0.039], 0.003), "between the two legs, on the turn");
    assert!(crossed([0.0, 1.5 * IN2M], 0.5 * IN2M), "on the first leg");
    assert!(crossed([2.5 * IN2M, 3.0 * IN2M], 0.5 * IN2M), "on the second leg");
}

/// Another unit stands where the shuffle would end: the block closes up right beside it, still flush. The target is
/// Immobile; one that may move turns and slides instead, for the model the charger is short of.
#[test]
fn a_unit_in_the_way_of_the_shuffle_stops_it() {
    let mut st = duel("aofr", 2.5, 8.0, 180.0);
    super::charge_ground::holding(&mut st);
    let lone = -1.5 * IN2M;
    (st.positions[2], st.regiment[2]) = (vec![[lone, 0.0, 2.0 * HALF[1]]], None);
    st.alive[2] = 1;
    assert_flush(&st, &frame([lone + BASE / 2.0 + HALF[0], 2.0 * HALF[1]], 180.0), "beside the other unit");
}

/// RED: the target that turns and slides makes a move of its own, and Dangerous ground under it is tested.
#[test]
fn a_target_that_slides_over_dangerous_ground_takes_its_test() {
    let mut st = duel("aofr", 2.5, 8.0, 180.0);
    let lone = -1.5 * IN2M;
    (st.positions[2], st.regiment[2]) = (vec![[lone, 0.0, 2.0 * HALF[1]]], None);
    st.alive[2] = 1;
    let toll = |t: &Terrain| fight_on(st.clone(), NEW, &[], t).1.into_iter().filter(|l| l.contains("from dangerous terrain")).collect::<Vec<_>>();
    assert_eq!(toll(&board()), Vec::<String>::new());
    // beyond the target's right end, short of the charger
    let patch = super::block_move::dangerous_board([3.6 * IN2M, -0.4 * IN2M], [0.3 * IN2M, 0.4 * IN2M]);
    assert!(toll(&patch).iter().any(|l| l.starts_with("b takes")), "{:?}", toll(&patch));
    let mut held = st.clone();
    (held.positions[3], held.regiment[3], held.alive[3]) = (vec![[3.0 * BASE, 0.0, 0.5 * BASE]], None, 1);
    // a target the test wipes out is neither struck nor strikes; a joined Hero who is left does both
    let struck = |lines: &[String], who: &str| lines.iter().any(|l| l.starts_with(who));
    let wiped = fight_on(st.clone(), NEW, &[], &patch).1;
    assert!(!struck(&wiped, "a strikes") && !struck(&wiped, "b strikes"), "{wiped:?}");
    let left = fight_as(held, NEW, &[], &patch, true).1;
    assert!(struck(&left, "a strikes with Blade at d") && struck(&left, "d strikes with Blade at a"), "{left:?}");
}

/// A charge declared on the front of "b", where a rank of five ("c") an inch before it leaves no room for a flush block.
pub(super) fn no_room_in_front() -> State {
    let mut start = duel("aofr", 5.5, 8.0, 205.0);
    let rank = Block { half_extents: [HALF[0], BASE / 2.0], ..frame([0.0, 2.5 * BASE], 0.0) };
    start.regiment[2] = Some(RegimentPose { facing_rad: 0.0, anchor: rank.to_world([0.0, BASE / 2.0]), frontage: 5, start_models: 5 });
    start.positions[2] = slot_offsets(&[[BASE, BASE]; 5], 5).into_iter().map(|l| rank.to_world(l)).collect();
    start.alive[2] = 5;
    start
}

/// The target that turns onto its charger reaches the table with the pose it stands in then, so its tray turns with it.
#[test]
fn a_target_that_turned_lands_with_its_pose() {
    let start = no_room_in_front();
    let (after, _, landings) = fight_out(start.clone(), NEW, &[], &board(), None, [None, None], |_, _, faces| vec![1; faces]);
    let turned: Vec<_> = landings.iter().filter(|l| l.unit == 1).map(|l| (l.pose, l.moved_to.clone())).collect();
    assert_eq!(turned.first(), Some(&(after.regiment[1], after.positions[1].clone())), "{turned:?}");
    assert_ne!(after.regiment[1], start.regiment[1]);
}

/// A rank of five stands an inch before the target's front, so no block fits flush between them. The charger comes past it
/// onto the target's corner and the target turns onto the charger (spec RG-16); an Immobile target never turns (RG-11),
/// so the charger hits its left flank, and the log names that side, not the front it was declared on.
#[test]
fn a_whole_charge_turns_the_target_or_hits_the_next_side() {
    let start = no_room_in_front();
    let turn = "Charge: b turns to close up on a".to_string();

    let (after, log) = fight(start.clone(), NEW);
    assert!(log.contains(&"Charge: a hits b in the FRONT".to_string()) && log.contains(&turn), "{log:#?}");
    let [a, b] = [0, 1].map(|u| crate::regiment::block(&after, u).unwrap());
    assert!((b.facing_rad - a.facing_rad - std::f64::consts::PI).sin().abs() < 1e-6, "square to the charger: {a:?} {b:?}");
    let off = |(p, w): (&[f64; 3], [f64; 3])| (p[0] - w[0]).hypot(p[2] - w[2]);
    assert!(after.positions[1].iter().zip(slots(&b)).map(off).all(|d| d < FLUSH_M), "every model of the target stays in its slot");
    assert!(after.positions[1] != start.positions[1] && after.positions[2] == start.positions[2]);

    let (after, log) = fight_with(start.clone(), NEW, &["Immobile"]);
    assert!(log.contains(&"Charge: a hits b in the LEFT FLANK".to_string()) && !log.contains(&turn), "{log:#?}");
    assert_eq!(after.positions[1], start.positions[1], "an Immobile target is never moved");
}

/// A target without a block has no facing to align with: the charger stops in base contact, still one block.
#[test]
fn a_target_without_a_block_is_met_in_contact() {
    let mut st = duel("aofr", 1.0, 8.0, 180.0);
    (st.positions[1], st.regiment[1]) = (vec![[0.0; 3]], None);
    st.alive[1] = 1;
    assert_flush(&st, &frame([1.0 * IN2M, BASE / 2.0 + HALF[1]], 180.0), "a lone model");
}

/// Out of reach, the charge is no charge: the block moves toward the target as one and stays out of contact.
#[test]
fn a_charge_that_cannot_reach_moves_the_block_closer() {
    let mut st = duel("aofr", 0.0, 16.0, 180.0);
    let land = MoveRules { rules_epoch: NEW }.charge_move(&st, &board(), 0, 1, BAND, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    let mut snapped = land.clone();
    assert_eq!(snapped.snap_charge(&st, 1, NEW), Some(-1.0), "falls short");
    assert_eq!(snapped.end, land.end, "no model leaves its slot");
    land.place(&mut st);
    let gap = crate::regiment::gap_in(&st, 0, 1).unwrap();
    assert!((1.0 - 1e-2..3.0).contains(&gap), "{gap}\"");
}
