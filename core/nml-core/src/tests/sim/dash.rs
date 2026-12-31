use super::*;

    // ---- RULE_FIDELITY_WAVE2 2026-09-13 2B.4, row `Dash` (ledger
    //      proven_vs_read_part2.tsv, family "move bands", proof_kind "none"):
    //      the gf/custodian_brothers entry rides the `Bounding` primitive with
    //      `{place_d3_plus: 1, timing: "end_of_activation", per_round: true}`.
    //      Two legs pin its band number: the FRESH arm rolls 1d3 and adds the
    //      entry's own +1 (`place_d3_plus`, read off the alias arm of
    //      `unit.rs::bounding_place_of`) to the carrier's reach before the
    //      move, naming the rule and the rolled distance (rules-must-log); the
    //      RECORDED arm replays the table's `bounding_d3` trace as "+N\" every
    //      move band this activation" (sim.rs's band fold). The exact name is
    //      the #489 lesson; the legs run at the build's current rules epoch.

    /// The carrier: a gf/custodian_brothers profile whose only rule is "Dash",
    /// read off the REAL registry — the REAL `build_for` product, at `epoch`.
    fn dash_carrier(epoch: u32) -> UnitStatic {
        let p = Profile {
            cost: 0,
            unit_id: "a".into(),
            name: "a".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![1],
            model_count: 1,
            weapons: vec![],
            special_rules: vec!["Dash".into()],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: "gf".into(),
            faction_folder: "custodian_brothers".into(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands { advance: 6.0, rush: 12.0, charge: None },
        };
        let mut reg = crate::rules::Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, epoch)
    }

    /// One Dash carrier "a" (at the origin, 1\" radius) with an objective 10"
    /// up +x; the other roster slots leave the board so the hop's scan has a
    /// clear corridor toward it (`place_d3`'s own hop-line fixture).
    fn dash_line(epoch: u32) -> (State, Vec<UnitStatic>) {
        let (mut st, _) = dangerous_line();
        for j in 1..4 {
            st.positions[j] = vec![];
            Rc::make_mut(&mut st.radii)[j] = vec![];
            st.wounds[j] = vec![];
            st.alive[j] = 0;
        }
        st.objectives = vec![crate::state::Objective {
            pos: [10.0 * IN2M, 0.0, 0.0],
            owner: 0,
        }];
        (st, vec![dash_carrier(epoch), UnitStatic { name: "ah".into(), ..Default::default() },
            UnitStatic { name: "b".into(), ..Default::default() },
            UnitStatic { name: "bh".into(), ..Default::default() }])
    }

    /// One fresh-sim activation on the REAL small board, the seeded streams
    /// live (`place_d3`'s own harness).
    fn run_dash(st: &State, statics: &[UnitStatic], act: &Action) -> (State, ShootResult) {
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(
            statics, st, act, &small_board(),
            Seams { rules_epoch: crate::acts::EPOCH_198_GRANT_SCOPE - 1, ..Seams::default() }, &mut rng, &mut tray,
        )
        .unwrap()
    }

    /// The FRESH arm (<=197 replay leg): the hop's die is the seeded stream's FIRST draw (the
    /// only `randi_range` on this activation's path), so the probe draws the
    /// same face and the log must name the rolled reach — the faces PLUS the
    /// entry's own `place_d3_plus: 1` — under the rule's exact name.
    #[test]
    fn a_dash_activation_hops_the_rolled_d3_plus_one_before_the_move() {
        let (st, statics) = dash_line(crate::acts::EPOCH_198_GRANT_SCOPE - 1);
        let face = {
            let mut probe = crate::rng::GodotRng::new(0);
            probe.randi_range(1, 3)
        };
        let (next, shot) = run_dash(&st, &statics, &advance_to(20.0));
        let moved_in = (next.positions[0][0][0] - st.positions[0][0][0]) / IN2M;
        assert!(
            moved_in > 6.5 && moved_in < 11.0,
            "band 6\" + the rolled D3 + the entry's +1: {moved_in}\""
        );
        assert!(
            shot.log.iter().any(|l| l.contains("Dash") && l.contains(&format!("rolled {}\"", face + 1))),
            "rules-must-log: the hop names the rule and the rolled reach (faces + place_d3_plus 1), got {:?}",
            shot.log
        );
    }

    /// The RECORDED arm (<=197 replay leg): the table's own `bounding_d3` trace — faces 2, plus
    /// the entry's `place_d3_plus` 1 — widens the ADVANCE 6" band to 9" and
    /// the RUSH 12" band to 15", the one +3" logged per leg.
    #[test]
    fn a_recorded_dash_trace_widens_the_advance_and_rush_bands_by_faces_plus_one() {
        use crate::io::TracedRoll;
        let (st, statics) = dash_line(crate::acts::EPOCH_198_GRANT_SCOPE - 1);
        let traced = vec![TracedRoll { tag: "bounding_d3".into(), faces: vec![2], plus: 1, unit: None }];
        let advance = crate::io::Action { traced: Some(traced.clone()), ..advance_to(20.0) };
        let (next, shot) = run_dash(&st, &statics, &advance);
        let moved_in = (next.positions[0][0][0] - st.positions[0][0][0]) / IN2M;
        assert!((moved_in - 9.0).abs() < 1e-6, "advance band 6\" + the recorded 3\": {moved_in}\"");
        assert!(
            shot.log.iter().any(|l| l.contains("Bounding") && l.contains("+3")),
            "the table's own band model logs: {:?}",
            shot.log
        );
        let rush = crate::io::Action {
            kind: RUSH,
            traced: Some(traced),
            dest: Some([20.0 * IN2M, 0.0, 0.0]),
            ..advance_to(20.0)
        };
        let (next2, shot2) = run_dash(&st, &statics, &rush);
        let rushed_in = (next2.positions[0][0][0] - st.positions[0][0][0]) / IN2M;
        assert!((rushed_in - 15.0).abs() < 1e-6, "rush band 12\" + the same 3\": {rushed_in}\"");
        assert!(
            shot2.log.iter().any(|l| l.contains("Bounding") && l.contains("+3")),
            "the rush leg logs the same band bonus: {:?}",
            shot2.log
        );
    }

    /// `timing: end_of_activation` (the dead-params recount, gf row): the
    /// Dash move never rides the SHOOT leg — a hold-and-shoot activation
    /// pays no hop, grants no band, logs no Dash line. The move beat stays
    /// the move leg's own (the two band tests above).
    fn dash_hold_line(epoch: u32) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = dash_line(epoch);
        st.profiles = Rc::new(Profiles {
            list: vec![st.profiles.list[0].clone(); 4],
            index: HashMap::new(),
        });
        statics[0].shoot = vec![gun("Rifle", 1, 24)];
        st.positions[2] = vec![[12.0 * IN2M, 0.0, 0.0]];
        Rc::make_mut(&mut st.radii)[2] = vec![IN2M];
        st.wounds[2] = vec![1];
        st.alive[2] = 1;
        statics[2] = UnitStatic {
            name: "b".into(),
            model_count: 1,
            wounds_max: vec![1],
            ctx: Ctx { defense: 4, tough: 1, models: 1, ..Default::default() },
            ..Default::default()
        };
        (st, statics)
    }

    #[test]
    fn a_dash_shoot_leg_never_pays_the_dash_move() {
        let (st, statics) = dash_hold_line(crate::acts::EPOCH_198_GRANT_SCOPE - 1);
        let (next, shot) = run_dash(&st, &statics, &buff_action(Some("b")));
        assert_eq!(
            next.positions[0][0], st.positions[0][0],
            "the shoot-only activation never moves the Dash carrier"
        );
        assert!(
            shot.log.iter().all(|l| !l.contains("Dash")),
            "no Dash move is granted before shooting: {:?}",
            shot.log
        );
        assert!(
            shot.rolls.iter().any(|r| r.owner == "a"),
            "the volley still fired from the standing start: {:?}",
            shot.rolls
        );
    }

    fn run_dash_at(st: &State, statics: &[UnitStatic], act: &Action, epoch: u32, seed: i64) -> (State, ShootResult) {
        let mut tray = Tray::seeded(seed);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(
            statics, st, act, &small_board(),
            Seams { rules_epoch: epoch, ..Seams::default() }, &mut rng, &mut tray,
        )
        .unwrap()
    }

    /// `EPOCH_198_GRANT_SCOPE` (198): Dash (`timing: "end_of_activation"`, `per_round: true`) leaves
    /// pre-move Bounding and instead moves up to D3+1" at the end of a Hold+Shoot activation, stamps `dash_round`,
    /// and never repeats in the same round; `<= 197` keeps the old pre-move Bounding reading.
    #[test]
    fn dash_runs_at_end_of_hold_and_shoot_from_198_and_stays_inert_at_197() {
        let e198 = crate::acts::EPOCH_198_GRANT_SCOPE;
        let (st_on, statics_on) = dash_hold_line(e198);
        assert!(statics_on[0].bounding_place.is_none(), "at 198 Dash is no longer a pre-move Bounding bonus");
        assert!(statics_on[0].dash_place.is_some(), "at 198 Dash stamps dash_place");
        let (next_on, shot_on) = run_dash_at(&st_on, &statics_on, &buff_action(Some("b")), e198, 11);
        let moved_in = ((next_on.positions[0][0][0] - st_on.positions[0][0][0]).hypot(
            next_on.positions[0][0][2] - st_on.positions[0][0][2],
        )) / IN2M;
        assert!(
            (1.9..=4.05).contains(&moved_in),
            "at 198 Hold+Shoot ends with a D3+1\" Dash move (2..4\"), moved {moved_in:.2}\" log={:?}",
            shot_on.log
        );
        assert_eq!(next_on.dash_round[0], next_on.round, "at 198 Dash stamps dash_round for the round");
        assert!(
            shot_on.log.iter().any(|l| l.contains("Dash")),
            "at 198 Dash logs its end-of-activation move: {:?}",
            shot_on.log
        );

        // Once per round (`per_round: true`): a second activation in the same round does not Dash again.
        let (again, shot_again) = run_dash_at(&next_on, &statics_on, &buff_action(Some("b")), e198, 11);
        assert_eq!(again.positions[0][0], next_on.positions[0][0], "per_round: no second Dash in the same round");
        assert!(shot_again.log.iter().all(|l| !l.contains("Dash")), "no second Dash log in the same round");

        // Human `no_step` on step_activation leaves Dash unspent so the human drags with existing move controls.
        let step_dash = |no_step: bool| -> State {
            let mut t = vec![
                crate::activation::Input::Begin,
                crate::activation::Input::Intent {
                    kind: HOLD, shoot: Some("b".into()), split: None, charge: None,
                    no_step, no_defender_step: false, teleport: None,
                },
            ];
            let seams = Seams { rules_epoch: e198, ..Seams::default() };
            let board = small_board();
            for _ in 0..40 {
                match crate::activation::step_activation(&statics_on, &st_on, "a", &board, seams, &t, false) {
                    crate::activation::ActStep::NeedRoll { faces, .. } => t.push(crate::activation::Input::Faces(vec![6; faces])),
                    crate::activation::ActStep::Done { state, .. } => return state,
                    other => panic!("{other:?}"),
                }
            }
            panic!("no end in 40 steps")
        };
        let auto_stepped = step_dash(false);
        assert_ne!(auto_stepped.positions[0][0], st_on.positions[0][0], "step_activation without no_step runs Dash");
        assert_eq!(auto_stepped.dash_round[0], auto_stepped.round);
        let held = step_dash(true);
        assert_eq!(held.positions[0][0], st_on.positions[0][0], "no_step skips automatic Dash for human drag");
        assert_ne!(held.dash_round[0], held.round, "no_step keeps dash_round unspent");

        // `dash_step` door matches `tray_dash` at 198, refuses second use in same round, and stays inert at 197.
        let mut rng_door = crate::rng::GodotRng::new(7);
        let ans = crate::sim::dash_step(
            &statics_on, &st_on, 0, Seams { rules_epoch: e198, ..Seams::default() }, Cover::Board(&small_board()), &mut rng_door,
        ).expect("dash_step answer");
        assert!(ans.moved && ans.rule == "Dash" && (2.0..=4.0).contains(&ans.inches), "dash_step at 198: moved={} in={}", ans.moved, ans.inches);
        let ans_used = crate::sim::dash_step(
            &statics_on, &next_on, 0, Seams { rules_epoch: e198, ..Seams::default() }, Cover::Board(&small_board()), &mut rng_door,
        ).expect("dash_step used");
        assert!(!ans_used.moved, "dash_step respects per_round once dash_round == round");

        let (st_off, statics_off) = dash_hold_line(e198 - 1);
        assert!(statics_off[0].bounding_place.is_some(), "<=197 keeps Dash on pre-move Bounding");
        assert!(statics_off[0].dash_place.is_none(), "<=197 leaves dash_place None");
        let (next_off, shot_off) = run_dash_at(&st_off, &statics_off, &buff_action(Some("b")), e198 - 1, 11);
        assert_eq!(next_off.positions[0][0], st_off.positions[0][0], "<=197 Hold+Shoot keeps no Dash move");
        assert!(shot_off.log.iter().all(|l| !l.contains("Dash")));
        let ans_off = crate::sim::dash_step(
            &statics_off, &st_off, 0, Seams { rules_epoch: e198 - 1, ..Seams::default() }, Cover::Board(&small_board()), &mut rng_door,
        ).expect("dash_step 197");
        assert!(!ans_off.moved, "dash_step stays inert at <=197");
    }

    /// GF 3.6.1 p.1 Shaken: a Shaken Dash unit spending its forced idle activation must not Dash-move,
    /// and still recovers from Shaken at activation end; `dash_step` also refuses while Shaken.
    #[test]
    fn shaken_dash_unit_stays_idle_and_recovers_without_dashing_at_198() {
        let e198 = crate::acts::EPOCH_198_GRANT_SCOPE;
        let (mut st, statics) = dash_hold_line(e198);
        st.shaken[0] = true;
        let (next, shot) = run_dash_at(&st, &statics, &buff_action(None), e198, 11);
        assert_eq!(next.positions[0][0], st.positions[0][0], "Shaken Dash unit must not move on its forced idle activation");
        assert_ne!(next.dash_round[0], next.round, "Shaken idle activation does not spend dash_round");
        assert!(shot.log.iter().all(|l| !l.contains("Dash")), "no Dash log on Shaken idle activation: {:?}", shot.log);
        assert!(!next.shaken[0], "forced idle Hold activation still clears Shaken");

        let mut rng_door = crate::rng::GodotRng::new(7);
        let ans = crate::sim::dash_step(
            &statics, &st, 0, Seams { rules_epoch: e198, ..Seams::default() }, Cover::Board(&small_board()), &mut rng_door,
        ).expect("dash_step shaken");
        assert!(!ans.moved, "dash_step refuses a Shaken unit");
    }

    /// GF 3.6.1 p.2 Immobile: an Immobile (`UnitStatic::unmovable`) Dash carrier may not be moved at 198,
    /// on either `resolve_with` or `dash_step`.
    #[test]
    fn immobile_dash_carrier_never_moves_at_198() {
        let e198 = crate::acts::EPOCH_198_GRANT_SCOPE;
        let (st, mut statics) = dash_hold_line(e198);
        statics[0].unmovable = true;
        let (next, shot) = run_dash_at(&st, &statics, &buff_action(Some("b")), e198, 11);
        assert_eq!(next.positions[0][0], st.positions[0][0], "Immobile Dash carrier must not move");
        assert_ne!(next.dash_round[0], next.round, "Immobile carrier does not spend dash_round");
        assert!(shot.log.iter().all(|l| !l.contains("Dash")), "no Dash log for Immobile carrier: {:?}", shot.log);

        let mut rng_door = crate::rng::GodotRng::new(7);
        let ans = crate::sim::dash_step(
            &statics, &st, 0, Seams { rules_epoch: e198, ..Seams::default() }, Cover::Board(&small_board()), &mut rng_door,
        ).expect("dash_step immobile");
        assert!(!ans.moved, "dash_step refuses an Immobile carrier");
    }

    /// AoF: Regiments: a dash with no board is a straight step, and it takes the block's front along.
    #[test]
    fn a_dash_without_a_board_takes_the_block_front_along() {
        let epoch = crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE;
        let (mut st, statics) = dash_line(epoch);
        st.regiment = vec![None; 4];
        st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 1, start_models: 1 });
        let mut next = st.clone();
        let mut rng = crate::rng::GodotRng::new(0);
        tray_dash(&statics, &mut next, 0, Seams { rules_epoch: epoch, ..Seams::default() }, Cover::Recorded(None), Some(&mut rng), None);
        let moved = next.positions[0][0][0] - st.positions[0][0][0];
        assert!(moved > 0.01, "fixture: the unit dashes");
        assert!((next.regiment[0].unwrap().anchor[0] - moved).abs() < 1e-9, "{:?}", next.regiment[0]);
    }
