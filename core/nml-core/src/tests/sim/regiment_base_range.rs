//! AoF: Regiments 3.6.1, Measuring Distances. All offsets are from printed base dimensions.
use super::*;
use crate::activation::{volley_shots_detail, ActStep, Input};
use crate::state::RegimentPose;
use std::f64::consts::{FRAC_PI_4, FRAC_PI_2, SQRT_2};

const BASES: u32 = 273;
const HALF: f64 = 0.0125;

fn table(epoch: u32) -> (State, Vec<UnitStatic>, Seams) {
    let (mut st, mut units) = volley_landings::volley_line();
    st.command_epoch = epoch;
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.regiment = vec![None; 4];
    st.alive.fill(0);
    for (u, unit) in units.iter_mut().enumerate() {
        st.positions[u].clear();
        st.wounds[u].clear();
        Rc::make_mut(&mut st.radii)[u].clear();
        unit.rules_epoch = epoch;
        unit.model_count = 1;
        unit.wounds_max = vec![1];
        unit.ctx.tough = 1;
    }
    let seams = Seams { rules_epoch: epoch, tray_exact: true, sighting: true, hero_attach: true,
        range_by_base_edge: true, moved_shoot: true, ..Seams::default() };
    (st, units, seams)
}

fn stand(st: &mut State, u: usize, x: f64, yaw: f64, depth_mm: f64) {
    let mut list = st.profiles.list.clone();
    let p = &mut list[u];
    let h = depth_mm / 2000.0;
    (p.game_system, p.base_w_mm, p.base_d_mm, p.base_radius) = ("aofr".into(), 25.0, depth_mm, h);
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    st.positions[u] = vec![[x, 0.0, 0.0]];
    st.alive[u] = 1;
    st.wounds[u] = vec![1];
    Rc::make_mut(&mut st.radii)[u] = vec![h];
    st.regiment[u] = Some(RegimentPose { facing_rad: yaw, frontage: 1, start_models: 1,
        anchor: [x + h * yaw.sin(), 0.0, h * yaw.cos()] });
}

// The target check, the recorded shooter count and the dice must agree. On refusal check the
// actual shortfall as well, so a failed sight or arc check cannot stand in for the range check.
fn rifle(st: &State, units: &[UnitStatic], seams: Seams, gap: f64) {
    let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None,
        charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let (_, shots, refusal) = volley_shots_detail(units, st, "a", &Terrain::default(), seams, &t, true);
    let valid = valid_shot_target(st, 0, 2, 24.0, seams.rules_epoch);
    let actual = unit_gap_in(st, 0, 2, seams.rules_epoch);
    assert_eq!(valid, gap <= 24.0, "expected {gap} inches, got {actual}, shots {shots:?}");
    assert!((actual - gap).abs() < 3e-6, "{actual} vs {gap}");
    if valid {
        assert_eq!(shots.iter().map(|s| (s.models, s.attacks)).collect::<Vec<_>>(), [(1, 4)]);
        let roll = crate::activation::step_activation(units, st, "a", &Terrain::default(), seams, &t, true);
        assert!(matches!(roll, ActStep::NeedRoll { kind: "attack", faces: 4, .. }));
    } else {
        assert!(shots.is_empty(), "{shots:?}");
        let guns = refusal.expect("a refused rifle").guns;
        assert_eq!(guns.len(), 1);
        assert_eq!(guns[0].why, "out of range");
        assert!((guns[0].distance_in.unwrap() - gap).abs() < 3e-6, "{guns:?}");
        assert!((guns[0].shortfall_in.unwrap() - (gap - 24.0)).abs() < 3e-6, "{guns:?}");
    }
}

#[test]
fn two_turned_corners_at_the_rifles_limit() {
    for epoch in [BASES - 1, BASES] {
        let (mut st, units, seams) = table(epoch);
        stand(&mut st, 0, 0.0, FRAC_PI_4, 25.0);
        for gap in [24.0, 23.99, 24.01] {
            stand(&mut st, 2, gap * IN2M + 2.0 * HALF * SQRT_2, -FRAC_PI_4, 25.0);
            let extra = if epoch < BASES { 2.0 * HALF * (SQRT_2 - 1.0) / IN2M } else { 0.0 };
            rifle(&st, &units, seams, gap + extra);
        }
    }
}

