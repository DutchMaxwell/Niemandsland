use super::*;

#[test]
fn token_drain_helpers_gate_epoch_kind_and_host_first_split() {
    let ep = crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN;
    let live = crate::acts::CURRENT_RULES_EPOCH;
    for name in ["Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"] {
        assert_eq!(token_drain_of(name, "utility", live), 2, "{name} active at live epoch");
        assert_eq!(token_drain_of(name, "utility", ep - 1), 0, "{name} inactive below epoch 168");
        assert_eq!(token_drain_of(name, "debuff", live), 0, "{name} debuff (aofr 3.5) is never drained");
    }
    assert_eq!(token_drain_of("Cursed Stride", "utility", live), 0);

    // Host-first split, floor 0
    assert_eq!(token_drain_split(&[3], 2), vec![2]);
    assert_eq!(token_drain_split(&[1], 2), vec![1]);
    assert_eq!(token_drain_split(&[0], 2), vec![0]);
    assert_eq!(token_drain_split(&[1, 3], 2), vec![1, 1]);
    assert_eq!(token_drain_split(&[0, 1, 2], 2), vec![0, 1, 1]);
}

#[test]
fn aofr_token_drain_and_utility_kinds_activate_at_pending_epoch_217() {
    let ep = crate::acts::PENDING_EPOCH_AOFR_SPELLS;
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = crate::rules::Registries::new(&root);

    let drain_books = [
        ("change_disciples", "Shifting Form"),
        ("daemons_of_change", "Shifting Form"),
        ("giant_tribes_change_disciples", "Shifting Form"),
        ("sky_city_dwarves", "Aether-Cloud Rune"),
    ];
    for &(faction, spell) in &drain_books {
        reg.set_rules_epoch(ep);
        let sp_new = reg.spells_for("aofr", faction)
            .iter().find(|s| s.name == spell).unwrap_or_else(|| panic!("{faction}/{spell} at 217")).clone();
        assert_eq!(sp_new.effect_kind, "utility", "{faction}/{spell} is utility at 217");
        assert_eq!(token_drain_of(&sp_new.name, &sp_new.effect_kind, ep), 2, "{faction}/{spell} drains 2 at 217");

        reg.set_rules_epoch(ep - 1);
        let sp_old = reg.spells_for("aofr", faction)
            .iter().find(|s| s.name == spell).unwrap_or_else(|| panic!("{faction}/{spell} at 216")).clone();
        assert_eq!(sp_old.effect_kind, "debuff", "{faction}/{spell} stays debuff below 217");
        assert_eq!(token_drain_of(&sp_old.name, &sp_old.effect_kind, ep - 1), 0, "{faction}/{spell} drains 0 below 217");
    }

    // Every utility spell in aofr at 217 resolves to the same UtilityArchetype as its aof sibling.
    reg.set_rules_epoch(ep);
    for faction in ["change_disciples", "daemons_of_change", "daemons_of_plague", "daemons_of_war",
        "dragon_empire", "giant_tribes", "giant_tribes_change_disciples", "giant_tribes_plague_disciples",
        "giant_tribes_war_disciples", "havoc_warriors", "human_empire", "mummified_undead",
        "plague_disciples", "sky_city_dwarves", "vampiric_undead", "volcanic_dwarves", "war_disciples"] {
        let aofr_spells = reg.spells_for("aofr", faction).to_vec();
        let aof_spells = reg.spells_for("aof", faction).to_vec();
        assert_eq!(aofr_spells.len(), aof_spells.len(), "{faction} spell count matches aof");
        for (r, a) in aofr_spells.iter().zip(&aof_spells) {
            assert_eq!((&r.name, &r.effect_kind, r.threshold, r.range_in, r.target_count),
                (&a.name, &a.effect_kind, a.threshold, a.range_in, a.target_count), "{faction}/{}", r.name);
            if r.effect_kind == "utility" {
                assert!(utility_archetype_of(&r.name).is_some(), "{faction}/{} must map to a UtilityArchetype", r.name);
            }
        }
    }
}
