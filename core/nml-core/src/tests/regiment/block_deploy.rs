//! The opponent deploys a regiment as one block. Book: AoF: Regiments Advanced Rules v3.6.1, Deploying Armies, General
//! Movement (1" from other units); spec RG-13. Metres, 25 mm bases, a 6 ft x 4 ft table.
use crate::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY as NOW;
use crate::deployment::{across_yaw, base_in_zones, block_spec, deploy_base_radius_of, deploy_turn, settle_shape_geoms_blocks, settle_verdicts, zones_contain,
    ModelShape, Occupied, Placement, Rect, SettleUnit, UnitSpec};
use crate::objectives::Zone;
use crate::regiment::obb_gap_m;
use crate::terrain::{obb_edges_m, Obb, Terrain};

const BASE_M: f64 = 0.025;
const INCH_M: f64 = 0.0254;
/// The far side's 12" zone, its centre toward +z.
const FAR: Rect = Rect { pos: (-0.9144, 0.3048), size: (1.8288, 0.3048) };

fn regiment(n: usize, heroes: &[[f64; 2]], zone: &Rect) -> UnitSpec {
    wide(n, 5, heroes, zone)
}

fn wide(n: usize, files: usize, heroes: &[[f64; 2]], zone: &Rect) -> UnitSpec {
    let mut s = UnitSpec {
        key: "Block".into(),
        model_count: (n + heroes.len()) as i64,
        model_shapes: vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 25, tough: 1, n: n + heroes.len() }],
        block: Some(block_spec([BASE_M, BASE_M], n, heroes, files, across_yaw(zone))),
        ..UnitSpec::default()
    };
    s.base_r_m = deploy_base_radius_of(&s);
    s
}

/// The square bases of a placed block of `n` models and its heroes' bases.
fn bases(p: &Placement, n: usize, heroes: &[[f64; 2]], yaw: f64) -> Vec<Obb> {
    assert_eq!(p.models.len(), n + heroes.len());
    let he = |i: usize| if i < n { [BASE_M / 2.0; 2] } else { heroes[i - n].map(|v| v / 2.0) };
    p.models.iter().enumerate().map(|(i, m)| Obb { c: [m.0, m.1], he: he(i), yaw, kind: crate::terrain::NONE, slabs: Vec::new() }).collect()
}

fn inside(b: &Obb, z: &Rect) -> bool {
    let end = z.end();
    obb_edges_m(b.c, b.he, b.yaw).iter().all(|(p, _)| p[0] >= z.pos.0 - 1e-6 && p[0] <= end.0 + 1e-6 && p[1] >= z.pos.1 - 1e-6 && p[1] <= end.1 + 1e-6)
}

/// The side's units one after another, as the live table asks: placed bases carried as half widths.
fn deploy(units: &[UnitSpec], zone: &Rect, objectives: &[(f64, f64)]) -> (Vec<Placement>, Vec<String>) {
    let (mut occupied, mut friends, mut out, mut lines) = (Vec::new(), Vec::<Occupied>::new(), Vec::new(), Vec::new());
    for (i, s) in units.iter().enumerate() {
        let (p, events) = deploy_turn(s, (i % 3) as i64 + 1, zone, None, None, &mut occupied, &friends, &[], objectives, &Terrain::default(), NOW);
        friends.extend(p.models.iter().map(|&pos| Occupied { pos, radius: BASE_M / 2.0 }));
        lines.extend(events.into_iter().map(|e| e.rule));
        out.push(p);
    }
    (out, lines)
}

/// The spec's scenario: a 20-model block in a 12" zone, with the objective pulling it to the zone's inner and side edge.
/// Every base lies within the zone, the models touch in ranks of five and the front rank stands toward the enemy.
#[test]
fn a_block_of_twenty_deploys_whole_in_the_zone_facing_the_enemy_edge() {
    for (zone, objective) in [(FAR, (0.9, 0.0)), (Rect { pos: (-0.9144, -0.6096), size: (1.8288, 0.3048) }, (-0.9, 0.0)), (Rect { pos: (-0.9144, -0.6096), size: (0.3048, 1.2192) }, (0.0, 0.6))] {
        let yaw = across_yaw(&zone);
        let (p, lines) = deploy(&[regiment(20, &[], &zone)], &zone, &[objective]);
        let all = bases(&p[0], 20, &[], yaw);
        assert!(all.iter().all(|b| inside(b, &zone)) && lines.is_empty(), "{zone:?}: {:?} {lines:?}", p[0].spot);
        assert!(obb_gap_m(&all[0], &all[1]) < 1e-6 && obb_gap_m(&all[0], &all[5]) < 1e-6, "base to base");
        let (s, c) = yaw.sin_cos();
        let ahead = |b: &Obb| b.c[0] * s + b.c[1] * c;
        assert!((ahead(&all[0]) - ahead(&all[15]) - 3.0 * BASE_M).abs() < 1e-6, "the front rank is ahead of the last");
        let to_enemy = -(zone.centre().0 * s + zone.centre().1 * c);
        assert!(to_enemy > 0.1, "{zone:?} faces across: {yaw}");
    }
}

