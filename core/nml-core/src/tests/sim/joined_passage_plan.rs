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
    unit_of(["gf", "robot_legions"], squad, hero, epoch)
}

/// The same with the army book of `game`: its system and faction.
fn unit_of(game: [&str; 2], squad: &[&str], hero: &[&str], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = joined(game[0], game[1], squad, hero, epoch);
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
    for (squad, hero, below, now) in [(FLYING, FLYING, 3, 3), (FLYING, NONE, 3, 0), (NONE, FLYING, 0, 0), (NONE, NONE, 0, 0),
        (FLYING, TRAVERSAL, 3, 0), (TRAVERSAL, FLYING, 0, 0), (TRAVERSAL, TRAVERSAL, 0, 0)] {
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
            for game in [["gf", "robot_legions"], ["aof", "human_empire"]] {
                let land = rushed(&unit_of(game, squad, hero, epoch).0, &ground(FOREST, hero_only), epoch);
                assert!((land.arc_in - inches).abs() < 0.1, "{game:?}, wood before the Hero alone {hero_only}, squad {squad:?}, Hero {hero:?}, epoch {epoch}: {}", land.arc_in);
            }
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
            let far = rushed(&st, &board(vec![], vec![]), epoch).arc_in;
            assert!((far - if held.0 { 6.0 } else { 12.0 }).abs() < 0.1, "a Rush on open ground, squad {squad:?}, Hero {hero:?}, epoch {epoch}: {far}");
        }
    }
}

