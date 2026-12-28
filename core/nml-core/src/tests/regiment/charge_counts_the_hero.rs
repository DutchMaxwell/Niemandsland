//! The computer's choice of a charge weighs what a joined Hero strikes beside his block (AoF: Regiments Advanced Rules v3.6.1, Hero, Who
//! Can Strike, Heroes & Units with Mixed Base Sizes): a block of bowmen with a fighter in its front row is offered the charge he strikes in.
use super::charge_reach::{put, BASE_M};
use super::front_rows_strike::fight;
use super::*;
use crate::acts::PENDING_EPOCH_CHARGE_COUNT as NEW;
use crate::unit::UnitStatic;

/// A block of ten five wide, eight inches before the enemy's front, and its Hero on a base of `base` metres; who of `[block, Hero]` has a
/// melee weapon.
fn table(armed: [bool; 2], base: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = fight("aofr", 10);
    put(&mut st, 0, 10, 5, [0.0, 8.0 + 3.0 * BASE_M / 2.0 / IN2M], 180.0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    own_base(&mut st, &[2], base);
    let k = st.roster.profile[2];
    let hero = UnitStatic { melee: vec![gun("Blade", 4, 0)], ..statics[2].clone() };
    statics.resize(k + 1, hero);
    st.positions[2] = vec![st.positions[0][0]];
    Rc::make_mut(&mut st.radii)[2] = vec![base / 2.0];
    (st.alive[2], st.wounds[2]) = (1, vec![1]);
    for (u, has) in [(0, armed[0]), (k, armed[1])] { if !has { statics[u].melee.clear(); } }
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    (st, statics)
}

/// Whom the scored choice and the check of the nearest enemy name.
fn chosen(st: &State, statics: &[UnitStatic], epoch: u32) -> [Option<usize>; 2] {
    let (ground, tuning) = (small_board(), crate::menu::Tuning::default());
    [crate::menu::best_charge(st, &ground, statics, 0, &mut Scratch::default(), tuning, epoch, None),
        crate::menu::nearest_chargeable(st, &ground, statics, 0, &mut Scratch::default(), tuning, epoch)]
}

/// The Hero stands in the front row, or beside the block where his base does not fit: he strikes both ways, and both ways he counts.
#[test]
fn a_block_counts_what_its_hero_strikes() {
    for (base, fits) in [(BASE_M, true), (0.032, false)] {
        for (armed, epoch, offered) in [([false, true], NEW - 1, false), ([false, true], NEW, true), ([true, false], NEW - 1, true), ([true, false], NEW, true),
            ([false, false], NEW, false)] {
            let (st, statics) = table(armed, base, epoch);
            assert_eq!(crate::regiment::hero_fits(&st, 0, 2), fits, "the fixture's Hero");
            assert_eq!(chosen(&st, &statics, epoch), [offered.then_some(1); 2], "armed {armed:?}, in the row {fits}, at {epoch}");
        }
    }
}

/// What the choice adds for him is what the dice give him, one model's strikes, while the block strikes with one model less in its rows.
#[test]
fn the_hero_strikes_once_and_takes_a_place() {
    let strikers = |base: f64| {
        let (st, statics) = table([true, true], base, NEW);
        let count = |u: usize| super::super::super::melee_parts(&statics, &st, 0, 1, Seams { rules_epoch: NEW, ..Seams::default() }).iter()
            .filter(|(m, ..)| *m == u).map(|(_, sc, _)| sc.attacks.iter().sum::<i64>()).sum::<i64>();
        [0, 2].map(|u| {
            let mut sc = Scratch::default();
            crate::sim::expected_strikes(&statics[st.roster.profile[u]], &st, u, NEW, &mut sc);
            (count(u), sc.attacks.iter().sum::<i64>())
        })
    };
    assert_eq!((strikers(BASE_M), strikers(0.032)), ([(9, 9), (4, 4)], [(10, 10), (4, 4)]));
}

/// A fallen Hero strikes nobody.
#[test]
fn a_fallen_hero_counts_for_nothing() {
    let (mut st, statics) = table([false, true], BASE_M, NEW);
    (st.alive[2], st.positions[2], st.wounds[2]) = (0, Vec::new(), Vec::new());
    Rc::make_mut(&mut st.radii)[2].clear();
    assert_eq!(chosen(&st, &statics, NEW), [None; 2]);
}