/// Eight blocks of seven shapes fill a 30" wide zone, so the search has to go by the real bases: every pair stays at least
/// 1" apart, base edge to base edge, and every base in the zone. RED: the block's inch dropped (0.16" apart); the corners
/// of the placed bases ignored (0.997" apart).
#[test]
fn blocks_keep_an_inch_from_each_other_in_a_full_zone() {
    let zone = Rect { pos: (-0.381, 0.3048), size: (0.762, 0.3048) };
    let sizes = [(4, 4), (3, 3), (15, 5), (15, 5), (20, 5), (9, 3), (1, 1), (10, 5)];
    let units: Vec<UnitSpec> = sizes.iter().map(|&(n, files)| wide(n, files, &[], &zone)).collect();
    let (placed, lines) = deploy(&units, &zone, &[(0.0, 0.2)]);
    let all: Vec<Vec<Obb>> = placed.iter().zip(&sizes).map(|(p, &(n, _))| bases(p, n, &[], across_yaw(&zone))).collect();
    assert!(all.iter().flatten().all(|b| inside(b, &zone)) && lines.is_empty(), "{lines:?}");
    for (i, a) in all.iter().enumerate() {
        for b in &all[i + 1..] {
            let gap = a.iter().flat_map(|x| b.iter().map(move |y| obb_gap_m(x, y))).fold(f64::INFINITY, f64::min);
            assert!(gap >= INCH_M - 1e-6, "{:.3} in apart", gap / INCH_M);
        }
    }
}

/// The whole rectangle must fit: a block of seven takes the ground of ten, its empty files too, and a Hero whose base does
/// not fit into the ranks stands beside the block, inside the zone as well. RED: only the models' own places checked.
#[test]
fn the_empty_files_and_a_hero_beside_the_block_need_room_too() {
    let hero = [0.060, 0.060];
    let b = regiment(7, &[hero], &FAR).block.unwrap();
    assert_eq!((b.cells.len(), b.models.len()), (11, 8), "two ranks of five and the Hero");
    let (p, _) = deploy(&[regiment(7, &[hero], &FAR)], &FAR, &[(-0.9, 0.0)]);
    let all = bases(&p[0], 7, &[hero], b.yaw);
    assert!(all.iter().all(|b| inside(b, &FAR)));
    assert!(all[..7].iter().all(|m| obb_gap_m(m, &all[7]) > -1e-6) && obb_gap_m(&all[4], &all[7]) < 1e-6, "the Hero touches the front rank's end");
}

/// Re-Deployment moves the block too, toward the marker beside a second block: it ends whole in the zone, an inch from the
/// other, in its ranks. `(files, models, base)` of the mover, then of the other. RED, one scene each: the other block or
/// the mover kept off by a loose unit's circle (0.36" and 0.93" apart); the block's circle, deeper than a 12" zone, asked
/// to fit into it (never moves).
#[test]
fn a_block_that_re_deploys_stays_whole() {
    use crate::deployment::{redeployment_pass_from, SideDeploy};
    let (foot, knight, giant) = ([BASE_M; 2], [0.050, 0.075], [0.060, 0.100]);
    let yaw = across_yaw(&FAR);
    let unit = |key: &str, (files, n, base): (usize, usize, [f64; 2])| {
        let mut s = UnitSpec { key: key.into(), re_deploy: key == "Block", block: Some(block_spec(base, n, &[], files, yaw)), ..wide(n, files, &[], &FAR) };
        s.model_shapes = vec![ModelShape { is_oval: false, w_mm: (base[0] * 1000.0) as i64, d_mm: (base[1] * 1000.0) as i64, tough: 1, n }];
        s.base_r_m = deploy_base_radius_of(&s);
        s
    };
    let put = |s: &UnitSpec, spot: (f64, f64)| Placement {
        key: s.key.clone(), spot, models: s.block.as_ref().unwrap().models.iter().map(|m| (spot.0 + m.0, spot.1 + m.1)).collect(), ..Placement::default()
    };
    let stand = |p: &Placement, base: [f64; 2]| -> Vec<Obb> {
        p.models.iter().map(|m| Obb { c: [m.0, m.1], he: base.map(|v| v / 2.0), yaw, kind: crate::terrain::NONE, slabs: Vec::new() }).collect()
    };
    for (mover, other, start, other_x, marker) in [
        ((5, 6, foot), (5, 11, giant), -0.75, 0.10, (0.0, 0.15)),
        ((5, 5, giant), (5, 20, foot), 0.75, -0.25, (-0.25, 0.15)),
        ((5, 10, knight), (5, 20, foot), -0.75, 0.60, (0.40, 0.15)),
        ((5, 20, foot), (5, 20, foot), -0.75, 0.70, (0.90, 0.30)),
    ] {
        let specs = [unit("Block", mover), unit("Other", other)];
        let mut side = SideDeploy { placements: vec![put(&specs[0], (start, 0.4572)), put(&specs[1], (other_x, 0.4572))], ..SideDeploy::default() };
        let out = redeployment_pass_from(&specs, &[], &mut side, &mut SideDeploy::default(), &FAR, &FAR, &[marker], &Terrain::default(), 0, NOW);
        assert!(out.re_placed.iter().any(|r| r.key == "Block"), "{mover:?}: the block far from the marker moves: {out:?}");
        let (a, b) = (stand(&side.placements[0], mover.2), stand(&side.placements[1], other.2));
        assert!(a.iter().chain(&b).all(|m| inside(m, &FAR)), "{mover:?}: {:?}", side.placements[0].spot);
        let gap = a.iter().flat_map(|x| b.iter().map(move |y| obb_gap_m(x, y))).fold(f64::INFINITY, f64::min);
        assert!(gap >= INCH_M - 1e-6, "{mover:?}: {:.3} in apart", gap / INCH_M);
        let touches = |i: usize| (0..a.len()).any(|j| j != i && obb_gap_m(&a[i], &a[j]).abs() < 1e-6);
        assert!((0..a.len()).all(touches), "{mover:?}: base to base in its ranks");
    }
}