#[test]
fn spell_and_rule_pick_measure_the_same_corners_at_twelve_inches() {
    for epoch in [BASES - 1, BASES] {
        let (mut st, mut units, seams) = table(epoch);
        stand(&mut st, 0, 0.0, FRAC_PI_4, 25.0);
        for gap in [12.0, 11.99, 12.01] {
            stand(&mut st, 2, gap * IN2M + 2.0 * HALF * SQRT_2, -FRAC_PI_4, 25.0);
            let extra = if epoch < BASES { 2.0 * HALF * (SQRT_2 - 1.0) / IN2M } else { 0.0 };
            let bolt = Spell { name: "bolt".into(), status: "modeled".into(), threshold: 1, range_in: 12.0,
                target_count: 1, effect_kind: "damage".into(), effect_hits: 3, needs_los: true, ..Default::default() };
            let pick = best_spell_target(&units, &st, 0, 0, &bolt, &[true; 4], &[(0, 0)], (seams, None));
            assert_eq!(pick, (gap + extra <= 12.0).then_some((2, 0)));
            units[0].spells = vec![bolt];
            assert_eq!(caster_group_pairs(&units, &st, 0, seams, None), usize::from(pick.is_some()));
            st.positions[2][0][1] = 3.01 * IN2M;
            assert_eq!(caster_group_pairs(&units, &st, 0, seams, None), usize::from(epoch == BASES && pick.is_some()));
            st.positions[2][0][1] = 0.0;
            for actual in [spell_reach_in(&st, 0, 2, epoch), utility_reach_in(&st, 0, 2, epoch)] {
                assert!((actual - (gap + extra)).abs() < 3e-6, "epoch {epoch}, gap {gap}, got {actual}");
            }
        }
    }
}

#[test]
fn turning_a_25_by_50_target_changes_whether_the_rifle_reaches() {
    for epoch in [BASES - 1, BASES] {
        let (mut st, units, seams) = table(epoch);
        stand(&mut st, 0, 0.0, FRAC_PI_2, 25.0);
        for gap in [24.25, 24.0, 23.99, 24.01] {
            for yaw in [0.0, -FRAC_PI_2] {
                stand(&mut st, 2, gap * IN2M + 2.0 * HALF, yaw, 50.0);
                let long = epoch < BASES || yaw != 0.0;
                rifle(&st, &units, seams, if long { gap - HALF / IN2M } else { gap });
            }
        }
    }
}

#[test]
fn a_hero_lends_quality_to_the_corner_at_six_inches() {
    for epoch in [BASES - 1, BASES] {
        let (mut st, mut units, seams) = table(epoch);
        stand(&mut st, 0, 0.0, FRAC_PI_4, 25.0);
        units[0].quality = 5;
        units[0].ctx.quality = 5;
        units[1].is_hero = true;
        units[1].quality = 3;
        units[1].ctx.quality = 3;
        units[1].ctx.tough = 9;
        units[1].wounds_max = vec![9];
        for (gap, shaken) in [(5.5, false), (5.5, true), (6.0, false), (5.99, false), (6.01, false), (6.0, true)] {
            stand(&mut st, 1, gap * IN2M + HALF * (1.0 + SQRT_2), -FRAC_PI_2, 25.0);
            st.wounds[1] = vec![9];
            st.shaken[1] = shaken;
            let extra = if epoch < BASES { HALF * (SQRT_2 - 1.0) / IN2M } else { 0.0 };
            let lends = gap + extra <= 6.0 && !shaken;
            let mut shot = ShootResult::default();
            let own = live_morale_ctx(&units, &st, 1, false, true, shaken, seams, &mut shot, &mut Tray::seeded(1));
            assert_eq!(own.quality, 3);
            assert!(!shot.log.iter().any(|l| l.contains("lends its Quality")));
            let ctx = live_morale_ctx(&units, &st, 0, false, true, false, seams, &mut shot, &mut Tray::seeded(1));
            assert_eq!(ctx.quality, if lends { 3 } else { 5 }, "epoch {epoch}, gap {gap}, shaken {shaken}");
            assert_eq!(shot.log.iter().any(|l| l.contains("lends its Quality")), lends);
        }
    }
}

fn extra(st: &mut State, u: usize, p: [f64; 3]) {
    st.positions[u].push(p);
    st.alive[u] += 1;
    st.wounds[u].push(1);
    Rc::make_mut(&mut st.radii)[u].push(HALF);
}

