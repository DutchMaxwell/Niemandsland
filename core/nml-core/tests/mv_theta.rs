//! GATE G2 (NML-1073 M4-2) — `theta_star` against the recorded corpus.
//!
//! The in-repo fixture is one seed-27 arena game; the fleet gate runs the same
//! comparison over all 16 games with `cargo run --release --bin mvtheta -- <paths>`.
//!
//! WHAT IS JUDGED. `MoveRecorder.trace_model` (move_recorder.gd:198) records the
//! polyline `mv::theta::theta_star_b` returned, so every trace entry is a search whose
//! ANSWER is known. Its INPUTS are rebuilt by `mv::replay`, which marks the
//! entries trace v1 cannot pin down (the body discs of a model that
//! `mv::flow::pull_into_placed` may have moved) — those are counted, never guessed at.
//! Positions are f32 on both sides, so the comparison is exact equality.
//!
//! WHAT THE RED PROOFS FOUND (16 games, trace v2: 11 758 searches, 9 905 pop
//! records, 1 759 838 popped nodes):
//!
//!   * `fast_planner_guard` 640 instead of 320 — 239 paths and 4 972 pop
//!     records diverge. The truncation is the contract.
//!   * a strict open-list compare — only 2 PATHS move, but 1 119 POP RECORDS
//!     do. The EPS rule plus `mv::theta::cell_before` decides which node is expanded far
//!     more often than it decides the answer; without the node-level gate the
//!     rule looks inert.
//!   * swapping THETA_DIAG entries — 0 paths AND 0 pop records move, over four
//!     different swaps (0,1 / 0,4 / 2,4 / 4,7). The M4 recon called the order
//!     "load-bearing (first-wins on equal g)"; that conflates cross-expansion
//!     relaxation with within-expansion order. Inside ONE expansion the eight
//!     neighbours are independent — `g`, `parent` and the open-list SIZE cannot
//!     see the order — so it can only decide a `best_reach` near-tie, which no
//!     recorded search hits. It is still reachable, and `red_b` below builds
//!     the board on which it decides; do not simplify it away on the strength
//!     of the corpus being green.

use nml_core::mv::cost::{empty_cells, step_blocked, CellSet, Grid, StepOpts, Wall, Zone};
use nml_core::mv::geom2::{polyline_length, V2};
use nml_core::mv::replay::searches;
use nml_core::mv::theta::{
    board_extents, cell_before, cell_center_fine, theta_star_b, theta_star_bent, ThetaBend,
    ThetaCfg, ThetaOpts,
};
use nml_core::mv::{load_moves, MoveCorpus, EPS, PLAN_CELL_IN};

const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/moves_s27.jsonl");

fn corpus() -> MoveCorpus {
    load_moves(FIXTURE).unwrap_or_else(|e| panic!("{e}"))
}

struct Tally {
    total: usize,
    determined: usize,
    expanded: usize,
    matched: usize,
    moved: usize,
}

/// Replays every recorded search under `bend` (and an optional guard override),
/// counting matches against the recording and paths the bend MOVED.
fn replay(c: &MoveCorpus, bend: ThetaBend, guard: Option<i64>) -> Tally {
    let shipped = ThetaCfg::of(c.header.fast_planner, c.header.fast_planner_guard);
    let cfg = ThetaCfg::of(c.header.fast_planner, guard.unwrap_or(c.header.fast_planner_guard));
    // The shipped run is only needed to measure what a BEND moved.
    let bending = bend.strict_open || bend.diag_swap.is_some() || guard.is_some();
    let mut t = Tally { total: 0, determined: 0, expanded: 0, matched: 0, moved: 0 };
    for (ci, call) in c.calls.iter().enumerate() {
        for s in searches(ci, call, &c.header) {
            t.total += 1;
            let got = s.run_bent(call, cfg, bend);
            if bending && got != s.run(call, shipped) {
                t.moved += 1;
            }
            if !s.determined {
                continue;
            }
            t.determined += 1;
            if s.expected.len() >= 3 {
                t.expanded += 1;
            }
            if got == s.expected {
                t.matched += 1;
            }
        }
    }
    t
}

// === G2 — the corpus gate ===================================================

