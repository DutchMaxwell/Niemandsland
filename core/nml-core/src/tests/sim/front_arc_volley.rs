use super::*;

    // ---- AoF: Regiments S1: only models with the target in their front arc shoot (`PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING`) ----

    const ARC: u32 = crate::acts::PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING;

    /// `boost_line`'s carrier as an AoF: Regiments block of five 25 mm models in one rank facing +z, and the target `b`
    /// a single model at `at` (metres).
    fn rank_volley(epoch: u32, at: [f64; 3]) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = boost_line("aof", "havoc_dwarves", &[], epoch);
        let k = st.roster.profile[0];
        let mut list = st.profiles.list.clone();
        list[k].game_system = "aofr".into();
        list[k].base_w_mm = 25.0;
        list[k].base_d_mm = 25.0;
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.positions[0] = (0..5).map(|i| [-0.05 + 0.025 * i as f64, 0.0, 0.0]).collect();
        Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 5];
        st.wounds[0] = vec![1; 5];
        st.alive[0] = 5;
        st.regiment = vec![None; st.units()];
        st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0, 0.0, 0.0125], frontage: 5, start_models: 5 });
        st.positions[2] = vec![at];
        Rc::make_mut(&mut st.radii)[2] = vec![0.0125];
        (st.alive[2], st.wounds[2], statics[2].model_count, statics[2].wounds_max) = (1, vec![1], 1, vec![1]);
        st.positions[1] = vec![[-0.5, 0.0, -0.5]];
        (st.attached, st.attached_to) = (Rc::new(vec![Vec::new(); 4]), Rc::new(vec![None; 4]));
        (st, statics)
    }

    /// From the epoch the volley's log names how many models have the target in their front arc (rules-must-log), and
    /// only when some do not; before it, and with the whole rank facing the target, no such line.
    #[test]
    fn the_volley_log_names_the_models_with_the_target_in_their_front_arc() {
        let line = |r: &ShootResult| r.log.iter().filter(|l| l.starts_with("Front arc: ")).cloned().collect::<Vec<_>>();
        let (st, statics) = rank_volley(ARC, [0.13, 0.0, 0.1]);
        assert_eq!(line(&run_marked(&st, &statics, ARC, &[])), ["Front arc: 2 of 5 a models have b in their front arc"]);
        let (st, statics) = rank_volley(ARC - 1, [0.13, 0.0, 0.1]);
        assert!(line(&run_marked(&st, &statics, ARC - 1, &[])).is_empty(), "before the epoch nothing changes");
        let (st, statics) = rank_volley(ARC, [0.0, 0.0, 0.3]);
        assert!(line(&run_marked(&st, &statics, ARC, &[])).is_empty(), "all five see it: no line");
    }

    /// A 6x4 ft board with nothing on it: every sight line is open.
    fn open_board() -> crate::terrain::Terrain {
        crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    fn moved_volley(st: &State, statics: &[UnitStatic], action: &Action, epoch: u32) -> ShootResult {
        let seams = Seams { rules_epoch: epoch, sighting: true, moved_shoot: true, hero_attach: true, ..Seams::default() };
        let (mut rng, mut tray) = (crate::rng::GodotRng::new(0), Tray::seeded(7));
        resolve_stochastic_tray_on_board(statics, st, action, &open_board(), seams, &mut rng, &mut tray).unwrap().1
    }

    /// A block that advances 3" ahead and fires at a target its front arc never held: no model shoots, and the log says
    /// so with the count (rules-must-log), not with silence.
    #[test]
    fn a_moved_volley_with_no_model_in_arc_names_the_front_arc() {
        let (st, statics) = rank_volley(ARC, [0.0, 0.0, -0.3]);
        let mut action = advance_shoot("b");
        action.dest = Some([0.0, 0.0, 3.0 * IN2M]);
        let run = |epoch: u32| moved_volley(&st, &statics, &action, epoch);
        let shot = run(ARC);
        assert!(!shot.rolls.iter().any(|r| r.kind == "attack"), "nobody shoots backwards: {:?}", shot.rolls);
        assert!(shot.log.iter().any(|l| l == "Front arc: 0 of 5 a models have b in their front arc"), "{:?}", shot.log);
        assert!(run(ARC - 1).rolls.iter().any(|r| r.kind == "attack"), "before the epoch the volley fires");
    }

    /// A joined hero is a model of the unit: it shoots only at what lies in its own front arc, at the block's facing and
    /// from its own base corners (Who Can Shoot: all models in a unit). Behind the block nobody fires; ahead both fire; a
    /// target off to the hero's side is in its arc alone, so it alone fires, and the log does not call the host blind.
    #[test]
    fn a_joined_hero_shoots_only_into_its_own_front_arc() {
        let volley = |at: [f64; 3]| {
            let (mut st, mut statics) = rank_volley(ARC, at);
            st.positions[1] = vec![[0.075, 0.0, 0.0]];
            Rc::make_mut(&mut st.radii)[1] = vec![0.0125];
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            statics[1].shoot = vec![gun("Pistol", 2, 24)];
            let mut action = advance_shoot("b");
            action.dest = Some([0.0, 0.0, 1.0 * IN2M]);
            let shot = moved_volley(&st, &statics, &action, ARC);
            let fired: Vec<String> = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.owner.clone()).collect();
            let arcs: Vec<String> = shot.log.iter().filter(|l| l.starts_with("Front arc: ") || l.contains("has no model that sees")).cloned().collect();
            (fired, arcs)
        };
        let line = |n: usize, m: usize, who: &str| format!("Front arc: {n} of {m} {who} models have b in their front arc");
        assert_eq!(volley([0.0, 0.0, -0.3]), (vec![], vec![line(0, 5, "a"), line(0, 1, "ah")]), "behind the block");
        assert_eq!(volley([0.0, 0.0, 0.4]), (vec!["a".to_string(), "ah".to_string()], vec![]), "ahead of the block");
        assert_eq!(volley([0.17, 0.0, 0.1 + IN2M]), (vec!["ah".to_string()], vec![line(0, 5, "a")]), "in the hero's arc alone");
    }

    /// What no model has in its front arc is a target for no shooting question: the menu's four shot legs, the
    /// artillery's "has a target" and the closest valid target of a shot. The sight matrix still says the unit sees it.
    #[test]
    fn a_target_behind_the_block_is_offered_to_no_shooting_caller() {
        let open = open_board();
        let offered = |epoch: u32, z: f64| {
            let (st, statics) = rank_volley(epoch, [0.0, 0.0, z]);
            assert!(crate::sight::sight_matrix_at(&st, &open, epoch)[2], "epoch {epoch}, z {z}: the unit sees it");
            let (mut sc, t) = (Scratch::default(), crate::menu::Tuning::default());
            let seams = Seams { rules_epoch: epoch, ..Seams::default() };
            [
                crate::menu::best_shoot(&st, &statics, 0, &mut sc, t, epoch, None) == Some(2),
                crate::menu::ranked_shoots(&st, &statics, 0, &mut sc, t, epoch) == [2],
                crate::menu::advance_shoots(&st, &statics, 0, &mut sc, t, epoch) == [2],
                crate::menu::best_shoot_from(&st, &statics, 0, &st.positions[0], &mut sc, t) == Some(2),
                has_shoot_target(&statics, &st, 0, seams, board_of(Cover::Board(&open))),
                valid_shot_target(&st, 0, 2, 24.0, epoch),
            ]
        };
        assert_eq!(offered(ARC, -0.3), [false; 6], "behind the block, from the epoch");
        assert_eq!(offered(ARC, 0.3), [true; 6], "ahead of the block");
        assert_eq!(offered(ARC - 1, -0.3), [true; 6], "behind the block, before the epoch");
    }
