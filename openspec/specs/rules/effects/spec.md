# rules/effects Specification

## Purpose

How standalone rule effects outside a normal volley or melee (such as Secret Trap hits, dangerous terrain tests and
standalone wound morale) resolve through the rules core with owner wound allocation locally and over the network.

## Requirements

### Requirement: Standalone effect hits resolve through the rules core
When a non-activation table effect inflicts hits on a unit (such as a secret Trap marker's `D6+1` hits), the table SHALL throw the dice on the tray and SHALL step `NmlCore.step_effect_hits` to compute the hit count, defense saves, wound-ignore rolls, once-per-game Regeneration grant spend, and casualty landings.

#### Scenario: Secret Trap hits match the rules core on every seat
- **WHEN** a unit triggers a secret Trap marker with `D6+1` hits
- **THEN** `NmlCore.step_effect_hits` resolves the hit roll, melee-source defense saves (including Shielded), wound-ignore rules (at epoch 73+ and below 73), and `EPOCH_73_V36` hero wound spill, and releases every core handle on completion

#### Scenario: Human owner allocates Trap wounds locally and over the network
- **WHEN** a human-owned unit with mixed kits or Tough models suffers Trap wounds in solo, hotseat, or online play
- **THEN** the core opens `wound_alloc:effect:<unit>:0`, the host asks the owning player (locally or over the peer request channel), and if a remote peer drops mid-prompt the host falls back to the core's automatic order
