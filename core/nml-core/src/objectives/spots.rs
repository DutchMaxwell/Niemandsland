//! Mission objective-marker spots. Coordinates are integer table-centred inches; "over 9\"" is strict.
#![allow(clippy::too_many_arguments)]

use std::collections::HashMap;

use serde_json::Value;

use crate::rng::GodotRng;
use crate::terrain::CONTAINER;

use super::{
    generate_solo_for, in_zone, layout, marker_positions, roll_off, spot_refusal, zones_of_list, zones_of_style, Cells,
    Layout, SpotRefusal, Zone, EDGE_MARGIN_IN,
};

/// The battle-log rule name for a mission marker spot.
pub const MISSION_SPOTS_RULE: &str = "Missions: Objective Marker Spots";
/// Ours: an automatic marker keeps one full inch clear of every table edge.
const AUTO_EDGE_IN: f64 = 1.0;

type Seg = ([f64; 2], [f64; 2]);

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

/// Answers the boundary segments of a side's deployment zone that face the table middle.
fn front(style: &Value, side: i64) -> Vec<Seg> {
    let mut out = Vec::new();
    let Some(zones) = style.pointer(&format!("/zones/{side}")).and_then(Value::as_array) else {
        return out;
    };
    for poly in zones {
        let pts: Vec<[f64; 2]> = poly
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|p| p.as_array())
            .filter(|p| p.len() >= 2)
            .map(|p| [p[0].as_f64().unwrap_or(0.0), p[1].as_f64().unwrap_or(0.0)])
            .collect();
        let area: f64 = (0..pts.len())
            .map(|i| {
                let (a, b) = (pts[i], pts[(i + 1) % pts.len()]);
                a[0] * b[1] - b[0] * a[1]
            })
            .sum();
        if pts.len() < 3 || area == 0.0 {
            continue;
        }
        for i in 0..pts.len() {
            let (a, b) = (pts[i], pts[(i + 1) % pts.len()]);
            let (dx, dz, mx, mz) = (b[0] - a[0], b[1] - a[1], (a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0);
            let (nx, nz) = if area > 0.0 { (dz, -dx) } else { (-dz, dx) };
            if nx * mx + nz * mz < 0.0 {
                out.push((a, b));
            }
        }
    }
    out
}

/// Answers the distance from a point to a line segment.
fn pseg(px: f64, pz: f64, a: [f64; 2], b: [f64; 2]) -> f64 {
    let (dx, dz) = (b[0] - a[0], b[1] - a[1]);
    let len2 = dx * dx + dz * dz;
    let t = if len2 == 0.0 {
        0.0
    } else {
        (((px - a[0]) * dx + (pz - a[1]) * dz) / len2).clamp(0.0, 1.0)
    };
    ((px - a[0] - t * dx).powi(2) + (pz - a[1] - t * dz).powi(2)).sqrt()
}

/// Answers the distance from a point to a deployment zone.
fn zdist(x: i64, z: i64, q: &Zone) -> f64 {
    if in_zone(x, z, q) {
        return 0.0;
    }
    match q {
        Zone::Poly(p) => (0..p.len())
            .map(|i| {
                let (a, b) = (p[i], p[(i + 1) % p.len()]);
                pseg(
                    x as f64,
                    z as f64,
                    [a[0] as f64, a[1] as f64],
                    [b[0] as f64, b[1] as f64],
                )
            })
            .fold(f64::INFINITY, f64::min),
        Zone::Disc { c, r } => (((x as f64 - c[0]).powi(2) + (z as f64 - c[1]).powi(2)).sqrt() - r).max(0.0),
    }
}

/// Answers the distance from a point to the nearest table edge.
fn egap(x: i64, z: i64, w: f64, d: f64) -> f64 {
    (w / 2.0 - x as f64)
        .min(w / 2.0 + x as f64)
        .min(d / 2.0 - z as f64)
        .min(d / 2.0 + z as f64)
}

/// Answers the battle-log reason of an old Duel spot refusal.
fn old_reason(r: Option<SpotRefusal>) -> Option<&'static str> {
    r.map(|r| match r {
        SpotRefusal::TooClose { .. } => "within 9\" of another marker",
        SpotRefusal::InZone => "inside a deployment zone",
        SpotRefusal::Impassable => "on impassable ground",
    })
}

