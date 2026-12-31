//! `PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK` (AoF: Regiments Advanced Rules v3.6.1 pp. 10-11, Who Can Strike; p. 16, Counter;
//! spec RG-15c, RG-18): a block charged in its flank or its rear makes no strike in that melee, first or back; its owner is
//! not asked, and it is not Fatigued by it. Charged in the front everything stays with the owner.
use super::charge_align::{duel, fight_asking, fight_rolling, frame, slots, HALF};
use super::front_rows_strike::fight;
use super::*;
use crate::activation::{BlockPose, Input};
use crate::acts::PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK as NEW;
use crate::regiment::Arc;

const OLD: u32 = NEW - 1;
const SIDES: [Option<Arc>; 5] = [None, Some(Arc::Front), Some(Arc::FlankLeft), Some(Arc::FlankRight), Some(Arc::Rear)];

/// Does the rule keep a unit from striking that was charged in `side`?
fn turned(side: Option<Arc>) -> bool {
    matches!(side, Some(Arc::FlankLeft | Arc::FlankRight | Arc::Rear))
}

/// The melee of "a" that hit `side` of "b" on the dice, `b` with Counter or not: who struck, in order, whether "b" is
/// Fatigued, and what the engine's log and the table's say about Who Can Strike and Counter.
fn melee(st: &State, statics: &[UnitStatic], side: Option<Arc>, epoch: u32) -> (Vec<String>, bool, [Vec<String>; 2]) {
    let (mut next, mut tray, mut shot) = (st.clone(), Tray::supplied(vec![vec![1; 24]; 24]), ShootResult::default());
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    tray_charge_closest(statics, &mut next, 0, 1, seams, &mut tray, &mut shot, 1.0, &ChargeClosest::uniform(true).into_side(side), Cover::Recorded(None), 0, 0, 0);
    let struck = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.owner.clone()).collect();
    let named = |l: &String| l.starts_with("Who Can Strike: b") || l.starts_with("Counter");
    let table = tray.all_lines().into_iter().map(|l| l.text).filter(named).collect();
    (struck, next.fatigued[1], [shot.log.into_iter().filter(named).collect(), table])
}

/// From the flanks and the rear "b" makes no strike and stays fresh, and both logs say why once; from the front, with no
/// side named, and one epoch below, it strikes back.
#[test]
fn a_block_charged_in_the_flank_or_rear_does_not_strike_back() {
    let (st, statics) = fight("aofr", 10);
    for side in SIDES {
        let (struck, tired, said) = melee(&st, &statics, side, NEW);
        if turned(side) {
            let line = format!("Who Can Strike: b was charged in the {} and may not strike back", side.unwrap().label());
            assert_eq!((struck, tired, said), (vec!["a".to_string()], false, [vec![line.clone()], vec![line]]), "{side:?}");
        } else {
            assert_eq!((struck, tired, said), (vec!["a".to_string(), "b".into()], true, [vec![], vec![]]), "{side:?}");
        }
        let (struck, tired, said) = melee(&st, &statics, side, OLD);
        assert_eq!((struck, tired, said), (vec!["a".to_string(), "b".into()], true, [vec![], vec![]]), "{side:?} at {OLD}");
    }
}

/// Counter strikes first only where the block may strike at all.
#[test]
fn counter_does_not_strike_first_from_the_flank_or_rear() {
    let (st, mut statics) = fight("aofr", 10);
    statics[1].melee[0].counter = true;
    for side in SIDES {
        let (struck, tired, [log, _]) = melee(&st, &statics, side, NEW);
        let want = if turned(side) { vec!["a"] } else { vec!["b", "a"] };
        assert_eq!((struck, tired), (want.into_iter().map(String::from).collect(), !turned(side)), "{side:?}");
        assert_eq!(log.iter().any(|l| l.starts_with("Counter")), !turned(side), "{side:?}: {log:?}");
    }
    assert_eq!(melee(&st, &statics, Some(Arc::Rear), OLD).0, ["b", "a"], "at {OLD}");
}

/// The whole activation: `ask` names the question about the strike back the way the table does.
fn charge(at: (f64, f64, f64), epoch: u32) -> Vec<String> {
    let ask = Input::Choice { id: "strike_back:a:b".into(), option: String::new() };
    fight_asking(duel("aofr", at.0, at.1, at.2), epoch, &[], None, Some(ask), |_, _| 1).1
}

