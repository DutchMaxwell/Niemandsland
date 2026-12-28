//! Z4c (Regiments 3.6.1): pins of the shared 3.6.1 shooting rules as they reach an AoF: Regiments (`aofr`) unit at
//! `CURRENT_RULES_EPOCH`. Book: AoF: Regiments Advanced Rules v3.6.1 (ADV, the print-friendly text's line numbers cited
//! per test).
use super::*;
use super::shared36_support::*;
use crate::activation::{split_target_pick, SplitTargetPick};
use crate::io::{Action, Seams, SplitShot};
use crate::terrain::{Terrain, CONTAINER, FOREST};
use crate::unit::UnitStatic;

/// ADV 1292-1297, Artillery: +1 to hit on Hold over 12" (not <= 12", not on Advance; not Hold-only since 3.6);
/// unmoved target with most models Artillery gives enemies -1 to hit over 12" (not <= 12", not after moving).
#[test]
fn artillery_shooter_and_unmoved_target_over_12() {
    let mut reg = registries();
    let art = aofr_profile("a", 4, 4, 1, 3, vec![weapon("Bolt Thrower", 24.0, 2, 1, 0, &[])], &["Artillery"], 0, vec![]);
    let g_adv = crate::unit::action_gate(&mut reg, &art, NOW, ADVANCE, true, true, true, false);
    assert_eq!(g_adv.action, ADVANCE, "Artillery is not Hold-only in 3.6.1");

    let plain = aofr_profile("b", 4, 4, 5, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let t = Terrain::default();
    let hit_target = |shot: &ShootResult| shot.rolls.iter().find(|r| r.kind == "attack").unwrap().target;

    // Shooter Hold > 12": +1 (4+ -> 3+). Hold == 12": no bonus (4+). Advance > 12": no bonus (4+).
    let (st15, statics15) = aofr_duel(art.clone(), plain.clone(), 15.0);
    assert_eq!(hit_target(&shoot_on_board(&statics15, &st15, HOLD, &t, seams_now(), Tray::seeded(7)).1), 3);
    assert_eq!(hit_target(&shoot_on_board(&statics15, &st15, ADVANCE, &t, seams_now(), Tray::seeded(7)).1), 4);
    let (st12, statics12) = aofr_duel(art.clone(), plain.clone(), 12.0);
    assert_eq!(hit_target(&shoot_on_board(&statics12, &st12, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);

    // Unmoved Artillery target > 12": -1 (4+ -> 5+, 3.6.1 value). At 12" or after moving: 4+.
    let art_def = aofr_profile("b", 4, 4, 3, 1, vec![], &["Artillery"], 0, vec![]);
    let (st_t15, statics_t15) = aofr_duel(plain.clone(), art_def.clone(), 15.0);
    assert_eq!(hit_target(&shoot_on_board(&statics_t15, &st_t15, HOLD, &t, seams_now(), Tray::seeded(7)).1), 5);
    let mut moved = st_t15.clone();
    moved.moved_round[2] = moved.round;
    assert_eq!(hit_target(&shoot_on_board(&statics_t15, &moved, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);
    let (st_t12, statics_t12) = aofr_duel(plain, art_def, 12.0);
    assert_eq!(hit_target(&shoot_on_board(&statics_t12, &st_t12, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);
}

/// ADV 1294-1297, Artillery: the -1 to hit applies only while MOST models in the unmoved target unit have Artillery.
/// Two Artillery crew plus one joined non-Artillery Hero start at 2/3 (most -> -1); after one crew casualty the unit
/// stands at 1/2 (not most -> no penalty). From the pending Artillery epoch the core reads the living joined unit;
/// below it the profile-build stamp stays (twin assertion).
#[test]
fn artillery_target_loses_penalty_when_casualties_break_most_models() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let crew = aofr_profile("b", 4, 4, 2, 1, vec![], &["Artillery"], 0, vec![vec!["Hero"]]);
    let hero = aofr_profile("bh", 3, 4, 1, 3, vec![], &["Hero"], 0, vec![]);
    let (mut st, statics) = board(
        [shooter, empty_profile("ah"), crew, hero],
        [vec![[0.0, 0.0]], vec![], vec![[16.0, 0.0], [16.0, 1.0]], vec![[16.0, 2.0]]],
        false,
        true,
    );
    let t = Terrain::default();
    let hit_target = |state: &State, epoch: u32| {
        let seams = Seams { rules_epoch: epoch, ..seams_now() };
        shoot_on_board(&statics, state, HOLD, &t, seams, Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };
    let pending = crate::acts::PENDING_EPOCH_AOFR_ARTILLERY_MOST_MODELS;
    assert_eq!(hit_target(&st, pending), 5, "2/3 Artillery models = most -> -1 (5+)");

    // Kill one crew model: 1 Artillery + 1 non-Artillery Hero = 1/2 (not most models).
    st.alive[2] = 1;
    st.wounds[2] = vec![1, 0];
    st.positions[2] = vec![[16.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[2] = vec![R_M];
    assert_eq!(hit_target(&st, pending), 4, "1/2 Artillery models is no longer most -> no -1 (4+)");
    assert_eq!(hit_target(&st, pending - 1), 5, "below the pending Artillery epoch the recorded -1 stays");
}

/// ADV 1372-1379, Indirect: on Hold, waives line of sight and ignores cover from sight blockers (still keeps terrain
/// cover, no -1 moved hit penalty in 3.6.1); on Advance, loses both the LoS waiver and the sight-blocker cover lift.
#[test]
fn indirect_waives_los_and_screen_cover_on_hold_only_and_keeps_terrain_cover() {
    let mortar = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Mortar", 24.0, 2, 1, 0, &["Indirect"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);

    // Tall container wall directly between shooter (x=0) and target (x=15): blocks LoS.
    let wall = sandbox_terrain(&[([7.5, 0.0], [1.0, 6.0], CONTAINER)]);
    let (st_wall, statics_wall) = aofr_duel(mortar.clone(), target.clone(), 14.0);
    let (_, hold_wall) = shoot_on_board(&statics_wall, &st_wall, HOLD, &wall, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    let atk = hold_wall.rolls.iter().find(|r| r.kind == "attack").expect("Hold Indirect fires over wall");
    assert_eq!((atk.count, atk.target), (2, 4), "Hold Indirect fires with no -1 penalty");
    let (_, adv_wall) = shoot_on_board(&statics_wall, &st_wall, ADVANCE, &wall, seams_now(), Tray::seeded(7));
    assert!(adv_wall.rolls.is_empty(), "Advance Indirect loses its LoS waiver behind a wall");

    // Target standing inside Forest terrain (in_cover via land_cover): Hold Indirect STILL gives +1 Defense (3+).
    let forest = sandbox_terrain(&[([15.0, 2.0], [3.0, 4.0], FOREST)]);
    let mut st_forest = st_wall.clone();
    land_cover(&statics_wall, &mut st_forest, 2, &forest, seams_now(), None);
    let (_, hold_forest) = shoot_on_board(&statics_wall, &st_forest, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    let def_forest = hold_forest.rolls.iter().find(|r| r.kind == "defense").unwrap();
    assert_eq!(def_forest.target, 3, "Hold Indirect keeps terrain cover (+1 Defense -> 3+)");

    // Intervening unit screens target (sight-blocker cover, LoS open): Hold lifts screen (4+), Advance keeps it (3+).
    let screen = aofr_profile("bh", 4, 4, 1, 1, vec![], &[], 0, vec![]);
    let (st_scr, statics_scr) = board(
        [mortar, empty_profile("ah"), target, screen],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, 0.0], [15.0, 0.2], [15.0, -0.2], [15.0, 0.4], [15.0, -0.4]],
            vec![[12.0, 0.0]],
        ],
        false,
        false,
    );
    let open = Terrain::default();
    let (_, hold_scr) = shoot_on_board(&statics_scr, &st_scr, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(hold_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 4, "Hold Indirect lifts sight-blocker cover");
    let (_, adv_scr) = shoot_on_board(&statics_scr, &st_scr, ADVANCE, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(adv_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "Advance Indirect does not lift sight-blocker cover");
}

/// ADV 1478-1480, Stealth: -1 to hit when shot from over 9" (not <= 9"); tracks live most-models majority when a
/// joined non-Stealth Hero outnumbers surviving Stealth host models.
#[test]
fn stealth_applies_over_9_and_tracks_live_majority() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let host = aofr_profile("b", 4, 4, 2, 1, vec![], &["Stealth"], 0, vec![vec!["Hero"]]);
    let hero = aofr_profile("bh", 3, 4, 1, 3, vec![], &["Hero"], 0, vec![]);
    let t = Terrain::default();
    let hit_target = |statics: &[UnitStatic], st: &State| {
        shoot_on_board(statics, st, HOLD, &t, seams_now(), Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };

    // 10" gap (> 9"): 2/3 Stealth = most -> 5+.
    let (mut st10, statics10) = board(
        [shooter.clone(), empty_profile("ah"), host.clone(), hero.clone()],
        [vec![[0.0, 0.0]], vec![], vec![[11.0, 0.0], [11.0, 1.0]], vec![[11.0, 2.0]]],
        false,
        true,
    );
    assert_eq!(hit_target(&statics10, &st10), 5, "2/3 Stealth over 9\" -> 5+");

    // After 1 host casualty: 1 Stealth + 1 non-Stealth Hero = 1/2 (not most) -> 4+.
    st10.alive[2] = 1;
    st10.wounds[2] = vec![1, 0];
    st10.positions[2] = vec![[11.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st10.radii)[2] = vec![R_M];
    assert_eq!(hit_target(&statics10, &st10), 4, "1/2 Stealth is no longer most -> 4+");

    // <= 9" gap (8.95" edge gap, avoids f32 1-ULP rounding over 9.0): Stealth does not apply -> 4+.
    let (st9, statics9) = board(
        [shooter, empty_profile("ah"), host, hero],
        [vec![[0.0, 0.0]], vec![], vec![[9.95, 0.0], [9.95, 1.0]], vec![[9.95, 2.0]]],
        false,
        true,
    );
    assert_eq!(hit_target(&statics9, &st9), 4, "within 9\" Stealth does not apply -> 4+");
}

/// ADV 1177-1181 & 1190-1192, Cover: +1 Defense vs shooting when most models stand inside Cover terrain (3/5 yes,
/// 2/5 no) OR behind a sight blocker such as an intervening unit.
#[test]
fn cover_majority_terrain_and_sight_blocker_add_one_defense() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    // Forest covers z in [-1.5", +1.5"] around x = 15".
    let forest = sandbox_terrain(&[([15.0, 0.0], [2.0, 1.5], FOREST)]);

    // 3 of 5 models fully inside Forest -> land_cover (terrain::majority_in_cover) stamps in_cover -> +1 Defense (3+).
    let (mut st3, statics3) = board(
        [shooter.clone(), empty_profile("ah"), target.clone(), empty_profile("bh")],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, -0.5], [15.0, 0.0], [15.0, 0.5], [15.0, 3.0], [15.0, 4.0]],
            vec![],
        ],
        false,
        false,
    );
    land_cover(&statics3, &mut st3, 2, &forest, seams_now(), None);
    assert!(st3.in_cover[2], "3/5 models inside Forest gives cover majority");
    let (_, shot3) = shoot_on_board(&statics3, &st3, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    assert_eq!(shot3.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "3/5 in Forest -> cover 3+");

    // 2 of 5 models inside Forest -> no cover (4+).
    let (mut st2, statics2) = board(
        [shooter.clone(), empty_profile("ah"), target.clone(), empty_profile("bh")],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, -0.5], [15.0, 0.0], [15.0, 3.0], [15.0, 4.0], [15.0, 5.0]],
            vec![],
        ],
        false,
        false,
    );
    land_cover(&statics2, &mut st2, 2, &forest, seams_now(), None);
    assert!(!st2.in_cover[2], "2/5 models inside Forest is not a majority");
    let (_, shot2) = shoot_on_board(&statics2, &st2, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(shot2.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 4, "2/5 in Forest -> no cover 4+");

    // Intervening unit screens all 5 target models on an open table -> +1 Defense (3+).
    let screen = aofr_profile("bh", 4, 4, 1, 1, vec![], &[], 0, vec![]);
    let (st_scr, statics_scr) = board(
        [shooter, empty_profile("ah"), target, screen],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, 0.0], [15.0, 0.2], [15.0, -0.2], [15.0, 0.4], [15.0, -0.4]],
            vec![[12.0, 0.0]],
        ],
        false,
        false,
    );
    let open = Terrain::default();
    let (_, shot_scr) = shoot_on_board(&statics_scr, &st_scr, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    assert_eq!(shot_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "screened by intervening unit -> cover 3+");
}

/// ADV 1221-1233, Blast(X): ignores cover, multiplies hits AFTER hit-generating rules (Relentless), and caps total
/// hits per original hit at the number of living models in the target unit (ADV 1231-1233: Blast(3) x 2 hits vs 2
/// models = 4 hits).
#[test]
fn blast_ignores_cover_multiplies_after_relentless_and_caps_at_target_models() {
    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Bombard", 24.0, 1, 1, 0, &["Blast(3)"])],
        &["Relentless"],
        0,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 2, 3, vec![], &[], 0, vec![]);
    let forest = sandbox_terrain(&[([13.0, 0.5], [3.0, 3.0], FOREST)]);
    let (st, statics) = aofr_duel(shooter, target, 12.0);
    // Attack roll [6] at 12" (> 9"): Relentless -> 2 hits; Blast(3) capped at 2 target models -> 4 hits; Forest ignored -> 4+.
    let (_, shot) = shoot_on_board(
        &statics,
        &st,
        HOLD,
        &forest,
        seams_now(),
        Tray::supplied(vec![vec![6], vec![4, 4, 4, 4]]),
    );
    let def = shot.rolls.iter().find(|r| r.kind == "defense").unwrap();
    assert_eq!((def.count, def.target), (4, 4), "2 hits x min(Blast 3, 2 models) = 4 hits, cover ignored (4+)");
}

/// ADV 1417-1420, Relentless: shooting over 9" (Hold or Advance, not <= 9") adds +1 hit per unmodified 6; only the
/// original 6 triggers Rending AP(+4).
#[test]
fn relentless_adds_extra_hits_over_9_and_only_original_6_triggers_rending() {
    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Longbow", 24.0, 1, 1, 0, &["Rending"])],
        &["Relentless"],
        0,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let open = Terrain::default();

    // Hold at 10" (> 9"): face [6] -> 1 Rending hit (AP 4 -> save 6+) + 1 plain extra hit (save 4+).
    let (st10, statics10) = aofr_duel(shooter.clone(), target.clone(), 10.0);
    let (_, hold10) = shoot_on_board(&statics10, &st10, HOLD, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6], vec![4]]));
    let defs: Vec<(i64, i64)> = hold10.rolls.iter().filter(|r| r.kind == "defense").map(|r| (r.count, r.target)).collect();
    assert_eq!(defs, vec![(1, 6), (1, 4)], "original 6 gets Rending AP(+4) -> 6+, extra hit stays 4+");

    // Advance at 10" (> 9"): still triggers Relentless (2 total defense dice).
    let (_, adv10) = shoot_on_board(&statics10, &st10, ADVANCE, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6], vec![4]]));
    let adv_hits: i64 = adv10.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.count).sum();
    assert_eq!(adv_hits, 2, "Relentless also triggers on Advance over 9\"");

    // Hold at <= 9" (8.95" edge gap, avoids f32 1-ULP rounding over 9.0): no Relentless bonus (1 defense die at 6+ from Rending only).
    let (st9, statics9) = aofr_duel(shooter, target, 8.95);
    let (_, hold9) = shoot_on_board(&statics9, &st9, HOLD, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6]]));
    let hits9: i64 = hold9.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.count).sum();
    assert_eq!(hits9, 1, "within 9\" Relentless does not add a hit");
}

