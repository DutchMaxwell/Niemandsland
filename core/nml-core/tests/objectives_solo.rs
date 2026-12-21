//! The solo opponent's own objective placement (GF / AoF Advanced Rulebook v3.6.0 p.59, GF: Firefight / AoF: Skirmish
//! Advanced Rules v3.6.1 p.56, Solo & Co-op, Objectives Set Up): on its turn the AI rolls one of six equal cells of the
//! allowed area and places the marker at the cell's centre; a centre the legality gate rejects moves toward a second
//! rolled cell just far enough to pass. Gated by `PENDING_EPOCH_SOLO_OBJECTIVE_SQUARES`.

use nml_core::acts::PENDING_EPOCH_SOLO_OBJECTIVE_SQUARES as SQUARES;
use nml_core::objectives::{self, Cells};
use serde_json::json;

fn front_line(w: f64, d: f64) -> serde_json::Value {
    let (hw, hd) = (w / 2.0, d / 2.0);
    json!({ "zones": {
        "1": [[[-hw, -hd], [hw, -hd], [hw, -hd + 12.0], [-hw, -hd + 12.0]]],
        "2": [[[-hw, hd - 12.0], [hw, hd - 12.0], [hw, hd], [-hw, hd]]],
    }})
}

fn fixture() -> serde_json::Value {
    serde_json::from_str(include_str!("fixtures/objective_layout.json")).expect("fixture parses")
}

fn fixture_cells(f: &serde_json::Value) -> Cells {
    let int = |v: &serde_json::Value| v.as_i64().or_else(|| v.as_f64().map(|x| x as i64)).unwrap();
    let pairs: Vec<((i64, i64), i32)> = f["cells"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| ((int(&c[0]), int(&c[1])), int(&c[2]) as i32))
        .collect();
    Cells::from_pairs(&pairs, int(&f["n"]))
}

/// The front-line band of a 6'x4' table (outside both 12" zones, inside the 3" edge margin) is x -33..33, z -11..11:
/// three cells along the long side, two across, numbered row by row from the AI's left. The side at -z counts from -x
/// (row 1 nearest its own edge); the side at +z is the same grid turned half a turn.
#[test]
fn the_allowed_band_splits_into_six_equal_cells() {
    let style = front_line(72.0, 48.0);
    let zones = objectives::zones_of_style(&style);
    let near = objectives::solo_square_centres(&zones, 72.0, 48.0, -1).expect("a 6x4 band");
    assert_eq!(near, [(-22, -6), (0, -6), (22, -6), (-22, 6), (0, 6), (22, 6)]);
    let far = objectives::solo_square_centres(&zones, 72.0, 48.0, 1).expect("a 6x4 band");
    assert_eq!(far, [(22, 6), (0, 6), (-22, 6), (22, -6), (0, -6), (-22, -6)]);
    // A 4'x4' skirmish table: the band is x -21..21, z -11..11, so the cells are 14" x 11" and still six.
    let skirmish = objectives::zones_of_style(&front_line(48.0, 48.0));
    let cells = objectives::solo_square_centres(&skirmish, 48.0, 48.0, -1).expect("a 4x4 band");
    assert_eq!(cells, [(-14, -6), (0, -6), (14, -6), (-14, 6), (0, 6), (14, 6)]);
}

/// The side a slot plays from: the centroid of its zone on the axis across the band.
#[test]
fn a_slot_plays_from_its_own_zone_side() {
    let style = front_line(72.0, 48.0);
    assert_eq!(objectives::solo_side_of(&style, 1), -1);
    assert_eq!(objectives::solo_side_of(&style, 2), 1);
}

/// One AI marker on an empty table lands on a cell centre, and the battle log names the rule.
#[test]
fn an_ai_marker_lands_on_a_rolled_cell_centre() {
    let style = front_line(72.0, 48.0);
    let zones = objectives::zones_of_style(&style);
    let open = Cells::from_pairs(&[], 30);
    for seed in 1..=50 {
        let lay = objectives::generate_solo(seed, &json!(1), &style, &open, 72.0, 48.0, &[1, 2], SQUARES);
        let side = objectives::solo_side_of(&style, lay.placed_by[0]);
        let centres = objectives::solo_square_centres(&zones, 72.0, 48.0, side).unwrap();
        assert_eq!(lay.positions.len(), 1, "seed {seed}");
        assert!(centres.contains(&lay.positions[0]), "seed {seed}: {:?} is no cell centre", lay.positions[0]);
        assert_eq!(lay.log.len(), 1, "seed {seed}: one line per AI marker");
        assert!(lay.log[0].contains("Solo & Co-op: Objectives Set Up"), "seed {seed}: {}", lay.log[0]);
    }
}

