//! The step after an attack in a joined unit (army books v3.6.1: Hit & Run, Guerrilla, Harassing, Hit & Run Shooter, Hit & Run Fighter;
//! GF / AoF Core Rules v3.6.1 p. 2, Hero): each bearer has his own after he fired himself. The step out of a melee is in
//! `activation_charger_step`.
use super::joined_allowance::{joined, seams};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;

/// Squad "a" (two models) and Hero "ah" of the Dark Elves with these rules; who has a gun; the enemy 12" away.
pub(super) fn unit(rules: [&[&str]; 2], guns: [bool; 2], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = joined("aof", "dark_elves", rules[0], rules[1], epoch);
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.faction_folder = "dark_elves".into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.positions[2] = [0.0, 2.1, 4.2].map(|z| [12.0 * IN2M, 0.0, z * IN2M]).to_vec();
    for u in [0, 1] {
        let s = &mut statics[u];
        s.shoot = if guns[u] { vec![gun("Rifle", 1, 24)] } else { vec![] };
        s.ctx.quality = 4;
        s.hit_and_run_active = rules[u].iter().any(|r| ["Hit & Run", "Guerrilla", "Harassing"].contains(r));
        s.hit_and_run_shooter_active = rules[u].contains(&"Hit & Run Shooter");
        s.hit_and_run_fighter_active = rules[u].contains(&"Hit & Run Fighter");
        if let Some(r) = rules[u].iter().find(|r| r.starts_with("Enhanced")) { (s.hit_and_run_rule, s.hit_and_run_move_in) = (r.to_string(), 6.0); }
    }
    (st, statics)
}

/// The computer holds and fires, every die a 1.
fn volley_of((st, statics): &(State, Vec<UnitStatic>), action: &Action, epoch: u32) -> (State, ShootResult) {
    resolve_stochastic_tray_on_board(statics, st, action, &super::lent_moves::open_ground(), seams(epoch),
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap()
}

fn volley(game: &(State, Vec<UnitStatic>), epoch: u32) -> (State, ShootResult) { volley_of(game, &buff_action(Some("b")), epoch) }

pub(super) fn marks(st: &State) -> [bool; 2] { [0, 1].map(|u| st.fired_round[u] == st.round) }

/// The squad falls.
fn fall(st: &mut State) { (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]); }

/// Who of squad and Hero has fired after that volley.
fn shot(game: &(State, Vec<UnitStatic>), epoch: u32) -> [bool; 2] { marks(&volley(game, epoch).0) }

#[test]
fn a_member_has_fired_when_he_used_a_weapon_himself() {
    for guns in [[true, false], [false, true], [true, true]] {
        assert_eq!(shot(&unit([&[], &[]], guns, NEW), NEW), guns, "a miss counts");
        assert_eq!(shot(&unit([&[], &[]], guns, NEW - 1), NEW - 1), [false, false], "older games keep no mark");
    }
    let (mut st, statics) = unit([&[], &[]], [true, true], NEW);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    assert_eq!(shot(&(st, statics), NEW), [false, false], "nor does a unit without a Hero");
}

/// The attack is the die that is rolled: not a weapon the volley drops at its last look at the range, nor a shot at another target forgotten.
#[test]
fn a_shot_is_a_rolled_attack() {
    for who in [0, 1] {
        let (mut st, mut statics) = unit([&[], &[]], [true, true], NEW);
        statics[who].shoot = vec![gun("Pistol", 1, 13)];
        assert_eq!(shot(&(st.clone(), statics.clone()), NEW), [true, true], "both reach 12\"");
        let foe = &mut statics[2].ctx;
        (foe.ranged_shrouding, foe.ranged_shroud_penalty_in, foe.ranged_shroud_floor_in) = (true, 6.0, 6.0);
        assert_eq!(shot(&(st.clone(), statics.clone()), NEW), [0, 1].map(|u| u != who), "six inches shorter, the pistol does not fire");
        // each at a target of his own: both have fired
        (statics[who].shoot, statics[2].ctx.ranged_shrouding) = (vec![gun("Rifle", 1, 24)], false);
        (st.positions[3], st.wounds[3], st.alive[3]) = (vec![[12.0 * IN2M, 0.0, -6.0 * IN2M]], vec![1], 1);
        Rc::make_mut(&mut st.radii)[3] = vec![0.5 * IN2M];
        let split = Some(vec![split_shot("a", "Rifle", ["b", "bh"][who]), split_shot("ah", "Rifle", ["bh", "b"][who])]);
        assert_eq!(marks(&volley_of(&(st, statics), &Action { split, ..buff_action(Some("b")) }, NEW).0), [true, true]);
    }
}

