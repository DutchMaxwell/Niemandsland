//! A charge whose free way is barred, from `EPOCH_199_MARK_GRANTS` (GF / AoF 3.6.1 Charge Moves, Dangerous and Difficult Terrain).
//!
//! The planner led a charge round Dangerous and Difficult ground and never through it, so a unit behind a belt of such ground
//! could not charge at all. Now a free way still comes first; only when none reaches the target the charge goes through:
//! Difficult ground within its 6" cap, Dangerous ground with the one test of the unit.

use super::charge_finished_landing_199::{board, declared, played, scene, R_IN};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;
use crate::mv::step::MoveRules;
use crate::terrain::{DANGEROUS, FOREST};

/// Three models abreast before the target, `gap` inches of open ground between the nearest bases.
const LINE: [[f64; 2]; 3] = [[-1.3, 0.0], [0.0, 0.0], [1.3, 0.0]];
fn target(gap: f64) -> [f64; 2] { [0.0, gap + 1.26] }

/// Cells of `kind` in the row z 3" to 6", from the cell `from` to the cell `to` (cell 15 is x 0" to 3").
fn belt(from: i32, to: i32, kind: i32) -> Vec<[i32; 3]> { (from..=to).map(|cx| [cx, 16, kind]).collect() }

#[test]
fn a_belt_of_dangerous_ground_is_charged_through_with_one_test() {
    let t = board(&belt(3, 26, DANGEROUS));
    assert_eq!([LIVE - 1, LIVE].map(|e| declared(&LINE, target(9.0), &t, e)), [false, true]);
    let acts = played(&LINE, target(9.0), &t, LIVE);
    assert!(acts.iter().any(|a| !a.1), "seeds without a loss");
    for (tests, lost, fought, log) in acts { assert!(tests == [3] && (lost || fought), "{log:?}"); }
}

/// Round one cell, through a whole belt: the centre of the base keeps out of the ground while a way round reaches the target.
#[test]
fn a_way_round_comes_first() {
    let st = scene(&[[1.0, 0.0]], [1.0, 9.0]).0;
    let through = |cells: &[[i32; 3]]| {
        let t = board(cells);
        let land = MoveRules { rules_epoch: LIVE }.charge_move_direct(&st, &t, 0, 1, 12.0, true, true, crate::mv::FAST_PLANNER_GUARD).expect("a board");
        land.trails.iter().any(|w| crate::mv::step::leg_crosses(w, 0.0, &t, crate::terrain::is_dangerous, LIVE))
    };
    assert_eq!([belt(15, 15, DANGEROUS), belt(3, 26, DANGEROUS)].map(|c| through(&c)), [false, true]);
}

#[test]
fn difficult_ground_is_charged_through_within_six_inches_only() {
    let t = board(&belt(3, 26, FOREST).iter().map(|c| [c[0], 15, c[2]]).collect::<Vec<_>>());
    let far = |gap: f64, e: u32| declared(&[[0.0, -1.0]], [0.0, gap + 0.26], &t, e);
    assert_eq!([LIVE - 1, LIVE].map(|e| far(5.5, e)), [true, true], "a straight way was found before");
    assert_eq!([LIVE - 1, LIVE].map(|e| far(6.5, e)), [false, false]);
    // Past the corner of one cell there is a way round, too long for the 6": only the way through it reaches the target.
    let corner = board(&[[15, 15, FOREST]]);
    assert_eq!([LIVE - 1, LIVE].map(|e| declared(&[[0.0, 0.0]], [4.5, 4.5], &corner, e)), [false, true]);
}

/// The first model dies on the way. The others are placed from their own starts, across the belt too, for the unit has taken its
/// test: none of them touches the target yet, the next one stands 11.3" away, and the charge is fought.
#[test]
fn after_a_loss_the_survivors_reach_the_target_from_their_own_starts() {
    let t = board(&belt(3, 26, DANGEROUS));
    let acts = played(&[[0.2, 0.0], [-1.1, 0.0], [-2.4, 0.0]], [1.5, 12.3], &t, LIVE);
    assert!(acts.iter().filter(|a| a.1).count() > 5, "seeds with a loss");
    for (tests, _, fought, log) in acts { assert!(tests == [3] && fought, "{log:?}"); }
}

