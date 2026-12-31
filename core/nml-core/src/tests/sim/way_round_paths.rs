//! `mv::way_round`: one model's way round other units. It is the straight line while that is clear, close to the shortest way that keeps
//! its room, and nothing when no way fits the inches.

mod ways {
    use crate::mv::close_route::{dist, pseg, Disc, Ground, Seg, Toll, WALL_CLEAR_IN};
    use crate::mv::way_round::{length, way_round, with_room};
    use crate::terrain::{CellParams, PlainTerrain, Terrain, DANGEROUS, FOREST};
    use crate::IN2M;

    const HALF: [f64; 2] = [36.0, 24.0];
    /// A 32 mm base.
    const R: f64 = 0.63;
    const NO_WALL: &[Seg] = &[];

    fn board(cells: Vec<[f64; 3]>) -> Terrain {
        Terrain::build(&PlainTerrain {
            cells,
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    fn walker(t: &Terrain) -> Ground<'_> {
        Ground { t, flying: false, difficult_in: 0.0, whole_base: true, toll: Toll::Free, wide_in: 0.0 }
    }

    /// The other unit's bases with the room the way leaves them.
    fn others(at: &[[f64; 2]], p: [f64; 2], c: [f64; 2]) -> Vec<Disc> {
        at.iter().map(|&q| with_room(Disc { c: q, r: R }, p, c, R)).collect()
    }

    #[test]
    fn a_clear_line_stays_the_line() {
        let t = board(vec![]);
        let (p, c) = ([-5.0, 0.0], [5.0, 0.0]);
        let way = way_round(&walker(&t), p, c, R, 12.0, &others(&[[0.0, 4.0]], p, c), NO_WALL, HALF);
        assert_eq!(way, Some(vec![p, c]));
        assert!(way_round(&walker(&t), p, c, R, 9.9, &[], NO_WALL, HALF).is_none(), "longer than the allowance");
    }

    /// 11" straight through one figure. The shortest way that keeps 1" is known: two tangents and an arc.
    #[test]
    fn round_one_figure_it_is_the_shortest_way_with_an_inch_of_room() {
        let t = board(vec![]);
        let (p, c, room) = ([-5.5, 0.0], [5.5, 0.0], 2.0 * R + 1.0);
        let shortest = 2.0 * (5.5f64.powi(2) - room * room).sqrt() + room * (std::f64::consts::PI - 2.0 * (room / 5.5).acos());
        let discs = others(&[[0.0, 0.0]], p, c);
        let way = way_round(&walker(&t), p, c, R, shortest + 0.01, &discs, NO_WALL, HALF).expect("it fits");
        assert_eq!((way[0], way[way.len() - 1]), (p, c));
        assert!(length(&way) >= shortest - 0.001, "{:.3} is shorter than the shortest way {shortest:.3}", length(&way));
        for leg in way.windows(2) {
            assert!(walker(&t).leg_clear(leg[0], leg[1], 0.0, R, &discs, NO_WALL), "{leg:?} comes closer than 1\"");
        }
        assert!(way_round(&walker(&t), p, c, R, shortest - 0.01, &discs, NO_WALL, HALF).is_none(), "0.01\" short of the shortest way");
    }

    /// A rank across the whole table, its figures 1" apart: no base passes between them.
    #[test]
    fn a_closed_rank_has_no_way() {
        let t = board(vec![]);
        let rank: Vec<[f64; 2]> = (-16..=16).map(|k| [0.0, k as f64 * (2.0 * R + 0.2)]).collect();
        let (p, c) = ([-5.0, 0.0], [5.0, 0.0]);
        assert!(way_round(&walker(&t), p, c, R, 70.0, &others(&rank, p, c), NO_WALL, HALF).is_none());
        let short: Vec<[f64; 2]> = rank.iter().copied().filter(|q| q[1].abs() < 3.0).collect();
        assert!(way_round(&walker(&t), p, c, R, 15.0, &others(&short, p, c), NO_WALL, HALF).is_some(), "round the end of a short one");
    }

    /// A figure that stands 0.4" from another may leave, and comes no closer on its way round; one that ends that close may too.
    #[test]
    fn a_start_that_is_too_close_may_leave_and_comes_no_closer() {
        let t = board(vec![]);
        let (near, far) = ([-2.0 * R - 0.4, 0.0], [6.0, 0.0]);
        for (p, c) in [(near, far), (far, near)] {
            let discs = others(&[[0.0, 0.0]], p, c);
            let way = way_round(&walker(&t), p, c, R, 12.0, &discs, NO_WALL, HALF).expect("it may leave");
            let gap = way.windows(2).map(|leg| pseg([0.0, 0.0], leg[0], leg[1]) - 2.0 * R).fold(f64::INFINITY, f64::min);
            assert!(gap > 0.4 - 0.002, "it came to {gap:.3}\"");
        }
    }

    /// The only gap lies in ground the model was not led into: that is no way for it. With that ground open it is one.
    #[test]
    fn it_does_not_choose_difficult_or_dangerous_ground() {
        let rank: Vec<[f64; 2]> = (-16..=16).map(|k| [0.0, k as f64 * (2.0 * R + 0.2)]).filter(|q| (q[1] - 6.0).abs() > 4.0).collect();
        let (p, c) = ([-5.0, 0.0], [5.0, 0.0]);
        for kind in [FOREST, DANGEROUS] {
            // Cells of 3", the middle of the table between cell 14 and cell 15: a strip 6" wide over the whole depth.
            let strip: Vec<[f64; 3]> = (0..30).flat_map(|z| [[14.0, z as f64, f64::from(kind)], [15.0, z as f64, f64::from(kind)]]).collect();
            let (bare, t) = (board(vec![]), board(strip));
            let ask = |g: &Ground| way_round(g, p, c, R, 24.0, &others(&rank, p, c), NO_WALL, HALF);
            assert!(ask(&walker(&bare)).is_some(), "fixture: the gap is wide enough");
            assert!(ask(&walker(&t)).is_none(), "it went over ground of kind {kind}");
            assert!(ask(&Ground { difficult_in: f64::INFINITY, toll: Toll::Dangerous, ..walker(&t) }).is_some(), "open ground of kind {kind}");
        }
    }

    /// The inches rolled at the start of an activation may lead through Difficult ground: counted over the whole way, not leg by leg.
    #[test]
    fn the_rolled_inches_of_difficult_ground_count_over_the_whole_way() {
        let rank: Vec<[f64; 2]> = (-16..=16).map(|k| [0.0, k as f64 * (2.0 * R + 0.2)]).filter(|q| (q[1] - 6.0).abs() > 4.0).collect();
        let (p, c) = ([-5.0, 0.0], [5.0, 0.0]);
        // The strip ends about 10.7" along the way, whose legs are 6.2" each.
        let t = board((0..30).flat_map(|z| [[14.0, z as f64, f64::from(FOREST)], [15.0, z as f64, f64::from(FOREST)]]).collect());
        let ask = |inches: f64| way_round(&Ground { difficult_in: inches, ..walker(&t) }, p, c, R, 24.0, &others(&rank, p, c), NO_WALL, HALF);
        assert!(ask(12.0).is_some(), "out of the forest before the inches are used up");
        assert!(ask(8.0).is_none(), "still in the forest after 8\"");
    }

    /// Every leg of the way keeps off the bases (centre distance `room`) and the way fits.
    fn stands(way: &[[f64; 2]], budget: f64, others: &[([f64; 2], f64)]) {
        assert!(length(way) <= budget, "{:.3} of {budget}", length(way));
        for (o, room) in others {
            let near = way.windows(2).map(|leg| pseg(*o, leg[0], leg[1])).fold(f64::INFINITY, f64::min);
            assert!(near >= room - 0.001, "{near:.4} from {o:?}, {room} is due");
        }
    }

    /// A small base walks half round a large one, touching the inch at both ends: 11.8" of a 12" move.
    #[test]
    fn half_round_a_large_base_fits_a_move_of_twelve() {
        let t = board(vec![]);
        let (p, c) = ([-3.75, 0.0], [3.75, 0.0]);
        let discs = [with_room(Disc { c: [0.0, 0.0], r: 1.75 }, p, c, 1.0)];
        let way = way_round(&walker(&t), p, c, 1.0, 12.0, &discs, NO_WALL, HALF).expect("11.8 fits in 12");
        stands(&way, 12.0, &[([0.0, 0.0], 3.75)]);
        let arc = 3.75 * std::f64::consts::PI;
        assert!((arc..arc + 0.02).contains(&length(&way)), "{:.4} over an arc of {arc:.4}", length(&way));
    }

    /// Between a figure and the table edge there is just room for the base: 0.11" wide, the only way.
    #[test]
    fn a_narrow_lane_along_the_table_edge_is_found() {
        let t = board(vec![]);
        let (p, c) = ([-5.5, 21.0], [5.5, 21.0]);
        let way = way_round(&walker(&t), p, c, R, 13.0, &others(&[[0.0, 21.0], [0.0, 17.0]], p, c), NO_WALL, HALF).expect("along the edge");
        stands(&way, 12.11, &[([0.0, 21.0], 2.26), ([0.0, 17.0], 2.26)]);
        assert!(way.iter().all(|q| q[1] <= HALF[1] - R + 0.001), "over the edge: {way:?}");
        // The figure 0.2" nearer to the edge: the base would hang over it.
        assert!(way_round(&walker(&t), p, c, R, 13.0, &others(&[[0.0, 21.2], [0.0, 17.0]], p, c), NO_WALL, HALF).is_none());
    }

    /// A small base stands at the rim of a large one: the way leaves the large one, goes round the small one and comes back to it.
    #[test]
    fn a_way_comes_back_to_the_base_it_has_left() {
        let t = board(vec![]);
        let discs = [Disc { c: [0.0, 0.0], r: 3.0 - R }, Disc { c: [0.0, 3.0], r: 1.0 - R }];
        let walls: [Seg; 1] = [[[0.0, -3.2], [0.0, -12.0]]];
        // Circles of 3" and 1", 3" apart: an arc on the large one, the line that touches both, the arc over the small one, and back.
        let turn = (2.0f64 / 3.0).acos();
        let shortest = 2.0 * (3.0 * (std::f64::consts::FRAC_PI_2 - turn) + 5.0f64.sqrt()) + 2.0 * turn;
        let way = way_round(&walker(&t), [-3.0, 0.0], [3.0, 0.0], R, 12.0, &discs, &walls, HALF).expect("over the small one");
        stands(&way, shortest + 0.02, &[([0.0, 0.0], 3.0), ([0.0, 3.0], 1.0)]);
        assert!(length(&way) > shortest - 0.01, "{:.4} is shorter than {shortest:.4}", length(&way));
    }

    /// Between a base and the end of a wall, in a gap just as wide as the mover: every leg handed on is clear by itself.
    #[test]
    fn through_a_gap_as_wide_as_the_base_every_leg_is_clear() {
        let t = board(vec![]);
        let g = walker(&t);
        let (p, c) = ([-7.0, 0.0], [-1.947015447052294, 1.8516577332008186]);
        let discs = [Disc { c: [-3.2656950470991433, 0.19463273603469133], r: 0.4908 }];
        let walls: [Seg; 1] = [[[-3.3604657696560025, 1.9820152390748262], [-3.2791971356957275, 5.643993961984847]]];
        let way = way_round(&g, p, c, R, 5.5, &discs, &walls, HALF).expect("through the gap");
        stands(&way, 5.5, &[(discs[0].c, discs[0].r + R)]);
        assert!(way.windows(2).all(|leg| g.leg_clear(leg[0], leg[1], 0.0, R, &discs, &walls)), "a leg is not clear: {way:?}");
    }

    /// Two ways of one length: the same one is taken in whatever order the other figures are listed.
    #[test]
    fn of_two_equal_ways_the_order_of_the_others_does_not_choose() {
        let t = board(vec![]);
        let (p, c) = ([4.0, 0.0], [20.0, 0.0]);
        let ask = |at: &[[f64; 2]]| way_round(&walker(&t), p, c, R, 18.0, &others(at, p, c), NO_WALL, HALF).expect("round both");
        assert_eq!(ask(&[[12.0, 1.0], [12.0, -1.0]]), ask(&[[12.0, -1.0], [12.0, 1.0]]));
    }

    /// Bases that overlap already: the mover may leave, and comes no closer on its way.
    #[test]
    fn a_base_that_overlaps_already_leaves_without_coming_closer() {
        let t = board(vec![]);
        let (p, c) = ([-1.1, 0.0], [4.0, 0.0]);
        let way = way_round(&walker(&t), p, c, R, 12.0, &others(&[[0.0, 0.0]], p, c), NO_WALL, HALF).expect("it may leave");
        stands(&way, 12.0, &[([0.0, 0.0], 1.1)]);
        // Exactly on the other's centre every way leads out.
        assert!(way_round(&walker(&t), [0.0, 0.0], c, R, 12.0, &others(&[[0.0, 0.0]], [0.0, 0.0], c), NO_WALL, HALF).is_some());
    }

    /// The judge is a search of its own over a fine grid, 16 directions, on boards of 1 to 30 bases, half of them with walls: whatever it finds the way round
    /// finds, and none longer.
    #[test]
    fn it_finds_every_way_a_fine_grid_finds() {
        const STEP: f64 = 0.2;
        const SPAN: (i32, i32) = (40, 36);
        let t = board(vec![]);
        let g = walker(&t);
        let at = |x: i32, y: i32| [f64::from(x) * STEP, f64::from(y) * STEP];
        let dirs: Vec<(i32, i32)> = (-2..=2).flat_map(|x| (-2..=2).map(move |y| (x, y))).filter(|&(x, y): &(i32, i32)| x * x + y * y == 5 || x.abs().max(y.abs()) == 1).collect();
        let mut seed = 11u64;
        let mut next = |a: f64, b: f64| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            a + (b - a) * ((seed >> 33) as f64 / (1u64 << 31) as f64)
        };
        let (mut found, mut boards, mut tried) = (0, 0, 0);
        while boards < 60 {
            tried += 1;
            let discs: Vec<Disc> = (0..1 + tried % 30).map(|_| Disc { c: [next(-5.0, 5.0), next(-6.0, 6.0)], r: next(0.5, if tried % 30 < 15 { 1.9 } else { 0.9 }) }).collect();
            let walls: Vec<Seg> = (0..if tried % 2 == 0 { 0 } else { 3 }).map(|_| {
                let (a, turn, long) = ([next(-5.0, 5.0), next(-6.0, 6.0)], next(0.0, std::f64::consts::TAU), next(1.0, 5.0));
                [a, [a[0] + long * turn.cos(), a[1] + long * turn.sin()]]
            }).collect();
            let (p, c) = (at(-33, 0), at(33, 0));
            let free = |q: [f64; 2]| discs.iter().all(|o| dist(q, o.c) >= o.r + R) && walls.iter().all(|w| pseg(q, w[0], w[1]) >= R + WALL_CLEAR_IN);
            if !free(p) || !free(c) || g.leg_clear(p, c, 0.0, R, &discs, &walls) { continue; }
            boards += 1;
            let index = |x: i32, y: i32| ((x + SPAN.0) * (2 * SPAN.1 + 1) + y + SPAN.1) as usize;
            let mut len = vec![f64::INFINITY; index(SPAN.0, SPAN.1) + 1];
            let mut open = std::collections::BinaryHeap::from([std::cmp::Reverse((0u64, -33, 0))]);
            len[index(-33, 0)] = 0.0;
            while let Some(std::cmp::Reverse((l, x, y))) = open.pop() {
                let l = f64::from_bits(l);
                if l > len[index(x, y)] || l > 17.0 { continue; }
                for (dx, dy) in &dirs {
                    let (a, b) = (x + dx, y + dy);
                    if a.abs() > SPAN.0 || b.abs() > SPAN.1 { continue; }
                    let to = l + dist(at(x, y), at(a, b));
                    if to < len[index(a, b)] && free(at(a, b)) && g.leg_clear(at(x, y), at(a, b), 0.0, R, &discs, &walls) {
                        len[index(a, b)] = to;
                        open.push(std::cmp::Reverse((to.to_bits(), a, b)));
                    }
                }
            }
            let grid = len[index(33, 0)];
            if grid > 17.0 { continue; }
            found += 1;
            let way = way_round(&g, p, c, R, grid + 1e-6, &discs, &walls, HALF);
            assert!(way.is_some(), "board {boards}: the grid has one of {grid:.3}");
            let way = way.unwrap();
            stands(&way, grid + 1e-6, &discs.iter().map(|o| (o.c, o.r + R)).collect::<Vec<_>>());
            assert!(way.windows(2).all(|leg| g.leg_clear(leg[0], leg[1], 0.0, R, &discs, &walls)), "board {boards}: a leg is not clear");
        }
        assert!(found > 30, "boards too tame: {found} of {boards}");
    }

    /// On 300 scattered boards it finds every way the search for the move into contact finds, and none longer.
    #[test]
    fn it_finds_what_the_wide_search_finds() {
        let t = board(vec![]);
        let g = walker(&t);
        let mut seed = 7u64;
        let mut next = |a: f64, b: f64| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            a + (b - a) * ((seed >> 33) as f64 / (1u64 << 31) as f64)
        };
        let (mut round, mut none) = (0, 0);
        for board_no in 0..300 {
            let discs: Vec<Disc> = (0..9).map(|_| Disc { c: [next(-5.0, 5.0), next(-5.0, 5.0)], r: next(0.5, 1.8) }).collect();
            let (p, c) = ([-6.5, next(-1.0, 1.0)], [6.5, next(-1.0, 1.0)]);
            if discs.iter().any(|o| dist(p, o.c) < o.r + R || dist(c, o.c) < o.r + R) { continue; }
            let (way, wide) = (way_round(&g, p, c, R, 14.5, &discs, NO_WALL, HALF), g.route_len(&mut [None, None], p, c, R, 14.5, &discs, NO_WALL, HALF));
            if let Some(wide) = wide {
                assert!(way.as_ref().is_some_and(|w| length(w) <= wide + 1e-9), "board {board_no}: {:?} against {wide:.3}", way.as_ref().map(|w| length(w)));
            }
            if let Some(w) = &way {
                assert!(w.windows(2).all(|leg| g.leg_clear(leg[0], leg[1], 0.0, R, &discs, NO_WALL)), "board {board_no}: a leg crosses a base");
            }
            if way.as_ref().is_some_and(|w| w.len() > 2) { round += 1 } else if way.is_none() { none += 1 }
        }
        assert!(round > 40 && none > 40, "boards too tame: {round} round, {none} none");
    }
}