#[test]
fn a_block_with_no_arrival_space_stays_in_reserve_and_can_retry() {
    use crate::deployment::{arrive_one_plan_for_facts, ArrivalFacts, ArrivalZone};
    let zone = ArrivalZone::Rect(Rect::new(-0.9144, -0.6096, 1.8288, 1.2192));
    for band in [1.0, 6.0] {
        let facts = ArrivalFacts { own_edge_band_m: band * INCH_M, ..Default::default() };
        let arrive = |occupied: &mut Vec<Occupied>| arrive_one_plan_for_facts(
            &zone, None, &[(0.0, 0.0)], occupied, &[], &[], &facts, &Terrain::absent(),
            10, BASE_M / 2.0, true, "aofr", crate::acts::PENDING_EPOCH_AOFR_INFILTRATE_EDGE,
        );
        let mut occupied = vec![Occupied { pos: (0.0, 0.0), radius: 2.0 }];
        assert!(arrive(&mut occupied).is_none());
        assert_eq!(occupied.len(), 1);
        assert_eq!(occupied[0].pos, (0.0, 0.0));
        assert_eq!(occupied[0].radius, 2.0);
        occupied.clear();
        let plan = arrive(&mut occupied).expect("space was freed for the entire regiment");
        assert_eq!(occupied.len(), 1);
        assert_eq!(occupied[0].pos, plan.spot);
        assert_eq!(occupied[0].radius, plan.radius);
    }
}

#[test]
fn an_exhausted_deployment_zone_reports_the_stack_before_play() {
    use crate::deployment::{settle_units_at, settle_verdicts, SideDeploy, NO_ROOM_RULE_TEXT};
    let zone = Rect::new(-0.07, 0.4, 0.14, 0.115);
    let mut units = [regiment(20, &[], &zone), regiment(20, &[], &zone)];
    units[1].key = "Second".into();
    let (placements, lines) = deploy(&units, &zone, &[]);
    assert_eq!(lines, [NO_ROOM_RULE_TEXT]);
    let side = SideDeploy { placements, ..Default::default() };
    let blocks: Vec<_> = settle_units_at(&units, &side, &zone, NOW).into_iter().map(|(_, u)| u).collect();
    let verdicts = settle_verdicts(&blocks, &[1, 1], &[1.0; 2], &Terrain::absent(), &[], &[], NOW);
    assert_eq!(verdicts.len(), 2);
    for v in verdicts {
        assert!(v.overlap_other > 0);
        assert!(v.reasons().contains(&"overlaps another unit"));
    }
}

/// Two games between computer seats ended a deployment with a block the judge calls illegal. These are their placements,
/// as the table asked for them (millimetres): the side's occupied circles and, for the second, the bases already down.
fn seed_board(cells: Vec<[f64; 3]>, walls: Vec<[[f64; 2]; 2]>) -> Terrain {
    let cell_params = crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: INCH_M };
    Terrain::build(&crate::terrain::PlainTerrain { cells, walls, cell_params, ..Default::default() })
}

const SEED_ZONE: Rect = Rect { pos: (-0.9144, -0.6096), size: (1.8288, 0.3048) };
const SEED_MARKS: [(f64, f64); 3] = [(-0.4064, 0.0), (0.0, 0.0), (0.4064, 0.0)];

fn discs(rows: &[[f64; 3]]) -> Vec<Occupied> {
    rows.iter().map(|r| Occupied { pos: (r[0] / 1000.0, r[1] / 1000.0), radius: r[2] / 1000.0 }).collect()
}

/// The first: a Vanguard block, free to be moved 9" after it is placed, was moved until its rear rank hung over the table.
#[test]
fn a_vanguard_block_is_moved_no_further_than_the_table() {
    const TAKEN: [[f64; 3]; 8] = [[-12.0, -392.0, 114.0], [185.0, -567.0, 143.0], [397.0, -367.0, 99.0], [597.0, -354.0, 95.0], [-246.0, -376.0, 84.0], [822.0, -392.0, 114.0], [-431.0, -376.0, 84.0], [-642.0, -412.0, 123.0]];
    let host = [0.025, 0.050];
    let mut s = wide(10, 5, &[], &SEED_ZONE);
    (s.vanguard, s.place_in_m, s.block) = (true, Some(9.0 * INCH_M), Some(block_spec(host, 10, &[], 5, 0.0)));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 50, tough: 1, n: 10 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let mut occupied = discs(&TAKEN);
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut occupied, &[], &[], &SEED_MARKS, &seed_board(Vec::new(), Vec::new()), NOW);
    for m in &p.models {
        assert!(m.0.abs() + host[0] / 2.0 <= 36.0 * INCH_M + 1e-6 && m.1.abs() + host[1] / 2.0 <= 24.0 * INCH_M + 1e-6, "{:?} at {:?}", m, p.spot);
    }
}

