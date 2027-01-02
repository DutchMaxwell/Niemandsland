//! AoF: Regiments block mover (Advanced Rules v3.6.1, pp.7-8, General Movement), behind `PENDING_EPOCH_AOFR_BLOCK_MOVE`:
//! `plain_move`'s answer for a unit with a block. The block turns toward the goal (one pivot of up to 90 degrees) and moves
//! straight ahead up to its band; when the block check (`regiment_move::check`) refuses that end pose (another unit in
//! the way, or the 1" gap), or its terrain does (`regiment_terrain::block_terrain`: the reading of the player's drop, with
//! Difficult capping the whole move at 6"), the leg shortens in even steps down to a turn in place, and the block holds
//! when no step passes. The pose choice is ours (a free choice of the core); legality is the check's.
//!
//! And the Charge of a block, behind `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (p.10, Charge Moves), as `charge_end` answers it: the
//! way into base contact, then the closing pivot and the shuffle, which cost nothing, or the target's own.
//!
//! Every host model lands in its slot of the end pose (`regiment::slot_offsets`), joined Heroes ride the rigid frame, and
//! the landing carries the new pose. A model walks the straight legs only, each from where it stands after the pivot: a
//! pivot costs no distance and ignores terrain, and a turn in place walks nothing. Dangerous ground is read through those
//! legs (`walked_landing`); the plain move and the Charge also refuse terrain.
use super::step::{movers_of, placed_landing, walked_landing, Landing, Mover, DIFFICULT_MOVE_CAP_IN};
use crate::activation::BlockPose;
use crate::geom::V3;
use crate::io::Seams;
use crate::regiment::{self, Arc, Block};
use crate::regiment_move::{charge_end, charge_placed, closing_rects, passage, Band, ChargeEnd, check, stood, BlockMove, Ground, Mode, Pose, MOVE_TURN_RAD};
use crate::regiment_terrain::{block_terrain, may_stand, may_sweep, BlockWalk};
use crate::state::State;
use crate::terrain::{self, Obb, Terrain};
use crate::IN2M;

/// Our number of even steps between the full leg and a turn in place when the check refuses the end pose.
const SHORTEN_STEPS: usize = 8;
/// Our slack (metres) for "the goal is the block's own centre" (no turn) and for a leg that is none.
const AT_GOAL_M: f64 = 1e-6;
/// Float noise of the walked distance (inches).
const WALK_NOISE_IN: f64 = 1e-3;

/// Did the block walk no further than `band_in` inches, or than `cap_in` where Difficult ground holds it up?
fn within_band(walk: &BlockWalk, band_in: f64, cap_in: f64) -> bool {
    let limit = if walk.difficult { band_in.min(cap_in) } else { band_in };
    walk.walked_in.iter().copied().fold(0.0, f64::max) <= limit + WALK_NOISE_IN
}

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
    let first_in = crate::activation::start_step::own_of(state, si, si, rules_epoch);
    let cap_in = DIFFICULT_MOVE_CAP_IN + first_in;
    let cap_m = cap_in * IN2M;
    let mut legs: Vec<f64> = (0..=SHORTEN_STEPS).map(|k| reach_m * k as f64 / SHORTEN_STEPS as f64).chain([reach_m.min(cap_m)]).collect();
    legs.sort_by(|a, b| b.total_cmp(a));
    let seams = Seams { rules_epoch, ..Seams::default() };
    let (mut capped, mut stopped) = (false, None);
    let step = legs.into_iter().find_map(|d| {
        let to = Pose { centre: [b.centre[0] + s * d, b.centre[1], b.centre[2] + c * d], facing_rad };
        let mv = check(state, si, name, to, Mode::Advance, band_in).ok()?;
        match block_terrain(state, si, name, seams, t, &mv, first_in) {
            Ok(walk) if within_band(&walk, band_in, cap_in) => Some((mv, !walk.difficult)),
            Ok(walk) => {
                capped |= walk.difficult;
                None
            }
            Err(why) => {
                stopped.get_or_insert(why);
                None
            }
        }
    });
    // the way that is walked stays out of Difficult ground; only a longer one, which was given up, came to it
    let clear = step.as_ref().is_some_and(|s| s.1);
    let mut landing = match step {
        Some((mv, _)) => land(state, t, si, &b, &mv, (mv.path.to, mv.path.to), band_in, rules_epoch),
        None => {
            let mut held = placed_landing(state, si, t, &[], band_in, true, rules_epoch);
            held.pose = state.regiment[si].map(|p| (si, p));
            held
        }
    };
    if capped {
        let held = format!("moves at most {}", crate::activation::start_step::most(first_in));
        landing.notes.lines.push(("difficult_terrain", format!("Difficult Terrain: {name} {}", if clear { "stops short of it" } else { &held })));
    }
    if let Some(why) = stopped {
        let why = why.strip_prefix(&format!("{name}: ")).unwrap_or(&why);
        landing.notes.lines.push(("terrain", format!("Terrain: {name} stops short - {why}")));
    }
    Some(landing)
}

