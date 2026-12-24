//! Army books 3.6.1: Enhanced Angelic Blessing keeps Angelic Blessing's 6+ non-spell
//! ignore always, dropping the activated-and-moved gate, and keeps the spell 2+ leg. The AoF / AoFS rows
//! carry the later edition from epoch 199; below 199 the old spell-only row and gate replay unchanged.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as GATE;
use crate::dice::{resolve_shooting_with_tray, Tray};
use crate::io::state_from_json_with_epoch;
use crate::sim::{ctx_live, ctx_of};
use crate::state::{ProfileCache, Profiles, State};
use std::rc::Rc;

const FIXTURE: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "host":{"unit_id":"host","name":"Battle Nuns","quality":4,
    "defense":5,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,
    "base_radius":0.016,"game_system":"SYSTEM","faction_folder":"kingdom_of_angels",
    "special_rules":HOST_RULES,"item_grants":[],
    "attached_hero_rules":HERO_RULES,"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Glaive","range":0,"attacks":1,"count":5,"ap":0,"rules":[]}]},
  "h1":{"unit_id":"h1","name":"High Angel","quality":3,
    "defense":4,"tough":6,"wounds_max":[6],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYSTEM","faction_folder":"kingdom_of_angels",
    "special_rules":HERO_RULE,"item_grants":[],"attached_hero_rules":[],
    "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;

fn rules_json(rules: &[&str]) -> String {
    format!("[{}]", rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(","))
}

struct Fixture {
    statics: Vec<UnitStatic>,
    state: State,
    host: usize,
}

fn fixture(system: &str, host_rules: &[&str], hero_rule: &[&str], epoch: u32) -> Fixture {
    let text = FIXTURE
        .replace("SYSTEM", system)
        .replace("HOST_RULES", &rules_json(host_rules))
        .replace("HERO_RULES", &format!("[{}]", rules_json(hero_rule)))
        .replace("HERO_RULE", &rules_json(hero_rule));
    let header = read_act_header(&text).expect("fixture header parses");
    let profiles: Rc<Profiles> = Rc::clone(&header.profiles);
    let mut reg = Registries::new(&repo_root());
    let statics: Vec<UnitStatic> = profiles
        .list
        .iter()
        .map(|p| UnitStatic::build_for(&mut reg, p, epoch))
        .collect();
    let state_text = r#"{"round":0,"rounds_total":1,"units":{
        "host":{"player":1,"alive":5,"attached":["h1"]},
        "h1":{"player":1,"alive":1,"attached_to":"host"}}}"#;
    let mut cache = ProfileCache::new(Rc::clone(&profiles));
    let mut roster_cache = None;
    let state = state_from_json_with_epoch(state_text, &mut cache, &mut roster_cache, epoch)
        .expect("fixture state parses");
    let host = state.roster.index["host"];
    Fixture { statics, state, host }
}

fn live(fx: &Fixture, epoch: u32) -> Ctx {
    let us = &fx.statics[fx.state.roster.profile[fx.host]];
    ctx_live(ctx_of(us, &fx.state, fx.host), &fx.statics, &fx.state, fx.host, false, epoch)
}

fn grant_enhanced(st: &mut State, host: usize) {
    st.buffs[host].push(crate::mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
        move_mod: 0, range_in: 0,
        grants_rule: Rc::from("Enhanced Angelic Blessing"),
        scope: Rc::from(""), model: false, attackers: false, once: true, game: false, name: Rc::from(""),
    });
}

#[test]
fn enhanced_angelic_blessing_row_drops_the_gate_from_199_in_aof_and_aofs() {
    for system in ["aof", "aofs"] {
        let fx = fixture(system, &["Angelic Blessing", "Enhanced Angelic Blessing"], &["Hero"], GATE);
        let c = &fx.statics[0].ctx;
        assert_eq!(
            (c.regen_target, c.regen_target_spell, c.regen_gate_over_in, c.regen_gate_charge_in),
            (6, 2, 0.0, 0.0),
            "{system}: most models (5 of 6) have Angelic Blessing, Enhanced drops the gate"
        );
        assert!(!c.regen_gate_unmoved, "{system}: no unmoved gate at 199");

        let old = fixture(system, &["Angelic Blessing", "Enhanced Angelic Blessing"], &["Hero"], GATE - 1);
        let old = &old.statics[0].ctx;
        assert_eq!((old.regen_target, old.regen_target_spell), (6, 2), "{system} at 198");
        assert!(
            old.regen_gate_over_in > 0.0 && old.regen_gate_charge_in > 0.0 && old.regen_gate_unmoved,
            "{system} at 198 keeps the 3.6.1 unmoved gate"
        );
    }
}

