//! The activation start alone (`Input::Start`): the core resolves Reanimation on the fed faces and stops, so a door can resolve the
//! start before it captures the action's board. Surprise Attack and the start's latch clears stay with the action; the Shaken line
//! is the start branch's own (the action path stays silent on a Shaken carrier, as before). The owner's spend of the successes is
//! the start's one choice (`reanimation:<unit>`), asked only when it matters; `revive_spots` says where each casualty would stand.

use super::*;
use crate::activation::{restored_of, step_activation, ActStep, Healed, Input};
use crate::logline::Category;

const EPOCH: u32 = crate::acts::CURRENT_RULES_EPOCH;
const LINE_SHAKEN: &str = "Reanimation: Rean does not reanimate — Shaken (activation stays idle)";
const LINE_JOINED: &str = "Reanimation: Rean does not reanimate — a joined model lacks the rule";

/// Unit "a" (side 0): `n` models of Tough(`tough`) with Reanimation at 5+; the first `wounds.len()` stand in a row along +X (1.5 in
/// apart, 32 mm bases) with those wounds, the rest fell. Units "ah", "b" and "bh" stand far away and are not joined ("b", "bh" are the foe).
fn carrier(n: usize, tough: i64, wounds: &[i64]) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let mut rean = st.profiles.list[0].clone();
    rean.wounds_max = vec![tough; n];
    rean.model_count = n as i64;
    let mut plain = st.profiles.list[0].clone();
    plain.wounds_max = vec![1];
    st.profiles = Rc::new(Profiles { list: vec![rean, plain], index: HashMap::new() });
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: st.roster.keys.iter().cloned().zip(0..).collect(), profile: vec![0, 1, 1, 1] });
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions = vec![(0..wounds.len()).map(|k| [1.5 * k as f64 * IN2M, 0.0, 0.0]).collect(),
        vec![[-20.0 * IN2M, 0.0, -15.0 * IN2M]], vec![[20.0 * IN2M, 0.0, -15.0 * IN2M]], vec![[25.0 * IN2M, 0.0, -15.0 * IN2M]]];
    st.wounds = vec![wounds.to_vec(), vec![1], vec![1], vec![1]];
    st.alive = vec![wounds.len() as i64, 1, 1, 1];
    st.radii = Rc::new(vec![vec![0.016; wounds.len()], vec![0.016], vec![0.016], vec![0.016]]);
    let a = UnitStatic { name: "Rean".into(), reanimation: Some(crate::unit::ReanimationSpec { target: 5 }), ..Default::default() };
    (st, vec![a, UnitStatic { name: "plain".into(), ..Default::default() }])
}

/// Joins unit "ah" to "a" as a standing Tough(3) hero WITHOUT the rule, 1.5 in behind the host's first model.
fn join_bare_hero(st: &mut State, statics: &mut Vec<UnitStatic>) {
    let mut hero = st.profiles.list[1].clone();
    hero.wounds_max = vec![3];
    st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(), st.profiles.list[1].clone(), hero], index: HashMap::new() });
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: st.roster.index.clone(), profile: vec![0, 2, 1, 1] });
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    st.wounds[1] = vec![3];
    statics.push(UnitStatic { name: "hero".into(), ..Default::default() });
}

fn ask_with(st: &State, statics: &[UnitStatic], seams: Seams, t: &[Input]) -> ActStep {
    step_activation(statics, st, "a", &crate::terrain::Terrain::default(), seams, t, true)
}

fn ask(st: &State, statics: &[UnitStatic], t: &[Input]) -> ActStep {
    ask_with(st, statics, Seams { rules_epoch: EPOCH, ..Seams::default() }, t)
}

fn hold() -> Input {
    Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false }
}

/// 1 missing wound + two fallen Tough(2) models = 5 dice; three of them succeed at 5+.
fn pool_faces() -> Input {
    Input::Faces(vec![6, 5, 6, 1, 2])
}

fn texts(lines: &[crate::logline::LogLine]) -> Vec<&str> {
    lines.iter().map(|l| l.text.as_str()).collect()
}

