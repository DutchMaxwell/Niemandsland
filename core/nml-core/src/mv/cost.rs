//! The movement planner's predicates and soft costs —
//! `step_blocked`,
//! `terrain_cost_at`, `segment_cost` and `cspace_blocked`,
//! plus the `wall_blocks` / `zone_blocks` leaves they stand on.
//!
//! These four are what `theta::theta_star_b` evaluates per edge — around 300k
//! calls per `plan_unit_step` — so they are the whole reason the GDScript
//! planner costs 177 s a game.
//!
//! NOTE ON BOARD BOUNDS: `step_blocked` does NOT test them. The board only ever
//! bounds the search through `theta::theta_star_b`'s `nx`/`ny` cell range
//! and through `pull::board_clamp` in the walk and the solver, never inside
//! the step predicate. The port keeps that split.

use std::collections::{HashMap, HashSet};

use super::geom2::{
    distance_to, lerp, point_seg_distance, seg_seg_distance_apart, segments_cross, trim_polyline, V2,
};
use super::{
    is_dangerous, is_difficult, is_unstable, CELL_IN, DANGEROUS_COST_MULT, DIFFICULT_COST_MULT,
    EPS, PLAN_CELL_IN, T_NONE,
};

/// rules 3.6: a move of 6" or less through a ruin does NOT risk the Dangerous test; a longer leg
/// prices ruin ground at the Dangerous multiplier (movement_planner.gd `UNSTABLE_MOVE_IN`).
const UNSTABLE_MOVE_IN: f64 = 6.0;

/// A wall segment in the planner's inch frame — `[a, b]`, the shape
/// `step_blocked` passes to `wall_blocks` as two endpoints.
pub type Wall = [V2; 2];

/// `TerrainRules` typed cell grid — `Vector2i -> TerrainType`, terrain_rules.gd:157.
pub type Grid = HashMap<(i32, i32), i64, CellBuild>;

/// One of the `avoid_cells` / `avoid_fine` / `forbid_cells` sets (`Vector2i -> true`).
pub type CellSet = HashSet<(i32, i32), CellBuild>;

/// The cell grids are probed once per planner step, so SipHash (the std default) was ~35 % of the
/// route planner (aifix preselect-speed profile). A multiplicative Fx-style hasher over the two `i32`
/// coordinates is enough for these small, trusted, integer keys; the grids are only looked up and
/// never iterated for a result, so no order-dependence rides on the hasher.
#[derive(Default, Clone, Copy)]
pub struct CellHasher(u64);

impl CellHasher {
    #[inline]
    fn add(&mut self, x: u64) {
        self.0 = (self.0.rotate_left(5) ^ x).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

impl std::hash::Hasher for CellHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        for &b in bytes {
            self.add(u64::from(b));
        }
    }
    #[inline]
    fn write_i32(&mut self, i: i32) {
        self.add(i as u32 as u64);
    }
    #[inline]
    fn finish(&self) -> u64 {
        self.0
    }
}

/// `BuildHasher` of `Grid` / `CellSet` (`Grid::default()` replaces `Grid::new()`).
pub type CellBuild = std::hash::BuildHasherDefault<CellHasher>;

/// An `opts["zones"]` entry — `{"c": Vector2, "r": float}`, movement_planner.gd:214.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Zone {
    pub c: V2,
    pub r: f64,
    /// From `EPOCH_199_MARK_GRANTS`, the 1" round another unit's model: the whole leg decides whether a model on the ring or
    /// inside it may leave (`zone_stops`).
    pub whole_leg: bool,
}

/// An `opts["ledges"]` entry (heights B2, movement_planner.gd `ledge_crossings`) — a climbable edge
/// `{"a", "b", "dy_in"}`: a leg crossing it pays `dy_in` inches on top of its flat length (GF p.11).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ledge {
    pub a: V2,
    pub b: V2,
    pub dy_in: f64,
}

/// GF Advanced Rules v3.6.0 p.11: short terrain up to 1" tall may be ignored for movement.
pub const CLIMB_FREE_IN: f64 = 1.0;
/// GF p.11: pieces over 3" tall are impassable — such ledges stay walls.
pub const LEDGE_CLIMB_MAX_IN: f64 = 3.0;
/// A model that cannot pay a climb halts this far short of the ledge.
pub const LEDGE_STOP_IN: f64 = 0.05;