#[test]
fn a_live_enhanced_angelic_blessing_grant_ignores_on_6_after_moving_from_199() {
    for system in ["aof", "aofs"] {
        let mut fx = fixture(system, &["Angelic Blessing"], &["Angelic Blessing"], GATE);
        grant_enhanced(&mut fx.state, fx.host);
        fx.state.round = 2;
        fx.state.moved_round[fx.host] = 2;
        fx.state.act_moved_round[fx.host] = 2;

        let old = live(&fx, GATE - 1);
        assert!(
            old.regen_gate_unmoved && old.regen_gate_over_in > 0.0 && old.regen_gap_shut(3.0, old.regen_gate_over_in),
            "{system} at 198: the live grant only folds the spell leg, moved still shuts the 6+"
        );
        let att = Ctx { quality: 2, ..Default::default() };
        let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 64, count: 1, ..Default::default() }];
        let old_out = resolve_shooting_with_tray(&rifle, &[0], &[64], &att, &old, 3.0, &mut Tray::seeded(5));
        assert!(
            old_out.rolls.iter().all(|r| !(r.kind == "attack" && r.target == 6)),
            "{system} at 198: no 6+ ignore die after moving: {:?}", old_out.rolls
        );
        assert!(old_out.log.iter().any(|l| l.contains("no 6+ ignore")), "{system} at 198 logs the refusal: {:?}", old_out.log);

        let now = live(&fx, GATE);
        assert_eq!(
            (now.regen_target, now.regen_target_spell, now.regen_gate_over_in, now.regen_gate_charge_in),
            (6, 2, 0.0, 0.0),
            "{system} at 199: live Enhanced Angelic Blessing drops the gate"
        );
        assert!(!now.regen_gate_unmoved, "{system} at 199: no unmoved gate");
        let out = resolve_shooting_with_tray(&rifle, &[0], &[64], &att, &now, 3.0, &mut Tray::seeded(5));
        assert!(
            out.rolls.iter().any(|r| r.kind == "attack" && r.target == 6),
            "{system} at 199: the moved unit still rolls the 6+ ignore: {:?}", out.rolls
        );
        assert!(out.log.iter().all(|l| !l.contains("no 6+ ignore")), "{system} at 199: no refusal line: {:?}", out.log);
        let mut replay = Tray::supplied(out.rolls.iter().map(|r| r.faces.clone()).collect());
        let replayed = resolve_shooting_with_tray(&rifle, &[0], &[64], &att, &now, 3.0, &mut replay);
        assert_eq!(replayed.wounds, out.wounds, "{system} at 199: supplied tray replays the seeded result");
        let said: Vec<String> = replay.all_lines().into_iter().map(|l| l.text).collect();
        assert!(said.iter().any(|l| l.contains("Angelic Blessing")), "{system} at 199 names the rule: {said:?}");
    }
}

fn regen_tuple(c: &Ctx) -> (i64, i64, f64, f64, bool) {
    (c.regen_target, c.regen_target_spell, c.regen_gate_over_in, c.regen_gate_charge_in, c.regen_gate_unmoved)
}

#[test]
fn a_live_enhanced_angelic_blessing_grant_needs_angelic_blessing_majority_from_199() {
    for system in ["aof", "aofs"] {
        for (label, host_rules, hero_rule) in [
            ("no Angelic Blessing", &["Hero"][..], &["Hero"][..]),
            ("only the joined Hero has it", &["Hero"][..], &["Angelic Blessing"][..]),
        ] {
            let base = fixture(system, host_rules, hero_rule, GATE);
            let before = regen_tuple(&live(&base, GATE));
            let mut fx = fixture(system, host_rules, hero_rule, GATE);
            grant_enhanced(&mut fx.state, fx.host);
            let c = live(&fx, GATE);
            assert_eq!(regen_tuple(&c), before, "{system} at 199: {label}: the grant changes nothing");
            assert_eq!((c.regen_target, c.regen_target_spell), (0, 0), "{system} at 199: {label}: no ignore leg");
            let old = live(&fx, GATE - 1);
            assert_eq!(
                (old.regen_target, old.regen_target_spell), (0, 2),
                "{system} at 198: {label}: the spell leg stays unchanged"
            );
        }
        let mut fx = fixture(system, &["Angelic Blessing"], &["Hero"], GATE);
        grant_enhanced(&mut fx.state, fx.host);
        let c = live(&fx, GATE);
        assert_eq!(
            (c.regen_target, c.regen_target_spell, c.regen_gate_over_in, c.regen_gate_charge_in),
            (6, 2, 0.0, 0.0),
            "{system} at 199: most models carry Angelic Blessing even when the hero does not"
        );
        assert!(!c.regen_gate_unmoved, "{system} at 199: the grant drops the unmoved gate for a majority");
    }
}

#[test]
fn trace_child() {
    let Ok(case) = std::env::var("NML_TRACE_CASE") else { return };
    let (host_rules, hero_rule) = match case.as_str() {
        "no-majority" => (&["Hero"][..], &["Hero"][..]),
        "hero-only" => (&["Hero"][..], &["Angelic Blessing"][..]),
        "majority" => (&["Angelic Blessing"][..], &["Hero"][..]),
        other => panic!("unknown trace case {other}"),
    };
    let mut fx = fixture("aof", host_rules, hero_rule, GATE);
    grant_enhanced(&mut fx.state, fx.host);
    let _ = live(&fx, GATE);
}

