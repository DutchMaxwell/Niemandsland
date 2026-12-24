//! The table readers behind the spell doors: `table_matches` (`AiSpell.mods_for`, door `spell_mods_for`) against `matches`, the core's
//! recorded reading: equal where the table record can say the same thing, apart on the three arms the doc names.
//! Also the grant readers (`bridge_flag`, `table_grants_vs`, `table_grant_source`, `table_granted_rules`) and `spell::cast_target`.
use super::*;

fn rec(scope: &str, attackers: bool) -> TableMod {
    TableMod { scope: scope.into(), attackers, ..Default::default() }
}

fn live(r: &TableMod) -> LiveMod {
    LiveMod {
        hit_mod: r.hit_mod,
        casting_mod: r.casting_mod,
        morale_mod: r.morale_mod,
        ap_mod: 0,
        def_mod: r.def_mod,
        defense_mod: 0,
        move_mod: 0,
        range_in: r.range_in,
        grants_rule: Rc::from(r.grants_rule.as_str()),
        scope: Rc::from(r.scope.as_str()),
        model: false, attackers: r.attackers,
        once: true,
        game: false,
        name: Rc::from("x"),
    }
}

const ROLES: [&str; 9] = ["attacker_own", "vs_target", "defense", "casting", "morale", "range", "speed", "grant", "grant_vs"];

#[test]
fn the_table_reading_equals_the_core_reading_off_its_three_arms() {
    let mut n = 0;
    for scope in ["", "melee", "shooting", "charging", "attacking"] {
        for attackers in [false, true] {
            for knob in 0..7 {
                let mut r = rec(scope, attackers);
                match knob {
                    0 => r.hit_mod = -1,
                    1 => r.def_mod = 1,
                    2 => r.casting_mod = 2,
                    3 => r.morale_mod = 1,
                    4 => r.range_in = 6,
                    5 => r.grants_rule = "Furious".into(),
                    _ => {}
                }
                for name in ROLES.iter().filter(|n| **n != "speed") {
                    let role = table_role(name).expect("a table role");
                    for melee in [false, true] {
                        assert_eq!(table_matches(&r, role, melee, false), matches(&live(&r), role, melee), "{scope} {attackers} {knob} {name} {melee}");
                        n += 1;
                    }
                }
            }
        }
    }
    assert_eq!(n, 5 * 2 * 7 * 8 * 2);
}

#[test]
fn joined_spell_stamps_fold_each_scoped_record_and_clear_channels_independently() {
    let row = |a, b, r, scope| TableMod { advance_in: a, rush_in: b, range_in: r, ..rec(scope, false) };
    let mut group = vec![
        vec![row(2, 4, 6, ""), row(8, 8, 8, "melee")],
        vec![row(-2, -3, -6, "shooting"), row(9, 9, 9, "charging")],
    ];
    assert_eq!(spell_stamps(&group), SpellStamps { movement: Some((0, 1)), range: None });
    group[1].clear();
    assert_eq!(spell_stamps(&group), SpellStamps { movement: Some((2, 4)), range: Some(6) });
    group[1].push(row(-2, -4, -7, ""));
    assert_eq!(spell_stamps(&group), SpellStamps { movement: None, range: Some(-1) });
    group[1].push(row(0, 0, 1, ""));
    assert_eq!(spell_stamps(&group), SpellStamps { movement: None, range: None });
}

#[test]
fn defense_reads_def_mod_alone_and_speed_the_records_own_inches() {
    let mut r = rec("", false);
    assert!(!table_matches(&r, Role::Defense, false, false), "a table record without def_mod is no defense record");
    r.def_mod = -1;
    assert!(table_matches(&r, Role::Defense, false, false));
    let mut s = rec("", true);
    s.rush_in = -4;
    assert!(table_matches(&s, Role::Speed, false, false), "speed reads rush_in, whoever benefits");
    s.rush_in = 0;
    s.advance_in = 2;
    assert!(table_matches(&s, Role::Speed, true, false));
    assert!(!matches(&live(&s), Role::Speed, false), "the core's own Speed arm reads move_mod, zero on a table row");
    assert!(!table_matches(&r, Role::Ap, false, false), "the table has no ap role");
}

