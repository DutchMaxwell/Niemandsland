# Tasks

Groups 0-8 are the Regiments release (0.3.18). AI strength, previews and further owner requests are later changes.

Each task is one pull request to main (about 120 production lines, hard cap about 300 with tests), names this change and
its task number and does not tick this list; the last task ticks all and archives the change. Every rules task: its own
`PENDING_EPOCH_AOFR_<NAME>` from the reserved block 200-239 (numbers below; `core/nml-core/src/acts.rs`) gated with `rule_on` AND `regiment::block(state, u).is_some()`; a test red on main first (old
leg / planted fault), then green; one battle-log line per applied rule; identity proof for gf, gff, aof and aofs (task 8.1
grows per task); `check --tests` on all three crates. Every look change: before/after stills (EYE). Epoch: none unless
stated.

## 0. Prep (items marked "outside the repository" open no pull request)

- [ ] 0.1 Rule table 3.5.1 -> 3.6.1 (outside the repository). Done.
- [ ] 0.2 Pull the aofr 3.6.1 army books, read-only (outside the repository; book content is never committed). Approved.
- [ ] 0.3 Diff the books 3.6.0 -> 3.6.1 and against their AoF twins (outside the repository); fixes the size of 5.2. After 0.2.
- [ ] 0.4 Pin the shared setup, movement and terrain rules (RG-30a-c). Tests only. Proof: each pin red once by
  flipping its expected value. Merged (`core/nml-core/src/tests/regiment/shared36_setup.rs`).
- [ ] 0.5 Pin the shared melee and morale rules. Tests only. Parallel.
- [ ] 0.6 Pin the shared shooting and casting rules. Tests only. Parallel.
- [ ] 0.7 Freeze the identity controls at the 0.3.16 tag (outside the repository).
- [ ] 0.8 Mockups of the front marker and pivot readout (outside the repository). Done; the look is picked (RG-12, RG-35).
- [ ] 0.9 This change, the glossary terms and ADR 0006. Docs only.

## 1. Foundation

- [ ] 1.1 `regiment.rs`: `Block`, `Arc`, `block()`, `arc_of()` (RG-01, RG-02); plain-state facing, frontage, start
  size and the front-edge anchor with `#[serde(default)]`. Nothing reads it yet. Proof: 12 boundary points on 5x2 and 1x1 blocks incl. the end-file
  case (red with a centre apex); goldens byte-identical. One-way in spirit (state shape). Depends on 0.9. Root.
