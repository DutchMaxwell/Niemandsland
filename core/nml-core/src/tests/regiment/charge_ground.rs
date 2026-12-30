//! `PENDING_EPOCH_AOFR_CHARGE_ALIGN`: a block's charge reads the ground it charges over, as the block's drop and its plain
//! move do (`regiment_terrain::block_terrain`; AoF: Regiments Advanced Rules v3.6.1, General Movement and Terrain): no wall
//! crossed, no base off the table, no rest on impassable ground, at most 6" through Difficult ground. A way or a flush
//! place the ground forbids is skipped and the search goes on. Inches; 25 mm bases, five wide, the target faces +z.
use super::block_move::piece_board;
use super::charge_reach::{facing_off, put, BASE_IN, BASE_M, TOUCH_IN};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN as NEW;
use crate::mv::block::block_charge;
use crate::mv::step::Landing;
use crate::regiment::Arc;
use crate::terrain::{Terrain, FOREST};

/// Half the 4 ft board.
pub(super) const EDGE_IN: f64 = 24.0;
/// How far a resting base may reach into a wall's line and still only touch it (`mv::legal::TOUCH_IN`, 2.5 mm).
const REST_TOUCH_IN: f64 = 0.0025 / IN2M;

pub(super) fn charge(st: &State, t: &Terrain) -> Result<Landing, String> { charge_after(st, t, 0.0, NEW) }

/// The same after `rolled` inches at the start of the activation.
fn charge_after(st: &State, t: &Terrain, rolled: f64, epoch: u32) -> Result<Landing, String> {
    let mut st = st.clone();
    st.radii = Rc::new(st.positions.iter().map(|p| vec![BASE_M / 2.0; p.len()]).collect());
    st.walk_start = rolled.into();
    block_charge(&st, t, 0, 1, 12.0 + rolled, epoch).expect("a block")
}

fn wall(z: f64, [from, to]: [f64; 2]) -> Terrain {
    piece_board(0, &[], &[[[from * IN2M, z * IN2M], [to * IN2M, z * IN2M]]], &[])
}

/// Every straight leg a host model walks: its two ends from the middle of the board (a trail counts from its corner) and how
/// far its turned base reaches along x.
fn walked(land: &Landing) -> Vec<([f64; 2], [f64; 2], f64)> {
    land.trails.iter().flat_map(|t| t.windows(2)).filter_map(|w| {
        let [a, b] = [w[0], w[1]].map(|p| p.map(|c| f64::from(c) - EDGE_IN));
        let len = (b[0] - a[0]).hypot(b[1] - a[1]);
        (len > 0.1).then(|| (a, b, BASE_IN / 2.0 * ((b[0] - a[0]).abs() + (b[1] - a[1]).abs()) / len))
    }).collect()
}

/// RED: the charger walks through the wall. Its right end covers the straight way; a turned way passes it.
#[test]
fn a_charge_goes_round_a_wall_when_another_way_is_free() {
    let st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    let land = charge(&st, &wall(5.0, [1.0, 4.0])).unwrap();
    assert!(walked(&land).iter().any(|(a, b, _)| (a[1] - 5.0) * (b[1] - 5.0) < 0.0), "the block passes the wall's line");
    for (a, b, half) in walked(&land).into_iter().filter(|(a, b, _)| (a[1] - 5.0) * (b[1] - 5.0) < 0.0) {
        let x = a[0] + (b[0] - a[0]) * (5.0 - a[1]) / (b[1] - a[1]);
        assert!(x + BASE_IN / 2.0 <= 1.0 + TOUCH_IN, "a base {half} wide crosses the wall at {x}");
    }
    assert_eq!(land.hit.map(|h| h.side), Some(Arc::Front));
    let open = charge(&st, &wall(5.0, [15.0, 18.0])).unwrap();
    assert!(!open.notes.lines.iter().any(|(_, l)| l.starts_with("Pivot")), "without the wall it goes straight: {:?}", open.notes.lines);
}

/// RED: the same. No way round: the charge is refused with the ground's own reason. A Flying charger crosses the wall.
#[test]
fn a_wall_with_no_way_round_refuses_the_charge_and_says_why() {
    let mut st = facing_off(10, 10, 5, [0.0, 10.0], 180.0);
    let t = wall(5.0, [-20.0, 20.0]);
    let why = charge(&st, &t).unwrap_err();
    assert!(why.contains("may not cross a wall"), "{why}");
    let mut list = st.profiles.list.clone();
    list[0].special_rules.push("Flying".into());
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    assert!(charge(&st, &t).is_ok());
}

/// The target may not move: `st` with an Immobile unit 1. One that may move turns and slides instead, for the models a
/// blocked charger is short of.
pub(super) fn holding(st: &mut State) {
    let (mut list, mut roster) = (st.profiles.list.clone(), (*st.roster).clone());
    let mut still = list[roster.profile[1]].clone();
    still.special_rules.push("Immobile".into());
    roster.profile[1] = list.len();
    list.push(still);
    (st.profiles, st.roster) = (Rc::new(crate::state::Profiles { list, index: Default::default() }), Rc::new(roster));
}

