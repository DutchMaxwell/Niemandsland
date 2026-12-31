//! Human charge door tests: placed CHARGE, 7 melee `wound_alloc` phases (incl. joined heroes and shared
//! pool + Deadly picks), melee `takedown_model`, and `post_melee:<unit>` free-answer consolidation / pull-back.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_114_ARRIVAL_LAYOUT, EPOCH_115_PLACED_CHARGE, PENDING_EPOCH_PARRY_PICK};
use crate::state::{Kit, Profiles, Roster};
use crate::terrain::{CellParams, PlainTerrain};
use crate::unit::{Ctx, ShootProfile};
use crate::IN2M;
use std::rc::Rc;
use Input::{Begin, Choice, Faces, Intent, Placed};

fn flat_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: CellParams {
            table_size_feet: [4.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn melee_seams() -> Seams {
    Seams {
        rules_epoch: CURRENT_RULES_EPOCH,
        tray_exact: true,
        hero_attach: true,
        hero_last: true,
        consolidate: true,
        ..Seams::default()
    }
}

fn blade(attacks: i64, count: i64) -> ShootProfile {
    ShootProfile { name: "Blade".into(), attacks, count, range: 0, ..Default::default() }
}

fn kit(w: u16, tough: i64) -> Kit {
    Kit { weapons: vec![w], equipment: 0, wounds_max: tough }
}

/// 2-unit melee fixture: `"a"` (player 1, `n_a` models at x = 0, Tough `t_a`) and `"b"` (player 2, `n_b` models at
/// x = `gap_in`, Tough `t_b`), plus two far-away spare units (`"a2"`, `"b2"` at ±20" z) so neither side is alone unless
/// desired. All models have 0.5" base radius.
#[allow(clippy::too_many_arguments)]
fn melee_line(gap_in: f64, n_a: usize, t_a: i64, a_melee: Vec<ShootProfile>, n_b: usize, t_b: i64, b_melee: Vec<ShootProfile>) -> (State, Vec<UnitStatic>) {
    let mut st = crate::sim::tests::four_unit_line();
    let keys = vec!["a".to_string(), "a2".to_string(), "b".to_string(), "b2".to_string()];
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    st.profiles = Rc::new(Profiles { list: vec![p; 4], index: Default::default() });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = vec![
        (0..n_a).map(|k| at(0.0, 1.5 * k as f64)).collect(),
        vec![at(-20.0, 20.0)],
        (0..n_b).map(|k| at(gap_in, 1.5 * k as f64)).collect(),
        vec![at(20.0, 20.0)],
    ];
    st.radii = Rc::new(vec![vec![0.5 * IN2M; n_a], vec![0.5 * IN2M], vec![0.5 * IN2M; n_b], vec![0.5 * IN2M]]);
    st.wounds = vec![vec![t_a; n_a], vec![1], vec![t_b; n_b], vec![1]];
    st.alive = vec![n_a as i64, 1, n_b as i64, 1];
    st.player = vec![1, 1, 2, 2];
    st.attached = Rc::new(vec![Vec::new(); 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.kits = vec![
        Rc::new((0..n_a).map(|k| kit((k + 1) as u16, t_a)).collect()),
        Rc::new(vec![kit(1, 1)]),
        Rc::new((0..n_b).map(|k| kit((k + 1) as u16, t_b)).collect()),
        Rc::new(vec![kit(1, 1)]),
    ];
    let unit = |name: &str, n: usize, t: i64, melee: Vec<ShootProfile>| UnitStatic {
        name: name.into(),
        melee,
        model_count: n as i64,
        wounds_max: vec![t; n],
        ctx: Ctx { quality: 3, defense: 4, tough: t, models: n as i64, rules_epoch: CURRENT_RULES_EPOCH, ..Default::default() },
        ..Default::default()
    };
    let statics = vec![
        unit("Charger", n_a, t_a, a_melee),
        unit("SpareA", 1, 1, vec![]),
        unit("Defender", n_b, t_b, b_melee),
        unit("SpareB", 1, 1, vec![]),
    ];
    (st, statics)
}

fn charge_intent(target: &str) -> Input {
    Intent { kind: CHARGE, shoot: None, split: None, charge: Some(target.into()), no_step: true, no_defender_step: false, teleport: None }
}

/// Drive a charge to its next non-roll answer (`NeedChoice`, `Refused`, `Done`), feeding hits (6) on attacks, fails (1)
/// on defense, passes (6) on morale unless overridden by `face_fn`.
fn drive_charge(
    statics: &[UnitStatic],
    st: &State,
    terrain: &Terrain,
    t: Vec<Input>,
    face_fn: impl Fn(&str, usize) -> Vec<u8>,
) -> ActStep {
    drive_charge_at(melee_seams(), statics, st, terrain, t, face_fn)
}

/// `drive_charge` at the given seams (an epoch leg).
fn drive_charge_at(
    seams: Seams,
    statics: &[UnitStatic],
    st: &State,
    terrain: &Terrain,
    mut t: Vec<Input>,
    face_fn: impl Fn(&str, usize) -> Vec<u8>,
) -> ActStep {
    for _ in 0..48 {
        match step_activation(statics, st, "a", terrain, seams, &t, true) {
            ActStep::NeedRoll { faces, kind, .. } => t.push(Faces(face_fn(kind, faces))),
            other => return other,
        }
    }
    panic!("charge did not settle: {t:?}")
}

fn hit_fail_pass(kind: &str, n: usize) -> Vec<u8> {
    vec![if kind == "defense" { 1 } else { 6 }; n]
}

fn hit_fail_rout(kind: &str, n: usize) -> Vec<u8> {
    vec![if kind == "defense" || kind == "morale" { 1 } else { 6 }; n]
}

/// What comes before the blows is no part of the strike: a healing die has no number, and the strike's own rolls count from 0.
#[test]
fn a_healing_die_before_the_blows_is_none_of_them() {
    for mend in [false, true] {
        let (mut st, mut statics) = melee_line(2.0, 1, 4, vec![blade(2, 1)], 1, 4, vec![blade(1, 1)]);
        statics[0].mend_active = mend;
        st.wounds[0] = vec![2];
        let (mut t, mut strikes) = (vec![Begin, charge_intent("b")], Vec::new());
        while let ActStep::NeedRoll { faces, kind, strike, .. } = step_activation(&statics, &st, "a", &flat_board(), melee_seams(), &t, true) {
            t.push(Faces(hit_fail_pass(kind, faces)));
            strikes.push(strike);
        }
        let first = usize::from(mend);
        assert!(strikes.len() > first + 1, "fixture: no melee: {strikes:?}");
        assert_eq!(strikes, (0..strikes.len()).map(|i| i.checked_sub(first)).collect::<Vec<_>>(), "Mend: {mend}");
    }
}

fn parry_line(a_melee: Vec<ShootProfile>) -> (State, Vec<UnitStatic>) {
    let (st, mut units) = melee_line(6.0, 1, 1, a_melee, 1, 3, vec![]);
    units[2].ctx.parry_dice = 1;
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK; }
    (st, units)
}

fn parry_seams(human_seats: u32) -> Seams {
    Seams { human_seats, rules_epoch: PENDING_EPOCH_PARRY_PICK, ..melee_seams() }
}

fn parry_run(units: &[UnitStatic], st: &State, parry_face: u8, answers: Vec<Input>) -> ActStep {
    let mut t = vec![Begin, charge_intent("b")];
    t.extend(answers);
    drive_charge_at(parry_seams(1 << 2), units, st, &flat_board(), t, |kind, n| {
        vec![if kind == "parry" { parry_face } else if kind == "defense" { 1 } else { 6 }; n]
    })
}

fn parry_run_faces(units: &[UnitStatic], st: &State, parry_faces: [u8; 2], answers: Vec<Input>) -> ActStep {
    let mut t = vec![Begin, charge_intent("b")];
    t.extend(answers);
    drive_charge_at(parry_seams(1 << 2), units, st, &flat_board(), t, |kind, n| match kind {
        "defense" => vec![1; n],
        "parry" => parry_faces[..n].to_vec(),
        _ => vec![6; n],
    })
}

// ---- Placed CHARGE + 4 core melee wound_alloc phases + melee takedown + joined-hero model set ----

#[test]
fn r6_placed_charge_lands_where_placed_and_no_placement_is_unchanged() {
    let terrain = flat_board();
    let (mut st, statics) = melee_line(8.0, 2, 1, vec![blade(4, 2)], 2, 1, vec![]);
    // Remove spares so consolidation has no objective or other enemy to chase: end positions = charge landing.
    st.alive[1] = 0;
    st.positions[1].clear();
    st.wounds[1].clear();
    st.alive[3] = 0;
    st.positions[3].clear();
    st.wounds[3].clear();
    // Place model 0 in base contact with b[0] at (8", 0) (radius 0.5" + 0.5" = 1.0" -> x = 7.0"),
    // and model 1 trailing at (6.0", 1.5") (in coherency, deliberately NOT closed in to x = 7.0").
    let placed_at = vec![[7.0 * IN2M, 0.0, 0.0], [6.0 * IN2M, 0.0, 1.5 * IN2M]];
    let t = vec![Begin, Placed { pose: None, free: false, at: placed_at.clone(), trails: vec![] }, charge_intent("b")];
    let ActStep::Done { state: end, .. } = drive_charge(&statics, &st, &terrain, t, hit_fail_pass) else {
        panic!("placed charge must resolve Done");
    };
    assert_eq!(end.alive[2], 0, "fixture: charger wipes defender");
    assert!((end.positions[0][0][0] - placed_at[0][0]).abs() < 1e-4, "model 0 lands where placed: {:?}", end.positions[0]);
    assert!((end.positions[0][1][0] - placed_at[1][0]).abs() < 1e-4, "model 1 lands where placed (no charge_close_in): {:?}", end.positions[0]);
    // Without Placed, existing AI charge_move still runs and lands identically to a seeded charge.
    let no_placed = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass);
    assert!(matches!(no_placed, ActStep::Done { state, .. } if state.alive[2] == 0));
}

/// ADR 0002 legs of `EPOCH_115_PLACED_CHARGE`: below it a recorded placed CHARGE replays as before (the placement is
/// ignored, the core's own charge move lands, a short placement is not refused); from it the placement is the landing.
#[test]
fn placed_charge_is_the_landing_only_from_epoch_115_placed_charge() {
    let terrain = flat_board();
    let (mut st, statics) = melee_line(8.0, 1, 1, vec![blade(2, 1)], 1, 1, vec![]);
    for spare in [1, 3] {
        // No spare to consolidate toward: the end position is the charge landing.
        st.alive[spare] = 0;
        st.positions[spare].clear();
        st.wounds[spare].clear();
    }
    let old = Seams { rules_epoch: EPOCH_114_ARRIVAL_LAYOUT, ..melee_seams() };
    let new = Seams { rules_epoch: EPOCH_115_PLACED_CHARGE, ..melee_seams() };
    let spot = |x: f64, z: f64| vec![Begin, Placed { pose: None, free: false, at: vec![[x * IN2M, 0.0, z * IN2M]], trails: vec![] }, charge_intent("b")];
    let end = |s: ActStep| match s {
        ActStep::Done { state, lines, .. } => (state.positions[0].clone(), lines.iter().map(|l| l.text.clone()).collect::<Vec<_>>()),
        other => panic!("the charge must resolve Done, got {other:?}"),
    };
    let unplaced = end(drive_charge_at(old, &statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass));
    let old_placed = end(drive_charge_at(old, &statics, &st, &terrain, spot(7.0, 0.3), hit_fail_pass));
    assert_eq!(old_placed, unplaced, "below the epoch the placement is ignored: byte-identical to the core's own charge");
    assert!(matches!(drive_charge_at(old, &statics, &st, &terrain, spot(5.0, 0.0), hit_fail_pass), ActStep::Done { .. }),
        "below the epoch a short placement is not refused");
    let new_placed = end(drive_charge_at(new, &statics, &st, &terrain, spot(7.0, 0.3), hit_fail_pass));
    assert!((new_placed.0[0][2] - 0.3 * IN2M).abs() < 1e-4, "from the epoch the model lands where placed: {:?}", new_placed.0);
    assert_ne!(new_placed, unplaced, "from the epoch the placement moves the landing");
    assert!(matches!(drive_charge_at(new, &statics, &st, &terrain, spot(5.0, 0.0), hit_fail_pass), ActStep::Refused { index: 1, .. }),
        "from the epoch a short placement is refused");
}

#[test]
fn r6_placed_charge_no_contact_and_over_allowance_are_refused_before_any_roll() {
    let terrain = flat_board();
    let (st, statics) = melee_line(8.0, 1, 1, vec![blade(2, 1)], 1, 1, vec![blade(1, 1)]);
    // 2" away from b (at x = 5.0", b at 8.0", radii 0.5"+0.5" -> edge gap 2.0" > 1.0"): refused before any roll.
    let short = vec![Begin, Placed { pose: None, free: false, at: vec![[5.0 * IN2M, 0.0, 0.0]], trails: vec![] }, charge_intent("b")];
    match step_activation(&statics, &st, "a", &terrain, melee_seams(), &short, true) {
        ActStep::Refused { index: 1, reason } => assert!(reason.contains("base contact"), "{reason}"),
        other => panic!("no-contact placed charge must be Refused, got {other:?}"),
    }
    // Over 12" charge allowance (b at 16", placed at 15" -> walked 15" > 12"): refused with allowance reason.
    let (st_far, statics_far) = melee_line(16.0, 1, 1, vec![blade(2, 1)], 1, 1, vec![blade(1, 1)]);
    let over = vec![Begin, Placed { pose: None, free: false, at: vec![[15.0 * IN2M, 0.0, 0.0]], trails: vec![] }, charge_intent("b")];
    match step_activation(&statics_far, &st_far, "a", &terrain, melee_seams(), &over, true) {
        ActStep::Refused { index: 1, reason } => assert!(reason.contains("allowance"), "{reason}"),
        other => panic!("over-allowance placed charge must be Refused, got {other:?}"),
    }
}

#[test]
fn r6_melee_wound_alloc_impact_counter_strike_back_differ_from_auto() {
    let terrain = flat_board();
    // (1) impact: Charger with Impact(2) charges 2x Tough(3) Defender (no melee attacks so only Impact wounds).
    let (st, mut statics) = melee_line(6.0, 2, 3, vec![], 2, 3, vec![]);
    statics[0].ctx.impact = 1; // 2 models * Impact(1) = 2 dice -> 2 hits -> 2 wounds on Defender
    let id = "wound_alloc:a:b:melee:impact";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, options, owner, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "b"));
            assert_eq!(options, vec!["slot:0", "slot:1"]);
        }
        other => panic!("impact wound_alloc must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "impact allocation must differ from automatic");
    assert_eq!(pick_s.wounds[2], vec![3, 1], "slot 1 took the 2 impact wounds");

    // (2) counter: 2x Tough(3) Charger charges Counter Defender (2 Counter hits -> 2 wounds on Charger).
    let mut counter_w = blade(2, 1);
    counter_w.counter = true;
    counter_w.counter_strikes_first = Some(true);
    let (st, statics) = melee_line(6.0, 2, 3, vec![], 2, 3, vec![counter_w]);
    let id = "wound_alloc:b:a:melee:counter";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "a")),
        other => panic!("counter wound_alloc must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[0], auto_s.wounds[0], "counter allocation must differ from automatic");
    assert_eq!(pick_s.wounds[0], vec![3, 1]);

    // (3) strike + (4) back: 2x Tough(3) vs 2x Tough(3), 2 attacks each -> 2 wounds each side.
    let (st, statics) = melee_line(6.0, 2, 3, vec![blade(2, 1)], 2, 3, vec![blade(2, 1)]);
    let strike_id = "wound_alloc:a:b:melee:strike";
    let back_id = "wound_alloc:b:a:melee:back";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: strike_id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (strike_id, "b")),
        other => panic!("strike wound_alloc must open NeedChoice, got {other:?}"),
    }
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: strike_id.into(), option: "slot:1,slot:1".into() }, Choice { id: back_id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (back_id, "a")),
        other => panic!("back wound_alloc must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![
        Begin, charge_intent("b"),
        Choice { id: strike_id.into(), option: "slot:1,slot:1".into() },
        Choice { id: back_id.into(), option: "slot:1,slot:1".into() },
    ], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "strike alloc differs");
    assert_ne!(pick_s.wounds[0], auto_s.wounds[0], "back alloc differs");
    assert_eq!((&pick_s.wounds[2], &pick_s.wounds[0]), (&vec![3, 1], &vec![3, 1]));
}

