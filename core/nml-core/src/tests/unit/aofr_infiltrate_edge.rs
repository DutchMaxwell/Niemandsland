//! `PENDING_EPOCH_AOFR_INFILTRATE_EDGE` (AoF: Regiments army books 3.6.1): Infiltrate "counts as having Ambush, and may be
//! deployed within 6" of any table edge, over 9" away from enemy units", where AoF 3.6.1 keeps "Counts as having Ambush,
//! but may be deployed anywhere over 3" away from enemy unit". From the epoch an aofr infiltrator keeps 9" from enemies
//! and lands within 6" of a table edge, measured like every distance from the closest point of its closest base
//! (ADV p.5; openspec aofr-361 L15 / RG-14), so a block deeper than the band still arrives. One epoch below, and in AoF at the epoch, it lands anywhere over 3".
use crate::acts::PENDING_EPOCH_AOFR_INFILTRATE_EDGE as NEW;
use crate::deployment::{arrival_rings, arrive_one_plan_for_facts, edge_band_zone, ArrivalEnemy, ArrivalFacts, ArrivalZone, MissionArrival, Rect};
use crate::rules::Registries;
use crate::state::Profile;
use crate::IN2M;

const OLD: u32 = NEW - 1;
/// A 25 mm base (metres).
const BASE_R: f64 = 0.0125;
/// The 6'x4' table, centred on the origin (metres).
const HALF: (f64, f64) = (36.0 * IN2M, 24.0 * IN2M);

fn infiltrator(system: &str) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 5, "weapons": [], "game_system": system, "faction_folder": "dwarves",
        "special_rules": ["Infiltrate"], "item_grants": []}))
    .unwrap()
}

fn rings_in(system: &str, epoch: u32) -> (f64, f64) {
    let reg = &mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let r = arrival_rings(reg, &infiltrator(system), epoch);
    ((r.ring_m / IN2M * 1e6).round() / 1e6, (r.edge_band_m / IN2M * 1e6).round() / 1e6)
}

/// The five model centres of an infiltrator of `system` arriving at `epoch` on the empty table with the only objective
/// at the centre and one enemy model 20" below it; `mission` makes it a mission reserve with a 3" enemy distance.
fn landing(system: &str, epoch: u32, mission: bool) -> Vec<(f64, f64)> {
    let reg = &mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let r = arrival_rings(reg, &infiltrator(system), epoch);
    let ma = MissionArrival { zones: vec![], min_from_enemy_in: 3.0, min_from_marker_in: 0.0 };
    let facts = ArrivalFacts { mission_reserve: mission, mission_arrival: mission.then_some(&ma), own_ring_m: r.ring_m,
        own_edge_band_m: r.edge_band_m, special_rules: Some(&[]), ..Default::default() };
    let zone = ArrivalZone::Rect(Rect::new(-HALF.0, -HALF.1, 2.0 * HALF.0, 2.0 * HALF.1));
    let enemy = [ArrivalEnemy { pos: (0.0, -20.0 * IN2M), min_dist_m: 0.0, pad_m: BASE_R }];
    let board = crate::terrain::Terrain::absent();
    arrive_one_plan_for_facts(&zone, None, &[(0.0, 0.0)], &mut vec![], &enemy, &[], &facts, &board, 5, BASE_R, false, system, epoch)
        .expect("an empty table has room")
        .positions
}

/// Inches from the base's closest point to its nearest table edge.
fn edge_in(p: (f64, f64)) -> f64 {
    ((HALF.0 - p.0.abs()).min(HALF.1 - p.1.abs()) - BASE_R) / IN2M
}

/// Inches from the unit's closest base to its nearest table edge: <= 6 means the unit stands within the 6" band.
fn unit_edge_in(models: &[(f64, f64)]) -> f64 {
    models.iter().map(|&p| edge_in(p)).fold(f64::INFINITY, f64::min)
}

/// Inches between the base edges of the model at `p` and the enemy model.
fn enemy_gap_in(p: (f64, f64)) -> f64 {
    ((p.0.powi(2) + (p.1 + 20.0 * IN2M).powi(2)).sqrt() - 2.0 * BASE_R) / IN2M
}