/// A wood that only those walk through whom it does not hold costs nobody an inch, wherever each model of the unit ends: with the end of the
/// Rush inside the wood and beyond it. Neither does it make the search give up the Rush. Before the one it holds it still holds all.
#[test]
fn a_wood_under_the_strider_alone_costs_nobody_an_inch() {
    for (squad, hero, below, now) in [(STRIDER, NONE, 12.0, 12.0), (NONE, STRIDER, 6.0, 12.0), (NONE, NONE, 6.0, 6.0)] {
        for (deep, held) in [(18, false), (20, false), (18, true), (20, true)] {
            // the rows before the one the wood does not hold, or before the other
            let rows = if (hero == STRIDER) != held { 15..25 } else { 5..15 };
            let t = board(vec![], (16..deep).flat_map(|x| rows.clone().map(move |z| [f64::from(x), f64::from(z), f64::from(FOREST)])).collect());
            for (epoch, inches) in [(NEW - 1, below), (NEW, if held { 6.0 } else { now })] {
                let st = unit(squad, hero, epoch).0;
                let all: Vec<[f64; 3]> = st.positions[..2].concat();
                let (from, squad_from) = (geom::centre(&all), geom::centre(&st.positions[0]));
                let to = |c: V3| [c[0] + (12.0 * IN2M) as f32, 0.0, c[2]];
                let told = format!("squad {squad:?}, Hero {hero:?}, wood to column {deep}, before the held one {held}, epoch {epoch}");
                let land = MoveRules { rules_epoch: epoch }.plain_move(&st, &t, 0, to(from), 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move");
                if epoch == NEW && (squad, hero) != (NONE, NONE) {
                    let gone: Vec<f64> = land.end.iter().zip(&all).map(|(e, s)| (f64::from(e[0]) - s[0]) / IN2M).collect();
                    // held, the way to the goal may bend a little on its six inches
                    let least = inches - if held { 1.0 } else { 0.3 };
                    assert!(land.arc_in < inches + 0.01 && gone.iter().all(|g| (least..inches + 0.01).contains(g)), "{gone:?}, {told}");
                    let cut = [crate::gate::reach_capped(&st, &t, 0, 12.0, squad_from, to(squad_from), epoch),
                        crate::playout::rush_dominated(&st, &unit(squad, hero, epoch).1, &t, 0, geom::to_f64(to(squad_from)), epoch)];
                    // the first probe also tries a way round, four inches aside: where the wood ends before the goal it may find one
                    assert_eq!(cut, [held && (deep == 20 || cut[0]), held], "{told}");
                } else {
                    assert!((land.arc_in - inches).abs() < 0.1, "{}, {told}", land.arc_in);
                }
            }
        }
    }
}

/// Three models one behind the other rush twelve inches past a wood. Whether it costs them the Rush, the search asks of every model that it
/// would hold, from where that model stands and with its own base: not of the middle of the squad, nor of the widest base.
#[test]
fn the_search_asks_each_model_the_wood_would_hold() {
    // [squad, Hero], how far the two of the squad stand from him, his radius, the wood from z to z, is anybody held?
    for (squad, hero, gap, r, wood, held) in [(NONE, STRIDER, 2.6, 1.0, [-1.4, 1.4], false), (STRIDER, NONE, 2.4, 0.5, [0.8, 3.4], false),
        (NONE, STRIDER, 2.6, 1.0, [1.7, 4.0], true), (STRIDER, NONE, 2.4, 0.5, [0.3, 3.4], true)] {
        let (mut st, statics) = unit(squad, hero, NEW);
        st.positions[0] = vec![[0.0, 0.0, -gap * IN2M], [0.0, 0.0, gap * IN2M]];
        st.positions[1] = vec![[0.0; 3]];
        (Rc::make_mut(&mut st.radii)[0], Rc::make_mut(&mut st.radii)[1], st.charge_probe_r[0]) = (vec![IN2M; 2], vec![r * IN2M], IN2M);
        let patch = crate::terrain::Obb { c: [9.0 * IN2M, (wood[0] + wood[1]) / 2.0 * IN2M], he: [6.0 * IN2M, (wood[1] - wood[0]) / 2.0 * IN2M], yaw: 0.0, kind: FOREST, slabs: vec![] };
        let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
        let t = Terrain::build(&crate::terrain::PlainTerrain { sandbox: vec![patch], cell_params, ..Default::default() });
        let to = [(12.0 * IN2M) as f32, 0.0, 0.0];
        let land = MoveRules { rules_epoch: NEW }.plain_move(&st, &t, 0, to, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move");
        let gone: Vec<f64> = land.end.iter().map(|e| f64::from(e[0]) / IN2M).collect();
        let told = format!("squad {squad:?}, Hero {hero:?}, wood {wood:?}: {gone:?}");
        assert!(held || gone.iter().all(|g| (g - 12.0).abs() < 0.05), "{told}");
        assert_eq!([crate::gate::reach_capped(&st, &t, 0, 12.0, [0.0; 3], to, NEW),
            crate::playout::rush_dominated(&st, &statics, &t, 0, geom::to_f64(to), NEW)], [held; 2], "{told}");
    }
}

/// A line of five, the Hero at its right end. A corner of a wood reaches into the way of the outer model that has no Strider, and the model
/// at the other end starts in a small wood. The one steps past the corner, the other's wood holds nobody, and all rush twelve inches.
/// Where nobody has Strider the small wood holds them all to six.
#[test]
fn the_held_one_steps_past_the_corner_of_a_wood() {
    for (squad, hero, reach) in [(STRIDER, NONE, 12.0), (NONE, STRIDER, 12.0), (NONE, NONE, 6.0)] {
        let mut st = unit(squad, hero, NEW).0;
        let (at, side) = (|x: f64| [x * IN2M, 0.0, 0.0], if hero.is_empty() { 1.0 } else { -1.0 });
        // the one without Strider has room to step aside
        let ends = if side > 0.0 { [-3.0, 3.7] } else { [-3.7, 3.0] };
        (st.positions[0], st.positions[1]) = ([ends[0], -1.5, 0.0, 1.5].map(at).to_vec(), vec![at(ends[1])]);
        (st.alive[0], st.wounds[0]) = (4, vec![1; 4]);
        (Rc::make_mut(&mut st.radii)[0], Rc::make_mut(&mut st.radii)[1]) = (vec![0.016; 4], vec![0.016]);
        let wood = |x: f64, z: f64, he: [f64; 2]| crate::terrain::Obb { c: [side * x * IN2M, z * IN2M], he: he.map(|h| h * IN2M), yaw: 0.0, kind: FOREST, slabs: vec![] };
        let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
        let woods = Terrain::build(&crate::terrain::PlainTerrain { sandbox: vec![wood(5.5, 5.0, [1.5, 1.0]), wood(-3.0, 0.0, [0.7, 0.7])], cell_params, ..Default::default() });
        let land = MoveRules { rules_epoch: NEW }.plain_move(&st, &woods, 0, [0.0, 0.0, (14.0 * IN2M) as f32], 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move");
        let gone: Vec<f64> = land.end.iter().map(|e| f64::from(e[2]) / IN2M).collect();
        assert!(gone.iter().all(|g| (reach - 0.5..reach + 0.01).contains(g)) && land.arc_in < reach + 0.01, "squad {squad:?}, Hero {hero:?}: {gone:?}");
    }
}

/// A straggler of a squad with Strider walks back to the others while the Hero on foot stands in a wood. He holds them to six inches as soon
/// as he has to walk in it himself, not by standing there. A unit without a Hero is counted as ever: who stands in the wood holds it.
#[test]
fn a_hero_who_stands_in_a_wood_does_not_hold_the_regroup() {
    // x from -6" to 0", z from -3" to 3": under the Hero alone, and under the model beside him, whom it does not hold
    let wood = board(vec![], [13.0, 14.0].iter().flat_map(|&x| [[x, 14.0, f64::from(FOREST)], [x, 15.0, f64::from(FOREST)]]).collect());
    for (joined, at, holds) in [(true, -2.1, [false, false]), (true, -3.9, [false, true]), (false, -2.1, [true, true])] {
        for (epoch, holds) in [NEW - 1, NEW].into_iter().zip(holds) {
            let mut st = unit(if joined { STRIDER } else { NONE }, NONE, epoch).0;
            st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, 2.1 * IN2M], [11.0 * IN2M, 0.0, 0.0]];
            let last = vec![[at * IN2M, 0.0, 0.0]];
            if joined { st.positions[1] = last } else {
                st.positions[0].extend(last);
                (st.attached, st.attached_to, st.alive[1]) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]), 0);
                st.positions[1].clear();
            }
            let n = st.positions[0].len();
            (st.alive[0], st.wounds[0]) = (n as i64, vec![1; n]);
            Rc::make_mut(&mut st.radii)[0] = vec![IN2M; n];
            let stay = geom::centre(&st.positions[..2].concat());
            let land = MoveRules { rules_epoch: epoch }.plain_move(&st, &wood, 0, stay, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move");
            let pulled = 11.0 - f64::from(land.end[2][0]) / IN2M;
            assert_eq!(pulled < 6.1, holds, "joined {joined}, last model at {at}, epoch {epoch}: {pulled}");
        }
    }
}

