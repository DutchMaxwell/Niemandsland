//! `PENDING_EPOCH_AOFR_FULL_ROWS` (AoF: Regiments Advanced Rules v3.6.1, Melee Resolution and Melee Morale Tests): each
//! unit's melee total is the wounds it took plus the number of full rows the ENEMY unit has (rows are whole multiples of
//! the front row at the start, a unit that started with one model always has one full row); the higher total loses, a
//! tie tests nobody, and a unit can lose without taking a wound. Both sides strike with nothing here, so the wounds each
//! took are the table's pre-melee tally the call hands in.
use super::super::melee_landing_gaps::two_unit_melee;
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_FULL_ROWS as NEW;
use crate::state::RegimentPose;

const OLD: u32 = NEW - 1;

/// "Att" (`att` models) charges "Def" (`def` models), both blocks five files wide in `system`, neither with a melee
/// weapon.
fn blocks(system: &str, att: usize, def: usize) -> (Vec<UnitStatic>, State) {
    let (mut statics, mut st) = two_unit_melee(att, def, 1);
    statics.iter_mut().for_each(|s| s.melee.clear());
    let list = st.profiles.list.iter().map(|p| crate::state::Profile { game_system: system.into(), ..p.clone() }).collect();
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    st.regiment = [att, def].iter().enumerate()
        .map(|(u, &n)| Some(RegimentPose { facing_rad: 0.0, anchor: st.positions[u][0], frontage: 5, start_models: n as u16 }))
        .collect();
    (statics, st)
}

/// The melee's loser and its result line when Att took `taken[0]` and Def took `taken[1]` wounds before the strikes.
fn resolve(system: &str, sizes: (usize, usize), taken: [i64; 2], epoch: u32) -> (Option<usize>, String) {
    let (statics, mut st) = blocks(system, sizes.0, sizes.1);
    let mut tray = Tray::supplied((0..24).map(|_| vec![1u8; 24]).collect());
    let mut shot = ShootResult::default();
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    let (loser, _) = tray_charge_closest(&statics, &mut st, 0, 1, seams, &mut tray, &mut shot, 1.0, &ChargeClosest::uniform(true), Cover::Recorded(None),
        0, taken[0], taken[1], None);
    let line = tray.all_lines().into_iter().map(|l| l.text).find(|l| l.starts_with("Melee result:")).unwrap_or_default();
    (loser, line)
}

/// ADV 833-839: ten Infantrymen (two full rows) charge eight Skeletons (one full row); the Skeletons take 1 wound, the
/// Infantrymen none: 1 + 2 = 3 against 0 + 1 = 1, the Skeletons lose.
#[test]
fn the_book_example_counts_the_enemys_full_rows() {
    let (loser, line) = resolve("aofr", (10, 8), [0, 1], NEW);
    assert_eq!(loser, Some(1), "{line}");
    assert_eq!(line, "Melee result: Att took 0 + 1 enemy row = 1, Def took 1 (self-inflicted: 1) + 2 enemy rows = 3 — Def loses the melee");
}

/// ADV 819-822: a unit can lose without taking a wound; one epoch below, the same melee is a draw.
#[test]
fn a_unit_can_lose_without_taking_a_wound_from_the_epoch() {
    assert_eq!(resolve("aofr", (10, 8), [0, 0], NEW).0, Some(1), "two rows against one");
    let (loser, line) = resolve("aofr", (10, 8), [0, 0], OLD);
    assert_eq!(loser, None);
    assert_eq!(line, "Melee result: Att took 0, Def took 0 — a draw — no morale test");
}

/// ADV 822-823 and 831-832: units that start with only 1 model always count as having one full row; one row each is a tie.
#[test]
fn a_one_model_start_has_one_full_row() {
    let (loser, line) = resolve("aofr", (1, 1), [0, 0], NEW);
    assert_eq!(loser, None, "{line}");
    assert_eq!(line, "Melee result: Att took 0 + 1 enemy row = 1, Def took 0 + 1 enemy row = 1 — a draw — no morale test");
}

/// The other systems have no full rows: the same blocks in AoF keep the plain wound count at the epoch.
#[test]
fn aof_counts_no_rows_at_the_epoch() {
    let (loser, line) = resolve("aof", (10, 8), [0, 0], NEW);
    assert_eq!(loser, None);
    assert_eq!(line, "Melee result: Att took 0, Def took 0 — a draw — no morale test");
}

/// The planner's estimate (`expected_melee_morale`) reads the same totals: with no wounds either way, the eight
/// Skeletons (one row against two) lose and, at Quality 4+, are Shaken from the epoch; one epoch below nobody tests.
#[test]
fn the_planners_estimate_counts_the_enemys_full_rows() {
    for (epoch, shaken) in [(NEW, true), (OLD, false)] {
        let (mut statics, mut st) = blocks("aofr", 10, 8);
        statics[1].quality = 4;   // Quality 4+: the estimate fails a test at 0.5
        let (su, tu) = (wounds_left(&st, 0), wounds_left(&st, 1));
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        expected_melee_morale(&mut st, &statics, 0, su, 1, tu, 0, 0.0, 0.0, None, seams);
        assert_eq!((st.shaken[0], st.shaken[1]), (false, shaken), "at {epoch}");
    }
}

