# Tasks

Each task is one pull request to main (about 120 production lines), names this change and its task
number and does not tick this list; the last task ticks all and archives the change. Every task is
gated by `PENDING_EPOCH_PARRY_PICK` (245), has a red case on main first, and writes the battle-log line
for each applied rule. Live play stays on epoch 199 until the release switch. The change folder itself
merges first as the docs-only step.

## 1. Core

- [ ] 1.1 Group hits, event ids and count validation in the core. Depends on: none. Parallel: no
  (blocks 1.2 and 1.3). Add `core/nml-core/src/pending/parry_pick.rs` with
  `PENDING_EPOCH_PARRY_PICK = 245` and `core/nml-core/src/parry_choice.rs` with the hit-group
  definition, the silent/pick decision, the event ordinal used in the question id, count validation
  rules and the recommendation. Call it from the strike, Bloodthirsty follow-up and Impact
  cancellation paths in `dice.rs`/`sim.rs`, keeping only calls there; preserve original hit order
  inside a group and keep the existing expected-loss order as the recommendation. If 1.1 exceeds 120
  production lines, split it into two requests: the module, pending file and own cases first, then
  the calls in `dice.rs`/`sim.rs`. Proof: red on main because two differing hits with one successful
  Parry die ask no question; green for Rending six versus a lower face, AP, Deadly, Regeneration
  bypass, Bane, Shred, Scourge, Sergeant, Bloodthirsty and Takedown groups; all-identical,
  all-cancelled, zero-success and Regiments flank cases stay silent; the validator rejects a wrong
  number of group counts, an overdraw and a wrong total by rule and the core sends no list of every
  legal answer; the same pair's two strike events (Counter and strike-back) and two follow-up events
  get distinct `#1` and `#2` ids; replays below 245 keep the same dice and battle-log lines.

- [ ] 1.2 Carry the pick through state, resume and the bindings. Depends on: 1.1. Parallel: no.
  Extend `sim.rs`, state I/O and the activation call so the core returns the hit groups, remaining
  counts, blocked-hit total and recommendation; accept a count string with one count per group, reject
  an invalid string, wrong number of group counts, overdraw or wrong total before saves, revalidate a
  stored answer on resume, and store the pending pick with serde defaults only from epoch 245. Expose
  the same contract through the Godot activation call and the Python step call. Proof: red on main
  for a resumed split with a different Parry roll; a valid answer draws no extra die; an invalid or
  overdraw answer fails before saves; the recommendation matches the old automatic order; old saves
  and epochs read unchanged; Python and Godot return the same groups, counts, blocked total and
  recommendation.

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
  the player-facing release sentence. The measured adapter cost is 56 lines for one in-place
  `PromptCard` function (44 if reopened per hit); the card family has one line left, so this pull
  request waits for the maintainer's approval. Proof: red on main for a non-acting guest whose
  answer differs from the recommendation; reconnect during the pick resolves once; a still shows the
  heading, two group buttons and the suggested remainder before saves; the log line and silence cases
  pass; choice coverage has rows for the ordinal id shape and count string token.

## Done when

- All tasks are merged, `openspec archive parry-hit-choice -y` folds the delta into the living spec,
  the known issue line is gone, and old recordings below 245 replay byte-identically.
