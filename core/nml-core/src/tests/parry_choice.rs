//! P1 cases for `parry_choice`: grouping by strike row and unmuted-six flag, silence, ordinal ids, rule-based
//! count validation, ranked-hit recommendation and no legal-answer list.

use super::*;
use crate::combat;
use crate::unit::{Ctx, ShootProfile};

fn ctx() -> Ctx {
    Ctx { defense: 4, tough: 3, ..Default::default() }
}

fn blade(name: &str) -> ShootProfile {
    ShootProfile { name: name.into(), ..Default::default() }
}

fn hit<'a>(striker: &'a Ctx, profile: &'a ShootProfile, six: bool, value: f64) -> Hit<'a> {
    Hit { striker, profile, six, value }
}

/// The reader's Thrust example: equal printed AP, but Thrust is a different row from a plain blade.
#[test]
fn thrust_profile_and_plain_blade_are_separate_groups() {
    let att = ctx();
    let plain = blade("Blade");
    let thrust = ShootProfile { name: "Thrust".into(), thrust: true, ..Default::default() };
    let event = Event::new(&[hit(&att, &plain, false, 0.5), hit(&att, &thrust, false, 0.5)], 1);
    assert_eq!(event.groups.len(), 2);
    assert!(event.ask);
    assert_eq!(event.groups[0].sources, vec!["Blade".to_string()]);
    assert_eq!(event.groups[1].sources, vec!["Thrust".to_string()]);
    assert_eq!((event.groups[0].ap, event.groups[1].ap), (0, 0));
}

/// The reader's Sergeant example: a profile with the Sergeant AP bonus is its own row, with or without attacks.
#[test]
fn sergeant_ap_profile_is_its_own_group() {
    let att = ctx();
    let plain = blade("Blade");
    let both = ShootProfile { name: "Sergeant".into(), sergeant_attacks: 1, sergeant_ap: 1, ..Default::default() };
    let ap_only = ShootProfile { name: "Sergeant AP".into(), sergeant_ap: 1, ..Default::default() };
    for sgt in [&both, &ap_only] {
        let event = Event::new(&[hit(&att, &plain, false, 0.5), hit(&att, sgt, false, 0.5)], 1);
        assert_eq!(event.groups.len(), 2, "a Sergeant profile is not merged with a plain row");
        assert!(event.ask);
    }
}

/// The Growth example: the suggestion cancels the very hit today's sort takes (index 2), not the first hit of
/// its group or the first hit with that expected-loss value.
#[test]
fn growth_example_keeps_the_ranked_cancelled_indices() {
    let def = Ctx { defense: 4, tough: 3, growth_fortify_ap: -1, ..Default::default() };
    let plain = blade("Blade");
    let shred = ShootProfile { name: "Shred".into(), shred: true, ..Default::default() };
    let ap1 = ShootProfile { name: "Heavy Blade".into(), ap: 1, ..Default::default() };
    let hits = [
        hit(&def, &plain, false, combat::hit_ev(&plain, false, &def)),
        hit(&def, &shred, false, combat::hit_ev(&shred, false, &def)),
        hit(&def, &ap1, false, combat::hit_ev(&ap1, false, &def)),
    ];
    let event = Event::new(&hits, 1);
    assert_eq!(event.groups.len(), 3);
    assert_eq!(event.groups.iter().map(|g| g.sources[0].as_str()).collect::<Vec<_>>(), vec!["Blade", "Shred", "Heavy Blade"]);
    assert_eq!(event.recommendation, vec![0, 0, 1], "the AP(1) hit wins; the tied Shred hit is not recommended");
    assert_eq!(event.mask(&event.recommendation), vec![false, false, true], "the suggestion cancels index 2");
    assert_eq!(event.mask(&[1, 0, 0]), vec![true, false, false], "another answer takes the first hit of its group");
    let att = ctx();
    let same = blade("Sword");
    let same_key = Event::new(&[hit(&att, &same, false, 0.25), hit(&att, &same, false, 0.75)], 1);
    assert_eq!(same_key.groups.len(), 1);
    assert_eq!(same_key.mask(&same_key.recommendation), vec![false, true], "same-key hits pick the higher value, second");
    assert_eq!(same_key.mask(&[1]), vec![false, true], "the single valid count keeps the higher value, second");
    let left = blade("Axe");
    let right = ShootProfile { name: "Mace".into(), ap: 1, ..Default::default() };
    let tie = Event::new(&[hit(&att, &left, false, 0.5), hit(&att, &right, false, 0.5)], 1);
    assert_eq!(tie.groups.len(), 2);
    assert_eq!(tie.recommendation, vec![1, 0], "equal values keep the earlier candidate");
    assert_eq!(tie.mask(&tie.recommendation), vec![true, false], "the tie masks the earlier hit");
    assert_eq!(tie.mask(&[0, 1]), vec![false, true], "another answer takes the other group");
}

