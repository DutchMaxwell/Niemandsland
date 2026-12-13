//! Unit & parity tests for `deployment::arrive_one_plan`, `Terrain::block_containers`,
//! solid-cell arrival blocking, and mission reserve zone checks (`deployment::zones_contain`).

use nml_core::acts::{EPOCH_113_ZONE_LAYOUT, EPOCH_114_ARRIVAL_LAYOUT};
use nml_core::deployment::{
    arrive_one, arrive_one_plan, arrive_one_plan_for_facts, deploy_footprint_offsets,
    deploy_footprint_radius, place_arrived_models, resolve_arrival_policy, zones_contain,
    ArrivalBeacon, ArrivalEnemy, ArrivalFacts, ArrivalZone, MissionArrival, Occupied, Rect,
    AMBUSH_BEACON_RADIUS_IN, AMBUSH_MIN_ENEMY_DIST_M, BEACON_EPS_M, PROBE_RADIUS_M,
};
use nml_core::objectives::zones_of_list;
use nml_core::terrain::{CellParams, ContainerObb, PlainTerrain, Terrain, TierGrid, DANGEROUS, RUINS};
use nml_core::IN2M;

fn empty_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 6.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn table_rect_6x4() -> Rect {
    Rect::new(-36.0 * IN2M, -24.0 * IN2M, 72.0 * IN2M, 48.0 * IN2M)
}

fn assert_models_valid(positions: &[(f64, f64)], base_r: f64, rect: &Rect, enemies: &[ArrivalEnemy], min_gap_in: f64, chain_in: f64) {
    let end = rect.end();
    for (i, &pi) in positions.iter().enumerate() {
        assert!(pi.0 - base_r >= rect.pos.0 - 1e-3 && pi.0 + base_r <= end.0 + 1e-3, "model {i} x out of bounds: {pi:?}");
        assert!(pi.1 - base_r >= rect.pos.1 - 1e-3 && pi.1 + base_r <= end.1 + 1e-3, "model {i} z out of bounds: {pi:?}");
        for (j, &pj) in positions.iter().enumerate().skip(i + 1) {
            let d = (pi.0 - pj.0).hypot(pi.1 - pj.1);
            assert!(d >= 2.0 * base_r - 1e-3, "models {i} and {j} overlap: {d} < {}", 2.0 * base_r);
        }
        for e in enemies {
            let gap_in = ((pi.0 - e.pos.0).hypot(pi.1 - e.pos.1) - base_r - e.pad_m) / IN2M;
            assert!(gap_in >= min_gap_in - 0.1, "model {i} too close to enemy: {gap_in:.2}\" < {min_gap_in:.1}\"");
        }
    }
    if positions.len() > 1 {
        for (i, &pi) in positions.iter().enumerate() {
            let mut nearest_edge = f64::INFINITY;
            for (j, &pj) in positions.iter().enumerate() {
                if i == j {
                    continue;
                }
                let edge_in = ((pi.0 - pj.0).hypot(pi.1 - pj.1) - 2.0 * base_r).max(0.0) / IN2M;
                nearest_edge = nearest_edge.min(edge_in);
                assert!(edge_in <= chain_in + 0.05, "models {i}..{j} exceed {chain_in}\" chain: {edge_in:.2}\"");
            }
            assert!(nearest_edge <= 1.05, "model {i} isolated: {nearest_edge:.2}\"");
        }
    }
}

#[test]
fn ambush_nine_inch_infiltrate_three_inch_and_repel_twelve_inch() {
    let board = empty_board();
    let rect = table_rect_6x4();
    let zone = ArrivalZone::Rect(rect);
    let objs = [(0.0, 0.0)];
    let enemy = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 0.0, pad_m: 0.016 }];
    let mut occ = Vec::new();
    let amb = arrive_one_plan(
        &zone, None, &objs, &mut occ, &enemy, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 5, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("plain ambush fits");
    assert_eq!(amb.beacon_index, None);
    assert_eq!(amb.positions.len(), 5);
    assert_eq!(occ.len(), 1);
    assert_models_valid(&amb.positions, 0.016, &rect, &enemy, 9.0, 9.0);

    let mut occ_inf = Vec::new();
    let inf = arrive_one_plan(
        &zone, None, &objs, &mut occ_inf, &enemy, &[], 3.0 * IN2M, 0.0,
        &board, 5, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("infiltrate fits");
    assert!(inf.spot.0.hypot(inf.spot.1) < amb.spot.0.hypot(amb.spot.1) - 0.1, "3\" lands closer than 9\"");
    assert_models_valid(&inf.positions, 0.016, &rect, &enemy, 3.0, 9.0);

    let repel = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 12.0 * IN2M, pad_m: 0.016 }];
    let mut occ_rep = Vec::new();
    let rep = arrive_one_plan(
        &zone, None, &objs, &mut occ_rep, &repel, &[], 3.0 * IN2M, 0.0,
        &board, 5, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("repel fits");
    assert_models_valid(&rep.positions, 0.016, &rect, &repel, 12.0, 9.0);
}

