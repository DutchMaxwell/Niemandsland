//! `PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE` (AoF: Regiments): Hit & Run after a melee, "may move by up to 3"" (army books v3.6.1). The player
//! of a block is asked, and the block moves in any direction with its facing kept: "Units may only pivot if it's explicitly stated"
//! (AoF: Regiments Advanced Rules v3.6.1, p.8).
use super::owner_step::{pose, standing, went};
use super::*;
use crate::acts::PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE as NEW;
use crate::terrain::Terrain;

const ID: &str = "post_melee:a:step";

/// The step of "a" (ten models in two ranks, as in `standing`) after a melee with "b", whose player answers `answer`. `rule` names the step
/// and its inches, `strikes`: one model of "c" stands 5.5" beside the block, and the models of "a" have Retreating Strike; `faces` = the dice
/// that follow.
fn step(epoch: u32, t: &Terrain, rule: (&str, f32), strikes: bool, answer: &str, faces: Vec<Vec<u8>>) -> (State, Tray) {
    step_of(epoch, t, rule, strikes, answer, faces, |_, _| ())
}

/// The same after `change` of the board and the units.
fn step_of(epoch: u32, t: &Terrain, (rule, band): (&str, f32), strikes: bool, answer: &str, faces: Vec<Vec<u8>>,
           change: impl Fn(&mut State, &mut [UnitStatic])) -> (State, Tray) {
    let mut us = UnitStatic { name: "a".into(), model_count: 10, wounds_max: vec![1; 10], hit_and_run_active: true, hit_and_run_rule: rule.into(),
        hit_and_run_move_in: band, ..UnitStatic::default() };
    let (mut st, mut tray, mut shot) = (standing(10), Tray::supplied(faces), ShootResult::default());
    if strikes {
        us.retreating_strikes = strike();
        (st.regiment[2], st.positions[2], st.alive[2], st.wounds[2]) = (None, vec![[8.5 * IN2M, 0.0, 0.05]], 1, vec![30]);
    }
    let mut all = vec![us; 4];
    st.command_epoch = epoch;
    change(&mut st, &mut all);
    tray.offer_free(ID.into(), Some(answer.into()));
    step_after_melee(&all, &mut st, (1, 0), seams(epoch), Cover::Board(t), (&mut tray, &mut shot), true);
    (st, tray)
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, ..Seams::default() }
}

fn strike() -> Vec<crate::unit::RetreatingStrikeSpec> {
    vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 1, trigger: "post_melee_move".into() }]
}

fn flat() -> Terrain {
    crate::mv::step::tests::board(vec![])
}