fn join(st: &mut State, host: usize, hero: usize) {
    st.regiment[hero] = None;
    Rc::make_mut(&mut st.attached)[host].push(hero);
    Rc::make_mut(&mut st.attached_to)[hero] = Some(host);
}

#[test]
fn volley_uses_occupied_bases_even_above_melee_height() {
    let (mut st, _, seams) = table(BASES);
    // Two files in the front, just one in the rear. The target lies behind the empty slot.
    stand(&mut st, 0, 0.0, 0.0, 25.0);
    extra(&mut st, 0, [0.025, 0.0, 0.0]);
    extra(&mut st, 0, [0.0, 0.0, -0.025]);
    st.regiment[0].as_mut().unwrap().frontage = 2;
    stand(&mut st, 2, 0.0375, 0.0, 25.0);
    st.positions[2][0][2] = -0.050;
    let gap = |st: &State, a, b| unit_gap_in(st, a, b, BASES);
    for (a, b) in [(0, 2), (2, 0)] {
        assert!((gap(&st, a, b) * IN2M - HALF).abs() < 1e-10);
    }
    st.positions[0][2][1] = 4.0 * IN2M;
    assert!((volley_distance_in(&st, 0, 2, seams) * IN2M - HALF).abs() < 1e-10);
    st.positions[2][0][0] = 0.025;
    assert_eq!(gap(&st, 0, 2), 0.0);
    st.positions[2].clear();
    assert!(gap(&st, 0, 2).is_infinite());
}

#[test]
fn a_predicted_turn_and_move_do_not_change_the_standing_block_or_round_opponent() {
    let (mut st, _, _) = table(BASES);
    stand(&mut st, 0, 0.0, 0.0, 50.0);
    stand(&mut st, 2, 12.0 * IN2M + 2.0 * HALF, 0.0, 25.0);
    st.regiment[2] = None;
    let moved = [[IN2M, 0.0, 0.0]];
    let pair = RangePair::at(&st, 0, &moved, Some(FRAC_PI_2), 2, BASES).unwrap();
    assert!((pair.gap_in(|_, _| true) - (11.0 - HALF / IN2M)).abs() < 1e-10);
    assert_eq!(range_gap_in(&st, &moved, 0, 2), 11.0);
    assert_eq!(unit_gap_in(&st, 2, 0, BASES), 12.0);
    assert_eq!(unit_gap_in(&st, 0, 2, BASES), 12.0);
}

#[test]
fn the_near_hidden_model_and_far_visible_one_cannot_share_a_shot() {
    let (mut st, _, _) = table(BASES);
    stand(&mut st, 0, 0.0, FRAC_PI_2, 25.0);
    stand(&mut st, 2, 0.4, 0.0, 25.0);
    extra(&mut st, 2, [0.51, 0.0, 0.24]);
    let wall = sight::Blocker { cyl: sight::Cyl { c: [0.2, 0.0], r: 0.04, y0: 0.0, y1: 1.0 }, unit: 1, aircraft: false };
    let count = |r, indirect, walls: &[sight::Blocker]| sight::sighted_count(&st, &[], walls, 0, 2, r, indirect, true, None, BASES);
    assert_eq!(count(16.0, false, &[]), 1);
    assert_eq!(count(16.0, false, &[wall]), 0);
    assert_eq!(count(16.0, true, &[wall]), 1);
    assert_eq!(count(24.0, false, &[wall]), 1);
    assert_eq!(count(24.0, false, &[]), 1);
}

#[test]
fn a_joined_hero_uses_the_hosts_turn_and_its_own_long_edge_until_it_dies() {
    let (mut st, _, seams) = table(BASES);
    stand(&mut st, 0, 0.0, FRAC_PI_2, 25.0);
    let at = 12.0 * IN2M + 2.0 * HALF;
    stand(&mut st, 2, at + 0.002, -FRAC_PI_2, 25.0);
    stand(&mut st, 3, at + HALF, 0.0, 50.0);
    st.positions[3][0][2] = 0.025;
    join(&mut st, 2, 3);
    assert!(unit_gap_in(&st, 0, 2, BASES) > 12.0);
    assert_eq!(block_target_gap(&st, 0, None, 2, BASES), Some(12.0));
    assert!(valid_shot_target(&st, 0, 2, 12.0, BASES));
    assert_eq!(reach_member(&st, 0, 2, 12.0, false, seams, None), 3);
    st.alive[3] = 0;
    assert!(!valid_shot_target(&st, 0, 2, 12.0, BASES));
    assert!(target_gap(&st, 0, 2, BASES) > 12.0);
}

