//! The activation start alone (`Input::Start`): the core resolves Reanimation on the fed faces and stops, so a door can resolve the
//! start before it captures the action's board. Surprise Attack and the start's latch clears stay with the action; the Shaken line
//! is the start branch's own (the action path stays silent on a Shaken carrier, as before). The owner's spend of the successes is
//! the start's one choice (`reanimation:<unit>`), asked only when it matters; `revive_spots` says where each casualty would stand.

use super::*;
use crate::activation::{restored_of, step_activation, ActStep, Healed, Input};
use crate::logline::Category;

const EPOCH: u32 = crate::acts::CURRENT_RULES_EPOCH;

#[test]
fn compulsory_solo_start_precedes_an_optional_action() {
    use crate::sim::{solo_activation_start as start, SoloStart};
    let flight = start(true, true, false, true, 30.0);
    assert_eq!(flight, SoloStart { route: "flight", action: Some(ADVANCE), flight_in: 30.0, idle_shaken: true });
    assert_eq!(start(false, true, false, true, 27.5).flight_in, 27.5);
    assert_eq!(start(true, false, true, true, 30.0),
        SoloStart { route: "idle", action: Some(HOLD), flight_in: 0.0, idle_shaken: true });
    assert_eq!(start(false, false, true, false, 30.0),
        SoloStart { route: "disembark", action: None, flight_in: 0.0, idle_shaken: false });
    assert_eq!(start(true, true, false, false, 30.0),
        SoloStart { route: "empty", action: Some(HOLD), flight_in: 0.0, idle_shaken: true });
    assert_eq!(start(false, false, false, true, 30.0),
        SoloStart { route: "ground", action: None, flight_in: 0.0, idle_shaken: false });
}

/// GF 3.6.1 pp. 1–2: a Shaken Aircraft's mandatory Advance without a shot is its idle activation; a ground
/// Advance, a shot or a ready unit never recovers.
#[test]
fn shaken_aircraft_recovers_after_its_mandatory_flight() {
    use crate::sim::idle_shaken_recovery as recovers;
    assert!(recovers(true, ADVANCE, false, true), "the flight is idle");
    assert!(!recovers(true, ADVANCE, false, false), "a ground Advance is not idle");
    assert!(!recovers(true, ADVANCE, true, true), "a shot is not idle");
    assert!(!recovers(false, ADVANCE, false, true), "nothing to recover");
    assert!(recovers(true, HOLD, false, false) && !recovers(true, RUSH, false, true));
}

const LINE_SHAKEN: &str = "Reanimation: Rean does not reanimate — Shaken (activation stays idle)";
const LINE_JOINED: &str = "Reanimation: Rean does not reanimate — a joined model lacks the rule";

/// Unit "a" (side 0): `n` models of Tough(`tough`) with Reanimation at 5+; the first `wounds.len()` stand in a row along +X (1.5 in
/// apart, 32 mm bases) with those wounds, the rest fell. Units "ah", "b" and "bh" stand far away and are not joined ("b", "bh" are the foe).
pub(super) fn carrier(n: usize, tough: i64, wounds: &[i64]) -> (State, Vec<UnitStatic>) {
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

pub(super) fn ask_with(st: &State, statics: &[UnitStatic], seams: Seams, t: &[Input]) -> ActStep {
    step_activation(statics, st, "a", &crate::terrain::Terrain::default(), seams, t, true)
}

fn ask(st: &State, statics: &[UnitStatic], t: &[Input]) -> ActStep {
    ask_with(st, statics, Seams { rules_epoch: EPOCH, ..Seams::default() }, t)
}

fn hold() -> Input {
    Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }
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
    let ActStep::NeedRoll { index, faces, kind, count, target, owner_key, lines, line_casters, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else {
        panic!("the pool first")
    };
    assert_eq!((index, faces, kind, count, target, owner_key.as_str()), (0, 5, "reanimation", 5, 5, "a"));
    assert!(lines.is_empty() && line_casters.is_empty(), "{lines:?}");
    let ActStep::Done { state, lines, line_casters, landings, unported, revived: ids, reanimation_skip: None, volley_fired: false, speed_move: None, .. } = ask(&st, &statics, &[Input::Begin, Input::Start, pool_faces()]) else {
        panic!("done on the pool's faces")
    };
    assert_eq!(line_casters.len(), lines.len());
    assert_eq!(texts(&lines), ["Reanimation: Rean rolls 5 dice (5) — 3 success(es)", "Reanimation: 1 model restored (1 wound(s) back)",
        "Reanimation: 1 model restored (1 wound(s) back)"]);
    assert!(landings.is_empty() && unported.is_empty());
    assert_eq!((state.alive[0], state.wounds[0].clone()), (5, vec![1, 1, 2, 2, 2]));
    let (revived, healed) = restored_of(&st, &state, &ids);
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

/// `Paid { start: true, surprise: false }`: the table paid the Reanimation and left the burst to the action. The action fires the burst
/// alone (2 dice, no pool) and burns the latch; `surprise: true` (an old transcript's `paid {start}`) rolls neither, as before.
#[test]
fn a_paid_start_with_an_unpaid_burst_fires_the_burst_alone() {
    let (st, mut statics) = carrier(5, 2, &[2, 1, 2]);
    statics[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 2, range_in: 60.0, trigger: 2, ap: 1, needs_los: false });
    let paid = |surprise: bool| Input::Paid { start: true, dangerous: false, beats: false, surprise, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let ActStep::Done { state, .. } = ask(&st, &statics, &[Input::Begin, paid(true), hold()]) else { panic!("all paid: no die") };
    assert_eq!((state.alive[0], state.surprise_attack_used[0]), (3, false), "no pool, no burst");
    let ActStep::NeedRoll { count, target, kind, .. } = ask(&st, &statics, &[Input::Begin, paid(false), hold()]) else { panic!("the burst") };
    assert_eq!((count, target, kind), (2, 2, "surprise"), "the burst's dice, not the pool's 5");
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, paid(false), hold(), Input::Faces(vec![1, 1])]) else { panic!("a missed burst ends it") };
    assert_eq!((state.alive[0], state.surprise_attack_used[0]), (3, true), "no pool, the latch burnt");
    assert_eq!(texts(&lines), ["Surprise Attack: Rean strikes unawares — 0 of 2 dice hit (AP(1))"]);
}

