// ---- D5 F3: `settle_verdicts` judges a finished deployment with the core's own helpers. One case per verdict
// kind on the bare 6x4 ft board, the 6" skirmish chain, and F1: a recorded finish (seed 33) that leaves a flying
// unit on forbidden rest - the verdict must say so, never pass it silently.

use super::empty_board;
use crate::deployment::{
    deploy_base_radius_of, deploy_finish_all, deploy_finish_fixed, deploy_footprint_offsets, settle_shape_geoms, settle_verdicts,
    ModelShape, Rect, SettleShapeGeom, SettleUnit, SettleVerdict, UnitSpec,
};
use crate::terrain::{PlainTerrain, Terrain};

/// The flat leg: every case here was written before the deployment gate stood models at their height.
const OLD: u32 = crate::acts::EPOCH_126_DEPLOY_CARGO_ABOARD;

const R: f64 = 0.016; // a 32 mm round base

/// Player 1's zone: the board's near 12" strip (x -0.9144..0.9144, y -0.6096..-0.3048).
fn zone() -> Rect {
    Rect::new(-0.9144, -0.6096, 1.8288, 0.3048)
}

fn unit(models: &[(f64, f64)]) -> SettleUnit {
    let geom = SettleShapeGeom { oval: false, square: false, radius: R, semi_x: 0.0, semi_z: 0.0, yaw: 0.0 };
    SettleUnit {
        models: models.iter().map(|m| [m.0 as f32, m.1 as f32]).collect(),
        geoms: vec![geom; models.len()],
        zone: zone(),
        flying: false,
        footprint: vec![],
        chain_in: 9.0,
        shapes: Vec::new(),
        blocks: Vec::new(),
    }
}

/// Three touching bases in a row at (x, y), 0.033 m apart (a 1 mm gap).
fn trio(x: f64, y: f64) -> Vec<(f64, f64)> {
    vec![(x, y), (x + 0.033, y), (x + 0.066, y)]
}

fn judge(units: &[SettleUnit], sides: &[i64]) -> Vec<SettleVerdict> {
    judge_with(units, sides, &[], &[])
}

fn judge_with(
    units: &[SettleUnit],
    sides: &[i64],
    walls: &[crate::deployment::WallSeg],
    tray: &[([f32; 2], f64)],
) -> Vec<SettleVerdict> {
    let chain = vec![9.0; units.len()];
    settle_verdicts(units, sides, &chain, &empty_board(), walls, tray, OLD)
}

#[test]
fn a_unit_inside_its_zone_and_apart_from_others_is_legal() {
    let v = judge(&[unit(&trio(0.0, -0.45)), unit(&trio(0.3, -0.45))], &[1, 1]);
    assert!(v[0].legal() && v[1].legal(), "{v:?}");
    assert_eq!(v[0].min_enemy_gap_in, f64::INFINITY, "no enemy on the board");
}

#[test]
fn a_base_poking_out_of_its_zone_is_out_of_zone() {
    // The last base's centre is inside (y -0.3148) but its edge crosses the zone's far line at -0.3048.
    let v = judge(&[unit(&[(0.0, -0.35), (0.0, -0.3148)])], &[1]);
    assert_eq!(v[0].out_of_zone, 1, "{v:?}");
    assert_eq!(v[0].reasons(), vec!["out of zone"]);
}

#[test]
fn a_base_past_the_table_edge_is_off_the_table() {
    let mut u = unit(&[(0.0, -0.6)]);
    u.zone = Rect::new(-0.9144, -0.7, 1.8288, 0.4);
    let v = judge(&[u], &[1]);
    assert_eq!((v[0].off_table, v[0].out_of_zone), (1, 0), "{v:?}");
    assert_eq!(v[0].reasons(), vec!["off the table"]);
}

#[test]
fn a_base_on_a_wall_is_forbidden_rest() {
    let wall: crate::deployment::WallSeg = [[-0.1, -0.45], [0.1, -0.45]];
    let v = judge_with(&[unit(&trio(0.0, -0.45))], &[1], &[wall], &[]);
    assert_eq!(v[0].forbidden_rest, 3, "{v:?}");
    let far: crate::deployment::WallSeg = [[-0.1, -0.40], [0.1, -0.40]];
    assert!(judge_with(&[unit(&trio(0.0, -0.45))], &[1], &[far], &[])[0].legal(), "a wall 5 cm away is no rest");
}

