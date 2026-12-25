//! The owner's Precision Tag target (`tag_target:<bearer>`, one-core-beats 6.1).
//! The step path takes the pick as `tag_target:<bearer>` (an enemy key among the core's
//! options to stack X tokens, or at 3.6+ 2..=X comma-separated distinct enemy keys to spread
//! 1 token each); no answer keeps the automatic `tag_picks` rule so AI and recorded games
//! stay byte-identical.

use super::*;
use crate::activation::{step_activation, ActStep, Input};

/// buff_line's "a" carries Precision Tag(markers) (24"); "b" stands at 12" (Tough 3, automatic
/// toughest pick) and "bh", standalone here, at 20" (Tough 1, weaker pick).
fn tag_line(markers: i64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_removed_marker".into(),
        markers,
        place_roll: 0,
        uses_per_game: 1,
        range_in: 24.0,
        target: "enemy".into(),
        ..ub("Precision Tag")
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

fn run_on(st: &State, statics: &[UnitStatic], answer: Option<&str>) -> ActStep {
    run_at(crate::acts::CURRENT_RULES_EPOCH, st, statics, answer)
}

fn run_at(rules_epoch: u32, st: &State, statics: &[UnitStatic], answer: Option<&str>) -> ActStep {
    let seams = Seams { rules_epoch, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: "tag_target:a".into(), option: o.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 40 steps")
}

/// RED before: `tag_target:` is an unknown choice kind and Precision Tag always uses `tag_picks`.
#[test]
fn the_owner_picks_the_precision_tag_target() {
    let (st, statics) = tag_line(1);
    let ActStep::NeedChoice { id, options, owner, .. } = run_on(&st, &statics, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("tag_target:a", vec!["max:1".to_string(), "b".into(), "bh".into()], "a"));

    let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some("bh")) else { panic!("the pick") };
    assert_eq!((state.tag_markers[2], state.tag_markers[3]), (0, 1), "picked weaker unit bh gets the marker");
    assert_eq!(state.precision_used[0], vec!["Precision Tag".to_string()]);
    assert!(lines.iter().any(|l| l.text.contains("stacked on bh")), "{lines:?}");

    let ActStep::Done { state, .. } = run_on(&st, &statics, None) else { panic!("no pick") };
    assert_eq!((state.tag_markers[2], state.tag_markers[3]), (1, 0), "no pick: toughest enemy b, as before");

    let ActStep::Refused { index, reason } = run_on(&st, &statics, Some("ah")) else { panic!("an own unit is no option") };
    assert_eq!((index, reason.as_str()), (2, "Precision Tag: a cannot tag ah - not an enemy within 24\" in line of sight"));
}

/// Precision Tag(2): owner may stack both tokens on one picked unit or spread 1 token each across 2 picked units.
#[test]
fn the_owner_can_stack_or_spread_rated_precision_tag() {
    let (st, statics) = tag_line(2);
    let ActStep::NeedChoice { options, .. } = run_on(&st, &statics, Some("")) else { panic!("rated probe") };
    assert_eq!(options, vec!["max:2".to_string(), "b".into(), "bh".into()]);

    let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some("bh")) else { panic!("stack pick") };
    assert_eq!((state.tag_markers[2], state.tag_markers[3]), (0, 2), "stack both tokens on bh");
    assert!(lines.iter().any(|l| l.text.contains("2 tokens, stacked on bh")), "{lines:?}");

    let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some("b,bh")) else { panic!("spread pick") };
    assert_eq!((state.tag_markers[2], state.tag_markers[3]), (1, 1), "spread 1 token each");
    assert!(lines.iter().any(|l| l.text.contains("1 token each, spread over 2 units")), "{lines:?}");

    let ActStep::Refused { index, .. } = run_on(&st, &statics, Some("b,b")) else { panic!("duplicate rejected") };
    assert_eq!(index, 2);
}

