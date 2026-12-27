# Design

## Context

This section describes the state in which the change was proposed. A Regiments unit was a table tray
(`scripts/regiment_tray.gd`, `regiment_mode`) with a free frontage (B key 5-4-3-2-1)
and a facing held only as the tray's `rotation.y`. The rules core (`core/nml-core`) had no facing, no blocks and no rows;
square bases were circles (`state.rs` model radius). The one Regiments outcome rule in the core was back-row casualties
(`casualty.rs`, epoch 131). All shared AoF 3.6.x rules are epoch-wide and therefore already live for `aofr`; the aofr
rules map is still the 3.5.1 edition. The table's arcs start at the block's corners, as the core counts them, since #5438
(`regiment_facing_visualizer.gd classify_arc`, display only); its flank names follow the unit's own frame (front = +Z,
right = -X, pinned by `test/regiment_facing_test.gd`).

## Goals / Non-Goals

Goals (release 0.3.18): the Basic Rules of the AoF: Regiments Advanced Rules
v3.6.1 (pp. 4-17) with the 3.6.1 books, legal for two humans (hotseat, online) and against a legal opponent; every
Regiments outcome in the rules core; records and the other four systems unchanged.

Non-goals: see the proposal (AI strength, previews, human picks for every book choice, per-base rectangles in all systems,
elevation for blocks, advanced optional content).

## Terms

New glossary terms (proposed in `glossary_terms.md`): **facing**, **arc**, **pivot**, **block**, **front row**, **full
row**, **charged facing**, **charged side**, **Hero beside the block**. Existing terms used as defined: rules core, table, door, activation, volley, rules epoch,
battle log, owner request, digest, living spec, capability. "Tray" stays the table's word for the node that holds a
regiment's models; the rules core says block. Avoid "formation" for the block (it is the slot layout), "orientation" or
"rotation" for facing, "wheel" for pivot.

## Decisions

### Rulebook readings (each is a requirement of `rules/regiments`)

- L1 move law (RG-06..RG-09): Hold = pivot <= 180, no translation; Advance = ahead <= band OR sideways/back <= band/2,
  plus one pivot <= 90 anywhere; Rush = ahead + one pivot <= 90; Charge = ahead + one pivot <= 90 + alignment, may finish
  in the same direction. Pivots turn about the block centre and cost no distance. ADV p.8.
- L2 arcs from the corners (RG-02): 45-degree rays out of the four corners; left/right in the unit's own frame. ADV p.5,
  text and diagram. (A centre apex would make a model straight ahead of an end file "flank" for a 5x2 block.)
- L3 front-arc shooting per model (RG-27), base-in-arc boundary inclusive. ADV pp.6, 9.
- L4 charged facing by the most base centres of the charger's front row at declaration (one row; the two striking rows are
  for strikes), a tie of two or three arcs by the middle of the frame's front edge (RG-15). The tie-break is ours. ADV p.10.
- L5 a pivot ignores terrain and units while turning; the end pose must be legal (RG-09). The table edge is neither terrain
  nor a unit, and no part of a model may leave the table at any point, so a corner may not swing over it. ADV p.8.
- L6 full rows = floor(E / F0) with fitting heroes (RG-04). ADV pp.6, 11.
- L7 striking rows = slots 0..2F-1 after closing ranks (RG-05). A fitting Hero's base takes its slots before any other
  model gets one; reading the first 2F entries of the list instead counts too many models.
- L8 the target realigns when the charger alone cannot reach flush contact, or when the charger's slide is blocked and the
  target's own slide brings more models into contact (RG-16). ADV p.10. The search and a player's drag share one order: every
  way onto the declared facing first, then the other sides, most votes first; terrain, the table edge and other units are asked for every way and place
  it tries, not once for its answer, so an obstacle costs a way and not the charge.
