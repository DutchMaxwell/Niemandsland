use super::*;

    // ------------------------------------------------- BLOCK B11: Quick Shot ---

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

    /// Army books 3.6.1, Quick Shot: "This model may shoot after using Rush actions." From 199 in GF and AoF only the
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
            crate::unit::quick_shot_allows(&mut reg, &p, &[], &[], rules_epoch)
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        for hero in ["Quick Shot", "Quick Shot Aura"] {
            assert!(asks("gf", hero, now), "{hero}");
            assert!(!asks("gf", hero, now - 1), "{hero}: recorded below 199");
            assert!(!asks("gff", hero, now), "{hero}: no joined Heroes in the skirmish games");
        }
        assert!(!asks("gf", "Fearless", now));
    }