/// The second: the units' circles filled the zone, so the block was put where it overlapped the fewest bases - on another
/// unit's Hero - although the rectangles left room for it.
#[test]
fn a_block_takes_a_legal_spot_when_only_the_circles_are_full() {
    const TAKEN: [[f64; 3]; 10] = [[623.0, -361.0, 98.0], [173.0, -382.0, 66.0], [-2.0, -457.0, 66.0], [198.0, -557.0, 109.0], [-581.0, -376.0, 84.0], [442.0, -533.0, 114.0], [659.0, -511.0, 157.0], [-296.0, -536.0, 98.0], [-621.0, -561.0, 98.0], [292.0, -379.0, 81.0]];
    const DOWN: [[f64; 3]; 62] = [[583.0, -341.0, 20.0], [623.0, -341.0, 20.0], [663.0, -341.0, 20.0], [583.0, -381.0, 20.0], [623.0, -381.0, 20.0], [663.0, -381.0, 20.0], [148.0, -532.0, 25.0], [173.0, -532.0, 25.0], [198.0, -532.0, 25.0], [223.0, -532.0, 25.0], [248.0, -532.0, 25.0], [148.0, -582.0, 25.0], [173.0, -582.0, 25.0], [198.0, -582.0, 25.0], [223.0, -582.0, 25.0], [248.0, -582.0, 25.0], [-581.0, -376.0, 50.0], [412.0, -503.0, 15.0], [442.0, -503.0, 15.0], [472.0, -503.0, 15.0], [502.0, -503.0, 15.0], [382.0, -533.0, 15.0], [412.0, -533.0, 15.0], [442.0, -533.0, 15.0], [472.0, -533.0, 15.0], [502.0, -533.0, 15.0], [442.0, -563.0, 15.0], [382.0, -503.0, 15.0], [599.0, -466.0, 15.0], [629.0, -466.0, 15.0], [659.0, -466.0, 15.0], [689.0, -466.0, 15.0], [719.0, -466.0, 15.0], [599.0, -496.0, 15.0], [629.0, -496.0, 15.0], [659.0, -496.0, 15.0], [689.0, -496.0, 15.0], [719.0, -496.0, 15.0], [599.0, -526.0, 15.0], [629.0, -526.0, 15.0], [659.0, -526.0, 15.0], [689.0, -526.0, 15.0], [719.0, -526.0, 15.0], [599.0, -556.0, 15.0], [629.0, -556.0, 15.0], [659.0, -556.0, 15.0], [689.0, -556.0, 15.0], [719.0, -556.0, 15.0], [754.0, -471.0, 20.0], [-336.0, -516.0, 20.0], [-296.0, -516.0, 20.0], [-256.0, -516.0, 20.0], [-336.0, -556.0, 20.0], [-296.0, -556.0, 20.0], [-256.0, -556.0, 20.0], [-661.0, -541.0, 20.0], [-621.0, -541.0, 20.0], [-581.0, -541.0, 20.0], [-661.0, -581.0, 20.0], [-621.0, -581.0, 20.0], [-581.0, -581.0, 20.0], [292.0, -379.0, 50.0]];
    let host = [0.100, 0.150];
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.block = Some(block_spec(host, 1, &[], 1, 0.0));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 100, d_mm: 150, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let (mut occupied, down) = (discs(&TAKEN), discs(&DOWN));
    // the game's ground that matters: without it a circle is still free somewhere and the case does not arise
    let cells = vec![[14.0, 7.0, 3.0], [12.0, 9.0, 3.0], [4.0, 9.0, 4.0], [8.0, 9.0, 4.0]];
    let walls = vec![[[0.0, -0.381], [0.0762, -0.381]]];
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut occupied, &down, &[], &SEED_MARKS, &seed_board(cells, walls), NOW);
    let block = Obb { c: [p.spot.0, p.spot.1], he: host.map(|v| v / 2.0), yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    assert!(inside(&block, &SEED_ZONE), "{:?}", p.spot);
    for b in &down {
        let base = Obb { c: [b.pos.0, b.pos.1], he: [b.radius; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
        assert!(obb_gap_m(&block, &base) >= INCH_M - 1e-6, "{:?} beside {:?}", p.spot, b.pos);
    }
}

/// Six ranks of 50 mm bases leave a 12" zone 5 mm of play, less than the grid's step: the scan has to start flush with the
/// zone's edge on both axes, or it has no row and hands out its centre, here on another unit.
#[test]
fn a_block_as_deep_as_the_zone_is_still_scanned() {
    let host = [0.025, 0.050];
    let mut s = wide(30, 5, &[], &SEED_ZONE);
    s.block = Some(block_spec(host, 30, &[], 5, across_yaw(&SEED_ZONE)));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 50, tough: 1, n: 30 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let friend = [Occupied { pos: SEED_ZONE.centre(), radius: BASE_M / 2.0 }];
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut friend.to_vec(), &friend, &[], &SEED_MARKS, &Terrain::default(), NOW);
    let other = Obb { c: [friend[0].pos.0, friend[0].pos.1], he: [BASE_M / 2.0; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    for m in &p.models {
        let base = Obb { c: [m.0, m.1], he: host.map(|v| v / 2.0), yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
        assert!(inside(&base, &SEED_ZONE) && obb_gap_m(&base, &other) >= INCH_M - 1e-6, "{:?} at {:?}", m, p.spot);
    }
}

/// A drawn zone with a narrow notch between a base's corners: the corners are inside, the base is not.
#[test]
fn a_block_base_is_not_set_over_a_notch_of_a_drawn_zone() {
    let zone = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [1, -12], [0, -22], [0, -12], [-36, -12]])];
    let side = 0.050;
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.block = Some(block_spec([side; 2], 1, &[], 1, 0.0));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 50, d_mm: 50, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    // the scan's spot whose centre the notch runs through, with the objective on it
    let wanted = (SEED_ZONE.pos.0 + 37.0 * side / 2.0, SEED_ZONE.pos.1 + 10.0 * side / 2.0);
    let mut full = vec![Occupied { pos: SEED_ZONE.centre(), radius: 2.0 }];
    let down = [Occupied { pos: (0.8, -0.55), radius: BASE_M / 2.0 }];
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, Some(&zone), None, &mut full, &down, &[], &[wanted], &Terrain::default(), NOW);
    assert_eq!(points_outside(&zone, p.spot, side), 0, "{:?}", p.spot);
}

/// How many points of a dense grid under a square base of `side` at `at` stand outside the drawn zone.
fn points_outside(zone: &[Zone], at: (f64, f64), side: f64) -> usize {
    let off = |i: i32| side * (f64::from(i) / 100.0 - 0.5) * 0.98;
    (0..=100).flat_map(|i| (0..=100).map(move |k| (off(i), off(k)))).filter(|o| !zones_contain(zone, (at.0 + o.0, at.1 + o.1))).count()
}

