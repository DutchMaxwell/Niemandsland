//! What the computer is offered and what it expects of a joined unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): the menu, the gate and the
//! estimates ask squad and Hero each for his own distance, and what they offer is what the charge then does.
use super::joined_charge::{charged, facing};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;

/// The menu reads the epoch of the unit's own entry.
fn board(squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (st, mut statics) = facing(squad, hero, front, gap, epoch);
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// Does the computer see a charge at the enemy? The gate, the core's own search and the menu it picks from all say the same.
fn offered(st: &State, statics: &[UnitStatic], epoch: u32) -> bool {
    let ground = super::lent_moves::open_ground();
    let squad_gap = geom::edge_gap_in(&st.positions[0], &st.radii[0], &st.positions[2], &st.radii[2], DEFAULT_BASE_RADIUS_M).max(0.0);
    let gate = !crate::gate::charge_illegal(st, statics, &ground, 0, 2, squad_gap, None, None);
    assert_eq!(valid_charge_target(st, statics, 0, 2), gate, "the check of the nearest enemy and the gate agree");
    let offer = gate && crate::menu::charge_executes_at(st, &ground, statics, 0, 2, epoch);
    // as the shipped search asks it: with the way round walls and units
    let tuning = crate::menu::Tuning { charge_needs_path: true, ..Default::default() };
    let menu = crate::menu::candidates_tuned(st, &ground, statics, 0, &mut Scratch::default(), tuning).iter().any(|c| c.kind == CHARGE);
    assert_eq!(menu, offer, "the menu and the gate agree");
    offer
}

/// Half inch by half inch from 11.5 to 17: what is offered is fought, and what is not offered nobody can pay.
#[test]
fn an_offered_charge_is_one_the_core_fights() {
    for (squad, hero) in [(&[][..], &["Fast"][..]), (&["Fast"], &[]), (&[], &[]), (&["Fast"], &["Fast"]), (&[], &["Slow"]), (&["Slow"], &[])] {
        for front in [0, 1] {
            for half in 0..12 {
                let gap = 11.5 + f64::from(half) * 0.5;
                let (st, statics) = board(squad, hero, front, gap, NEW);
                let (far, fought) = charged(&st, &statics, NEW);
                assert_eq!(offered(&st, &statics, NEW), fought, "squad {squad:?}, Hero {hero:?}, enemy before {front} at {gap}: {far:?}");
            }
        }
    }
}

/// 13 inches: one Fast member is enough, whoever he is. One epoch below the squad's distance and the squad's gap decide.
#[test]
fn one_member_with_the_distance_is_enough() {
    for (squad, hero, front, before) in [(&[][..], &["Fast"][..], 1, false), (&["Fast"], &[], 0, true), (&[], &[], 0, false)] {
        for (epoch, wanted) in [(NEW - 1, before), (NEW, !squad.is_empty() || !hero.is_empty())] {
            let (st, statics) = board(squad, hero, front, 13.0, epoch);
            assert_eq!(offered(&st, &statics, epoch), wanted, "squad {squad:?}, Hero {hero:?} at {epoch}");
        }
    }
}

/// What the computer expects of an Advance and a Rush is what the unit may do in one piece: the slower member's distance. The Musician's
/// inch counts for the one beside him, and once.
#[test]
fn the_estimate_is_the_slower_members_distance() {
    for (squad, hero, below, from) in [(&["Fast"][..], &[][..], (8.0, 16.0), (6.0, 12.0)), (&[], &["Fast"], (6.0, 12.0), (6.0, 12.0)),
        (&["Slow"], &[], (4.0, 8.0), (4.0, 8.0)), (&[], &["Slow"], (6.0, 12.0), (4.0, 8.0)), (&["Fast"], &["Fast"], (8.0, 16.0), (8.0, 16.0)),
        (&["Musician"], &[], (7.0, 13.0), (7.0, 13.0)), (&[], &["Musician"], (6.0, 12.0), (7.0, 13.0))] {
        for (epoch, wanted) in [(NEW - 1, below), (NEW, from)] {
            let (st, statics) = board(squad, hero, 0, 13.0, epoch);
            assert_eq!(live_bands_of(&statics, &st, 0), wanted, "squad {squad:?}, Hero {hero:?} at {epoch}");
        }
    }
}

/// The threat the computer fears: a Fast Hero reaches 13 inches though his squad does not.
#[test]
fn the_reply_counts_the_member_who_reaches() {
    for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0)] {
        let (st, statics) = board(squad, hero, front, 13.0, NEW);
        let (gap, reach) = speed_charge_in(&statics, &st, 0, 2, NEW);
        assert!(gap <= reach, "squad {squad:?}, Hero {hero:?}: {gap} of {reach}");
        let (st, statics) = board(squad, hero, front, 17.0, NEW);
        let (gap, reach) = speed_charge_in(&statics, &st, 0, 2, NEW);
        assert!(gap > reach, "squad {squad:?}, Hero {hero:?}: {gap} of {reach}");
    }
}

/// Versatile Reach moves only the models that have it: the bands the table asks for add its 2 inches to the bearer and leave the other
/// member his own. The slower one's charge is what the unit may do in one piece.
#[test]
fn versatile_reach_lengthens_its_bearers_alone() {
    let ground = super::lent_moves::open_ground();
    let bands = |squad: &[&str], hero: &[&str], bearers: &[usize], epoch: u32| {
        let (st, mut statics) = board(squad, hero, 0, 13.0, epoch);
        bearers.iter().for_each(|&u| statics[u].versatile_reach_charge_in = Some(2.0));
        crate::activation::activation_bands(&statics, &st, 0, None, 0.0, [0.0; 2], 2.0, super::joined_allowance::seams(epoch), &ground).charge_band
    };
    assert_eq!([bands(&[], &[], &[0], NEW), bands(&[], &[], &[1], NEW)], [12.0, 12.0], "one has it");
    assert_eq!(bands(&[], &[], &[0, 1], NEW), 14.0, "both have it");
    assert_eq!([bands(&["Slow"], &[], &[0], NEW), bands(&[], &["Slow"], &[1], NEW)], [10.0, 10.0], "the slower one has it");
    assert_eq!(bands(&[], &[], &[0], NEW - 1), 14.0, "below the epoch the unit's pick counts for all");
}

/// The rough look for Difficult Terrain on the straight way and 4 inches to either side starts where the member stands. A wood that begins
/// before the Hero closes all three ways to him and leaves the squad one; the squad cannot pay the 13 inches, so the gate refuses.
#[test]
fn the_look_for_difficult_ground_starts_at_the_member() {
    let cells = (15..25).map(|z| [16.0, f64::from(z), f64::from(crate::terrain::FOREST)]).collect();
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let wood = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    let (st, statics) = board(&[], &["Fast"], 1, 13.0, NEW);
    let capped = |u: usize| crate::gate::difficult_capped(&st, &wood, 0, 13.0, geom::centre(&st.positions[u]), geom::centre(&st.positions[2]), NEW, true);
    assert_eq!([capped(0), capped(1)], [false, true], "the wood lies before the Hero");
    assert!(crate::gate::charge_illegal(&st, &statics, &wood, 0, 2, 13.0, None, None));
}
