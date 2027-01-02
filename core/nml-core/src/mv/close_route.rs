//! The route and the ground of one model's own move, for the charge close-in (GF / AoF 3.6 Charge Moves: each charging
//! model into base contact, or as close as possible; the next step places them): may a model of radius `r` stand at a spot (on the
//! board, clear of every base and wall, not on a house, not on forbidden ground), and how long is its shortest clear path
//! from an origin - straight, else over a visibility graph of waypoints round wall ends and bases (Dijkstra). All inches,
//! f64; walls as segments, bases as discs. Pure: nothing here moves a model.

use super::form::{components_r, max_edge_spread_r};
use super::geom2::{seg_seg_distance, V2};
use super::step::{UNSTABLE_MOVE_IN, UNSTABLE_SLACK_IN};
use crate::terrain::{self, Terrain};
use crate::IN2M;

/// Largest true overlap tolerated against another base (inches).
pub const OVERLAP_TOL_IN: f64 = 0.001;
/// A route's clearance from a wall, beyond the base radius (inches).
pub const WALL_CLEAR_IN: f64 = 0.001 / IN2M;
/// Ground the route samples for terrain, inches.
pub const TERRAIN_STEP_IN: f64 = 0.5;
/// Waypoints stand at least this far outside a wall end or a base (inches).
pub const WAY_CLEAR_IN: f64 = 0.05;
/// Waypoints per wall end or base.
pub const WAY_BEARINGS: usize = 8;

/// A wall segment, inches.
pub type Seg = [[f64; 2]; 2];

/// One base on the board: centre and radius, inches.
#[derive(Clone, Copy, Debug)]
pub struct Disc {
    pub c: [f64; 2],
    pub r: f64,
}

/// A world position (metres) in the board's inch frame.
pub fn inch(p: [f64; 3]) -> [f64; 2] {
    [p[0] / IN2M, p[2] / IN2M]
}

pub fn dist(a: [f64; 2], b: [f64; 2]) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

pub fn v2(a: [f64; 2]) -> V2 {
    [a[0] as f32, a[1] as f32]
}

/// Distance from `p` to the segment `a`-`b`, f64.
pub fn pseg(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let ab = [b[0] - a[0], b[1] - a[1]];
    let l2 = ab[0] * ab[0] + ab[1] * ab[1];
    let t = if l2 <= 0.0 { 0.0 } else { (((p[0] - a[0]) * ab[0] + (p[1] - a[1]) * ab[1]) / l2).clamp(0.0, 1.0) };
    dist(p, [a[0] + ab[0] * t, a[1] + ab[1] * t])
}

/// The margin of `apart`, inches: a wall is measured in f32.
const NEAR_GUARD_IN: f64 = 0.001;

/// Do the boxes round `a` and `b` lie further than `within` apart on one axis? Then so do the two, and nothing has to be measured.
/// A point is the segment from itself to itself.
fn apart(a: &Seg, b: &Seg, within: f64) -> bool {
    let beyond = |a: &Seg, b: &Seg, k: usize| a[0][k].min(a[1][k]) - b[0][k].max(b[1][k]) > within + NEAR_GUARD_IN;
    (0..2).any(|k| beyond(a, b, k) || beyond(b, a, k))
}

/// Does a base of radius `r` at `c` overlap the base `o`?
fn on_disc(c: [f64; 2], r: f64, o: &Disc) -> bool {
    !apart(&[c; 2], &[o.c; 2], o.r + r) && dist(c, o.c) - o.r - r < -OVERLAP_TOL_IN
}

/// Does a base of radius `r` at `c` stand at the wall `w`, nearer than the route keeps?
fn at_wall(c: [f64; 2], r: f64, w: &Seg) -> bool {
    !apart(&[c; 2], w, r + WALL_CLEAR_IN) && pseg(c, w[0], w[1]) < r + WALL_CLEAR_IN
}

/// What the unit's one Dangerous test (GF / AoF 3.6.1, Dangerous and Unstable Terrain) opens on a charge's way.
#[derive(Clone, Copy, Debug, PartialEq, PartialOrd)]
pub enum Toll {
    /// No test is taken: Dangerous ground is shut, and so is a ruin (Unstable) for a model whose whole way is over 6".
    Free,
    /// The test is taken: a ruin may be crossed on any way.
    Unstable,
    /// The test is taken for Dangerous ground too: neither stops a leg or an end.
    Dangerous,
}

