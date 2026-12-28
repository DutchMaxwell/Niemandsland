//! Teleport and Ethereal in a joined unit (army books v3.6.1; GF / AoF Core Rules v3.6.1 p. 2, Hero): only the members that have the rule are
//! placed, each inside its own reach, on nobody's base and with the unit together at the end. One epoch below the squad took its Hero along.
use super::joined_allowance::seams;
use super::joined_charge::facing;
use super::lent_moves::open_ground;
use super::*;
use crate::activation::{check_move, delta_of, step_activation, ActStep, Check, Drop, Input};
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;
use crate::unit::{teleport_rule_name, TeleportSpec};

/// The squad's two models stand at 0 and -2.1 inches, the Hero at 2.1; `[squad, Hero]` with their placement rule, "" = none.
pub(super) fn unit(rules: [&str; 2], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (st, mut statics) = facing(&[], &[], 0, 30.0, epoch);
    for (u, rule) in rules.into_iter().enumerate() {
        statics[u].teleport = (!rule.is_empty()).then(|| TeleportSpec { name: rule.into(), standalone_reposition: rule != "Teleport" });
    }
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// The rule for the squad (0) or the Hero (1) alone.
fn of(bearer: usize, rule: &'static str) -> [&'static str; 2] { if bearer == 0 { [rule, ""] } else { ["", rule] } }

fn centre(st: &State, u: usize) -> [f64; 2] { let c = geom::centre(&st.positions[u]); [f64::from(c[0]) / IN2M, f64::from(c[2]) / IN2M] }

/// One activation of `kind` in which the player sets the members `who` (none named = everybody who may) down `d` inches on, measured from `from`.
pub(super) fn set_down((st, statics): &(State, Vec<UnitStatic>), kind: i64, from: usize, d: [f64; 2], who: &[&str], epoch: u32) -> (State, Vec<String>) {
    let c = centre(st, from);
    let space = Input::TeleportSpace { from: [(c[0] * IN2M) as f32, 0.0, (c[1] * IN2M) as f32], table: Default::default(), who: who.iter().map(|k| k.to_string()).collect() };
    let to = Some([(c[0] + d[0]) * IN2M, (c[1] + d[1]) * IN2M]);
    let intent = Input::Intent { kind, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: to };
    match step_activation(statics, st, "a", &open_ground(), seams(epoch), &[Input::Begin, space, intent], true) {
        ActStep::Done { state, lines, .. } => (state, lines.into_iter().filter(|l| l.rule == "teleport").map(|l| l.text).collect()),
        other => panic!("{other:?}"),
    }
}

/// How far the squad and the Hero went.
pub(super) fn went(st: &State, after: &State) -> [f64; 2] {
    [0, 1].map(|u| { let (a, b) = (centre(st, u), centre(after, u)); ((b[0] - a[0]).hypot(b[1] - a[1]) * 100.0).round() / 100.0 })
}

/// Whom the table is told to mark as placed.
fn marked(st: &State, after: &State) -> Vec<String> { delta_of(st, after).into_iter().filter(|d| d.teleport_used).map(|d| d.key).collect() }

/// Beside those who stay, `aside` inches off: the Hero comes `back` inches towards the squad, the squad towards him.
fn beside(bearer: usize, aside: f64, back: f64) -> [f64; 2] { [aside, if bearer == 0 { back } else { -back }] }

#[test]
fn only_the_bearer_is_set_down() {
    for (rule, system, faction) in [("Teleport", "gf", "daemons_of_change"), ("Ethereal", "aof", "ghostly_undead")] {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let mut printed = four_unit_line().profiles.list[0].clone();
        (printed.game_system, printed.faction_folder, printed.special_rules) = (system.into(), faction.into(), vec![rule.into()]);
        assert_eq!(teleport_rule_name(&mut reg, &printed, NEW), rule, "{faction} prints it");
        for bearer in [0, 1] {
            let (key, d) = (["a", "ah"][bearer], beside(bearer, 2.4, 0.5));
            let on = unit(of(bearer, rule), NEW);
            let (after, lines) = set_down(&on, ADVANCE, bearer, d, &[], NEW);
            let mut far = [0.0; 2];
            far[bearer] = 2.45;
            assert_eq!((went(&on.0, &after), marked(&on.0, &after)), (far, vec![key.to_string()]), "{rule} of {key}: {lines:?}");
            assert!(lines.len() == 1 && lines[0].starts_with(&format!("{key}: {rule} repositions within")), "{lines:?}");
            // one epoch below the squad's rule took everybody along, and the Hero's own gave nothing
            let old = unit(of(bearer, rule), NEW - 1);
            let (after, _) = set_down(&old, ADVANCE, bearer, d, &[], NEW - 1);
            assert_eq!((went(&old.0, &after), marked(&old.0, &after)), if bearer == 0 { ([2.45; 2], vec!["a".to_string()]) } else { ([0.0; 2], vec![]) });
        }
        let on = unit([rule; 2], NEW);
        let (after, lines) = set_down(&on, ADVANCE, 0, [2.9, 0.0], &[], NEW);
        assert_eq!((went(&on.0, &after), marked(&on.0, &after), lines.len()), ([2.9; 2], vec!["a".to_string(), "ah".to_string()], 2), "both: {lines:?}");
    }
}

/// Teleport reaches three inches with an Advance and six with a Rush, Ethereal always six, also on a Hold; Teleport gives nothing on a Hold.
#[test]
fn each_bearer_has_the_reach_of_its_rule() {
    for bearer in [0, 1] {
        // round the others to their far side, and a little further
        let far = |aside: f64| set_down_far(bearer, aside);
        for (rule, kind, d, lands) in [("Teleport", ADVANCE, beside(bearer, 2.4, 0.5), true), ("Teleport", ADVANCE, far(2.4), false), ("Teleport", RUSH, far(2.4), true),
            ("Teleport", HOLD, beside(bearer, 2.4, 0.5), false), ("Ethereal", HOLD, far(2.4), true), ("Ethereal", ADVANCE, far(2.4), true)] {
            let on = unit(of(bearer, rule), NEW);
            let (after, lines) = set_down(&on, kind, bearer, d, &[], NEW);
            assert_eq!(went(&on.0, &after)[bearer] > 0.0, lands, "{rule} of {bearer}, action {kind}, {d:?}: {lines:?}");
            assert_eq!(went(&on.0, &after)[1 - bearer], 0.0, "the other stays");
        }
        // who was placed on a Hold has not moved
        let on = unit(of(bearer, "Ethereal"), NEW);
        let (placed, _) = set_down(&on, HOLD, bearer, far(2.4), &[], NEW);
        assert_eq!(placed.moved_round, on.0.moved_round, "a placement is no move");
        // together they go as far as the shorter reach
        let on = unit(if bearer == 0 { ["Teleport", "Ethereal"] } else { ["Ethereal", "Teleport"] }, NEW);
        assert_eq!([2.9, 3.1].map(|x| went(&on.0, &set_down(&on, ADVANCE, 0, [x, 0.0], &[], NEW).0)), [[2.9; 2], [0.0; 2]]);
    }
}

/// The line of a refused landing names the member whose reach is too short, not the first who goes; a blocked place is not a matter of reach.
#[test]
fn a_refused_landing_names_whose_reach_it_is() {
    for (rules, at, said) in [(["Ethereal", "Teleport"], 4.0, "ah: Teleport keeps its position - the landing is past its reach"), (["Teleport", "Ethereal"], 4.0, "a: Teleport keeps its position - the landing is past its reach"),
        (["Teleport"; 2], 4.0, "a: Teleport keeps its position - the landing is past its reach"), (["Ethereal", "Teleport"], 2.0, "a: Ethereal keeps its position - the landing is blocked or out of range")] {
        let (st, statics) = unit(rules, NEW);
        let c = centre(&st, 0);
        let mut table = TeleportClearance { radius: 0.01, ..Default::default() };
        table.add_model(TeleportObstacle { centre: [((c[0] + 2.0) * IN2M) as f32, (c[1] * IN2M) as f32], radius: 0.01, own: false, reserve: false, aircraft: false, target: false });
        let space = Input::TeleportSpace { from: [(c[0] * IN2M) as f32, 0.0, (c[1] * IN2M) as f32], table, who: vec![] };
        let intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some([(c[0] + at) * IN2M, c[1] * IN2M]) };
        let ActStep::Done { state, lines, .. } = step_activation(&statics, &st, "a", &open_ground(), seams(NEW), &[Input::Begin, space, intent], true) else { panic!("done") };
        assert_eq!((went(&st, &state), lines.into_iter().filter(|l| l.rule == "teleport").map(|l| l.text).collect::<Vec<_>>()), ([0.0; 2], vec![said.to_string()]), "{rules:?}, {at} inches");
    }
}

