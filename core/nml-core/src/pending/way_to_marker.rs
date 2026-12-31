/// Pending (all systems): a plain move whose goal is a marker walks toward the point where its band ends on the way there
/// (`mv::step::way`), not toward that point on the straight line. Below 261 the straight line stays byte-identical.
pub const PENDING_EPOCH_WAY_TO_MARKER: u32 = 261;
