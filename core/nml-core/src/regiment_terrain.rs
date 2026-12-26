//! AoF: Regiments (Advanced Rules v3.6.1, General Movement, Pivoting, Terrain): the terrain a block's move meets, one
//! reading for the player's drop (`activation::check_move`) and the core's mover (`mv::block`). Only the straight legs
//! are walked: the pivot costs no distance and ignores terrain, but the pose it ends in must be a legal standing place.

use crate::activation::{walk_models, Drop, Walk};
use crate::io::Seams;
use crate::regiment_move::BlockMove;
use crate::sim::ADVANCE;
use crate::state::State;
use crate::terrain::{obb_edges_m, obb_holds_m, Obb, Terrain};
use crate::logline::LogLine;

/// Our slack (metres): a base that only touches a wall does not cross it.
const TOUCH_M: f64 = 0.0005;

/// What a block's host walked over both legs (inches, climbs and drops included), whether Difficult terrain caps the whole
/// move, whether only Strider keeps it out of that cap, and the lines its legs log.
pub(crate) struct BlockWalk { pub walked_in: Vec<f64>, pub difficult: bool, pub strode: bool, pub lines: Vec<LogLine> }

/// May block unit `u` rest with its joined Heroes where `st` stands them: no base on impassable ground or on a wall?
pub(crate) fn may_stand(st: &State, u: usize, seams: Seams, terrain: &Terrain) -> bool {
    let members: Vec<usize> = std::iter::once(u).chain(st.attached[u].iter().copied()).collect();
    !terrain.is_valid() || !crate::mv::legal::rest_illegal(st, terrain, &members, seams.rules_epoch).iter().any(|i| i.kind == "forbidden_rest")
}

/// The terrain verdict of block move `mv` of unit `si` (named `name`); `Err` is the player's reason: no part of a model off the
/// table, no model resting on impassable ground, no leg through a wall (the loose mover's walls and exemptions: a Flying
/// unit crosses them), and each model's leg through the drop check's own per-model gates (buildings, cliffs, climbs).
pub(crate) fn block_terrain(state: &State, si: usize, name: &str, seams: Seams, terrain: &Terrain, mv: &BlockMove) -> Result<BlockWalk, String> {
    let members: Vec<usize> = std::iter::once(si).chain(state.attached[si].iter().copied()).collect();
    let stand = |at: &[[f64; 3]]| {
        let (mut st, mut it) = (state.clone(), at.iter().copied());
        members.iter().for_each(|&u| st.positions[u] = it.by_ref().take(state.positions[u].len()).collect());
        st
    };
    let (turned, end) = (stand(&mv.stages[1]), stand(&mv.placed));
    let refuse = |why: &str| Err(format!("{name}: {why}"));
    if terrain.is_valid() {
        let he = terrain.board_in().map(|v| v * terrain.in2m() / 2.0 + 1e-6);
        let table = Obb { c: [0.0, 0.0], he, yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
        if !mv.rects.iter().all(|r| crate::regiment::obb_inside(r, &table)) {
            return refuse("no part of a model may ever leave the table");
        }
        if !may_stand(&end, si, seams, terrain) || (mv.path.turn_rad != 0.0 && !may_stand(&turned, si, seams, terrain)) {
            return refuse("a model would stand on impassable terrain or on a wall");
        }
    }
    let mut out = BlockWalk { walked_in: vec![0.0; state.positions[si].len()], difficult: false, strode: false, lines: Vec::new() };
    for (from, to) in [(state, stand(&mv.stages[0])), (&turned, end.clone())] {
        for &u in members.iter().filter(|&&u| from.positions[u] != to.positions[u]) {
            let (leg, mut walk) = (Drop { mode: ADVANCE, placed: to.positions[u].clone(), ..Default::default() }, Walk::default());
            let walked = walk_models(from, u, name, None, seams, terrain, &leg, &mut walk)?;
            if u != si {
                continue; // a joined Hero walks with the block: its host's allowance and lines count
            }
            out.lines.extend(walked.lines);
            out.difficult |= walk.difficult;
            out.strode |= walk.strode;
            out.walked_in.iter_mut().zip(&walk.used_in).for_each(|(sum, leg)| *sum += leg);
        }
    }
    // the walls come after the per-model gates, so a building or a cliff keeps its own reason; the swept rectangles of
    // the legs come first in `rects`, the standing ones at the end pose after them
    if terrain.is_valid() {
        let flying = state.profile(si).special_rules.iter().any(|r| r == "Flying");
        let legs = &mv.rects[..mv.rects.len() - mv.placed.len()];
        let crosses = crate::mv::step::walls_and_ledges_of(terrain, flying, seams.rules_epoch).0.iter().any(|w| {
            let [a, b] = [w[0], w[1]].map(|p| { let v = terrain.from_inch(p, 0.0); [f64::from(v[0]), f64::from(v[2])] });
            legs.iter().any(|r| crosses_rect(r, a, b))
        });
        if crosses {
            return refuse("a block's move may not cross a wall");
        }
    }
    Ok(out)
}

/// Does the segment `a`-`b` enter rectangle `r` (shrunk by `TOUCH_M`)?
fn crosses_rect(r: &Obb, a: [f64; 2], b: [f64; 2]) -> bool {
    let he = [(r.he[0] - TOUCH_M).max(0.0), (r.he[1] - TOUCH_M).max(0.0)];
    let v = |p: [f64; 2]| [p[0] as f32, p[1] as f32];
    obb_holds_m(r.c, he, r.yaw, a) || obb_holds_m(r.c, he, r.yaw, b)
        || obb_edges_m(r.c, he, r.yaw).iter().any(|&(p, q)| crate::mv::geom2::segments_cross(v(a), v(b), v(p), v(q)))
}