/// A line of four and their Hero at its right end rush twelve inches. A patch of Dangerous ground reaches into the way of the Hero alone, or
/// into that of the model at the other end. The unit steps aside for the one who would have to test there, and goes straight on over ground
/// that asks nobody.
#[test]
fn a_detour_is_made_for_the_one_who_would_test() {
    for (squad, hero, below, now) in [(NONE, NONE, [true, true], [true, true]), (FLYING, NONE, [false, false], [true, false]),
        (NONE, FLYING, [true, true], [false, true]), (FLYING, FLYING, [false, false], [false, false])] {
        for (epoch, aside) in [(NEW - 1, below), (NEW, now)] {
            for (x, aside) in [4.0, -4.0].into_iter().zip(aside) {
                let mut st = unit(squad, hero, epoch).0;
                let line = |k: i32| [f64::from(k) * 1.5 * IN2M, 0.0, 0.0];
                (st.positions[0], st.positions[1]) = ((-2..2).map(line).collect(), vec![line(2)]);
                (st.alive[0], st.wounds[0]) = (4, vec![1; 4]);
                (Rc::make_mut(&mut st.radii)[0], Rc::make_mut(&mut st.radii)[1]) = (vec![0.016; 4], vec![0.016]);
                let patch = crate::terrain::Obb { c: [x * IN2M, 6.0 * IN2M], he: [1.5 * IN2M, 2.0 * IN2M], yaw: 0.0, kind: DANGEROUS, slabs: vec![] };
                let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
                let t = Terrain::build(&crate::terrain::PlainTerrain { sandbox: vec![patch], cell_params, ..Default::default() });
                let dest = [0.0, 0.0, (14.0 * IN2M) as f32];
                let land = MoveRules { rules_epoch: epoch }.plain_move(&st, &t, 0, dest, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a move");
                let shift = land.end.iter().map(|p| f64::from(p[0])).sum::<f64>() / 5.0 / IN2M;
                let told = format!("squad {squad:?}, Hero {hero:?}, patch at {x}, epoch {epoch}: {:?}, {shift} inches aside", land.notes.detour.map(|d| d.shift_in));
                assert_eq!((land.notes.detour.is_some(), shift * x < -0.4 * x.abs(), land.notes.dangerous_models), (aside, aside, 0), "{told}");
            }
        }
    }
}

/// After a melee with a wide enemy line, close behind the unit a wall or a friend's line from one table edge to the other: the inch is found
/// on the far side, and only where every member gets there.
#[test]
fn the_step_back_goes_where_everybody_may() {
    let line = |x: f64| (0..23).map(|k| [x * IN2M, 0.0, (f64::from(k) * 2.0 - 22.0) * IN2M]).collect::<Vec<_>>();
    // [over a wall, through a friend], for the squad's rules and for everybody's
    for (squad, hero, below, now) in [(FLYING, FLYING, [true, true], [true, true]), (FLYING, NONE, [true, true], [false, false]),
        (NONE, FLYING, [false, false], [false, false]), (FLYING, TRAVERSAL, [true, true], [false, true]),
        (TRAVERSAL, FLYING, [false, true], [false, true]), (NONE, NONE, [false, false], [false, false])] {
        for (epoch, clear) in [(NEW - 1, below), (NEW, now)] {
            for (friend, clear) in [false, true].into_iter().zip(clear) {
                let mut st = unit(squad, hero, epoch).0;
                st.player = vec![1, 1, 2, 1];
                for (v, x) in [(2, 2.0), (3, if friend { -2.3 } else { -30.0 })] {
                    st.positions[v] = line(x);
                    (st.alive[v], st.wounds[v]) = (23, vec![1; 23]);
                    Rc::make_mut(&mut st.radii)[v] = vec![IN2M; 23];
                }
                let walls = if friend { vec![] } else { vec![[[-1.2 * IN2M, -23.9 * IN2M], [-1.2 * IN2M, 23.9 * IN2M]]] };
                let seams = Seams { rules_epoch: epoch, hero_attach: true, movement: true, ..Seams::default() };
                let end = solve_post_melee_separation(&st, &board(walls, vec![]), 0, 2, seams).expect("somewhere to step");
                assert_eq!(end.separated_1in, clear, "squad {squad:?}, Hero {hero:?}, friend {friend}, epoch {epoch}: {} inches", end.dist_in);
            }
        }
    }
}
