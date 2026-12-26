//! Before attacking, the bearer picks enemies independently of the attack target.
//! Use the shipped army entries for each system, including the skirmish target limits.
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as EPOCH;
use crate::terrain::{CellParams, Obb, PlainTerrain, Terrain, CONTAINER};
use serde_json::json;

fn seams() -> Seams {
    Seams { rules_epoch: EPOCH, tray_exact: true, shelf_sight: true, ..Seams::default() }
}

/// Positions in inches. All bases have a half-inch radius. Four visible enemies fit,
/// including c at 17.9" edge to edge. One enemy is just beyond 18" and one behind a container.
fn scene(system: &str, faction: &str, mark: &str) -> (State, Vec<UnitStatic>, Terrain) {
    matchup(system, faction, mark, None)
}

fn matchup(system: &str, faction: &str, mark: &str, defense: Option<&str>) -> (State, Vec<UnitStatic>, Terrain) {
    let mut profiles = json!({});
    let mut units = json!({});
    for (key, x, z) in [
        ("a", 0., 0.), ("b", 9., 0.), ("c", 0., -18.9), ("d", 0., 11.),
        ("e", -14., 0.), ("far", 13.5, 13.5), ("hidden", -7., -7.),
    ] {
        let own = key == "a";
        let rules = if own { vec![mark] } else if key == "b" { defense.into_iter().collect() } else { vec![] };
        let weapon = if defense.is_some() && own { ("Blade", 0) } else { ("Rifle", 24) };
        profiles[key] = json!({
            "unit_id":key, "name":key, "quality":4, "defense":4, "tough":1, "wounds_max":[1], "model_count":1,
            "caster_value":0, "base_radius":0.5*IN2M, "game_system":system, "faction_folder":faction,
            "special_rules":rules, "item_grants":[], "attached_hero_rules":[], "move_bands":{"advance":6.0,"rush":12.0},
            "weapons":[{"name":weapon.0,"range":weapon.1,"attacks":1,"count":1,"ap":0,"rules":[]}],
        });
        units[key] = json!({
            "player":if own {1} else {2}, "alive":1, "wounds":[1], "radii":[0.5*IN2M], "positions":[[x*IN2M,0.0,z*IN2M]],
            "in_cover":false, "shaken":false, "fatigued":false, "activated":false, "casts":0, "morale_bonus":0,
            "aircraft":false, "dormant":false, "ambush_arrived_round":-1, "earliest_arrival_round":-1,
            "wound_frac":0.0, "mods":{}, "mods_base":{}, "bands":{"advance":6.0,"rush":12.0}, "ledger":{},
            "attached":[], "attached_to":"",
        });
    }
    let head = json!({"kind":"header","knobs":{},"profiles":profiles});
    let mut cache = crate::state::ProfileCache::new(crate::acts::read_act_header(&head.to_string()).unwrap().profiles);
    let plain = json!({"round":1,"rounds_total":4,"scoring":"end","units":units});
    let st = crate::io::state_from_json_with_epoch(&plain.to_string(), &mut cache, &mut None, EPOCH).unwrap();
    let mut reg = super::lent_rules::registries();
    let statics = st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, EPOCH)).collect();
    let board = Terrain::build(&PlainTerrain {
        sandbox: vec![Obb { c: [-3.5 * IN2M; 2], he: [1.5 * IN2M; 2], yaw: 0., kind: CONTAINER, slabs: vec![] }],
        cell_params: CellParams { table_size_feet: [6., 4.], grid_rotation_degrees: 0., grid_size_inches: 3., inches_to_meters: IN2M },
        ..Default::default()
    });
    (st, statics, board)
}

#[test]
fn four_enemies_in_range_and_sight() {
    let (st, statics, board) = scene("gf", "battle_brothers", "Unstoppable Mark");
    let filter = UtilityBuff { target: "enemy".into(), range_in: 18., needs_los: true, max_targets: 9, ..ub("Test") };
    let available = utility_targets(&statics, &st, 0, &filter, seams(), Some(&board));
    assert_eq!(available.iter().map(|&i| &st.roster.keys[i]).collect::<Vec<_>>(), ["b", "c", "d", "e"]);
}

