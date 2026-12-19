//! D8a (NML-1073 M5) — the rulebook-LEGAL objective layout, seeded, identical on
//! table and twin. A draw-for-draw mirror of `scripts/solo/objective_layout.gd`;
//! that file carries the long-form rationale and the book quotation.
//!
//! THE RULE (GF Advanced Rules v3.5.1, "PLACING OBJECTIVES", restated identically
//! in the Advanced Missions "MISSION OBJECTIVES" block): D3+2 markers; the players
//! roll-off and the winner picks who places the first; then they alternate placing
//! one marker each OUTSIDE the deployment zones and over 9" from other markers,
//! never in an unreachable position.
//!
//! WHAT THIS IS NOT: the book BOUNDS the placement, it never says WHERE the players
//! place. This is therefore a layout LEGAL BY THE RULES, not one PLACED BY THE
//! PLAYERS — candidates are drawn from a dedicated seeded stream and illegal ones
//! rejected. `first_placer`/`placed_by` are still rolled and carried so a real
//! placement doctrine can replace `draw` alone, leaving the stream and stamp intact.
//!
//! THE STREAM: one `GodotRng` seeded with the LAYOUT seed, drawn in the pinned order
//! `count -> roll-off -> placements`. NOT the table's global RNG (the terrain
//! layouter consumes it a data-dependent number of times, which is why D2 banked the
//! boards instead of porting it) and NOT `SoloController._rng` (extra draws there
//! would shift every recorded roll-off).
//!
//! ALL LEGALITY MATHS IS INTEGER — a 1" lattice against integer zone polygons — so
//! no float tie can make the two sides disagree.

use std::collections::HashMap;

use serde_json::Value;

use crate::rng::GodotRng;
use crate::terrain::{Terrain, CELL_IN, CONTAINER};

/// Book: "over 9 inches away from other markers".
pub const MARKER_GAP_IN: i64 = 9;
/// OURS, NOT THE BOOK'S — the book names an edge distance only for King of the Hill
/// / Mosh Pit, none for the generic alternate placement. Stamped so a reader sees it
/// was a choice. `objective_layout.gd:EDGE_MARGIN_IN`.
pub const EDGE_MARGIN_IN: i64 = 3;
/// Random attempts per marker before the deterministic sweep takes over.
pub const DRAW_CAP: usize = 1000;
/// `SoloController.roll_off`'s own tie cap.
pub const ROLL_OFF_CAP: usize = 100;

/// The stamp the recorder writes and this module re-derives.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Layout {
    pub count_roll: i64,
    pub first_placer: i64,
    pub layout_seed: i64,
    pub edge_margin_in: i64,
    pub positions: Vec<(i64, i64)>,
    pub placed_by: Vec<i64>,
    pub swept: i64,
}

/// One polygon of a deployment zone, integer table-centred inches.
pub type Poly = Vec<[i64; 2]>;

/// The board as the legality test needs it: painted cells in the RECORDED 0-based
/// grid index, plus the grid dimension. `from_terrain` is the normal way in.
pub struct Cells {
    map: HashMap<(i64, i64), i32>,
    n: i64,
}

impl Cells {
    pub fn from_terrain(t: &Terrain) -> Cells {
        Cells { map: t.painted_cells().collect(), n: t.n() }
    }

    pub fn from_pairs(pairs: &[((i64, i64), i32)], n: i64) -> Cells {
        Cells { map: pairs.iter().copied().collect(), n }
    }

    /// `SchoolTerrain.cell_of` school_terrain.gd:52-53 — `int(floor(...))`.
    #[inline]
    fn type_at_in(&self, x_in: i64, z_in: i64) -> i32 {
        let cx = (x_in as f64 / CELL_IN + self.n as f64 / 2.0).floor() as i64;
        let cz = (z_in as f64 / CELL_IN + self.n as f64 / 2.0).floor() as i64;
        *self.map.get(&(cx, cz)).unwrap_or(&0)
    }
}

