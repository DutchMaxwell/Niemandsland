//! MELEE-B1 — two rules whose only test was the deleted table melee.
//!
//! 1. A joined hero's own Impact dice. Rules 3.6, Impact(X): "When charging, before either unit attacks, roll X dice,
//!    unless this unit is Fatigued. For each 2+ the target takes 1 hit." Hero: "when a Hero joins a unit, they count as
//!    part of that unit". Impact is a rule of each model that has it, so a joined hero with Impact rolls its own X dice
//!    with the host's models (the table melee rolled them from rules 3.6 on).
//! 2. Ravage rolls once per round across two melees of the same round, not only inside one.
use super::super::*;
use crate::acts::{EPOCH_115_PLACED_CHARGE, EPOCH_116_HERO_IMPACT};

/// A 2-model Impact(`host_impact`) charger (unit 0) with a joined 1-model Impact(`hero_impact`) hero (unit 2) into a
/// 3-model Tough(9) defender (unit 1). Returns the dice of every Impact roll in tray order.
fn hero_charge(epoch: u32, host_impact: i64, hero_impact: i64) -> Vec<i64> {
    hero_charge_of(epoch, host_impact, (hero_impact, 0), true)
}

/// The same charge with the hero's (Impact, Heavy Impact) ratings and whether the hero still lives.
fn hero_charge_of(epoch: u32, host_impact: i64, hero: (i64, i64), hero_alive: bool) -> Vec<i64> {
    let profile: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"u"}"#).unwrap();
    let unit = |name: &str, models: i64, impact: i64, tough: i64| UnitStatic {
        ctx: Ctx { quality: 4, defense: 4, tough, models, impact, ..Default::default() },
        name: name.into(),
        melee: vec![ShootProfile { name: "Blade".into(), attacks: 1, count: 1, range: 0, ..Default::default() }],
        model_count: models,
        wounds_max: vec![tough; models as usize],
        ..Default::default()
    };
    let mut statics = vec![unit("Charger", 2, host_impact, 1), unit("Defender", 3, 0, 9), unit("Hero", 1, hero.0, 3)];
    statics[2].ctx.heavy_impact = hero.1;
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: vec!["a".into(), "b".into(), "ah".into()], index: HashMap::new(), profile: vec![0, 1, 2] });
    st.profiles = Rc::new(Profiles { list: vec![profile.clone(), profile.clone(), profile], index: HashMap::new() });
    st.player = vec![0, 1, 0];
    st.alive = vec![2, 3, i64::from(hero_alive)];
    st.attached = Rc::new(vec![vec![2], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, Some(0)]);
    st.positions[0] = vec![[IN2M, 0.0, 0.0], [2.0 * IN2M, 0.0, 0.0]];
    (st.wounds[0], Rc::make_mut(&mut st.radii)[0]) = (vec![1; 2], vec![IN2M; 2]);
    (st.positions[1], st.wounds[1], Rc::make_mut(&mut st.radii)[1]) = (vec![[0.0, 0.0, 0.0]; 3], vec![9; 3], vec![IN2M; 3]);
    (st.positions[2], st.wounds[2], Rc::make_mut(&mut st.radii)[2]) = (vec![[IN2M, 0.0, 0.0]], vec![if hero_alive { 3 } else { 0 }], vec![IN2M]);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Default::default() };
    let (mut tray, mut shot) = (Tray::seeded(27), ShootResult::default());
    tray_charge(&statics, &mut st, 0, 1, seams, &mut tray, &mut shot, 0.0, Cover::Recorded(None));
    shot.rolls.iter().filter(|r| r.kind == "attack" && r.target == 2).map(|r| r.count).collect()
}

#[test]
fn a_joined_heros_impact_dice_are_rolled_with_the_hosts_from_epoch_116() {
    assert_eq!(hero_charge(EPOCH_116_HERO_IMPACT, 2, 3), [7], "2 models x Impact(2) + the hero's Impact(3), one pool");
}

#[test]
fn a_joined_hero_rolls_its_impact_when_the_host_has_none_from_epoch_116() {
    assert_eq!(hero_charge(EPOCH_116_HERO_IMPACT, 0, 3), [3], "the hero's own Impact(3)");
}

#[test]
fn a_plain_joined_hero_adds_no_impact_die() {
    assert_eq!(hero_charge(EPOCH_116_HERO_IMPACT, 2, 0), [4], "2 models x Impact(2), nothing from the hero");
}

