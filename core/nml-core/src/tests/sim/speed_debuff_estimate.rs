use super::joined_charge_offer::board;
use super::lent_moves::open_ground;
use super::*;
use crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL as NEW;
use crate::mods::SpeedDebuff;

fn rifleman(epoch: u32, gap: f64) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = board(&[], &[], 0, gap, epoch);
    st.bands[2] = st.bands[0];
    statics[2].shoot = vec![gun("Rifle", 1, 12)];
    statics[0].ctx.defense = 4;
    st.objectives = vec![crate::state::Objective { pos: [6. * IN2M, 0., 0.], owner: -1 }];
    // Supply the same mark even to the old reader.
    st.command_epoch = NEW;
    st.mark_speed_debuff(2, SpeedDebuff(0, 1));
    st.command_epoch = epoch;
    (st, statics)
}

#[test]
fn the_advance_shot_must_fit_the_marked_models_reach() {
    for (epoch, gap, offered) in [(NEW - 1, 17., true), (NEW, 15., true), (NEW, 17., false)] {
        let (st, statics) = rifleman(epoch, gap);
        let tuning = crate::menu::Tuning { range_edge: true, ..Default::default() };
        let shots = crate::menu::advance_shoots(&st, &statics, 2, &mut Scratch::default(), tuning, epoch);
        assert_eq!(shots.contains(&0), offered);
    }
}

#[test]
fn the_step_to_an_objective_cannot_buy_two_extra_inches_for_a_shot() {
    for (epoch, gap, offered) in [(NEW - 1, 17., true), (NEW, 15., true), (NEW, 17., false)] {
        let (st, statics) = rifleman(epoch, gap);
        let tuning = crate::menu::Tuning { range_edge: true, advance_obj_shoot: true, ..Default::default() };
        let rows = crate::menu::candidates_tuned(&st, &open_ground(), &statics, 2, &mut Scratch::default(), tuning);
        assert_eq!(rows.iter().any(|c| c.kind == ADVANCE && c.shoot.as_deref() == Some("a")), offered);
    }
}

#[test]
fn the_reply_counts_the_mark_from_the_first_epoch_that_has_it() {
    for (epoch, inches) in [(NEW - 1, 6.), (NEW, 4.), (253, 4.), (254, 4.)] {
        let (st, statics) = rifleman(epoch, 17.);
        assert_eq!(reply_advance_in(&statics, &st, Some(&open_ground()), 2), inches);
    }
}

#[test]
fn only_the_first_rush_to_the_objective_is_shorter() {
    for (epoch, moves, distance, reaches) in [(NEW - 1, 1, 9., true), (NEW, 1, 9., false),
        (NEW, 2, 19., true), (NEW, 2, 21., false)] {
        let (mut st, statics) = rifleman(epoch, 17.);
        st.rounds_total = moves;
        let x = st.positions[2][0][0] + (distance + crate::OBJECTIVE_CONTROL_IN + 1.) * IN2M;
        assert_eq!(crate::score::presence(&st, &statics, 2, [x, 0., 0.], 0.) > 0., reaches);
    }
}

#[test]
fn a_marked_slow_hero_limits_the_shared_advance() {
    let (mut st, statics) = board(&[], &["Slow"], 0, 17., 249);
    st.command_epoch = 249;
    st.mark_speed_debuff(1, SpeedDebuff(0, 1));
    assert_eq!(reply_advance_in(&statics, &st, None, 0), 2.);
}

#[test]
fn the_mark_applies_before_the_joined_minimum_and_the_terrain_cap() {
    let (mut st, statics) = board(&[], &["Fast"], 0, 17., 249);
    st.command_epoch = 249;
    st.mark_speed_debuff(1, SpeedDebuff(0, 1));
    assert_eq!(reply_advance_in(&statics, &st, None, 0), 6.);
    st.buffs[0].push(super::v361_buff_grants::grant("Difficult Terrain"));
    st.rounds_total = 1;
    let x = (5.5 + crate::OBJECTIVE_CONTROL_IN + 1.) * IN2M;
    assert!(crate::score::presence(&st, &statics, 0, [x, 0., 0.], 0.) > 0.);
}