fn hold(shoot: Option<&str>) -> Vec<Input> {
    vec![Input::Begin, Input::Intent {
        kind: HOLD, shoot: shoot.map(String::from), split: None, charge: None,
        no_step: false, no_defender_step: false, teleport: None,
    }]
}

fn check_pick(system: &str, faction: &str, mark: &str) {
    let (st, statics, board) = scene(system, faction, mark);
    let id = format!("tag_target:{}:{mark}", st.roster.keys[0]);
    let old = Seams { rules_epoch: EPOCH - 1, ..seams() };
    assert!(!crate::sim::open_pick_ids(&statics, &st, 0, old).contains(&id));
    let skirmish = matches!(system, "gff" | "aofs");
    let (grant, scope) = match mark {
        "Piercing Fighting Mark" => ("AP(+1) in melee", "melee"),
        "Precision Shooting Mark" => ("+1 to hit when shooting", "shooting"),
        "Indirect Mark" => ("Indirect", "shooting"),
        "Precision Fighting Mark" => ("+1 to hit in melee", "melee"),
        "Increased Shooting Range Mark" => (crate::mods::RANGE_MARK_GRANT, "shooting"),
        "Quick Shot Mark" => ("Quick Shot", "shooting"),
        "Rapid Charge Mark" => ("Rapid Charge", "melee"),
        "Unpredictable Shooter Mark" => ("Unpredictable Shooter", "shooting"),
        _ => (mark.strip_suffix(" Mark").unwrap(), ""),
    };
    // A Hold without a shot leaves all the records unspent and available for inspection.
    let mut t = hold(None);
    t.push(Input::Choice { id: id.clone(), option: String::new() });
    let step = |t: &[Input]| step_activation(&statics, &st, "a", &board, seams(), t, false);
    match step(&t) {
        ActStep::NeedChoice { id: asked, owner, options, .. } => {
            assert_eq!(asked, id);
            assert_eq!(owner, "a");
            assert_eq!(options, [if skirmish { "max:3" } else { "max:1" }, "b", "c", "d", "e"]);
        }
        ActStep::Done { .. } => panic!("{system} {mark}: Hold ended without asking the owner"),
        other => panic!("expected {id}, got {other:?}"),
    }
    assert!(crate::sim::open_pick_ids(&statics, &st, 0, seams()).contains(&id));
    let picked = if skirmish { "c,d,e" } else { "c" };
    t.pop();
    t.push(Input::Choice { id: id.clone(), option: picked.into() });
    let ActStep::Done { state, .. } = step(&t) else { panic!("{mark}: owner's pick did not finish the Hold") };
    for (key, buffs) in state.roster.keys.iter().zip(&state.buffs) {
        let records: Vec<_> = buffs.iter().filter(|b| b.name.as_ref() == mark).collect();
        let wanted = picked.split(',').any(|k| k == key);
        assert_eq!(records.len(), usize::from(wanted), "{mark} on {key}");
        if wanted {
            let b = records[0];
            assert!(b.attackers && b.once);
            assert_eq!(b.scope.as_ref(), scope);
            if matches!(mark, "Precision Fighting Mark" | "Precision Shooting Mark") {
                assert_eq!((b.hit_mod, b.grants_rule.as_ref()), (1, ""));
            } else {
                assert_eq!(b.grants_rule.as_ref(), grant);
            }
        }
    }
    check_exchange(&st, state, &statics, mark, skirmish);
    let card = crate::sim::pick_card(&statics, &st, &id, if skirmish { 3 } else { 1 }).unwrap();
    assert_eq!(card.title, mark);
    assert!(card.text.contains(if skirmish { "up to 3 enemy units" } else { "1 enemy unit" }), "{}", card.text);
    assert!(card.text.contains(&format!("friendly units get {grant} against")), "{}", card.text);
}

