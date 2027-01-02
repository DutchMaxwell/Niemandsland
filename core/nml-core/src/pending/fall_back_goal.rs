/// Pending (all systems): the computer's "fall back" names a goal on the table, straight away from the nearest enemy, in range only as
/// far as its gun still reaches (`menu::fall_back_goal`). Below 277 the goal lies 100" out, and search and table walk it differently.
pub const PENDING_EPOCH_FALL_BACK_GOAL: u32 = 277;
