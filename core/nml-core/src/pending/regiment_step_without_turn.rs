/// Pending (AoF: Regiments): the computer's block takes the step after a volley or a melee (Hit & Run and its kin) without a turn: "Units may
/// only pivot if it's explicitly stated" (AoF: Regiments Advanced Rules v3.6.1, p.8). Below 263 it turns by up to 90 degrees and walks ahead.
pub const PENDING_EPOCH_REGIMENT_STEP_WITHOUT_TURN: u32 = 263;
