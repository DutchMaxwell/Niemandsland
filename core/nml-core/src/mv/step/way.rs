//! The way to a marker (`PENDING_EPOCH_WAY_TO_MARKER`): a plain move whose goal is a marker walks toward the point where
//! its band ends ON the way there, not toward the point on the straight line. The way is searched once, for the unit's
//! centre; the move toward that point is the move as it always was, with the band as its allowance.

use super::super::{polyline_length, EPS};
use super::*;

/// A way search is granted this many inches: longer than any way across a table.
const WHOLE_WAY_IN: f64 = 400.0;
/// A way held up after less than this has not left its start.
const NEARLY_STILL_IN: f64 = 1.0;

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
/// there where one arrives (or enemies hold it), and no more than the straight line over the table from the living
/// unit `si` otherwise.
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

/// The node count of the one last search for a marker way, taken when every search at the planner's own count has
/// found none: a passage far to the side of the straight line takes more than 320 nodes.
const LAST_WAY_GUARD: i64 = 1000;

/// The inches left along `way` from the place on it nearest to `p`, the way from `p` to it included.
fn left_along(way: &[V2], p: V2) -> f64 {
    let mut after = 0.0;
    let mut best = (f64::INFINITY, f64::INFINITY);
    for w in way.windows(2).rev() {
        let len = dist(w[0], w[1]);
        let d = [f64::from(w[1][0] - w[0][0]), f64::from(w[1][1] - w[0][1])];
        let along = if len > 0.0 {
            ((f64::from(p[0] - w[0][0]) * d[0] + f64::from(p[1] - w[0][1]) * d[1]) / (len * len)).clamp(0.0, 1.0)
        } else {
            0.0
        };
        let foot = [w[0][0] + (d[0] * along) as f32, w[0][1] + (d[1] * along) as f32];
        let off = dist(p, foot);
        if off < best.0 {
            best = (off, off + after + len * (1.0 - along));
        }
        after += len;
    }
    best.1
}

/// `way` up to the first place inside one of `zones` (a zone the start already stands in does not hold it).
fn up_to_zones(way: &[V2], zones: &[Zone]) -> Vec<V2> {
    let Some(&start) = way.first() else { return Vec::new() };
    let mut out = vec![start];
    for w in way.windows(2) {
        let d = [f64::from(w[1][0] - w[0][0]), f64::from(w[1][1] - w[0][1])];
        let len2 = d[0] * d[0] + d[1] * d[1];
        let mut first = 1.0f64;
        for z in zones.iter().filter(|z| dist(start, z.c) > z.r) {
            let f = [f64::from(w[0][0] - z.c[0]), f64::from(w[0][1] - z.c[1])];
            let (b, c) = (f[0] * d[0] + f[1] * d[1], f[0] * f[0] + f[1] * f[1] - z.r * z.r);
            let root = b * b - len2 * c;
            // a way that only touches the edge stays outside, as the movement itself allows
            if len2 > 0.0 && b < 0.0 && root > EPS * len2 {
                first = first.min(((-b - root.sqrt()) / len2).max(0.0));
            }
        }
        out.push([w[0][0] + (d[0] * first) as f32, w[0][1] + (d[1] * first) as f32]);
        if first < 1.0 {
            break;
        }
    }
    out
}

