//! Only a block's two striking rows strike (AoF: Regiments Advanced Rules v3.6.1, Who Can Strike and Determine Attacks;
//! spec RG-17, RG-17b, RG-29c), behind `PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE`. 25 mm bases, the charger in front contact with a rank of
//! five, so every model of its three ranks is within the old 3" reach.
use super::charge_reach::{facing_off, BASE_M};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE as STRIKE;
use crate::unit::UnitStatic;

/// Unit 0 as a `system` block of `n` models, five wide, facing the five-model target (unit 1) in contact; every model
/// with a one-attack weapon.
pub(super) fn fight(system: &str, n: usize) -> (State, Vec<UnitStatic>) {
    let half = |ranks: f64| ranks * BASE_M / 2.0;
    let mut st = facing_off(5, n, 5, [0.0, (half(1.0) + half(n.div_ceil(5) as f64)) / IN2M], 180.0);
    let mut list = st.profiles.list.clone();
    list[0].game_system = system.into();
    // the table's units share one profile; here each has its own, so its numbers are its own
    let own = vec![list[0].clone(); 4];
    st.profiles = Rc::new(crate::state::Profiles { list: own, index: Default::default() });
    st.roster = Rc::new(crate::state::Roster { keys: st.roster.keys.clone(), index: st.roster.index.clone(), profile: vec![0, 1, 2, 3] });
    let radii = (0..4).map(|u| vec![BASE_M / 2.0; st.positions[u].len()]).collect();
    st.radii = Rc::new(radii);
    st.player = vec![0, 1, 0, 1];
    (st.alive, st.wounds[0], st.wounds[1]) = (vec![n as i64, 5, 0, 0], vec![1; n], vec![1; 5]);
    let mut statics: Vec<UnitStatic> = ["a", "b", "h", "d"].iter().map(|name| UnitStatic { name: (*name).into(), ..Default::default() }).collect();
    for (u, models) in [(0, n as i64), (1, 5), (2, 1)] {
        statics[u] = UnitStatic { name: statics[u].name.clone(), model_count: models, wounds_max: vec![1; models as usize], melee: vec![gun("CCW", models, 0)], ..Default::default() };
        (statics[u].ctx.quality, statics[u].ctx.defense, statics[u].ctx.tough) = (4, 4, 1);
    }
    (st, statics)
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, ..Seams::default() }
}

/// The models of unit `u` that strike in unit 0's melee against unit 1 at `epoch`.
fn strikers(st: &State, statics: &[UnitStatic], u: usize, epoch: u32) -> i64 {
    melee_parts(statics, st, 0, 1, seams(epoch)).iter().filter(|(m, ..)| *m == u).map(|(_, sc, _)| sc.strikers).sum()
}

#[test]
fn only_the_two_striking_rows_strike_from_the_epoch() {
    for (n, front) in [(10, 10), (15, 10), (7, 7)] {
        let (st, statics) = fight("aofr", n);
        assert_eq!(strikers(&st, &statics, 0, STRIKE), front, "{n} models");
        assert_eq!(strikers(&st, &statics, 0, STRIKE - 1), n as i64, "{n} models, one epoch below: all within reach");
    }
    let (st, statics) = fight("gf", 15);
    assert_eq!(strikers(&st, &statics, 0, STRIKE), 15, "no block in another system");
}

/// The expected value prices the same strikers as the dice.
#[test]
fn the_expected_value_counts_the_striking_rows_too() {
    let priced = |epoch: u32| {
        let (st, statics) = fight("aofr", 15);
        let mut sc = Scratch::default();
        member_profiles_of(&statics, &st, 0, true, 0.0, seams(epoch), &mut sc);
        sc.attacks.iter().sum::<i64>()
    };
    assert_eq!((priced(STRIKE - 1), priced(STRIKE)), (15, 10));
}

