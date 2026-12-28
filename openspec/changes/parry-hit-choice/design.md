# Design

## Context

Parry(X) is resolved in `core/nml-core/src/dice.rs`. A Parry event rolls a number of dice capped by the
incoming hits, counts faces of 6 or more, and cancels that many hits. The strike path
(`parry_strike`, called from the melee strike fold) and the Bloodthirsty Fighter follow-up path
(`parry_event` inside the follow-up strike) cancel hits by sorting them with `combat::hit_ev`, the
existing expected-damage estimate. The Impact path (`parry_cancel`, called from `sim.rs`'s
`impact_with_parry`) cancels the heavy Impact pool before the plain pool. No owner is asked, and
neither path records which hit groups were involved or why the automatic order was chosen.

The save path reads far more than AP. A hit's outcome depends on the effective save threshold and AP
after attacker and defender folds, whether the hit is an unmodified six that receives an on-6 AP
bonus, Deadly and per-model overkill, Regeneration bypass, Bane save re-rolls, Shred extra wounds on
failed save ones, Scourge's morale count, Sergeant's separate save batch, Bloodthirsty Fighter's
free extra attacks from failed save ones, and Takedown's single-model resolution. Two hits with the
same printed AP can therefore have different effects, and two different weapons can have the same
effect.

## Terms

- **hit group** (new glossary term): the remaining hits of one Parry event that share every property
  that changes their save outcome or their follow-up. A group is described by its remaining count,
  its sources' names and the effects a player sees, and it is the unit of an answer.
- **parry pick** (new glossary term): the defending unit owner's choice of how many hits each hit group
  loses when a Parry roll cancels some but not all hits and the legal answers do not leave equivalent
  results.
- **recommendation**: the allocation produced by the existing expected-loss order. It is shown as the
  suggested answer and is the answer used by the computer and by any fallback.
- **pending pick**: the question, hit groups, legal count allocations and current answer stored for an
  activation that is waiting for its owner, saved and resumed without drawing new dice.
- Existing glossary terms used as defined: rules core, table, door, activation, battle log, rules
  epoch, owner request, unit owner, side on turn, living spec, capability, snapshot pin, digest.

## Decisions

### D1. What makes two hits the same

Two remaining hits belong to the same hit group when every property below is equal. This list is read
from the save and aftermath code in `dice.rs`, not inferred from the rule name.

- The save threshold the hit faces, after Shielded, Guarded, defense modifiers and the hit's Pierce
  effect, and the effective AP after attacker AP modifiers and the defender's Fortified and Fortified
  Growth cuts. AP differences that survive those cuts separate groups.
- Whether the hit is an unmodified six that receives an on-6 AP bonus (on-6 AP, Rending, Destructive
  or a granted Rending effect). A Rending hit that rolled a six is a different group from a Rending hit
  that did not.
