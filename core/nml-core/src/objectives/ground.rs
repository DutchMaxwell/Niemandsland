//! Marker access is stricter than movement. A point on a seam touches both cells.
//! Keep the board digest, movement, and the original placement draws unchanged.
use super::{board_of, in_zone, zone_axis_x, zones_of_style, Cells, Layout, Zone, CELL_IN, CONTAINER, EDGE_MARGIN_IN, MARKER_GAP_IN};
use serde_json::Value;

type Point = (f64, f64);

fn distance2(a: Point, b: Point) -> f64 {
    (a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)
}

pub struct Ground {
    blocked: Vec<(Point, f64, &'static str)>,
    half: Point,
    zones: Vec<Zone>,
    x_axis: bool,
}

impl Ground {
    pub fn new(cells: &Cells, board: &Value, style: &Value, w: f64, d: f64) -> Self {
        let mut blocked = Vec::new();
        let centre = |i: f64, n: f64, size: f64| (i + 0.5 - n / 2.0) * size;
        for (&(x, z), &kind) in &cells.map {
            if kind == CONTAINER {
                let coord = |i: i64| centre(i as f64, cells.n as f64, CELL_IN);
                blocked.push(((coord(x), coord(z)), CELL_IN / 2.0, "solid terrain"));
            }
        }
        if let Some((t, solid)) = board_of(board) {
            let overhead: Vec<u16> = serde_json::from_value(board["overhead_cells"].clone()).unwrap_or_default();
            let nx = usize::from(t.nx);
            for (i, &h) in t.level_in.iter().take(nx * usize::from(t.nz)).enumerate() {
                let reason = if solid.contains(&(i as u16)) { "solid terrain" }
                    else if h > 0.0 { "raised terrain" }
                    else if overhead.contains(&(i as u16)) { "overhead terrain" }
                    else { continue };
                blocked.push(((centre((i % nx) as f64, nx as f64, t.cell_in),
                    centre((i / nx) as f64, f64::from(t.nz), t.cell_in)), t.cell_in / 2.0, reason));
            }
        }
        Self { blocked, half: (w / 2.0, d / 2.0), zones: zones_of_style(style), x_axis: zone_axis_x(style) }
    }

    fn reason(&self, p: Point) -> Option<&'static str> {
        self.blocked.iter().find(|((x, z), half, _)| (p.0 - x).abs() <= *half && (p.1 - z).abs() <= *half).map(|b| b.2)
    }

    /// Answers why a table-centred point in inches lies on blocked ground, a seam blocking both sides.
    pub fn blocked_at(&self, x: f64, z: f64) -> Option<&'static str> {
        self.reason((x, z))
    }

    /// Keep a quarter or a zone's centre/front line first, then expand outwards.
    /// Rank by actual distance on the editor's 1" grid. Opposite anchors break ties oppositely.
    fn nearest(&self, from: Point, placement: &str, quarter: Point, others: &[Point], mirror: bool) -> Option<Point> {
        let margin = if placement == "alternate" { EDGE_MARGIN_IN as f64 } else { 1.0 };
        let (hx, hz) = ((self.half.0 - margin) as i64, (self.half.1 - margin) as i64);
        let side = if from.0 < 0.0 || (from.0 == 0.0 && from.1 < 0.0) { -1.0 } else { 1.0 };
        let gap2 = (MARKER_GAP_IN * MARKER_GAP_IN) as f64;
        let zone_marker = matches!(placement, "deploy_zone_front" | "deploy_zone_centres");
        let across = |p: Point| if self.x_axis { p.0 } else { p.1 };
        let in_band = |p: Point| match placement {
            "quarter_centres" => (p.0 - from.0).abs() <= quarter.0 && (p.1 - from.1).abs() <= quarter.1,
            _ if zone_marker => across(p) == across(from),
            _ => true,
        };
        let legal = |p: Point| {
            let in_deployment = self.zones.iter().any(|z| in_zone(p.0 as i64, p.1 as i64, z));
            let zone_ok = match placement {
                "deploy_zone_centres" => in_deployment && across(p) * across(from) > 0.0,
                "deploy_zone_front" => in_band(p) || !in_deployment,
                _ => !in_deployment,
            };
            zone_ok && others.iter().all(|&q| distance2(p, q) > gap2) && self.reason(p).is_none()
        };
        let mut best = None;
        let mut rank = (true, f64::INFINITY);
        for x in -hx..=hx {
            for z in -hz..=hz {
                let p = (side * x as f64, side * z as f64);
                let score = (!in_band(p), distance2(p, from));
                let other = (-p.0, -p.1);
                if score < rank && legal(p) && (!mirror || (distance2(p, other) > gap2 && legal(other))) {
                    rank = score;
                    best = Some(p);
                }
            }
        }
        best
    }

    /// Reserve all untouched anchors. The editor supplies already placed markers as a
    /// read-only prefix and asks for either one new spot or a point-symmetric pair.
    pub fn adjust(&self, points: &[Point], placement: &str, placed: &[Point], mirror: bool, mut report: impl FnMut(usize, String)) -> Vec<Point> {
        let quarter = if placement == "quarter_centres" && points.len() == 4 {
            ((points[3].0 - points[0].0).abs() / 2.0, (points[3].1 - points[0].1).abs() / 2.0)
        } else { self.half };
        let mut out = placed.to_vec();
        for (i, &p) in points.iter().enumerate() {
            let index = out.len() + 1;
            let reason = self.reason(p).or_else(|| if mirror { self.reason((-p.0, -p.1)) } else { None });
            let mut dest = p;
            if let Some(why) = reason {
                let mut others = out.clone();
                others.extend(points[i + 1..].iter().copied().filter(|&q| self.reason(q).is_none()));
                let Some(to) = self.nearest(p, placement, quarter, &others, mirror) else {
                    report(i, format!("Objective #{index} not placed ({why}): no legal ground left."));
                    break;
                };
                dest = to;
                for j in 0..=usize::from(mirror) {
                    let s = if j == 0 { 1.0 } else { -1.0 };
                    report(i + j, format!("Objective #{} moved {:.2}\" to ({}\", {}\") — {why}{}.",
                        index + j, distance2(p, to).sqrt(), (s * to.0) as i64, (s * to.1) as i64, if mirror { " in mirrored pair" } else { "" }));
                }
            }
            out.push(dest);
            if mirror { out.push((-dest.0, -dest.1)); }
        }
        out.split_off(placed.len())
    }

    /// Align the AI-only roll lines with their markers before appending moves.
    /// A roll and its correction are one battle-log entry, even with alternating seats.
    pub fn adjust_layout(&self, layout: &mut Layout, ai_slots: &[i64]) {
        let mut rolls = std::mem::take(&mut layout.log).into_iter();
        let mut notes: Vec<_> = layout.placed_by.iter().map(|slot| {
            if ai_slots.contains(slot) { rolls.next().unwrap_or_default() } else { String::new() }
        }).collect();
        notes.extend(rolls);
        let points: Vec<_> = layout.positions.iter().map(|&(x, z)| (x as f64, z as f64)).collect();
        layout.positions = self.adjust(&points, "alternate", &[], false, |i, line| {
            if !notes[i].is_empty() {
                notes[i].push_str(". ");
            }
            notes[i].push_str(&line);
        })
            .into_iter().map(|(x, z)| (x as i64, z as i64)).collect();
        layout.log = notes.into_iter().take(layout.positions.len() + 1).filter(|s| !s.is_empty()).collect();
        layout.placed_by.truncate(layout.positions.len());
    }
}
