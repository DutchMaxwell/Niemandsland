//! The computer's Advance and Rush have the player's limit in Difficult Terrain (`start_step_limit`): 6" after the rolled inches.
use super::joined_allowance::seams;
use super::joined_passage::board;
use super::start_step_limit::{rolled, unit, PLAIN};
use super::*;
use crate::activation::{check_move, Check, Drop};
use crate::acts::PENDING_EPOCH_START_STEP_LIMIT as NEW;
use crate::terrain::{Terrain, FOREST};

/// A wood from one table edge to the other, from `cells.start * 3` to `cells.end * 3` inches ahead: no way leads round it.
pub(super) fn belt(cells: std::ops::Range<i32>) -> Terrain {
    board(vec![], cells.flat_map(|x| (0..30).map(move |z| [f64::from(15 + x), f64::from(z), f64::from(FOREST)])).collect())
}

/// The inches each model gets ahead in the computer's Rush from `from` inches, the squad's two first, then the Hero.
fn gets(own: [f64; 2], t: &Terrain, from: f64, epoch: u32) -> Vec<f64> { gets_from(unit(PLAIN, epoch), own, t, from, epoch) }

fn gets_from((mut st, statics): (State, Vec<UnitStatic>), own: [f64; 2], t: &Terrain, from: f64, epoch: u32) -> Vec<f64> {
    st.positions[..2].iter_mut().flatten().for_each(|p| p[0] = from * IN2M);
    let action = Action { kind: RUSH, unit: st.key(0).to_string(), dest: Some([25.0 * IN2M, 0.0, 0.0]), shoot: None, charge: None, patient: false,
        split: None, traced: Some(rolled(&st, own).traced()), teleport: None };
    let after = resolve_on_board(&statics, &st, &action, t, seams(epoch)).expect("a Rush");
    assert!(after.walk_start.is_none(), "the inches are gone with the move");
    after.positions[..2].iter().flatten().map(|p| p[0] / IN2M - from).collect()
}

fn most(goes: &[f64]) -> f64 { goes.iter().copied().fold(0.0, f64::max) }

#[test]
fn the_rolled_inches_come_on_top_of_the_six() {
    for (name, t) in [("beyond the roll", belt(1..2)), ("the whole way", belt(-1..6))] {
        for (roll, epoch, cap) in [(3.0, NEW, 9.0), (6.0, NEW, 12.0), (3.0, NEW - 1, 6.0)] {
            let goes = gets([roll; 2], &t, 0.0, epoch);
            assert!((most(&goes) - cap).abs() < 0.1, "{name}, {roll} rolled at {epoch}: {goes:?}");
        }
    }
}

#[test]
fn a_wood_left_with_the_roll_limits_nothing_after_it() {
    let t = belt(-1..0);
    for (roll, epoch, cap) in [(3.0, NEW, 15.0), (1.0, NEW, 7.0), (3.0, NEW - 1, 6.0)] {
        let goes = gets([roll; 2], &t, -1.0, epoch);
        assert!((most(&goes) - cap).abs() < 0.1, "{roll} rolled at {epoch}: {goes:?}");
    }
}

#[test]
fn a_joined_hero_without_the_rule_keeps_his_six() {
    let goes = gets([3.0, 0.0], &belt(1..2), 0.0, NEW);
    assert!(goes[2] <= 6.05 && most(&goes[..2]) <= 9.05, "{goes:?}");
}

/// A unit that counts as in Difficult Terrain wherever it goes: 6" and the roll, for the computer as for the player's drop.
#[test]
fn a_unit_treated_as_in_difficult_terrain_has_the_same_limit() {
    let open = super::lent_moves::open_ground();
    let mired = |epoch| {
        let (mut st, statics) = unit(PLAIN, epoch);
        for u in [0, 1] {
            st.buffs[u].push(mods::LiveMod { grants_rule: Rc::from(mods::DIFFICULT_TERRAIN_GRANT), attackers: false, name: Rc::from("Mire"), ..super::joined_charge::rapid_charge_mark() });
        }
        (st, statics)
    };
    for (roll, epoch, cap) in [(3.0, NEW, 9.0), (0.0, NEW, 6.0), (3.0, NEW - 1, 6.0)] {
        let goes = gets_from(mired(epoch), [roll; 2], &open, 0.0, epoch);
        assert!((most(&goes) - cap).abs() < 0.1, "{roll} rolled at {epoch}: {goes:?}");
        let (st, statics) = mired(epoch);
        let stands = |inches: f64| {
            let placed = st.positions[..2].iter().flatten().map(|p| [p[0] + inches * IN2M, p[1], p[2]]).collect();
            let drop = Drop { mode: RUSH, placed, bounding_in: rolled(&st, [roll; 2]), ..Default::default() };
            matches!(check_move(&statics, &st, 0, seams(epoch), &open, &drop, true), Check::Ok { .. })
        };
        assert!(stands(cap) && !stands(cap + 0.5), "the player's drop, {roll} rolled at {epoch}");
    }
}