#[test]
fn a_straggler_past_the_one_inch_link_is_not_coherent() {
    let v = judge(&[unit(&[(0.0, -0.45), (0.033, -0.45), (0.2, -0.45)])], &[1]);
    assert!(!v[0].coherent, "{v:?}");
    assert_eq!(v[0].reasons(), vec!["not coherent"]);
}

#[test]
fn a_skirmish_unit_spread_past_six_inches_is_not_coherent() {
    // Eight touching bases in a row: every link 1 mm, first-to-last edge gap 7.6" - inside 9", outside 6".
    let line: Vec<(f64, f64)> = (0..8).map(|i| (i as f64 * 0.033, -0.45)).collect();
    let board = empty_board();
    let at = |chain: f64| settle_verdicts(&[unit(&line)], &[1], &[chain], &board, &[], &[], OLD)[0].coherent;
    assert!(at(9.0), "a 7.6 in spread holds the 9 in chain");
    assert!(!at(6.0), "a 7.6 in spread breaks the 6 in skirmish chain");
}

#[test]
fn two_own_bases_on_top_of_each_other_overlap_own() {
    let v = judge(&[unit(&[(0.0, -0.45), (0.02, -0.45)])], &[1]);
    assert_eq!(v[0].overlap_own, 1, "{v:?}");
    assert_eq!(v[0].reasons(), vec!["overlaps own model"]);
}

#[test]
fn a_base_inside_another_units_base_overlaps_another_unit() {
    let v = judge(&[unit(&trio(0.0, -0.45)), unit(&trio(0.086, -0.45))], &[1, 1]);
    assert_eq!((v[0].overlap_other, v[1].overlap_other), (1, 1), "{v:?}");
    assert_eq!(v[0].reasons(), vec!["overlaps another unit"]);
    // A hairline below the 0.5 mm noise floor is contact, not overlap.
    let v = judge(&[unit(&trio(0.0, -0.45)), unit(&trio(0.0997, -0.45))], &[1, 1]);
    assert!(v[0].legal() && v[1].legal(), "0.3 mm is noise: {v:?}");
}

#[test]
fn a_regiment_block_is_judged_by_its_square_bases_not_round_discs() {
    // 5x2 block of 25x50 mm bases, touching edge to edge (25 mm across, 50 mm deep), in the zone.
    let geom = SettleShapeGeom { oval: false, square: true, radius: 0.0, semi_x: 0.0125, semi_z: 0.025, yaw: 0.0 };
    let mut pos = Vec::new();
    for rank in 0..2 {
        for file in 0..5 {
            pos.push([-0.06 + file as f32 * 0.025, -0.5 + rank as f32 * 0.05]);
        }
    }
    let mut u = unit(&[]);
    u.models = pos;
    u.geoms = vec![geom; 10];
    let mut round = u.clone();
    let v = judge(&[u], &[1]);
    assert_eq!(v[0].overlap_own, 0, "a block's touching square bases are not an overlap: {:?}", v[0]);
    assert!(v[0].legal(), "a properly formed block is legal: {:?}", v[0]);
    round.geoms = vec![SettleShapeGeom { oval: false, square: false, radius: 0.025, semi_x: 0.0, semi_z: 0.0, yaw: 0.0 }; 10];
    assert!(judge(&[round], &[1])[0].overlap_own > 0, "control: the old 50 mm disc geometry reports overlaps");
}

