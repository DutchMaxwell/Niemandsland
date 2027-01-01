//! Round-three piece A truth test: for every reported drag shape (the five of the first report and the five of the
//! second), at epochs 247 and 248, `drag_price` agrees with `check_move`: the drop at `keep` is accepted (or, where the
//! earlier legs alone are already over the band, refused with the same reason) and 0.1" further is refused with the
//! same reason class.
use super::joined_allowance::{joined, seams};
use super::*;
use crate::activation::drag_price::{drag_price, DragAnswer, DragAsk};
use crate::activation::{
    check_move, check_move_within, with_heroes, Check, Drop, Walk,
};
use crate::mv::step::{movers_of, Mover};
use crate::sim::ADVANCE;
use crate::sim::RUSH;
use crate::terrain::{CellParams, Obb, PlainTerrain, Slab, Terrain, FOREST, RUINS};

const E247: u32 = 247;
const E248: u32 = 248;
const EPS: f64 = 1e-6;

fn params() -> CellParams {
    CellParams {
        table_size_feet: [6.0, 4.0],
        grid_rotation_degrees: 0.0,
        grid_size_inches: 3.0,
        inches_to_meters: IN2M,
    }
}

fn forest_obb(x0: f64, x1: f64) -> Obb {
    Obb {
        c: [(x0 + x1) * 0.5 * IN2M, 0.0],
        he: [(x1 - x0) * 0.5 * IN2M, 20.0 * IN2M],
        yaw: 0.0,
        kind: FOREST,
        slabs: vec![],
    }
}

/// A raised floor slab (world XZ metres): x in [x0, x1] in, z in [zc - zhe, zc + zhe] in, top `height_in` inches up.
fn slab_lane(x0: f64, x1: f64, zc: f64, zhe: f64, height_in: f64) -> Obb {
    let slab = Slab {
        c: [(x0 + x1) * 0.5 * IN2M, zc * IN2M],
        he: [(x1 - x0) * 0.5 * IN2M, zhe * IN2M],
        yaw: 0.0,
        y0: 0.0,
        y1: height_in * IN2M,
    };
    Obb {
        c: slab.c,
        he: slab.he,
        yaw: 0.0,
        kind: RUINS,
        slabs: vec![slab],
    }
}

fn board(sandbox: Vec<Obb>) -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: params(),
        sandbox,
        ..Default::default()
    })
}

/// Two lanes on a 4x4 tier grid (3" cells, board-centred): the lane at z = -1.5" has a cliff at x = 0",
/// the lane at z = +1.5" has a cliff at x = 3".
fn two_lane_cliffs() -> Terrain {
    let levels = vec![
        0.0, 0.0, 0.0, 0.0,
        0.0, 0.0, 2.0, 2.0,
        0.0, 0.0, 0.0, 2.0,
        0.0, 0.0, 0.0, 0.0,
    ];
    crate::terrain::tier_board_for_test(4, 4, levels, Vec::new())
}

/// An eastward stroke starting at `from` inches and long `length` inches, at lane z inches (world XZ metres).
fn east(from: f64, length: f64, z: f64) -> Vec<[f64; 2]> {
    vec![[from * IN2M, z * IN2M], [(from + length) * IN2M, z * IN2M]]
}

/// `anchor`, `offsets` and `path` anchor given in inches; the path stays in world metres.
fn ask(mode: i64, anchor: [f64; 2], offsets: &[[f64; 2]], path: Vec<[f64; 2]>) -> DragAsk {
    DragAsk {
        mode,
        anchor: [anchor[0] * IN2M, anchor[1] * IN2M],
        offsets: offsets.iter().map(|o| [o[0] * IN2M, o[1] * IN2M]).collect(),
        models: Vec::new(),
        path,
        bounding_in: Default::default(),
        exited: false,
        half: None,
    }
}

fn one_model(mut a: DragAsk, chain: usize) -> DragAsk {
    let offset = a.offsets[chain];
    a.models = vec![chain];
    a.offsets = vec![offset];
    a
}

fn why_of(reason: &str) -> &'static str {
    if reason.contains("cliff: no ladder here") {
        "climb"
    } else if reason.contains("Difficult terrain") {
        "difficult"
    } else if reason.contains("allowance is") {
        "over budget"
    } else {
        "other"
    }
}

fn joined_points(legs: &[Vec<[f64; 2]>]) -> Vec<[f64; 2]> {
    let tol = 0.01 * IN2M;
    let mut out: Vec<[f64; 2]> = Vec::new();
    for leg in legs {
        for &p in leg {
            if out
                .last()
                .is_none_or(|q| (q[0] - p[0]).hypot(q[1] - p[1]) > tol)
            {
                out.push(p);
            }
        }
    }
    out
}

fn prefix(path: &[[f64; 2]], max_m: f64) -> Vec<[f64; 2]> {
    if path.len() < 2 || max_m <= 0.0 {
        return Vec::new();
    }
    let mut out = vec![path[0]];
    let mut left = max_m;
    for w in path.windows(2) {
        let d = (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]);
        if d <= 1e-12 {
            continue;
        }
        if left >= d - 1e-12 {
            out.push(w[1]);
            left -= d;
        } else {
            let t = (left / d).clamp(0.0, 1.0);
            out.push([
                w[0][0] + (w[1][0] - w[0][0]) * t,
                w[0][1] + (w[1][1] - w[0][1]) * t,
            ]);
            break;
        }
    }
    out
}

fn chain_of(st: &State, si: usize) -> Vec<(usize, usize)> {
    let mut out: Vec<(usize, usize)> = (0..st.positions[si].len()).map(|m| (si, m)).collect();
    for &h in &st.attached[si] {
        out.extend((0..st.positions[h].len()).map(|m| (h, m)));
    }
    out
}

fn make_drop(
    st: &State,
    si: usize,
    ask: &DragAsk,
    prior: &[Vec<Vec<[f64; 2]>>],
    keep_m: f64,
) -> Drop {
    let chain = chain_of(st, si);
    let stroke = prefix(&ask.path, keep_m);
    let (mut placed, mut trails) = (Vec::new(), Vec::new());
    for (i, &(u, m)) in chain.iter().enumerate() {
        let p = st.positions[u][m];
        let start = [p[0], p[2]];
        let off = if ask.models.is_empty() {
            ask.offsets.get(i).copied()
        } else {
            ask.models
                .iter()
                .position(|&x| x == i)
                .map(|k| ask.offsets[k])
        };
        let pr = joined_points(prior.get(i).map(Vec::as_slice).unwrap_or(&[]));
        let pickup = match (off, pr.last()) {
            (Some(o), _) => [ask.anchor[0] + o[0], ask.anchor[1] + o[1]],
            (None, Some(last)) => *last,
            (None, None) => start,
        };
        let moved: Vec<[f64; 2]> = off
            .map(|o| stroke.iter().map(|q| [q[0] + o[0], q[1] + o[1]]).collect())
            .unwrap_or_default();
        let mut trail = pr;
        if !moved.is_empty() {
            if trail.is_empty() {
                trail.push(start);
            }
            trail.extend(moved.iter().skip(1).copied());
        }
        let end = moved.last().copied().unwrap_or(pickup);
        placed.push([end[0], p[1], end[1]]);
        trails.push(trail);
    }
    Drop {
        mode: ask.mode,
        placed,
        trails,
        bounding_in: ask.bounding_in.clone(),
        exited: ask.exited,
        ..Default::default()
    }
}

// The truth test takes the whole case at once: label, board, rules, ask, prior and path length.
#[allow(clippy::too_many_arguments)]
fn verify(
    label: &str,
    st: &State,
    statics: &[UnitStatic],
    si: usize,
    check_si: usize,
    terrain: &Terrain,
    epoch: u32,
    ask: &DragAsk,
    prior: &[Vec<Vec<[f64; 2]>>],
    full_m: f64,
) -> DragAnswer {
    let ans = drag_price(statics, st, si, terrain, seams(epoch), ask, prior);
    let at = |keep: f64| {
        check_move(
            statics,
            st,
            check_si,
            seams(epoch),
            terrain,
            &make_drop(st, check_si, ask, prior, keep),
            true,
        )
    };
    let cut = ans.keep_m < full_m - EPS;
    match at(ans.keep_m) {
        Check::Ok { .. } if cut => {}
        Check::Ok { .. } => {
            assert_eq!(
                ans.why, "",
                "{label} at epoch {epoch}: the whole stroke is accepted"
            );
            assert_eq!(
                ans.reason, "",
                "{label} at epoch {epoch}: an accepted drop has no refusal"
            );
        }
        Check::Refused { reason } if ans.keep_m <= EPS => {
            assert_eq!(
                ans.why,
                why_of(&reason),
                "{label} at epoch {epoch}: keep 0 stands refused for another reason: {reason}"
            );
            assert_eq!(
                ans.reason, reason,
                "{label} at epoch {epoch}: keep 0 returns the refusal sentence"
            );
        }
        other => panic!(
            "{label} at epoch {epoch}: drag price {} is refused by check_move: {other:?}",
            ans.keep_m / IN2M
        ),
    }
    if cut {
        match at(ans.keep_m + 0.1 * IN2M) {
            Check::Refused { reason } => {
                assert_eq!(
                    ans.why,
                    why_of(&reason),
                    "{label} at epoch {epoch}: why for {reason}"
                );
                if ans.keep_m > EPS {
                    assert_eq!(
                        ans.reason, reason,
                        "{label} at epoch {epoch}: reason at 0.1\" further"
                    );
                } else {
                    assert!(!ans.reason.is_empty(), "{label} at epoch {epoch}: refusal sentence");
                    assert_eq!(
                        why_of(&ans.reason),
                        why_of(&reason),
                        "{label} at epoch {epoch}: same refusal kind 0.1\" further"
                    );
                }
            }
            other => panic!(
                "{label} at epoch {epoch}: 0.1\" beyond the price {} is accepted: {other:?}",
                ans.keep_m / IN2M
            ),
        }
    }
    ans
}

fn all_offsets(st: &State, anchor: [f64; 2]) -> Vec<[f64; 2]> {
    chain_of(st, 0)
        .into_iter()
        .map(|(u, m)| {
            let p = st.positions[u][m];
            [p[0] / IN2M - anchor[0], p[2] / IN2M - anchor[1]]
        })
        .collect()
}

