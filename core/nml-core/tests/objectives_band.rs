//! The VIP Escort marker (GF / AoF Advanced Rulebook v3.6.0 p.26, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1
//! p.24): the defender sets it up within 6" of any table edge. A solo AI defender places it by the Solo & Co-op
//! procedure (v3.6.0 p.59 / v3.6.1 p.56) over that band, its six cells being six equal lengths of the band's centre
//! line (ours). Gated by `PENDING_EPOCH_MISSION_MARKER_SPOTS`.

use nml_core::acts::PENDING_EPOCH_MISSION_MARKER_SPOTS as SPOTS;
use nml_core::objectives::{self, Cells};

const BAND_IN: i64 = 6;

fn open() -> Cells {
    Cells::from_pairs(&[], 30)
}

/// The edge distance of a spot on a 72" x 48" table.
fn edge_gap(x: i64, z: i64) -> i64 {
    (36 - x.abs()).min(24 - z.abs())
}

/// On a 6' x 4' table the centre line (3" in) is a 216" loop: six lengths of 36", their midpoints 3" from an edge.
/// The defender at -z numbers from -x along its own edge; the one at +z sees the loop turned half a turn.
#[test]
fn the_band_splits_into_six_equal_lengths_of_its_centre_line() {
    let near = objectives::band_centres(33, 21, -1);
    assert_eq!(near, [(-15, -21), (21, -21), (33, 3), (15, 21), (-21, 21), (-33, -3)]);
    let far = objectives::band_centres(33, 21, 1);
    assert_eq!(far, [(15, 21), (-21, 21), (-33, -3), (-15, -21), (21, -21), (33, 3)]);
    assert!(near.iter().all(|&(x, z)| edge_gap(x, z) == 3), "every centre is 3\" in");
    // A 4' x 4' table: a 168" loop, 28" lengths.
    assert_eq!(objectives::band_centres(21, 21, -1), [(-7, -21), (21, -21), (21, 7), (7, 21), (-21, 21), (-21, -7)]);
}

#[test]
fn below_the_epoch_the_marker_keeps_its_start() {
    for seed in 0..200 {
        assert_eq!(objectives::solo_band_spot(seed, BAND_IN, &open(), 72.0, 48.0, -1, 1, SPOTS - 1), None);
    }
}

/// On an open board every spot is a cell centre, all six turn up over 200 seeds, a seed replays, and the log names the rule.
#[test]
fn from_the_epoch_the_ai_defender_rolls_a_length() {
    let centres = objectives::band_centres(33, 21, 1);
    let mut seen = std::collections::HashSet::new();
    for seed in 0..200 {
        let (spot, line) = objectives::solo_band_spot(seed, BAND_IN, &open(), 72.0, 48.0, 1, 2, SPOTS)
            .expect("from the epoch the defender places it");
        assert!(centres.contains(&spot), "seed {seed}: {spot:?} is no cell centre");
        assert!(line.starts_with(objectives::SOLO_OBJECTIVES_RULE) && line.contains("player 2 rolls cell"), "{line}");
        assert_eq!(objectives::solo_band_spot(seed, BAND_IN, &open(), 72.0, 48.0, 1, 2, SPOTS).unwrap().0, spot);
        seen.insert(spot);
    }
    assert_eq!(seen.len(), 6, "every length turns up");
}

/// A centre on impassable terrain moves toward a second cell and lands on a legal spot inside the band.
#[test]
fn a_blocked_centre_walks_and_stays_in_the_band() {
    // n = 30 (3" cells, grid centred): every centre's own 3" cell is impassable.
    let blocked: Vec<((i64, i64), i32)> = objectives::band_centres(33, 21, -1)
        .iter()
        .map(|&(x, z)| (((x + 45).div_euclid(3), (z + 45).div_euclid(3)), 3))
        .collect();
    let walls = Cells::from_pairs(&blocked, 30);
    for seed in 0..200 {
        let (p, line) = objectives::solo_band_spot(seed, BAND_IN, &walls, 72.0, 48.0, -1, 1, SPOTS).unwrap();
        assert!(line.contains("moves toward cell"), "seed {seed}: {line}");
        assert!(edge_gap(p.0, p.1) >= 0 && edge_gap(p.0, p.1) <= BAND_IN, "seed {seed}: {p:?} left the band");
        assert!(objectives::is_legal(p.0, p.1, &[], &[], &walls), "seed {seed}: {p:?} is impassable");
    }
}

/// With the whole band impassable no roll finds a spot: the marker stays at the middle of its own edge, and says so.
#[test]
fn a_closed_band_keeps_the_middle_of_its_own_edge() {
    let mut all = Vec::new();
    for cx in 0..30 {
        for cz in 0..30 {
            all.push(((cx, cz), 3));
        }
    }
    let walls = Cells::from_pairs(&all, 30);
    let (p, line) = objectives::solo_band_spot(7, BAND_IN, &walls, 72.0, 48.0, 1, 2, SPOTS).unwrap();
    assert_eq!(p, (0, 21));
    assert!(line.contains("stays at the middle of its own edge (0\", 21\")"), "{line}");
}
