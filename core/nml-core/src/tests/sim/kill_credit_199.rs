use super::*;

use crate::acts::EPOCH_199_MARK_GRANTS;
use crate::rules::Spell;
use crate::state::{Profiles, Roster};

pub(super) fn two_unit_state() -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    p.name = "Killer".into();
    let mut victim = p.clone();
    victim.name = "Victim".into();
    victim.defense = 4;
    victim.tough = 1;
    victim.model_count = 1;
    victim.wounds_max = vec![1];
    st.profiles = Rc::new(Profiles { list: vec![p, victim], index: HashMap::new() });
    st.roster = Rc::new(Roster {
        keys: vec!["killer".into(), "victim".into()],
        index: [("killer".to_string(), 0), ("victim".to_string(), 1)].into_iter().collect(),
        profile: vec![0, 1],
    });
    st.player = vec![0, 1];
    st.alive = vec![1, 1];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions = vec![vec![[0.0, 0.0, 0.0]], vec![[8.0 * IN2M, 0.0, 0.0]]];
    st.wounds = vec![vec![1], vec![1]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    st.kits = vec![Rc::new(vec![]), Rc::new(vec![])];
    let killer = UnitStatic {
        name: "Killer".into(),
        model_count: 1,
        wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    let victim = UnitStatic {
        name: "Victim".into(),
        model_count: 1,
        wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    (st, vec![killer, victim])
}

fn armed(mut statics: Vec<UnitStatic>) -> Vec<UnitStatic> {
    statics[0].growth = vec![GrowthRule {
        name: "Piercing Frenzy".into(),
        on_kill: true,
        max_markers: 2,
        ap_per_marker: 1,
        ..Default::default()
    }];
    statics[1].vengeance_active = true;
    statics[1].model_count = 1;
    statics
}

fn assert_credit_models(st: &State, tray: &Tray, shot: &ShootResult, label: &str, models: i64) {
    assert_eq!(st.growth_markers[0], 1, "{label}: one Frenzy marker for one kill");
    assert_eq!(st.vengeance_markers[0], models, "{label}: one Vengeance marker per killed model");
    let lines = tray.all_lines();
    let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
    assert_eq!(
        said.iter().filter(|l| l.contains("Piercing Frenzy") && l.contains("gains a marker for the kill (1/2)")).count(),
        1,
        "{label}: one Frenzy kill line, got {said:?}"
    );
    assert_eq!(
        shot.log.iter().filter(|l| l.contains(&format!("Vengeance: Victim falls — {models} marker(s) on Killer"))).count(),
        1,
        "{label}: one Vengeance line, got {:?}", shot.log
    );
}

fn assert_credit(st: &State, tray: &Tray, shot: &ShootResult, label: &str) {
    assert_credit_models(st, tray, shot, label, 1);
}

fn assert_no_credit(st: &State, tray: &Tray, shot: &ShootResult, label: &str) {
    assert_eq!(st.growth_markers[0], 0, "{label}: below 199 no Frenzy marker");
    assert_eq!(st.vengeance_markers[0], 0, "{label}: below 199 no Vengeance marker");
    assert!(tray.all_lines().iter().all(|l| !l.text.contains("Piercing Frenzy")), "{label}: no Frenzy line");
    assert!(shot.log.iter().all(|l| !l.contains("Vengeance")), "{label}: no Vengeance line");
}

fn spell_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let statics = armed(statics);
    let spell = Spell {
        name: "Test Spell".into(),
        status: "modeled".into(),
        threshold: 1,
        range_in: 18.0,
        target_count: 1,
        effect_kind: "damage".into(),
        effect_hits: 1,
        ..Default::default()
    };
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![1]]);
    let mut shot = ShootResult::default();
    tray_spell_damage(&statics, &mut st, 0, 0, 0, 1, 0, &spell, Some(1), Cover::Recorded(None), seams, &mut tray, &mut shot);
    (st, statics, tray, shot)
}