/// RED: the closing shuffle ends inside the building beside the target's front. The charger closes up next to it.
#[test]
fn the_closing_shuffle_stops_beside_a_building() {
    let mut st = facing_off(10, 10, 5, [0.0, 12.0], 180.0);
    put(&mut st, 1, 10, 5, [2.0, 1.9], 0.0);
    holding(&mut st);
    // tier cell (9, 9): x and z from 3" to 6"
    let land = charge(&st, &piece_board(0, &[], &[], &[153])).unwrap();
    let hit = land.hit.unwrap();
    assert_eq!((hit.side, hit.target), (Arc::Front, None));
    let right = land.end.iter().map(|p| f64::from(p[0]) / IN2M + BASE_IN / 2.0).fold(f64::NEG_INFINITY, f64::max);
    assert!((2.5..=3.0 + REST_TOUCH_IN).contains(&right), "the right end stands at {right}");
    let front = land.end.iter().map(|p| f64::from(p[2]) / IN2M - BASE_IN / 2.0).fold(f64::INFINITY, f64::min);
    assert!((front - (1.9 + BASE_IN)).abs() <= TOUCH_IN, "flush on the target's front: {front}");
}

/// RED: the most frontage lies on both sides of a wall that runs up to the target's front. The charger closes up on its own
/// side of it, and does not step over it to the place with more frontage behind.
#[test]
fn the_closing_shuffle_never_steps_over_a_wall() {
    let mut st = facing_off(10, 10, 5, [1.5, 8.0], 180.0);
    put(&mut st, 1, 10, 5, [4.5, 0.0], 0.0);
    holding(&mut st);
    let t = piece_board(0, &[], &[[[4.2 * IN2M, 1.2 * IN2M], [4.2 * IN2M, 6.0 * IN2M]]], &[]);
    let land = charge(&st, &t).unwrap();
    assert_eq!(land.hit.map(|h| (h.side, h.target)), Some((Arc::Front, None)));
    let right = land.end.iter().map(|p| f64::from(p[0]) / IN2M + BASE_IN / 2.0).fold(f64::NEG_INFINITY, f64::max);
    assert!((3.94..=4.2 + REST_TOUCH_IN).contains(&right), "the right end stands at {right}");
}

/// RED: turning on the spot, the block's outer corner swings over the edge. It walks ahead first and turns further on.
#[test]
fn no_corner_of_a_charging_block_leaves_the_table() {
    let mut st = facing_off(10, 10, 5, [21.5, 12.0], 180.0);
    put(&mut st, 1, 10, 5, [16.4, 0.0], 0.0);
    let land = charge(&st, &piece_board(0, &[], &[], &[])).unwrap();
    for (a, b, half) in walked(&land) {
        assert!(a[0].max(b[0]) + half <= EDGE_IN + TOUCH_IN, "a base {half} wide walks {a:?} to {b:?}");
    }
}

/// RED: 8" through Difficult ground. The cap is 6" for the whole move; a 5" charge over the same ground stands.
#[test]
fn a_charge_through_difficult_ground_reaches_at_most_six_inches() {
    let forest = piece_board(FOREST, &[[11.0, 13.0], [12.0, 13.0], [10.0, 13.0], [13.0, 13.0]], &[], &[]);
    let at = |gap: f64| facing_off(10, 10, 5, [0.0, gap + 2.0 * BASE_IN], 180.0);
    let why = charge(&at(8.0), &forest).unwrap_err();
    assert!(why.contains("Difficult terrain"), "{why}");
    assert!(charge(&at(5.0), &forest).is_ok());
}

/// RED: 6" in all. The inches rolled at the start of the activation are a move of their own, and 6" come after them.
#[test]
fn a_block_that_rolled_charges_six_inches_after_the_roll() {
    use crate::acts::PENDING_EPOCH_START_STEP_LIMIT as OWN;
    // from edge to edge: with the roll the block could walk round a smaller one; and a turn on its way is free and wins it an inch
    let forest = piece_board(FOREST, &(0..24).map(|x| [f64::from(x), 13.0]).collect::<Vec<_>>(), &[], &[]);
    let st = facing_off(10, 10, 5, [0.0, 8.8 + 2.0 * BASE_IN], 180.0);
    assert!(charge_after(&st, &forest, 3.0, OWN).is_ok());
    let why = charge_after(&st, &forest, 1.0, OWN).unwrap_err();
    assert!(why.contains("more than 7\" (6\" and the 1.0\" rolled) through Difficult terrain"), "{why}");
    let why = charge_after(&st, &forest, 3.0, OWN - 1).unwrap_err();
    assert!(why.contains("more than 6\" through Difficult terrain"), "an older game: {why}");
}

/// RED: the target realigns onto the charger and its end stands in the building beside it. Nor does it shuffle past it: only
/// a turn passes through terrain, a shuffle is a move.
#[test]
fn a_target_never_turns_into_a_building_or_shuffles_past_it() {
    let mut st = facing_off(10, 10, 5, [5.5, 8.0], 205.0);
    put(&mut st, 2, 5, 5, [0.0, 2.5 * BASE_IN], 0.0);
    // tier cell (9, 7): x from 3" to 6", z from -3" to 0"
    let in_or_past = |to| crate::regiment_move::stood(&st, 1, to).unwrap().positions[1].iter()
        .any(|p| p[0] / IN2M > 3.0 - 0.4 * BASE_IN && (-3.0..0.0).contains(&(p[2] / IN2M)));
    let open = charge(&st, &piece_board(0, &[], &[], &[])).unwrap().hit.unwrap().target.expect("on open ground the target realigns");
    assert!(in_or_past(open), "the building stands in the way of that turn: {open:?}");
    let hit = charge(&st, &piece_board(0, &[], &[], &[121])).unwrap().hit.unwrap();
    assert!(!hit.target.is_some_and(in_or_past), "{hit:?}");
}
