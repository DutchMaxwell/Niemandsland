//! Z4c (Regiments 3.6.1): pins of the shared 3.6.1 shooting and casting rules as they reach an AoF: Regiments
//! (`aofr`) unit at `CURRENT_RULES_EPOCH`. Book: AoF: Regiments Advanced Rules v3.6.1 (ADV, the print-friendly text's
//! line numbers cited per test). A pin whose book reading the core does not give yet is `#[ignore]`d with its finding;
//! the Regiments plan's task C14 fixes the rule and removes the ignore.
use super::*;
use crate::activation::{order_check, split_target_pick, step_activation, ActStep, CastInput, Input, SplitTargetPick};
use crate::acts::CURRENT_RULES_EPOCH;
use crate::io::{Action, Seams, SplitShot};
use crate::rules::Registries;
use crate::spell::{cast_target, CAST_BASE_TARGET};
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{Obb, PlainTerrain, Terrain, CONTAINER, FOREST};
use crate::unit::UnitStatic;

const NOW: u32 = CURRENT_RULES_EPOCH;
const R_IN: f64 = 0.5;
const R_M: f64 = R_IN * IN2M;

fn registries() -> Registries {
    Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")))
}

fn weapon(name: &str, range: f64, attacks: i64, count: i64, ap: i64, rules: &[&str]) -> serde_json::Value {
    serde_json::json!({
        "name": name, "range": range, "attacks": attacks, "count": count, "ap": ap, "rules": rules,
    })
}

#[allow(clippy::too_many_arguments)]
fn aofr_profile(
    id: &str,
    quality: i64,
    defense: i64,
    models: usize,
    tough: i64,
    weapons: Vec<serde_json::Value>,
    rules: &[&str],
    caster_value: i64,
    hero_rules: Vec<Vec<&str>>,
) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": id,
        "name": id,
        "quality": quality,
        "defense": defense,
        "tough": tough,
        "wounds_max": vec![tough; models],
        "model_count": models,
        "weapons": weapons,
        "game_system": "aofr",
        "faction_folder": "goblins",
        "special_rules": rules,
        "caster_value": caster_value,
        "item_grants": [],
        "attached_hero_rules": hero_rules,
    }))
    .unwrap()
}

/// Builds a 4-unit `aofr` board (`a`, `ah` on side 1; `b`, `bh` on side 2) with unit-0-to-unit-2 base-edge gap
/// `gap_in` (every model has radius 0.5"). Units with `models == 0` are left dead/empty.
fn board(
    profiles: [Profile; 4],
    pos_in: [Vec<[f64; 2]>; 4],
    attach_a: bool,
    attach_b: bool,
) -> (State, Vec<UnitStatic>) {
    let mut reg = registries();
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| UnitStatic::build_for(&mut reg, p, NOW)).collect();
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "ah".to_string(), "b".to_string(), "bh".to_string()];
    let mut index = HashMap::new();
    for (i, k) in keys.iter().enumerate() {
        index.insert(k.clone(), i);
    }
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list: profiles.to_vec(), index: HashMap::new() });
    st.round = 1;
    st.rounds_total = 4;
    st.player = vec![1, 1, 2, 2];
    st.moved_round = vec![-1; 4];
    st.act_moved_round = vec![-1; 4];
    st.attached = Rc::new(vec![
        if attach_a { vec![1] } else { vec![] },
        vec![],
        if attach_b { vec![3] } else { vec![] },
        vec![],
    ]);
    st.attached_to = Rc::new(vec![
        None,
        if attach_a { Some(0) } else { None },
        None,
        if attach_b { Some(2) } else { None },
    ]);
    let mut radii = Vec::with_capacity(4);
    for i in 0..4 {
        let pts: Vec<[f64; 3]> = pos_in[i].iter().map(|&[x, z]| [x * IN2M, 0.0, z * IN2M]).collect();
        let n = pts.len();
        st.positions[i] = pts;
        radii.push(vec![R_M; n]);
        st.alive[i] = n as i64;
        st.wounds[i] = vec![profiles[i].tough.max(1); n];
    }
    st.radii = Rc::new(radii);
    (st, statics)
}

fn empty_profile(id: &str) -> Profile {
    aofr_profile(id, 4, 4, 1, 1, vec![], &[], 0, vec![])
}

/// Two-unit `aofr` shooting duel (`a` at x=0, `b` at x = `gap_in` + 1" so base-edge gap == `gap_in`).
fn duel(att: Profile, def: Profile, gap_in: f64) -> (State, Vec<UnitStatic>) {
    let att_n = att.model_count.max(1) as usize;
    let def_n = def.model_count.max(1) as usize;
    let att_pos: Vec<[f64; 2]> = (0..att_n).map(|k| [0.0, k as f64]).collect();
    let def_x = gap_in + 2.0 * R_IN;
    let def_pos: Vec<[f64; 2]> = (0..def_n).map(|k| [def_x, k as f64]).collect();
    board(
        [att, empty_profile("ah"), def, empty_profile("bh")],
        [att_pos, vec![], def_pos, vec![]],
        false,
        false,
    )
}

