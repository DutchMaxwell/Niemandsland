//! `PENDING_EPOCH_AURA_PICKS_BEFORE_DEPLOYMENT`: a picking skirmish aura picks before the first unit deploys - the
//! highest-cost friendly units without the grant, up to the row's picks, ties by key.
use super::*;
use crate::acts::PENDING_EPOCH_AURA_PICKS_BEFORE_DEPLOYMENT as E;
use crate::rules::{deployment_aura_picks, PickUnit};

/// (bearer, aura, picks) of each pre-deployment pick.
type Picks = Vec<(String, String, Vec<String>)>;

const OLD: u32 = E - 1;
const _: () = assert!(E > crate::acts::CURRENT_RULES_EPOCH);

fn unit(key: &str, player: i64, cost: i64, rules: &[&str]) -> PickUnit {
    PickUnit { key: key.into(), name: format!("Unit {key}"), player, cost, rules: rules.iter().map(|r| r.to_string()).collect() }
}

fn picks(system: &str, faction: &str, units: &[PickUnit], epoch: u32) -> Picks {
    deployment_aura_picks(&mut Registries::new(&repo_root()), system, faction, units, epoch)
        .into_iter().map(|p| (p.bearer, p.aura, p.picks)).collect()
}

/// The bearer's unit, a cheap and two dear friendly units, one that already carries the grant, and an enemy.
fn table(aura: &str, grant: &str) -> Vec<PickUnit> {
    vec![
        unit("u0", 1, 90, &[aura, "Hero"]),
        unit("u1", 1, 50, &[]),
        unit("u2", 1, 200, &[]),
        unit("u3", 1, 300, &[grant]),
        unit("u4", 1, 200, &[]),
        unit("u5", 2, 900, &[]),
    ]
}

#[test]
fn a_deployment_aura_picks_the_dearest_friendly_units_before_deployment() {
    for (system, faction, aura, grant) in [
        ("gff", "dwarf_guilds", "Infiltrate Aura", "Infiltrate"),
        ("aofs", "vampiric_undead", "Ambush Aura", "Ambush"),
    ] {
        let t = table(aura, grant);
        assert!(picks(system, faction, &t, OLD).is_empty(), "{system}/{faction} {aura} picks before deployment at {OLD}");
        assert_eq!(picks(system, faction, &t, E), vec![("u0".to_string(), aura.to_string(), vec!["u2".to_string(), "u4".to_string()])],
            "{system}/{faction} {aura} at {E}: the two dearest friendly units without {grant}, ties by key");
    }
}

/// The battle-log line names the bearer, the rule and the picks.
#[test]
fn the_pre_deployment_pick_says_who_it_reaches() {
    let got = deployment_aura_picks(&mut Registries::new(&repo_root()), "gff", "dwarf_guilds", &table("Infiltrate Aura", "Infiltrate"), E);
    assert_eq!(got.iter().map(|p| p.line.as_str()).collect::<Vec<_>>(),
        vec!["Infiltrate: Unit u0's Infiltrate Aura also reaches Unit u2 and Unit u4 (picked before deployment)"]);
}

/// Every picking aura picks before deployment by the same rule (not only the deployment grants); a book whose auras do
/// not pick has none.
#[test]
fn every_picking_aura_picks_before_deployment() {
    let t = table("Bravery Aura", "Bravery");
    assert!(picks("gff", "battle_brothers", &t, OLD).is_empty(), "Bravery Aura picks at deployment end at {OLD}");
    assert_eq!(picks("gff", "battle_brothers", &t, E), vec![("u0".to_string(), "Bravery Aura".to_string(), vec!["u2".to_string(), "u4".to_string()])]);
    assert!(picks("gf", "dwarf_guilds", &table("Infiltrate Aura", "Infiltrate"), E).is_empty(), "the gf book does not pick");
}

/// The card's case end to end in the core: at 197 the picked unit carries "Infiltrate (aura)" before it deploys and the
/// deployer's reserve claim sets it aside; at 196 nothing is picked before deployment, so it deploys on the table.
#[test]
fn a_unit_picked_by_infiltrate_aura_may_deploy_by_infiltrate_from_the_epoch() {
    let t = table("Infiltrate Aura", "Infiltrate");
    for (epoch, want) in [(OLD, false), (E, true)] {
        let got = picks("gff", "dwarf_guilds", &t, epoch);
        let granted = got.iter().any(|(_, _, keys)| keys.iter().any(|k| k == "u2"));
        let tpl = AMBUSH_FAMILY_HEADER
            .replace("\"special_rules\":[]", if granted { "\"special_rules\":[\"Infiltrate (aura)\"]" } else { "\"special_rules\":[]" })
            .replace("\"game_system\":\"gf\"", "\"game_system\":\"gff\"")
            .replace("\"faction_folder\":\"robot_legions\"", "\"faction_folder\":\"dwarf_guilds\"");
        let h = read_act_header(&tpl).expect("header parses");
        let claim = crate::deployment::reserve_claim(&mut Registries::new(&repo_root()), h.profiles.get("carrier").expect("carrier"), epoch);
        assert_eq!(claim.reserve, want, "the picked unit's reserve claim at {epoch}");
    }
}
