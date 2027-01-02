//! The move door judges the landing of a block by the bases it stands on. A model on a square or rectangular base has a
//! radius too (half its longer side), and read as round bases two blocks in contact stand "within an inch", and a wagon
//! beside the table edge stands over it (AoF: Regiments Advanced Rules v3.6.1, Measuring Distances). Inches.
use super::block_move::piece_board;
use super::charge_reach::{facing_off, put, BASE_M};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION as JUDGE;
use crate::mv::legal::{move_new_illegal, rest_illegal, Illegal};
use crate::mv::step::{Landing, MoveRules};
use crate::mv::FAST_PLANNER_GUARD;
use crate::regiment::{gap_in, Block};
use crate::state::RegimentPose;
use crate::terrain::Terrain;

fn board() -> Terrain { piece_board(0, &[], &[], &[]) }

/// The kinds of rules the door says `land` breaks.
fn refused(st: &State, land: &Landing, charge: bool, epoch: u32) -> Vec<&'static str> {
    kinds(&move_new_illegal(st, &board(), land, charge, false, epoch).1)
}

fn kinds(found: &[Illegal]) -> Vec<&'static str> { found.iter().map(|i| i.kind).collect() }

/// The fixture's units of 25 mm bases, 0 and 1 of two players.
fn enemies(mut st: State) -> State {
    st.player = vec![0, 1, 0, 1];
    st
}

/// `st` with `land` carried out.
fn after(st: &State, land: &Landing) -> State {
    let mut end = st.clone();
    land.place(&mut end);
    end
}

/// Unit `u` alone on a `w` x `d` mm base, its middle on `at`, facing +z.
fn lone(st: &mut State, u: usize, [w, d]: [f64; 2], at: [f64; 2]) {
    own_base(st, &[u], BASE_M);
    let (mut list, mine) = (st.profiles.list.clone(), st.roster.profile[u]);
    (list[mine].base_w_mm, list[mine].base_d_mm) = (w, d);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let half_extents = [w / 2000.0, d / 2000.0];
    let frame = Block { centre: [at[0] * IN2M, 0.0, at[1] * IN2M], facing_rad: 0.0, frontage: 1, start_frontage: 1, half_extents };
    (st.positions[u], st.alive[u]) = (vec![frame.centre], 1);
    st.regiment[u] = Some(RegimentPose { facing_rad: 0.0, anchor: frame.to_world([0.0, half_extents[1]]), frontage: 1, start_models: 1 });
}

/// Every model's radius as the table hands it over: half the longer side of its base.
fn radii(st: &mut State) {
    st.radii = Rc::new((0..st.units()).map(|u| {
        let (w, d) = crate::regiment::base_m(st, u);
        vec![w.max(d) / 2.0; st.positions[u].len()]
    }).collect());
}

fn walk(st: &State, to: [f64; 2], band_in: f64, epoch: u32) -> Landing {
    let to = [(to[0] * IN2M) as f32, 0.0, (to[1] * IN2M) as f32];
    MoveRules { rules_epoch: epoch }.plain_move(st, &board(), 0, to, band_in, true, true, FAST_PLANNER_GUARD).expect("a landing")
}

/// Four files charge five and close up middle to middle, so the files stand half a base apart: in contact on their square
/// bases, 0.1" apart as round ones.
#[test]
fn a_charge_into_contact_is_landed() {
    let mut st = enemies(facing_off(10, 8, 4, [0.0, 8.0], 180.0));
    radii(&mut st);
    let land = MoveRules { rules_epoch: JUDGE }.charge_move(&st, &board(), 0, 1, 12.0, true, true, FAST_PLANNER_GUARD).expect("a landing");
    let end = after(&st, &land);
    assert!(gap_in(&end, 0, 1).unwrap() <= 0.01, "in contact: {:?}", gap_in(&end, 0, 1));
    assert_eq!(kinds(&rest_illegal(&end, &board(), &[0], JUDGE - 1)), ["enemy_within_1in"; 4], "the round reading, as it stays below the epoch");
    assert_eq!(refused(&st, &land, true, JUDGE), Vec::<&str>::new());
}

