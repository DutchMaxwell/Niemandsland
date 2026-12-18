use super::*;

#[test]
fn token_drain_helpers_gate_epoch_kind_and_host_first_split() {
    let ep = crate::acts::PENDING_EPOCH_SPELL_TOKEN_DRAIN;
    for name in ["Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"] {
        assert_eq!(token_drain_of(name, "utility", ep), 2, "{name} active at pending epoch");
        assert_eq!(token_drain_of(name, "utility", ep - 1), 0, "{name} inactive below pending epoch");
        assert_eq!(token_drain_of(name, "debuff", ep), 0, "{name} debuff (aofr 3.5) is never drained");
    }
    assert_eq!(token_drain_of("Cursed Stride", "utility", ep), 0);

    // Host-first split, floor 0
    assert_eq!(token_drain_split(&[3], 2), vec![2]);
    assert_eq!(token_drain_split(&[1], 2), vec![1]);
    assert_eq!(token_drain_split(&[0], 2), vec![0]);
    assert_eq!(token_drain_split(&[1, 3], 2), vec![1, 1]);
    assert_eq!(token_drain_split(&[0, 1, 2], 2), vec![0, 1, 1]);
}
