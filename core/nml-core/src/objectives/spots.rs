//! Mission objective-marker spots. Coordinates are integer table-centred inches; "over 9\"" is strict.
#![allow(clippy::too_many_arguments)]

use serde_json::{json, Value};

use crate::rng::GodotRng;

use super::ground::Ground;
use super::{first_owner, in_zone, other_owner, roll_off, zone_of_owner, zones_of_list, Cells, Layout, Zone};

/// The battle-log rule name for a mission marker spot.
pub const MISSION_SPOTS_RULE: &str = "Missions: Objective Marker Spots";
/// Ours: an automatic marker keeps one full inch clear of every table edge.
const AUTO_EDGE_IN: f64 = 1.0;
/// Geometry tolerance in table inches.
const EPS: f64 = 1e-6;

/// One straight edge of a deployment zone, table-centred inches.
pub type Seg = ([f64; 2], [f64; 2]);

/// Answers which mission rule family an id belongs to: 1 behind the front, 2 table middle, 3 front line, 0 other.
fn rule(id: &str) -> u8 {
    if matches!(id, "breakthrough" | "headquarters") {
        1
    } else if matches!(id, "king_of_the_hill" | "mosh_pit") {
        2
    } else if matches!(id, "sabotage" | "demolition") {
        3
    } else {
        0
    }
}

/// Answers whether a zone edge lies along one of the table edges.
fn on_table_edge(a: [f64; 2], b: [f64; 2], w: f64, d: f64) -> bool {
    let vertical = (a[0] - b[0]).abs() < EPS && (a[0].abs() - w / 2.0).abs() < EPS;
    let horizontal = (a[1] - b[1]).abs() < EPS && (a[1].abs() - d / 2.0).abs() < EPS;
    vertical || horizontal
}

/// Answers the distance along one segment one of the `others` shares with it, and removes that stretch.
fn subtract(a: [f64; 2], b: [f64; 2], others: &[Seg], out: &mut Vec<Seg>) {
    let (dx, dz) = (b[0] - a[0], b[1] - a[1]);
    let len = (dx * dx + dz * dz).sqrt();
    if len < EPS { return; }
    let mut cuts: Vec<(f64, f64)> = Vec::new();
    for &(c, e) in others {
        if (dx * (c[1] - a[1]) - dz * (c[0] - a[0])).abs() / len > EPS
            || (dx * (e[1] - a[1]) - dz * (e[0] - a[0])).abs() / len > EPS { continue; }
        let tc = ((c[0] - a[0]) * dx + (c[1] - a[1]) * dz) / (len * len);
        let te = ((e[0] - a[0]) * dx + (e[1] - a[1]) * dz) / (len * len);
        let (lo, hi) = (tc.min(te).max(0.0), tc.max(te).min(1.0));
        if hi - lo > 1e-9 { cuts.push((lo, hi)); }
    }
    cuts.sort_by(|x, y| x.0.total_cmp(&y.0));
    let mut t = 0.0;
    for (lo, hi) in cuts {
        if lo > t + 1e-9 { out.push(([a[0] + t * dx, a[1] + t * dz], [a[0] + lo * dx, a[1] + lo * dz])); }
        t = t.max(hi);
    }
    if t < 1.0 - 1e-9 { out.push(([a[0] + t * dx, a[1] + t * dz], b)); }
}

/// Answers one segment with its endpoints in ascending order, so winding never matters.
fn canon(mut s: Seg) -> Seg {
    if s.1[0] < s.0[0] || (s.1[0] == s.0[0] && s.1[1] < s.0[1]) { s = (s.1, s.0); }
    for p in [&mut s.0, &mut s.1] { for c in p.iter_mut() { if *c == 0.0 { *c = 0.0; } } }
    s
}

/// Merges touching collinear segments so a split strip answers like the whole strip.
fn merge(segs: Vec<Seg>) -> Vec<Seg> {
    let mut out: Vec<Seg> = Vec::new();
    for mut s in segs.into_iter().map(canon) {
        loop {
            let Some(i) = out.iter().position(|o| {
                let (u, v) = ((o.1[0] - o.0[0], o.1[1] - o.0[1]), (s.1[0] - s.0[0], s.1[1] - s.0[1]));
                (u.0 * v.1 - u.1 * v.0).abs() < EPS
                    && [s.0, s.1].iter().any(|p| [o.0, o.1].iter().any(|q| (p[0] - q[0]).abs() < EPS && (p[1] - q[1]).abs() < EPS))
            }) else { break; };
            let o = out.swap_remove(i);
            s = canon((
                if (o.0[0], o.0[1]) > (s.0[0], s.0[1]) { s.0 } else { o.0 },
                if (o.1[0], o.1[1]) > (s.1[0], s.1[1]) { o.1 } else { s.1 },
            ));
        }
        out.push(s);
    }
    out.sort_by_key(|s| (s.0[0].to_bits(), s.0[1].to_bits(), s.1[0].to_bits(), s.1[1].to_bits()));
    out
}