/// A wounded carrier's start asks ONE roll of kind "reanimation" for its whole pool at its own 5+, owned by the carrier; on three
/// successes the wound heals first, then both casualties stand up at one wound each (the table's spend), and `restored_of` lists
/// the heal and the two revives in restore order. RED without the start branch: the answer is `Open` (no action was declared).
#[test]
fn a_start_asks_the_pool_and_restores() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let ActStep::NeedRoll { index, faces, kind, count, target, owner_key, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else {
        panic!("the pool first")
    };
    assert_eq!((index, faces, kind, count, target, owner_key.as_str()), (0, 5, "reanimation", 5, 5, "a"));
    assert!(lines.is_empty(), "{lines:?}");
    let ActStep::Done { state, lines, landings, unported } = ask(&st, &statics, &[Input::Begin, Input::Start, pool_faces()]) else {
        panic!("done on the pool's faces")
    };
    assert_eq!(texts(&lines), ["Reanimation: Rean rolls 5 dice (5) — 3 success(es)", "Reanimation: 1 model restored (1 wound(s) back)",
        "Reanimation: 1 model restored (1 wound(s) back)"]);
    assert!(landings.is_empty() && unported.is_empty());
    assert_eq!((state.alive[0], state.wounds[0].clone()), (5, vec![1, 1, 2, 2, 2]));
    let (revived, healed) = restored_of(&st, &state);
    assert_eq!(healed, vec![Healed { key: "a".into(), slot: 1, wounds_left: 2 }]);
    let got: Vec<(&str, i64, [f64; 3])> = revived.iter().map(|r| (r.key.as_str(), r.wounds, r.at)).collect();
    assert_eq!(got, [("a", 1, state.positions[0][1]), ("a", 1, state.positions[0][0])], "the first revive sits at slot 1 after the second");
    assert_eq!(state.positions[0][2..], st.positions[0][..], "the standing models stay where they stood");
}

/// The same faces through an ordinary resolve (a Hold on a supplied tray, `resolve_with` with the start unpaid) restore the same
/// models: positions, wounds and alive of the carrier, and the same Reanimation lines. On the step path the action's pool keeps its
/// old kind ("attack"), so no recorded answer changes. (Not driven to `done` on the step path: the unpaid action path lands no
/// landings for a restore, the LANDING-INVARIANT gap that the start's `revived` / `healed` lists close.)
#[test]
fn the_same_faces_through_the_action_restore_the_same_models() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let ActStep::Done { state: alone, lines: start_lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start, pool_faces()]) else { panic!("start") };
    let ActStep::NeedRoll { kind, count, .. } = ask(&st, &statics, &[Input::Begin, hold()]) else { panic!("the action's pool") };
    assert_eq!((kind, count), ("attack", 5));
    let act = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(vec![vec![6, 5, 6, 1, 2]]);
    let (action, shot) = resolve_stochastic_tray_on_board(&statics, &st, &act, &crate::terrain::Terrain::default(),
        Seams { rules_epoch: EPOCH, ..Seams::default() }, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    assert_eq!(shot.rolls.len(), 1, "the pool only");
    assert_eq!((&alone.positions[0], &alone.wounds[0], alone.alive[0]), (&action.positions[0], &action.wounds[0], action.alive[0]));
    let rean = |l: &[crate::logline::LogLine]| l.iter().filter(|l| l.rule == "reanimation").cloned().collect::<Vec<_>>();
    assert_eq!(rean(&start_lines), rean(&tray.all_lines()));
}

