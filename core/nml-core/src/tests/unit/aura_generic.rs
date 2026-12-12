use super::*;

    // ---------------- The generic "<X> Aura" grant (EPOCH_138_GENERIC_AURA) ----------------
    //
    // The import stamps the bare base of ANY carried "<X> Aura" onto the unit and its heroes, and the table
    // read it back generically (`AiEv.aura_granted_rule`: strip " Aura"; an "Aura Channel" entry hands its
    // `grants` verbatim). The core only expanded its frozen listed names, so an unlisted aura ("Stealth Aura",
    // primitive Stealth) was lost. From 138 the core grants it; below 138 the listed-name read stays.

    #[test]
    fn an_unlisted_aura_grants_its_base_from_138_and_at_137_not() {
        let on = aura_static("Stealth Aura", "custodian_brothers", crate::acts::EPOCH_138_GENERIC_AURA);
        assert!(on.ctx.stealth, "epoch 138: the unlisted 'Stealth Aura' grants Stealth to its unit");
        let below = aura_static("Stealth Aura", "custodian_brothers", crate::acts::EPOCH_137_TOUGH_OWNER_PICKS);
        assert!(!below.ctx.stealth, "epoch 137: the old listed-name read keeps the unlisted aura inert");
        assert!(!aura_static("", "custodian_brothers", crate::acts::EPOCH_138_GENERIC_AURA).ctx.stealth,
            "the rule-less carrier stays inert");
    }

    /// The door's answer (`table_aura_granted_bases`, the old `AiEv.aura_granted_rules`) equals the expansion's
    /// own added bases on a small fixture: a host with an Aura-Channel entry and an unlisted aura, a hero with a
    /// second unlisted aura. Every door base lands on the unit and on every hero.
    #[test]
    fn the_door_read_matches_the_expansion_on_a_small_fixture() {
        let tpl = AURA_HEADER
            .replace("robot_legions", "daemons_of_war")
            .replace("\"special_rules\":[]", "\"special_rules\":[\"Furious Aura\",\"Stealth Aura\"]")
            .replace("\"attached_hero_rules\":[]", "\"attached_hero_rules\":[[\"Evasive Aura\"]]");
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        let door = table_aura_granted_bases(&mut reg, p, 138);
        assert_eq!(door, vec!["Furious".to_string(), "Stealth".to_string(), "Evasive".to_string()],
            "the Aura-Channel entry hands its `grants`, the unlisted auras strip ' Aura'");
        let expanded = expand_generic_aura(&mut reg, p, 138).into_owned();
        let original: Vec<String> = p.special_rules.clone();
        let added: Vec<String> = expanded.special_rules.iter()
            .filter(|r| !original.iter().any(|o| o == *r)).cloned().collect();
        assert_eq!(added, door, "the expansion grants exactly the door's bases on the unit");
        for hero in expanded.attached_hero_rules.iter() {
            for base in door.iter() {
                assert!(hero.iter().any(|r| r == base), "hero gains '{base}': {hero:?}");
            }
        }
        assert_eq!(expand_generic_aura(&mut reg, p, 137).into_owned().special_rules, original,
            "below 138 the profile is unchanged: no generic grant");
    }