/// Equal printed profiles of two different strikers stay apart; equal profiles of one striker merge despite names.
#[test]
fn equal_profiles_of_two_strikers_stay_apart() {
    let a = Ctx { quality: 3, ..ctx() };
    let b = Ctx { quality: 4, ..ctx() };
    let p = blade("Blade");
    let apart = Event::new(&[hit(&a, &p, false, 0.5), hit(&b, &p, false, 0.5)], 1);
    assert_eq!(apart.groups.len(), 2, "two strikers with equal profiles are still two rows");
    assert!(apart.ask, "two strikers with the same Blade, one hit each, one blocked are asked");
    let axe = blade("Axe");
    let sword = blade("Sword");
    let merged = Event::new(&[hit(&a, &axe, false, 0.5), hit(&a, &sword, false, 0.5)], 1);
    assert_eq!(merged.groups.len(), 1, "the same striker's profiles equal except the name form one group");
    assert_eq!(merged.groups[0].sources, vec!["Axe".to_string(), "Sword".to_string()]);
    assert_eq!(merged.groups[0].count, 2);
    assert!(!merged.ask);
}

/// The six flag splits a row only when a six does more there, including a granted Rending effect.
#[test]
fn six_flag_splits_a_row_only_when_a_six_does_more() {
    let att = ctx();
    let on6 = ShootProfile { name: "Crack".into(), on6_ap: 1, ..Default::default() };
    let split = Event::new(&[hit(&att, &on6, true, 0.5), hit(&att, &on6, false, 0.5)], 1);
    assert_eq!(split.groups.len(), 2);
    assert!(split.groups[0].on6 && !split.groups[1].on6);
    assert!(split.ask);
    let plain = blade("Blade");
    let same = Event::new(&[hit(&att, &plain, true, 0.5), hit(&att, &plain, false, 0.5)], 1);
    assert_eq!(same.groups.len(), 1, "a plain row keeps sixes and other hits together");
    assert!(!same.groups[0].on6);
    let grant = Ctx { rending_grant: true, ..ctx() };
    let granted = Event::new(&[hit(&grant, &plain, true, 0.5), hit(&grant, &plain, false, 0.5)], 1);
    assert_eq!(granted.groups.len(), 2, "a granted Rending effect splits the six into its own group");
    assert!(granted.groups[0].on6);
    let rending = ShootProfile { name: "Rending".into(), rending: true, ..Default::default() };
    let printed = Event::new(&[hit(&att, &rending, true, 0.5), hit(&att, &rending, false, 0.5)], 1);
    assert_eq!(printed.groups.len(), 2);
}

