# Design

## Context

Parry(X) is resolved in `core/nml-core/src/dice.rs`. A Parry event rolls a number of dice capped by the
incoming hits, counts faces of 6 or more, and cancels that many hits. The strike path
(`parry_strike`, called from the melee strike fold) and the Bloodthirsty Fighter follow-up path
(`parry_event` inside the follow-up strike) cancel hits by sorting them with `combat::hit_ev`, the
existing expected-damage estimate. Impact used to have its own path (`parry_cancel`, called from
`sim.rs`'s `impact_with_parry`), which cancelled the heavy Impact pool before the plain pool; from
epoch 75 Impact hits are never parried (maintainer ruling), so that path only serves records stamped 74
or below. No owner is asked, and none of these paths records which hit groups were involved or why
the automatic order was chosen.

The save path reads far more than AP. A hit's outcome depends on the effective save threshold and AP
after attacker and defender folds, whether the hit is an unmodified six that receives an on-6 AP
bonus, Deadly and per-model overkill, Regeneration bypass, Bane save re-rolls, Shred extra wounds on
failed save ones, Scourge's morale count, Sergeant's separate save batch, Bloodthirsty Fighter's
free extra attacks from failed save ones, and Takedown's single-model resolution. Two hits with the
same printed AP can therefore have different effects, and two different weapons can have the same
effect.

## Terms

- **hit group** (new glossary term): the remaining hits of one Parry event that come from the same
  strike row with the same unmuted-six flag. A group is described by its remaining count, its
  sources' names and the effects a player sees, and it is the unit of an answer.
- **parry pick** (new glossary term): the defending unit owner's choice of how many hits each hit group
  loses when a Parry roll cancels some but not all hits and the event has more than one group before
  the cancellation.
- **recommendation**: the exact ranked hits the existing expected-loss order takes, kept with their
  indices, and expressed as a count per group. It is shown as the suggested answer and is the answer
  used by the computer and by any fallback.
- **pending pick**: the open Parry question for an activation that is waiting for its owner. Nothing
  about it is stored on the board; the tape's dice ask the same question again on replay, and the
  answer carries a mark of the roll faces and the ordered group rows. See D7.
- Existing glossary terms used as defined: rules core, table, door, activation, battle log, rules
  epoch, owner request, unit owner, side on turn, living spec, capability, snapshot pin, digest.

## Decisions

### D1. What makes two hits the same

Grouping follows the unit in which the strike already takes hits away, not a recalculated save. The
melee strike builds one row per striking group and weapon profile (`pending`); during the Parry roll
its candidate list holds one entry per remaining hit with the expected-loss value, the row index and
whether the hit is an unmuted six. A remaining hit therefore belongs to `(row, six flag)`: the row it
came from and whether it is an unmuted six.

The six flag splits a row only when a six does more there: the profile has an on-6 AP bonus, or a
granted or printed Rending or Destructive effect gives one. When in doubt the hit is split into its
own group.

Two rows become one group only when their striker and their printed profile are equal in every field
except the weapon name. There is no calculated equality: groups never compare an effective save, an
active grant or a widened condition. A question that a rare case did not need is harmless; a hidden
difference between merged hits is not.

Weapon names and owning units are shown on the card and named in the battle log; they describe
provenance and do not split hits whose striker and printed profile are otherwise equal. Hits in one
group are never individually selectable: the answer is the number cancelled from the group. The
original order of hits inside a group is preserved, so removal never reorders the remaining hits or
changes the draw order of later sub-batches.

### D2. When a pick is asked

A Parry event asks the defending owner only when both are true:

1. some, but not all, hits are cancelled by the Parry roll; and
2. the event has more than one group before the cancellation.

A single group is never asked: there is nothing to choose when every answer leaves the same group of
hits, whatever unknown differences that group may contain. With several groups, a partial cancellation
asks even if a rare case would have left the same result either way. The pick is silent when zero hits
are cancelled, when all hits are cancelled, when the event has only one group before the cancellation,
or when Parry does not roll for that attack. In particular a Regiments block charged outside its front
rolls no Parry dice and is not asked.

The pick occurs immediately after the Parry dice are rolled and before any save or Protection step
that the cancelled hits would feed:

- the main melee strike, after every hit pool is rolled and before any save batch;
- the Bloodthirsty Fighter follow-up strike, as its own Parry event, after its extra hit roll and
  before its save batch. The follow-up has one row and saves all its hits together; it asks no
  question unless a real difference between its hits is found, and none is known.

Impact is not a pick site. From epoch 75 Impact hits are never parried, so at epoch 245 no Parry dice
are rolled for Impact and no Impact pick exists. A record stamped 74 or below keeps its Parry draw and
its existing heavy-first automatic cancellation unchanged.

The pick itself draws no die and adds no save roll; the chosen cancellation then feeds the existing
save batches in their existing order.

### D3. Who answers and how an answer is carried

The unit owner of the defending unit answers, not the attacker, not the side on turn and not the
machine that happens to be resolving the attack. That includes a guest defender in an online room and
a player whose turn it is not. The existing owner-request path carries the choice: the host or
resolving machine sends the question with the owner's unit, the table on the owning machine shows the
card, and the answer returns as one option. When the defender is an AI unit, the recommendation is
taken without a card.

An empty seat, a timeout, a closed card or a lost connection keeps the recommendation and is logged as
the automatic answer. A reconnect during an unresolved pick reuses the same question id and resolves
the pick once; the owner-request journal returns the same answer on a duplicate, and a replayed answer
never lands the cancellations twice. An answer counts only for its own event: it carries a short checksum mark of
the faces of the Parry roll and of the ordered groups with their counts and full row keys (striker
and printed profile, as `RowKey` holds them), so two rows that display alike but differ in Shred
still have different marks. `Event::validate` compares the mark with the current event before
accepting the counts and refuses another roll with "this answer belongs to another Parry roll". An
answer with the wrong number of group counts, a count above a group's remaining hits, a wrong total
or a stale mark is rejected as a whole before any save. An answer without a mark is still checked by
the counts alone.

### D4. Question id and answer shape

The core builds the choice id as:

`parry_pick:<attacker>:<defender>:melee:<phase>#<n>`

where `<attacker>` and `<defender>` are the unit keys used by the existing melee wound choices,
`<phase>` is `strike` or `followup`, and `<n>` is the 1-based ordinal of the Parry event
for that attacker, defender and phase within the activation. The same pair can meet more than one
Parry event in an activation: a Counter strike and a non-Counter strike-back are two `strike`
events, and several Bloodthirsty Fighter profiles, weapons or joined heroes create several
`followup` events. Every event therefore has its own id, for example `...:followup#2`. The prefix
follows the existing `wound_alloc:` and `blast_split:` convention.

The core sends no list of every legal answer. It sends the hit groups, their remaining counts, the
total number of blocked hits, the recommendation, the Parry roll faces and the mark. Each group's
display facts (its weapon names, printed AP, Deadly and its on-six marker) come from the group's row
and are for display only. The mark is a short core-made checksum of the roll faces and the ordered
groups with their counts and full row keys (striker, printed profile and six flag), not the
recommendation, because the counts say how many hits of each group are blocked and hits inside a
group are alike by their key. The table
returns one answer string written as `<counts>@<mark>`, for example `1,0@9f3c…`, with one cancelled
count per displayed group in displayed group order, separated by commas. An answer without a mark is
checked by the counts alone, as before. An empty answer or `auto` means the recommendation stands.
The core validates an answer by rule, as it validates `wound_alloc`: the mark must belong to this
event and roll, the string has one count per displayed group, no count exceeds that group's remaining
hits and the counts sum to the blocked-hit total. There is no per-die option.

Every new id shape and every new answer token has its row and scenario in
`test/one_core/choice_coverage_test.gd`. The new kind is enabled by default with the other shipped
choices, has its own purpose sentence, is probed by the door for every human seat, and uses the
existing owner-answer validation (or an explicit strict check when the answer is not a plain list
member). The coverage suite must fail when a new phase or answer shape is added without a row.

### D5. Recommendation and the computer

The recommendation is the very list of hits today's sort takes, kept with their indices. For a melee
strike that is the candidate list: one entry per remaining hit with its `combat::hit_ev` value, its
row index and its six flag, sorted by value in stable order; the recommendation is the first blocked
entries. Its per-group counts are those entries' groups.

The automatic answer, an empty answer and the suggested counts cancel exactly the ranked indices of
the recommendation, so a recorded game below the new epoch and the computer's play stay unchanged.
Any other answer cancels the first hits of each group in today's order. Grouping does not reorder hits
inside a group, and the allocation offered as the recommendation is the one those hits produce after
grouping.

The computer and the native policy use the recommendation and never open a question. A human
defender sees the recommendation marked as suggested; choosing another valid allocation applies it.
The recommendation itself is not part of this change: if the estimate changes later, the suggestion
and the computer follow the same existing order.

### D6. Table card and battle-log line

The table's choice handling uses one existing `PromptCard` and asks hit by hit. It shows, before any
save or Protection step:

- the heading "Parry blocks N hits of <attacker>. Choose hit i of N";
- one button per hit group with hits left, naming its source, its remaining count and its visible
  effects (for example "Great Weapon, AP(2): 3 hits"), where choosing a button blocks one hit of
  that group;
- a "Block the suggested ones" action that fills every remaining hit from the core's recommendation;
  and
- a cancel path that keeps the recommendation.

The card does not decide which groups exist or what an effect is; those facts come from the core
choice context. The table keeps only the partial local choices and returns one count string when the
last blocked hit is chosen. Because the core sends no list of legal answers, the card never shows
answer lists and the core validates the returned counts by rule. Closing the card at any step keeps
the recommendation.

The hit-by-hit card reuses one existing `PromptCard` in place. It asks one hit at a time instead of
listing dozens of legal answers, which keeps the card and its payload small. Tasks 1.1 and 1.2 do
not depend on the table card.

When a pick is made, the common battle log gets one line naming Parry, the defending unit, the source
names of the cancelled and remaining groups and the chosen counts. When no pick is needed, no pick
line is added, and the existing Parry roll line keeps its meaning. The known issue line "Parry." in
`docs/KNOWN_ISSUES.md` is removed in the table task, when a player can actually make the choice.

### D7. Resume, state and bindings

Nothing is stored on the board or in the activation state for an open pick. The tape has the dice,
so a replay asks the same question again; the answer carries the mark of the question it was given
to. There is no pending-pick record, no clearing at the end of an activation and no retained answer:
a record shared by handles would have to be written, compared, cleared and carried at every exit,
and each exit would be a gap. The same question facts, including the mark, are returned through the
Godot activation call and the Python step call. The Python step also takes the `human_seats` mask
(default 0), so a caller can be asked at all; the Godot seam already has it. Before an answer is
accepted the mark is compared with the current event's faces and rows; a good answer is applied once
with no extra dice, a stale or overdraw answer is refused before any save batch, and the
recommendation stands when no valid answer is available.

### D8. Epoch

`core/nml-core/src/pending/parry_pick.rs` defines `PENDING_EPOCH_PARRY_PICK: u32 = 245`. Live play
stays on epoch 199 until the release switch. Every recorded epoch below 245 keeps the existing
cancellation order, dice consumption and battle-log lines byte-exact, including the pre-75 Impact
heavy-first order. At epoch 245 the grouped pick and its marked answers are active. Below 245 no mark
is produced and the old automatic cancellation runs unchanged.

## Module structure

- `core/nml-core/src/parry_choice.rs` (new, pure module, narrow interface): builds hit groups from the
  strike rows and six flags, determines whether a pick is needed, builds the event's ordinal question
  id, validates chosen counts by rule and keeps the ranked candidate indices as the recommendation.
  It calls no dice and no UI. The melee strike site calls it (the follow-up has one row and stays
  silent), so one definition of "same hit" serves every system; Impact is not a pick site at 245.
- `core/nml-core/src/pending/parry_pick.rs` (new): the epoch-245 constant, following the pending-epoch
  convention.
- `core/nml-core/src/dice.rs` and `core/nml-core/src/combat.rs`: keep only the call sites and the
  existing expected-loss ranking; the logic lives in the new module. `sim.rs` keeps the pre-75 Impact
  path and state glue unchanged; it calls no pick for Impact at 245.
- Bindings: `core/nml-core-godot` exposes the choice facts and mark through the activation call;
  `core/nml-core-py` exposes the same through the Python step call, with the `human_seats` mask.
  Both run the same validation.
- Table: `scripts/solo/core_activation.gd` probes and routes the choice, `scripts/owner_requests.gd`
  carries the remote owner request and reconnect replay, and `scripts/solo/parry_pick.gd` (new) holds
  the card presentation over the existing `PromptCard`. `scripts/main.gd` only dispatches the kind to
  that card. The table never computes an effect or a legal allocation.
- Tests: Rust unit cases for grouping, silence, validation, replay and epoch digests; Python step
  cases; Godot choice coverage rows; the table card/owner/reconnect suite; a still of the card and a
  log-line check.

## Risks

1. Wrong equivalence merges or splits hits, changing which allocation the defender is offered.
   Mitigation: rows come from the strike's own `pending` rows and six flag, two rows merge only when
   striker and printed profile agree in every field except the name, and when in doubt a six split is
   kept. Red-first cases cover a Rending six, AP, Deadly, Regeneration bypass, Bane, Shred, Scourge,
   Sergeant, Bloodthirsty, Takedown, the Thrust and Growth examples and equal profiles of two
   strikers. Merge risk: two-way door; blast radius medium (Parry units in melee).
2. The cancel allocation changes sub-batch order and therefore the dice stream. Mitigation: preserve
   order inside groups, keep every roll count and order below 245 byte-exact, and prove no extra draws
   after a valid answer. Merge risk: one-way door for recorded outcomes at 245 and above if the epoch
   gate is wrong; blast radius large unless guarded. The pending epoch and byte-identity tests guard
   it.
3. `dice.rs`, `sim.rs` and `unit.rs` are shared with concurrent rules work. Mitigation: new logic goes
   in `parry_choice.rs`; only calls are added to the shared files and the touched functions are named
   before the core task starts.
4. Remote owner, reconnect and two resolvers can ask twice or land the pick twice. Mitigation: reuse
   the owner-request journal/replay, reuse the same question id, return the same answer on a
   duplicate and resolve once.
5. A new card subsystem would add table code. Mitigation: reuse one existing `PromptCard` in place
   and ask hit by hit, which keeps the card and its payload small. Merge risk: two-way door; blast
   radius small (one card).

## Rulebook readings

Only the rule name and the parts needed for the design are recorded here; no rulebook sentence is
copied. Parry(X) stands in the Age of Fantasy, Age of Fantasy: Skirmish and Age of Fantasy: Regiments
core rules and is a defensive melee rule: the defender rolls up to the incoming hits, and a successful
roll lets the defender ignore one hit. Age of Fantasy: Regiments keeps its front-charge restriction
from epoch 212, so outside that case there are no Parry dice and no pick. The choice belongs to the
defending player; the core controls the dice and the legality of the options, while the owner chooses
among legal allocations.

## Open decisions

None for the specification.
