//! The way the computer plans for a joined unit as a whole (GF / AoF Core Rules v3.6.1 p. 2: Hero, Flying, Strider, Difficult and Dangerous
//! Terrain; army books v3.6.1, Traversal): it goes over a wall or through a unit where every member may, and the ground is asked of the one
//! who walks on it. One epoch below the squad's rules spoke for its Hero.
use super::joined_allowance::joined;
use super::joined_passage::{board, ruled};
use super::{joined_charge, joined_charge_offer, *};
use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT as NEW;
use crate::mv::step::{Landing, MoveRules};
use crate::terrain::{Terrain, DANGEROUS, FOREST};

const FLYING: &[&str] = &["Flying"];
const STRIDER: &[&str] = &["Strider"];
const TRAVERSAL: &[&str] = &["Traversal"];
const NONE: &[&str] = &[];

/// Two models of the squad below the line z = 0 and their Hero above it, bases of one inch radius.
fn unit(squad: &[&str], hero: &[&str], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = joined("gf", "robot_legions", squad, hero, epoch);
    st.positions[0] = vec![[0.0, 0.0, -1.1 * IN2M], [0.0, 0.0, -3.2 * IN2M]];
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    ruled(&mut st, |_, _| ());
    (st, statics)
}

/// A Rush of twelve inches straight on.
fn rushed(st: &State, t: &Terrain, epoch: u32) -> Landing {
    let dest = [(12.0 * IN2M) as f32, 0.0, geom::centre(&st.positions[0])[2]];
    MoveRules { rules_epoch: epoch }.plain_move(st, t, 0, dest, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move")
}

/// Ground of one kind from three to fifteen inches before the unit, over the whole table or before the Hero alone.
fn ground(kind: i32, hero_only: bool) -> Terrain {
    let rows = if hero_only { 15..25 } else { 5..25 };
    board(vec![], (16..20).flat_map(|x| rows.clone().map(move |z| [f64::from(x), f64::from(z), f64::from(kind)])).collect())
}

/// The dice of the test for that Rush: as the plan counts them for its log, and as the move rolls them.
fn tested((st, statics): &(State, Vec<UnitStatic>), t: &Terrain, epoch: u32) -> [i64; 2] {
    let (land, mut next) = (rushed(st, t, epoch), st.clone());
    land.place(&mut next);
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, movement: true, ..Seams::default() };
    [land.notes.dangerous_dice, dangerous_dice(statics, st, &next, 0, seams, Some(&land), Cover::Board(t), &mut Default::default(), false)]
}

/// How many models ended beyond `line` inches.
fn beyond(land: &Landing, line: f64) -> usize {
    land.end.iter().filter(|p| f64::from(p[0]) / IN2M > line).count()
}

