use super::joined_charge_offer::{board, offered_over};
use super::lent_moves::open_ground;
use super::*;
use crate::mods::SpeedDebuff;
use crate::mv::close_route::Toll;

const EPOCH: u32 = 249;

fn line(gap: f64, slot: usize) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = board(&[], &[], 0, gap, EPOCH);
    st.command_epoch = EPOCH;
    st.positions[0][1] = [-2.4 * IN2M, 0., -1.1 * IN2M];
    st.positions[1][0] = [-2.4 * IN2M, 0., 1.1 * IN2M];
    assert!(!crate::menu::starts_incoherent(&st, &open_ground(), 0, EPOCH));
    st.mark_speed_debuff(0, SpeedDebuff(slot, slot as i64 + 1));
    (st, statics)
}

#[test]
fn the_front_model_cannot_borrow_the_rear_models_charge() {
    let (st, statics) = line(10., 0);
    assert!(!offered_over(&open_ground(), false, &st, &statics, EPOCH));
}

#[test]
fn the_table_checks_each_gap_against_its_own_models_distance() {
    let (st, _) = line(10., 0);
    let clauses = crate::gate::charge_clauses(&st, &open_ground(), 0, 2, 12., 10.,
        geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), EPOCH);
    assert!(clauses.out_of_band);
}

#[test]
fn reversing_the_mark_rechecks_contact_on_the_same_board() {
    // Only the front model can cross the nine inches. The Slow Hero keeps both bases in formation.
    let (mut st, statics) = board(&[], &["Slow"], 0, 9., EPOCH);
    st.command_epoch = EPOCH;
    st.positions[0][1] = [-3.1 * IN2M, 0., 0.];
    st.positions[1][0] = [-1.05 * IN2M, 0., 1.74 * IN2M];
    assert!(!crate::menu::starts_incoherent(&st, &open_ground(), 0, EPOCH));
    let t = open_ground();
    for slot in [1, 0, 1] {
        let mut st = st.clone();
        st.mark_speed_debuff(0, SpeedDebuff(slot, slot as i64 + 1));
        let band = crate::gate::planned_charge(&st, &statics, Some(&t), 0, 2, EPOCH);
        assert_eq!(crate::menu::charge_executes_at(&st, &t, &statics, 0, 2, EPOCH), slot == 1,
            "{band:?} {:?}", crate::mv::step::MoveRules { rules_epoch: EPOCH }.charge_reach(&st, &t, 0, 2, &band, true));
        assert_eq!(super::joined_charge::charged(&st, &statics, EPOCH).1, slot == 1);
        assert_eq!(st.speed_debuff[0].len(), 1);
    }
}

#[test]
fn close_in_respects_the_spent_models_own_origin() {
    let (mut st, _) = line(10., 0);
    let mut origin = st.positions[0].clone();
    origin.extend_from_slice(&st.positions[1]);
    for p in st.positions[..2].iter_mut().flatten() { p[0] += 8. * IN2M; }
    let close = |s: &State| crate::mv::close_in::table_charge_close_in(s, &open_ground(), 0, 2, &origin, 12., Toll::Free, EPOCH).unwrap().1;
    assert_eq!(close(&st).positions[0][0], st.positions[0][0]);
    st.speed_debuff[0].clear();
    assert!(close(&st).positions[0][0][0] > st.positions[0][0][0]);
}

#[test]
fn the_cached_path_distinguishes_the_model_and_the_allowance() {
    use crate::mv::plain_memo;
    let _guard = crate::mv::step::tests::KNOB_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let (mut st, _) = line(10., 0);
    let board = open_ground();
    plain_memo::begin_game();
    for (slot, inches) in [(0, 4.), (1, 4.), (1, 6.), (0, 4.)] {
        st.speed_debuff[0].clear();
        st.mark_speed_debuff(0, SpeedDebuff(slot, slot as i64 + 1));
        let _ = plain_memo::run(EPOCH, &st, &board, 0, [0.; 3], 6., true, true, crate::mv::FAST_PLANNER_GUARD, &[inches, 6., 6.], || None);
    }
    let counts = plain_memo::stats();
    plain_memo::disarm();
    assert_eq!(counts, (4, 1));
}

#[test]
fn the_unmarked_neighbour_can_make_contact_instead() {
    let (mut st, statics) = board(&[], &["Slow"], 0, 9., EPOCH);
    st.command_epoch = EPOCH;
    assert!(!crate::menu::starts_incoherent(&st, &open_ground(), 0, EPOCH));
    st.mark_speed_debuff(0, SpeedDebuff(0, 1));
    assert!(offered_over(&open_ground(), false, &st, &statics, EPOCH));
    let mut action = buff_action(None);
    (action.kind, action.charge) = (CHARGE, Some("b".into()));
    let mut tray = Tray::supplied_with(Vec::new(), true);
    let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &open_ground(), super::joined_allowance::seams(EPOCH),
        &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    assert!(!shot.rolls.is_empty());
    assert!(after.speed_debuff[0].is_empty());
    assert_eq!(tray.all_lines().iter().filter(|l| l.rule == "speed_debuff").count(), 1);
    let a = st.positions[0][0];
    let b = after.positions[0][0];
    assert!((b[0] - a[0]).hypot(b[2] - a[2]) / IN2M <= 8.01);
}

#[test]
fn versatile_reach_checks_who_can_actually_get_there() {
    let (st, mut statics) = line(9.8, 0);
    statics[0].versatile_reach_charge_in = Some(2.);
    assert_eq!(crate::activation::charge_vs(&statics, &st, 0, 2, 12., EPOCH).versatile, 2.);
    assert!(offered_over(&open_ground(), false, &st, &statics, EPOCH));
    assert!(super::joined_charge::charged(&st, &statics, EPOCH).1);
}

#[test]
fn shrouding_keeps_the_front_models_minimum_distance() {
    let (mut st, statics) = line(5.9, 0);
    st.shroud[2] = Some([4., 6.]);
    let vs = crate::activation::charge_vs(&statics, &st, 0, 2, 12., EPOCH);
    assert_eq!((vs.charge, vs.charge_band), (8., 6.));
    assert!((vs.gap.unwrap() - 5.9).abs() < 0.001);
    assert!(valid_charge_target(&st, &statics, Some(&open_ground()), 0, 2));
}
