# Design

## Terms
Lesson, chapter and step as in the tutorial code; squad is the player's unit of a chapter.

## Module structure
The chapter catalogue names the tag of the squad a chapter cannot go on without (empty for none). The
lesson runner stops when that tag has no model left and reports it; it keeps the table open. The lesson
card shows the message and Try again. The table restarts the chapter through the same settings the
start menu uses, and leaves by the same one way off the table as the return to the menu, so code still
waiting for the next frame runs first.

The lesson card outlived a load before this change; with Try again on it that press would replace the
loaded game, so loading a saved game now removes card and runner and closes the card's exits. The map
editor, which made room for the card, drops that room and its connection when the card goes.

## Risks
Two-way door, small: the lesson table is thrown away and rebuilt, and nothing is written to the
player's saves. A squad wiped out in another chapter is not covered.