/// Spent tag or no enemy in 24" range asks nothing and leaves `precision_used` untouched when out of range.
#[test]
fn spent_or_out_of_range_precision_tag_asks_nothing() {
    let (mut spent, statics) = tag_line(1);
    Rc::make_mut(&mut spent.precision_used)[0].push("Precision Tag".into());
    let ActStep::Done { state, .. } = run_on(&spent, &statics, Some("")) else { panic!("already spent does not ask") };
    assert_eq!((state.tag_markers[2], state.tag_markers[3]), (0, 0));

    let (mut far, statics) = tag_line(1);
    far.positions[2] = vec![[30.0 * IN2M, 0.0, 0.0]];
    far.positions[3] = vec![[35.0 * IN2M, 0.0, 0.0]];
    let ActStep::Done { state, .. } = run_on(&far, &statics, Some("")) else { panic!("no enemy in 24in does not ask") };
    assert!(state.precision_used[0].is_empty(), "not spent when no target is in reach");
}

/// buff_line's "a" carries Precision Target(markers) (18"); "b" at 12" (Tough 3) and "bh" at
/// 9" (Tough 1) are both in reach.
fn precision_target_line(markers: i64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        bonus: "per_placed_marker".into(),
        markers,
        place_roll: 0,
        uses_per_game: 1,
        range_in: 18.0,
        target: "enemy".into(),
        ..ub("Precision Target")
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

/// `split_line`'s tagger carries Piercing Tag(markers) (24"); its two enemies stand at 12" and 9".
fn piercing_tag_line(markers: i64) -> (State, Vec<UnitStatic>) {
    super::tag_line("Piercing Tag", markers, 24.0)
}

/// RED before: Precision Target auto-picks through `tag_picks` and never asks the owner.
#[test]
fn the_owner_picks_the_precision_target_units() {
    let (st, statics) = precision_target_line(2);
    // From 199 two targets and two picks are no choice: nothing is asked, both are tagged.
    let ActStep::Done { state, .. } = run_on(&st, &statics, Some("")) else { panic!("no question without a choice") };
    assert_eq!((state.buffs[2].len(), state.buffs[3].len()), (1, 1));
    // Below 199 the recorded question stays.
    let below = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    let ActStep::NeedChoice { id, options, owner, .. } = run_at(below, &st, &statics, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()),
        ("tag_target:a", vec!["max:2".to_string(), "b".into(), "bh".into()], "a"));

    let ActStep::Done { state, lines, .. } = run_at(below, &st, &statics, Some("bh")) else { panic!("single pick") };
    assert_eq!(state.buffs[2].len(), 0, "only the picked unit is tagged");
    assert_eq!(state.buffs[3].len(), 1, "bh carries one persistent record");
    assert_eq!(state.buffs[3][0].hit_mod, 1, "Target places one flat +1 token, never the rating as a stack");
    assert_eq!(state.precision_used[0], vec!["Precision Target".to_string()]);
    assert!(lines.iter().any(|l| l.text.contains("Precision Target: a places 1 token on each of bh")), "{lines:?}");

    let ActStep::Done { state, lines, .. } = run_at(below, &st, &statics, Some("b,bh")) else { panic!("two picks") };
    assert_eq!((state.buffs[2].len(), state.buffs[3].len()), (1, 1), "both picked units tagged");
    assert_eq!((state.buffs[2][0].hit_mod, state.buffs[3][0].hit_mod), (1, 1), "one flat +1 each");
    assert!(lines.iter().any(|l| l.text.contains("Precision Target: a places 1 token on each of b, bh")), "{lines:?}");

    let ActStep::Refused { index, reason } = run_at(below, &st, &statics, Some("ah")) else { panic!("own unit rejected") };
    assert_eq!((index, reason.as_str()),
        (2, "Precision Target: a cannot tag ah - not an enemy within 18\" in line of sight"));

    let (one, one_statics) = precision_target_line(1);
    let ActStep::Refused { index, reason } = run_on(&one, &one_statics, Some("b,bh")) else { panic!("over limit rejected") };
    assert_eq!(index, 2);
    assert_eq!(reason, "Precision Target: a can tag at most 1 enemy unit");
}

