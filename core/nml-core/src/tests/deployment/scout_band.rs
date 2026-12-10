//! The Scout band, the Scout gap, the zone a placed AI unit is held to, and the enemy bases the Scout gap counts:
//! the core's answers the table asks for (`NmlCore.scout_band`, `deploy_place`'s `contain`, `deploy_break`'s
//! `enemy_facts`) instead of keeping its own copies.

use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::deployment::{placed_containment, scout_band_in, scout_gap_foes, scout_gap_in};

/// Player 1's 12" strip on a 4 ft deep board: z from -24" to -12", in metres as the table's `Rect2` holds it (f32).
const P1: [f32; 4] = [-0.9144, -0.6096, 1.8288, 0.3048];
/// Player 2's strip: z from 12" to 24".
const P2: [f32; 4] = [-0.9144, 0.3048, 1.8288, 0.3048];

#[test]
fn the_scout_band_and_gap_follow_the_rules_epoch() {
    assert_eq!((scout_band_in(EPOCH_72_PLAYTEST_RULES), scout_gap_in(EPOCH_72_PLAYTEST_RULES)), (12.0, 0.0));
    assert_eq!((scout_band_in(EPOCH_73_V36), scout_gap_in(EPOCH_73_V36)), (9.0, 9.0));
}

#[test]
fn a_placed_unit_is_held_to_its_zone_a_scout_to_its_band_and_a_pushed_unit_to_nothing() {
    let e = EPOCH_73_V36;
    assert_eq!(placed_containment(P1, false, false, e), Some((P1, true)), "the side's zone, under its catalog shape");
    assert_eq!(placed_containment(P1, true, true, e), None, "a pushed Vanguard unit may stand outside its zone");
    assert_eq!(placed_containment(P1, false, true, e), None);
    // The band grows toward the table centre, in f32 as the table's Rect2 + Vector2 did.
    let ext = (9.0_f64 * 0.0254) as f32;
    assert_eq!(placed_containment(P1, true, false, e), Some(([P1[0], P1[1], P1[2], P1[3] + ext], false)));
    assert_eq!(placed_containment(P2, true, false, e), Some(([P2[0], P2[1] - ext, P2[2], P2[3] + ext], false)));
    let ext12 = (12.0_f64 * 0.0254) as f32;
    assert_eq!(placed_containment(P2, true, false, EPOCH_72_PLAYTEST_RULES), Some(([P2[0], P2[1] - ext12, P2[2], P2[3] + ext12], false)));
}

#[test]
fn the_scout_gap_counts_only_placed_enemy_units_that_are_not_scouts() {
    let facts = [[false, false, false], [true, false, false], [false, true, false], [false, false, true], [false, false, false]];
    assert_eq!(scout_gap_foes(&facts), vec![0, 4]);
    assert!(scout_gap_foes(&[]).is_empty());
}
