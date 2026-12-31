use super::*;

    fn second_wind_armies(epoch: u32, uses: [i64; 2]) -> (State, Vec<UnitStatic>) {
        let keys: Vec<_> = (0..6).map(|i| format!("unit{i}")).collect();
        let roster = Rc::new(Roster {
            index: keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
            keys, profile: vec![0; 6],
        });
        let mut record = serde_json::json!({"round": 1, "rounds_total": 4, "units": {}});
        for (i, key) in roster.keys.iter().enumerate() {
            record["units"][key] = serde_json::json!({
                "player": 1 + i / 3, "alive": 1, "activated": true,
                "ledger": {"second_wind_start": 3, "second_wind_uses": uses[i / 3]}
            });
        }
        let plain = serde_json::from_str(&record.to_string()).unwrap();
        let state = crate::io::state_of(plain, &four_unit_line().profiles, roster, epoch);
        (state, vec![UnitStatic { second_wind_active: true, ..Default::default() }])
    }

    #[test]
    fn second_wind_grants_each_army_its_own_third_from_199() {
        for epoch in [198, 199] {
            let (mut st, statics) = second_wind_armies(epoch, [0, 0]);
            let first = second_wind_candidate(&statics, &st, 1, epoch).unwrap();
            spend_second_wind(&mut st, first, epoch);
            assert_eq!(second_wind_candidate(&statics, &st, 1, epoch), None);
            let other = second_wind_candidate(&statics, &st, 2, epoch);
            assert_eq!(other.is_some(), epoch == 199, "opponent at epoch {epoch}");
            if let Some(i) = other {
                spend_second_wind(&mut st, i, epoch);
                assert_eq!(second_wind_candidate(&statics, &st, 2, epoch), None);
                st.round += 1;
                spend_second_wind(&mut st, 1, epoch);
                assert!(second_wind_candidate(&statics, &st, 2, epoch).is_some());
            }
        }
    }

    // "Once per activation" rules (Spell Drain, the Marks) lock on the round in the core: a second activation in the
    // same round opens that lock again, for the unit and its joined heroes. Below 199 the lock stays, as recorded.
    #[test]
    fn a_second_activation_opens_the_once_per_activation_lock_from_199() {
        for epoch in [198, 199] {
            let (mut st, _) = second_wind_armies(epoch, [0, 0]);
            Rc::make_mut(&mut st.attached)[0] = vec![1];
            st.vs_mark_round = vec![1; 6];
            spend_second_wind(&mut st, 0, epoch);
            let opened = if epoch == 199 { -1 } else { 1 };
            assert_eq!(&st.vs_mark_round[..3], &[opened, opened, 1], "unit, joined hero, another unit at epoch {epoch}");
        }
    }

    // The unit stops being Fatigued: a joined Hero is part of it, and a melee marks him with it. Below 199 the
    // second activation leaves his mark, as recorded.
    #[test]
    fn a_second_activation_ends_the_fatigue_of_the_whole_joined_unit_from_199() {
        for epoch in [198, 199] {
            let (mut st, _) = second_wind_armies(epoch, [0, 0]);
            Rc::make_mut(&mut st.attached)[0] = vec![1];
            Rc::make_mut(&mut st.attached_to)[1] = Some(0);
            st.fatigued = vec![true; 6];
            spend_second_wind(&mut st, 0, epoch);
            assert_eq!(&st.fatigued[..3], &[false, epoch < 199, true], "unit, joined Hero, another unit at epoch {epoch}");
            spend_second_wind(&mut st, 3, epoch);
            assert_eq!(&st.fatigued[3..], &[false, true, true], "a unit without a Hero, at epoch {epoch}");
        }
    }

    // A Hero left alone is offered as himself; what is left of his unit stops being Fatigued with him.
    #[test]
    fn a_lone_heros_second_activation_ends_the_fatigue_of_both_entries() {
        let (mut st, statics) = second_wind_armies(199, [0, 0]);
        Rc::make_mut(&mut st.attached)[0] = vec![1];
        Rc::make_mut(&mut st.attached_to)[1] = Some(0);
        st.alive[0] = 0;
        st.fatigued = vec![true; 6];
        let pick = second_wind_candidate(&statics, &st, 1, 199);
        assert_eq!(pick, Some(1), "the lone Hero");
        spend_second_wind(&mut st, 1, 199);
        assert_eq!(&st.fatigued[..3], &[false, false, true], "fallen squad, Hero, another unit");
    }

    #[test]
    fn second_wind_replays_each_armys_recorded_uses() {
        for uses in [[1, 0], [0, 1]] {
            let (st, statics) = second_wind_armies(199, uses);
            for (side, count) in uses.into_iter().enumerate() {
                let pick = second_wind_candidate(&statics, &st, side as i64 + 1, 199);
                assert_eq!(pick.is_some(), count == 0, "side {} with {uses:?}", side + 1);
            }
        }
    }

    #[test]
    fn second_wind_rechecks_the_chosen_carrier_and_the_cap_at_commit() {
        let pool = SecondWindPool { starting: 4, carriers: 2, fraction: 3 };
        assert!(pool.reopen(0, None, &[2], 1).is_none());
        assert!(pool.reopen(1, None, &[2], 2).is_none());
        let delta = pool.reopen(1, Some(4), &[2], 2).unwrap();
        assert_eq!(delta.uses, 2);
        assert!(delta.used && !delta.activated && !delta.fatigued);
    }

    // ------------------------------------------------- block B8: Second Wind ---

    /// The table's own moment: the round would otherwise CLOSE right after
    /// this activation (`ah`/`b`/`bh` are all already spent), and the bearer
    /// carries the rule — it re-opens its OWN activation and clears fatigue,
    /// exactly `spend_second_wind` solo_controller.gd:10471-10479.
    #[test]
    fn second_wind_grants_a_second_activation_when_the_round_closes() {
        let (mut st, mut statics) = buff_line();
        statics[0].second_wind_active = true;
        st.activated = vec![false, true, true, true];
        st.fatigued[0] = true;
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(!next.activated[0], "Second Wind re-opens the bearer's own activation");
        assert!(!next.fatigued[0], "stops being fatigued when activated for the second time");
        assert!(next.second_wind_used[0]);
        assert_eq!((next.second_wind_round, next.second_wind_uses_at(0, 0)), (next.round, 1));
    }

    /// Negative: the round is NOT over yet ("b", alive, still un-activated) —
    /// no grant, even though the bearer would otherwise qualify.
    #[test]
    fn second_wind_does_not_fire_while_any_unit_can_still_activate() {
        let (mut st, mut statics) = buff_line();
        statics[0].second_wind_active = true;
        st.activated = vec![false, true, false, true]; // "b" (alive) still open
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(next.activated[0], "no second wind: 'a' stays activated from its own move alone");
        assert!(!next.second_wind_used[0]);
    }

    /// Negative: nobody on the table carries the rule — the round closes but
    /// nothing is granted.
    #[test]
    fn second_wind_no_candidate_without_the_rule() {
        let (mut st, statics) = buff_line();
        st.activated = vec![false, true, true, true];
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(next.activated[0]);
        assert!(!next.second_wind_used.iter().any(|&u| u));
    }

    /// Negative: ONCE PER GAME, not once per round — a bearer that already
    /// spent its Second Wind earlier is skipped even when it is the only
    /// carrier and the round genuinely closes.
    #[test]
    fn second_wind_is_once_per_game_not_once_per_round() {
        let (mut st, mut statics) = buff_line();
        statics[0].second_wind_active = true;
        st.second_wind_used[0] = true;
        st.activated = vec![false, true, true, true];
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(next.activated[0], "already spent — no second grant");
    }

    /// The army cap (`ceil(carriers / army_cap_fraction)`, solo_controller.gd:
    /// 10464): 2 unattached carriers on one side, `army_cap_fraction: 3` ->
    /// cap 1. The higher-`alive` carrier is picked first (the `_plan_ev_of +
    /// alive*0.1` stand-in), and a SECOND grant the same round is refused even
    /// though the other carrier is still eligible and unused.
    #[test]
    fn second_wind_caps_grants_per_round_at_ceil_carriers_over_the_fraction() {
        let (mut st, mut statics) = buff_line();
        st.player[2] = st.player[0]; // "b" joins "a"'s side for this fixture
        statics[0].second_wind_active = true;
        statics[2].second_wind_active = true;
        st.activated[0] = true;
        st.activated[2] = true;
        let picked = second_wind_candidate(&statics, &st, st.player[0], 149).expect("a candidate exists");
        assert_eq!(picked, 2, "\"b\" (alive 3) outranks \"a\" (alive 2)");
        spend_second_wind(&mut st, picked, 149);
        assert!(
            second_wind_candidate(&statics, &st, st.player[0], 149).is_none(),
            "cap reached this round — \"a\" is still eligible and unused, but capped"
        );
    }

    /// The army cap resets on a NEW round: the same two carriers as above,
    /// "a" already spent in round 0 — round 1 opens a fresh cap and finds
    /// "b" (still unused).
    #[test]
    fn second_wind_round_cap_resets_on_a_new_round() {
        let (mut st, mut statics) = buff_line();
        st.player[2] = st.player[0];
        statics[0].second_wind_active = true;
        statics[2].second_wind_active = true;
        st.activated[0] = true;
        spend_second_wind(&mut st, 0, 149); // round 0's one grant (cap = ceil(2/3) = 1)
        st.round += 1;
        st.activated[2] = true; // "b" enters round 1 already-activated, unused
        assert_eq!(second_wind_candidate(&statics, &st, st.player[0], 149), Some(2));
    }

    // --- TEST WAVE (2026-09-14, D-PROOF) — the alias's NUMBER pin: the
    // EXACT name read (`unit_rule_active`'s own literal, gf
    // human_inquisition) stamps `second_wind_active` through the REAL
    // `build_for`, and the stamp earns exactly ONE grant per game.

    /// "Inquisitorial Agent" (gf/human_inquisition, primitive Second Wind):
    /// the alias carrier re-opens its own activation when the round closes,
    /// the uses counter lands on 1, and the once-per-game gate refuses a
    /// second grant.
    #[test]
    fn an_inquisitorial_agent_carrier_earns_its_one_second_wind_by_name() {
        let mut reg = crate::rules::Registries::new(&repo_root());
        let built = UnitStatic::build_for(
            &mut reg,
            &boost_carrier("gf", "human_inquisition", &["Inquisitorial Agent"]),
            crate::acts::CURRENT_RULES_EPOCH,
        );
        assert!(built.second_wind_active, "the exact name is registry-backed");
        let bare = UnitStatic::build_for(
            &mut reg,
            &boost_carrier("gf", "human_inquisition", &[]),
            crate::acts::CURRENT_RULES_EPOCH,
        );
        assert!(!bare.second_wind_active, "no name, no carrier");

        let (mut st, mut statics) = buff_line();
        statics[0] = UnitStatic { name: "a".into(), model_count: 2, wounds_max: vec![1, 1], ..built };
        st.activated = vec![false, true, true, true];
        st.fatigued[0] = true;
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(!next.activated[0], "the agent re-opens its own activation");
        assert!(!next.fatigued[0], "the re-opened activation clears fatigue");
        assert!(next.second_wind_used[0]);
        assert_eq!(next.second_wind_uses_at(0, 0), 1, "uses_per_game 1: the first grant");
        assert!(
            second_wind_candidate(&statics, &next, next.player[0], 149).is_none(),
            "once per GAME: the spent carrier is never picked again"
        );
    }

    /// D-PROOF (2026-09-15) — "Martial Prowess" (gf dark_elf_raiders,
    /// primitive Second Wind, params `uses_per_game: 1, army_cap_fraction: 3`
    /// — rules_mechanics_gf.json:3135): the EXACT name read stamps the
    /// carrier through the REAL `build_for`, `uses_per_game` stays 1 (a
    /// spent carrier is never picked again), and the army cap is
    /// `ceil(carriers / army_cap_fraction)` — FOUR carriers give 2 grants per
    /// round, the THIRD is refused. The cap half is the deliberately-broken
    /// read's pin: mistyping `SECOND_WIND_CAP_FRACTION` moves THIS fixture's
    /// cap (ceil(4/4) = 1) while every 2-carrier pin stays at 1 either way.
    #[test]
    fn a_martial_prowess_carrier_gets_one_grant_per_game_and_ceil_carriers_over_3_per_round() {
        let mut reg = crate::rules::Registries::new(&repo_root());
        let built = UnitStatic::build_for(
            &mut reg,
            &boost_carrier("gf", "dark_elf_raiders", &["Martial Prowess"]),
            crate::acts::CURRENT_RULES_EPOCH,
        );
        assert!(built.second_wind_active, "the exact name is registry-backed");
        let bare = UnitStatic::build_for(
            &mut reg,
            &boost_carrier("gf", "dark_elf_raiders", &[]),
            crate::acts::CURRENT_RULES_EPOCH,
        );
        assert!(!bare.second_wind_active, "no name, no carrier");

        // uses_per_game 1: the bearer re-opens its own activation once, the
        // grant is spent, and the SAME carrier is never picked again.
        let (mut st, mut statics) = buff_line();
        statics[0] = UnitStatic { name: "a".into(), model_count: 2, wounds_max: vec![1, 1], ..built };
        st.activated = vec![false, true, true, true];
        st.fatigued[0] = true;
        let (next, _) = run_buff(&st, &statics, &buff_action(None), 11);
        assert!(next.second_wind_used[0], "the grant is spent by its own activation");
        assert!(
            second_wind_candidate(&statics, &next, next.player[0], 149).is_none(),
            "uses_per_game 1: the spent carrier is never picked again"
        );

        // ceil(carriers / army_cap_fraction): four LIVING carriers on one
        // side -> cap 2 per round. The first two grants go, the third is
        // refused even though carriers are still eligible and unused. The
        // fixture's joined heroes detach first — `attached_to` carriers are
        // never counted (`second_wind_candidate` skips every joined hero).
        let (mut st4, mut statics4) = buff_line();
        st4.player = vec![0, 0, 0, 0];
        st4.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st4.attached_to = Rc::new(vec![None, None, None, None]);
        st4.alive[3] = 1; // "bh" joins the side alive — the fourth carrier
        st4.wounds[3] = vec![1];
        Rc::make_mut(&mut st4.radii)[3] = vec![IN2M];
        st4.positions[3] = vec![[9.0 * IN2M, 0.0, 0.0]];
        for s in statics4.iter_mut() {
            s.second_wind_active = true;
        }
        st4.activated = vec![true, true, true, true];
        let picked = second_wind_candidate(&statics4, &st4, 0, 149)
            .expect("four carriers, cap 2: a candidate exists");
        spend_second_wind(&mut st4, picked, 149);
        let picked2 = second_wind_candidate(&statics4, &st4, 0, 149)
            .expect("ceil(4 / 3) = 2: the second grant goes");
        spend_second_wind(&mut st4, picked2, 149);
        assert!(
            second_wind_candidate(&statics4, &st4, 0, 149).is_none(),
            "ceil(4 / 3) = 2 — the third grant is refused this round"
        );
    }

    #[test]
    fn second_wind_replays_the_starting_count_only_from_147() {
        let ledger = serde_json::from_str(r#"{"second_wind_start":4,"second_wind_uses":1,"second_wind_used":true}"#).unwrap();
        for epoch in [146, 147] {
            let (mut st, mut statics) = buff_line();
            st.player.fill(0);
            st.attached_to = Rc::new(vec![None; 4]);
            st.activated.fill(true);
            st.alive = vec![1, 1, 1, 0];
            for s in &mut statics { s.second_wind_active = true; }
            crate::io::fold_ledger(&mut st, 0, &ledger, epoch, 1, false, -1);
            assert_eq!(st.second_wind_uses_at(epoch, 0), i64::from(epoch == 147));
            if epoch == 146 { spend_second_wind(&mut st, 0, epoch); }
            let second = second_wind_candidate(&statics, &st, 0, epoch);
            assert_eq!(second, if epoch == 146 { None } else { Some(1) });
            if let Some(i) = second {
                spend_second_wind(&mut st, i, epoch);
                assert_eq!(second_wind_candidate(&statics, &st, 0, epoch), None);
            }
        }
    }

    /// Release pin: from epoch 147 a game keeps the starting Martial Prowess allowance, so a casualty
    /// does not shrink it (GF v3.6.1 army books, Martial Prowess). Epoch 146 replays the living count.
    #[test]
    fn martial_prowess_start_is_live_from_epoch_147_and_living_count_at_146() {
        use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_147_MARTIAL_PROWESS_START};
        // Four carriers started; one is dead and one use is already spent.
        let second_use = |rules_epoch: u32| {
            let ledger = serde_json::from_str(r#"{"second_wind_start":4,"second_wind_uses":1,"second_wind_used":true}"#).unwrap();
            let (mut st, mut statics) = buff_line();
            st.player.fill(0);
            st.attached_to = Rc::new(vec![None; 4]);
            st.activated.fill(true);
            st.alive = vec![1, 1, 1, 0];
            for s in &mut statics { s.second_wind_active = true; }
            crate::io::fold_ledger(&mut st, 0, &ledger, rules_epoch, 1, false, -1);
            if st.second_wind_uses_at(rules_epoch, 0) == 0 { spend_second_wind(&mut st, 0, rules_epoch); }
            second_wind_candidate(&statics, &st, 0, rules_epoch)
        };
        assert!(crate::sim::tracks_second_wind_start(CURRENT_RULES_EPOCH), "a fresh game records the starting count");
        assert!(crate::sim::tracks_second_wind_start(EPOCH_147_MARTIAL_PROWESS_START));
        assert!(!crate::sim::tracks_second_wind_start(EPOCH_147_MARTIAL_PROWESS_START - 1));
        assert_eq!(second_use(EPOCH_147_MARTIAL_PROWESS_START - 1), None, "146: three living carriers allow one use");
        assert_eq!(second_use(EPOCH_147_MARTIAL_PROWESS_START), Some(1), "147: four starting carriers allow two uses");
        assert_eq!(second_use(CURRENT_RULES_EPOCH), Some(1), "the live epoch keeps the starting allowance");
    }

    #[test]
    fn second_wind_counts_spent_and_unactivated_carriers_but_never_offers_them() {
        let mut pool = SecondWindPool::default();
        assert!(!pool.offer(2, false, false, true, true, &[2, 3]));
        assert!(!pool.offer(2, false, false, false, false, &[2]));
        assert!(pool.offer(2, false, false, true, false, &[2]));
        assert!(!pool.offer(2, true, false, true, false, &[2]));
        assert!(!pool.offer(2, false, true, true, false, &[2]));
        assert!(pool.open(0, None) && !pool.open(1, None));
    }

    /// Whether the joined carrier spends Second Wind at `rules_epoch` when its living hero `shares` the rule.
    fn joined_second_wind_used(rules_epoch: u32, shares: bool) -> bool {
        let (mut st, mut statics) = buff_line();
        statics[0].second_wind_active = true;
        statics[1].second_wind_active = shares;
        st.activated = vec![false, true, true, true];
        let seams = Seams { rules_epoch, hero_attach: true, ..Default::default() };
        let (next, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &buff_action(None), &crate::terrain::Terrain::default(),
            seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11),
        ).unwrap();
        assert!(!next.second_wind_used[1]);
        next.second_wind_used[0]
    }

    #[test]
    fn second_wind_checks_the_living_joined_hero_from_150() {
        let epoch = crate::acts::EPOCH_150_MARTIAL_PROWESS_MEMBERS;
        for rules_epoch in [epoch - 1, epoch] {
            for shares in [false, true] {
                assert_eq!(joined_second_wind_used(rules_epoch, shares), shares || rules_epoch < epoch, "{rules_epoch} {shares}");
            }
        }
    }

    /// Release pin: a joined hero without Martial Prowess blocks the extra activation at 150 and at the live epoch.
    #[test]
    fn martial_prowess_members_are_live_from_epoch_150_and_open_at_149() {
        assert!(joined_second_wind_used(crate::acts::EPOCH_150_MARTIAL_PROWESS_MEMBERS - 1, false), "recordings through 149 ignore the joined hero's rules");
        assert!(!joined_second_wind_used(crate::acts::EPOCH_150_MARTIAL_PROWESS_MEMBERS, false), "from 150 every living joined hero must carry the rule");
        assert!(!joined_second_wind_used(CURRENT_RULES_EPOCH, false), "the live epoch checks every joined hero");
        assert!(joined_second_wind_used(CURRENT_RULES_EPOCH, true), "a joined hero with the rule keeps the use");
    }

    /// Co-op C6c: Second Wind start & uses are keyed by owner seat (never folded under side 1) in both
    /// roster orders, and round-end `finish_activation` still reopens P2 after P1 spent theirs.
    #[test]
    fn coop_second_wind_is_tracked_per_owner_in_both_roster_orders() {
        let epoch = crate::acts::EPOCH_199_MARK_GRANTS;
        let l_p1: crate::io::PlainLedger =
            serde_json::from_str(r#"{"second_wind_start":1,"second_wind_uses":1,"second_wind_used":true}"#).unwrap();
        let l_p2: crate::io::PlainLedger =
            serde_json::from_str(r#"{"second_wind_start":4,"second_wind_uses":0,"second_wind_used":false}"#).unwrap();
        for p1_first in [true, false] {
            let (mut st, mut statics) = buff_line();
            st.attached = Rc::new(vec![Vec::new(); 4]);
            st.attached_to = Rc::new(vec![None; 4]);
            let (i1, i2) = if p1_first { (0, 1) } else { (1, 0) };
            st.player = vec![1, 1, 2, 2];
            st.owner = if p1_first { vec![1, 2, 3, 3] } else { vec![2, 1, 3, 3] };
            st.alive = vec![2, 2, 2, 0];
            st.activated = vec![true, true, true, true];
            for s in &mut statics { s.second_wind_active = true; }
            crate::io::fold_ledger(&mut st, i1, &l_p1, epoch, 2, false, -1);
            crate::io::fold_ledger(&mut st, i2, &l_p2, epoch, 2, false, -1);
            assert_eq!(st.second_wind_start.get(&1).copied(), Some(1), "p1_first={p1_first}: P1 start stays 1");
            assert_eq!(st.second_wind_start.get(&2).copied(), Some(4), "p1_first={p1_first}: P2 start stays 4");
            assert_eq!(st.second_wind_uses_at(epoch, 1), 1, "p1_first={p1_first}: P1 used 1");
            assert_eq!(st.second_wind_uses_at(epoch, 2), 0, "p1_first={p1_first}: P2 used 0");
            assert_eq!(second_wind_candidate(&statics, &st, 1, epoch), None, "p1_first={p1_first}: P1 cap full");
            assert_eq!(second_wind_candidate(&statics, &st, 2, epoch), Some(i2), "p1_first={p1_first}: P2 still eligible");
            let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
            let after = crate::sim::finish_activation(&statics, &st, st.clone(), i1, seams, Cover::Recorded(None));
            assert!(!after.activated[i2], "p1_first={p1_first}: round end reopens P2's carrier after P1 spent theirs");
            assert_eq!(after.second_wind_uses_at(epoch, 2), 1, "p1_first={p1_first}: P2 spend booked under owner 2");
            assert_eq!(after.second_wind_uses_at(epoch, 1), 1, "p1_first={p1_first}: P1 uses untouched");
        }
    }
