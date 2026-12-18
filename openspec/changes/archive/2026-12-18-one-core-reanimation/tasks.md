# Tasks

Each task is one pull request to `main`. Proof per task: a test red on `main` first, and the parity classes of
`docs/one_core/PARITY_RULING.md` (D-PAR1) stay green. Rust tasks build and test all three crates (`nml-core`,
`nml-core-godot`, `nml-core-py`) with clippy.

## 1. The core resolves the start

- [x] 1.1 feat(core): the activation start alone. An input `{"t":"start"}`, allowed only right after `begin`.
  `order_check` (`core/nml-core/src/activation.rs`) refuses faces and a choice before an intent today; 1.1 relaxes that
  check for a start transcript only, so in 1.1 the start can only be followed by faces (the choice arrives with 2.2);
  anything else is refused with a sentence. `step_activation` with it runs the core's Reanimation on the fed tray and
  stops: one roll request of kind `reanimation` (count = pool, target), or done with the revived and healed lists (each
  revived model with its spot). A start that heals or revives changes state, and these lists carry every change: the
  door lands the healed wounds and revived models from the lists, not from a delta row. The core has no Shaken line
  today (`tray_reanimation` returns silently on a Shaken unit), so 1.1 ADDS the table's line on the start branch, in its
  words: `Reanimation: <unit> does not reanimate — Shaken (activation stays idle)`. The start branch keeps the table's
  order (`_solo_try_reanimation`): first the joined-model and aura-bearer checks, each returning with its line only when
  something is missing (silent at full strength); then the Shaken line; then the full-strength return (no roll, no line)
  and the pool. `tray_reanimation` (`sim.rs`) today tests Shaken first and returns at full strength before its joined
  and aura checks, so on the start branch the Shaken test moves below the two checks and the full-strength return moves
  below the Shaken line. Shaken wins over full strength, as at the table: a Shaken unit that passes both checks gets
  that one line and no roll whether or not anything is missing; a Shaken unit with a standing joined hero without the
  rule gets no Shaken line (the joined line when something is missing, else nothing). The line is log-only, so no epoch;
  no golden carries Reanimation, so the goldens stay byte-identical. Surprise Attack is not part of it. Parsers in the
  Godot and Python bindings. About 110 production lines. Depends on nothing; parallel with 1.3. Proof: Rust tests (a
  wounded unit asks one pool roll at 5+ and the faces give the revive and heal lists, red without the branch; a
  misplaced start and a start followed by anything but faces are refused; not Shaken at full strength = done, no roll,
  no line; Shaken = the Shaken line, no roll, also at full strength, red on `main`; the same faces through an ordinary
  activation give the same state); as D-PAR1 "Epochs" asks of a door-only input: the full cargo test, the goldens
  byte-identical and the Python replay-gate tests (`core/nml-core-py/tests/python`) green. Epoch: none.
