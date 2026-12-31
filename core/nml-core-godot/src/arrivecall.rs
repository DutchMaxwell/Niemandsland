//! Marshalling for `NmlCore.arrive_one` and `NmlCore.deploy_zone_contains`: converts the live
//! table's arrival query into `nml_core::deployment::arrive_one_plan` inputs and returns the chosen
//! centre, per-model landing positions, footprint radius, and beacon index.
use crate::{mvcall, plain};
use godot::prelude::*;
use nml_core::acts::{rule_on, CURRENT_RULES_EPOCH, PENDING_EPOCH_AOFR_BLOCK_DEPLOY};
use nml_core::deployment::{
    arrive_one_plan_for_facts, deploy_footprint_radius, zones_contain, ArrivalBeacon, ArrivalEnemy,
    ArrivalFacts, ArrivalZone, MissionArrival, Occupied, Rect, AMBUSH_BEACON_RADIUS_IN,
    PROBE_RADIUS_M,
};
use nml_core::objectives::zones_of_list;
use nml_core::regiment_arrival::{arriving_block, Base, BlockArrival};
use nml_core::terrain::Terrain;

fn dnum(d: &VarDictionary, k: &str, def: f64) -> f64 { d.get(k).map_or(def, |v| plain::num(&v)) }
fn dint(d: &VarDictionary, k: &str, def: i64) -> i64 { d.get(k).map_or(def, |v| plain::int(&v)) }
fn darr(d: &VarDictionary, k: &str) -> VarArray { d.get(k).map_or_else(VarArray::new, |v| plain::any_array(&v)) }

fn point2(v: &Variant) -> Option<(f64, f64)> {
    if let Ok(p) = v.try_to::<Vector2>() { return Some((f64::from(p.x), f64::from(p.y))); }
    let a = plain::any_array(v);
    (a.len() >= 2).then(|| (plain::num(&a.at(0)), plain::num(&a.at(1))))
}

fn rect_of(v: &Variant) -> Result<Rect, String> {
    if let Ok(r) = v.try_to::<Rect2>() {
        return Ok(Rect::new(f64::from(r.position.x), f64::from(r.position.y), f64::from(r.size.x), f64::from(r.size.y)));
    }
    let a = plain::any_array(v);
    if a.len() >= 4 {
        return Ok(Rect::new(plain::num(&a.at(0)), plain::num(&a.at(1)), plain::num(&a.at(2)), plain::num(&a.at(3))));
    }
    Err("zone must be a Rect2 or [x, y, w, h]".to_string())
}

fn zone_of(q: &VarDictionary) -> Result<ArrivalZone, String> {
    let rect = rect_of(&q.get("zone").ok_or_else(|| "missing zone".to_string())?)?;
    match q.get("zone_kind").map(|v| plain::text(&v)).unwrap_or_default().as_str() {
        "" | "rect" => Ok(ArrivalZone::Rect(rect)),
        "edge_strip" => Ok(ArrivalZone::EdgeStrip { table: rect, band_m: dnum(q, "band_m", 0.0) }),
        "circle" => Ok(ArrivalZone::Circle {
            center: q.get("center").and_then(|v| point2(&v)).ok_or_else(|| "circle zone requires center".to_string())?,
            radius_m: dnum(q, "radius_m", 0.0), table: rect,
        }),
        other => Err(format!("unknown zone_kind {other:?}")),
    }
}

fn terrain_from_query(q: &VarDictionary) -> Result<Terrain, String> {
    let Some(v) = q.get("terrain").filter(|v| v.get_type() != VariantType::NIL) else { return Ok(Terrain::absent()); };
    let d = v.try_to::<VarDictionary>().map_err(|_| "terrain must be a Dictionary or null".to_string())?;
    let mut t = Terrain::build(&plain::terrain_of(&d));
    t.block_containers(PROBE_RADIUS_M);
    Ok(t)
}

fn mission_arrival_of(q: &VarDictionary) -> Option<MissionArrival> {
    let d = q.get("mission_arrival").and_then(|v| v.try_to::<VarDictionary>().ok())?;
    if d.is_empty() {
        return None;
    }
    let zones = d
        .get("zones")
        .filter(|v| v.get_type() != VariantType::NIL)
        .map(|v| zones_of_list(&mvcall::flat(&v)))
        .unwrap_or_default();
    Some(MissionArrival {
        zones,
        min_from_enemy_in: dnum(&d, "min_from_enemy_in", 0.0),
        min_from_marker_in: dnum(&d, "min_from_marker_in", 0.0),
    })
}

