use super::{
    legal::rest_illegal,
    step::{tests::units_state, MoveRules},
    FAST_PLANNER_GUARD,
};
use crate::{acts::PENDING_EPOCH_TURNED_OVAL_BASE as TURN, state::State, terrain};
use std::f64::consts::{FRAC_PI_2, FRAC_PI_4};
use std::rc::Rc;

const LONG: f64 = 0.0525;
const SHORT: f64 = 0.035;

fn diagonal(m: f64) -> [f32; 3] {
    let v = (m / 2.0_f64.sqrt()) as f32;
    [v, 0.0, v]
}

pub(crate) fn pair(distance: f64, yaw: [f64; 2], joined: bool) -> State {
    let mut st = units_state(
        vec![vec![diagonal(-distance)], vec![[0.0; 3]]],
        vec![vec![SHORT.hypot(LONG)]; 2],
        vec![if joined { vec![1] } else { vec![] }, vec![]],
    );
    let p = &mut Rc::get_mut(&mut st.profiles).unwrap().list[0];
    p.base_shape = "oval".into();
    p.base_w_mm = 70.0;
    p.base_d_mm = 105.0;
    if joined {
        st.player[1] = st.player[0];
    }
    st.base_turns = Rc::new(yaw.map(|a| vec![a]).to_vec());
    st.command_epoch = TURN;
    st
}

#[test]
fn resting_pair_uses_both_turns_only_from_the_turn_epoch() {
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    let overlap = |st: &State| {
        rest_illegal(st, &t, &[0], st.command_epoch)
            .iter()
            .any(|e| e.kind == "overlap")
    };
    for turns in [[FRAC_PI_4, 0.0], [0.0, FRAC_PI_4]] {
        let mut st = pair(0.090, turns, false);
        assert!(overlap(&st));
        st.command_epoch = TURN - 1;
        assert!(!overlap(&st));
        st.command_epoch = TURN;
        st.base_turns = Rc::new(vec![]);
        assert!(!overlap(&st));
    }
    assert!(!overlap(&pair(0.078, [-FRAC_PI_4; 2], false)));
    let mut st = pair(0.090, [FRAC_PI_2; 2], false);
    st.positions[0][0] = [-0.090, 0.0, 0.0];
    assert!(overlap(&st));
    Rc::get_mut(&mut st.profiles).unwrap().list[0].base_shape = "round".into();
    let turned = overlap(&st);
    st.base_turns = Rc::new(vec![]);
    assert_eq!(turned, overlap(&st));
}

#[test]
fn joined_hero_links_to_the_host_on_its_own_axis() {
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    for (hero, linked) in [(FRAC_PI_4, true), (-FRAC_PI_4, false)] {
        let st = pair(0.115, [0.0, hero], true);
        assert_eq!(
            rest_illegal(&st, &t, &[0], TURN)
                .iter()
                .any(|e| e.kind == "coherency"),
            !linked
        );
    }
}

#[test]
fn advance_keeps_a_legal_gap_between_turned_bases() {
    // The planner may re-space the host and Hero within the one-inch link.
    // Upright, the same placements would overlap or break the one-inch link.
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    for (angle, distance) in [(FRAC_PI_4, 0.121), (-FRAC_PI_4, 0.078)] {
        let st = pair(distance, [angle; 2], true);
        let goal = diagonal(0.075 - distance * 0.5);
        let land = MoveRules { rules_epoch: TURN }
            .plain_move(&st, &t, 0, goal, 6.0, true, true, FAST_PLANNER_GUARD)
            .unwrap();
        assert_eq!(land.end.len(), 2);
        let [a, b] = [land.end[0], land.end[1]];
        let dx = f64::from(a[0] - b[0]);
        let dz = f64::from(a[2] - b[2]);
        let spacing = dx.hypot(dz);
        let long = (dx * angle.sin() + dz * angle.cos()) / spacing;
        let short = (dx * angle.cos() - dz * angle.sin()) / spacing;
        let gap = spacing - 2.0 * LONG * SHORT / (SHORT * long).hypot(LONG * short);
        assert!(
            (-0.0001..=0.0255).contains(&gap),
            "angle {angle}, gap {gap}"
        );
        assert!(
            b[0] + b[2] > 0.0,
            "Hero did not advance from the origin {b:?}"
        );
    }
}

