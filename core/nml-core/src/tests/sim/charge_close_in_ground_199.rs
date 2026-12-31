//! The close-in of a charge and the pile-in keep the WHOLE base of a model out of ground it may not enter, from 199: Dangerous
//! ground, and a ruin on a way over 6", stay shut unless the unit takes its one test for this charge (`Toll`; GF / AoF Core
//! Rules v3.6.1, Terrain). Below 199 the centre alone was read, and a ruin not at all.

use crate::acts::{read_act_header, EPOCH_199_MARK_GRANTS as LIVE};
use crate::io;
use crate::mv::close_in::{table_charge_close_in, table_pile_in};
use crate::mv::close_route::{Ground, Toll};
use crate::state::{ProfileCache, State};
use crate::terrain::{is_dangerous, is_difficult, CellParams, PlainTerrain, Terrain, CONTAINER, DANGEROUS, FOREST, RUINS};
use crate::IN2M;
use serde_json::json;

const R_IN: f64 = 1.6;
/// The lane between two cells is 3" wide, its middle is here: a base of 1.6" grazes both, its centre runs clear.
const LANE: f64 = -1.5;

/// One charging model that landed at `at`, with `rules`, and its target (inches).
fn state(at: [f64; 2], r: f64, target: [f64; 2], rules: &[&str]) -> State {
    let profile = |id: &str, rules: &[&str]| json!({"unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": 1, "wounds_max": [1],
        "model_count": 1, "caster_value": 0, "base_radius": 0.0, "game_system": "gf", "faction_folder": "robot_legions", "special_rules": rules,
        "item_grants": [], "attached_hero_rules": [], "move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []});
    let unit = |player: i64, p: [f64; 2], r: f64| json!({"player": player, "alive": 1, "wounds": [1], "radii": [r * IN2M],
        "positions": [[p[0] * IN2M, 0.0, p[1] * IN2M]], "in_cover": false, "shaken": false, "fatigued": false, "activated": false, "casts": 0,
        "morale_bonus": 0, "aircraft": false, "dormant": false, "charge_no_difficult": rules.contains(&"Strider"), "ambush_arrived_round": -1, "earliest_arrival_round": -1, "wound_frac": 0.0,
        "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {}, "attached": [], "attached_to": ""});
    let head = json!({"kind": "header", "knobs": {}, "profiles": {"a": profile("a", rules), "b": profile("b", &[])}});
    let plain = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": unit(1, at, r), "b": unit(2, target, 0.5)}});
    let mut cache = ProfileCache::new(read_act_header(&head.to_string()).expect("header").profiles);
    io::state_from_json(&plain.to_string(), &mut cache, &mut None).expect("state")
}

/// Cells of 3" on a 6' x 4' table; `[15, 15]` starts at the table centre.
fn board(cells: &[[i32; 2]], kind: i32) -> Terrain {
    Terrain::build(&PlainTerrain {
        cells: cells.iter().map(|c| [f64::from(c[0]), f64::from(c[1]), f64::from(kind)]).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

fn spot(st: &State, u: usize) -> [f64; 2] {
    [st.positions[u][0][0] / IN2M, st.positions[u][0][2] / IN2M]
}

fn touching(st: &State, r: f64) -> bool {
    let (a, b) = (spot(st, 0), spot(st, 1));
    (a[0] - b[0]).hypot(a[1] - b[1]) - r - 0.5 <= 0.05
}

/// The charger stood at -6", landed at `x` and the target is behind the lane between two cells of `kind` (x 0" to 3").
fn through_the_lane(kind: i32, rules: &[&str], x: f64, epoch: u32) -> (usize, State) {
    lane_from(-6.0, &board(&[[15, 15], [15, 13]], kind), rules, x, Toll::Free, epoch)
}

/// The same from any start, on any board, with the Dangerous test the unit takes.
fn lane_from(from: f64, t: &Terrain, rules: &[&str], x: f64, toll: Toll, epoch: u32) -> (usize, State) {
    table_charge_close_in(&state([x, LANE], R_IN, [5.5, LANE], rules), t, 0, 1, &[[from * IN2M, 0.0, LANE * IN2M]], 12.0, toll, epoch).expect("one origin")
}

/// A lane too narrow for the base: the model moves up to the ground and no further. Its centre alone would run through.
#[test]
fn a_base_does_not_close_in_through_dangerous_ground() {
    for kind in [DANGEROUS, CONTAINER, FOREST] {
        assert!(touching(&through_the_lane(kind, &[], -2.0, LIVE - 1).1, R_IN), "below 199, ground {kind}");
        let end = spot(&through_the_lane(kind, &[], -2.0, LIVE).1, 0);
        // the round base first meets the two corners of the lane this far ahead of its centre
        let meets = -(R_IN * R_IN - LANE * LANE).sqrt();
        assert!(end[0] > -2.0 && end[0] <= meets + 0.01, "ground {kind}: {end:?}");
    }
}

/// A ruin is Unstable (3.6.1): without a test it stops a model whose whole way is over 6", straight or round a wall, and lets
/// one within 6" pass. The unit's test opens it, and Dangerous ground only when it was taken for that.
#[test]
fn a_ruin_stops_only_a_way_over_six_inches_without_a_test() {
    let (ruins, danger) = (board(&[[15, 15], [15, 13]], RUINS), board(&[[15, 15], [15, 13]], DANGEROUS));
    let closes = |t: &Terrain, from: f64, toll| touching(&lane_from(from, t, &[], -1.9, toll, LIVE).1, R_IN);
    assert_eq!([Toll::Free, Toll::Unstable, Toll::Dangerous].map(|x| closes(&ruins, -6.0, x)), [false, true, true]);
    assert_eq!([Toll::Free, Toll::Unstable, Toll::Dangerous].map(|x| closes(&danger, -6.0, x)), [false, false, true]);
    assert_eq!([-2.7, -2.6].map(|from| closes(&ruins, from, Toll::Free)), [false, true], "6.09\" and 5.99\" to contact");
}

/// Every spot at the target lies on Dangerous ground: only the test taken for it lets the model end there.
#[test]
fn a_model_ends_on_dangerous_ground_only_with_its_test() {
    let field = board(&[[15, 14], [16, 14], [17, 14], [16, 13], [16, 15]], DANGEROUS);
    let closes = |toll| touching(&lane_from(-6.0, &field, &[], -1.9, toll, LIVE).1, R_IN);
    assert_eq!([Toll::Free, Toll::Unstable, Toll::Dangerous].map(closes), [false, false, true]);
}

/// The way counts in full: 5.2" straight across a ruin, but round the wall in it 5.6" (free) or 6.7" (only with the test).
#[test]
fn a_way_round_a_wall_in_a_ruin_counts_in_full() {
    let round = |half_wall: f64, toll: Toll| {
        let t = Terrain::build(&PlainTerrain {
            cells: [[15.0, 15.0], [15.0, 14.0]].iter().map(|c| [c[0], c[1], f64::from(RUINS)]).collect(),
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        });
        let ground = Ground { t: &t, flying: false, difficult_in: 0.0, whole_base: true, toll, wide_in: 0.0 };
        ground.route_len(&mut [None, None], [-1.0, 0.0], [4.2, 0.0], 0.5, 12.0, &[], &[[[1.5, -half_wall], [1.5, half_wall]]], [36.0, 24.0])
    };
    assert!(round(0.5, Toll::Free).is_some_and(|l| l > 5.3 && l < 6.0), "{:?}", round(0.5, Toll::Free));
    assert_eq!(round(1.5, Toll::Free), None);
    assert!(round(1.5, Toll::Unstable).is_some_and(|l| l > 6.2 && l < 7.0), "{:?}", round(1.5, Toll::Unstable));
}

/// A model that landed in the lane has no way on that keeps clear: it keeps its landing spot.
#[test]
fn without_a_way_the_model_keeps_its_landing_spot() {
    let (n, end) = through_the_lane(DANGEROUS, &[], 1.0, LIVE);
    assert!(n == 0 && (spot(&end, 0)[0] - 1.0).abs() < 1e-6, "{:?}", spot(&end, 0));
    assert!(touching(&through_the_lane(DANGEROUS, &[], 1.0, LIVE - 1).1, R_IN), "below 199");
}

/// Flying passes over all of it, Strider through Difficult ground, but not through Dangerous ground.
#[test]
fn flying_and_strider_keep_what_they_may_do() {
    for (rule, kind, through) in [("Flying", DANGEROUS, true), ("Flying", FOREST, true), ("Strider", FOREST, true), ("Strider", DANGEROUS, false)] {
        assert_eq!(touching(&through_the_lane(kind, &[rule], -2.0, LIVE).1, R_IN), through, "{rule} over ground {kind}");
    }
}

/// The straight way grazes a Dangerous cell, another spot on the target's base is free: the model takes that one.
#[test]
fn another_way_into_contact_is_taken() {
    let (st, t) = (state([-4.0, -0.3], 0.5, [7.0, -0.3], &[]), board(&[[15, 15]], DANGEROUS));
    let from = [-4.0 * IN2M, 0.0, -0.3 * IN2M];
    for (epoch, grazes) in [(LIVE - 1, true), (LIVE, false)] {
        let (n, end) = table_charge_close_in(&st, &t, 0, 1, &[from], 12.0, Toll::Free, epoch).expect("one origin");
        let to = end.positions[0][0].map(|v| v as f32);
        assert!(n == 1 && touching(&end, 0.5), "{epoch}: {:?}", spot(&end, 0));
        assert_eq!(t.way_crosses(from.map(|v| v as f32), to, 0.5 * IN2M, is_dangerous), grazes, "{epoch}: {:?}", spot(&end, 0));
    }
}

/// The charged unit's pile-in reads the ground alike.
#[test]
fn a_pile_in_keeps_the_whole_base_out_too() {
    let (st, t) = (state([2.0, -0.3], 0.5, [-1.2, -0.3], &[]), board(&[[15, 15]], DANGEROUS));
    let ends = [LIVE - 1, LIVE].map(|epoch| table_pile_in(&st, &t, 1, 0, epoch));
    let crosses = |end: &State| t.way_crosses(st.positions[1][0].map(|v| v as f32), end.positions[1][0].map(|v| v as f32), 0.5 * IN2M, is_dangerous);
    assert!(ends[0].0 == 1 && crosses(&ends[0].1), "below 199");
    assert!(!crosses(&ends[1].1), "{:?}", spot(&ends[1].1, 1));
}

/// A pile-in stays under the 6" cap of Difficult ground, so it still goes through it at 199.
#[test]
fn a_pile_in_still_goes_through_difficult_ground() {
    let (st, t) = (state([2.0, -0.3], 0.5, [-1.2, -0.3], &[]), board(&[[15, 15], [15, 14]], FOREST));
    let (n, end) = table_pile_in(&st, &t, 1, 0, LIVE);
    assert!(n == 1 && touching(&end, 0.5), "{:?}", spot(&end, 1));
    assert!(t.way_crosses(st.positions[1][0].map(|v| v as f32), end.positions[1][0].map(|v| v as f32), 0.5 * IN2M, is_difficult));
}
