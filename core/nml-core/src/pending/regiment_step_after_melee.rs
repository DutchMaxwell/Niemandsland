/// Pending (AoF: Regiments): the player of a unit is asked for its step after a melee (army books v3.6.1: Hit & Run, Harassing, Hit & Run
/// Fighter), and a regiment takes it as one block that does not turn: "Units may only pivot if it's explicitly stated" (AoF: Regiments Advanced
/// Rules v3.6.1, p.8). Below 262 a line in the log leaves the step to the player's hand.
pub const PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE: u32 = 262;