#[test]
fn g2a_theta_star_reproduces_every_determined_recorded_search_node_for_node() {
    let c = corpus();
    c.header.constants.check().unwrap_or_else(|e| panic!("corpus constants: {e}"));
    assert!(c.header.fast_planner, "the arena corpus must be a fast_planner recording");
    assert_eq!(c.header.fast_planner_guard, 320, "the recorded guard is the shipped 320");
    let t = replay(&c, ThetaBend::default(), None);
    assert_eq!(
        t.matched, t.determined,
        "{} of {} determined searches diverge (run the mvtheta binary for the first one)",
        t.determined - t.matched,
        t.determined
    );
    // Guard against a vacuous gate: a two-node answer can come from four
    // unchecked fallbacks, so demand that the EXPANSION LOOP is what produced a
    // large share of the judged answers.
    assert!(
        t.expanded >= 50,
        "only {} of {} determined searches ran the expansion loop",
        t.expanded,
        t.determined
    );
}

#[test]
fn g2_census() {
    let c = corpus();
    let t = replay(&c, ThetaBend::default(), None);
    println!(
        "G2 fixture: {} calls, {} recorded searches, {} determined ({} of them expanded), \
         {} matched, {} undetermined by trace v1",
        c.calls.len(),
        t.total,
        t.determined,
        t.expanded,
        t.matched,
        t.total - t.determined
    );
}

// === RED (c) — the guard is load-bearing ====================================

#[test]
fn red_c_raising_the_fast_planner_guard_moves_recorded_paths() {
    let c = corpus();
    let t = replay(&c, ThetaBend::default(), Some(640));
    assert!(
        t.moved > 0,
        "guard 640 moved no path at all — the truncation is not being reproduced"
    );
    println!("RED c: guard 640 moves {} of {} replayed searches", t.moved, t.total);
}

// === A hand-built board where the two near-tie rules are reachable ==========
//
// 8x8 inches, no walls, no terrain. Two discs: one on the start→goal diagonal
// so the straight-shot early-out cannot fire, one on the (1,1) neighbour so the
// first expansion has exactly TWO legal successors, which are EQUIDISTANT from
// the goal — the only situation in which either near-tie rule decides anything.

fn tie_board() -> (Vec<Wall>, Grid, Vec<Zone>, V2, V2, V2) {
    let walls: Vec<Wall> = Vec::new();
    let grid: Grid = Grid::default();
    let zones = vec![
        Zone { c: [3.0, 3.0], r: 0.4, whole_leg: false },  // blocks the straight start→goal line
        Zone { c: [1.5, 1.5], r: 0.3, whole_leg: false },  // blocks the (1,1) diagonal successor
    ];
    (walls, grid, zones, [0.5, 0.5], [5.5, 5.5], board_extents(8.0, 0.0))
}

fn tie_opts<'a>(zones: &'a [Zone], fine: &'a CellSet) -> ThetaOpts<'a> {
    ThetaOpts {
        step: StepOpts { ledges: &[], clearance: 0.0, zones, avoid_cells: fine, avoid_fine: fine, dangerous_debuff: false, difficult_debuff: false, unstable_danger: false },
        reach_closest: false,
    }
}

#[test]
fn red_b_swapping_two_theta_diag_entries_picks_a_different_reach_node() {
    let (walls, grid, zones, start, goal, board) = tie_board();
    let fine = CellSet::default();
    let o = tie_opts(&zones, &fine);
    // One expansion only: the loop relaxes (1,0) and (0,1), whose distances to
    // the goal are BIT-IDENTICAL (4²+5² == 5²+4²), so `rd < best_reach_d - EPS`
    // keeps whichever THETA_DIAG offered FIRST.
    let cfg = ThetaCfg::of(true, 1);
    let shipped = theta_star_b(start, goal, &walls, &grid, board, &o, cfg);
    assert_eq!(shipped, vec![start, cell_center_fine((1, 0))], "THETA_DIAG[0] is (1,0)");
    // THETA_DIAG[2] is (0,1): swap it to the front and the other one wins.
    let bent = theta_star_bent(
        start,
        goal,
        &walls,
        &grid,
        board,
        &o,
        cfg,
        ThetaBend { diag_swap: Some((0, 2)), ..Default::default() },
    );
    assert_eq!(bent, vec![start, cell_center_fine((0, 1))]);
    assert_ne!(shipped, bent, "the neighbour order decided this path");
}

