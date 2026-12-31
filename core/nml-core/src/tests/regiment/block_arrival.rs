//! A regiment arrives from reserve as one block. Book: AoF: Regiments Advanced Rules v3.6.1, Ambush (within 1" of a table
//! edge, over 9" from the enemy) and General Movement (1" from other units). Metres, a 6 ft x 4 ft table.
use crate::deployment::{ArrivalBeacon, ArrivalEnemy, ArrivalFacts, ArrivalPlan, ArrivalZone, Occupied, Rect};
use crate::regiment::{obb_disc_gap_m, obb_gap_m};
use crate::regiment_arrival::{arriving_block, Base, BlockArrival};
use crate::terrain::{obb_edges_m, CellParams, Obb, PlainTerrain, Terrain, DANGEROUS};
use crate::IN2M;

const HALF: (f64, f64) = (36.0 * IN2M, 24.0 * IN2M);
const PAD: f64 = 0.0125;

fn table() -> ArrivalZone {
    ArrivalZone::Rect(Rect::new(-HALF.0, -HALF.1, 2.0 * HALF.0, 2.0 * HALF.1))
}

fn foe(x: f64, z: f64) -> ArrivalEnemy {
    ArrivalEnemy { pos: (x * IN2M, z * IN2M), min_dist_m: 0.0, pad_m: PAD }
}

struct Ask {
    zone: ArrivalZone,
    objective: (f64, f64),
    occupied: Vec<Occupied>,
    enemies: Vec<ArrivalEnemy>,
    beacons: Vec<ArrivalBeacon>,
    band_in: f64,
    board: Terrain,
}

impl Ask {
    fn new(objective_in: (f64, f64), enemies: Vec<ArrivalEnemy>) -> Ask {
        let objective = (objective_in.0 * IN2M, objective_in.1 * IN2M);
        Ask { zone: table(), objective, occupied: vec![], enemies, beacons: vec![], band_in: 1.0, board: Terrain::absent() }
    }

    fn plan(&self, block: &[Base]) -> Option<ArrivalPlan> {
        let facts = ArrivalFacts { own_ring_m: 9.0 * IN2M, own_edge_band_m: self.band_in * IN2M, special_rules: Some(&[]), ..Default::default() };
        let (zone, objectives) = (&self.zone, [self.objective]);
        BlockArrival { zone, shape: None, objectives: &objectives, occupied: &self.occupied, enemies: &self.enemies, beacons: &self.beacons,
            facts: &facts, board: &self.board }.plan(block)
    }
}

/// The square bases of the landed models, `side` metres wide.
fn bases(plan: &ArrivalPlan, side: f64) -> Vec<Obb> {
    let yaw = plan.yaw.expect("a block has a front");
    plan.positions.iter().map(|p| Obb { c: [p.0, p.1], he: [side / 2.0; 2], yaw, kind: crate::terrain::NONE, slabs: Vec::new() }).collect()
}

/// Inches from the closest corner of these bases to the closest table edge; below zero = over it.
fn edge_in(all: &[Obb]) -> f64 {
    let corners = all.iter().flat_map(|b| obb_edges_m(b.c, b.he, b.yaw).map(|(p, _)| p));
    corners.map(|p| (HALF.0 - p[0].abs()).min(HALF.1 - p[1].abs()) / IN2M).fold(f64::INFINITY, f64::min)
}

/// How well the block's front looks at `at`: 1 = straight at it.
fn looks_at(plan: &ArrivalPlan, at: (f64, f64)) -> f64 {
    let (to, yaw) = ((at.0 - plan.spot.0, at.1 - plan.spot.1), plan.yaw.unwrap());
    (to.0 * yaw.sin() + to.1 * yaw.cos()) / to.0.hypot(to.1)
}

/// Seven in ranks of five, so the last rank has empty files, land on the far edge with their front to the nearest of two enemies,
/// also when that front stands askew. A real base, not an empty file, is within the inch of the edge.
#[test]
fn an_ambusher_on_the_far_edge_faces_the_nearest_enemy() {
    let block = arriving_block([0.025; 2], 7, &[], 5);
    for near in [(0.0, 0.0), (-14.0, 6.0), (20.0, 4.0)] {
        let ask = Ask::new((0.0, 22.0), vec![foe(0.0, -22.0), foe(near.0, near.1)]);
        let plan = ask.plan(&block).expect("an empty table has room");
        let all = bases(&plan, 0.025);
        assert_eq!(all.len(), 7);
        assert!(plan.spot.1 > 0.0 && looks_at(&plan, ask.enemies[1].pos) > 0.9999, "{near:?}: {plan:?}");
        assert!((0.0..=1.0 + 1e-6).contains(&edge_in(&all)), "{near:?}: {} in from the edge", edge_in(&all));
        for (b, e) in all.iter().flat_map(|b| ask.enemies.iter().map(move |e| (b, e))) {
            assert!(obb_disc_gap_m(b, [e.pos.0, e.pos.1], PAD) >= 9.0 * IN2M - 1e-6);
        }
        for i in 0..7 {
            assert!((0..i).all(|k| obb_gap_m(&all[i], &all[k]) < 1e-4 || i / 5 != k / 5 || i - k > 1), "the rank has gaps");
        }
    }
}

