//! The Versatile mode of a human shooter's volley is the player's pick, asked through the
//! core as a `NeedChoice` (`versatile_mode:<unit>`, options `ap` / `hit`), where the volley decides it (the first eligible shot).

use super::*;
use crate::activation::{step_activation, ActStep, Input};

/// "a" (buff_line, its Rifle Versatile) holds and shoots "b" over 9" away; every roll answered with sixes, `choice` appended.
fn run(st: &State, statics: &[UnitStatic], choice: Option<&str>) -> ActStep {
    let seams = Seams { rules_epoch: 95, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(choice.map(|o| Input::Choice { id: "versatile_mode:a".into(), option: o.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 40 steps")
}

fn picked(a: ActStep) -> i64 {
    let ActStep::Done { state, .. } = a else { panic!("{a:?}") };
    state.versatile_pick_mode[0]
}

/// RED before: the kind did not exist (the probe was refused as an unknown choice kind). The probe asks, owned by the shooter;
/// each answer is the mode the volley rolls with and the latch the delta carries; no choice = the core's best mode.
#[test]
fn the_versatile_mode_is_the_players_pick() {
    let (st, mut statics) = buff_line();
    statics[0].shoot[0].versatile_attack = true;
    let ActStep::NeedChoice { id, options, owner, .. } = run(&st, &statics, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("versatile_mode:a", vec!["ap".to_string(), "hit".to_string()], "a"));
    assert_eq!(picked(run(&st, &statics, Some("ap"))), 2, "AP(+1) latched");
    assert_eq!(picked(run(&st, &statics, Some("hit"))), 1, "+1 to hit latched");
    assert!(picked(run(&st, &statics, None)) > 0, "no choice: the core's own best mode");
    assert!(matches!(run(&st, &statics, Some("both")), ActStep::Refused { .. }), "not an option");
}

/// "a" (Q3+, Versatile CCW) charges "b" (Def 2+, where the computer's best mode is AP(+1)) from 8";
/// returns the final step and every roll's (kind, target) asked along the way.
fn run_charge(st: &State, statics: &[UnitStatic], choice: Option<&str>) -> (ActStep, Vec<(String, i64)>) {
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
    let board = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams {
            table_size_feet: [4.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let mut t = vec![
        Input::Begin,
        Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None },
    ];
    t.extend(choice.map(|o| Input::Choice { id: "versatile_mode:a".into(), option: o.into() }));
    let mut rolls = Vec::new();
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, kind, target, .. } => {
                rolls.push((kind.to_string(), target));
                // Plant hits (5) on attack rolls and misses (1) on defense/morale so the save target is reached.
                let face = if kind == "attack" { 5 } else { 1 };
                t.push(Input::Faces(vec![face; faces]));
            }
            other => return (other, rolls),
        }
    }
    panic!("no end in 40 steps")
}

fn done_lines(a: &ActStep) -> Vec<String> {
    let ActStep::Done { lines, .. } = a else { panic!("{a:?}") };
    lines.iter().map(|l| l.text.clone()).collect()
}

/// RED before: `sim::versatile_latch` in the melee strike phase never asked `tray.versatile_mode()`, so a human
/// charge always took the computer's pick (AP(+1) for Q3+ vs Def 2+) and ignored an answered `"hit"` or probe.
#[test]
fn the_versatile_mode_on_a_charge_is_the_players_pick() {
    let (mut st, mut statics) = buff_line();
    st.alive[1] = 0;
    st.positions[1] = vec![];
    st.attached = vec![vec![]; 4].into();
    st.attached_to = vec![None; 4].into();
    st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.5 * IN2M]];
    st.positions[2] = vec![[8.0 * IN2M, 0.0, 0.0], [8.0 * IN2M, 0.0, 1.5 * IN2M], [8.0 * IN2M, 0.0, 3.0 * IN2M]];
    st.radii = Rc::new(vec![vec![0.5 * IN2M; 2], vec![0.5 * IN2M], vec![0.5 * IN2M; 3], vec![0.5 * IN2M]]);
    statics[0].ctx.quality = 3;
    statics[0].ctx.models = 2;
    statics[0].ctx.rules_epoch = CURRENT_RULES_EPOCH;
    statics[0].melee[0].versatile_attack = true;
    statics[2].ctx.defense = 2;
    statics[2].ctx.models = 3;
    statics[2].ctx.rules_epoch = CURRENT_RULES_EPOCH;

    // Unanswered probe asks BEFORE any strike die is rolled.
    let (step, probe_rolls) = run_charge(&st, &statics, Some(""));
    let ActStep::NeedChoice { id, options, owner, .. } = step else { panic!("the charge probe asks, got {step:?}") };
    assert!(probe_rolls.is_empty(), "choice must come before the strike dice: {probe_rolls:?}");
    assert_eq!((id.as_str(), options, owner.as_str()), ("versatile_mode:a", vec!["ap".to_string(), "hit".to_string()], "a"));

    // No choice offered (computer / recorded game): keeps the automatic AP(+1) pick (hits 3+, saves 3+).
    let (ai_step, ai_rolls) = run_charge(&st, &statics, None);
    let ai_lines = done_lines(&ai_step);
    assert_eq!(picked(ai_step), 2, "computer picks AP(+1) for Q3+ vs Def 2+");
    assert_eq!(ai_rolls[0], ("attack".into(), 3), "computer hits on 3+: {ai_rolls:?}");
    assert_eq!(ai_rolls[1], ("defense".into(), 3), "computer AP(+1) moves Def 2+ to 3+: {ai_rolls:?}");
    assert_eq!(ai_lines.iter().filter(|l| l.contains("picks ") && l.contains("for this activation")).count(), 1, "{ai_lines:?}");

    // Player picks "hit" where the computer would take AP(+1): hits on 2+, saves stay 2+, one log line.
    let (hit_step, hit_rolls) = run_charge(&st, &statics, Some("hit"));
    let hit_lines = done_lines(&hit_step);
    assert_eq!(picked(hit_step), 1, "+1 to hit latched");
    assert_eq!(hit_rolls[0], ("attack".into(), 2), "player +1 to hit moves Q3+ to 2+: {hit_rolls:?}");
    assert_eq!(hit_rolls[1], ("defense".into(), 2), "player +1 to hit leaves Def 2+ untouched: {hit_rolls:?}");
    let hit_pick_lines: Vec<_> = hit_lines.iter().filter(|l| l.contains("picks ") && l.contains("for this activation")).collect();
    assert_eq!(hit_pick_lines.len(), 1, "exactly one Versatile pick line: {hit_lines:?}");
    assert!(hit_pick_lines[0].contains("+1 to hit"), "{hit_pick_lines:?}");

    // Player picks "ap": hits on 3+, saves move to 3+, one log line.
    let (ap_step, ap_rolls) = run_charge(&st, &statics, Some("ap"));
    let ap_lines = done_lines(&ap_step);
    assert_eq!(picked(ap_step), 2, "AP(+1) latched");
    assert_eq!(ap_rolls[0], ("attack".into(), 3), "player AP(+1) hits on 3+: {ap_rolls:?}");
    assert_eq!(ap_rolls[1], ("defense".into(), 3), "player AP(+1) moves Def 2+ to 3+: {ap_rolls:?}");
    let ap_pick_lines: Vec<_> = ap_lines.iter().filter(|l| l.contains("picks ") && l.contains("for this activation")).collect();
    assert_eq!(ap_pick_lines.len(), 1, "exactly one Versatile pick line: {ap_lines:?}");
    assert!(ap_pick_lines[0].contains("AP(+1)"), "{ap_pick_lines:?}");

    // Unknown option is refused.
    assert!(matches!(run_charge(&st, &statics, Some("both")).0, ActStep::Refused { .. }), "not an option");
}
