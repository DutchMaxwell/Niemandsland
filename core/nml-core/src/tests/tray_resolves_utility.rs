use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_168_SPELL_TOKEN_DRAIN, EPOCH_169_MORALE_TEST_SPELLS, EPOCH_170_MARKED_TARGET_SPELLS,
    EPOCH_182_GFF_MELEE_MARK, EPOCH_186_TRAY_AP_ONCE, EPOCH_185_TRAY_FATIGUE_TEST, EPOCH_184_TRAY_TERRAIN_MARK};

/// The tray resolves every mapped utility spell, each from its own epoch; the table then writes no manual-application note
/// for it. One below, the note stays, as recorded.
#[test]
fn the_tray_resolves_every_utility_from_its_epoch() {
    for (name, since) in [
        ("Shifting Form", EPOCH_168_SPELL_TOKEN_DRAIN),
        ("Burn the Heretic", EPOCH_168_SPELL_TOKEN_DRAIN),
        ("Deep Hypnosis", EPOCH_169_MORALE_TEST_SPELLS),
        ("Seductive Invocation", EPOCH_169_MORALE_TEST_SPELLS),
        ("Coordinated Aggression", EPOCH_170_MARKED_TARGET_SPELLS),
        ("Ancestral Guidance", EPOCH_170_MARKED_TARGET_SPELLS),
        ("Berserker Frenzy", EPOCH_182_GFF_MELEE_MARK),
        ("Cursed Stride", EPOCH_184_TRAY_TERRAIN_MARK),
        ("Aura of Pestilence", EPOCH_184_TRAY_TERRAIN_MARK),
        ("Terrifying Fury", EPOCH_185_TRAY_FATIGUE_TEST),
        ("Searing Heat", EPOCH_185_TRAY_FATIGUE_TEST),
        ("Corrode Weapons", EPOCH_186_TRAY_AP_ONCE),
        ("Elemental Form", EPOCH_186_TRAY_AP_ONCE),
        ("Psy-Emowerment", EPOCH_186_TRAY_AP_ONCE),
    ] {
        assert!(tray_resolves_utility(name, "utility", since), "{name} resolved from epoch {since}");
        assert!(tray_resolves_utility(name, "utility", since.max(CURRENT_RULES_EPOCH)), "{name} stays resolved");
        assert!(!tray_resolves_utility(name, "utility", since - 1), "{name} not resolved below epoch {since}");
        assert!(!tray_resolves_utility(name, "debuff", since.max(CURRENT_RULES_EPOCH)), "{name} as a debuff entry is not a utility");
    }
}

/// An unmapped utility and a non-utility kind: the table keeps its note.
#[test]
fn the_tray_leaves_an_unmapped_utility_to_the_player() {
    let latest = EPOCH_186_TRAY_AP_ONCE.max(CURRENT_RULES_EPOCH);
    assert!(!tray_resolves_utility("Unmapped Spell", "utility", latest));
    assert!(!tray_resolves_utility("Deep Hypnosis", "buff", latest));
    assert!(!tray_resolves_utility("Deep Hypnosis", "", latest));
}