fn seams_now() -> Seams {
    Seams {
        rules_epoch: NOW,
        sighting: true,
        shelf_sight: true,
        moved_shoot: true,
        tray_exact: true,
        hero_attach: true,
        ..Seams::default()
    }
}

fn shoot_on_board(
    statics: &[UnitStatic],
    st: &State,
    kind: i64,
    terrain: &Terrain,
    seams: Seams,
    mut tray: Tray,
) -> (State, ShootResult) {
    tray.indirect_held = crate::unit::indirect_hold(kind, seams.rules_epoch);
    let dest = if kind == ADVANCE { Some([0.0, 0.0, 0.5 * IN2M]) } else { None };
    let action = Action {
        kind,
        unit: "a".into(),
        dest,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(statics, st, &action, terrain, seams, &mut rng, &mut tray).unwrap()
}

fn sandbox_terrain(boxes: &[([f64; 2], [f64; 2], i32)]) -> Terrain {
    Terrain::build(&PlainTerrain {
        sandbox: boxes
            .iter()
            .map(|&(c, he, kind)| Obb {
                c: [c[0] * IN2M, c[1] * IN2M],
                he: [he[0] * IN2M, he[1] * IN2M],
                yaw: 0.0,
                kind,
                slabs: Vec::new(),
            })
            .collect(),
        ..Default::default()
    })
}

/// ADV 1292-1297, Artillery: +1 to hit on Hold over 12" (not <= 12", not on Advance; not Hold-only since 3.6);
/// unmoved target with most models Artillery gives enemies -1 to hit over 12" (not <= 12", not after moving).
#[test]
fn artillery_shooter_and_unmoved_target_over_12() {
    let mut reg = registries();
    let art = aofr_profile("a", 4, 4, 1, 3, vec![weapon("Bolt Thrower", 24.0, 2, 1, 0, &[])], &["Artillery"], 0, vec![]);
    let g_adv = crate::unit::action_gate(&mut reg, &art, NOW, ADVANCE, true, true, true, false);
    assert_eq!(g_adv.action, ADVANCE, "Artillery is not Hold-only in 3.6.1");

    let plain = aofr_profile("b", 4, 4, 5, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let t = Terrain::default();
    let hit_target = |shot: &ShootResult| shot.rolls.iter().find(|r| r.kind == "attack").unwrap().target;

    // Shooter Hold > 12": +1 (4+ -> 3+). Hold == 12": no bonus (4+). Advance > 12": no bonus (4+).
    let (st15, statics15) = duel(art.clone(), plain.clone(), 15.0);
    assert_eq!(hit_target(&shoot_on_board(&statics15, &st15, HOLD, &t, seams_now(), Tray::seeded(7)).1), 3);
    assert_eq!(hit_target(&shoot_on_board(&statics15, &st15, ADVANCE, &t, seams_now(), Tray::seeded(7)).1), 4);
    let (st12, statics12) = duel(art.clone(), plain.clone(), 12.0);
    assert_eq!(hit_target(&shoot_on_board(&statics12, &st12, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);

    // Unmoved Artillery target > 12": -1 (4+ -> 5+, 3.6.1 value). At 12" or after moving: 4+.
    let art_def = aofr_profile("b", 4, 4, 3, 1, vec![], &["Artillery"], 0, vec![]);
    let (st_t15, statics_t15) = duel(plain.clone(), art_def.clone(), 15.0);
    assert_eq!(hit_target(&shoot_on_board(&statics_t15, &st_t15, HOLD, &t, seams_now(), Tray::seeded(7)).1), 5);
    let mut moved = st_t15.clone();
    moved.moved_round[2] = moved.round;
    assert_eq!(hit_target(&shoot_on_board(&statics_t15, &moved, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);
    let (st_t12, statics_t12) = duel(plain, art_def, 12.0);
    assert_eq!(hit_target(&shoot_on_board(&statics_t12, &st_t12, HOLD, &t, seams_now(), Tray::seeded(7)).1), 4);
}

/// ADV 1294-1297, Artillery: the -1 to hit applies only while MOST models in the unmoved target unit have Artillery.
/// Two Artillery crew plus one joined non-Artillery Hero start at 2/3 (most -> -1); after one crew casualty the unit
/// stands at 1/2 (not most -> no penalty).
#[test]
#[ignore = "Z4c finding (C14): sim.rs ctx_live never recomputes artillery_target_most_models from living models + joined heroes (unit.rs table_estimate_ctx does), so 1/2 Artillery still imposes -1 to hit"]
fn artillery_target_loses_penalty_when_casualties_break_most_models() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let crew = aofr_profile("b", 4, 4, 2, 1, vec![], &["Artillery"], 0, vec![vec!["Hero"]]);
    let hero = aofr_profile("bh", 3, 4, 1, 3, vec![], &["Hero"], 0, vec![]);
    let (mut st, statics) = board(
        [shooter, empty_profile("ah"), crew, hero],
        [vec![[0.0, 0.0]], vec![], vec![[16.0, 0.0], [16.0, 1.0]], vec![[16.0, 2.0]]],
        false,
        true,
    );
    let t = Terrain::default();
    let hit_target = |state: &State| {
        shoot_on_board(&statics, state, HOLD, &t, seams_now(), Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };
    assert_eq!(hit_target(&st), 5, "2/3 Artillery models = most -> -1 (5+)");

    // Kill one crew model: 1 Artillery + 1 non-Artillery Hero = 1/2 (not most models).
    st.alive[2] = 1;
    st.wounds[2] = vec![1, 0];
    st.positions[2] = vec![[16.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[2] = vec![R_M];
    assert_eq!(hit_target(&st), 4, "1/2 Artillery models is no longer most -> no -1 (4+)");
}

/// ADV 1372-1379, Indirect: on Hold, waives line of sight and ignores cover from sight blockers (still keeps terrain
/// cover, no -1 moved hit penalty in 3.6.1); on Advance, loses both the LoS waiver and the sight-blocker cover lift.
#[test]
fn indirect_waives_los_and_screen_cover_on_hold_only_and_keeps_terrain_cover() {
    let mortar = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Mortar", 24.0, 2, 1, 0, &["Indirect"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);

    // Tall container wall directly between shooter (x=0) and target (x=15): blocks LoS.
    let wall = sandbox_terrain(&[([7.5, 0.0], [1.0, 6.0], CONTAINER)]);
    let (st_wall, statics_wall) = duel(mortar.clone(), target.clone(), 14.0);
    let (_, hold_wall) = shoot_on_board(&statics_wall, &st_wall, HOLD, &wall, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    let atk = hold_wall.rolls.iter().find(|r| r.kind == "attack").expect("Hold Indirect fires over wall");
    assert_eq!((atk.count, atk.target), (2, 4), "Hold Indirect fires with no -1 penalty");
    let (_, adv_wall) = shoot_on_board(&statics_wall, &st_wall, ADVANCE, &wall, seams_now(), Tray::seeded(7));
    assert!(adv_wall.rolls.is_empty(), "Advance Indirect loses its LoS waiver behind a wall");

    // Target standing inside Forest terrain (in_cover via land_cover): Hold Indirect STILL gives +1 Defense (3+).
    let forest = sandbox_terrain(&[([15.0, 2.0], [3.0, 4.0], FOREST)]);
    let mut st_forest = st_wall.clone();
    land_cover(&statics_wall, &mut st_forest, 2, &forest, seams_now(), None);
    let (_, hold_forest) = shoot_on_board(&statics_wall, &st_forest, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    let def_forest = hold_forest.rolls.iter().find(|r| r.kind == "defense").unwrap();
    assert_eq!(def_forest.target, 3, "Hold Indirect keeps terrain cover (+1 Defense -> 3+)");

    // Intervening unit screens target (sight-blocker cover, LoS open): Hold lifts screen (4+), Advance keeps it (3+).
    let screen = aofr_profile("bh", 4, 4, 1, 1, vec![], &[], 0, vec![]);
    let (st_scr, statics_scr) = board(
        [mortar, empty_profile("ah"), target, screen],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, 0.0], [15.0, 0.2], [15.0, -0.2], [15.0, 0.4], [15.0, -0.4]],
            vec![[12.0, 0.0]],
        ],
        false,
        false,
    );
    let open = Terrain::default();
    let (_, hold_scr) = shoot_on_board(&statics_scr, &st_scr, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(hold_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 4, "Hold Indirect lifts sight-blocker cover");
    let (_, adv_scr) = shoot_on_board(&statics_scr, &st_scr, ADVANCE, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(adv_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "Advance Indirect does not lift sight-blocker cover");
}

/// ADV 1478-1480, Stealth: -1 to hit when shot from over 9" (not <= 9"); tracks live most-models majority when a
/// joined non-Stealth Hero outnumbers surviving Stealth host models.
#[test]
fn stealth_applies_over_9_and_tracks_live_majority() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let host = aofr_profile("b", 4, 4, 2, 1, vec![], &["Stealth"], 0, vec![vec!["Hero"]]);
    let hero = aofr_profile("bh", 3, 4, 1, 3, vec![], &["Hero"], 0, vec![]);
    let t = Terrain::default();
    let hit_target = |statics: &[UnitStatic], st: &State| {
        shoot_on_board(statics, st, HOLD, &t, seams_now(), Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };

    // 10" gap (> 9"): 2/3 Stealth = most -> 5+.
    let (mut st10, statics10) = board(
        [shooter.clone(), empty_profile("ah"), host.clone(), hero.clone()],
        [vec![[0.0, 0.0]], vec![], vec![[11.0, 0.0], [11.0, 1.0]], vec![[11.0, 2.0]]],
        false,
        true,
    );
    assert_eq!(hit_target(&statics10, &st10), 5, "2/3 Stealth over 9\" -> 5+");

    // After 1 host casualty: 1 Stealth + 1 non-Stealth Hero = 1/2 (not most) -> 4+.
    st10.alive[2] = 1;
    st10.wounds[2] = vec![1, 0];
    st10.positions[2] = vec![[11.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st10.radii)[2] = vec![R_M];
    assert_eq!(hit_target(&statics10, &st10), 4, "1/2 Stealth is no longer most -> 4+");

    // <= 9" gap (8.95" edge gap, avoids f32 1-ULP rounding over 9.0): Stealth does not apply -> 4+.
    let (st9, statics9) = board(
        [shooter, empty_profile("ah"), host, hero],
        [vec![[0.0, 0.0]], vec![], vec![[9.95, 0.0], [9.95, 1.0]], vec![[9.95, 2.0]]],
        false,
        true,
    );
    assert_eq!(hit_target(&statics9, &st9), 4, "within 9\" Stealth does not apply -> 4+");
}

/// ADV 1177-1181 & 1190-1192, Cover: +1 Defense vs shooting when most models stand inside Cover terrain (3/5 yes,
/// 2/5 no) OR behind a sight blocker such as an intervening unit.
#[test]
fn cover_majority_terrain_and_sight_blocker_add_one_defense() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Bow", 24.0, 2, 1, 0, &[])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    // Forest covers z in [-1.5", +1.5"] around x = 15".
    let forest = sandbox_terrain(&[([15.0, 0.0], [2.0, 1.5], FOREST)]);

    // 3 of 5 models fully inside Forest -> land_cover (terrain::majority_in_cover) stamps in_cover -> +1 Defense (3+).
    let (mut st3, statics3) = board(
        [shooter.clone(), empty_profile("ah"), target.clone(), empty_profile("bh")],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, -0.5], [15.0, 0.0], [15.0, 0.5], [15.0, 3.0], [15.0, 4.0]],
            vec![],
        ],
        false,
        false,
    );
    land_cover(&statics3, &mut st3, 2, &forest, seams_now(), None);
    assert!(st3.in_cover[2], "3/5 models inside Forest gives cover majority");
    let (_, shot3) = shoot_on_board(&statics3, &st3, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    assert_eq!(shot3.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "3/5 in Forest -> cover 3+");

    // 2 of 5 models inside Forest -> no cover (4+).
    let (mut st2, statics2) = board(
        [shooter.clone(), empty_profile("ah"), target.clone(), empty_profile("bh")],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, -0.5], [15.0, 0.0], [15.0, 3.0], [15.0, 4.0], [15.0, 5.0]],
            vec![],
        ],
        false,
        false,
    );
    land_cover(&statics2, &mut st2, 2, &forest, seams_now(), None);
    assert!(!st2.in_cover[2], "2/5 models inside Forest is not a majority");
    let (_, shot2) = shoot_on_board(&statics2, &st2, HOLD, &forest, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(shot2.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 4, "2/5 in Forest -> no cover 4+");

    // Intervening unit screens all 5 target models on an open table -> +1 Defense (3+).
    let screen = aofr_profile("bh", 4, 4, 1, 1, vec![], &[], 0, vec![]);
    let (st_scr, statics_scr) = board(
        [shooter, empty_profile("ah"), target, screen],
        [
            vec![[0.0, 0.0]],
            vec![],
            vec![[15.0, 0.0], [15.0, 0.2], [15.0, -0.2], [15.0, 0.4], [15.0, -0.4]],
            vec![[12.0, 0.0]],
        ],
        false,
        false,
    );
    let open = Terrain::default();
    let (_, shot_scr) = shoot_on_board(&statics_scr, &st_scr, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![3, 3]]));
    assert_eq!(shot_scr.rolls.iter().find(|r| r.kind == "defense").unwrap().target, 3, "screened by intervening unit -> cover 3+");
}

/// ADV 1407-1423, Takedown: resolves before other weapons, as a unit of [1] (Blast capped at 1, overkill lost on
/// that one model, and cover read on the picked model rather than unit majority).
#[test]
fn takedown_resolves_before_other_weapons_and_uses_picks_own_cover_and_blast_cap_one() {
    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![
            weapon("Rifle", 24.0, 2, 1, 0, &[]),
            weapon("Sniper", 24.0, 1, 1, 0, &["Takedown", "Blast(3)", "Deadly(3)"]),
        ],
        &[],
        0,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 3, 1, vec![], &[], 0, vec![]);
    // Models 1 & 2 stand in Forest (2/3 majority in cover), model 0 stands in the open.
    let forest = sandbox_terrain(&[([15.0, 4.0], [2.0, 2.0], FOREST)]);
    let (mut st, statics) = board(
        [shooter, empty_profile("ah"), target.clone(), empty_profile("bh")],
        [vec![[0.0, 0.0]], vec![], vec![[15.0, -2.0], [15.0, 3.5], [15.0, 4.5]], vec![]],
        false,
        false,
    );
    land_cover(&statics, &mut st, 2, &forest, seams_now(), None);
    assert!(st.in_cover[2], "unit majority (2/3) is in Forest cover");

    // Pick slot 0 with Takedown + Blast(3) + Deadly(3): Sniper rolls first (1 attack die), Blast(3) capped at 1 ->
    // 1 defense die, Deadly(3) overkill does not spill past slot 0 (2 models survive; Rifle misses with [1, 1]).
    let seams0 = Seams { takedown_pick: Some(0), ..seams_now() };
    let (next0, shot0) = shoot_on_board(
        &statics,
        &st,
        HOLD,
        &forest,
        seams0,
        Tray::supplied(vec![vec![4], vec![1], vec![1, 1]]),
    );
    assert_eq!((shot0.rolls[0].kind, shot0.rolls[0].count), ("attack", 1), "Takedown resolves before Rifle (A2)");
    assert_eq!((shot0.rolls[1].kind, shot0.rolls[1].count), ("defense", 1), "unit of [1]: Blast(3) capped at 1");
    assert_eq!(next0.alive[2], 2, "Deadly(3) overkill on a 1-wound pick does not spill to other models");

    // Plain Takedown (no Blast, which ignores cover): reads the picked model's own cover rather than unit majority.
    let plain_sniper = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Long Rifle", 24.0, 1, 1, 0, &["Takedown"])], &[], 0, vec![]);
    let (mut st_cov, statics_cov) = board(
        [plain_sniper, empty_profile("ah"), target, empty_profile("bh")],
        [vec![[0.0, 0.0]], vec![], vec![[15.0, -2.0], [15.0, 3.5], [15.0, 4.5]], vec![]],
        false,
        false,
    );
    land_cover(&statics_cov, &mut st_cov, 2, &forest, seams_now(), None);
    let (_, cov0) = shoot_on_board(&statics_cov, &st_cov, HOLD, &forest, seams0, Tray::supplied(vec![vec![4], vec![4]]));
    assert_eq!(cov0.rolls[1].target, 4, "pick 0 stands in the open despite unit majority in Forest -> 4+");
    let seams1 = Seams { takedown_pick: Some(1), ..seams_now() };
    let (_, cov1) = shoot_on_board(&statics_cov, &st_cov, HOLD, &forest, seams1, Tray::supplied(vec![vec![4], vec![3]]));
    assert_eq!(cov1.rolls[1].target, 3, "pick 1 stands in Forest -> cover 3+");
}

/// ADV 1412-1429, Takedown: may pick any model in the target unit, including a joined Hero, and resolves against the
/// picked model's own special rules (ADV 1427-1429: Hero with Stealth in a unit without Stealth gives -1 to hit).
#[test]
#[ignore = "Z4c finding (C14): activation.rs takedown_choice only enumerates host slots (omitting joined heroes) and sim.rs/dice.rs read host Stealth and Defense instead of the picked model's own"]
fn takedown_can_pick_a_joined_hero_with_its_own_stealth() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Sniper", 24.0, 1, 1, 0, &["Takedown"])], &[], 0, vec![]);
    let host = aofr_profile("b", 4, 5, 2, 1, vec![], &[], 0, vec![vec!["Hero", "Stealth"]]);
    let hero = aofr_profile("bh", 3, 3, 1, 3, vec![], &["Hero", "Stealth"], 0, vec![]);
    let (st, statics) = board(
        [shooter, empty_profile("ah"), host, hero],
        [vec![[0.0, 0.0]], vec![], vec![[15.0, 0.0], [15.0, 1.0]], vec![[15.0, 2.0]]],
        false,
        true,
    );
    let t = Terrain::default();
    let step = step_activation(
        &statics,
        &st,
        "a",
        &t,
        seams_now(),
        &[
            Input::Begin,
            Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
            Input::Choice { id: "takedown_model:a:b".into(), option: String::new() },
        ],
        true,
    );
    match step {
        ActStep::NeedChoice { options, .. } => {
            assert_eq!(options.len(), 3, "target unit has 2 host models + 1 joined Hero = 3 picks, got {options:?}");
        }
        other => panic!("expected NeedChoice for Takedown pick, got {other:?}"),
    }
}

/// ADV 1221-1233, Blast(X): ignores cover, multiplies hits AFTER hit-generating rules (Relentless), and caps total
/// hits per original hit at the number of living models in the target unit (ADV 1231-1233: Blast(3) x 2 hits vs 2
/// models = 4 hits).
#[test]
fn blast_ignores_cover_multiplies_after_relentless_and_caps_at_target_models() {
    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Bombard", 24.0, 1, 1, 0, &["Blast(3)"])],
        &["Relentless"],
        0,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 2, 3, vec![], &[], 0, vec![]);
    let forest = sandbox_terrain(&[([13.0, 0.5], [3.0, 3.0], FOREST)]);
    let (st, statics) = duel(shooter, target, 12.0);
    // Attack roll [6] at 12" (> 9"): Relentless -> 2 hits; Blast(3) capped at 2 target models -> 4 hits; Forest ignored -> 4+.
    let (_, shot) = shoot_on_board(
        &statics,
        &st,
        HOLD,
        &forest,
        seams_now(),
        Tray::supplied(vec![vec![6], vec![4, 4, 4, 4]]),
    );
    let def = shot.rolls.iter().find(|r| r.kind == "defense").unwrap();
    assert_eq!((def.count, def.target), (4, 4), "2 hits x min(Blast 3, 2 models) = 4 hits, cover ignored (4+)");
}

