//! Every aura whose granted rule carries a phase qualifier ("<Y> when Shooting Aura", "<Y> in Melee Aura") gives it in
//! that phase only (army books 3.6.1: "when shooting" / "in melee" is the rule's printed scope). The sweep builds, for
//! every such row of every map, the bearer's unit (`<X> Aura`) and, in the skirmish books, a picked recipient
//! (`<X> (aura)`), each with a rifle and a blade, and compares the OTHER phase's weapon profiles with the same unit
//! without the aura: a "when Shooting" aura must not change a melee profile, an "in Melee" aura no shooting profile.
//! `PENDING_EPOCH_GRANT_SCOPE` (198) scoped AoF: Skirmish Outskirt Raiders Surge when Shooting Aura; below 198 its
//! unscoped walk replays unchanged, which the sweep pins as the one row that leaks below 198.
use super::*;
use crate::acts::PENDING_EPOCH_GRANT_SCOPE as SCOPE;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as PICKS;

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

/// The profile `build` builds.
fn build_profile(system: &str, faction: &str, rules: &[&str]) -> Profile {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
        .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
    read_act_header(&tpl).expect("carrier header parses").profiles.get("carrier").expect("carrier").clone()
}

/// Every (system, faction, aura, melee) with a phase-qualified aura row; `melee` = the rule is "in Melee".
fn qualified_rows() -> Vec<(String, String, String, bool)> {
    let mut out = Vec::new();
    for system in ["gf", "gff", "aof", "aofs", "aofr"] {
        let text = std::fs::read_to_string(format!("{}/assets/solo/rules_mechanics_{system}.json", repo_root())).expect("map");
        let map: serde_json::Value = serde_json::from_str(&text).expect("map parses");
        let factions = map["factions"].as_object().expect("factions");
        for (faction, rows) in factions {
            for name in rows.as_object().expect("rows").keys() {
                let Some(x) = name.strip_suffix(" Aura") else { continue };
                if x.ends_with(" when Shooting") || x.ends_with(" in Melee") {
                    out.push((system.to_string(), faction.clone(), name.clone(), x.ends_with(" in Melee")));
                }
            }
        }
    }
    out
}

/// The rows whose aura changes the other phase's weapon profiles at `epoch` (bearer, and recipient in the skirmish books).
fn leaks(epoch: u32) -> Vec<String> {
    let other = |u: &UnitStatic, melee: bool| format!("{:?}", if melee { &u.shoot } else { &u.melee });
    let mut out = Vec::new();
    for (system, faction, aura, melee) in qualified_rows() {
        let plain = other(&build(&system, &faction, &["Hero"], epoch), melee);
        if other(&build(&system, &faction, &[&aura, "Hero"], epoch), melee) != plain {
            out.push(format!("{system}/{faction} {aura} (bearer)"));
        }
        // A recipient exists only where the bearer really picks at this epoch (`rules::picked_auras`).
        let bearer = build_profile(&system, &faction, &[&aura, "Hero"]);
        if crate::rules::picked_auras(&mut Registries::new(&repo_root()), &bearer, epoch).contains(&aura) {
            let grant = format!("{}{}", aura.strip_suffix(" Aura").expect("aura"), crate::rules::AURA_GRANT_MARK);
            if other(&build(&system, &faction, &[&grant, "Hero"], epoch), melee) != plain {
                out.push(format!("{system}/{faction} {aura} (picked recipient)"));
            }
        }
    }
    out
}

#[test]
fn a_qualified_aura_reaches_its_own_phase_only_from_the_scope_epoch() {
    assert!(qualified_rows().len() > 100, "the sweep found {} rows", qualified_rows().len());
    let now = leaks(SCOPE);
    assert!(now.is_empty(), "{} leak at {SCOPE}:\n{}", now.len(), now.join("\n"));
    assert!(leaks(u32::MAX).is_empty(), "a row leaks with every pending epoch on");
}

/// Below the scope epoch the recorded walk replays: the one unscoped row is Outskirt Raiders' Surge when Shooting Aura.
/// From the picking epoch its bearer also picks (the row's next edition), so its picked unit carries the same unscoped
/// read until the scope epoch; 189 and 198 release together.
#[test]
fn below_the_scope_epoch_only_the_recorded_surge_row_leaks() {
    let bearer = "aofs/outskirt_raiders Surge when Shooting Aura (bearer)";
    let picked = "aofs/outskirt_raiders Surge when Shooting Aura (picked recipient)";
    assert_eq!(leaks(PICKS - 1), [bearer], "leaks at {}", PICKS - 1);
    for epoch in [PICKS, SCOPE - 1] {
        assert_eq!(leaks(epoch), [bearer, picked], "leaks at {epoch}");
    }
}

/// The held Surge when Shooting Aura row picks from the picking epoch: the picked unit's shooting weapons get Surge, and
/// from the scope epoch its melee weapons do not.
#[test]
fn the_surge_when_shooting_aura_reaches_a_picked_unit_when_shooting() {
    let (system, faction, aura) = ("aofs", "outskirt_raiders", "Surge when Shooting Aura");
    let rows = vec![("bearer".to_string(), 1, true, [0.0, 0.0]), ("friend".to_string(), 1, true, [3.0, 0.0])];
    let friend = |epoch: u32| {
        let bearer = build_profile(system, faction, &[aura, "Hero"]);
        let mut granted = Vec::new();
        for a in crate::rules::picked_auras(&mut Registries::new(&repo_root()), &bearer, epoch) {
            let picks = crate::unit::battle_aura_picks("bearer", &a, Vec::new(), 1, [0.0, 0.0], &rows, |_, _| false);
            if picks.add.iter().any(|k| k == "friend") {
                granted.push(picks.grant);
            }
        }
        let rules: Vec<&str> = granted.iter().map(String::as_str).collect();
        let u = build(system, faction, &rules, epoch);
        (u.shoot.iter().any(|p| p.surge), u.melee.iter().any(|p| p.surge))
    };
    assert_eq!(friend(PICKS - 1), (false, false), "no pick below {PICKS}");
    assert!(friend(PICKS).0, "the picked unit shoots with Surge at {PICKS}");
    assert_eq!(friend(SCOPE), (true, false), "the picked unit's Surge is shooting only at {SCOPE}");
}