#[test]
fn a_spell_hit_drops_every_attack_scoped_record_whatever_melee_says() {
    for melee in [false, true] {
        for (scope, kept) in [("", true), ("melee", false), ("shooting", false), ("charging", false), ("attacking", true)] {
            let mut r = rec(scope, false);
            r.def_mod = 1;
            assert_eq!(table_matches(&r, Role::Defense, melee, true), kept, "{scope} {melee}");
        }
    }
}

#[test]
fn the_roles_are_the_tables_strings() {
    for name in ROLES {
        assert!(table_role(name).is_some(), "{name}");
    }
    for name in ["ap", "Defense", "", "attacking"] {
        assert!(table_role(name).is_none(), "{name}");
    }
}

fn grant(spell: &str, rule: &str, scope: &str, attackers: bool) -> TableMod {
    TableMod { spell: spell.into(), grants_rule: rule.into(), scope: scope.into(), attackers, ..Default::default() }
}

#[test]
fn a_bridge_flag_is_named_by_the_rule_or_its_scoped_name() {
    for (g, f) in [("Bane", "bane"), (" Bane in Melee ", "bane"), ("Indirect when Shooting", "indirect"), ("Unstoppable", "unstoppable")] {
        assert_eq!(bridge_flag(g), f, "{g}");
    }
    for g in ["", "  ", "Banes", "Bane(1)", "Quick Shot", "Indirect Aura", "bane", "Rending Boost"] {
        assert_eq!(bridge_flag(g), "", "{g}");
    }
}

#[test]
fn the_attackers_side_grants_and_their_source() {
    let rs = [grant("Own", "Furious", "", false), grant("Mark", "Relentless", "shooting", true), grant("Hex", "", "", true),
        grant("Veil", "Slayer", "melee", true), grant("Mark 2", "relentless", "", true)];
    assert_eq!(table_grants_vs(&rs), ["Relentless", "Slayer", "relentless"], "scope-blind, placement order");
    assert_eq!(table_grant_source(&rs, "RELENTLESS"), "Mark", "the first one, case-insensitive");
    assert_eq!(table_grant_source(&rs, "Furious"), "", "an own record is no attackers-side grant");
    assert_eq!(table_grant_source(&rs, ""), "");
}

#[test]
fn granted_rules_read_own_then_target_scoped_cut_and_deduped() {
    let own = [grant("a", "Quick Shot", "", false), grant("b", "Bane in Melee", "melee", false), grant("c", "Mark Me", "", true),
        grant("d", "Furious (spell)", "shooting", false)];
    let target = [grant("e", "Slayer", "", true), grant("f", "Quick Shot", "", true), grant("g", "Indirect when Shooting", "shooting", true),
        grant("h", "Fear", "", false), grant("i", "", "", true)];
    assert_eq!(table_granted_rules(&own, &target, true), ["Quick Shot", "Furious", "Slayer", "Indirect"]);
    assert_eq!(table_granted_rules(&own, &target, false), ["Quick Shot", "Bane", "Slayer"]);
    assert!(table_granted_rules(&[], &[], true).is_empty());
}

#[test]
fn the_cast_target_is_the_tables_fold_and_the_core_chance_reads_it() {
    use crate::spell::{cast_success_chance_vs, cast_target, CAST_BASE_TARGET};
    assert_eq!(cast_target(4, 0, 0), 4);
    assert_eq!(cast_target(4, 1, 0), 3);
    assert_eq!(cast_target(4, 0, 1), 5);
    assert_eq!(cast_target(4, 9, 0), 2, "a natural 1 always fails");
    assert_eq!(cast_target(4, 0, 9), 6, "a natural 6 always succeeds");
    assert_eq!(cast_target(4, -3, -3), 4, "negative token counts read 0");
    for base in 1..=7 {
        for (b, i) in [(0, 0), (1, 0), (0, 2), (2, 1), (5, 5)] {
            let net = CAST_BASE_TARGET - base;
            assert_eq!(cast_success_chance_vs(net, b, i), crate::combat::success_chance(cast_target(base, b, i)), "{base} {b} {i}");
        }
    }
}