/// The start stands alone: right after `Begin`, never twice, never with `Paid`, and only dice and its own choice may follow it (another
/// choice is refused, and so is an answer that is not an option). Each refusal names the input that breaks the order.
#[test]
fn a_start_stands_alone() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let paid = Input::Paid { start: true, dangerous: false, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
    let refused = |t: &[Input]| match ask(&st, &statics, t) {
        ActStep::Refused { index, reason } => Some((index, reason)),
        other => panic!("{t:?} -> {other:?}"),
    };
    assert_eq!(refused(&[Input::Start]).map(|r| r.0), Some(0), "not started");
    assert_eq!(refused(&[Input::Begin, hold(), Input::Start]), Some((2, "the activation start alone is asked right after the start".into())));
    assert_eq!(refused(&[Input::Begin, paid.clone(), Input::Start]).map(|r| r.0), Some(2), "after what the table paid");
    assert_eq!(refused(&[Input::Begin, Input::Start, paid]).map(|r| r.0), Some(2), "paid after the start");
    assert_eq!(refused(&[Input::Begin, Input::Start, Input::Start]).map(|r| r.0), Some(2), "a second start");
    for later in [hold(), Input::Cancel, Input::Placed { pose: None, free: false, at: vec![], trails: vec![] }, Input::Begin] {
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
    assert_eq!(restored_of(&st, &state, &[]), (vec![], vec![]));
    let (st, mut statics) = carrier(5, 2, &[2, 1, 2]);
    statics[0].reanimation = None;
    let ActStep::Done { state, lines, .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else { panic!("no die without the rule") };
    assert!(lines.is_empty(), "{lines:?}");
    assert_eq!(restored_of(&st, &state, &[]), (vec![], vec![]));
}

/// The table's Shaken line (`activation::start_alone`), said by the start branch: a Shaken carrier rolls nothing and says why, wounded or
/// at full strength (the table says it before its full-strength return). RED on main: the core never says it.
#[test]
fn a_shaken_start_says_why_it_stays_idle() {
    for wounds in [&[2, 1, 2][..], &[2, 2, 2, 2, 2]] {
        let (mut st, statics) = carrier(5, 2, wounds);
        st.shaken[0] = true;
        let ActStep::Done { state, lines, reanimation_skip: Some(crate::sim::ReanimationSkip::Shaken), .. } = ask(&st, &statics, &[Input::Begin, Input::Start]) else { panic!("{wounds:?}: no die when Shaken") };
        let got: Vec<(&str, Category, &str)> = lines.iter().map(|l| (l.rule, l.category, l.text.as_str())).collect();
        assert_eq!(got, [("reanimation", Category::General, LINE_SHAKEN)], "{wounds:?}");
        assert_eq!(restored_of(&st, &state, &[]), (vec![], vec![]));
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
        let ActStep::Done { lines, reanimation_skip: skip, .. } = ask_with(&st, &statics, seams, &[Input::Begin, Input::Start]) else { panic!("{wounds:?}: no die") };
        assert_eq!(skip, (!want.is_empty()).then_some(crate::sim::ReanimationSkip::MissingRule));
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
    let ActStep::Done { state, revived: ids, .. } = ask(&st, &statics, &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 6, 6])]) else { panic!("done") };
    let landed: Vec<(String, [f64; 3])> = restored_of(&st, &state, &ids).0.iter().enumerate().map(|(k, r)| (format!("dead:a:{k}"), r.at)).collect();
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

/// Joins unit "ah" to "a" as a FALLEN hero of Tough(`tough`), carrying Reanimation or not, on its own base (`base` metres, 0 = not set).
fn join_fallen_hero(st: &mut State, statics: &mut Vec<UnitStatic>, tough: i64, rule: bool, base: f64) {
    join_bare_hero(st, statics);
    let mut hero = st.profiles.list[2].clone();
    hero.wounds_max = vec![tough];
    st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(), st.profiles.list[1].clone(), hero], index: HashMap::new() });
    (st.positions[1], st.wounds[1], st.alive[1]) = (vec![], vec![], 0);
    Rc::make_mut(&mut st.radii)[1] = vec![];
    (statics[2].base_radius, statics[2].reanimation) = (base, rule.then_some(crate::unit::ReanimationSpec { target: 5 }));
}