- [x] 1.2 test(core): a parity witness, table start against core start, 16 seeds per case: plain unit, aura bearer alive
  and fallen, a joined hero without the rule, Tough(3) casualties, Shaken, Shaken with a joined hero without the rule
  (the table gives no Shaken line), a wall or a level step beside the anchors, a crowded board where a success expires,
  an Age of Fantasy unit, an Age of Fantasy: Regiments block, full strength. Same faces to both sides; D-PAR1 items 1,
  2, 4 and 5 per cell; a named expected-gap list. Plus one both-AI game counting table rolls per Reanimation activation.
  Depends on 1.1 and the epoch 114 bump. Proof: 0 rule-unequal or log-missing cells outside the gap list; red by a
  planted fault (the core's successes shifted by one).
- [x] 1.3 (done: #4282) tools(census): a census group `activation_start` for the table Reanimation roots in `main.gd` and
  `solo_controller.gd`, owners per call site; the kept glue (landing a restored model, its network position, the prompt,
  its strip and rings) listed with its reason. Skipped if a census pull request already adds the group. Depends on
  nothing. Proof: `python3 tools/table_census.py --check` green with the new text, the old text fails `--check`.
- [x] 1.4 (done: #4573) fix(core): one fix per witness class that 1.2 finds rule-unequal or log-missing, at most about 60 production
  lines each. An outcome change rides a new `PENDING_EPOCH_*` placeholder constant (D-PAR1 "Epochs",
  `docs/adr/0002-rules-epochs.md`) at the value the rules lane names for its next batch; the implementer picks no epoch
  number, bumps nothing and freezes nothing. The rules lane owns the placeholders and turns them live together as one
  batch epoch; until that batch is frozen, the door refuses that class. Only if 1.2 finds such a cell. Depends on 1.2. Proof: the witness cell flips; a Rust test red on
  `main`.

## 2. The doors ask the core

- [x] 2.1 feat(solo): the start door on. `CoreActivation.run_start(main, unit)` captures the board, sends `[begin,
  start]`, throws the requested dice on the real tray, lands healed wounds and revived models from the done step's lists
  (restored positions sent in online rooms) and stamps the round before the drive. `begin_activation`: Spawn first, then
  `run_start` for every unit whose owner is never asked (AI units at every seat, both-AI, batch, online rooms); human
  solo and hotseat units keep the table path until 2.3. About 100 production lines. Depends on 1.1, 1.2 and the epoch
  114 bump. Proof: a door test (AI unit, four casualties: one pool roll per activation, table alive equals core alive,
  revived spots legal, the core's line in the log; red on `main`), the paid-start AI door test and the online restored
  position test retargeted green, a 4-game both-AI soak with 0 second start rolls and 0 script errors. Epoch: none.
- [x] 2.2 feat(core): the choice `reanimation:<unit>` and the revive spots. Asked only when it matters (two or more
  candidates, fewer successes than capacity); options heal one wound of a living model or bring back one casualty; the
  answer is an ordered list, one success each, the rest automatic; an answered revive with no legal spot joins the rest
  with a line; a binding call returns the core's spot per casualty without a die. About 110 production lines. Depends
  on 1.1; parallel with 2.1. Proof: Rust tests (asked gives options; an empty answer equals no ask equals the automatic
  pick; the list is applied in order; an option not offered is refused with a sentence; the spots equal the automatic
  landing spots); as D-PAR1 "Epochs" asks of a door-only input: the full cargo test, the goldens byte-identical and the
  Python replay-gate tests (`core/nml-core-py/tests/python`) green. Epoch: none.
- [x] 2.3 feat(solo): the owner's click allocation through the core. The kind `reanimation` joins the door's choice
  kinds, probed only for a human-owned unit outside batch, both-AI and online rooms; the table's prompt shows rings at
  the core's spots, lets only offered options be clicked and builds the answer; right-click leaves the rest to the core.
  `begin_activation` routes every unit through `run_start` when the core applies. The table's own choice gate and spot
  picker are deleted. About 120 production lines. Depends on 2.1 and 2.2. Proof: the click-allocation test retargeted
  (the same clicks give the end state recorded on `main`); the hotseat second seat is asked; an online room is not;
  red on `main` (no choice asked). Epoch: none.
- [x] 2.4 feat(solo): the human start at Activate and the human shoot door widened. `core_activation_start` (`main.gd`)
  awaits `begin_activation` only once the core's `check_begin` verdict is ok, between `check_begin` and `open_session`:
  an Activate the core refuses (another unit's activation is open) fires neither Spawn nor Reanimation.
  `begin_activation` runs the activation-wounds snapshot, then Spawn, then `run_start`, the order it keeps today, so the
  session board holds the spawned unit and the restored models. It becomes a coroutine; the radial menu's Activate and
  the tests that call it await it. The session transcript starts `[begin, paid{start: true, surprise: false}]`: the
  start is paid and Surprise Attack is left to the core, which fires it before the volley as it does today. The Auto
  verbs keep that one `paid` input: `human_shoot` with `auto` (`core_activation.gd`) merges `dangerous: true` into the
  session's `paid` instead of inserting a second `paid`, which `order_check` refuses (a `paid` only right after
  `begin`). A Spawn that placed a unit, or a start that rolled a die or placed a model, closes Cancel. A Cancel (so
  after a Spawn and a start that placed and rolled nothing) clears the unit's start stamp and its activation-wounds
  snapshot (`_solo_activation_wounds_start`; today only the activation's end and the round end clear it, and the first
  snapshot wins), so its next activation in the round runs the start and counts wounds taken from that Activate. The
  human door stops refusing activation-start rules and the group `activation_start_twice` leaves `core_slice_deny.json`.
  About 80 production lines. Depends on 2.3, the open question in the proposal, and the `paid` input's own `surprise`
  flag from the pre-attack-beats work (its default equals `start`, so older transcripts keep their meaning): today's
  `paid{start}` also skips Surprise Attack, so without that flag the burst would move after the volley in solo and never
  fire at a hotseat or online table without an AI seat. Proof: the start-once door test's human case flips from the free
  roll to "one pool roll at Activate, none at Fire, volley dice equal the living shooters, Cancel gone after a roll,
  kept at full strength" (red on `main`); `core_auto_shot_door_test` stays green (an Auto Advance & Shoot carries one
  `paid` and the core takes the volley, no free roll); an Activate refused while another unit's activation is open fires
  no Spawn and no pool roll; Activate, Cancel, the enemy shoots the unit, Activate again, charge: the melee's rules-3.6
  tally counts none of the enemy's wounds as taken (red without the snapshot clear); a Spawn bearer whose Spawn placed a
  unit has no Cancel; a Surprise Attack bearer with and without Reanimation through the human door in solo and hotseat
  fires one burst, before its volley (red with `paid{start}` alone); a unit with Spawn and Reanimation gets Spawn, then
  one pool roll, both at Activate; Activate at full strength, Cancel, lose a model to enemy fire, Activate again gives
  one pool roll; a 16-seed sweep of a Reanimation unit and an aura-granted unit through both doors; a roster sweep with
  0 new refusals. Epoch: none.
- [x] 2.5 feat(solo): the melee deny slice takes a Reanimation charger: the group `activation_start_twice` leaves
  `core_slice_melee_deny.json`. The charge transcript that says the start was paid, `[begin, paid{start: true, surprise:
  false, dangerous: false, beats: false}, intent]` in `run_ai_charge`, is the pre-attack-beats work's line; this task
  does not edit it. Nothing changes live: the charge door is off unless `NML_ONE_CORE_CHARGE` is set, and the door reads
  `core_slice_melee.json`, an allow slice with no groups that refuses any charger with a rule; the melee deny file is
  read only by the shadow deny view (`charge_refusals` with `deny` true). About 5 changed lines. Depends on 2.1 and the
  pre-attack-beats step that pays the charge's start. Proof, with `NML_ONE_CORE_CHARGE` on and the melee deny slice as
  the door's slice override: a Reanimation charger is taken, rolls the pool once and strikes with its living models
  (red on `main`: refused, `unit_rule:Reanimation`); a planted fault that drops the charge transcript's `paid` gives
  two pool rolls. Epoch: none.

## 3. The table path goes

- [x] 3.1 refactor(solo): delete the table Reanimation path in `main.gd` (try, mapped, resolve, aura end, anchors,
  apply, spot and its surface checks, the rules header); Spawn's call moves into `begin_activation`. Tests that drove
  the table resolver are deleted or retargeted to the core start; the private-access baseline, the deletion-blocker rows
  and the census are updated. The start-paid leftovers go too: `CoreSlice._start_paid`, its `start_kind` table and the
  toggle in `refusals_human` (`core_slice.gd`), dead once 2.4 and 2.5 remove the last `activation_start` group; and
  `CoreActivation._note_start_twice` with its call and its `legacy["start"]` counter (`core_activation.gd`), which
  counts a core roll for a unit the table already reanimated, and the table no longer does. The test seam
  `CoreActivation.start_paid_input` stays, its comment updated: the AI transcript still says `paid{start}` after
  `run_start`, and the seam's false leg in `core_start_once_door_test` and `ai_transcript_test` shows the second pool
  roll that input prevents. The census and the private-access baseline drop what they list of these. Pure deletion
  (about -320). Depends on 2.4 and 2.5. Proof: the witness from 1.2 green on the parent commit, the one-core,
  Reanimation, Spawn and online suites green with 0 script errors; table lines left go down.
- [x] 3.2 refactor(solo): delete the SoloController Reanimation helpers (members, lacks rule, chain missing, aura
  carrier, pool, models, plan, candidates, pick step, hero check, aura-granted check, the Reanimation constants; the
  exact-rule check stays) and their unit tests; the Rust tests cover the rule. Pure deletion (about -220). Depends on
  3.1. Proof: as 3.1; table lines left go down.
- [x] 3.2a refactor(activation): ask the core whether a joined unit needs a Reanimation start check
  before capture. Keep the host book, fallen aura notice, owner choice and pool roll unchanged.
- [x] 3.2b refactor(activation): return the Shaken skip and fallen aura from Start as data.
  Preserve the same-round retry guard, the single aura notice and the original log lines.
- [x] 3.3 (done: #4319 and this sweep) docs: truth pass. These tasks ticked, the door and census comments, the one-core docs rows, the census final
  (the activation-start rules lines at 0, the glue listed), the deletion-blocker rows say what is true, and this change
  archived. Depends on 3.2. Proof: `openspec validate --all --strict`, `table_census.py --check`, the deletion-blocker
  test green.
