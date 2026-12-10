//! `unit::table_rule_on`, `has_exact_rule`, `facet_applies` and `rules::unit_rating` — the rule reads the table asks
//! through `NmlCore.ev_rule_on_*` / `rules_*`: the quantifiers count the LIVING host models and each living joined hero
//! as one model at the call.
use super::*;
use crate::acts::{EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36};
use crate::rules::unit_rating;

fn member(rules: &[&str], alive: i64) -> TableMember {
    let mut p: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"U"}"#).unwrap();
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    TableMember { p, alive }
}

fn on(host: &TableMember, heroes: &[TableMember], rule: &str, q: TableQuantifier, epoch: u32) -> bool {
    table_rule_on(host, heroes, rule, q, epoch)
}

#[test]
fn every_living_member_must_carry_an_all_models_rule() {
    let host = member(&["Fearless"], 3);
    assert!(on(&host, &[], "Fearless", TableQuantifier::All, EPOCH_73_V36));
    assert!(!on(&host, &[member(&["Hero"], 1)], "Fearless", TableQuantifier::All, EPOCH_73_V36), "a plain hero withholds it");
    assert!(on(&host, &[member(&["Hero"], 0)], "Fearless", TableQuantifier::All, EPOCH_73_V36), "a dead hero does not");
    assert!(on(&member(&[], 0), &[member(&["Fearless"], 1)], "Fearless", TableQuantifier::All, EPOCH_73_V36), "a dead host neither");
    assert!(!on(&member(&["Fearless"], 0), &[], "Fearless", TableQuantifier::All, EPOCH_73_V36), "nobody alive: not on");
    assert!(!on(&member(&["Fearless Aura"], 3), &[], "Fearless", TableQuantifier::All, EPOCH_73_V36), "no prefix match");
    assert!(on(&member(&["Tough(3)"], 3), &[], "Tough", TableQuantifier::All, EPOCH_73_V36), "the rated form matches");
}

#[test]
fn most_models_is_a_strict_majority_with_each_hero_one_model() {
    let plain = [member(&["Hero"], 1)];
    assert!(on(&member(&["Stealth"], 2), &plain, "Stealth", TableQuantifier::Most, EPOCH_72_PLAYTEST_RULES), "two of three");
    assert!(!on(&member(&["Stealth"], 1), &plain, "Stealth", TableQuantifier::Most, EPOCH_72_PLAYTEST_RULES), "an exact half");
    assert!(!on(&member(&[], 5), &[member(&["Stealth"], 3)], "Stealth", TableQuantifier::Most, EPOCH_73_V36), "a Tough hero is one model");
    assert!(!on(&member(&["Stealth"], 0), &[], "Stealth", TableQuantifier::Most, EPOCH_73_V36), "an empty unit");
}

#[test]
fn the_mor06_family_reads_most_models_from_73_only() {
    let plain = [member(&["Hero"], 1)];
    let host = member(&["Evasive"], 2);
    assert!(on(&host, &plain, "Evasive", TableQuantifier::Family, EPOCH_73_V36));
    assert!(!on(&host, &plain, "Evasive", TableQuantifier::Family, EPOCH_72_PLAYTEST_RULES), "every model below 73");
    assert!(!on(&member(&["Fearless"], 2), &plain, "Fearless", TableQuantifier::Family, EPOCH_73_V36), "not a MOR-06 name");
}

#[test]
fn the_exact_name_the_rating_and_the_facet_gate() {
    let rules: Vec<String> = ["Unpredictable Fighter", " Tough(+3) ", "Impact(x)", "Hit & Run"].iter().map(|r| r.to_string()).collect();
    assert!(!has_exact_rule(&rules, "Unpredictable"));
    assert!(has_exact_rule(&rules, "Tough") && has_exact_rule(&rules, "Hit & Run"));
    assert_eq!((unit_rating(&rules, "Tough"), unit_rating(&rules, "Impact"), unit_rating(&rules, "Fear")), (3, 0, 0));
    assert!(facet_applies(false, false, 0) && facet_applies(false, false, 24));
    assert!(!facet_applies(true, false, 24) && facet_applies(true, false, 0));
    assert!(!facet_applies(false, true, 0) && facet_applies(false, true, 12));
}
