//! AoF: Regiments: a block falls back as the search weighs it (epoch 277). It turns by 90 degrees at most and walks ahead, so with the
//! enemy right before its front it only turns.
use super::charge_placed::duel;
use crate::acts::PENDING_EPOCH_FALL_BACK_GOAL as NEW;
use crate::sim::tests::fall_back::{table, walks};
use crate::unit::{ShootProfile, UnitStatic};

#[test]
fn a_block_falls_back_where_the_search_weighs_it() {
    // the enemy stands behind the block (facing 0), or before it (180); the gun reaches him with 4" to spare, or not at all
    for (facing, spare_in, want_in) in [(0.0, None, 6.0), (0.0, Some(4.0), 3.75), (180.0, None, 0.0)] {
        let mut st = duel(10, 5, [0.0, 14.0], facing);
        st.objectives = Vec::new();
        let [a, b] = [0, 1].map(|u| crate::geom::centre(&st.positions[u]));
        let gap_in = f64::from(crate::geom::length(crate::geom::sub(a, b))) / crate::IN2M;
        let gun = ShootProfile { name: "gun".into(), range: 1, reach_bonus_in: spare_in.map_or(0.0, |s: f64| gap_in + s - 1.0), ..Default::default() };
        let statics = vec![UnitStatic { name: "Block".into(), shoot: vec![gun], ..Default::default() }];
        let (search, walk, apart) = walks(&st, &statics, &table(&[]), NEW).unwrap();
        assert!(apart < 0.01, "facing {facing}, {spare_in:?}: search {search:.2?}, table {walk:.2?}, {apart:.2} apart");
        assert!(walk[0].abs() < 0.05 && (walk[1] - want_in).abs() < 0.05, "facing {facing}, {spare_in:?}: {walk:.2?}, want {want_in}");
    }
}
