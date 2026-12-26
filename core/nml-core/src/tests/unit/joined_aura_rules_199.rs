//! GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit. In a book that knows the rule under the
//! aura's name only, the other members of a joined unit read the bare name the import gave them under it
//! (`joined_auras::joined_aura_rules`), from 199 (`EPOCH_199_MARK_GRANTS`), in AoF: Regiments from its pending gate, and while
//! a bearer lives.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as E;
use crate::joined_auras::{joined_aura_rules, AuraItem, Member};

fn reg(epoch: u32) -> Registries {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    reg
}

fn names(rules: &[&str]) -> Vec<String> {
    rules.iter().map(|r| r.to_string()).collect()
}

fn kept(read: Vec<Option<String>>) -> Vec<String> {
    read.into_iter().flatten().collect()
}

/// What a plain unit reads the bare name of `aura` under when its Hero (alive or not) bears it; "" = it has the rule no more.
fn read(system: &str, faction: &str, aura: &str, alive: bool, epoch: u32) -> String {
    read_as(system, faction, aura, aura.strip_suffix(" Aura").unwrap(), alive, epoch)
}

/// The same for an aura that gives a rule of another name.
fn read_as(system: &str, faction: &str, aura: &str, bare: &str, alive: bool, epoch: u32) -> String {
    let (own, hero, lent) = (names(&["Tough(3)", bare]), names(&["Hero", aura, bare]), names(&[bare]));
    let member = |alive, rules: &[String]| Member { alive, rules: rules.to_vec(), lent: lent.clone(), items: vec![] };
    let members = [member(true, &own), member(alive, &hero)];
    let got = joined_aura_rules(&mut reg(epoch), system, faction, &own, 0, &members, epoch);
    assert_eq!((got.len(), got[0].as_deref()), (2, Some("Tough(3)")), "{system} {faction} {aura}: the other rules stay");
    let bearer = joined_aura_rules(&mut reg(epoch), system, faction, &hero, 1, &members, epoch);
    assert_eq!(kept(bearer), hero, "{system} {faction} {aura}: the bearer reads its aura once");
    got[1].clone().unwrap_or_default()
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
    let new = crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA;
    for (system, faction, aura) in &rows {
        let bare = aura.strip_suffix(" Aura").unwrap();
        let old = |epoch: u32| *system == "aofr" && epoch < new;
        let want = |epoch: u32| if old(epoch) { bare } else { aura };
        let dead = |epoch: u32| if old(epoch) { bare } else { "" };
        for epoch in [E, new] {
            assert_eq!(read(system, faction, aura, true, epoch), want(epoch), "{system} {faction} at {epoch}");
            assert_eq!(read(system, faction, aura, false, epoch), dead(epoch), "{system} {faction} at {epoch}: the bearer has fallen");
        }
        assert_eq!(read(system, faction, aura, true, E - 1), bare, "{system} {faction}: a recorded game keeps its reading");
        assert_eq!(read(system, faction, aura, true, new - 1), want(new - 1), "{system} {faction}: one below the gate");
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

/// Every aura row of the two games, both names in the book or one, or a rule of another name: the unit has the rule while its Hero stands and not after.
/// Below 199, in AoF: Regiments below its pending gate and where no Hero joins the rule stays, as it always did.
#[test]
fn every_aura_ends_with_its_bearer() {
    let new = crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA;
    for (system, epoch, ends) in [("gf", E, true), ("aof", E, true), ("gf", E - 1, false), ("aofr", E, false),
        ("aofr", new - 1, false), ("aofr", new, true), ("gff", E, false)]
    {
        let path = format!("{}/../../assets/solo/rules_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let maps: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        let mut seen = 0;
        for (faction, map) in maps["factions"].as_object().unwrap() {
            for (aura, row) in map.as_object().unwrap().iter().filter(|(a, _)| a.ends_with(" Aura")) {
                let row = if row["next"]["since_epoch"].as_u64().is_some_and(|s| epoch >= s as u32) { &row["next"] } else { row };
                let channel = row["params"]["grants"].as_str().filter(|_| row["primitive"] == "Aura Channel");
                let bare = channel.unwrap_or(aura.strip_suffix(" Aura").unwrap());
                assert!([bare, aura].contains(&read_as(system, faction, aura, bare, true, epoch).as_str()), "{system} {faction} {aura}");
                assert_eq!(read_as(system, faction, aura, bare, false, epoch), if ends { "" } else { bare }, "{system} {faction} {aura}");
                seen += 1;
            }
        }
        assert!(seen > 200, "{system}: {seen}");
    }
}

/// An aura bought for one model: unit and Hero have the rule while a model that carries the item lives. A rule the unit prints
/// itself, a second bearer and an item no model carries by name keep it.
#[test]
fn a_bought_aura_ends_with_its_model() {
    let mut reg = reg(E);
    let mut unit = |aura: &str, rule: &str, granted: &[&str], items: Vec<AuraItem>, hero_rules: &[&str], me: usize| {
        let member = |rules: &[&str], items| Member { alive: true, rules: names(rules), lent: names(granted), items };
        let members = [member(&["Tough(3)", aura, rule], items), member(hero_rules, vec![])];
        let own = members[me].rules.clone();
        kept(joined_aura_rules(&mut reg, "gf", "alien_hives", &own, me, &members, E))
    };
    let (aura, rule) = ("Rapid Charge Aura", "Rapid Charge");
    let banner = |carriers: usize, living: usize| vec![AuraItem { rules: names(&["Rapid Charge Aura"]), carriers: (0..carriers).map(|i| i < living).collect() }];
    for (living, want) in [(2, true), (1, true), (0, false)] {
        for me in [0, 1] {
            let read = unit(aura, rule, &[rule], banner(2, living), &["Hero", rule], me);
            assert_eq!(read.contains(&rule.to_string()), want, "{living} of 2 carriers live, member {me}: {read:?}");
            assert_eq!(read.contains(&aura.to_string()), want && me == 0, "{living} of 2 carriers live, member {me}: {read:?}");
        }
    }
    assert!(unit(aura, rule, &[], banner(1, 0), &["Hero"], 0).contains(&rule.to_string()), "the unit prints the rule itself");
    assert!(unit(aura, rule, &[rule], banner(1, 0), &["Hero", aura, rule], 0).contains(&rule.to_string()), "the Hero bears it too");
    assert!(unit(aura, rule, &[rule], banner(0, 0), &["Hero", rule], 0).contains(&rule.to_string()), "no model carries the item by name");
    let two = |a, b| [banner(1, a), banner(1, b)].concat();
    assert!(unit(aura, rule, &[rule], two(0, 1), &["Hero", rule], 0).contains(&rule.to_string()), "a second item gives it as well");
    assert!(!unit(aura, rule, &[rule], two(0, 0), &["Hero", rule], 0).contains(&rule.to_string()));
}

/// The whole squad has fallen and its Hero is left: the questions about the unit still go to the squad. What the squad bore is
/// gone, what the Hero bears or prints itself stays. A unit nobody is left of keeps its list, as below 199.
#[test]
fn a_squad_without_models_has_what_its_hero_has() {
    let (aura, rule) = ("Rapid Charge Aura", "Rapid Charge");
    let all = names(&["Tough(3)", aura, rule]);
    let banner = [AuraItem { rules: names(&[aura]), carriers: vec![false] }];
    let read = |items: &[AuraItem], hero: &[&str], lent: &[&str], lives: bool, epoch: u32| {
        let squad = Member { alive: false, rules: all.clone(), lent: names(&[rule]), items: items.to_vec() };
        let members = [squad, Member { alive: lives, rules: names(hero), lent: names(lent), items: vec![] }];
        ["alien_hives", "eternal_dynasty"].map(|faction| kept(joined_aura_rules(&mut reg(epoch), "gf", faction, &all, 0, &members, epoch)))
    };
    for items in [&banner[..], &[]] {
        assert_eq!(read(items, &["Hero", rule], &[rule], true, E), [names(&["Tough(3)"]), names(&["Tough(3)"])], "only the squad bore it");
        assert_eq!(read(items, &["Hero", rule], &[], true, E), [(); 2].map(|()| names(&["Tough(3)", rule])), "the Hero prints the rule itself");
        assert_eq!(read(items, &["Hero", aura, rule], &[rule], true, E), [(); 2].map(|()| all.clone()), "the Hero bears the aura too");
        assert_eq!(read(items, &["Hero", rule], &[rule], false, E), [(); 2].map(|()| all.clone()), "nobody is left");
        assert_eq!(read(items, &["Hero", rule], &[rule], true, E - 1), [(); 2].map(|()| all.clone()), "a recorded game");
    }
}

/// The banner has fallen and the Hero bears the same aura: a book that knows only the aura's name still finds it, once.
#[test]
fn a_fallen_banner_leaves_the_name_the_heros_aura_is_read_under() {
    let (aura, rule) = ("Rapid Charge Aura", "Rapid Charge");
    let own = names(&[aura, rule]);
    let squad = Member { alive: true, rules: own.clone(), lent: names(&[rule]), items: vec![AuraItem { rules: names(&[aura]), carriers: vec![false] }] };
    let members = [squad, Member { alive: true, rules: names(&["Hero", aura, rule]), lent: names(&[rule]), items: vec![] }];
    let got = kept(joined_aura_rules(&mut reg(E), "gf", "eternal_dynasty", &own, 0, &members, E));
    assert_eq!(got.iter().filter(|r| *r == aura).count(), 1, "{got:?}");
}

/// The item of one model gives the unit a rule: it ends with the last model that carries the item, in the games with and without a
/// joined Hero. Vengeance is counted when the game begins and stays, as does a rule somebody else in the unit still gives.
#[test]
fn a_carried_rule_ends_with_its_model() {
    let item = |rule: &str, carriers: &[bool]| AuraItem { rules: names(&[rule]), carriers: carriers.to_vec() };
    let read = |system: &str, epoch: u32, alive: bool, rule: &str, items: Vec<AuraItem>| {
        let own = names(&["Tough(3)", rule]);
        let members = [Member { alive, rules: own.clone(), lent: vec![], items }, Member { alive: true, rules: names(&["Hero"]), ..Default::default() }];
        let joined = if matches!(system, "gff" | "aofs") { 1 } else { 2 };
        kept(joined_aura_rules(&mut reg(epoch), system, "", &own, 0, &members[..joined], epoch)).contains(&rule.to_string())
    };
    for system in ["gf", "aof", "gff", "aofs"] {
        for rule in ["Caster(2)", "Fear(1)", "Precision Target(1)", "Repel Ambushers", "Extended Buff Range"] {
            for (carriers, stays) in [(&[true][..], true), (&[false], false), (&[false, true], true), (&[false, false], false), (&[], true)] {
                assert_eq!(read(system, E, true, rule, vec![item(rule, carriers)]), stays, "{system}, {rule}, carriers {carriers:?}");
            }
            for other in [item(rule, &[true]), item(rule, &[])] {
                assert!(read(system, E, true, rule, vec![item(rule, &[false]), other]), "{system}, {rule}: another item gives it as well");
            }
            assert!(read(system, E, true, rule, vec![item("Fear(3)", &[false])]), "{system}, {rule}: the fallen model gave another rule");
            assert!(read(system, E - 1, true, rule, vec![item(rule, &[false])]), "{system}, {rule}: a recorded game");
        }
        assert!(read(system, E, true, "Vengeance", vec![item("Vengeance", &[false])]), "{system}: counted at the start");
    }
    assert!(read("aofr", E, true, "Fear(1)", vec![item("Fear(1)", &[false])]), "AoF: Regiments keeps its reading");
    assert!(read("aofr", crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA - 1, true, "Fear(1)", vec![item("Fear(1)", &[false])]), "one below the gate");
    assert!(!read("aofr", crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA, true, "Fear(1)", vec![item("Fear(1)", &[false])]), "from the gate the item's rule ends with its carrier");
    // Caster and Spell Accumulator from two models of one unit: each rule, and its pool of tokens, ends with its own model.
    let both = names(&["Caster(1)", "Spell Accumulator(1)", "Fear(1)"]);
    for (wizard, boon, left) in [(true, false, 0..1), (false, true, 1..2), (false, false, 0..0), (true, true, 0..2)] {
        let items = vec![item("Caster(1)", &[wizard]), item("Spell Accumulator(1)", &[boon]), item("Fear(1)", &[false])];
        let members = [Member { alive: true, rules: both.clone(), lent: vec![], items }];
        assert_eq!(kept(joined_aura_rules(&mut reg(E), "gf", "", &both, 0, &members, E)), both[left], "Wizard {wizard}, Boon {boon}");
    }
    for system in ["gf", "aof"] {
        assert!(!read(system, E, false, "Fear(1)", vec![item("Fear(1)", &[false])]), "{system}: the squad fell with its carrier, the Hero is left");
        assert!(read(system, E, false, "Fear(1)", vec![]), "{system}: a rule the fallen squad prints itself");
        let squad = Member { alive: false, rules: names(&["Fear(1)"]), lent: vec![], items: vec![item("Fear(1)", &[false])] };
        let members = [squad, Member { alive: true, rules: names(&["Hero", "Fear(1)"]), ..Default::default() }];
        let kept = kept(joined_aura_rules(&mut reg(E), system, "", &names(&["Fear(1)"]), 0, &members, E));
        assert_eq!(kept, ["Fear(1)"], "{system}: the Hero that is left prints the rule itself");
    }
}

/// Firefight and Skirmish army books 3.6.1, a picking aura an item gives one model: with its last carrier the bearer's own unit loses the
/// aura and what it gave. An aura the unit prints, a second carrier, a rule of another aura and the same aura picked onto the unit by
/// a second bearer stay.
#[test]
fn a_skirmish_aura_of_an_item_ends_with_its_model() {
    let (aura, rule, picked) = ("Regeneration Aura", "Regeneration", "Regeneration (aura)");
    let own = names(&["Tough(3)", aura, rule, picked, "Stealth"]);
    let read = |system: &str, epoch: u32, lent: &[&str], items: Vec<AuraItem>| {
        let member = Member { alive: true, rules: own.clone(), lent: names(lent), items };
        kept(joined_aura_rules(&mut reg(epoch), system, "", &own, 0, &[member], epoch))
    };
    let item = |carriers: &[bool]| AuraItem { rules: names(&[aura]), carriers: carriers.to_vec() };
    for system in ["gff", "aofs"] {
        assert_eq!(read(system, E, &[rule, "Stealth"], vec![item(&[false])]), ["Tough(3)", picked, "Stealth"], "{system}: Stealth came from another aura");
        assert_eq!(read(system, E, &[], vec![item(&[false])]), ["Tough(3)", rule, picked, "Stealth"], "{system}: the unit prints the rule itself");
        for items in [vec![item(&[true])], vec![item(&[false, true])], vec![item(&[false]), item(&[true])], vec![item(&[])], vec![]] {
            assert_eq!(read(system, E, &[rule], items), own, "{system}: a bearer lives");
        }
        assert_eq!(read(system, E - 1, &[rule], vec![item(&[false])]), own, "{system}: a recorded game");
    }
}
