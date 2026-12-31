//! A charge whose free way is barred, from `EPOCH_199_MARK_GRANTS` (GF / AoF 3.6.1 Charge Moves, Dangerous and Difficult Terrain).
//!
//! The planner led a charge round Dangerous and Difficult ground and never through it, so a unit behind a belt of such ground
//! could not charge at all. Now a free way still comes first; only when none reaches the target the charge goes through:
//! Difficult ground within its 6" cap, Dangerous ground with the one test of the unit.

use super::charge_finished_landing_199::{board, declared, played, scene, R_IN};
use super::*;
use crate::acts::{EPOCH_199_MARK_GRANTS as LIVE, PENDING_EPOCH_DIFFICULT_CHARGE_CONTACT as HELD};
use crate::mv::step::MoveRules;
use crate::terrain::{CellParams, Obb, PlainTerrain, Terrain, CONTAINER, DANGEROUS, FOREST, RUINS};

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

/// A ruin counts as Dangerous on a way of over 6" and is priced so: the plan led round it, past a container, and fell short.
#[test]
fn a_ruin_before_the_target_is_charged_through() {
    let t = board(&[[15, 15, RUINS], [16, 15, RUINS], [14, 15, CONTAINER]]);
    assert_eq!([LIVE - 1, LIVE].map(|e| declared(&[[0.0, 0.0]], [0.0, 9.25], &t, e)), [false, true]);
    assert!(played(&[[0.0, 0.0]], [0.0, 9.25], &t, LIVE).iter().all(|a| a.0 == [1] && (a.1 || a.2)));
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

/// The same for a free-placed piece: 16" long, turned to lie across the way.
#[test]
fn a_turned_piece_across_the_way_is_within_reach() {
    let lying = |yaw: f64| Terrain::build(&PlainTerrain {
        sandbox: vec![Obb { c: [0.0, 0.0], he: [8.0 * IN2M, 0.25 * IN2M], yaw, kind: DANGEROUS, slabs: Vec::new() }],
        cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let at = |x: f64| [(x * IN2M) as f32, 0.0, (7.5 * IN2M) as f32];
    let (kind, r) = (crate::terrain::is_dangerous, R_IN * IN2M);
    let seen = |yaw: f64| {
        let t = lying(yaw);
        (t.way_crosses(at(-3.0), at(1.74), r, kind), t.within_reach(&[at(-3.0)], &[at(3.0)], 4.8 * IN2M, [r, r], kind))
    };
    assert_eq!([std::f64::consts::FRAC_PI_2, 0.0].map(seen), [(true, true), (false, false)]);
}

/// One cell before the target: the first model dies in it, the others landed short of contact and get there from their own starts.
#[test]
fn a_survivor_that_landed_short_closes_in_after_the_loss() {
    let acts = played(&[[0.0, 0.0], [-1.3, 0.0], [-2.6, 0.0]], [3.0, 11.75], &board(&[[15, 18, DANGEROUS]]), LIVE);
    assert!(acts.iter().filter(|a| a.1).count() > 5, "seeds with a loss");
    for (tests, _, fought, log) in acts { assert!(tests == [3] && fought, "{log:?}"); }
}

/// The first model starts 11.9" from the target, the second 12.2": when the first dies on the way, the second has neither its
/// distance nor a second way from where it landed, and the charge falls short.
#[test]
fn a_survivor_out_of_its_own_reach_falls_short() {
    let t = board(&belt(3, 26, DANGEROUS));
    let acts = played(&[[0.0, 0.0], [-1.3, 0.0]], [3.0, 12.8], &t, LIVE);
    assert!([true, false].iter().all(|l| acts.iter().filter(|a| a.1 == *l).count() > 5), "seeds with and without a loss");
    for (tests, lost, fought, log) in acts { assert!(tests == [2] && fought != lost, "{log:?}"); }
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

/// One charge act per seed: how many models the way cost, whether the target fell (it always does once it is fought, so nobody moves
/// afterwards), and how far the furthest survivor got from its start. `strider` has the rule Strider.
fn charges(a: &[[f64; 2]], b: [f64; 2], t: &Terrain, epoch: u32, strider: bool) -> Vec<(usize, bool, f64)> {
    let (mut st, mut statics) = scene(a, b);
    if strider {
        let mut list = st.profiles.list.clone();
        list[st.roster.profile[0]].special_rules.push("Strider".into());
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        st.charge_no_difficult[0] = true;
    }
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    statics[1].melee.clear();
    statics[0].melee.iter_mut().for_each(|w| w.attacks = 60);
    let action = Action { kind: CHARGE, unit: "a".into(), dest: None, shoot: None, charge: Some("b".into()), patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { movement: true, hero_attach: true, rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    (0..40).map(|seed| {
        let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, t, seams, &mut crate::rng::GodotRng::new(seed), &mut Tray::seeded(seed)).expect("the act");
        let lost = a.len() - after.positions[0].len();
        let far = after.positions[0].iter().zip(&a[lost..]).map(|(p, from)| (p[0] / IN2M - from[0]).hypot(p[2] / IN2M - from[1])).fold(0.0, f64::max);
        (lost, after.alive[1] == 0, far)
    }).collect()
}

/// Difficult ground that one model enters holds every model of the charge to 6" (GF / AoF Core Rules v3.6.1 p. 1, Terrain), the ones that
/// walk round it too. Strider is held by nothing.
#[test]
fn difficult_ground_holds_every_model_of_a_charge() {
    let t = board(&[[15, 15, DANGEROUS], [15, 17, FOREST]]);
    for (epoch, strider) in [(HELD - 1, false), (HELD, false), (HELD, true), (254, false), (254, true)] {
        let whole: Vec<_> = charges(&[[0.0, 0.0], [-1.3, 0.0], [-2.6, 0.0]], [2.2, 6.3], &t, epoch, strider).into_iter().filter(|a| a.0 == 0).collect();
        assert!(whole.len() > 5 && whole.iter().all(|a| a.1), "the target is reached: {whole:?}");
        assert!(whole.iter().all(|a| (a.2 <= 6.001) == (epoch >= HELD && !strider)), "{epoch}, Strider {strider}: {whole:?}");
    }
}

/// The unit charges past the corner of a wood and is held to 6" by it; the first model falls on the way, then the second. Those who are left
/// go on from their own starts, held by the same wood: two still reach the target, the last one alone is too far off.
#[test]
fn after_a_loss_difficult_ground_still_holds_the_survivors() {
    let t = board(&[[15, 16, FOREST], [15, 15, DANGEROUS]]);
    for (epoch, strider) in [(HELD - 1, false), (HELD, false), (HELD, true), (254, false), (254, true)] {
        let held = epoch >= HELD && !strider;
        let acts = charges(&[[0.3, 1.0], [-0.35, -0.35], [0.3, -1.7]], [-2.1, 6.2], &t, epoch, strider);
        for (lost, reached) in [(1, true), (2, !held)] {
            let left: Vec<_> = acts.iter().filter(|a| a.0 == lost).collect();
            assert!(!left.is_empty(), "a seed with {lost} lost");
            assert!(left.iter().all(|a| a.1 == reached && (a.2 <= 6.001) == held), "{epoch}, Strider {strider}, {lost} lost: {left:?}");
        }
    }
}
