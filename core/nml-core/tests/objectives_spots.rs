//! Mission objective-marker spots (pending epoch 270): Breakthrough / Headquarters two per side behind the
//! own front line, King of the Hill / Mosh Pit one over 9" from zones and edges, Sabotage / Demolition one
//! per side on the own front line, and Ambush's defender placing first. Below 270 the legacy layout is kept.

use nml_core::acts::PENDING_EPOCH_MARKER_SPOTS as SPOTS;
use nml_core::objectives::spots::{mission_layout, mission_spot_refusal, MISSION_SPOTS_RULE};
use nml_core::objectives::{self, Cells};
use serde_json::{json, Value};

fn missions() -> Value {
    serde_json::from_str(include_str!("../../../assets/solo/missions.json")).unwrap()
}
fn style(name: &str) -> Value {
    let cat: Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    cat["styles"][name].clone()
}
fn mission(cat: &Value, id: &str) -> Value { cat["missions"][id].clone() }
fn open() -> Cells { Cells::from_pairs(&[], 30) }
fn solid_at(x: i64, z: i64) -> Cells {
    let cell = |v: i64| (v as f64 / 3.0 + 15.0).floor() as i64;
    Cells::from_pairs(&[((cell(x), cell(z)), 3)], 30)
}
#[allow(clippy::too_many_arguments)]
fn layout(seed: i64, id: &str, m: &Value, s: &Value, cells: &Cells, ai: &[i64], defender: Option<i64>, epoch: u32) -> objectives::Layout {
    mission_layout(seed, id, m, s, cells, 72.0, 48.0, ai, defender, epoch)
}

