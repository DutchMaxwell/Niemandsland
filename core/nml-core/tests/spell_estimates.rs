//! The rule facts the AI's spell value estimate reads, answered by the core for the table (`NmlCore.spell_facets`,
//! `spell_effective_ap`, `spell_bane_window`): the AP and the Bane window a damage spell's tokens open against one
//! defender. GF 3.6.1 p.2 "AP(X): Targets get -X to Defense rolls when blocking hits from this weapon." and "Bane:
//! Ignores Regeneration, and when attacking, the target must re-roll unmodified Defense results of 6."

use nml_core::acts::EPOCH_73_V36;
use nml_core::spell::{bane_window, effective_ap, spell_facets};
use nml_core::unit::Ctx;

fn tokens(list: &[&str]) -> Vec<String> {
    list.iter().map(|s| s.to_string()).collect()
}

fn defender(tough: i64, defense: i64) -> Ctx {
    Ctx { tough, defense, ..Default::default() }
}

#[test]
fn the_flat_ap_is_the_rated_token_and_bane_opens_the_sixes_only_window() {
    let f = spell_facets(&tokens(&["AP(2)", "Bane"]), EPOCH_73_V36);
    assert_eq!(effective_ap(&f, &defender(1, 4)), 2);
    assert_eq!(bane_window(&f, &defender(1, 4)), (true, 6));
    // No Bane token, no re-roll.
    let plain = spell_facets(&tokens(&["AP(1)"]), EPOCH_73_V36);
    assert_eq!(bane_window(&plain, &defender(3, 5)), (false, 6));
}

#[test]
fn a_conditional_ap_token_joins_only_against_a_defender_that_meets_its_condition() {
    // Below rules 3.6 Shatter reads AP(+2) against Tough(3)+; from 3.6 it moves to the sixes.
    let shatter_35 = spell_facets(&tokens(&["AP(1)", "Shatter"]), EPOCH_73_V36 - 1);
    assert_eq!(effective_ap(&shatter_35, &defender(3, 4)), 3);
    assert_eq!(effective_ap(&shatter_35, &defender(2, 4)), 1);
    let shatter_36 = spell_facets(&tokens(&["AP(1)", "Shatter"]), EPOCH_73_V36);
    assert_eq!(effective_ap(&shatter_36, &defender(3, 4)), 1);
    // Purge: AP(+2) against a Shaken or Fatigued defender.
    let purge = spell_facets(&tokens(&["Purge"]), EPOCH_73_V36);
    let shaken = Ctx { shaken_or_fatigued: true, ..defender(1, 4) };
    assert_eq!(effective_ap(&purge, &shaken), 2);
    assert_eq!(effective_ap(&purge, &defender(1, 4)), 0);
}

#[test]
fn a_widened_bane_token_opens_its_window_only_against_its_defender() {
    let fragment = spell_facets(&tokens(&["Fragment"]), EPOCH_73_V36);
    assert_eq!(bane_window(&fragment, &defender(1, 5)), (true, 5));
    assert_eq!(bane_window(&fragment, &defender(1, 4)), (false, 6));
    let decimate = spell_facets(&tokens(&["Decimate"]), EPOCH_73_V36);
    let above_half = Ctx { above_half_strength: true, ..defender(1, 4) };
    assert_eq!(bane_window(&decimate, &above_half), (true, 6));
    assert_eq!(bane_window(&decimate, &defender(1, 4)), (false, 6));
}
