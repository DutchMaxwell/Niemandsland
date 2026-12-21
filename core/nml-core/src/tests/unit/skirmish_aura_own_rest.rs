//! Skirmish auras on their own primitive: Stealth, Shielded, Fast and Evasive (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`).
//! GF: Firefight and AoF: Skirmish v3.6.1 army books, every "<X> Aura": the bearer's unit and up to 2 friendly units
//! picked before the start of the game get X. These rows were bearer-only, so no unit was picked and no other unit got X.
//! From the epoch each row's next edition picks: a picked unit gets the rule's effect, the bearer's unit is not counted
//! twice, and below the epoch nothing changes.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

const OLD: u32 = E - 1;

/// The 34 rows (system, faction, aura).
const ROWS: [(&str, &str, &str); 34] = [
    ("aofs", "brute_clans", "Fast Aura"),
    ("aofs", "crazed_zealots", "Shielded Aura"),
    ("aofs", "dragon_empire", "Shielded Aura"),
    ("aofs", "eternal_wardens", "Stealth Aura"),
    ("aofs", "ghostly_undead", "Shielded Aura"),
    ("aofs", "high_elves", "Shielded Aura"),
    ("aofs", "hired_guards", "Fast Aura"),
    ("aofs", "hired_guards", "Stealth Aura"),
    ("aofs", "ossified_undead", "Evasive Aura"),
    ("aofs", "outskirt_raiders", "Stealth Aura"),
    ("aofs", "ratmen", "Evasive Aura"),
    ("aofs", "ratmen", "Stealth Aura"),
    ("aofs", "rift_daemons_of_war", "Shielded Aura"),
    ("aofs", "shortling_alliances", "Stealth Aura"),
    ("aofs", "vampiric_undead", "Fast Aura"),
    ("aofs", "vampiric_undead", "Stealth Aura"),
    ("aofs", "volcanic_dwarves", "Stealth Aura"),
    ("gff", "badland_nomads", "Stealth Aura"),
    ("gff", "blessed_sisters", "Fast Aura"),
    ("gff", "custodian_brothers", "Stealth Aura"),
    ("gff", "dao_union", "Stealth Aura"),
    ("gff", "dwarf_guilds", "Stealth Aura"),
    ("gff", "elven_jesters", "Shielded Aura"),
    ("gff", "eternal_dynasty", "Stealth Aura"),
    ("gff", "high_elf_fleets", "Stealth Aura"),
    ("gff", "human_inquisition", "Stealth Aura"),
    ("gff", "infected_colonies", "Fast Aura"),
    ("gff", "jackals", "Stealth Aura"),
    ("gff", "psycho_cults", "Shielded Aura"),
    ("gff", "ratmen_clans", "Evasive Aura"),
    ("gff", "rebel_guerrillas", "Shielded Aura"),
    ("gff", "robot_legions", "Stealth Aura"),
    ("gff", "shadow_leagues", "Stealth Aura"),
    ("gff", "wormhole_daemons_of_war", "Shielded Aura"),
];

/// A one-model unit with a rifle and a blade, carrying `rules`, at `epoch`.
fn build(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
        .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
    let header = read_act_header(&tpl).expect("carrier header parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

/// The table's pre-game chain at `epoch`: the bearer's picking auras (`rules::picked_auras`), the pick of the one
/// friendly unit near it (`unit::battle_aura_picks`), and that unit built with the grant it was handed.
fn picked_friend(system: &str, faction: &str, aura: &str, epoch: u32) -> UnitStatic {
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[\"{aura}\",\"Hero\"]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
    let header = read_act_header(&tpl).expect("bearer header parses");
    let rows = vec![("bearer".to_string(), 1, true, [0.0, 0.0]), ("friend".to_string(), 1, true, [3.0, 0.0])];
    let mut granted = Vec::new();
    for a in crate::rules::picked_auras(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch) {
        let picks = crate::unit::battle_aura_picks("bearer", &a, Vec::new(), 1, [0.0, 0.0], &rows, |_, _| false);
        if picks.add.iter().any(|k| k == "friend") {
            granted.push(picks.grant);
        }
    }
    let rules: Vec<&str> = granted.iter().map(String::as_str).collect();
    build(system, faction, &rules, epoch)
}

/// The aura's own effect on a unit: Stealth, Shielded and Evasive their stamps, Fast its +2" / +4" on the move bands.
fn has_effect(aura: &str, u: &UnitStatic) -> bool {
    match aura {
        "Stealth Aura" => u.ctx.stealth,
        "Shielded Aura" => u.ctx.shielded,
        "Evasive Aura" => u.ctx.evasive,
        "Fast Aura" => u.move_rule_mods.as_ref().is_some_and(|b| (b.advance, b.rush) == (2.0, 4.0)),
        _ => panic!("no effect check for {aura}"),
    }
}

#[test]
fn a_picked_unit_gets_the_aura_from_the_epoch() {
    // Every row is checked before the verdict, so a failure names each row and family that misses.
    let mut wrong = Vec::new();
    for (system, faction, aura) in ROWS {
        if has_effect(aura, &picked_friend(system, faction, aura, OLD)) {
            wrong.push(format!("{system}/{faction} {aura}: a unit near the bearer has it at {OLD}"));
        }
        if !has_effect(aura, &picked_friend(system, faction, aura, E)) {
            wrong.push(format!("{system}/{faction} {aura}: the picked unit lacks it at {E}"));
        }
    }
    assert!(wrong.is_empty(), "{} of {} rows wrong:\n{}", wrong.len(), ROWS.len(), wrong.join("\n"));
}

/// From the epoch the import also stamps the bare X on the bearer (it expands the row): the bearer's unit builds as it
/// did with the aura alone (Shielded and Fast are additive, so a second stamp would show).
#[test]
fn the_aura_bearer_is_not_counted_twice() {
    for (system, faction, aura) in ROWS {
        let x = aura.strip_suffix(" Aura").expect("an aura");
        let built = |rules: &[&str], e: u32| format!("{:?}", build(system, faction, rules, e)).replace(&format!("rules_epoch: {e}"), "rules_epoch: _");
        assert_eq!(built(&[aura, x, "Hero"], E), built(&[aura, "Hero"], OLD), "{system}/{faction} {aura} bearer at {E}");
    }
}

