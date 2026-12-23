use super::*;

    // ---- One-core P3 step 59: a Dangerous terrain landing is recorded on the tray ----

    /// `buff_line`'s unit "a" (two one-wound models) HOLDS without a shot, both bases on
    /// `dangerous_bar_board`'s Dangerous cells: a unit that activates in it takes the test (rules 3.6).
    /// The supplied test rolls one 1 and the rest 6, so one model dies, and the tray records that as one
    /// landing on "a" (RED: drop `tray.land`, or take the snapshot after `land_pool_wounds`).
    #[test]
    fn a_supplied_dangerous_test_records_its_landing() {
        let (mut st, statics) = buff_line();
        st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [4.02 * IN2M, 0.0, 0.0]];
        let start = st.positions[0].clone();
        let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
        let mut tray = Tray::supplied(vec![vec![1, 6]]);
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &dangerous_bar_board(),
            seams, &mut GodotRng::new(0), &mut tray).unwrap();
        let r = &shot.rolls[0];
        assert_eq!((r.kind, r.target, r.count, r.faces.as_slice()), ("attack", DANGEROUS_TARGET, 2, &[1, 6][..]),
            "fixture: the Dangerous test is the first roll: {:?}", shot.rolls);
        assert_eq!(after.alive[0], 1, "fixture: the one 1 kills one model");
        let all = tray.all_landings();
        assert_eq!(all.iter().map(|l| l.unit).collect::<Vec<_>>(), vec![0], "one landing, on \"a\": {all:?}");
        let dead: Vec<_> = all[0].models.iter().filter(|m| m.dead).collect();
        assert_eq!(dead.len(), 1, "{all:?}");
        assert!(start.contains(&dead[0].at), "the dead model sits where it started: {all:?} vs {start:?}");
        assert_eq!(start[dead[0].slot], dead[0].at, "P4.0-1: its slot is its capture index: {all:?} vs {start:?}");
        // Step 27: the core says no loss line for a Dangerous test, so the table's removal funnel still says it.
        assert!(!all[0].loss_line, "{all:?}");
    }

    /// P4.0-2: the table remembers a landing by its index in the list, so every step's list must be the one before it with
    /// more at the end. A Dangerous test that kills one of "a"'s models (landing 0) and a volley that kills one of "b"'s two
    /// (landing 1, then b's morale die starves), driven one supplied group at a time: each step's landings are a prefix of
    /// the next step's, a starved step shows both landings, and the last step lists both, in order. RED: `landings_upto`
    /// newest first, or `>=` the stamp, and a step's list is no prefix.
    #[test]
    fn every_step_s_landings_are_a_prefix_of_the_next() {
        let (mut st, mut statics) = buff_line();
        st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [4.02 * IN2M, 0.0, 0.0]];
        st.positions[2].truncate(2); // "b" has two models: losing one puts it at half, so it tests morale
        (st.wounds[2], st.alive[2]) = (vec![1; 2], 2);
        Rc::make_mut(&mut st.radii)[2] = vec![IN2M; 2];
        (statics[2].model_count, statics[2].wounds_max) = (2, vec![1, 1]);
        let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
        let script = [vec![1, 6], vec![6], vec![1], vec![6]]; // Dangerous: one 1; hit; failed save; morale pass
        let mut steps: Vec<(bool, Vec<Landing>)> = Vec::new();
        for k in 0..=script.len() {
            let mut tray = Tray::supplied(script[..k].to_vec());
            let _ = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &dangerous_bar_board(),
                seams, &mut GodotRng::new(0), &mut tray).unwrap();
            let starved = tray.feed().and_then(|f| f.starved_at);
            steps.push((starved.is_some(), starved.map_or_else(|| tray.all_landings(), |(i, _)| tray.landings_upto(i))));
            if starved.is_none() {
                break;
            }
        }
        let (done, last) = steps.last().expect("a step");
        assert!(!*done && steps.len() == 5, "the fixture must starve at four rolls and finish on the fifth: {steps:?}");
        assert_eq!(last.iter().map(|l| l.unit).collect::<Vec<_>>(), vec![0, 2], "Dangerous on \"a\", then the volley on \"b\": {last:?}");
        assert!(steps.iter().any(|(starved, l)| *starved && l.len() == 2), "a starved step must show both landings: {steps:?}");
        for pair in steps.windows(2) {
            assert!(pair[1].1.starts_with(&pair[0].1), "a step's landings are no prefix of the next step's: {pair:?}");
        }
    }

    fn dangerous_regen_line() -> (State, Vec<UnitStatic>, Seams) {
        let (mut st, mut statics) = buff_line();
        st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [4.02 * IN2M, 0.0, 0.0]];
        Rc::get_mut(&mut st.profiles).unwrap().list[0].special_rules.push("Regeneration".into());
        let ctx = &mut statics[0].ctx;
        ctx.regeneration = true;
        ctx.regen_named = true;
        ctx.regen_target = 5;
        let seams = Seams { rules_epoch: 156, hero_attach: true, hero_counts_in_size: true,
            tray_exact: true, dangerous_end_morale: true, ..Seams::default() };
        (st, statics, seams)
    }

    /// Release pin (epoch 156): Regeneration ignores Dangerous Terrain wounds from 156 and at the live
    /// epoch; recordings through 155 allocate every terrain wound without a Regeneration roll.
    #[test]
    fn dangerous_regeneration_is_live_from_epoch_156_and_ignored_at_155() {
        use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
        let (st, statics, base) = dangerous_regen_line();
        let args = DangerousArgs { dice: 3, check_morale: true, ..Default::default() };
        let run = |rules_epoch| {
            let seams = Seams { rules_epoch, ..base };
            let groups = vec![vec![1, 1, 1], vec![4, 5, 6]];
            match step_dangerous(&statics, &st, "a", &dangerous_bar_board(), &args, seams, &groups, "auto") {
                DangerousStep::Done { wounds_landed, lines, .. } => {
                    (wounds_landed, lines.iter().filter(|l| l.rule == "regeneration").count())
                }
                other => panic!("expected Done at epoch {rules_epoch}: {other:?}"),
            }
        };
        assert_eq!(run(crate::acts::EPOCH_156_DANGEROUS_REGENERATION - 1), (3, 0), "155 skips Regeneration on Dangerous Terrain");
        assert_eq!(run(crate::acts::EPOCH_156_DANGEROUS_REGENERATION), (1, 2), "156 rolls Regeneration on Dangerous Terrain");
        assert_eq!(run(crate::acts::CURRENT_RULES_EPOCH), (1, 2), "the live epoch ships Dangerous Terrain Regeneration");
    }

    #[test]
    fn dangerous_regeneration_mixed_table() {
        use crate::dangerous::{step_dangerous, DangerousStep, DangerousArgs};
        let (st, statics, seams) = dangerous_regen_line();
        let groups = vec![vec![1, 1, 1], vec![4, 5, 6]];
        let args = DangerousArgs { dice: 3, check_morale: true, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &dangerous_bar_board(), &args, seams, &groups, "auto") {
            DangerousStep::Done { state, wounds_landed, lines, morale, .. } => {
                assert_eq!((wounds_landed, state.alive[0], state.alive[1]), (1, 1, 1));
                assert_eq!(lines.iter().filter(|l| l.rule == "regeneration").count(), 2);
                assert!(morale.is_none());
            }
            other => panic!("expected one remaining wound: {other:?}"),
        }
    }

    #[test]
    fn dangerous_regeneration_mixed_sim() {
        let (st, statics, seams) = dangerous_regen_line();
        let mut tray = Tray::supplied(vec![vec![1, 1, 1], vec![4, 5, 6]]);
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &dangerous_bar_board(),
            seams, &mut GodotRng::new(0), &mut tray).unwrap();
        assert_eq!((after.alive[0], after.alive[1]), (1, 1), "{:?}", shot.rolls);
        assert_eq!(shot.rolls.len(), 2);
        assert_eq!(tray.all_lines().iter().filter(|l| l.rule == "regeneration").count(), 2);
        assert_eq!(shot.log.iter().filter(|l| l.contains("Regeneration")).count(), 2);
    }

    #[test]
    fn dangerous_regeneration_grant_and_half_on_both_paths() {
        use crate::dangerous::{step_dangerous, DangerousStep, DangerousArgs};
        // One living bearer and one joined hero without the rule. Only a grant can protect them.
        for (grant, terrain, ignore, alive, kept) in [
            (false, vec![1, 6], None, 0, false),
            (true, vec![2, 6], None, 1, true),
            (true, vec![1, 6], Some(5), 1, false),
            (true, vec![1, 6], Some(4), 0, false),
        ] {
            let (mut st, statics, seams) = dangerous_regen_line();
            st.alive[0] = 1;
            st.wounds[0].truncate(1);
            st.positions[0].truncate(1);
            Rc::make_mut(&mut st.radii)[0].truncate(1);
            let once = |rule: &str| mods::LiveMod { attackers: false, scope: Rc::from(""), ..mark(rule) };
            st.buffs[0].push(once("Evasive"));
            if grant { st.buffs[0].push(once("Regeneration")); }
            let mut groups = vec![terrain];
            if let Some(face) = ignore { groups.push(vec![face]); }
            let check = |after: &State, lines: &[LogLine]| {
                assert_eq!((after.alive[0], after.alive[1]), (alive, 1));
                assert_eq!(after.buffs[0].len(), 1 + usize::from(kept));
                assert_eq!(after.buffs[0][0], once("Evasive"));
                assert_eq!(lines.iter().filter(|l| l.rule == "regeneration").count(), usize::from(ignore == Some(5)));
            };
            let args = DangerousArgs { dice: 2, check_morale: true, ..Default::default() };
            match step_dangerous(&statics, &st, "a", &dangerous_bar_board(), &args, seams, &groups, "auto") {
                DangerousStep::Done { state, lines, morale, regen_spent, .. } => {
                    check(&state, &lines);
                    assert!(morale.is_none());
                    assert_eq!(regen_spent.unwrap().len(), usize::from(grant && !kept));
                }
                other => panic!("unexpected grant step: {other:?}"),
            }
            let mut tray = Tray::supplied(groups.clone());
            let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &dangerous_bar_board(),
                seams, &mut GodotRng::new(0), &mut tray).unwrap();
            check(&after, &tray.all_lines());
            assert_eq!(shot.rolls.len(), groups.len(), "{:?}", shot.rolls);
        }
    }

    #[test]
    fn dangerous_regeneration_joined_host_spends_one_of_two_equal_grants() {
        use crate::dangerous::{step_dangerous, DangerousStep, DangerousArgs};
        let (mut st, statics, seams) = dangerous_regen_line();
        assert_eq!(st.attached_to[1], Some(0));
        let grant = || mods::LiveMod { attackers: false, scope: Rc::from(""), name: Rc::from("Blessing"), ..mark("Regeneration") };
        st.buffs[0] = vec![grant(), grant()];
        let groups = vec![vec![1, 6, 6], vec![5]];
        let args = DangerousArgs { dice: 3, ..Default::default() };
        let DangerousStep::Done { state, regen_spent, wounds_landed, .. } =
            step_dangerous(&statics, &st, "a", &dangerous_bar_board(), &args, seams, &groups, "auto")
            else { panic!("expected a completed terrain test") };
        let mut tray = Tray::supplied(groups);
        let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &dangerous_bar_board(),
            seams, &mut GodotRng::new(0), &mut tray).unwrap();
        assert_eq!(wounds_landed, 0);
        assert_eq!((regen_spent, state.buffs[0].len(), after.buffs[0].len()), (Some(vec![(0, 0)]), 1, 1));
        assert_eq!(state.buffs[0], vec![grant()]);
        assert_eq!(after.buffs[0], state.buffs[0]);
    }

    #[test]
    fn dangerous_regeneration_only_remainder_reaches_allocation_and_morale() {
        use crate::dangerous::{step_dangerous, DangerousStep, DangerousArgs};
        use crate::state::Kit;
        let (mut st, statics, seams) = dangerous_regen_line();
        Rc::make_mut(&mut st.attached)[0].clear();
        Rc::make_mut(&mut st.attached_to)[1] = None;
        st.kits = (0..4).map(|_| Rc::new(vec![])).collect();
        st.kits[0] = Rc::new(vec![
            Kit { wounds_max: 1, weapons: vec![1], equipment: 0 },
            Kit { wounds_max: 1, weapons: vec![2], equipment: 0 },
        ]);
        let groups = vec![vec![1, 1], vec![4, 5], vec![6]];
        let args = DangerousArgs { dice: 2, human_owner: true, check_morale: true, ..Default::default() };
        let table = |n, answer| step_dangerous(&statics, &st, "a", &dangerous_bar_board(), &args, seams, &groups[..n], answer);
        assert!(matches!(table(1, ""), DangerousStep::NeedRoll { kind: "regeneration", count: 2, target: 5, .. }));
        match table(2, "") {
            DangerousStep::NeedChoice { wounds: 1, lines, .. } => assert_eq!(lines.iter().filter(|l| l.rule == "regeneration").count(), 1),
            other => panic!("expected a choice for one wound: {other:?}"),
        }
        let check = |landings: &[Landing], lines: &[LogLine]| {
            assert_eq!(landings[0].models.iter().find(|m| m.dead).unwrap().slot, 1);
            assert_eq!(lines.iter().filter(|l| l.rule == "regeneration").count(), 1);
        };
        match table(3, "slot:1") {
            DangerousStep::Done { landings, lines, wounds_landed: 1, morale: Some(_), .. } => check(&landings, &lines),
            other => panic!("expected one casualty and a morale test: {other:?}"),
        }
        let mut tray = Tray::supplied(groups);
        tray.offer_wound_alloc("wound_alloc:dangerous:a:0".into(), Some(vec![1]));
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &dangerous_bar_board(),
            seams, &mut GodotRng::new(0), &mut tray).unwrap();
        check(&tray.all_landings(), &tray.all_lines());
        assert_eq!(after.alive[0], 1);
        assert_eq!(shot.rolls.len(), 3);
        assert_eq!(shot.rolls[2].faces, vec![6]);
    }

    /// A player's test before a cast that follows its move (`DangerousArgs::walked`): the walked path is read, not the start and
    /// not the end alone; the answer's board keeps the start, one model less per loss. RED: count the start (`walked` dropped).
    #[test]
    fn the_test_a_walked_move_owes_counts_its_path_and_keeps_the_start() {
        let (mut st, statics) = buff_line();
        st.positions[0] = vec![[0.0, 0.0, 0.0], [0.02 * IN2M, 0.0, 0.0]];
        let start = st.positions[0].clone();
        let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
        let far: Vec<[f64; 3]> = start.iter().map(|p| [p[0] + 14.0 * IN2M, 0.0, 0.0]).collect();
        let straight: Vec<Vec<[f64; 2]>> = start.iter().zip(&far).map(|(a, b)| vec![[a[0], a[2]], [b[0], b[2]]]).collect();
        let round: Vec<Vec<[f64; 2]>> = start.iter().zip(&far)
            .map(|(a, b)| vec![[a[0], a[2]], [a[0], 20.0 * IN2M], [b[0], 20.0 * IN2M], [b[0], b[2]]]).collect();
        let step = |walked: Option<crate::dangerous::Walked>, faces: &[Vec<u8>]| crate::dangerous::step_dangerous(&statics, &st, "a", &dangerous_bar_board(),
            &crate::dangerous::DangerousArgs { walked, ..Default::default() }, seams, faces, "");
        let asked = |walked| match step(walked, &[]) {
            crate::dangerous::DangerousStep::NeedRoll { kind: "dangerous", count, .. } => count,
            crate::dangerous::DangerousStep::Done { .. } => 0,
            other => panic!("{other:?}"),
        };
        assert_eq!(asked(None), 0, "the start is clear ground");
        assert_eq!(asked(Some((far.clone(), round))), 0, "a way round the cells owes nothing");
        assert_eq!(asked(Some((far.clone(), straight.clone()))), 2, "across them: one die per wound left");
        let crate::dangerous::DangerousStep::Done { state, landings, wounds_landed, .. } = step(Some((far.clone(), straight.clone())), &[vec![1, 6]]) else { panic!("done") };
        assert_eq!((state.alive[0], wounds_landed, landings.len()), (1, 1, 1));
        assert!(start.contains(&state.positions[0][0]), "the later shot or End still sees the whole move: {:?}", state.positions[0]);
        assert!(matches!(step(Some((far[..1].to_vec(), straight)), &[]), crate::dangerous::DangerousStep::Refused(_)), "a placement of the wrong size");
    }
