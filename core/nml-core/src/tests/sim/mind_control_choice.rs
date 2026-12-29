//! Human owner pick for Mind Control and its spell twins (Deep Hypnosis, Seductive Invocation):
//! Mind Control's failed test gives the owner a 6" straight-line move, once per unit per round.
//! When `mind_control:<bearer>:<target>` is probed in the activation
//! transcript, the core asks the owner after a failed morale test with hints `[move_in, rule]` and moves
//! the target chain by the owner's chosen straight-line displacement (or leaves it put on `"skip"`).
//! When unprobed (AI or recorded games), the exact automatic denial push stands unchanged.
use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::acts::CURRENT_RULES_EPOCH;
use crate::rules::Spell;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::Terrain;
use crate::unit::UnitStatic;
use crate::IN2M;
use std::rc::Rc;
use Input::{Begin, Cast, Casts, Choice, Faces, Intent};

fn at(x_in: f64, z_in: f64) -> [f64; 3] {
    [x_in * IN2M, 0.0, z_in * IN2M]
}

fn spot(slot: usize, x_in: f64, z_in: f64) -> String {
    format!("{slot}:{},0,{}", x_in * IN2M, z_in * IN2M)
}

fn mc_fixture(with_hero: bool, target_x: f64) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut p = Profile {
        unit_id: "a".into(),
        name: "Psion".into(),
        quality: 4,
        defense: 4,
        tough: 1,
        wounds_max: vec![1],
        model_count: 1,
        special_rules: vec!["Mind Control".into()],
        game_system: "gf".into(),
        faction_folder: "jackals".into(),
        ..st.profiles.list[0].clone()
    };
    let mut reg = crate::rules::Registries::new(&repo_root());
    let bearer = UnitStatic::build_for(&mut reg, &p, CURRENT_RULES_EPOCH);
    p.special_rules.clear();
    st.profiles = Rc::new(Profiles { list: vec![p; 4], index: Default::default() });
    st.round = 1;
    st.positions = vec![
        vec![at(0.0, 0.0)],
        vec![at(-20.0, 0.0)],
        vec![at(target_x, -0.75), at(target_x, 0.75)],
        vec![at(target_x, 2.25)],
    ];
    st.radii = Rc::new(vec![vec![0.5 * IN2M], vec![0.5 * IN2M], vec![0.5 * IN2M; 2], vec![0.5 * IN2M]]);
    st.wounds = vec![vec![1], vec![1], vec![1, 1], vec![1]];
    st.alive = vec![1, 1, 2, if with_hero { 1 } else { 0 }];
    st.attached = Rc::new(vec![vec![], vec![], if with_hero { vec![3] } else { vec![] }, vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, if with_hero { Some(2) } else { None }]);
    let mut target = UnitStatic { name: "Target".into(), model_count: 2, wounds_max: vec![1, 1], ..Default::default() };
    target.ctx.quality = 4;
    let hero = UnitStatic { name: "Hero".into(), model_count: 1, wounds_max: vec![1], ..Default::default() };
    (st, vec![bearer, UnitStatic { name: "Spare".into(), ..Default::default() }, target, hero])
}

fn hold_intent() -> Input {
    Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }
}

fn run_mc_step(st: &State, statics: &[UnitStatic], terrain: &Terrain, choices: &[(&str, &str)], morale_face: u8) -> ActStep {
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, hero_attach: true, ..Seams::default() };
    let mut t = vec![Begin, hold_intent()];
    t.extend(choices.iter().map(|(id, o)| Choice { id: (*id).into(), option: (*o).into() }));
    for _ in 0..8 {
        match step_activation(statics, st, "a", terrain, seams, &t, true) {
            ActStep::NeedRoll { faces, .. } => t.push(Faces(vec![morale_face; faces])),
            other => return other,
        }
    }
    panic!("step_activation did not settle")
}

