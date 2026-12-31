//! `mv::past_bases`: the other units' bases beside one model's way.
use super::lent_moves::open_ground;
use super::*;
use crate::mv::close_route::{dist, v2, Disc};
use crate::mv::geom2::seg_seg_distance;
use crate::mv::past_bases::{circles, met, round};
use crate::mv::way_round::length;
use crate::terrain::{CellParams, PlainTerrain, Terrain, DANGEROUS, FOREST};

/// A 32 mm base.
pub(super) const R: f64 = 0.63;
pub(super) const GRID: CellParams = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };

/// One model of "a" at the middle of the table, bases of the enemy "b" and of the friend "bh" at these places (inches).
pub(super) fn table(foe: &[[f64; 2]], friend: &[[f64; 2]]) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    let at = |q: &[[f64; 2]]| q.iter().map(|p| [p[0] * IN2M, 0.0, p[1] * IN2M]).collect::<Vec<_>>();
    st.player = vec![1, 1, 2, 1];
    st.positions = vec![at(&[[0.0, 0.0]]), vec![], at(foe), at(friend)];
    st.radii = Rc::new(st.positions.iter().map(|p| vec![R * IN2M; p.len()]).collect());
    st.wounds = st.positions.iter().map(|p| vec![1; p.len()]).collect();
    st.alive = st.positions.iter().map(|p| p.len() as i64).collect();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    (st, statics)
}

/// "a" at the middle and one enemy on an oval base of `mm`, turned by `yaw`.
pub(super) fn oval(at: [f64; 2], mm: (f64, f64), yaw: f64) -> (State, Vec<UnitStatic>) {
    let mut board = table(&[at], &[]);
    on_oval(&mut board, 2, mm, yaw);
    board
}

/// The one model of unit `u` gets an oval base of `mm`, turned by `yaw`.
pub(super) fn on_oval(board: &mut (State, Vec<UnitStatic>), u: usize, mm: (f64, f64), yaw: f64) {
    let mut list = board.0.profiles.list.clone();
    let mut oval = list[board.0.roster.profile[u]].clone();
    (oval.base_shape, oval.base_w_mm, oval.base_d_mm) = ("oval".into(), mm.0, mm.1);
    list.push(oval);
    let mut roster = (*board.0.roster).clone();
    roster.profile[u] = list.len() - 1;
    let named = board.1[board.0.roster.profile[u]].clone();
    board.1.resize(list.len(), named);
    (board.0.profiles, board.0.roster) = (Rc::new(Profiles { list, index: HashMap::new() }), Rc::new(roster));
    Rc::make_mut(&mut board.0.radii)[u] = vec![(mm.0 / 2.0).hypot(mm.1 / 2.0) / 1000.0];
    board.0.command_epoch = crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE;
    let mut turns = vec![vec![]; 4];
    turns[u] = vec![yaw];
    board.0.base_turns = Rc::new(turns);
}

/// The circles of the bases of unit `u`, each `room` wider.
fn discs(st: &State, u: usize, room: f64) -> Vec<(usize, Disc)> {
    (0..st.positions[u].len()).flat_map(|k| circles(st, u, k)).map(|o| (u, Disc { r: o.r + room, ..o })).collect()
}

/// The circles reach to both ends and both sides of an oval and no further, turned as it stands.
#[test]
fn the_circles_of_an_oval_fill_it_as_it_stands() {
    let reach = |yaw: f64| {
        let of = circles(&oval([3.0, 1.0], (60.0, 35.0), yaw).0, 2, 0);
        [0, 1].map(|k| (of.iter().map(|o| o.c[k] + o.r).fold(f64::MIN, f64::max), of.iter().map(|o| o.c[k] - o.r).fold(f64::MAX, f64::min)))
    };
    let (long, short) = (30.0 / 25.4, 17.5 / 25.4);
    for (yaw, x, z) in [(0.0, long, short), (std::f64::consts::FRAC_PI_2, short, long)] {
        let [(right, left), (up, down)] = reach(yaw);
        for (is, want) in [(right, 3.0 + x), (left, 3.0 - x), (up, 1.0 + z), (down, 1.0 - z)] {
            assert!((is - want).abs() < 1e-6, "turned by {yaw:.2}: {is:.4} is not {want:.4}");
        }
    }
    assert_eq!(circles(&table(&[[3.0, 1.0]], &[]).0, 2, 0).len(), 1, "a round base is one circle");
}