/// The start stands alone: right after `Begin`, never twice, never with `Paid`, and only dice and its own choice may follow it (another
/// choice is refused, and so is an answer that is not an option). Each refusal names the input that breaks the order.
#[test]
fn a_start_stands_alone() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let paid = Input::Paid { start: true, dangerous: false, beats: false };
    let refused = |t: &[Input]| match ask(&st, &statics, t) {
        ActStep::Refused { index, reason } => Some((index, reason)),
        other => panic!("{t:?} -> {other:?}"),
    };
    assert_eq!(refused(&[Input::Start]).map(|r| r.0), Some(0), "not started");
    assert_eq!(refused(&[Input::Begin, hold(), Input::Start]), Some((2, "the activation start alone is asked right after the start".into())));
    assert_eq!(refused(&[Input::Begin, paid.clone(), Input::Start]).map(|r| r.0), Some(2), "after what the table paid");
    assert_eq!(refused(&[Input::Begin, Input::Start, paid]).map(|r| r.0), Some(2), "paid after the start");
    assert_eq!(refused(&[Input::Begin, Input::Start, Input::Start]).map(|r| r.0), Some(2), "a second start");
    for later in [hold(), Input::Cancel, Input::Placed { at: vec![], trails: vec![] }, Input::Begin] {
        let (index, reason) = refused(&[Input::Begin, Input::Start, pool_faces(), later.clone()]).unwrap();
        assert_eq!(index, 3, "{later:?}: {reason}");
    }
    assert_eq!(refused(&[Input::Begin, Input::Start, pool_faces(), hold()]).unwrap().1, "the activation start alone takes only dice and choices");
    let other = Input::Choice { id: "takedown_model:a:b".into(), option: String::new() };
    assert_eq!(refused(&[Input::Begin, Input::Start, pool_faces(), other]), Some((3, "the activation start asks only reanimation:a (got takedown_model:a:b)".into())));
    let choice = Input::Choice { id: "reanimation:a".into(), option: "slot:1".into() };
    assert_eq!(refused(&[Input::Begin, Input::Start, pool_faces(), choice]),
        Some((3, "slot:1 is not an option of reanimation:a (options: slot:a:1, dead:a:0, dead:a:1, or auto)".into())));
}

/// Nothing to restore, or no rule: done at once, no die, no line, nothing restored.
#[test]
fn a_start_with_nothing_to_restore_is_quiet() {
    let (st, statics) = carrier(3, 2, &[2, 2, 2]);
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else { panic!("no die at full strength") };
    assert!(lines.is_empty(), "{lines:?}");
    assert_eq!(restored_of(&st, &state), (vec![], vec![]));
    let (st, mut statics) = carrier(5, 2, &[2, 1, 2]);
    statics[0].reanimation = None;
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else { panic!("no die without the rule") };
    assert!(lines.is_empty(), "{lines:?}");
    assert_eq!(restored_of(&st, &state), (vec![], vec![]));
}

/// The table's Shaken line (`_solo_try_reanimation`), said by the start branch: a Shaken carrier rolls nothing and says why, wounded or
/// at full strength (the table says it before its full-strength return). RED on main: the core never says it.
#[test]
fn a_shaken_start_says_why_it_stays_idle() {
    for wounds in [&[2, 1, 2][..], &[2, 2, 2, 2, 2]] {
        let (mut st, statics) = carrier(5, 2, wounds);
        st.shaken[0] = true;
        let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else { panic!("{wounds:?}: no die when Shaken") };
        let got: Vec<(&str, Category, &str)> = lines.iter().map(|l| (l.rule, l.category, l.text.as_str())).collect();
        assert_eq!(got, [("reanimation", Category::General, LINE_SHAKEN)], "{wounds:?}");
        assert_eq!(restored_of(&st, &state), (vec![], vec![]));
    }
}

/// The table's order: the joined-model bar comes before the Shaken line. A Shaken host with a standing joined hero without the rule
/// gets the joined line when something is missing and no line at full strength; never the Shaken line.
#[test]
fn a_shaken_chain_with_a_bare_joined_hero_gets_the_joined_line_only() {
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    for (wounds, want) in [(&[2, 1, 2][..], vec![LINE_JOINED]), (&[2, 2, 2, 2, 2][..], vec![])] {
        let (mut st, mut statics) = carrier(5, 2, wounds);
        join_bare_hero(&mut st, &mut statics);
        st.shaken[0] = true;
        let ActStep::Done { lines, .. } = ask_with(&st, &statics, seams, &[Input::Begin, Input::Start]) else { panic!("{wounds:?}: no die") };
        assert_eq!(texts(&lines), want, "{wounds:?}");
    }
}