#[test]
fn turned_loose_ovals_keep_the_old_bits() {
    for yaw in [0.0, FRAC_PI_4, FRAC_PI_2] {
        let mut st = crate::mv::turned_oval_test::pair(0.165, [yaw; 2], false);
        st.command_epoch = BASES - 1;
        let old = range_gap_in(&st, &st.positions[0], 0, 1);
        st.command_epoch = BASES;
        assert!(!base_ranges(&st, 0, 1, BASES));
        assert_eq!(old.to_bits(), unit_gap_in(&st, 0, 1, BASES).to_bits());
    }
}

#[test]
fn a_conduit_on_a_joined_hero_cannot_lend_from_the_nearer_host() {
    let (mut st, mut units, seams) = table(BASES);
    st.player[2] = st.player[0];
    stand(&mut st, 0, 0.0, FRAC_PI_4, 25.0);
    let at = 6.0 * IN2M + 2.0 * HALF * SQRT_2;
    stand(&mut st, 2, at - 0.050, -FRAC_PI_4, 25.0);
    stand(&mut st, 1, at + 0.001, 0.0, 25.0);
    join(&mut st, 2, 1);
    units[1].spell_conduit = true;
    units[1].spell_conduit_reach_in = 6.0;
    assert!(target_gap(&st, 0, 2, BASES) < 6.0);
    assert!(cast_origins(&units, &st, 0, seams).is_empty());
    st.positions[1][0][0] = at;
    assert_eq!(cast_origins(&units, &st, 0, seams), [(1, 0)]);
}

#[test]
fn only_a_charger_that_reaches_on_its_own_allowance_opens_the_gate() {
    for slow in [0, 1] {
        let (mut st, units) = joined_charge_offer::board(&[], &[], 0, 10.0, BASES);
        st.command_epoch = BASES;
        st.regiment = vec![None; 4];
        st.positions[0][1] = [-2.4 * IN2M, 0.0, -1.1 * IN2M];
        st.positions[1][0] = [-2.4 * IN2M, 0.0, 1.1 * IN2M];
        st.mark_speed_debuff(0, crate::mods::SpeedDebuff(slow, slow as i64 + 1));
        let x = 10.0 * IN2M + st.radii[0][0] + HALF * SQRT_2;
        stand(&mut st, 2, x, -FRAC_PI_4, 25.0);
        let board = lent_moves::open_ground();
        let band = crate::gate::planned_charge(&st, &units, None, 0, 2, BASES);
        let result = crate::gate::charge_clauses(&st, &board, 0, 2, &band, 10.0,
            geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), BASES);
        assert_eq!(result.out_of_band, slow == 0);
        assert_eq!(valid_charge_target(&st, &units, Some(&board), 0, 2), slow != 0);
    }
}

#[test]
fn the_charge_precheck_replaces_a_round_estimate_only_from_the_new_epoch() {
    for epoch in [BASES - 1, BASES] {
        let (mut st, _, _) = table(epoch);
        let board = lent_moves::open_ground();
        for corner in [true, false] {
            let (gap, yaw, depth) = if corner { (12.0 * IN2M + 2.0 * HALF * SQRT_2, FRAC_PI_4, 25.0) }
                else { (12.25 * IN2M + 2.0 * HALF, FRAC_PI_2, 50.0) };
            stand(&mut st, 0, 0.0, yaw, 25.0);
            stand(&mut st, 2, gap, if corner { -yaw } else { 0.0 }, depth);
            let old_gap = unit_gap_in(&st, 0, 2, BASES - 1);
            let result = crate::gate::charge_clauses(&st, &board, 0, 2, 12.0, old_gap,
                geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), epoch);
            assert_eq!(result.out_of_band, if epoch < BASES { corner } else { !corner });
        }
    }
}