pub fn ledge_crossings(a: V2, b: V2, ledges: &[Ledge]) -> Vec<(f64, f64)> {
    ledge_crossings_indexed(a, b, ledges).into_iter().map(|(t, dy, _)| (t, dy)).collect()
}

/// Like [`ledge_crossings`], also returning each crossed ledge's index in `ledges`.
pub fn ledge_crossings_indexed(a: V2, b: V2, ledges: &[Ledge]) -> Vec<(f64, f64, usize)> {
    let mut out: Vec<(f64, f64, usize)> = Vec::new();
    for (li, l) in ledges.iter().enumerate() {
        let bv = [b[0] - a[0], b[1] - a[1]];
        let ablen = bv[0] * bv[0] + bv[1] * bv[1];
        if ablen <= 0.0 {
            continue;
        }
        let bn = [bv[0] / ablen, bv[1] / ablen];
        let rot = |p: V2| -> [f32; 2] {
            let (px, py) = (p[0] - a[0], p[1] - a[1]);
            [px * bn[0] + py * bn[1], py * bn[0] - px * bn[1]]
        };
        let (c, d) = (rot(l.a), rot(l.b));
        // Godot 4: both ends strictly on one side (CMP_EPSILON band) or parallel (`is_equal_approx`) → none;
        // a leg that only touches an edge's end still crosses it.
        const CMP: f32 = 0.00001;
        let approx = |x: f32, y: f32| x == y || (x - y).abs() < (CMP * x.abs()).max(CMP);
        if (c[1] < -CMP && d[1] < -CMP) || (c[1] > CMP && d[1] > CMP) || approx(c[1], d[1]) {
            continue;
        }
        let abpos = d[0] + (c[0] - d[0]) * d[1] / (d[1] - c[1]);
        if !(0.0..=1.0).contains(&abpos) {
            continue;
        }
        let hit = [a[0] + bv[0] * abpos, a[1] + bv[1] * abpos];
        out.push((distance_to(a, hit) / distance_to(a, b).max(EPS), l.dy_in, li));
    }
    out.sort_by(|x, y| x.0.total_cmp(&y.0));
    out
}

pub fn polyline_ledge_cost_dedup(points: &[V2], ledges: &[Ledge]) -> (f64, f64) {
    let (mut total, mut max_s, mut prev) = (0.0, 0.0f64, Vec::<usize>::new());
    for w in points.windows(2).filter(|w| !ledges.is_empty() && distance_to(w[0], w[1]) > EPS) {
        let mut next = Vec::new();
        for (t, dy, li) in ledge_crossings_indexed(w[0], w[1], ledges).into_iter().filter(|&(t, _, li)| !(t <= 1e-4 && prev.contains(&li))) {
            total += dy; max_s = max_s.max(dy); if t >= 1.0 - 1e-4 { next.push(li); }
        }
        prev = next;
    }
    (total, max_s)
}

/// `MovementPlanner.ledge_cost` — the climb inches the straight leg a→b pays.
pub fn ledge_cost(a: V2, b: V2, ledges: &[Ledge]) -> f64 {
    ledge_crossings(a, b, ledges).iter().map(|c| c.1).sum()
}

/// `MovementPlanner.trim_polyline_priced` (GF p.11: a climb is movement spent, up and down alike): each leg pays its
/// length plus the `dy_in` of every ledge it crosses, and the polyline ends where `max_len` runs out or `LEDGE_STOP_IN`
/// short of a ledge it can no longer pay. `ledges` share the points' frame; `climb_scale` turns `dy_in` into the points'
/// length unit (1.0 for inches). A polyline that crosses no ledge trims exactly like `trim_polyline`.
pub fn trim_polyline_priced(points: &[V2], max_len: f64, ledges: &[Ledge], climb_scale: f64) -> Vec<V2> {
    trim_polyline_priced_inner(points, max_len, ledges, climb_scale, false)
}

/// Like [`trim_polyline_priced`], except a ledge crossing leaving zero movement past its edge also halts
/// `LEDGE_STOP_IN` short of the ledge (GF p.11) and shared-vertex hits across consecutive legs are deduplicated.
pub fn trim_polyline_priced_strict(points: &[V2], max_len: f64, ledges: &[Ledge], climb_scale: f64) -> Vec<V2> {
    trim_polyline_priced_inner(points, max_len, ledges, climb_scale, true)
}

