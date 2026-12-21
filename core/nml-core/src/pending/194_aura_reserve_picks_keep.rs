/// Pending (0.3.17): a picking skirmish aura ends with its bearer for the deployed picks only (GF: Firefight / AoF:
/// Skirmish 3.6.1 army books, the picking auras: "If this model is killed, picked models that are deployed lose the
/// rule"). From 194 a pick that is not on the table when the bearer's chain falls (in reserve, Ambush, not yet arrived)
/// keeps "<X> (aura)" when it arrives (`rules::drop_fallen_aura_grants_at`, the table's `AuraPicks`); below 194 every
/// pick loses it, as recorded.
pub const PENDING_EPOCH_AURA_RESERVE_PICKS_KEEP: u32 = 194;
