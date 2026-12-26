## Context

An owner request asks the player controlling the unit for dice or a choice. The table that starts an activation already asks for the Reanimation dice and applies the rules core's result.

## Goals / Non-Goals

Give the same choice to both online seats. Keep the existing ring controls, rules epochs, automatic selection and replay behaviour.

## Decisions

- The activation adapter probes for a human owner in any room. Send options, successes and the core's proposed positions in one owner request. This keeps placement on the resolving table and avoids a second roll.
- The owner's table maps the options to its own models and uses the existing rings. Bind cancellation to the request so the rings cannot outlive it. The resolving table validates the reply and sends the usual wounds and positions once.

## Risks / Trade-offs

- Spec and adapter are a two-way door with a small blast radius. The extra request only applies to a meaningful choice. An absent answer leaves the automatic pick available.
- The table prompt is a two-way door with a small blast radius. An interrupted request could leave stale rings. Test cancellation and the outgoing result as well as a chosen casualty.
