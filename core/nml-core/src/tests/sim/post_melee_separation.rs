//! Regression tests for post-melee 1" charger separation (`EPOCH_146_POST_MELEE_SEPARATION = 146`).
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_146_POST_MELEE_SEPARATION};
use crate::terrain::{CellParams, PlainTerrain, Terrain};

fn flat_board(feet: [f64; 2], walls: Vec<[[f64; 2]; 2]>) -> Terrain {
    Terrain::build(&PlainTerrain {
        walls,
        cell_params: CellParams {
            table_size_feet: feet,
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

/// Exact 5v10 melee contact board (5 x 25mm round bases vs 10 x 32mm round bases in two ranks).
fn contact_board_5v10() -> (State, Vec<UnitStatic>, Terrain) {
    let (mut st, statics) = vr_charge_line(0.0);
    st.player = vec![1, 2];
    st.positions[0] = [-0.066, -0.033, 0.0, 0.033, 0.066]
        .into_iter()
        .map(|x| [x, 0.0, 0.0031])
        .collect();
    let mut warriors = Vec::new();
    for z in [-0.0254, -0.0654] {
        for x in [-0.08, -0.04, 0.0, 0.04, 0.08] {
            warriors.push([x, 0.0, z]);
        }
    }
    st.positions[1] = warriors;
    st.alive = vec![5, 10];
    st.wounds = vec![vec![1; 5], vec![1; 10]];
    st.radii = Rc::new(vec![vec![0.0125; 5], vec![0.016; 10]]);
    (st, statics, flat_board([4.0, 4.0], vec![]))
}

fn min_gap_in(st: &State, a: usize, b: usize) -> f64 {
    let mut best = f64::INFINITY;
    for (i, &p) in st.positions[a].iter().enumerate() {
        let ra = st.radii[a].get(i).copied().unwrap_or(DEFAULT_BASE_RADIUS_M);
        for (j, &q) in st.positions[b].iter().enumerate() {
            let rb = st.radii[b].get(j).copied().unwrap_or(DEFAULT_BASE_RADIUS_M);
            let g = geom::pair_gap_m(
                geom::to_f32(p),
                ra,
                st.base_shape(a),
                geom::to_f32(q),
                rb,
                st.base_shape(b),
            ) / IN2M;
            best = best.min(g);
        }
    }
    best
}

fn remove_indices(st: &mut State, u: usize, drop: &[usize]) {
    let keep_pos: Vec<[f64; 3]> = st.positions[u]
        .iter()
        .enumerate()
        .filter(|(i, _)| !drop.contains(i))
        .map(|(_, &p)| p)
        .collect();
    let keep_w: Vec<i64> = st.wounds[u]
        .iter()
        .enumerate()
        .filter(|(i, _)| !drop.contains(i))
        .map(|(_, &w)| w)
        .collect();
    st.positions[u] = keep_pos;
    st.wounds[u] = keep_w;
    if let Some(r) = Rc::get_mut(&mut st.radii) {
        let keep_r: Vec<f64> = r[u]
            .iter()
            .enumerate()
            .filter(|(i, _)| !drop.contains(i))
            .map(|(_, &rv)| rv)
            .collect();
        r[u] = keep_r;
    }
    st.alive[u] = st.positions[u].len() as i64;
}

fn run_consolidate(st: &mut State, statics: &[UnitStatic], board: &Terrain, epoch: u32) -> (Vec<String>, Vec<String>) {
    let mut tray = Tray::supplied(vec![]);
    let mut shot = ShootResult::default();
    let seams = Seams { movement: true, rules_epoch: epoch, ..Seams::default() };
    consolidate_after_melee(st, statics, Cover::Board(board), seams, 0, 1, Some((&mut tray, &mut shot)));
    let said: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    (said, shot.log)
}

fn max_move_in(before: &[[f64; 3]], after: &[[f64; 3]]) -> f64 {
    before
        .iter()
        .zip(after)
        .map(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) / IN2M)
        .fold(0.0_f64, f64::max)
}

#[test]
fn asymmetric_casualties_without_wrap_reaches_one_inch_at_146_and_replays_below() {
    let (mut base, statics, board) = contact_board_5v10();
    (crate::mv::step::MoveRules { rules_epoch: EPOCH_146_POST_MELEE_SEPARATION - 1 })
        .pile_in_state(&mut base, &board, 0, 1, true);
    // Drop left 3 chargers and both piled-in flank wrappers (indices 5 and 9) -> 2v8 skewed centroids.
    remove_indices(&mut base, 0, &[0, 1, 2]);
    remove_indices(&mut base, 1, &[5, 9]);

    let mut old = base.clone();
    run_consolidate(&mut old, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION - 1);
    let old_gap = min_gap_in(&old, 0, 1);
    assert!(old_gap < 0.60, "below 146 replays the legacy tilted centroid pullback (~0.548\"), got {old_gap:.4}\"");

    let mut new = base.clone();
    let before = new.positions[0].clone();
    let (said, _) = run_consolidate(&mut new, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION);
    let new_gap = min_gap_in(&new, 0, 1);
    let moved = max_move_in(&before, &new.positions[0]);
    assert!(new_gap >= 1.0 - 1e-4, "epoch 146 must reach >= 1\" gap, got {new_gap:.4}\"");
    assert!(moved <= 1.05, "no wrap present: straight pullback stays ~1\", moved {moved:.4}\"");
    assert!(crate::mv::legal::rest_illegal(&new, &board, &[0], EPOCH_146_POST_MELEE_SEPARATION).is_empty());
    assert!(said.iter().any(|l| l.contains("moves back 1\"")), "log: {said:?}");
}

#[test]
fn live_chargers_clear_wrapped_flanks_from_epoch_146() {
    let gap_after_pullback = |rules_epoch| {
        let (mut st, statics, board) = contact_board_5v10();
        (crate::mv::step::MoveRules { rules_epoch }).pile_in_state(&mut st, &board, 0, 1, true);
        run_consolidate(&mut st, &statics, &board, rules_epoch);
        min_gap_in(&st, 0, 1)
    };

    let old_gap = gap_after_pullback(EPOCH_146_POST_MELEE_SEPARATION - 1);
    assert!((old_gap - 0.2747).abs() < 1e-4, "legacy gap changed to {old_gap:.4} inches");
    let new_gap = gap_after_pullback(EPOCH_146_POST_MELEE_SEPARATION);
    assert!((1.0..1.001).contains(&new_gap), "expected minimum separation, got {new_gap:.4} inches");
    let gap = gap_after_pullback(CURRENT_RULES_EPOCH);
    assert!(gap >= 1.0 - 1e-4, "live pullback left a {gap:.4} inch gap");
}

#[test]
fn wrapped_pile_in_extends_minimum_distance_past_one_inch_at_146() {
    for (label, drop_a, drop_b) in [
        ("5v10 symmetric wrap", &[][..], &[][..]),
        ("4v8 wrapped", &[0][..], &[0, 1][..]),
        ("2v8 right-flank wrapped", &[0, 1, 2][..], &[0, 1][..]),
    ] {
        let (mut base, statics, board) = contact_board_5v10();
        (crate::mv::step::MoveRules { rules_epoch: EPOCH_146_POST_MELEE_SEPARATION - 1 })
            .pile_in_state(&mut base, &board, 0, 1, true);
        remove_indices(&mut base, 0, drop_a);
        remove_indices(&mut base, 1, drop_b);

        let mut old = base.clone();
        run_consolidate(&mut old, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION - 1);
        let old_gap = min_gap_in(&old, 0, 1);
        assert!(old_gap < 0.85, "{label}: epoch 145 keeps legacy sub-1\" pullback, got {old_gap:.4}\"");

        let mut new = base.clone();
        let before = new.positions[0].clone();
        run_consolidate(&mut new, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION);
        let new_gap = min_gap_in(&new, 0, 1);
        let moved = max_move_in(&before, &new.positions[0]);
        assert!(new_gap >= 1.0 - 1e-4, "{label}: epoch 146 must reach >= 1\" separation, got {new_gap:.4}\"");
        assert!(moved > 1.0 && moved < 2.2, "{label}: extends to minimum clearing distance, moved {moved:.4}\"");
        if label.starts_with("5v10") {
            let max_dx = before.iter().zip(&new.positions[0]).map(|(a, b)| (b[0] - a[0]).abs() / IN2M).fold(0.0_f64, f64::max);
            assert!(max_dx < 0.01, "symmetric wrap must pull straight back along +Z, max_dx={max_dx:.4}\"");
        }
        assert!(crate::mv::legal::rest_illegal(&new, &board, &[0], EPOCH_146_POST_MELEE_SEPARATION).is_empty());
    }
}

#[test]
fn blocked_by_wall_or_table_edge_moves_to_largest_backward_gap_never_toward_enemy() {
    // Corridor wall 0.60" behind the charger's back edge (charger at z=0, r=1", enemy at z=-2", r=1" -> contact at z=-1").
    let (mut st, statics) = vr_charge_line(0.0);
    st.player = vec![1, 2];
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[1] = vec![[0.0, 0.0, -2.0 * IN2M]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    let wall_z = 1.60 * IN2M;
    let corridor_board = flat_board(
        [4.0, 4.0],
        vec![
            [[-5.0 * IN2M, wall_z], [5.0 * IN2M, wall_z]],
            [[-1.15 * IN2M, -5.0 * IN2M], [-1.15 * IN2M, 5.0 * IN2M]],
            [[1.15 * IN2M, -5.0 * IN2M], [1.15 * IN2M, 5.0 * IN2M]],
        ],
    );
    let mut open_wall_st = st.clone();
    let before = st.positions[0][0];
    let (said, _) = run_consolidate(&mut st, &statics, &corridor_board, EPOCH_146_POST_MELEE_SEPARATION);
    let dz_in = (st.positions[0][0][2] - before[2]) / IN2M;
    let gap = min_gap_in(&st, 0, 1);
    assert!(dz_in > 0.35 && dz_in < 0.65, "moves straight back up to corridor rear wall (~0.55\"), got dz={dz_in:.4}\"");
    assert!(gap > 0.35 && gap < 0.65, "maximizes straight backward gap under corridor wall block, got {gap:.4}\"");
    assert!(said.iter().any(|l| l.contains("blocked from full 1\" separation")), "log: {said:?}");

    // Without side walls, a single horizontal rear wall still allows strictly backward diagonal separation (dz > 0).
    let open_wall_board = flat_board([4.0, 4.0], vec![[[-20.0 * IN2M, wall_z], [20.0 * IN2M, wall_z]]]);
    run_consolidate(&mut open_wall_st, &statics, &open_wall_board, EPOCH_146_POST_MELEE_SEPARATION);
    let ow_dz = (open_wall_st.positions[0][0][2] - before[2]) / IN2M;
    let ow_gap = min_gap_in(&open_wall_st, 0, 1);
    assert!(ow_dz > 0.35, "diagonal slide along open rear wall still moves strictly backward, dz={ow_dz:.4}\"");
    assert!(ow_gap > 0.80, "open rear wall achieves larger backward gap than straight corridor, gap={ow_gap:.4}\"");

    // Table edge 0.50" behind charger on a 4ft board (half-depth = 24", charger centre at z = +22.5", rear edge at 23.5").
    let (mut edge_st, edge_statics) = vr_charge_line(0.0);
    edge_st.player = vec![1, 2];
    edge_st.positions[0] = vec![[0.0, 0.0, 22.5 * IN2M]];
    edge_st.positions[1] = vec![[0.0, 0.0, 20.5 * IN2M]];
    edge_st.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    let open_board = flat_board([4.0, 4.0], vec![]);
    // Put a flanking enemy on left and right along the edge so the charger cannot sidestep past 1" along the edge.
    edge_st.positions[1].push([-2.2 * IN2M, 0.0, 22.5 * IN2M]);
    edge_st.positions[1].push([2.2 * IN2M, 0.0, 22.5 * IN2M]);
    edge_st.wounds[1] = vec![1, 1, 1];
    edge_st.alive[1] = 3;
    edge_st.radii = Rc::new(vec![vec![IN2M], vec![IN2M, IN2M, IN2M]]);
    let edge_before = edge_st.positions[0][0];
    run_consolidate(&mut edge_st, &edge_statics, &open_board, EPOCH_146_POST_MELEE_SEPARATION);
    let edge_dz = (edge_st.positions[0][0][2] - edge_before[2]) / IN2M;
    assert!(edge_dz > 0.35 && edge_dz <= 0.501, "moves straight back to the table edge, dz={edge_dz:.4}\"");
    assert!(edge_st.positions[0][0][2] >= edge_before[2], "never moves toward the enemy");
    assert!(crate::mv::legal::rest_illegal(&edge_st, &open_board, &[0], EPOCH_146_POST_MELEE_SEPARATION)
        .iter().all(|i| i.kind == "enemy_within_1in"));
}

#[test]
fn rear_enemy_keeps_one_inch_clearance_when_blocking_pullback() {
    let mut st = four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.alive = vec![1, 0, 1, 1];
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],            // charger (r=1")
        vec![],                           // unused
        vec![[0.0, 0.0, -2.0 * IN2M]],    // fought enemy in base contact
        vec![[0.0, 0.0, 3.5 * IN2M]],     // rear enemy 1.5" behind charger's rear edge -> max backward step is 0.5"
    ];
    st.wounds = vec![vec![1], vec![], vec![1], vec![1]];
    st.radii = Rc::new(vec![vec![IN2M], vec![], vec![IN2M], vec![IN2M]]);
    // Add walls on left and right corridors at x = +/-1.1" so the charger can only move straight back in Z.
    let board = flat_board(
        [4.0, 4.0],
        vec![
            [[-1.15 * IN2M, -5.0 * IN2M], [-1.15 * IN2M, 5.0 * IN2M]],
            [[1.15 * IN2M, -5.0 * IN2M], [1.15 * IN2M, 5.0 * IN2M]],
        ],
    );
    let statics = vec![UnitStatic::default(); 4];
    let mut tray = Tray::supplied(vec![]);
    let mut shot = ShootResult::default();
    let seams = Seams { movement: true, rules_epoch: EPOCH_146_POST_MELEE_SEPARATION, ..Seams::default() };
    consolidate_after_melee(&mut st, &statics, Cover::Board(&board), seams, 0, 2, Some((&mut tray, &mut shot)));
    let gap_front = min_gap_in(&st, 0, 2);
    let gap_rear = min_gap_in(&st, 0, 3);
    assert!(gap_front > 0.40 && gap_front <= 0.51, "pulls back up to the rear enemy's 1\" buffer, front={gap_front:.4}\"");
    assert!(gap_rear >= 0.99, "must NOT enter the rear enemy's 1\" zone, rear={gap_rear:.4}\"");
}

#[test]
fn completely_boxed_in_stays_put_and_logs_no_legal_spot() {
    let (mut st, statics) = vr_charge_line(0.0);
    st.player = vec![1, 2];
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[1] = vec![[0.0, 0.0, -2.0 * IN2M]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    // Wall flush behind the charger's rear edge (z = +1.02") and walls on left & right.
    let board = flat_board(
        [4.0, 4.0],
        vec![
            [[-5.0 * IN2M, 1.02 * IN2M], [5.0 * IN2M, 1.02 * IN2M]],
            [[-1.02 * IN2M, -5.0 * IN2M], [-1.02 * IN2M, 5.0 * IN2M]],
            [[1.02 * IN2M, -5.0 * IN2M], [1.02 * IN2M, 5.0 * IN2M]],
        ],
    );
    let before = st.positions[0][0];
    let boxed_seams = Seams { movement: true, rules_epoch: EPOCH_146_POST_MELEE_SEPARATION, ..Seams::default() };
    let (_, human_moved) = apply_post_melee(&st, &board, (0, 1), "Alpha", (1.0, true, "pull-back", 0.0), "", boxed_seams)
        .expect("boxed-in human charger staying put must not be soft-locked at epoch 146");
    assert!(!human_moved);
    let (said, _) = run_consolidate(&mut st, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION);
    assert_eq!(st.positions[0][0], before, "boxed-in charger must stay put");
    assert_eq!(st.moved_round[0], -1, "unmoved charger must not be stamped moved");
    assert!(said.iter().any(|l| l.contains("stays put (no legal spot to move back 1\"")), "log: {said:?}");
}

#[test]
fn human_apply_post_melee_accepts_wrapped_minimum_and_refuses_excess() {
    let (mut base, _statics, board) = contact_board_5v10();
    (crate::mv::step::MoveRules { rules_epoch: EPOCH_146_POST_MELEE_SEPARATION - 1 })
        .pile_in_state(&mut base, &board, 0, 1, true);
    let seams_146 = Seams { movement: true, rules_epoch: EPOCH_146_POST_MELEE_SEPARATION, ..Seams::default() };
    let seams_old = Seams { rules_epoch: EPOCH_146_POST_MELEE_SEPARATION - 1, ..seams_146 };
    let sep_plan = solve_post_melee_separation(&base, &board, 0, 1, seams_146).expect("wrapped board has legal separation");
    assert!(sep_plan.separated_1in && sep_plan.dist_in > 1.5, "plan dist={:.3}\"", sep_plan.dist_in);

    // Format the minimum legal separating spots as a human post_melee answer.
    let ans: String = sep_plan.end.iter().enumerate()
        .map(|(i, p)| format!("{i}:{},{},{}", p[0], p[1], p[2]))
        .collect::<Vec<_>>()
        .join(";");
    assert!(apply_post_melee(&base, &board, (0, 1), "Alpha", (1.0, true, "pull-back", 0.0), &ans, seams_old).is_err(),
        "below 146 keeps the hard 1\" allowance refusal");
    let (cand, moved) = apply_post_melee(&base, &board, (0, 1), "Alpha", (1.0, true, "pull-back", 0.0), &ans, seams_146)
        .expect("epoch 146 accepts the minimum separating drag past 1\"");
    assert!(moved);
    assert!(min_gap_in(&cand, 0, 1) >= 1.0 - 0.01);

    // Dragging an extra 1.5" past the minimum separating distance is still refused.
    let excess_ans: String = sep_plan.end.iter().enumerate()
        .map(|(i, p)| format!("{i}:{},{},{}", p[0], p[1], p[2] as f64 + 1.5 * IN2M))
        .collect::<Vec<_>>()
        .join(";");
    assert!(apply_post_melee(&base, &board, (0, 1), "Alpha", (1.0, true, "pull-back", 0.0), &excess_ans, seams_146).is_err(),
        "excess travel beyond minimum separating distance must be refused");
}

#[test]
fn joined_hero_moves_with_host_and_reaches_one_inch_separation() {
    let mut st = four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.alive = vec![1, 1, 1, 0];
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],           // charger host (r=1")
        vec![[0.0, 0.0, 2.2 * IN2M]],    // joined hero behind host (r=1", coherent 0.2" link)
        vec![[0.0, 0.0, -2.0 * IN2M]],   // defender in contact with host
        vec![],
    ];
    st.wounds = vec![vec![1], vec![1], vec![1], vec![]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M], vec![IN2M], vec![]]);
    let board = flat_board([4.0, 4.0], vec![]);
    let statics = vec![UnitStatic::default(); 4];
    let mut tray = Tray::supplied(vec![]);
    let mut shot = ShootResult::default();
    let seams = Seams { movement: true, hero_attach: true, rules_epoch: EPOCH_146_POST_MELEE_SEPARATION, ..Seams::default() };
    consolidate_after_melee(&mut st, &statics, Cover::Board(&board), seams, 0, 2, Some((&mut tray, &mut shot)));
    assert!(min_gap_in(&st, 0, 2) >= 1.0 - 1e-4, "host separates >= 1\"");
    assert!(min_gap_in(&st, 1, 2) >= 3.0 - 1e-4, "joined hero moves back with host");
    assert!(crate::mv::legal::rest_illegal(&st, &board, &[0, 1], EPOCH_146_POST_MELEE_SEPARATION).is_empty());
}