- Deadly(X), including the per-model landing and its overkill rule.
- Regeneration bypass (Rending, Unstoppable, a granted Rending or Unstoppable effect, Disintegrate and
  the defender's skip rules). A hit that ignores Regeneration is a different group from one that does
  not.
- Bane, including whether its condition is met and whether it widens the successful-save re-roll window.
- Shred, including whether it is active, its extra-wound amount and any widened failed-save window or
  alias condition.
- Scourge, which counts unmodified failed save ones toward morale as phantom wounds.
- Sergeant, whose share of hits is resolved in its own batch with its own AP.
- Bloodthirsty Fighter, whose blocked save ones create extra attacks with the same weapon and open a
  second Parry event.
- Takedown, which resolves against one chosen model with that model's Defense and loses overkill.

Source weapon names and owning units are shown on the card and named in the battle log; they describe
provenance and do not by themselves split a group when the effects above are equal. Hits in one group
are never individually selectable: the answer is the number cancelled from the group. The original
order of hits inside a group is preserved, so removal never reorders the remaining hits or changes the
draw order of later sub-batches.

### D2. When a pick is asked

A Parry event asks the defending owner only when both are true:

1. some, but not all, hits are cancelled by the Parry roll; and
2. at least two legal allocations leave remaining hits with different effects.

Two different hit groups with one successful Parry die therefore ask: cancelling one group leaves the
other, and the two possible remainders differ. The pick is silent when zero hits are cancelled, when
all hits are cancelled, when every remaining hit has the same effect (the answer cannot change the
outcome), or when Parry does not roll for that attack. In particular a Regiments block charged outside
its front rolls no Parry dice and is not asked.

The pick occurs immediately after the Parry dice are rolled and before any save or Protection step
that the cancelled hits would feed:

- the main melee strike, after every hit pool is rolled and before any save batch;
- the Bloodthirsty Fighter follow-up strike, as its own Parry event, after its extra hit roll and
  before its save batch;
- Impact, after both Impact hit pools and the Parry dice are rolled and before either pool's saves.
  The heavy and plain Impact pools are different groups when their AP differs; a pool that is empty
  does not create an option.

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
the pick once; a duplicate or replayed answer returns the already recorded answer and never lands the
cancellations twice. A resumed activation revalidates the stored question against the current hit
groups and Parry roll. An unknown allocation, a count above a group's remaining hits, a wrong total or
a stale roll is rejected as a whole before any save.

### D4. Question id and answer shape

The core builds the choice id as:

`parry_pick:<attacker>:<defender>:melee:<phase>`

where `<attacker>` and `<defender>` are the unit keys used by the existing melee wound choices and
`<phase>` is `strike`, `followup` or `impact`. The prefix follows the existing `wound_alloc:` and
`blast_split:` convention. The hit groups, their counts and effects travel in the choice context.

Each legal answer is one option string listing the number cancelled from each displayed group, in the
displayed group order, separated by commas (for example `2` for one group or `2,1` for two). The core
offers every legal allocation whose counts sum to the successful Parry rolls and stay within each
group's remaining hits. The table returns exactly one offered option; an empty answer or `auto` means
the recommendation stands. There is no per-die option.

Every new id shape and every new answer token has its row and scenario in
`test/one_core/choice_coverage_test.gd`. The new kind is enabled by default with the other shipped
choices, has its own purpose sentence, is probed by the door for every human seat, and uses the
existing owner-answer validation (or an explicit strict check when the option is not a plain list
member). The coverage suite must fail when a new phase or option shape is added without a row.

### D5. Recommendation and the computer

The recommendation keeps today's expected-loss order. For a melee strike it ranks individual remaining
hits by `combat::hit_ev`, keeping the current order for ties, and takes the first cancellations. For
Impact it keeps the heavy pool first, then the plain pool. Grouping does not reorder hits inside a
group, and the allocation offered as the recommendation is the one those hits produce after
grouping.

The computer and the native policy use the recommendation and never open a question. A human
defender sees the recommendation marked as suggested; choosing another offered allocation applies it.
The recommendation itself is not part of this change: if the estimate changes later, the suggestion
and the computer follow the same existing order.

### D6. Table card and battle-log line

The table's choice handling uses the existing `PromptCard` with the same button-per-option shape as
the Blast split pick (or the existing count stepper where more compact). It shows, before any save or
Protection step:

- each remaining hit group by its source weapon name, its remaining count and its visible effects;
- for each offered answer, what it cancels and what remains;
- which answer is the recommendation; and
- a cancel path that keeps the recommendation.

The card does not decide which groups exist or what an effect is; those facts come from the core
choice context. The table only names them and returns an offered option. Reusing an existing card
keeps the new adapter surface small; the census count of the new adapter function is measured before
the table task opens.

When a pick is made, the common battle log gets one line naming Parry, the defending unit, the source
names of the cancelled and remaining groups and the chosen counts. When no pick is needed, no pick
line is added, and the existing Parry roll line keeps its meaning. The known issue line "Parry." in
`docs/KNOWN_ISSUES.md` is removed in the table task, when a player can actually make the choice.

### D7. Resume, state and bindings

The pending pick belongs to the activation state: question id, phase, group description, legal
options, recommendation and the chosen answer. It is stored only from epoch 245, serialized with
`#[serde(default)]` and omitted when absent, so older saves parse unchanged and older epochs never read
it. The same facts are returned through the Godot activation call and the Python step call. A good
answer is applied once with no extra dice; a resumed pick validates the answer against the current
groups and roll before any save batch, rejects an overdraw, and uses the recommendation when no valid
answer is available.

### D8. Epoch

`core/nml-core/src/pending/parry_pick.rs` defines `PENDING_EPOCH_PARRY_PICK: u32 = 245`. Live play
stays on epoch 199 until the release switch. Every recorded epoch below 245 keeps the existing
cancellation order, dice consumption and battle-log lines byte-exact, including Impact's heavy-first
order. At epoch 245 the grouped pick and its state are active. A missing pick field below 245 reads as
absent and the old automatic cancellation runs unchanged.

## Module structure

- `core/nml-core/src/parry_choice.rs` (new, pure module, narrow interface): builds hit groups from the
  resolution facts of each remaining hit, determines whether a pick is needed, and produces legal
  count allocations and the recommended allocation. It calls no dice and no UI. Both the melee strike
  and Impact cancellation sites call it, so one definition of "same hit" serves every system.
- `core/nml-core/src/pending/parry_pick.rs` (new): the epoch-245 constant, following the pending-epoch
  convention.
- `core/nml-core/src/dice.rs` and `core/nml-core/src/combat.rs`: keep only the call sites and the
  existing expected-loss ranking; the logic lives in the new module. `sim.rs` keeps the Impact call
  site and state glue.
- Core state and I/O (`core/nml-core/src/io.rs` and the activation state): optional pending-pick record
  with serde defaults, omitted for old epochs.
- Bindings: `core/nml-core-godot` exposes the choice facts/answer through the activation call;
  `core/nml-core-py` exposes the same through the Python step call. Both run the same validation.
- Table: `scripts/solo/core_activation.gd` probes and routes the choice, `scripts/owner_requests.gd`
  carries the remote owner request and reconnect replay, and `scripts/solo/parry_pick.gd` (new) holds
  the card presentation over the existing `PromptCard`. `scripts/main.gd` only dispatches the kind to
  that card. The table never computes an effect or a legal allocation.
- Tests: Rust unit cases for grouping, silence, validation, resume and epoch digests; Python step
  cases; Godot choice coverage rows; the table card/owner/reconnect suite; a still of the card and a
  log-line check.

## Risks

1. Wrong equivalence merges or splits hits, changing which allocation the defender is offered.
   Mitigation: the grouping module reads the same facts as the save path, and red-first cases cover
   Rending on a six, AP, Deadly, Regeneration bypass, Bane, Shred, Scourge, Sergeant, Bloodthirsty and
   Takedown. Merge risk: two-way door; blast radius medium (Parry units in melee and Impact).
2. The cancel allocation changes sub-batch order and therefore the dice stream. Mitigation: preserve
   order inside groups, keep every roll count and order below 245 byte-exact, and prove no extra draws
   after a valid answer. Merge risk: one-way door for recorded outcomes at 245 and above if the epoch
   gate is wrong; blast radius large unless guarded. The pending epoch and byte-identity tests guard
   it.
3. `dice.rs`, `sim.rs` and `unit.rs` are shared with concurrent rules work. Mitigation: new logic goes
   in `parry_choice.rs`; only calls are added to the shared files and the touched functions are named
   before the core task starts.
4. Remote owner, reconnect and two resolvers can ask twice or land the pick twice. Mitigation: reuse
   the owner-request journal/replay, reuse the same question id, return the recorded answer on a
   duplicate and resolve once.
5. The question-card adapter budget is tight. Mitigation: reuse the existing `PromptCard`/split-pick
   pattern instead of a new card subsystem; the table task records the measured adapter-line cost
   before it opens. Merge risk: two-way door; blast radius small (one card).

## Rulebook readings

Only the rule name and the parts needed for the design are recorded here; no rulebook sentence is
copied. Parry(X) in the core rules for Age of Fantasy and Age of Fantasy: Skirmish is a defensive melee
rule: the defender rolls up to the incoming hits, and a successful roll lets the defender ignore one
hit. Age of Fantasy: Regiments keeps its front-charge restriction from epoch 212, so outside that case
there are no Parry dice and no pick. The choice belongs to the defending player; the core controls the
dice and the legality of the options, while the owner chooses among legal allocations.

## Open decisions

None for the specification. The adapter-line budget for the table card is measured before that task
opens and may need the maintainer's approval; it changes no requirement in this change.
