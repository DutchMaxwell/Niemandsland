//! EPOCH_123_PLACE_NO_STACK: the AI's deployment spot search never stacks units. GF/AoF 3.6.0: units deploy wholly
//! within the deployment zone; models may not overlap. Below the epoch the ladder's rung 2 dropped every placed unit
//! once the zone had no spot clear of their footprint discs, so every later unit landed on the same objective-near
//! spot (aof seed 7, side 2: Peasant Levy and Peasant Longbowmen 5 mm apart).
use super::empty_board;
use crate::acts::{EPOCH_122_REDEPLOY_BOOK, EPOCH_123_PLACE_NO_STACK};
use crate::deployment::{
    deploy_base_radius_of, deploy_footprint_offsets, deploy_turn, ModelShape, Occupied, Rect, UnitSpec, NO_ROOM_RULE_TEXT,
};

fn unit(key: &str, n: usize) -> UnitSpec {
    let mut s = UnitSpec {
        key: key.into(),
        model_count: n as i64,
        model_shapes: vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 25, tough: 1, n }],
        ..UnitSpec::default()
    };
    s.base_r_m = deploy_base_radius_of(&s);
    s.footprint = deploy_footprint_offsets(n, s.base_r_m, false);
    s
}

/// The live table's way: one `deploy_turn` per unit, the side's `occupied` carried, its placed bases as `friends`.
/// Returns every unit's model positions and the trace lines.
fn deploy(units: &[UnitSpec], zone: &Rect, epoch: u32) -> (Vec<Vec<(f64, f64)>>, Vec<String>) {
    let board = empty_board();
    let objectives = [(0.6, 0.66)];
    let mut occupied: Vec<Occupied> = Vec::new();
    let mut friends: Vec<Occupied> = Vec::new();
    let (mut out, mut lines) = (Vec::new(), Vec::new());
    for (i, s) in units.iter().enumerate() {
        let (p, events) = deploy_turn(s, (i % 3) as i64 + 1, zone, None, None, &mut occupied, &friends, &[], &objectives,
            &board, epoch);
        friends.extend(p.models.iter().map(|&m| Occupied { pos: m, radius: s.base_r_m }));
        lines.extend(events.into_iter().map(|e| e.rule));
        out.push(p.models);
    }
    (out, lines)
}

/// Pairs of models of DIFFERENT units whose bases overlap (25 mm bases).
fn overlaps(units: &[Vec<(f64, f64)>]) -> usize {
    let r = 0.0125;
    let mut n = 0;
    for a in 0..units.len() {
        for b in a + 1..units.len() {
            for p in &units[a] {
                n += units[b].iter().filter(|q| ((p.0 - q.0).powi(2) + (p.1 - q.1).powi(2)).sqrt() < 2.0 * r - 1e-6).count();
            }
        }
    }
    n
}

/// The seed-7 shape: twelve units (six of 20, six of 10 models) in a 6 ft x 12 in zone. Their footprint discs do
/// not fit side by side, their bases do. At 123 no two units overlap; at 122 the old rung 2 stacks them.
#[test]
fn twelve_units_in_a_twelve_inch_zone_deploy_without_stacking_at_epoch_123_and_stack_at_epoch_122() {
    let zone = Rect::new(-0.9144, 0.3048, 1.8288, 0.3048);
    let units: Vec<UnitSpec> = (0..12).map(|i| unit(&format!("u{i}"), if i % 2 == 0 { 20 } else { 10 })).collect();
    let (new, lines) = deploy(&units, &zone, EPOCH_123_PLACE_NO_STACK);
    assert_eq!(overlaps(&new), 0, "no two units overlap at 123");
    for m in new.iter().flatten() {
        assert!(m.0.abs() <= 0.9144 && m.1 >= 0.3048 - 1e-6 && m.1 <= 0.6096 + 1e-6, "inside the zone: {m:?}");
    }
    assert!(lines.iter().all(|l| l != NO_ROOM_RULE_TEXT), "the zone has room: no 'no free spot' line");
    let (old, _) = deploy(&units, &zone, EPOCH_122_REDEPLOY_BOOK);
    assert!(overlaps(&old) > 0, "below 123 the old rung 2 stacks units");
}

/// A zone that is really too small (four units of 20 in a 12 in x 6 in zone, room for two): the unit that finds no clear spot takes
/// the spot with the fewest overlapping placed bases and says so in a trace line - never a silent stack.
#[test]
fn a_full_zone_takes_the_least_overlap_and_logs_it_at_epoch_123() {
    let zone = Rect::new(0.0, 0.3048, 0.3048, 0.1524);
    let units: Vec<UnitSpec> = (0..4).map(|i| unit(&format!("u{i}"), 20)).collect();
    let (new, lines) = deploy(&units, &zone, EPOCH_123_PLACE_NO_STACK);
    assert!(lines.iter().any(|l| l == NO_ROOM_RULE_TEXT), "the full zone is logged: {lines:?}");
    let (old, _) = deploy(&units, &zone, EPOCH_122_REDEPLOY_BOOK);
    assert!(overlaps(&new) < overlaps(&old), "fewer overlaps than the old stack: {} vs {}", overlaps(&new), overlaps(&old));
}

/// An oval cavalry row (5 models on 35x60 mm ovals - one rank, as Pledge / Vale / Errant Knights on aof seed 7) is placed coherent: every model's
/// nearest neighbour stands within 1 in base edge to base edge (GF/AoF 3.6.0 core rules p.1). Below 123 the spacing was
/// twice the bounding radius in both axes: 71.5 mm centre to centre across the 35 mm side, a 1.44 in gap.
#[test]
fn an_oval_cavalry_row_is_placed_coherent_at_epoch_123_and_torn_at_epoch_122() {
    let mut s = UnitSpec {
        key: "knights".into(),
        model_count: 5,
        model_shapes: vec![ModelShape { is_oval: true, w_mm: 35, d_mm: 60, tough: 1, n: 5 }],
        ..UnitSpec::default()
    };
    s.base_r_m = deploy_base_radius_of(&s);
    s.footprint = deploy_footprint_offsets(5, s.base_r_m, false);
    let zone = Rect::new(-0.9144, 0.3048, 1.8288, 0.3048);
    let worst_gap = |epoch: u32| -> f64 {
        let (units, _) = deploy(std::slice::from_ref(&s), &zone, epoch);
        let m = &units[0];
        // nearest neighbour, edge to edge across the 35 mm side (the row runs along x)
        m.iter()
            .map(|p| {
                m.iter()
                    .filter(|q| *q != p)
                    .map(|q| {
                        let (dx, dz) = ((p.0 - q.0).abs(), (p.1 - q.1).abs());
                        if dz < 1e-6 { dx - 0.035 } else if dx < 1e-6 { dz - 0.060 } else { f64::INFINITY }
                    })
                    .fold(f64::INFINITY, f64::min)
            })
            .fold(0.0, f64::max)
    };
    assert!(worst_gap(EPOCH_123_PLACE_NO_STACK) <= 0.0254, "coherent at 123: {:.4} m", worst_gap(EPOCH_123_PLACE_NO_STACK));
    assert!(worst_gap(EPOCH_122_REDEPLOY_BOOK) > 0.0254, "torn below 123: {:.4} m", worst_gap(EPOCH_122_REDEPLOY_BOOK));
}