#[test]
fn a_wall_is_crossed_where_everybody_flies() {
    let wall = board(vec![[[3.0 * IN2M, -23.9 * IN2M], [3.0 * IN2M, 23.9 * IN2M]]], vec![]);
    for (squad, hero, below, now) in [(FLYING, FLYING, 3, 3), (FLYING, NONE, 3, 0), (NONE, FLYING, 0, 0), (NONE, NONE, 0, 0)] {
        for (epoch, over) in [(NEW - 1, below), (NEW, now)] {
            assert_eq!(beyond(&rushed(&unit(squad, hero, epoch).0, &wall, epoch), 3.0), over, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

#[test]
fn a_unit_is_passed_where_everybody_may() {
    let open = board(vec![], vec![]);
    for (squad, hero, below, now) in [(TRAVERSAL, TRAVERSAL, 3, 3), (TRAVERSAL, NONE, 3, 0), (NONE, TRAVERSAL, 0, 0), (FLYING, TRAVERSAL, 3, 3),
        (TRAVERSAL, FLYING, 3, 3), (FLYING, NONE, 3, 0), (NONE, NONE, 0, 0)] {
        for (epoch, over) in [(NEW - 1, below), (NEW, now)] {
            let mut st = unit(squad, hero, epoch).0;
            // shoulder to shoulder from one table edge to the other
            st.positions[3] = (0..23).map(|k| [6.0 * IN2M, 0.0, (f64::from(k) * 2.0 - 22.0) * IN2M]).collect();
            (st.alive[3], st.wounds[3]) = (23, vec![1; 23]);
            Rc::make_mut(&mut st.radii)[3] = vec![IN2M; 23];
            assert_eq!(beyond(&rushed(&st, &open, epoch), 6.0), over, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// Difficult Terrain holds the unit to six inches as soon as one model without Strider or Flying walks into it.
#[test]
fn the_wood_holds_the_unit_for_the_one_it_slows() {
    for (hero_only, squad, hero, below, now) in [(false, STRIDER, STRIDER, 12.0, 12.0), (false, STRIDER, NONE, 12.0, 6.0), (false, NONE, STRIDER, 6.0, 6.0),
        (false, FLYING, STRIDER, 12.0, 12.0), (false, NONE, NONE, 6.0, 6.0), (true, NONE, STRIDER, 6.0, 12.0), (true, NONE, FLYING, 6.0, 12.0),
        (true, STRIDER, NONE, 12.0, 6.0)] {
        for (epoch, inches) in [(NEW - 1, below), (NEW, now)] {
            let land = rushed(&unit(squad, hero, epoch).0, &ground(FOREST, hero_only), epoch);
            assert!((land.arc_in - inches).abs() < 0.1, "wood before the Hero alone {hero_only}, squad {squad:?}, Hero {hero:?}, epoch {epoch}: {}", land.arc_in);
        }
    }
}

/// Dangerous Terrain is tested by the whole unit, one die per wound left, as soon as one model without Flying walks into it.
#[test]
fn dangerous_ground_is_tested_for_the_one_on_foot() {
    for (squad, hero, below, now) in [(FLYING, FLYING, 0, 0), (FLYING, NONE, 0, 3), (NONE, FLYING, 3, 3), (NONE, NONE, 3, 3), (STRIDER, STRIDER, 3, 3),
        (TRAVERSAL, TRAVERSAL, 3, 3)] {
        for (epoch, dice) in [(NEW - 1, below), (NEW, now)] {
            assert_eq!(tested(&unit(squad, hero, epoch), &ground(DANGEROUS, false), epoch), [dice; 2], "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// Who flies himself neither rolls for the ground he starts in, nor does he make the others roll.
#[test]
fn a_flyer_may_start_in_dangerous_ground() {
    let start = board(vec![], (15..25).map(|z| [14.0, f64::from(z), f64::from(DANGEROUS)]).collect()); // three inches behind the line x = 0, the Hero's half
    for (squad, hero, below, now) in [(NONE, FLYING, 3, 0), (NONE, NONE, 3, 3), (FLYING, NONE, 0, 3), (FLYING, FLYING, 0, 0)] {
        for (epoch, dice) in [(NEW - 1, below), (NEW, now)] {
            let mut on = unit(squad, hero, epoch);
            on.0.positions[1][0][0] = -0.5 * IN2M;
            assert_eq!(tested(&on, &start, epoch), [dice; 2], "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}

/// A charge over ten inches: a wood across the whole table with the enemy before the Hero, or one that only the Hero (1) or only his squad (0)
/// has before him, with the enemy behind it.
#[test]
fn the_wood_holds_a_charge_for_the_one_it_slows() {
    for (only, squad, hero, below, now) in [(None, STRIDER, STRIDER, true, true), (None, STRIDER, NONE, true, false), (None, NONE, STRIDER, false, false),
        (None, NONE, NONE, false, false), (Some(1), NONE, STRIDER, false, true), (Some(1), NONE, FLYING, false, true), (Some(1), NONE, NONE, false, false),
        (Some(0), STRIDER, NONE, true, true), (Some(0), NONE, STRIDER, false, false), (Some(0), NONE, NONE, false, false)] {
        for (epoch, wanted) in [(NEW - 1, below), (NEW, now)] {
            let (mut st, statics) = joined_charge_offer::board(squad, hero, 1, 10.0, epoch);
            // the one before the wood stands at z = 0.9, the others keep clear of it, also on the slant to their places beside the enemy
            let at = if only == Some(0) { [0.9, 3.0, -1.9] } else { [-1.9, -4.0, 0.9] };
            for (u, m, z) in [(0, 0, at[0]), (0, 1, at[1]), (1, 0, at[2]), (2, 0, 0.9)] { st.positions[u][m][2] = z * IN2M; }
            ruled(&mut st, |_, _| ());
            let (column, rows) = if only.is_some() { (15.0, 15..25) } else { (16.0, 5..25) };
            let t = board(vec![], rows.map(|z| [column, f64::from(z), f64::from(FOREST)]).collect());
            let told = format!("wood before {only:?} alone, squad {squad:?}, Hero {hero:?}, epoch {epoch}");
            let (far, fought) = joined_charge::charged_over(&t, &st, &statics, epoch);
            assert_eq!(fought, wanted, "{told}: {far:?}");
            assert_eq!(joined_charge_offer::offered_over(&t, true, &st, &statics, epoch), wanted, "offered, {told}");
            // what the search asks beside the charge itself: is a way of eleven inches cut to six?
            let (from, to) = (geom::centre(&st.positions[0]), [(11.0 * IN2M) as f32, 0.0, geom::centre(&st.positions[0])[2]]);
            if only.is_none() {
                // the gate alone lets the unit through for one member who may go his whole way; whether the others can follow is the plan's answer
                let open = squad == STRIDER || (hero == STRIDER && epoch == NEW);
                assert_eq!(!crate::gate::charge_illegal(&st, &statics, &t, 0, 2, 10.0, None, None), open, "the gate, {told}");
                let cut = [crate::gate::reach_capped(&st, &t, 0, 11.0, from, to, epoch), crate::playout::rush_dominated(&st, &statics, &t, 0, geom::to_f64(to), epoch)];
                assert_eq!(cut, [!wanted; 2], "a way of eleven inches, {told}");
            }
        }
    }
}

/// A unit that a spell treats as in Difficult or Dangerous Terrain: one member who has no answer to it is enough.
#[test]
fn a_spell_that_names_the_ground_asks_every_member() {
    for (squad, hero, below, now) in [(STRIDER, STRIDER, (false, true), (false, true)), (STRIDER, NONE, (false, true), (true, true)), (NONE, STRIDER, (true, true), (true, true)),
        (FLYING, FLYING, (false, false), (false, false)), (FLYING, NONE, (false, false), (true, true)), (FLYING, STRIDER, (false, false), (false, true))] {
        for (epoch, held) in [(NEW - 1, below), (NEW, now)] {
            let (mut st, mut statics) = unit(squad, hero, epoch);
            statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
            for ground in [mods::DIFFICULT_TERRAIN_GRANT, mods::DANGEROUS_TERRAIN_GRANT] {
                st.buffs[0].push(mods::LiveMod { grants_rule: Rc::from(ground), attackers: false, name: Rc::from("Mire"), ..joined_charge::rapid_charge_mark() });
            }
            let (difficult, wounds) = terrain_debuff_folds(&statics, &st, 0);
            assert_eq!((difficult, wounds > 0.0), held, "squad {squad:?}, Hero {hero:?}, epoch {epoch}");
        }
    }
}
