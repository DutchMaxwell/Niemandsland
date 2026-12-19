//! A charge or a volley NAMED at a joined Hero engages its host's unit (`EPOCH_181_JOINED_HERO_TARGET_HOST`, acceptance
//! defect nml-6bqq). Books: GF / AoF Advanced Rulebook v3.6.0 p.14 (Hero: a joined Hero is part of the unit) and p.15
//! (Tough: Heroes are assigned wounds last). The table names the Hero's own key when the AI picks it
//! (`core_activation.gd` charge and shot intents) and never stamps the `hero_last` header knob, so below 181 the Hero
//! fought and took every hit alone while its unit stood untouched.
//!
//! Fixture: attacker `a` (player 1) against host `b` (five 1-wound models) with its joined Hero `bh` (Tough(3)). The
//! seams are the table's step path: `hero_attach` forced on, `hero_last` left at the header's default (off).
use super::*;
use crate::acts::{EPOCH_180_TAKEDOWN_HERO, EPOCH_181_JOINED_HERO_TARGET_HOST};
use crate::io::{Action, Seams};
use crate::terrain::Terrain;
use crate::unit::UnitStatic;

/// `a` at the origin; the host `b` and its Hero `bh` `gap` inches away along x.
fn line(gap: f64) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let p = st.profiles.list[0].clone();
    st.profiles = Rc::new(Profiles { list: vec![p; 4], index: HashMap::new() });
    let r = &*st.roster;
    st.roster = Rc::new(Roster {
        keys: r.keys.clone(),
        index: r.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
        profile: vec![0, 1, 2, 3],
    });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = vec![vec![at(0.0, 0.0)], vec![], (0..5).map(|k| at(gap, k as f64 * 1.1)).collect(), vec![at(gap, -1.1)]];
    st.radii = Rc::new(vec![vec![0.5 * IN2M], vec![], vec![0.5 * IN2M; 5], vec![0.5 * IN2M]]);
    st.wounds = vec![vec![1], vec![], vec![1; 5], vec![3]];
    st.alive = vec![1, 0, 5, 1];
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    let mut a = UnitStatic { name: "a".into(), quality: 2, model_count: 1, wounds_max: vec![1], ..Default::default() };
    a.ctx = Ctx { quality: 2, defense: 4, tough: 1, models: 1, ..Default::default() };
    a.melee = vec![ShootProfile { name: "Blade".into(), attacks: 3, count: 1, range: 0, ..Default::default() }];
    a.shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 3, count: 1, range: 24, ..Default::default() }];
    let mut b = UnitStatic { name: "b".into(), quality: 5, model_count: 5, wounds_max: vec![1; 5], ..Default::default() };
    b.ctx = Ctx { quality: 5, defense: 6, tough: 1, models: 5, ..Default::default() };
    let mut bh = UnitStatic { name: "bh".into(), quality: 5, model_count: 1, wounds_max: vec![3], ..Default::default() };
    bh.ctx = Ctx { quality: 5, defense: 6, tough: 3, models: 1, ..Default::default() };
    (st, vec![a, UnitStatic { name: "ah".into(), ..Default::default() }, b, bh])
}

fn seams(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, hero_attach: true, ..Seams::default() }
}

fn run(st: &State, statics: &[UnitStatic], action: &Action, rules_epoch: u32) -> (State, Vec<String>) {
    let (next, shot) = resolve_stochastic_tray_on_board(
        statics, st, action, &Terrain::default(), seams(rules_epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(7),
    )
    .unwrap();
    (next, shot.log)
}

fn charge_at_hero() -> Action {
    Action { kind: CHARGE, unit: "a".into(), dest: Some([1.5 * IN2M, 0.0, 0.0]), shoot: None, charge: Some("bh".into()),
        patient: false, split: None, traced: None, teleport: None }
}

fn volley_at_hero() -> Action {
    Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("bh".into()), charge: None, patient: false, split: None,
        traced: None, teleport: None }
}

const LINE: &str = "Hero: bh is part of b";

