//! The inches rolled at the start of an activation are a move of their own (army books v3.6.1: Bounding, Nimble, Rapid Blink, Wave-Step,
//! Wolfborn), so Difficult Terrain (Core Rules v3.6.1) limits what comes after them to 6" for itself.
use super::joined_allowance::{joined, seams};
use super::joined_passage::{board, ruled};
use super::*;
use crate::activation::{check_move, drop_difficult_left, BlockPose, Check, Drop};
use crate::acts::PENDING_EPOCH_START_STEP_LIMIT as NEW;
use crate::start_rolls::StartInches;
use crate::terrain::{Terrain, FOREST};

/// A wood across the way from `cells.start * 3` to `cells.end * 3` inches ahead.
fn wood(cells: std::ops::Range<i32>) -> Terrain {
    board(vec![], cells.flat_map(|x| (-4..4).map(move |z| [f64::from(15 + x), f64::from(15 + z), f64::from(FOREST)])).collect())
}

/// The squad (two models) and its Hero beside it, all at x = 0 with bases of one inch.
pub(super) fn unit(rules: [&[&str]; 2], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = joined("gf", "robot_legions", rules[0], rules[1], epoch);
    st.positions[0] = vec![[0.0, 0.0, -1.1 * IN2M], [0.0, 0.0, -3.2 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    ruled(&mut st, |_, _| ());
    (st, statics)
}

/// Each of the two rolled for himself.
pub(super) fn rolled(st: &State, own: [f64; 2]) -> StartInches {
    StartInches { unit: 0.0, own: (0..2).filter(|&u| own[u] > 0.0).map(|u| (st.key(u).to_string(), own[u])).collect() }
}

/// A Rush straight on from `from` inches: why it is refused ("" = it stands), and the ruler's limit.
fn rush(rules: [&[&str]; 2], own: [f64; 2], t: &Terrain, from: f64, goes: [f64; 2], epoch: u32) -> (String, Option<f64>) {
    rush_with(rules, own, t, from, goes, &[], epoch)
}

/// The same with what each model had walked when it was picked up, below 0 = not in the hand (the squad's two, then the Hero).
fn rush_with(rules: [&[&str]; 2], own: [f64; 2], t: &Terrain, from: f64, goes: [f64; 2], spent: &[f64], epoch: u32) -> (String, Option<f64>) {
    let (check, shown) = ask(rules, own, t, from, goes, spent, epoch);
    (match check { Check::Refused { reason } => reason, _ => String::new() }, shown)
}

fn ask(rules: [&[&str]; 2], own: [f64; 2], t: &Terrain, from: f64, goes: [f64; 2], spent: &[f64], epoch: u32) -> (Check, Option<f64>) {
    let (mut st, statics) = unit(rules, epoch);
    st.positions[..2].iter_mut().flatten().for_each(|p| p[0] = from * IN2M);
    let placed = (0..2).flat_map(|u| st.positions[u].iter().map(move |p| [p[0] + goes[u] * IN2M, p[1], p[2]])).collect();
    let drop = Drop { mode: RUSH, placed, bounding_in: rolled(&st, own), ..Default::default() };
    (check_move(&statics, &st, 0, seams(epoch), t, &drop, true), drop_difficult_left(&st, 0, t, &drop, spent, seams(epoch)))
}

pub(super) const PLAIN: [&[&str]; 2] = [&[], &[]];

/// The wood lies beyond the rolled inches, or everywhere: 6" and the roll, 3" of one die or 6" of the Enhanced form's two.
#[test]
fn the_rolled_inches_come_on_top_of_the_six() {
    for (name, t) in [("beyond the roll", wood(1..2)), ("the whole way", wood(-1..6))] {
        for (roll, cap) in [(3.0, 9.0), (6.0, 12.0)] {
            let at = |inches: f64, epoch| rush(PLAIN, [roll; 2], &t, 0.0, [inches; 2], epoch);
            assert_eq!(at(cap, NEW), (String::new(), Some(cap)), "{name}, {roll} rolled");
            let (said, shown) = at(cap + 0.5, NEW);
            assert!(said.contains(&format!("allowance is {cap:.1}\" in Difficult terrain (6\" and the {roll:.1}\" rolled).")), "{name}: {said}");
            assert_eq!(shown, Some(cap));
            let (said, shown) = at(cap, NEW - 1);
            assert!(said.ends_with("allowance is 6.0\" in Difficult terrain."), "an older game, {name}: {said}");
            assert_eq!(shown, Some(6.0));
        }
    }
}

/// A unit that has left the wood with its rolled inches Rushes on without a limit; with too few of them it is held to 6" after them.
#[test]
fn a_wood_left_with_the_roll_limits_nothing_after_it() {
    let t = wood(-1..0); // the front edge of the base has to come from 0 to more than one base behind the edge
    assert_eq!(rush(PLAIN, [3.0; 2], &t, -1.0, [15.0; 2], NEW), (String::new(), None));
    assert!(rush(PLAIN, [3.0; 2], &t, -1.0, [15.5; 2], NEW).0.ends_with("allowance is 15.0\"."), "the Rush and the roll");
    assert_eq!(rush(PLAIN, [1.0; 2], &t, -1.0, [7.0; 2], NEW), (String::new(), Some(7.0)));
    assert!(rush(PLAIN, [1.0; 2], &t, -1.0, [7.5; 2], NEW).0.contains("allowance is 7.0\" in Difficult terrain"));
    assert!(rush(PLAIN, [3.0; 2], &t, -1.0, [9.0; 2], NEW - 1).0.ends_with("allowance is 6.0\" in Difficult terrain."), "an older game");
}

/// Who rolled nothing has only his 6", and holds the rest to theirs when he walks through the wood himself.
#[test]
fn a_joined_hero_without_the_rule_adds_nothing() {
    let t = wood(1..2);
    assert_eq!(rush(PLAIN, [3.0, 0.0], &t, 0.0, [9.0, 6.0], NEW), (String::new(), Some(6.0)));
    assert!(rush(PLAIN, [3.0, 0.0], &t, 0.0, [9.0, 6.5], NEW).0.ends_with("allowance is 6.0\" in Difficult terrain."));
    assert!(rush(PLAIN, [3.0, 0.0], &t, 0.0, [9.5, 6.0], NEW).0.contains("allowance is 9.0\" in Difficult terrain (6\" and the 3.0\" rolled)"));
}

/// The ruler shows how far the models in the hand may go on together, each from what it had walked with its own rolled inches.
#[test]
fn the_ruler_shows_what_the_models_in_the_hand_may_go() {
    let (t, not) = (wood(1..2), -1.0);
    for (spent, left) in [(&[0.0, not, not][..], 9.0), (&[0.0, 0.0, not], 9.0), (&[not, not, 0.0], 6.0), (&[0.0, 0.0, 0.0], 6.0), (&[], 6.0),
        (&[3.0, 3.0, 0.0], 6.0), (&[5.0, 1.0, 0.0], 4.0), (&[2.0, 2.0, 5.0], 1.0), (&[9.0, not, not], 0.0)] {
        assert_eq!(rush_with(PLAIN, [3.0, 0.0], &t, 0.0, [9.0, 6.0], spent, NEW), (String::new(), Some(left)), "walked before: {spent:?}");
    }
    assert_eq!(rush_with(PLAIN, [3.0, 0.0], &t, 0.0, [6.0, 6.0], &[0.0, not, not], NEW - 1).1, Some(6.0), "an older game");
}

/// The Hero walked 7" beside the wood, which was right. When the squad goes through it afterwards, the drop is refused for him by name.
#[test]
fn a_walk_made_beside_the_wood_is_named_when_the_others_enter_it() {
    let beside = board(vec![], [13.0, 14.0].map(|z| [16.0, z, f64::from(FOREST)]).to_vec());
    let hero = unit(PLAIN, NEW).1[1].name.clone();
    for (squad, epoch) in [(9.0, NEW), (6.0, NEW - 1)] {
        assert_eq!(rush(PLAIN, [3.0, 0.0], &beside, 0.0, [0.0, 7.0], epoch), (String::new(), None), "the Hero alone, epoch {epoch}");
        let (said, _) = rush(PLAIN, [3.0, 0.0], &beside, 0.0, [squad, 7.0], epoch);
        assert!(said.starts_with(&format!("{hero}: a model moved 7.0\"")) && said.ends_with("allowance is 6.0\" in Difficult terrain."), "epoch {epoch}: {said}");
    }
}

/// Strider walks through as before, and its line names it only past the limit that would hold.
#[test]
fn strider_is_not_held() {
    let (t, both): (_, [&[&str]; 2]) = (wood(1..2), [&["Strider"], &["Strider"]]);
    for epoch in [NEW - 1, NEW] {
        assert_eq!(rush(both, [3.0; 2], &t, 0.0, [15.0; 2], epoch), (String::new(), None), "epoch {epoch}");
    }
    let named = |goes: f64, epoch| match ask(both, [3.0; 2], &t, 0.0, [goes; 2], &[], epoch).0 {
        Check::Ok { lines } => lines.into_iter().filter(|l| l.rule == "strider").map(|l| l.text).collect::<Vec<_>>(),
        Check::Refused { reason } => panic!("{reason}"),
    };
    assert!(named(10.0, NEW).iter().all(|l| l.ends_with("moves 10.0\" through Difficult terrain, not held to 9\"")) && !named(10.0, NEW).is_empty());
    assert!(named(9.0, NEW).is_empty(), "within the limit");
    assert!(named(9.0, NEW - 1).iter().all(|l| l.ends_with("not held to 6\"")) && !named(9.0, NEW - 1).is_empty(), "an older game");
}

/// A block of one model on a square inch, `side` inches off the middle, facing along x: it goes `ahead`, turns and goes `aside`. Why its
/// Rush with 3" rolled is refused.
fn block_rush(t: &Terrain, side: f64, ahead: f64, aside: f64, epoch: u32) -> String {
    let (mut st, statics) = crate::sim::tests::volley_landings::volley_line();
    let mut list = st.profiles.list.clone();
    let p = &mut list[st.roster.profile[0]];
    (p.game_system, p.base_w_mm, p.base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    st.positions.iter_mut().flatten().for_each(|p| p[0] = -30.0 * IN2M); // nobody else in the way
    st.positions[0] = vec![[0.0, 0.0, side * IN2M]];
    (st.wounds[0], st.alive[0]) = (vec![1], 1);
    Rc::make_mut(&mut st.radii)[0] = vec![0.0125];
    st.regiment = vec![None; st.positions.len()];
    let east = std::f64::consts::FRAC_PI_2;
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: east, anchor: [0.0125, 0.0, side * IN2M], frontage: 1, start_models: 1 });
    let from = crate::regiment::block(&st, 0).unwrap();
    let facing_rad = if aside == 0.0 { east } else { 0.0 };
    let to = crate::regiment::Block { centre: [from.centre[0] + ahead * IN2M, 0.0, from.centre[2] + aside * IN2M], facing_rad, ..from };
    let pose = Some(BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad, ranks: None, walk: None });
    let drop = Drop { mode: RUSH, pose, bounding_in: 3.0.into(), ..Default::default() };
    match check_move(&statics, &st, 0, seams(epoch), t, &drop, true) { Check::Refused { reason } => reason, _ => String::new() }
}

#[test]
fn a_block_has_the_same_limit() {
    let t = wood(1..2);
    assert_eq!(block_rush(&t, 0.0, 9.0, 0.0, NEW), "");
    assert!(block_rush(&t, 0.0, 9.5, 0.0, NEW).contains("allowance is 9.0\" in Difficult terrain (6\" and the 3.0\" rolled)"));
    assert!(block_rush(&t, 0.0, 9.0, 0.0, NEW - 1).ends_with("allowance is 6.0\" in Difficult terrain."), "an older game");
}

/// 1" ahead and a turn: 2" of the roll are left for the second leg. They take it out of a wood 1.5" away, and not out of one 2.5" away.
#[test]
fn a_block_keeps_the_rest_of_its_roll_after_the_turn() {
    let t = board(vec![], [14.0, 15.0].into_iter().flat_map(|z| [15.0, 16.0].map(|x| [x, z, f64::from(FOREST)])).collect());
    assert_eq!(block_rush(&t, 2.0, 1.0, 9.0, NEW), "");
    assert!(block_rush(&t, 1.0, 1.0, 9.0, NEW).contains("allowance is 9.0\" in Difficult terrain"));
}
