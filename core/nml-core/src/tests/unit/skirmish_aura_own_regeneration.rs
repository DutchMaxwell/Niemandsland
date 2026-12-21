//! Skirmish auras on their own primitive, Regeneration family (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`). GF: Firefight
//! and AoF: Skirmish v3.6.1 army books, every "<X> Aura": the bearer's unit and up to 2 friendly units picked before the
//! start of the game get X. These Regeneration Aura rows were bearer-only, so no unit was picked and no other unit rolled
//! Regeneration. From the epoch each row's next edition picks: a picked unit rolls Regeneration (5+), the bearer's unit
//! is not counted twice, and below the epoch nothing changes.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

const OLD: u32 = E - 1;
const AURA: &str = "Regeneration Aura";

/// The 31 rows (system, faction) of the family.
const ROWS: [(&str, &str); 31] = [
    ("aofs", "halflings"),
    ("aofs", "human_empire"),
    ("aofs", "mercenaries"),
    ("aofs", "ossified_undead"),
    ("aofs", "rift_daemons_of_plague"),
    ("gff", "alien_hives"),
    ("gff", "battle_brothers"),
    ("gff", "blessed_sisters"),
    ("gff", "blood_brothers"),
    ("gff", "blood_prime_brothers"),
    ("gff", "custodian_brothers"),
    ("gff", "dark_brothers"),
    ("gff", "dark_prime_brothers"),
    ("gff", "dwarf_guilds"),
    ("gff", "goblin_reclaimers"),
    ("gff", "high_elf_fleets"),
    ("gff", "human_defense_force"),
    ("gff", "human_inquisition"),
    ("gff", "knight_brothers"),
    ("gff", "knight_prime_brothers"),
    ("gff", "mercenaries"),
    ("gff", "orc_marauders"),
    ("gff", "prime_brothers"),
    ("gff", "rebel_guerrillas"),
    ("gff", "shortling_federations"),
    ("gff", "soul_snatcher_cults"),
    ("gff", "watch_brothers"),
    ("gff", "watch_prime_brothers"),
    ("gff", "wolf_brothers"),
    ("gff", "wolf_prime_brothers"),
    ("gff", "wormhole_daemons_of_plague"),
];

fn reg() -> Registries {
    Registries::new(&repo_root())
}

fn unit(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).expect("profile");
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p
}

/// The table's pre-game chain at `epoch`: the bearer's picking auras (`rules::picked_auras`), the pick of the one
/// friendly unit near it (`unit::battle_aura_picks`), and that unit built with the grant it was handed.
fn picked_friend(system: &str, faction: &str, epoch: u32) -> UnitStatic {
    let mut reg = reg();
    let rows = vec![("bearer".to_string(), 1, true, [0.0, 0.0]), ("friend".to_string(), 1, true, [3.0, 0.0])];
    let mut granted = Vec::new();
    for aura in crate::rules::picked_auras(&mut reg, &unit(system, faction, &[AURA, "Hero"]), epoch) {
        let picks = crate::unit::battle_aura_picks("bearer", &aura, Vec::new(), 1, [0.0, 0.0], &rows, |_, _| false);
        if picks.add.iter().any(|k| k == "friend") {
            granted.push(picks.grant);
        }
    }
    let rules: Vec<&str> = granted.iter().map(String::as_str).collect();
    UnitStatic::build_for(&mut reg, &unit(system, faction, &rules), epoch)
}

#[test]
fn a_picked_unit_rolls_regeneration_from_the_epoch() {
    for (system, faction) in ROWS {
        let old = picked_friend(system, faction, OLD);
        assert!(!old.ctx.regeneration, "{system}/{faction}: a unit near the bearer rolls Regeneration at {OLD}");
        let new = picked_friend(system, faction, E);
        assert!(new.ctx.regeneration, "{system}/{faction}: the picked unit does not roll Regeneration at {E}");
        assert_eq!(new.ctx.regen_target, 5, "{system}/{faction}: the picked unit's Regeneration target at {E}");
    }
}

/// From the epoch the import also stamps the bare Regeneration on the bearer (it expands the row): the bearer's unit
/// builds as it did with the aura alone.
#[test]
fn the_regeneration_aura_bearer_is_not_counted_twice() {
    for (system, faction) in ROWS {
        let built = |rules: &[&str], e: u32| {
            format!("{:?}", UnitStatic::build_for(&mut reg(), &unit(system, faction, rules), e)).replace(&format!("rules_epoch: {e}"), "rules_epoch: _")
        };
        assert_eq!(built(&[AURA, "Regeneration", "Hero"], E), built(&[AURA, "Hero"], OLD), "{system}/{faction} bearer at {E}");
    }
}