/// Answers the border edges of one side's deployment zone that lie inside the table: every table edge
/// stretch is left out, and so is every seam two pieces of the same side share, whole or in part.
pub fn front(style: &Value, side: i64, w: f64, d: f64) -> Vec<Seg> {
    let Some(zones) = style.pointer(&format!("/zones/{side}")).and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut pieces: Vec<Vec<Seg>> = Vec::new();
    for poly in zones {
        let pts: Vec<[f64; 2]> = poly.as_array().into_iter().flatten().filter_map(Value::as_array)
            .filter(|p| p.len() >= 2)
            .map(|p| [p[0].as_f64().unwrap_or(0.0), p[1].as_f64().unwrap_or(0.0)])
            .collect();
        if pts.len() < 3 { continue; }
        let edges: Vec<Seg> = (0..pts.len()).map(|i| (pts[i], pts[(i + 1) % pts.len()]))
            .filter(|&(a, b)| ((a[0] - b[0]).abs() >= EPS || (a[1] - b[1]).abs() >= EPS) && !on_table_edge(a, b, w, d))
            .collect();
        if !edges.is_empty() { pieces.push(edges); }
    }
    let mut out: Vec<Seg> = Vec::new();
    for (pi, edges) in pieces.iter().enumerate() {
        let others: Vec<Seg> = pieces.iter().enumerate().filter(|&(pj, _)| pj != pi)
            .flat_map(|(_, es)| es.iter().copied()).collect();
        for &(a, b) in edges { subtract(a, b, &others, &mut out); }
    }
    merge(out)
}

/// Answers the longest front-line edge, ties broken by endpoints so the drawing direction never matters.
fn longest_front(segs: &[Seg]) -> Option<Seg> {
    let key = |s: &Seg| {
        let (p, q) = canon(*s);
        ((q[0] - p[0]).powi(2) + (q[1] - p[1]).powi(2), p[0], p[1], q[0], q[1])
    };
    segs.iter().copied().max_by(|a, b| {
        let (al, ax, az, bx, bz) = key(a);
        let (bl, cx, cz, dx, dz) = key(b);
        al.total_cmp(&bl).then_with(|| cx.total_cmp(&ax)).then_with(|| cz.total_cmp(&az))
            .then_with(|| dx.total_cmp(&bx)).then_with(|| dz.total_cmp(&bz))
    })
}

/// Answers the distance from a point to a line segment.
fn pseg(px: f64, pz: f64, a: [f64; 2], b: [f64; 2]) -> f64 {
    let (dx, dz) = (b[0] - a[0], b[1] - a[1]);
    let len2 = dx * dx + dz * dz;
    let t = if len2 == 0.0 { 0.0 } else { (((px - a[0]) * dx + (pz - a[1]) * dz) / len2).clamp(0.0, 1.0) };
    ((px - a[0] - t * dx).powi(2) + (pz - a[1] - t * dz).powi(2)).sqrt()
}

/// Answers the distance from a point to a deployment zone.
fn zdist(x: i64, z: i64, q: &Zone) -> f64 {
    if in_zone(x, z, q) { return 0.0; }
    match q {
        Zone::Poly(p) => (0..p.len()).map(|i| {
            let (a, b) = (p[i], p[(i + 1) % p.len()]);
            pseg(x as f64, z as f64, [a[0] as f64, a[1] as f64], [b[0] as f64, b[1] as f64])
        }).fold(f64::INFINITY, f64::min),
        Zone::Disc { c, r } => (((x as f64 - c[0]).powi(2) + (z as f64 - c[1]).powi(2)).sqrt() - r).max(0.0),
    }
}

/// Answers the distance from a point to the nearest table edge.
fn egap(x: i64, z: i64, w: f64, d: f64) -> f64 {
    (w / 2.0 - x as f64).min(w / 2.0 + x as f64).min(d / 2.0 - z as f64).min(d / 2.0 + z as f64)
}

/// The parsed deployment zones and front lines one spot question needs.
struct Frame {
    sides: [Vec<Zone>; 2],
    fronts: [Vec<Seg>; 2],
    all: Vec<Zone>,
    w: f64,
    d: f64,
}