/// Read what the attack actually gets, then spend the record on c alone.
fn check_exchange(before: &State, mut state: State, statics: &[UnitStatic], mark: &str, skirmish: bool) {
    let c = state.roster.keys.iter().position(|k| k == "c").unwrap();
    let melee = matches!(mark, "Precision Fighting Mark" | "Unstoppable Mark");
    match mark {
        "Precision Fighting Mark" | "Precision Shooting Mark" => {
            let row = crate::activation::delta_of(before, &state).into_iter().find(|r| r.key == "c").unwrap();
            assert!(row.marks_left.is_empty(), "a numeric bonus must not also land as a named grant");
            assert_eq!(row.beat_buffs_left.len(), 1);
            let b = &row.beat_buffs_left[0];
            assert_eq!((b.hit_mod, b.beneficiary.as_str(), b.scope.as_str()), (1, "attackers", if melee { "melee" } else { "shooting" }));
            assert_eq!(ctx_live(Ctx::default(), statics, &state, c, !melee, EPOCH).vs_hit_mod, 0);
            spend_exchange_wounded(&mut state, 0, c, !melee, false, false, EPOCH);
            assert_eq!(ctx_live(Ctx::default(), statics, &state, c, melee, EPOCH).vs_hit_mod, 1);
        }
        "Increased Shooting Range Mark" => assert_eq!(ctx_live(Ctx::default(), statics, &state, c, false, EPOCH).range_mark_in, 6.0),
        "Quick Shot Mark" => assert!(crate::sim::quick_shot_marked(&state, 0, c, EPOCH)),
        "Indirect Mark" => assert!(ctx_live(Ctx::default(), statics, &state, c, false, EPOCH).indirect_mark),
        "Unstoppable Mark" => {
            let attack = |melee, epoch| ctx_live_vs(Ctx::default(), statics, &state, 0, c, melee, epoch);
            assert!(attack(false, EPOCH).unstoppable_mark);
            assert!(!attack(true, EPOCH - 1).unstoppable_mark);
            let m = attack(true, EPOCH);
            assert!(m.unstoppable_mark && m.unstoppable_grant && m.unstoppable_regen_melee);
        }
        "Shred Mark" => assert!(ctx_live_vs(Ctx::default(), statics, &state, 0, c, false, EPOCH).shred_grant),
        "Bane Mark" => assert!(ctx_live_vs(Ctx::default(), statics, &state, 0, c, false, EPOCH).bane_mark_grant),
        _ => return,
    }
    spend_exchange_wounded(&mut state, 0, c, melee, false, false, EPOCH);
    assert!(state.buffs[c].is_empty(), "{mark} spent on c");
    for row in crate::activation::delta_of(before, &state).iter().filter(|r| r.key == "c") {
        assert!(row.marks_left.is_empty() && row.beat_buffs_left.is_empty(), "{mark} must stay spent");
    }
    assert_eq!(state.buffs.iter().map(Vec::len).sum::<usize>(), if skirmish { 2 } else { 0 });
}

macro_rules! mark_case {
    ($test:ident, $system:literal, $faction:literal, $mark:literal) => {
        #[test]
        fn $test() {
            check_pick($system, $faction, $mark);
        }
    };
}

mark_case!(gf_unstoppable, "gf", "battle_brothers", "Unstoppable Mark");
mark_case!(gf_slayer, "gf", "elven_jesters", "Slayer Mark");
mark_case!(gf_unpredictable_shooter, "gf", "goblin_reclaimers", "Unpredictable Shooter Mark");
mark_case!(gf_relentless, "gf", "human_defense_force", "Relentless Mark");
mark_case!(gf_rending, "gf", "orc_marauders", "Rending Mark");
mark_case!(gf_furious, "gf", "rebel_guerrillas", "Furious Mark");

mark_case!(aof_surge, "aof", "chivalrous_kingdoms", "Surge Mark");
mark_case!(aof_rapid_charge, "aof", "dark_elves", "Rapid Charge Mark");
mark_case!(aof_unstoppable, "aof", "eternal_wardens", "Unstoppable Mark");
mark_case!(aof_piercing_fighting, "aof", "goblins", "Piercing Fighting Mark");
mark_case!(aof_relentless, "aof", "havoc_dwarves", "Relentless Mark");
mark_case!(aof_slayer, "aof", "kingdom_of_angels", "Slayer Mark");
mark_case!(aof_rending, "aof", "orcs", "Rending Mark");
mark_case!(aof_furious, "aof", "ossified_undead", "Furious Mark");