fn special_rules_of(q: &VarDictionary) -> Option<Vec<String>> {
    let v = q.get("special_rules").filter(|v| v.get_type() != VariantType::NIL)?;
    Some(
        plain::any_array(&v)
            .iter_shared()
            .map(|e| {
                e.try_to::<VarDictionary>()
                    .ok()
                    .and_then(|d| d.get("name").map(|n| plain::text(&n)))
                    .unwrap_or_else(|| plain::text(&e))
            })
            .collect(),
    )
}

fn own_ring_m_of(q: &VarDictionary) -> f64 {
    if let Some(rings) = q.get("arrival_rings").and_then(|v| v.try_to::<VarDictionary>().ok()) {
        return dnum(&rings, "ring_m", 0.0);
    }
    dnum(q, "own_ring_m", 0.0)
}

/// The ranked block a query names (`models` = base rows as `deploy_place` reads them, the tray's own first; `block` = its
/// living `hosts` and `frontage`), from `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`; `None` = searched and placed as before.
fn block_of(q: &VarDictionary, rules_epoch: u32) -> Option<Vec<Base>> {
    let b = q.get("block").and_then(|v| v.try_to::<VarDictionary>().ok()).filter(|_| rule_on(rules_epoch, PENDING_EPOCH_AOFR_BLOCK_DEPLOY))?;
    let size = |row: Variant| [1, 2].map(|i| plain::num(&plain::any_array(&row).at(i)) / 1000.0);
    let bases: Vec<[f64; 2]> = darr(q, "models").iter_shared().map(size).collect();
    let hosts = usize::try_from(dint(&b, "hosts", 0)).ok().filter(|n| (1..=bases.len()).contains(n))?;
    Some(arriving_block(bases[0], hosts, &bases[hosts..], usize::try_from(dint(&b, "frontage", 1)).unwrap_or(1)))
}

/// A regiment that arrives as one block (`block_of`) also gets `"yaw"`: the tray stands at `spot` turned to it, and `radius` says
/// nothing: each of `positions` is one base of its own size.
pub fn arrive_one(q: &VarDictionary) -> Result<VarDictionary, String> {
    let zone = zone_of(q)?;
    let shape = q.get("shape").filter(|v| v.get_type() != VariantType::NIL).map(|v| zones_of_list(&mvcall::flat(&v))).filter(|z| !z.is_empty());
    let objectives: Vec<(f64, f64)> = darr(q, "objectives").iter_shared().filter_map(|v| point2(&v)).collect();
    let mut occupied: Vec<Occupied> = darr(q, "occupied").iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok())
        .filter_map(|d| Some(Occupied { pos: point2(&d.get("pos")?)?, radius: dnum(&d, "radius", 0.0) })).collect();
    let enemies: Vec<ArrivalEnemy> = darr(q, "enemies").iter_shared().filter_map(|v| {
        if let Ok(d) = v.try_to::<VarDictionary>() {
            Some(ArrivalEnemy { pos: point2(&d.get("pos")?)?, min_dist_m: dnum(&d, "min_dist_m", 0.0), pad_m: dnum(&d, "pad_m", 0.0) })
        } else {
            Some(ArrivalEnemy { pos: point2(&v)?, min_dist_m: 0.0, pad_m: 0.0 })
        }
    }).collect();
    let def_beacon_m = AMBUSH_BEACON_RADIUS_IN * nml_core::IN2M;
    let beacons: Vec<ArrivalBeacon> = darr(q, "beacons").iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok())
        .filter_map(|d| Some(ArrivalBeacon { pos: point2(&d.get("pos")?)?, radius_m: dnum(&d, "radius_m", def_beacon_m) })).collect();
    let board = terrain_from_query(q)?;
    let mission_reserve = q.get("mission_reserve").is_some_and(|v| plain::flag(&v));
    let mission_arrival = mission_arrival_of(q);
    let special_rules = special_rules_of(q);
    let facts = ArrivalFacts {
        mission_reserve,
        mission_arrival: mission_arrival.as_ref(),
        own_ring_m: own_ring_m_of(q),
        own_edge_band_m: q.get("arrival_rings").and_then(|v| v.try_to::<VarDictionary>().ok()).map_or(0.0, |r| dnum(&r, "edge_band_m", 0.0)),
        min_from_marker_m: dnum(q, "min_from_marker_m", 0.0),
        special_rules: special_rules.as_deref(),
        flying: q.get("flying").is_some_and(|v| plain::flag(&v)),
    };
    let model_count = usize::try_from(dint(q, "model_count", 0)).unwrap_or(0);
    let base_r = dnum(q, "base_r", 0.0);
    let regiment = q.get("regiment").is_some_and(|v| plain::flag(&v));
    let system = q.get("system").map(|v| plain::text(&v)).unwrap_or_default();
    let rules_epoch = u32::try_from(dint(q, "rules_epoch", i64::from(CURRENT_RULES_EPOCH))).unwrap_or(CURRENT_RULES_EPOCH);

    let mut out = VarDictionary::new();
    let plan = match block_of(q, rules_epoch) {
        Some(block) => BlockArrival { zone: &zone, shape: shape.as_deref(), objectives: &objectives, occupied: &occupied, enemies: &enemies,
            beacons: &beacons, facts: &facts, board: &board }.plan(&block),
        None => arrive_one_plan_for_facts(&zone, shape.as_deref(), &objectives, &mut occupied, &enemies, &beacons, &facts,
            &board, model_count, base_r, regiment, &system, rules_epoch),
    };
    match plan {
        Some(plan) => {
            if let Some(yaw) = plan.yaw { out.set("yaw", yaw); }
            out.set("placed", true);
            out.set("spot", Vector2::new(plan.spot.0 as f32, plan.spot.1 as f32));
            let positions: PackedVector2Array = plan.positions.iter().map(|&(x, z)| Vector2::new(x as f32, z as f32)).collect();
            out.set("positions", &positions);
            out.set("radius", plan.radius);
            out.set("beacon_index", plan.beacon_index.map_or(-1_i64, |i| i as i64));
        }
        None => {
            out.set("placed", false);
            out.set("spot", Vector2::new(f32::INFINITY, f32::INFINITY));
            out.set("positions", &PackedVector2Array::new());
            out.set("radius", deploy_footprint_radius(model_count, base_r));
            out.set("beacon_index", -1_i64);
        }
    }
    Ok(out)
}