#[test]
fn spell_record_keeps_range_alone_and_gates_once_regeneration_at_73() {
    let build = |fields, epoch| spell_record(fields, "attackers".into(), "once".into(), true, true, epoch);
    assert!(build(TableMod::default(), 73).is_none());
    let range = build(TableMod { range_in: -6, ..Default::default() }, 73).unwrap();
    assert_eq!(range.fields.range_in, -6);
    assert_eq!(range.used, None);
    assert!(range.no_live_grant);
    let grant = |name: &str| TableMod { grants_rule: name.into(), ..Default::default() };
    assert_eq!(build(grant("Regeneration(5+)"), 72).unwrap().used, None);
    assert_eq!(build(grant("Regeneration(5+)"), 73).unwrap().used, Some(true));
    assert_eq!(build(grant("Greater Regeneration"), 73).unwrap().used, None);
}

#[test]
fn live_grant_targets_only_missing_members_in_order() {
    let members = [(12, vec!["Fear(2)".into()]), (21, vec!["Fearless".into()]), (8, vec![])];
    let mut r = TableMod { grants_rule: "Fear(1)".into(), ..Default::default() };
    assert_eq!(live_grant_targets(&r, false, &members), Some(vec![21, 8]));
    assert_eq!(live_grant_targets(&r, false, &members[..1]), Some(vec![]));
    assert_eq!(live_grant_targets(&r, true, &members), None);
    r.attackers = true;
    assert_eq!(live_grant_targets(&r, false, &members), None);
    assert_eq!(live_grant_targets(&TableMod::default(), false, &members), None);
}

#[test]
fn defensive_grants_keep_their_indices_and_only_once_records_at_73() {
    let rows = [
        ("Regeneration(5+)", "once"), ("Evasive", "once"), ("Regeneration", "round"),
        ("Melee Evasion", "once"), ("Regeneration Aura", "once"), ("Regeneration", "once"),
        ("Evasive", "game"), ("Melee Evasion Aura", "once"),
    ].map(|(rule, duration)| (rule.to_owned(), duration.to_owned()));
    assert_eq!(defensive_grants(&rows, 72), (vec![], vec![]));
    assert_eq!(defensive_grants(&rows, 73), (vec![1, 3], vec![0, 5]));
}

#[test]
fn spell_refresh_ignores_only_live_metadata_from_epoch_95() {
    use serde_json::json;
    let rec = json!({"spell": "Mark", "hit_mod": 1, "used": true});
    let held = [json!({"hit_mod": 1, "granted_to": [17], "spell": "Mark", "used": false})];
    assert!(!spell_refreshed(&rec, &held, 94));
    assert!(spell_refreshed(&rec, &held, 95));
    assert!(!spell_refreshed(&json!({}), &[json!({})], 95));
    for (field, value) in [("hit_mod", json!(2)), ("spell", json!("Other")),
        ("no_live_grant", json!(false)), ("extra", json!({"used": true}))] {
        let mut changed = rec.clone();
        changed[field] = value;
        assert!(!spell_refreshed(&changed, &held, 95), "{field}");
    }
}