/// `ObjectiveLayout.generate`. `count` is the mission's raw catalog value, taken as
/// the JSON `Value` so the GDScript type test (`spec is float or spec is int` FIRST,
/// only then the "d3+N" string) is mirrored exactly — a number never draws.
pub fn generate(
    layout_seed: i64,
    count: &Value,
    zones: &[Zone],
    cells: &Cells,
    table_w_in: f64,
    table_d_in: f64,
) -> Layout {
    let mut rng = GodotRng::new(layout_seed);
    // Draw order, pinned: count, then the roll-off, then the placements.
    let count_roll = count_of(count, &mut rng);
    let first_placer = roll_off(&mut rng);
    let hx = (table_w_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let hz = (table_d_in / 2.0) as i64 - EDGE_MARGIN_IN;
    let mut positions: Vec<(i64, i64)> = Vec::new();
    let mut swept = 0i64;
    for _ in 0..count_roll {
        match draw(&mut rng, hx, hz, &positions, zones, cells) {
            Some(p) => positions.push(p),
            None => match sweep(hx, hz, &positions, zones, cells) {
                Some(p) => {
                    swept += 1;
                    positions.push(p);
                }
                // No legal cell left at all: fewer markers, stamped honestly.
                None => break,
            },
        }
    }
    let placed_by = (0..positions.len() as i64)
        .map(|i| if i % 2 == 0 { first_placer } else { 3 - first_placer })
        .collect();
    Layout {
        count_roll,
        first_placer,
        layout_seed,
        edge_margin_in: EDGE_MARGIN_IN,
        positions,
        placed_by,
        swept,
    }
}

/// `ObjectiveLayout._count` — D3+2, or the mission's fixed int (which draws nothing).
pub fn count_of(spec: &Value, rng: &mut GodotRng) -> i64 {
    if spec.is_number() {
        let v = spec.as_i64().unwrap_or_else(|| spec.as_f64().map(|f| f as i64).unwrap_or(0));
        return v.max(1);
    }
    let s = spec.as_str().unwrap_or("d3+2").trim().to_lowercase();
    if let Some(rest) = s.strip_prefix("d3+") {
        if let Ok(add) = rest.parse::<i64>() {
            return rng.randi_range(1, 3) + add;
        }
    }
    rng.randi_range(1, 3) + 2
}

/// `ObjectiveLayout._roll_off` — with no doctrine to model the winner's CHOICE of who
/// places first, the winner places first.
pub fn roll_off(rng: &mut GodotRng) -> i64 {
    for _ in 0..ROLL_OFF_CAP {
        let d1 = rng.randi_range(1, 6);
        let d2 = rng.randi_range(1, 6);
        if d1 != d2 {
            return if d1 > d2 { 1 } else { 2 };
        }
    }
    1
}

fn draw(
    rng: &mut GodotRng,
    hx: i64,
    hz: i64,
    pos: &[(i64, i64)],
    zones: &[Zone],
    cells: &Cells,
) -> Option<(i64, i64)> {
    for _ in 0..DRAW_CAP {
        let x = rng.randi_range(-hx, hx);
        let z = rng.randi_range(-hz, hz);
        if is_legal(x, z, pos, zones, cells) {
            return Some((x, z));
        }
    }
    None
}

/// `ObjectiveLayout._sweep` — the deterministic fall-back, x ascending outermost.
/// Public: the doctrine modes keep this last resort (design 1) instead of a copy.
pub fn sweep(
    hx: i64,
    hz: i64,
    pos: &[(i64, i64)],
    zones: &[Zone],
    cells: &Cells,
) -> Option<(i64, i64)> {
    for x in -hx..=hx {
        for z in -hz..=hz {
            if is_legal(x, z, pos, zones, cells) {
                return Some((x, z));
            }
        }
    }
    None
}

/// The book's three constraints, exact in integers. Public: the gate's legality
/// self-test calls it, so one definition answers for both the rule and the check.
pub fn is_legal(x: i64, z: i64, pos: &[(i64, i64)], zones: &[Zone], cells: &Cells) -> bool {
    for &(qx, qz) in pos {
        let (dx, dz) = (x - qx, z - qz);
        // "over 9 inches" — exactly 9.0 is NOT over.
        if dx * dx + dz * dz <= MARKER_GAP_IN * MARKER_GAP_IN {
            return false;
        }
    }
    for zone in zones {
        if in_zone(x, z, zone) {
            return false;
        }
    }
    cells.type_at_in(x, z) != CONTAINER
}

/// A deployment zone element: a polygon (integer inches), or (Attack & Defend / runtime marker disc) a disc in inches.
/// `DeploymentCatalog.in_zone` is the table's twin.
#[derive(Debug, Clone, PartialEq)]
pub enum Zone {
    Poly(Poly),
    Disc { c: [f64; 2], r: f64 },
}

/// A point on the boundary counts as INSIDE for both shapes.
pub fn in_zone(px: i64, pz: i64, zone: &Zone) -> bool {
    match zone {
        Zone::Poly(poly) => in_poly(px, pz, poly),
        Zone::Disc { c, r } => {
            let (dx, dz) = (px as f64 - c[0], pz as f64 - c[1]);
            *r >= 0.0 && dx * dx + dz * dz <= r * r
        }
    }
}

/// `ObjectiveLayout._in_poly` — even-odd crossing in pure integers; a point ON the
/// boundary counts as INSIDE, so "outside the deployment zones" is strict.
pub fn in_poly(px: i64, pz: i64, poly: &Poly) -> bool {
    let m = poly.len();
    let mut inside = false;
    for i in 0..m {
        let a = poly[i];
        let b = poly[(i + m - 1) % m];
        let (ax, az, bx, bz) = (a[0], a[1], b[0], b[1]);
        if (bx - ax) * (pz - az) - (bz - az) * (px - ax) == 0
            && ax.min(bx) <= px
            && px <= ax.max(bx)
            && az.min(bz) <= pz
            && pz <= az.max(bz)
        {
            return true;
        }
        if (az > pz) != (bz > pz) {
            let d = bz - az;
            let lhs = (px - ax) * d;
            let rhs = (pz - az) * (bx - ax);
            if (d > 0 && lhs < rhs) || (d < 0 && lhs > rhs) {
                inside = !inside;
            }
        }
    }
    inside
}

/// The two players' zone polygons out of a `DeploymentCatalog` style, flattened —
/// the legality test does not care which side a polygon belongs to.
pub fn zones_of_style(style: &Value) -> Vec<Zone> {
    let mut out: Vec<Zone> = Vec::new();
    for pk in ["1", "2"] {
        if let Some(polys) = style.get("zones").and_then(|z| z.get(pk)) {
            out.extend(zones_of_list(polys));
        }
    }
    out
}

/// One player's zone list (`[polygon | {"disc": {c, r_in}}, ..]`) as `Zone`s.
pub fn zones_of_list(polys: &Value) -> Vec<Zone> {
    let mut out: Vec<Zone> = Vec::new();
    for poly in polys.as_array().map(|a| a.as_slice()).unwrap_or(&[]) {
        if let Some(d) = poly.get("disc") {
            let c = d.get("c").and_then(|c| c.as_array());
            let at = |i: usize| c.and_then(|c| c.get(i)).and_then(|v| v.as_f64()).unwrap_or(0.0);
            let r = d.get("r_in").and_then(|v| v.as_f64()).unwrap_or(0.0);
            out.push(Zone::Disc { c: [at(0), at(1)], r });
            continue;
        }
        let Some(pts) = poly.as_array() else { continue };
        out.push(Zone::Poly(
            pts.iter()
                .filter_map(|p| p.as_array())
                .filter(|p| p.len() >= 2)
                .map(|p| [p[0].as_f64().unwrap_or(0.0) as i64, p[1].as_f64().unwrap_or(0.0) as i64])
                .collect(),
        ));
    }
    out
}

/// True when the style's deployment zones stand on the x edges: the first zone is narrower in x than in z.
fn zone_axis_x(style: &Value) -> bool {
    let Some(poly) = style.get("zones").and_then(|z| z.get("1")).and_then(Value::as_array)
        .and_then(|a| a.first()).and_then(Value::as_array) else { return false };
    let (mut min_x, mut max_x, mut min_z, mut max_z) =
        (f64::INFINITY, f64::NEG_INFINITY, f64::INFINITY, f64::NEG_INFINITY);
    for p in poly.iter().filter_map(Value::as_array).filter(|p| p.len() >= 2) {
        let (x, z) = (p[0].as_f64().unwrap_or(0.0), p[1].as_f64().unwrap_or(0.0));
        min_x = min_x.min(x);
        max_x = max_x.max(x);
        min_z = min_z.min(z);
        max_z = max_z.max(z);
    }
    (max_x - min_x) < (max_z - min_z)
}

/// `MissionCatalog.marker_positions` `mission_catalog.gd:78-112` — the catalog's four
/// deterministic layouts (missions R2). `alternate` (Duel, Pitched Battle) returns
/// `[]` here, same as the table; callers keep using `generate` for it. `style` keeps
/// PER-SIDE identity (unlike the flattened `zones_of_style`), because
/// `deploy_zone_front` needs P1's centroid apart from P2's; positions come back
/// `[P1, P2]` — the order `owned_by = index + 1` (sabotage/demolition) relies on.
pub fn marker_positions(
    placement: &str,
    edge_in: f64,
    style: &Value,
    table_w_in: f64,
    table_d_in: f64,
) -> Vec<(f64, f64)> {
    let x_axis = zone_axis_x(style);
    let out: Vec<(f64, f64)> = match placement {
        "quarter_centres" => quarter_band_centres(style, table_w_in, table_d_in),
        "deploy_zone_centres" | "deploy_zone_front" => {
            let mut out = Vec::new();
            for pk in ["1", "2"] {
                let Some(first) = style
                    .get("zones")
                    .and_then(|z| z.get(pk))
                    .and_then(|v| v.as_array())
                    .and_then(|a| a.first())
                    .and_then(|p| p.as_array())
                else {
                    continue;
                };
                let (mut cx, mut cz, mut n) = (0.0, 0.0, 0.0);
                for p in first.iter().filter_map(|p| p.as_array()).filter(|p| p.len() >= 2) {
                    cx += p[0].as_f64().unwrap_or(0.0);
                    cz += p[1].as_f64().unwrap_or(0.0);
                    n += 1.0;
                }
                if n <= 0.0 {
                    continue;
                }
                cx /= n;
                cz /= n;
                if placement == "deploy_zone_front" {
                    if x_axis {
                        let s = if cx > 0.0 { 1.0 } else if cx < 0.0 { -1.0 } else { 0.0 };
                        cx = s * (table_w_in / 2.0 - edge_in);
                    } else {
                        let s = if cz > 0.0 { 1.0 } else if cz < 0.0 { -1.0 } else { 0.0 };
                        cz = s * (table_d_in / 2.0 - edge_in);
                    }
                }
                out.push((cx, cz));
            }
            out
        }
        "table_centre" => vec![(0.0, 0.0)],
        _ => Vec::new(),
    };
    // Audit §2.11 class-killer: the catalog may never again return a marker the
    // book's legality gate rejects. Checked for `quarter_centres` only —
    // `deploy_zone_front` legitimately sits ON the zone front by the book.
    if placement == "quarter_centres" {
        let zones = zones_of_style(style);
        let cells = Cells::from_pairs(&[], 30);
        for (i, &(x, z)) in out.iter().enumerate() {
            let others: Vec<(i64, i64)> = out
                .iter()
                .enumerate()
                .filter(|(j, _)| *j != i)
                .map(|(_, &(a, b))| (a as i64, b as i64))
                .collect();
            assert!(
                is_legal(x as i64, z as i64, &others, &zones, &cells),
                "marker ({x},{z}) is illegal — audit 2.11"
            );
        }
    }
    out
}

/// `quarter_centres`, RULE_FIDELITY_AUDIT_2026-09-13 §2.11. The book (GF Advanced
/// Rules v3.5.1 p.25 "Seize Ground", p.26 "Domination", identical wording) says
/// "Divide the NON-DEPLOYMENT ZONE AREA of the table into 4 equal quarters, and
/// place one marker at the center of each" — the band between the zones, not the
/// whole table. front_line's zones end at z = ±12, so the band is z in [-12, 12]
/// and the centres are (±18, ±6); the old whole-table quarters (±18, ±12) sat
/// exactly on each player's deployment line.
fn quarter_band_centres(style: &Value, table_w_in: f64, table_d_in: f64) -> Vec<(f64, f64)> {
    let x_axis = zone_axis_x(style);
    let (span, half) = if x_axis { (table_w_in, table_d_in / 4.0) } else { (table_d_in, table_w_in / 4.0) };
    let (mut lo, mut hi) = (-span / 2.0, span / 2.0);
    for (pk, from_side_1) in [("1", true), ("2", false)] {
        let first = style.get("zones").and_then(|z| z.get(pk)).and_then(|v| v.as_array())
            .and_then(|a| a.first()).and_then(|p| p.as_array());
        if let Some(first) = first {
            for p in first.iter().filter_map(|p| p.as_array()).filter(|p| p.len() >= 2) {
                let v = p[if x_axis { 0 } else { 1 }].as_f64().unwrap_or(0.0);
                if from_side_1 { lo = lo.max(v); } else { hi = hi.min(v); }
            }
        }
    }
    let depth = hi - lo;
    if x_axis {
        vec![(lo + depth / 4.0, -half), (lo + depth / 4.0, half),
            (lo + 3.0 * depth / 4.0, -half), (lo + 3.0 * depth / 4.0, half)]
    } else {
        vec![(-half, lo + depth / 4.0), (half, lo + depth / 4.0),
            (-half, lo + 3.0 * depth / 4.0), (half, lo + 3.0 * depth / 4.0)]
    }
}

/// GEN-20 (lead ruling 28.11.): on a generated board a fixed marker never stands in a solid cell. A marker that touches
/// one (its point inside or on the edge of a solid cell of `tiers`, the board centred on the table) moves to the
/// nearest spot that touches open ground only (level 0, not solid) inside its own band: a quarter centre stays in its
/// quarter of the non-deployment band, a zone-front marker stays on its zone front (it moves along it), the table
/// centre anywhere. A marker whose half-turn partner was placed first takes the partner's mirror, so both sides keep a
/// point-symmetric layout. No open spot in the band: the marker stays. `markers` are `marker_positions`'s output.
pub fn off_solid_cells(markers: &[(f64, f64)], placement: &str, tiers: &crate::terrain::TierGrid, solid: &[u16], x_axis: bool) -> Vec<(f64, f64)> {
    let (nx, nz, c) = (i64::from(tiers.nx), i64::from(tiers.nz), tiers.cell_in);
    let (ox, oz) = (-(nx as f64) * c / 2.0, -(nz as f64) * c / 2.0);
    let span = |v: f64, o: f64, n: i64| { let t = (v - o) / c; ((t.ceil() as i64 - 1).max(0), (t.floor() as i64).min(n - 1)) };
    let touched = |(x, z): (f64, f64)| {
        let ((x0, x1), (z0, z1)) = (span(x, ox, nx), span(z, oz, nz));
        (z0..=z1).flat_map(move |cz| (x0..=x1).map(move |cx| (cz * nx + cx) as usize)).collect::<Vec<_>>()
    };
    let is_solid = |i: usize| solid.contains(&(i as u16));
    let open = |p: (f64, f64)| { let t = touched(p); !t.is_empty() && t.iter().all(|&i| !is_solid(i) && tiers.level_in[i] == 0.0) };
    let centre = |i: i64, o: f64| o + (i as f64 + 0.5) * c;
    // a quarter of the band is half the gap between the near and the far quarter centres on each axis
    let quarter_hx = (markers.iter().map(|m| m.0).fold(f64::MIN, f64::max) - markers.iter().map(|m| m.0).fold(f64::MAX, f64::min)) / 2.0;
    let quarter_hz = (markers.iter().map(|m| m.1).fold(f64::MIN, f64::max) - markers.iter().map(|m| m.1).fold(f64::MAX, f64::min)) / 2.0;
    let mut out: Vec<(f64, f64)> = Vec::with_capacity(markers.len());
    for (k, &m) in markers.iter().enumerate() {
        if let Some(j) = markers[..k].iter().position(|p| (p.0 + m.0).abs() < 1e-9 && (p.1 + m.1).abs() < 1e-9 && m != (0.0, 0.0)) {
            out.push((-out[j].0, -out[j].1));
            continue;
        }
        if !touched(m).iter().any(|&i| is_solid(i)) {
            out.push(m);
            continue;
        }
        let cands: Vec<(f64, f64)> = match placement {
            "deploy_zone_front" | "deploy_zone_centres" if x_axis => (0..nz).map(|cz| (m.0, centre(cz, oz))).collect(),
            "deploy_zone_front" | "deploy_zone_centres" => (0..nx).map(|cx| (centre(cx, ox), m.1)).collect(),
            _ => (0..nz).flat_map(|cz| (0..nx).map(move |cx| (centre(cx, ox), centre(cz, oz)))).collect(),
        };
        let in_band = |p: &(f64, f64)| placement != "quarter_centres"
            || ((p.0 - m.0).abs() <= quarter_hx && (p.1 - m.1).abs() <= quarter_hz);
        let d2 = |p: &(f64, f64)| (p.0 - m.0).powi(2) + (p.1 - m.1).powi(2);
        let best = cands.into_iter().filter(|p| in_band(p) && open(*p))
            .min_by(|a, b| d2(a).total_cmp(&d2(b)).then(a.0.abs().total_cmp(&b.0.abs())).then(a.1.abs().total_cmp(&b.1.abs())));
        out.push(best.unwrap_or(m));
    }
    out
}

/// GEN-20, the one placement every reader takes (the table through its binding, the trainer through nml-core-py):
/// [`marker_positions`], moved off the solid cells of `board` (its tiers and solid cells) when one is given.
pub fn marker_positions_on(placement: &str, edge_in: f64, style: &Value, table_w_in: f64, table_d_in: f64,
    board: Option<(&crate::terrain::TierGrid, &[u16])>) -> Vec<(f64, f64)> {
    let markers = marker_positions(placement, edge_in, style, table_w_in, table_d_in);
    board.map_or_else(|| markers.clone(), |(t, s)| off_solid_cells(&markers, placement, t, s, zone_axis_x(style)))
}

/// GEN-20: the board a reader hands [`marker_positions_on`] as data - `{"tiers": {nx, nz, cell_in, level_in, ..},
/// "solid_cells": [..]}` (the table's `tiers_of_board`), or None for no board / anything else.
pub fn board_of(v: &Value) -> Option<(crate::terrain::TierGrid, Vec<u16>)> {
    let tiers = serde_json::from_value(v.get("tiers")?.clone()).ok()?;
    Some((tiers, serde_json::from_value(v.get("solid_cells").cloned().unwrap_or_default()).unwrap_or_default()))
}