- L9 Immobile: Hold pivot only; never moved by alignment, consolidation or separation (RG-11).
- L10 casualties: back row, the core picks among equal ranks (RG-28; ADR 0001 D-PAR1).
- L11 book frontage 5 / 3 / 1 / min(5, n); combined 2x5 -> 5, 2x3 -> 3 (RG-03). ADV pp.6-7.
- L12 turn order per ADV p.8 (live today, pinned by task 0.4).
- L13 a point on a ray (RG-02): on a front-corner ray it is in the front arc, on a rear-corner ray in the flank.
- L14 the block's frame and anchor (RG-01b): full frontage wide, back to the rear of the last occupied rank (a short
  rank counts full width, an emptied rank never). The frame is only the move and pivot frame ("pivot around its centre
  point" = the frame's centre); every distance (charge, 1" gaps, Ambush, objectives, 9") is measured from real bases,
  never from an empty corner of the frame. Anchor = centre of the front edge, kept in the plain state with the facing
  and the starting frontage, never derived from the surviving models; casualties come off the last rank, so they never
  move it.
- Short last rank (RG-01c; a measuring method inside L14, the book is silent on slots): grid-aligned in the files of
  the full ranks (edge to edge, corner to corner, ADV p.6), centred on the frontage, shifted half a file toward the
  unit's own left when the centre falls between files. The table today centres a short rank on its own count (half a
  file off the grid when the parity differs); task 1.2 ports the layout with this rule and the table follows it.
- L15 Ambush at the edge (RG-14): "within 1 inch" of a table edge is measured like every distance, from the closest
  point of the unit's closest base (ADV p.5); the book says "fully within" where it means the whole unit. A block deeper
  than 1" therefore arrives with its nearest edge at the table edge.
- L16 the charged side (RG-15b, RG-15c): what a flank or a rear charge does follows from where the charger stands, not from what was
  declared, because the book ties the missing strike back to the target's front facing (ADV p.10) and the alignment to the
  declared facing holds only where it is possible. The side is found once, when the charge has landed, and handed on as an
  argument inside that activation. It is not state: a replayed activation finds it again, and the next melee has its own.
  The landing names it from epoch 205 on, whatever the later numbers say, and every rule that reads it asks its own number:
  a game replayed at 207 or 208 has no strike back from the flank and no morale modifier.
- L17 the Hero beside the block (RG-29b, RG-29c): the book takes it out of the melee result alone (ADV p.6), so it counts once
  wherever the striking rows are counted. One function answers for strikes, Impact and Brace (`regiment::striking_rows_count`).
- L18 losses (RG-05, RG-17): ranks close at once. Between two steps of one melee the rows and the weapons in the striking
  rows are read again from the living models. Frontage at the start, anchor, facing and the place of a Hero never change by
  a loss: whether his base fits follows from the bases and the frontage at the start alone (RG-29).
- L19 a block's models stand in the order of the unit's own list, first row first, and the back row dies first (RG-28); so
  the first models of the list, after a fitting Hero's places, are the striking rows, and their weapons are the weapons that strike (RG-17b). A unit whose
  state carries no weapons per model keeps the unit's ratio. This holds only together with the order of a block at its
  start (RG-17c): an import that puts the rare weapons on the last models would leave them in the third row, where they
  never strike and fall first. No player would place them there. The ratio is only for a state without weapons per model.
- L20 bases of two sizes in one unit: in the 3.6.1 lists only a unit of one model changes its base by an upgrade, so within a
  block only a joined Hero brings another size (RG-29). The state carries one base per unit.
- L21 a valid charge without a way into contact (RG-15d): the book asks one model's reach at the declaration and lets the
  unit end as close as possible. The core allows it to a player; the opponent need not choose it.
- L22 the slide is a move (RG-16b, RG-16e): the freedom of a pivot does not cover it. It stops at the last legal place, reads
  Difficult and Dangerous ground, and costs no distance.

### Maintainer decisions (answered 2026-12-21)

- Release: Regiments ships as 0.3.18, after 0.3.17; its epochs stay off until then (reserved block 200-239). The rules
  freeze and the opponent's training restart follow the Regiments release.
- Opponent: legal only, the value brain off for `aofr` (RG-33, tasks 6.x).
- Geometry: one oriented rectangle per block as its move and pivot frame, distances from its real bases measured as
  oriented rectangles; loose units keep discs; no other system changes (RG-10, task 1.6).
- Human moves: refused with the core's reason in rules-automated play; the sandbox stays free (RG-12, task 2.5).
  Deployment stays warn-and-allow for a hand-placed block (RG-13, `rules/deploy-legality`), so no MODIFIED delta.
  A placed charge has a tolerance of 0.1" to a pose the search accepts (RG-16c); it is a measuring method, not a rule.
- Frontage: the book formation in rules play (rows of 5 for 5/10 models, of 3 for 3/6); the optional Large Formations
  rule stays out; the B-key cycle stays in the sandbox (RG-03, task 1.7).
