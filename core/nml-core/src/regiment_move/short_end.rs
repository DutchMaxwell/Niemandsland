//! AoF: Regiments Advanced Rules v3.6.1, Charge Moves (spec RG-15d): a charge asks for one model in charge distance of
//! one model of the target, with a clear way to it. A block that finds no way into contact still charges and ends as close
//! as possible on the declared facing; no melee follows. Only a player declares such a charge, the search offers none.

use super::{block, charged_arc, check, moved_bases, near, rect, side_rect, Band, BlockMove, ChargeEnd, Ground, Mode, Pose,
    EPS_M, EPS_RAD, MOVE_TURN_RAD, OVERLAP_M, PIVOT_STEP_M, PLACED_TOL_IN};
use crate::regiment::{rects_ahead_m, rects_gap_m, shapes, Shapes};
use crate::{state::State, terrain::Obb, IN2M};

/// The end a player `placed` for a valid charge that no way brings into contact: taken when it stands square on the
/// declared facing as close to the target as the block can come. `None`: not such a charge (no model has a way, or the
/// block cannot turn onto that facing); `Err`: the block can come closer.
pub(super) fn short_end(state: &State, charger: usize, target: usize, name: &str, band: Band, ground: &Ground, placed: Pose) -> Option<Result<ChargeEnd, String>> {
    let reach_m = match band { Band::Normal(n) | Band::Cumbersome(n) | Band::Quick(n) => n * IN2M, Band::Immobile => return None };
    let whole: Vec<usize> = std::iter::once(target).chain(state.attached[target].iter().copied()).collect();
    if !one_model_has_a_way(state, charger, &whole, reach_m, ground) {
        return None;
    }
    let arc = charged_arc(state, charger, target)?;
    let square = side_rect(state, target, arc)?.yaw + std::f64::consts::PI;
    let legal = |to: Pose| check(state, charger, name, to, Mode::Charge, band).ok().filter(|mv| (ground.way)(mv).is_ok());
    let gap_m = |mv: &BlockMove| whole.iter().map(|&v| rects_gap_m(&mv.rects[mv.rects.len() - mv.placed.len()..], state, v)).fold(f64::INFINITY, f64::min);
    let closest = closest_m(state, charger, square, reach_m, &legal, &gap_m)?;
    let square_on = near(state, charger, Pose { facing_rad: square, ..placed }, placed);
    let own = legal(placed).filter(|mv| square_on && gap_m(mv) <= closest + PLACED_TOL_IN * IN2M + EPS_M);
    let theirs = &state.profile(target).name;
    Some(own.map(|mv| {
        let to = mv.path.to;
        ChargeEnd { side: None, charger: to, target: None, via: to, models: 0, held: false, approach: mv }
    }).ok_or_else(|| format!("{name}: no way into contact - the charge ends square on the {} of {theirs}, as close as the block can come", arc.label().to_lowercase())))
}

/// `p` carried `m` metres along its own front.
fn ahead(p: Pose, m: f64) -> Pose {
    let (s, c) = p.facing_rad.sin_cos();
    Pose { centre: [p.centre[0] + s * m, p.centre[1], p.centre[2] + c * m], ..p }
}

/// How near (metres) the block can come to the target facing `square`: ahead, the one pivot, ahead as far as it may.
fn closest_m(state: &State, charger: usize, square: f64, reach_m: f64, legal: &dyn Fn(Pose) -> Option<BlockMove>,
    gap_m: &dyn Fn(&BlockMove) -> f64) -> Option<f64> {
    let from = Pose::from(&block(state, charger)?);
    let turn = (square - from.facing_rad).sin().atan2((square - from.facing_rad).cos());
    if turn.abs() > MOVE_TURN_RAD + EPS_RAD {
        return None;
    }
    let pivots = (0..).map(|k| f64::from(k) * PIVOT_STEP_M).take_while(|&m| m <= reach_m);
    let pivots = pivots.take_while(|&m| turn != 0.0 || m == 0.0);
    pivots.filter_map(|first_m| {
        let turned = Pose { facing_rad: from.facing_rad + turn, ..ahead(from, first_m) };
        // the longest second leg that is legal: a unit or ground in the way stays in the way further on
        let (mut low, mut far) = (0.0, reach_m - first_m);
        let mut best = legal(turned).map(|mv| gap_m(&mv));
        for _ in 0..20 {
            let mid = if legal(ahead(turned, far)).is_some() { far } else { (low + far) / 2.0 };
            match legal(ahead(turned, mid)) {
                Some(mv) => { best = Some(best.map_or(gap_m(&mv), |b| b.min(gap_m(&mv)))); low = mid; }
                None => far = mid,
            }
        }
        best
    }).min_by(f64::total_cmp)
}

/// Whether one base of `charger` can go straight to one base of the target within the reach: no other unit and no ground
/// it may not cross between them.
fn one_model_has_a_way(state: &State, charger: usize, whole: &[usize], reach_m: f64, ground: &Ground) -> bool {
    let others: Vec<Shapes> = (0..state.units())
        .filter(|v| *v != charger && !state.attached[charger].contains(v) && !whole.contains(v) && state.alive[*v] > 0)
        .map(|v| shapes(state, v)).collect();
    let goals: Vec<([f64; 2], Shapes)> = whole.iter().flat_map(|&v| match shapes(state, v) {
        Shapes::Bases(r) => r.into_iter().map(|o| (o.c, Shapes::Bases(vec![o]))).collect::<Vec<_>>(),
        Shapes::Discs(d) => d.into_iter().map(|(c, r)| (c, Shapes::Discs(vec![(c, r)]))).collect(),
    }).collect();
    moved_bases(state, charger).into_iter().any(|(p, he)| goals.iter().any(|(c, goal)| {
        let yaw = (c[0] - p[0]).atan2(c[1] - p[2]);
        let base = rect([p[0], 0.0, p[2]], he, yaw);
        let way_m = rects_ahead_m(std::slice::from_ref(&base), goal);
        let (s, k) = yaw.sin_cos();
        let swept = Obb { c: [p[0] + s * way_m / 2.0, p[2] + k * way_m / 2.0], he: [he[0], he[1] + way_m / 2.0], yaw,
            kind: crate::terrain::NONE, slabs: Vec::new() };
        way_m <= reach_m + EPS_M && others.iter().all(|m| rects_ahead_m(std::slice::from_ref(&base), m) + OVERLAP_M >= way_m)
            && (ground.sweeps)(&[swept], charger, false)
    }))
}
