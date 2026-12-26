# Proposal

## Why

Age of Fantasy: Regiments (`aofr`) is offered at the table, but it plays as Age of Fantasy with a tray. A Regiments unit
is a table tray (`regiment_mode`) whose facing exists only as the tray's `rotation.y`; the rules core has no facing, no
blocks and no rows, and measures square bases as circles. Exactly one Regiments outcome rule lives in the core (back-row
casualties, epoch 131). Everything the AoF: Regiments Advanced Rules v3.6.1 adds on top of AoF - facing and arcs, block
movement with one pivot, front-arc shooting, charge alignment, two striking rows, no strike back from the flank,
full rows in the melee result, flank morale, Regiments wordings of Impact, Brace, Parry and Ambush - is not played. Since
#5270 the AI's block lands on its tray, but the AI still moves loose models and the peer copy and pose are missing.

The 3.6.1 army books for Regiments are not on disk yet (the map `rules_mechanics_aofr.json` still reads 3.5.1), and no
AI lists for `aofr` exist on the content server.

This change makes `aofr` a rules-automated game: the rules core owns a regiment's facing, block geometry, movement law,
charge alignment and melee/morale modifiers, and the table only shows and lands what the core answers (ADR 0001, new
ADR 0006).

## What Changes

- **Facing is core state.** The plain state gains a facing, a frontage and a starting size per unit; a regiment block
  exists in the core when the unit is `aofr` and has a facing. Arcs are drawn from the block's corners (ADR 0006).
- **Block geometry and movement law.** One oriented rectangle per block as its move and pivot frame; distances are
  measured from its real bases; loose units keep their discs. Hold pivots in place, Advance/Rush/Charge move straight with one
  pivot, sideways/back at half the move; pivots cost no distance and ignore terrain while turning; the end pose must be a
  legal standing place.
- **Human moves through the core.** In rules-automated play an illegal drag or pivot is refused with the core's
  reason; the sandbox stays free.
- **Formation.** The book formation in rules play (rows of 5 for 5 and 10 models, of 3 for 3 and 6); the B-key cycle
  stays in the sandbox.
- **Deployment and Ambush.** A block is checked as one unit inside its zone; a hand-placed break is warned
  and allowed like every deployment rule break, and the opponent places only legal blocks. Regiments Ambush arrives within 1" of a
  table edge (today it plays AoF's "anywhere over 9"").
- **Charge, melee and morale.** The charged facing is decided at declaration; chargers align flush; only the first two
  rows, the striking rows, strike; a unit charged in the flank or rear cannot strike back; the melee result adds the enemy's full rows; flank
  and rear morale tests take -1 / -2; Impact counts the charger's striking rows; Brace counts the striking rows against a
  front charge only; Parry works against a front charge only; consolidation may pivot instead of moving; a Shaken
  regiment may turn while it recovers; a separating charger moves straight back.
- **Shooting.** Only models whose own front arc holds the target shoot.
- **Edition data.** The 3.6.1 army books for `aofr` are read behind a pending epoch (a read-only pull; the upload of the
  Regiments AI lists is a separate maintainer go); Regiments-only wordings
  get their own readers; spells follow.
- **The opponent.** Legal only: block moves, reachable charges, a Hold pivot to its shoot target; the value brain is
  off for `aofr`.
- **Table, multiplayer, save.** Both tables agree on a regiment's facing (digest rows, tray batches, the existing
  version kick; saves at activation boundaries). The owner answers two Regiments choices as owner requests: the
  consolidation pivot-or-3" and the Shaken pivot; the casualty pick, Counter weapons, effect order and spell
  interference stay core-decided (ADR 0001). The front shows as today's arrow in every mode, the four arcs from the
  corners on selection, and the pivot as a ring with a degree readout and a red hard stop.
- **Setup.** A Regiments table asks for at least 15 terrain pieces (today 10).
- Every rules change ships behind its own `PENDING_EPOCH_AOFR_<NAME>` with a double lock (the epoch AND a regiment block
  present), so every recorded game and every non-Regiments game replays byte-identically (ADR 0002).

### Release frame

- Regiments ships as release 0.3.18, after 0.3.17. Its epochs take the reserved block 200-239 and stay off until then,
  with identity proof for GF, AoF, Firefight and AoF: Skirmish in every rules pull request.
- The rules freeze and the opponent's training restart come after the Regiments release, on a verified rules snapshot.
- Scope: the Basic Rules + the 3.6.1 books, legal for two humans and against a legal opponent. The optional force
  organisation and the combined-unit validation stay with Army Forge.

## Non-goals

- AI strength (flank-seeking charges, facing the threat, a strength gate): a later change.
- Move and charge previews, a drag handle for the pivot, battle-log grouping: a later change.
- A defender's pick of which back-row model falls, per-weapon Counter, ordering simultaneous effects, weapon groups with
  two targets: later, each with its own decision.
- Exact rectangles for every square base in every system, elevation for blocks, mid-choice save resume, atomic
  regiment snapshots over the network: later.
- Advanced optional content (packs, extra missions, big-unit facings, massive formations): a report first.
- Shared AoF 3.6.1 rules are not rebuilt for Regiments: they are pinned (tasks 0.4-0.6) and fixed only where a pin fails.

## Capabilities

### New Capabilities

- `rules/regiments`: what a Regiments block is in the rules core, how it faces, moves, deploys, charges, fights, tests
  morale and shoots; which choices the owner gets; what the battle log names; how records replay.

### Modified Capabilities

- `table-setup/layout`: a Regiments table asks for at least 15 terrain pieces.
- `rules/deploy-legality`: a Regiments block is checked as one unit, every base fully inside its zone. A hand-placed break
  stays warn-and-allow, so the living requirement "Hand-placed deployment checks remain warn-and-allow" is unchanged.

## Impact

- Rules core: new `core/nml-core/src/regiment.rs` and `regiment_move.rs`; gated reads in `sim.rs` (melee strikers,
  strike-back, melee result, consolidation, separation), `sight.rs` (front-arc shooters), `mv/step.rs` (block mover),
  `deployment.rs` (block placement, Ambush edge band), `dice.rs` (Impact, morale), `unit.rs` (Brace), `menu.rs` (offered
  charges and shots), `rules.rs` (`BOOK_AOFR` Ambush edge band), `state.rs` / `io.rs` (plain-state fields, `#[serde(default)]`).
- Bindings: `core/nml-core-godot` (act/move/deploy calls carry facing and frontage), `core/nml-core-py`.
- Table: capture and landing of the tray pose (`battle_sim.gd`, `core_activation.gd`, `solo_controller.gd`), human pivot
  through the core (`object_manager.gd`, `main.gd`), facing in the digest rows, owner prompts, the front marker
  (`regiment_tray.gd`, `regiment_facing_visualizer.gd`), terrain minimum (`map_layout.gd`).
- Data and tools: `rules_mechanics_aofr.json`, `spells_mechanics_aofr.json` and their generators, the army-book index,
  the aofr AI lists on the content server (outward step, its own maintainer go).
- Records: new plain fields are omitted when absent; records from before this change and every gf/gff/aof/aofs record replay
  byte-identically. Merge risk of the whole change: two-way per task, except the state shape (F1, reviewed against
  ADR 0006) and the epoch release (R1), which are one-way doors.