#[test]
fn r6_melee_takedown_model_opens_and_differs_from_auto() {
    let terrain = flat_board();
    let mut td = blade(1, 1);
    td.takedown = true;
    let (st, statics) = melee_line(6.0, 1, 3, vec![td], 2, 3, vec![]);
    let id = "takedown_model:a:b:melee";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, options, owner, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "a"));
            assert_eq!(options, vec!["slot:0", "slot:1"]);
        }
        other => panic!("melee takedown_model must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:0".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "takedown pick slot:0 must differ from automatic slot:1");
    assert_eq!(pick_s.wounds[2], vec![2, 3]);
}

/// Rules must log: a melee Takedown names the model it took, in the volley's shape ("Takedown (<weapon>): the <label> of
/// <unit> is killed"), whether the owner picked it or the core did. A log line moves no outcome.
#[test]
fn a_melee_takedown_names_the_picked_model_in_the_battle_log() {
    let terrain = flat_board();
    let mut td = blade(1, 1);
    td.takedown = true;
    td.deadly = 3;
    let (st, statics) = melee_line(6.0, 1, 3, vec![td], 2, 3, vec![]);
    let picked = vec![Begin, charge_intent("b"), Choice { id: "takedown_model:a:b:melee".into(), option: "slot:0".into() }];
    for t in [picked, vec![Begin, charge_intent("b")]] {
        let ActStep::Done { lines, .. } = drive_charge(&statics, &st, &terrain, t, hit_fail_pass) else { panic!("the charge must resolve") };
        let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        assert!(said.contains(&"Takedown (Blade): the Tough(3) model of Defender is killed"), "no line names the Takedown pick: {said:?}");
    }
}

/// EPOCH_131_REGIMENT_BACK_ROW at the step API: a 4-model `aofr` defender (a regiment on the table) charged by blades.
/// Plain wounds land on its back row from 131 (below, the casualty rank's pick). A Takedown strike lands on the model it
/// picks on BOTH legs, and the landing names that slot: AoF:R 3.5.1 p.16 "may pick any model in the target unit"; the
/// table's half of a picked regiment death comes in its own change. Returns the defender's surviving capture slots (read
/// from each survivor's kit: `melee_line` gives slot k weapon k + 1; a pile-in moves the models) and the slots the
/// landings named.
fn regiment_charge(epoch: u32, melee: Vec<ShootProfile>, t: Vec<Input>) -> (Vec<i64>, Vec<usize>) {
    let (mut st, mut statics) = melee_line(6.0, 1, 3, melee, 4, 1, vec![]);
    let mut list = st.profiles.list.clone();
    list[2].game_system = "aofr".into();
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    statics.iter_mut().for_each(|s| s.ctx.rules_epoch = epoch);
    let seams = Seams { rules_epoch: epoch, ..melee_seams() };
    let ActStep::Done { state, landings, .. } = drive_charge_at(seams, &statics, &st, &flat_board(), t, hit_fail_pass) else { panic!() };
    let named = landings.iter().filter(|l| l.unit == 2).flat_map(|l| l.models.iter().map(|m| m.slot)).collect();
    (state.kits[2].iter().map(|k| i64::from(k.weapons[0]) - 1).collect(), named)
}

#[test]
fn a_regiment_loses_its_back_row_to_plain_wounds_and_the_takedown_pick_to_a_takedown_from_131() {
    use crate::acts::{EPOCH_130_SPEED_FEAT_FAMILY as OLD, EPOCH_131_REGIMENT_BACK_ROW as NEW};
    let charge = vec![Begin, charge_intent("b")];
    let (old, _) = regiment_charge(OLD, vec![blade(2, 1)], charge.clone());
    let (new, named) = regiment_charge(NEW, vec![blade(2, 1)], charge.clone());
    assert_eq!(new, vec![0, 1], "131: two plain wounds take the back row, slots 3 and 2 (named {named:?})");
    assert_ne!(old, new, "old leg: the casualty rank picked other slots");
    let mut td = blade(1, 1);
    td.takedown = true;
    let pick = vec![Begin, charge_intent("b"), Choice { id: "takedown_model:a:b:melee".into(), option: "slot:0".into() }];
    let (old_pick, old_named) = regiment_charge(OLD, vec![td.clone()], pick.clone());
    let (new_pick, new_named) = regiment_charge(NEW, vec![td.clone()], pick);
    assert_eq!((&new_pick, &new_named), (&vec![1, 2, 3], &vec![0]), "131: the picked front model dies and the landing names it");
    assert_eq!((old_pick, old_named), (new_pick, new_named), "a Takedown pick lands the same on both legs");
    assert_eq!(regiment_charge(OLD, vec![td.clone()], charge.clone()), regiment_charge(NEW, vec![td], charge), "the automatic pick too");
}

/// From epoch 192 (GF v3.6.1 p.2, Takedown: "pick any model in the target unit"; Hero: a joined Hero deploys as part
/// of the unit): a melee Takedown at a host with a joined Hero offers that Hero too. Defender "b" is one host model (1W)
/// with the joined Hero "h1" (Tough(3)); the charger's one Takedown blade hits and the defense fails. Returns the step
/// for transcript `t` at `epoch`.
fn melee_takedown_at_joined_hero(epoch: u32, t: Vec<Input>) -> ActStep {
    melee_takedown_at_joined_hero_with(epoch, t, (4, 4), hit_fail_pass)
}

/// `melee_takedown_at_joined_hero` with the host's and the Hero's Defense and the dice faces.
fn melee_takedown_at_joined_hero_with(epoch: u32, t: Vec<Input>, defs: (i64, i64),
    face_fn: impl Fn(&str, usize) -> Vec<u8>) -> ActStep {
    melee_takedown_at_joined_hero_full(epoch, t, defs, 1, face_fn)
}

