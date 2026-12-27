/// Pending (Caster Group): in GF and AoF one living model of a Caster Group unit is its caster bearer; the unit keeps
/// one spell-token pool, the first cast attempt commits the bearer, and a fallen bearer is replaced at once
/// (`openspec/changes/caster-group-origin`). Below 246 the unit-level reading stays byte-identical.
pub const PENDING_EPOCH_CASTER_GROUP: u32 = 246;
