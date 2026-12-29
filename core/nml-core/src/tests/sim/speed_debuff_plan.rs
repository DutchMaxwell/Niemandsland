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
    let (st, statics) = line(10., 0);
    let band = crate::gate::planned_charge(&st, &statics, None, 0, 2, EPOCH);
    assert!(crate::gate::charge_clauses(&st, &open_ground(), 0, 2, &band, 10.,
        geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), EPOCH).out_of_band);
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
    let (mut st, statics) = line(10., 0);
    let band = crate::gate::planned_charge(&st, &statics, None, 0, 2, EPOCH);
    let mut origin = st.positions[0].clone();
    origin.extend_from_slice(&st.positions[1]);
    for p in st.positions[..2].iter_mut().flatten() { p[0] += 8. * IN2M; }
    let close = |s: &State, band: crate::mv::charge_band::ChargeBand| crate::mv::close_in::table_charge_close_in(s, &open_ground(), 0, 2, &origin, band, Toll::Free, EPOCH).unwrap().1;
    assert_eq!(close(&st, band).positions[0][0], st.positions[0][0]);
    st.speed_debuff[0].clear();
    assert!(close(&st, 12.0.into()).positions[0][0][0] > st.positions[0][0][0]);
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
    let limits: Vec<_> = vs.models.iter().map(|p| p.1).collect();
    let band = crate::mv::charge_band::ChargeBand::from_models(&st, 0, &limits).unwrap();
    assert_eq!(band.models, vs.models);
    assert_eq!(band.own, vs.own);
    assert!(crate::mv::charge_band::ChargeBand::from_models(&st, 0, &limits[..1]).is_none());
    assert!(crate::mv::step::MoveRules { rules_epoch: EPOCH }.charge_reach(&st, &open_ground(), 0, 2, &band, true).unwrap().reaches);
    assert_eq!(band.models[0].1, 6.);
    let clauses = crate::gate::charge_clauses(&st, &open_ground(), 0, 2, &band, 5.9,
        geom::centre(&st.positions[0]), geom::centre(&st.positions[2]), EPOCH);
    assert!(!clauses.out_of_band);
}

#[test]
fn versatile_reach_pays_for_the_shrouded_gap() {
    let (mut st, mut statics) = line(7.8, 0);
    statics[0].versatile_reach_charge_in = Some(2.);
    st.shroud[2] = Some([2., 6.]);
    assert_eq!(crate::activation::charge_vs(&statics, &st, 0, 2, 12., EPOCH).versatile, 2.);
    assert!(offered_over(&open_ground(), false, &st, &statics, EPOCH));
    assert!(super::joined_charge::charged(&st, &statics, EPOCH).1);
}

#[test]
fn difficult_ground_caps_each_base_separately() {
    let (mut st, statics) = board(&["Slow"], &["Slow"], 0, 5.5, EPOCH);
    st.command_epoch = EPOCH;
    st.mark_speed_debuff(0, SpeedDebuff(1, 2));
    let t = super::joined_charge::wood(0, 12);
    assert!(offered_over(&t, true, &st, &statics, EPOCH));
    assert!(super::joined_charge::charged_over(&t, &st, &statics, EPOCH).1);
}

#[test]
fn a_displaced_survivor_gets_the_lower_limit() {
    let (mut st, statics) = line(7., 1);
    let mut band = crate::gate::planned_charge(&st, &statics, None, 0, 2, EPOCH);
    st.positions[0].remove(0);
    band.survivors(&st, 0, std::iter::empty());
    assert_eq!(band.each(&st, 0)[0], 8.);
}

#[test]
fn the_second_base_keeps_its_own_charge_after_the_first_falls_to_a_volley() {
    for slot in [0, 1] {
        let (st, mut statics) = line(7., slot);
        let t = open_ground();
        let mr = crate::mv::step::MoveRules { rules_epoch: EPOCH };
        let planned = crate::gate::planned_charge(&st, &statics, Some(&t), 0, 2, EPOCH);
        let land = mr.charge_move_direct(&st, &t, 0, 2, &planned, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        let mut landed = st.clone();
        land.place(&mut landed);
        let mut band = land.band();
        landed.speed_debuff[0].clear();
        statics[2].shoot = vec![gun("Rifle", 1, 24)];
        statics[0].ctx.defense = 6;
        let mut action = buff_action(Some("a"));
        action.unit = "b".into();
        let (mut after, _) = resolve_stochastic_tray_on_board(&statics, &landed, &action, &t, super::joined_allowance::seams(EPOCH),
            &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![vec![6],vec![1]], true)).unwrap();
        assert_eq!(after.positions[0], vec![landed.positions[0][1]]);
        let from = land.origins_left(&st, &after, 0).unwrap();
        band.survivors(&after, 0, land.landed());
        let budgets = band.each(&after, 0);
        assert_eq!(budgets[0], if slot == 0 { 12. } else { 8. });
        mr.charge_close_in_from(&mut after, &t, 0, 2, from, budgets, band.far_in, true, Toll::Free);
        let gap = |u: usize| geom::edge_gap_in(&after.positions[u], &after.radii[u], &after.positions[2], &after.radii[2], DEFAULT_BASE_RADIUS_M);
        assert!(gap(1).abs() < 0.05, "the Hero reaches the target");
        if slot == 0 { assert!(gap(0).abs() < 0.05, "the unmarked survivor closes"); }
        else { assert!(gap(0) > 1., "the marked survivor stays short"); }
    }
}

