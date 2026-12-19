# Solo-AI — Special-Rule Coverage Matrix

Systematic inventory of the OPR special rules that touch **combat / AI behaviour**, and whether the
headless self-play sim (`scripts/solo/solo_sim.gd`, the mirror-fairness oracle; deleted since, the `SoloSim` rows
below are its historical record) models each one — the
Rust rules core (`core/nml-core`), which also drives self-play and the AI's rollouts, is not tracked here. This is the M2/M3 backlog driver: the game now
**names any unit rule the automation does not resolve, once per rule name in the battle log** (see
`_solo_log_unmodeled_rules` in `scripts/main.gd`), so field tests
*show* the gaps instead of hiding them.

> **Where this applies.** The rules below are the ones the **Automatic** engine models. Automatic is how
> solo against the AI always runs, and it is also what an agreed Automatic **human-vs-human** table uses
> (local or online) — so these modelled rules resolve there for both sides too, and the "not automated"
> notes apply to any Automatic table, not solo alone. On a **Manual** table none of it resolves: the
> players call everything.

## Sources (authoritative — verified against the PDFs, not memory/web)

- **GF – Advanced Rules v3.5.1** — `<local rulebooks>/GF_-_Advanced_Rules_v3_5_1.pdf`
  (weapon/model special-rule definitions; melee "Who Can Strike"; Deadly clarification).
- **GF – Solo & Co-Op Rules v3.5.0** — same folder — the AI decision trees + the target/action **overlays**.
- **Test army** — the real *Battle Brothers* Army-Forge list (`bb.json`), the union of rules actually
  fielded (incl. rules granted by upgrades/items, which AF nests under `content`).

Mount was available on 2026-07-09; every rule below was read from the PDFs/army data.

## Legend

