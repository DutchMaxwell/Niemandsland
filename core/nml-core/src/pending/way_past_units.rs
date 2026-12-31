/// Pending (all systems but AoF: Regiments): a player's model goes round the other units on its way (`activation::past_units`), pays the
/// inches of that way, and is refused where there is none. Below 264 only the place where a move ends is looked at.
pub const PENDING_EPOCH_WAY_PAST_UNITS: u32 = 264;
