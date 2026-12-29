# rules/speed-debuff Specification

## Purpose

Speed Debuff picks one enemy model and reduces that model's next Advance, Rush or Charge. This capability defines
which models may be picked, how one pending adjustment per model is kept and spent, how the movement allowance is
computed and shown, and how the adjustment survives losses, saves, the network and undo.

## ADDED Requirements

### Requirement: Speed Debuff targets one visible enemy model
A Speed Debuff bearer SHALL offer its pick once before attacking. Only a visible enemy base within 18 inches of that
bearer SHALL be a legal pick. Each living model of a multi-model unit SHALL be its own candidate, including a joined Hero and
its host as distinct legal picks. A unit already handled as a whole keeps its existing handling. The selected pair MUST
be validated again when the pick is applied.

#### Scenario: The front base is visible and the back base is hidden or out of range
- **WHEN** a Speed Debuff bearer has one enemy model visible within 18 inches and another enemy model hidden or beyond 18 inches
- **THEN** only the visible model within 18 inches is offered, and applying a hidden or out-of-range pair is refused

#### Scenario: A joined Hero and its host are separate picks
- **WHEN** a Speed Debuff bearer can see both a joined Hero and its host unit within 18 inches
- **THEN** the pick offers the Hero and the host as distinct legal picks and applies the choice to the chosen model only

#### Scenario: No legal target
- **WHEN** a Speed Debuff bearer has no visible enemy base within 18 inches
- **THEN** no model is affected and the battle log names the rule with no legal target

### Requirement: One pending adjustment per affected model
The rules core SHALL keep at most one Speed Debuff adjustment per affected living model, independent of Slow.
Repeated applications to the same model, from the same or different sources, SHALL give one reduction of -2 inches
on Advance and -4 inches on Rush or Charge. The adjustment SHALL NOT transfer to another model, SHALL be removed
when its model dies, and SHALL follow its model when earlier losses compact the unit's live slots.

#### Scenario: One base is hit twice and a second base is marked
- **WHEN** two Speed Debuff applications choose the same enemy model and another application chooses a second model of the same unit
- **THEN** the first model has one reduction and the second model has one reduction, with no second reduction from the repeat

#### Scenario: A marked model dies
- **WHEN** a model carrying a Speed Debuff adjustment is killed, or a neighbouring model is killed
- **THEN** the dead model's adjustment is removed, the surviving marked model keeps its own adjustment, and no adjustment moves to a survivor

#### Scenario: An earlier model is removed
- **WHEN** a model before the marked model is removed and the unit's live slots compact
- **THEN** the adjustment stays on the same model at its new live slot

### Requirement: The adjustment is spent at commitment of a move
The Speed Debuff adjustment SHALL be spent when Advance, Rush or Charge is committed, including a move of zero
inches. Hold, a cancelled declaration, preview, a placement or reaction, a refusal and a round change SHALL retain
it. Once spent, the adjustment is gone until another application chooses that model. Application and spend SHALL each
write one battle-log line naming the rule.

#### Scenario: Advance, Rush and Charge at zero inches
- **WHEN** an affected model commits Advance, Rush or Charge at zero inches
- **THEN** the adjustment is spent once and the battle log has one spend line

#### Scenario: Hold and a cancelled declaration
- **WHEN** an affected model commits Hold, or declares a move and cancels it before commitment
- **THEN** the adjustment remains pending and no spend line is written

#### Scenario: The round changes before the next move
- **WHEN** the round ends while an affected model still has its pending adjustment
- **THEN** the adjustment remains pending into the next round

### Requirement: The movement allowance is reduced before the normal caps
For an affected model the allowance SHALL be Advance reduced by 2 inches and Rush or Charge reduced by 4 inches,
subtracted before the normal movement caps and floored at zero. Charge SHALL use the full travelled trail. The
remaining allowance SHALL be shown per mover at the actual base. Only a rigid drag of a group SHALL take the
minimum allowance among its movers.

#### Scenario: Advance and difficult terrain
- **WHEN** a model with a 12-inch Advance and a Speed Debuff adjustment moves on open ground and on difficult terrain with a 6-inch cap
- **THEN** its Advance is 8 inches on open ground and 6 inches on difficult terrain

#### Scenario: Coherent and incoherent charge edges
- **WHEN** an affected model can travel 4 or 5.5 inches coherently and 4.5 inches on its first move fails the cap, or its pair becomes incoherent
- **THEN** the 4-inch and 5.5-inch moves succeed and the 4.5-inch first move and the incoherent pair fail

#### Scenario: A group is dragged rigidly
- **WHEN** an affected model and an unaffected neighbour are dragged together
- **THEN** the affected model uses its own reduced allowance and the neighbour keeps its full reach

### Requirement: Planning and close-in use each mover's allowance
Movement and charge planning SHALL use the affected model's allowance for every planned mover and contact, including
close-in, and SHALL key a cached path by the affected model and its allowance. Trying another contact or reversing the
adjustment SHALL NOT reuse a stale plan, a false charge or a double spend. Application and spend remain one log line
each.

#### Scenario: Only one member can reach the chosen contact
- **WHEN** a group with one affected member plans a charge and the chosen contact is reachable only by an unaffected member
- **THEN** the charge is refused for that contact, and choosing another legal contact or reversing the debuff uses the new allowance without a stale plan

#### Scenario: Re-pick after a partial move
- **WHEN** a player re-picks the target after a partial move or undoes and replays the move over the relay
- **THEN** the remaining allowance follows the affected model and the neighbour keeps its full reach

### Requirement: The adjustment round-trips through save, wire and undo
Saved games, network messages and undo SHALL carry the affected model's stable identity, live slot and spend state.
Reloading after an earlier model was killed, applying a peer's spend twice, or undoing and replaying SHALL leave one
live effect and one receipt, with no transfer to another model.

#### Scenario: Kill an earlier model, save, reload and receive a duplicate spend
- **WHEN** an affected model survives the loss of an earlier model, the game is saved and reloaded, and the peer's spend message arrives twice
- **THEN** the adjustment is on the same living model, once, and is spent once with one receipt

### Requirement: Pending epoch and older records
The new per-model reading SHALL be gated by pending epoch 247 in its own pending epoch file; live play SHALL remain on
the current epoch until the pending epoch is released. Records recorded below the gate SHALL keep their byte-identical
readings, including the existing single-model and whole-unit Speed Debuff results.

#### Scenario: Replay an older record
- **WHEN** a game recorded below the gate is replayed
- **THEN** its Speed Debuff targeting, movement allowances and log lines match the old recording