fn trim_polyline_priced_inner(points: &[V2], max_len: f64, ledges: &[Ledge], climb_scale: f64, strict: bool) -> Vec<V2> {
    if ledges.is_empty() || points.len() <= 1 || max_len <= 0.0 {
        return trim_polyline(points, max_len);
    }
    let (mut out, mut spent, mut prev_end) = (vec![points[0]], 0.0f64, Vec::<usize>::new());
    for i in 1..points.len() {
        let leg = distance_to(points[i - 1], points[i]);
        if leg <= EPS {
            continue;
        }
        let crossings: Vec<_> = ledge_crossings_indexed(points[i - 1], points[i], ledges).into_iter()
            .filter(|&(t, _, li)| !(strict && t <= 1e-4 && prev_end.contains(&li))).collect();
        let (mut paid, mut stop_t, mut blocked) = (0.0f64, (max_len - spent) / leg, false);
        for &(t, dy, _) in &crossings {
            let dy = dy * climb_scale;
            if if strict { t * leg + paid + dy >= max_len - spent - EPS } else { t * leg + paid + dy > max_len - spent + EPS } {
                stop_t = ((max_len - spent - paid) / leg).min(t - LEDGE_STOP_IN * climb_scale / leg);
                blocked = true; break;
            }
            paid += dy;
            stop_t = (max_len - spent - paid) / leg;
        }
        if !blocked && spent + leg + paid <= max_len + EPS {
            out.push(points[i]); spent += leg + paid;
            prev_end = crossings.iter().filter(|&&(t, _, _)| t >= 1.0 - 1e-4).map(|&(_, _, li)| li).collect();
            continue;
        }
        if stop_t > EPS {
            out.push(lerp(points[i - 1], points[i], stop_t.min(1.0)));
        }
        break;
    }
    out
}

/// The subset of `opts` the step/cost layer reads. Everything else in the
/// planner's `opts` dictionary belongs to a later stage.
#[derive(Clone, Copy, Debug)]
pub struct StepOpts<'a> {
    /// `opts["ledges"]` — climbable edges priced by `segment_cost` and spent by the walk.
    pub ledges: &'a [Ledge],
    /// `opts["clearance"]` — the moving model's base radius + `CLEARANCE_EPS_IN`.
    pub clearance: f64,
    /// `opts["zones"]` — no-go discs. NOTE the flow rebuilds this per model.
    pub zones: &'a [Zone],
    /// `opts["avoid_cells"]` — coarse (3") go-around set.
    pub avoid_cells: &'a CellSet,
    /// `opts["avoid_fine"]` — base-inflated 1" set. The sequential flow's own
    /// per-model option dicts (movement_planner.gd:1091) DO NOT carry this key,
    /// so it is empty on every edge the flow's Theta* evaluates.
    pub avoid_fine: &'a CellSet,
    /// STANDALONE_SWEEP_A_2026-09-14, rows `Dangerous Terrain Debuff` /
    /// `Difficult Terrain Debuff` — the moving unit's granted terrain debuffs
    /// (the FROZEN `EPOCH_27_TERRAIN_DEBUFF`). The carried rule prices the
    /// same way the cell does: Dangerous first, then Difficult, exactly the
    /// cell order below. False on every call recorded before the gate.
    pub dangerous_debuff: bool,
    pub difficult_debuff: bool,
    /// rules 3.6 (EPOCH_73_V36): ruin ground is Unstable — a leg longer than 6" prices a RUINS sample
    /// at `DANGEROUS_COST_MULT`, a shorter leg keeps it as ground. False on every earlier call.
    pub unstable_danger: bool,
}

/// An empty cell set, for callers that have no `avoid_*` sets.
pub fn empty_cells() -> &'static CellSet {
    static EMPTY: std::sync::OnceLock<CellSet> = std::sync::OnceLock::new();
    EMPTY.get_or_init(CellSet::default)
}

impl<'a> StepOpts<'a> {
    /// Walls-and-zones only — the legacy `opts = {}` shape plus a clearance.
    pub fn new(clearance: f64, zones: &'a [Zone]) -> Self {
        StepOpts {
            ledges: &[],
            clearance,
            zones,
            avoid_cells: empty_cells(),
            avoid_fine: empty_cells(),
            dangerous_debuff: false,
            difficult_debuff: false,
            unstable_danger: false,
        }
    }
}

