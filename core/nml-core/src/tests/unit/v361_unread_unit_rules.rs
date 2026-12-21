//! Step 0 / `PENDING_EPOCH_V361_UNREAD_UNIT_RULES` (195):
//! 1. Brute Courage (`gff:brute_coalitions`, `aofs:brute_clans`; Battleborn primitive, recover_target 4):
//!    a Shaken unit where most models carry it rolls one die at the start of the round and stops being Shaken on 4+.
//! 2. Thrust in Melee (`gf:common`, `gf:voidspace_stalkers`, `gff:common`; Thrust primitive):
//!    every melee weapon of the model gets Thrust (+1 to hit and AP(+1) when charging); ranged weapons stay untouched.
use super::*;
use crate::dice::{resolve_melee_leg, Shooter, Tray};
use crate::io;
use crate::rng::GodotRng;
use crate::rollout::{battleborn_recovery_roll, round_start_refresh};
use crate::state::ProfileCache;

use crate::acts::PENDING_EPOCH_V361_UNREAD_UNIT_RULES as GATE;

fn build_unit(
    system: &str,
    faction: &str,
    rules: &[&str],
    items: &[&str],
    model_count: i64,
    heroes: &[&[&str]],
    epoch: u32,
) -> UnitStatic {
    let mut p: Profile = serde_json::from_str(
        r#"{"unit_id":"u","name":"Carrier","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016}"#,
    )
    .expect("profile");
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = rules.iter().map(|s| (*s).into()).collect();
    p.item_grants = items.iter().map(|s| (*s).into()).collect();
    p.model_count = model_count;
    p.attached_hero_rules = heroes
        .iter()
        .map(|h| h.iter().map(|s| (*s).into()).collect())
        .collect();
    p.weapons = vec![
        Weapon { name: "Rifle".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] },
        Weapon { name: "Blade".into(), range: 0.0, attacks: 2, count: 1, ap: 1, rules: vec!["AP(1)".into()] },
    ];
    let mut reg = Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, &p, epoch)
}

