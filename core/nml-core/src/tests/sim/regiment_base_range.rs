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
        let (mut st, _, _) = table(epoch);
        stand(&mut st, 0, 0.0, FRAC_PI_4, 25.0);
        for gap in [12.0, 11.99, 12.01] {
            stand(&mut st, 2, gap * IN2M + 2.0 * HALF * SQRT_2, -FRAC_PI_4, 25.0);
            let extra = if epoch < BASES { 2.0 * HALF * (SQRT_2 - 1.0) / IN2M } else { 0.0 };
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