/// The same chain with the joined hero "ah" FIRST in the roster (index 0, the usual army-list order) and the host "a" second.
fn hero_first(st: &State) -> State {
    let (mut s, p) = (st.clone(), &st.roster.profile);
    let keys: Vec<String> = ["ah", "a", "b", "bh"].map(String::from).to_vec();
    s.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![p[1], p[0], p[2], p[3]] });
    s.positions.swap(0, 1);
    s.wounds.swap(0, 1);
    s.alive.swap(0, 1);
    Rc::make_mut(&mut s.radii).swap(0, 1);
    (s.attached, s.attached_to) = (Rc::new(vec![vec![], vec![0], vec![], vec![]]), Rc::new(vec![Some(1), None, None, None]));
    s
}

/// `(member key, spot)` per revived model.
type Spots = Vec<(String, [f64; 3])>;

/// `revive_spots` with joined heroes on (as the binding's step seams have it) as `(member key, spot)`, in landing order per member,
/// and the spots the automatic plan of the same start lands on when every die succeeds (`restored_of`: members in roster order,
/// each one's revives in restore order); plus the spots' ids in their own order.
fn spots_and_landing(st: &State, statics: &[UnitStatic], pool: usize) -> (Spots, Spots, Vec<String>) {
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    let spots = crate::sim::revive_spots(statics, st, st.roster.index["a"], seams, None);
    let ids = spots.iter().map(|s| s.0.clone()).collect();
    let mut by_member: Spots = spots.into_iter().map(|(id, at)| (id.split(':').nth(1).unwrap_or_default().to_string(), at)).collect();
    by_member.sort_by_key(|s| st.roster.index[&s.0]);
    let ActStep::Done { state, revived: named, .. } = ask_with(st, statics, seams, &[Input::Begin, Input::Start, Input::Faces(vec![6; pool])]) else { panic!("done") };
    (by_member, restored_of(st, &state, &named).0.into_iter().map(|r| (r.key, r.at)).collect(), ids)
}

/// A joined chain: the landing brings its casualties back cheapest first, then by unit index, and the spots follow that order. A
/// fallen Tough(1) hero with the rule (own 25 mm base) takes the first ring before the host's Tough(3) casualty; with one wounds
/// value (Tough(2), a 50 mm hero) a hero first in the roster comes back first. RED on the first cut of `revive_spots`, which walked
/// the casualties in chain order (host first): the host took the hero's ring and the hero's ring was not where it landed.
#[test]
fn revive_spots_follow_the_landing_order_of_a_joined_chain() {
    let (mut st, mut statics) = carrier(4, 3, &[3, 3, 3]);
    join_fallen_hero(&mut st, &mut statics, 1, true, 0.0125);
    let (spots, landed, ids) = spots_and_landing(&st, &statics, 4);
    assert_eq!((landed.len(), spots), (2, landed));
    assert_eq!(ids, ["dead:ah:0", "dead:a:0"]);
    let (mut st, mut statics) = carrier(5, 2, &[2, 2, 2]);
    join_fallen_hero(&mut st, &mut statics, 2, true, 0.025);
    let (spots, landed, ids) = spots_and_landing(&hero_first(&st), &statics, 6);
    assert_eq!((landed.len(), spots), (3, landed));
    assert_eq!(ids, ["dead:ah:0", "dead:a:0", "dead:a:1"], "one wounds value: by unit index, the hero first");
}

/// Casualties come back cheapest first, then take their top-ups in that order (the table's `reanimation_plan`). A unit of Tough(3) and
/// Tough(1) models, one of each fallen, three successes: both stand up at one wound and the Tough(3) gets the third; the spots list the
/// Tough(1) first. Pins the sort key of `landing_order`: sorted by the casualty's ordinal, the Tough(3) would stand up first and its
/// top-up would land on the Tough(1)'s slot. (One success cannot tell the two apart: the dead are always the front of `wounds_max`.)
#[test]
fn casualties_come_back_cheapest_first() {
    let (mut st, statics) = carrier(4, 2, &[3, 1]);
    let mut rean = st.profiles.list[0].clone();
    rean.wounds_max = vec![3, 1, 3, 1];
    st.profiles = Rc::new(Profiles { list: vec![rean, st.profiles.list[1].clone()], index: HashMap::new() });
    let (next, lines) = done(start_with(&st, &statics, &[6, 6, 6, 1], None));
    assert_eq!((next.alive[0], next.wounds[0].clone()), (4, vec![2, 1, 3, 1]), "{lines:?}");
    let spots = crate::sim::revive_spots(&statics, &st, 0, Seams { rules_epoch: EPOCH, ..Seams::default() }, None);
    assert_eq!(spots.iter().map(|s| s.0.as_str()).collect::<Vec<_>>(), ["dead:a:1", "dead:a:0"]);
}

/// A fallen joined hero WITHOUT the rule is not in the pool: no ring for it, and the host's casualties keep the landing's spots.
#[test]
fn a_fallen_joined_hero_without_the_rule_gets_no_ring() {
    let (mut st, mut statics) = carrier(5, 2, &[2, 2, 2]);
    join_fallen_hero(&mut st, &mut statics, 1, false, 0.0);
    let (spots, landed, ids) = spots_and_landing(&st, &statics, 4);
    assert_eq!(ids, ["dead:a:0", "dead:a:1"]);
    assert_eq!((landed.len(), spots), (2, landed));
}

