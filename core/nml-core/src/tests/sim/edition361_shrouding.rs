//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): Ranged / Melee Shrouding, Shrouded, Shadowborn, Darkborn and Wild Veil hold
//! only while the unit has not activated and moved this round (3.6.0: always); their Enhanced forms read "always -4"/-2""
//! (3.6.0: -8"/-4"). RED: the `unmoved` rows removed -> the 110 flags read false; the gate ignoring the flag -> a moved
//! unit keeps its charge cut.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};

fn unit(rules: &[&str], faction: &str, epoch: u32) -> UnitStatic {
    let mut u = storm_bearer(rules[0], faction, epoch);
    if rules.len() > 1 {
        let p = Profile { special_rules: rules.iter().map(|r| r.to_string()).collect(), ..storm_profile(faction) };
        u = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, epoch);
    }
    u
}

fn storm_profile(faction: &str) -> Profile {
    Profile { cost: 0, unit_id: "a".into(), name: "a".into(), quality: 4, defense: 4, tough: 1, wounds_max: vec![1], model_count: 1,
              weapons: vec![], special_rules: vec![], command_picks: Vec::new(), caster_value: 0, base_radius: 0.0,
              base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0, game_system: "gf".into(), faction_folder: faction.into(),
              item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(), aura_picks: Default::default() }
}

#[test]
fn from_361_shrouding_needs_the_unit_unmoved_and_enhanced_is_always_four() {
    for (rule, fac) in [("Ranged Shrouding", "custodian_brothers"), ("Shrouded", "dark_brothers"), ("Darkborn", "dark_brothers"),
                        ("Shadowborn", "voidspace_stalkers")] {
        let new = unit(&[rule], fac, PENDING_EPOCH_EDITION_361);
        assert!(new.ctx.ranged_shrouding && new.ctx.ranged_shroud_unmoved, "{fac} {rule} at 110");
        assert!(!unit(&[rule], fac, EPOCH_109_SKIRMISH_SHOT_MODS).ctx.ranged_shroud_unmoved, "{fac} {rule} at 109");
    }
    assert!(unit(&["Melee Shrouding"], "battle_brothers", PENDING_EPOCH_EDITION_361).melee_shroud_unmoved, "Melee Shrouding at 110");
    let enh = unit(&["Shadowborn", "Enhanced Shadowborn"], "voidspace_stalkers", PENDING_EPOCH_EDITION_361);
    assert!(enh.ctx.ranged_shrouding && !enh.ctx.ranged_shroud_unmoved && !enh.melee_shroud_unmoved, "Enhanced: always");
    let pens = |u: &UnitStatic| u.ctx.ranged_shroud_penalty_in;
    assert_eq!(pens(&enh), 4.0, "Enhanced Shadowborn: -4\" at 110");
    let old = unit(&["Enhanced Shadowborn", "Shadowborn"], "voidspace_stalkers", EPOCH_109_SKIRMISH_SHOT_MODS);
    assert_eq!(pens(&old), 8.0, "Enhanced Shadowborn: -8\" at 109");
}

#[test]
fn from_361_a_moved_unit_loses_its_charge_cut() {
    let mut st = four_unit_line();
    st.shroud = vec![None, None, Some([2.0, 6.0]), None];
    st.round = 2;
    let pi = st.roster.profile[2];
    let mut statics = vec![UnitStatic::default(); st.roster.profile.iter().copied().max().unwrap_or(0) + 1];
    statics[pi].melee_shroud_unmoved = true;
    (st.moved_round[2], st.act_moved_round[2]) = (1, 1);
    assert_eq!(crate::gate::melee_shroud_charge_in(12.0, &st, &statics, 2), 10.0, "unmoved: -2\"");
    (st.moved_round[2], st.act_moved_round[2]) = (2, 2);
    assert_eq!(crate::gate::melee_shroud_charge_in(12.0, &st, &statics, 2), 12.0, "moved this round: no cut");
    statics[pi].melee_shroud_unmoved = false;
    assert_eq!(crate::gate::melee_shroud_charge_in(12.0, &st, &statics, 2), 10.0, "109 / Enhanced: always");
}

#[test]
fn from_361_a_moved_unit_loses_its_ranged_shrouding_at_the_shot() {
    let mut st = four_unit_line();
    st.round = 2;
    let pi = st.roster.profile[2];
    let mut statics = vec![UnitStatic::default(); st.roster.profile.iter().copied().max().unwrap_or(0) + 1];
    (statics[pi].ctx.ranged_shrouding, statics[pi].ctx.ranged_shroud_unmoved) = (true, true);
    let at = |st: &State| ctx_live(statics[pi].ctx, &statics, st, 2, false, PENDING_EPOCH_EDITION_361).ranged_shrouding;
    (st.moved_round[2], st.act_moved_round[2]) = (1, 1);
    assert!(at(&st), "unmoved: shrouded");
    (st.moved_round[2], st.act_moved_round[2]) = (2, 2);
    assert!(!at(&st), "moved this round: not shrouded");
}