/// ADV 1417-1420, Relentless: shooting over 9" (Hold or Advance, not <= 9") adds +1 hit per unmodified 6; only the
/// original 6 triggers Rending AP(+4).
#[test]
fn relentless_adds_extra_hits_over_9_and_only_original_6_triggers_rending() {
    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Longbow", 24.0, 1, 1, 0, &["Rending"])],
        &["Relentless"],
        0,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let open = Terrain::default();

    // Hold at 10" (> 9"): face [6] -> 1 Rending hit (AP 4 -> save 6+) + 1 plain extra hit (save 4+).
    let (st10, statics10) = duel(shooter.clone(), target.clone(), 10.0);
    let (_, hold10) = shoot_on_board(&statics10, &st10, HOLD, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6], vec![4]]));
    let defs: Vec<(i64, i64)> = hold10.rolls.iter().filter(|r| r.kind == "defense").map(|r| (r.count, r.target)).collect();
    assert_eq!(defs, vec![(1, 6), (1, 4)], "original 6 gets Rending AP(+4) -> 6+, extra hit stays 4+");

    // Advance at 10" (> 9"): still triggers Relentless (2 total defense dice).
    let (_, adv10) = shoot_on_board(&statics10, &st10, ADVANCE, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6], vec![4]]));
    let adv_hits: i64 = adv10.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.count).sum();
    assert_eq!(adv_hits, 2, "Relentless also triggers on Advance over 9\"");

    // Hold at <= 9" (8.95" edge gap, avoids f32 1-ULP rounding over 9.0): no Relentless bonus (1 defense die at 6+ from Rending only).
    let (st9, statics9) = duel(shooter, target, 8.95);
    let (_, hold9) = shoot_on_board(&statics9, &st9, HOLD, &open, seams_now(), Tray::supplied(vec![vec![6], vec![6]]));
    let hits9: i64 = hold9.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.count).sum();
    assert_eq!(hits9, 1, "within 9\" Relentless does not add a hit");
}