/// 5.3 inches: past the others and beside the one at their far end.
fn set_down_far(bearer: usize, aside: f64) -> [f64; 2] { beside(bearer, aside, 4.7) }

#[test]
fn nobody_lands_on_the_others_or_leaves_them() {
    for bearer in [0, 1] {
        for (d, why) in [(beside(bearer, 0.5, 1.0), "a base"), (beside(bearer, 5.0, 0.0), "too far off")] {
            let on = unit(of(bearer, "Ethereal"), NEW);
            let (after, lines) = set_down(&on, ADVANCE, bearer, d, &[], NEW);
            assert_eq!((went(&on.0, &after), marked(&on.0, &after)), ([0.0; 2], vec![]), "{why}");
            assert!(lines.len() == 1 && lines[0].ends_with("keeps its position - the unit would not stand together there"), "{why}: {lines:?}");
        }
    }
}

/// The player names those who go; one who does not have the rule is not placed by being named.
#[test]
fn the_player_names_who_goes() {
    for (rules, who, goes) in [(["Ethereal"; 2], vec!["ah"], [false, true]), (["Ethereal"; 2], vec!["a"], [true, false]), (["Ethereal"; 2], vec!["a", "ah"], [true; 2]),
        (["Ethereal", ""], vec!["ah"], [false; 2]), (["Ethereal", ""], vec!["a", "ah"], [false; 2]), (["", "Ethereal"], vec!["ah"], [false, true])] {
        let on = unit(rules, NEW);
        let from = usize::from(!goes[0]);
        let d = if goes == [true; 2] { [2.4, 0.5] } else { beside(from, 2.4, 0.5) };
        let (after, lines) = set_down(&on, ADVANCE, from, d, &who, NEW);
        assert_eq!(went(&on.0, &after).map(|x| x > 0.0), goes, "{rules:?}, named {who:?}: {lines:?}");
        assert_eq!(lines.iter().any(|l| l.ends_with("keeps its position - not everybody named for it may use it now")), goes == [false; 2], "{lines:?}");
        // The recorded act carries the choice and no live geometry: its replay sets down the same ones.
        let mut act = buff_action(None);
        (act.kind, act.teleport) = (ADVANCE, Some([0, 1].map(|i| (centre(&on.0, from)[i] + d[i]) * IN2M)));
        act.traced = Some(who.iter().map(|k| crate::placement::chosen(k)).collect());
        let (again, _) = resolve_stochastic_tray_on_board(&on.1, &on.0, &act, &open_ground(), seams(NEW), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        assert_eq!((again.positions[0].clone(), again.positions[1].clone()), (after.positions[0].clone(), after.positions[1].clone()), "{rules:?}, named {who:?}");
    }
    // nobody of the unit may go: Teleport belongs to a move
    let on = unit(["Teleport"; 2], NEW);
    let (after, lines) = set_down(&on, HOLD, 0, [1.0, 0.0], &["ah"], NEW);
    assert_eq!((went(&on.0, &after), lines), ([0.0; 2], vec![format!("{}: nobody is set down - not everybody named for it may use it now", on.1[0].name)]));
    // below the epoch a name says nothing: the squad takes its Hero along
    let on = unit(["Ethereal", ""], NEW - 1);
    assert_eq!(went(&on.0, &set_down(&on, ADVANCE, 0, [2.4, 0.5], &["ah"], NEW - 1).0), [2.45; 2]);
}

/// The table may measure from the middle of the squad: what counts is how far the bearer himself goes.
#[test]
fn a_bearer_is_measured_from_his_own_place() {
    let on = unit(["Teleport"; 2], NEW);
    let (squad, hero) = (centre(&on.0, 0), centre(&on.0, 1));
    for (to, lands) in [([2.4, -2.6], false), ([2.4, 1.6], true)] {
        let from_squad = [to[0] - squad[0], to[1] - squad[1]];
        assert_eq!(from_squad[0].hypot(from_squad[1]) <= 3.0, !lands, "the squad's middle says the opposite");
        assert_eq!((to[0] - hero[0]).hypot(to[1] - hero[1]) <= 3.0, lands);
        let (after, lines) = set_down(&on, ADVANCE, 0, from_squad, &["ah"], NEW);
        assert_eq!(went(&on.0, &after).map(|x| x > 0.0), [false, lands], "{lines:?}");
    }
    // so is a Hero who is left alone, whatever point the table sends as his start
    let mut alone = on;
    (alone.0.alive[0], alone.0.positions[0]) = (0, vec![]);
    for (hop, lands) in [(2.9, true), (3.2, false)] {
        let space = Input::TeleportSpace { from: [((hero[0] + 1.0) * IN2M) as f32, 0.0, (hero[1] * IN2M) as f32], table: TeleportClearance { radius: 0.01, ..Default::default() }, who: vec![] };
        let intent = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: Some([(hero[0] + hop) * IN2M, hero[1] * IN2M]) };
        let ActStep::Done { state, .. } = step_activation(&alone.1, &alone.0, "a", &open_ground(), seams(NEW), &[Input::Begin, space, intent], true) else { panic!("done") };
        assert_eq!(went(&alone.0, &state)[1] > 0.0, lands, "{hop} inches");
    }
    // who stands nowhere has no place to be measured from
    let (mut lost, statics) = unit(["Teleport"; 2], NEW);
    lost.positions[1].clear();
    assert_eq!(crate::placement::bearers(&statics, &lost, 0, ADVANCE, seams(NEW)).iter().map(|b| b.0).collect::<Vec<_>>(), [0]);
}