#[test]
fn red_a_the_open_list_eps_rule_breaks_an_exact_tie_by_cell_order() {
    let (walls, grid, zones, start, goal, board) = tie_board();
    let fine = CellSet::default();
    let o = tie_opts(&zones, &fine);
    // Two expansions: the second pop chooses between (1,0) and (0,1), which now
    // carry an EXACTLY equal f. The shipped rule takes the `mv::theta::cell_before`
    // smaller one — (0,1) — even though (1,0) was found first; a strict
    // `f < best_f` keeps (1,0).
    let cfg = ThetaCfg::of(true, 2);
    let shipped = theta_star_b(start, goal, &walls, &grid, board, &o, cfg);
    let bent = theta_star_bent(
        start,
        goal,
        &walls,
        &grid,
        board,
        &o,
        cfg,
        ThetaBend { strict_open: true, ..Default::default() },
    );
    assert_ne!(
        shipped, bent,
        "the EPS rule + _cell_before tie-break decided which node was expanded"
    );
    // The shipped run expanded (0,1) and reached up the Y axis; the strict one
    // expanded (1,0) and reached along X.
    assert!(shipped.last().unwrap()[1] > shipped.last().unwrap()[0]);
    assert!(bent.last().unwrap()[0] > bent.last().unwrap()[1]);
}

// === Unit tests =============================================================

#[test]
fn cell_before_is_the_world_frame_cell_order() {
    assert!(cell_before((0, 5), (1, -5)), "x wins before y is even read");
    assert!(!cell_before((1, -5), (0, 5)));
    assert!(cell_before((2, 3), (2, 4)), "equal x falls through to y");
    assert!(!cell_before((2, 4), (2, 3)));
    assert!(!cell_before((2, 3), (2, 3)), "it is a STRICT order — no self-tie");
    // Negative cells order the same way (the planner frame is 0-origin, but
    // `cell_of` floors, so a point just off the board yields -1).
    assert!(cell_before((-1, 0), (0, 0)));
}

#[test]
fn cell_center_fine_and_board_extents_mirror_godot() {
    assert_eq!(cell_center_fine((0, 0)), [0.5 * PLAN_CELL_IN as f32, 0.5]);
    assert_eq!(cell_center_fine((3, 7)), [3.5, 7.5]);
    assert_eq!(cell_center_fine((-1, -2)), [-0.5, -1.5]);
    // board_y_in 0 (or below EPS) means "square", #215.
    assert_eq!(board_extents(72.0, 0.0), [72.0, 72.0]);
    assert_eq!(board_extents(72.0, 48.0), [72.0, 48.0]);
    assert_eq!(board_extents(72.0, EPS), [72.0, 72.0], "EPS itself is not > EPS");
}

/// A hand-built 3x3" board: one disc in the middle cell. The straight line is
/// blocked, so the search runs, and the answer must be a legal bent path.
#[test]
fn theta_on_a_hand_built_3x3_grid_bends_around_the_middle_cell() {
    let walls: Vec<Wall> = Vec::new();
    let grid: Grid = Grid::default();
    let start: V2 = [0.5, 0.5];
    let goal: V2 = [2.5, 2.5];
    let board = board_extents(3.0, 3.0);
    let fine = CellSet::default();
    let cfg = ThetaCfg::default();

    // No obstacle at all: the early-out returns the straight line untouched.
    let clear = theta_star_b(
        start,
        goal,
        &walls,
        &grid,
        board,
        &ThetaOpts::new(StepOpts::new(0.0, &[])),
        cfg,
    );
    assert_eq!(clear, vec![start, goal], "a clear straight shot never enters the loop");

    let zones = vec![Zone { c: [1.5, 1.5], r: 0.6, whole_leg: false }];
    let o = tie_opts(&zones, &fine);
    let path = theta_star_b(start, goal, &walls, &grid, board, &o, cfg);
    assert!(path.len() >= 3, "the path must bend, got {path:?}");
    assert_eq!(path[0], start);
    assert_eq!(*path.last().unwrap(), goal, "an unbounded search reaches the goal cell");
    for w in path.windows(2) {
        assert!(!step_blocked(w[0], w[1], &walls, &o.step), "leg {:?}->{:?} is blocked", w[0], w[1]);
    }
    assert!(
        polyline_length(&path) > nml_core::mv::distance_to(start, goal) + EPS,
        "going around costs more than the blocked straight line"
    );
    // Deterministic: same inputs, same answer.
    assert_eq!(path, theta_star_b(start, goal, &walls, &grid, board, &o, cfg));
    // `empty_cells()` is the shared empty set the flow's `oi` implies.
    assert!(empty_cells().is_empty());
}