#[test]
fn bounded_queries_match_the_edge_by_edge_minimum() {
    let (mut st, _, _) = table(BASES);
    for a in [0.0, FRAC_PI_4, -0.31] {
        for b in [a, a + FRAC_PI_2, -1.02, 0.001, 2.85] {
            for disc in [false, true] {
                stand(&mut st, 0, 0.0, a, 50.0);
                stand(&mut st, 2, 0.0, b, 75.0);
                if disc { st.regiment[2] = None; }
                extra(&mut st, 2, [0.12, 0.0, -0.09]);
                for i in -10..=10 {
                    for j in -8..=8 {
                        st.positions[2][0] = [i as f64 * 0.013, 0.0, j as f64 * 0.017];
                        let expected = crate::regiment::gap_in(&st, 0, 2).unwrap();
                        for (u, v) in [(0, 2), (2, 0)] {
                            let pair = RangePair::new(&st, u, v, BASES).unwrap();
                            let actual = pair.gap_in(|_, _| true);
                            assert!((actual - expected).abs() < 1e-10, "{i} {j} {a} {b}: {actual} vs {expected}");
                            for limit in [expected - 1e-7, expected + 1e-7] {
                                assert_eq!(pair.within(limit), expected <= limit);
                            }
                        }
                    }
                }
            }
        }
    }
}

#[test]
fn tiny_turns_preserve_the_inclusive_gap_in_both_directions() {
    let (mut st, _, _) = table(BASES);
    stand(&mut st, 0, 0.0, 0.0, 25.0);
    let check = |st: &State, limit: f64, yaw: f64| {
        let expected = crate::regiment::gap_in(st, 0, 2).unwrap();
        assert!((expected - limit).abs() < 1e-12);
        for (u, v) in [(0, 2), (2, 0)] {
            let pair = RangePair::new(st, u, v, BASES).unwrap();
            let gap = pair.gap_in(|_, _| true);
            assert!((gap - expected).abs() <= 1e-9 && pair.within(limit),
                "{u} to {v}, {:?}, yaw {yaw:e}: {gap} vs {expected}", st.positions[2][0]);
        }
    };
    stand(&mut st, 2, 0.004, 1.01e-14, 25.0);
    st.positions[2][0][2] = 24.0 * IN2M + 0.025;
    check(&st, 24.0, 1.01e-14);

    for quarter in 0..4 {
        for power in -17..=-3 {
            for sign in [-1.0, 1.0] {
                let yaw = quarter as f64 * FRAC_PI_2 + sign * 10_f64.powi(power);
                stand(&mut st, 2, 0.0, yaw, 25.0);
                for limit in [12.0, 18.0, 24.0] {
                    for x in [0.0, 0.0001, -0.004, 0.004, HALF, 0.02499, 0.025, 0.02501, -0.04] {
                        st.positions[2][0] = [x, 0.0, limit * IN2M + 0.025];
                        // Set the gap with the independent corner test, even beyond the corner.
                        for _ in 0..6 {
                            let old = crate::regiment::gap_in(&st, 0, 2).unwrap();
                            st.positions[2][0][2] += (limit - old) * IN2M;
                        }
                        check(&st, limit, yaw);
                    }
                }
            }
        }
    }
}

#[test]
fn negative_range_does_not_include_contact() {
    let (mut st, _, _) = table(BASES);
    for u in [0, 2] { stand(&mut st, u, 0.0, 0.0, 25.0); }
    let pair = RangePair::new(&st, 0, 2, BASES).unwrap();
    assert!(pair.gap_from_in(0, -1e-13, |_| true).is_infinite());
}

#[test]
fn the_nearer_raised_model_counts_for_spells_and_shots() {
    let (mut st, mut units, seams) = table(BASES);
    stand(&mut st, 0, 0.0, FRAC_PI_2, 25.0);
    stand(&mut st, 2, 11.9 * IN2M + 2.0 * HALF, 0.0, 25.0);
    st.positions[2][0][1] = 3.01 * IN2M;
    extra(&mut st, 2, [12.9 * IN2M + 2.0 * HALF, 0.0, 0.0]);
    let bolt = Spell { name: "bolt".into(), status: "modeled".into(), threshold: 1, range_in: 12.0,
        target_count: 1, effect_kind: "damage".into(), effect_hits: 3, needs_los: true, ..Default::default() };
    assert_eq!(best_spell_target(&units, &st, 0, 0, &bolt, &[true; 4], &[(0, 0)], (seams, None)), Some((2, 0)));
    units[0].spells = vec![bolt];
    assert_eq!(sight::sighted_count(&st, &[], &[], 0, 2, 12.0, false, true, None, BASES), 1);
    assert_eq!(caster_group_pairs(&units, &st, 0, seams, None), 1);
    assert!((volley_distance_in(&st, 0, 2, seams) - 11.9).abs() < 1e-10);
}

