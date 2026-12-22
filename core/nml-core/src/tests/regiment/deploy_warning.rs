//! A regiment a player places by hand is judged as one block, warned and allowed. Book: AoF: Regiments Advanced Rules
//! v3.6.1, Deploying Armies, General Movement; spec RG-13. Inches; 25 mm bases, a 6 ft x 4 ft table, the own edge at z = -24.
use crate::acts::CURRENT_RULES_EPOCH;
use crate::deployment::{block_too_close, deploy_break, DeployArea, DeployBreak, JudgedBase};
use crate::objectives::Zone;
use crate::regiment::slot_offsets;
use crate::IN2M;

const HALF_M: f64 = 0.0125;

/// A block of twenty, five files wide, its centre at `[x, z]`, turned by `deg`.
fn block([x, z]: [f64; 2], deg: f64) -> Vec<JudgedBase> {
    let yaw = deg.to_radians();
    let (s, c) = yaw.sin_cos();
    slot_offsets(&[[0.025, 0.025]; 20], 5).iter().map(|&[lx, lz]| JudgedBase {
        pos: (x * IN2M + lx * c + lz * s, z * IN2M - lx * s + lz * c), radius: HALF_M, oval: false, semi_x: HALF_M, semi_z: HALF_M,
        yaw: yaw as f32, square: true,
    }).collect()
}

fn round(x: f64, z: f64, r_m: f64) -> JudgedBase {
    JudgedBase { pos: (x * IN2M, z * IN2M), radius: r_m, oval: false, semi_x: 0.0, semi_z: 0.0, yaw: 0.0, square: false }
}

fn judge(b: &[JudgedBase], area: &DeployArea) -> Option<DeployBreak> {
    deploy_break(b, false, &[], area, CURRENT_RULES_EPOCH)
}

/// Half the depth of a block of twenty: two of its four ranks.
const HALF_DEPTH_IN: f64 = 0.05 / IN2M;

/// The spec's scenario: the back row hangs out of the zone. Turned by 45 degrees the corners decide, not the round radius:
/// a block whose corner stands 12.2" from its edge breaks, one at 11.9" does not. RED: square bases read as round.
#[test]
fn a_block_is_held_to_its_zone_by_the_corners_of_its_bases() {
    let edge = DeployArea::Edge { board_d_in: 48.0, neg_z: true };
    let style = DeployArea::Style(vec![Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [-36, -12]])]);
    let corner_in = (0.0625_f64 + 0.05) * std::f64::consts::FRAC_1_SQRT_2 / IN2M; // the turned block's farthest corner
    for (deg, reach) in [(0.0, HALF_DEPTH_IN), (180.0, HALF_DEPTH_IN), (45.0, corner_in)] {
        let at = |far: f64| block([0.0, -24.0 + far - reach], deg);
        assert_eq!((judge(&at(11.9), &edge), judge(&at(11.9), &style)), (None, None), "{deg}");
        assert!(matches!(judge(&at(12.2), &edge), Some(DeployBreak::PastEdge { far_in, .. }) if (far_in - 12.2).abs() < 1e-6), "{deg}: {:?}", judge(&at(12.2), &edge));
        assert_eq!(judge(&at(12.2), &style), Some(DeployBreak::OutsideZone), "{deg}");
    }
}

/// Closer than 1" to another unit, base edge to base edge: to a second block side by side and corner to corner, and to a
/// round base. The nearest base is named. RED: the gap from centres and round radii.
#[test]
fn a_block_keeps_an_inch_from_other_units() {
    let (me, wide_in) = (block([0.0, -18.0], 0.0), 0.125 / IN2M);
    let near = |b: &[JudgedBase]| block_too_close(&me, b);
    assert_eq!(near(&block([wide_in + 1.01, -18.0], 0.0)), None);
    assert!(matches!(near(&block([wide_in + 0.8, -18.0], 0.0)), Some(DeployBreak::TooClose { gap_in, .. }) if (gap_in - 0.8).abs() < 1e-6));
    let diagonal = |g: f64| block([wide_in + g, -18.0 + 2.0 * HALF_DEPTH_IN + g], 0.0);
    assert_eq!(near(&diagonal(0.75)), None, "1.06 in from corner to corner");
    assert!(matches!(near(&diagonal(0.6)), Some(DeployBreak::TooClose { gap_in, .. }) if (gap_in - 0.6 * 2.0_f64.sqrt()).abs() < 1e-6));
    let r = 0.016;
    let beside = |g: f64| round(wide_in / 2.0 + g + r / IN2M, -18.0, r);
    assert_eq!(near(&[round(20.0, 0.0, r), beside(1.01)]), None);
    let nowhere = round(f64::NAN, 0.0, r); // a model without a place on the table
    assert!(matches!(near(&[nowhere, beside(0.5)]), Some(DeployBreak::TooClose { gap_in, other: 1 }) if (gap_in - 0.5).abs() < 1e-6));
    assert_eq!(near(&[nowhere]), None);
}
