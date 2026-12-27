//! `PENDING_EPOCH_AOFR_FLANK_MORALE` (AoF: Regiments Advanced Rules v3.6.1 p. 12, Flanking): a unit charged in its flank
//! gets -1 to its morale roll after that melee, -2 when it was charged in its rear; a 6 still passes, a 1 still fails.
//! Nobody strikes a hit here: the unit with fewer full rows loses the melee and tests at full strength.
use super::charge_align::{duel, fight_rolling, frame, no_room_in_front, slots, HALF};
use super::*;
use crate::activation::{BlockPose, Input};
use crate::acts::PENDING_EPOCH_AOFR_FLANK_MORALE as NEW;
use crate::regiment::{flanking_morale, Arc};
use crate::round::MoraleArgs;

const OLD: u32 = NEW - 1;
/// Where "a" starts (`duel`: x and z in inches, facing in degrees), the side of "b" it hits and "b"'s modifier.
const CHARGES: [(f64, f64, f64, Arc, i64); 4] = [
    (0.0, 8.0, 180.0, Arc::Front, 0),
    (7.0, 0.0, -90.0, Arc::FlankLeft, -1),
    (-7.0, 0.0, 90.0, Arc::FlankRight, -1),
    (0.0, -7.0, 0.0, Arc::Rear, -2),
];

/// `duel` with unit `u` down to its front rank of five, the size it started with: one full row against two.
fn one_rank(system: &str, (x, z, deg): (f64, f64, f64), u: usize) -> State {
    let mut st = duel(system, x, z, deg);
    let pose = st.regiment[u].as_mut().unwrap();
    pose.start_models = 5;
    st.positions[u].truncate(5);
    st.alive[u] = 5;
    st
}

/// The whole charge (`placed`: the player's own drop) with `face` on the morale die: the number that die had to show, who is Shaken, and the log.
fn charge(st: State, epoch: u32, placed: Option<Input>, face: u8) -> (Vec<i64>, [bool; 2], Vec<String>) {
    charge_into(st, epoch, &[], placed, face)
}

/// `charge` into a unit "b" with special `rules`.
fn charge_into(st: State, epoch: u32, rules: &[&str], placed: Option<Input>, face: u8) -> (Vec<i64>, [bool; 2], Vec<String>) {
    let mut asked = Vec::new();
    let (after, log) = fight_rolling(st, epoch, rules, placed, |kind, target| {
        if kind != "morale" { return 1; }
        asked.push(target);
        face
    });
    (asked, [after.shaken[0], after.shaken[1]], log)
}

fn flanking(log: &[String]) -> Vec<&str> {
    log.iter().map(String::as_str).filter(|l| l.starts_with("Flanking")).collect()
}

/// The side is known before it costs anything: at the epoch reserved for the missing strike-back the charge already
/// names its flank, and no morale modifier is said.
#[test]
fn the_charged_side_is_known_below_the_morale_epoch() {
    let start = one_rank("aofr", (7.0, 0.0, -90.0), 1);
    let (_, _, log) = charge(start, crate::acts::PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK, None, 4);
    assert!(log.contains(&"Charge: a hits b in the LEFT FLANK".to_string()), "{log:#?}");
    assert_eq!(flanking(&log).len(), 0, "{log:#?}");
}

/// Quality 4+ and a 4 on the die: passed after a charge in the front, failed after one in a flank or the rear. One epoch
/// below, the side changes nothing.
#[test]
fn the_same_roll_passes_in_front_and_fails_in_the_flank() {
    for (x, z, deg, side, modifier) in CHARGES {
        let start = one_rank("aofr", (x, z, deg), 1);
        let (asked, shaken, log) = charge(start.clone(), NEW, None, 4);
        assert!(log.contains(&format!("Charge: a hits b in the {}", side.label())), "{side:?}: {log:#?}");
        assert_eq!((asked, shaken), (vec![4 - modifier], [false, modifier != 0]), "{side:?}: {log:#?}");
        let line = format!("Flanking: b was charged in the {} and gets {modifier} to its morale test roll (passes on {}+)", side.label(), 4 - modifier);
        assert_eq!(flanking(&log), if modifier == 0 { vec![] } else { vec![line.as_str()] }, "{side:?}");

        let (asked, shaken, log) = charge(start, OLD, None, 4);
        assert_eq!((asked, shaken, flanking(&log).len()), (vec![4], [false, false], 0), "{side:?} at {OLD}");
    }
}

/// The side the charge really hit counts, not the declared one: with no room before the front of an Immobile unit, the
/// charge ends on its flank; one that may turn takes the same charge in the front. Nine models of ten are one full row.
#[test]
fn the_side_that_was_hit_counts_not_the_declared_one() {
    let mut start = no_room_in_front();
    start.positions[1].pop();
    start.alive[1] = 9;
    assert_eq!(crate::regiment_move::charged_arc(&start, 0, 1), Some(Arc::Front), "the declared side");
    let (asked, shaken, log) = charge_into(start.clone(), NEW, &["Immobile"], None, 4);
    assert!(log.contains(&"Charge: a hits b in the LEFT FLANK".to_string()), "{log:#?}");
    assert_eq!((asked, shaken, flanking(&log).len()), (vec![5], [false, true], 1), "{log:#?}");
    let (asked, shaken, log) = charge(start, NEW, None, 4);
    assert_eq!((asked, shaken, flanking(&log).len()), (vec![4], [false, false], 0), "{log:#?}");
}

/// Only the unit that was charged is flanked: a charger that loses from the enemy's flank tests its plain Quality.
#[test]
fn a_charger_that_loses_tests_without_the_modifier() {
    let (asked, shaken, log) = charge(one_rank("aofr", (7.0, 0.0, -90.0), 0), NEW, None, 4);
    assert!(log.contains(&"Charge: a hits b in the LEFT FLANK".to_string()), "{log:#?}");
    assert_eq!((asked, shaken, flanking(&log).len()), (vec![4], [false, false], 0), "{log:#?}");
}

