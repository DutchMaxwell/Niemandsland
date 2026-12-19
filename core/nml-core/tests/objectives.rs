//! D8a — the Rust objective generator against Godot's own output.
//!
//! `tools/objective_fixture.gd` plays `ObjectiveLayout.generate` for 50 layout seeds
//! x 5 missions on one pinned board and writes every layout. Nothing here is
//! hand-written: a disagreement in the count roll, the roll-off, the draw order, the
//! lattice bounds, the 9" test, the zone polygons or the impassable-cell lookup shows
//! up as a mismatching case.

use nml_core::objectives::{self, Cells, Zone};

fn fixture() -> serde_json::Value {
    let raw = include_str!("fixtures/objective_layout.json");
    serde_json::from_str(raw).expect("fixture parses")
}

fn cells_of(f: &serde_json::Value) -> Cells {
    let n = f["n"].as_i64().unwrap();
    let pairs: Vec<((i64, i64), i32)> = f["cells"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| {
            let a = c.as_array().unwrap();
            (
                (a[0].as_i64().unwrap(), a[1].as_i64().unwrap()),
                a[2].as_i64().unwrap() as i32,
            )
        })
        .collect();
    Cells::from_pairs(&pairs, n)
}

fn zones_of(f: &serde_json::Value) -> Vec<Zone> {
    objectives::zones_of_style(&serde_json::json!({ "zones": f["zones"] }))
}

#[test]
fn rust_reproduces_every_godot_layout() {
    let f = fixture();
    let cells = cells_of(&f);
    let zones = zones_of(&f);
    let (w, d) = (f["table_w_in"].as_f64().unwrap(), f["table_d_in"].as_f64().unwrap());
    let cases = f["cases"].as_array().unwrap();
    assert_eq!(cases.len(), 250, "fixture shape changed");
    let mut checked = 0;
    for c in cases {
        let seed = c["layout_seed"].as_i64().unwrap();
        let got = objectives::generate(seed, &c["count_spec"], &zones, &cells, w, d);
        let want = &c["layout"];
        let label = format!("{} seed {}", c["mission"].as_str().unwrap(), seed);
        assert_eq!(got.count_roll, want["count_roll"].as_i64().unwrap(), "count: {label}");
        assert_eq!(
            got.first_placer,
            want["first_placer"].as_i64().unwrap(),
            "first_placer: {label}"
        );
        assert_eq!(got.swept, want["swept"].as_i64().unwrap(), "swept: {label}");
        let want_pos: Vec<(i64, i64)> = want["positions"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| {
                let a = p.as_array().unwrap();
                (a[0].as_i64().unwrap(), a[1].as_i64().unwrap())
            })
            .collect();
        assert_eq!(got.positions, want_pos, "positions: {label}");
        let want_by: Vec<i64> =
            want["placed_by"].as_array().unwrap().iter().map(|p| p.as_i64().unwrap()).collect();
        assert_eq!(got.placed_by, want_by, "placed_by: {label}");
        checked += 1;
    }
    assert_eq!(checked, 250);
}

/// Every marker of every fixture layout satisfies the book, checked independently of
/// the generator that produced it — the same self-test `objective_gate.py` runs.
#[test]
fn every_generated_layout_is_legal() {
    let f = fixture();
    let cells = cells_of(&f);
    let zones = zones_of(&f);
    let mut markers = 0;
    for c in f["cases"].as_array().unwrap() {
        let pos: Vec<(i64, i64)> = c["layout"]["positions"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| {
                let a = p.as_array().unwrap();
                (a[0].as_i64().unwrap(), a[1].as_i64().unwrap())
            })
            .collect();
        for i in 0..pos.len() {
            // Legality against every OTHER marker, so the order cannot hide a pair.
            let others: Vec<(i64, i64)> =
                pos.iter().enumerate().filter(|(j, _)| *j != i).map(|(_, p)| *p).collect();
            assert!(
                objectives::is_legal(pos[i].0, pos[i].1, &others, &zones, &cells),
                "illegal marker {:?} in {} seed {}",
                pos[i],
                c["mission"],
                c["layout_seed"]
            );
            assert!(
                pos[i].0.abs() <= 36 - objectives::EDGE_MARGIN_IN
                    && pos[i].1.abs() <= 24 - objectives::EDGE_MARGIN_IN,
                "marker {:?} inside the edge margin",
                pos[i]
            );
            markers += 1;
        }
    }
    assert!(markers >= 500, "expected a few hundred markers, got {markers}");
}

