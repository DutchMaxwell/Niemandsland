use super::*;

use crate::rules::Registries;

    // ---- STANDALONE_SWEEP_A_2026-09-14, row `Crossing Attack` (ledger
    //      proven_vs_read.tsv line 10, proof_kind "none"): the move-triggered
    //      damage roll — `crossing_attack_of` reads the EXACT name off the
    //      unit's rule list (unit.rs) and `tray_crossing_attack` rolls X dice
    //      at the wound target on the executed move's trail (sim.rs). -------

    /// The checkout this crate lives in — mirrors the dice tests' helper.
    fn repo_root() -> String {
        format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
    }

    /// The carrier's REAL profile through the import's own stamp: one model
    /// carrying "Crossing Attack(2)" (gf/high_elf_fleets fields the name with
    /// `{rating: "X", wound_target: 6}`) and no weapons, so the crossing roll
    /// is the only dice this activation can produce.
    fn crossing_carrier() -> UnitStatic {
        let p: Profile = serde_json::from_str(
            r#"{"unit_id": "a", "name": "Crosser", "model_count": 1,
                "quality": 4, "defense": 4, "tough": 1,
                "game_system": "gf", "faction_folder": "high_elf_fleets",
                "special_rules": ["Crossing Attack(2)"], "weapons": []}"#,
        )
        .expect("the crossing carrier's profile parses");
        let mut reg = Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, crate::acts::CURRENT_RULES_EPOCH)
    }

    /// A single-model carrier "a" (1"-radius base) facing a single-model enemy
    /// "b" parked ON the advance lane at x=5": a straight 12" advance from
    /// x=0 to x=12" crosses b's base — the trigger geometry of the table's
    /// post-move crossing roll (`_solo_apply_crossing_attack` main.gd:17086).
    fn crossing_line() -> (State, Vec<UnitStatic>) {
        let mut st = four_unit_line();
        st.roster = Rc::new(Roster {
            keys: vec!["a".into(), "b".into()],
            index: ["a".to_string(), "b".to_string()]
                .iter()
                .enumerate()
                .map(|(i, k)| (k.clone(), i))
                .collect(),
            profile: vec![0, 1],
        });
        let carrier_profile: Profile = serde_json::from_str(
            r#"{"unit_id": "a", "name": "Crosser", "model_count": 1,
                "quality": 4, "defense": 4, "tough": 1,
                "game_system": "gf", "faction_folder": "high_elf_fleets",
                "special_rules": ["Crossing Attack(2)"], "weapons": []}"#,
        )
        .expect("the carrier's state profile parses");
        let target_profile: Profile =
            serde_json::from_str(r#"{"unit_id": "b", "name": "Target"}"#).expect("profile");
        st.profiles = Rc::new(Profiles {
            list: vec![carrier_profile, target_profile],
            index: HashMap::new(),
        });
        st.player = vec![0, 1];
        st.alive = vec![1, 1];
        st.attached = Rc::new(vec![vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, None]);
        st.positions = vec![vec![[0.0, 0.0, 0.0]], vec![[5.0 * IN2M, 0.0, 0.0]]];
        st.wounds = vec![vec![1], vec![1]];
        st.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
        st.bands[0].advance = 12.0;
        let carrier = crossing_carrier();
        let target = UnitStatic {
            ctx: Ctx { defense: 4, tough: 1, models: 1, ..Default::default() },
            name: "Target".into(),
            model_count: 1,
            wounds_max: vec![1],
            ..Default::default()
        };
        (st, vec![carrier, target])
    }

    /// THE STAMP: the exact name "Crossing Attack" is what produces the spec —
    /// X = the rule's OWN rating ("Crossing Attack(2)" -> 2), each 6+ one
    /// wound (`wound_target` 6, the registry's own param).
    #[test]
    fn crossing_attack_stamps_its_rating_as_the_dice_count_at_the_current_epoch() {
        let carrier = crossing_carrier();
        let spec = carrier
            .crossing_attack
            .as_ref()
            .expect("the exact name \"Crossing Attack\" stamps the spec");
        assert_eq!(
            (spec.dice, spec.wound_target),
            (2, 6),
            "Crossing Attack(2): X = the rule's own rating 2, wounds on a 6+"
        );
    }

    /// THE ROLL: the executed advance's trail crosses the enemy base, so the
    /// tray draws exactly the rating's dice at the wound target, and the
    /// report names the rule (rules-must-log, sim.rs's own push).
    #[test]
    fn crossing_attack_rolls_its_rating_at_the_wound_target_and_logs_itself() {
        let (st, statics) = crossing_line();
        let mut tray = Tray::seeded(1);
        let mut rng = crate::rng::GodotRng::new(0);
        let (_next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &advance_to(12.0), &crate::terrain::Terrain::default(),
            Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .unwrap();
        let crossing: Vec<&crate::dice::Roll> =
            shot.rolls.iter().filter(|r| r.owner == "Crosser").collect();
        assert_eq!(
            crossing.len(),
            1,
            "one crossing roll for one crossed enemy: {:?}",
            shot.rolls
        );
        assert_eq!(
            (crossing[0].count, crossing[0].target),
            (2, 6),
            "X dice (the rating) at the 6+ wound target: {:?}",
            crossing[0]
        );
        assert!(
            shot.log.iter().any(|l| l.contains("Crossing Attack") && l.contains("Crosser")),
            "rules-must-log: the line names the rule and its bearer: {:?}",
            shot.log
        );
    }

    /// D20 (a), `EPOCH_67_MARKERS_BURSTS` — a carrier with a printed rating,
    /// spread models, one crosses on its own; a joined hero (1 model,
    /// separate roster index) carrying the SAME rule, crossing too.
    /// `state`/`next` are hand-built (no move resolver in the loop) so the
    /// per-model geometry is exact: on "a" (5 models, z spread ±3"/±0.5"/0"),
    /// the victim's 1" base at z=0 is crossed by exactly 3 of the 5 legs
    /// (z = -0.5", 0", 0.5"); "ah" (1 model, z=0) crosses too.
    fn crossing_multi_before_after() -> (State, State, Vec<UnitStatic>) {
        let mut before = four_unit_line();
        let zs_in = [-3.0_f64, -0.5, 0.0, 0.5, 3.0];
        before.positions[0] = zs_in.iter().map(|z| [0.0, 0.0, z * IN2M]).collect();
        before.wounds[0] = vec![1; 5];
        Rc::make_mut(&mut before.radii)[0] = vec![IN2M; 5];
        before.positions[1] = vec![[0.0, 0.0, 0.0]];
        before.wounds[1] = vec![1];
        Rc::make_mut(&mut before.radii)[1] = vec![IN2M];
        before.positions[2] = vec![[6.0 * IN2M, 0.0, 0.0]];
        before.wounds[2] = vec![3];
        Rc::make_mut(&mut before.radii)[2] = vec![IN2M];
        before.positions[3] = vec![[0.0, 100.0 * IN2M, 0.0]]; // parked off the corridor, unused
        before.roster = Rc::new(Roster {
            keys: vec!["a".into(), "ah".into(), "b".into(), "bh".into()],
            index: ["a", "ah", "b", "bh"].iter().enumerate()
                .map(|(i, k)| (k.to_string(), i)).collect(),
            profile: vec![0, 1, 2, 3],
        });
        let carrier_json = |unit_id: &str, name: &str, model_count: i64| {
            format!(
                r#"{{"unit_id": "{unit_id}", "name": "{name}", "model_count": {model_count},
                    "quality": 4, "defense": 4, "tough": 1,
                    "game_system": "gf", "faction_folder": "high_elf_fleets",
                    "special_rules": ["Crossing Attack(2)"], "weapons": []}}"#
            )
        };
        let carrier_profile: Profile = serde_json::from_str(&carrier_json("a", "Crosser", 5))
            .expect("carrier profile parses");
        let hero_profile: Profile = serde_json::from_str(&carrier_json("ah", "Hero", 1))
            .expect("hero profile parses");
        let victim_profile: Profile =
            serde_json::from_str(r#"{"unit_id": "b", "name": "Target"}"#).expect("profile");
        let bh_profile: Profile =
            serde_json::from_str(r#"{"unit_id": "bh", "name": "BH"}"#).expect("profile");
        before.profiles = Rc::new(Profiles {
            list: vec![carrier_profile, hero_profile, victim_profile, bh_profile],
            index: HashMap::new(),
        });
        let mut reg = Registries::new(&repo_root());
        let carrier = UnitStatic::build_for(&mut reg, &before.profiles.list[0], crate::acts::CURRENT_RULES_EPOCH);
        let hero = UnitStatic::build_for(&mut reg, &before.profiles.list[1], crate::acts::CURRENT_RULES_EPOCH);
        let target = UnitStatic {
            ctx: Ctx { defense: 4, tough: 1, models: 1, ..Default::default() },
            name: "Target".into(), model_count: 1, wounds_max: vec![3], ..Default::default()
        };
        let bh = UnitStatic { name: "BH".into(), model_count: 1, wounds_max: vec![1], ..Default::default() };
        let mut after = before.clone();
        for pos in after.positions[0].iter_mut() { pos[0] += 12.0 * IN2M; }
        for pos in after.positions[1].iter_mut() { pos[0] += 12.0 * IN2M; }
        (before, after, vec![carrier, hero, target, bh])
    }

    /// THE PER-MODEL COUNT: 3 of "a"'s 5 models cross -> 3 x the rating's dice
    /// (2 -> 6); the joined hero "ah" rolls its OWN entry too (dropped
    /// `return`, the shared per-activation early-out).
    #[test]
    fn crossing_attack_scales_dice_by_crossing_models_and_a_joined_hero_rolls_too() {
        let (before, mut after, statics) = crossing_multi_before_after();
        let seams = Seams { rules_epoch: crate::acts::EPOCH_67_MARKERS_BURSTS, hero_attach: true, ..Seams::default() };
        let mut tray = Tray::seeded(1);
        let mut shot = crate::dice::ShootResult::default();
        crate::sim::tray_crossing_attack(&statics, &before, &mut after, 0, seams, &mut tray, &mut shot);
        let host_roll = shot.rolls.iter().find(|r| r.owner == "Crosser")
            .expect("the host's own crossing roll is on the tray");
        assert_eq!(host_roll.count, 6, "3 crossing models x the rating (2) = 6 dice: {:?}", shot.rolls);
        let hero_roll = shot.rolls.iter().find(|r| r.owner == "Hero")
            .expect("D20 a: the joined hero's own entry must roll too — got {:?}");
        assert_eq!(hero_roll.count, 2, "the hero's own 1 crossing model x 2 = 2 dice: {:?}", shot.rolls);
        assert!(
            shot.log.iter().any(|l| l.contains("Crossing Attack") && l.contains("Crosser")),
            "rules-must-log names the host — got {:#?}", shot.log
        );
        assert!(
            shot.log.iter().any(|l| l.contains("Crossing Attack") && l.contains("Hero")),
            "rules-must-log names the hero — got {:#?}", shot.log
        );
    }

    /// Below the gate: unchanged — ONE roll at the rating (2), no per-model
    /// scaling, and (the pre-batch-D shape) the hero's own entry is silent —
    /// the shared once-per-activation early return stays below the gate.
    #[test]
    fn below_epoch_67_crossing_attack_keeps_the_old_once_per_bearer_unscaled_reading() {
        let (before, mut after, statics) = crossing_multi_before_after();
        let seams = Seams { rules_epoch: crate::acts::EPOCH_66_DISTANCE_TRUTH, hero_attach: true, ..Seams::default() };
        let mut tray = Tray::seeded(1);
        let mut shot = crate::dice::ShootResult::default();
        crate::sim::tray_crossing_attack(&statics, &before, &mut after, 0, seams, &mut tray, &mut shot);
        let host_roll = shot.rolls.iter().find(|r| r.owner == "Crosser")
            .expect("the host still rolls below the gate");
        assert_eq!(host_roll.count, 2, "below the gate: the plain rating, no per-model scaling: {:?}", shot.rolls);
    }

    /// The epoch gate (the FROZEN `EPOCH_7_TABLE_RULES`): a record below 7
    /// keeps the pre-port silence — the corpus replay reading.
    #[test]
    fn below_epoch_7_the_crossing_attack_stays_silent() {
        let (st, statics) = crossing_line();
        let mut tray = Tray::seeded(1);
        let mut rng = crate::rng::GodotRng::new(0);
        let (_next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &advance_to(12.0), &crate::terrain::Terrain::default(),
            Seams { rules_epoch: crate::acts::EPOCH_7_TABLE_RULES - 1, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .unwrap();
        assert!(
            shot.rolls.is_empty(),
            "no crossing roll below the gate: {:?}",
            shot.rolls
        );
        assert!(shot.log.iter().all(|l| !l.contains("Crossing Attack")));
    }

    /// D-PAR1: the Crossing Attack's wounds are the target owner's to place (`wound_alloc:a:b:crossing`). "b" is two Tough(3)
    /// models with mixed kits on the lane; both crossing dice wound (6, 6, no save). Offered with an answer, the named slot takes
    /// both wounds; not offered, the automatic order piles both on the other model. RED: land by `land_wounds_with` alone -> the
    /// answer changes nothing.
    #[test]
    fn crossing_attack_lands_on_the_target_owners_picks() {
        use crate::state::Kit;
        let (mut st, mut statics) = crossing_line();
        st.positions[1] = vec![[5.0 * IN2M, 0.0, 0.0], [5.0 * IN2M, 0.0, 2.5 * IN2M]];
        st.wounds[1] = vec![3, 3];
        st.alive[1] = 2;
        Rc::make_mut(&mut st.radii)[1] = vec![IN2M; 2];
        let kit = |w: u16| Kit { weapons: vec![w], equipment: 0, wounds_max: 3 };
        st.kits = vec![Rc::new(Vec::new()), Rc::new(vec![kit(1), kit(2)])];
        statics[1].model_count = 2;
        statics[1].wounds_max = vec![3, 3];
        (statics[1].ctx.tough, statics[1].ctx.models) = (3, 2);
        let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
        let run = |answer: Option<Vec<usize>>| {
            let mut tray = Tray::supplied(vec![vec![6, 6], vec![6; 8], vec![6; 8]]);
            if answer.is_some() {
                tray.offer_wound_alloc("wound_alloc:a:b:crossing".into(), answer);
            }
            let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &advance_to(12.0),
                &crate::terrain::Terrain::default(), seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
            assert!(shot.log.iter().any(|l| l.contains("Crossing Attack") && l.contains("2 of 2 dice wound")), "{:?}", shot.log);
            let reached = tray.feed().map(|f| f.wound_choices.iter().any(|c| c.reached.is_some())).unwrap_or(false);
            let refused = tray.feed().is_some_and(|f| f.wound_choices.iter().any(|c| c.bad.is_some()));
            (next.wounds[1].clone(), reached, refused)
        };
        let (auto, ..) = run(None);
        assert_eq!(auto.iter().sum::<i64>(), 4, "fixture: two wounds land: {auto:?}");
        assert_ne!(auto, vec![2, 2], "fixture: the automatic order piles them on one model");
        // p.15 (`EPOCH_137_TOUGH_OWNER_PICKS`): the owner piles them on the model the automatic order spares; spreading them
        // over two Tough models is refused.
        let spared = auto.iter().position(|&w| w == 3).expect("the automatic order spares one model");
        let (picked, reached, refused) = run(Some(vec![spared, spared]));
        assert!(reached && !refused, "the crossing landing reaches the offered choice");
        let mut want = vec![3, 3];
        want[spared] = 1;
        assert_eq!(picked, want, "the owner's answer piles the two wounds on the spared model");
        assert!(run(Some(vec![0, 1])).2, "spreading over two Tough models is refused");
    }