/// A joined hero that has fallen is no model of the unit any more: its Impact dice are not rolled.
#[test]
fn a_dead_joined_heros_impact_dice_are_not_rolled() {
    assert_eq!(hero_charge_of(EPOCH_116_HERO_IMPACT, 2, (3, 0), false), [4], "2 models x Impact(2), nothing from the dead hero");
    assert_eq!(hero_charge_of(EPOCH_116_HERO_IMPACT, 2, (0, 3), false), [4], "nor its Heavy Impact(3)");
}

/// The hero's Heavy Impact dice go to the heavy pool, rolled after the plain one; below the epoch they are not rolled.
#[test]
fn a_joined_heros_heavy_impact_dice_are_rolled_from_epoch_116() {
    assert_eq!(hero_charge_of(EPOCH_116_HERO_IMPACT, 2, (0, 3), true), [4, 3], "the host's 4 plain dice, then the hero's 3 heavy dice");
    assert_eq!(hero_charge_of(EPOCH_115_PLACED_CHARGE, 2, (0, 3), true), [4], "the 115 leg: the host's dice only");
}

/// ADR 0002, the old leg: a record stamped 115 or below replays with the host's dice only.
#[test]
fn only_the_host_rolls_impact_at_epoch_115() {
    assert_eq!(hero_charge(EPOCH_115_PLACED_CHARGE, 2, 3), [4], "the hero's Impact(3) is not rolled below the epoch");
    assert!(hero_charge(EPOCH_115_PLACED_CHARGE, 0, 3).is_empty(), "a host without Impact rolls nothing below the epoch");
}

/// Two chargers (units 0 and 2) hit the same 3-model Ravage(2) defender (unit 1) in ONE round: its strike-back rolls
/// its 6 Ravage dice in the first melee only.
#[test]
fn ravage_rolls_once_per_round_across_two_melees() {
    let profile: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"u"}"#).unwrap();
    let charger = |name: &str| UnitStatic { ctx: Ctx { quality: 4, defense: 6, tough: 1, models: 12, ..Default::default() },
        name: name.into(), model_count: 12, wounds_max: vec![1; 12], ..Default::default() };
    let statics = vec![charger("First"),
        UnitStatic { ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 3, ravage: 2, ..Default::default() }, name: "Ravager".into(),
            melee: vec![ShootProfile { name: "Claws".into(), attacks: 1, count: 1, range: 0, ..Default::default() }],
            model_count: 3, wounds_max: vec![1; 3], ..Default::default() },
        charger("Second")];
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: vec!["a".into(), "b".into(), "c".into()], index: HashMap::new(), profile: vec![0, 1, 2] });
    st.profiles = Rc::new(Profiles { list: vec![profile.clone(), profile.clone(), profile], index: HashMap::new() });
    st.player = vec![0, 1, 0];
    st.alive = vec![12, 3, 12];
    st.shaken = vec![false; 3];
    st.fatigued = vec![false; 3];
    st.attached = Rc::new(vec![vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None]);
    for i in [0, 2] {
        st.positions[i] = vec![[IN2M, 0.0, 0.0]; 12];
        st.wounds[i] = vec![1; 12];
        Rc::make_mut(&mut st.radii)[i] = vec![IN2M; 12];
    }
    (st.positions[1], st.wounds[1], Rc::make_mut(&mut st.radii)[1]) = (vec![[0.0, 0.0, 0.0]; 3], vec![1; 3], vec![IN2M; 3]);
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Default::default() };
    let mut tray = Tray::seeded(27);
    let pools = |shot: &ShootResult| shot.rolls.iter().filter(|r| r.owner == "Ravager" && r.target == RAVAGE_WOUND_TARGET && r.count == 6).count();
    let mut first = ShootResult::default();
    tray_charge(&statics, &mut st, 0, 1, seams, &mut tray, &mut first, 0.0, Cover::Recorded(None));
    assert_eq!(pools(&first), 1, "the first melee of the round rolls Ravage");
    assert_eq!(st.alive[1], 3, "fixture: the weaponless charger leaves the Ravager whole");
    let mut second = ShootResult::default();
    tray_charge(&statics, &mut st, 2, 1, seams, &mut tray, &mut second, 0.0, Cover::Recorded(None));
    assert_eq!(pools(&second), 0, "the second melee of the same round rolls no Ravage: {:?}", second.log);
}