/// `TerrainRules.cell_of` — terrain_rules.gd:153. `int(floor(p.x / cell_size))`
/// on Variant floats, i.e. f64 over f32-exact components.
#[inline]
pub fn cell_of(p: V2, cell_size: f64) -> (i32, i32) {
    (
        (p[0] as f64 / cell_size).floor() as i32,
        (p[1] as f64 / cell_size).floor() as i32,
    )
}

/// The f32 rounding guard of the wall culling in `step_blocked`, inches.
const WALL_CULL_GUARD: f64 = 1e-3;

/// `wall_blocks`. A crossing always
/// blocks; with clearance the step may not dip inside the inflated band, unless
/// it STARTED inside, where only distance-improving escapes are legal.
#[inline]
pub fn wall_blocks(p: V2, c: V2, wa: V2, wb: V2, clearance: f64) -> bool {
    if segments_cross(p, c, wa, wb) {
        return true;
    }
    if clearance <= 0.0 {
        return false;
    }
    // `segments_cross` was just answered false, so the crossing arm of `seg_seg_distance` cannot fire.
    if seg_seg_distance_apart(p, c, wa, wb) >= clearance {
        return false;
    }
    let d_p = point_seg_distance(p, wa, wb);
    if d_p >= clearance - EPS {
        return true;
    }
    point_seg_distance(c, wa, wb) <= d_p + EPS
}

/// `zone_blocks`. The step may
/// neither cross the disc nor end inside it; a model starting inside may only
/// move outward.
#[inline]
pub fn zone_blocks(p: V2, c: V2, centre: V2, r: f64) -> bool {
    if point_seg_distance(centre, p, c) >= r {
        return false;
    }
    let d_p = distance_to(p, centre);
    if d_p >= r - EPS {
        return true;
    }
    distance_to(c, centre) <= d_p + EPS
}

/// Does the disc stop a model on its way from `p` to `c`? With `whole_leg` a leg is free when it never comes nearer to the centre
/// than its start: a model on the ring or inside it walks away, and no leg runs through the disc and out behind it. Without
/// it `zone_blocks` answers as in every older game: from exactly on the ring no way is free.
#[inline]
pub fn zone_stops(p: V2, c: V2, z: &Zone) -> bool {
    if !z.whole_leg {
        return zone_blocks(p, c, z.c, z.r);
    }
    let near = point_seg_distance(z.c, p, c);
    near < z.r && near < distance_to(p, z.c) - EPS
}

/// `MovementPlanner.path_crosses_wall` reached through `step_blocked`'s
/// clearance-zero branch — movement_planner.gd:220.
#[inline]
pub fn path_crosses_wall_opt(p: V2, c: V2, walls: &[Wall]) -> bool {
    super::geom2::path_crosses_wall(p, c, walls)
}

/// `MovementPlanner.step_blocked` — movement_planner.gd:214. The order matters:
/// walls (base-aware when `clearance > 0`, else the raw crossing test), then
/// every no-go disc, then the coarse avoid set, then the fine one. Each cell
/// set only blocks a step that ENTERS it from outside (escape is always legal).
pub fn step_blocked(p: V2, c: V2, walls: &[Wall], opts: &StepOpts) -> bool {
    if opts.clearance > 0.0 {
        // Exact culling (aifix preselect-speed): a wall whose box lies farther than the clearance
        // (+ an f32 rounding guard) from the step's box can neither cross the step nor come within
        // `clearance` of it, so `wall_blocks` would answer false — skip it without the 4 distance tests.
        let q = QueryBox::new(p, c, opts.clearance);
        for w in walls {
            if q.may_touch(w) && wall_blocks(p, c, w[0], w[1], opts.clearance) {
                return true;
            }
        }
    } else if path_crosses_wall_opt(p, c, walls) {
        return true;
    }
    non_wall_blocked(p, c, opts)
}

/// The step's bounding box grown by `clearance` + the f32 guard: a wall outside it cannot block the step.
struct QueryBox {
    lo_x: f64,
    hi_x: f64,
    lo_y: f64,
    hi_y: f64,
}

impl QueryBox {
    #[inline]
    fn new(p: V2, c: V2, clearance: f64) -> QueryBox {
        let m = clearance + WALL_CULL_GUARD;
        QueryBox {
            lo_x: (p[0].min(c[0]) as f64) - m,
            hi_x: (p[0].max(c[0]) as f64) + m,
            lo_y: (p[1].min(c[1]) as f64) - m,
            hi_y: (p[1].max(c[1]) as f64) + m,
        }
    }

