//! AoF: Regiments block movement on the board's XZ plane (Advanced Rules v3.6.1, pp.7-8).
//! This solves for a path between two poses. Terrain, landing and Charge alignment are separate checks.

use crate::{regiment::Block, IN2M};

/// Block centre in world metres and Godot facing in radians (local +Z ahead).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pose {
    pub centre: [f64; 3],
    pub facing_rad: f64,
}

impl From<&Block> for Pose {
    fn from(block: &Block) -> Self {
        Self { centre: block.centre, facing_rad: block.facing_rad }
    }
}

/// The declared action, before any Charge alignment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Hold,
    Advance,
    Rush,
    Charge,
}

/// Effective action band in inches, including Musician, Fast and Slow (Advanced Rules pp.15-17).
/// Pass a plain number for an unrestricted block. Immobile takes precedence over Cumbersome (p.16).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Band {
    Normal(f64),
    Cumbersome(f64),
    Immobile,
}

impl From<f64> for Band {
    fn from(inches: f64) -> Self {
        Self::Normal(inches)
    }
}

/// The centre travels from `from` to `pivot_m` (world metres), turns by `turn_rad` and travels to `to`.
/// Either leg can be empty. A straight move puts the pivot at the end.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BlockPath {
    pub from: Pose,
    pub pivot_m: [f64; 3],
    pub to: Pose,
    pub turn_rad: f64,
    pub distance_in: f64,
}

/// Why no legal path reaches the requested pose.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    InvalidInput,
    Immobile,
    Cumbersome,
    HoldTranslation,
    PivotLimit,
    AheadOnly(Mode),
    NotStraight,
    HalfMove,
    BeyondBand,
}

// AoF: Regiments Advanced Rules v3.6.1 p.8. The shortest signed turn already bounds Hold to a half-turn.
pub(crate) const MOVE_TURN_RAD: f64 = std::f64::consts::FRAC_PI_2;
const SIDE_OR_BACK: f64 = 0.5;

// Two poses can each have rounded through a Godot Vector3 (f32) at the table boundary.
const EPS_M: f64 = 2.0 * f32::EPSILON as f64;
const EPS_RAD: f64 = 2.0 * f32::EPSILON as f64;
const EPS_IN: f64 = EPS_M / IN2M;

/// Find a legal pair of straight legs with at most one centre pivot. Each leg uses the same
/// direction relative to the block. The band and total distance are in inches.
pub fn decompose(from: Pose, to: Pose, mode: Mode, band_in: impl Into<Band>) -> Result<BlockPath, Refusal> {
    use Mode::*;
    use Refusal::*;
    let band = match band_in.into() {
        Band::Immobile if mode != Hold => return Err(Immobile),
        Band::Immobile => 0.0,
        Band::Cumbersome(_) if matches!(mode, Rush | Charge) => return Err(Cumbersome),
        Band::Normal(n) | Band::Cumbersome(n) => n,
    };
    let [x, y, z] = from.centre;
    let (dx, dz) = (to.centre[0] - x, to.centre[2] - z);
    let delta = to.facing_rad - from.facing_rad;
    if ![dx, dz, y, to.centre[1], delta, band].into_iter().all(f64::is_finite) || band < 0.0 {
        return Err(InvalidInput);
    }
    let (sin, cos) = delta.sin_cos();
    let turn_rad = sin.atan2(cos);
    let path = |pivot_m, distance_in| BlockPath { from, pivot_m, to, turn_rad, distance_in };
    if mode == Hold {
        return if dx.hypot(dz) <= EPS_M { Ok(path(from.centre, 0.0)) } else { Err(HoldTranslation) };
    }
    if turn_rad.abs() > MOVE_TURN_RAD + EPS_RAD {
        return Err(PivotLimit);
    }

    let solve = |fx: f64, fz: f64| {
        // Project displacement onto the travel direction and its left normal. The first leg
        // contributes nothing across, so across = second * sin(turn) fixes the pivot.
        let across = dx * fz - dz * fx;
        let along = dx * fx + dz * fz;
        let second = if across.abs() <= EPS_M {
            0.0
        } else if sin.abs() <= EPS_RAD {
            return None;
        } else {
            across / sin
        };
        let first = along - second * cos;
        if first < -EPS_M || second < -EPS_M {
            return None;
        }
        let first = first.max(0.0);
        let pivot = [x + first * fx, y, z + first * fz];
        Some(path(pivot, (first + second.max(0.0)) / IN2M))
    };
    let (s, c) = from.facing_rad.sin_cos();
    if let Some(ahead) = solve(s, c) {
        return if ahead.distance_in <= band + EPS_IN { Ok(ahead) } else { Err(BeyondBand) };
    }
    if mode != Advance {
        return Err(AheadOnly(mode));
    }
    // Back, left or right for the entire Advance. Halve the effective band once for both legs.
    let other = solve(-s, -c).or_else(|| solve(c, -s)).or_else(|| solve(-c, s)).ok_or(NotStraight)?;
    if other.distance_in > band * SIDE_OR_BACK + EPS_IN {
        return Err(HalfMove);
    }
    Ok(other)
}

