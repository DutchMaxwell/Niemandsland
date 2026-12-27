//! `PENDING_EPOCH_AOFR_BRACE_FRONT` (AoF: Regiments Advanced Rules v3.6.1, Brace, p.15; spec RG-22): the living bearers in a
//! regiment's two striking rows, and a Hero beside the block, each take their rating off the Impact dice of a charge into the
//! front. Charged in a flank or the rear, or Fatigued, the block braces nobody.
use super::front_rows_strike::fight;
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_BRACE_FRONT as NEW;
use crate::regiment::Arc;
use crate::rules::Registries;

/// "a", `n` models five wide with Brace(1) on `bearers` of them, and "b", whose five models bring 15 Impact dice.
fn braced(n: usize, bearers: i64) -> (State, Vec<UnitStatic>) {
    let (st, mut statics) = fight("aofr", n);
    statics[1].ctx.impact = 3;
    (statics[0].ctx.brace_models, statics[0].ctx.brace_impact_per_model, statics[0].brace_rule) = (bearers, Some(1), "Brace".into());
    (st, statics)
}

/// The Impact dice of "b" charging "a" on `side` at `epoch`, and the engine's lines about Brace.
fn charged(st: &State, statics: &[UnitStatic], side: Option<Arc>, epoch: u32) -> (i64, Vec<String>) {
    let mut statics = statics.to_vec();
    statics.iter_mut().for_each(|u| u.ctx.rules_epoch = epoch);
    let (mut next, mut tray, mut shot) = (st.clone(), Tray::seeded(5), ShootResult::default());
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    impact_phase(&statics, &mut next, 1, 0, &mut tray, &mut shot, 7.0, &ChargeClosest::uniform(true).into_side(side), seams);
    let dice = shot.rolls.iter().filter(|r| r.kind == "attack" && r.target == 2).map(|r| r.count).sum();
    (dice, shot.log.into_iter().filter(|l| l.starts_with("Brace")).collect())
}

/// Ten bearers take ten dice off; five more in the third row add nothing, one epoch below they did.
#[test]
fn only_the_bearers_in_the_striking_rows_brace() {
    for (n, dice, below) in [(5, 10, 10), (10, 5, 5), (15, 5, 0)] {
        let (st, statics) = braced(n, n as i64);
        assert_eq!((charged(&st, &statics, None, NEW).0, charged(&st, &statics, None, NEW - 1).0), (dice, below), "{n} bearers");
    }
    let (mut st, statics) = braced(15, 15);
    assert_eq!(charged(&st, &statics, None, NEW).1, ["Brace: a takes 10 Impact dice off b"]);
    st.regiment[0] = None;
    assert_eq!(charged(&st, &statics, None, NEW).0, 0, "no block: every bearer counts");
}

/// Fifteen models, four of them with a spear: the kits say in which row they stand. Without kits all four count.
#[test]
fn a_brace_weapon_counts_where_its_bearer_stands() {
    let (mut st, mut statics) = braced(15, 4);
    statics[0].brace_weapons = vec!["Spear".into()];
    assert_eq!(charged(&st, &statics, None, NEW).0, 11, "no kits: the number of bearers");
    st.kit_names = vec![Rc::new(vec!["Sword".into(), "Spear".into()]), Rc::default(), Rc::default(), Rc::default()];
    for (slots, dice) in [([0, 1, 2, 3], 11), ([0, 9, 10, 14], 13), ([10, 11, 12, 13], 15)] {
        let kit = |m: usize| crate::state::Kit { weapons: vec![u16::from(slots.contains(&m))], equipment: 0, wounds_max: 1 };
        st.kits = vec![Rc::new((0..15).map(kit).collect()), Rc::default(), Rc::default(), Rc::default()];
        assert_eq!(charged(&st, &statics, None, NEW).0, dice, "spears at {slots:?}");
        assert_eq!(charged(&st, &statics, None, NEW - 1).0, 11, "one epoch below, spears at {slots:?}");
    }
}

/// A list without loadouts has kits that name no weapon; and a unit built from a list knows its Brace weapons by name.
#[test]
fn a_kit_without_weapons_says_nothing_about_brace() {
    let (mut st, mut statics) = braced(15, 4);
    statics[0].brace_weapons = vec!["Spear".into()];
    st.kits = vec![Rc::new(vec![crate::state::Kit { wounds_max: 1, ..Default::default() }; 15]), Rc::default(), Rc::default(), Rc::default()];
    st.kit_names = vec![Rc::default(); 4];
    assert_eq!(charged(&st, &statics, None, NEW).0, 11);
    let list: Profile = serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "game_system": "aofr", "model_count": 10, "weapons": [
        {"name": "Sword", "range": 0, "attacks": 1, "count": 6}, {"name": "Spear", "range": 0, "attacks": 1, "count": 4, "rules": ["Brace(1)"]}]})).unwrap();
    let built = UnitStatic::build_for(&mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))), &list, NEW);
    assert_eq!((built.brace_weapons, built.ctx.brace_models), (vec!["Spear".to_string()], 4));
}