/// A lent Teleport is used up by the placement, and the battle log still names it for everybody it set down.
#[test]
fn a_lent_teleport_is_named_when_it_is_used_up() {
    for (epoch, lines) in [(crate::acts::EPOCH_199_MARK_GRANTS, vec!["Teleport: a"]), (NEW - 1, vec!["Teleport: a"]), (NEW, vec!["Teleport: a", "Teleport: ah"])] {
        let (statics, st) = super::lent_rules::table(("gf", "soul_snatcher_cults"), &[], &["Hero"], epoch);
        let mut st = super::lent_moves::joined_board(&st);
        crate::mods::place(&mut st, 0, super::v361_buff_grants::grant("Teleport"));
        let c = centre(&st, 0);
        let mut act = buff_action(None);
        (act.kind, act.teleport) = (ADVANCE, Some([(c[0] - 2.0) * IN2M, c[1] * IN2M]));
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &act, &open_ground(), seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        assert!(went(&st, &after).iter().all(|x| (x - 2.0).abs() < 0.01) && after.buffs[0].is_empty(), "set down and used up at {epoch}");
        let said: Vec<&str> = shot.log.iter().filter_map(|l| l.split_once(" repositions within").map(|p| p.0)).collect();
        assert_eq!(said, lines, "at {epoch}");
    }
}

