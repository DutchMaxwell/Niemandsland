//! The step after an attack in a joined unit (army books v3.6.1: Hit & Run, Guerrilla, Harassing, Hit & Run Shooter, Hit & Run Fighter;
//! GF / AoF Core Rules v3.6.1 p. 2, Hero): each bearer has his own after he fired himself. The step out of a melee is in
//! `activation_charger_step`.
use super::joined_allowance::{joined, seams};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES as NEW;

/// Squad "a" (two models) and Hero "ah" of the Dark Elves with these rules; who has a gun; the enemy 12" away.
fn unit(rules: [&[&str]; 2], guns: [bool; 2], epoch: u32) -> (State, Vec<UnitStatic>) {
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

fn marks(st: &State) -> [bool; 2] { [0, 1].map(|u| st.fired_round[u] == st.round) }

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

/// A record that brings the mark is read from 249 in the two big games only; elsewhere nothing of it comes back to the table.
#[test]
fn a_mark_in_a_record_is_read_where_the_core_writes_it() {
    let ledger: crate::io::PlainLedger = serde_json::from_str(r#"{"fired_round": 1}"#).unwrap();
    for (epoch, system, read) in [(NEW, "gf", true), (NEW, "aof", true), (NEW, "gff", false), (NEW - 1, "gf", false), (199, "aof", false)] {
        let (mut st, _) = unit([&[], &[]], [true, true], epoch);
        Rc::get_mut(&mut st.profiles).unwrap().list.iter_mut().for_each(|p| p.game_system = system.into());
        crate::io::fold_ledger(&mut st, 0, &ledger, epoch, 1, false, -1);
        let mut after = st.clone();
        after.shaken[0] = !st.shaken[0];
        let rows = crate::activation::delta_of(&st, &after);
        let sent: Vec<_> = rows.iter().flat_map(|row| row.stamps.iter()).filter(|(k, _)| *k == "fired_round").map(|(_, v)| *v).collect();
        assert_eq!((rows.len(), sent), (1, if read { vec![1] } else { vec![] }), "{system} at {epoch}");
    }
}
