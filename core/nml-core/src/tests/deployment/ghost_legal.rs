//! `deployment::ghost_legal`, `PlacementGhost.validate`'s law: every base fully inside the zone, its centre on the
//! table, off every blocker. The table's hand-placement ghost asks it through `NmlCore.ghost_legal`.

use crate::deployment::{ghost_legal, ArrivalZone, Occupied, Rect};

fn table() -> Rect {
    Rect::new(-0.6, -0.6, 1.2, 1.2)
}

#[test]
fn a_base_must_stand_fully_inside_the_circle() {
    let zone = ArrivalZone::Circle { center: (0.0, 0.0), radius_m: 0.1, table: table() };
    assert!(ghost_legal(&zone, &[(0.08, 0.0, 0.016)], &[], &table()), "0.096 <= 0.1");
    assert!(!ghost_legal(&zone, &[(0.09, 0.0, 0.016)], &[], &table()), "the rim pokes out");
}

#[test]
fn the_edge_strip_takes_a_base_within_its_band_of_any_edge() {
    let zone = ArrivalZone::EdgeStrip { table: table(), band_m: 0.3048 };
    assert!(ghost_legal(&zone, &[(-0.5, 0.0, 0.0125)], &[], &table()));
    assert!(!ghost_legal(&zone, &[(0.0, 0.0, 0.0125)], &[], &table()), "the middle is not in the strip");
    assert!(!ghost_legal(&zone, &[(-0.595, 0.0, 0.0125)], &[], &table()), "a base may not hang off the table");
}

#[test]
fn a_base_may_not_overlap_a_blocker_and_must_stand_on_the_bounds() {
    let zone = ArrivalZone::Rect(table());
    let wall = [Occupied { pos: (0.0, 0.0), radius: 0.016 }];
    assert!(!ghost_legal(&zone, &[(0.02, 0.0, 0.016)], &wall, &table()), "0.02 < 0.032");
    assert!(ghost_legal(&zone, &[(0.04, 0.0, 0.016)], &wall, &table()));
    assert!(!ghost_legal(&zone, &[(0.6, 0.0, 0.016)], &[], &table()), "the far edge is outside the half-open rect");
}

#[test]
fn a_regiment_tray_is_judged_as_one_base_of_the_tray_radius() {
    let zone = ArrivalZone::Circle { center: (0.0, 0.0), radius_m: 0.1, table: table() };
    assert!(!ghost_legal(&zone, &[(0.0, 0.0, 0.11)], &[], &table()), "a tray wider than the circle never fits");
    assert!(ghost_legal(&zone, &[(0.0, 0.0, 0.09)], &[], &table()));
}
