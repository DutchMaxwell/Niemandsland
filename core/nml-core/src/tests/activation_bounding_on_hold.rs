//! The rolled inches of an activation move on a Hold (`PENDING_EPOCH_BOUNDING_ON_HOLD`, GF / AoF army books: Bounding and the like
//! act when the unit is activated). "a" has one model and a gun, "b" stands 12" away; "a" steps away from "b".
use super::*;
use crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD as ON;

type Game = (State, Vec<UnitStatic>, Terrain);

/// A container between "a" and "b": sight is blocked for every spot "a" reaches here.
fn blocked() -> Terrain {
    Terrain::build(&PlainTerrain {
        sandbox: vec![crate::terrain::Obb { c: [6.0 * IN2M, 0.0], he: [IN2M, 8.0 * IN2M], yaw: 0.0, kind: crate::terrain::CONTAINER, slabs: Vec::new() }],
        cell_params: CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// With `blind` the gun is Indirect and the container stands: it may fire past it when the unit holds.
fn game(blind: bool) -> Game {
    let (st, mut stats) = melee_line(12.0, 1, 3, vec![], 2, 3, vec![]);
    stats[0].shoot = vec![ShootProfile { name: "Gun".into(), attacks: 1, count: 1, range: 24, indirect: blind, indirect_los_needs_hold: blind, ..Default::default() }];
    stats[0].bounding_place = Some(crate::unit::PlaceSpec { name: "Bounding".into(), dice: 1, plus: 0.0 });
    (st, stats, if blind { blocked() } else { flat_board() })
}

/// `a` declares `kind` with `roll` inches rolled and its model dragged `dragged` inches (0 = no drag). Every die shows a 6.
/// Answers the end of the activation and whether a defense die was asked, so whether anything hit.
fn run(epoch: u32, (st, stats, ground): &Game, kind: i64, shoot: bool, roll: f64, dragged: f64) -> (ActStep, bool) {
    let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: roll.into() };
    let mut t = vec![Begin, paid];
    if dragged > 0.0 { t.push(Placed { pose: None, at: vec![[-dragged * IN2M, 0.0, 0.0]], trails: vec![], free: false }); }
    t.push(Intent { kind, shoot: shoot.then(|| "b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None });
    let hit = std::cell::Cell::new(false);
    let end = drive_charge_at(Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, shelf_sight: true, ..melee_seams() }, stats, st, ground, t, |k, n| {
        hit.set(hit.get() || k == "defense");
        vec![6; n]
    });
    (end, hit.get())
}

/// The "still holds" lines of a finished activation, and whether the unit counts as moved this round.
fn told(end: &ActStep) -> (Vec<String>, bool) {
    let ActStep::Done { state, lines, .. } = end else { panic!("not over: {end:?}") };
    (lines.iter().filter(|l| l.text.contains("still holds")).map(|l| l.text.clone()).collect(), state.moved_round[0] == state.round)
}

#[test]
fn a_step_inside_the_roll_keeps_the_hold_and_counts_as_moved() {
    let g = game(false);
    for kind in [HOLD, ADVANCE, RUSH] {
        let (lines, moved) = told(&run(ON, &g, kind, false, 2.0, 2.0).0);
        assert_eq!((lines, moved), (vec!["Bounding: Charger moves 2.0\" and still holds".to_string()], true), "kind {kind}");
        assert_eq!(told(&run(ON - 1, &g, kind, false, 2.0, 2.0).0).0, Vec::<String>::new(), "older games, kind {kind}");
    }
    // Its own roll: 1.05" on a 1 is inside the drop floor, 2.5" on a 2 is an Advance, no roll is no step.
    assert_eq!(told(&run(ON, &g, ADVANCE, false, 1.0, 1.05).0).0.len(), 1);
    assert_eq!(told(&run(ON, &g, ADVANCE, false, 2.0, 2.5).0).0.len(), 0);
    assert_eq!(told(&run(ON, &g, ADVANCE, false, 0.0, 2.0).0).0.len(), 0);
}

/// A Hold that went further than its roll was never one: the step refuses it, whatever the table asked before.
#[test]
fn a_hold_past_its_roll_is_refused() {
    let g = game(false);
    for (epoch, dragged, refused) in [(ON, 2.0, false), (ON, 2.5, true), (ON - 1, 2.5, false)] {
        let end = run(epoch, &g, HOLD, false, 2.0, dragged).0;
        let said = if let ActStep::Refused { reason, .. } = &end { reason.as_str() } else { "" };
        assert_eq!(said, if refused { "Charger: a Hold moves no further than the inches rolled for it" } else { "" }, "epoch {epoch}, {dragged}: {end:?}");
    }
}

/// The child of the test below: one Advance or Rush after a paid start, run where the rules trace is on.
#[test]
fn paid_roll_trace_child() {
    let Ok(case) = std::env::var("NML_PAID_ROLL_CASE") else { return };
    let (kind, roll) = case.split_once(' ').expect("a move kind and the inches rolled");
    let end = run(ON, &game(false), kind.parse().expect("kind"), false, roll.parse().expect("inches"), 5.0).0;
    assert!(matches!(end, ActStep::Done { .. }), "{case}: {end:?}");
}

/// A start the table paid is rolled there: at an Advance or a Rush the core takes those inches and rolls none of its own.
/// No inches in a paid start: the player let the roll be.
#[test]
fn a_paid_roll_is_not_rolled_again_at_advance_or_rush() {
    for kind in [ADVANCE, RUSH] {
        for roll in [2.0, 0.0] {
            let out = std::process::Command::new(std::env::current_exe().expect("test binary"))
                .args(["--exact", concat!(module_path!(), "::paid_roll_trace_child").split_once("::").expect("crate").1, "--nocapture"])
                .env("NML_TRACE_RULES", "1")
                .env("NML_PAID_ROLL_CASE", format!("{kind} {roll}"))
                .output()
                .expect("spawn the trace child");
            let (said, ran) = (String::from_utf8_lossy(&out.stderr), String::from_utf8_lossy(&out.stdout));
            assert!(out.status.success() && ran.contains("1 passed"), "kind {kind}, roll {roll}: {ran}{said}");
            assert!(!said.contains("[bounding]"), "kind {kind}, roll {roll}: the core rolled again: {said}");
        }
    }
}

#[test]
fn a_rush_inside_the_roll_still_shoots() {
    let g = game(false);
    assert!(run(ON, &g, RUSH, true, 2.0, 2.0).1, "it holds, so it may shoot");
    for (epoch, dragged) in [(ON - 1, 2.0), (ON, 2.5)] {
        let end = run(epoch, &g, RUSH, true, 2.0, dragged).0;
        assert!(matches!(end, ActStep::Refused { .. }), "a Rush does not shoot ({epoch}, {dragged}): {end:?}");
    }
}

#[test]
fn an_indirect_gun_still_fires_past_the_wall_inside_the_roll() {
    let g = game(true);
    assert!(run(ON, &g, ADVANCE, true, 2.0, 2.0).1, "held");
    assert!(!run(ON - 1, &g, ADVANCE, true, 2.0, 2.0).1, "an older game");
    assert!(!run(ON, &g, ADVANCE, true, 2.0, 2.5).1, "beyond the roll");
}

#[test]
fn there_and_back_costs_the_way() {
    let (st, stats, ground) = game(false);
    let trail = |out: f64| vec![vec![[0.0, 0.0], [-out * IN2M, 0.0], [-0.5 * IN2M, 0.0]]];
    for (out, lines) in [(1.0, 1), (1.5, 0)] {
        // Ends 0.5" away; the way is 1.5" or 2.5".
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 2.0.into() };
        let placed = Placed { pose: None, at: vec![[-0.5 * IN2M, 0.0, 0.0]], trails: trail(out), free: false };
        let intent = Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None };
        let end = drive_charge_at(Seams { rules_epoch: ON, ..melee_seams() }, &stats, &st, &ground, vec![Begin, paid, placed, intent], |_, n| vec![6; n]);
        assert_eq!(told(&end).0.len(), lines, "{out}");
    }
}

/// The computer's own move is judged as a player's: a Rush inside the roll is a Hold that may shoot.
#[test]
fn the_computers_move_inside_the_roll_is_a_hold() {
    let (st, stats, ground) = game(false);
    let run = |epoch: u32, to: f64| {
        let traced = Some(vec![crate::io::TracedRoll { tag: "bounding_d3".into(), faces: vec![2], plus: 0, unit: None }]);
        let act = crate::io::Action { kind: RUSH, unit: "a".into(), dest: Some([-to * IN2M, 0.0, 0.0]), shoot: Some("b".into()), charge: None, patient: false, split: None, traced, teleport: None };
        let (mut tray, mut rng) = (crate::dice::Tray::seeded(7), crate::rng::GodotRng::new(0));
        let seams = Seams { rules_epoch: epoch, moved_shoot: true, ..melee_seams() };
        let (next, shot) = crate::sim::resolve_stochastic_tray_on_board(&stats, &st, &act, &ground, seams, &mut rng, &mut tray).unwrap();
        ((next.positions[0][0][0] / IN2M).abs(), next.moved_round[0] == next.round, shot.volley_fired)
    };
    let (walked, moved, fired) = run(ON, 2.0);
    assert!((walked - 2.0).abs() < 0.01 && moved && fired, "{walked} {moved} {fired}");
    assert!(!run(ON - 1, 2.0).2, "an older game: a Rush does not shoot");
    assert!(!run(ON, 5.0).2, "beyond the roll");
}

/// A 4 x 4 board of 3" cells: a 3" tier east of x = 0 with a ladder in the row z -3..0. "a" stands 1" west of it, so a
/// step 1" onto the tier is 2" of ground and 3" of ladder: 5" walked, as the drop's judge counts it.
fn ladder() -> Game {
    let (mut st, stats, _) = game(false);
    st.positions[0] = vec![[-IN2M, 0.0, -1.5 * IN2M]];
    st.positions[2] = vec![[5.0 * IN2M, 0.0, -1.5 * IN2M], [5.0 * IN2M, 0.0, -3.0 * IN2M]]; // "b" on the board, on the tier
    (st, stats, crate::terrain::tier_board_for_test(4, 4, (0..16).map(|i| if i % 4 >= 2 { 3.0 } else { 0.0 }).collect(), vec![[5, 6]]))
}

#[test]
fn a_climb_counts_toward_the_roll() {
    let (st, stats, ground) = ladder();
    for (roll, lines) in [(3.0, Vec::new()), (6.0, vec!["Bounding: Charger moves 5.0\" and still holds".to_string()])] {
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: roll.into() };
        let placed = Placed { pose: None, at: vec![[IN2M, 0.0, -1.5 * IN2M]], trails: vec![], free: false };
        let intent = Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None };
        let end = drive_charge_at(Seams { rules_epoch: ON, ..melee_seams() }, &stats, &st, &ground, vec![Begin, paid, placed, intent], |_, n| vec![6; n]);
        assert_eq!(told(&end).0, lines, "roll {roll}");
    }
}

