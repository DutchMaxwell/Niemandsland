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
