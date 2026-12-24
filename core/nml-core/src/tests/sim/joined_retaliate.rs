//! The defender's losses belong to the models that took them, even on a Takedown.
use super::lent_rules::table;
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

fn strike(epoch: u32, book: (&str, &str), host: &[&str], hero: &[&str], target_hero: bool, hits: usize, back: usize) -> (State, Vec<String>, i64) {
    let (mut units, mut st) = table(book, host, hero, epoch);
    st.round = 1;
    st.positions = [0.0, -2.0, 2.0, 18.0].map(|x| vec![[x * IN2M, 0.0, 0.0]]).to_vec();
    for (i, wounds) in [1, 2, 30, 1].into_iter().enumerate() {
        st.wounds[i] = vec![wounds];
        units[i].model_count = 1;
        units[i].wounds_max = vec![wounds];
        units[i].ctx.tough = wounds;
    }
    let weapon = &mut units[2].melee[0];
    weapon.attacks = hits as i64;
    weapon.count = 1;
    weapon.ap = 0;
    weapon.takedown = target_hero;
    let mut tray = Tray::supplied(vec![vec![6; hits], vec![1; hits], vec![1; back]]);
    if target_hero {
        tray.offer_wound_alloc("takedown_model:b:a:melee".into(), Some(vec![takedown_hero_token(1)]));
    }
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Default::default() };
    let mut shot = ShootResult::default();
    let (_, credit, ..) = strike_phase(&units, &mut st, 2, 0, true, 7.0, seams, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
    (st, tray.all_lines().into_iter().map(|l| l.text).collect(), credit)
}

const ELVES: (&str, &str) = ("aof", "deep_sea_elves");
const GOBLINS: (&str, &str) = ("gf", "goblin_reclaimers");

#[test]
fn takedown_wounds_only_the_retaliating_hero() {
    let (st, lines, credit) = strike(NEW, ELVES, &[], &["Hero", "Retaliate(2)"], true, 1, 2);
    assert_eq!((&st.wounds[0], &st.wounds[1]), (&vec![1], &vec![1]), "{lines:?}");
    assert_eq!(st.wounds[2], [28], "{lines:?}");
    assert_eq!(credit, 2);
    assert!(lines.iter().any(|l| l.starts_with("Retaliate: ah lashes back — 2 hits")));
}

#[test]
fn takedown_kills_only_the_deathstrike_hero() {
    let (st, lines, credit) = strike(NEW, GOBLINS, &[], &["Hero", "Deathstrike(3)"], true, 2, 3);
    assert_eq!(st.alive[..2], [1, 0], "{lines:?}");
    assert_eq!(st.wounds[2], [27], "{lines:?}");
    assert_eq!(credit, 0);
    assert!(lines.iter().any(|l| l.starts_with("Deathstrike: ah's dying models")));
}

#[test]
fn retaliate_uses_each_rating_and_discards_overkill() {
    let (st, lines, credit) = strike(NEW, ELVES, &["Retaliate(1)"], &["Hero", "Retaliate(2)"], false, 5, 5);
    assert_eq!(st.alive[..2], [0, 0], "{lines:?}");
    assert_eq!(st.wounds[2], [25], "{lines:?}");
    assert_eq!(credit, 5);
    assert!(lines.iter().any(|l| l.starts_with("Retaliate: a lashes back — 1 hit")));
    assert!(lines.iter().any(|l| l.starts_with("Retaliate: ah lashes back — 4 hits")));
}

#[test]
fn deathstrike_counts_both_deaths_at_their_own_ratings() {
    let (st, lines, _) = strike(NEW, GOBLINS, &["Deathstrike(2)"], &["Hero", "Deathstrike(3)"], false, 3, 5);
    assert_eq!(st.alive[..2], [0, 0], "{lines:?}");
    assert_eq!(st.wounds[2], [25], "{lines:?}");
}

#[test]
fn untouched_hero_returns_no_hits_and_old_games_keep_host_only() {
    for (epoch, hits) in [(NEW, 1), (OLD, 3)] {
        let (st, lines, credit) = strike(epoch, GOBLINS, &[], &["Hero", "Retaliate(2)", "Deathstrike(3)"], false, hits, 0);
        assert_eq!(st.alive[..2], [0, i64::from(hits == 1)], "{lines:?}");
        assert_eq!(st.wounds[2], [30]);
        assert_eq!(credit, 0);
        assert!(!lines.iter().any(|l| l.starts_with("Retaliate:") || l.starts_with("Deathstrike:")));
    }
}