#[cfg(test)]
mod tests {
    use super::{decompose, Band, Block, BlockPath, Mode::*, Pose, Refusal::*, IN2M};
    use crate::activation::{registry_move_bands, simulation_bands, PrintedMovement};

    fn pose(x_in: f64, z_in: f64, facing_deg: f64) -> Pose {
        Pose { centre: [x_in * IN2M, 0.0, z_in * IN2M], facing_rad: facing_deg.to_radians() }
    }

    fn check_path(path: BlockPath, from: Pose, to: Pose, pivot_in: [f64; 2], turn_deg: f64, distance_in: f64) {
        let [x, z] = pivot_in;
        assert_eq!((path.from, path.to), (from, to));
        for (actual, expected) in path.pivot_m.into_iter().zip([x * IN2M, from.centre[1], z * IN2M]) {
            assert!((actual - expected).abs() < 1e-9, "pivot {path:?}, expected {pivot_in:?} inches");
        }
        assert!((path.turn_rad.to_degrees() - turn_deg).abs() < 1e-9, "{path:?}");
        assert!((path.distance_in - distance_in).abs() < 1e-9, "{path:?}");
    }

    // AoF: Regiments Advanced Rules v3.6.1 pp.7-8, 15-17. Use the same effective bands as the table.
    #[test]
    fn mode_table() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let rules = reg.rules_for("aofr");
        let entry = |name: &str| rules.lookup("goblins", name).unwrap().clone();
        let bands = |name: &str| {
            registry_move_bands(
                PrintedMovement::default(),
                [(name.to_string(), entry(name))],
                0,
                0,
                crate::acts::CURRENT_RULES_EPOCH,
                [0, 0],
                |_| None,
            )
            .bands
            .map(|v| v as f64)
        };
        let [fast, fast_rush, _] = bands("Fast");
        let [slow, _, slow_charge] = bands("Slow");
        let bonus = crate::unit::musician_move_bonus_in(&["Musician".into()], false, &entry("Musician"));
        let [musician, _, _] = simulation_bands(crate::state::Bands::default(), bonus).unwrap();