/// The record is that of the last volley: a unit that is activated again starts anew.
#[test]
fn a_new_volley_begins_with_an_empty_record() {
    let mut game = unit([&[], &[]], [false, true], NEW);
    game.0 = volley(&game, NEW).0;
    assert_eq!(marks(&game.0), [false, true]);
    game.1.swap(0, 1);
    game.1.iter_mut().zip(["a", "ah"]).for_each(|(s, n)| s.name = n.into());
    let next = volley(&game, NEW).0;
    assert_eq!(marks(&next), [true, false]);
    let told = crate::activation::delta_of(&game.0, &next);
    let row = told.iter().find(|row| row.key == "ah").unwrap();
    assert!(row.stamps.contains(&("fired_round", -1)), "the table hears that the Hero's shot is over: {:?}", row.stamps);
}

/// An activation in which nobody fires is no new volley: after a lost connection the End of a unit that has shot is run like that.
#[test]
fn an_end_without_an_attack_keeps_who_fired() {
    for guns in [[true, false], [false, true]] {
        let game = unit([&[], &[]], guns, NEW);
        let after = (volley(&game, NEW).0, game.1);
        let ended = volley_of(&after, &buff_action(None), NEW).0;
        assert_eq!(marks(&ended), guns);
        assert!(crate::activation::delta_of(&after.0, &ended).iter().all(|row| row.stamps.iter().all(|(k, v)| *k != "fired_round" || *v != -1)));
    }
}

/// Who fired is settled by the volley, whoever falls to his own weapon in it or has fallen before.
#[test]
fn a_shot_stays_with_him_who_fired() {
    for guns in [[true, false], [false, true], [true, true]] {
        for hurt in [0, 1] {
            let (st, mut statics) = unit([&[], &[]], guns, NEW);
            statics[hurt].shoot.iter_mut().for_each(|p| (p.hazardous, p.attacks) = (true, 2));
            let next = volley(&(st, statics), NEW).0;
            assert_eq!((next.alive[hurt] == 0, marks(&next)), (guns[hurt], guns), "guns {guns:?}, {hurt} hurts himself");
        }
    }
    let (mut st, statics) = unit([&[], &[]], [false, true], NEW);
    fall(&mut st);
    assert_eq!(marks(&volley(&(st, statics), NEW).0), [false, true], "a Hero who is all that is left");
}

/// The table hears of the marks like of every other, and nothing at all below 249.
#[test]
fn the_core_reports_the_shots_it_wrote_down() {
    let told = |guns: [bool; 2], epoch: u32| {
        let game = unit([&[], &[]], guns, epoch);
        let rows = crate::activation::delta_of(&game.0, &volley(&game, epoch).0);
        assert!(epoch < NEW || !rows.is_empty());
        rows.iter().flat_map(|row| row.stamps.iter().filter(|(k, _)| *k == "fired_round").map(|(_, v)| (row.key.clone(), *v == game.0.round))).collect::<Vec<_>>()
    };
    let (squad, hero) = (("a".to_string(), true), ("ah".to_string(), true));
    assert_eq!(told([true, true], NEW), [squad.clone(), hero.clone()]);
    assert_eq!((told([true, false], NEW), told([false, true], NEW)), (vec![squad], vec![hero]));
    for epoch in [199, NEW - 1] { assert!(told([true, true], epoch).is_empty(), "{epoch}"); }
}

/// How far squad and Hero went after that volley, who has fired, whose use is spent, the lines about the step.
fn fired(game: &(State, Vec<UnitStatic>), epoch: u32) -> ([f64; 2], [bool; 2], [bool; 2], Vec<String>) {
    let (st, (next, shot)) = (&game.0, volley(game, epoch));
    let far = |u: usize| st.positions[u].iter().zip(&next.positions[u]).map(|(a, b)| (b[0] - a[0]).hypot(b[2] - a[2]) / IN2M).fold(0.0, f64::max);
    let lines = shot.log.iter().filter(|l| l.contains("steps up to") || l.contains("stays put")).cloned().collect();
    ([far(0), far(1)], marks(&next), [0, 1].map(|u| next.hit_and_run_round[u] == st.round), lines)
}

const ALL: &str = "stays put - the computer steps only when all its models may";