#[test]
fn wrapped_pullback_rolls_dangerous_terrain_when_crossing_dangerous_cells() {
    let (mut st, statics, _) = contact_board_5v10();
    let flat = flat_board([4.0, 4.0], vec![]);
    (crate::mv::step::MoveRules { rules_epoch: EPOCH_146_POST_MELEE_SEPARATION - 1 })
        .pile_in_state(&mut st, &flat, 0, 1, true);
    // Mark all cells on the +Z side behind the charger as DANGEROUS (4ft x 4ft diagonal grid has half_grid=12 -> origin=(12,12)).
    let mut cells = Vec::new();
    for gx in 9..=15 {
        for gz in 12..=15 {
            cells.push([gx as f64, gz as f64, crate::terrain::DANGEROUS as f64]);
        }
    }
    let dang_board = Terrain::build(&PlainTerrain {
        cells,
        cell_params: CellParams {
            table_size_feet: [4.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let mut tray = Tray::supplied(vec![vec![1, 6, 6, 6, 6]]);
    let mut shot = ShootResult::default();
    let seams = Seams { movement: true, rules_epoch: EPOCH_146_POST_MELEE_SEPARATION, ..Seams::default() };
    consolidate_after_melee(&mut st, &statics, Cover::Board(&dang_board), seams, 0, 1, Some((&mut tray, &mut shot)));
    assert!(min_gap_in(&st, 0, 1) >= 1.0 - 1e-4, "separated >= 1\" even across dangerous terrain");
    assert_eq!(shot.rolls.len(), 1, "dangerous terrain test must roll once for the wrapped pullback");
    assert_eq!(shot.rolls[0].count, 5, "all 5 pulling-back models roll dangerous terrain");
    assert_eq!(st.alive[0], 4, "the single rolled 1 must inflict 1 wound and remove 1 model");
}

#[test]
fn boxed_zero_move_consolidation_pins_epoch_145_stamp_and_146_no_stamp() {
    let (mut base, statics) = vr_charge_line(0.0);
    base.player = vec![1, 2];
    base.round = 1;
    base.moved_round = vec![-1, -1];
    base.act_moved_round = vec![-1, -1];
    base.positions[0] = vec![[0.0, 0.0, 0.0]];
    base.positions[1] = vec![[0.0, 0.0, -2.0 * IN2M]];
    base.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    let board = flat_board(
        [4.0, 4.0],
        vec![
            [[-5.0 * IN2M, 1.02 * IN2M], [5.0 * IN2M, 1.02 * IN2M]],
            [[-1.02 * IN2M, -5.0 * IN2M], [-1.02 * IN2M, 5.0 * IN2M]],
            [[1.02 * IN2M, -5.0 * IN2M], [1.02 * IN2M, 5.0 * IN2M]],
        ],
    );

    // Below 146 (epoch 145): legacy plain_move returns Some(zero-move Landing) and stamps moved_round.
    let mut old = base.clone();
    run_consolidate(&mut old, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION - 1);
    assert_eq!(old.positions[0][0], base.positions[0][0]);
    assert_eq!(old.moved_round[0], 1, "epoch 145 must preserve legacy zero-move moved_round stamp");
    assert_eq!(old.act_moved_round[0], 1, "epoch 145 must preserve legacy zero-move act_moved_round stamp");

    // Epoch 146: boxed-in zero-move pullback leaves moved_round unstamped.
    let mut new = base.clone();
    run_consolidate(&mut new, &statics, &board, EPOCH_146_POST_MELEE_SEPARATION);
    assert_eq!(new.positions[0][0], base.positions[0][0]);
    assert_eq!(new.moved_round[0], -1, "epoch 146 unmoved pullback must not stamp moved_round");
    assert_eq!(new.act_moved_round[0], -1, "epoch 146 unmoved pullback must not stamp act_moved_round");
}

#[test]
fn human_zero_move_pullback_log_wording_gated_at_epoch_145_vs_146() {
    let (mut base, statics) = vr_charge_line(0.0);
    base.player = vec![1, 2];
    // Charger's surviving rear model is already > 1" from the living defender, so a human zero-move
    // post_melee answer ("") is accepted under both epoch 145 and epoch 146.
    base.positions[0] = vec![[0.0, 0.0, 1.2 * IN2M]];
    base.positions[1] = vec![[0.0, 0.0, -2.0 * IN2M]];
    base.radii = Rc::new(vec![vec![IN2M], vec![IN2M]]);
    let board = flat_board([4.0, 4.0], vec![]);
    let pm_id = format!("post_melee:{}", base.roster.keys[0]);

    let run_human = |epoch: u32| -> Vec<String> {
        let mut st = base.clone();
        let mut tray = Tray::supplied(vec![]);
        tray.offer_free(pm_id.clone(), Some(String::new()));
        let mut shot = ShootResult::default();
        let seams = Seams { movement: true, rules_epoch: epoch, ..Seams::default() };
        consolidate_after_melee(&mut st, &statics, Cover::Board(&board), seams, 0, 1, Some((&mut tray, &mut shot)));
        tray.all_lines().into_iter().map(|l| l.text).collect()
    };

    let said_145 = run_human(EPOCH_146_POST_MELEE_SEPARATION - 1);
    assert!(
        said_145.iter().any(|l| l.contains("holds its ground (enemy destroyed")),
        "epoch 145 must keep legacy human zero-move log wording: {said_145:?}"
    );
    let said_146 = run_human(EPOCH_146_POST_MELEE_SEPARATION);
    assert!(
        said_146.iter().any(|l| l.contains("stays put (no legal spot to move back 1\"")),
        "epoch 146 must emit the pullback stays-put wording: {said_146:?}"
    );
}

/// AoF: Regiments (Advanced Rules v3.6.1 p.11, RG-26): `contact_board_5v10` as a five-file block facing the enemy (-Z),
/// and one enemy model touching its front-right corner, so the old pull-back tilts along the contact normal.
fn corner_contact_block(enemy: [f64; 3], walls: Vec<[[f64; 2]; 2]>) -> (State, Vec<UnitStatic>, Terrain) {
    let (mut st, statics, _) = contact_board_5v10();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    st.positions[0] = [-0.05, -0.025, 0.0, 0.025, 0.05].map(|x| [x, 0.0, 0.0031]).to_vec();
    st.positions[1] = vec![enemy];
    st.alive = vec![5, 1];
    st.wounds = vec![vec![1; 5], vec![1]];
    st.radii = Rc::new(vec![vec![0.0125; 5], vec![0.016]]);
    let anchor = [0.0, 0.0, 0.0031 - 0.0125];
    st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: std::f64::consts::PI, anchor, frontage: 5, start_models: 5 }), None];
    (st, statics, flat_board([4.0, 4.0], walls))
}

const CORNER: [f64; 3] = [0.0735, 0.0, -0.0204];

/// Each model's move in inches, `(dx, dz)`.
fn moves_in(before: &[[f64; 3]], after: &[[f64; 3]]) -> Vec<(f64, f64)> {
    before.iter().zip(after).map(|(a, b)| ((b[0] - a[0]) / IN2M, (b[2] - a[2]) / IN2M)).collect()
}

/// One rigid translation: every model and the block's anchor moved alike, the facing kept.
#[track_caller]
fn moved_as_a_block(before: &State, after: &State) -> (f64, f64) {
    let moves = moves_in(&before.positions[0], &after.positions[0]);
    let (dx, dz) = moves[0];
    assert!(moves.iter().all(|m| (m.0 - dx).abs() < 1e-3 && (m.1 - dz).abs() < 1e-3), "rigid: {moves:?}");
    let [a, b] = [before, after].map(|s| s.regiment[0].expect("a block has a pose"));
    assert_eq!(a.facing_rad, b.facing_rad);
    assert!(((b.anchor[0] - a.anchor[0]) / IN2M - dx).abs() < 1e-3 && ((b.anchor[2] - a.anchor[2]) / IN2M - dz).abs() < 1e-3, "anchor {a:?} -> {b:?}");
    (dx, dz)
}

/// The block's edge-to-edge gap to the enemy model, from its real square bases.
fn block_gap_in(st: &State) -> f64 {
    let rects: Vec<crate::terrain::Obb> = st.positions[0].iter()
        .map(|p| crate::terrain::Obb { c: [p[0], p[2]], he: [0.0125, 0.0125], yaw: st.regiment[0].unwrap().facing_rad, kind: crate::terrain::NONE, slabs: Vec::new() })
        .collect();
    crate::regiment::rects_gap_m(&rects, st, 1) / IN2M
}

#[test]
fn a_separating_block_moves_straight_back_and_keeps_its_facing_from_the_epoch() {
    const NEW: u32 = crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION;
    let (base, statics, board) = corner_contact_block(CORNER, vec![]);
    let mut old = base.clone();
    run_consolidate(&mut old, &statics, &board, NEW - 1);
    let tilt = moves_in(&base.positions[0], &old.positions[0])[0].0;
    assert!(tilt.abs() > 0.2, "below the epoch the pull-back keeps its tilt, got {tilt:.3}\"");
    assert_eq!(old.regiment[0], base.regiment[0], "below the epoch the pose stays where it was");

    let mut new = base.clone();
    let (said, _) = run_consolidate(&mut new, &statics, &board, NEW);
    let (dx, dz) = moved_as_a_block(&base, &new);
    assert!(dx.abs() < 1e-3 && dz > 0.0, "straight back is +Z, got ({dx:.3}, {dz:.3})");
    let gap = block_gap_in(&new);
    assert!((1.0 - 1e-4..1.01).contains(&gap), "the block stops 1\" from the enemy, got {gap:.4}\"");
    assert!(said.iter().any(|l| l.contains("moves back")), "log: {said:?}");
}

/// A wall behind the leftmost file blocks the straight path: the closest legal translation (away from the enemy, under the
/// wall) is taken, facing kept.
#[test]
fn a_blocked_separating_block_takes_the_closest_legal_pose_without_turning() {
    const NEW: u32 = crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION;
    let wall = vec![[[-0.1, 0.03], [-0.055, 0.03]]];
    let (base, statics, board) = corner_contact_block(CORNER, wall);
    let mut new = base.clone();
    run_consolidate(&mut new, &statics, &board, NEW);
    let (dx, dz) = moved_as_a_block(&base, &new);
    assert!(dx < -0.05 && dz > 0.0, "it slides aside, away from the enemy, got ({dx:.3}, {dz:.3})");
    assert!(dx.hypot(dz) < 1.1, "the closest legal translation, moved {:.3}\"", dx.hypot(dz));
    assert!(block_gap_in(&new) >= 1.0 - 1e-4, "still 1\" clear, got {:.3}\"", block_gap_in(&new));
}

/// A block of five on `four_unit_line`, facing `yaw` from `centre`, against one enemy model; unit 1 is a friend.
fn block_of_five(centre: [f64; 2], yaw: f64, friend: [f64; 3]) -> State {
    let mut st = four_unit_line();
    let mut list = st.profiles.list.clone();
    (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    let (s, c) = yaw.sin_cos();
    let at = |ahead: f64, left: f64| [centre[0] + s * ahead + c * left, 0.0, centre[1] + c * ahead - s * left];
    st.player = vec![1, 1, 2, 2];
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.alive = vec![5, 1, 1, 0];
    st.positions = vec![[-0.05, -0.025, 0.0, 0.025, 0.05].map(|x| at(0.0, x)).to_vec(), vec![friend], vec![at(0.0125 + 0.012, 0.0)], vec![]];
    st.wounds = vec![vec![1; 5], vec![1], vec![1], vec![]];
    st.radii = Rc::new(vec![vec![0.0125; 5], vec![0.014], vec![0.012], vec![]]);
    st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: yaw, anchor: at(0.0125, 0.0), frontage: 5, start_models: 5 }), None, None, None];
    st
}

