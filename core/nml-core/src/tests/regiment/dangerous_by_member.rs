//! The Dangerous Terrain test of a block with a joined Hero when only one of the two has Flying.
//! Book: AoF: Regiments Advanced Rules v3.6.1, Dangerous Terrain (p.14) and Flying (p.16).
use super::post_melee_block::{alone, HALF_DEPTH};
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_POST_MELEE_PIVOT as NEW;
use crate::dangerous::{standing_dangerous, step_dangerous, DangerousArgs, DangerousStep, StandingModel, StandingStatus};
use crate::dice::{ShootResult, Tray};
use crate::mv::step::MoveRules;
use crate::state::Profiles;
use crate::terrain::Terrain;
use std::rc::Rc;

/// The place of a Hero whose base (metres) does not fit into the row: next to the front row on the unit's left, front edges flush.
const HERO: f64 = 0.032;
const HERO_AT: [f64; 2] = [0.0625 + HERO / 2.0, HALF_DEPTH - HERO / 2.0];

/// The block of ten (unit 0) at the table's centre with a Hero of Tough(3) (unit 1) next to it.
pub(super) fn joined(host: &[&str], hero: &[&str]) -> (State, Vec<UnitStatic>) {
    let mut st = alone();
    (st.positions[1], st.alive[1]) = (vec![[HERO_AT[0], 0.0, HERO_AT[1]]], 1);
    Rc::make_mut(&mut st.radii)[1] = vec![HERO / 2.0];
    Rc::make_mut(&mut st.attached)[0] = vec![1];
    Rc::make_mut(&mut st.attached_to)[1] = Some(0);
    let one = st.profile(0).clone();
    let mut list = vec![one; 4];
    for (p, rules, wounds) in [(0, host, vec![1; 10]), (1, hero, vec![3])] {
        list[p].special_rules = rules.iter().map(|r| r.to_string()).collect();
        list[p].wounds_max = wounds;
    }
    (list[1].base_w_mm, list[1].base_d_mm) = (HERO * 1000.0, HERO * 1000.0);
    let statics = list.iter().map(|p| UnitStatic { name: p.name.clone(), wounds_max: p.wounds_max.clone(), ..UnitStatic::default() }).collect();
    (st.wounds[0], st.wounds[1]) = (vec![1; 10], vec![3]);
    Rc::make_mut(&mut st.roster).profile = vec![0, 1, 2, 3];
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    (st, statics)
}

/// The dice of the test when everybody moves 3" straight ahead over `t`: in the unit's own move as the move code walks it, in the
/// step after a melee, and in a later step that brings its way along.
fn dice(st: &State, statics: &[UnitStatic], t: &Terrain, epoch: u32) -> [i64; 3] {
    let mut next = st.clone();
    for u in 0..2 {
        next.positions[u].iter_mut().for_each(|p| p[2] += 3.0 * IN2M);
    }
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, movement: true, ..Seams::default() };
    let to = [0.0, 0.0, (3.0 * IN2M) as f32];
    let land = MoveRules { rules_epoch: epoch }.plain_move(st, t, 0, to, 6.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a landing");
    assert_eq!(land.end.len(), 11, "ten models and the Hero");
    for (m, end) in land.movers.iter().zip(&land.end) {
        assert!((f64::from(end[2]) - next.positions[m.unit][m.model][2]).abs() < 1e-4, "3\" straight ahead: {m:?} ends at {end:?}");
    }
    [(Some(&land), false), (None, true), (Some(&land), true)]
        .map(|(way, after)| dangerous_dice(statics, st, &next, 0, seams, way, Cover::Board(t), &mut ShootResult::default(), after))
}

/// Dangerous ground half an inch ahead that only the Hero crosses, or only the block; both ends of the way are clear of it.
fn under(hero: bool) -> Terrain {
    let (x, half) = if hero { (HERO_AT[0], 0.004) } else { (-0.025, 0.030) };
    super::block_move::dangerous_board([x, HALF_DEPTH + 0.5 * IN2M], [half, 0.004])
}