/// The same question on the first scan, over an empty zone: the circle round the base keeps its nine points inside while
/// the notch cuts in between them.
#[test]
fn the_first_scan_asks_a_drawn_zone_under_the_whole_base_too() {
    let zone = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [1, -12], [0, -17], [0, -12], [-36, -12]])];
    let side = 0.100;
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.block = Some(block_spec([side; 2], 1, &[], 1, 0.0));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 100, d_mm: 100, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let wanted = (-0.03408932, -0.41388932);
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, Some(&zone), None, &mut Vec::new(), &[], &[], &[wanted], &Terrain::default(), NOW);
    assert_eq!(points_outside(&zone, p.spot, side), 0, "{:?}", p.spot);
}

/// The same zone drawn: the flush row lies on its edge, where the rounding of a position must not put a corner outside.
#[test]
fn a_block_as_deep_as_a_drawn_zone_stands_in_it_without_a_warning() {
    let zone = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [-36, -12]])];
    let host = [0.025, 0.050];
    let mut s = wide(30, 5, &[], &SEED_ZONE);
    s.block = Some(block_spec(host, 30, &[], 5, across_yaw(&SEED_ZONE)));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 50, tough: 1, n: 30 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let (p, events) = deploy_turn(&s, 2, &SEED_ZONE, Some(&zone), None, &mut Vec::new(), &[], &[], &SEED_MARKS, &Terrain::default(), NOW);
    assert!(events.is_empty(), "{:?}: {:?}", p.spot, events.iter().map(|e| e.rule.as_str()).collect::<Vec<_>>());
}

/// Twelve ranks of 25 mm squares fill a drawn 12" zone flush: what the placement sets down, the finish must not call out of
/// the zone, though the rear row's rounded position puts its corners a thousandth of a millimetre past the edge.
#[test]
fn the_finish_judges_a_flush_block_as_the_placement_did() {
    let zone = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [-36, -12]])];
    let s = wide(60, 5, &[], &SEED_ZONE);
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, Some(&zone), None, &mut Vec::new(), &[], &[], &SEED_MARKS, &Terrain::default(), NOW);
    let unit = SettleUnit { models: p.models.iter().map(|m| [m.0 as f32, m.1 as f32]).collect(), geoms: settle_shape_geoms_blocks(&s, NOW, &[0; 60]),
        zone: SEED_ZONE, flying: false, footprint: Vec::new(), shapes: zone.to_vec(), chain_in: 9.0, blocks: vec![0; 60] };
    let v = settle_verdicts(&[unit], &[1], &[9.0], &Terrain::default(), &[], &[], NOW);
    assert_eq!(v[0].out_of_zone, 0, "{:?}", p.spot);
}

/// A 5.54 mm cut lies under the base's side of the spot by the objective.
#[test]
fn a_block_base_is_not_set_over_a_cut_narrower_than_any_grid() {
    let zone = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [-6, -12], [-7, -15], [-7, -12], [-36, -12]])];
    let side = 0.100;
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.block = Some(block_spec([side; 2], 1, &[], 1, 0.0));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 100, d_mm: 100, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let (p, _) = deploy_turn(&s, 2, &SEED_ZONE, Some(&zone), None, &mut Vec::new(), &[], &[], &[(-0.18408932, -0.41388932)], &Terrain::default(), NOW);
    assert_eq!(points_outside(&zone, p.spot, side), 0, "{:?}", p.spot);
}

/// The one question, asked directly: a notch's tip 0.4 mm into the base, two zones meeting under it, and a slit between them.
#[test]
fn a_base_is_in_the_zones_only_when_no_border_runs_through_it() {
    let half = (0.050, 0.050);
    let notch = [Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [1, -12], [0, -17], [-1, -12], [-36, -12]])];
    let tip = -17.0 * INCH_M;
    assert!(!base_in_zones(&notch, (0.0, tip + 0.0004 - 0.050), half, 0.0), "a bite of 0.4 mm");
    assert!(base_in_zones(&notch, (0.0, tip - 0.0004 - 0.050), half, 0.0), "below the tip");
    let left = Zone::Poly(vec![[-36, -24], [0, -24], [0, -12], [-36, -12]]);
    let meeting = [left.clone(), Zone::Poly(vec![[0, -24], [36, -24], [36, -12], [0, -12]])];
    let slit = [left, Zone::Poly(vec![[0, -24], [36, -24], [36, -12], [1, -12]])];
    let middle = (0.0, -18.0 * INCH_M);
    assert!(base_in_zones(&meeting, middle, half, 0.0), "zones that touch along an edge");
    assert!(!base_in_zones(&slit, middle, half, 0.0), "zones with a slit between them");
}

/// A block turned by 45 degrees, as a player may set it, flush along a slanted zone edge: its own corners are inside. The
/// straight box round it is not.
#[test]
fn the_finish_asks_a_turned_block_base_as_it_stands() {
    let zone = [Zone::Poly(vec![[-24, -24], [24, -24], [-24, 24]])];
    let table = Rect { pos: (-0.6096, -0.6096), size: (1.2192, 1.2192) };
    let mut s = wide(1, 1, &[], &table);
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 100, d_mm: 100, tough: 1, n: 1 }];
    s.facing_rad = std::f64::consts::FRAC_PI_4;
    let out_of_zone = |from_edge: f64| {
        let at = (-from_edge * std::f64::consts::FRAC_1_SQRT_2) as f32;
        let unit = SettleUnit { models: vec![[at, at]], geoms: settle_shape_geoms_blocks(&s, NOW, &[0]), zone: table,
            flying: false, footprint: Vec::new(), shapes: zone.to_vec(), chain_in: 9.0, blocks: vec![0] };
        settle_verdicts(&[unit], &[1], &[9.0], &Terrain::default(), &[], &[], NOW)[0].out_of_zone
    };
    assert_eq!(out_of_zone(0.050), 0, "flush on the edge");
    assert_eq!(out_of_zone(0.048), 1, "2 mm over it");
}

