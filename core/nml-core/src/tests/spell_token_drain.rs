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
