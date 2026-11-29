//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Valiant family (Valiant, Hold the Line, Hive Bond) gives +1 to Morale
//! Test rolls while the unit has not activated and moved this round - no shot / charge gap any more. Below the gate the 3.6.0
//! band (shot at 9" or under / charge from 6" or under) still takes the share out. RED: the 3.6.1 branch removed from
//! `drop_banner_for_cause` -> the near-shot unmoved leg tests on the plain Quality.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

/// The morale die's target for "b" (Quality 4, a Valiant +1 stamped) after a shot from `over_in`, last moved in `moved_round`.
fn target(epoch: u32, moved_round: i64, over_in: f64) -> (i64, Vec<String>) {
    let (mut st, _) = storm_line("Storm of Change", "wormhole_daemons_of_change", epoch);
    st.morale_bonus[2] = 1;
    (st.round, st.moved_round[2], st.act_moved_round[2]) = (2, moved_round, moved_round);
    let mut b = UnitStatic { name: "b".into(), ..Default::default() };
    (b.ctx.quality, b.ctx.defense, b.ctx.tough, b.ctx.valiant_bonus) = (4, 4, 1, 1);
    let statics = vec![UnitStatic { name: "a".into(), ..Default::default() }, UnitStatic { name: "ah".into(), ..Default::default() },
                       b, UnitStatic { name: "bh".into(), ..Default::default() }];
    let (mut tray, mut shot) = (Tray::seeded(3), ShootResult::default());
    tray_morale(&mut st, &statics, 2, false, Seams { rules_epoch: epoch, ..Seams::default() }, &mut tray, &mut shot, Some(over_in), None);
    (shot.rolls.iter().find(|r| r.count == 1).map(|r| r.target).unwrap_or(-1), shot.log)
}

#[test]
fn from_361_valiant_holds_while_unmoved_at_any_range() {
    assert_eq!((target(PENDING_EPOCH_EDITION_361, 1, 3.0).0, target(PENDING_EPOCH_EDITION_361, 1, 12.0).0), (3, 3), "unmoved");
    let (t, log) = target(PENDING_EPOCH_EDITION_361, 2, 12.0);
    assert_eq!(t, 4, "moved this round: no +1, even from far");
    assert!(log.iter().any(|l| l.contains("activated and moved this round")), "rules-must-log names why: {log:#?}");
}

#[test]
fn below_361_valiant_keeps_the_shot_band() {
    for moved_round in [1, 2] {
        let e = EPOCH_109_SKIRMISH_SHOT_MODS;
        assert_eq!((target(e, moved_round, 3.0).0, target(e, moved_round, 12.0).0), (4, 3), "109 band (moved {moved_round})");
    }
}
