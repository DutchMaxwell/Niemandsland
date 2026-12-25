use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::sight::{has_los, zones_of_with_at, Cyl};
use crate::terrain::{CellParams, Obb, PlainTerrain, Terrain, CONTAINER, FOREST};

// GF / AoF / GFF / AoFS Core Rules v3.6.1, Line of Sight: a wood hides what stands behind it. Up to 198 the line was looked at every
// 0.75" at most, so a corner between two of these points was seen through; from 199 the line is measured whole.

/// A 6' x 4' table with these cells painted (`[column, row, type]`, the table centre is the corner `15, 15`) on a turned grid.
fn board(cells: &[[i32; 3]], grid_rotation_degrees: f64, sandbox: Vec<Obb>) -> Terrain {
    Terrain::build(&PlainTerrain {
        cells: cells.iter().map(|c| c.map(f64::from)).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees, grid_size_inches: 3.0, inches_to_meters: IN2M },
        sandbox,
        ..Default::default()
    })
}

/// A 25 mm model at `p` inches from the table centre, `y` inches up.
fn model(p: [f64; 2], y: f64) -> Cyl {
    Cyl { c: p.map(|v| v * IN2M), r: 0.0125, y0: y * IN2M, y1: (y + 1.0) * IN2M }
}

fn sees_at(t: &Terrain, epoch: u32, a: [f64; 2], b: [f64; 2]) -> bool {
    has_los(&model(a, 0.0), &model(b, 0.0), false, &zones_of_with_at(t, true, epoch), &[])
}

/// A line cuts the corner of a wood, 0.1" deep and 0.2" long, from start points 0.05" apart.
#[test]
fn a_corner_of_a_wood_hides_whatever_the_length_of_the_line() {
    let t = board(&[[15, 15, FOREST]], 0.0, vec![]);
    let s = 0.1 * std::f64::consts::SQRT_2;
    let read = |epoch| (0..40).filter(|k| { let x = 6.0 + f64::from(*k) * 0.05; sees_at(&t, epoch, [-x, s + x], [8.0, s - 8.0]) }).count();
    let old = read(198);
    assert!(old > 0 && old < 40, "below 199 the length of the line decides: {old} of 40 see through");
    assert_eq!(read(LIVE), 0);
}

/// A line that only touches a corner or runs along an edge is clear, on both sides of the rounding. A line along the seam between
/// two cells of a wood, or through the point where two woods meet, is not.
#[test]
fn a_line_along_an_edge_is_clear_and_a_seam_is_not() {
    let wood = [15, 15, FOREST];
    let along = |cells: &[[i32; 3]], z: f64| sees_at(&board(cells, 0.0, vec![]), LIVE, [-9.0, z], [12.0, z]);
    let corner = |cells: &[[i32; 3]], s: f64| sees_at(&board(cells, 0.0, vec![]), LIVE, [-8.0, 8.0 + s], [8.0 + s, -8.0]);
    for hair in [-1e-6, 0.0, 1e-6] {
        assert!(along(&[wood], hair) && along(&[wood], 3.0 + hair), "beside the wood, {hair}");
        assert!(!along(&[wood, [15, 14, FOREST]], hair), "the seam of a wood, {hair}");
        assert!(corner(&[wood], hair), "the corner, {hair}");
        assert!(!corner(&[wood, [14, 14, FOREST]], hair), "two woods corner to corner, {hair}");
    }
    assert!(!along(&[wood], 0.01) && !along(&[wood], 2.99) && !corner(&[wood], 0.02), "0.01 inches in the wood");
}

/// Lines at random past one wood: painted, painted on a turned grid, and the same shape as a free piece give one answer, and it is
/// the one of the corners: the wood lies 0.004" or more to both sides of the line. A solid piece answers alike.
#[test]
fn painted_and_free_pieces_hide_alike() {
    let mut rng = GodotRng::new(253);
    let mut unit = |lo: f64, hi: f64| lo + (hi - lo) * f64::from(rng.randi_range(0, 1_000_000) as i32) / 1e6;
    let (mut hidden, mut lost) = (0, 0);
    for turn_deg in [0.0, 30.0] { for kind in [FOREST, CONTAINER] {
        let (sin, cos) = f64::to_radians(turn_deg).sin_cos();
        let world = |p: [f64; 2]| [p[0] * cos - p[1] * sin, p[0] * sin + p[1] * cos];
        let painted = board(&[[15, 15, kind]], turn_deg, vec![]);
        // the piece's yaw turns the other way round than the grid's angle
        let free = Obb { c: world([1.5, 1.5]).map(|v| v * IN2M), he: [1.5 * IN2M; 2], yaw: -f64::to_radians(turn_deg), kind, slabs: Vec::new() };
        let free = board(&[], 0.0, vec![free]);
        for _ in 0..1500 {
            let (turn, side) = (unit(0.0, std::f64::consts::TAU), unit(-3.0, 3.0));
            let (d, at) = ([turn.cos(), turn.sin()], |l: f64| [1.5 + turn.cos() * l - turn.sin() * side, 1.5 + turn.sin() * l + turn.cos() * side]);
            let (a, b) = (at(-unit(4.0, 14.0)), at(unit(4.0, 14.0)));
            let off = [[0.0, 0.0], [3.0, 0.0], [0.0, 3.0], [3.0, 3.0]].map(|c| (c[0] - a[0]) * d[1] - (c[1] - a[1]) * d[0]);
            let depth = off.iter().copied().fold(f64::MIN, f64::max).min(-off.iter().copied().fold(f64::MAX, f64::min));
            if (depth - 0.004).abs() < 1e-5 { continue; }
            let read = |t, epoch| sees_at(t, epoch, world(a), world(b));
            assert_eq!([read(&painted, LIVE), read(&free, LIVE)], [depth < 0.004; 2], "{turn_deg} degrees, type {kind}, {a:?} to {b:?}, depth {depth}");
            hidden += i32::from(depth >= 0.004);
            lost += i32::from(depth > 0.01 && read(&painted, 198));
        }
    } }
    assert!(hidden > 2000 && lost > 0, "{hidden} lines hidden, {lost} of them seen through below 199");
}

/// Into a wood, out of it and over it stays as it was.
#[test]
fn into_out_of_and_over_a_wood_stays() {
    let t = board(&[[15, 15, FOREST]], 0.0, vec![]);
    for epoch in [198, LIVE] {
        assert!(sees_at(&t, epoch, [1.5, 1.5], [12.0, 1.5]) && sees_at(&t, epoch, [-9.0, 1.5], [1.5, 1.5]), "out of it and into it, {epoch}");
        assert!(!sees_at(&t, epoch, [-9.0, 1.5], [12.0, 1.5]), "through it, {epoch}");
        let over = has_los(&model([-9.0, 1.5], 9.0), &model([12.0, 1.5], 9.0), false, &zones_of_with_at(&t, true, epoch), &[]);
        assert!(over, "over it, {epoch}");
    }
}