#[test]
fn the_next_activation_measures_the_same_rims_as_the_landing() {
    use crate::{
        sim::{engage_gap_in, range_gap_in},
        Seams, IN2M,
    };
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    let rules = MoveRules { rules_epoch: TURN };
    let seams = Seams {
        hero_attach: true,
        movement: true,
        rules_epoch: TURN,
        ..Default::default()
    };
    for angle in [FRAC_PI_4, -FRAC_PI_4] {
        let mut st = pair(0.220, [angle; 2], false);
        let land = rules
            .plain_move(
                &st,
                &t,
                0,
                diagonal(-0.15),
                6.0,
                true,
                true,
                FAST_PLANNER_GUARD,
            )
            .unwrap();
        let moved = [crate::geom::to_f64(land.end[0])];
        // The planner can sidestep. Measure the actual approach in the oval's local axes.
        let [x, _, z] = moved[0];
        let bearing = z.atan2(x) + angle;
        let radius = 1.0 / (bearing.cos() / SHORT).hypot(bearing.sin() / LONG);
        let expected = (x.hypot(z) - 2.0 * radius) / IN2M;
        assert!(x.hypot(z) < 0.219);
        assert!((range_gap_in(&st, &moved, 0, 1) - expected).abs() < 1e-5);
        land.place(&mut st);
        st.activated[0] = true;
        assert!((engage_gap_in(&st, 1, 0, seams) - expected).abs() < 1e-5);
    }
}

#[test]
fn charge_snap_closes_the_gap_of_the_actual_two_bases() {
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    for (angle, diameter) in [(FRAC_PI_4, 2.0 * LONG), (-FRAC_PI_4, 2.0 * SHORT)] {
        let mut st = pair(diameter + 0.008, [angle; 2], false);
        let (snap, stayed) = MoveRules { rules_epoch: TURN }
            .snap_charge_state_per_model(&mut st, &t, 0, 1, &[0.0], 6.0, true)
            .unwrap();
        assert_eq!(stayed, 0);
        assert!((snap * crate::IN2M - 0.008).abs() < 1e-6);
        assert!((st.positions[0][0][0].hypot(st.positions[0][0][2]) - diameter).abs() < 1e-6);
    }
}

#[test]
fn the_second_models_turn_decides_if_the_hero_stays_linked_after_a_loss() {
    use crate::{casualty::chain_casualty_order, state::Kit};
    // A triangle. The cheap first model is a bridge only when the second presents its short axis.
    let mut st = pair(0.115, [0.0, 0.0], true);
    st.positions[0].insert(0, [-0.093, 0.0, 0.012]);
    st.alive[0] = 2;
    st.wounds[0].push(1);
    st.kits = vec![Rc::new(vec![
        Kit::default(),
        Kit {
            equipment: 1,
            ..Default::default()
        },
    ])];
    Rc::make_mut(&mut st.radii)[0].push(SHORT.hypot(LONG));
    for (angle, first) in [(-FRAC_PI_4, 1), (FRAC_PI_4, 0)] {
        Rc::make_mut(&mut st.base_turns)[0] = vec![0.0, angle];
        assert_eq!(
            chain_casualty_order(&st, 0, Some(1), TURN).unwrap()[0],
            first
        );
    }
}

#[test]
fn a_lone_hero_keeps_its_own_turn_when_its_host_is_gone() {
    let mut st = pair(0.2, [0.0, FRAC_PI_4], true);
    st.positions[0].clear();
    st.alive[0] = 0;
    assert!(st.can_activate_table(1, st.player[1], TURN));
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    let land = MoveRules { rules_epoch: TURN }
        .plain_move(
            &st,
            &t,
            1,
            diagonal(0.1),
            6.0,
            true,
            true,
            FAST_PLANNER_GUARD,
        )
        .unwrap();
    land.place(&mut st);
    assert_eq!(st.base_turns[1], vec![FRAC_PI_4]);
    assert!((st.positions[1][0][0].hypot(st.positions[1][0][2]) - 0.1).abs() < 1e-5);
}

#[test]
fn charge_probe_measures_the_actual_landing_against_the_standing_oval() {
    let rules = MoveRules { rules_epoch: TURN };
    let t = terrain::tier_board_for_test(24, 16, vec![0.0; 384], vec![]);
    for (angle, diameter) in [(FRAC_PI_4, 2.0 * LONG), (-FRAC_PI_4, 2.0 * SHORT)] {
        let st = pair(0.240, [angle; 2], false);
        let reach = rules.charge_reach(&st, &t, 0, 1, 6.0, true).unwrap();
        let land = rules
            .charge_move_direct(&st, &t, 0, 1, 6.0, true, true, FAST_PLANNER_GUARD)
            .unwrap();
        let p = land.end[0];
        let gap = p[0].hypot(p[2]) as f64 - diameter;
        assert!(
            (gap - reach.residual_in * crate::IN2M).abs() < 0.0001,
            "{angle}, {p:?}, {gap}, {}",
            reach.residual_in
        );
    }
}
