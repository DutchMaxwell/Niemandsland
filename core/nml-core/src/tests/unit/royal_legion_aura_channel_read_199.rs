//! Epoch 199 board-less range read: an Aura Channel grant must reach
//! `royal_legion_range_in` the same way it reaches the static build, from 199 only.
use super::*;
use crate::acts::read_act_header;

const NEW: u32 = 199;
const OLD: u32 = 198;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
      {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

fn profile(system: &str, faction: &str, rule: &str) -> Profile {
    let tpl = HEADER
        .replace("SYS", system)
        .replace("FAC", faction)
        .replace("RULES", &format!("\"{rule}\""));
    let header = read_act_header(&tpl).expect("header parses");
    header.profiles.get("carrier").expect("carrier").clone()
}

fn read_and_static(system: &str, faction: &str, rule: &str, epoch: u32) -> (f64, f64) {
    let p = profile(system, faction, rule);
    let mut reg = Registries::new(&repo_root());
    let read = royal_legion_range_in(&mut reg, &p, epoch);
    let mut reg = Registries::new(&repo_root());
    let stamp = UnitStatic::build_for(&mut reg, &p, epoch).royal_legion_range_in;
    (read, stamp)
}

#[test]
fn aofs_enhanced_royal_legion_aura_reaches_the_boardless_read_from_199() {
    let (read, stamp) = read_and_static("aofs", "mummified_undead", "Enhanced Royal Legion Aura", NEW);
    assert_eq!((read, stamp), (8.0, 8.0), "the Aura Channel grants Enhanced Royal Legion (8\")");
    let (read, stamp) = read_and_static("aofs", "mummified_undead", "Enhanced Royal Legion Aura", OLD);
    assert_eq!((read, stamp), (4.0, 4.0), "below 199 the row is a direct Royal Legion (4\")");
}

#[test]
fn an_older_aura_channel_row_keeps_its_below_199_read_and_follows_the_stamp_from_199() {
    let (read, stamp) = read_and_static("gf", "alien_hives", "Increased Shooting Range Aura", NEW);
    assert_eq!((read, stamp), (6.0, 6.0), "the 3.5.3 Aura Channel grants Increased Shooting Range (6\")");
    let (read, stamp) = read_and_static("gf", "alien_hives", "Increased Shooting Range Aura", OLD);
    assert_eq!((read, stamp), (0.0, 6.0), "below 199 the recorded boardless read stays as it was");
}