- Owner requests: the consolidation pivot-or-3" and the Shaken pivot; the casualty pick, Counter weapons, effect order
  and spell interference stay core-decided (RG-24, RG-25, RG-28, task 7.2).
- List rules: the Basic Rules + the 3.6.1 books; force organisation and combined-unit validation stay with Army Forge
  (task 5.4).
- Look: today's front arrow in every mode; on selection the four arcs from the corners; the pivot as a ring with a degree
  readout and a red hard stop at the limit (RG-12, RG-35, task 7.5).
- Outward steps: the read-only pull of the 3.6.1 books is approved; the upload of the Regiments AI lists is its own go
  (tasks 0.2, 5.7).
- Online and saves: digest rows + tray batches + the existing version kick; saves at activation boundaries (RG-34,
  tasks 7.1, 7.3).

### Who answers

| Choice | Who | When it is not asked |
|---|---|---|
| Strike back after a charge | the owner of the charged block | charged side a flank or the rear (RG-18) |
| Consolidation: turn, move or stay | the owner of the surviving block | Immobile (RG-24, RG-24b) |
| Turn of a Shaken block | the owner (RG-25) | - |
| Facing to charge | nobody: counted from the poses (RG-15) | - |
| Flush place, target's realignment | the rules core (RG-16, RG-16b); a player may place the charge within the tolerance (RG-16c) | - |
| Order of the models at the start | nobody: command group, other weapons, the rest (RG-17c) | - |
| Which model of the back row falls, which hits Parry cancels, order of effects | the rules core (ADR 0001) | - |
| Hero in the row or beside it | nobody: its base decides (RG-29) | - |

### Fixed geometry the tests use

- Front = local +Z, the unit's own right = local -X. Rays start at the corners. A point on a border belongs to the front
  before the flank and to the flank before the rear.
- The frame is for moves, turns and arcs, the real bases for distances and contact. A turn is about the frame's centre. A
  test checks both straight legs, the end pose, and the table edge through the whole turn; terrain and units under the turn
  are free.
- Five files for 5, 10, 15 and 20 models, three for 3 and 6; a short last rank stands centred on the files (RG-01c).
- Limits: one turn up to 90 degrees on Advance, Rush and Charge, up to 180 on Hold. The closing alignment of a charge is
  counted apart from the charge's own turn.

### Cases every gated rule proves

- The epoch before the rule's own and the rule's own, on the same state and the same dice.
- A unit without a facing and the same geometry in each of the four sibling systems: nothing changes (RG-32).
- A side rule (RG-18, RG-20, RG-22, RG-23): front, both flanks and rear, once for a searched and once for a placed charge.
- A rule that counts models: after a loss in the first row, with a fitting Hero and with a Hero beside the block.
- The opponent's estimate against the dice: the same models, the same side.
- The battle-log line, and that it stays away where the rule did not apply.

## Module structure

