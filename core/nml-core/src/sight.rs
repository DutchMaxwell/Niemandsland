//! NML-1073 M5 D6a — PER-MODEL, PER-WEAPON SIGHTING for shooting.
//!
//! The table decides a volley's die count PER MODEL, not per unit: every model
//! in the unit that can see the target and has a weapon in range of it may fire at it (GF Advanced Rules v3.5.1
//! p.8). The trainer has always put `alive` in that slot (`sim::profiles_of`), so a unit
//! with three of five models behind a wood rolled five models' worth of dice.
//!
//! This module is the port of the two GDScript halves the table uses:
//!
//!   * `SoloController.sighted_models` (solo_controller.gd:7749-7770) — per
//!     ALIVE shooter model, the target's models sorted by distance, break at the
//!     first out-of-range one, count the model when `los` holds for any in-range
//!     target model. The range test is HORIZONTAL (x/z) only.
//!   * `VolumetricLos.has_los` (scripts/solo/volumetric_los.gd) — ONE 3D segment
//!     eye->eye between two cylinders, blocked by terrain VOLUMES and by the base
//!     cylinder of every OTHER unit's alive models, with the `<1"` closed-gap
//!     pass for two models of the same unit.
//!
//! WHAT THE PLAIN STATE CAN AND CANNOT CARRY. Three inputs of the table's own
//! query are not in the capture, and each one is an approximation stated here
//! rather than hidden in the code:
//!
//!   1. CONTAINER BOXES. `terrain_overlay._build_los_volumes` (:1183-1186) uses
//!      the exact 6"x3" OBB a placed container recorded in `_blocker_obbs`
//!      (:2841), and DROPS the container's painted cells that the OBB covers
//!      (:1238-1241). From `EPOCH_73_V36` the act header's `terrain.containers`
//!      carries that OBB and `zones_of_at` does the same. Older recordings carry
//!      only the 3"-quantised cells in `terrain.cells`, so this port builds
//!      containers from those cells, solid, at the
//!      same 2.5" height. Measured on `~/selfplay_out/qbe_ref`: keeping them
//!      agrees with the recorded per-shot `sighted` on 9 more shots than dropping
//!      them, and never on fewer.
//!   2. MODEL HEIGHTS. The table (see `model_height_at`) reads the base
//!      size off the army data; the capture carries only `radii`, the
//!      CIRCUMSCRIBING radius (`SeparationChecker.bounding_radius`
//!      separation_checker.gd:137-140). For a ROUND base the two are the same
//!      number (`radius = effective_mm / 2`), so `base_mm = r * 2000` is exact;
//!      for an OVAL base the circumscribed radius over-states the mean the
//!      height table wants, and below `EPOCH_73_V36` this port therefore
//!      over-states an oval model's height. From it `model_height_at` takes the
//!      mean axis off the header's `base_w_mm` / `base_d_mm` (AI-G4 C-SIGHT).
//!   3. WEAPON BEARERS. `SoloController.alive_bearers_of` (:7720-7739) reads the
//!      per-MODEL loadout, which the capture does not carry — see
//!      `sim::sighted_profiles_of` for the approximation and its measured cost.
//!
//! PRECISION. Godot runs this query in `Vector2`/`Vector3`, i.e. f32; every
//! number here is f64. Only a pair sitting exactly on a range or footprint
//! boundary can part on that, and no such pair was seen on the reference corpus.

use std::collections::{HashMap, HashSet};

use crate::acts::{rule_on, CURRENT_RULES_EPOCH, EPOCH_127_ROTATED_GRID_CELLS, EPOCH_199_MARK_GRANTS, EPOCH_66_DISTANCE_TRUTH, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_94_PARITY_BATCH};
use crate::geom::{self, BaseShape};
use crate::regiment::{shooting_arc, ModelArc};
use crate::state::State;
use crate::terrain::{self, Terrain};

/// `VolumetricLos.INCHES_TO_METERS`.
pub const IN2M: f64 = 0.0254;
/// `VolumetricLos.MIN_SPAN_M` — nothing fits between two all-but-touching eyes.
const MIN_SPAN_M: f64 = 0.02;
/// `VolumetricLos.CLOSED_GAP_INCHES` 1.0, in metres.
const CLOSED_GAP_M: f64 = 0.0254;
/// `VolumetricLos.Y_EPS_M`.
const Y_EPS_M: f64 = 1e-6;
/// `SoloController.AIRCRAFT_TARGET_RANGE_PENALTY_IN` :110.
pub const AIRCRAFT_TARGET_RANGE_PENALTY_IN: f64 = 12.0;
/// `main.SOLO_LOS_DEFAULT_BASE_MM` :4237 — the floor `_solo_unit_los_height_m`
/// starts from, so a unit is never shorter than 32 mm infantry.
pub(crate) const DEFAULT_BASE_MM: f64 = 32.0;
/// `VolumetricLos.BASE_HEIGHT_TABLE` — (base mm, model height in inches).
const BASE_HEIGHT_TABLE: [[f64; 2]; 6] =
    [[25.0, 1.0], [32.0, 1.25], [40.0, 1.5], [50.0, 2.0], [60.0, 3.0], [100.0, 4.0]];
/// `TerrainRules.FOREST_HEIGHT_INCHES` / `RUIN_ZONE_HEIGHT_INCHES` /
/// `CONTAINER_HEIGHT_INCHES` (terrain_rules.gd:29-31), read through
/// `TerrainOverlay.terrain_volume_height_inches` (:1168-1176).
fn volume_height_in(kind: i32) -> f64 {
    match kind {
        terrain::FOREST => 3.4,
        terrain::RUINS => 6.0,
        terrain::CONTAINER => 2.5,
        _ => 0.0,
    }
}

/// From `EPOCH_73_V36` a ruin still gives cover but is no sight volume: a line may pass through it. A forest and a
/// container keep their volumes, and every earlier epoch reads the board as before.
fn ruin_is_open(kind: i32, rules_epoch: u32) -> bool {
    kind == terrain::RUINS && rule_on(rules_epoch, EPOCH_73_V36)
}

/// `VolumetricLos.height_in_for_base_mm` — linear between rows, clamped outside.
pub fn height_in_for_base_mm(base_mm: f64) -> f64 {
    if base_mm <= BASE_HEIGHT_TABLE[0][0] {
        return BASE_HEIGHT_TABLE[0][1];
    }
    for i in 1..BASE_HEIGHT_TABLE.len() {
        let [hx, hy] = BASE_HEIGHT_TABLE[i];
        if base_mm <= hx {
            let [lx, ly] = BASE_HEIGHT_TABLE[i - 1];
            return ly + (hy - ly) * (base_mm - lx) / (hx - lx);
        }
    }
    BASE_HEIGHT_TABLE[BASE_HEIGHT_TABLE.len() - 1][1]
}

/// A model's volumetric height in METRES, off its captured base radius — see
/// approximation 2 in the module header.
#[inline]
pub fn model_height_m(radius_m: f64) -> f64 {
    height_in_for_base_mm(radius_m * 2000.0) * IN2M
}

/// A model's height for the game at `rules_epoch`. From `EPOCH_73_V36` an OVAL base feeds the MEAN of its two axes
/// into the height table, via `model_height_shaped_m`: the half-axes come off the profile's `base_w_mm` /
/// `base_d_mm`, the recorded radius carrying the model's Tough scale. A round base reads `radius * 2000` as before.
fn model_height_at(state: &State, unit: usize, radius_m: f64, rules_epoch: u32) -> f64 {
    model_height_shaped_m(state.base_shape(unit), radius_m, rules_epoch)
}

/// `model_height_at` off a base shape instead of a captured unit: the ONE model height every sight caller reads (the
/// table's gate, ruler, sight fan and effects hand the shape in through the binding). `radius_m` is the circumscribing
/// radius, as `State::radii` records it.
pub fn model_height_shaped_m(shape: crate::geom::BaseShape, radius_m: f64, rules_epoch: u32) -> f64 {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return model_height_m(radius_m);
    }
    let (sx, sz) = shape.semis(radius_m);
    height_in_for_base_mm((sx + sz) * 1000.0) * IN2M
}

/// One model as `VolumetricLos` sees it: a base circle extruded from where it
/// stands to its own height. The eye is the centre of the top disc.
#[derive(Clone, Copy, Debug)]
pub struct Cyl {
    pub c: [f64; 2],
    pub r: f64,
    pub y0: f64,
    pub y1: f64,
}

impl Cyl {
    #[inline]
    pub fn eye(&self) -> [f64; 3] {
        [self.c[0], self.y1, self.c[1]]
    }
}

/// A blocking model — `main._solo_los_blockers` :4192-4207. `unit` is the roster
/// index, which is all the `<1"` gap pass needs to tell two units apart.
#[derive(Clone, Copy, Debug)]
pub struct Blocker {
    pub cyl: Cyl,
    pub unit: usize,
    pub aircraft: bool,
}

/// One grid-painted terrain zone as an upright prism —
/// `zones_of_at`. Cells are keyed in the GRID's own
/// frame (the world cell index minus half the grid), so a rotated table stays
/// exact; `solid` is `not terrain_is_area(type)` (:1140-1141).
#[derive(Debug)]
pub struct Zone {
    cells: HashSet<(i64, i64)>,
    cell_m: f64,
    yaw: f64,
    y1: f64,
    solid: bool,
    /// `Some` for a freely placed shelf piece: an upright box instead of cells.
    foot: Option<BoxFoot>,
    /// From `EPOCH_127_ROTATED_GRID_CELLS`: `holds` turns the base centre into the grid's frame before it searches the
    /// cells (below, the two world corners turned one by one, which on a rotated grid can miss a cell).
    centre_first: bool,
    /// From `EPOCH_199_MARK_GRANTS`: the line is measured through the cells (`Zone::meets`), not looked at every quarter cell.
    measured: bool,
}

/// A free shelf piece's footprint (`Zone::shelf_box` "box"): metres, `yaw` as in
/// `TerrainRules.point_in_obb` (local +X -> (cos, -sin)), standing from `y0`.
#[derive(Debug, Clone, Copy)]
struct BoxFoot {
    c: [f64; 2],
    he: [f64; 2],
    yaw: f64,
    y0: f64,
}

impl BoxFoot {
    fn local(&self, p: [f64; 2]) -> [f64; 2] {
        let (d, (s, c)) = ([p[0] - self.c[0], p[1] - self.c[1]], self.yaw.sin_cos());
        [d[0] * c - d[1] * s, d[0] * s + d[1] * c]
    }

    fn holds_point(&self, p: [f64; 2]) -> bool {
        let q = self.local(p);
        q[0].abs() <= self.he[0] && q[1].abs() <= self.he[1]
    }

    /// `TerrainRules.segment_intersects_obb` — an end inside, or an edge crossed.
    fn hit_by(&self, p: [f64; 2], q: [f64; 2]) -> bool {
        if self.holds_point(p) || self.holds_point(q) {
            return true;
        }
        let (s, c) = self.yaw.sin_cos();
        let (dx, dz) = ([c * self.he[0], -s * self.he[0]], [s * self.he[1], c * self.he[1]]);
        let k = [(1.0, 1.0), (1.0, -1.0), (-1.0, -1.0), (-1.0, 1.0)]
            .map(|(i, j)| [self.c[0] + i * dx[0] + j * dz[0], self.c[1] + i * dx[1] + j * dz[1]]);
        (0..4).any(|i| seg_seg(p, q, k[i], k[(i + 1) % 4]).is_some())
    }
}

/// `TerrainRules.cell_of(p.rotated(-yaw), cell_size)` — `VolumetricLos.cells_key`.
#[inline]
fn cell_of(p: [f64; 2], yaw: f64, cell_m: f64) -> (i64, i64) {
    let q = if yaw == 0.0 {
        p
    } else {
        let (s, c) = (-yaw).sin_cos();
        [p[0] * c - p[1] * s, p[0] * s + p[1] * c]
    };
    ((q[0] / cell_m).floor() as i64, (q[1] / cell_m).floor() as i64)
}

impl Zone {
    /// A freely placed shelf piece as an upright box. Nothing builds one yet.
    pub fn shelf_box(c: [f64; 2], he: [f64; 2], yaw: f64, y0: f64, y1: f64, solid: bool) -> Zone {
        let foot = Some(BoxFoot { c, he, yaw, y0 });
        Zone { cells: HashSet::new(), cell_m: 1.0, yaw, y1, solid, foot, centre_first: true, measured: false }
    }

    /// `VolumetricLos.segment_hits_cells` — the quarter-cell walk of the flat
    /// segment, each sample's interpolated height tested against the slab. A
    /// box: `segment_hits_box`, the slab clip then the flat OBB test.
    fn hits(&self, a: [f64; 3], b: [f64; 3]) -> bool {
        if let Some(f) = &self.foot {
            let (t0, t1) = slab_t(a, b, f.y0, self.y1);
            let at = |t: f64| [a[0] + (b[0] - a[0]) * t, a[2] + (b[2] - a[2]) * t];
            return t0 <= t1 && f.hit_by(at(t0), at(t1));
        }
        if self.measured {
            return self.meets(a, b);
        }
        let (dx, dz) = (b[0] - a[0], b[2] - a[2]);
        let span = (dx * dx + dz * dz).sqrt();
        if span < MIN_SPAN_M {
            return false;
        }
        let steps = (((span / (self.cell_m * 0.25)).ceil()) as i64).max(4);
        for i in 1..steps {
            let t = i as f64 / steps as f64;
            let y = a[1] + (b[1] - a[1]) * t;
            if y < -Y_EPS_M || y > self.y1 + Y_EPS_M {
                continue; // the line passes over (or under) the zone here
            }
            if self.cells.contains(&cell_of([a[0] + dx * t, a[2] + dz * t], self.yaw, self.cell_m)) {
                return true;
            }
        }
        false
    }