/// A fitting joined Hero takes a front-row slot and strikes; the host's models fill the rest of both rows.
#[test]
fn a_fitting_hero_takes_one_of_the_places() {
    let (mut st, statics) = fight("aofr", 10);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    st.positions[2] = vec![st.positions[0][0]];
    Rc::make_mut(&mut st.radii)[2] = vec![BASE_M / 2.0];
    (st.alive[2], st.wounds[2]) = (1, vec![1]);
    assert_eq!((strikers(&st, &statics, 0, STRIKE), strikers(&st, &statics, 2, STRIKE)), (9, 1));
    assert_eq!(dice_and_estimate(&st, &statics, STRIKE), [[9, 1], [9, 1]], "the opponent expects the same");
}

/// A joined Hero whose base does not fit stands beside the block and strikes like a model of the striking rows: the book takes it
/// out of the melee result count only (Heroes & Units with Mixed Base Sizes).
#[test]
fn a_hero_beside_the_block_strikes_as_one_striking_model() {
    let (mut st, statics) = fight("aofr", 10);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    let mut list = st.profiles.list.clone();
    let k = list.len();
    list.push(list[st.roster.profile[2]].clone());
    (list[k].base_w_mm, list[k].base_d_mm) = (32.0, 32.0);   // no whole number of 25 mm bases: it cannot stand in the block
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let r = &*st.roster;
    let mut profile = r.profile.clone();
    profile[2] = k;
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile });
    let mut statics = statics;
    let hero = statics[2].clone();
    statics.resize(k + 1, hero.clone());
    statics[k] = hero;
    st.positions[2] = vec![st.positions[0][0]];
    Rc::make_mut(&mut st.radii)[2] = vec![0.016];
    (st.alive[2], st.wounds[2]) = (1, vec![1]);
    assert!(!crate::regiment::hero_fits(&st, 0, 2), "the fixture's Hero does not fit");
    assert_eq!((strikers(&st, &statics, 0, STRIKE), strikers(&st, &statics, 2, STRIKE)), (10, 1));
}

/// Rules-must-log: the strike names how many of the unit's models strike when not all do.
#[test]
fn the_battle_log_names_the_striking_rows() {
    let lines = |n: usize, epoch: u32| {
        let (mut st, statics) = fight("aofr", n);
        let (mut tray, mut shot) = (Tray::seeded(3), ShootResult::default());
        strike_phase_closest(&statics, &mut st, 0, 1, true, 1.0, &ChargeClosest::uniform(false), seams(epoch), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        shot.log.into_iter().filter(|l| l.starts_with("Striking rows: ") || l.starts_with("Who Can Strike")).collect::<Vec<_>>()
    };
    // Only the striking-rows line: the reach line would claim a reach count the striking rows replaced.
    assert_eq!(lines(15, STRIKE), ["Striking rows: 10 of 15 a models strike"]);
    assert!(lines(10, STRIKE).is_empty(), "all ten strike: nothing to say");
    assert!(lines(15, STRIKE - 1).is_empty(), "one epoch below");
}

/// `fight("aofr", 15)` with three great weapons, carried by the models `carriers`, and twelve swords.
fn mixed(carriers: std::ops::Range<usize>) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = fight("aofr", 15);
    statics[0].melee = vec![gun("Sword", 12, 0), gun("Great Weapon", 3, 0)];
    (statics[0].melee[0].count, statics[0].melee[1].count) = (12, 3);
    let kit = |m: usize| crate::state::Kit { weapons: vec![u16::from(carriers.contains(&m))], equipment: 0, wounds_max: 1 };
    st.kits = vec![Rc::new((0..15).map(kit).collect()), Rc::new(Vec::new()), Rc::new(Vec::new()), Rc::new(Vec::new())];
    st.kit_names = vec![Rc::new(vec!["Sword".into(), "Great Weapon".into()]), Rc::new(Vec::new()), Rc::new(Vec::new()), Rc::new(Vec::new())];
    (st, statics)
}