#[test]
fn the_computers_climb_counts_toward_the_roll() {
    let (st, stats, ground) = ladder();
    for (roll, lines) in [(1, 0), (3, 1)] {
        // the recorded trace: faces plus a flat 2", so 3" and 5"
        let traced = Some(vec![crate::io::TracedRoll { tag: "bounding_d3".into(), faces: vec![roll], plus: 2, unit: None }]);
        let act = crate::io::Action { kind: ADVANCE, unit: "a".into(), dest: Some([IN2M, 0.0, -1.5 * IN2M]), shoot: None, charge: None, patient: false, split: None, traced, teleport: None };
        let (mut tray, mut rng) = (crate::dice::Tray::supplied(Vec::new()), crate::rng::GodotRng::new(0));
        let seams = Seams { rules_epoch: ON, ..melee_seams() };
        let (next, _) = crate::sim::resolve_stochastic_tray_on_board(&stats, &st, &act, &ground, seams, &mut rng, &mut tray).unwrap();
        assert!((next.positions[0][0][0] / IN2M - 1.0).abs() < 0.1, "it climbed: {}", next.positions[0][0][0] / IN2M);
        assert_eq!(tray.lines_upto(usize::MAX).iter().filter(|l| l.text.contains("still holds")).count(), lines, "roll {roll}");
    }
}

