//! Mission objective-marker spots (pending epoch 270): printed front lines, owners on `placed`,
//! the table's Ground, roll-off and alternating automatic layouts, and the old callers below 270.

use nml_core::acts::PENDING_EPOCH_MARKER_SPOTS as SPOTS;
use nml_core::objectives::ground::Ground;
use nml_core::objectives::spots::{front, mission_layout, mission_spot_refusal, MISSION_SPOTS_RULE, Seg};
use nml_core::objectives::{self, Cells, SOLO_OBJECTIVES_RULE};
use serde_json::{json, Value};

fn deployments() -> Value {
    serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap()
}
fn style(name: &str) -> Value {
    deployments()["styles"][name].clone()
}
fn style_on(board: &str, name: &str) -> Value {
    let cat = deployments();
    match board {
        "72x48" => cat["styles"][name].clone(),
        _ => cat["boards"][board][name].clone(),
    }
}
fn open() -> Cells {
    Cells::from_pairs(&[], 30)
}
fn solid_at(x: i64, z: i64) -> Cells {
    let cell = |v: i64| (v as f64 / 3.0 + 15.0).floor() as i64;
    Cells::from_pairs(&[((cell(x), cell(z)), 3)], 30)
}
fn empty_board() -> Value {
    json!({})
}
#[allow(clippy::too_many_arguments)] // test helper mirrors the core's signatures
fn refuse(
    id: &str,
    side: i64,
    x: i64,
    z: i64,
    placed: &[(i64, i64, i64)],
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
) -> Option<&'static str> {
    let ground = Ground::new(cells, &empty_board(), style, w, d);
    mission_spot_refusal(id, side, x, z, placed, style, &ground, w, d)
}
fn layout(
    seed: i64,
    id: &str,
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    epoch: u32,
) -> Option<objectives::Layout> {
    layout_for(seed, id, style, cells, w, d, [1, 2], None, &[], epoch)
}
#[allow(clippy::too_many_arguments)] // test helper mirrors the core's signatures
fn layout_for(
    seed: i64,
    id: &str,
    style: &Value,
    cells: &Cells,
    w: f64,
    d: f64,
    owners: [i64; 2],
    defender: Option<i64>,
    ai_slots: &[i64],
    epoch: u32,
) -> Option<objectives::Layout> {
    mission_layout(seed, id, style, cells, &empty_board(), w, d, owners, defender, ai_slots, epoch)
}
fn egap(x: i64, z: i64, w: f64, d: f64) -> f64 {
    (w / 2.0 - x as f64)
        .min(w / 2.0 + x as f64)
        .min(d / 2.0 - z as f64)
        .min(d / 2.0 + z as f64)
}
fn count_spots(id: &str, style: &Value, w: f64, d: f64, auto_edge: bool) -> usize {
    let cells = open();
    let ground = Ground::new(&cells, &empty_board(), style, w, d);
    let (wx, wz) = ((w / 2.0) as i64, (d / 2.0) as i64);
    let mut n = 0;
    for x in -wx..=wx {
        for z in -wz..=wz {
            if auto_edge && egap(x, z, w, d) < 1.0 {
                continue;
            }
            if mission_spot_refusal(id, 1, x, z, &[], style, &ground, w, d).is_none() {
                n += 1;
            }
        }
    }
    n
}
fn has_edge(got: &[Seg], a: [f64; 2], b: [f64; 2]) -> bool {
    got.iter().any(|&(p, q)| (p == a && q == b) || (p == b && q == a))
}
fn reverse_winding(s: &Value) -> Value {
    let mut out = s.clone();
    for side in ["1", "2"] {
        if let Some(zones) = out["zones"][side].as_array_mut() {
            for poly in zones.iter_mut() {
                if let Some(pts) = poly.as_array_mut() {
                    pts.reverse();
                }
            }
        }
    }
    out
}