    #[inline]
    fn may_touch(&self, w: &Wall) -> bool {
        !((w[0][0].min(w[1][0]) as f64) > self.hi_x
            || (w[0][0].max(w[1][0]) as f64) < self.lo_x
            || (w[0][1].min(w[1][1]) as f64) > self.hi_y
            || (w[0][1].max(w[1][1]) as f64) < self.lo_y)
    }
}

/// Everything `step_blocked` asks AFTER the walls: the no-go discs, then the coarse and the fine avoid sets.
fn non_wall_blocked(p: V2, c: V2, opts: &StepOpts) -> bool {
    if !opts.zones.is_empty() {
        // `zone_blocks` answers false whenever the disc centre is `r` or more from the segment; a centre farther than
        // `r` (+ the f32 guard) from the segment's bounding box is, so those discs are skipped without the distance.
        let (lo_x, hi_x) = (p[0].min(c[0]) as f64, p[0].max(c[0]) as f64);
        let (lo_y, hi_y) = (p[1].min(c[1]) as f64, p[1].max(c[1]) as f64);
        for z in opts.zones {
            let r = z.r + WALL_CULL_GUARD;
            let (zx, zy) = (z.c[0] as f64, z.c[1] as f64);
            if zx < lo_x - r || zx > hi_x + r || zy < lo_y - r || zy > hi_y + r {
                continue;
            }
            if zone_stops(p, c, z) {
                return true;
            }
        }
    }
    if !opts.avoid_cells.is_empty()
        && opts.avoid_cells.contains(&cell_of(c, CELL_IN))
        && !opts.avoid_cells.contains(&cell_of(p, CELL_IN))
    {
        return true;
    }
    if !opts.avoid_fine.is_empty()
        && opts.avoid_fine.contains(&cell_of(c, PLAN_CELL_IN))
        && !opts.avoid_fine.contains(&cell_of(p, PLAN_CELL_IN))
    {
        return true;
    }
    false
}

/// A uniform grid over a wall list, built once per search (aifix route lane): `step_blocked` for one step asks only the
/// walls whose box overlaps the step's grown box, found through the buckets, instead of scanning all of them. The answer
/// is an OR over walls, so which walls are asked and in what order cannot change it — the same walls are the only ones
/// that can answer true (`QueryBox::may_touch` is applied to every candidate).
pub struct WallIndex<'a> {
    walls: &'a [Wall],
    ox: f64,
    oy: f64,
    nx: usize,
    ny: usize,
    start: Vec<u32>,
    ids: Vec<u32>,
}

/// Bucket edge in inches (a step of the planner is 1-3", a wall a few).
const WALL_BUCKET_IN: f64 = 6.0;
/// Below this many walls a scan beats the index.
const WALL_INDEX_MIN: usize = 8;

