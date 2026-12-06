//! The zone layout (`EPOCH_113_ZONE_LAYOUT`): a deployed loose unit's models stand on the footprint the placer checked
//! (`deploy_footprint_offsets`), not on the fixed 5-per-rank, 4 cm grid - so a spot that passed the whole-base zone test
//! keeps every base in the zone, and big bases stand apart.
use super::empty_board;
use crate::acts::{EPOCH_112_SKIRMISH_TEXTS as OLD, EPOCH_113_ZONE_LAYOUT as E};
use crate::deployment::{
    deploy_footprint_offsets, deploy_side, place_deployed_models, zones_contain_base, ModelShape, Rect, UnitSpec,
};
use crate::objectives::Zone;

/// RED below the epoch: 16 models on 25 mm bases. The checked footprint is a 4 x 4 grid whose bases all fit a 4 in disc;
/// the fixed grid lays out 5 per rank, and the outer ranks' bases cross the disc's rim.
#[test]
fn a_deployed_unit_keeps_every_base_in_the_zone_it_was_checked_against() {
    assert_eq!(OLD, E - 1, "the old leg is the epoch right below the zone layout");
    let (n, br) = (16, 0.0125);
    let zones = [Zone::Disc { c: [0.0, 0.0], r: 4.0 }];
    let footprint = deploy_footprint_offsets(n, br, false);
    assert!(footprint.iter().all(|o| zones_contain_base(&zones, *o, br)), "the checked footprint fits the disc");
    let inside = |e: u32| place_deployed_models((0.0, 0.0), n, &footprint, e).iter().all(|m| zones_contain_base(&zones, *m, br));
    assert!(inside(E), "from {E}: every laid-out base is inside the zone");
    assert!(!inside(OLD), "below {E}: the fixed grid overhangs (as recorded)");
}

/// RED below the epoch: three models on 50 mm bases. The fixed 4 cm grid stands them 40 mm apart - inside each other;
/// the checked footprint spaces them by the base (>= 2 x radius + 6 mm).
#[test]
fn big_bases_stand_apart_from_the_zone_layout_epoch() {
    let (n, br) = (3, 0.025);
    let footprint = deploy_footprint_offsets(n, br, false);
    let gap = |e: u32| {
        let ms = place_deployed_models((0.1, -0.5), n, &footprint, e);
        ms.windows(2).map(|w| (w[0].0 - w[1].0).hypot(w[0].1 - w[1].1)).fold(f64::INFINITY, f64::min)
    };
    assert!(gap(E) >= 2.0 * br, "from {E}: bases do not overlap, closest centres {}", gap(E));
    assert!(gap(OLD) < 2.0 * br, "below {E}: the fixed grid overlaps them (as recorded), {}", gap(OLD));
}

/// The deploy pass uses it: a 16-model unit's placement stands on its spec's footprint around the chosen spot.
#[test]
fn the_deploy_pass_lays_the_unit_out_on_its_checked_footprint() {
    let (n, br) = (16, 0.0125);
    let spec = UnitSpec {
        key: "mob".into(),
        model_count: n as i64,
        base_r_m: br,
        footprint: deploy_footprint_offsets(n, br, false),
        model_shapes: vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 25, tough: 1, n }],
        ..Default::default()
    };
    let zone = Rect::new(-0.9144, -0.6096, 1.8288, 0.3048);
    let at = |e: u32| deploy_side(std::slice::from_ref(&spec), &zone, &[(0.0, 0.0)], &empty_board(), 7, e).placements[0].clone();
    let p = at(E);
    assert_eq!(p.models, place_deployed_models(p.spot, n, &spec.footprint, E), "from {E}: the checked footprint");
    let old = at(OLD);
    assert_eq!(old.models, crate::deployment::place_unit_models(old.spot, n), "below {E}: the fixed grid");
    assert_ne!(p.models, place_deployed_models(p.spot, n, &spec.footprint, OLD), "the two layouts differ for 16 models");
}

/// The arrival twin (`place_arrived_models`): from the arrival-layout epoch a reserve unit stands on its checked
/// footprint, so every base stays in the disc it was checked for; at 113 the fixed grid overhangs it (as recorded).
#[test]
fn an_arriving_unit_keeps_every_base_on_its_checked_footprint() {
    use crate::acts::EPOCH_114_ARRIVAL_LAYOUT as ARR;
    use crate::deployment::place_arrived_models;
    let (n, br) = (16, 0.0125);
    let zones = [Zone::Disc { c: [0.0, 0.0], r: 4.0 }];
    let footprint = deploy_footprint_offsets(n, br, false);
    let inside = |e: u32| place_arrived_models((0.0, 0.0), n, &footprint, e).iter().all(|m| zones_contain_base(&zones, *m, br));
    assert!(inside(ARR), "from {ARR}: every arriving base is inside");
    assert!(!inside(E), "at {E}: the arrival still used the fixed grid (as recorded)");
}

/// A footprint that does not cover exactly the unit (a joined hero rides along) keeps the fixed grid on both paths.
#[test]
fn a_footprint_of_another_size_keeps_the_fixed_grid() {
    use crate::acts::EPOCH_114_ARRIVAL_LAYOUT as ARR;
    use crate::deployment::{place_arrived_models, place_unit_models};
    let footprint = deploy_footprint_offsets(16, 0.0125, false);
    assert_eq!(place_arrived_models((0.1, 0.2), 17, &footprint, ARR), place_unit_models((0.1, 0.2), 17));
    assert_eq!(place_deployed_models((0.1, 0.2), 17, &footprint, ARR), place_unit_models((0.1, 0.2), 17));
}