#[test]
fn an_aofr_infiltrator_keeps_nine_inches_and_a_six_inch_edge_band_from_the_epoch() {
    assert_eq!(rings_in("aofr", NEW), (9.0, 6.0), "aofr at {NEW}");
    assert_eq!(rings_in("aofr", OLD), (3.0, 0.0), "aofr at {OLD}");
    assert_eq!(rings_in("aof", NEW), (3.0, 0.0), "aof at {NEW}");
}

/// AoFR army books 3.6.1, Infiltrate: the unit lands within 6" of a table edge and every model over 9" from the enemy.
#[test]
fn an_aofr_infiltrator_lands_within_six_inches_of_an_edge_from_the_epoch() {
    let got = landing("aofr", NEW, false);
    assert!(unit_edge_in(&got) <= 6.0 + 1e-6, "aofr at {NEW}: {got:?}");
    assert!(got.iter().all(|&p| edge_in(p) >= -1e-9), "aofr at {NEW}: a model hangs off the table: {got:?}");
    assert!(got.iter().all(|&p| enemy_gap_in(p) > 9.0), "aofr at {NEW}: {got:?}");
}

/// Below the epoch, in AoF, and for a mission reserve (the mission's zone and distances rule its arrival), the old
/// arrival stays: the infiltrator lands on the central objective, far from every edge.
#[test]
fn the_old_arrival_lands_on_the_objective_below_the_epoch_in_aof_and_for_a_mission_reserve() {
    for (system, epoch, mission) in [("aofr", OLD, false), ("aof", NEW, false), ("aofr", NEW, true)] {
        let got = landing(system, epoch, mission);
        assert!(unit_edge_in(&got) > 6.0, "{system} at {epoch} (mission {mission}): {got:?}");
    }
}

/// The five-file block `ranks` deep of bases of radius `r` (metres) as `admits` reads it: its centre and the model
/// offsets from it, the rear rank facing the bottom table edge with its far side `rear_in` inches from that edge.
fn deep_block(ranks: usize, r: f64, rear_in: f64) -> ((f64, f64), Vec<(f64, f64)>) {
    let depth = 2.0 * r * ranks as f64;
    let centre = (0.0, -HALF.1 + rear_in * IN2M + depth / 2.0);
    let offsets = (0..ranks)
        .flat_map(|j| (0..5).map(move |i| ((i as f64 - 2.0) * 2.0 * r, (j as f64 + 0.5) * 2.0 * r - depth / 2.0)))
        .collect();
    (centre, offsets)
}

/// RG-14 (openspec aofr-361, L15) and its 6" twin: "within X of any table edge" is measured from the closest point of
/// the unit's closest base, so a block deeper than the band arrives with its rear edge at the table edge, and a block in
/// mid-table, or one whose closest base is just outside the band, is refused. Every model still stands on the table.
#[test]
fn the_edge_band_measures_from_the_closest_point_of_the_closest_base() {
    let table = ArrivalZone::Rect(Rect::new(-HALF.0, -HALF.1, 2.0 * HALF.0, 2.0 * HALF.1));
    // 1" (Ambush) with 25 mm bases 4 ranks deep (3.9"), 6" (Infiltrate) with 40 mm bases 4 ranks deep (6.3").
    for (band_in, r) in [(1.0, BASE_R), (6.0, 0.02)] {
        let zone = edge_band_zone(&table, band_in * IN2M);
        let admits = |rear_in: f64| {
            let (p, offsets) = deep_block(4, r, rear_in);
            zone.admits(p, 0.0, &offsets, r)
        };
        assert!(admits(0.5), "{band_in}\": a deep block with its rear edge 0.5\" from the edge must arrive");
        assert!(admits(band_in - 0.01), "{band_in}\": the closest base just inside the band");
        assert!(!admits(band_in + 0.01), "{band_in}\": the closest base just outside the band");
        assert!(!admits(20.0), "{band_in}\": a block in mid-table");
        assert!(!admits(-0.01), "{band_in}\": a model off the table");
    }
}
