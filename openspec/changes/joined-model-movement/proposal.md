# Movement of a Hero and the squad it joins

## Why

A Hero on foot can follow a flying squad through a wall. A flying Hero in a squad on foot can lose the same route.
A shared allowance also makes the wrong base eligible to reach an enemy. In Grimdark Future and Age of Fantasy the
player activates one unit, but needs to know what each of its models can do.

## What Changes

- For 0.3.18, give each living model its own inches, route, charge contact and optional moves. Apply the same rule
  whichever side of the join supplies the ability. Keep the unit's action, shared conditions and final coherency.
- Limit everyone to 6 inches per move when a model without Flying or Strider moves through Difficult Terrain.
  Keep the unit's normal Dangerous Terrain test and wound allocation when a non-flyer triggers it.
- Correct the final charge route across intervening units for plain flyers and Traversal bearers too.
- Resolve activation moves by rule name and follow-ups by participant. Preserve the distinction between
  moving and placing a model. Keep unit-wide grants such as Musician unit-wide.
- Show the same remaining distance and legal path on both tables that the rules core accepts. Give the computer
  the same limits. Record who moved, the shared choices and dice, and why a limit applied.
- Preserve earlier recordings at 248 (`PENDING_EPOCH_JOINED_MOVEMENT`) and 249
  (`PENDING_EPOCH_JOINED_EXTRA_MOVES`). The [design](design.md) lists the printed names and worked examples.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `rules/table-rules` gains movement by bearer and qualifies the existing charge passage restriction for models
  allowed to pass through obstacles. The existing `rules/unit-coherency` checks still apply.

## Non-goals

Firefight and Skirmish have no joined Hero. Regiments moves a block as one. None changes here. This change does
not redefine joining, grant sources, the strength of the computer's search, wound allocation or the action on
which a rule is offered. Opening the activation move on Hold is separate at 250 (`PENDING_EPOCH_BOUNDING_ON_HOLD`).
Attack resolution for joined models and the application of Repel are outside this change.

## Impact

The rules core supplies movement, deployment and attack follow-up answers to the table, automatic play and replay.
Players can move a fast model separately or move several together within everyone's limit. A guest who cancels a
landing leaves the same unit on both tables. This proposal changes documentation only.
