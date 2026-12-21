//! GF: Firefight / AoF: Skirmish 3.6.1 army books: every "<X> Aura" reaches the bearer's unit and up to 2 friendly units
//! picked before the start of the game. Many Aura Channel rows were stored bearer-only (no picks). Their since-189 edition
//! (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`) adds the picking knobs. This generic test walks both maps, so a later PR
//! that only adds more such editions is data only.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

fn reg() -> Registries { Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))) }

fn bearer(system: &str, faction: &str, aura: &str) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = vec![aura.to_string(), "Hero".to_string()];
    p
}

/// Every Aura Channel "<X> Aura" row of the skirmish maps whose stored row picks nobody and whose since-189 edition
/// picks: (system, faction, aura, grants).
fn channel_picking_editions() -> Vec<(String, String, String, String)> {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut out = Vec::new();
    for system in ["gff", "aofs"] {
        let raw = std::fs::read_to_string(format!("{root}/assets/solo/rules_mechanics_{system}.json")).unwrap();
        let map: serde_json::Value = serde_json::from_str(&raw).unwrap();
        for (faction, rows) in map["factions"].as_object().unwrap() {
            for (name, row) in rows.as_object().unwrap() {
                let next = &row["next"];
                if !name.ends_with(" Aura") || row["primitive"] != "Aura Channel" || row["params"]["aura_expand"] == true
                    || next["since_epoch"] != E || next["primitive"] != "Aura Channel" || next["params"]["aura_expand"] != true {
                    continue;
                }
                out.push((system.into(), faction.clone(), name.clone(), next["params"]["grants"].as_str().unwrap_or("").to_string()));
            }
        }
    }
    out
}

/// From 189 each such row picks (the bearer's unit and 2 picked units: `max_picks` 3, lost when the bearer is killed),
/// its bearer's chain still gets the grant, and a picked unit's "<X> (aura)" is read as X through a row the map holds;
/// at 188 the row answers its stored edition and picks nobody. RED on main's maps: the named rows have no such edition.
#[test]
fn a_bearer_only_aura_channel_row_picks_two_units_from_189() {
    let rows = channel_picking_editions();
    for witness in [("gff", "alien_hives", "Furious Aura"), ("gff", "custodian_brothers", "Dash Aura"),
        ("gff", "goblin_reclaimers", "Quick Shot Aura")] {
        assert!(rows.iter().any(|r| (r.0.as_str(), r.1.as_str(), r.2.as_str()) == witness), "{witness:?} has a since-189 picking edition");
    }
    for (system, faction, aura, grants) in &rows {
        let p = bearer(system, faction, aura);
        let at = |e: u32| { let mut r = reg(); r.set_rules_epoch(e); r };
        assert!(crate::rules::picked_auras(&mut reg(), &p, E - 1).is_empty(), "{system} {faction} {aura}: nobody picked at 188");
        let old = at(E - 1).rules_for(system).lookup(faction, aura).map(|e| e.params.get("aura_expand").is_some());
        assert_eq!(old, Some(false), "{system} {faction} {aura}: 188 reads the stored edition");
        assert_eq!(crate::rules::picked_auras(&mut reg(), &p, E), vec![aura.clone()], "{system} {faction} {aura}: picks at 189");
        let mut r = at(E);
        let e = r.rules_for(system).lookup(faction, aura).cloned().unwrap();
        assert_eq!((e.param_i("max_picks", 0), e.param_b("lost_if_bearer_killed")), (3, true), "{system} {faction} {aura}");
        assert_eq!(crate::unit::aura_channel_hits(&mut r, &p).into_iter().find(|h| h.0 == *aura).map(|h| h.1), Some(grants.clone()),
            "{system} {faction} {aura}: the bearer's chain gets {grants}");
        let base = aura.strip_suffix(" Aura").unwrap();
        let read = crate::unit::picked_aura_read(&mut reg(), system, faction, &format!("{base} (aura)"), E);
        if grants == base {
            assert_eq!(read, None, "{system} {faction} {aura}: the pick reads its grant as it stands");
            assert!(at(E).rules_for(system).lookup(faction, base).is_some(), "{system} {faction} {aura}: a row reads {base}");
        } else {
            assert_eq!(read.as_deref(), Some(grants.as_str()), "{system} {faction} {aura}: the pick reads the rated grant");
        }
    }
}