fn prior_east(st: &State, chain: usize, distance_in: f64) -> Vec<Vec<Vec<[f64; 2]>>> {
    let (u, m) = chain_of(st, 0)[chain];
    let p = st.positions[u][m];
    (0..chain_of(st, 0).len())
        .map(|i| {
            if i != chain {
                return Vec::new();
            }
            vec![vec![[p[0], p[2]], [p[0] + distance_in * IN2M, p[2]]]]
        })
        .collect()
}

fn prior_all_east(st: &State, distance_in: f64) -> Vec<Vec<Vec<[f64; 2]>>> {
    chain_of(st, 0)
        .iter()
        .map(|&(u, m)| {
            let p = st.positions[u][m];
            vec![vec![[p[0], p[2]], [p[0] + distance_in * IN2M, p[2]]]]
        })
        .collect()
}

fn near(a: f64, b: f64, label: &str) {
    assert!((a - b).abs() < 0.08, "{label}: {a:.4} vs {b:.4}");
}

/// legal Advance cut short. Slow squad (4") and Fast Hero (8") over a 2" step 3" ahead on the Hero's lane:
/// at 248 both fit 4" (squad 4/4, Hero 4 flat + 2 climb = 6/8), so neither is priced against the other's stub.
#[test]
fn shape_01_legal_advance_is_not_shortened_by_the_other_members_allowance() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &["Slow"], &["Fast"], epoch);
        let terrain = board(vec![slab_lane(3.0, 8.0, 2.1, 0.9, 2.0)]);
        let a = ask(
            ADVANCE,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 4.0, 0.0),
        );
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "shape 1",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            4.0 * IN2M,
        );
        if epoch == E248 {
            near(ans.keep_m / IN2M, 4.0, "shape 1 epoch 248 keep");
            assert_eq!(ans.why, "", "shape 1 epoch 248 accepts the whole 4\"");
            near(ans.band_in, 4.0, "shape 1 epoch 248: the Slow squad's band");
        } else {
            near(ans.keep_m / IN2M, 3.0, "shape 1 epoch 247: Slow holds for the Hero");
            assert_eq!(ans.why, "over budget", "shape 1 epoch 247");
        }
    }
}

/// free play adds one model's earlier walk to another's climb. Flying squad spent 2" first; the walking Hero
/// is fresh on the 2" step. Both move another 3": each has spent 5 of 6.
#[test]
fn shape_02_free_play_pairs_each_earlier_walk_with_its_own_new_stroke() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &["Flying"], &[], epoch);
        let terrain = board(vec![slab_lane(1.0, 20.0, 0.0, 20.0, 2.0)]);
        let prior = prior_all_east(&st, 2.0);
        let a = ask(
            ADVANCE,
            [2.0, 0.0],
            &[[0.0, 0.0], [0.0, -2.1], [-2.0, 2.1]],
            east(2.0, 3.0, 0.0),
        );
        let ans = verify(
            "shape 2",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            3.0 * IN2M,
        );
        near(ans.keep_m / IN2M, 3.0, &format!("shape 2 epoch {epoch}"));
        assert_eq!(ans.why, "", "shape 2 epoch {epoch}");
        near(ans.used_in, 5.0, &format!("shape 2 used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("shape 2 band epoch {epoch}"));
        assert!(!ans.dry, "shape 2 epoch {epoch}: one inch left");
    }
}

/// below 248 the living squad's Flying holds for the walking Hero too (5" costs 5", allowed); from 248 the Hero
/// pays his own 2" climb and is cut at 4" flat (6" priced).
#[test]
fn shape_03_epoch_247_uses_the_squads_flying_for_the_hero_climb() {
    let mut keeps = Vec::new();
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &["Flying"], &[], epoch);
        let terrain = board(vec![slab_lane(3.0, 20.0, 0.0, 20.0, 2.0)]);
        let a = ask(
            ADVANCE,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 5.0, 0.0),
        );
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "shape 3",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            5.0 * IN2M,
        );
        keeps.push((ans.keep_m / IN2M, ans.why, ans.used_in, ans.band_in));
    }
    near(keeps[0].0, 5.0, "shape 3 epoch 247 keep");
    assert_eq!(keeps[0].1, "", "shape 3 epoch 247: the climb is waived");
    near(keeps[0].2, 5.0, "shape 3 epoch 247 used");
    near(keeps[0].3, 6.0, "shape 3 epoch 247 band");
    near(keeps[1].0, 4.0, "shape 3 epoch 248 keep");
    assert_eq!(keeps[1].1, "over budget", "shape 3 epoch 248: the Hero's climb");
    near(keeps[1].2, 6.0, "shape 3 epoch 248 used");
    near(keeps[1].3, 6.0, "shape 3 epoch 248 band");
}

/// the non-anchor Hero carries one extra leg (his settled separation) beyond the common stroke. The price and
/// the reported model come from each member's own path, not from the anchor's endpoint alone.
#[test]
fn shape_04_the_settled_extra_leg_of_the_non_anchor_model_is_priced() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let prior = prior_east(&st, 2, 1.0);
        let a = ask(
            ADVANCE,
            [0.0, 0.0],
            &[[0.0, 0.0], [0.0, -2.1], [1.0, 2.1]],
            east(0.0, 5.5, 0.0),
        );
        let ans = verify(
            "shape 4",
            &st,
            &statics,
            0,
            0,
            &Terrain::default(),
            epoch,
            &a,
            &prior,
            5.5 * IN2M,
        );
        near(ans.keep_m / IN2M, 5.0, &format!("shape 4 epoch {epoch} keep"));
        assert_eq!(ans.why, "over budget", "shape 4 epoch {epoch}");
        near(ans.used_in, 6.0, &format!("shape 4 used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("shape 4 band epoch {epoch}"));
        assert_eq!(ans.member, 1, "shape 4 epoch {epoch}: the Hero holds the line");
    }
}

/// selection order changes the blamed obstacle. One member meets a cliff 2.1" ahead, the other an obstacle
/// 5.1" ahead; the nearer cliff stops the group and supplies the reason whichever member is listed first.
#[test]
fn shape_05_blamed_obstacle_does_not_depend_on_member_order() {
    for epoch in [E247, E248] {
        let (mut st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        st.positions[0][0] = [-2.1 * IN2M, 0.0, -1.5 * IN2M];
        st.positions[0][1] = [-2.1 * IN2M, 0.0, 1.5 * IN2M];
        let terrain = two_lane_cliffs();
        let prior = vec![Vec::new(); 3];
        let mut first = ask(
            ADVANCE,
            [-2.1, -1.5],
            &[[0.0, 0.0], [0.0, 3.0]],
            east(-2.1, 6.0, -1.5),
        );
        first.models = vec![0, 1];
        let mut second = ask(
            ADVANCE,
            [-2.1, -1.5],
            &[[0.0, 3.0], [0.0, 0.0]],
            east(-2.1, 6.0, -1.5),
        );
        second.models = vec![1, 0];
        let a = verify(
            "shape 5 squad first",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &first,
            &prior,
            6.0 * IN2M,
        );
        let b = verify(
            "shape 5 hero model first",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &second,
            &prior,
            6.0 * IN2M,
        );
        near(a.keep_m / IN2M, 2.1, &format!("shape 5 epoch {epoch} keep"));
        assert_eq!(a.why, "climb", "shape 5 epoch {epoch}: the nearer cliff");
        assert!((a.keep_m - b.keep_m).abs() < EPS, "shape 5 epoch {epoch}: order changed the cut");
        assert_eq!(a.why, b.why, "shape 5 epoch {epoch}: order changed the reason");
    }
}

/// an exhausted allowance does not reopen a fresh radius: 7" already spent on a 6" Advance leaves keep = 0.
#[test]
fn shape_06_exhausted_prior_keeps_zero_and_reopens_nothing() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let prior = prior_all_east(&st, 7.0);
        let a = ask(
            ADVANCE,
            [7.0, 0.0],
            &[[0.0, 0.0], [0.0, -2.1], [0.0, 2.1]],
            east(7.0, 1.0, 0.0),
        );
        let ans = verify(
            "shape 6",
            &st,
            &statics,
            0,
            0,
            &Terrain::default(),
            epoch,
            &a,
            &prior,
            1.0 * IN2M,
        );
        near(ans.keep_m / IN2M, 0.0, &format!("shape 6 epoch {epoch} keep"));
        assert_eq!(ans.why, "over budget", "shape 6 epoch {epoch}");
        near(ans.used_in, 7.0, &format!("shape 6 used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("shape 6 band epoch {epoch}"));
        assert!(ans.dry, "shape 6 epoch {epoch}: exhausted");
    }
}

/// a lone Hero uses his own Flying at 248 even though the fallen squad was walking; he crosses the 2" step
/// uncharged and reaches 5".
#[test]
fn shape_07_lone_hero_is_priced_on_his_own_chain_and_rules() {
    for epoch in [E247, E248] {
        let (mut st, statics) = joined("aof", "human_empire", &[], &["Flying"], epoch);
        st.alive[0] = 0;
        st.wounds[0].clear();
        st.positions[0].clear();
        Rc::make_mut(&mut st.radii)[0].clear();
        let terrain = board(vec![slab_lane(3.0, 20.0, 2.1, 0.9, 2.0)]);
        let a = ask(ADVANCE, [0.0, 2.1], &[[0.0, 0.0]], east(0.0, 5.0, 2.1));
        let prior = vec![Vec::new()];
        let ans = verify(
            "shape 7",
            &st,
            &statics,
            0,
            1,
            &terrain,
            epoch,
            &a,
            &prior,
            5.0 * IN2M,
        );
        assert_eq!(ans.member, 1, "shape 7 epoch {epoch}: the living Hero answers");
        near(ans.keep_m / IN2M, 5.0, &format!("shape 7 epoch {epoch} keep"));
        assert_eq!(ans.why, "", "shape 7 epoch {epoch}: Flying waives the climb");
        near(ans.used_in, 5.0, &format!("shape 7 used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("shape 7 band epoch {epoch}"));
    }
}

/// the earlier 3.5" trail across a 2" step is priced by the squad's Flying at 247 (3.5", ring shows 5.5") and
/// by the Hero's own walking rules at 248 (5.5", ring shows 5.5"); the next pickup keeps 2.5" or 0.5" respectively.
#[test]
fn shape_08_earlier_trail_is_priced_by_the_epochs_rules() {
    let mut keeps = Vec::new();
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &["Flying"], &[], epoch);
        let terrain = board(vec![slab_lane(3.0, 20.0, 0.0, 20.0, 2.0)]);
        let prior = prior_east(&st, 2, 3.5);
        let a = one_model(
            ask(ADVANCE, [3.5, 2.1], &[[0.0, 0.0], [0.0, -2.1], [0.0, 0.0]], east(3.5, 5.0, 2.1)),
            2,
        );
        let ans = verify(
            "shape 8",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            5.0 * IN2M,
        );
        if epoch == E247 {
            near(ans.prior_in, 3.5, "shape 8 epoch 247 prior");
            near(ans.prior_climb_in, 0.0, "shape 8 epoch 247 prior climb");
        } else {
            near(ans.prior_in, 5.5, "shape 8 epoch 248 prior");
            near(ans.prior_climb_in, 2.0, "shape 8 epoch 248 prior climb");
        }
        keeps.push((ans.keep_m / IN2M, ans.why, ans.used_in, ans.band_in));
    }
    near(keeps[0].0, 2.5, "shape 8 epoch 247 keep");
    assert_eq!(keeps[0].1, "over budget", "shape 8 epoch 247");
    near(keeps[0].2, 6.0, "shape 8 epoch 247 used");
    near(keeps[0].3, 6.0, "shape 8 epoch 247 band");
    near(keeps[1].0, 0.5, "shape 8 epoch 248 keep");
    assert_eq!(keeps[1].1, "over budget", "shape 8 epoch 248");
    near(keeps[1].2, 6.0, "shape 8 epoch 248 used");
    near(keeps[1].3, 6.0, "shape 8 epoch 248 band");
}

/// The earlier legs are the recorded ones, not a chord: a bent earlier walk (4.47") plus 3" new is over the 6" band.
#[test]
fn the_earlier_trail_is_the_recorded_legs_not_a_chord() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let p = st.positions[1][0];
        let bent = vec![vec![[p[0], p[2]], [p[0] + IN2M, p[2] + 2.0 * IN2M], [p[0] + 2.0 * IN2M, p[2]]]];
        let prior = vec![Vec::new(), Vec::new(), bent];
        let a = one_model(ask(ADVANCE, [2.0, 2.1], &[[0.0, 0.0], [0.0, -2.1], [0.0, 0.0]], east(2.0, 3.0, 2.1)), 2);
        let ans = verify("bent prior", &st, &statics, 0, 0, &Terrain::default(), epoch, &a, &prior, 3.0 * IN2M);
        near(ans.keep_m / IN2M, 1.5, &format!("bent prior epoch {epoch} keep"));
        assert_eq!(ans.why, "over budget", "bent prior epoch {epoch}");
    }
}

