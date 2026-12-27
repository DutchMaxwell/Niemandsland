use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::mv::step::leg_crosses;
use crate::terrain::{base_in_terrain, is_dangerous, is_difficult, is_unstable, standing_radius, CellParams, Obb, PlainTerrain, Terrain};

// GF / AoF / GFF / AoFS Core Rules v3.6.1, Terrain: a base that overlaps a piece of terrain at any point of its move has moved
// through it. Up to 198 the way was read at points 1.5" apart at most, and the same way got one point more or less with the last
// bit of its length; from 199 it is measured whole.

/// One way of a recorded game, metres from the table centre: 6" straight, passing a corner of the cell `9, 20` at 0.90".
const FROM: [f64; 3] = [-0.5144000053405762, 0.0, 0.379800021648407];
const TO: [f64; 3] = [-0.37351393699645996, 0.0, 0.3216891884803772];
/// A 60 mm base.
const R: f64 = 0.03;

/// A 6' x 4' table with these cells painted (`[column, row, type]`, the table centre is the corner `15, 15`).
fn board(cells: &[[i32; 3]]) -> Terrain {
    Terrain::build(&plain(cells, 0.0))
}

fn plain(cells: &[[i32; 3]], grid_rotation_degrees: f64) -> PlainTerrain {
    PlainTerrain {
        cells: cells.iter().map(|c| c.map(f64::from)).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    }
}

fn inches(t: &Terrain, p: [f64; 3]) -> [f32; 2] {
    t.to_inch(geom::to_f32(p))
}

/// The way as the planner holds it, in table inches, a hair over 6" long, and as it comes back from the table's metres.
fn both_ways(t: &Terrain) -> [Vec<[f32; 2]>; 2] {
    let (a, b) = (inches(t, FROM), inches(t, TO));
    [vec![a, [b[0] + 0.000004, b[1]]], vec![a, b]]
}

#[test]
fn a_way_that_grazes_a_piece_crosses_it_in_inches_and_in_metres() {
    for (kind, class) in [(4, is_dangerous as fn(i32) -> bool), (2, is_difficult), (1, is_unstable)] {
        let t = board(&[[9, 20, kind]]);
        let read = |epoch| both_ways(&t).map(|leg| leg_crosses(&leg, R, &t, class, epoch));
        assert_eq!(read(198), [true, false], "type {kind}: a recording below 199 keeps its two answers");
        assert_eq!(read(LIVE), [true, true], "type {kind}: from 199 one way has one answer");
    }
}

/// The player's own move: the End door asks the core for the test the walked paths owe (`DangerousArgs::walked`).
#[test]
fn a_players_grazing_move_owes_its_dangerous_test() {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    let (mut st, mut statics) = buff_line();
    (st.positions[0], st.wounds[0], st.alive[0]) = (vec![FROM], vec![18], 1);
    Rc::make_mut(&mut st.radii)[0] = vec![R];
    (statics[0].model_count, statics[0].wounds_max) = (1, vec![18]);
    let t = board(&[[9, 20, 4]]);
    let walked = Some((vec![TO], vec![vec![[FROM[0], FROM[2]], [TO[0], TO[2]]]]));
    let args = DangerousArgs { walked, ..Default::default() };
    let dice = |rules_epoch| {
        let seams = Seams { rules_epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, seams, &[], "auto") {
            DangerousStep::NeedRoll { count, .. } => count,
            DangerousStep::Refused(why) => panic!("{why}"),
            _ => 0,
        }
    };
    assert_eq!(dice(198), 0, "a recording below 199 keeps the lost test");
    assert_eq!(dice(LIVE), 19, "one die for each wound left: the unit's 18 and its joined Hero's one");
}

