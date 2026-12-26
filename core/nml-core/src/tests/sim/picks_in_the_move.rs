//! The owner's picks that fall inside a step: the model Mend heals and the unit a Crossing rule hits.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::sim::{open_pick_ids, option_note, pick_card, tray_crossing_attack};

fn seams() -> Seams {
    Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, ..Seams::default() }
}

/// A step tray rolling `dice` sixes at a time, on which `id` was offered to its owner with `answer`.
fn offered(id: &str, answer: Option<&str>, dice: usize) -> Tray {
    let mut tray = Tray::supplied(vec![vec![6; dice]; 6]);
    tray.offer_free(id.into(), answer.map(str::to_string));
    tray
}

fn hints(tray: &Tray) -> Vec<String> {
    tray.feed().expect("a step tray").free_choices[0].hints.clone()
}

/// Wounds of the hero "ah" and of "t"'s first model after a Mend of the bearer "a".
fn mend(st: &State, statics: &[UnitStatic], tray: &mut Tray) -> (i64, i64, Vec<String>) {
    let mut next = st.clone();
    let mut shot = crate::dice::ShootResult::default();
    crate::sim::tray_mend(statics, &mut next, 0, seams(), tray, &mut shot);
    (next.wounds[1][0], next.wounds[2][0], shot.log)
}

#[test]
fn the_owner_picks_the_model_mend_heals() {
    // "ah" (2 of 4) is today's pick on the tie; "t"'s first model is at 1 of 3.
    let (st, statics) = mend_line();
    let mut tray = offered("tag_target:a:Mend", Some("t#0#1#3"), 1);
    let (hero, model, log) = mend(&st, &statics, &mut tray);
    assert_eq!((hints(&tray), hero, model), (vec!["max:1".to_string(), "ah#0#2#4".into(), "t#0#1#3".into()], 2, 3), "{log:?}");
    let line: String = tray.lines_upto(usize::MAX).into_iter().map(|l| l.text).collect::<Vec<_>>().join("\n");
    assert!(line.contains("patient t now 3/3") && line.ends_with("(picked by the owner)"), "{line}");
    let (hero, model, _) = mend(&st, &statics, &mut offered("tag_target:a:Mend", Some("auto"), 1));
    assert_eq!((hero, model), (4, 1), "a closed card takes today's pick");
    // Nothing offered (computer, recorded games): today's pick. One patient kind: no question.
    let mut tray = Tray::supplied(vec![vec![6]]);
    assert_eq!(mend(&st, &statics, &mut tray).0, 4);
    let mut alike = st.clone();
    alike.wounds[1] = vec![4];
    alike.wounds[2] = vec![1, 1];
    let mut tray = offered("tag_target:a:Mend", None, 1);
    let (_, model, _) = mend(&alike, &statics, &mut tray);
    assert_eq!((hints(&tray).len(), model), (0, 3), "two models alike are no choice");
}

/// From 199 the card offers only what a model with Mend reaches: "t"'s second model stands 2.9" from the Hero and 4.9" from
/// the bearer "a".
#[test]
fn the_card_offers_only_what_the_model_with_mend_reaches() {
    let (mut st, statics) = mend_line();
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.game_system = "gf".into());
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.positions[2] = vec![[2.0 * IN2M, 0.0, 0.0], [5.9 * IN2M, 0.0, 0.0]];
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
    st.wounds[2] = vec![1, 2];
    let mut tray = offered("tag_target:a:Mend", None, 1);
    mend(&st, &statics, &mut tray);
    assert_eq!(hints(&tray), ["max:1", "ah#0#2#4", "t#0#1#3"]);
}

#[test]
fn the_owner_picks_the_unit_a_crossing_attack_hits() {
    let (mut before, mut after, statics) = super::crossing_attack::crossing_multi_before_after();
    for st in [&mut before, &mut after] {
        st.positions[3] = vec![[9.0 * IN2M, 0.0, 0.0]];
        Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
        st.alive[3] = 1;
        st.wounds[3] = vec![1];
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None; 4]);
    }
    let crossed = |answer: Option<&str>| {
        let mut tray = offered("tag_target:a:Crossing Attack", answer, 6);
        let mut next = after.clone();
        let mut shot = crate::dice::ShootResult::default();
        tray_crossing_attack(&statics, &before, &mut next, 0, seams(), &mut tray, &mut shot);
        (hints(&tray), shot.log.join("\n"))
    };
    let (asked, said) = crossed(Some("b"));
    assert_eq!(asked, vec!["max:1".to_string(), "bh".into(), "b".into()], "nearest first");
    assert!(said.contains("crosses Target") && said.contains("picked by the owner"), "{said}");
    let (_, said) = crossed(Some("auto"));
    assert!(said.contains("crosses BH") && said.contains("automatic"), "{said}");
}

