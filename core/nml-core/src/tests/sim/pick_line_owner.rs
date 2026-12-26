//! The line of an owner's pick ends in " (picked by the owner)" or " (automatic)" only where the owner was ASKED,
//! from `EPOCH_199_MARK_GRANTS`: not asked, the computer, or below 199 keeps the line exactly as it was.

use super::*;
use crate::activation::{step_activation, ActStep, Input};

const ASKED: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const BEFORE: u32 = ASKED - 1;

fn tag_id() -> String {
    let key = "a";
    format!("tag_target:{key}")
}

fn rule_id(rule: &str) -> String {
    let key = "a";
    format!("tag_target:{key}:{rule}")
}

fn step_texts(st: &State, statics: &[UnitStatic], epoch: u32, id: &str, answer: Option<&str>, prefix: &str) -> Vec<String> {
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: id.into(), option: o.into() }));
    let board = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            ActStep::Done { lines, .. } => return lines.into_iter().filter(|l| l.text.starts_with(prefix)).map(|l| l.text).collect(),
            other => panic!("{prefix}: unexpected step {other:?}"),
        }
    }
    panic!("{prefix}: no end in 40 steps")
}

fn tray_texts(st: &State, statics: &[UnitStatic], epoch: u32, id: &str, answer: Option<&str>, prefix: &str) -> (Vec<String>, Vec<String>) {
    let mut tray = Tray::supplied(Vec::new());
    if let Some(o) = answer { tray.offer_free(id.to_string(), Some(o.to_string())); }
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let board = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut rng = crate::rng::GodotRng::new(0);
    let (_, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &board, seams, &mut rng, &mut tray).expect("resolves");
    let said = tray.all_lines().into_iter().map(|l| l.text).filter(|t| t.starts_with(prefix)).collect();
    let logged = shot.log.into_iter().filter(|t| t.starts_with(prefix)).collect();
    (said, logged)
}

#[track_caller]
fn mark_says(step: &[String], tray: &[String], log: &[String], tail: &str) {
    assert_eq!(step.len(), 1, "step lines: {step:?}");
    assert_eq!(tray.len(), 1, "tray lines: {tray:?}");
    assert_eq!(log.len(), 1, "shot.log lines: {log:?}");
    assert!(log[0].ends_with(tail), "shot.log `{}` must end `{tail}`", log[0]);
    assert_eq!(tray[0], step[0], "tray and step carry the same words");
    assert_eq!(log[0], step[0], "shot.log and the tray line carry the same words");
}

fn piercing_tag_line() -> (State, Vec<UnitStatic>) {
    tag_line("Piercing Tag", 2, 24.0)
}

fn precision_target_line(markers: i64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_placed_marker".into(), markers, place_roll: 0, uses_per_game: 1, range_in: 18.0,
        target: "enemy".into(), ..ub("Precision Target")
    }];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    statics[2].ctx.tough = 3;
    st.positions[3] = vec![[9.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    statics[3].model_count = 1;
    statics[3].wounds_max = vec![1];
    statics[3].ctx.defense = 4;
    statics[3].ctx.tough = 1;
    (st, statics)
}

fn precision_tag_line(markers: i64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_removed_marker".into(), markers, place_roll: 0, uses_per_game: 1, range_in: 24.0,
        target: "enemy".into(), ..ub("Precision Tag")
    }];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    statics[2].ctx.tough = 3;
    st.positions[3] = vec![[20.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    statics[3].model_count = 1;
    statics[3].wounds_max = vec![1];
    statics[3].ctx.defense = 4;
    statics[3].ctx.tough = 1;
    (st, statics)
}

fn lone_speed_debuff_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        range_in: 24.0, target: "enemy".into(), grants_rule: "Slow".into(), once: true, ..ub("Speed Debuff")
    }];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    statics[2].ctx.tough = 3;
    st.positions[3] = vec![[20.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    statics[3].model_count = 1;
    statics[3].wounds_max = vec![1];
    statics[3].ctx.defense = 4;
    statics[3].ctx.tough = 1;
    // "ah" is a second legal single-model enemy at 16".
    st.player[1] = st.player[2];
    st.positions[1] = vec![[16.0 * IN2M, 0.0, 0.0]];
    statics[1].ctx.tough = 1;
    (st, statics)
}

fn joined_speed_debuff_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = lone_speed_debuff_line();
    // "b" is a multi-model unit with the joined Hero "bh": a legal pick that takes the whole-unit line.
    st.positions[2] = (0..10).map(|i| [(9.0 + 0.02 * i as f64) * IN2M, 0.0, 0.0]).collect();
    Rc::make_mut(&mut st.radii)[2] = vec![IN2M; 10];
    st.wounds[2] = vec![1; 10];
    st.alive[2] = 10;
    statics[2].model_count = 10;
    statics[2].wounds_max = vec![1; 10];
    st.positions[3] = vec![[9.0 * IN2M, 0.0, 0.0]];
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    (st, statics)
}

