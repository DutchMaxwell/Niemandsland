//! What the computer is offered and what it expects of a joined unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): the menu, the gate and the
//! estimates ask squad and Hero each for his own distance, and what they offer is what the charge then does.
use super::joined_charge::{charged, charged_over, facing, wood};
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;

/// The menu reads the epoch of the unit's own entry.
pub(super) fn board(squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (st, mut statics) = facing(squad, hero, front, gap, epoch);
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// Does the computer see a charge at the enemy? The gate, the core's own search and the menu it picks from all say the same.
fn offered(st: &State, statics: &[UnitStatic], epoch: u32) -> bool {
    offered_over(&super::lent_moves::open_ground(), false, st, statics, epoch)
}

pub(super) fn offered_over(ground: &crate::terrain::Terrain, wood_ahead: bool, st: &State, statics: &[UnitStatic], epoch: u32) -> bool {
    let squad_gap = geom::edge_gap_in(&st.positions[0], &st.radii[0], &st.positions[2], &st.radii[2], DEFAULT_BASE_RADIUS_M).max(0.0);
    let gate = !crate::gate::charge_illegal(st, statics, ground, 0, 2, squad_gap, None, None);
    // the nearest enemy is judged by the distance alone, the gate looks for Difficult Terrain too
    let near = valid_charge_target(st, statics, Some(ground), 0, 2);
    assert!(near || !gate, "the gate lets through who is out of reach");
    assert!(gate || !near || wood_ahead, "the check of the nearest enemy and the gate agree");
    let offer = gate && crate::menu::charge_executes_at(st, ground, statics, 0, 2, epoch);
    // as the shipped search asks it: with the way round walls and units
    let tuning = crate::menu::Tuning { charge_needs_path: true, ..Default::default() };
    let menu = crate::menu::candidates_tuned(st, ground, statics, 0, &mut Scratch::default(), tuning).iter().any(|c| c.kind == CHARGE);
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

/// The four rules that lengthen a charge at this enemy, on this ground or in this round: what they add to the charge they add to the offer,
/// whoever has them.
#[test]
fn what_lengthens_the_charge_lengthens_the_offer() {
    for help in ["Rapid Charge Mark", "Versatile Reach", "Speed Feat", "Grounded Speed"] {
        let mut lengthened = 0;
        for (bearers, front) in [(&[0][..], 0), (&[0], 1), (&[1], 0), (&[1], 1), (&[0, 1], 0), (&[0, 1], 1)] {
            for gap in [12.0, 12.5, 13.0, 13.9, 14.5, 15.5, 16.0, 16.5] {
                let (mut st, mut statics) = board(&[], &[], front, gap, NEW);
                statics[1].melee = statics[0].melee.clone();
                let ground = if help == "Grounded Speed" { wood(-3, 0) } else { super::lent_moves::open_ground() };
                match help {
                    "Rapid Charge Mark" => {
                        bearers.iter().for_each(|&u| statics[u].rapid_charge_grant_in = 4.0);
                        st.buffs[2].push(super::joined_charge::rapid_charge_mark());
                    }
                    "Versatile Reach" => bearers.iter().for_each(|&u| statics[u].versatile_reach_charge_in = Some(2.0)),
                    "Speed Feat" => {
                        (st.round, st.rounds_total) = (4, 4);
                        let spec = crate::unit::SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 };
                        bearers.iter().for_each(|&u| statics[u].speed_feat = Some(spec.clone()));
                    }
                    _ => {
                        st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.6 * IN2M); // beside the wood, not in it
                        let spec = crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 };
                        bearers.iter().for_each(|&u| statics[u].grounded_speed = Some(spec.clone()));
                    }
                }
                let (far, fought) = charged_over(&ground, &st, &statics, NEW);
                assert_eq!(offered_over(&ground, false, &st, &statics, NEW), fought, "{help} of {bearers:?}, enemy before {front} at {gap}: {far:?}");
                lengthened += usize::from(fought && gap > 12.1);
            }
        }
        assert!(lengthened > 0, "{help} never closed a gap of more than 12 inches");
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
        let (gap, reach) = speed_charge_in(&statics, &st, None, 0, 2, NEW);
        assert!(gap <= reach, "squad {squad:?}, Hero {hero:?}: {gap} of {reach}");
        let (st, statics) = board(squad, hero, front, 17.0, NEW);
        let (gap, reach) = speed_charge_in(&statics, &st, None, 0, 2, NEW);
        assert!(gap > reach, "squad {squad:?}, Hero {hero:?}: {gap} of {reach}");
    }
}

