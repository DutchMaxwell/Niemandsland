# Design

## Terms
- **NACHTMAHR**, **activation**, **battle log**, **owner request**, **rules core**: as in `docs/glossary.md`.
- New in the glossary with this change: **unit owner**, **side**, **side on turn**, **owed answer**, **technical
  hold**.
- From the change `online-action-recovery`, which is merged first: the host's **record**, the **grant** of an
  activation, the **table number**, the **way back** and the **return window** of 25 seconds.
- **People's side**: all people of the room. **Bearer** and **receiver**: the unit that hands on with Coordinate and
  the unit it hands on to.

## Three questions, three answers
| Question | Answered by | Used for |
| --- | --- | --- |
| Who may press, move, choose, answer? | unit owner | Activate, drag, End, questions, Second Wind, once-per-game choices |
| Friend or enemy? | side | targets, auras, spells, one-inch distance, objectives, area effects, victory, units left to act |
| Who begins the next activation? | side on turn, then the first grant | Activate, the computer's answer, end of the round |

An ally's unit is therefore a friend that somebody else commands. No code may take one of the three from another.

## One co-op game, step by step
Host and guest play together, NACHTMAHR is the other side. The owner of the next step stands in the second column.

| # | Owner of the next step | What happens |
| --- | --- | --- |
| 1 | guest | presses Activate for unit A |
| 2 | host | grants it; the host's own Activate is refused from now on |
| 3 | guest's table | walks and attacks; throws the dice of the computer's unit and makes its choices automatically |
| 4 | guest | presses End |
| 5 | host | records End, one owed answer and the hand-over of the turn as one step; the hold begins on both tables |
| 6 | host's table | plays one activation of the computer; the guest sees every step and every line |
| 7 | guest | is asked for the defence dice of unit B: 120 seconds, then the automatic choice at the host |
| 8 | host's table | finishes the activation; owed answers 0, the people's side is on turn, the hold ends |
| 9 | guest | ends unit C with Coordinate and names unit D |
| 10 | host | records the hand-over; nothing is owed yet, only D may be activated |
| 11 | guest | the connection is lost before D has begun |
| 12 | host | keeps the hand-over; nobody else may begin |
| 13a | guest | is back after ten seconds, plays D; go on at 14 |
| 13b | host | after 25 seconds counts the hand-over as declined; D stays to be activated later; go on at 14 |
| 14 | host | records one owed answer for C, or for C and D together |
| 15 | host's table | plays the computer's unit; the guest is lost again while it walks |
| 16 | host's table | plays on; a question to the guest is answered by the automatic choice; the unit shoots and ends |
| 17 | host or guest | the people's side is on turn; the first grant counts; a lost guest keeps their units |
| 18 | host's table | the host's connection is lost while the computer plays; the unit plays on, a question to the guest stays open |
| 19 | host | is back within 20 seconds; the guest's table builds the host's table, the question is asked again |
| 20 | host | saves while a unit of the computer walks and loads that file: new table number, the grant is void |
| 21 | host's table | plays that activation from its start; the file says one answer is owed |
| 22 | host's table | the people's side has no unit left: the computer's last units one after another, then the round closes once |

Steps 13a and 13b exclude each other: the host decides once, at the return or at the end of the window, and never
both.

## Module structure
- **The computer's turn** (the co-op part of the table, one small module): asks "is an answer owed?", plays it, and
  sends its lines to both logs. It exists on every table and acts only at the host.
- **The owed answers** stay where they are saved today, in the match state. New is who writes them: the host, in the
  same step that records an End. The identity is the running number of the activation, so an End that is told again or
  a mark that is set again owes nothing. A guest's table shows the count and never changes it.
- **Side** (new, small): one function from seat to side. The table and the snapshot for the rules core both ask it.
  The core then gets two sides, as it expects, and needs no change.
- **The hold** is the grant of `online-action-recovery`, given to the computer. There is no second lock beside it.
- **The hand-over** is part of the grant: it says who alone may ask next.

## Messages
- The guest sends what it sends for every activation, with table number and activation number. A separate request for
  the computer's answer is not needed for play; if one is sent, it changes nothing that the record does not already
  say.
- The host sends side on turn, owed answers, open hand-over and the hold with its record of the End and with the full
  table.
- The list of the computer's seats goes from the host to everybody. A guest's wish is a request.

## Alternatives not taken
- **The table that ends the activation plays the answer** (today). Every loss measured in co-op came from it: the
  computer's turn ends with the connection of a person who is not even on turn.
- **The guest asks for the answer in a message of its own.** The End can arrive and the request can be lost; then
  somebody has to guess whether an answer is owed.
- **The host makes every choice of a computer's unit, also in a guest's attack.** It would cost a message there and
  back for each group of wounds, and the automatic choice is the same on both tables.
- **The other person may go on while the computer plays.** Their attack would be judged on a board that is about to
  change.

## Risks
- **The hold does not end.** Both people would wait for ever. It ends with the record of the computer's activation,
  with a new table number, and when the computer finds no unit to play. Guard: a test that makes the computer's
  activation fail in the middle. Two-way door, large blast radius (every co-op game).
- **More waiting than today.** The guest can no longer act during the computer's turn. Two-way door, medium.
- **Friend and enemy by side changes what counts for whom** in co-op: auras reach allies, objectives are held
  together. Games of one or two people are not touched. Two-way door, medium.
- **Old files.** What was not written down counts as answered; the computer may lose one activation of the current
  round, and never gains one. Two-way door, small.
- No rules epoch: the rules core gets the same questions with the right sides; its outcomes for a recorded game stay
  the same.
