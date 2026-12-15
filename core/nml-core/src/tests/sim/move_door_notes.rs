//! MV-4a (one-core-move): the table's move metadata on `Landing::notes`, one fixture per field, and the door's own
//! legality read of a solved move (`mv::legal::move_illegal`). Each expected number is the table's own reading of the
//! same move (`Move::execute_from`, `Move::danger_notes`, `Move::stall_toll`, `Move::danger_detour`), named in
//! the test that asserts it. Metadata only: no recorded act reads it (ADR 0002).
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_92_MELEE_CAUSES};
use crate::mv::legal::move_illegal;
use crate::mv::step::tests::{board, container_board, patch_board, stall_fixture, units_state, KNOB_LOCK};
use crate::mv::step::{Landing, MoveRules};
use crate::mv::FAST_PLANNER_GUARD as GUARD;

    fn at_epoch(epoch: u32) -> MoveRules {
        MoveRules { rules_epoch: epoch }
    }

    fn v3(x_in: f64, z_in: f64) -> [f32; 3] {
        [(x_in * IN2M) as f32, 0.0, (z_in * IN2M) as f32]
    }

    /// `n` 32 mm models in rows of five (1.5" apart, rows 1.5" back) Rush 12" toward (0, 14") on `t` (`rush_rows`).
    fn rows(n: usize, t: &crate::terrain::Terrain, epoch: u32) -> (State, Landing) {
        let pos = (0..n).map(|k| v3(((k % 5) as f64 - 2.0) * 1.5, -((k / 5) as f64) * 1.5)).collect();
        let st = units_state(vec![pos], vec![vec![0.016; n]], vec![vec![]]);
        let land = at_epoch(epoch).plain_move(&st, t, 0, v3(0.0, 14.0), 12.0, false, true, GUARD).expect("a real board");
        (st, land)
    }

    /// The school table (6x4 ft, 3" grid) with ONE painted cell: x in [-3", 0"), z in [0", 3") (`one_cell_board`).
    fn one_cell(kind: i32) -> crate::terrain::Terrain {
        crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells: vec![[14.0, 15.0, kind as f64]],
            cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    /// One four-model 1" unit in a column inside the painted cell's z band at x = `x_in`, Tough(`tough`) (`solo_line`).
    fn column(x_in: f64, tough: i64) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = dangerous_line();
        Rc::make_mut(&mut st.attached)[0].clear();
        Rc::make_mut(&mut st.attached_to)[1] = None;
        for u in 1..4 {
            st.positions[u].clear();
            Rc::make_mut(&mut st.radii)[u].clear();
            st.alive[u] = 0;
        }
        st.positions[0] = (0..4).map(|k| [x_in * IN2M, 0.0, (1.0 + 0.5 * k as f64) * IN2M]).collect();
        Rc::make_mut(&mut st.radii)[0] = vec![IN2M; 4];
        let mut list = st.profiles.list.clone();
        list[0].wounds_max = vec![tough; 4];
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        statics[0].wounds_max = vec![tough; 4];
        (st, statics)
    }

    /// `run_in` inches along +x at `epoch`, and the dice the core's own test rolls for it (`sim::dangerous_dice`).
    fn run(st: &State, statics: &[UnitStatic], t: &crate::terrain::Terrain, run_in: f64, epoch: u32) -> (Landing, i64) {
        let c = crate::geom::centre(&st.positions[0]);
        let dest = [c[0] as f32 + (run_in * IN2M) as f32, 0.0, c[2] as f32];
        let land = at_epoch(epoch).plain_move(st, t, 0, dest, run_in, false, true, GUARD).expect("a real board");
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let mut shot = crate::dice::ShootResult::default();
        let dice = dangerous_dice(statics, st, st, 0, seams, Some(&land), Cover::Board(t), &mut shot, false);
        (land, dice)
    }

    /// `mv::gate::rest_legal_cut`: a lone flier whose 12" end lies inside the container is cut back to its first
    /// rest-legal spot - the table counts 1 and logs "1 model stop short of a container or wall (Flying: ...)". Flying
    /// tests no Dangerous ground (p.13), and the end it lands on is legal.
    #[test]
    fn a_flier_cut_short_of_a_container_is_counted_once() {
        let t = container_board();
        let mut st = units_state(vec![vec![v3(-7.5, 0.0)]], vec![vec![0.5 * IN2M]], vec![vec![]]);
        Rc::get_mut(&mut st.profiles).expect("own profiles").list[0].special_rules = vec!["Flying".into()];
        let land = at_epoch(CURRENT_RULES_EPOCH).plain_move(&st, &t, 0, v3(5.5, 0.0), 12.0, true, true, GUARD).expect("board");
        assert_eq!(land.notes.flier_cut, 1, "{:?}", land.notes);
        assert_eq!((land.notes.container_cut, land.notes.wall_kept, land.notes.dangerous_models), (0, 0, 0));
        assert_eq!(move_illegal(&st, &t, &land, crate::acts::CURRENT_RULES_EPOCH), vec![]);
    }

    /// AIG-L6b the wall clamp in `Move::execute_from`: an Advance that cannot pay the climb halts at the ledge and is pulled back along its
    /// route to the first spot its 1" base may rest on (x = 1.92") - the table counts it as `container_cut` 1.
    #[test]
    fn a_model_pulled_back_off_a_container_is_counted_once() {
        let t = container_board();
        let st = units_state(vec![vec![v3(-1.5, 0.0)]], vec![vec![IN2M]], vec![vec![]]);
        let land = at_epoch(CURRENT_RULES_EPOCH).plain_move(&st, &t, 0, v3(8.0, 0.0), 6.0, true, true, GUARD).expect("board");
        let x = land.end[0][0] as f64 / IN2M;
        assert!(x > 1.85 && x < 1.93, "halted at {x:.2}\"");
        assert_eq!((land.notes.container_cut, land.notes.wall_kept, land.notes.flier_cut), (1, 0, 0), "{:?}", land.notes);
        assert_eq!(move_illegal(&st, &t, &land, crate::acts::CURRENT_RULES_EPOCH), vec![]);
    }

    /// #3090 `Move::danger_detour` A: the right-hand model's route clips a patch mid-route; a goal shift of +k (the table's
    /// side vector (-dz, dx): toward -x on this +z move, the way `a_line_sidesteps_a_dangerous_patch_mid_route` measures
    /// the centroid) clears it. The table logs "sidesteps Dangerous ground (k\" right)" on the full 12" band, no test.
    #[test]
    fn a_sidestep_names_its_shift_and_the_ground() {
        let t = patch_board(2.5, 4.0);
        let (st, land) = rows(5, &t, CURRENT_RULES_EPOCH);
        let d = land.notes.detour.expect("the line sidesteps");
        assert!(d.shift_in > 0.0 && (d.shift_in * 2.0).fract() == 0.0, "a +k shift from the 0.5\" list: {d:?}");
        let cx = land.end.iter().map(|p| p[0] as f64).sum::<f64>() / IN2M / 5.0;
        assert!(cx < -0.5, "+k moved the line toward -x: centroid {cx:.2}\"");
        assert_eq!((d.reach_in, d.of_in, d.toll, d.ruins), (12.0, 12.0, 0.0, false));
        assert_eq!((land.notes.dangerous_models, land.notes.dangerous_dice), (0, 0));
        assert_eq!(move_illegal(&st, &t, &land, crate::acts::CURRENT_RULES_EPOCH), vec![]);
    }

    /// #3090 `Move::danger_detour` C: ten models, no shift clears the patch; the expected toll (10 wounds / 6 = 1.67) outweighs
    /// the distance given up, so the table logs "stops short of Dangerous ground (r\" of 12.0\", expected toll 1.7 wounds)".
    #[test]
    fn a_stop_short_names_its_reach_and_toll() {
        let (_, land) = rows(10, &patch_board(-1.5, 4.0), CURRENT_RULES_EPOCH);
        let d = land.notes.detour.expect("the unit stops short");
        assert_eq!((d.shift_in, d.of_in, d.ruins), (0.0, 12.0, false), "{d:?}");
        assert!(d.reach_in < 12.0 && (d.toll - 10.0 / 6.0).abs() < 1e-12, "{d:?}");
        assert_eq!(land.notes.dangerous_models, 0);
    }

    /// `Move::danger_notes` from rules 3.6: an 8" Rush through a ruin flags every mover for the ruin alone, so the table
    /// counts 4 models, rolls the unit's 4 wounds left (`dangerous_dice_for`) and names the Unstable cause
    /// (`last_dangerous_unstable_unit`). The same number the core's own test rolls. Epoch 92 reads the walked route.
    #[test]
    fn a_ruin_rush_counts_the_unit_once_for_the_ruin() {
        let t = one_cell(crate::terrain::RUINS);
        for epoch in [EPOCH_73_V36, EPOCH_92_MELEE_CAUSES] {
            let (st, statics) = column(-5.0, 1);
            let (land, rolled) = run(&st, &statics, &t, 8.0, epoch);
            let n = &land.notes;
            assert_eq!((n.dangerous_models, n.stood, n.dangerous_dice, n.unstable), (4, 0, 4, true), "epoch {epoch}: {n:?}");
            assert_eq!(n.dangerous_dice, rolled, "epoch {epoch}: the core rolls the same dice");
            assert!(!n.goal_in_unstable && !n.goal_in_danger && !n.debuff && !n.stall_through, "{n:?}");
        }
    }

    /// Below rules 3.6 the dice are Tough-weighted (p.12, `maxi(1, wounds_max)` per affected model): four Tough(3)
    /// models through a Dangerous cell roll 12, the core's own test too, and the cause is Dangerous ground, not a ruin.
    #[test]
    fn below_rules_3_6_the_dice_are_tough_weighted() {
        let (st, statics) = column(-5.0, 3);
        let (land, rolled) = run(&st, &statics, &one_cell(crate::terrain::DANGEROUS), 8.0, EPOCH_72_PLAYTEST_RULES);
        let n = &land.notes;
        assert_eq!((n.dangerous_models, n.dangerous_dice, n.unstable), (4, 12, false), "{n:?}");
        assert_eq!(rolled, 12);
    }

    /// `goal_in_unstable`: a 7" move (over 6") whose rigid targets land in the ruin - a `dangerous_why` cause.
    #[test]
    fn a_long_move_into_a_ruin_names_the_goal() {
        let (st, statics) = column(-6.5, 1);
        let (land, _) = run(&st, &statics, &one_cell(crate::terrain::RUINS), 7.0, EPOCH_73_V36);
        assert!(land.notes.goal_in_unstable, "{:?}", land.notes);
        let (st, statics) = column(-5.0, 1);
        let (short, _) = run(&st, &statics, &one_cell(crate::terrain::RUINS), 8.0, EPOCH_73_V36);
        assert!(!short.notes.goal_in_unstable, "the 8\" run ends past the ruin");
    }

    /// `goal_in_danger`: the goal lies in the patch, so the route could not go around; the whole unit tests once for its
    /// 5 wounds left. `stood`: a line that starts with two bases in a patch counts them (`stood in/at the field edge`).
    #[test]
    fn the_goal_and_the_start_name_their_causes() {
        let (_, land) = rows(5, &patch_board(-1.5, 12.0), CURRENT_RULES_EPOCH);
        let n = &land.notes;
        assert!(n.goal_in_danger && n.dangerous_models > 0 && n.dangerous_dice == 5 && !n.unstable, "{n:?}");
        let (_, start) = rows(5, &patch_board(-4.0, -2.0), CURRENT_RULES_EPOCH);
        let n = &start.notes;
        assert!(!n.goal_in_danger && n.stood == 2 && n.dangerous_models >= 2 && n.dangerous_dice == 5, "{n:?}");
    }

    /// The recorded stall (`mv_stall_move_call.json`, replayed at epoch 0 like its own test): the table took the
    /// through-plan, so the stall cause is named, and `through_toll_verdict` read one crossing Tough(1) model of 1 wound:
    /// toll 1/6 < cap 1.0 ("crossing DANGEROUS ground - expected toll 0.2 wounds < cap 1.0"), not a refusal. The model
    /// started in the field, so `stood` names that cause too.
    #[test]
    fn the_recorded_stall_names_its_through_plan() {
        let _k = KNOB_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let (st, t, dest, band, _) = stall_fixture();
        let land = MoveRules::default().plain_move(&st, &t, 0, dest, band, true, true, GUARD).expect("board");
        let n = &land.notes;
        assert!(n.stall_through && n.stall_toll == Some((1.0 / 6.0, 1.0)), "{n:?}");
        assert_eq!((n.dangerous_models, n.stood, n.dangerous_dice, n.unstable), (1, 1, 1, false), "{n:?}");
    }

    /// #183: the arc cap holds one of the five chargers at its band (`charge_cut` 1, the landing's own flag agrees) and
    /// the unit stays coherent; the charge is legal where it lands after the snap. Planted: one charger moved onto the
    /// target's base -> the door reads an overlap.
    #[test]
    fn a_charge_counts_its_cut_and_the_door_reads_its_end() {
        let t = board(vec![]);
        let r = 0.63 * IN2M;
        let st = units_state(vec![(0..5).map(|i| v3(0.0, i as f64 * 1.3)).collect(),
            (0..8).map(|i| v3(14.0, i as f64 * 1.3)).collect()], vec![vec![r; 5], vec![r; 8]], vec![vec![], vec![]]);
        let rules = at_epoch(CURRENT_RULES_EPOCH);
        let mut land = rules.charge_move(&st, &t, 0, 1, 14.0, false, true, GUARD).expect("charge lands");
        assert_eq!((land.notes.charge_cut, land.charge_cut, land.notes.charge_torn), (1, true, false), "{:?}", land.notes);
        land.snap_charge(&st, 1, CURRENT_RULES_EPOCH);
        assert_eq!(move_illegal(&st, &t, &land, crate::acts::CURRENT_RULES_EPOCH), vec![]);
        land.end[0] = crate::geom::to_f32(st.positions[1][0]);
        assert!(move_illegal(&st, &t, &land, crate::acts::CURRENT_RULES_EPOCH).iter().any(|i| i.kind == "overlap"), "planted overlap must be read");
    }

    /// EPOCH 120 (`EPOCH_120_REST_BOOK_CHAIN`): the move door's legality read judges an AoF: Skirmish unit at its book's
    /// 6" (AoFS Advanced Rulebook 3.6.0, Unit Coherency). A landing whose five linked models end 6.8" edge to edge is out
    /// of coherency from 120; below it the door judged every unit at 9" and let it land.
    #[test]
    fn the_move_door_refuses_an_aof_skirmish_landing_spread_past_6_in_from_epoch_120() {
        use crate::acts::{EPOCH_119_RULE_SIGHT, EPOCH_120_REST_BOOK_CHAIN};
        let t = board(vec![]);
        let row = |dx: f64| (0..5).map(|i| v3(dx, i as f64 * 2.2)).collect::<Vec<_>>();
        let mut st = units_state(vec![row(-10.0)], vec![vec![IN2M; 5]], vec![vec![]]);
        Rc::get_mut(&mut st.profiles).expect("own profiles").list[0].game_system = "aofs".into();
        let mut land = at_epoch(CURRENT_RULES_EPOCH).plain_move(&st, &t, 0, v3(-8.0, 4.4), 2.0, true, true, GUARD).expect("board");
        land.end = row(-8.0);   // the formation the door is asked to land: a 0.2" linked chain, 6.8" edge to edge
        assert_eq!(move_illegal(&st, &t, &land, EPOCH_120_REST_BOOK_CHAIN).iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec!["coherency"], "aofs from 120: 6 in");
        assert_eq!(move_illegal(&st, &t, &land, EPOCH_119_RULE_SIGHT), vec![], "below 120: judged at 9 in");
    }
