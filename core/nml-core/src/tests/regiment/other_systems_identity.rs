//! Crossing a reserved Regiments gate must leave every other system's activation unchanged.
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::dice::Roll;
use crate::rules::Registries;
use std::collections::BTreeSet;

macro_rules! epochs {
    ($($name:ident),+ $(,)?) => { &[$((stringify!($name), crate::acts::$name)),+] };
}

const EPOCHS: &[(&str, u32)] = epochs![
    PENDING_EPOCH_AOFR_HERO_FRONT_ROW,
    PENDING_EPOCH_AOFR_BLOCK_MOVE,
    PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING,
    PENDING_EPOCH_AOFR_BLOCK_DEPLOY,
    PENDING_EPOCH_AOFR_AMBUSH_EDGE,
    PENDING_EPOCH_AOFR_CHARGE_ALIGN,
    PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE,
    PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK,
    PENDING_EPOCH_AOFR_FULL_ROWS,
    PENDING_EPOCH_AOFR_FLANK_MORALE,
    PENDING_EPOCH_AOFR_IMPACT_ROWS,
    PENDING_EPOCH_AOFR_BRACE_FRONT,
    PENDING_EPOCH_AOFR_PARRY_FRONT,
    PENDING_EPOCH_AOFR_POST_MELEE_PIVOT,
    PENDING_EPOCH_AOFR_SHAKEN_PIVOT,
    PENDING_EPOCH_AOFR_RIGID_SEPARATION,
    PENDING_EPOCH_AOFR_EDITION_361,
    PENDING_EPOCH_AOFR_SPELLS,
    PENDING_EPOCH_AOFR_ARTILLERY_MOST_MODELS,
    PENDING_EPOCH_AOFR_DEFENSE_ALIAS,
    PENDING_EPOCH_AOFR_INFILTRATE_EDGE,
    PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH,
    PENDING_EPOCH_AOFR_JOINED_AURA,
];
/// Regiments gates numbered beyond the reserved block.
const BEYOND: &[(&str, u32)] = epochs![PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE, PENDING_EPOCH_REGIMENT_STEP_WITHOUT_TURN];

#[test]
fn every_reserved_gate_is_exercised() {
    // Read names only from the actual pending and frozen inventory: acts.rs plus every
    // pending/*.rs file, with frozen EPOCH_<n>_* constants inside the 200-239 block.
    // Rust supplies the values, including aliases and non-contiguous additions.
    let mut texts = vec![include_str!("../../acts.rs").to_string()];
    let pending = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src/pending");
    if let Ok(entries) = std::fs::read_dir(pending) {
        for entry in entries.flatten() {
            if entry.path().extension().is_some_and(|ext| ext == "rs") {
                texts.push(std::fs::read_to_string(entry.path()).unwrap_or_default());
            }
        }
    }
    let mut declared = BTreeSet::new();
    for text in &texts {
        let words: Vec<_> = text.split(|c: char| c.is_whitespace() || c == ':')
            .filter(|w| !w.is_empty()).collect();
        for pair in words.windows(2) {
            if pair[0] != "const" {
                continue;
            }
            let name = pair[1];
            if name.starts_with("PENDING_EPOCH_AOFR_") {
                declared.insert(name.to_string());
            } else if let Some(rest) = name.strip_prefix("EPOCH_") {
                if let Some((num, _)) = rest.split_once('_') {
                    if num.parse::<u32>().is_ok_and(|n| (200..=239).contains(&n)) {
                        declared.insert(name.to_string());
                    }
                }
            }
        }
    }
    let expected: BTreeSet<String> = EPOCHS.iter().map(|&(name, _)| name.to_string()).collect();
    assert_eq!(declared, expected);
}

fn board(system: &str, seed: i64) -> State {
    // Map the sim generator's x coordinate (0..40) into a legal 4..8 inch charge gap.
    let x = crate::sim::pair_dist_memo_tests::arr(seed as u64, 1)[0][0];
    let (mut st, _) = vr_charge_line(4.0 + x / 10.0);
    let list = ["a", "b"].map(|name| serde_json::from_value(serde_json::json!({
        "unit_id": name, "name": name, "game_system": system, "quality": 4, "defense": 4,
        "tough": 1, "model_count": 1, "wounds_max": [1], "weapons": [
            {"name": "Rifle", "range": 24, "attacks": 3, "count": 1},
            {"name": "Blade", "range": 0, "attacks": 3, "count": 1}
        ]
    })).unwrap()).to_vec();
    st.profiles = Rc::new(Profiles { list, index: st.roster.index.clone() });
    st
}

fn activate(
    statics: &[UnitStatic], st: &State, terrain: &Terrain, epoch: u32, kind: i64, seed: i64,
) -> (State, Vec<LogLine>, Vec<Roll>) {
    let seams = crate::plan::table_step_seams(Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    let mut inputs = vec![Input::Begin];
    if kind == ADVANCE {
        inputs.push(Input::Placed { pose: None, free: false, at: vec![[2.0 * IN2M, 0.0, 0.0]], trails: vec![] });
    }
    inputs.push(Input::Intent {
        kind, shoot: (kind != CHARGE).then(|| "b".into()), charge: (kind == CHARGE).then(|| "b".into()),
        split: None, no_step: false, no_defender_step: false, teleport: None,
    });

    // A seeded tray alone omits narration. Feed its faces through the table stepper to capture the full log.
    let (mut dice, mut rolls) = (Tray::seeded(seed), Vec::new());
    dice.set_zero_draws(true);
    loop {
        match step_activation(statics, st, "a", terrain, seams, &inputs, true) {
            ActStep::NeedRoll { faces, kind, count, target, owner, .. } => {
                let faces = dice.roll(faces);
                inputs.push(Input::Faces(faces.clone()));
                rolls.push(Roll { kind, count, target, owner, faces });
            }
            ActStep::Done { state, lines, .. } => return (state, lines, rolls),
            other => panic!("{} epoch {epoch} action {kind} seed {seed}: {other:?}", statics[0].system),
        }
    }
}

fn check(system: &str) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let terrain = small_board();
    for seed in [11, 37, 83] {
        let st = board(system, seed);
        for &(name, epoch) in EPOCHS.iter().chain(BEYOND) {
            let [before, after] = [epoch - 1, epoch].map(|e| {
                st.profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, e)).collect::<Vec<_>>()
            });
            for kind in [HOLD, ADVANCE, CHARGE] {
                let case = format!("{system} {name} ({epoch}) action {kind} seed {seed}");
                let (state, lines, rolls) = activate(&before, &st, &terrain, epoch - 1, kind, seed);
                let (next, log, dice) = activate(&after, &st, &terrain, epoch, kind, seed);
                assert!(!lines.is_empty() && !rolls.is_empty(), "empty log or dice: {case}");
                assert_eq!(state, next, "state: {case}");
                assert_eq!(lines, log, "log: {case}");
                assert_eq!(rolls, dice, "dice: {case}");
            }
        }
    }
}

#[test]
fn gf() { check("gf"); }
#[test]
fn gff() { check("gff"); }
#[test]
fn aof() { check("aof"); }
#[test]
fn aofs() { check("aofs"); }
