//! M17: each Protection Feat test in an activation has a stable occurrence. At 243 a spent feat cannot roll
//! on a later Dangerous test of the same activation, a declined feat is asked again on the next occurrence,
//! and the same holds for retaliate and deathstrike.

use super::*;
use crate::acts::PENDING_EPOCH_PROTECTION_TEST_OCCURRENCE as NEW;

const OLD: u32 = NEW - 1;
const PROTECT: &str = "feat:protection:dangerous:b";

fn carrier() -> (State, Vec<UnitStatic>) {
    carrier_key("b")
}

fn carrier_key(key: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, mut stats) = buff_line();
    let r = &*st.roster;
    let keys: Vec<String> = r.keys.iter().enumerate().map(|(i, k)| if i == 2 { key.to_string() } else { k.clone() }).collect();
    st.roster = Rc::new(crate::state::Roster {
        index: keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
        keys,
        profile: r.profile.clone(),
    });
    let mut list = st.profiles.list.clone();
    let b = &mut list[2];
    b.game_system = "aof".into();
    b.faction_folder = "saurians".into();
    b.name = "Guard".into();
    b.model_count = 3;
    b.wounds_max = vec![1; 3];
    b.special_rules = vec![PROTECTION_FEAT.into()];
    stats[2] = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), b, 199);
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.in_cover[2] = true;
    st.round = 2;
    st.act_moved_round[2] = 0;
    st.kits = (0..4).map(|_| Rc::default()).collect();
    st.kit_names = (0..4).map(|_| Rc::default()).collect();
    st.kits[2] = Rc::new((0..3).map(|i| crate::state::Kit { weapons: vec![i], equipment: 0, wounds_max: 1 }).collect());
    st.kit_names[2] = Rc::new(vec!["Gun".into(), "Sword".into(), "Sword".into()]);
    (st, stats)
}

fn dangerous(st: &mut State, stats: &[UnitStatic], epoch: u32, tray: &mut Tray, shot: &mut ShootResult) -> i64 {
    dangerous_regeneration(stats, st, 2, 1, Cover::Recorded(None), Seams { rules_epoch: epoch, hero_attach: true, ..Default::default() }, tray, shot).0
}

#[test]
fn a_spent_protection_feat_cannot_guard_the_way_back_243() {
    for (epoch, second_left, guards) in [(NEW, 1, 1), (OLD, 0, 2)] {
        let (mut st, stats) = carrier();
        let mut tray = Tray::supplied(vec![vec![5], vec![5]]);
        tray.offer_free(PROTECT.into(), Some("use".into()));
        let mut shot = ShootResult::default();
        let first = dangerous(&mut st, &stats, epoch, &mut tray, &mut shot);
        let second = dangerous(&mut st, &stats, epoch, &mut tray, &mut shot);
        assert_eq!((first, second), (0, second_left), "epoch {epoch}");
        assert_eq!(shot.rolls.iter().filter(|r| r.target == 5).count(), guards, "epoch {epoch}");
        assert_eq!(st.feats_used[2], [PROTECTION_FEAT]);
    }
}

#[test]
fn a_declined_protection_feat_is_asked_again_on_the_way_back_243() {
    for (epoch, second_left, guards, second_reached) in [(NEW, 0, 1, true), (OLD, 1, 0, false)] {
        let (mut st, stats) = carrier();
        let mut tray = Tray::supplied(vec![vec![5]]);
        tray.offer_free(PROTECT.into(), Some("keep".into()));
        tray.offer_free(format!("{PROTECT}#2"), Some("use".into()));
        let mut shot = ShootResult::default();
        let first = dangerous(&mut st, &stats, epoch, &mut tray, &mut shot);
        let second = dangerous(&mut st, &stats, epoch, &mut tray, &mut shot);
        assert_eq!((first, second), (1, second_left), "epoch {epoch}");
        assert_eq!(shot.rolls.iter().filter(|r| r.target == 5).count(), guards, "epoch {epoch}");
        assert_eq!(st.feats_used[2].len(), usize::from(epoch == NEW));
        let choices = &tray.feed().unwrap().free_choices;
        assert_eq!(choices.len(), 2);
        assert_eq!(choices[0].id, PROTECT);
        assert_eq!(choices[1].id, format!("{PROTECT}#2"));
        assert_eq!(choices[1].reached.as_ref().map(|(_, k)| k.as_str()), second_reached.then_some("b"));
    }
}

