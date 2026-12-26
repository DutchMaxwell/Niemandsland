//! Marker tokens lie on a unit. Its joined Hero is the unit once the other models are gone (GF and AoF Core Rules v3.6.1 p. 2,
//! Hero), so the tokens placed before go on counting: Precision and Piercing Spotter, Precision and Piercing Tag, Piercing Target
//! (army books v3.6.1).
use super::hero_alone::{alone_and_slow, bare_board};
use crate::sim::hero_alone;
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

#[derive(Clone, Copy, Debug, PartialEq)]
enum By { Volley, Charge, StrikeBack }
const ALL: [By; 3] = [By::Volley, By::Charge, By::StrikeBack]; // the last: the Hero charges, "b" strikes back at it

/// "a", of which only its Hero "ah" is left, beside "b".
fn table(epoch: u32, set: impl Fn(&mut State)) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = alone_and_slow();
    (st.command_epoch, st.round, st.wounds[1]) = (epoch, 1, vec![40]);
    (statics[1].wounds_max, statics[1].ctx.tough) = (vec![40], 40);
    (statics[1].melee, statics[2].melee, statics[2].shoot) = (vec![gun("Sword", 1, 0)], vec![gun("Claw", 2, 0)], vec![gun("Rifle", 2, 24)]);
    for s in &mut statics { (s.ctx.rules_epoch, s.ctx.v36_rules) = (epoch, true); }
    st.positions[1] = vec![[0.0; 3]];
    st.positions[2] = (0..3).map(|i| [(2.0 + 2.0 * f64::from(i)) * IN2M, 0.0, 0.0]).collect();
    st.bands[2] = st.bands[1];
    set(&mut st);
    (st, statics)
}

/// "b" attacks "a". `answer`: the owner's answer to one question.
fn attack(by: By, epoch: u32, answer: Option<(&str, &str)>, set: impl Fn(&mut State)) -> ActStep {
    let (st, statics) = table(epoch, set);
    attack_on(by, epoch, answer, &st, &statics)
}

fn attack_on(by: By, epoch: u32, answer: Option<(&str, &str)>, st: &State, statics: &[UnitStatic]) -> ActStep {
    let (unit, shoot, charge) = match by {
        By::Volley => ("b", Some("a".to_string()), None),
        By::Charge => ("b", None, Some("a".to_string())),
        By::StrikeBack => ("a", None, Some("b".to_string())),
    };
    let kind = if by == By::Volley { HOLD } else { CHARGE };
    let mut t = vec![Input::Begin, Input::Intent { kind, shoot, split: None, charge, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|(id, o)| Input::Choice { id: id.into(), option: o.into() }));
    all_sixes(unit, epoch, t, st, statics)
}

