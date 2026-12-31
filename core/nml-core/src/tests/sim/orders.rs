//! Every comparison the core sorts by is an order, and from `PENDING_EPOCH_WHOLE_ORDER` on the order of a unit's models at a step is one.
use super::*;
use crate::acts::PENDING_EPOCH_WHOLE_ORDER as NEW;
use crate::mv::flow_order;

/// Models in a ring about the middle, each a little further out than the one before: neighbours closer than the 0.0001 square inch the old
/// comparison called equal, the first and the last far more. In pairs through the middle, so that the middle is where they all go.
fn ring(pairs: usize, by: usize) -> Vec<[f32; 2]> {
    (0..pairs).map(|k| (k * by) % pairs).flat_map(|k| {
        let (r, a) = ((25.0 + 0.00007 * k as f64).sqrt(), k as f64);
        let p = [(r * a.cos()) as f32, (r * a.sin()) as f32];
        [p, [-p[0], -p[1]]]
    }).collect()
}

/// RED: more than twenty models in such a chain are one tie, so they go by index.
#[test]
fn a_chain_of_near_ties_stops_no_step() {
    for pairs in [11, 13, 17, 19, 23] {   // primes, so that every stride meets every link of the chain
        for by in 2..pairs {
            let models = ring(pairs, by);
            assert!(flow_order(&models, [0.0, 0.0], true).into_iter().eq(0..models.len()), "{pairs} {by}");
        }
    }
}

/// The nearest first, and the same order as before where no three models form a chain: ranks of five, straight and askew.
#[test]
fn a_formed_unit_steps_in_the_same_order() {
    for (n, turn) in [(5, 0.0), (10, 0.3), (20, 0.0), (20, 0.7), (21, 1.1)] {
        let (s, c) = f64::sin_cos(turn);
        let models: Vec<[f32; 2]> = (0..n).map(|k| (f64::from(k % 5) * 1.3, f64::from(k / 5) * 1.3)).map(|(x, z)| [(x * c - z * s) as f32, (x * s + z * c) as f32]).collect();
        for delta in [[6.0, 0.0], [-3.0, 4.5], [0.0, 12.0]] {
            let order = flow_order(&models, delta, true);
            assert_eq!(flow_order(&models, delta, false), order, "{n} {turn} {delta:?}");
            let goal = [0, 1].map(|i| models.iter().map(|m| f64::from(m[i])).sum::<f64>() / f64::from(n) + f64::from(delta[i]));
            let far = |k: usize| (f64::from(models[k][0]) - goal[0]).powi(2) + (f64::from(models[k][1]) - goal[1]).powi(2);
            assert!(order.windows(2).all(|w| far(w[0]) < far(w[1]) + 0.0002), "{n} {turn} {delta:?}");
        }
    }
}

/// A comparison with a slack, or with `Less` and `Greater` put together by hand, is seldom an order, and a sort of more than twenty entries may
/// stop the program on it. Compare with `cmp` or `total_cmp`, joined by `then`, or sort by a key. The two left serve recorded games.
#[test]
fn no_sort_compares_with_a_slack() {
    let (root, mut found) = (concat!(env!("CARGO_MANIFEST_DIR"), "/.."), Vec::new());
    let mut dirs: Vec<std::path::PathBuf> = ["nml-core/src", "nml-core-godot/src", "nml-core-py/src"].map(|d| format!("{root}/{d}").into()).to_vec();
    while let Some(dir) = dirs.pop() {
        for f in std::fs::read_dir(dir).unwrap().map(|f| f.unwrap().path()) {
            if f.is_dir() && !f.ends_with("tests") { dirs.push(f); continue; }
            let text = if f.extension().is_some_and(|e| e == "rs") { std::fs::read_to_string(&f).unwrap() } else { continue };
            for (at, sort) in ["sort_by(", "sort_unstable_by("].iter().flat_map(|sort| text.match_indices(sort)) {
                let mut open = 1;
                let call: String = text[at + sort.len()..].chars().take_while(|c| { open += i32::from(*c == '(') - i32::from(*c == ')'); open > 0 }).collect();
                if [" > ", " < ", " >= ", " <= ", "Ordering::Less", "Ordering::Greater"].iter().any(|sign| call.contains(sign)) {
                    found.push(f.file_name().unwrap().to_string_lossy().into_owned());
                }
            }
        }
    }
    found.sort();
    assert_eq!(found, ["flow.rs", "step.rs"]);
}

/// The planner asks for that order from the epoch on and not one epoch before.
#[test]
fn a_planned_move_steps_in_that_order_from_the_epoch_on() {
    let st = crate::sim::tests::four_unit_line();
    let at = crate::geom::centre(&st.positions[0]);
    for (rules_epoch, whole) in [(NEW - 1, false), (NEW, true)] {
        let land = crate::mv::step::MoveRules { rules_epoch }.plain_move(&st, &crate::mv::step::tests::board(vec![]), 0,
            [at[0] + (6.0 * IN2M) as f32, 0.0, at[2]], 6.0, false, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        assert_eq!(land.call.unwrap().opts.whole_order, whole, "{rules_epoch}");
    }
}