#[test]
fn carried_difficult_caps_the_unmarked_base_even_on_open_ground() {
    let (mut st, statics) = board(&["Slow"], &["Slow"], 0, 6.5, EPOCH);
    st.command_epoch = EPOCH;
    st.mark_speed_debuff(0, SpeedDebuff(1, 2));
    st.buffs[0].push(super::v361_buff_grants::grant("Difficult Terrain"));
    let t = open_ground();
    let mr = crate::mv::step::MoveRules { rules_epoch: EPOCH };
    let vs = crate::activation::charge_vs(&statics, &st, 0, 2, 8., EPOCH);
    let limits: Vec<_> = vs.models.iter().map(|p| p.1).collect();
    let planned = crate::mv::charge_band::ChargeBand::from_models(&st, 0, &limits).unwrap();
    let land = mr.charge_move_direct(&st, &t, 0, 2, &planned, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    assert_eq!(land.band().each(&st, 0), [6., 4., 6.]);
    assert!(!mr.charge_reaches_contact(&st, &t, 0, 2, &planned, true));
}

#[test]
fn a_survivor_without_a_start_cannot_spend_the_fallen_models_inches() {
    for attached in [false, true] {
        let (mut st, statics) = board(&[], &[], 0, 6.1, EPOCH);
        st.command_epoch = EPOCH;
        if !attached {
            Rc::make_mut(&mut st.attached)[0].clear();
            Rc::make_mut(&mut st.attached_to)[1] = None;
        }
        st.mark_speed_debuff(0, SpeedDebuff(1, 2));
        st.buffs[0].push(super::v361_buff_grants::grant("Dangerous Terrain"));
        let t = open_ground();
        let mut action = buff_action(None);
        (action.kind, action.charge) = (CHARGE, Some("b".into()));
        // Only the squad moves. A joined Hero has a limit but no landing.
        let mut seams = super::joined_allowance::seams(EPOCH);
        seams.hero_attach = false;
        seams.charge_direct = true;
        let mr = crate::mv::step::MoveRules { rules_epoch: EPOCH };
        let planned = crate::gate::planned_charge(&st, &statics, Some(&t), 0, 2, EPOCH);
        let land = mr.charge_move_direct(&st, &t, 0, 2, &planned, false, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
        assert_eq!(land.end.len(), 2);
        assert_eq!(land.band().models.len(), if attached { 3 } else { 2 });
        let end = geom::to_f64(land.end[1]);
        let gap = (end[0] - st.positions[2][0][0]).hypot(end[2]) / IN2M - 2.;
        assert!(gap > BASE_CONTACT_EPSILON_IN && gap < MELEE_ENGAGE_IN);
        // The first dies on the way. The second spent all eight inches, so cannot snap into contact.
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &t, seams,
            &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![vec![1, 6]], true)).unwrap();
        assert_eq!(after.positions[0], vec![end]);
        assert_eq!(after.positions[1], st.positions[1]);
        assert_eq!(shot.rolls.len(), 1, "only the Dangerous Terrain test");
    }
}

#[test]
fn carried_difficult_caps_a_shrouded_charge_with_only_member_limits() {
    let (mut st, statics) = board(&[], &["Slow"], 0, 6.5, EPOCH);
    st.command_epoch = EPOCH;
    st.shroud[2] = Some([2., 6.]);
    st.buffs[0].push(super::v361_buff_grants::grant("Difficult Terrain"));
    let t = open_ground();
    let vs = crate::activation::charge_vs(&statics, &st, 0, 2, 12., EPOCH);
    assert!(vs.models.is_empty());
    assert_eq!(vs.own, [(0, 10.), (1, 6.)]);
    let planned = crate::mv::charge_band::ChargeBand::of_members(vs.own);
    let mr = crate::mv::step::MoveRules { rules_epoch: EPOCH };
    let land = mr.charge_move_direct(&st, &t, 0, 2, &planned, true, true, crate::mv::FAST_PLANNER_GUARD).unwrap();
    assert_eq!(land.band().each(&st, 0), [6., 6., 6.]);
    assert!(!mr.charge_reaches_contact(&st, &t, 0, 2, &planned, true));
    assert_eq!(speed_charge_in(&statics, &st, Some(&t), 0, 2, EPOCH).1, 6.);
}

#[test]
fn a_charge_before_joined_movement_cannot_have_separate_member_limits() {
    let epoch = crate::acts::PENDING_EPOCH_JOINED_MOVEMENT - 1;
    let (mut st, statics) = board(&[], &["Slow"], 0, 6.5, epoch);
    st.command_epoch = epoch;
    st.shroud[2] = Some([2., 6.]);
    st.buffs[0].push(super::v361_buff_grants::grant("Difficult Terrain"));
    let vs = crate::activation::charge_vs(&statics, &st, 0, 2, 12., epoch);
    assert!(vs.own.is_empty() && vs.models.is_empty());
    assert!(crate::model_allowance::charge_of_members(&st, 0, epoch, vec![(0, 10.), (1, 6.)]).is_err());
}