/// ADV 1425-1440, Reliable: attacks at Quality 2+, still modified by penalties (Stealth -1 -> 3+) and melee Fatigue (6+).
#[test]
fn reliable_uses_quality_2_plus_with_modifiers_and_fatigue() {
    let shooter = aofr_profile("a", 5, 4, 1, 1, vec![weapon("Repeater", 24.0, 2, 1, 0, &["Reliable", "Assault"])], &[], 0, vec![]);
    let plain = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let stealth = aofr_profile("b", 4, 4, 5, 1, vec![], &["Stealth"], 0, vec![]);
    let open = Terrain::default();
    let hit_target = |statics: &[UnitStatic], st: &State| {
        shoot_on_board(statics, st, HOLD, &open, seams_now(), Tray::seeded(7))
            .1
            .rolls
            .iter()
            .find(|r| r.kind == "attack")
            .unwrap()
            .target
    };

    let (st_plain, statics_plain) = duel(shooter.clone(), plain, 6.0);
    assert_eq!(hit_target(&statics_plain, &st_plain), 2, "Quality 5+ with Reliable shoots on 2+");

    let (st_stealth, statics_stealth) = duel(shooter, stealth, 12.0);
    assert_eq!(hit_target(&statics_stealth, &st_stealth), 3, "Reliable 2+ modified by Stealth -1 -> 3+");

    // ADV 786-789 + 1439-1440: Fatigue applies in melee and overrides Reliable's Quality 2+ to 6+.
    let mut fatigued = st_plain;
    fatigued.fatigued[0] = true;
    fatigued.positions[2] = vec![[1.0 * IN2M, 0.0, 0.0]; 5];
    let charge = Action {
        kind: CHARGE,
        unit: "a".into(),
        dest: None,
        shoot: None,
        charge: Some("b".into()),
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let mut rng = crate::rng::GodotRng::new(0);
    let mut tray = Tray::seeded(7);
    let (_, melee_shot) = resolve_stochastic_tray_on_board(&statics_plain, &fatigued, &charge, &open, seams_now(), &mut rng, &mut tray).unwrap();
    let melee_target = melee_shot.rolls.iter().find(|r| r.kind == "attack").unwrap().target;
    assert_eq!(melee_target, 6, "melee Fatigue overrides Reliable 2+ to 6+");
}

/// ADV 1467-1469, Shred: unmodified Defense results of 1 deal +1 extra wound.
#[test]
fn shred_adds_extra_wound_on_unmodified_defense_1() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Hookbow", 24.0, 3, 1, 0, &["Shred"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 6, 1, vec![], &[], 0, vec![]);
    let (st, statics) = duel(shooter, target, 12.0);
    let open = Terrain::default();
    // 3 hits ([4, 4, 4]); saves [1, 2, 6] -> 2 failed saves + 1 Shred extra wound on the 1 = 3 wounds.
    let (next, shot) = shoot_on_board(
        &statics,
        &st,
        HOLD,
        &open,
        seams_now(),
        Tray::supplied(vec![vec![4, 4, 4], vec![1, 2, 6]]),
    );
    assert_eq!(shot.caused, 3, "2 failed saves + 1 Shred on unmodified 1 = 3 wounds");
    assert_eq!(next.alive[2], 3, "3 of 6 models removed");
}