/// The unit the way meets first stands in front, each unit once; who stands beside the way is not named.
#[test]
fn the_unit_met_first_is_named_first() {
    let (st, _) = table(&[[6.0, 0.3], [4.0, 0.0], [9.0, 6.0]], &[[2.5, -0.4], [7.5, 0.0]]);
    let all = [discs(&st, 2, 0.0), discs(&st, 3, 0.0)].concat();
    assert_eq!(met(&[[0.0, 0.0], [10.0, 0.0]], R, &all), [3, 2]);
    assert_eq!(met(&[[10.0, 0.0], [5.6, 0.0], [5.6, 3.0]], R, &all), [3, 2]);
    assert_eq!(met(&[[3.4, 9.0], [3.4, 1.5], [4.0, 1.0]], R, &all), [2]);
    assert!(met(&[[0.0, 3.0], [8.0, 3.0]], R, &all).is_empty());
    // Both on one leg: "bh" stands further from its beginning, but nearer to the line, and its base is touched first.
    let (st, _) = table(&[[2.0, 1.25]], &[[2.2, -1.02]]);
    assert_eq!(met(&[[0.0, 0.0], [6.0, 0.0]], R, &[discs(&st, 2, 0.0), discs(&st, 3, 0.0)].concat()), [3, 2]);
}

/// The end of a rank stands on the line: the way keeps the room it is given and is no longer than it may be.
#[test]
fn the_way_round_the_end_of_a_rank_keeps_its_room_and_its_inches() {
    let rank = [[2.5, 1.0], [2.5, 2.4], [2.5, 3.8]];
    let (st, _) = table(&rank, &[]);
    let (drawn, wide) = ([[0.0, 0.0], [5.0, 0.0]], discs(&st, 2, 1.0));
    let way = round(&open_ground(), &drawn, R, R, 6.0, &wide, 0).expect("round the end");
    assert_eq!((way[0], way[way.len() - 1]), (drawn[0], drawn[1]));
    assert!(met(&way, R, &wide).is_empty() && (5.3..6.0).contains(&length(&way)), "{way:?}");
    assert!(round(&open_ground(), &drawn, R, R, length(&way) - 0.01, &wide, 0).is_none());
}

