//! A High Angel's Crossing Strike follows its own move in a joined unit.
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

const HOST: f64 = 0.0;
const HERO: f64 = 2.5;
const CLEAR: f64 = 6.0;

/// Parallel 10" moves. Each enemy's z coordinate in inches puts it under one path or clear of both.
fn fly(epoch: u32, lanes: [f64; 2], armed: &[usize]) -> (Vec<i64>, Vec<String>, String, Vec<String>) {
    let (mut units, mut state) = super::lent_rules::table(("aof", "kingdom_of_angels"), &[], &["Hero"], epoch);
    for &b in armed {
        units[b].model_count = 1;
        units[b].strafe_shoot = crate::unit::strafing_profiles(&[crate::state::Weapon {
            name: "Ember Strike".into(), range: 24.0, attacks: 1, count: 1, ap: 0, rules: vec!["Crossing Strike".into()],
        }]);
    }
    state.positions = [(0.0, HOST), (0.0, HERO), (3.0, lanes[0]), (6.0, lanes[1])]
        .into_iter().map(|(x, z)| vec![[x * IN2M, 0.0, z * IN2M]]).collect();
    let mut next = state.clone();
    for b in 0..2 { next.positions[b][0][0] = 10.0 * IN2M; }
    let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![6], vec![1]]);
    tray.offer_free("tag_target:a:Crossing Strike".into(), Some("b".into()));
    let mut shot = crate::dice::ShootResult::default();
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    crate::sim::tray_strafing(&units, &state, &mut next, 0, seams, &mut tray, &mut shot, Cover::Recorded(None));
    let owners = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.owner.clone()).collect();
    (next.alive[2..].to_vec(), tray.feed().unwrap().free_choices[0].hints.clone(), shot.log.join("\n"), owners)
}

#[test]
fn the_host_cannot_trigger_its_heros_weapon() {
    let (alive, _, log, _) = fly(NEW, [HOST, CLEAR], &[1]);
    assert!(log.is_empty(), "{log}");
    assert_eq!(alive, [1, 1]);
}

#[test]
fn the_hero_crosses_without_the_host() {
    let (alive, _, log, _) = fly(NEW, [CLEAR, HERO], &[1]);
    assert_eq!(alive, [1, 0], "{log}");
    assert!(log.contains("Crossing Strike: a passes over bh "), "{log}");
}

#[test]
fn the_host_adds_no_target_to_the_heros_pick() {
    let (alive, hints, log, _) = fly(NEW, [HOST, HERO], &[1]);
    assert_eq!(alive, [1, 0], "{log}");
    assert!(hints.is_empty(), "{hints:?}");
}

#[test]
fn the_owner_can_pick_the_farther_of_two_enemies_under_the_hero() {
    let (alive, hints, log, _) = fly(NEW, [HERO, HERO], &[1]);
    assert_eq!(hints, ["max:1", "bh", "b"], "{log}");
    assert_eq!(alive, [0, 1], "{log}");
}

#[test]
fn only_the_bearer_that_crossed_the_chosen_target_shoots() {
    let (_, hints, log, owners) = fly(NEW, [HOST, HERO], &[0, 1]);
    assert_eq!(owners, ["a"], "{log}");
    assert_eq!(hints, ["max:1", "bh", "b"]);
}

#[test]
fn the_old_recording_measures_the_host() {
    let (alive, _, log, _) = fly(OLD, [HOST, HERO], &[1]);
    assert_eq!(alive, [0, 1], "{log}");
}
