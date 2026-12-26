# Movement of a Hero and the squad it joins

## Why

A Hero on foot can follow a flying squad through a wall. A flying Hero in a squad on foot can lose the same route.
A shared allowance also makes the wrong base eligible to reach an enemy. In Grimdark Future and Age of Fantasy the
player activates one unit, but needs to know what each of its models can do.

## What Changes

- For 0.3.18, give each living model its own inches, route, charge contact and optional moves. Apply the same rule
  whichever side of the join supplies the ability. Keep the unit's action, shared conditions and final coherency.
- Check Difficult Terrain for the whole move. Once it applies, even the fastest companion has a six-inch ceiling.
- Show the same remaining distance and legal path on both tables that the rules core accepts. Give the computer
  the same limits. Record who moved, the shared choices and dice, and why a limit applied.
- Preserve recorded play across rules epochs 248 and 249. The [design](design.md) separates the ruling from
  questions about the interaction of specific rules.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `rules/table-rules` gains movement by bearer and qualifies the existing charge passage restriction for models
  allowed to pass through obstacles. The existing `rules/unit-coherency` checks still apply.

## Non-goals

Firefight and Skirmish have no joined Hero. Regiments moves a block as one. None changes here. This change does
not redefine joining, grant sources, the strength of the computer's search, wound allocation or the action on
which a rule is offered. In particular, opening the activation move on Hold is a separate change.

## Impact

The rules core supplies movement, deployment and attack follow-up answers to the table, automatic play and replay.
Players can move a fast model separately or move several together within everyone's limit. A guest who cancels a
landing leaves the same unit on both tables. This proposal changes documentation only.