/// Any printed profile field that differs makes a different row and therefore its own group.
#[test]
fn every_printed_profile_difference_splits_rows() {
    let att = ctx();
    let base = blade("Blade");
    let variants = [
        ShootProfile { ap: 1, ..base.clone() },
        ShootProfile { deadly: 2, ..base.clone() },
        ShootProfile { bypass_regen: true, ..base.clone() },
        ShootProfile { bane: true, ..base.clone() },
        ShootProfile { shred: true, ..base.clone() },
        ShootProfile { rules: vec!["Scourge".into()], ..base.clone() },
        ShootProfile { sergeant_ap: 1, ..base.clone() },
        ShootProfile { bloodthirsty_rule: "Bloodthirsty Fighter".into(), ..base.clone() },
        ShootProfile { takedown: true, ..base.clone() },
        ShootProfile { thrust: true, ..base.clone() },
    ];
    for variant in &variants {
        let event = Event::new(&[hit(&att, &base, false, 0.5), hit(&att, variant, false, 0.5)], 1);
        assert_eq!(event.groups.len(), 2, "profile {:?} must split from the plain row", variant.name);
        assert!(event.ask);
    }
}

/// Partial cancellation across two groups asks; one group, all cancelled, zero and no-group cases stay silent.
#[test]
fn partial_different_rows_ask_and_one_group_all_cancelled_zero_are_silent() {
    let att = ctx();
    let plain = blade("Blade");
    let deadly = ShootProfile { name: "Hammer".into(), deadly: 2, ..Default::default() };
    let (a, b) = (hit(&att, &plain, false, 0.5), hit(&att, &deadly, false, 1.0));
    let event = Event::new(&[a.clone(), b.clone()], 1);
    assert_eq!(event.groups.len(), 2);
    assert!(event.ask);
    assert_eq!(event.recommendation, vec![0, 1]);
    assert_eq!(event.validate("1,0", &[]).unwrap(), vec![1, 0]);
    assert_eq!(event.mask(&[1, 0]), vec![true, false]);
    assert!(!Event::new(&[a.clone(), a.clone()], 1).ask, "one group is silent");
    assert!(!Event::new(&[a.clone(), b.clone()], 2).ask, "all cancelled is silent");
    assert!(!Event::new(&[a.clone(), b.clone()], 0).ask, "no cancellation is silent");
    assert!(!Event::new(&[], 0).ask);
}

/// The validator rejects by rule: wrong group count, overdraw, negative, non-number and wrong total.
#[test]
fn validator_rejects_by_rule_and_auto_keeps_the_recommendation() {
    let att = ctx();
    let plain = blade("Blade");
    let deadly = ShootProfile { name: "Hammer".into(), deadly: 2, ..Default::default() };
    let hits = [
        hit(&att, &plain, false, 0.5),
        hit(&att, &plain, false, 0.5),
        hit(&att, &deadly, false, 1.0),
    ];
    let event = Event::new(&hits, 1);
    let faces = &[];
    assert_eq!(event.groups.iter().map(|g| g.count).collect::<Vec<_>>(), vec![2, 1]);
    assert_eq!(event.recommendation, vec![0, 1]);
    assert!(event.validate("1", faces).unwrap_err().contains("expected 2 group counts"));
    assert!(event.validate("1,0,0", faces).unwrap_err().contains("expected 2 group counts"));
    assert!(event.validate("1,1", faces).unwrap_err().contains("sum to 2"));
    assert!(event.validate("3,0", faces).unwrap_err().contains("outside 0..=2"));
    assert!(event.validate("0,2", faces).unwrap_err().contains("outside 0..=1"));
    assert!(event.validate("-1,2", faces).unwrap_err().contains("outside"));
    assert!(event.validate("x,1", faces).unwrap_err().contains("bad group count"));
    assert_eq!(event.validate("1,0", faces).unwrap(), vec![1, 0]);
    assert_eq!(event.validate("0,1", faces).unwrap(), vec![0, 1]);
    assert_eq!(event.validate("", faces).unwrap(), vec![0, 1]);
    assert_eq!(event.validate("auto", faces).unwrap(), vec![0, 1]);
}

