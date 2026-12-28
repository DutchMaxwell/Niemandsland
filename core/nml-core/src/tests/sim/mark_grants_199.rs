//! `EPOCH_199_MARK_GRANTS` (199):
//! 1. Quick Shot Mark: a friendly unit without own Quick Shot that Rushes may shoot ONLY a marked enemy from 199,
//!    spends the once-mark, and logs the mark in the battle log; unmarked enemies stay refused.
//! 2. Increased Shooting Range Buff (`gf` soul_snatcher_cults / voidspace_stalkers, `gff` voidspace_stalkers):
//!    picked friendly unit gets +6" shooting range once from 199, names itself in the battle log, and spends on its shot.
//! 3. Increased Shooting Range Mark (`gff` mega_corps): marked enemy gives friendly shooters +6" reach once from 199,
//!    names itself in the battle log, and spends on the shot.
//!
//! Every rule stays unchanged at <= 198.
use super::*;
use crate::activation::{rush_shot_refusal_at, step_activation, ActStep, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as GATE;
use crate::mods::LiveMod;
use crate::rules::Registries;
use crate::terrain::Terrain;

const _MARK_GRANTS_GATE: u32 = GATE;

fn quick_shot_mark_mod() -> LiveMod {
    LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: Rc::from("Quick Shot"),
        scope: Rc::from("shooting"),
        model: false, attackers: true,
        once: true,
        game: false,
        name: Rc::from("Quick Shot Mark"),
    }
}

fn run_epoch(st: &State, statics: &[UnitStatic], action: &Action, epoch: u32) -> (State, ShootResult, Vec<String>) {
    let terrain = Terrain::default();
    let mut tray = Tray::supplied((0..32).map(|_| vec![6u8; 16]).collect());
    let mut rng = crate::rng::GodotRng::new(7);
    let (next, shot) = resolve_stochastic_tray_on_board(
        statics, st, action, &terrain,
        Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, ..Seams::default() },
        &mut rng, &mut tray,
    ).expect("resolve");
    let lines = tray.all_lines().into_iter().map(|l| l.text).collect();
    (next, shot, lines)
}