#[test]
fn a_damage_spell_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = spell_kill(EPOCH_199_MARK_GRANTS);
    assert_credit(&st, &tray, &shot, "spell 199");
    let (old, _, tray, shot) = spell_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_no_credit(&old, &tray, &shot, "spell 198");
}

fn blast_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].shoot = vec![ShootProfile {
        name: "Mortar".into(),
        attacks: 1,
        count: 1,
        range: 24,
        blast: 3,
        ..Default::default()
    }];
    let parts = vec![(0usize, Scratch::default(), Ctx { quality: 4, ..Default::default() })];
    let spill = [crate::dice::BlastSpill { shooter: 0, profile: 0, hits: vec![1] }];
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![1]]);
    let mut shot = ShootResult::default();
    land_blast_spill(&statics, &mut st, 0, &parts, &spill, &[1], (12.0, 12.0), false, 0, seams, &mut tray, &mut shot);
    (st, statics, tray, shot)
}

#[test]
fn a_blast_spill_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = blast_kill(EPOCH_199_MARK_GRANTS);
    assert_credit(&st, &tray, &shot, "blast 199");
    let (old, _, tray, shot) = blast_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_no_credit(&old, &tray, &shot, "blast 198");
}

fn crossing_attack_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (before, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].crossing_attack = Some(crate::unit::CrossingAttackSpec { dice: 2, wound_target: 6 });
    statics[1].crossing_attack = None;
    let mut after = before.clone();
    after.positions[0] = vec![[12.0 * IN2M, 0.0, 0.0]];
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6, 6]]);
    let mut shot = ShootResult::default();
    tray_crossing_attack(&statics, &before, &mut after, 0, seams, &mut tray, &mut shot);
    (after, statics, tray, shot)
}

#[test]
fn a_crossing_attack_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = crossing_attack_kill(EPOCH_199_MARK_GRANTS);
    assert_credit(&st, &tray, &shot, "crossing attack 199");
    let (old, _, tray, shot) = crossing_attack_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_no_credit(&old, &tray, &shot, "crossing attack 198");
}

fn crossing_strike_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].strafe_shoot = vec![ShootProfile {
        name: "Twin Autocannon".into(),
        attacks: 20,
        count: 1,
        range: 24,
        ..Default::default()
    }];
    st.positions[1] = vec![[5.0 * IN2M, 0.0, 0.0]];
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6; 20], vec![1; 20]]);
    let mut rng = GodotRng::new(0);
    let mut action = advance_to(12.0);
    action.unit = "killer".into();
    let (next, shot) = resolve_stochastic_tray_on_board(
        &statics, &st, &action, &crate::terrain::Terrain::default(),
        seams, &mut rng, &mut tray,
    ).unwrap();
    (next, statics, tray, shot)
}

#[test]
fn a_crossing_strike_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = crossing_strike_kill(EPOCH_199_MARK_GRANTS);
    assert_eq!(st.alive[1], 0, "fixture: Crossing Strike kills the victim");
    assert_credit(&st, &tray, &shot, "crossing strike 199");
    let (old, _, tray, shot) = crossing_strike_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_eq!(old.alive[1], 0, "fixture: Crossing Strike kills the victim below 199 too");
    assert_no_credit(&old, &tray, &shot, "crossing strike 198");
}

fn surprise_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec {
        dice: 20, range_in: 18.0, trigger: 2, ap: 1, needs_los: false,
    });
    let mut next = st.clone();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6; 20], vec![1; 20]]);
    let mut shot = ShootResult::default();
    tray_surprise_attack(&statics, &st, &mut next, 0, seams, &mut tray, &mut shot, None);
    (next, statics, tray, shot)
}

#[test]
fn a_surprise_attack_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = surprise_kill(EPOCH_199_MARK_GRANTS);
    assert_eq!(st.alive[1], 0, "fixture: Surprise Attack kills the victim");
    assert_credit(&st, &tray, &shot, "surprise 199");
    let (old, _, tray, shot) = surprise_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_eq!(old.alive[1], 0, "fixture: Surprise Attack kills the victim below 199 too");
    assert_no_credit(&old, &tray, &shot, "surprise 198");
}

