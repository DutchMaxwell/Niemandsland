//! A plain move whose goal is a marker takes the way to it: the way is searched whole, then cut at the band.
//! Hand-built boards of 4x4 ft; every length in this file is in INCHES.

use super::{
    step::{tests::units_state, Landing, MoveRules},
    FAST_PLANNER_GUARD,
};
use crate::acts::PENDING_EPOCH_WAY_TO_MARKER as WAY;
use crate::state::{Objective, RegimentPose, State};
use crate::terrain::{self, CellParams, Obb, PlainTerrain, Terrain, TierGrid};
use crate::IN2M;

/// A 32 mm base.
const RADIUS_M: f64 = 0.016;

type P = (f64, f64);

fn world(p: P) -> [f32; 3] {
    [(p.0 * IN2M) as f32, 0.0, (p.1 * IN2M) as f32]
}

fn dist(a: P, b: P) -> f64 {
    (a.0 - b.0).hypot(a.1 - b.1)
}

#[derive(Default)]
struct Board {
    walls: Vec<(P, P)>,
    /// `(centre, half extents, terrain class)`.
    pieces: Vec<(P, P, i32)>,
    tiers: Option<TierGrid>,
}

impl Board {
    fn build(&self) -> Terrain {
        let m = |v: f64| v * IN2M;
        Terrain::build(&PlainTerrain {
            walls: self.walls.iter().map(|(a, b)| [[m(a.0), m(a.1)], [m(b.0), m(b.1)]]).collect(),
            sandbox: self
                .pieces
                .iter()
                .map(|&(c, he, kind)| Obb { c: [m(c.0), m(c.1)], he: [m(he.0), m(he.1)], yaw: 0.0, kind, slabs: vec![] })
                .collect(),
            tiers: self.tiers.clone(),
            cell_params: CellParams {
                table_size_feet: [4.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        })
    }
}

/// Unit 0 moves; `friends` share its side, `foes` do not. One model each. The one marker stands on `marker`.
fn field(at: P, friends: &[P], foes: &[P], marker: P) -> State {
    let all: Vec<P> = [at].into_iter().chain(friends.iter().copied()).chain(foes.iter().copied()).collect();
    let n = all.len();
    let mut st = units_state(all.iter().map(|&p| vec![world(p)]).collect(), vec![vec![RADIUS_M]; n], vec![vec![]; n]);
    for i in 0..n {
        st.player[i] = i64::from(i > friends.len());
    }
    let w = world(marker);
    st.objectives = vec![Objective { pos: w.map(f64::from), owner: 0 }];
    st
}

/// Where the model ends and what it walked; no plain move is ever longer than its band.
fn walk(st: &State, t: &Terrain, marker: P, band: f64, epoch: u32) -> (P, Landing) {
    let land = MoveRules { rules_epoch: epoch }
        .plain_move(st, t, 0, world(marker), band, true, true, FAST_PLANNER_GUARD)
        .unwrap();
    assert!(land.arc_in <= band + 0.05, "walked {:.2} of a {band} band", land.arc_in);
    let end = (f64::from(land.end[0][0]) / IN2M, f64::from(land.end[0][2]) / IN2M);
    println!("end ({:.2}, {:.2}) walked {:.2} climb {:.2}", end.0, end.1, land.arc_in, land.climb_in);
    (end, land)
}

/// A wall across the table with its open end at x = 6.
fn long_wall() -> Board {
    Board { walls: vec![((-24.0, -6.0), (6.0, -6.0))], ..Default::default() }
}

/// The way past the open end of `long_wall` to `marker`.
fn past_the_end(p: P, marker: P) -> f64 {
    let corner = (6.7, -6.0);
    if p.1 < -6.0 { dist(p, corner) + dist(corner, marker) } else { dist(p, marker) }
}

#[test]
fn the_way_round_a_wall_shortens_by_the_band() {
    let (start, marker) = ((0.0, -12.0), (0.0, 12.0));
    let (end, _) = walk(&field(start, &[], &[], marker), &long_wall().build(), marker, 6.0, WAY);
    let gained = past_the_end(start, marker) - past_the_end(end, marker);
    assert!(gained >= 5.0, "the way shortened by {gained:.2} of a 6 band");
}

#[test]
fn a_friend_on_the_corner_is_walked_round() {
    let (start, marker, friend) = ((0.0, -12.0), (0.0, 12.0), (7.0, -6.0));
    let (end, _) = walk(&field(start, &[friend], &[], marker), &long_wall().build(), marker, 6.0, WAY);
    let gained = past_the_end(start, marker) - past_the_end(end, marker);
    assert!(gained >= 4.0, "the way shortened by {gained:.2} of a 6 band");
    assert!(dist(end, friend) >= 2.0 * RADIUS_M / IN2M - 0.05, "stands on the friend at {end:?}");
}

#[test]
fn a_platform_that_leads_nowhere_is_not_climbed() {
    // 12"x6" platform, 3" high, its ladders on the near side only: the far side is a cliff.
    let (nx, cell) = (16usize, |x: usize, z: usize| (z * 16 + x) as u16);
    let mut level_in = vec![0.0; nx * nx];
    for x in 6..10 {
        for z in 6..8 {
            level_in[usize::from(cell(x, z))] = 3.0;
        }
    }
    let ladders = (6..10).map(|x| [cell(x, 5), cell(x, 6)]).collect();
    let tiers = TierGrid { nx: 16, nz: 16, cell_in: 3.0, level_in, ladders, stairs: Vec::new() };
    let t = Board { tiers: Some(tiers), ..Default::default() }.build();
    let (start, marker) = ((1.0, -10.0), (0.0, 12.0));
    let way = |p: P| {
        [-6.7, 6.7].iter().map(|&x| {
            let (near, far): (P, P) = ((x, -6.0), (x, 0.0));
            if p.1 < -6.0 { dist(p, near) + 6.0 + dist(far, marker) } else { dist(p, far) + dist(far, marker) }
        }).fold(f64::MAX, f64::min)
    };
    let (end, land) = walk(&field(start, &[], &[], marker), &t, marker, 8.0, WAY);
    assert_eq!(land.climb_in, 0.0, "climbed the dead end, ends {end:?}");
    assert!(way(start) - way(end) >= 6.0, "the way shortened by {:.2} of an 8 band", way(start) - way(end));
}

#[test]
fn a_passage_an_enemy_holds_is_not_walked_toward_while_a_long_way_is_open() {
    let mut b = long_wall();
    b.walls = vec![((-24.0, -6.0), (-2.0, -6.0)), ((2.0, -6.0), (6.0, -6.0))];
    let (start, marker, foe) = ((0.0, -12.0), (0.0, 12.0), (0.0, -6.0));
    let (end, _) = walk(&field(start, &[], &[foe], marker), &b.build(), marker, 6.0, WAY);
    let gained = past_the_end(start, marker) - past_the_end(end, marker);
    assert!(gained >= 5.0, "the way shortened by {gained:.2} of a 6 band");
}

#[test]
fn a_marker_nobody_can_stand_on_is_approached_to_within_three_inches() {
    let (start, marker) = ((0.0, -12.0), (0.0, 12.0));
    let (end, _) = walk(&field(start, &[], &[marker], marker), &long_wall().build(), marker, 60.0, WAY);
    assert!(dist(end, marker) <= 3.0, "ends {:.2} from the marker", dist(end, marker));
}

#[test]
fn the_way_does_not_lead_through_dangerous_ground() {
    let t = Board { pieces: vec![((0.0, -3.0), (6.0, 3.0), terrain::DANGEROUS)], ..Default::default() }.build();
    let (start, marker) = ((0.0, -10.0), (0.0, 12.0));
    let (end, land) = walk(&field(start, &[], &[], marker), &t, marker, 12.0, WAY);
    assert!(!land.dangerous[0], "walked into the dangerous ground to {end:?}");
}

#[test]
fn a_way_through_difficult_ground_keeps_the_six_inch_cap() {
    let mut b = long_wall();
    b.pieces = vec![((6.0, -9.0), (9.0, 3.0), terrain::FOREST)];
    let (start, marker) = ((0.0, -12.0), (0.0, 12.0));
    let (_, land) = walk(&field(start, &[], &[], marker), &b.build(), marker, 12.0, WAY);
    assert!((5.5..=6.05).contains(&land.arc_in), "walked {:.2} of the 6 that difficult ground leaves", land.arc_in);
}

#[test]
fn an_open_table_and_an_earlier_game_move_as_before() {
    let (start, marker) = ((0.0, -12.0), (9.0, 12.0));
    let open = Board::default().build();
    let st = field(start, &[], &[], marker);
    assert_eq!(walk(&st, &open, marker, 6.0, WAY).0, walk(&st, &open, marker, 6.0, WAY - 1).0);
    let t = long_wall().build();
    let (before, _) = walk(&field(start, &[], &[], marker), &t, marker, 6.0, WAY - 1);
    assert!(before.0.abs() < 4.0, "an earlier game walks toward the wall as it did, not to {before:?}");
}

/// A block turns and wheels as one (AoF: Regiments v3.6.1 pp. 7-8) and never takes the loose way.
#[test]
fn a_regiment_block_moves_as_before() {
    let t = long_wall().build();
    let mut st = units_state(vec![vec![[0.0; 3]; 10]], vec![vec![0.0125; 10]], vec![vec![]]);
    let profile = &mut std::rc::Rc::get_mut(&mut st.profiles).unwrap().list[0];
    (profile.game_system, profile.base_w_mm, profile.base_d_mm) = ("aofr".into(), 25.0, 25.0);
    let anchor = [0.0, 0.0, -12.0 * IN2M];
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor, frontage: 5, start_models: 10 })];
    st.alive[0] = 10;
    let b = crate::regiment::block(&st, 0).unwrap();
    let slot = |i: usize| [b.half_extents[0] - 0.025 * ((i % 5) as f64 + 0.5), b.half_extents[1] - 0.025 * ((i / 5) as f64 + 0.5)];
    st.positions[0] = (0..10).map(|i| b.to_world(slot(i))).collect();
    let marker = (0.0, 12.0);
    st.objectives = vec![Objective { pos: world(marker).map(f64::from), owner: 0 }];
    let moved = |epoch| {
        let land = MoveRules { rules_epoch: epoch }
            .plain_move(&st, &t, 0, world(marker), 6.0, true, true, FAST_PLANNER_GUARD)
            .unwrap();
        format!("{:?} {:?}", land.end, land.pose)
    };
    assert!(moved(WAY).contains("Some"), "not a block move: {}", moved(WAY));
    assert_eq!(moved(WAY), moved(WAY - 1));
}
