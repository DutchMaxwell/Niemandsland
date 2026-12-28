//! D-PAR3 14b: `Input::Paid { dangerous, beats }` - what the table resolved before it captured the core's board (its Dangerous
//! test, its casts and pre-attack beats) does not run again on the step path; the first die asked is the next section's.

use super::*;
use crate::activation::{step_activation, ActStep, Input};

fn paid(dangerous: bool, beats: bool) -> Input {
    Input::Paid { start: false, dangerous, beats, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }
}

/// (count, target, owner) of the first die the step path asks for.
fn first_roll(a: ActStep) -> Option<(i64, i64, String)> {
    match a {
        ActStep::NeedRoll { count, target, owner, .. } => Some((count, target, owner)),
        _ => None,
    }
}

/// `buff_line`'s "a" holds on `dangerous_bar_board`'s Dangerous cells and shoots "b". Unpaid, the first die is the standing test
/// (2 dice at 6+, F-DANG-HOLD) and the volley's comes after it; with `paid { dangerous }` the volley's die is asked first.
#[test]
fn paid_dangerous_skips_the_test() {
    let (mut st, statics) = buff_line();
    st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [4.02 * IN2M, 0.0, 0.0]];
    let board = dangerous_bar_board();
    let seams = Seams { rules_epoch: 95, ..Seams::default() };
    let hold = Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let ask = |t: &[Input]| first_roll(step_activation(&statics, &st, "a", &board, seams, t, true));
    assert_eq!(ask(&[Input::Begin, hold.clone()]), Some((2, DANGEROUS_TARGET, "a".to_string())), "unpaid: the test first");
    let volley = ask(&[Input::Begin, hold.clone(), Input::Faces(vec![6, 6])]).expect("the volley's die after the test");
    assert_eq!(ask(&[Input::Begin, paid(true, false), hold]), Some(volley), "paid: the volley's die first");
}

/// A Storm bearer holds: unpaid, the burst asks for its dice; with `paid { beats }` nothing is asked (no beat, no volley).
#[test]
fn paid_beats_skip_the_storm() {
    let (st, statics) = storm_line("Storm of Change", "wormhole_daemons_of_change", 95);
    let board = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: 95, ..Seams::default() };
    let hold = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let step = |t: &[Input]| step_activation(&statics, &st, "a", &board, seams, t, true);
    assert!(first_roll(step(&[Input::Begin, hold.clone()])).is_some(), "unpaid: the burst rolls");
    assert!(matches!(step(&[Input::Begin, paid(false, true), hold]), ActStep::Done { .. }), "paid: no die");
}

/// The Surprise Attack burst has its own flag (`Input::Paid { surprise }`). "a" carries a 6-dice burst and holds at "b". With the burst
/// paid (what the seams make of an old transcript's `paid {start}`) the first die is the volley's, as before; unpaid, the core fires
/// the burst first, at the activation start. A burst that destroys the volley's own target ends in no volley: Done, no further die,
/// one burst line, the latch burnt, the casualties on a step landing. RED: the burst under the start's flag -> the second leg asks
/// the volley's die first.
#[test]
fn an_unpaid_burst_fires_first_and_a_destroyed_target_gets_no_volley() {
    let (st, mut statics) = buff_line();
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 6, range_in: 60.0, trigger: 2, ap: 1, needs_los: false });
    let board = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let hold = Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let paid = |surprise: bool| Input::Paid { start: true, dangerous: false, beats: false, surprise, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let step = |t: &[Input]| step_activation(&statics, &st, "a", &board, seams, t, true);
    assert_eq!(first_roll(step(&[Input::Begin, paid(true), hold.clone()])), Some((1, 4, "a".to_string())), "paid: the volley first");
    assert_eq!(first_roll(step(&[Input::Begin, paid(false), hold.clone()])), Some((6, 2, "a".to_string())), "unpaid: the burst first");
    let ActStep::Done { state, lines, landings, .. } = step(&[Input::Begin, paid(false), hold, Input::Faces(vec![6; 6]), Input::Faces(vec![1; 6])])
    else { panic!("the burst took the target: no volley die") };
    assert_eq!((state.alive[2], state.surprise_attack_used[0]), (0, true));
    let dead: Vec<usize> = landings.iter().filter(|l| l.unit == 2).flat_map(|l| &l.models).filter(|m| m.dead).map(|m| m.slot).collect();
    assert_eq!(dead, [0, 1, 2], "the burst's casualties ride a step landing (the door lands wounds from landings only)");
    assert!(lines.iter().any(|l| l.text == "b destroyed"), "{lines:?}");
    let burst: Vec<&str> = lines.iter().filter(|l| l.rule == "surprise_attack").map(|l| l.text.as_str()).collect();
    assert_eq!(burst, ["Surprise Attack: a strikes unawares — 6 of 6 dice hit (AP(1))"]);
}

