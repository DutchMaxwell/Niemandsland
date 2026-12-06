# Proposal

## Why

Reanimation is an activation-start rule that the table still resolves on its own. `begin_activation` rolls the pool on
the dice tray and spends the successes in GDScript (`_solo_try_reanimation` and its helpers, about 470 lines in
`main.gd` and 240 in `solo_controller.gd`), and the rules core is only told afterwards. The AI shoot door then marks the
start as paid. The human door refuses a Reanimation unit (deny group `activation_start_twice` in
`core_slice_deny.json`), so a human Reanimation shooter's volley is left to the players' own dice today. The AI charge
door is off unless `NML_ONE_CORE_CHARGE` is set, and it reads `core_slice_melee.json`, an allow slice with no groups
that refuses any charger with a rule; the same deny group in `core_slice_melee_deny.json` is read only by the shadow
deny view. One rules core means the core decides Reanimation at every seat that automates rules, and the table only
throws the dice the core asks for, asks the owner what the core offers, and shows the result.

## What Changes

- The rules core gets an activation input that resolves the activation start alone: it asks for the Reanimation dice,
  spends them (heal first, then bring back casualties, each on a spot the core checks) and says what came back.
- The input resolves **Reanimation only**; Surprise Attack is not part of it. The outcome kept for Surprise Attack: it
  fires once per game at the unit's first activation, before its attack, and never twice. Today the seats get there
  differently. At an AI activation the table's activation body fires the burst before the core call, and the AI
  transcript's paid-start input keeps the core from firing it again. At a human seat the session transcript is only
  `[begin]`, so the core fires the burst inside the human volley or End (the activation-trigger slot of `resolve_with`)
  and lands the once-per-game latch; the table's solo burst runs only after the attack and finds the latch spent, and a
  hotseat or online room without an AI seat has no table burst at all. Today's paid-start input also skips Surprise
  Attack, so the human start at Activate (task 2.4) waits until `paid` carries its own `surprise` flag, which the
  pre-attack-beats work plans when it moves the burst into the core call and deletes the table burst. This change keeps
  that outcome for the units whose activation the rules core resolves; a unit a door leaves to the table for another
  rule gets no burst at a hotseat or online table without an AI seat, today and after this change, until that work.
- The start runs **once per unit per round, at the unit's first activation start, even when nothing was missing then**
  (the book's "when activated"); the start is stamped whatever it finds, while the table stamps only a unit that rolled
  or was Shaken. A cancelled activation is not "when activated": a Cancel after a start that rolled and placed nothing
  clears the stamp, so the unit's next activation in the round runs the start. AI seats already follow this reading, so
  no rules epoch moves: the AI activation calls the start once, before its move, and no later AI door calls it. Every
  human seat sees a difference, because its start moves from the first committed door (after the move) to Activate
  (below). Today Activate does not run the start, so a human unit at full strength that loses a model to Dangerous
  terrain on its move and then fires rolls Reanimation at Fire, its first start; after the change its start at Activate
  found nothing to restore, and Fire rolls nothing.
- The owner's click allocation (rings at the return spots, right-click = the rest automatic) is asked through the core
  as a choice, only when it can matter (two or more candidates and fewer successes than they can take).
- At a human seat the start runs when the owner presses **Activate** (the recommended answer to the open question
  below), together with what `begin_activation` runs before it today: the activation-wounds snapshot, then Spawn, then
  the start, so the order does not flip. They run only when the core accepts the Activate; a refused Activate (another
  unit's activation is open) runs none of them. A Spawn that placed a unit, or a start that rolled a die or placed a
  model, closes Cancel, and the core then takes the unit's volley, so a human Reanimation shooter no longer gets a free
  roll.
- The melee deny slice stops refusing a Reanimation charger. The charge transcript that tells the core the start was
  paid is the pre-attack-beats work's line, which this change depends on and does not edit.
- The table's Reanimation resolver, its SoloController helpers and the deny group `activation_start_twice` are
  deleted. What stays at the table is glue: landing a restored model, its network position, the prompt and its rings.

### Seat matrix (after the change)

Who throws the dice is unchanged from today; what changes is that the core asks for them and decides the outcome.

| Seat | Who rolls the Reanimation dice | Who is asked how to spend the successes |
| --- | --- | --- |
| Solo, AI unit (also an AI seat in an online room) | the machine that resolves the AI, on its tray | nobody: the core's automatic pick |
| Solo, human unit | the player, on their own tray, at Activate | the player, by clicking, when the choice matters |
| Hotseat (Automatic, two humans at one machine) | the player whose unit activates, on the shared tray | that unit's player, by clicking, when the choice matters (both seats) |
| Online host or guest, human unit (Automatic, with or without an AI seat) | the owner's machine (the peer that activates the unit), on its own tray; restored positions are sent to the other machine | nobody: the core's automatic pick, as today (no owner prompt) |
| Both-AI (arena, soak) | the tray of the one machine | nobody: the core's automatic pick |
| Batch (headless runs) | the tray's own seeded dice, no physics | nobody: the core's automatic pick |
| Free table (Manual: no AI seat, no hotseat or online turn order) | nobody automatically: the players roll by hand, as today | nobody |

Out of scope: Spawn (it stays at the table, first, before the start; at a human seat it moves to Activate with the
start); Surprise Attack (its own change); the D3 activation placement;
the restored-model spot rule itself (rules epoch 114); an owner prompt in online rooms.

### Open questions

- At a human seat, does the Activate press run the start (recommended, written into the spec below), or does the start
  run at Fire with the session board captured again? With the second answer, models restored at Fire do not move in that
  activation, and the requirement "A human unit reanimates when it is activated" changes before this change is archived.
- A table without the rules core: after the deletion it restores nothing. Recommended: one battle-log line saying that
  Reanimation is not resolved because the rules core is off.

## Capabilities

### New Capabilities
- `rules/activation-start`: which rules fire when a unit's activation starts, who resolves them at each seat, who rolls
  and who is asked.

### Modified Capabilities

## Impact

The rules core (a start-only activation input, a Reanimation choice and its spots, the Godot and Python bindings), the
door (`scripts/solo/core_activation.gd`, `core_slice.gd`, both deny files), `begin_activation` and the human doors in
`main.gd`, `solo_controller.gd`, the table census and the deletion-blocker rows, and the Reanimation tests (retargeted
to the core). Recorded games keep their epoch; a witness cell that finds a rule-unequal outcome is fixed behind a
`PENDING_EPOCH_*` placeholder that the rules lane turns live in its next batch epoch (task 1.4).