#[test]
fn spell_already_active_skips_spent_records_from_epoch_95() {
    use serde_json::json;
    let rec = json!({"spell": "Ward", "def_mod": 1, "duration": "round"});
    let unspent = json!({"spell": "Ward", "def_mod": 1, "duration": "round", "granted_to": [3], "used": false});
    let spent = json!({"spell": "Ward", "def_mod": 1, "duration": "round", "used": true});
    assert!(!spell_already_active(&rec, std::slice::from_ref(&unspent), 94), "the stacking rule starts at epoch 95");
    assert!(spell_already_active(&rec, std::slice::from_ref(&unspent), 95), "an unspent matching record is already active");
    assert!(!spell_already_active(&rec, &[spent], 95), "a spent record proves no repeat benefit");
    assert!(!spell_already_active(&rec, &[], 95));
    assert!(!spell_already_active(&json!({}), std::slice::from_ref(&unspent), 95));
    let changed = json!({"spell": "Ward", "def_mod": 2, "duration": "round"});
    assert!(!spell_already_active(&changed, &[unspent], 95), "a changed value is a different effect");
}

#[test]
fn beat_buff_copies_reconcile_requested_and_held_multisets_from_epoch_95() {
    use serde_json::json;
    let rec = json!({"spell": "Courage Buff", "morale_mod": 1});
    let held = [json!({"spell": "Courage Buff", "morale_mod": 1, "granted_to": [17], "used": false})];
    let three = [rec.clone(), rec.clone(), rec.clone()];
    assert_eq!(beat_buffs_to_land(&three, &held, 94), vec![0, 0], "one held, three requested at 94 adds two copies");
    assert_eq!(beat_buffs_to_land(&three, &held, 95), Vec::<usize>::new(), "at 95 the held copy refreshes");
    let mut after = held.to_vec();
    after.extend([rec.clone(), rec.clone()]);
    assert_eq!(beat_buffs_to_land(&three, &after, 94), Vec::<usize>::new(), "a replay adds no copy");
    assert_eq!(beat_buffs_to_land(&three, &held[..0], 95), vec![0, 0, 0], "no held copy lands the requested count");
    let mut changed = rec.clone();
    changed["morale_mod"] = json!(2);
    assert_eq!(beat_buffs_to_land(&[changed], &held, 95), vec![0], "a changed value is a different record");
    assert_eq!(beat_buffs_to_land(&[json!({})], &held, 95), Vec::<usize>::new(), "an empty record is skipped");
}

#[test]
fn spend_once_ids_mirror_the_tables_spend_loop() {
    let once = |spell: &str, rule: &str| TableMod {
        spell: spell.into(), grants_rule: rule.into(), duration: "once".into(), ..Default::default()
    };
    let grant_role = vec!["grant".to_string()];
    // Role-major walk, an unknown role reads nothing, equal rows spend once.
    let rows = [
        TableMod { hit_mod: 1, grants_rule: "Bane".into(), duration: "once".into(), ..Default::default() },
        once("Hex", "Fear"),
        TableMod { hit_mod: -1, duration: "once".into(), ..Default::default() },
    ];
    let roles = ["attacker_own", "grant", "ap"].iter().map(|s| s.to_string()).collect::<Vec<_>>();
    assert_eq!(spend_once_ids(&rows, &roles, true, "", false, &[], 73), vec![0, 2, 1]);
    // Scope splits the pool the reads see: a melee-scoped row matches a melee exchange only.
    let scoped = [
        TableMod { grants_rule: "Furious".into(), scope: "melee".into(), duration: "once".into(), ..Default::default() },
        TableMod { grants_rule: "Relentless".into(), scope: "shooting".into(), duration: "once".into(), ..Default::default() },
    ];
    assert_eq!(spend_once_ids(&scoped, &grant_role, true, "", false, &[], 73), vec![0]);
    assert_eq!(spend_once_ids(&scoped, &grant_role, false, "", false, &[], 73), vec![1]);
    // keep_spell keeps the caster's own spell; only keeps deep-equal rows only.
    let named = [once("Great Banner", "Furious"), once("Hex", "Fear"), once("Hex 2", "Fear")];
    assert_eq!(spend_once_ids(&named, &grant_role, true, "Great Banner", false, &[], 73), vec![1, 2]);
    assert_eq!(spend_once_ids(&named, &grant_role, true, "", false, &[once("Hex 2", "Fear")], 73), vec![2]);
    // From EPOCH_73_V36 the bearer's own strike keeps attacked-only grants and an unused Regeneration.
    let grants = [
        once("", "Evasive"), once("", "Melee Evasion"), once("", "Regeneration"),
        TableMod { grants_rule: "Regeneration".into(), duration: "once".into(), used: true, ..Default::default() },
        TableMod { grants_rule: "Regeneration".into(), duration: "round".into(), ..Default::default() },
    ];
    assert_eq!(spend_once_ids(&grants, &grant_role, true, "", true, &[], 73), vec![3]);
    assert_eq!(spend_once_ids(&grants, &grant_role, true, "", false, &[], 73), vec![0, 1, 3]);
    assert_eq!(spend_once_ids(&grants, &grant_role, true, "", true, &[], 72), vec![0, 1, 2, 3]);
}

