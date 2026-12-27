//! `PENDING_EPOCH_AOFR_IMPACT_ROWS` (AoF: Regiments Advanced Rules v3.6.1, Impact): a charging block rolls Impact
//! only for its living models in the two front rows, unless Fatigued. A 15-model block five files wide rolls ten
//! dice; one epoch below it keeps all fifteen. Other systems keep every living model.
use super::super::melee_landing_gaps::two_unit_melee;
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_IMPACT_ROWS as NEW;
use crate::state::{Kit, RegimentPose};

const OLD: u32 = NEW - 1;

fn blocks(system: &str, att: usize) -> (Vec<UnitStatic>, State) {
    let (mut statics, mut st) = two_unit_melee(att, 5, 1);
    statics[0].ctx.impact = 1;
    let list = st.profiles.list.iter().map(|p| crate::state::Profile { game_system: system.into(), ..p.clone() }).collect();
    st.profiles = Rc::new(Profiles { list, index: Default::default() });
    st.regiment = vec![Some(RegimentPose { facing_rad: 0.0, anchor: st.positions[0][0], frontage: 5, start_models: att as u16 }), None];
    (statics, st)
}

fn impact_dice(system: &str, epoch: u32, fatigued: bool) -> Vec<i64> {
    let (statics, mut st) = blocks(system, 15);
    st.fatigued[0] = fatigued;
    let mut tray = Tray::seeded(27);
    let mut shot = ShootResult::default();
    impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    shot.rolls.iter().filter(|r| r.kind == "attack" && r.target == 2).map(|r| r.count).collect()
}

fn item_carriers(st: &mut State, models: usize, entries: &[(&str, &[usize])]) {
    st.kits = vec![Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 1 }; models]), Rc::default()];
    let mut bearers = Vec::new();
    let mut rules = std::collections::BTreeMap::new();
    for (rule, slots) in entries {
        for &slot in *slots {
            bearers.push((slot, rule.to_string()));
        }
        rules.insert(rule.to_string(), slots.len() as i64);
    }
    st.bearers = vec![Rc::new(bearers), Rc::default()];
    st.carried_rules = vec![Rc::new(rules), Rc::default()];
}

fn impact_dice_with(epoch: u32, impact: i64, heavy: i64, entries: &[(&str, &[usize])]) -> Vec<i64> {
    let (mut statics, mut st) = blocks("aofr", 15);
    statics[0].ctx.impact = impact;
    statics[0].ctx.heavy_impact = heavy;
    statics[0].ctx.rules_epoch = epoch;
    item_carriers(&mut st, 15, entries);
    let mut tray = Tray::seeded(27);
    let mut shot = ShootResult::default();
    impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    shot.rolls.iter().filter(|r| r.kind == "attack" && r.target == 2).map(|r| r.count).collect()
}

fn blocks_with_hero(system: &str, att: usize, hero_impact: i64) -> (Vec<UnitStatic>, State) {
    let (mut statics, mut st) = blocks(system, att);
    let profile = st.profiles.list[0].clone();
    st.profiles = Rc::new(Profiles { list: vec![profile.clone(), profile.clone(), profile], index: Default::default() });
    let mut keys = st.roster.keys.clone();
    keys.push("h".into());
    st.roster = Rc::new(Roster { keys, index: Default::default(), profile: vec![0, 1, 2] });
    st.alive.push(1);
    st.shaken.push(false);
    st.fatigued.push(false);
    st.in_cover.push(false);
    st.player.push(st.player[0]);
    st.attached = Rc::new(vec![vec![2], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, Some(0)]);
    st.positions.push(vec![st.positions[0][0]]);
    st.wounds.push(vec![1]);
    let mut radii = (*st.radii).clone();
    radii.push(vec![0.6 * IN2M]);
    st.radii = Rc::new(radii);
    st.regiment.push(None);
    statics.push(UnitStatic {
        name: "Hero".into(),
        model_count: 1,
        wounds_max: vec![1],
        ctx: Ctx { impact: hero_impact, quality: 4, defense: 4, tough: 1, ..Default::default() },
        ..Default::default()
    });
    (statics, st)
}

fn impact_lines(epoch: u32, entries: &[(&str, &[usize])], hero_impact: i64) -> Vec<String> {
    let (mut statics, mut st) = blocks_with_hero("aofr", 15, hero_impact);
    statics[0].ctx.impact = 1;
    statics[0].ctx.rules_epoch = epoch;
    item_carriers(&mut st, 15, entries);
    let mut tray = Tray::supplied(Vec::new());
    let mut shot = ShootResult::default();
    impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    tray.all_lines().into_iter().map(|l| l.text).filter(|l| l.contains("Impact(")).map(|l| l.split(" →").next().unwrap_or_default().to_string()).collect()
}

fn estimate(epoch: u32, impact: i64, heavy: i64, entries: &[(&str, &[usize])]) -> (Ctx, Ctx) {
    let (mut statics, mut st) = blocks("aofr", 15);
    statics[0].ctx.impact = impact;
    statics[0].ctx.heavy_impact = heavy;
    statics[0].ctx.rules_epoch = epoch;
    if !entries.is_empty() {
        item_carriers(&mut st, 15, entries);
    }
    (ctx_of_melee(&statics[0], &st, 0, epoch), ctx_of(&statics[1], &st, 1))
}