#[test]
fn a_conduit_above_melee_height_still_lends_its_reach() {
    let (mut st, mut units, seams) = table(BASES);
    stand(&mut st, 0, 0.0, 0.0, 25.0);
    stand(&mut st, 1, 5.9 * IN2M + 2.0 * HALF, 0.0, 25.0);
    stand(&mut st, 2, 10.0 * IN2M + 4.0 * HALF, 0.0, 25.0);
    for u in [1, 2] { st.positions[u][0][1] = 3.01 * IN2M; }
    units[1].spell_conduit = true;
    units[1].spell_conduit_reach_in = 6.0;
    let bolt = Spell { name: "bolt".into(), status: "modeled".into(), threshold: 1, range_in: 5.0,
        target_count: 1, effect_kind: "damage".into(), effect_hits: 3, needs_los: true, ..Default::default() };
    let origins = cast_origins(&units, &st, 0, seams);
    assert_eq!(best_spell_target(&units, &st, 0, 0, &bolt, &[true; 4], &origins, (seams, None)), Some((2, 1)));
    units[0].spells = vec![bolt];
    assert_eq!(caster_group_pairs(&units, &st, 0, seams, None), 1);
}

fn check_preview(st: &State, units: &[UnitStatic], seams: Seams, yes: bool, short: f64) {
    let terrain = Terrain::default();
    let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None,
        charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let roll = crate::activation::step_activation(units, st, "a", &terrain, seams, &t, true);
    let dice = matches!(roll, ActStep::NeedRoll { kind: "attack", .. });
    assert_eq!(dice, yes, "actual attack");
    let (fires, gap, reach) = shot_preview(units, st, 0, 2, &terrain, true, seams);
    assert_eq!(fires, dice, "preview vs dice");
    assert!(((gap - reach).max(0.) - short).abs() < 1e-5);
}

#[test]
fn preview_does_not_arm_the_heroes_host() {
    for sign in [1., -1.] {
        let (mut st, mut units, seams) = table(BASES);
        stand(&mut st, 0, sign * 0.1 * IN2M, FRAC_PI_2, 25.);
        stand(&mut st, 1, -sign * 0.1 * IN2M, FRAC_PI_2, 25.);
        st.positions[1][0][2] = 0.025;
        join(&mut st, 0, 1);
        stand(&mut st, 2, 12. * IN2M + 0.025, 0., 25.);
        units[1].shoot = std::mem::take(&mut units[0].shoot);
        units[1].shoot[0].range = 12;
        check_preview(&st, &units, seams, sign < 0., if sign > 0. { 0.1 } else { 0. });
    }
}

#[test]
fn preview_after_switch_uses_only_this_targets_cut() {
    let (mut st, mut units, seams) = table(BASES);
    stand(&mut st, 0, 0., FRAC_PI_2, 25.);
    stand(&mut st, 2, 21. * IN2M + 0.025, 0., 25.);
    for cut in [false, true, false] {
        let def = &mut units[2].ctx;
        def.ranged_shrouding = cut;
        def.ranged_shroud_name = "Ranged Shrouding";
        def.ranged_shroud_penalty_in = 6.;
        def.ranged_shroud_floor_in = 6.;
        check_preview(&st, &units, seams, !cut, if cut { 3. } else { 0. });
    }
}

#[test]
fn preview_measures_eyes_on_both_ends_of_the_lane() {
    use sight::{SnapModel, SightAsk};
    let small = SnapModel { r: 0.016, w_mm: -32., d_mm: 32., member: 1, ..Default::default() };
    let tall = SnapModel { p: [-0.1, 0., 0.], r: 0.025, w_mm: -50., d_mm: 50., member: 0, ..small };
    let other = SnapModel { p: [0.32, 0., 0.], member: 0, ..small };
    let wall = sight::Blocker { cyl: sight::Cyl { c: [0.16, 0.], r: 0.02, y0: 0., y1: sight::height_in_for_base_mm(40.) * IN2M }, unit: 3, aircraft: false };
    let ask = SightAsk { reach_in: 12., rules_epoch: BASES, ..Default::default() };
    let chain = &[tall, small][..];
    let single = &[other][..];
    for (a,b) in [(chain, single), (single, chain)] {
        assert!(sight::range_pair_in(a, b, &ask, &[], &[wall]).is_infinite());
        assert!(sight::range_pair_in(a, b, &ask, &[], &[]).is_finite());
    }
}