/// Whether a base of radius `base_r_m` at world-metre `point_m` stands inside a JSON list of catalog zone elements
/// (`deployment::zone_admits_base`, the deploy placer's own test at `rules_epoch`).
pub fn zone_admits_base(zones_json: &str, point_m: Vector2, base_r_m: f64, rules_epoch: i64) -> bool {
    let val: serde_json::Value = serde_json::from_str(zones_json).unwrap_or_default();
    let epoch = u32::try_from(rules_epoch.max(0)).unwrap_or(u32::MAX);
    nml_core::deployment::zone_admits_base(&zones_of_list(&val), (f64::from(point_m.x), f64::from(point_m.y)), base_r_m, epoch)
}

pub fn zone_contains(zones_json: &str, point_m: Vector2) -> bool {
    let val: serde_json::Value = serde_json::from_str(zones_json).unwrap_or_default();
    zones_contain(&zones_of_list(&val), (f64::from(point_m.x), f64::from(point_m.y)))
}

/// `PlacementGhost.validate` through the core (`deployment::ghost_legal`): `zone` + `zone_kind` (+ `band_m` / `center`,
/// `radius_m`) as for `arrive_one`, `bases` = [[x, z, r]], `blockers` = [[x, z, r]], `bounds` = [x, y, w, h].
pub fn ghost_legal(q: &VarDictionary) -> Result<bool, String> {
    let zone = zone_of(q)?;
    let bounds = rect_of(&q.get("bounds").ok_or_else(|| "missing bounds".to_string())?)?;
    let triples = |key: &str| -> Result<Vec<(f64, f64, f64)>, String> {
        darr(q, key)
            .iter_shared()
            .map(|v| {
                let a = v.try_to::<VarArray>().map_err(|_| format!("{key} rows must be [x, z, r]"))?;
                if a.len() != 3 {
                    return Err(format!("{key} rows must be [x, z, r]"));
                }
                Ok((plain::num(&a.at(0)), plain::num(&a.at(1)), plain::num(&a.at(2))))
            })
            .collect()
    };
    let bases = triples("bases")?;
    if bases.is_empty() {
        return Err("no bases to judge".to_string());
    }
    let blockers: Vec<Occupied> = triples("blockers")?.into_iter().map(|(x, z, r)| Occupied { pos: (x, z), radius: r }).collect();
    Ok(nml_core::deployment::ghost_legal(&zone, &bases, &blockers, &bounds))
}