/// Difficult terrain counts total travel, not remaining inches: 2" already walked and 3" more into the forest
/// are legal (5 of the 6" cap) and 2" more are cut at 4" of this drag, in Difficult terrain.
#[test]
fn shape_09_difficult_cap_counts_total_travel_with_the_prior_legs() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let terrain = board(vec![forest_obb(1.0, 12.0)]);
        let prior = prior_all_east(&st, 2.0);
        let offsets = [[0.0, 0.0], [0.0, -2.1], [0.0, 2.1]];
        let fits = ask(RUSH, [2.0, 0.0], &offsets, east(2.0, 3.0, 0.0));
        let ok = verify(
            "shape 9 three more",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &fits,
            &prior,
            3.0 * IN2M,
        );
        near(ok.keep_m / IN2M, 3.0, &format!("shape 9 epoch {epoch} 3\" keep"));
        assert_eq!(ok.why, "", "shape 9 epoch {epoch}: 5 of 6 is legal");
        near(ok.used_in, 5.0, &format!("shape 9 used epoch {epoch}"));
        near(ok.prior_in, 2.0, &format!("shape 9 prior epoch {epoch}"));
        near(ok.prior_climb_in, 0.0, &format!("shape 9 prior climb epoch {epoch}"));
        near(ok.band_in, 6.0, &format!("shape 9 band epoch {epoch}"));
        assert!(!ok.dry, "shape 9 epoch {epoch}: one inch left");
        let cuts = ask(RUSH, [2.0, 0.0], &offsets, east(2.0, 5.0, 0.0));
        let cut = verify(
            "shape 9 five more",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &cuts,
            &prior,
            5.0 * IN2M,
        );
        near(cut.keep_m / IN2M, 4.0, &format!("shape 9 epoch {epoch} cut"));
        assert_eq!(cut.why, "difficult", "shape 9 epoch {epoch}");
        near(cut.used_in, 6.0, &format!("shape 9 cut used epoch {epoch}"));
        near(cut.band_in, 6.0, &format!("shape 9 cut band epoch {epoch}"));
        assert!(cut.dry, "shape 9 epoch {epoch}: at the cap");
    }
}

/// a farther obstacle does not take the blame from a shorter Difficult cut: a 2" step 8" ahead is never
/// reached; a 10" Rush stops at 6" in Difficult terrain.
#[test]
fn shape_10_shorter_difficult_cut_is_not_blamed_on_the_farther_obstacle() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let terrain = board(vec![
            forest_obb(1.0, 12.0),
            slab_lane(8.0, 12.0, 2.1, 0.9, 2.0),
        ]);
        let a = ask(
            RUSH,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 10.0, 0.0),
        );
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "shape 10",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            10.0 * IN2M,
        );
        near(ans.keep_m / IN2M, 6.0, &format!("shape 10 epoch {epoch} keep"));
        assert_eq!(ans.why, "difficult", "shape 10 epoch {epoch}: Difficult, not the step");
        near(ans.used_in, 6.0, &format!("shape 10 used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("shape 10 band epoch {epoch}"));
    }
}

/// A unit that left its transport this activation cannot move: `check_move` refuses any drop, and `drag_price` keeps 0
/// with the same sentence and an unclassified `"other"` why.
#[test]
fn exited_unit_is_refused_with_the_kept_sentence() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let mut a = ask(
            ADVANCE,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 2.0, 0.0),
        );
        a.exited = true;
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "exited",
            &st,
            &statics,
            0,
            0,
            &Terrain::default(),
            epoch,
            &a,
            &prior,
            2.0 * IN2M,
        );
        assert_eq!(ans.keep_m, 0.0, "exited epoch {epoch}: nothing may stand");
        assert_eq!(ans.why, "other", "exited epoch {epoch}");
        assert!(
            ans.reason.contains("left its transport"),
            "exited epoch {epoch}: {}",
            ans.reason
        );
    }
}

/// The largest step and the first refused step in a linear walk of 0.05" from the start.
fn first_refusal_in(
    st: &State,
    statics: &[UnitStatic],
    terrain: &Terrain,
    epoch: u32,
    ask: &DragAsk,
    prior: &[Vec<Vec<[f64; 2]>>],
    full_in: f64,
) -> (f64, f64) {
    let mut last = 0.0;
    let mut step = 0.0;
    while step <= full_in + EPS {
        let ok = matches!(
            check_move(
                statics,
                st,
                0,
                seams(epoch),
                terrain,
                &make_drop(st, 0, ask, prior, step * IN2M),
                true,
            ),
            Check::Ok { .. }
        );
        if !ok {
            return (last, step);
        }
        last = step;
        step = ((step + 0.05) * 100.0).round() / 100.0;
    }
    (last, full_in)
}

/// The cut is the first refusal: a Rush enters Difficult terrain and leaves it again; longer is never accepted again.
#[test]
fn the_cut_stops_at_the_first_refusal_when_difficult_terrain_is_left_again() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let terrain = board(vec![forest_obb(1.0, 2.0)]);
        let a = ask(
            RUSH,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 8.0, 0.0),
        );
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "difficult and out",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            8.0 * IN2M,
        );
        assert_eq!(ans.why, "difficult", "difficult and out epoch {epoch}");
        let (last, first) = first_refusal_in(&st, &statics, &terrain, epoch, &a, &prior, 8.0);
        let keep_in = ans.keep_m / IN2M;
        assert!(
            keep_in >= last - EPS && keep_in < first + EPS,
            "difficult and out epoch {epoch}: keep {keep_in:.3} vs linear last {last:.2}, first refused {first:.2}"
        );
        assert!(keep_in > 2.0, "epoch {epoch}: the cut is after the forest is left");
    }
}

