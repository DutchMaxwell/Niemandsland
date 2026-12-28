//! AoF: Regiments Advanced Rules 3.6.1, Ambush: "may be deployed within 1" of any table edge, over 9" away from enemy
//! units", where AoF 3.6.1 keeps "anywhere over 9" away". From `PENDING_EPOCH_AOFR_AMBUSH_EDGE` an aofr ambusher keeps
//! its 9" enemy ring and lands within the 1" edge band, measured from the closest point of its closest base as every
//! distance is (ADV p.5); one epoch below, in AoF, in GF and for a mission reserve, the old arrival stays.
use crate::acts::{PENDING_EPOCH_AOFR_AMBUSH_EDGE as NEW, PENDING_EPOCH_AOFR_INFILTRATE_EDGE as INFILTRATE};
use crate::deployment::{
    arrival_edge_breach, arrival_rings, arrive_one_plan_for_facts, edge_band_zone, may_arrive, ArrivalEnemy,
    ArrivalFacts, ArrivalZone, HeldReserve, JudgedBase, MissionArrival, Rect,
};
use crate::rules::Registries;
use crate::state::Profile;
use crate::IN2M;

const OLD: u32 = NEW - 1;
/// A 25 mm base (metres).
const BASE_R: f64 = 0.0125;
/// The 6'x4' table, centred on the origin (metres).
const HALF: (f64, f64) = (36.0 * IN2M, 24.0 * IN2M);

fn ambusher(system: &str, rules: &[&str], models: usize) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": vec![1; models], "model_count": models, "weapons": [], "game_system": system,
        "faction_folder": "dwarves", "special_rules": rules, "item_grants": []}))
    .unwrap()
}

fn rings_in(system: &str, rules: &[&str], epoch: u32) -> (f64, f64) {
    let reg = &mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let r = arrival_rings(reg, &ambusher(system, rules, 5), epoch);
    ((r.ring_m / IN2M * 1e6).round() / 1e6, (r.edge_band_m / IN2M * 1e6).round() / 1e6)
}

/// The landing of an aofr ambusher at `epoch`: its model positions (empty for a regiment), spot and search radius.
fn landing(system: &str, rules: &[&str], epoch: u32, mission: bool, regiment: bool, models: usize)
    -> (Vec<(f64, f64)>, (f64, f64), f64)
{
    let reg = &mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let r = arrival_rings(reg, &ambusher(system, rules, models), epoch);
    let ma = MissionArrival { zones: vec![], min_from_enemy_in: 3.0, min_from_marker_in: 0.0 };
    let facts = ArrivalFacts { mission_reserve: mission, mission_arrival: mission.then_some(&ma), own_ring_m: r.ring_m,
        own_edge_band_m: r.edge_band_m, special_rules: Some(&[]), ..Default::default() };
    let zone = ArrivalZone::Rect(Rect::new(-HALF.0, -HALF.1, 2.0 * HALF.0, 2.0 * HALF.1));
    let enemy = [ArrivalEnemy { pos: (0.0, -20.0 * IN2M), min_dist_m: 0.0, pad_m: BASE_R }];
    let board = crate::terrain::Terrain::absent();
    let plan = arrive_one_plan_for_facts(&zone, None, &[(0.0, 0.0)], &mut vec![], &enemy, &[], &facts, &board, models,
        BASE_R, regiment, system, epoch).expect("an empty table has room")
        .clone();
    (plan.positions, plan.spot, plan.radius)
}

/// Inches from the base's closest point to its nearest table edge.
fn edge_in(p: (f64, f64)) -> f64 {
    ((HALF.0 - p.0.abs()).min(HALF.1 - p.1.abs()) - BASE_R) / IN2M
}

/// Inches from the unit's closest base to its nearest table edge: <= 1 means the unit stands in the 1" band.
fn unit_edge_in(models: &[(f64, f64)]) -> f64 {
    models.iter().map(|&p| edge_in(p)).fold(f64::INFINITY, f64::min)
}

/// Inches between the base edges of the model at `p` and the enemy model.
fn enemy_gap_in(p: (f64, f64)) -> f64 {
    ((p.0.powi(2) + (p.1 + 20.0 * IN2M).powi(2)).sqrt() - 2.0 * BASE_R) / IN2M
}

#[test]
fn an_aofr_ambusher_gets_a_one_inch_edge_band_from_the_epoch() {
    assert_eq!(rings_in("aofr", &["Ambush"], NEW), (9.0, 1.0), "aofr at {NEW}");
    assert_eq!(rings_in("aofr", &["Rapid Ambush"], NEW), (9.0, 1.0), "Rapid Ambush counts as Ambush");
    assert_eq!(rings_in("aofr", &["Ambush"], OLD), (9.0, 0.0), "aofr at {OLD}");
    assert_eq!(rings_in("aof", &["Ambush"], NEW), (9.0, 0.0), "aof at {NEW}");
    assert_eq!(rings_in("gf", &["Ambush"], NEW), (9.0, 0.0), "gf at {NEW}");
    assert_eq!(rings_in("aofr", &["Scout"], NEW), (9.0, 0.0), "not an Ambush reserve");
    // Infiltrate carries its own 6" band from its own later epoch; the Ambush band does not shorten it or arrive early.
    assert_eq!(rings_in("aofr", &["Infiltrate"], NEW), (3.0, 0.0), "aofr Infiltrate at {NEW}");
    assert_eq!(rings_in("aofr", &["Infiltrate"], INFILTRATE), (9.0, 6.0), "aofr Infiltrate at {INFILTRATE}");
}