/// It counts the ground that member stands on: beside a wood Grounded Speed takes its bearer the 13 inches, on open ground nobody gets there.
#[test]
fn the_reply_counts_the_ground_the_member_stands_on() {
    for bearer in [0, 1] {
        let (mut st, mut statics) = board(&[], &[], bearer, 13.0, NEW);
        statics[1].melee = statics[0].melee.clone();
        statics.iter_mut().for_each(|s| s.shoot.clear()); // the melee alone
        statics[bearer].grounded_speed = Some(crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 });
        st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.6 * IN2M); // beside the wood, not in it
        let feared = |ground: &crate::terrain::Terrain| {
            let o = ReplyOpts { v2: true, by_speed: true, board: Some(ground), ..ReplyOpts::default() };
            reply_threat_core(&statics, &st, st.player[2], NEW, o)[2]
        };
        assert_eq!(feared(&super::lent_moves::open_ground()), 0.0, "open ground, bearer {bearer}");
        assert!(feared(&wood(-3, 0)) > 0.0, "beside the wood, bearer {bearer}");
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
    let wood = wood_beside(15);
    let (st, statics) = board(&[], &["Fast"], 1, 13.0, NEW);
    let capped = |u: usize| crate::gate::difficult_capped(&st, &wood, 0, 13.0, geom::centre(&st.positions[u]), geom::centre(&st.positions[2]), NEW, true);
    assert_eq!([capped(0), capped(1)], [false, true], "the wood lies before the Hero");
    assert!(crate::gate::charge_illegal(&st, &statics, &wood, 0, 2, 13.0, None, None));
}

/// A wood 3 to 6 inches ahead that begins at row `first` (3 inches each) and goes on to the edge of the table.
fn wood_beside(first: i32) -> crate::terrain::Terrain {
    let cells = (first..25).map(|z| [16.0, f64::from(z), f64::from(crate::terrain::FOREST)]).collect();
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() })
}

/// The look for Difficult Terrain takes the largest base of the unit for everybody. Beside a wood, with a small and a large base in the unit,
/// that may keep back a charge the small one could make; it never offers one that is then not fought.
#[test]
fn a_large_base_beside_a_wood_offers_nothing_that_is_not_fought() {
    let (mut offers, mut kept_back) = (0, 0);
    for first in 13..18 {
        let ground = wood_beside(first);
        for (squad, hero, front) in [(&[][..], &["Fast"][..], 1), (&["Fast"], &[], 0), (&["Fast"], &["Fast"], 1)] {
            for large in [0, 1] {
                for gap in [7.0, 11.0, 13.0, 15.0] {
                    let (mut st, statics) = board(squad, hero, front, gap, NEW);
                    Rc::make_mut(&mut st.radii)[large].iter_mut().for_each(|r| *r = 0.025);
                    st.charge_probe_r[..2].iter_mut().for_each(|r| *r = 0.025);
                    let (far, fought) = charged_over(&ground, &st, &statics, NEW);
                    let offer = offered_over(&ground, true, &st, &statics, NEW);
                    assert!(fought || !offer, "wood from row {first}, squad {squad:?}, Hero {hero:?}, large base on {large} at {gap}: {far:?}");
                    (offers, kept_back) = (offers + usize::from(offer), kept_back + usize::from(fought && !offer));
                }
            }
        }
    }
    eprintln!("BASES offered {offers}, fought but kept back {kept_back}");
    assert!(offers > 0);
}

/// A unit that counts as in Difficult Terrain charges 6 inches, whatever else would lengthen its way: the offer knows that too.
#[test]
fn a_unit_treated_as_in_difficult_terrain_is_offered_six_inches() {
    for (gap, wanted) in [(4.5, true), (6.5, false), (9.5, false), (13.0, false)] {
        let (mut st, mut statics) = board(&[], &["Fast"], 1, gap, NEW);
        statics.iter_mut().for_each(|s| s.rapid_charge_grant_in = 4.0);
        st.buffs[2].push(super::joined_charge::rapid_charge_mark());
        for u in [0, 1] {
            st.buffs[u].push(mods::LiveMod { grants_rule: Rc::from(mods::DIFFICULT_TERRAIN_GRANT), attackers: false, name: Rc::from("Mire"), ..super::joined_charge::rapid_charge_mark() });
        }
        let (far, fought) = charged(&st, &statics, NEW);
        let near = valid_charge_target(&st, &statics, Some(&super::lent_moves::open_ground()), 0, 2);
        assert_eq!((offered(&st, &statics, NEW), near, fought), (wanted, wanted, wanted), "{gap} inches: {far:?}");
    }
}

/// Melee Shrouding of the target takes 3 inches from each member's own charge, and from the offer.
#[test]
fn a_shrouded_target_shortens_the_offer() {
    let mut cut = 0;
    for (squad, hero) in [(&[][..], &["Fast"][..]), (&["Fast"], &[]), (&["Fast"], &["Fast"]), (&[], &[])] {
        for front in [0, 1] {
            for gap in [8.0, 9.5, 10.0, 12.0, 12.5, 13.5, 15.0] {
                let (mut st, statics) = board(squad, hero, front, gap, NEW);
                let clear = offered(&st, &statics, NEW);
                st.shroud[2] = Some([3.0, 6.0]);
                let (far, fought) = charged(&st, &statics, NEW);
                assert_eq!(offered(&st, &statics, NEW), fought, "squad {squad:?}, Hero {hero:?}, enemy before {front} at {gap}: {far:?}");
                cut += usize::from(clear && !fought);
            }
        }
    }
    assert!(cut > 0, "the shroud never took a charge away");
}
