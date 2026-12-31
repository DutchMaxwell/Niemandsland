# Tasks

Each task is one pull request to main (about 120 production lines), names this change and its task
number and does not tick this list; the last task ticks all and archives the change. Every task is
gated by `PENDING_EPOCH_PARRY_PICK` (245), has a red case on main first, and writes the battle-log line
for each applied rule. Live play stays on epoch 199 until the release switch. The change folder itself
merges first as the docs-only step.

## 1. Core

- [ ] 1.1 Group hits by strike row and six flag, event ids and count validation in the core. Depends
  on: none. Parallel: no (blocks 1.2 and 1.3). Add
  `core/nml-core/src/pending/parry_pick.rs` with `PENDING_EPOCH_PARRY_PICK = 245` and
  `core/nml-core/src/parry_choice.rs` with the group identity (a strike row's striker and printed
  profile equal in every field except the name, split by the unmuted-six flag only when a six does
  more there, including a granted Rending effect), the silent/pick decision (partial cancellation and the event has more than one group before the
  cancellation), the event ordinal used in the question id, count validation rules and the
  recommendation kept as the exact ranked candidate indices (melee stable expected-loss order). Call
  it from the strike and Bloodthirsty follow-up cancellation paths in `dice.rs`/`sim.rs`, keeping
  only calls there; Impact is not a pick site at epoch 245 (from epoch 75 Impact hits are never
  parried, so no Impact Parry dice are rolled; records stamped 74 or below keep their Parry draw and
  heavy-first cancellation unchanged). The follow-up has one row and saves all hits together and asks
  no question unless a real difference between its hits is found, named in the proof. If 1.1 exceeds
  120 production lines, split it into two requests: the module, pending file and own cases first,
  then the calls in `dice.rs`/`sim.rs`. Proof: red on main because two differing rows with one
  successful Parry die ask no question; green for Rending six versus a lower face, AP, Deadly,
  Regeneration bypass, Bane, Shred, Scourge, Sergeant, Bloodthirsty and Takedown; the Thrust example
  with a different save, the Sergeant example, the Growth example comparing the cancelled indices,
  and equal profiles of two strikers; one group, identical hits, all-cancelled, zero-success and
  Regiments flank cases stay silent; an Impact strike at epoch 245 rolls no Parry dice and asks no
  question; the validator rejects a wrong number of group counts, an overdraw and a wrong total by
  rule and the core sends no list of every legal answer; the same pair's two strike events (Counter
  and strike-back) and two follow-up events get distinct `#1` and `#2` ids; replays below 245 keep
  the same dice and battle-log lines, including the pre-75 Impact draw.

- [ ] 1.2 Carry the pick through the bindings. Depends on: 1.1. Parallel: no.
  Extend `parry_choice.rs`, the activation call and `dice.rs` so `Question` carries a `mark`: a short
  checksum of the Parry roll faces and the ordered groups with their counts and full row keys
  (striker and printed profile, as `RowKey` holds them), so look-alike rows that differ in Shred have
  different marks. `Event::validate` takes the faces, splits an answer at `@`, refuses another mark
  with "this answer belongs to another Parry roll", keeps count-only answers for tests and
  hand-written tapes, and keeps empty and `auto`. Nothing is stored on the board or in activation
  state. Both adapters return `mark` beside `faces`; the Python step gains the `human_seats` mask
  (default 0). Proof: red on main because the choice has no mark; the same question id with other
  Parry-roll faces, reordered equal-length groups, or a look-alike row differing in Shred refuses the
  old marked answer before any save; the right answer applies once with no extra die, also when a
  later wound or other question follows and on the third replay of the same tape; an answer to a
  question that never opened is refused at its entry index and the tape without it runs through on
  the same board; the Python public call asks with `human_seats` set and not without it, and its
  dictionary matches Godot's field by field; below epoch 245 no mark appears and dice and log stay
  byte-identical.

## 2. Table

- [ ] 2.1 The Parry card, owner request and log. Depends on: 1.2. Parallel: no.
  Wire `parry_pick` in `scripts/solo/core_activation.gd` (default-on kind, purpose, door probes for
  human seats), carry it through `scripts/owner_requests.gd` for remote and off-turn owners, and add
  `scripts/solo/parry_pick.gd` using one existing `PromptCard` hit by hit. Show "Parry blocks N hits
  of <attacker>. Choose hit i of N", one button per hit group with source name, remaining count and
  effects, and "Block the suggested ones" for the remainder; closing keeps the recommendation. Return
  the final count string (the core sends no answer list), reuse the same id and answer on reconnect
  and resolve once, and log one line naming Parry, the defender, the groups and the chosen counts (no
  pick line when the core did not ask). Remove the "Parry." line from `docs/KNOWN_ISSUES.md` and add
  the player-facing release sentence. The card reuses one existing `PromptCard` in place and asks
  hit by hit. Proof: red on main for a non-acting guest whose
  answer differs from the recommendation; reconnect during the pick resolves once; a still shows the
  heading, two group buttons and the suggested remainder before saves; the log line and silence cases
  pass; choice coverage has rows for the ordinal id shape and count string token.

## Done when

- All tasks are merged, `openspec archive parry-hit-choice -y` folds the delta into the living spec,
  the known issue line is gone, and old recordings below 245 replay byte-identically.