// === Trace v2 — every search checkable, and every popped node ===============

const FIXTURE_V2: &str =
    concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/moves_v2_s27_head.jsonl");

struct V2Tally {
    searches: usize,
    determined: usize,
    path_ok: usize,
    aligned: usize,
    pops_ok: usize,
    pops: usize,
    spent_ok: usize,
    spent: usize,
    unaligned_calls: usize,
}

/// Replays a trace v2 corpus: the `pull` field makes every search's zone set
/// exact, and `theta_searches` pins every popped node.
fn replay_v2(bend: ThetaBend) -> V2Tally {
    let c = load_moves(FIXTURE_V2).unwrap_or_else(|e| panic!("{e}"));
    let cfg = ThetaCfg::of(c.header.fast_planner, c.header.fast_planner_guard);
    let mut t = V2Tally {
        searches: 0,
        determined: 0,
        path_ok: 0,
        aligned: 0,
        pops_ok: 0,
        pops: 0,
        spent_ok: 0,
        spent: 0,
        unaligned_calls: 0,
    };
    for (ci, call) in c.calls.iter().enumerate() {
        let all = searches(ci, call, &c.header);
        let mut mine = Vec::with_capacity(all.len());
        let mut ran = Vec::with_capacity(all.len());
        for s in &all {
            let (path, pops) = s.run_traced(call, cfg, bend);
            ran.push(!pops.is_empty());
            mine.push((path, pops));
        }
        let need = ran.iter().filter(|r| **r).count();
        // The recorder writes no entry for an early-out and appends the untangle
        // re-routes at the tail, so the port may need FEWER lists, never more.
        let align = if need <= call.trace.theta_searches.len() {
            nml_core::mv::replay::align_searches(&ran)
        } else {
            t.unaligned_calls += 1;
            vec![None; all.len()]
        };
        for (si, s) in all.iter().enumerate() {
            t.searches += 1;
            if s.determined {
                t.determined += 1;
            }
            if mine[si].0 == s.expected {
                t.path_ok += 1;
            }
            if let Some(Some(k)) = align.get(si) {
                t.aligned += 1;
                let rec = &call.trace.theta_searches[*k];
                t.pops += rec.len();
                if rec.len() == mine[si].1.len()
                    && rec.iter().zip(&mine[si].1).all(|(r, m)| {
                        (r.g - m.g).abs() <= 1e-9 && r.parent == m.parent && r.open == m.open
                    })
                {
                    t.pops_ok += 1;
                }
            }
            if let Some(spent) = s.walk_spent {
                t.spent += 1;
                if (polyline_length(&s.run_walk(call)) - spent).abs() <= 1e-9 {
                    t.spent_ok += 1;
                }
            }
        }
    }
    t
}

#[test]
fn g2b_trace_v2_pins_every_search_and_every_popped_node() {
    let t = replay_v2(ThetaBend::default());
    assert_eq!(t.determined, t.searches, "the `pull` field must make every search exact");
    assert_eq!(t.path_ok, t.searches, "{} paths diverge", t.searches - t.path_ok);
    assert_eq!(t.unaligned_calls, 0, "a call's pop lists could not be aligned");
    assert!(t.aligned > 0 && t.pops > 1000, "only {} pops over {} searches", t.pops, t.aligned);
    assert_eq!(
        t.pops_ok, t.aligned,
        "{} of {} pop records diverge in g / parent / open size",
        t.aligned - t.pops_ok, t.aligned
    );
    assert_eq!(t.spent_ok, t.spent, "{} walk_spent values diverge", t.spent - t.spent_ok);
    println!(
        "G2 v2: {} searches all determined, {} paths exact, {} pop records exact ({} nodes), \
         {} walk_spent exact",
        t.searches, t.path_ok, t.pops_ok, t.pops, t.spent_ok
    );
}

