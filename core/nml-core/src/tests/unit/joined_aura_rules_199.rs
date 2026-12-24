//! GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit. In a book that knows the rule under the
//! aura's name only, the other members of a joined unit read the bare name the import gave them under it
//! (`joined_auras::joined_aura_rules`), from 199 (`EPOCH_199_MARK_GRANTS`) and while a bearer lives.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;
use crate::joined_auras::joined_aura_rules;

fn reg(epoch: u32) -> Registries {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    reg
}

fn names(rules: &[&str]) -> Vec<String> {
    rules.iter().map(|r| r.to_string()).collect()
}

/// What a plain unit reads the bare name of `aura` under when its Hero (alive or not) bears it.
fn read(system: &str, faction: &str, aura: &str, alive: bool, epoch: u32) -> String {
    let bare = aura.strip_suffix(" Aura").unwrap();
    let (own, hero) = (names(&["Tough(3)", bare]), names(&["Hero", aura, bare]));
    let got = joined_aura_rules(&mut reg(epoch), system, faction, &own, &[(true, own.clone()), (alive, hero.clone())], epoch);
    assert_eq!((got.len(), got[0].as_str()), (2, "Tough(3)"), "{system} {faction} {aura}: the other rules stay");
    let bearer = joined_aura_rules(&mut reg(epoch), system, faction, &hero, &[(true, own), (alive, hero.clone())], epoch);
    assert_eq!(bearer, hero, "{system} {faction} {aura}: the bearer reads its aura once");
    got[1].clone()
}

/// Every aura row of the three games whose book has no row of its own for the rule it gives, an Aura Channel aside.
fn rows() -> Vec<(&'static str, String, String)> {
    let mut out = Vec::new();
    for system in ["gf", "aof", "aofr"] {
        let path = format!("{}/../../assets/solo/rules_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let maps: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for (faction, map) in maps["factions"].as_object().unwrap() {
            for (aura, row) in map.as_object().unwrap() {
                let Some(bare) = aura.strip_suffix(" Aura") else { continue };
                let known = !map[bare]["primitive"].is_null() || !maps["common"][bare]["primitive"].is_null();
                if !known && !row["primitive"].is_null() && row["primitive"] != "Aura Channel" {
                    out.push((system, faction.clone(), aura.clone()));
                }
            }
        }
    }
    out
}

#[test]
fn a_member_reads_the_aura_where_the_book_has_no_row_for_the_rule() {
    let rows = rows();
    let count = |aura: &str, system: &str| rows.iter().filter(|r| r.0 == system && r.2 == aura).count();
    let four = ["Precision Shooter Aura", "Rapid Charge Aura", "Increased Shooting Range Aura", "Thrust in Melee Aura"];
    assert_eq!(four.map(|a| (count(a, "gf"), count(a, "aof"))), [(2, 1), (2, 2), (3, 2), (0, 2)], "{rows:?}");
    for (system, faction, aura) in &rows {
        let bare = aura.strip_suffix(" Aura").unwrap();
        let want = if *system == "aofr" { bare } else { aura };
        assert_eq!(read(system, faction, aura, true, E), want, "{system} {faction}");
        assert_eq!(read(system, faction, aura, false, E), bare, "{system} {faction}: the bearer has fallen");
        assert_eq!(read(system, faction, aura, true, E - 1), bare, "{system} {faction}: a recorded game keeps its reading");
    }
}

/// A book with both names, an Aura Channel, a game where no Hero joins and AoF: Regiments keep the bare name.
#[test]
fn a_name_that_is_read_already_stays() {
    for (system, faction, aura) in [("gf", "alien_hives", "Rapid Charge Aura"), ("aof", "ratmen", "Increased Shooting Range Aura"),
        ("gf", "infected_colonies", "Thrust in Melee Aura"), ("aof", "goblins", "Steadfast Aura"), ("gff", "eternal_dynasty", "Rapid Charge Aura")]
    {
        assert_eq!(read(system, faction, aura, true, E), aura.strip_suffix(" Aura").unwrap(), "{system} {faction}");
    }
}

/// The static build of a member that reads the aura: the to-hit bonus on its shots, Thrust on its melee weapons and on no shot.
#[test]
fn the_reading_reaches_the_dice_once() {
    let build = |system: &str, faction: &str, rules: &[&str], epoch: u32| {
        let weapons = r#"[{"name":"Rifle","range":24.0,"attacks":1,"count":1,"ap":0,"rules":[]},{"name":"Blade","range":0.0,"attacks":1,"count":1,"ap":0,"rules":[]}]"#;
        let mut p: Profile = serde_json::from_str(&format!(r#"{{"unit_id":"u","name":"U","model_count":1,"weapons":{weapons}}}"#)).unwrap();
        (p.game_system, p.faction_folder, p.special_rules) = (system.into(), faction.into(), names(rules));
        UnitStatic::build_for(&mut reg(epoch), &p, epoch)
    };
    for rules in [&["Precision Shooter Aura"][..], &["Precision Shooter Aura", "Precision Shooter"], &["Precision Shooter Aura", "Precision Shooter Aura"]] {
        let u = build("aof", "beastmen", rules, E);
        assert_eq!((u.shoot[0].hit_bonus, u.melee[0].hit_bonus), (1, 0), "{rules:?}");
    }
    for (rules, want) in [(&["Thrust in Melee Aura"][..], true), (&["Thrust in Melee"], false)] {
        let u = build("aof", "goblins", rules, E);
        let blade = u.melee.iter().find(|w| w.name == "Blade").unwrap();
        assert_eq!((blade.thrust, blade.thrust_alias, u.shoot[0].thrust), (want, want, false), "{rules:?}");
        assert!(u.utility_buffs.is_empty(), "{rules:?}: no buff beside it");
    }
    for (system, epoch) in [("aof", E - 1), ("aofr", E)] {
        let old = build(system, "goblins", &["Thrust in Melee Aura"], epoch);
        assert_eq!((old.melee.iter().any(|w| w.thrust), old.utility_buffs.len()), (false, 1), "{system} at {epoch} keeps the timed buff");
    }
}
