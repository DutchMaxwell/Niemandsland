use super::*;

use crate::rules::Registries;

    // ---- STANDALONE_SWEEP_E_2026-09-14, row `Aircraft` (ledger
    //      proven_vs_read.tsv line 84, proof_kind "none"): the targeting/bands
    //      read — `unit_rule_active(reg, p, "Aircraft")` stamps the flag
    //      (unit.rs), the flag feeds the -12" target range penalty
    //      (`sight_reach_in`, sim.rs) and the cannot-be-charged gate
    //      (gate.rs). -------

    /// The checkout this crate lives in — mirrors the dice tests' helper.
    fn repo_root() -> String {
        format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
    }

    /// A single-model unit's REAL capture read: gf carries "Aircraft" in its
    /// COMMON map (`target_range_penalty_in: 12`, `cannot_be_charged`,
    /// `cannot_seize`), so an empty faction folder resolves it
    /// (`RulesMap.lookup` falls through to common). The stamp answers through
    /// `capture_reads_for_epoch` — the same read the capture writes into the
    /// state's `aircraft` flags.
    fn flyer_stamp(special_rules: Vec<String>) -> bool {
        let p = Profile {
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            cost: 0,
            unit_id: "b".into(),
            name: "Flyer".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![1],
            model_count: 1,
            weapons: vec![],
            special_rules,
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: "gf".into(),
            faction_folder: String::new(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let mut reg = Registries::new(&repo_root());
        crate::unit::capture_reads_for_epoch(&mut reg, &p, crate::acts::CURRENT_RULES_EPOCH)
            .aircraft
    }

    /// THE STAMP: the exact name "Aircraft" is what flips the flag — and a
    /// unit without the name stays ground-bound.
    #[test]
    fn the_aircraft_stamp_answers_the_exact_name_through_the_registry() {
        assert!(flyer_stamp(vec!["Aircraft".into()]), "Aircraft stamps the flag");
        assert!(!flyer_stamp(vec![]), "a plain unit stays ground-bound");
    }

    /// THE NUMBER: `target_range_penalty_in` = 12 — a 24" weapon reaches
    /// 24 - 12 = 12" against an Aircraft target and loses nothing against a
    /// ground one (SoloController.AIRCRAFT_TARGET_RANGE_PENALTY_IN).
    #[test]
    fn an_aircraft_target_shrinks_a_24_inch_weapons_reach_to_12_inch() {
        let air = flyer_stamp(vec!["Aircraft".into()]);
        assert!(air, "setup: the stamp fired");
        assert_eq!(
            sight_reach_in(24.0, air, &Ctx::default()),
            12.0,
            "the STAMPED flag rides the -12\" penalty"
        );
        assert_eq!(
            sight_reach_in(24.0, false, &Ctx::default()),
            24.0,
            "the control: a ground target loses nothing"
        );
    }

    /// cannot_be_charged: the charge gate refuses an aircraft victim outright,
    /// whatever the gap — the same geometry is legal against a ground unit.
    /// The state flag is the capture's write of the stamp above.
    #[test]
    fn an_aircraft_cannot_be_charged() {
        let mut st = four_unit_line();
        let t = crate::terrain::Terrain::default();
        st.aircraft[2] = true;
        let statics: Vec<UnitStatic> = (0..4).map(|_| UnitStatic::default()).collect();
        assert!(
            crate::gate::charge_illegal(&st, &statics, &t, 0, 2, 5.0, None, None),
            "the gate refuses the aircraft at a 5\" gap"
        );
        st.aircraft[2] = false;
        assert!(
            !crate::gate::charge_illegal(&st, &statics, &t, 0, 2, 5.0, None, None),
            "the same 5\" gap is legal against a ground unit"
        );
    }

    /// cannot_seize: the referee's marker-eligibility read drops an Aircraft
    /// outright — the same marker is holdable for the ground twin. The
    /// `cannot_seize` param of the gf Aircraft entry, keyed by the stamped
    /// flag (`score::can_hold_marker`, battle_sim.gd:297-302 — the read
    /// mission.rs awards markers through).
    #[test]
    fn an_aircraft_cannot_seize_a_marker() {
        let mut st = four_unit_line();
        st.aircraft[2] = true;
        assert!(
            !crate::score::can_hold_marker(&st, 2, 0),
            "the Aircraft never holds or seizes a marker"
        );
        st.aircraft[2] = false;
        assert!(
            crate::score::can_hold_marker(&st, 2, 0),
            "the ground twin holds the very same marker"
        );
    }

    #[test]
    fn aircraft_volley_after_flight_checks_the_nearest_base() {
        let board = small_board();
        for (epoch, gap, allowed) in [(157, 17.5, false), (158, 17.5, true), (158, 18.0, true), (158, 18.1, false)] {
            let (mut st, mut statics) = buff_line();
            st.aircraft[0] = true;
            statics[0].rules_epoch = epoch;
            statics[0].shoot = vec![gun("Cannon", 1, 18)];
            st.attached = Rc::new(vec![vec![]; 4]);
            st.attached_to = Rc::new(vec![None; 4]);
            // Fly 30" east to x=5. At 17.5" all three targets are abreast, otherwise only one is nearest.
            let x = (5.0 + gap + 1.0) * IN2M;
            let rear = if gap == 17.5 { x } else { x + IN2M };
            st.positions[0] = vec![[-25.0 * IN2M, 0.0, 0.0]];
            st.alive[0] = 1;
            st.wounds[0] = vec![1];
            st.positions[2] = vec![[x, 0.0, 0.0], [rear, 0.0, IN2M], [rear, 0.0, -IN2M]];
            st.radii = Rc::new(vec![vec![IN2M / 2.0], vec![IN2M], vec![IN2M / 2.0; 3], vec![]]);
            let menu = crate::menu::candidates_in(&st, &board, &statics, 0, &mut Scratch::default());
            // Force the chosen target independently of the menu to exercise actual dice permission.
            let action = Action { kind: ADVANCE, ..buff_action(Some("b")) };
            let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board,
                Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, ..Seams::default() },
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
            assert!((range_gap_in(&st, &after.positions[0], 0, 2) - gap).abs() < 0.0001);
            let rolled = shot.rolls.iter().any(|r| r.kind == "attack");
            assert_eq!((menu[0].shoot.is_some(), rolled), (allowed, allowed), "epoch {epoch}, gap {gap}");
        }
    }

    #[test]
    fn aircraft_volley_edge_gap_is_live_from_epoch_158_and_centre_at_157() {
        let board = small_board();
        let live = crate::acts::CURRENT_RULES_EPOCH;
        for (epoch, allowed) in [(157, false), (158, true), (live, true)] {
            let (mut st, mut statics) = buff_line();
            st.aircraft[0] = true;
            statics[0].rules_epoch = epoch;
            statics[0].shoot = vec![gun("Cannon", 1, 18)];
            st.attached = Rc::new(vec![vec![]; 4]);
            st.attached_to = Rc::new(vec![None; 4]);
            let x = (5.0 + 17.5 + 1.0) * IN2M;
            st.positions[0] = vec![[-25.0 * IN2M, 0.0, 0.0]];
            st.alive[0] = 1;
            st.wounds[0] = vec![1];
            st.positions[2] = vec![[x, 0.0, 0.0], [x, 0.0, IN2M], [x, 0.0, -IN2M]];
            st.radii = Rc::new(vec![vec![IN2M / 2.0], vec![IN2M], vec![IN2M / 2.0; 3], vec![]]);
            let action = Action { kind: ADVANCE, ..buff_action(Some("b")) };
            let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board,
                Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, ..Seams::default() },
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
            let rolled = shot.rolls.iter().any(|r| r.kind == "attack");
            assert_eq!(rolled, allowed, "epoch {epoch}: 17.5\" base gap (18.5\" centre)");
        }
    }

    #[test]
    fn aircraft_without_a_full_lane_takes_the_first_longest_run_at_199() {
        let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cell_params: crate::terrain::CellParams {
                table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let (mut st, statics) = buff_line();
        st.aircraft[0] = true;
        st.attached = Rc::new(vec![vec![]; 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.positions[0] = vec![[-0.06, 0.0, 0.0], [0.06, 0.0, 0.0]];
        st.alive[0] = 2;
        st.radii = Rc::new(vec![vec![0.05; 2], vec![], vec![], vec![]]);
        let run = |epoch| crate::sim::aircraft_delta(&statics, &st, 0, &board, false, epoch);
        assert_eq!(run(198), None);
        let d = run(199).expect("a short flight beats standing still");
        for axis in [0, 2] {
            assert!((d[axis] - (0.6096 - 0.05 - 0.06)).abs() < 1e-6, "{d:?}");
        }
        let action = Action { kind: ADVANCE, ..buff_action(None) };
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board,
            Seams { rules_epoch: 199, ..Seams::default() },
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        assert!((after.positions[0][1][0] + 0.05 - 0.6096).abs() < 1e-6);
        let flights: Vec<_> = shot.log.iter().filter(|s| s.starts_with("Aircraft:")).collect();
        assert_eq!(flights.len(), 1);
        assert!(flights[0].contains("27.82\" straight to the table edge"), "{flights:?}");
    }