/// Flying is the member's that has it: the other one still triggers the test, and then the whole unit rolls (10 + 3 wounds).
#[test]
fn a_flying_member_does_not_carry_the_other_over_dangerous_ground() {
    let mut wrong = Vec::new();
    for (host, hero, under_hero, rolls) in [
        (&["Flying"][..], &[][..], true, 13),
        (&["Flying"], &[], false, 0),
        (&[], &["Flying"], true, 0),
        (&[], &["Flying"], false, 13),
        (&["Flying"], &["Flying"], true, 0),
        (&[], &[], true, 13),
    ] {
        let (st, statics) = joined(host, hero);
        let got = dice(&st, &statics, &under(under_hero), NEW);
        if got != [rolls; 3] {
            wrong.push(format!("host {host:?}, Hero {hero:?}, under the Hero {under_hero}: {got:?} dice, not {rolls}"));
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

/// One epoch below, and for a unit without a block, the host's rules answer for everybody.
#[test]
fn below_the_epoch_and_without_a_block_the_host_answers_for_all() {
    let (st, statics) = joined(&["Flying"], &[]);
    assert_eq!(dice(&st, &statics, &under(true), NEW - 1), [0; 3]);
    let (carried, own) = joined(&[], &["Flying"]);
    assert_eq!(dice(&carried, &own, &under(true), NEW - 1), [13; 3]);
    let mut loose = st;
    loose.regiment = vec![None; 4];
    let mut next = loose.clone();
    next.positions[1][0][2] += 3.0 * IN2M;
    let seams = Seams { rules_epoch: NEW, hero_attach: true, tray_exact: true, ..Seams::default() };
    for after in [false, true] {
        let n = dangerous_dice(&statics, &loose, &next, 0, seams, None, Cover::Board(&under(true)), &mut ShootResult::default(), after);
        assert_eq!(n, 0, "no block, after a melee {after}");
    }
}

/// Dangerous ground under the Hero's own place (`start`), or right behind it.
fn at_the_hero(start: bool) -> Terrain {
    let z = if start { HERO_AT[1] } else { HERO_AT[1] - HERO / 2.0 - 0.010 };
    super::block_move::dangerous_board([HERO_AT[0], z], [0.004, 0.004])
}

/// The table counts the dice of a unit that stays where it stands before it asks for the test: both read the same members.
#[test]
fn a_unit_that_stands_still_counts_the_same_members() {
    let t = at_the_hero(true);
    for (epoch, host, hero, rolls) in [
        (NEW, &["Flying"][..], &[][..], 13), (NEW, &[], &["Flying"], 0), (NEW, &["Flying"], &["Flying"], 0), (NEW, &[], &[], 13),
        (NEW - 1, &["Flying"], &[], 0), (NEW - 1, &[], &["Flying"], 13),
    ] {
        let (st, statics) = joined(host, hero);
        let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
        let test = match step_dangerous(&statics, &st, "a", &t, &DangerousArgs::default(), seams, &[], "auto") {
            DangerousStep::NeedRoll { count, .. } => count,
            DangerousStep::Refused(why) => panic!("{why}"),
            _ => 0,
        };
        let flies = |u: usize| st.profile(u).special_rules.iter().any(|r| r == "Flying");
        let members = [0, 1].into_iter().flat_map(|u| (0..st.positions[u].len()).map(move |m| (u, m))).map(|(u, m)| StandingModel {
            base: Some((geom::to_f32(st.positions[u][m]), st.radii[u][m])), tough: statics[u].wounds_max[m], wounds: st.wounds[u][m], flying: flies(u),
        });
        let status = StandingStatus { aircraft: false, flying: flies(0), block: true, reserve: false, embarked: false, debuff: false };
        let counted = standing_dangerous(members, status, epoch, |p| t.type_at(p)).1;
        assert_eq!((test, counted), (rolls, rolls), "{epoch}: host {host:?}, Hero {hero:?}");
    }
}

/// The step back of a charger after a drawn melee asks each member too: only the Hero steps over the ground behind it.
#[test]
fn the_step_back_after_a_melee_asks_each_member() {
    for (epoch, host, hero, tests) in [
        (NEW, &["Flying"][..], &[][..], 1), (NEW, &[], &["Flying"], 0), (NEW, &["Flying"], &["Flying"], 0), (NEW, &[], &[], 1),
        (NEW - 1, &["Flying"], &[], 0),
    ] {
        let (mut st, statics) = joined(host, hero);
        super::post_melee_block::block_at(&mut st, 2, 0.0, 2.0 * HALF_DEPTH / IN2M); // front to front
        st.wounds[2] = vec![1; 10];
        st.player = vec![0, 0, 1, 1];
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, ..Seams::default() };
        let (mut tray, mut shot, was) = (Tray::supplied(vec![vec![6; 13]]), ShootResult::default(), st.positions[1][0][2]);
        consolidate_after_melee(&mut st, &statics, Cover::Board(&at_the_hero(false)), seams, 0, 2, Some((&mut tray, &mut shot)));
        assert!(was - st.positions[1][0][2] > 0.9 * IN2M, "the Hero steps back an inch: {:?}", shot.log);
        let asked = shot.log.iter().filter(|l| l.contains("takes one test for the whole unit (13 dice)")).count();
        assert_eq!(asked, tests, "{epoch}: host {host:?}, Hero {hero:?}: {:?}", shot.log);
    }
}