/// A joined Hero in the front row is part of its block's rectangle and carries its block number: the block's own
/// bases and the Hero are not measured against each other, and a neighbour block that only touches is legal. The
/// old flags (the Hero left out) make the Tough(6) Hero a 60 mm disc and report overlaps on both sides.
#[test]
fn a_regiments_joined_hero_in_the_front_row_belongs_to_its_blocks_rectangle() {
    use crate::deployment::settle_shape_geoms_blocks;
    let host = ModelShape { is_oval: false, w_mm: 40, d_mm: 40, tough: 1, n: 2 };
    let hero = ModelShape { is_oval: false, w_mm: 40, d_mm: 40, tough: 6, n: 1 };
    let block = UnitSpec { model_count: 3, facing_rad: 0.0, model_shapes: vec![host.clone(), hero], ..UnitSpec::default() };
    let other = UnitSpec { model_count: 2, facing_rad: 0.0, model_shapes: vec![host], ..UnitSpec::default() };
    let rows = [([-0.02, -0.45], [0.02, -0.45], [0.06, -0.45]), ([0.10, -0.45], [0.14, -0.45], [0.0, 0.0])];
    let shape = |spec: &UnitSpec, blocks: &[i64], positions: &[[f64; 2]]| {
        let mut u = unit(&[]);
        u.geoms = settle_shape_geoms_blocks(spec, OLD, blocks);
        u.models = positions.iter().take(u.geoms.len()).map(|&[x, y]| [x as f32, y as f32]).collect();
        u.blocks = blocks.to_vec();
        u
    };
    let (a_pos, b_pos) = ([rows[0].0, rows[0].1, rows[0].2], [rows[1].0, rows[1].1]);
    let mut a = shape(&block, &[0, 0, 0], &a_pos);
    let mut b = shape(&other, &[1, 1], &b_pos);
    let v = judge(&[a.clone(), b.clone()], &[1, 1]);
    assert!(v[0].legal() && v[1].legal(), "touching blocks are legal: {v:?}");
    let old = shape(&block, &[0, 0, -1], &a_pos);
    let v = judge(&[old, shape(&other, &[1, 1], &b_pos)], &[1, 1]);
    assert!(v[0].overlap_own > 0 && v[1].overlap_other > 0, "the old round 60 mm Hero overhangs its block and the neighbour: {v:?}");
    a.models[2][0] += 0.001;
    b.models[0][0] -= 0.001;
    let v = judge(&[a, b], &[1, 1]);
    assert_eq!(v[0].reasons(), vec!["overlaps another unit"], "{v:?}");
    assert_eq!(v[1].reasons(), vec!["overlaps another unit"], "{v:?}");
}

#[test]
fn a_loose_turned_oval_beside_a_wall_keeps_the_old_bounding_circle_verdict_at_199() {
    let spec = UnitSpec {
        model_shapes: vec![ModelShape { is_oval: true, w_mm: 60, d_mm: 35, tough: 1, n: 1 }],
        facing_rad: std::f64::consts::FRAC_PI_2,
        ..Default::default()
    };
    let mut u = unit(&[(0.0, -0.45)]);
    u.geoms = settle_shape_geoms(&spec, crate::acts::CURRENT_RULES_EPOCH);
    let wall: crate::deployment::WallSeg = [[0.022, -0.55], [0.022, -0.35]];
    let v = settle_verdicts(&[u], &[1], &[9.0], &empty_board(), &[wall], &[], crate::acts::CURRENT_RULES_EPOCH);
    assert_eq!(v[0].forbidden_rest, 1, "a loose turned oval keeps the old bounding-circle wall verdict: {v:?}");
    assert_eq!(v[0].reasons(), vec!["forbidden rest"]);
}

#[test]
fn loose_round_bases_that_touch_at_the_tolerance_keep_the_old_overlap_warning_at_199() {
    let shape = |mm: i64| ModelShape { is_oval: false, w_mm: mm, d_mm: mm, tough: 1, n: 1 };
    let spec = |mm: i64| UnitSpec { model_shapes: vec![shape(mm)], facing_rad: 0.0, ..Default::default() };
    let mut a = unit(&[(0.0, -0.5)]);
    let mut b = unit(&[(0.0625, -0.5)]);
    a.geoms = settle_shape_geoms(&spec(51), crate::acts::CURRENT_RULES_EPOCH);
    b.geoms = settle_shape_geoms(&spec(75), crate::acts::CURRENT_RULES_EPOCH);
    let v = settle_verdicts(&[a, b], &[1, 1], &[9.0, 9.0], &empty_board(), &[], &[], crate::acts::CURRENT_RULES_EPOCH);
    assert_eq!(v[0].overlap_other, 1, "the first loose round base keeps the overlap at the old tolerance: {v:?}");
    assert_eq!(v[0].reasons(), vec!["overlaps another unit"]);
}

