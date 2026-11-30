//! The skirmish army books word some buffs "pick up to 3 friendly units within 12"" where their mass-battle siblings say
//! "pick one" (`PENDING_EPOCH_SKIRMISH_TEXTS`, rows with `max_targets` 3). The bearer's pick (`utility_targets`) then reaches
//! three friendly units in range in Firefight, one in Grimdark Future; below the epoch the skirmish row is not in play.
//! RED: the row's max_targets overlay dropped -> the gff pick reaches one unit.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_TEXTS as E;
use crate::rules::Registries;
use crate::unit::UnitStatic;

fn bearer_buff(system: &str, epoch: u32) -> Option<crate::unit::UtilityBuff> {
    let mut p = four_unit_line().profiles.list[0].clone();
    (p.game_system, p.faction_folder) = (system.into(), "robot_legions".into());
    p.special_rules = vec!["Stealth Buff".into()];
    let st = UnitStatic::build_for(&mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))), &p, epoch);
    st.utility_buffs.into_iter().find(|b| b.name == "Stealth Buff")
}

/// The bearer (unit 0) and three friendly units within 12" of it.
fn picks(b: &crate::unit::UtilityBuff, epoch: u32) -> usize {
    let mut st = four_unit_line();
    st.player = vec![0; 4];
    st.positions = [0.0, 2.0, 6.0, 9.0].iter().map(|x| vec![[x * IN2M, 0.0, 0.0]]).collect();
    let statics = vec![UnitStatic::default()];
    utility_targets(&statics, &st, 0, b, Seams { rules_epoch: epoch, ..Seams::default() }).len()
}

#[test]
fn a_skirmish_buff_picks_three_friendly_units_from_its_epoch() {
    let gff = bearer_buff("gff", E).expect("the gff row is in play from its epoch");
    assert_eq!((gff.max_targets, picks(&gff, E)), (3, 3), "Firefight: up to 3 friendly units");
    let gf = bearer_buff("gf", E).expect("the gf row");
    assert_eq!((gf.max_targets, picks(&gf, E)), (1, 1), "Grimdark Future: one friendly unit");
    assert!(bearer_buff("gff", E - 1).is_none(), "below the epoch the skirmish row is not in play");
}

/// Three live skirmish rows read an older "up to 4" for a buff the 3.6.1 skirmish books word "up to 3": their `next` (from
/// the epoch) reads 3, the row below it keeps 4. RED: the `next` dropped -> 4 at the epoch.
#[test]
fn a_live_skirmish_row_follows_its_skirmish_text_from_the_epoch() {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    for (system, faction, rule) in [("gff", "wormhole_daemons_of_plague", "Precision Attacks Buff"),
        ("aofs", "rift_daemons_of_lust", "Morale Debuff"), ("aofs", "rift_daemons_of_plague", "Precision Attacks Buff")] {
        let mut p = four_unit_line().profiles.list[0].clone();
        (p.game_system, p.faction_folder) = (system.into(), faction.into());
        p.special_rules = vec![rule.into()];
        let at = |e: u32| UnitStatic::build_for(&mut Registries::new(&root), &p, e).utility_buffs.into_iter()
            .find(|b| b.name == rule).map(|b| b.max_targets);
        assert_eq!((at(E - 1), at(E)), (Some(4), Some(3)), "{system} {faction} {rule}");
    }
}
