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
    let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: roll };
    let mut t = vec![Begin, paid];
    if dragged > 0.0 { t.push(Placed { pose: None, at: vec![[-dragged * IN2M, 0.0, 0.0]], trails: vec![] }); }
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
        let paid = Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 2.0 };
        let placed = Placed { pose: None, at: vec![[-0.5 * IN2M, 0.0, 0.0]], trails: trail(out) };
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
        let traced = Some(vec![crate::io::TracedRoll { tag: "bounding_d3".into(), faces: vec![2], plus: 0 }]);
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
