//! GF: Firefight / AoF: Skirmish 3.6.1 army books: "Rending when Shooting Aura", "Unstoppable when Shooting Aura" and
//! "Thrust in Melee Aura" reach the bearer's unit and up to 2 friendly units picked before the start of the game, each in
//! its own phase only. They were stored as per-activation Utility Buff rows that pick nobody. Their since-189 edition
//! (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`) is the picking Aura Channel form; the grant keeps its phase: Rending and
//! the full Unstoppable on the shooting profiles only, Thrust on the melee profiles only.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;
use crate::state::Weapon;

const ALL_ON: u32 = u32::MAX;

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

/// (shooting, melee) of the grant the aura hands out: Rending, Unstoppable or Thrust.
fn phases(s: &UnitStatic, base: &str) -> (bool, bool) {
    let (a, m) = (&s.shoot[0], &s.melee[0]);
    match base {
        "Rending when Shooting" => (a.rending, m.rending),
        "Unstoppable when Shooting" => (a.unstoppable && a.bypass_regen, m.unstoppable),
        "Thrust in Melee" => (a.thrust, m.thrust),
        other => panic!("no class H grant {other}"),
    }
}

/// Every stored Utility Buff "<X> Aura" row of the skirmish maps with a since-189 Aura Channel edition.
fn class_h_editions() -> Vec<(String, String, String, String)> {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut out = Vec::new();
    for system in ["gff", "aofs"] {
        let raw = std::fs::read_to_string(format!("{root}/assets/solo/rules_mechanics_{system}.json")).unwrap();
        let map: serde_json::Value = serde_json::from_str(&raw).unwrap();
        for (faction, rows) in map["factions"].as_object().unwrap() {
            for (name, row) in rows.as_object().unwrap() {
                let next = &row["next"];
                if name.ends_with(" Aura") && row["primitive"] == "Utility Buff" && next["since_epoch"] == E
                    && next["primitive"] == "Aura Channel" && next["params"]["aura_expand"] == true {
                    out.push((system.into(), faction.clone(), name.clone(), next["params"]["grants"].as_str().unwrap().to_string()));
                }
            }
        }
    }
    out
}

/// From 189 all 15 rows pick, and the bearer and a picked unit get the grant in its own phase only (Thrust from 195; all-on included);
/// at 188 nobody is picked and the bearer keeps its Utility Buff record. RED on main's maps (no such edition) and with
/// the unit-level Rending read scope-blind (both arrays rend).
#[test]
fn a_utility_buff_aura_picks_two_units_and_keeps_its_phase_from_189() {
    let rows = class_h_editions();
    assert_eq!(rows.len(), 15, "6 Rending, 5 Unstoppable and 4 Thrust aura rows: {rows:?}");
    for (system, faction, aura, base) in &rows {
        let bearer = unit(system, faction, &[aura, "Hero"]);
        assert!(crate::rules::picked_auras(&mut reg(), &bearer, E - 1).is_empty(), "{system} {faction} {aura}: nobody picked at 188");
        let old = UnitStatic::build_for(&mut reg(), &bearer, E - 1);
        assert!(old.utility_buffs.iter().any(|b| b.name == *aura), "{system} {faction} {aura}: 188 keeps the Utility Buff record");
        let picked = unit(system, faction, &[&format!("{base} (aura)")]);
        let want = if base.ends_with("in Melee") { (false, true) } else { (true, false) };
        // The unit rule "Thrust in Melee" itself is read from 195 (`PENDING_EPOCH_V361_UNREAD_UNIT_RULES`); every pending
        // epoch ships at once (one rules-epoch bump), so 189-194 is never a played state.
        let first = if base == "Thrust in Melee" { crate::acts::PENDING_EPOCH_V361_UNREAD_UNIT_RULES } else { E };
        for e in [E, first, ALL_ON] {
            assert_eq!(crate::rules::picked_auras(&mut reg(), &bearer, e), vec![aura.clone()], "{system} {faction} {aura}: picks at {e}");
            if e < first {
                continue;
            }
            for (who, p) in [("bearer", &bearer), ("picked", &picked)] {
                let s = UnitStatic::build_for(&mut reg(), p, e);
                assert_eq!(phases(&s, base), want, "{system} {faction} {aura}: the {who} gets {base} in its own phase only at {e}");
            }
        }
    }
}

/// The bare carrier's rows follow the same 189 reading: "Rending when Shooting" stops rending in melee, and "Unstoppable
/// when Shooting" is the full Unstoppable on the shooting profiles (no longer the Regeneration-only Lacerate row) and
/// still names its Regeneration line. At 188 both replay their stored reading.
#[test]
fn a_bare_when_shooting_carrier_keeps_shooting_scope_and_full_unstoppable_from_189() {
    for system in ["gff", "aofs"] {
        let rend = unit(system, "", &["Rending when Shooting"]);
        assert_eq!(phases(&UnitStatic::build_for(&mut reg(), &rend, E - 1), "Rending when Shooting"), (true, true), "{system}: 188 replays");
        let unst = unit(system, "", &["Unstoppable when Shooting"]);
        let old = UnitStatic::build_for(&mut reg(), &unst, E - 1);
        assert_eq!((old.shoot[0].unstoppable, old.shoot[0].bypass_regen), (false, true), "{system}: 188 reads Regeneration only");
        for e in [E, ALL_ON] {
            assert_eq!(phases(&UnitStatic::build_for(&mut reg(), &rend, e), "Rending when Shooting"), (true, false), "{system} at {e}");
            let s = UnitStatic::build_for(&mut reg(), &unst, e);
            assert_eq!(phases(&s, "Unstoppable when Shooting"), (true, false), "{system}: full Unstoppable when shooting at {e}");
            assert_eq!(s.shoot[0].regen_unit_arm.as_deref(), Some("Unstoppable when Shooting"), "{system}: the Regeneration line at {e}");
        }
    }
}