fn retreating_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
        name: "Retreating Strike".into(), rating: 20, trigger: "post_melee_move".into(),
    }];
    st.positions[1] = vec![[2.0 * IN2M, 0.0, 0.0]];
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6; 20]]);
    let mut shot = ShootResult::default();
    tray_retreating_strike(&statics, &mut st, 0, seams, &mut tray, &mut shot);
    (st, statics, tray, shot)
}

#[test]
fn a_retreating_strike_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = retreating_kill(EPOCH_199_MARK_GRANTS);
    assert_eq!(st.alive[1], 0, "fixture: Retreating Strike kills the victim");
    assert_credit(&st, &tray, &shot, "retreating 199");
    let (old, _, tray, shot) = retreating_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_eq!(old.alive[1], 0, "fixture: Retreating Strike kills the victim below 199 too");
    assert_no_credit(&old, &tray, &shot, "retreating 198");
}

fn breath_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].breath_attack_active = true;
    st.positions[1] = vec![[4.0 * IN2M, 0.0, 0.0]];
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![2], vec![1]]);
    let mut shot = ShootResult::default();
    tray_breath_attack(&statics, &mut st, 0, seams, &mut tray, &mut shot, None);
    (st, statics, tray, shot)
}

#[test]
fn a_breath_attack_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = breath_kill(EPOCH_199_MARK_GRANTS);
    assert_eq!(st.alive[1], 0, "fixture: Breath Attack kills the victim");
    assert_credit(&st, &tray, &shot, "breath 199");
    let (old, _, tray, shot) = breath_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_eq!(old.alive[1], 0, "fixture: Breath Attack kills the victim below 199 too");
    assert_no_credit(&old, &tray, &shot, "breath 198");
}

fn storm_kill(epoch: u32) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[0].storm = vec![crate::unit::StormSpec {
        name: "Storm of War".into(),
        dice: 1,
        trigger: 2,
        range_in: 12.0,
        hits: 1,
        facet: crate::unit::StormFacet::Ap1,
    }];
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![2], vec![1]]);
    let mut shot = ShootResult::default();
    tray_storm_attack(&statics, &mut st, 0, seams, &mut tray, &mut shot, Cover::Recorded(None));
    (st, statics, tray, shot)
}

#[test]
fn a_storm_attack_kill_credits_frenzy_and_vengeance_only_from_199() {
    let (st, _, tray, shot) = storm_kill(EPOCH_199_MARK_GRANTS);
    assert_eq!(st.alive[1], 0, "fixture: Storm Attack kills the victim");
    assert_credit(&st, &tray, &shot, "storm 199");
    let (old, _, tray, shot) = storm_kill(EPOCH_199_MARK_GRANTS - 1);
    assert_eq!(old.alive[1], 0, "fixture: Storm Attack kills the victim below 199 too");
    assert_no_credit(&old, &tray, &shot, "storm 198");
}