/// The rings use the unit's own base, as the landing does: a 50 mm casualty's first ring touches its anchor's 32 mm base with a 2 mm gap.
#[test]
fn revive_spots_use_the_unit_s_own_base() {
    let (st, mut statics) = carrier(5, 2, &[2, 2, 2]);
    statics[0].base_radius = 0.025;
    let (spots, landed, _) = spots_and_landing(&st, &statics, 4);
    assert_eq!((landed.len(), &spots), (2, &landed));
    assert!((spots[0].1[0].hypot(spots[0].1[2]) - (0.016 + 0.025 + 0.002)).abs() < 1e-9, "{spots:?}");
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
    let ActStep::NeedChoice { id, options, owner, lines, line_casters, landings, .. } = start_with(&st, &statics, &[6, 5, 6, 1, 2], Some("")) else {
        panic!("asked")
    };
    assert_eq!((id.as_str(), owner.as_str()), ("reanimation:a", "a"));
    assert_eq!(options, ["slot:a:1", "dead:a:0", "dead:a:1"]);
    assert_eq!(line_casters.len(), lines.len());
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
    let paid = Input::Paid { start: true, dangerous: false, beats: false, surprise: true, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() };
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

/// An answered heal takes every success the answer names on its slot: two on a Tough(3) model two wounds down fill it, and the
/// third stands a casualty up. Pins the heal's `+= n` (one wound per slot would leave the model one down and a success to the rest).
#[test]
fn an_answered_heal_takes_each_success_named_on_its_slot() {
    let (st, statics) = carrier(5, 3, &[1, 3, 3]);
    let faces = [6, 6, 6, 1, 1, 1, 1, 1];
    let ActStep::NeedChoice { options, .. } = start_with(&st, &statics, &faces, Some("")) else { panic!("asked") };
    assert_eq!(options, ["slot:a:0", "dead:a:0", "dead:a:1"]);
    let (next, lines) = done(start_with(&st, &statics, &faces, Some("slot:a:0,slot:a:0,dead:a:1")));
    assert_eq!((next.alive[0], next.wounds[0].clone()), (4, vec![1, 3, 3, 3]), "{lines:?}");
}

/// An answered revive of a fallen joined hero stands the HERO up (not a host model), on its own 12.5 mm base, on the first ring
/// spot `revive_spots` gives it; the other success goes to the automatic rest (a host casualty).
#[test]
fn an_answered_revive_of_a_joined_hero_stands_the_hero_up_on_its_ring() {
    let (mut st, mut statics) = carrier(5, 2, &[2, 2, 2]);
    join_fallen_hero(&mut st, &mut statics, 1, true, 0.0125);
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    let t = |o: &str| vec![Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1]), Input::Choice { id: "reanimation:a".into(), option: o.into() }];
    let ActStep::NeedChoice { options, .. } = ask_with(&st, &statics, seams, &t("")) else { panic!("asked") };
    assert_eq!(options, ["dead:a:0", "dead:a:1", "dead:ah:0"]);
    let spots = crate::sim::revive_spots(&statics, &st, 0, seams, None);
    let ActStep::Done { state, lines, .. } = ask_with(&st, &statics, seams, &t("dead:ah:0")) else { panic!("done") };
    assert_eq!((state.positions[0].len(), state.positions[1].len()), (4, 1), "{:?}", texts(&lines));
    assert_eq!((state.radii[1].clone(), state.wounds[1].clone()), (vec![0.0125], vec![1]));
    assert_eq!((spots[0].0.as_str(), state.positions[1][0]), ("dead:ah:0", spots[0].1), "the hero stands on its ring");
}