/// The cut is the first refusal: a walk climbs a slab and comes down again; longer is never accepted again.
#[test]
fn the_cut_stops_at_the_first_refusal_when_a_climb_comes_down_again() {
    for epoch in [E247, E248] {
        let (st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        let terrain = board(vec![slab_lane(1.0, 2.0, 0.0, 20.0, 1.0)]);
        let a = ask(
            ADVANCE,
            [0.0, 0.0],
            &all_offsets(&st, [0.0, 0.0]),
            east(0.0, 8.0, 0.0),
        );
        let prior = vec![Vec::new(); 3];
        let ans = verify(
            "climb and down",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            8.0 * IN2M,
        );
        assert_eq!(ans.why, "over budget", "climb and down epoch {epoch}");
        let (last, first) = first_refusal_in(&st, &statics, &terrain, epoch, &a, &prior, 8.0);
        let keep_in = ans.keep_m / IN2M;
        assert!(
            keep_in >= last - EPS && keep_in < first + EPS,
            "climb and down epoch {epoch}: keep {keep_in:.3} vs linear last {last:.2}, first refused {first:.2}"
        );
        assert!(keep_in > 2.0, "epoch {epoch}: the cut is after the slab is left");
    }
}


/// One melee model with Versatile Reach and one enemy whose base edge is `gap_in` from its start.
fn versatile_charge(epoch: u32, gap_in: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = loose(&[], epoch);
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.wounds[0] = vec![1];
    st.alive[0] = 1;
    st.positions[2] = vec![[(gap_in + 2.0) * IN2M, 0.0, 0.0]];
    st.wounds[2] = vec![1];
    st.alive[2] = 1;
    let radii = Rc::make_mut(&mut st.radii);
    radii[0] = vec![IN2M];
    radii[2] = vec![IN2M];
    statics[0].versatile_reach_charge_in = Some(2.0);
    (st, statics)
}

/// A loose squad of two models without a joined Hero, with the speed mark and the aircraft flag to hand.
fn loose(rules: &[&str], epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = joined("aof", "human_empire", rules, &[], epoch);
    st.command_epoch = epoch;
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    let radii = Rc::make_mut(&mut st.radii);
    for ((p, w), a) in st.positions.iter_mut().zip(&mut st.wounds).zip(&mut st.alive).skip(1) {
        p.clear();
        w.clear();
        *a = 0;
    }
    for r in radii.iter_mut().skip(1) {
        r.clear();
    }
    (st, statics)
}

/// The `n` x `n` grid of 3" cells on a flat table, with `solid` cells listed as houses.
fn solid_board_n(n: u16, solid: Vec<u16>) -> Terrain {
    let side = f64::from(n) * 0.25;
    let mut p: PlainTerrain = serde_json::from_value(serde_json::json!({
        "cells": [], "sandbox": [],
        "cell_params": {"table_size_feet": [side, side], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0,
            "inches_to_meters": IN2M}
    }))
    .unwrap();
    p.tiers = Some(crate::terrain::TierGrid {
        nx: n,
        nz: n,
        cell_in: 3.0,
        level_in: vec![0.0; usize::from(n) * usize::from(n)],
        ladders: vec![],
        stairs: vec![],
    });
    p.solid_cells = solid;
    Terrain::build(&p)
}

/// The 4 x 4 grid of 3" cells on a 1 ft table, flat, with `solid` cells listed as houses.
fn solid_board(solid: Vec<u16>) -> Terrain {
    solid_board_n(4, solid)
}

/// a Flying model crosses the house at x -3..0 and still lands at its 6" walk limit when 8" is asked.
#[test]
fn flight_over_a_house_reaches_the_walked_limit() {
    for epoch in [E247, E248] {
        let (mut st, statics) = loose(&["Flying"], epoch);
        st.positions[0] = vec![[-5.0 * IN2M, 0.0, -1.5 * IN2M]];
        st.wounds[0] = vec![1];
        st.alive[0] = 1;
        Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
        let terrain = solid_board(vec![5]);
        let a = ask(ADVANCE, [-5.0, -1.5], &[[0.0, 0.0]], east(-5.0, 8.0, -1.5));
        let prior = vec![Vec::new()];
        let ans = verify(
            "flight over house",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            8.0 * IN2M,
        );
        near(ans.keep_m / IN2M, 6.0, &format!("flight over house epoch {epoch} keep"));
        assert_eq!(ans.why, "over budget", "flight over house epoch {epoch}");
        near(ans.used_in, 6.0, &format!("flight over house used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("flight over house band epoch {epoch}"));
    }
}

/// the second model's speed mark (4") is its own limit in an Advance too, not only in a Charge.
#[test]
fn a_speed_mark_limits_its_own_model_in_an_advance() {
    let (mut st, statics) = loose(&[], E248);
    st.mark_speed_debuff(0, crate::mods::SpeedDebuff(1, 2));
    let offsets = all_offsets(&st, [0.0, 0.0]);
    let prior = vec![Vec::new(); 2];
    let fits = ask(ADVANCE, [0.0, 0.0], &offsets, east(0.0, 4.0, 0.0));
    let ans = verify(
        "speed mark four",
        &st,
        &statics,
        0,
        0,
        &Terrain::default(),
        E248,
        &fits,
        &prior,
        4.0 * IN2M,
    );
    near(ans.keep_m / IN2M, 4.0, "speed mark four keep");
    assert_eq!(ans.why, "", "speed mark four accepts");
    assert_eq!((ans.member, ans.model), (0, 1), "speed mark four names the slowed model");
    near(ans.used_in, 4.0, "speed mark four used");
    near(ans.band_in, 4.0, "speed mark four band");
    assert!(ans.dry, "speed mark four: the slowed model is spent");
    let cuts = ask(ADVANCE, [0.0, 0.0], &offsets, east(0.0, 5.0, 0.0));
    let cut = verify(
        "speed mark five",
        &st,
        &statics,
        0,
        0,
        &Terrain::default(),
        E248,
        &cuts,
        &prior,
        5.0 * IN2M,
    );
    let keep_in = cut.keep_m / IN2M;
    assert!((4.0 - EPS..=4.02 + EPS).contains(&keep_in), "speed mark five keep {keep_in}");
    assert_eq!(cut.why, "over budget", "speed mark five");
    assert_eq!((cut.member, cut.model), (0, 1), "speed mark five names the slowed model");
    near(cut.band_in, 4.0, "speed mark five band");
    assert!(cut.dry, "speed mark five: the slowed model is spent");
}

/// in swapped cliff lanes model 1 refuses at 2.1" and model 0 at 5.1"; the stop names model 1.
#[test]
fn cliff_reason_names_the_model_that_refused_in_swapped_lanes() {
    for epoch in [E247, E248] {
        let (mut st, statics) = joined("aof", "human_empire", &[], &[], epoch);
        st.positions[0][0] = [-2.1 * IN2M, 0.0, 1.5 * IN2M];
        st.positions[0][1] = [-2.1 * IN2M, 0.0, -1.5 * IN2M];
        let terrain = two_lane_cliffs();
        let prior = vec![Vec::new(); 3];
        let mut a = ask(
            ADVANCE,
            [-2.1, -1.5],
            &[[0.0, 3.0], [0.0, 0.0]],
            east(-2.1, 6.0, -1.5),
        );
        a.models = vec![0, 1];
        let ans = verify(
            "cliff swapped",
            &st,
            &statics,
            0,
            0,
            &terrain,
            epoch,
            &a,
            &prior,
            6.0 * IN2M,
        );
        near(ans.keep_m / IN2M, 2.1, &format!("cliff swapped epoch {epoch} keep"));
        assert_eq!(ans.why, "climb", "cliff swapped epoch {epoch}");
        assert_eq!((ans.member, ans.model), (0, 1), "cliff swapped epoch {epoch}: model 1 hit the cliff");
        near(ans.used_in, 2.1, &format!("cliff swapped used epoch {epoch}"));
        near(ans.band_in, 6.0, &format!("cliff swapped band epoch {epoch}"));
    }
}

/// an Aircraft Advance of 4" reports 4 of its 36", not 0 of 0 and dry.
#[test]
fn aircraft_reports_the_inches_it_flew_and_its_allowance() {
    let (mut st, statics) = loose(&[], E248);
    st.aircraft[0] = true;
    let offsets = all_offsets(&st, [0.0, 0.0]);
    let prior = vec![Vec::new(); 2];
    let a = ask(ADVANCE, [0.0, 0.0], &offsets, east(0.0, 4.0, 0.0));
    let ans = verify(
        "aircraft four",
        &st,
        &statics,
        0,
        0,
        &Terrain::default(),
        E248,
        &a,
        &prior,
        4.0 * IN2M,
    );
    near(ans.keep_m / IN2M, 4.0, "aircraft four keep");
    assert_eq!(ans.why, "", "aircraft four accepts");
    near(ans.used_in, 4.0, "aircraft four used");
    near(ans.band_in, 36.0, "aircraft four band");
    assert!(!ans.dry, "aircraft four: 32 inches left");
}

/// an ask that cannot be priced is refused with `why` other and is never reported dry.
#[test]
fn an_invalid_ask_is_refused_without_being_dry() {
    let (st, statics) = loose(&[], E248);
    let a = DragAsk { mode: ADVANCE, path: east(0.0, 4.0, 0.0), ..Default::default() };
    let ans = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &a, &[]);
    assert_eq!((ans.why, ans.dry, ans.invalid), ("other", false, true));
}


/// Versatile Reach lets the Charge walk to its contact beyond the plain band instead of stopping at 12.01.
#[test]
fn charge_with_versatile_reach_keeps_the_contact_past_plain() {
    for epoch in [E247, E248] {
        let (st, statics) = versatile_charge(epoch, 13.9);
        let path = vec![[0.0, 0.0], [13.9 * IN2M, 0.0], [13.9 * IN2M, 0.6 * IN2M]];
        let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
        let prior = vec![Vec::new()];
        let ans = verify(
            "vr charge end", &st, &statics, 0, 0, &Terrain::default(), epoch, &a, &prior, 14.5 * IN2M,
        );
        near(ans.keep_m / IN2M, 14.0, &format!("vr charge end epoch {epoch} keep"));
        assert_eq!(ans.why, "over budget", "vr charge end epoch {epoch}");
        near(ans.band_in, 14.0, &format!("vr charge end epoch {epoch} band"));
        assert_eq!(ans.dry, ans.band_in - ans.used_in < 0.01, "vr charge end epoch {epoch} dry");
    }
}

/// a stroke that turns away after the contact keeps the farthest landing the judge still accepts.
#[test]
fn charge_past_contact_turns_back_to_the_farthest_landing() {
    let (st, statics) = versatile_charge(E248, 13.9);
    let path = vec![[0.0, 0.0], [13.0 * IN2M, 0.0], [13.0 * IN2M, 3.0 * IN2M]];
    let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
    let prior = vec![Vec::new()];
    let ans = verify(
        "vr charge past", &st, &statics, 0, 0, &Terrain::default(), E248, &a, &prior, 16.0 * IN2M,
    );
    let keep_in = ans.keep_m / IN2M;
    assert!((13.65..=13.85).contains(&keep_in), "vr charge past keep {keep_in:.3}");
    assert_eq!(ans.why, "over budget", "vr charge past why");
    near(ans.band_in, 14.0, "vr charge past band");
    assert!(!ans.dry, "vr charge past: 0.23 inches remain in the band, not used up");
}

/// Firefight board with a 2-inch low gap between.equal 2-inch tiers; the stroke starts 1.5" before the gap.
fn skirmish_gap() -> (State, Vec<UnitStatic>, Terrain) {
    let mut st = crate::sim::tests::four_unit_line();
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(crate::state::Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0; 4] });
    let level = |c: usize| if c == 2 { 0.0 } else { 2.0 };
    st.positions[0] = vec![[-4.5 * IN2M, level(1) * IN2M, 1.5 * IN2M]];
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    Rc::get_mut(&mut st.profiles).expect("owned").list[0].game_system = "gff".into();
    for u in 1..4 {
        st.positions[u].clear();
        st.wounds[u].clear();
        st.alive[u] = 0;
    }
    st.wounds[0] = vec![1];
    st.alive[0] = 1;
    let terrain = crate::terrain::tier_board_for_test(6, 2, (0..12).map(|i| level(i % 6)).collect(), Vec::new());
    (st, vec![UnitStatic { name: "Squad".into(), ..Default::default() }], terrain)
}

