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
fn book_199_furious_tribes_must_shoot_near_and_hit_on_three() {
    use crate::activation::{step_activation, ActStep, Input};
    let (st, mut statics, board) = instinctive_fixture(8.0, 11.0);
    let p = boost_carrier("aofs", "furious_tribes", &["Instinctive"]);
    let unit = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, 199);
    statics[0].ctx = unit.ctx;
    let seams = Seams { rules_epoch: 199, tray_exact: true, ..Default::default() };
    let shoot = |key: &str| {
        let steps = [Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some(key.into()), split: None, charge: None,
            no_step: false, no_defender_step: false, teleport: None,
        }];
        step_activation(&statics, &st, "att", &board, seams, &steps, false)
    };
    assert!(matches!(shoot("near"), ActStep::NeedRoll { target: 3, .. }));
    assert!(matches!(shoot("far"), ActStep::Refused { reason, .. } if reason.contains("Instinctive")));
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
                &s, &mut next, 1, 0, seams, &mut tray, &mut shot, 6.0, &ChargeClosest::uniform(true),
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
        let (mut st, statics, board) = instinctive_fixture(10.0, 14.0);
        // Near at (+10", 0), Far at (-14", 0). Advancing 6" toward Far puts unit at (-6", 0):
        // Far is now 8" and Near is 16", but Near was closer BEFORE the move.
        st.positions[2] = vec![[-14.0 * IN2M, 0.0, 0.0], [-14.0 * IN2M, 0.0, 1.5 * IN2M]];
        let hit_target = |epoch: u32| -> i64 {
            let seams = Seams { rules_epoch: epoch, tray_exact: true, moved_shoot: true, ..Seams::default() };
            let mut tray = Tray::supplied(vec![vec![1; 4], vec![1; 4]]);
            tray.place(vec![[-6.0 * IN2M, 0.0, 0.0], [-6.0 * IN2M, 0.0, 1.5 * IN2M]], vec![]);
            let act = Action {
                kind: ADVANCE, unit: "att".into(), dest: None, shoot: Some("far".into()),
                charge: None, patient: false, split: None, traced: None, teleport: None,
            };
            let (_, shot) = resolve_stochastic_tray_on_board(
                &statics, &st, &act, &board, seams, &mut GodotRng::new(0), &mut tray,
            ).expect("resolved");
            shot.rolls.iter().find(|r| r.kind == "attack" && r.owner == "Goblins").expect("hit roll").target
        };
        assert_eq!(hit_target(crate::acts::EPOCH_199_MARK_GRANTS), 4, "advancing toward Far must not grant +1 at 199");
        assert_eq!(hit_target(crate::acts::EPOCH_199_MARK_GRANTS - 1), 3, "at 198 legacy post-move closest keeps +1");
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
                    pose: None, free: false,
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

    #[test]
    fn instinctive_step_refuses_non_closest_shot_split_charge_and_advance_toward_far() {
        use crate::activation::{step_activation, ActStep, Input};
        let (mut st, statics, board) = instinctive_fixture(8.0, 11.0);
        st.positions[2] = vec![[-11.0 * IN2M, 0.0, 0.0], [-11.0 * IN2M, 0.0, 1.5 * IN2M]];
        let s199 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, tray_exact: true, moved_shoot: true, ..Seams::default() };
        let s198 = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS - 1, tray_exact: true, moved_shoot: true, ..Seams::default() };

        // HOLD shot at Far refused at 199, allowed at 198.
        let shot_far = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some("far".into()), split: None, charge: None,
            no_step: false, no_defender_step: false, teleport: None,
        }];
        let ActStep::Refused { reason, .. } = step_activation(&statics, &st, "att", &board, s199, &shot_far, false) else {
            panic!("shot at Far must be refused at 199");
        };
        assert!(reason.contains("Instinctive") && reason.contains("Near"), "{reason}");
        assert!(matches!(step_activation(&statics, &st, "att", &board, s198, &shot_far, false), ActStep::NeedRoll { .. }));

        // Split fire sending a weapon at Far refused at 199.
        let split_far = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some("near".into()),
            split: Some(vec![
                crate::io::SplitShot { member: "att".into(), weapon: "Rifle".into(), target: "near".into() },
                crate::io::SplitShot { member: "att".into(), weapon: "Pistol".into(), target: "far".into() },
            ]),
            charge: None, no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &split_far, false), ActStep::Refused { .. }));

        // Charge at Far refused at 199, allowed at 198.
        let charge_far = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("far".into()),
            no_step: false, no_defender_step: false, teleport: None,
        }];
        assert!(matches!(step_activation(&statics, &st, "att", &board, s199, &charge_far, false), ActStep::Refused { .. }));
        assert!(matches!(step_activation(&statics, &st, "att", &board, s198, &charge_far, false), ActStep::NeedRoll { .. }));

        // Point 5 + pre-move target pinning: advancing 6" past the middle toward Far (now 5" vs Near 14")
        // keeps pre-move Near as the fixed target: Near shoots with +1, Far is refused, and Near without moving shoots with +1.
        let adv_at = |at_x: f64, who: &str| vec![
            Input::Begin,
            Input::Placed { at: vec![[at_x * IN2M, 0.0, 0.0], [at_x * IN2M, 0.0, 1.5 * IN2M]], trails: vec![], pose: None, free: false },
            Input::Intent { kind: ADVANCE, shoot: Some(who.into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
        ];
        let r_near_moved = step_activation(&statics, &st, "att", &board, s199, &adv_at(-6.0, "near"), false);
        assert!(matches!(r_near_moved, ActStep::NeedRoll { target: 3, .. }),
            "Near after advancing past middle must still shoot with +1: got {r_near_moved:?}");
        let r_far_moved = step_activation(&statics, &st, "att", &board, s199, &adv_at(-6.0, "far"), false);
        assert!(matches!(r_far_moved, ActStep::Refused { ref reason, .. } if reason.contains("Near")),
            "Far after advancing past middle must be refused naming Near: got {r_far_moved:?}");
        let r_near_still = step_activation(&statics, &st, "att", &board, s199, &adv_at(0.0, "near"), false);
        assert!(matches!(r_near_still, ActStep::NeedRoll { target: 3, .. }),
            "Near without moving must shoot with +1: got {r_near_still:?}");

        // When NO target was valid before moving (both out of 24" range at 26"/29"), advancing 6" into range
        // falls back to the moved board: nearer enemy (20") shoots with +1, farther (23") is refused.
        let (st_far, statics_far, _) = instinctive_fixture(26.0, 29.0);
        let adv_in = |who: &str| vec![
            Input::Begin,
            Input::Placed { at: vec![[6.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 1.5 * IN2M]], trails: vec![], pose: None, free: false },
            Input::Intent { kind: ADVANCE, shoot: Some(who.into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
        ];
        assert!(matches!(step_activation(&statics_far, &st_far, "att", &board, s199, &adv_in("near"), false), ActStep::NeedRoll { target: 3, .. }),
            "post-move Near must shoot with +1 when no target was valid pre-move");
        assert!(matches!(step_activation(&statics_far, &st_far, "att", &board, s199, &adv_in("far"), false), ActStep::Refused { ref reason, .. } if reason.contains("Near")),
            "post-move Far must be refused when no target was valid pre-move");

        // Ending without attack at 199: Done (never blocked) + 1 instinctive log line; 0 when Shaken or at 198.
        let idle = vec![Input::Begin, Input::Intent {
            kind: HOLD, shoot: None, split: None, charge: None,
            no_step: true, no_defender_step: false, teleport: None,
        }];
        let ActStep::Done { lines, .. } = step_activation(&statics, &st, "att", &board, s199, &idle, false) else {
            panic!("idle must not block");
        };
        assert_eq!(lines.iter().filter(|l| l.rule == "instinctive").count(), 1, "{lines:?}");
        let mut shaken = st.clone();
        shaken.shaken[0] = true;
        let ActStep::Done { lines: sl, .. } = step_activation(&statics, &shaken, "att", &board, s199, &idle, false) else { panic!("shaken") };
        assert_eq!(sl.iter().filter(|l| l.rule == "instinctive").count(), 0);
        let ActStep::Done { lines: l198, .. } = step_activation(&statics, &st, "att", &board, s198, &idle, false) else { panic!("198") };
        assert_eq!(l198.iter().filter(|l| l.rule == "instinctive").count(), 0);
    }

    #[test]
    fn instinctive_menu_enforces_pre_move_closest_and_falls_back_past_impassable() {
        use crate::menu::{candidates_tuned, Tuning};
        let (mut st, mut statics, board) = instinctive_fixture(10.0, 14.0);
        st.positions[2] = vec![[-14.0 * IN2M, 0.0, 0.0], [-14.0 * IN2M, 0.0, 1.5 * IN2M]];
        statics[1].ctx.defense = 2;
        statics[1].ctx.tough = 3;
        st.wounds[1] = vec![3, 3];
        st.objectives = vec![crate::state::Objective { pos: [0.0, 0.0, 10.0 * IN2M], owner: 0 }];
        let tuning = Tuning { wide_shoot: true, all_targets: 4, ..Tuning::default() };

        // Point 5: at 199 every candidate attacks Near (no Advance-toward-Far, no idle Hold/Rush).
        let c199 = candidates_tuned(&st, &board, &statics, 0, &mut Scratch::default(), tuning);
        assert!(!c199.is_empty());
        assert!(c199.iter().all(|c| c.shoot.is_some() || c.charge.is_some()), "no non-attack candidate: {c199:?}");
        assert!(
            c199.iter().all(|c| c.shoot.as_deref().unwrap_or("near") == "near" && c.charge.as_deref().unwrap_or("near") == "near"),
            "must never offer Far (including Advance toward Far): {c199:?}"
        );

        // Point 1: Near behind impassable barrier (cannot charge, can shoot), no other enemy -> falls back to HOLD shoot Near.
        let mut st_blk = st.clone();
        st_blk.positions[1] = vec![[6.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 1.5 * IN2M]];
        st_blk.alive[2] = 0;
        st_blk.positions[2].clear();
        statics[1].ctx.tough = 9;
        st_blk.wounds[1] = vec![9, 9];
        let barrier = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            walls: vec![[[3.0 * IN2M, -15.0 * IN2M], [3.0 * IN2M, 15.0 * IN2M]]],
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let cb = candidates_tuned(&st_blk, &barrier, &statics, 0, &mut Scratch::default(), tuning);
        assert!(cb.iter().any(|c| c.shoot.as_deref() == Some("near")), "must fall back to shooting Near: {cb:?}");
        assert!(cb.iter().all(|c| c.charge.as_deref() != Some("near")), "must not offer blocked charge: {cb:?}");

        // At 198: bare HOLD and Far remain in the menu.
        statics[0].rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
        statics[0].ctx.rules_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
        let c198 = candidates_tuned(&st, &board, &statics, 0, &mut Scratch::default(), tuning);
        assert!(c198.iter().any(|c| c.kind == HOLD && c.shoot.is_none()), "198 keeps bare HOLD");
        assert!(c198.iter().any(|c| c.shoot.as_deref() == Some("far")), "198 allows Far");
    }

#[test]
fn book_199_berserker_clans_must_shoot_near_and_hit_on_three() {
    use crate::activation::{step_activation, ActStep, Input};
    let (st, mut statics, board) = instinctive_fixture(8.0, 11.0);
    statics[0] = firefight_books::carrier("berserker_clans", &["Instinctive"], &[], 199);
    let seams = Seams { rules_epoch: 199, tray_exact: true, ..Default::default() };
    let shoot = |key: &str| {
        let steps = [Input::Begin, Input::Intent {
            kind: HOLD, shoot: Some(key.into()), split: None, charge: None,
            no_step: false, no_defender_step: false, teleport: None,
        }];
        step_activation(&statics, &st, "att", &board, seams, &steps, false)
    };
    assert!(matches!(shoot("near"), ActStep::NeedRoll { target: 3, .. }));
    assert!(matches!(shoot("far"), ActStep::Refused { reason, .. } if reason.contains("Instinctive")));
}

    #[test]
    fn charge_menu_keeps_the_reachable_enemy_when_the_better_target_turns() {
        use crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE as TURN;
        use crate::menu::{candidates_tuned, Tuning};
        let (mut st, mut statics, board) = instinctive_fixture(11.0, 15.0);
        statics[0].ctx.instinctive_hit_bonus = 0;
        statics[0].ctx.instinctive_name = "";
        st.bands[0].charge = Some(12.0);
        // The soft target stands opposite the 10" charge. Its bounding circle leaves
        // 11.49", but the narrow end of the turned base leaves 12.6".
        let mut profiles = st.profiles.list.clone();
        let oval = &mut profiles[2];
        oval.base_shape = "oval".into();
        oval.base_w_mm = 70.0;
        oval.base_d_mm = 105.0;
        st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
        st.positions[1] = vec![[0.0, 0.0, 12.5 * IN2M], [1.5 * IN2M, 0.0, 12.5 * IN2M]];
        let z = -13.1 * IN2M - 0.035;
        st.positions[2] = vec![[0.0, 0.0, z], [0.115, 0.0, z]];
        let mut radii = st.radii.as_ref().clone();
        radii[2] = vec![0.035_f64.hypot(0.0525); 2];
        st.radii = Rc::new(radii);
        st.base_turns = Rc::new(vec![vec![], vec![], vec![std::f64::consts::FRAC_PI_2; 2], vec![]]);
        let target = |st: &State, statics: &[UnitStatic], charge_gate, charge_needs_path| {
            let tuning = Tuning { charge_gate, charge_needs_path, ..Tuning::default() };
            candidates_tuned(st, &board, statics, 0, &mut Scratch::default(), tuning)
                .into_iter().find_map(|c| c.charge)
        };
        for epoch in [TURN - 1, TURN] {
            st.command_epoch = epoch;
            statics[0].rules_epoch = epoch;
            // Exercise the distance gate and the optional path filter independently.
            let choices = [(true, false), (false, true)].map(|(gate, path)| target(&st, &statics, gate, path));
            if epoch < TURN {
                assert!(choices.iter().all(|c| matches!(c.as_deref(), None | Some("far"))), "{choices:?}");
            } else {
                assert_eq!(choices.map(|c| c.unwrap_or_default()), ["near", "near"]);
            }
        }
        // A quarter turn brings the better target back into reach.
        st.base_turns = Rc::new(vec![vec![]; 4]);
        assert_eq!(target(&st, &statics, true, true).as_deref(), Some("far"));
    }