impl<'a> WallIndex<'a> {
    pub fn new(walls: &'a [Wall]) -> WallIndex<'a> {
        let (mut lo_x, mut lo_y, mut hi_x, mut hi_y) = (f64::INFINITY, f64::INFINITY, f64::NEG_INFINITY, f64::NEG_INFINITY);
        for w in walls {
            for e in w {
                lo_x = lo_x.min(e[0] as f64);
                hi_x = hi_x.max(e[0] as f64);
                lo_y = lo_y.min(e[1] as f64);
                hi_y = hi_y.max(e[1] as f64);
            }
        }
        if walls.len() < WALL_INDEX_MIN || !lo_x.is_finite() {
            return WallIndex { walls, ox: 0.0, oy: 0.0, nx: 0, ny: 0, start: Vec::new(), ids: Vec::new() };
        }
        let nx = (((hi_x - lo_x) / WALL_BUCKET_IN).floor() as usize + 1).min(64);
        let ny = (((hi_y - lo_y) / WALL_BUCKET_IN).floor() as usize + 1).min(64);
        let mut me = WallIndex { walls, ox: lo_x, oy: lo_y, nx, ny, start: vec![0; nx * ny + 1], ids: Vec::new() };
        for pass in 0..2 {
            let mut fill = me.start.clone();
            for (wi, w) in walls.iter().enumerate() {
                let (x0, x1) = me.span(w[0][0].min(w[1][0]) as f64, w[0][0].max(w[1][0]) as f64, me.ox, me.nx);
                let (y0, y1) = me.span(w[0][1].min(w[1][1]) as f64, w[0][1].max(w[1][1]) as f64, me.oy, me.ny);
                for by in y0..=y1 {
                    for bx in x0..=x1 {
                        let b = by * me.nx + bx;
                        if pass == 0 {
                            me.start[b + 1] += 1;
                        } else {
                            me.ids[fill[b] as usize] = wi as u32;
                            fill[b] += 1;
                        }
                    }
                }
            }
            if pass == 0 {
                for b in 0..me.nx * me.ny {
                    me.start[b + 1] += me.start[b];
                }
                me.ids = vec![0; me.start[me.nx * me.ny] as usize];
            }
        }
        me
    }

    /// The clamped bucket range of the interval [lo, hi] along one axis.
    #[inline]
    fn span(&self, lo: f64, hi: f64, origin: f64, n: usize) -> (usize, usize) {
        let f = |v: f64| (((v - origin) / WALL_BUCKET_IN).floor().max(0.0) as usize).min(n - 1);
        (f(lo), f(hi))
    }

    /// `step_blocked(p, c, walls, opts)` with the walls asked through the buckets.
    pub fn step_blocked(&self, p: V2, c: V2, opts: &StepOpts) -> bool {
        if self.nx == 0 || opts.clearance <= 0.0 {
            return step_blocked(p, c, self.walls, opts);
        }
        let q = QueryBox::new(p, c, opts.clearance);
        let (x0, x1) = self.span(q.lo_x, q.hi_x, self.ox, self.nx);
        let (y0, y1) = self.span(q.lo_y, q.hi_y, self.oy, self.ny);
        for by in y0..=y1 {
            for bx in x0..=x1 {
                let b = by * self.nx + bx;
                for &wi in &self.ids[self.start[b] as usize..self.start[b + 1] as usize] {
                    let w = &self.walls[wi as usize];
                    if q.may_touch(w) && wall_blocks(p, c, w[0], w[1], opts.clearance) {
                        return true;
                    }
                }
            }
        }
        non_wall_blocked(p, c, opts)
    }

    /// `cspace_blocked(a, b, walls, grid, opts)` through the index.
    pub fn cspace_blocked(&self, a: V2, b: V2, grid: &Grid, opts: &StepOpts) -> bool {
        self.step_blocked(a, b, opts) || cspace_tail(a, b, grid, opts)
    }
}

/// `terrain_cost_at`. `INF` is a
/// hard block (an avoided cell, coarse or fine); Dangerous and Difficult only
/// price a multiplier so the search may still enter them when the detour is
/// dearer. An EMPTY grid short-circuits to 1.0 before anything else is read —
/// including the avoid sets.
///
/// It does NOT consult `forbid_cells`: that set is read only by
/// `solve_formation` (:1588), the rest-position projection.
pub fn terrain_cost_at(p: V2, grid: &Grid, opts: &StepOpts) -> f64 {
    if grid.is_empty() {
        return 1.0;
    }
    terrain_cost_cells(cell_of(p, CELL_IN), cell_of(p, PLAN_CELL_IN), grid, opts)
}

/// `terrain_cost_at` for a point whose coarse and fine cells are known — the answer depends on nothing else. The grid
/// must not be empty (the caller's early return).
#[inline]
fn terrain_cost_cells(cell: (i32, i32), fine: (i32, i32), grid: &Grid, opts: &StepOpts) -> f64 {
    let t = *grid.get(&cell).unwrap_or(&T_NONE);
    if opts.avoid_cells.contains(&cell) {
        return f64::INFINITY;
    }
    if opts.avoid_fine.contains(&fine) {
        return f64::INFINITY;
    }
    if opts.dangerous_debuff || is_dangerous(t) {
        return DANGEROUS_COST_MULT;
    }
    if opts.difficult_debuff || is_difficult(t) {
        return DIFFICULT_COST_MULT;
    }
    1.0
}

/// `segment_cost`. Path integral of
/// the straight segment a→b: `ceil(span / (PLAN_CELL_IN * 0.5))` samples at the
/// SUB-INTERVAL MIDPOINTS, each weighted by its sub-length. An INF sample prices
/// as plain ground here — hard blocking is `cspace_blocked`'s job.
#[inline]
pub fn segment_cost(a: V2, b: V2, grid: &Grid, opts: &StepOpts) -> f64 {
    segment_cost_at(a, b, grid, opts, PLAN_CELL_IN * 0.5)
}

/// `segment_cost` with the resample length as a parameter — the shipped call is
/// `segment_cost` (`sample_in = PLAN_CELL_IN * 0.5 = 0.5"`). The parameter exists
/// only so the gate can prove the step count is load-bearing (RED PROOF).
pub fn segment_cost_at(a: V2, b: V2, grid: &Grid, opts: &StepOpts, sample_in: f64) -> f64 {
    segment_cost_core(a, b, grid, opts, sample_in, &mut |p| terrain_cost_at(p, grid, opts))
}

/// `segment_cost_at` over a cost function for the sample points (`terrain_cost_at`, or the planner's memo of it).
#[inline]
fn segment_cost_core(
    a: V2, b: V2, grid: &Grid, opts: &StepOpts, sample_in: f64, cost: &mut impl FnMut(V2) -> f64,
) -> f64 {
    let span = distance_to(a, b);
    if grid.is_empty() || span <= EPS {
        return span + ledge_cost(a, b, opts.ledges);
    }
    let steps = ((span / sample_in).ceil() as i64).max(1);
    let sub = span / steps as f64;
    // rules 3.6: only a leg LONGER than 6" prices its ruin samples as Dangerous ground.
    let unstable = opts.unstable_danger && span > UNSTABLE_MOVE_IN;
    let mut total = 0.0f64;
    for i in 0..steps {
        let p = lerp(a, b, (i as f64 + 0.5) / steps as f64);
        let base = cost(p);
        let m = if unstable && base.is_finite() && is_unstable_at(p, grid) {
            DANGEROUS_COST_MULT
        } else {
            base
        };
        total += sub * if m.is_infinite() { 1.0 } else { m };
    }
    total + ledge_cost(a, b, opts.ledges)
}

/// The coarse cell at `p` is a RUINS cell (`terrain::is_unstable`'s class on the planner's typed grid).
#[inline]
fn is_unstable_at(p: V2, grid: &Grid) -> bool {
    is_unstable(*grid.get(&cell_of(p, CELL_IN)).unwrap_or(&T_NONE))
}

/// `MovementPlanner._legs_cost` — movement_planner.gd:1483. Summed soft cost of
/// the existing polyline legs `path[i0..i1]`; the string-pull compares a
/// shortcut against it.
pub fn legs_cost(path: &[V2], i0: usize, i1: usize, grid: &Grid, opts: &StepOpts) -> f64 {
    let mut total = 0.0f64;
    for k in i0..i1 {
        total += segment_cost(path[k], path[k + 1], grid, opts);
    }
    total
}

/// `cspace_blocked`. `step_blocked`
/// plus a hard-terrain sweep of the segment INTERIOR: the endpoints are excluded
/// (the search validates nodes on expansion), so a route may start in a hard
/// cell and escape it. Same `ceil(span / 0.5)` sampling as `segment_cost`, but
/// at the interval BOUNDARIES `i/steps`, not the midpoints.
pub fn cspace_blocked(a: V2, b: V2, walls: &[Wall], grid: &Grid, opts: &StepOpts) -> bool {
    step_blocked(a, b, walls, opts) || cspace_tail(a, b, grid, opts)
}

/// The terrain half of `cspace_blocked`: a hard-blocked cell (INF cost) on the sampled line.
fn cspace_tail(a: V2, b: V2, grid: &Grid, opts: &StepOpts) -> bool {
    cspace_tail_core(a, b, grid, &mut |p| terrain_cost_at(p, grid, opts))
}

#[inline]
fn cspace_tail_core(a: V2, b: V2, grid: &Grid, cost: &mut impl FnMut(V2) -> f64) -> bool {
    if grid.is_empty() {
        return false;
    }
    let span = distance_to(a, b);
    let steps = ((span / (PLAN_CELL_IN * 0.5)).ceil() as i64).max(1);
    if steps < 2 {
        return false;
    }
    for i in 1..steps {
        if cost(lerp(a, b, i as f64 / steps as f64)).is_infinite() {
            return true;
        }
    }
    false
}

/// A per-search memo of `terrain_cost_at` over the 1" planning cells (aifix route lane). The cost depends on the point
/// only through its coarse (`CELL_IN`) and fine (`PLAN_CELL_IN`) cell, and `CELL_IN` is a whole multiple of
/// `PLAN_CELL_IN`, so every point of one fine cell has the same cost: the first sample in a cell fills it, later ones are
/// an array read. One memo serves ONE grid and ONE `StepOpts` (the avoid sets and debuff flags are part of the answer).
pub struct CostMemo {
    w: i32,
    h: i32,
    vals: Vec<f64>,
}

impl CostMemo {
    /// A memo for `w` x `h` fine cells (the board in inches); points outside it are answered directly.
    pub fn new(w: usize, h: usize) -> CostMemo {
        CostMemo { w: w as i32, h: h as i32, vals: vec![f64::NAN; w * h] }
    }