/// A restore stands up a member's LAST casualty (the standing models are the tail of `wounds_max`), so a casualty named out of that
/// order with another wounds value cannot stand up as named and the answer is refused with a sentence: here the Tough(3) casualty
/// (`dead:a:0`) while the Tough(1) one (`dead:a:1`) is still down. RED before: three successes on `dead:a:0` stood the Tough(1) up
/// at 3 of its 1 wound and left the Tough(3) down. Named last first, both stand up within their max, as the automatic plan does —
/// including a partial answer whose leftover successes go to the automatic rest (tail-aligned, never over-healing a Tough(1)).
#[test]
fn a_named_casualty_stands_up_with_its_own_wounds_or_is_refused() {
    let mixed = |wm: Vec<i64>, standing: &[i64]| {
        let (mut st, statics) = carrier(wm.len(), 2, standing);
        let mut rean = st.profiles.list[0].clone();
        rean.wounds_max = wm;
        st.profiles = Rc::new(Profiles { list: vec![rean, st.profiles.list[1].clone()], index: HashMap::new() });
        (st, statics)
    };
    let (st, statics) = mixed(vec![3, 1, 3, 1], &[3, 1]);
    let faces = [6, 6, 6, 1];
    let ActStep::NeedChoice { options, .. } = start_with(&st, &statics, &faces, Some("")) else { panic!("asked") };
    assert_eq!(options, ["dead:a:0", "dead:a:1"]);
    let why = "dead:a:0 cannot stand up as named: the casualties of a stand up last one first, and the next one, dead:a:1, has 1 \
        wound(s), not 3";
    for answer in ["dead:a:0,dead:a:0,dead:a:0", "dead:a:0,dead:a:0", "dead:a:0,dead:a:1"] {
        let ActStep::Refused { index, reason } = start_with(&st, &statics, &faces, Some(answer)) else { panic!("{answer}: refused") };
        assert_eq!((index, reason.as_str()), (3, why), "{answer}");
    }
    let (next, lines) = done(start_with(&st, &statics, &faces, Some("dead:a:1,dead:a:0,dead:a:0")));
    assert_eq!((next.alive[0], next.wounds[0].clone()), (4, vec![2, 1, 3, 1]), "{lines:?}");
    assert_eq!(lines, ["Reanimation: Rean rolls 4 dice (5) — 3 success(es)", BACK_1, BACK_2]);
    // Partial valid last-one-first answer: the post-answer re-read aligns standing slots to the tail of `wounds_max`.
    let (p2, p2_lines) = done(start_with(&st, &statics, &[6, 6, 1, 1], Some("dead:a:1")));
    assert_eq!((p2.alive[0], p2.wounds[0].clone()), (4, vec![1, 1, 3, 1]), "{p2_lines:?}");
    assert_eq!(p2_lines, ["Reanimation: Rean rolls 4 dice (5) — 2 success(es)", BACK_1,
        "Reanimation: the remaining 1 success is allocated automatically", BACK_1]);
    let (p3, p3_lines) = done(start_with(&st, &statics, &faces, Some("dead:a:1")));
    assert_eq!((p3.alive[0], p3.wounds[0].clone()), (4, vec![2, 1, 3, 1]), "{p3_lines:?}");
    assert_eq!(p3_lines, ["Reanimation: Rean rolls 4 dice (5) — 3 success(es)", BACK_1,
        "Reanimation: the remaining 2 successes are allocated automatically", BACK_2]);
    let (st_rev, statics_rev) = mixed(vec![1, 3, 1, 3], &[1, 3]);
    let (rev, rev_lines) = done(start_with(&st_rev, &statics_rev, &faces, Some("dead:a:1")));
    assert_eq!((rev.alive[0], rev.wounds[0].clone()), (3, vec![3, 1, 3]), "{rev_lines:?}");
    assert_eq!(rev_lines, ["Reanimation: Rean rolls 4 dice (5) — 3 success(es)", BACK_1,
        "Reanimation: the remaining 2 successes are allocated automatically"]);
}

/// one-core-cast DOOR (Q2), the Reanimation half of `paid_input::door_q2_..`: a live record (every field set) on the carrier leaves
/// the start's pool, its lines and the restored models as they are without one.
#[test]
fn door_q2_the_reanimation_pool_reads_no_spell_record() {
    let (st, statics) = carrier(5, 2, &[2, 1, 2]);
    let mut rec_st = st.clone();
    rec_st.buffs[0] = vec![crate::mods::LiveMod {
        hit_mod: -1, casting_mod: -1, morale_mod: -1, ap_mod: 1, def_mod: -1, defense_mod: -1, move_mod: 1, range_in: 6,
        grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from("Hex"),
    }];
    let run = |s: &State| match (ask(s, &statics, &[Input::Begin, Input::Start]), ask(s, &statics, &[Input::Begin, Input::Start, pool_faces()])) {
        (ActStep::NeedRoll { kind, count, target, .. }, ActStep::Done { state, lines, .. }) =>
            (kind, count, target, texts(&lines).iter().map(|t| t.to_string()).collect::<Vec<_>>(), state.alive[0], state.wounds[0].clone()),
        other => panic!("{other:?}"),
    };
    assert_eq!(run(&rec_st), run(&st));
}