/// `melee_takedown_at_joined_hero_with` with `blades` Takedown melee profiles on the charger.
fn melee_takedown_at_joined_hero_full(epoch: u32, t: Vec<Input>, (host_def, hero_def): (i64, i64), blades: usize,
    face_fn: impl Fn(&str, usize) -> Vec<u8>) -> ActStep {
    let mut st = crate::sim::tests::four_unit_line();
    let keys = vec!["a".to_string(), "b".to_string(), "h1".to_string(), "x".to_string()];
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    // the profile names match the statics' (as `unit.rs` builds a `UnitStatic` from its profile)
    let list = ["Charger", "Defender", "Hero1", "Far"].map(|n| crate::state::Profile { name: n.into(), ..p.clone() }).to_vec();
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = vec![vec![at(0.0, 0.0)], vec![at(6.0, 0.0)], vec![at(6.0, 1.5)], vec![at(30.0, 30.0)]];
    st.radii = Rc::new(vec![vec![0.5 * IN2M]; 4]);
    st.wounds = vec![vec![3], vec![1], vec![3], vec![1]];
    st.alive = vec![1, 1, 1, 1];
    st.player = vec![1, 2, 2, 2];
    st.attached = Rc::new(vec![Vec::new(), vec![2], Vec::new(), Vec::new()]);
    st.attached_to = Rc::new(vec![None, None, Some(1), None]);
    st.kits = vec![Rc::new(vec![kit(1, 3)]), Rc::new(vec![kit(2, 1)]), Rc::new(vec![kit(3, 3)]), Rc::new(vec![kit(4, 1)])];
    let mut td = blade(1, 1);
    td.takedown = true;
    let mk = |name: &str, t: i64, hero: bool, defense: i64, melee: Vec<ShootProfile>| UnitStatic {
        name: name.into(),
        is_hero: hero,
        melee,
        model_count: 1,
        wounds_max: vec![t],
        ctx: Ctx { quality: 3, defense, tough: t, models: 1, rules_epoch: epoch, ..Default::default() },
        ..Default::default()
    };
    let tds = (0..blades).map(|i| ShootProfile { name: if i == 0 { td.name.clone() } else { format!("{} {}", td.name, i + 1) },
        ..td.clone() }).collect();
    let statics = vec![mk("Charger", 3, false, 4, tds), mk("Defender", 1, false, host_def, vec![]),
        mk("Hero1", 3, true, hero_def, vec![]), mk("Far", 1, false, 4, vec![])];
    drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, &statics, &st, &flat_board(), t, face_fn)
}

#[test]
fn a_melee_takedown_at_a_host_with_a_joined_hero_offers_the_hero_from_192() {
    use crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK as NEW;
    let id = "takedown_model:a:b:melee";
    let probe = vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }];
    match melee_takedown_at_joined_hero(NEW, probe.clone()) {
        ActStep::NeedChoice { id: got, options, owner, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "a"));
            assert_eq!(options, vec!["slot:0", "hero:h1"], "the host's model and its joined Hero");
        }
        other => panic!("192: a melee Takedown at a host with a joined Hero must ask, got {other:?}"),
    }
    let pick = vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "hero:h1".into() }];
    let ActStep::Done { state, .. } = melee_takedown_at_joined_hero(NEW, pick) else { panic!("192: the Hero pick must land") };
    assert_eq!((&state.wounds[1], &state.wounds[2]), (&vec![1], &vec![2]), "the picked Hero takes the wound, the host none");
    let step = melee_takedown_at_joined_hero(NEW - 1, probe);
    assert!(matches!(step, ActStep::Done { .. }), "191: one host model, nothing is asked as recorded, got {step:?}");
}

/// From epoch 192: a joined Hero picked by a melee Takedown is a unit of [1] with its OWN Defense, as the volley's pick
/// since `EPOCH_180_TAKEDOWN_HERO` (GF v3.6.1 p.2, Takedown: "resolved as if it was a unit of [1]"). Host Defense 5+, Hero
/// Defense 3+: the Takedown hits, the save die shows 4, so the Hero saves and the log names its own Defense.
#[test]
fn a_melee_takedown_picked_hero_saves_at_its_own_defense_from_192() {
    use crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK as NEW;
    let pick = vec![Begin, charge_intent("b"), Choice { id: "takedown_model:a:b:melee".into(), option: "hero:h1".into() }];
    let hit_save4 = |kind: &str, n: usize| vec![if kind == "defense" { 4 } else { 6 }; n];
    let ActStep::Done { state, lines, .. } = melee_takedown_at_joined_hero_with(NEW, pick, (5, 3), hit_save4) else {
        panic!("the Hero pick must resolve")
    };
    let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
    assert_eq!(state.wounds[2], vec![3], "a 4 saves at the Hero's own Defense 3+, not the host's 5+: {said:?}");
    assert!(said.iter().any(|l| l.ends_with("saves at its own Defense 3+")), "no line names the Hero's own Defense: {said:?}");
}

/// From epoch 192: only the FIRST Takedown group with a hit lands on the picked joined Hero (`land_takedown_groups`), so
/// only that group saves at the Hero's own Defense; a second Takedown profile's group lands on the host and saves at the
/// host's Defense (the volley's `takedown_pick_info_after`). Host 5+, Hero 3+: the first save die 1 wounds the Hero, the
/// second save die 4 fails at the host's 5+ and kills the host's model.
#[test]
fn a_second_melee_takedown_group_saves_at_the_hosts_defense_from_192() {
    use crate::acts::EPOCH_192_TAKEDOWN_JOINED_HERO_PICK as NEW;
    let pick = vec![Begin, charge_intent("b"), Choice { id: "takedown_model:a:b:melee".into(), option: "hero:h1".into() }];
    let saves = std::cell::Cell::new(0);
    let faces = |kind: &str, n: usize| if kind == "defense" {
        saves.set(saves.get() + 1);
        vec![if saves.get() == 1 { 1 } else { 4 }; n]
    } else {
        vec![6; n]
    };
    let ActStep::Done { state, lines, .. } = melee_takedown_at_joined_hero_full(NEW, pick, (5, 3), 2, faces) else {
        panic!("the Hero pick must resolve")
    };
    let said: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
    assert_eq!(saves.get(), 2, "two save rolls: {said:?}");
    assert_eq!(state.wounds[2], vec![2], "the first group wounds the Hero: {said:?}");
    assert!(state.wounds[1].is_empty(), "the second group's 4 fails at the host's 5+: {said:?}");
    assert!(said.contains(&"Takedown (Blade): the Hero1 of Defender is wounded"), "the log names the picked Hero: {said:?}");
}

#[test]
fn r6_wound_alloc_joined_hero_chain_model_set() {
    // Joined-hero wound allocation: Defender "b" has 1 host model (1W, slot:0) + 2 joined heroes "h1" (Tough(3), slot:1) and "h2" (Tough(3), slot:2).
    // Charger deals 2 wounds -> host dies (1W), 1W spills to the joined heroes. Host-only alloc sees alive=1 and opens NOTHING.
    let terrain = flat_board();
    let mut st = crate::sim::tests::four_unit_line();
    let keys = vec!["a".to_string(), "b".to_string(), "h1".to_string(), "h2".to_string()];
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gf".into();
    st.profiles = Rc::new(Profiles { list: vec![p; 4], index: Default::default() });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = vec![vec![at(0.0, 0.0)], vec![at(6.0, 0.0)], vec![at(6.0, 1.5)], vec![at(6.0, 3.0)]];
    st.radii = Rc::new(vec![vec![0.5 * IN2M]; 4]);
    st.wounds = vec![vec![3], vec![1], vec![3], vec![3]];
    st.alive = vec![1, 1, 1, 1];
    st.player = vec![1, 2, 2, 2];
    st.attached = Rc::new(vec![Vec::new(), vec![2, 3], Vec::new(), Vec::new()]);
    st.attached_to = Rc::new(vec![None, None, Some(1), Some(1)]);
    st.kits = vec![
        Rc::new(vec![kit(1, 3)]),
        Rc::new(vec![kit(2, 1)]),
        Rc::new(vec![kit(3, 3)]),
        Rc::new(vec![kit(4, 3)]),
    ];
    let mk = |name: &str, t: i64, hero: bool, melee: Vec<ShootProfile>| UnitStatic {
        name: name.into(),
        is_hero: hero,
        melee,
        model_count: 1,
        wounds_max: vec![t],
        ctx: Ctx { quality: 3, defense: 4, tough: t, models: 1, rules_epoch: CURRENT_RULES_EPOCH, ..Default::default() },
        ..Default::default()
    };
    let statics = vec![
        mk("Charger", 3, false, vec![blade(2, 1)]),
        mk("Defender", 1, false, vec![]),
        mk("Hero1", 3, true, vec![]),
        mk("Hero2", 3, true, vec![]),
    ];
    let id = "wound_alloc:a:b:melee:strike";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, options, owner, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "b"));
            assert_eq!(options, vec!["slot:0", "slot:1", "slot:2"], "host + both joined heroes in model set");
        }
        other => panic!("joined-hero chain must open wound_alloc, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:0,slot:2".into() }], hit_fail_pass) else { panic!() };
    assert_eq!((&auto_s.wounds[2], &auto_s.wounds[3]), (&vec![2], &vec![3]), "automatic wounds Hero1");
    assert_eq!((&pick_s.wounds[2], &pick_s.wounds[3]), (&vec![3], &vec![2]), "owner pick wounds Hero2 instead");
}

// ---- Retaliate, Deathstrike, Self-Destruct (both directions), shared pool + Deadly ----

#[test]
fn protection_kept_on_retaliate_can_be_used_on_the_strike_back() {
    let (st, mut stats) = melee_line(6.0, 2, 3, vec![blade(2, 1)], 2, 3, vec![blade(2, 1)]);
    stats[0].ctx.regen_feat = 5;
    stats[2].ctx.retaliate_hits_per_wound = 1;
    let feat = crate::dice::Feat::Protection;
    let play = |first: &str, second: &str| {
        let answers = vec![Begin, charge_intent("b"),
            Choice { id: feat.id("retaliate", "a"), option: first.into() },
            Choice { id: feat.id("melee", "a"), option: second.into() }];
        drive_charge(&stats, &st, &flat_board(), answers, hit_fail_pass)
    };
    let ActStep::NeedChoice { id, owner, .. } = play("keep", "") else { panic!("no second offer") };
    assert_eq!((id, owner), (feat.id("melee", "a"), "a".into()));
    for answers in [("keep", "use"), ("use", "")] {
        let ActStep::Done { state, .. } = play(answers.0, answers.1) else { panic!("expected one spend") };
        assert_eq!(state.feats_used[0], ["Protection Feat"]);
        assert_eq!(state.wounds[0].iter().sum::<i64>(), 4);
    }
}