- ✅ **IMPLEMENTED** — modelled in the sim (pre-existing).
- 🆕 **THIS CHUNK** — added in the M2 combat chunk (2" melee · split fire · AP/Deadly/Takedown/Relentless · Medic).
- ⏳ **NOT YET** — recognised (and logged) but not modelled; the note says what it would take.
- ➖ **N/A here** — not combat-relevant to the point-sim (deployment/transport/campaign), tracked for completeness.

---

## A. Core combat / weapon rules (GF Advanced Rules v3.5.1)

| Rule | Status | Where / what it'd take |
|---|---|---|
| Quality / Defense tests, 6-hits-always, 1-misses-always | ✅ | `DiceRules`, `AiCombatMath` |
| **AP(X)** (–X to the target's block rolls) | ✅ | the core's `combat::save_target` (Defense+AP) |
| **Tough(X)** (wound pool per model) | ✅ | `SoloSim.alive_models` / `_apply_wounds` |
| LOS / Cover / Difficult / Dangerous terrain | ✅ | `TerrainRules` (shared with `terrain_overlay.gd`) |
| 1" enemy spacing · Fatigue · Shaken · morale/Rout | ✅ | `SoloSim` |
| **Melee "Who Can Strike" — only models within 2"** | 🆕 | `SoloSim._striking_models` / `_effective_melee_attacks` (p.9; base-contact folded into centre distance) |
| **Elevation** (climb cost, melee 2″/4″, coherency 3″) | ⏳ sim / ✅ **real game** | GF p.9/p.11; `SoloController.within_melee_height`, `MoveLedger.climb_report`, `CoherencyChecker._is_elevated_different` (heights B1, NML-972). `SoloSim`'s board is flat 2D — no height dimension (Finding 6, out of scope). |
| **Split fire** (weapon types → different targets) | 🆕 | `SoloSim._resolve_shooting_split` (p.8) |
| **Deadly(X)** (×X to one model, Tough-capped, overkill lost) | 🆕 | `AiCombatMath.deadly_multiplier` + `_resolve_volley`/`_strike`. Pooled-sim note: exact only when X ≥ Tough (the common case); a Deadly hit with X < Tough may pool onto the next model rather than strictly losing overkill. |
| **Relentless** (>9" shooting: unmodified 6 → +1 hit) | 🆕 | `AiCombatMath.relentless_bonus_hits` in `_resolve_volley` |
| **Takedown** (snipe a model as a unit of [1]) | ⏳ sim / ✅ **real game** | targeting overlay done (§B); the *damage* facet resolves the model picked before the roll as a unit of [1] (`main._solo_takedown_pick`). Sim wiring open — the pooled sim assigns to the unit. |
| **Surge** (unmodified 6-to-hit → +1 hit, any range) | ⏳ sim / ✅ **real game** | `AiCombatMath.surge_bonus_hits` in `main._solo_hits` (both directions). Sim wiring open. |
| **Furious** (charging melee: unmodified 6-to-hit → +1 hit) | ⏳ sim / ✅ **real game** | `AiCombatMath.furious_bonus_hits` (unit rule stamped onto melee profiles) in `main._solo_hits`, charge sites only. Sim wiring open. |
| **Rending** (unmodified 6-to-hit → AP(+4) on those hits) | ⏳ sim / ✅ **real game** | `AiCombatMath.rending_ap_hits` + `main._solo_resolve_saves` (a separate AP(+4) save batch), both directions. Regeneration-bypass facet was already wave-1. Sim wiring open. Blast×Rending on one weapon: the AP(+4) count is capped at the post-Blast hits (documented edge; the field armies never carry both on one weapon). |
| **Reliable** (weapon shoots at Quality 2+) | ⏳ sim / ✅ **real game** | `AiCombatMath.reliable_quality` — wired into both real shooting directions (2026-07-10 game-feel wave). Sim wiring: clamp per profile in `_resolve_volley` (still open). |
| **Blast(X)** (each hit ×X up to models in target) | ⏳ sim / ✅ **real game** | `AiCombatMath.blast_hits` (rulebook example pinned by test) + cover-ignore per profile — both real directions, with a visible battle-log line. Sim wiring still open. |
| **Impact(X)** (X auto hits on charge) | ⏳ sim / ✅ **real game** | the rules core's melee resolution (`core/nml-core/src/dice.rs`; the table helper `AiCombatMath.impact_hits` is deleted) (X dice per charging model, 2+ = a hit, before the normal strikes, skipped if fatigued; saves at the Shielded-adjusted Defense), both charge directions. Wave 3: total dice reduced by the defender's Counter models (`AiCombatMath.impact_total_dice`, rulebook example pinned by test). Sim wiring open. |
| **Counter** (strikes first when charged; −Impact) | ⏳ sim / ✅ **real game** | Wave 3: the charged defender's Counter weapons resolve as a phase BEFORE the charger's attacks (incl. Impact) — `main._solo_melee_strike_phase` with a Counter/non-Counter profile filter, both directions (the human defender gets ONE strike-back choice covering the whole melee; the AI always strikes back, solo p.57). Impact reduction via `AiCombatMath.impact_total_dice`; the activation-order overlay (Counter last in section) in `SoloController._select_ai_unit`. Ordering note: the PDF does not pin Counter vs Impact — we resolve Counter first ("strikes first"; its Impact reduction presumes the counter-attack precedes), a documented reading. Sim wiring open. |
| **Fearless** (re-roll a failed morale on 4+) | ⏳ sim / ✅ **real game** | `AiCombatMath.fearless_recovers` in `main._solo_morale_test` (shared by both directions) — a failed test re-rolls one real tray die, 4+ passes. Present on the whole test army. Sim wiring open. |
| **Fear(X)** (+X wounds for who-won-melee) | ⏳ sim / ✅ **real game** | `AiCombatMath.fear_adjusted_wounds` in both melee-winner comparisons (`_run_ai_melee` / `_run_human_attack`). Comparison-only; never changes wounds applied. Sim wiring open. |
| **Bane / Lacerate** (target re-rolls unmodified block 6s) | ⏳ sim / ✅ **real game** | `AiCombatMath.blocks_with_bane` + `main._solo_save_batch` — the defender re-rolls its unmodified Defense 6s once (extra tray dice), respecting the melee/shooting Bane variants; auras excluded. Regeneration-bypass facet was already wave-1. Lacerate (the AoF alias of Bane) re-rolls the same way (`main._solo_striker_has_bane`). Sim wiring open. |
| **Thrust** (+1 hit & AP(+1) in melee on charge) | ⏳ sim / ✅ **real game** | the core's `combat::thrust_to_hit` + `main._solo_thrust_profile` — charging melee gets +1 to hit (fatigue's unmodified-6 overrides it) and AP(+1), both charge directions. Sim wiring open. |
| **Stealth** (−1 to hit, shot >9") | ⏳ sim / ✅ **real game** | Wave 3: the core's `combat::shooting_hit_modifier` → both shooting directions; "units where all models have this rule" honoured incl. attached heroes (`main._solo_rule_on_all_models`); battle log names the modifier. Sim wiring open. |
| **Evasive** (−1 to hit, any attack) | ⏳ sim / ✅ **real game** | Army-book rule (official Army Forge rule text carried by the field list — NOT in the core PDF): "Enemies get -1 to hit rolls when attacking units where all models have this rule." Shooting AND melee, both directions (`shooting_hit_modifier` / `melee_hit_modifier`). Sim wiring open. |
| **Shielded** (+1 Defense vs non-spell hits) | ⏳ sim / ✅ **real game** | Army-book rule (Army Forge text): the core's `combat::shielded_defense`, folded into EVERY save site (shooting, melee, Impact; Blast ignores cover but not Shielded) — prompts/logs show the modified threshold. No spell system → every hit qualifies. Sim wiring open. |
| **Defense(+X)** (army-specific stat bump) | ⏳ sim / ✅ **real game** | not in the core PDF; the mechanics maps apply it as Shielded with the bonus from its rating (`main._solo_defense_parts`). Sim wiring open. |
| **Regeneration / Regeneration Aura** (ignore each wound on 5+) | 🆕 | `SoloSim._apply_regeneration` — **this is the Battle Brothers "Medical Training" medic** (the item grants Regeneration Aura). |
| **Mend** (active: remove D3 wounds from a friendly Tough model) | ⏳ sim / ✅ **real game** | `main._solo_apply_mend`: an AI bearer heals the most-wounded Tough model within 3" by one tray D3 before attacking; human bearers apply it manually. Sim wiring open. Distinct from the passive Regeneration medic above. |
| **Fast / Slow** (±move) | ⏳ sim / ✅ **real game** | the real AI's move bands come from `movement_range_controller.move_bands_for_props` (Fast +2"/+4", Slow −2"/−4", negation-aware). Sim import still fixed 6"/12" (open). |
| **Immobile / Artillery** (Hold only; Artillery ±to-hit >9") | ⏳ sim / ✅ **real game** | Wave 3: `SoloController.forces_hold` overrides the tree to HOLD (still shoots in range — Artillery solo overlay p.57); Artillery's +1 to hit (shooter, >9") and −2 to hit (as target, >9") via `shooting_hit_modifier`, both directions. Artillery's deploy-high overlay facet is NOT modeled (flagged). Sim wiring open. |
| **Limited** (once per game) | ⏳ sim / ✅ **real game** | Wave 5: per-(unit, weapon) expenditure in the unit's ledger `unit_properties["limited_used"]`, answered by the rules core (`limited::is_spent`); expended profiles are pre-filtered from BOTH the dice paths and the EV. Sim wiring open. |
| **Caster** (cast a random spell after moving) | ⏳ sim / ✅ **real game** | Wave 6: the full official Solo v3.5.0 procedure (D3+X over the book-ordered faction list, cycle-to-valid, else hold) + the v3.5.1 token economy (X/round cap 6, spend-on-attempt, 4+, boost/interference ±1 per token in 18" LoS). Damage spells resolve mechanically (fixed hits → the shared save path; **no Shielded, no Cover vs spells**); buff/debuff/utility spells are cast + announced; spells with a derived token apply their effect mechanically, the rest stay manual. See "Wave 6" below. Sim wiring open. |
| **Aircraft / Flying / Strider / Ambush / Scout** | ⏳ sim / ✅ | Ambush/Scout deployment ✅ (real game). Wave 3: **Strider** ignores the Difficult 6" cap and **Flying** additionally skips Dangerous tests on the real AI's moves (`SoloController._execute_move`, core p.13/14 + solo overlay p.57). **Aircraft** ✅ (real game): mandatory 30" straight flight, −12" range against it, can't be charged or seize, never blocks LOS (`SoloController._act_aircraft`). |
| **Transport(X) / Unstoppable** | ⏳ sim / ✅ **real game** | Transports: the full embark/exit flow ships and the AI fills its transports at deploy, cargo exits on its first activation (#230/#242); a wrecked transport's passenger consequences (dangerous test, Shaken, 6" placement) are automated. Unstoppable: the negative-modifier strip on both volley paths and the melee strike (NML-974) plus the exact-name Regeneration bypass; unit-level GRANTED Unstoppable still misses the strip (NML-975). Sim wiring open. |

## B. Solo & Co-Op AI overlays (Solo & Co-Op Rules v3.5.0, p.2)

These change **which target** a weapon picks or **which action** a unit takes (not the damage math).

| Overlay | Status | Where / what it'd take |
|---|---|---|
| Base target priority: nearest, **not-activated first**, **open over cover** | ✅/🆕 | `AiTargeting.best_index` (Overlay.NONE); open-over-cover added this chunk |
| **AP → highest-Defense target first** | 🆕 | `AiTargeting` Overlay.AP |
| **Deadly → single-model Tough first, then Tough (lowest remaining)** | 🆕 | `AiTargeting` Overlay.DEADLY |
| **Takedown → heroes first** | 🆕 (partial) | `AiTargeting` Overlay.TAKEDOWN. **Flagged:** the rules' "models with upgrades, most expensive first" tier is **not representable** — the sim has no per-model upgrade cost, so only *heroes-first* is honoured. |
| **Relentless → Hold and shoot when in range** | 🆕 | `SoloSim._forces_hold_and_shoot` |
| **Indirect / Artillery → Hold and shoot when in range** | ✅ **real game (both)** | Artillery: Hold-only + shoot (`SoloController.forces_hold`) with the ±to-hit facets modeled (Wave 3); its deploy-high facet stays open. Indirect: Wave 5 — hold-and-shoot overlay (`hold_and_shoot_rule`), −1 after moving, LOS-free targeting and cover-ignore all modeled. |
| Caster / Counter / Ambush / Scout / Aircraft ordering | ⏳/✅ | Wave 3: **Counter last in section** implemented in the real game's pick (`SoloController._select_ai_unit`); Shaken-last was already in. Ambush/Scout deployment ✅. **Caster: Wave 6** — the official cast procedure runs after the move, before the attack (`SoloController._plan_casts`). Aircraft plays its own mandatory-flight role (`SoloController._act_aircraft`). |

### Ambiguities flagged (not guessed)

- **Overlay precedence** when one weapon carries several (e.g. AP + Deadly): the Solo rules don't define it.
  We pick the most specific — **Takedown > Deadly > AP** — documented in `AiTargeting.weapon_overlay`, not an
  official rule.
- **Takedown upgrade tier** and **Takedown/Deadly single-model *sniping* damage**: not representable in the
  pooled point-sim (no per-model identity / upgrade cost). Only the parts that map cleanly are implemented.

## C. Present in the current test army (Battle Brothers `bb.json`)

Runtime unknown-rule log from the 1000-game mirror (game 1) after this chunk:

```
⚠ unmodeled special rule: Battleborn   (Shaken→4+ recover at round start)  → ⏳
⚠ unmodeled special rule: Fearless     (re-roll failed morale on 4+)        → ⏳
⚠ unmodeled special rule: Blast        (each hit ×X, ignores cover)         → ⏳
⚠ unmodeled special rule: Reliable     (shoots at Quality 2+)               → ⏳
```

Modelled for this army: **AP** ✅, **Tough** ✅, **Relentless** 🆕 (HMG), **Medical Training → Regeneration
Aura** 🆕 (the medic), as of **Wave 2** — **Fearless** ✅, **Blast** ✅, **Reliable** ✅ — and as of
**Wave 3** — **Shielded** ✅, **Evasive** ✅, **Artillery** ✅ (all in the real game). As of **Wave 4**,
**Battleborn** ✅ too (Shaken→4+ recover at round start, `main._solo_battleborn_recovery`), leaving
the aura/faction one-offs. Combat lethality changes both sides symmetrically.

## Wave 2 — combat special rules (real game, 2026-07-10)

Ranked by real frequency across the two field-test army books (GF *Battle Brothers* `bb.json` + an AoF
*Royal Legion* book: AP 47/23, Rending 9, Bane 9, Fear 7, Thrust 6, Impact 5, Fast 4, Counter 3, Fearless
6+3), the following combat rules are now automated in the **real game** (`main.gd`) both directions (AI
attacks human AND human attacks AI, including the human-defender save prompts), each backed by a pure,
unit-tested `AiCombatMath` helper and verified verbatim against the GF/AoF Advanced Rules v3.5.1 PDFs:

- **Fearless** (p.13) — failed morale re-rolls once, 4+ passes (`_solo_morale_test`).
- **Surge** (p.14) — +1 hit per unmodified 6, any range; **Furious** (p.14) — +1 hit per unmodified 6 in a
  charging melee (`_solo_hits`).
- **Rending** (p.14) — unmodified 6-to-hit save at AP(+4) (`_solo_resolve_saves`, a separate save batch).
- **Bane** (p.13) — the defender re-rolls unmodified Defense 6s once (`_solo_save_batch`), completing the
  wave-1 regen-bypass facet.
- **Impact(X)** (p.13) — X charge dice per model, 2+ = a hit, before the normal strikes, skipped if
  fatigued (`_solo_charge_impact`).
- **Thrust** (p.14) — charging melee +1 to hit and AP(+1) (`_solo_thrust_profile` + `thrust_to_hit`).
- **Fear(X)** (p.13) — +X wounds for the who-won-melee check only (both melee comparisons).

Following the wave-1 Blast/Reliable precedent, these are wired into the **real game only** (the SIM's
`_resolve_volley`/`_strike` are untouched), so the **mirror-fairness oracle is byte-identical to before and
needs no re-run**. Sim wiring stays open (⏳). Army-specific rules with no core-PDF definition (Battleborn,
Destructive, Shred, Lacerate's re-roll, Royal-Legion/faction rules) remain logged.

## Wave 3 — target-side modifiers, Counter, Hold-only, terrain-exempt movement (real game, 2026-07-10)

The sweep that closes the core-PDF combat backlog for the real game (same precedent: real game only, SIM
untouched, fairness oracle byte-identical):

- **To-hit modifiers**, composed via the core's `combat::modified_hit_target` (bounded [2,6] — natural 1/6, core
  p.1) on top of Reliable ("Reliable only changes the Quality value, so the roll can still be modified",
  p.14), applied in BOTH directions with the tray showing the modified target and a battle-log line naming
  the reason: **Stealth** (−1, shot >9", core p.14), **Artillery** (+1 shooting >9" / −2 shot at >9", core
  p.13), **Evasive** (−1, any attack — army-book rule, official Army Forge text).
- **Shielded** (+1 Defense, army-book text): folded into every save site both directions — shooting
  (Cover stacks; Blast ignores cover but not Shielded), melee, and Impact saves; prompts show the
  modified threshold.
- **Counter** (core p.13): strike-first as a pre-phase (`_solo_melee_strike_phase` + Counter/non-Counter
  profile filter — no restructure of the await-driven melee was needed), Impact-roll reduction
  (`impact_total_dice`, rulebook example pinned), and the solo activation-order overlay (Counter last in
  section, `_select_ai_unit`).
- **Immobile / Artillery Hold-only** (core p.13): `SoloController.forces_hold` overrides the decision tree
  (still shoots in range, per Artillery's solo overlay p.57).
- **Strider / Flying** movement (core p.13/14 + solo overlay p.57): the real AI's moves skip the
  Difficult-halving (both) and the Dangerous tests (Flying).

**Explicitly out of scope for this release** (kept truthfully in the un-automated log): Caster/spells,
Mend, Indirect (damage facets), Artillery's deploy-high placement, Aircraft, Limited (per-weapon ammo
state), Takedown's snipe-damage facet, Defense(+X) and all army-specific non-core rules (Battleborn,
Destructive, Shred, Lacerate's re-roll, faction rules). After Wave 3 no core-PDF rule that is both common
in the field armies and additive-implementable remains un-automated in the real game.

## Final package — rule-true, glass-clear AI movement (real game, 2026-07-10)

The maintainer's five field-feedback guarantees, each verified against GF Advanced Rules v3.5.1
(General Movement p.7, difficult terrain p.11, dangerous p.12, consolidation p.9; AoF identical):

1. **Base-width swept corridor** — every AI model's move draws a stadium-shaped corridor exactly one
   base-width wide (outer base edges as bright lines, translucent fill, semicircle caps), fading after
   the move (`main._solo_spawn_move_corridor`). Oval bases sweep their circumscribed (long-axis) circle.
2. **Hard no-clip** — the planner inflates walls by the moving base's radius (+0.1" epsilon) and routes
   difficult/impassable cells AROUND (solo overlay p.57: AI units "must always move around" difficult
   terrain) via base-aware `MovementPlanner` opts (clearance / zones / avoid_cells — all opt-in; the SIM
   passes none and stays byte-identical). **Consistency fix:** difficult terrain is a **6" CAP** on the
   whole move (p.11: "may not move more than 6” for that movement") — the former ×0.5 halving matched
   the rule only for a 12" band. The cap now triggers off the ACTUAL planned polyline (goes around at
   the full band when possible; capped + re-planned through when the destination lies inside), and
   Dangerous tests count models whose actual route crossed (p.12).
3. **Distance truth** — budgets come from `movement_range_controller.move_bands_for_props` (single
   source, incl. Fast/Slow); each model's polyline arc is measured and trimmed to the granted budget
   (p.7: "no part of their bases move further than the total movement distance"), and a corridor label
   shows `actual" / budget"`.
4. **Followable pacing** — models GLIDE along their corridors (teleporting removed); the Fast-AI toggle
   accelerates the glide by 1/PACE_FAST_SCALE instead of skipping it.
5. **1" unit separation** — EVERY other unit's models (friendly AND enemy — p.7: "Models may never be
   within 1” of models from OTHER UNITS, unless they are taking a Charge action, and may never move
   through other models or units (friendly or enemy), even if they are taking a Charge action") become
   no-go circles (base radius + 1" + the mover's radius); only the moving unit's own models are exempt.
   Paths neither cross nor end inside a zone. On a Charge, the exception applies ONLY toward the charge
   TARGET, whose models become BODY-ONLY obstacles (both radii, no 1" buffer): the charge ends at base
   contact but can never move THROUGH a model, and all other units keep their full zones.
   **Post-melee separation** (p.9): "the charging unit must move back by 1” (if possible)" — the AI
   charger backs off automatically (visible corridor); when the PLAYER charged, the rule is surfaced as
   a battle-log reminder (the automation never moves the player's models).

**Shared distance module**: the zone radii derive from `scripts/separation_checker.gd`
(feat/proximity-hint `9f1f1c1`, taken verbatim with its 26-case test suite): `shape_for_model` →
`bounding_radius()` is the single base-size truth (round exact; oval/rect circumscribed — the planner's
circle zones are conservative for elongated bases, flagged). API gap noted for the coordinator: none —
bounding_radius + the constants covered the planner's needs; `edge_distance` itself would only be needed
for a future non-circular zone shape.

**Flagged, not guessed** (documented gaps): regiments keep the rigid tray slide (not obstacle-planned);
oval/rect bases sweep their circumscribed circle in zones and corridors (conservative, never permissive).
(The winner's "may move by up to 3”" consolidation, formerly flagged here, is automated since field-test
round 7 — see the round-7 section at the end of this document.)

## Capstone — rule inventory, EV decisions, developer mode (real game, 2026-07-10)

- **Army rule inventory at handoff**: designating an AI army battle-logs every special rule it carries,
  classified RESOLVED (derived from `main.gd SOLO_MODELED_RULES` — no second hand-maintained list),
  marked *decision-aware* (`SOLO_DECISION_RULES`: overlays, Hold/activation-order/movement rules and
  every EV input) or NOT AUTOMATED (which keeps flowing through the once-per-session manual notes).
  Pure classifier: `SoloController.classify_rule_inventory` (prefix-matched, occurrence counts).
- **The EV metric** (`scripts/solo/ai_ev.gd`): expected wounds computed from the SAME `AiCombatMath`
  helpers as the dice resolution — one math, no second truth. Fills exactly the undefined points:
  (a) the archetype "better than" (Solo v3.5.0 p.1: `AiEv.classify` vs a documented neutral reference
  defender; the SIM keeps the frozen `AiArchetype.classify`, its fairness oracle untouched), and
  (b) GENUINE ties in the official targeting keys — distances compare in 1" bands (tabletop measuring
  precision, a documented convention), and a tie is ranked by EV instead of the rules' die roll (the
  shipped hybrid policy). AP/Blast/Deadly/Reliable/Rending/Bane/Relentless/Surge/Furious/Thrust/Impact/
  Stealth/Evasive/Shielded/Cover/Regeneration flow through automatically; the charge tie-break score
  weighs Furious/Thrust/Impact in, the defender's Counter down (strike-first attrition + Impact
  reduction) and halves the taken-wounds weight for a Fearless attacker (p.13 morale re-roll —
  advisory heuristic, tie-breaks only). Deterministic: probabilities, never dice.
- **Developer mode** ("AI reasoning in the log" toggle beside "Fast AI (short pauses)", default off): every AI decision builds
  a STRUCTURED record at decision time (`SoloController.decision_log`, ring-capped at 200 — kind/unit/
  rule-citation/candidates-with-EV/chosen/why/data) covering deployment spots, the D6-section activation
  pick (Shaken/Counter ordering), the tree action (incl. Hold-overlay overrides), target selection with
  all candidate EVs, the move (band/difficult-cap/actual arc) and post-melee separation. Rendering
  (`SoloController.render_decision`) happens ONLY while the toggle is on — off costs no string
  formatting. The records are the introspection foundation for future smarter AI.

Example rendered lane (dev toggle on):

```
AI [pick] HDF Storm Troopers — rule: Solo v3.5.0: D6 section roll, random eligible; … — chose HDF Storm Troopers — (section roll) — [west=2, east=1, rolled_west=true, eligible=3]
AI [action] HDF Storm Troopers — rule: Solo v3.5.0 decision tree (archetype branch; EV fills the p.1 'better than') — chose advances — (decision tree) — [arch=1, objective=true, …]
AI [target] HDF Storm Troopers — rule: Solo v3.5.0 p.2: nearest/not-activated/open + weapon overlay — options: Squad B EV 2.40, Squad A EV 1.10 — chose Squad B — (ev tie-break) — [overlay=1, weapon=Heavy Rifle, considered=2]
AI [move] HDF Storm Troopers — rule: GF v3.5.1 p.7 move bands; p.11 difficult 6" cap; … — (around difficult) — [band_in=6.0, budget_in=6.0, arc_in=5.8, dangerous_models=0]
```

## Real-game visibility of the gaps

The REAL game now mirrors the sim's unknown-rule logging (2026-07-10): the first time a unit acts in solo
combat, every combat-relevant special rule the automation does not model is noted ONCE per session in the
battle log ("Note: \"Fearless\" is not automated in solo — apply it manually"). The modeled list is
derived per game system from the mechanics maps (`RulesRegistry.modeled_tokens`); `main.gd
SOLO_MODELED_RULES` is the fallback.

## Fairness (mandatory re-run — combat change)

Mirror oracle, Battle Brothers vs itself, symmetric terrain, no walls:

- 1000 games (seeds 1000–1999): **P0 45.2% / P1 53.8% / 1.0% draw** — inside 55/45.
- 2000 games (seeds 1000–2999): **P0 47.0% / P1 51.6% / 1.4% draw** — the 1000-game figure was partly
  seed-range variance; the wider sample settles near the known residual lean.

All changes are reflection-symmetric, so the mirror stays fair; combat is simply **less lethal / more
objective-decided** now (2" melee + Regeneration → ~67% of games decided on objectives). No tuning applied.

## Field-test round 2 — seven fixes (real game, 2026-07-10)

The maintainer's second field test surfaced seven issues; each is fixed in the solo layer (SIM untouched,
fairness oracle byte-identical) and cited against the PDFs:

1. **Slow ignored** (GF/AoF v3.5.1 p.13 — Slow: "-2" Advance, -4" Rush/Charge"): the AI band computation
   fell back to a hardcoded 6"/12" whenever no `MovementRangeController` was injected (e.g. the field
   harness), silently dropping Fast/Slow. Now the AI reads bands from the SAME source as the human's reach
   rings — `SoloController.move_bands_for_unit` → `bands_for_model` (aura/base-aware) or the STATIC
   `MovementRangeController.move_bands_for_props` (Fast/Slow-aware) — never a hardcoded default. A Slow unit
   advances ≤ 4". (`move_bands_for_props` and its helpers are now `static`.)
3. **Deployment inside blocking terrain** (deployment placement): the last-resort "must deploy" fallback
   bypassed the terrain check; it now relaxes only the 1" spacing while STILL rejecting blocking/impassable
   terrain, and the footprint check samples the unit's diagonal corners (not just cardinals). Blocking
   terrain is rejected for the whole footprint; the section-centre placement is a true last resort only when
   no legal cell exists anywhere.
5. **Ambush = deployment, not activation** (GF/AoF v3.5.1 p.13 — "May be set aside before deployment. At
   the start of any round after the first, may be deployed anywhere over 9" away from enemy units … Units
   that deploy via Ambush can't seize or contest objectives on the round they deploy."): reserve units are
   now flagged off-table and are NOT activatable while held (they used to be eligible in round 1); arriving
   clears the flag WITHOUT marking the unit activated (it may still act that round) and stamps the arrival
   round so `seize_objectives` skips it for objective seize/contest that round. Arrival is retried at the
   start of ANY round after the first (not only round 2). Arrival stays > 9" from enemies.
6. **Forest cover** (GF/AoF v3.5.1 p.11 — "If the majority of models in a unit are fully inside a piece of
   cover terrain … they get +1 to Defense rolls when blocking hits from shooting attacks."; Forests =
   Difficult + Cover): the damage resolution already applied cover both directions via
   `combat::covered_defense` (then `AiCombatMath.covered_defense`) + `_solo_majority_in_cover` (Forests/Ruins via `TerrainRules.gives_cover`,
   which is the cover — not the LOS — classifier). The remaining gap was the EV: `nearest_human_unit`'s
   tie-break passed a constant `false`. It now reads real terrain via `SoloController.majority_in_cover`, so
   the EV devalues a defender whose majority sits in woods/ruins.

(Findings 2 movement-gather, 4 ambush pacing and 7 activation choreography are presentation/planner fixes
without rule-coverage claims; see the commit series and `docs/archive/SOLO_AI_PLAN.md`.)

## Wave 4 — army-book weapon/unit rules IMPLEMENTED (real game, 2026-07-10)

Every special rule across the three field books is now mechanically applied, not just inventoried
(the maintainer's directive: "ALL rules the unit has … the AI must notice AND apply"). Source of truth is
the official Army Forge rule TEXT embedded in each book's `specialRules` (the wave-3 precedent); core-PDF
rules are verified against the PDFs. Same discipline as waves 1–3 — a pure `AiCombatMath`/profile helper,
both combat directions, human prompts show the modified values, the EV picks it up, a unit test + citation.

| Rule (source) | Effect (official AF text) | Where | Test |
|---|---|---|---|
| **Destructive** (weapon; Robot Legions, Mummified) | "On unmodified results of 6 to hit, those hits get AP(+4)." (= Rending's AP(+4), but NO Regeneration bypass) | `AiShooting._profile` flag → `main._solo_resolve_saves` AP(+4)-on-6 sub-batch (shared `rending_ap_hits`); `AiEv.profile_ev` | `test_destructive_flag_is_parsed_onto_the_profile`, `test_destructive_raises_ev_like_rending_via_ap4_on_sixes` |
| **Self-Repair** (unit; Robot Legions) | A unit where all models have this rule rolls one die per wound taken; each 6+ ignores that wound (Regeneration-family, 6+, all models) | `main._solo_regen_target`/`_solo_apply_regeneration`; `AiEv._regen_target`/`profile_ev`/`impact_ev` | `test_self_repair_regen_target_is_six_and_devalues_shooting` |
| **Battleborn** (unit; Battle Brothers) | "If a unit where all models have this rule is Shaken at the beginning of the round, roll one die. On a 4+, it stops being Shaken." | `AiCombatMath.battleborn_recovers`; `main._solo_battleborn_recovery` (round start, AI rolls, human reminded) | `test_battleborn_recovers_on_4plus` |
| **Unpredictable Fighter** (unit; Mummified) | "When in melee, roll one die … on a 1-3 they get AP(+1), and on a 4-6 they get +1 to hit rolls instead." | the rules core's melee resolution (`core/nml-core/src/dice.rs`, one roll per melee, both directions; the table helper `AiCombatMath.unpredictable_fighter_effect` is deleted) | the core's melee tests |
| **Royal Legion** (unit; Mummified) | "This model gets +4" range when shooting and moves +2" when using Charge actions." | +4" range: `SoloController.shooting_range_bonus` → AI shoot decision + reach, human validate + preview. +2" Charge: `MovementRangeController.move_bands_for_props` (Rush/Charge band) | `test_royal_legion_shooting_range_bonus`, `test_move_bands_royal_legion_charge_bonus_only` |

**Left un-automated (justified, one sentence each):**

- **Caster(X)** (Mummified) — grants spell tokens to cast random spells; the solo automation has no
  spell/magic subsystem, so casting stays a manual, once-per-session-logged action.
- **Unique** (Robot Legions, Mummified) — a list-building constraint ("may only be taken once per army"),
  not an in-game combat/AI rule, so there is nothing to apply at play time.

### Per-army rule coverage (distinct rule types), before → after wave 4

| Book | Before | After | Remainder |
|---|---|---|---|
| **Battle Brothers** | 5/6 (Battleborn missing) | **6/6 = 100%** | — |
| **Robot Legions** | 8/10 (Self-Repair, Destructive missing; Slow buggy) | **10/10 = 100%** | — |
| **Mummified Undead** | 11/16 | **14/16 — 100% of combat/AI rules** | Caster (spells) + Unique (list-building) — neither a play-time combat rule |

The inventory reclassifies these automatically because `SOLO_MODELED_RULES` is derived, not hand-listed;
the once-per-session un-automated log now only flags Caster/Unique (and truly unknown army rules).

## Fairness (wave-4 + round-2 fixes)

All engine-behaviour changes live in the solo layers / the planner's opt-in `opts` path; the SIM passes no
opts and calls `plan_unit_step` only in walled scenarios (the mirror oracle is wall-free), so `SoloSim` and
the mirror-fairness oracle are byte-identical to before — no re-run required (same precedent as waves 1–3).

## Field-test round 3 — eleven fixes (real game, 2026-07-12)

The maintainer's third field test surfaced eleven issues. Each is fixed in the solo layer (`SoloSim`
untouched — the mirror-fairness oracle stays byte-identical, no re-run), verified against the PDFs, and
pinned with a gdUnit test.

1. **Deployment placed model bases in terrain** — the footprint check sampled a coarse circle of 8 points,
   and the footprint radius reached only to model CENTRES. The check now samples the EXACT per-model grid
   the drop builds (`SoloController._deploy_footprint_offsets`, mirroring `_place_unit_at`) and inflates each
   model by its real base radius (`SeparationChecker` shape truth), so EVERY base — not just the centre —
   must clear blocking terrain (`AiDeployment._blocked_at` footprint path). Test:
   `test_blocked_at_checks_every_model_of_a_footprint`, `test_best_spot_rejects_footprint_corner_in_blocking_terrain`.
2 & 6 & 11. **Line of sight is now GEOMETRIC and PER MODEL** (GF/AoF v3.5.1 p.5 "Models can't see through
   solid obstacles, including the perimeter of other units (friendly or enemy), but they can always see
   through friendly models from their own unit."; p.8 "Who Can Shoot" is per model). The AI's shooting
   target selection AND resolution AND the human's `n/m sight` display all run one truth,
   `main._solo_true_los_callable`, which blocks a shooter-model→target-model line on (a) blocking terrain
   zones (grid), (b) **wall segments** (`get_wall_segments_world`, previously ignored — the cause of the AI
   shooting through the central ruins/walls, finding 2), and (c) **any other unit's base** (`LosRules.units_block_line` then — today volumetric blocker cylinders,
   `main._solo_los_blockers` + `VolumetricLos`; the unit-as-blocker engine, previously unwired — finding 11), excluding only the shooter's and target's
   own units. The AI *decision* now uses this same per-model check (`SoloController.unit_los_checker`),
   replacing the coarse unit-centre line that both let it shoot with no line (finding 2) and held it from
   firing when its models had a clear line (finding 6). Tests: the existing
   `test_sighted_models_gates_per_model_behind_a_blocker` (per-model gate) + `unit_los_blocker_test.gd` (the
   geometry; since ported into `volumetric_los_test.gd`).
3 & 4b. **Ambush reserve units are truly OFF-TABLE** (GF/AoF v3.5.1 p.13). Round 2 made them ineligible;
   round 3 closes the remaining leaks via one truth, `SoloController.unit_in_reserve`: a reserve unit is
   excluded from activation eligibility (already), from movement/LOS **obstacle** sets, from AI **target**
   selection, and from being a valid human target — and its models are **hidden** on deploy and **revealed**
   only on arrival, so it is never seen, targeted, or perceived as "placed" until its single arrival
   placement (no phantom pre-placement, finding 4b). Test: `test_reserve_units_never_eligible_activate_or_target`.
4. **Planner now costs Dangerous cells** — Dangerous grid cells enter the planner's `avoid_cells` set (like
   Difficult) so the AI routes AROUND them when a clear path of comparable length exists; only Flying ignores
   Dangerous (Strider ignores Difficult but NOT Dangerous — GF/AoF v3.5.1 p.13/p.14), and a destination that
   is itself Dangerous routes straight in (the model then takes its test). `SoloController._terrain_grid_in`
   + `_targets_in_dangerous`. Test: `test_terrain_grid_marks_dangerous_avoid_only_when_requested`.
5. **Human melee flow** (GF/AoF v3.5.1 p.8/p.9). (a) Melee contact is measured **base-to-base** via the
   shared `SeparationChecker` (`SoloController.nearest_melee_gap_in`), replacing the unit-centre distance that
   failed for wide/multi-model units the player had in contact. (b) **Charge snap**: on declaring a Fight
   within `MELEE_ENGAGE_IN` (1"), the whole charging unit rigidly translates so its nearest model lands in
   clean base contact — a rigid translation preserves every relative spacing, so the rest of the unit rides
   forward in coherency (today the core move door's charge snap, `NmlCore.unit_move` `snap_in`; both seats). (c) The
   **bring-in** is cited exactly: the CHARGER's models "move … to get into base contact … maintaining unit
   coherency" (p.8) — handled by the snap; the DEFENDER's separate pull-in ("all models from the target unit
   that are not in base contact … must move by up to 3” to get into base contact … maintaining unit
   coherency", p.9) is surfaced as a battle-log reminder (the automation never moves the opponent's models on
   the player's behalf). Who then strikes is unchanged: models within 2" (p.9). Test:
   `test_nearest_melee_gap_and_charge_snap`. (The 1"-proximity visualizer has since landed on main as
   `scripts/separation_visualizer.gd`.)
7. **Dangerous-terrain damage no longer stops shooting** (GF/AoF v3.5.1 p.12: a dangerous test neither
   consumes the activation nor prevents shooting; only a dead model is removed). The premature morale test
   was moved OUT of the dangerous step and DEFERRED to the END of the activation (`_solo_activate_one_ai`),
   after the unit has acted — so a surviving unit still shoots this turn. A CHARGE is excluded (units in
   melee use the melee wound-comparison instead — p.9).
8. **Shaken auto-fails a repeat morale test** (GF/AoF v3.5.1 p.10: "Shaken units … always fail morale
   tests"). `_solo_morale_test` now skips the Quality roll when the unit is already Shaken and applies the
   forced fail (`AiCombatMath.morale_result_shaken`): Rout at half or less, otherwise it stays Shaken (a
   Fearless re-roll can still save it — p.13). Test: `test_morale_result_shaken_auto_fails`.
9. **Reliable applied on the MELEE strike path** — the strike phase composed the to-hit from the raw
   Quality, silently dropping a melee weapon's Reliable (2+); it now sets the base Quality via
   `AiCombatMath.reliable_quality` first, exactly as both shooting paths do, then composes Thrust / Evasive /
   fatigue on top ("Reliable only changes the Quality value", p.14). Test:
   `test_reliable_sets_melee_to_hit_to_two_plus`.
10. **Overlapping Dangerous + Difficult** — the Dangerous test and the Difficult 6"-cap are evaluated
    **independently** on the actual planned route, so a path that enters difficult terrain (6" cap applies)
    AND crosses dangerous terrain still counts the dangerous crossing (`_count_dangerous_trails` runs after
    any difficult re-plan). Test: `test_route_reports_difficult_and_dangerous_independently`.
    *Honest limitation:* the shared terrain grid stores ONE `TerrainType` per 3" cell, so a **single** cell
    cannot be authored as both Difficult and Dangerous — overlapping effects must be authored as adjacent
    cells (which the route logic then handles). A per-cell multi-class terrain layer is a separate
    `terrain_overlay` change, out of scope here.

**Fairness:** every change lives in the solo game layer (`main.gd`, `SoloController`, `AiCombatMath`
additions, `AiDeployment`); `SoloSim` and the SIM's `plan_unit_step`/`_terrain_grid_in` paths are untouched,
so the mirror-fairness oracle is byte-identical — no re-run required (same precedent as waves 1–4).

## Field-test round 4 — eight findings (real game, 2026-07-12)

The maintainer's fourth field test (build `0e5fecd`) surfaced eight findings; several round-3 fixes did not
hold. Each is fixed below in the solo/game layer (`SoloSim` untouched — the mirror-fairness oracle stays
byte-identical, no re-run) and cited against the PDFs. (Pathfinding QUALITY, finding 2, is a separate
research-informed package and is not reworked here.)

1. **Deployment STILL placed bases in Blocking/Dangerous terrain.** Root cause: the round-3 footprint check
   was sound, but the "must-deploy" LAST RESORT (`SoloController.deploy_army`) still dumped the unit blindly
   at the SECTION CENTRE with no terrain check — and when a ruin sat at the section centre the whole unit
   landed inside it. The last resort now calls `AiDeployment.least_blocked_spot`, which scans the zone and
   returns the spot whose footprint has the FEWEST model bases in blocking/dangerous terrain (tie-broken
   toward the nearest objective) — so a unit lands on the clearest available ground (usually still fully
   legal), never on top of a wall when clear ground is one cell over. `blocked_normal` continues to reject
   RUINS/CONTAINER/FOREST/DANGEROUS and the wall physics-probe for the whole footprint. Tests:
   `test_least_blocked_spot_prefers_clear_ground_over_blocking`, `test_least_blocked_spot_always_returns_a_finite_spot`.
   (Later: the rules core deploys the AI's units; `AiDeployment.least_blocked_spot` and these two tests are deleted.)
4. **AI moves ended out of coherency** (GF/AoF v3.5.1 p.7 unit coherency). The planner's best-effort
   coherency ease could leave a unit incoherent. Every non-charge AI move now ENDS coherent by construction:
   `MovementPlanner.shorten_to_coherent` blends the planned formation back toward the (coherent) start just
   enough to restore the 1"/9" chain (blend 0 = no move is always coherent, so the bisection always returns a
   coherent result — "or as close as possible"). A Charge is exempt (it must reach base contact). Applied in
   the game-only `SoloController._plan_positions`; `SoloSim` never calls it. Tests:
   `test_shorten_to_coherent_restores_a_broken_chain`, `test_shorten_to_coherent_no_op_when_already_coherent`.
5. **Ruins block MOVEMENT but must NOT block LINE OF SIGHT; ruins give COVER.** Per the v3.5.1 terrain
   guidelines: *"Buildings - Impassable + Blocking"*, *"Forests - Difficult + Cover + see into/out, not
   through"*, *"Ruins - Cover + Dangerous when using rush/charge"* — ruins are Cover and SEE-THROUGH, only
   Buildings/Containers (and Forests, through them) block sight. Two round-3 regressions removed: (a)
   `terrain_overlay.terrain_blocks_los` no longer lists RUINS (they are Ground height, see-through), so both
   the AI's and the human's per-model LOS see through ruins; (b) `main._solo_true_los_callable` no longer
   treats ruin WALL SEGMENTS as sight blockers (they remain impassable to MOVEMENT via the planner's wall
   set). Cover was already correct in both directions and the EV (`_solo_majority_in_cover` /
   `SoloController.majority_in_cover` → `TerrainRules.gives_cover(RUINS)`), so ruins still confer +1 Defense.
   **Intentional divergence:** this is a `terrain_overlay` (game) change only; `TerrainRules.blocks_los` (the
   SIM's shared classifier) still counts RUINS as a blocker — left untouched per "SIM untouched", and the sim
   stays fair because both mirror armies use the same classifier. *Superseded (maintainer correction):
   ruins are AREA terrain — see into/out, not through; both classifiers list RUINS again and sight is
   volumetric (`VolumetricLos`).* Tests today: `terrain_overlay_test.test_ruins_are_area_terrain_blockers`,
   `terrain_rules_test.test_twin_area_terrain_keeps_see_in_out_not_through`.
6. **Models moved onto each other, even within their own unit** (GF/AoF v3.5.1 p.7: "may never move through
   other models or units, friendly or enemy"). The planner steered/eased in point space with no base-overlap
   notion. `MovementPlanner.separate_overlaps` now pushes any two of the unit's OWN bases that overlap apart
   along their centre line (split evenly, each half wall/zone-checked) until the edge gap is ≥ 0, using the
   real `SeparationChecker` base radii. Applied last in the game-only `_plan_positions` (after the coherency
   shorten, so the tiny nudge — ≤ a base radius, well under the 1" link — is the final word). `SoloSim`
   (dimensionless points) never calls it. Tests: `test_separate_overlaps_pushes_own_bases_apart`,
   `test_separate_overlaps_no_op_when_clear`, `test_separate_overlaps_splits_coincident_centres`.
7. **Two AI activations back-to-back across a round boundary** (GF/AoF v3.5.1, Rounds/Turns/Activations: *"On
   each new round the player that finished activating first on the last round gets to activate first."*). The
   solo round opener was chosen by ROUND PARITY (`current_round % 2`), which ignored who actually took the
   last activation — so the AI could take a round's LAST activation and then the next round's FIRST. The
   opener is now the side that did NOT take the last activation (`SoloController.ai_opens_next_round`, tracked
   by `main._solo_ai_took_last_activation`); if that side is wiped, the other opens. Tests:
   `test_ai_opens_next_round_never_back_to_back`, `test_ai_opens_next_round_falls_through_when_opener_is_wiped`.
8. **A legitimate charge resolved as one-sided — the charger's attacks never rolled** (GF/AoF v3.5.1 p.9
   "Who Can Strike"; Solo p.57 "melee: … always strike back"). Root cause: the charger (a walker) had NO
   melee-weapon PROFILE — a unit whose weapons are all ranged yields `AiShooting.melee_profiles == []`, so the
   strike loop produced no lines and looked skipped (the defender, which had a melee weapon, struck back). The
   `striking_models` 2" reach is symmetric between charger and defender, ruling out a reach/scaling
   asymmetry — the discriminator is the missing melee weapon. `main._solo_melee_strike_phase` now logs
   *"X has no melee weapons in reach — no strikes"* on the FULL strike phase, so a fight always shows both
   sides' resolution (a shooting-only unit legitimately makes no melee attacks). Tests:
   `test_melee_profiles_empty_for_shooting_only_unit`, `test_striking_models_is_symmetric_for_two_bases_in_contact`.
3. **Battle-log EXPORT (new feature).** An `Export` button in the Battle Log panel (and the **F8** hotkey)
   writes the full log to `user://battle_log_<timestamp>.txt` and prints/echoes the resolved ABSOLUTE path.
   When the dev "AI reasoning" toggle is on, the AI decision records are already interleaved into the log and
   any still-buffered records are appended as a trailing `--- AI decision records ---` section (the
   diagnostic gold). `BattleLog.export_text` / `export_to_file`; wired via the panel's `export_requested`
   signal to `main._on_battle_log_export`. Tests: `test_export_text_formats_entries_and_decision_records`,
   `test_export_text_without_records_omits_that_section`, `test_export_to_file_writes_and_returns_absolute_path`.

**Fairness:** every change lives in the game/solo layer (`main.gd`, `SoloController._plan_positions` +
`deploy_army`, `MovementPlanner` game-only helpers, `AiDeployment`, `terrain_overlay` LOS, `BattleLog`);
`SoloSim`, `TerrainRules`, and the SIM's `plan_unit_step`/`_terrain_grid_in` paths are untouched, so the
mirror-fairness oracle is byte-identical — no re-run required (same precedent as waves 1–4 and rounds 2–3).


## Field-test round 5 — three self-play findings (AI-vs-AI, 2026-07-12)

A data-driven AI-vs-AI self-play run (build `a7e4054`) surfaced three findings. All fixes live in the
game/solo layer (`SoloController`, `main.gd`); `SoloSim` and every shared pure module (`AiDecision`,
`AiEv`, `MoveIntent`, `MovementPlanner`) are UNTOUCHED, so the mirror-fairness oracle is byte-identical —
no re-run required.

1. **The AI never SEIZED an objective — games stalled 0-0-3.** The decision/movement toward objectives was
   correct (a reachable marker is reached, centre on the marker; proven by the pre-existing
   `test_ai_rushes_toward_an_uncontrolled_objective_over_the_enemy`), but the objective-selection ignored the
   official **"Controlling Objectives"** rule (Solo & Co-Op v3.5.0 p.2: *"objectives count as under the AI's
   control if the AI already controls them, or if more non-shaken AI units than enemy units are within 3" of
   it"*). `_nearest_uncontrolled_objective` checked ONLY the persistent round-end owner, so once an AI unit
   reached the contested centre marker, no other AI unit ever treated it as held — every unit piled onto the
   same contested marker, it went neutral (contested) at round end, and no unit peeled off to hold an open
   flank. Fix: `_nearest_uncontrolled_objective` now (a) skips a marker the AI controls by the 3"-majority
   rule — counted per UNIT, excluding the deciding unit so a lone holder never abandons its own marker — and
   (b) prefers a **holdable** marker (no enemy within 3", so it can be seized and kept) over a contested one,
   then the nearest. This makes units DISTRIBUTE across the mission instead of dog-piling one contested spot.
   The 3"-majority skip is the letter of the rule; the holdable-first ordering is a documented refinement
   (the letter — "nearest uncontrolled" — never distributes). Instrumentation added so the effect is
   measurable from the decision records: the `action` record now carries `obj_dist_in`, a per-activation
   `seize_check` record carries the unit's `obj_gap_after_in` (nearest model → nearest marker) and
   `in_seize_range`, and the round-end flip emits a `seize` record. The move narration now says "→ an
   objective" instead of the enemy's name when the unit heads for a marker. Tests:
   `test_ai_moves_into_seize_range_of_open_marker_and_seizes`,
   `test_decision_prefers_a_holdable_open_marker_over_a_contested_one`,
   `test_ai_peels_off_a_marker_another_ai_unit_already_holds`.
2. **A shooting-target EV rendered negative** (`Battle Brothers EV -1.11`). The target tie-break uses the
   charge matchup score (`AiEv.charge_score`) for melee-capable units — a NET dealt-minus-taken utility that
   can dip below zero for an unfavourable matchup. It is only ever a ranking key (the negative option is
   correctly never chosen), but surfacing a negative "expected wounds" in the dev log is misleading. The
   recorded/rendered candidate EV is now floored at 0 (`nearest_human_unit`'s record + `render_decision` as
   the final display guard); the raw score still drives the ranking, so selection — and the EV rule-sensitivity
   tests (`ai_ev_test`) — are unchanged. Test: `test_render_decision_floors_negative_target_ev`.
3. **A charge within the band fell short of base contact** (band 12", used ~8.4", short ~2.2"). The charge
   aimed the rigid move at the enemy CENTRE and capped it at the Rush band; for a wide/offset unit that closed
   the centre gap but left the nearest bases short, and the melee gate (`MELEE_ENGAGE_IN` = 1") then ruled the
   charge short. Fix (GF/AoF v3.5.1 p.8 *"Charging models must move … to get into base contact with an enemy
   model"*): the charge decision now gates on the REAL base-to-base gap (`nearest_melee_gap_in`) rather than
   the coarse centre-to-centre distance (never declare a charge whose true gap exceeds the band), and
   `_charge_move` measures the gap and the nearest-pair direction (the same `SeparationChecker` geometry as
   `snap_charge`, factored into a shared `nearest_charge_vector`) and rigid-moves exactly that far along that
   line, capped at the band — so the nearest models land in contact. Tests:
   `test_charge_within_band_reaches_base_contact`, `test_target_beyond_charge_band_is_not_charged`.

## Field-test findings — AI movement, placement & activation hardening (real game)

A Windows build of the solo stack surfaced seven behaviour findings. All are in the **real-game controller
path** (`solo_controller.gd` / `main.gd`); the headless **SIM (`solo_sim.gd`) and `MovementPlanner` are
byte-identical** (the mirror-fairness oracle is untouched — the controller path adds its guarantees on top,
gated so the sim never runs them). Every rule cites the official rulebook PDFs (GF/AoF Advanced Rules
v3.5.1; Solo & Co-Op v3.5.0). Self-play audit (2 fixed seeds, the real board + real armies) before → after:

| Audit class (self-play) | Before (s424242 / s777) | After |
|---|---|---|
| `coherency_broken` | 12 / 12 | **0 / 0** |
| `base_overlap_inter_unit` | 2 / 2 | **0 / 0** |
| `base_overlap_intra_unit` | 0 / 4 | **0 / 0** |
| `model_in_impassable_terrain` | 1 / 0 | **0 / 0** |
| `model_in_dangerous_terrain` | 0 / 0 | **0 / 0** |
| `shoot_without_centre_los` | 1 / 0 | **0 / 0** |
| **total violations** | **17 / 18** | **0 / 0** |

1. **Movement "looks strange" + show the distance.** Route evidence (per-move `arc_in` vs `band_in` dumped
   from self-play): the Theta*/funnel route is already taut — `arc` never exceeds the granted band and equals
   it only when routing *around* terrain, i.e. no zig-zag and no over-budget truncation. So the "seltsam"
   look was NOT the route geometry; it was the concrete causes fixed below — the end-state-leaking
   presentation (finding 2), broken coherency (finding 6) and stacking (finding 3). **Multi-candidate routing
   was therefore NOT adopted** (it would not measurably improve an already-taut, within-band route);
   the concrete causes were fixed instead. The corridor **distance label** (`"9.4\" / 12\""`) was verified to
   spawn for every move that produces a planned path (auto-fades, no leak) and is now computed from the
   pre-gate route arc so it stays the truthful planned distance.
2. **Presentation order (end state appeared first).** The controller applies + broadcasts the final model
   positions immediately (state authority + MP), so the nodes showed the END. Fix (`main._solo_present_move_start`
   via the pure `SoloController.presentation_start_positions`): the model nodes are returned to their route
   START *before* the camera focus + announce beat, so the choreography reads (1) highlight the unit at its
   start → (2) show the planned corridors while it is still there → (3) glide. Test:
   `test_presentation_start_positions_returns_route_starts`.
3. **Models stacked (AI placement) — the HARD no-overlap gate.** A ported, escape-scan-guaranteed
   `SeparationResolver.resolve_overlaps` (shared `separation_checker` base geometry) runs after the formation
   solver: every base is pushed off EVERY other base — same unit, other units, enemies (GF/AoF v3.5.1 p.7
   "may never move through other models or units"). Applied to every AI **move** (per-model, terrain-aware)
   AND at **deploy** (`_resolve_deploy_overlaps` — internal grid packing separated to contact, then the whole
   unit rigid-shifted off other units so it never spreads out of coherency). Invariant achieved: **zero
   overlapping bases** after every AI move/deploy (both seeds). Tests: `separation_resolver_test.gd`.
4. **Unplaced Ambush units must NOT demand activation.** Reserves are already excluded from activation
   eligibility (`is_eligible` / `eligible_units_for`) and the alternation counts; the residual path
   (`_enemy_in_way` counting an off-table reserve as blocking the AI's route to an objective) was fixed —
   an Ambush-reserve unit blocks no path (it is off-table).
5. **The human's Ambush units — the game must ASK.** The human's Ambush-rule units are now set aside into
   reserve at deployment (`set_aside_human_ambush`, symmetric to the AI, p.13 "May be set aside before
   deployment"). At the start of any round ≥ 2 the game **prompts** the human (`_solo_prompt_human_ambush`
   then; today the sides alternate arrivals one unit at a time, `_solo_alternate_ambush_arrivals` /
   `_solo_ambush_human_turn`, p.13) to deploy them via guided placement (>9" from enemies, near an objective, terrain-legal — the same legal
   core as the AI arrival) or keep waiting; the AI's world-model already counts them as existing-but-off-table
   everywhere. Tests: `test_should_prompt_human_ambush_*`, `test_set_aside_human_ambush_*`.
6. **AI broke coherency — the HARD coherency gate.** If, after the terrain + overlap passes, the unit is not
   coherent (measured with the audit's own `CoherencyChecker` thresholds — 1" links, single chain, ≤ 9"/6"
   spread), the whole move is shortened back along its taut line toward the coherent START (bisection) until
   coherency holds (GF/AoF v3.5.1 p.7 "or as close as possible"). The shorten is overlap- AND terrain-aware,
   so pulling back never re-introduces a stack or a terrain rest. Composed order per move: terrain → overlap →
   coherency-shorten, applied AFTER the distance-truth trim (so the trim can never cut a shortened endpoint).
   Self-play `coherency_broken`: **12 → 0** (both seeds).
7. **AI activated two units back-to-back with initiative.** Root cause: `_solo_pending_replies` (owed AI
   replies) was a member that could carry an UNDELIVERABLE reply across the round boundary (the human took a
   round's last activation while the AI was already exhausted); the opener's own grant then stacked on top.
   Fix: the fresh-round count is DERIVED (`pending_replies_at_round_start`), never incremented — the opener
   grants exactly one AI activation (one-for-one alternation; a one-sided tail after exhaustion stays legal).
   Tests: `test_pending_replies_at_round_start_is_derived_fresh_not_carried`,
   `test_round_boundary_grants_ai_exactly_one_opener_activation`.

## Field-test round 6 — seven findings, centred on sequential per-model flow movement (real game, 2026-07-13)

The maintainer's sixth field test (build `61c3527`) surfaced seven findings. The centrepiece (#7) is his own
design — SEQUENTIAL PER-MODEL FLOW — which replaces the rigid formation-slot slide for loose AI units. All
fixes live in the game/solo layer (`MovementPlanner` real-game path, `SoloController`, `main.gd`); `SoloSim`
and the SIM's empty-opts `plan_unit_step` path are UNTOUCHED, so the mirror-fairness oracle is byte-identical
(no re-run required — same precedent as waves 1–5). Each rule cites the PDFs (GF/AoF Advanced Rules v3.5.1;
Solo & Co-Op v3.5.0).

### The sequential-flow architecture (finding 7 — the breakthrough)

At a choke point the rigid formation slide drives every model at its own translated slot and they **block each
other** — the formation jams into nonsense. The new placement, in `MovementPlanner.plan_sequential_flow`
(driven from `_plan_unit_step_unified`, the `opts["radii"]` real-game path only):

1. **Order** the unit's models by distance to the DESIGNATED DESTINATION (`centroid + delta`), nearest FIRST,
   ties broken by stable model index — a total order, so it is deterministic regardless of sort stability.
2. **Move them ONE AT A TIME.** Each model plans its OWN taut route to its slot — configuration-space Theta*
   + funnel/string-pull, walls inflated by the base radius (`_cspace_blocked`) — treating the **already-placed**
   models (at their final spots) and the **not-yet-moved** models (at their current spots) as BODY obstacles
   (base contact allowed, no 1" buffer — same unit); other units keep their full 1" no-go zones. The lead
   models vacate forward and the rest FLOW after them through the gap.
3. **Progressive coherency:** each model, once walked, is pulled into a 1" link with the already-placed set
   (`_pull_into_placed`, the neighbour's own body excluded so base contact is reachable) — or as close as a
   clear pull allows. A Charge skips this (it must reach base contact with the enemy).
4. **Safety net:** `solve_formation` (the unified constraint solver — base-separation, coherency,
   unit-spacing, terrain-avoidance projected together) runs on the flow's output; a fully-legal flow is
   returned unchanged (its score short-circuits). The HARD final gate in `_execute_move` (terrain → overlap →
   coherency) remains the last word.
5. **Presentation:** the flow order is written back to `opts["flow_order"]`, `SoloController` reorders
   `last_move_paths` into it, and `main._solo_animate_move` glides each model INDIVIDUALLY in that order
   (corridors + distance label drawn up front, not-yet-moved models waiting at their start; Fast-AI compresses
   the per-model glide). The step-by-step flow is now visible, exactly as the maintainer specified.

   Tests: `test_sequential_flow_threads_a_narrow_gap_that_the_rigid_slide_jams` (a gap the rigid slide jams;
   the flow files all models through, no wall crossed, ends coherent), `…_order_is_nearest_destination_first_
   and_deterministic`, `…_open_field_matches_the_rigid_slide`.

### The other six findings

6. **Edge-not-centre terrain checks.** Every terrain no-rest / containment check in the solo path now tests the
   base's OUTER EDGE (centre + 8 base-edge points at the real base radius — shared `_base_edge_offsets_world`, today `TerrainRules.base_in_terrain`),
   never the centre point alone: the round-5 terrain-out gate (`_world_forbidden` / `_project_out_forbidden_
   world` / `_config_terrain_clear` are now radius-aware) and the difficult/dangerous destination checks
   (`_targets_in_difficult` / `_targets_in_dangerous`). This is the "models half inside containers" cause — a
   base whose centre clears a container but whose edge overlaps it is now rejected. Test:
   `test_world_forbidden_is_edge_aware_for_a_container_the_base_only_touches`.
1. **Deployment placed bases in Blocking terrain (containers).** A container may be a SPAWNED object carrying
   WALL SEGMENTS rather than a terrain-grid cell, so `get_terrain_at_world_position` returns NONE and the tiny
   2 cm physics probe can miss it. The deploy `blocked_normal` / `blocked_flying` (`main._on_solo_deploy_
   pressed`) now ALSO test the container/ruin wall segments (`get_wall_segments_world`, a sample point within
   2 cm of any wall is blocked); combined with `AiDeployment`'s existing base-edge footprint sampling, no base
   edge overlaps a container at deploy. (`AiDeployment._blocked_at` edge sampling is already unit-tested.)
2 & 3. **Advance under-moves AND doesn't shoot.** Root cause was the round-5 coherency gate: the whole-unit
   `_shorten_world_to_legal` bisected the ENTIRE move back toward the start whenever one straggler broke
   coherency, systematically under-moving the unit — and an under-moved advance then ended short of shooting
   range, so it never shot. Fix: with finding 7's progressive coherency the unit usually arrives coherent, and
   when it does not the MINIMAL per-model repair (`_pull_stragglers_coherent_world`) pulls ONLY the stragglers
   into a link, leaving the models that advanced correctly at their full move; the whole-unit shorten remains
   only as a guaranteed-coherent last resort. The shoot-after-advance step was verified intact: `report.can_
   shoot` is measured on the FINAL (post-gate) positions and fires in `_solo_activate_one_ai`. Test:
   `test_pull_stragglers_restores_coherency_without_moving_the_advanced_models`.
4. **Ambush detection (placement + activation).** Both sides' Ambush units are recognised and set aside
   (`deploy_army` / `set_aside_human_ambush`), reserves stay off-table everywhere (`unit_in_reserve` gates
   eligibility, obstacles, targets — reserves are never counted in alternation). The real bug was a RACE: the
   round-2+ AI arrival + human prompt ran off the fire-and-forget `round_advanced` signal, CONCURRENTLY with
   the opener pump, so the AI could open while reserves were still off-table / the human dialog was still open,
   and a just-arrived reserve was miscounted. Fixed by sequencing them into an AWAITED `_solo_round_start`
   called from `_solo_end_round` BEFORE the opener pumps (eligibility read after, so a just-arrived reserve
   counts this round).
5. **Human unit wiped in melee during ITS OWN activation → alternation stuck.** A unit destroyed by a
   strike-back (or dangerous test) can never be marked activated via the radial toggle, so the alternation
   trigger never fired and the AI never got its reply. `_run_human_attack` now AUTO-COMPLETES it
   (`SoloController.human_activation_autocompletes` — destroyed AND not already marked): it counts as the
   human's activation and grants the AI its one alternating reply. A pre-toggled unit is never double-counted.
   Test: `test_human_activation_autocompletes_only_when_destroyed_and_unmarked`. *Since widened:* any
   resolved attack completes the activation, survivor or wiped, unless already marked
   (`SoloController.human_attack_completes_activation`, test `test_human_attack_completes_activation_unless_pretoggled`).

### Self-play audit (real board + real armies, before → after)

Both mirror armies run the identical AI; the geometry audit (the since-retired `tools/solo_selfplay.gd`, harness from
`feat/solo-selfplay-harness`) flags every base overlap, coherency break, and model resting in impassable /
dangerous terrain per activation. Three matches were run (Battle Brothers vs Robot Legions, real board):
s424242 and s2024 on the default board, s777 on an alternate board (layout 13371337).

The strongest before→after is the **head-to-head on seed s2024** (same seed, base `61c3527` vs this branch):

| Class | base `61c3527` (before) | this branch (after) |
|---|---|---|
| `coherency_broken` | **2** (R3, R4) | **0** |
| `base_overlap_intra_unit` | 0 | **0** |

The sequential flow + progressive coherency ELIMINATE the base build's after-move coherency breaks. (An
intermediate build introduced a deploy-side intra-unit stack — the edge-aware terrain-out spreading a compact
grid — caught by this same audit and fixed by re-separating own bases after the deploy terrain-out; the final
branch is 0/0.) Per-seed, after:

| Audit class (self-play) | s424242 (default board) | s777 (alt board) | s2024 (default board) |
|---|---|---|---|
| `coherency_broken` | 0 | 0 | 0 |
| `base_overlap_intra_unit` | 0 | 0 | 0 |
| `model_in_impassable_terrain` | 0 | 0 | 0 |
| `model_in_dangerous_terrain` | 0 | 0 | 0 |
| `base_overlap_inter_unit` | 1 † | 0 | 0 |
| `shoot_without_centre_los` | 0 | 1 ‡ | 0 |
| **total** | **1** | **1** | **0** |

The classes the round-6 rewrite governs — **coherency, intra-unit overlap, impassable- and dangerous-terrain
rests — are 0 across all three seeds**, unchanged from the post-round-5 baseline (which was 0 on these).
The two incidental flags are pre-existing edge cases outside the round-6 scope, not flow regressions:

- **†** A DEEP inter-unit base overlap in a multi-charger MELEE SCRUM (two AI units charged the same enemy from
  both sides; charge_gap was already −1"). This is the charge base-contact path (unchanged by the flow — a
  Charge is exempt from the coherency gate and resolves to contact); the audit itself tolerates enemy charge
  contact up to 0.3" and flags only deeper penetration, which a two-charger scrum can leave. Not a movement
  or coherency regression.
- **‡** The audit's COARSE unit-CENTRE LOS check false-positives; the real AI gates the shot on per-model
  GEOMETRIC LOS (round-3 findings 2/6/11), which legitimately clears it (the audit line is tagged "per-model
  LOS may still clear it"). Not a real rule break.

(The base build `61c3527` — post round-5 — scored 0 on the four governed classes; the physics dice tray makes
combat/positions vary run-to-run, so the two incidental flags are not deterministically reproducible.)

**Fairness:** every change lives in the game/solo layer (`MovementPlanner` real-game `opts["radii"]` path,
`SoloController`, `main.gd`); `SoloSim` and the SIM's empty-opts `plan_unit_step` path are untouched, so the
mirror-fairness oracle is byte-identical — no re-run required (same precedent as waves 1–5 and rounds 2–5).

## AI ARENA — native both-AI mode + graded difficulty (real game, 2026-07-13)

The foundation for the rating ladder: a first-class **both-AI** game mode (BOTH sides are AI, the match runs
unattended to the 4-round scoring end) and **graded DIFFICULTY** as POLICY KNOBS on the SAME deterministic
engine. **Every grade plays 100% legally** — the knobs shape only CLEVERNESS in the discretionary zones the
official rules leave open (the "genuine tie" hybrid-policy points and the objective-vs-fight emphasis), never
what is legal.

### Native both-AI mode

The AI-attack resolution paths (`main._run_ai_shooting` / `_run_ai_melee`) no longer ASSUME the defender is
human — `human_defends` is DERIVED from `_solo_is_ai_unit(target)` at every save / Impact / strike-back site.
When the defender is AI it auto-rolls its saves on the SAME real dice tray and ALWAYS strikes back (Solo &
Co-Op v3.5.0 p.57), with no `ConfirmationDialog`. So an AI-vs-AI game resolves shooting, strike-backs and
morale unattended (the self-play harness's `DialogAutoConfirm` stub becomes unnecessary — the harness is
untouched). The human-vs-AI flow is byte-compatible: `_solo_is_ai_unit` returns false for a human defender, so
every prompt still fires. Mode is set via `main.set_both_ai(enabled, p1_grade, p2_grade, seed)` or the env
vars `NML_BOTH_AI` / `NML_AI_P1` / `NML_AI_P2` / `NML_AI_SEED`; the native driver
`main._solo_run_both_ai_game()` alternates activation between the two sides (OPR one-for-one; opener = the side
that did NOT take the last activation), arrives Ambush reserves both sides at round start, seizes objectives at
round end, and shows the summary. Runnable end-to-end via `tools/arena_match.gd` (imports two armies, autogens
a symmetric board, deploys both sides, runs the graded match).

### The knobs (`scripts/solo/solo_difficulty.gd`)

> **Historical design record.** This section documents the knob machinery in full — four preset
> knob-vectors (Rekrut / Veteran / Kriegsherr / Albtraum) built for a graded arena. The shipped
> game exposes exactly **one** difficulty; every one of those grade names resolves to the same
> single strength, NACHTMAHR, today. Kept as a record of how the knobs work, for whenever
> selectable grades ship.

All in `[0,1]` unless noted; every seeded draw is a PURE hash of explicit integer parts (base seed · acting
side · monotonic activation index · unit-name hash · per-knob salt) — no shared RNG, no `Math.random`-style
nondeterminism. Same seed + same preset ⇒ identical "mistakes".

| Knob | Where it bites (discretionary only) | Effect at lower grades |
|---|---|---|
| **ev_noise** | the EV ranking of a GENUINELY TIED target set (`SoloController.nearest_human_unit` → `_difficulty_target_pick`) | takes the 2nd/3rd-best EV option with this seeded probability (never a non-tied, i.e. never-illegal, target) |
| **rule_exploitation** | the SAME tie set — narrow by the weapon overlay (Deadly → single-Tough/Tough, AP → highest Defense, Takedown → heroes; `AiTargeting`) | below the threshold the AI SKIPS the optimisation (e.g. does not steer Deadly onto Tough). `spend_boosts` mirrors the gate for a future boost-token subsystem (none in this build) |
| **mission_focus** | the objective-vs-fight pivot (`SoloController._act`, before the official tree) | ignores an uncontrolled objective and just fights (always legal) with probability `1 − mission_focus` |
| **coordination** | ordering the tie set for the pick | below the threshold SPREADS onto a different tied target instead of focus-firing the best |
| **lookahead** (bool) | Albtraum ceiling flag | full EV/boost headroom — a decision-record marker; the shared engine currently equals Kriegsherr play + the boost gate |

Each application emits a `kind:"difficulty"` decision record (dev-mode explainability preserved). The four
preset knob-vectors:

| Grade | ev_noise | rule_exploitation | mission_focus | coordination | lookahead |
|---|---|---|---|---|---|
| **Rekrut** | 0.40 | 0.0 | 0.35 | 0.0 | false |
| **Veteran** | 0.15 | 0.5 | 0.70 | 0.60 | false |
| **Kriegsherr** | 0.0 | 1.0 | 1.0 | 1.0 | false |
| **Albtraum** | 0.0 | 1.0 | 1.0 | 1.0 | true |

### Legality & determinism (the hard invariants)

- **Never illegal at any grade.** Every knob operates STRICTLY inside the official-tied set (same
  not-activated / nearest key) or on the objective-vs-fight choice (fighting is always legal). A weaker grade
  is a WEAKER opponent, not an illegal one — proved by the legality sweep
  (`solo_arena_test.test_noisy_target_pick_is_always_a_legal_tied_candidate`: across 300 seeds a noisy knob set's pick
  is always one of the two tied enemies, never the nearer-but-activated unit nor the farther one).
- **Ceiling grades never deviate** (`solo_difficulty_test.test_nachtmahr_never_deviates_regardless_of_seed`).
- **Reproducible.** Same seed + same preset → identical decisions (`test_noise_machinery_is_reproducible_for_a_fixed_seed`,
  `test_kriegsherr_is_deterministic_and_reproducible`).
- **Default unchanged / SIM untouched.** When no difficulty is configured, `active_difficulty()` is null and
  every knob site falls through to the original decision path (byte-identical human-vs-AI). The difficulty
  lives entirely game-side (the opts-pattern discipline): `SoloSim` never constructs a `SoloDifficulty`, so the
  mirror-fairness oracle is byte-identical — no re-run required.

**Per-side grading** (the maintainer's graded-arena requirement) is set with a difficulty per slot
(`SoloController.set_difficulty(slot, …)`, indexed by the acting side, flips with `ai_slot`), e.g. `NML_AI_P1=
nachtmahr NML_AI_P2=nachtmahr` (the only grade name the shipped game resolves today). Tests: `solo_difficulty_test.gd` (10) + `solo_arena_test.gd` (6), incl. the
headless both-AI game-completion driver.

## Wave 5 — rules-registry wiring + top-breadth primitives (real game, 2026-07-13)

The wave the registry package was built for: special-rule mechanics become **system-scoped DATA**, and the
five highest-breadth unautomated rule families gain primitives.

### Registry derivation (rules are data now)

- `tools/rules_mechanics_export.py` reads the maintainer's LOCAL rules registry (per-(system, faction) books;
  path from `--registry` or `$RULES_REGISTRY`, no default: without either it exits 2) and emits **derived, text-free**
  mechanics maps: `assets/solo/rules_mechanics_{gf,gff,aof,aofs,aofr}.json` — rule name → `{primitive,
  params, rated, book_version}`, one `common` (core) section + per-faction sections. **No OPR rule text is
  ever committed** (generator hygiene guard + `rules_registry_test.test_committed_maps_carry_no_rule_texts`);
  the maps carry only our own primitive/parameter encoding, verified against the official rulebook PDFs.
- `scripts/solo/rules_registry.gd` (`RulesRegistry`) loads the maps. **HARD invariant:** every lookup is
  keyed `(game_system, faction, name)` with fallback `(game_system, "common", name)` — never name-only
  across systems (154 of 383 shared rule names diverge between systems). The runtime system is the imported
  army's `gameSystem` (carried in `unit_properties["game_system"]`); faction = `faction_folder`.
- **Derived rule sets:** `main.SOLO_MODELED_RULES` / `SOLO_DECISION_RULES` are now FALLBACKS — the live
  inventory classification and the unmodeled-rule notes read `RulesRegistry.modeled_tokens/decision_tokens`
  per system, so e.g. Royal Legion counts as modeled for an AoF army but not for a GF one (whose books never
  field it). Wave-1..4 parameter knobs read the map where clean, with the old constants as byte-identical
  fallbacks: Regeneration 5+/Self-Repair 6+ (`_solo_regen_target` + `AiEv._regen_target`), Fearless 4+
  (`_solo_morale_test`), Royal Legion +4" (`shooting_range_bonus`). The dice math itself proved unchanged:
  the full pre-wave suite (1202) stays green.
- **System-scoping proof:** Banner/Musician are rewritten by the skirmish-scale games — GF/AoF/AoFR grant
  the bearer's UNIT; GFF/AoFS grant "bearer + up to 3 picked friendly units". Same name, different params
  per system, pinned by `rules_registry_test.test_system_scoping_banner_and_musician_params_diverge`.

### The five new primitive families (registry-derived params; PDFs authoritative)

| Rule | Semantics modeled | Dice path | EV / decision |
|---|---|---|---|
| **Shred** (weapon/unit) | each unmodified Defense roll of 1 → +1 wound (final faces, after Bane re-rolls; NOT Deadly-multiplied — save-step reading) | `AiCombatMath.shred_bonus_wounds` in `_solo_save_batch`, logged | `profile_ev` adds hits/6 expected wounds |
| **Indirect** (weapon) | -1 to hit when shooting after moving; targets without LOS ("as if in line of sight"); ignores cover; solo overlay: Hold & shoot when in range | moved-penalty + LOS-free per-model sighting + cover-ignore in both shooting directions | `hold_and_shoot_rule` overlay (decision record names the trigger); `can_shoot` LOS waiver; cover-ignore in `profile_ev` |
| **Banner** | +1 to morale test rolls (GFF/AoFS: bearer + 3 picked — bearer facet automated, the pick stays manual, param in data) | `AiCombatMath.morale_target` in `_solo_morale_test` (both sides), logged | `charge_score` risk weight relaxes by bonus/6 (advisory, tie-break only) |
| **Musician** | +1" on move actions (same picked-variant note as Banner) | — (movement) | `musician_move_bonus_in` widens Advance/Rush(=Charge) bands in `_act`; dev-record carries `musician_bonus_in` |
| **Sergeant** (model-level) | the bearer's unmodified 6s to hit deal +1 hit (shooting AND melee) | `sergeant_bonus_hits` capped at the bearer's attack share, stamped on ONE profile per member (`AiEv.stamp_sergeant`) — documented pooled approximation | same stamp feeds `profile_ev` (+share/6 hits) |
| **Limited** | once per game, per weapon | expended profiles skipped in the AI volley, human shooting and melee groups; spent on the roll (`mark_limited_used`, decision record) | `filter_limited` pre-filters the EV's profile lists — an expended weapon stops swaying targeting |
| **Armor(X)** | "counts as having Defense X+" (best-of guard: never degrades a better printed Defense) | `armored_defense` folded into `_solo_defense_vs` (via `_solo_armored_defense`) — every save site (shooting/melee/Impact), logged | `ctx_for` defense + the targeting overlay's defense key |

Notes and honest gaps: the GFF/AoFS Banner/Musician "pick up to 3 friendly units before the game" facet is
data (`scope:"picked"`, `picked_units:3`) but not automated (needs a pre-game pick step); the human's own
Indirect moved-penalty is applied too (keyed on the unit's `moved_round` stamp); Sergeant's
per-model dice attribution is approximated by the capped bonus (exact in expectation); Limited tracking
covers both sides' units through the shared profile paths.

Baseline 1202 → 1227 tests green (25 new: 9 registry/system-scoping/hygiene, 6 combat-math primitives,
6 EV flow-through, 4 controller decision/state).

## Wave 6 — Caster(X) spellcasting (real game, 2026-07-13)

The most widespread previously-unautomated rule (fielded by every faction book with a spell list —
all 226 across the five systems). Verified against GF/AoF/AoFS/AoFR/GFF Advanced Rules **v3.5.1**
("Caster(X)" — byte-identical across all five systems: X tokens/round, cap 6, accumulate incl.
off-table; spend the spell's value to try casting before attacking, one try per spell; 1d6, 4+ =
effect on a target in line of sight; models with tokens within 18" LoS give +1/-1 per token) and
the GF **Solo & Co-Op Rules v3.5.0** entry "Caster", which DEFINES the official AI procedure:

> cast after moving (before attacking), selecting a random spell by rolling **D3+X** (X = caster
> level); no valid target / not enough tokens → **cycle through the list** until a valid spell, or
> else don't cast anything.

The implementation follows that procedure verbatim; the EV metric fills ONLY what it leaves open
(which target; how many boost/interference tokens) — the same charter as every other EV site.

### Data layer — committed, text-free, system-scoped spell maps

- `tools/spells_mechanics_export.py` (sibling of the rules-map generator) reads the maintainer's
  LOCAL registry + the registry sync tool's Army Forge fetch cache and emits
  `assets/solo/spells_mechanics_{gf,gff,aof,aofs,aofr}.json`: spell NAMES, thresholds and our own
  numeric target/effect encoding — **never any spell prose** (recursive hygiene guard in the
  generator + `spells_registry_test.test_committed_maps_carry_no_spell_prose`).
- **System scoping is mandatory for spells too**: measured on the source data, **77 of 82 books
  published for 2+ systems carry parameter-divergent spell lists** (same names — different target
  counts / hits / ranges; only the per-system effect text carries the divergence, so the generator
  parses each system's own text through a strict grammar at generation time). Pinned by
  `spells_registry_test.test_spell_lists_diverge_across_systems_for_the_same_faction`
  (Alien Hives "Animate Spirit": 1 target in GF, up to 2 in GFF).
- Lists are **book-ordered** — the official D3+X pick indexes the printed list, so the committed
  order is rule data (`SpellsRegistry`, cached loader keyed `(system, faction)`).
- Status ladder per spell (never pretend): **modeled** (mechanics price + resolve it) · **castable**
  (target side/count/range parsed → legally castable + announced; effect manual, EV 0) ·
  **unmodeled** (grammar failed → the AI never selects it).
- Map stats (generator output, registry state 2026-07-13): gf 47 factions / 282 spells
  (160 modeled · 122 castable) · gff 53 / 318 (182 · 136) · aof 40 / 240 (134 · 106) ·
  aofs 46 / 276 (155 · 121) · aofr 40 / 240 (134 · 106) — **1356 spells total, 765 modeled,
  591 castable, 0 unparsed**.
- The RULES maps gained the `Caster` entry (primitive `Caster`, params `rating X · token_cap 6 ·
  cast_target 4 · aura_in 18 · boost_per_token 1`, per-system data), so the unmodeled-rules log
  stops flagging Caster and `RulesRegistry.unit_rule_active` gates the cast phase system-scoped.

### Mechanics layer — the three new primitives (`scripts/solo/ai_spell.gd`, pure)

| Primitive | Semantics | Where |
|---|---|---|
| **P1 `cast_success_chance`** (+ `cast_target`) | 4+ base, +1/boost token, −1/interference token, clamped [2,6] (natural 1 fails / 6 succeeds) | plan + tray target number |
| **P2 `spell_damage_ev`** | expected wounds from a **FIXED hit count** — no to-hit step; saves at the RAW (Armor-adjusted) Defense: **Shielded does NOT apply** ("+1 to defense rolls against hits that are not from spells") and **Cover does NOT apply** (granted "against shooting"); Blast ×min(X, models), on-6 trigger facets (Surge/Crack/Destructive) as expected sub-batches, Bane/Lacerate re-rolls, Deadly Tough-cap, Shred +hits/6, Regeneration family with the Bane/Lacerate/Disintegrate bypass | target ranking + boost economy |
| **P3 `spell_modifier_delta`** | EV(with effect) − EV(without) over the SAME `AiEv` chain: `hit_mod` (via the new `spell_hit_mod` seam in `profile_ev`), `def_mod`, rule grants (Bane/Shred profile facets), scope-gated (melee/shooting/charging); movement/range/morale/casting modifiers price 0 — the honest boundary | buff/debuff target choice |

Facet parsing (`spell_facets` + `effective_ap`) resolves the spells' weapon-rule tokens including
the conditional-AP army rules (Shatter +2 vs Tough(3)+, Tear +4 vs Tough(9)+, Disintegrate +2 vs
Def 2-3+ and regen-bypass) against the CONCRETE defender; unknown facets are conservative no-ops.

### Policy layer — the cast phase (`SoloController._plan_casts`, after move / before attack)

- One selection cycle per caster member (unit + attached heroes, each with its own tokens and
  D3+X); the D3 is the controller's seeded RNG (self-play replays identically).
- Validity per the official text: tokens ≥ threshold AND a legal target (side, range from the
  caster unit's centre, LoS through the same `_has_los` seam the shoot decision uses).
- Target choice (officially open → EV): damage → max P2 (multi-target spells take the N best);
  buff → max P3 delta on the buffed unit's own next attack; debuff → P3 delta for our attacks
  against it (or the reduction of ITS attack when the penalty lands on the target).
- Token economy (officially open → deterministic marginal calculus, `plan_boost` /
  `plan_interference`): boost from OTHER friendly casters within the 18" LoS aura, spent while the
  marginal EV — [P(k+1) − P(k)] × effect value — clears the documented opportunity floor
  (`TOKEN_VALUE_EPS = 0.05` wounds/token); interference mirrors it on the defending side.
- Tokens are SPENT at plan time (the official cost is paid on the attempt, before the roll);
  MP-synced via the existing `broadcast_unit_casts` seam.
- Difficulty ladder (same axis as all knobs, never illegal — historical design record, see the
  note under **AI ARENA** above; every grade name resolves to NACHTMAHR today): Rekrut/default =
  the official D3+X first-valid; Veteran = D3+X but cycles past 0-EV spells; Kriegsherr/Albtraum =
  EV-best castable spell (the same die-replacement licence as the targeting tie-break) + the
  marginal boost spend (`SoloDifficulty.spend_boosts`, the pre-built gate).
- Dev-mode records for EVERY decision: kind `cast` (candidate list with thresholds/EVs/validity,
  the D3, the chosen spell/targets, boost + interference token counts, p_cast, tokens before/after)
  and kind `cast_skip` (why the caster held).

### Resolution layer — real tray dice (`CoreActivation.run_casts`)

The table's own resolver is gone (one-core-cast D4); the door runs the core and the table lands
its answer.

announce → resist? → roll → saves → effect, matching the shooting choreography: attribution
highlights + a battle-log line stating cost/boost/interference and the needed roll; then in a
human-vs-AI game the RESIST PROMPT (v3.5.1 interference for the human side: one token per confirm,
−1 each, drawn from their nearest caster in 18" LoS — the wave-6 "basic" prompt); then ONE visible
cast die on the real tray; on success damage spells run the SHARED save machinery
(`_solo_save_batch`: tray saves, Bane re-rolls, Deadly, Shred) at the Armor-adjusted but
NOT-Shielded, NOT-Covered Defense, with the trigger roll ("roll as many dice as hits") feeding
Surge/Crack/Destructive/Hazardous, Regeneration honoring the bypass facets, and the standard
half-strength morale test. In native both-AI mode everything auto-rolls (the defender AI's
interference was planned deterministically) — casters work unattended in the arena.

Buff/debuff/utility spells announce the effect (the LIVE army-book spell text, runtime data — never
committed); only spells without a derived token carry the explicit "not auto-applied — apply manually" note, exactly the un-automated-rule
convention. Human-side casting (radial "C", CastsDialog, token ±, preview ring) is untouched.

### Honest gaps (kept visible, not guessed away)

- **Buff/debuff effects without a derived token stay manual** (announced + logged); tokened spells
  land in the per-unit store (`_solo_spell_mods`) that the attack sites read.
- **Interference of HUMAN casts by the AI** ships with the human cast flow (radial "Cast",
  `solo_begin_cast` → `_run_human_cast`): the AI spends counter-tokens after the player commits.
- **Advanced Casting (Winds/Currents of Power)** is an opt-in pre-game module that heavily rewrites
  Caster(X) — out of scope (standard Caster only). **Mystic Terrain's** token
  bonus likewise a follow-up (**Spell Conduit** has since shipped: +1 to cast via a friendly conduit in range).
- **Last Stand** ("can't use rules that require picking a target, ex. Caster") is not tracked as a
  state by the automation — if it ever is, the cast phase must gate on it.
- **"This model's unit" Hazardous self-wounds** apply direct (no Regeneration roll) — a documented
  simplification (5 spells fielded).
- **The mirror SIM does not cast** (`SoloSim` untouched — its fairness oracle stays byte-identical);
  sim casting via the same `AiSpell` helpers is the follow-up, as with the other real-game-first
  waves.
- Spell maps are generated from the registry sync cache; the registry-side spell sidecar
  (`spells/<system>/<faction>.json` + a dedicated crawl in `rules_registry_sync.py`) is follow-up
  plumbing — the committed maps carry the same derived content either way.

Baseline 1227 → **1257 tests green** (30 new: 15 AiSpell primitives/facets/pick/token-economy,
7 SpellsRegistry system-scoping/order/hygiene, 8 controller cast phase incl. the both-AI arena
smoke where a Caster faction actually casts).

## Field-test round 7 — melee reach, consolidation, movement commitment, coordination slice (2026-07-13)

Maintainer findings from the round-7 field test, all on the REAL-game path (the sim and its
mirror-fairness oracle are untouched):

1. **Ambush reserve stays visible on the tray** — Deploy Army no longer hides reserve units; they
   stand in their tray's Ambush band (clearly off-table) and the battle log names them. Every rules
   seam (targeting, LOS blockers, movement obstacles, eligibility, seize) already excluded them via
   `unit_in_reserve`.
2. **Movement commitment** — three fixes to the "10-model squad moves half an inch" collapse:
   a body-zone contact epsilon (`CONTACT_SLIDE_EPS_IN` — packed bases can slide along each other), a
   lead-stall deferral in the sequential flow (a stuck lead files LAST instead of anchoring the unit),
   and a stall-escalation re-plan in `_execute_move` (a move that achieved <25% of its budget going
   AROUND difficult/dangerous terrain is re-planned THROUGH it — 6" cap / dangerous tests apply).
   Every move record now logs `achieved_in` (post-gate longest model arc; the centroid displacement is
   `centroid_in`) as the regression metric.
3. **Melee "Who Can Strike" is base-edge true** — `striking_models_for` measures base EDGE to base
   edge (2" reach) via the shared SeparationChecker shapes; the old centre-space count (fixed 1"
   contact allowance) excluded big bases (walker/vehicle) from their own melee, so a charger could
   roll nothing while the small-based defender struck back. The centre-space `striking_models`
   remains for the sim.
4. **Consolidation Moves complete** (p.9, values verified in the official rulebook and identical
   across GF/AoF/AoFS/GFF/AoFR v3.5.1): neither destroyed → charger back 1" (AI automatic, human
   reminded — as before); ONE side destroyed → the survivor may move up to 3" (`CONSOLIDATION_WIN_IN`)
   — the AI takes it EV-aware (nearest uncontrolled objective, else next target; slot-aware for the
   arena defender), the human gets it OFFERED (battle log + toast).
5. **Alternation robustness** — one AI reply per human unit per round (re-toggling an activation
   marker no longer grants extra AI activations); the human shooting gate measures range on the
   NEAREST model pair (p.8), and a volley where nothing fires says so in the log instead of ending
   silently.
6. **Coordination — first slice** ("units support each other"): a RUSH/ADVANCE mover that would PARK
   inside a bigger, not-yet-activated friendly shooter's line of fire side-steps to an equivalent
   position (equal progress ±1"; small/cheap units defer — points, model-count fallback; charges and
   seize-range moves exempt). Decision records carry the role label (`role` on [action]) and a
   `yield_lof` record when a lane is cleared.

**Deferred to a future coordination wave** (documented, not faked): route-level lane awareness (the
slice only checks END positions), the friend's REAL intended target (nearest-enemy proxy today),
screening/bodyguard behaviour (cheap units interposing against charges), and terrain-anchored roles
(holding cover/choke points). (Focus-fire pooling has since shipped as the per-round overkill ledger, and
multi-unit lookahead as the round-rollout planner NACHTMAHR uses when the rules core and trained network
are loaded.) The natural home
for these is an EV term over candidate end positions rather than more goal post-processing.

---

## Ambush variants — wave 1 (2026-07-31)

The three army-book variants of the Ambush reserve, all registry-driven (`assets/solo/rules_mechanics_*.json`
carry `primitive: "Ambush"` plus their own params — `beacon_in`, `arrive_from_round`, `re_reserve` /
`uses_per_game`; the export tool now lists them in `SHIPPED_PLANNED`).

1. **Ambush Beacon** — official text: *"Friendly units using Ambush may ignore distance restrictions from
   enemies if they are deployed within 6" of this model."* **Maintainer ruling:** "distance restrictions" is
   plural, so inside the circle **every** enemy distance restriction falls away — the 9″ (3″ Infiltrate)
   arrival ring *and* an enemy's *Repel Ambushers* 12″. The waiver is keyed to the beacon **model**
   (`SoloController.beacon_points` walks the carrier's live, on-table, non-embarked models). The arrival
   search tries the beacon circles **first**, without the enemy rings (`_try_place_reserve_unit`) — otherwise
   the AI would own the rule and never play it. The human side is the same truth from the other end:
   `_solo_warn_ambush_proximity` prints the waiver line instead of the ">9″" complaint. A beacon that stood
   within 12″ of the chosen spot and did **not** apply is named too (rules-must-log).
2. **Rapid Ambush** — *"Counts as having Ambush, but may be deployed at the start of any round, including the
   first."* `unit_has_ambush` carries it as the one true alias (set-aside paths unchanged);
   `ambush_earliest_round` returns 1 for carriers, 2 for everyone else. **Maintainer ruling:** the AI may
   arrive in round 1 — the specific army rule beats the general solo guideline. The round-1 beat
   (`_solo_begin_rapid_ambush_round_one`) is a **round-start event**, run after regular deployment *and* the
   Scout phase, so it can never buy an extra slot in the deployment alternation. It stays voluntary: a
   carrier with no legal landing spot simply waits, and says so. `ambush_arrived_round` is stamped for a
   round-1 arrival too, so the no-seizing clause holds.
3. **Ambush Re-Deployment** — *"Once per game, when a unit where all models have this rule ends its
   activation, you may immediately remove it from the table … and deploy it as if it had Ambush at the
   beginning of the next round."* Both directions are new: the **withdrawal** hangs on the end of the
   activation (`_solo_try_ambush_redeploy`, AI and human), the **return** is an exact date
   (`ambush_return_round`, honoured by `may_arrive_this_round` — that round, not earlier, not later). The
   "all models" quantifier includes joined heroes: a hero without the rule locks the unit out. AI heuristic
   (documented, deliberately simple, in the decision log): leave when under pressure — Shaken, or an enemy
   inside the 12″ charge band — and never off a marker within 3″. Carried objective markers are a no-op in
   our missions (only static, round-end-seized markers exist); the TODO for carry-the-relic missions sits on
   `ambush_redeploy_withdraw`. A transport takes its cargo along on the existing reserve machinery.

**Prefix lesson, again.** `GameUnit.has_special_rule` matched by PREFIX (since fixed: exact name or its
parenthesised form, NML-1112), so *"Ambush Beacon"* and
*"Ambush Re-Deployment"* both answered true to `"Ambush"` — their carriers were set aside off the table
although both deploy normally. All three rules are matched by EXACT base name (`unit_carries_rule`, direct
rules + item grants).

**Tests.** `test/solo_controller_test.gd` (pure: exact detection, `beacon_reads_of`, `nearest_enemy_gap_in`, the
round gate, the all-models/once-per-game gates, the AI policy) and `test/e2e/e2e_ambush_variants_test.gd`
(11 cases on the real `main.tscn`). Documented red flips: beacon pass disabled → both beacon cases fail;
`ambush_earliest_round` pinned to 2 → both Rapid cases fail; the exact return date relaxed to `>=` → the
return case fails; the hero clause dropped → the all-models case fails; exact matching reverted to the prefix
reader → the detection cases fail.

## Delayed Action — wave 5, and the "Pass Turn" primitive (2026-08-01)

Official text, **word-identical in all 21 army books that carry it** (73 occurrences across all five game
systems — the largest single rule the automation still left to the player):

> *"Once per round, if your opponent has more units left to activate than you, then this model's unit may
> pass its turn instead of activating (may still be activated later)."*

**The primitive, not the rule, is the deliverable.** Until now an activation could only ever be *spent*
(`GameUnit.activate()`), so "pass your turn but keep the unit" had no seam at all. The registry entry
therefore carries `primitive: "Pass Turn"` with `params {uses_per_round: 1, requires_opponent_surplus: true}`
in all 21 books, and Delayed Action is its first **user** — because the rulebook has a second one: the
optional fog-of-war module **Combat Hesitation** (GF Advanced Rules v3.5.1 p.41) is the same mechanic behind
a dice roll. The export tool lists the rule in `SHIPPED_PLANNED` while the registry status is still `planned`.

**The seam.** `main._solo_pass_turn(slot)` moves the alternation bookkeeping (`_solo_pending_replies`) on and
**nothing else** — no `activate()`, no `notify_activated`, no `is_activated` write, which is precisely the
rule's "may still be activated later". `_solo_ai_took_last_activation` is deliberately not written: it
records who took the last *activation* for the round-opener rule, and a pass is not one. It cannot go stale
either — a pass is legal only while the other side has strictly more units left, so that side still owes an
activation and the round can never end on a pass.

**Two termination guards, both mandatory, both proven red.**

1. *Strictly more* (`delayed_action_surplus`). The condition is antisymmetric — `opponent > own` for one side
   is `own >= opponent` for the other — so it can never hold for both sides at once, and mutual passing is
   structurally impossible. Equality refuses. Relaxing it to `>=` turns the pure symmetry case (the whole
   0..7 square) and the e2e equal-counts case red.
2. *A per-carrier round stamp* (`unit_properties["delayed_action_round"]`, the `spotted_round` pattern). One
   carrier cannot pass the same round twice. Removing it turns the e2e double-pass case red.

**Maintainer rulings, each with its own test.**

- **Reserve units do not count.** "Units left to activate" reads like the core rule's "left on the
  battlefield": a unit still held in Ambush reserve is off the table. Both sides of the comparison go through
  `eligible_units_for()` → `is_eligible()`, which already refuses reserve units — verified rather than
  assumed, with the e2e ROT flip (the same ambusher on the table *does* tip the balance).
- **"Once per round" binds the carrier unit**, exactly as the wording says ("this model's unit"). There is no
  army cap; a second carrier still has its own pass. The strict-surplus condition is the natural brake — each
  pass costs the opponent one activation, so the surplus shrinks on its own.
- **An open second activation is invisible.** A Second Wind / Inquisitorial Agent carrier counts only while
  it is un-activated; `spend_second_wind()` clears `is_activated` at the moment the second turn is granted,
  so an open-but-unspent second activation never inflates the balance.

**Your side.** The radial menu gains a **Pass** entry on every carrier (unit or joined hero — the
`_spotter_member_of` reading). It is *not* hidden when the condition fails: per the transparency doctrine
(#224) an illegal pass is refused with the measured numbers ("your opponent has 2 units left to activate, you
have 2 — the rule needs them to have MORE than you"), plus its own reasons for a spent carrier and for a unit
that has already activated. That last branch is also what makes "you have 0 units left" unreachable: with
nothing of yours left to activate, your carrier is one of the activated ones.

**NACHTMAHR's side.** The decision sits in the activation **chooser**
(`SoloController.delayed_action_pass_choice`), not in a resolver — passing *is* the activation choice. The
heuristic is deliberately small and explainable: pass when the condition stands **and** the delay buys
something, i.e. our most valuable un-activated unit (points, models as fallback) stands within an
un-activated enemy's reach (the larger of its shooting range and its Rush/Charge band) **and** line of sight.
Otherwise activate normally. Both branches write a decision record, so the dev lane can always say why the
rule did or did not fire. The AI can only pass on a REPLY step — a TAIL step means the human side is empty,
and 0 is never "more".

**Logs.** Application (both sides, one wording): `Delayed Action: <unit> passes the turn — the opponent has
<n> units left to activate, you have <m> (<unit> may still be activated later)`. Refusals:
`Delayed Action: <unit> may not pass — <reason>`. The AI's decline is a decision record, not a battle-log
line (it is a non-event for the player, and the dev lane carries the reasoning).

**Tests.** `test/solo_controller_test.gd` — 6 pure cases (the antisymmetry square, the per-carrier stamp,
every refusal branch including the unreachable `own_left == 0`, carrier detection incl. the joined hero and
the prefix ROT case, the reach+LOS threat test, the worth proxy). `test/rules_registry_test.gd` — the emitted
maps resolve `Pass Turn` + both params per game system, and `Delayed Action` leaves the manual list.
`test/e2e/e2e_delayed_action_test.gd` — 8 cases on the real `main.tscn`: the pass hands the turn over and the
unit still activates later; the double pass is refused while a second carrier's is not; equal counts are
refused (with the one-more-enemy ROT flip); the round still ends with nobody acting twice; the AI passes to
wait out an uncommitted threat and declines when there is none; a reserve unit does not tip the balance (with
its on-the-table ROT flip); the radial offers the entry and an activated unit is refused.

## Reinforcement — army-book rule, and the runtime unit factory (2026-08-01)

Official text, **byte-identical in all 12 army books that carry it** (Ratmen Clans, Soul Snatcher Cults,
Worker Unions, Volcanic Dwarves, Merchant Unions — across GF/GFF/AoF/AoFS/AoFR):

> *"When a unit where all models have this rule is Shaken or fully destroyed, you may remove it from the
> table as destroyed and place a new copy of it fully within 12" of any table edge at the beginning of the
> next round after Ambushers have been deployed. Units that deploy via Reinforcement can't seize or contest
> objectives on the round they deploy, and this rule doesn't apply to the new copy of the unit."*

The registry entry carries `primitive: "Reinforcement"` with
`params {trigger: shaken_or_destroyed, redeploy: table_edge, within_in: 12,
timing: next_round_after_ambush, no_objective_on_arrival: true, once: true}` in all 12 books; the derived
maps (`assets/solo/rules_mechanics_*.json`) resolve it for every faction that fields it, and it joins the
`modeled` token list for all five game systems.

**Why this rule needed a factory, not just a resolver.** Every rule so far mutated a unit that already
existed. Reinforcement's copy is a *new* unit born mid-game — the first time that has ever had to be true —
so the wave had to prove three things that had never been exercised: the unit dock rebuilds for a
unit that wasn't there at army-spawn time, a mid-game unit survives save/load (parented under
`object_manager`, in the `"selectable"` group, with the metas the save walker requires), and the round-start
alternation picks it up in the same pass that reads eligibility.

**The mechanic.** `SoloController.reinforcement_offered` / `reinforcement_refusal` gate the owner's radial
**Reinforce** entry — refused out loud (never silently) while the unit is neither Shaken nor destroyed, or
while a joined hero does not itself carry the rule (the "all models" quantifier includes attached heroes).
`main.solo_begin_reinforcement` removes the unit as destroyed and stamps the promise;
`main._reinforcement_arrivals(round_number)` resolves it at the next round's start, **after** the Ambush
alternation (`_solo_round_start` awaits the ambush beat first, then the reinforcement beat, so the rule's own
ordering clause is structural, not a convention). The copy is full starting size with its bought upgrades and
item grants intact, wounds and Shaken reset — and `SoloController.reinforcement_copy_rules` strips
"Reinforcement" from its profile before the unit is built, so the rule is genuinely gone from the unit card
and the source data, not tracked as a hidden "already used" flag.

**Placement.** The rules core (`NmlCore.arrive_one`, asked by `main._core_arrival_spots`; the table's own lattice
search `SoloController.reinforcement_spots` is deleted) searches the full 12″ table-edge strip on **every** edge, including the enemy's — the book names no minimum
distance from enemies here (unlike Ambush's 9″ ring), so the search must not invent one. As many models as
legally fit are placed; a crowded strip places the survivors and forfeits the rest, with its own battle-log
line, and if not one model fits the promise carries over to a later round rather than being silently
dropped. An arriving copy cannot seize or contest objectives that round (reusing the Ambush objective-lock
stamp) but **does** activate normally in the alternation, exactly like an Ambush arrival.

**Tests.** `test/e2e/e2e_reinforcement_test.gd` proves the wiring on the real `main.tscn`: the factory builds
a complete unit (card, save/load survival, model-position round-trip) and refuses a half-built one; the offer
stands for as long as the unit is Shaken; a joined hero without the rule blocks the offer out loud, naming
the hero; the returning copy really loses the rule (from both the live rule list and the source profile,
while its bought upgrade *does* come back, and the original unit's own profile is left untouched); every
model of the copy lands inside the 12″ strip; every table edge is legal including the one facing the enemy;
the arriving copy is locked out of objectives but is eligible to activate; a crowded edge places what fits
and forfeits the rest with its own log line; the arrival beat runs inside round-start before eligibility is
read; and a promise survives a save taken before the copy arrives.
## Dead aura families — a granted rule that resolved nowhere (NML-931, 2026-08-01)

**The shape of the bug.** An army-book "*X* Aura" reads "this model and its unit get *X*".
`OPRArmyManager._expand_auras` (via `AiEv.aura_granted_rules`) implements that by stamping the bare
name *X* onto the unit's `special_rules`. Nothing else happens — the aura is not a mechanic, it is a
delivery mechanism. So the ability only reaches the table if *X* **resolves**, and there are exactly
two ways it can:

- **pattern A** — the aura entry itself carries a primitive (`Courage Aura` → `Banner`), or
- **pattern B** — a rule named exactly *X* resolves for the SAME `(system, faction)` through the
  registry's faction→common fallback (`Shred when Shooting Aura` → core `Shred when Shooting`).

Nine families satisfied **neither**: `primitive: null` on the aura *and* no rule of that name in the
carrier's book or its core. The unit was handed a string, and every consumer looked it up, found
nothing, and moved on — silently. 66 book entries across all five game systems.

**What each family got.**

| Family | Entries | Pattern | Resolves through |
|---|--:|---|---|
| Shred when Shooting | 12 | B — core entry in `aof`/`aofr` | `Shred` + `shooting_only` |
| Rending when Shooting | 12 | B — new core entry, all five systems | `Rending` `on6_ap 4` + `shooting_only` |
| Unstoppable in Melee | 4 | B — core entry restored in `aofs` | `Lacerate` + `melee_only` |
| Precision Fighter Aura | 8 | A | `Shot Modifier` `hit_bonus 1` + `melee_only` |
| Precision Shooter Aura | 4 | A | `Shot Modifier` `hit_bonus 1` + `phase shoot` |
| Precision Charge Aura | 3 | A | `Shot Modifier` `hit_bonus 1` + `when charge` |
| Increased Shooting Range Aura | 10 | A | `Royal Legion` `range_bonus_in 6`, `charge_mod 0` |
| Indirect when Shooting | 1 | B — core entry in `gf` | `Indirect` + `shooting_only` |
| Hit & Run Fighter | 1 | B — base rule row in `aofs/crazed_zealots` | `Hit & Run Fighter` `move_in 3` |
| *(borderline)* Unstoppable when Shooting | 11 | B — new core entry, all five systems | `Lacerate` + `shooting_only` |

The skirmish books (`gff`, `aofs`) already carried the pattern-A copies, which is what made the
gap visible: the same aura worked in one system and did nothing in another. The full-scale books print
"this model and its unit get …", so their entries take only the mechanic params — the
`aura_expand`/`max_picks`/`lost_if_bearer_killed` knobs encode the skirmish books' "up to 3 picked
units" wording and would be wrong there.

**The engine half — a gate that only ever pointed one way.** Rules carry `melee_only` / `shooting_only`
in their params, but `shooting_only` was read in exactly ONE place in the whole engine
(`AiEv.stamp_sergeant`'s Rending loop). Everywhere else a shooting-gated rule fired in melee, and the
stamps outside that loop honoured neither half. Three of those leaks were already live before this
wave:

- `Shred in Melee` shredded when shooting, `Shred when Shooting` shredded in melee (both are core rules
  in all five books);
- `Predator Shooter` (Surge + `shooting_only`) spawned its extra attack in melee;
- `Good Fighter` / `Precision Fighter Aura` (`melee_only`) added their +1 to every **shot** and never
  reached melee — the melee branch demanded `all_attacks` — and `Precision Charge Aura`
  (`when: charge`) was a permanent +1 to shooting.

Both halves are now one function, `AiEv.facet_applies(params, profile_range)`, used by the Surge and
Rending stamps, both Shred stamps and both Regeneration-bypass loops. `_solo_hit_mod_info` gained an
optional `charging` flag (passed by `_solo_melee_strike_phase`, which knows) so the charge-scoped
bonus fires on the charge it is printed for and nowhere else.

**One more prefix bug.** `_solo_ignores_regen`'s fallback asked `has_special_rule("Unstoppable")`,
which matched by **prefix** (since made exact, NML-1112) — so `Unstoppable in Melee` and `Unstoppable when Shooting` bypassed
Regeneration in both halves regardless of their gate, and `Unstoppable Mark` (a mark placed on the
**enemy**) bypassed it for its bearer. It matches the exact name now, the same lesson
`AiEv.has_exact_rule` already exists for.

**Tests.** `test/dead_aura_families_test.gd` — 13 pure cases: the granted rule resolves per family, the
range bonus reaches `SoloController.shooting_range_bonus` (+6″), the Rending facet lands on the shooting
profile and stays off the melee one (and its melee sibling mirrors it), the shared gate answers both
halves, and **`test_no_aura_grants_a_rule_that_resolves_nowhere`** is the standing net — it walks every
aura entry of every book in all five systems and fails if one grants a name that resolves nowhere.
`test/e2e/e2e_dead_aura_effects_test.gd` — 5 cases on the real `main.tscn`, measuring the three effects
that live inside `main.gd` itself (the Shred facet, the Regeneration bypass, the to-hit modifier), each
asserted in BOTH halves of the game.

**Closed since.** The three aura families that were still open — **Thrust in Melee** (9), **Piercing
Fighter** (7), **Piercing Shooter** (5), 21 entries — now resolve too (early September 2026, #725, #727);
`KNOWN_OPEN` is empty, so `test_no_aura_grants_a_rule_that_resolves_nowhere` covers every aura family.

Every registry entry in all five system maps must identify an implemented table primitive, except `Unique` — an army-building constraint (one per army), not a game rule the sim can apply, so it stays on the allow-list with a null primitive; the `Sniper REMOVE` editing-marker rows were deleted from all five maps 2026-09-15. `Aura Channel` entries must name a mapped base in `params.grants`; import expansion remains the single grant path. `test/rules_registry_test.gd` checks the shrinking allow-list and expanded-roster hashes. Measure the current book snapshot with `python3 core/nml-core-py/tools/rule_universe_census.py --books "$BOOKS" --repo . --out-json /tmp/rule-census.json --out-md /tmp/rule-census.md`; assess null and missing entries separately, and require both gap columns to contain only the documented exceptions.

> **Read the scope before you report the result.** The rule above is stated over **all five** system
> maps, but the census named in the same paragraph walks **two**: `SYSTEMS = ("gf", "aof")` in
> `core/nml-core-py/tools/rule_universe_census.py`. A contributor who runs that command, sees clean
> gap columns and reports five-system compliance has measured GrimDark Future and Age of Fantasy
> only — Firefight, Skirmish and Regiments were never walked. **Clean gap columns are evidence for
> `gf` and `aof` and for nothing else.** Say which systems you measured when you report a number, and
> treat a claim about the other three as unmeasured until the census covers them. (An instrument that
> cannot see the thing it certifies is the failure mode this project has been bitten by before.)

## Wound-ignore rules by name - closed in the core, Shred-by-name still open (rules 3.6, 2026-11-10)

From the rules 3.6 epoch the table tells wound-ignore rules apart by NAME (`main._solo_ignore_wounds`, group key `_solo_ignore_group_key`). Each differently named rule (Regeneration, Self-Repair, Resistance, Protected, Plaguebound, Warding, ...) makes its own roll, one after the other, on the wounds still standing; forms of one rule (Enhanced / Boost / Aura / Buff forms) are one roll at the best target. A bypass (Bane, Rending, Unstoppable, ...) skips only the roll of the rule named Regeneration (own, aura/buff-granted or medic item): the bypassed wound still meets every other rule, at the spell threshold when it is a spell wound, and the attacker-side "Regeneration ignored" line is written only against a target that really has a Regeneration roll.
**The core closed that gap in two epochs.** `EPOCH_82_IGNORE_BY_NAME` (`core/nml-core/src/acts.rs`) makes a bypass skip only the Regeneration-named roll; a wound it passes still meets every other named rule. `EPOCH_84_IGNORE_GROUPS` (same file) then lets differently named rules roll one after the other on the wounds still standing: the Regeneration group first, then the most generous target, then the name; a bypassed wound skips the Regeneration group and joins the pool at the first other group. Both are pinned twice — the replay gates `acts::epoch_82_gate_is_closed_at_epoch_81_and_open_from_82` and `acts::epoch_84_gate_is_closed_at_epoch_83_and_open_from_84`, and the behaviour in `core/nml-core/src/tests/unit/v36_ignore_by_name.rs` (`a_bypass_still_meets_a_rule_not_named_regeneration_from_epoch_82`, its control `a_bypass_still_skips_the_roll_of_the_rule_named_regeneration_at_epoch_82`, `a_deadly_bypass_weapon_follows_the_same_rule`, `two_named_groups_roll_one_after_the_other_from_epoch_84`, `a_bypass_skips_the_regeneration_group_and_meets_the_other_name`, `the_group_key_and_the_roll_order_are_the_tables`).
**The GDScript look-ahead still folds the family into one roll** (`scripts/solo/ai_ev.gd`, `ai_combat_math.gd`, `battle_sim.gd`) and is unchanged; it is being deleted, so it is not a lasting exception. While it lives, two AI-estimate gaps stay open (stated, not fixed): `ai_combat_math.gd` drops the whole family roll for bypass profiles, so the AI over-values bypass weapons against targets whose protection is not named Regeneration (Self-Repair, Protected, Plaguebound, ...); and `AiEv.ctx_for` carries one `regen_target`, so it under-values targets that field two differently named rules.
Tests that pin the table side: `test/v36/r1_ignore_groups_test.gd` (group key and pick groups), `test/v36/r1_ignore_by_name_test.gd` (bypass, two rules, one rule in two forms, the epoch-72 fold) and `test/v36/r1_bypass_reach_test.gd` (spell threshold on bypassed wounds, attacker-side line). The door test that replayed the soak's volleys on both paths was retired with #3496, when the table-vs-core equality suites lost their compare cases.
From the same epoch the table also rolls a differently named unit-level extra-wound rule (Warbound and kin) beside a weapon's own Shred: the weapon's Shred and the unit rule each pay their extra wounds and each writes its own log line. The scoped forms of Shred (Shred in Melee, Shred when Shooting, their Aura / Buff forms) are the rule Shred itself: one roll together with a weapon's own Shred, and not distance-gated at the table (the gate stays on the Warbound-family aliases).
**The one open exception (2026-11-10):** the Rust core counts one Shred roll here, so a weapon's own Shred and a differently named unit rule pay as one, not two. The GDScript look-ahead counts one roll as well. Test: `test/v36/r1_shred_by_name_test.gd`.

**The Warding gate beside other ignore groups (wdeny, 2026-11-19).** Warding, Knightborn and Angelic Blessing ignore wounds on 6+ only from range (shot from over 9", charged from over 6"), and as differently named rules they roll beside Regeneration, Spell Resistance or each other (R-1, above). The core stamped that gate only when the gated rule was the best ignore, so beside another group it said no gate line and, from within the gate, still rolled the gated group (door probe, a plain AP(1) rifle at Regeneration + Warding / Knightborn / Angelic Blessing, 12 seeds: gate line missing 12/12 from 14", lines 12/12 and end state 7/12 from 5"). From `EPOCH_84_IGNORE_GROUPS` the gate is stamped beside every other group and flags the gated group (`Ctx::regen_gated`): over the gate every group rolls in the table's order and the gate line is said; within it `Ctx::gate_shut` drops the gated group alone and the others keep rolling (the shooting volley, the melee strikes and the Impact pools share it). The gated rule alone and every record below epoch 84 are unchanged. A live leg that moves the folded target (grants, a terrain or once-per-game entry) leaves the ungated fold, as before. Tests: `door_lines_defense_test.gd::test_the_gated_ignore_rule_beside_another_group_says_its_verdict_and_rolls_alike` (12 seeds, both distances, lines and end state), `rule_lines_defense.rs::a_gated_ignore_group_beside_regeneration_rolls_only_from_over_its_gate`, `v36_morale.rs::a_gated_rule_beside_another_group_stamps_the_gate_and_flags_its_group`.

## Unstable ruins - the AI avoids them on moves over 6" (rules 3.6, 2026-11-16)

From the rules 3.6 epoch (`EPOCH_73_V36`) a non-Flying unit that moves over 6" through a ruin takes the Dangerous test, so the real game's AI prices ruin cells like Dangerous ground for such a move and routes around them when a detour exists (`SoloController._long_unstable_move`, `_plan_positions`, `_terrain_grid_in`, `_avoid_fine_cells_in`). It is a preference, not a wall.
**The avoid lifts** when the move is 6" or less (a 1e-6 m epsilon keeps a base-exact 6" Advance out of it), when the unit has Flying, when a model's destination lies inside a ruin (resting there is legal, so it is not walled off), and when no detour exists and the stall escalation takes its through-plan (the same lift as for Dangerous ground). Before the 3.6 epoch nothing changes.
**Log:** the move record's `why` names the applied avoid (`around unstable ruins (move over 6")`, or `around difficult + unstable ruins (move over 6")`) and its data carries `unstable_avoid: true`. When models still take the test, `dangerous_why` says `goal inside an Unstable ruin` or `stall through-plan (toll ...)`.
Tests: `test/solo_dangerous_why_test.gd` (`test_long_move_routes_around_unstable_ruins`, `test_a_ruin_across_the_whole_lane_does_not_stall_the_move`, `test_an_exact_six_inch_advance_does_not_avoid_the_ruin`, `test_a_goal_inside_a_ruin_is_named`). GDScript only; `core/` is untouched.
