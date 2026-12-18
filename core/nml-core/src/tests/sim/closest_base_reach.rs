//! Closest-base measuring for the no-dice firing count, Retreating Strike, the closest valid target bonus and
//! Instinctive (GF/AoF Advanced Rulebook v3.6.0 p.5 Measuring Distances): from `EPOCH_159_CLOSEST_BASE_MEASURING`
//! each measures between the closest points of the living bases (`range_gap_in`); older records keep the centres.
//! RED: all four measured centre to centre on both sides of the gate.
use super::*;
use crate::acts::EPOCH_159_CLOSEST_BASE_MEASURING as CLOSEST;
use crate::sim::member_profiles_reach;
use super::retreating_strike::{rs_line, run_rs_direct};

/// Every model of unit `u` stands on a base of radius `r_in` (inches).
fn bases(st: &mut State, u: usize, r_in: f64) {
    Rc::make_mut(&mut st.radii)[u] = vec![r_in * IN2M; st.positions[u].len()];
}

/// The attacker (unit 0) at the origin and two lone enemies: A (unit 2) at `a_in` and B (unit 3, detached from A) at
/// `-b_in`, so they stand on opposite sides; radii in inches, the attacker's own on 0.5" (centre minus base gap).
fn two_enemies(a_in: f64, a_r: f64, b_in: f64, b_r: f64) -> State {
    let mut st = four_unit_line();
    Rc::make_mut(&mut st.attached)[2].clear();
    Rc::make_mut(&mut st.attached_to)[3] = None;
    st.positions = [0.0, 0.0, a_in, -b_in].iter().map(|x| vec![[x * IN2M, 0.0, 0.0]]).collect();
    for (u, r) in [(0, 0.5), (1, 0.5), (2, a_r), (3, b_r)] {
        bases(&mut st, u, r);
    }
    st
}

/// The attacks the no-dice volley counts for a two-model squad (one 18" attack each, 0.5" bases) whose models stand
/// `xs` inches from the one-model target at the origin (0.5" base).
fn no_dice_attacks(xs: &[f64], epoch: u32) -> Vec<i64> {
    let mut st = four_unit_line();
    let r = &*st.roster;
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile: vec![0, 1, 2, 3] });
    let gun = ShootProfile { name: "Gun".into(), attacks: 2, count: 2, range: 18, ..Default::default() };
    let mut statics = vec![UnitStatic::default(); 4];
    statics[0] = UnitStatic { name: "squad".into(), model_count: 2, shoot: vec![gun], ..Default::default() };
    st.alive[0] = 2;
    st.positions[0] = xs.iter().map(|x| [x * IN2M, 0.0, 0.0]).collect();
    st.positions[1] = vec![[-500.0 * IN2M, 0.0, 0.0]];
    st.positions[2] = vec![[0.0, 0.0, 0.0]];
    st.positions[3] = vec![[500.0 * IN2M, 0.0, 0.0]];
    for u in 0..4 {
        bases(&mut st, u, 0.5);
    }
    let seams = Seams { fire_in_range_only: true, rules_epoch: epoch, ..Seams::default() };
    let d = crate::geom::dist_in(&st.positions[0], &st.positions[2]);
    let mut sc = Scratch::default();
    member_profiles_reach(&statics, &st, 0, 2, d, seams, &mut sc);
    sc.attacks.clone()
}

/// Spec "Individual shooters in no-dice resolution": models 17.5" and 18.6" from the target by centre (16.5" and 17.6"
/// by base) both fire their 18" attack from the epoch; the epoch below keeps the centre and counts one. A gap just
/// inside 18" (17.95") is in reach, one just beyond (18.05") is not (an exact 18" is not representable in f32 metres).
#[test]
fn both_shooters_within_reach_by_base_count_in_the_no_dice_volley_from_epoch_159() {
    assert_eq!(no_dice_attacks(&[17.5, 18.6], CLOSEST), [2], "16.5\" and 17.6\" by base are both inside 18\"");
    assert_eq!(no_dice_attacks(&[17.5, 18.6], CLOSEST - 1), [1], "older records keep the 18.6\" centre");
    assert_eq!(no_dice_attacks(&[17.5, 18.95], CLOSEST), [2], "a 17.95\" gap is in reach");
    assert_eq!(no_dice_attacks(&[17.5, 19.05], CLOSEST), [1], "an 18.05\" gap exceeds the reach");
}

