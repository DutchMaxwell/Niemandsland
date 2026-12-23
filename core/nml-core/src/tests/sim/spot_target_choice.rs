//! The owner's Precision Spotter target (OD-2: a player's own pick is asked of the player through the core). The book: "Once per
//! activation, pick one enemy unit within 30" and in line of sight of this model and roll one die, on a 4+ place a marker on it."
//! The step path takes the pick as `spot_target:<bearer>` (an enemy key among the core's options); no answer spots the nearest, the
//! AI's rule, so a game without the answer replays as before.

use super::*;
use crate::activation::{step_activation, ActStep, Input};

/// buff_line's "a" carries the Spotter (30", 4+); "b" stands at 12" and "bh", standalone here, at 20": two options, "b" nearest.
fn spot_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_removed_marker".into(),
        markers: 1,
        place_roll: 4,
        range_in: 30.0,
        target: "enemy".into(),
        ..ub("Precision Spotter")
    }];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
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

/// "a" holds and ends its activation (no shot); every roll answered with sixes, `answer` appended as the spot pick.
fn run(answer: Option<&str>) -> ActStep {
    let (st, statics) = spot_line();
    run_on(st, statics, answer)
}

fn run_on(st: State, statics: Vec<UnitStatic>, answer: Option<&str>) -> ActStep {
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: "spot_target:a".into(), option: o.into() }));
    for _ in 0..40 {
        match step_activation(&statics, &st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 40 steps")
}

/// RED before: the kind did not exist (any `spot_target:` input was refused as an unknown choice kind) and the Spotter always
/// marked the nearest. Asked, the core lists both enemies for "a"'s side; the answer "bh" marks the farther one; no answer marks the
/// nearest ("b"), as before; an own unit is no option and is refused with the reason.
#[test]
fn the_owner_picks_the_spotter_target() {
    let ActStep::NeedChoice { id, options, owner, .. } = run(Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("spot_target:a", vec!["b".to_string(), "bh".into()], "a"));
    let ActStep::Done { state, .. } = run(Some("bh")) else { panic!("the pick") };
    assert_eq!((state.spot_markers[2], state.spot_markers[3]), (0, 2), "both sixes mark the picked unit");
    let ActStep::Done { state, .. } = run(None) else { panic!("no pick") };
    assert_eq!((state.spot_markers[2], state.spot_markers[3]), (2, 0), "no pick: the nearest, as before");
    let ActStep::Refused { index, reason } = run(Some("ah")) else { panic!("an own unit is no option") };
    assert_eq!((index, reason.as_str()), (2, "Precision Spotter: a cannot spot ah - not an enemy within 30\" in line of sight"));
}

/// The door's own gate (`NmlCore.spot_round_open`, `sim::spot_round_open`) answers exactly what the
/// `spot_targets` filter decides on the fixture: open until the stamp names the round, closed after it. RED
/// before: the door did not exist and the table compared the two numbers itself.
#[test]
fn the_spot_round_door_matches_the_query_gate() {
    let (mut st, statics) = spot_line();
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let offered = !crate::sim::spot_targets(&statics, &st, 0, seams, None).is_empty();
    assert_eq!(crate::sim::spot_round_open(st.spot_round[0], st.round), offered, "an unspotted bearer: the door is open and the query lists");
    st.spot_round[0] = st.round;
    let offered = !crate::sim::spot_targets(&statics, &st, 0, seams, None).is_empty();
    assert_eq!(crate::sim::spot_round_open(st.spot_round[0], st.round), offered, "spotted this round: the door is closed and the query is empty");
}

/// The door's query lists the same options per bearer, and none once the bearer has spotted this round.
#[test]
fn the_spot_targets_query_lists_the_options_until_the_spot_rolled() {
    let (mut st, statics) = spot_line();
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    assert_eq!(crate::sim::spot_targets(&statics, &st, 0, seams, None), vec![(0, vec![2, 3])]);
    assert_eq!(crate::sim::spot_targets(&statics, &st, 2, seams, None), vec![], "b carries no Spotter");
    st.spot_round[0] = st.round;
    assert_eq!(crate::sim::spot_targets(&statics, &st, 0, seams, None), vec![], "spotted this round");
}

/// The shoot-target door's replay (`volley_shots`) of a Spotter that has not spotted yet: under 3.6 its 4+ comes before the volley
/// and has no faces there, yet it cannot change which weapon fires, so the record stays exact. RED before: every shot was inexact
/// and the door refused a picked (or never spotting) human Spotter's shot ("the rules core could not check this target").
#[test]
fn the_spotters_unrolled_dice_keep_the_shoot_check_exact() {
    let (st, statics) = spot_line();
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let (step, shots) = crate::activation::volley_shots(&statics, &st, "a", &board, seams, &t, false);
    assert!(matches!(step, ActStep::NeedRoll { .. }), "the spot asks its faces first: {step:?}");
    assert!(!shots.is_empty() && shots.iter().all(|s| s.exact && s.attacks > 0), "{shots:?}");
}

/// The Piercing Spotter's twin (army book: "Once per activation, pick one enemy unit within 30" and in line of sight of this model
/// and roll one die, on a 4+ place a marker on it"): its 4+ also comes before the volley (the pre-attack Piercing Tag slot), and its
/// marker only moves AP, never which weapon fires, so the record stays exact. RED with the die back on `tray.roll`: every shot
/// inexact, and the door refused a human bearer's shot ("the rules core could not check this target").
#[test]
fn the_piercing_spotters_unrolled_die_keeps_the_shoot_check_exact() {
    let (st, mut statics) = spot_line();
    statics[0].utility_buffs.clear();
    // `needs_los: false`: the line carries no sight data (the Precision entry above has no sight gate either).
    statics[0].piercing_tags = vec![PiercingTagEntry { name: "Piercing Spotter".into(), markers: 1, range_in: 30.0, needs_los: false, place_roll: 4 }];
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let (step, shots) = crate::activation::volley_shots(&statics, &st, "a", &board, seams, &t, false);
    assert!(matches!(step, ActStep::NeedRoll { .. }), "the spot asks its face first: {step:?}");
    assert!(!shots.is_empty() && shots.iter().all(|s| s.exact && s.attacks > 0), "{shots:?}");
}

#[test]
fn book_199_treasure_hunters_spot_the_chosen_enemy() {
    let (mut st, mut statics) = spot_line();
    st.positions[1][0] = [0.0, 0.0, 5.0 * IN2M];
    let p = boost_carrier("aofs", "treasure_hunters", &["Precision Spotter"]);
    let unit = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, 199);
    statics[0].utility_buffs = unit.utility_buffs;
    let ActStep::Done { state, .. } = run_on(st, statics, Some("b")) else { panic!("spot pick") };
    assert_eq!(state.spot_markers[2], 2, "both sixes mark the chosen enemy");
}
