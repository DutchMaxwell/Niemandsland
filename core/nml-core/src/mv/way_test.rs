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

/// A 32 mm base and the centre distance two of them keep under the 1" rule.
const RADIUS_M: f64 = 0.016;
const KEEP: f64 = 2.0 * 0.016 / IN2M + 1.0;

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

/// The walked polyline of the one model, table-centred.
fn trail(land: &Landing) -> Vec<P> {
    land.trails[0].iter().map(|p| (f64::from(p[0]) - 24.0, f64::from(p[1]) - 24.0)).collect()
}

/// The least distance from `p` to any segment of `way`.
fn clearance(way: &[P], p: P) -> f64 {
    way.windows(2).map(|w| {
        let d = (w[1].0 - w[0].0, w[1].1 - w[0].1);
        let t = (((p.0 - w[0].0) * d.0 + (p.1 - w[0].1) * d.1) / (d.0 * d.0 + d.1 * d.1).max(1e-9)).clamp(0.0, 1.0);
        dist(p, (w[0].0 + d.0 * t, w[0].1 + d.1 * t))
    }).fold(f64::MAX, f64::min)
}

#[test]
fn a_friend_on_the_shared_way_is_walked_round() {
    let (start, marker, friend) = ((0.0, -12.0), (0.0, 12.0), (3.4, -9.0));
    let (end, land) = walk(&field(start, &[friend], &[], marker), &long_wall().build(), marker, 14.0, WAY);
    assert!(past_the_end(end, marker) <= past_the_end(friend, marker) - 3.0, "not past the friend: {end:?}");
    let near = clearance(&trail(&land), friend);
    assert!(near >= KEEP - 0.1, "walked {near:.2} from the friend's centre");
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
    let (start, marker) = ((0.0, -10.0), (0.0, 12.0));
    let walked = |centre: P, half: P, epoch| {
        let t = Board { pieces: vec![(centre, half, terrain::DANGEROUS)], ..Default::default() }.build();
        let (end, land) = walk(&field(start, &[], &[], marker), &t, marker, 12.0, epoch);
        (land.dangerous[0], dist(start, marker) - dist(end, marker), end)
    };
    // the control: a piece the walk before this went round
    for epoch in [WAY - 1, WAY] {
        let (hurt, gained, end) = walked((3.5, -3.0), (3.0, 3.0), epoch);
        assert!(!hurt && gained >= 10.0, "epoch {epoch}: dangerous {hurt}, gained {gained:.2}, ends {end:?}");
    }
    // a piece square on the line, which the walk before this clipped
    let (hurt, gained, end) = walked((0.0, -3.0), (1.5, 1.5), WAY);
    assert!(!hurt && gained >= 9.0, "dangerous {hurt}, gained {gained:.2}, ends {end:?}");
}

/// A marker 5" deep in Dangerous ground: nobody may rest there, so the walk ends at its edge, on the way as before it.
#[test]
fn a_marker_deep_in_dangerous_ground_is_approached_as_before() {
    let t = Board { pieces: vec![((0.0, 12.0), (5.0, 5.0), terrain::DANGEROUS)], ..Default::default() }.build();
    let (start, marker) = ((0.0, -6.0), (0.0, 12.0));
    let gap = |epoch| dist(walk(&field(start, &[], &[], marker), &t, marker, 18.0, epoch).0, marker);
    let (before, now) = (gap(WAY - 1), gap(WAY));
    assert!(now <= before + 0.05, "ends {now:.2} from the marker, was {before:.2}");
}

/// A wood across the whole table behind the strip: the band decides whether a move ends in it, never which way is walked.
#[test]
fn a_wood_behind_dangerous_ground_leaves_the_way_to_the_whole_way() {
    let (start, marker) = ((0.0, -10.0), (0.0, 12.0));
    let pieces = [((-6.0, -3.0), (18.0, 1.5), terrain::DANGEROUS), ((0.0, 2.5), (24.0, 1.5), terrain::FOREST)];
    let t = Board { pieces: pieces.to_vec(), ..Default::default() }.build();
    for rules in [vec![], vec!["Strider".to_string()]] {
        let mut st = field(start, &[], &[], marker);
        std::rc::Rc::get_mut(&mut st.profiles).unwrap().list[0].special_rules = rules.clone();
        for band in [10.0, 12.0] {
            let (end, land) = walk(&st, &t, marker, band, WAY);
            assert!(end.0.abs() < 1.0 && land.notes.way_through_danger, "{rules:?}: a {band} band ends at ({:.1}, {:.1})", end.0, end.1);
        }
    }
}

