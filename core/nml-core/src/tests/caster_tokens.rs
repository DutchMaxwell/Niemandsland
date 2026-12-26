use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS;

fn rules(names: &[&str]) -> Vec<String> {
    names.iter().map(|n| n.to_string()).collect()
}

/// Caster(X): X per round and at the start, accumulating up to 6.
#[test]
fn a_caster_gets_x_per_round_up_to_six() {
    let r = rules(&["Hero", "Caster(2)"]);
    assert_eq!(value(&r, 1, "gf", EPOCH_199_MARK_GRANTS), 2);
    assert!(!is_group(&r));
    assert_eq!(refill(1, 2, false, 1, "gf", EPOCH_199_MARK_GRANTS), 3);
    assert_eq!(refill(5, 2, false, 1, "gf", EPOCH_199_MARK_GRANTS), CASTER_POINTS_CAP);
}

/// Caster Group: X is the living models carrying the rule, and the unspent tokens go at the end of the round, so the
/// refill resets to the living models instead of accumulating.
#[test]
fn a_caster_group_resets_to_its_living_models() {
    let r = rules(&["Caster Group"]);
    assert!(is_group(&r));
    assert_eq!(value(&r, 3, "gf", EPOCH_199_MARK_GRANTS), 3);
    assert_eq!(refill(2, 4, true, 3, "gf", EPOCH_199_MARK_GRANTS), 3, "one of four models dead, two unspent tokens lost");
}

/// Spell Accumulator(X): X per round up to 6, as a Caster(X).
#[test]
fn a_spell_accumulator_banks_x_up_to_six() {
    let r = rules(&["Spell Accumulator(2)"]);
    assert_eq!(value(&r, 1, "gf", EPOCH_199_MARK_GRANTS), 2);
    assert_eq!(refill(5, 2, false, 1, "gf", EPOCH_199_MARK_GRANTS), CASTER_POINTS_CAP);
}

/// A unit printing both Caster(X) and Caster Group (none in the 3.6.1 books): the income is its Caster(X), the refill
/// follows the Caster Group reset, as the core's round start always did.
#[test]
fn caster_and_caster_group_income_is_x_and_the_refill_resets() {
    let r = rules(&["Caster(2)", "Caster Group"]);
    assert_eq!(value(&r, 3, "gf", EPOCH_199_MARK_GRANTS), 2);
    assert!(is_group(&r));
    assert_eq!(refill(2, 2, true, 3, "gf", EPOCH_199_MARK_GRANTS), 3);
}

/// A unit without any of the rules has no income and keeps what it holds.
#[test]
fn a_plain_unit_has_no_tokens() {
    let r = rules(&["Tough(3)", "Caster Group Leader"]);
    assert_eq!(value(&r, 5, "gf", EPOCH_199_MARK_GRANTS), 0);
    assert_eq!(refill(1, 0, false, 5, "gf", EPOCH_199_MARK_GRANTS), 1);
}

/// A model that is Caster(X) and Spell Accumulator(X) has two incomes; one with a single rule has one.
#[test]
fn a_caster_that_accumulates_has_two_incomes() {
    for (names, own, lends) in [
        (&["Caster(3)", "Spell Accumulator(1)"][..], 3, 1),
        (&["Caster Group", "Spell Accumulator(2)"], 4, 2),
        (&["Spell Accumulator(2)"], 2, 0),
        (&["Caster(3)"], 3, 0),
    ] {
        assert_eq!((value(&rules(names), 4, "gf", EPOCH_199_MARK_GRANTS), lends_value(&rules(names))), (own, lends), "{names:?}");
    }
}

/// The skirmish books (Firefight and AoF: Skirmish): Caster Group counts as Caster(1), so the income is one token whatever
/// the living models, and an unspent token stays for the next round up to the cap.
#[test]
fn a_skirmish_caster_group_counts_as_caster_one_and_keeps_unspent_tokens() {
    for system in ["gff", "aofs"] {
        let r = rules(&["Caster Group"]);
        assert!(is_group(&r));
        assert_eq!(value(&r, 3, system, EPOCH_199_MARK_GRANTS), 1, "{system} income");
        assert_eq!(refill(0, 1, true, 3, system, EPOCH_199_MARK_GRANTS), 1, "{system} round 1");
        assert_eq!(refill(1, 1, true, 3, system, EPOCH_199_MARK_GRANTS), 2, "{system} round 2 keeps the unspent token");
        assert_eq!(refill(5, 1, true, 3, system, EPOCH_199_MARK_GRANTS), CASTER_POINTS_CAP, "{system} stops at 6");
    }
}

/// Below 199 and in the mass-battle books the group form stays as it was: X = living models, unspent tokens lost.
#[test]
fn below_199_and_the_mass_battle_books_keep_the_group_form() {
    let r = rules(&["Caster Group"]);
    for (system, epoch) in [
        ("gff", EPOCH_199_MARK_GRANTS - 1),
        ("aofs", EPOCH_199_MARK_GRANTS - 1),
        ("gf", EPOCH_199_MARK_GRANTS),
        ("aof", EPOCH_199_MARK_GRANTS),
        ("aofr", EPOCH_199_MARK_GRANTS),
    ] {
        assert_eq!(value(&r, 3, system, epoch), 3, "{system} at {epoch}");
        assert_eq!(refill(2, 1, true, 3, system, epoch), 3, "{system} resets at {epoch}");
    }
}
