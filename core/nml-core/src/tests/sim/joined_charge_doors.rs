//! What the core answers the table about the charge of a joined unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): the distance of each member,
//! the member the one-number answers speak of, and the clauses of a declaration, are the ones the core's own gate and charge use.
use super::joined_charge::facing;
use super::*;
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::activation::{charge_vs, ChargeVs};
use crate::mv::charge_band::ChargeBand;

fn asked(squad: &[&str], hero: &[&str], front: usize, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>, ChargeVs) {
    let (st, mut statics) = facing(squad, hero, front, gap, epoch);
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    let vs = charge_vs(&statics, &st, 0, 2, 12.0 + if squad.contains(&"Fast") { 4.0 } else { 0.0 }, epoch);
    (st, statics, vs)
}

/// The table hands over the squad's distance and gets each member's back, the same the gate reads. One epoch below nobody has his own.
#[test]
fn each_member_gets_the_distance_the_gate_reads() {
    for (squad, hero) in [(&[][..], &["Fast"][..]), (&["Fast"], &[]), (&["Fast"], &["Fast"]), (&[], &["Slow"]), (&["Musician"], &[]), (&[], &["Musician"])] {
        let (st, statics, vs) = asked(squad, hero, 1, 13.0, NEW);
        let gate: Vec<(usize, f64)> = crate::gate::member_charges(&st, &statics, None, 0, 2).into_iter().map(|(m, _, band)| (m, band)).collect();
        // the caller hands over the squad's distance, the inch of a Musician beside it included
        assert_eq!(charge_vs(&statics, &st, 0, 2, gate[0].1, NEW).own, gate, "squad {squad:?}, Hero {hero:?}");
        assert_eq!(asked(squad, hero, 1, 13.0, NEW - 1).2.own, vec![], "squad {squad:?}, Hero {hero:?}, below the epoch");
        assert!(vs.gap.is_some());
    }
}

/// The one number and the gap beside it belong to the same member, the one with the most to spare: the Fast one, also from the second rank.
#[test]
fn the_one_number_is_the_reaching_members() {
    for (squad, hero, front, gap) in [(&[][..], &["Fast"][..], 1, 13.0), (&["Fast"], &[], 0, 13.0), (&["Fast"], &[], 1, 12.5)] {
        let (st, _, vs) = asked(squad, hero, front, gap, NEW);
        let fast = usize::from(squad.is_empty());
        assert_eq!((vs.charge_band, vs.gap), (16.0, Some(crate::gate::own_gap_in(&st, fast, 2, NEW))), "squad {squad:?}, Hero {hero:?}");
    }
}

/// The clauses of a declaration: each member's own distance against his own gap. The faster one's distance does not help the plain one in
/// front, and a distance for the whole unit is read as before.
#[test]
fn a_declaration_is_judged_member_by_member() {
    let ground = super::lent_moves::open_ground();
    let clauses = |st: &State, band: ChargeBand| crate::gate::charge_clauses(st, &ground, 0, 2, band, 13.0,
        geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), NEW);
    let own = |squad: f64, hero: f64| ChargeBand { far_in: squad.max(hero), own: vec![(0, squad), (1, hero)], ..Default::default() };
    let (st, _) = facing(&[], &["Fast"], 1, 13.0, NEW);
    assert!(!clauses(&st, own(12.0, 16.0)).out_of_band, "the Hero in front pays with his sixteen");
    assert!(clauses(&st, own(12.0, 12.0)).out_of_band);
    // the squad stands beside the Hero, so its own gap is a little more than the unit's 13 inches
    let far = crate::gate::own_gap_in(&st, 0, 2, NEW);
    assert!(far > 13.1, "{far}");
    assert!(clauses(&st, own(13.05, 12.0)).out_of_band, "the squad pays its own gap, not the Hero's");
    assert!(!clauses(&st, own(far, 12.0)).out_of_band);
    let near = crate::gate::own_gap_in(&st, 1, 2, NEW);
    assert!((near - 13.0).abs() < 1e-4 && clauses(&st, 12.0.into()).out_of_band && !clauses(&st, near.into()).out_of_band);
}

/// Hero and squad with the same distance, a wood before the squad alone: the Hero's way is free, so the declaration is as legal as the core's
/// own gate says. It is no matter whether the distance comes as one number or as a table.
#[test]
fn the_same_distance_is_judged_member_by_member_too() {
    let cells = vec![[16.0, 14.0, f64::from(crate::terrain::FOREST)]]; // three inches square, three inches ahead, beside the Hero's lane
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let wood = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain { cells, cell_params, ..Default::default() });
    for (epoch, difficult) in [(NEW - 1, true), (NEW, false)] {
        let (mut st, mut statics) = facing(&["Fast"], &["Fast"], 1, 13.0, epoch);
        statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
        st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.9 * IN2M);
        let (from, to) = (geom::centre(&st.positions[0]), geom::centre(&st.positions[2]));
        let gap = geom::edge_gap_in(&st.positions[1], &st.radii[1], &st.positions[2], &st.radii[2], DEFAULT_BASE_RADIUS_M);
        assert_eq!(crate::gate::charge_illegal(&st, &statics, &wood, 0, 2, gap, None, None), difficult, "the core's gate at {epoch}");
        let table = ChargeBand { far_in: 16.0, own: vec![(0, 16.0), (1, 16.0)], ..Default::default() };
        for band in [16.0.into(), table].into_iter().take(if epoch < NEW { 1 } else { 2 }) {
            let said = crate::gate::charge_clauses(&st, &wood, 0, 2, &band, gap, from, to, epoch);
            assert_eq!((said.out_of_band, said.difficult), (false, difficult), "{band:?} at {epoch}");
        }
    }
}