fn separate(st: &mut State, board: &Terrain) {
    let statics = vec![UnitStatic::default(); 4];
    let mut tray = Tray::supplied(vec![]);
    let mut shot = ShootResult::default();
    let seams = Seams { movement: true, rules_epoch: crate::acts::PENDING_EPOCH_AOFR_RIGID_SEPARATION, ..Seams::default() };
    consolidate_after_melee(st, &statics, Cover::Board(board), seams, 0, 2, Some((&mut tray, &mut shot)));
}

/// A square base's corner reaches further than its disc: a friend beside the straight path is not stepped onto.
#[test]
fn a_separating_block_keeps_its_square_corners_off_other_units() {
    let mut st = block_of_five([0.0, 0.0], std::f64::consts::PI, [-0.071, 0.0, 0.047]);
    let before = st.clone();
    separate(&mut st, &flat_board([4.0, 4.0], vec![]));
    let (dx, _) = moved_as_a_block(&before, &st);
    assert!(dx.abs() > 0.05, "straight back would end on the friend, got dx {dx:.3}\"");
    let rects = crate::regiment_move::standing_rects(&st, 0);
    assert!(!crate::regiment::rects_hit(&rects, &st, 1, 0.0005), "a corner stands on the friend");
}

/// A turned block's corners reach the table edge before its models' discs do: no part of it leaves the table.
#[test]
fn a_separating_block_leaves_no_corner_off_the_table() {
    let yaw = 1.25 * std::f64::consts::PI;
    let mut st = block_of_five([0.5417, 0.0], yaw, [-0.5, 0.0, -0.5]);
    separate(&mut st, &flat_board([4.0, 4.0], vec![]));
    let reach = crate::regiment_move::standing_rects(&st, 0).iter()
        .flat_map(|r| crate::terrain::obb_edges_m(r.c, r.he, r.yaw)).map(|(p, _)| p[0]).fold(0.0_f64, f64::max);
    assert!(reach <= 2.0 * 12.0 * IN2M + 1e-6, "a corner stands off the table at x {reach:.4}");
}