/// From 199 with fewer tokens than enemies the question stands, and the owner's enemy is tagged, not the automatic one.
#[test]
fn the_owner_tags_another_enemy_than_the_automatic_pick() {
    let epoch = crate::acts::EPOCH_199_MARK_GRANTS;
    let (st, statics) = precision_target_line(1);
    let tagged = |answer: Option<&str>| {
        let ActStep::Done { state, .. } = run_at(epoch, &st, &statics, answer) else { panic!("{answer:?}: the Hold ends") };
        (state.buffs[2].len(), state.buffs[3].len())
    };
    let ActStep::NeedChoice { options, .. } = run_at(epoch, &st, &statics, Some("")) else { panic!("the owner is asked") };
    assert_eq!(options, ["max:1", "b", "bh"]);
    assert_eq!(tagged(None), (1, 0), "automatic: b");
    assert_eq!(tagged(Some("bh")), (0, 1), "the owner's: bh");
}

/// No answer (AI, recorded game) keeps the automatic Precision Target path: one token each on the top X.
#[test]
fn no_answer_keeps_the_automatic_precision_target_pick() {
    let (st, statics) = precision_target_line(2);
    let ActStep::Done { state, .. } = run_on(&st, &statics, None) else { panic!("no choice offered: auto pick") };
    assert_eq!((state.buffs[2].len(), state.buffs[3].len()), (1, 1), "two enemies in reach, both tagged");
    assert_eq!((state.buffs[2][0].hit_mod, state.buffs[3][0].hit_mod), (1, 1), "one token each");
    assert_eq!(state.precision_used[0], vec!["Precision Target".to_string()]);
}

/// RED before: Piercing Target auto-picks through `tag_picks` and never asks the owner.
#[test]
fn the_owner_picks_the_piercing_target_units() {
    let (st, statics) = super::tag_line("Piercing Target", 1, 18.0);
    let ActStep::NeedChoice { id, options, owner, .. } = run_on(&st, &statics, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()), ("tag_target:a", vec!["max:1".to_string(), "b".into(), "bh".into()], "a"));
    for (pick, markers) in [("b", (1, 0)), ("bh", (0, 1))] {
        let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some(pick)) else { panic!("the pick") };
        assert_eq!((state.piercing_tag_markers[2], state.piercing_tag_markers[3]), markers, "{pick}");
        assert!(state.piercing_tag_used[0] && state.piercing_tag_persistent[if pick == "b" { 2 } else { 3 }], "{pick}");
        assert!(lines.iter().any(|l| l.text.contains(&format!("Piercing Target: tagger places 1 token on each of {pick} "))), "{lines:?}");
    }
    let ActStep::Refused { reason, .. } = run_on(&st, &statics, Some("b,bh")) else { panic!("over the limit") };
    assert_eq!(reason, "Piercing Target: tagger can tag at most 1 enemy unit");
}

/// Below 199 Piercing Target plays as recorded: no id is offered and nothing is asked.
#[test]
fn piercing_target_below_199_plays_as_recorded() {
    let below = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    let (st, statics) = super::tag_line("Piercing Target", 1, 18.0);
    assert!(matches!(run_at(below, &st, &statics, Some("")), ActStep::Done { .. }), "nothing is asked");
    let seams = Seams { rules_epoch: below, ..Seams::default() };
    assert!(crate::sim::open_pick_ids(&statics, &st, 0, seams).is_empty());
}