/// Versatile Reach is picked only where nobody gets there without it, and lengthens its bearers alone.
#[test]
fn versatile_reach_is_picked_for_its_bearers() {
    for (gap, inches, picked) in [(11.0, 0.0, [12.0, 12.0]), (13.5, 2.0, [12.0, 14.0]), (14.5, 0.0, [12.0, 12.0])] {
        let (st, mut statics) = facing(&[], &[], 1, gap, NEW);
        statics.iter_mut().for_each(|s| s.rules_epoch = NEW);
        statics[1].versatile_reach_charge_in = Some(2.0);
        assert_eq!(charge_vs(&statics, &st, 0, 2, 12.0, NEW).versatile, 0.0, "{gap} inches, without a melee weapon");
        statics[1].melee = statics[0].melee.clone();
        let vs = charge_vs(&statics, &st, 0, 2, 12.0, NEW);
        assert_eq!((vs.versatile, vs.picked), (inches, vec![(0, picked[0]), (1, picked[1])]), "{gap} inches");
    }
    // the Fast squad gets there, so the Hero has nothing to pick
    let (st, mut statics) = facing(&["Fast"], &[], 1, 13.5, NEW);
    statics.iter_mut().for_each(|s| s.rules_epoch = NEW);
    (statics[1].versatile_reach_charge_in, statics[1].melee) = (Some(2.0), statics[0].melee.clone());
    let vs = charge_vs(&statics, &st, 0, 2, 16.0, NEW);
    assert_eq!((vs.versatile, vs.picked), (0.0, vec![(0, 16.0), (1, 12.0)]));
}

/// A table of distances is read for one attacker at one epoch: exactly his living members, whoever is missing or does not belong is named.
/// Where the unit has one distance its own entry is that number.
#[test]
fn a_table_of_distances_names_exactly_the_living_members() {
    let read = |fallen: Option<usize>, u: usize, own: &[(usize, f64)], epoch: u32| {
        let (mut st, _) = facing(&[], &["Fast"], 1, 13.0, epoch);
        if let Some(f) = fallen { (st.alive[f], st.positions[f]) = (0, vec![]); }
        crate::model_allowance::charge_of_members(&st, u, epoch, own.to_vec()).map(|b| (b.far_in, b.own.len()))
    };
    let (both, name) = ([(0, 12.0), (1, 16.0)], |u: usize| facing(&[], &[], 0, 13.0, NEW).0.key(u).to_string());
    assert_eq!(read(None, 0, &both, NEW), Ok((16.0, 2)));
    assert_eq!(read(None, 0, &[(0, 12.0), (1, 12.0)], NEW), Ok((12.0, 2)), "equal distances are looked at first, too");
    for (fallen, u, own, epoch, wanted) in [
        (None, 0, &both[1..], NEW, format!("no distance for {}", name(0))),
        (None, 0, &both[..1], NEW, format!("no distance for {}", name(1))),
        (None, 0, &[], NEW, format!("no distance for {}", name(0))),
        (None, 0, &[(0, 12.0), (1, 16.0), (2, 1.0)], NEW, format!("{} does not charge with {}", name(2), name(0))),
        (None, 0, &[(0, 12.0), (2, 12.0)], NEW, format!("{} does not charge with {}", name(2), name(0))),
        (Some(1), 0, &both, NEW, format!("{} does not charge with {}", name(1), name(0))),
        (None, 0, &both, NEW - 1, format!("{} does not charge with {}", name(1), name(0))),
        (None, 0, &[(0, 12.0), (1, 16.0), (0, 12.0)], NEW, format!("more than one distance for a member of {}", name(0))),
        (None, 0, &[(0, 12.0), (0, 16.0)], NEW - 1, format!("more than one distance for a member of {}", name(0))),
        (None, 2, &[(2, 12.0), (2, 12.0)], NEW, format!("more than one distance for a member of {}", name(2))),
        (None, 2, &[(2, 12.0), (0, 1.0)], NEW, format!("{} does not charge with {}", name(0), name(2))),
    ] {
        assert_eq!(read(fallen, u, own, epoch), Err(wanted), "{own:?} for {u} at {epoch}, fallen {fallen:?}");
    }
    for (fallen, u, epoch) in [(Some(1), 0, NEW), (None, 0, NEW - 1), (None, 2, NEW)] {
        assert_eq!(read(fallen, u, &[(u, 12.0)], epoch), Ok((12.0, 0)), "its own entry is its number: {u} at {epoch}, fallen {fallen:?}");
    }
}

#[test]
fn joined_charge_gap_follows_the_oval_facing_the_hero() {
    let (mut st, mut statics, _) = asked(&[], &[], 1, 12.6, NEW);
    st.command_epoch = NEW;
    let mut list = st.profiles.list.clone();
    list[2].base_shape = "oval".into();
    list[2].base_w_mm = 70.0;
    list[2].base_d_mm = 105.0;
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.positions[2][0][0] = 12.6 * IN2M + st.radii[1][0] + 0.035;
    Rc::make_mut(&mut st.radii)[2][0] = 0.035_f64.hypot(0.0525);
    (statics[1].versatile_reach_charge_in, statics[1].melee) = (Some(2.0), statics[0].melee.clone());
    for (angle, bonus) in [(0.0, 2.0), (std::f64::consts::FRAC_PI_2, 0.0)] {
        st.base_turns = Rc::new(vec![vec![], vec![], vec![angle], vec![]]);
        let vs = charge_vs(&statics, &st, 0, 2, 12.0, NEW);
        assert_eq!(vs.versatile, bonus);
        assert_eq!(vs.gap.unwrap() > 12.0, bonus > 0.0);
    }
}