/// Spec "Retreating Strike": A 4.2" away by centre (3.2" by base) and B on the other side 5" away by centre (2.5" by
/// base, a 2" radius). From the epoch the strike picks B and passes its 3" reach; the epoch below picks A by centre and
/// A's 3.2" gap fails the reach, so nothing strikes.
#[test]
fn retreating_strike_picks_the_nearest_enemy_by_base_from_epoch_159() {
    let run = |epoch: u32| {
        let (mut st, statics) = rs_line(epoch, &["Retreating Strike(3)"]);
        Rc::make_mut(&mut st.attached)[2].clear();
        Rc::make_mut(&mut st.attached_to)[3] = None;
        st.positions[0] = vec![[0.0, 0.0, 0.0]];
        st.positions[2] = vec![[4.2 * IN2M, 0.0, 0.0]];
        st.positions[3] = vec![[-5.0 * IN2M, 0.0, 0.0]];
        (st.alive[2], st.alive[3]) = (1, 1);
        (st.wounds[2], st.wounds[3]) = (vec![1], vec![1]);
        for (u, r) in [(0, 0.5), (1, 0.5), (2, 0.5), (3, 2.0)] {
            bases(&mut st, u, r);
        }
        run_rs_direct(&st, &statics, epoch).log
    };
    let on = run(CLOSEST);
    assert!(on.len() == 1 && on[0].ends_with("on bh (no save)"), "B at 2.5\" by base takes the strike: {on:?}");
    assert!(run(CLOSEST - 1).is_empty(), "older records pick A by centre, 3.2\" is out of reach");
}

/// Spec "Closest valid target bonus": A 8" by centre and 5" by base (a 2.5" radius), B 7" by centre and 5.5" by base.
/// From the epoch A is the closest valid target and B is not; the epoch below keeps the centres and reverses it.
#[test]
fn the_closest_valid_target_is_judged_by_base_from_epoch_159() {
    let st = two_enemies(8.0, 2.5, 7.0, 0.5);
    let closest = |ti: usize, epoch: u32| closest_valid_target(&st, 0, ti, epoch, |_| true);
    assert!(closest(2, CLOSEST), "A at 5\" by base is the closest valid target");
    assert!(!closest(3, CLOSEST), "B at 6\" by base is not");
    assert!(!closest(2, CLOSEST - 1), "older records: B is nearer by centre");
    assert!(closest(3, CLOSEST - 1), "older records: B is the closest by centre");
}

/// Spec "Instinctive": the same A and B; attacking A earns the hit bonus from the epoch, attacking B does not, and the
/// epoch below keeps the centres.
#[test]
fn instinctive_judges_the_closest_enemy_by_base_from_epoch_159() {
    let st = two_enemies(8.0, 2.5, 7.0, 0.5);
    assert!(instinctive_applies(&st, 0, 2, CLOSEST), "A at 5\" by base is the closest enemy");
    assert!(!instinctive_applies(&st, 0, 3, CLOSEST), "B at 6\" by base is not");
    assert!(!instinctive_applies(&st, 0, 2, CLOSEST - 1), "older records: B is nearer by centre");
}

/// The half-inch tie band stays: from the epoch a rival less than 0.5" nearer by base leaves both bonuses standing, one
/// more than 0.5" nearer takes them away.
#[test]
fn the_half_inch_tie_band_stays_on_the_base_gap() {
    // A 5" by base (2.5" radius at 8"), B 5.4" by base (0.5" bases at 6.4"): B stays the closest within the band.
    let band = two_enemies(8.0, 2.5, 6.4, 0.5);
    assert!(closest_valid_target(&band, 0, 3, CLOSEST, |_| true), "0.4\" nearer is inside the band");
    assert!(instinctive_applies(&band, 0, 3, CLOSEST), "0.4\" nearer is inside the band");
    // B 5.6" by base: A is 0.6" nearer, outside the band.
    let out = two_enemies(8.0, 2.5, 6.6, 0.5);
    assert!(!closest_valid_target(&out, 0, 3, CLOSEST, |_| true), "0.6\" nearer is outside the band");
    assert!(!instinctive_applies(&out, 0, 3, CLOSEST), "0.6\" nearer is outside the band");
}

#[test]
fn closest_base_measuring_is_live_from_epoch_159_and_centre_at_158() {
    let st = two_enemies(8.0, 2.5, 7.0, 0.5);
    let live = crate::acts::CURRENT_RULES_EPOCH;
    assert!(!closest_valid_target(&st, 0, 2, 158, |_| true), "158 uses centres");
    assert!(closest_valid_target(&st, 0, 2, 159, |_| true), "159 uses closest bases");
    assert!(closest_valid_target(&st, 0, 2, live, |_| true), "live epoch ({live}) must use closest bases");
}