fn detonator_state(with_hero: bool) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    p.name = "Killer".into();
    let mut victim = p.clone();
    victim.name = "Victim".into();
    victim.defense = 4;
    victim.tough = 1;
    victim.model_count = 1;
    victim.wounds_max = vec![1];
    let mut hero_p = p.clone();
    hero_p.name = "Hero".into();
    st.profiles = Rc::new(Profiles { list: vec![p, victim, hero_p], index: HashMap::new() });
    st.roster = Rc::new(Roster {
        keys: vec!["killer".into(), "killer_hero".into(), "victim".into(), "unused".into()],
        index: [("killer", 0), ("killer_hero", 1), ("victim", 2), ("unused", 3)]
            .into_iter().map(|(k, i)| (k.to_string(), i)).collect(),
        profile: vec![0, 2, 1, 1],
    });
    st.player = vec![0, 0, 1, 1];
    st.alive = vec![1, if with_hero { 1 } else { 0 }, 1, 0];
    st.attached = Rc::new(vec![if with_hero { vec![1] } else { vec![] }, vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, if with_hero { Some(0) } else { None }, None, None]);
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        if with_hero { vec![[0.4 * IN2M, 0.0, 0.0]] } else { vec![] },
        vec![[2.5 * IN2M, 0.0, 0.0]],
        vec![],
    ];
    st.radii = Rc::new(vec![
        vec![IN2M],
        if with_hero { vec![IN2M] } else { vec![] },
        vec![IN2M],
        vec![],
    ]);
    st.wounds = vec![
        vec![1],
        if with_hero { vec![1] } else { vec![] },
        vec![1],
        vec![],
    ];
    let mut killer = UnitStatic {
        name: "Killer".into(), model_count: 1, wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    killer.growth = vec![GrowthRule {
        name: "Piercing Frenzy".into(), on_kill: true, max_markers: 2, ap_per_marker: 1, ..Default::default()
    }];
    killer.ctx.self_destruct_rating = 1;
    let hero = UnitStatic {
        name: "Killer Hero".into(), model_count: 1, wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    let victim = UnitStatic {
        name: "Victim".into(), model_count: 1, wounds_max: vec![1], vengeance_active: true,
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    (st, vec![killer, victim, hero])
}

fn detonation(epoch: u32, with_hero: bool) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = detonator_state(with_hero);
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![1]]);
    let mut shot = ShootResult::default();
    self_destruct_post_melee(&statics, &mut st, 0, 2, seams, &mut tray, &mut shot);
    (st, statics, tray, shot)
}

#[test]
fn a_self_destruct_detonation_credits_its_unit_only_while_it_has_a_living_model_from_199() {
    let (st, _, tray, shot) = detonation(EPOCH_199_MARK_GRANTS, true);
    assert_eq!((st.alive[0], st.alive[2]), (0, 0), "fixture: host detonates and the enemy falls");
    assert_credit(&st, &tray, &shot, "self-destruct with hero 199");
    let (no_hero, _, tray, shot) = detonation(EPOCH_199_MARK_GRANTS, false);
    assert_eq!((no_hero.alive[0], no_hero.alive[2]), (0, 0), "fixture: host detonates and the enemy falls without a hero");
    assert_no_credit(&no_hero, &tray, &shot, "self-destruct without hero 199");
    let (old, _, tray, shot) = detonation(EPOCH_199_MARK_GRANTS - 1, true);
    assert_no_credit(&old, &tray, &shot, "self-destruct with hero 198");
}

fn charge_action(unit: &str, target: &str) -> Action {
    Action {
        kind: CHARGE, unit: unit.into(), dest: Some([2.0 * IN2M, 0.0, 0.0]), shoot: None,
        charge: Some(target.into()), patient: false, split: None, traced: None, teleport: None,
    }
}

fn run_charge(
    statics: &[UnitStatic], st: &State, epoch: u32, faces: Vec<Vec<u8>>,
) -> (State, Tray, ShootResult) {
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
    let mut tray = Tray::supplied(faces);
    let mut rng = GodotRng::new(0);
    let (next, shot) = resolve_stochastic_tray_on_board(
        statics, st, &charge_action("killer", "victim"), &crate::terrain::Terrain::default(),
        seams, &mut rng, &mut tray,
    ).unwrap();
    (next, tray, shot)
}

fn self_destruct_melee(epoch: u32, with_hero: bool) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (st, statics) = detonator_state(with_hero);
    let (next, tray, shot) = run_charge(&statics, &st, epoch, vec![vec![1]]);
    (next, statics, tray, shot)
}

#[test]
fn self_destruct_credit_is_given_once_through_the_melee_from_199() {
    let (st, _, tray, shot) = self_destruct_melee(EPOCH_199_MARK_GRANTS, true);
    assert_eq!((st.alive[0], st.alive[2]), (0, 0), "fixture: host detonates and the enemy falls");
    assert_credit(&st, &tray, &shot, "self-destruct melee 199");
    let (old, _, tray, shot) = self_destruct_melee(EPOCH_199_MARK_GRANTS - 1, true);
    assert_no_credit(&old, &tray, &shot, "self-destruct melee 198");
}