/// The ground one unit moves over: the board, and what the unit may cross.
pub struct Ground<'a> {
    pub t: &'a Terrain,
    /// Flying: walls and terrain do not stop the route (a flier still may not END on a house).
    pub flying: bool,
    /// So many inches from the start of the way may lead through Difficult ground (`close_in::Passage`).
    pub difficult_in: f64,
    /// From `EPOCH_199_MARK_GRANTS`: a leg is measured with the whole base (`Terrain::way_crosses`), as every other way is.
    pub whole_base: bool,
    /// The Dangerous test the unit takes on this way (a ruin is read from `whole_base` on).
    pub toll: Toll,
    /// The ground that is counted later is read with a base so many inches wider than the mover, whose count takes the whole circle.
    pub wide_in: f64,
}

impl Ground<'_> {
    /// May a base of radius `r` stand at `c`: on the board (`half` = half the table), clear of every disc and wall, not on
    /// a house, and (a walker) not on forbidden ground?
    pub fn spot_legal(&self, c: [f64; 2], r: f64, discs: &[Disc], walls: &[Seg], houses: &[Seg], half: [f64; 2]) -> bool {
        let off = |w: &Seg| at_wall(c, r, w);
        c[0].abs() <= half[0] - r && c[1].abs() <= half[1] - r && !discs.iter().any(|o| on_disc(c, r, o))
            && !walls.iter().any(off) && !self.t.solid_at(c[0], c[1]) && !houses.iter().any(off) && (self.flying || self.ground_ok(c))
    }

    /// Not Dangerous ground, not a container, and no Difficult ground where none of the way may lead through it; else the leg to `c` tells.
    pub fn ground_ok(&self, c: [f64; 2]) -> bool {
        let ty = self.t.type_at([(c[0] * IN2M) as f32, 0.0, (c[1] * IN2M) as f32]);
        !(ty == terrain::DANGEROUS && self.toll < Toll::Dangerous || ty == terrain::CONTAINER || (terrain::is_difficult(ty) && self.difficult_in <= 0.0))
    }

    /// A leg is clear: no wall within the radius, no disc crossed (a disc the start already touches - a packed formation -
    /// does not block leaving it), and a walker's ground allowed along it: the whole base, or its centre every `TERRAIN_STEP_IN`.
    /// `gone` = the inches of the way before it.
    pub fn leg_clear(&self, a: [f64; 2], b: [f64; 2], gone: f64, r: f64, discs: &[Disc], walls: &[Seg]) -> bool {
        if walls.iter().any(|w| !apart(&[a, b], w, r + WALL_CLEAR_IN) && seg_seg_distance(v2(a), v2(b), v2(w[0]), v2(w[1])) < r + WALL_CLEAR_IN)
            || discs.iter().any(|o| !apart(&[a, b], &[o.c; 2], o.r + r) && dist(a, o.c) - o.r - r > -OVERLAP_TOL_IN && pseg(o.c, a, b) - o.r - r < -OVERLAP_TOL_IN) {
            return false;
        }
        if self.whole_base {
            let world = |p: [f64; 2]| [(p[0] * IN2M) as f32, 0.0, (p[1] * IN2M) as f32];
            let wide = r + self.wide_in;
            let shut = |r: f64, class| self.t.way_crosses(world(a), world(b), r * IN2M, class);
            let held = crate::activation::start_step::used_up(world(a), world(b), self.difficult_in - gone, dist(a, b));
            return self.flying || !(shut(r, |k| k == terrain::CONTAINER) || self.toll < Toll::Dangerous && shut(wide, terrain::is_dangerous)
                || self.toll == Toll::Free && shut(wide, terrain::is_unstable) || held.is_some_and(|a| self.t.way_crosses(a, world(b), wide * IN2M, terrain::is_difficult)));
        }
        let steps = (dist(a, b) / TERRAIN_STEP_IN).ceil().max(1.0) as usize;
        self.flying || (1..=steps).all(|k| {
            let f = k as f64 / steps as f64;
            self.ground_ok([a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f])
        })
    }

    /// `route_on` for the mover's whole way: without a test a ruin is open to a way of up to 6" only, so that way is looked for
    /// first, on a graph of its own.
    #[allow(clippy::too_many_arguments)]
    pub fn route_len(&self, [any, short]: &mut [Option<Router>; 2], p: [f64; 2], c: [f64; 2], r: f64, budget: f64, discs: &[Disc],
        walls: &[Seg], half: [f64; 2]) -> Option<f64> {
        let cap = UNSTABLE_MOVE_IN + UNSTABLE_SLACK_IN;
        if self.whole_base && self.toll == Toll::Free && dist(p, c) <= cap {
            let len = Ground { toll: Toll::Unstable, ..*self }.route_on(short, p, c, r, budget.min(cap), discs, walls, half);
            if len.is_some() || budget <= cap { return len; }
        }
        self.route_on(any, p, c, r, budget, discs, walls, half)
    }

    /// The route's length from `p` to `c`: straight when clear, else over the mover's waypoint graph (`router`, built on
    /// first use and kept: its discs and walls do not move); `None` when no route fits `budget`.
    #[allow(clippy::too_many_arguments)]
    fn route_on(&self, router: &mut Option<Router>, p: [f64; 2], c: [f64; 2], r: f64, budget: f64, discs: &[Disc], walls: &[Seg],
        half: [f64; 2]) -> Option<f64> {
        let straight = dist(p, c);
        if straight <= budget && self.leg_clear(p, c, 0.0, r, discs, walls) { return Some(straight); }
        let g = router.get_or_insert_with(|| self.router(p, r, budget, discs, walls, half));
        let mut best: Option<f64> = None;
        for (k, w) in g.nodes.iter().enumerate() {
            let len = g.d[k] + dist(*w, c);
            if len.is_finite() && len <= budget && best.is_none_or(|b| len < b) && self.leg_clear(*w, c, g.d[k], r, discs, walls) {
                best = Some(len);
            }
        }
        best
    }

    /// The waypoint graph of one mover from `p`: `WAY_BEARINGS` points round every wall end and every disc within reach, on
    /// a ring far enough out that the leg between two neighbours still clears what it circles (a chord dips to
    /// `cos(pi / WAY_BEARINGS)` of the radius), kept when within `budget` of `p` and standing clear; `d` = the shortest
    /// clear path to each (Dijkstra; a leg is checked only when it would improve a node inside the budget).
    pub fn router(&self, p: [f64; 2], r: f64, budget: f64, discs: &[Disc], walls: &[Seg], half: [f64; 2]) -> Router {
        let ring = |inner: f64| inner / (std::f64::consts::PI / WAY_BEARINGS as f64).cos() + WAY_CLEAR_IN;
        let mut hubs: Vec<([f64; 2], f64)> = Vec::new();
        for e in walls.iter().flat_map(|w| [w[0], w[1]]) {
            if dist(p, e) <= budget + r + WAY_CLEAR_IN && !hubs.iter().any(|q| dist(q.0, e) < 1e-6) {
                hubs.push((e, ring(r + WALL_CLEAR_IN)));
            }
        }
        hubs.extend(discs.iter().filter(|o| dist(p, o.c) <= budget + o.r + r + WAY_CLEAR_IN).map(|o| (o.c, ring(o.r + r))));
        let step = std::f64::consts::TAU / WAY_BEARINGS as f64;
        let mut nodes: Vec<[f64; 2]> = hubs.iter()
            .flat_map(|(c, rad)| (0..WAY_BEARINGS).map(move |k| [c[0] + rad * (k as f64 * step).cos(), c[1] + rad * (k as f64 * step).sin()]))
            .collect();
        nodes.retain(|w| dist(p, *w) <= budget && w[0].abs() <= half[0] - r && w[1].abs() <= half[1] - r
            && !discs.iter().any(|o| on_disc(*w, r, o)) && !walls.iter().any(|s| at_wall(*w, r, s)));
        let n = nodes.len();
        let mut d: Vec<f64> = nodes.iter()
            .map(|w| if dist(p, *w) <= budget && self.leg_clear(p, *w, 0.0, r, discs, walls) { dist(p, *w) } else { f64::INFINITY }).collect();
        let mut done = vec![false; n];
        while let Some(i) = (0..n).filter(|&k| !done[k] && d[k].is_finite()).min_by(|&a, &b| d[a].total_cmp(&d[b]).then(a.cmp(&b))) {
            done[i] = true;
            for j in 0..n {
                let l = d[i] + dist(nodes[i], nodes[j]);
                if !done[j] && l < d[j] && l <= budget && self.leg_clear(nodes[i], nodes[j], d[i], r, discs, walls) {
                    d[j] = l;
                }
            }
        }
        Router { nodes, d }
    }
}

/// One mover's waypoint graph (`Ground::router`): the waypoints and the shortest clear path from the origin to each.
pub struct Router {
    pub nodes: Vec<[f64; 2]>,
    pub d: Vec<f64>,
}

/// How many pieces the unit's chain falls into (1" links, base edge to base edge).
pub fn split_count(pos: &[[f64; 2]], radii: &[f64]) -> usize {
    components_r(&pos.iter().map(|q| v2(*q)).collect::<Vec<V2>>(), radii).len()
}

/// The chain's spread: within `chain_in`, or no wider than it already was (`before`).
pub fn spread_ok(chain_in: f64, trial: &[[f64; 2]], radii: &[f64], before: &[[f64; 2]]) -> bool {
    let spread = |q: &[[f64; 2]]| max_edge_spread_r(&q.iter().map(|x| v2(*x)).collect::<Vec<V2>>(), radii);
    let s = spread(trial);
    s <= chain_in + 1e-6 || s <= spread(before) + 1e-6
}