#[test]
fn preview_lender_and_counter_match_tokens_spent_by_the_joined_caster() {
    for sign in [1., -1.] {
        for enemy in [false, true] {
            let (mut st, mut units, mut seams) = table(BASES);
            seams.cast_fold = true;
            stand(&mut st, 0, sign * 0.1 * IN2M, FRAC_PI_2, 25.);
            stand(&mut st, 1, -sign * 0.1 * IN2M, FRAC_PI_2, 25.);
            st.positions[1][0][2] = 0.025;
            join(&mut st, 0, 1);
            stand(&mut st, 2, 6. * IN2M + 0.025, 0., 25.);
            stand(&mut st, 3, 18. * IN2M + 0.025, 0., 25.);
            st.player[3] = st.player[if enemy { 2 } else { 0 }];
            st.owner = st.player.clone();
            st.casts = vec![0, 1, 0, 1];
            for i in [1, 3] {
                units[i].is_caster = true;
                units[i].casts_per_round = 1;
            }
            units[1].spells = vec![Spell { name: "bolt".into(), status: "modeled".into(), threshold: 1,
                range_in: 12., target_count: 1, effect_kind: "damage".into(), effect_hits: 3,
                needs_los: false, ..Default::default() }];
            let pool = if enemy { interference_pool } else { caster_boost_pool };
            let preview = pool(&units, &st, 0, 1, &[true; 4], seams).contains(&(3, 1));
            cast_phase(&units, &mut st, 0, &[true; 4], seams, None);
            assert_eq!(st.casts[1], 0, "the caster spent the price");
            assert_eq!(preview, sign < 0.);
            assert_eq!(preview, st.casts[3] == 0, "counter {enemy} sign {sign}");
        }
    }
}

#[test]
fn preview_and_real_shot_agree_on_small_hero_behind_a_blocker() {
    for shooting in [true, false] {
        let (mut st, mut units, seams) = table(BASES);
        let (host, hero, single) = if shooting { (0, 1, 2) } else { (2, 3, 0) };
        let wall = if shooting { 3 } else { 1 };
        let side = if shooting { 1. } else { -1. };
        stand(&mut st, host, -0.10 * side, FRAC_PI_2, 50.);
        stand(&mut st, hero, 0., FRAC_PI_2, 32.);
        join(&mut st, host, hero);
        stand(&mut st, single, side * 0.32, FRAC_PI_2, 32.);
        stand(&mut st, wall, side * 0.16, 0., 40.);
        units[0].shoot[0].range = 12;
        if shooting { units[hero].shoot = std::mem::take(&mut units[0].shoot); }
        check_preview(&st, &units, seams, false, 0.);
        st.positions[wall][0][2] = 0.2;
        check_preview(&st, &units, seams, true, 0.);
    }
}

fn check_rifle_split(st: &State, units: &[UnitStatic], seams: Seams, other: usize, yes: bool) {
    for split in [None, Some(vec![split_shot("a", "rifle", "b"), split_shot("a", "pistol", st.key(other))])] {
        let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: split.clone(),
            charge: None, no_step: true, no_defender_step: false, teleport: None }];
        let (_, shots, _) = volley_shots_detail(units, st, "a", &Terrain::default(), seams, &t, true);
        let rifle = shots.iter().any(|s| s.attacks == 4);
        assert_eq!(rifle, yes, "actual rifle, split={}, {shots:?}", split.is_some());
        if split.is_some() {
            assert!(shots.iter().any(|s| s.attacks == 1), "second target {shots:?}");
        }
    }
    assert_eq!(shot_preview(units, st, 0, 2, &Terrain::default(), true, seams).0, yes, "preview");
}

#[test]
fn split_rifle_reaches_the_turned_corner() {
    let (mut st, mut units, seams) = table(BASES);
    stand(&mut st, 0, 0., FRAC_PI_2, 25.);
    stand(&mut st, 2, 13.1 * IN2M, FRAC_PI_4, 25.);
    stand(&mut st, 3, 5. * IN2M, 0., 25.);
    st.positions[3][0][2] = 3. * IN2M;
    units[0].shoot[0].range = 12;
    units[0].shoot.push(ShootProfile { name: "pistol".into(), attacks: 1, count: 1, range: 6, ..Default::default() });
    assert!((unit_gap_in(&st, 0, 2, BASES) - 11.91).abs() < 0.01);
    check_rifle_split(&st, &units, seams, 3, true);
}

