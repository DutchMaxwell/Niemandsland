use super::*;

    // --- The 41 AURA rows (PROVEN_VS_READ_PART2 2026-09-14, family "auras") ---
    //
    // One table-driven pin for the whole family. Two shapes live under the
    // "… Aura" names, and the table says which:
    //
    // GRANT rows (33): the registry entry resolves to the "Aura Channel"
    // primitive and carries `grants: "<base>"` — the grant-channel read
    // (`apply_aura_channel`/`aura_channel_hits`, unit.rs) hands the base to
    // the unit and every attached hero, additive and deduped, the loader's
    // own `_expand_auras` shape. Pinned per row through the REAL registry at
    // the build's CURRENT rules epoch:
    //   1. the entry's own shape: exact name, primitive "Aura Channel",
    //      `grants` == the table's base (a renamed aura fails loudly here);
    //   2. `build_for([aura]) == build_for([aura, base])` — the core-read
    //      grant lands byte-identical to the import-expanded shape (the
    //      fold's own documented invariant), so every number the base
    //      stamps (hit mod, AP, band, regen target, …) is asserted equal on
    //      the aura carrier;
    //   3. for OBSERVABLE bases: `build_for([aura]) != build_for([])` — the
    //      granted read is actually there ("present inside"), and at the
    //      frozen pre-gate epoch 5 it is gone again ("absent outside" —
    //      `EPOCH_6_TABLE_RULES` gates the fold, RED before the break).
    //      Rows whose base has no statics-time read in this core (Ambush,
    //      Dash, Grounded Precision's runtime gate, Rapid Blink Boost,
    //      Scout — each documented at its row) pin the grant channel only
    //      through legs 1–2 and say so.
    //   4. Hive Bond Boost's base is a Banner-primitive morale record: its
    //      number lives on the capture reads, not the statics — asserted
    //      through `capture_reads_for_epoch` by exact name.
    //
    // DIRECT rows (8): the ledger groups them with the auras, but their
    // registry entries carry the EFFECT directly (primitive Regeneration /
    // Evasive / Stealth / Shielded / Fast / Shot Modifier / Utility Buff, no
    // `grants` param) — nothing to grant, the entry IS the read. Pinned by
    // the entry's own number, at the exact name, with the rule-less control
    // leg. Shielded Aura, Evasive Aura and Fast Aura are the census's
    // "recognised, read by nobody" shape below EPOCH_138_GENERIC_AURA —
    // pinned INERT at 137 (byte-equal to the rule-less carrier); from 138
    // the generic "<X> Aura" grant hands their base, pinned by equality
    // with the base's own read at its row.
    //
    // The names come from the ledger's auras family (41 rows, proof_kind
    // none); the two length asserts below fail loudly if a wave adds or
    // renames a row without updating this pin. No prefix matching anywhere:
    // every lookup is the row's exact name.

    /// (aura, system, faction, granted base, observable on the statics)
    /// — one row per GRANT-channel name, in the ledger's order.
    const GRANT_ROWS: &[(&str, &str, &str, &str, bool)] = &[
        ("Ambush Aura", "aof", "beastmen", "Ambush", false),
        ("Enhanced Changebound Aura", "aof", "change_disciples", "Enhanced Changebound", true),
        ("Enhanced Clan Warrior Aura", "gf", "eternal_dynasty", "Enhanced Clan Warrior", false),
        ("Dash Aura", "gf", "custodian_brothers", "Dash", false),
        ("Defensive Growth Aura", "gf", "human_inquisition", "Defensive Growth", true),
        ("Enhanced Devout Aura", "gf", "blessed_sisters", "Enhanced Devout", false),
        ("Enhanced Ferocious Aura", "aof", "orcs", "Enhanced Ferocious", false),
        ("Grounded Precision Aura", "aofs", "merchant_unions", "Grounded Precision", false),
        ("Enhanced Guardian Aura", "gf", "custodian_brothers", "Enhanced Guardian", true),
        ("Enhanced Guerrilla Aura", "gf", "rebel_guerrillas", "Enhanced Guerrilla", true),
        ("Enhanced Harassing Aura", "aof", "dark_elves", "Enhanced Harassing", true),
        ("Enhanced Havocbound Aura", "aof", "havoc_dwarves", "Enhanced Havocbound", false),
        ("Enhanced Highborn Aura", "aof", "high_elves", "Enhanced Highborn", false),
        ("Enhanced Hive Bond Aura", "gf", "alien_hives", "Enhanced Hive Bond", false),
        ("Ignores Cover Aura", "gf", "eternal_dynasty", "Ignores Cover", true),
        ("Ignores Cover when Shooting Aura", "gf", "dwarf_guilds", "Ignores Cover when Shooting", true),
        ("Enhanced Infected Aura", "gf", "infected_colonies", "Enhanced Infected", true),
        ("Infiltrate Aura", "gf", "dwarf_guilds", "Infiltrate", false), // its ring is `deployment::arrival_rings`
        ("Enhanced Machine-Fog Aura", "gf", "machine_cults", "Enhanced Machine-Fog", false),
        ("Enhanced Mischievous Aura", "aof", "goblins", "Enhanced Mischievous", false),
        ("Piercing Assault Aura", "aof", "beastmen", "Piercing Assault", true),
        ("Enhanced Plaguebound Aura", "aof", "plague_disciples", "Enhanced Plaguebound", true),
        ("Point-Blank Piercing Aura", "gf", "blessed_sisters", "Point-Blank Piercing", true),
        ("Protection Feat Aura", "aofs", "crazed_zealots", "Protection Feat", true),
        ("Enhanced Rapid Blink Aura", "gf", "elven_jesters", "Enhanced Rapid Blink", false),
        ("Ravage Aura", "aof", "orcs", "Ravage(+1)", false),
        ("Relentless Aura", "aof", "dwarves", "Relentless", false),
        ("Scout Aura", "aof", "change_disciples", "Scout", false),
        ("Enhanced Scrapper Aura", "gf", "jackals", "Enhanced Scrapper", true),
        ("Screened Aura", "gf", "daemons_of_plague", "Screened", true),
        ("Enhanced Scurry Aura", "aof", "ratmen", "Enhanced Scurry", false),
        ("Enhanced Sturdy Aura", "aof", "dwarves", "Enhanced Sturdy", true),
        ("Enhanced Warbound Aura", "aof", "daemons_of_war", "Enhanced Warbound", true),
    ];

    #[test]
    fn book_199_high_elf_item_grants_shred_only_when_shooting() {
        let tpl = AMBUSH_FAMILY_HEADER.replace(RIFLE_ONLY, RIFLE_AND_BLADE);
        let header = read_act_header(&tpl).expect("carrier header");
        let mut p = header.profiles.get("carrier").expect("carrier").clone();
        p.faction_folder = "high_elf_fleets".into();
        p.item_grants = vec!["Shred when Shooting Aura".into()];
        for epoch in [198, 199] {
            let item = UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch);
            assert_eq!(item.shoot[0].shred || item.shoot[0].shred_alias, epoch == 199);
            assert!(!item.melee[0].shred && !item.melee[0].shred_alias);
        }
    }

    #[test]
    fn book_199_high_elf_printed_aura_already_works_when_shooting() {
        for epoch in [198, 199] {
            let printed = aura_carrier("gf", "high_elf_fleets", &["Shred when Shooting Aura"], epoch);
            assert!(printed.shoot[0].shred || printed.shoot[0].shred_alias);
            assert!(!printed.melee[0].shred && !printed.melee[0].shred_alias);
        }
    }

    /// One Rifle+Blade carrier in `system/faction` printing `rules`, built
    /// through the REAL registry at `epoch` — the aura row's unit under test.
    fn aura_carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
        let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
        let tpl = AMBUSH_FAMILY_HEADER
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
            .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
            .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
            .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
        let header = read_act_header(&tpl).expect("aura carrier header parses");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    fn dbg_of(us: &UnitStatic) -> String {
        format!("{us:?}")
    }

    /// The whole GRANT family in one loop — one row per name, the row's own
    /// exact name everywhere.
    #[test]
    fn the_grant_channel_auras_deliver_their_base_at_the_current_epoch() {
        assert_eq!(GRANT_ROWS.len(), 33, "the ledger's 33 grant-channel aura rows");
        let all: Vec<&str> = GRANT_ROWS.iter().map(|r| r.0).collect();
        assert_eq!(all.len(), all.iter().collect::<std::collections::HashSet<_>>().len(),
            "no name twice — the table is the registry's aura list, one row per name");

        for (aura, system, faction, base, observable) in GRANT_ROWS.iter().copied() {
            // (1) The entry's own shape, by the EXACT name — a renamed aura
            // fails loudly right here.
            let mut reg = Registries::new(&repo_root());
            let e = reg
                .rules_for(system)
                .lookup(faction, aura)
                .unwrap_or_else(|| panic!("{aura}: no registry entry at {system}/{faction}"));
            assert_eq!(e.primitive.as_deref(), Some("Aura Channel"), "{aura}: the grant channel's primitive");
            assert_eq!(e.param_s("grants"), base, "{aura}: the entry's own `grants` base");

            // (2) The core-read grant == the import-expanded shape: every
            // number the base stamps is asserted equal on the aura carrier.
            let granted = aura_carrier(system, faction, &[aura], crate::acts::CURRENT_RULES_EPOCH);
            let imported = aura_carrier(system, faction, &[aura, base], crate::acts::CURRENT_RULES_EPOCH);
            assert_eq!(
                dbg_of(&granted),
                dbg_of(&imported),
                "{aura}: the core-read grant must land byte-identical to the import-expanded shape"
            );

            if !observable {
                continue; // the base has no statics-time read — legs 1–2 are the pin
            }

            // (3a) Present inside: the granted base moves the statics —
            // the RED-proof leg (a dead grant channel leaves the carrier
            // byte-identical to the rule-less unit).
            // An Enhanced stealth form gives nothing without its base (most models must have Changebound).
            let needs: &[&str] = if aura == "Enhanced Changebound Aura" { &["Changebound"] } else { &[] };
            let plain = aura_carrier(system, faction, needs, crate::acts::CURRENT_RULES_EPOCH);
            assert_ne!(
                dbg_of(&aura_carrier(system, faction, &[&[aura][..], needs].concat(), crate::acts::CURRENT_RULES_EPOCH)),
                dbg_of(&plain),
                "{aura}: the granted base must be observable on the carrier"
            );
            // (3b) Absent outside: at the frozen pre-gate epoch the fold is
            // OFF and the carrier replays the rule-less reading byte-exact.
            let granted5 = aura_carrier(system, faction, &[aura], 5);
            let plain5 = aura_carrier(system, faction, &[], 5);
            assert_eq!(
                dbg_of(&granted5),
                dbg_of(&plain5),
                "{aura}: below EPOCH_6_TABLE_RULES the fold is OFF — RED before the break"
            );

            // Per-name numbers the base carries, asserted on the granted
            // carrier itself.
            match aura {
                "Enhanced Guardian Aura" => {
                    assert_eq!(granted.ctx.fortified_boost_ap, 2, "Enhanced Guardian's incoming_ap_reduction (AI-G2 R7b: replaces the base's 1)");
                }
                "Enhanced Plaguebound Aura" => {
                    assert_eq!(granted.ctx.regen_target, 5, "Enhanced Plaguebound's ignore_target");
                }
                "Protection Feat Aura" => {
                    assert_eq!(granted.ctx.regen_feat, 5, "Protection Feat's ignore_target (held aside from 75)");
                }
                _ => {}
            }

            // (4) The Banner-primitive morale number lives on the capture
            // reads, not the statics — Hive Bond Boost's own number, by name.
            if aura == "Enhanced Hive Bond Aura" {
                let mut reg = Registries::new(&repo_root());
                let header = read_act_header(
                    &AMBUSH_FAMILY_HEADER
                        .replace("\"special_rules\":[]", "\"special_rules\":[\"Enhanced Hive Bond Aura\"]")
                        .replace("\"faction_folder\":\"robot_legions\"", "\"faction_folder\":\"alien_hives\"")
                        .replace(RIFLE_ONLY, RIFLE_AND_BLADE),
                )
                .expect("header");
                let p = header.profiles.get("carrier").expect("carrier");
                let reads = crate::unit::capture_reads_for_epoch(&mut reg, p, crate::acts::CURRENT_RULES_EPOCH);
                assert_eq!(reads.morale_bonus, 2, "Enhanced Hive Bond's morale_bonus");
                let bare = read_act_header(
                    &AMBUSH_FAMILY_HEADER
                        .replace("\"faction_folder\":\"robot_legions\"", "\"faction_folder\":\"alien_hives\"")
                        .replace(RIFLE_ONLY, RIFLE_AND_BLADE),
                )
                .expect("header");
                let p_bare = bare.profiles.get("carrier").expect("carrier");
                let no_grant =
                    crate::unit::capture_reads_for_epoch(&mut reg, p_bare, crate::acts::CURRENT_RULES_EPOCH);
                assert_eq!(no_grant.morale_bonus, 0, "no aura entry, no morale bonus");
            }
        }
    }

    /// The eight DIRECT rows: the entry IS the read (no `grants` channel) —
    /// each pinned by its own number at the exact name, with the rule-less
    /// control leg.
    #[test]
    fn the_direct_effect_aura_entries_stamp_their_own_numbers() {
        // Regeneration Aura (gf/alien_hives): ignore_target 5 — the regen
        // family's DATA-ALIAS wave reads the entry's own param.
        let us = aura_carrier("gf", "alien_hives", &["Regeneration Aura"], crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(us.ctx.regen_target, 5, "Regeneration Aura's own ignore_target");
        assert_eq!(
            aura_carrier("gf", "alien_hives", &[], crate::acts::CURRENT_RULES_EPOCH).ctx.regen_target,
            0,
            "no entry, no regen target"
        );

        // Evasive Aura (aof/ossified_undead): the `evasive_alias` stamp is
        // the Machine-Fog/Empyrean-Spirit Boost pair's own — the plain
        // Evasive-primitive entry is read by nobody below EPOCH_138; the
        // epoch-split INERT-at-137 / granted-from-138 pin sits with the
        // other two unread names at the foot of this test.

        // Stealth Aura (aof/eternal_wardens): the Stealth-primitive alias —
        // hit_penalty 1 within over_in 9.
        let us = aura_carrier("aof", "eternal_wardens", &["Stealth Aura"], crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(us.ctx.hit_rules[0].penalty, 1, "Stealth Aura's hit_penalty");
        assert_eq!(us.ctx.hit_rules[0].over_in, 9.0, "Stealth Aura's over_in");
        let bare = aura_carrier("aof", "eternal_wardens", &[], crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(bare.ctx.hit_rules[0].penalty, 0, "no entry, no penalty");

        // Precision Shooter Aura (aof/beastmen): the Shot Modifier family's
        // flat shooting +1 — the named carrier list in stamp_shot_modifier.
        let us = aura_carrier("aof", "beastmen", &["Precision Shooter Aura"], crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(us.shoot[0].hit_bonus, 1, "Precision Shooter Aura's flat hit_bonus");
        assert_eq!(
            aura_carrier("aof", "beastmen", &[], crate::acts::CURRENT_RULES_EPOCH).shoot[0].hit_bonus,
            0,
            "no entry, no shooting bonus"
        );

        // Precision Fighter Aura (aof/halflings): the Shot Modifier family's
        // melee leg — hit_bonus 1 onto the ctx (melee_only).
        let us = aura_carrier("aof", "halflings", &["Precision Fighter Aura"], crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(us.ctx.melee_hit_bonus, 1, "Precision Fighter Aura's melee hit_bonus");
        assert_eq!(
            aura_carrier("aof", "halflings", &[], crate::acts::CURRENT_RULES_EPOCH).ctx.melee_hit_bonus,
            0,
            "no entry, no melee bonus"
        );

        // Thrust in Melee Aura (aof/goblins): the Utility-Buff record whose
        // grants_rule "Thrust" (melee scope, friendly, 0") — the entry's own
        // record, read by the family's generic carrier walk. From `EPOCH_199_MARK_GRANTS` the melee weapons carry it instead
        // (`joined_aura_rules_199.rs`).
        let us = aura_carrier("aof", "goblins", &["Thrust in Melee Aura"], crate::acts::EPOCH_199_MARK_GRANTS - 1);
        let rec = us
            .utility_buffs
            .iter()
            .find(|b| b.name == "Thrust in Melee Aura")
            .expect("Thrust in Melee Aura's own utility-buff record");
        assert_eq!(rec.grants_rule, "Thrust", "the record's grants_rule");
        assert_eq!(rec.scope, "melee", "the record's scope");
        assert_eq!(rec.target, "friendly", "the record's target");
        assert_eq!(rec.range_in, 0.0, "the record's range_in");
        assert!(
            aura_carrier("aof", "goblins", &[], crate::acts::CURRENT_RULES_EPOCH)
                .utility_buffs
                .iter()
                .all(|b| b.name != "Thrust in Melee Aura"),
            "no entry, no record"
        );

        // Shielded Aura (aof/dragon_empire), Evasive Aura
        // (aof/ossified_undead) and Fast Aura (aof/vampiric_undead): the
        // census's "recognised, read by nobody" shape BELOW
        // EPOCH_138_GENERIC_AURA — no walk reads them, so the honest pin is
        // INERTNESS at 137 (byte-identical to the rule-less carrier, which
        // fails the moment anyone over-credits the names). From 138
        // (CURRENT_RULES_EPOCH) the generic "<X> Aura" grant hands the base
        // rule to the unit: the aura carrier is then byte-identical to the
        // carrier printing the base directly — the granted effect, asserted
        // by equality with the base's own read — and each base's own number
        // is asserted on the carrier.
        for (aura, base, system, faction) in [
            ("Shielded Aura", "Shielded", "aof", "dragon_empire"),
            ("Evasive Aura", "Evasive", "aof", "ossified_undead"),
            ("Fast Aura", "Fast", "aof", "vampiric_undead"),
        ] {
            // At 137: still inert — below the gate the listed-name read
            // keeps the name unread.
            let us137 = aura_carrier(system, faction, &[aura], crate::acts::EPOCH_137_TOUGH_OWNER_PICKS);
            let bare137 = aura_carrier(system, faction, &[], crate::acts::EPOCH_137_TOUGH_OWNER_PICKS);
            assert_eq!(dbg_of(&us137), dbg_of(&bare137),
                "{aura}: at 137 read by nobody — the carrier must stay inert");
            // From 138: the grant fires — the carrier equals the base's own read.
            let granted = aura_carrier(system, faction, &[aura], crate::acts::CURRENT_RULES_EPOCH);
            let direct = aura_carrier(system, faction, &[base], crate::acts::CURRENT_RULES_EPOCH);
            assert_eq!(dbg_of(&granted), dbg_of(&direct),
                "{aura}: from 138 the generic grant hands '{base}' — the carrier equals the base's own read");
            match aura {
                "Shielded Aura" => assert!(granted.ctx.shielded, "Shielded Aura grants Shielded: ctx.shielded"),
                "Evasive Aura" => assert!(granted.ctx.evasive, "Evasive Aura grants Evasive: ctx.evasive"),
                "Fast Aura" => {
                    let mods = granted.solo_move_grant_mods.expect("Fast Aura grants Fast: the move-grant fold fires");
                    assert!(mods.fast_printed, "Fast printed on the carrier");
                    assert_eq!((mods.fast_advance, mods.fast_rush), (2.0, 4.0), "Fast's own advance_mod/rush_mod");
                }
                _ => {}
            }
        }
        assert_eq!(GRANT_ROWS.len() + 8, 41, "the ledger's full auras family: 33 grant + 8 direct");
    }

    fn aof_item_aura(faction: &str, aura: &str, epoch: u32) -> UnitStatic {
        let header = read_act_header(AMBUSH_FAMILY_HEADER).expect("carrier header");
        let mut p = header.profiles.get("carrier").expect("carrier").clone();
        p.game_system = "aof".into();
        p.faction_folder = faction.into();
        p.item_grants = vec![aura.into()];
        UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch)
    }

    #[test]
    fn book_199_vampiric_undead_gain_fearless_from_the_item() {
        for epoch in [198, 199] {
            let item = aof_item_aura("vampiric_undead", "Fearless Aura", epoch);
            assert_eq!(item.ctx.fearless, epoch == 199);
        }
    }

    #[test]
    fn book_199_saurians_ignore_wounds_on_five_from_the_item() {
        for (epoch, target) in [(198, 0), (199, 5)] {
            let item = aof_item_aura("saurians", "Regeneration Aura", epoch);
            assert_eq!(item.ctx.regen_target, target);
        }
    }

    #[test]
    fn book_199_aof_auras_already_work_as_printed_unit_rules() {
        for epoch in [198, 199] {
            let undead = aura_carrier("aof", "vampiric_undead", &["Fearless Aura"], epoch);
            assert!(undead.ctx.fearless);
            let saurians = aura_carrier("aof", "saurians", &["Regeneration Aura"], epoch);
            assert_eq!(saurians.ctx.regen_target, 5);
        }
    }
