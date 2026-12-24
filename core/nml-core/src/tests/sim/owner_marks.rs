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
    let mut profiles = json!({});
    let mut units = json!({});
    for (key, x, z) in [
        ("a", 0., 0.), ("b", 9., 0.), ("c", 0., -18.9), ("d", 0., 11.),
        ("e", -14., 0.), ("far", 13.5, 13.5), ("hidden", -7., -7.),
    ] {
        let own = key == "a";
        let rules = if own { vec![mark] } else { vec![] };
        profiles[key] = json!({
            "unit_id":key, "name":key, "quality":4, "defense":4, "tough":1, "wounds_max":[1], "model_count":1,
            "caster_value":0, "base_radius":0.5*IN2M, "game_system":system, "faction_folder":faction,
            "special_rules":rules, "item_grants":[], "attached_hero_rules":[], "move_bands":{"advance":6.0,"rush":12.0},
            "weapons":[{"name":"Rifle","range":24,"attacks":1,"count":1,"ap":0,"rules":[]}],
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
    let id = format!("tag_target:a:{mark}");
    let old = Seams { rules_epoch: EPOCH - 1, ..seams() };
    assert!(!crate::sim::open_pick_ids(&statics, &st, 0, old).contains(&id));
    let skirmish = matches!(system, "gff" | "aofs");
    let (grant, scope) = match mark {
        "Piercing Fighting Mark" => ("AP(+1) in melee", "melee"),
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
            if mark == "Precision Fighting Mark" {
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
    let melee = mark == "Precision Fighting Mark";
    match mark {
        "Precision Fighting Mark" => {
            let row = crate::activation::delta_of(before, &state).into_iter().find(|r| r.key == "c").unwrap();
            assert!(row.marks_left.is_empty(), "a numeric bonus must not also land as a named grant");
            assert_eq!(row.beat_buffs_left.len(), 1);
            let b = &row.beat_buffs_left[0];
            assert_eq!((b.hit_mod, b.beneficiary.as_str(), b.scope.as_str()), (1, "attackers", "melee"));
            assert_eq!(ctx_live(Ctx::default(), statics, &state, c, false, EPOCH).vs_hit_mod, 0);
            spend_exchange_wounded(&mut state, 0, c, false, false, false, EPOCH);
            assert_eq!(ctx_live(Ctx::default(), statics, &state, c, true, EPOCH).vs_hit_mod, 1);
        }
        "Increased Shooting Range Mark" => assert_eq!(ctx_live(Ctx::default(), statics, &state, c, false, EPOCH).range_mark_in, 6.0),
        "Quick Shot Mark" => assert!(crate::sim::quick_shot_marked(&state, 0, c, EPOCH)),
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
