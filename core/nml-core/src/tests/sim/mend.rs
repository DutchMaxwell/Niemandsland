use super::*;

    // -------------------------------------------------- BLOCK B1: MEND ---

    /// BLOCK B1 — one fixture act through the tray: the pre-attack Mend slot
    /// draws exactly ONE die (kind "attack", target 1, signed by the ACTING
    /// unit), the tie prefers the hero on equal lost wounds, and the heal is
    /// the D3 capped at the model's own missing wounds.
    #[test]
    fn mend_heals_the_tied_hero_d3_capped_and_draws_one_die() {
        let (st, statics) = mend_line();
        let terrain = crate::terrain::Terrain::default();
        let mut tray = Tray::seeded(7);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &mend_action(), &terrain, Seams { hero_attach: true, ..Seams::default() }, &mut rng, &mut tray,
        )
        .unwrap();
        // Exactly one pre-attack die, the table's own record shape.
        assert_eq!(shot.rolls.len(), 1);
        let r = &shot.rolls[0];
        assert_eq!((r.kind, r.count, r.target, r.owner.as_str()),
            ("attack", 1, MEND_TARGET, "a"));
        // The hero won the tie (lost 2 each; key 2*2+1 beats the regiment's 4)
        // and healed exactly min(D3, its own 2 missing wounds) — never capped
        // WRONG: a D3 face of 4+ cannot exist, and the cap is the model's own.
        let d3 = mend_d3(r.faces[0]);
        assert!((1..=3).contains(&d3));
        assert_eq!(next.wounds[1][0], 2 + d3.min(2));
        assert_eq!(next.wounds[1][0], 2 + mend_d3(r.faces[0]).min(2));
        // The tray stands exactly one draw on.
        let mut probe = Tray::seeded(7);
        probe.roll(1);
        assert_eq!(tray.state_i64(), probe.state_i64());
    }

    /// RED for the whole rung: with the hero unwounded the regiment's model
    /// takes the heal; out of the 3" ring of BOTH bearers nothing qualifies and
    /// the slot draws NOTHING; and without the rule the bearer line stays mute.
    #[test]
    fn mend_picks_the_most_wounded_in_range_and_draws_nothing_without_a_patient() {
        let terrain = crate::terrain::Terrain::default();
        // The hero at full wounds: the regiment's wounded model is the patient.
        let (st, statics) = mend_line();
        let mut st = st;
        st.wounds[1] = vec![4];
        let (next, shot) = {
            let mut tray = Tray::seeded(7);
            let mut rng = crate::rng::GodotRng::new(0);
            resolve_stochastic_tray_on_board(
                &statics, &st, &mend_action(), &terrain, Seams { hero_attach: true, ..Seams::default() }, &mut rng, &mut tray,
            )
            .unwrap()
        };
        let d3 = mend_d3(shot.rolls[0].faces[0]);
        assert_eq!(next.wounds[2][0], 1 + d3.min(2));
        // The regiment walked out of the 3" ring AND the hero sits at full
        // wounds: no patient anywhere, NO draw at all.
        let (st, statics) = mend_line();
        let mut st = st;
        st.positions[2] = vec![[10.0 * IN2M, 0.0, 0.0], [10.2 * IN2M, 0.0, 0.0]];
        st.wounds[1] = vec![4];
        let mut tray = Tray::seeded(7);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &mend_action(), &terrain, Seams { hero_attach: true, ..Seams::default() }, &mut rng, &mut tray,
        )
        .unwrap();
        assert!(shot.rolls.is_empty());
        let probe = Tray::seeded(7);
        assert_eq!(tray.state_i64(), probe.state_i64());
        assert_eq!(next.wounds[2][0], 1);
        // No Mend, no die — even with a wounded Tough model standing next door.
        let (st, mut statics) = mend_line();
        statics[0].mend_active = false;
        let mut tray = Tray::seeded(7);
        let mut rng = crate::rng::GodotRng::new(0);
        let (_, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &mend_action(), &terrain, Seams { hero_attach: true, ..Seams::default() }, &mut rng, &mut tray,
        )
        .unwrap();
        assert!(shot.rolls.is_empty());
    }

    /// The D3 mapping itself: 1-2→1, 3-4→2, 5-6→3 — main.gd:5247's
    /// `(face + 1) / 2`.
    #[test]
    fn the_mend_d3_maps_the_faces_main_gd_way() {
        for (face, want) in [(1u8, 1i64), (2, 1), (3, 2), (4, 2), (5, 3), (6, 3)] {
            assert_eq!(mend_d3(face), want);
        }
    }

    /// H-5a (Plan H): the heal reaches the table. A supplied tray (the door's) keeps one landing on the patient's capture slot with
    /// its healed wounds (above its own count = a heal) and the table's heal line (`sim::tray_mend`); the die and the state stay as before.
    /// RED: without the landing / the line in `tray_mend` the door's table keeps the patient wounded and the line is missing.
    #[test]
    fn a_supplied_tray_lands_the_heal_and_says_the_tables_mend_line() {
        let (st, statics) = mend_line();
        let mut next = st.clone();
        let mut tray = Tray::supplied(vec![vec![5]]);
        let mut shot = ShootResult::default();
        tray_mend(&statics, &mut next, 0, Seams { hero_attach: true, ..Seams::default() }, &mut tray, &mut shot);
        assert_eq!(next.wounds[1][0], 4, "face 5 = D3 3, capped at the hero's 2 missing wounds");
        let landing = Landing { unit: 1, models: vec![LandedModel { at: st.positions[1][0], slot: 0, wounds_left: 4, dead: false }], loss_line: false, moved_to: Vec::new(), pose: None };
        assert_eq!(tray.all_landings(), vec![landing]);
        let lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
        assert_eq!(lines, ["Mend: a heals 2 wounds (D3 rolled 5) — patient now 4/4"]);
        // A one-wound heal says the singular; a seeded tray keeps neither landing nor line.
        let mut one = st.clone();
        (one.wounds[1], one.wounds[2]) = (vec![3], vec![3, 3]);
        let mut tray = Tray::supplied(vec![vec![1]]);
        tray_mend(&statics, &mut one, 0, Seams { hero_attach: true, ..Seams::default() }, &mut tray, &mut ShootResult::default());
        assert_eq!(tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>(), ["Mend: a heals 1 wound (D3 rolled 1) — patient now 4/4"]);
        let mut seeded = Tray::seeded(7);
        tray_mend(&statics, &mut st.clone(), 0, Seams { hero_attach: true, ..Seams::default() }, &mut seeded, &mut ShootResult::default());
        assert!(seeded.all_landings().is_empty() && seeded.all_lines().is_empty());
    }

    /// Army books 3.6.1, Mend heals a friendly model within 3" of the one that has it. From 199 in GF and AoF the 3" run from a living
    /// model that has Mend: the other end of the joined unit reaches nobody. Below 199, and in Regiments, as recorded.
    #[test]
    fn mend_is_measured_from_the_model_that_has_it() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        // The host model at 0", its joined Hero at 4", the wounded model at `patient_in`; `bearer` alone has Mend.
        let heals = |system: &str, rules_epoch: u32, bearer: usize, patient_in: f64| {
            let (mut st, mut statics) = mend_line();
            let mut list = st.profiles.list.clone();
            list.iter_mut().for_each(|p| p.game_system = system.into());
            st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            st.positions[1] = vec![[4.0 * IN2M, 0.0, 0.0]];
            st.positions[2] = vec![[patient_in * IN2M, 0.0, 0.0], [20.0 * IN2M, 0.0, 0.0]];
            st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
            st.wounds[1] = vec![4];
            (statics[0].mend_active, statics[1].mend_active) = (bearer == 0, bearer == 1);
            let mut shot = ShootResult::default();
            let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
            tray_mend(&statics, &mut st, 0, seams, &mut Tray::seeded(7), &mut shot);
            shot.rolls.len()
        };
        for system in ["gf", "aof"] {
            // 7" is 2" by base from the Hero and 6" from the host model, -3" the other way round.
            assert_eq!((heals(system, now, 1, 7.0), heals(system, now, 1, -3.0)), (1, 0), "{system}: the Hero has Mend");
            assert_eq!((heals(system, now, 0, -3.0), heals(system, now, 0, 7.0)), (1, 0), "{system}: the unit has Mend");
            assert_eq!(heals(system, now - 1, 1, -3.0), 1, "{system}: recorded below 199");
        }
        assert_eq!(heals("aofr", now, 1, -3.0), 1, "Regiments as before");
    }

    /// Spec "Mend": the only wounded friendly model stands 3.5" from the bearer by centre and 2.5" by base
    /// (0.5" radius bases, GF/AoF Advanced Rulebook v3.6.0 p.5). From `EPOCH_159_CLOSEST_BASE_MEASURING` Mend
    /// heals it; the epoch below keeps the centre and draws nothing. The reach is measured to the wounded model
    /// itself: a healthy squadmate 2" away does not pull a patient 3.5" away by base into the 3" reach. A gap of
    /// exactly 3" is in reach.
    #[test]
    fn mend_reaches_the_wounded_model_by_base_from_epoch_159() {
        use crate::acts::EPOCH_159_CLOSEST_BASE_MEASURING as CLOSEST;
        let heal = |wounded_at_in: f64, rules_epoch: u32| {
            let (mut st, statics) = mend_line();
            st.wounds[1] = vec![4];
            st.positions[2] = vec![[wounded_at_in * IN2M, 0.0, 0.0], [2.0 * IN2M, 0.0, 0.0]];
            st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
            let mut tray = Tray::seeded(7);
            let mut shot = ShootResult::default();
            tray_mend(&statics, &mut st, 0, Seams { rules_epoch, ..Seams::default() }, &mut tray, &mut shot);
            (shot.rolls.len(), st.wounds[2][0])
        };
        let (dice, wounds) = heal(3.5, CLOSEST);
        assert_eq!(dice, 1, "2.5\" by base is within Mend's 3\"");
        assert!(wounds > 1, "the wounded model 2.5\" away by base is healed: {wounds}");
        assert_eq!(heal(4.0, CLOSEST).0, 1, "exactly 3\" by base is within reach");
        assert_eq!(heal(4.5, CLOSEST), (0, 1), "3.5\" by base is out of reach, the healthy squadmate's 1\" does not count");
        assert_eq!(heal(3.5, CLOSEST - 1), (0, 1), "older records keep the 3.5\" centre distance");
        assert_eq!(heal(2.9, CLOSEST - 1).0, 1, "older records still heal within 3\" by centre");
    }
