# Proposal

## Why

The table granted the base rule of any `<X> Aura` a unit carries ("This model and its unit get X", GF/AoF Advanced
Rules 3.6.0), while the rules core granted only the auras on its own list. A unit with an unlisted aura therefore played
differently in the core than at the table. Recorded games keep their epoch, so the correction applies to new games only.

## What Changes

- From rules epoch 138 the core grants the base rule X of every `<X> Aura` on a unit or its joined hero, unless the aura
  has its own rules entry that already carries its effect (an Aura Channel entry grants the rule it carries).
- The table's aura reads (`AiEv.aura_granted_rule`, `aura_granted_rules`) ask the core instead of deciding themselves.
- `CURRENT_RULES_EPOCH` becomes 138.

Out of scope: auras whose effect is a rules entry of their own (they keep that entry and are not granted twice).

## Capabilities

### New Capabilities

### Modified Capabilities
- `rules/table-rules`: an unlisted aura grants its base rule in the core too.

## Impact

The rules core (unit build, aura expansion), the table's AI value reads, the recorder's epoch stamp. Old replays keep
their epoch and replay unchanged.