#[test]
fn ambush_beacon_waives_twelve_inch_repel_and_rejects_box_corner() {
    let board = empty_board();
    let zone = ArrivalZone::Rect(table_rect_6x4());
    let repel = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 12.0 * IN2M, pad_m: 0.016 }];
    let beacons = [ArrivalBeacon { pos: (4.0 * IN2M, 0.0), radius_m: AMBUSH_BEACON_RADIUS_IN * IN2M }];
    let mut occ = Vec::new();
    let plan = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ, &repel, &beacons, AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 1, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("beacon drop fits");
    assert_eq!(plan.beacon_index, Some(0));
    assert!(plan.spot.0.hypot(plan.spot.1) < 12.0 * IN2M, "waived 12\" ring: {:?}", plan.spot);
    assert!((plan.spot.0 - 4.0 * IN2M).hypot(plan.spot.1) <= 6.0 * IN2M + BEACON_EPS_M);

    // Block the entire beacon circle so only box corners remain: beacon pass declines, ringed search runs.
    let mut blocked_occ = vec![Occupied { pos: (4.0 * IN2M, 0.0), radius: 6.5 * IN2M }];
    let fallback = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut blocked_occ, &repel, &beacons, AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 1, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("ringed search still fits");
    assert_eq!(fallback.beacon_index, None);
    assert!(fallback.spot.0.hypot(fallback.spot.1) >= 12.0 * IN2M, "fell back to ringed search: {:?}", fallback.spot);
}

