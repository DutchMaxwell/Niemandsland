//! A model that stands up again: what the others carry stays with them, and it has its own gear again.
use super::*;
use crate::state::Kit;

const NEW: u32 = crate::acts::PENDING_EPOCH_RETURNED_MODEL_GEAR;

/// Four models: a launcher with "Mend" on the third, Banner and Musician on the last; read at `epoch` while all stand (`whole`) or not.
fn squad(epoch: u32, whole: bool) -> State {
    let mut st = four_unit_line();
    let mut p = st.profiles.list[0].clone();
    p.wounds_max = vec![1; if whole { 4 } else { 5 }];
    st.profiles = Rc::new(Profiles { list: vec![p], index: HashMap::new() });
    st.positions[0] = (0..4).map(|i| [0.0574 * i as f64, 0.0, 0.0]).collect();
    st.wounds[0] = vec![1; 4];
    Rc::make_mut(&mut st.radii)[0] = vec![0.016; 4];
    st.alive[0] = 4;
    st.command_epoch = epoch;
    st.kits = vec![Rc::new((0..4).map(|m| Kit { weapons: vec![u16::from(m == 2)], equipment: 0, wounds_max: 1 }).collect())];
    st.kit_names = vec![Rc::new(vec!["Rifle".into(), "Launcher".into()])];
    st.bearers = vec![Rc::new(vec![(2, "Mend".to_string())])];
    st.cmd_bearer = vec![Some(3)];
    st.cmd_musician = vec![Some(3)];
    st.gear_at_start = crate::returned_gear::at_start(&st, epoch);
    st
}

fn falls(st: &mut State, slot: usize) {
    st.wounds[0].remove(slot);
    st.positions[0].remove(slot);
    Rc::make_mut(&mut st.radii)[0].remove(slot);
    st.kit_remove(0, slot);
    st.alive[0] -= 1;
}

/// (slots with "Mend", living launchers, the Banner's slot, the Musician's slot)
fn seen(st: &State) -> (Vec<usize>, Option<i64>, Option<usize>, Option<usize>) {
    (st.carrier_slots(0, "Mend").collect(), living_bearers(st, 0, "Launcher"), st.cmd_bearer[0], st.cmd_musician[0])
}

fn returns(st: &mut State) {
    restore_model(st, 0, [0.3, 0.0, 0.0], 0.016, 1);
}

#[test]
fn the_carriers_that_stand_keep_what_they_carry() {
    for (epoch, want) in [(NEW - 1, (vec![], None, Some(2), Some(2))), (NEW, (vec![2], Some(1), Some(3), Some(3)))] {
        let mut st = squad(epoch, true);
        falls(&mut st, 0);
        assert_eq!(seen(&st), (vec![1], Some(1), Some(2), Some(2)), "one fell at {epoch}");
        returns(&mut st);
        assert_eq!(seen(&st), want, "back at {epoch}");
    }
}

#[test]
fn the_carrier_itself_comes_back_with_its_gear() {
    let mut st = squad(NEW, true);
    falls(&mut st, 2);
    assert_eq!(seen(&st), (vec![], Some(0), Some(2), Some(2)));
    returns(&mut st);
    assert_eq!(seen(&st), (vec![0], Some(1), Some(3), Some(3)));
    falls(&mut st, 3);
    assert_eq!(seen(&st).2, None, "the Banner fell");
    returns(&mut st);
    assert_eq!(seen(&st), (vec![1], Some(1), Some(0), Some(0)));
}

/// The last of the fallen stands up first, as the table picks its casualty: the Banner before the launcher.
#[test]
fn of_two_fallen_the_last_one_stands_up_first() {
    let mut st = squad(NEW, true);
    falls(&mut st, 3);
    falls(&mut st, 2);
    returns(&mut st);
    assert_eq!(seen(&st), (vec![], Some(0), Some(0), Some(0)));
    returns(&mut st);
    assert_eq!(seen(&st), (vec![0], Some(1), Some(1), Some(1)));
}

/// A game read after a loss does not say who fell: the carriers that stand are still known, the kit of the returned model is not.
#[test]
fn without_a_known_start_the_carriers_still_move_with_their_models() {
    let mut st = squad(NEW, false);
    returns(&mut st);
    assert_eq!(seen(&st), (vec![3], None, Some(4), Some(4)));
}