mark_case!(gff_piercing_fighting, "gff", "berserker_clans", "Piercing Fighting Mark");
mark_case!(gff_rapid_charge, "gff", "city_runners", "Rapid Charge Mark");
mark_case!(gff_surge, "gff", "security_forces", "Surge Mark");
mark_case!(gff_slayer, "gff", "worker_unions", "Slayer Mark");
mark_case!(aofs_slayer, "aofs", "hidden_syndicates", "Slayer Mark");
mark_case!(aofs_relentless, "aofs", "merchant_unions", "Relentless Mark");

mark_case!(gf_indirect, "gf", "robot_legions", "Indirect Mark");
mark_case!(aof_indirect, "aof", "dragon_empire", "Indirect Mark");
mark_case!(gf_precision_shooting, "gf", "soul_snatcher_cults", "Precision Shooting Mark");
mark_case!(aof_precision_shooting, "aof", "duchies_of_vinci", "Precision Shooting Mark");
mark_case!(gf_shred, "gf", "custodian_brothers", "Shred Mark");
mark_case!(aof_shred, "aof", "saurians", "Shred Mark");

mark_case!(gf_bane, "gf", "saurian_starhosts", "Bane Mark");
mark_case!(aof_bane, "aof", "ghostly_undead", "Bane Mark");
mark_case!(gff_bane, "gff", "psycho_cults", "Bane Mark");
mark_case!(gf_range, "gf", "eternal_dynasty", "Increased Shooting Range Mark");
mark_case!(aof_range, "aof", "duchies_of_vinci", "Increased Shooting Range Mark");
mark_case!(gff_range, "gff", "mega_corps", "Increased Shooting Range Mark");
mark_case!(gf_precision, "gf", "dark_elf_raiders", "Precision Fighting Mark");
mark_case!(aof_precision, "aof", "human_empire", "Precision Fighting Mark");
mark_case!(aofs_precision, "aofs", "human_empire", "Precision Fighting Mark");
mark_case!(aofs_precision_hunters, "aofs", "treasure_hunters", "Precision Fighting Mark");
mark_case!(gf_quick, "gf", "daemons_of_lust", "Quick Shot Mark");
mark_case!(aof_quick, "aof", "daemons_of_lust", "Quick Shot Mark");
mark_case!(aof_quick_elves, "aof", "wood_elves", "Quick Shot Mark");
mark_case!(aofs_quick, "aofs", "hired_guards", "Quick Shot Mark");

// An attack spends the first Mark. Read the placements in order, before consumption.
fn marked(lines: impl Iterator<Item = String>) -> Vec<String> {
    lines.filter_map(|line| {
        let target = line.strip_prefix("Surge Mark: a marks ")?;
        target.split_whitespace().next().map(str::to_owned)
    }).collect()
}

#[test]
fn epoch_198_keeps_the_attack_mark_without_asking() {
    let (st, statics, board) = scene("gff", "security_forces", "Surge Mark");
    let old = Seams { rules_epoch: EPOCH - 1, ..seams() };
    let mut t = hold(Some("e"));
    t.push(Input::Choice { id: "tag_target:a:Surge Mark".into(), option: String::new() });
    t.push(Input::Faces(vec![1]));
    let ActStep::Done { state, .. } = step_activation(&statics, &st, "a", &board, old, &t, false)
        else { panic!("old volley must finish without a new question") };
    assert_eq!(state.vs_mark_round[0], st.round);
    assert!(state.buffs.iter().all(Vec::is_empty));
}

#[test]
fn computer_marks_the_attacked_enemy_then_fills_in_rank_order() {
    let (st, statics, board) = scene("gff", "security_forces", "Surge Mark");
    // Supply a miss so the tray logs the placements. No owner's choice id is offered.
    let mut tray = Tray::supplied(vec![vec![1]]);
    resolve_stochastic_tray_on_board(
        &statics, &st, &buff_action(Some("e")), &board, seams(),
        &mut crate::rng::GodotRng::new(0), &mut tray,
    ).unwrap();
    assert_eq!(marked(tray.all_lines().into_iter().map(|l| l.text)), ["e", "b", "c"]);
}

