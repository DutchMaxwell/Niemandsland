//! Crossing Strike (army books v3.6.1) is a shot: from 249 who used the weapon may take the step after shooting (Hit & Run, Guerrilla,
//! Harassing, Hit & Run Shooter), once per round, also when the unit fires at nobody.
use super::joined_step_after::{marks, unit};
use super::*;
use crate::acts::{EPOCH_199_MARK_GRANTS, PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW};

/// The unit "a" flies 12" along x, over an enemy 5" ahead or past him (`beside` in inches); every die is a 1.
/// How far it goes on after the flight, and the lines about that.
fn flown(rule: fn(&mut UnitStatic), kind: i64, shoot: bool, beside: f64, epoch: u32) -> (f64, Vec<String>) {
    flown_in("gf", rule, kind, shoot, beside, epoch)
}

fn flown_in(system: &str, rule: fn(&mut UnitStatic), kind: i64, shoot: bool, beside: f64, epoch: u32) -> (f64, Vec<String>) {
    let (mut st, mut statics) = super::strafing::strafe_line();
    play(&mut st, system);
    if system == "aofr" {   // a block that faces the way it goes
        st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: std::f64::consts::FRAC_PI_2, anchor: [IN2M, 0.0, 0.0], frontage: 1, start_models: 1 }), None];
    }
    rule(&mut statics[0]);
    (st.round, st.bands[0].rush, st.positions[1][0][2]) = (1, 12.0, beside * IN2M);
    let action = Action { kind, shoot: shoot.then(|| "b".into()), ..advance_to(12.0) };
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), Seams { rules_epoch: epoch, moved_shoot: true, ..Seams::default() },
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap();
    assert_eq!(shot.log.iter().any(|l| l.contains("passes over")), beside == 0.0, "{:?}", shot.log);
    let at = next.positions[0][0];
    let lines = shot.log.iter().filter(|l| l.contains("steps up to") || l.contains("stays put")).cloned().collect();
    ((at[0] / IN2M - 12.0).hypot(at[2] / IN2M), lines)
}

fn play(st: &mut State, system: &str) {
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.game_system = system.into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
}

fn both(us: &mut UnitStatic) { us.hit_and_run_active = true; }
fn shooter(us: &mut UnitStatic) { us.hit_and_run_shooter_active = true; }
fn fighter(us: &mut UnitStatic) { us.hit_and_run_fighter_active = true; }

#[test]
fn a_strike_is_enough_for_the_step_after_shooting() {
    let steps = (3.0, vec!["Hit & Run: Strafer steps up to 3\" after its attack".to_string()]);
    let round = |(far, lines): (f64, Vec<String>)| ((far * 10.0).round() / 10.0, lines);
    for kind in [ADVANCE, RUSH] {
        assert_eq!(round(flown(both, kind, false, 0.0, NEW)), steps, "{kind}");
        assert_eq!(round(flown(shooter, kind, false, 0.0, NEW)), steps, "{kind}, the half after shooting");
        for (rule, beside, epoch) in [(both as fn(&mut UnitStatic), 0.0, NEW - 1), (both, 0.0, EPOCH_199_MARK_GRANTS), (both, 6.0, NEW), (fighter, 0.0, NEW)] {
            assert_eq!(round(flown(rule, kind, false, beside, epoch)), (0.0, vec![]), "{kind}, {beside}\" beside, {epoch}");
        }
    }
}

/// The army books v3.6.1 of all five games give Crossing Strike and Hit & Run the same words.
#[test]
fn a_strike_is_a_shot_in_every_game() {
    for system in ["gf", "gff", "aof", "aofs", "aofr"] {
        for (epoch, wanted) in [(NEW - 1, 0.0), (NEW, 3.0)] {
            let (far, lines) = flown_in(system, both, RUSH, false, 0.0, epoch);
            assert!((far - wanted).abs() < 0.05, "{system} at {epoch}: {far}, {lines:?}");
        }
    }
}

#[test]
fn a_strike_and_a_shot_give_one_step() {
    for epoch in [NEW - 1, NEW] {
        let (far, lines) = flown(both, ADVANCE, true, 0.0, epoch);
        assert!((far - 3.0).abs() < 0.05, "{far} at {epoch}");
        assert_eq!(lines.len(), 1, "{lines:?}");
    }
}

fn bombs() -> Vec<crate::unit::ShootProfile> {
    crate::unit::strafing_profiles(&[crate::state::Weapon { name: "Bombs".into(), range: 0.0, attacks: 1, count: 1, ap: 0, rules: vec!["Crossing Strike".into()] }])
}

/// Squad "a" and Hero "ah" with rifles as in `guns`; who of them strikes on the way over the enemy; the marks of that activation, whose
/// step is spent, and the log.
fn struck(strikes: [bool; 2], guns: [bool; 2], epoch: u32) -> ([bool; 2], [bool; 2], Vec<String>) {
    struck_in("aof", [&["Harassing"], &["Harassing"]], strikes, guns, epoch)
}