/// What a block's charge hit: the side of the target's block it stands on, and the pose the target turns to when the
/// charger alone could not close up (`charge_end`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ChargeHit {
    /// The charged unit.
    pub unit: usize,
    pub side: Arc,
    pub target: Option<Pose>,
    /// Where the target stands between the two legs of its own closing (`target` set).
    pub via: Pose,
}

/// The Charge of unit `si` at `ci` within `band_in` inches: `None` without a block, `Err` with the player's reason when no
/// legal way comes into base contact. How it ends is `charge_end`'s answer on the ground the plain move reads too; an
/// Immobile target (p.16) is never moved.
pub(crate) fn block_charge(state: &State, t: &Terrain, si: usize, ci: usize, band_in: f64, rules_epoch: u32) -> Option<Result<Landing, String>> {
    landed(state, t, si, ci, band_in, rules_epoch, |ground, name, holds| charge_end(state, si, ci, name, band_in, holds, ground))
}

/// A player's Charge of unit `si` at `ci`, its block placed at `pose` (spec RG-16c): the same ground, the same search.
/// `None` without a block; `Err` with the player's reason when the place is no end as good as the search's own.
pub(crate) fn placed_charge(state: &State, t: &Terrain, si: usize, ci: usize, pose: &BlockPose, band_in: f64, rules_epoch: u32) -> Option<Result<Landing, String>> {
    let deep = regiment::block(state, si)?.half_extents[1];
    let centred = |a: [f64; 3], facing_rad: f64| {
        let (s, c) = facing_rad.sin_cos();
        Pose { centre: [a[0] - s * deep, a[1], a[2] - c * deep], facing_rad }
    };
    let placed = centred(pose.anchor, pose.facing_rad);
    // the way walked by hand: the Charge goes on from it, as the preview shows it, and the ground under it counts
    let walked = pose.walk.and_then(|(a, facing)| {
        let to = centred(a, facing);
        crate::regiment_move::check(state, si, &state.profile(si).name, to, Mode::Charge, Band::Stepping(1e9)).ok()
    });
    let walked = walked.map(|mv| mv.path);
    landed(state, t, si, ci, band_in, rules_epoch, |ground, name, holds| {
        charge_placed(state, si, ci, name, band_in, holds, &Ground { table: ground.table.clone(), walked, ..*ground }, placed)
    })
}

/// The landing of the charge `ask` finds on the ground the plain move reads.
fn landed(state: &State, t: &Terrain, si: usize, ci: usize, band_in: f64, rules_epoch: u32,
    ask: impl FnOnce(&Ground, &str, bool) -> Result<ChargeEnd, String>) -> Option<Result<Landing, String>> {
    let b = regiment::block(state, si)?;
    Some(with_charge_ground(state, t, si, ci, band_in, rules_epoch, |ground, name, holds| ask(&ground, name, holds)).map(|end| {
        let hit = end.side.map(|side| ChargeHit { unit: ci, side, target: end.target, via: end.via });
        let mut landing = Landing { hit, ..land(state, t, si, &b, &end.approach, (end.via, end.charger), band_in, rules_epoch) };
        if end.held {
            landing.notes.lines.push(("immobile", format!("Immobile: {} does not turn to meet the charge", state.profile(ci).name)));
        }
        // spec RG-15d: a charge that no way brings into contact is still a charge; the log says no melee follows
        if end.target.is_none() && stood(state, si, end.charger).and_then(|there| block_snap(&there, si, ci, rules_epoch)).is_some_and(|snap| snap < 0.0) {
            landing.notes.lines.push(("charge", format!("{}: no way into contact - the charge ends short of {}, no melee", state.profile(si).name, state.profile(ci).name)));
        }
        landing
    }))
}