fn automatic(attack: &str) -> Vec<String> {
    let (st, statics, board) = scene("gff", "security_forces", "Surge Mark");
    let mut t = hold(Some(attack));
    t.push(Input::Choice { id: "tag_target:a:Surge Mark".into(), option: "auto".into() });
    t.push(Input::Faces(vec![1]));
    let step = step_activation(&statics, &st, "a", &board, seams(), &t, false);
    let ActStep::Done { lines, volley_fired: true, .. } = step else { panic!("expected a volley against {attack}") };
    marked(lines.into_iter().map(|l| l.text))
}

#[test]
fn automatic_answer_keeps_the_attacked_enemy_first() {
    assert_eq!(automatic("e"), ["e", "b", "c"]);
}

#[test]
fn automatic_answer_skips_a_shot_target_beyond_mark_range() {
    assert_eq!(automatic("far"), ["b", "c", "d"]);
}

fn friendly_pick(faction: &str, rule: &str, effect: &str, mods: (i64, i64)) {
    let (mut st, statics, board) = scene("aof", faction, rule);
    for key in ["b", "d", "e"] {
        st.player[st.roster.index[key]] = st.player[0];
    }
    let id = format!("tag_target:{}:{rule}", st.roster.keys[0]);
    let old = Seams { rules_epoch: EPOCH - 1, ..seams() };
    assert!(!open_pick_ids(&statics, &st, 0, old).contains(&id));
    let step = |option: &str| {
        let mut t = hold(None);
        t.push(Input::Choice { id: id.clone(), option: option.into() });
        step_activation(&statics, &st, "a", &board, seams(), &t, false)
    };
    let ActStep::NeedChoice { id: asked, owner, options, .. } = step("") else { panic!("{rule}: no owner pick") };
    assert_eq!((asked, owner), (id.clone(), "a".to_owned()));
    assert_eq!(options, ["max:1", "a", "b", "d"]);
    let card = pick_card(&statics, &st, &id, 1).unwrap();
    assert_eq!(card.title, rule);
    assert!(card.text.contains("1 friendly unit") && card.text.contains(effect), "{}", card.text);
    let ActStep::Done { state, .. } = step("d") else { panic!("{rule}: pick refused") };
    assert_eq!(state.buffs.iter().map(Vec::len).sum::<usize>(), 1);
    let b = &state.buffs[st.roster.index["d"]][0];
    assert_eq!(b.name.as_ref(), rule);
    assert!(b.once && !b.attackers);
    assert_eq!((b.morale_mod, b.move_mod), mods);
}

#[test]
fn great_banner() {
    friendly_pick("ogres", "Great Banner", "+1 to Morale tests", (1, 0));
}

#[test]
fn great_musician() {
    friendly_pick("plague_disciples", "Great Musician", "moves 1\" faster", (0, 1));
}

/// The Buff's recipient is the owner's pick, also a set that leaves the bearer "a" out, which the computer's own pick
/// takes. `friends` stand on the bearer's side; `options` is the question's card.
fn versatile_warrior_buff_without_the_bearer(system: &str, friends: &[&str], options: &[&str], picked: &str) {
    let rule = "Versatile Warrior Buff";
    let (mut st, statics, board) = scene(system, "kingdom_of_angels", rule);
    for &key in friends {
        st.player[st.roster.index[key]] = st.player[0];
    }
    let id = ["tag_target", "a", rule].join(":");
    let step = |answer: Option<&str>| {
        let mut t = hold(None);
        t.extend(answer.map(|o| Input::Choice { id: id.clone(), option: o.into() }));
        step_activation(&statics, &st, "a", &board, seams(), &t, false)
    };
    let holders = |answer: Option<&str>| {
        let ActStep::Done { state, .. } = step(answer) else { panic!("{system} {answer:?}: the Hold ends") };
        let lent = |b: &crate::mods::LiveMod| b.name.as_ref() == rule && b.grants_rule.as_ref() == "Versatile Warrior";
        state.roster.keys.iter().zip(&state.buffs).filter(|(_, b)| b.iter().any(lent)).map(|(k, _)| k.clone()).collect::<Vec<_>>()
    };
    let ActStep::NeedChoice { options: asked, .. } = step(Some("")) else { panic!("{system}: the owner is asked") };
    assert_eq!(asked, options);
    assert!(holders(None).contains(&"a".to_owned()), "{system}: automatic takes the bearer");
    assert_eq!(holders(Some(picked)), picked.split(',').collect::<Vec<_>>(), "{system}: the owner's");
}

