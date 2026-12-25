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
/// and the check supplies it a neutral face, yet it cannot change which weapon fires, so the record stays exact. RED before:
/// every shot was inexact and the door refused a human Spotter's shot ("the rules core could not check this target").
#[test]
fn the_spotters_unrolled_dice_keep_the_shoot_check_exact() {
    let (st, statics) = spot_line();
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let t = [Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: true, no_defender_step: false, teleport: None }];
    let (step, shots) = crate::activation::volley_shots(&statics, &st, "a", &board, seams, &t, false);
    assert!(matches!(step, ActStep::Done { volley_fired: true, .. }), "the check fills the spot's face neutrally: {step:?}");
    assert!(!shots.is_empty() && shots.iter().all(|s| s.exact && s.attacks > 0), "{shots:?}");
}

/// The Piercing Spotter's twin (army book: "Once per activation, pick one enemy unit within 30" and in line of sight of this model
/// and roll one die, on a 4+ place a marker on it"): its 4+ also comes before the volley (the pre-attack Piercing Tag slot), and its
/// marker only moves AP, never which weapon fires, so the record stays exact. The check fills the unrolled face neutrally and keeps
/// the query exact.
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
    assert!(matches!(step, ActStep::Done { volley_fired: true, .. }), "the check fills the spot's face neutrally: {step:?}");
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

const PIERCE: &str = "Piercing Spotter";
const PRECISION: &str = "Precision Spotter";

fn card_line(rule: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = spot_line();
    st.positions[1][0] = [-3.0 * IN2M, 0.0, 0.0]; // Keep both enemies in sight.
    st.positions[3][0] = [0.0, 0.0, 20.0 * IN2M];
    let faction = if rule == PIERCE { "high_elf_fleets" } else { "dao_union" };
    let p = boost_carrier("gf", faction, &[rule]);
    let unit = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, 199);
    statics[0].utility_buffs = unit.utility_buffs;
    statics[0].piercing_tags = unit.piercing_tags;
    (st, statics)
}

fn card_id(rule: &str) -> String {
    let key = "a";
    format!("tag_target:{key}:{rule}")
}

fn card_step(st: &State, statics: &[UnitStatic], epoch: u32, rule: &str, answer: Option<&str>, button: Option<&str>, face: Option<u8>) -> ActStep {
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(button.map(|o| Input::Choice { id: "spot_target:a".into(), option: o.into() }));
    t.extend(answer.map(|o| Input::Choice { id: card_id(rule), option: o.into() }));
    t.extend(face.map(|f| Input::Faces(vec![f; if rule == PIERCE { 1 } else { 2 }])));
    step_activation(statics, st, "a", &crate::terrain::Terrain::default(), Seams { rules_epoch: epoch, ..Seams::default() }, &t, false)
}

fn owner_card(rule: &str) {
    let (st, statics) = card_line(rule);
    let play = |answer, face| card_step(&st, &statics, 199, rule, Some(answer), None, face);
    let ActStep::NeedChoice { id, options, owner, .. } = play("", None) else { panic!("{rule} must ask before rolling") };
    assert_eq!(id, card_id(rule));
    assert_eq!(owner, "a");
    assert_eq!(options.join(","), "max:1,b,bh");
    let seams = Seams { rules_epoch: 199, ..Seams::default() };
    assert!(open_pick_ids(&statics, &st, 0, seams).contains(&id));
    let card = pick_card(&statics, &st, &id, 1).unwrap();
    assert_eq!(card.title, rule);
    assert_eq!(card.text, format!("{{unit}}'s {rule}: check 1 enemy unit."));
    assert!(matches!(play("bh", None), ActStep::NeedRoll { owner_key, .. } if owner_key == "a"));
    assert!(matches!(play("ah", None), ActStep::Refused { .. }));
    for face in [3, 4] {
        let ActStep::Done { state, lines, .. } = play("bh", Some(face)) else { panic!("resolve {rule}") };
        let (markers, round, hits) = if rule == PIERCE {
            (&state.piercing_spot_markers, state.piercing_spot_round[0], 1)
        } else {
            (&state.spot_markers, state.spot_round[0], 2)
        };
        assert_eq!((markers[2], markers[3]), (0, if face == 4 { hits } else { 0 }));
        let marks = lines.iter().filter(|l| l.text.starts_with(rule)).map(|l| &l.text).collect::<Vec<_>>();
        let result = if face == 3 { "misses the mark on bh" } else if rule == PIERCE { "places 1 marker on bh" } else { "marks bh" };
        assert_eq!(marks.len(), if face == 3 { 1 } else { hits as usize }, "{marks:?}");
        assert!(marks.iter().all(|l| l.contains(result) && l.ends_with("(picked by the owner)")), "{marks:?}");
        assert_eq!(round, st.round);
        assert!(!open_pick_ids(&statics, &state, 0, seams).contains(&id));
    }
}