#[test]
fn front_is_the_zone_border_inside_the_table() {
    let opp = style("opposing_forces");
    let got = front(&opp, 1, 72.0, 48.0);
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(has_edge(&got, [12.0, -24.0], [12.0, 0.0]), "{got:?}");
    assert!(has_edge(&got, [12.0, 0.0], [36.0, 0.0]), "{got:?}");

    let gw = style_on("48x48", "ground_war");
    let got = front(&gw, 1, 48.0, 48.0);
    assert_eq!(got.len(), 4, "{got:?}");
    for (a, b) in [
        ([0.0, -24.0], [0.0, -12.0]),
        ([0.0, -12.0], [12.0, -12.0]),
        ([12.0, -12.0], [12.0, 0.0]),
        ([12.0, 0.0], [24.0, 0.0]),
    ] {
        assert!(has_edge(&got, a, b), "missing {a:?}..{b:?} in {got:?}");
    }

    let reversed = reverse_winding(&opp);
    assert_eq!(front(&opp, 1, 72.0, 48.0), front(&reversed, 1, 72.0, 48.0), "winding changes the front");

    let whole = json!({ "zones": { "1": [[[-36, -24], [36, -24], [36, -12], [-36, -12]]] } });
    let split = json!({ "zones": { "1": [
        [[-36, -24], [0, -24], [0, -12], [-36, -12]],
        [[0, -24], [36, -24], [36, -12], [0, -12]],
    ] } });
    assert_eq!(front(&whole, 1, 72.0, 48.0), front(&split, 1, 72.0, 48.0), "split strip answers like the whole strip");
}

#[test]
fn spots_on_the_front_line_match_the_named_cases() {
    let opp = style("opposing_forces");
    let cells = open();
    assert_eq!(refuse("sabotage", 1, 22, 0, &[], &opp, &cells, 72.0, 48.0), None, "opposing_forces Sabotage (22,0)");
    assert!(
        refuse("breakthrough", 1, 22, -1, &[], &opp, &cells, 72.0, 48.0).unwrap().contains("behind"),
        "opposing_forces Breakthrough (22,-1)"
    );
    let gw = style_on("48x48", "ground_war");
    assert_eq!(refuse("sabotage", 1, 0, -13, &[], &gw, &cells, 48.0, 48.0), None, "ground_war Sabotage (0,-13)");
}

#[test]
fn automatic_and_sabotage_spot_counts_match_the_lead_numbers() {
    let styles = ["front_line", "ground_war", "side_battle", "disordered", "spearhead", "opposing_forces"];
    let want_auto = [
        ("72x48", 72.0, 48.0, [142usize, 658, 323, 228, 121, 196]),
        ("48x48", 48.0, 48.0, [94usize, 79, 117, 110, 3, 28]),
    ];
    let want_line = [
        ("72x48", 72.0, 48.0, [53usize, 29, 34, 24, 29, 29]),
        ("48x48", 48.0, 48.0, [29usize, 29, 16, 10, 15, 17]),
    ];
    for ((board, w, d, want), (_, _, _, line)) in want_auto.into_iter().zip(want_line) {
        for (i, name) in styles.iter().enumerate() {
            let s = style_on(board, name);
            assert_eq!(
                count_spots("breakthrough", &s, w, d, true),
                want[i],
                "{board} {name} automatic Breakthrough spots"
            );
            assert_eq!(
                count_spots("sabotage", &s, w, d, false),
                line[i],
                "{board} {name} Sabotage spots on the line"
            );
        }
    }
}

#[test]
fn own_other_marker_asks_the_owner_not_the_zone() {
    let s = style("front_line");
    let cells = open();
    assert!(
        refuse("breakthrough", 1, 5, -22, &[(0, -22, 1)], &s, &cells, 72.0, 48.0).unwrap().contains("own other"),
        "own marker on the boundary is still own"
    );
    assert_eq!(
        refuse("breakthrough", 1, 5, -22, &[(0, -22, 2)], &s, &cells, 72.0, 48.0),
        None,
        "the other side's marker is ignored"
    );

    let touching = json!({ "zones": {
        "1": [[[-36, -24], [0, -24], [0, -12], [-36, -12]]],
        "2": [[[0, -24], [36, -24], [36, -12], [0, -12]]],
    }});
    assert_eq!(
        refuse("breakthrough", 2, 15, -22, &[(7, -22, 1)], &touching, &cells, 72.0, 48.0),
        None,
        "owner 1's marker lies in player 2's zone, but is not player 2's own"
    );
    assert!(
        refuse("breakthrough", 2, 15, -22, &[(7, -22, 2)], &touching, &cells, 72.0, 48.0)
            .unwrap()
            .contains("own other"),
        "player 2's own marker is answered"
    );
}

