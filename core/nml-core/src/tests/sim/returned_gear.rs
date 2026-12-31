//! A model that stands up again: what the others carry stays with them, and the model the plan or its owner names has its own gear again.
use super::start_only::{ask_with, carrier};
use super::*;
use crate::activation::{ActStep, Input};
use crate::state::Kit;

const NEW: u32 = crate::acts::PENDING_EPOCH_RETURNED_MODEL_GEAR;

type Game = (State, Vec<UnitStatic>);

/// Unit "a" of one model for each of `max` wounds: a launcher with "Mend" on model `launcher`, Banner and Musician on `banner`; the board
/// is read at `epoch` while all stand (`whole`) or after a loss.
fn squad(epoch: u32, whole: bool, max: &[i64], launcher: usize, banner: usize) -> Game {
    let (mut st, statics) = carrier(max.len() + usize::from(!whole), 1, max);
    let mut list = st.profiles.list.clone();
    list[0].wounds_max.splice(..max.len(), max.iter().copied());
    list[0].special_rules = vec!["Reanimation".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.command_epoch = epoch;
    st.kits = vec![Rc::new((0..max.len()).map(|m| Kit { weapons: vec![u16::from(m == launcher)], equipment: 0, wounds_max: max[m] }).collect())];
    st.kit_names = vec![Rc::new(vec!["Rifle".into(), "Launcher".into()])];
    st.bearers = vec![Rc::new(vec![(launcher, "Mend".to_string())])];
    st.cmd_bearer = vec![Some(banner)];
    st.cmd_musician = vec![Some(banner)];
    st.outfits = crate::returned_gear::at_start(&st, epoch);
    (st, statics)
}

fn falls(st: &mut State, slot: usize) {
    st.wounds[0].remove(slot);
    st.positions[0].remove(slot);
    st.kit_remove(0, slot);
    st.remove_model_at(0, slot);
    st.alive[0] -= 1;
}

/// (slots with "Mend", living launchers, the Banner's slot, the Musician's slot)
fn seen(st: &State) -> (Vec<usize>, Option<i64>, Option<usize>, Option<usize>) {
    (st.carrier_slots(0, "Mend").collect(), living_bearers(st, 0, "Launcher"), st.cmd_bearer[0], st.cmd_musician[0])
}

/// The start of the unit's activation on these dice, with the owner's `choice` where the core asks for one.
fn starts((st, statics): &mut Game, faces: &[u8], choice: Option<&str>) {
    let mut t = vec![Input::Begin, Input::Start, Input::Faces(faces.to_vec())];
    t.extend(choice.map(|c| Input::Choice { id: "reanimation:a".into(), option: c.into() }));
    let seams = Seams { rules_epoch: st.command_epoch, ..Seams::default() };
    match ask_with(st, statics, seams, &t) {
        ActStep::Done { state, .. } => *st = state,
        other => panic!("{other:?}"),
    }
}

#[test]
fn the_carriers_that_stand_keep_what_they_carry() {
    for (epoch, want) in [(NEW - 1, (vec![], None, Some(2), Some(2))), (NEW, (vec![2], Some(1), Some(3), Some(3)))] {
        let mut game = squad(epoch, true, &[1; 4], 2, 3);
        falls(&mut game.0, 0);
        assert_eq!(seen(&game.0), (vec![1], Some(1), Some(2), Some(2)), "one fell at {epoch}");
        starts(&mut game, &[6], None);
        assert_eq!(seen(&game.0), want, "back at {epoch}");
    }
}

#[test]
fn the_carrier_itself_comes_back_with_its_gear() {
    let mut game = squad(NEW, true, &[1; 4], 2, 3);
    falls(&mut game.0, 2);
    assert_eq!(seen(&game.0), (vec![], Some(0), Some(2), Some(2)));
    starts(&mut game, &[6], None);
    assert_eq!(seen(&game.0), (vec![0], Some(1), Some(3), Some(3)));
    falls(&mut game.0, 3);
    assert_eq!(seen(&game.0).2, None, "the Banner fell");
    starts(&mut game, &[6], None);
    assert_eq!(seen(&game.0), (vec![1], Some(1), Some(0), Some(0)));
    falls(&mut game.0, 1);
    starts(&mut game, &[6], None);
    assert_eq!(seen(&game.0), (vec![0], Some(1), Some(1), Some(1)), "the launcher falls and returns a second time");
}

/// Of the launcher and the Banner the automatic plan takes the first; the owner may name either; the other one is still among the fallen.
#[test]
fn the_model_that_is_named_stands_up() {
    for (choice, one) in [("auto", (vec![0], Some(1), None, None)), ("dead:a:0", (vec![0], Some(1), None, None)), ("dead:a:1", (vec![], Some(0), Some(0), Some(0)))] {
        let mut game = squad(NEW, true, &[1; 4], 2, 3);
        falls(&mut game.0, 3);
        falls(&mut game.0, 2);
        starts(&mut game, &[6, 1], Some(choice));
        assert_eq!(seen(&game.0), one, "{choice}");
        starts(&mut game, &[6], None);
        let both = if choice == "dead:a:1" { (vec![0], Some(1), Some(1), Some(1)) } else { (vec![1], Some(1), Some(0), Some(0)) };
        assert_eq!(seen(&game.0), both, "{choice}, then the other one");
    }
}

/// The owner names two of three: the second name still counts from the fallen of the start.
#[test]
fn two_names_count_from_the_same_list() {
    let mut game = squad(NEW, true, &[1; 4], 2, 3);
    for slot in [3, 2, 1] { falls(&mut game.0, slot); }
    starts(&mut game, &[6, 6, 1], Some("dead:a:0,dead:a:1"));
    assert_eq!(seen(&game.0), (vec![0], Some(1), None, None), "a rifle and the launcher, not the Banner");
}

/// Models of 1 and 2 wounds return together: the core puts them back in the order of their wounds, and each keeps its own gear.
#[test]
fn the_gear_goes_along_when_the_returned_models_change_places() {
    let mut game = squad(NEW, true, &[1, 2, 1, 1], 1, 0);
    falls(&mut game.0, 0);
    falls(&mut game.0, 0);
    starts(&mut game, &[6, 6, 1], Some("auto"));
    assert_eq!(seen(&game.0), (vec![1], Some(1), Some(0), Some(0)));
    assert_eq!(game.0.kits[0].iter().map(|k| k.wounds_max).collect::<Vec<_>>(), [1, 2, 1, 1]);
}

/// Only the gear of a unit that may get models back is noted: by its own rule or by the aura of a joined Hero.
#[test]
fn a_unit_whose_models_never_return_is_not_noted() {
    let (mut st, _) = squad(NEW, true, &[1; 4], 2, 3);
    let noted = |st: &State| crate::returned_gear::at_start(st, NEW).iter().map(|o| *o != Default::default()).collect::<Vec<_>>();
    assert_eq!(noted(&st), [true, false, false, false]);
    let mut list = st.profiles.list.clone();
    list[0].special_rules.clear();
    st.profiles = Rc::new(Profiles { list: list.clone(), index: HashMap::new() });
    assert!(noted(&st).is_empty());
    list[1].special_rules = vec!["Reanimation Aura".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    assert_eq!(noted(&st), [true, false, false, false]);
}

/// A game read after a loss does not say who fell: the carriers that stand are still known, the kit of the returned model is not.
#[test]
fn without_a_known_start_the_carriers_still_move_with_their_models() {
    let mut game = squad(NEW, false, &[1; 4], 2, 3);
    starts(&mut game, &[6], None);
    assert_eq!(seen(&game.0), (vec![3], None, Some(4), Some(4)));
}