/// A block's step is movement spent: it costs what its movement check costs, the climb in it (Core Rules v3.6.1, Vertical
/// Movement), not the flat way of its centre.
#[test]
fn a_blocks_climb_counts_toward_the_roll() {
    let (mut st, _, ground) = ladder();
    let mut list = st.profiles.list.clone();
    let p = &mut list[st.roster.profile[0]];
    (p.game_system, p.base_w_mm, p.base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.regiment = vec![None; st.positions.len()];
    let anchor = [st.positions[0][0][0] + 0.0125, 0.0, st.positions[0][0][2]];
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: std::f64::consts::FRAC_PI_2, anchor, frontage: 1, start_models: 1 });
    let from = crate::regiment::block(&st, 0).unwrap();
    let to = crate::regiment::Block { centre: [from.centre[0] + 2.0 * IN2M, from.centre[1], from.centre[2]], ..from };
    let at = vec![to.to_world(from.to_local(st.positions[0][0]))];
    let pose = Some(crate::activation::BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None });
    for (roll, holds) in [(3.0, false), (6.0, true)] {
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: roll.into() };
        let placed = Placed { pose, at: at.clone(), trails: vec![], free: false };
        let seams = Seams { rules_epoch: ON, hero_attach: true, ..melee_seams() };
        let t = [Begin, paid, placed];
        assert_eq!(crate::activation::stepped_on_hold(&st, 0, ADVANCE, &t, seams, &ground), holds, "roll {roll}");
    }
}

