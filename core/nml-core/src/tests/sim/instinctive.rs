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
    fn instinctive_target_refusal_and_valid_closest_bonus_from_199() {
        use crate::activation::{step_activation, ActStep, Input};
        let (st, statics, board) = instinctive_fixture(8.0, 11.0);
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, ..Seams::default() };
        let s198 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1, tray_exact: true, ..Seams::default() };

        // Shooting or charging Far at 199 is refused with reason naming Instinctive and Near.
        let sr = instinctive_target_refusal(&statics, &st, Some(&board), 0, HOLD, 2, s199)
            .expect("shot at Far must be refused at 199");
        assert!(sr.contains("Instinctive") && sr.contains("Near"), "{sr}");
        let cr = instinctive_target_refusal(&statics, &st, Some(&board), 0, CHARGE, 2, s199)
            .expect("charge at Far must be refused at 199");
        assert!(cr.contains("Instinctive") && cr.contains("Near"), "{cr}");

        // Shooting and charging Near (closest valid) are allowed at 199 and get +1.
        assert!(instinctive_target_refusal(&statics, &st, Some(&board), 0, HOLD, 1, s199).is_none());
        assert!(instinctive_target_refusal(&statics, &st, Some(&board), 0, CHARGE, 1, s199).is_none());
        let shot_near = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some("near".into()), split: None, charge: None,
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &shot_near, false), ActStep::NeedRoll { target: 3, .. }));
        let charge_near = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("near".into()),
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &charge_near, false), ActStep::NeedRoll { target: 3, .. }));

        // 0.5" tie band: Far at (0, 8.4") vs Near at (8.0", 0) is allowed for both shot and charge.
        let (mut st_tie, statics_tie, _) = instinctive_fixture(8.0, 8.4);
        st_tie.positions[2] = vec![[0.0, 0.0, 8.4 * IN2M], [1.5 * IN2M, 0.0, 8.4 * IN2M]];
        assert!(instinctive_target_refusal(&statics_tie, &st_tie, Some(&board), 0, HOLD, 2, s199).is_none());
        assert!(instinctive_target_refusal(&statics_tie, &st_tie, Some(&board), 0, CHARGE, 2, s199).is_none());

        // Closer Aircraft is NOT a valid charge target -> charging Far is allowed and gets +1 to hit.
        let mut st_air = st.clone();
        st_air.aircraft[1] = true;
        assert!(instinctive_target_refusal(&statics, &st_air, Some(&board), 0, CHARGE, 2, s199).is_none());
        let charge_far = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("far".into()),
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st_air, "att", &board, s199, &charge_far, false), ActStep::NeedRoll { target: 3, .. }));

        // Real terrain wall hides Near (x=8", z=0 behind blocking band x=3..6") while Far (0, 11") is in sight:
        // shooting Far is allowed AND gets +1 to hit at 199.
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
        assert!(instinctive_target_refusal(&statics, &st_wall, Some(&wall_board), 0, HOLD, 2, s199).is_none());
        let shot_far = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some("far".into()), split: None, charge: None,
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st_wall, "att", &wall_board, s199, &shot_far, false), ActStep::NeedRoll { target: 3, .. }));

        // Below 199: no refusal, no declined line, no mandatory attack.
        assert!(instinctive_target_refusal(&statics, &st, Some(&board), 0, HOLD, 2, s198).is_none());
        assert!(instinctive_target_refusal(&statics, &st, Some(&board), 0, CHARGE, 2, s198).is_none());
        assert!(instinctive_mandatory_attack(&statics, &st, Some(&board), 0, s198).is_none());
        assert!(instinctive_declined_line(&statics, &st, Some(&board), 0, s198).is_none());
    }

    #[test]
    fn instinctive_declined_line_respects_shaken_and_range_from_199() {
        let (st, statics, board) = instinctive_fixture(10.0, 14.0);
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, ..Seams::default() };

        let line = instinctive_declined_line(&statics, &st, Some(&board), 0, s199)
            .expect("valid target yields declined line");
        assert!(line.contains("Instinctive") && line.contains("Near"), "{line}");

        let mut shaken = st.clone();
        shaken.shaken[0] = true;
        assert!(instinctive_declined_line(&statics, &shaken, Some(&board), 0, s199).is_none());

        let (st_out, statics_out, _) = instinctive_fixture(30.0, 34.0);
        assert!(instinctive_declined_line(&statics_out, &st_out, Some(&board), 0, s199).is_none());
    }

    #[test]
    fn instinctive_skips_unreachable_nearer_charge_and_falls_back_to_shot() {
        use crate::activation::{step_activation, ActStep, Input};
        let (mut st, mut statics, _) = instinctive_fixture(6.0, 8.0);
        // Far (8" on -X) is open and reachable; Near (6" on +X) is behind a long impassable barrier at x=3".
        st.positions[2] = vec![[-8.0 * IN2M, 0.0, 0.0], [-8.0 * IN2M, 0.0, 1.5 * IN2M]];
        let barrier = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            walls: vec![[[3.0 * IN2M, -15.0 * IN2M], [3.0 * IN2M, 15.0 * IN2M]]],
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, ..Seams::default() };

        // Player charging reachable Far (8") is allowed AND gets Instinctive +1 (target 3+),
        // because Near (6") cannot be reached across the impassable barrier.
        assert!(
            instinctive_target_refusal(&statics, &st, Some(&barrier), 0, CHARGE, 2, s199).is_none(),
            "reachable Far must not be refused when nearer enemy is behind an impassable barrier"
        );
        let charge_far = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("far".into()),
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(
            matches!(step_activation(&statics, &st, "att", &barrier, s199, &charge_far, false), ActStep::NeedRoll { target: 3, .. }),
            "reachable Far must get +1 when nearer enemy is behind an impassable barrier"
        );

        // When only unreachable Near exists and the unit can shoot it, mandatory attack falls back to shooting Near.
        let mut st_shot_only = st.clone();
        st_shot_only.alive[2] = 0;
        st_shot_only.positions[2].clear();
        statics[1].ctx.defense = 2;
        statics[1].ctx.tough = 9;
        st_shot_only.wounds[1] = vec![9, 9];
        assert_eq!(
            instinctive_mandatory_attack(&statics, &st_shot_only, Some(&barrier), 0, s199),
            Some((HOLD, 1)),
            "mandatory attack must fall back to shooting Near when charge is blocked"
        );

        // Melee-only unit whose only enemy is behind the impassable barrier has NO valid attack -> no declined line.
        let mut statics_melee = statics.clone();
        statics_melee[0].shoot.clear();
        assert!(
            instinctive_mandatory_attack(&statics_melee, &st_shot_only, Some(&barrier), 0, s199).is_none(),
            "unreachable enemy is not a valid melee duty"
        );
        assert!(
            instinctive_declined_line(&statics_melee, &st_shot_only, Some(&barrier), 0, s199).is_none(),
            "unreachable enemy must not log a missed Instinctive duty"
        );
    }

    #[test]
    fn instinctive_gives_no_bonus_on_strike_back_from_199() {
        let (mut st, mut statics, _) = instinctive_fixture(6.0, 14.0);
        // Enemy ("near", index 1) charges Instinctive defender ("att", index 0).
        statics[1].melee = vec![gun("Claws", 1, 0)];
        statics[0].ctx.defense = 2;
        statics[0].ctx.tough = 3;
        st.wounds[0] = vec![3, 3];
        st.positions[1] = vec![[1.1 * IN2M, 0.0, 0.0], [1.1 * IN2M, 0.0, 1.5 * IN2M]];
        let run = |epoch: u32| -> i64 {
            let mut s = statics.clone();
            for u in &mut s {
                u.rules_epoch = epoch;
                u.ctx.rules_epoch = epoch;
            }
            let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
            let mut tray = Tray::seeded(7);
            let mut shot = ShootResult::default();
            let mut next = st.clone();
            tray_charge_closest(
                &s, &mut next, 1, 0, seams, &mut tray, &mut shot, 6.0, true,
                Cover::Recorded(None), 0, 2, 2,
            );
            shot.rolls
                .iter()
                .find(|r| r.kind == "attack" && r.owner == "Goblins")
                .expect("defender strike-back attack roll")
                .target
        };
        assert_eq!(run(crate::acts::EPOCH_199_MARK_GRANTS), 4, "at 199 a strike-back gets plain Quality 4+, no Instinctive +1");
        assert_eq!(run(crate::acts::EPOCH_199_MARK_GRANTS - 1), 3, "at 198 legacy strike-back keeps +1");
    }

    #[test]
    fn instinctive_advance_toward_farther_enemy_does_not_earn_bonus_from_199() {
        use crate::activation::{step_activation, ActStep, Input};
        let (mut st, statics, board) = instinctive_fixture(10.0, 14.0);
        // Near at (+10", 0), Far at (-14", 0). Advancing 6" toward Far puts unit at (-6", 0):
        // Far is now 8" and Near is 16", but Near was closer BEFORE the move.
        st.positions[2] = vec![[-14.0 * IN2M, 0.0, 0.0], [-14.0 * IN2M, 0.0, 1.5 * IN2M]];
        let s199 = Seams {
            rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS,
            tray_exact: true,
            moved_shoot: true,
            ..Seams::default()
        };
        let s198 = Seams {
            rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1,
            tray_exact: true,
            moved_shoot: true,
            ..Seams::default()
        };
        let adv_far = vec![
            Input::Begin,
            Input::Placed {
                at: vec![[-6.0 * IN2M, 0.0, 0.0], [-6.0 * IN2M, 0.0, 1.5 * IN2M]],
                trails: vec![],
                pose: None,
            },
            Input::Intent {
                kind: ADVANCE, shoot: Some("far".into()), split: None, charge: None,
                no_step: false, no_defender_step: false, teleport: None,
            },
        ];
        let step = step_activation(&statics, &st, "att", &board, s199, &adv_far, false);
        assert!(
            matches!(step, ActStep::NeedRoll { target: 4, .. }),
            "advancing toward Far must not make Far the closest target or grant +1 at 199: got {step:?}"
        );
        let step198 = step_activation(&statics, &st, "att", &board, s198, &adv_far, false);
        assert!(
            matches!(step198, ActStep::NeedRoll { target: 3, .. }),
            "at 198 legacy post-move closest keeps +1: got {step198:?}"
        );
    }

    #[test]
    fn non_instinctive_closest_target_rule_still_judges_at_shot_after_advance_at_199() {
        use crate::activation::{step_activation, ActStep, Input};
        let (mut st, mut statics, board) = instinctive_fixture(10.0, 14.0);
        // Plain Brutal-like (surge_closest) shooter with no Instinctive: Near at (+10", 0), Far at (-14", 0).
        // Advancing 6" to (-6", 0) makes Far (8") the closest valid target at the moment of the shot.
        st.positions[2] = vec![[-14.0 * IN2M, 0.0, 0.0], [-14.0 * IN2M, 0.0, 1.5 * IN2M]];
        statics[0].ctx.instinctive_hit_bonus = 0;
        statics[0].ctx.instinctive_name = "";
        statics[0].shoot = vec![gun("Rifle", 2, 24)];
        statics[0].shoot[0].surge = true;
        statics[0].shoot[0].surge_closest = true;
        statics[0].shoot[0].alias_gate = true;
        let save_count = |epoch: u32| -> i64 {
            let seams = Seams { rules_epoch: epoch, tray_exact: true, moved_shoot: true, ..Seams::default() };
            let t = vec![
                Input::Begin,
                Input::Placed {
                    at: vec![[-6.0 * IN2M, 0.0, 0.0], [-6.0 * IN2M, 0.0, 1.5 * IN2M]],
                    trails: vec![],
                    pose: None,
                },
                Input::Intent {
                    kind: ADVANCE, shoot: Some("far".into()), split: None, charge: None,
                    no_step: false, no_defender_step: false, teleport: None,
                },
                Input::Faces(vec![6, 6]),
            ];
            let step = step_activation(&statics, &st, "att", &board, seams, &t, false);
            let ActStep::NeedRoll { count, .. } = step else {
                panic!("expected defense roll after 2 sixes: got {step:?}");
            };
            count
        };
        assert_eq!(save_count(crate::acts::EPOCH_199_MARK_GRANTS - 1), 4, "at 198 post-advance closest triggers surge_closest");
        assert_eq!(save_count(crate::acts::EPOCH_199_MARK_GRANTS), 4, "at 199 post-advance closest must still trigger surge_closest");
    }
