use super::*;

    #[test]
    fn hit_and_run_needs_a_weapon_fired_but_not_a_hit() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        statics[1].hit_and_run_active = true;
        let run = |profiles: &[UnitStatic], rules_epoch| {
            let mut tray = Tray::supplied(vec![vec![1, 1]]);
            let (end, report) = resolve_stochastic_tray_on_board(
                profiles, &st, &buff_action(Some("b")), &crate::terrain::Terrain::default(),
                Seams { rules_epoch, ..Seams::default() }, &mut crate::rng::GodotRng::new(0), &mut tray,
            ).unwrap();
            (end, report, tray)
        };
        let (miss, _, tray) = run(&statics, crate::acts::EPOCH_151_HIT_AND_RUN_ATTACK);
        assert!(tray.shots().iter().any(|s| s.attacks > 0));
        assert_eq!(miss.wounds[2], st.wounds[2]);
        assert_eq!(miss.hit_and_run_round[0], st.round);
        statics[0].shoot.clear();
        assert_eq!(run(&statics, crate::acts::EPOCH_151_HIT_AND_RUN_ATTACK - 1).0.hit_and_run_round[0], st.round);
        let (held, report, _) = run(&statics, crate::acts::EPOCH_151_HIT_AND_RUN_ATTACK);
        assert_eq!(held.positions[0], st.positions[0]);
        assert_eq!(held.hit_and_run_round[0], st.hit_and_run_round[0]);
        assert_eq!(report.log.iter().filter(|l| l.contains("Hit & Run: a stays put - no weapon fired")).count(), 1);
    }

    /// Release pin: a Hit & Run carrier that fired no weapon steps at 150, stays put at 151 and at the live epoch.
    #[test]
    fn hit_and_run_needs_an_attack_from_epoch_151_and_steps_at_150() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        statics[1].hit_and_run_active = true;
        statics[0].shoot.clear();
        let stepped = |rules_epoch| {
            let (end, _) = resolve_stochastic_tray_on_board(
                &statics, &st, &buff_action(Some("b")), &crate::terrain::Terrain::default(),
                Seams { rules_epoch, ..Seams::default() }, &mut crate::rng::GodotRng::new(0), &mut Tray::supplied(vec![vec![1, 1]]),
            ).unwrap();
            end.hit_and_run_round[0] == st.round
        };
        assert!(stepped(crate::acts::EPOCH_151_HIT_AND_RUN_ATTACK - 1), "recordings through 150 step on the rule alone");
        assert!(!stepped(crate::acts::EPOCH_151_HIT_AND_RUN_ATTACK), "from 151 the step needs a weapon fired");
        assert!(!stepped(CURRENT_RULES_EPOCH), "the live epoch needs an attack");
    }

    // ------------------------------------------------- BLOCK B5: Hit & Run ---

    /// T19 door: `hit_and_run_step` reports exactly the step `tray_hit_and_run` takes on the same clone (the unit's end
    /// positions, the rule and its band), and it names the joined hero when `hero_attach` folds it into the step.
    #[test]
    fn the_hit_and_run_door_reports_the_step_the_tray_takes() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        let terrain = crate::terrain::Terrain::default();
        let mut direct = st.clone();
        assert!(tray_hit_and_run(&statics, &mut direct, 0, Seams::default(), Cover::Board(&terrain), true).is_some());
        let a = crate::sim::hit_and_run_step(&statics, &st, 0, Seams::default(), Cover::Board(&terrain), true, true).expect("a step");
        assert!(a.moved, "the door names the step the tray took");
        assert!(!a.mixed);
        assert_eq!(a.rule, "Hit & Run");
        assert_eq!(a.move_in, crate::sim::HIT_AND_RUN_MOVE_IN);
        assert_eq!(a.units, vec![(0, direct.positions[0].clone())]);
        let on = Seams { hero_attach: true, ..Seams::default() };
        let mut folded = st.clone();
        assert!(tray_hit_and_run(&statics, &mut folded, 0, on, Cover::Board(&terrain), true).is_some());
        let b = crate::sim::hit_and_run_step(&statics, &st, 0, on, Cover::Board(&terrain), true, true).expect("a step");
        assert_eq!(b.units, vec![(0, folded.positions[0].clone()), (1, folded.positions[1].clone())]);
    }

    /// UX-19: a unit where only some models carry the family steps nobody, and the door names the refusal (`mixed`) the
    /// table prints as `last_hit_and_run_note`.
    #[test]
    fn the_hit_and_run_door_names_the_mixed_unit_that_stays_put() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        statics[1].hit_and_run_active = false;
        let terrain = crate::terrain::Terrain::default();
        let seams = Seams { rules_epoch: crate::acts::EPOCH_73_V36, ..Seams::default() };
        let a = crate::sim::hit_and_run_step(&statics, &st, 0, seams, Cover::Board(&terrain), true, true).expect("a state");
        assert!(!a.moved, "a mixed unit steps nobody");
        assert!(a.mixed, "the door names the refusal");
        assert!(a.units.is_empty());
    }

    /// BLOCK B5 — a shot lands (`buff_line()`'s "a" vs "b" at 12"), and the
    /// bearer steps EXACTLY 3" directly AWAY from "b" (the only living enemy)
    /// on the SAME activation. Dice-free: the tray ends in the identical state
    /// whether the bearer carries the rule or not.
    #[test]
    fn hit_and_run_steps_three_inches_directly_away_from_the_nearest_enemy_after_a_shot_lands() {
        let (st, mut statics) = buff_line();
        let terrain = crate::terrain::Terrain::default();
        let action = buff_action(Some("b"));

        let mut base_tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(
            &statics, &st, &action, &terrain, Seams::default(), &mut rng, &mut base_tray,
        )
        .unwrap();

        statics[0].hit_and_run_active = true;
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &action, &terrain, Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        assert_eq!(tray.state_i64(), base_tray.state_i64(), "Hit & Run draws no die");
        assert_eq!(next.hit_and_run_round[0], next.round);
        for (got, before) in next.positions[0].iter().zip(st.positions[0].iter()) {
            assert!((got[0] - (before[0] - 3.0 * IN2M)).abs() < 1e-9, "got {got:?}");
            assert_eq!(got[2], before[2]);
        }
        // hero_attach is OFF by default: the attached "ah" is left behind.
        assert_eq!(next.positions[1], st.positions[1]);
    }

    /// The whole joined formation steps together when `hero_attach` is on —
    /// the same fold `resolve_with`'s own rigid move applies.
    #[test]
    fn hit_and_run_moves_the_joined_heros_formation_together_under_hero_attach() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        let terrain = crate::terrain::Terrain::default();
        let on = Seams { hero_attach: true, ..Seams::default() };
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &buff_action(Some("b")), &terrain, on, &mut rng, &mut tray,
        )
        .unwrap();
        assert!((next.positions[1][0][0] - (st.positions[1][0][0] - 3.0 * IN2M)).abs() < 1e-9);
    }

    /// A DECLARED charge that falls short of contact (`buff_line`'s "b" stays
    /// 12" away, band 0) still fires Hit & Run: the original table's `hnr_attacked`
    /// is computed from `report["action"] == CHARGE` BEFORE the melee resolver (see `sim::resolve_with`)
    /// runs, and never reset when the charge falls short — a table quirk,
    /// ported as found rather than silently tightened to "actually fought".
    #[test]
    fn hit_and_run_fires_after_a_declared_charge_that_falls_short_of_contact() {
        let (st, mut statics) = buff_line();
        statics[0].hit_and_run_active = true;
        let terrain = crate::terrain::Terrain::default();
        let charge = Action {
            kind: CHARGE, unit: "a".into(), dest: None, shoot: None,
            charge: Some("b".into()), patient: false, split: None, traced: None, teleport: None, };
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &charge, &terrain, Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        assert!(shot.rolls.is_empty(), "the charge fell short — no melee, no dice at all");
        assert!((next.positions[0][0][0] - (st.positions[0][0][0] - 3.0 * IN2M)).abs() < 1e-9);
        assert_eq!(next.hit_and_run_round[0], next.round);

        statics[1].hit_and_run_active = true;
        let (held, log) = resolve_stochastic_tray_on_board(
            &statics, &st, &charge, &terrain, Seams { rules_epoch: 151, ..Seams::default() }, &mut rng, &mut tray,
        ).unwrap();
        assert_eq!(held.hit_and_run_round[0], st.hit_and_run_round[0]);
        assert!(log.log.iter().any(|l| l.contains("Hit & Run: a stays put - no melee")));
    }
