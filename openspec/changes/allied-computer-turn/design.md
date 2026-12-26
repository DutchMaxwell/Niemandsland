# Design

## Terms
- **NACHTMAHR**, **activation**, **battle log**, **owner request**, **rules core**: as in `docs/glossary.md`.
- New in the glossary with this change: **unit owner**, **side**, **side on turn**, **owed answer**, **technical
  hold**.
- From the change `online-action-recovery`, which is merged first: the host's **record**, the **grant** of an
  activation, the **table number**, the **way back** and **settling**, at the latest 25 seconds after the first loss.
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
Letters mark alternatives: only one of them happens.

| # | Owner of the next step | What happens |
| --- | --- | --- |
| 1 | guest | asks to activate unit A; the host's player presses Activate for a unit of their own |
| 2 | host's table | grants one of the two, here A, and records it before either begins; the other press begins nothing |
| 3 | guest's table | walks and attacks; throws the dice of the computer's unit and makes its choices automatically; a unit of the host's player is asked for, if one is hit |
| 4 | guest | presses End |
| 5 | host's table | records End, one owed answer and the hand-over of the turn as one step; the hold counts at the host at once, on the guest's table with the message |
| 6 | host's table | plays one activation of the computer; the guest sees every step and every line |
| 7a | guest | is asked for the defence dice of unit B: 120 seconds, then the automatic choice at the host |
| 7b | host's table | the guest is lost while the question is open: the automatic choice at once |
| 7c | guest | is on the way back when the question comes up: it opens when their table stands, in what is left of its time |
| 8 | host's table | records the end of the computer's activation; owed answers 0; checks who still has units; the people's side is on turn, the hold ends |
| 9 | guest | asks to activate unit C, gets the grant, ends C with Coordinate and names unit D |
| 10 | host's table | records End and hand-over; reserves D for D's owner before C is closed; nothing is owed yet |
| 11 | guest | the connection is lost before D has begun; D is the guest's own |
| 12 | host's table | keeps the hand-over; nobody else may begin; were D the host's, the host's player would play it now |
| 13a | guest | their table stands again after ten seconds, before the time is over; the host grants D |
| 13b | host's table | 25 seconds are over and D has not begun: declined, once; D stays to be activated later; go on at 14 |
| 13c | host's table | D was open at the loss: it is settled first. It ends: the pair is closed. It goes back to its start: again with 13a or 13b |
| 14 | host's table | records one owed answer for C, or for C and D together; checks again who still has units |
| 15 | host's table | plays the computer's unit; the guest is lost again while it walks |
| 16 | host's table | plays on; a question to the guest is answered by the automatic choice; the unit shoots and ends; the guest finds it on return and touches nothing before their table stands |
| 17 | host or guest | the people's side is on turn; one of them ends a unit; step 5 follows |
| 17a | nobody who is there | only the lost guest has units left: the table waits and says for whom; the host may end the round with Next round, and the question names these units |
| 17b | host | the guest has left on purpose instead: their units are passed over until they return, nothing waits for them |
| 18 | host's table | plays the next answer; the host's own connection is lost meanwhile; the unit plays on until a question to the guest needs an answer; the guest's table is still |
| 19a | guest | the host is back; the guest's table builds the host's table; the same question opens with what was left of its time, or the answer the guest had given counts |
| 19b | host | the relay has closed the room: everything open ends; the host's table settles what was open and stays the game; a guest's copy plays no computer |
| 20 | host | saves by hand while a unit of the computer walks: the file holds the start of that activation, the End before it, one owed answer |
| 21 | host's table | the file is loaded: new table number, the old grant is void, the answer is granted anew and played once |
| 22 | host's table | after an End no person has a unit left, connected or not: the computer's last units one after another, then the round is closed once and the opener of the next one is named; the hold ends after that |

## When the computer's own activation fails
| What has happened | What the host records | What is owed |
| --- | --- | --- |
| an effect has landed or a result is recorded, a volley that missed included | the attack is closed like one whose attacker does not come back, with blocks, strike back and tests; the unit is activated | nothing, that was the answer |
| neither, first time | the unit is back at its start, the reason of the second try in both logs | the same answer, tried once more |
| neither, second time | a pass, with its reason in both logs | nothing |

The first row holds for both tries. It uses the input of the rules core that `online-action-recovery` adds for an
attacker who stays away: only throws to hit that were not made fall away, Impact and extra blows included.

## Module structure
- **The computer's turn** (the co-op part of the table, one small module): asks "is an answer owed?", plays it, and
  sends its lines to both logs. It exists on every table and acts only at the host.
- **The owed answers** stay where they are saved today, in the match state. New is who writes them: the host, in the
  same step that records an End, or that settles a cut activation which ends. The identity is room, table and running
  number of the activation, so an End that is told again or a mark that is set again owes nothing. A guest's table
  shows the count and never changes it.
- **Side** (new, small): one function from seat to side. The table and the snapshot for the rules core both ask it.
  The core then gets two sides, as it expects, and needs no change. That a table is a co-op table is written down when
  the game is set up and saved with it; it is never read off from who is present.
- **The hold** is the grant of `online-action-recovery`, given to the computer. There is no second lock beside it. It
  covers the opening of a round, the last units and the closing of the round as well, where no answer is owed.
- **The hand-over** is part of the grant: it names the receiver and its owner, who alone may ask next.
- **The end of a round** is one record at the host with one number. An End that is told again finds it closed.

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
  with a new table number, with the end of the room, and when the computer finds no unit to play. Guard: tests that
  make the computer's activation fail before and after its first wound. Two-way door, large blast radius (every co-op
  game).
- **A guest's table plays the computer after all**, because it believes it is alone while the connection is lost. The
  guard that refuses it today stays until the guest's table has no such path any more, and it covers a failed return,
  a pressed Disconnect and the copy after the end of the room. Two-way door, medium.
- **More waiting than today.** The guest can no longer act during the computer's turn. Two-way door, medium.
- **Friend and enemy by side changes what counts for whom** in co-op: auras reach allies, objectives are held
  together. Games of one or two people are not touched. Two-way door, medium.
- **Old files.** What was not written down counts as answered; the computer may lose one activation of the current
  round, and never gains one. Whether an old file is a co-op game is asked once. Two-way door, small.
- No rules epoch: the rules core gets the same questions with the right sides; its outcomes for a recorded game stay
  the same.