/// The owner of a block charged in the right flank gets no question: the activation runs through.
#[test]
fn nobody_is_asked_about_a_strike_the_block_may_not_make() {
    let log = charge((-7.0, 0.0, 90.0), NEW);
    assert!(log.contains(&"Charge: a hits b in the RIGHT FLANK".to_string()), "{log:#?}");
    assert!(log.contains(&"Who Can Strike: b was charged in the RIGHT FLANK and may not strike back".to_string()), "{log:#?}");
}

#[test]
#[should_panic(expected = "strike_back:a:b")]
fn charged_in_the_front_the_owner_is_asked() {
    charge((0.0, 8.0, 180.0), NEW);
}

#[test]
#[should_panic(expected = "strike_back:a:b")]
fn one_epoch_below_the_owner_is_asked_from_the_flank_too() {
    charge((-7.0, 0.0, 90.0), OLD);
}

/// Unit 0's whole Charge at unit 1 as the planner expects it, without dice.
fn expected(mut st: State, epoch: u32) -> State {
    let own = UnitStatic { rules_epoch: epoch, model_count: 10, wounds_max: vec![1; 10], melee: vec![gun("CCW", 10, 0)],
        ctx: Ctx { quality: 4, defense: 4, tough: 1, ..Ctx::default() }, quality: 4, ..UnitStatic::default() };
    (st.player, st.wounds) = (vec![0, 1, 0, 1], vec![vec![1; 10]; 4]);
    let keys = st.roster.keys.clone();
    let index = keys.iter().cloned().enumerate().map(|(i, k)| (k, i)).collect();
    st.roster = Rc::new(crate::state::Roster { keys, index, profile: st.roster.profile.clone() });
    let act = crate::io::Action { kind: CHARGE, unit: st.roster.keys[0].clone(), dest: None, shoot: None, charge: Some(st.roster.keys[1].clone()),
        patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, movement: true, hero_attach: true, ..Seams::default() };
    resolve_on_board(&vec![own; 4], &st, &act, &crate::mv::step::tests::board(vec![]), seams).expect("the charge resolves")
}

/// The planner's own charge ends the same way: a block it takes in the flank or rear costs it no model and stays fresh, one
/// it takes in the front answers.
#[test]
fn the_expected_melee_has_no_strike_back_from_the_side_either() {
    for (at, answers) in [((0.0, 8.0, 180.0), true), ((-7.0, 0.0, 90.0), false), ((0.0, -7.0, 0.0), false)] {
        for epoch in [OLD, NEW] {
            let after = expected(duel("aofr", at.0, at.1, at.2), epoch);
            let struck = answers || epoch == OLD;
            assert_eq!((after.fatigued[1], wounds_left(&after, 0) < 10), (struck, struck), "{at:?} at {epoch}");
        }
    }
}

/// A charge the player sets by hand against a block with Counter: set flush on the right flank the block is charged there
/// (RG-15c, RG-16c), so it strikes neither first nor back, and the log names the side; from the front it strikes first.
#[test]
fn a_placed_flank_charge_leaves_a_counter_block_no_strike() {
    for (from, end, side) in [((-7.0, 0.0, 90.0), frame([-HALF[0] - HALF[1], 0.0], 90.0), Arc::FlankRight), ((0.0, 8.0, 180.0), frame([0.0, 2.0 * HALF[1]], 180.0), Arc::Front)] {
        let pose = BlockPose { anchor: end.to_world([0.0, HALF[1]]), facing_rad: end.facing_rad, ranks: None, walk: None };
        let drop = Input::Placed { at: slots(&end), trails: Vec::new(), pose: Some(pose), free: false };
        let (after, log) = fight_rolling(duel("aofr", from.0, from.1, from.2), NEW, &["Counter"], Some(drop), |_, _| 1);
        let label = side.label();
        assert_eq!(log.iter().any(|l| l.starts_with("Counter")), side == Arc::Front, "{label}: {log:#?}");
        assert_eq!(after.fatigued[1], side == Arc::Front, "{label}: {log:#?}");
        assert!(log.contains(&format!("Charge: a hits b in the {label}")), "{label}: {log:#?}");
        assert_eq!(log.contains(&format!("Who Can Strike: b was charged in the {label} and may not strike back")), side != Arc::Front, "{label}: {log:#?}");
    }
}