#[test]
fn the_computer_steps_when_all_its_models_may() {
    let run: &[&str] = &["Harassing"];
    for (rules, guns, line) in [([run, run], [true, true], Some("Harassing: a steps up to 3\" after its attack".to_string())),
        ([&["Harassing", "Enhanced Harassing"], run], [true, true], Some("Enhanced Harassing / Harassing: a steps up to 3\" after its attack".into())),
        ([run, &["Hit & Run Shooter"]], [true, true], Some("Harassing / Hit & Run Shooter: a steps up to 3\" after its attack".into()))] {
        let (far, _, used, lines) = fired(&unit(rules, guns, NEW), NEW);
        assert!(far.iter().all(|f| (f - 3.0).abs() < 0.05), "{rules:?}: {far:?}");
        assert_eq!((used, lines), ([true, true], line.into_iter().collect()), "{rules:?}");
    }
    for (rules, guns, line) in [([run, run], [true, false], Some(format!("Harassing: a {ALL}"))), ([run, run], [false, true], Some(format!("Harassing: a {ALL}"))),
        ([run, &[]], [true, true], Some(format!("Harassing: a {ALL}"))), ([&[], run], [true, true], Some(format!("Harassing: a {ALL}"))),
        // the Enhanced form counts for its bearer only while most of the models have the rule it enhances
        ([&[], &["Harassing", "Enhanced Harassing"]], [true, true], Some(format!("Harassing: a {ALL}"))),
        ([run, &["Hit & Run Fighter"]], [true, true], Some(format!("Harassing: a {ALL}"))), ([run, &[]], [false, true], None), ([&[], run], [true, false], None)] {
        let (far, _, used, lines) = fired(&unit(rules, guns, NEW), NEW);
        assert_eq!((far, used, lines), ([0.0, 0.0], [false, false], line.into_iter().collect()), "{rules:?}, guns {guns:?}");
    }
    // one member has used his step this round already
    let mut on = unit([run, run], [true, true], NEW);
    on.0.hit_and_run_round[1] = on.0.round;
    assert_eq!(fired(&on, NEW).3, [format!("Harassing: a {ALL}")]);
    // one epoch below the squad's volley was everybody's, and a part without the rule named that as the reason
    assert_eq!(fired(&unit([run, run], [true, false], NEW - 1), NEW - 1).2, [true, false]);
    assert_eq!(fired(&unit([run, &[]], [true, true], NEW - 1), NEW - 1).3, ["Hit & Run: a stays put - not every model in the unit has the rule"]);
}

/// A Hero who is left when his squad falls to its own weapon steps after his own shot, and only his use is spent.
#[test]
fn a_survivor_steps_after_his_own_shot() {
    let run: &[&str] = &["Harassing"];
    for (guns, far) in [([true, true], 3.0), ([true, false], 0.0)] {
        let mut game = unit([run, run], guns, NEW);
        game.1[0].shoot.iter_mut().for_each(|p| (p.hazardous, p.attacks) = (true, 2));
        let (went, shots, used, lines) = fired(&game, NEW);
        assert!((went[1] - far).abs() < 0.05 && shots == guns, "{guns:?}: {went:?}");
        assert_eq!((used, lines.len()), ([false, guns[1]], usize::from(guns[1])), "{guns:?}: {lines:?}");
    }
}

/// The player's drag of one member after the volley: the rule it goes by, or the reason it is refused.
fn drag(rules: [&[&str]; 2], shot: [bool; 2], who: usize, inches: f64, change: impl Fn(&mut State)) -> Result<String, String> {
    let (mut st, _) = unit(rules, [true, true], NEW);
    for u in [0, 1] { if shot[u] { st.fired_round[u] = st.round; } }
    change(&mut st);
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(NEW);
    let a = hit_and_run_proposal(&mut reg, &st, who, NEW, inches, st.round, false);
    assert!(a.each && a.note.is_empty() != a.log.contains("did not fire"), "{}", a.note);
    if a.refused { Err(a.log) } else { assert_eq!(a.hit_and_run_round, st.round); Ok(a.rule) }
}