/// overshooting a legal skirmish jump keeps the far bank at 6, not the gap at 4.01.
#[test]
fn a_skirmish_jump_overshoot_keeps_the_far_bank() {
    let (st, statics, terrain) = skirmish_gap();
    let a = ask(ADVANCE, [-4.5, 1.5], &[[0.0, 0.0]], east(-4.5, 8.5, 1.5));
    let prior = [vec![Vec::new()]];
    let ans = verify("skirmish gap", &st, &statics, 0, 0, &terrain, E248, &a, &prior, 8.5 * IN2M);
    near(ans.keep_m / IN2M, 6.0, "skirmish gap keep");
    assert_eq!(ans.why, "over budget", "skirmish gap why");
}

/// a drawn corner 0.004 before the 14-inch band is kept exactly, not merged with 14.
#[test]
fn a_corner_just_before_the_band_is_not_dropped() {
    let (mut st, statics) = versatile_charge(E248, 0.0);
    st.positions[2] = vec![[15.596 * IN2M, 0.0, -2.537 * IN2M]];
    let path = vec![[0.0, 0.0], [13.996 * IN2M, 0.0], [13.996 * IN2M, 2.0 * IN2M]];
    let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
    let ans = verify("vr corner 13.996", &st, &statics, 0, 0, &Terrain::default(), E248, &a, &[vec![Vec::new()]], 15.996 * IN2M);
    assert!((ans.keep_m - 13.996 * IN2M).abs() < 1e-9, "vr corner 13.996 keep {:.6}", ans.keep_m / IN2M);
    near(ans.used_in, 13.996, "vr corner 13.996 used");
    near(ans.band_in, 14.0, "vr corner 13.996 band");
    assert_eq!(ans.dry, ans.band_in - ans.used_in < 0.01, "vr corner 13.996 dry");
}

/// a corner that just reaches the enemy keeps its exact place and its 14-inch band.
#[test]
fn a_charge_corner_at_the_trigger_keeps_the_corner() {
    let (mut st, statics) = versatile_charge(E248, 0.0);
    st.positions[2] = vec![[15.305 * IN2M, 0.0, -1.798 * IN2M]];
    let path = vec![[0.0, 0.0], [12.905 * IN2M, 0.0], [12.905 * IN2M, 2.0 * IN2M]];
    let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
    let prior = vec![Vec::new()];
    let ans = verify(
        "vr corner", &st, &statics, 0, 0, &Terrain::default(), E248, &a, &prior, 14.905 * IN2M,
    );
    near(ans.keep_m / IN2M, 12.905, "vr corner keep");
    near(ans.band_in, 14.0, "vr corner band");
    assert!(!ans.dry, "vr corner leaves more than an inch");
}

/// an Aircraft that turned is refused for the turn, not reported dry with 32 inches left.
#[test]
fn aircraft_that_turns_is_not_dry() {
    let (mut st, statics) = loose(&[], E248);
    st.aircraft[0] = true;
    let offsets = all_offsets(&st, [0.0, 0.0]);
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let path = vec![[0.0, 0.0], [4.0 * IN2M, 0.0], [4.0 * IN2M, 2.0 * IN2M]];
    let a = ask(ADVANCE, [0.0, 0.0], &offsets, path);
    let ans = verify(
        "aircraft turn", &st, &statics, 0, 0, &Terrain::default(), E248, &a, &prior, 6.0 * IN2M,
    );
    near(ans.keep_m / IN2M, 4.0, "aircraft turn keep");
    near(ans.used_in, 4.0, "aircraft turn used");
    near(ans.band_in, 36.0, "aircraft turn band");
    assert!(!ans.dry, "aircraft turn: 32 inches remain, the turn is why");
}

/// One slow-walk probe of the real check with its Walk: the same drop and checked board the price uses.
fn probe(
    st: &State,
    statics: &[UnitStatic],
    terrain: &Terrain,
    epoch: u32,
    ask: &DragAsk,
    prior: &[Vec<Vec<[f64; 2]>>],
    keep_m: f64,
) -> (bool, String, Walk) {
    let n = movers_of(st, 0).len();
    let whole = with_heroes(st, 0, n, epoch);
    let measured = whole.as_ref().unwrap_or(st);
    let drop = make_drop(st, 0, ask, prior, keep_m);
    let mut walk = Walk::default();
    // The drag price keeps to the limit without the player's 0.01" drop slack; the test walk uses the same noise floor.
    let check = check_move_within(statics, st, measured, 0, seams(epoch), terrain, &drop, true, 1e-5, &mut walk);
    match check {
        Check::Ok { .. } => (true, String::new(), walk),
        Check::Refused { reason } => (false, reason, walk),
    }
}

/// The fields a walk names under the drag-price naming rule: budget/Difficult names the refused member, everything
/// else the model in the hand with the least left.
fn expected_fields(walk: &Walk, named: Option<&Walk>, movers: &[Mover], ask: &DragAsk, why: &str, si: usize) -> (usize, usize, f64, f64) {
    let named_walk = named.unwrap_or(walk);
    let in_hand: Vec<bool> = (0..movers.len()).map(|i| {
        if ask.models.is_empty() { ask.offsets.get(i).is_some() } else { ask.models.contains(&i) }
    }).collect();
    let pick = if why == "over budget" || why == "difficult" {
        let w = named_walk;
        let truncated = (w.used_in.len() < movers.len()).then_some(w.used_in.len());
        truncated.or_else(|| {
            let mut best: Option<(f64, usize)> = None;
            for (i, &u) in w.used_in.iter().enumerate() {
                if w.refused_by.is_some_and(|who| movers[i].unit != who) {
                    continue;
                }
                let d = u - w.bands.mover(movers[i]);
                if best.is_none_or(|(bd, _)| d > bd) {
                    best = Some((d, i));
                }
            }
            best.map(|(_, i)| i)
        })
    } else {
        let stopped = (named_walk.used_in.len() < movers.len()).then_some(named_walk.used_in.len());
        let mut best: Option<(f64, usize)> = None;
        for (i, m) in movers.iter().enumerate() {
            if !in_hand[i] {
                continue;
            }
            let Some(&u) = walk.used_in.get(i) else { continue; };
            let left = walk.bands.mover(*m) - u;
            if best.is_none_or(|(bl, _)| left < bl) {
                best = Some((left, i));
            }
        }
        if let Some(t) = stopped.filter(|&t| in_hand[t]) {
            if let Some(&u) = walk.used_in.get(t) {
                let left = walk.bands.mover(movers[t]) - u;
                if best.is_none_or(|(bl, _)| left <= bl + 1e-9) {
                    Some(t)
                } else {
                    best.map(|(_, i)| i)
                }
            } else if walk.used_in.is_empty() { Some(t) } else { best.map(|(_, i)| i) }
        } else {
            best.map(|(_, i)| i)
        }
    };
    pick
        .and_then(|i| {
            let m = *movers.get(i)?;
            Some((m.unit, m.model, *walk.used_in.get(i)?, walk.bands.mover(m)))
        })
        .unwrap_or((si, 0, 0.0, 0.0))
}

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }

    fn range(&mut self, lo: f64, hi: f64) -> f64 {
        lo + (hi - lo) * (self.next() % 1001) as f64 / 1000.0
    }
}

/// The two numbers the table draws from: the limit that actually held the named model and the climb in its use.
#[test]
fn a_walker_in_the_wood_names_its_difficult_limit_and_climb() {
    let (st, statics) = joined("aof", "human_empire", &[], &[], E248);
    let terrain = board(vec![forest_obb(1.0, 12.0)]);
    let a = ask(RUSH, [0.0, 0.0], &all_offsets(&st, [0.0, 0.0]), east(0.0, 10.0, 0.0));
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(ans.why, "difficult");
    near(ans.used_in, 6.0, "walker in wood used");
    near(ans.limit_in, 6.0, "walker in wood limit");
    near(ans.climb_in, 0.0, "walker in wood climb");
    assert!(ans.dry);
}

#[test]
fn a_hero_outside_the_hand_who_walked_seven_is_held_by_difficult_terrain() {
    let (st, statics) = joined("aof", "human_empire", &[], &[], E248);
    let terrain = board(vec![forest_obb(1.0, 12.0)]);
    let prior = prior_east(&st, 2, -7.0);
    let mut a = ask(ADVANCE, [0.0, 0.0], &[[0.0, 0.0], [0.0, -2.1]], east(0.0, 8.0, 0.0));
    a.mode = RUSH;
    a.models = vec![0, 1];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(ans.member, 1, "the outside Hero holds the line");
    assert_eq!(ans.why, "difficult");
    near(ans.used_in, 7.0, "outside Hero used");
    near(ans.limit_in, 12.0, "outside Hero limit: the kept beginning ends before the wood");
    near(ans.climb_in, 0.0, "outside Hero climb");
    assert!(ans.keep_m > 0.0, "the clear part before the wood stands");
}

#[test]
fn a_climber_reports_the_climb_inside_its_use() {
    let (st, statics) = joined("aof", "human_empire", &[], &[], E248);
    let terrain = board(vec![slab_lane(3.0, 20.0, 0.0, 20.0, 2.0)]);
    let a = ask(ADVANCE, [0.0, 0.0], &all_offsets(&st, [0.0, 0.0]), east(0.0, 5.0, 0.0));
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(ans.why, "over budget");
    near(ans.used_in, 6.0, "climber used");
    near(ans.limit_in, 6.0, "climber limit");
    near(ans.climb_in, 2.0, "climber climb");
}

#[test]
fn a_strider_in_the_wood_is_held_by_its_own_band_not_the_difficult_limit() {
    let (st, statics) = joined("aof", "human_empire", &["Strider"], &[], E248);
    let terrain = board(vec![forest_obb(1.0, 12.0)]);
    let mut a = ask(RUSH, [0.0, 0.0], &[[0.0, 0.0]], east(0.0, 13.0, 0.0));
    a.models = vec![0];
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(ans.why, "over budget");
    near(ans.used_in, 12.0, "Strider used");
    near(ans.limit_in, 12.0, "Strider limit");
    near(ans.climb_in, 0.0, "Strider climb");
}

