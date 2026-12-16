use super::*;
use super::tests::two_unit_state;
use crate::geom::V3;
use crate::IN2M;

/// GF 3.6.1 p.1 Movement 107–112, p.1 Difficult Terrain 143–145 and p.1 Melee 152–155:
/// a charge needs base contact unless its nearest pair is degenerate. The probe permission is
/// the table's `gap != INF and dir != ZERO` over the nearest base-shape pair.
#[test]
fn charge_needs_probe_matches_the_table_witnesses() {
    let s = IN2M as f32;
    let open = two_unit_state(vec![[0.0, 0.0, 0.0]], vec![[8.0 * s, 0.0, 0.0]]);
    assert!(charge_needs_probe(&open, 0, 1), "legal corridor probes");

    let tied = two_unit_state(
        vec![[-0.01, 0.0, 0.0], [0.01, 0.0, 0.0]],
        vec![[0.0, 0.0, 0.28]],
    );
    assert!(charge_needs_probe(&tied, 0, 1), "tied nearest pair probes");

    let missing = two_unit_state(vec![], vec![[8.0 * s, 0.0, 0.0]]);
    assert!(!charge_needs_probe(&missing, 0, 1), "missing bases skip the probe");
    let empty: Vec<V3> = vec![];
    assert!(!charge_needs_probe(&two_unit_state(empty.clone(), empty), 0, 1));

    let coincident = two_unit_state(vec![[0.0, 0.0, 0.0]], vec![[0.0, 0.0, 0.0]]);
    assert!(!charge_needs_probe(&coincident, 0, 1), "coincident centres skip the probe");

    let tiny = two_unit_state(vec![[0.0, 0.0, 0.0]], vec![[0.000005, 0.0, 0.0]]);
    assert!(!charge_needs_probe(&tiny, 0, 1), "tiny direction is the table's zero");
    let above = two_unit_state(vec![[0.0, 0.0, 0.0]], vec![[0.00002, 0.0, 0.0]]);
    assert!(charge_needs_probe(&above, 0, 1), "a direction above the threshold probes");

    assert!(!charge_needs_probe(&open, 0, 2), "unknown target index skips the probe");
}
