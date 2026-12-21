//! Skirmish auras on their own primitive, Bane family (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`). GF: Firefight and AoF:
//! Skirmish v3.6.1 army books, every "<X> Aura": the bearer's unit and up to 2 friendly units picked before the start of
//! the game get X. These Bane in Melee Aura and Bane when Shooting Aura rows were bearer-only, so no unit was picked and no
//! other unit's weapons got Bane. From the epoch each row's next edition picks: a picked unit's melee (Bane in Melee) or
//! shooting (Bane when Shooting) weapons get Bane, the bearer's unit is not counted twice, and below the epoch nothing
//! changes.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

const OLD: u32 = E - 1;

/// The 33 rows (system, faction, aura) of the family.
const ROWS: [(&str, &str, &str); 33] = [
    ("aofs", "deep_sea_elves", "Bane in Melee Aura"),
    ("aofs", "eternal_wardens", "Bane when Shooting Aura"),
    ("aofs", "merchant_unions", "Bane in Melee Aura"),
    ("aofs", "mummified_undead", "Bane in Melee Aura"),
    ("aofs", "ossified_undead", "Bane in Melee Aura"),
    ("aofs", "ratmen", "Bane in Melee Aura"),
    ("aofs", "ratmen", "Bane when Shooting Aura"),
    ("gff", "badland_nomads", "Bane when Shooting Aura"),
    ("gff", "battle_brothers", "Bane in Melee Aura"),
    ("gff", "battle_brothers", "Bane when Shooting Aura"),
    ("gff", "blood_brothers", "Bane in Melee Aura"),
    ("gff", "blood_brothers", "Bane when Shooting Aura"),
    ("gff", "blood_prime_brothers", "Bane in Melee Aura"),
    ("gff", "blood_prime_brothers", "Bane when Shooting Aura"),
    ("gff", "dark_brothers", "Bane in Melee Aura"),
    ("gff", "dark_brothers", "Bane when Shooting Aura"),
    ("gff", "dark_prime_brothers", "Bane in Melee Aura"),
    ("gff", "dark_prime_brothers", "Bane when Shooting Aura"),
    ("gff", "knight_brothers", "Bane in Melee Aura"),
    ("gff", "knight_brothers", "Bane when Shooting Aura"),
    ("gff", "knight_prime_brothers", "Bane in Melee Aura"),
    ("gff", "knight_prime_brothers", "Bane when Shooting Aura"),
    ("gff", "prime_brothers", "Bane in Melee Aura"),
    ("gff", "prime_brothers", "Bane when Shooting Aura"),
    ("gff", "rebel_guerrillas", "Bane when Shooting Aura"),
    ("gff", "watch_brothers", "Bane in Melee Aura"),
    ("gff", "watch_brothers", "Bane when Shooting Aura"),
    ("gff", "watch_prime_brothers", "Bane in Melee Aura"),
    ("gff", "watch_prime_brothers", "Bane when Shooting Aura"),
    ("gff", "wolf_brothers", "Bane in Melee Aura"),
    ("gff", "wolf_brothers", "Bane when Shooting Aura"),
    ("gff", "wolf_prime_brothers", "Bane in Melee Aura"),
    ("gff", "wolf_prime_brothers", "Bane when Shooting Aura"),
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
    let printed = format!("\"{aura}\",\"Hero\"");
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""));
    let header = read_act_header(&tpl).expect("bearer header parses");
    let bearer = header.profiles.get("carrier").expect("carrier");
    let rows = vec![("bearer".to_string(), 1, true, [0.0, 0.0]), ("friend".to_string(), 1, true, [3.0, 0.0])];
    let mut granted = Vec::new();
    for a in crate::rules::picked_auras(&mut Registries::new(&repo_root()), bearer, epoch) {
        let picks = crate::unit::battle_aura_picks("bearer", &a, Vec::new(), 1, [0.0, 0.0], &rows, |_, _| false);
        if picks.add.iter().any(|k| k == "friend") {
            granted.push(picks.grant);
        }
    }
    let rules: Vec<&str> = granted.iter().map(String::as_str).collect();
    build(system, faction, &rules, epoch)
}

/// (melee weapons with Bane, shooting weapons with Bane) of a unit.
fn banes(u: &UnitStatic) -> (bool, bool) {
    (u.melee.iter().any(|p| p.bane), u.shoot.iter().any(|p| p.bane))
}

#[test]
fn a_picked_unit_gets_bane_from_the_epoch() {
    for (system, faction, aura) in ROWS {
        let want = if aura == "Bane in Melee Aura" { (true, false) } else { (false, true) };
        assert_eq!(banes(&picked_friend(system, faction, aura, OLD)), (false, false), "{system}/{faction} {aura}: a unit near the bearer has Bane at {OLD}");
        assert_eq!(banes(&picked_friend(system, faction, aura, E)), want, "{system}/{faction} {aura}: the picked unit's weapons at {E}");
    }
}

/// From the epoch the import also stamps the bare X on the bearer (it expands the row): the bearer's unit builds as it
/// did with the aura alone.
#[test]
fn the_bane_aura_bearer_is_not_counted_twice() {
    for (system, faction, aura) in ROWS {
        let x = aura.strip_suffix(" Aura").expect("an aura");
        let built = |rules: &[&str], e: u32| format!("{:?}", build(system, faction, rules, e)).replace(&format!("rules_epoch: {e}"), "rules_epoch: _");
        assert_eq!(built(&[aura, x, "Hero"], E), built(&[aura, "Hero"], OLD), "{system}/{faction} {aura} bearer at {E}");
    }
}