- [ ] 1.2 Slots, rows, front rows, hero fit (RG-01c, RG-04, RG-05); the table's layout follows the short-rank rule.
  Proof: full ranks equal the table layout, 7 and 8 models fill files 2-3 and 2-4 (red with today's centring), for 1, 3, 5, 6,
  10, 20; the book's 10 -> 2 rows / 8 -> 1. After 1.1; parallel to 1.6 and 2.1.
- [ ] 1.3 Both bindings carry facing and frontage. After 1.1; parallel to 1.4.
- [ ] 1.4 The table sends the tray yaw, frontage and start size; deploy queries send the tray yaw. Proof: a pivoted
  regiment's plain state carries its yaw; non-aofr plain states byte-identical. After 1.1, 1.3.
- [ ] 1.5 Records carry the regiment fields; records from before this change and all other systems' records replay identically. After 1.4.
- [ ] 1.6 The move and pivot frame per block; base-to-base gap, overlap, inside-zone over real bases (RG-01b, RG-10). Proof: flush gap 0; red with a disc substitute. After 1.1.
- [ ] 1.7 Book frontage in automated play; B-cycle only in the sandbox (RG-03). After 1.2.
- [ ] 1.8 A fitting hero stands in the front row (RG-29). Epoch `PENDING_EPOCH_AOFR_HERO_FRONT_ROW` (200). After 1.2.

## 2. Movement and placement

- [ ] 2.1 `regiment_move.rs decompose` per L1 (RG-06..RG-09, RG-11). Pure. Proof: the 12-case mode table; a planted
  second pivot red. After 1.1.
- [ ] 2.2 The core checks a regiment move as a block (trails, terrain, 1", end pose; human door `check_move`).
  Epoch `PENDING_EPOCH_AOFR_BLOCK_MOVE` (201). After 2.1, 1.2, 1.6, 1.3. Critical path.
- [ ] 2.3 The core moves a regiment as a block (`plain_move` block mover). Same epoch. After 2.2. Critical path.
- [ ] 2.4 A core move lands on the tray with the core pose; the tray's move and rotation reach the peer. (Centroid
  half shipped in 0.3.16, #5270.) After 2.3.
- [ ] 2.5 A human moves, pivots and charges a regiment through the core (two PRs: drag, pivot) (RG-12). Proof: e2e ahead ok / sideways 4" on Rush refused / pivot 120 stops at 90;
  stills. After 2.2, 2.4, 1.4.
- [ ] 2.6 A block is checked whole at deployment (hand placement warns and allows), the opponent places legal
  blocks facing across (RG-13). Epoch `PENDING_EPOCH_AOFR_BLOCK_DEPLOY` (203). After
  1.6, 1.4.
- [ ] 2.7 Regiments Ambush within 1" of an edge (RG-14). Epoch `PENDING_EPOCH_AOFR_AMBUSH_EDGE` (204). After 2.6.
- [ ] 2.8 A Regiments table asks for at least 15 terrain pieces (`table-setup/layout`). Parallel.

## 3. Charge, melee, morale

- [ ] 3.1 Charged facing, charge pose, target realign (RG-15, RG-16). Pure. Proof: 8 geometries; centre apex red.
  After 1.2, 1.6, 2.1.
- [ ] 3.2 A charging regiment aligns with the facing it charges; only reachable charges offered. Epoch
  `PENDING_EPOCH_AOFR_CHARGE_ALIGN` (205). After 3.1, 2.3. Critical path.
- [ ] 3.3 Only the striking rows strike, a Hero beside the block once, with the weapons that stand there; a Hero's fit is
  decided once (RG-05, RG-17, RG-17b, RG-29, RG-29c).
  Epoch `PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE` (206). After 1.2, 3.2. Ships together with 3.19.
- [ ] 3.4 No strike back from the flank or rear (RG-18). Epoch `PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK` (207). After 3.3, 3.6.
  The charged side reaches it whatever 209 says.
- [ ] 3.5 The melee result counts the enemy's full rows (RG-19). Epoch `PENDING_EPOCH_AOFR_FULL_ROWS` (208). After 1.2.
- [ ] 3.6 Flank morale -1, rear -2; the first reader of the charged side (RG-15b, RG-15c, RG-20). Epoch
  `PENDING_EPOCH_AOFR_FLANK_MORALE` (209). After 3.2, 3.5; a placed charge counts as a front charge until 3.16.
- [ ] 3.7 Impact rolls for the striking rows (RG-21). Epoch `PENDING_EPOCH_AOFR_IMPACT_ROWS` (210). After 1.2, 3.2, 3.3.
- [ ] 3.8 Brace: striking rows, front charge only (RG-22). Epoch `PENDING_EPOCH_AOFR_BRACE_FRONT` (211). After 3.6, 3.7, 3.10.
- [ ] 3.9 Parry: front charge only (RG-23). Epoch `PENDING_EPOCH_AOFR_PARRY_FRONT` (212). After 3.6, 3.10.
- [ ] 3.10 The aofr Counter, Brace and Parry rows carry the 3.6.1 encoding (data). After 5.1.
- [ ] 3.11 Consolidation pivot or 3" (RG-24, RG-24b). Epoch `PENDING_EPOCH_AOFR_POST_MELEE_PIVOT` (213). After 2.2, 3.2.
- [ ] 3.12 A Shaken regiment may turn up to 90 degrees (RG-25). Epoch `PENDING_EPOCH_AOFR_SHAKEN_PIVOT` (214). After 2.1.
- [ ] 3.13 A separating charger moves straight back (RG-26). Epoch `PENDING_EPOCH_AOFR_RIGID_SEPARATION` (215). After 2.2.
- [ ] 3.14 One PR per failing pin of 0.4-0.6, each with its own epoch from the spare numbers 218-239. (The consolidation Dangerous test found by
  0.4 is fixed in 0.3.16 under epoch 178 and is not part of this change.)
- [ ] 3.15 A block's charge asks the ground and the table edge for every way, slide and place it tries, and every way onto a
  facing before the target turns (RG-15, RG-15d, RG-16, RG-16b, RG-16e); no turn swings a corner over the table edge
  (RG-09). Epochs 205 and 201, not yet released. After 3.2. Parallel to 3.3.
- [ ] 3.16 A charge a player places passes the same check and has the same charged side (RG-15b, RG-16c).
  Epoch 205. After 3.15.
- [ ] 3.17 The inches a unit rolls before its move count for a block's move too, a placed charge included (RG-07). Epoch 201,
  not yet released. After 3.16.
- [ ] 3.18 Both blocks' end poses reach both tables; the log says when an Immobile target could not turn (RG-16d). Epoch 205.
  After 3.16.
- [ ] 3.19 A block's models stand in the order command group, other weapons, the rest, at the table's import and in a unit
  built from a list (RG-17c). Game system `aofr` only; who carries what stays. Ships together with 3.3.
- [ ] 3.20 A charge on a unit that is no block (a joined Hero whose unit has fallen) ends as close as the block can come
  when no way leads into contact, on the block's own facing or turned at the target (RG-15c, RG-15d); a player's flush drop
  beside the searched place counts there too (RG-16c). Epoch 205. After 3.15.

## 4. Shooting

- [ ] 4.1 Only models with the target in their front arc shoot (RG-27). Epoch
  `PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING` (202). After 1.1, 1.4.

## 5. Edition data and lists

- [ ] 5.1 aofr army-book rules read 3.6.1 behind `PENDING_EPOCH_AOFR_EDITION_361` (216) (sibling pattern). After 0.3.
- [ ] 5.2 Regiments-only wordings answer behind their own epochs (one PR per new reader; count from 0.3). After 5.1.
- [ ] 5.3 Regiments spells read the 3.6.1 books behind `PENDING_EPOCH_AOFR_SPELLS` (217). After 0.3.
- [ ] 5.4 Every 3.6.1 Regiments book rule has a disposition (census).
  After 5.1-5.3.
- [ ] 5.5 The army-book index lists the Regiments 3.6.1 books. After 0.2.
- [ ] 5.6 Build the Regiments AI lists on 3.6.1 costs (outside the repository). After 0.2.
- [ ] 5.7 Stage and upload the Regiments AI lists (its own maintainer go). After 5.6, 8.7.
- [ ] 5.8 The setup screen offers Regiments opponents. After 5.7.

## 6. Opponent (AI layer)

- [ ] 6.1 The opponent turns a goal into a legal block move and faces its target (two PRs) (RG-33). Proof: every `approach` result passes 2.2; 0 refused doors in 50 games. After
  2.3, 3.2, 4.1.
- [ ] 6.2 Regiments games search without the value brain. After 6.1.
- [ ] 6.3 Self-play and soak accept Regiments lists. After 5.6, 2.3.

## 7. Table, multiplayer, save, UI

- [ ] 7.1 Both tables agree on a regiment's facing (digest rows; heal by re-sending the tray) (RG-34). After 2.4.
- [ ] 7.2 The owner answers the consolidation and Shaken pivots online. After 3.11, 3.12.
- [ ] 7.3 A pivoted regiment survives save, load and rejoin; a save from before this change loads without migration. After 2.4, 1.8.
- [ ] 7.4 The table's arcs are drawn from the block's corners as the core answers them (today `classify_arc` uses a
  centre apex); the flank names keep the unit's own left and right (the pins in `test/regiment_facing_test.gd` stay).
  After 1.1.
- [ ] 7.5 A regiment shows its front arrow at all times and its four arcs on selection (RG-35). EYE.
  After 0.8, 7.4.
- [ ] 7.6 Control hints and the rules cite say 3.6.1 for Regiments. After 5.1.

## 8. Gates and release

- [ ] 8.1 Non-Regiments games are identical under every Regiments epoch (RG-32); grows with every rules task.
  After 1.1.
- [ ] 8.2 Gate G1 identity before and after the bump (maintainer).
- [ ] 8.3 e2e: a seeded Regiments game runs to the last round against the opponent. After 6.1, 2.4, 3.5.
- [ ] 8.4 Gate G-legal: 200 aofr games, fresh seeds, both sides: 0 illegal, 0 refused doors, 0 panics (maintainer).
  Release-blocking.
- [ ] 8.5 Acceptance run: solo and two real instances, one game each in the other four systems (maintainer).
- [ ] 8.6 Every requirement id RG-nn of this change has a rulebook test. After 0.9.
- [ ] 8.7 Every Regiments AI list imports and plays. After 5.6, 6.1.
- [ ] 8.8 Release the Regiments rules epochs (one-way). After all rules tasks and 8.4.
- [ ] 8.9 Docs describe Regiments as an automated 3.6.1 game, limits stated honestly.
- [ ] 8.10 Archive `aofr-361` (ticks this list; `validate --all --strict`).