#[test]
fn piercing_tag_line_says_who_picked() {
    let (st, statics) = piercing_tag_line();
    let id = tag_id();
    let picked = step_texts(&st, &statics, ASKED, &id, Some("bh"), "Piercing Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("bh"), "Piercing Tag:");
    mark_says(&picked, &tray, &log, " (picked by the owner)");
    let auto = step_texts(&st, &statics, ASKED, &id, Some("auto"), "Piercing Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("auto"), "Piercing Tag:");
    mark_says(&auto, &tray, &log, " (automatic)");
    let quiet = step_texts(&st, &statics, ASKED, &id, None, "Piercing Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, None, "Piercing Tag:");
    mark_says(&quiet, &tray, &log, " +1 AP");
    for answer in ["bh", "auto"] {
        let old = step_texts(&st, &statics, BEFORE, &id, Some(answer), "Piercing Tag:");
        let (tray, log) = tray_texts(&st, &statics, BEFORE, &id, Some(answer), "Piercing Tag:");
        mark_says(&old, &tray, &log, " +1 AP");
    }
}

#[test]
fn precision_target_line_says_who_picked() {
    let (st, statics) = precision_target_line(1);
    let id = tag_id();
    let picked = step_texts(&st, &statics, ASKED, &id, Some("bh"), "Precision Target:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("bh"), "Precision Target:");
    mark_says(&picked, &tray, &log, " (picked by the owner)");
    let auto = step_texts(&st, &statics, ASKED, &id, Some("auto"), "Precision Target:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("auto"), "Precision Target:");
    mark_says(&auto, &tray, &log, " (automatic)");
    let quiet = step_texts(&st, &statics, ASKED, &id, None, "Precision Target:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, None, "Precision Target:");
    mark_says(&quiet, &tray, &log, " +1 to hit");
    for answer in ["bh", "auto"] {
        let old = step_texts(&st, &statics, BEFORE, &id, Some(answer), "Precision Target:");
        let (tray, log) = tray_texts(&st, &statics, BEFORE, &id, Some(answer), "Precision Target:");
        mark_says(&old, &tray, &log, " +1 to hit");
    }
}

#[test]
fn precision_tag_line_says_who_picked() {
    let (st, statics) = precision_tag_line(2);
    let id = tag_id();
    let picked = step_texts(&st, &statics, ASKED, &id, Some("bh"), "Precision Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("bh"), "Precision Tag:");
    mark_says(&picked, &tray, &log, " (picked by the owner)");
    let auto = step_texts(&st, &statics, ASKED, &id, Some("auto"), "Precision Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, Some("auto"), "Precision Tag:");
    mark_says(&auto, &tray, &log, " (automatic)");
    let quiet = step_texts(&st, &statics, ASKED, &id, None, "Precision Tag:");
    let (tray, log) = tray_texts(&st, &statics, ASKED, &id, None, "Precision Tag:");
    mark_says(&quiet, &tray, &log, " +1 to hit");
    for answer in ["bh", "auto"] {
        let old = step_texts(&st, &statics, BEFORE, &id, Some(answer), "Precision Tag:");
        let (tray, log) = tray_texts(&st, &statics, BEFORE, &id, Some(answer), "Precision Tag:");
        mark_says(&old, &tray, &log, " +1 to hit");
    }
}

#[test]
fn speed_debuff_line_says_who_picked() {
    let id = rule_id("Speed Debuff");
    let (lone, lone_statics) = lone_speed_debuff_line();
    let check = |st: &State, statics: &[UnitStatic], epoch: u32, answer: Option<&str>, tail: &str| {
        let step = step_texts(st, statics, epoch, &id, answer, "Speed Debuff: a picks");
        let (tray, _) = tray_texts(st, statics, epoch, &id, answer, "Speed Debuff: a picks");
        assert_eq!(step.len(), 1, "step lines: {step:?}");
        assert_eq!(tray, step, "tray and step carry the same words");
        assert!(step[0].ends_with(tail), "`{}` must end `{tail}`", step[0]);
    };
    check(&lone, &lone_statics, ASKED, Some("bh"), " for its next move (picked by the owner)");
    check(&lone, &lone_statics, ASKED, Some("auto"), " (automatic)");
    check(&lone, &lone_statics, ASKED, None, " for its next move");
    for answer in ["bh", "auto"] {
        check(&lone, &lone_statics, BEFORE, Some(answer), " (single model or joined hero)");
    }

    let (joined, joined_statics) = joined_speed_debuff_line();
    check(&joined, &joined_statics, ASKED, Some("b"), " (single model or joined hero) (picked by the owner)");
    check(&joined, &joined_statics, ASKED, Some("auto"), " (single model or joined hero) (automatic)");
    check(&joined, &joined_statics, ASKED, None, " (single model or joined hero)");
    for answer in ["b", "auto"] {
        check(&joined, &joined_statics, BEFORE, Some(answer), " (single model or joined hero)");
    }
}