    /// `terrain_cost_at`, memoised (costs are finite or +inf, never NaN: NaN marks an empty slot).
    #[inline]
    pub fn cost(&mut self, p: V2, grid: &Grid, opts: &StepOpts) -> f64 {
        if grid.is_empty() {
            return 1.0;
        }
        let fine = cell_of(p, PLAN_CELL_IN);
        if fine.0 < 0 || fine.1 < 0 || fine.0 >= self.w || fine.1 >= self.h {
            return terrain_cost_at(p, grid, opts);
        }
        let slot = (fine.1 * self.w + fine.0) as usize;
        let v = self.vals[slot];
        if !v.is_nan() {
            return v;
        }
        let v = terrain_cost_cells(cell_of(p, CELL_IN), fine, grid, opts);
        self.vals[slot] = v;
        v
    }

    /// `segment_cost` over the memo. A long Unstable leg (rules 3.6) is priced per leg, not per cell,
    /// so it goes through the unmemoised `segment_cost_at`.
    pub fn segment_cost(&mut self, a: V2, b: V2, grid: &Grid, opts: &StepOpts) -> f64 {
        if opts.unstable_danger && distance_to(a, b) > UNSTABLE_MOVE_IN {
            return segment_cost_at(a, b, grid, opts, PLAN_CELL_IN * 0.5);
        }
        segment_cost_core(a, b, grid, opts, PLAN_CELL_IN * 0.5, &mut |p| self.cost(p, grid, opts))
    }