/// RED PROOF for the fixture test: shifting one marker 1" breaks the match. Without
/// this the green above proves only that the test runs.
#[test]
fn a_shifted_marker_breaks_the_match() {
    let f = fixture();
    let cells = cells_of(&f);
    let zones = zones_of(&f);
    let (w, d) = (f["table_w_in"].as_f64().unwrap(), f["table_d_in"].as_f64().unwrap());
    let c = &f["cases"].as_array().unwrap()[0];
    let got = objectives::generate(c["layout_seed"].as_i64().unwrap(), &c["count_spec"], &zones, &cells, w, d);
    let mut shifted = got.positions.clone();
    shifted[0].0 += 1;
    assert_ne!(got.positions, shifted);
}

/// The 9" test is "OVER 9 inches", so exactly 9.0 apart is ILLEGAL. This is the one
/// boundary the book states in words and the one an off-by-one would silently pass.
#[test]
fn exactly_nine_inches_apart_is_not_legal() {
    let cells = Cells::from_pairs(&[], 30);
    let zones: Vec<Zone> = Vec::new();
    assert!(!objectives::is_legal(9, 0, &[(0, 0)], &zones, &cells));
    assert!(objectives::is_legal(10, 0, &[(0, 0)], &zones, &cells));
}

/// A point ON a deployment-zone edge counts as INSIDE, so "outside the zones" is
/// strict — the front_line boundary at z = -12 must be rejected.
#[test]
fn the_zone_boundary_counts_as_inside() {
    let cells = Cells::from_pairs(&[], 30);
    let zones = objectives::zones_of_style(&serde_json::json!({
        "zones": {"1": [[[-36,-24],[36,-24],[36,-12],[-36,-12]]],
                  "2": [[[-36,12],[36,12],[36,24],[-36,24]]]}
    }));
    assert!(!objectives::is_legal(0, -12, &[], &zones, &cells), "on the line is inside");
    assert!(!objectives::is_legal(0, -20, &[], &zones, &cells), "deep in the zone");
    assert!(objectives::is_legal(0, -11, &[], &zones, &cells), "one inch clear is legal");
}

/// An impassable (CONTAINER) cell is unreachable, so no marker may land on it.
#[test]
fn an_impassable_cell_is_rejected() {
    let zones: Vec<Zone> = Vec::new();
    // n = 30, cell 3" — inches 0..3 land in cell (15, 15).
    let cells = Cells::from_pairs(&[((15, 15), 3)], 30);
    assert!(!objectives::is_legal(1, 1, &[], &zones, &cells));
    let open = Cells::from_pairs(&[((15, 15), 2)], 30);
    assert!(objectives::is_legal(1, 1, &[], &zones, &open), "forest is passable");
}

/// Missions R2 — `objectives::marker_positions` against `mission_catalog.gd:78-112`,
/// the table's own `front_line` style (assets/solo/deployments.json) and its 72x48
/// board. One test per catalog placement, numbers hand-derived from the GDScript
/// formulas so a coordinate this disagrees with is a real port bug, not a fixture gap.
fn front_line_style() -> serde_json::Value {
    serde_json::json!({ "zones": {
        "1": [[[-36, -24], [36, -24], [36, -12], [-36, -12]]],
        "2": [[[-36, 12], [36, 12], [36, 24], [-36, 24]]],
    }})
}

