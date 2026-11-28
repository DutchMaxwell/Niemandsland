//! `PENDING_EPOCH_EDITION_361` (core rules 3.6.1 Immobile, "may not move or be moved"): Mind Control never moves an Immobile
//! unit (a skirmish push skips it on the same `UnitStatic::unmovable` read). The flag comes from the Immobile row's `next`
//! (gf / aof). RED: the Mind Control skip removed -> the Immobile target moves.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

#[test]
fn from_361_immobile_stamps_unmovable_and_not_below() {
    assert!(storm_bearer("Immobile", "jackals", PENDING_EPOCH_EDITION_361).unmovable, "110");
    assert!(!storm_bearer("Immobile", "jackals", EPOCH_109_SKIRMISH_SHOT_MODS).unmovable, "109");
}

/// Mind Control (jackals) on "b" (Quality 4, a die of 3 fails it), `unmovable` or not: (did b move, the log).
fn mind_control(unmovable: bool) -> (bool, Vec<String>) {
    let epoch = PENDING_EPOCH_EDITION_361;
    let (st, _) = storm_line("Storm of Change", "wormhole_daemons_of_change", epoch);
    let mut b = UnitStatic { name: "b".into(), unmovable, ..Default::default() };
    (b.ctx.quality, b.ctx.defense, b.ctx.tough) = (4, 4, 1);
    let statics = vec![storm_bearer("Mind Control", "jackals", epoch), UnitStatic { name: "ah".into(), ..Default::default() },
                       b, UnitStatic { name: "bh".into(), ..Default::default() }];
    let seed = (0..500).find(|&s| Tray::seeded(s).roll(1)[0] == 3).expect("a seed rolls a 3");
    let (next, shot) = run_storm(&st, &statics, seed, epoch);
    (next.positions[2] != st.positions[2], shot.log)
}

#[test]
fn from_361_mind_control_never_moves_an_immobile_unit() {
    let (moved, log) = mind_control(true);
    assert!(!moved, "the Immobile unit stays put: {log:#?}");
    assert!(log.iter().any(|l| l.contains("is Immobile — it may not be moved")), "rules-must-log: {log:#?}");
    assert!(mind_control(false).0, "control: a movable unit is moved");
}