#[test]
fn mind_control_probe_asks_owner_after_failed_morale_and_drag_moves_whole_chain() {
    let (st, statics) = mc_fixture(true, 12.0);
    let terrain = Terrain::default();
    match run_mc_step(&st, &statics, &terrain, &[("mind_control:a:b", "")], 1) {
        ActStep::NeedChoice { id, options, owner, .. } => {
            assert_eq!(id, "mind_control:a:b");
            assert_eq!(owner, "a");
            assert_eq!(options, vec!["6".to_string(), "Mind Control".to_string()]);
        }
        other => panic!("expected NeedChoice, got {other:?}"),
    }
    let pick = spot(0, 12.0, 3.25);
    match run_mc_step(&st, &statics, &terrain, &[("mind_control:a:b", &pick)], 1) {
        ActStep::Done { state, lines, landings, .. } => {
            assert!(state.shaken[2], "target stays Shaken");
            assert_eq!(state.mind_control_moved_round[2], 1, "moved once-per-round stamp");
            for (k, z_want) in [(0, 3.25), (1, 4.75)] {
                assert!((state.positions[2][k][0] / IN2M - 12.0).abs() < 1e-6);
                assert!((state.positions[2][k][2] / IN2M - z_want).abs() < 1e-6);
            }
            assert!((state.positions[3][0][0] / IN2M - 12.0).abs() < 1e-6, "joined hero translates with host");
            assert!((state.positions[3][0][2] / IN2M - 6.25).abs() < 1e-6, "joined hero moves +4\" north");
            assert!(landings.iter().any(|l| l.unit == 2 && !l.moved_to.is_empty()));
            assert!(landings.iter().any(|l| l.unit == 3 && !l.moved_to.is_empty()));
            assert!(lines.iter().any(|l| l.text.contains("Mind Control") && l.text.contains("4.0\"")));
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

#[test]
fn mind_control_skip_keeps_shaken_and_leaves_target_unmoved_without_round_stamp() {
    let (st, statics) = mc_fixture(false, 12.0);
    match run_mc_step(&st, &statics, &Terrain::default(), &[("mind_control:a:b", "skip")], 1) {
        ActStep::Done { state, .. } => {
            assert!(state.shaken[2], "failed morale still shakes");
            assert_eq!(state.mind_control_moved_round[2], -1, "unmoved target is not stamped");
            assert!((state.positions[2][0][0] / IN2M - 12.0).abs() < 1e-6);
            assert!((state.positions[2][0][2] / IN2M - (-0.75)).abs() < 1e-6);
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

#[test]
fn mind_control_over_band_or_off_table_is_refused_at_choice_input() {
    let (st, statics) = mc_fixture(false, 12.0);
    match run_mc_step(&st, &statics, &Terrain::default(), &[("mind_control:a:b", &spot(0, 12.0, 7.0))], 1) {
        ActStep::Refused { index, reason } => {
            assert_eq!(index, 2, "refused at the choice input");
            assert!(reason.contains("6\""), "reason names the 6\" cap: {reason}");
        }
        other => panic!("expected Refused for >6\", got {other:?}"),
    }
    let (mut edge_st, edge_statics) = mc_fixture(false, 22.0);
    edge_st.positions[0] = vec![at(12.0, 0.0)];
    let board = Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams {
            table_size_feet: [4.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    match run_mc_step(&edge_st, &edge_statics, &board, &[("mind_control:a:b", &spot(0, 26.0, 0.0))], 1) {
        ActStep::Refused { index, reason } => {
            assert_eq!(index, 2, "refused at the choice input");
            assert!(reason.contains("off the table"), "reason names off-table: {reason}");
        }
        other => panic!("expected Refused for off-table, got {other:?}"),
    }
}

#[test]
fn mind_control_unprobed_keeps_exact_automatic_denial_push() {
    let (st, statics) = mc_fixture(false, 12.0);
    match run_mc_step(&st, &statics, &Terrain::default(), &[], 1) {
        ActStep::Done { state, .. } => {
            assert!(state.shaken[2]);
            assert!((state.positions[2][0][0] / IN2M - 18.0).abs() < 1e-3, "auto pushes 6\" east");
            assert!((state.positions[2][0][2] / IN2M - (-0.75)).abs() < 1e-3);
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

#[test]
fn morale_test_spells_probe_and_move_by_owner_pick_while_unprobed_keeps_auto() {
    for spell_name in ["Deep Hypnosis", "Seductive Invocation"] {
        let (mut st, mut statics) = mc_fixture(false, 12.0);
        statics[0].mind_control.clear();
        statics[0].is_caster = true;
        statics[0].casts_per_round = 2;
        statics[0].spells = vec![Spell {
            name: spell_name.into(),
            status: "castable".into(),
            threshold: 1,
            range_in: 18.0,
            needs_los: true,
            target_count: 1,
            effect_kind: "utility".into(),
            ..Default::default()
        }];
        st.casts = vec![2, 0, 0, 0];
        let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, hero_attach: true, ..Seams::default() };
        let cast_in = CastInput { seq: 0, caster: "a".into(), spell: spell_name.into(), targets: vec!["b".into()], base: 4, threshold: 1, ..Default::default() };
        let run = |choice: Option<&str>| {
            let mut t = vec![Begin, Casts, Cast(cast_in.clone()), Faces(vec![6]), Faces(vec![1])];
            if let Some(opt) = choice {
                t.push(Choice { id: "mind_control:a:b".into(), option: opt.into() });
            }
            step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true)
        };
        match run(Some("")) {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!((id.as_str(), owner.as_str()), ("mind_control:a:b", "a"));
                assert_eq!(options, vec!["6".to_string(), spell_name.to_string()]);
            }
            other => panic!("{spell_name}: expected NeedChoice, got {other:?}"),
        }
        let pick = spot(0, 12.0, -4.75);
        match run(Some(&pick)) {
            ActStep::Done { state, .. } => {
                assert!(state.shaken[2], "{spell_name}: target Shaken");
                assert_eq!(state.mind_control_moved_round[2], 1, "{spell_name}: round stamped");
                assert!((state.positions[2][0][0] / IN2M - 12.0).abs() < 1e-6);
                assert!((state.positions[2][0][2] / IN2M - (-4.75)).abs() < 1e-6);
            }
            other => panic!("{spell_name}: expected Done on drag, got {other:?}"),
        }
        match run(None) {
            ActStep::Done { state, .. } => {
                assert!((state.positions[2][0][0] / IN2M - 18.0).abs() < 1e-3, "{spell_name}: unprobed auto pushes 6\" east");
            }
            other => panic!("{spell_name}: expected Done unprobed, got {other:?}"),
        }
    }
}

/// The move across Dangerous ground (GF / AoF Core Rules v3.6.1 p. 1) owes the target its test, placed by the bearer's player or
/// by the game; the unit is Shaken already, so its wounds owe no second Morale Test. A move over clear ground and an older game: none.
#[test]
fn the_moved_target_is_tested_on_dangerous_ground_and_takes_one_morale_test() {
    let frame = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let mines = crate::terrain::Obb { c: [14.0 * IN2M, 0.0], he: [0.5 * IN2M, 24.0 * IN2M], yaw: 0.0, kind: crate::terrain::DANGEROUS, slabs: Vec::new() };
    let board = Terrain::build(&crate::terrain::PlainTerrain { sandbox: vec![mines], cell_params: frame, ..Default::default() });
    let (st, statics) = mc_fixture(false, 12.0);
    let run = |epoch, answer: Option<&str>| {
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, dangerous_end_morale: true, ..Seams::default() };
        let (mut t, mut rolled) = (vec![Begin, hold_intent()], Vec::new());
        t.extend(answer.map(|o| Choice { id: "mind_control:a:b".into(), option: o.into() }));
        loop {
            match step_activation(&statics, &st, "a", &board, seams, &t, true) {
                ActStep::NeedRoll { faces, kind, .. } => {
                    rolled.push((kind, faces));
                    t.push(Faces(if kind == "dangerous" { vec![1, 6] } else { vec![1; faces] }));
                }
                ActStep::Done { state, .. } => return (rolled, state.alive[2], state.shaken[2]),
                other => panic!("not over: {other:?}"),
            }
        }
    };
    let (east, west) = (spot(0, 15.5, -0.75), spot(0, 9.0, -0.75));
    for answer in [Some(east.as_str()), None] {
        assert_eq!(run(CURRENT_RULES_EPOCH, answer), (vec![("morale", 1), ("dangerous", 2)], 1, true), "{answer:?}");
        assert_eq!(run(198, answer), (vec![("morale", 1)], 2, true), "{answer:?}");
    }
    assert_eq!(run(CURRENT_RULES_EPOCH, Some(&west)), (vec![("morale", 1)], 2, true), "clear ground");
}

/// AoF: Regiments: the straight push takes the front of the block along, by the owner's pick and by the core's own.
#[test]
fn a_mind_controlled_block_takes_its_front_along() {
    let pick = spot(0, 12.0, 3.25);
    let by_owner = vec![("mind_control:a:b", pick.as_str())];
    for choices in [by_owner, vec![]] {
        let (mut st, statics) = mc_fixture(false, 12.0);
        st.regiment = vec![None; 4];
        st.regiment[2] = Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: [0.0; 3], frontage: 2, start_models: 2 });
        let seams = Seams { rules_epoch: crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE, tray_exact: true, hero_attach: true, ..Seams::default() };
        let mut t = vec![Begin, hold_intent()];
        t.extend(choices.iter().map(|(id, o)| Choice { id: (*id).into(), option: (*o).into() }));
        let state = loop {
            match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
                ActStep::NeedRoll { faces, .. } => t.push(Faces(vec![1; faces])),
                ActStep::Done { state, .. } => break state,
                other => panic!("{other:?}"),
            }
        };
        let moved = [0, 2].map(|k| state.positions[2][0][k] - st.positions[2][0][k]);
        assert!(moved[0].hypot(moved[1]) > IN2M, "{}: no push", choices.len());
        let front = state.regiment[2].unwrap().anchor;
        assert!((front[0] - moved[0]).hypot(front[2] - moved[1]) < 1e-6, "{}: front {front:?}, models {moved:?}", choices.len());
    }
}