/// A charge the player placed by hand names no side yet (`Landing::hit`), so it counts as one into the front. Once the
/// placed block charge names the side it stands on, this same drop asks for a 5+ and the log says "Flanking".
#[test]
fn a_placed_flank_charge_counts_as_front_until_its_landing_names_the_side() {
    let end = frame([HALF[0] + HALF[1], 0.0], -90.0);
    let pose = BlockPose { anchor: end.to_world([0.0, HALF[1]]), facing_rad: end.facing_rad };
    let drop = Input::Placed { at: slots(&end), trails: Vec::new(), pose: Some(pose) };
    let (asked, shaken, log) = charge(one_rank("aofr", (7.0, 0.0, -90.0), 1), NEW, Some(drop), 4);
    assert_eq!((asked, shaken, flanking(&log).len()), (vec![4], [false, false], 0), "{log:#?}");
}

/// Unit "b" (`quality`, `bonus` on its roll, Shaken or not) tests after a charge into `side`, `face` on the die: the number
/// the die had to show (`None`: no die), whether it passed, and the lines about the flank.
fn roll(quality: i64, bonus: i64, shaken: bool, side: Option<Arc>, face: u8) -> (Option<i64>, bool, usize) {
    let mut st = one_rank("aofr", (0.0, 8.0, 180.0), 1);
    (st.morale_bonus[1], st.shaken[1]) = (bonus, shaken);
    let us = UnitStatic { name: "b".into(), quality, model_count: 5, ctx: Ctx { quality, ..Ctx::default() }, ..UnitStatic::default() };
    let mut tray = Tray::supplied(vec![vec![face]]);
    let mut shot = ShootResult::default();
    let args = MoraleArgs { melee: true, charged_side: side, ..MoraleArgs::default() };
    let seams = Seams { rules_epoch: NEW, tray_exact: true, ..Seams::default() };
    let run = tray_morale_step(&mut st, &vec![us; 4], 1, &args, false, seams, &mut tray, &mut shot);
    let said = tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>();
    assert_eq!(flanking(&said), flanking(&shot.log), "the table's log and the engine's say the same");
    (shot.rolls.first().map(|r| r.target), run.outcome == crate::dice::Morale::Passed, flanking(&said).len())
}

/// The modifier is on the roll, so it meets the unit's bonuses there, and a 6 always passes while a 1 always fails.
#[test]
fn it_adds_up_with_the_units_bonus_and_a_six_still_passes() {
    assert_eq!(roll(4, 1, false, Some(Arc::Rear), 5), (Some(5), true, 1), "-2 and +1");
    assert_eq!(roll(4, 1, false, Some(Arc::FlankLeft), 3), (Some(4), false, 1), "-1 and +1");
    assert_eq!(roll(6, 0, false, Some(Arc::Rear), 6), (Some(6), true, 1), "a 6 passes");
    assert_eq!(roll(2, 3, false, Some(Arc::FlankRight), 1), (Some(2), false, 1), "a 1 fails");
    assert_eq!(roll(4, 0, false, None, 4), (Some(4), true, 0), "no side named counts as the front");
}

/// A Shaken unit fails without a die, so nothing is added and nothing is said.
#[test]
fn a_shaken_unit_rolls_no_die_and_the_log_adds_nothing() {
    assert_eq!(roll(4, 0, true, Some(Arc::Rear), 6), (None, false, 0));
}

/// The other systems know no facing. Five models charge ten and wound with their first roll only, so "b" loses in every
/// system and tests: an `aof` unit on its plain Quality from every side, the same `aofr` block at the modifier.
#[test]
fn aof_units_have_no_flank() {
    for (x, z, deg, side, modifier) in CHARGES {
        for (system, target) in [("aof", 4), ("aofr", 4 - modifier)] {
            let (mut asked, mut struck) = (Vec::new(), false);
            let (_, log) = fight_rolling(one_rank(system, (x, z, deg), 0), NEW, &[], None, |kind, target| {
                if kind == "morale" { asked.push(target); }
                if std::mem::replace(&mut struck, true) { 1 } else { 6 }
            });
            assert_eq!((asked, flanking(&log).len()), (vec![target], usize::from(target != 4)), "{system} {side:?}: {log:#?}");
        }
    }
    assert_eq!([Some(Arc::Front), None].map(|side| flanking_morale(side, NEW)), [0, 0]);
}

/// The planner's estimate reads the same modifier: at Quality 3+ it holds after a charge in the front (it fails a test at
/// one half) and breaks after one in a flank or the rear; the charger itself is never flanked.
#[test]
fn the_planners_estimate_counts_the_flank() {
    for (_, _, _, side, modifier) in CHARGES {
        for (epoch, loser) in [(NEW, 1), (OLD, 1), (NEW, 0)] {
            let mut st = one_rank("aofr", (0.0, 8.0, 180.0), loser);
            let us = UnitStatic { quality: 3, model_count: 5, ctx: Ctx { quality: 3, ..Ctx::default() }, ..UnitStatic::default() };
            let (su, tu) = (wounds_left(&st, 0), wounds_left(&st, 1));
            let seams = Seams { rules_epoch: epoch, ..Seams::default() };
            expected_melee_morale(&mut st, &vec![us; 4], 0, su, 1, tu, 0, 0.0, 0.0, Some(side), seams);
            let want = [false, modifier != 0 && epoch == NEW && loser == 1];
            assert_eq!([st.shaken[0], st.shaken[1]], want, "{side:?} at {epoch}, unit {loser} loses");
        }
    }
}
