//! A joined Hero is part of its unit: a move-through strike at the Hero's base strikes the unit from `EPOCH_199_MARK_GRANTS`.
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

const HOST_X: f64 = 10.0;
const HERO_X: f64 = 3.0;

/// Bearer "b" (player 1) advances from x=0 to x=6 over the enemy host "a" (player 0) and its joined Hero "ah".
fn joined_target_line(epoch: u32, host_alive: i64, hero_alive: i64) -> (Vec<UnitStatic>, State, State) {
    let (mut units, mut st) = super::lent_rules::table(("aof", "kingdom_of_angels"), &[], &["Hero"], epoch);
    st.command_epoch = epoch;
    units[2].model_count = 1;
    units[2].strafe_shoot = crate::unit::strafing_profiles(&[crate::state::Weapon {
        name: "Ember Strike".into(), range: 24.0, attacks: 1, count: 1, ap: 0, rules: vec!["Crossing Strike".into()],
    }]);
    st.positions = vec![
        if host_alive > 0 { vec![[HOST_X * IN2M, 0.0, 0.0]] } else { vec![] },
        if hero_alive > 0 { vec![[HERO_X * IN2M, 0.0, 0.0]] } else { vec![] },
        vec![[0.0, 0.0, 0.0]],
        vec![[100.0 * IN2M, 0.0, 0.0]],
    ];
    st.wounds = vec![
        if host_alive > 0 { vec![1] } else { vec![] },
        if hero_alive > 0 { vec![1] } else { vec![] },
        vec![1],
        vec![1],
    ];
    st.alive = vec![host_alive, hero_alive, 1, 1];
    st.radii = Rc::new(vec![
        vec![IN2M; st.positions[0].len()], vec![IN2M; st.positions[1].len()], vec![IN2M], vec![IN2M],
    ]);
    let mut next = st.clone();
    next.positions[2] = vec![[6.0 * IN2M, 0.0, 0.0]];
    (units, st, next)
}

fn strafe(epoch: u32, host_alive: i64, hero_alive: i64) -> (State, Vec<crate::dice::Roll>, String) {
    let (units, st, mut next) = joined_target_line(epoch, host_alive, hero_alive);
    let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![6], vec![1]]);
    let mut shot = crate::dice::ShootResult::default();
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    crate::sim::tray_strafing(&units, &st, &mut next, 2, seams, &mut tray, &mut shot, Cover::Recorded(None));
    (next, shot.rolls, shot.log.join("\n"))
}

/// Case 2: the host's own models stand at 10", only its joined Hero's base is on the lane. From 199 the unit is the target.
#[test]
fn a_living_host_is_the_target_when_only_its_heros_base_is_crossed() {
    let (next, rolls, log) = strafe(NEW, 1, 1);
    assert!(log.contains("passes over a"), "{log}");
    assert!(!log.contains("passes over ah"), "the joined Hero is not a target of its own: {log}");
    assert_eq!(rolls.iter().filter(|r| r.kind == "attack").map(|r| r.owner.as_str()).collect::<Vec<_>>(), ["b"], "{log}");
    assert_eq!(next.alive[0] + next.alive[1], 1, "the wound lands on the chain: {log}");
}

/// Case 1: the host's own models are gone, the joined Hero alone stands on the lane and is the target.
#[test]
fn a_lone_hero_is_the_target_under_its_own_name() {
    let (next, _, log) = strafe(NEW, 0, 1);
    assert!(log.contains("passes over ah"), "{log}");
    assert!(!log.contains("passes over a "), "{log}");
    assert_eq!(next.alive[0] + next.alive[1], 0, "the wound lands on the lone Hero: {log}");
}

/// Below 199 the host's own bases alone count: neither case 2 nor the lone Hero is a target.
#[test]
fn below_199_only_the_hosts_own_bases_count() {
    for (host_alive, hero_alive) in [(1, 1), (0, 1)] {
        let (next, rolls, log) = strafe(OLD, host_alive, hero_alive);
        assert!(log.is_empty(), "host {host_alive}, hero {hero_alive}: {log}");
        assert!(rolls.is_empty(), "host {host_alive}, hero {hero_alive}: {rolls:?}");
        assert_eq!((next.alive[0], next.alive[1]), (host_alive, hero_alive));
    }
}

/// A unit whose own models and joined Hero are both gone is no target.
#[test]
fn a_unit_really_gone_is_no_target() {
    let (next, rolls, log) = strafe(NEW, 0, 0);
    assert!(log.is_empty(), "{log}");
    assert!(rolls.is_empty(), "{rolls:?}");
    assert_eq!((next.alive[0], next.alive[1]), (0, 0));
}

/// Crossing Attack: one leg over the host's own base and its Hero's base counts as ONE crossing model, not two.
fn crossing_attack_at(host_x: f64, host_z: f64, hero_x: f64) -> (Vec<crate::dice::Roll>, String) {
    let (mut units, mut st) = super::lent_rules::table(("aof", "kingdom_of_angels"), &[], &["Hero"], NEW);
    st.command_epoch = NEW;
    units[2].model_count = 1;
    units[2].crossing_attack = Some(crate::unit::CrossingAttackSpec { dice: 2, wound_target: 6 });
    st.positions = vec![
        vec![[host_x * IN2M, 0.0, host_z * IN2M]],
        vec![[hero_x * IN2M, 0.0, 0.0]],
        vec![[0.0, 0.0, 0.0]],
        vec![[100.0 * IN2M, 0.0, 0.0]],
    ];
    st.wounds = vec![vec![1], vec![1], vec![1], vec![1]];
    st.alive = vec![1, 1, 1, 1];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M], vec![IN2M], vec![IN2M]]);
    let mut next = st.clone();
    next.positions[2] = vec![[12.0 * IN2M, 0.0, 0.0]];
    let mut tray = Tray::seeded(1);
    let mut shot = crate::dice::ShootResult::default();
    let seams = Seams { rules_epoch: NEW, hero_attach: true, ..Seams::default() };
    crate::sim::tray_crossing_attack(&units, &st, &mut next, 2, seams, &mut tray, &mut shot);
    (shot.rolls, shot.log.join("\n"))
}

#[test]
fn a_crossing_attack_over_the_hosts_own_base_and_its_heros_base_counts_one_model() {
    let (rolls, log) = crossing_attack_at(4.0, 0.0, 8.0);
    assert!(log.contains("Crossing Attack: b crosses a"), "{log}");
    assert_eq!(rolls.iter().filter(|r| r.kind == "attack").map(|r| r.count).collect::<Vec<_>>(), [2], "{log}");
}

#[test]
fn a_crossing_attack_over_only_the_heros_base_counts_one_model() {
    let (rolls, log) = crossing_attack_at(HOST_X, 10.0, 4.0);
    assert!(log.contains("Crossing Attack: b crosses a"), "{log}");
    assert_eq!(rolls.iter().filter(|r| r.kind == "attack").map(|r| r.count).collect::<Vec<_>>(), [2], "{log}");
}
