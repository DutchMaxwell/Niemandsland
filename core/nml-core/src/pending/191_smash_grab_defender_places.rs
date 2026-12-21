/// Smash & Grab (Attack & Defend): the defender sets up all D3+2 objective markers, overriding the
/// general alternating placement, so `placed_by` names only the defender and a solo AI defender
/// places every marker by the Solo & Co-op Objectives Set Up procedure (`objectives::generate_solo_for`).
/// Below 191, Smash & Grab keeps the legacy alternating `placed_by` and seeded legal draw.
pub const PENDING_EPOCH_SMASH_GRAB_DEFENDER_PLACES: u32 = 191;
