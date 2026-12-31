//! AoF: Regiments (Advanced Rules v3.6.1, General Movement, Pivoting, Terrain): the terrain a block's move meets, one
//! reading for the player's drop (`activation::check_move`) and the core's mover (`mv::block`). Only the straight legs
//! are walked: the pivot costs no distance and ignores terrain, but the pose it ends in must be a legal standing place.

use crate::activation::{walk_models, Drop, Walk};
use crate::io::Seams;
use crate::acts::{rule_on, PENDING_EPOCH_AOFR_CHARGE_ALIGN};
use crate::regiment_move::{passage, standing_rects, turns_inside, BlockMove};
use crate::sim::ADVANCE;
use crate::state::State;
use crate::terrain::{obb_edges_m, obb_holds_m, Obb, Terrain};
use crate::logline::LogLine;

/// Our slack (metres): a base that only touches a wall does not cross it.
const TOUCH_M: f64 = 0.0005;
/// Our height (metres) from which a model stands on a roof it climbed, as the loose rest check reads it (`mv::legal`).
const RAISED_M: f64 = 0.005;

/// Our sample spacing over a base (metres): a quarter inch, finer than any cell or building.
const SAMPLE_M: f64 = 0.25 * crate::IN2M;

/// Is any point of `r`, shrunk by the touch slack, one that `on` names? Sampled on a grid, corners and edges included.
pub(crate) fn any_point(r: &Obb, on: impl Fn([f64; 2]) -> bool) -> bool {
    let he = r.he.map(|h| (h - TOUCH_M).max(0.0));
    let [across, along] = he.map(|h| (2.0 * h / SAMPLE_M).ceil().max(1.0) as i32);
    let (s, c) = r.yaw.sin_cos();
    (0..=across).any(|i| (0..=along).any(|k| {
        let (x, z) = (he[0] * (2.0 * f64::from(i) / f64::from(across) - 1.0), he[1] * (2.0 * f64::from(k) / f64::from(along) - 1.0));
        on([r.c[0] + x * c + z * s, r.c[1] - x * s + z * c])
    }))
}

/// The board's walls as world segments (metres); none for a Flying unit.
fn walls_m(terrain: &Terrain, flying: bool, rules_epoch: u32) -> Vec<[[f64; 2]; 2]> {
    crate::mv::step::walls_and_ledges_of(terrain, flying, rules_epoch).0.iter()
        .map(|w| [w[0], w[1]].map(|p| { let v = terrain.from_inch(p, 0.0); [f64::from(v[0]), f64::from(v[2])] })).collect()
}

/// An intact building, or a container, under the point; with its kind.
fn barred(terrain: &Terrain, p: [f64; 2]) -> (bool, bool, i32) {
    let kind = terrain.type_at([p[0] as f32, 0.0, p[1] as f32]);
    (terrain.solid_at(p[0] / terrain.in2m(), p[1] / terrain.in2m()), crate::terrain::is_forbidden_rest(kind), kind)
}

/// May the bases `swept` (each grown by the straight way it covers) pass the ground there: no wall, no intact building,
/// no container, and no Difficult terrain for a unit whose way before was already more than 6" (`long`)? A Flying unit
/// passes over all of it. Units and the table edge are the caller's.
pub(crate) fn may_sweep(terrain: &Terrain, swept: &[Obb], flying: bool, long: bool, rules_epoch: u32) -> bool {
    if !terrain.is_valid() || flying {
        return true;
    }
    let walls = walls_m(terrain, false, rules_epoch);
    !swept.iter().any(|r| walls.iter().any(|&[a, b]| crosses_rect(r, a, b)) || any_point(r, |p| {
        let (solid, container, kind) = barred(terrain, p);
        solid || container || long && crate::terrain::is_difficult(kind)
    }))
}

/// What of the ground the bases `swept` go over that stops a walking model: a wall, a building.
pub(crate) fn ground_met(terrain: &Terrain, swept: &[Obb], rules_epoch: u32) -> impl Iterator<Item = &'static str> {
    let walls = if terrain.is_valid() { walls_m(terrain, false, rules_epoch) } else { Vec::new() };
    let wall = swept.iter().any(|r| walls.iter().any(|&[a, b]| crosses_rect(r, a, b)));
    let house = terrain.is_valid() && swept.iter().any(|r| any_point(r, |p| { let (solid, container, _) = barred(terrain, p); solid || container }));
    [(wall, "a wall"), (house, "a building")].into_iter().filter(|w| w.0).map(|w| w.1)
}