fn struck_in(system: &str, rules: [&[&str]; 2], strikes: [bool; 2], guns: [bool; 2], epoch: u32) -> ([bool; 2], [bool; 2], Vec<String>) {
    let (mut st, mut statics) = unit(rules, guns, epoch);
    play(&mut st, system);
    for u in [0, 1] {
        st.bands[u].advance = 12.0;
        statics[u].strafe_shoot = if strikes[u] { bombs() } else { vec![] };
    }
    st.positions[2] = [0.0, 2.1, 4.2].map(|z| [5.0 * IN2M, 0.0, z * IN2M]).to_vec();
    let action = Action { shoot: guns.contains(&true).then(|| "b".into()), ..advance_to(12.0) };
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), Seams { moved_shoot: true, ..super::joined_allowance::seams(epoch) },
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap();
    (marks(&next), [0, 1].map(|u| next.hit_and_run_round[u] == st.round), shot.log)
}

/// In a joined unit the mark says who has shot: he who used the weapon, beside him who fired his gun in the same activation.
#[test]
fn in_a_joined_unit_who_struck_has_shot() {
    for (strikes, guns, wanted) in [([false, true], [false, false], [false, true]), ([true, false], [false, false], [true, false]), ([false, true], [true, false], [true, true]),
        ([true, true], [false, false], [true, true]), ([false, false], [false, true], [false, true])] {
        let (marks, stepped, log) = struck(strikes, guns, NEW);
        assert_eq!(marks, wanted, "strikes {strikes:?}, guns {guns:?}: {log:?}");
        assert_eq!(stepped, [wanted == [true, true]; 2], "the computer steps when both may, strikes {strikes:?}, guns {guns:?}: {log:?}");
        assert_eq!(struck(strikes, guns, NEW - 1).0, [false, false], "older games keep no mark");
    }
}

/// A charge from 0 to an enemy 12" away, over another one: a step belongs to the melee, as without the strike.
#[test]
fn a_strike_on_the_way_into_a_melee_leaves_the_step_to_the_melee() {
    for (rule, steps) in [("Hit & Run", 1), ("Hit & Run Fighter", 1), ("Hit & Run Shooter", 0)] {
        for (strikes, epoch) in [(true, NEW), (true, NEW - 1), (false, NEW)] {
            let (mut st, mut statics) = unit([&[rule], &[]], [false, false], epoch);
            (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
            (st.positions[1], st.wounds[1], st.alive[1]) = (vec![], vec![], 0);
            (st.positions[3], st.wounds[3], st.alive[3]) = (vec![[5.0 * IN2M, 0.0, 0.0]], vec![1], 1);
            Rc::make_mut(&mut st.radii)[3] = vec![0.5 * IN2M];
            st.bands[0].charge = Some(14.0);
            statics[0].strafe_shoot = if strikes { bombs() } else { vec![] };
            let action = Action { kind: CHARGE, charge: Some("b".into()), ..advance_to(11.0) };
            let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(),
                Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() }, &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap();
            let said = |what: &str| shot.log.iter().filter(|l| l.contains(what)).count();
            assert_eq!((said("passes over"), said("steps up to")), (usize::from(strikes), steps), "{rule} at {epoch}, strikes {strikes}: {:?}", shot.log);
        }
    }
}

/// In the other games a joined unit still steps as one: no member has a mark of his own, and nobody goes when one of them may not.
#[test]
fn a_joined_hero_of_the_other_games_steps_with_his_unit() {
    for system in ["gff", "aofs", "aofr"] {
        let (marks, stepped, log) = struck_in(system, [&["Harassing"], &["Harassing"]], [false, true], [false, false], NEW);
        assert_eq!((marks, stepped[0]), ([false, false], true), "{system}: {log:?}");
        let (marks, stepped, log) = struck_in(system, [&[], &["Harassing"]], [false, true], [false, false], NEW);
        assert_eq!((marks, stepped), ([false, false], [false, false]), "{system}, the squad has no such rule: {log:?}");
    }
}

/// What the finished activation tells the table, which offers a player the step after it: the unit has shot.
#[test]
fn the_table_hears_of_a_strike_as_of_a_shot() {
    use crate::activation::{volley_shots, ActStep, Input};
    for (beside, epoch, wanted) in [(0.0, NEW, true), (6.0, NEW, false), (0.0, NEW - 1, false)] {
        let (mut st, statics) = super::strafing::strafe_line();
        (st.round, st.positions[1][0][2]) = (1, beside * IN2M);
        st.roster = Rc::new(crate::state::Roster {
            keys: vec!["a".into(), "b".into()],
            index: [("a".to_string(), 0), ("b".to_string(), 1)].into_iter().collect(),
            profile: vec![0, 1],
        });
        let t = [
            Input::Begin,
            Input::Placed { at: vec![[12.0 * IN2M, 0.0, 0.0]], trails: vec![], pose: None, free: false },
            Input::Intent { kind: RUSH, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None },
        ];
        let step = volley_shots(&statics, &st, "a", &super::lent_moves::open_ground(), Seams { rules_epoch: epoch, ..Seams::default() }, &t, false).0;
        let ActStep::Done { volley_fired, lines, .. } = step else { panic!("{beside}\" beside at {epoch}: {step:?}") };
        assert_eq!(lines.iter().any(|l| l.text.contains("passes over")), beside == 0.0, "{lines:?}");
        assert_eq!(volley_fired, wanted, "{beside}\" beside at {epoch}");
    }
}
