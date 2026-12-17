use super::*;

    // The one Counter answer the table asks (`table_counter_facts`): GF 3.6.1 p.2 Counter "May strike first with
    // this weapon when charged, unless this unit is Fatigued"; p.1 Shaken "may strike back counting as Fatigued".

    fn member(rules: &[&str], weapons: &[(&str, &[&str], i64)], alive: i64) -> CounterMember {
        let mut p: Profile = serde_json::from_str(r#"{"unit_id":"m","name":"Member"}"#).unwrap();
        p.game_system = "gf".into();
        p.faction_folder = "battle_brothers".into();
        p.special_rules = rules.iter().map(|r| r.to_string()).collect();
        p.weapons = weapons.iter().map(|(name, wr, count)| Weapon {
            name: name.to_string(), range: 0.0, attacks: 1, count: *count, ap: 0,
            rules: wr.iter().map(|r| r.to_string()).collect(),
        }).collect();
        p.model_count = alive.max(1);
        CounterMember { member: TableMember { p, alive }, limited_used: Vec::new() }
    }

    fn facts(members: &[CounterMember], fatigued: bool, shaken: bool, epoch: u32) -> TableCounterFacts {
        let mut reg = Registries::new(&repo_root());
        table_counter_facts(&mut reg, members, fatigued, shaken, epoch)
    }

    /// A joined hero's Counter weapon makes the unit a Counter unit, as the core's strike phase reads it
    /// (`sim` asks the host and its living attached heroes); a dead hero's weapon counts for nothing.
    #[test]
    fn a_joined_heros_counter_weapon_is_the_units_counter_and_a_dead_one_is_not() {
        let host = member(&[], &[("CCW", &[], 5)], 5);
        let hero = member(&["Hero"], &[("Spear", &["Counter"], 1)], 1);
        let f = facts(&[host.clone(), hero.clone()], false, false, CURRENT_RULES_EPOCH);
        assert!(f.has_counter, "the hero's Counter weapon is the joined unit's");
        assert!(f.strikes_first && f.strikes_back);
        let dead = CounterMember { member: TableMember { alive: 0, ..hero.member.clone() }, ..hero };
        assert!(!facts(&[host.clone(), dead], false, false, CURRENT_RULES_EPOCH).has_counter, "a dead hero carries nothing");
        assert!(!facts(&[host], false, false, CURRENT_RULES_EPOCH).has_counter);
    }

    /// The rule and its two printed data aliases count; an Aura / Buff label only grants it.
    #[test]
    fn the_rule_and_its_aliases_count_and_a_grant_label_does_not() {
        for yes in ["Counter", "Counter (spell)", "Counter-Attack", "Counter in Melee"] {
            assert!(facts(&[member(&[yes], &[], 3)], false, false, CURRENT_RULES_EPOCH).has_counter, "{yes}");
        }
        for no in ["Counter in Melee Aura", "Counter in Melee Buff", "Counter-Attack Aura", "Countermeasure"] {
            assert!(!facts(&[member(&[no], &[], 3)], false, false, CURRENT_RULES_EPOCH).has_counter, "{no}");
        }
    }

    /// From `EPOCH_73_V36` a Fatigued or Shaken unit, or one whose every melee weapon is a fired Limited one, does
    /// not strike first; below the wave the switch is the entry's alone.
    #[test]
    fn fatigued_shaken_or_spent_units_never_strike_first_from_rules_36() {
        let v36 = crate::acts::EPOCH_73_V36;
        let fresh = || member(&[], &[("Spear", &["Counter"], 3)], 3);
        assert!(facts(&[fresh()], false, false, v36).strikes_first);
        assert!(!facts(&[fresh()], true, false, v36).strikes_first, "Fatigued");
        assert!(!facts(&[fresh()], false, true, v36).strikes_first, "Shaken counts as Fatigued");
        assert!(facts(&[fresh()], true, true, crate::acts::EPOCH_72_PLAYTEST_RULES).strikes_first, "below the wave");
        let mut spent = member(&[], &[("Spear", &["Counter", "Limited"], 3)], 3);
        assert!(facts(&[spent.clone()], false, false, v36).strikes_back, "an unfired Limited weapon strikes");
        spent.limited_used = vec!["Spear".into()];
        let f = facts(&[spent], false, false, v36);
        assert!(f.has_counter && !f.strikes_back && !f.strikes_first, "nothing left to strike with");
    }

    /// The pre-3.6 Impact cut (v3.5.1 p.13): Counter melee copies capped at the living models, a unit-wide rule
    /// counts every living model, a ranged Counter weapon nothing; from `EPOCH_73_V36` no cut at all.
    #[test]
    fn counter_models_count_living_bearers_below_rules_36_only() {
        let old = crate::acts::EPOCH_72_PLAYTEST_RULES;
        assert_eq!(facts(&[member(&[], &[("Spear", &["Counter"], 5)], 3)], false, false, old).counter_models, 3);
        assert_eq!(facts(&[member(&[], &[("Spear", &["Counter"], 2)], 3)], false, false, old).counter_models, 2);
        assert_eq!(facts(&[member(&["Counter"], &[], 4)], false, false, old).counter_models, 4);
        let mut ranged = member(&[], &[("Pistol", &["Counter"], 3)], 3);
        ranged.member.p.weapons[0].range = 12.0;
        assert_eq!(facts(&[ranged], false, false, old).counter_models, 0, "a ranged weapon never counters");
        let joined = [member(&[], &[("Spear", &["Counter"], 3)], 3), member(&["Hero"], &[("Spear", &["Counter"], 1)], 1)];
        assert_eq!(facts(&joined, false, false, old).counter_models, 4, "the hero's bearer adds");
        assert_eq!(facts(&joined, false, false, crate::acts::EPOCH_73_V36).counter_models, 0, "rules 3.6: no cut");
    }

    /// The entry's own params decide (the table's `RulesRegistry.unit_param` reads): `impact_reduction_per_model`
    /// scales the cut, `strikes_first` false opts the unit out of the strike-first slot. A fixture registry, since
    /// every shipped book prints 1 / true.
    #[test]
    fn the_entry_params_scale_the_cut_and_switch_the_strike_first_slot() {
        let dir = std::env::temp_dir().join(format!("nml_counter_facts_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("assets/solo")).expect("temp map dir");
        std::fs::write(dir.join("assets/solo/rules_mechanics_gf.json"), r#"{"common":{},"factions":{"testfac":{"Counter":
            {"primitive":"Counter","rated":false,"book_version":"3.5.3","params":{"strikes_first":false,"impact_reduction_per_model":2}}}}}"#)
            .expect("write temp mechanics map");
        let mut reg = Registries::new(&dir.to_string_lossy());
        let mut unit = member(&["Counter"], &[], 3);
        unit.member.p.faction_folder = "testfac".into();
        let f = table_counter_facts(&mut reg, &[unit], false, false, crate::acts::EPOCH_72_PLAYTEST_RULES);
        assert_eq!((f.counter_models, f.strikes_first), (6, false), "3 living models at 2 each; the entry opts out");
        let _ = std::fs::remove_dir_all(&dir);
    }
