use super::*;

    // ------------------------------------------------- BLOCK B11: Quick Shot ---

    /// Round-four reader case 1: a Rush drops the host at the Rush filter, before reach. The host's 9" gun is 1" short
    /// and the Hero's 6" gun 4" short; the refusal rows must follow the real volley's filter, not rank the host first.
    #[test]
    fn refusal_rows_follow_the_rush_filter_not_the_hosts_shortfall() {
        use crate::activation::{volley_shots_detail, Input};
        let (mut st, mut statics) = buff_line();
        let mut list = st.profiles.list.clone();
        list.iter_mut().for_each(|p| p.game_system = "gf".into());
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(0), None, None]);
        st.positions[0] = vec![[-2.0 * IN2M, 0.0, 0.0]];
        st.positions[1] = vec![[-2.0 * IN2M, 0.0, 0.0]];
        st.positions[2] = vec![[12.0 * IN2M, 0.0, 0.0]];
        st.radii = Rc::new(vec![vec![IN2M], vec![IN2M], vec![IN2M], vec![]]);
        st.wounds = vec![vec![1], vec![1], vec![1], vec![]];
        st.alive = vec![1, 1, 1, 0];
        statics[0].model_count = 1;
        statics[0].wounds_max = vec![1];
        statics[0].shoot = vec![gun("host9", 2, 9)];
        statics[1].model_count = 1;
        statics[1].wounds_max = vec![1];
        statics[1].shoot = vec![gun("hero6", 2, 6)];
        statics[2].model_count = 1;
        statics[2].wounds_max = vec![1];
        (statics[0].quick_shot_active, statics[1].quick_shot_active) = (false, true);
        let seams = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, hero_attach: true, sighting: true,
            range_by_base_edge: true, tray_exact: true, moved_shoot: true, ..Seams::default() };
        let t = vec![Input::Begin,
            Input::Placed { pose: None, free: false, at: vec![[0.0; 3], [0.0; 3]], trails: Vec::new() },
            Input::Intent { kind: RUSH, shoot: Some("b".into()), split: None, charge: None,
                no_step: true, no_defender_step: false, teleport: None }];
        let (_, shots, refusal) = volley_shots_detail(&statics, &st, "a", &crate::terrain::Terrain::default(), seams, &t, true);
        assert!(shots.iter().all(|s| s.attacks == 0), "{shots:?}");
        let r = refusal.expect("refusal rows");
        let host = r.guns.iter().find(|g| g.member == "a").expect("host row");
        assert_ne!(host.why, "out of range", "host was dropped by the Rush filter, not by reach: {:?}", r.guns);
        assert!(host.why.contains("Rush") || host.why.contains("Quick Shot"), "{:?}", host);
        let hero = r.guns.iter().find(|g| g.member == "ah").expect("hero row");
        assert_eq!((hero.weapon.as_str(), hero.why.as_str()), ("hero6", "out of range"), "{:?}", r.guns);
        assert!((hero.shortfall_in.unwrap() - 4.0).abs() < 1e-6, "{:?}", hero);
    }

    /// A Quick Shot carrier's RUSH still rolls its volley, and the activation
    /// names the rule (rules-must-log).
    #[test]
    fn quick_shot_lets_a_rush_action_fire_its_volley() {
        let (st, mut statics) = buff_line();
        statics[0].quick_shot_active = true;
        let (_, shot) = run_buff(&st, &statics, &rush_shoot("b"), 11);
        assert!(!shot.rolls.is_empty());
        assert!(shot.log.iter().any(|l| l.starts_with("Quick Shot:")));
    }

    /// The same RUSH, no rule: no volley, no log line — RUSH stays a move-only
    /// action for every carrier that does not have Quick Shot.
    #[test]
    fn without_quick_shot_a_rush_action_never_shoots() {
        let (st, statics) = buff_line();
        let (_, shot) = run_buff(&st, &statics, &rush_shoot("b"), 11);
        assert!(shot.rolls.is_empty());
        assert!(shot.log.is_empty());
    }

    /// ADVANCE already shoots regardless of Quick Shot — B11 only widens the
    /// predicate to include RUSH, it must not touch ADVANCE's own gate.
    #[test]
    fn advance_shoots_with_or_without_quick_shot() {
        let (st, mut statics) = buff_line();
        let (_, without) = run_buff(&st, &statics, &advance_shoot("b"), 11);
        assert!(!without.rolls.is_empty());
        statics[0].quick_shot_active = true;
        let (_, with_rule) = run_buff(&st, &statics, &advance_shoot("b"), 11);
        assert!(!with_rule.rolls.is_empty());
    }

    /// Army books 3.6.1, Quick Shot lets the model that has it shoot after a Rush. From 199 in GF and AoF only the
    /// models that have it fire after a Rush; an Aura in the unit covers all. Below 199 the unit's own rule decides.
    #[test]
    fn after_a_rush_only_the_models_with_quick_shot_fire() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        // "a" and its joined Hero "ah" carry a rifle each; `on` = who has the rule, `raw` = the Hero's printed rules.
        let fired = |system: &str, rules_epoch: u32, on: [bool; 2], raw: &str, action: Action| {
            let (mut st, mut statics) = buff_line();
            let mut list = st.profiles.list.clone();
            list.iter_mut().for_each(|p| p.game_system = system.into());
            list[1].special_rules = vec![raw.to_string()];
            st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            statics[1].shoot = statics[0].shoot.clone();
            statics[1].ctx.quality = 4;
            (statics[0].quick_shot_active, statics[1].quick_shot_active) = (on[0], on[1]);
            let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
            let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(),
                seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11)).unwrap();
            let owners: Vec<String> = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.owner.clone()).collect();
            (owners, shot.log.into_iter().filter(|l| l.starts_with("Quick Shot:")).collect::<Vec<_>>())
        };
        for system in ["gf", "aof"] {
            let (owners, lines) = fired(system, now, [false, true], "", rush_shoot("b"));
            assert_eq!((owners, lines), (vec!["ah".to_string()],
                vec!["Quick Shot: ah shoots after its Rush action, a does not have it".to_string()]), "{system}: the Hero's rule");
            let (owners, _) = fired(system, now, [true, false], "", rush_shoot("b"));
            assert_eq!(owners, ["a"], "{system}: the unit's rule does not cover the Hero");
            assert_eq!(fired(system, now, [true, true], "", rush_shoot("b")).0, ["a", "ah"], "{system}: both have it");
            assert_eq!(fired(system, now, [true, false], "Quick Shot Aura", rush_shoot("b")).0, ["a", "ah"], "{system}: an Aura");
            assert_eq!(fired(system, now, [false, true], "", advance_shoot("b")).0, ["a", "ah"], "{system}: no Rush, no limit");
            assert_eq!(fired(system, now - 1, [true, false], "", rush_shoot("b")).0, ["a", "ah"], "{system}: recorded below 199");
            assert!(fired(system, now - 1, [false, true], "", rush_shoot("b")).0.is_empty(), "{system}: recorded below 199");
        }
    }

    /// The table's board-free door (`quick_shot_allows`): from 199 in GF and AoF a joined Hero's own rule opens the Rush
    /// shot too; the caller sends the living Heroes' rules.
    #[test]
    fn the_table_door_counts_a_joined_heros_quick_shot() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let mut asks = |system: &str, hero: &str, rules_epoch: u32| {
            let p: crate::state::Profile = serde_json::from_str(&format!(
                r#"{{"unit_id":"a","name":"a","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016,
                "game_system":"{system}","faction_folder":"goblin_reclaimers","attached_hero_rules":[["Hero","{hero}"]]}}"#)).unwrap();
            crate::unit::quick_shot_allows(&mut reg, &p, false, &[], &[], rules_epoch)
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        for hero in ["Quick Shot", "Quick Shot Aura"] {
            assert!(asks("gf", hero, now), "{hero}");
            assert!(!asks("gf", hero, now - 1), "{hero}: recorded below 199");
            assert!(!asks("gff", hero, now), "{hero}: no joined Heroes in the skirmish games");
        }
        assert!(!asks("gf", "Fearless", now));
    }

    /// A unit nobody of which lives any more (lost in Dangerous Terrain on its Rush): below 199 its own answer stands.
    #[test]
    fn below_199_a_unit_without_a_living_model_keeps_its_own_answer() {
        use crate::activation::{rush_shot_refusal_at, Input};
        let (mut st, mut statics) = buff_line();
        statics[0].quick_shot_active = true;
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.alive[0] = 0;
        let at = st.positions[0].iter().map(|p| [p[0] + 0.2, p[1], p[2]]).collect();
        let inputs = [Input::Begin, Input::Placed { pose: None, free: false, at, trails: vec![] }];
        assert_eq!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &inputs, Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH - 1, ..Default::default() }, &Default::default()), None);
    }

    /// The table's door from 199: a unit whose own models are all dead brings no rule of its own.
    #[test]
    fn the_table_door_asks_a_dead_units_own_rule_no_more() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let mut asks = |hero: &str, rules_epoch: u32| {
            let p: crate::state::Profile = serde_json::from_str(&format!(
                r#"{{"unit_id":"a","name":"a","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016,
                "game_system":"gf","faction_folder":"goblin_reclaimers","special_rules":["Quick Shot"],"attached_hero_rules":[["Hero","{hero}"]]}}"#)).unwrap();
            crate::unit::quick_shot_allows(&mut reg, &p, true, &[], &[], rules_epoch)
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        assert!(!asks("Fearless", now), "the dead unit's rule");
        assert!(asks("Quick Shot", now), "the living Hero's own");
        assert!(asks("Fearless", now - 1), "recorded below 199");
    }