#[test]
fn a_refusal_that_is_neither_names_its_band_and_no_climb() {
    let (st, statics) = joined("aof", "human_empire", &[], &[], E248);
    let a = ask(ADVANCE, [0.0, 0.0], &all_offsets(&st, [0.0, 0.0]), east(0.0, 7.0, 0.0));
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let ans = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &a, &prior);
    assert_eq!(ans.why, "over budget");
    near(ans.used_in, 6.0, "plain refusal used");
    near(ans.limit_in, 6.0, "plain refusal limit");
    near(ans.climb_in, 0.0, "plain refusal climb");
}

#[test]
fn an_advance_in_the_wood_is_held_by_its_own_band_not_the_difficult_limit() {
    let (mut st, statics) = loose(&[], E248);
    st.mark_speed_debuff(0, crate::mods::SpeedDebuff(1, 2));
    let terrain = board(vec![forest_obb(1.0, 12.0)]);
    let offsets = all_offsets(&st, [0.0, 0.0]);
    let prior = vec![Vec::new(); 2];
    let a = ask(ADVANCE, [0.0, 0.0], &offsets, east(0.0, 5.0, 0.0));
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(ans.why, "over budget");
    near(ans.limit_in, 4.0, "four-inch Advance limit");

    let (st, statics) = joined("aof", "human_empire", &[], &[], E248);
    let a = ask(ADVANCE, [0.0, 0.0], &all_offsets(&st, [0.0, 0.0]), east(0.0, 10.0, 0.0));
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let tie = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    assert_eq!(tie.why, "over budget", "six-inch Advance ties the Difficult cap");
    near(tie.limit_in, 6.0, "six-inch Advance limit");
}

#[test]
fn a_tie_in_the_wood_names_the_unit_of_its_reason() {
    for (squad, hero, why) in [
        (&[][..], &["Fast"][..], "difficult"),
        (&["Fast"][..], &[][..], "over budget"),
    ] {
        let (st, statics) = joined("aof", "human_empire", squad, hero, E248);
        let terrain = board(vec![forest_obb(1.0, 12.0)]);
        let a = ask(ADVANCE, [0.0, 0.0], &all_offsets(&st, [0.0, 0.0]), east(0.0, 10.0, 0.0));
        let prior = vec![Vec::new(); movers_of(&st, 0).len()];
        let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
        let name = &statics[st.roster.profile[ans.member]].name;
        assert_eq!((ans.member, ans.model), (1, 0), "the Hero is named: squad {squad:?}, Hero {hero:?}: {ans:?}");
        assert_eq!(ans.why, why, "why belongs to the named Hero");
        near(ans.limit_in, 6.0, "the Hero's Difficult limit");
        assert!(ans.reason.starts_with(&format!("{name}:")), "reason names {name}: {}", ans.reason);
        assert_eq!(ans.reason.contains("Difficult terrain"), ans.why == "difficult", "why and reason agree: {}", ans.reason);
    }
}

#[test]
fn a_slab_drop_stays_in_the_climb_once() {
    let (mut st, statics) = loose(&[], E248);
    st.positions[0][0] = [5.0 * IN2M, 2.0 * IN2M, 0.0];
    let terrain = board(vec![slab_lane(3.0, 20.0, 0.0, 20.0, 2.0)]);
    let a = one_model(ask(ADVANCE, [5.0, 0.0], &[[0.0, 0.0]], east(5.0, -4.0, 0.0)), 0);
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    near(ans.used_in, 6.0, "slab drop used");
    near(ans.climb_in, 2.0, "slab drop climb");
}

#[test]
fn a_paid_descent_is_part_of_the_climb() {
    let (st, statics, terrain) = skirmish_gap();
    let a = ask(ADVANCE, [-4.5, 1.5], &[[0.0, 0.0]], east(-4.5, 2.0, 1.5));
    let prior = vec![vec![Vec::new()]];
    let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &a, &prior);
    near(ans.used_in, 4.0, "descent used");
    near(ans.climb_in, 2.0, "descent climb");
}

/// An accepted stroke names the model in the hand, not a spent model left outside it.
#[test]
fn an_accepted_stroke_names_the_model_in_the_hand_with_the_least_left() {
    let (st, statics) = loose(&[], E248);
    let a0 = st.positions[0][0];
    let prior = vec![
        vec![vec![[a0[0], a0[2]], [a0[0] + 3.0 * IN2M, a0[2]]], vec![[a0[0] + 3.0 * IN2M, a0[2]], [a0[0], a0[2]]]],
        Vec::new(),
    ];
    let mut a = ask(ADVANCE, [0.0, -2.1], &[[0.0, 0.0]], east(0.0, 1.0, -2.1));
    a.models = vec![1];
    let ans = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &a, &prior);
    assert_eq!(ans.why, "", "the one-inch walk is accepted");
    near(ans.keep_m / IN2M, 1.0, "accepted keep");
    assert_eq!((ans.member, ans.model), (0, 1), "B in the hand is named: {:?}", (ans.member, ans.model));
    near(ans.used_in, 1.0, "B's used");
    near(ans.band_in, 6.0, "B's band");
    assert!(!ans.dry, "B has five inches left");
}

/// A cliff refusal of B after 1" while A is spent (6 of 6) names B in the hand with B's numbers.
#[test]
fn a_cliff_refusal_names_the_model_in_the_hand() {
    let (mut st, statics) = loose(&[], E248);
    st.positions[0][0] = [0.0, 0.0, 0.0];
    st.positions[0][1] = [-IN2M, 0.0, -1.5 * IN2M];
    let a0 = st.positions[0][0];
    let prior = vec![
        vec![vec![[a0[0], a0[2]], [a0[0] + 6.0 * IN2M, a0[2]]]],
        Vec::new(),
    ];
    let path = vec![[-IN2M, -1.5 * IN2M], [0.2 * IN2M, -1.5 * IN2M]];
    let mut a = ask(ADVANCE, [-1.0, -1.5], &[[0.0, 0.0]], path);
    a.models = vec![1];
    let ans = drag_price(&statics, &st, 0, &two_lane_cliffs(), seams(E248), &a, &prior);
    assert_eq!(ans.why, "climb", "the cliff gap is another refusal");
    assert!(ans.reason.contains("cliff: no ladder here"), "reason: {}", ans.reason);
    assert_eq!((ans.member, ans.model), (0, 1), "B in the hand is named: {:?}", (ans.member, ans.model));
    near(ans.keep_m / IN2M, 1.0, "B keeps the inch before the gap");
    near(ans.used_in, 1.0, "B's used");
    near(ans.band_in, 6.0, "B's band");
    assert!(!ans.dry, "B has five inches left");
}

/// An Aircraft's keep ends before the table edge the release check would refuse.
#[test]
fn an_aircraft_keep_ends_before_the_table_edge() {
    let (mut st, statics) = loose(&[], E248);
    st.aircraft[0] = true;
    let offsets = all_offsets(&st, [0.0, 0.0]);
    let prior = vec![Vec::new(); movers_of(&st, 0).len()];
    let mut a = ask(ADVANCE, [0.0, 0.0], &offsets, east(0.0, 10.0, 0.0));
    a.half = Some([6.0 * IN2M, 6.0 * IN2M]);
    let ans = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &a, &prior);
    assert_eq!(ans.why, "other", "the table edge is a refusal");
    assert!(ans.reason.contains("table edge"), "reason: {}", ans.reason);
    assert!(ans.keep_m > 0.0 && ans.keep_m < 6.0 * IN2M, "keep stays on the table: {:.4}", ans.keep_m / IN2M);
}

