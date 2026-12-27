/// Pending (all systems): the Dangerous Terrain test follows the final walked path, including the last correction
/// (GF / AoF Core Rules v3.6.1, Dangerous Terrain). Below 242 the per-model crossing flag read the route before the
/// wall/container retrace, so a model nudged at the end of its move could be tested for a way it did not take or spared
/// for one it did.
pub const PENDING_EPOCH_DANGEROUS_WALKED_PATH: u32 = 242;