/// The `Done` names every casualty it stood up, `(member, ordinal at the start)` in restore order, so a door lands exactly that
/// model and derives no pick: a named casualty under its own ordinal and the automatic rest under the lowest ordinal nobody named;
/// the automatic plan cheapest first (a Tough(1) casualty before a Tough(3) one); a named casualty with no legal spot is never named
/// (its success went to the rest). RED before: `Done` carried no names.
#[test]
fn the_done_names_each_revived_casualty() {
    let named = |step: ActStep| match step {
        ActStep::Done { revived, .. } => revived,
        other => panic!("done: {other:?}"),
    };
    let (st, statics) = carrier(6, 1, &[1, 1, 1]);
    assert_eq!(named(start_with(&st, &statics, &[6, 6, 1], None)), [(0, 0), (0, 1)], "automatic: lowest ordinal first");
    assert_eq!(named(start_with(&st, &statics, &[6, 6, 1], Some("dead:a:1"))), [(0, 1), (0, 0)], "named first, rest lowest unnamed");
    assert_eq!(named(start_with(&st, &statics, &[6, 6, 1], Some("dead:a:2,dead:a:1"))), [(0, 2), (0, 1)]);
    let ids = named(start_with(&st, &statics, &[6, 6, 1], Some("dead:a:2")));
    let ActStep::Done { state, .. } = start_with(&st, &statics, &[6, 6, 1], Some("dead:a:2")) else { panic!("done") };
    let got: Vec<(String, usize)> = restored_of(&st, &state, &ids).0.into_iter().map(|r| (r.key, r.dead)).collect();
    assert_eq!(got, [("a".to_string(), 2), ("a".to_string(), 0)], "restored_of names each revive in restore order");
    let mut mixed = carrier(4, 2, &[3, 1]);
    let mut rean = mixed.0.profiles.list[0].clone();
    rean.wounds_max = vec![3, 1, 3, 1];
    mixed.0.profiles = Rc::new(Profiles { list: vec![rean, mixed.0.profiles.list[1].clone()], index: HashMap::new() });
    assert_eq!(named(start_with(&mixed.0, &mixed.1, &[6, 1, 1, 1], None)), [(0, 1)], "cheapest first: the Tough(1) casualty");
    assert_eq!(named(start_with(&mixed.0, &mixed.1, &[6, 6, 6, 1], Some("dead:a:1,dead:a:0,dead:a:0"))), [(0, 1), (0, 0)]);
    // The lone anchor's ring is full: the named casualty finds no spot and is not named; nothing stands up.
    let (mut st, statics) = carrier(3, 3, &[1]);
    let r = 0.016 + crate::sim::DEFAULT_BASE_RADIUS_M;
    st.positions[2] = [0.002, 0.5 * IN2M + 0.002].iter().flat_map(|g| (0..16).map(move |k| {
        let (sin, cos) = (std::f64::consts::TAU * f64::from(k) / 16.0).sin_cos();
        [cos * (r + g), 0.0, sin * (r + g)]
    })).collect();
    st.wounds[2] = vec![1; 32];
    Rc::make_mut(&mut st.radii)[2] = vec![0.001; 32];
    assert_eq!(named(start_with(&st, &statics, &[6, 6, 1, 1, 1, 1, 1, 1], Some("dead:a:0"))), []);
}

/// The owner names the host's casualty, whose ring is full, while the joined hero (own 4 mm base) still fits
/// between the foes. The named success goes to the automatic rest, which stands the HERO up: `done.revived` names the hero's
/// casualty under its own unit and ordinal, never the blocked host casualty the owner clicked.
#[test]
fn a_blocked_named_casualty_leaves_the_other_member_named() {
    let (mut st, mut statics) = carrier(3, 3, &[3]);
    join_fallen_hero(&mut st, &mut statics, 1, true, 0.004);
    let r = 0.016 + crate::sim::DEFAULT_BASE_RADIUS_M;
    st.positions[2] = [0.002, 0.5 * IN2M + 0.002].iter().flat_map(|g| (0..16).map(move |k| {
        let (sin, cos) = (std::f64::consts::TAU * f64::from(k) / 16.0).sin_cos();
        [cos * (r + g), 0.0, sin * (r + g)]
    })).collect();
    st.wounds[2] = vec![1; 32];
    Rc::make_mut(&mut st.radii)[2] = vec![0.001; 32];
    let seams = Seams { rules_epoch: EPOCH, hero_attach: true, ..Seams::default() };
    let spots = crate::sim::revive_spots(&statics, &st, 0, seams, None);
    assert_eq!(spots.iter().map(|s| s.0.as_str()).collect::<Vec<_>>(), ["dead:ah:0"], "fixture: only the hero fits");
    let t = |o: &str| vec![Input::Begin, Input::Start, Input::Faces(vec![6, 1, 1, 1, 1, 1, 1]), Input::Choice { id: "reanimation:a".into(), option: o.into() }];
    let ActStep::Done { state, revived, lines, .. } = ask_with(&st, &statics, seams, &t("dead:a:0")) else { panic!("done") };
    assert_eq!(revived, [(1, 0)], "{:?}", texts(&lines));
    let got: Vec<(String, usize)> = restored_of(&st, &state, &revived).0.into_iter().map(|r| (r.key, r.dead)).collect();
    assert_eq!(got, [("ah".to_string(), 0)], "the door is told the hero's casualty");
}

fn mixed_carrier(wm: Vec<i64>, standing: &[i64]) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = carrier(wm.len(), 2, standing);
    let mut rean = st.profiles.list[0].clone();
    rean.wounds_max = wm;
    st.profiles = Rc::new(Profiles { list: vec![rean, st.profiles.list[1].clone()], index: HashMap::new() });
    (st, statics)
}

fn at_epoch(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, ..Seams::default() }
}