#[test]
fn piercing_spotter_owner_card_before_the_die() { owner_card(PIERCE); }

#[test]
fn precision_spotter_owner_card_before_the_dice() { owner_card(PRECISION); }

#[test]
fn the_precision_button_already_answers_the_card() {
    let (st, statics) = card_line(PRECISION);
    let step = card_step(&st, &statics, 199, PRECISION, Some(""), Some("bh"), Some(4));
    let ActStep::Done { state, lines, .. } = step
        else { panic!("no second prompt after Spot, got {step:?}") };
    assert_eq!((state.spot_markers[2], state.spot_markers[3]), (0, 2));
    assert_eq!(lines.iter().filter(|l| l.text.contains("marks bh") && l.text.ends_with("(picked by the owner)")).count(), 2);
}

/// The line of an older game does not say who picked the target.
#[test]
fn the_precision_line_names_no_owner_below_199() {
    let (st, statics) = card_line(PRECISION);
    let ActStep::Done { state, lines, .. } = card_step(&st, &statics, 198, PRECISION, None, Some("bh"), Some(4)) else { panic!("spot, then hold") };
    assert_eq!(state.spot_markers[3], 2);
    let marks: Vec<_> = lines.iter().filter(|l| l.text.contains("marks bh")).map(|l| l.text.as_str()).collect();
    assert!(!marks.is_empty() && marks.iter().all(|l| !l.contains("picked by the owner")), "{marks:?}");
}

#[test]
fn spotters_keep_their_own_defaults_and_skip_a_forced_pick() {
    for rule in [PIERCE, PRECISION] {
        let (mut st, mut statics) = card_line(rule);
        statics[3].ctx.tough = 10; // Piercing prefers this unit, Precision the nearer one.
        let id = card_id(rule);
        let seams = Seams { rules_epoch: 198, ..Seams::default() };
        assert!(!open_pick_ids(&statics, &st, 0, seams).contains(&id));
        for (epoch, answer) in [(198, Some("")), (199, None), (199, Some("auto"))] {
            let ActStep::Done { state, lines, .. } = card_step(&st, &statics, epoch, rule, answer, None, Some(4)) else { panic!("automatic") };
            if rule == PRECISION {
                assert_eq!((state.spot_markers[2], state.spot_markers[3]), (2, 0));
            } else {
                let markers = if epoch == 198 { state.piercing_tag_markers } else { state.piercing_spot_markers };
                assert_eq!((markers[2], markers[3]), (0, 1));
            }
            let marks = lines.iter().filter(|l| l.text.starts_with(rule)).collect::<Vec<_>>();
            assert_eq!(marks.len(), if rule == PIERCE { 1 } else { 2 });
            for line in marks {
                assert_eq!(line.text.ends_with("(automatic)"), answer == Some("auto"), "{}", line.text);
            }
        }
        st.dormant[3] = true;
        assert!(matches!(card_step(&st, &statics, 199, rule, Some(""), None, None), ActStep::NeedRoll { .. }));
        st.dormant[2] = true;
        assert!(matches!(card_step(&st, &statics, 199, rule, Some(""), None, None), ActStep::Done { .. }));
    }
}

#[test]
fn the_only_spotter_target_needs_no_choice_in_the_log() {
    for rule in [PIERCE, PRECISION] {
        let (mut st, statics) = card_line(rule);
        st.dormant[3] = true;
        for face in [1, 4] {
            let ActStep::Done { lines, .. } = card_step(&st, &statics, 199, rule, Some(""), None, Some(face)) else { panic!("forced") };
            let marks = lines.iter().filter(|l| l.text.starts_with(rule)).collect::<Vec<_>>();
            assert!(!marks.is_empty());
            for line in marks {
                assert!(!line.text.ends_with("(automatic)") && !line.text.ends_with("(picked by the owner)"), "{}", line.text);
            }
        }
    }
}
