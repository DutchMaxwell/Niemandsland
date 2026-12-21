//! Objectives Set Up at the table, one marker at a time: the solo opponent's marker for one ply given the markers
//! already placed (GF / AoF Advanced Rulebook v3.6.0 p.59, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.56,
//! Solo & Co-op), and the reason a spot is refused, checked by the same gate as every marker.

use nml_core::acts::PENDING_EPOCH_SOLO_OBJECTIVE_SQUARES as SQUARES;
use nml_core::objectives::{self, Cells, SpotRefusal};
use serde_json::json;

fn front_line() -> serde_json::Value {
    json!({ "zones": {
        "1": [[[-36.0, -24.0], [36.0, -24.0], [36.0, -12.0], [-36.0, -12.0]]],
        "2": [[[-36.0, 12.0], [36.0, 12.0], [36.0, 24.0], [-36.0, 24.0]]],
    }})
}

fn open() -> Cells {
    Cells::from_pairs(&[], 30)
}

/// From the epoch the AI's ply lands on a cell centre of its own grid, writes the rule's line, and replays alone.
#[test]
fn an_ai_ply_lands_on_a_cell_centre_and_replays() {
    let style = front_line();
    let zones = objectives::zones_of_style(&style);
    let centres = objectives::solo_square_centres(&zones, 72.0, 48.0, 1).unwrap();
    let placed = [(-20, 2)];
    for seed in 0..100 {
        let (p, line) = objectives::ai_ply(seed, 1, 2, &placed, &style, &open(), 72.0, 48.0, SQUARES).unwrap();
        assert!(objectives::is_legal(p.0, p.1, &placed, &zones, &open()), "seed {seed}: {p:?}");
        let line = line.expect("the procedure writes a line");
        assert!(line.starts_with(objectives::SOLO_OBJECTIVES_RULE) && line.contains("player 2 rolls cell"), "{line}");
        if line.ends_with(&format!("its centre ({}\", {}\")", p.0, p.1)) {
            assert!(centres.contains(&p), "seed {seed}: {p:?} is no cell centre");
        }
        let again = objectives::ai_ply(seed, 1, 2, &placed, &style, &open(), 72.0, 48.0, SQUARES).unwrap();
        assert_eq!(again.0, p, "seed {seed}: a ply replays from its own stream");
    }
}

/// Below the epoch the AI's ply is the seeded legal draw: legal, no log line.
#[test]
fn below_the_epoch_the_ai_ply_is_the_seeded_draw() {
    let style = front_line();
    let zones = objectives::zones_of_style(&style);
    for seed in 0..100 {
        let (p, line) = objectives::ai_ply(seed, 0, 2, &[], &style, &open(), 72.0, 48.0, SQUARES - 1).unwrap();
        assert!(objectives::is_legal(p.0, p.1, &[], &zones, &open()));
        assert_eq!(line, None);
    }
}

/// One gate: a spot is refused exactly when `is_legal` rejects it, on every inch of the table.
#[test]
fn the_refusal_is_the_legality_gate() {
    let zones = objectives::zones_of_style(&front_line());
    let walls = Cells::from_pairs(&[((15, 15), 3), ((16, 15), 3)], 30);
    let placed = [(-20, 2), (0, 6)];
    let mut refused = 0;
    for x in -36..=36 {
        for z in -24..=24 {
            let r = objectives::spot_refusal(x, z, &placed, &zones, &walls);
            assert_eq!(r.is_none(), objectives::is_legal(x, z, &placed, &zones, &walls), "({x}, {z}): {r:?}");
            refused += r.is_some() as i32;
        }
    }
    assert!(refused > 0);
    assert_eq!(objectives::spot_refusal(0, 20, &[], &zones, &walls), Some(SpotRefusal::InZone));
    assert_eq!(objectives::spot_refusal(1, 1, &[], &zones, &walls), Some(SpotRefusal::Impassable));
}

/// Too close names the nearest blocking marker; exactly 9" is refused, just over is not.
#[test]
fn too_close_names_the_nearest_blocker_and_nine_inches_fail() {
    let placed = [(-20, 2), (-8, 2)];
    let r = objectives::spot_refusal(-13, 2, &placed, &[], &open());
    assert_eq!(r, Some(SpotRefusal::TooClose { index: 1, dist_in: 5.0 }));
    assert_eq!(objectives::spot_refusal(-11, 2, &[(-20, 2)], &[], &open()),
        Some(SpotRefusal::TooClose { index: 0, dist_in: 9.0 }));
    assert_eq!(objectives::spot_refusal(-10, 2, &[(-20, 2)], &[], &open()), None);
}
