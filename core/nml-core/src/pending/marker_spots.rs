/// Pending: mission objective markers occupy the spots the mission rules print. Breakthrough and Headquarters
/// place two markers per side inside the own zone, over 9" behind its front line and over 9" from the own other
/// marker; King of the Hill and Mosh Pit place one marker over 9" from both zones and every table edge, by the
/// roll-off winner; Sabotage and Demolition place one marker per side on the own front line, over 9" from the
/// table edge; Ambush's defender places first. Below 270 every old layout stays byte-identical.
pub const PENDING_EPOCH_MARKER_SPOTS: u32 = 270;
