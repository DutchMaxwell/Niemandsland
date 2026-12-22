//! AoF: Regiments block mover (Advanced Rules v3.6.1, pp.7-8, General Movement), behind `PENDING_EPOCH_AOFR_BLOCK_MOVE`:
//! `plain_move`'s answer for a unit with a block. The block turns toward the goal (one pivot of up to 90 degrees) and moves
//! straight ahead up to its band; when the block check (`regiment_move::check`) refuses that end pose (another unit in
//! the way, or the 1" gap), the leg shortens in even steps down to a turn in place, and the block holds when no step
//! passes. Every host model lands in its slot of the end pose (`regiment::slot_offsets`), joined Heroes ride the rigid
//! frame, and the landing carries the new pose. The pose choice is ours (a free choice of the core); legality is the
//! check's. Terrain is read through the trails (`placed_landing`: Dangerous ground), not yet as a refusal.
use std::f64::consts::FRAC_PI_2;

use super::step::{movers_of, placed_landing, Landing};
use crate::geom::V3;
use crate::regiment::{self, Block};
use crate::regiment_move::{check, Mode, Pose};
use crate::state::State;
use crate::terrain::Terrain;
use crate::IN2M;

/// Our number of even steps between the full leg and a turn in place when the check refuses the end pose.
const SHORTEN_STEPS: usize = 8;
/// Our slack (metres) for "the goal is the block's own centre": no turn and no leg.
const AT_GOAL_M: f64 = 1e-6;
/// Our slack (metres) for a slot end that differs from the rigid end: the trail gains a last step to the slot.
const SLOT_STEP_M: f64 = 0.0005;

/// The block move of unit `si` toward `dest` (world metres) within `band_in` inches, or `None` without a block. A Hero
/// joined to a regiment stands in its block (Heroes & Units with Mixed Base Sizes), so the block always carries its joined
/// Heroes, whatever the older `hero_attach` fold says: `check` judges the pose with them, and they land with it.
pub(crate) fn block_landing(state: &State, t: &Terrain, si: usize, dest: V3, band_in: f64, rules_epoch: u32) -> Option<Landing> {
    let b = regiment::block(state, si)?;
    let (dx, dz) = (f64::from(dest[0]) - b.centre[0], f64::from(dest[2]) - b.centre[2]);
    let turn = if dx.hypot(dz) <= AT_GOAL_M {
        0.0
    } else {
        // Godot's facing: local +Z ahead is (sin, cos) in world (x, z)
        let d = dx.atan2(dz) - b.facing_rad;
        d.sin().atan2(d.cos()).clamp(-FRAC_PI_2, FRAC_PI_2)
    };
    let facing_rad = b.facing_rad + turn;
    let (s, c) = facing_rad.sin_cos();
    let reach_m = (dx * s + dz * c).clamp(0.0, band_in.max(0.0) * IN2M);
    let name = &state.profile(si).name;
    let step = (0..=SHORTEN_STEPS).rev().find_map(|k| {
        let d = reach_m * k as f64 / SHORTEN_STEPS as f64;
        let to = Pose { centre: [b.centre[0] + s * d, b.centre[1], b.centre[2] + c * d], facing_rad };
        check(state, si, name, to, Mode::Advance, band_in).ok()
    });
    let mut placed = state.clone();
    let mut trails = Vec::new();
    if let Some(mv) = step {
        let to = Block { centre: mv.path.to.centre, facing_rad: mv.path.to.facing_rad, ..b };
        let (w, d) = regiment::base_m(state, si);
        let slots = regiment::slot_offsets(&vec![[w, d]; state.positions[si].len()], usize::from(b.frontage));
        // `check` moves the host's models, then its joined Heroes': the order `movers_of` lists them in
        for ((m, rigid), legs) in movers_of(state, si).iter().zip(&mv.placed).zip(&mv.legs) {
            let end = if m.unit == si { let p = to.to_world(slots[m.model]); [p[0], rigid[1], p[2]] } else { *rigid };
            // the walked route: the start, the end of each leg, and a last step into the slot when the rigid end is not it
            let here = state.positions[m.unit][m.model];
            let mut trail: Vec<[f64; 2]> = std::iter::once([here[0], here[2]]).chain(legs.iter().map(|l| l[1])).collect();
            let last = trail[trail.len() - 1];
            if (last[0] - end[0]).hypot(last[1] - end[2]) > SLOT_STEP_M {
                trail.push([end[0], end[2]]);
            }
            placed.positions[m.unit][m.model] = end;
            trails.push(trail);
        }
        let pose = placed.regiment[si].as_mut().expect("a block has a pose");
        pose.facing_rad = to.facing_rad;
        pose.anchor = { let a = to.to_world([0.0, b.half_extents[1]]); [a[0], pose.anchor[1], a[2]] };
    }
    let mut land = placed_landing(&placed, si, t, &trails, band_in, true, rules_epoch);
    land.pose = placed.regiment[si].map(|p| (si, p));
    Some(land)
}