#[test]
fn the_answer_matches_a_slow_walk_on_two_hundred_seeded_cases() {
    let mut rng = Lcg(0x6126_0004);
    let plain: [&[&str]; 3] = [&[], &["Slow"], &["Fast"]];
    for case in 0..200 {
        let epoch = if rng.below(2) == 0 { E247 } else { E248 };
        let kind = case % 7;
        let (st, statics, terrain, ask, prior, _full_m, label) = match kind {
            0 => {
                let (mut st, statics) = loose(&["Flying"], epoch);
                for p in &mut st.positions[0] {
                    p[0] = -5.0 * IN2M;
                }
                let n = 8u16;
                let mut solid = Vec::new();
                for _ in 0..(1 + rng.below(3)) {
                    let col = 3 + rng.below(3) as u16;
                    let row = if rng.below(2) == 0 { 3 } else { 4 };
                    let idx = row * n + col;
                    if !solid.contains(&idx) {
                        solid.push(idx);
                    }
                }
                let terrain = solid_board_n(n, solid);
                let x0 = -5.0;
                let len = rng.range(2.0, 12.0);
                let mode = if rng.below(2) == 0 { ADVANCE } else { RUSH };
                let a = ask(mode, [x0, 0.0], &all_offsets(&st, [x0, 0.0]), east(x0, len, 0.0));
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                (st, statics, terrain, a, prior, len * IN2M, format!("case {case} solid epoch {epoch} len {len:.2}"))
            }
            1 => {
                let rules = plain[rng.below(3) as usize];
                let (mut st, statics) = loose(rules, epoch);
                let slot = rng.below(2) as usize;
                st.mark_speed_debuff(0, crate::mods::SpeedDebuff(slot, slot as i64 + 1));
                let mode = match rng.below(3) {
                    0 => ADVANCE,
                    1 => RUSH,
                    _ => CHARGE,
                };
                let x0 = rng.range(-0.5, 0.5);
                let len = rng.range(2.0, 9.0);
                let a = ask(mode, [x0, 0.0], &all_offsets(&st, [x0, 0.0]), east(x0, len, 0.0));
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                (st, statics, Terrain::default(), a, prior, len * IN2M, format!("case {case} speed {rules:?} slot {slot} mode {mode} epoch {epoch}"))
            }
            2 => {
                let squad = plain[rng.below(3) as usize];
                let hero = plain[rng.below(3) as usize];
                let (mut st, statics) = joined("aof", "human_empire", squad, hero, epoch);
                st.command_epoch = epoch;
                if rng.below(3) == 0 {
                    let slot = rng.below(2) as usize;
                    st.mark_speed_debuff(0, crate::mods::SpeedDebuff(slot, slot as i64 + 1));
                }
                let x0 = rng.range(-4.5, -1.0);
                let len = rng.range(2.0, 7.5);
                let swap = rng.below(2) == 0;
                let (z0, z1) = if swap { (1.5, -1.5) } else { (-1.5, 1.5) };
                st.positions[0][0] = [x0 * IN2M, 0.0, z0 * IN2M];
                st.positions[0][1] = [x0 * IN2M, 0.0, z1 * IN2M];
                let (o0, o1) = if swap { ([0.0, 3.0], [0.0, 0.0]) } else { ([0.0, 0.0], [0.0, 3.0]) };
                let mut a = ask(ADVANCE, [x0, -1.5], &[o0, o1], east(x0, len, -1.5));
                a.mode = match rng.below(3) {
                    0 => ADVANCE,
                    1 => RUSH,
                    _ => CHARGE,
                };
                a.models = vec![0, 1];
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                let terrain = two_lane_cliffs();
                (st, statics, terrain, a, prior, len * IN2M, format!("case {case} cliff {squad:?}/{hero:?} swap {swap} x0 {x0:.2} len {len:.2} epoch {epoch}"))
            }
            3 => {
                let (mut st, statics) = loose(&[], epoch);
                st.aircraft[0] = true;
                let x0 = rng.range(-1.0, 1.0);
                let turn = rng.below(2) == 0;
                let len = rng.range(2.0, if turn { 12.0 } else { 40.0 });
                let path = if turn {
                    let corner = rng.range(1.0, len - 1.0);
                    vec![[x0 * IN2M, 0.0], [(x0 + corner) * IN2M, 0.0], [(x0 + corner) * IN2M, (len - corner) * IN2M]]
                } else {
                    east(x0, len, 0.0)
                };
                let a = ask(ADVANCE, [x0, 0.0], &all_offsets(&st, [x0, 0.0]), path);
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                (st, statics, Terrain::default(), a, prior, len * IN2M, format!("case {case} aircraft turn {turn} len {len:.2} epoch {epoch}"))
            }
            4 => {
                let gap = rng.range(12.5, 13.5);
                let (st, statics) = versatile_charge(epoch, gap);
                let north = if rng.below(2) == 0 { 0.0 } else { rng.range(0.0, 4.0) };
                let path = vec![[0.0, 0.0], [gap * IN2M, 0.0], [gap * IN2M, north * IN2M]];
                let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                (st, statics, Terrain::default(), a, prior, (gap + north) * IN2M, format!("case {case} vr charge gap {gap:.2} north {north:.2} epoch {epoch}"))
            }
            5 => {
                let (st, statics, terrain) = skirmish_gap();
                let mode = if rng.below(2) == 0 { ADVANCE } else { RUSH };
                let len = rng.range(6.0, 10.0);
                let a = ask(mode, [-4.5, 1.5], &[[0.0, 0.0]], east(-4.5, len, 1.5));
                let prior = vec![Vec::new(); movers_of(&st, 0).len()];
                (st, statics, terrain, a, prior, len * IN2M, format!("case {case} skirmish mode {mode} len {len:.2} epoch {epoch}"))
            }
            _ => {
                let delta = rng.range(0.001, 0.010);
                let eps = rng.range(0.00005, 0.0002);
                let c = 14.0 - delta;
                let (mut st, statics) = versatile_charge(epoch, 0.0);
                let dx = 1.6;
                let dy = -((3.0 - eps) * (3.0 - eps) - dx * dx).sqrt();
                st.positions[2] = vec![[(c + dx) * IN2M, 0.0, dy * IN2M]];
                let path = vec![[0.0, 0.0], [c * IN2M, 0.0], [c * IN2M, 2.0 * IN2M]];
                let a = ask(CHARGE, [0.0, 0.0], &[[0.0, 0.0]], path);
                let prior = vec![Vec::new()];
                (st, statics, Terrain::default(), a, prior, (c + 2.0) * IN2M, format!("case {case} corner band delta {delta:.4} eps {eps:.5} epoch {epoch}"))
            }
        };
        let got = drag_price(&statics, &st, 0, &terrain, seams(epoch), &ask, &prior);
        let movers = movers_of(&st, 0);
        let full_m: f64 = ask.path.windows(2).map(|w| (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1])).sum();
        let (okf, _, _) = probe(&st, &statics, &terrain, epoch, &ask, &prior, full_m);
        if okf {
            assert_eq!(got.keep_m.to_bits(), full_m.to_bits(), "{label}: 1b exact legal end");
        }
        let (ok, reason, land) = probe(&st, &statics, &terrain, epoch, &ask, &prior, got.keep_m);
        if got.keep_m > EPS {
            assert!(ok, "{label}: 1a accepts a landing the judge refuses: {reason}");
        } else if !ok {
            assert_eq!(got.why, why_of(&reason), "{label}: zero stands refused for another reason: {reason}");
        }
        let cut = got.keep_m < full_m - EPS;
        let beyond = (got.keep_m + 0.1 * IN2M).min(full_m);
        let (_, _, walk_beyond) = probe(&st, &statics, &terrain, epoch, &ask, &prior, beyond);
        let expect = expected_fields(&land, (cut && ok).then_some(&walk_beyond), &movers, &ask, got.why, 0);
        assert_eq!((got.member, got.model), (expect.0, expect.1), "{label}: member/model keep {:.4}", got.keep_m / IN2M);
        assert!((got.used_in - expect.2).abs() < 0.08, "{label}: used {:.4} vs landing {:.4}", got.used_in, expect.2);
        assert!((got.band_in - expect.3).abs() < 0.08, "{label}: band {:.4} vs landing {:.4}", got.band_in, expect.3);
        let expect_dry = expect.3 - expect.2 < 0.01;
        assert_eq!(got.dry, expect_dry, "{label}: dry {} vs landing {} (used {:.4} band {:.4})", got.dry, expect_dry, expect.2, expect.3);
    }
}

/// A 32 mm base (16 mm radius) at x = -10" facing a wood spanning x = 0..6" (3" cells centred at 1.5 and 4.5).
fn rush_to_wood() -> (State, Vec<UnitStatic>, Terrain) {
    let (mut st, statics) = loose(&[], E248);
    st.positions[0] = vec![[-10.0 * IN2M, 0.0, 0.0]];
    st.wounds[0] = vec![1];
    st.alive[0] = 1;
    Rc::make_mut(&mut st.radii)[0] = vec![0.016];
    (st, statics, board(vec![forest_obb(0.0, 6.0)]))
}

/// The core keeps the clear approach to the wood (limit 12) and reports its numbers, not the refused probe's 6.
#[test]
fn rush_towards_a_wood_keeps_the_clear_approach_in_one_motion_and_two_drags() {
    let (st, statics, terrain) = rush_to_wood();
    let one = ask(RUSH, [-10.0, 0.0], &[[0.0, 0.0]], east(-10.0, 11.0, 0.0));
    let a = verify("rush wood one motion", &st, &statics, 0, 0, &terrain, E248, &one, &[vec![Vec::new()]], 11.0 * IN2M);
    near(a.keep_m / IN2M, 9.37, "rush wood one motion keep");
    assert_eq!(a.why, "difficult", "rush wood one motion why");
    near(a.used_in, 9.37, "rush wood one motion used");
    near(a.band_in, 12.0, "rush wood one motion band");
    near(a.limit_in, 12.0, "rush wood one motion limit belongs to the kept beginning");
    near(a.reason_limit_in, 6.0, "rush wood one motion reason names the refused probe's limit");
    assert!(!a.dry, "rush wood one motion is not dry");
    let prior = vec![vec![vec![[-10.0 * IN2M, 0.0], [-8.0 * IN2M, 0.0]]]];
    let two = ask(RUSH, [-8.0, 0.0], &[[0.0, 0.0]], east(-8.0, 9.0, 0.0));
    let b = verify("rush wood two drags", &st, &statics, 0, 0, &terrain, E248, &two, &prior, 9.0 * IN2M);
    near(b.keep_m / IN2M, 7.37, "rush wood two drags keep");
    assert_eq!(b.why, "difficult", "rush wood two drags why");
    near(b.used_in, 9.37, "rush wood two drags used");
    near(b.prior_in, 2.0, "rush wood two drags prior");
    near(b.band_in, 12.0, "rush wood two drags band");
    near(b.limit_in, 12.0, "rush wood two drags limit belongs to the kept beginning");
    near(b.reason_limit_in, 6.0, "rush wood two drags reason names the refused probe's limit");
}

/// The earlier legs of an Aircraft are its own flown inches: 4 + 2 + 1, each drag priced from the pickup on.
#[test]
fn aircraft_prior_legs_are_priced_by_the_same_walk() {
    let (mut st, statics) = loose(&[], E248);
    st.aircraft[0] = true;
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.wounds[0] = vec![1];
    st.alive[0] = 1;
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
    let leg = |a: f64, b: f64| vec![[a * IN2M, 0.0], [b * IN2M, 0.0]];
    let one = ask(ADVANCE, [0.0, 0.0], &[[0.0, 0.0]], east(0.0, 4.0, 0.0));
    let a = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &one, &[vec![Vec::new()]]);
    assert_eq!(a.why, "", "aircraft first leg accepted");
    near(a.keep_m / IN2M, 4.0, "aircraft first keep");
    near(a.used_in, 4.0, "aircraft first used");
    let two = ask(ADVANCE, [4.0, 0.0], &[[0.0, 0.0]], east(4.0, 2.0, 0.0));
    let b = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &two, &[vec![leg(0.0, 4.0)]]);
    assert_eq!(b.why, "", "aircraft second leg accepted");
    near(b.keep_m / IN2M, 2.0, "aircraft second keep");
    near(b.used_in, 6.0, "aircraft second used");
    near(b.prior_in, 4.0, "aircraft second prior");
    near(b.prior_climb_in, 0.0, "aircraft second prior climb");
    near(b.band_in, 36.0, "aircraft second band");
    assert!(!b.dry, "aircraft second is not dry");
    let three = ask(ADVANCE, [6.0, 0.0], &[[0.0, 0.0]], east(6.0, 1.0, 0.0));
    let c = drag_price(&statics, &st, 0, &Terrain::default(), seams(E248), &three, &[vec![leg(0.0, 4.0), leg(4.0, 6.0)]]);
    assert_eq!(c.why, "", "aircraft third leg accepted");
    near(c.keep_m / IN2M, 1.0, "aircraft third keep");
    near(c.used_in, 7.0, "aircraft third used");
    near(c.prior_in, 6.0, "aircraft third prior");
    near(c.band_in, 36.0, "aircraft third band");
    assert!(!c.dry, "aircraft third is not dry");
}