#[test]
fn red_h_a_strict_open_compare_moves_recorded_pop_records() {
    // The node-level gate is the one that can see this rule at all: on the whole
    // 16-game corpus a strict compare moves 2 paths but 1 119 pop records.
    let t = replay_v2(ThetaBend { strict_open: true, ..Default::default() });
    assert!(
        t.pops_ok < t.aligned,
        "a strict open-list compare left all {} pop records intact",
        t.aligned
    );
    println!("RED h: strict open -> {} of {} pop records diverge", t.aligned - t.pops_ok, t.aligned);
}

/// aifix route lane: `step_blocked` (wall box cull + disc cull) answers exactly like the plain "ask every wall, ask every
/// disc" loops it replaced — 60,000 random steps over random walls and discs, clearance 0.5 and 0 (the unculled branch).
#[test]
fn step_blocked_equals_the_unculled_scan() {
    use nml_core::mv::cost::{step_blocked, wall_blocks, zone_blocks, CellSet, Zone};
    use nml_core::mv::geom2::V2;
    let mut seed = 0xD1B5_4A32_D192_ED03u64;
    let mut rnd = move || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 11) as f64 / (1u64 << 53) as f64
    };
    let empty = CellSet::default();
    let mut blocked = 0usize;
    for round in 0..12 {
        let walls: Vec<[V2; 2]> = (0..40)
            .map(|_| {
                let a: V2 = [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32];
                [a, [a[0] + (rnd() * 8.0 - 4.0) as f32, a[1] + (rnd() * 8.0 - 4.0) as f32]]
            })
            .collect();
        let zones: Vec<Zone> = (0..6).map(|_| Zone { c: [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32], r: 1.0 + rnd() * 4.0, whole_leg: false }).collect();
        let clearance = if round % 4 == 3 { 0.0 } else { 0.5 };
        let opts = StepOpts { ledges: &[], clearance, zones: &zones, avoid_cells: &empty, avoid_fine: &empty, dangerous_debuff: false, difficult_debuff: false, unstable_danger: false };
        for _ in 0..5000 {
            let p: V2 = [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32];
            let c: V2 = [p[0] + (rnd() * 6.0 - 3.0) as f32, p[1] + (rnd() * 6.0 - 3.0) as f32];
            let plain = (clearance > 0.0 && walls.iter().any(|w| wall_blocks(p, c, w[0], w[1], clearance)))
                || (clearance <= 0.0 && nml_core::mv::path_crosses_wall_opt(p, c, &walls))
                || zones.iter().any(|z| zone_blocks(p, c, z.c, z.r));
            assert_eq!(step_blocked(p, c, &walls, &opts), plain, "round {round} step {p:?}->{c:?}");
            blocked += plain as usize;
        }
    }
    assert!(blocked > 1000 && blocked < 59_000, "the draw must exercise both answers, got {blocked}");
}

