/// Pending (0.3.17): a picking skirmish aura picks its units before the first unit deploys (GF: Firefight / AoF: Skirmish
/// army books v3.6.1, the "<X> Aura" text: the units are picked before the start of the game). Below 197 every pick is
/// the nearest placed friendly unit at deployment end, so a picked unit could never deploy by a deployment rule
/// (Infiltrate, Ambush). From 197 `rules::deployment_aura_picks` takes the AI's picks of every picking aura before
/// deployment: up to the row's picks of the highest-cost friendly units without the grant, ties by unit key; a confirmed
/// human choice leaves unused slots empty; gff Infiltrate Aura (older row form) picks from 197.
pub const PENDING_EPOCH_AURA_PICKS_BEFORE_DEPLOYMENT: u32 = 197;