#[test]
fn quick_shot_mark_lets_a_rushing_unit_shoot_only_a_marked_enemy_and_spends_the_mark_from_199() {
    let (mut st, mut statics) = buff_line();
    // Place enemy "b" (slot 2) marked with Quick Shot Mark, enemy "c" (slot 3) alive & unmarked, both within 18" of "a" (slot 0).
    st.positions[2] = vec![[12.0 * IN2M, 0.0, 0.0]];
    st.radii = Rc::new(vec![vec![IN2M; 2], vec![IN2M], vec![IN2M], vec![IN2M]]);
    st.wounds[2] = vec![1];
    st.alive[2] = 1;
    st.positions[3] = vec![[12.0 * IN2M, 0.0, 4.0 * IN2M]];
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    st.player[3] = 2;
    statics[3] = statics[2].clone();
    statics[3].name = "c".into();
    st.buffs[2].push(quick_shot_mark_mod());

    // Core resolver at 199: Rush + shoot marked "b" fires, logs Quick Shot Mark, and spends the mark.
    let (next_b, shot_b, lines_b) = run_epoch(&st, &statics, &rush_shoot("b"), GATE);
    assert!(!shot_b.rolls.is_empty(), "at 199 Rush + shoot at marked enemy b must fire");
    assert!(
        shot_b.log.iter().any(|l| l.contains("Quick Shot Mark"))
            && lines_b.iter().any(|l| l.contains("Quick Shot Mark")),
        "battle log and engine log must name Quick Shot Mark; log={:?} lines={:?}", shot_b.log, lines_b
    );
    assert!(next_b.buffs[2].is_empty(), "shooting the marked enemy spends Quick Shot Mark");

    // Core resolver at 199: Rush + shoot unmarked "c" must NOT fire.
    let (next_c, shot_c, _) = run_epoch(&st, &statics, &rush_shoot("c"), GATE);
    assert!(shot_c.rolls.is_empty(), "at 199 Rush + shoot at unmarked enemy c must not fire");
    assert_eq!(next_c.buffs[2].len(), 1, "unfired shot at c leaves b's mark untouched");

    // Human activation step at 199: Rush + shoot marked "b" succeeds, unmarked "c" is refused.
    let moved = vec![[2.0 * IN2M, 0.0, 0.0], [2.02 * IN2M, 0.0, 0.0]];
    let terrain = Terrain::default();
    let step_at = |target: &str, epoch: u32| {
        let t = vec![
            Input::Begin,
            Input::Placed { pose: None, free: false, at: moved.clone(), trails: vec![] },
            Input::Intent { kind: RUSH, shoot: Some(target.into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
        ];
        step_activation(&statics, &st, "a", &terrain, Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, ..Seams::default() }, &t, true)
    };
    assert!(matches!(step_at("b", GATE), ActStep::NeedRoll { .. } | ActStep::Done { .. }), "at 199 human Rush+shoot at marked b passes Rush gate");
    assert!(matches!(step_at("c", GATE), ActStep::Refused { .. }), "at 199 human Rush+shoot at unmarked c is refused");
    assert_eq!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &[Input::Begin, Input::Placed { pose: None, free: false, at: moved.clone(), trails: vec![] }], Seams { rules_epoch: GATE, ..Default::default() }, &Default::default()), None);
    assert!(rush_shot_refusal_at(&statics, &st, 0, RUSH, &[Input::Begin, Input::Placed { pose: None, free: false, at: moved.clone(), trails: vec![] }], Seams { rules_epoch: GATE - 1, ..Default::default() }, &Default::default()).is_some());

    // <= 198 replays untouched: Rush + shoot at marked b is refused / fires no volley.
    let (next_old, shot_old, _) = run_epoch(&st, &statics, &rush_shoot("b"), GATE - 1);
    assert!(shot_old.rolls.is_empty(), "at 198 Rush+shoot via Quick Shot Mark stays inactive");
    assert_eq!(next_old.buffs[2].len(), 1, "at 198 mark stays unspent");
    assert!(matches!(step_at("b", GATE - 1), ActStep::Refused { .. }), "at 198 human Rush+shoot at marked b is refused");

    // Table Quick Shot door (`unit::quick_shot_allows`): target-side mark activates only from 199; own grant stays active at both.
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let plain_p: crate::state::Profile = serde_json::from_str(
        r#"{"unit_id":"a","name":"a","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016,"game_system":"gf","faction_folder":"battle_brothers"}"#,
    ).unwrap();
    let mark_mod = crate::mods::TableMod { grants_rule: "Quick Shot".into(), scope: "shooting".into(), attackers: true, ..Default::default() };
    let own_mod = crate::mods::TableMod { grants_rule: "Quick Shot".into(), scope: "shooting".into(), attackers: false, ..Default::default() };
    assert!(!crate::unit::quick_shot_allows(&mut reg, &plain_p, false, &[], std::slice::from_ref(&mark_mod), GATE - 1));
    assert!(crate::unit::quick_shot_allows(&mut reg, &plain_p, false, &[], std::slice::from_ref(&mark_mod), GATE));
    assert!(crate::unit::quick_shot_allows(&mut reg, &plain_p, false, std::slice::from_ref(&own_mod), &[], GATE - 1));
    assert!(crate::unit::quick_shot_allows(&mut reg, &plain_p, false, std::slice::from_ref(&own_mod), &[], GATE));
    assert!(!crate::unit::quick_shot_allows(&mut reg, &plain_p, false, &[], &[], GATE));
}