#[test]
fn each_member_is_dragged_by_his_own_rule() {
    let (run, more): (&[&str], &[&str]) = (&["Harassing"], &["Harassing", "Enhanced Harassing"]);
    let spent = |who: &str| Err(format!("{who} has already shot this round — it cannot move now"));
    let name = |u: usize| unit([&[], &[]], [true, true], NEW).0.profile(u).name.clone();
    let (squad, hero) = (name(0), name(1));
    for who in [0, 1] {
        let of = |mine: &'static [&'static str], other: &'static [&'static str]| if who == 0 { [mine, other] } else { [other, mine] };
        let me = if who == 0 { &squad } else { &hero };
        let only = |u: usize| [0, 1].map(|v| v == u);
        assert_eq!(drag(of(run, &[]), only(who), who, 3.0, |_| {}), Ok("Harassing".into()), "his own shot, his own rule");
        assert_eq!(drag(of(run, &[]), only(who), who, 3.2, |_| {}), spent(me), "past his inches");
        assert_eq!(drag(of(&[], run), [true, true], who, 1.0, |_| {}), spent(me), "the other one's rule");
        assert_eq!(drag(of(run, run), only(1 - who), who, 1.0, |_| {}), Err(format!("{me} did not fire - it has no step after the volley")));
        // the use is his own: the other one's step leaves it, his own spends it, also when his unit has fallen
        assert!(drag(of(run, run), [true, true], who, 3.0, |st| st.hit_and_run_round[1 - who] = st.round).is_ok());
        assert_eq!(drag(of(run, run), [true, true], who, 3.0, |st| st.hit_and_run_round[who] = st.round), spent(me));
        // two of the three models are the squad's: the Enhanced form of the squad counts, the Hero's only when they have the rule as well
        let alone = drag(of(more, &[]), [true, true], who, 6.0, |_| {});
        assert_eq!(alone, if who == 0 { Ok("Enhanced Harassing".into()) } else { spent(me) });
        assert_eq!(drag(of(more, &[]), [true, true], who, 3.0, |_| {}), Ok(if who == 0 { "Enhanced Harassing" } else { "Harassing" }.into()));
        assert_eq!(drag(of(more, run), [true, true], who, 6.0, |_| {}), Ok("Enhanced Harassing".into()));
        assert_eq!(drag(of(run, more), [true, true], who, 6.0, |_| {}), spent(me), "the Enhanced form of the other one");
    }
    let fallen = |st: &mut State| { fall(st); st.hit_and_run_round[0] = st.round; };
    for who in [0, 1] { // the table names the unit or him
        assert_eq!(drag([run, run], [true, true], who, 3.0, fallen), Ok("Harassing".into()), "the use of the fallen squad is not his");
        assert_eq!(drag([run, run], [true, false], who, 3.0, fallen), Err(format!("{hero} did not fire - it has no step after the volley")), "nor its shot");
    }
}

/// The table asks for each member from 249 and is told by name who stays because he did not fire. One epoch below it asks once, for the unit.
#[test]
fn the_table_asks_for_each_member() {
    let ask = |rules: [&[&str]; 2], who: usize, epoch: u32| {
        let (mut st, _) = unit(rules, [true, true], epoch);
        if epoch == NEW { st.fired_round[0] = st.round; }
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        reg.set_rules_epoch(epoch);
        let a = hit_and_run_proposal(&mut reg, &st, who, epoch, 0.1, st.round, false);
        (a.each, a.rule, a.note)
    };
    let run: &[&str] = &["Harassing"];
    let hero = unit([run, run], [true, true], NEW).0.profile(1).name.clone();
    let squad = unit([run, run], [true, true], NEW).0.profile(0).name.clone();
    assert_eq!(ask([run, run], 0, NEW), (true, "Harassing".into(), String::new()));
    assert_eq!(ask([run, run], 1, NEW), (true, String::new(), format!("Harassing: {hero} stays put - it did not fire")));
    assert_eq!(ask([run, &[]], 1, NEW), (true, String::new(), String::new()), "no rule, no line");
    assert_eq!(ask([run, run], 0, NEW - 1), (false, "Harassing".into(), String::new()));
    assert_eq!(ask([run, &[]], 0, NEW - 1), (false, String::new(), format!("Harassing: {squad} stays put - not every model in the unit has the rule")));
}

/// How far an enemy is from the unit (Retreating Strike): the nearest bases of both, joined Heroes among them. One epoch below the squads'.
#[test]
fn the_reach_of_a_strike_is_measured_between_whole_units() {
    let gap = |epoch: u32, hero_near: bool, foe_near: bool| {
        let (mut st, _) = unit([&[], &[]], [true, true], epoch);
        st.command_epoch = epoch;
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![3], vec![]]), Rc::new(vec![None, Some(0), None, Some(2)]));
        let at = |x: f64| vec![[x * IN2M, 0.0, 0.0]];
        (st.positions[0], st.positions[1]) = (at(0.0), at(if hero_near { 2.0 } else { -2.0 }));
        (st.positions[2], st.positions[3]) = (at(10.0), at(if foe_near { 8.0 } else { 12.0 }));
        for u in 0..4 { (st.alive[u], st.wounds[u]) = (1, vec![1]); Rc::make_mut(&mut st.radii)[u] = vec![0.5 * IN2M]; }
        let near: Vec<_> = enemy_gaps(&st, 0).collect();
        assert_eq!(near.len(), 1, "one enemy unit");
        near[0].1.round()
    };
    for (hero, foe, want) in [(false, false, 9.0), (true, false, 7.0), (false, true, 7.0), (true, true, 5.0)] {
        assert_eq!((gap(NEW, hero, foe), gap(NEW - 1, hero, foe)), (want, 9.0), "Hero nearer: {hero}, the enemy's: {foe}");
    }
}