/// `a` declares `kind` and walks its model along `path` (inches along x from its start); answers the end and the dice asked.
fn walk(epoch: u32, (st, stats, ground): &Game, kind: i64, shoot: bool, roll: f64, path: &[f64]) -> (ActStep, Vec<String>) {
    let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: roll.into() };
    let trails = vec![path.iter().map(|x| [x * IN2M, 0.0]).collect()];
    let placed = Placed { pose: None, at: vec![[path[path.len() - 1] * IN2M, 0.0, 0.0]], trails, free: false };
    let intent = Intent { kind, shoot: shoot.then(|| "b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None };
    let asked = std::cell::RefCell::new(Vec::new());
    let end = drive_charge_at(Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, shelf_sight: true, ..melee_seams() }, stats, st, ground, vec![Begin, paid, placed, intent], |k, n| {
        asked.borrow_mut().push(k.to_string());
        vec![6; n]
    });
    (end, asked.into_inner())
}

#[test]
fn home_again_past_the_roll_is_the_declared_move() {
    let g = game(false);
    let back = [0.0, -1.5, 0.0]; // 3" walked on a roll of 2
    let rushed = run(ON, &g, RUSH, true, 2.0, 2.5).0;
    assert_eq!(format!("{:?}", walk(ON, &g, RUSH, true, 2.0, &back).0), format!("{rushed:?}"), "a Rush does not shoot, in the words of any Rush");
    let (end, asked) = walk(ON, &game(true), ADVANCE, true, 2.0, &back);
    assert_eq!((told(&end), asked.iter().any(|k| k == "defense")), ((Vec::new(), true), false), "a moved Advance, the wall still hides");
    let mut mud = game(false);
    mud.2 = Terrain::build(&PlainTerrain {
        sandbox: vec![crate::terrain::Obb { c: [-0.75 * IN2M, 0.0], he: [0.1 * IN2M, IN2M], yaw: 0.0, kind: crate::terrain::DANGEROUS, slabs: Vec::new() }],
        cell_params: CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    for path in [&back[..], &[0.0, -0.9, 0.0]] {
        assert!(walk(ON, &mud, ADVANCE, false, 2.0, path).1.iter().any(|k| k == "dangerous"), "the way crossed, the ends are safe: {path:?}");
    }
}

#[test]
fn home_again_inside_the_roll_holds_and_has_moved() {
    let (mut st, mut stats, ground) = game(false);
    st.positions[2] = vec![[20.0 * IN2M, 0.0, 0.0], [20.0 * IN2M, 0.0, IN2M]];
    let (a, b) = (st.roster.profile[0], st.roster.profile[2]);
    (stats[a].ctx.artillery_target_over_in, stats[a].ctx.artillery_target_most_models) = (12.0, true);
    stats[b].shoot = vec![ShootProfile { name: "Gun".into(), attacks: 1, count: 1, range: 48, ..Default::default() }];
    let mut list = st.profiles.list.clone();
    list[a].special_rules = vec!["Artillery".into()];
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    let g = (st, stats, ground);
    let (end, _) = walk(ON, &g, ADVANCE, false, 2.0, &[0.0, -0.8, 0.0]);
    let ActStep::Done { state, .. } = &end else { panic!("not over: {end:?}") };
    assert_eq!((told(&end).0.len(), state.moved_round[0] == state.round, state.act_moved_round[0] == state.round), (1, true, true));
    // The Artillery benefit of a unit that stood is gone: a shot from over 12" hits it on the plain number.
    let target = |st: &State| {
        let act = crate::io::Action { kind: HOLD, unit: "b".into(), dest: None, shoot: Some("a".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let (mut tray, mut rng) = (crate::dice::Tray::seeded(7), crate::rng::GodotRng::new(0));
        let (_, shot) = crate::sim::resolve_stochastic_tray_on_board(&g.1, st, &act, &g.2, Seams { rules_epoch: ON, ..melee_seams() }, &mut rng, &mut tray).unwrap();
        shot.rolls.iter().find(|r| r.kind == "attack").expect("b fired").target
    };
    assert_eq!((target(&g.0) - target(state), state.moved_round[0] == state.round), (1, true));
}

/// The furthest model's inches; endless where the way proves no step.
fn walked_in(st: &State, u: usize, drop: &crate::activation::Drop, seams: Seams, board: &Terrain) -> f64 {
    crate::activation::rolled_hold::walked_each(st, u, drop, seams, board).map_or(f64::INFINITY, |walked| walked.iter().map(|w| w.1).fold(0.0, f64::max))
}

/// A block walks its centre's two legs, not the diagonal between their ends: 1.3" ahead, a turn, 1.3" on.
#[test]
fn a_block_walks_its_two_legs() {
    let mut st = crate::sim::tests::four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.positions[0] = vec![[0.0; 3]; 5];
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 5];
    st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 5, start_models: 5 }), None, None, None];
    let block = crate::regiment::block(&st, 0).unwrap();
    let centre = [block.centre[0] + 1.3 * IN2M, 0.0, block.centre[2] + 1.3 * IN2M];
    let pose = crate::activation::BlockPose { anchor: [centre[0] + block.half_extents[1], 0.0, centre[2]], facing_rad: std::f64::consts::FRAC_PI_2, ranks: None, walk: None };
    let drop = crate::activation::Drop { mode: ADVANCE, pose: Some(pose), ..Default::default() };
    let walked = walked_in(&st, 0, &drop, Seams { rules_epoch: ON, ..melee_seams() }, &flat_board());
    assert!((walked - 2.6).abs() < 0.01, "{walked}");
}

