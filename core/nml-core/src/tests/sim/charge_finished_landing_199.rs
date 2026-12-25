//! What a declared charge really does, from `EPOCH_199_MARK_GRANTS` (GF / AoF 3.6 Charge Moves, 3.6.1 Dangerous Terrain).
//!
//! The declaration asked only whether a model may pay its last step into contact. The carrying out also stopped when a friend
//! that stays was in the way of that step, or ended on a forbidden spot: the core's own act played such a charge as one that
//! falls short, the table refused it. Now the close-in finishes the landing where it is solved. It takes ground that costs
//! nothing first, then Dangerous ground with the unit's one test; without any legal way the charge is not declared.

use super::*;
use crate::acts::{read_act_header, EPOCH_199_MARK_GRANTS as LIVE};
use crate::mv::step::MoveRules;
use crate::state::ProfileCache;
use crate::terrain::{CellParams, PlainTerrain, Terrain, CONTAINER, DANGEROUS, RUINS};
use serde_json::json;

pub(super) const R_IN: f64 = 0.63;
const BAND_IN: f64 = 12.0;

fn profile(id: &str, models: usize) -> String {
    format!(r#""{id}":{{"unit_id":"{id}","name":"{id}","quality":4,"defense":4,"tough":1,"wounds_max":{w},"model_count":{models},
        "caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},
        "weapons":[{{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":[]}}]}}"#, w = json!(vec![1; models]))
}

/// The charger `a` and the target `b` at these spots (table-centred inches), 32 mm bases, one wound and one Blade a model.
pub(super) fn scene(a: &[[f64; 2]], b: [f64; 2]) -> (State, Vec<UnitStatic>) {
    let head = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{},{}}}}}"#, profile("a", a.len()), profile("b", 1));
    let unit = |player: i64, at: &[[f64; 2]]| {
        let pos: Vec<[f64; 3]> = at.iter().map(|p| [p[0] * IN2M, 0.0, p[1] * IN2M]).collect();
        let n = pos.len();
        json!({"player": player, "alive": n, "wounds": vec![1; n], "radii": vec![R_IN * IN2M; n], "positions": pos,
            "in_cover": false, "shaken": false, "fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0,
            "aircraft": false, "dormant": false, "ambush_arrived_round": -1, "earliest_arrival_round": -1,
            "wound_frac": 0.0, "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {},
            "attached": [], "attached_to": ""})
    };
    let plain = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": unit(1, a), "b": unit(2, &[b])}});
    let mut cache = ProfileCache::new(read_act_header(&head).expect("header").profiles);
    let st = crate::io::state_from_json(&plain.to_string(), &mut cache, &mut None).expect("state");
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics = st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, LIVE)).collect();
    (st, statics)
}

