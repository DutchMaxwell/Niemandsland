//! `deploy_break`: why a hand-placed unit breaks deployment (warn and allow), judged by the core for every seat type.

use crate::acts::{EPOCH_104_TWO_BEARERS, EPOCH_105_ZONE_BASE_EDGE, EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::deployment::{deploy_break, vanguard_place_break, vanguard_place_break_by, DeployArea, DeployBreak, JudgedBase, VanguardBreak};
use crate::objectives::Zone;

const IN: f64 = crate::IN2M;
const R: f64 = 0.016; // a 32 mm round base

fn base(x_in: f64, z_in: f64) -> JudgedBase {
    JudgedBase { pos: (x_in * IN, z_in * IN), radius: R, oval: false, semi_x: 0.0, semi_z: 0.0, yaw: 0.0, square: false }
}

/// Player 1's edge on a 48" deep board is z = -24".
fn edge() -> DeployArea {
    DeployArea::Edge { board_d_in: 48.0, neg_z: true }
}

#[test]
fn a_unit_past_12_in_from_its_edge_breaks_and_one_inside_does_not() {
    let e = EPOCH_105_ZONE_BASE_EDGE;
    match deploy_break(&[base(0.0, -10.0)], false, &[], &edge(), e) {
        Some(DeployBreak::PastEdge { far_in, limit_in }) => assert!((far_in - 14.63).abs() < 0.01 && limit_in == 12.0, "{far_in}"),
        other => panic!("14 in from the edge must break: {other:?}"),
    }
    assert_eq!(deploy_break(&[base(0.0, -18.0)], false, &[], &edge(), e), None);
    assert_eq!(deploy_break(&[base(0.0, -10.0)], false, &[], &DeployArea::Custom, e), None, "a drawn zone is not checked");
}

/// AoFS short edge: the same 12" strip measured along X (a 72" wide board's -X edge is x = -36").
#[test]
fn a_short_edge_strip_measures_from_the_x_edge() {
    let area = DeployArea::EdgeX { board_w_in: 72.0, neg_x: true };
    let e = EPOCH_105_ZONE_BASE_EDGE;
    assert_eq!(deploy_break(&[base(-30.0, 0.0)], false, &[], &area, e), None);
    assert!(matches!(deploy_break(&[base(-20.0, 0.0)], false, &[], &area, e),
        Some(DeployBreak::PastEdge { limit_in, .. }) if limit_in == 12.0));
}

#[test]
fn a_scout_may_stand_in_the_band_past_12_in() {
    let e = EPOCH_73_V36;
    assert_eq!(deploy_break(&[base(0.0, -5.0)], true, &[], &edge(), e), None, "19.6 in: inside 12 + 9");
    assert!(matches!(deploy_break(&[base(0.0, -2.0)], true, &[], &edge(), e), Some(DeployBreak::PastEdge { limit_in, .. }) if limit_in == 21.0));
}

/// The style zone is "fully within": a base whose centre is inside but whose rim pokes out breaks from
/// `EPOCH_105_ZONE_BASE_EDGE`; below it the centre decides, as the table's own check did.
#[test]
fn a_base_poking_out_of_a_style_zone_breaks_from_the_base_edge_epoch() {
    let zone = DeployArea::Style(vec![Zone::Poly(vec![[-36, -24], [36, -24], [36, -12], [-36, -12]])]);
    let rim = [base(0.0, -12.3)]; // centre 0.3 in inside, a 0.63 in radius
    assert_eq!(deploy_break(&rim, false, &[], &zone, EPOCH_105_ZONE_BASE_EDGE), Some(DeployBreak::OutsideZone));
    assert_eq!(deploy_break(&rim, false, &[], &zone, EPOCH_104_TWO_BEARERS), None);
    assert_eq!(deploy_break(&[base(0.0, -18.0)], false, &[], &zone, EPOCH_105_ZONE_BASE_EDGE), None);
    assert_eq!(deploy_break(&rim, true, &[], &zone, EPOCH_105_ZONE_BASE_EDGE), None, "a Scout is not held to the style");
}

/// A Scout over 9" from enemy units that are not Scouts, base edge to base edge, from `EPOCH_73_V36`.
#[test]
fn a_scout_inside_the_gap_breaks_from_the_3_6_epoch() {
    let foe = [base(20.0, 0.0), base(0.0, 0.0)];
    match deploy_break(&[base(0.0, -8.0)], true, &foe, &edge(), EPOCH_73_V36) {
        Some(DeployBreak::ScoutGap { gap_in, enemy, limit_in }) => {
            assert!((gap_in - 6.74).abs() < 0.01 && enemy == 1 && limit_in == 9.0, "{gap_in} {enemy}")
        }
        other => panic!("6.7 in from a non-Scout must break: {other:?}"),
    }
    assert_eq!(deploy_break(&[base(0.0, -12.0)], true, &foe, &edge(), EPOCH_73_V36), None, "10.7 in is clear");
    assert_eq!(deploy_break(&[base(0.0, -8.0)], true, &foe, &edge(), EPOCH_72_PLAYTEST_RULES), None, "no gap below 3.6");
}

/// A disc zone with a fractional centre (such as the VIP mission's `marker_disc_12`) keeps its float centre and radius.
#[test]
fn a_fractional_disc_zone_keeps_its_float_centre() {
    let zones = crate::objectives::zones_of_list(&serde_json::json!([{"disc": {"c": [2.7, -5.4], "r_in": 12.0}}]));
    let area = DeployArea::Style(zones);
    // 32 mm base (r = 0.63 in): far rim 11.70 in and 11.83 in from (2.7, -5.4) are both fully inside.
    assert_eq!(deploy_break(&[base(13.77, -5.4)], false, &[], &area, EPOCH_105_ZONE_BASE_EDGE), None);
    assert_eq!(deploy_break(&[base(13.9, -5.4)], false, &[], &area, EPOCH_105_ZONE_BASE_EDGE), None);
    // Centre 11.6 in inside, far rim 12.23 in outside: breaks from EPOCH_105_ZONE_BASE_EDGE, passes below it.
    let rim = [base(14.3, -5.4)];
    assert_eq!(deploy_break(&rim, false, &[], &area, EPOCH_105_ZONE_BASE_EDGE), Some(DeployBreak::OutsideZone));
    assert_eq!(deploy_break(&rim, false, &[], &area, EPOCH_104_TWO_BEARERS), None);
}

/// GF / AoF Advanced Rulebook 3.6.0 p.6: the roll-off winner places one unit, the opponent one, "then the players
/// continue alternating in placing one unit each": the first deployer may stand one unit ahead, the other side never,
/// while the other side still has units to place.
#[test]
fn players_alternate_one_unit_each_from_the_roll_off_winner() {
    use crate::deployment::{deploy_order_break, OrderBreak};
    // P1 won: its first unit (1 to 0) is in turn, a second one before P2 answers (2 to 0) is not.
    assert_eq!(deploy_order_break(false, 6, 1, 1, 1, 0, true), None);
    assert_eq!(deploy_order_break(false, 5, 1, 1, 2, 0, true), Some(OrderBreak::OutOfTurn { mine: 2, theirs: 0 }));
    // P2 lost: one each is in turn (1 to 1), a second in a row (2 to 1) is not.
    assert_eq!(deploy_order_break(false, 5, 2, 1, 1, 1, true), None);
    assert_eq!(deploy_order_break(false, 4, 2, 1, 2, 1, true), Some(OrderBreak::OutOfTurn { mine: 2, theirs: 1 }));
    // The same 1 to 0 by the loser is out of turn: the roll-off, not the first placer, decides.
    assert_eq!(deploy_order_break(false, 6, 2, 1, 1, 0, true), Some(OrderBreak::OutOfTurn { mine: 1, theirs: 0 }));
    // "until all units have been deployed": once the other side has nothing left, the rest is placed in a row.
    assert_eq!(deploy_order_break(false, 2, 1, 1, 4, 2, false), None);
}

/// 3.6.1 army-book Scout: a Scout waits until every non-Scout unit is down: a Scout placed while non-Scout
/// units of either side are still waiting breaks the order; a Scout is no unit of the alternation.
#[test]
fn a_scout_waits_until_every_other_unit_is_down() {
    use crate::deployment::{deploy_order_break, OrderBreak};
    assert_eq!(deploy_order_break(true, 4, 1, 1, 0, 0, true), Some(OrderBreak::ScoutEarly { waiting: 4 }));
    assert_eq!(deploy_order_break(true, 0, 2, 1, 0, 3, false), None);
    assert_eq!(deploy_order_break(true, 0, 1, 1, 9, 0, false), None, "Scouts are not counted against the alternation");
}

/// The start gate (GF / AoF Advanced Rulebook 3.6.0 p.6): a unit still on the tray holds the start unless it is set
/// aside (Ambush, mission reserve), rides in a transport, is a joined Hero or is dead. Scouts are not exempt:
/// their placement is part of deployment.
#[test]
fn play_starts_only_when_every_unit_is_deployed_or_set_aside() {
    use crate::deployment::{deploy_start_refusal, GateUnit};
    let tray = GateUnit { alive: true, off_table: true, ..GateUnit::default() };
    let down = GateUnit { off_table: false, ..tray };
    assert_eq!(deploy_start_refusal(&[down, tray, down]), vec![1], "the unit on the tray holds the start");
    assert!(deploy_start_refusal(&[down, down]).is_empty(), "all down: play starts");
    let excused = [
        GateUnit { ambush: true, ..tray },
        GateUnit { reserve: true, ..tray },
        GateUnit { embarked: true, ..tray },
        GateUnit { attached: true, ..tray },
        GateUnit { alive: false, ..tray },
    ];
    assert!(deploy_start_refusal(&excused).is_empty(), "set aside, embarked, joined or dead never hold the start");
}

#[test]
fn the_live_anchor_decides_tray_status_with_half_open_table_edges() {
    let outside = |pts: &[[f32; 2]]| crate::deployment::formation_off_table(pts, [-2.0, -1.0], [5.0, 3.0]);
    assert!(!outside(&[]));
    assert!(!outside(&[[-2.0, -1.0]]));
    assert!(!outside(&[[4.0, 1.0], [0.0, 1.0]]));
    assert!(outside(&[[4.0, 1.0], [2.0, 1.0]]));
    assert!(outside(&[[0.0, 2.0]]));
    assert!(outside(&[[-2.01, 0.0]]));
    assert!(outside(&[[0.0, -1.01]]));
}

#[test]
fn the_last_base_must_be_fully_inside_the_deployment_band() {
    for (scout, limit) in [(true, 21.0), (false, 12.0)] {
        for neg_z in [true, false] {
            let area = DeployArea::Edge { board_d_in: 48.0, neg_z };
            let sign = if neg_z { -1.0 } else { 1.0 };
            for radius in [0.0125, R, 0.02] {
                let warned = [0.0, 0.000001, 0.01, 0.049].map(|extra| {
                    let z = sign * ((24.0 - limit - extra) * IN + radius);
                    let last = JudgedBase { pos: (0.0, z), radius, ..base(0.0, 0.0) };
                    let formation = [base(0.0, sign * 18.0), last];
                    matches!(deploy_break(&formation, scout, &[], &area, EPOCH_73_V36),
                        Some(DeployBreak::PastEdge { far_in, limit_in }) if far_in > limit && limit_in == limit)
                });
                assert_eq!(warned, [false, true, true, true], "limit {limit}, excess 0 / 0.000001 / 0.01 / 0.049 inches, radius {radius}");
            }
        }
    }
}

const NOW: u32 = crate::acts::CURRENT_RULES_EPOCH;

/// Vanguard (GF / AoF army books v3.6.1): fully within 9" of where it was deployed, so the far rim counts and 9" itself is
/// inside; each model is measured from its own spot, whatever drags led there.
#[test]
fn a_vanguard_placement_keeps_every_base_within_9_in_of_its_deployed_spot() {
    let r_in = R / IN;
    let from = [(0.0, -18.0 * IN), (2.0 * IN, -18.0 * IN)];
    let at = |dz: f64| [base(0.0, -18.0 + dz), base(2.0, -18.0 + dz)];
    assert_eq!(vanguard_place_break(&at(9.0 - r_in), &from, &[], 9.0, NOW), None, "the far rim on 9 in");
    match vanguard_place_break(&at(9.0 - r_in + 0.01), &from, &[], 9.0, NOW) {
        Some(VanguardBreak::TooFar { far_in, limit_in }) => assert!((far_in - 9.01).abs() < 1e-6 && limit_in == 9.0, "{far_in}"),
        other => panic!("{other:?}"),
    }
    // the second model alone walks 9 in away from its own spot: 9.6 in to its far rim, though it stands 7 in from the first one's
    let split = [base(0.0, -18.0), base(-7.0, -18.0)];
    assert!(matches!(vanguard_place_break(&split, &from, &[], 9.0, NOW), Some(VanguardBreak::TooFar { .. })));
    // a square base of a regiment reaches with its corner
    let square = JudgedBase { square: true, semi_x: 0.5 * IN, semi_z: 0.5 * IN, ..base(0.0, -18.0 + 8.4) };
    assert_eq!(vanguard_place_break(&[square], &from, &[], 9.0, NOW), None);
    let square = JudgedBase { pos: (0.0, (-18.0 + 8.5) * IN), ..square };
    assert!(matches!(vanguard_place_break(&[square], &from, &[], 9.0, NOW), Some(VanguardBreak::TooFar { .. })), "9 in to the middle of its front, more to the corner");
}

/// A joined unit whose second model has no Vanguard: it stays where it was deployed, and only the first is asked for reach
/// and enemy gap.
#[test]
fn a_joined_model_without_vanguard_stays_while_the_other_moves() {
    let from = [(0.0, -18.0 * IN), (2.0 * IN, -18.0 * IN)];
    let may = [true, false];
    let on = crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES;
    // an enemy near the model that stays: it was deployed there and is asked nothing
    let foe = [base(8.0, -18.0)];
    let moved = [base(0.0, -10.0), base(2.0, -18.0)];
    assert_eq!(vanguard_place_break_by(&moved, &from, &may, &[], 9.0, on), None);
    assert_eq!(vanguard_place_break_by(&[base(-6.0, -18.0), base(2.0, -18.0)], &from, &may, &foe, 9.0, on), None);
    assert_eq!(vanguard_place_break_by(&[base(0.0, -18.0), base(2.0, -14.0)], &from, &may, &[], 9.0, on), Some(VanguardBreak::Fixed { model: 1 }));
    assert!(matches!(vanguard_place_break_by(&[base(0.0, -8.0), base(2.0, -18.0)], &from, &may, &[], 9.0, on), Some(VanguardBreak::TooFar { .. })));
    assert!(matches!(vanguard_place_break_by(&moved, &from, &may, &[base(0.0, -2.0)], 9.0, on), Some(VanguardBreak::EnemyGap { .. })));
    // 0.30" is a move: no settling allowance for a model without the rule
    assert_eq!(vanguard_place_break_by(&[base(0.0, -18.0), base(2.0, -17.7)], &from, &may, &[], 9.0, on), Some(VanguardBreak::Fixed { model: 1 }));
    // below the epoch the flags say nothing, and a missing spot drops no base from the enemy gap
    let before = crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES - 1;
    assert_eq!(vanguard_place_break_by(&[base(0.0, -18.0), base(2.0, -14.0)], &from, &may, &[], 9.0, before), None);
    assert!(matches!(vanguard_place_break_by(&[base(0.0, -12.0)], &[], &[true], &[base(0.0, -6.0)], 9.0, before), Some(VanguardBreak::EnemyGap { .. })));
}

/// Over 9" from the enemy bases that count, base edge to base edge: exactly 9" is too close, and the nearest one is named.
#[test]
fn a_vanguard_placement_keeps_over_9_in_from_the_enemies_that_count() {
    let from = [(0.0, -18.0 * IN)];
    let unit = [base(0.0, -12.0)];
    let foe = |gap_in: f64| base(0.0, -12.0 + gap_in + 2.0 * R / IN);
    assert_eq!(vanguard_place_break(&unit, &from, &[foe(9.01), foe(20.0)], 9.0, NOW), None);
    for gap in [8.99, 3.0] {
        match vanguard_place_break(&unit, &from, &[foe(20.0), foe(gap)], 9.0, NOW) {
            Some(VanguardBreak::EnemyGap { gap_in, enemy: 1, limit_in }) => assert!((gap_in - gap).abs() < 1e-4 && limit_in == 9.0, "{gap_in}"),
            other => panic!("{gap}: {other:?}"),
        }
    }
}

/// The gap runs to an enemy oval's edge as the game's epoch turns it (`geom::base_turn`), the number the ruler and the Scout gap give.
#[test]
fn a_vanguard_gap_reads_a_turned_oval_at_the_games_epoch() {
    use crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE as TURNED;
    let (short, long, dir) = (0.035, 0.0525, std::f64::consts::FRAC_1_SQRT_2);
    let gap = |away_in: f64, epoch: u32| {
        let away = away_in * IN + R + long;
        let foe = JudgedBase { pos: (-away * dir, -away * dir), oval: true, semi_x: short, semi_z: long, yaw: std::f32::consts::FRAC_PI_4, ..base(0.0, 0.0) };
        match vanguard_place_break(&[base(0.0, 0.0)], &[(0.0, 0.0)], &[foe], 9.0, epoch) {
            Some(VanguardBreak::EnemyGap { gap_in, .. }) => gap_in,
            _ => f64::INFINITY,
        }
    };
    assert!((gap(8.0, TURNED) - 8.0).abs() < 1e-4, "its long end points at the unit: {}", gap(8.0, TURNED));
    assert!((gap(8.0, TURNED - 1) - 8.0 - (long - short) / IN).abs() < 1e-4, "below it the opposite turn: {}", gap(8.0, TURNED - 1));
    assert_eq!(gap(9.01, TURNED), f64::INFINITY);
}