/// ADV 1425-1440, Reliable: attacks at Quality 2+, still modified by penalties (Stealth -1 -> 3+) and melee Fatigue (6+).
#[test]
fn reliable_uses_quality_2_plus_with_modifiers_and_fatigue() {
    let shooter = aofr_profile("a", 5, 4, 1, 1, vec![weapon("Repeater", 24.0, 2, 1, 0, &["Reliable", "Assault"])], &[], 0, vec![]);
    let plain = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let stealth = aofr_profile("b", 4, 4, 5, 1, vec![], &["Stealth"], 0, vec![]);
    let open = Terrain::default();
    let hit_target = |statics: &[UnitStatic], st: &State| {
        shoot_on_board(statics, st, HOLD, &open, seams_now(), Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };

    let (st_plain, statics_plain) = aofr_duel(shooter.clone(), plain, 6.0);
    assert_eq!(hit_target(&statics_plain, &st_plain), 2, "Quality 5+ with Reliable shoots on 2+");

    let (st_stealth, statics_stealth) = aofr_duel(shooter, stealth, 12.0);
    assert_eq!(hit_target(&statics_stealth, &st_stealth), 3, "Reliable 2+ modified by Stealth -1 -> 3+");

    // ADV 786-789 + 1439-1440: Fatigue applies in melee and overrides Reliable's Quality 2+ to 6+.
    let mut fatigued = st_plain;
    fatigued.fatigued[0] = true;
    fatigued.positions[2] = vec![[1.0 * IN2M, 0.0, 0.0]; 5];
    let charge = Action {
        kind: CHARGE,
        unit: "a".into(),
        dest: None,
        shoot: None,
        charge: Some("b".into()),
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let mut rng = crate::rng::GodotRng::new(0);
    let mut tray = Tray::seeded(7);
    let (_, melee_shot) = resolve_stochastic_tray_on_board(&statics_plain, &fatigued, &charge, &open, seams_now(), &mut rng, &mut tray).unwrap();
    let melee_target = melee_shot.rolls.iter().find(|r| r.kind == "attack").unwrap().target;
    assert_eq!(melee_target, 6, "melee Fatigue overrides Reliable 2+ to 6+");
}

/// ADV 1467-1469, Shred: unmodified Defense results of 1 deal +1 extra wound.
#[test]
fn shred_adds_extra_wound_on_unmodified_defense_1() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Hookbow", 24.0, 3, 1, 0, &["Shred"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 6, 1, vec![], &[], 0, vec![]);
    let (st, statics) = aofr_duel(shooter, target, 12.0);
    let open = Terrain::default();
    // 3 hits ([4, 4, 4]); saves [1, 2, 6] -> 2 failed saves + 1 Shred extra wound on the 1 = 3 wounds.
    let (next, shot) = shoot_on_board(
        &statics,
        &st,
        HOLD,
        &open,
        seams_now(),
        Tray::supplied(vec![vec![4, 4, 4], vec![1, 2, 6]]),
    );
    assert_eq!(shot.caused, 3, "2 failed saves + 1 Shred on unmodified 1 = 3 wounds");
    assert_eq!(next.alive[2], 3, "3 of 6 models removed");
}

/// ADV 1299-1300, Assault: a ranged weapon with Assault counts as both a ranged weapon and a melee weapon.
#[test]
fn assault_weapon_counts_as_both_ranged_and_melee() {
    let mut reg = registries();
    let prof = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Throwing Axe", 12.0, 2, 1, 1, &["AP(1)", "Assault"])], &[], 0, vec![]);
    let us = UnitStatic::build_for(&mut reg, &prof, NOW);
    assert_eq!(us.shoot.len(), 1, "ranged profile built");
    assert_eq!((us.shoot[0].range, us.shoot[0].attacks, us.shoot[0].ap), (12, 2, 1));
    assert_eq!(us.melee.len(), 1, "Assault melee copy built");
    assert_eq!((us.melee[0].attacks, us.melee[0].ap), (2, 1));
}

/// ADV 1383-1388, Limited: weapons with Limited may only be used once per game.
#[test]
fn limited_weapon_fires_once_per_game() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Fire Bomb", 18.0, 2, 1, 0, &["Limited"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (st, statics) = aofr_duel(shooter, target, 12.0);
    let open = Terrain::default();

    let (mut after_first, first) = shoot_on_board(&statics, &st, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(first.rolls[0].count, 2, "first volley fires Limited weapon");
    assert_eq!(after_first.limited_used[0], vec!["Fire Bomb".to_string()], "weapon marked spent");

    after_first.activated[0] = false;
    let (_, second) = shoot_on_board(&statics, &after_first, HOLD, &open, seams_now(), Tray::seeded(7));
    assert!(second.rolls.is_empty(), "second volley fires 0 attacks");
    assert!(
        second.log.iter().any(|l| l.contains("Limited:") && l.contains("Fire Bomb")),
        "second volley logs Limited exhaustion: {:?}",
        second.log
    );
}

/// ADV 685-713, Multiple Weapon Types and Shooting Sequence: split fire requires distinct targets and locks after
/// declaration; two weapon types split across two distinct enemy targets fire at both; aofr shooting casualties are
/// removed from the back row (highest slot indices first).
#[test]
fn multiple_weapon_types_split_and_back_row_casualties() {
    assert_eq!(split_target_pick(false, 1, 1), SplitTargetPick::Duplicate);
    assert_eq!(split_target_pick(false, 1, 2), SplitTargetPick::Accept);
    assert_eq!(split_target_pick(true, 1, 2), SplitTargetPick::Locked);

    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Bow", 24.0, 2, 1, 0, &[]), weapon("Sling", 24.0, 2, 1, 0, &[])],
        &[],
        0,
        vec![],
    );
    let target_b = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let target_bh = aofr_profile("bh", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (st, statics) = board(
        [shooter, empty_profile("ah"), target_b, target_bh],
        [
            vec![[0.0, 0.0]],
            vec![],
            (0..5).map(|k| [12.0, k as f64]).collect(),
            (0..5).map(|k| [12.0, -5.0 - k as f64]).collect(),
        ],
        false,
        false,
    );
    let action = Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: Some(vec![
            SplitShot { member: "a".into(), weapon: "Bow".into(), target: "b".into() },
            SplitShot { member: "a".into(), weapon: "Sling".into(), target: "bh".into() },
        ]),
        traced: None,
        teleport: None,
    };
    let open = Terrain::default();
    let mut rng = crate::rng::GodotRng::new(0);
    // Bow hits b twice (both fail save -> 2 back-row casualties on b: slots 4 and 3); Sling hits bh twice (both saved).
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![1, 1], vec![4, 4], vec![4, 4]]);
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &open, seams_now(), &mut rng, &mut tray).unwrap();
    assert_eq!(shot.attacked, vec![2, 3], "both distinct split targets attacked");
    assert_eq!(next.positions[2], st.positions[2][..3], "aofr shooting casualties remove from back row (slots 4, 3)");
}

