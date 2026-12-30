//! The way to a marker (`PENDING_EPOCH_WAY_TO_MARKER`): a plain move whose goal is a marker walks toward the point where
//! its band ends ON the way there, not toward the point on the straight line. The way is searched once, for the unit's
//! centre; the move toward that point is the move as it always was, with the band as its allowance.

use super::*;

/// A way search is granted this many inches: longer than any way across a table.
const WHOLE_WAY_IN: f64 = 400.0;
fn dist(a: V2, b: V2) -> f64 {
    g2::distance_to(a, b)
}

/// Whether `goal`, clamped to the table, is where a marker clamps to (1 mm): one near the edge stays a marker.
/// Both are clamped, so a goal beyond the edge that clamps onto a marker counts as that marker.
fn on_marker(state: &State, goal: V3, half: [f64; 2]) -> bool {
    state.objectives.iter().any(|o| {
        let m = clamp_to_bounds(geom::to_f32(o.pos), half);
        f64::from((m[0] - goal[0]).hypot(m[2] - goal[2])) < 0.001
    })
}

/// What a marker order is granted before any terrain cap, when the caller hands it the whole band: no more than the way
/// there where one arrives, and no more than the straight line over the table from the living unit `si` otherwise.
/// `None`: not a marker order, the band stands as handed.
pub(super) fn marker_band(state: &State, si: usize, goal: V3, half: [f64; 2], band_in: f64, way: Option<&Way>,
    rules_epoch: u32) -> Option<f64> {
    if !rule_on(rules_epoch, crate::acts::PENDING_EPOCH_WAY_TO_MARKER) || !on_marker(state, goal, half) {
        return None;
    }
    let centre = unit_centre(state, si);
    let straight = f64::from((goal[0] - centre[0]).hypot(goal[2] - centre[2])) / IN2M;
    let round = way.filter(|w| w.cut_short.is_none())
        .map(|w| super::super::geom2::polyline_length(&w.points) + polyline_ledge_cost_dedup(&w.points, &w.ledges).0);
    Some(band_in.min(round.map_or(straight, |r| r.max(straight))))
}

impl Move<'_> {
    /// The way to the goal in the planner's inches, from the unit's centre on. `None` = walk toward the goal as before.
    pub(super) fn way_to_marker(&self, avoid_diff: bool) -> Option<Way> {
        let (state, t) = (self.state, self.t);
        if !rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_WAY_TO_MARKER) || self.flying
            || !on_marker(state, self.goal, self.half)
        {
            return None;
        }
        let n = self.pos.len() as f32;
        let centre_w = self.pos.iter().fold([0.0f32; 3], |a, p| [a[0] + p[0] / n, p[1], a[2] + p[2] / n]);
        let (centre, goal) = (planner_point(centre_w, t, self.rules_epoch), planner_point(self.goal, t, self.rules_epoch));
        let to_goal = [self.goal[0] - centre_w[0], 0.0, self.goal[2] - centre_w[2]];
        let search = |avoid_diff: bool| {
            let mut call = self.build_call(to_goal, WHOLE_WAY_IN, avoid_diff, self.avoid_dang);
            call.model_pos = vec![centre];
            call.delta = [goal[0] - centre[0], goal[1] - centre[1]];
            call.opts.radii = vec![self.own_r_m / IN2M];
            call.opts.charge_allowance = Some(WHOLE_WAY_IN);
            call.opts.difficult_cap_in = None;
            // a unit that stands on the goal has no way to search: the planner answers it with no trail at all
            plan_unit_step_call(&call, self.fast_planner, self.guard).ok().and_then(|p| p.trails.into_iter().next())
        };
        let arrives = |w: &[V2]| w.last().is_some_and(|&e| dist(e, goal) <= crate::OBJECTIVE_CONTROL_IN);
        let mut way = search(avoid_diff)?;
        // no way round the difficult ground: the way through it, which the move then pays with the 6" cap
        let through_difficult = avoid_diff && !arrives(&way) && search(false).filter(|w| arrives(w)).map(|w| way = w).is_some();
        // no way at all, or one that leads no nearer: the walk toward the goal as before
        if dist(*way.last()?, goal) >= dist(centre, goal) {
            if super::super::plain_memo::trace_rules_on() {
                eprintln!("[core] {}: no way to the marker, walking as before", state.key(self.si));
            }
            return None;
        }
        let cut_short = (!arrives(&way)).then_some((avoid_diff, self.avoid_dang));
        Some(Way { ledges: self.walls_and_ledges().1, points: way, cut_short, through_difficult })
    }

    /// The way this pass walks on. One that was cut short does not hold a pass which walks through ground the search had
    /// to avoid: that pass aims at the goal itself, as before.
    pub(super) fn way_for(&self, avoid_diff: bool, avoid_dang: bool) -> Option<&Way> {
        let opens = |(diff, dang): (bool, bool)| (diff && !avoid_diff) || (dang && !avoid_dang);
        self.way.as_ref().filter(|w| !w.cut_short.is_some_and(opens))
    }

    /// Where this pass aims with `reach_in` to walk: that far along the way, or the goal where there is none.
    pub(super) fn aim(&self, reach_in: f64, avoid_diff: bool, avoid_dang: bool) -> V3 {
        let Some(way) = self.way_for(avoid_diff, avoid_dang) else { return self.goal };
        let cut = trim_polyline_priced_strict(&way.points, reach_in, &way.ledges, 1.0);
        let p = cut.last().copied().unwrap_or(way.points[0]);
        let [x, z] = super::super::gate::to_world_f32(p, self.t.board_in());
        [x, self.goal[1], z]
    }
}

/// A way once found, with the climbs that are priced on it.
#[derive(Clone)]
pub(super) struct Way {
    points: Vec<V2>,
    ledges: Vec<Ledge>,
    /// The avoid flags it was searched with, where it did not arrive.
    cut_short: Option<(bool, bool)>,
    /// Only a way through difficult ground arrives: no pass of this move routes round it.
    pub(super) through_difficult: bool,
}