/// A drawn zone with a notch in its front edge, 6" wide and 3" deep, as catalogue polygons are written (inches).
const NOTCHED: [[i64; 2]; 7] = [[-36, -24], [36, -24], [36, -12], [3, -12], [0, -15], [-3, -12], [-36, -12]];

/// Re-Deployment asks the drawn zone as the finish does: toward the marker in the middle the block and its Hero stay out of
/// the notch. RED: only the zone's rectangle was scanned, and the block was set across the notch.
#[test]
fn a_block_that_re_deploys_asks_the_drawn_zone() {
    use crate::deployment::{redeployment_pass_from, SideDeploy};
    let hero = [0.050, 0.050];
    let mut s = regiment(5, &[hero], &SEED_ZONE);
    let base = |mm: i64, n: usize| ModelShape { is_oval: false, w_mm: mm, d_mm: mm, tough: 1, n };
    s.model_shapes = vec![base(25, 5), base(50, 1)];
    (s.re_deploy, s.shapes) = (true, vec![Zone::Poly(NOTCHED.to_vec())]);
    let start = (-0.750, -0.4572);
    let put = Placement { key: s.key.clone(), spot: start, models: s.block.as_ref().unwrap().models.iter().map(|m| (start.0 + m.0, start.1 + m.1)).collect(), ..Placement::default() };
    let mut side = SideDeploy { placements: vec![put], ..SideDeploy::default() };
    let shapes = s.shapes.clone();
    let out = redeployment_pass_from(&[s], &[], &mut side, &mut SideDeploy::default(), &SEED_ZONE, &SEED_ZONE, &[(0.0, 0.0)], &Terrain::default(), 0, NOW);
    assert!(!out.re_placed.is_empty(), "the block moves toward the marker: {out:?}");
    for b in bases(&side.placements[0], 5, &[hero], across_yaw(&SEED_ZONE)) {
        assert!(base_in_zones(&shapes, (b.c[0], b.c[1]), (b.he[0], b.he[1]), b.yaw), "a base stands over the notch: {:?}", b.c);
    }
}

/// When no spot the search finds is one the block may stand on, it stays, and the log says so.
#[test]
fn a_block_with_no_spot_to_re_deploy_to_stays_and_says_so() {
    use crate::deployment::{redeployment_pass_from, SideDeploy};
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    (s.re_deploy, s.shapes) = (true, vec![Zone::Poly(vec![[30, -24], [31, -24], [31, -23]])]);
    let start = (-0.750, -0.4572);
    let put = Placement { key: s.key.clone(), spot: start, models: vec![start], ..Placement::default() };
    let mut side = SideDeploy { placements: vec![put], ..SideDeploy::default() };
    let out = redeployment_pass_from(&[s], &[], &mut side, &mut SideDeploy::default(), &SEED_ZONE, &SEED_ZONE, &[(0.0, 0.0)], &Terrain::default(), 0, NOW);
    assert!(out.re_placed.is_empty() && side.placements[0].spot == start, "{out:?}");
    assert_eq!(out.events.iter().filter(|e| e.chosen == "stays where it is").count(), 1, "{:?}", out.events);
}

/// A block of ten 25 x 50 mm bases with Vanguard, deployed on a free table.
fn vanguard_block() -> UnitSpec {
    let mut s = wide(10, 5, &[], &SEED_ZONE);
    (s.vanguard, s.place_in_m, s.block) = (true, Some(9.0 * INCH_M), Some(block_spec([0.025, 0.050], 10, &[], 5, 0.0)));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 50, tough: 1, n: 10 }];
    s.base_r_m = deploy_base_radius_of(&s);
    s
}