/// Run a charge search on the same board and per-member terrain rules for previews and landings.
pub(crate) fn with_charge_ground<R>(state: &State, t: &Terrain, si: usize, ci: usize, band_in: f64, rules_epoch: u32,
    ask: impl FnOnce(Ground, &str, bool) -> R) -> R {
    let table = Obb { c: [0.0; 2], he: t.board_in().map(|side| side * 0.5 * IN2M), yaw: 0.0, kind: terrain::NONE, slabs: Vec::new() };
    let printed = state.profile(ci);
    let holds = [&printed.special_rules, &printed.item_grants].into_iter().any(|rules| crate::rules::has_special_rule(rules, "Immobile"));
    let (name, seams) = (&state.profile(si).name, Seams { rules_epoch, ..Seams::default() });
    let strides = |u: usize| state.profile(u).special_rules.iter().any(|r| r == "Strider");
    let first_in = crate::activation::start_step::own_of(state, si, si, rules_epoch);
    let cap_in = DIFFICULT_MOVE_CAP_IN + first_in;
    let way = |mv: &BlockMove| {
        let walk = block_terrain(state, si, name, seams, t, mv, first_in)?;
        let far = || if walk.difficult { format!("more than {} through Difficult terrain", crate::activation::start_step::most(first_in)) }
            else { "beyond the Charge move with its climbs".into() };
        within_band(&walk, band_in, cap_in).then_some(()).ok_or_else(|| format!("{name}: {}", far()))?;
        // longer than Difficult ground allows: no base held to that cap may enter any on the closing slide
        Ok(walk.walked_in.iter().copied().fold(0.0, f64::max) > cap_in + WALK_NOISE_IN)
    };
    // each base by its own unit's rules (Flying, ADV p.16; Strider)
    let sweeps = |swept: &[Obb], u: usize, long: bool| may_sweep(t, swept, passage::flies(state, u), long && !strides(u), rules_epoch);
    let ground = Ground { table, way: &way, stands: &|st, u| may_stand(st, u, seams, t), sweeps: &sweeps, walked: None };
    ask(ground, name, holds)
}

/// The closing move of block `b` (unit `u`, standing where `state` has it) as its models walk it from `from`, where its
/// approach ended: turned to `end`'s facing about its centre, which nobody walks, then in to the contact line at `via` and
/// along it to `end`.
pub(crate) fn closing_landing(state: &State, t: &Terrain, u: usize, b: &Block, [from, via, end]: [Pose; 3], band_in: f64, rules_epoch: u32) -> Landing {
    let at = |centre| Block { centre, facing_rad: end.facing_rad, ..*b };
    let legs: Vec<Vec<Vec<[f64; 2]>>> = places(state, u, b).iter().map(|&(_, l)| {
        vec![[at(from.centre), at(via.centre), at(end.centre)].map(|k| { let p = k.to_world(l); [p[0], p[2]] }).to_vec()]
    }).collect();
    let mut land = walked_landing(&stand(state, u, b, end), u, t, &legs, band_in, true, rules_epoch);
    let rects = closing_rects(state, u, [from, via, end]);
    land.notes.lines.extend(passage::lines(state, t, u, &rects, &passage::owners(state, u), rules_epoch));
    land
}

/// Does unit `u` close up on an enemy as one block (`block_charge`, from `PENDING_EPOCH_AOFR_CHARGE_ALIGN`)? Then no single
/// model of it snaps, closes in or piles in.
pub(crate) fn closes_as_block(state: &State, u: usize, rules_epoch: u32) -> bool {
    crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN) && regiment::block(state, u).is_some()
}