/// one-core-cast DOOR (Q2): below `EPOCH_199_MARK_GRANTS`, Surprise Attack built the defender with plain `ctx_of` and
/// read no spell record on either side. From `EPOCH_199_MARK_GRANTS` on, the target's live Defense rules apply to
/// Surprise Attack saves (the bearer's own spell records still do not alter the fixed 2+ / AP(1) burst).
#[test]
fn door_q2_no_activation_start_rule_reads_a_spell_record_of_the_same_activation() {
    let rec = |name: &str| crate::mods::LiveMod {
        hit_mod: -1, casting_mod: -1, morale_mod: -1, ap_mod: 1, def_mod: -1, defense_mod: -1, move_mod: 1, range_in: 6,
        grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from(name),
    };
    let (st, mut statics) = buff_line();
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 6, range_in: 60.0, trigger: 2, ap: 1, needs_los: false });
    let board = crate::terrain::Terrain::default();
    let hold = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let burst = |epoch: u32, st: &State| {
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        let t = [Input::Begin, Input::Paid { start: true, dangerous: false, beats: false, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() }, hold.clone()];
        let mut t = t.to_vec();
        let mut asked = Vec::new();
        for faces in [vec![6, 6, 3, 2, 6, 1], vec![2, 5, 1, 6], vec![3; 6], vec![4; 6]] {
            match step_activation(&statics, st, "a", &board, seams, &t, true) {
                ActStep::NeedRoll { kind, count, target, owner_key, .. } => {
                    asked.push(format!("{kind}|{count}x{target}+|{owner_key}"));
                    let n = count as usize;
                    t.push(Input::Faces(faces.into_iter().cycle().take(n).collect()));
                }
                ActStep::Done { state, .. } => return (asked, state.alive.clone(), state.wounds.clone()),
                other => panic!("{other:?}"),
            }
        }
        match step_activation(&statics, st, "a", &board, seams, &t, true) {
            ActStep::Done { state, .. } => (asked, state.alive.clone(), state.wounds.clone()),
            other => panic!("{other:?}"),
        }
    };
    let old = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    let plain_old = burst(old, &st);
    assert!(plain_old.0.first().is_some_and(|r| r.starts_with("surprise|6x")), "the burst opens the activation: {plain_old:?}");
    let mut hexed = st.clone();
    hexed.buffs[0] = vec![rec("Focus")];
    hexed.buffs[2] = vec![rec("Hex")];
    assert_eq!(burst(old, &hexed), plain_old, "below 199 a spell record does not change the activation start");

    let new = crate::acts::EPOCH_199_MARK_GRANTS;
    let plain_new = burst(new, &st);
    let mut bearer_only = st.clone();
    bearer_only.buffs[0] = vec![rec("Focus")];
    assert_eq!(burst(new, &bearer_only), plain_new, "at 199 the bearer's spell record does not alter Surprise Attack");
    assert_eq!(burst(new, &hexed).0, ["surprise|6x2+|a", "defense|5x6+|b"], "at 199 the target's Defense record applies to Surprise Attack saves");
}
