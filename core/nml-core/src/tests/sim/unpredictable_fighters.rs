//! AoF Eternal Wardens and GF War Disciples 3.6.1. One die, only the bearers get its result.
use super::lent_rules::table;
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

const WARDENS: (&str, &str) = ("aof", "eternal_wardens");
const FIGHTER: &str = "Unpredictable Fighter";

fn fight(book: (&str, &str), host: bool, hero: bool, epoch: u32, face: u8, charge: bool) {
    let host_rules: &[&str] = if host { &[FIGHTER] } else { &[] };
    let hero_rules: &[&str] = if hero { &["Hero", FIGHTER] } else { &["Hero"] };
    let (mut units, mut st) = table(book, host_rules, hero_rules, epoch);
    st.positions = [0.0, 4.0, 2.0, 15.0].map(|x| vec![[x * IN2M, 0.0, 0.0]]).to_vec();
    st.wounds[2] = vec![12];
    for u in &mut units[..2] {
        u.model_count = 1;
        u.melee[0].attacks = 1;
        u.melee[0].count = 1;
        u.melee[0].ap = 0;
    }
    let rolls = if epoch >= NEW { host || hero } else { host && hero };
    let mut feed = vec![vec![6], vec![6], vec![4], vec![4]];
    if rolls {
        feed.insert(0, vec![face]);
    }
    let mut tray = Tray::supplied(feed);
    let mut shot = ShootResult::default();
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
    strike_phase(&units, &mut st, 0, 2, charge, 4.0, seams, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
    let lines = tray.all_lines();
    let mentions = lines.iter().filter(|l| l.text.starts_with(FIGHTER)).count();
    let actual: Vec<_> = shot.rolls.iter().map(|r| (r.owner.as_str(), r.target, r.faces.as_slice())).collect();
    assert_eq!(mentions, usize::from(rolls), "{actual:?}");
    assert_eq!(tray.feed().unwrap().mismatch, None, "{actual:?}");
    if rolls {
        assert_eq!(actual[0], (if host { "a" } else { "ah" }, 2, &[face][..]));
    }
    let hits = [host, hero].map(|has| if rolls && has && face > 3 { 3 } else { 4 });
    let saves = [host, hero].map(|has| if rolls && has && face <= 3 { 5 } else { 4 });
    let targets: Vec<_> = actual.iter().skip(usize::from(rolls)).map(|r| r.1).collect();
    assert_eq!(targets, [hits[0], hits[1], saves[0], saves[1]], "{actual:?}");
}

#[test]
fn paladins_rolling_with_a_plain_warden_knight() {
    for epoch in [OLD, NEW] {
        for face in [3, 4] {
            fight(WARDENS, true, false, epoch, face, true);
        }
    }
}

#[test]
fn a_joined_fighter_rolls_on_a_strike_back_and_keeps_the_bonus() {
    for epoch in [OLD, NEW] {
        for face in [3, 4] {
            fight(WARDENS, false, true, epoch, face, false);
        }
    }
}

#[test]
fn two_bearers_share_the_same_die_and_plain_units_roll_none() {
    for epoch in [OLD, NEW] {
        for face in [3, 4] {
            fight(WARDENS, true, true, epoch, face, true);
            fight(WARDENS, false, false, epoch, face, true);
        }
    }
}

#[test]
fn war_mutated_cultists_do_not_lend_their_roll_to_the_champion() {
    for face in [3, 4] {
        fight(("gf", "war_disciples"), true, false, NEW, face, true);
    }
}

#[test]
fn the_counter_and_the_rest_of_the_reply_use_one_fighter_roll() {
    for hero_only in [false, true] {
        let host: &[&str] = if hero_only { &[] } else { &[FIGHTER] };
        let (mut units, mut st) = table(WARDENS, host, &["Hero", FIGHTER], NEW);
        st.positions = [0.0, 4.0, 2.0, 15.0].map(|x| vec![[x * IN2M, 0.0, 0.0]]).to_vec();
        st.wounds[2] = vec![12];
        for u in &mut units[..2] {
            u.model_count = 1;
            u.melee[0].attacks = 1;
            u.melee[0].count = 1;
            u.melee[0].ap = 0;
        }
        units[0].melee[0].counter = true;
        let mut feed = vec![vec![6], vec![4], vec![6], vec![4]];
        feed.insert(if hero_only { 2 } else { 0 }, vec![4]);
        let mut tray = Tray::supplied(feed);
        let mut shot = ShootResult::default();
        let seams = Seams { rules_epoch: NEW, hero_attach: true, tray_exact: true, ..Seams::default() };
        for set in [StrikeSet::CounterOnly, StrikeSet::NonCounter] {
            strike_phase(&units, &mut st, 0, 2, false, 4.0, seams, &mut tray, &mut shot, set, Cover::Recorded(None));
        }
        let targets: Vec<_> = shot.rolls.iter().map(|r| r.target).collect();
        assert_eq!(targets, if hero_only { [4, 4, 2, 3, 4] } else { [2, 3, 4, 3, 4] });
        assert_eq!(tray.all_lines().iter().filter(|l| l.text.starts_with(FIGHTER)).count(), 1);
        assert_eq!(tray.feed().unwrap().mismatch, None);
    }
}