/// No Dangerous ground, nothing to weigh: a marker inside a wood is walked to as a player's order walks there.
#[test]
fn a_marker_in_a_wood_without_danger_is_approached_as_before() {
    let (start, marker) = ((0.0, -10.0), (0.0, 12.0));
    let t = Board { pieces: vec![((0.0, 12.0), (8.0, 6.0), terrain::FOREST)], ..Default::default() }.build();
    let st = field(start, &[], &[], marker);
    for band in [6.0, 12.0, 24.0] {
        let player = MoveRules { rules_epoch: WAY }
            .plain_move_player(&st, &t, 0, world(marker), band, true, true, FAST_PLANNER_GUARD)
            .unwrap();
        assert_eq!(walk(&st, &t, marker, band, WAY).1.end, player.end, "band {band}");
    }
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

/// Ten models of 25 mm as one AoF: Regiments block, anchored at `at`.
fn block_at(at: P) -> State {
    let mut st = units_state(vec![vec![[0.0; 3]; 10]], vec![vec![0.0125; 10]], vec![vec![]]);
    let profile = &mut std::rc::Rc::get_mut(&mut st.profiles).unwrap().list[0];
    (profile.game_system, profile.base_w_mm, profile.base_d_mm) = ("aofr".into(), 25.0, 25.0);
    let anchor = [at.0 * IN2M, 0.0, at.1 * IN2M];
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor, frontage: 5, start_models: 10 })];
    st.alive[0] = 10;
    let b = crate::regiment::block(&st, 0).unwrap();
    let slot = |i: usize| [b.half_extents[0] - 0.025 * ((i % 5) as f64 + 0.5), b.half_extents[1] - 0.025 * ((i / 5) as f64 + 0.5)];
    st.positions[0] = (0..10).map(|i| b.to_world(slot(i))).collect();
    st
}

