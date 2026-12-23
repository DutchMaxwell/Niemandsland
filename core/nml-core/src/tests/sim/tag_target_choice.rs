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
    let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..Seams::default() };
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
