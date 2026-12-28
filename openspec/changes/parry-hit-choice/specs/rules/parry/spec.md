## ADDED Requirements

<!-- Sources: GF / AoF Core Rules v3.6.1 Parry(X); GF / AoF: Skirmish core rules Parry(X); GF / AoF: Regiments army book v3.6.1 Parry (front charge only, epoch 212). Only rule names, numbers and our own encoding here, never rule text. Every new option is gated by pending rules epoch 245. -->

### Requirement: Parry groups hits by strike row and six flag
The rules core SHALL group remaining Parry hits by the strike row they came from (striker and printed
profile equal in every field except the weapon name) and by whether each hit is an unmuted six. A six
SHALL split a row only when a six does more there, including a granted Rending effect; when in doubt
it SHALL be split. Groups SHALL NOT be formed by a recalculated save. Hits in a group SHALL keep
their order; an answer SHALL name a count per group.

#### Scenario: A Rending hit on a six
- **WHEN** a Rending weapon has one hit from an unmodified six and one hit from a lower face against the same defender
- **THEN** the six-hit and the other hit are separate groups because the six-hit receives the on-6 AP bonus

#### Scenario: Equal printed profiles
- **WHEN** two rows have the same striker and equal printed profiles in every field except the weapon name
- **THEN** their hits form one group and the answer cancels a number of hits from that group, never individual dice

#### Scenario: Different rows stay separate
- **WHEN** a strike has hits from different rows, for example different printed profiles or different strikers
- **THEN** their hits are separate groups, even when a calculated save outcome would look equal

### Requirement: A Parry pick is asked only when the roll cancels some hits
The rules core SHALL ask for a Parry pick only when the Parry roll cancels some but not all hits and
more than one hit group is left. It SHALL ask no question and write no pick line when no hit is
cancelled, when all hits are cancelled, when only one group is left, or when Parry does not roll for
the attack.

#### Scenario: Two different groups with one cancellation
- **WHEN** a defender faces hits from two different groups and the Parry roll cancels exactly one hit
- **THEN** the defender is asked which group loses a hit

#### Scenario: One group
- **WHEN** a defender faces hits from only one group and the Parry roll cancels some of them
- **THEN** no question is asked and the recommendation applies silently

#### Scenario: Everything cancelled
- **WHEN** the Parry roll cancels every incoming hit
- **THEN** no question is asked and no additional pick line is written

#### Scenario: No cancellation
- **WHEN** the Parry roll produces no successful face
- **THEN** no question is asked and no additional pick line is written

#### Scenario: Regiments outside the front
- **WHEN** a Regiments block with Parry is charged outside its front and rolls no Parry dice
- **THEN** no question is asked and no pick line is written

### Requirement: The defender's owner answers with counts
The owner of the defending unit SHALL answer the Parry pick. A guest, online defender or player whose
turn it is not SHALL be asked on the defending owner's machine; an AI defender SHALL use the
recommendation without a card.

#### Scenario: A non-acting guest chooses another group
- **WHEN** the defending unit belongs to a guest who is not the active player and the guest chooses an allocation different from the recommendation
- **THEN** the guest is asked and the chosen cancellations are applied once

### Requirement: The core sends groups and validates counts by rule
The core SHALL send the hit groups, remaining counts, blocked-hit total and recommendation, and SHALL
NOT send a list of every legal answer. It SHALL validate the answer by rule: one count per displayed
group, no count above that group's remaining hits and a total equal to the blocked hits. Invalid,
stale or overdraw answers SHALL be rejected before any save.

#### Scenario: An overdraw is rejected
- **WHEN** an answer cancels more hits from a group than that group has left
- **THEN** the answer is refused as a whole and no save die is drawn for the attack

#### Scenario: A wrong number of group counts is rejected
- **WHEN** an answer omits a displayed group or has a count for a group that was not shown
- **THEN** the answer is refused as a whole and no save die is drawn for the attack

#### Scenario: No list of legal answers is sent
- **WHEN** four hit groups face five blocked hits
- **THEN** the core sends the groups, their counts, the blocked total and the recommendation, not every legal count string

#### Scenario: A resumed pick has a different roll
- **WHEN** an interrupted activation is resumed with a different Parry roll than the stored question
- **THEN** the stored answer is revalidated against the current groups and roll, and a stale answer is refused before saves

#### Scenario: Reordered groups with the same shape
- **WHEN** an interrupted pick is resumed with the same group count and blocked total but the groups in a different order or with different Parry roll faces
- **THEN** the stored answer is refused before any save

### Requirement: The pick comes after the Parry dice and before saves
The pick SHALL occur immediately after the Parry dice are rolled and before any save or Protection step
for the affected hits. It SHALL apply at the main melee strike, at the Bloodthirsty Fighter follow-up
strike and at the Impact pools. For Impact, the heavy and plain pools SHALL be the two groups, and the
pick SHALL happen after both hit pools and the Parry dice are rolled and before either pool's saves.

#### Scenario: A melee strike asks before its save batch
- **WHEN** a melee strike with differing hit groups rolls Parry and cancels only some hits
- **THEN** the defender answers before any save roll for those hits

#### Scenario: A Bloodthirsty Fighter follow-up
- **WHEN** a Bloodthirsty Fighter's failed-save one creates extra hits and the follow-up rolls Parry with a partial cancellation
- **THEN** the follow-up opens its own pick before its own save batch

#### Scenario: Impact pools
- **WHEN** Impact rolls both a plain and a heavy pool with different AP and Parry cancels only some hits
- **THEN** the defender chooses the allocation across both pools before either pool's saves

