//! The way to a marker (`PENDING_EPOCH_WAY_TO_MARKER`): a plain move whose goal is a marker walks toward the point where
//! its band ends ON the way there, not toward the point on the straight line. The way is searched once, for the unit's
//! centre; the move toward that point is the move as it always was, with the band as its allowance.

use super::*;

/// A way search is granted this many inches: longer than any way across a table.
const WHOLE_WAY_IN: f64 = 400.0;
fn dist(a: V2, b: V2) -> f64 {
    g2::distance_to(a, b)
}

impl Move<'_> {
    /// The way to the goal in the planner's inches, from the unit's centre on. `None` = walk toward the goal as before.
    pub(super) fn way_to_marker(&self, avoid_diff: bool) -> Option<Way> {
        let (state, t) = (self.state, self.t);
        let marker = |o: &crate::state::Objective| {
            (o.pos[0] - f64::from(self.goal[0])).hypot(o.pos[2] - f64::from(self.goal[2])) < 0.001
        };
        if !rule_on(self.rules_epoch, crate::acts::PENDING_EPOCH_WAY_TO_MARKER) || self.flying
            || !state.objectives.iter().any(marker)
        {
            return None;
        }
        let n = self.pos.len() as f32;
        let centre_w = self.pos.iter().fold([0.0f32; 3], |a, p| [a[0] + p[0] / n, p[1], a[2] + p[2] / n]);
        let (centre, goal) = (planner_point(centre_w, t, self.rules_epoch), planner_point(self.goal, t, self.rules_epoch));
        let to_goal = [self.goal[0] - centre_w[0], 0.0, self.goal[2] - centre_w[2]];
        let mut call = self.build_call(to_goal, WHOLE_WAY_IN, avoid_diff, self.avoid_dang);
        call.model_pos = vec![centre];
        call.delta = [goal[0] - centre[0], goal[1] - centre[1]];
        call.opts.radii = vec![self.own_r_m / IN2M];
        call.opts.charge_allowance = Some(WHOLE_WAY_IN);
        call.opts.difficult_cap_in = None;
        // A way round leaves the box of the straight line: the whole table's solid ground counts.
        let board = t.board_in();
        let margin = board[0] + board[1];
        call.opts.forbid_cells = fine_cells(&call.model_pos, call.delta, board, margin, t, &|w| {
            let ty = t.type_at(w);
            ty == terrain::CONTAINER || ty == terrain::RUINS || ty == terrain::DANGEROUS
        });
        let search = |c: &MoveCall| plan_unit_step_call(c, self.fast_planner, self.guard).ok().map(|p| p.trails[0].clone());
        let way = search(&call)?;
        // no way at all, or one that leads no nearer: the walk toward the goal as before
        if dist(*way.last()?, goal) >= dist(centre, goal) {
            if super::super::plain_memo::trace_rules_on() {
                eprintln!("[core] {}: no way to the marker, walking as before", state.key(self.si));
            }
            return None;
        }
        let ledges = std::mem::take(&mut call.opts.ledges);
        Some(Way { points: way, ledges })
    }

    /// Where this move aims with `reach_in` to walk: that far along the way, or the goal where there is none.
    pub(super) fn aim(&self, reach_in: f64) -> V3 {
        let Some(way) = &self.way else { return self.goal };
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
}