#[test]
fn aof_versatile_warrior_buff_recipient() {
    versatile_warrior_buff_without_the_bearer("aof", &["b", "d", "e"], &["max:1", "a", "b", "d"], "d");
}

/// Skirmish picks up to three: a fourth unit in reach makes it a question.
#[test]
fn aofs_versatile_warrior_buff_recipients() {
    versatile_warrior_buff_without_the_bearer("aofs", &["b", "d", "e", "hidden"], &["max:3", "a", "b", "d", "hidden"], "b,d,hidden");
}

/// Check the ids exposed to the table from real, epoch-resolved profiles. Any new
/// Utility Buff must get an owner pick or a documented exception here.
#[test]
fn every_utility_buff_has_an_owner_pick_or_an_exception() {
    let (st, mut statics, _) = scene("gf", "robot_legions", "Indirect Mark");
    let mut profile = st.profile(0).clone();
    let mut reg = super::lent_rules::registries();
    reg.set_rules_epoch(EPOCH);
    let mut missing = Vec::new();
    for system in ["gf", "gff", "aof", "aofs"] {
        let path = format!("{}/../../assets/solo/rules_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let data: serde_json::Value = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        let factions = data["factions"].as_object().unwrap().iter().map(|(f, rows)| (f.as_str(), rows));
        let mut count = 0;
        for (faction, entries) in std::iter::once(("", &data["common"])).chain(factions) {
            for name in entries.as_object().unwrap().keys() {
                let row = reg.rules_for(system).lookup(faction, name);
                if row.and_then(|e| e.primitive.as_deref()) != Some("Utility Buff") {
                    continue;
                }
                count += 1;
                profile.game_system = system.into();
                profile.faction_folder = faction.into();
                profile.special_rules = vec![name.clone()];
                let unit = UnitStatic::build_for(&mut reg, &profile, EPOCH);
                // From 199 the melee weapons carry Thrust in Melee Aura: it is no buff with a target.
                assert_eq!(unit.utility_buffs.iter().any(|b| b.name == *name), name != "Thrust in Melee Aura", "{system}/{faction}/{name}");
                statics[st.roster.profile[0]] = unit;
                let ids = open_pick_ids(&statics, &st, 0, seams());
                let expected = match name.as_str() {
                    "Precision Tag" | "Precision Target" => vec![format!("tag_target:{}", st.roster.keys[0])], // token placement
                    "Re-Position Artillery" => vec![], // legacy movement
                    "Rending when Shooting Aura" | "Thrust in Melee Aura" | "Unstoppable when Shooting Aura" => vec![], // joined unit
                    _ => vec![format!("tag_target:{}:{name}", st.roster.keys[0])],
                };
                if ids != expected {
                    missing.push(format!("{system}/{faction}/{name}: {ids:?}"));
                }
            }
        }
        assert!(count > 0, "no Utility Buff in {system}");
        eprintln!("{system}: {count} Utility Buff rows");
    }
    assert!(missing.is_empty(), "{missing:?}");
}

/// Charge b with a single Quality 4+ attack and fail its save. A 6 would regenerate
/// the wound, and Melee Evasion would make a natural 4 miss. Mark d as the control.
fn charge(defense: &str, picked: &str, hit: u8) -> (i64, Vec<String>) {
    let (st, statics, board) = matchup("gf", "battle_brothers", "Unstoppable Mark", Some(defense));
    let mut t = vec![Input::Begin, Input::Intent {
        kind: CHARGE, shoot: None, split: None, charge: Some("b".into()),
        no_step: false, no_defender_step: false, teleport: None,
    }, Input::Choice { id: "tag_target:a:Unstoppable Mark".into(), option: picked.into() }];
    for roll in 0..16 {
        match step_activation(&statics, &st, "a", &board, seams(), &t, false) {
            ActStep::NeedRoll { faces, .. } => {
                let face = match roll { 0 => hit, 1 => 1, _ => 6 };
                t.push(Input::Faces(vec![face; faces]));
            }
            ActStep::Done { state, lines, .. } => {
                let b = state.roster.index["b"];
                assert!(state.buffs[b].is_empty());
                assert_eq!(state.buffs[state.roster.index["d"]].len(), usize::from(picked == "d"));
                return (state.alive[b], lines.into_iter().map(|l| l.text).collect());
            }
            other => panic!("charge: {other:?}"),
        }
    }
    panic!("charge did not finish")
}

#[test]
fn charge_at_unstoppable_mark_ignores_regeneration() {
    let (alive, control) = charge("Regeneration", "d", 6);
    assert_eq!(alive, 1, "{control:?}");
    let (alive, lines) = charge("Regeneration", "b", 6);
    assert_eq!(alive, 0, "{lines:?}");
    assert!(lines.iter().any(|l| l.contains("Unstoppable Mark") && l.contains("Regeneration is ignored")));
}

#[test]
fn charge_at_unstoppable_mark_ignores_penalty_to_hit() {
    let (alive, control) = charge("Melee Evasion", "d", 4);
    assert_eq!(alive, 1, "{control:?}");
    let (alive, lines) = charge("Melee Evasion", "b", 4);
    assert_eq!(alive, 0, "{lines:?}");
}

#[test]
fn already_marked_enemy_keeps_one_mark_and_one_honest_line() {
    let (mut st, statics, board) = scene("gf", "battle_brothers", "Unstoppable Mark");
    let mut t = hold(None);
    t.push(Input::Choice { id: "tag_target:a:Unstoppable Mark".into(), option: "b".into() });
    let step = |st: &State| step_activation(&statics, st, "a", &board, seams(), &t, false);
    let ActStep::Done { state, .. } = step(&st) else { panic!("first placement") };
    st.buffs = state.buffs;
    let ActStep::Done { state, lines, .. } = step(&st) else { panic!("second placement") };
    assert_eq!(state.buffs[st.roster.index["b"]].len(), 1);
    let marks: Vec<_> = lines.into_iter().map(|l| l.text).filter(|l| l.contains("Unstoppable Mark")).collect();
    assert_eq!(marks, ["b already carries Unstoppable Mark"]);
}

/// The bearer sees c, its ally has the container in the way. Only a Mark on c lets the ally shoot there on Hold.
#[test]
fn indirect_pick_opens_a_blind_shot_for_another_unit() {
    let (mut st, statics, board) = scene("gf", "robot_legions", "Indirect Mark");
    let ally = st.roster.index["hidden"];
    let c = st.roster.index["c"];
    st.player[ally] = st.player[0];
    st.positions[ally][0] = [-5. * IN2M, 0., IN2M];
    let zones = sight::zones_of_with_at(&board, true, EPOCH);
    assert!(sight::unit_sees(&st, &zones, 0, c, EPOCH));
    assert!(!sight::unit_sees(&st, &zones, ally, c, EPOCH));
    let seam = Seams { sighting: true, ..seams() };
    let fires = |picked: &str| {
        let mut t = hold(None);
        t.push(Input::Choice { id: "tag_target:a:Indirect Mark".into(), option: picked.into() });
        let ActStep::Done { state, .. } = step_activation(&statics, &st, "a", &board, seam, &t, false)
            else { panic!("no placement") };
        match step_activation(&statics, &state, "hidden", &board, seam, &hold(Some("c")), false) {
            ActStep::NeedRoll { kind: "attack", .. } => true,
            ActStep::Done { .. } => false,
            step => panic!("blind shot: {step:?}"),
        }
    };
    assert!(!fires("b"), "the Mark on b cannot help against c");
    assert!(fires("c"), "the ally can fire at the marked unit");
}