#[test]
fn brute_courage_stamps_recover_target_and_rolls_round_start_recovery_from_195() {
    for (system, faction) in [("gff", "brute_coalitions"), ("aofs", "brute_clans")] {
        let on = build_unit(system, faction, &["Brute Courage"], &[], 3, &[], GATE);
        assert_eq!(
            on.battleborn_recover_target, 4,
            "{system}/{faction}: Brute Courage must stamp recover_target 4 from 195"
        );
        let majority = build_unit(system, faction, &["Brute Courage"], &[], 2, &[&["Hero"]], GATE);
        assert_eq!(
            majority.battleborn_recover_target, 4,
            "{system}/{faction}: 2 of 3 models carry Brute Courage (strict majority)"
        );
        let tied = build_unit(system, faction, &["Brute Courage"], &[], 1, &[&["Hero"]], GATE);
        assert_eq!(
            tied.battleborn_recover_target, 0,
            "{system}/{faction}: 1 of 2 models is not most models"
        );
        let before = build_unit(system, faction, &["Brute Courage"], &[], 3, &[], GATE - 1);
        assert_eq!(
            before.battleborn_recover_target, 0,
            "{system}/{faction}: <=194 replays untouched"
        );
    }

    // End-to-end round-start recovery roll: seed 8 rolls 3 (stays Shaken), seed 1 rolls 4 (recovers).
    assert_eq!(GodotRng::new(8).randi_range(1, 6), 3);
    assert_eq!(GodotRng::new(1).randi_range(1, 6), 4);
    let header_json = r#"{"kind":"header","knobs":{},"profiles":{
      "p1_0_a":{"unit_id":"p1_0_a","name":"Brutes","quality":4,"defense":4,"tough":1,
        "wounds_max":[1,1,1],"model_count":3,"caster_value":0,"base_radius":0.016,
        "game_system":"gff","faction_folder":"brute_coalitions",
        "special_rules":["Brute Courage"],"item_grants":[],"attached_hero_rules":[],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
    let state_json = r#"{"round":2,"rounds_total":4,"scoring":"end","units":{
      "p1_0_a":{"player":1,"alive":3,"wounds":[1,1,1],"radii":[0.016,0.016,0.016],
        "positions":[[0.0,0.0,0.0],[0.04,0.0,0.0],[0.08,0.0,0.0]],"in_cover":false,
        "shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
        "aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,
        "wound_frac":0.0,"mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0}}}}"#;
    let run = |seed: i64, epoch: u32| -> bool {
        let header = read_act_header(header_json).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let mut st = io::state_from_json(state_json, &mut cache, &mut roster).expect("state");
        st.shaken[0] = true;
        let mut reg = Registries::new(&repo_root());
        let statics: Vec<UnitStatic> =
            st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
        round_start_refresh(&statics, &mut st, 0);
        battleborn_recovery_roll(&statics, &mut st, 0, &mut GodotRng::new(seed), true);
        st.shaken[0]
    };
    assert!(run(8, GATE), "face 3 misses Brute Courage 4+");
    assert!(!run(1, GATE), "face 4 recovers via Brute Courage 4+");
    assert!(run(1, GATE - 1), "below 195 Brute Courage does not roll recovery");
}

#[test]
fn brute_courage_trace_child() {
    let Ok(epoch_s) = std::env::var("NML_BRUTE_COURAGE_TRACE_EPOCH") else { return };
    let epoch: u32 = epoch_s.parse().expect("epoch");
    let header_json = r#"{"kind":"header","knobs":{},"profiles":{
      "p1_0_a":{"unit_id":"p1_0_a","name":"Brutes","quality":4,"defense":4,"tough":1,
        "wounds_max":[1,1,1],"model_count":3,"caster_value":0,"base_radius":0.016,
        "game_system":"gff","faction_folder":"brute_coalitions",
        "special_rules":["Brute Courage"],"item_grants":[],"attached_hero_rules":[],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;
    let state_json = r#"{"round":2,"rounds_total":4,"scoring":"end","units":{
      "p1_0_a":{"player":1,"alive":3,"wounds":[1,1,1],"radii":[0.016,0.016,0.016],
        "positions":[[0.0,0.0,0.0],[0.04,0.0,0.0],[0.08,0.0,0.0]],"in_cover":false,
        "shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,
        "aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,
        "wound_frac":0.0,"mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0}}}}"#;
    let header = read_act_header(header_json).expect("header");
    let mut cache = ProfileCache::new(header.profiles);
    let mut roster = None;
    let mut st = io::state_from_json(state_json, &mut cache, &mut roster).expect("state");
    st.shaken[0] = true;
    let mut reg = Registries::new(&repo_root());
    let statics: Vec<UnitStatic> =
        st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    round_start_refresh(&statics, &mut st, 0);
    battleborn_recovery_roll(&statics, &mut st, 0, &mut GodotRng::new(1), true);
}

#[test]
fn brute_courage_logs_a_trace_line_at_195_and_is_silent_at_194() {
    let exe = std::env::current_exe().expect("test binary path");
    let run_trace = |epoch: u32| {
        let out = std::process::Command::new(&exe)
            .arg("--exact")
            .arg("unit::tests::v361_unread_unit_rules::brute_courage_trace_child")
            .arg("--nocapture")
            .env("NML_TRACE_RULES", "1")
            .env("NML_BRUTE_COURAGE_TRACE_EPOCH", epoch.to_string())
            .output()
            .expect("spawn brute_courage_trace_child");
        assert!(out.status.success(), "child failed: {}", String::from_utf8_lossy(&out.stderr));
        String::from_utf8_lossy(&out.stderr).into_owned()
    };
    let on = run_trace(GATE);
    assert!(
        on.contains("[round-start] Brute Courage") && on.contains("stops being Shaken"),
        "expected Brute Courage rules-must-log trace at 195, got:\n{on}"
    );
    let off = run_trace(GATE - 1);
    assert!(
        !off.contains("Brute Courage") && !off.contains("[round-start]"),
        "expected no round-start recovery trace at 194, got:\n{off}"
    );
}

#[test]
fn thrust_in_melee_stamps_melee_profiles_and_applies_charge_bonuses_from_195() {
    for (system, faction) in [("gf", "voidspace_stalkers"), ("gf", "common"), ("gff", "common")] {
        for (rules, items) in [(&["Thrust in Melee"][..], &[][..]), (&[][..], &["Thrust in Melee"][..])] {
            let on = build_unit(system, faction, rules, items, 1, &[], GATE);
            assert!(
                on.melee[0].thrust,
                "{system}/{faction} rules={rules:?} items={items:?}: melee must get Thrust from 195"
            );
            assert!(
                !on.shoot[0].thrust,
                "{system}/{faction} rules={rules:?} items={items:?}: ranged weapon must not get Thrust"
            );
            let before = build_unit(system, faction, rules, items, 1, &[], GATE - 1);
            assert!(
                !before.melee[0].thrust,
                "{system}/{faction} rules={rules:?} items={items:?}: <=194 replays untouched"
            );
        }
    }

    // End-to-end melee strike: Quality 4+, AP(1) blade charging Defense 4+ -> hits on 3+, saves on 6+.
    let us = build_unit("gf", "voidspace_stalkers", &["Thrust in Melee"], &[], 1, &[], GATE);
    let att = Ctx { quality: 4, models: 1, rules_epoch: GATE, side: 1, ..Default::default() };
    let def = Ctx { defense: 4, models: 2, tough: 1, rules_epoch: GATE, side: 2, ..Default::default() };
    let striker = || Shooter { profiles: &us.melee, keep: &[0], attacks: &[2], att: &att, owner: "Stalker" };

    let mut tray_charge = Tray::supplied(vec![vec![3, 6], vec![1, 1]]);
    let charge = resolve_melee_leg(
        &[striker()], &def, "Foe", true, true, true, false, 6.0, false, false, true, true, true, &mut tray_charge,
    );
    let atk = charge.rolls.iter().find(|r| r.kind == "attack").expect("attack roll");
    assert_eq!(atk.target, 3, "charging with Thrust in Melee: Quality 4 -> 3+");
    let sav = charge.rolls.iter().find(|r| r.kind == "defense").expect("defense roll");
    assert_eq!(sav.target, 6, "charging with Thrust in Melee: Defense 4 + AP(1) + Thrust AP(+1) -> 6+");
    assert!(
        charge.log.iter().any(|l| l.contains("Thrust in Melee")),
        "rules-must-log engine line missing: {:?}",
        charge.log
    );
    assert!(
        tray_charge.all_lines().iter().any(|l| l.text.contains("Thrust in Melee")),
        "rules-must-log door line missing: {:?}",
        tray_charge.all_lines()
    );

    // Not charging: plain Quality 4+, plain AP(1) (Defense 4 -> 5+), no Thrust in Melee log line.
    let mut tray_idle = Tray::supplied(vec![vec![4, 1], vec![1]]);
    let idle = resolve_melee_leg(
        &[striker()], &def, "Foe", false, true, true, false, 0.0, false, false, true, true, true, &mut tray_idle,
    );
    let atk_i = idle.rolls.iter().find(|r| r.kind == "attack").expect("attack roll");
    assert_eq!(atk_i.target, 4, "not charging: plain Quality 4+");
    let sav_i = idle.rolls.iter().find(|r| r.kind == "defense").expect("defense roll");
    assert_eq!(sav_i.target, 5, "not charging: plain Defense 4 + AP(1) -> 5+");
    assert!(
        !idle.log.iter().any(|l| l.contains("Thrust in Melee")),
        "not charging must not log Thrust in Melee: {:?}",
        idle.log
    );
}
