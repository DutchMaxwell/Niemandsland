//! AoF: Regiments, the step of a block whose enemy is gone after a melee (Advanced Rules v3.6.1, p.11): a turn about
//! its centre of up to 180 degrees, or a move of up to 3" in any direction, or nothing. Pure: it reads the state and
//! answers the new one or the player's reason.

use std::f64::consts::{FRAC_PI_2, PI, TAU};

use crate::regiment::{block, rects_gap_m, rects_hit, Block};
use crate::regiment_move::{passage, standing_rects, stood, BlockMove, BlockPath, Pose};
use crate::state::State;
use crate::terrain::{Obb, Terrain};
use crate::{Seams, IN2M};

/// The longest move, and our slack (metres) for bases that only touch. The way of a move is read in steps no longer than
/// this slack.
const MOVE_IN: f64 = 3.0;
const TOUCH_M: f64 = 0.0005;
/// Our number of even parts of the way the computer tries, the whole way first.
const STEPS: u32 = 8;
const EPS: f64 = 1e-6;

type MoveLines = Vec<(&'static str, String)>;

/// Unit `u`'s block (named `name`) stepped to the pose `to`: a turn (same centre) or a move (same facing), never both.
pub(crate) fn post_melee_block(state: &State, u: usize, name: &str, to: Pose, seams: Seams, terrain: &Terrain) -> Result<(State, Vec<String>), String> {
    let b = block(state, u).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let turn = signed(to.facing_rad - b.facing_rad);
    let away = (to.centre[0] - b.centre[0]).hypot(to.centre[2] - b.centre[2]) / IN2M;
    let (turns, moves) = (turn.abs() > EPS, away > 0.001);
    if !turns && !moves {
        return Ok((state.clone(), Vec::new()));
    }
    let p = state.profile(u);
    if [&p.special_rules, &p.item_grants].into_iter().any(|r| crate::rules::has_special_rule(r, "Immobile")) {
        return Err(format!("{name}: Immobile - neither turns nor moves after a melee"));
    }
    if turns && moves {
        return Err(format!("{name}: after a melee a block turns or moves, never both"));
    }
    if turns {
        let next = turned(state, u, name, to.facing_rad, seams, terrain)?;
        return Ok((next, vec![format!("Consolidation: {name} turns {:.0} degrees", turn.abs().to_degrees())]));
    }
    if away > MOVE_IN + 0.01 {
        return Err(format!("{name}: {away:.1}\" - after a melee a block moves up to 3\""));
    }
    let (next, passed) = moved(state, u, name, Pose { centre: to.centre, facing_rad: b.facing_rad }, seams, terrain)?;
    Ok((next, std::iter::once(format!("Consolidation: {name} moves {away:.1}\"")).chain(passed.into_iter().map(|p| p.1)).collect()))
}

/// Unit `u`'s block stepped to the pose `to` by `rule` (army books v3.6.1, Hit & Run and its kin): a move of up to `band_in` inches in any
/// direction. The rule names no pivot, so the block keeps its facing (Advanced Rules v3.6.1, Pivoting, p.8). The new state, `None` when it
/// stays (a drop as short as one the table does not count is no step), and the lines of what it passed.
pub(crate) fn rule_step(state: &State, u: usize, name: &str, to: Pose, (rule, band_in): (&str, f64), seams: Seams, terrain: &Terrain) -> Result<Option<(State, MoveLines)>, String> {
    let b = block(state, u).ok_or_else(|| format!("{name}: not a regiment block"))?;
    if signed(to.facing_rad - b.facing_rad).abs() > EPS {
        return Err(format!("{name}: {rule} moves the block, it does not turn it"));
    }
    let away = (to.centre[0] - b.centre[0]).hypot(to.centre[2] - b.centre[2]) / IN2M;
    if away <= crate::activation::DROP_FLOOR_IN + 0.0001 { // our slack: the answer comes in rounded numbers
        return Ok(None);
    }
    if [&state.profile(u).special_rules, &state.profile(u).item_grants].into_iter().any(|r| crate::rules::has_special_rule(r, "Immobile")) {
        return Err(format!("{name}: Immobile - does not move after a melee"));
    }
    if away > band_in + 0.01 {
        return Err(format!("{name}: {away:.1}\" - the {rule} allowance is {band_in:.1}\"."));
    }
    moved(state, u, name, to, seams, terrain).map(Some)
}

/// The computer's step of unit `u`'s block along `dir` (a unit vector in x, z) for up to `band_in` inches, the facing kept: the longest of
/// `STEPS` even parts of the way that ends on a legal place. `None` = it finds none.
pub(crate) fn step_away(state: &State, u: usize, name: &str, dir: [f64; 2], band_in: f64, seams: Seams, terrain: &Terrain) -> Option<(State, Vec<(&'static str, String)>)> {
    let b = block(state, u)?;
    (1..=STEPS).rev().find_map(|k| {
        let m = band_in * IN2M * f64::from(k) / f64::from(STEPS);
        let to = Pose { centre: [b.centre[0] + dir[0] * m, b.centre[1], b.centre[2] + dir[1] * m], facing_rad: b.facing_rad };
        rule_step(state, u, name, to, ("the step", band_in), seams, terrain).ok().flatten()
    })
}

/// The block carried to `to` without a turn, and the lines of what it passed.
fn moved(state: &State, u: usize, name: &str, to: Pose, seams: Seams, terrain: &Terrain) -> Result<(State, MoveLines), String> {
    let next = stood(state, u, to).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let (from, ends) = (standing_rects(state, u), standing_rects(&next, u));
    let way = way(&from, &ends);
    let of = passage::owners(state, u);
    stands(state, u, name, &passage::stopped_by_units(state, &way, &of), &ends, "the block may never move through another unit")?;
    let passed = passage::lines(state, terrain, u, &way, &of, seams.rules_epoch);
    on_ground(state, u, name, &next, seams, terrain, 0.0, way)?;
    Ok((next, passed))
}

/// Every base on its straight way from `from` to its place in `ends`, no two places further apart than what counts as touching.
fn way(from: &[Obb], ends: &[Obb]) -> Vec<Obb> {
    let far = from.iter().zip(ends).map(|(a, z)| (z.c[0] - a.c[0]).hypot(z.c[1] - a.c[1])).fold(0.0, f64::max);
    let samples = (far / TOUCH_M).ceil() as usize;
    (1..=samples).map(|k| k as f64 / samples as f64).flat_map(|f| {
        from.iter().zip(ends).map(move |(a, z)| Obb { c: [a.c[0] + (z.c[0] - a.c[0]) * f, a.c[1] + (z.c[1] - a.c[1]) * f], ..a.clone() })
    }).collect()
}

/// The lines of a block's step back to an inch, by `by` (metres) as it stands: which rule let it pass what (`passage`).
pub(crate) fn passed_back(state: &State, terrain: &Terrain, u: usize, by: [f64; 2], rules_epoch: u32) -> Vec<(&'static str, String)> {
    let from = standing_rects(state, u);
    let ends: Vec<Obb> = from.iter().map(|a| Obb { c: [a.c[0] + by[0], a.c[1] + by[1]], ..a.clone() }).collect();
    passage::lines(state, terrain, u, &way(&from, &ends), &passage::owners(state, u), rules_epoch)
}

/// Unit `u`'s block turned about its centre to `facing`, the short way. Units and terrain do not stop the turn, only
/// the end place; no part of a base may leave the table on the way.
pub(crate) fn turned(state: &State, u: usize, name: &str, facing: f64, seams: Seams, terrain: &Terrain) -> Result<State, String> {
    let b = block(state, u).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let turn = signed(facing - b.facing_rad);
    let next = stood(state, u, Pose { centre: b.centre, facing_rad: facing }).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let rects = standing_rects(state, u);
    let both_ways = turn.abs() > PI - EPS;
    if terrain.board_in()[0] > 0.0 && !(on_table_all_the_way(&b, &rects, turn, terrain) || (both_ways && on_table_all_the_way(&b, &rects, -turn, terrain))) {
        return Err(format!("{name}: no part of a model may ever leave the table"));
    }
    let ends = standing_rects(&next, u);
    stands(state, u, name, &[], &ends, "")?;
    on_ground(state, u, name, &next, seams, terrain, turn, Vec::new())?;
    Ok(next)
}

/// The angle in (-180, 180] degrees.
fn signed(rad: f64) -> f64 {
    let a = rad.rem_euclid(TAU);
    if a > PI { a - TAU } else { a }
}

/// Does every corner of `rects` stay on the table while it circles the block's centre by `turn`? Each corner is read at
/// both ends and wherever its circle reaches furthest toward an edge.
fn on_table_all_the_way(b: &Block, rects: &[Obb], turn: f64, terrain: &Terrain) -> bool {
    let half = terrain.board_in().map(|v| v * terrain.in2m() / 2.0 + EPS);
    let c = [b.centre[0], b.centre[2]];
    rects.iter().all(|r| {
        let (s, k) = r.yaw.sin_cos();
        [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)].into_iter().all(|(x, z)| {
            let (lx, lz) = (x * r.he[0], z * r.he[1]);
            let v = [r.c[0] + lx * k + lz * s - c[0], r.c[1] - lx * s + lz * k - c[1]];
            let (radius, start) = (v[0].hypot(v[1]), v[0].atan2(v[1]));
            let extremes = (-4..=4).map(|q| f64::from(q) * FRAC_PI_2 - start).filter(|t| t * turn >= 0.0 && t.abs() <= turn.abs());
            extremes.chain([0.0, turn]).all(|t| {
                let a = start + t;
                (c[0] + radius * a.sin()).abs() <= half[0] && (c[1] + radius * a.cos()).abs() <= half[1]
            })
        })
    })
}

/// No unit is crossed on `way`, and none is overlapped or nearer than 1" at `ends`.
fn stands(state: &State, u: usize, name: &str, way: &[Obb], ends: &[Obb], crossing: &str) -> Result<(), String> {
    for v in (0..state.units()).filter(|&v| v != u && !state.attached[u].contains(&v) && state.alive[v] > 0 && !state.positions[v].is_empty()) {
        let other = &state.roster.keys[v];
        if rects_hit(ends, state, v, TOUCH_M) {
            return Err(format!("{name}: the block would end on {other}"));
        }
        if rects_hit(way, state, v, TOUCH_M) {
            return Err(format!("{name}: {crossing} ({other})"));
        }
        if rects_gap_m(ends, state, v) / IN2M < 0.99 {
            return Err(format!("{name}: ends within 1\" of {other}"));
        }
    }
    Ok(())
}

/// The terrain's say, as for any block move: the table, the resting place, and on a move the walls and each model's way.
#[allow(clippy::too_many_arguments)]
fn on_ground(state: &State, u: usize, name: &str, next: &State, seams: Seams, terrain: &Terrain, turn: f64, way: Vec<Obb>) -> Result<(), String> {
    if terrain.board_in()[0] <= 0.0 {
        return Ok(()); // a header without a table size: no board to stand on or to leave
    }
    let b = block(state, u).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let members = std::iter::once(u).chain(state.attached[u].iter().copied());
    let placed: Vec<[f64; 3]> = members.clone().flat_map(|m| next.positions[m].iter().copied()).collect();
    let start: Vec<[f64; 3]> = members.flat_map(|m| state.positions[m].iter().copied()).collect();
    let (from, to) = (Pose::from(&b), block(next, u).map_or(Pose::from(&b), |n| Pose::from(&n)));
    let first = if turn == 0.0 { placed.clone() } else { start };
    let mut rects = way;
    rects.extend(standing_rects(next, u));
    let of = passage::owners(state, u).into_iter().cycle().take(rects.len()).collect();
    let mv = BlockMove {
        path: BlockPath { from, pivot_m: to.centre, to, turn_rad: turn, distance_in: (to.centre[0] - from.centre[0]).hypot(to.centre[2] - from.centre[2]) / IN2M },
        placed: placed.clone(), legs: Vec::new(), lines: Vec::new(), stages: [first, placed], rects, of,
    };
    crate::regiment_terrain::block_terrain(state, u, name, seams, terrain, &mv, 0.0).map(|_| ())
}
