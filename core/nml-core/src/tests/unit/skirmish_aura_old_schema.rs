//! The picking skirmish aura rows written in the older schema (`aura` / `max_targets` / `picked_pregame` /
//! `lost_if_bearer_dies`): no reader knew those keys, so their bearers never picked and the picked units got nothing.
//! From `PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS` each row's next edition says `aura_expand` / `max_picks` 3 /
//! `lost_if_bearer_killed`, as every other picking aura row: the bearer's unit and up to two picked units get X.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

const OLD: u32 = E - 1;

/// The 14 rows (system, faction, aura). gff dwarf_guilds Infiltrate Aura stays off: its picks are made at deployment end,
/// after Infiltrate acts.
const ROWS: [(&str, &str, &str); 14] = [
    ("gff", "human_inquisition", "Bounding Aura"),
    ("gff", "plague_disciples", "Bounding Aura"),
    ("gff", "wormhole_daemons_of_change", "Bounding Aura"),
    ("aofs", "rift_daemons_of_change", "Bounding Aura"),
    ("aofs", "rift_daemons_of_war", "Bounding Aura"),
    ("gff", "wormhole_daemons_of_change", "Indirect when Shooting Aura"),
    ("aofs", "mummified_undead", "Indirect when Shooting Aura"),
    ("aofs", "rift_daemons_of_change", "Indirect when Shooting Aura"),
    ("aofs", "shortling_alliances", "Indirect when Shooting Aura"),
    ("gff", "human_inquisition", "Precision Shooter Aura"),
    ("gff", "ratmen_clans", "Precision Shooter Aura"),
    ("aofs", "beastmen", "Precision Shooter Aura"),
    ("gff", "orc_marauders", "Precision Charge Aura"),
    ("aofs", "dwarves", "Precision Charge Aura"),
];

fn header(system: &str, faction: &str, rules: &[&str]) -> crate::acts::ActHeader {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
        .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
    read_act_header(&tpl).expect("carrier header parses")
}

/// The built unit, its own epoch stamp blanked (the build writes it twice; everything else must match).
fn built(system: &str, faction: &str, rules: &[&str], epoch: u32) -> String {
    let h = header(system, faction, rules);
    let mut reg = Registries::new(&repo_root());
    let u = UnitStatic::build_for(&mut reg, h.profiles.get("carrier").expect("carrier"), epoch);
    format!("{u:?}").replace(&format!("rules_epoch: {epoch}"), "rules_epoch: _")
}

fn picks(system: &str, faction: &str, aura: &str, epoch: u32) -> Vec<String> {
    let h = header(system, faction, &[aura, "Hero"]);
    let mut reg = Registries::new(&repo_root());
    crate::rules::picked_auras(&mut reg, h.profiles.get("carrier").expect("carrier"), epoch)
}

#[test]
fn the_older_schema_auras_pick_from_the_epoch() {
    for (system, faction, aura) in ROWS {
        assert!(picks(system, faction, aura, OLD).is_empty(), "{system}/{faction} {aura} picks at {OLD}");
        assert_eq!(picks(system, faction, aura, E), vec![aura.to_string()], "{system}/{faction} {aura} at {E}");
    }
}

/// Below the epoch no bearer picks (above), so no unit ever carries the grant; from it the grant plays.
#[test]
fn a_picked_unit_gets_the_older_schema_aura_from_the_epoch() {
    for (system, faction, aura) in ROWS {
        let x = aura.strip_suffix(" Aura").expect("an aura");
        let grant = format!("{x} (aura)");
        assert_ne!(built(system, faction, &[&grant], E), built(system, faction, &[], E), "{system}/{faction} {grant} at {E}");
    }
}

/// From the epoch the import also stamps the bare X on the bearer (it now expands the row): the bearer's own unit
/// must build as it did with the aura alone.
#[test]
fn the_older_schema_bearer_is_not_counted_twice() {
    for (system, faction, aura) in ROWS {
        let x = aura.strip_suffix(" Aura").expect("an aura");
        if (system, aura) == ("gff", "Indirect when Shooting Aura") {
            continue;   // the bearer shoots Indirect only from the epoch (below)
        }
        assert_eq!(built(system, faction, &[aura, x, "Hero"], E), built(system, faction, &[aura, "Hero"], OLD),
            "{system}/{faction} {aura} bearer at {E}");
    }
}

/// GF: Firefight had no row for the bare "Indirect when Shooting" (AoF: Skirmish has one), so the Wormhole Daemons of
/// Change aura's bearer played nothing either. From the epoch the bare row is there: the bearer's own unit and a picked
/// unit shoot Indirect, and the bearer's unit with the import's bare X builds as the bearer alone.
#[test]
fn the_firefight_indirect_aura_bearer_shoots_indirect_from_the_epoch() {
    let (system, faction, aura, x) = ("gff", "wormhole_daemons_of_change", "Indirect when Shooting Aura", "Indirect when Shooting");
    assert_eq!(built(system, faction, &[aura, "Hero"], OLD), built(system, faction, &["Hero"], OLD), "bearer at {OLD}");
    assert_ne!(built(system, faction, &[aura, "Hero"], E), built(system, faction, &["Hero"], E), "bearer at {E}");
    assert_eq!(built(system, faction, &[aura, x, "Hero"], E), built(system, faction, &[aura, "Hero"], E), "bearer + bare at {E}");
}

/// What the table's note asks: from the epoch the core names the grant it plays, below it nothing.
#[test]
fn the_core_says_which_picked_grant_it_plays() {
    let mut reg = Registries::new(&repo_root());
    for (system, faction, aura) in ROWS {
        let grant = format!("{} (aura)", aura.strip_suffix(" Aura").expect("an aura"));
        assert_eq!(crate::unit::picked_aura_played(&mut reg, system, faction, &grant, OLD), None, "{system}/{faction} {grant} at {OLD}");
        assert!(crate::unit::picked_aura_played(&mut reg, system, faction, &grant, E).is_some(), "{system}/{faction} {grant} at {E}");
    }
    assert_eq!(crate::unit::picked_aura_played(&mut reg, "gff", "dwarf_guilds", "Infiltrate (aura)", E), None, "Infiltrate Aura stays off");
}
