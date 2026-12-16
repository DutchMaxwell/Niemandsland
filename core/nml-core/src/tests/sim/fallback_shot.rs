use super::*;

const V36: u32 = crate::acts::EPOCH_73_V36;

#[test]
fn fallback_candidates_keep_live_order_and_ask_sight_and_grants_lazily() {
    let row = |reserve, destroyed, combined_alive, attached, reach_in: i64, gap_in: f64, indirect| ShotCandidate {
        reserve, destroyed, combined_alive, attached, reach_in, gap_in, indirect,
    };
    let rows = [
        row(true, false, 0, false, 24, 8.0, false), row(false, true, 1, false, 24, 8.0, false),
        row(false, false, 0, true, 24, 8.0, false), row(false, false, 0, false, 24, 24.0, false),
        row(false, false, 0, false, 24, 24.01, false), row(false, false, 0, false, 24, 12.0, false),
        row(false, false, 0, false, 24, 12.0, false), row(false, false, 0, false, 24, 12.0, true),
    ];
    let (mut sight, mut grant) = (Vec::new(), Vec::new());
    let ok = fallback_shot_eligible(&rows, V36,
        |i| { sight.push(i); i != 5 && i != 6 }, |i| { grant.push(i); i == 6 });
    assert_eq!(ok, vec![false, true, false, true, false, false, true, true]);
    assert_eq!((sight, grant), (vec![1, 3, 5, 6], vec![5, 6]));
    assert_eq!(fallback_shot_eligible(&rows, V36 - 1, |_| false, |_| false),
        vec![false, false, false, false, false, false, false, true]);
    assert!(fallback_shot_eligible(&[], V36, |_| panic!(), |_| panic!()).is_empty());
}
