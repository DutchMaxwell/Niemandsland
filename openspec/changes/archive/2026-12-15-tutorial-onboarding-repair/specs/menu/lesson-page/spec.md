## MODIFIED Requirements

### Requirement: What a lesson card shows
A card SHALL show its position ("01" to "11", mono 14 px), lesson title (19 px, weight 500)
and one-line goal (15 px muted, omitted for Classic). The next lesson SHALL have a gold rim
and lighter fill. The state line SHALL show "Done · replay" with an OK-colour tick for completed
lessons, "Skipped · replay" for skips, gold "Next lesson" for the next untouched lesson and
nothing otherwise. Skips SHALL earn neither a tick nor completion credit.

#### Scenario: A done lesson
- **WHEN** a lesson is done
- **THEN** its card shows the tick and "Done · replay"

#### Scenario: Replay a skipped lesson
- **WHEN** the player opens a skipped lesson and completes it without skipping
- **THEN** its card changes from "Skipped · replay" to "Done · replay" and the completed total increases by one
