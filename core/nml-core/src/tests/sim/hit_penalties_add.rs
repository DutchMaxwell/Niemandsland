//! Army books 3.6.1: only several instances of the SAME rule do not stack, so two different rules of one unit that each give
//! enemies -1 to hit give -2 (Machine-Fog + Stealth, Entrenched + Stealth, Grounded Evasion + Machine-Fog / Gloom-Mist,
//! Dodge + Melee Evasion, Evasive + Melee Evasion). Read through the real registries. RED below the gate: one -1.
use super::*;
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use crate::acts::read_act_header;
use crate::dice::resolve_shooting_with_tray;

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let list = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let header = read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{"c":{{"unit_id":"c","name":"Def","quality":4,
        "defense":4,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,"base_radius":0.016,"game_system":"{system}",
        "faction_folder":"{faction}","special_rules":[{list}],"item_grants":[],"attached_hero_rules":[],
        "move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}}}}}"#)).expect("header");
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    UnitStatic::build_for(&mut crate::rules::Registries::new(&root), header.profiles.get("c").expect("c"), epoch)
}

/// The to-hit target of a Quality 4 shot from `dist_in` at an unmoved carrier near terrain.
fn shot_at(us: &UnitStatic, dist_in: f64) -> i64 {
    let mut def = Ctx { moved_round: 1, act_moved_round: 1, round: 2, near_terrain: true, ..us.ctx };
    def.fold_stealth_alias_unmoved();
    let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 10, count: 1, ..Default::default() }];
    let att = Ctx { quality: 4, ..Default::default() };
    resolve_shooting_with_tray(&rifle, &[0], &[10], &att, &def, dist_in, &mut Tray::seeded(3)).rolls[0].target
}

/// The to-hit target of a Quality 4 charge from 7 in at the carrier.
fn charge_at(us: &UnitStatic) -> i64 {
    let (mut statics, mut st) = two_unit_melee(3, 5, 1);
    statics[1].ctx = Ctx { quality: 4, defense: 4, tough: 1, models: 5, ..us.ctx };
    st.round = 2;
    let mut shot = ShootResult::default();
    let mut tray = Tray::supplied((0..24).map(|_| vec![1u8; 24]).collect());
    strike_phase(&statics, &mut st, 0, 1, true, 7.0, exact_seams(), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
    shot.rolls.iter().find(|r| r.kind == "attack").expect("a strike").target
}

#[test]
fn measure() {
    let e = CURRENT_RULES_EPOCH;
    for (sys, fac, rules, dist) in [
        ("gf", "machine_cults", &["Machine-Fog"][..], 12.0), ("gf", "machine_cults", &["Machine-Fog", "Stealth"], 12.0), ("gf", "machine_cults", &["Machine-Fog", "Stealth"], 6.0),
        ("gf", "human_defense_force", &["Entrenched"], 14.0), ("gf", "human_defense_force", &["Entrenched", "Stealth"], 14.0),
        ("gf", "machine_cults", &["Grounded Evasion"], 12.0), ("gf", "machine_cults", &["Grounded Evasion", "Machine-Fog"], 12.0),
        ("aofs", "hidden_syndicates", &["Grounded Evasion", "Gloom-Mist"], 12.0), ("aof", "wood_elves", &["Dodge"], 12.0), ("aof", "wood_elves", &["Dodge", "Melee Evasion"], 12.0),
        ("gf", "ratmen_clans", &["Evasive"], 12.0), ("gf", "ratmen_clans", &["Evasive", "Melee Evasion"], 12.0), ("gf", "ratmen_clans", &["Evasive", "Stealth"], 12.0),
    ] {
        let us = carrier(sys, fac, rules, e);
        println!("MEASURE {sys} {fac} {rules:?}: shot from {dist} in {}+, charge {}+", shot_at(&us, dist), charge_at(&us));
    }
}