#[test]
fn ordinary_and_split_preview_redirect_to_the_last_hero() {
    let (mut st, mut units, seams) = table(BASES);
    stand(&mut st, 0, 0., FRAC_PI_2, 25.);
    stand(&mut st, 3, 21. * IN2M + 0.025, 0., 25.);
    join(&mut st, 2, 3);
    let def = &mut units[3].ctx;
    def.ranged_shrouding = true;
    def.ranged_shroud_name = "Ranged Shrouding";
    def.ranged_shroud_penalty_in = 4.;
    def.ranged_shroud_floor_in = 6.;
    units[0].shoot.push(ShootProfile { name: "pistol".into(), attacks: 1, count: 1, range: 6, ..Default::default() });
    st.player[1] = st.player[2];
    stand(&mut st, 1, 5. * IN2M, 0., 25.);
    st.positions[1][0][2] = 3. * IN2M;
    check_rifle_split(&st, &units, seams, 1, false);
    check_preview(&st, &units, seams, false, 1.);
}

fn small_host(shooting: bool) -> (State, Vec<UnitStatic>, Seams, usize) {
    let (mut st, mut units, seams) = table(BASES);
    let (host, hero, single, wall, side) = if shooting { (0, 1, 2, 3, 1.) } else { (2, 3, 0, 1, -1.) };
    stand(&mut st, host, 0., FRAC_PI_2, 32.);
    stand(&mut st, hero, -0.10 * side, FRAC_PI_2, 50.);
    join(&mut st, host, hero);
    stand(&mut st, single, side * 0.32, FRAC_PI_2, 32.);
    stand(&mut st, wall, side * 0.16, 0., 40.);
    st.player[wall] = st.player[0];
    units[0].shoot[0].range = 12;
    (st, units, seams, wall)
}

#[test]
fn small_host_cannot_borrow_height_for_shots() {
    for shooting in [true, false] {
        let (mut st, units, seams, wall) = small_host(shooting);
        check_preview(&st, &units, seams, false, 0.);
        st.positions[wall][0][2] = 0.2;
        check_preview(&st, &units, seams, true, 0.);
    }
}

#[test]
fn small_host_cannot_borrow_height_for_spells() {
    for casting in [true, false] {
        let (mut st, mut units, seams, wall) = small_host(casting);
        units[0].spells = vec![Spell { name: "bolt".into(), status: "modeled".into(), threshold: 1,
            range_in: 12., target_count: 1, effect_kind: "damage".into(), effect_hits: 3,
            needs_los: true, ..Default::default() }];
        let terrain = Terrain::default();
        assert_eq!(caster_group_pairs(&units, &st, 0, seams, Some(&terrain)), 0);
        st.positions[wall][0][2] = 0.2;
        assert_eq!(caster_group_pairs(&units, &st, 0, seams, Some(&terrain)), 1);
    }
}

#[test]
fn snapshot_aim_passes_the_blocked_hero_for_a_clear_enemy() {
    use sight::{SnapModel, SightAsk};
    let small = SnapModel { r: 0.016, w_mm: -32., d_mm: 32., ..Default::default() };
    let hero = SnapModel { p: [0.30, 0., 0.], member: 1, ..small };
    let tall = SnapModel { p: [0.43, 0., 0.], r: 0.025, w_mm: -50., d_mm: 50., ..small };
    let clear = SnapModel { p: [0.29, 0., 0.15], ..small };
    let wall = sight::Blocker { cyl: sight::Cyl { c: [0.15, 0.], r: 0.02, y0: 0., y1: sight::height_in_for_base_mm(40.) * IN2M }, unit: 3, aircraft: false };
    let ask = SightAsk { reach_in: 12., rules_epoch: BASES, ..Default::default() };
    let candidates = [&[tall, hero][..], &[clear][..]];
    let pick = |walls: &[sight::Blocker]| candidates.iter().position(|target|
        sight::sighted_in_snapshot(&[small], target, &ask, &[], walls, |_| false, None) > 0);
    assert_eq!(pick(&[wall]), Some(1));
    assert_eq!(pick(&[]), Some(0));
}