/// A wagon on a 60 x 120 mm base drives along the edge of the 48" table, its side 0.3" inside it.
#[test]
fn a_wagon_drives_along_the_table_edge() {
    let mut st = enemies(facing_off(10, 10, 5, [0.0, 0.0], 0.0));
    put(&mut st, 1, 10, 5, [20.0, 20.0], 0.0);
    let beside = -24.0 + 0.03 / IN2M + 0.3;
    lone(&mut st, 0, [60.0, 120.0], [beside + 1.0, -10.0]);
    radii(&mut st);
    let land = walk(&st, [beside, 0.0], 6.0, JUDGE);
    let (end, was) = (after(&st, &land), st.positions[0][0]);
    assert!((end.positions[0][0][2] - was[2]) / IN2M > 5.0, "it drives: {:?}", end.positions[0][0]);
    assert!(crate::regiment_move::set_down(&st, &end, 0, None, Some(&board()), JUDGE).is_none(), "its base stays on the table");
    assert_eq!(refused(&st, &land, false, JUDGE), Vec::<&str>::new());
}

/// The same wagon drives past a block 1.1" beside its way: on its own base it keeps the inch.
#[test]
fn a_wagon_stops_beside_another_unit() {
    let mut st = enemies(facing_off(10, 10, 5, [0.0, 0.0], 0.0));
    let side = 2.5 * BASE_M / IN2M + 1.1 + 0.03 / IN2M;
    lone(&mut st, 0, [60.0, 120.0], [side, -8.0]);
    radii(&mut st);
    let land = walk(&st, [side, 4.0], 8.0, JUDGE);
    let end = after(&st, &land);
    let gap = gap_in(&end, 0, 1).unwrap();
    assert!((1.0..1.2).contains(&gap), "beside it: {gap}");
    assert_eq!(refused(&st, &land, false, JUDGE), Vec::<&str>::new());
}

/// `land` with its whole block carried `by` inches further than its own search would take it.
fn pushed(land: &Landing, by: [f64; 2]) -> Landing {
    let (mut far, d) = (land.clone(), by.map(|v| v * IN2M));
    far.end.iter_mut().for_each(|p| *p = [p[0] + d[0] as f32, p[1], p[2] + d[1] as f32]);
    let pose = &mut far.pose.as_mut().expect("a block").1;
    (pose.anchor[0], pose.anchor[2]) = (pose.anchor[0] + d[0], pose.anchor[2] + d[1]);
    far
}

/// A block that stops 2" short of an enemy block, and what the judge says when it is carried `by` inches further.
fn carried(by: [f64; 2]) -> Vec<&'static str> {
    let mut st = enemies(facing_off(10, 10, 5, [0.0, -8.0], 0.0));
    radii(&mut st);
    let land = walk(&st, [0.0, 0.0], 3.0, JUDGE);
    assert_eq!(refused(&st, &land, false, JUDGE), Vec::<&str>::new(), "its own end is right");
    refused(&st, &pushed(&land, by), false, JUDGE)
}

/// The judge looks for itself, however the end came about: one reason each, named once for the whole block.
#[test]
fn an_end_on_another_unit_is_refused() { assert_eq!(carried([0.0, 3.5]), ["overlap"]); }

#[test]
fn an_end_within_an_inch_is_refused() { assert_eq!(carried([0.0, 2.5]), ["enemy_within_1in"]); }

#[test]
fn an_end_over_the_edge_is_refused() { assert_eq!(carried([0.0, -18.5]), ["off_board"]); }

#[test]
fn an_end_in_a_house_is_refused() {
    let mut st = enemies(facing_off(10, 10, 5, [0.0, -8.0], 0.0));
    put(&mut st, 1, 10, 5, [20.0, 20.0], 0.0);
    radii(&mut st);
    let inside = pushed(&walk(&st, [0.0, 0.0], 3.0, JUDGE), [1.0, 6.5]);
    assert_eq!(refused(&st, &inside, false, JUDGE), Vec::<&str>::new(), "the same end on open ground");
    let house = piece_board(1, &[], &[], &[8 * 16 + 8]);
    assert_eq!(kinds(&move_new_illegal(&st, &house, &inside, false, false, JUDGE).1), ["forbidden_rest"]);
}