fn all_sixes(unit: &str, epoch: u32, mut t: Vec<Input>, st: &State, statics: &[UnitStatic]) -> ActStep {
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, hero_counts_in_size: true, ..Seams::default() };
    for _ in 0..60 {
        match step_activation(statics, st, unit, &bare_board(), seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 60 steps")
}

/// The question of "b" for the tokens of `kind` on `target` (built without a format: the table's list of questions reads those).
fn question(target: &str, kind: &str) -> String {
    ["spot_markers:b:", target, kind].concat()
}

/// The pools of the unit and of its Hero afterwards, and what was said about tokens.
fn done(step: ActStep) -> ([[i64; 4]; 2], Vec<String>) {
    let ActStep::Done { state: s, lines, .. } = step else { panic!("{step:?}") };
    let pools = [0, 1].map(|u| [s.spot_markers[u], s.tag_markers[u], s.piercing_spot_markers[u], s.piercing_tag_markers[u]]);
    let words = ["Precision Spotter", "Precision Tag", "Piercing Spotter", "Piercing Tag", "Piercing Target"];
    (pools, lines.into_iter().map(|l| l.text).filter(|l| words.iter().any(|w| l.starts_with(w))).collect())
}

type Set = fn(&mut State, usize, i64);
const POOLS: [(usize, &str, &str, Set); 4] = [
    (0, "Precision Spotter", "", |s, u, n| s.spot_markers[u] = n),
    (1, "Precision Tag", ":tag", |s, u, n| s.tag_markers[u] = n),
    (2, "Piercing Spotter", ":ap", |s, u, n| s.piercing_spot_markers[u] = n),
    (3, "Piercing Tag", ":tag:ap", |s, u, n| s.piercing_tag_markers[u] = n),
];

/// RED: a token on the unit counts for nothing. It counts as one on its Hero does.
#[test]
fn a_token_on_the_unit_counts_for_the_hero_that_is_left() {
    for by in ALL {
        for (k, rule, _, set) in POOLS {
            let (pools, lines) = done(attack(by, NEW, None, |s| set(s, 0, 2)));
            let (on_hero, same) = done(attack(by, NEW, None, |s| set(s, 1, 2)));
            assert_eq!(lines.len(), 1, "{by:?}, {rule}: {lines:?}");
            assert_eq!((lines, pools), (same, on_hero), "{by:?}, {rule}: what is left lies on the Hero");
            assert_eq!(pools[1][k], i64::from(rule.ends_with("Tag")), "{by:?}, {rule}");
        }
    }
}

/// Tokens on both: every Spotter's token counts once, a Tag gives up one for the whole attack.
#[test]
fn tokens_on_the_unit_and_on_its_hero_count_together_once() {
    for by in ALL {
        for (k, rule, _, set) in POOLS {
            let (pools, lines) = done(attack(by, NEW, None, |s| { set(s, 0, 1); set(s, 1, 1); }));
            let left = pools[0][k] + pools[1][k];
            assert_eq!((left, lines.len()), (i64::from(rule.ends_with("Tag")), 1), "{by:?}, {rule}: {lines:?}");
            let said = if rule.ends_with("Tag") { "one token spent" } else { "2 markers removed" };
            assert!(lines[0].contains(said), "{by:?}: {lines:?}");
        }
    }
}

/// The attacker's owner is asked once, for the tokens of both, and what stays, stays.
#[test]
fn the_owner_is_asked_once_for_the_tokens_of_both() {
    for by in ALL {
        for (k, rule, kind, set) in POOLS {
            let id = question("ah", kind);
            let both = |s: &mut State| { set(s, 0, 1); set(s, 1, 1); };
            let ActStep::NeedChoice { options, .. } = attack(by, NEW, Some((&id, "")), both) else { panic!("{by:?}, {rule}: no question") };
            assert_eq!(options.len(), if rule.ends_with("Tag") { 2 } else { 3 }, "{by:?}, {rule}: {options:?}");
            let (pools, lines) = done(attack(by, NEW, Some((&id, "0")), both));
            assert_eq!(pools[0][k] + pools[1][k], 2, "{by:?}, {rule}: {lines:?}");
            assert!(lines[0].contains("no marker removed (2 stay)"), "{by:?}, {rule}: {lines:?}");
        }
    }
}

/// Piercing Target stands: it helps every attack and stays where it lies.
#[test]
fn a_standing_target_on_the_unit_stands_for_the_hero() {
    for by in ALL {
        let (pools, lines) = done(attack(by, NEW, None, |s| (s.piercing_tag_markers[0], s.piercing_tag_persistent[0]) = (1, true)));
        assert_eq!((pools[0][3], pools[1][3], lines.len()), (1, 0, 1), "{by:?}: {lines:?}");
        assert!(lines[0].starts_with("Piercing Target: +1"), "{by:?}: {lines:?}");
    }
}

/// While one of its own models stands the unit's tokens count once, and an older record keeps them on the dead unit.
#[test]
fn a_standing_unit_and_an_older_record_are_as_before() {
    let stands = |s: &mut State| {
        (s.alive[0], s.wounds[0], s.positions[0]) = (1, vec![1], vec![[0.0, 0.0, 2.2 * IN2M]]);
        Rc::make_mut(&mut s.radii)[0] = vec![IN2M];
    };
    for (_, rule, _, set) in POOLS {
        let (pools, lines) = done(attack(By::Volley, NEW, None, |s| { stands(s); set(s, 0, 2); }));
        assert_eq!((lines.len(), pools[1]), (1, [0; 4]), "{rule}: {lines:?}");
        for by in [By::Volley, By::Charge] {
            let (pools, lines) = done(attack(by, OLD, None, |s| set(s, 0, 2)));
            assert_eq!((lines.len(), pools[0].iter().sum::<i64>()), (0, 2), "{by:?}, {rule}: {lines:?}");
        }
    }
}

/// A standing target on one of the two and a Tag's token on the other: both help, the token is removed, the target stands.
#[test]
fn a_standing_target_and_a_tag_token_stay_two_things() {
    for by in ALL {
        for (stands, tag) in [(0, 1), (1, 0)] {
            let set = |s: &mut State| (s.piercing_tag_markers[0], s.piercing_tag_markers[1], s.piercing_tag_persistent[stands]) = (1, 1, true);
            let (pools, lines) = done(attack(by, NEW, None, set));
            assert_eq!((pools[stands][3], pools[tag][3], lines.len()), (1, 0, 2), "{by:?}, stands on {stands}: {lines:?}");
            assert!(matches!(attack(by, NEW, Some(("spot_markers:b:ah:tag:ap", "")), set), ActStep::NeedChoice { .. }), "{by:?}: the token is asked for");
        }
    }
}

/// Reanimation stands a model of "a" up again beside its Hero, at the start of its activation. A new round follows.
fn comes_back(mut st: State, statics: &[UnitStatic]) -> State {
    st.activated = vec![false; 4];
    let start = all_sixes("a", NEW, vec![Input::Begin, Input::Start], &st, statics);
    let ActStep::Done { mut state, lines, .. } = start else { panic!("no return: {start:?}") };
    assert!(state.alive[0] > 0 && state.alive[1] > 0, "a model of the unit is back: {lines:?}");
    state.round += 1;
    state.activated = vec![false; 4];
    state
}

/// The unit had one more model, and both have Reanimation.
fn both_reanimate(st: &mut State, statics: &mut [UnitStatic]) {
    let mut list = st.profiles.list.clone();
    list[0].wounds_max = vec![1];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    for s in &mut statics[..2] { s.reanimation = Some(crate::unit::ReanimationSpec { target: 1 }); }
}

/// One of the two tokens goes with an attack at the lone Hero. RED: when the unit is back, the other one counts for nothing.
#[test]
fn a_unit_that_comes_back_has_the_tokens_its_hero_kept() {
    for by in ALL {
        for (k, rule, kind, set) in POOLS {
            let (mut st, mut statics) = table(NEW, |s| set(s, 0, 2));
            both_reanimate(&mut st, &mut statics);
            let spent = attack_on(By::Volley, NEW, Some((&question("ah", kind), "1")), &st, &statics);
            let ActStep::Done { state, .. } = spent else { panic!("{rule}: {spent:?}") };
            let back = comes_back(state, &statics);
            let id = question("a", kind);
            let asked = attack_on(by, NEW, Some((&id, "")), &back, &statics);
            assert!(matches!(asked, ActStep::NeedChoice { .. }), "{by:?}, {rule}: no question for the token on the Hero");
            let (pools, lines) = done(attack_on(by, NEW, None, &back, &statics));
            assert_eq!((pools, lines.len()), ([[0; 4]; 2], 1), "{by:?}, {rule}: {lines:?}");
            let (pools, lines) = done(attack_on(by, NEW, Some((&id, "0")), &back, &statics));
            assert_eq!((pools[0][k], pools[1]), (1, [0; 4]), "{by:?}, {rule}: a kept one lies on the unit: {lines:?}");
        }
    }
}

/// A Piercing Target set on the lone Hero stands for the unit that is back, and a Tag's token on the unit stays a thing of its own.
#[test]
fn a_standing_target_on_the_hero_stands_for_the_unit_that_is_back() {
    let (mut st, mut statics) = table(NEW, |s| (s.piercing_tag_markers[1], s.piercing_tag_persistent[1]) = (1, true));
    both_reanimate(&mut st, &mut statics);
    let back = comes_back(st, &statics);
    for by in ALL {
        for tag in [0, 1] {
            let mut st = back.clone();
            st.piercing_tag_markers[0] = tag;
            let (pools, lines) = done(attack_on(by, NEW, None, &st, &statics));
            assert_eq!((pools[0][3], pools[1][3], lines.len()), (0, 1, 1 + tag as usize), "{by:?}: {lines:?}");
            assert!(lines.iter().any(|l| l.starts_with("Piercing Target: +1")), "{by:?}: {lines:?}");
        }
    }
}

/// A Fatigued attacker has no use for the tokens that help it to hit: those on the unit stay too, and the line says why.
#[test]
fn a_fatigued_attacker_keeps_the_units_tokens_too() {
    for (k, rule, _, set) in &POOLS[..2] {
        let ActStep::Done { state, lines, .. } = attack(By::Charge, NEW, None, |s| { s.fatigued[2] = true; set(s, 0, 1); }) else { panic!("{rule}") };
        let pool = [&state.spot_markers, &state.tag_markers][*k];
        assert_eq!(pool[0] + pool[1], 1, "{rule}");
        let said = lines.iter().filter(|l| l.text == "Precision tokens stay: b is Fatigued and hits on an unmodified 6 only").count();
        assert_eq!(said, 1, "{rule}: {lines:?}");
    }
}

/// A joined Hero that is the target beside living models of its unit takes nothing over; the unit has what lies on its Hero, but
/// not in an older record.
#[test]
fn a_hero_beside_its_unit_takes_no_tokens() {
    let (mut st, _) = alone_and_slow();
    st.spot_markers[0] = 2;
    st.alive[0] = 1;
    assert_eq!((hero_alone::take_over_tokens(&mut st, 1, NEW), st.spot_markers[0], st.spot_markers[1]), (None, 2, 0));
    st.alive[0] = 0;
    assert_eq!((hero_alone::take_over_tokens(&mut st, 1, NEW), st.spot_markers[0], st.spot_markers[1]), (None, 0, 2));
    st.alive[0] = 1;
    assert_eq!((hero_alone::take_over_tokens(&mut st, 0, OLD), st.spot_markers[0], st.spot_markers[1]), (None, 0, 2));
    assert_eq!((hero_alone::take_over_tokens(&mut st, 0, NEW), st.spot_markers[0], st.spot_markers[1]), (None, 2, 0));
}
