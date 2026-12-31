/// Pending (all systems): the inches rolled at the start of an activation (army books v3.6.1: Bounding, Nimble, Rapid Blink, Wave-Step,
/// Wolfborn) are a move of their own, and Difficult Terrain (Core Rules v3.6.1) limits each move to 6" for itself. A walk is judged by
/// what each model walks after its own rolled inches, and may go 6" plus these. Below 260 the 6" hold for the whole walk.
pub const PENDING_EPOCH_START_STEP_LIMIT: u32 = 260;
