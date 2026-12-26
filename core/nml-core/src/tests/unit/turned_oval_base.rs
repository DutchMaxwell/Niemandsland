//! `PENDING_EPOCH_TURNED_OVAL_BASE`: an oval base is measured the way it stands. GF/AoF Advanced Rulebook v3.6.0 p.5,
//! Measuring Distances: distances run "from/to the closest point of their bases". Godot's `rotation.y` = t takes the base's own +z to
//! (sin t, cos t) on the table (x, z); below the epoch the base was measured at the opposite turn. Every reader that gets
//! a live facing: the shared gap, shots in reach, the Scout gap of a deployment, its finish. A 70 x 105 mm base.
use crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE as NEW;
use crate::deployment::{block_too_close, deploy_break, settle_shape_geoms, DeployArea, DeployBreak, JudgedBase, ModelShape, UnitSpec};
use crate::geom::{base_turn, footprint_gap_m, Footprint};
use crate::sight::{sighted_in_snapshot, SightAsk, SnapModel};
use crate::IN2M;

const OLD: u32 = NEW - 1;
const SHORT_M: f64 = 0.035;
const LONG_M: f64 = 0.0525;
const FOOT_M: f64 = 0.016;

/// Where the base's long end points on the table, (x, z), when the model stands at `deg`.
fn long_end(deg: f64) -> [f64; 2] {
    [deg.to_radians().sin(), deg.to_radians().cos()]
}

/// The gap in metres from the oval at the origin, standing at `deg`, to a 32 mm base whose centre is 0.3 m away along `dir`.
fn gap_m(deg: f64, dir: [f64; 2], epoch: u32) -> f64 {
    let oval = Footprint::Oval { sx: SHORT_M, sz: LONG_M, yaw: base_turn(deg.to_radians() as f32, epoch) };
    footprint_gap_m([0.0; 3], oval, [(0.3 * dir[0]) as f32, 0.0, (0.3 * dir[1]) as f32], Footprint::Round(FOOT_M))
}

/// Toward its long end an oval reaches half its long axis, a quarter turn from there half its short one. RED: the
/// opposite turn, which at 45 degrees swaps the two.
#[test]
fn an_oval_reaches_farthest_where_its_long_end_points() {
    for deg in [30.0, 45.0, -60.0, 120.0, 200.0] {
        let (along, across) = (long_end(deg), long_end(deg + 90.0));
        assert!((gap_m(deg, along, NEW) - (0.3 - LONG_M - FOOT_M)).abs() < 1e-6, "{deg}: {}", gap_m(deg, along, NEW));
        assert!((gap_m(deg, across, NEW) - (0.3 - SHORT_M - FOOT_M)).abs() < 1e-6, "{deg}: {}", gap_m(deg, across, NEW));
        assert_eq!(gap_m(deg, along, OLD), gap_m(-deg, along, NEW), "{deg}: below the epoch the opposite turn, bit for bit");
        assert!(gap_m(deg, along, OLD) - gap_m(deg, along, NEW) > 0.005, "{deg}");
    }
    assert!((gap_m(45.0, long_end(45.0), OLD) - (0.3 - SHORT_M - FOOT_M)).abs() < 1e-6, "17.5 mm too far");
}

/// A base that stands along a table axis measures the same on both sides of the epoch.
#[test]
fn a_base_along_the_table_axes_measures_as_before() {
    for deg in [0.0, 90.0, 180.0, 270.0] {
        for dir in [[1.0, 0.0], [0.0, 1.0], [0.6, 0.8], [-0.8, 0.6]] {
            assert!((gap_m(deg, dir, NEW) - gap_m(deg, dir, OLD)).abs() < 1e-7, "{deg} {dir:?}");
        }
    }
}

/// Who Can Shoot: a target whose long end points at the shooter is in reach by that end, 11.8" away; at the opposite turn
/// it was 12.5".
#[test]
fn a_turned_target_is_in_reach_by_its_near_end() {
    let away = 11.8 * IN2M + FOOT_M + LONG_M;
    let dir = long_end(45.0);
    let model = |p: [f64; 3], r: f64| SnapModel { p, r, ..SnapModel::default() };
    let target = SnapModel { w_mm: 70.0, d_mm: 105.0, yaw: std::f32::consts::FRAC_PI_4, ..model([away * dir[0], 0.0, away * dir[1]], SHORT_M.hypot(LONG_M)) };
    let hits = |rules_epoch: u32| {
        let ask = SightAsk { reach_in: 12.0, rules_epoch, ..SightAsk::default() };
        sighted_in_snapshot(&[model([0.0; 3], FOOT_M)], &[target], &ask, &[], &[], |_| false, None)
    };
    assert_eq!((hits(NEW), hits(OLD)), (1, 0));
}

/// Placed by hand, a Scout's gap runs to the enemy oval's real edge, and so does the inch of a regiment's joined Hero on a
/// loose base (`block_too_close`, which asks no epoch of its own: it reads every base as it stands).
#[test]
fn the_scout_gap_and_a_heros_inch_run_to_the_turned_edge() {
    let dir = long_end(45.0);
    let base = |x: f64, z: f64| JudgedBase { pos: (x, z), radius: FOOT_M, oval: false, semi_x: 0.0, semi_z: 0.0, yaw: 0.0, square: false };
    let enemy = JudgedBase { oval: true, semi_x: SHORT_M, semi_z: LONG_M, yaw: std::f32::consts::FRAC_PI_4, ..base(0.0, 0.0) };
    let gap = |away_in: f64, epoch: u32| {
        let away = away_in * IN2M + FOOT_M + LONG_M;
        match deploy_break(&[base(away * dir[0], away * dir[1])], true, &[enemy], &DeployArea::Custom, epoch) {
            Some(DeployBreak::ScoutGap { gap_in, .. }) => gap_in,
            _ => f64::INFINITY,
        }
    };
    let extra_in = (LONG_M - SHORT_M) / IN2M;
    assert!((gap(1.0, NEW) - 1.0).abs() < 1e-5 && (gap(1.0, OLD) - 1.0 - extra_in).abs() < 1e-5, "{} {}", gap(1.0, NEW), gap(1.0, OLD));
    let away = 0.9 * IN2M + FOOT_M + LONG_M;
    let close = block_too_close(&[base(away * dir[0], away * dir[1])], &[enemy]);
    assert!(matches!(close, Some(DeployBreak::TooClose { gap_in, other: 0 }) if (gap_in - 0.9).abs() < 1e-5), "{close:?}");
}

/// The deployment's finish holds every base at the turn the epoch measures it at.
#[test]
fn the_deployment_finish_reads_the_same_turn() {
    let spec = UnitSpec { facing_rad: 0.7, model_shapes: vec![ModelShape { is_oval: true, w_mm: 70, d_mm: 105, tough: 1, n: 2 }], ..UnitSpec::default() };
    let yaws = |epoch: u32| settle_shape_geoms(&spec, epoch).iter().map(|g| g.yaw).collect::<Vec<_>>();
    assert_eq!((yaws(NEW), yaws(OLD)), (vec![0.7; 2], vec![-0.7; 2]));
}
