//! Who holds a marker at the round's end, in AoF: Regiments from epoch 279: a block and a Hero in it reach the marker from their real bases,
//! turned with the block, and no longer from a circle (AoF: Regiments Advanced Rules v3.6.1 p.5, Measuring Distances, and p.7, The Mission).
//! Places in millimetres: 3" are 76.2, half a 25 mm base is 12.5 and its corner lies 12.5 x sqrt(2) from its centre.
use super::charge_reach::{facing_off, put};
use super::*;
use crate::acts::PENDING_EPOCH_REGIMENT_MARKER_CONTROL as NEW;
use crate::round::{end_round, RoundWords};
use crate::score::{control_gap_in, control_gap_memo};
use crate::{CONTROL_EPS, OBJECTIVE_CONTROL_IN};

const REACH: f64 = 76.2;
pub(super) const CORNER: f64 = 12.5 * std::f64::consts::SQRT_2;

/// Unit 0 of player 1 alone on the table, `n` models on 25 mm bases, `files` wide, the block's centre in the middle, facing `deg`.
pub(super) fn alone(n: usize, files: u8, deg: f64) -> State {
    let mut st = facing_off(1, n, files, [0.0, 0.0], deg);
    (st.positions[1], st.regiment[1]) = (Vec::new(), None);
    (st.player, st.alive) = (vec![1, 2, 2, 1], vec![n as i64, 0, 0, 0]);
    st.radii = Rc::new(vec![vec![0.0125; 10]; 4]);
    (st.markers_meta, st.scoring) = (Default::default(), Rc::from(""));
    st
}

/// One model on a base `w_mm` wide and `d_mm` deep; the circle is half the long side, as the table stamps it.
pub(super) fn sized(w_mm: f64, d_mm: f64, deg: f64) -> State {
    let mut st = alone(1, 1, deg);
    let mut list = st.profiles.list.clone();
    (list[0].base_w_mm, list[0].base_d_mm) = (w_mm, d_mm);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    Rc::make_mut(&mut st.radii)[0] = vec![w_mm.max(d_mm) / 2000.0];
    st
}

/// A Hero (unit 3) 200 mm ahead of his unit, in its block: he has no tray of his own and is turned with the block.
pub(super) fn led() -> State {
    let mut st = alone(2, 1, 45.0);
    st.positions[3] = vec![st.positions[0].remove(0)];
    st.positions[3][0] = [0.2, 0.0, 0.2];
    (st.alive[0], st.alive[3]) = (1, 1);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![3], vec![], vec![], vec![]]), Rc::new(vec![None, None, None, Some(0)]));
    st
}

/// The round's end with one marker of nobody `x`, `z` millimetres from the middle: its owner and the lines of the log that name it.
fn ends(st: &State, [x, z]: [f64; 2], epoch: u32) -> (i64, Vec<String>) {
    let mut st = st.clone();
    (st.command_epoch, st.objectives) = (epoch, vec![crate::state::Objective { pos: [x / 1000.0, 0.0, z / 1000.0], owner: 0 }]);
    let words = RoundWords { labels: vec![(1, "P1".into())], ..RoundWords::default() };
    let lines = end_round(&mut st, &words).unwrap();
    (st.objectives[0].owner, lines.into_iter().map(|l| l.text).filter(|t| t.starts_with("Objective")).collect())
}

/// What it is, the board, the marker in millimetres, who holds it from 279 on and who below.
type Row = (&'static str, State, [f64; 2], i64, i64);

#[test]
fn a_block_holds_a_marker_from_its_real_bases() {
    let loose = { let mut st = alone(1, 1, 45.0); st.regiment[0] = None; st };
    let rows: [Row; 9] = [
        ("a turned corner at 3 inches", alone(1, 1, 45.0), [REACH + CORNER, 0.0], 1, 0),
        ("0.1 mm further", alone(1, 1, 45.0), [REACH + CORNER + 0.1, 0.0], 0, 0),
        ("a straight side at 3 inches", alone(1, 1, 0.0), [REACH + 12.5, 0.0], 1, 1),
        ("the same place beside a straight base as at the turned corner", alone(1, 1, 0.0), [REACH + CORNER, 0.0], 0, 0),
        ("the last rank's corner", alone(4, 1, 45.0), [-(REACH + CORNER) - 37.5 / 2.0_f64.sqrt(), -37.5 / 2.0_f64.sqrt()], 1, 0),
        ("beside a long base", sized(25.0, 50.0, 0.0), [REACH + 12.5 + 1.0, 0.0], 0, 1),
        ("before a long base", sized(25.0, 50.0, 0.0), [0.0, REACH + 25.0], 1, 1),
        ("the corner of a Hero in the block", led(), [200.0 + REACH + CORNER, 200.0], 1, 0),
        ("a loose unit keeps its round base", loose, [REACH + CORNER, 0.0], 0, 0),
    ];
    for (what, st, at, new, old) in rows {
        for (epoch, want) in [(NEW, new), (NEW - 1, old)] {
            let (owner, lines) = ends(&st, at, epoch);
            assert_eq!(owner, want, "{what} at {epoch}");
            assert_eq!(lines, if want == 0 { vec![] } else { vec!["Objective 1 seized by P1".to_string()] }, "{what} at {epoch}");
        }
    }
}

/// An enemy's turned corner within 3" contests the marker: it goes neutral.
#[test]
fn a_turned_corner_contests_a_marker_too() {
    let mut st = alone(1, 1, 45.0);
    put(&mut st, 1, 1, 1, [(2.0 * (REACH + CORNER)) / 25.4, 0.0], 45.0);
    assert_eq!([ends(&st, [REACH + CORNER, 0.0], NEW).0, ends(&st, [REACH + CORNER + 0.1, 0.0], NEW).0], [0, 2], "both, then the enemy alone");
    st.alive[1] = 0;
    assert_eq!(ends(&st, [REACH + CORNER, 0.0], NEW).0, 1, "the block alone");
}

/// The remembered gap: the block turns on the spot, no place, radius, unit or marker changes, and the answer is a fresh one each time.
#[test]
fn the_remembered_gap_knows_which_way_the_block_faces() {
    let mut st = alone(3, 3, 0.0);
    st.positions[0] = vec![[0.0; 3], [-1.0, 0.0, 0.0], [-1.0, 0.0, 0.3]];
    let marker = [(REACH + CORNER) / 1000.0, 0.0, 0.0];
    for (deg, epoch, holds) in [(0.0, NEW, false), (45.0, NEW, true), (0.0, NEW, false), (45.0, NEW, true), (45.0, NEW - 1, false), (45.0, NEW, true)] {
        (st.command_epoch, st.regiment[0].as_mut().unwrap().facing_rad) = (epoch, f64::to_radians(deg));
        let (kept, fresh) = (control_gap_memo(&st, 0, marker), control_gap_in(&st, 0, marker));
        assert_eq!(kept.to_bits(), fresh.to_bits(), "{deg} degrees at {epoch}: {kept} for {fresh}");
        assert_eq!(kept <= OBJECTIVE_CONTROL_IN + CONTROL_EPS, holds, "{deg} degrees at {epoch}: {kept}");
    }
    // the same block on bases of another size
    let mut list = st.profiles.list.clone();
    (list[0].base_w_mm, list[0].base_d_mm) = (20.0, 20.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    assert_eq!(control_gap_memo(&st, 0, marker).to_bits(), control_gap_in(&st, 0, marker).to_bits(), "20 mm bases");
}
