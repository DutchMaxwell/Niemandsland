//! A player's drop of a joined unit asks each model for its own rules (GF / AoF Core Rules v3.6.1 p. 2: Hero, Flying, Strider, Difficult
//! Terrain). One epoch below the squad's rules spoke for its Hero.
use super::joined_allowance::{joined, seams};
use super::joined_passage::{board, ruled};
use super::*;
use crate::activation::{check_move, drop_difficult, Check, Drop};
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::terrain::{CellParams, PlainTerrain, Terrain, TierGrid, CONTAINER, FOREST};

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

/// A Rush straight on: the squad (two models below the line z = 0) and the Hero (above it) as far as told.
fn dropped(squad: &[&str], hero: &[&str], epoch: u32, t: &Terrain, squad_in: f64, hero_in: f64) -> (Check, bool) {
    let (mut st, statics) = joined("gf", "robot_legions", squad, hero, epoch);
    st.positions[0] = vec![[0.0, 0.0, -1.1 * IN2M], [0.0, 0.0, -3.2 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    ruled(&mut st, |_, _| ());
    let placed = [(0, squad_in), (1, hero_in)].into_iter().flat_map(|(u, inches)| st.positions[u].iter().map(move |p| [p[0] + inches * IN2M, p[1], p[2]])).collect();
    let drop = Drop { mode: RUSH, placed, ..Default::default() };
    (check_move(&statics, &st, 0, seams(epoch), t, &drop, true), drop_difficult(&st, 0, t, &drop, seams(epoch)))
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
}

/// Climbing a container costs its height, twice on the way over it. Who flies himself pays nothing, whoever else of the unit does.
#[test]
fn a_flyer_pays_for_no_climb() {
    let e = |ax: f64, az: f64, bx: f64, bz: f64| [[ax * IN2M, az * IN2M], [bx * IN2M, bz * IN2M]];
    let container = board(vec![e(3.0, 0.0, 6.0, 0.0), e(6.0, 0.0, 6.0, 3.0), e(6.0, 3.0, 3.0, 3.0), e(3.0, 3.0, 3.0, 0.0)], vec![[16.0, 15.0, f64::from(CONTAINER)]]);
    for (squad, hero, below, now) in [(FLYING, NONE, "", "ah"), (NONE, FLYING, "a", ""), (FLYING, FLYING, "", ""), (NONE, NONE, "a", "ah")] {
        for (epoch, who) in [(NEW - 1, below), (NEW, now)] {
            let said = refusal(dropped(squad, hero, epoch, &container, 9.0, 9.0).0);
            let paid = if who.is_empty() { String::new() } else { format!("{who}: a model moved 14.0\" - the Rush allowance is 12.0\".") };
            assert_eq!(said, paid, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}
