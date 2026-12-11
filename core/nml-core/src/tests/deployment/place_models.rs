//! The drop layout `SoloController._place_unit_at` asks for (`NmlCore.place_models` / `regiment_hero_spots`): a loose
//! unit stands on the footprint its leg checked (deploy from `EPOCH_113_ZONE_LAYOUT`, arrival from
//! `EPOCH_114_ARRIVAL_LAYOUT`), shrunk under its book's coherency chain, else on the fixed grid; the heroes joined to a
//! regiment stand in one row behind its block.
use crate::acts::{EPOCH_113_ZONE_LAYOUT as ZONE, EPOCH_114_ARRIVAL_LAYOUT as ARRIVAL, EPOCH_98_FIREFIGHT_CHAIN as FF};
use crate::deployment::{
    deploy_footprint_for, deploy_footprint_offsets, place_arrived_models, place_deployed_models, place_loose_models,
    place_unit_models, regiment_hero_models, PlaceLeg,
};

const SPOT: (f64, f64) = (0.1, -0.4);

/// Each leg is the core's own layout of that leg; a regiment without its tray and an unchecked drop keep the fixed grid.
#[test]
fn every_leg_lays_the_unit_out_as_its_checked_footprint_or_the_fixed_grid() {
    let (n, br) = (16, 0.0125);
    let fp = deploy_footprint_offsets(n, br, false);
    for e in [ZONE - 1, ZONE, ARRIVAL, crate::acts::CURRENT_RULES_EPOCH] {
        assert_eq!(place_loose_models(SPOT, n, br, "gf", false, PlaceLeg::Deploy, e), place_deployed_models(SPOT, n, &fp, e));
        assert_eq!(place_loose_models(SPOT, n, br, "gf", false, PlaceLeg::Arrival, e), place_arrived_models(SPOT, n, &fp, e));
        for leg in [PlaceLeg::Fixed, PlaceLeg::Deploy, PlaceLeg::Arrival] {
            assert_eq!(place_loose_models(SPOT, n, br, "gf", true, leg, e), place_unit_models(SPOT, n), "a regiment at {e}");
        }
        assert_eq!(place_loose_models(SPOT, n, br, "gf", false, PlaceLeg::Fixed, e), place_unit_models(SPOT, n));
    }
    assert_ne!(place_loose_models(SPOT, n, br, "gf", false, PlaceLeg::Deploy, ZONE), place_unit_models(SPOT, n));
    assert_eq!(place_loose_models(SPOT, n, br, "gf", false, PlaceLeg::Arrival, ZONE), place_unit_models(SPOT, n));
}

/// The footprint shrinks under the book chain: 20 models on 25 mm bases span past a 6" chain at 9" spacing. AoF:
/// Skirmish keeps 6" (p.7 "must stay within 6" of all other models"); Firefight plays 6" below `EPOCH_98` and 9" from it.
#[test]
fn the_footprint_follows_the_book_chain_of_the_epoch() {
    let (n, br) = (20, 0.0125);
    let wide = deploy_footprint_offsets(n, br, false);
    let tight = deploy_footprint_offsets(n, br, true);
    assert_ne!(wide, tight, "the 6 in chain must shrink a 20-model footprint");
    assert_eq!(deploy_footprint_for(n, br, "gf", ZONE), wide);
    assert_eq!(deploy_footprint_for(n, br, "aofs", ZONE), tight);
    assert_eq!(deploy_footprint_for(n, br, "gff", FF - 1), tight);
    assert_eq!(deploy_footprint_for(n, br, "gff", FF), wide);
}

/// A regiment's joined heroes: one row 4 cm apart, 8 cm behind the block toward the own edge; an f32 spot on the centre
/// line counts as the -z half (the table's `spot.y > 0.0`).
#[test]
fn a_regiments_heroes_stand_in_one_row_behind_its_block() {
    let row = regiment_hero_models((0.25, 0.3), 3);
    assert_eq!(row.len(), 3);
    for (i, m) in row.iter().enumerate() {
        assert_eq!(m.0, (0.25f32 as f64 + i as f64 * 0.04) as f32 as f64);
        assert_eq!(m.1, (0.3f32 as f64 + 0.08) as f32 as f64);
    }
    assert_eq!(regiment_hero_models((0.25, 0.0), 1)[0].1, -0.08f32 as f64);
    assert_eq!(regiment_hero_models((0.25, -0.5), 1)[0].1, (-0.5f32 as f64 - 0.08) as f32 as f64);
    assert!(regiment_hero_models((0.0, 0.0), 0).is_empty());
}