/// An opposing Vanguard unit counts for no 9" gap, but the moved block still stands an inch off it. RED: it was on nobody's
/// list, and the block moved onto it on the marker.
#[test]
fn a_vanguard_block_is_not_moved_onto_an_opposing_vanguard_unit() {
    use crate::deployment::{deploy_turn_for_enemies, DeployEnemyBase};
    let s = vanguard_block();
    let turn = |enemies: &[DeployEnemyBase]| {
        deploy_turn_for_enemies(&s, 2, &SEED_ZONE, None, None, &mut Vec::new(), &[], enemies, &[(0.0, -0.2)], &seed_board(Vec::new(), Vec::new()), NOW).0
    };
    let free = turn(&[]);
    assert!(free.vanguard_pushed, "on a free table the block moves: {:?}", free.spot);
    let enemy: Vec<DeployEnemyBase> = free.models.iter().map(|&pos| DeployEnemyBase { base: Occupied { pos, radius: 0.0125 }, scout: false, vanguard: true }).collect();
    let moved = turn(&enemy);
    for b in moved.models.iter().map(|m| Obb { c: [m.0, m.1], he: [0.0125, 0.025], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() }) {
        for e in &enemy {
            let o = Obb { c: [e.base.pos.0, e.base.pos.1], he: [e.base.radius; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
            assert!(obb_gap_m(&b, &o) >= INCH_M - 1e-6, "{:?} is {:.2}\" from an opposing Vanguard base", moved.spot, obb_gap_m(&b, &o) / INCH_M);
        }
    }
}

/// A wall a millimetre long lies between two of the search's samples: the moved block does not stand on it. RED: the samples
/// missed it.
#[test]
fn a_vanguard_block_is_not_moved_onto_a_wall_shorter_than_the_samples() {
    let mut s = vanguard_block();
    (s.model_count, s.block) = (1, Some(block_spec([0.100, 0.150], 1, &[], 1, 0.0)));
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 100, d_mm: 150, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let turn = |board: &Terrain| {
        let mut occupied = Vec::new();
        deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut occupied, &[], &[], &[(0.0, -0.2)], board, NOW).0
    };
    let free = turn(&seed_board(Vec::new(), Vec::new()));
    assert!(free.vanguard_pushed, "on a free table the block moves: {:?}", free.spot);
    let m = free.models[0];
    let wall = [[m.0 + 0.015, m.1 + 0.015], [m.0 + 0.016, m.1 + 0.015]];
    let moved = turn(&seed_board(Vec::new(), vec![wall]));
    let hit = moved.models.iter().any(|m| {
        let p = (wall[0][0] + 0.0005 - m.0, wall[0][1] - m.1);
        p.0.abs() < 0.050 && p.1.abs() < 0.075
    });
    assert!(!hit, "the block at {:?} stands on the wall", moved.spot);
}

/// An all-Scout side has no side zone but the whole table: each block is asked of the rectangle it was deployed under, its
/// band. RED: it was set beside the marker, past its band, where the finish leaves it out of zone.
#[test]
fn a_scout_block_re_deploys_inside_its_own_band() {
    use crate::deployment::{redeployment_pass_from, SideDeploy};
    let band = Rect { pos: (-0.9144, -0.6096), size: (1.8288, 0.5334) };
    let mut s = regiment(5, &[], &SEED_ZONE);
    (s.re_deploy, s.scout, s.zone) = (true, true, Some(band));
    let start = (-0.750, -0.4572);
    let put = Placement { key: s.key.clone(), spot: start, models: vec![start; 5], ..Placement::default() };
    let mut side = SideDeploy { placements: vec![put], ..SideDeploy::default() };
    let table = Rect { pos: (-0.9144, -0.6096), size: (1.8288, 1.2192) };
    let out = redeployment_pass_from(&[s], &[], &mut side, &mut SideDeploy::default(), &table, &table, &[(0.0, 0.0)], &Terrain::default(), 0, NOW);
    assert!(!out.re_placed.is_empty(), "the block moves toward the marker: {out:?}");
    for b in bases(&side.placements[0], 5, &[], across_yaw(&SEED_ZONE)) {
        assert!(inside(&b, &band), "a base stands outside the band: {:?}", b.c);
    }
}

/// Spots worth the move that are all taken never reach the judge: the log still says the block stays. A unit with nothing to
/// gain anywhere gets no line.
#[test]
fn a_block_whose_spots_are_all_taken_stays_and_says_so() {
    use crate::deployment::{redeployment_pass_from, SideDeploy};
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.re_deploy = true;
    let crowd = UnitSpec { key: "Crowd".into(), model_count: 100_000, ..UnitSpec::default() };
    let pass = |start: (f64, f64)| {
        let put = Placement { key: s.key.clone(), spot: start, models: vec![start], ..Placement::default() };
        let mut side = SideDeploy { placements: vec![put], ..SideDeploy::default() };
        let all_over = Placement { key: "Crowd".into(), spot: (0.0, -0.4572), ..Placement::default() };
        let mut far = SideDeploy { placements: vec![all_over], ..SideDeploy::default() };
        redeployment_pass_from(std::slice::from_ref(&s), std::slice::from_ref(&crowd), &mut side, &mut far, &SEED_ZONE, &SEED_ZONE, &[(0.0, -0.4572)], &Terrain::default(), 0, NOW)
    };
    let out = pass((-0.750, -0.4572));
    assert!(out.re_placed.is_empty(), "{out:?}");
    assert_eq!(out.events.iter().filter(|e| e.chosen == "stays where it is").count(), 1, "{:?}", out.events);
    assert!(pass((0.0, -0.4572)).events.is_empty(), "a unit on the marker has nothing to gain");
}

/// Better spots that are all taken by its own side never reach the judge: the log still says the Vanguard block stays. RED:
/// no line.
#[test]
fn a_vanguard_block_whose_better_spots_are_taken_says_it_stays() {
    let s = vanguard_block();
    let turn = |friends: &[Occupied]| {
        let mut occupied = friends.to_vec();
        deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut occupied, &[], &[], &[(0.0, 0.0)], &seed_board(Vec::new(), Vec::new()), NOW)
    };
    let (free, _) = turn(&[]);
    assert!(free.vanguard_pushed, "on a free table the block moves: {:?}", free.spot);
    // one disc over the whole table: no spot is free, so none reaches the judge
    let (held, events) = turn(&[Occupied { pos: (0.0, 0.0), radius: 5.0 }]);
    assert!(!held.vanguard_pushed, "{:?}", held.spot);
    assert_eq!(events.iter().filter(|e| e.chosen == "stays where it is").count(), 1, "{events:?}");
}