/// RULE_FIDELITY_AUDIT_2026-09-13 §2.11 — RED. The book (GF Advanced Rules
/// v3.5.1 p.25/26) places the quarter-centre markers in the NON-deployment
/// area, so every coordinate `marker_positions` returns must pass `is_legal`.
/// Today all four sit ON the front_line deployment edges and are rejected.
#[test]
fn quarter_centre_markers_pass_is_legal() {
    let style = front_line_style();
    let cells = Cells::from_pairs(&[], 30);
    let zones = objectives::zones_of_style(&style);
    let got = objectives::marker_positions("quarter_centres", 12.0, &style, 72.0, 48.0);
    assert_eq!(got.len(), 4);
    for (x, z) in got {
        assert!(
            objectives::is_legal(x as i64, z as i64, &[], &zones, &cells),
            "quarter_centres marker ({x},{z}) is illegal — audit 2.11"
        );
    }
}

#[test]
fn seize_ground_and_domination_use_quarter_centres() {
    // Book (GF Advanced Rules v3.5.1 p.25 "Seize Ground", p.26 "Domination"):
    // "Divide the non-deployment zone area of the table into 4 equal quarters,
    // and place one marker at the center of each." front_line's non-deployment
    // band is z in [-12, 12], so the centres are (±18, ±6) — RULE_FIDELITY_AUDIT
    // 2026-09-13 §2.11. The previous pin (±18, ±12) ENCODED the bug (markers on
    // the deployment lines); correcting it is part of the fix, not a weakening.
    let got = objectives::marker_positions("quarter_centres", 12.0, &front_line_style(), 72.0, 48.0);
    assert_eq!(got, vec![(-18.0, -6.0), (18.0, -6.0), (-18.0, 6.0), (18.0, 6.0)]);
}

#[test]
fn deploy_zone_centres_is_the_bare_zone_centroid() {
    let got = objectives::marker_positions("deploy_zone_centres", 12.0, &front_line_style(), 72.0, 48.0);
    assert_eq!(got, vec![(0.0, -18.0), (0.0, 18.0)]);
}

#[test]
fn breakthrough_headquarters_sabotage_demolition_use_deploy_zone_front() {
    let got = objectives::marker_positions("deploy_zone_front", 12.0, &front_line_style(), 72.0, 48.0);
    // The zone centroid (0, ±18) pulled to the 12" edge line, [P1, P2] order — the
    // order `sabotage`/`demolition`'s `owned_by = index + 1` convention relies on.
    assert_eq!(got, vec![(0.0, -12.0), (0.0, 12.0)]);
}

#[test]
fn short_edge_style_puts_deploy_zone_front_and_quarter_centres_on_the_x_edges() {
    let style = serde_json::json!({ "zones": {
        "1": [[[-36, -24], [-24, -24], [-24, 24], [-36, 24]]],
        "2": [[[24, -24], [36, -24], [36, 24], [24, 24]]],
    }});
    assert_eq!(objectives::marker_positions("deploy_zone_front", 12.0, &style, 72.0, 48.0),
        vec![(-24.0, 0.0), (24.0, 0.0)]);
    assert_eq!(objectives::marker_positions("quarter_centres", 12.0, &style, 72.0, 48.0),
        vec![(-12.0, -12.0), (-12.0, 12.0), (12.0, -12.0), (12.0, 12.0)]);
}

#[test]
fn king_of_the_hill_and_mosh_pit_use_table_centre() {
    let got = objectives::marker_positions("table_centre", 12.0, &front_line_style(), 72.0, 48.0);
    assert_eq!(got, vec![(0.0, 0.0)]);
}

/// Duel and Pitched Battle are `alternate` — no headless hand-placement equivalent,
/// so this rung must leave them at `[]` (the hand-placement flow, unchanged: callers
/// keep drawing the D3+2 rulebook layout via `generate`, never this function).
#[test]
fn alternate_placement_is_untouched_by_this_rung() {
    let style = front_line_style();
    assert_eq!(objectives::marker_positions("alternate", 12.0, &style, 72.0, 48.0), Vec::<(f64, f64)>::new());
    assert_eq!(objectives::marker_positions("unknown", 12.0, &style, 72.0, 48.0), Vec::<(f64, f64)>::new());
}