fn said(tray: &Tray) -> Vec<String> {
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

fn question(tray: &Tray) -> &crate::dice::FreeChoice {
    tray.feed().unwrap().free_choices.iter().find(|c| c.id == ID).unwrap()
}

#[test]
fn the_player_moves_the_block_in_any_direction_and_it_keeps_its_facing() {
    for (rule, band) in [("Hit & Run", 3.0), ("Enhanced Harassing", 6.0)] {
        for (x, z) in [(f64::from(band), 0.0), (0.0, f64::from(band)), (0.0, -2.0), (-1.5, 1.5), (0.0, 0.0)] {
            let (st, tray) = step(NEW, &flat(), (rule, band), false, &pose(0.0, x, z).unwrap(), Vec::new());
            let moved = (x, z) != (0.0, 0.0);
            assert_eq!(went(&st), [0.0, x, z], "{rule}: {:?}", question(&tray).bad);
            assert_eq!(question(&tray).hints, [band.to_string(), "step".into(), rule.into(), "block".into()]);
            assert_eq!((st.hit_and_run_round[0] == st.round, st.moved_round[0] == st.round), (moved, moved), "{rule} {x} {z}");
            assert_eq!(said(&tray), [if moved { format!("{rule}: a steps up to {band}\" out of the melee") } else { format!("{rule}: a stays put") }]);
            let last = tray.landings_upto(usize::MAX).into_iter().rfind(|l| l.unit == 0).unwrap();
            assert_eq!((last.pose, &last.moved_to), (st.regiment[0], &st.positions[0]), "the table hears where the whole block stands");
        }
    }
}

#[test]
fn what_is_no_step_of_the_rule_is_refused_and_the_block_stands() {
    for (answer, why) in [
        (pose(90.0, 0.0, 0.0), "does not turn it"),
        (pose(20.0, 1.0, 0.0), "does not turn it"),
        (pose(0.0, 0.0, 3.2), "the Hit & Run allowance is 3.0\""),
        (Some("0:0.1,0,0.1".into()), "is no place for a block"),
    ] {
        for strikes in [false, true] {
            let (st, tray) = step(NEW, &flat(), ("Hit & Run", 3.0), strikes, answer.as_ref().unwrap(), vec![vec![6; 10]]);
            assert!(question(&tray).bad.as_ref().is_some_and(|b| b.contains(why)), "{answer:?}: {:?}", question(&tray).bad);
            assert_eq!((went(&st), [st.hit_and_run_round[0], st.retreating_strike_round[0]].map(|r| r == st.round)), ([0.0; 3], [false; 2]), "{answer:?}");
            assert_eq!((said(&tray), st.wounds[2].iter().sum::<i64>()), (Vec::new(), if strikes { 30 } else { 10 }), "{answer:?}: no strike");
        }
    }
}

/// A drop the table does not count (0.1") is no step: nothing is spent. A longer one is, with the test of the ground it stands on.
#[test]
fn a_block_that_hardly_moves_stays() {
    for (x, stays) in [(0.015, true), (0.1, true), (-0.1, true), (0.11, false), (-0.2, false)] {
        let mut faces = vec![6; 10];
        faces[0] = 1;
        let (st, tray) = step(NEW, &crate::mv::step::tests::dangerous_board(), ("Hit & Run", 3.0), false, &pose(0.0, x, 0.0).unwrap(), vec![faces]);
        assert_eq!((st.alive[0], st.hit_and_run_round[0] == st.round, st.moved_round[0] == st.round), if stays { (10, false, false) } else { (9, true, true) }, "{x}");
        assert_eq!(said(&tray).contains(&"Hit & Run: a stays put".to_string()), stays, "{x}: {:?}", said(&tray));
    }
}

/// One epoch below, nobody is asked: the line tells the player to move the block by hand.
#[test]
fn one_epoch_below_the_step_stays_in_the_players_hand() {
    let (st, tray) = step(NEW - 1, &flat(), ("Hit & Run", 3.0), false, "", Vec::new());
    assert_eq!((went(&st), question(&tray).reached.is_none()), ([0.0; 3], true));
    assert_eq!(said(&tray), ["Hit & Run: a may step up to 3\" out of the melee - its player moves it"]);
}

/// A step over Dangerous ground tests the unit. The block's new place reaches the table before the wound that names a spot in it.
#[test]
fn a_step_tests_dangerous_ground_after_the_new_place_is_shown() {
    let mut faces = vec![6; 10];
    faces[0] = 1;
    let (st, tray) = step(NEW, &crate::mv::step::tests::dangerous_board(), ("Hit & Run", 3.0), false, &pose(0.0, 2.0, 0.0).unwrap(), vec![faces]);
    let landings = tray.landings_upto(usize::MAX);
    assert_eq!((st.alive[0], crate::landing::wounds_name_their_spots(&standing(10), &landings)), (9, 1), "{landings:#?}");
}

/// Retreating Strike: the question names its reach before the word for a block, and the block strikes from where it now stands.
#[test]
fn a_block_strikes_from_the_place_it_steps_to() {
    for (x, hits) in [(3.0, true), (1.0, false)] {
        let (st, tray) = step(NEW, &flat(), ("Hit & Run", 3.0), true, &pose(0.0, x, 0.0).unwrap(), vec![vec![6; 10]]);
        assert_eq!(question(&tray).hints, ["3", "step", "Hit & Run", "3", "block"]);
        assert_eq!((went(&st), st.wounds[2][0]), ([0.0, x, 0.0], if hits { 20 } else { 30 }), "{:?}", said(&tray));
        let landed: Vec<_> = tray.landings_upto(usize::MAX).into_iter().filter(|l| l.unit == 0 && !l.moved_to.is_empty()).collect();
        assert_eq!(landed.last().unwrap().pose, st.regiment[0]);
        assert!(said(&tray)[0].starts_with("Hit & Run: a steps up to 3\"") && said(&tray)[1].starts_with("Retreating Strike:"), "{:?}", said(&tray));
    }
}

/// "c" as a block of ten whose nearest corner is 50 mm to the side of and 50 mm ahead of that of "a", once "a" has gone `x` inches: 2.8"
/// between the bases, 3.2" between the discs that fit into them.
fn corner(st: &mut State, x: f64) {
    let a = crate::regiment::block(st, 0).unwrap().centre;
    (st.alive[2], st.wounds[2]) = (10, vec![1; 10]);
    super::charge_align::put(st, 2, a[0] / IN2M + x + 0.175 / IN2M, (a[2] + 0.100) / IN2M, 0.0);
}

#[test]
fn a_strike_reaches_from_corner_to_corner() {
    let (st, tray) = step_of(NEW, &flat(), ("Hit & Run", 3.0), true, &pose(0.0, 3.0, 0.0).unwrap(), vec![vec![6; 10]], |st, _| corner(st, 3.0));
    assert_eq!((went(&st), st.retreating_strike_round[0] == st.round, st.alive[2]), ([0.0, 3.0, 0.0], true, 0), "{:?}", said(&tray));
    // the strike without a question measures the same way: not one epoch below, and not in the other games
    for (system, epoch, hits) in [("aofr", NEW, true), ("aofr", NEW - 1, false), ("aof", NEW, false)] {
        let mut st = standing(10);
        corner(&mut st, 0.0);
        let mut list = st.profiles.list.clone();
        list.iter_mut().for_each(|p| p.game_system = system.into());
        (st.profiles, st.command_epoch) = (Rc::new(Profiles { list, index: Default::default() }), epoch);
        let us = UnitStatic { name: "a".into(), model_count: 10, wounds_max: vec![1; 10], retreating_strikes: strike(), ..UnitStatic::default() };
        tray_retreating_strike(&vec![us; 4], &mut st, 0, seams(epoch), &mut Tray::supplied(vec![vec![6; 10]]), &mut ShootResult::default());
        assert_eq!(st.alive[2] == 0, hits, "{system} at {epoch}");
    }
}

/// A Hero beside the block belongs to it, whoever's he is: with him 2" away the strike reaches, the blocks alone are over 4" apart.
#[test]
fn a_hero_beside_a_block_is_measured_too() {
    for host in [0, 2] {
        let (st, tray) = step_of(NEW, &flat(), ("Hit & Run", 3.0), true, &pose(0.0, 1.0, 0.0).unwrap(), vec![vec![6; if host == 0 { 1 } else { 10 }]], |st, all| {
            let a = crate::regiment::block(st, 0).unwrap().centre;
            super::charge_align::put(st, 2, a[0] / IN2M + 1.0 + 2.0 + 0.185 / IN2M, a[2] / IN2M, 0.0);
            (st.alive[2], st.wounds[2]) = (10, vec![1; 10]);
            let (from, side) = if host == 0 { (a, 0.0925) } else { (crate::regiment::block(st, 2).unwrap().centre, -0.0925) };
            super::own_base(st, &[3], 0.060); // no whole number of 25 mm bases: he stands beside the block
            Rc::make_mut(&mut st.radii)[3] = vec![0.030];
            (st.regiment[3], st.positions[3], st.alive[3], st.wounds[3], st.player[3]) = (None, vec![[from[0] + side, 0.0, from[2]]], 1, vec![3], st.player[host]);
            (Rc::make_mut(&mut st.attached)[host], Rc::make_mut(&mut st.attached_to)[3]) = (vec![3], Some(host));
            if host == 0 { all[0].retreating_strikes.clear(); }
        });
        let who = if host == 0 { 3 } else { 0 };
        assert_eq!((went(&st), st.retreating_strike_round[who] == st.round), ([0.0, 1.0, 0.0], true), "Hero of {host}: {:?} {:?}", said(&tray), question(&tray).bad);
    }
}

/// The charged block's player is asked in a whole charge too, after the charger has stepped back; one epoch below the line is all.
#[test]
fn the_player_of_a_charged_block_is_asked() {
    use super::charge_align::{duel, fight_asking};
    let after = |epoch, option: &str| {
        let ask = crate::activation::Input::Choice { id: "post_melee:b:step".into(), option: option.into() };
        fight_asking(duel("aofr", 0.0, 8.0, 180.0), epoch, &["Hit & Run"], None, Some(ask), |_, _| 1)
    };
    let (_, log) = after(NEW, "stay");
    assert!(log.contains(&"Hit & Run: b stays put".to_string()), "{log:#?}");
    let (_, log) = after(NEW - 1, "stay");
    assert!(log.contains(&"Hit & Run: b may step up to 3\" out of the melee - its player moves it".to_string()), "{log:#?}");
}