#[test]
fn late_once_ids_keep_occurrences_of_the_capture() {
    let rec = |spell: &str, duration: &str| TableMod { spell: spell.into(), duration: duration.into(), ..Default::default() };
    let s = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<String>>();
    let records = [rec("Mark", "once"), rec("Ward", "once"), rec("Mark", "once"), rec("Aura", "round"), rec("Cast", "once")];
    let sigs = s(&["m", "w", "m", "a", "c"]);
    assert_eq!(late_once_ids(5, 5, &s(&["m", "w"]), &sigs, &records, &[]), vec![2, 4], "the second equal Mark came late");
    assert_eq!(late_once_ids(5, 5, &s(&["w", "m"]), &sigs, &records, &[]), vec![2, 4], "the capture's order does not matter");
    assert_eq!(late_once_ids(5, 5, &s(&["m", "m", "w", "c"]), &sigs, &records, &[]), Vec::<usize>::new(), "all known");
    assert_eq!(late_once_ids(5, 5, &[], &sigs, &records, &[]), vec![0, 1, 2, 4], "an empty capture: every once record is late");
    assert_eq!(late_once_ids(5, 5, &s(&["m"]), &sigs, &records, &s(&["Cast", "Mark"])), vec![1], "a cast's spell is never late");
    assert_eq!(late_once_ids(5, 5, &s(&["c", "w"]), &sigs, &records, &s(&["Cast"])), vec![0, 2], "a skipped record still answers its known copy");
    assert_eq!(late_once_ids(5, 5, &s(&["a"]), &sigs, &records, &[]), vec![0, 1, 2, 4], "a non-once record answers nothing");
    assert_eq!(late_once_ids(6, 5, &[], &sigs, &records, &[]), Vec::<usize>::new(), "a stale capture says nothing");
    assert_eq!(late_once_ids(0, 0, &[], &sigs, &records, &[]), Vec::<usize>::new(), "no handle says nothing");
}

/// `table_net` (the snapshot's `mods`): GF Advanced Rulebook v3.6.0, Rules Priority & Stacking Effects - the same spell
/// effect twice counts once (also when only its spent flag differs); two different spells add up; a melee- and a
/// shooting-scoped record each count once although both attack types are read.
#[test]
fn the_spell_net_counts_the_same_effect_once() {
    let raw = |spell: &str, hit: i64, scope: &str, used: bool| {
        let v = serde_json::json!({"spell": spell, "hit_mod": hit, "scope": scope, "beneficiary": "self",
            "duration": "once", "used": used});
        let m = TableMod { spell: spell.into(), hit_mod: hit, scope: scope.into(), duration: "once".into(), used,
            ..Default::default() };
        (m, v.as_object().unwrap().clone())
    };
    let twice = [raw("Blessing", 1, "", false), raw("Blessing", 1, "", false), raw("Blessing", 1, "", true)];
    assert_eq!(table_net(&twice).hit, 1, "the same spell does not stack");
    assert_eq!(table_net(&[raw("Blessing", 1, "", false), raw("War Cry", 1, "", false)]).hit, 2, "two spells add up");
    assert_eq!(table_net(&[raw("Fury", 1, "melee", false), raw("Aim", 1, "shooting", false)]).hit, 2);
    let mut speed = raw("Haste", 0, "", false);
    speed.0.advance_in = 2;
    speed.0.rush_in = 4;
    assert_eq!(table_net(&[speed.clone(), speed]), TableNet { advance: 2, rush: 4, ..Default::default() });
}