/// Five 50 mm bases are a rectangle of 250 x 50 mm: its corners reach farther than the disc a loose unit of five gets. Between
/// a wall of units and the table edge every base keeps its inch and stays on the table.
#[test]
fn a_wide_block_beside_a_wall_of_units_keeps_its_inch() {
    let block = arriving_block([0.05; 2], 5, &[], 5);
    let mut ask = Ask::new((0.0, 21.0), vec![foe(0.0, -10.0)]);
    ask.occupied = (-9..=9).filter(|i| i % 7 != 0).map(|i| Occupied { pos: (f64::from(i) * 0.06, 18.0 * IN2M), radius: 0.025 }).collect();
    let plan = ask.plan(&block).expect("the wall ends");
    let all = bases(&plan, 0.05);
    assert!(edge_in(&all) >= -1e-6, "{plan:?}");
    for o in &ask.occupied {
        let square = Obb { c: [o.pos.0, o.pos.1], he: [o.radius; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
        let gap = all.iter().map(|b| obb_gap_m(b, &square)).fold(f64::INFINITY, f64::min);
        assert!(gap >= IN2M - 1e-6, "{} in from the unit at {:?}", gap / IN2M, o.pos);
    }
}

/// In a lane too narrow for the rank that faces the enemy it turns a quarter; in one too narrow for that as well it stays in reserve.
#[test]
fn without_room_for_its_front_it_turns_a_quarter_and_else_stays_in_reserve() {
    let block = arriving_block([0.05; 2], 5, &[], 5);
    let mut ask = Ask::new((0.0, 0.0), vec![foe(0.0, -40.0)]);
    ask.band_in = 0.0;
    let lane = |w: f64| ArrivalZone::Rect(Rect::new(-w / 2.0, -HALF.1, w, 2.0 * HALF.1));
    ask.zone = lane(0.3);
    assert!(looks_at(&ask.plan(&block).unwrap(), ask.enemies[0].pos) > 0.9999);
    ask.zone = lane(0.1);
    assert!(looks_at(&ask.plan(&block).unwrap(), ask.enemies[0].pos).abs() < 1e-6);
    ask.zone = lane(0.04);
    assert!(ask.plan(&block).is_none());
}

/// A joined Hero stands on his place of the block, and an Ambush Beacon lets the whole block land inside the enemy's 9".
#[test]
fn a_block_with_its_hero_lands_at_a_beacon() {
    let block = arriving_block([0.025; 2], 10, &[[0.05; 2]], 5);
    let mut ask = Ask::new((0.0, 0.0), vec![foe(4.0, 0.0)]);
    ask.band_in = 0.0;
    ask.beacons = vec![ArrivalBeacon { pos: (0.0, 0.0), radius_m: 6.0 * IN2M }];
    let plan = ask.plan(&block).unwrap();
    assert_eq!((plan.positions.len(), plan.beacon_index), (11, Some(0)));
    assert!(looks_at(&plan, ask.enemies[0].pos) > 0.9999);
    ask.beacons.clear();
    let plan = ask.plan(&block).unwrap();
    assert!(plan.beacon_index.is_none() && plan.spot.0.hypot(plan.spot.1) > 4.0 * IN2M, "{plan:?}");
}

/// The enemy's own base, 25 mm square and turned by 45 degrees: its corner is what the arriving front comes closest to.
fn turned_foe(e: &ArrivalEnemy) -> Obb {
    Obb { c: [e.pos.0, e.pos.1], he: [PAD; 2], yaw: std::f64::consts::FRAC_PI_4, kind: crate::terrain::NONE, slabs: Vec::new() }
}

/// The corner of the enemy's base counts, wherever the search grid lies to it: over 9", and over a ring of 12" that its unit keeps.
#[test]
fn a_corner_of_the_enemy_never_enters_its_ring() {
    let block = arriving_block([0.025; 2], 10, &[], 5);
    for ring_in in [9.0, 12.0] {
        for mm in 0..30 {
            let mut ask = Ask::new((0.0, 22.0), vec![ArrivalEnemy { min_dist_m: ring_in * IN2M, ..foe(0.0, 12.0 - f64::from(mm) / 25.4) }]);
            ask.band_in = 0.0;
            let plan = ask.plan(&block).expect("a table has room");
            let gap = bases(&plan, 0.025).iter().map(|b| obb_gap_m(b, &turned_foe(&ask.enemies[0]))).fold(f64::INFINITY, f64::min);
            assert!(gap > ring_in * IN2M, "{} in from the enemy, {mm} mm on: {plan:?}", gap / IN2M);
        }
    }
}

/// A friend who stands where the short last rank has no model is in nobody's way: the block takes the same spot as without him.
#[test]
fn an_empty_file_takes_no_room() {
    let block = arriving_block([0.05; 2], 7, &[], 5);
    let mut ask = Ask::new((0.0, 0.0), vec![foe(0.0, -30.0)]);
    ask.band_in = 0.0;
    let alone = ask.plan(&block).unwrap();
    let (s, c) = alone.yaw.unwrap().sin_cos();
    let friend = (alone.positions[0].0 - 0.075 * s, alone.positions[0].1 - 0.075 * c);
    let friends = Obb { c: [friend.0, friend.1], he: [PAD; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    assert!(bases(&alone, 0.05).iter().all(|b| obb_gap_m(b, &friends) > IN2M), "fixture: an inch is free all round");
    ask.occupied = vec![Occupied { pos: friend, radius: PAD }];
    assert_eq!(ask.plan(&block).unwrap(), alone);
}

/// Ten Ambushers on 25 mm, five wide, with a Hero on 50 mm. They want to stand at `x` with the enemy straight across the table.
fn with_a_big_hero(x: f64) -> (Vec<Base>, Ask) {
    let foe = ArrivalEnemy { pos: (x, 0.3), min_dist_m: 0.0, pad_m: PAD };
    (arriving_block([0.025; 2], 10, &[[0.05; 2]], 5), Ask::new((x / IN2M, -0.3 / IN2M), vec![foe]))
}

/// A 6 ft x 4 ft table on the 3" grid.
fn board(cells: Vec<[f64; 3]>, walls: Vec<[[f64; 2]; 2]>) -> Terrain {
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    Terrain::build(&PlainTerrain { cells, walls, cell_params, ..Default::default() })
}

/// The ground is read under the Hero's own square base: a walking block does not put a corner of it on Dangerous ground.
#[test]
fn a_big_heros_corner_stays_off_dangerous_ground() {
    let (block, mut ask) = with_a_big_hero(0.1356);
    let patch = Obb { c: [1.5 * IN2M, -19.5 * IN2M], he: [1.5 * IN2M; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    let on_it = |plan: &ArrivalPlan| {
        let yaw = plan.yaw.unwrap();
        let sizes = std::iter::repeat_n(PAD, 10).chain([0.025]);
        plan.positions.iter().zip(sizes).any(|(p, h)| obb_gap_m(&Obb { c: [p.0, p.1], he: [h; 2], yaw, ..patch.clone() }, &patch) <= 0.0)
    };
    assert!(on_it(&ask.plan(&block).unwrap()), "fixture: nothing of the block would stand there");
    ask.board = board(vec![[15.0, 8.0, f64::from(DANGEROUS)]], vec![]);
    let plan = ask.plan(&block).unwrap();
    assert!(!on_it(&plan), "{plan:?}");
}

/// Each base keeps its own distance from a wall: 28 mm from the outer 25 mm base is room enough, however big the Hero in the other files is.
#[test]
fn a_wall_beside_the_small_bases_is_not_measured_from_the_hero() {
    let (block, mut ask) = with_a_big_hero(-0.0144);
    let clear = ask.plan(&block).unwrap();
    let outer = clear.positions.iter().map(|p| p.0 + PAD).fold(f64::NEG_INFINITY, f64::max);
    assert!((0.02..0.0325).contains(&(3.0 * IN2M - outer)), "fixture: {outer}");
    ask.board = board(vec![], vec![[[3.0 * IN2M, -21.0 * IN2M], [3.0 * IN2M, -18.0 * IN2M]]]);
    assert_eq!(ask.plan(&block).unwrap(), clear);
}