/// A touch is no overlap, on every side of the cell alike, however the last bit of the position falls: standing or passing.
#[test]
fn a_base_that_only_touches_a_piece_is_not_in_it() {
    let t = board(&[[18, 18, 4]]); // 9" to 12" from the centre on both axes
    let r_in = R / IN2M;
    for hair in [-1e-5, 0.0, 1e-5] {
        for (near, far) in [(9.0 - r_in + hair, false), (12.0 + r_in - hair, false), (9.0 - r_in + 0.01, true), (12.0 + r_in - 0.01, true)] {
            for (a, b) in [([6.0, near], [15.0, near]), ([near, 6.0], [near, 15.0])] {
                let at = |p: [f64; 2]| [p[0] * IN2M, 0.0, p[1] * IN2M];
                let leg = [inches(&t, at(a)), inches(&t, at(b))];
                assert_eq!(leg_crosses(&leg, R, &t, is_dangerous, LIVE), far, "along {a:?} to {b:?}");
                let mid = geom::to_f32(at([(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]));
                assert_eq!(base_in_terrain(mid, standing_radius(R, LIVE), &t, is_dangerous), far, "standing beside {a:?} to {b:?}");
            }
        }
    }
}

/// Standing never sees more than passing: at any depth, a base that stands in the piece at the end of its move has crossed it.
#[test]
fn a_base_that_stands_in_a_piece_has_crossed_it_at_any_depth() {
    let t = board(&[[18, 18, 4]]);
    let mut seen = [0, 0];
    for k in 1..=40 {
        let depth = f64::from(k) * 0.0005 - 0.00025;
        for (end, from) in [([9.0 - R / IN2M + depth, 10.5], [3.0, 10.5]), ([10.5, 12.0 + R / IN2M - depth], [10.5, 18.0])] {
            let at = |p: [f64; 2]| [p[0] * IN2M, 0.0, p[1] * IN2M];
            let stands = base_in_terrain(geom::to_f32(at(end)), standing_radius(R, LIVE), &t, is_dangerous);
            let crosses = leg_crosses(&[inches(&t, at(from)), inches(&t, at(end))], R, &t, is_dangerous, LIVE);
            assert!(crosses || !stands, "stands {depth} inches in it and has not crossed it");
            assert!(depth < 0.01 || (stands && crosses), "{depth} inches in the piece are missed");
            (seen[0], seen[1]) = (seen[0] + i32::from(stands), seen[1] + i32::from(crosses));
        }
    }
    assert!(seen[0] > 0 && seen[0] < seen[1] && seen[1] < 80, "the depths do not reach both limits: {seen:?}");
}

/// A whole planned move over one cell that its way only grazes. Up to 198 the planner took each of these ways for clear: the full
/// 12" and no test. From 199 Difficult ground holds the move to 6", and a move that keeps grazing the piece owes its test.
#[test]
fn a_planned_move_knows_what_its_way_grazes() {
    for (kind, from, to) in [(2, [2.41656, -1.6426], [11.47281, 6.23041]), (1, [1.472008, 2.381212], [13.425415701566662, 3.4376419882750504]), (4, [2.231536, 1.229368], [11.819007618856315, 8.446042300370266])] {
        let cell = [[16, 16, kind]];
        let (mut st, _) = buff_line();
        (st.positions[0], st.wounds[0], st.alive[0]) = (vec![[from[0] * IN2M, 0.0, from[1] * IN2M]], vec![3], 1);
        for (i, far) in [(1, -20.0), (2, -17.0), (3, -14.0)] { st.positions[i].iter_mut().for_each(|p| *p = [far * IN2M, 0.0, far * IN2M]); }
        (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
        Rc::make_mut(&mut st.radii)[0] = vec![R];
        let went = |rules_epoch| {
            let land = crate::mv::step::MoveRules { rules_epoch }.plain_move(&st, &board(&cell), 0, geom::to_f32([to[0] * IN2M, 0.0, to[1] * IN2M]), 12.0, true, true,
                crate::mv::FAST_PLANNER_GUARD).unwrap();
            let at = |p: [f32; 2]| [f64::from(p[0]) - 36.0, f64::from(p[1]) - 24.0];
            let depth = land.trails[0].windows(2).map(|w| depth_in(&cell, at(w[0]), at(w[1]), R / IN2M)).fold(f64::MIN, f64::max);
            assert_eq!(land.call.as_ref().unwrap().opts.exact_ways, rules_epoch >= LIVE);
            (land.arc_in.round(), depth > 0.01, land.dangerous[0])
        };
        assert_eq!(went(198), (12.0, true, false), "type {kind}");
        assert_eq!(went(LIVE), if kind == 2 { (6.0, true, false) } else { (12.0, true, true) }, "type {kind}");
    }
}

/// A unit that activates in pure contact with a Dangerous piece stands beside it. The test itself and the table's count before
/// it agree.
#[test]
fn a_unit_in_pure_contact_activates_without_a_test() {
    use crate::dangerous::{standing_dangerous, step_dangerous, DangerousArgs, DangerousStep, StandingModel, StandingStatus};
    let t = board(&[[18, 18, 4]]);
    let dice = |epoch, at: [f64; 2]| {
        let (mut st, mut statics) = buff_line();
        let at = [at[0] * IN2M, 0.0, at[1] * IN2M];
        (st.positions[0], st.wounds[0], st.alive[0]) = (vec![at], vec![3], 1);
        Rc::make_mut(&mut st.radii)[0] = vec![R];
        (statics[0].model_count, statics[0].wounds_max) = (1, vec![3]);
        let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
        let test = match step_dangerous(&statics, &st, "a", &t, &DangerousArgs::default(), seams, &[], "auto") {
            DangerousStep::NeedRoll { count, .. } => count,
            DangerousStep::Refused(why) => panic!("{why}"),
            _ => 0,
        };
        let model = StandingModel { wounds: 3, tough: 3, flying: false, base: Some((geom::to_f32(at), R)) };
        let status = StandingStatus { aircraft: false, flying: false, block: false, reserve: false, embarked: false, debuff: false };
        assert_eq!(standing_dangerous([model].into_iter(), status, epoch, |p| t.type_at(p)).1, test, "{epoch} at {at:?}");
        test
    };
    let read = |epoch, gap: f64| [[9.0 - gap, 10.5], [12.0 + gap, 10.5], [10.5, 9.0 - gap], [10.5, 12.0 + gap]].map(|at| dice(epoch, at));
    let (r_in, hair) = (R / IN2M, 1e-5);
    assert_eq!([read(198, r_in - hair), read(198, r_in + hair)], [[3; 4], [0; 4]], "below 199 a hair of rounding decides");
    assert_eq!([read(LIVE, r_in - hair), read(LIVE, r_in + hair)], [[0; 4]; 2]);
    assert_eq!([read(198, r_in - 0.01), read(LIVE, r_in - 0.01)], [[3; 4]; 2], "0.01 inches in the piece");
}

/// The player's own drop is held to 6" in Difficult ground where its way only grazes it.
#[test]
fn a_players_grazing_drop_is_difficult() {
    use crate::activation::{drop_difficult, Drop};
    let (mut st, _) = buff_line();
    st.positions[0] = vec![FROM];
    Rc::make_mut(&mut st.radii)[0] = vec![R];
    let drop = Drop { placed: vec![TO], trails: vec![vec![[FROM[0], FROM[2]], [TO[0], TO[2]]]], ..Default::default() };
    let held = |rules_epoch| drop_difficult(&st, 0, &board(&[[9, 20, 2]]), &drop, Seams { rules_epoch, ..Seams::default() });
    assert_eq!([held(198), held(LIVE)], [false, true]);
}

/// How far a base on this way reaches into the cells, in inches: an own, slow measure (a point every 0.01").
fn depth_in(cells: &[[i32; 3]], a: [f64; 2], b: [f64; 2], r: f64) -> f64 {
    let n = ((b[0] - a[0]).hypot(b[1] - a[1]) / 0.01).ceil().max(1.0) as i32;
    let gap = |x: f64, lo: f64| (lo - x).max(x - lo - 3.0).max(0.0);
    (0..=n).flat_map(|k| cells.iter().map(move |c| (f64::from(k) / f64::from(n), c))).map(|(f, c)| {
        let p = [a[0] + f * (b[0] - a[0]), a[1] + f * (b[1] - a[1])];
        r - gap(p[0], f64::from(c[0] - 15) * 3.0).hypot(gap(p[1], f64::from(c[1] - 15) * 3.0))
    }).fold(f64::MIN, f64::max)
}

/// Full moves at random over scattered cells: inches and metres agree, nothing deeper than 0.01" is missed, no touch counts, and
/// a base that stands in terrain at either end has crossed it. The old reading fails the first two on the same ways.
#[test]
fn random_full_moves_lose_no_terrain() {
    let mut rng = GodotRng::new(249);
    let mut unit = |lo: f64, hi: f64| lo + (hi - lo) * f64::from(rng.randi_range(0, 1_000_000) as i32) / 1e6;
    let (mut crossed, mut parted, mut missed) = (0, [0, 0], [0, 0]);
    for turn_deg in [0.0, 30.0].repeat(20) {
        let cells: Vec<[i32; 3]> = (0..14).map(|_| [unit(4.0, 26.0) as i32, unit(8.0, 22.0) as i32, 4]).collect();
        let t = Terrain::build(&plain(&cells, turn_deg));
        let (sin, cos) = (-f64::to_radians(turn_deg)).sin_cos();
        for _ in 0..200 {
            let r = [0.4921, 0.63, 0.7874, 0.984, 1.1811][unit(0.0, 4.999) as usize];
            let (len, turn) = ([1.5, 3.0, 6.0, 9.0, 12.0][unit(0.0, 4.999) as usize], unit(0.0, std::f64::consts::TAU));
            let a = [unit(-33.0, 33.0), unit(-21.0, 21.0)];
            let leg = [a, [a[0] + len * turn.cos(), a[1] + len * turn.sin()]].map(|p| [(p[0] + 36.0) as f32, (p[1] + 24.0) as f32]);
            // through the table's metres and back, as a walked path comes to the core
            let back = leg.map(|p| t.to_inch(t.from_inch(p, 0.0)));
            let real = leg.map(|p| [f64::from(p[0]) - 36.0, f64::from(p[1]) - 24.0]).map(|p| [p[0] * cos - p[1] * sin, p[0] * sin + p[1] * cos]);
            let depth = depth_in(&cells, real[0], real[1], r);
            crossed += i32::from(depth > 0.01);
            for (k, epoch) in [198, LIVE].into_iter().enumerate() {
                let read = [&leg, &back].map(|w| leg_crosses(w, r * IN2M, &t, is_dangerous, epoch));
                parted[k] += i32::from(read[0] != read[1]);
                missed[k] += i32::from(depth > 0.01 && !(read[0] && read[1]));
                if epoch == LIVE {
                    assert!(depth > 0.0 || !read[0], "a touch counts: {leg:?} radius {r}, depth {depth}");
                    let stands = leg.iter().any(|p| base_in_terrain(t.from_inch(*p, 0.0), standing_radius(r * IN2M, epoch), &t, is_dangerous));
                    assert!(read[0] || !stands, "stands in it, has not crossed it: {leg:?} radius {r}");
                }
            }
        }
    }
    println!("8000 ways, {crossed} cross; parted {parted:?}, missed {missed:?} (198, 199)");
    assert!(crossed > 1000 && missed[0] > 0, "the ways do not test the old reading: {crossed} cross, {missed:?} missed");
    assert_eq!((parted[1], missed[1]), (0, 0), "from 199 no way parts and none is missed");
}

#[test]
fn a_board_without_cells_answers_at_once() {
    let (a, b) = (geom::to_f32(FROM), geom::to_f32(TO));
    for t in [Terrain::default(), Terrain::absent(), board(&[])] {
        assert!(!t.way_crosses(a, b, R, is_dangerous));
    }
}

/// The other doors give the mover's answer: the corridor of the charge and reach gates, the player's drag preview and the
/// planner's 6" cap. A free-placed piece, turned on the table, counts like the painted cell it covers.
#[test]
fn every_door_reads_the_same_way() {
    let t = board(&[[9, 20, 2]]);
    let (a, b) = (geom::to_f32(FROM), geom::to_f32(TO));
    assert!(!crate::gate::crosses_difficult(a, b, R, &t, 198) && crate::gate::crosses_difficult(a, b, R, &t, LIVE));
    let mut grid = crate::mv::cost::Grid::default();
    grid.insert((6, 13), 2); // the same cell, counted from the table corner
    let leg = both_ways(&t)[1].clone();
    let capped = |exact| crate::mv::cap::trail_crosses_difficult_cells(&leg, &grid, R / IN2M, exact);
    assert!(!capped(false) && capped(true));

    // Turned one way its corner reaches 0.44" into the base, turned the other way it stays 0.12" clear.
    for (yaw, meets) in [(0.0, true), (-20.0, true), (20.0, false)] {
        let mut free = plain(&[], 0.0);
        free.sandbox = vec![Obb { c: [-16.5 * IN2M, 16.5 * IN2M], he: [1.5 * IN2M; 2], yaw: f64::to_radians(yaw), kind: 2, slabs: Vec::new() }];
        let free = Terrain::build(&free);
        assert_eq!(crate::gate::crosses_difficult(a, b, R, &free, LIVE), meets, "a piece turned by {yaw} degrees");
        let stands = (0..=600).any(|k| base_in_terrain(geom::add(a, geom::mul(geom::sub(b, a), f64::from(k) / 600.0)), standing_radius(R, LIVE), &free, is_difficult));
        assert_eq!(stands, meets, "the piece itself, read every 0.01 inches, turned by {yaw} degrees");
    }
}
