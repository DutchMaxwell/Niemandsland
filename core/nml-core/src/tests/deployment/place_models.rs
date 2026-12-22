//! The drop layout `SoloController._place_unit_at` asks for (`NmlCore.place_models` / `regiment_hero_spots`): a loose
//! unit stands on the footprint its leg checked (deploy from `EPOCH_113_ZONE_LAYOUT`, arrival from
//! `EPOCH_114_ARRIVAL_LAYOUT`), shrunk under its book's coherency chain, else on the fixed grid; the heroes joined to a
//! regiment stand in one row behind its block.
use crate::acts::{EPOCH_113_ZONE_LAYOUT as ZONE, EPOCH_114_ARRIVAL_LAYOUT as ARRIVAL, EPOCH_98_FIREFIGHT_CHAIN as FF};
use crate::deployment::{
    deploy_footprint_for, deploy_footprint_offsets, place_arrived_models, place_deployed_models, place_loose_models,
    place_unit_models, regiment_block_slots, regiment_hero_models, PlaceLeg,
};
use crate::acts::PENDING_EPOCH_AOFR_HERO_FRONT_ROW as HERO_FRONT;
use crate::regiment::slot_offsets;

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

const BASE: [f64; 2] = [0.025, 0.025];

/// Before the epoch the core gives no block answer: the tray lays out its own models and the heroes keep the row behind.
/// From it a 25 mm hero joined to ten 25 mm models five wide stands first in the front rank (the slot `slot_offsets`
/// gives the first of eleven) and the ten models take the next ten slots, the last one pushed to the back rank. AoF:
/// Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes.
#[test]
fn a_fitting_hero_stands_first_in_the_front_rank_from_its_epoch() {
    assert!(regiment_block_slots(BASE, 10, &[BASE], 5, HERO_FRONT - 1).is_empty());
    assert_eq!(regiment_hero_models((0.0, 0.3), 1), [(0.0, (0.3f32 as f64 + 0.08) as f32 as f64)]);
    let all = slot_offsets(&[BASE; 11], 5);
    let got = regiment_block_slots(BASE, 10, &[BASE], 5, HERO_FRONT);
    assert_eq!(got[10], all[0], "the hero");
    assert_eq!(got[..10], all[1..], "the unit's models, pushed back by one");
    assert!(got[10][1] > got[5][1], "the hero stands in front of the second rank");
}

/// A 50 mm hero covers two files of the first two ranks (its centre is theirs), and the models fill the other cells; a
/// 60 mm base is no whole number of 25 mm bases and stands next to the front rank on the unit's left, front edges flush.
#[test]
fn a_bigger_hero_covers_its_cells_and_one_that_does_not_fit_stands_beside() {
    let all = slot_offsets(&[BASE; 14], 5);
    let got = regiment_block_slots(BASE, 10, &[[0.05, 0.05]], 5, HERO_FRONT);
    let centre = [0, 1, 5, 6].iter().fold([0.0, 0.0], |a, &k| [a[0] + all[k][0], a[1] + all[k][1]]).map(|v| v / 4.0);
    assert_eq!(got[10], centre);
    let free: Vec<[f64; 2]> = (0..14).filter(|k| ![0, 1, 5, 6].contains(k)).map(|k| all[k]).collect();
    assert_eq!(got[..10], free[..]);
    let wide = regiment_block_slots(BASE, 10, &[[0.06, 0.06]], 5, HERO_FRONT);
    let plain = slot_offsets(&[BASE; 10], 5);
    assert_eq!(wide[..10], plain[..], "a hero beside pushes nobody back");
    let left_edge = plain.iter().map(|s| s[0]).fold(f64::MIN, f64::max) + 0.0125;
    assert!((wide[10][0] - (left_edge + 0.03)).abs() < 1e-9, "beside the left flank: {:?}", wide[10]);
    assert!((wide[10][1] + 0.03 - (plain[0][1] + 0.0125)).abs() < 1e-9, "front edges flush: {:?}", wide[10]);
}

/// A unit narrower than its frontage is one rank, and a fitting hero stands first in it; a second hero that finds no
/// files left stands beside.
#[test]
fn a_short_unit_takes_its_hero_into_its_one_rank_and_a_second_one_beside() {
    let got = regiment_block_slots(BASE, 3, &[BASE], 5, HERO_FRONT);
    assert_eq!(got, [slot_offsets(&[BASE; 4], 5)[1..].to_vec(), vec![slot_offsets(&[BASE; 4], 5)[0]]].concat());
    let two = regiment_block_slots(BASE, 5, &[[0.075, 0.025], [0.075, 0.025]], 5, HERO_FRONT);
    assert!(two[6][0] > two.iter().take(6).map(|s| s[0]).fold(f64::MIN, f64::max), "the second hero beside: {two:?}");
}