    /// Does the segment touch a painted cell below the zone top? Column by column of the grid, the cells the line runs over.
    fn meets(&self, a: [f64; 3], b: [f64; 3]) -> bool {
        let (t0, t1) = slab_t(a, b, 0.0, self.y1);
        if t0 > t1 {
            return false;
        }
        let at = |t: f64| turn([a[0] + (b[0] - a[0]) * t, a[2] + (b[2] - a[2]) * t], -self.yaw).map(|v| v / self.cell_m);
        let (p, q) = (at(t0), at(t1));
        let (p, q) = if p[0] <= q[0] { (p, q) } else { (q, p) };
        let slope = (q[1] - p[1]) / (q[0] - p[0]).max(f64::MIN_POSITIVE);
        (p[0].floor() as i64..=q[0].floor() as i64).any(|i| {
            let z = |x: f64| if x <= p[0] { p[1] } else if x >= q[0] { q[1] } else { p[1] + (x - p[0]) * slope };
            let (z0, z1) = (z(i as f64), z((i + 1) as f64));
            (z0.min(z1).floor() as i64..=z0.max(z1).floor() as i64).any(|j| self.cells.contains(&(i, j)))
        })
    }

    /// `VolumetricLos.cyl_in_volume` — the model's EYE at or below the zone top
    /// and its BASE FOOTPRINT (not merely its centre) overlapping a painted
    /// cell. The footprint half is NML-1086 (#415, merged 27.08. 21:51): "a base
    /// planted in the wood is in the wood".
    ///
    /// THE RULES-VERSION FLIP, in the source the way `tools/los_gate.py` keeps
    /// its blocker-rule flip: `~/selfplay_out/qbe_ref` was recorded 27.08. 19:51,
    /// two hours BEFORE #415, so the table that played it used the CENTRE test.
    /// Substituting `0.0` for `cy.r` below reproduces that table and scores
    /// 513/525 recorded shots exactly, against 484/525 for the shipped rule —
    /// the whole of that 29-shot gap is the corpus predating the fix, not the
    /// port. This port follows the SHIPPED table; the gap closes on a re-record.
    fn holds(&self, cy: &Cyl) -> bool {
        if cy.y1 > self.y1 + Y_EPS_M {
            return false;
        }
        if let Some(f) = &self.foot {
            // `circle_in_footprint`, box branch: the base disc touches the footprint.
            let q = f.local(cy.c);
            let near = [q[0].clamp(-f.he[0], f.he[0]), q[1].clamp(-f.he[1], f.he[1])];
            return (q[0] - near[0]).hypot(q[1] - near[1]) <= cy.r;
        }
        // From EPOCH_127_ROTATED_GRID_CELLS the centre goes into the grid's own frame FIRST, then the base's square around
        // it (`circle_in_footprint`). Below, the two world corners are turned one by one, which on a rotated grid can
        // squeeze the search past a cell the base reaches into - kept so records stamped 126 or below replay unchanged.
        let (lo, hi) = if self.centre_first {
            let q = turn(cy.c, -self.yaw);
            (cell_of([q[0] - cy.r, q[1] - cy.r], 0.0, self.cell_m), cell_of([q[0] + cy.r, q[1] + cy.r], 0.0, self.cell_m))
        } else {
            (
                cell_of([cy.c[0] - cy.r, cy.c[1] - cy.r], self.yaw, self.cell_m),
                cell_of([cy.c[0] + cy.r, cy.c[1] + cy.r], self.yaw, self.cell_m),
            )
        };
        let q = turn(cy.c, -self.yaw);
        for cx in lo.0..=hi.0 {
            for cz in lo.1..=hi.1 {
                if !self.cells.contains(&(cx, cz)) {
                    continue;
                }
                let cs = self.cell_m;
                let near = [
                    q[0].clamp(cx as f64 * cs, (cx + 1) as f64 * cs),
                    q[1].clamp(cz as f64 * cs, (cz + 1) as f64 * cs),
                ];
                if (near[0] - q[0]).hypot(near[1] - q[1]) <= cy.r {
                    return true;
                }
            }
        }
        false
    }
}

/// `p` turned by `yaw` radians about the origin (0 = unchanged, bit for bit).
fn turn(p: [f64; 2], yaw: f64) -> [f64; 2] {
    if yaw == 0.0 {
        return p;
    }
    let (s, c) = yaw.sin_cos();
    [p[0] * c - p[1] * s, p[0] * s + p[1] * c]
}

/// `VolumetricLos.slab_t_range` — the part of a->b inside the y-slab `[0, y1]`,
/// as `(t_low, t_high)`. `t_low > t_high` means the segment never enters it.
fn slab_t(a: [f64; 3], b: [f64; 3], y0: f64, y1: f64) -> (f64, f64) {
    let (lo, hi) = (y0 - Y_EPS_M, y1 + Y_EPS_M);
    let dy = b[1] - a[1];
    if dy.abs() < 1e-9 {
        return if a[1] >= lo && a[1] <= hi { (0.0, 1.0) } else { (1.0, 0.0) };
    }
    let (ta, tb) = ((lo - a[1]) / dy, (hi - a[1]) / dy);
    (0.0f64.max(ta.min(tb)), 1.0f64.min(ta.max(tb)))
}

/// `VolumetricLos.segment_intersects_circle`, flat.
fn seg_circle(p: [f64; 2], q: [f64; 2], c: [f64; 2], r: f64) -> bool {
    let s = [q[0] - p[0], q[1] - p[1]];
    let l2 = s[0] * s[0] + s[1] * s[1];
    let t = if l2 > 0.0 {
        (((c[0] - p[0]) * s[0] + (c[1] - p[1]) * s[1]) / l2).clamp(0.0, 1.0)
    } else {
        0.0
    };
    (p[0] + s[0] * t - c[0]).hypot(p[1] + s[1] * t - c[1]) <= r
}

/// `VolumetricLos.segment_hits_cyl` — slab-clip, then the flat circle test.
fn hits_cyl(a: [f64; 3], b: [f64; 3], cy: &Cyl) -> bool {
    let (t0, t1) = slab_t(a, b, cy.y0, cy.y1);
    if t0 > t1 {
        return false;
    }
    let at = |t: f64| [a[0] + (b[0] - a[0]) * t, a[2] + (b[2] - a[2]) * t];
    seg_circle(at(t0), at(t1), cy.c, cy.r)
}

/// `Geometry2D.segment_intersects_segment` — the crossing point, or `None`.
fn seg_seg(p1: [f64; 2], p2: [f64; 2], p3: [f64; 2], p4: [f64; 2]) -> Option<[f64; 2]> {
    let d1 = [p2[0] - p1[0], p2[1] - p1[1]];
    let d2 = [p4[0] - p3[0], p4[1] - p3[1]];
    let den = d1[0] * d2[1] - d1[1] * d2[0];
    if den.abs() < 1e-12 {
        return None;
    }
    let v = [p3[0] - p1[0], p3[1] - p1[1]];
    let t = (v[0] * d2[1] - v[1] * d2[0]) / den;
    let u = (v[0] * d1[1] - v[1] * d1[0]) / den;
    if !(0.0..=1.0).contains(&t) || !(0.0..=1.0).contains(&u) {
        return None;
    }
    Some([p1[0] + d1[0] * t, p1[1] + d1[1] * t])
}

/// `VolumetricLos.first_blocking_unit_key` — a model standing in the line, then
/// the closed-gap pass: a gap of less than 1" between two models of the SAME
/// unit counts as closed, and in 3D that wall is only as tall as the shorter of
/// the pair. The unit of the first blocker, `None` when the lane is clear. Units
/// for which `skip` holds never block (the game's shooter and target chains);
/// `blockers_of` pre-excludes them instead. The order is the input order (the
/// direct pass) and the first-seen unit order (the gap pass), so a refusal names
/// the same blocker on every run.
pub fn first_blocking_unit(a: [f64; 3], b: [f64; 3], blockers: &[Blocker], skip: impl Fn(usize) -> bool) -> Option<usize> {
    let mut by_unit: Vec<(usize, Vec<&Cyl>)> = Vec::new();
    for bl in blockers {
        if bl.aircraft || skip(bl.unit) {
            continue; // an Aircraft base is transparent (GF v3.5.1 p.13)
        }
        if hits_cyl(a, b, &bl.cyl) {
            return Some(bl.unit);
        }
        match by_unit.iter_mut().find(|(u, _)| *u == bl.unit) {
            Some((_, v)) => v.push(&bl.cyl),
            None => by_unit.push((bl.unit, vec![&bl.cyl])),
        }
    }
    let (a2, b2) = ([a[0], a[2]], [b[0], b[2]]);
    let seg = [b2[0] - a2[0], b2[1] - a2[1]];
    let l2 = seg[0] * seg[0] + seg[1] * seg[1];
    for (unit, models) in &by_unit {
        for i in 0..models.len() {
            for j in i + 1..models.len() {
                let (m, n) = (models[i], models[j]);
                if (m.c[0] - n.c[0]).hypot(m.c[1] - n.c[1]) - m.r - n.r >= CLOSED_GAP_M {
                    continue;
                }
                let Some(hit) = seg_seg(a2, b2, m.c, n.c) else { continue };
                let t = if l2 > 0.0 {
                    (((hit[0] - a2[0]) * seg[0] + (hit[1] - a2[1]) * seg[1]) / l2).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                if a[1] + (b[1] - a[1]) * t < m.y1.min(n.y1) {
                    return Some(*unit);
                }
            }
        }
    }
    None
}

/// Unit-centre sight for the melee preview. Both chains need a living model even
/// with no terrain or an Aircraft target. Other units do not block this preview.
pub fn unit_terrain_los(
    from: &Cyl,
    to: &Cyl,
    from_alive: i64,
    to_alive: i64,
    to_aircraft: bool,
    zones: &[Zone],
) -> bool {
    from_alive > 0 && to_alive > 0 && has_los(from, to, to_aircraft, zones, &[])
}

/// `VolumetricLos.has_los`. `to_aircraft` is the P6 rule: an Aircraft is
/// abstract, so nothing on the table hides one.
pub fn has_los(
    from: &Cyl,
    to: &Cyl,
    to_aircraft: bool,
    zones: &[Zone],
    blockers: &[Blocker],
) -> bool {
    has_los_skipping(from, to, to_aircraft, zones, blockers, |_| false)
}

/// `has_los` with the units for which `skip` holds left out of `blockers` — `VolumetricLos.has_los`'s `exclude`.
pub fn has_los_skipping(
    from: &Cyl,
    to: &Cyl,
    to_aircraft: bool,
    zones: &[Zone],
    blockers: &[Blocker],
    skip: impl Fn(usize) -> bool,
) -> bool {
    let (a, b) = (from.eye(), to.eye());
    let d2 = (a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2) + (a[2] - b[2]).powi(2);
    if d2 < MIN_SPAN_M * MIN_SPAN_M {
        return true;
    }
    if to_aircraft {
        return true;
    }
    if first_blocking_unit(a, b, blockers, skip).is_some() {
        return false;
    }
    // Containers hard-block, own zone or not. P4 area terrain: see INTO and OUT OF the zone you are in, just not
    // through someone else's.
    let blocked = |a, b| zones.iter().any(|z| z.hits(a, b) && (z.solid || !(z.holds(from) || z.holds(to))));
    if !zones.iter().any(|z| z.measured) {
        return !blocked(a, b);
    }
    // From 199 a line that only touches a corner or runs along an edge is clear: a hair beside it, on one side, nothing blocks.
    let (dx, dz) = (b[0] - a[0], b[2] - a[2]);
    let hair = EDGE_IN * IN2M / dx.hypot(dz).max(MIN_SPAN_M);
    [hair, -hair].iter().any(|h| {
        let beside = |p: [f64; 3]| [p[0] - dz * h, p[1], p[2] + dx * h];
        !blocked(beside(a), beside(b))
    })
}

/// How deep a sight line runs in a piece, in inches, before the piece blocks it (from `EPOCH_199_MARK_GRANTS`): over a square
/// corner at least 0.008" of the line are inside then. Far above the f32 rounding of a table position.
const EDGE_IN: f64 = 0.004;

/// The far end of the FOOT line sits this high above where the target model stands.
pub const FOOT_LIFT_M: f64 = 0.001;

/// One volley's cover from sight blockers: `sighting` = the shooter models that see at least
/// one model of the target chain, `hidden[t]` = target model `t` is behind a blocker for a strict majority of them, `screened` = the unit is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Screen {
    pub sighting: usize,
    pub hidden: Vec<bool>,
    pub screened: bool,
}