/// The rank's near end is open, but a forest or Dangerous ground lies there: nobody is sent through ground the drawn way does not touch.
#[test]
fn the_way_round_enters_no_ground_the_drawn_way_leaves_out() {
    let (st, _) = table(&(0..20).map(|k| [2.3, 1.6 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    let wide = discs(&st, 2, 1.0);
    let go = |t: &Terrain, drawn: &[[f64; 2]]| round(t, drawn, R, R, 12.0, &wide, 0).is_some();
    let straight = [[0.0, 0.65], [4.6, 0.65]];
    assert!(go(&open_ground(), &straight));
    for kind in [FOREST, DANGEROUS] {
        // Cells of 3": the patch begins at the middle line and reaches to the table edge.
        let cells = (0..15).flat_map(|z| [14.0, 15.0, 16.0].map(|x| [x, f64::from(z), f64::from(kind)])).collect();
        let t = Terrain::build(&PlainTerrain { cells, cell_params: GRID, ..Default::default() });
        assert!(!go(&t, &straight), "ground {kind}");
        assert!(go(&t, &[straight[0], [2.0, -0.7], straight[1]]), "ground {kind} on the drawn way");
    }
}

/// The ground is read with the radius that counts later, also where the search itself takes a smaller one: beside a wall, and for an oval base
/// that passes with its short side. Dangerous ground begins below z 0.
#[test]
fn the_way_round_reads_the_ground_as_it_is_counted() {
    let cells = (0..15).flat_map(|z| (14..18).map(move |x| [f64::from(x), f64::from(z), f64::from(DANGEROUS)])).collect();
    let walls = vec![[[-0.63 * IN2M, -IN2M], [-0.63 * IN2M, 2.0 * IN2M]]];
    let t = Terrain::build(&PlainTerrain { walls, cells, cell_params: GRID, ..Default::default() });
    let (short, circle) = (17.5 / 25.4, 30f64.hypot(17.5) / 25.4);
    for (foe, z, r, counted) in [([2.3, 2.87], 0.65, R, R), ([2.5, 3.55], 1.5, short, circle)] {
        // A rank from this base up to the table edge: the only way round is the one beside the Dangerous ground.
        let rank: Vec<[f64; 2]> = (0..17).map(|k| [foe[0], foe[1] + 1.3 * f64::from(k)]).collect();
        let wide = discs(&table(&rank, &[]).0, 2, 1.0);
        let go = |z: f64, counted: f64| round(&t, &[[0.0, z], [4.6, z]], r, counted, 12.0, &wide, 0);
        assert!(go(z, counted).is_none(), "{:?}", go(z, counted));
        assert!(go(z, counted - 0.2).is_some(), "with a smaller base there is a way");
        assert!(go(counted - 0.03, counted).is_some(), "the drawn way takes the test already");
    }
}

/// A model that stands at a wall may leave it, but its way round goes through none: between the end of the wall and the rank there is
/// room for the bases alone.
#[test]
fn from_beside_a_wall_the_way_round_goes_past_its_end() {
    let wall = [[-3.0, -0.65], [1.2, -0.65]];
    let t = Terrain::build(&PlainTerrain { walls: vec![wall.map(|q| q.map(|v| v * IN2M))], cell_params: GRID, ..Default::default() });
    let (st, _) = table(&(0..20).map(|k| [2.5, 1.0 + 1.3 * f64::from(k)]).collect::<Vec<_>>(), &[]);
    let way = round(&t, &[[0.0, 0.0], [5.0, 0.0]], R, R, 12.0, &discs(&st, 2, 0.0), 0).expect("past the end of the wall");
    let off = way.windows(2).map(|l| seg_seg_distance(v2(l[0]), v2(l[1]), v2(wall[0]), v2(wall[1]))).fold(f64::INFINITY, f64::min);
    assert!(off > R, "{off:.3} from the wall: {way:?}");
}

/// Nobody passes over the rim of an oval unnoticed: where a random bend beside it counts as clear, the bases overlap by less than 0.04".
#[test]
fn the_rim_of_an_oval_is_kept_at_a_bend_too() {
    let mut seed = 20261230u64;
    let mut rnd = |lo: f64, hi: f64| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        lo + (hi - lo) * (seed % 100_000) as f64 / 100_000.0
    };
    for (w, d) in [(170.0, 105.0), (120.0, 92.0), (60.0, 35.0)] {
        let (a, b, r) = (w / 50.8, d / 50.8, 12.5 / 25.4);
        let rim: Vec<[f64; 2]> = (0..1440).map(|k| f64::from(k) * std::f64::consts::PI / 720.0).map(|q| [a * q.cos(), b * q.sin()]).collect();
        let board = oval([0.0, 0.0], (w, d), 0.0);
        let discs: Vec<(usize, Disc)> = circles(&board.0, 2, 0).into_iter().map(|o| (2, o)).collect();
        let (mut worst, mut through) = (0.0f64, 0);
        for _ in 0..10_000 {
            // a bend close to the rim, its ends well outside
            let q = rnd(0.0, std::f64::consts::TAU);
            let bend = [(a + r + rnd(-0.15, 0.02)) * q.cos(), (b + r + rnd(-0.15, 0.02)) * q.sin()];
            let ends = [rnd(-0.6, 0.6), rnd(-0.6, 0.6)].map(|side| [bend[0] + 4.0 * (q + side).cos(), bend[1] + 4.0 * (q + side).sin()]);
            if !met(&[ends[0], bend, ends[1]], r, &discs).is_empty() { continue; }
            through += 1;
            worst = worst.max(r - rim.iter().map(|p| dist(*p, bend)).fold(f64::INFINITY, f64::min));
        }
        assert!(through > 300 && worst < 0.04, "{w} x {d} mm: {worst:.3} inch in {through} ways");
    }
}