#[test]
fn r8_retaliate_deathstrike_selfdestruct_and_shared_pool_deadly() {
    let terrain = flat_board();

    // (1) Retaliate: Charger (2x Tough(3)) deals 2 wounds to Retaliate(1) Defender -> 2 Retaliate hits back on Charger.
    let (st, mut statics) = melee_line(6.0, 2, 3, vec![blade(2, 1)], 2, 3, vec![]);
    statics[2].ctx.retaliate_hits_per_wound = 1;
    let id = "wound_alloc:b:a:melee:retaliate";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "a")),
        other => panic!("retaliate wound_alloc must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[0], auto_s.wounds[0], "retaliate alloc must differ from auto");
    assert_eq!(pick_s.wounds[0], vec![3, 1]);

    // (1b) Reverse Retaliate: Charger has Retaliate(1), Defender (2x Tough(3)) strikes back for 2 wounds -> 2 Retaliate hits on Defender.
    let (st, mut statics) = melee_line(6.0, 2, 3, vec![], 2, 3, vec![blade(2, 1)]);
    statics[0].ctx.retaliate_hits_per_wound = 1;
    let id = "wound_alloc:a:b:melee:retaliate";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "b")),
        other => panic!("reverse retaliate wound_alloc must open NeedChoice on defender, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "reverse retaliate alloc must differ from auto");
    assert_eq!(pick_s.wounds[2], vec![3, 1]);

    // (2) Deathstrike: Charger (2x Tough(3)) kills 1 model of Deathstrike(2) Defender -> 2 hits on Charger.
    let (st, mut statics) = melee_line(6.0, 2, 3, vec![blade(1, 1)], 2, 1, vec![]);
    statics[2].ctx.death_hits_per_kill = 2;
    let id = "wound_alloc:b:a:melee:deathstrike";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "a")),
        other => panic!("deathstrike wound_alloc must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[0], auto_s.wounds[0], "deathstrike alloc must differ from auto");
    assert_eq!(pick_s.wounds[0], vec![3, 1]);

    // (2b) Reverse Deathstrike: Charger (2x Tough(1)) has Deathstrike(2), Defender (2x Tough(3)) strikes back killing 1 -> 2 hits on Defender.
    let (st, mut statics) = melee_line(6.0, 2, 1, vec![], 2, 3, vec![blade(1, 1)]);
    statics[0].ctx.death_hits_per_kill = 2;
    let id = "wound_alloc:a:b:melee:deathstrike";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "b")),
        other => panic!("reverse deathstrike wound_alloc must open NeedChoice on defender, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "reverse deathstrike alloc must differ from auto");
    assert_eq!(pick_s.wounds[2], vec![3, 1]);

    // (3a) Self-Destruct (charger detonates -> hits defender): wound_alloc:a:b:melee:selfdestruct
    let (st, mut statics) = melee_line(6.0, 1, 3, vec![], 2, 3, vec![]);
    statics[0].ctx.self_destruct_rating = 2;
    let id = "wound_alloc:a:b:melee:selfdestruct";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "b")),
        other => panic!("selfdestruct (a->b) must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[2], auto_s.wounds[2], "selfdestruct a->b differs");
    assert_eq!(pick_s.wounds[2], vec![3, 1]);

    // (3b) Self-Destruct (defender detonates -> hits charger): wound_alloc:b:a:melee:selfdestruct
    let (st, mut statics) = melee_line(6.0, 2, 3, vec![], 1, 3, vec![]);
    statics[2].ctx.self_destruct_rating = 2;
    let id = "wound_alloc:b:a:melee:selfdestruct";
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, owner, .. } => assert_eq!((got.as_str(), owner.as_str()), (id, "a")),
        other => panic!("selfdestruct (b->a) must open NeedChoice, got {other:?}"),
    }
    let ActStep::Done { state: auto_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:1,slot:1".into() }], hit_fail_pass) else { panic!() };
    assert_ne!(pick_s.wounds[0], auto_s.wounds[0], "selfdestruct b->a differs");
    assert_eq!(pick_s.wounds[0], vec![3, 1]);

    // (4) Pool + Deadly share ONE open_alloc_id pick list: Deadly(3) weapon + plain 1W weapon vs 3x Tough(3) Defender.
    let mut lance = blade(1, 1);
    lance.name = "Lance".into();
    lance.deadly = 3;
    let mut knife = blade(1, 1);
    knife.name = "Knife".into();
    let (st, statics) = melee_line(6.0, 1, 3, vec![lance, knife], 3, 3, vec![]);
    let id = "wound_alloc:a:b:melee:strike";
    // Pick list: first pick (slot:2) takes Deadly(3) -> dies; second pick (slot:1) takes pool 1W -> 2W left; slot:0 untouched (3W).
    let ActStep::Done { state: pick_s, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "slot:2,slot:1".into() }], hit_fail_pass) else {
        panic!("shared pool+Deadly must resolve Done");
    };
    assert_eq!(pick_s.wounds[2], vec![3, 2], "Deadly killed slot:2, pool wounded slot:1, slot:0 untouched");
}

// ---- post_melee:<unit> free-answer winner consolidation & loser-charger 1" pull-back ----

#[test]
fn r9_post_melee_winner_consolidation_and_loser_pullback() {
    let terrain = flat_board();
    // (1) Winner consolidation (charger wipes defender): asks post_melee:a, legal 2" drag lands, 5" refused, no answer = core goal.
    let (st, statics) = melee_line(6.0, 1, 3, vec![blade(4, 1)], 1, 1, vec![]);
    let id = "post_melee:a";
    let (base_x, base_z) = match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, options, owner, landings, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "a"));
            assert_eq!(options, vec!["3", "consolidate"]);
            let moved = landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).expect("pre-choice landing moves charger to melee end");
            (moved.moved_to[0][0], moved.moved_to[0][2])
        }
        other => panic!("winner consolidation must ask post_melee:a, got {other:?}"),
    };
    // Legal 2" drag north (+z):
    let good = format!("0:{},0,{}", base_x, base_z + 2.0 * IN2M);
    let ActStep::Done { state: end_good, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: good }], hit_fail_pass) else {
        panic!("legal 2\" consolidation must succeed");
    };
    assert!((end_good.positions[0][0][2] - (base_z + 2.0 * IN2M)).abs() < 1e-4, "winner moved to dragged spot: {:?}", end_good.positions[0]);
    // Over-allowance 5" drag: refused with allowance reason!
    let bad = format!("0:{},0,{}", base_x, base_z + 5.0 * IN2M);
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: bad }], hit_fail_pass) {
        ActStep::Refused { reason, .. } => assert!(reason.contains("allowance"), "{reason}"),
        other => panic!("over-allowance consolidation must be Refused, got {other:?}"),
    }
    // No answer: core moves charger toward SpareB (automatic goal)!
    let ActStep::Done { state: end_auto, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    assert!(end_auto.positions[0][0][2] > base_z + 0.5 * IN2M, "core's own goal moves winner toward enemy");

    // (2) Loser-charger 1" pull-back (both sides survive, charger loses & passes morale): asks post_melee:a with ["1", "pullback"].
    let (st, statics) = melee_line(6.0, 1, 3, vec![], 1, 3, vec![blade(1, 1)]);
    let (pull_x, pull_z) = match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "".into() }], hit_fail_pass) {
        ActStep::NeedChoice { id: got, options, owner, landings, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "a"));
            assert_eq!(options, vec!["1", "pullback"]);
            let moved = landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).expect("pre-choice landing");
            (moved.moved_to[0][0], moved.moved_to[0][2])
        }
        other => panic!("pull-back must ask post_melee:a, got {other:?}"),
    };
    let pull_good = format!("0:{},0,{}", pull_x - 1.0 * IN2M, pull_z);
    let ActStep::Done { state: end_pull, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: pull_good }], hit_fail_pass) else {
        panic!("legal 1\" pull-back must succeed");
    };
    assert!((end_pull.positions[0][0][0] - (pull_x - 1.0 * IN2M)).abs() < 1e-4, "pull-back landed at dragged spot");
    let pull_over = format!("0:{},0,{}", pull_x - 2.0 * IN2M, pull_z);
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: pull_over }], hit_fail_pass) {
        ActStep::Refused { reason, .. } => assert!(reason.contains("allowance"), "{reason}"),
        other => panic!("2\" pull-back must be Refused, got {other:?}"),
    }
    // Staying within 1" of enemy (0.3" pull-back) must also be Refused (must separate to >= 1"):
    let pull_short = format!("0:{},0,{}", pull_x - 0.3 * IN2M, pull_z);
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: pull_short }], hit_fail_pass) {
        ActStep::Refused { reason, .. } => assert!(!reason.is_empty(), "{reason}"),
        other => panic!("pull-back leaving enemy within 1\" must be Refused, got {other:?}"),
    }

    // (3) Human defender wins (charger routed/wiped): asks post_melee:b of owner "b"!
    let (st, statics) = melee_line(6.0, 1, 1, vec![], 1, 3, vec![blade(4, 1)]);
    match drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: "post_melee:b".into(), option: "".into() }], hit_fail_rout) {
        ActStep::NeedChoice { id: got, options, owner, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), ("post_melee:b", "b"));
            assert_eq!(options, vec!["3", "consolidate"]);
        }
        other => panic!("winning defender must ask post_melee:b, got {other:?}"),
    }

    // (4) Auto charge option="auto": core places consolidation & 1" pull-back with one battle-log line naming unit, distance, why.
    let (st, statics) = melee_line(6.0, 1, 3, vec![blade(4, 1)], 1, 1, vec![]);
    let ActStep::Done { lines: cons_lines, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "auto".into() }], hit_fail_pass) else {
        panic!("auto winner consolidation must resolve Done");
    };
    assert!(cons_lines.iter().any(|l| l.text.contains("Charger consolidates ") && l.text.contains("\" (Auto charge — enemy destroyed")),
        "missing Auto charge consolidation log line: {:?}", cons_lines.iter().map(|l| &l.text).collect::<Vec<_>>());
    let (st, statics) = melee_line(6.0, 1, 3, vec![], 1, 3, vec![blade(1, 1)]);
    let ActStep::Done { lines: pull_lines, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b"), Choice { id: id.into(), option: "auto".into() }], hit_fail_pass) else {
        panic!("auto pull-back must resolve Done");
    };
    assert!(pull_lines.iter().any(|l| l.text.contains("Charger pulls back 1.0\" (Auto charge — charger separates")),
        "missing Auto charge pull-back log line: {:?}", pull_lines.iter().map(|l| &l.text).collect::<Vec<_>>());
}

// ---- one-core-melee M4a: the charged unit's Hit & Run step (`EPOCH_117_DEFENDER_STEP`) ----

/// A 1-model Tough(3) Charger 6" from a 2-model Tough(3) Defender carrying Hit & Run Fighter; every attack misses, so
/// both units stand after the melee. `tune` edits the fixture before the charge.
fn defender_step_charge(epoch: u32, intent: Input, tune: impl Fn(&mut State, &mut Vec<UnitStatic>)) -> (State, State, Vec<String>, Vec<&'static str>) {
    let (st, end, lines, kinds, _) = defender_step_charge_landed(epoch, intent, tune);
    (st, end, lines, kinds)
}

/// `defender_step_charge` with the landings the step API hands the table.
#[allow(clippy::type_complexity)]
fn defender_step_charge_landed(epoch: u32, intent: Input, tune: impl Fn(&mut State, &mut Vec<UnitStatic>)) -> (State, State, Vec<String>, Vec<&'static str>, Vec<crate::landing::Landing>) {
    let terrain = flat_board();
    let (mut st, mut statics) = melee_line(6.0, 1, 3, vec![blade(1, 1)], 2, 3, vec![blade(1, 2)]);
    statics[2].hit_and_run_fighter_active = true;
    tune(&mut st, &mut statics);
    let kinds = std::cell::RefCell::new(Vec::new());
    let faces = |kind: &'static str, n: usize| {
        kinds.borrow_mut().push(kind);
        vec![if kind == "morale" || kind == "ravage" { 6 } else { 1 }; n]
    };
    let mut t = vec![Begin, intent];
    let seams = Seams { rules_epoch: epoch, ..melee_seams() };
    for _ in 0..48 {
        match step_activation(&statics, &st, "a", &terrain, seams, &t, true) {
            ActStep::NeedRoll { faces: n, kind, .. } => t.push(Faces(faces(kind, n))),
            ActStep::Done { state, lines, landings, .. } => return (st, state, lines.into_iter().map(|l| l.text).collect(), kinds.into_inner(), landings),
            other => panic!("the charge must resolve Done, got {other:?}"),
        }
    }
    panic!("charge did not settle")
}

/// How far (inches) the unit's centre stands from where the same charge leaves it without the defender step (the 116
/// leg, same dice): the melee itself moves both units, so the step is measured against that board.
fn stepped_in(end: &State, intent: &Input, tune: impl Fn(&mut State, &mut Vec<UnitStatic>), unit: usize) -> f64 {
    let (_, base, _, _) = defender_step_charge(crate::acts::EPOCH_116_HERO_IMPACT, intent.clone(), tune);
    let (a, b) = (crate::geom::centre(&base.positions[unit]), crate::geom::centre(&end.positions[unit]));
    f64::from(((a[0] - b[0]).powi(2) + (a[2] - b[2]).powi(2)).sqrt()) / IN2M
}

const STEP_LINE: &str = "Hit & Run Fighter: Defender steps up to 3\" out of the melee";