/// Cover from sight blockers through the sight test itself (no new geometry): a target model is behind a blocker for a shooter
/// model that does not see it, or sees its eye but not its FOOT (the line from the shooter's eye to the base centre, lifted
/// `FOOT_LIFT_M`). Strict majorities on both levels; a unit of one model is screened when that model is hidden. `targets` are the
/// defense holder's own models (the count, L-5); `also_seen` the rest of its chain, which only widens the sighting set.
#[allow(clippy::too_many_arguments)]
pub fn screen(
    shooters: &[Cyl],
    targets: &[Cyl],
    also_seen: &[Cyl],
    single: bool,
    to_aircraft: bool,
    zones: &[Zone],
    blockers: &[Blocker],
) -> Screen {
    let sees = |s: &Cyl, t: &Cyl| has_los(s, t, to_aircraft, zones, blockers);
    let sighting: Vec<&Cyl> =
        shooters.iter().filter(|s| targets.iter().chain(also_seen).any(|t| sees(s, t))).collect();
    let n = sighting.len();
    let hidden: Vec<bool> = targets
        .iter()
        .map(|t| {
            let foot = Cyl { y1: t.y0 + FOOT_LIFT_M, ..*t };
            let (mut behind, mut open) = (0, 0);
            for s in &sighting {
                if !sees(s, t) || !sees(s, &foot) {
                    behind += 1;
                } else {
                    open += 1;
                }
                if behind * 2 > n || open * 2 >= n {
                    break; // this model's majority is decided
                }
            }
            behind * 2 > n
        })
        .collect();
    let screened = if single {
        hidden.first().copied().unwrap_or(false)
    } else {
        hidden.iter().filter(|&&h| h).count() * 2 > hidden.len()
    };
    Screen { sighting: n, hidden, screened }
}

/// `SoloController.sighted_models` — shooter models with BOTH range and sight to
/// at least one target model. `los` is injected so the geometry stays pure.
pub fn sighted_models(
    shooters: &[[f64; 3]],
    targets: &[[f64; 3]],
    range_m: f64,
    horizontal_sort: bool,
    los: impl FnMut([f64; 3], [f64; 3]) -> bool,
) -> i64 {
    sighted_models_with(shooters, targets, range_m, horizontal_sort, false, los, None)
}

/// `sighted_models` with the table's two extras: `first_hit` stops at the first shooter model that counts (the drag's
/// yes/no, same verdict), and `pairs` receives `[shooter, target]` for every model that counted — the very pair whose
/// sight test said yes, so a tracer follows the segment the rule tested. The count never changes.
pub fn sighted_models_with(
    shooters: &[[f64; 3]],
    targets: &[[f64; 3]],
    range_m: f64,
    horizontal_sort: bool,
    first_hit: bool,
    mut los: impl FnMut([f64; 3], [f64; 3]) -> bool,
    pairs: Option<&mut Vec<[[f64; 3]; 2]>>,
) -> i64 {
    sighted_indices(shooters, targets, range_m, horizontal_sort, first_hit, |i, j| los(shooters[i], targets[j]), pairs)
}

fn sighted_indices(
    shooters: &[[f64; 3]],
    targets: &[[f64; 3]],
    range_m: f64,
    horizontal_sort: bool,
    first_hit: bool,
    mut eligible: impl FnMut(usize, usize) -> bool,
    mut pairs: Option<&mut Vec<[[f64; 3]; 2]>>,
) -> i64 {
    if shooters.is_empty() || targets.is_empty() {
        return 0;
    }
    let range2 = range_m * range_m;
    let mut order: Vec<usize> = Vec::with_capacity(targets.len());
    let mut n = 0;
    for (i, sp) in shooters.iter().enumerate() {
        // Nearest target model first — most likely visible, cheapest to confirm.
        order.clear();
        order.extend(0..targets.len());
        order.sort_by(|&x, &y| {
            let d = |t: &[f64; 3]| {
                (t[0] - sp[0]).powi(2)
                    + (t[2] - sp[2]).powi(2)
                    + if horizontal_sort { 0.0 } else { (t[1] - sp[1]).powi(2) }
            };
            d(&targets[x]).total_cmp(&d(&targets[y]))
        });
        for &ti in &order {
            let tp = targets[ti];
            // HORIZONTAL range (solo_controller.gd:7765) — sorted by distance,
            // so everything after the first miss is farther still.
            if (tp[0] - sp[0]).powi(2) + (tp[2] - sp[2]).powi(2) > range2 {
                break;
            }
            if eligible(i, ti) {
                n += 1;
                if let Some(p) = pairs.as_deref_mut() {
                    p.push([*sp, tp]);
                }
                break;
            }
        }
        if first_hit && n > 0 {
            return n;
        }
    }
    n
}

// ------------------------------------------- B3: assembly from the State ---

/// The board's sight volumes — one per contiguous zone of one painted type
/// (`TerrainOverlay._terrain_zones` :1307-1325 flood-fills 4-connected cells of
/// EQUAL type, and the see-in/out rule keys on the whole zone, so a merged one
/// would let a model see out of a FOREIGN wood). DANGEROUS is open ground and
/// never appears (`terrain_blocks_los` :1130-1133). The pre-3.6 reading, for
/// callers that cannot know an epoch (the sight unit tests); a game asks `zones_of_at`.
pub fn zones_of(t: &Terrain) -> Vec<Zone> {
    zones_of_at(t, EPOCH_72_PLAYTEST_RULES)
}

/// `zones_of` as the game at `rules_epoch` reads the board: from `EPOCH_73_V36` a ruin is no volume, from
/// `EPOCH_94_PARITY_BATCH` every tier block of a generated board is a solid box.
pub fn zones_of_at(t: &Terrain, rules_epoch: u32) -> Vec<Zone> {
    if !t.is_valid() {
        return Vec::new();
    }
    // F-CONT (rules 3.6, `EPOCH_73_V36`): a placed container is its exact box, and the painted container cells whose
    // centre the box covers drop out (`under_box` in `zones_of_at`, the NML-965 double-block trap).
    let boxes: &[terrain::ContainerObb] = if rule_on(rules_epoch, EPOCH_73_V36) { t.containers() } else { &[] };
    let (sin, cos) = t.grid_yaw().sin_cos();
    let under_box = |k: (i64, i64)| {
        let (lx, lz) = ((k.0 as f64 + 0.5) * t.cell_m(), (k.1 as f64 + 0.5) * t.cell_m());
        let p = [lx * cos - lz * sin, lx * sin + lz * cos];
        boxes.iter().any(|b| BoxFoot { c: b.c, he: b.he, yaw: b.yaw, y0: 0.0 }.holds_point(p))
    };
    let half = t.half_grid_cells();
    let cells: HashMap<(i64, i64), i32> = t
        .painted_cells()
        .filter(|&(_, k)| volume_height_in(k) > 0.0 && !ruin_is_open(k, rules_epoch))
        .map(|(c, k)| ((c.0 - half, c.1 - half), k))
        .filter(|&(c, k)| !(k == terrain::CONTAINER && under_box(c)))
        .collect();
    let (mut seen, mut out) = (HashSet::new(), Vec::new());
    for (&start, &kind) in cells.iter() {
        if !seen.insert(start) {
            continue;
        }
        let (mut stack, mut comp) = (vec![start], HashSet::new());
        while let Some(c) = stack.pop() {
            comp.insert(c);
            for nb in [(c.0 + 1, c.1), (c.0 - 1, c.1), (c.0, c.1 + 1), (c.0, c.1 - 1)] {
                if cells.get(&nb) == Some(&kind) && seen.insert(nb) {
                    stack.push(nb);
                }
            }
        }
        out.push(Zone {
            cells: comp,
            cell_m: t.cell_m(),
            yaw: t.grid_yaw(),
            y1: volume_height_in(kind) * IN2M,
            solid: !(kind == terrain::FOREST || kind == terrain::RUINS),
            foot: None,
            centre_first: rule_on(rules_epoch, EPOCH_127_ROTATED_GRID_CELLS),
            measured: false,
        });
    }
    let roof = volume_height_in(terrain::CONTAINER) * IN2M;
    out.extend(boxes.iter().map(|b| Zone::shelf_box(b.c, b.he, b.yaw, 0.0, roof, true)));
    // Heightfield plan step 10b: every block of a generated tier board is a solid box of its real height, so a tier hides
    // what stands behind it and a model on a roof sees over the lower ones. Below the gate, and with no `tiers`, nothing.
    if rule_on(rules_epoch, EPOCH_94_PARITY_BATCH) {
        let m = t.in2m();
        out.extend(t.tier_boxes().iter().map(|b| {
            let (c, he) = ([(b.lo[0] + b.hi[0]) * 0.5 * m, (b.lo[1] + b.hi[1]) * 0.5 * m], [(b.hi[0] - b.lo[0]) * 0.5 * m, (b.hi[1] - b.lo[1]) * 0.5 * m]);
            Zone::shelf_box(c, he, 0.0, 0.0, b.top_in * m, true)
        }));
    }
    out.iter_mut().for_each(|z| z.measured = rule_on(rules_epoch, EPOCH_199_MARK_GRANTS));
    out
}

/// `VolumetricLos.surface_y_at` (:211) over the board's solid volumes - the height a model standing at the flat world
/// point `p` stands on: the roof of the container holding it (a placed box, or a painted container cell no box covers,
/// the same two the zones above keep), else the table at 0; from `EPOCH_94_PARITY_BATCH` the higher of that and the tier
/// under the point. Metres. G4R5 R3: the table settles every moved model here.
pub fn surface_y_m(t: &Terrain, p: [f64; 2], rules_epoch: u32) -> f64 {
    let boxes: &[terrain::ContainerObb] = if rule_on(rules_epoch, EPOCH_73_V36) { t.containers() } else { &[] };
    let covered = |q: [f64; 2]| boxes.iter().any(|b| BoxFoot { c: b.c, he: b.he, yaw: b.yaw, y0: 0.0 }.holds_point(q));
    let (sin, cos) = t.grid_yaw().sin_cos();
    let k = cell_of(p, t.grid_yaw(), t.cell_m());
    let (lx, lz) = ((k.0 as f64 + 0.5) * t.cell_m(), (k.1 as f64 + 0.5) * t.cell_m());
    let painted = t.type_at([p[0] as f32, 0.0, p[1] as f32]) == terrain::CONTAINER && !covered([lx * cos - lz * sin, lx * sin + lz * cos]);
    // L-RF1: a solid tier cell (an intact house) is no roof - nobody stands on it
    let painted = painted && !t.solid_at(p[0] / t.in2m(), p[1] / t.in2m());
    let roof = if covered(p) || painted { volume_height_in(terrain::CONTAINER) * IN2M } else { 0.0 };
    // Heightfield plan step 10: a generated tier board's level under the point is a surface too (`tier_in_at` is the
    // board-centred inch frame; a board without tiers answers 0). Below the gate the same header plays flat.
    // A solid tier cell (an intact house 4.5 in, a tall tower 12 in) is no floor either: its level is a sight height, not standing room (lead review 22.11.).
    let ground = if rule_on(rules_epoch, EPOCH_94_PARITY_BATCH) && !t.solid_at(p[0] / t.in2m(), p[1] / t.in2m()) {
        roof.max(t.tier_in_at(p[0] / t.in2m(), p[1] / t.in2m()) * t.in2m())
    } else {
        roof
    };
    ground.max(free_floor_y_m(t, p))
}

/// The highest floor a FREE shelf piece offers at `p` (0 = none): a solid piece's roof (a free container, 2.5 in) and a
/// multi-storey free ruin's floor slabs - the solid boxes of `zones_of_with_at` that the table's
/// `VolumetricLos.surface_y_at` stands a model on. GF Advanced 3.6.0 "Climbable Terrain": "any terrain piece that is up
/// to 3" tall may be climbed as part of a unit's move"; and "When standing on top of terrain, units add its height to
/// their own". Area pieces (forest, ruin hull) are ground you walk in, never a floor.
fn free_floor_y_m(t: &Terrain, p: [f64; 2]) -> f64 {
    let mut y = 0.0f64;
    for s in t.sandbox() {
        let roof = volume_height_in(s.kind) * IN2M;
        if roof > y && !(s.kind == terrain::FOREST || s.kind == terrain::RUINS)
            && (BoxFoot { c: s.c, he: s.he, yaw: s.yaw, y0: 0.0 }).holds_point(p) {
            y = roof;
        }
        for sl in &s.slabs {
            if sl.y1 > y && (BoxFoot { c: sl.c, he: sl.he, yaw: sl.yaw, y0: sl.y0 }).holds_point(p) {
                y = sl.y1;
            }
        }
    }
    y
}

/// `zones_of`, plus with `shelf` (the dormant `Seams::shelf_sight`) every freely
/// placed shelf piece of the header as its own upright box of its type's height —
/// `Zone::shelf_box`, and a multi-storey free
/// ruin's floor slabs (the header's `slabs`, step 22c) as thin solid boxes. The
/// pre-3.6 reading; a game asks `zones_of_with_at`.
pub fn zones_of_with(t: &Terrain, shelf: bool) -> Vec<Zone> {
    zones_of_with_at(t, shelf, EPOCH_72_PLAYTEST_RULES)
}