/// The earlier 2" drop off a 2" cliff is priced with its fall (4" total, 2" climb); the next 1" on level ground is 1 of 2 left.
#[test]
fn a_prior_cliff_drop_is_priced_by_the_same_walk() {
    let (st, statics, terrain) = skirmish_gap();
    let first = ask(ADVANCE, [-4.5, 1.5], &[[0.0, 0.0]], east(-4.5, 2.0, 1.5));
    let a = drag_price(&statics, &st, 0, &terrain, seams(E248), &first, &[vec![Vec::new()]]);
    assert_eq!(a.why, "", "cliff drop accepted");
    near(a.keep_m / IN2M, 2.0, "cliff drop keep");
    near(a.used_in, 4.0, "cliff drop used");
    near(a.climb_in, 2.0, "cliff drop climb");
    let prior = vec![vec![vec![[-4.5 * IN2M, 1.5 * IN2M], [-2.5 * IN2M, 1.5 * IN2M]]]];
    let second = ask(ADVANCE, [-2.5, 1.5], &[[0.0, 0.0]], east(-2.5, 1.0, 1.5));
    let b = drag_price(&statics, &st, 0, &terrain, seams(E248), &second, &prior);
    assert_eq!(b.why, "", "level inch accepted");
    near(b.keep_m / IN2M, 1.0, "level inch keep");
    near(b.used_in, 5.0, "level inch used");
    near(b.prior_in, 4.0, "level inch prior includes the drop");
    near(b.prior_climb_in, 2.0, "level inch prior climb includes the drop");
    near(b.climb_in, 2.0, "level inch whole climb");
    near(b.band_in, 6.0, "level inch band");
    near(b.limit_in, 6.0, "level inch limit");
    assert!(!b.dry, "level inch leaves one inch");
}

// The invariant check takes the case at once: label, board, rules, ask, prior, this drag and the landing.
#[allow(clippy::too_many_arguments)]
fn assert_prior_split(label: &str, st: &State, statics: &[UnitStatic], terrain: &Terrain, ask: &DragAsk, prior: &[Vec<Vec<[f64; 2]>>], this_drag: f64, keep_in: f64) {
    let whole = drag_price(statics, st, 0, terrain, seams(E248), ask, prior);
    let mut zero = ask.clone();
    zero.path = vec![ask.anchor];
    let before = drag_price(statics, st, 0, terrain, seams(E248), &zero, prior);
    assert!((whole.prior_in - before.used_in).abs() < EPS, "{label}: prior_in {} vs prior alone {}", whole.prior_in, before.used_in);
    assert!((before.used_in + (whole.used_in - whole.prior_in) - whole.used_in).abs() < EPS, "{label}: split");
    assert!((whole.used_in - whole.prior_in - this_drag).abs() < 0.08, "{label}: this drag {} vs {this_drag}", whole.used_in - whole.prior_in);
    near(whole.keep_m / IN2M, keep_in, &format!("{label}: keep"));
    let drop = make_drop(st, 0, ask, prior, whole.keep_m);
    assert!(matches!(check_move(statics, st, 0, seams(E248), terrain, &drop, true), Check::Ok { .. }), "{label}: landing accepted");
    let end = drop.placed[0];
    let landed = (end[0] - ask.anchor[0]).hypot(end[2] - ask.anchor[1]) / IN2M;
    assert!((landed - whole.keep_m / IN2M).abs() < 0.08, "{label}: landing {landed} vs keep {}", whole.keep_m / IN2M);
}

/// For every new shape price(prior) + this drag = price(whole), and the landing length is keep.
#[test]
fn price_of_prior_plus_this_drag_is_the_price_of_the_whole() {
    let (st, statics, terrain) = rush_to_wood();
    let one = ask(RUSH, [-10.0, 0.0], &[[0.0, 0.0]], east(-10.0, 11.0, 0.0));
    assert_prior_split("rush wood one", &st, &statics, &terrain, &one, &[vec![Vec::new()]], 9.37, 9.37);
    let prior = vec![vec![vec![[-10.0 * IN2M, 0.0], [-8.0 * IN2M, 0.0]]]];
    let two = ask(RUSH, [-8.0, 0.0], &[[0.0, 0.0]], east(-8.0, 9.0, 0.0));
    assert_prior_split("rush wood two", &st, &statics, &terrain, &two, &prior, 7.37, 7.37);
    let (mut plane, pstatics) = loose(&[], E248);
    plane.aircraft[0] = true;
    plane.positions[0] = vec![[0.0, 0.0, 0.0]];
    plane.wounds[0] = vec![1];
    plane.alive[0] = 1;
    Rc::make_mut(&mut plane.radii)[0] = vec![IN2M];
    let leg = |a: f64, b: f64| vec![[a * IN2M, 0.0], [b * IN2M, 0.0]];
    let p2 = ask(ADVANCE, [4.0, 0.0], &[[0.0, 0.0]], east(4.0, 2.0, 0.0));
    assert_prior_split("plane 4+2", &plane, &pstatics, &Terrain::default(), &p2, &[vec![leg(0.0, 4.0)]], 2.0, 2.0);
    let p3 = ask(ADVANCE, [6.0, 0.0], &[[0.0, 0.0]], east(6.0, 1.0, 0.0));
    assert_prior_split("plane 4+2+1", &plane, &pstatics, &Terrain::default(), &p3, &[vec![leg(0.0, 4.0), leg(4.0, 6.0)]], 1.0, 1.0);
    let (cliff, cstatics, cterrain) = skirmish_gap();
    let c1 = ask(ADVANCE, [-4.5, 1.5], &[[0.0, 0.0]], east(-4.5, 2.0, 1.5));
    assert_prior_split("cliff drop", &cliff, &cstatics, &cterrain, &c1, &[vec![Vec::new()]], 4.0, 2.0);
    let cprior = vec![vec![vec![[-4.5 * IN2M, 1.5 * IN2M], [-2.5 * IN2M, 1.5 * IN2M]]]];
    let c2 = ask(ADVANCE, [-2.5, 1.5], &[[0.0, 0.0]], east(-2.5, 1.0, 1.5));
    assert_prior_split("cliff then level", &cliff, &cstatics, &cterrain, &c2, &cprior, 1.0, 1.0);
}

/// Release benchmark: 21 models, 30 pieces of ruins and cliffs, a bent path of 40 points, three earlier legs.
#[test]
#[ignore = "benchmark: run with --release -- --ignored --nocapture"]
fn bench_price_21_models_30_pieces_40_points_three_earlier_legs() {
    use std::time::Instant;
    let (mut st, mut statics) = joined("aof", "human_empire", &[], &[], E248);
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    let mut positions = Vec::new();
    for i in 0..21 {
        let col = (i % 7) as f64;
        let row = (i / 7) as f64;
        positions.push([
            (col * 0.4 - 1.2) * IN2M,
            0.0,
            (row * 0.4 - 0.4) * IN2M,
        ]);
    }
    st.positions[0] = positions.clone();
    st.positions[1].clear();
    st.wounds[0] = vec![1; 21];
    st.wounds[1].clear();
    st.alive[0] = 21;
    st.alive[1] = 0;
    let mut radii = (*st.radii).clone();
    radii[0] = vec![IN2M; 21];
    radii[1] = Vec::new();
    st.radii = Rc::new(radii);
    statics[0].model_count = 21;
    statics[0].wounds_max = vec![1; 21];
    let mut pieces = Vec::new();
    for k in 0..30 {
        let col = (k % 10) as f64;
        let row = (k / 10) as f64;
        let x0 = 1.0 + col * 1.5;
        let zc = if row < 1.5 {
            -6.0 - row * 3.0
        } else {
            6.0 + (row - 1.5) * 3.0
        };
        pieces.push(slab_lane(x0, x0 + 1.0, zc, 0.8, 2.0 + (k % 3) as f64));
    }
    let terrain = board(pieces);
    let path = |length_in: f64| -> Vec<[f64; 2]> {
        (0..40)
            .map(|i| {
                let t = i as f64 / 39.0;
                let x = 0.75 + length_in * t;
                let z = 0.4 * (std::f64::consts::TAU * t).sin();
                [x * IN2M, z * IN2M]
            })
            .collect()
    };
    let prior: Vec<Vec<Vec<[f64; 2]>>> = positions
        .iter()
        .map(|p| {
            let east = |a: f64, b: f64| vec![[p[0] + a * IN2M, p[2]], [p[0] + b * IN2M, p[2]]];
            vec![east(0.0, 0.25), east(0.25, 0.5), east(0.5, 0.75)]
        })
        .collect();
    let offsets: Vec<[f64; 2]> = positions.iter().map(|p| [p[0], p[2]]).collect();
    let make_ask = |length_in: f64| DragAsk {
        mode: ADVANCE,
        anchor: [0.75 * IN2M, 0.0],
        offsets: offsets.clone(),
        models: Vec::new(),
        path: path(length_in),
        bounding_in: Default::default(),
        exited: false,
        half: None,
    };
    for (label, length_in) in [("fits", 3.0), ("cut", 8.0)] {
        let ask = make_ask(length_in);
        let ans = drag_price(&statics, &st, 0, &terrain, seams(E248), &ask, &prior);
        if label == "fits" {
            assert_eq!(ans.why, "", "the fitting path is accepted");
            let full_m: f64 = ask
                .path
                .windows(2)
                .map(|w| (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]))
                .sum();
            assert!(
                (ans.keep_m - full_m).abs() < EPS,
                "fit keep {} vs full {}",
                ans.keep_m / IN2M,
                full_m / IN2M
            );
        } else {
            assert_ne!(ans.why, "", "the long path is cut");
            assert!(
                ans.keep_m < length_in * IN2M,
                "cut keep {}",
                ans.keep_m / IN2M
            );
        }
        let mut ms = Vec::with_capacity(200);
        for _ in 0..200 {
            let t = Instant::now();
            let got = drag_price(&statics, &st, 0, &terrain, seams(E248), &ask, &prior);
            ms.push(t.elapsed().as_secs_f64() * 1000.0);
            assert_eq!(got.keep_m, ans.keep_m);
        }
        ms.sort_by(f64::total_cmp);
        println!(
            "BENCH {label}: median {:.3} ms, worst {:.3} ms, keep {:.2} in, why {:?}",
            ms[ms.len() / 2],
            ms[ms.len() - 1],
            ans.keep_m / IN2M,
            ans.why
        );
    }
}
