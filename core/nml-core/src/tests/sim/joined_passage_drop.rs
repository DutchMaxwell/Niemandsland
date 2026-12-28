//! A player's drop of a joined unit asks each model for its own rules (GF / AoF Core Rules v3.6.1 p. 2: Hero, Flying, Strider, Difficult
//! Terrain). One epoch below the squad's rules spoke for its Hero.
use super::joined_allowance::{joined, seams};
use super::joined_passage::{board, ruled};
use super::*;
use crate::activation::{check_landed_move, check_move, drop_difficult, stepped_on_hold, Check, Drop, Input};
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
use crate::start_rolls::StartInches;
use crate::terrain::{CellParams, PlainTerrain, Terrain, TierGrid, CONTAINER, DANGEROUS, FOREST};

const FLYING: &[&str] = &["Flying"];
const STRIDER: &[&str] = &["Strider"];
const NONE: &[&str] = &[];

/// The rows of the board before the Hero alone or before the squad alone, counted from the middle of the table.
fn rows(hero: bool) -> std::ops::Range<i32> {
    if hero { 0..1 } else { -2..0 }
}

/// A wood from three to six inches before one of the two.
fn wood(hero: bool) -> Terrain {
    board(vec![], rows(hero).map(|z| [16.0, f64::from(15 + z), f64::from(FOREST)]).collect())
}

/// A house from three to six inches before one of the two.
fn house(hero: bool) -> Terrain {
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    let tiers = Some(TierGrid { nx: 24, nz: 16, cell_in: 3.0, level_in: vec![0.0; 384], ladders: vec![], stairs: vec![] });
    let solid_cells = rows(hero).map(|z| ((8 + z) * 24 + 13) as u16).collect();
    Terrain::build(&PlainTerrain { solid_cells, tiers, cell_params, ..Default::default() })
}

