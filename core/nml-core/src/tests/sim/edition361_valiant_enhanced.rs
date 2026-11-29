//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): an Enhanced form of the Valiant family (Enhanced Valiant - a new row -,
//! Enhanced Hold the Line, Enhanced Hive Bond) gives its +1 always, also on a unit that moved (`Ctx::valiant_always`), and only
//! +1 (the 3.5 Boost's +2 is gone). RED: the `valiant_always` skip removed -> the moved unit loses its +1.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

#[test]
fn from_361_the_enhanced_forms_stamp_always_and_plus_one() {
    let hdf = |rules: &[&str], e: u32| {
        let p = Profile { special_rules: rules.iter().map(|r| r.to_string()).collect(), ..storm_bearer_profile("human_defense_force") };
        UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, e).ctx
    };
    let new = hdf(&["Hold the Line", "Enhanced Hold the Line"], PENDING_EPOCH_EDITION_361);
    assert!(new.valiant_always, "110: Enhanced Hold the Line keeps the share");
    assert_eq!(new.morale_bonus, 1, "110: +1 always, not +2");
    let old = hdf(&["Hold the Line", "Enhanced Hold the Line"], EPOCH_109_SKIRMISH_SHOT_MODS);
    assert!(!old.valiant_always);
    assert_eq!(old.morale_bonus, 2, "109: the recorded 3.5-Boost +2");
    assert!(hdf(&["Valiant", "Enhanced Valiant"], PENDING_EPOCH_EDITION_361).valiant_always, "110: Enhanced Valiant (new row)");
}

fn storm_bearer_profile(faction: &str) -> Profile {
    Profile { cost: 0, unit_id: "a".into(), name: "a".into(), quality: 4, defense: 4, tough: 1, wounds_max: vec![1], model_count: 1,
              weapons: vec![], special_rules: vec![], command_picks: Vec::new(), caster_value: 0, base_radius: 0.0,
              base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0, game_system: "gf".into(), faction_folder: faction.into(),
              item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(), aura_picks: Default::default() }
}

/// The morale die's target for a moved "b" (Quality 4, a Valiant +1 stamped, `always` or not), shot at from 12".
fn moved_target(always: bool) -> i64 {
    let epoch = PENDING_EPOCH_EDITION_361;
    let (mut st, _) = storm_line("Storm of Change", "wormhole_daemons_of_change", epoch);
    st.morale_bonus[2] = 1;
    (st.round, st.moved_round[2], st.act_moved_round[2]) = (2, 2, 2);
    let mut b = UnitStatic { name: "b".into(), ..Default::default() };
    (b.ctx.quality, b.ctx.defense, b.ctx.tough, b.ctx.valiant_bonus, b.ctx.valiant_always) = (4, 4, 1, 1, always);
    let statics = vec![UnitStatic { name: "a".into(), ..Default::default() }, UnitStatic { name: "ah".into(), ..Default::default() },
                       b, UnitStatic { name: "bh".into(), ..Default::default() }];
    let (mut tray, mut shot) = (Tray::seeded(3), ShootResult::default());
    tray_morale(&mut st, &statics, 2, false, Seams { rules_epoch: epoch, ..Seams::default() }, &mut tray, &mut shot, Some(12.0), None);
    shot.rolls.iter().find(|r| r.count == 1).map(|r| r.target).unwrap_or(-1)
}

#[test]
fn from_361_an_enhanced_form_keeps_the_plus_one_after_a_move() {
    assert_eq!((moved_target(true), moved_target(false)), (3, 4));
}