/// RED on 180 behaviour: the charge named at the Hero fights the Hero alone. From 181 it fights the unit: the host's
/// models take the wounds, the Hero (wounds last) keeps all three, and the log names the Hero rule.
#[test]
fn a_charge_named_at_a_joined_hero_engages_its_host_from_epoch_181() {
    let (st, statics) = line(2.5);
    let action = charge_at_hero();
    let leg = run(&st, &statics, &action, EPOCH_181_JOINED_HERO_TARGET_HOST);
    let next = &leg.0;
    let log = &leg.1;
    assert!(next.alive[2] < 5, "the host took no wound: {log:?}");
    assert_eq!((next.alive[3], next.wounds[3].clone()), (1, vec![3]), "the Hero was hit before its unit: {log:?}");
    assert!(log.iter().any(|l| l.starts_with(LINE) && l.contains("the charge from a")), "no Hero line: {log:?}");
}

/// The recorded leg: at 180 the same charge still fights the Hero alone, and logs no Hero line.
#[test]
fn a_charge_named_at_a_joined_hero_stays_on_the_hero_at_epoch_180() {
    let (st, statics) = line(2.5);
    let action = charge_at_hero();
    let leg = run(&st, &statics, &action, EPOCH_180_TAKEDOWN_HERO);
    let next = &leg.0;
    let log = &leg.1;
    assert_eq!(next.alive[2], 5, "at 180 the host is untouched, as recorded: {log:?}");
    assert!(next.alive[3] == 0 || next.wounds[3].iter().sum::<i64>() < 3, "at 180 the Hero takes the hits: {log:?}");
    assert!(!log.iter().any(|l| l.starts_with(LINE)), "a 181 line leaked into 180: {log:?}");
}

/// The shot path, checked rather than inferred: a volley named at the Hero hits the unit from 181.
#[test]
fn a_volley_named_at_a_joined_hero_hits_its_host_from_epoch_181() {
    let (st, statics) = line(6.0);
    let action = volley_at_hero();
    let leg = run(&st, &statics, &action, EPOCH_181_JOINED_HERO_TARGET_HOST);
    let next = &leg.0;
    let log = &leg.1;
    assert!(next.alive[2] < 5, "the host took no wound: {log:?}");
    assert_eq!((next.alive[3], next.wounds[3].clone()), (1, vec![3]), "the Hero was shot before its unit: {log:?}");
    assert!(log.iter().any(|l| l.starts_with(LINE) && l.contains("the volley from a")), "no Hero line: {log:?}");
}

/// The recorded leg of the volley: at 180 the Hero is shot alone.
#[test]
fn a_volley_named_at_a_joined_hero_stays_on_the_hero_at_epoch_180() {
    let (st, statics) = line(6.0);
    let action = volley_at_hero();
    let leg = run(&st, &statics, &action, EPOCH_180_TAKEDOWN_HERO);
    let next = &leg.0;
    let log = &leg.1;
    assert_eq!(next.alive[2], 5, "at 180 the host is untouched, as recorded: {log:?}");
    assert!(next.alive[3] == 0 || next.wounds[3].iter().sum::<i64>() < 3, "at 180 the Hero takes the hits: {log:?}");
    assert!(!log.iter().any(|l| l.starts_with(LINE)), "a 181 line leaked into 180: {log:?}");
}

/// Unchanged at 181: a charge named at the HOST, and a Hero whose host has no models left (it is the unit then).
#[test]
fn the_host_and_a_lone_hero_are_targeted_as_before_at_epoch_181() {
    let (st, statics) = line(2.5);
    let at_host = Action { charge: Some("b".into()), ..charge_at_hero() };
    let leg = run(&st, &statics, &at_host, EPOCH_181_JOINED_HERO_TARGET_HOST);
    let log = &leg.1;
    assert!(!log.iter().any(|l| l.starts_with(LINE)), "a charge at the host is no redirect: {log:?}");
    let mut lone = st.clone();
    (lone.alive[2], lone.wounds[2], lone.positions[2]) = (0, vec![], vec![]);
    Rc::make_mut(&mut lone.radii)[2] = vec![];
    let action = volley_at_hero();
    let leg = run(&lone, &statics, &action, EPOCH_181_JOINED_HERO_TARGET_HOST);
    let next = &leg.0;
    let log = &leg.1;
    assert!(next.alive[3] == 0 || next.wounds[3].iter().sum::<i64>() < 3, "a lone Hero is shot as itself: {log:?}");
    assert!(!log.iter().any(|l| l.starts_with(LINE)), "a lone Hero is no redirect: {log:?}");
}
