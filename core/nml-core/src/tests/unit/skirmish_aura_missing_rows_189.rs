//! GF: Firefight / AoF: Skirmish 3.6.1 army books print seven auras the maps had no row for: gff Shadow Leagues Bane in
//! Melee Aura, High Elf Fleets Shred when Shooting Aura, Orc Marauders Enhanced Brutal Aura; aofs Hidden Syndicates
//! Unpredictable Fighter Aura, Orcs Enhanced Brutal Aura, Saurians Regeneration Aura, Vampiric Undead Fearless Aura. Each
//! gets the picking row of its same-named aura in the same map (Enhanced Brutal Aura: the Aura Channel form of every other
//! "Enhanced <X> Aura"), present from 189 (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`): absent below, so every recorded game replays unchanged.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;
use crate::state::Weapon;

const ROWS: [(&str, &str, &str); 7] = [
    ("gff", "shadow_leagues", "Bane in Melee Aura"),
    ("gff", "high_elf_fleets", "Shred when Shooting Aura"),
    ("gff", "orc_marauders", "Enhanced Brutal Aura"),
    ("aofs", "orcs", "Enhanced Brutal Aura"),
    ("aofs", "hidden_syndicates", "Unpredictable Fighter Aura"),
    ("aofs", "saurians", "Regeneration Aura"),
    ("aofs", "vampiric_undead", "Fearless Aura"),
];

fn reg() -> Registries { Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))) }

fn unit(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 3);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p.weapons = vec![
        Weapon { name: "Gun".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] },
        Weapon { name: "Blade".into(), range: 0.0, attacks: 2, count: 1, ap: 0, rules: vec![] },
    ];
    p
}

/// What the aura hands on, as (shooting, melee) for a weapon rule or (unit, unit) for a unit rule.
fn effect(s: &UnitStatic, aura: &str) -> (bool, bool) {
    let (a, m) = (&s.shoot[0], &s.melee[0]);
    match aura {
        "Bane in Melee Aura" => (a.bane, m.bane),
        // A unit-level Shred stamps `shred_alias` (the weapon tag stamps `shred`).
        "Shred when Shooting Aura" => (a.shred || a.shred_alias, m.shred || m.shred_alias),
        "Unpredictable Fighter Aura" => (s.ctx.unpredictable, s.ctx.unpredictable),
        "Regeneration Aura" => (s.ctx.regeneration, s.ctx.regeneration),
        "Fearless Aura" => (s.ctx.fearless, s.ctx.fearless),
        // On a Brutal carrier: Brutal pays on every 6, not only against the closest valid target.
        "Enhanced Brutal Aura" => (a.surge && !a.surge_closest, m.surge && !m.surge_closest),
        other => panic!("no such row {other}"),
    }
}

/// From 189 each row picks, and the bearer and a picked unit get the rule (a weapon rule in its own phase only); at
/// 188 the row is absent and nobody is picked (the bearer's own name-read of its aura is older and stays). RED on main's
/// maps (no row).
#[test]
fn a_book_aura_without_a_row_picks_two_units_from_189() {
    for (system, faction, aura) in ROWS {
        let base = aura.strip_suffix(" Aura").unwrap();
        let want = match aura { "Bane in Melee Aura" => (false, true), "Shred when Shooting Aura" => (true, false), _ => (true, true) };
        let brutal: &[&str] = if aura == "Enhanced Brutal Aura" { &["Brutal"] } else { &[] };
        let bearer = unit(system, faction, &[&[aura, "Hero"][..], brutal].concat());
        let picked = unit(system, faction, &[&[format!("{base} (aura)").as_str()][..], brutal].concat());
        let mut old = reg();
        old.set_rules_epoch(E - 1);
        assert!(old.rules_for(system).lookup(faction, aura).is_none(), "{system} {faction} {aura}: no row at 188");
        assert!(crate::rules::picked_auras(&mut reg(), &bearer, E - 1).is_empty(), "{system} {faction} {aura}: nobody picked at 188");
        for e in [E, u32::MAX] {
            assert_eq!(crate::rules::picked_auras(&mut reg(), &bearer, e), vec![aura.to_string()], "{system} {faction} {aura}: picks at {e}");
            for (who, p) in [("bearer", &bearer), ("picked", &picked)] {
                assert_eq!(effect(&UnitStatic::build_for(&mut reg(), p, e), aura), want, "{system} {faction} {aura}: the {who} at {e}");
            }
        }
    }
}
