//! AoF: Regiments Advanced Rules v3.6.1, Charge Moves (spec RG-15d): a charge asks for one model in charge distance of
//! one model of the target, with a clear way to it. A block that finds no way into contact still charges and ends as close
//! as possible on the declared facing; no melee follows. Only a player declares such a charge, the search offers none.

use super::{block, charged_arc, check, near, rect, side_rect, Band, BlockMove, ChargeEnd, Ground, Mode, Pose, EPS_M, EPS_RAD, MOVE_TURN_RAD, OVERLAP_M, PIVOT_STEP_M, PLACED_TOL_IN};
use crate::mv::step::DIFFICULT_MOVE_CAP_IN;
use crate::regiment::{base_m, rects_ahead_m, rects_gap_m, shapes, Shapes};
use crate::{state::State, terrain::Obb, IN2M};

/// The end a player `placed` for a valid charge that no way brings into contact: taken when it stands square on the
/// declared facing as close to the target as the block can come. A target that is no block (a joined Hero whose unit has
/// fallen) has no side to stand square on: the block keeps its own facing or turns at it, whichever comes closer. `None`:
/// not such a charge (no model has a way, or the block cannot turn onto such a facing); `Err`: the block can come closer.
pub(super) fn short_end(state: &State, charger: usize, target: usize, name: &str, band: Band, ground: &Ground, placed: Pose) -> Option<Result<ChargeEnd, String>> {
    let reach_m = match band { Band::Normal(n) | Band::Cumbersome(n) | Band::Quick(n) | Band::Stepping(n) => n * IN2M, Band::Immobile => return None };
    let whole: Vec<usize> = std::iter::once(target).chain(state.attached[target].iter().copied()).collect();
    if !one_model_has_a_way(state, charger, &whole, reach_m, ground) {
        return None;
    }
    let arc = charged_arc(state, charger, target);
    let squares = match arc {
        Some(arc) => vec![side_rect(state, target, arc)?.yaw + std::f64::consts::PI],
        None if block(state, target).is_none() => {
            let (from, at) = (block(state, charger)?, state.positions[target].first()?);
            vec![from.facing_rad, (at[0] - from.centre[0]).atan2(at[2] - from.centre[2])]
        }
        None => return None,
    };
    let legal = |to: Pose| check(state, charger, name, to, Mode::Charge, band).ok().filter(|mv| (ground.way)(mv).is_ok());
    let gap_m = |mv: &BlockMove| whole.iter().map(|&v| rects_gap_m(ends(mv), state, v)).fold(f64::INFINITY, f64::min);
    let ends_on: Vec<(f64, f64, BlockMove)> = squares.into_iter()
        .filter_map(|square| closest_end(state, charger, square, reach_m, &legal, &gap_m).map(|(gap, mv)| (square, gap, mv))).collect();
    let closest = ends_on.iter().map(|e| e.1).reduce(f64::min)?;
    // a pose within the tolerance of a closest end counts, and the block stands on that end (spec RG-16c): the placed pose,
    // pulled back by the tolerance, is carried on along the declared facing to the last legal place of its lane; where no
    // way ends in that lane, the closest end found takes it
    let tol_m = PLACED_TOL_IN * IN2M;
    let own = ends_on.into_iter().filter(|e| e.1 <= closest + SAME_GAP_M).find_map(|(square, _, best)| {
        let facing = Pose { facing_rad: square, ..placed };
        near(state, charger, facing, placed)
            .then(|| carried(state, charger, ahead(facing, -tol_m), 2.0 * tol_m, &legal)).flatten().filter(|mv| gap_m(mv) <= closest + SAME_GAP_M && near(state, charger, mv.path.to, placed))
            .or_else(|| near(state, charger, best.path.to, placed).then_some(best))
    });
    let theirs = &state.profile(target).name;
    let asked = arc.map_or_else(|| format!("as close to {theirs}"), |arc| format!("square on the {} of {theirs}, as close", arc.label().to_lowercase()));
    Some(own.map(|mv| ChargeEnd { side: None, charger: mv.path.to, target: None, via: mv.path.to, models: 0, held: false, approach: mv })
        .ok_or_else(|| format!("{name}: no way into contact - the charge ends {asked} as the block can come")))
}

/// `p` carried `m` metres along its own front.
fn ahead(p: Pose, m: f64) -> Pose {
    let (s, c) = p.facing_rad.sin_cos();
    Pose { centre: [p.centre[0] + s * m, p.centre[1], p.centre[2] + c * m], ..p }
}

/// Two ends are as close as each other when their gaps agree this far (metres).
const SAME_GAP_M: f64 = 1e-5;