/// Straight back is blocked and both sides reach 1": the shortest translation wins, not the first angle tried. A single-file
/// block, its front enemy off to the left, a short wall behind: sliding right needs 1.0", sliding left 1.95".
#[test]
fn a_blocked_separating_block_takes_the_shorter_side() {
    let mut st = block_of_five([0.0, 0.0], std::f64::consts::PI, [-0.5, 0.0, -0.5]);
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    (st.alive[0], st.wounds[0]) = (1, vec![1]);
    Rc::make_mut(&mut st.radii)[0] = vec![0.0125];
    st.positions[2] = vec![[-0.02, 0.0, -0.0245]];
    let pose = st.regiment[0].as_mut().expect("a block has a pose");
    (pose.frontage, pose.start_models) = (1, 1);
    let before = st.clone();
    separate(&mut st, &flat_board([4.0, 4.0], vec![[[-0.001, 0.017], [0.001, 0.017]]]));
    let (dx, dz) = moved_as_a_block(&before, &st);
    assert!(dx > 0.1, "it slides away from the enemy's side, got ({dx:.3}, {dz:.3})");
    assert!(dx.hypot(dz) < 1.2, "the shortest legal translation, moved {:.3}\"", dx.hypot(dz));
    let gap = crate::regiment::rects_gap_m(&crate::regiment_move::standing_rects(&st, 0), &st, 2) / IN2M;
    assert!(gap >= 1.0 - 1e-4, "1\" clear, got {gap:.3}\"");
}
