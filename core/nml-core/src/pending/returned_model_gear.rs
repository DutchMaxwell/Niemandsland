/// Pending (Grimdark Future: Robot Legions, Age of Fantasy: Vampiric Undead, army books v3.6.1, Reanimation): a model that stands up again leaves
/// the items, the Banner and the Musician of its unit with the models that carry them, and has its own gear again (`returned_gear`).
/// Below 256 the unit forgets who carried what, and the Banner stays on its old slot, which is another model's then.
pub const PENDING_EPOCH_RETURNED_MODEL_GEAR: u32 = 256;