#[test]
fn blocked_ground_is_the_tables_ground() {
    let s = style("front_line");
    let cells = open();
    assert_eq!(
        refuse("king_of_the_hill", 1, 0, 0, &[], &s, &solid_at(0, 0), 72.0, 48.0),
        Some("solid terrain"),
        "container touching the centre blocks both sides"
    );
    let board = |level: [f64; 2], solid: &[u16], overhead: &[u16]| {
        json!({
            "tiers": { "nx": 2, "nz": 1, "cell_in": 3.0, "level_in": level },
            "solid_cells": solid,
            "overhead_cells": overhead,
        })
    };
    let ground = |b: &Value| Ground::new(&cells, b, &s, 72.0, 48.0);
    assert_eq!(ground(&board([6.0, 0.0], &[], &[])).blocked_at(-1.0, 0.0), Some("raised terrain"));
    assert_eq!(ground(&board([0.0, 0.0], &[], &[0])).blocked_at(-1.0, 0.0), Some("overhead terrain"));
    assert_eq!(ground(&board([0.0, 0.0], &[1], &[])).blocked_at(1.0, 0.0), Some("solid terrain"));
    assert_eq!(ground(&board([0.0, 0.0], &[1], &[])).blocked_at(0.0, 0.0), Some("solid terrain"), "the seam blocks both sides");
    let raised = board([6.0, 0.0], &[], &[]);
    let g = Ground::new(&cells, &raised, &s, 72.0, 48.0);
    assert!(mission_spot_refusal("king_of_the_hill", 1, 0, 0, &[], &s, &g, 72.0, 48.0).is_some());
}

#[test]
fn printed_layouts_roll_off_and_alternate_with_one_inch_margin() {
    let s = style("front_line");
    let cells = open();
    for seed in [1, 7, 42] {
        let lay = layout(seed, "breakthrough", &s, &cells, 72.0, 48.0, SPOTS).unwrap();
        assert_eq!(lay.count_roll, 4, "seed {seed}");
        assert_eq!(lay.edge_margin_in, 1, "seed {seed}");
        assert_eq!(lay.positions.len(), 4, "seed {seed}: {lay:?}");
        let other = 3 - lay.first_placer;
        assert_eq!(lay.placed_by, vec![lay.first_placer, other, lay.first_placer, other], "seed {seed}");
        assert_eq!(lay.log.len(), 4, "seed {seed}");
        let ground = Ground::new(&cells, &empty_board(), &s, 72.0, 48.0);
        for (i, &(x, z)) in lay.positions.iter().enumerate() {
            let placed: Vec<(i64, i64, i64)> =
                lay.positions[..i].iter().zip(lay.placed_by.iter()).map(|(&(px, pz), &o)| (px, pz, o)).collect();
            assert_eq!(
                mission_spot_refusal("breakthrough", lay.placed_by[i], x, z, &placed, &s, &ground, 72.0, 48.0),
                None,
                "seed {seed} marker {i} at ({x},{z})"
            );
            assert!(lay.log[i].starts_with(MISSION_SPOTS_RULE), "seed {seed}: {}", lay.log[i]);
        }
    }
    for seed in [1, 7, 42] {
        let lay = layout(seed, "sabotage", &s, &cells, 72.0, 48.0, SPOTS).unwrap();
        assert_eq!((lay.count_roll, lay.edge_margin_in), (2, 1), "seed {seed}");
        assert_eq!(lay.positions.len(), 2, "seed {seed}: {lay:?}");
        assert_eq!(lay.placed_by, vec![lay.first_placer, 3 - lay.first_placer], "seed {seed}");
        assert_eq!(lay.log.len(), 2, "seed {seed}");
    }
    let short = style_on("48x48", "spearhead");
    let lay = layout(1, "breakthrough", &short, &cells, 48.0, 48.0, SPOTS).unwrap();
    assert_eq!(lay.positions.len(), 2, "{lay:?}");
    assert_eq!(lay.placed_by.iter().filter(|&&p| p == 1).count(), 1, "{lay:?}");
    assert_eq!(lay.placed_by.iter().filter(|&&p| p == 2).count(), 1, "{lay:?}");
    assert_eq!(lay.log.iter().filter(|line| line.contains("cannot place marker 2 of 2")).count(), 2, "{lay:?}");
    let hill = layout(3, "king_of_the_hill", &s, &cells, 72.0, 48.0, SPOTS).unwrap();
    assert_eq!((hill.count_roll, hill.edge_margin_in), (1, 1));
    assert_eq!(hill.positions, vec![(0, 0)]);
    assert_eq!(hill.placed_by, vec![hill.first_placer]);
}