/// A table without a board has no ground to measure against: the way is the straight one, and the judge must answer.
#[test]
fn without_a_board_the_way_is_the_straight_one() {
    let (mut st, _, _) = game(false);
    st.positions[0] = vec![[-IN2M, 0.0, -IN2M]]; // across both axes: at scale 0 the leg is endless, not undefined
    let drop = crate::activation::Drop { mode: ADVANCE, placed: vec![[IN2M, 0.0, IN2M]], ..Default::default() };
    for epoch in [0, ON] {
        let walked = walked_in(&st, 0, &drop, Seams { rules_epoch: epoch, ..melee_seams() }, &Terrain::default());
        assert!((walked - 8.0_f64.sqrt()).abs() < 0.01, "epoch {epoch}: {walked}");
    }
}

/// A Regiments block: nine 25 mm models five abreast and a joined Hero on a 50 mm base, 13 cells in three ranks. Answers the
/// game and the placement: `ahead` inches on, a turn of 90 degrees, `aside` inches on.
fn placed_block(ahead: f64, aside: f64) -> (Game, Input) {
    turned_block(ahead, aside, 90.0)
}

/// `placed_block` with a turn of `deg` degrees.
fn turned_block(ahead: f64, aside: f64, deg: f64) -> (Game, Input) {
    let (mut st, mut stats) = crate::sim::tests::volley_landings::volley_line();
    let mut list = st.profiles.list.clone();
    for (unit, mm) in [(0, 25.0), (1, 50.0)] {
        let p = &mut list[st.roster.profile[unit]];
        (p.game_system, p.base_w_mm, p.base_d_mm) = ("aofr".into(), mm, mm);
    }
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
    (st.wounds[0], st.alive[0], stats[0].model_count) = (vec![1; 9], 9, 9);
    stats[0].bounding_place = Some(crate::unit::PlaceSpec { name: "Bounding".into(), dice: 1, plus: 0.0 });
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 9];
    st.positions[0] = (0..9).map(|i| [f64::from(i % 3) * 0.025, 0.0, -f64::from(i / 3) * 0.025]).collect();
    st.positions[1] = vec![[0.075, 0.0, -0.0125]];
    st.positions[2] = vec![[0.0, 0.0, 14.0 * IN2M], [0.03, 0.0, 14.0 * IN2M]];
    (st.attached, st.attached_to) = (std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]), std::rc::Rc::new(vec![None, Some(0), None, None]));
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 5, start_models: 9 });
    let from = crate::regiment::block(&st, 0).unwrap();
    assert!((from.half_extents[1] - 0.0375).abs() < 1e-9, "three ranks: {:?}", from.half_extents);
    let centre = [from.centre[0] + aside * IN2M, from.centre[1], from.centre[2] + ahead * IN2M];
    let to = crate::regiment::Block { centre, facing_rad: f64::to_radians(deg), ..from };
    let at = st.positions[0].iter().chain(&st.positions[1]).map(|p| to.to_world(from.to_local(*p))).collect();
    let pose = Some(crate::activation::BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None });
    ((st, stats, flat_board()), Placed { pose, at, trails: vec![], free: false })
}