/// The action path is unchanged on a Shaken wounded carrier: no Reanimation die and no Reanimation line (the Shaken line is the start
/// branch's only, so no tray of an ordinary activation gains a line).
#[test]
fn the_action_stays_silent_on_a_shaken_carrier() {
    let (mut st, statics) = carrier(5, 2, &[2, 1, 2]);
    st.shaken[0] = true;
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, hold()]) else { panic!("no die on the action") };
    assert!(lines.iter().all(|l| l.rule != "reanimation"), "{lines:?}");
    assert_eq!((&state.positions[0], &state.wounds[0]), (&st.positions[0], &st.wounds[0]));
}

/// Surprise Attack is not the start's: a bearer's start rolls no burst and leaves its latch unspent, while the action (the control)
/// rolls the burst after the pool.
#[test]
fn a_start_fires_no_surprise_attack() {
    let (st, mut statics) = carrier(5, 2, &[2, 1, 2]);
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 2, range_in: 60.0, trigger: 2, ap: 1, needs_los: false });
    let ActStep::NeedRoll { count, .. } = ask(&st, &statics, &[Input::Begin, hold(), pool_faces()]) else { panic!("the action's burst") };
    assert_eq!(count, 2, "control: the action rolls the burst after the pool");
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start, pool_faces()]) else { panic!("no burst") };
    assert!(!state.surprise_attack_used[0]);
    assert!(lines.iter().all(|l| !l.text.contains("Surprise")), "{lines:?}");
    let (full, _) = carrier(3, 2, &[2, 2, 2]);
    let ActStep::Done { state, .. } = ask(&full, &statics, &[Input::Begin, Input::Start]) else { panic!("full strength: no burst either") };
    assert!(!state.surprise_attack_used[0]);
}

/// `revive_spots`: the ring spot per casualty in `dead:<member>:<k>` order, each claimed before the next, without a die: the very spots
/// the automatic plan lands its casualties on (a unit of one wounds value), in restore order. Below the ring rule (96) it offers none.
/// RED on main: there is no such call.
#[test]
fn revive_spots_are_the_automatic_landing_spots() {
    let (st, statics) = carrier(5, 2, &[2, 2, 2]);
    let seams = Seams { rules_epoch: EPOCH, ..Seams::default() };
    let spots = crate::sim::revive_spots(&statics, &st, 0, seams, None);
    let ActStep::Done { state, .. } = ask(&st, &statics, &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 6, 6])]) else { panic!("done") };
    let landed: Vec<(String, [f64; 3])> = restored_of(&st, &state).0.iter().enumerate().map(|(k, r)| (format!("dead:a:{k}"), r.at)).collect();
    assert_eq!((spots.len(), spots), (2, landed));
    assert_eq!(state.positions[0].len(), 5, "both stood up");
    assert!(crate::sim::revive_spots(&statics, &st, 0, Seams { rules_epoch: 95, ..seams }, None).is_empty(), "no ring rule below 96");
    let mut no_rule = statics.clone();
    no_rule[0].reanimation = None;
    assert!(crate::sim::revive_spots(&no_rule, &st, 0, seams, None).is_empty(), "no rule, no ring");
}

/// The spots are claimed in turn: a third casualty's ring avoids the first two, and every spot is a different place.
#[test]
fn revive_spots_claim_each_spot_before_the_next() {
    let (st, statics) = carrier(6, 1, &[1, 1, 1]);
    let spots = crate::sim::revive_spots(&statics, &st, 0, Seams { rules_epoch: EPOCH, ..Seams::default() }, None);
    let ids: Vec<&str> = spots.iter().map(|s| s.0.as_str()).collect();
    assert_eq!(ids, ["dead:a:0", "dead:a:1", "dead:a:2"]);
    for (i, a) in spots.iter().enumerate() {
        for b in &spots[i + 1..] {
            assert!((a.1[0] - b.1[0]).hypot(a.1[2] - b.1[2]) >= 2.0 * crate::sim::DEFAULT_BASE_RADIUS_M, "{a:?} {b:?}");
        }
    }
}

