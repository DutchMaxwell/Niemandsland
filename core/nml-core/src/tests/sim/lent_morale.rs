//! A morale rule a unit has once (`lent::Part::Morale`, `Part::Recovery`): the die it is for uses it up, in the core and through
//! the table's records alike. GF/AoF 3.6.1, army books.
use super::lent_rules::table;
use super::v361_buff_grants::grant;
use super::*;
use crate::mods::{place, spend_once_ids, TableMod};
use crate::round::{step_morale, MoraleArgs, MoraleStep};

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;

/// The board: `a` alone at full strength, with `lend` lent to it once.
fn board(st: &State, lend: &str, shaken: bool) -> State {
    let mut st = st.clone();
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    (st.wounds[0], st.alive[0], st.shaken[0]) = (vec![1; 5], 5, shaken);
    st.positions[0] = (0..5).map(|k| [0.0, 0.0, f64::from(k) * 1.2 * IN2M]).collect();
    if !lend.is_empty() {
        place(&mut st, 0, grant(lend));
    }
    st
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, hero_attach: true, hero_counts_in_size: true, tray_exact: true, ..Default::default() }
}

/// One test in the core on these dice: (is the unit Shaken after it, is the rule still there, dice left over).
fn test_in_core(statics: &[UnitStatic], st: &mut State, dice: &[u8], epoch: u32) -> (bool, bool) {
    let groups: Vec<Vec<u8>> = dice.iter().enumerate().map(|(n, d)| if n > 0 && st.buffs[0].iter().any(|r| &*r.grants_rule == "No Retreat") { vec![*d; 5] } else { vec![*d] }).collect();
    let mut tray = Tray::supplied(groups);
    tray_morale_for(st, statics, 0, false, true, None, seams(epoch), &mut tray, &mut ShootResult::default(), None, None);
    (st.shaken[0], !st.buffs[0].is_empty())
}

/// The same test through the table's door: the core asks for each die and names what it uses up, the table picks its records by that.
fn test_at_table(statics: &[UnitStatic], st: &State, lend: &str, dice: &[u8]) -> (Vec<(&'static str, i64)>, bool) {
    let record = TableMod { spell: "Spell".into(), grants_rule: lend.into(), duration: "once".into(), ..Default::default() };
    let (mut asked, mut there) = (Vec::new(), true);
    for n in 0..=dice.len() {
        let thrown: Vec<Vec<u8>> = dice[..n].iter().map(|d| vec![*d]).collect();
        match step_morale(statics, st, "a", &MoraleArgs::default(), seams(NEW), &thrown) {
            MoraleStep::NeedRoll { kind, target, spend_roles, keep_spell, .. } => {
                asked.push((kind, target));
                there &= spend_once_ids(std::slice::from_ref(&record), &spend_roles, false, keep_spell, false, &[], NEW).is_empty();
            }
            _ => break,
        }
    }
    (asked, there)
}

/// Army book, printed rules, the lent rule, Shaken before, the dice, and: Shaken after, the rule left.
type Morale = ((&'static str, &'static str), &'static [&'static str], &'static str, bool, &'static [u8], bool, bool);