/// ADV 1299-1300, Assault: a ranged weapon with Assault counts as both a ranged weapon and a melee weapon.
#[test]
fn assault_weapon_counts_as_both_ranged_and_melee() {
    let mut reg = registries();
    let prof = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Throwing Axe", 12.0, 2, 1, 1, &["AP(1)", "Assault"])], &[], 0, vec![]);
    let us = UnitStatic::build_for(&mut reg, &prof, NOW);
    assert_eq!(us.shoot.len(), 1, "ranged profile built");
    assert_eq!((us.shoot[0].range, us.shoot[0].attacks, us.shoot[0].ap), (12, 2, 1));
    assert_eq!(us.melee.len(), 1, "Assault melee copy built");
    assert_eq!((us.melee[0].attacks, us.melee[0].ap), (2, 1));
}

/// ADV 1383-1388, Limited: weapons with Limited may only be used once per game.
#[test]
fn limited_weapon_fires_once_per_game() {
    let shooter = aofr_profile("a", 4, 4, 1, 1, vec![weapon("Fire Bomb", 18.0, 2, 1, 0, &["Limited"])], &[], 0, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (st, statics) = duel(shooter, target, 12.0);
    let open = Terrain::default();

    let (mut after_first, first) = shoot_on_board(&statics, &st, HOLD, &open, seams_now(), Tray::supplied(vec![vec![4, 4], vec![4, 4]]));
    assert_eq!(first.rolls[0].count, 2, "first volley fires Limited weapon");
    assert_eq!(after_first.limited_used[0], vec!["Fire Bomb".to_string()], "weapon marked spent");

    after_first.activated[0] = false;
    let (_, second) = shoot_on_board(&statics, &after_first, HOLD, &open, seams_now(), Tray::seeded(7));
    assert!(second.rolls.is_empty(), "second volley fires 0 attacks");
    assert!(
        second.log.iter().any(|l| l.contains("Limited:") && l.contains("Fire Bomb")),
        "second volley logs Limited exhaustion: {:?}",
        second.log
    );
}

/// ADV 1255-1277, Caster(X): +X tokens per round capped at 6 (including while waiting in reserve/Ambush), must cast
/// before attacking, base 4+ target, +/-1 per token from models within 18" (excluded past 18").
#[test]
fn caster_refills_to_cap_6_even_in_reserve_casts_before_attacking_and_uses_18_in_aura() {
    let main_caster = aofr_profile("a", 4, 4, 1, 3, vec![], &["Caster(3)"], 3, vec![]);
    let ally_caster = aofr_profile("ah", 4, 4, 1, 3, vec![], &["Caster(2)"], 2, vec![]);
    let foe_caster = aofr_profile("b", 4, 4, 1, 3, vec![], &["Caster(2)"], 2, vec![]);
    let (mut st, statics) = board(
        [main_caster, ally_caster, foe_caster, empty_profile("bh")],
        [vec![[0.0, 0.0]], vec![[18.95, 0.0]], vec![[18.95, 0.0]], vec![]],
        false,
        false,
    );

    // Round refill + cap 6 + reserve (dormant) still refills.
    st.casts = vec![0, 0, 0, 0];
    st.dormant[1] = true; // ally waiting in Ambush/reserve
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!((st.casts[0], st.casts[1]), (3, 2), "round refill grants X tokens on-table and in reserve");
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!(st.casts[0], 6, "second refill reaches cap 6");
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!(st.casts[0], 6, "tokens never exceed 6");

    // Must cast before attacking (first die).
    let cast_in = CastInput { seq: 0, caster: "a".into(), spell: "Stinging Spider".into(), targets: vec!["b".into()], base: 4, threshold: 1, ..Default::default() };
    let bad = order_check(
        "a",
        &[
            Input::Begin,
            Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
            Input::Faces(vec![4]),
            Input::Cast(cast_in),
        ],
    );
    assert_eq!(bad, Err((3, "a cast after the first die".to_string())), "casting after attacking is refused");

    // Base 4+ and +/-1 per token clamped to [2, 6].
    assert_eq!((cast_target(CAST_BASE_TARGET, 0, 0), cast_target(4, 2, 0), cast_target(4, 0, 2)), (4, 2, 6));

    // 18" friendly boost and enemy interference aura (base-edge gap: x=19" with 0.5" radii == exact 18.0").
    st.dormant[1] = false;
    let los = vec![true; 4];
    assert_eq!(caster_boost_pool(&statics, &st, 0, 0, &los, seams_now()).len(), 1, "friendly caster at 18\" is in boost pool");
    assert_eq!(interference_pool(&statics, &st, 0, 0, &los, seams_now()).len(), 1, "enemy caster at 18\" is in interference pool");

    // Move both to 19" edge gap (> 18"): both excluded.
    st.positions[1] = vec![[20.0 * IN2M, 0.0, 0.0]];
    st.positions[2] = vec![[20.0 * IN2M, 0.0, 0.0]];
    assert!(caster_boost_pool(&statics, &st, 0, 0, &los, seams_now()).is_empty(), "friendly caster past 18\" excluded");
    assert!(interference_pool(&statics, &st, 0, 0, &los, seams_now()).is_empty(), "enemy caster past 18\" excluded");
}

/// ADV 1261-1263, Caster(X): may try casting one or more spells per activation, but only one try per spell.
#[test]
#[ignore = "Z4c finding (C14): activation.rs cast_check/cast_break/order_check do not forbid duplicate (caster, spell) casts in one activation, so step_activation accepts two tries of the same spell"]
fn caster_may_only_try_each_spell_once_per_activation() {
    let caster = aofr_profile("a", 4, 4, 1, 3, vec![], &["Caster(3)"], 3, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (mut st, statics) = duel(caster, target, 5.0);
    st.casts[0] = 4;
    let open = Terrain::default();
    let cast = |seq: i64| {
        Input::Cast(CastInput {
            seq,
            caster: "a".into(),
            spell: "Stinging Spider".into(),
            targets: vec!["b".into()],
            base: 4,
            threshold: 1,
            ..Default::default()
        })
    };
    let step = step_activation(&statics, &st, "a", &open, seams_now(), &[Input::Begin, Input::Casts, cast(0), cast(1)], true);
    assert!(
        matches!(step, ActStep::Refused { index: 3, .. }),
        "second try of the same spell in one activation must be Refused, got {step:?}"
    );
}

/// ADV 1475-1476, Spell Amplifier: weapon-borne Spell Amplifier grants +1 to casting rolls (4+ -> 3+).
#[test]
fn spell_amplifier_grants_plus_one_to_casting_rolls() {
    let caster = aofr_profile(
        "a",
        4,
        4,
        1,
        3,
        vec![weapon("Shaman Staff", 0.0, 1, 1, 0, &["Spell Amplifier"])],
        &["Caster(2)"],
        2,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (mut st, statics) = duel(caster, target, 5.0);
    st.casts[0] = 2;
    assert_eq!(statics[0].spell_amplifier_casting_mod, 1, "Spell Amplifier stamps +1 casting mod");

    let c = CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "Stinging Spider".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        ..Default::default()
    };
    // Forced cast die [3] succeeds at 3+ (4+ lowered by +1 Spell Amplifier); 3 damage hits saved by [4, 4, 4].
    let mut tray = Tray::supplied(vec![vec![3], vec![4, 4, 4]]);
    let mut shot = ShootResult::default();
    let end = tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], Cover::Recorded(None), seams_now(), &mut tray, &mut shot);
    assert_eq!(end, CastEnd::Landed, "roll of 3 lands at 3+ with Spell Amplifier");
    assert_eq!(shot.rolls[0].target, 3, "cast roll target lowered from 4+ to 3+");
}