/// The nearest the block can come to the target facing `square` (metres, and the move there): ahead, the one pivot, ahead
/// as far as it may. The pivot is tried every quarter inch only, so an end behind a very narrow lane can be missed: the
/// judge is then milder by that much and never refuses a legal end.
fn closest_end(state: &State, charger: usize, square: f64, reach_m: f64, legal: &dyn Fn(Pose) -> Option<BlockMove>, gap_m: &dyn Fn(&BlockMove) -> f64) -> Option<(f64, BlockMove)> {
    let from = Pose::from(&block(state, charger)?);
    let turn = (square - from.facing_rad).sin().atan2((square - from.facing_rad).cos());
    if turn.abs() > MOVE_TURN_RAD + EPS_RAD {
        return None;
    }
    let pivots = (0..).map(|k| f64::from(k) * PIVOT_STEP_M).take_while(|&m| m <= reach_m).take_while(|&m| turn != 0.0 || m == 0.0);
    pivots.filter_map(|first_m| {
        let turned = Pose { facing_rad: from.facing_rad + turn, ..ahead(from, first_m) };
        carried(state, charger, turned, reach_m - first_m, legal).map(|mv| (gap_m(&mv), mv))
    }).min_by(|a, b| a.0.total_cmp(&b.0))
}

/// The bases of a checked move where it ends.
fn ends(mv: &BlockMove) -> &[Obb] {
    &mv.rects[mv.rects.len() - mv.placed.len()..]
}

/// `from` carried on along its own front, `most_m` at the furthest: the last legal place, exact to the touch of the first
/// base ahead. A unit or ground in the way stays in the way further on. `None`: `from` itself is no legal end.
fn carried(state: &State, charger: usize, from: Pose, most_m: f64, legal: &dyn Fn(Pose) -> Option<BlockMove>) -> Option<BlockMove> {
    let start = legal(from)?;
    let free_m = (0..state.units()).filter(|v| *v != charger && !state.attached[charger].contains(v) && state.alive[*v] > 0)
        .map(|v| rects_ahead_m(ends(&start), &shapes(state, v))).fold(most_m, f64::min);
    let (mut low, mut high, mut best) = (0.0, most_m, start);
    // the check lets bases overlap by a hair; the first base ahead is the exact end
    if let Some(mv) = legal(ahead(from, free_m)) {
        if free_m >= most_m || legal(ahead(from, free_m + 2.0 * OVERLAP_M)).is_none() {
            return Some(mv);
        }
        (low, best) = (free_m, mv);
    }
    if let Some(mv) = legal(ahead(from, most_m)) {
        return Some(mv);
    }
    for _ in 0..20 {
        let mid = (low + high) / 2.0;
        match legal(ahead(from, mid)) {
            Some(mv) => (low, best) = (mid, mv),
            None => high = mid,
        }
    }
    Some(best)
}

/// Whether one base of `charger` can go straight to one base of the target within the reach: no other unit and no ground
/// it may not cross between them (`passage`).
fn one_model_has_a_way(state: &State, charger: usize, whole: &[usize], reach_m: f64, ground: &Ground) -> bool {
    let others: Vec<Shapes> = (0..state.units())
        .filter(|v| *v != charger && !state.attached[charger].contains(v) && !whole.contains(v) && state.alive[*v] > 0).map(|v| shapes(state, v)).collect();
    let goals: Vec<([f64; 2], Shapes)> = whole.iter().flat_map(|&v| match shapes(state, v) {
        Shapes::Bases(r) => r.into_iter().map(|o| (o.c, Shapes::Bases(vec![o]))).collect::<Vec<_>>(),
        Shapes::Discs(d) => d.into_iter().map(|(c, r)| (c, Shapes::Discs(vec![(c, r)]))).collect(),
    }).collect();
    let cap_in = DIFFICULT_MOVE_CAP_IN + crate::activation::start_step::own_of(state, charger, charger, state.command_epoch);
    // each member (host or joined Hero) by its own base and its own rules on the ground. Straight from base to base is
    // stricter than the book may allow; a way the search does not find is RG-16b's.
    std::iter::once(charger).chain(state.attached[charger].iter().copied()).any(|member| {
        let he: [f64; 2] = { let (w, d) = base_m(state, member); [w / 2.0, d / 2.0] };
        state.positions[member].iter().any(|p| goals.iter().any(|(c, goal)| {
            let yaw = (c[0] - p[0]).atan2(c[1] - p[2]);
            let base = rect([p[0], 0.0, p[2]], he, yaw);
            let way_m = rects_ahead_m(std::slice::from_ref(&base), goal);
            let (s, k) = yaw.sin_cos();
            let swept = Obb { c: [p[0] + s * way_m / 2.0, p[2] + k * way_m / 2.0], he: [he[0], he[1] + way_m / 2.0], yaw, kind: crate::terrain::NONE, slabs: Vec::new() };
            let long = way_m > cap_in * IN2M + EPS_M;
            way_m <= reach_m + EPS_M && (super::passage::passes_units(state, member) || others.iter().all(|m| rects_ahead_m(std::slice::from_ref(&base), m) + OVERLAP_M >= way_m))
                && (ground.sweeps)(&[swept], member, long)
        }))
    })
}
