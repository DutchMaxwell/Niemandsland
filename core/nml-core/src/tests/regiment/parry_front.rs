//! `PENDING_EPOCH_AOFR_PARRY_FRONT` (AoF: Regiments Advanced Rules v3.6.1, Parry, p.16; spec RG-23): Parry rolls against the
//! hits of a unit that charges into the front. Charged in a flank or the rear it rolls nothing, and a charger never parries
//! the strike back. All of the unit's bearers count, not only the striking rows.
use super::charge_align::{duel, fight_rolling};
use super::front_rows_strike::fight;
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_PARRY_FRONT as NEW;
use crate::regiment::Arc;

const NO_DICE: &str = "rolls no dice - it parries only a charge into its front";

/// The lines about Parry of a whole charge into "b", which has Parry(1): every strike hits, every save holds, no hit is parried.
fn charge(st: State, epoch: u32) -> Vec<String> {
    let (_, log) = fight_rolling(st, epoch, &["Parry(1)"], None, |kind, _| if kind == "parry" { 1 } else { 6 });
    log.into_iter().filter(|l| l.starts_with("Parry")).collect()
}

/// Ten models five wide charge ten: ten hits, so ten dice from the front and none from a flank or the rear.
#[test]
fn only_a_charge_into_the_front_is_parried() {
    for (x, z, deg, front) in [(0.0, 8.0, 180.0, true), (7.0, 0.0, -90.0, false), (-7.0, 0.0, 90.0, false), (0.0, -8.0, 0.0, false)] {
        let want = if front { "Parry: b rolls 10 dice and cancels 0 strike hits".to_string() } else { format!("Parry: b {NO_DICE}") };
        assert_eq!(charge(duel("aofr", x, z, deg), NEW), [want], "from ({x}, {z})");
        assert_eq!(charge(duel("aofr", x, z, deg), NEW - 1), [""; 0], "from ({x}, {z}), one epoch below the rule is not read");
    }
    assert_eq!(charge(duel("aof", 7.0, 0.0, -90.0), NEW), ["Parry: b rolls 10 dice and cancels 0 strike hits"], "another system parries every strike");
}

/// "a" (fifteen models) charges "b" (five), `parry` = who has Parry(1): how many dice each rolled in the melee on `side`.
fn dice(side: Option<Arc>, parry: usize, front_only: bool) -> (Vec<(String, i64)>, usize) {
    let (mut st, mut statics) = fight("aofr", 15);
    // "b" strikes back in two phases, first with Counter and then with its other weapon
    let second = statics[1].melee[0].clone();
    statics[1].melee[0].counter = true;
    statics[1].melee.push(ShootProfile { name: "Blade".into(), ..second });
    statics.iter_mut().for_each(|u| (u.ctx.quality, u.ctx.defense) = (2, 2));   // both sides hit, and "b" lives to strike twice
    (statics[parry].ctx.parry_dice, statics[parry].ctx.v36_rules) = (1, true);
    statics.iter_mut().for_each(|u| u.ctx.parry_front_only = front_only);
    let (mut tray, mut shot) = (Tray::seeded(11), ShootResult::default());
    let seams = Seams { rules_epoch: crate::acts::PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE, tray_exact: true, ..Seams::default() };
    tray_charge_closest(&statics, &mut st, 0, 1, seams, &mut tray, &mut shot, 1.0, &ChargeClosest::uniform(true).into_side(side), Cover::Recorded(None), 0, 0, 0);
    let rolled = shot.rolls.iter().filter(|r| r.kind == "parry").map(|r| (r.owner.clone(), r.count)).collect();
    (rolled, shot.log.iter().filter(|l| l.ends_with(NO_DICE)).count())
}

#[test]
fn a_charger_never_parries_the_strike_back() {
    let (rolled, said) = dice(Some(Arc::Front), 0, true);
    assert!(rolled.is_empty() && said == 1, "{rolled:?} {said}");
    let (rolled, said) = dice(Some(Arc::Front), 0, false);
    assert!(rolled.len() == 2 && rolled.iter().all(|r| r.0 == "a") && said == 0, "without the word 'front' it does: {rolled:?} {said}");
}

#[test]
fn the_side_of_the_charge_decides_on_the_dice() {
    for (side, front) in [(None, true), (Some(Arc::Front), true), (Some(Arc::FlankLeft), false), (Some(Arc::FlankRight), false), (Some(Arc::Rear), false)] {
        let (rolled, said) = dice(side, 1, true);
        assert_eq!((rolled.len(), said), if front { (1, 0) } else { (0, 1) }, "{side:?}: {rolled:?}");
        assert_eq!(dice(side, 1, false).0.len(), 1, "{side:?} without the word 'front'");
    }
}

/// Five models charge fifteen, five wide, and hit more than ten times: a die for every hit, though only ten bearers stand in the
/// striking rows; Fatigued or not.
#[test]
fn every_bearer_parries_not_only_the_striking_rows() {
    for tired in [false, true] {
        let (mut st, mut statics) = fight("aofr", 15);
        statics[1].melee = vec![gun("CCW", 14, 0)];
        statics[1].ctx.quality = 2;
        (statics[0].ctx.parry_dice, statics[0].ctx.v36_rules, statics[0].ctx.parry_front_only, st.fatigued[0]) = (1, true, true, tired);
        let (mut tray, mut shot) = (Tray::seeded(3), ShootResult::default());
        let seams = Seams { rules_epoch: NEW, tray_exact: true, ..Seams::default() };
        tray_charge_closest(&statics, &mut st, 1, 0, seams, &mut tray, &mut shot, 1.0, &ChargeClosest::uniform(true).into_side(Some(Arc::Front)), Cover::Recorded(None), 0, 0, 0);
        let hits = shot.rolls.iter().find(|r| r.kind == "attack" && r.owner == "b").unwrap().faces.iter().filter(|&&f| f >= 2).count() as i64;
        let parry = shot.rolls.iter().find(|r| r.kind == "parry").unwrap().count;
        assert!(hits > 10 && parry == hits, "{hits} hits, {parry} dice, Fatigued {tired}");
    }
}

/// The estimate prices what the dice do: Parry takes hits off a charge into the front, and off nothing else.
#[test]
fn the_estimate_counts_parry_only_for_a_charge_into_the_front() {
    let price = |parry: i64, side: Option<Arc>| {
        let (st, mut statics) = fight("aofr", 10);
        (statics[1].ctx.parry_dice, statics[1].ctx.v36_rules, statics[1].ctx.parry_front_only) = (parry, true, true);
        let seams = Seams { rules_epoch: NEW, ..Seams::default() };
        ChargeClosest::uniform(true).into_side(side).estimate(&statics, &st, 0, 1, seams, 1.0, &mut Scratch::default()).0
    };
    for side in [None, Some(Arc::Front)] {
        assert!(price(1, side) < price(0, side) - 0.01, "{side:?}");
    }
    for side in [Some(Arc::FlankLeft), Some(Arc::FlankRight), Some(Arc::Rear)] {
        assert_eq!(price(1, side), price(0, side), "{side:?}");
    }
    let (_, statics) = fight("aofr", 10);
    let strike = |parry: i64, charging: bool| {
        let def = Ctx { parry_dice: parry, v36_rules: true, parry_front_only: true, models: 10, ..statics[0].ctx };
        crate::combat::melee_ev(&statics[1].melee, &[5], &statics[1].ctx, &def, charging, 0.0)
    };
    assert!(strike(1, true) < strike(0, true) - 0.01, "a charge");
    assert_eq!(strike(1, false), strike(0, false), "a strike back");
}
