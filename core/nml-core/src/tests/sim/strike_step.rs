//! Crossing Strike attacks "as if it was shooting" (army books v3.6.1): from 249 who used the weapon may take the step after shooting
//! (Hit & Run, Guerrilla, Harassing, Hit & Run Shooter), once per round, also when the unit fires at nobody.
use super::joined_step_after::{marks, unit};
use super::*;
use crate::acts::{EPOCH_199_MARK_GRANTS, PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW};

/// The unit "a" flies 12" along x, over an enemy 5" ahead or past him (`beside` in inches); every die is a 1.
/// How far it goes on after the flight, and the lines about that.
fn flown(rule: fn(&mut UnitStatic), kind: i64, shoot: bool, beside: f64, epoch: u32) -> (f64, Vec<String>) {
    let (mut st, mut statics) = super::strafing::strafe_line();
    rule(&mut statics[0]);
    (st.round, st.bands[0].rush, st.positions[1][0][2]) = (1, 12.0, beside * IN2M);
    let action = Action { kind, shoot: shoot.then(|| "b".into()), ..advance_to(12.0) };
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), Seams { rules_epoch: epoch, ..Seams::default() },
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap();
    assert_eq!(shot.log.iter().any(|l| l.contains("passes over")), beside == 0.0, "{:?}", shot.log);
    let at = next.positions[0][0];
    let lines = shot.log.iter().filter(|l| l.contains("steps up to") || l.contains("stays put")).cloned().collect();
    ((at[0] / IN2M - 12.0).hypot(at[2] / IN2M), lines)
}

fn both(us: &mut UnitStatic) { us.hit_and_run_active = true; }
fn shooter(us: &mut UnitStatic) { us.hit_and_run_shooter_active = true; }
fn fighter(us: &mut UnitStatic) { us.hit_and_run_fighter_active = true; }

#[test]
fn a_strike_is_enough_for_the_step_after_shooting() {
    let steps = |rule: &str| (3.0, vec![format!("{rule}: Strafer steps up to 3\" after its attack")]);
    let round = |(far, lines): (f64, Vec<String>)| ((far * 10.0).round() / 10.0, lines);
    for kind in [ADVANCE, RUSH] {
        assert_eq!(round(flown(both, kind, false, 0.0, NEW)), steps("Hit & Run"), "{kind}");
        assert_eq!(round(flown(shooter, kind, false, 0.0, NEW)), steps("Hit & Run Shooter"), "{kind}");
        for (rule, beside, epoch) in [(both as fn(&mut UnitStatic), 0.0, NEW - 1), (both, 0.0, EPOCH_199_MARK_GRANTS), (both, 6.0, NEW), (fighter, 0.0, NEW)] {
            assert_eq!(round(flown(rule, kind, false, beside, epoch)), (0.0, vec![]), "{kind}, {beside}\" beside, {epoch}");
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

/// Squad "a" and Hero "ah" with rifles as in `guns`; who of them strikes on the way over the enemy; the marks of that activation.
fn struck(strikes: [bool; 2], guns: [bool; 2], epoch: u32) -> ([bool; 2], [f64; 2], Vec<String>) {
    let (mut st, mut statics) = unit([&["Harassing"], &["Harassing"]], guns, epoch);
    for u in [0, 1] {
        st.bands[u].advance = 12.0;
        statics[u].strafe_shoot = if strikes[u] { crate::unit::strafing_profiles(&[crate::state::Weapon {
            name: "Bombs".into(), range: 0.0, attacks: 1, count: 1, ap: 0, rules: vec!["Crossing Strike".into()] }]) } else { vec![] };
    }
    st.positions[2] = [0.0, 2.1, 4.2].map(|z| [5.0 * IN2M, 0.0, z * IN2M]).to_vec();
    let action = Action { shoot: guns.contains(&true).then(|| "b".into()), ..advance_to(12.0) };
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), super::joined_allowance::seams(epoch),
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap();
    let far = [0, 1].map(|u| (next.positions[u][0][0] / IN2M - 12.0).hypot((next.positions[u][0][2] - st.positions[u][0][2]) / IN2M));
    (marks(&next), far, shot.log.clone())
}

/// In a joined unit the mark says who has shot: he who used the weapon, beside him who fired his gun in the same activation.
#[test]
fn in_a_joined_unit_who_struck_has_shot() {
    for (strikes, guns, wanted) in [([false, true], [false, false], [false, true]), ([true, false], [false, false], [true, false]), ([false, true], [true, false], [true, true]),
        ([true, true], [false, false], [true, true]), ([false, false], [false, true], [false, true])] {
        let (marks, far, log) = struck(strikes, guns, NEW);
        assert_eq!(marks, wanted, "strikes {strikes:?}, guns {guns:?}: {log:?}");
        let steps = wanted == [true, true];
        assert!(far.iter().all(|f| (f - if steps { 3.0 } else { 0.0 }).abs() < 0.05), "strikes {strikes:?}, guns {guns:?}: {far:?} {log:?}");
        assert_eq!(struck(strikes, guns, NEW - 1).0, [false, false], "older games keep no mark");
    }
}