impl Frame {
    fn new(style: &Value, w: f64, d: f64) -> Frame {
        let sides = [zones_of_list(&style["zones"]["1"]), zones_of_list(&style["zones"]["2"])];
        let all = sides.iter().flatten().cloned().collect();
        let fronts = [front(style, 1, w, d), front(style, 2, w, d)];
        Frame { sides, fronts, all, w, d }
    }
    fn side(&self, side: i64) -> &[Zone] { if side == 1 { &self.sides[0] } else if side == 2 { &self.sides[1] } else { &[] } }
    fn front(&self, side: i64) -> &[Seg] { if side == 1 { &self.fronts[0] } else if side == 2 { &self.fronts[1] } else { &[] } }
}

/// Answers why a spot is refused against a parsed frame and the table's ground; none accepts it.
fn refusal(
    id: &str,
    zone: i64,
    owner: i64,
    x: i64,
    z: i64,
    placed: &[(i64, i64, i64)],
    frame: &Frame,
    ground: &Ground,
) -> Option<&'static str> {
    if let Some(why) = ground.blocked_at(x as f64, z as f64) { return Some(why); }
    match rule(id) {
        1 => {
            if !frame.side(zone).iter().any(|q| in_zone(x, z, q)) { return Some("outside the own deployment zone"); }
            let segs = frame.front(zone);
            if segs.is_empty() || segs.iter().map(|&(a, b)| pseg(x as f64, z as f64, a, b)).fold(f64::INFINITY, f64::min) <= 9.0 {
                return Some("not over 9\" behind the own front line");
            }
            if placed.iter().any(|&(px, pz, o)| o == owner && (x - px) * (x - px) + (z - pz) * (z - pz) <= 81) {
                return Some("within 9\" of the own other marker");
            }
            None
        }
        2 => {
            if frame.all.iter().map(|q| zdist(x, z, q)).fold(f64::INFINITY, f64::min) <= 9.0 {
                return Some("not over 9\" from both deployment zones");
            }
            (egap(x, z, frame.w, frame.d) <= 9.0).then_some("not over 9\" from every table edge")
        }
        3 => {
            let on_line = frame.front(zone).iter().any(|&(a, b)| {
                let straight = (a[0] - b[0]).abs() < 1e-9 || (a[1] - b[1]).abs() < 1e-9;
                pseg(x as f64, z as f64, a, b) <= if straight { 1e-6 } else { 0.5 }
            });
            if !on_line { return Some("not on the own front line"); }
            (egap(x, z, frame.w, frame.d) <= 9.0).then_some("not over 9\" from the table edge")
        }
        _ => Some("no printed marker spots for this mission"),
    }
}

/// Answers why a player may not place a marker at this spot for one of the six printed missions.
pub fn mission_spot_refusal(id: &str, side: i64, x: i64, z: i64, placed: &[(i64, i64, i64)], style: &Value,
    ground: &Ground, w: f64, d: f64) -> Option<&'static str> {
    refusal(id, side, side, x, z, placed, &Frame::new(style, w, d), ground)
}

/// Answers every whole-inch spot an automatic marker may use, including the one-inch edge clearance.
fn legal_spots(
    id: &str,
    zone: i64,
    owner: i64,
    placed: &[(i64, i64, i64)],
    frame: &Frame,
    ground: &Ground,
) -> Vec<(i64, i64)> {
    let (wx, wz) = ((frame.w / 2.0).floor() as i64, (frame.d / 2.0).floor() as i64);
    let mut out = Vec::new();
    for x in -wx..=wx { for z in -wz..=wz {
        if egap(x, z, frame.w, frame.d) >= AUTO_EDGE_IN && refusal(id, zone, owner, x, z, placed, frame, ground).is_none() {
            out.push((x, z));
        }
    } }
    out
}

