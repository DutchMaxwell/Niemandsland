# Proposal

## Why

The rules core fires the human volley, but the table still decides on its own which weapons it SHOWS (the volley's
tracers and beats) and which weapons the split-fire ask OFFERS: `_solo_attack_groups` re-derives range, sight, spent
Limited weapons, bearers and attack counts in GDScript. That is a second "who can shoot" truth beside the core's; where
the two disagree the player sees weapons the core does not fire, or is offered a weapon for a shot the core would not
take.

## What Changes

- The core's volley picks each member's weapons in ONE function (`volley_member_shots`: the member's gap, range and
  sight, spent Limited weapons out, a split group's aims, the Takedown Shot latch). The resolver calls it; on the step
  path its answer is recorded on the tray. No rule changes and no roll changes: no rules epoch.
- A read-only query `NmlCore.volley_shots(h, unit, transcript, enforce)` replays the activation's transcript with its
  shoot intent on a throw-away run and answers with that record (member, weapon, attacks, models, why), in roll order.
  The handle is only read.
- The human volley's tracers (`CoreActivation._human_shots`) and the split-fire offer names
  (`_solo_split_fire_offer_names`) read the record. An inexact record (a roll before the volley starved) is shown as the
  core recorded it and said on the console; there is no table fallback.
- Later: `_solo_attack_groups` and its orphaned helpers are deleted (a DROP of its own).