/// `zones_of_with` as the game at `rules_epoch` reads the board (a free ruin follows the painted one).
pub fn zones_of_with_at(t: &Terrain, shelf: bool, rules_epoch: u32) -> Vec<Zone> {
    let mut out = zones_of_at(t, rules_epoch);
    if shelf && t.is_valid() {
        for s in t.sandbox().iter().filter(|s| volume_height_in(s.kind) > 0.0 && !ruin_is_open(s.kind, rules_epoch)) {
            let solid = !(s.kind == terrain::FOREST || s.kind == terrain::RUINS);
            out.push(Zone::shelf_box(s.c, s.he, s.yaw, 0.0, volume_height_in(s.kind) * IN2M, solid));
        }
        // A multi-storey free ruin's floor slabs: thin solid boxes that stay when the hull goes (`zones_of_with_at`).
        for sl in t.sandbox().iter().flat_map(|s| s.slabs.iter()) {
            out.push(Zone::shelf_box(sl.c, sl.he, sl.yaw, sl.y0, sl.y1, true));
        }
    }
    out.iter_mut().for_each(|z| z.measured = rule_on(rules_epoch, EPOCH_199_MARK_GRANTS));
    out
}

/// The largest base radius among a unit's alive models —
/// `main._solo_unit_base_radius_m` :4227-4234, the width of its sight cylinder.
pub fn unit_radius_m(state: &State, i: usize) -> f64 {
    state.radii[i].iter().copied().fold(0.0, f64::max)
}

/// The TALLEST alive model of a unit and its attached heroes, in metres —
/// `main._solo_unit_los_height_m` :4262-4275, floored at 32 mm infantry.
pub fn unit_height_m(state: &State, i: usize, rules_epoch: u32) -> f64 {
    let mut h = height_in_for_base_mm(DEFAULT_BASE_MM) * IN2M;
    for &m in std::iter::once(&i).chain(state.attached[i].iter()) {
        for &r in &state.radii[m] {
            h = h.max(model_height_at(state, m, r, rules_epoch));
        }
    }
    h
}

/// The see-through exclusion set of a sight line's endpoints — the walk `blockers_of_at` runs before it shapes
/// any cylinder: a named unit and its joined heroes never block (p.5: you always see through your own unit and
/// can always see the target), and from `EPOCH_66_DISTANCE_TRUTH` (D10) a named endpoint that IS a joined hero
/// also excludes its host and the host's other joined heroes (they are the same unit, GF v3.5.1 p.14).
/// `attached` / `attached_to` are the unit-graph legs the walk reads; the game's State carries them.
pub fn sight_excluded(attached: &[Vec<usize>], attached_to: &[Option<usize>], endpoints: &[usize], rules_epoch: u32) -> HashSet<usize> {
    let mut excluded = HashSet::new();
    for &u in endpoints {
        excluded.insert(u);
        excluded.extend(attached[u].iter().copied());
        // D10: a named endpoint can itself be a joined hero. Its host and
        // siblings belong to the same unit and cannot block its sight line.
        if rule_on(rules_epoch, EPOCH_66_DISTANCE_TRUTH) {
            if let Some(host) = attached_to[u] {
                excluded.insert(host);
                excluded.extend(attached[host].iter().copied());
            }
        }
    }
    excluded
}

/// The blocking decision of a sight line without geometry — the leg `blockers_of_at` walks before it shapes any
/// cylinder: every unit except the `sight_excluded` chains and the dormant ones (a unit still in Ambush reserve
/// is off-table and blocks nothing, findings 3/4), in unit order. The caller brings the geometry.
pub fn blocker_units(attached: &[Vec<usize>], attached_to: &[Option<usize>], dormant: &[bool], endpoints: &[usize], rules_epoch: u32) -> Vec<usize> {
    let excluded = sight_excluded(attached, attached_to, endpoints, rules_epoch);
    (0..attached.len()).filter(|&i| !excluded.contains(&i) && !dormant.get(i).copied().unwrap_or(false)).collect()
}

/// Every OTHER unit's alive models as blocker cylinders —
/// `main._solo_los_blockers`. Which units block is `blocker_units`' answer (the two named units and their
/// attached heroes never block, p.5; a unit still in Ambush reserve is off-table and blocks nothing,
/// `dormant`); this shapes the cylinders around it.
pub fn blockers_of(state: &State, from: usize, to: usize, rules_epoch: u32) -> Vec<Blocker> {
    blockers_of_at(state, from, to, rules_epoch, rules_epoch)
}

/// `blockers_of`, with the epoch the blocker HEIGHTS follow (`model_height_at`) apart from the one the rest reads.
fn blockers_of_at(state: &State, from: usize, to: usize, rules_epoch: u32, height_epoch: u32) -> Vec<Blocker> {
    let mut out = Vec::new();
    // The walk stays bounded by the roster, as before the extraction (synthetic States may carry longer leg vectors).
    for i in blocker_units(&state.attached, &state.attached_to, &state.dormant, &[from, to], rules_epoch).into_iter().filter(|&i| i < state.units()) {
        for (k, p) in state.positions[i].iter().enumerate() {
            let r = state.radii[i].get(k).copied().unwrap_or(0.016);
            out.push(Blocker {
                cyl: Cyl { c: [p[0], p[2]], r, y0: p[1], y1: p[1] + model_height_at(state, i, r, height_epoch) },
                unit: i,
                aircraft: state.aircraft[i],
            });
        }
    }
    out
}

struct BlockTarget<'a> {
    unit: usize,
    pair: crate::regiment::RangePair<'a>,
    bounds: crate::regiment::GapBounds,
    size: (f64, f64),
}

// A joined unit shares a target, never the height of another member.
fn member_size(models: impl Iterator<Item = (f64, f64)>) -> (f64, f64) {
    models.fold((0.0_f64, height_in_for_base_mm(DEFAULT_BASE_MM) * IN2M),
        |(r, h), (radius, height)| (r.max(radius), h.max(height)))
}

fn member_cyl(chain: &[SnapModel], m: &SnapModel, epoch: u32) -> Cyl {
    let (r, h) = member_size(chain.iter().filter(|x| x.member == m.member).map(|x| (x.r, x.height_m(epoch))));
    Cyl { c: [m.p[0], m.p[2]], r, y0: m.p[1], y1: m.p[1] + h }
}

/// Shared by the weapon profiles of this volley. No geometry survives a change of position.
pub(crate) struct BlockReach<'a> {
    state: &'a State,
    member: usize,
    shooter: (f64, f64),
    targets: Vec<BlockTarget<'a>>,
}

impl<'a> BlockReach<'a> {
    pub(crate) fn new(state: &'a State, member: usize, target: usize, epoch: u32, chain: bool) -> Self {
        let size = |u: usize| member_size(state.radii[u].iter().map(|&r| (r, model_height_at(state, u, r, epoch))));
        let targets = std::iter::once(target)
            .chain(state.attached[target].iter().copied().filter(|_| chain))
            .filter(|&t| state.alive[t] > 0)
            .filter_map(|unit| {
                let pair = crate::regiment::RangePair::new(state, member, unit, epoch)?;
                Some(BlockTarget { unit, bounds: pair.bounds(), pair, size: size(unit) })
            })
            .collect();
        Self { state, member, shooter: size(member), targets }
    }

    /// A finite limit asks for a count, no limit asks for the nearest eligible pair.
    pub(crate) fn measure(&self, limit: Option<f64>, arc: Option<ModelArc>, board: Option<(&[Zone], &[Blocker])>) -> (i64, f64) {
        let cyl = |(r, h), p: [f64; 3]| Cyl {
            c: [p[0], p[2]], r, y0: p[1], y1: p[1] + h,
        };
        let (mut count, mut best) = (0, f64::INFINITY);
        for (i, &sp) in self.state.positions[self.member].iter().enumerate() {
            for target in &self.targets {
                let bound = limit.and_then(|r| target.bounds.verdict(r));
                if bound == Some(false) { continue; }
                let (t, pair, size) = (target.unit, &target.pair, target.size);
                let eligible = |j: usize| {
                    let tp = self.state.positions[t][j];
                    arc.is_none_or(|a| a.holds(sp, tp, size.0))
                        && board.is_none_or(|(zones, blockers)| has_los(&cyl(self.shooter, sp), &cyl(size, tp), self.state.aircraft[t], zones, blockers))
                };
                if let Some(reach) = limit {
                    let hit = if bound == Some(true) { (0..self.state.positions[t].len()).any(eligible) }
                        else { pair.reaches(i, reach, eligible) };
                    if hit { count += 1; break; }
                } else {
                    best = best.min(pair.gap_from_in(i, best, eligible));
                }
            }
        }
        (count, best)
    }
}

/// Closest qualifying horizontal pair, including for reports and lender ordering.
/// The caller packs the origin (a bearer or the whole chain) required by that rule.
/// An unreachable pair cannot lend its sight to a nearer model. No strike height applies.
pub fn range_pair_in(
    from: &[SnapModel], to: &[SnapModel], ask: &SightAsk, zones: &[Zone], blockers: &[Blocker],
) -> f64 {
    let epoch = ask.rules_epoch;
    let mut best = f64::INFINITY;
    for a in from {
        for b in to {
            let gap = geom::footprint_gap_in(geom::to_f32(a.p), a.footprint(epoch), geom::to_f32(b.p), b.footprint(epoch));
            if gap < best && gap <= ask.reach_in && (ask.waive_los ||
                has_los(&member_cyl(from, a, epoch), &member_cyl(to, b, epoch), ask.to_aircraft, zones, blockers)) {
                best = gap;
            }
        }
    }
    best
}

/// `main._solo_sighted_count` :4125-4147 for ONE weapon: the member's alive
/// models that have both range and sight to the target unit, whose models
/// INCLUDE its attached heroes' (:4131-4135).
///
/// `reach_in` is the weapon's already-shortened reach; the base-EDGE slack
/// (:4141-4145, GF v3.5.1 p.4 "measure from the closest point") is added here,
/// which is also the fix for the port's centre-to-centre range gate.
/// `indirect` waives the sight half and keeps the range gate (:4136-4138).
/// `arc` is the caller's: a SHOT hands in `regiment::shooting_arc`, a question of sight alone hands in `None`.
#[allow(clippy::too_many_arguments)]
pub fn sighted_count(
    state: &State,
    zones: &[Zone],
    blockers: &[Blocker],
    member: usize,
    target: usize,
    reach_in: f64,
    indirect: bool,
    horizontal_sort: bool,
    arc: Option<ModelArc>,
    rules_epoch: u32,
) -> i64 {
    if crate::regiment::base_ranges(state, member, target, rules_epoch) {
        let view = (!indirect).then_some((zones, blockers));
        return BlockReach::new(state, member, target, rules_epoch, true).measure(Some(reach_in), arc.filter(|_| !indirect), view).0;
    }
    let mut targets: Vec<[f64; 3]> = Vec::new();
    for &t in std::iter::once(&target).chain(state.attached[target].iter()) {
        targets.extend(state.positions[t].iter().copied());
    }
    let (from_r, to_r) = (unit_radius_m(state, member), unit_radius_m(state, target));
    let (from_h, to_h) = (unit_height_m(state, member, rules_epoch), unit_height_m(state, target, rules_epoch));
    let to_air = state.aircraft[target];
    let range_m = reach_in * IN2M + from_r + to_r;
    sighted_models(&state.positions[member], &targets, range_m, horizontal_sort, |sp, tp| {
        indirect
            || (arc.is_none_or(|a| a.holds(sp, tp, to_r))
                && has_los(
                    &Cyl { c: [sp[0], sp[2]], r: from_r, y0: sp[1], y1: sp[1] + from_h },
                    &Cyl { c: [tp[0], tp[2]], r: to_r, y0: tp[1], y1: tp[1] + to_h },
                    to_air,
                    zones,
                    blockers,
                ))
    })
}

/// One model of a POSITION SNAPSHOT: where it stands, its circumscribing base radius, its base axes in mm (negative width tags a regiment base, 0, 0 =
/// round) and its facing, and `member` = the unit of its chain it belongs to (0 = the unit itself, k = its k-th
/// joined hero).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct SnapModel {
    pub p: [f64; 3],
    pub r: f64,
    pub w_mm: f64,
    pub d_mm: f64,
    pub yaw: f32,
    pub member: usize,
}

impl SnapModel {
    fn block(&self, epoch: u32) -> bool {
        self.w_mm < 0.0 && self.d_mm > 0.0 && rule_on(epoch, crate::acts::PENDING_EPOCH_REGIMENT_BASE_RANGE)
    }

    fn footprint(&self, epoch: u32) -> geom::Footprint {
        if self.block(epoch) {
            geom::Footprint::Rect { sx: -self.w_mm / 2000., sz: self.d_mm / 2000., yaw: self.yaw }
        } else {
            self.gap_shape(epoch).unwrap_or(BaseShape::Round).footprint(self.r)
        }
    }

    /// An OVAL base as `SeparationChecker.shape_for_model` reads `base_is_oval` (equal axes included).
    fn gap_shape(&self, rules_epoch: u32) -> Option<BaseShape> {
        let yaw = geom::base_turn(self.yaw, rules_epoch);
        (self.w_mm > 0.0 && self.d_mm > 0.0).then_some(BaseShape::Oval { w_mm: self.w_mm, d_mm: self.d_mm, yaw })
    }