/// The squad (two models below the line z = 0) and its Hero (above it).
fn unit(squad: &[&str], hero: &[&str], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = joined("gf", "robot_legions", squad, hero, epoch);
    st.positions[0] = vec![[0.0, 0.0, -1.1 * IN2M], [0.0, 0.0, -3.2 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    ruled(&mut st, |_, _| ());
    (st, statics)
}

/// A Rush straight on, the squad and the Hero as far as told.
fn dropped(squad: &[&str], hero: &[&str], epoch: u32, t: &Terrain, squad_in: f64, hero_in: f64) -> (Check, bool) {
    let (st, statics) = unit(squad, hero, epoch);
    let placed = [(0, squad_in), (1, hero_in)].into_iter().flat_map(|(u, inches)| st.positions[u].iter().map(move |p| [p[0] + inches * IN2M, p[1], p[2]])).collect();
    answers(&st, &statics, epoch, t, &Drop { mode: RUSH, placed, ..Default::default() })
}

/// What the check of the drop says, and whether the ruler shows the six inches. From the new epoch the check of the step says the same.
fn answers(st: &State, statics: &[UnitStatic], epoch: u32, t: &Terrain, drop: &Drop) -> (Check, bool) {
    let drawn = check_move(statics, st, 0, seams(epoch), t, drop, true);
    if epoch >= NEW { assert_eq!(check_landed_move(statics, st, 0, seams(epoch), t, drop, true), drawn, "both checks"); }
    (drawn, drop_difficult(st, 0, t, drop, seams(epoch)))
}

fn refusal(check: Check) -> String {
    match check { Check::Refused { reason } => reason, _ => String::new() }
}

/// The lines about Strider a drop writes.
fn strides(check: Check) -> Vec<String> {
    match check { Check::Ok { lines } => lines.into_iter().filter(|l| l.rule == "strider").map(|l| l.text).collect(), Check::Refused { reason } => panic!("{reason}") }
}

/// Nobody walks through a house. The Flying of the squad takes no Hero through it, and his own does.
#[test]
fn only_his_own_flying_takes_a_model_through_a_house() {
    for (before_hero, squad, hero, below, now) in [
        (true, FLYING, NONE, true, false), (true, NONE, FLYING, false, true), (true, FLYING, FLYING, true, true), (true, NONE, NONE, false, false),
        (false, FLYING, NONE, true, true), (false, NONE, FLYING, false, false),
    ] {
        for (epoch, passes) in [(NEW - 1, below), (NEW, now)] {
            let said = refusal(dropped(squad, hero, epoch, &house(before_hero), 9.0, 9.0).0);
            assert_eq!(said.is_empty(), passes, "house before the Hero {before_hero}, squad {squad:?}, Hero {hero:?}, epoch {epoch}: {said}");
            assert!(passes || said.contains("a building is impassable"), "{said}");
        }
    }
}

/// Difficult Terrain holds the whole unit to six inches as soon as one model without Strider or Flying walks into it; the ruler that shows
/// the player how far he may draw reads the same.
#[test]
fn the_wood_holds_the_drop_for_the_one_it_slows() {
    for (before_hero, squad, hero, below, now) in [
        (true, NONE, STRIDER, true, false), (true, NONE, FLYING, true, false), (true, STRIDER, NONE, false, true), (true, FLYING, STRIDER, false, false),
        (true, NONE, NONE, true, true), (false, STRIDER, NONE, false, false), (false, NONE, STRIDER, true, true),
    ] {
        for (epoch, held) in [(NEW - 1, below), (NEW, now)] {
            let (check, shown) = dropped(squad, hero, epoch, &wood(before_hero), 9.0, 9.0);
            let (told, said) = (format!("wood before the Hero {before_hero}, squad {squad:?}, Hero {hero:?}, epoch {epoch}"), refusal(check));
            assert_eq!((!said.is_empty(), shown), (held, held), "{told}: {said}");
            assert!(!held || said.contains("allowance is 6.0\" in Difficult terrain"), "{told}: {said}");
            assert!(!held || refusal(dropped(squad, hero, epoch, &wood(before_hero), 6.0, 6.0).0).is_empty(), "{told}: six inches are free");
        }
    }
}

/// A Hero who only stands in a wood holds nobody. Half an inch of his own in it holds the whole unit, unless he has Strider himself.
#[test]
fn a_hero_who_stays_in_the_wood_holds_nobody() {
    let wood = board(vec![], [14.0, 15.0].map(|x| [x, 15.0, f64::from(FOREST)]).to_vec());
    for (squad, hero, inches, below, now) in [(NONE, NONE, 0.0, false, false), (NONE, NONE, 0.5, true, true), (STRIDER, NONE, 0.0, false, false),
        (STRIDER, NONE, 0.5, false, true), (NONE, STRIDER, 0.5, true, false)] {
        for (epoch, held) in [(NEW - 1, below), (NEW, now)] {
            assert_eq!(dropped(squad, hero, epoch, &wood, 9.0, inches).1, held, "squad {squad:?}, Hero {hero:?} walks {inches}, epoch {epoch}");
        }
    }
    // the same when his way is sent as a point he never left
    let (st, statics) = unit(STRIDER, NONE, NEW);
    let ways: Vec<[[f64; 2]; 2]> = st.positions[..2].concat().iter().zip([9.0, 9.0, 0.0]).map(|(p, d)| [[p[0], p[2]], [p[0] + d * IN2M, p[2]]]).collect();
    let drop = Drop { mode: RUSH, placed: ways.iter().map(|w| [w[1][0], 0.0, w[1][1]]).collect(), trails: ways.iter().map(|w| w.to_vec()).collect(), ..Default::default() };
    let (check, held) = answers(&st, &statics, NEW, &wood, &drop);
    assert_eq!((refusal(check), held), (String::new(), false));
}

/// Below the new epoch the check of the step measured the squad alone: a Hero on foot whom his flying squad brought through a house, and one
/// whom the first check had refused, both went through. Recorded games keep that answer.
#[test]
fn the_check_of_the_step_measures_the_hero_too() {
    for (squad, hero, now) in [(FLYING, NONE, false), (NONE, FLYING, true), (NONE, NONE, false)] {
        for (epoch, passes) in [(NEW - 1, true), (NEW, now)] {
            let (st, statics) = unit(squad, hero, epoch);
            let placed = st.positions[..2].concat().iter().map(|p| [p[0] + 9.0 * IN2M, p[1], p[2]]).collect();
            let check = check_landed_move(&statics, &st, 0, seams(epoch), &house(true), &Drop { mode: RUSH, placed, ..Default::default() }, true);
            assert_eq!(refusal(check).is_empty(), passes, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// The log names the member that Strider kept out of the cap, and how far that one went.
#[test]
fn strider_names_the_one_who_walked_through_the_wood() {
    let line = |who: &str| vec![format!("Strider: {who} moves 9.0\" through Difficult terrain, not held to 6\"")];
    for (squad, hero, squad_in, hero_in, below, now) in [
        (STRIDER, STRIDER, 9.0, 9.0, line("a"), line("ah")), (NONE, STRIDER, 12.0, 9.0, vec![], line("ah")), (STRIDER, FLYING, 9.0, 9.0, line("a"), vec![]),
        (NONE, STRIDER, 9.0, 6.0, vec![], vec![]),
    ] {
        for (epoch, lines) in [(NEW - 1, &below), (NEW, &now)] {
            if epoch < NEW && squad.is_empty() { continue; } // held to six inches there
            assert_eq!(&strides(dropped(squad, hero, epoch, &wood(true), squad_in, hero_in).0), lines, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
    // One of the squad stands in the wood, his way a point he never left, and the other goes nine inches beside it: nobody went through.
    let (mut st, statics) = unit(STRIDER, NONE, NEW);
    st.positions[0][1][2] = -5.0 * IN2M;
    let ways: Vec<[[f64; 2]; 2]> = st.positions[..2].concat().iter().zip([0.0, 9.0, 0.0]).map(|(p, d)| [[p[0], p[2]], [p[0] + d * IN2M, p[2]]]).collect();
    let drop = Drop { mode: RUSH, placed: ways.iter().map(|w| [w[1][0], 0.0, w[1][1]]).collect(), trails: ways.iter().map(|w| w.to_vec()).collect(), ..Default::default() };
    let beside = board(vec![], [14.0, 15.0].map(|x| [x, 14.0, f64::from(FOREST)]).to_vec());
    assert_eq!(strides(answers(&st, &statics, NEW, &beside, &drop).0), Vec::<String>::new());
}

/// A container from three to six inches before the Hero.
fn container() -> Terrain {
    let e = |ax: f64, az: f64, bx: f64, bz: f64| [[ax * IN2M, az * IN2M], [bx * IN2M, bz * IN2M]];
    board(vec![e(3.0, 0.0, 6.0, 0.0), e(6.0, 0.0, 6.0, 3.0), e(6.0, 3.0, 3.0, 3.0), e(3.0, 3.0, 3.0, 0.0)], vec![[16.0, 15.0, f64::from(CONTAINER)]])
}

/// Climbing a container costs its height, twice on the way over it. Who flies himself pays nothing, whoever else of the unit does.
#[test]
fn a_flyer_pays_for_no_climb() {
    let container = container();
    for (squad, hero, below, now) in [(FLYING, NONE, "", "ah"), (NONE, FLYING, "a", ""), (FLYING, FLYING, "", ""), (NONE, NONE, "a", "ah")] {
        for (epoch, who) in [(NEW - 1, below), (NEW, now)] {
            let said = refusal(dropped(squad, hero, epoch, &container, 9.0, 9.0).0);
            let paid = if who.is_empty() { String::new() } else { format!("{who}: a model moved 14.0\" - the Rush allowance is 12.0\".") };
            assert_eq!(said, paid, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// A unit that moved no further than the inches it rolled still holds. Those inches count for each model as its own way does: ten rolled, nine
/// walked, and the climb over the container on top for a Hero on foot.
#[test]
fn a_step_on_a_hold_counts_the_climb_of_the_one_who_climbs() {
    let epoch = crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD;
    for (squad, hero, holds) in [(FLYING, NONE, false), (NONE, FLYING, true), (FLYING, FLYING, true), (NONE, NONE, false)] {
        assert_eq!(still_holds(&unit(squad, hero, epoch).0, 10.0, 9.0, &container()), holds, "squad {squad:?}, Hero {hero:?}");
    }
}

/// Does the unit still hold after everybody of it went `inches` straight on, with `roll` inches rolled for each member?
fn still_holds(st: &State, roll: f64, inches: f64, ground: &Terrain) -> bool {
    let at = st.positions[..2].concat().iter().map(|p| [p[0] + inches * IN2M, p[1], p[2]]).collect();
    let own = (0..2).map(|u| (st.key(u).to_string(), roll)).collect();
    let t = [Input::Paid { start: true, dangerous: false, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: StartInches { unit: 0.0, own } },
        Input::Placed { at, trails: vec![], pose: None, free: false }];
    stepped_on_hold(st, 0, HOLD, &t, seams(crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD), ground)
}

/// A joined Hero who is the last of his unit is asked under the squad's name and holds on the same roll.
#[test]
fn the_last_hero_of_a_unit_holds_on_his_step() {
    let (mut st, _) = unit(NONE, NONE, crate::acts::PENDING_EPOCH_BOUNDING_ON_HOLD);
    (st.positions[0], st.wounds[0], st.alive[0]) = (vec![], vec![], 0);
    Rc::make_mut(&mut st.radii)[0].clear();
    assert_eq!([1.0, 2.0, 3.0].map(|inches| still_holds(&st, 2.0, inches, &board(vec![], vec![]))), [true, true, false]);
}

/// The Dangerous Terrain test of a move by hand, answered with `faces`: the squad goes nine inches straight on, the Hero by way of `via`.
fn tested(on: &(State, Vec<UnitStatic>), t: &Terrain, epoch: u32, inches: f64, via: Option<[f64; 2]>, faces: &[Vec<u8>]) -> DangerousStep {
    let (st, statics) = on;
    let from = st.positions[..2].concat();
    let to: Vec<[f64; 3]> = from.iter().map(|p| [p[0] + inches * IN2M, p[1], p[2]]).collect();
    let trails = from.iter().zip(&to).enumerate().map(|(i, (a, b))| {
        let bend = via.filter(|_| i == 2).map(|v| [v[0] * IN2M, v[1] * IN2M]);
        std::iter::once([a[0], a[2]]).chain(bend).chain(std::iter::once([b[0], b[2]])).collect()
    }).collect();
    let args = DangerousArgs { walked: Some((to, if inches > 0.0 { trails } else { vec![] })), ..Default::default() };
    step_dangerous(statics, st, "a", t, &args, seams(epoch), faces, "auto")
}

fn owed(step: DangerousStep) -> i64 {
    match step { DangerousStep::NeedRoll { count, .. } => count, DangerousStep::Done { .. } => 0, other => panic!("{other:?}") }
}

/// The way counts, not the line between its ends: a Hero who walks a bend through Dangerous Terrain makes the unit test, one who flies does not.
#[test]
fn a_bend_through_dangerous_ground_is_tested_for_the_walker() {
    let t = board(vec![], vec![[16.0, 17.0, f64::from(DANGEROUS)]]);
    for (squad, hero, below, now) in [(FLYING, NONE, 0, 3), (NONE, FLYING, 3, 0), (NONE, NONE, 3, 3), (FLYING, FLYING, 0, 0)] {
        for (epoch, dice) in [(NEW - 1, below), (NEW, now)] {
            let on = unit(squad, hero, epoch);
            let told = format!("squad {squad:?}, Hero {hero:?}, epoch {epoch}");
            assert_eq!(owed(tested(&on, &t, epoch, 9.0, Some([4.5, 7.5]), &[])), dice, "{told}");
            assert_eq!(owed(tested(&on, &t, epoch, 9.0, None, &[])), 0, "straight on: {told}");
        }
    }
}

/// Who stands in it owes the same test whether he stays or walks out.
#[test]
fn standing_in_dangerous_ground_and_leaving_it_are_one_test() {
    let t = board(vec![], vec![[15.0, 15.0, f64::from(DANGEROUS)], [14.0, 15.0, f64::from(DANGEROUS)]]);
    for (squad, hero, below, now) in [(FLYING, NONE, 0, 3), (NONE, FLYING, 3, 0), (NONE, NONE, 3, 3)] {
        for (epoch, dice) in [(NEW - 1, below), (NEW, now)] {
            let on = unit(squad, hero, epoch);
            assert_eq!([0.0, 9.0].map(|inches| owed(tested(&on, &t, epoch, inches, None, &[]))), [dice; 2], "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// The test is the whole unit's: the plain Hero triggers it, and the wound falls on a model of his Flying squad.
#[test]
fn a_flyer_falls_to_the_test_of_a_hero_on_foot() {
    let t = board(vec![], vec![[16.0, 15.0, f64::from(DANGEROUS)]]);
    match tested(&unit(FLYING, NONE, NEW), &t, NEW, 9.0, None, &[vec![1, 6, 6]]) {
        DangerousStep::Done { state, wounds_landed, .. } => assert_eq!((wounds_landed, state.alive[0], state.alive[1]), (1, 1, 1)),
        other => panic!("{other:?}"),
    }
}
