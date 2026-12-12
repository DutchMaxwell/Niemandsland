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

    /// A Utility Buff aura whose registry entry ALREADY carries its grant is not stripped again BY THE
    /// EXPANSION — while the door keeps answering as the table always did. gf/robot_legions
    /// "Unstoppable when Shooting Aura" resolves to `{primitive: Utility Buff, grants_rule: Unstoppable,
    /// scope: shooting}`: the entry hands "Unstoppable" out itself, so the epoch-138 expansion leg adds
    /// nothing. The door still returns the strip base ("Unstoppable when Shooting", a Lacerate alias) —
    /// main's answer, which the import stamps onto the unit; the double reading the door witness caught
    /// (3 rolls instead of the pinned 2) came from the expansion leg only.
    #[test]
    fn a_utility_buff_aura_that_grants_its_rule_is_not_stripped_again() {
        let tpl = AURA_HEADER.replace(
            "\"special_rules\":[]",
            "\"special_rules\":[\"Unstoppable when Shooting Aura\"]",
        );
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        assert_eq!(
            table_aura_granted_bases(&mut reg, p, 138),
            vec!["Unstoppable when Shooting".to_string()],
            "the door answers as the table always did (main): the strip base joins at every epoch"
        );
        let original = p.special_rules.clone();
        let expanded = expand_generic_aura(&mut reg, p, 138);
        assert!(matches!(expanded, Cow::Borrowed(_)), "nothing to add: the profile is not cloned");
        assert_eq!(expanded.into_owned().special_rules, original,
            "the aura is granted once (by its own entry), never twice");
        assert_eq!(table_aura_granted_bases(&mut reg, p, 72).len(), 1,
            "below EPOCH_73_V36 the read stays the old bare strip");
    }

    /// The door's answer (`table_aura_granted_bases`, the old `AiEv.aura_granted_rules`) equals the expansion's
    /// own added bases on a small fixture: a host with two Aura-Channel entries and an unlisted aura, a hero with
    /// a second unlisted aura. Every door base lands on the unit and on every hero. The header MATCHES the book
    /// (game_system aof with the daemons_of_war faction), so the grants branch is really exercised: "Furious
    /// Aura" resolves as the faction's own Aura-Channel entry, and "Ravage Aura" — whose `grants` ("Ravage(+1)")
    /// DIFFERS from the stripped name ("Ravage") — reads through the common fallback. Remove the grants branch
    /// and "Ravage(+1)" degrades to the strip: this test goes red.
    #[test]
    fn the_door_read_matches_the_expansion_on_a_small_fixture() {
        let tpl = AURA_HEADER
            .replace("\"game_system\":\"gf\"", "\"game_system\":\"aof\"")
            .replace("robot_legions", "daemons_of_war")
            .replace(
                "\"special_rules\":[]",
                "\"special_rules\":[\"Ravage Aura\",\"Furious Aura\",\"Stealth Aura\"]",
            )
            .replace("\"attached_hero_rules\":[]", "\"attached_hero_rules\":[[\"Evasive Aura\"]]");
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        let door = table_aura_granted_bases(&mut reg, p, 138);
        assert_eq!(
            door,
            vec!["Ravage(+1)".to_string(), "Furious".to_string(), "Stealth".to_string(), "Evasive".to_string()],
            "the Aura-Channel entries hand their `grants` verbatim, the unlisted auras strip ' Aura'"
        );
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
