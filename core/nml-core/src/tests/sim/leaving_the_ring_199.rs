use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::mv::cost::{step_blocked, zone_stops, StepOpts, Zone};
use crate::mv::form::wall_zone_blocked;
use crate::mv::geom2::point_seg_distance;
use crate::mv::step::{tests::units_state, Landing, MoveRules};
use crate::terrain::{CellParams, PlainTerrain, Terrain};

// GF / AoF / GFF / AoFS Core Rules v3.6.1 p. 1, Move: outside a charge a unit keeps 1" to every other unit. The planner draws a
// ring at that distance round every other model. After a melee the charger moves back to exactly 1", so the next move of either
// side starts on the ring; up to 198 such a model found every way barred, its own way out too, whenever the last bit of its place
// put it a hair inside. A model well inside the ring could leave straight through the enemy, as long as the end lay farther away.

const FOE: usize = 1;

fn table() -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// `many` models on bases of `mm` side by side, the first `gap` inches from a lone enemy, in the direction `deg` from it.
fn stand(mm: f64, many: usize, deg: f64, gap: f64) -> State {
    let (r, (sin, cos)) = (mm * 0.0005, deg.to_radians().sin_cos());
    let place = |x: f64, z: f64| [x as f32, 0.0, z as f32];
    let foe = (0.05 + 0.0007 * deg, 0.03 - 0.0003 * deg);
    let away = 2.0 * r + gap * IN2M;
    let own = [0.0, 1.0, -1.0].map(|n: f64| {
        let side = n * (2.0 * r + 0.002);
        place(foe.0 + away * cos - side * sin, foe.1 + away * sin + side * cos)
    });
    units_state(vec![own[..many].to_vec(), vec![place(foe.0, foe.1)]], vec![vec![r; many], vec![r]], vec![vec![], vec![]])
}

/// The computer's move of 6" along the line from the enemy to the first model: `along` = 1 away from it, -1 through it.
fn go(epoch: u32, st: &State, along: f64) -> Landing {
    let (a, b) = (st.positions[FOE][0], st.positions[0][0]);
    let len = (b[0] - a[0]).hypot(b[2] - a[2]);
    let to = |i: usize| (b[i] + (b[i] - a[i]) / len * along * 6.0 * IN2M) as f32;
    MoveRules { rules_epoch: epoch }.plain_move(st, &table(), 0, [to(0), 0.0, to(2)], 6.0, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap()
}

/// In how many of the directions the first model stays where it stands.
fn stuck(epoch: u32, mm: f64, many: usize, step: usize) -> usize {
    (0..360).step_by(step).filter(|&deg| go(epoch, &stand(mm, many, deg as f64, 1.0), 1.0).arcs()[0] < 0.01).count()
}

#[test]
fn a_lone_model_one_inch_from_an_enemy_walks_away_in_every_direction() {
    for mm in [25.0, 32.0, 40.0, 50.0, 60.0, 100.0] {
        assert_eq!(stuck(LIVE, mm, 1, 1), 0, "{mm} mm");
    }
    for mm in [32.0, 40.0, 50.0, 60.0, 100.0] {
        assert!(stuck(198, mm, 1, 1) > 100, "{mm} mm: older games keep their moves");
    }
}

#[test]
fn the_near_model_of_a_unit_comes_along() {
    for many in [2, 3] {
        for mm in [25.0, 32.0, 40.0, 50.0, 60.0, 100.0] {
            assert_eq!(stuck(LIVE, mm, many, 5), 0, "{many} models, {mm} mm");
        }
        assert!(stuck(198, 40.0, many, 5) > 0, "{many} models: older games keep their moves");
    }
}

#[test]
fn a_way_out_never_leads_through_the_enemy() {
    // How near the two bases come on the way, inches; below 0 the model walks through the other one.
    let between = |epoch, st: &State| {
        let foe = table().to_inch(geom::to_f32(st.positions[FOE][0]));
        let land = go(epoch, st, -1.0);
        assert!(land.arcs()[0] > 1.0, "it moves");
        let near = land.trails[0].windows(2).map(|leg| point_seg_distance(foe, leg[0], leg[1])).fold(f64::INFINITY, f64::min);
        near - 2.0 * st.radii[FOE][0] / IN2M
    };
    // From 1" the way bends round the enemy, and the drawn way cuts that bend short by a little, in every epoch.
    for (gap, cut) in [(1.0, 0.2), (0.5, 0.001), (0.2, 0.001)] {
        for deg in (0..360).step_by(15) {
            let left = between(LIVE, &stand(32.0, 1, deg as f64, gap));
            assert!(left > gap - cut, "from {gap} inches, {deg} degrees: {left} inches between the bases on the way");
        }
    }
    assert!(between(198, &stand(32.0, 1, 0.0, 0.5)) < -1.0, "older games keep their moves");
}

/// The ring itself, 2" round the centre. A start on it lies a hair inside, as the rounding leaves it.
#[test]
fn the_whole_leg_decides_whether_the_ring_stops_it() {
    let stops = |whole_leg, from: [f32; 2], to: [f32; 2]| {
        let ring = [Zone { c: [0.0, 0.0], r: 2.0, whole_leg }];
        let answer = zone_stops(from, to, &ring[0]);
        // The search for the way and the placing of the formation ask the same question.
        assert_eq!(step_blocked(from, to, &[], &StepOpts::new(0.0, &ring)), answer, "the way, {from:?} to {to:?}");
        assert_eq!(wall_zone_blocked(from, to, &[], 0.0, &ring), answer, "the formation, {from:?} to {to:?}");
        answer
    };
    let (on, inside, outside) = ([1.99999, 0.0], [1.5, 0.0], [3.0, 0.0]);
    for from in [on, inside] {
        assert!(!stops(true, from, [5.0, 0.0]), "straight out of {from:?}");
        assert!(!stops(true, from, [from[0], 4.0]), "along the ring from {from:?}");
        assert!(stops(true, from, [-5.0, 0.0]), "from {from:?} through the model and out behind it");
        assert!(stops(true, from, [-1.0, 4.0]), "from {from:?} past the model, nearer to it on the way");
    }
    assert!(stops(true, outside, [-3.0, 0.0]) && stops(true, outside, inside), "no way in from outside");
    assert!(!stops(true, outside, [3.0, 5.0]));
    // Older games: nothing leaves the ring, and a model inside it may cross the enemy.
    assert!(stops(false, on, [5.0, 0.0]) && stops(false, on, [on[0], 4.0]));
    assert!(!stops(false, inside, [-5.0, 0.0]));
}
