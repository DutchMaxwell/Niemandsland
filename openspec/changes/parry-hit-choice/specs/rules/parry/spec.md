## ADDED Requirements

<!-- Sources: AoF, AoFS and AoFR core rules Parry(X) (Age of Fantasy, Age of Fantasy Skirmish, Age of Fantasy Regiments; Regiments front charge only, epoch 212). Only rule names, numbers and our own encoding here, never rule text. Every new option is gated by pending rules epoch 245. -->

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
the event has more than one group before the cancellation. It SHALL ask no question and write no pick
line when no hit is cancelled, when all hits are cancelled, when the event has one group before the
cancellation, or when Parry does not roll for the attack.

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
The core SHALL send the hit groups with remaining counts, the blocked-hit total, the recommendation, the Parry roll faces and a mark: a checksum of the faces and the ordered groups with their counts and full row keys. It SHALL NOT send every legal answer. It SHALL validate one count per group, no overdraw, the blocked total and, when present, a matching mark, rejecting invalids before any save; without a mark it checks counts alone, and empty or auto select the recommendation.

#### Scenario: An overdraw is rejected
- **WHEN** an answer cancels more hits from a group than that group has left
- **THEN** the answer is refused as a whole and no save die is drawn for the attack

#### Scenario: A wrong number of group counts is rejected
- **WHEN** an answer omits a displayed group or has a count for a group that was not shown
- **THEN** the answer is refused as a whole and no save die is drawn for the attack

#### Scenario: No list of legal answers is sent
- **WHEN** four hit groups face five blocked hits
- **THEN** the core sends the groups, their counts, the blocked total and the recommendation, not every legal count string

#### Scenario: An answer from another Parry roll
- **WHEN** an answer carries the mark of a different Parry roll for the same question id
- **THEN** the whole answer is refused with "this answer belongs to another Parry roll" and no save die is drawn

#### Scenario: Reordered groups or look-alike rows
- **WHEN** equal-length groups are reordered or two look-alike rows differ in a hidden profile field such as Shred and the old marked answer is returned
- **THEN** the answer is refused before any save

#### Scenario: An answer without a mark
- **WHEN** an answer has no `@` mark and its counts obey the rule for this event
- **THEN** it is accepted by its counts alone

### Requirement: The pick comes after the Parry dice and before saves
The pick SHALL occur immediately after the Parry dice are rolled and before any save or Protection step
for the affected hits. It SHALL apply at the main melee strike and at the Bloodthirsty Fighter
follow-up strike. Impact SHALL NOT be a pick site: from epoch 75 Impact hits are never parried, so at
epoch 245 no Parry dice are rolled for Impact; a record stamped 74 or below keeps its Parry draw and
heavy-first automatic cancellation unchanged.

#### Scenario: A melee strike asks before its save batch
- **WHEN** a melee strike with differing hit groups rolls Parry and cancels only some hits
- **THEN** the defender answers before any save roll for those hits

#### Scenario: A Bloodthirsty Fighter follow-up
- **WHEN** a Bloodthirsty Fighter's failed-save one creates extra hits, its hits form more than one group, and the follow-up rolls Parry with a partial cancellation
- **THEN** the follow-up opens its own pick before its own save batch

#### Scenario: Impact is not asked at epoch 245
- **WHEN** an Impact strike with a Parry defender resolves at epoch 245
- **THEN** no Parry dice are rolled and no Parry pick is opened

### Requirement: The recommendation stays the expected-loss order
The recommendation SHALL be the exact ranked hits of the existing expected-loss order: hits ranked by
expected damage for a strike. Automatic, empty and suggested answers SHALL cancel exactly those hits;
any other answer SHALL cancel the first hits of each group in the existing order. The computer SHALL
take the recommendation without a question, and a closed card, timeout, empty seat or lost connection
SHALL keep it.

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
`strike`, `followup` and `<n>` the 1-based ordinal of that Parry event for the pair and
phase in the activation. An answer SHALL give one cancelled count per displayed group, optionally followed by `@<mark>`; empty or `auto` selects the recommendation. The kind SHALL be default-on with its own purpose sentence and a coverage row and scenario for every new id shape and answer token.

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

### Requirement: An interrupted pick is asked again from the tape
Nothing SHALL be stored on the board or in activation state for an open pick. The tape has the dice,
so a replay SHALL ask the same question again; the answer carries the mark of the question it was
given to. A valid answer SHALL draw no extra dice, and the recommendation stands when no valid answer
is available.

#### Scenario: A replay asks the same question
- **WHEN** an activation with a Parry pick is replayed from its tape
- **THEN** the same question with the same groups, blocked total, recommendation, faces and mark is asked again and answering it draws no new dice

#### Scenario: A good answer draws nothing extra
- **WHEN** the defender answers with a legal allocation
- **THEN** no extra die is drawn, the answer applies once and the save batches follow their existing order

#### Scenario: An answer to a question that never opened
- **WHEN** a tape contains an answer to a Parry question that no event of the activation opens
- **THEN** the tape is refused at that entry's index, and the tape without that entry runs through on the same board

### Requirement: Recordings below epoch 245 stay unchanged
All new behaviour SHALL be gated by pending rules epoch 245. Below 245 the existing automatic
cancellation order, every die draw and every battle-log line SHALL remain byte-identical, including
the pre-75 Impact Parry draw and heavy-first order, and no mark SHALL be produced. Live play SHALL
remain on epoch 199 until the release switch. At epoch 245 the grouped pick and its marked answers
SHALL be active.

#### Scenario: A recording below 245
- **WHEN** a recorded game below epoch 245 containing Parry is replayed on the new code
- **THEN** its dice sequence, cancellation result, battle log and lack of a mark are byte-identical to the recording
