## ADDED Requirements

### Requirement: Detached copies
A copied figure or formation SHALL be one selectable prop with a fresh identifier. It SHALL preserve each resolved model, base and local pose without acquiring a unit card, ownership or army value.

#### Scenario: Paste and restore
- **WHEN** a player pastes a figure or tray, saves and reloads twice, or another player joins
- **THEN** each table shows one matching prop, and deleting or undoing it leaves the source army unchanged

#### Scenario: Old pawn
- **WHEN** an older save contains a generic miniature without appearance data
- **THEN** it loads as the original generic pawn

### Requirement: Player locks
Every table SHALL reflect an explicit lock and its dimming until unlocked. Temporary movement restrictions SHALL remain separate.

#### Scenario: Select a locked piece
- **WHEN** a player clicks a locked piece after a load or join
- **THEN** it stays in place and the player can press L to unlock it on both tables

#### Scenario: Missing lock
- **WHEN** a saved piece has no explicit lock
- **THEN** it loads unlocked

### Requirement: Copied terrain layout
Copied woods and hazards SHALL preserve the source scatter seed independently of the new identifier.

#### Scenario: Rebuild a cluster
- **WHEN** either table rebuilds a cluster after paste, loading, joining or changing biome
- **THEN** the member centres stay fixed relative to the cluster, using the saved identifier as the seed for older records

### Requirement: Local table effects
Pinned rulers, stains, fire effects and their light allocation SHALL last only for the current table.

#### Scenario: Replace the table
- **WHEN** a player clears or loads a table or joins a different table, including by remote replacement
- **THEN** old rulers, stains and fires disappear and the full light budget is available

#### Scenario: Return to the same table
- **WHEN** a player reconnects to the same table
- **THEN** local marks and the used light budget survive