/// The mark of the last activation is gone at the start of the next one, the Hero's too.
#[test]
fn a_new_activation_opens_the_placement_again() {
    let (mut st, statics) = unit(["Ethereal"; 2], NEW);
    (st.teleport_used[0], st.teleport_used[1]) = (true, true);
    let intent = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let ActStep::Done { state, .. } = step_activation(&statics, &st, "a", &open_ground(), seams(NEW), &[Input::Begin, intent], true) else { panic!("done") };
    assert_eq!((state.teleport_used[0], state.teleport_used[1]), (false, false));
    // also where the squad has fallen since; one epoch below nobody asked for the Hero's mark
    for epoch in [NEW, NEW - 1] {
        let (mut st, statics) = unit(["Ethereal"; 2], epoch);
        st.positions[0].clear();
        (st.alive[0], st.wounds[0], st.teleport_used[1]) = (0, vec![], true);
        let intent = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
        let ActStep::Done { state, .. } = step_activation(&statics, &st, "a", &open_ground(), seams(epoch), &[Input::Begin, intent], true) else { panic!("done") };
        assert_eq!(state.teleport_used[1], epoch < NEW, "{epoch}");
    }
    // a mark left on the Hero of an older record is not reported as a placement of his
    let (mut st, statics) = unit(["Ethereal", ""], NEW - 1);
    st.teleport_used[1] = true;
    let (after, _) = set_down(&(st.clone(), statics), ADVANCE, 0, [2.4, 0.5], &[], NEW - 1);
    assert_eq!(marked(&st, &after), ["a"]);
}

