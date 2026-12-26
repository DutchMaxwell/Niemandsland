//! Only a block's two front rows strike (AoF: Regiments Advanced Rules v3.6.1, Who Can Strike and Determine Attacks;
//! spec RG-17), behind `PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE`. 25 mm bases, the charger in front contact with a rank of
//! five, so every model of its three ranks is within the old 3" reach.
use super::charge_reach::{facing_off, BASE_M};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE as STRIKE;
use crate::unit::UnitStatic;

/// Unit 0 as a `system` block of `n` models, five wide, facing the five-model target (unit 1) in contact; every model
/// with a one-attack weapon.
fn fight(system: &str, n: usize) -> (State, Vec<UnitStatic>) {
    let half = |ranks: f64| ranks * BASE_M / 2.0;
    let mut st = facing_off(5, n, 5, [0.0, (half(1.0) + half(n.div_ceil(5) as f64)) / IN2M], 180.0);
    let mut list = st.profiles.list.clone();
    list[0].game_system = system.into();
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let radii = (0..4).map(|u| vec![BASE_M / 2.0; st.positions[u].len()]).collect();
    st.radii = Rc::new(radii);
    (st.alive, st.wounds[0], st.wounds[1]) = (vec![n as i64, 5, 0, 0], vec![1; n], vec![1; 5]);
    let mut statics: Vec<UnitStatic> = ["a", "b", "h", "d"].iter().map(|name| UnitStatic { name: (*name).into(), ..Default::default() }).collect();
    for (u, models) in [(0, n as i64), (1, 5), (2, 1)] {
        statics[u] = UnitStatic { name: statics[u].name.clone(), model_count: models, wounds_max: vec![1; models as usize], melee: vec![gun("CCW", models, 0)], ..Default::default() };
        (statics[u].ctx.quality, statics[u].ctx.defense, statics[u].ctx.tough) = (4, 4, 1);
    }
    (st, statics)
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, ..Seams::default() }
}

/// The models of unit `u` that strike in unit 0's melee against unit 1 at `epoch`.
fn strikers(st: &State, statics: &[UnitStatic], u: usize, epoch: u32) -> i64 {
    melee_parts(statics, st, 0, 1, seams(epoch)).iter().filter(|(m, ..)| *m == u).map(|(_, sc, _)| sc.strikers).sum()
}

#[test]
fn only_the_two_front_rows_strike_from_the_epoch() {
    for (n, front) in [(10, 10), (15, 10), (7, 7)] {
        let (st, statics) = fight("aofr", n);
        assert_eq!(strikers(&st, &statics, 0, STRIKE), front, "{n} models");
        assert_eq!(strikers(&st, &statics, 0, STRIKE - 1), n as i64, "{n} models, one epoch below: all within reach");
    }
    let (st, statics) = fight("gf", 15);
    assert_eq!(strikers(&st, &statics, 0, STRIKE), 15, "no block in another system");
}

/// The expected value prices the same strikers as the dice.
#[test]
fn the_expected_value_counts_the_front_rows_too() {
    let priced = |epoch: u32| {
        let (st, statics) = fight("aofr", 15);
        let mut sc = Scratch::default();
        member_profiles_of(&statics, &st, 0, true, 0.0, seams(epoch), &mut sc);
        sc.attacks.iter().sum::<i64>()
    };
    assert_eq!((priced(STRIKE - 1), priced(STRIKE)), (15, 10));
}

/// A fitting joined Hero takes a front-row slot and strikes; the host's models fill the rest of both rows.
#[test]
fn a_fitting_hero_takes_one_of_the_front_row_places() {
    let (mut st, statics) = fight("aofr", 10);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    st.positions[2] = vec![st.positions[0][0]];
    Rc::make_mut(&mut st.radii)[2] = vec![BASE_M / 2.0];
    (st.alive[2], st.wounds[2]) = (1, vec![1]);
    assert_eq!((strikers(&st, &statics, 0, STRIKE), strikers(&st, &statics, 2, STRIKE)), (9, 1));
}

/// A joined Hero whose base does not fit stands beside the block and strikes like a front-row model: the book takes it
/// out of the melee result count only (Heroes & Units with Mixed Base Sizes).
#[test]
fn a_hero_beside_the_block_strikes_as_one_front_row_model() {
    let (mut st, statics) = fight("aofr", 10);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    let mut list = st.profiles.list.clone();
    let k = list.len();
    list.push(list[st.roster.profile[2]].clone());
    (list[k].base_w_mm, list[k].base_d_mm) = (32.0, 32.0);   // no whole number of 25 mm bases: it cannot stand in the block
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let r = &*st.roster;
    let mut profile = r.profile.clone();
    profile[2] = k;
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile });
    let mut statics = statics;
    let hero = statics[2].clone();
    statics.resize(k + 1, hero.clone());
    statics[k] = hero;
    st.positions[2] = vec![st.positions[0][0]];
    Rc::make_mut(&mut st.radii)[2] = vec![0.016];
    (st.alive[2], st.wounds[2]) = (1, vec![1]);
    assert!(!crate::regiment::hero_fits(&st, 0, 2), "the fixture's Hero does not fit");
    assert_eq!((strikers(&st, &statics, 0, STRIKE), strikers(&st, &statics, 2, STRIKE)), (10, 1));
}

/// Rules-must-log: the strike names how many of the unit's models strike when not all do.
#[test]
fn the_battle_log_names_the_front_rows() {
    let lines = |n: usize, epoch: u32| {
        let (mut st, statics) = fight("aofr", n);
        let (mut tray, mut shot) = (Tray::seeded(3), ShootResult::default());
        strike_phase_closest(&statics, &mut st, 0, 1, true, 1.0, &ChargeClosest::uniform(false), seams(epoch), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        shot.log.into_iter().filter(|l| l.starts_with("Front rows: ") || l.starts_with("Who Can Strike")).collect::<Vec<_>>()
    };
    // Only the front-rows line: the reach line would claim a reach count the front rows replaced.
    assert_eq!(lines(15, STRIKE), ["Front rows: 10 of 15 a models strike"]);
    assert!(lines(10, STRIKE).is_empty(), "all ten strike: nothing to say");
    assert!(lines(15, STRIKE - 1).is_empty(), "one epoch below");
}