#[test]
fn breakthrough_and_headquarters_place_two_per_side_behind_the_front() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    for id in ["breakthrough", "headquarters"] {
        let m = mission(&cat, id);
        for side in [1i64, 2] {
            let sign = if side == 1 { -1 } else { 1 };
            assert!(mission_spot_refusal(id, side, 0, 0, &[], &s, &cells, 72.0, 48.0, SPOTS).is_some(), "{id} outside own zone");
            assert!(mission_spot_refusal(id, side, 0, sign * 20, &[], &s, &cells, 72.0, 48.0, SPOTS).is_some(), "{id} 8\" behind");
            assert!(mission_spot_refusal(id, side, 0, sign * 21, &[], &s, &cells, 72.0, 48.0, SPOTS).is_some(), "{id}: exactly 9\" must be refused");
            assert_eq!(mission_spot_refusal(id, side, 0, sign * 22, &[], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: 10\" behind is legal");
        }
        let first = (0, -22);
        assert!(mission_spot_refusal(id, 1, 9, -22, &[first], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("own other"), "{id}: exactly 9\" from own other");
        assert_eq!(mission_spot_refusal(id, 1, 10, -22, &[first], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: 10\" from own other legal");
        assert_eq!(mission_spot_refusal(id, 2, 0, 22, &[first], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: the other side's marker is ignored");
        assert_eq!(mission_spot_refusal(id, 1, 0, -22, &[], &s, &solid_at(0, -22), 72.0, 48.0, SPOTS), Some("on impassable ground"));
        assert!(mission_spot_refusal(id, 1, 0, -20, &[], &s, &cells, 72.0, 48.0, SPOTS - 1).unwrap().contains("inside a deployment zone"), "{id}: below 270 the old gate applies");
        for seed in [1, 7, 42] {
            let lay = layout(seed, id, &m, &s, &cells, &[], None, SPOTS);
            assert_eq!(lay.count_roll, 4);
            assert_eq!(lay.placed_by, vec![1, 1, 2, 2], "{id} seed {seed}");
            assert_eq!(lay.positions.len(), 4, "{id} seed {seed}");
            for (i, &(x, z)) in lay.positions.iter().enumerate() {
                assert_eq!(mission_spot_refusal(id, lay.placed_by[i], x, z, &lay.positions[..i], &s, &cells, 72.0, 48.0, SPOTS), None, "{id} seed {seed} marker {i} at ({x},{z})");
            }
            assert_eq!(lay.positions, layout(seed, id, &m, &s, &cells, &[], None, SPOTS).positions, "{id} seed {seed} repeats");
            assert!(lay.log.len() == 4 && lay.log.iter().all(|line| line.starts_with(MISSION_SPOTS_RULE)), "{id} seed {seed}: {lay:?}");
        }
    }
}

#[test]
fn table_middle_requires_over_nine_from_zones_edges_and_solid_ground() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    for id in ["king_of_the_hill", "mosh_pit"] {
        let m = mission(&cat, id);
        assert_eq!(mission_spot_refusal(id, 1, 0, 0, &[], &s, &cells, 72.0, 48.0, SPOTS), None);
        assert!(mission_spot_refusal(id, 1, 0, -3, &[], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("both deployment zones"));
        assert_eq!(mission_spot_refusal(id, 1, 0, -2, &[], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: 10\" from a zone legal");
        assert!(mission_spot_refusal(id, 1, 27, 0, &[], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("table edge"));
        assert_eq!(mission_spot_refusal(id, 1, 26, 0, &[], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: 10\" from edge legal");
        assert_eq!(mission_spot_refusal(id, 1, 0, 0, &[], &s, &solid_at(0, 0), 72.0, 48.0, SPOTS), Some("on impassable ground"));
        for seed in [1, 9, 77] {
            let lay = layout(seed, id, &m, &s, &cells, &[], None, SPOTS);
            assert_eq!((lay.count_roll, lay.positions.clone()), (1, vec![(0, 0)]), "{id} seed {seed}");
            assert_eq!(lay.placed_by.len(), 1);
            assert_eq!(lay.first_placer, lay.placed_by[0]);
            assert!(lay.log[0].starts_with(MISSION_SPOTS_RULE) && lay.log[0].contains("table-centre"), "{id}: {lay:?}");
        }
    }
}

#[test]
fn sabotage_and_demolition_place_one_own_marker_on_each_front_line() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    for id in ["sabotage", "demolition"] {
        let m = mission(&cat, id);
        assert_eq!(mission_spot_refusal(id, 1, 0, -12, &[], &s, &cells, 72.0, 48.0, SPOTS), None);
        assert_eq!(mission_spot_refusal(id, 2, 0, 12, &[], &s, &cells, 72.0, 48.0, SPOTS), None);
        assert!(mission_spot_refusal(id, 1, 0, -13, &[], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("front line"));
        assert!(mission_spot_refusal(id, 2, 0, 13, &[], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("front line"));
        assert!(mission_spot_refusal(id, 1, 27, -12, &[], &s, &cells, 72.0, 48.0, SPOTS).unwrap().contains("table edge"));
        assert_eq!(mission_spot_refusal(id, 1, 26, -12, &[], &s, &cells, 72.0, 48.0, SPOTS), None, "{id}: 10\" from edge legal");
        assert_eq!(mission_spot_refusal(id, 1, 0, -12, &[], &s, &solid_at(0, -12), 72.0, 48.0, SPOTS), Some("on impassable ground"));
        let lay = layout(3, id, &m, &s, &cells, &[], None, SPOTS);
        assert_eq!((lay.count_roll, lay.positions.clone(), lay.placed_by.clone()), (2, vec![(0, -12), (0, 12)], vec![1, 2]), "{id}");
        assert_eq!(lay.log.len(), 2);
        assert!(lay.log.iter().all(|line| line.starts_with(MISSION_SPOTS_RULE) && line.contains("front-line marker")), "{id}: {lay:?}");
    }
}

#[test]
fn layout_stops_at_the_legal_prefix_and_logs_the_missing_marker() {
    let cat = missions();
    let narrow = json!({ "zones": {
        "1": [[[-4, -24], [4, -24], [4, -12], [-4, -12]]],
        "2": [[[-4, 12], [4, 12], [4, 24], [-4, 24]]],
    }});
    let m = mission(&cat, "breakthrough");
    let lay = layout(5, "breakthrough", &m, &narrow, &open(), &[], None, SPOTS);
    assert_eq!(lay.count_roll, 4);
    assert_eq!(lay.positions.len(), 1, "the first marker is placed, the second has no legal spot");
    assert_eq!(lay.placed_by, vec![1]);
    assert_eq!(mission_spot_refusal("breakthrough", 1, lay.positions[0].0, lay.positions[0].1, &[], &narrow, &open(), 72.0, 48.0, SPOTS), None);
    assert!(lay.log.last().unwrap().starts_with(MISSION_SPOTS_RULE) && lay.log.last().unwrap().contains("cannot place marker 2 of 2"), "{lay:?}");
}

#[test]
fn legacy_layouts_and_refusals_stay_identical_below_270() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    type LegacyCase = (&'static str, Vec<(i64, i64)>, Vec<i64>, i64);
    let cases: [LegacyCase; 6] = [
        ("breakthrough", vec![(0, -12), (0, 12)], vec![1, 2], 2),
        ("headquarters", vec![(0, -12), (0, 12)], vec![1, 2], 2),
        ("king_of_the_hill", vec![(0, 0)], vec![1], 1),
        ("mosh_pit", vec![(0, 0)], vec![1], 1),
        ("sabotage", vec![(0, -12), (0, 12)], vec![1, 2], 2),
        ("demolition", vec![(0, -12), (0, 12)], vec![1, 2], 2),
    ];
    for (id, positions, placed_by, count) in cases {
        let lay = layout(11, id, &mission(&cat, id), &s, &cells, &[], None, SPOTS - 1);
        assert_eq!((lay.positions, lay.placed_by, lay.count_roll, lay.first_placer), (positions, placed_by, count, 1), "{id}");
        assert!(lay.log.is_empty(), "{id}: old fixed layout has no battle-log line");
    }
    let ambush = mission(&cat, "ambush");
    let count = &ambush["markers"]["count"];
    let old = objectives::generate_solo_for(21, count, &s, &cells, 72.0, 48.0, &[], None, SPOTS - 1);
    assert_eq!(layout(21, "ambush", &ambush, &s, &cells, &[], Some(2), SPOTS - 1), old, "below 270 Ambush keeps the old layout even with a defender");
    assert!(mission_spot_refusal("breakthrough", 1, 0, -20, &[], &s, &cells, 72.0, 48.0, SPOTS - 1).unwrap().contains("inside a deployment zone"));
}

#[test]
fn ambush_defender_places_first_from_270() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    let ambush = mission(&cat, "ambush");
    for defender in [1i64, 2] {
        let lay = layout(31, "ambush", &ambush, &s, &cells, &[1, 2], Some(defender), SPOTS);
        assert!(!lay.positions.is_empty());
        assert_eq!(lay.first_placer, defender);
        assert_eq!(lay.placed_by[0], defender);
        assert!(lay.log[0].starts_with(MISSION_SPOTS_RULE) && lay.log[0].contains(&format!("player {defender} (defender) places first")), "{lay:?}");
        assert_eq!(lay.log.len(), lay.positions.len() + 1);
        for (i, &(x, z)) in lay.positions.iter().enumerate() {
            let zones = objectives::zones_of_style(&s);
            assert!(objectives::is_legal(x, z, &lay.positions[..i], &zones, &cells), "marker {i} at ({x},{z})");
        }
    }
}

#[test]
fn every_catalog_style_keeps_automatic_spots_legal() {
    let cat = missions();
    let deployments: Value = serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    let cells = open();
    for (style_id, s) in deployments["styles"].as_object().unwrap() {
        for id in ["breakthrough", "headquarters", "king_of_the_hill", "mosh_pit", "sabotage", "demolition"] {
            let lay = layout(13, id, &mission(&cat, id), s, &cells, &[], None, SPOTS);
            assert_eq!(lay.positions.len(), lay.placed_by.len(), "{style_id} {id}");
            for (i, &(x, z)) in lay.positions.iter().enumerate() {
                assert_eq!(mission_spot_refusal(id, lay.placed_by[i], x, z, &lay.positions[..i], s, &cells, 72.0, 48.0, SPOTS), None, "{style_id} {id} marker {i} at ({x},{z})");
            }
            if (id == "breakthrough" || id == "headquarters") && lay.positions.len() < 4 {
                assert!(!lay.log.is_empty(), "{style_id} {id}: a short layout must say why");
            }
        }
    }
}

#[test]
fn missions_outside_the_six_keep_their_legacy_layout_above_270() {
    let cat = missions();
    let s = style("front_line");
    let cells = open();
    for id in ["seize_ground", "domination", "the_raid", "the_rescue", "last_stand", "vip_escort", "relic_hunt", "duel"] {
        let old = layout(17, id, &mission(&cat, id), &s, &cells, &[], None, SPOTS - 1);
        let new = layout(17, id, &mission(&cat, id), &s, &cells, &[], None, SPOTS);
        assert_eq!(new, old, "{id} changed at 270");
    }
}
