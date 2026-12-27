//! The Dangerous terrain test of a move that is no Advance, Rush or Charge (GF / AoF Core Rules v3.6.1 p. 1: models that move across
//! such ground): the step after a shot or a melee, Dash, the move after a melee. From 199, for the computer's units and a player's.
use super::*;
use std::cell::RefCell;

type Game = (State, Vec<UnitStatic>);

/// A table with one Dangerous piece from `x.0` to `x.1` and from `z.0` to `z.1`, inches from the centre.
fn mined(x: (f64, f64), z: (f64, f64)) -> Terrain {
    let half = |s: (f64, f64)| ((s.0 + s.1) * 0.5 * IN2M, (s.1 - s.0) * 0.5 * IN2M);
    let ((cx, hx), (cz, hz)) = (half(x), half(z));
    Terrain::build(&PlainTerrain {
        sandbox: vec![crate::terrain::Obb { c: [cx, cz], he: [hx, hz], yaw: 0.0, kind: crate::terrain::DANGEROUS, slabs: Vec::new() }],
        cell_params: CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// The same from one long table edge to the other.
fn strip(from: f64, to: f64) -> Terrain {
    mined((from, to), (-24.0, 24.0))
}

/// "a" (one Tough 30 model, a weak blade and a gun) against "b" (two Tough 3 models) at `gap` inches; `side` has Hit & Run.
fn game(gap: f64, side: usize) -> Game {
    let (st, mut stats) = melee_line(gap, 1, 30, vec![blade(1, 1)], 2, 3, vec![]);
    stats[0].shoot = vec![ShootProfile { name: "Gun".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
    (stats[side].hit_and_run_active, stats[side].hit_and_run_rule, stats[side].hit_and_run_move_in) = (true, "Hit & Run".into(), 3.0);
    (st, stats)
}

/// `a`'s activation, and what was rolled: (kind, dice). The first `ones` dice of a Dangerous test are 1s, a morale die is 6.
fn play(epoch: u32, seats: u32, (st, stats): &Game, ground: &Terrain, tape: Vec<Input>, ones: usize) -> (ActStep, Vec<(String, usize)>) {
    let rolled = RefCell::new(Vec::new());
    let seams = Seams { rules_epoch: epoch, human_seats: seats, dangerous_end_morale: true, ..melee_seams() };
    let end = drive_charge_at(seams, stats, st, ground, tape, |kind, n| {
        rolled.borrow_mut().push((kind.to_string(), n));
        (0..n).map(|k| match kind { "dangerous" => if k < ones { 1 } else { 6 }, "morale" => 6, _ => 1 }).collect()
    });
    (end, rolled.into_inner())
}

fn tests(rolled: &[(String, usize)]) -> Vec<usize> {
    rolled.iter().filter(|r| r.0 == "dangerous").map(|r| r.1).collect()
}

fn done(end: ActStep) -> (State, Vec<String>) {
    let ActStep::Done { state, lines, .. } = end else { panic!("not over: {end:?}") };
    (state, lines.into_iter().map(|l| l.text).collect())
}

fn charge(player_b: bool, answer: &str) -> Vec<Input> {
    let mut tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: player_b, teleport: None }];
    if player_b { tape.push(Choice { id: "post_melee:b:step".into(), option: answer.into() }); }
    tape
}

fn hold(shoot: Option<&str>) -> Vec<Input> {
    vec![Begin, Intent { kind: HOLD, shoot: shoot.map(Into::into), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }]
}

fn spots(at: &[(f64, f64)]) -> String {
    at.iter().enumerate().map(|(i, p)| format!("{i}:{},0,{}", p.0 * IN2M, p.1 * IN2M)).collect::<Vec<_>>().join(";")
}

/// The charged player's drag. After the pile in "b" stands at x = 6, z = 0 and at x = 5.3, z = 0.86.
#[test]
fn a_players_step_out_of_a_melee_is_tested() {
    let g = game(6.0, 2);
    let run = |g: &Game, ground: &Terrain, to: &[(f64, f64)], ones| play(199, 0, g, ground, charge(true, &spots(to)), ones);
    let ground = strip(7.5, 8.0);
    let (end, rolled) = run(&g, &ground, &[(8.9, 0.0), (8.1, 0.86)], 2);
    assert_eq!(tests(&rolled), [6], "one test for the unit, a die per wound it has left");
    let (state, lines) = done(end);
    assert_eq!(state.wounds[2].iter().sum::<i64>(), 4);
    assert!(lines.iter().any(|l| l.starts_with("Hit & Run: Defender steps")), "{lines:?}");
    assert!(lines.iter().any(|l| l == "Defender takes 2 wounds from dangerous terrain"), "{lines:?}");
    assert_eq!(tests(&run(&g, &ground, &[(7.1, 0.0)], 0).1), [6], "one model that crosses is enough");
    assert!(tests(&run(&g, &ground, &[(6.0, -0.9)], 0).1).is_empty(), "clear ground");
    // The second model stands in the mines from the start: every way into contact crosses them, so it does not pile in. Then it
    // stays there: nobody moved across them.
    let beside = mined((5.9, 6.1), (1.4, 1.6));
    let (end, rolled) = run(&g, &beside, &[(6.9, 0.3)], 0);
    assert!(tests(&rolled).is_empty(), "a model that stays put does not move across anything");
    assert!((done(end).0.positions[2][1][2] / IN2M - 1.5).abs() < 0.01, "it still stands in them");
    assert_eq!(tests(&run(&g, &beside, &[(6.0, 0.0), (5.3, 1.8)], 0).1), [6], "one that starts there and moves does");
    let mut flies = game(6.0, 2);
    Rc::get_mut(&mut flies.0.profiles).unwrap().list[2].special_rules = vec!["Flying".into()];
    assert!(tests(&run(&flies, &ground, &[(8.9, 0.0), (8.1, 0.86)], 0).1).is_empty(), "Flying ignores the ground");
}

/// A move the table made and reports, the state holding its end: the way counts, not the place. The wounds are told once.
#[test]
fn a_move_the_table_reports_is_tested() {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    let (st, stats) = game(6.0, 0);
    let x0 = st.positions[0][0][0] / IN2M;
    let ground = strip(x0 - 2.0, x0 - 1.0);
    let walk = |epoch: u32, way: &[f64], rule: &str, faces: &[Vec<u8>]| {
        let mut after = st.clone();
        after.positions[0][0][0] = way.last().unwrap() * IN2M;
        let mut list = after.profiles.list.clone();
        list[after.roster.profile[0]].special_rules = vec![rule.into()];
        after.profiles = Rc::new(crate::state::Profiles { list, index: after.profiles.index.clone() });
        let trail = if way.len() > 1 { way.iter().map(|x| [x * IN2M, 0.0]).collect() } else { vec![] };
        let args = DangerousArgs { stepped: Some((vec![[way[0] * IN2M, 0.0, 0.0]], vec![trail])), land: true, ..Default::default() };
        let seams = Seams { rules_epoch: epoch, ..melee_seams() };
        step_dangerous(&stats, &after, "a", &ground, &args, seams, faces, "auto")
    };
    let dice = |epoch: u32, way: &[f64], rule: &str| match walk(epoch, way, rule, &[]) {
        DangerousStep::NeedRoll { faces, .. } => faces,
        DangerousStep::Done { .. } => 0,
        other => panic!("{other:?}"),
    };
    assert_eq!(dice(199, &[x0, x0 - 3.0], "Hero"), 30, "over the mines, a die per wound");
    assert_eq!(dice(199, &[x0, x0 - 1.5], "Hero"), 30, "into them");
    assert_eq!(dice(199, &[x0 - 1.5, x0], "Hero"), 30, "out of them");
    assert_eq!(dice(199, &[x0 - 1.5], "Hero"), 0, "it stayed where it was");
    assert_eq!(dice(199, &[x0, x0 + 3.0], "Hero"), 0, "clear ground");
    assert_eq!(dice(199, &[x0, x0 - 3.0], "Flying"), 0, "Flying ignores the ground");
    assert_eq!(dice(198, &[x0, x0 - 3.0], "Hero"), 0, "an older game");
    let faces: Vec<u8> = (0..30).map(|k| if k < 2 { 1 } else { 6 }).collect();
    let DangerousStep::Done { state, lines, .. } = walk(199, &[x0, x0 - 3.0], "Hero", &[faces]) else { panic!("not over") };
    assert_eq!(state.wounds[0], [28]);
    assert_eq!(lines.iter().filter(|l| l.text.ends_with(" takes 2 wounds from dangerous terrain")).count(), 1, "{lines:?}");
}

/// The log tells the wounds of the activation's own test from 199; an older recorded game keeps its lines.
#[test]
fn the_wounds_of_the_own_test_are_told_from_199() {
    let g = game(6.0, 0);
    let x0 = g.0.positions[0][0][0] / IN2M;
    let told = |epoch: u32| {
        let (end, rolled) = play(epoch, 0, &g, &strip(x0 - 1.0, x0 + 1.0), hold(None), 2);
        assert_eq!(tests(&rolled), [30], "it activates in the mines");
        let (state, lines) = done(end);
        assert_eq!(state.wounds[0], [28]);
        lines.into_iter().filter(|l| l.contains("from dangerous terrain")).count()
    };
    assert_eq!((told(198), told(199)), (0, 1));
}

/// The player of the unit places the wounds.
#[test]
fn the_player_places_the_wounds_of_the_step() {
    let g = game(6.0, 2);
    let tape = charge(true, &spots(&[(8.9, 0.0), (8.1, 0.86)]));
    let ground = strip(7.5, 8.0);
    let (end, _) = play(199, 1 << 2, &g, &ground, tape.clone(), 1);
    let ActStep::NeedChoice { id, owner, .. } = end else { panic!("no question: {end:?}") };
    assert_eq!((id.as_str(), owner.as_str()), ("wound_alloc:dangerous:b:0", "b"));
    let tape = tape.into_iter().chain([Choice { id, option: "slot:1".into() }]).collect();
    assert_eq!(done(play(199, 1 << 2, &g, &ground, tape, 1).0).0.wounds[2], [3, 2]);
}

/// Step, test, Retreating Strike: a unit the ground destroys strikes nobody.
#[test]
fn the_retreating_strike_comes_after_the_test() {
    let mut g = game(6.0, 2);
    g.1[2].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    (g.0.wounds[2], g.0.positions[2], g.0.alive[2], g.1[2].wounds_max, g.1[2].model_count) = (vec![3], vec![[6.0 * IN2M, 0.0, 0.0]], 1, vec![3], 1);
    g.0.kits[2] = Rc::new(vec![kit(1, 3)]);
    g.0.radii = Rc::new(vec![vec![0.5 * IN2M]; 4]);
    let ground = mined((6.0, 8.0), (-3.0, -1.5));
    let run = |ones| play(199, 0, &g, &ground, charge(true, &spots(&[(6.5, -2.0)])), ones);
    let kinds = |rolled: Vec<(String, usize)>| rolled.into_iter().map(|r| r.0).filter(|k| ["dangerous", "ravage"].contains(&k.as_str())).collect::<Vec<_>>();
    assert_eq!(kinds(run(0).1), ["dangerous", "ravage"]);
    let (end, rolled) = run(3);
    assert_eq!(kinds(rolled), ["dangerous"]);
    let (_, lines) = done(end);
    assert!(!lines.iter().any(|l| l.starts_with("Retreating Strike")), "nobody is left to speak of: {lines:?}");
}

/// A unit that was in melee takes no morale test from wounds at the end of its activation (p. 1, Morale): mines everywhere, so the
/// charge, the move back and the last move are tested, 8 wounds each time. The one morale test is the lost melee's own.
#[test]
fn the_wounds_after_a_melee_owe_no_morale() {
    for dash in [false, true] {
        let mut g = game(6.0, 0);
        g.1[0].hit_and_run_active = !dash;
        g.1[0].dash_place = dash.then(|| crate::unit::PlaceSpec { name: "Dash".into(), dice: 1, plus: 2.0 });
        let (end, rolled) = play(199, 0, &g, &strip(-24.0, 24.0), charge(false, ""), 8);
        assert_eq!(tests(&rolled), [30, 22, 14], "dash {dash}");
        assert_eq!(rolled.iter().map(|r| r.0.as_str()).filter(|&k| k != "dash").collect::<Vec<_>>(),
            ["dangerous", "attack", "morale", "dangerous", "dangerous"], "dash {dash}");
        assert_eq!(done(end).0.wounds[0], [6]);
    }
}

/// The computer's own steps out of a melee: "a" ends at x = 2.7, z = -2, "b" at x = 7.5 and 6.8. The charge itself is clear of both.
#[test]
fn the_computers_step_out_of_a_melee_is_tested() {
    for (side, ground) in [(0, mined((2.2, 3.2), (-2.6, -1.9))), (2, strip(7.6, 8.0))] {
        let count = |epoch| tests(&play(epoch, 0, &game(6.0, side), &ground, charge(false, ""), 0).1);
        assert_eq!((count(198), count(199)), (vec![], vec![if side == 0 { 30 } else { 6 }]), "unit {side}");
    }
}

/// The table rolled the test of the charge itself (`Paid`): the moves after the melee are other moves and have their own.
#[test]
fn a_paid_charge_does_not_pay_for_the_step() {
    let paid = Input::Paid { start: true, dangerous: true, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    // Mines everywhere: "a" charges, moves back and steps. Flying, it leaves the step of "b" alone.
    for (side, pays, want) in [(0, false, vec![30, 30, 30]), (0, true, vec![30, 30]), (2, false, vec![6]), (2, true, vec![6])] {
        let mut g = game(6.0, side);
        if side == 2 { Rc::get_mut(&mut g.0.profiles).unwrap().list[0].special_rules = vec!["Flying".into()]; }
        let mut tape = charge(false, "");
        if pays { tape.insert(1, paid.clone()); }
        assert_eq!(tests(&play(199, 0, &g, &strip(-24.0, 24.0), tape, 0).1), want, "unit {side}, paid {pays}");
    }
}

/// The step after a shot: its wounds count for the morale test at the end of the activation.
#[test]
fn the_step_after_a_shot_is_tested_and_owes_morale() {
    let mut g = game(12.0, 0);
    (g.0.positions[0], g.0.wounds[0], g.0.alive[0]) = ((0..3).map(|k| [0.0, 0.0, 1.5 * f64::from(k) * IN2M]).collect(), vec![1; 3], 3);
    (g.1[0].wounds_max, g.1[0].model_count, g.0.kits[0]) = (vec![1; 3], 3, Rc::new((1..4).map(|w| kit(w, 1)).collect()));
    g.0.radii = Rc::new(vec![vec![0.5 * IN2M; 3], vec![0.5 * IN2M], vec![0.5 * IN2M; 2], vec![0.5 * IN2M]]);
    let run = |epoch, ones| play(epoch, 0, &g, &strip(-3.0, -2.0), hold(Some("b")), ones);
    let morale = |rolled: &[(String, usize)]| rolled.iter().filter(|r| r.0 == "morale").count();
    let (end, rolled) = run(199, 2);
    assert_eq!((tests(&rolled), morale(&rolled)), (vec![3], 1));
    assert_eq!(done(end).0.alive[0], 1);
    let (_, unhurt) = run(199, 0);
    assert_eq!((tests(&unhurt), morale(&unhurt)), (vec![3], 0));
    assert!(tests(&run(198, 0).1).is_empty(), "older games play as they were recorded");
}

/// The step after a shot is told before the wounds of its test. The 3" step of a row 1.5" apart ends on spots its neighbours had.
#[test]
fn the_wounds_of_the_step_after_a_shot_name_the_new_spots() {
    for (gap, onto_a_neighbour) in [(1.5, true), (1.7, false)] {
        let mut g = game(12.0, 0); // the row points at the middle of "b", so the step goes along it
        (g.0.positions[0], g.0.wounds[0], g.0.alive[0]) = ((0..4).map(|k| [-gap * f64::from(k) * IN2M, 0.0, 0.75 * IN2M]).collect(), vec![1; 4], 4);
        (g.1[0].wounds_max, g.1[0].model_count, g.0.kits[0]) = (vec![1; 4], 4, Rc::new((1..5).map(|w| kit(w, 1)).collect()));
        g.0.radii = Rc::new(vec![vec![0.5 * IN2M; 4], vec![0.5 * IN2M], vec![0.5 * IN2M; 2], vec![0.5 * IN2M]]);
        let (end, rolled) = play(199, 0, &g, &strip(-24.0, 24.0), hold(Some("b")), 2);
        assert_eq!(tests(&rolled), [4, 2], "the hold and the step, {gap} apart: {rolled:?}");
        let ActStep::Done { landings, .. } = end else { panic!("not over: {end:?}") };
        assert_eq!(crate::landing::wounds_name_their_spots(&g.0, &landings), 4, "{gap} apart");
        let step = landings.iter().position(|l| !l.moved_to.is_empty()).expect("the step is told");
        assert_eq!(landings.iter().filter(|l| !l.moved_to.is_empty()).count(), 1, "once");
        let taken = landings[step..].iter().flat_map(|l| &l.models).filter(|m| {
            g.0.positions[0].iter().enumerate().any(|(k, p)| k != m.slot && (p[0] - m.at[0]).hypot(p[2] - m.at[2]) < 0.001)
        }).count();
        assert_eq!(taken > 0, onto_a_neighbour, "{gap} apart: {landings:?}");
    }
}

#[test]
fn a_dash_is_tested() {
    let mut g = game(12.0, 2);
    g.1[2].hit_and_run_active = false;
    g.1[0].dash_place = Some(crate::unit::PlaceSpec { name: "Dash".into(), dice: 1, plus: 2.0 });
    let count = |epoch| tests(&play(epoch, 0, &g, &strip(1.0, 2.0), hold(None), 0).1);
    assert_eq!((count(198), count(199)), (vec![], vec![30]));
}

/// The computer's charger that may not step says why at the table too, from 199: only some models of the joined unit have the rule.
#[test]
fn the_computers_mixed_charger_says_why_it_stays() {
    let mut g = game(6.0, 0);
    (g.0.attached, g.0.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    g.0.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    let said = |epoch, tape| done(play(epoch, 0, &g, &flat_board(), tape, 0).0).1.into_iter().filter(|l| l.starts_with("Hit & Run")).collect::<Vec<_>>();
    assert_eq!(said(199, charge(false, "")), ["Hit & Run: Charger stays put - not every model in the unit has the rule"]);
    assert!(said(198, charge(false, "")).is_empty(), "older games keep their lines");
    assert!(said(199, hold(Some("b"))).is_empty(), "after a shot the table says it itself");
}
