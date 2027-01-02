//! `mv::close_route`: the ground and the route one model's own move is checked on. A clear line is the straight distance; a
//! wall or a row of bases is gone round over the waypoint graph, within the allowance or not at all; a spot on a base or a
//! wall is never legal.

mod route_checks {
    use crate::mv::close_route::{dist, pseg, split_count, spread_ok, v2, Disc, Ground, Seg, Toll, OVERLAP_TOL_IN, WALL_CLEAR_IN, WAY_BEARINGS, WAY_CLEAR_IN};
    use crate::mv::geom2::seg_seg_distance;
    use crate::terrain::{CellParams, PlainTerrain, Terrain};
    use crate::IN2M;

    fn board(walls_in: &[Seg]) -> Terrain {
        Terrain::build(&PlainTerrain {
            walls: walls_in.iter().map(|w| w.map(|p| [p[0] * IN2M, p[1] * IN2M])).collect(),
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    const HALF: [f64; 2] = [36.0, 24.0];

    fn walker(t: &Terrain) -> Ground<'_> {
        Ground { t, flying: false, difficult_in: 0.0, whole_base: true, toll: Toll::Free, wide_in: 0.0 }
    }

    /// A clear line is the straight distance.
    #[test]
    fn a_clear_line_is_the_straight_distance() {
        let t = board(&[]);
        let len = walker(&t).route_len(&mut [None, None], [0.0, 0.0], [6.0, 0.0], 0.5, 12.0, &[], &[], HALF);
        assert!((len.expect("a route") - 6.0).abs() < 1e-9);
    }

    /// A 6" wall across the line: the route goes round its end - longer than the straight 6", inside 12", and nothing when
    /// the allowance is the straight distance alone.
    #[test]
    fn a_wall_is_gone_round_within_the_allowance() {
        let walls: Vec<Seg> = vec![[[3.0, -3.0], [3.0, 3.0]]];
        let t = board(&walls);
        let g = walker(&t);
        let len = g.route_len(&mut [None, None], [0.0, 0.0], [6.0, 0.0], 0.5, 12.0, &[], &walls, HALF).expect("round the wall");
        assert!(len > 6.0 + 1.0 && len < 12.0, "{len:.2}");
        assert!(g.route_len(&mut [None, None], [0.0, 0.0], [6.0, 0.0], 0.5, 6.5, &[], &walls, HALF).is_none());
        // A flier crosses the wall straight (no walls handed in: the caller drops them for a flier).
        let flier = Ground { t: &t, flying: true, difficult_in: 0.0, whole_base: true, toll: Toll::Free, wide_in: 0.0 };
        assert!((flier.route_len(&mut [None, None], [0.0, 0.0], [6.0, 0.0], 0.5, 12.0, &[], &[], HALF).unwrap() - 6.0).abs() < 1e-9);
    }

    /// The first inches of a way that may lead through Difficult ground are counted from its start, not on each leg anew. The way round the
    /// wall has 3.9" behind it when it turns to a forest that takes 5.5" more to leave.
    #[test]
    fn the_free_inches_are_counted_along_the_whole_way() {
        let walls: Vec<Seg> = vec![[[1.5, -3.0], [1.5, 3.0]]];
        let mut plain = PlainTerrain { walls: walls.iter().map(|w| w.map(|p| [p[0] * IN2M, p[1] * IN2M])).collect(), ..Default::default() };
        plain.cells = (0..30).map(|z| [16.0, f64::from(z), f64::from(crate::terrain::FOREST)]).collect();
        plain.cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
        let t = Terrain::build(&plain);
        let len = |difficult_in: f64| Ground { difficult_in, ..walker(&t) }.route_len(&mut [None, None], [0.0, 0.0], [9.0, 0.0], 0.5, 14.0, &[], &walls, HALF);
        assert!(len(f64::INFINITY).is_some_and(|l| l > 9.5 && l < 13.0), "{:?}", len(f64::INFINITY));
        assert_eq!([len(0.0), len(6.0)], [None, None], "the forest is not left with them");
        assert_eq!(len(10.5), len(f64::INFINITY), "it is");
    }

    /// A row of three touching bases between the model and the far side: the route rounds the row's end over several
    /// waypoints. RED proof (planted 01.12.): with the waypoint ring at the bare clearance (no `cos(pi / WAY_BEARINGS)` term)
    /// the leg between two neighbouring waypoints cuts into the base it circles and no route exists.
    #[test]
    fn a_row_of_bases_is_gone_round_over_several_waypoints() {
        let t = board(&[]);
        let row: Vec<Disc> = (0..3).map(|k| Disc { c: [0.0, k as f64 * 1.3 - 1.3], r: 0.63 }).collect();
        let len = walker(&t).route_len(&mut [None, None], [-2.0, 0.0], [1.27, 0.0], 0.63, 12.0, &row, &[], HALF).expect("round the row");
        assert!(len > 3.27 + 1.0 && len < 9.0, "{len:.2}");
    }

    /// The eight ways to turn and mirror the table: each side of each axis is asked.
    fn turned() -> impl Iterator<Item = impl Fn([f64; 2]) -> [f64; 2]> {
        (0..8).map(|k| move |p: [f64; 2]| {
            let q = if k & 4 == 0 { p } else { [p[1], p[0]] };
            [if k & 1 == 0 { q[0] } else { -q[0] }, if k & 2 == 0 { q[1] } else { -q[1] }]
        })
    }

    /// Far walls and bases are left out before anything is measured. One that is only just in the way is not: half a thousandth of an
    /// inch too near beside the leg, behind its end and beside a spot, on every side.
    #[test]
    fn what_is_only_just_in_the_way_is_still_measured() {
        let t = board(&[]);
        let (g, r, hair) = (walker(&t), 0.5, 0.0005);
        for (n, at) in turned().enumerate() {
            let (a, b) = (at([1.0, 2.0]), at([7.0, 2.0]));
            let wall = |short: f64, off: [f64; 2]| { let d = r + WALL_CLEAR_IN - short; [at([7.0 + off[0] * d, 2.0 + off[1] * d]), at([7.0 + off[0] * d + off[1].abs(), 2.0 + off[1] * d + off[0].abs()])] };
            let disc = |short: f64, off: [f64; 2]| { let d = r + 1.0 - OVERLAP_TOL_IN - short; Disc { c: at([7.0 + off[0] * d, 2.0 + off[1] * d]), r: 1.0 } };
            for off in [[1.0, 0.0], [0.0, 1.0], [0.0, -1.0]] {
                for (short, clear) in [(hair, false), (-hair, true)] {
                    let (w, o) = ([wall(short, off)], [disc(short, off)]);
                    assert_eq!(g.leg_clear(a, b, 0.0, r, &[], &w), clear, "a wall, side {n}, {off:?}, {short}");
                    assert_eq!(g.leg_clear(a, b, 0.0, r, &o, &[]), clear, "a base, side {n}, {off:?}, {short}");
                    assert_eq!(g.spot_legal(b, r, &[], &w, &[], HALF), clear, "a spot at a wall, side {n}, {off:?}, {short}");
                    assert_eq!(g.spot_legal(b, r, &o, &[], &[], HALF), clear, "a spot at a base, side {n}, {off:?}, {short}");
                }
            }
        }
    }

    /// Numbers between two limits, the same ones in every run.
    fn rolls(mut seed: u64) -> impl FnMut(f64, f64) -> f64 {
        move |lo, hi| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            lo + (hi - lo) * ((seed >> 33) as f64 / (1u64 << 31) as f64)
        }
    }

    /// A leg and a spot get the answer that measuring every wall and every base gives.
    #[test]
    fn leaving_out_what_is_far_changes_no_answer() {
        let t = board(&[]);
        let g = walker(&t);
        let mut roll = rolls(7);
        let mut seen = [0usize; 4];
        for _ in 0..20_000 {
            let (r, a) = (roll(0.3, 2.0), [roll(-6.0, 6.0), roll(-6.0, 6.0)]);
            let (b, w0) = ([a[0] + roll(-6.0, 6.0), a[1] + roll(-6.0, 6.0)], [roll(-6.0, 6.0), roll(-6.0, 6.0)]);
            let w: Seg = [w0, [w0[0] + roll(-5.0, 5.0), w0[1] + roll(-5.0, 5.0)]];
            let o = Disc { c: [roll(-6.0, 6.0), roll(-6.0, 6.0)], r: roll(0.3, 2.5) };
            let wall = seg_seg_distance(v2(a), v2(b), v2(w[0]), v2(w[1])) < r + WALL_CLEAR_IN;
            let base = dist(a, o.c) - o.r - r > -OVERLAP_TOL_IN && pseg(o.c, a, b) - o.r - r < -OVERLAP_TOL_IN;
            assert_eq!([g.leg_clear(a, b, 0.0, r, &[], &[w]), g.leg_clear(a, b, 0.0, r, &[o], &[])], [!wall, !base], "{a:?} {b:?} {r} {w:?} {o:?}");
            let (at_wall, on_base) = (pseg(a, w[0], w[1]) < r + WALL_CLEAR_IN, dist(a, o.c) - o.r - r < -OVERLAP_TOL_IN);
            assert_eq!([g.spot_legal(a, r, &[], &[w], &[], HALF), g.spot_legal(a, r, &[o], &[], &[], HALF)], [!at_wall, !on_base], "{a:?} {r} {w:?} {o:?}");
            for (n, hit) in seen.iter_mut().zip([wall, base, at_wall, on_base]) { *n += usize::from(hit); }
        }
        assert!(seen.iter().all(|n| (1_000..19_000).contains(n)), "both answers of every check were asked: {seen:?}");
    }

    /// The waypoints round wall ends and bases are those that measuring every wall and every base leaves, in the same order: two by hand,
    /// one that a wall and one that a base takes away by half a thousandth of an inch or just does not, and 200 tables of chance.
    #[test]
    fn the_waypoints_are_those_that_measuring_leaves() {
        let t = board(&[]);
        let (g, p, r, budget) = (walker(&t), [0.0, 0.0], 0.5, 9.0);
        let ring = |inner: f64| inner / (std::f64::consts::PI / WAY_BEARINGS as f64).cos() + WAY_CLEAR_IN;
        let mut seen = [0usize; 3];
        let mut same = |walls: &[Seg], discs: &[Disc]| -> Vec<[f64; 2]> {
            let ends = walls.iter().flatten().filter(|e| dist(p, **e) <= budget + r + WAY_CLEAR_IN).map(|e| (*e, ring(r + WALL_CLEAR_IN)));
            let round = discs.iter().filter(|o| dist(p, o.c) <= budget + o.r + r + WAY_CLEAR_IN).map(|o| (o.c, ring(o.r + r)));
            let step = std::f64::consts::TAU / WAY_BEARINGS as f64;
            let all = ends.chain(round).flat_map(|(c, rad)| (0..WAY_BEARINGS).map(move |k| [c[0] + rad * (k as f64 * step).cos(), c[1] + rad * (k as f64 * step).sin()]));
            let want: Vec<[f64; 2]> = all.filter(|w| dist(p, *w) <= budget).filter(|w| {
                let on_base = discs.iter().any(|o| dist(*w, o.c) - o.r - r < -OVERLAP_TOL_IN);
                let at_wall = walls.iter().any(|s| pseg(*w, s[0], s[1]) < r + WALL_CLEAR_IN);
                seen[match (on_base, at_wall) { (true, false) => 0, (false, true) => 1, _ => 2 }] += 1;
                !on_base && !at_wall
            }).collect();
            assert_eq!(g.router(p, r, budget, discs, walls, HALF).nodes, want, "{walls:?} {discs:?}");
            want
        };
        let (mid, out) = ([5.0, 0.0], ring(1.0 + r));
        for (short, kept) in [(0.0005, false), (-0.0005, true)] {
            let x = mid[0] + out + r + WALL_CLEAR_IN - short;
            let above = Disc { c: [mid[0], out + r + 1.0 - OVERLAP_TOL_IN - short], r: 1.0 };
            let nodes = same(&[[[x, -1.0], [x, 1.0]]], &[Disc { c: mid, r: 1.0 }, above]);
            for at in [[mid[0] + out, 0.0], [mid[0], out]] {
                assert_eq!(nodes.iter().any(|n| dist(*n, at) < 1e-6), kept, "{at:?}, {short}");
            }
        }
        let mut roll = rolls(11);
        for _ in 0..200 {
            let mut spot = || [roll(-6.0, 6.0), roll(-6.0, 6.0)];
            let walls: [Seg; 3] = std::array::from_fn(|_| { let (a, b) = (spot(), spot()); [a, [a[0] + b[0] * 0.5, a[1] + b[1] * 0.5]] });
            let discs: [Disc; 3] = std::array::from_fn(|k| Disc { c: spot(), r: 0.5 + k as f64 * 0.5 });
            same(&walls, &discs);
        }
        assert!(seen.iter().all(|n| *n > 200), "a base alone, a wall alone and neither: {seen:?}");
    }

    /// A spot on a base, on a wall or off the table is never legal; a spot in base contact is.
    #[test]
    fn a_spot_on_a_base_or_a_wall_is_not_legal() {
        let walls: Vec<Seg> = vec![[[3.0, -3.0], [3.0, 3.0]]];
        let t = board(&walls);
        let g = walker(&t);
        let foe = [Disc { c: [0.0, 0.0], r: 0.5 }];
        assert!(g.spot_legal([1.01, 0.0], 0.5, &foe, &walls, &[], HALF), "base contact is legal");
        assert!(!g.spot_legal([0.9, 0.0], 0.5, &foe, &walls, &[], HALF), "on the base");
        assert!(!g.spot_legal([3.3, 0.0], 0.5, &foe, &walls, &[], HALF), "on the wall");
        assert!(!g.spot_legal([35.8, 0.0], 0.5, &foe, &walls, &[], HALF), "off the table");
    }

    /// The chain: one piece while every base is within 1" of the next, two once a model stands off; the spread holds
    /// within the book's chain or no wider than before.
    #[test]
    fn the_chain_counts_its_pieces_and_its_spread() {
        let r = [0.5; 3];
        assert_eq!(split_count(&[[0.0, 0.0], [1.5, 0.0], [3.0, 0.0]], &r), 1);
        assert_eq!(split_count(&[[0.0, 0.0], [1.5, 0.0], [5.0, 0.0]], &r), 2);
        let before = [[0.0, 0.0], [1.5, 0.0], [3.0, 0.0]];
        assert!(spread_ok(9.0, &[[0.0, 0.0], [1.5, 0.0], [4.0, 0.0]], &r, &before));
        assert!(!spread_ok(2.0, &[[0.0, 0.0], [1.5, 0.0], [4.0, 0.0]], &r, &before));
    }
}