#[test]
fn a_square_base_in_the_zone_is_judged_by_its_corners_not_its_bounding_circle() {
    let square = SettleShapeGeom { oval: false, square: true, radius: 0.0, semi_x: 0.02, semi_z: 0.02, yaw: 0.0 };
    let mut u = unit(&[(0.0, -0.3298)]);
    u.geoms = vec![square];
    let v = judge(&[u.clone()], &[1]);
    assert_eq!(v[0].out_of_zone, 0, "a square's corners are inside although its bounding circle is not: {v:?}");
    u.models = vec![[0.0, -0.3238]];
    let v = judge(&[u], &[1]);
    assert_eq!(v[0].out_of_zone, 1, "a corner past the zone line is out of zone: {v:?}");
}

#[test]
fn a_square_block_stands_at_the_facing_the_table_shows_at_222() {
    use crate::deployment::settle_shape_geoms_blocks;
    let spec = UnitSpec {
        model_count: 1,
        facing_rad: std::f64::consts::FRAC_PI_6,
        model_shapes: vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 50, tough: 1, n: 1 }],
        ..Default::default()
    };
    let mut u = unit(&[(0.0, 0.0)]);
    u.geoms = settle_shape_geoms_blocks(&spec, 222, &[0]);
    u.blocks = vec![0];
    u.zone = Rect::new(-0.9144, -0.6096, 1.8288, 1.2192);
    u.shapes = crate::objectives::zones_of_list(&serde_json::json!([{"disc": {"c": [-0.5, 0.3], "r_in": 1.5}}]));
    let v = judge(&[u.clone()], &[1]);
    assert_eq!(v[0].out_of_zone, 0, "the table's 30 degrees fits the zone: {:?}", v[0]);
    let mut mirrored = u;
    mirrored.geoms[0].yaw = -(std::f64::consts::FRAC_PI_6 as f32);
    assert_eq!(judge(&[mirrored], &[1])[0].out_of_zone, 1, "the mirrored 30 degrees does not fit the zone");
}

#[test]
fn a_base_on_a_tray_model_overlaps_a_tray_model() {
    let v = judge_with(&[unit(&trio(0.0, -0.45))], &[1], &[], &[([0.0, -0.42], 0.016)]);
    assert_eq!(v[0].overlap_tray, 1, "{v:?}");
    assert_eq!(v[0].reasons(), vec!["overlaps a tray model"]);
}

#[test]
fn an_enemy_base_closer_than_one_inch_is_within_one_inch_of_an_enemy() {
    // 0.5" edge gap to an enemy: a friend there would be legal, an enemy is not.
    let gap = 0.032 + 0.5 * crate::IN2M;
    let near = [unit(&[(0.0, -0.45)]), unit(&[(gap, -0.45)])];
    let v = judge(&near, &[1, 2]);
    assert!((v[0].min_enemy_gap_in - 0.5).abs() < 0.01, "{v:?}");
    assert_eq!(v[0].reasons(), vec!["within 1 in of an enemy"]);
    assert!(judge(&near, &[1, 1])[0].legal(), "the same gap to a friend is legal");
}

/// The fixture's units as the D5 door builds them (the experiment's query shape): one model row
/// `[is_oval, w_mm, d_mm, tough]` per model, the footprint from the unit's model count.
fn fixture_units(q: &serde_json::Value) -> (Vec<SettleUnit>, Vec<i64>, Vec<f64>) {
    let (mut units, mut sides, mut chain) = (Vec::new(), Vec::new(), Vec::new());
    for u in q["units"].as_array().expect("units") {
        let model_shapes: Vec<ModelShape> = u["models"]
            .as_array()
            .expect("models")
            .iter()
            .map(|m| ModelShape {
                is_oval: m[0].as_bool().unwrap(),
                w_mm: m[1].as_i64().unwrap(),
                d_mm: m[2].as_i64().unwrap(),
                tough: m[3].as_i64().unwrap(),
                n: 1,
            })
            .collect();
        let skirmish = u["skirmish"].as_bool().unwrap();
        let mut spec = UnitSpec {
            model_count: model_shapes.len() as i64,
            facing_rad: u["facing_rad"].as_f64().unwrap(),
            model_shapes,
            ..UnitSpec::default()
        };
        spec.base_r_m = deploy_base_radius_of(&spec);
        spec.footprint = deploy_footprint_offsets(spec.model_count as usize, spec.base_r_m, skirmish);
        let z: Vec<f64> = u["zone"].as_array().unwrap().iter().map(|v| v.as_f64().unwrap()).collect();
        units.push(SettleUnit {
            models: u["pos"].as_array().unwrap().iter().map(|p| [p[0].as_f64().unwrap() as f32, p[1].as_f64().unwrap() as f32]).collect(),
            geoms: settle_shape_geoms(&spec, crate::acts::CURRENT_RULES_EPOCH),
            zone: Rect::new(z[0], z[1], z[2], z[3]),
            flying: u["flying"].as_bool().unwrap(),
            footprint: spec.footprint.clone(),
            chain_in: if skirmish { 6.0 } else { 9.0 },
            shapes: Vec::new(),
            blocks: Vec::new(),
        });
        sides.push(u["side"].as_i64().unwrap());
        chain.push(if skirmish { 6.0 } else { 9.0 });
    }
    (units, sides, chain)
}