/// Answers why a player may not place a marker at this spot for this mission; below epoch 270 this is the Duel gate.
pub fn mission_spot_refusal(
    id: &str,
    side: i64,
    x: i64,
    z: i64,
    placed: &[(i64, i64)],
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    epoch: u32,
) -> Option<&'static str> {
    let zones = zones_of_style(style);
    if !crate::acts::rule_on(epoch, crate::acts::PENDING_EPOCH_MARKER_SPOTS) {
        return old_reason(spot_refusal(x, z, placed, &zones, cells));
    }
    if rule(id) != 0 && cells.type_at_in(x, z) == CONTAINER {
        return Some("on impassable ground");
    }
    match rule(id) {
        1 => {
            let own = zones_of_list(&style["zones"][side.to_string()]);
            if !own.iter().any(|q| in_zone(x, z, q)) {
                return Some("outside the own deployment zone");
            }
            let segs = front(style, side);
            if segs.is_empty()
                || segs
                    .iter()
                    .map(|&(a, b)| pseg(x as f64, z as f64, a, b))
                    .fold(f64::INFINITY, f64::min)
                    <= 9.0
            {
                return Some("not over 9\" behind the own front line");
            }
            let own_other = placed.iter().any(|&(px, pz)| {
                own.iter().any(|q| in_zone(px, pz, q)) && (x - px) * (x - px) + (z - pz) * (z - pz) <= 81
            });
            if own_other {
                return Some("within 9\" of the own other marker");
            }
            None
        }
        2 => {
            if zones.iter().map(|q| zdist(x, z, q)).fold(f64::INFINITY, f64::min) <= 9.0 {
                return Some("not over 9\" from both deployment zones");
            }
            (egap(x, z, w, d) <= 9.0).then_some("not over 9\" from every table edge")
        }
        3 => {
            let on_line = front(style, side).iter().any(|&(a, b)| {
                let straight = (a[0] - b[0]).abs() < 1e-9 || (a[1] - b[1]).abs() < 1e-9;
                pseg(x as f64, z as f64, a, b) <= if straight { 1e-6 } else { 0.5 }
            });
            if !on_line {
                return Some("not on the own front line");
            }
            (egap(x, z, w, d) <= 9.0).then_some("not over 9\" from the table edge")
        }
        _ => old_reason(spot_refusal(x, z, placed, &zones, cells)),
    }
}

/// Answers every whole-inch spot an automatic marker may use, including the one-inch edge clearance.
fn legal_spots(
    id: &str,
    side: i64,
    placed: &[(i64, i64)],
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    epoch: u32,
) -> Vec<(i64, i64)> {
    let (wx, wz) = ((w / 2.0).floor() as i64, (d / 2.0).floor() as i64);
    let mut out = Vec::new();
    for x in -wx..=wx {
        for z in -wz..=wz {
            if egap(x, z, w, d) < AUTO_EDGE_IN {
                continue;
            }
            if mission_spot_refusal(id, side, x, z, placed, style, cells, w, d, epoch).is_none() {
                out.push((x, z));
            }
        }
    }
    out
}

/// Answers the seeded automatic layout for one of the six bounded missions.
fn fixed_layout(seed: i64, id: &str, style: &Value, cells: &Cells, w: f64, d: f64, epoch: u32) -> Layout {
    let mut rng = GodotRng::new(seed);
    let (mut positions, mut placed_by, mut log) = (Vec::new(), Vec::new(), Vec::new());
    let (mut count_roll, mut first_placer) = (0, 1);
    let pick = |spots: &[(i64, i64)], rng: &mut GodotRng| spots[rng.randi_range(0, spots.len() as i64 - 1) as usize];
    match rule(id) {
        1 => {
            count_roll = 4;
            for (i, side) in [1i64, 1, 2, 2].into_iter().enumerate() {
                let spots = legal_spots(id, side, &positions, style, cells, w, d, epoch);
                if spots.is_empty() {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {side} cannot place marker {} of 2: no legal spot (own zone, > 9\" behind front line, > 9\" from own other, solid ground)",
                        i % 2 + 1
                    ));
                    continue;
                }
                let p = pick(&spots, &mut rng);
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {side} places marker {} of 2 at ({}\", {}\")",
                    i % 2 + 1,
                    p.0,
                    p.1
                ));
                positions.push(p);
                placed_by.push(side);
            }
            first_placer = placed_by.first().copied().unwrap_or(1);
        }
        2 => {
            count_roll = 1;
            first_placer = roll_off(&mut rng);
            let mut spot = mission_spot_refusal(id, 0, 0, 0, &positions, style, cells, w, d, epoch)
                .is_none()
                .then_some((0, 0));
            if spot.is_none() {
                let spots = legal_spots(id, 0, &positions, style, cells, w, d, epoch);
                spot = (!spots.is_empty()).then(|| pick(&spots, &mut rng));
            }
            if let Some(p) = spot {
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {first_placer} places the table-centre marker at ({}\", {}\")",
                    p.0, p.1
                ));
                positions.push(p);
                placed_by.push(first_placer);
            } else {
                log.push(format!(
                    "{MISSION_SPOTS_RULE}: player {first_placer} cannot place the marker: no legal spot (> 9\" from both zones and every table edge, solid ground)"
                ));
            }
        }
        3 => {
            count_roll = 2;
            for side in [1i64, 2] {
                let segs = front(style, side);
                if segs.is_empty() {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {side} cannot place the marker: no front line for the zone"
                    ));
                    continue;
                }
                let len2 = |s: &Seg| (s.1[0] - s.0[0]).powi(2) + (s.1[1] - s.0[1]).powi(2);
                let (a, b) = *segs.iter().max_by(|x, y| len2(x).total_cmp(&len2(y))).unwrap();
                let t = ((a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0);
                let best = legal_spots(id, side, &positions, style, cells, w, d, epoch)
                    .into_iter()
                    .min_by(|p, q| {
                        let dist = |v: &(i64, i64)| (v.0 as f64 - t.0).powi(2) + (v.1 as f64 - t.1).powi(2);
                        dist(p).total_cmp(&dist(q)).then(p.cmp(q))
                    });
                if let Some(p) = best {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {side} places the front-line marker at ({}\", {}\")",
                        p.0, p.1
                    ));
                    positions.push(p);
                    placed_by.push(side);
                } else {
                    log.push(format!(
                        "{MISSION_SPOTS_RULE}: player {side} cannot place the marker: no legal spot on the own front line (> 9\" from the table edge, solid ground)"
                    ));
                }
            }
            first_placer = placed_by.first().copied().unwrap_or(1);
        }
        _ => {}
    }
    Layout {
        count_roll,
        first_placer,
        layout_seed: seed,
        edge_margin_in: EDGE_MARGIN_IN,
        positions,
        placed_by,
        swept: 0,
        log,
    }
}