/// The charge snap of unit `si` onto `ci` when it closes up as one block: 0 in base contact (joined Heroes of both sides
/// included), negative when the charge fell short. `None` for loose models.
pub(crate) fn block_snap(state: &State, si: usize, ci: usize, rules_epoch: u32) -> Option<f64> {
    let with_heroes = |u: usize| std::iter::once(u).chain(state.attached[u].iter().copied());
    let gap_in = || with_heroes(si).flat_map(|u| with_heroes(ci).map(move |v| (u, v)))
        .filter_map(|(u, v)| regiment::gap_in(state, u, v)).fold(f64::INFINITY, f64::min);
    closes_as_block(state, si, rules_epoch).then(|| if gap_in() <= crate::sim::BASE_CONTACT_EPSILON_IN { 0.0 } else { -1.0 })
}

/// Every model that moves with block unit `si`, and its place in the block's own frame: where it stands. A block keeps its
/// places when it moves, after a loss too, as the move's own check reads them (`regiment_move`).
fn places(state: &State, si: usize, b: &Block) -> Vec<(Mover, [f64; 2])> {
    movers_of(state, si).into_iter().map(|m| (m, b.to_local(state.positions[m.unit][m.model]))).collect()
}

/// `state` with block unit `si`, now `b`, standing at `to`.
fn stand(state: &State, si: usize, b: &Block, to: Pose) -> State {
    let (mut placed, frame) = (state.clone(), Block { centre: to.centre, facing_rad: to.facing_rad, ..*b });
    for (m, l) in places(state, si, b) {
        let (p, y) = (frame.to_world(l), state.positions[m.unit][m.model][1]);
        placed.positions[m.unit][m.model] = [p[0], y, p[2]];
    }
    let (pose, front) = (placed.regiment[si].as_mut().expect("a block has a pose"), frame.to_world([0.0, b.half_extents[1]]));
    (pose.facing_rad, pose.anchor) = (to.facing_rad, [front[0], pose.anchor[1], front[2]]);
    placed
}

/// Block unit `si`, now `b`, walks `mv` and ends at `end` (the move's own end, or the flush pose of a charge).
#[allow(clippy::too_many_arguments)]
pub(crate) fn land(state: &State, t: &Terrain, si: usize, b: &Block, mv: &BlockMove, (via, end): (Pose, Pose), band_in: f64, rules_epoch: u32) -> Landing {
    let (from, to, pivot_m) = (mv.path.from, mv.path.to, mv.path.pivot_m);
    let at = |centre, facing_rad| Block { centre, facing_rad, ..*b };
    // ahead to the pivot and ahead after it; the turn between the two legs is walked by nobody
    let legs = [(at(from.centre, from.facing_rad), at(pivot_m, from.facing_rad)), (at(pivot_m, to.facing_rad), at(to.centre, to.facing_rad))];
    let walked: Vec<Vec<Vec<[f64; 2]>>> = places(state, si, b).iter().map(|&(_, l)| {
        legs.iter().map(|(a, z)| [a.to_world(l), z.to_world(l)].map(|p| [p[0], p[2]]))
            .filter(|[a, z]| (a[0] - z[0]).hypot(a[1] - z[1]) > AT_GOAL_M).map(Vec::from).collect()
    }).collect();
    let placed = stand(state, si, b, end);
    let mut land = walked_landing(&placed, si, t, &walked, band_in, true, rules_epoch);
    land.notes.lines.extend(passage::lines(state, t, si, &mv.rects, &mv.of, rules_epoch));
    // Dangerous ground touched by a charge's closing slide counts like the way before it; the slide costs no inches
    if end != mv.path.to {
        let slide = closing_landing(state, t, si, b, [to, via, end], band_in, rules_epoch);
        land.dangerous.iter_mut().zip(slide.dangerous).for_each(|(d, s)| *d |= s);
        let more: Vec<(&'static str, String)> = slide.notes.lines.into_iter().filter(|l| !land.notes.lines.contains(l)).collect();
        land.notes.lines.extend(more);
    }
    land.pose = placed.regiment[si].map(|p| (si, p));
    if mv.path.turn_rad != 0.0 {
        // `check` names the action in its line; `plain_move` does not know whether it runs an Advance or a Rush, so ours does not
        land.notes.lines.push(("pivot", format!("Pivot: {} turns {:.0} degrees (up to {:.0})", state.profile(si).name, mv.path.turn_rad.abs().to_degrees(), MOVE_TURN_RAD.to_degrees())));
    }
    land
}