/// Does a base of the units `who` in block `u`, turned as it stands, reach into a wall or onto impassable ground?
/// The loose check reads a circle, which misses the corners of a turned square base.
fn corner_barred(st: &State, u: usize, who: &[usize], seams: Seams, terrain: &Terrain) -> bool {
    let walls = walls_m(terrain, false, seams.rules_epoch);
    let models = passage::members(st, u).flat_map(|m| st.positions[m].iter().map(move |p| (m, p[1])));
    standing_rects(st, u).iter().zip(models).filter(|(_, (m, _))| who.contains(m)).any(|(r, (_, y))| walls.iter().any(|&[a, b]| crosses_rect(r, a, b)) || any_point(r, |p| {
        let (solid, container, _) = barred(terrain, p);
        solid || container && y <= RAISED_M
    }))
}

/// What a block's host walked over both legs (inches, climbs and drops included), whether Difficult terrain caps the whole
/// move, whether only Strider keeps it out of that cap, and the lines its legs log.
pub(crate) struct BlockWalk { pub walked_in: Vec<f64>, pub difficult: bool, pub strode: bool, pub lines: Vec<LogLine> }

/// May block unit `u` rest with its joined Heroes where `st` stands them: no base on impassable ground or on a wall?
pub(crate) fn may_stand(st: &State, u: usize, seams: Seams, terrain: &Terrain) -> bool {
    ground_bears(st, u, &passage::members(st, u).collect::<Vec<_>>(), seams, terrain)
}

/// The same for the units `who` of the block alone.
fn ground_bears(st: &State, u: usize, who: &[usize], seams: Seams, terrain: &Terrain) -> bool {
    let held_off = |&m: &usize| !crate::activation::aircraft_passage(st.aircraft[m], seams.rules_epoch) && crate::mv::legal::on_table(st, m)
        && st.positions[m].iter().zip(&st.radii[m]).any(|(p, r)| crate::mv::legal::rest_barred(terrain, *p, r / crate::IN2M));
    !terrain.is_valid() || !who.iter().any(held_off)
        && !(rule_on(seams.rules_epoch, PENDING_EPOCH_AOFR_CHARGE_ALIGN) && corner_barred(st, u, who, seams, terrain))
}