/// The release of the rules epochs 182-199: a game recorded at 181 refuses a rushing unit the shot at a marked enemy, a
/// new game at 199 allows it.
#[test]
fn a_recorded_rush_shot_at_a_marked_enemy_stays_refused_and_a_new_game_allows_it() {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let plain: crate::state::Profile = serde_json::from_value(serde_json::json!({"unit_id": "a", "name": "a", "quality": 4, "defense": 4,
        "tough": 1, "wounds_max": [1], "model_count": 1, "base_radius": 0.016, "game_system": "gf", "faction_folder": "battle_brothers"})).unwrap();
    let mark = [crate::mods::TableMod { grants_rule: "Quick Shot".into(), scope: "shooting".into(), attackers: true, ..Default::default() }];
    assert!(!crate::unit::quick_shot_allows(&mut reg, &plain, false, &[], &mark, crate::acts::EPOCH_182_GFF_MELEE_MARK - 1), "a recording at 181");
    assert!(crate::unit::quick_shot_allows(&mut reg, &plain, false, &[], &mark, crate::acts::EPOCH_199_MARK_GRANTS), "a new game at 199");
}

pub(super) fn range_buff_fixture(system: &str, faction: &str, rule: &str, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let mut p: crate::state::Profile = serde_json::from_str(
        r#"{"unit_id":"a","name":"a","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"base_radius":0.016}"#,
    ).unwrap();
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = vec![rule.into()];
    p.weapons = vec![crate::state::Weapon { name: "Rifle".into(), range: 24.0, attacks: 4, count: 1, ap: 0, rules: vec![] }];
    statics[0] = UnitStatic::build_for(&mut reg, &p, epoch);
    // Detach slot 1 ("ah") so it is an independent 3-model friendly shooter within 6" of carrier "a" (slot 0); enemy "b" at 27" (25" edge-to-edge).
    Rc::make_mut(&mut st.attached)[0].clear();
    Rc::make_mut(&mut st.attached_to)[1] = None;
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[1] = vec![[0.0, 0.0, 3.0 * IN2M], [-0.02 * IN2M, 0.0, 3.0 * IN2M], [-0.04 * IN2M, 0.0, 3.0 * IN2M]];
    st.positions[2] = vec![[27.0 * IN2M, 0.0, 3.0 * IN2M]];
    st.positions[3] = vec![[60.0 * IN2M, 0.0, 0.0]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M; 3], vec![IN2M], vec![]]);
    st.wounds = vec![vec![1], vec![1; 3], vec![1], vec![]];
    st.alive = vec![1, 3, 1, 0];
    statics[1].model_count = 3;
    statics[1].wounds_max = vec![1; 3];
    statics[1].ctx.quality = 4;
    statics[1].ctx.defense = 4;
    statics[1].shoot = vec![gun("Rifle", 4, 24)];
    (st, statics)
}