/// R1 + R5: from the epoch the charged Hit & Run Fighter unit steps once (at most 3", stamped, one line); a record
/// stamped 116 replays without the step; a unit without the rule never steps.
#[test]
fn m4a_the_charged_hit_and_run_unit_steps_out_of_the_melee_from_epoch_117() {
    let none = |_: &mut State, _: &mut Vec<UnitStatic>| {};
    let (st, end, lines, _) = defender_step_charge(crate::acts::EPOCH_117_DEFENDER_STEP, charge_intent("b"), none);
    let moved = stepped_in(&end, &charge_intent("b"), none, 2);
    assert!(moved > 0.5 && moved <= 3.0 + 1e-4, "the charged unit steps at most 3\": {moved}");
    assert_eq!((end.hit_and_run_round[2], end.moved_round[2]), (st.round, st.round), "the step stamps its round");
    assert_eq!(lines.iter().filter(|l| l.as_str() == STEP_LINE).count(), 1, "one step line: {lines:?}");
    let (st, old, lines, _) = defender_step_charge(crate::acts::EPOCH_116_HERO_IMPACT, charge_intent("b"), none);
    assert_ne!(old.hit_and_run_round[2], st.round, "the 116 leg: no step, no stamp");
    assert!(!lines.iter().any(|l| l.contains("out of the melee")), "the 116 leg says nothing: {lines:?}");
    let plain_unit = |_: &mut State, s: &mut Vec<UnitStatic>| s[2].hit_and_run_fighter_active = false;
    let (_, plain, lines, _) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), plain_unit);
    assert!(stepped_in(&plain, &charge_intent("b"), plain_unit, 2) < 1e-6, "no rule, no step");
    assert!(!lines.iter().any(|l| l.contains("Hit & Run")), "no rule, no line: {lines:?}");
    // The Shooter half is the shooting leg's: it never steps out of a melee.
    let shooter_half = |_: &mut State, s: &mut Vec<UnitStatic>| {
        s[2].hit_and_run_fighter_active = false;
        s[2].hit_and_run_shooter_active = true;
    };
    let (_, shooter, _, _) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), shooter_half);
    assert!(stepped_in(&shooter, &charge_intent("b"), shooter_half, 2) < 1e-6, "the Shooter half does not step after a melee");
}

/// R2: the step may lash out - Retreating Strike rolls `rating x alive` "ravage" dice once at the nearest enemy within 3".
#[test]
fn m4a_the_charged_units_step_rolls_its_retreating_strike_once() {
    let striker = |_: &mut State, s: &mut Vec<UnitStatic>| {
        s[2].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    };
    let (st, end, lines, kinds) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), striker);
    assert_eq!(kinds.iter().filter(|k| **k == "ravage").count(), 1, "one Retreating Strike roll: {kinds:?} {lines:?}");
    assert_eq!(end.retreating_strike_round[2], st.round, "the strike stamps its round");
    assert!(lines.iter().any(|l| l == "Retreating Strike: Defender strikes while retreating — 4 dice → 4 wounds on Charger (no save)"), "{lines:?}");
    assert_eq!((st.alive[0], end.alive[0]), (1, 0), "the wounds land with no save: the Tough(3) Charger falls");
    // A unit that already struck this round steps but does not strike again.
    let struck = |st: &mut State, s: &mut Vec<UnitStatic>| {
        striker(st, s);
        st.retreating_strike_round[2] = st.round;
    };
    let (_, _, lines, kinds) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), struck);
    assert!(!kinds.contains(&"ravage") && lines.iter().any(|l| l == STEP_LINE), "once per round: the step, no second strike: {lines:?}");
}

/// The table lands wounds ONLY from the step's landings: a Retreating Strike's wounds must come out as a landing on the
/// struck unit - here the charged unit's strike after its step. Asserted on the landings themselves, so it bites
/// whatever `NML_LANDING_INVARIANT` says.
#[test]
fn m4a_the_charged_units_retreating_strike_is_handed_out_as_a_landing() {
    let spec = || vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    // The charged unit strikes: 4 dice, 4 wounds, the one Tough(3) Charger model falls.
    let defender = |_: &mut State, s: &mut Vec<UnitStatic>| s[2].retreating_strikes = spec();
    let (st, end, lines, kinds, landings) = defender_step_charge_landed(CURRENT_RULES_EPOCH, charge_intent("b"), defender);
    assert_eq!(kinds.iter().filter(|k| **k == "ravage").count(), 1, "fixture: one strike roll: {lines:?}");
    assert_eq!((st.alive[0], end.alive[0]), (1, 0), "fixture: the strike fells the Charger");
    assert!(landings.iter().any(|l| l.unit == 0 && l.models.iter().any(|m| m.dead)), "the fallen Charger model is a landing: {landings:?}");
    assert_eq!(crate::landing::landing_gaps(&st, &end, &landings), Vec::<String>::new(), "the landings give the core's end state");
}

/// The same for the acting unit's own strike after its Hit & Run step: the Charger carries Hit & Run and the strike,
/// the charged unit carries nothing.
#[test]
fn m4a_the_chargers_own_retreating_strike_is_handed_out_as_a_landing() {
    let spec = || vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    let charger = |_: &mut State, s: &mut Vec<UnitStatic>| {
        s[2].hit_and_run_fighter_active = false;
        s[0].hit_and_run_active = true;
        s[0].retreating_strikes = spec();
    };
    let steps = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None };
    let (st, end, lines, kinds, landings) = defender_step_charge_landed(CURRENT_RULES_EPOCH, steps, charger);
    assert_eq!(kinds.iter().filter(|k| **k == "ravage").count(), 1, "fixture: one strike roll: {lines:?}");
    let left = |s: &State| s.wounds[2].iter().sum::<i64>();
    assert!(left(&end) < left(&st), "fixture: the strike wounds the charged unit: {lines:?}");
    assert!(landings.iter().any(|l| l.unit == 2 && !l.models.is_empty()), "the struck unit's wounds are a landing: {landings:?}");
    assert_eq!(crate::landing::landing_gaps(&st, &end, &landings), Vec::<String>::new(), "the landings give the core's end state");
}

/// GF/AoF 3.6.1 p.1: from the separation epoch the charger's mandatory pullback is a move after melee, so its
/// Retreating Strike checks the 3" reach at the pullback's end and strikes there - once per round, so a Hit & Run step
/// after it strikes no second time. A record stamped below the epoch keeps the old outcome: no strike without the step,
/// the strike after the step with it.
#[test]
fn the_chargers_pullback_fires_its_retreating_strike_at_its_end_from_the_separation_epoch() {
    use crate::acts::EPOCH_146_POST_MELEE_SEPARATION as SEP;
    let spec = || vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    let striker = |_: &mut State, s: &mut Vec<UnitStatic>| {
        s[2].hit_and_run_fighter_active = false;
        s[0].retreating_strikes = spec();
    };
    let stepper = |st: &mut State, s: &mut Vec<UnitStatic>| {
        striker(st, s);
        s[0].hit_and_run_active = true;
    };
    let steps = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None };
    let at = |l: &[String], what: &str| l.iter().position(|x| x.contains(what));
    let strikes = |k: &[&str]| k.iter().filter(|k| **k == "ravage").count();
    // No Hit & Run: the pullback is the charger's only move after the melee.
    let (st, end, lines, kinds) = defender_step_charge(SEP, steps.clone(), striker);
    assert!(at(&lines, "Consolidation: Charger moves back").is_some(), "fixture: the charger pulls back: {lines:?}");
    assert_eq!(strikes(&kinds), 1, "the pullback's end strikes once: {lines:?}");
    assert_eq!(end.retreating_strike_round[0], st.round, "the strike stamps its round");
    assert!(at(&lines, "Consolidation: Charger") < at(&lines, "strikes while retreating"), "{lines:?}");
    let (_, _, lines, kinds) = defender_step_charge(SEP - 1, steps.clone(), striker);
    assert_eq!(strikes(&kinds), 0, "below the epoch the pullback strikes nothing: {lines:?}");
    // With Hit & Run: the strike lands at the pullback's end; the step after it does not strike again.
    for (epoch, at_pullback) in [(SEP, true), (SEP - 1, false)] {
        let (_, _, lines, kinds) = defender_step_charge(epoch, steps.clone(), stepper);
        assert_eq!(strikes(&kinds), 1, "epoch {epoch}: exactly one strike roll: {lines:?}");
        let (strike, step) = (at(&lines, "strikes while retreating"), at(&lines, "steps up to 3\" after its attack"));
        assert!(step.is_some(), "epoch {epoch}: fixture steps: {lines:?}");
        assert_eq!(strike < step, at_pullback, "epoch {epoch}: the strike is the pullback's only from the epoch: {lines:?}");
    }
}

/// R3 + R4 and the hold: a mixed unit stays put with its line; a wiped unit and one that used the rule this round get
/// nothing; `no_defender_step` (its player drags it) takes no step, keeps the round's use open and says so once.
#[test]
fn m4a_every_other_exit_of_the_charged_units_step() {
    let hero = |st: &mut State, _: &mut Vec<UnitStatic>| {
        // SpareB becomes a hero without the rule joined to the Defender.
        st.positions[3] = vec![[6.0 * IN2M, 0.0, -1.5 * IN2M]];
        (st.attached, st.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
    };
    let (_, mixed, lines, _) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), hero);
    assert!(stepped_in(&mixed, &charge_intent("b"), hero, 2) < 1e-6, "a mixed unit stays put");
    assert_eq!(lines.iter().filter(|l| l.as_str() == "Hit & Run: Defender stays put - not every model in the unit has the rule").count(), 1, "{lines:?}");
    let spent = |st: &mut State, _: &mut Vec<UnitStatic>| st.hit_and_run_round[2] = st.round;
    let (_, used, lines, _) = defender_step_charge(CURRENT_RULES_EPOCH, charge_intent("b"), spent);
    assert!(stepped_in(&used, &charge_intent("b"), spent, 2) < 1e-6, "once per round: a unit that used the rule this round stays");
    assert!(!lines.iter().any(|l| l.contains("Hit & Run")), "and says nothing: {lines:?}");
    let drags = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None };
    let none = |_: &mut State, _: &mut Vec<UnitStatic>| {};
    let (st, held, lines, _) = defender_step_charge(CURRENT_RULES_EPOCH, drags.clone(), none);
    assert!(stepped_in(&held, &drags, none, 2) < 1e-6 && held.hit_and_run_round[2] != st.round, "its player drags it: no core step, the use stays open");
    assert_eq!(lines.iter().filter(|l| l.as_str() == "Hit & Run Fighter: Defender may step up to 3\" out of the melee - its player moves it").count(), 1, "{lines:?}");
}

