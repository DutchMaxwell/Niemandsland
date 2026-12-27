# The host's table plays the computer, for two allied people

## Why
Two people can play together against NACHTMAHR in one online room. Today the table that ends an activation also plays
the computer's answer to it. So the computer is played by one table now and by the other one later:

- When a guest's connection is lost while their table plays the computer, the computer's unit is marked as activated
  and never shoots, or its last units of the round never act.
- Each table counts the answers the computer owes on its own, and the two counts drift apart.
- While one table plays the computer, the other player can activate, move and shoot. Their attack is then judged on a
  board that the computer is changing.
- Owner, ally and side on turn are treated as one thing, the seat number. An ally is then neither friend nor enemy.

## What Changes
- **The host's table alone plays the computer**: its deployment, its activations, its last units of a round.
- **One answer for one End.** The host writes the owed answer down together with the End it records, also when a lost
  connection has ended the activation. No second message can be lost, and nothing is answered twice.
- **Three words for three things.** The owner commands a unit. The side is friend or enemy: all people of the room are
  one side, the computer is the other. The side on turn says who activates next.
- **Everybody waits while the computer plays.** This is a technical hold. Looking, measuring, chat and answers stay
  open.
- **Coordinate is one step for two units.** Bearer and receiver owe one answer, also when the connection is lost in
  between. The receiver may be an ally's unit; its owner plays it.
- **A partner who is gone does not stop the game.** The units of a partner who left are passed over until they return;
  when a connection stays lost, the host may end the round with Next round.
- Both battle logs show every line of the computer's turn once.

## Capabilities

### New Capabilities
- `online-play/allied-computer-turn`: who plays the computer in a room with two or more people, whom a unit belongs
  to, who is friend and enemy, who is on turn, and what a lost connection or a loaded game does to it.

### Modified Capabilities
None. The living specs do not describe online rooms yet.

## Non-goals
- The way back of a lost player, the grant of an activation and the table number are the change
  `online-action-recovery`. That change is merged and built first; this one only says what the computer adds to it.
- No change to the one-inch distance: it holds between any two units, allies included, and its hint stays.
- No change to how strong NACHTMAHR plays or how it decides.
- No rule break is refused that the game only warns about today. A hold is not a judgement of a move.
- Allies do not command each other's units.
- No computer that fights on the people's side, and no two computers in one room.
- Solo games, games of two people without the computer and shared-screen games do not change.

## Impact
Online rooms with a computer seat: turn order, the computer's answers, the end of a round, targets, auras, objectives,
Next round, Coordinate and Delayed Action, saving and loading. Regiments are not playable online yet and follow later.

What two allied players notice, because friend and enemy go by side as the rules for team games say:
- an aura or a spell for friendly units reaches the partner's units, and the partner's transport can be boarded;
- an objective that both hold is held once, by the side, and both share the score;
- one partner can hand on to a unit of the other;
- nobody undoes, deletes or presses Next round while the computer plays, as in a game of one person today.

## Decided by the maintainer
A player feels these. The spec holds them as requirements.

1. **A partner who left the room on purpose.** Their units are passed over, round by round, until they return, so the
   host can finish the game. A lost connection keeps counting as present.
2. **A partner whose connection stays lost.** The host may end the round with Next round, and the question names the
   units of the partner that have not acted.

What the guest's copy can do when the host does not come back is decided in `online-action-recovery`, once for games
with and without a computer.