/// Bearer-only Aura Channel rows that stay so after class A, by reason. Deploy-time grants (Ambush, Scout) wait for the
/// pre-deployment pick (`PENDING_EPOCH_AURA_PICKS_BEFORE_DEPLOYMENT`, 197); their picking edition removes them here.
const DEPLOY_TIME_BEARER_ONLY: [(&str, &str, &str); 34] = [
    ("gff", "badland_nomads", "Ambush Aura"),
    ("gff", "brute_coalitions", "Scout Aura"),
    ("gff", "change_disciples", "Scout Aura"),
    ("gff", "city_runners", "Ambush Aura"),
    ("gff", "havoc_brothers", "Scout Aura"),
    ("gff", "high_elf_fleets", "Scout Aura"),
    ("gff", "jackals", "Scout Aura"),
    ("gff", "lust_disciples", "Scout Aura"),
    ("gff", "plague_disciples", "Scout Aura"),
    ("gff", "psycho_cults", "Scout Aura"),
    ("gff", "ratmen_clans", "Ambush Aura"),
    ("gff", "robot_legions", "Ambush Aura"),
    ("gff", "saurian_starhost", "Scout Aura"),
    ("gff", "war_disciples", "Scout Aura"),
    ("gff", "wormhole_daemons_of_change", "Ambush Aura"),
    ("gff", "wormhole_daemons_of_lust", "Ambush Aura"),
    ("gff", "wormhole_daemons_of_plague", "Ambush Aura"),
    ("gff", "wormhole_daemons_of_war", "Ambush Aura"),
    ("aofs", "beastmen", "Ambush Aura"),
    ("aofs", "change_disciples", "Scout Aura"),
    ("aofs", "dark_elves", "Ambush Aura"),
    ("aofs", "ghostly_undead", "Scout Aura"),
    ("aofs", "havoc_warriors", "Scout Aura"),
    ("aofs", "lust_disciples", "Scout Aura"),
    ("aofs", "mummified_undead", "Scout Aura"),
    ("aofs", "outskirt_raiders", "Ambush Aura"),
    ("aofs", "plague_disciples", "Scout Aura"),
    ("aofs", "ratmen", "Ambush Aura"),
    ("aofs", "rift_daemons_of_change", "Ambush Aura"),
    ("aofs", "rift_daemons_of_lust", "Ambush Aura"),
    ("aofs", "rift_daemons_of_plague", "Ambush Aura"),
    ("aofs", "rift_daemons_of_war", "Ambush Aura"),
    ("aofs", "vampiric_undead", "Scout Aura"),
    ("aofs", "war_disciples", "Scout Aura"),
];