/// A drop after a placement: the trail of the one who was placed ends where his walk ended, up to his reach before him; nobody else's may.
#[test]
fn only_the_placed_member_stands_off_his_trail() {
    for (epoch, placed, off, ok) in [(NEW, 1, 1, true), (NEW, 1, 0, false), (NEW, 0, 0, true), (NEW, 0, 1, false), (NEW - 1, 0, 1, true), (NEW - 1, 0, 0, true)] {
        let (mut st, statics) = unit(["Ethereal"; 2], epoch);
        st.teleport_used[placed] = true;
        let (mut at, mut trails) = (Vec::new(), Vec::new());
        for u in [0, 1] {
            for p in &st.positions[u] {
                let hop = if u == off { 1.0 } else { 0.0 };
                at.push([p[0] + (4.0 + hop) * IN2M, p[1], p[2]]);
                trails.push(vec![[p[0], p[2]], [p[0] + 4.0 * IN2M, p[2]]]);
            }
        }
        let answer = check_move(&statics, &st, 0, seams(epoch), &open_ground(), &Drop { mode: ADVANCE, placed: at, trails, ..Default::default() }, true);
        let said = match &answer { Check::Refused { reason } => reason.as_str(), _ => "" };
        assert_eq!(said, if ok { "" } else { "trail does not match the placed model" }, "at {epoch}, {placed} was placed, {off} stands off: {answer:?}");
    }
}

/// Set down together they went as far as the shorter reach, so no trail may end further off.
#[test]
fn a_joint_placement_ends_inside_the_shorter_reach() {
    let both = |x: f64| [x; 2];
    for (rules, hop, ok) in [(["Teleport", "Ethereal"], both(2.9), true), (["Teleport", "Ethereal"], both(5.0), false), (["Ethereal", "Teleport"], both(5.0), false),
        (["Ethereal"; 2], both(5.0), true), (["Teleport", "Ethereal"], [2.9, 5.0], false), (["Ethereal", "Teleport"], [5.0, 2.9], false)] {
        let (mut st, statics) = unit(rules, NEW);
        (st.teleport_used[0], st.teleport_used[1]) = (true, true);
        let from: Vec<[f64; 3]> = [0, 1].iter().flat_map(|&u| st.positions[u].clone()).collect();
        let placed = [0, 1].iter().flat_map(|&u: &usize| st.positions[u].iter().map(move |p| [p[0] + (4.0 + hop[u]) * IN2M, p[1], p[2]])).collect();
        let trails = from.iter().map(|p| vec![[p[0], p[2]], [p[0] + 4.0 * IN2M, p[2]]]).collect();
        let answer = check_move(&statics, &st, 0, seams(NEW), &open_ground(), &Drop { mode: ADVANCE, placed, trails, ..Default::default() }, true);
        assert_eq!(matches!(answer, Check::Ok { .. }), ok, "{rules:?}, {hop:?} inches: {answer:?}");
    }
}

/// After its own exit a declared Rush is an Advance, so Teleport reaches three inches and no trail may end further off; with and without a Hero.
#[test]
fn after_an_exit_the_reach_is_that_of_an_advance() {
    for (joined, system) in [(true, "gf"), (false, "aof"), (false, "gff"), (true, "aofs")] {
        let big = ["gf", "aof"].contains(&system); // the skirmish games keep the reach of the Rush
        for (rule, exited, epoch, hop, ok) in [("Teleport", true, NEW, 5.0, !big), ("Teleport", true, NEW, 2.9, true), ("Teleport", false, NEW, 5.0, true),
            ("Ethereal", true, NEW, 5.0, true), ("Teleport", true, NEW - 1, 5.0, true)] {
            let (mut st, statics) = unit([rule; 2], epoch);
            if !joined { (st.attached, st.attached_to) = (Rc::new(vec![vec![]; st.units()]), Rc::new(vec![None; st.units()])); }
            Rc::get_mut(&mut st.profiles).unwrap().list.iter_mut().for_each(|p| p.game_system = system.into());
            (st.teleport_used[0], st.teleport_used[1]) = (true, joined);
            let from: Vec<[f64; 3]> = (0..if joined { 2 } else { 1 }).flat_map(|u: usize| st.positions[u].clone()).collect();
            let at = from.iter().map(|p| [p[0] + (4.0 + hop) * IN2M, p[1], p[2]]).collect();
            let trails = from.iter().map(|p| vec![[p[0], p[2]], [p[0] + 4.0 * IN2M, p[2]]]).collect();
            let mut t = vec![Input::Begin];
            if exited { t.push(Input::Exited); }
            t.push(Input::Placed { at, trails, pose: None, free: false });
            t.push(Input::Intent { kind: RUSH, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None });
            let answer = step_activation(&statics, &st, "a", &open_ground(), seams(epoch), &t, true);
            let off = matches!(&answer, ActStep::Refused { reason, .. } if reason == "trail does not match the placed model");
            assert_eq!((off, matches!(answer, ActStep::Done { .. })), (!ok, ok), "{system}, joined {joined}, {rule}, exited {exited}, {hop} inches at {epoch}: {answer:?}");
        }
    }
}