fn choice(option: &str) -> Input {
    Input::Choice { id: "reanimation:a".into(), option: option.into() }
}

fn start_with(st: &State, statics: &[UnitStatic], faces: &[u8], option: Option<&str>) -> ActStep {
    let mut t = vec![Input::Begin, Input::Start, Input::Faces(faces.to_vec())];
    t.extend(option.map(choice));
    ask(st, statics, &t)
}

fn done(step: ActStep) -> (State, Vec<String>) {
    let ActStep::Done { state, lines, .. } = step else { panic!("done: {step:?}") };
    (state, lines.into_iter().map(|l| l.text).collect())
}

const ROLL_3: &str = "Reanimation: Rean rolls 5 dice (5) — 3 success(es)";
const BACK_1: &str = "Reanimation: 1 model restored (1 wound(s) back)";
const BACK_2: &str = "Reanimation: 1 model restored (2 wound(s) back)";

/// The owner is asked only when the choice matters (two or more candidates, fewer successes than they take): the options heal one
/// wound of a standing slot or bring back one casualty, by member key, with the roll line before the ask. RED on main: any choice
/// in a start is refused.
#[test]
fn the_owner_is_asked_only_when_it_matters() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let ActStep::NeedChoice { id, options, owner, lines, landings } = start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("")) else {
        panic!("asked")
    };
    assert_eq!((id.as_str(), owner.as_str()), ("reanimation:a", "a"));
    assert_eq!(options, ["slot:a:1", "dead:a:0", "dead:a:1"]);
    assert_eq!((texts(&lines), landings.len()), (vec![ROLL_3], 0));
    // Successes for every candidate, or one candidate only: nothing to choose, so an ask is done automatically and an answer refused.
    let (all, _) = done(start_with(&st, &statics, &[6, 6, 6, 6, 6], Some("")));
    assert_eq!((all.alive[0], all.wounds[0].clone()), (5, vec![2, 2, 2, 2, 2]));
    let ActStep::Refused { index, reason } = start_with(&st, &statics, &[6, 6, 6, 6, 6], Some("slot:a:1")) else { panic!("no choice open") };
    assert_eq!((index, reason.as_str()), (3, "no Reanimation choice is open in this activation start (got reanimation:a)"));
    let (one, statics_one) = carrier(3, 2, &[2, 2]);
    assert!(matches!(start_with(&one, &statics_one, &[6, 1], Some("")), ActStep::Done { .. }), "one casualty: not asked");
}

/// `auto` (no pick) spends like no ask at all, the table's automatic plan; the table's line names the automatic rest.
#[test]
fn an_empty_answer_is_the_automatic_plan() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let (plain, plain_lines) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], None));
    let (auto, auto_lines) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("auto")));
    assert_eq!((&auto.positions, &auto.wounds, &auto.alive), (&plain.positions, &plain.wounds, &plain.alive));
    assert_eq!(plain_lines, [ROLL_3, BACK_1, BACK_1]);
    assert_eq!(auto_lines, [ROLL_3, "Reanimation: the remaining 3 successes are allocated automatically", BACK_1, BACK_1]);
}

/// The answer is spent in its order, one success per entry: the first-named casualty takes the first ring spot. What is left goes
/// to the automatic plan on the board the answer left (here: it heals the model just restored before any other casualty).
#[test]
fn the_answer_is_spent_in_its_order_and_the_rest_automatically() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let (a, lines) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("dead:a:0,dead:a:1,dead:a:1")));
    assert_eq!(lines, [ROLL_3, BACK_1, BACK_2]);
    assert_eq!((a.alive[0], a.wounds[0].clone()), (5, vec![2, 1, 2, 1, 2]), "the wounded slot is not healed: no success left");
    let (b, _) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("dead:a:1,dead:a:1,dead:a:0")));
    assert_eq!(b.positions[0], a.positions[0], "the same two ring spots");
    assert_eq!(b.wounds[0], [1, 2, 2, 1, 2], "the first-named casualty stands on the first spot (slot 1) with its two wounds");
    let (rest, lines) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("dead:a:0")));
    assert_eq!(lines, [ROLL_3, BACK_1, "Reanimation: the remaining 2 successes are allocated automatically"]);
    assert_eq!((rest.alive[0], rest.wounds[0].clone()), (4, vec![2, 2, 2, 2]), "the two heals first, so the other casualty stays down");
    let (heal, _) = done(start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("slot:a:1,dead:a:1,dead:a:1")));
    assert_eq!((heal.alive[0], heal.wounds[0].clone()), (4, vec![2, 2, 2, 2]));
}