/// Rows the 3.6.1 army books no longer print (they stay for older lists; removing them is a separate decision).
const NOT_IN_THE_3_6_1_BOOKS: [(&str, &str, &str); 95] = [
    ("gff", "alien_hives", "Hive Bond Boost Aura"),
    ("gff", "blessed_sisters", "Devout Boost Aura"),
    ("gff", "blessed_sisters", "Point-Blank Piercing Aura"),
    ("gff", "change_disciples", "Changebound Boost Aura"),
    ("gff", "change_disciples", "Resistance Aura"),
    ("gff", "dao_union", "Counter-Attack Aura"),
    ("gff", "dao_union", "Targeting Visor Boost Aura"),
    ("gff", "elven_jesters", "Rapid Blink Boost Aura"),
    ("gff", "eternal_dynasty", "Clan Warrior Boost Aura"),
    ("gff", "eternal_dynasty", "Counter-Attack Aura"),
    ("gff", "eternal_dynasty", "Melee Evasion Aura"),
    ("gff", "goblin_reclaimers", "Mischievous Boost Aura"),
    ("gff", "havoc_brothers", "Havocbound Boost Aura"),
    ("gff", "havoc_brothers", "Resistance Aura"),
    ("gff", "high_elf_fleets", "Highborn Boost Aura"),
    ("gff", "high_elf_fleets", "Resistance Aura"),
    ("gff", "human_defense_force", "Hold the Line Boost Aura"),
    ("gff", "human_inquisition", "Resistance Aura"),
    ("gff", "infected_colonies", "Infected Boost Aura"),
    ("gff", "jackals", "Scrapper Boost Aura"),
    ("gff", "knight_brothers", "Unpredictable Fighter Aura"),
    ("gff", "knight_prime_brothers", "Unpredictable Fighter Aura"),
    ("gff", "lust_disciples", "Lustbound Boost Aura"),
    ("gff", "lust_disciples", "Resistance Aura"),
    ("gff", "machine_cults", "Machine-Fog Boost Aura"),
    ("gff", "mega_corps", "Cyber-Eyes Boost Aura"),
    ("gff", "orc_marauders", "Ferocious Boost Aura"),
    ("gff", "plague_disciples", "Plaguebound Boost Aura"),
    ("gff", "plague_disciples", "Resistance Aura"),
    ("gff", "psycho_cults", "Psychotic Boost Aura"),
    ("gff", "ratmen_clans", "Scurry Boost Aura"),
    ("gff", "rebel_guerrillas", "Guerrilla Boost Aura"),
    ("gff", "saurian_starhost", "Counter-Attack Aura"),
    ("gff", "security_forces", "Ballistic Vest Boost Aura"),
    ("gff", "shadow_leagues", "Shadow Operative Boost Aura"),
    ("gff", "shortling_federations", "Safety Gear Boost Aura"),
    ("gff", "soul_snatcher_cults", "Grounded Reinforcement Aura"),
    ("gff", "war_disciples", "Resistance Aura"),
    ("gff", "war_disciples", "Warbound Boost Aura"),
    ("gff", "wolf_brothers", "Counter-Attack Aura"),
    ("gff", "wolf_prime_brothers", "Counter-Attack Aura"),
    ("gff", "worker_unions", "Grounded Reinforcement Aura"),
    ("gff", "wormhole_daemons_of_change", "Changebound Boost Aura"),
    ("gff", "wormhole_daemons_of_change", "Resistance Aura"),
    ("gff", "wormhole_daemons_of_lust", "Counter-Attack Aura"),
    ("gff", "wormhole_daemons_of_lust", "Lustbound Boost Aura"),
    ("gff", "wormhole_daemons_of_plague", "Plaguebound Boost Aura"),
    ("gff", "wormhole_daemons_of_war", "Warbound Boost Aura"),
    ("aofs", "beastmen", "Bestial Boost Aura"),
    ("aofs", "change_disciples", "Changebound Boost Aura"),
    ("aofs", "chivalrous_kingdoms", "Vale Oath Boost Aura"),
    ("aofs", "crazed_zealots", "Crazed Boost Aura"),
    ("aofs", "deep_sea_elves", "Wave-Step Boost Aura"),
    ("aofs", "dragon_empire", "Royal Warrior Boost Aura"),
    ("aofs", "duchies_of_vinci", "Vinci Tech Boost Aura"),
    ("aofs", "dwarves", "Resistance Aura"),
    ("aofs", "eternal_wardens", "Warden Boost Aura"),
    ("aofs", "furious_tribes", "Savage Boost Aura"),
    ("aofs", "ghostly_undead", "Empyrean Spirit Boost Aura"),
    ("aofs", "goblins", "Mischievous Boost Aura"),
    ("aofs", "halflings", "Lucky Boost Aura"),
    ("aofs", "havoc_dwarves", "Havocbound Boost Aura"),
    ("aofs", "havoc_warriors", "Havocbound Boost Aura"),
    ("aofs", "hidden_syndicates", "Gloom-Mist Boost Aura"),
    ("aofs", "hidden_syndicates", "Versatile Attack Aura"),
    ("aofs", "high_elves", "Highborn Boost Aura"),
    ("aofs", "lust_disciples", "Lustbound Boost Aura"),
    ("aofs", "merchant_unions", "Grounded Reinforcement Aura"),
    ("aofs", "mummified_undead", "Resistance Aura"),
    ("aofs", "ogres", "Destroyer Boost Aura"),
    ("aofs", "orcs", "Ferocious Boost Aura"),
    ("aofs", "ossified_undead", "Ossified Boost Aura"),
    ("aofs", "outskirt_raiders", "Raider Boost Aura"),
    ("aofs", "plague_disciples", "Plaguebound Boost Aura"),
    ("aofs", "ratmen", "Counter-Attack Aura"),
    ("aofs", "ratmen", "Scurry Boost Aura"),
    ("aofs", "rift_daemons_of_change", "Changebound Boost Aura"),
    ("aofs", "rift_daemons_of_change", "Resistance Aura"),
    ("aofs", "rift_daemons_of_lust", "Counter-Attack Aura"),
    ("aofs", "rift_daemons_of_lust", "Lustbound Boost Aura"),
    ("aofs", "rift_daemons_of_plague", "Plaguebound Boost Aura"),
    ("aofs", "rift_daemons_of_war", "Warbound Boost Aura"),
    ("aofs", "saurians", "Counter-Attack Aura"),
    ("aofs", "shadow_stalkers", "Counter-Attack Aura"),
    ("aofs", "shadow_stalkers", "Shadowborn Boost Aura"),
    ("aofs", "shortling_alliances", "Tenacious Boost Aura"),
    ("aofs", "sky_city_dwarves", "Buccaneer Boost Aura"),
    ("aofs", "sky_city_dwarves", "Counter-Attack Aura"),
    ("aofs", "sky_city_dwarves", "Resistance Aura"),
    ("aofs", "trade_federations", "Counter-Attack Aura"),
    ("aofs", "trade_federations", "Exotic Gear Boost Aura"),
    ("aofs", "volcanic_dwarves", "Grounded Reinforcement Aura"),
    ("aofs", "war_disciples", "Warbound Boost Aura"),
    ("aofs", "wood_elves", "Grounded Protection Aura"),
    ("aofs", "wood_elves", "Wild Veil Boost Aura"),
];

