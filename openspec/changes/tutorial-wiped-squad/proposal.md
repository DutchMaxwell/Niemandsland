# Offer a new try when the Melee lesson loses its squad

## Why
The Melee lesson of Trial by Fire is played with fair dice, so the player's squad can be wiped out
in the fight. The lesson then carries on: its cards describe a squad that no longer exists, and the
rounds keep running behind them.

## What Changes
When the squad the lesson is about has no model left, the lesson card says so and offers to play the
chapter again from the start. The chapter counts as not completed.
Loading a saved game ends the lesson and removes its card, so no button of a left lesson can replace
that game. A lesson card acts on one way out only.

## Capabilities

### Modified Capabilities
- `tutorial-practice` gains the behaviour of the Melee lesson once its squad is gone.

## Non-goals
Changing the dice, the armies or the steps of the lesson, or the other lessons.

## Impact
The lesson card, the lesson runner, the Melee chapter, and leaving any lesson by loading a saved game.
Save files are not touched.