/// The seed 33 fixture: board, units (+ sides, chains) and tray rows.
type Tray = Vec<([f32; 2], f64)>;

fn seed33() -> (Terrain, Vec<SettleUnit>, Vec<i64>, Vec<f64>, Tray) {
    let fx: serde_json::Value =
        serde_json::from_str(include_str!("../../../tests/fixtures/deploy_settle_seed33.json")).expect("fixture");
    let plain: PlainTerrain = serde_json::from_value(fx["terrain"].clone()).expect("terrain line");
    let mut board = Terrain::build(&plain);
    board.block_containers(crate::deployment::PROBE_RADIUS_M);
    let (units, sides, chain) = fixture_units(&fx["query"]);
    let tray: Tray = fx["query"]["tray"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| ([t[0].as_f64().unwrap() as f32, t[1].as_f64().unwrap() as f32], t[2].as_f64().unwrap()))
        .collect();
    (board, units, sides, chain, tray)
}

/// FNV-1a over every model's f32 bits, unit by unit.
fn digest(units: &[SettleUnit]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for u in units {
        for m in &u.models {
            for b in m[0].to_bits().to_le_bytes().into_iter().chain(m[1].to_bits().to_le_bytes()) {
                h = (h ^ b as u64).wrapping_mul(0x0000_0100_0000_01b3);
            }
        }
    }
    h
}

/// The seed 33 board as recorded, and disturbed the twin's way (every third unit: last model 8" out toward the
/// centre line; every other third: the whole unit shifted onto its predecessor), so resolve AND repair both work.
fn identity_boards() -> Vec<Vec<SettleUnit>> {
    let (_, units, ..) = seed33();
    let mut disturbed = units.clone();
    for k in 1..disturbed.len() {
        if k % 3 == 2 && disturbed[k].models.len() >= 2 {
            let last = disturbed[k].models.len() - 1;
            let m = &mut disturbed[k].models[last];
            m[0] += if m[0] < 0.0 { 0.2032 } else { -0.2032 };
        } else if k % 3 == 0 {
            let c = |u: &SettleUnit| {
                let n = u.models.len() as f32;
                (u.models.iter().map(|m| m[0]).sum::<f32>() / n, u.models.iter().map(|m| m[1]).sum::<f32>() / n)
            };
            let (a, b) = (c(&disturbed[k - 1]), c(&disturbed[k]));
            for m in disturbed[k].models.iter_mut() {
                m[0] += a.0 - b.0;
                m[1] += a.1 - b.1;
            }
        }
    }
    vec![units, disturbed]
}

/// Byte identity of every existing caller (lead condition 1): `deploy_finish_all` - now a wrapper passing an
/// all-false fixed mask - lands every model on the same f32 bits as the code before the mask existed. The digests
/// were taken by running this case on origin/main 6fe87d9ad (pre-change `deploy_finish_all`).
#[test]
fn deploy_finish_all_lands_the_same_bits_as_before_the_fixed_mask() {
    let (board, _, _, _, tray) = seed33();
    let walls = board.walls_world_tiered_m().to_vec();
    let mut got = Vec::new();
    for mut units in identity_boards() {
        deploy_finish_all(&mut units, &board, &walls, &tray, OLD);
        got.push(digest(&units));
    }
    assert_eq!(got, PRE_MASK_DIGESTS, "deploy_finish_all moved a model off its pre-change bits: {got:#x?}");
}

const PRE_MASK_DIGESTS: [u64; 2] = [0x8337_cac1_4381_2e8f, 0x74b8_2a69_7239_213c];

