//! The computer's "fall back": an Advance straight away from the nearest enemy. From epoch 277 the menu names the real goal, so the
//! search's first move and the table's walk end in one place. All places in inches on an open table of 6 x 4 feet.
use super::*;
use crate::acts::PENDING_EPOCH_FALL_BACK_GOAL as NEW;
use crate::terrain::{CellParams, PlainTerrain, Terrain};

pub(super) fn table(walls: &[[[f64; 2]; 2]]) -> Terrain {
    Terrain::build(&PlainTerrain {
        walls: walls.iter().map(|w| w.map(|p| p.map(|x| x * IN2M))).collect(),
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// Where unit 0's centre goes when it falls back, in inches from its start.
#[derive(Debug)]
pub(super) struct Ends {
    pub search: [f64; 2],
    pub table: [f64; 2],
    /// The largest gap between the two places of one model, its joined Heroes included.
    pub apart: f64,
    /// Did it only turn on the spot, which is a Hold? In the search and on the table.
    pub held: [bool; 2],
    /// A block's facing after it, in degrees.
    pub facing: [Option<f64>; 2],
}

/// The fall back in the search's first move and on the table. `None`: the menu does not offer it.
pub(super) fn walks(st: &State, statics: &[UnitStatic], board: &Terrain, epoch: u32) -> Option<Ends> {
    let (mut st, mut statics) = (st.clone(), statics.to_vec());
    st.command_epoch = epoch;
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    let pick = crate::menu::candidates(&st, board, &statics, 0).into_iter().find(|c| c.kind == ADVANCE && c.shoot.is_none() && !c.patient)?;
    Some(both(&st, &statics, board, ADVANCE, pick.dest.unwrap(), epoch))
}

/// A move of `kind` to `dest` in the search's first move and on the table.
pub(super) fn both(st: &State, statics: &[UnitStatic], board: &Terrain, kind: i64, dest: [f64; 3], epoch: u32) -> Ends {
    let from = geom::centre(&st.positions[0]);
    let action = Action { kind, unit: st.key(0).into(), dest: Some(dest), shoot: None, charge: None, patient: false, split: None,
        traced: None, teleport: None };
    let knobs = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let search = resolve_on_board(statics, st, &action, board, crate::plan::route_root_seams(knobs).1.unwrap()).unwrap();
    // the table hands the goal over with the Advance, cut to the way across the table, a marker uncut (`execute_intent`)
    let marker = st.objectives.iter().any(|o| (o.pos[0] - dest[0]).hypot(o.pos[2] - dest[2]) < 0.001);
    let way_in = (dest[0] - f64::from(from[0])).hypot(dest[2] - f64::from(from[2])) / IN2M;
    let whole = if kind == RUSH { st.bands[0].rush } else { st.bands[0].advance };
    let band = if marker { whole } else { whole.min(way_in) };
    let mut walk = crate::mv::step::MoveRules { rules_epoch: epoch }
        .plain_move(st, board, 0, geom::to_f32(dest), band, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    let held = [search.act_moved_round[0] != st.round, walk.settle_block_turn(st, kind, epoch)];
    let mut walked = st.clone();
    walk.place(&mut walked);
    let went = |s: &State| { let c = geom::centre(&s.positions[0]); [0, 2].map(|k| f64::from(c[k] - from[k]) / IN2M) };
    let apart = std::iter::once(0).chain(st.attached[0].iter().copied()).flat_map(|u| search.positions[u].iter().zip(&walked.positions[u]))
        .map(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) / IN2M).fold(0.0, f64::max);
    let facing = [&search, &walked].map(|s| s.regiment.first().copied().flatten().map(|p| p.facing_rad.to_degrees()));
    Ends { search: went(&search), table: went(&walked), apart, held, facing }
}

/// One model at `at` with `guns`, the nearest enemy towards `near`, as far away base to base as that place (it has activated when
/// `acted`), another at `other`.
pub(super) fn line(guns: &[i64], at: [f64; 2], near: [f64; 2], other: [f64; 2], acted: bool) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = s10_line();
    statics[0].shoot = guns.iter().map(|&range| ShootProfile { name: format!("gun {range}"), range, ..Default::default() }).collect();
    (st.attached, st.attached_to) = (Rc::new(vec![Vec::new(); 4]), Rc::new(vec![None; 4]));
    let out = 1.0 + (st.radii[0][0] + st.radii[2][0]) / IN2M / (near[0] - at[0]).hypot(near[1] - at[1]);
    let near = [0, 1].map(|k| at[k] + (near[k] - at[k]) * out);
    for (u, p) in [at, [-30.0, 22.0], near, other].into_iter().enumerate() {
        st.positions[u] = vec![[p[0] * IN2M, 0.0, p[1] * IN2M]];
    }
    (st.activated[2], st.objectives) = (acted, Vec::new());
    (st, statics)
}

pub(super) const FAR: [f64; 2] = [-34.0, -22.0];

pub(super) fn same(got: [f64; 2], want: [f64; 2]) -> bool { (got[0] - want[0]).hypot(got[1] - want[1]) < 0.05 }

/// Search and table both end at `want`, model by model.
fn both_at(what: &str, ends: Option<Ends>, want: [f64; 2]) {
    let e = ends.unwrap_or_else(|| panic!("{what}: not offered"));
    assert!(same(e.search, want) && same(e.table, want) && e.apart < 0.01 && e.held == [false; 2], "{what}: {e:.2?}, want {want:.2?}");
}

/// What it is, the guns, where the unit, the nearest enemy and another one stand, whether the nearest has activated, where the unit ends.
type Row = (&'static str, &'static [i64], [f64; 2], [f64; 2], [f64; 2], bool, [f64; 2]);

/// In range only as far as the (longer) gun still reaches, out of range the whole Advance, always straight away from the nearest enemy.
#[test]
fn the_search_weighs_a_fall_back_where_the_table_walks_it() {
    let rows: [Row; 9] = [
        ("out of range", &[12], [0.0, 0.0], [-14.0, 0.0], FAR, false, [6.0, 0.0]),
        ("no gun", &[], [0.0, 0.0], [-14.0, 0.0], FAR, false, [6.0, 0.0]),
        ("in range", &[24], [0.0, 0.0], [-20.0, 0.0], FAR, false, [3.75, 0.0]),
        ("the longer of two guns", &[12, 24], [0.0, 0.0], [-20.0, 0.0], FAR, false, [3.75, 0.0]),
        ("the nearest enemy has activated, another stands across", &[24], [0.0, 0.0], [-8.0, 0.0], [18.0, 0.0], true, [6.0, 0.0]),
        ("at an angle", &[24], [0.0, 0.0], [-12.0, -4.0], FAR, false, [5.69, 1.90]),
        ("in base contact", &[24], [0.0, 0.0], [-0.01, 0.0], FAR, false, [6.0, 0.0]),
        ("the table edge ends the way, at an angle", &[12], [0.0, 20.0], [-12.0, 8.0], FAR, false, [3.21, 3.21]),
        ("the edge beside the way bends nothing", &[12], [0.0, 23.0], [-14.0, 23.0], FAR, false, [6.0, 0.0]),
    ];
    for (what, guns, at, near, other, acted, want) in rows {
        let (st, statics) = line(guns, at, near, other, acted);
        both_at(what, walks(&st, &statics, &table(&[]), NEW), want);
    }
}

/// The guns, the nearest enemy and another one, whether the nearest has activated, where the search and where the table ends.
type OldRow = (&'static [i64], [f64; 2], [f64; 2], bool, [f64; 2], [f64; 2]);

/// Below 277 the goal lies 100" out: the search and the table end apart, as in every recorded game.
#[test]
fn below_the_epoch_both_walk_as_before() {
    let rows: [OldRow; 4] = [
        (&[12], [-14.0, 0.0], FAR, false, [0.0, 0.0], [6.0, 0.0]),
        (&[24], [-20.0, 0.0], FAR, false, [1.75, 0.0], [6.0, 0.0]),
        (&[24], [-8.0, 0.0], [18.0, 0.0], true, [-5.75, 0.0], [6.0, 0.0]),
        (&[24], [-12.0, -4.0], FAR, false, [5.69, 1.90], [5.01, 3.30]),
    ];
    for (guns, near, other, acted, want_search, want_walk) in rows {
        let (st, statics) = line(guns, [0.0, 0.0], near, other, acted);
        let e = walks(&st, &statics, &table(&[]), NEW - 1).unwrap();
        assert!(same(e.search, want_search) && same(e.table, want_walk), "{near:?}: {e:.2?}");
    }
}

/// Less than half an inch to go is a Hold, and the menu has one: at the edge of the gun's reach and with the back to the table edge.
#[test]
fn a_fall_back_with_no_way_to_go_is_not_offered() {
    for (what, guns, at, near) in [("the gun's reach", 24, [0.0, 0.0], [-23.5, 0.0]), ("the table edge", 12, [35.0, 0.0], [10.0, 0.0])] {
        let (st, statics) = line(&[guns], at, near, FAR, false);
        assert!(walks(&st, &statics, &table(&[]), NEW).is_none(), "{what}");
        assert!(walks(&st, &statics, &table(&[]), NEW - 1).is_some(), "{what}: offered before");
    }
}

/// The way and the range are measured across the table: an enemy 3" off and 4" higher is 3" away, as for the shot after the move.
#[test]
fn an_enemy_higher_up_is_as_far_as_across_the_table() {
    let (mut st, statics) = line(&[6], [0.0, 0.0], [-3.0, 0.0], FAR, false);
    st.positions[2][0][1] = 4.0 * IN2M;
    both_at("4 inches higher", walks(&st, &statics, &table(&[]), NEW), [2.75, 0.0]);
}

/// A Hero and the unit he is joined to are one target, so the nearer base of the two decides whether the shot is kept: here the large base
/// beside the one whose centre is nearest. With 12" there is no way to go, with 16" a short step. Once the large one has fallen the other counts alone.
#[test]
fn a_joined_enemy_hero_and_his_unit_are_one_target() {
    let joined = |host: usize, gun: i64, large_lives: bool| {
        let (mut st, statics) = line(&[gun], [0.0, 0.0], [-12.0, 0.0], FAR, false);
        for (u, r, z) in [(0, 0.5, 0.0), (2, 0.5, 0.0), (3, 1.0, 2.0)] {
            Rc::make_mut(&mut st.radii)[u] = vec![r * IN2M];
            if u > 0 { st.positions[u] = vec![[-13.2 * IN2M, 0.0, z * IN2M]]; }
        }
        let (hero, mut with, mut of) = (5 - host, vec![Vec::new(); 4], vec![None; 4]);
        (with[host], of[hero]) = (vec![hero], Some(host));
        (st.attached, st.attached_to) = (Rc::new(with), Rc::new(of));
        if !large_lives { (st.alive[3], st.positions[3]) = (0, vec![]); }
        walks(&st, &statics, &table(&[]), NEW)
    };
    for host in [3, 2] {
        assert!(joined(host, 12, true).is_none(), "unit {host}: the large base is 11.85 inches away, every step back loses the shot");
        both_at(&format!("unit {host}, 16 inches"), joined(host, 16, true), [3.90, 0.0]);
        both_at(&format!("unit {host}, the large one has fallen"), joined(host, 12, false), [6.0, 0.0]);
        both_at(&format!("unit {host}, the large one has fallen, 16 inches"), joined(host, 16, false), [3.55, 0.0]);
    }
}

/// A fall back that ends on a marker keeps the whole Advance, as every marker goal: 12" lead round the wall's end to the marker 6" off.
#[test]
fn a_fall_back_onto_a_marker_keeps_the_whole_advance() {
    let (mut st, statics) = line(&[12], [0.0, -3.0], [0.0, -8.75], FAR, false);
    st.bands[0].advance = 12.0;
    st.objectives = vec![crate::state::Objective { pos: [0.0, 0.0, 3.0 * IN2M], owner: -1 }];
    let e = walks(&st, &statics, &table(&[[[-24.0, 0.0], [4.0, 0.0]]]), NEW).unwrap();
    assert!(e.apart < 0.01 && same([0.0, e.search[1].max(3.1)], [0.0, e.search[1]]), "both come past the wall 3 inches ahead: {e:.2?}");
}

/// Dangerous ground where the short step ends: with the inches left over from the Advance the search stepped on over it, out of range.
#[test]
fn dangerous_ground_at_the_end_of_the_short_step_is_met_by_both_alike() {
    let (st, statics) = line(&[24], [0.0, 0.0], [-20.0, 0.0], FAR, false);
    let mines = super::a_flight_ends_clear_199::pieces(crate::terrain::DANGEROUS, vec![[3.75, 0.0, 1.5, 3.0]], vec![]);
    let e = walks(&st, &statics, &mines, NEW).unwrap();
    assert!(e.apart < 0.01 && e.table[0] < 3.8, "{e:.2?}");
}

/// A wall across the way: the walk does what it does for every goal behind a wall, and the search sees the same.
#[test]
fn a_wall_in_the_way_is_met_by_both_alike() {
    for (range, near_x, wall_x) in [(12, -14.0, 3.0), (24, -20.0, 2.0)] {
        let (st, statics) = line(&[range], [0.0, 0.0], [near_x, 0.0], FAR, false);
        let e = walks(&st, &statics, &table(&[[[wall_x, -2.0], [wall_x, 2.0]]]), NEW).unwrap();
        assert!(e.apart < 0.01, "gun {range}: {e:.2?}");
        assert!(!same(e.table, [if range == 12 { 6.0 } else { 3.75 }, 0.0]), "gun {range}: the wall is in the way: {e:.2?}");
    }
}

/// The unit's own gun decides, not the longer one of the Hero joined to it, and he walks along.
#[test]
fn a_joined_hero_lends_no_reach_and_walks_along() {
    let (mut st, mut statics) = line(&[24], [0.0, 0.0], [-20.0, 0.0], FAR, false);
    statics.push(UnitStatic { name: "hero".into(), shoot: vec![ShootProfile { name: "cannon".into(), range: 36, ..Default::default() }], ..Default::default() });
    st.roster = Rc::new(Roster { profile: vec![0, 1, 0, 0], keys: st.roster.keys.clone(), index: st.roster.index.clone() });
    st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(); 2], index: HashMap::new() });
    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    st.positions[1] = vec![[0.0, 0.0, 1.5 * IN2M]];
    let e = walks(&st, &statics, &table(&[]), NEW).unwrap();
    assert!((e.search[0] - 3.75).abs() < 0.1 && e.apart < 0.01, "{e:.2?}");
}
