# Proposal

## Why

In Age of Fantasy, Age of Fantasy: Skirmish and Age of Fantasy: Regiments a unit with Parry(X) rolls
protection dice against incoming melee hits, and a successful roll cancels one hit. When the roll
cancels only some hits and those hits do not all have the same effect, the rules leave the choice of
which hits are cancelled to the defender. Today the rules core always cancels the hits its
expected-damage estimate values highest, and the defending player is never asked.

That automatic order is a good recommendation, but it is not always the defender's choice. Cancelling
a cheaper hit may be better when the remaining hits are saved at a different AP, carry an on-6 bonus,
are Deadly, bypass Regeneration or trigger another rule the save path reads. The known issue "Parry."
in `docs/KNOWN_ISSUES.md` describes this gap: the defender cannot choose which hits are blocked.

## What Changes

- A Parry event groups the remaining hits by the strike row they came from (striker and printed
  profile equal in every field except the weapon name) and whether they are an unmuted six. The
  defender's answer is a count per group, never a choice between single dice.
- A choice is asked only when the Parry roll cancels some, but not all, hits and the event has more
  than one group before the cancellation. When the event has one group before the cancellation, when
  all hits are cancelled, when no hit is cancelled, or when Parry does not roll, there is no question
  and no additional pick line.
- The owner of the defending unit answers, including a guest or a player whose turn it is not. The
  answer is asked through the existing owner-request path; a lost connection, a closed card, a timeout
  or an empty seat keeps the recommendation, and a reconnect resolves the same pick once.
- The pick happens after the Parry dice are rolled and before saves or Protection apply. It covers the
  main strike and the Bloodthirsty Fighter follow-up strike. Impact is not a pick site: from epoch 75
  Impact hits are never parried, so at epoch 245 no Impact Parry dice are rolled; records stamped 74
  or below keep their Parry draw and heavy-first cancellation unchanged.
- The recommendation stays the existing expected-loss order and is what the computer chooses. When the
  defender is the computer, no card is shown.
- The rules core returns the hit groups, remaining counts, blocked-hit total and the recommendation
  through the Godot and Python entry points. It sends no list of every legal answer and validates a
  chosen count string by rule (one count per group, no overdraw, the blocked total), revalidating on
  resume and rejecting an invalid answer before any save. Each Parry event in an activation has its
  own ordinal question id, so a Counter strike and a strike-back or two follow-ups never share one.
- The table asks hit by hit on one card: "Parry blocks N hits of <attacker>. Choose hit i of N", one
  button per hit group, and "Block the suggested ones" for the remainder; closing keeps the
  recommendation. The battle log names the rule, the groups and the result.
- All new behaviour is gated by pending rules epoch 245. Recordings and saves below 245 keep the same
  dice draws and the same battle-log lines.

Out of scope: changing how many Parry dice a unit rolls or who may roll them; the Regiments front-charge
restriction (already epoch 212); changing how hits or saves are rolled; changing the expected-loss
recommendation itself; choosing individual dice inside a group; sending the complete list of legal
answers to the table; other owner choices; and changing the computer's policy beyond keeping the
current recommendation.

## Capabilities

### New Capabilities

- `rules/parry`: which Parry hits form a group, when the defending owner chooses cancellations, how the
  answer is asked and validated, the recommendation and the battle-log result.

### Modified Capabilities

## Impact

The rules core gains a small hit-grouping module and a pending epoch file, with call sites at the strike
and follow-up cancellation paths; the pre-75 Impact path is unchanged and Impact is not a pick site at
epoch 245. The core state and Python/Godot bindings carry the pending pick
and its answer for resume and revalidation. The table gains a hit-by-hit owner card wired to the existing
owner-request path, and the known issue line is removed when the table piece lands. Recorded games below
epoch 245 replay byte-identically, including their dice stream and battle-log lines.