/// An answer the core cannot spend is refused at its input with a sentence: an id that is not offered, an id named more often than it
/// takes successes (a wound once, a casualty up to its wounds), and more entries than successes.
#[test]
fn an_answer_the_core_cannot_spend_is_refused() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let reason = |option: &str| match start_with(&st, &statics, &[6, 5, 6, 1, 2], Some(option)) {
        ActStep::Refused { index: 3, reason } => reason,
        other => panic!("{option}: {other:?}"),
    };
    assert_eq!(reason("slot:a:0"), "slot:a:0 is not an option of reanimation:a (options: slot:a:1, dead:a:0, dead:a:1, or auto)");
    assert_eq!(reason("slot:a:1,slot:a:1"), "slot:a:1 takes at most 1 success(es) of reanimation:a");
    assert_eq!(reason("dead:a:0,dead:a:0,dead:a:0"), "dead:a:0 takes at most 2 success(es) of reanimation:a");
    assert_eq!(reason("dead:a:0,dead:a:0,dead:a:1,dead:a:1"), "reanimation:a spends 4 successes, the roll has 3");
}

/// The choice rides the start alone: an action transcript (with or without what the table paid) that answers it is refused, so no
/// recorded act can carry it.
#[test]
fn an_action_never_carries_the_reanimation_choice() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let why = "reanimation:a is answered in the activation start alone, never in an action";
    let paid = Input::Paid { start: true, dangerous: false, beats: false };
    for (t, at) in [(vec![Input::Begin, hold(), choice("auto")], 2), (vec![Input::Begin, paid, hold(), choice("")], 3)] {
        let ActStep::Refused { index, reason } = ask(&st, &statics, &t) else { panic!("{t:?}") };
        assert_eq!((index, reason.as_str()), (at, why));
    }
}

/// A casualty the owner names with no legal spot gives its success back: the automatic plan spends it (here on the standing model's
/// two missing wounds, which one success alone would not fill). Every ring spot of the lone anchor holds a foe's 1 mm base.
#[test]
fn an_answered_revive_with_no_spot_goes_to_the_automatic_rest() {
    let (mut st, statics) = carrier(3, 3, &[1]);
    let r = 0.016 + crate::sim::DEFAULT_BASE_RADIUS_M;
    st.positions[2] = [0.002, 0.5 * IN2M + 0.002].iter().flat_map(|g| (0..16).map(move |k| {
        let (sin, cos) = (std::f64::consts::TAU * f64::from(k) / 16.0).sin_cos();
        [cos * (r + g), 0.0, sin * (r + g)]
    })).collect();
    st.wounds[2] = vec![1; 32];
    Rc::make_mut(&mut st.radii)[2] = vec![0.001; 32];
    let faces = [6, 6, 1, 1, 1, 1, 1, 1];
    let ActStep::NeedChoice { options, .. } = start_with(&st, &statics, &faces, Some("")) else { panic!("asked") };
    assert_eq!(options, ["slot:a:0", "dead:a:0", "dead:a:1"]);
    let (next, lines) = done(start_with(&st, &statics, &faces, Some("dead:a:0")));
    assert_eq!(lines, ["Reanimation: Rean rolls 8 dice (5) — 2 success(es)",
        "Reanimation: dead:a:0 has nowhere legal to stand — its success(es) go to the automatic rest",
        "Reanimation: the remaining 2 successes are allocated automatically"]);
    assert_eq!((next.alive[0], next.wounds[0].clone()), (1, vec![3]), "both successes healed the standing model");
}
