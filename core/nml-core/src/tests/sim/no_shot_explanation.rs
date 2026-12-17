//! GF/AoF 3.6.1 pp. 1-2 Shooting: the rules core decides why an armed unit has no shot and whether
//! a unit is held this round; the table only words its answer and supplies the geometry facts.
use crate::sim::{no_shot_reason, unit_held, NoShotCandidate, NoShotCause};

fn row(destroyed: bool, reserve: bool, attached: bool, reach_in: i64, gap_in: f64) -> NoShotCandidate {
    NoShotCandidate { destroyed, reserve, attached, reach_in, gap_in }
}

#[test]
fn missing_board_is_no_enemies_without_asking_anything() {
    let mut asked = Vec::new();
    let out = no_shot_reason(false, 12, &[row(false, false, false, 12, 3.0)], |i| {
        asked.push(i);
        true
    });
    assert_eq!(out.cause, NoShotCause::NoEnemies);
    assert_eq!(out.cause.code(), "no_enemies");
    assert_eq!(out.in_range_no_los, 0);
    assert_eq!(out.nearest_in, None);
    assert_eq!(out.base_range_in, 12);
    assert!(asked.is_empty());
}

#[test]
fn dead_reserve_and_attached_rows_do_not_count_as_standing() {
    let rows = [
        row(true, false, false, 12, 1.0),
        row(false, true, false, 12, 2.0),
        row(false, false, true, 12, 3.0),
    ];
    let out = no_shot_reason(true, 12, &rows, |_| true);
    assert_eq!(out.cause, NoShotCause::EmptyBoard);
    assert_eq!(out.cause.code(), "empty");
    assert_eq!(out.in_range_no_los, 0);
    assert_eq!(out.nearest_in, None);
}

#[test]
fn in_reach_rows_without_sight_name_that_cause_and_count_only_them() {
    let rows = [
        row(true, false, false, 12, 0.5),
        row(false, false, false, 12, 8.0),
        row(false, false, false, 12, 5.0),
        row(false, false, false, 0, 1.0),
        row(false, false, false, 12, 13.0),
        row(false, false, false, 12, 12.0),
    ];
    let mut asked = Vec::new();
    let out = no_shot_reason(true, 12, &rows, |i| {
        asked.push(i);
        i == 1
    });
    assert_eq!(out.cause, NoShotCause::NoLineOfSight);
    assert_eq!(out.cause.code(), "no_line_of_sight");
    assert_eq!(out.in_range_no_los, 2);
    assert_eq!(out.nearest_in, Some(1.0));
    assert_eq!(asked, vec![1, 2, 5]);
}

#[test]
fn out_of_reach_keeps_the_nearest_gap_and_asks_no_sight() {
    let rows = [row(false, false, false, 12, 18.5), row(false, false, false, 12, 14.25)];
    let mut asked = 0;
    let out = no_shot_reason(true, 12, &rows, |_| {
        asked += 1;
        false
    });
    assert_eq!(out.cause, NoShotCause::OutOfReach);
    assert_eq!(out.cause.code(), "out_of_reach");
    assert_eq!(out.in_range_no_los, 0);
    assert_eq!(out.nearest_in, Some(14.25));
    assert_eq!(asked, 0);
}

#[test]
fn hold_is_the_round_stamp_against_the_current_round() {
    assert!(unit_held(-1, 1), "no stamp: held");
    assert!(unit_held(1, 2), "moved in an earlier round: held");
    assert!(!unit_held(3, 3), "moved this round: not held");
    assert!(!unit_held(1, 1));
}
