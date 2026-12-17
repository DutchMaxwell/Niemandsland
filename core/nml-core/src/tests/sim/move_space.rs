//! Where a move may go, the core's answers the AI's position search asks (GF/AoF Core Rules v3.6.1 p.1 Movement and
//! Dangerous Terrain): a rest spot is on the table, off container ground and clear of walls and the 1" spacing of
//! other units; a corridor is forced through Dangerous ground when the straight line and both 4" detours cross it.
//! RED: before this family the table answered both itself (`_world_forbidden`, `_corridor_forced_through`).
use crate::sim::{TeleportClearance, TeleportObstacle};
use crate::terrain::{is_dangerous, CONTAINER, DANGEROUS, NONE};

/// A 4' x 4' table (half extents in metres) and a 1" base.
const HALF: [f64; 2] = [0.6096, 0.6096];
const R: f64 = 0.0127;

fn space() -> TeleportClearance {
    let mut t = TeleportClearance { radius: R, walls: vec![[[0.3, -0.1], [0.3, 0.1]]], discs: vec![] };
    let disc = |centre: [f32; 2], own: bool| TeleportObstacle { centre, radius: R, own, reserve: false, aircraft: false, target: false };
    t.add_model(disc([-0.3, 0.0], false)); // another unit: no base within 1" of it
    t.add_model(disc([0.0, 0.3], true)); // the mover's own model: no spacing
    t
}

/// A container covering x >= 0.10 m.
fn board(p: [f32; 3]) -> i32 {
    if p[0] >= 0.10 && p[0] < 0.2 { CONTAINER } else { NONE }
}

#[test]
fn a_rest_spot_is_on_the_table_off_container_ground_and_clear_of_walls_and_spacing() {
    let t = space();
    let read: &dyn Fn([f32; 3]) -> i32 = &board;
    let legal = |p: [f32; 2]| t.rest_spot_legal(p, 0.0, HALF, Some(read));
    assert!(legal([0.0, 0.0]), "open ground in the middle of the table");
    assert!(legal([0.0, 0.3]), "the mover's own model keeps no spacing from it");
    assert!(!legal([0.6, 0.0]), "past the 2 cm table margin");
    assert!(legal([0.589, 0.0]), "inside the table margin");
    assert!(!legal([0.09, 0.0]), "the base edge dips into the container");
    assert!(t.rest_spot_legal([0.09, 0.0], 0.0, HALF, None), "no board read: no container");
    assert!(!legal([0.29, 0.0]), "on the wall line");
    let near = -0.3 + (R + 0.0254 + R) as f32 - 0.001;
    assert!(!legal([near, 0.0]), "within 1\" of another unit's base");
    assert!(legal([near + 0.002, 0.0]), "just over 1\" from another unit's base");
}

/// Dangerous ground across x 0.10..0.20 m except a free row the straight line may take.
fn band(free_row: bool) -> impl Fn([f32; 3]) -> i32 {
    move |p: [f32; 3]| {
        let open = free_row && p[2].abs() < 0.01;
        if p[0] >= 0.10 && p[0] < 0.20 && !open { DANGEROUS } else { NONE }
    }
}

#[test]
fn a_corridor_is_forced_through_dangerous_ground_only_when_no_detour_skirts_it() {
    let (from, to) = ([0.0, 0.0, 0.0], [0.3, 0.0, 0.0]);
    let forced = |b: &dyn Fn([f32; 3]) -> i32, r: f64| crate::gate::corridor_forced_through_at(from, to, r, is_dangerous, &b);
    assert!(forced(&band(false), R), "a solid band: line and both detours cross it");
    assert!(!forced(&band(true), 0.0), "a free row under the straight line: not forced");
    assert!(forced(&band(true), R), "the base edge still grazes the band beside the free row");
    assert!(!forced(&|_| NONE, R), "no Dangerous ground");
}