/// Class A is complete: with every pending epoch on, the only Aura Channel "<X> Aura" rows that still reach the bearer's
/// unit alone are the two lists above. A new bearer-only row, or a class A row without its picking edition, fails here;
/// a later picking edition for a listed row fails too until the row leaves its list. RED on main before the last class A
/// rows: they are bearer-only and in neither list.
#[test]
fn no_bearer_only_aura_channel_row_is_left_outside_the_named_exceptions() {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut left: Vec<(String, String, String)> = Vec::new();
    for system in ["gff", "aofs"] {
        let raw = std::fs::read_to_string(format!("{root}/assets/solo/rules_mechanics_{system}.json")).unwrap();
        let map: serde_json::Value = serde_json::from_str(&raw).unwrap();
        for (faction, rows) in map["factions"].as_object().unwrap() {
            for name in rows.as_object().unwrap().keys().filter(|n| n.ends_with(" Aura")) {
                let p = bearer(system, faction, name);
                let mut r = reg();
                r.set_rules_epoch(u32::MAX);
                let channel = r.rules_for(system).lookup(faction, name).is_some_and(|e| e.primitive.as_deref() == Some("Aura Channel"));
                if channel && crate::rules::picked_auras(&mut reg(), &p, u32::MAX).is_empty() {
                    left.push((system.to_string(), faction.clone(), name.clone()));
                }
            }
        }
    }
    let mut named: Vec<(String, String, String)> = DEPLOY_TIME_BEARER_ONLY.iter().chain(NOT_IN_THE_3_6_1_BOOKS.iter())
        .map(|(s, f, a)| (s.to_string(), f.to_string(), a.to_string())).collect();
    left.sort();
    named.sort();
    let extra: Vec<_> = left.iter().filter(|r| !named.contains(r)).collect();
    let gone: Vec<_> = named.iter().filter(|r| !left.contains(r)).collect();
    assert!(extra.is_empty(), "bearer-only Aura Channel rows outside the named exceptions: {extra:?}");
    assert!(gone.is_empty(), "listed rows that pick now - drop them from their list: {gone:?}");
    assert_eq!(left.len(), 129, "34 deploy-time + 95 not in the 3.6.1 books");
}
