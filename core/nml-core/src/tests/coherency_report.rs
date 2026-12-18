//! Ported from test/coherency_checker_test.gd (same positions, same expectations). Bases are 0 mm wide there, so
//! edge to edge equals centre to centre; heights are the node's y in metres, here in inches.

use super::*;

const M2IN: f64 = 1.0 / 0.0254;

fn at(x_in: f64, y_in: f64) -> Base {
    Base {
        c: [x_in, 0.0],
        y_in,
        r: 0.0,
        shape: BaseShape::Round,
    }
}

fn line(n: usize, step_in: f64) -> Vec<Base> {
    (0..n).map(|i| at(i as f64 * step_in, 0.0)).collect()
}

fn report(bases: &[Base]) -> Report {
    unit_report(bases, 9.0, 0.0)
}

#[test]
fn a_single_model_is_always_coherent() {
    assert!(report(&[at(0.0, 0.0)]).valid);
}

#[test]
fn two_models_within_one_inch_are_coherent() {
    assert!(report(&[at(0.0, 0.0), at(0.8, 0.0)]).valid);
}

#[test]
fn two_models_beyond_one_inch_break_coherency_and_name_the_nearest() {
    let r = report(&[at(0.0, 0.0), at(2.0, 0.0)]);
    assert!(!r.valid);
    assert_eq!(r.isolated.len(), 1);
    assert_eq!(
        r.isolated[0].i, 1,
        "tie of two one-model groups: the group holding model 0 is the chain"
    );
    assert_eq!(r.main_pick, "tie_first_model");
    assert_eq!(r.isolated[0].nearest, Some(0));
    assert!((r.isolated[0].gap_in - 2.0).abs() < 0.05);
}

#[test]
fn a_chain_of_three_is_coherent() {
    assert!(report(&line(3, 0.8)).valid);
}

#[test]
fn two_clusters_flag_the_smaller_one() {
    let r = report(&[
        at(0.0, 0.0),
        at(0.5, 0.0),
        at(1.0, 0.0),
        at(5.0, 0.0),
        at(5.5, 0.0),
    ]);
    assert!(!r.valid);
    let mut flagged: Vec<usize> = r.isolated.iter().map(|x| x.i).collect();
    flagged.sort();
    assert_eq!(flagged, vec![3, 4]);
    assert_eq!(r.main_pick, "largest");
}

#[test]
fn the_largest_group_wins_even_without_model_zero() {
    let r = report(&[at(0.0, 0.0), at(5.0, 0.0), at(5.5, 0.0)]);
    assert_eq!(r.isolated.iter().map(|x| x.i).collect::<Vec<_>>(), vec![0]);
    assert_eq!(r.main_pick, "largest");
}

#[test]
fn a_connected_chain_over_nine_inches_is_flagged_as_spread_only() {
    let r = report(&line(11, 0.95));
    assert!(!r.valid);
    assert!(r.isolated.is_empty());
    let s = r.spread.expect("spread issue");
    assert_eq!((s.a, s.b), (0, 10));
    assert_eq!(s.max_in, 9.0);
}

#[test]
fn the_skirmish_chain_cap_is_the_callers() {
    let ten = line(11, 0.95);
    let mut eight = ten.clone();
    eight.truncate(10); // 8.55" across
    assert!(unit_report(&eight, 9.0, 0.0).valid);
    assert!(!unit_report(&eight, 6.0, 0.0).valid);
}

#[test]
fn a_different_elevation_links_at_three_inches() {
    // 0.1 m higher (3.9") and 2" away.
    assert!(report(&[at(0.0, 0.0), at(2.0, 0.1 * M2IN)]).valid);
}

#[test]
fn the_elevation_threshold_is_one_inch_not_three() {
    assert!(report(&[at(0.0, 0.0), at(2.0, 2.5)]).valid);
}

#[test]
fn half_an_inch_of_height_is_not_elevation() {
    assert!(!report(&[at(0.0, 0.0), at(2.0, 0.5)]).valid);
}

#[test]
fn slack_widens_both_the_link_and_the_cap() {
    assert!(!unit_report(&[at(0.0, 0.0), at(1.005, 0.0)], 9.0, 0.0).valid);
    assert!(unit_report(&[at(0.0, 0.0), at(1.005, 0.0)], 9.0, 0.01).valid);
}

#[test]
fn overlapping_bases_read_as_zero_gap() {
    let a = Base {
        c: [0.0, 0.0],
        y_in: 0.0,
        r: 0.5,
        shape: BaseShape::Round,
    };
    let b = Base {
        c: [0.5, 0.0],
        y_in: 0.0,
        r: 0.5,
        shape: BaseShape::Round,
    };
    assert_eq!(gap_in(&a, &b), 0.0);
}

#[test]
fn regroup_uses_the_starting_chain_and_the_recorded_books_span() {
    let eight = line(10, 0.95);
    assert!(!regroup_required(&eight, "gf", 98, false));
    assert!(regroup_required(&eight, "aofs", 98, false));
    assert!(regroup_required(&eight, "gff", 97, false));
    assert!(!regroup_required(&eight, "gff", 98, false));
    let split = [at(0.0, 0.0), at(1.005, 0.0)];
    assert!(regroup_required(&split, "gf", 98, false));
    assert!(!regroup_required(&split, "gf", 98, true));
}

/// GF/AoF Advanced Rulebook v3.6.0 p.12 Climbable Terrain: the activation's Regroup check reads the 3" link across a
/// different elevation from `PENDING_EPOCH_ELEVATION_COHERENCY`; below it the chain is judged in the table plane.
#[test]
fn regroup_reads_the_elevation_link_from_its_epoch() {
    use crate::acts::PENDING_EPOCH_ELEVATION_COHERENCY as ELEV;
    let floors = [at(0.0, 0.0), at(2.0, 2.0)];
    assert!(regroup_required(&floors, "gf", ELEV - 1, false), "below: the flat 1\" link");
    assert!(!regroup_required(&floors, "gf", ELEV, false), "from the epoch: 3\" across elevation");
    assert!(regroup_required(&[at(0.0, 0.0), at(2.0, 1.0)], "gf", ELEV, false), "a 1\" step is the same elevation");
    assert!(regroup_required(&[at(0.0, 0.0), at(3.5, 2.0)], "gf", ELEV, false), "beyond 3\"");
}

#[test]
fn firefight_chain_returns_to_six_inches_at_175() {
    // Five 2" bases span the requested edge gap with links of at most 0.75".
    let row = |span_in: f64| -> Vec<Base> {
        (0..5).map(|i| Base { r: 1.0, ..at(i as f64 * (span_in + 2.0) / 4.0, 0.0) }).collect()
    };
    let six = row(6.0);
    let seven = row(7.0);
    let nine = row(9.0);
    for epoch in [161, 174] {
        assert!(!regroup_required(&nine, "gff", epoch, false));
        assert!(!regroup_required(&seven, "gff", epoch, false));
    }
    assert!(!regroup_required(&six, "gff", 175, false));
    assert!(regroup_required(&seven, "gff", 175, false));
    for epoch in [161, 175] {
        assert!(!regroup_required(&six, "aofs", epoch, false));
        assert!(regroup_required(&seven, "aofs", epoch, false));
    }
}
