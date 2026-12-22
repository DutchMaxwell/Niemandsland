use super::*;

    // ---- AoF: Regiments S1: only models with the target in their front arc shoot (`PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING`) ----

    const ARC: u32 = crate::acts::PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING;

    /// `boost_line`'s carrier as an AoF: Regiments block of five 25 mm models in one rank facing +z, and the target `b`
    /// a single model at `at` (metres).
    fn rank_volley(epoch: u32, at: [f64; 3]) -> (State, Vec<UnitStatic>) {
        let (mut st, statics) = boost_line("aof", "havoc_dwarves", &[], epoch);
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
        st.positions[1] = vec![[-2.0, 0.0, -2.0]];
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