fn run_trace_child(case: &str) -> String {
    let exe = std::env::current_exe().expect("test binary path");
    let out = std::process::Command::new(exe)
        .arg("--exact")
        .arg("unit::tests::enhanced_angelic_blessing_199::trace_child")
        .arg("--nocapture")
        .env("NML_TRACE_RULES", "1")
        .env("NML_TRACE_CASE", case)
        .output()
        .expect("spawn the trace child");
    let stderr = String::from_utf8_lossy(&out.stderr).into_owned();
    assert!(out.status.success(), "trace child '{case}' failed: {stderr}");
    stderr
}

fn decline_lines(stderr: &str) -> usize {
    stderr.lines().filter(|l| {
        l.contains("[regen-boost-live] Enhanced Angelic Blessing") && l.contains("declined")
    }).count()
}

#[test]
fn a_declined_live_grant_writes_one_log_line() {
    for case in ["no-majority", "hero-only"] {
        let stderr = run_trace_child(case);
        assert_eq!(decline_lines(&stderr), 1, "{case}: exactly one decline line:\n{stderr}");
    }
    let stderr = run_trace_child("majority");
    assert_eq!(decline_lines(&stderr), 0, "majority: no decline line:\n{stderr}");
}

/// RED: from epoch 73 on the live "most models" fold read this rule by name, so a unit that carries it without Angelic
/// Blessing got the ignore back below 199. A game recorded before must keep what the unit's own profile says.
#[test]
fn a_carried_enhanced_angelic_blessing_changes_no_live_reading_below_199() {
    for system in ["gf", "gff", "aof", "aofs"] {
        for (host, hero) in [(vec!["Enhanced Angelic Blessing"], "Hero"), (vec!["Enhanced Angelic Blessing (spell)"], "Enhanced Angelic Blessing (spell)")] {
            for epoch in [181, GATE - 1] {
                let fx = fixture(system, &host, &[hero], epoch);
                let (own, now) = (fx.statics[0].ctx, live(&fx, epoch));
                assert_eq!((now.regeneration, regen_tuple(&now)), (own.regeneration, regen_tuple(&own)), "{system} at {epoch}: {host:?}, hero {hero}");
            }
        }
    }
    let fx = fixture("aof", &["Enhanced Angelic Blessing"], &["Hero"], GATE);
    assert!(live(&fx, GATE).regeneration, "from 199 most models are enough");
}

fn ignore_reading(c: &Ctx) -> String {
    format!("{:?} {:?} {:?} {:?} {:?}", regen_tuple(c), c.regen_groups, c.regen_names, c.regen_gated, c.regen_open_name)
}

/// The names with a distance gate hold this rule without a gate on the epoch. That is harmless: its row before 199 has no
/// target to ignore a wound on, so beside the unit's other rules the borrowed form says nothing. From 199 it opens the gate.
#[test]
fn a_borrowed_enhanced_angelic_blessing_reads_like_angelic_blessing_alone_below_199() {
    for system in ["aof", "aofs"] {
        for own in [&["Angelic Blessing"][..], &["Angelic Blessing", "Regeneration"]] {
            let read = |borrowed: bool, epoch| {
                let mut rules = own.to_vec();
                if borrowed { rules.push("Enhanced Angelic Blessing (spell)"); }
                ignore_reading(&fixture(system, &rules, &rules, epoch).statics[0].ctx)
            };
            for epoch in [181, GATE - 1] {
                assert_eq!(read(true, epoch), read(false, epoch), "{system} at {epoch}: {own:?}");
            }
            assert_ne!(read(true, GATE), read(false, GATE), "{system} from 199: {own:?}");
        }
    }
}

/// RED: a unit whose gate is off kept its "unmoved" flag before 199; no die reads it without a gate, but a recorded game
/// rebuilds the same reading.
#[test]
fn the_unmoved_flag_without_a_gate_is_kept_below_199() {
    for system in ["gf", "gff"] {
        let read = |epoch| {
            let text = FIXTURE.replace("SYSTEM", system).replace("kingdom_of_angels", "knight_brothers")
                .replace("HOST_RULES", &rules_json(&["Knightborn", "Enhanced Knightborn"])).replace("HERO_RULES", "[]").replace("HERO_RULE", "[]");
            let header = read_act_header(&text).expect("fixture header parses");
            let c = UnitStatic::build_for(&mut Registries::new(&repo_root()), &header.profiles.list[0], epoch).ctx;
            (c.regen_gate_over_in, c.regen_gate_charge_in, c.regen_gate_unmoved)
        };
        assert_eq!([read(181), read(GATE - 1), read(GATE)], [(0.0, 0.0, true), (0.0, 0.0, true), (0.0, 0.0, false)], "{system}");
    }
}