#[test]
fn a_fifteen_model_block_rolls_only_its_ten_front_row_dice_from_the_epoch() {
    assert_eq!(impact_dice("aofr", NEW, false), [10], "15 models, 5 files: two front rows of 5 = 10 dice");
    assert_eq!(impact_dice("aofr", OLD, false), [15], "the old leg keeps all living models");
}

#[test]
fn a_fatigued_block_rolls_no_impact_dice() {
    assert!(impact_dice("aofr", NEW, true).is_empty());
    assert!(impact_dice("aofr", OLD, true).is_empty());
}

#[test]
fn other_systems_keep_every_living_model_at_the_epoch() {
    for system in ["gf", "aof", "gff", "aofs"] {
        assert_eq!(impact_dice(system, NEW, false), [15], "{system}");
    }
}

#[test]
fn the_estimator_prices_the_same_front_rows_for_aofr() {
    let (statics, st) = blocks("aofr", 15);
    let new = ctx_of_melee(&statics[0], &st, 0, NEW);
    let old = ctx_of_melee(&statics[0], &st, 0, OLD);
    let def = ctx_of(&statics[1], &st, 1);
    assert!(crate::combat::impact_ev(&new, &def) < crate::combat::impact_ev(&old, &def));
}

#[test]
fn item_impact_rolls_for_its_carriers_in_the_striking_rows_only() {
    let all: Vec<usize> = (0..15).collect();
    let entries = [("Impact", all.as_slice())];
    assert_eq!(impact_dice_with(NEW, 1, 0, &entries), [10], "every model carries Impact(1) by an item: two rows = 10");
    assert_eq!(impact_dice_with(OLD, 1, 0, &entries), [15], "one epoch below keeps all living carriers");
}

#[test]
fn item_impact_counts_a_carrier_in_the_striking_rows_by_slot() {
    let third = [12usize];
    let first = [0usize];
    assert_eq!(impact_dice_with(NEW, 1, 0, &[("Impact", third.as_slice())]), Vec::<i64>::new(), "row three does not strike");
    assert_eq!(impact_dice_with(NEW, 1, 0, &[("Impact", first.as_slice())]), [1], "row one strikes");
}

#[test]
fn item_heavy_impact_counts_only_its_carriers_in_the_striking_rows() {
    let carriers = [0usize, 1, 12];
    let entries = [("Heavy Impact", carriers.as_slice())];
    assert_eq!(impact_dice_with(NEW, 0, 3, &entries), [6], "two of three Heavy Impact(3) carriers strike");
    assert_eq!(impact_dice_with(OLD, 0, 3, &entries), [9], "one epoch below keeps all three");
}

#[test]
fn the_estimate_counts_item_carriers_only_in_the_striking_rows() {
    let all: Vec<usize> = (0..15).collect();
    let (new_item, def) = estimate(NEW, 1, 0, &[("Impact", all.as_slice())]);
    let (new_own, _) = estimate(NEW, 1, 0, &[]);
    let (old_item, _) = estimate(OLD, 1, 0, &[("Impact", all.as_slice())]);
    assert_eq!((new_item.impact_models, new_item.impact_bearers), (Some(10), Some(10)));
    assert_eq!(crate::combat::impact_ev(&new_item, &def), crate::combat::impact_ev(&new_own, &def), "same as the unit's own Impact(1): 10 dice");
    assert_eq!((old_item.impact_models, old_item.impact_bearers), (None, Some(15)));
    assert!(crate::combat::impact_ev(&new_item, &def) < crate::combat::impact_ev(&old_item, &def));

    let third = [12usize];
    let first = [0usize];
    let (third_item, _) = estimate(NEW, 1, 0, &[("Impact", third.as_slice())]);
    let (first_item, _) = estimate(NEW, 1, 0, &[("Impact", first.as_slice())]);
    assert_eq!(third_item.impact_bearers, Some(0));
    assert_eq!(crate::combat::impact_ev(&third_item, &def), 0.0, "a carrier in row three adds no die");
    assert_eq!(first_item.impact_bearers, Some(1));
    let mut one = first_item;
    one.impact_models = None;
    one.impact_bearers = None;
    one.models = 1;
    assert_eq!(crate::combat::impact_ev(&first_item, &def), crate::combat::impact_ev(&one, &def), "one Impact die");

    let three = [0usize, 1, 12];
    let (heavy_item, _) = estimate(NEW, 0, 3, &[("Heavy Impact", three.as_slice())]);
    assert_eq!(heavy_item.heavy_impact_bearers, Some(2));
    let mut six = heavy_item;
    six.impact_models = None;
    six.heavy_impact_bearers = Some(2);
    assert_eq!(crate::combat::impact_ev(&heavy_item, &def), crate::combat::impact_ev(&six, &def), "two Heavy Impact(3) carriers = 6 dice");
}

#[test]
fn the_impact_line_names_the_rating_of_those_who_give_dice() {
    let rear = [10usize, 11, 12, 13, 14];
    let entries = [("Impact", rear.as_slice())];
    assert_eq!(impact_lines(NEW, &entries, 2), ["Att: Impact(2) rolls 2 dice"], "only the joined Hero gives dice at 210");
    assert_eq!(impact_lines(OLD, &entries, 2), ["Att: Impact(1) rolls 7 dice"], "at 209 the host's rear carriers still give dice");
}