/// ADV 685-713, Multiple Weapon Types and Shooting Sequence: split fire requires distinct targets and locks after
/// declaration; two weapon types split across two distinct enemy targets fire at both; aofr shooting casualties are
/// removed from the back row (highest slot indices first).
#[test]
fn multiple_weapon_types_split_and_back_row_casualties() {
    assert_eq!(split_target_pick(false, 1, 1), SplitTargetPick::Duplicate);
    assert_eq!(split_target_pick(false, 1, 2), SplitTargetPick::Accept);
    assert_eq!(split_target_pick(true, 1, 2), SplitTargetPick::Locked);

    let shooter = aofr_profile(
        "a",
        4,
        4,
        1,
        1,
        vec![weapon("Bow", 24.0, 2, 1, 0, &[]), weapon("Sling", 24.0, 2, 1, 0, &[])],
        &[],
        0,
        vec![],
    );
    let target_b = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let target_bh = aofr_profile("bh", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (st, statics) = board(
        [shooter, empty_profile("ah"), target_b, target_bh],
        [
            vec![[0.0, 0.0]],
            vec![],
            (0..5).map(|k| [12.0, k as f64]).collect(),
            (0..5).map(|k| [12.0, -5.0 - k as f64]).collect(),
        ],
        false,
        false,
    );
    let action = Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: Some(vec![
            SplitShot { member: "a".into(), weapon: "Bow".into(), target: "b".into() },
            SplitShot { member: "a".into(), weapon: "Sling".into(), target: "bh".into() },
        ]),
        traced: None,
        teleport: None,
    };
    let open = Terrain::default();
    let mut rng = crate::rng::GodotRng::new(0);
    // Bow hits b twice (both fail save -> 2 back-row casualties on b: slots 4 and 3); Sling hits bh twice (both saved).
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![1, 1], vec![4, 4], vec![4, 4]]);
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &open, seams_now(), &mut rng, &mut tray).unwrap();
    assert_eq!(shot.attacked, vec![2, 3], "both distinct split targets attacked");
    assert_eq!(next.positions[2], st.positions[2][..3], "aofr shooting casualties remove from back row (slots 4, 3)");
}
