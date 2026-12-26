# Design

## Terms
Lesson, chapter and step as in the tutorial code; squad is the player's unit of a chapter.

## Module structure
The chapter catalogue names the tag of the squad a chapter cannot go on without (empty for none). The
lesson runner stops when that tag has no model left and reports it; it keeps the table open. The lesson
card shows the message and Try again. The table restarts the chapter through the same settings the
start menu uses.

## Risks
Two-way door, small: the lesson table is thrown away and rebuilt, and nothing is written to the
player's saves. A squad wiped out in another chapter is not covered.
