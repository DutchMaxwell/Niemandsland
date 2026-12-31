/// Pending (Grimdark Future and Age of Fantasy): the inches rolled at the start of an activation (army books v3.6.1: Bounding, Nimble, Rapid
/// Blink, Wave-Step, Wolfborn) lengthen only the moves of the models that have the rule, one roll for each rule name
/// (`openspec/changes/joined-model-movement`). Below 249 the squad's roll lengthens its Hero's move too, and his own rule rolls nothing.
/// In all five games, not only these two, an attack with Crossing Strike (army books v3.6.1) counts as shooting for the step after shooting.
pub const PENDING_EPOCH_JOINED_EXTRA_MOVES: u32 = 249;