#[test]
fn a_charge_into_a_flank_or_the_rear_is_not_braced() {
    let (mut st, statics) = braced(10, 10);
    for (side, name) in [(Arc::FlankLeft, "LEFT FLANK"), (Arc::FlankRight, "RIGHT FLANK"), (Arc::Rear, "REAR")] {
        assert_eq!(charged(&st, &statics, Some(side), NEW), (15, vec![format!("Brace: no effect, a was charged in the {name}")]));
        assert_eq!(charged(&st, &statics, Some(side), NEW - 1).0, 5, "{name}, one epoch below");
    }
    assert_eq!(charged(&st, &statics, Some(Arc::Front), NEW).0, 5);
    st.fatigued[0] = true;
    for side in [Arc::Front, Arc::Rear] {
        assert_eq!(charged(&st, &statics, Some(side), NEW), (15, vec!["Brace: no effect, a is Fatigued".to_string()]));
    }
}

/// A joined Hero with Brace(2) beside a block of ten bearers (his 32 mm base does not fit): ten and two.
#[test]
fn a_hero_beside_the_block_braces_too() {
    let (mut st, mut statics) = braced(10, 10);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![2], vec![], vec![], vec![]]), Rc::new(vec![None, None, Some(0), None]));
    let mut list = st.profiles.list.clone();
    (list[2].base_w_mm, list[2].base_d_mm) = (32.0, 32.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    (st.positions[2], st.alive[2], st.wounds[2]) = (vec![st.positions[0][0]], 1, vec![1]);
    Rc::make_mut(&mut st.radii)[2] = vec![0.016];
    (statics[2].ctx.brace_models, statics[2].ctx.brace_impact_per_model, statics[2].brace_rule) = (1, Some(2), "Brace".into());
    assert_eq!(charged(&st, &statics, None, NEW).0, 3);
}

/// The computer reckons with the same dice.
#[test]
fn the_estimate_counts_the_same_brace() {
    let price = |n: usize, bearers: i64, side: Option<Arc>, epoch: u32| {
        let (st, mut statics) = braced(n, bearers);
        statics.iter_mut().for_each(|u| (u.ctx.rules_epoch, u.ctx.v36_rules) = (epoch, true));
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        ChargeClosest::uniform(true).into_side(side).estimate(&statics, &st, 1, 0, seams, 7.0, &mut Scratch::default()).0
    };
    let [none, ten] = [0, 10].map(|bearers| price(15, bearers, None, NEW));
    assert!(ten < none - 0.1, "{ten} {none}");
    assert_eq!(price(15, 15, None, NEW), ten, "the third row does not brace");
    assert!(price(15, 15, None, NEW - 1) < ten - 0.1, "one epoch below it does");
    for side in [Arc::FlankLeft, Arc::FlankRight, Arc::Rear] {
        assert_eq!(price(15, 15, Some(side), NEW), none, "{side:?}");
    }
}

/// A Fatigued block braces nobody on the tray, and the computer reckons so. Loose models and the epoch below keep their price.
#[test]
fn the_estimate_knows_that_a_fatigued_block_does_not_brace() {
    let price = |bearers: i64, fatigued: bool, block: bool, epoch: u32| {
        let (mut st, mut statics) = braced(10, bearers);
        if !block { st.regiment = vec![None; 4]; }
        st.fatigued[0] = fatigued;
        statics.iter_mut().for_each(|u| (u.ctx.rules_epoch, u.ctx.v36_rules) = (epoch, true));
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        ChargeClosest::uniform(true).into_side(None).estimate(&statics, &st, 1, 0, seams, 7.0, &mut Scratch::default()).0
    };
    assert_eq!(price(10, true, true, NEW), price(0, true, true, NEW), "a Fatigued block");
    assert!(price(10, false, true, NEW) < price(0, false, true, NEW) - 0.1, "a fresh one braces");
    assert_eq!(price(10, true, true, NEW - 1), price(10, false, true, NEW - 1), "one epoch below");
    assert_eq!(price(10, true, false, NEW), price(10, false, false, NEW), "loose models");
}