impl Move<'_> {
    /// The way to the goal in the planner's inches, from the unit's centre on. `None` = walk toward the goal as before.
    pub(super) fn way_to_marker(&self, avoid_diff: bool) -> Option<Way> {
        let own = self.way_found(avoid_diff, self.avoid_dang, false);
        // The computer weighs the way round Dangerous ground against the way through it, over the whole way: round, unless
        // that costs more than the test is worth (never less than one wound's worth). What the two are asked comes from the
        // goal of the whole order, never from where this band would land, and both are asked the same. The price of
        // difficult ground is not part of the comparison; the move pays it as always.
        if self.player || own.is_none() {
            return own;
        }
        let ground = terrain_cells(self.t, self.t.board_in(), false, false).0;
        let mid = |c: i32| ((f64::from(c) + 0.5) * terrain::CELL_IN) as f32;
        let danger: Vec<V2> = ground.iter().filter(|(_, k)| terrain::is_dangerous(**k as i32)).map(|(c, _)| [mid(c.0), mid(c.1)]).collect();
        if danger.is_empty() {
            return own;
        }
        // the way round: difficult ground avoided, and only where that finds nothing, walked through
        let avoid = !self.ignores_difficult
            && !targets_in(&self.pos, self.goal, WHOLE_WAY_IN, self.own_r_m, self.t, self.half, terrain::is_difficult);
        let wooded = ground.values().any(|k| terrain::is_difficult(*k as i32));
        let same = self.avoid_dang && (avoid == avoid_diff || !wooded);
        let Some(mut round) = (if same { own.clone() } else { self.way_found(avoid, true, false) }) else {
            return own;
        };
        let at = |p: V3| planner_point(p, self.t, self.rules_epoch);
        let n = self.pos.len() as f32;
        let centre = at(self.pos.iter().fold([0.0f32; 3], |a, p| [a[0] + p[0] / n, p[1], a[2] + p[2] / n]));
        let to = at(self.goal);
        // what a way that stops short still lacks, at least: the straight rest up to the marker
        let left = |w: &Way| w.points.last().map_or(0.0, |&e| (dist(e, to) - crate::OBJECTIVE_CONTROL_IN).max(0.0));
        // the second try inside a search is a short one: where the way still stops short, the wood is allowed from the start
        if avoid && wooded && !round.through_difficult && left(&round) > 0.0 {
            if let Some(w) = self.way_found(false, true, false).filter(|w| left(w) <= 0.0) {
                round = Way { through_difficult: true, ..w };
            }
        }
        let cost = polyline_length(&round.points) + left(&round);
        let worth = (self.wounds_now() as f64 / 6.0).max(1.0) * DANGER_INCHES_PER_WOUND;
        // the way through is only looked for where it can win: no way is shorter than the straight one, and a cell of a
        // shorter way lies within its length, plus the marker's reach and the cell's diagonal, of both its ends
        let reach = cost - worth + crate::OBJECTIVE_CONTROL_IN + std::f64::consts::SQRT_2 * terrain::CELL_IN;
        let can_win = cost > dist(centre, to) - crate::OBJECTIVE_CONTROL_IN + worth
            && danger.iter().any(|&c| dist(centre, c) + dist(c, to) <= reach);
        let over = can_win.then(|| self.way_found(avoid && !round.through_difficult, false, true)).flatten().filter(|w| left(w) <= 0.0);
        match over {
            Some(over) if cost - polyline_length(&over.points) > worth => {
                Some(Way { through_danger: true, through_difficult: round.through_difficult, ..over })
            }
            _ if left(&round) <= 0.0 => Some(round),
            // no way round arrives and none through pays: the move walks as it did
            _ => own,
        }
    }

    /// One way with its fallbacks. `dang`: Dangerous ground is routed round; `open`: it is priced like open ground.
    fn way_found(&self, avoid_diff: bool, dang: bool, open: bool) -> Option<Way> {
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
        let guard = std::cell::Cell::new(self.guard);
        // `foes` false: the enemies' zones are left out of the search
        let search = |avoid_diff: bool, foes: bool| {
            let mut call = self.build_call(to_goal, WHOLE_WAY_IN, avoid_diff, dang);
            if open {
                call.grid.retain(|_, k| !terrain::is_dangerous(*k as i32));
            }
            call.model_pos = vec![centre];
            call.delta = [goal[0] - centre[0], goal[1] - centre[1]];
            call.opts.radii = vec![self.own_r_m / IN2M];
            call.opts.charge_allowance = Some(WHOLE_WAY_IN);
            call.opts.difficult_cap_in = None;
            let zones = call.opts.zones.clone();
            if !foes {
                let theirs: Vec<V2> = (0..state.units())
                    .filter(|&u| state.player[u] != state.player[self.si])
                    .flat_map(|u| (0..state.positions[u].len()).map(move |m| Mover { unit: u, model: m }))
                    .map(|m| planner_point(pos_of(state, m), t, self.rules_epoch))
                    .collect();
                call.opts.zones.retain(|z| !theirs.contains(&z.c));
            }
            // a unit that stands on the goal has no way to search: the planner answers it with no trail at all
            plan_unit_step_call(&call, self.fast_planner, guard.get()).ok().and_then(|p| p.trails.into_iter().next().map(|w| (w, zones)))
        };
        let arrives = |w: &[V2]| w.last().is_some_and(|&e| dist(e, goal) <= crate::OBJECTIVE_CONTROL_IN);
        let (mut way, zones) = search(avoid_diff, true)?;
        // the way through Dangerous ground only counts where it arrives at once: no later look is spent on it
        if open && !arrives(&way) {
            return None;
        }
        // no way round the difficult ground: the way through it, which the move then pays with the 6" cap
        let through = avoid_diff && !arrives(&way);
        let mut through_difficult = through && search(false, true).filter(|(w, _)| arrives(w)).map(|(w, _)| way = w).is_some();
        let mut held_up = false;
        if !arrives(&way) {
            // no way past the enemies: the way without their zones, walked up to the first of them
            let found = |avoid_diff: bool| search(avoid_diff, false).map(|(w, _)| w).filter(|w| arrives(w));
            // a wood and the enemies may both stand in the way: then once more through the difficult ground
            let (clear, mut wooded) = (found(avoid_diff), None);
            if clear.is_none() && avoid_diff {
                wooded = found(false);
            }
            let through_open = wooded.is_some();
            let nearer = dist(*way.last()?, goal) < dist(centre, goal);
            match clear.or(wooded) {
                Some(open) => {
                    let held = up_to_zones(&open, &zones);
                    let still = dist(centre, *held.last()?) < NEARLY_STILL_IN;
                    if !(still && left_along(&open, *way.last()?) < left_along(&open, *held.last()?)) {
                        (way, held_up) = (held, true);
                        through_difficult |= through_open;
                    }
                }
                None => {
                    guard.set(LAST_WAY_GUARD);
                    if let Some((far, _)) = search(avoid_diff, true).filter(|(w, _)| arrives(w)) {
                        way = far;
                    } else if !nearer {
                        if super::super::plain_memo::trace_rules_on() {
                            eprintln!("[core] {}: no way to the marker, walking as before", state.key(self.si));
                        }
                        return None;
                    }
                }
            }
        }
        // a way the enemies hold up binds every pass: the unit may well stand still
        let cut_short = (!held_up && !arrives(&way)).then_some((avoid_diff, dang));
        Some(Way { ledges: self.walls_and_ledges().1, points: way, cut_short, through_difficult, avoid_dang: dang, through_danger: false })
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
    /// What the move avoids of Dangerous ground on this way.
    pub(super) avoid_dang: bool,
    /// The way goes through Dangerous ground because the way round costs more than the test is worth.
    pub(super) through_danger: bool,
}
