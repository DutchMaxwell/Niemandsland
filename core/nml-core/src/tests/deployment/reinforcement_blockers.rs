//! D7-R12 — `reinforcement_blockers` (the door `NmlCore.reinforcement_blockers` exposes): which standing models
//! block a returning Reinforcement copy, and with which radius. Army books 3.6.1, Reinforcement: "place a new copy
//! of it fully within 9\" of any table edge, over 9\" away from enemy units" — the ring from `EPOCH_73_V36`. The
//! same two lists the round-start arrival search builds for `arrive_one` (`rollout::reinforcement_arrivals`:
//! `live_bases`' friendly discs, the enemy discs at `own_ring_m.max(min_dist_m) + pad_m`), so the table's blocker
//! list and the core's own arrival search answer one question.

use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_73_V36};
use crate::deployment::{reinforcement_blockers, reinforcement_zone, ReinforcementBlocker, AMBUSH_MIN_ENEMY_DIST_M,
    Occupied};
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::UnitStatic;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn carrier(epoch: u32) -> UnitStatic {
    let p: Profile = serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4,
        "tough": 1, "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": "gf", "faction_folder": "ratmen_clans",
        "special_rules": ["Reinforcement"]})).unwrap();
    UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch)
}

/// The small fixture: one friendly model, one enemy model, one reserve unit's model, one embarked model.
fn fixture() -> [ReinforcementBlocker; 4] {
    [
        ReinforcementBlocker { player: 1, pos: (0.0, 0.0), base_radius_m: 0.02, reserve: false, embarked: false },
        ReinforcementBlocker { player: 2, pos: (1.0, 0.0), base_radius_m: 0.03, reserve: false, embarked: false },
        ReinforcementBlocker { player: 2, pos: (2.0, 0.0), base_radius_m: 0.02, reserve: true, embarked: false },
        ReinforcementBlocker { player: 1, pos: (3.0, 0.0), base_radius_m: 0.02, reserve: false, embarked: true },
    ]
}

#[test]
fn the_door_answers_the_circles_the_arrival_search_books() {
    let facts = fixture();
    for epoch in [EPOCH_73_V36, CURRENT_RULES_EPOCH] {
        // The ring the table passes on: the core's own zone answer — the same value the round-start arrival
        // reads (`reinforcement_arrivals` gates its enemy discs on `zone.ring_m > 0.0`).
        let ring = reinforcement_zone(&carrier(epoch), 1, epoch).ring_m;
        assert_eq!(ring, AMBUSH_MIN_ENEMY_DIST_M, "from the v36 epoch the ring is the Ambush 9\"");
        let circles = reinforcement_blockers(&facts, 1, ring);
        // The internal values: `live_bases` books a friendly disc at the model's own base radius, and
        // `arrive_one` books an enemy disc at `own_ring_m.max(min_dist_m) + pad_m` — the arrival search's own
        // inputs (own_ring_m = AMBUSH_MIN_ENEMY_DIST_M, min_dist_m = 0.0, pad_m = the enemy model's base radius).
        assert_eq!(circles.len(), 2, "reserve and embarked project nothing");
        assert_eq!(circles[0], Occupied { pos: (0.0, 0.0), radius: 0.02 }, "a friendly blocks with its base");
        assert_eq!(circles[1], Occupied { pos: (1.0, 0.0), radius: AMBUSH_MIN_ENEMY_DIST_M + 0.03 },
            "an enemy blocks with its base plus the ring");
    }
    // Below the v36 epoch the zone names no ring (the search books no enemy disc at all): plain bases.
    let ring = reinforcement_zone(&carrier(EPOCH_73_V36 - 1), 1, EPOCH_73_V36 - 1).ring_m;
    assert_eq!(ring, 0.0);
    let circles = reinforcement_blockers(&facts, 1, ring);
    assert_eq!(circles.len(), 2);
    assert_eq!(circles[1], Occupied { pos: (1.0, 0.0), radius: 0.03 },
        "below the epoch the enemy blocks with its base only");
    // No original unit (another caller, `original == null`): plain bases for every side.
    let circles = reinforcement_blockers(&facts, -1, AMBUSH_MIN_ENEMY_DIST_M);
    assert_eq!(circles.len(), 2);
    assert_eq!(circles[1], Occupied { pos: (1.0, 0.0), radius: 0.03 }, "own_player < 0 keeps plain bases");
}