/// The attacks per weapon, unit 0's first, then its Heroes': what the dice roll, and what the opponent expects of them.
fn dice_and_estimate(st: &State, statics: &[UnitStatic], epoch: u32) -> [Vec<i64>; 2] {
    let (mut sc, seams) = (Scratch::default(), Seams { hero_attach: true, ..seams(epoch) });
    member_profiles_of(statics, st, 0, true, 0.0, seams, &mut sc);
    [melee_parts(statics, st, 0, 1, seams).into_iter().flat_map(|(_, sc, _)| sc.attacks).collect(), sc.attacks]
}

/// The attacks per weapon of unit 0 alone, as the opponent's choice of a charge and the threat it sees price them.
fn choice(st: &State, statics: &[UnitStatic], epoch: u32) -> Vec<i64> {
    let mut sc = Scratch::default();
    expected_strikes(&statics[0], st, 0, epoch, &mut sc);
    sc.attacks
}

/// Determine Attacks (Advanced Rules p.11): the weapons of the models that stand in the two striking rows, and no others. A
/// block's models stand in their own order, so the first ten are its striking rows.
#[test]
fn the_weapons_of_the_striking_rows_strike_and_no_others() {
    for (carriers, want) in [(0..3, [7, 3]), (8..11, [8, 2]), (12..15, [10, 0])] {
        let (st, statics) = mixed(carriers.clone());
        for (who, got) in ["dice", "estimate"].iter().zip(dice_and_estimate(&st, &statics, STRIKE)) {
            assert_eq!(got, want, "{who}, great weapons at {carriers:?}");
        }
        assert_eq!(choice(&st, &statics, STRIKE), want, "the opponent's choice, great weapons at {carriers:?}");
        assert_eq!(dice_and_estimate(&st, &statics, STRIKE - 1)[0], [12, 3], "one epoch below: all of them");
    }
}

/// A loss closes the ranks: ten of fourteen strike, the model that moves up brings its own weapon, and a block that is
/// down to seven strikes back with seven.
#[test]
fn losses_are_read_when_the_side_strikes() {
    let lose = |st: &mut State, m: usize| {
        st.positions[0].remove(m);
        Rc::make_mut(&mut st.radii)[0].remove(m);
        st.wounds[0].remove(m);
        Rc::make_mut(&mut st.kits[0]).remove(m);
        st.alive[0] -= 1;
    };
    let (mut st, statics) = mixed(10..13);
    assert_eq!(dice_and_estimate(&st, &statics, STRIKE), [vec![10, 0], vec![10, 0]]);
    lose(&mut st, 1);
    assert_eq!(strikers(&st, &statics, 0, STRIKE), 10, "ten of fourteen");
    assert_eq!(dice_and_estimate(&st, &statics, STRIKE), [vec![9, 1], vec![9, 1]], "the first great weapon moved up");
    (0..7).for_each(|_| lose(&mut st, 7));
    assert_eq!(strikers(&st, &statics, 0, STRIKE), 7);
}

/// Every price the opponent puts on a block's melee counts the striking rows: fifteen models are worth ten.
#[test]
fn every_estimate_prices_the_striking_rows() {
    let threat = |n: usize, epoch: u32| {
        let (st, statics) = fight("aofr", n);
        melee_threat_at_epoch(&statics, &st, 0, 1, epoch)
    };
    assert!(threat(15, STRIKE - 1) > 1.4 * threat(10, STRIKE - 1), "one epoch below: half as much again");
    assert!((threat(15, STRIKE) - threat(10, STRIKE)).abs() < 1e-9, "{} {}", threat(15, STRIKE), threat(10, STRIKE));
}