/// The judge reads the block as its tray lands: in the yaw it deploys with, not the facing it had before. RED: 25 x 50 mm
/// bases turned a quarter were judged 12.5 mm too narrow towards the neighbour.
#[test]
fn a_turned_vanguard_block_keeps_its_inch_with_its_bases_as_they_land() {
    use crate::deployment::{deploy_turn_for_enemies, DeployEnemyBase};
    let mut s = vanguard_block();
    s.block = Some(block_spec([0.025, 0.050], 10, &[], 5, std::f64::consts::FRAC_PI_2));
    let turn = |enemies: &[DeployEnemyBase]| {
        deploy_turn_for_enemies(&s, 2, &SEED_ZONE, None, None, &mut Vec::new(), &[], enemies, &[(0.0, -0.2)], &seed_board(Vec::new(), Vec::new()), NOW).0
    };
    let free = turn(&[]);
    let right = free.models.iter().copied().fold(free.models[0], |a, b| if b.0 > a.0 { b } else { a });
    let enemy = DeployEnemyBase { base: Occupied { pos: (right.0 + 0.06, right.1), radius: 0.0125 }, scout: false, vanguard: true };
    let moved = turn(&[enemy]);
    let o = Obb { c: [enemy.base.pos.0, enemy.base.pos.1], he: [enemy.base.radius; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    for m in &moved.models {
        let b = Obb { c: [m.0, m.1], he: [0.0125, 0.025], yaw: std::f64::consts::FRAC_PI_2, kind: crate::terrain::NONE, slabs: Vec::new() };
        assert!(obb_gap_m(&b, &o) >= INCH_M - 1e-6, "{:?} is {:.2}\" from an opposing base", moved.spot, obb_gap_m(&b, &o) / INCH_M);
    }
}

/// A limited call is one side's turn of the table's alternation: the other side's unit is not moved in it. RED: with nothing
/// to gain for the side asked, the other side's unit went, and the table booked it as the asking side's answer.
#[test]
fn a_limited_pass_moves_only_the_side_it_asks() {
    use crate::deployment::{redeployment_pass_from_row_zones, SideDeploy};
    let mut s = wide(1, 1, &[], &SEED_ZONE);
    s.re_deploy = true;
    let other = UnitSpec { key: "Other".into(), ..s.clone() };
    let at = |spec: &UnitSpec, spot: (f64, f64)| {
        let put = Placement { key: spec.key.clone(), spot, models: vec![spot], ..Placement::default() };
        SideDeploy { placements: vec![put], ..SideDeploy::default() }
    };
    let pass = |first: usize| {
        let (mut on_marker, mut far_off) = (at(&s, (0.0, -0.4572)), at(&other, (-0.750, -0.4572)));
        redeployment_pass_from_row_zones(std::slice::from_ref(&s), std::slice::from_ref(&other), &mut on_marker, &mut far_off, &[], &[],
            SEED_ZONE, SEED_ZONE, &[(0.0, -0.4572)], &Terrain::default(), first, NOW, 1)
    };
    assert!(pass(0).re_placed.is_empty(), "side 1 was asked and has nothing to gain: {:?}", pass(0).re_placed);
    assert_eq!(pass(1).re_placed.len(), 1, "side 2, asked itself, moves its unit");
}

/// Ten 25 mm round bases with Vanguard in loose order.
fn vanguard_loose() -> UnitSpec {
    let mut s = UnitSpec { key: "Loose".into(), model_count: 10, vanguard: true, place_in_m: Some(9.0 * INCH_M), ..UnitSpec::default() };
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 25, d_mm: 25, tough: 1, n: 10 }];
    s.base_r_m = deploy_base_radius_of(&s);
    s.footprint = crate::deployment::deploy_footprint_offsets(10, s.base_r_m, false);
    s
}

/// The loose unit's Vanguard move does not end on an opposing Vanguard unit. RED: that unit was on nobody's list.
#[test]
fn a_loose_vanguard_unit_is_not_moved_onto_an_opposing_vanguard_unit() {
    use crate::acts::PENDING_EPOCH_LOOSE_VANGUARD_JUDGE as LOOSE;
    use crate::deployment::{deploy_turn_for_enemies, DeployEnemyBase};
    let s = vanguard_loose();
    let turn = |enemies: &[DeployEnemyBase]| {
        deploy_turn_for_enemies(&s, 2, &SEED_ZONE, None, None, &mut Vec::new(), &[], enemies, &[(0.0, -0.2)], &seed_board(Vec::new(), Vec::new()), LOOSE).0
    };
    let free = turn(&[]);
    assert!(free.vanguard_pushed, "on a free table the unit moves: {:?}", free.spot);
    let enemy: Vec<DeployEnemyBase> = free.models.iter().map(|&pos| DeployEnemyBase { base: Occupied { pos, radius: 0.0125 }, scout: false, vanguard: true }).collect();
    for m in turn(&enemy).models {
        for e in &enemy {
            let gap = (m.0 - e.base.pos.0).hypot(m.1 - e.base.pos.1) - 2.0 * 0.0125;
            assert!(gap >= INCH_M - 1e-6, "a base at {m:?} is {:.2}\" from an opposing Vanguard base", gap / INCH_M);
        }
    }
}

/// A wall a millimetre long lies between the search's samples under one 150 mm base (they stand 38 mm apart and see 20 mm):
/// the unit does not stand on it. RED: the samples missed it.
#[test]
fn a_loose_vanguard_unit_is_not_moved_onto_a_wall_shorter_than_the_samples() {
    use crate::acts::PENDING_EPOCH_LOOSE_VANGUARD_JUDGE as LOOSE;
    let mut s = vanguard_loose();
    (s.model_count, s.footprint) = (1, vec![(0.0, 0.0)]);
    s.model_shapes = vec![ModelShape { is_oval: false, w_mm: 150, d_mm: 150, tough: 1, n: 1 }];
    s.base_r_m = deploy_base_radius_of(&s);
    let turn = |board: &Terrain| deploy_turn(&s, 2, &SEED_ZONE, None, None, &mut Vec::new(), &[], &[], &[(0.0, -0.2)], board, LOOSE).0;
    let free = turn(&seed_board(Vec::new(), Vec::new()));
    assert!(free.vanguard_pushed, "on a free table the unit moves: {:?}", free.spot);
    let m = free.models[0];
    let wall = [[m.0 + 0.0185, m.1 + 0.019], [m.0 + 0.0195, m.1 + 0.019]];
    let moved = turn(&seed_board(Vec::new(), vec![wall]));
    let at = moved.models[0];
    assert!((wall[0][0] + 0.0005 - at.0).hypot(wall[0][1] - at.1) >= 0.075, "the unit at {at:?} stands on the wall");
}