/// R4: a charged unit the melee wiped takes no step and says nothing.
#[test]
fn m4a_a_wiped_charged_unit_takes_no_step() {
    let terrain = flat_board();
    let (st, mut statics) = melee_line(6.0, 2, 1, vec![blade(4, 2)], 2, 1, vec![]);
    statics[2].hit_and_run_fighter_active = true;
    let ActStep::Done { state, lines, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    assert_eq!(state.alive[2], 0, "fixture: the charge wipes the unit");
    assert!(!lines.iter().any(|l| l.text.contains("Hit & Run")), "a wiped unit says nothing");
}

/// A charged unit that finds no step (here: no enemy left to step away from) is refused with one line, never silently.
#[test]
fn m4a_a_charged_unit_with_no_step_to_take_says_so() {
    let terrain = flat_board();
    let (mut st, mut statics) = melee_line(6.0, 1, 1, vec![blade(1, 1)], 2, 3, vec![blade(1, 2)]);
    statics[2].hit_and_run_fighter_active = true;
    (st.alive[1], st.positions[1], st.wounds[1]) = (0, vec![], vec![]); // the charger stands alone and falls to the strike-back
    let ActStep::Done { state, lines, .. } = drive_charge(&statics, &st, &terrain, vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!() };
    assert_eq!((state.alive[0], state.alive[2] > 0), (0, true), "fixture: the strike-back kills the charger");
    let held: Vec<_> = lines.iter().filter(|l| l.rule == "hit_and_run_held").map(|l| l.text.as_str()).collect();
    assert_eq!(held, ["Hit & Run Fighter: Defender stays put - it finds no step out of the melee"], "{:?}", lines.iter().map(|l| &l.text).collect::<Vec<_>>());
    assert_ne!(state.hit_and_run_round[2], st.round, "no step, the round's use stays open");
}


#[test]
fn aircraft_passage_cannot_charge_or_be_charged() {
    let terrain = flat_board();
    for aircraft in [0, 2] {
        let (mut st, stats) = melee_line(8.0, 1, 1, vec![blade(2, 1)], 1, 1, vec![]);
        st.aircraft[aircraft] = true;
        for inputs in [vec![Begin, charge_intent("b")],
                vec![Begin, Placed { pose: None, free: false, at: vec![[7.0 * IN2M, 0.0, 0.0]], trails: vec![] }, charge_intent("b")]] {
            let ask = |rules_epoch| step_activation(&stats, &st, "a", &terrain, Seams { rules_epoch, ..melee_seams() }, &inputs, true);
            assert!(!matches!(ask(153), ActStep::Refused { .. }));
            assert!(matches!(ask(154), ActStep::Refused { reason, .. } if reason.contains("Aircraft")));
        }
    }
}

#[test]
fn aircraft_passage_does_not_allow_a_direct_charge() {
    let (mut st, stats) = melee_line(8.0, 1, 1, vec![blade(2, 1)], 1, 1, vec![]);
    st.aircraft[2] = true;
    let action = Action { kind: CHARGE, unit: "a".into(), charge: Some("b".into()), shoot: None, split: None,
        patient: false, dest: None, traced: None, teleport: None };
    let go = |rules_epoch| crate::sim::resolve(&stats, &st, &action, None, Seams { rules_epoch, ..melee_seams() }, None);
    assert!(go(153).is_ok());
    assert!(matches!(go(154), Err(crate::sim::Unsupported::IllegalLanding)));
}

#[test]
fn player_retreat_after_being_charged_needs_a_legal_move_and_an_enemy_in_reach() {
    let (mut st, mut statics) = melee_line(6.0, 1, 30, vec![blade(1, 1)], 1, 9, vec![]);
    statics[2].hit_and_run_fighter_active = true;
    statics[2].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
        name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into(),
    }];
    let id = "post_melee:b:step";
    let run_target = |epoch, state: &State, answer: &str, target: &str| {
        let intent = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true,
            no_defender_step: true, teleport: None };
        drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, &statics, state, &flat_board(),
            vec![Begin, intent, Choice { id: id.into(), option: answer.into() },
                 Choice { id: "post_melee:b:target".into(), option: target.into() }],
            |kind, n| vec![if kind == "ravage" || kind == "morale" { 6 } else { 1 }; n])
    };
    let run = |epoch, state: &State, answer: &str| run_target(epoch, state, answer, "");
    let base = match run(199, &st, "") {
        ActStep::NeedChoice { id: got, options, owner, landings, .. } => {
            assert_eq!((got.as_str(), owner.as_str()), (id, "b"));
            assert_eq!(options, ["3", "step", "Hit & Run Fighter", "3"]);
            landings.iter().rev().find(|l| l.unit == 2 && !l.moved_to.is_empty()).unwrap().moved_to[0]
        }
        other => panic!("missing step of the charged player: {other:?}"),
    };
    let drag = |inches: f64| format!("0:{},0,{}", base[0] + inches * IN2M, base[2]);
    assert!(matches!(run(199, &st, &drag(3.5)), ActStep::Refused { reason, .. }
        if reason.contains("Hit & Run Fighter allowance")));
    for (answer, moved, struck) in [("stay".into(), false, false), (drag(0.0), false, false),
                                    (drag(1.0), true, true), (drag(2.5), true, false)] {
        let ActStep::Done { state, lines, .. } = run(199, &st, &answer) else { panic!("failed step {answer}") };
        assert_eq!(state.hit_and_run_round[2] == st.round, moved, "{answer}");
        assert_eq!(state.retreating_strike_round[2] == st.round, struck, "{answer}");
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Retreating Strike:")).count(), 1);
        assert_eq!(lines.iter().any(|l| l.text.contains("2 dice → 2 wounds on Charger")), struck);
    }
    // A second, farther enemy enters reach at the landing. The charged player can pick either.
    let mut two = st.clone();
    two.positions[1][0] = [base[0] + IN2M, 0.0, base[2] + 3.8 * IN2M];
    let ActStep::NeedChoice { id, owner, options, .. } = run(199, &two, &drag(1.0)) else { panic!("no target choice") };
    assert_eq!((id.as_str(), owner.as_str()), ("post_melee:b:target", "b"));
    assert_eq!(options, ["a", "a2"]);
    assert!(matches!(run_target(199, &two, &drag(1.0), "b2"), ActStep::Refused { .. }));
    for (pick, expected) in [("a2", (30, 0)), ("auto", (28, 1))] {
        let ActStep::Done { state, .. } = run_target(199, &two, &drag(1.0), pick) else { panic!("target {pick}") };
        assert_eq!((state.wounds[0][0], state.alive[1]), expected, "{pick}");
    }
    drop(two);
    let unchanged = |epoch, state: &State| {
        let ActStep::Done { lines, .. } = run(epoch, state, "") else { panic!("unexpected owner step") };
        assert!(lines.iter().any(|l| l.text.contains("its player moves it")));
        assert!(!lines.iter().any(|l| l.text.contains("Retreating Strike")));
    };
    unchanged(198, &st);
    st.retreating_strike_round[2] = st.round;
    let ActStep::NeedChoice { options, .. } = run(199, &st, "") else { panic!("spent strike cost the step") };
    assert_eq!(options, ["3", "step", "Hit & Run Fighter"]);
    st.retreating_strike_round[2] = -1;
    Rc::get_mut(&mut st.profiles).unwrap().list[2].game_system = "aofr".into();
    unchanged(199, &st);
}

fn charger_with_strike(tough: i64, other: [f64; 2]) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = melee_line(6.0, 1, 9, vec![blade(1, 1)], 1, tough, vec![]);
    statics[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
        name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into(),
    }];
    st.positions[3][0] = [other[0] * IN2M, 0.0, other[1] * IN2M];
    st.objectives.clear();
    (st, statics)
}

#[test]
fn player_retreat_charge_chooses_after_separating_even_with_an_automatic_move() {
    let (mut st, statics) = charger_with_strike(30, [4.0, 3.5]);
    let run = |epoch, state: &State, answer: &str| {
        drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, &statics, state, &flat_board(),
            vec![Begin, charge_intent("b"), Choice { id: "post_melee:a".into(), option: "auto".into() },
                Choice { id: "post_melee:a:target".into(), option: answer.into() }], hit_fail_pass)
    };
    let ActStep::NeedChoice { id, owner, options, landings, .. } = run(199, &st, "") else { panic!("no charger pick") };
    assert_eq!((id.as_str(), owner.as_str()), ("post_melee:a:target", "a"));
    assert_eq!(options, ["b", "b2"]);
    let at = landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).unwrap().moved_to[0];
    assert!((at[0] / IN2M - 4.0).abs() < 0.05);
    assert!(matches!(run(199, &st, "a2"), ActStep::Refused { .. }));
    for (epoch, answer, expected) in [(198, "", (27, 1)), (199, "auto", (27, 1)), (199, "b2", (29, 0))] {
        let ActStep::Done { state, lines, .. } = run(epoch, &st, answer) else { panic!("pick {answer}") };
        assert_eq!((state.wounds[2][0], state.alive[3]), expected, "{epoch} {answer}");
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Retreating Strike:")).count(), 1);
    }
    st.retreating_strike_round[0] = st.round;
    assert!(matches!(run(199, &st, ""), ActStep::Done { state, .. } if state.wounds[2][0] == 29 && state.alive[3] == 1));
}

#[test]
fn player_retreat_charge_automatic_consolidation_checks_the_landing_from_199() {
    let (mut st, statics) = charger_with_strike(1, [5.0, 5.5]);
    let run = |epoch, state: &State, hits: bool| {
        let ActStep::Done { state, lines, .. } = drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() },
            &statics, state, &flat_board(), vec![Begin, charge_intent("b")], hit_fail_pass) else { panic!("no result") };
        assert_eq!(state.alive[2], 0);
        assert!(lines.iter().any(|l| l.text.contains("consolidates up to")));
        assert_eq!(state.alive[3] == 0, hits, "epoch {epoch}");
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Retreating Strike:")).count(), usize::from(hits));
    };
    run(198, &st, false);
    run(199, &st, true);
    st.retreating_strike_round[0] = st.round;
    run(199, &st, false);
    st.retreating_strike_round[0] = -1;
    st.positions[3][0][2] = 8.0 * IN2M;
    run(199, &st, false);
}

#[test]
fn player_retreat_charge_holding_after_a_win_does_not_spend_a_strike() {
    // The second enemy is in reach already. Resubmitting the same base is not a move.
    let (st, statics) = charger_with_strike(1, [5.0, 3.0]);
    let run = |option: String| drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() },
        &statics, &st, &flat_board(), vec![Begin, charge_intent("b"),
            Choice { id: "post_melee:a".into(), option },
            Choice { id: "post_melee:a:target".into(), option: String::new() }], hit_fail_pass);
    let ActStep::NeedChoice { landings, .. } = run(String::new()) else { panic!("no consolidation") };
    let p = landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).unwrap().moved_to[0];
    let ActStep::Done { state, lines, .. } = run(format!("0:{},0,{}", p[0], p[2])) else { panic!("did not hold") };
    assert!(lines.iter().any(|l| l.text.contains("holds its ground")));
    assert_eq!((state.alive[2], state.alive[3]), (0, 1));
    assert_ne!(state.retreating_strike_round[0], state.round);
    assert!(!lines.iter().any(|l| l.text.starts_with("Retreating Strike:")));
}

#[path = "activation_charger_step.rs"]
mod charger_step;

#[path = "activation_other_moves_dangerous.rs"]
mod other_moves_dangerous;

#[path = "activation_landing_questions.rs"]
mod landing_questions;

#[path = "activation_strike_defenders.rs"]
mod strike_defenders;

fn charged_step(st: &State, stats: &[UnitStatic], answer: &str, epoch: u32, owner: bool) -> ActStep {
    let intent = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true,
        no_defender_step: owner, teleport: None };
    drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, stats, st, &flat_board(),
        vec![Begin, intent, Choice { id: "post_melee:b:step".into(), option: answer.into() }],
        |kind, n| vec![if kind == "morale" { 6 } else { 1 }; n])
}