/// Painted 3" cells `[cx, cz, kind]`; cell 15 starts at 0", 16 at 3".
pub(super) fn board(cells: &[[i32; 3]]) -> Terrain {
    Terrain::build(&PlainTerrain {
        cells: cells.iter().map(|c| c.map(f64::from)).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// Three models abreast, 13" from the target: the nearest one's last step is blocked by a friend that stays.
const BLOCKED: [[f64; 2]; 3] = [[-2.0, 0.0], [-0.7, 0.0], [0.6, 0.0]];
const TARGET: [f64; 2] = [0.6, 13.0];

pub(super) fn declared(a: &[[f64; 2]], b: [f64; 2], t: &Terrain, epoch: u32) -> bool {
    MoveRules { rules_epoch: epoch }.charge_reach(&scene(a, b).0, t, 0, 1, BAND_IN, true).expect("a board").reaches
}

/// The whole act, once per seed: (the dice of each Dangerous test before the melee, a loss by it, the melee was fought, the
/// log). The step back after the melee is a move of its own with a test of its own, so it is not counted.
pub(super) fn played(a: &[[f64; 2]], b: [f64; 2], t: &Terrain, epoch: u32) -> Vec<(Vec<i64>, bool, bool, Vec<String>)> {
    let (st, statics) = scene(a, b);
    let action = Action { kind: CHARGE, unit: "a".into(), dest: None, shoot: None, charge: Some("b".into()), patient: false,
        split: None, traced: None, teleport: None };
    let seams = Seams { movement: true, hero_attach: true, rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    (0..40).map(|seed| {
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, t, seams, &mut crate::rng::GodotRng::new(seed),
            &mut Tray::seeded(seed)).expect("the act");
        let tests: Vec<_> = shot.rolls.iter().take_while(|r| r.kind == "attack" && r.target == DANGEROUS_TARGET).collect();
        (tests.iter().map(|r| r.count).collect(), tests.iter().any(|r| r.faces.contains(&1)), shot.rolls.len() > tests.len(), shot.log.clone())
    }).collect()
}

/// Each act takes exactly this one test and then fights, unless the test cost it a model; the log names the close-in.
fn assert_tests_once_and_fights(acts: Vec<(Vec<i64>, bool, bool, Vec<String>)>, dice: i64) {
    assert!(acts.iter().any(|a| !a.1) && acts.iter().any(|a| a.1), "seeds with and without a loss");
    for (tests, lost, fought, log) in acts {
        assert_eq!(tests, vec![dice], "{log:?}");
        assert!(lost || fought && log.iter().any(|l| l.contains("close in to base contact")), "{log:?}");
    }
}

/// The landing owes its test already (its way crosses the cell x -3" to 0", z 3" to 6"): the close-in finishes it across the
/// same ground and adds no second test; a ruin counts as Dangerous here, every way is over 6". Below, the unit took the test
/// and then fell short.
#[test]
fn a_landing_that_owes_its_test_keeps_that_one_and_fights() {
    for kind in [DANGEROUS, RUINS] {
        let t = board(&[[14, 16, kind]]);
        assert!(declared(&BLOCKED, TARGET, &t, LIVE));
        assert_tests_once_and_fights(played(&BLOCKED, TARGET, &t, LIVE), 3);
        for (tests, _, fought, log) in played(&BLOCKED, TARGET, &t, LIVE - 1).into_iter().filter(|a| !a.1) {
            assert!(tests == [3] && !fought, "{log:?}");
        }
    }
}

/// Two containers narrow the way, a Dangerous cell or a ruin lies beside it: the landing owes nothing, only the last way into
/// contact crosses that cell. The close-in takes it and brings the unit's one test, one die per wound left.
#[test]
fn a_close_in_that_must_cross_dangerous_ground_brings_the_one_test() {
    let row = |x: f64, n: i64| (0..n).map(|i| [x - 1.3 * i as f64, 0.0]).collect::<Vec<[f64; 2]>>();
    for (n, x, b, cells) in [(5, 0.7, [-2.8, 12.9], [[13, 16, CONTAINER], [16, 17, CONTAINER], [15, 18, DANGEROUS]]),
        (3, 0.2, [-0.1, 13.0], [[15, 16, CONTAINER], [16, 16, CONTAINER], [13, 17, RUINS]])] {
        let (a, t) = (row(x, n), board(&cells));
        assert!(declared(&a, b, &t, LIVE));
        assert_tests_once_and_fights(played(&a, b, &t, LIVE), n);
        assert!(played(&a, b, &t, LIVE - 1).iter().all(|p| p.0.is_empty()));
        let land = MoveRules { rules_epoch: LIVE }.charge_move(&scene(&a, b).0, &t, 0, 1, BAND_IN, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert_eq!((land.notes.dangerous_dice, land.notes.unstable), (n, n == 3), "the reason in the log: a ruin or Dangerous ground");
    }
}

/// The target stands in a field of ruins: the landing owes its test, and that one test lets the models behind it close in too,
/// as many as on open ground. Without it they would stay outside the field.
#[test]
fn the_test_of_the_landing_lets_the_others_follow_through_ruins() {
    let row: Vec<[f64; 2]> = (0..5).map(|i| [2.6 - 1.3 * f64::from(i), 0.0]).collect();
    let field: Vec<[i32; 3]> = (12..18).flat_map(|x| (17..20).map(move |z| [x, z, RUINS])).collect();
    let line = |t: &Terrain| played(&row, [0.0, 11.0], t, LIVE).iter().find(|a| !a.1).expect("a test without a loss").3.iter()
        .find(|l| l.contains("close in to base contact")).cloned();
    let (open, ruins) = (line(&board(&[])), line(&board(&field)));
    assert!(open.is_some() && ruins == open, "{open:?} / {ruins:?}");
    assert!(played(&row, [0.0, 11.0], &board(&field), LIVE).iter().all(|a| a.0 == [5]));
}

/// The close-in finished the landing and the test then costs the unit its first model: the snap and the close-in at the melee
/// give no survivor a second way on top of the first, so nobody ends more than 12" from where it started.
#[test]
fn a_loss_on_the_way_gives_no_survivor_more_than_its_band() {
    let a: Vec<[f64; 2]> = (0..6).map(|i| [-1.3 - 1.3 * f64::from(i / 2), -1.3 * f64::from(i % 2)]).collect();
    let t = board(&[[14, 17, DANGEROUS], [14, 18, CONTAINER], [15, 16, DANGEROUS], [12, 16, CONTAINER]]);
    let ((st, _), rules) = (scene(&a, [-3.2, 10.4]), MoveRules { rules_epoch: LIVE });
    let land = rules.charge_move(&st, &t, 0, 1, BAND_IN, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
    assert!(land.notes.closed_in > 0 && land.notes.dangerous_dice == 6);
    let mut next = st.clone();
    land.place(&mut next);
    land_wounds(&mut next, 0, 1);
    rules.snap_charge_state_per_model(&mut next, 0, 1, &land.arcs(), land.budget_in, true);
    rules.charge_close_in_state(&mut next, &st, &t, 0, 1, &land.arcs(), land.budget_in, true, land.toll(LIVE));
    for (from, to) in st.positions[0][1..].iter().zip(&next.positions[0]) {
        let way = (to[0] - from[0]).hypot(to[2] - from[2]) / IN2M;
        assert!(way <= BAND_IN + 0.01, "{way} in");
    }
}

/// On open ground the same charge fights without a test; behind a container there is no way, so it is not declared.
#[test]
fn open_ground_costs_no_test_and_a_container_leaves_no_charge() {
    let open = board(&[]);
    assert!(declared(&BLOCKED, TARGET, &open, LIVE));
    assert!(played(&BLOCKED, TARGET, &open, LIVE).iter().all(|a| a.0.is_empty() && a.2));
    let shut = board(&[[14, 16, CONTAINER]]);
    assert_eq!([LIVE - 1, LIVE].map(|e| declared(&BLOCKED, TARGET, &shut, e)), [true, false]);
}

/// The last step into contact is paid but ends inside a container (cell x -3" to 0", z 6" to 9"): from 199 the charger touches
/// the target at another spot. Below, it stood in the container, and the table refused the declared charge.
#[test]
fn a_last_step_into_a_container_takes_another_spot() {
    let (st, _) = scene(&[[3.0, 0.0]], [0.0, 9.7]);
    let t = board(&[[14, 17, CONTAINER]]);
    let refused = |epoch: u32| {
        let rules = MoveRules { rules_epoch: epoch };
        assert!(rules.charge_reach(&st, &t, 0, 1, BAND_IN, true).expect("a board").reaches);
        let mut land = rules.charge_move(&st, &t, 0, 1, BAND_IN, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert!(land.snap_charge(&st, 1, epoch).is_some_and(|s| s >= 0.0), "{epoch}: in contact");
        crate::mv::legal::move_new_illegal(&st, &t, &land, true, false, epoch).1.iter().map(|i| i.kind).collect::<Vec<_>>()
    };
    assert_eq!([LIVE - 1, LIVE].map(refused), [vec!["forbidden_rest"], vec![]]);
}

/// `a` flies, and a wall runs along z = 7.9".
fn flier_and_wall(a: [f64; 2], b: [f64; 2]) -> (State, Terrain) {
    let (mut st, _) = scene(&[a], b);
    let mut list = st.profiles.list.clone();
    list[st.roster.profile[0]].special_rules.push("Flying".into());
    st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: st.profiles.index.clone() });
    let t = Terrain::build(&PlainTerrain {
        walls: vec![[[-24.0 * IN2M, 7.9 * IN2M], [24.0 * IN2M, 7.9 * IN2M]]],
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    (st, t)
}

/// A flier's way crosses a wall, but no base ends on one. Its landing touches the target right on the wall (z = 7.9"): from 199
/// it takes a contact spot beside it. Below, the declared charge ended on the wall, and the table refused it.
#[test]
fn a_flier_that_touches_the_target_on_a_wall_takes_another_spot() {
    let (st, t) = flier_and_wall([0.0, 0.0], [0.0, 9.0]);
    let refused = |epoch: u32| {
        let rules = MoveRules { rules_epoch: epoch };
        assert!(rules.charge_reach(&st, &t, 0, 1, BAND_IN, true).expect("a board").reaches, "{epoch}: declared");
        let mut land = rules.charge_move(&st, &t, 0, 1, BAND_IN, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
        assert!(land.snap_charge(&st, 1, epoch).is_some_and(|s| s >= 0.0), "{epoch}: in contact");
        crate::mv::legal::move_new_illegal(&st, &t, &land, true, false, epoch).1.iter().map(|i| i.kind).collect::<Vec<_>>()
    };
    assert_eq!([LIVE - 1, LIVE].map(refused), [vec!["forbidden_rest"], vec![]]);
}

/// Only a charger that came to touch there is placed again: one that stood on the wall in contact stays, and below 199 both do.
#[test]
fn a_model_that_stood_on_the_wall_already_is_not_moved() {
    let (st, t) = flier_and_wall([0.0, 7.74], [0.0, 9.0]);
    let moved = |from: [f64; 2], epoch: u32| crate::mv::close_in::table_charge_close_in(&st, &t, 0, 1, &[[from[0] * IN2M, 0.0, from[1] * IN2M]],
        BAND_IN, crate::mv::close_route::Toll::Free, epoch).expect("the origins line up").0;
    assert_eq!([LIVE - 1, LIVE].map(|e| moved([0.0, 0.0], e)), [0, 1], "came to touch on the wall");
    assert_eq!([LIVE - 1, LIVE].map(|e| moved([0.0, 7.74], e)), [0, 0], "stood there");
}