fn self_destruct_duel(epoch: u32, strike_kills: bool) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, statics) = two_unit_state();
    let mut statics = armed(statics);
    statics[1].ctx.self_destruct_rating = 1;
    if strike_kills {
        statics[0].melee = vec![ShootProfile { name: "Blade".into(), attacks: 1, count: 1, range: 0, ..Default::default() }];
    }
    st.positions[1] = vec![[2.5 * IN2M, 0.0, 0.0]];
    let faces = if strike_kills { vec![vec![6], vec![1]] } else { vec![vec![6]] };
    let (next, tray, shot) = run_charge(&statics, &st, epoch, faces);
    (next, statics, tray, shot)
}

#[test]
fn a_unit_that_dies_by_its_own_self_destruct_gives_the_enemy_no_token_from_199() {
    let (st, _, tray, shot) = self_destruct_duel(EPOCH_199_MARK_GRANTS, false);
    assert_eq!(st.alive[1], 0, "fixture: the unit detonated and died");
    assert_no_credit(&st, &tray, &shot, "own self-destruct 199");
    let (old, _, tray, shot) = self_destruct_duel(EPOCH_199_MARK_GRANTS - 1, false);
    assert_credit(&old, &tray, &shot, "own self-destruct 198");
    let (struck, _, tray, shot) = self_destruct_duel(EPOCH_199_MARK_GRANTS, true);
    assert_eq!(struck.alive[1], 0, "fixture: the strikes destroyed the unit before it detonated");
    assert_credit(&struck, &tray, &shot, "struck self-destruct 199");
}

fn joined_state() -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    p.name = "Killer".into();
    let mut victim = p.clone();
    victim.name = "Victim".into();
    victim.defense = 4;
    victim.tough = 1;
    victim.model_count = 1;
    victim.wounds_max = vec![1];
    let mut hero_p = p.clone();
    hero_p.name = "Hero".into();
    st.profiles = Rc::new(Profiles { list: vec![p, victim, hero_p], index: HashMap::new() });
    st.roster = Rc::new(Roster {
        keys: vec!["killer".into(), "unused".into(), "victim".into(), "hero".into()],
        index: [("killer", 0), ("unused", 1), ("victim", 2), ("hero", 3)]
            .into_iter().map(|(k, i)| (k.to_string(), i)).collect(),
        profile: vec![0, 0, 1, 2],
    });
    st.player = vec![0, 0, 1, 1];
    st.alive = vec![1, 0, 1, 1];
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        vec![],
        vec![[2.5 * IN2M, 0.0, 0.0]],
        vec![[2.52 * IN2M, 0.0, 0.0]],
    ];
    st.radii = Rc::new(vec![vec![IN2M], vec![], vec![IN2M], vec![IN2M]]);
    st.wounds = vec![vec![1], vec![], vec![1], vec![1]];
    let killer = UnitStatic {
        name: "Killer".into(), model_count: 1, wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        growth: vec![GrowthRule {
            name: "Piercing Frenzy".into(), on_kill: true, max_markers: 2, ap_per_marker: 1, ..Default::default()
        }],
        ..Default::default()
    };

    let victim = UnitStatic {
        name: "Victim".into(), model_count: 1, wounds_max: vec![1], vengeance_active: true,
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    let hero = UnitStatic {
        name: "Hero".into(), model_count: 1, wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    (st, vec![killer, victim, hero])
}

fn volley(statics: &[UnitStatic], st: &State, epoch: u32, target: &str) -> (State, Tray, ShootResult) {
    let action = Action {
        kind: HOLD, unit: "killer".into(), dest: None, shoot: Some(target.into()), charge: None,
        patient: false, split: None, traced: None, teleport: None,
    };
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![6], vec![6], vec![6], vec![6]]);
    let mut rng = GodotRng::new(0);
    let (next, shot) = resolve_stochastic_tray_on_board(
        statics, st, &action, &crate::terrain::Terrain::default(), seams, &mut rng, &mut tray,
    ).unwrap();
    (next, tray, shot)
}