/// The estimate against the dice: the mean of many rolled strikes is the expected value of ten models, not of fifteen.
#[test]
fn the_mean_of_the_dice_is_the_expected_value() {
    let (st, statics) = fight("aofr", 15);
    let rolls = 3000;
    let taken: i64 = (0..rolls).map(|seed| {
        let (mut next, mut tray, mut shot) = (st.clone(), Tray::seeded(seed), ShootResult::default());
        // twenty wounds each, so no roll is cut off by a target that is gone
        next.wounds[1] = vec![20; 5];
        let mut tough = statics.clone();
        (tough[1].wounds_max, tough[1].ctx.tough) = (vec![20; 5], 20);
        strike_phase_closest(&tough, &mut next, 0, 1, true, 1.0, &ChargeClosest::uniform(false), seams(STRIKE), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        100 - next.wounds[1].iter().sum::<i64>()
    }).sum();
    let (mean, expected) = (taken as f64 / rolls as f64, melee_threat_at_epoch(&statics, &st, 0, 1, STRIKE));
    assert!((mean - expected).abs() < 0.1, "rolled {mean}, expected {expected}");
}

/// The opponent's choice of a charge counts the same models: eight attacks in fifteen models are five in the striking rows,
/// too few to be worth a charge at the target that saves on 2+.
#[test]
fn a_charge_is_offered_for_the_striking_rows_only() {
    let (st, mut statics) = fight("aofr", 15);
    statics[0].melee = vec![gun("CCW", 8, 0)];
    (statics[0].ctx.quality, statics[1].ctx.defense) = (6, 2);
    let (board, tuning) = (small_board(), crate::menu::Tuning::default());
    let offered = |epoch: u32| {
        let sc = &mut Scratch::default();
        [crate::menu::best_charge(&st, &board, &statics, 0, sc, tuning, epoch, None),
         crate::menu::nearest_chargeable(&st, &board, &statics, 0, &mut Scratch::default(), tuning, epoch)]
    };
    assert_eq!((offered(STRIKE - 1), offered(STRIKE)), ([Some(1); 2], [None; 2]));
}

/// The answer of the charged unit is priced the same way: fifteen models in three ranks answer with ten, so they are the
/// better target next to five models with twelve attacks.
#[test]
fn the_answer_of_a_deep_block_is_priced_with_its_striking_rows() {
    let (mut st, mut statics) = fight("aofr", 5);
    super::charge_reach::put(&mut st, 1, 15, 5, [-4.0, -8.0], 0.0);
    super::charge_reach::put(&mut st, 3, 5, 5, [4.0, -8.0], 0.0);
    super::charge_reach::put(&mut st, 0, 5, 5, [0.0, 0.0], 180.0);
    Rc::make_mut(&mut st.radii)[1] = vec![BASE_M / 2.0; 15];
    Rc::make_mut(&mut st.radii)[3] = vec![BASE_M / 2.0; 5];
    (st.wounds[1], st.wounds[3]) = (vec![1; 15], vec![1; 5]);
    for (u, models, attacks) in [(1, 15, 15), (3, 5, 12)] {
        (statics[u].model_count, statics[u].wounds_max, statics[u].melee) = (models, vec![1; models as usize], vec![gun("CCW", attacks, 0)]);
        (statics[u].ctx.quality, statics[u].ctx.defense, statics[u].ctx.tough) = (4, 4, 1);
    }
    let best = |epoch: u32| crate::menu::best_charge(&st, &small_board(), &statics, 0, &mut Scratch::default(), crate::menu::Tuning::default(), epoch, None);
    assert_eq!((best(STRIKE - 1), best(STRIKE)), (Some(3), Some(1)));
}

/// The Hero takes a place in the striking rows and pushes one model back: that model's weapon stays out, and the Hero's
/// own weapon is his alone.
#[test]
fn the_model_a_hero_pushes_back_takes_its_weapon_with_it() {
    for (carriers, want) in [(7..10, vec![7, 2, 5]), (9..12, vec![9, 0, 5])] {
        let (mut st, mut statics) = mixed(carriers.clone());
        (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
        st.positions[2] = vec![st.positions[0][0]];
        Rc::make_mut(&mut st.radii)[2] = vec![BASE_M / 2.0];
        (st.alive[2], st.wounds[2]) = (1, vec![1]);
        statics[2].melee = vec![gun("Hero Blade", 5, 0)];
        assert_eq!(dice_and_estimate(&st, &statics, STRIKE), [want.clone(), want], "great weapons at {carriers:?}");
    }
}