    /// The terrain half of `cspace_blocked` over the memo.
    pub fn cspace_tail(&mut self, a: V2, b: V2, grid: &Grid, opts: &StepOpts) -> bool {
        cspace_tail_core(a, b, grid, &mut |p| self.cost(p, grid, opts))
    }
}

#[cfg(test)]
mod climb_trim_tests {
    use super::*;

    #[test]
    fn strict_trim_leaves_exact_remaining_distance_and_stops_short_on_zero_clearance() {
        let step_at = |x: f32, dy: f64| vec![Ledge { a: [x, -5.0], b: [x, 5.0], dy_in: dy }];
        // 3" flat + 2" climb -> 1" left -> trims at x = 4.0".
        let cut = trim_polyline_priced_strict(&[[0.0, 0.0], [6.0, 0.0]], 6.0, &step_at(3.0, 2.0), 1.0);
        assert!((f64::from(cut.last().unwrap()[0]) - 4.0).abs() < 1e-4, "{cut:?}");

        // 4" flat + 2" climb == 6" budget (0" left past edge) -> stops LEDGE_STOP_IN short (3.95").
        let tie = trim_polyline_priced_strict(&[[0.0, 0.0], [5.5, 0.0]], 6.0, &step_at(4.0, 2.0), 1.0);
        assert!((f64::from(tie.last().unwrap()[0]) - (4.0 - LEDGE_STOP_IN)).abs() < 1e-4, "{tie:?}");

        // Multi-segment polyline with an interior vertex directly on the ledge only charges the climb once.
        let poly = [[0.0, 0.0], [3.0, 0.0], [3.5, 0.0]];
        let (climb, max_step) = polyline_ledge_cost_dedup(&poly, &step_at(3.0, 2.0));
        assert!((climb - 2.0).abs() < 1e-6 && (max_step - 2.0).abs() < 1e-6);
        let cut_poly = trim_polyline_priced_strict(&[[0.0, 0.0], [3.0, 0.0], [5.5, 0.0]], 6.0, &step_at(3.0, 2.0), 1.0);
        assert!((f64::from(cut_poly.last().unwrap()[0]) - 4.0).abs() < 1e-4, "{cut_poly:?}");
    }
}
