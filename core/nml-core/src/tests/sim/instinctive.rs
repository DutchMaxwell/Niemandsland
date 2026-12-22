use super::*;

    // ---------------------------------------------- block C5: Instinctive ---

    /// (a) A carrier attacking the CLOSEST enemy hits on one better — the +1
    /// rides the strike phase's `hit_mod` fold to the melee hit target.
    #[test]
    fn instinctive_hits_one_better_when_the_target_is_the_closest_enemy() {
        assert_eq!(striker_hit_target(12.0 * IN2M), 3, "Quality 4 + Instinctive's +1");
    }

    /// (b) A second enemy 1" closer forfeits the +1 — the pick stands, the
    /// hit target falls back to the plain Quality (main.gd:5792-5793).
    #[test]
    fn instinctive_is_forfeited_when_a_second_enemy_is_closer() {
        assert_eq!(striker_hit_target(9.0 * IN2M), 4, "a rival 1\" inside the target");
    }

    /// (c) The half-inch band's own boundary: a rival at EXACTLY d - 0.5" is
    /// a tie, not closer — the bonus stands. RED when the band is written
    /// `<=` instead of `<`, or the half inch is dropped.
    #[test]
    fn instinctive_survives_a_rival_on_the_half_inch_band_boundary() {
        assert_eq!(striker_hit_target(9.5 * IN2M), 3, "9.5\" ties inside the band");
    }

    fn instinctive_fixture(near_in: f64, far_in: f64) -> (State, Vec<UnitStatic>, crate::terrain::Terrain) {
        let mut st = four_unit_line();
        let keys = vec!["att".to_string(), "near".to_string(), "far".to_string(), "dead".to_string()];
        st.roster = Rc::new(crate::state::Roster {
            index: keys.iter().cloned().zip(0..).collect(),
            keys,
            profile: vec![0, 1, 2, 3],
        });
        st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(); 4], index: HashMap::new() });
        st.player = vec![0, 1, 1, 1];
        st.alive = vec![2, 2, 2, 0];
        st.attached = Rc::new(vec![vec![]; 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.positions = vec![
            vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.5 * IN2M]],
            vec![[near_in * IN2M, 0.0, 0.0], [near_in * IN2M, 0.0, 1.5 * IN2M]],
            vec![[far_in * IN2M, 0.0, 0.0], [far_in * IN2M, 0.0, 1.5 * IN2M]],
            vec![],
        ];
        st.radii = Rc::new(vec![vec![0.5 * IN2M; 2], vec![0.5 * IN2M; 2], vec![0.5 * IN2M; 2], vec![]]);
        st.wounds = vec![vec![1; 2], vec![1; 2], vec![1; 2], vec![]];
        let mut att = UnitStatic {
            name: "Goblins".into(),
            model_count: 2,
            wounds_max: vec![1, 1],
            shoot: vec![gun("Rifle", 2, 24), gun("Pistol", 1, 12)],
            melee: vec![gun("CCW", 2, 0)],
            rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS,
            ..Default::default()
        };
        att.ctx.quality = 4;
        att.ctx.defense = 4;
        att.ctx.tough = 1;
        att.ctx.models = 2;
        att.ctx.instinctive_hit_bonus = 1;
        att.ctx.instinctive_name = "Instinctive";
        att.ctx.rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS;
        let make_foe = |name: &str, def: i64, tough: i64| {
            let mut u = UnitStatic { name: name.into(), model_count: 2, wounds_max: vec![tough; 2], ..Default::default() };
            u.ctx.quality = 4;
            u.ctx.defense = def;
            u.ctx.tough = tough;
            u.ctx.models = 2;
            u.ctx.rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS;
            u
        };
        let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cell_params: crate::terrain::CellParams {
                table_size_feet: [4.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        (st, vec![att, make_foe("Near", 4, 1), make_foe("Far", 6, 1), make_foe("Dead", 4, 1)], board)
    }

    #[test]
    fn instinctive_refuses_non_closest_shot_split_and_charge_from_199() {
        use crate::activation::{step_activation, ActStep, Input};
        let (st, statics, board) = instinctive_fixture(8.0, 11.0);
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, ..Seams::default() };
        let s198 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1, tray_exact: true, ..Seams::default() };

        // Shooting Far at 199 is refused with reason naming Instinctive and Near.
        let shot_far = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("far".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        let ActStep::Refused { reason, .. } = step_activation(&statics, &st, "att", &board, s199, &shot_far, false) else {
            panic!("shot at Far must be refused at 199");
        };
        assert!(reason.contains("Instinctive") && reason.contains("Near"), "{reason}");

        // Split fire sending a weapon at Far is also refused at 199.
        let split_far = vec![Input::Begin, Input::Intent {
            kind: HOLD,
            shoot: Some("near".into()),
            split: Some(vec![
                crate::io::SplitShot { member: "att".into(), weapon: "Rifle".into(), target: "near".into() },
                crate::io::SplitShot { member: "att".into(), weapon: "Pistol".into(), target: "far".into() },
            ]),
            charge: None, no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &split_far, false), ActStep::Refused { .. }), "split at Far must be refused at 199");

        // Charging Far at 199 is refused with reason naming Instinctive and Near.
        let charge_far = vec![Input::Begin, Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("far".into()), no_step: false, no_defender_step: false, teleport: None }];
        let ActStep::Refused { reason: cr, .. } = step_activation(&statics, &st, "att", &board, s199, &charge_far, false) else {
            panic!("charge at Far must be refused at 199");
        };
        assert!(cr.contains("Instinctive") && cr.contains("Near"), "{cr}");

        // Shooting and charging Near (closest valid) are allowed at 199.
        let shot_near = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("near".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &shot_near, false), ActStep::NeedRoll { target: 3, .. }), "shot at Near allowed with +1");
        let charge_near = vec![Input::Begin, Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("near".into()), no_step: false, no_defender_step: false, teleport: None }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &charge_near, false), ActStep::NeedRoll { target: 3, .. }), "charge at Near allowed with +1");

        // 0.5" tie band: Far at (0, 8.4") vs Near at (8.0", 0) is allowed for both shot and charge (unobstructed).
        let (mut st_tie, statics_tie, _) = instinctive_fixture(8.0, 8.4);
        st_tie.positions[2] = vec![[0.0, 0.0, 8.4 * IN2M], [1.5 * IN2M, 0.0, 8.4 * IN2M]];
        assert!(matches!(step_activation(&statics_tie, &st_tie, "att", &board, s199, &shot_far, false), ActStep::NeedRoll { .. }), "0.4\" tie shot allowed");
        assert!(matches!(step_activation(&statics_tie, &st_tie, "att", &board, s199, &charge_far, false), ActStep::NeedRoll { .. }), "0.4\" tie charge allowed");

        // Closer Aircraft is NOT a valid charge target -> charging Far is allowed and gets +1 to hit.
        let mut st_air = st.clone();
        st_air.aircraft[1] = true;
        assert!(matches!(step_activation(&statics, &st_air, "att", &board, s199, &charge_far, false), ActStep::NeedRoll { target: 3, .. }), "Aircraft skipped for charge");

        // Real terrain wall hides Near (at x=8", z=0 behind a blocking band at x=3..6") while Far (at x=0, z=11") is in sight:
        // shooting Far is legal AND gets the +1 to hit at 199 (nearest enemy behind wall is not a valid target).
        let mut st_wall = st.clone();
        st_wall.positions[2] = vec![[0.0, 0.0, 11.0 * IN2M], [1.5 * IN2M, 0.0, 11.0 * IN2M]];
        let wall_board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells: (13..=17).map(|r| [16.0, r as f64, crate::terrain::FOREST as f64]).collect(),
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        assert!(!rule_sight(&st_wall, Some(&wall_board), 0, 1, s199), "wall hides Near");
        assert!(rule_sight(&st_wall, Some(&wall_board), 0, 2, s199), "Far is in sight");
        assert!(matches!(step_activation(&statics, &st_wall, "att", &wall_board, s199, &shot_far, false), ActStep::NeedRoll { target: 3, .. }), "walled Near skipped for shot and Far gets +1");

        // Below 199: non-closest shot and charge stay allowed (byte-identical).
        assert!(matches!(step_activation(&statics, &st, "att", &board, s198, &shot_far, false), ActStep::NeedRoll { .. }), "198 allows Far shot");
        assert!(matches!(step_activation(&statics, &st, "att", &board, s198, &charge_far, false), ActStep::NeedRoll { .. }), "198 allows Far charge");
    }

    #[test]
    fn instinctive_end_without_attack_logs_one_line_without_blocking_from_199() {
        use crate::activation::{step_activation, ActStep, Input};
        let (st, statics, board) = instinctive_fixture(10.0, 14.0);
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, ..Seams::default() };
        let s198 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1, tray_exact: true, ..Seams::default() };
        let idle = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }];

        // At 199 with valid target: Done (not Refused) + 1 instinctive log line naming Near.
        let ActStep::Done { lines, .. } = step_activation(&statics, &st, "att", &board, s199, &idle, false) else {
            panic!("ending without attack must not block");
        };
        let inst: Vec<_> = lines.iter().filter(|l| l.rule == "instinctive").collect();
        assert_eq!(inst.len(), 1, "expected 1 instinctive line: {lines:?}");
        assert!(inst[0].text.contains("Near"), "{:?}", inst[0]);

        // Shaken carrier: 0 instinctive lines.
        let mut shaken = st.clone();
        shaken.shaken[0] = true;
        let ActStep::Done { lines: sl, .. } = step_activation(&statics, &shaken, "att", &board, s199, &idle, false) else { panic!("shaken done") };
        assert!(sl.iter().all(|l| l.rule != "instinctive"), "{sl:?}");

        // No valid target in range: 0 instinctive lines.
        let (st_out, statics_out, _) = instinctive_fixture(30.0, 34.0);
        let ActStep::Done { lines: ol, .. } = step_activation(&statics_out, &st_out, "att", &board, s199, &idle, false) else { panic!("out done") };
        assert!(ol.iter().all(|l| l.rule != "instinctive"), "{ol:?}");

        // Below 199: 0 instinctive lines.
        let ActStep::Done { lines: l198, .. } = step_activation(&statics, &st, "att", &board, s198, &idle, false) else { panic!("198 done") };
        assert!(l198.iter().all(|l| l.rule != "instinctive"), "{l198:?}");
    }

    #[test]
    fn instinctive_menu_forces_closest_valid_attack_from_199() {
        use crate::menu::{candidates_tuned, Tuning};
        let (mut st, mut statics, board) = instinctive_fixture(10.0, 14.0);
        statics[1].ctx.defense = 2;
        statics[1].ctx.tough = 3;
        st.wounds[1] = vec![3, 3];
        st.objectives = vec![crate::state::Objective { pos: [-10.0 * IN2M, 0.0, 0.0], owner: 0 }];
        let tuning = Tuning { wide_shoot: true, all_targets: 4, ..Tuning::default() };

        // At 199: every candidate attacks "near" (no bare HOLD/RUSH, never "far").
        let c199 = candidates_tuned(&st, &board, &statics, 0, &mut Scratch::default(), tuning);
        assert!(!c199.is_empty(), "menu must have an attack");
        assert!(c199.iter().all(|c| c.shoot.is_some() || c.charge.is_some()), "no non-attack candidate when attack exists: {c199:?}");
        assert!(c199.iter().all(|c| c.shoot.as_deref().unwrap_or("near") == "near" && c.charge.as_deref().unwrap_or("near") == "near"), "must target near only: {c199:?}");

        // Melee-only unit facing a futile Tough(9) Def 2+ Near at 8" vs soft Far at 11": must still charge Near.
        let (mut st_m, mut statics_m, _) = instinctive_fixture(8.0, 11.0);
        statics_m[0].shoot.clear();
        statics_m[0].ctx.quality = 5;
        statics_m[1].ctx.defense = 2;
        statics_m[1].ctx.tough = 9;
        statics_m[1].melee = vec![gun("Claws", 4, 0)];
        st_m.wounds[1] = vec![9, 9];
        let cm = candidates_tuned(&st_m, &board, &statics_m, 0, &mut Scratch::default(), tuning);
        assert!(cm.iter().any(|c| c.kind == CHARGE && c.charge.as_deref() == Some("near")), "must offer charge at Near even when EV is negative: {cm:?}");
        assert!(cm.iter().all(|c| c.charge.as_deref() == Some("near")), "must not offer non-attacks or Far: {cm:?}");

        // At 198: bare HOLD and Far remain in the menu.
        statics[0].rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
        statics[0].ctx.rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
        let c198 = candidates_tuned(&st, &board, &statics, 0, &mut Scratch::default(), tuning);
        assert!(c198.iter().any(|c| c.kind == HOLD && c.shoot.is_none()), "198 keeps bare HOLD");
        assert!(c198.iter().any(|c| c.shoot.as_deref() == Some("far")), "198 allows Far");
    }
