use super::*;

    // ------------- design #816 PR 2 (core): Teleport / Ethereal reposition -----

    /// The registry-built carrier: a gf profile whose ONLY rule is "Teleport",
    /// read off the REAL registry. The REAL `build_for` product, read at `epoch`.
    fn tp_bearer(rules_epoch: u32, rule: &str, system: &str, faction: &str) -> UnitStatic {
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
            special_rules: vec![rule.into()],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: system.into(),
            faction_folder: faction.into(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let mut reg = crate::rules::Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, rules_epoch)
    }

    /// One bearer "a" at the origin (1" radius, 1 model), no hero, no enemies.
    fn tp_line(rules_epoch: u32) -> (State, Vec<UnitStatic>) {
        let (st, _) = dangerous_line();
        let a = tp_bearer(rules_epoch, "Teleport", "gf", "daemons_of_change");
        (st, vec![a, UnitStatic { name: "ah".into(), ..Default::default() }, UnitStatic { name: "b".into(), ..Default::default() }, UnitStatic { name: "bh".into(), ..Default::default() }])
    }

    fn run_tp(st: &State, statics: &[UnitStatic], rules_epoch: u32, to: Option<[f64; 2]>) -> (State, ShootResult) {
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let act = crate::io::Action { kind: ADVANCE, unit: "a".into(), dest: None,
            shoot: None, charge: None, patient: false, split: None, traced: None, teleport: to };
        resolve_stochastic_tray_on_board(
            statics, st, &act, &crate::terrain::Terrain::default(),
            Seams { rules_epoch, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .unwrap()
    }

    #[test]
    fn teleport_hold_is_refused_at_epoch_66_but_ethereal_hold_remains_legal() {
        let (st, mut statics) = tp_line(crate::acts::EPOCH_66_DISTANCE_TRUTH);
        let from = geom::centre(&st.positions[0]);
        let to = [from[0] as f64 + 2.0 * IN2M, from[2] as f64];
        let act = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None,
            charge: None, patient: false, split: None, traced: None, teleport: Some(to) };
        let run = |statics: &[UnitStatic], epoch| {
            let mut tray = Tray::seeded(11);
            let mut rng = crate::rng::GodotRng::new(0);
            resolve_stochastic_tray_on_board(statics, &st, &act,
                &crate::terrain::Terrain::default(),
                Seams { rules_epoch: epoch, ..Seams::default() }, &mut rng, &mut tray)
                .unwrap().0
        };
        let old = run(&statics, crate::acts::EPOCH_65_MELEE_TRUTH);
        let current = run(&statics, crate::acts::EPOCH_66_DISTANCE_TRUTH);
        assert!(old.teleport_used[0], "old records keep their HOLD teleport");
        assert!(!current.teleport_used[0], "Teleport cannot fire on HOLD from epoch 66");
        statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
        assert!(run(&statics, crate::acts::EPOCH_66_DISTANCE_TRUTH).teleport_used[0],
            "Ethereal still repositions on HOLD");
    }

    /// (1) a replayed act carrying the record's `teleport` block lands the
    /// formation ON the recorded centroid (the record decides), sets the
    /// latch, and names rule, band cap and landing centroid (rules-must-log).
    #[test]
    fn replay_of_a_recorded_teleport_lands_on_the_recorded_centroid() {
        let (st, statics) = tp_line(8);
        let from = geom::centre(&st.positions[0]);
        // 2" along +x — inside the 3" Advance cap. Metres on the wire.
        let to: [f64; 2] = [(from[0] + 2.0 * IN2M as f32) as f64, from[2] as f64];
        let (next, shot) = run_tp(&st, &statics, 8, Some(to));
        let centre = geom::centre(&next.positions[0]);
        assert!(
            (centre[0] as f64 - to[0]).abs() < 1e-6 && (centre[2] as f64 - to[1]).abs() < 1e-6,
            "byte-exact landing at the recorded centroid, got {centre:?}"
        );
        assert!(next.teleport_used[0], "the latch is set");
        assert!(
            shot.log.iter().any(|l| l.contains("Teleport") && l.contains("repositions")),
            "rules-must-log: {:?}",
            shot.log
        );
    }

    /// (2a) the live cap: an Advance-band reposition is REFUSED past 3" — the
    /// recorded `to` at 3.5" cannot happen, the formation stays (the beat
    /// would clamp; here the recorded arm trusts the record, so this is the
    /// LIVE candidate arm's cap, probed through the menu constant).
    #[test]
    fn teleport_cap_is_3_after_an_advance_and_6_after_a_rush() {
        assert_eq!(crate::unit::teleport_cap_in("Teleport", false), 3.0);
        assert_eq!(crate::unit::teleport_cap_in("Teleport", true), 6.0);
        assert_eq!(crate::unit::teleport_cap_in("Ethereal", false), 6.0);
        assert_eq!(crate::unit::teleport_cap_in("Ethereal", true), 6.0);
    }

    #[test]
    fn teleport_probe_excludes_stay_and_the_first_step_beyond_the_distance_tolerance() {
        let from = [0.2, 0.0, -0.1];
        for (name, rush, inches) in [("Teleport", false, 3.0), ("Teleport", true, 6.0), ("Ethereal", false, 6.0)] {
            let cap = crate::unit::teleport_cap_in(name, rush);
            let allowed = |d: f64| crate::sim::teleport_candidate_in_range(
                cap, from, [from[0], from[1], from[2] + (d * IN2M) as f32],
            );
            assert!(!allowed(0.0));
            assert!(allowed(inches));
            assert!(allowed(inches + 0.0005));
            assert!(!allowed(inches + 0.002));
        }
    }

    #[test]
    fn teleport_rush_log_uses_six_inch_cap_from_epoch_66() {
        let (st, statics) = tp_line(crate::acts::EPOCH_66_DISTANCE_TRUTH);
        let from = geom::centre(&st.positions[0]);
        let to = [from[0] as f64 + 2.0 * IN2M, from[2] as f64];
        let act = Action { kind: RUSH, unit: "a".into(), dest: None, shoot: None,
            charge: None, patient: false, split: None, traced: None, teleport: Some(to) };
        let log_at = |epoch| {
            let mut tray = Tray::seeded(11);
            let mut rng = crate::rng::GodotRng::new(0);
            resolve_stochastic_tray_on_board(&statics, &st, &act,
                &crate::terrain::Terrain::default(),
                Seams { rules_epoch: epoch, ..Seams::default() }, &mut rng, &mut tray)
                .unwrap().1.log.join("\n")
        };
        assert!(log_at(crate::acts::EPOCH_65_MELEE_TRUTH).contains("within 3\""));
        assert!(log_at(crate::acts::EPOCH_66_DISTANCE_TRUTH).contains("within 6\""));
    }

    /// (2b) the LIVE rollout arm: a Reposition act (kind 4) for a Teleport
    /// bearer lands at the probed candidate, never past the cap — a 3.5"
    /// pull toward the objective clamps to the 3" cap; Ethereal goes 6" flat.
    #[test]
    fn the_live_reposition_never_exceeds_the_cap() {
        let (mut st, mut statics) = tp_line(8);
        // An objective 6" ahead of the bearer: the objective probe wants 6",
        // the 3" Advance cap clamps the landing.
        st.objectives = vec![crate::state::Objective {
            pos: [st.positions[0][0][0] + 6.0 * IN2M, 0.0, 0.0],
            owner: 0,
        }];
        st.teleport_used = vec![false; 4];
        statics[0].teleport = Some(crate::unit::TeleportSpec { name: "Teleport".into(), standalone_reposition: true });
        let act = crate::io::Action { kind: REPOSITION, unit: "a".into(), dest: None,
            shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
        let mut rng = crate::rng::GodotRng::new(0);
        let next = resolve_stochastic_on_board(
            &statics, &st, &act, &crate::terrain::Terrain::default(),
            Seams { rules_epoch: 8, ..Seams::default() }, &mut rng,
        )
        .unwrap();
        let centre = geom::centre(&next.positions[0]);
        let moved_in = ((centre[0] as f64 - st.positions[0][0][0]) / IN2M) as f64;
        assert!(
            moved_in <= 3.06 && moved_in > 2.9,
            "clamped to the 3\" cap, got {moved_in}\""
        );
        assert!(next.teleport_used[0], "the latch is set on a take");
    }

    /// (3) once per activation: a state whose latch stands (folded from the
    /// record) refuses a second live reposition in the SAME activation read —
    /// the beat is entry-clear, so the proof is the FOLD + the beat's refusal
    /// arm: latch set -> no landing shift even when the action carries `to`
    /// for a NON-bearer read... the once-per-activation form here: the beat
    /// runs at most once per resolve, and the fold's stale true survives only
    /// until the entry clear — asserted on the post-act latch.
    #[test]
    fn the_latch_is_once_per_activation_and_the_fold_carries_it() {
        let (st, statics) = tp_line(8);
        let from = geom::centre(&st.positions[0]);
        let to: [f64; 2] = [(from[0] + 2.0 * IN2M as f32) as f64, from[2] as f64];
        let (next, _) = run_tp(&st, &statics, 8, Some(to));
        assert!(next.teleport_used[0], "taken this activation");
        // And the io fold: a record whose ledger carries the block folds the
        // latch in (the wire form the recorder writes: a Vector2 string).
        let plain = r#"{"round":0,"rounds_total":1,"units":{"a":{"player":1,"alive":1,"activated":false,"shaken":false,"fatigued":false,"in_cover":false,"aircraft":false,"dormant":false,"dormant_models":0,"dormant_wounds":[],"casts":0,"morale_bonus":0,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":1.0,"positions":[[0.0,0.0,0.0]],"wounds":[1],"radii":[0.0254],"mods":{},"mods_base":{},"attached":[],"attached_to":"","ledger":{"teleport":{"used":true,"to":"(0.42, -0.17)"}}}}}"#.to_string();
        let profile = crate::state::Profile {
            cost: 0,
            unit_id: "a".into(), name: "a".into(), quality: 4, defense: 4, tough: 1,
            wounds_max: vec![1], model_count: 1, weapons: vec![],
            special_rules: vec!["Teleport".into()], caster_value: 0, base_radius: 0.0,
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0,
            game_system: "gf".into(), faction_folder: "daemons_of_change".into(),
            item_grants: vec![], attached_hero_rules: vec![], move_bands: Default::default(),
        };
        let mut index = std::collections::HashMap::new();
        index.insert("a".to_string(), 0);
        let mut pc = crate::state::ProfileCache::new(std::rc::Rc::new(crate::state::Profiles {
            list: vec![profile], index,
        }));
        let mut rc = None;
        let st2 = crate::io::state_from_json(&plain, &mut pc, &mut rc).unwrap();
        assert!(st2.teleport_used[0], "the ledger block folds the latch");
    }

    /// (4) a unit WITHOUT the name never repositions — recorded block or not.
    #[test]
    fn a_unit_without_the_name_never_repositions() {
        let (st, statics) = tp_line(8);
        let from = geom::centre(&st.positions[0]);
        // Unit "b" (index 2) carries no Teleport — an act naming it with a
        // recorded block must move nothing.
        let act = crate::io::Action { kind: ADVANCE, unit: "b".into(), dest: None,
            shoot: None, charge: None, patient: false, split: None, traced: None,
            teleport: Some([(from[0] + 2.0 * IN2M as f32) as f64, from[2] as f64]) };
        let mut tray = Tray::seeded(5);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &act, &crate::terrain::Terrain::default(),
            Seams { rules_epoch: 8, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .unwrap();
        assert_eq!(next.positions[2], st.positions[2], "no bearer, no shift");
        assert!(!next.teleport_used[2], "and no latch");
    }

    /// (5) an epoch-6 record replays byte-identical: the same act with a
    /// `teleport` block, resolved below the FROZEN epoch 7, moves nothing and
    /// stamps no latch.
    #[test]
    fn an_epoch_6_record_is_byte_identical() {
        let (st, statics) = tp_line(6);
        let from = geom::centre(&st.positions[0]);
        let (next, shot) = run_tp(&st, &statics, 6, Some([(from[0] + 2.0 * IN2M as f32) as f64, from[2] as f64]));
        assert_eq!(next.positions[0], st.positions[0], "no shift below epoch 7");
        assert!(!next.teleport_used[0], "no latch below epoch 7");
        assert!(!shot.log.iter().any(|l| l.contains("Teleport")), "{:?}", shot.log);
    }

    /// (6) the epoch-8 menu gate: a Teleport bearer at `rules_epoch: 7` gets
    /// NO Reposition candidate from `candidates_tuned` — the epoch-7 corpus
    /// was recorded without it — and at `rules_epoch: 8` exactly ONE,
    /// appended LAST (the W1 tail-growth precedent).
    #[test]
    fn the_reposition_candidate_is_menu_gated_on_epoch_8() {
        let menu_at = |epoch: u32| {
            let (mut st, statics) = tp_line(epoch);
            // dangerous_line's roster points 4 units at a 1-entry profiles.list
            // (its sim paths never read state.profile); candidates_tuned's
            // forces_hold read needs the slot, so fill it 4 wide.
            let profile: crate::state::Profile =
                serde_json::from_str(r#"{"unit_id":"a","name":"a"}"#).unwrap();
            st.profiles = Rc::new(crate::state::Profiles {
                list: vec![profile; 4],
                index: HashMap::new(),
            });
            st.objectives = vec![crate::state::Objective {
                pos: [st.positions[0][0][0] + 6.0 * IN2M, 0.0, 0.0],
                owner: 0,
            }];
            crate::menu::candidates_tuned(
                &st, &crate::terrain::Terrain::default(), &statics, 0,
                &mut Scratch::default(), crate::menu::Tuning::default(),
            )
        };
        let m7 = menu_at(7);
        assert!(
            !m7.iter().any(|c| c.kind == REPOSITION),
            "epoch 7's menu carries no Reposition candidate (recorded without it), got {:?}",
            m7.iter().filter(|c| c.kind == REPOSITION).map(|c| c.kind).collect::<Vec<_>>()
        );
        let m8 = menu_at(8);
        assert_eq!(
            m8.iter().filter(|c| c.kind == REPOSITION).count(), 1,
            "exactly ONE Reposition candidate at epoch 8"
        );
        assert_eq!(m8.last().map(|c| c.kind), Some(REPOSITION), "appended LAST");
        assert_eq!(menu_at(crate::acts::EPOCH_65_MELEE_TRUTH)
            .iter().filter(|c| c.kind == REPOSITION).count(), 1,
            "epoch 65 keeps the old standalone Teleport candidate");
        assert_eq!(menu_at(crate::acts::EPOCH_66_DISTANCE_TRUTH)
            .iter().filter(|c| c.kind == REPOSITION).count(), 0,
            "Teleport no longer supplies a HOLD-like standalone action");
    }

    /// L-RF1 F7: a recorded Teleport whose landing centroid is inside an intact house (a solid tier cell) is refused - the
    /// formation stays, the latch stays clear, and the log names the rule and why. Red before: the beat moved the unit
    /// onto the house with no terrain check. Planted: the same board without `solid_cells` lands as recorded.
    #[test]
    fn a_teleport_never_lands_in_a_house() {
        let (st, statics) = tp_line(crate::acts::CURRENT_RULES_EPOCH);
        let from = geom::centre(&st.positions[0]);
        let to: [f64; 2] = [from[0] as f64 + 2.0 * IN2M, from[2] as f64];
        let cell = |v: f64, n: f64| ((v / IN2M / 3.0) + n / 2.0).floor() as u16;
        let board = |solid: bool| {
            let mut p: crate::terrain::PlainTerrain = serde_json::from_value(serde_json::json!({"cells": [], "sandbox": [],
                "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": IN2M}})).unwrap();
            p.tiers = Some(crate::terrain::TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] });
            if solid { p.solid_cells = vec![cell(to[1], 16.0) * 24 + cell(to[0], 24.0)]; }
            crate::terrain::Terrain::build(&p)
        };
        let run = |t: &crate::terrain::Terrain| {
            let act = crate::io::Action { kind: ADVANCE, unit: "a".into(), dest: None,
                shoot: None, charge: None, patient: false, split: None, traced: None, teleport: Some(to) };
            resolve_stochastic_tray_on_board(&statics, &st, &act, t, Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() },
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11)).unwrap()
        };
        let (next, shot) = run(&board(true));
        assert!(!next.teleport_used[0] && geom::centre(&next.positions[0]) == from, "the unit stays off the house");
        assert!(shot.log.iter().any(|l| l.contains("Teleport keeps its position - a building is impassable")), "rules-must-log: {:?}", shot.log);
        let (open, _) = run(&board(false));
        assert!(open.teleport_used[0], "planted: no solid cell, the record lands");
    }

    /// L-RF1 F7 review: the live probe never picks a landing on a house - not for the unit's own models (planted: on a
    /// board without the solid cell it picks exactly that landing), and, with `hero_attach`, not where only a JOINED hero
    /// would land on one (the beat moves the hero too and would refuse it, and the menu would offer it again). Red before:
    /// the probe checked `&[si]` only, so the hero case returned the refused landing.
    #[test]
    fn the_probe_skips_landings_on_a_house_for_the_unit_and_its_joined_hero() {
        let (mut st, _) = tp_line(crate::acts::CURRENT_RULES_EPOCH);
        st.positions[1] = vec![[0.0, 0.0, 6.0 * IN2M]]; // the joined hero (four_unit_line attaches unit 1 to unit 0), 6 in south
        st.objectives = vec![crate::state::Objective { pos: [st.positions[0][0][0] + 6.0 * IN2M, 0.0, 0.0], owner: 0 }]; // pulls 3 in east
        let cell = |p: [f64; 2]| ((p[1] / IN2M / 3.0 + 8.0).floor() as u16) * 24 + (p[0] / IN2M / 3.0 + 12.0).floor() as u16;
        let board = |solid: Vec<u16>| {
            let mut p: crate::terrain::PlainTerrain = serde_json::from_value(serde_json::json!({"cells": [], "sandbox": [],
                "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": IN2M}})).unwrap();
            p.tiers = Some(crate::terrain::TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] });
            p.solid_cells = solid;
            crate::terrain::Terrain::build(&p)
        };
        let probe = |t: &crate::terrain::Terrain, heroes: bool| crate::sim::teleport_probe(&st, (0, &[(0, 3.0)]), 3.0, Some(t), Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, hero_attach: heroes, ..Seams::default() }, None);
        let p0 = probe(&board(vec![]), false).expect("the open board gives a landing");
        let xz = [p0[0] as f32, p0[1] as f32];
        // A 1.5 mm gap clears a solid edge (1 mm), but not that same provider wall (2 mm).
        let adjacent = board(vec![cell([p0[0] + 4.0 * IN2M, p0[1]])]);
        let walls = adjacent.solid_walls_world_m();
        let gap = walls.iter().map(|w| crate::mv::geom2::point_seg_distance(xz, w[0], w[1])).fold(f64::INFINITY, f64::min);
        let mut one = st.clone();
        let centre = geom::centre(&st.positions[0]);
        one.positions[0] = vec![centre.map(f64::from)];
        let radius = gap - 0.0015;
        Rc::make_mut(&mut one.radii)[0] = vec![radius];
        let mut table = crate::sim::TeleportClearance { radius, walls, discs: vec![] };
        let check = |s: &State, t: Option<&crate::sim::TeleportClearance>| crate::sim::teleport_probe(s, (0, &[(0, 3.0)]), 3.0, Some(&adjacent), Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, hero_attach: false, ..Seams::default() }, t);
        assert_eq!(check(&one, None), Some(p0));
        assert_ne!(check(&one, Some(&table)), Some(p0));
        table.walls.clear();
        table.discs.push((xz, 0.016));
        assert_ne!(check(&one, Some(&table)), Some(p0));
        Rc::make_mut(&mut one.radii)[0][0] = gap - 0.0005;
        assert_ne!(check(&one, None), Some(p0));
        assert_eq!(probe(&board(vec![]), true), Some(p0), "planted: no house, the hero changes nothing");
        // the unit's own landing on a house
        let unit_house = board(vec![cell(p0)]);
        assert_ne!(probe(&unit_house, false), Some(p0), "the probe skips a landing on a house");
        // only the hero's landing on a house
        let from = geom::centre(&st.positions[0]);
        let hero = [st.positions[1][0][0] + p0[0] - from[0] as f64, st.positions[1][0][2] + p0[1] - from[2] as f64];
        let hero_house = board(vec![cell(hero)]);
        assert_eq!(probe(&hero_house, false), Some(p0), "without hero_attach the hero does not move: the landing stays");
        assert_ne!(probe(&hero_house, true), Some(p0), "with hero_attach the probe skips a landing where only the hero hits a house");
    }

    #[test]
    fn speed_debuff_move_direct_teleport_keeps_the_mark() {
        let (mut st, statics) = tp_line(247);
        st.command_epoch = 247;
        st.mark_speed_debuff(0, crate::mods::SpeedDebuff(0, 1));
        let mut action = buff_action(None);
        (action.kind, action.dest, action.teleport) = (ADVANCE, None, Some([2. * IN2M, 0.]));
        let mut tray = Tray::supplied(vec![]);
        let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(),
            Seams { rules_epoch: 247, ..Default::default() }, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        assert!(after.teleport_used[0]);
        assert_eq!(after.speed_debuff[0], st.speed_debuff[0]);
        assert!(!tray.all_lines().iter().any(|line| line.rule == "speed_debuff"));
    }