/// The terrain verdict of block move `mv` of unit `si` (named `name`); `Err` is the player's reason: no part of a model off the
/// table, no model resting on impassable ground, no leg through a wall (the loose mover's walls), and each model's leg through
/// the drop check's own per-model gates (buildings, cliffs, climbs). A model whose own unit has Flying crosses walls and
/// buildings, and only passes the place where the block turns (`passage`). `first_in`: the inches that are a move of their own
/// (`start_step`).
pub(crate) fn block_terrain(state: &State, si: usize, name: &str, seams: Seams, terrain: &Terrain, mv: &BlockMove, first_in: f64) -> Result<BlockWalk, String> {
    let members: Vec<usize> = std::iter::once(si).chain(state.attached[si].iter().copied()).collect();
    // after the turn every check of the ground reads the new facing, for the block and for its Hero
    let turns = rule_on(seams.rules_epoch, PENDING_EPOCH_AOFR_CHARGE_ALIGN);
    let stand = |at: &[[f64; 3]], facing_rad: f64| {
        let (mut st, mut it) = (state.clone(), at.iter().copied());
        members.iter().for_each(|&u| st.positions[u] = it.by_ref().take(state.positions[u].len()).collect());
        if let Some(pose) = st.regiment[si].as_mut().filter(|_| turns) {
            pose.facing_rad = facing_rad;
        }
        st
    };
    let (before, after) = (mv.path.from.facing_rad, mv.path.to.facing_rad);
    let (turned, end) = (stand(&mv.stages[1], after), stand(&mv.placed, after));
    let refuse = |why: &str| Err(format!("{name}: {why}"));
    if terrain.is_valid() {
        let he = terrain.board_in().map(|v| v * terrain.in2m() / 2.0 + 1e-6);
        let table = Obb { c: [0.0, 0.0], he, yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
        let path = &mv.path;
        let turns_off = rule_on(seams.rules_epoch, PENDING_EPOCH_AOFR_CHARGE_ALIGN) && path.turn_rad != 0.0
            && !turns_inside(state, si, path.pivot_m, path.from.facing_rad, path.turn_rad, &table);
        if turns_off || !mv.rects.iter().all(|r| crate::regiment::obb_inside(r, &table)) {
            return refuse("no part of a model may ever leave the table");
        }
        let on_foot: Vec<usize> = members.iter().copied().filter(|&m| !passage::flies(state, m)).collect();
        if !may_stand(&end, si, seams, terrain) || (mv.path.turn_rad != 0.0 && !ground_bears(&turned, si, &on_foot, seams, terrain)) {
            return refuse("a model would stand on impassable terrain or on a wall");
        }
    }
    // one member in Difficult terrain holds the whole unit, a joined Hero too (AoF: Regiments 3.6.1, Difficult Terrain)
    let counted: &[usize] = if rule_on(seams.rules_epoch, PENDING_EPOCH_AOFR_CHARGE_ALIGN) { &members } else { &members[..1] };
    let walkers: usize = counted.iter().map(|&u| state.positions[u].len()).sum();
    let mut out = BlockWalk { walked_in: vec![0.0; walkers], difficult: false, strode: false, lines: Vec::new() };
    for (from, to, passing) in [(state, stand(&mv.stages[0], before), true), (&turned, end.clone(), false)] {
        for &u in members.iter().filter(|&&u| from.positions[u] != to.positions[u]) {
            let (leg, mut walk) = (Drop { mode: ADVANCE, placed: to.positions[u].clone(), ..Default::default() }, Walk { passing, ..Default::default() });
            // the second leg starts with what the first one left of the rolled inches
            let first: usize = members.iter().take_while(|&&m| m != u).map(|&m| state.positions[m].len()).sum();
            walk.first_in = (0..state.positions[u].len()).map(|i| first_in - out.walked_in.get(first + i).copied().unwrap_or(0.0)).collect();
            let walked = walk_models(from, u, name, None, seams, terrain, &leg, &mut walk)?;
            if !counted.contains(&u) { continue; }
            if u == si {
                out.lines.extend(walked.lines);
            }
            out.difficult |= walk.difficult;
            out.strode |= !walk.strode.is_empty();
            out.walked_in[first..].iter_mut().zip(&walk.used_in).for_each(|(sum, leg)| *sum += leg);
        }
    }
    // the walls come after the per-model gates, so a building or a cliff keeps its own reason; the swept rectangles of
    // the legs come first in `rects`, the standing ones at the end pose after them
    if terrain.is_valid() {
        let legs = mv.rects.len() - mv.placed.len();
        let on_foot: Vec<&Obb> = mv.rects[..legs].iter().zip(&mv.of).filter(|(_, &m)| !passage::flies(state, m)).map(|(r, _)| r).collect();
        if walls_m(terrain, on_foot.is_empty(), seams.rules_epoch).iter().any(|&[a, b]| on_foot.iter().any(|r| crosses_rect(r, a, b))) {
            return refuse("a block's move may not cross a wall");
        }
    }
    Ok(out)
}

/// Does the segment `a`-`b` enter rectangle `r` (shrunk by `TOUCH_M`)?
pub(crate) fn crosses_rect(r: &Obb, a: [f64; 2], b: [f64; 2]) -> bool {
    let he = [(r.he[0] - TOUCH_M).max(0.0), (r.he[1] - TOUCH_M).max(0.0)];
    let v = |p: [f64; 2]| [p[0] as f32, p[1] as f32];
    obb_holds_m(r.c, he, r.yaw, a) || obb_holds_m(r.c, he, r.yaw, b)
        || obb_edges_m(r.c, he, r.yaw).iter().any(|&(p, q)| crate::mv::geom2::segments_cross(v(a), v(b), v(p), v(q)))
}