/// The charged block is read as it turns to close up: turned half an inch into the charger it stands on him, and no charge excuses that.
#[test]
fn a_target_that_turns_into_the_charger_is_refused() {
    let (st, land) = (0..240).step_by(3).find_map(|k| {
        let (st, _) = pair(k);
        let land = MoveRules { rules_epoch: JUDGE }.charge_move(&st, &board(), 0, 1, 12.0, true, true, FAST_PLANNER_GUARD)?;
        land.hit.is_some_and(|h| h.target.is_some()).then_some((st, land))
    }).expect("a charge whose target turns");
    assert_eq!(refused(&st, &land, true, JUDGE), Vec::<&str>::new());
    let (charger, mut into) = (crate::regiment::block(&after(&st, &land), 0).unwrap().centre, land.clone());
    let to = into.hit.as_mut().and_then(|h| h.target.as_mut()).unwrap();
    let (x, z) = (charger[0] - to.centre[0], charger[2] - to.centre[2]);
    (to.centre[0], to.centre[2]) = (to.centre[0] + x / x.hypot(z) * 0.5 * IN2M, to.centre[2] + z / x.hypot(z) * 0.5 * IN2M);
    assert_eq!(refused(&st, &into, true, JUDGE), ["overlap"; 2], "both blocks moved, each is on the other");
}

/// Standing within an inch a block may stay so, not come closer: what it broke before excuses no more than that.
#[test]
fn a_break_from_before_excuses_no_closer_one() {
    let mut st = enemies(facing_off(10, 10, 5, [0.0, -2.5 - 2.0 * BASE_M / IN2M + 2.0], 0.0));
    radii(&mut st);
    let gap = gap_in(&st, 0, 1).unwrap();
    assert!((0.3..0.9).contains(&gap), "within an inch: {gap}");
    let land = walk(&st, [0.0, -12.0], 2.0, JUDGE);
    let back = |by: f64| { let at = after(&st, &land); let stands = gap_in(&at, 0, 1).unwrap(); refused(&st, &pushed(&land, [0.0, stands - by]), false, JUDGE) };
    assert_eq!(back(gap), Vec::<&str>::new());
    assert_eq!(back(gap - 0.1), ["enemy_within_1in"]);
}

/// Set-up `k` of 240: two blocks from many places and at many angles, every third charge with a unit before the charged front, so that the
/// charger cannot close up and its target turns. Also where the charger stands.
fn pair(k: u32) -> (State, [f64; 2]) {
    let (turn, blocked) = (f64::from(k) * 37.0, k.is_multiple_of(3));
    let at = if blocked { [4.5 + f64::from(k % 5) * 0.5, 8.0] } else { [-9.0 + f64::from(k % 7) * 3.0, 6.0 + f64::from(k % 5) * 1.3] };
    let deg = if blocked { 200.0 + f64::from(k % 4) * 4.0 } else { 120.0 + turn % 120.0 };
    let mut st = enemies(facing_off(10, [5, 8, 10][k as usize / 3 % 3], 4 + (k % 2) as u8, at, deg));
    if blocked {
        put(&mut st, 2, 5, 5, [0.0, 2.5 * BASE_M / IN2M], 0.0);
    } else {
        put(&mut st, 2, 10, 5, [-5.5 + f64::from(k % 11), -6.0], turn % 360.0);
    }
    radii(&mut st);
    (st, at)
}

/// Wherever the block's own search ends a walk or a charge, the judge agrees.
#[test]
fn the_judge_agrees_with_the_blocks_own_search() {
    let (t, mut turned) = (board(), 0);
    for k in 0..240 {
        let (st, at) = pair(k);
        for to in [[0.0, 0.0], [at[0], 30.0], [-30.0, at[1]]] {
            assert_eq!(refused(&st, &walk(&st, to, 9.0, JUDGE), false, JUDGE), Vec::<&str>::new(), "walk {k} {to:?}");
        }
        if let Some(land) = (MoveRules { rules_epoch: JUDGE }).charge_move(&st, &t, 0, 1, 12.0, true, true, FAST_PLANNER_GUARD) {
            assert_eq!(refused(&st, &land, true, JUDGE), Vec::<&str>::new(), "charge {k}, its target turns: {:?}", land.hit.and_then(|h| h.target));
            turned += usize::from(land.hit.is_some_and(|h| h.target.is_some()));
        }
    }
    assert!(turned >= 10, "charges whose target turned to close up: {turned}");
}