/// Ruling A: a fixed (player-placed) unit overlapped by an AI unit stays where it is; the AI unit is the one pushed.
#[test]
fn an_ai_unit_on_a_fixed_unit_is_pushed_off_and_the_fixed_unit_stays() {
    let board = empty_board();
    let mut units = vec![unit(&trio(0.0, -0.45)), unit(&trio(0.05, -0.45))];
    let human_before = units[0].models.clone();
    deploy_finish_fixed(&mut units, &[true, false], &board, &[], &[], OLD);
    assert_eq!(units[0].models, human_before, "the player's models never move");
    let v = judge(&units, &[1, 1]);
    assert!(v[0].legal() && v[1].legal(), "the AI unit cleared the player's bases: {v:?}");
    // Control: without the mask the resolve shifts the first unit too (sweep order), so the flag is what holds it.
    let mut free = vec![unit(&trio(0.0, -0.45)), unit(&trio(0.05, -0.45))];
    deploy_finish_all(&mut free, &board, &[], &[], OLD);
    assert_ne!(free[0].models, human_before, "unmasked, the first unit is moved");
}

/// Ruling A, second half: a fixed unit the verdict finds illegal is reported, never repaired.
#[test]
fn a_fixed_unit_left_torn_is_reported_not_moved() {
    let board = empty_board();
    let torn = [(0.0, -0.45), (0.033, -0.45), (0.2, -0.45)];
    let mut units = vec![unit(&torn)];
    let before = units[0].models.clone();
    deploy_finish_fixed(&mut units, &[true], &board, &[], &[], OLD);
    assert_eq!(units[0].models, before, "a fixed unit is never repaired");
    assert_eq!(judge(&units, &[1])[0].reasons(), vec!["not coherent"]);
    let mut free = vec![unit(&torn)];
    deploy_finish_fixed(&mut free, &[false], &board, &[], &[], OLD);
    assert!(judge(&free, &[1])[0].legal(), "the same unit unfixed is repaired");
}

/// F1 (EXPECTED ILLEGAL, an open defect): the first finish of seed 33 leaves 2 of the 21 flying Winged Grunts on a
/// container / inside a wall's clearance. The table's own finish leaves 2 there too (other spots). The verdict must
/// name it; when the finish learns to clear forbidden rest this case flips and is rewritten as legal.
#[test]
fn f1_seed33_the_finish_leaves_a_flying_unit_on_forbidden_rest_and_the_verdict_says_so() {
    let fx: serde_json::Value =
        serde_json::from_str(include_str!("../../../tests/fixtures/deploy_settle_seed33.json")).expect("fixture");
    let (board, mut units, sides, chain, tray) = seed33();
    let walls = board.walls_world_tiered_m().to_vec();
    let before = settle_verdicts(&units, &sides, &chain, &board, &walls, &tray, OLD);
    assert_eq!(before.iter().filter(|v| !v.legal()).count(), 2, "the pre-finish board has 2 illegal units: {before:?}");
    deploy_finish_all(&mut units, &board, &walls, &tray, OLD);
    let after = settle_verdicts(&units, &sides, &chain, &board, &walls, &tray, OLD);
    assert_eq!(fx["names"][3], "Winged Grunts");
    assert_eq!(after[3].reasons(), vec!["forbidden rest"], "{:?}", after[3]);
    assert_eq!(after[3].forbidden_rest, 2, "{:?}", after[3]);
    for (i, v) in after.iter().enumerate().filter(|&(i, _)| i != 3) {
        assert!(v.legal(), "unit {i} ({}) is legal after the finish: {v:?}", fx["names"][i]);
    }
}