#[test]
fn terrain_containers_and_solid_cells_steer_arrivals_by_movement_class() {
    // 1) DANGEROUS cell at centre: walker avoids it, Flying ignores it.
    let mut danger_cells = Vec::new();
    for gx in 6..=10 {
        for gz in 6..=10 {
            danger_cells.push([gx as f64, gz as f64, DANGEROUS as f64]);
        }
    }
    let danger_board = Terrain::build(&PlainTerrain {
        cells: danger_cells,
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 6.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    assert_eq!(danger_board.type_at([0.0, 0.0, 0.0]), DANGEROUS);
    let zone = ArrivalZone::Rect(table_rect_6x4());
    let mut occ_w = Vec::new();
    let walker = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_w, &[], &[], 0.0, 0.0,
        &danger_board, 1, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("walker fits");
    assert_ne!(danger_board.type_at([walker.spot.0 as f32, 0.0, walker.spot.1 as f32]), DANGEROUS);

    let mut occ_f = Vec::new();
    let flyer = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_f, &[], &[], 0.0, 0.0,
        &danger_board, 1, 0.016, true, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("flyer fits");
    assert!(flyer.spot.0.hypot(flyer.spot.1) < 0.05, "flyer lands on objective through DANGEROUS: {:?}", flyer.spot);

    // 2) RUINS cell at centre: Flying avoids it, walker enters it.
    let mut ruin_cells = Vec::new();
    for gx in 6..=10 {
        for gz in 6..=10 {
            ruin_cells.push([gx as f64, gz as f64, RUINS as f64]);
        }
    }
    let ruin_board = Terrain::build(&PlainTerrain {
        cells: ruin_cells,
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 6.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let mut occ_rf = Vec::new();
    let ruin_flyer = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_rf, &[], &[], 0.0, 0.0,
        &ruin_board, 1, 0.016, true, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("flyer avoids ruins");
    assert_ne!(ruin_board.type_at([ruin_flyer.spot.0 as f32, 0.0, ruin_flyer.spot.1 as f32]), RUINS);

    // 3) Placed solid shipping container at centre: block_containers keeps even a flyer out of its interior.
    let mut box_board = Terrain::build(&PlainTerrain {
        containers: vec![ContainerObb { c: [0.0, 0.0], he: [3.0 * IN2M, 1.5 * IN2M], yaw: 0.0 }],
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 6.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    box_board.block_containers(PROBE_RADIUS_M);
    let mut occ_b = Vec::new();
    let clear_box = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_b, &[], &[], 0.0, 0.0,
        &box_board, 1, 0.016, true, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("lands outside container");
    assert!(clear_box.spot.0.abs() > 3.0 * IN2M || clear_box.spot.1.abs() > 1.5 * IN2M, "landed inside container: {:?}", clear_box.spot);

    // 4) Intact house (`solid_cells`) at centre on a tier board: neither walker nor flyer lands inside it.
    let solid_board = Terrain::build(&PlainTerrain {
        tiers: Some(TierGrid { nx: 4, nz: 4, cell_in: 6.0, level_in: vec![0.0; 16], ladders: Vec::new(), stairs: Vec::new() }),
        solid_cells: vec![5, 6, 9, 10], // the 2x2 central 12"x12" block around (0, 0)
        cell_params: CellParams { table_size_feet: [2.0, 2.0], grid_rotation_degrees: 0.0, grid_size_inches: 6.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let small_rect = Rect::new(-12.0 * IN2M, -12.0 * IN2M, 24.0 * IN2M, 24.0 * IN2M);
    let mut occ_s = Vec::new();
    let clear_house = arrive_one_plan(
        &ArrivalZone::Rect(small_rect), None, &[(0.0, 0.0)], &mut occ_s, &[], &[], 0.0, 0.0,
        &solid_board, 1, 0.016, true, false, "gff", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("lands outside solid house");
    assert!(!solid_board.solid_at(clear_house.spot.0 / IN2M, clear_house.spot.1 / IN2M), "landed in solid cell: {:?}", clear_house.spot);
}

#[test]
fn crowded_board_and_empty_unit_refuse_cleanly_without_touching_occupied() {
    let board = empty_board();
    let zone = ArrivalZone::Rect(table_rect_6x4());
    let wall = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 60.0 * IN2M, pad_m: 0.0 }];
    let mut occ = vec![Occupied { pos: (0.1, 0.1), radius: 0.05 }];
    let before = occ.clone();
    assert!(arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ, &wall, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 5, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).is_none());
    assert_eq!(occ, before, "failed arrival must leave occupied untouched");

    assert!(arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ, &[], &[], 0.0, 0.0,
        &board, 0, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).is_none(), "zero-model unit cannot arrive");
}

#[test]
fn joined_heroes_oval_bases_regiments_and_epochs_produce_exact_layouts() {
    let board = empty_board();
    let rect = table_rect_6x4();
    let zone = ArrivalZone::Rect(rect);
    let enemy = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 0.0, pad_m: 0.016 }];

    // 10-model host + 1 joined hero = 11 models -> checked footprint at 114, 5-wide fixed grid at 113.
    let mut occ114 = Vec::new();
    let p114 = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ114, &enemy, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 11, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("11-model group fits");
    assert_eq!(p114.positions.len(), 11);
    let fp11 = deploy_footprint_offsets(11, 0.016, false);
    assert_eq!(p114.positions, place_arrived_models(p114.spot, 11, &fp11, EPOCH_114_ARRIVAL_LAYOUT));
    assert_models_valid(&p114.positions, 0.016, &rect, &enemy, 9.0, 9.0);

    let mut occ113 = Vec::new();
    let p113 = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ113, &enemy, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 11, 0.016, false, false, "gf", EPOCH_113_ZONE_LAYOUT,
    ).expect("11-model epoch 113 fits");
    assert_eq!(p113.positions, place_arrived_models(p113.spot, 11, &fp11, EPOCH_113_ZONE_LAYOUT));

    // Oval bases (90x52mm -> base_r = 0.045m, 3 models): non-overlapping & coherent.
    let mut occ_oval = Vec::new();
    let oval = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_oval, &enemy, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 3, 0.045, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("oval unit fits");
    assert_eq!(oval.positions.len(), 3);
    assert_models_valid(&oval.positions, 0.045, &rect, &enemy, 9.0, 9.0);

    // AoF Skirmish uses 6" coherency cap vs GF 9".
    let mut occ_sk = Vec::new();
    let sk = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_sk, &[], &[], 0.0, 0.0,
        &board, 16, 0.016, false, false, "aofs", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("aofs 16-model fits");
    assert_models_valid(&sk.positions, 0.016, &rect, &[], 0.0, 6.0);

    // Regiment tray: empty positions, valid spot.
    let mut occ_reg = Vec::new();
    let reg = arrive_one_plan(
        &zone, None, &[(0.0, 0.0)], &mut occ_reg, &enemy, &[], AMBUSH_MIN_ENEMY_DIST_M, 0.0,
        &board, 10, 0.016, false, true, "aofr", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("regiment fits");
    assert!(reg.positions.is_empty(), "regiment caller reforms tray at spot");
    assert!(reg.spot.0.hypot(reg.spot.1) >= AMBUSH_MIN_ENEMY_DIST_M);
}

#[test]
fn mission_reserve_frame_disc_edge_strip_and_marker_gate() {
    let board = empty_board();
    let rect = table_rect_6x4();
    let cat: serde_json::Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let frame = zones_of_list(&cat["styles"]["edge_band_12"]["zones"]["2"]);
    let disc = zones_of_list(&cat["styles"]["centre_disc_12"]["zones"]["1"]);

    let marker = (0.0, 22.0 * IN2M);
    let enemy = [ArrivalEnemy { pos: (6.0 * IN2M, 22.0 * IN2M), min_dist_m: 0.0, pad_m: 0.016 }];
    let mut occ = Vec::new();
    let plan = arrive_one_plan(
        &ArrivalZone::Rect(rect), Some(&frame), &[marker], &mut occ, &enemy, &[],
        12.0 * IN2M, 12.0 * IN2M, &board, 3, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("mission reserve fits in edge_band_12");
    assert_eq!(occ.len(), 1, "marker keep-out discs must not pollute occupied");
    for &p in &plan.positions {
        assert!(zones_contain(&frame, p), "model {p:?} outside edge_band_12");
        assert!((p.0 - marker.0).hypot(p.1 - marker.1) / IN2M > 11.5, "model {p:?} too close to marker");
    }
    assert_models_valid(&plan.positions, 0.016, &rect, &enemy, 12.0, 9.0);

    // Disc shape + EdgeStrip zone variant.
    let mut occ_d = Vec::new();
    let dp = arrive_one_plan(
        &ArrivalZone::Rect(rect), Some(&disc), &[(0.0, 0.0)], &mut occ_d, &[], &[],
        0.0, 0.0, &board, 2, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("fits in centre_disc_12");
    assert!(dp.positions.iter().all(|&p| zones_contain(&disc, p)));

    let mut occ_es = Vec::new();
    let es = arrive_one_plan(
        &ArrivalZone::EdgeStrip { table: rect, band_m: 12.0 * IN2M }, None, &[(0.0, 0.0)],
        &mut occ_es, &[], &[], 0.0, 0.0, &board, 2, 0.016, false, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("fits in EdgeStrip");
    assert!(es.spot.0.abs() > 20.0 * IN2M || es.spot.1.abs() > 10.0 * IN2M, "edge strip stayed near border: {:?}", es.spot);
}

#[test]
fn arrive_one_plan_matches_all_hundred_ambush_arrival_fixture_cases() {
    let raw = include_str!("fixtures/ambush_arrival.json");
    let data: serde_json::Value = serde_json::from_str(raw).expect("valid ambush_arrival.json");
    let cases = data["cases"].as_array().expect("cases array");
    assert_eq!(cases.len(), 100);
    let board = empty_board();
    for c in cases {
        let name = c["case"].as_str().unwrap_or("");
        let z = c["zone"].as_array().unwrap();
        let zone = ArrivalZone::Rect(Rect::new(
            z[0].as_f64().unwrap(), z[1].as_f64().unwrap(), z[2].as_f64().unwrap(), z[3].as_f64().unwrap(),
        ));
        let objs: Vec<(f64, f64)> = c["objectives"]
            .as_array().unwrap().iter()
            .map(|o| (o[0].as_f64().unwrap(), o[1].as_f64().unwrap()))
            .collect();
        let mut occ: Vec<Occupied> = serde_json::from_value(c["occupied"].clone()).unwrap();
        let enemies: Vec<ArrivalEnemy> = serde_json::from_value(c["enemies"].clone()).unwrap();
        let own_ring_m = c["own_ring_m"].as_f64().unwrap();
        let base_r = c["base_r"].as_f64().unwrap();
        let flying = c["flying"].as_bool().unwrap();
        let n = c["footprint"].as_array().unwrap().len();
        let fp = deploy_footprint_offsets(n, base_r, false);
        let radius = deploy_footprint_radius(n, base_r);
        let mut occ_raw = occ.clone();
        let raw_spot = arrive_one(&zone, &objs, &mut occ_raw, &enemies, &[], own_ring_m, &board, radius, &fp, base_r, flying);
        let plan = arrive_one_plan(
            &zone, None, &objs, &mut occ, &enemies, &[], own_ring_m, 0.0,
            &board, n, base_r, flying, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
        );
        // 1) Bit-identical parity with deployment::arrive_one on every case.
        match &plan {
            None => assert!(raw_spot.0.is_infinite(), "case {name}: plan None vs raw {raw_spot:?}"),
            Some(got) => {
                assert_eq!(got.spot, raw_spot, "case {name}: arrive_one_plan diverged from arrive_one");
                assert_eq!(got.positions.len(), n);
            }
        }
        // 2) Matches the table-redumped fixture bit-for-bit with SoloController's 32mm base floor.
        let mut occ_tbl = serde_json::from_value(c["occupied"].clone()).unwrap();
        let tbl_plan = arrive_one_plan(
            &zone, None, &objs, &mut occ_tbl, &enemies, &[], own_ring_m, 0.0,
            &board, n, base_r.max(0.016), flying, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
        );
        match c["spot"].as_array() {
            None => assert!(tbl_plan.is_none(), "case {name}: expected None, got {tbl_plan:?}"),
            Some(exp) => {
                let got = tbl_plan.unwrap_or_else(|| panic!("case {name}: expected placement at {exp:?}"));
                let dx = got.spot.0 - exp[0].as_f64().unwrap();
                let dz = got.spot.1 - exp[1].as_f64().unwrap();
                assert!(dx.hypot(dz) < 1e-4, "case {name}: got {:?} vs expected {exp:?}", got.spot);
            }
        }
    }
}

#[test]
fn mission_reserve_waives_no_ambush_beacon_and_uses_mission_distances_and_zone() {
    let board = empty_board();
    let rect = table_rect_6x4();
    let zone = ArrivalZone::Rect(rect);
    let cat: serde_json::Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let frame = zones_of_list(&cat["styles"]["edge_band_12"]["zones"]["2"]);
    let mission = MissionArrival { zones: frame.clone(), min_from_enemy_in: 12.0, min_from_marker_in: 12.0 };
    let marker = (0.0, 22.0 * IN2M);
    let enemy = [ArrivalEnemy { pos: (6.0 * IN2M, 22.0 * IN2M), min_dist_m: 0.0, pad_m: 0.016 }];
    let beacons = [ArrivalBeacon { pos: (6.0 * IN2M, 22.0 * IN2M), radius_m: AMBUSH_BEACON_RADIUS_IN * IN2M }];

    // (1) + (2) Mission reserve with active mission_arrival:
    //     no Ambush Beacon waiver, mission 12" enemy/marker distances and edge_band_12 zone apply (not unit's 3" Infiltrate ring).
    let policy_m = resolve_arrival_policy(
        &ArrivalFacts {
            mission_reserve: true,
            mission_arrival: Some(&mission),
            own_ring_m: 3.0 * IN2M,
            min_from_marker_m: 0.0,
            special_rules: Some(&[]),
            flying: false,
        },
        None,
        &beacons,
    );
    assert!(policy_m.beacons.is_empty(), "mission reserve must get no beacon waiver");
    assert!((policy_m.own_ring_m - 12.0 * IN2M).abs() < 1e-9);
    assert!((policy_m.min_from_marker_m - 12.0 * IN2M).abs() < 1e-9);
    assert!(policy_m.shape.is_some());

    let mut occ_m = Vec::new();
    let m_plan = arrive_one_plan_for_facts(
        &zone, None, &[marker], &mut occ_m, &enemy, &beacons,
        &ArrivalFacts {
            mission_reserve: true,
            mission_arrival: Some(&mission),
            own_ring_m: 3.0 * IN2M,
            min_from_marker_m: 0.0,
            special_rules: Some(&[]),
            flying: false,
        },
        &board, 3, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("mission reserve fits in edge_band_12");
    assert_eq!(m_plan.beacon_index, None, "mission reserve must not use Ambush Beacon");
    for &p in &m_plan.positions {
        assert!(zones_contain(&frame, p), "mission reserve landed outside edge_band_12: {p:?}");
        assert!((p.0 - marker.0).hypot(p.1 - marker.1) / IN2M > 11.5, "too close to marker: {p:?}");
    }
    assert_models_valid(&m_plan.positions, 0.016, &rect, &enemy, 12.0, 9.0);

    // (1) + (2) Non-mission Ambush/Infiltrate unit with the SAME mission_arrival present:
    //     keeps beacon waiver (lands inside beacon circle), ignores mission distances and zone.
    let mut occ_b = Vec::new();
    let b_plan = arrive_one_plan_for_facts(
        &zone, None, &[marker], &mut occ_b, &enemy, &beacons,
        &ArrivalFacts {
            mission_reserve: false,
            mission_arrival: Some(&mission),
            own_ring_m: 3.0 * IN2M,
            min_from_marker_m: 0.0,
            special_rules: Some(&[]),
            flying: false,
        },
        &board, 1, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("ambush unit uses beacon");
    assert_eq!(b_plan.beacon_index, Some(0), "non-mission reserve must keep Ambush Beacon waiver");
    assert!((b_plan.spot.0 - marker.0).hypot(b_plan.spot.1 - marker.1) / IN2M < 7.0);

    // Without beacons, a non-mission Infiltrate unit uses its own 3" ring (not mission's 12" or edge_band_12).
    let centre_enemy = [ArrivalEnemy { pos: (0.0, 0.0), min_dist_m: 0.0, pad_m: 0.016 }];
    let mut occ_inf = Vec::new();
    let inf_plan = arrive_one_plan_for_facts(
        &zone, None, &[(0.0, 0.0)], &mut occ_inf, &centre_enemy, &[],
        &ArrivalFacts {
            mission_reserve: false,
            mission_arrival: Some(&mission),
            own_ring_m: 3.0 * IN2M,
            min_from_marker_m: 0.0,
            special_rules: Some(&[]),
            flying: false,
        },
        &board, 1, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("infiltrate lands near centre");
    let dist_in = inf_plan.spot.0.hypot(inf_plan.spot.1) / IN2M;
    assert!(dist_in < 6.0, "non-mission Infiltrate must use 3\" ring, landed at {dist_in:.2}\"");

    // Mission reserve with NO mission_arrival config (empty dict) falls back to normal arrival rules.
    let mut occ_no_ma = Vec::new();
    let no_ma_plan = arrive_one_plan_for_facts(
        &zone, None, &[marker], &mut occ_no_ma, &enemy, &beacons,
        &ArrivalFacts {
            mission_reserve: true,
            mission_arrival: None,
            own_ring_m: AMBUSH_MIN_ENEMY_DIST_M,
            min_from_marker_m: 0.0,
            special_rules: Some(&[]),
            flying: false,
        },
        &board, 1, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
    ).expect("empty mission_arrival keeps normal beacon waiver");
    assert_eq!(no_ma_plan.beacon_index, Some(0));
}

#[test]
fn arrival_terrain_class_decided_from_special_rules_strider_and_flying() {
    let mut danger_cells = Vec::new();
    for gx in 6..=10 {
        for gz in 6..=10 {
            danger_cells.push([gx as f64, gz as f64, DANGEROUS as f64]);
        }
    }
    let danger_board = Terrain::build(&PlainTerrain {
        cells: danger_cells,
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 6.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let zone = ArrivalZone::Rect(table_rect_6x4());

    let run = |rules: Option<&[String]>, flying_fallback: bool| {
        let mut occ = Vec::new();
        arrive_one_plan_for_facts(
            &zone, None, &[(0.0, 0.0)], &mut occ, &[], &[],
            &ArrivalFacts {
                mission_reserve: false,
                mission_arrival: None,
                own_ring_m: 0.0,
                min_from_marker_m: 0.0,
                special_rules: rules,
                flying: flying_fallback,
            },
            &danger_board, 1, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
        ).expect("fits")
    };

    // Plain Ambush avoids DANGEROUS terrain (even if stale flying_fallback is true, special_rules wins).
    let plain_rules = vec!["Ambush".to_string()];
    let plain = run(Some(&plain_rules), true);
    assert_ne!(danger_board.type_at([plain.spot.0 as f32, 0.0, plain.spot.1 as f32]), DANGEROUS);

    // Prefix-only non-match ("Striderless", "Flying Saucer") is NOT Strider/Flying.
    let prefix_rules = vec!["Ambush".to_string(), "Striderless".to_string(), "Flying Saucer".to_string()];
    let prefix = run(Some(&prefix_rules), false);
    assert_ne!(danger_board.type_at([prefix.spot.0 as f32, 0.0, prefix.spot.1 as f32]), DANGEROUS);

    // Flying, Strider, and parametrised/spell-granted forms ignore DANGEROUS terrain.
    for rule in ["Flying", "Strider", "Flying (spell)", "Strider(1)"] {
        let rules = vec!["Ambush".to_string(), rule.to_string()];
        let landed = run(Some(&rules), false);
        assert!(landed.spot.0.hypot(landed.spot.1) < 0.05, "{rule} must ignore DANGEROUS, got {:?}", landed.spot);
    }

    // Backwards compatibility: when special_rules is None, flying bool applies.
    let legacy_fly = run(None, true);
    assert!(legacy_fly.spot.0.hypot(legacy_fly.spot.1) < 0.05);
    let legacy_walk = run(None, false);
    assert_ne!(danger_board.type_at([legacy_walk.spot.0 as f32, 0.0, legacy_walk.spot.1 as f32]), DANGEROUS);
}

/// The table's Reinforcement copy asks the arrival door for its landing and lets the core answer whether
/// the copy lands as a flyer: the door's policy leg (`resolve_arrival_policy`) must derive the terrain
/// class from the unit's raw rule list exactly as the core's own rule check does (the twin of
/// `GameUnit.has_special_rule`), a stale `flying` flag must never win over the rule list, and the door's
/// landing must be bit-identical with the landing the internal flag answers. Small fixture: the DANGEROUS
/// cells at the centre the walker refuses and the flyer stands on.
#[test]
fn the_door_answers_the_flyer_flag_exactly_as_the_rules_check() {
    let mut danger_cells = Vec::new();
    for gx in 6..=10 {
        for gz in 6..=10 {
            danger_cells.push([gx as f64, gz as f64, DANGEROUS as f64]);
        }
    }
    let danger_board = Terrain::build(&PlainTerrain {
        cells: danger_cells,
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 6.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let zone = ArrivalZone::Rect(table_rect_6x4());
    let fixtures: Vec<Vec<String>> = vec![
        vec![],
        vec!["Reinforcement".to_string()],
        vec!["Strider".to_string()],
        vec!["Flying".to_string()],
        vec!["Strider".to_string(), "Flying".to_string()],
        vec!["Strider Aura".to_string()],
        vec!["Flying (spell)".to_string()],
        vec!["Strider(1)".to_string()],
        vec!["Striderless".to_string(), "Flying Saucer".to_string()],
    ];
    for rules in &fixtures {
        // A stale flag that contradicts the rule list on every fixture but the empty one: the rule list wins.
        let facts = ArrivalFacts {
            mission_reserve: false,
            mission_arrival: None,
            own_ring_m: 0.0,
            min_from_marker_m: 0.0,
            special_rules: Some(rules.as_slice()),
            flying: !rules.is_empty(),
        };
        let policy = resolve_arrival_policy(&facts, None, &[]);
        let internal = nml_core::rules::has_special_rule(rules, "Strider")
            || nml_core::rules::has_special_rule(rules, "Flying");
        assert_eq!(policy.flying, internal, "rules {rules:?}: the door's flag diverged from the rule check");
        let mut occ_door = Vec::new();
        let door = arrive_one_plan_for_facts(
            &zone, None, &[(0.0, 0.0)], &mut occ_door, &[], &[], &facts,
            &danger_board, 1, 0.016, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
        ).expect("the door fits");
        let mut occ_legacy = Vec::new();
        let legacy = arrive_one_plan(
            &zone, None, &[(0.0, 0.0)], &mut occ_legacy, &[], &[], 0.0, 0.0,
            &danger_board, 1, 0.016, internal, false, "gf", EPOCH_114_ARRIVAL_LAYOUT,
        ).expect("the internal flag fits");
        assert_eq!(door.spot, legacy.spot, "rules {rules:?}: the door's spot diverged from the internal answer");
        assert_eq!(door.positions, legacy.positions, "rules {rules:?}: the door's layout diverged");
        if internal {
            assert!(door.spot.0.hypot(door.spot.1) < 0.05, "rules {rules:?} must fly onto the DANGEROUS centre");
        } else {
            assert_ne!(danger_board.type_at([door.spot.0 as f32, 0.0, door.spot.1 as f32]), DANGEROUS);
        }
    }
}
