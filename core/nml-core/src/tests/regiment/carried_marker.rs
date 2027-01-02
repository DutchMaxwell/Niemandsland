//! A marker that is carried along and the table edge, in AoF: Regiments from epoch 279: "within 6 inches of the edge" counts from the carrier's
//! real base, turned with its block, and no longer from a circle (AoF: Regiments Advanced Rules v3.6.1 p.5). Places in millimetres.
use super::marker_control::{alone, led, sized, CORNER};
use super::*;
use crate::acts::PENDING_EPOCH_REGIMENT_MARKER_CONTROL as NEW;
use crate::mission::role_winner;
use crate::score::role_term;

/// Half the 72 x 48 inch table less the 6 inches: a base that gets this far along x, along z, is within 6 inches of that edge.
const X: f64 = 914.4 - 152.4;
const Z: f64 = 609.6 - 152.4;

/// Unit `k` of player 1, the attacker, carries the marker; the board is moved until its first model stands at `x`, `z`.
fn carries(st: &State, k: usize, [x, z]: [f64; 2], epoch: u32) -> State {
    let mut st = st.clone();
    (st.command_epoch, st.attacker) = (epoch, 1);
    let from = st.positions[k][0];
    for p in st.positions.iter_mut().flatten() { *p = [p[0] - from[0] + x / 1000.0, 0.0, p[2] - from[2] + z / 1000.0]; }
    st.objectives = vec![crate::state::Objective { pos: st.positions[k][0], owner: 1 }];
    st.markers_meta = vec![crate::state::Marker { carry: true, carried_by: k as i64, ..Default::default() }];
    st
}

/// What it is, the board, who carries, where his first model stands, whether the marker is out from 279 on and whether below.
type Row = (&'static str, State, usize, [f64; 2], bool, bool);

#[test]
fn a_carried_marker_reaches_the_edge_from_its_carriers_real_base() {
    let rows: [Row; 10] = [
        ("a turned corner at 6 inches", alone(1, 1, 45.0), 0, [X - CORNER, 0.0], true, false),
        ("0.1 mm short of it", alone(1, 1, 45.0), 0, [X - CORNER - 0.1, 0.0], false, false),
        ("a turned corner at the long edge", alone(1, 1, 45.0), 0, [0.0, -(Z - CORNER)], true, false),
        ("a straight side at 6 inches", alone(1, 1, 0.0), 0, [X - 12.5, 0.0], true, true),
        ("the short side of a long base", sized(25.0, 50.0, 0.0), 0, [X - 12.5 - 1.0, 0.0], false, true),
        ("the long side towards the long edge", sized(25.0, 50.0, 0.0), 0, [0.0, Z - 25.0], true, true),
        ("the long base turned by 90 degrees", sized(25.0, 50.0, 90.0), 0, [X - 25.0, 0.0], true, true),
        ("and its short side", sized(25.0, 50.0, 90.0), 0, [0.0, Z - 12.5 - 1.0], false, true),
        ("a Hero in a turned block", led(), 3, [X - CORNER, 0.0], true, false),
        ("a unit outside a block", { let mut st = alone(1, 1, 45.0); st.regiment[0] = None; st }, 0, [X - CORNER, 0.0], false, false),
    ];
    for (what, st, k, at, new, old) in rows {
        for (epoch, out) in [(NEW, new), (NEW - 1, old)] {
            let st = carries(&st, k, at, epoch);
            assert_eq!(role_winner("extract", &st, 0, 72.0, 48.0), Some(if out { "p1" } else { "p2" }), "{what} at {epoch}");
            // the other mission asks for the edge across from where the defender started, and there the defender wins
            let edge = if at[0] != 0.0 { -2.0 * at[0].signum() } else { -at[1].signum() } as i64;
            assert_eq!(role_winner("escort", &st, edge, 72.0, 48.0), Some(if out { "p2" } else { "p1" }), "{what} at {epoch}, escort");
        }
    }
}

/// A marker is carried by the unit: whichever of its bases is nearest to the edge counts, a joined Hero's too, in any order of the models.
#[test]
fn the_nearest_base_of_the_whole_block_counts() {
    let pair = |second: f64| { let mut st = alone(2, 2, 0.0); st.positions[0] = vec![[0.0; 3], [second, 0.0, 0.0]]; st };
    let hero = |unit: f64, hero: f64| { let mut st = led(); (st.positions[0][0], st.positions[3][0]) = ([unit, 0.0, 0.0], [hero, 0.0, 0.0]); st };
    for (what, st, k, reach) in [
        ("the second model", pair(0.025), 0, 25.0 + 12.5), ("the first model", pair(-0.025), 0, 12.5),
        ("the Hero of the unit", hero(0.0, 0.025), 0, 25.0 + CORNER), ("the unit of the Hero", hero(0.025, 0.0), 3, 25.0 + CORNER),
    ] {
        for (short, won) in [(0.0, "p1"), (0.1, "p2")] {
            let st = carries(&st, k, [X - reach - short, 0.0], NEW);
            assert_eq!(role_winner("extract", &st, 0, 72.0, 48.0), Some(won), "{what}, {short} mm short");
        }
    }
}

/// A base that fell is no longer on the table: the one that reached the edge dies, and the marker is 25 mm farther in.
#[test]
fn a_fallen_model_no_longer_carries_the_marker() {
    let two = { let mut st = alone(2, 2, 0.0); st.positions[0] = vec![[0.0; 3], [-0.025, 0.0, 0.0]]; st };
    let hero = { let mut st = led(); (st.positions[0][0], st.positions[3][0]) = ([0.025, 0.0, 0.0], [0.0; 3]); st };
    for (what, st, k, reach) in [("the first of two models", two, 0, 12.5), ("the unit of a Hero who carries", hero, 3, 25.0 + CORNER)] {
        let mut st = carries(&st, k, [X - reach, 0.0], NEW);
        let verdict = |st: &State| role_winner("extract", st, 0, 72.0, 48.0);
        assert_eq!(verdict(&st), Some("p1"), "{what} stands");
        let wounds = st.wounds[0][0];
        crate::sim::land_wounds(&mut st, 0, wounds);
        assert_eq!((verdict(&st), st.markers_meta[0].carried_by), (Some("p2"), k as i64), "{what} fell");
    }
}

/// The search weighs the same distance: for the attacker 1 less the gap to the nearest edge as a share of half the table's depth.
#[test]
fn the_search_weighs_the_same_distance() {
    for (what, st, at, gap_mm) in [
        ("a turned corner", alone(1, 1, 45.0), [X, 0.0], 152.4 - CORNER),
        ("the short side", sized(25.0, 50.0, 0.0), [X, 0.0], 152.4 - 12.5),
        ("the long side", sized(25.0, 50.0, 0.0), [0.0, Z], 152.4 - 25.0),
    ] {
        let mut st = carries(&st, 0, at, NEW);
        st.scoring = Rc::from("extract");
        let want = 1.0 - gap_mm / 609.6;
        assert!((role_term(&st, 1).unwrap() - want).abs() < 1e-9 && (role_term(&st, 2).unwrap() - 1.0 + want).abs() < 1e-9, "{what}: {want}");
        st.markers_meta[0].deploy_edge = if at[0] != 0.0 { -2 } else { -1 };
        (st.scoring, st.markers_meta[0].mobile) = (Rc::from("escort"), true);
        let (span, far) = if at[0] != 0.0 { (1828.8, gap_mm) } else { (1219.2, gap_mm) };
        assert!((role_term(&st, 2).unwrap() - (1.0 - far / span)).abs() < 1e-9, "{what}, escort");
    }
}