/// Both were set down, then the squad fell: the Hero who acts for the unit places himself once more, and his old mark excuses no trail.
#[test]
fn a_surviving_hero_starts_afresh() {
    let on = |marks: [bool; 2], epoch: u32| {
        let (mut st, statics) = unit(["Ethereal"; 2], epoch);
        st.positions[0].clear();
        (st.alive[0], st.wounds[0], st.teleport_used[0], st.teleport_used[1]) = (0, vec![], marks[0], marks[1]);
        (st, statics)
    };
    let game = on([false, true], NEW);
    let (after, lines) = set_down(&game, HOLD, 1, [3.0, 0.0], &[], NEW);
    assert_eq!((went(&game.0, &after), lines.len(), marked(&game.0, &after)), ([0.0, 3.0], 1, vec!["a".to_string()]), "{lines:?}");
    assert!(!after.teleport_used[1], "the unit bears the mark, as for every Hero who is left alone");
    // named or not named: nobody is set down for the fallen squad or for a stranger
    for (who, goes) in [(vec!["ah"], true), (vec!["a"], false), (vec!["b"], false), (vec!["ah", "a"], false)] {
        let (after, lines) = set_down(&game, HOLD, 1, [3.0, 0.0], &who, NEW);
        assert_eq!((went(&game.0, &after)[1] > 0.0, lines[0].ends_with("not everybody named for it may use it now")), (goes, !goes), "named {who:?}: {lines:?}");
    }
    for (marks, epoch, ok) in [([false, true], NEW, false), ([true, false], NEW, true), ([true, true], NEW, true), ([false, true], NEW - 1, true)] {
        let (st, statics) = on(marks, epoch);
        let p = st.positions[1][0];
        let drop = Drop { mode: ADVANCE, placed: vec![[p[0] + 5.0 * IN2M, p[1], p[2]]], trails: vec![vec![[p[0], p[2]], [p[0] + 4.0 * IN2M, p[2]]]], ..Default::default() };
        let answer = check_move(&statics, &st, 0, seams(epoch), &open_ground(), &drop, true);
        assert_eq!(matches!(answer, Check::Ok { .. }), ok, "{marks:?} at {epoch}: {answer:?}");
    }
}

/// The computer is offered the placement of a Hero who alone has the rule, beside his squad, and takes it. Teleport belongs to a move, so
/// a squad that has only that one stays where it is.
#[test]
fn the_computer_places_the_hero_alone() {
    for (epoch, rules, offered) in [(NEW, ["", "Ethereal"], true), (NEW, ["Teleport", "Ethereal"], true), (NEW - 1, ["", "Ethereal"], false), (NEW, ["", "Teleport"], false), (NEW, ["", ""], false)] {
        let (mut st, statics) = unit(rules, epoch);
        // the marker lies ten inches off, past the squad: six inches on he stands beside its last model
        st.objectives = vec![crate::state::Objective { pos: [4.55 * IN2M, 0.0, -6.8 * IN2M], owner: 0 }];
        let menu = crate::menu::candidates(&st, &open_ground(), &statics, 0);
        let placing: Vec<_> = menu.iter().filter(|c| c.kind == REPOSITION).collect();
        assert_eq!(placing.len(), usize::from(offered), "{rules:?} at {epoch}");
        if !offered { continue; }
        let mut action = buff_action(None);
        action.kind = REPOSITION;
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &open_ground(), seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        let far = went(&st, &after);
        assert!(far[0] == 0.0 && far[1] > 5.9, "{far:?} {:?}", shot.log);
        assert!(crate::mv::step::MoveRules { rules_epoch: epoch }.unit_coherent_now(&after, &open_ground(), 0, true));
        // the marker lies off to the side: the place towards it would leave the squad, so the computer does not pick it
        st.objectives[0].pos = [9.0 * IN2M, 0.0, -2.0 * IN2M];
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &open_ground(), seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        assert_eq!((went(&st, &after), shot.log.iter().filter(|l| l.contains("keeps its position")).count()), ([0.0; 2], 0), "{:?}", shot.log);
    }
}