/// Answers the seeded automatic layout for one of the six printed missions.
fn fixed_layout(seed: i64, id: &str, style: &Value, ground: &Ground, w: f64, d: f64, owners: [i64; 2]) -> Layout {
    let mut rng = GodotRng::new(seed);
    let frame = Frame::new(style, w, d);
    let (mut positions, mut placed_by, mut placed_owners, mut log) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    let pick = |spots: &[(i64, i64)], rng: &mut GodotRng| spots[rng.randi_range(0, spots.len() as i64 - 1) as usize];
    let mut count_roll = 0;
    let first_placer;
    match rule(id) {
        1 => {
            count_roll = 4;
            first_placer = first_owner(owners, roll_off(&mut rng));
            let mut made = [0i64, 0i64];
            for i in 0..4 {
                let owner = if i % 2 == 0 { first_placer } else { other_owner(owners, first_placer) };
                let zone = zone_of_owner(owners, owner);
                let placed: Vec<(i64, i64, i64)> =
                    positions.iter().zip(placed_owners.iter()).map(|(&(x, z), &o)| (x, z, o)).collect();
                let spots = legal_spots(id, zone, owner, &placed, &frame, ground);
                made[(zone - 1) as usize] += 1;
                let marker_no = made[(zone - 1) as usize];
                if spots.is_empty() {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {owner} cannot place marker {marker_no} of 2: no legal spot (own zone, > 9\" behind front line, > 9\" from own other, solid ground)"
                    ));
                    continue;
                }
                let p = pick(&spots, &mut rng);
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {owner} places marker {marker_no} of 2 at ({}\", {}\")",
                    p.0, p.1
                ));
                positions.push(p);
                placed_by.push(owner);
                placed_owners.push(owner);
            }
        }
        2 => {
            count_roll = 1;
            first_placer = first_owner(owners, roll_off(&mut rng));
            let centre = refusal(id, 0, 0, 0, 0, &[], &frame, ground).is_none().then_some((0, 0));
            let spot = centre.or_else(|| {
                let spots = legal_spots(id, 0, 0, &[], &frame, ground);
                (!spots.is_empty()).then(|| pick(&spots, &mut rng))
            });
            if let Some(p) = spot {
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {first_placer} places the table-centre marker at ({}\", {}\")",
                    p.0, p.1
                ));
                positions.push(p);
                placed_by.push(first_placer);
                placed_owners.push(first_placer);
            } else {
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {first_placer} cannot place the marker: no legal spot (> 9\" from both zones and every table edge, solid ground)"
                ));
            }
        }
        3 => {
            count_roll = 2;
            first_placer = first_owner(owners, roll_off(&mut rng));
            for i in 0..2 {
                let owner = if i == 0 { first_placer } else { other_owner(owners, first_placer) };
                let zone = zone_of_owner(owners, owner);
                let placed: Vec<(i64, i64, i64)> =
                    positions.iter().zip(placed_owners.iter()).map(|(&(x, z), &o)| (x, z, o)).collect();
                let Some((a, b)) = longest_front(frame.front(zone)) else {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {owner} cannot place the marker: no front line for the zone"
                    ));
                    continue;
                };
                let t = ((a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0);
                let best = legal_spots(id, zone, owner, &placed, &frame, ground).into_iter().min_by(|p, q| {
                    let dist = |v: &(i64, i64)| (v.0 as f64 - t.0).powi(2) + (v.1 as f64 - t.1).powi(2);
                    dist(p).total_cmp(&dist(q)).then(p.cmp(q))
                });
                if let Some(p) = best {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {owner} places the front-line marker at ({}\", {}\")",
                        p.0, p.1
                    ));
                    positions.push(p);
                    placed_by.push(owner);
                    placed_owners.push(owner);
                } else {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {owner} cannot place the marker: no legal spot on the own front line (> 9\" from the table edge, solid ground)"
                    ));
                }
            }
        }
        _ => {
            first_placer = owners[0];
        }
    }
    Layout {
        count_roll,
        first_placer,
        layout_seed: seed,
        edge_margin_in: AUTO_EDGE_IN as i64,
        positions,
        placed_by,
        swept: 0,
        log,
        defender_line: String::new(),
    }
}

/// Answers the printed automatic layout of one of the six missions from epoch 270; none below 270 and
/// for every other mission, so the caller keeps its own path.
pub fn mission_layout(
    seed: i64,
    id: &str,
    style: &Value,
    cells: &Cells,
    board: &Value,
    w: f64,
    d: f64,
    owners: [i64; 2],
    defender: Option<i64>,
    ai_slots: &[i64],
    epoch: u32,
) -> Option<Layout> {
    if !crate::acts::rule_on(epoch, crate::acts::PENDING_EPOCH_MARKER_SPOTS) {
        return None;
    }
    let ground = Ground::new(cells, board, style, w, d);
    if id == "ambush" {
        let forced = defender.filter(|d| owners.contains(d));
        let mut lay = super::generate_solo_owned(seed, &json!("d3+0"), style, cells, w, d, ai_slots, None, forced, owners, epoch);
        ground.adjust_layout(&mut lay, ai_slots);
        return Some(lay);
    }
    if rule(id) == 0 {
        return None;
    }
    Some(fixed_layout(seed, id, style, &ground, w, d, owners))
}
