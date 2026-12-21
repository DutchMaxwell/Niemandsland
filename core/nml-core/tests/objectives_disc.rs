//! The one marker of The Raid, The Rescue and Last Stand (GF / AoF Advanced Rulebook v3.6.0 p.26, GF: Firefight / AoF:
//! Skirmish Advanced Rules v3.6.1 p.24): the defender sets it up within 12" of the table centre. A solo AI defender
//! places it by the Solo & Co-op procedure (v3.6.0 p.59 / v3.6.1 p.56) over that disc: a rolled one of six equal cells
//! of the disc's bounding box, its centre, or a move toward a second rolled cell. Gated by
//! `PENDING_EPOCH_MISSION_MARKER_SPOTS`.

use nml_core::acts::PENDING_EPOCH_MISSION_MARKER_SPOTS as SPOTS;
use nml_core::objectives::{self, Cells};

const RADIUS_IN: i64 = 12;

fn open() -> Cells {
    Cells::from_pairs(&[], 30)
}

/// The disc's 24" x 24" bounding box splits into three cells along x and two across: centres x -8 / 0 / 8, z -6 / 6,
/// 6" or 10" from the table centre, so all inside the 12" disc. The defender at -z numbers from -x; the one at +z sees the grid turned.
#[test]
fn the_disc_splits_into_six_cells_inside_the_disc() {
    let near = objectives::solo_cell_centres((-12, 12, -12, 12), -1);
    assert_eq!(near, [(-8, -6), (0, -6), (8, -6), (-8, 6), (0, 6), (8, 6)]);
    let far = objectives::solo_cell_centres((-12, 12, -12, 12), 1);
    assert_eq!(far, [(8, 6), (0, 6), (-8, 6), (8, -6), (0, -6), (-8, -6)]);
    assert!(near.iter().all(|&(x, z)| x * x + z * z <= 100), "every centre is at most 10\" out");
}

#[test]
fn below_the_epoch_the_marker_keeps_the_centre() {
    for seed in 0..200 {
        assert_eq!(objectives::solo_disc_spot(seed, RADIUS_IN, &open(), 72.0, 48.0, -1, 2, SPOTS - 1), None);
    }
}

/// On an open board every spot is a cell centre, all six turn up over 200 seeds, and the log names the rule.
#[test]
fn from_the_epoch_the_ai_defender_rolls_a_cell_centre() {
    let centres = objectives::solo_cell_centres((-12, 12, -12, 12), -1);
    let mut seen = std::collections::HashSet::new();
    for seed in 0..200 {
        let (spot, line) = objectives::solo_disc_spot(seed, RADIUS_IN, &open(), 72.0, 48.0, -1, 2, SPOTS)
            .expect("from the epoch the defender places it");
        assert!(centres.contains(&spot), "seed {seed}: {spot:?} is no cell centre");
        assert!(line.starts_with(objectives::SOLO_OBJECTIVES_RULE), "{line}");
        assert!(line.contains("player 2 rolls cell"), "{line}");
        seen.insert(spot);
    }
    assert_eq!(seen.len(), 6, "every cell turns up");
}

/// A centre on impassable terrain moves toward a second cell, stays legal and inside the disc.
#[test]
fn a_blocked_centre_walks_and_stays_in_the_disc() {
    // n = 30 (3" cells, grid centred): every cell centre's own 3" cell is impassable.
    let blocked: Vec<((i64, i64), i32)> = objectives::solo_cell_centres((-12, 12, -12, 12), -1)
        .iter()
        .map(|&(x, z)| (((x + 45).div_euclid(3), (z + 45).div_euclid(3)), 3))
        .collect();
    let walls = Cells::from_pairs(&blocked, 30);
    let mut walked = 0;
    for seed in 0..200 {
        let (spot, line) = objectives::solo_disc_spot(seed, RADIUS_IN, &walls, 72.0, 48.0, -1, 2, SPOTS).unwrap();
        assert!(spot.0 * spot.0 + spot.1 * spot.1 <= RADIUS_IN * RADIUS_IN, "seed {seed}: {spot:?} left the disc");
        assert!(objectives::is_legal(spot.0, spot.1, &[], &[], &walls), "seed {seed}: {spot:?} is impassable");
        walked += line.contains("moves toward cell") as i32;
    }
    assert!(walked > 150, "most seeds walk off a blocked centre, {walked} did");
}

/// Nothing legal anywhere: the marker stays on the table centre (ours: the book gives no fallback) and says so.
#[test]
fn a_fully_blocked_disc_keeps_the_centre_and_says_so() {
    let all = Cells::from_pairs(&(0..30).flat_map(|x| (0..30).map(move |z| ((x, z), 3))).collect::<Vec<_>>(), 30);
    let (spot, line) = objectives::solo_disc_spot(7, RADIUS_IN, &all, 72.0, 48.0, -1, 2, SPOTS).unwrap();
    assert_eq!(spot, (0, 0));
    assert!(line.contains("stays on the table centre"), "{line}");
}