#[test]
fn a_declined_protection_feat_still_asks_the_second_occurrence_unanswered_243() {
    let (mut st, stats) = carrier();
    let mut tray = Tray::supplied(vec![]);
    tray.offer_free(PROTECT.into(), Some("keep".into()));
    let mut shot = ShootResult::default();
    let first = dangerous(&mut st, &stats, NEW, &mut tray, &mut shot);
    let second = dangerous(&mut st, &stats, NEW, &mut tray, &mut shot);
    assert_eq!((first, second), (1, 1));
    assert!(shot.rolls.is_empty() && st.feats_used[2].is_empty());
    let choices = &tray.feed().unwrap().free_choices;
    assert_eq!(choices.len(), 2, "{choices:?}");
    assert_eq!(choices[1].id, format!("{PROTECT}#2"));
    assert!(choices[1].answer.is_none());
    assert_eq!(choices[1].reached.as_ref().map(|(_, k)| k.as_str()), Some("b"));
}

#[test]
fn retaliate_and_deathstrike_get_the_same_stable_occurrences_and_spend_gate_243() {
    for attack in ["dangerous", "retaliate", "deathstrike"] {
        let (mut st, stats) = carrier();
        let mut tray = Tray::supplied(vec![]);
        let base = format!("feat:protection:{attack}:b");
        tray.offer_free(base.clone(), Some("use".into()));
        let first = protection_defense(&stats, &st, 2, attack, NEW, &mut tray);
        let id1 = tray.feed().unwrap().free_choices[first.protection_choice.unwrap()].id.clone();
        assert_eq!(id1, base, "{attack}");
        Rc::make_mut(&mut st.feats_used)[2] = vec![PROTECTION_FEAT.into()];
        let second = protection_defense(&stats, &st, 2, attack, NEW, &mut tray);
        assert_eq!(second.protection_choice, None, "{attack}: spent feat must not offer again");
        assert_eq!(second.regen_feat_spent, PROTECTION_FEAT, "{attack}");
    }
}

#[test]
fn a_retry_derives_the_same_occurrence_ids_and_answers_243() {
    let run = || {
        let (mut st, stats) = carrier();
        let mut tray = Tray::supplied(vec![vec![5]]);
        tray.offer_free(PROTECT.into(), Some("keep".into()));
        tray.offer_free(format!("{PROTECT}#2"), Some("use".into()));
        let mut shot = ShootResult::default();
        let a = dangerous(&mut st, &stats, NEW, &mut tray, &mut shot);
        let b = dangerous(&mut st, &stats, NEW, &mut tray, &mut shot);
        let choices: Vec<_> = tray.feed().unwrap().free_choices.iter()
            .map(|c| (c.id.clone(), c.answer.clone(), c.reached.as_ref().map(|(_, k)| k.clone())))
            .collect();
        (a, b, shot.rolls.iter().map(|r| r.target).collect::<Vec<_>>(), st.feats_used[2].clone(), choices)
    };
    assert_eq!(run(), run());
}

#[test]
fn a_carrier_key_ending_in_a_hash_suffix_spends_its_own_feat_243() {
    for epoch in [NEW, OLD] {
        let (mut st, stats) = carrier_key("b#2");
        let mut tray = Tray::supplied(vec![vec![5]]);
        tray.offer_free("feat:protection:dangerous:b#2".into(), Some("use".into()));
        let mut shot = ShootResult::default();
        let left = dangerous(&mut st, &stats, epoch, &mut tray, &mut shot);
        assert_eq!(left, 0, "epoch {epoch}");
        assert_eq!(shot.rolls.iter().filter(|r| r.target == 5).count(), 1, "epoch {epoch}");
        assert_eq!(st.feats_used[2], [PROTECTION_FEAT], "epoch {epoch}");
        assert_eq!(tray.feed().unwrap().free_choices[0].reached.as_ref().map(|(_, k)| k.as_str()), Some("b#2"), "epoch {epoch}");
    }
}
