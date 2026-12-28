//! The choice of a charge counts the strikes of a joined Hero beside his squad's (Core Rules v3.6.1 p. 2, Hero): a squad with nothing but
//! slings and a fighting Hero is offered the charge in which he strikes.
use super::joined_charge::{charged, facing};
use super::*;
use crate::acts::PENDING_EPOCH_CHARGE_COUNT as NEW;

/// Squad and Hero eight inches before the enemy; who of `[squad, Hero]` has a melee weapon.
fn table(armed: [bool; 2], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (st, mut statics) = facing(&[], &[], 0, 8.0, epoch);
    let weapon = statics[0].melee.clone();
    assert!(!weapon.is_empty(), "the fixture's squad has a melee weapon");
    for (u, has) in armed.into_iter().enumerate() { statics[u].melee = if has { weapon.clone() } else { Default::default() }; }
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// Whom the scored choice and the check of the nearest enemy name.
fn chosen(st: &State, statics: &[UnitStatic], epoch: u32) -> [Option<usize>; 2] {
    let (ground, tuning) = (super::lent_moves::open_ground(), crate::menu::Tuning::default());
    [crate::menu::best_charge(st, &ground, statics, 0, &mut Scratch::default(), tuning, epoch, None),
        crate::menu::nearest_chargeable(st, &ground, statics, 0, &mut Scratch::default(), tuning, epoch)]
}

#[test]
fn the_heros_strikes_count_in_the_choice() {
    for (armed, epoch, offered) in [([false, true], NEW - 1, false), ([false, true], NEW, true), ([true, false], NEW - 1, true), ([true, false], NEW, true),
        ([true, true], NEW - 1, true), ([true, true], NEW, true), ([false, false], NEW, false)] {
        let (st, statics) = table(armed, epoch);
        assert_eq!(chosen(&st, &statics, epoch), [offered.then_some(2); 2], "armed {armed:?} at {epoch}");
        if armed != [false, false] { assert!(charged(&st, &statics, epoch).1, "the core fights that charge: {armed:?} at {epoch}"); }
    }
}

/// A fallen Hero strikes nobody, and Firefight and Skirmish keep their choice.
#[test]
fn nobody_counts_a_hero_who_does_not_strike() {
    let (mut st, mut statics) = table([false, true], NEW);
    // a strike he has once per game: its number does not shrink with the living models
    statics[1].melee.iter_mut().for_each(|p| (p.extra_attack_q, p.attacks) = (4, 3));
    assert_eq!(chosen(&st, &statics, NEW), [Some(2); 2], "the Hero stands");
    (st.alive[1], st.positions[1], st.wounds[1]) = (0, Vec::new(), Vec::new());
    Rc::make_mut(&mut st.radii)[1].clear();
    assert_eq!(chosen(&st, &statics, NEW), [None; 2], "a fallen Hero");
    for system in ["gff", "aofs"] {
        let (mut st, statics) = table([false, true], NEW);
        let mut list = st.profiles.list.clone();
        list.iter_mut().for_each(|p| p.game_system = system.into());
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        assert_eq!(chosen(&st, &statics, NEW), [None; 2], "{system}");
    }
}

/// A weak squad's charge is worth making for its Hero alone: the bar for a hopeless charge weighs both.
#[test]
fn the_bar_for_a_hopeless_charge_weighs_both() {
    for (epoch, offered) in [(NEW - 1, false), (NEW, true)] {
        let (st, mut statics) = table([true, true], epoch);
        for p in statics[0].melee.iter_mut() { p.attacks = 0; }
        assert_eq!(chosen(&st, &statics, epoch), [offered.then_some(2); 2], "at {epoch}");
    }
}

/// Of two enemies the unit goes for the one both together hurt most: alone the squad picks the soft one, the Hero's Deadly blade the tough one.
#[test]
fn the_score_weighs_both() {
    for (epoch, first) in [(NEW - 1, 2), (NEW, 3)] {
        let (mut st, mut statics) = table([true, true], epoch);
        statics[1].melee = vec![ShootProfile { deadly: 3, ..gun("Blade", 4, 0) }];
        statics[1].ctx.quality = 4;
        let enemy = st.positions[2][0];
        (st.positions[3], st.alive[3], st.wounds[3]) = (vec![[enemy[0], 0.0, enemy[2] + 4.0 * IN2M]], 1, vec![60]);
        Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
        st.player[3] = st.player[2];
        statics[3] = statics[2].clone();
        (statics[2].ctx.defense, statics[2].ctx.tough) = (6, 1);
        (statics[3].ctx.defense, statics[3].ctx.tough) = (4, 3);
        let picked = crate::menu::best_charge(&st, &super::lent_moves::open_ground(), &statics, 0, &mut Scratch::default(), crate::menu::Tuning::default(), epoch, None);
        assert_eq!(picked, Some(first), "at {epoch}");
    }
}