#[test]
fn below_270_and_other_missions_are_not_mine() {
    let s = style("front_line");
    let cells = open();
    for id in [
        "breakthrough",
        "headquarters",
        "king_of_the_hill",
        "mosh_pit",
        "sabotage",
        "demolition",
    ] {
        assert!(layout(11, id, &s, &cells, 72.0, 48.0, SPOTS - 1).is_none(), "{id} below 270");
        assert!(layout(11, id, &s, &cells, 72.0, 48.0, SPOTS).is_some(), "{id} at 270");
    }
    for id in ["seize_ground", "domination", "the_raid", "duel", "relic_hunt"] {
        assert!(layout(11, id, &s, &cells, 72.0, 48.0, SPOTS).is_none(), "{id} is not a printed-marker mission");
    }
    assert!(layout(11, "ambush", &s, &cells, 72.0, 48.0, SPOTS - 1).is_none(), "ambush below 270");
    assert!(layout(11, "ambush", &s, &cells, 72.0, 48.0, SPOTS).is_some(), "ambush at 270");
}

#[test]
fn old_callers_below_270_keep_the_written_main_values() {
    let f: Value = serde_json::from_str(include_str!("fixtures/objective_layout.json")).unwrap();
    let int = |v: &Value| v.as_i64().or_else(|| v.as_f64().map(|x| x as i64)).unwrap();
    let pairs: Vec<((i64, i64), i32)> = f["cells"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| ((int(&c[0]), int(&c[1])), int(&c[2]) as i32))
        .collect();
    let cells = Cells::from_pairs(&pairs, int(&f["n"]));
    let s = json!({ "zones": f["zones"] });
    let (w, d) = (f["table_w_in"].as_f64().unwrap(), f["table_d_in"].as_f64().unwrap());
    let lay = objectives::generate_solo_for(
        20260710, &json!("d3+2"), &s, &cells, w, d, &[], None, Some(2), SPOTS - 1,
    );
    assert_eq!(lay.count_roll, 5);
    assert_eq!(lay.first_placer, 1);
    assert_eq!(lay.edge_margin_in, 3);
    assert_eq!(lay.placed_by, vec![1, 2, 1, 2, 1]);
    assert_eq!(lay.positions, vec![(-24, 2), (-8, 2), (-23, -7), (22, -4), (-18, 11)]);
    let old = objectives::generate_solo(20260710, &json!("d3+2"), &s, &cells, w, d, &[], SPOTS - 1);
    assert_eq!(lay, old, "forced_first is ignored below 270");
}


#[test]
fn ambush_defender_places_first_from_270_with_the_marker_log() {
    let s = style("front_line");
    let cells = open();
    for defender in [1i64, 2] {
        let lay = objectives::generate_solo_for(31, &json!("d3+0"), &s, &cells, 72.0, 48.0, &[1, 2], None, Some(defender), SPOTS);
        assert_eq!((lay.first_placer, lay.placed_by[0]), (defender, defender));
        assert_eq!(lay.defender_line, format!("{MISSION_SPOTS_RULE}: player {defender} (defender) places first"));
        assert_eq!(lay.log.len(), lay.positions.len());
        assert!(lay.log.iter().all(|line| line.starts_with(SOLO_OBJECTIVES_RULE)), "{:?}", lay.log);
        let mut adjusted = lay.clone();
        Ground::new(&cells, &empty_board(), &s, 72.0, 48.0).adjust_layout(&mut adjusted, &[1, 2]);
        assert_eq!(adjusted.defender_line, lay.defender_line);
        assert_eq!(adjusted.log.len(), adjusted.positions.len());
    }
}

