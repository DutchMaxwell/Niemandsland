//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Guarded family (Guarded, Sturdy, Safety Gear, Tenacious) gives +1
//! Defense while the unit has not activated and moved this round, at any range - no longer "when shot/charged from over
//! 9"/6"". Below the gate the old over-gap reading stays byte-exact. RED: `Ctx::guarded_gap_open` answering the old gap
//! test at 110 -> the near-shot and moved legs fail.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

fn save_target(r: &ShootResult) -> i64 {
    r.rolls.iter().find(|x| x.kind == "defense").map(|x| x.target).unwrap_or(-1)
}

/// A Guarded Defense 4 unit at `epoch`, last moved in round `moved_round` of round 2.
fn guarded(epoch: u32, moved_round: i64) -> Ctx {
    Ctx { guarded: true, rules_epoch: epoch, moved_round, act_moved_round: moved_round, round: 2, guarded_charge_over_in: crate::combat::CHARGE_LONG_RANGE_IN,
          ..defender(4, 10) }
}

fn shot(def: &Ctx, dist_in: f64) -> i64 {
    let att = Ctx { quality: 2, ..Default::default() };
    let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 20, count: 1, ..Default::default() }];
    save_target(&resolve_shooting_with_tray(&rifle, &[0], &[20], &att, def, dist_in, &mut Tray::seeded(3)))
}

fn impact(def: &Ctx, gap_in: f64) -> i64 {
    save_target(&resolve_impact_pool_at(20, 0, "a", def, "b", Some((gap_in, true)), &mut Tray::seeded(3)))
}

#[test]
fn from_361_guarded_holds_while_the_unit_has_not_moved_at_any_range() {
    let unmoved = guarded(PENDING_EPOCH_EDITION_361, 1);
    assert_eq!((shot(&unmoved, 3.0), shot(&unmoved, 12.0)), (3, 3), "unmoved: +1 Defense near and far");
    assert_eq!(impact(&unmoved, 2.0), 3, "unmoved: a charge from 2\" too");
    let line = resolve_impact_pool_at(20, 0, "a", &unmoved, "b", Some((2.0, true)), &mut Tray::seeded(3)).log.join("|");
    assert!(line.contains("has not activated and moved this round"), "rules-must-log names the 3.6.1 reason: {line}");
    let moved = guarded(PENDING_EPOCH_EDITION_361, 2);
    assert_eq!((shot(&moved, 3.0), shot(&moved, 12.0)), (4, 4), "moved this round: no +1, even from far");
    assert_eq!(impact(&moved, 10.0), 4, "moved this round: no +1 on a long charge");
}

#[test]
fn below_361_guarded_keeps_the_over_gap_reading() {
    for moved_round in [1, 2] {
        let old = guarded(EPOCH_109_SKIRMISH_SHOT_MODS, moved_round);
        assert_eq!((shot(&old, 3.0), shot(&old, 12.0)), (4, 3), "109: the 9\" gap decides (moved {moved_round})");
        assert_eq!((impact(&old, 2.0), impact(&old, 10.0)), (4, 3), "109: the charge gap decides");
    }
}