    /// The model's sight height (`SoloController.sight_height_m`): an oval only when its two axes differ.
    fn height_m(&self, rules_epoch: u32) -> f64 {
        let shape = match self.gap_shape(rules_epoch) {
            Some(s) if self.w_mm != self.d_mm => s,
            _ => BaseShape::Round,
        };
        model_height_shaped_m(shape, self.r, rules_epoch)
    }
}

/// What `sighted_in_snapshot` is asked: the weapon's reach in inches BEFORE the base-edge slack, the Indirect waiver
/// (range stays, sight goes), the Who Can Shoot own-gap reading (G4R6 F-SIGHT-OWN-GAP: a joined hero's base does not
/// extend its host's weapons), the drag's first-hit stop, the target's Aircraft flag and the rules epoch.
#[derive(Clone, Copy, Debug, Default)]
pub struct SightAsk {
    pub reach_in: f64,
    pub waive_los: bool,
    pub own_models_only: bool,
    pub first_hit: bool,
    pub to_aircraft: bool,
    pub rules_epoch: u32,
}

/// `main._solo_unit_base_radius_m` over a snapshot chain: the largest base of the defense holder in `holder_radius_m` — the unit itself,
/// or from `EPOCH_73_V36` (G4R3 F-T-SIGHT-LONE) its first joined hero with a model left when the unit has none.
fn holder_radius_m(chain: &[SnapModel], rules_epoch: u32) -> f64 {
    let holder = if !rule_on(rules_epoch, EPOCH_73_V36) || chain.iter().any(|m| m.member == 0) {
        Some(0)
    } else {
        chain.iter().map(|m| m.member).min()
    };
    holder.map_or(0.0, |h| chain.iter().filter(|m| m.member == h).map(|m| m.r).fold(0.0, f64::max))
}

/// `SoloController.unit_sight_height_m` over a snapshot chain: its TALLEST model, floored at a 32 mm infantry model.
fn chain_height_m(chain: &[SnapModel], rules_epoch: u32) -> f64 {
    let floor = model_height_shaped_m(BaseShape::Round, DEFAULT_BASE_MM / 2000.0, rules_epoch);
    chain.iter().fold(floor, |h, m| h.max(m.height_m(rules_epoch)))
}

/// `main._solo_sighted_count` over a POSITION SNAPSHOT — the live table between commands or an AI probe's hypothetical
/// spots, which no session state holds: the shooter's OWN models with both range and sight to at least one model of the
/// target chain (GF Advanced Rules v3.5.1 p.8 "Who Can Shoot"). G4-T5 (`EPOCH_73_V36`): with an oval base on either side
/// the nearest real base-edge gap (`geom::pair_gap_m`, the shooter's joined heroes left out on `own_models_only`) must
/// lie within the reach first. Range is horizontal and base-EDGE to base-edge (B11: the reach plus both holders' largest
/// radii); sight is `has_los_skipping` between the two chains' cylinders unless waived. `pairs` gets each counted pair.
/// From `EPOCH_199_MARK_GRANTS` a unit without own models looks from its first joined Hero that stands (GF / AoF Core Rules
/// v3.6.1 p. 2, Hero); `own_models_only` asks for the unit's own models and never does.
#[allow(clippy::too_many_arguments)]
pub fn sighted_in_snapshot(
    shooter: &[SnapModel],
    target: &[SnapModel],
    ask: &SightAsk,
    zones: &[Zone],
    blockers: &[Blocker],
    skip: impl Fn(usize) -> bool,
    pairs: Option<&mut Vec<[[f64; 3]; 2]>>,
) -> i64 {
    let epoch = ask.rules_epoch;
    let block = shooter.iter().chain(target).any(|m| m.block(epoch));
    if !block && rule_on(epoch, EPOCH_73_V36) && shooter.iter().chain(target).any(|m| m.gap_shape(epoch).is_some()) {
        let shape = |m: &SnapModel| m.gap_shape(epoch).unwrap_or(BaseShape::Round);
        let mut gap = f64::INFINITY;
        for a in shooter.iter().filter(|m| !ask.own_models_only || m.member == 0) {
            for b in target {
                gap = gap.min(geom::pair_gap_m(geom::to_f32(a.p), a.r, shape(a), geom::to_f32(b.p), b.r, shape(b)) / IN2M);
            }
        }
        if gap.max(0.0) > ask.reach_in {
            return 0;
        }
    }
    let whole_unit = !ask.own_models_only && rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let first = if whole_unit { shooter.iter().map(|m| m.member).min().unwrap_or(0) } else { 0 };
    let sources = || shooter.iter().filter(|m| m.member == first);
    let own: Vec<[f64; 3]> = sources().map(|m| m.p).collect();
    let feet = block.then(|| sources().map(|m| (m, m.footprint(epoch))).collect::<Vec<_>>());
    let targets: Vec<[f64; 3]> = target.iter().map(|m| m.p).collect();
    let (from_r, to_r) = (holder_radius_m(shooter, epoch), holder_radius_m(target, epoch));
    let (from_h, to_h) = (chain_height_m(shooter, epoch), chain_height_m(target, epoch));
    // Centre order cannot bound turned corners. Keep the range and sight tests on the same pair.
    let range_m = if block { f64::INFINITY } else { ask.reach_in * IN2M + (from_r + to_r) };
    sighted_indices(&own, &targets, range_m, true, ask.first_hit, |i, j| {
        let (sp, tp) = (own[i], targets[j]);
        if let Some(feet) = &feet {
            let gap = geom::footprint_gap_in(geom::to_f32(sp), feet[i].1, geom::to_f32(tp), target[j].footprint(epoch));
            return gap <= ask.reach_in && (ask.waive_los || has_los_skipping(
                &member_cyl(shooter, feet[i].0, epoch), &member_cyl(target, &target[j], epoch),
                ask.to_aircraft, zones, blockers, &skip));
        }
        ask.waive_los
            || has_los_skipping(
                &Cyl { c: [sp[0], sp[2]], r: from_r, y0: sp[1], y1: sp[1] + from_h },
                &Cyl { c: [tp[0], tp[2]], r: to_r, y0: tp[1], y1: tp[1] + to_h },
                ask.to_aircraft,
                zones,
                blockers,
                &skip,
            )
    }, pairs)
}

/// `screen` for one volley in a game: each shooter-chain member's models with its own unit radius and
/// height, the defense holder's models (and, for the sighting set only, its joined heroes') with the holder's, as
/// `sighted_count` builds them; `blockers_of` keeps both chains and dormant units out. A unit built with one model is `single`.
pub fn screen_of(state: &State, zones: &[Zone], shooter: usize, target: usize, rules_epoch: u32) -> Screen {
    let mut shooters = Vec::new();
    for &m in std::iter::once(&shooter).chain(state.attached[shooter].iter()) {
        let (r, h) = (unit_radius_m(state, m), unit_height_m(state, m, rules_epoch));
        shooters.extend(state.positions[m].iter().map(|p| Cyl { c: [p[0], p[2]], r, y0: p[1], y1: p[1] + h }));
    }
    let (r, h) = (unit_radius_m(state, target), unit_height_m(state, target, rules_epoch));
    let cyl = |p: &[f64; 3]| Cyl { c: [p[0], p[2]], r, y0: p[1], y1: p[1] + h };
    let targets: Vec<Cyl> = state.positions[target].iter().map(cyl).collect();
    let also: Vec<Cyl> = state.attached[target].iter().flat_map(|&t| state.positions[t].iter().map(cyl)).collect();
    let blockers = blockers_of(state, shooter, target, rules_epoch);
    let single = state.profile(target).model_count <= 1;
    screen(&shooters, &targets, &also, single, state.aircraft[target], zones, &blockers)
}

/// `main.SOLO_LOS_UNBOUNDED_RANGE_IN` main.gd:9174 — the "range never gates"
/// sentinel the unit-level query passes so `sighted_count` is a pure sight test.
pub const UNBOUNDED_RANGE_IN: f64 = 9999.0;

/// `SoloController._has_los` (:6121-6128) as main.gd:2338 wires it:
/// `_solo_sighted_count(shooter, target, SOLO_LOS_UNBOUNDED_RANGE_IN) > 0` —
/// ANY alive model of `i` with a sight line to ANY alive model of `j`, terrain
/// volumes and every other unit's bases included, the range half switched off. Only the model HEIGHTS follow
/// `rules_epoch` (an oval base reads its mean axis from `EPOCH_73_V36`); the rest still reads `CURRENT_RULES_EPOCH`.
pub fn unit_sees(state: &State, zones: &[Zone], i: usize, j: usize, rules_epoch: u32) -> bool {
    any_sighted(state, zones, i, j, None, rules_epoch)
}

/// `unit_sees` for a SHOT: one model of `i` both sees `j` and has it in its front arc (`regiment::shooting_arc`; every
/// unit without a block shoots all round, so the two answers are one). Spells, Marks and buffs ask `unit_sees`.
pub fn unit_can_shoot(state: &State, zones: &[Zone], i: usize, j: usize, rules_epoch: u32) -> bool {
    any_sighted(state, zones, i, j, shooting_arc(state, i, rules_epoch), rules_epoch)
}

fn any_sighted(state: &State, zones: &[Zone], i: usize, j: usize, arc: Option<ModelArc>, rules_epoch: u32) -> bool {
    let blockers = blockers_of_at(state, i, j, CURRENT_RULES_EPOCH, rules_epoch);
    sighted_count(state, zones, &blockers, i, j, UNBOUNDED_RANGE_IN, false,
        rule_on(CURRENT_RULES_EPOCH, EPOCH_66_DISTANCE_TRUTH), arc, rules_epoch) > 0
}

/// `BattleSim.capture`'s sight sweep (battle_sim.gd:1563-1576) as one row-major
/// n x n matrix in ROSTER order: `m[i * n + j]` is `unit_sees(i, j)`.
///
/// Only CROSS-PLAYER pairs are asked, which is the sweep's own shape — the
/// GDScript writes `matrix[ok]` only where `other["player"] != su["player"]`,
/// and `BattleSim.sees` reads an unlisted key as `true`. A dormant unit
/// neither sees nor is seen there either (its whole row is `{}`), and `true`
/// is what both readers already answer for one. The pre-3.6 reading; a game asks `sight_matrix_at`.
pub fn sight_matrix(state: &State, terrain: &Terrain) -> Vec<bool> {
    sight_matrix_at(state, terrain, EPOCH_72_PLAYTEST_RULES)
}