/// The block is measured in its own formation, the Hero in it: a pivot is no step (the block has held by turning), and
/// 0.2" on, a turn and 1.6" on are 1.8" of a roll of 2, so it holds too. Asked of the open placement and of the end.
#[test]
fn a_block_with_a_large_hero_keeps_its_depth() {
    let seams = Seams { rules_epoch: ON, moved_shoot: true, sighting: true, shelf_sight: true, hero_attach: true, ..melee_seams() };
    for (ahead, aside, steps) in [(0.0, 0.0, false), (0.2, 1.6, true)] {
        let ((st, stats, ground), placed) = placed_block(ahead, aside);
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 2.0.into() };
        let mut t = vec![Begin, paid, placed];
        assert_eq!(crate::activation::stepped_on_hold(&st, 0, RUSH, &t, seams, &ground), steps, "open, {aside}");
        let refusal = crate::activation::rush_shot_refusal_at(&stats, &st, 0, RUSH, &t, seams, &ground);
        assert_eq!(refusal, None, "aim, {aside}");
        t.push(Intent { kind: RUSH, shoot: steps.then(|| "b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None });
        let end = drive_charge_at(seams, &stats, &st, &ground, t, |_, n| vec![6; n]);
        assert!(matches!(end, ActStep::Done { .. }), "end, {aside}: {end:?}");
        let want: Vec<String> = steps.then(|| "Bounding: a moves 1.8\" and still holds".to_string()).into_iter().collect();
        assert_eq!(told(&end).0, want, "{aside}");
    }
}

/// A Bounding block that turns on the spot and steps the rolled inches holds and has moved, at any angle a Hold may turn;
/// past the roll the declared move stands (AoF: Regiments Advanced Rules v3.6.1, Hold and Pivoting).
#[test]
fn a_block_that_turns_and_steps_holds_and_has_moved() {
    let seams = Seams { rules_epoch: ON, moved_shoot: true, sighting: true, shelf_sight: true, hero_attach: true, ..melee_seams() };
    for (deg, ahead, held, moved) in [(90.0, 0.0, true, false), (90.0, 1.0, true, true), (135.0, 0.0, true, false), (135.0, 1.0, true, true),
        (90.0, 2.5, false, true)] {
        let ((st, stats, ground), placed) = turned_block(ahead, 0.0, deg);
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 2.0.into() };
        let mut t = vec![Begin, paid, placed.clone()];
        assert_eq!(crate::activation::stepped_on_hold(&st, 0, RUSH, &t, seams, &ground), held && moved, "stepped, {deg} {ahead}");
        let refusal = crate::activation::rush_shot_refusal_at(&stats, &st, 0, RUSH, &t, seams, &ground);
        assert_eq!(refusal.is_none(), held, "aim, {deg} {ahead}: {refusal:?}");
        let Placed { pose, at, .. } = placed else { unreachable!() };
        let drop = crate::activation::Drop { mode: RUSH, placed: at, pose, bounding_in: 2.0.into(), ..Default::default() };
        let gate = crate::activation::check_move(&stats, &st, 0, seams, &ground, &drop, true);
        // a walk past the roll is a Rush, which may not turn past 90 degrees; this one turns 90
        assert!(matches!(gate, crate::activation::Check::Ok { .. }), "drag, {deg} {ahead}: {gate:?}");
        t.push(Intent { kind: RUSH, shoot: held.then(|| "b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None });
        let ActStep::Done { state, .. } = drive_charge_at(seams, &stats, &st, &ground, t, |_, n| vec![6; n]) else { panic!("end, {deg} {ahead}") };
        assert_eq!(state.act_moved_round[0] >= 0, moved, "moved, {deg} {ahead}");
    }
}
