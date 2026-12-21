    use super::*;
    // Tests exercise "the current epoch" generically (bumped forward each
    // wave); production reads the FROZEN `EPOCH_3_TABLE_RULES` instead — see
    // acts.rs.
    use crate::acts::CURRENT_RULES_EPOCH;
    use crate::acts::read_act_header;
    use crate::acts::EPOCH_23_INERT_MARKS;
    use crate::rules::Registries;

    #[test]
    fn live_aura_rules_keep_native_and_only_expire_the_picked_mark_after_the_chain_falls() {
        let rules = ["Relentless".to_owned(), "Relentless (aura)".to_owned()];
        let read = |picked: &str, hero| crate::unit::live_aura_rules("near", &rules, &rules, [crate::unit::AuraSource {
            aura: "Relentless Aura".into(), picks: vec![picked.into()],
            members: vec![(false, vec!["Relentless Aura".into()]), (hero, vec!["Relentless Aura".into()]),
                (true, vec!["Relentless Aura Extra".into()])],
        }]);
        assert_eq!(read("near", true), (vec![], vec![0, 1]));
        assert_eq!(read("other", false), (vec![], vec![0, 1]));
        assert_eq!(read("near", false), (vec![rules[1].clone()], vec![0]));
    }

    /// The table's door reads the same answer as the core drop: from 194 a pick off the table when the chain falls keeps
    /// the grant (one line naming the rule), a deployed one does not; nothing is decided while a member carries the
    /// aura, nor ever below 194.
    #[test]
    fn fallen_aura_keeps_holds_the_reserve_pick_from_194_only() {
        let keep = crate::acts::PENDING_EPOCH_AURA_RESERVE_PICKS_KEEP;
        let source = |alive| crate::unit::AuraSource {
            aura: "Relentless Aura".into(), picks: vec!["ah".into(), "b".into()],
            members: vec![(alive, vec!["Relentless Aura".into()])],
        };
        let rows = [("ah".to_string(), "Ah".to_string(), false), ("b".to_string(), "B".to_string(), true)];
        assert_eq!(crate::unit::fallen_aura_keeps(keep, &source(false), &rows), Some((vec!["b".to_string()],
            vec!["B keeps Relentless - it was not on the table when the aura's bearer fell".to_string()])));
        assert_eq!(crate::unit::fallen_aura_keeps(keep, &source(true), &rows), None, "the bearer lives");
        assert_eq!(crate::unit::fallen_aura_keeps(keep - 1, &source(false), &rows), None, "193 records nothing");
    }

    #[test]
    fn split_entries_use_the_first_source_of_each_exact_raw_key() {
        let row = |names: &[&str], reach| (
            names.iter().map(|name| name.to_string()).collect::<Vec<_>>(),
            crate::rules::Entry { params: serde_json::json!({"place_in": reach}), ..Default::default() },
        );
        let first = "Split(Z [3])";
        let second = "Split(A [2])";
        let rows = crate::unit::split_entries([
            row(&["Split Extra", first, first], 6),
            row(&[first, second, "Split(A [1])"], 4),
        ]);
        assert_eq!(rows, [(0, first.to_string(), 6.0), (1, second.to_string(), 4.0),
            (1, "Split(A [1])".to_string(), 4.0)]);
    }

    #[test]
    fn printed_move_delta_consumes_a_cancelled_slow_and_leaves_aliases_for_the_registry() {
        let missing = crate::rules::RulesMap::default();
        assert_eq!(missing.printed_move_delta("Fast", true), Some([2, 4]));
        assert_eq!(missing.printed_move_delta("Slow", false), Some([-2, -4]));
        assert_eq!(missing.printed_move_delta("Slow", true), Some([0, 0]));
        assert_eq!(missing.printed_move_delta("Fast Aura", false), None);
        assert_eq!(missing.printed_move_delta("Slower", false), None);
        let mut reg = Registries::new(&repo_root());
        for system in crate::rules::SYSTEMS {
            let map = reg.rules_for(system);
            for name in ["Fast", "Slow"] {
                assert!(map.lookup("common", name).is_some());
                assert_eq!(map.printed_move_delta(name, false), missing.printed_move_delta(name, false));
            }
        }
    }

    /// The checkout this crate lives in — mirrors `rows.rs`'s own helper.
    fn repo_root() -> String {
        format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
    }

    // The carrier template: the unit's `special_rules` and
    // `attached_hero_rules` are swapped in by the helpers below (empty lists =
    // the no-aura arm). The default faction stays robot_legions for the pure
    // name read — no registry entry resolves for it (the aura entry is
    // primitive-null BY DESIGN; that is the STAMPED cap this wave lifts).
    // The wiring test swaps to human_defense_force, whose registry entry
    // resolves the granted base ("Targeting Visor Boost", Shot Modifier,
    // hit_bonus 1).
    const BOOST_AURA_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,
          "rules":[]}]}}}"#;

    /// The wave-3 expansion read at `epoch` over the carrier template: the
    /// EXPANDED profile (`expand_boost_aura`'s own output, so `build_for` can
    /// consume exactly what the read produced).
    fn boost_aura_profile(faction: &str, special: &str, heroes: &str, epoch: u32) -> Profile {
        let tpl = BOOST_AURA_HEADER
            .replace("robot_legions", faction)
            .replace(
                "\"special_rules\":[]",
                &format!("\"special_rules\":{special}"),
            )
            .replace(
                "\"attached_hero_rules\":[]",
                &format!("\"attached_hero_rules\":{heroes}"),
            );
        let header = read_act_header(&tpl).expect("header");
        let p = header.profiles.get("carrier").expect("carrier");
        expand_boost_aura(p, epoch).into_owned()
    }

    /// The wave-3 expansion read at `epoch`: the (special_rules,
    /// attached_hero_rules) pair after the read.
    fn boost_aura_expanded(
        special: &str,
        heroes: &str,
        epoch: u32,
    ) -> (Vec<String>, Vec<Vec<String>>) {
        let p = boost_aura_profile("robot_legions", special, heroes, epoch);
        (
            p.special_rules.clone(),
            p.attached_hero_rules.iter().map(|h| h.to_vec()).collect(),
        )
    }

    /// One aura name's truth table through the template: the base granted at
    /// epoch 6 (the entry core-read, the aura entry itself kept — additive,
    /// the loader's own shape), NOTHING at epoch 5 (`EPOCH_6_TABLE_RULES` is
    /// the frozen wave-3 gate — RED before the fix) and nothing without the
    /// aura. Epoch literals 6/5, NOT `CURRENT_RULES_EPOCH`: a wave-4 bump
    /// must not re-date what these assertions mean.
    macro_rules! boost_aura_test {
        ($test:ident, $aura:literal) => {
            #[test]
            fn $test() {
                let base = $aura.strip_suffix(" Aura").expect("aura name ends ' Aura'");
                let granted = |epoch: u32| {
                    let (special, _) =
                        boost_aura_expanded(&format!("[\"{}\"]", $aura), "[]", epoch);
                    special
                };
                assert!(
                    granted(6).iter().any(|r| r == base),
                    "epoch 6: the aura entry is core-read, grants '{}'",
                    base
                );
                assert!(
                    granted(6).iter().any(|r| r == $aura),
                    "the aura entry itself stays on the unit — additive, never removed"
                );
                assert!(
                    !granted(5).iter().any(|r| r == base),
                    "epoch 5: the gate is OFF (EPOCH_6_TABLE_RULES) — RED before the fix"
                );
                let (empty, _) = boost_aura_expanded("[]", "[]", 6);
                assert!(
                    empty.is_empty(),
                    "no aura entry, no grant — epoch 6 stays inert"
                );
            }
        };
    }

    boost_aura_test!(an_enhanced_hold_the_line_aura_grants_its_base_at_epoch_6, "Enhanced Hold the Line Aura");
    boost_aura_test!(an_enhanced_targeting_visor_aura_grants_its_base_at_epoch_6, "Enhanced Targeting Visor Aura");
    boost_aura_test!(an_enhanced_warden_aura_grants_its_base_at_epoch_6, "Enhanced Warden Aura");
    boost_aura_test!(an_enhanced_lucky_aura_grants_its_base_at_epoch_6, "Enhanced Lucky Aura");
    boost_aura_test!(an_enhanced_buccaneer_aura_grants_its_base_at_epoch_6, "Enhanced Buccaneer Aura");
    boost_aura_test!(an_enhanced_vale_oath_aura_grants_its_base_at_epoch_6, "Enhanced Vale Oath Aura");
    boost_aura_test!(an_enhanced_wave_step_aura_grants_its_base_at_epoch_6, "Enhanced Wave-Step Aura");
    boost_aura_test!(an_enhanced_royal_warrior_aura_grants_its_base_at_epoch_6, "Enhanced Royal Warrior Aura");
    boost_aura_test!(an_enhanced_bestial_aura_grants_its_base_at_epoch_6, "Enhanced Bestial Aura");
    boost_aura_test!(an_enhanced_vinci_tech_aura_grants_its_base_at_epoch_6, "Enhanced Vinci Tech Aura");
    boost_aura_test!(an_enhanced_ossified_aura_grants_its_base_at_epoch_6, "Enhanced Ossified Aura");
    boost_aura_test!(an_enhanced_shadowborn_aura_grants_its_base_at_epoch_6, "Enhanced Shadowborn Aura");
    boost_aura_test!(an_enhanced_destroyer_aura_grants_its_base_at_epoch_6, "Enhanced Destroyer Aura");
    boost_aura_test!(an_enhanced_empyrean_spirit_aura_grants_its_base_at_epoch_6, "Enhanced Empyrean Spirit Aura");
    boost_aura_test!(an_enhanced_wild_veil_aura_grants_its_base_at_epoch_6, "Enhanced Wild Veil Aura");

    /// Two units: `mark_carrier` prints "Unstoppable Mark" as a UNIT-level
    /// special rule and its Rifle carries no weapon rule at all; `real_unstop`
    /// prints nothing unit-level but its Cannon carries the real "Unstoppable"
    /// weapon rule. Neither unit fires a spell/mark GRANT (`sim::tray_vs_marks`
    /// / `Ctx::unstoppable_grant`) — this fixture is about the static profile
    /// flags `UnitStatic::build` stamps, not the live ledger #489 already
    /// covers in `sim.rs`.
    const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "mark_carrier":{"unit_id":"mark_carrier","name":"Mark Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":["Unstoppable Mark"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "real_unstop":{"unit_id":"real_unstop","name":"Real Unstoppable","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Cannon","range":24,"attacks":1,"count":1,"ap":0,"rules":["Unstoppable"]}]}}}"#;

    /// PROOF (1): a unit carrying only "Unstoppable Mark" has NO unstoppable
    /// on the tray path but keeps it on the EV path; a unit with a weapon's
    /// real "Unstoppable" rule has it on both. RED (revert `stamp_unit_
    /// strikers`'s `sp.unstoppable_ev = sp.unstoppable || u_unstop;` back to
    /// the pre-fix `sp.unstoppable |= u_unstop;`): this test fails, the tray
    /// assertion tripping on the now-true `unstoppable`.
    /// PROOF (1): a unit carrying only "Unstoppable Mark" has NO unstoppable
    /// on the tray path but keeps it on the EV path; a unit with a weapon's
    /// real "Unstoppable" rule has it on both. RED (revert `stamp_unit_
    /// strikers`'s `sp.unstoppable_ev = sp.unstoppable || u_unstop;` back to
    /// the pre-fix `sp.unstoppable |= u_unstop;`): this test fails, the tray
    /// assertion tripping on the now-true `unstoppable`.
    /// The family's registry stamp: each chaos Storm reads its OWN entry's
    /// params off the real gf registry, at epoch literals 6/5 — never
    /// `CURRENT_RULES_EPOCH` — so the assertions stay true after a bump.
    fn storm_spec(rule: &str, faction: &str, epoch: u32) -> Vec<StormSpec> {
        let p = Profile {
            cost: 0,
            unit_id: "carrier".into(),
            name: "carrier".into(),
            special_rules: vec![rule.into()],
            game_system: "gf".into(),
            faction_folder: faction.into(),
            ..storm_profile_template()
        };
        let mut reg = Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, epoch).storm
    }

    use crate::state::MoveBands;

    /// A minimal `Profile` (no `Default`) with everything the stamp reads.
    fn storm_profile_template() -> Profile {
        Profile {
            cost: 0,
            unit_id: String::new(),
            name: String::new(),
            quality: 0,
            defense: 0,
            tough: 0,
            wounds_max: vec![],
            model_count: 1,
            weapons: vec![],
            special_rules: vec![],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: String::new(),
            faction_folder: String::new(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        }
    }

    /// Bane family (rules-wave-bane) — end to end through the REAL registry,
    /// one test per ported name. Each carrier holds a ranged Rifle (24") and a
    /// melee Blade, so a scope suffix is observable per profile; each test
    /// reads the stamp at `rules_epoch: CURRENT_RULES_EPOCH` (the new reading)
    /// and `0` (the flat prefix reading every earlier corpus replayed). The
    /// DATA-ALIAS carriers need the REAL (system, faction) entry their books
    /// print: aof/beastmen (Bestial), aof/goblins (Mischievous), gf/jackals
    /// (Scrapper, Scrapper Boost).
    const BANE_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":["Bane in Melee"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},
          {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Ambush family (rules-wave2-ambush) — the rule-less carrier template:
    /// `ambush_family_of` swaps a rule into `special_rules` (empty = the
    /// no-rule arm) and the faction over so the REAL gf registry entry
    /// resolves — the same factions the mechanics map fields.
    const AMBUSH_FAMILY_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One name's family stamp at `epoch`: the `rule` swapped into the
    /// carrier's special_rules, the faction over so the real entry resolves.
    fn ambush_family_of(rule: &str, faction: &str, epoch: u32) -> AmbushFamily {
        let tpl = AMBUSH_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch).ambush_family
    }

    /// Piercing Tag family (wave 3) — one test per ported name, through the
    /// REAL gf registry (alien_hives / high_elf_fleets / custodian_brothers),
    /// the ambush template: the rule swapped into the carrier's
    /// special_rules, the faction over so the entry resolves. Epoch literals
    /// 6/5, NOT `CURRENT_RULES_EPOCH`: a wave-4 bump must not re-date what
    /// these assertions mean.
    fn piercing_tags_of(rule: &str, faction: &str, epoch: u32) -> Vec<PiercingTagEntry> {
        let tpl = AMBUSH_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch).piercing_tags
    }

    /// Battleborn family (rules-wave3-battleborn) — the rule-less carrier
    /// template: `battleborn_target_of` swaps the rule and the faction over
    /// so the REAL registry entry resolves — gf/titan_lords (Honor Code),
    /// aof/chivalrous_kingdoms (Vale Oath, Vale Oath Boost), aof/giant_tribes
    /// (Unmovable) — the same factions the mechanics maps field.
    const BATTLEBORN_FAMILY_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"titan_lords",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One name's family stamp at `epoch`: the LOWEST `recover_target` the
    /// carrier's Battleborn-primitive aliases carry.
    fn battleborn_target_of(rule: &str, system: &str, faction: &str, epoch: u32) -> u32 {
        let tpl = BATTLEBORN_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"titan_lords\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch).battleborn_recover_target
    }

    /// Aura Channel wave (rules-wave3-aura2) — the carrier template: the
    /// unit's `special_rules` and `attached_hero_rules` swapped by the test
    /// helpers below (empty lists = the no-aura arm). System/faction stay
    /// robot_legions: the expansion read is a pure name read off the carried
    /// entries, no registry entry resolves for it (the aura entry is
    /// primitive-null BY DESIGN — that is the STAMPED cap this wave lifts).
    const AURA_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,
          "rules":[]}]}}}"#;

    /// The wave-3 expansion read at `epoch` for one carrier shape: `special`
    /// and `heroes` are the JSON arrays swapped into the template.
    fn aura_expanded(special: &str, heroes: &str, epoch: u32) -> Profile {
        let tpl = AURA_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":{special}"))
            .replace("\"attached_hero_rules\":[]", &format!("\"attached_hero_rules\":{heroes}"));
        let header = read_act_header(&tpl).expect("header");
        let _reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        expand_aura_channel(p, epoch).into_owned()
    }

    /// One aura name's truth table through the template: the base granted at
    /// epoch 6 (the entry core-read, the aura entry itself kept — additive,
    /// the loader's own shape), NOTHING at epoch 5 (`EPOCH_6_TABLE_RULES` is
    /// the frozen wave-3 gate — RED before the fix) and nothing without the
    /// aura. Epoch literals 6/5, NOT `CURRENT_RULES_EPOCH`: a wave-4 bump
    /// must not re-date what these assertions mean.
    macro_rules! aura_channel_test {
        ($test:ident, $aura:literal) => {
            #[test]
            fn $test() {
                let base = $aura.strip_suffix(" Aura").expect("aura name ends ' Aura'");
                let granted = |epoch: u32| {
                    aura_expanded(&format!("[\"{}\"]", $aura), "[]", epoch).special_rules
                };
                assert!(
                    granted(6).iter().any(|r| r == base),
                    "epoch 6: the aura entry is core-read, grants '{}'",
                    base
                );
                assert!(
                    granted(6).iter().any(|r| r == $aura),
                    "the aura entry itself stays on the unit — additive, never removed"
                );
                assert!(
                    !granted(5).iter().any(|r| r == base),
                    "epoch 5: the gate is OFF (EPOCH_6_TABLE_RULES) — RED before the fix"
                );
                assert!(
                    aura_expanded("[]", "[]", 6).special_rules.is_empty(),
                    "no aura entry, no grant — epoch 6 stays inert"
                );
            }
        };
    }

    aura_channel_test!(a_melee_evasion_aura_grants_its_base_at_epoch_6, "Melee Evasion Aura");
    aura_channel_test!(a_fearless_aura_grants_its_base_at_epoch_6, "Fearless Aura");
    aura_channel_test!(a_bounding_aura_grants_its_base_at_epoch_6, "Bounding Aura");
    aura_channel_test!(a_strider_aura_grants_its_base_at_epoch_6, "Strider Aura");
    aura_channel_test!(a_rending_in_melee_aura_grants_its_base_at_epoch_6, "Rending in Melee Aura");
    aura_channel_test!(a_quick_shot_aura_grants_its_base_at_epoch_6, "Quick Shot Aura");
    aura_channel_test!(a_piercing_marksman_aura_grants_its_base_at_epoch_6, "Piercing Marksman Aura");
    aura_channel_test!(a_teleport_aura_grants_its_base_at_epoch_6, "Teleport Aura");
    aura_channel_test!(a_hit_and_run_fighter_aura_grants_its_base_at_epoch_6, "Hit & Run Fighter Aura");
    aura_channel_test!(an_indirect_when_shooting_aura_grants_its_base_at_epoch_6, "Indirect when Shooting Aura");
    aura_channel_test!(a_piercing_fighter_aura_grants_its_base_at_epoch_6, "Piercing Fighter Aura");
    aura_channel_test!(a_rapid_advance_aura_grants_its_base_at_epoch_6, "Rapid Advance Aura");
    aura_channel_test!(a_ranged_slayer_aura_grants_its_base_at_epoch_6, "Ranged Slayer Aura");
    aura_channel_test!(a_melee_slayer_aura_grants_its_base_at_epoch_6, "Melee Slayer Aura");
    aura_channel_test!(a_speed_feat_aura_grants_its_base_at_epoch_6, "Speed Feat Aura");
    aura_channel_test!(a_reanimation_aura_grants_its_base_at_epoch_6, "Reanimation Aura");
    aura_channel_test!(a_piercing_shooter_aura_grants_its_base_at_epoch_6, "Piercing Shooter Aura");
    aura_channel_test!(a_grounded_defense_aura_grants_its_base_at_epoch_6, "Grounded Defense Aura");
    aura_channel_test!(a_grounded_protection_aura_grants_its_base_at_epoch_6, "Grounded Protection Aura");
    aura_channel_test!(a_protected_aura_grants_its_base_at_epoch_6, "Protected Aura");

    /// Indirect family (rules-wave3-indirect) — the rule-less carrier
    /// template: the `rule` swapped into `special_rules` so the REAL gf
    /// common-block entry resolves (both ported names live there), one ranged
    /// Rifle (24") so the shooting-only facet is observable.
    const INDIRECT_FAMILY_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":2,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":6,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One name's family stamp: the `rule` swapped into the carrier's
    /// special_rules, built at `epoch` off the REAL registry.
    fn indirect_family_of(rule: &str, epoch: u32) -> UnitStatic {
        let tpl = INDIRECT_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// One rule's truth table through the template: the (shoot, melee) bane
    /// stamp at `epoch`, with `rule` swapped into the carrier's special_rules
    /// and (system, faction) set so the REAL registry entry resolves (the
    /// alias wave needs aof/beastmen, aof/goblins, gf/jackals).
    fn bane_stamp_of(rule: &str, system: &str, faction: &str, epoch: u32) -> (bool, bool) {
        let tpl = BANE_HEADER
            .replace("\"Bane in Melee\"", &format!("\"{rule}\""))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        let us = UnitStatic::build_for(&mut reg, p, epoch);
        (us.shoot[0].bane, us.melee[0].bane)
    }

    /// The same template as `bane_stamp_of`, but the WHOLE `UnitStatic` — the
    /// regen-bypass tests resolve the stamped profiles through the dice fold.
    fn bane_unit_of(rule: &str, system: &str, faction: &str, epoch: u32) -> UnitStatic {
        let tpl = BANE_HEADER
            .replace("\"Bane in Melee\"", &format!("\"{rule}\""))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// Block B6, end to end through the REAL registry: `saurian_starhost/gf`'s
    /// "Primal" (`Surge`, `extra_attack: true`, no melee_only/shooting_only)
    /// reaches BOTH ranged and melee profiles, and "Primal Boost" moves
    /// `surge_attack_low` to 5 on both; `alien_hives/gf`'s "Predator Fighter"
    /// (same primitive, `melee_only: true`) reaches ONLY the melee profile.
    const SURGE_ATTACK_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "primal_beast":{"unit_id":"primal_beast","name":"Primal Beast","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"saurian_starhosts",
        "special_rules":["Primal","Enhanced Primal"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
          {"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "predator_fighter_unit":{"unit_id":"predator_fighter_unit","name":"Predator","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Predator Fighter"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Spitter","range":18,"attacks":1,"count":1,"ap":0,"rules":[]},
          {"name":"Talons","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Block C4 — the death-half field, end to end through the REAL registry:
    /// the rating is the rule's own (`maxi(rating, 1)`), each literal is
    /// registry-gated (`unit_rule_active`). gf goblin_reclaimers fields
    /// Deathstrike, gf alien_hives fields Self-Destruct, robot_legions fields
    /// neither (a carrier there stays silent). RED (drop a literal from
    /// `death_hits_per_kill`): its carrier's count falls to 0.
    const DEATH_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "ds_goblin":{"unit_id":"ds_goblin","name":"DS Goblin","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"goblin_reclaimers",
        "special_rules":["Deathstrike(2)"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Slasha","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "sd_hive":{"unit_id":"sd_hive","name":"SD Hive","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Self-Destruct(3)"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "ds_bare":{"unit_id":"ds_bare","name":"DS Bare","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"goblin_reclaimers",
        "special_rules":["Deathstrike"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Slasha","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "ds_nomap":{"unit_id":"ds_nomap","name":"DS Nomap","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":["Deathstrike(2)"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Block C5 — Instinctive stamped end to end through the REAL registry:
    /// gf goblin_reclaimers and aof vampiric_undead field
    /// `Instinctive {force_closest_target: true, hit_bonus: 1}`; a carrier
    /// whose faction map fields nothing stays 0. RED (drop the literal from
    /// `instinctive_hit_bonus`): every carrier falls to 0.
    const INSTINCTIVE_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "inst_gf":{"unit_id":"inst_gf","name":"Inst GF","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"goblin_reclaimers",
        "special_rules":["Instinctive"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Slasha","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "inst_aof":{"unit_id":"inst_aof","name":"Inst AoF","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"vampiric_undead",
        "special_rules":["Instinctive"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "inst_nomap":{"unit_id":"inst_nomap","name":"Inst Nomap","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":["Instinctive"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Block B10 — Resistance end to end through the REAL registry
    /// (`alien_hives/gf` fields it with `ignore_target:6,
    /// ignore_target_spell:2, all_models:true`). `resist_whole` carries it
    /// alone (whole unit = the models); `resist_partial` carries it but its
    /// attached hero does NOT — `_solo_rule_on_all_models` (main.gd:4599)
    /// gates the whole family, so the partial unit gets NO regeneration from
    /// Resistance. RED (disable the Resistance leg in `regen_targets`):
    /// `resist_whole`'s assertions trip on regen_target 0 vs 6.
    const RESISTANCE_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "resist_whole":{"unit_id":"resist_whole","name":"Resist Whole","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Resistance"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "resist_partial":{"unit_id":"resist_partial","name":"Resist Partial","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Resistance"],"item_grants":[],
        "attached_hero_rules":[["Fearless"]],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    // ====================================== Regeneration family alias wave ====

    /// The Regeneration family's DATA-ALIAS wave, end to end through the REAL
    /// registry — one unit per ported name, in the faction whose mechanics
    /// map fields the entry (`_forge/names.md`'s twelve, all primitive
    /// "Regeneration"). RED (drop the `rule_on` gate in `regen_targets`): the
    /// epoch-0 asserts trip — the alias layer is new behaviour, so the
    /// pre-epoch corpora must keep reading 0/0. RED (drop the `all_models`
    /// gate): `plague_partial`'s asserts trip.
    const REGEN_FAMILY_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "angelic":{"unit_id":"angelic","name":"Angelic","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"kingdom_of_angels",
        "special_rules":["Angelic Blessing"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "angelic_boost":{"unit_id":"angelic_boost","name":"Angelic Boost","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"kingdom_of_angels",
        "special_rules":["Enhanced Angelic Blessing"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "cursed":{"unit_id":"cursed","name":"Cursed","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"vampiric_undead",
        "special_rules":["Cursed Undead"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "cursed_boost":{"unit_id":"cursed_boost","name":"Cursed Boost","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"vampiric_undead",
        "special_rules":["Enhanced Cursed Undead"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "plague":{"unit_id":"plague","name":"Plague","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"plague_disciples",
        "special_rules":["Plaguebound"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "plague_boost":{"unit_id":"plague_boost","name":"Plague Boost","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"plague_disciples",
        "special_rules":["Enhanced Plaguebound"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "plague_partial":{"unit_id":"plague_partial","name":"Plague Partial","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"plague_disciples",
        "special_rules":["Plaguebound"],"item_grants":[],
        "attached_hero_rules":[["Fearless"]],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "protected":{"unit_id":"protected","name":"Protected","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"duchies_of_vinci",
        "special_rules":["Protected"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "protection_feat":{"unit_id":"protection_feat","name":"Protection Feat","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"saurians",
        "special_rules":["Protection Feat"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "grounded":{"unit_id":"grounded","name":"Grounded","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"volcanic_dwarves",
        "special_rules":["Grounded Protection"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "knightborn":{"unit_id":"knightborn","name":"Knightborn","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"knight_brothers",
        "special_rules":["Knightborn"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "self_repair_boost":{"unit_id":"self_repair_boost","name":"Enhanced Self-Repair","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":["Enhanced Self-Repair"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "regen_buff":{"unit_id":"regen_buff","name":"Regeneration Buff","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"ossified_undead",
        "special_rules":["Regeneration Buff"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "bare_aof":{"unit_id":"bare_aof","name":"Bare Aof","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"kingdom_of_angels",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "bare_gf":{"unit_id":"bare_gf","name":"Bare Gf","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"knight_brothers",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// (regen_target, regen_target_spell) for one fixture unit at one epoch.
    fn regen_pair_at(header: &crate::acts::ActHeader, key: &str, epoch: u32) -> (i64, i64) {
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get(key).expect(key);
        let us = UnitStatic::build_for(&mut reg, p, epoch);
        (us.ctx.regen_target, us.ctx.regen_target_spell)
    }

    // ================================================ mutant-killing tests ====

    /// Three profiles for `growth_of`: one plain "Piercing Growth" carrier
    /// (alien_hives: per_round, max_markers 4, ap_per_two 1), one carrying
    /// the same rule TWICE in special_rules (the de-dup case), and one
    /// "Defensive Growth" carrier (human_inquisition) whose params carry NO
    /// ap/hit facet at all.
    const GROWTH_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "growth_carrier":{"unit_id":"growth_carrier","name":"Growth Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Piercing Growth"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "growth_dup":{"unit_id":"growth_dup","name":"Growth Dup","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Piercing Growth","Piercing Growth"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "growth_zero":{"unit_id":"growth_zero","name":"Growth Zero","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"human_inquisition",
        "special_rules":["Defensive Growth"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One "Regenerative Strength" carrier (alien_hives: on_ignore_wound,
    /// attacks_per_marker 1, scope one_melee_weapon) — the epoch-6 wave's
    /// registry read.
    const GROWTH_RS_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "rs_carrier":{"unit_id":"rs_carrier","name":"RS Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives",
        "special_rules":["Regenerative Strength"],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Block C (Versatile Reach) end to end through the REAL registry: the
    /// base rule's `charge_bonus_in` param (`battle_brothers/gf`, identical
    /// 2.0 on every occurrence) stamps `Some(2.0)`; a profile without either
    /// name stamps `None`. RED the moment the rule-NAME literal is misspelled
    /// (the field then falls to `None` on every arm).
    const VR_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "vr_carrier":{"unit_id":"vr_carrier","name":"VR Carrier","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"battle_brothers","special_rules":["Versatile Reach"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "vr_plain":{"unit_id":"vr_plain","name":"VR Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"battle_brothers","special_rules":["Fearless"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "vr_aura":{"unit_id":"vr_aura","name":"VR Aura","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"battle_brothers","special_rules":["Versatile Reach Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Rung C data port (AUDIT_armybook_flanks_2026-09-02.md §"NO REGISTRY
    /// ENTRY"): six names with no registry entry in any system, now aliased
    /// onto an existing primitive through the SAME faction folders the new
    /// `assets/solo/rules_mechanics_gf.json` entries live in. Each carrier
    /// sits next to a plain non-carrier in the identical faction, so the
    /// registry lookup (system, faction, name) is exercised for real, not
    /// synthesised.
    const RUNG_C_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "screened_unit":{"unit_id":"screened_unit","name":"Screened Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"change_disciples","special_rules":["Screened"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_change_disciple":{"unit_id":"plain_change_disciple","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"change_disciples","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "predator_unit":{"unit_id":"predator_unit","name":"Predator Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"saurian_starhosts","special_rules":["Predator"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_saurian_starhost":{"unit_id":"plain_saurian_starhost","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"saurian_starhosts","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "brutal_unit":{"unit_id":"brutal_unit","name":"Brutal Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":["Brutal"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_blessed_sisters":{"unit_id":"plain_blessed_sisters","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "precision_hunter_unit":{"unit_id":"precision_hunter_unit","name":"Precision Hunter Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dao_union","special_rules":["Precision Hunter"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_dao_union":{"unit_id":"plain_dao_union","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dao_union","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "nimble_unit":{"unit_id":"nimble_unit","name":"Nimble Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"elven_jesters","special_rules":["Nimble"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_elven_jesters":{"unit_id":"plain_elven_jesters","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"elven_jesters","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "courageous_unit":{"unit_id":"courageous_unit","name":"Courageous Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":["Courageous"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_alien_hives":{"unit_id":"plain_alien_hives","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Claws","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// The Fortified family's seven carriers — one per name — plus a plain gf
    /// sibling. The registry entries they resolve against are the SHIPPED ones
    /// (rules_mechanics_gf.json custodian_brothers / prime_brothers,
    /// rules_mechanics_aof.json eternal_wardens / ossified_undead); the header
    /// only stamps the carriers. Every weapon is AP(1) so the save target
    /// moves exactly one step when the family fires.
    const FORTIFIED_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "guardian_unit":{"unit_id":"guardian_unit","name":"Guardian Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"custodian_brothers","special_rules":["Guardian"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "guardian_boost_unit":{"unit_id":"guardian_boost_unit","name":"Enhanced Guardian Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"custodian_brothers","special_rules":["Enhanced Guardian"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "primeborn_unit":{"unit_id":"primeborn_unit","name":"Primeborn Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"prime_brothers","special_rules":["Primeborn"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "warden_unit":{"unit_id":"warden_unit","name":"Warden Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"eternal_wardens","special_rules":["Warden"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "warden_boost_unit":{"unit_id":"warden_boost_unit","name":"Enhanced Warden Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"eternal_wardens","special_rules":["Enhanced Warden"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "ossified_unit":{"unit_id":"ossified_unit","name":"Ossified Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"ossified_undead","special_rules":["Ossified"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "ossified_boost_unit":{"unit_id":"ossified_boost_unit","name":"Enhanced Ossified Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"ossified_undead","special_rules":["Enhanced Ossified"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]},
      "plain_unit":{"unit_id":"plain_unit","name":"Plain Bearer","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"custodian_brothers","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]},{"name":"CCW","range":0,"attacks":2,"count":1,"ap":1,"rules":["AP(1)"]}]}}}"#;

    /// Builds the named carrier at `epoch` — the per-name tests' own build.
    fn fortified_unit(key: &str, epoch: u32) -> UnitStatic {
        let header = read_act_header(FORTIFIED_HEADER).expect("FORTIFIED_HEADER parses");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get(key).unwrap_or_else(|| panic!("{key}"));
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// One AP(1) rifle volley (64 attacks) at the carrier, centre distance
    /// `dist_in` — returns (save target, alias/boost arm fired).
    fn fortified_volley(us: &UnitStatic, dist_in: f64) -> (i64, bool) {
        let mut tray = crate::dice::Tray::seeded(27);
        let out = crate::dice::resolve_shooting_with_tray(
            &us.shoot, &[0], &[64], &Ctx { quality: 4, ..us.ctx }, &us.ctx, dist_in, &mut tray,
        );
        (out.rolls[1].target, out.fortified_fired)
    }

    /// One AP(1) CCW strike phase (64 attacks) against the carrier — the
    /// Boost names' own leg: no distance exists here, the no-gate shape
    /// applies. Returns (save target, alias/boost arm fired).
    fn fortified_melee(us: &UnitStatic) -> (i64, bool) {
        let strikers = [crate::dice::Shooter {
            profiles: &us.melee, keep: &[0], attacks: &[64], att: &us.ctx, owner: "att",
        }];
        let mut tray = crate::dice::Tray::seeded(27);
        let out = crate::dice::resolve_melee_with_tray(
            &strikers, &us.ctx, "def", false, true, false, &mut tray,
        );
        (out.rolls[1].target, out.fortified_fired)
    }

    /// Lacerate+Counter wave — one melee-weapon carrier per Counter DATA
    /// alias next to a plain sibling. The stamp is the EPOCH-gated one
    /// (`UnitStatic::build`'s `rule_on` gate), so every test reads the rule at
    /// the current epoch, at epoch 0 (every recorded corpus) and without the
    /// rule — the three rows the port must never confuse.
    const COUNTER_ALIASES_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "counter_attack_unit":{"unit_id":"counter_attack_unit","name":"Counter-Attack Bearer","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":["Counter-Attack"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "counter_in_melee_unit":{"unit_id":"counter_in_melee_unit","name":"Counter in Melee Bearer","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":["Counter in Melee"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_unit":{"unit_id":"plain_unit","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// Surge family wave 2 (rules-wave2-surge2) — one test per ported name,
    /// end to end through the REAL registry (each name's own (system, faction)
    /// entry, the folder its book prints). The six names ride the plain
    /// auto-hit form: the generic alias walk (stamp's block 3, ungated) has
    /// stamped them since the coverage wave, and build_for's named arm (gated
    /// `EPOCH_5_TABLE_RULES`, frozen at 5 — the stamping-gap fix, NOT the
    /// naive 4) states the same facet BY NAME on top. Since the generic walk
    /// already covers these six names, the named arm is a redundant safety
    /// net for THEM specifically: the assertions below stay true at 4
    /// (Gen-2b's stamping-gap window) exactly as they did at 3, unlike
    /// Lacerate/Ambush/Utility Buff, whose gates are the ONLY path to their
    /// effect and so DO flip at the new boundary (see their own tests).
    /// Present at 5 (the named arm) and at 3/4 (the pre-wave generic walk,
    /// byte-exact — the wave must never re-date it), absent WITHOUT the rule
    /// (the RED leg; the effect predates the epoch mechanism, the Brutal
    /// Fighter precedent).
    const SURGE_WAVE2_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":["Brutal"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One rule's truth table through the template: the (shoot, melee) surge
    /// stamp at `epoch`, with `rule` swapped into the carrier's special_rules
    /// and (system, faction) set so the REAL registry entry resolves.
    fn surge_stamp_of(rule: &str, system: &str, faction: &str, epoch: u32) -> (bool, bool) {
        let tpl = SURGE_WAVE2_HEADER
            .replace("\"Brutal\"", &format!("\"{rule}\""))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"blessed_sisters\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        let us = UnitStatic::build_for(&mut reg, p, epoch);
        (us.shoot[0].surge, us.melee[0].surge)
    }

    /// The Surge family's plain-form gates through the REAL registry: Devout
    /// Boost stamps `surge_low`/`surge_over_in` onto every profile Devout gave
    /// `surge` (ai_ev.gd:250-260) and stops being reported unimplemented;
    /// Point-Blank stamps its `within_in` on BOTH facets (no `shooting_only`
    /// in the entry). RED: drop the stamp arms or the entries — the asserts
    /// fall back to the defaults.
    const SURGE_GATES_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "devout_boost_unit":{"unit_id":"devout_boost_unit","name":"Enhanced Devout Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":["Devout","Enhanced Devout"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "plain_blessed":{"unit_id":"plain_blessed","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "point_blank_unit":{"unit_id":"point_blank_unit","name":"Point Blank Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"blessed_sisters","special_rules":["Point-Blank Surge"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "brutal_fighter_unit":{"unit_id":"brutal_fighter_unit","name":"Brutal Fighter Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"human_inquisition","special_rules":["Brutal Fighter"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]},
      "plain_inquisition":{"unit_id":"plain_inquisition","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"human_inquisition","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Claws","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// The Quick/Fast move-band family's six carriers, one per real gf faction
    /// block (`assets/solo/rules_mechanics_gf.json`), each next to a plain
    /// sibling in the SAME faction so the (system, faction, name) lookup is
    /// real. Three rows per name: stamped with the rule at
    /// CURRENT_RULES_EPOCH, absent without the rule, absent at epoch 0 —
    /// the same reading the recorded (epoch 0/2) corpora replay with.
    const QUICKFAST_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "agile_unit":{"unit_id":"agile_unit","name":"Agile Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dark_elf_raiders","special_rules":["Agile"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_dark_elf_raiders":{"unit_id":"plain_dark_elf_raiders","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dark_elf_raiders","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "highborn_unit":{"unit_id":"highborn_unit","name":"Highborn Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"high_elf_fleets","special_rules":["Highborn"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_high_elf_fleets":{"unit_id":"plain_high_elf_fleets","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"high_elf_fleets","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "quick_unit":{"unit_id":"quick_unit","name":"Quick Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"goblin_reclaimers","special_rules":["Quick"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_goblin_reclaimers":{"unit_id":"plain_goblin_reclaimers","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"goblin_reclaimers","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "scurry_unit":{"unit_id":"scurry_unit","name":"Scurry Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"ratmen_clans","special_rules":["Scurry"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_ratmen_clans":{"unit_id":"plain_ratmen_clans","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"ratmen_clans","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "rapid_charge_unit":{"unit_id":"rapid_charge_unit","name":"Rapid Charge Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"daemons_of_war","special_rules":["Rapid Charge"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_wormhole_daemons_of_war":{"unit_id":"plain_wormhole_daemons_of_war","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"daemons_of_war","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "rapid_charge_aura_unit":{"unit_id":"rapid_charge_aura_unit","name":"Rapid Charge Aura Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":["Rapid Charge Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "rapid_charge_expanded_unit":{"unit_id":"rapid_charge_expanded_unit","name":"Rapid Charge Expanded","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":["Rapid Charge Aura","Rapid Charge"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_alien_hives_qf":{"unit_id":"plain_alien_hives_qf","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "highborn_boost_unit":{"unit_id":"highborn_boost_unit","name":"Enhanced Highborn Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"high_elf_fleets","special_rules":["Highborn","Enhanced Highborn"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "highborn_boost_bare_unit":{"unit_id":"highborn_boost_bare_unit","name":"Enhanced Highborn Bare","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"high_elf_fleets","special_rules":["Enhanced Highborn"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "scurry_boost_unit":{"unit_id":"scurry_boost_unit","name":"Enhanced Scurry Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"ratmen_clans","special_rules":["Scurry","Enhanced Scurry"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "swift_cancel_slow_unit":{"unit_id":"swift_cancel_slow_unit","name":"Swift Cancel Slow","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dwarf_guilds","special_rules":["Slow","Swift"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "slow_only_unit":{"unit_id":"slow_only_unit","name":"Slow Only","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dwarf_guilds","special_rules":["Slow"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "swift_aura_cancel_slow_unit":{"unit_id":"swift_aura_cancel_slow_unit","name":"Swift Aura Cancel Slow","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"dwarf_guilds","special_rules":["Slow","Swift Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

    fn quickfast_bands(name: &str, rules_epoch: u32) -> Option<Bands> {
        let header = read_act_header(QUICKFAST_HEADER).expect("header");
        let mut reg = Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, header.profiles.get(name).expect(name), rules_epoch).move_rule_mods
    }

    /// The Royal Legion family (wave 3, epoch 6) — one carrier per name, each
    /// next to a plain sibling in the SAME real faction block so the
    /// (system, faction, name) lookup is real. Reads the rule at the literal
    /// epoch 6 (present) and 5 (absent — the Gen-3 fleet's own stamping window
    /// must never gain wave 3), so the test keeps meaning what it says after
    /// the next epoch bump.
    const ROYAL_LEGION_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "rl_unit":{"unit_id":"rl_unit","name":"Royal Legion Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"mummified_undead","special_rules":["Royal Legion"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_mummified":{"unit_id":"plain_mummified","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"mummified_undead","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "rl_boost_unit":{"unit_id":"rl_boost_unit","name":"Enhanced Royal Legion Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"mummified_undead","special_rules":["Enhanced Royal Legion"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "rl_boost_aura_unit":{"unit_id":"rl_boost_aura_unit","name":"Enhanced Royal Legion Aura Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"mummified_undead","special_rules":["Enhanced Royal Legion Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "lustbound_unit":{"unit_id":"lustbound_unit","name":"Lustbound Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"lust_disciples","special_rules":["Lustbound"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "lustbound_boost_unit":{"unit_id":"lustbound_boost_unit","name":"Enhanced Lustbound Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"lust_disciples","special_rules":["Enhanced Lustbound"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "lustbound_combo_unit":{"unit_id":"lustbound_combo_unit","name":"Lustbound Combo Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"lust_disciples","special_rules":["Lustbound","Enhanced Lustbound"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "lustbound_boost_aura_unit":{"unit_id":"lustbound_boost_aura_unit","name":"Enhanced Lustbound Aura Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"lust_disciples","special_rules":["Enhanced Lustbound Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "plain_lust_disciples":{"unit_id":"plain_lust_disciples","name":"Plain","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"lust_disciples","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "isr_aura_unit":{"unit_id":"isr_aura_unit","name":"Increased Shooting Range Aura Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"aof","faction_folder":"havoc_dwarves","special_rules":["Increased Shooting Range Aura"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]},
      "isr_unit":{"unit_id":"isr_unit","name":"Increased Shooting Range Unit","quality":4,"defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"alien_hives","special_rules":["Increased Shooting Range"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

    fn royal_legion_halves(name: &str, rules_epoch: u32) -> (f64, f64) {
        let header = read_act_header(ROYAL_LEGION_HEADER).expect("header");
        let mut reg = Registries::new(&repo_root());
        let us = UnitStatic::build_for(
            &mut reg,
            header.profiles.get(name).expect(name),
            rules_epoch,
        );
        (us.royal_legion_range_in, us.royal_legion_charge_in)
    }

    /// DOOR-R: the board-less read (`royal_legion_range_in`, the recorder's and the tools' door) answers the range half
    /// the static build stamps, for every carrier of the family and its plain siblings, at epoch 5 and the current one.
    #[test]
    fn the_boardless_range_read_is_the_static_stamp() {
        let header = read_act_header(ROYAL_LEGION_HEADER).expect("header");
        for epoch in [5, crate::acts::CURRENT_RULES_EPOCH] {
            for p in &header.profiles.list {
                let mut reg = Registries::new(&repo_root());
                let name = &p.unit_id;
                assert_eq!(royal_legion_range_in(&mut reg, p, epoch), royal_legion_halves(name, epoch).0, "{name} at {epoch}");
            }
        }
        let mut reg = Registries::new(&repo_root());
        assert_eq!(royal_legion_range_in(&mut reg, header.profiles.get("rl_unit").expect("rl"), crate::acts::CURRENT_RULES_EPOCH), 4.0);
    }

    // ------------------------------------------------------------------
    // The "Unregistered Rules" wave (epoch 6) — one test per ported name,
    // through the REAL registry. Each carrier holds a ranged Rifle (24") and
    // a melee Blade, so the shooting/melee scoping is observable per profile.
    // Epoch literals 6/5, NOT `CURRENT_RULES_EPOCH`: a wave-4 bump must not
    // re-date what these assertions mean (the Ambush family's rule).
    const WAVE3_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":3,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]},
          {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// One name's wave-3 static at `epoch`: `rule` swapped into the carrier's
    /// special_rules, (system, faction) over so the REAL registry entry
    /// resolves — the same factions the mechanics maps field.
    fn wave3_static_of(rule: &str, system: &str, faction: &str, epoch: u32) -> UnitStatic {
        let tpl = WAVE3_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// PR-4: the board-less shooting flags read the book the way the statics do - Quick Shot only where the book
    /// defines it (the statics' `quick_shot_active`), the Versatile Reach range half at the entry's 4", nothing for a
    /// carrier whose book lacks the rule or a unit without it.
    #[test]
    fn the_boardless_shoot_flags_read_the_book() {
        let flags = |rule: &str, system: &str, faction: &str| {
            let tpl = WAVE3_HEADER
                .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
                .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
                .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
            let header = read_act_header(&tpl).expect("header");
            let mut reg = Registries::new(&repo_root());
            let p = header.profiles.get("carrier").expect("carrier");
            let f = shoot_flags(&mut reg, p, CURRENT_RULES_EPOCH);
            assert_eq!(f.quick_shot, UnitStatic::build_for(&mut reg, p, CURRENT_RULES_EPOCH).quick_shot_active, "{rule} {faction}");
            (f.quick_shot, f.versatile_reach_range_in)
        };
        assert_eq!(flags("Quick Shot", "aof", "wood_elves"), (true, 0.0));
        assert_eq!(flags("Quick Shot", "gf", "battle_brothers"), (false, 0.0));
        assert_eq!(flags("Versatile Reach", "gf", "battle_brothers"), (false, 4.0));
        assert_eq!(flags("Versatile Reach", "aof", "wood_elves"), (false, 0.0));
        assert_eq!(flags("", "gf", "robot_legions"), (false, 0.0));
    }

    // One name per test: the effect PRESENT at epoch 6, ABSENT at epoch 5 or
    // without the rule. Epoch LITERALS (never CURRENT_RULES_EPOCH) so the
    // assertions keep their meaning after the next epoch bump — the fold is
    // gated `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)`.

    /// One aura carrier's `UnitStatic` at `epoch`: the rule swapped into a
    /// gf unit of `faction`, the REAL registry resolving the entry's
    /// `grants` base and the base's own effect. Empty rule = the rule-less
    /// carrier leg.
    fn aura_static(rule: &str, faction: &str, epoch: u32) -> UnitStatic {
        let tpl = if rule.is_empty() {
            AMBUSH_FAMILY_HEADER.to_string()
        } else {
            AMBUSH_FAMILY_HEADER
                .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
                .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
                .replace(RIFLE_ONLY, RIFLE_AND_BLADE)
        };
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// The melee-array legs need a NON-EMPTY melee table — `all()` over an
    /// empty vec would assert nothing.
    const RIFLE_ONLY: &str = "\"weapons\":[{\"name\":\"Rifle\",\"range\":24,\"attacks\":1,\"count\":1,\"ap\":0,\"rules\":[]}]";
    const RIFLE_AND_BLADE: &str = "\"weapons\":[{\"name\":\"Rifle\",\"range\":24,\"attacks\":1,\"count\":1,\"ap\":0,\"rules\":[]},{\"name\":\"Blade\",\"range\":0,\"attacks\":1,\"count\":1,\"ap\":0,\"rules\":[]}]";

    /// The capture twin's `CaptureReads` at `epoch` — the shroud read lives
    /// there, not on `Ctx`.
    fn aura_capture(rule: &str, faction: &str, epoch: u32) -> CaptureReads {
        let tpl = AMBUSH_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{rule}\"]"))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
            .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
        let header = read_act_header(&tpl).expect("header");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        capture_reads_for_epoch(&mut reg, p, epoch)
    }

// Per-family test modules (wave-4 layout): one file per family, so two
// family PRs in the same wave never append to the same region. A new
// family adds ONE line to this ALPHABETICAL list plus its own file; the
// fixtures every family shares stay here, in the module root.
fn fearless_flags(heroes: Vec<Vec<String>>, rules_epoch: u32) -> (bool, bool) {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"fearless","name":"Fearless"}"#).unwrap();
    p.game_system = "gf".into();
    p.special_rules = vec!["Fearless".into()];
    p.attached_hero_rules = heroes;
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let ctx = ctx_for(&mut reg, &p, rules_epoch);
    let unit = UnitStatic::build_for(&mut reg, &p, rules_epoch);
    (ctx.fearless, unit.fearless)
}

#[test]
fn a_plain_joined_hero_disables_fearless_from_epoch_65() {
    assert_eq!(fearless_flags(vec![vec![]], crate::acts::EPOCH_65_MELEE_TRUTH), (false, false));
    assert_eq!(fearless_flags(vec![], crate::acts::EPOCH_65_MELEE_TRUTH), (true, true),
        "a lone Fearless hero keeps its recovery die");
}

#[test]
fn the_old_fearless_host_stamp_remains_below_epoch_65() {
    assert_eq!(fearless_flags(vec![vec![]], crate::acts::EPOCH_64_DEPLOY_LARGE_RESPOT), (true, true));
}

mod aura_channel;
mod aura_grants;
mod aura_picks_before_deployment;
mod aura_generic;
mod bane_bypass;
mod bloodthirsty_fighter;
mod boost_aura_tail;
mod boost_base_pins;
mod boostbases2;
mod charge_ev;
mod condap;
mod counter_facts;
mod special_rule_facts;
mod counter_models;
mod covfix_dice_96;
mod disintegrate_regen;
mod edition361_dead_rows;
mod edition361_piercing;
mod edition361_reroll;
mod edition361_shred;
mod edition361_spinoff;
mod edition361_stealth;
mod edition361_surge;
mod edition361_versatile;
mod edition361_visor;
mod edition361_warding;
mod reliable_when_shooting;
mod regiments_epoch_block;
mod spinoff_rows;
mod estimate_weapon_rules;
mod fortified_aura;
mod grounded_protection;
mod protection_feat_once;
mod mentioned2_auras;
mod mentioned2a_statics;
mod mentioned2_pins;
mod mentioned2d_pins;
mod ev_sum_stamp;
mod mentioned_pins;
mod playtest_rules;
mod profile_ev;
mod rending_shooting_aura;
mod aura_phase_scope_sweep;
mod renames;
mod rules_alias_gate;
mod spell_ev;
mod table_profiles;
mod takedown_strike;
mod tohit_shroud;
mod v36_ai;
mod v36_aig_g2;
mod v36_data;
mod v36_data_rows;
mod v36_dat_16b;
mod v36_ignore_by_name;
mod v36_dat_17b;
mod v36_melee;
mod v36_melee_rows;
mod morale_family_name;
mod v36_mor_05;
mod v36_mor_05b;
mod v36_mor_06;
mod v36_mor_07;
mod v36_mor_19;
mod v36_mor_19b;
mod v36_morale;
mod v36_ravage_rating;
mod v36_shoot;
mod v36_shoot_rows;
mod v36_ux;
mod v36_g4_c1;
mod v36_ux_18;
mod v36_w1;
mod v36_w1_4b_aura_live;
mod v36_w1_4b_defense;
mod v36_w1_4b_evasion;
mod v36_w1_4b_regen;
mod v36_w1_4b_stealth;
mod skirmish_aura_own_rest;
mod v36_w1_6b;
mod v36_w1_6c;
mod v36_w1_6d;
mod v36_w1_6e;
mod v36_w1_6f;
mod v36_w1_6g;
mod v36_w1_7;
mod v36_w1_trace_b;
mod weapon_has_exact;
mod ledger_say_names;
mod solid_cells;
mod skirmish_shot_mods;
mod skirmish_texts_112;
mod skirmish_aura_grants_114;
mod skirmish_aura_own_bane;
mod skirmish_aura_old_schema;
mod skirmish_aura_own_regeneration;
mod skirmish_aura_recipients;
mod skirmish_aura_missing_rows_189;
mod skirmish_aura_channel_picks_189;
mod skirmish_aura_class_h_189;
mod table_unit_facts;
mod table_estimate_ctx;
mod table_rule_on;
mod table_los_blockers;
mod cover_holder;
mod v361_unread_unit_rules;

    #[test]
    fn printed_rule_active_requires_a_carrier_even_without_a_book() {
        assert!(!printed_rule_active(false, || panic!("absent rule read the book")));
        assert!(printed_rule_active(true, || (true, false)));
        assert!(printed_rule_active(true, || (false, true)));
        assert!(!printed_rule_active(true, || (false, false)));
    }