#[test]
fn owners_name_the_player_that_placed_each_marker() {
    let s = style("front_line");
    let cells = open();
    let owners = [7, 9];
    let sabotage = layout_for(4, "sabotage", &s, &cells, 72.0, 48.0, owners, None, &[], SPOTS).unwrap();
    assert_eq!(sabotage.placed_by, vec![9, 7]);
    assert_eq!(sabotage.positions.iter().map(|&(_, z)| z > 0).collect::<Vec<_>>(), vec![true, false]);
    let breakthrough = layout_for(1, "breakthrough", &s, &cells, 72.0, 48.0, owners, None, &[], SPOTS).unwrap();
    assert_eq!(breakthrough.placed_by, vec![7, 9, 7, 9]);
    for (i, &(_, z)) in breakthrough.positions.iter().enumerate() {
        assert_eq!(z < 0, breakthrough.placed_by[i] == 7, "marker {i}");
    }
    let hill = layout_for(3, "king_of_the_hill", &s, &cells, 72.0, 48.0, owners, None, &[], SPOTS).unwrap();
    assert_eq!(hill.positions, vec![(0, 0)]);
    assert!(owners.contains(&hill.placed_by[0]));
    assert!(hill.log[0].contains(&format!("player {} places the table-centre marker", hill.placed_by[0])));
    let ambush = layout_for(31, "ambush", &s, &cells, 72.0, 48.0, [2, 1], Some(1), &[1], SPOTS).unwrap();
    assert_eq!((ambush.first_placer, ambush.placed_by[0]), (1, 1));
    assert_eq!(ambush.defender_line, format!("{MISSION_SPOTS_RULE}: player 1 (defender) places first"));
    assert_eq!(ambush.log.len(), ambush.placed_by.iter().filter(|&&p| p == 1).count());
}


fn neutral_band_cells(open: Option<(i64, i64)>) -> Cells {
    let mut pairs = Vec::new();
    for x in 0..30 {
        for z in 11..19 {
            if open != Some((x, z)) {
                pairs.push(((x, z), 3));
            }
        }
    }
    Cells::from_pairs(&pairs, 30)
}

#[test]
fn ground_refusal_keeps_its_log_line_below_270_and_at_270() {
    let s = style("front_line");
    let cells = neutral_band_cells(Some((26, 15)));
    let refusal = "Objective #1 not placed (solid terrain): no legal ground left.";
    for epoch in [SPOTS - 1, SPOTS] {
        let mut lay = objectives::generate_solo_for(
            31, &json!("d3+0"), &s, &cells, 72.0, 48.0, &[], None, Some(2), epoch,
        );
        Ground::new(&cells, &empty_board(), &s, 72.0, 48.0).adjust_layout(&mut lay, &[]);
        assert!(lay.positions.is_empty(), "epoch {epoch}: {lay:?}");
        assert_eq!(lay.log, vec![refusal.to_string()], "epoch {epoch}: {lay:?}");
        if epoch < SPOTS {
            assert_eq!(lay.defender_line, "");
        } else {
            assert_eq!(lay.defender_line, format!("{MISSION_SPOTS_RULE}: player 2 (defender) places first"));
        }
    }
}

#[test]
fn ambush_at_270_says_when_no_legal_spot_is_left_at_all() {
    let s = style("front_line");
    let cells = neutral_band_cells(None);
    let lay = layout_for(31, "ambush", &s, &cells, 72.0, 48.0, [1, 2], Some(2), &[], SPOTS).unwrap();
    assert!(lay.positions.is_empty(), "{lay:?}");
    assert_eq!(lay.log.len(), 1, "{lay:?}");
    assert!(lay.log[0].contains("no legal spot left"), "{:?}", lay.log);
    let below = objectives::generate_solo_for(
        31, &json!("d3+0"), &s, &cells, 72.0, 48.0, &[], None, Some(2), SPOTS - 1,
    );
    assert!(below.log.is_empty(), "below 270 the line stays away: {:?}", below.log);
}