#[test]
fn spell_refresh_matches_a_reloaded_record_by_numeric_value() {
    use serde_json::json;
    // A save round trip turns 1 into 1.0; the identical recast still refreshes (bug: it stacked).
    let rec = json!({"spell": "Mark", "hit_mod": 1, "def_mod": 0, "extra": {"n": [2]}});
    let loaded = [json!({"spell": "Mark", "hit_mod": 1.0, "def_mod": 0.0, "extra": {"n": [2.0]}, "granted_to": []})];
    assert!(!spell_refreshed(&rec, &loaded, 94));
    assert!(spell_refreshed(&rec, &loaded, 95));
    let mut changed = rec.clone();
    changed["hit_mod"] = json!(1.5);
    assert!(!spell_refreshed(&changed, &loaded, 95));
    changed["hit_mod"] = json!("1");
    assert!(!spell_refreshed(&changed, &loaded, 95));
}

/// `PLAY_TIME_GRANTS` names only grants the play paths really ask: for every listed name some reader call in the
/// core's sources (`granted_terrain_debuff(..)` / `granted_vs(..)`) passes exactly that name, as a literal or as a
/// `pub const` of this module. A name added to the list that no reader asks for (so the table would stop noting a rule
/// nothing plays) fails here.
#[test]
fn every_play_time_grant_is_asked_by_a_play_path() {
    let sources = [include_str!("../sim.rs"), include_str!("../mv/step.rs"), include_str!("../tokens.rs")];
    let mods_src = include_str!("../mods.rs");
    // `pub const NAME: &str = "value";` of this module, so an argument written as the constant resolves to its text.
    let const_value = |ident: &str| -> Option<String> {
        let head = format!("pub const {ident}: &str = \"");
        let at = mods_src.find(&head)? + head.len();
        let rest = &mods_src[at..];
        Some(rest[..rest.find("\";")?].replace("\\\"", "\""))
    };
    let mut asked: Vec<String> = Vec::new();
    for src in sources {
        for (reader, arg) in [("granted_terrain_debuff(", 2), ("granted_vs(", 2)] {
            for (at, _) in src.match_indices(reader) {
                let call = &src[at + reader.len()..];
                let Some(end) = call.find(')') else { continue };
                let Some(raw) = call[..end].split(',').nth(arg) else { continue };
                let raw = raw.trim();
                let name = if let Some(lit) = raw.strip_prefix('"') {
                    lit.trim_end_matches('"').replace("\\\"", "\"")
                } else {
                    match const_value(raw.rsplit("::").next().unwrap_or(raw)) { Some(v) => v, None => continue }
                };
                asked.push(name);
            }
        }
    }
    for name in PLAY_TIME_GRANTS {
        assert!(asked.iter().any(|a| a == name), "{name} is listed, but no play path asks for it; asked: {asked:?}");
    }
}

#[test]
fn the_end_stamp_only_spends_a_speed_debuff_when_the_core_did_not_resolve_the_move() {
    let speed = |spell: &str| TableMod { spell: spell.into(), duration: "once".into(), advance_in: 2, ..Default::default() };
    let mut penalty = speed(SPEED_DEBUFF);
    penalty.advance_in = -2;
    penalty.rush_in = -4;
    let rows = [penalty, speed("Haste"), speed("Late")];
    let spend = |role: &str| spend_once_ids(&rows, &[role.into()], false, "Late", false, &[], 199);
    assert_eq!(spend("speed"), [0, 1]);
    assert_eq!(spend("speed_after_core"), [1]);
}
