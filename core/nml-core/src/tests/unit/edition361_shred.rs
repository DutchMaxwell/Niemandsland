//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Shred aliases (Violent, Warbound, Infected, Destroyer) add +1 wound per
//! unmodified Defense 1 only when the model shoots / charges the closest enemy (`Ctx::target_closest`), no longer by distance;
//! Enhanced Violent (new rows) fires always. RED: the `closest` rows removed -> the 110 stamp reads false; the dice gate
//! ignoring `shred_closest` -> the shot at another target still pays.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::dice::{resolve_shooting_with_tray, Tray};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &printed);
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

const CARRIERS: [(&str, &str, &str); 5] = [
    ("gf", "war_disciples", "Violent"), ("gf", "war_disciples", "Warbound"), ("gf", "infected_colonies", "Infected"),
    ("aof", "ogres", "Destroyer"), ("aof", "daemons_of_war", "Warbound"),
];

#[test]
fn from_361_the_shred_aliases_need_the_closest_enemy_and_not_below() {
    for (sys, fac, rule) in CARRIERS {
        let new = &carrier(sys, fac, &[rule], PENDING_EPOCH_EDITION_361).shoot[0];
        assert!(new.shred_alias && new.shred_closest, "{sys}/{fac} {rule} at 110");
        assert!(!carrier(sys, fac, &[rule], EPOCH_109_SKIRMISH_SHOT_MODS).shoot[0].shred_closest, "{sys}/{fac} {rule} at 109");
    }
}

#[test]
fn from_361_enhanced_violent_fires_at_any_target() {
    let p = &carrier("gf", "war_disciples", &["Violent", "Enhanced Violent"], PENDING_EPOCH_EDITION_361).shoot[0];
    assert!(p.shred_alias && p.shred_any_distance, "Enhanced Violent: always");
    assert!(!carrier("gf", "war_disciples", &["Violent", "Enhanced Violent"], EPOCH_109_SKIRMISH_SHOT_MODS).shoot[0].shred_any_distance,
        "109: Enhanced Violent had no row");
}

/// Does Violent's alias line say it fired, against the closest / another target? 40 hits always see a Defense 1.
fn violent_fires(closest: bool) -> bool {
    let mut p = carrier("gf", "war_disciples", &["Violent"], PENDING_EPOCH_EDITION_361).shoot[0].clone();
    (p.attacks, p.count) = (40, 1);
    let att = Ctx { quality: 2, target_closest: closest, rules_epoch: PENDING_EPOCH_EDITION_361, ..Default::default() };
    let def = Ctx { defense: 6, models: 40, tough: 1, ..Default::default() };
    let r = resolve_shooting_with_tray(&[p], &[0], &[40], &att, &def, 12.0, &mut Tray::seeded(5));
    r.log.iter().any(|l| l.contains("Violent: shot at the closest enemy"))
}

#[test]
fn from_361_violent_pays_only_against_the_closest_enemy() {
    assert_eq!((violent_fires(true), violent_fires(false)), (true, false));
}