#[test]
fn charged_step_without_a_strike_uses_the_rule_band() {
    for (rule, band) in [("Hit & Run", 3), ("Enhanced Harassing", 6)] {
        let (st, mut stats) = melee_line(6.0, 1, 30, vec![blade(1, 1)], 1, 9, vec![]);
        stats[2].hit_and_run_active = true;
        stats[2].hit_and_run_rule = rule.into();
        stats[2].hit_and_run_move_in = band as f32;
        let run = |answer: &str| charged_step(&st, &stats, answer, 199, true);
        let ActStep::NeedChoice { id, owner, options, landings, .. } = run("") else { panic!("{rule}: no step") };
        assert_eq!((id.as_str(), owner.as_str()), ("post_melee:b:step", "b"));
        assert_eq!(options, [band.to_string(), "step".into(), rule.into()]);
        let base = landings.iter().rev().find(|l| l.unit == 2 && !l.moved_to.is_empty()).unwrap().moved_to[0];
        let drag = |n: f64| format!("0:{},0,{}", base[0] + n * IN2M, base[2]);
        assert!(matches!(run(&drag(band as f64 + 0.5)), ActStep::Refused { reason, .. } if reason.contains(rule)));
        for (answer, moved) in [("stay".into(), false), (drag(0.0), false), (drag(band as f64), true)] {
            let ActStep::Done { state, lines, .. } = run(&answer) else { panic!("failed step {answer}") };
            assert_eq!(state.hit_and_run_round[2] == st.round, moved);
            assert_eq!(state.moved_round[2] == st.round, moved);
            assert_eq!(lines.iter().filter(|l| l.text.starts_with(rule)).count(), 1);
            assert!(!lines.iter().any(|l| l.text.contains("its player moves it") || l.text.contains("Retreating Strike")));
        }
    }
}

#[test]
fn charged_step_takes_the_whole_group_or_nobody() {
    let (mut st, mut stats) = melee_line(6.0, 1, 30, vec![blade(1, 1)], 1, 9, vec![]);
    st.positions[3] = vec![[6.0 * IN2M, 0.0, -1.5 * IN2M]];
    (st.attached, st.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
    stats[3].hit_and_run_active = true;
    assert!(matches!(charged_step(&st, &stats, "", 199, true), ActStep::Done { lines, .. }
        if lines.iter().any(|l| l.text.contains("not every model"))));
    stats[2].hit_and_run_active = true;
    let ActStep::NeedChoice { landings, .. } = charged_step(&st, &stats, "", 199, true) else { panic!() };
    let at = |u| landings.iter().rev().find(|l| l.unit == u && !l.moved_to.is_empty()).unwrap().moved_to[0];
    let drag = format!("0:{},0,{};1:{},0,{}", at(2)[0] + IN2M, at(2)[2], at(3)[0] + IN2M, at(3)[2]);
    let ActStep::Done { state, .. } = charged_step(&st, &stats, &drag, 199, true) else { panic!() };
    for u in [2, 3] {
        assert!((state.positions[u][0][0] - at(u)[0] - IN2M).abs() < 1e-6);
    }
    for (epoch, owner) in [(198, true), (199, false)] {
        assert!(matches!(charged_step(&st, &stats, "", epoch, owner), ActStep::Done { .. }));
    }
    st.hit_and_run_round[2] = st.round;
    assert!(matches!(charged_step(&st, &stats, "", 199, true), ActStep::Done { .. }));
}

#[test]
fn charged_step_requires_a_surviving_steady_defender() {
    for b in [1, 2, 9] {
        let (st, mut stats) = melee_line(6.0, 1, 9, vec![blade(1, 1)], 1, b, vec![]);
        stats[2].hit_and_run_active = true;
        let intent = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true,
            no_defender_step: true, teleport: None };
        let ActStep::Done { state, lines, .. } = drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() },
            &stats, &st, &flat_board(), vec![Begin, intent, Choice { id: "post_melee:b:step".into(), option: String::new() }],
            hit_fail_rout) else { panic!("unexpected step for defender with Tough({b})") };
        assert_eq!((state.alive[2] == 0, state.shaken[2]), (b <= 2, b == 9), "Tough({b})");
        assert!(!lines.iter().any(|l| l.text.contains("Hit & Run")));
    }
}

#[test]
fn the_charged_players_step_names_the_printed_rule_even_with_a_strike() {
    for (name, strike) in [("Harassing", true), ("Harassing", false), ("Guerrilla", false)] {
        let (mut st, mut stats) = melee_line(6.0, 1, 30, vec![blade(1, 1)], 1, 9, vec![]);
        stats[2].hit_and_run_active = true;
        Rc::get_mut(&mut st.profiles).unwrap().list[2].special_rules.push(name.into());
        if strike { stats[2].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
            name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into(),
        }]; }
        let ActStep::NeedChoice { options, .. } = charged_step(&st, &stats, "", 199, true) else { panic!() };
        assert_eq!(options[2], name);
        assert_eq!(options.len(), if strike { 4 } else { 3 });
    }
}

#[test]
fn charged_harassing_step_after_killing_the_charger_with_or_without_a_ready_strike() {
    for strike in [false, true] {
        let (mut st, mut stats) = melee_line(6.0, 1, 1, vec![], 1, 9, vec![blade(4, 1)]);
        stats[2].hit_and_run_active = true;
        Rc::get_mut(&mut st.profiles).unwrap().list[2].special_rules.push("Harassing".into());
        if strike { stats[2].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
            name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into(),
        }]; }
        let intent = Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true,
            no_defender_step: true, teleport: None };
        let run = |answer: &str| drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() }, &stats, &st,
            &flat_board(), vec![Begin, intent.clone(), Choice { id: "post_melee:b:step".into(), option: answer.into() }], hit_fail_rout);
        let ActStep::NeedChoice { id, owner, options, landings, .. } = run("") else { panic!("no step after strike back, strike={strike}") };
        assert_eq!((id.as_str(), owner.as_str()), ("post_melee:b:step", "b"));
        assert_eq!(options[2], "Harassing");
        assert_eq!(options.len(), if strike { 4 } else { 3 });
        let base = landings.iter().rev().find(|l| l.unit == 2 && !l.moved_to.is_empty()).unwrap().moved_to[0];
        let drag = format!("0:{},0,{}", base[0] + IN2M, base[2]);
        let ActStep::Done { state, .. } = run(&drag) else { panic!("step failed, strike={strike}") };
        assert_eq!(state.alive[0], 0);
        assert_eq!(state.hit_and_run_round[2], st.round);
        assert!((state.positions[2][0][0] - base[0] - IN2M).abs() < 1e-6);
    }
}

#[test]
fn melee_parry_opens_a_question_for_a_human_defender_and_answers_by_rule() {
    use crate::acts::PENDING_EPOCH_PARRY_PICK;
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = melee_line(6.0, 1, 1, vec![blade(1, 1), heavy], 1, 3, vec![]);
    units[2].ctx.parry_dice = 1;
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK; }
    let id = "parry_pick:a:b:melee:strike#1";
    let pick = |option: &str| Choice { id: id.into(), option: option.into() };
    let face = |kind: &str, n: usize| vec![if kind == "defense" { 1 } else { 6 }; n];
    let run = |seats: u32, answers: Vec<Input>| {
        let mut t = vec![Begin, charge_intent("b")];
        t.extend(answers);
        drive_charge_at(Seams { human_seats: seats, rules_epoch: PENDING_EPOCH_PARRY_PICK, ..melee_seams() },
            &units, &st, &flat_board(), t, face)
    };
    let ActStep::NeedChoice { id: asked, owner, parry: Some(q), .. } = run(1 << 2, vec![]) else { panic!("the human defender must be asked") };
    assert_eq!((asked.as_str(), owner.as_str()), (id, "b"));
    assert_eq!((q.groups.len(), q.blocked, q.recommendation.clone(), q.faces.clone()), (2, 1, vec![0, 1], vec![6]));
    let ActStep::Refused { index, reason } = run(1 << 2, vec![pick("2,0")]) else { panic!("an overdraw must be refused") };
    assert_eq!(index, 2);
    assert!(reason.contains("outside 0..=1"), "{reason}");
    let ActStep::NeedChoice { parry: Some(again), .. } = run(1 << 2, vec![]) else { panic!("the refused question stays open") };
    assert_eq!(again, q);
    let ActStep::Done { state: human, lines, .. } = run(1 << 2, vec![pick("1,0")]) else { panic!("a legal pick resolves") };
    assert!(lines.iter().any(|l| l.text.contains("Parry: Defender cancels 1 hit from Blade with AP 0 and 0 hits from Heavy with AP 1")), "{:?}", lines.iter().map(|l| &l.text).collect::<Vec<_>>());
    let ActStep::Done { state: picked, lines, .. } = run(1 << 2, vec![pick("0,1")]) else { panic!("the recommendation resolves") };
    assert_eq!(picked.kits[2], human.kits[2]);
    assert!(lines.iter().any(|l| l.text == "Parry: Defender cancels 0 hits from Blade with AP 0 and 1 hit from Heavy with AP 1"), "{:?}", lines.iter().map(|l| &l.text).collect::<Vec<_>>());
    let ActStep::Done { state: computer, lines, .. } = run(0, vec![]) else { panic!("the computer takes the recommendation") };
    assert_eq!(computer.kits[2], picked.kits[2]);
    assert!(!lines.iter().any(|l| l.text.contains("Parry: Defender cancels")), "the computer writes no Parry pick line");
    for option in ["", "auto"] {
        let ActStep::Done { state: empty, lines, .. } = run(1 << 2, vec![pick(option)]) else { panic!("an explicit {option:?} answer takes the recommendation") };
        assert_eq!(empty.kits[2], picked.kits[2]);
        assert!(lines.iter().any(|l| l.text == "Parry: Defender cancels 0 hits from Blade with AP 0 and 1 hit from Heavy with AP 1 (suggested)"), "{:?}", lines.iter().map(|l| &l.text).collect::<Vec<_>>());
    }
}

#[test]
fn a_one_group_parry_asks_nothing_and_writes_no_pick_line() {
    use crate::acts::PENDING_EPOCH_PARRY_PICK;
    let (st, mut units) = parry_line(vec![blade(1, 1)]);
    units[2].ctx.parry_dice = 1;
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK; }
    let face = |kind: &str, n: usize| vec![if kind == "defense" { 1 } else { 6 }; n];
    let run = |seats: u32| drive_charge_at(Seams { human_seats: seats, rules_epoch: PENDING_EPOCH_PARRY_PICK, ..melee_seams() },
        &units, &st, &flat_board(), vec![Begin, charge_intent("b")], face);
    let (ActStep::Done { state: human, lines: human_lines, .. }, ActStep::Done { state: computer, lines: computer_lines, .. }) =
        (run(1 << 2), run(0)) else { panic!("a one-group Parry has no question") };
    assert_eq!((human, human_lines.clone()), (computer, computer_lines.clone()), "a human and the computer stay identical");
    assert!(human_lines.iter().all(|l| !l.text.contains("Parry: Defender cancels")), "no pick line when no question was asked: {:?}", human_lines.iter().map(|l| &l.text).collect::<Vec<_>>());
}

#[test]
fn marked_parry_answer_is_refused_for_another_roll_faces() {
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = parry_line(vec![blade(1, 1), heavy]);
    units[2].ctx.parry_dice = 2;
    let id = "parry_pick:a:b:melee:strike#1";
    let ActStep::NeedChoice { id: asked, parry: Some(q), .. } = parry_run_faces(&units, &st, [6, 1], vec![]) else { panic!("the human defender must be asked") };
    assert_eq!((asked.as_str(), q.faces.as_slice()), (id, &[6u8, 1][..]));
    let answer = Choice { id: id.into(), option: format!("1,0@{}", q.mark) };
    let face = |kind: &str, n: usize| match kind {
        "parry" => vec![6, 2][..n].to_vec(),
        "defense" => vec![1; n],
        _ => vec![6; n],
    };
    let mut tape = vec![Begin, charge_intent("b"), answer.clone()];
    let mut asked = Vec::new();
    let refused = loop {
        match step_activation(&units, &st, "a", &flat_board(), parry_seams(1 << 2), &tape, true) {
            ActStep::NeedRoll { faces, kind, .. } => { asked.push(kind); tape.push(Faces(face(kind, faces))); }
            other => break other,
        }
    };
    assert!(matches!(refused, ActStep::Refused { index, ref reason } if index == 2 && reason.contains("this answer belongs to another Parry roll")),
        "another roll's mark is refused at its entry, got {refused:?}");
    assert!(!asked.contains(&"defense"), "a wrong mark is refused before any save die is asked: {asked:?}");
    assert!(matches!(parry_run_faces(&units, &st, [6, 1], vec![answer]), ActStep::Done { .. }), "the roll's own mark resolves");
}

