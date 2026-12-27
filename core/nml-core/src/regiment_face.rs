//! AoF: Regiments, the computer's turn toward the nearest living enemy, after a melee or while a Shaken block recovers.
//! A free choice of the core (ADR 0001); its legality is `post_melee_block::turned`'s.

use crate::regiment::{block, rects_gap_m};
use crate::regiment_move::{standing_rects, Pose};
use crate::sim::post_melee_block::turned;
use crate::state::State;
use crate::terrain::Terrain;
use crate::Seams;

/// The pose of unit `u` turned toward its nearest living enemy, at most `limit_deg` degrees; `None` without an enemy,
/// when it faces that enemy already, or when the turn would not end on a legal place.
pub(crate) fn face_nearest(state: &State, u: usize, name: &str, limit_deg: f64, seams: Seams, terrain: &Terrain) -> Option<Pose> {
    let b = block(state, u)?;
    let own = standing_rects(state, u);
    let foe = (0..state.units())
        .filter(|&v| state.player[v] != state.player[u] && state.alive[v] > 0 && !state.dormant[v] && !state.positions[v].is_empty())
        .min_by(|&x, &y| rects_gap_m(&own, state, x).total_cmp(&rects_gap_m(&own, state, y)))?;
    let n = state.positions[foe].len() as f64;
    let at = state.positions[foe].iter().fold([0.0; 2], |m, p| [m[0] + p[0] / n, m[1] + p[2] / n]);
    let wanted = (at[0] - b.centre[0]).atan2(at[1] - b.centre[2]);
    let limit = limit_deg.to_radians();
    let turn = ((wanted - b.facing_rad + std::f64::consts::PI).rem_euclid(std::f64::consts::TAU) - std::f64::consts::PI).clamp(-limit, limit);
    if turn.abs() < 1e-6 {
        return None;
    }
    let facing_rad = b.facing_rad + turn;
    turned(state, u, name, facing_rad, seams, terrain).ok()?;
    Some(Pose { centre: b.centre, facing_rad })
}
