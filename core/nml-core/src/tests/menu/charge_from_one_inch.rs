//! GF / AoF / GFF / AoFS Core Rules v3.6.1 p. 1, Move: outside a charge a unit keeps 1" to every other unit. A lone model that stands
//! exactly there beside one enemy may still be sent to charge another one. The path check of the menu (`charge_needs_path`) walks
//! with a hair more clearance than the rule asks, so such a model starts inside its ring, never on it.
use super::*;
use crate::mv::step::tests::units_state;
use crate::terrain::{CellParams, PlainTerrain};

/// Is the charge of a lone model struck from the menu? It stands `gap` inches from one enemy, in the direction `deg` from it; the
/// other enemy stands 8" on, `turn` degrees off the line that leads straight away from the first.
fn struck(mm: f64, deg: f64, gap: f64, turn: f64) -> bool {
    let r = mm * 0.0005;
    let table = Terrain::build(&PlainTerrain {
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let step = |from: (f64, f64), by: f64, deg: f64| (from.0 + by * deg.to_radians().cos(), from.1 + by * deg.to_radians().sin());
    let near = (0.05 + 0.0007 * deg, 0.03 - 0.0003 * deg);
    let own = step(near, 2.0 * r + gap * IN2M, deg);
    let far = step(own, 2.0 * r + 8.0 * IN2M, deg + turn);
    let unit = |p: (f64, f64)| vec![[p.0 as f32, 0.0, p.1 as f32]];
    let mut st = units_state(vec![unit(own), unit(near), unit(far)], vec![vec![r]; 3], vec![vec![]; 3]);
    (st.bands[0].rush, st.bands[0].charge) = (12.0, Some(12.0));
    let ix = crate::sim::walled_reach_index_for_state(&st, &table, crate::acts::EPOCH_199_MARK_GRANTS).unwrap();
    charge_path_blocked(&st, &table, &[UnitStatic::default()], &ix, 0, 2)
}

#[test]
fn a_lone_model_one_inch_from_one_enemy_may_charge_another() {
    for mm in [25.0, 32.0, 40.0, 50.0, 60.0, 100.0] {
        for turn in [0.0, 45.0, 90.0] {
            let barred = (0..360).step_by(5).filter(|&deg| struck(mm, deg as f64, 1.0, turn)).count();
            assert_eq!(barred, 0, "{mm} mm, {turn} degrees off the way out");
        }
    }
}