### Requirement: The recommendation stays the expected-loss order
The recommendation SHALL be the exact ranked hits of the existing expected-loss order: hits ranked by
expected damage for a strike, and the heavy Impact pool before the plain pool. Automatic, empty and
suggested answers SHALL cancel exactly those hits; any other answer SHALL cancel the first hits of
each group in the existing order. The computer SHALL take the recommendation without a question, and
a closed card, timeout, empty seat or lost connection SHALL keep it.

#### Scenario: Impact with equal expected values
- **WHEN** the heavy and plain Impact pools have the same expected loss and Parry cancels some hits
- **THEN** the recommendation still cancels the heavy pool first

#### Scenario: Computer defender
- **WHEN** the defending unit is AI-owned and faces a Parry pick
- **THEN** no card is shown and the recommendation is applied

#### Scenario: A closed card
- **WHEN** a human defender closes the card without answering
- **THEN** the recommendation stands and is logged as the automatic answer

#### Scenario: A lost connection
- **WHEN** the defending owner's connection is lost before answering the pick
- **THEN** the recommendation stands

### Requirement: The question id and answer are stable and covered
The core SHALL build the id `parry_pick:<attacker>:<defender>:melee:<phase>#<n>` with `<phase>` in
`strike`, `followup`, `impact` and `<n>` the 1-based ordinal of that Parry event for the pair and
phase in the activation. An answer SHALL give one cancelled count per displayed group; empty or
`auto` selects the recommendation. The kind SHALL be default-on with its own purpose sentence and a
coverage row and scenario for every new id shape and answer token.

#### Scenario: A strike pick id and answer
- **WHEN** a strike pick is offered to the defender
- **THEN** the id is `parry_pick:<attacker>:<defender>:melee:strike#1` and the table answers with a count for each displayed group

#### Scenario: Two events of the same pair in one activation
- **WHEN** the same attacker and defender meet two strike events (Counter and strike-back) or two follow-up events in one activation
- **THEN** the events get distinct `#1` and `#2` ids and never share one question id

#### Scenario: Coverage of a new phase or answer token
- **WHEN** a new phase or answer token is added to the core without a row in the choice coverage suite
- **THEN** the coverage suite fails until the shape and its scenario are added

### Requirement: A reconnect resolves the pick once
The table SHALL carry the Parry pick over the existing owner-request path. A reconnect during an
unresolved pick SHALL reuse the same question id and its recorded answer, SHALL NOT show a second
question and SHALL resolve the cancellations once. Duplicate answers SHALL return the recorded answer.

#### Scenario: Reconnect during the pick
- **WHEN** the defending owner reconnects while the pick is open and then answers
- **THEN** the pick resolves once with that answer and no second card opens

#### Scenario: A replayed answer
- **WHEN** the same answer is delivered twice after a reconnect
- **THEN** the second delivery changes no hit and writes no second pick line

### Requirement: The card asks hit by hit
Before any save or Protection step, the card SHALL ask hit by hit: show the heading "Parry blocks
<n> hits of <attacker>. Choose hit <i> of <n>", one button per hit group with hits left naming its
source, remaining count and effects, and an action to block the suggested remainder. Closing the
card SHALL keep the recommendation.

#### Scenario: A card with two hit groups
- **WHEN** a human defender faces a partial Parry cancellation with a plain group and a Deadly group
- **THEN** the card asks for the first blocked hit, offers one button per group with its count and effects, and offers the suggested remainder before any save

#### Scenario: Blocking the suggested remainder
- **WHEN** the defender has chosen some hits and then chooses to block the suggested ones
- **THEN** the remaining blocked hits follow the core recommendation and the card returns the final counts

### Requirement: The battle log names the pick result
When a pick is made, the battle log SHALL get one line naming Parry, the defending unit, the source
names of the cancelled and remaining groups and the chosen counts. No pick line SHALL be written
when no pick is needed.

#### Scenario: The pick result in the log
- **WHEN** the defender chooses a cancellation allocation
- **THEN** one battle-log line names Parry, the defending unit, the groups and the chosen counts

### Requirement: An interrupted pick resumes without extra dice
From epoch 245 a pending pick SHALL be stored in the activation state with its question id with its
number, ordered group facts and counts, blocked-hit total, recommendation, Parry roll faces and
chosen answer. Older saves SHALL parse unchanged with serde defaults. An answer SHALL be accepted
only after the stored id, ordered groups and roll faces match the current event; a valid answer
SHALL draw no extra dice.

#### Scenario: Save and resume during the pick
- **WHEN** the game is saved while a Parry pick is open and loaded again
- **THEN** the same question with the same groups, blocked total and recommendation is restored and answering it draws no new dice

#### Scenario: A good answer draws nothing extra
- **WHEN** the defender answers with a legal allocation
- **THEN** no extra die is drawn and the save batches follow their existing order

### Requirement: Recordings below epoch 245 stay unchanged
All new behaviour SHALL be gated by pending rules epoch 245. Below 245 the existing automatic
cancellation order, every die draw and every battle-log line SHALL remain byte-identical, including
Impact's heavy-first order and the absence of any pick field in old saves. Live play SHALL remain on
epoch 199 until the release switch. At epoch 245 the grouped pick and its state SHALL be active.

#### Scenario: Replay below 245
- **WHEN** a recorded game below epoch 245 containing Parry is replayed on the new code
- **THEN** its dice sequence, cancellation result and battle log are byte-identical to the recording

#### Scenario: Save below 245
- **WHEN** an older save without a pending-pick field is loaded at an epoch below 245
- **THEN** it reads as before and the old automatic cancellation runs