#[test]
fn the_owner_picks_the_unit_a_crossing_strike_hits() {
    let (mut st, mut statics) = super::strafing::strafe_line();
    st.roster = Rc::new(crate::state::Roster {
        keys: vec!["a".into(), "b".into(), "c".into()],
        index: ["a", "b", "c"].iter().enumerate().map(|(i, k)| (k.to_string(), i)).collect(),
        profile: vec![0, 1, 2],
    });
    let mut profiles = st.profiles.list.clone();
    profiles.push(profiles[1].clone());
    st.profiles = Rc::new(crate::state::Profiles { list: profiles, index: Default::default() });
    let mut second = statics[1].clone();
    second.name = "Second".into();
    statics.push(second);
    (st.player, st.alive) = (vec![0, 1, 1], vec![1, 1, 1]);
    st.attached = Rc::new(vec![vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 3]);
    Rc::make_mut(&mut st.radii).push(vec![IN2M]);
    st.wounds.push(vec![1]);
    let behind = st.positions[1][0][0] - 2.0 * IN2M;
    st.positions.push(vec![[behind, 0.0, 0.0]]);
    let mut next = st.clone();
    next.positions[0] = vec![[12.0 * IN2M, 0.0, 0.0]];
    let rule = crate::unit::strafing_rule_name(statics[0].strafe_shoot.iter());
    let mut tray = offered(&format!("tag_target:{}:{rule}", "a"), Some("c"), 4);
    let mut shot = crate::dice::ShootResult::default();
    let terrain = crate::terrain::Terrain::default();
    crate::sim::tray_strafing(&statics, &st, &mut next, 0, seams(), &mut tray, &mut shot, Cover::Board(&terrain));
    let said = shot.log.join("\n");
    assert_eq!(hints(&tray), vec!["max:1".to_string(), "b".into(), "c".into()], "nearest first: {said}");
    assert!(said.contains("passes over Second") && said.contains("picked by the owner"), "{said}");
}

#[test]
fn the_core_writes_the_cards_of_the_picks_in_the_move() {
    let (st, statics) = mend_line();
    assert_eq!(open_pick_ids(&statics, &st, 0, seams()), vec!["tag_target:a:Mend".to_string()]);
    let text = |rule: &str| pick_card(&statics, &st, &format!("tag_target:{}:{rule}", "a"), 1).expect("a card").text;
    assert_eq!(text("Mend"), "{unit}'s Mend: check 1 wounded friendly model to heal.");
    assert_eq!(option_note("ah#0#2#4").as_deref(), Some(" (2 of 4 wounds left)"));
    assert_eq!(option_note("b"), None, "a unit option has no note");
    for rule in ["Crossing Attack", "Crossing Strike", "Strafing"] {
        assert_eq!(text(rule), format!("{{unit}}'s {rule}: check 1 enemy unit it crossed."));
    }
}

#[test]
fn the_card_numbers_are_those_of_the_running_step() {
    let (st, statics) = mend_line();
    // Dangerous Terrain in the same step, before Mend: "t" loses its front model, the other takes a wound.
    let mut moved = st.clone();
    moved.positions[2].remove(0);
    moved.wounds[2] = vec![2];
    let mut tray = offered("tag_target:a:Mend", None, 1);
    mend(&moved, &statics, &mut tray);
    assert_eq!(hints(&tray), vec!["max:1".to_string(), "ah#0#2#4".into(), "t#0#2#3".into()]);
    let (hero, model, log) = mend(&moved, &statics, &mut offered("tag_target:a:Mend", Some("t#0#2#3"), 1));
    assert_eq!((hero, model), (2, 3), "the picked model heals: {log:?}");
}

#[test]
fn a_hero_alone_is_asked_under_its_own_name() {
    let (mut st, mut statics) = mend_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    statics[1].mend_active = true;
    (st.alive[0], st.positions[0], st.wounds[0]) = (0, vec![], vec![]);
    assert_eq!(open_pick_ids(&statics, &st, 0, seams()), vec!["tag_target:ah:Mend".to_string()]);
    let mut tray = offered("tag_target:ah:Mend", None, 1);
    mend(&st, &statics, &mut tray);
    assert!(!hints(&tray).is_empty(), "the Hero was not asked");
}

#[test]
fn a_hero_alone_is_offered_its_strafing_question() {
    let (mut st, mut statics) = mend_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    statics[1].strafe_shoot = super::strafing::strafe_line().1[0].strafe_shoot.clone();
    (st.alive[0], st.positions[0], st.wounds[0]) = (0, vec![], vec![]);
    let rule = crate::unit::strafing_rule_name(statics[1].strafe_shoot.iter());
    let ids = open_pick_ids(&statics, &st, 0, seams());
    assert!(ids.contains(&format!("tag_target:{}:{rule}", "ah")), "{ids:?}");
}
