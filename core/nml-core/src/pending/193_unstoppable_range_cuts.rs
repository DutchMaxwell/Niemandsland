/// GF/AoF Core Rules v3.6.1, Unstoppable ("ignores all negative modifiers to this weapon which are
/// not from this model's special rules"): an Unstoppable weapon (own rule, or a live shooting grant
/// such as Unstoppable when Shooting Aura or Unstoppable Mark against the target) ignores the target's
/// Aircraft -12" range cut and Ranged Shrouding range cut. Below 193 every ranged weapon keeps both cuts.
pub const PENDING_EPOCH_UNSTOPPABLE_RANGE_CUTS: u32 = 193;
