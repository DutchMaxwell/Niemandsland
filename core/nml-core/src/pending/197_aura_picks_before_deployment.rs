/// Pending (0.3.17): a picking skirmish aura that grants a deployment-time rule (Ambush, Infiltrate, Rapid Ambush, Scout)
/// picks its units before the first unit deploys (GF: Firefight / AoF: Skirmish army books v3.6.1, the "<X> Aura" text:
/// the units are picked before the start of the game). Below 197 every pick is the nearest placed friendly unit at
/// deployment end, so a picked unit could never deploy by the grant. From 197 `rules::deployment_aura_picks` takes, for
/// such an aura, up to the row's picks of the highest-cost friendly units without the grant (ties by unit key), and gff
/// Infiltrate Aura (older row form) picks from 197.
pub const PENDING_EPOCH_AURA_PICKS_BEFORE_DEPLOYMENT: u32 = 197;