/// PORT-SKIRMISH (AoF: Skirmish Advanced Rulebook 3.6.0, Unit Coherency: "within 6\" of all other models ... forming an
/// uninterrupted chain"): the finish repairs a unit at its own chain. Eight touching bases in a row (7.6" edge to edge
/// end to end) are coherent at 9" and left alone; at 6" the repair pulls the far models in until the verdict is legal.
#[test]
fn the_finish_repairs_a_skirmish_unit_to_its_6_in_chain() {
    let board = empty_board();
    let line: Vec<(f64, f64)> = (0..8).map(|i| (i as f64 * 0.033, -0.45)).collect();
    let mut nine = vec![unit(&line)];
    let before = nine[0].models.clone();
    deploy_finish_all(&mut nine, &board, &[], &[], OLD);
    assert_eq!(nine[0].models, before, "a 7.6 in spread holds the 9 in chain: nothing moves");
    let mut six = vec![unit(&line)];
    six[0].chain_in = 6.0;
    assert_eq!(settle_verdicts(&six, &[1], &[6.0], &board, &[], &[], OLD)[0].reasons(), vec!["not coherent"]);
    deploy_finish_all(&mut six, &board, &[], &[], OLD);
    let v = settle_verdicts(&six, &[1], &[6.0], &board, &[], &[], OLD);
    assert!(v[0].legal(), "the repair brings the unit inside 6 in: {:?} {v:?}", six[0].models);
}

// ---- PORT-ZONE-SHAPE: a unit placed under a phased mission's catalog zone shape (here The Raid / Last Stand's
// `centre_disc_12`: a 12" disc at the table centre) is judged and settled inside the shape, not only inside its
// bounding rectangle. GF/AoF 3.6.0: units deploy wholly within the deployment zone.

fn centre_disc() -> Vec<crate::objectives::Zone> {
    crate::objectives::zones_of_list(&serde_json::json!([{"disc": {"c": [0, 0], "r_in": 12}}]))
}

/// The disc's bounding square (world metres), the recorded zone rectangle of a unit placed under it.
fn disc_rect() -> Rect {
    Rect::new(-0.3048, -0.3048, 0.6096, 0.6096)
}

fn disc_unit(models: &[(f64, f64)]) -> SettleUnit {
    let mut u = unit(models);
    u.zone = disc_rect();
    u.shapes = centre_disc();
    u
}

/// A trio in the disc's corner region: inside the bounding square, outside the disc (centre at about 15.7" from the
/// middle). The verdict says out of zone; without the shape it would pass.
#[test]
fn a_unit_in_the_disc_rectangles_corner_is_out_of_its_zone_shape() {
    let corner = trio(0.20, 0.24);
    let v = judge(&[disc_unit(&corner)], &[2]);
    assert!(v[0].out_of_zone > 0, "outside the disc: {:?}", v[0]);
    let mut rect_only = disc_unit(&corner);
    rect_only.shapes.clear();
    assert_eq!(judge(&[rect_only], &[2])[0].out_of_zone, 0, "inside the bounding rectangle");
}

/// The finish walks a unit that left the disc back inside it as a whole (the table's shape leg, now `deployment::shapes_hold` in `deployment::resolve_deploy_overlaps_fixed`):
/// after the finish every base is inside the disc. Without the shape the finish leaves it in the corner.
#[test]
fn the_finish_walks_a_unit_back_inside_its_zone_shape() {
    let corner = trio(0.20, 0.24);
    let mut units = vec![disc_unit(&corner)];
    deploy_finish_fixed(&mut units, &[false], &empty_board(), &[], &[], OLD);
    let v = judge(&units, &[2]);
    assert_eq!(v[0].out_of_zone, 0, "back inside the disc: {:?} {:?}", units[0].models, v[0]);
    assert!(v[0].legal(), "{:?}", v[0]);
    let mut old = vec![disc_unit(&corner)];
    old[0].shapes.clear();
    deploy_finish_fixed(&mut old, &[false], &empty_board(), &[], &[], OLD);
    old[0].shapes = centre_disc();
    assert!(judge(&old, &[2])[0].out_of_zone > 0, "the rect-only finish leaves it outside the disc");
}

/// A straggler torn from its unit is re-placed by the repair inside the disc, never on a ring spot that is inside the
/// bounding rectangle but outside the disc.
#[test]
fn the_coherency_repair_keeps_a_straggler_inside_the_zone_shape() {
    // two linked bases near the disc's edge (x ~ 11"), the straggler torn 3" away inside the disc
    let mut units = vec![disc_unit(&[(0.255, 0.0), (0.255, 0.033), (0.18, -0.10)])];
    deploy_finish_fixed(&mut units, &[false], &empty_board(), &[], &[], OLD);
    let v = judge(&units, &[2]);
    assert!(v[0].coherent && v[0].out_of_zone == 0, "repaired inside the disc: {:?} {:?}", units[0].models, v[0]);
}
