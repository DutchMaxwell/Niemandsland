//! A charge has the limit of the other moves in Difficult Terrain (`start_step_limit`): 6" after the rolled inches, the last step into
//! base contact included.
use super::joined_allowance::seams;
use super::joined_charge::facing;
use super::placed_charge_step::{drawn, named, Drawn};
use super::start_step_computer::belt;
use super::start_step_limit::rolled;
use super::*;
use crate::acts::PENDING_EPOCH_START_STEP_LIMIT as NEW;
use crate::terrain::Terrain;

/// The computer's charge at an enemy `gap` inches before the member `front`: is there a melee, and the furthest way of squad and Hero.
fn charges(front: usize, gap: f64, own: [f64; 2], t: &Terrain, epoch: u32) -> (bool, [f64; 2]) {
    let (st, statics) = facing(&[], &[], front, gap, epoch);
    let mut action = buff_action(None);
    (action.kind, action.charge, action.traced) = (CHARGE, Some("b".into()), Some(rolled(&st, own).traced()));
    let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, t, seams(epoch), &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
    assert!(after.walk_start.is_none(), "the inches are gone with the charge");
    let far = |u: usize| st.positions[u].iter().zip(&after.positions[u]).map(|(a, b)| (b[0] - a[0]).hypot(b[2] - a[2]) / IN2M).fold(0.0, f64::max);
    (!shot.rolls.is_empty(), [far(0), far(1)])
}

/// The wood lies beyond the rolled inches or everywhere, and no way leads round it. RED: 8.5" is out of reach with 3" rolled.
#[test]
fn a_charge_has_six_inches_after_the_rolled_ones() {
    for (name, t) in [("beyond the roll", belt(1..2)), ("the whole way", belt(-1..6))] {
        for (gap, roll, epoch, fights) in [(8.5, 3.0, NEW, true), (8.5, 1.0, NEW, false), (9.5, 3.0, NEW, false), (5.5, 0.0, NEW, true), (8.5, 3.0, NEW - 1, false)] {
            let (fought, far) = charges(0, gap, [roll; 2], &t, epoch);
            assert_eq!(fought, fights, "{gap}\" with {roll}\" rolled at {epoch}, {name}: {far:?}");
        }
    }
}

/// It starts in the wood and has left it when the roll is used up: the whole charge is open.
#[test]
fn a_wood_left_with_the_roll_limits_no_charge() {
    let t = belt(-1..0);
    for (roll, epoch, fights) in [(3.0, NEW, true), (0.0, NEW, false), (3.0, NEW - 1, false)] {
        assert_eq!(charges(0, 11.5, [roll; 2], &t, epoch).0, fights, "{roll}\" rolled at {epoch}");
    }
}

/// Only the squad rolled: it reaches the enemy, the Hero keeps his 6".
#[test]
fn a_joined_hero_without_the_roll_keeps_his_six_in_a_charge() {
    let (fought, far) = charges(0, 8.5, [3.0, 0.0], &belt(1..2), NEW);
    assert!(fought && far[1] <= 6.05 && far[0] <= 9.05, "{far:?}");
    assert!(!charges(1, 8.5, [0.0, 0.0], &belt(1..2), NEW).0, "nobody rolled");
}

/// By hand: the last step is paid from the 6" after the roll, and who is short of it reads both numbers. The Hero beside them did not
/// roll and has less left than they have.
#[test]
fn the_last_step_of_a_charge_by_hand_has_the_same_limit() {
    let hand = |walked: f64, gap: f64, epoch| {
        let (st, statics) = facing(&[], &[], 0, gap, epoch);
        named(&st, &statics, &Drawn { rolled_in: 3.0, ..drawn(walked, 5.9) }, &belt(-1..6), epoch)
    };
    let (refused, fought) = hand(8.0, 8.9, NEW);
    assert_eq!((refused, fought.is_some()), (None, true));
    let said = hand(8.5, 9.3, NEW).0.unwrap();
    assert!(said.contains("0.8\" short of") && said.ends_with("of the Charge is left in Difficult terrain (6\" and the 3.0\" rolled)."), "{said}");
    assert!(hand(8.0, 8.9, NEW - 1).0.is_some(), "an older game");
}

/// The reach to a point, which the computer asks before it runs for a marker: 6" after the roll, for the unit as far as its slowest member.
#[test]
fn the_reach_to_a_marker_counts_the_roll() {
    let (st, _) = facing(&[], &[], 0, 20.0, NEW);
    let (from, to) = ([0.0; 3], [(10.5 * IN2M) as f32, 0.0, 0.0]);
    for (own, epoch, held) in [([3.0; 2], NEW, Some(9.0)), ([3.0, 0.0], NEW, Some(6.0)), ([5.0; 2], NEW, None), ([3.0; 2], NEW - 1, Some(6.0))] {
        let mut st = st.clone();
        st.walk_start = rolled(&st, own);
        assert_eq!(crate::gate::reach_held_in(&st, &belt(-1..6), 0, 10.5, from, to, epoch), held, "{own:?} rolled at {epoch}");
    }
    let mut left = st.clone();
    left.walk_start = rolled(&st, [3.0; 2]);
    assert_eq!(crate::gate::reach_held_in(&left, &belt(-1..0), 0, 10.5, from, to, NEW), None, "the wood is left with the roll");
}

/// The gate before the declaration reads the same limit.
#[test]
fn the_gate_offers_the_charge_the_roll_makes() {
    let (mut st, _) = facing(&[], &[], 0, 8.5, NEW);
    let held = |st: &State, epoch| crate::gate::charge_clauses(st, &belt(1..2), 0, 2, 15.0, 8.5, [0.0; 3], crate::geom::centre(&st.positions[2]), epoch).difficult;
    assert!(held(&st, NEW), "nobody rolled");
    st.walk_start = rolled(&st, [3.0; 2]);
    assert!(!held(&st, NEW) && held(&st, NEW - 1));
}