        let start = pose(0.0, 0.0, 0.0);
        // Mode, effective inches, end pose, then either (pivot in inches, total inches) or the refusal.
        let cases = [
            (Hold, 0.0, pose(0.0, 0.0, 150.0), Ok(([0.0, 0.0], 0.0))),
            (Hold, 0.0, pose(0.0, 1.0, 0.0), Err(HoldTranslation)),
            (Advance, 6.0, pose(1.5 * 3f64.sqrt(), 4.5, 60.0), Ok(([0.0, 3.0], 6.0))),
            (Advance, 6.0, pose(4.0, 0.0, 0.0), Err(HalfMove)),
            (Advance, musician, pose(-3.5, 0.0, 0.0), Ok(([-3.5, 0.0], 3.5))),
            (Advance, fast, pose(0.0, -4.0, 0.0), Ok(([0.0, -4.0], 4.0))),
            (Advance, slow, pose(0.0, -2.01, 0.0), Err(HalfMove)),
            (Rush, 12.0, pose(2.0, 0.0, 0.0), Err(AheadOnly(Rush))),
            (Rush, fast_rush, pose(-16.0, 0.0, -90.0), Ok(([0.0, 0.0], 16.0))),
            (Charge, 12.0, pose(0.0, -1.0, 0.0), Err(AheadOnly(Charge))),
            (Charge, slow_charge, pose(0.0, 8.0, 90.0), Ok(([0.0, 8.0], 8.0))),
            (Charge, slow_charge, pose(0.0, 8.01, 0.0), Err(BeyondBand)),
        ];
        for (mode, band, to, expected) in cases {
            let result = decompose(start, to, mode, band);
            match expected {
                Ok((pivot, distance)) => {
                    check_path(result.unwrap(), start, to, pivot, to.facing_rad.to_degrees(), distance)
                }
                Err(why) => assert_eq!(result, Err(why), "{mode:?} to {to:?}"),
            }
        }
    }

    #[test]
    fn advance_cannot_pivot_out_and_back() {
        // A diagonal displacement with the original facing needs at least two pivots.
        assert_eq!(decompose(pose(0.0, 0.0, 0.0), pose(1.0, 2.0, 0.0), Advance, 6.0), Err(NotStraight));
    }

    #[test]
    fn both_legs_count_and_the_moving_pivot_is_limited() {
        let start = pose(0.0, 0.0, 0.0);
        // The chord fits 6 inches, the two legs total 7.
        assert_eq!(decompose(start, pose(4.0, 3.0, 90.0), Advance, 6.0), Err(BeyondBand));
        for mode in [Advance, Rush, Charge] {
            assert_eq!(decompose(start, pose(0.0, 1.0, -91.0), mode, 12.0), Err(PivotLimit));
        }
    }

    #[test]
    fn sideways_pivot_keeps_the_same_side_and_shares_the_half_band() {
        let start = pose(0.0, 0.0, 0.0);
        let end = pose(1.0, 2.0, -90.0);
        check_path(decompose(start, end, Advance, 6.0).unwrap(), start, end, [1.0, 0.0], -90.0, 3.0);
        assert_eq!(decompose(start, end, Advance, 5.0), Err(HalfMove));
    }

    #[test]
    fn pivot_uses_the_block_centre_and_crosses_the_yaw_seam() {
        let block = Block {
            centre: [8.0 * IN2M, 0.1, -4.0 * IN2M],
            facing_rad: 135f64.to_radians(),
            frontage: 5,
            start_frontage: 5,
            half_extents: [0.0625, 0.025],
        };
        let start = Pose::from(&block);
        let mut end = pose(7.0, -7.0, -135.0);
        end.centre[1] = 0.1;
        let path = decompose(start, end, Charge, 12.0).unwrap();
        check_path(path, start, end, [9.0, -5.0], 90.0, 3.0 * 2f64.sqrt());
    }

    // AoF: Regiments Advanced Rules v3.6.1 p.16.
    #[test]
    fn immobile_only_holds_and_cumbersome_can_still_advance() {
        let start = pose(0.0, 0.0, 0.0);
        let turn = pose(0.0, 0.0, 180.0);
        let step = pose(0.0, 1.0, 0.0);
        for band in [Band::Immobile, Band::Cumbersome(6.0)] {
            check_path(decompose(start, turn, Hold, band).unwrap(), start, turn, [0.0, 0.0], 180.0, 0.0);
        }
        assert_eq!(decompose(start, step, Hold, Band::Immobile), Err(HoldTranslation));
        for mode in [Advance, Rush, Charge] {
            assert_eq!(decompose(start, start, mode, Band::Immobile), Err(Immobile));
        }
        let path = decompose(start, step, Advance, Band::Cumbersome(6.0)).unwrap();
        check_path(path, start, step, [0.0, 1.0], 0.0, 1.0);
        for mode in [Rush, Charge] {
            assert_eq!(decompose(start, step, mode, Band::Cumbersome(12.0)), Err(Cumbersome));
        }
    }

    #[test]
    fn invalid_inputs_cannot_bypass_limits() {
        let start = pose(0.0, 0.0, 0.0);
        for band in [-1.0, f64::NAN, f64::INFINITY] {
            assert_eq!(decompose(start, start, Advance, band), Err(InvalidInput));
        }
        assert_eq!(decompose(start, pose(f64::NAN, 0.0, 0.0), Hold, 0.0), Err(InvalidInput));
        assert_eq!(decompose(start, pose(0.0, 0.0, f64::INFINITY), Rush, 12.0), Err(InvalidInput));
    }

    #[test]
    fn exact_rush_at_table_precision() {
        // Godot Vector3 stores the world position and yaw as f32.
        let mut start = pose(0.0, 0.0, 90.0);
        let mut end = pose(12.0, 0.0, 180.0);
        start.facing_rad = start.facing_rad as f32 as f64;
        end.facing_rad = end.facing_rad as f32 as f64;
        end.centre[0] = end.centre[0] as f32 as f64;
        assert!(decompose(start, end, Rush, 12.0).is_ok());
    }
}
