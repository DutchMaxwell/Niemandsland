//! A charge that one model can make is made (GF / AoF Advanced Rulebook v3.6.0 p. 9, Charge Moves), wherever in the unit it stands: when
//! another model ends on its spot, the unit looks for the free ones. And the unit ends together, or the charge is not taken.
use super::joined_charge::{charged_over, facing, walled, wood};
use super::*;
use crate::acts::PENDING_EPOCH_CHARGE_SEEKS_CONTACT as NEW;

fn open() -> crate::terrain::Terrain { super::lent_moves::open_ground() }

/// A joined Hero on the flank reaches what the model in the middle reaches. One epoch below the last half inch was lost: a squad model on
/// its way to the far side of the enemy ended on his spot.
#[test]
fn a_hero_on_the_flank_reaches_as_far_as_the_middle() {
    for (front, gap, before) in [(1, 11.5, true), (1, 11.75, false), (1, 11.9, false), (0, 11.5, true), (0, 11.75, true), (0, 11.9, true)] {
        for (epoch, wanted) in [(NEW - 1, before), (NEW, true)] {
            let (st, statics) = facing(&[], &[], front, gap, epoch);
            assert_eq!(charged_over(&open(), &st, &statics, epoch).1, wanted, "member {front} in front, {gap} inches, epoch {epoch}");
        }
    }
    // nobody gets further than before
    let (st, statics) = facing(&[], &[], 1, 12.2, NEW);
    assert!(!charged_over(&open(), &st, &statics, NEW).1);
}

/// The same in Difficult Terrain, where the whole unit has six inches.
#[test]
fn he_uses_all_six_inches_of_difficult_terrain() {
    for (gap, before, after) in [(4.5, true, true), (5.0, false, true), (5.5, false, true), (5.9, false, true), (6.2, false, false)] {
        for (epoch, wanted) in [(NEW - 1, before), (NEW, after)] {
            let (st, statics) = facing(&[], &[], 1, gap, epoch);
            assert_eq!(charged_over(&wood(0, 12), &st, &statics, epoch).1, wanted, "{gap} inches, epoch {epoch}");
        }
    }
}

/// Round a wall the unit ends its charge together. One epoch below a plain unit was let through torn: a model more than an inch from the next.
#[test]
fn a_charge_round_a_wall_ends_together_or_is_not_taken() {
    for (half, gap) in [(3.0, 9.0), (4.0, 8.0)] {
        for (epoch, torn) in [(NEW - 1, true), (NEW, false)] {
            let (st, statics) = facing(&[], &[], 0, gap, epoch);
            let board = walled(half);
            let mut action = buff_action(None);
            (action.kind, action.charge) = (CHARGE, Some("b".into()));
            let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &board, super::joined_allowance::seams(epoch),
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
            let together = crate::mv::step::MoveRules { rules_epoch: epoch }.unit_coherent_now(&after, &board, 0, true);
            assert_eq!(!together, torn, "wall {half}, gap {gap}, epoch {epoch}: {:?}", &after.positions[..2]);
        }
    }
}

/// Squad "a" with a third plain model in the Hero's place and no Hero, the enemy `gap` inches before the model `front`.
fn three_plain(front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = facing(&[], &[], 1, gap, epoch);
    let third = st.positions[1][0];
    st.positions[0].push(third);
    let radii = Rc::make_mut(&mut st.radii);
    let own = radii[1].remove(0);
    radii[0].push(own);
    st.wounds[0].push(1);
    (st.alive[0], st.alive[1]) = (3, 0);
    (st.positions[1], st.wounds[1]) = (Vec::new(), Vec::new());
    st.positions[2][0][2] = st.positions[0][front][2];
    (st, statics)
}

/// It is no matter of the Hero: three plain models lose the same when the enemy stands before one on the flank, and get there from 253.
#[test]
fn a_plain_model_on_the_flank_reaches_too() {
    for front in 0..3 {
        for (gap, before, after) in [(8.0, true, true), (11.5, true, true), (11.9, front == 0, true), (12.2, false, false)] {
            for (epoch, wanted) in [(NEW - 1, before), (NEW, after)] {
                let (st, statics) = three_plain(front, gap, epoch);
                assert_eq!(charged_over(&open(), &st, &statics, epoch).1, wanted, "model {front} in front, {gap} inches, epoch {epoch}");
            }
        }
    }
}