#[test]
fn a_joined_units_host_dying_spares_the_token_until_the_hero_falls_from_199() {
    let (st, mut statics) = joined_state();
    statics[0].shoot = vec![ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
    let (after_host, tray1, shot1) = volley(&statics, &st, EPOCH_199_MARK_GRANTS, "victim");
    assert_eq!((after_host.alive[2], after_host.alive[3]), (0, 1), "fixture: host dies, hero lives: {:?}", shot1.log);
    assert_eq!(after_host.growth_markers[0], 0, "199: no Frenzy token while the hero lives");
    assert_eq!(after_host.vengeance_markers[0], 0, "199: no Vengeance token while the hero lives");
    assert!(tray1.all_lines().iter().all(|l| !l.text.contains("Piercing Frenzy")), "199: no Frenzy line yet");
    assert!(shot1.log.iter().all(|l| !l.contains("Vengeance")), "199: no Vengeance line yet");
    let (after_hero, tray2, shot2) = volley(&statics, &after_host, EPOCH_199_MARK_GRANTS, "hero");
    assert_eq!(after_hero.alive[3], 0, "fixture: the hero falls");
    assert_credit(&after_hero, &tray2, &shot2, "volley hero falls 199");
    let (old, tray, shot) = volley(&statics, &st, EPOCH_199_MARK_GRANTS - 1, "victim");
    assert_eq!((old.alive[2], old.alive[3]), (0, 1), "fixture: host dies, hero lives below 199 too");
    assert_credit(&old, &tray, &shot, "volley host dies 198");
}

fn melee_joined(epoch: u32, host_dead: bool) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (mut st, mut statics) = joined_state();
    statics[0].melee = vec![ShootProfile { name: "Blade".into(), attacks: 1, count: 1, range: 0, ..Default::default() }];
    if host_dead {
        st.alive[2] = 0;
        st.positions[2] = vec![];
        st.wounds[2] = vec![];
        Rc::make_mut(&mut st.radii)[2] = vec![];
    }
    let (next, tray, shot) = run_charge(&statics, &st, epoch, vec![vec![6], vec![1], vec![6], vec![6], vec![6]]);
    (next, statics, tray, shot)
}

#[test]
fn a_joined_units_host_dying_in_melee_spares_the_token_until_the_hero_falls_from_199() {
    let (after_host, _, tray1, shot1) = melee_joined(EPOCH_199_MARK_GRANTS, false);
    assert_eq!((after_host.alive[2], after_host.alive[3]), (0, 1), "fixture: host dies, hero lives: {:?}", shot1.log);
    assert_eq!(after_host.growth_markers[0], 0, "199: no Frenzy token while the hero lives");
    assert_eq!(after_host.vengeance_markers[0], 0, "199: no Vengeance token while the hero lives");
    assert!(tray1.all_lines().iter().all(|l| !l.text.contains("Piercing Frenzy")), "199: no Frenzy line yet");
    assert!(shot1.log.iter().all(|l| !l.contains("Vengeance")), "199: no Vengeance line yet");
    let (after_hero, _, tray2, shot2) = melee_joined(EPOCH_199_MARK_GRANTS, true);
    assert_eq!(after_hero.alive[3], 0, "fixture: the hero falls");
    assert_credit(&after_hero, &tray2, &shot2, "melee hero falls 199");
    let (old, _, tray, shot) = melee_joined(EPOCH_199_MARK_GRANTS - 1, false);
    assert_eq!((old.alive[2], old.alive[3]), (0, 1), "fixture: host dies, hero lives below 199 too");
    assert_credit(&old, &tray, &shot, "melee host dies 198");
}