#[test]
fn the_die_a_morale_rule_is_for_uses_it_up() {
    let cases: [Morale; 11] = [
        (("aof", "halflings"), &[], "Fearless", false, &[6], false, true),
        (("gf", "dao_union"), &[], "Fearless", false, &[1, 6], false, false),
        (("aofs", "halflings"), &[], "Fearless", false, &[1, 1], true, false),
        (("gff", "dao_union"), &[], "Fearless", true, &[1], true, false), // no test die, but its own
        (("aof", "human_empire"), &["Hold the Line"], "Enhanced Hold the Line", false, &[6], false, false),
        (("aof", "human_empire"), &["Hold the Line"], "Enhanced Hold the Line", true, &[], true, true), // no die, no use
        (("gf", "alien_hives"), &["Hive Bond"], "Enhanced Hive Bond", false, &[1], true, false),
        (("gf", "alien_hives"), &["Hive Bond"], "Enhanced Hive Bond", true, &[], true, true),
        (("gf", "human_defense_force"), &["No Retreat Buff"], "No Retreat", false, &[6], false, true),
        (("gf", "human_defense_force"), &["No Retreat Buff"], "No Retreat", false, &[1, 6], false, false),
        (("gff", "human_defense_force"), &["No Retreat Buff"], "No Retreat", true, &[6], true, false),
    ];
    let mut wrong = Vec::new();
    for (book, rules, lend, shaken, dice, falls, stays) in cases {
        let (statics, st) = table(book, rules, &[], NEW);
        let mut st = board(&st, lend, shaken);
        let at_table = test_at_table(&statics, &st, lend, dice).1;
        let core = test_in_core(&statics, &mut st, dice, NEW);
        if (core, at_table) != ((falls, stays), stays) {
            wrong.push(format!("{lend}, Shaken {shaken}, dice {dice:?}: core (Shaken, left) {core:?}, table left {at_table}; not {:?}", (falls, stays)));
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

/// The second test finds nothing left: Fearless saves the first one only.
#[test]
fn the_second_morale_test_finds_nothing_left() {
    let (statics, st) = table(("aof", "halflings"), &[], &[], NEW);
    let mut st = board(&st, "Fearless", false);
    assert_eq!(test_in_core(&statics, &mut st, &[1, 6], NEW), (false, false));
    assert_eq!(test_in_core(&statics, &mut st, &[1], NEW), (true, false), "one die only");
}

/// A lent bonus to the test counts like the printed one, once, also beside it.
#[test]
fn a_lent_bonus_to_the_test_counts_like_the_printed_one() {
    let target = |book, rules: &[&str], lend: &str, walked: bool| {
        let (statics, st) = table(book, rules, &[], NEW);
        let mut st = board(&st, lend, false);
        st.morale_bonus[0] = statics[0].ctx.morale_bonus; // as the table captures it: from the printed rules
        (st.moved_round[0], st.act_moved_round[0]) = if walked { (st.round, st.round) } else { (-1, -1) };
        test_at_table(&statics, &st, lend, &[6]).0
    };
    for (book, base, enhanced) in [(("aof", "human_empire"), "Hold the Line", "Enhanced Hold the Line"), (("gf", "alien_hives"), "Hive Bond", "Enhanced Hive Bond")] {
        for walked in [false, true] {
            let printed = target(book, &[base, enhanced], "", walked);
            assert_eq!(printed, [("morale", 3)], "{enhanced} printed, walked {walked}");
            assert_eq!(target(book, &[base], "", walked), [("morale", if walked { 4 } else { 3 })], "{base} alone, walked {walked}");
            assert_eq!(target(book, &[base], enhanced, walked), printed, "{enhanced} lent, walked {walked}");
            assert_eq!(target(book, &[base, enhanced], enhanced, walked), printed, "{enhanced} lent and printed, walked {walked}");
        }
    }
}

/// Steadfast and Enhanced Vale Oath go with the recovery die at the start of a round, whatever it shows. A unit that is not
/// Shaken rolls none. The table asks for rule and target together and gets the better one, wherever the lent rule stands.
#[test]
fn the_recovery_die_uses_its_rule_up() {
    use crate::unit::{table_round_recovery, TableMember};
    let steadfast: (&[&str], &str, i64) = (&[], "Steadfast", 4);
    for (book, (rules, lend, target)) in [
        (("aof", "saurians"), steadfast), (("gff", "mega_corps"), steadfast), (("aofs", "duchies_of_vinci"), steadfast),
        (("aof", "chivalrous_kingdoms"), (&["Vale Oath"], "Enhanced Vale Oath", 3)),
    ] {
        let (statics, st) = table(book, rules, &[], NEW);
        let after = |shaken: bool, seed: i64| {
            let mut st = board(&st, lend, shaken);
            let mut rng = crate::rng::GodotRng::new(seed);
            crate::rollout::battleborn_recovery_roll(&statics, &mut st, 0, &mut rng, true);
            (st.shaken[0], !st.buffs[0].is_empty())
        };
        assert_eq!(after(false, 1), (false, true), "{lend} {book:?}: not Shaken");
        for seed in 1..=20 {
            let face = crate::rng::GodotRng::new(seed).randi_range(1, 6);
            assert_eq!(after(true, seed), (face < target, false), "{lend} {book:?}: a {face}");
        }
        let mut reg = super::lent_rules::registries();
        let mut entry = |name: &str| reg.rules_for(book.0).lookup(book.1, name).cloned().unwrap_or_default();
        let mut p = st.profile(0).clone();
        p.special_rules.push(format!("{lend} (spell)"));
        let aliases: Vec<_> = rules.iter().chain([&lend]).map(|n| (n.to_string(), entry(n))).collect();
        let offer = table_round_recovery(&TableMember { p, alive: 5 }, &[], NEW, false, &entry("Battleborn"), &entry("Steadfast"), &aliases);
        assert_eq!(offer, Some((lend.to_string(), target)), "{book:?}: at the table");
    }
}

/// Below 199 the table offers the first rule of its list, not the better one.
#[test]
fn the_first_recovery_rule_counts_below_199() {
    use crate::unit::{table_round_recovery, TableMember};
    let book = ("aof", "chivalrous_kingdoms");
    let (_, st) = table(book, &["Vale Oath"], &[], NEW);
    let mut reg = super::lent_rules::registries();
    let mut entry = |name: &str| reg.rules_for(book.0).lookup(book.1, name).cloned().unwrap_or_default();
    let mut p = st.profile(0).clone();
    p.special_rules.push("Enhanced Vale Oath (spell)".into());
    let aliases: Vec<_> = ["Vale Oath", "Enhanced Vale Oath"].map(|n| (n.to_string(), entry(n))).into();
    let (battleborn, steadfast, unit) = (entry("Battleborn"), entry("Steadfast"), TableMember { p, alive: 5 });
    let name = |epoch| table_round_recovery(&unit, &[], epoch, false, &battleborn, &steadfast, &aliases).map(|o| o.0);
    assert_eq!([name(NEW - 1).as_deref(), name(NEW).as_deref()], [Some("Vale Oath"), Some("Enhanced Vale Oath")]);
}

/// The table's own spend names the rule at every epoch: below 199 it uses nothing up.
#[test]
fn a_named_rule_is_used_up_from_199_only() {
    let record = TableMod { spell: "Fateful Guidance".into(), grants_rule: "Steadfast".into(), duration: "once".into(), ..Default::default() };
    let spent = |epoch| spend_once_ids(std::slice::from_ref(&record), &["rule:Steadfast".into()], false, "", false, &[], epoch);
    assert_eq!((spent(NEW - 1), spent(NEW)), (vec![], vec![0]));
}

/// A morale rule on a record of the joined Hero: the unit's test and its recovery die use it up as well.
#[test]
fn a_joined_heros_morale_rule_goes_with_the_units_die() {
    let joined = |book, lend: &str, shaken: bool| {
        let (statics, st) = table(book, &[], &["Hero"], NEW);
        let mut st = board(&st, "", shaken);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        place(&mut st, 1, grant(lend));
        (statics, st)
    };
    let (statics, mut st) = joined(("aof", "halflings"), "Fearless", false);
    assert_eq!(crate::lent::morale_roles(&statics, &st, 0, "fearless"), ["rule:Fearless"], "the table hears its name");
    test_in_core(&statics, &mut st, &[1, 6], NEW);
    assert!(st.buffs[1].is_empty(), "Fearless");
    let (statics, mut st) = joined(("aof", "saurians"), "Steadfast", true);
    crate::rollout::battleborn_recovery_roll(&statics, &mut st, 0, &mut crate::rng::GodotRng::new(1), true);
    assert!(st.buffs[1].is_empty(), "Steadfast");
}