/// #4293 (`EPOCH_140_REANIMATION_TAIL_WOUNDS`): standing models sit at the tail of `wounds_max` (`wounds_max[d + m]`).
/// Below epoch 140, `reanimation_entries` read from the front (`wounds_max[m]`), rolling 10 dice instead of 6 on
/// `[3, 3, 1, 1]` with `[1, 1]` standing and over-healing a Tough(1) model to 3 wounds; from epoch 140 it rolls 6 dice,
/// offers no `slot:` heal on full Tough(1) models and never heals any standing slot above `wounds_max[d + m]`.
#[test]
fn mixed_wounds_reanimation_reads_the_tail_from_epoch_140() {
    use crate::acts::{EPOCH_139_LONE_HERO_ACTIVATES, EPOCH_140_REANIMATION_TAIL_WOUNDS};
    let (st, statics) = mixed_carrier(vec![3, 3, 1, 1], &[1, 1]);

    // Pre-140 leg (byte-exact legacy replay): 10 dice, offers phantom slot heals, heals Tough(1) to 3 wounds.
    let old_roll = ask_with(&st, &statics, at_epoch(EPOCH_139_LONE_HERO_ACTIVATES), &[Input::Begin, Input::Start]);
    assert!(matches!(old_roll, ActStep::NeedRoll { count: 10, .. }), "below epoch 140 keeps legacy 10-die pool: {old_roll:?}");
    let old_choice = ask_with(&st, &statics, at_epoch(EPOCH_139_LONE_HERO_ACTIVATES), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1, 1, 1, 1, 1, 1]), choice("")]);
    assert!(matches!(old_choice, ActStep::NeedChoice { ref options, .. } if options == &["slot:a:0", "slot:a:1", "dead:a:0", "dead:a:1"]), "{old_choice:?}");
    let old_end = done(ask_with(&st, &statics, at_epoch(EPOCH_139_LONE_HERO_ACTIVATES), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1, 1, 1, 1, 1, 1])])).0;
    assert_eq!(old_end.wounds[0], vec![3, 1], "below epoch 140 keeps legacy Phase A over-heal");

    // Epoch 140 leg: 6 dice, no slot heals on full Tough(1) models, no standing slot exceeds wounds_max[d + m].
    let new_roll = ask_with(&st, &statics, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start]);
    assert!(matches!(new_roll, ActStep::NeedRoll { count: 6, .. }), "from epoch 140 only the two fallen Tough(3) models contribute 6 dice: {new_roll:?}");
    let new_choice = ask_with(&st, &statics, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1, 1]), choice("")]);
    assert!(matches!(new_choice, ActStep::NeedChoice { ref options, .. } if options == &["dead:a:0", "dead:a:1"]), "full Tough(1) survivors are not offered: {new_choice:?}");
    let new_end = done(ask_with(&st, &statics, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1, 1])])).0;
    assert_eq!((new_end.alive[0], new_end.wounds[0].clone()), (4, vec![1, 1, 1, 1]), "both fallen Tough(3) models stand up at 1W; Tough(1) models stay at 1W");
    let wm = &new_end.profile(0).wounds_max;
    let d = wm.len() - new_end.wounds[0].len();
    for (m, &w) in new_end.wounds[0].iter().enumerate() {
        assert!(w <= wm[d + m], "slot {m} has {w} > wounds_max[{}]={}", d + m, wm[d + m]);
    }

    // Converse: wounded standing Tough(3) at the tail behind fallen Tough(1) casualties (`[1, 1, 3, 3]`, standing `[2, 3]`).
    let (st_hi, statics_hi) = mixed_carrier(vec![1, 1, 3, 3], &[2, 3]);
    let old_hi = ask_with(&st_hi, &statics_hi, at_epoch(EPOCH_139_LONE_HERO_ACTIVATES), &[Input::Begin, Input::Start]);
    assert!(matches!(old_hi, ActStep::NeedRoll { count: 2, .. }), "below epoch 140 missed the standing Tough(3)'s missing wound: {old_hi:?}");
    let new_hi = ask_with(&st_hi, &statics_hi, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start]);
    assert!(matches!(new_hi, ActStep::NeedRoll { count: 3, .. }), "from epoch 140 counts the standing Tough(3)'s missing wound too: {new_hi:?}");
    let hi_end = done(ask_with(&st_hi, &statics_hi, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 1, 1])])).0;
    assert_eq!((hi_end.alive[0], hi_end.wounds[0].clone()), (2, vec![3, 3]), "1 success heals the standing Tough(3) to its max 3");
}

