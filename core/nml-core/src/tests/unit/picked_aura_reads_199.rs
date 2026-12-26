//! GF: Firefight / AoF: Skirmish 3.6.1 army books, Bravery Aura and Courage Aura: the bearer's unit and up to two friendly
//! units picked before the game have the rule; so with Increased Shooting Range Aura and Rapid Charge Aura. The static build
//! reads a picked grant ("<X> (aura)") from 189. The reads outside it (the table's `captured_morale`, self-play's
//! `capture_reads_for_epoch`, `royal_legion_range_in`, the move bands' `move_rule_read`) follow from 199
//! (`EPOCH_199_MARK_GRANTS`). Below it every recorded game keeps its own reading.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;

fn reg(epoch: u32) -> Registries {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    reg
}

fn unit(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p
}

/// The morale bonus at `epoch`: (the table's, self-play's).
fn bonus(p: &Profile, epoch: u32) -> (i64, i64) {
    (captured_morale(&mut reg(epoch), &TableMember { p: p.clone(), alive: 3 }, &[], epoch).0,
        capture_reads_for_epoch(&mut reg(epoch), p, epoch).morale_bonus)
}

/// (system, faction, aura) of every picking aura of `primitive` whose book has no row for the bare rule.
fn rows(primitive: &str) -> Vec<(String, String, String)> {
    let mut out = Vec::new();
    for system in ["gff", "aofs"] {
        let path = format!("{}/../../assets/solo/rules_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let maps: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for (faction, map) in maps["factions"].as_object().unwrap() {
            for (aura, row) in map.as_object().unwrap() {
                let bare = aura.strip_suffix(" Aura").map(|b| !map[b].is_null() || !maps["common"][b].is_null());
                if row["primitive"] == primitive && row["params"]["max_picks"].as_i64() > Some(1) && bare == Some(false) {
                    out.push((system.to_string(), faction.clone(), aura.clone()));
                }
            }
        }
    }
    out
}

#[test]
fn a_unit_picked_for_a_morale_aura_tests_with_its_bonus_from_199() {
    let rows = rows("Banner");
    assert_eq!(rows.len(), 37, "Bravery Aura and Courage Aura rows: {rows:?}");
    for (system, faction, aura) in &rows {
        let grant = format!("{} (aura)", aura.strip_suffix(" Aura").unwrap());
        let (bearer, picked) = (unit(system, faction, &[aura]), unit(system, faction, &[&grant]));
        assert_eq!(bonus(&bearer, E - 1), (1, 1), "{system} {faction} {aura}: the bearer at 198");
        assert_eq!(bonus(&picked, E - 1), (0, 0), "{system} {faction} {aura}: a recorded game at 198 replays");
        for e in [E, u32::MAX] {
            for (who, p) in [("bearer", &bearer), ("picked", &picked)] {
                assert_eq!(bonus(p, e), (1, 1), "{system} {faction} {aura}: the {who} at {e}");
            }
        }
    }
}

/// The same rule never counts twice, whoever hands it on; beside a Banner a picked grant adds up as the bearer's aura does.
#[test]
fn a_picked_morale_aura_stacks_as_the_bearers_own() {
    for (aura, grant) in [("Bravery Aura", "Bravery (aura)"), ("Courage Aura", "Courage (aura)")] {
        let read = |rules: &[&str]| bonus(&unit("gff", "battle_brothers", rules), E);
        assert_eq!(read(&[grant, grant]), (1, 1), "{grant} from two bearers");
        assert_eq!(read(&[aura, grant]), (1, 1), "{aura} of its own and picked for another");
        assert_eq!(read(&["Banner", grant]), read(&["Banner", aura]), "{grant} beside a Banner");
    }
}

/// Increased Shooting Range Aura and Rapid Charge Aura: the range without a board, and the name the move bands look up.
#[test]
fn a_unit_picked_for_a_range_or_charge_aura_is_read_as_the_bearer_from_199() {
    let rows = rows("Royal Legion");
    assert_eq!(rows.len(), 18, "9 Increased Shooting Range Aura and 9 Rapid Charge Aura rows: {rows:?}");
    for (system, faction, aura) in &rows {
        let grant = format!("{} (aura)", aura.strip_suffix(" Aura").unwrap());
        let range = |rule: &str, e: u32| royal_legion_range_in(&mut reg(e), &unit(system, faction, &[rule]), e);
        let want = if aura == "Increased Shooting Range Aura" { 6.0 } else { 0.0 };
        assert_eq!((range(aura, E), range(&grant, E), range(&grant, E - 1)), (want, want, 0.0), "{system} {faction} {aura}");
        let read = |rule: &str, e: u32| move_rule_read(&mut reg(e), system, faction, rule, e);
        assert_eq!((read(&grant, E), read(&grant, E - 1), read("Fast", E)), (aura.clone(), grant.clone(), "Fast".into()));
    }
}

/// One registry serves a game at 199 after a replay at 198 and back: nothing of the older reading stays behind.
#[test]
fn a_registry_that_served_an_older_game_reads_the_grant_again() {
    let mut reg = reg(E);
    let picked = TableMember { p: unit("gff", "battle_brothers", &["Tough(3)", "Bravery (aura)"]), alive: 1 };
    let mut read = |e: u32| (captured_morale(&mut reg, &picked, &[], e).0, move_rule_read(&mut reg, "gff", "alien_hives", "Rapid Charge (aura)", e));
    let (new, old) = ((1, "Rapid Charge Aura".to_string()), (0, "Rapid Charge (aura)".to_string()));
    assert_eq!([read(E), read(E - 1), read(E), read(E - 1)], [new.clone(), old.clone(), new, old]);
}