/// A marked answer belongs to its own faces and ordered rows; reorder, striker and Shred differences refuse it.
#[test]
fn a_marked_answer_is_refused_for_another_roll_faces_or_rows() {
    let att = ctx();
    let other_att = Ctx { quality: 4, ..ctx() };
    let plain = blade("Blade");
    let shred = ShootProfile { name: "Shred".into(), shred: true, ..Default::default() };
    let event = Event::new(&[hit(&att, &plain, false, 0.5), hit(&att, &shred, false, 0.5)], 1);
    let marked = format!("1,0@{}", event.question(&[3]).mark);
    assert_eq!(event.validate(&marked, &[3]).unwrap(), vec![1, 0]);
    assert_eq!(event.validate(&marked, &[4]).unwrap_err(), "this answer belongs to another Parry roll");
    let reordered = Event::new(&[hit(&att, &shred, false, 0.5), hit(&att, &plain, false, 0.5)], 1);
    assert_eq!(reordered.validate(&marked, &[3]).unwrap_err(), "this answer belongs to another Parry roll");
    let other_striker = Event::new(&[hit(&other_att, &plain, false, 0.5), hit(&other_att, &shred, false, 0.5)], 1);
    assert_eq!(other_striker.validate(&marked, &[3]).unwrap_err(), "this answer belongs to another Parry roll");
    let no_shred = Event::new(&[hit(&att, &plain, false, 0.5), hit(&att, &plain, false, 0.5)], 1);
    assert_eq!(no_shred.validate(&marked, &[3]).unwrap_err(), "this answer belongs to another Parry roll");
    assert_eq!(event.validate("1,0", &[4]).unwrap(), vec![1, 0]);
    assert_eq!(event.validate("", &[4]).unwrap(), event.recommendation);
    assert_eq!(event.validate("auto", &[4]).unwrap(), event.recommendation);
}

/// The event carries groups, blocked total and recommendation only, never a list of every legal answer.
#[test]
fn core_sends_groups_counts_blocked_total_and_recommendation_without_an_answer_list() {
    let att = ctx();
    let even = ShootProfile { name: "Even".into(), ap: 0, ..Default::default() };
    let odd = ShootProfile { name: "Odd".into(), ap: 1, ..Default::default() };
    let hits = [
        hit(&att, &even, false, 0.5), hit(&att, &even, false, 0.5),
        hit(&att, &odd, false, 2.0 / 3.0), hit(&att, &odd, false, 2.0 / 3.0),
    ];
    let event = Event::new(&hits, 2);
    assert_eq!((event.groups.len(), event.blocked, event.total), (2, 2, 4));
    assert_eq!(event.groups.iter().map(|g| g.count).sum::<i64>(), 4);
    assert_eq!(event.recommendation.len(), event.groups.len());
    assert_eq!(event.recommendation, vec![0, 2]);
    assert!(event.ask);
}

/// Two events of the same pair get distinct ordinal ids in both phases.
#[test]
fn question_ids_carry_phase_and_ordinal() {
    assert_eq!(question_id("a", "b", Phase::Strike, 1), "parry_pick:a:b:melee:strike#1");
    assert_eq!(question_id("a", "b", Phase::Strike, 2), "parry_pick:a:b:melee:strike#2");
    assert_eq!(question_id("a", "b", Phase::Followup, 1), "parry_pick:a:b:melee:followup#1");
    assert_ne!(question_id("a", "b", Phase::Strike, 1), question_id("a", "b", Phase::Strike, 2));
}

/// The pending epoch constant is the agreed 245 and lags live play.
#[test]
#[allow(clippy::assertions_on_constants)] // compile-time epoch constants: the test guards their order
fn pending_epoch_is_245() {
    assert_eq!(crate::acts::PENDING_EPOCH_PARRY_PICK, 245);
    assert!(crate::acts::PENDING_EPOCH_PARRY_PICK > crate::acts::CURRENT_RULES_EPOCH);
}