/// AoF: Regiments Advanced Rules 3.6.1 Ambush: the unit lands within 1" of a table edge and every model over 9" from
/// the enemy; below the epoch, in AoF and for a mission reserve, the old arrival lands on the objective.
#[test]
fn an_aofr_ambusher_lands_within_one_inch_of_an_edge_from_the_epoch() {
    let (models, _spot, _) = landing("aofr", &["Ambush"], NEW, false, false, 5);
    assert!(unit_edge_in(&models) <= 1.0 + 1e-6, "aofr at {NEW}: {models:?}");
    assert!(models.iter().all(|&p| edge_in(p) >= -1e-9), "aofr at {NEW}: a model hangs off the table: {models:?}");
    assert!(models.iter().all(|&p| enemy_gap_in(p) > 9.0), "aofr at {NEW}: {models:?}");

    let (models, _, _) = landing("aofr", &["Ambush"], OLD, false, false, 5);
    assert!(unit_edge_in(&models) > 1.0, "aofr at {OLD}: {models:?}");
    let (models, _, _) = landing("aof", &["Ambush"], NEW, false, false, 5);
    assert!(unit_edge_in(&models) > 1.0, "aof at {NEW}: {models:?}");
    let (models, _, _) = landing("aofr", &["Ambush"], NEW, true, false, 5);
    assert!(unit_edge_in(&models) > 1.0, "mission reserve at {NEW}: {models:?}");
    let (models, _, _) = landing("aofr", &["Infiltrate"], NEW, false, false, 5);
    assert!(unit_edge_in(&models) > 1.0, "aofr Infiltrate at {NEW}: {models:?}");
}

/// The arrival search uses the same 1" rectangle for a regiment: the block's search radius stands on the table with
/// its closest point inside the band, not at the old centre objective.
#[test]
fn an_aofr_regiment_ambusher_searches_the_one_inch_edge_band() {
    let table = ArrivalZone::Rect(Rect::new(-HALF.0, -HALF.1, 2.0 * HALF.0, 2.0 * HALF.1));
    let (_, spot, radius) = landing("aofr", &["Ambush"], NEW, false, true, 20);
    assert!(edge_band_zone(&table, 1.0 * IN2M).admits(spot, radius, &[], BASE_R), "{spot:?} r {radius}");
    let (_, spot_old, radius_old) = landing("aofr", &["Ambush"], OLD, false, true, 20);
    assert!(!edge_band_zone(&table, 1.0 * IN2M).admits(spot_old, radius_old, &[], BASE_R), "{spot_old:?}");
}

fn rect_base(x_in: f64, z_in: f64) -> JudgedBase {
    JudgedBase {
        pos: (x_in * IN2M, z_in * IN2M), radius: ((0.025f64).powi(2) + (0.0125f64).powi(2)).sqrt(), oval: false,
        semi_x: 0.025, semi_z: 0.0125, yaw: 0.0, square: true,
    }
}

/// AoF: Regiments Advanced Rules 3.6.1 Ambush "within 1\" of any table edge": the closest base is measured by its true
/// edge, not its circumscribing radius: a 25x50 mm base flush with the edge does not breach, one 1.5" away does.
#[test]
fn the_human_edge_band_breach_measures_the_base_edge() {
    let short_in = 0.0125 / IN2M;
    let flush = rect_base(0.0, -24.0 + short_in);
    assert_eq!(arrival_edge_breach(&[flush], 72.0, 48.0, 1.0), None);
    let away = rect_base(0.0, -24.0 + short_in + 1.5);
    let b = arrival_edge_breach(&[away], 72.0, 48.0, 1.0).expect("1.5 in from the edge breaks the 1 in band");
    assert!((b.gap_in - 1.5).abs() < 1e-6, "gap {}", b.gap_in);
    assert_eq!(b.band_in, 1.0);
    let off = rect_base(0.0, -24.0 + short_in - 0.2);
    let b = arrival_edge_breach(&[off], 72.0, 48.0, 1.0).expect("a base hanging off the table breaks the band");
    assert!((b.gap_in + 0.2).abs() < 1e-6, "gap {}", b.gap_in);
    assert_eq!(arrival_edge_breach(&[away], 72.0, 48.0, 0.0), None);
    assert_eq!(arrival_edge_breach(&[away], 72.0, 48.0, f64::INFINITY), None);
}

/// GF/AoF Core Rules 3.6.1 p.2 Ambush: the core allows arrival only at round start after round one.
#[test]
fn an_ambusher_still_waits_for_round_two() {
    assert!(!may_arrive(&HeldReserve::default(), 1));
    assert!(may_arrive(&HeldReserve::default(), 2));
}

#[test]
fn nearest_file_controls_both_arrival_bands_after_a_turn() {
    for (rule, epoch, band) in [("Ambush", NEW, 1.0), ("Infiltrate", INFILTRATE, 6.0)] {
        assert_eq!(rings_in("aofr", &[rule], epoch).1, band);
        let breach = |bases: &[JudgedBase]| arrival_edge_breach(bases, 72.0, 48.0, band);
        for (yaw, extent) in [(0.0, 0.0125), (std::f32::consts::FRAC_PI_2, 0.025)] {
            let mut near = rect_base(0.0, 24.0 - band - extent / IN2M);
            near.yaw = yaw;
            let mut far = near;
            far.pos.1 -= 2.0 * extent;
            assert!(breach(&[far, near]).is_none(), "{rule} at {yaw}");
            near.pos.1 -= 0.05 * IN2M;
            let miss = breach(&[near, far]).expect("the nearest file is outside the band");
            assert!((miss.gap_in - band - 0.05).abs() < 1e-5, "{rule} at {yaw}");
            assert_eq!(miss.band_in, band);
        }
    }
}