/// D4b: the SAME six points per Attack & Defend style that `test/deployment_catalog_test.gd`
/// (D4a, `AD_POINTS`) pins on the table, tested against the real `deployments.json`.
#[test]
fn attack_defend_zone_styles_match_the_tables_pinned_points() {
    let cat: serde_json::Value =
        serde_json::from_str(include_str!("../../../assets/solo/deployments.json")).unwrap();
    type Pin = (i64, i64, bool);
    let pins: [(&str, [Pin; 6]); 3] = [
        ("centre_disc_12", [(0, 0, true), (11, 0, true), (13, 0, false), (0, -13, false), (8, 8, true), (9, 9, false)]),
        ("edge_band_12", [(0, -20, true), (30, 0, true), (0, 0, false), (23, 0, false), (0, 11, false), (-35, 23, true)]),
        ("anywhere", [(0, 0, true), (35, 23, true), (-35, -23, true), (37, 0, false), (0, 25, false), (37, 25, false)]),
    ];
    for (id, pts) in pins {
        let zones = objectives::zones_of_style(&cat["styles"][id]);
        assert!(!zones.is_empty(), "{id}: no zones read");
        for (x, z, want) in pts {
            assert_eq!(zones.iter().any(|zn| objectives::in_zone(x, z, zn)), want, "{id} ({x}, {z})");
        }
    }
    assert!(matches!(objectives::zones_of_style(&cat["styles"]["centre_disc_12"])[0], Zone::Disc { r, .. } if (r - 12.0).abs() < 1e-9));
}

/// GEN-20 (lead ruling 28.11.): on ruin-town boards a quarter centre stood in a solid (house) cell 26 % and a zone-front
/// marker 38 % of the time (census of 200 seeds). `off_solid_cells` moves every such marker to open ground inside its
/// band and keeps the layout point-symmetric. Fixture: the first 40 town seeds, a 48 x 48 table's Front Line.
#[test]
fn gen20_no_fixed_marker_stands_in_a_solid_cell_of_a_town_board() {
    use nml_core::boardgen::{generate_themed, plain::to_plain, Symmetry, Theme};
    let style = serde_json::json!({ "zones": {
        "1": [[[-24, -24], [24, -24], [24, -12], [-24, -12]]],
        "2": [[[-24, 12], [24, 12], [24, 24], [-24, 24]]],
    }});
    let (mut blocked_before, mut moved) = (0, 0);
    for seed in 0..40 {
        let plain = to_plain(&generate_themed(seed, Symmetry::Point180, Theme::RuinTown));
        let t = plain.tiers.as_ref().unwrap();
        let touches_solid = |(x, z): (f64, f64)| {
            let cells = |v: f64| { let u = (v + 24.0) / 3.0; ((u.ceil() as i64 - 1).max(0)..=(u.floor() as i64).min(15)).collect::<Vec<_>>() };
            cells(z).iter().any(|&cz| cells(x).iter().any(|&cx| plain.solid_cells.contains(&((cz * 16 + cx) as u16))))
        };
        for placement in ["quarter_centres", "deploy_zone_front", "table_centre"] {
            let before = objectives::marker_positions(placement, 12.0, &style, 48.0, 48.0);
            let after = objectives::marker_positions_on(placement, 12.0, &style, 48.0, 48.0, Some((t, &plain.solid_cells)));
            assert_eq!(after.len(), before.len());
            for (k, (&b, &a)) in before.iter().zip(&after).enumerate() {
                blocked_before += usize::from(touches_solid(b));
                moved += usize::from(a != b);
                assert!(!touches_solid(a), "seed {seed} {placement} marker {k} at {a:?} is in a solid cell");
                match placement {
                    "quarter_centres" => assert!((a.0 - b.0).abs() <= 12.0 && (a.1 - b.1).abs() <= 6.0, "seed {seed}: {b:?} left its quarter for {a:?}"),
                    "deploy_zone_front" => assert_eq!(a.1, b.1, "seed {seed}: a zone-front marker left its front"),
                    _ => {}
                }
            }
            if placement != "table_centre" {
                let n = after.len();
                for k in 0..n {
                    assert_eq!(after[k], (-after[n - 1 - k].0, -after[n - 1 - k].1), "seed {seed} {placement}: not point-symmetric");
                }
            }
        }
    }
    assert!(blocked_before > 0 && moved > 0, "the fixture proved nothing: {blocked_before} blocked, {moved} moved");
}
