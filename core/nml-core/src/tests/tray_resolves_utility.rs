use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_168_SPELL_TOKEN_DRAIN, EPOCH_169_MORALE_TEST_SPELLS, EPOCH_170_MARKED_TARGET_SPELLS};

/// The tray resolves the drain, the morale-test push and the marked-target grant, each from its own epoch; the table then
/// writes no manual-application note for them.
#[test]
fn the_tray_resolves_drain_push_and_mark_from_their_epochs() {
    for (name, since) in [
        ("Shifting Form", EPOCH_168_SPELL_TOKEN_DRAIN),
        ("Burn the Heretic", EPOCH_168_SPELL_TOKEN_DRAIN),
        ("Deep Hypnosis", EPOCH_169_MORALE_TEST_SPELLS),
        ("Seductive Invocation", EPOCH_169_MORALE_TEST_SPELLS),
        ("Coordinated Aggression", EPOCH_170_MARKED_TARGET_SPELLS),
        ("Ancestral Guidance", EPOCH_170_MARKED_TARGET_SPELLS),
    ] {
        assert!(tray_resolves_utility(name, "utility", since), "{name} resolved from epoch {since}");
        assert!(tray_resolves_utility(name, "utility", CURRENT_RULES_EPOCH), "{name} resolved at the live epoch");
        assert!(!tray_resolves_utility(name, "utility", since - 1), "{name} not resolved below epoch {since}");
        assert!(!tray_resolves_utility(name, "debuff", CURRENT_RULES_EPOCH), "{name} as a debuff entry is not a utility");
    }
}

/// The archetypes only the expectation path lands, an unmapped utility and a non-utility kind: the table keeps its note.
#[test]
fn the_tray_leaves_the_other_utilities_to_the_player() {
    for name in ["Cursed Stride", "Aura of Pestilence", "Terrifying Fury", "Corrode Weapons", "Elemental Form", "Unmapped Spell"] {
        assert!(!tray_resolves_utility(name, "utility", CURRENT_RULES_EPOCH), "{name} is not resolved by the tray");
    }
    assert!(!tray_resolves_utility("Deep Hypnosis", "buff", CURRENT_RULES_EPOCH));
    assert!(!tray_resolves_utility("Deep Hypnosis", "", CURRENT_RULES_EPOCH));
}
