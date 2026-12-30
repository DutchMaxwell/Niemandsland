use super::*;

    // ---------------------------------------------- S10: dest-side arms ----

    /// S10-a — the in-range shooter's kite: 20" from a 24" gun with a 6"
    /// Advance grants exactly min(6, 24 - 20 - 0.25) = 3.75", aimed at the
    /// enemy centre MIRRORED through the mover; an enemy inside the 0.25"
    /// range-edge margin floors the step and the table stands still.
    #[test]
    fn s10_kite_grants_the_tables_distance_and_aims_away() {
        let (st, statics) = s10_line();
        let centre = geom::centre(&st.positions[0]);
        // 100" due west OF THE UNIT: the retreat candidate's own dest shape
        let dest = [(30.0 - RETREAT_GOAL_IN) * IN2M, 0.0, 24.0 * IN2M];
        let mut hold = false;
        let (goal, band) = s10_dest_arms(&statics, &st, 0, ADVANCE, dest, 6.0, &mut hold, 0);
        assert!(!hold);
        assert!((band - 3.75).abs() < 1e-4);
        assert!((goal[0] - (centre[0] as f64 - 20.0 * IN2M)).abs() < 1e-5);
        let mut st2 = st.clone();
        st2.positions[2] = vec![[(30.0 + 23.9) * IN2M, 0.0, 24.0 * IN2M]];
        let mut hold2 = false;
        let (_, band2) = s10_dest_arms(&statics, &st2, 0, ADVANCE, dest, 6.0, &mut hold2, 0);
        assert!(hold2 && band2 == 0.0);
    }

    /// S10-b — the goal stop: a RUSH whose dest IS a marker is granted
    /// min(band, goal_dist) (12" band, marker 5" away -> 5"); a dest that is
    /// no marker (the toward-enemy else-branch) keeps the full band.
    #[test]
    fn s10_goal_stop_ends_the_move_at_the_marker() {
        let (st, statics) = s10_line();
        let marker = st.objectives[0].pos;
        let mut hold = false;
        let (dest, band) = s10_dest_arms(&statics, &st, 0, RUSH, marker, 12.0, &mut hold, 0);
        assert!(!hold);
        assert!((band - 5.0).abs() < 1e-4);
        assert_eq!(dest, marker);
        let enemy_centre = [(30.0 + 20.0) * IN2M, 0.0, 24.0 * IN2M];
        let (_, band_far) = s10_dest_arms(&statics, &st, 0, RUSH, enemy_centre, 12.0, &mut hold, 0);
        assert!((band_far - 12.0).abs() < 1e-4);
    }

    /// S10-a through the routing (movement=table): the in-range shooter's
    /// ADVANCE with the 100" retreat dest moves exactly the table's 3.75"
    /// kite step, not the full band.
    #[test]
    fn s10_kite_routing_moves_the_shooter_the_tables_distance() {
        let (st, statics) = s10_line();
        let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells: vec![],
            sandbox: Vec::<crate::terrain::Obb>::new(),
            pieces: vec![],
            containers: Vec::new(),
            walls: vec![],
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let dest = [(30.0 - RETREAT_GOAL_IN) * IN2M, 0.0, 24.0 * IN2M];
        let action = Action {
            kind: ADVANCE,
            unit: "a".into(),
            dest: Some(dest),
            shoot: None,
            charge: None,
            patient: false,
            split: None,
            traced: None, teleport: None, };
        let mut rng = crate::rng::GodotRng::new(0);
        let seams = Seams { movement: true, ..Seams::default() };
        let next = resolve_stochastic_on_board(
            &statics, &st, &action, &board, seams, &mut rng,
        )
        .unwrap();
        let dx = st.positions[0][0][0] - next.positions[0][0][0];
        assert!((dx / IN2M - 3.75).abs() < 0.05, "moved {} in", dx / IN2M);
    }

    /// The search's routed first move and the table's move are one move: round a wall and past Dangerous ground both end
    /// in one place.
    #[test]
    fn the_search_imagines_a_rush_past_dangerous_ground_where_the_table_lands_it() {
        use crate::acts::PENDING_EPOCH_WAY_TO_MARKER as WAY;
        let (mut st, statics) = s10_line();
        (st.attached, st.attached_to) = (Rc::new(vec![Vec::new(); 4]), Rc::new(vec![None; 4]));
        let at = |x: f64, z: f64| vec![[x * IN2M, 0.0, z * IN2M]];
        (st.positions[0], st.positions[1], st.positions[2], st.positions[3]) =
            (at(0.0, -10.0), at(-20.0, -20.0), at(20.0, -20.0), at(20.0, 20.0));
        let marker = [0.0, 0.0, 12.0 * IN2M];
        st.objectives = vec![crate::state::Objective { pos: marker, owner: -1 }];
        let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            walls: vec![[[-24.0 * IN2M, -6.0 * IN2M], [4.0 * IN2M, -6.0 * IN2M]]],
            sandbox: vec![crate::terrain::Obb { c: [-6.0 * IN2M, -3.0 * IN2M], he: [18.0 * IN2M, 1.5 * IN2M], yaw: 0.0,
                kind: crate::terrain::DANGEROUS, slabs: vec![] }],
            cell_params: crate::terrain::CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        });
        let action = Action { kind: RUSH, unit: "a".into(), dest: Some(marker), shoot: None, charge: None,
            patient: false, split: None, traced: None, teleport: None };
        let knobs = Seams { rules_epoch: WAY, hero_attach: true, ..Seams::default() };
        let root = crate::plan::route_root_seams(knobs).1.unwrap();
        let imagined = resolve_on_board(&statics, &st, &action, &board, root).unwrap().positions[0][0];
        let table = crate::mv::step::MoveRules { rules_epoch: WAY }
            .plain_move(&st, &board, 0, crate::geom::to_f32(marker), 12.0, true, true, crate::mv::FAST_PLANNER_GUARD)
            .unwrap();
        let gap = (imagined[0] - f64::from(table.end[0][0])).hypot(imagined[2] - f64::from(table.end[0][2])) / IN2M;
        assert!(gap < 0.05, "the search ends {gap:.2} in from the table's move");
        let left = (imagined[0] - marker[0]).hypot(imagined[2] - marker[2]) / IN2M;
        assert!(left < 14.0, "{left:.2} of 22 left to the marker after a 12 Rush");
    }

    /// From 261 a marker order is not cut to the straight distance: a 12" Rush round a wall's end seizes the marker 6"
    /// straight ahead (before it, the unit is granted those 6" and stops at the wall). On open ground it ends where it did.
    #[test]
    fn a_rush_round_a_wall_end_reaches_its_marker() {
        use crate::acts::PENDING_EPOCH_WAY_TO_MARKER as WAY;
        let (mut st, statics) = s10_line();
        (st.attached, st.attached_to) = (Rc::new(vec![Vec::new(); 4]), Rc::new(vec![None; 4]));
        let at = |x: f64, z: f64| vec![[x * IN2M, 0.0, z * IN2M]];
        (st.positions[0], st.positions[1], st.positions[2], st.positions[3]) =
            (at(0.0, -3.0), at(-20.0, -20.0), at(20.0, -20.0), at(20.0, 20.0));
        let marker = [0.0, 0.0, 3.0 * IN2M];
        st.objectives = vec![crate::state::Objective { pos: marker, owner: -1 }];
        let gap = |walls: Vec<[[f64; 2]; 2]>, epoch| {
            let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
                walls,
                cell_params: crate::terrain::CellParams {
                    table_size_feet: [4.0, 4.0],
                    grid_rotation_degrees: 0.0,
                    grid_size_inches: 3.0,
                    inches_to_meters: IN2M,
                },
                ..Default::default()
            });
            let action = Action { kind: RUSH, unit: "a".into(), dest: Some(marker), shoot: None, charge: None,
                patient: false, split: None, traced: None, teleport: None };
            let seams = Seams { movement: true, rules_epoch: epoch, ..Seams::default() };
            let mut rng = crate::rng::GodotRng::new(0);
            let next = resolve_stochastic_on_board(&statics, &st, &action, &board, seams, &mut rng).unwrap();
            let end = next.positions[0][0];
            (end[0] - marker[0]).hypot(end[2] - marker[2]) / IN2M
        };
        let wall = vec![[[-24.0 * IN2M, 0.0], [4.0 * IN2M, 0.0]]];
        let (before, now) = (gap(wall.clone(), WAY - 1), gap(wall, WAY));
        assert!(before > 3.0 && now <= 3.0, "ends {now:.2} from the marker, was {before:.2}");
        assert!((gap(Vec::new(), WAY) - gap(Vec::new(), WAY - 1)).abs() < 1e-3);
    }