fn rout_state(with_hero: bool) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    p.name = "Killer".into();
    let killer_p = p.clone();
    let mut victim_p = p.clone();
    victim_p.name = "Victim".into();
    victim_p.model_count = 2;
    victim_p.wounds_max = vec![1, 1];
    let mut hero_p = p.clone();
    hero_p.name = "Hero".into();
    hero_p.model_count = 1;
    hero_p.wounds_max = vec![1];
    st.profiles = Rc::new(Profiles { list: vec![killer_p, victim_p, hero_p], index: HashMap::new() });
    st.roster = Rc::new(Roster {
        keys: vec!["killer".into(), "victim".into(), "hero".into(), "unused".into()],
        index: [("killer", 0), ("victim", 1), ("hero", 2), ("unused", 3)]
            .into_iter().map(|(k, i)| (k.to_string(), i)).collect(),
        profile: vec![0, 1, 2, 1],
    });
    st.player = vec![0, 1, 1, 1];
    st.alive = vec![1, 2, if with_hero { 1 } else { 0 }, 0];
    st.attached = Rc::new(vec![vec![], if with_hero { vec![2] } else { vec![] }, vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, if with_hero { Some(1) } else { None }, None]);
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        vec![[2.5 * IN2M, 0.0, 0.0], [2.56 * IN2M, 0.0, 0.0]],
        if with_hero { vec![[2.62 * IN2M, 0.0, 0.0]] } else { vec![] },
        vec![],
    ];
    st.radii = Rc::new(vec![
        vec![IN2M],
        vec![IN2M, IN2M],
        if with_hero { vec![IN2M] } else { vec![] },
        vec![],
    ]);
    st.wounds = vec![
        vec![1],
        vec![1, 1],
        if with_hero { vec![1] } else { vec![] },
        vec![],
    ];
    let killer = UnitStatic {
        name: "Killer".into(), model_count: 1, wounds_max: vec![1],
        melee: vec![ShootProfile { name: "Blade".into(), attacks: 1, count: 1, range: 0, ..Default::default() }],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        growth: vec![GrowthRule {
            name: "Piercing Frenzy".into(), on_kill: true, max_markers: 2, ap_per_marker: 1, ..Default::default()
        }],
        ..Default::default()
    };
    let victim = UnitStatic {
        name: "Victim".into(), model_count: 2, wounds_max: vec![1, 1], vengeance_active: true,
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 2, ..Default::default() },
        ..Default::default()
    };
    let hero = UnitStatic {
        name: "Hero".into(), model_count: 1, wounds_max: vec![1],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
        ..Default::default()
    };
    (st, vec![killer, victim, hero])
}

fn melee_rout(epoch: u32, with_hero: bool) -> (State, Vec<UnitStatic>, Tray, ShootResult) {
    let (st, statics) = rout_state(with_hero);
    let (next, tray, shot) = run_charge(&statics, &st, epoch, vec![vec![6], vec![1], vec![1]]);
    (next, statics, tray, shot)
}

#[test]
fn a_melee_rout_credits_frenzy_and_vengeance_at_198_and_199_with_and_without_a_joined_hero() {
    for epoch in [EPOCH_199_MARK_GRANTS - 1, EPOCH_199_MARK_GRANTS] {
        for with_hero in [false, true] {
            let (st, _, tray, shot) = melee_rout(epoch, with_hero);
            assert_eq!(st.alive[1], 0, "fixture: victim routs at epoch {epoch}, hero {with_hero}: {:?}", shot.log);
            if with_hero {
                assert_eq!(st.alive[2], 0, "fixture: joined hero routs with victim at epoch {epoch}: {:?}", shot.log);
            }
            assert_credit_models(&st, &tray, &shot, &format!("melee rout {epoch} hero {with_hero}"), 2);
        }
    }
}

#[test]
fn a_melee_tie_credits_no_token_at_198_and_199() {
    for epoch in [EPOCH_199_MARK_GRANTS - 1, EPOCH_199_MARK_GRANTS] {
        let (st, statics) = rout_state(false);
        let (after, tray, shot) = run_charge(&statics, &st, epoch, vec![vec![1]]);
        assert_eq!((after.alive[0], after.alive[1]), (1, 2), "fixture: a tied melee leaves both sides standing at epoch {epoch}");
        assert_no_credit(&after, &tray, &shot, &format!("melee tie {epoch}"));
    }
}