#[test]
fn increased_shooting_range_buff_gives_picked_friendly_plus_6_reach_once_from_199() {
    for (system, faction) in [
        ("gf", "soul_snatcher_cults"),
        ("gf", "voidspace_stalkers"),
        ("gff", "voidspace_stalkers"),
    ] {
        // At 199: carrier buffs friendly unit at slot 1, then slot 1 shoots enemy "b" at 27" with its 24" Rifle.
        let (st, statics) = range_buff_fixture(system, faction, "Increased Shooting Range Buff", GATE);
        let (after_buff, _, _) = run_epoch(&st, &statics, &buff_action(None), GATE);
        assert!(
            after_buff.buffs[1].iter().any(|r| &*r.grants_rule == crate::mods::RANGE_MARK_GRANT && !r.attackers && r.once),
            "{system}/{faction} at 199: friendly shooter must receive once +6\" shooting range grant, got {:?}",
            after_buff.buffs
        );
        let shoot_friend = Action { kind: HOLD, unit: "ah".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let (after_shot, shot, lines) = run_epoch(&after_buff, &statics, &shoot_friend, GATE);
        assert!(!shot.rolls.is_empty(), "{system}/{faction} at 199: 24\" rifle + 6\" buff must reach enemy at 27\"");
        assert!(
            shot.log.iter().any(|l| l.contains("Increased Shooting Range Buff"))
                && lines.iter().any(|l| l.contains("Increased Shooting Range Buff")),
            "{system}/{faction}: battle log must name Increased Shooting Range Buff; log={:?} lines={:?}", shot.log, lines
        );
        assert!(after_shot.buffs[1].is_empty(), "{system}/{faction}: shooting exchange spends the once buff");
        let (_, second_shot, _) = run_epoch(&after_shot, &statics, &shoot_friend, GATE);
        assert!(second_shot.rolls.is_empty(), "{system}/{faction}: once buff spent -> second shot at 27\" is out of range");

        // At 198: dropped as all-zero, no buff lands and 27" shot stays out of range.
        let (st_old, statics_old) = range_buff_fixture(system, faction, "Increased Shooting Range Buff", GATE - 1);
        let (after_old, _, _) = run_epoch(&st_old, &statics_old, &buff_action(None), GATE - 1);
        assert!(after_old.buffs[1].is_empty(), "{system}/{faction} at 198: buff row stays dropped");
        let (_, shot_old, _) = run_epoch(&after_old, &statics_old, &shoot_friend, GATE - 1);
        assert!(shot_old.rolls.is_empty(), "{system}/{faction} at 198: 27\" shot stays out of range");
    }
}

#[test]
fn increased_shooting_range_mark_gff_mega_corps_gives_plus_6_reach_once_from_199() {
    let (mut st, statics) = range_buff_fixture("gff", "mega_corps", "Increased Shooting Range Mark", GATE);
    // Carrier at (15", 0") — within 18" of enemy "b" at (27", 3") and off the z=3" LOS lane of friendly shooter "ah" at (0", 3").
    st.positions[0] = vec![[15.0 * IN2M, 0.0, 0.0]];
    st.positions[2] = vec![[27.0 * IN2M, 0.0, 3.0 * IN2M]];

    let (after_mark, _, _) = run_epoch(&st, &statics, &buff_action(None), GATE);
    assert!(
        after_mark.buffs[2].iter().any(|r| &*r.grants_rule == crate::mods::RANGE_MARK_GRANT && r.attackers && r.once),
        "gff/mega_corps at 199: marked enemy must receive attackers-side +6\" shooting range mark, got {:?}",
        after_mark.buffs
    );
    let shoot_friend = Action { kind: HOLD, unit: "ah".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let (after_shot, shot, lines) = run_epoch(&after_mark, &statics, &shoot_friend, GATE);
    assert!(!shot.rolls.is_empty(), "gff/mega_corps at 199: 24\" rifle + 6\" mark must reach enemy at 27\"");
    assert!(
        shot.log.iter().any(|l| l.contains("Increased Shooting Range Mark"))
            && lines.iter().any(|l| l.contains("Increased Shooting Range Mark")),
        "gff/mega_corps: battle log must name Increased Shooting Range Mark; log={:?} lines={:?}", shot.log, lines
    );
    assert!(after_shot.buffs[2].is_empty(), "gff/mega_corps: shooting exchange spends the once mark");

    // At 198: dropped, no mark lands and 27" shot stays out of range.
    let (mut st_old, statics_old) = range_buff_fixture("gff", "mega_corps", "Increased Shooting Range Mark", GATE - 1);
    st_old.positions[0] = vec![[15.0 * IN2M, 0.0, 0.0]];
    st_old.positions[2] = vec![[27.0 * IN2M, 0.0, 3.0 * IN2M]];
    let (after_old, _, _) = run_epoch(&st_old, &statics_old, &buff_action(None), GATE - 1);
    assert!(after_old.buffs[2].is_empty(), "gff/mega_corps at 198: mark stays dropped");
    let (_, shot_old, _) = run_epoch(&after_old, &statics_old, &shoot_friend, GATE - 1);
    assert!(shot_old.rolls.is_empty(), "gff/mega_corps at 198: 27\" shot stays out of range");
}