- `core/nml-core/src/regiment.rs` (new, deep module; narrow interface):
  `enum Arc { Front, FlankLeft, FlankRight, Rear }`, `struct Block { centre, facing_rad, frontage, start_frontage,
  half_extents }`, `fn block(state, u) -> Option<Block>` (aofr AND facing present: the only way any rule reaches block
  logic), `fn arc_of(&Block, p) -> Arc`, `slot_offsets(footprints, frontage)` (port of the table's layout with the short-rank rule, f32 seams),
  `book_frontage(n)`, `full_rows(state, u)`, `front_rows_models(state, u)`, `hero_fits(host, hero)`,
  `frame(&Block) -> Obb` (the move and pivot frame; reuses `terrain.rs` Obb), `base_obbs(state, u)` (real bases),
  `gap_in`, `overlaps`, `inside_rect` (all over real bases).
- `core/nml-core/src/regiment_move.rs` (new): `Pose`, `Mode { Hold, Advance, Rush, Charge }`,
  `decompose(from, to, mode, band_in) -> Result<BlockPath, Refusal>` (L1), `trails(block, path)` (per-model polylines on
  translate legs only, fed to the existing per-model gates), `charged_arc`, `charge_pose`, `target_realign`;
  `approach(...)` is AI layer (tagged for the census).
- State: `facing: Vec<Option<f64>>`, `frontage: Vec<u8>`, `start_models: Vec<u16>`; plain-state input with
  `#[serde(default)]`, omitted when absent, so old records parse and replay unchanged. `io.rs Action` gains
  `#[serde(default)] facing: Option<f64>`. The charged side is no state (L16): the charge's landing carries it
  (`mv::block::ChargeHit`) and `sim.rs` hands it on.
- Readers (each gated by `rule_on(epoch, PENDING_EPOCH_AOFR_*)` AND `block().is_some()`): `mv/step.rs plain_move` and
  `charge_move` (block mover), `activation.rs check_move` (human door), `sim.rs melee_parts` / `strike_back_answer` /
  melee score / `consolidate_after_melee` / `solve_post_melee_separation`, `dice.rs impact_pools_with` /
  `resolve_morale_with_tray`, `unit.rs brace_cut`, `sim.rs parry_dice_total`, `sight.rs sighted_models_with` and twins,
  `menu.rs charge_at` / `best_shoot`, `deployment.rs` block placement and Ambush edge band (`rules.rs BOOK_AOFR`
  `ambush_edge_band`).
- Table: captures the tray pose into the plain state (`battle_sim.gd`), lands the core pose on the tray
  (`core_activation.gd land_move`), sends human pivots to the core door, draws arcs from the core convention
  (`regiment_facing_visualizer.gd` becomes display only). No rule logic in GDScript (`tools/table_census.py`).

### Epochs (reserved in `core/nml-core/src/acts.rs`, block 200-239)

`PENDING_EPOCH_AOFR_HERO_FRONT_ROW` 200, `_BLOCK_MOVE` 201, `_FRONT_ARC_SHOOTING` 202, `_BLOCK_DEPLOY` 203,
`_AMBUSH_EDGE` 204, `_CHARGE_ALIGN` 205, `_FRONT_ROWS_STRIKE` 206, `_NO_SIDE_STRIKE_BACK` 207, `_FULL_ROWS` 208,
`_FLANK_MORALE` 209, `_IMPACT_ROWS` 210, `_BRACE_FRONT` 211, `_PARRY_FRONT` 212, `_POST_MELEE_PIVOT` 213,
`_SHAKEN_PIVOT` 214, `_RIGID_SEPARATION` 215, `_EDITION_361` 216, `_SPELLS` 217. The spare numbers 218-239 take one
gate per Regiments-only book reader (task 5.2) and per failing pin (task 3.14). A compile-time assert keeps
`CURRENT_RULES_EPOCH` below the block until task 8.8 releases it into frozen `EPOCH_<n>_*` constants.

## Risks

1. The block mover is a new movement law in a core built for loose round bases; disc collision and the spacing repel
   fight flush rectangles. Mitigation: pure geometry first (tasks 1.6, 2.1, 3.1) with exhaustive boundary tests; one rectangle
   per block, discs elsewhere; a half-way check after task 3.3. Merge risk: two-way per task; blast radius medium (aofr only behind the double lock).
2. Replay identity: about 15 new gates in hot shared functions (`melee_parts`, `sighted_models_with`, `plain_move`,
   `impact_pools_with`). Mitigation: double lock, task 8.1 grows per task, gate G1 at the bump (8.2), identity controls frozen at the tag.
   Merge risk: two-way per task; blast radius large if a gate leaks (every system) - hence Q1 in every task.
3. The state shape and the angle convention (task 1.1) are a one-way door in spirit: every later task and every record reads
   them. Reviewed against ADR 0006; boundary tests fix the convention. Blast radius large.
4. Rules freeze: settled - the freeze comes after the Regiments release, and the epochs stay off until 0.3.18.
5. Convention errors mirror rules silently (corner rays, left/right): one convention in the core; GDScript only displays
   it (task 7.4), and the flank-name pins of `test/regiment_facing_test.gd` stay as they are.
6. Army-book wordings unknown until the books are pulled: task 5.2 may grow from 2 to 4+ pull requests.
7. The opponent has never played a real Regiments game: G-legal (200 games, 0 illegal) blocks the release; strength is
   a later change.
8. Mixed/hero bases and odd sizes can produce blocks the layout cannot close: fallback beside the block + a log line.
9. Online: a 0.3.17 peer must not join a 0.3.18 Regiments game (version kick exists; asserted in the acceptance run).
10. The epoch release (task 8.8) is a one-way door: blast radius large; gated by G-legal (8.4) on the pending build, then G1.

Strongest counter-argument: the change is about 54 builder-days for the smallest player base. The smaller
alternative - a labelled 3.5.1 table plus the 3.6.1 books and lists, no core rules - would put facing back into GDScript
and leave the opponent unable to plan with facing, against ADR 0001; the maintainer chose the full change for 0.3.18.
