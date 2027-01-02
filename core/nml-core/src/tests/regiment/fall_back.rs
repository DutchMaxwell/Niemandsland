//! AoF: Regiments: a block falls back as the search weighs it (epoch 277). It turns by 90 degrees at most and walks ahead, so with the
//! enemy right before its front it only turns, which is a Hold.
use super::charge_placed::duel;
use crate::acts::PENDING_EPOCH_FALL_BACK_GOAL as NEW;
use crate::sim::tests::fall_back::{table, walks};
use crate::unit::{ShootProfile, UnitStatic};

#[test]
fn a_block_falls_back_where_the_search_weighs_it() {
    // the enemy stands behind the block (facing 0), or before it (180); the gun reaches him with 4" to spare, or not at all
    for (facing, spare_in, want_in, turned) in [(0.0, None, 6.0, 0.0), (0.0, Some(4.0), 3.75, 0.0), (180.0, None, 0.0, 90.0)] {
        let mut st = duel(10, 5, [0.0, 14.0], facing);
        st.objectives = Vec::new();
        let gap_in = crate::sim::range_gap_in(&st, &st.positions[0], 0, 1);
        let gun = ShootProfile { name: "gun".into(), range: 1, reach_bonus_in: spare_in.map_or(0.0, |s: f64| gap_in + s - 1.0), ..Default::default() };
        let statics = vec![UnitStatic { name: "Block".into(), shoot: vec![gun], ..Default::default() }];
        let before = st.regiment[0].unwrap().facing_rad.to_degrees();
        let e = walks(&st, &statics, &table(&[]), NEW).unwrap();
        let round = e.facing.map(|f| ((f.unwrap() - before + 540.0).rem_euclid(360.0) - 180.0).abs());
        assert!(e.apart < 0.01 && round.iter().all(|r| (r - turned).abs() < 0.1), "facing {facing}, {spare_in:?}: turned {round:.1?}, {e:.2?}");
        assert!(e.table[0].abs() < 0.05 && (e.table[1] - want_in).abs() < 0.05, "facing {facing}, {spare_in:?}: {e:.2?}, want {want_in}");
        assert_eq!(e.held, [want_in == 0.0; 2], "facing {facing}, {spare_in:?}: a block that only turns holds: {e:.2?}");
    }
}