#[test]
fn marked_parry_answer_is_refused_when_equal_groups_are_reordered() {
    let heavy = || ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, units) = parry_line(vec![blade(1, 1), heavy()]);
    let ActStep::NeedChoice { parry: Some(q), .. } = parry_run(&units, &st, 6, vec![]) else { panic!() };
    let (st2, units2) = parry_line(vec![heavy(), blade(1, 1)]);
    let ActStep::NeedChoice { id, parry: Some(q2), .. } = parry_run(&units2, &st2, 6, vec![]) else { panic!() };
    assert_eq!(q2.groups.iter().map(|g| g.sources[0].as_str()).collect::<Vec<_>>(), vec!["Heavy", "Blade"], "the rows are reordered");
    assert_eq!((q2.groups.len(), q2.blocked), (q.groups.len(), q.blocked));
    let answer = Choice { id, option: format!("1,0@{}", q.mark) };
    let ActStep::Refused { index, reason } = parry_run(&units2, &st2, 6, vec![answer]) else { panic!() };
    assert_eq!(index, 2);
    assert!(reason.contains("this answer belongs to another Parry roll"), "{reason}");
}

#[test]
fn marked_parry_answer_is_refused_when_a_look_alike_row_differs_by_shred() {
    let base = || ShootProfile { name: "Blade".into(), ..blade(1, 1) };
    let shred = ShootProfile { name: "Blade".into(), shred: true, ..blade(1, 1) };
    let bypass = ShootProfile { name: "Blade".into(), bypass_regen: true, ..blade(1, 1) };
    let (st, units) = parry_line(vec![base(), shred]);
    let ActStep::NeedChoice { parry: Some(q), .. } = parry_run(&units, &st, 6, vec![]) else { panic!() };
    let (st2, units2) = parry_line(vec![base(), bypass]);
    let ActStep::NeedChoice { id, parry: Some(q2), .. } = parry_run(&units2, &st2, 6, vec![]) else { panic!() };
    assert_eq!(q.groups, q2.groups, "without the hidden profile fields the questions look alike");
    assert_ne!(q.mark, q2.mark, "Shred is part of a row's identity");
    let answer = Choice { id, option: format!("1,0@{}", q.mark) };
    let ActStep::Refused { index, reason } = parry_run(&units2, &st2, 6, vec![answer]) else { panic!() };
    assert_eq!(index, 2);
    assert!(reason.contains("this answer belongs to another Parry roll"), "{reason}");
}

#[test]
fn a_parry_answer_to_a_question_that_never_opened_is_refused_at_its_entry() {
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = parry_line(vec![blade(1, 1), heavy]);
    units[2].ctx.parry_dice = 0;
    let id = "parry_pick:a:b:melee:strike#1";
    let answer = Choice { id: id.into(), option: "1,0@0000000000000000".into() };
    let ActStep::Refused { index, reason } = parry_run(&units, &st, 6, vec![answer]) else { panic!("a tape answering no question must be refused") };
    assert_eq!(index, 2);
    assert!(reason.contains("no Parry choice is open"), "{reason}");
    assert!(matches!(parry_run(&units, &st, 6, vec![]), ActStep::Done { .. }), "the tape without that entry runs through");
}

#[test]
fn a_marked_parry_answer_applies_once_before_a_later_question_and_on_each_replay() {
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = melee_line(6.0, 1, 1, vec![blade(1, 1), heavy], 2, 3, vec![]);
    units[2].ctx.parry_dice = 1;
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK; }
    let parry_id = "parry_pick:a:b:melee:strike#1";
    let ActStep::NeedChoice { parry: Some(q), .. } = parry_run_faces(&units, &st, [6, 1], vec![]) else { panic!() };
    let marked = format!("1,0@{}", q.mark);
    let later_id = "wound_alloc:a:b:melee:strike";
    let first = parry_run_faces(&units, &st, [6, 1], vec![
        Choice { id: parry_id.into(), option: marked.clone() },
        Choice { id: later_id.into(), option: String::new() },
    ]);
    let ActStep::NeedChoice { id: later, parry: None, owner, .. } = first else { panic!("a later question must follow: {first:?}") };
    assert_eq!((later.as_str(), owner.as_str()), (later_id, "b"));
    let tape = vec![
        Choice { id: parry_id.into(), option: marked },
        Choice { id: later_id.into(), option: "slot:0".into() },
    ];
    let end = |answers: Vec<Input>| match parry_run_faces(&units, &st, [6, 1], answers) {
        ActStep::Done { state, lines, .. } => (state, lines),
        other => panic!("expected Done, got {other:?}"),
    };
    let (want, want_lines) = end(tape.clone());
    assert_eq!(want_lines.iter().filter(|l| l.text.starts_with("Parry: Defender rolls")).count(), 1, "one Parry roll, no extra die");
    assert_eq!(want_lines.iter().filter(|l| l.text.starts_with("Parry: Defender cancels")).count(), 1, "the Parry answer applies once");
    assert_eq!(want_lines.iter().filter(|l| l.rule == "wound_alloc").count(), 1, "the later question is answered once");
    for replay in 2..=3 {
        let (got, lines) = end(tape.clone());
        assert_eq!((got, lines), (want.clone(), want_lines.clone()), "replay {replay}");
    }
}

#[test]
fn two_marked_parry_answers_land_on_their_own_strike_and_replay_identically() {
    let heavy = || ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let pike = || ShootProfile { name: "Pike".into(), ap: 2, ..blade(1, 1) };
    let (st, mut units) = melee_line(6.0, 1, 3, vec![blade(1, 1), heavy()], 1, 3, vec![blade(1, 1), pike()]);
    units[0].ctx.parry_dice = 1;
    units[2].ctx.parry_dice = 1;
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK; }
    let face = |kind: &str, n: usize| vec![if kind == "defense" { 1 } else { 6 }; n];
    let run = |answers: Vec<Input>| {
        let mut t = vec![Begin, charge_intent("b")];
        t.extend(answers);
        drive_charge_at(parry_seams((1 << 1) | (1 << 2)), &units, &st, &flat_board(), t, face)
    };
    let first_id = "parry_pick:a:b:melee:strike#1";
    let second_id = "parry_pick:b:a:melee:strike#1";
    let ActStep::NeedChoice { id, owner, parry: Some(q1), .. } = run(vec![]) else { panic!("the charging strike must ask its defender") };
    assert_eq!((id.as_str(), owner.as_str(), q1.groups.len(), q1.blocked), (first_id, "b", 2, 1));
    let ActStep::NeedChoice { id, owner, parry: Some(q2), .. } = run(vec![Choice { id: first_id.into(), option: String::new() }]) else { panic!("the strike-back must ask its defender") };
    assert_eq!((id.as_str(), owner.as_str(), q2.groups.len(), q2.blocked), (second_id, "a", 2, 1));
    assert_ne!(q1.mark, q2.mark, "each strike's groups give its own mark");
    let first = Choice { id: first_id.into(), option: format!("1,0@{}", q1.mark) };
    let second = Choice { id: second_id.into(), option: format!("1,0@{}", q2.mark) };
    let tape = vec![first.clone(), second.clone()];
    let end = || match run(tape.clone()) {
        ActStep::Done { state, lines, .. } => (state, lines),
        other => panic!("both answers must resolve, got {other:?}"),
    };
    let (want, want_lines) = end();
    let said: Vec<&str> = want_lines.iter().map(|l| l.text.as_str()).collect();
    assert!(said.iter().any(|l| l.contains("Parry: Defender cancels 1 hit from Blade with AP 0 and 0 hits from Heavy with AP 1")), "{said:?}");
    assert!(said.iter().any(|l| l.contains("Parry: Charger cancels 1 hit from Blade with AP 0 and 0 hits from Pike with AP 2")), "{said:?}");
    assert_eq!(want_lines.iter().filter(|l| l.text.starts_with("Parry: Defender rolls")).count(), 1, "one Parry roll for the charge");
    assert_eq!(want_lines.iter().filter(|l| l.text.starts_with("Parry: Charger rolls")).count(), 1, "one Parry roll for the strike-back");
    for replay in 2..=3 {
        let (got, lines) = end();
        assert_eq!((got, lines), (want.clone(), want_lines.clone()), "replay {replay}");
    }
    let swapped_first = vec![Choice { id: first_id.into(), option: format!("1,0@{}", q2.mark) }, second.clone()];
    match run(swapped_first) {
        ActStep::Refused { index, reason } => {
            assert_eq!(index, 2);
            assert!(reason.contains("this answer belongs to another Parry roll"), "{reason}");
        }
        other => panic!("the first swapped mark must be refused, got {other:?}"),
    }
    let swapped_second = vec![first, Choice { id: second_id.into(), option: format!("1,0@{}", q1.mark) }];
    match run(swapped_second) {
        ActStep::Refused { index, reason } => {
            assert_eq!(index, 3);
            assert!(reason.contains("this answer belongs to another Parry roll"), "{reason}");
        }
        other => panic!("the second swapped mark must be refused, got {other:?}"),
    }
}

#[test]
fn before_epoch_245_parry_rolls_and_logs_as_before_with_no_mark() {
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = parry_line(vec![blade(1, 1), heavy]);
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK - 1; }
    let face = |kind: &str, n: usize| vec![if kind == "defense" { 1 } else { 6 }; n];
    let run = |epoch: u32, seats: u32| drive_charge_at(Seams { human_seats: seats, rules_epoch: epoch, ..melee_seams() },
        &units, &st, &flat_board(), vec![Begin, charge_intent("b")], face);
    let ActStep::Done { state: old, lines: old_lines, .. } = run(PENDING_EPOCH_PARRY_PICK - 1, 1 << 2) else { panic!("below 245 the pick is silent") };
    let ActStep::Done { state: cold, lines: cold_lines, .. } = run(PENDING_EPOCH_PARRY_PICK - 2, 0) else { panic!() };
    assert_eq!((old, old_lines.clone()), (cold, cold_lines.clone()), "dice and log are byte-identical below 245");
    assert!(old_lines.iter().all(|l| !l.text.contains('@')), "no mark appears below 245");
}

#[test]
fn parry_pick_prefix_is_unknown_below_epoch_245() {
    use crate::acts::PENDING_EPOCH_PARRY_PICK;
    let heavy = ShootProfile { name: "Heavy".into(), ap: 1, ..blade(1, 1) };
    let (st, mut units) = melee_line(6.0, 1, 1, vec![blade(1, 1), heavy], 1, 3, vec![]);
    for u in &mut units { u.ctx.rules_epoch = PENDING_EPOCH_PARRY_PICK - 1; }
    let id = "parry_pick:a:b:melee:strike#1";
    for option in ["", "0,1"] {
        let t = vec![Begin, charge_intent("b"), Choice { id: id.into(), option: option.into() }];
        let got = step_activation(&units, &st, "a", &flat_board(),
            Seams { human_seats: 1 << 2, rules_epoch: PENDING_EPOCH_PARRY_PICK - 1, ..melee_seams() }, &t, true);
        match got {
            ActStep::Refused { index, reason } => {
                assert_eq!(index, 2);
                assert!(reason.contains("unknown choice kind parry_pick:"), "{reason}");
            }
            other => panic!("below 245 the Parry prefix is an unknown choice, got {other:?}"),
        }
    }
}

#[path = "activation_bounding_on_hold.rs"]
mod bounding_on_hold;