/// aifix route lane: the `WallIndex` (grid over the walls, built once per search) answers `step_blocked` and
/// `cspace_blocked` exactly like the plain scans — 60,000 random steps over random wall sets (below and above the index
/// threshold), clearance 0.5 and 0, with discs and terrain.
#[test]
fn the_wall_index_answers_exactly_like_the_scan() {
    use nml_core::mv::cost::{cspace_blocked, step_blocked, CellSet, WallIndex, Zone};
    use nml_core::mv::geom2::V2;
    let mut seed = 0x2545_F491_4F6C_DD1Du64;
    let mut rnd = move || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 11) as f64 / (1u64 << 53) as f64
    };
    let empty = CellSet::default();
    let mut blocked = 0usize;
    for round in 0..12 {
        let n = if round < 2 { 5 } else { 30 + round * 3 };
        let walls: Vec<[V2; 2]> = (0..n)
            .map(|_| {
                let a: V2 = [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32];
                [a, [a[0] + (rnd() * 10.0 - 5.0) as f32, a[1] + (rnd() * 10.0 - 5.0) as f32]]
            })
            .collect();
        let zones: Vec<Zone> = (0..3).map(|_| Zone { c: [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32], r: 1.0 + rnd() * 3.0, whole_leg: false }).collect();
        let mut grid = Grid::default();
        for cx in 0..24 {
            for cz in 0..16 {
                if rnd() < 0.3 {
                    grid.insert((cx, cz), (rnd() * 5.0) as i64);
                }
            }
        }
        let clearance = if round % 4 == 3 { 0.0 } else { 0.5 };
        let opts = StepOpts { ledges: &[], clearance, zones: &zones, avoid_cells: &empty, avoid_fine: &empty, dangerous_debuff: false, difficult_debuff: false, unstable_danger: false };
        let ix = WallIndex::new(&walls);
        for _ in 0..5000 {
            let p: V2 = [(rnd() * 80.0 - 4.0) as f32, (rnd() * 56.0 - 4.0) as f32];
            let c: V2 = [p[0] + (rnd() * 8.0 - 4.0) as f32, p[1] + (rnd() * 8.0 - 4.0) as f32];
            let plain = step_blocked(p, c, &walls, &opts);
            assert_eq!(ix.step_blocked(p, c, &opts), plain, "round {round} step {p:?}->{c:?}");
            assert_eq!(ix.cspace_blocked(p, c, &grid, &opts), cspace_blocked(p, c, &walls, &grid, &opts), "round {round} cspace");
            blocked += plain as usize;
        }
    }
    assert!(blocked > 1000 && blocked < 59_000, "the draw must exercise both answers, got {blocked}");
}

/// aifix route lane: the planner's `CostMemo` answers EXACTLY what `terrain_cost_at` answers — same grid, same options,
/// bit for bit — over 40,000 random points (board and outside), with typed cells, both avoid sets and the debuff flags;
/// `segment_cost` and the `cspace_blocked` terrain half agree through it as well.
#[test]
fn the_cost_memo_answers_exactly_like_terrain_cost_at() {
    use nml_core::mv::cost::{cspace_blocked, segment_cost, terrain_cost_at, CellSet, CostMemo, WallIndex};
    use nml_core::mv::geom2::V2;
    let mut seed = 0x9E37_79B9_7F4A_7C15u64;
    let mut rnd = move || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 11) as f64 / (1u64 << 53) as f64
    };
    for round in 0..8 {
        let (mut grid, mut avoid, mut fine) = (Grid::default(), CellSet::default(), CellSet::default());
        for cx in 0..24 {
            for cz in 0..16 {
                if rnd() < 0.45 {
                    grid.insert((cx, cz), (rnd() * 5.0) as i64);
                }
                if round % 2 == 1 && rnd() < 0.05 {
                    avoid.insert((cx, cz));
                }
            }
        }
        for fx in 0..72 {
            for fz in 0..48 {
                if round >= 4 && rnd() < 0.03 {
                    fine.insert((fx, fz));
                }
            }
        }
        let opts = StepOpts {
            ledges: &[],
            clearance: 0.5,
            zones: &[],
            avoid_cells: &avoid,
            avoid_fine: &fine,
            dangerous_debuff: round == 2,
            difficult_debuff: round == 3,
            unstable_danger: false,
        };
        let mut memo = CostMemo::new(72, 48);
        for _ in 0..5000 {
            let p: V2 = [(rnd() * 80.0 - 4.0) as f32, (rnd() * 56.0 - 4.0) as f32];
            let (a, b) = (memo.cost(p, &grid, &opts), terrain_cost_at(p, &grid, &opts));
            assert!(a == b, "round {round} point {p:?}: memo {a} vs direct {b}");
            let q: V2 = [(rnd() * 72.0) as f32, (rnd() * 48.0) as f32];
            assert_eq!(memo.segment_cost(p, q, &grid, &opts), segment_cost(p, q, &grid, &opts), "round {round} segment");
            // cspace_blocked = the step test (walls, discs, avoid sets) OR the sampled terrain: the index + the memo's tail
            let wi = WallIndex::new(&[]);
            assert_eq!(
                wi.step_blocked(p, q, &opts) || memo.cspace_tail(p, q, &grid, &opts),
                cspace_blocked(p, q, &[], &grid, &opts),
                "round {round} cspace"
            );
        }
    }
}
