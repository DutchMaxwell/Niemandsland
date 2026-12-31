use super::joined_charge_offer::board;
use super::*;
use crate::mods::SpeedDebuff;

#[test]
fn returning_the_picked_distances_does_not_charge_the_hero_twice() {
    let (mut st, statics) = board(&[], &[], 1, 9., 249);
    st.command_epoch = 249;
    st.mark_speed_debuff(1, SpeedDebuff(0, 1));
    let first = crate::activation::charge_vs(&statics, &st, 0, 2, 12., 249);
    assert_eq!(first.own[1], (1, 8.));
    let picked = crate::model_allowance::charge_of_members(&st, 0, 249, first.picked).unwrap();
    let again = crate::activation::charge_vs(&statics, &st, 0, 2, picked, 249);
    assert_eq!(again.own, first.own);
}

#[test]
fn versatile_reach_uses_the_shorter_charge_for_the_pick_and_the_move() {
    use crate::activation::{activation_bands, charge_vs, check_move, Check, Drop};
    let (mut st, mut statics) = board(&[], &[], 0, 9., 249);
    st.command_epoch = 249;
    Rc::make_mut(&mut st.attached)[0].clear();
    Rc::make_mut(&mut st.attached_to)[1] = None;
    st.positions[1][0][2] = 30. * IN2M;
    st.positions[0].truncate(1);
    st.wounds[0].truncate(1);
    st.alive[0] = 1;
    Rc::make_mut(&mut st.radii)[0].truncate(1);
    st.mark_speed_debuff(0, SpeedDebuff(0, 1));
    statics[0].versatile_reach_charge_in = Some(2.);
    let s = super::joined_allowance::seams(249);
    let ground = super::lent_moves::open_ground();
    let offer = charge_vs(&statics, &st, 0, 2, 12., 249);
    assert_eq!((offer.charge, offer.versatile), (8., 2.));
    assert_eq!(activation_bands(&statics, &st, 0, 2, 0., [0.; 2], offer.versatile, s, &ground).charge, 10.);
    assert_eq!(crate::activation::charge_most(&statics, &st, 0, 0., s, &ground), 10.);
    let drop = Drop { mode: CHARGE, target: Some(2), placed: vec![[9. * IN2M, 0., 0.]], ..Default::default() };
    let check = check_move(&statics, &st, 0, s, &ground, &drop, true);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
    assert!(super::joined_charge::charged(&st, &statics, 249).1);
}

#[test]
fn moving_everyone_together_obeys_the_shorter_advance() {
    let (mut st, statics) = board(&[], &[], 0, 18., 249);
    st.command_epoch = 249;
    st.mark_speed_debuff(0, SpeedDebuff(0, 1));
    let mut action = buff_action(None);
    (action.kind, action.dest) = (ADVANCE, Some([5. * IN2M, 0., 0.]));
    let s = Seams { move_rigid: true, ..super::joined_allowance::seams(249) };
    let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &super::lent_moves::open_ground(), s,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
    for (from, to) in st.positions[..2].iter().flatten().zip(after.positions[..2].iter().flatten()) {
        let moved = (to[0] - from[0]).hypot(to[2] - from[2]) / IN2M;
        assert!((3.99..=4.01).contains(&moved), "{moved}");
    }
}

#[test]
fn versatile_reach_counts_the_musicians_inch_before_choosing() {
    use crate::activation::{activation_bands, check_move, Check, Drop};
    let (mut st, mut statics) = board(&["Musician"], &[], 1, 10.5, 249);
    st.command_epoch = 249;
    for (u, m) in [(0, 0), (0, 1), (1, 0)] { st.mark_speed_debuff(u, SpeedDebuff(m, m as i64 + 1)); }
    statics[1].melee = statics[0].melee.clone();
    statics[1].versatile_reach_charge_in = Some(2.);
    let s = super::joined_allowance::seams(249);
    let ground = super::lent_moves::open_ground();
    let preview = |extra| activation_bands(&statics, &st, 0, 2, 0., [0.; 2], extra, s, &ground);
    let offer = preview(0.).versus.unwrap();
    assert_eq!((offer.own[1], offer.versatile), ((1, 9.), 2.));
    assert_eq!(preview(offer.versatile).versus.unwrap().own[1], (1, 11.));
    assert_eq!(crate::activation::charge_most(&statics, &st, 1, 0., s, &ground), 11.);
    let mut placed = st.positions[..2].iter().flatten().copied().collect::<Vec<_>>();
    for (p, x) in placed.iter_mut().zip([9., 9., 10.5]) { p[0] = x * IN2M; }
    let drop = Drop { mode: CHARGE, target: Some(2), placed, ..Default::default() };
    let check = check_move(&statics, &st, 0, s, &ground, &drop, true);
    assert!(matches!(check, Check::Ok { .. }), "{check:?}");
    assert!(super::joined_charge::charged(&st, &statics, 249).1);
}

#[test]
fn solved_advance_respects_the_hero_beside_a_mixed_squad() {
    use crate::activation::{check_move, Check, Drop};
    let (mut st, statics) = board(&[], &[], 0, 18., 249);
    st.command_epoch = 249;
    st.bands[1].advance = 5.;
    st.mark_speed_debuff(0, SpeedDebuff(0, 1));
    let mut action = buff_action(None);
    (action.kind, action.dest) = (ADVANCE, Some([8. * IN2M, 0., 0.]));
    let s = super::joined_allowance::seams(249);
    let ground = super::lent_moves::open_ground();
    let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &ground, s,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
    let placed = after.positions[..2].iter().flatten().copied().collect::<Vec<_>>();
    assert!((4.99..=5.01).contains(&(after.positions[1][0][0] / IN2M)), "{placed:?}");
    let drop = Drop { mode: ADVANCE, placed, ..Default::default() };
    let check = check_move(&statics, &st, 0, s, &ground, &drop, true);
    assert!(matches!(check, Check::Ok { .. }), "{check:?} {:?}", &after.positions[..2]);
}