/// Who Can Shoot, a unit with a joined Hero: each weapon is measured from the base that carries it. Only the Hero in
/// range, only his weapon fires; only the unit in range, only theirs.
#[test]
fn a_joined_hero_and_his_unit_each_shoot_from_their_own_bases() {
    let host = aofr_profile("a", 4, 4, 5, 1, vec![weapon("Bow", 24.0, 1, 1, 0, &[])], &[], 0, vec![vec!["Hero"]]);
    let hero = aofr_profile("ah", 3, 4, 1, 3, vec![weapon("Sling", 24.0, 3, 1, 0, &[])], &["Hero"], 0, vec![]);
    let foe = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let t = Terrain::default();
    // attack dice as (how many, to hit): the Bow is one die on 4+, the Sling three on 3+
    for (host_x, hero_x, want) in [(0.0, 20.0, vec![(3, 3)]), (20.0, 0.0, vec![(1, 4)]), (20.0, 20.0, vec![(1, 4), (3, 3)])] {
        let hosts: Vec<[f64; 2]> = (0..5).map(|i| [host_x, i as f64]).collect();
        let (st, statics) = board([host.clone(), hero.clone(), foe.clone(), empty_profile("bh")], [hosts, vec![[hero_x, 6.0]], vec![[40.0, 0.0]], vec![]], true, false);
        let shot = shoot_on_board(&statics, &st, HOLD, &t, Seams { hero_attach: true, ..seams_now() }, Tray::seeded(7)).1;
        let fired: Vec<_> = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| (r.count, r.target)).collect();
        assert_eq!(fired, want, "unit at {host_x}, Hero at {hero_x}");
    }
}