/// RED before: Piercing Tag auto-picks through `tag_picks` and never asks the owner.
#[test]
fn the_owner_picks_the_piercing_tag_stack_or_spread() {
    let (st, statics) = piercing_tag_line(2);
    let ActStep::NeedChoice { id, options, owner, .. } = run_on(&st, &statics, Some("")) else { panic!("the probe asks") };
    assert_eq!((id.as_str(), options, owner.as_str()),
        ("tag_target:a", vec!["max:2".to_string(), "b".into(), "bh".into()], "a"));

    let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some("bh")) else { panic!("stack pick") };
    assert_eq!((state.piercing_tag_markers[2], state.piercing_tag_markers[3]), (0, 2), "two tokens stacked on bh");
    assert!(state.piercing_tag_used[0], "the once-per-game latch closes on a valid pick");
    assert!(lines.iter().any(|l| l.text.contains("Piercing Tag: tagger places 2 tokens, stacked on bh")), "{lines:?}");

    let ActStep::Done { state, lines, .. } = run_on(&st, &statics, Some("b,bh")) else { panic!("spread pick") };
    assert_eq!((state.piercing_tag_markers[2], state.piercing_tag_markers[3]), (1, 1), "one token each");
    assert!(state.piercing_tag_used[0]);
    assert!(lines.iter().any(|l| l.text.contains("Piercing Tag: tagger places 1 token each, spread over 2 units")), "{lines:?}");

    let ActStep::Refused { index, reason } = run_on(&st, &statics, Some("z")) else { panic!("unknown key rejected") };
    assert_eq!((index, reason.as_str()),
        (2, "Piercing Tag: tagger cannot tag z - not an enemy within 24\" in line of sight"));

    let (one, statics) = piercing_tag_line(1);
    let ActStep::Refused { index, reason } = run_on(&one, &statics, Some("b,bh")) else { panic!("over limit rejected") };
    assert_eq!(index, 2);
    assert_eq!(reason, "Piercing Tag: tagger can tag at most 1 enemy unit");
}

/// No answer (AI, recorded game) keeps the automatic Piercing Tag pick: spread one token each.
#[test]
fn no_answer_keeps_the_automatic_piercing_tag_pick() {
    let (st, statics) = piercing_tag_line(2);
    let ActStep::Done { state, .. } = run_on(&st, &statics, None) else { panic!("no choice offered: auto pick") };
    assert_eq!((state.piercing_tag_markers[2], state.piercing_tag_markers[3]), (1, 1), "auto spread over the two enemies");
    assert!(state.piercing_tag_used[0]);
}

#[test]
fn book_199_city_runners_place_the_rated_tag_once() {
    let (mut st, mut statics) = tag_line(0);
    // Move the friendly model out of the firing line. The book requires sight.
    st.positions[1][0] = [0.0, 0.0, 5.0 * IN2M];
    statics[0] = firefight_books::carrier("city_runners", &["Precision Tag(2)"], &[], 199);
    let ActStep::Done { state, .. } = run_on(&st, &statics, Some("b")) else { panic!("tag activation {:?}", statics[0].utility_buffs) };
    assert_eq!(state.tag_markers[2], 2);
    assert_eq!(state.precision_used[0], ["Precision Tag"]);
}

/// The Piercing Target line ends with who chose, as the other pick lines do; where nothing was asked it adds nothing.
/// The card's Automatic sends `auto`, also on a loaded game below 199, where it is taken and not refused.
#[test]
fn the_piercing_target_line_says_who_chose() {
    let (st, statics) = super::tag_line("Piercing Target", 1, 18.0);
    let line = |answer: Option<&str>| {
        let ActStep::Done { lines, .. } = run_on(&st, &statics, answer) else { panic!("{answer:?} ends the step") };
        lines.into_iter().find(|l| l.text.starts_with("Piercing Target:")).expect("the line").text
    };
    assert!(line(Some("bh")).ends_with(" +1 AP (picked by the owner)"), "{}", line(Some("bh")));
    assert!(line(Some("auto")).ends_with(" +1 AP (automatic)"), "{}", line(Some("auto")));
    assert!(line(None).ends_with(" +1 AP"), "{}", line(None));
    let (st, statics) = precision_target_line(2);
    let below = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    assert!(matches!(run_at(below, &st, &statics, Some("auto")), ActStep::Done { .. }), "a recorded question takes Automatic");
}