/// One Difficult cell and one Dangerous cell behind it: opening one kind alone still leads round the other. The way through both
/// keeps the 6" and takes the test.
#[test]
fn a_charge_goes_through_both_kinds_when_it_must() {
    let t = board(&[[15, 15, FOREST], [15, 16, DANGEROUS]]);
    assert_eq!([LIVE - 1, LIVE].map(|e| declared(&[[0.0, 0.0]], [2.0, 6.5], &t, e)), [false, true]);
    assert!(played(&[[0.0, 0.0]], [2.0, 6.5], &t, LIVE).iter().all(|a| a.0 == [1] && (a.1 || a.2)));
}

/// A plan through the ground is saved only when no way can touch it: the no of `within_reach` holds for the edge of a large base.
#[test]
fn a_base_that_brushes_the_ground_on_its_way_is_within_reach() {
    let t = board(&[[15, 15, DANGEROUS]]);
    let at = |x: f64, z: f64| [(x * IN2M) as f32, 0.0, (z * IN2M) as f32];
    let kind = crate::terrain::is_dangerous;
    let near = |z: f64| t.within_reach(&[at(-1.5, z)], &[at(9.03, z)], 5.95 * IN2M, [4.0 * IN2M, R_IN * IN2M], kind);
    assert!(t.way_crosses(at(-1.5, 6.9), at(4.4, 6.9), 4.0 * IN2M, kind), "the base brushes the cell");
    assert_eq!([6.9, 12.0].map(near), [true, false]);
}

/// Below `EPOCH_199_MARK_GRANTS` a test the unit owes opens no Dangerous ground to the close-in: the first of the three left standing
/// stops before the cell, as every recorded game has it. From 199 on the survivors of a loss may cross it.
#[test]
fn below_199_a_test_opens_no_dangerous_ground_to_the_close_in() {
    let (t, a) = (board(&[[15, 18, DANGEROUS]]), [-1.3, 0.0, 1.3, 2.6, 3.9].map(|x| [x, 0.0]));
    for (epoch, ends) in [(LIVE - 1, [[-1.07, 8.82], [-0.79, 10.5], [1.29, 7.68]]), (113, [[-1.26, 8.32], [-0.79, 10.5], [0.64, 7.4]])] {
        let (st, statics) = scene(&a, [0.0, 9.5]);
        let action = Action { kind: CHARGE, unit: "a".into(), dest: None, shoot: None, charge: Some("b".into()), patient: false,
            split: None, traced: None, teleport: None };
        let seams = Seams { movement: true, hero_attach: true, rules_epoch: epoch, tray_exact: true, ..Seams::default() };
        let (now, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &t, seams, &mut crate::rng::GodotRng::new(1),
            &mut Tray::seeded(1)).expect("the act");
        assert!(shot.rolls[0].target == DANGEROUS_TARGET && shot.rolls[0].count == 5, "the landing owes the test");
        let got: Vec<[f64; 2]> = now.positions[0].iter().map(|p| [p[0] / IN2M, p[2] / IN2M]).collect();
        assert!(got.len() == 3 && got.iter().zip(&ends).all(|(g, e)| (g[0] - e[0]).hypot(g[1] - e[1]) < 0.02), "{epoch}: {got:?}");
    }
}

/// Judged only: the way through the belt keeps to the band.
#[test]
fn the_way_through_is_within_the_band() {
    let t = board(&belt(3, 26, DANGEROUS));
    let reach = |gap: f64| MoveRules { rules_epoch: LIVE }.charge_reach(&scene(&LINE, target(gap)).0, &t, 0, 1, 12.0, true).expect("a board").reaches;
    assert_eq!([11.8, 12.3].map(reach), [true, false]);
}