/// A block turns and wheels as one (AoF: Regiments v3.6.1 pp. 7-8) and never takes the loose way.
#[test]
fn a_regiment_block_moves_as_before() {
    let t = long_wall().build();
    let mut st = block_at((0.0, -12.0));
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

/// No way round a strip across the whole table: the walk goes through it, Difficult paying the cap, Dangerous as before.
#[test]
fn a_strip_across_the_table_is_walked_through_as_before() {
    let (start, marker) = ((0.5, -2.5), (0.5, 12.0));
    for kind in [terrain::FOREST, terrain::DANGEROUS] {
        let t = Board { pieces: vec![((0.0, 1.5), (24.0, 1.5), kind)], ..Default::default() }.build();
        let gained = |epoch| walk(&field(start, &[], &[], marker), &t, marker, 12.0, epoch).0 .1 - start.1;
        let (before, now) = (gained(WAY - 1), gained(WAY));
        assert!(before >= 5.0 && now >= before - 0.05, "class {kind}: gains {now:.2}, was {before:.2}");
    }
}

/// A 3" bank across the whole table, ladders on both sides: the only way is up.
#[test]
fn a_climb_on_the_way_is_paid_out_of_the_band() {
    let cell = |x: usize, z: usize| (z * 16 + x) as u16;
    let mut level_in = vec![0.0; 256];
    for x in 0..16 {
        for z in 6..8 {
            level_in[usize::from(cell(x, z))] = 3.0;
        }
    }
    let ladders = (0..16).flat_map(|x| [[cell(x, 5), cell(x, 6)], [cell(x, 8), cell(x, 7)]]).collect();
    let tiers = TierGrid { nx: 16, nz: 16, cell_in: 3.0, level_in, ladders, stairs: Vec::new() };
    let t = Board { tiers: Some(tiers), ..Default::default() }.build();
    let (start, marker) = ((0.5, -9.0), (0.5, 12.0));
    // 3" to the edge and 3" up: 5" does not pay it, 8" does
    let (end, land) = walk(&field(start, &[], &[], marker), &t, marker, 5.0, WAY);
    assert!(land.climb_in == 0.0 && end.1 > -8.0 && end.1 < -6.0, "{:.2} climbed, ends {end:?}", land.climb_in);
    let (end, land) = walk(&field(start, &[], &[], marker), &t, marker, 8.0, WAY);
    let ground: f64 = trail(&land).windows(2).map(|w| dist(w[0], w[1])).sum();
    assert!(land.climb_in == 3.0 && end.1 > -6.0, "{:.2} climbed, ends {end:?}", land.climb_in);
    assert!(ground + land.climb_in <= 8.05, "ground {ground:.2} plus climb {:.2}", land.climb_in);
}

/// The sole model holding the marker is ordered to it: nothing to search, and nothing breaks.
#[test]
fn a_unit_on_the_marker_is_ordered_to_it() {
    let marker = (0.0, 0.0);
    for start in [marker, (0.0001, 0.0)] {
        let open = Board::default().build();
        let at = |epoch| walk(&field(start, &[], &[], marker), &open, marker, 3.0, epoch).0;
        assert_eq!(at(WAY), at(WAY - 1), "from {start:?}");
    }
}

/// A strip of Difficult ground some way off: one move and two in a row gain what they gained before (within the slant of
/// the way).
#[test]
fn a_strip_further_off_costs_no_ground() {
    let (start, marker) = ((0.5, -12.0), (0.5, 12.0));
    for (off, deep) in [(5.0, 3.0), (7.0, 3.0), (9.0, 3.0), (11.0, 3.0), (7.0, 1.0), (9.0, 1.0), (10.0, 1.0)] {
        let strip = ((0.0, start.1 + off + deep / 2.0), (24.0, deep / 2.0), terrain::FOREST);
        let t = Board { pieces: vec![strip], ..Default::default() }.build();
        let gained = |epoch| {
            let one = walk(&field(start, &[], &[], marker), &t, marker, 12.0, epoch).0;
            let two = walk(&field(one, &[], &[], marker), &t, marker, 12.0, epoch).0;
            (one.1 - start.1, two.1 - start.1)
        };
        let (before, now) = (gained(WAY - 1), gained(WAY));
        assert!(now.0 >= before.0 - 0.15 && now.1 >= before.1 - 0.15, "{off} off, {deep} deep: {now:?}, was {before:?}");
    }
}

/// A wall across the table with one 4" passage at `x`.
fn one_passage(x: f64) -> Board {
    Board { walls: vec![((-24.0, -6.0), (x - 2.0, -6.0)), ((x + 2.0, -6.0), (24.0, -6.0))], ..Default::default() }
}

#[test]
fn with_no_way_open_the_unit_walks_up_to_the_enemy_that_holds_it() {
    // the passage lies to the side of the straight line, so only the way through it leads there
    let (start, marker, foe) = ((-6.0, -9.0), (-6.0, 12.0), (4.0, -6.0));
    let (end, _) = walk(&field(start, &[], &[foe], marker), &one_passage(4.0).build(), marker, 6.0, WAY);
    assert!(dist(start, foe) - dist(end, foe) >= 5.0, "came {:.2} nearer the passage", dist(start, foe) - dist(end, foe));
    assert!(dist(end, foe) >= KEEP - 0.05, "inside the 1\" keep-off at {end:?}");
}

#[test]
fn a_wood_and_an_enemy_in_the_way_are_both_walked_up_to() {
    // behind the passage a wood reaches across the table: the only way runs past the enemy and through it
    let (start, marker, foe) = ((-6.0, -12.0), (-6.0, 12.0), (0.0, -6.0));
    let mut t = one_passage(0.0);
    t.pieces.push(((0.0, 3.0), (24.0, 3.0), terrain::FOREST));
    let (end, _) = walk(&field(start, &[], &[foe], marker), &t.build(), marker, 6.0, WAY);
    assert!(dist(start, foe) - dist(end, foe) >= 5.0, "came {:.2} nearer the passage", dist(start, foe) - dist(end, foe));
    assert!(dist(end, foe) >= KEEP - 0.05, "inside the 1\" keep-off at {end:?}");
}

#[test]
fn a_passage_far_to_the_side_is_found() {
    let (start, marker) = ((-18.0, -9.0), (-18.0, 12.0));
    let (end, _) = walk(&field(start, &[], &[], marker), &one_passage(6.0).build(), marker, 6.0, WAY);
    assert!(dist(start, (6.0, -6.0)) - dist(end, (6.0, -6.0)) >= 5.0, "did not set out for the passage: {end:?}");
}

#[test]
fn a_zone_the_way_only_touches_does_not_cut_it() {
    // one enemy holds the passage, the other stands exactly its keep-off beside the way there
    let (start, marker) = ((0.0, -15.0), (0.0, 12.0));
    let foes = [(KEEP - 0.00001, -12.0), (0.0, -6.0)];
    let (end, _) = walk(&field(start, &[], &foes, marker), &one_passage(0.0).build(), marker, 6.0, WAY);
    // the walk rounds that enemy by a hair; cut at the touching point it would stop after 3"
    assert!(dist(start, end) >= 5.5, "gave up legal ground, stands at {end:?}");
}

#[test]
fn a_unit_already_at_the_enemy_stands() {
    let (start, marker, foe) = ((0.0, -6.0 - KEEP - 0.05), (0.0, 12.0), (0.0, -6.0));
    let (end, _) = walk(&field(start, &[], &[foe], marker), &one_passage(0.0).build(), marker, 6.0, WAY);
    assert!(dist(end, foe) >= KEEP - 0.05, "inside the 1\" keep-off at {end:?}");
    assert!(dist(end, start) <= 0.05, "moved to {end:?}");
}

/// The band a marker order is granted, before any terrain cap, when the caller hands over the whole 12".
fn granted(st: &State, marker: P) -> f64 {
    walk(st, &Board::default().build(), marker, 12.0, WAY).1.budget_in
}

/// Only the joined hero is left: the line to the marker is measured from them, wherever on the table they stand.
#[test]
fn a_lone_joined_hero_is_granted_the_line_from_where_they_stand() {
    for x in [-6.0, 12.0] {
        let mut st = units_state(vec![vec![], vec![world((x, 0.0))]], vec![vec![], vec![RADIUS_M]], vec![vec![1], vec![]]);
        st.objectives = vec![Objective { pos: world((x + 6.0, 0.0)).map(f64::from), owner: 0 }];
        let band = granted(&st, (x + 6.0, 0.0));
        assert!((band - 6.0).abs() < 0.05, "at x = {x}: granted {band:.2}");
    }
}

/// A marker nearer the edge than the table's margin is still the marker of the clamped goal, loose unit and block.
#[test]
fn a_marker_at_the_table_edge_is_still_a_marker() {
    let marker = (23.5, 0.0);
    let loose = granted(&field((19.5, 0.0), &[], &[], marker), marker);
    assert!(loose <= 4.05, "loose: granted {loose:.2}");
    let mut st = block_at((18.0, 0.0));
    st.objectives = vec![Objective { pos: world(marker).map(f64::from), owner: 0 }];
    let block = granted(&st, marker);
    assert!(block < 7.0, "block: granted {block:.2}");
}

/// The straight line is measured over the table: standing 3" up adds nothing to it.
#[test]
fn a_model_above_the_table_is_granted_the_line_over_the_table() {
    let marker = (4.0, 0.0);
    let mut st = field((0.0, 0.0), &[], &[], marker);
    st.positions[0][0][1] = 3.0 * IN2M;
    let band = granted(&st, marker);
    assert!((band - 4.0).abs() < 0.05, "granted {band:.2}");
}

/// Dangerous ground across the line with its only open end 12" off to the side: round it is about 13" more than through
/// it. Which way is walked must not hang on where the band happens to end on the straight line.
#[test]
fn the_computer_does_not_walk_far_round_dangerous_ground() {
    let (start, marker) = ((0.0, -10.0), (0.0, 12.0));
    let t = Board { pieces: vec![((-6.0, -3.0), (18.0, 1.5), terrain::DANGEROUS)], ..Default::default() }.build();
    let st = field(start, &[], &[], marker);
    let gained = |band, epoch| dist(start, marker) - dist(walk(&st, &t, marker, band, epoch).0, marker);
    for band in [6.0, 12.0] {
        let now = gained(band, WAY);
        assert!(now >= band - 0.5, "a {band} band gains {now:.2}");
        assert!(walk(&st, &t, marker, band, WAY).1.notes.way_through_danger, "the {band} move says nothing");
    }
    // on a short search the way round is found only by the last, longer look: it is weighed all the same
    let late = MoveRules { rules_epoch: WAY }.plain_move(&st, &t, 0, world(marker), 12.0, true, true, 64).unwrap();
    assert!(late.notes.way_through_danger, "a way round that is found late is not weighed");
    // an enemy holds the only gap: a way round that never arrives is not the cheaper one
    let pieces = [((-6.0, -3.0), (18.0, 1.5)), ((20.0, -3.0), (4.0, 1.5))].map(|(c, h)| (c, h, terrain::DANGEROUS));
    let shut = Board { pieces: pieces.to_vec(), ..Default::default() }.build();
    let end = walk(&field(start, &[], &[(14.0, -3.0)], marker), &shut, marker, 12.0, WAY).0;
    let held = dist(start, marker) - dist(end, marker);
    assert!(held >= 11.5, "with the gap held a 12 band gains {held:.2}");
    let before = gained(12.0, WAY - 1);
    assert!(before < 6.0, "an earlier game walks as it did, gaining {before:.2}");
    // a player's order takes no test the player did not ask for
    let auto = MoveRules { rules_epoch: WAY }
        .plain_move_player(&st, &t, 0, world(marker), 12.0, true, true, FAST_PLANNER_GUARD)
        .unwrap();
    assert!(!auto.dangerous[0], "the player's order walks into it");
}
