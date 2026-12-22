//! AoF: Regiments block mover (Advanced Rules v3.6.1, pp.7-8, General Movement), behind `PENDING_EPOCH_AOFR_BLOCK_MOVE`:
//! `plain_move`'s answer for a unit with a block. The block turns toward the goal (one pivot of up to 90 degrees) and moves
//! straight ahead up to its band; when the block check (`regiment_move::check`) refuses that end pose (another unit in
//! the way, or the 1" gap), or its terrain does (`regiment_terrain::block_terrain`: the reading of the player's drop, with
//! Difficult capping the whole move at 6"), the leg shortens in even steps down to a turn in place, and the block holds
//! when no step passes. Every host model lands in its slot of the end pose (`regiment::slot_offsets`), joined Heroes ride the rigid
//! frame, and the landing carries the new pose. The pose choice is ours (a free choice of the core); legality is the
//! check's. A model's trail is the straight leg from where it stands after the pivot: the pivot costs no distance and
//! ignores terrain, and a turn in place walks nothing. Dangerous ground is read through the trails (`placed_landing`).
use super::step::{movers_of, placed_landing, Landing, DIFFICULT_MOVE_CAP_IN};
use crate::geom::V3;
use crate::regiment::{self, Block};
use crate::io::Seams;
use crate::regiment_move::{check, Mode, Pose, MOVE_TURN_RAD};
use crate::regiment_terrain::block_terrain;
use crate::state::State;
use crate::terrain::Terrain;
use crate::IN2M;

/// Our number of even steps between the full leg and a turn in place when the check refuses the end pose.
const SHORTEN_STEPS: usize = 8;
/// Our slack (metres) for "the goal is the block's own centre" (no turn) and "level with it after the turn" (no leg).
const AT_GOAL_M: f64 = 1e-6;
/// Float noise of the walked distance (inches).
const WALK_NOISE_IN: f64 = 1e-3;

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
        d.sin().atan2(d.cos()).clamp(-MOVE_TURN_RAD, MOVE_TURN_RAD)
    };
    let facing_rad = b.facing_rad + turn;
    let (s, c) = facing_rad.sin_cos();
    let ahead_m = dx * s + dz * c;
    let reach_m = if ahead_m <= AT_GOAL_M { 0.0 } else { ahead_m.min(band_in.max(0.0) * IN2M) };
    let name = &state.profile(si).name;
    // the even steps from the full leg down to none, and the longest leg the Difficult cap would allow
    let cap_m = DIFFICULT_MOVE_CAP_IN * IN2M;
    let mut legs: Vec<f64> = (0..=SHORTEN_STEPS).map(|k| reach_m * k as f64 / SHORTEN_STEPS as f64).chain([reach_m.min(cap_m)]).collect();
    legs.sort_by(|a, b| b.total_cmp(a));
    let seams = Seams { rules_epoch, ..Seams::default() };
    let (mut capped, mut stopped) = (false, None);
    let step = legs.into_iter().find_map(|d| {
        let to = Pose { centre: [b.centre[0] + s * d, b.centre[1], b.centre[2] + c * d], facing_rad };
        let mv = check(state, si, name, to, Mode::Advance, band_in).ok()?;
        match block_terrain(state, si, name, seams, t, &mv) {
            Ok(walk) => {
                let walked = walk.walked_in.iter().copied().fold(0.0, f64::max);
                let limit = if walk.difficult { band_in.min(DIFFICULT_MOVE_CAP_IN) } else { band_in };
                if walked <= limit + WALK_NOISE_IN {
                    Some(mv)
                } else {
                    capped |= walk.difficult;
                    None
                }
            }
            Err(why) => {
                stopped.get_or_insert(why);
                None
            }
        }
    });
    let mut placed = state.clone();
    let mut trails = Vec::new();
    if let Some(mv) = &step {
        // this mover turns first: the leg starts where the turned block stands, and the turn itself is walked by nobody
        let [turned, to] = [mv.path.from.centre, mv.path.to.centre].map(|centre| Block { centre, facing_rad: mv.path.to.facing_rad, ..b });
        let (w, d) = regiment::base_m(state, si);
        let slots = regiment::slot_offsets(&vec![[w, d]; state.positions[si].len()], usize::from(b.frontage));
        for m in movers_of(state, si) {
            let here = state.positions[m.unit][m.model];
            let l = if m.unit == si { slots[m.model] } else { b.to_local(here) };
            let (start, end) = (turned.to_world(l), to.to_world(l));
            placed.positions[m.unit][m.model] = [end[0], here[1], end[2]];
            trails.push(if mv.path.distance_in > 0.0 { vec![[start[0], start[2]], [end[0], end[2]]] } else { Vec::new() });
        }
        let pose = placed.regiment[si].as_mut().expect("a block has a pose");
        pose.facing_rad = to.facing_rad;
        pose.anchor = { let a = to.to_world([0.0, b.half_extents[1]]); [a[0], pose.anchor[1], a[2]] };
    }
    let mut land = placed_landing(&placed, si, t, &trails, band_in, true, rules_epoch);
    land.pose = placed.regiment[si].map(|p| (si, p));
    // `check` names the action in its line; `plain_move` does not know whether it runs an Advance or a Rush, so ours does not
    land.notes.lines = step.iter().filter(|mv| mv.path.turn_rad != 0.0).map(|mv| format!("Pivot: {name} turns {:.0} degrees (up to {:.0})",
        mv.path.turn_rad.abs().to_degrees(), MOVE_TURN_RAD.to_degrees())).collect();
    if capped {
        land.notes.lines.push(format!("Difficult Terrain: {name} moves at most {DIFFICULT_MOVE_CAP_IN:.0}\""));
    }
    if let Some(why) = stopped {
        let why = why.strip_prefix(&format!("{name}: ")).unwrap_or(&why).to_string();
        land.notes.lines.push(format!("Terrain: {name} stops short - {why}"));
    }
    Some(land)
}
