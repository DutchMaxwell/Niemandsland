//! `table_profiles`: the table's weapon profiles (the Godot `weapon_profiles` door). The table's two readings over the
//! core's lists: Imprecise counts from `EPOCH_73_V36`, and identical weapons merge only with the same attacks per copy.
use super::*;
use crate::acts::EPOCH_73_V36;

fn weapon(name: &str, range: f64, attacks: i64, count: i64, rules: &[&str]) -> Weapon {
    Weapon { name: name.to_string(), range, attacks, count, ap: 0, rules: rules.iter().map(|s| (*s).to_string()).collect() }
}

fn shape(list: &[(usize, ShootProfile)]) -> Vec<(usize, String, i64, i64)> {
    list.iter().map(|(i, p)| (*i, p.name.clone(), p.attacks, p.count)).collect()
}

#[test]
fn identical_weapons_merge_only_with_the_same_attacks_per_copy() {
    let ws = [weapon("Bash", 0.0, 2, 1, &[]), weapon("Bash", 0.0, 1, 2, &[]), weapon("Bash", 0.0, 2, 3, &[])];
    let got = table_profiles(&ws, TableList::Melee, EPOCH_73_V36);
    assert_eq!(shape(&got), vec![(0, "Bash".to_string(), 8, 4), (1, "Bash".to_string(), 2, 2)]);
    // The core's own melee list merges all three (its strike reads the bearers elsewhere).
    assert_eq!(melee_profiles_at(&ws, EPOCH_73_V36).len(), 1);
}

#[test]
fn limited_and_takedown_never_merge_and_strafing_never_merges() {
    let lim = weapon("Plasma", 24.0, 1, 1, &["AP(4)", "Limited"]);
    assert_eq!(table_profiles(&[lim.clone(), lim.clone()], TableList::Ranged { dist_in: 0.0 }, EPOCH_73_V36).len(), 2);
    let wing = weapon("Wing", 6.0, 2, 1, &["Strafing"]);
    let straf = table_profiles(&[wing.clone(), wing.clone()], TableList::Strafing, EPOCH_73_V36);
    assert_eq!(shape(&straf), vec![(0, "Wing".to_string(), 2, 1), (1, "Wing".to_string(), 2, 1)]);
    assert!(straf[0].1.strafing);
    assert!(table_profiles(&[wing], TableList::Ranged { dist_in: 0.0 }, EPOCH_73_V36).is_empty());
}

#[test]
fn imprecise_and_the_assault_copy_count_from_the_3_6_epoch() {
    let gun = [weapon("Gun", 24.0, 1, 1, &["Imprecise"])];
    assert!(!table_profiles(&gun, TableList::Ranged { dist_in: 0.0 }, EPOCH_73_V36 - 1)[0].1.imprecise);
    assert!(table_profiles(&gun, TableList::Ranged { dist_in: 0.0 }, EPOCH_73_V36)[0].1.imprecise);
    let ws = [weapon("Pistol", 12.0, 1, 1, &["Assault"]), weapon("Wing", 0.0, 2, 1, &["Crossing Strike"])];
    let old = table_profiles(&ws, TableList::Melee, EPOCH_73_V36 - 1);
    let now = table_profiles(&ws, TableList::Melee, EPOCH_73_V36);
    assert_eq!(shape(&old), vec![(1, "Wing".to_string(), 2, 1)]);
    assert_eq!(shape(&now), vec![(0, "Pistol".to_string(), 1, 1)]);
    assert_eq!((now[0].1.range, now[0].1.printed_range), (0, 12));
}

#[test]
fn reach_and_attacks_gate_the_ranged_list() {
    let ws = [weapon("Gun", 12.0, 1, 1, &[]), weapon("Dud", 24.0, 0, 3, &[]), weapon("Blade", 0.0, 1, 1, &[])];
    assert_eq!(shape(&table_profiles(&ws, TableList::Ranged { dist_in: 12.0 }, EPOCH_73_V36)), vec![(0, "Gun".to_string(), 1, 1)]);
    assert!(table_profiles(&ws, TableList::Ranged { dist_in: 12.5 }, EPOCH_73_V36).is_empty());
}

#[test]
fn the_rule_list_readers() {
    let rules: Vec<String> = ["AP(+2)", "Deadly(3)", "Rending Mark", " Bane "].iter().map(|s| (*s).to_string()).collect();
    assert_eq!((rules_rating(&rules, "AP"), rules_rating(&rules, "Deadly"), rules_rating(&rules, "Blast")), (2, 3, 0));
    assert!(rules_have(&rules, "Bane"));
    assert!(!rules_have(&rules, "Rending"));
}
