//! `mv::close_route`: the ground and the route one model's own move is checked on. A clear line is the straight distance; a
//! wall or a row of bases is gone round over the waypoint graph, within the allowance or not at all; a spot on a base or a
//! wall is never legal.

mod route_checks {
    use crate::mv::close_route::{split_count, spread_ok, Disc, Ground, Seg, Toll};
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
