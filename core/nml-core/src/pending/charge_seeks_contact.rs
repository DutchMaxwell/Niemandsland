/// Pending: when the plan of a charge ends short because one model stands on the next one's spot, the unit looks for the free spots in base
/// contact, whoever moves, and the landing is taken only when the unit ends it together (GF / AoF Advanced Rulebook v3.6.0 p. 9, Charge
/// Moves). Below 253 both held only for a unit whose members go each their own distance.
pub const PENDING_EPOCH_CHARGE_SEEKS_CONTACT: u32 = 253;