/// #4293 (`EPOCH_140_REANIMATION_TAIL_WOUNDS`): automatic restores keep each restored casualty in a slot whose
/// `wounds_max[d + m]` holds it, and `restored_of` reports each casualty's own wounds and spot. Below epoch 140,
/// ascending casualties `[1, 3]` restored by prepending at slot 0 left Tough(3)'s 2 wounds in slot 0 (`wounds_max[0] = 1`).
#[test]
fn ascending_mixed_casualties_restore_into_their_own_max_from_epoch_140() {
    use crate::acts::{EPOCH_139_LONE_HERO_ACTIVATES, EPOCH_140_REANIMATION_TAIL_WOUNDS};
    let (st, statics) = mixed_carrier(vec![1, 3, 1, 3], &[1, 3]);

    // Ascending `[1, 3, 1, 3]`, 2 fallen `[1, 3]`, 3 successes -> dead:a:0 (1W) and dead:a:1 (2W).
    let old_end = done(ask_with(&st, &statics, at_epoch(EPOCH_139_LONE_HERO_ACTIVATES), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 6, 1])])).0;
    assert_eq!(old_end.wounds[0], vec![2, 1, 1, 3], "below epoch 140 prepended Tough(3)'s 2W into slot 0 (max 1)");

    let spots = crate::sim::revive_spots(&statics, &st, 0, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), None);
    assert_eq!(spots.iter().map(|s| s.0.as_str()).collect::<Vec<_>>(), ["dead:a:0", "dead:a:1"]);
    let ActStep::Done { state: new_end, revived, .. } = ask_with(&st, &statics, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 6, 1])]) else { panic!("new done") };
    assert_eq!((new_end.alive[0], new_end.wounds[0].clone()), (4, vec![1, 2, 1, 3]), "from epoch 140 each restored casualty sits in its own wounds_max slot");
    let (landed, _) = restored_of(&st, &new_end, &revived);
    assert_eq!(landed.len(), 2);
    let r0 = landed.iter().find(|r| r.dead == 0).expect("dead:a:0 reported");
    let r1 = landed.iter().find(|r| r.dead == 1).expect("dead:a:1 reported");
    assert_eq!((r0.wounds, r0.at), (1, spots[0].1), "dead:a:0 (Tough 1) keeps 1W and its ring spot");
    assert_eq!((r1.wounds, r1.at), (2, spots[1].1), "dead:a:1 (Tough 3) keeps 2W and its ring spot");

    // Three ascending casualties `[1, 2, 3, 1, 1]`, 5 successes -> dead:a:0 (1W), dead:a:1 (2W), dead:a:2 (2W);
    // without slot alignment, prepending puts 2W in slot 0 (max 1). From epoch 140: `[1, 2, 2, 1, 1]`.
    let (st_3, statics_3) = mixed_carrier(vec![1, 2, 3, 1, 1], &[1, 1]);
    let spots_3 = crate::sim::revive_spots(&statics_3, &st_3, 0, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), None);
    assert_eq!(spots_3.iter().map(|s| s.0.as_str()).collect::<Vec<_>>(), ["dead:a:0", "dead:a:1", "dead:a:2"]);
    let ActStep::Done { state: end_3, revived: rev_3, .. } = ask_with(&st_3, &statics_3, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 6, 6, 6, 1])]) else { panic!("3-casualty done") };
    assert_eq!((end_3.alive[0], end_3.wounds[0].clone()), (5, vec![1, 2, 2, 1, 1]));
    let wm_3 = &end_3.profile(0).wounds_max;
    for (m, &w) in end_3.wounds[0].iter().enumerate() {
        assert!(w <= wm_3[m], "slot {m} has {w} > wounds_max[{m}]={}", wm_3[m]);
    }
    let (landed_3, _) = restored_of(&st_3, &end_3, &rev_3);
    for (dead_k, want_w, spot_idx) in [(0, 1, 0), (1, 2, 1), (2, 2, 2)] {
        let r = landed_3.iter().find(|r| r.dead == dead_k).expect("casualty reported");
        assert_eq!((r.wounds, r.at), (want_w, spots_3[spot_idx].1), "dead:a:{dead_k} keeps its wounds and ring spot");
    }

    // Partial restore `[2, 1, 3, 1, 1]`, 3 fallen `[2, 1, 3]`, 2 successes -> dead:a:1 (1W) and dead:a:0 (1W) stand up,
    // dead:a:2 (3W) stays down; tail wounds_max[1..5] = [1, 3, 1, 1], and dead:a:1 lands at slot 0 (max 1), dead:a:0 at slot 1 (max 3).
    let (st_p, statics_p) = mixed_carrier(vec![2, 1, 3, 1, 1], &[1, 1]);
    let spots_p = crate::sim::revive_spots(&statics_p, &st_p, 0, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), None);
    assert_eq!(spots_p.iter().map(|s| s.0.as_str()).collect::<Vec<_>>(), ["dead:a:1", "dead:a:0", "dead:a:2"]);
    let ActStep::Done { state: p_end, revived: p_rev, .. } = ask_with(&st_p, &statics_p, at_epoch(EPOCH_140_REANIMATION_TAIL_WOUNDS), &[Input::Begin, Input::Start, Input::Faces(vec![6, 6, 1, 1, 1, 1])]) else { panic!("partial done") };
    assert_eq!((p_end.alive[0], p_end.wounds[0].clone()), (4, vec![1, 1, 1, 1]));
    let (p_landed, _) = restored_of(&st_p, &p_end, &p_rev);
    let p1 = p_landed.iter().find(|r| r.dead == 1).expect("dead:a:1 reported");
    let p0 = p_landed.iter().find(|r| r.dead == 0).expect("dead:a:0 reported");
    assert_eq!((p1.wounds, p1.at), (1, spots_p[0].1), "dead:a:1 keeps 1W and its ring spot");
    assert_eq!((p0.wounds, p0.at), (1, spots_p[1].1), "dead:a:0 keeps 1W and its ring spot");
}

#[test]
fn the_reanimation_start_candidate_uses_the_host_book_and_exact_table_names() {
    use crate::activation::reanimation_start_candidate;
    let names = ["Hero".to_string(), " Reanimation Aura (spell) ".to_string()];
    assert!(reanimation_start_candidate(&names, false, true));
    assert!(reanimation_start_candidate(&names, true, false));
    assert!(!reanimation_start_candidate(&names, false, false));
    assert!(!reanimation_start_candidate(&[], true, false));
    for other in ["Reanimation Aura Extra", "Greater Reanimation", "Reanimation\u{a0}"] {
        assert!(!reanimation_start_candidate(&[other.to_string()], false, true));
    }
}

#[test]
fn the_reanimation_round_door_closes_only_for_a_stamp_of_this_round() {
    use crate::activation::reanimation_round_open;
    assert!(reanimation_round_open(-1, 2), "an unstamped unit may start");
    assert!(reanimation_round_open(1, 2), "a stamp from an earlier round stays open");
    assert!(!reanimation_round_open(2, 2), "a stamp of this round closes the second start");
    assert!(reanimation_round_open(2, 3), "the next round opens again");
}