/// Answers the legacy fixed layout used below epoch 270.
fn old_fixed(seed: i64, mission: &Value, style: &Value, w: f64, d: f64) -> Layout {
    let mk = mission.get("markers").cloned().unwrap_or(Value::Null);
    let placement = mk.get("placement").and_then(Value::as_str).unwrap_or("alternate");
    let edge_in = mk.get("edge_in").and_then(Value::as_f64).unwrap_or(12.0);
    let positions: Vec<(i64, i64)> = marker_positions(placement, edge_in, style, w, d)
        .into_iter()
        .map(|(x, z)| (x.round() as i64, z.round() as i64))
        .collect();
    let n = positions.len();
    Layout {
        count_roll: n as i64,
        first_placer: 1,
        layout_seed: seed,
        edge_margin_in: EDGE_MARGIN_IN,
        positions,
        placed_by: (0..n).map(|i| i as i64 % 2 + 1).collect(),
        swept: 0,
        log: Vec::new(),
    }
}

/// Answers the legacy alternate layout used below epoch 270.
fn old_alternate(
    seed: i64,
    mission: &Value,
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    ai: &[i64],
    defender: Option<i64>,
    epoch: u32,
) -> Layout {
    let mk = mission.get("markers").cloned().unwrap_or(Value::Null);
    let count = mk.get("count").cloned().unwrap_or(Value::String("d3+2".into()));
    let single = if mk.get("placer").and_then(Value::as_str) == Some("defender") {
        defender
    } else {
        None
    };
    generate_solo_for(seed, &count, style, cells, w, d, ai, single, epoch)
}

/// Answers the seeded automatic mission layout and keeps every old layout bit-identical below epoch 270.
pub fn mission_layout(
    seed: i64,
    id: &str,
    mission: &Value,
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    ai: &[i64],
    defender: Option<i64>,
    epoch: u32,
) -> Layout {
    let placement = mission
        .pointer("/markers/placement")
        .and_then(Value::as_str)
        .unwrap_or("alternate");
    let legacy = |mission: &Value, epoch: u32| {
        if placement == "alternate" {
            old_alternate(seed, mission, style, cells, w, d, ai, defender, epoch)
        } else {
            old_fixed(seed, mission, style, w, d)
        }
    };
    if !crate::acts::rule_on(epoch, crate::acts::PENDING_EPOCH_MARKER_SPOTS) {
        return legacy(mission, epoch);
    }
    if rule(id) != 0 {
        return fixed_layout(seed, id, style, cells, w, d, epoch);
    }
    if id == "ambush" {
        if let Some(def) = defender {
            let mk = mission.get("markers").cloned().unwrap_or(Value::Null);
            let count = mk.get("count").cloned().unwrap_or(Value::String("d3+2".into()));
            let zones = zones_of_style(style);
            let mut ai_cells = HashMap::new();
            if crate::acts::rule_on(epoch, crate::acts::EPOCH_187_SOLO_OBJECTIVE_SQUARES) {
                for &slot in ai {
                    if let Some(c) = super::solo_square_centres(&zones, w, d, super::solo_side_of(style, slot)) {
                        ai_cells.insert(slot, c);
                    }
                }
            }
            let mut lay = layout(seed, &count, &zones, cells, w, d, &ai_cells, None, Some(def));
            lay.log
                .insert(0, format!("{MISSION_SPOTS_RULE}: player {def} (defender) places first"));
            return lay;
        }
    }
    legacy(mission, epoch)
}
