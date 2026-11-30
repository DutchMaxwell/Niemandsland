//! The rest of the skirmish texts batch (`PENDING_EPOCH_SKIRMISH_TEXTS`): the picking aura rows, Extended Buff Range's
//! skirmish hero link, and Agile, whose skirmish wording reads the same mechanic as its sibling.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_TEXTS as E;

fn reg() -> Registries { Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))) }

fn unit(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p
}

/// A batch aura row picks its units from the epoch (aofs Havoc Dwarves "Enhanced Havocbound Aura", gff Alien Hives
/// "Enhanced Hive Bond Aura"). RED: the rows removed -> nothing picks at the epoch.
#[test]
fn the_batch_aura_rows_pick_from_the_epoch() {
    for (system, faction, aura) in [("aofs", "havoc_dwarves", "Enhanced Havocbound Aura"), ("gff", "alien_hives", "Enhanced Hive Bond Aura"),
        ("aofs", "ratmen", "Counter in Melee Aura"), ("gff", "orc_marauders", "Enhanced Ferocious Aura")] {
        let p = unit(system, faction, &[aura, "Hero"]);
        assert_eq!(crate::rules::picked_auras(&mut reg(), &p, E), vec![aura.to_string()], "{system} {aura} at {E}");
        assert!(crate::rules::picked_auras(&mut reg(), &p, E - 1).is_empty(), "{system} {aura} below {E}");
    }
}

/// Extended Buff Range, gff Voidspace Stalkers: the skirmish text links the relay to "a friendly Hero within 6"" (the core's
/// `hero_link_in` > 0), the sibling to "a Hero in it" (0). RED: the row removed or its hero_link_in dropped.
#[test]
fn extended_buff_range_reads_the_skirmish_hero_link() {
    let link = |e: u32| UnitStatic::build_for(&mut reg(), &unit("gff", "voidspace_stalkers", &["Extended Buff Range"]), e)
        .ebr.map(|s| s.hero_link_in);
    assert_eq!(link(E), Some(6.0), "at {E}");
    assert_eq!(link(E - 1), None, "below {E}: the skirmish row is not in play");
}

/// Agile (gff City Runners / Mega-Corps word it "Moves +1" when using Advance, and +2" when using Rush/Charge"): the row
/// they read is the same primitive with the same numbers as Grimdark Future's - the same mechanic, as the lead's ruling asks.
#[test]
fn agile_reads_the_same_mechanic_as_its_sibling() {
    let read = |system: &str, faction: &str| {
        let mut r = reg();
        r.set_rules_epoch(E);
        r.rules_for(system).lookup(faction, "Agile").map(|e| (e.primitive.clone(), e.param_i("advance_mod", 0), e.param_i("rush_mod", 0)))
    };
    let gf = read("gf", "");
    assert_eq!(gf, Some((Some("Quick".to_string()), 1, 2)), "the Grimdark Future row");
    for faction in ["city_runners", "mega_corps"] {
        assert_eq!(read("gff", faction), gf, "gff {faction}");
    }
}