/// `sight_matrix` as the game at `rules_epoch` reads the board (`zones_of_at`).
pub fn sight_matrix_at(state: &State, terrain: &Terrain, rules_epoch: u32) -> Vec<bool> {
    let n = state.units();
    let zones = zones_of_at(terrain, rules_epoch);
    let mut m = vec![true; n * n];
    for i in 0..n {
        for j in 0..n {
            if state.player[i] == state.player[j] || state.dormant[i] || state.dormant[j] {
                continue;
            }
            m[i * n + j] = unit_sees(state, &zones, i, j, rules_epoch);
        }
    }
    m
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::terrain::{CellParams, Obb, PlainTerrain};

    const M: f64 = IN2M;

    fn at(x_in: f64, z_in: f64) -> [f64; 3] {
        [x_in * M, 0.0, z_in * M]
    }

    fn cyl(x_in: f64, z_in: f64, base_mm: f64) -> Cyl {
        let r = base_mm / 2000.0;
        Cyl { c: [x_in * M, z_in * M], r, y0: 0.0, y1: model_height_m(r) }
    }

    fn blocker(x_in: f64, z_in: f64, base_mm: f64, unit: usize) -> Blocker {
        Blocker { cyl: cyl(x_in, z_in, base_mm), unit, aircraft: false }
    }

    /// A 4 x 4 board of 3 in cells (board-centred, x and z from -6 to 6 in); the two columns at x >= 0 stand 6 in high.
    fn half_raised() -> Terrain {
        let level_in = (0..16).map(|i| if i % 4 >= 2 { 6.0 } else { 0.0 }).collect();
        terrain::tier_board_for_test(4, 4, level_in, Vec::new())
    }

    /// Heightfield plan step 10: the height gate makes a tier a surface. Red before: `surface_y_m` knew containers
    /// only and answered 0 on the 6 in tier.
    #[test]
    fn a_model_on_a_6in_tier_stands_at_6in_from_the_height_gate() {
        let (t, at) = (half_raised(), |x_in: f64, z_in: f64| [x_in * M, z_in * M]);
        assert_eq!(surface_y_m(&t, at(1.5, 0.0), EPOCH_94_PARITY_BATCH), 6.0 * M);
        assert_eq!(surface_y_m(&t, at(4.5, -4.5), EPOCH_94_PARITY_BATCH), 6.0 * M, "any cell of the block");
        assert_eq!(surface_y_m(&t, at(-1.5, 0.0), EPOCH_94_PARITY_BATCH), 0.0, "the ground column");
        assert_eq!(surface_y_m(&t, at(9.0, 0.0), EPOCH_94_PARITY_BATCH), 0.0, "off the grid is the table");
        // the gate: one epoch below, and a board with no tiers at the gate, both play flat
        assert_eq!(surface_y_m(&t, at(1.5, 0.0), EPOCH_94_PARITY_BATCH - 1), 0.0);
        let flat = board(&[]);
        assert_eq!(surface_y_m(&flat, at(1.5, 0.0), EPOCH_94_PARITY_BATCH), 0.0);
    }

    /// A container on a tier stands on whichever is higher: its 2.5 in roof over the ground, the 3 in tier under it.
    #[test]
    fn a_container_roof_and_a_tier_give_the_higher_surface() {
        let level_in: Vec<f64> = (0..16).map(|i| if i % 4 >= 2 { 3.0 } else { 0.0 }).collect();
        let mut p = terrain::PlainTerrain {
            cell_params: terrain::CellParams { table_size_feet: [1.0, 1.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: M },
            tiers: Some(terrain::TierGrid { nx: 4, nz: 4, cell_in: 3.0, level_in, ladders: Vec::new(), stairs: Vec::new() }),
            ..Default::default()
        };
        p.containers = vec![terrain::ContainerObb { c: [-1.5 * M, 0.0], he: [1.0 * M, 1.0 * M], yaw: 0.0 }, terrain::ContainerObb { c: [1.5 * M, 0.0], he: [1.0 * M, 1.0 * M], yaw: 0.0 }];
        let t = Terrain::build(&p);
        let h = |x_in: f64| surface_y_m(&t, [x_in * M, 0.0], EPOCH_94_PARITY_BATCH);
        assert_eq!(h(-1.5), 2.5 * M, "a container on the ground");
        assert_eq!(h(1.5), 3.0 * M, "a container on a 3 in tier: the tier is higher");
    }

    /// A model of `base_mm` standing at `x_in` on a surface `y_in` high (z = 0).
    fn cyl_on(x_in: f64, y_in: f64, base_mm: f64) -> Cyl {
        let r = base_mm / 2000.0;
        Cyl { c: [x_in * M, 0.0], r, y0: y_in * M, y1: y_in * M + model_height_m(r) }
    }

    /// A 6 x 2 board of 3 in cells (x from -9 to 9 in), the columns given by `levels` (same on both rows).
    fn strip(levels: [f64; 6]) -> Terrain {
        terrain::tier_board_for_test(6, 2, (0..12).map(|i| levels[i % 6]).collect(), Vec::new())
    }

    #[test]
    fn centre_sight_requires_two_living_units_even_for_aircraft_and_empty_boards() {
        let t = strip([0.0, 0.0, 6.0, 6.0, 0.0, 0.0]);
        let zones = zones_of_at(&t, EPOCH_94_PARITY_BATCH);
        let (a, b) = (cyl_on(-6.0, 0.0, 32.0), cyl_on(6.0, 0.0, 32.0));
        let sees = |source, target, aircraft, board: &[Zone]| unit_terrain_los(&a, &b, source, target, aircraft, board);
        assert!(sees(2, 1, false, &[]));
        assert!(!sees(2, 1, false, &zones));
        assert!(sees(1, 1, true, &zones));
        assert!(!sees(0, 1, true, &zones), "a dead observer cannot see an Aircraft");
        assert!(!sees(1, 0, true, &zones), "a dead Aircraft is no target");
        assert!(!sees(1, 0, false, &[]), "no overlay still requires a living target");
    }

    /// Heightfield plan step 10b. Red before: a tier made no zone, two models on the ground saw each other through a
    /// 6 in block (and the gate and the no-tiers board keep that: nothing changes there).
    #[test]
    fn a_tier_blocks_sight_on_the_ground() {
        let t = strip([0.0, 0.0, 6.0, 6.0, 0.0, 0.0]);
        let (a, b) = (cyl_on(-6.0, 0.0, 32.0), cyl_on(6.0, 0.0, 32.0));
        let sees = |t: &Terrain, epoch: u32| has_los(&a, &b, false, &zones_of_at(t, epoch), &[]);
        assert!(!sees(&t, EPOCH_94_PARITY_BATCH), "the block stands between them");
        assert!(sees(&t, EPOCH_94_PARITY_BATCH - 1), "one epoch below the gate the board plays flat");
        assert!(sees(&strip([0.0; 6]), EPOCH_94_PARITY_BATCH), "no raised cell, no block");
        assert_eq!(zones_of_at(&t, EPOCH_94_PARITY_BATCH).len(), 1, "the two raised cells of a row run are one block");
    }

    /// A model on the edge of a 6 in roof sees over the 3 in tier below it to the ground beyond; the same target is
    /// hidden from the back of the roof, where the roof's own rim is in the way.
    #[test]
    fn a_roof_sees_over_a_lower_tier() {
        let t = strip([6.0, 6.0, 3.0, 0.0, 0.0, 0.0]);
        let zones = zones_of_at(&t, EPOCH_94_PARITY_BATCH);
        assert_eq!(zones.len(), 2, "the 6 in roof and the 3 in tier");
        let ground = cyl_on(4.0, 0.0, 32.0);
        assert!(has_los(&cyl_on(-3.5, 6.0, 32.0), &ground, false, &zones, &[]), "over the 3 in tier at 4 in");
        assert!(!has_los(&cyl_on(-8.5, 6.0, 32.0), &ground, false, &zones, &[]), "from the back of the roof the rim hides it");
    }

    #[test]
    fn the_foot_of_a_wall_is_hidden_from_the_back_of_the_roof() {
        let t = strip([0.0, 0.0, 0.0, 6.0, 6.0, 6.0]);
        let zones = zones_of_at(&t, EPOCH_94_PARITY_BATCH);
        let foot = cyl_on(-1.0, 0.0, 32.0);
        assert!(!has_los(&cyl_on(8.0, 6.0, 32.0), &foot, false, &zones, &[]), "from the back of the roof the rim hides the foot");
        assert!(has_los(&cyl_on(1.0, 6.0, 32.0), &cyl_on(-8.0, 0.0, 32.0), false, &zones, &[]), "from the rim it sees the far ground");
    }

    /// The shared case file (`test/fixtures/one_core/cover_screen_cases.json`, also read by the
    /// gdUnit twin) through `screen`, every case.
    #[test]
    fn cover_screen_matches_the_shared_cases() {
        let path = format!("{}/../../test/fixtures/one_core/cover_screen_cases.json", env!("CARGO_MANIFEST_DIR"));
        let doc: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).expect("the cover case file")).unwrap();
        assert_eq!(doc["foot_lift_m"].as_f64(), Some(FOOT_LIFT_M));
        let f = |v: &serde_json::Value| v.as_f64().unwrap();
        let xy = |v: &serde_json::Value| [f(&v[0]), f(&v[1])];
        let cyls = |c: &serde_json::Value, k: &str| -> Vec<Cyl> {
            let (r, h) = (f(&c[format!("{k}_r")]), f(&c[format!("{k}_h")]));
            let pts = c[format!("{k}s")].as_array().unwrap();
            pts.iter().map(|p| Cyl { c: [f(&p[0]), f(&p[2])], r, y0: f(&p[1]), y1: f(&p[1]) + h }).collect()
        };
        let cases = doc["cases"].as_array().unwrap();
        let mut bad = Vec::new();
        for c in cases {
            let blockers: Vec<Blocker> = c["blockers"].as_array().unwrap().iter().map(|b| Blocker {
                cyl: Cyl { c: xy(&b["c"]), r: f(&b["r"]), y0: f(&b["y0"]), y1: f(&b["y1"]) },
                unit: b["unit"].as_u64().unwrap() as usize,
                aircraft: b["aircraft"].as_bool().unwrap(),
            }).collect();
            let zones: Vec<Zone> = c["boxes"].as_array().unwrap().iter()
                .map(|b| Zone::shelf_box(xy(&b["c"]), xy(&b["he"]), f(&b["yaw"]), f(&b["y0"]), f(&b["y1"]), true)).collect();
            let got = screen(&cyls(c, "shooter"), &cyls(c, "target"), &[], c["single"].as_bool().unwrap(), false, &zones, &blockers);
            let want = &c["want"];
            let hidden: Vec<bool> = want["hidden"].as_array().unwrap().iter().map(|h| h.as_bool().unwrap()).collect();
            let want = Screen { sighting: want["sighting"].as_u64().unwrap() as usize, hidden, screened: want["screened"].as_bool().unwrap() };
            if got != want {
                bad.push(format!("{}: got {got:?}, want {want:?}", c["name"]));
            }
        }
        assert_eq!(cases.len(), 12);
        assert!(bad.is_empty(), "{}", bad.join("\n"));
    }

    /// A third unit of short models between shooter 0 and target 2 hides the target's feet, not its
    /// head; the same unit still in reserve (dormant) hides nothing.
    #[test]
    fn a_third_unit_between_screens_the_target_unless_it_is_dormant() {
        let mut st = crate::sim::tests::four_unit_line();
        st.attached = std::rc::Rc::new(vec![vec![]; 4]);
        st.attached_to = std::rc::Rc::new(vec![None; 4]);
        st.positions[1] = vec![at(0.0, 50.0)];
        st.positions[3] = vec![at(10.0, 0.0)];
        st.radii = std::rc::Rc::new(vec![vec![M], vec![M], vec![M], vec![0.5 * M]]);
        let got = screen_of(&st, &[], 0, 2, 95);
        assert_eq!(got, Screen { sighting: 1, hidden: vec![true], screened: true }, "head over unit 3, feet behind it");
        st.dormant[3] = true;
        let got = screen_of(&st, &[], 0, 2, 95);
        assert_eq!(got, Screen { sighting: 1, hidden: vec![false], screened: false }, "a unit in reserve is not on the table");
    }

    #[test]
    fn attached_hero_sees_through_its_own_host() {
        let mut st = crate::sim::tests::four_unit_line();
        // Unit 1 is the hero attached to host 0. The host stands directly
        // between that hero and target 2; target's hero 3 is exempt already.
        st.positions[1] = vec![at(0.0, 0.0)];
        st.positions[0] = vec![at(0.0, 6.0)];
        st.positions[2] = vec![at(0.0, 12.0)];
        let old = blockers_of(&st, 1, 2, 65);
        assert!(!has_los(&cyl(0.0, 0.0, 32.0), &cyl(0.0, 12.0, 32.0),
            false, &[], &old), "epoch 65 keeps the recorded host blocker");
        let new = blockers_of(&st, 1, 2, 66);
        assert!(has_los(&cyl(0.0, 0.0, 32.0), &cyl(0.0, 12.0, 32.0),
            false, &[], &new),
            "a joined hero's own host is part of the shooter, not a sight blocker");
    }

    /// `VolumetricLos.BASE_HEIGHT_TABLE` — the rows, the clamps and one
    /// interpolation between rows.
    #[test]
    fn base_height_table_interpolates_between_rows_and_clamps_outside() {
        assert_eq!(height_in_for_base_mm(25.0), 1.0);
        assert_eq!(height_in_for_base_mm(10.0), 1.0);
        assert_eq!(height_in_for_base_mm(32.0), 1.25);
        assert_eq!(height_in_for_base_mm(60.0), 3.0);
        assert_eq!(height_in_for_base_mm(160.0), 4.0);
        assert!((height_in_for_base_mm(36.0) - 1.375).abs() < 1e-12);
    }

    /// `test_sighted_models_gates_per_model_behind_a_blocker`
    /// (test/solo_controller_test.gd:792-811), the counting half: the same four
    /// shooters, the same two targets, the same three answers.
    #[test]
    fn sighted_models_gates_per_model_and_by_range() {
        let shooters = [at(2.0, 0.0), at(5.0, 0.0), at(26.0, 0.0), at(29.0, 0.0)];
        let targets = [at(2.0, 12.0), at(26.0, 12.0)];
        // The gdUnit board's CONTAINER strip spans x in [0, 24)": the two
        // shooters past its end see, the two behind it do not.
        let blocked = |a: [f64; 3], _b: [f64; 3]| a[0] / M >= 24.0;
        assert_eq!(sighted_models(&shooters, &targets, 24.0 * M, true, blocked), 2);
        // Range gates too: at 6" nothing reaches a target 12" away.
        assert_eq!(sighted_models(&shooters, &targets, 6.0 * M, true, blocked), 0);
        // Open field: everyone in range fires.
        assert_eq!(sighted_models(&shooters, &targets, 24.0 * M, true, |_, _| true), 4);
        // RED for the caller: no shooters, or no targets, is silence.
        assert_eq!(sighted_models(&[], &targets, 24.0 * M, true, |_, _| true), 0);
        assert_eq!(sighted_models(&shooters, &[], 24.0 * M, true, |_, _| true), 0);
    }

    #[test]
    fn sighted_models_range_order_uses_horizontal_distance() {
        let shooters = [[0.0, 0.0, 0.0]];
        let targets = [[0.0, 5.0 * M, 10.0 * M], [0.0, 0.0, 11.0 * M]];
        assert_eq!(sighted_models(&shooters, &targets, 10.5 * M, false, |_, _| true), 0);
        assert_eq!(sighted_models(&shooters, &targets, 10.5 * M, true, |_, _| true), 1);
    }

    fn snap(x_in: f64, z_in: f64, r: f64, member: usize) -> SnapModel {
        SnapModel { p: at(x_in, z_in), r, member, ..SnapModel::default() }
    }

    fn ask(reach_in: f64, rules_epoch: u32) -> SightAsk {
        SightAsk { reach_in, rules_epoch, ..SightAsk::default() }
    }

    /// The snapshot count is `sighted_count` when the snapshot holds what the State holds: two chains of round bases.
    #[test]
    fn the_snapshot_count_is_the_state_count_on_round_bases() {
        let mut st = crate::sim::tests::four_unit_line();
        st.positions = vec![vec![at(0.0, 0.0), at(3.0, 0.0)], vec![at(-3.0, 0.0)], vec![at(0.0, 12.0), at(30.0, 12.0)],
            vec![at(1.5, 14.0)]];
        st.radii = std::rc::Rc::new(vec![vec![0.016, 0.02], vec![0.025], vec![0.016, 0.016], vec![0.0125]]);
        let chain = |u: usize, h: usize| -> Vec<SnapModel> {
            [(u, 0), (h, 1)].iter().flat_map(|&(i, member)| {
                st.positions[i].iter().zip(st.radii[i].iter()).map(move |(p, &r)| SnapModel { p: *p, r, member, ..SnapModel::default() })
            }).collect()
        };
        let (shooter, target) = (chain(0, 1), chain(2, 3));
        let blockers = blockers_of(&st, 0, 2, 95);
        for reach in 0..=40 {
            assert_eq!(sighted_in_snapshot(&shooter, &target, &ask(reach as f64, 95), &[], &blockers, |_| false, None),
                sighted_count(&st, &[], &blockers, 0, 2, reach as f64, false, true, None, 95), "reach {reach}");
        }
    }

    /// G4-T5 (`EPOCH_73_V36`): an oval's circumscribed radius overstates the slack, so its real edge gates first — facing
    /// included; G4R6: on `own_models_only` a joined hero's base does not carry its host's weapons through that gate.
    #[test]
    fn an_oval_target_is_reached_by_its_real_edge_from_epoch_73() {
        let shooter = [snap(0.0, 0.0, 0.016, 0)];
        let tank = SnapModel { w_mm: 92.0, d_mm: 120.0, ..snap(0.0, 15.29, 0.07560423268574319, 0) };
        let n = |s: &[SnapModel], t: SnapModel, a: SightAsk| sighted_in_snapshot(s, &[t], &a, &[], &[], |_| false, None);
        assert_eq!(n(&shooter, tank, ask(12.0, 72)), 1, "before 73 the circumscribed slack reaches it");
        assert_eq!(n(&shooter, tank, ask(12.0, 73)), 0, "its real edge is 12.3 in away");
        assert_eq!(n(&shooter, tank, ask(12.5, 73)), 1);
        assert_eq!(n(&shooter, SnapModel { yaw: std::f32::consts::FRAC_PI_2, ..tank }, ask(12.5, 73)), 0, "turned: 12.85 in");
        let with_hero = [snap(0.0, 0.0, 0.016, 0), snap(0.0, 10.0, 0.016, 1)];
        assert_eq!(n(&with_hero, tank, ask(12.0, 73)), 1, "the chain's gap is the hero's");
        assert_eq!(n(&with_hero, tank, SightAsk { own_models_only: true, ..ask(12.0, 73) }), 0, "the host's own gap");
    }

    /// Per model: range, sight past a third unit's model, the Indirect waiver, a skipped unit, an Aircraft target, the
    /// drag's first-hit stop, and the pairs that counted.
    #[test]
    fn the_snapshot_counts_per_model_and_names_the_pairs() {
        let shooter = [snap(0.0, 0.0, 0.016, 0), snap(8.0, 0.0, 0.016, 0), snap(10.0, 0.0, 0.016, 0)];
        let target = [snap(0.0, 12.0, 0.016, 0), snap(10.0, 12.0, 0.016, 0)];
        let wall = [blocker(0.0, 6.0, 32.0, 7)];
        let run = |a: SightAsk, skip: usize, pairs: Option<&mut Vec<[[f64; 3]; 2]>>| {
            sighted_in_snapshot(&shooter, &target, &a, &[], &wall, |u| u == skip, pairs)
        };
        let mut pairs = Vec::new();
        assert_eq!(run(ask(13.0, 95), 0, Some(&mut pairs)), 2, "the first model's only target in reach is behind the wall");
        assert_eq!(pairs, vec![[at(8.0, 0.0), at(10.0, 12.0)], [at(10.0, 0.0), at(10.0, 12.0)]]);
        assert_eq!(run(ask(10.0, 95), 0, None), 0, "out of reach");
        assert_eq!(run(SightAsk { waive_los: true, ..ask(13.0, 95) }, 0, None), 3);
        assert_eq!(run(ask(13.0, 95), 7, None), 3, "the wall's unit is left out");
        assert_eq!(run(SightAsk { to_aircraft: true, ..ask(13.0, 95) }, 0, None), 3, "nothing hides an Aircraft");
        let mut first = Vec::new();
        assert_eq!(run(SightAsk { first_hit: true, ..ask(13.0, 95) }, 0, Some(&mut first)), 1);
        assert_eq!(first, vec![[at(8.0, 0.0), at(10.0, 12.0)]]);
    }

    /// G4R3 F-T-SIGHT-LONE (`EPOCH_73_V36`): a joined hero whose host has no model left IS the unit, so its base is the
    /// target's edge slack; before 73 the host spoke for it with no base at all.
    #[test]
    fn a_lone_heros_base_is_the_targets_slack_from_epoch_73() {
        let (shooter, hero) = ([snap(0.0, 0.0, 0.016, 0)], [snap(0.0, 13.0, 0.05, 1)]);
        assert_eq!(sighted_in_snapshot(&shooter, &hero, &ask(12.0, 73), &[], &[], |_| false, None), 1);
        assert_eq!(sighted_in_snapshot(&shooter, &hero, &ask(12.0, 72), &[], &[], |_| false, None), 0);
    }

    /// A model of a THIRD unit standing in the line blocks it — and dropping the
    /// blocker list (the RED of B2) opens the same line.
    #[test]
    fn a_third_units_model_blocks_the_line_and_only_the_blocker_list_says_so() {
        let (from, to) = (cyl(0.0, 0.0, 32.0), cyl(0.0, 12.0, 32.0));
        let wall = [blocker(0.0, 6.0, 32.0, 7)];
        assert!(!has_los(&from, &to, false, &[], &wall));
        assert!(has_los(&from, &to, false, &[], &[])); // RED: no blockers, clear
        // A blocker off the line does not block it.
        assert!(has_los(&from, &to, false, &[], &[blocker(4.0, 6.0, 32.0, 7)]));
        // P6: an Aircraft base is transparent, and an Aircraft TARGET is always
        // visible however the board is packed.
        let air = [Blocker { aircraft: true, ..wall[0] }];
        assert!(has_los(&from, &to, false, &[], &air));
        assert!(has_los(&from, &to, true, &[], &wall));
    }

    /// The Asgard height rule, as pure geometry: a 25 mm model (1.0" eye) does
    /// not stop two 60 mm models (3.0" eyes) looking at each other, and the same
    /// pair at the same height does.
    #[test]
    fn a_shorter_model_is_seen_over() {
        let (big_a, big_b) = (cyl(0.0, 0.0, 60.0), cyl(0.0, 12.0, 60.0));
        assert!(has_los(&big_a, &big_b, false, &[], &[blocker(0.0, 6.0, 25.0, 7)]));
        assert!(!has_los(&big_a, &big_b, false, &[], &[blocker(0.0, 6.0, 60.0, 7)]));
    }

    /// The closed-gap pass: two models of the SAME unit less than 1" apart close
    /// the lane between them, and the same two of DIFFERENT units do not.
    #[test]
    fn a_sub_inch_gap_between_two_models_of_one_unit_is_closed() {
        let (from, to) = (cyl(0.0, 0.0, 32.0), cyl(0.0, 12.0, 32.0));
        // 40 mm bases (0.787" radius, 1.5" eye — taller than the 1.25" line)
        // whose centres sit 2.0" apart: neither disc touches the lane at x = 0,
        // and the gap between their edges is 0.43".
        let pair = [blocker(-1.0, 6.0, 40.0, 7), blocker(1.0, 6.0, 40.0, 7)];
        assert!(has_los(&from, &to, false, &[], &[pair[0]])); // neither alone blocks
        assert!(!has_los(&from, &to, false, &[], &pair));
        let split = [pair[0], Blocker { unit: 8, ..pair[1] }];
        assert!(has_los(&from, &to, false, &[], &split)); // two units, no wall
        // Widen the same pair past 1" and the lane opens again.
        let wide = [blocker(-1.5, 6.0, 40.0, 7), blocker(1.5, 6.0, 40.0, 7)];
        assert!(has_los(&from, &to, false, &[], &wide));
    }

    /// The refusal names WHO blocks: the first model in the line (input order), else the unit whose closed gap
    /// walls it; a skipped unit (the shooter's or the target's chain) never blocks, and `has_los_skipping` agrees.
    #[test]
    fn the_first_blocker_is_named_and_a_skipped_unit_never_blocks() {
        let (from, to) = (cyl(0.0, 0.0, 32.0), cyl(0.0, 12.0, 32.0));
        let (a, b) = (from.eye(), to.eye());
        let two = [blocker(0.0, 4.0, 32.0, 3), blocker(0.0, 8.0, 32.0, 9)];
        assert_eq!(first_blocking_unit(a, b, &two, |_| false), Some(3));
        assert_eq!(first_blocking_unit(a, b, &two, |u| u == 3), Some(9));
        assert_eq!(first_blocking_unit(a, b, &two, |u| u == 3 || u == 9), None);
        assert!(has_los_skipping(&from, &to, false, &[], &two, |u| u == 3 || u == 9));
        assert!(!has_los_skipping(&from, &to, false, &[], &two, |u| u == 3));
        let gap = [blocker(-1.0, 6.0, 40.0, 5), blocker(1.0, 6.0, 40.0, 5)];
        assert_eq!(first_blocking_unit(a, b, &gap, |_| false), Some(5));
        assert_eq!(first_blocking_unit(a, b, &gap, |u| u == 5), None);
    }

    /// The shaped height is the captured one: a round base reads `r * 2000`; from `EPOCH_73_V36` an oval reads the
    /// mean of its axes (a 75x42 oval: mean 58.5 mm), before it the circumscribed size.
    #[test]
    fn the_shaped_height_reads_the_mean_axis_of_an_oval_from_its_epoch() {
        use crate::geom::BaseShape;
        let r = 75.0f64.hypot(42.0) / 2000.0;
        let oval = BaseShape::Oval { w_mm: 75.0, d_mm: 42.0, yaw: 0.0 };
        assert_eq!(model_height_shaped_m(BaseShape::Round, 0.016, EPOCH_73_V36), model_height_m(0.016));
        let mean = model_height_shaped_m(oval, r, EPOCH_73_V36);
        assert!((mean - height_in_for_base_mm(58.5) * IN2M).abs() < 1e-9, "{mean}");
        assert_eq!(model_height_shaped_m(oval, r, EPOCH_73_V36 - 1), model_height_m(r));
    }

    fn board(cells: &[(i64, i64, i32)]) -> Terrain {
        board_with(cells, Vec::new())
    }

    fn board_with(cells: &[(i64, i64, i32)], sandbox: Vec<Obb>) -> Terrain {
        Terrain::build(&PlainTerrain {
            cells: cells.iter().map(|&(x, z, k)| [x as f64, z as f64, k as f64]).collect(),
            sandbox,
            pieces: vec![],
            containers: Vec::new(),
            walls: vec![],
            cell_params: CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }

    /// A free shelf piece is a floor like a placed one (GF Advanced 3.6.0 "Climbable Terrain": "any terrain piece that
    /// is up to 3" tall may be climbed"): a free container's 2.5" roof and a free ruin's upper floor slab are where a
    /// model stands; a free forest is ground you walk in, and off every footprint the table is 0. Red before: 0 for all.
    #[test]
    fn a_free_container_roof_and_a_free_ruin_floor_are_surfaces() {
        use crate::terrain::Slab;
        let (k, c) = (M, [10.0 * M, 0.0]);
        let slab = Slab { c, he: [2.0 * k, 2.0 * k], yaw: 0.0, y0: 2.9 * k, y1: 3.0 * k };
        let t = board_with(&[], vec![
            Obb { c: [0.0, 0.0], he: [3.0 * k, 1.5 * k], yaw: 0.3, kind: terrain::CONTAINER, slabs: vec![] },
            Obb { c, he: [3.0 * k, 3.0 * k], yaw: 0.0, kind: terrain::RUINS, slabs: vec![slab] },
            Obb { c: [-10.0 * M, 0.0], he: [3.0 * k, 3.0 * k], yaw: 0.0, kind: terrain::FOREST, slabs: vec![] },
        ]);
        let e = crate::acts::CURRENT_RULES_EPOCH;
        let at = |x_in: f64, z_in: f64| [x_in * M, z_in * M];
        assert!((surface_y_m(&t, at(0.0, 0.0), e) - volume_height_in(terrain::CONTAINER) * M).abs() < 1e-12);
        assert!((surface_y_m(&t, at(10.0, 0.0), e) - 3.0 * k).abs() < 1e-12, "the floor slab");
        assert_eq!(surface_y_m(&t, at(12.5, 0.0), e), 0.0, "inside the ruin hull, off its floor: the ground");
        assert_eq!(surface_y_m(&t, at(-10.0, 0.0), e), 0.0, "a free forest is no floor");
        assert_eq!(surface_y_m(&t, at(0.0, 5.0), e), 0.0, "off every footprint");
    }

    /// `zones_of`: one volume per contiguous zone of one type, DANGEROUS never a
    /// volume, and the grid frame centred the way `zones_of_at` centres it
    /// (a 6x4 table is a 30x30 grid, so cell 15 is world cell 0).
    #[test]
    fn zones_are_one_volume_per_contiguous_painted_patch() {
        let t = board(&[
            (15, 15, terrain::FOREST),
            (16, 15, terrain::FOREST),
            (20, 20, terrain::FOREST), // a SECOND wood, not touching the first
            (15, 20, terrain::DANGEROUS), // open ground, never a sight volume
            (10, 10, terrain::CONTAINER),
        ]);
        let z = zones_of(&t);
        assert_eq!(z.len(), 3);
        assert_eq!(z.iter().filter(|v| v.solid).count(), 1); // the container
        assert_eq!(z.iter().map(|v| v.cells.len()).sum::<usize>(), 4);
        let wood = z.iter().find(|v| v.cells.len() == 2).unwrap();
        assert!(wood.cells.contains(&(0, 0)) && wood.cells.contains(&(1, 0)));
        assert!((wood.y1 - 3.4 * M).abs() < 1e-12);
        assert!(zones_of(&Terrain::absent()).is_empty());
    }

    /// GF/AoF v3.5.1 p.12 — "units can see into and out of forests, but not
    /// through them", and a CONTAINER hard-blocks either way.
    #[test]
    fn area_terrain_is_seen_into_and_out_of_but_not_through() {
        let wood = zones_of(&board(&[(15, 15, terrain::FOREST)]));
        // World cell (0, 0) is x/z in [0, 3)". Two models on either side of it.
        let (west, east) = (cyl(-3.0, 1.5, 32.0), cyl(6.0, 1.5, 32.0));
        assert!(!has_los(&west, &east, false, &wood, &[]));
        let inside = cyl(1.5, 1.5, 32.0);
        assert!(has_los(&west, &inside, false, &wood, &[])); // see INTO
        assert!(has_los(&inside, &east, false, &wood, &[])); // see OUT OF
        let box_ = zones_of(&board(&[(15, 15, terrain::CONTAINER)]));
        assert!(!has_los(&west, &east, false, &box_, &[]));
        assert!(!has_los(&inside, &east, false, &box_, &[])); // solid, own zone or not
    }

    /// NML-1086 (#415): a base PLANTED in the wood is in the wood — the see-out
    /// exception reads the footprint, not the centre. A 60 mm model whose centre
    /// sits 0.2" outside the painted cell still sees out.
    #[test]
    fn a_base_overlapping_the_zone_edge_counts_as_inside_it() {
        let wood = zones_of(&board(&[(15, 15, terrain::FOREST)]));
        let west = cyl(-3.0, 1.5, 32.0);
        let edge = cyl(-0.2, 1.5, 60.0); // r = 1.18", centre 0.2" west of the cell
        assert!(edge.r > 0.2 * M);
        assert!(has_los(&edge, &west, false, &wood, &[]));
        // A 25 mm model at the same spot does NOT reach the cell (r = 0.49").
        let small = cyl(-0.6, 1.5, 25.0);
        assert!(small.r < 0.6 * M);
        let east = cyl(6.0, 1.5, 32.0);
        assert!(!has_los(&small, &east, false, &wood, &[]));
    }

    /// The wood cell (0, 0) on a grid turned by `yaw`, as `zones_of_at` builds it at `epoch`.
    fn rotated_wood(yaw: f64, epoch: u32) -> Zone {
        Zone { cells: [(0, 0)].into_iter().collect(), cell_m: 3.0 * M, yaw, y1: 3.4 * M, solid: false, foot: None,
            centre_first: rule_on(epoch, EPOCH_127_ROTATED_GRID_CELLS), measured: false }
    }

    /// A base 0.6" south of cell (0, 0), centre in the grid's own frame, turned into the world by `yaw`.
    fn planted(yaw: f64, r: f64) -> Cyl {
        let q = [1.5 * M, -0.6 * M];
        let (s, c) = yaw.sin_cos();
        Cyl { c: [q[0] * c - q[1] * s, q[0] * s + q[1] * c], r, y0: 0.0, y1: model_height_m(0.030) }
    }

    /// From EPOCH_127_ROTATED_GRID_CELLS the same planted base on a ROTATED table is in the wood: the grid's frame turns
    /// with the layout slider, and a base that reaches 0.58" into a wood cell from its south side touches it whatever
    /// the yaw. Red before: the cell search rotated the base's two world corners one by one, which at 30 deg squeezed
    /// the search to the row south of the cell.
    #[test]
    fn epoch_127_a_planted_base_is_in_the_wood_on_a_rotated_grid_too() {
        for yaw_deg in [0.0f64, 30.0, -50.0, 135.0] {
            let wood = rotated_wood(yaw_deg.to_radians(), EPOCH_127_ROTATED_GRID_CELLS);
            assert!(wood.holds(&planted(yaw_deg.to_radians(), 0.030)), "a 60 mm base reaching 0.58 in into the cell at yaw {yaw_deg}");
            assert!(!wood.holds(&planted(yaw_deg.to_radians(), 0.0125)), "a 25 mm base (0.49 in) does not reach it, yaw {yaw_deg}");
        }
    }

    /// Below EPOCH_127_ROTATED_GRID_CELLS (EPOCH_126_DEPLOY_CARGO_ABOARD and older) the corner search stays, so a record
    /// stamped 126 replays as it was played: unrotated the base is in the wood, at 30 deg the old search misses it.
    #[test]
    fn epoch_126_keeps_the_corner_search_for_old_records() {
        use crate::acts::EPOCH_126_DEPLOY_CARGO_ABOARD;
        assert!(rotated_wood(0.0, EPOCH_126_DEPLOY_CARGO_ABOARD).holds(&planted(0.0, 0.030)), "unrotated: both legs agree");
        let yaw = 30.0f64.to_radians();
        assert!(!rotated_wood(yaw, EPOCH_126_DEPLOY_CARGO_ABOARD).holds(&planted(yaw, 0.030)), "the old leg misses at 30 deg");
        assert!(rotated_wood(yaw, EPOCH_127_ROTATED_GRID_CELLS).holds(&planted(yaw, 0.030)), "the new leg finds it");
    }

    /// A model standing ON something taller than the wood looks OVER it — the
    /// whole point of the volumetric query (the slab clip comes up empty).
    #[test]
    fn an_eye_above_the_zone_looks_over_it() {
        let wood = zones_of(&board(&[(15, 15, terrain::FOREST)]));
        let mut west = cyl(-3.0, 1.5, 32.0);
        let mut east = cyl(6.0, 1.5, 32.0);
        assert!(!has_los(&west, &east, false, &wood, &[]));
        for c in [&mut west, &mut east] {
            c.y0 += 4.0 * M;
            c.y1 += 4.0 * M; // both on a 4" roof, eyes above the 3.4" canopy
        }
        assert!(has_los(&west, &east, false, &wood, &[]));
    }

    /// A free shelf piece as an upright box — `VolumetricLos.segment_hits_box`
    /// and the box branch of `circle_in_footprint`. A 6x3" solid at 45 deg,
    /// 2.5" tall (the grid Blocker's profile), centred on the origin.
    #[test]
    fn a_free_solid_blocks_through_it_not_over_or_beside_it() {
        let yaw = std::f64::consts::FRAC_PI_4;
        let solid = [Zone::shelf_box([0.0, 0.0], [3.0 * M, 1.5 * M], yaw, 0.0, 2.5 * M, true)];
        let (west, east) = (cyl(-8.0, 0.0, 32.0), cyl(8.0, 0.0, 32.0)); // eyes 1.25" up
        assert!(!has_los(&west, &east, false, &solid, &[]));
        let (mut up_w, mut up_e) = (west, east);
        for c in [&mut up_w, &mut up_e] {
            c.y0 += 3.0 * M;
            c.y1 += 3.0 * M; // both on a 3" floor: eyes above the 2.5" roof
        }
        assert!(has_los(&up_w, &up_e, false, &solid, &[]));
        // 6" north clears the rotated corner (its reach is (3 + 1.5) * sin 45 = 3.2").
        assert!(has_los(&cyl(-8.0, 6.0, 32.0), &cyl(8.0, 6.0, 32.0), false, &solid, &[]));
    }

    /// An AREA box (a free ruin's 6" hull): see in, see out, never through.
    #[test]
    fn an_area_box_lets_its_occupant_see_out_but_nobody_through() {
        let ruin = [Zone::shelf_box([0.0, 0.0], [4.5 * M, 3.0 * M], 0.0, 0.0, 6.0 * M, false)];
        let inside = cyl(0.0, 0.0, 32.0);
        let (west, east) = (cyl(-10.0, 0.0, 32.0), cyl(10.0, 0.0, 32.0));
        assert!(has_los(&inside, &east, false, &ruin, &[]));
        assert!(has_los(&west, &inside, false, &ruin, &[]));
        assert!(!has_los(&west, &east, false, &ruin, &[]));
    }

    /// The table's own verdicts on 1,000 free shelf pieces (tools/shelf_sight_parity.gd, pinned to
    /// `VolumetricLos.has_los` by test/shelf_sight_parity_test.gd): the core agrees on every one.
    #[test]
    fn free_shelf_piece_sight_matches_the_table_on_1000_cases() {
        let fx: serde_json::Value = serde_json::from_str(include_str!(
            "../../../test/fixtures/shelf_sight_parity/cases.json"
        ))
        .unwrap();
        let f = |v: &serde_json::Value| v.as_f64().unwrap();
        let pair = |v: &serde_json::Value| [f(&v[0]), f(&v[1])];
        let cy = |d: &serde_json::Value| Cyl { c: pair(&d["c"]), r: f(&d["r"]), y0: f(&d["y0"]), y1: f(&d["y1"]) };
        let cases = fx["cases"].as_array().unwrap();
        assert_eq!(cases.len(), 1000);
        let wrong: Vec<usize> = (0..cases.len())
            .filter(|&i| {
                let c = &cases[i];
                let solid = c["solid"].as_bool().unwrap();
                let z = [Zone::shelf_box(pair(&c["c"]), pair(&c["he"]), f(&c["yaw"]), 0.0, f(&c["y1"]), solid)];
                has_los(&cy(&c["from"]), &cy(&c["to"]), false, &z, &[]) != c["los"].as_bool().unwrap()
            })
            .collect();
        assert!(wrong.is_empty(), "{} of 1000 disagree, first {:?}", wrong.len(), &wrong[..wrong.len().min(10)]);
    }

    /// The dormant shelf-sight seam: ON, a free CONTAINER piece of the recorded
    /// header blocks the way the table's box does; OFF, the core keeps today's
    /// painted-cells-only reading, so every corpus and rollout is unchanged.
    #[test]
    fn the_shelf_seam_adds_free_pieces_and_off_changes_nothing() {
        let piece = Obb { c: [0.0, 0.0], he: [3.0 * M, 1.5 * M], yaw: 0.0, kind: terrain::CONTAINER, slabs: vec![] };
        let t = board_with(&[], vec![piece]);
        let (west, east) = (cyl(-8.0, 0.0, 32.0), cyl(8.0, 0.0, 32.0));
        assert!(zones_of_with(&t, false).is_empty());
        assert!(has_los(&west, &east, false, &zones_of_with(&t, false), &[]));
        assert!(!has_los(&west, &east, false, &zones_of_with(&t, true), &[]));
    }

    /// Rules 3.6: a ruin gives cover but no longer hides a model behind it, so it is no sight volume at epoch 73;
    /// a forest and a container keep theirs, and every earlier epoch reads the board as before.
    #[test]
    fn a_ruin_is_a_sight_volume_at_epoch_72_and_not_at_epoch_73() {
        let t = board(&[(15, 15, terrain::RUINS), (20, 20, terrain::FOREST), (10, 10, terrain::CONTAINER)]);
        assert_eq!(zones_of_at(&t, crate::acts::EPOCH_72_PLAYTEST_RULES).len(), 3);
        let z73 = zones_of_at(&t, crate::acts::EPOCH_73_V36);
        assert_eq!(z73.len(), 2, "the forest and the container stay");
        assert!(z73.iter().all(|v| (v.y1 - 6.0 * M).abs() > 1e-9), "no 6\" ruin volume is left");
    }

    /// A freely placed ruin follows the same rule (the shelf seam ON).
    #[test]
    fn a_free_ruin_piece_is_a_sight_volume_at_epoch_72_and_not_at_epoch_73() {
        let piece = Obb { c: [0.0, 0.0], he: [3.0 * M, 1.5 * M], yaw: 0.0, kind: terrain::RUINS, slabs: vec![] };
        let t = board_with(&[], vec![piece]);
        let (west, east) = (cyl(-8.0, 0.0, 32.0), cyl(8.0, 0.0, 32.0));
        let z72 = zones_of_with_at(&t, true, crate::acts::EPOCH_72_PLAYTEST_RULES);
        assert_eq!(z72.len(), 1);
        assert!(!has_los(&west, &east, false, &z72, &[]));
        let z73 = zones_of_with_at(&t, true, crate::acts::EPOCH_73_V36);
        assert!(z73.is_empty(), "the free ruin is no sight volume at 73");
        assert!(has_los(&west, &east, false, &z73, &[]));
    }
}
