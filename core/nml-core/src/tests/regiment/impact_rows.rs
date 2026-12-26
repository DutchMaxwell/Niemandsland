//! `PENDING_EPOCH_AOFR_IMPACT_ROWS` (AoF: Regiments Advanced Rules v3.6.1, Impact): a charging block rolls Impact
//! only for its living models in the two front rows, unless Fatigued. A 15-model block five files wide rolls ten
//! dice; one epoch below it keeps all fifteen. Other systems keep every living model.
use super::super::melee_landing_gaps::two_unit_melee;
use super::*;
use crate::acts::PENDING_EPOCH_AOFR_IMPACT_ROWS as NEW;
use crate::state::RegimentPose;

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
    impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
    shot.rolls.iter().filter(|r| r.kind == "attack" && r.target == 2).map(|r| r.count).collect()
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