/// A centre the gate rejects (here an impassable cell) moves toward the second cell, one inch at a time, and stops on
/// the first spot the gate accepts.
#[test]
fn a_blocked_centre_moves_just_far_enough_toward_the_second_cell() {
    let zones = objectives::zones_of_style(&front_line(72.0, 48.0));
    // n = 30, 3" cells: inches -24..-19 on x and -6 on z sit in cells (7, 13) and (8, 13).
    let walls = Cells::from_pairs(&[((7, 13), 3), ((8, 13), 3)], 30);
    assert!(!objectives::is_legal(-22, -6, &[], &zones, &walls), "the centre is blocked");
    let spot = objectives::solo_walk((-22, -6), (0, -6), &[], &zones, &walls).expect("the walk finds a spot");
    assert_eq!(spot, (-18, -6), "the first inch past the impassable cells");
    assert!(objectives::is_legal(spot.0, spot.1, &[], &zones, &walls));
    // Nothing legal on the whole way: no spot.
    let all = Cells::from_pairs(&(0..30).flat_map(|x| (0..30).map(move |z| ((x, z), 3))).collect::<Vec<_>>(), 30);
    assert_eq!(objectives::solo_walk((-22, -6), (0, -6), &[], &zones, &all), None);
}

/// Every solo layout is legal: each marker passes the same gate a human marker is checked against.
#[test]
fn every_solo_layout_is_legal() {
    let f = fixture();
    let cells = fixture_cells(&f);
    let style = json!({ "zones": f["zones"] });
    let zones = objectives::zones_of_style(&style);
    let (w, d) = (f["table_w_in"].as_f64().unwrap(), f["table_d_in"].as_f64().unwrap());
    let mut on_centre = 0;
    for seed in 1..=200 {
        let lay = objectives::generate_solo(seed, &json!("d3+2"), &style, &cells, w, d, &[1, 2], SQUARES);
        for (i, &(x, z)) in lay.positions.iter().enumerate() {
            assert!(objectives::is_legal(x, z, &lay.positions[..i], &zones, &cells), "seed {seed} marker {i}");
            let side = objectives::solo_side_of(&style, lay.placed_by[i]);
            on_centre += objectives::solo_square_centres(&zones, w, d, side).unwrap().contains(&(x, z)) as i64;
        }
        assert_eq!(lay.log.len(), lay.positions.len(), "seed {seed}: one line per AI marker");
    }
    assert!(on_centre > 0, "no marker ever landed on a centre: the procedure never ran");
}

/// Below the epoch, and without an AI slot, the layout is the old seeded draw, byte for byte: the 250 recorded Godot
/// layouts and 200 more seeds on a front-line table.
#[test]
fn old_epochs_and_human_only_layouts_stay_byte_identical() {
    let f = fixture();
    let cells = fixture_cells(&f);
    let style = json!({ "zones": f["zones"] });
    let zones = objectives::zones_of_style(&style);
    let (w, d) = (f["table_w_in"].as_f64().unwrap(), f["table_d_in"].as_f64().unwrap());
    for c in f["cases"].as_array().unwrap() {
        let seed = c["layout_seed"].as_i64().unwrap();
        let old = objectives::generate(seed, &c["count_spec"], &zones, &cells, w, d);
        for (ai, epoch) in [(&[1i64, 2][..], SQUARES - 1), (&[][..], SQUARES)] {
            let got = objectives::generate_solo(seed, &c["count_spec"], &style, &cells, w, d, ai, epoch);
            assert_eq!(got, old, "seed {seed} ai {ai:?} epoch {epoch}");
        }
    }
    let table = front_line(72.0, 48.0);
    let open = Cells::from_pairs(&[], 30);
    let table_zones = objectives::zones_of_style(&table);
    for seed in 1..=200 {
        let old = objectives::generate(seed, &json!("d3+2"), &table_zones, &open, 72.0, 48.0);
        let got = objectives::generate_solo(seed, &json!("d3+2"), &table, &open, 72.0, 48.0, &[1, 2], SQUARES - 1);
        assert_eq!(got, old, "seed {seed}");
    }
}

/// From the epoch an AI layout differs from the old draw (the procedure runs), while the count roll, the roll-off
/// and who places which marker stay the same draws.
#[test]
fn from_the_epoch_the_ai_markers_follow_the_cells() {
    let table = front_line(72.0, 48.0);
    let open = Cells::from_pairs(&[], 30);
    let zones = objectives::zones_of_style(&table);
    let mut differs = 0;
    for seed in 1..=200 {
        let old = objectives::generate(seed, &json!("d3+2"), &zones, &open, 72.0, 48.0);
        let got = objectives::generate_solo(seed, &json!("d3+2"), &table, &open, 72.0, 48.0, &[2], SQUARES);
        assert_eq!((got.count_roll, got.first_placer, &got.placed_by), (old.count_roll, old.first_placer, &old.placed_by));
        differs += (got.positions != old.positions) as i64;
        let ai_plies = got.placed_by.iter().filter(|&&p| p == 2).count();
        assert_eq!(got.log.len(), ai_plies, "seed {seed}: a line for each AI marker, none for the human's");
    }
    assert!(differs > 150, "only {differs} of 200 layouts changed");
}
