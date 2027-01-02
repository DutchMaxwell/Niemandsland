class_name AiActRecorder
extends RefCounted
## NML-1073 M2-0a: env NML_ACT_DUMP=<dir> appends every ACTIVATION the
## planner picked to <dir>/acts.jsonl — the per-activation counterpart to
## ai_planner.gd's NML_NODE_DUMP (per-node) recorder; same style (FileAccess
## stream opened once and kept open, JSON lines via JSON.stringify with
## sort_keys, env cap NML_ACT_DUMP_MAX). Unset (default) never touches disk:
## SoloController._planner_pick_unit calls begin()/finish() unconditionally,
## but begin() returns {} on the very first (cheap, cached) env check and
## finish() no-ops on an empty pending dict — byte-identical game either way.
## Line 1 is {"kind":"header", "profiles": {...}, "terrain": {...}|null,
## "knobs": {...}} — the STATIC per-unit/board/search data, written ONCE;
## every activation after it is a {"kind":"act", ...} line with the FULL
## input the search read plus the "pick" it returned.


static var _stream: FileAccess = null
static var _rounds: FileAccess = null   # C9.2 round-end referee record (rounds.jsonl)
static var _checked := false
static var _header_written := false
## D8a (NML-1073 M5): the objective LAYOUT INPUTS for this game — {mode, count_roll,
## first_placer, layout_seed, edge_margin_in, positions, placed_by, swept}, as
## the core door objectives_generate returned them (tools/objective_doctrine.gd). The harness sets it before the first act;
## the header carries it so a reader can RE-DERIVE the layout instead of trusting the
## positions. Left empty the key is omitted entirely, so an unset run's header is
## byte-identical to before. NML-1140 step 6: a doctrine game's stamp gains the
## rung under "doctrine" ("style"/"search", or "fallback") — passed through
## verbatim, the same key the twin's stamp carries.
static var objectives_stamp: Dictionary = {}

## Spawn PR 1/2 (design docs/archive/plans/SPAWN_DESIGN_2026-09-08.md §3.1): the export-time
## resolver for the header's `spawn_profiles` map — main.gd wires it in _ready()
## (_solo_spawn_profile_stamp). Contract: (carrier: GameUnit, raw: String) -> Dictionary,
## the NAMED unit's profile in EXACTLY the `profiles` map's shape (BattleSim._unit_profile),
## {} when the rule string is unparsable or the book lookup fails — the recorder never
## falls back to the carrier's profile (that fallback IS the #823 fidelity break).
static var spawn_profile_resolver: Callable = Callable()
## Wave 6 D-MISSIONS: the mission the TABLE chose for this game — main.gd's
## _solo_apply_mission_if_chosen arms it (the stay-out file writes exactly this
## one line) before any early return, so an empty choice RESETS the stamp. The
## header carries the mission stamp UNCONDITIONALLY: empty here falls back to
## the arena selector's env door (`NML_MISSION`, tools/arena_match.gd), then to
## the catalog default "duel" — never an absent key, because absence reads as
## "predates the stamp" (ActHeader::mission_id, core/nml-core/src/acts.rs).
static var mission_id: String = ""
## The rules epoch THIS recorder stamps for — the GDScript mirror of the core's
## CURRENT_RULES_EPOCH (core/nml-core/src/acts.rs). The mirror equals the core
## again and MUST move in the SAME diff as any core bump: the #935 hold that
## once justified a lag is RETIRED — #939 made the move-grant fold replay-aware
## (`bands_prefolded`: a header carrying the `books` key, which THIS recorder
## writes unconditionally, sets it, so a 19+ stamp can no longer double-count
## the granted inches). The core-only ports #945 (epoch 30) and #947 (epoch 32)
## let the mirror drift to 27 — PR #950 (rule 6 in tools/epoch_gate_check.py)
## lifts it back to 32 and makes the gate refuse the next drift unless a diff
## carries a `MIRROR HOLD:` reason. SPAWN_PROFILES_EPOCH below stays frozen.
## Bumped to 34 in the same diff as the core's EPOCH_34_UNSTOPPABLE_MARK (#951).
## Bumped to 35 in the same diff as the core's EPOCH_35_UNSTOPPABLE_MELEE
## (sweep C 2026-09-14, row `Unstoppable in Melee`).
## Bumped to 37 in the same diff as the core's EPOCH_37_UNSTOPPABLE_AURA
## (sweep C 2026-09-14, row `Unstoppable when Shooting Aura`).
## Bumped to 38 in the same diff as the core's EPOCH_38_WATCHBORN_LATCH
## (sweep C 2026-09-14, row `Watchborn` — one versatile pick per activation;
## renumbered from the reserved 36 at rebase per the epoch rules).
## (sweep C 2026-09-14, row `Unstoppable when Shooting Aura`). Bumped to 39
## in the same diff as the core's EPOCH_39_MORALE_RATING (sweep G 2026-09-14,
## row `Morale` — the table's morale_bonus_of already folds the rating).
## (sweep C 2026-09-14, row `Unstoppable when Shooting Aura`). Bumped to 40
## in the same diff as the core's EPOCH_40_STEADFAST_ROLL (sweep H
## 2026-09-14, row `Steadfast`).
## Bumped to 41 in the same diff as the core's EPOCH_41_SELF_DESTRUCT_SURVIVORS
## (sweep H 2026-09-14, row `Self-Destruct` — the survival half: every
## surviving carrier detonates after the melee and pays X hits).
## Bumped to 43 in the same diff as the core's EPOCH_43_BATTLEBORN_ROLL
## (sweep E 2026-09-14, row `Battleborn` — the plain name joins the die leg).
## row `Morale` — the table's morale_bonus_of already folds the rating); to
## 40 with the core's EPOCH_40_STEADFAST_ROLL (sweep H 2026-09-14, row
## `Steadfast`); to 44 with the core's EPOCH_44_SURGE_MARK (#958, sweep C
## row `Surge Mark` — the once-per-activation pick); to 46 with the core's
## EPOCH_46_DISINTEGRATE_REGEN (sweep E 2026-09-14, row `Disintegrate` — the
## Regeneration heal refused the way the table refuses it).
## (sweep E 2026-09-14, row `Battleborn` — the plain name joins the die leg);
## to 44 with the core's EPOCH_44_SURGE_MARK (#958, sweep C row `Surge Mark`
## — the once-per-activation pick); to 47 with the core's
## EPOCH_47_RENDING_SHOOTING_AURA (sweep G 2026-09-14, row `Rending when
## Shooting Aura` — the aura's grants_rule lands on the shooting profiles).
## The frozen gate of the Vanguard FREE placement (epoch 16, the sweeps A/C fix):
## "anywhere fully within 9\"" is a free choice, not a push toward the enemy.
## Below it the recorded directional push replays. The core's own gate reads the
## frozen `EPOCH_16_FREE_PLACEMENT` (acts.rs); this mirror never re-dates itself.
const EPOCH_16_FREE_PLACEMENT := 16
## The frozen gate of the Surge-when-Shooting SCOPE (epoch 17, the sweep B fix):
## Surge when Shooting scope: the bonus hits stay on the shooting
## profiles, the melee twin stays silent. Below it the entry replays the
## unscooped walk every corpus was recorded with. The core's own gate reads the
## frozen `EPOCH_17_SURGE_SCOPE` (acts.rs); this mirror never re-dates itself.
const EPOCH_17_SURGE_SCOPE := 17
## The frozen gate of the SURGE MARK (epoch 44, the sweep C fix, #958): "Once
## per activation, before attacking, pick one enemy unit within 18\" in line of
## sight, which friendly units get Surge against once." Below it the entry
## replays the permanent self-Surge every recorded game was stamped with. The
## core's own gate reads the frozen `EPOCH_44_SURGE_MARK` (acts.rs); this
## mirror never re-dates itself.
const EPOCH_44_SURGE_MARK := 44
## The frozen gate of the unit-level terrain debuffs (epoch 27, the sweep A
## fix — rows `Dangerous Terrain Debuff` / `Difficult Terrain Debuff`): a rule
## the unit CARRIES bites the same way the cell it crosses does — the
## once-per-move Dangerous test (p.12) and the p.11 difficult cap / cost.
## Below it the debuff is inert, exactly what every recorded game played.
## The core's own gate reads the frozen `EPOCH_27_TERRAIN_DEBUFF` (acts.rs);
## this mirror never re-dates itself.
const EPOCH_27_TERRAIN_DEBUFF := 27
## The frozen gate of the Unstoppable-in-Melee CLAMP (epoch 35, sweep C — row
## `Unstoppable in Melee`): the core ignores all
## negative to-hit modifiers on its MELEE attacks — the table's melee strike
## clamp reads the name exactly, while the volley clamps keep the plain weapon
## flag. Below it the name fires only its Regeneration half (its Lacerate
## alias), exactly what every recorded game played. The core's own gate reads
## the frozen `EPOCH_35_UNSTOPPABLE_MELEE` (acts.rs); this mirror never
## re-dates itself.
const EPOCH_35_UNSTOPPABLE_MELEE := 35
## The frozen gate of the SURGE LOW window (epoch 50, the sweep F fix — row
## `Great Sergeant`): "each unmodified hit roll of 5 or 6" — the plain
## auto-hit entry's printed `surge_low: 5` widens the bonus to the 5s, the
## ungated sentinel over_in (-1) opens the consumers' distance gate at every
## reach, melee 0.0" included. Below it the entry replays the 6s-only read
## every recorded game was stamped with. The core's own gate reads the
## frozen `EPOCH_50_SURGE_LOW` (acts.rs); this mirror never re-dates itself.
const EPOCH_50_SURGE_LOW := 50
## The frozen gate of the GROUNDED PROTECTION fold (epoch 56, the sweep F fix
## — row `Grounded Protection`): `Regeneration | ignore_target=5,
## all_models=true, terrain_within_in=1` — the alias fold holds the
## terrain-gated target aside and the save-moment verdict (majority within
## 1" of terrain, the Shielded twin's read) resolves it. Below it the alias
## replays the flat 5+ fold every recorded game was stamped with. The core's
## own gate reads the frozen `EPOCH_56_GROUNDED_PROTECTION` (acts.rs); this
## mirror never re-dates itself.
const EPOCH_56_GROUNDED_PROTECTION := 56
## The frozen gate of the PRECISION MARKERS trio (epoch 61, wave 6 2026-09-15 —
## PRECISION_TEXT_2026-09-15 §3-§5): Precision Spotter (once per activation,
## 4+ on the tray, 30", the spot_markers pool), Precision Tag (once per game,
## 24", the tag_markers pool, +1 to hit per removed marker) and Precision
## Target (once per game, 18", a duration-"game" attackers-side mod record —
## +X for EVERY friendly attack, never spent). Below it the three placeholder
## entries carry no marker params at all. The core's own gate reads the frozen
## `EPOCH_61_PRECISION_MARKERS` (acts.rs); this mirror never re-dates itself.
const EPOCH_61_PRECISION_MARKERS := 61
## The frozen gate of the MELEE HEIGHT rule (epoch 63, heights B1-b 2026-09-27, GF/AoF
## Advanced Rules v3.5.1 p.9 "Who Can Strike"): a melee pair must be within 4" vertically,
## not just 2" horizontally. The table applies this rule UNCONDITIONALLY (table truth, not
## a corpus-gated behaviour) and every recorded corpus has y = 0 (no replay changes), so
## `rules_epoch` stayed at 61 in that PR.
## This constant is kept for reference only. The core's own gate reads the frozen
## `EPOCH_63_MELEE_HEIGHT` (acts.rs).
const EPOCH_63_MELEE_HEIGHT := 63
## The frozen gate of the `spawn_profiles` header map (epoch 8, design §3.6): a record
## stamped below it writes no map, exactly like every record written before it.
## Bumped to 48 in the same diff as the core's EPOCH_48_CASTER_BOOST (wave 6
## 2026-09-14, CASTER_SEAM row 1 — the cast sub-phase spends boost tokens like
## the table; the leg's earlier reservation 45 was renumbered to CURRENT+1 at
## the rebase per the epoch rules). Bumped to 50 in the same diff as the
## core's EPOCH_50_SURGE_LOW (sweep F 2026-09-14, row `Great Sergeant` — the
## printed 5-6 window is no longer dead data on the table's stamp loop), then
## to 51 with the core's EPOCH_51_CASTER_INTERFERENCE (wave 6 2026-09-14,
## CASTER_SEAM row 2 — the OPPOSING casters within 18" LoS spend tokens to
## lower the announced cast one step per token, paid before the roll; the
## boost pool's opposing-side mirror), then to 52 with the core's
## EPOCH_52_UTILITY_SPELLS (CASTER_SEAM row 5 + port 3 — the cast sub-phase
## maps the expressible utility-kind spell archetypes), then to 54 with the
## core's EPOCH_54_DEFENSE_RATING (#976 — the Shielded walk's Defense(X)
## rating), then to 55 with the core's EPOCH_55_FORTIFIED_AURA (sweep F
## 2026-09-14, row `Fortified Aura` — the aofs/gff aura entries'
## lost_if_bearer_killed/max_picks are read on both layers; renumbered
## 53 -> 55 at the second rebase, the gate refuses any new constant below
## the live epoch).
## core's EPOCH_54_DEFENSE_RATING (sweep E 2026-09-14, row `Defense` — the
## Shielded walk takes the bonus from the rule's rating), then to 55 in the
## same diff as the core's EPOCH_56_GROUNDED_PROTECTION (sweep F 2026-09-14,
## row `Grounded Protection` — the within-1" verdict is no longer dead data
## on the Regeneration fold), then to 58 with the core's
## EPOCH_58_PRECISION_DEBUFF (precision text sweep 15.09., row
## `Precision Debuff` — the once-per-activation -1 to-hit debuff is gated
## and the record fold names itself on both layers).
## on the Regeneration fold), then to 57 with the core's
## EPOCH_60_GROUNDED_STEALTH (D-STEALTH 15.09. — Grounded Stealth's -1 to be
## hit reads the per-model within-1" terrain predicate on both layers; the
## table's cover-cell approximation is dropped).
## on the Regeneration fold).
## Wave 3 batch B moves this stamp to 65 with EPOCH_65_MELEE_TRUTH, batch C to 66 with
## EPOCH_66_DISTANCE_TRUTH, batch D to 67 with EPOCH_67_MARKERS_BURSTS (D42/W3-4/D19/D20),
## batch E to 68 with EPOCH_68_MODIFIER_SUM (D21 modifier arithmetic), B8 to 69 with
## EPOCH_69_HERO_FOLD (the trainer's arena hero fold; this table's capture already matched it), the
## tray-exact series to 70 with EPOCH_70_TRAY_EXACT (the core now plays this table's casualty order,
## Takedown, Guarded over 9" and Counter) and turns the AI climb on (heights B2, CoreActivation.climb_on),
## and the Rapid Charge Mark writer to 71 with EPOCH_71_RAPID_CHARGE_MARK (#845, the Mark lands on the marked enemy),
## and the 29.10.2026 play-test fixes to 72 with EPOCH_72_PLAYTEST_RULES (A1 Lacerate keeps Regeneration,
## A2 wounds at half strength test morale, A4 Deadly rolls all X Regeneration dice before the cap),
## and the rules 3.6 wave (0.3.15) to 73 with EPOCH_73_V36, the one epoch of the whole wave,
## and the AI's paid climb (#2608 and its core port) to 74 with EPOCH_74_CLIMB_COST,
## and the core ports of three table repairs (#2612, #2613, #2615) to 75 with EPOCH_75_TABLE_FIXES,
## and the move fixes (Great Musician spent, Speed Feat only on a move, Grounded Speed by majority) to 76
## with EPOCH_76_MOVE_FIXES, and the #183 charge cap to 77 with EPOCH_77_CHARGE_CAP, and the core twin of the
## flier cut (#2827, applied by the table since its merge) to 78 with EPOCH_78_FLIER_CUT, and the core EV's
## move stamp (FAB-A5) to 79 with EPOCH_79_EV_MOVED_ROUND, and Cumbersome in the core rollouts to 80 with
## EPOCH_80_ROLLOUT_CUMBERSOME, and a Shaken unit's auto-failed morale test keeping a once morale buff to 81 with
## EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF, and a bypass rolling by name against a wound-ignore rule not named Regeneration to 82 with
## EPOCH_82_IGNORE_BY_NAME.
## The lone hero as the shot target is stamped 83 with EPOCH_83_LONE_HERO_TARGET, and differently named wound-ignore rules rolling one
## after the other 84 with EPOCH_84_IGNORE_GROUPS, and a weapon's own Indirect opening a step volley's target gate to 85 with
## EPOCH_85_INDIRECT_GATE, the played volley's distance honouring the vertical reach to 86 with EPOCH_86_VOLLEY_HEIGHT_REACH, and the
## table counting a move's Dangerous test on the route the models walked to 87 with EPOCH_87_WALKED_DANGEROUS.
## The split group at a lone hero is stamped 88 with EPOCH_88_SPLIT_LONE_HERO.
## Two profiles of one weapon sharing their sighted bearers is stamped 89 with EPOCH_89_SHARED_BEARERS.
## A joined hero rolling one Battleborn recovery with its host is stamped 90 with EPOCH_90_JOINED_ONE_RECOVERY.
## A melee fatiguing the unit's joined heroes with it is stamped 91 with EPOCH_91_JOINED_HERO_FATIGUE.
## The melee cause groups (Regenerative Strength token wounds before the strikes, the Self-Destruct casualty order, the charge-reach
## endpoints and Melee Shrouding band, Counter / Destructive / Piercing Hunter in melee) are stamped 92 with EPOCH_92_MELEE_CAUSES.
## The AI skirting Dangerous ground (a plain move's goal read and the sideways re-plan), the 3.6 faction folders resolving their rules
## and the volley's spell rider switched off are stamped 93 with EPOCH_93_DANGER_RULES_RIDER.
## The rule gates that name line of sight asking the core's per-model sight on the live board are stamped 119 with
## EPOCH_119_RULE_SIGHT (118 is reserved by the move-door trim).
## The Regroup gather as a legal action of one band (as close as possible, short of an enemy's 1") is stamped 133 with
## EPOCH_133_REGROUP_BEST_EFFORT.
## The owner's wound picks that finish the wounded Tough model first (p.15) are stamped 137 with EPOCH_137_TOUGH_OWNER_PICKS.
## A joined hero whose host is destroyed activating on its own (Advanced 3.6.0 p.14) is stamped 139 with
## EPOCH_139_LONE_HERO_ACTIVATES.
## Mixed-wounds Reanimation reading standing max wounds from the tail of wounds_max and aligning automatic
## restores to their own max-wounds slots (#4293) is stamped 140 with EPOCH_140_REANIMATION_TAIL_WOUNDS.
## Rules-3.6 Indirect lifting sight-blocker cover on Takedown picks while keeping terrain cover (#1937) is stamped
## 141 with EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT.
## Solo arrivals refresh all live blockers after human placement from EPOCH_142_SOLO_ARRIVAL_BLOCKERS.
## Two human sides alternate successful Ambush placements from EPOCH_143_AMBUSH_ALTERNATION.
## The live AI deployment door picks enemy bases as whole-side deployment does (mission gates, Scout, Vanguard)
## from EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER.
## Piercing Frenzy and Regenerative Strength keep separate Growth balances from EPOCH_145_GROWTH_BALANCES.
## Surviving chargers pull back to a 1" gap where possible from EPOCH_146_POST_MELEE_SEPARATION.
## Martial Prowess keeps the starting army allowance from EPOCH_147_MARTIAL_PROWESS_START.
## A joined Unstoppable when Shooting Aura covers its host without a range pick from EPOCH_148_JOINED_SHOOTING_AURA.
## A Quick Shot carrier's human Rush may declare a shot from EPOCH_149_HUMAN_QUICK_SHOT.
## Martial Prowess and Inquisitorial Agent check every living joined hero from EPOCH_150_MARTIAL_PROWESS_MEMBERS.
## Hit & Run and Harassing need a weapon fired or a melee from EPOCH_151_HIT_AND_RUN_ATTACK.
## Aircraft add 30" to Advance (a Shaken Aircraft flies only those 30") from EPOCH_152_AIRCRAFT_ADVANCE.
## Darkborn needs most living models for its reach penalties from EPOCH_153_DARKBORN_MAJORITY.
## Aircraft fly over units and terrain and cannot engage in melee from EPOCH_154_AIRCRAFT_PASSAGE.
## Smash & Grab traps deal 2D3 hits (two raw D6 halved up) from EPOCH_155_TRAP_HITS.
## Dangerous Terrain rolls Regeneration before allocation from EPOCH_156_DANGEROUS_REGENERATION.
## Indirect requires a declared Hold (not a stationary Advance or Rush) from EPOCH_157_INDIRECT_DECLARED_HOLD.
## Aircraft post-flight volleys measure closest living base edges from EPOCH_158_AIRCRAFT_VOLLEY_EDGE_GAP.
## Range and proximity run between closest living model bases from EPOCH_159_CLOSEST_BASE_MEASURING.
## Cast payments must cover the spell's printed cost from EPOCH_160_CAST_UNDERPAID.
## Fatigued chargers price zero Impact / Heavy Impact EV from EPOCH_161_FATIGUED_IMPACT_EV.
## Move gate and Regroup allow 3" coherency across elevations (>1" step) from EPOCH_162_ELEVATION_COHERENCY.
## Joined hero and host share base-contact engagement in rest_illegal from EPOCH_163_JOINED_ENGAGED.
## Sandbox slabs and container ledges join climbable ledges from EPOCH_164_CLIMB_LEDGES.
## Spell Accumulator and Spell Conduit enforce other-unit / non-Shaken caster scope from EPOCH_165_SPELL_LENDER_UNITS.
## Brace(X) stacks across living carriers in unit + joined heroes from EPOCH_166_BRACE_STACKS.
## Human Empire Good Fighter (+1 melee hit) reads its faction row from EPOCH_167_HUMAN_EMPIRE_GOOD_FIGHTER.
## Utility token-drain spells drain up to 2 tokens host-first and reserve them from EPOCH_168_SPELL_TOKEN_DRAIN.
## Deep Hypnosis / Seductive Invocation run the Mind Control morale test and 6" push from EPOCH_169_MORALE_TEST_SPELLS.
## Coordinated Aggression / Ancestral Guidance place attackers-side once-marks from EPOCH_170_MARKED_TARGET_SPELLS (171 unused).
## Stateless drag Difficult-terrain check unifies Aircraft / Difficult Terrain debuff from EPOCH_172_DRAG_DIFFICULT_UNIFY.
## Indirect Mark / Triangulation Bots / Nature's Guidance need a declared Hold from EPOCH_173_INDIRECT_MARK_HOLD.
## Firefight / AoF: Skirmish 3.6.1 army-book rules and Immobile go live from EPOCH_174_SPINOFF_361.
## AoF: Skirmish roll-off winner may choose any of the four table edges from EPOCH_175_AOFS_DEPLOY_ANY_EDGE.
## Firefight / AoF: Skirmish spin-off army-book rows (Enhanced X, partial rows) go live from EPOCH_176_SPINOFF_ROWS.
## AoFS Saurians Reliable when Shooting stamps ranged weapons Reliable from EPOCH_177_RELIABLE_WHEN_SHOOTING.
## Consolidation Dangerous-terrain tests roll the whole unit's remaining wounds from EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT.
## Caster(X) permits at most one try per spell per activation across all five systems from EPOCH_179_CASTER_ONCE_PER_SPELL.
## Takedown offers joined Heroes and resolves any pick as a unit of [1] (own Stealth/Defense) from EPOCH_180_TAKEDOWN_HERO.
## A charge or volley named at a joined Hero engages its host's unit (Hero takes wounds last) from EPOCH_181_JOINED_HERO_TARGET_HOST.
## Berserker Frenzy (GF: Firefight) marks its picked enemies for the next friendly melee from EPOCH_182_GFF_MELEE_MARK.
## The casualty pick keeps a unit of two models with a joined Hero coherent from EPOCH_183_CHAIN_CASUALTY_COUNT.
## Cursed Stride, Summoned Vipers, Aura of Pestilence and Desert Storm put their terrain mark on the target from EPOCH_184_TRAY_TERRAIN_MARK.
## Terrifying Fury and Searing Heat roll their morale test at the table from EPOCH_185_TRAY_FATIGUE_TEST.
## Corrode Weapons, Elemental Form and Psy-Emowerment change AP for one attack from EPOCH_186_TRAY_AP_ONCE.
## The solo opponent places its objective markers by the Solo & Co-op procedure from EPOCH_187_SOLO_OBJECTIVE_SQUARES.
## The solo opponent picks its next unit by three deployment-edge sections from EPOCH_188_AI_ACTIVATION_SECTIONS.
## A picking skirmish aura hands its rule to every unit it picked from EPOCH_189_SKIRMISH_AURA_RECIPIENTS.
## A solo defender sets up the Raid, Rescue, Last Stand and VIP Escort marker by the book from EPOCH_190_MISSION_MARKER_SPOTS.
## The Smash & Grab defender sets up every objective marker from EPOCH_191_SMASH_GRAB_DEFENDER_PLACES.
## Takedown offers the Hero joined to the unit it hits, shooting and in melee, from EPOCH_192_TAKEDOWN_JOINED_HERO_PICK.
## Unstoppable weapons ignore the target's shooting range cuts from EPOCH_193_UNSTOPPABLE_RANGE_CUTS.
## A picked unit still in reserve keeps a skirmish aura when its bearer falls from EPOCH_194_AURA_RESERVE_PICKS_KEEP.
## Brute Courage and Thrust in Melee are read by the core from EPOCH_195_V361_UNREAD_UNIT_RULES.
## The 3.6.1 Counter in Melee, Bane in Melee and Enhanced Shadowborn Buffs take effect from EPOCH_196_V361_BUFF_GRANTS.
## Skirmish auras pick their units before the first unit deploys from EPOCH_197_AURA_PICKS_BEFORE_DEPLOYMENT.
## A grant for shooting or for melee stays in its own phase, and Dash moves at the end of the activation, from EPOCH_198_GRANT_SCOPE.
## Quick Shot Mark and the Increased Shooting Range Buff and Mark take effect once from EPOCH_199_MARK_GRANTS.
static var rules_epoch: int = 199
## The live activation identity the Ethereal placement band penalty is keyed to (MOR-19b): the
## Solo AI advances it once per activation, the Teleport beat stamps the unit's
## `teleport_activation` with it, and the band pass prices the -6"/-6" only while the two are
## equal. Equality only — no ordering — so a stale stamp from an earlier activation never leaks
## into a later one. Pure input for the band pass; nothing consumes or erases it.
static var activation_serial: int = 0
## The tray-exact series' one bump, mirrored for the table-side gate it carries (the AI climb).
const EPOCH_70_TRAY_EXACT := 70
## The play-test fixes' mirror for the GDScript twins (AiEv, AiSpell, BattleSim); the core's gate reads the
## frozen `EPOCH_72_PLAYTEST_RULES` (acts.rs). The table's own dice (#1911/#1912/#1914) are not gated.
const EPOCH_72_PLAYTEST_RULES := 72
## The rules 3.6 wave's mirror of the core's frozen `EPOCH_73_V36` (acts.rs): every 3.6 behaviour change in
## the GDScript twins gates on it, nobody bumps again inside the wave, and corpus recordings from main are
## frozen from this bump until the release tag.
const EPOCH_73_V36 := 73
## The core's frozen `EPOCH_74_CLIMB_COST` (acts.rs): from it the trims after the AI's priced walk pay the climb (GF
## p.11, `SoloController.climb_cost_on`, `opts["climb_cost"]`). Records stamped 73 replay with the flat trims.
const EPOCH_74_CLIMB_COST := 74
## The core's frozen `EPOCH_75_TABLE_FIXES` (acts.rs): the table applies the three repairs from 73, the core from 75,
## so a record stamped 75 is the first whose core replay carries them. Nothing in the table gates on it.
const EPOCH_75_TABLE_FIXES := 75
## The core's frozen `EPOCH_76_MOVE_FIXES` (acts.rs): from it the AI spends its once-per-game Speed Feat only on an
## activation that moves (`SoloController._settle_speed_feat`) and asks Grounded Speed of the majority of the unit
## (`SoloController.move_bands_for_unit`); the core spends the Great Musician +1" with the buffed unit's next move.
## Records stamped 75 or below replay with the old readings.
const EPOCH_76_MOVE_FIXES := 76
## The core's frozen `EPOCH_77_CHARGE_CAP` (acts.rs, #183): from it no charging model's retraced trail outruns its
## 12" (or 6" difficult) band (`SoloController.charge_cap_on`), in the execution and in the declaration probe.
## Records stamped 76 or below replay the uncapped charge trails.
const EPOCH_77_CHARGE_CAP := 77
## The core's frozen `EPOCH_78_FLIER_CUT` (acts.rs): the core cuts a flier's end off forbidden ground on its own route,
## as `SoloController._cut_fliers_to_rest_legal` does. Nothing in the table gates on it.
const EPOCH_78_FLIER_CUT := 78
## The core's frozen `EPOCH_79_EV_MOVED_ROUND` (acts.rs): the core's sim shoot EV reads the target's move stamp, as
## `BattleSim._held_for` does. Nothing in the table gates on it.
const EPOCH_79_EV_MOVED_ROUND := 79
## The core's frozen `EPOCH_80_ROLLOUT_CUMBERSOME` (acts.rs): the core rollout menu restricts a Cumbersome unit to
## Hold or a plain Advance, as `AiPlanner._policy_candidates` does. Nothing in the table gates on it.
const EPOCH_80_ROLLOUT_CUMBERSOME := 80
## The core's frozen `EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF` (acts.rs): the core keeps a once morale buff through a Shaken unit's
## auto-failed morale test, as the core morale step does (#2804). Nothing in the table gates on it.
const EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF := 81
## The core's frozen `EPOCH_82_IGNORE_BY_NAME` (acts.rs): the core rolls a bypassed wound against a wound-ignore rule that is not
## named Regeneration, as `_solo_ignore_wounds` does. Nothing in the table gates on it.
const EPOCH_82_IGNORE_BY_NAME := 82
## The core's frozen `EPOCH_83_LONE_HERO_TARGET` (acts.rs): a volley at a host with no models left is shot and saved as
## its living joined hero (the holder `CoreActivation.chain_holder` names). Nothing in the table gates on it.
const EPOCH_83_LONE_HERO_TARGET := 83
## The core's frozen `EPOCH_84_IGNORE_GROUPS` (acts.rs): the core rolls differently named wound-ignore rules one after the other, as
## `_solo_ignore_wounds` does. Nothing in the table gates on it.
const EPOCH_84_IGNORE_GROUPS := 84
## The core's frozen `EPOCH_85_INDIRECT_GATE` (acts.rs): the core lets a weapon's own Indirect open the pooled target gate of a step
## volley, as the table's per-shot sight count does. Nothing in the table gates on it.
const EPOCH_85_INDIRECT_GATE := 85
## The core's frozen `EPOCH_86_VOLLEY_HEIGHT_REACH` (acts.rs): the core measures the played volley's modifier distance with the table's vertical
## reach (`CoreActivation.melee_gap_in`). Nothing in the table gates on it.
const EPOCH_86_VOLLEY_HEIGHT_REACH := 86
## The core's frozen `EPOCH_87_WALKED_DANGEROUS` (acts.rs): `SoloController._execute_move` counts the Dangerous test on the walked (retraced) route.
const EPOCH_87_WALKED_DANGEROUS := 87
## The core's frozen `EPOCH_88_SPLIT_LONE_HERO` (acts.rs): a split group aimed at a host with no models left is shot as its
## living joined hero (the holder `CoreActivation.chain_holder` names). Nothing in the table gates on it.
const EPOCH_88_SPLIT_LONE_HERO := 88
## The core's frozen `EPOCH_89_SHARED_BEARERS` (acts.rs): two profiles of one weapon share their sighted living
## bearers in the core volley, as the table's `_solo_resolve_ai_volley` split already does. Nothing in the table gates on it.
const EPOCH_89_SHARED_BEARERS := 89
## The core's frozen `EPOCH_90_JOINED_ONE_RECOVERY` (acts.rs): the playout's round boundary rolls one Battleborn-family
## recovery per joined pair, as the table's `_solo_battleborn_recovery` already does. Nothing in the table gates on it.
const EPOCH_90_JOINED_ONE_RECOVERY := 90
## The core's frozen `EPOCH_91_JOINED_HERO_FATIGUE` (acts.rs): the melee marks the host's joined heroes Fatigued with it, as the
## table's `_solo_set_fatigued` already does. Nothing in the table gates on it.
const EPOCH_91_JOINED_HERO_FATIGUE := 91
## The core's frozen `EPOCH_92_MELEE_CAUSES` (acts.rs): the melee cause groups of Plan E, all of them already what the table does.
## Nothing in the table gates on it.
const EPOCH_92_MELEE_CAUSES := 92
## The core's frozen `EPOCH_93_DANGER_RULES_RIDER` (acts.rs): (1) #3090 part 2, a plain move's Dangerous exception reads the unit's
## goal, and a plan that still crosses Dangerous retries with the goal shifted sideways (`SoloController._execute_move`); (2) the
## 3.6 faction folders resolving their rules (the table's registry already does, nothing to gate here); (3) the volley's legacy
## spell rider off (`BattleSim.resolve`, the cast-phase-off branch).
const EPOCH_93_DANGER_RULES_RIDER := 93
## The core's frozen `EPOCH_94_PARITY_BATCH` (acts.rs): the thirteen table-vs-core differences that sat behind `PENDING_EPOCH_*` placeholders (flying move-through,
## Versatile pick on the modified to-hit, inline Deadly, exact striker labels, heightfield reads, casualty ties in f32, joined hero moved stamp, Shaken mirror,
## Deadly stops, zero-move stamp, own-unit Indirect, Slayer Mark grant, melee Mark scope). Where the table has its own side of one it reads this constant.
const EPOCH_94_PARITY_BATCH := 94
## The core's frozen `EPOCH_95_PARITY_BATCH` (acts.rs): the five table-vs-core differences that sat behind `PENDING_EPOCH_*` placeholders (cover from sight blockers, a volley's
## Deadly wounds stopping once the target is dead, the volley's declared Defense, no spell stacking, no Unpredictable die without a weapon in reach). Where the table
## has its own side of one it reads this constant.
const EPOCH_95_PARITY_BATCH := 95
## The core's frozen `EPOCH_96_PARITY_BATCH` (acts.rs): the twelve table-vs-core differences that sat behind `PENDING_EPOCH_*` placeholders (unit Imprecise, unit
## Bane aliases, Takedown Shot per model, the spotter's roll record, Enhanced Primal needing Primal, the Enhanced always-alias, Enhanced Vinci one pick, Bane Mark,
## no volley out of reach, the Reanimation spot, the planned consolidation, the plain Hit & Run step). Where the table has its own side of one it reads this constant.
const EPOCH_96_PARITY_BATCH := 96
## The core's frozen `EPOCH_97_WIPED_TO_HIT_DECLARED` (acts.rs): when a Deadly weapon of a volley kills the target's last model, the weapons
## still to fire keep the target's to-hit penalties as declared (Stealth family, Evasive family, Aircraft, the Artillery target). Nothing in
## the table gates on it; the human table path already applies the penalty.
const EPOCH_97_WIPED_TO_HIT_DECLARED := 97
## The core's frozen epoch-98 batch (acts.rs): `EPOCH_98_FIREFIGHT_CHAIN` (a Firefight unit's coherency chain is 9 in),
## `EPOCH_98_SKIRMISH_HERO` (the skirmish Hero aura: every friendly Hero within 6 in, no Tough minimum, Heroes never join units) and
## `EPOCH_98_COMMAND_GAINS` (Banner, Musician, Sergeant and Great Banner reach their unit from the list's gains). Nothing in the table
## gates on them; they mirror the core's live epoch.
const EPOCH_98_FIREFIGHT_CHAIN := 98
const EPOCH_98_SKIRMISH_HERO := 98
const EPOCH_98_COMMAND_GAINS := 98
## The core's frozen `EPOCH_99_SKIRMISH_BLAST` (acts.rs): in the two skirmish games a Blast's hits beyond the target's models spread to
## the target side's units within 3 in. Nothing in the table gates on it; it mirrors the core's live epoch.
const EPOCH_99_SKIRMISH_BLAST := 99
## The core's frozen `EPOCH_100_SKIRMISH_JUMP` (acts.rs): in the two skirmish games a drop of over 3 in and up to 6 in, or a gap, is a
## jump with one die per inch at 2+; a failed jump falls. Nothing in the table gates on it; it mirrors the core's live epoch.
const EPOCH_100_SKIRMISH_JUMP := 100
## The core's frozen `EPOCH_101_SKIRMISH_PUSH` (acts.rs): in the two skirmish games an attacker may push a unit its attack left Shaken.
## Nothing in the table gates on it; it mirrors the core's live epoch.
const EPOCH_101_SKIRMISH_PUSH := 101
## The core's frozen `EPOCH_102_CASUALTY_CHAIN` and `EPOCH_103_COMMAND_BANNER` (acts.rs): a gff casualty order keeps the 9 in chain;
## an AoF: Skirmish command group's Banner and Musician reach the picked units and live with their bearer. Nothing in the table gates
## on them; they mirror the core's live epoch.
const EPOCH_102_CASUALTY_CHAIN := 102
const EPOCH_103_COMMAND_BANNER := 103
## The core's `EPOCH_105_ZONE_BASE_EDGE` (acts.rs): the epoch below the tier hand-over - the old leg its tests pin.
const EPOCH_105_ZONE_BASE_EDGE := 105
## The core's `EPOCH_106_CORE_TIERS` (acts.rs, plan step 27-pre): from it the terrain line carries a generated board's
## ledges (`_tiers_for_line`).
const EPOCH_106_CORE_TIERS := 106
## The core's `EPOCH_107_RUIN_LEDGES` (acts.rs, plan step 27-pre-R): from it a free ruin's floors are ledges to the core's
## move check. Nothing in the table gates on it; it mirrors the core's constant for the tests.
const EPOCH_107_RUIN_LEDGES := 107
## The core's `EPOCH_110_EDITION_361` (acts.rs): from it the ledger carries `act_moved_round` (ruling R2).
const EPOCH_110_EDITION_361 := 110
## The core's `EPOCH_113_ZONE_LAYOUT` (acts.rs): from it a deployed loose unit stands on the footprint the placer
## checked (`SoloController._place_unit_at`'s "deploy" leg, `deployment::place_deployed_models`).
const EPOCH_113_ZONE_LAYOUT := 113
## The core's `EPOCH_114_ARRIVAL_LAYOUT` (acts.rs): from it a unit arriving from reserve stands on the footprint its
## arrival spot was checked with (`SoloController._finish_reserve_arrival` -> `_place_unit_at`'s "arrival" leg).
const EPOCH_114_ARRIVAL_LAYOUT := 114
## The core's `EPOCH_113_CHARGE_CLOSE_IN` (mv/step.rs): from it every charging model closes in by its own leftover and the
## pile-in reads the same close-in (`SoloController.charge_close_in` / `close_in_models`).
const EPOCH_113_CHARGE_CLOSE_IN := 113
## The core's `EPOCH_114_DELAYED_ACTION` (pass_turn.rs): from it the core's own alternation (selfplay `_play_round`)
## carries the Delayed Action pass step this table plays at every epoch (`main._solo_run_both_ai_round`).
const EPOCH_114_DELAYED_ACTION := 114
## The core's `EPOCH_136_ROUND_START_ORDER` (acts.rs): from it the round start runs recovery and the arrivals before the
## growth sweep (`NmlCore.round_start_beats`), round 1 included (`NmlCore.opening_growth_after_arrivals`).
const EPOCH_136_ROUND_START_ORDER := 136
## The core's `EPOCH_145_GROWTH_BALANCES` (acts.rs): from it the model's ignored-wound share is kept apart from the
## unit's Growth markers for the rules core.
const EPOCH_145_GROWTH_BALANCES := 145
## Mirror of the core's `EPOCH_161_FATIGUED_IMPACT_EV` (core/nml-core/src/acts.rs): GF/AoF Core Rules v3.6.1
## (Impact) — a Fatigued charger rolls no Impact or Heavy Impact dice in the melee EV estimate (`AiEv.impact_ev`).
## Earlier epochs keep the legacy estimate behaviour.
const EPOCH_161_FATIGUED_IMPACT_EV := 161
## Mirror of the core's `EPOCH_175_AOFS_DEPLOY_ANY_EDGE` (175): AoFS Advanced 3.6.1 lets the
## roll-off winner choose any one table edge. The table offers the four edges from this epoch on.
const EPOCH_175_AOFS_DEPLOY_ANY_EDGE := 175
## Second Wind uses are recorded separately for each army from this epoch.
const EPOCH_199_MARK_GRANTS := 199
## Mirror of the core's `PENDING_EPOCH_MARKER_SPOTS` (270): printed mission marker spots and Ambush's defender first.
const PENDING_EPOCH_MARKER_SPOTS := 270
## Mirror of the core's `PENDING_EPOCH_AOFR_BLOCK_MOVE`: from it an AoF: Regiments square or rectangular base carries
## its own width and depth to the core (`BattleSim._unit_profile`, `SoloController._deploy_base_rows`).
const EPOCH_AOFR_BLOCK_MOVE := 201
## Mirror of the core's `PENDING_EPOCH_AOFR_CHARGE_ALIGN`: from it a charging block aligns to its target, and may name a
## target it has no way to reach (`CoreActivation.may_name_short`).
const EPOCH_AOFR_CHARGE_ALIGN := 205
## Mirror of the core's `PENDING_EPOCH_DANGEROUS_MORALE_END` (244): from it the table defers its own Dangerous-wound
## morale to the activation's end and keeps the pending wounds and final receipt across a rejoin.
const EPOCH_DANGEROUS_MORALE_END := 244
## Mirror of the core's `PENDING_EPOCH_CASTER_GROUP` (246): from it a joined Hero's cast measures from the Hero.
const EPOCH_CASTER_GROUP := 246
## Mirror of the core's `PENDING_EPOCH_WAY_TO_MARKER`: from it a marker order hands the move door the whole band.
const EPOCH_WAY_TO_MARKER := 261
## Mirror of the core's `PENDING_EPOCH_JOINED_MOVEMENT`: from it the members of a joined unit (GF / AoF) answer for their
## own movement rules.
const EPOCH_JOINED_MOVEMENT := 248
## Mirror of the core's `PENDING_EPOCH_JOINED_EXTRA_MOVES`: from it a placement before the attack moves only the members
## of a joined unit that have the rule.
const EPOCH_JOINED_EXTRA_MOVES := 249
## Mirror of the core's `PENDING_EPOCH_REGIMENT_STEP_WITHOUT_TURN`: from it a block takes the step after a volley without a turn.
const EPOCH_REGIMENT_STEP_WITHOUT_TURN := 263
const SPAWN_PROFILES_EPOCH := 8

static var _max := 5000
static var _count := 0
## The Caster Group caster the core's board of this activation carries (`_core_plan`'s filled plain): unit id -> live
## slot, written into the recorded act state so a replay casts from the same model, also when nobody chose.
static var _casters: Dictionary = {}


static func _dump_stream() -> FileAccess:
	if not _checked:
		_checked = true
		var dir := OS.get_environment("NML_ACT_DUMP")
		if dir != "" and DirAccess.dir_exists_absolute(dir):
			_stream = FileAccess.open(dir.path_join("acts.jsonl"), FileAccess.WRITE)
			var cap := OS.get_environment("NML_ACT_DUMP_MAX")
			if cap != "":
				_max = maxi(int(cap), 0)
	return _stream


## NML-1073 M2-0b: true once NML_ACT_DUMP is set (the same cached check
## begin()/finish() use) — AiPlanner reads this to guard ALL search-trace
## bookkeeping so the search stays byte-identical AND allocation-free when
## the seam is off.
static func active() -> bool:
	return _dump_stream() != null


## Pre-pick capture (INPUT): call right after the un-activated-pool loop and
## BEFORE the core search. Returns {} when the env seam is off
## or the line cap is already hit — the caller's finish() then no-ops too.
## `school_world` (NML-1073 M3-0): optional SchoolTerrain dict, used only as
## a terrain fallback when `terrain_cb` is invalid.
static func begin(state: Dictionary, me: int, pool: Array, terrain_cb: Callable,
		school_world: Dictionary = {}, owner: int = 0) -> Dictionary:
	_casters.clear()
	var f := _dump_stream()
	if f == null or _count >= _max:
		return {}
	if not _header_written:
		_header_written = true
		f.store_line(JSON.stringify(_header_line(state, terrain_cb, school_world), "", true, true))
		f.flush()   # a same-process reader (the unit test) must see the header without a close()
	var pool_keys: Array = []
	for k in state["units"]:
		if pool.has((state["units"][k] as Dictionary)["unit"]):
			pool_keys.append(str(k))
	var plain: Dictionary = BattleSim.state_to_plain(state, false)
	_stamp_gate_reads(state, plain)
	var out := {"kind": "act", "round": int(state["round"]), "player": me,
		"statics": {"opener_seat": AiPlanner.opener_seat, "playout_search": AiPlanner.playout_search,
			"fit_mode": false, "playout_net": {},
			"policy_mode": AiPlanner.policy_mode},
		"state": plain,
		"charge_gate": (state.get("charge_illegal", Callable()) as Callable).is_valid(),
		"charge_illegal": _charge_illegal_matrix(state),
		"charge_illegal_grid": _charge_illegal_grid(state), "pool": pool_keys}
	if owner > 0 and owner != me:
		out["owner"] = owner
	return out


## The caster slots the core's board of this activation carries (`_core_plan`'s filled plain, `fill_casters_in_plain`):
## the recorded act state takes them, so a replay casts from the same model, also when nobody chose.
static func note_casters(plain: Dictionary) -> void:
	_casters.clear()
	for uid in plain.get("units", {}):
		var row: Dictionary = plain["units"][uid]
		if row.has("caster_bearer"):
			_casters[str(uid)] = int(row["caster_bearer"])


## Post-pick write (OUTPUT): call once the final core pick is settled.
## `pending` is begin()'s return value — {} (env off / cap hit) is a silent no-op.
static func finish(pending: Dictionary, pick: Dictionary) -> void:
	if pending.is_empty() or _stream == null or _count >= _max:
		return
	var recorded: Dictionary = (pending.get("state", {}) as Dictionary).get("units", {})
	for uid in _casters:
		var su: Variant = recorded.get(uid)
		if su is Dictionary and not (su as Dictionary).has("caster_bearer"):
			(su as Dictionary)["caster_bearer"] = int(_casters[uid])
	_casters.clear()
	pending["pick"] = _flatten_vec3(pick)
	# Search-trace bookkeeping: read once, then reset so the next activation
	# never carries this one's stale trace forward.
	pending["trace"] = AiPlanner.trace
	AiPlanner.trace = {}
	_stream.store_line(JSON.stringify(pending, "", true, true))
	_stream.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## NML-1073 M5: the MINIMAL line for an activation the planner never PICKED. A side's LAST
## un-activated unit takes _select_ai_unit's one-unit shortcut, above the planner block, so
## begin()/finish() never ran for it — 1428 of 7106 activations (20.1%) in the 168-game reference
## corpus. Without this line acts.jsonl is not a thinner sample of the table, it is a BIASED one,
## and the dice tap's "act" ordinal points at the previous pick's line for every one of them.
## No state and no search trace: there is none to record. SoloController guards the call with its
## own ordinal flag, so a planner-picked activation never gets both kinds of line.
## No-op when the seam is off, when the line cap is hit, or before the header exists (line 1 must
## stay the header; a game whose very FIRST activation is auto-played would otherwise start the
## file with an act line, which no reader expects).
static func auto(act: int, round_no: int, player: int, unit: String, action: int, owner: int = 0) -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written:
		return
	var row := {"kind": "auto", "act": act, "round": round_no,
		"player": player, "unit": unit, "action": action}
	if owner > 0 and owner != player:
		row["owner"] = owner
	f.store_line(JSON.stringify(row, "", true, true))
	f.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## NML-1152 B14 step 1 (Bounding — the table RECORDS the die, the twin REPLAYS it when
## present): one line per controller-seeded Bounding placement roll (solo_controller.gd's
## bounding_rule block), appended to the SAME acts.jsonl stream — necessarily AFTER the
## "act"/"auto" line for this ordinal, since the roll happens inside _act(), once the pick
## (finish()) already flushed. Joined by "act" at replay time exactly the way SPLIT FIRE's
## shots.jsonl record joins its per-shot aim onto the pick's action (dice_gate.py
## inject_split_aim) — never rewrites an already-written line. No-op when NML_ACT_DUMP is
## unset, the header never got written, or the line cap is hit.
static func traced(act: int, tag: String, faces: Array, plus: int, bonus_in: float, unit := "") -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written:
		return
	var line := {"kind": "traced", "act": act, "tag": tag, "faces": faces, "plus": plus, "bonus_in": bonus_in}
	if not unit.is_empty():
		line["unit"] = unit   # the member who rolled, where squad and joined Hero roll each for himself
	f.store_line(JSON.stringify(line, "", true, true))
	f.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## The members' start rolls of one activation, a row each: all of them or, where the row limit would cut them, none. One bearer
## alone on record would replay the other one without his inches and keep a fresh roll from him.
static func traced_rolls(act: int, own: Dictionary) -> void:
	if not _rows_fit(act, own.size(), "start rolls"):
		return
	for key in own:
		traced(act, "bounding_d3", [], int(own[key]), float(own[key]), str(key))


static func _rows_fit(act: int, rows: int, what: String) -> bool:
	if _dump_stream() == null or not _header_written or _count + rows <= _max:
		return true
	push_warning("AiActRecorder: the %d %s of act %d do not fit under the row limit, none recorded" % [rows, what, act])
	return false


## The members of a joined unit (`keys`) that were set down before the attack, a row each, all or none as above. Without them a replay sets
## down everybody who may go (the core's `placement::CHOSEN`).
static func placed_members(act: int, keys: Array) -> void:
	for key in keys if _rows_fit(act, keys.size(), "placed members") else []:
		traced(act, "placed", [], 0, 0.0, str(key))


## AI-G4 H1a (rules 3.6, EPOCH_73_V36): the units the activation's CAST LEG changed (and, from the activation's start,
## its own dangerous-terrain test), {uid: {alive, shaken, wounds[, keep, of, reach, grants]}},
## as a line of its own joined by `act` (the act line was flushed before the activation ran and is never
## rewritten). The replay gates cut the cast and spell rolls and start the core from this state. No-op
## below epoch 73, when NML_ACT_DUMP is unset, before the header exists, or when the line cap is hit.
## `grants` (F-PRE-TOKENS) = the rule names the cast leg added to the unit's spell records (see `granted_names`).
static func pre(act: int, units: Dictionary) -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written or rules_epoch < EPOCH_73_V36:
		return
	f.store_line(JSON.stringify({"kind": "pre", "act": act, "units": units}, "", true, true))
	f.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## F-PRE-TOKENS (rules 3.6, EPOCH_73_V36): the rule names a unit's spell records grant ("Bane when Shooting"), in
## placement order. The cast leg only APPENDS records, so the names it added are the tail past the act-start count; the
## replay gates put each one back as the ledger buff the table's token is (the core reads it, #2500).
static func granted_names(records: Array) -> Array:
	var names: Array = []
	for rd in records:
		var rule := str((rd as Dictionary).get("grants_rule", ""))
		if not rule.is_empty():
			names.append(rule)
	return names


## F-PHANTOM (rules 3.6, EPOCH_73_V36): the activation of `act` RAN - the table's executor played the unit. The act line
## is written when the planner PICKS, so a pick the table never plays (the game ends first: gf_1000_net_004 act 20,
## gf_1000_net_009 act 25, gf_1000_net_022 act 27) has a line and no marker, and the replay gates skip it. A line of its
## own joined by `act`. No-op below epoch 73, when NML_ACT_DUMP is unset, before the header exists, or at the line cap.
static func played(act: int) -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written or rules_epoch < EPOCH_73_V36:
		return
	f.store_line(JSON.stringify({"kind": "played", "act": act}, "", true, true))
	f.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## The verb the table EXECUTED when its own gates turned the
## planner's pick into another one (a planned Hold that walks into range as an Advance), as a line of its own joined
## by `act` - the act line carries the pick and was flushed before the activation ran. The replay gates play `verb`.
## The target(s) the executed volley really fired at are a separate `kind:"volley"` line written after the volley's
## per-weapon aimed groups are fixed (`executed_volley`), so a post-move retarget or a split fire is not reduced to
## the pick's target. No-op below epoch 73, when NML_ACT_DUMP is unset, before the header exists, or at the line cap.
static func executed_verb(act: int, verb: int, planned: int) -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written or rules_epoch < EPOCH_73_V36:
		return
	f.store_line(JSON.stringify({"kind": "verb", "act": act, "verb": verb, "planned": planned}, "", true, true))
	f.flush()   # a same-process reader (the unit test) must see the line without a close()
	_count += 1


## The unit ids the executed volley really fired at, joined by `act` to the act and `verb` lines (additive, epoch 73+):
## `targets` is every aimed group in the table's order, so more than one id means split fire. Empty records that a
## corrected shooting action fired no volley, clearing the pick's own target. Older records have no line.
static func executed_volley(act: int, targets: Array) -> void:
	var f := _dump_stream()
	if f == null or _count >= _max or not _header_written or rules_epoch < EPOCH_73_V36:
		return
	var ids: Array = []
	for t in targets:
		var id := str(t)
		if not ids.has(id):
			ids.append(id)
	f.store_line(JSON.stringify({"kind": "volley", "act": act, "targets": ids}, "", true, true))
	f.flush()
	_count += 1


## NML-1010 wave C gate (C9.2): one line per ROUND END into `rounds.jsonl` beside acts.jsonl.
## `pre` = the board captured BEFORE the table's round-end referee ran (seize, carry step,
## destroy step, VP), as the same plain an act line carries; `post` = the ledger the referee
## left (`owners` from the overlay, the rest from SoloController's mission statics). The core
## replays `pre` through its own referee and must reach `post` exactly
## (core/nml-core-py/tools/mission_referee_gate.py). A file of its own, so no acts.jsonl
## reader ever meets a new line kind. No-op when NML_ACT_DUMP is unset.
static func round_end(round_no: int, pre_state: Dictionary, owners: Array) -> void:
	if _dump_stream() == null:
		return
	if _rounds == null:
		_rounds = FileAccess.open(OS.get_environment("NML_ACT_DUMP").path_join("rounds.jsonl"),
			FileAccess.WRITE)
		if _rounds == null:
			return
	var pre: Dictionary = BattleSim.state_to_plain(pre_state, false)
	_stamp_gate_reads(pre_state, pre)
	var post := {"owners": owners.duplicate(),
		"markers_meta": SoloController.mission_markers.duplicate(true),
		"vp": [int(SoloController.mission_vp[0]), int(SoloController.mission_vp[1])],
		"destroy_seq": [int(SoloController.mission_destroy_seq[0])]}
	_rounds.store_line(JSON.stringify({"round": round_no, "pre": pre, "post": post}, "", true, true))
	_rounds.flush()


## NML-1073 M2-0: closes the stream at a GAME's end (arena_match.gd) or a TEST's
## end (after_test) — flushed and closed where the writer stands, not left to
## process teardown. Resets every cached static so a later begin() reopens a
## fresh file+header cleanly. (M2-0b measurement: this stream is NOT the
## exit-134 heap corruption — that is AiPlanner's leaf stash. Closing it here
## stays right on its own terms: the file is complete when the game ends.)
## The planner's own statics are AiPlanner.close()'s job; callers close both.
static func close() -> void:
	if _stream != null:
		_stream.flush()
		_stream.close()
	_stream = null
	if _rounds != null:
		_rounds.close()
	_rounds = null
	_checked = false
	_header_written = false
	_count = 0
	_casters.clear()
	# The resolver closure binds its owner (main / the test suite). Leaving it in
	# this static past that owner's death is the exit-134 heap-corruption class
	# documented at the top of ai_planner_act_recorder_test.gd — release it HERE,
	# where the writer stands, not at process teardown.
	spawn_profile_resolver = Callable()
	# D-MISSIONS: the fresh-file contract — a later begin() must not inherit the
	# previous game's mission. The table re-arms this every game; the arena's env
	# door re-reads the environment on the same fallback path.
	mission_id = ""


## D-MISSIONS: the table's write seam — main.gd calls this once per game
## (_solo_apply_mission_if_chosen), "" included, so a game started without a
## mission resets rather than inherits. Lower-cased like the arena's env door
## (tools/arena_match.gd) so both doors read the same vocabulary; validation
## happens at stamp time against MissionCatalog.mission_ids.
static func set_mission(id: String) -> void:
	mission_id = str(id).strip_edges().to_lower()


## 0a finding: pick.action.dest (and runner_up.action.dest) is a raw Vector3 —
## JSON.stringify would write that as its native "(x, y, z)" STRING, not a
## parsable number array, unlike every other Vector3 this recorder writes via
## BattleSim._plain_vec3 (the SAME per-vector helper, applied recursively here
## since a Vector3 can surface anywhere under `pick`).
static func _flatten_vec3(v: Variant) -> Variant:
	if v is Vector3:
		return BattleSim._plain_vec3(v)
	if v is Dictionary:
		var out := {}
		for k in (v as Dictionary):
			out[k] = _flatten_vec3((v as Dictionary)[k])
		return out
	if v is Array:
		var out: Array = []
		for e in (v as Array):
			out.append(_flatten_vec3(e))
		return out
	return v


static func _header_line(state: Dictionary, terrain_cb: Callable, school_world: Dictionary = {}) -> Dictionary:
	var profiles := {}
	for key in state["units"]:
		# NML-1073 M2-5b: STATIC data only. Every field of _unit_profile that a
		# live game rewrites (special_rules, tough, caster_value, item_grants,
		# attached_hero_rules, the two SoloController bonuses that used to be
		# stamped on here) travels per ACTIVATION instead — see
		# BattleSim.unit_profile_dyn and _stamp_gate_reads below. A reader that
		# takes one of those off this table replays a deployment-time reading.
		profiles[str(key)] = BattleSim._unit_profile(
			(state["units"][key] as Dictionary)["unit"])
	var reg_system := ""
	for key in profiles:
		var gs := str((profiles[key] as Dictionary).get("game_system", ""))
		if not gs.is_empty():
			reg_system = gs
			break
	# F12 (analysis/SILENT_FAILURES_2026-09-13.md): WHICH mechanics registry
	# answered this game's lookups, and whether it loaded at all — the same
	# silence the core's rules_for ends in when its file is missing or
	# unparseable. The first unit's game_system picks the map ("" folds to
	# DEFAULT_SYSTEM exactly as every lookup did).
	var reg_slug := RulesRegistry.normalize_system(reg_system)
	var reg_state := RulesRegistry.registry_state(reg_slug)
	var head := {"kind": "header", "profiles": profiles, "terrain": _terrain_line(terrain_cb, school_world),
		# NML-1126: rule-TEXT provenance for THIS game. The special-rule descriptions the
		# description-driven move modifiers read (movement_range_controller.gd) are fetched
		# live from the army-forge API at import; a failed fetch used to leave the map empty
		# and the game played on with different movement bands and said nothing (NML-1114).
		# `rule_text_ok` false means at least one fetch failed, so the profiles above were
		# built WITHOUT the text — a reader must treat this game as a different corpus, not
		# as a noisy sample of the same one. `rule_text_source` is "api" once any description
		# landed, "none" when none did (also the reading for a trainer game that never
		# imported an army). Additive: every other key on this line is unchanged.
		"rule_text_ok": OPRApiClient.rule_text_ok,
		"rule_text_source": OPRApiClient.rule_text_source,
		# NML-1115: WHICH texts. `rule_text_source` says whether the prose came off the
		# network; this says which pinned set answered. The army-forge books drift weekly
		# (79 of the 87 the pools use were at 3.5.3, 8 at 3.5.2, one edited upstream the day
		# before), so two corpora recorded a week apart against the live API are not the same
		# corpus and nothing on this line used to say so. `sha256` is the snapshot manifest's
		# digest over its per-file digests; both fields stay "" for an API game, which is
		# itself the reading. Additive: every other key on this line is unchanged.
		"books": {"source": OPRApiClient.rule_text_source,
			"sha256": OPRApiClient.snapshot_sha256,
			"generated": OPRApiClient.snapshot_generated},
		# F12: the mechanics-registry stamp, next to the rule-text stamp above —
		# the sha names the file that answered, the slug which one, and the flag
		# whether it loaded at all. sha256 "" + registry_empty true = nothing
		# answered, the F12 reading. Additive: new keys only.
		"registry_sha": str(reg_state.get("sha256", "")),
		"registry_empty": bool(reg_state.get("empty", true)),
		"registry_system": reg_slug,
		# The core's search stops every root rollout right after the opener, so the scripted tail's
		# knobs (horizon, tail caps, round-end bookkeeping, blend weights, next-round opener) are not stamped.
		# The leaf's eval (held-marker arm, points weighting, no threat after the last round) is the core's
		# only eval, so eval_variant, strength_by_points and no_end_threat are not stamped either; nor are
		# the shipped menu legs and routed root moves (menu_wide, menu_all_targets, menu_advance_obj_shoot,
		# charge_needs_path, route_root), which are the core's own menu now. The imagination's table-fidelity
		# rules (the aifix reply/morale fixes and the inventory fixes) are always on in the core, so they are
		# not stamped either.
		"knobs": {"top_k": AiPlanner.top_k_default(),
			"playout_margin": AiPlanner.close_margin(), "playout_rich": AiPlanner.playout_rich(),
			"seam_cast": BattleSim.cast_phase_enabled(), "seam_spacing": BattleSim.spacing_enabled(),
			# NML-1073 M5 BUG-3: the Rust seam reads its `Seams::hero_attach` out of THIS key
			# (nml-core-godot/src/plain.rs knobs_of), so an NML_CORE=1 game folds the same way the
			# GDScript pool does. CAVEAT: the header is stamped ONCE per game, so a MIXED-seat A/B
			# arm (fold on one side only) must run with NML_CORE unset — the GDScript path reads the
			# knob per pick and is always seat-correct.
			"hero_attach": BattleSim.hero_fold_enabled(),
			# NML-1129: the ENGAGE half of that same fold — whether THIS game's imagination
			# measured a landed charge's engage gap over both sides' models INCLUDING attached
			# heroes (BattleSim._engage_gap_in, battle_sim.gd:791), the way the table does
			# (main.gd:7970 -> CoreActivation.melee_gap_in). It rides `hero_attach` and
			# has no switch of its own, so this stamp IS that reading. The Rust twin's own
			# `engage_fold` (core/nml-core/src/acts.rs) reads an ABSENT key as OFF — a header
			# that predates this key was recorded before the fold existed (the same reading
			# `BattleSim.engage_fold_vintage` pins for the GDScript replay), so it replays the
			# host-only engage gap and host-only weapon set it was recorded with.
			"engage_fold": BattleSim.hero_fold_enabled(),
			# NML-1103 (#448): the table's resolution counts CONDITIONAL AP (Shatter/Tear/
			# Disintegrate/...) — BattleSim._profiles_of stamps `cond_ap` on every profile and
			# there is no switch to turn it off, so the constant `true`. Inert for the Rust seam
			# (plain.rs `knobs_of` reads no such key, like `dice`); it exists so a reader can
			# tell a post-#448 corpus from an older one without dating the file.
			"cond_ap": true,
			# Tray census side finding (03.10.): the table ALWAYS rolls the p.10 morale test after a
			# non-charge activation's dangerous-terrain losses (main.gd:1092-1098); the Rust twin runs
			# it only when this key is on (DEFECT_LEDGER #12, an absent key reads OFF), so the live
			# planner (_core_plan reads THIS header) predicted a game without it. No switch here: the
			# constant `true`. A corpus recorded before the key still replays without the test.
			"dangerous_end_morale": true,
			# The search's root menu drops a move whose landing the core's move door would refuse (overlap, inside 1" of an
			# enemy, out of coherency, off the board): the planner never picks a move the table could only hold. No switch
			# here: the constant `true`. A corpus recorded before the key replays its recorded menus row for row.
			"legal_roots": true,
			# NML-1073 M5 D1-B7: which RESOLVER produced this corpus row. The table has only
			# one — every combat die goes through main._solo_tray_roll — so this side is the
			# constant "table"; the fast trainer stamps the same key from its own `dice` knob
			# (selfplay.py `DICE_MODES`), whose default is still "expected". A reader can then
			# tell an expected-value corpus from a real-dice one without guessing at the file
			# name. Inert for the Rust seam: plain.rs `knobs_of` reads no such key.
			"dice": "table",
			# NML-1134: which RULE VOCABULARY this corpus's board rows were slotted with
			# (data/encoder_rule_vocab_v1.json, shared with the Rust twin). The vocabulary is
			# APPEND-ONLY, so an older version is a prefix of a newer one and a replay only has
			# to truncate to it; a header WITHOUT this key predates the stamp and reads as
			# version 2 (`nml_core.vocab_version_of_header`, core/nml-core/src/acts.rs).
			"rule_vocab_version": BattleSim.RULE_VOCAB_VERSION,
			# #638: the RULES EPOCH this game played under. The core reads it from
			# exactly this key (`read_act_header` -> `Knobs::rules_epoch`,
			# core/nml-core/src/acts.rs) and an ABSENT key reads back as `0`, which
			# puts a replay on the pre-epoch branch of every `rule_on` gate — the
			# dangerous-terrain branch at core/nml-core/src/dice.rs (`0 < 3`) is the
			# one that surfaced it: a replay of act 51 of a reference game reproduces
			# byte-exact only when it is forced to `rules_epoch: 7`. The recorder has
			# carried the number since the Spawn gate (`rules_epoch` above) but never
			# stamped it, so every arena reference bundle recorded so far replays
			# through the legacy branches and the gate's 200/200 proves the OLD rules.
			# Additive: a header written before this key still parses and still reads
			# `0`, so every older corpus keeps replaying exactly as it did.
			# The pool clock knob, ONLY when its env var is set
			# (AiPlanner.clock_knobs), so an unset game writes exactly the keys above.
			"rules_epoch": rules_epoch}.merged(AiPlanner.clock_knobs()).merged(AiPlanner.brain_breadth_stamp(), true).merged(AiPlanner.table_fidelity_stamp())}
	# D8a: additive, and only when the harness armed the rulebook generator — an unset
	# run's header keeps exactly the keys it had before.
	if not objectives_stamp.is_empty():
		head["objectives"] = objectives_stamp
	# Spawn PR 1/2: additive, and only when a living Spawn carrier exists at
	# epoch >= 8 — every header written before this map (or without a Spawn
	# carrier on the table) keeps exactly the keys and bytes it had (§3.1/§6).
	var spawn_profiles := _spawn_profiles(state)
	if not spawn_profiles.is_empty():
		head["spawn_profiles"] = spawn_profiles
	# D-MISSIONS: the mission stamp, written UNCONDITIONALLY — an absent key
	# would read as "predates the stamp" to every reader (the same reading
	# ActHeader::mission_id gives old recordings). Format addition like
	# `books`: a new key, readers built before it parse the header unchanged.
	# Field names are the core's own (`id`/`family`/`scoring`, the Mission
	# struct in acts.rs) — NOT the arena result file's "name".
	head["mission"] = _mission_stamp()
	return head


## D-MISSIONS: the header's mission stamp — {id, family, scoring}. Sources in
## order: the table's setter (mission_id), the arena selector's env door
## (`NML_MISSION`, strip + lower, the same read tools/arena_match.gd makes),
## then the catalog default "duel" — an id the catalog does not know falls
## back, never to an empty string or a dropped key. family/scoring ride along
## from the catalog so a reader grades without re-opening it (get_mission's
## own DUEL fallback covers a missing catalog file).
static func _mission_stamp() -> Dictionary:
	var mid := mission_id
	if mid.is_empty():
		mid = OS.get_environment("NML_MISSION").strip_edges().to_lower()
	if not MissionCatalog.mission_ids().has(mid):
		mid = "duel"
	var m := MissionCatalog.get_mission(mid)
	var stamp := {"id": mid, "family": str(m.get("family", "face_off")),
		"scoring": str(m.get("scoring", "end"))}
	if bool(m.get("roles", false)):   # NML-1010 D2b: Attack & Defend only — every other header stays as is
		stamp["rounds"] = int(m.get("rounds", 4))
		if not SoloController.mission_roles.is_empty():
			stamp["role_p1"] = "attacker" if int(SoloController.mission_roles["attacker"]) == 1 else "defender"
	return stamp


## Spawn PR 1/2 (design docs/archive/plans/SPAWN_DESIGN_2026-09-08.md §3.1): the NAMED copy's
## profile rides the header so a record stays self-contained — the LOADER must never
## resolve names from an army book (books are not part of a record), so the RECORDER
## resolves at EXPORT time, before any Spawn beat has fired. One entry per
## (state unit key, Spawn rule string) a living carrier carries: the unit itself and
## every attached hero are carriers in their own right (main._solo_try_spawn's member
## walk), the rule string read per MODEL the way the beat reads it. An unresolvable
## entry is dropped LOUDLY (rules-must-log), never replaced by the carrier's profile.
## Empty when the gate is closed (rules_epoch < SPAWN_PROFILES_EPOCH), no resolver is
## wired, or no carrier exists — an empty result writes NO key at all, byte-identical.
static func _spawn_profiles(state: Dictionary) -> Dictionary:
	if rules_epoch < SPAWN_PROFILES_EPOCH or not spawn_profile_resolver.is_valid():
		return {}
	var out := {}
	for key in state["units"]:
		var carrier: GameUnit = (state["units"][key] as Dictionary)["unit"]
		for raw in _spawn_rule_strings(carrier):
			var stamp: Dictionary = spawn_profile_resolver.call(carrier, str(raw))
			if stamp.is_empty():
				push_warning("[recorder] spawn_profiles: '%s' on %s resolved to no profile — dropped, NOT substituted" % [str(raw), str(key)])
				continue
			out["spawn:%s:%s" % [str(key), str(raw)]] = stamp
	if not out.is_empty():
		print("[recorder] spawn_profiles: %d entries" % out.size())
	return out


## The distinct `Spawn(<name> [<n>])` / `Split(<name> [<n>])` rule strings any
## alive model of the carrier or its attached heroes carries (a reserve carrier
## is skipped — the beat offers to STANDING units only, main.gd's
## SoloController.unit_in_reserve gate). SPLIT step 1: the Split family rides
## the SAME template seam — the named copy's profile must reach the header
## under `spawn:<carrier>:<Split string>`, or the core can never know X and a
## silent name-match fallback is the #823 fidelity break.
static func _spawn_rule_strings(carrier: GameUnit) -> Array:
	var seen := {}
	for value: GameUnit in [carrier] + carrier.get_attached_heroes():
		if value == null or bool(value.unit_properties.get("ambush_reserve", false)):
			continue
		for model in value.get_alive_models():
			for raw in ((model as ModelInstance).properties.get("special_rules", []) as Array):
				var base := RulesRegistry.base_rule_name(str(raw))
				if base == "Spawn" or base == "Split":
					seen[str(raw)] = true
	return seen.keys()


## Reaches the live TerrainOverlay the same way SoloController's terrain_type_at
## Callable does: main.gd binds a lambda over its `terrain_overlay` member, so
## the Callable's bound object (get_object()) IS the main node. null when there
## is no overlay wired (headless tests, no terrain_type_at seam).
static func _terrain_line(terrain_cb: Callable, school_world: Dictionary = {}) -> Variant:
	if not terrain_cb.is_valid():
		return _school_terrain_line(school_world)
	var owner_obj: Object = terrain_cb.get_object()
	if owner_obj == null or not ("terrain_overlay" in owner_obj):
		return null
	var ov = owner_obj.get("terrain_overlay")
	if ov == null:
		return null
	return terrain_line_of(ov)


## `_terrain_line` of the overlay `ov` itself: the board the game header carries, which the core's sight reads too
## (`TerrainOverlay.sight`).
static func terrain_line_of(ov) -> Dictionary:
	var cells: Array = []
	for k in (ov.grid_cells as Dictionary):
		var c := k as Vector2i
		cells.append([c.x, c.y, int(ov.grid_cells[k])])
	var sandbox: Array = []
	for s in ov._sandbox_shapes():
		var sd := s as Dictionary
		var c: Vector2 = sd["c"]
		var he: Vector2 = sd["he"]
		var piece := {"c": [c.x, c.y], "he": [he.x, he.y], "yaw": float(sd["yaw"]), "type": int(sd["type"])}
		var slabs: Array = []   # a multi-storey free ruin's floor slabs (step 22c); no key when it has none
		for sl in sd.get("slabs", []):
			var sc: Vector2 = sl["c"]
			var sh: Vector2 = sl["he"]
			slabs.append({"c": [sc.x, sc.y], "he": [sh.x, sh.y], "yaw": float(sl["yaw"]), "y0": float(sl["y0"]),
				"y1": float(sl["y1"])})
		if not slabs.is_empty():
			piece["slabs"] = slabs
		sandbox.append(piece)
	# World-space wall segments, metres, [[ax,ay],[bx,by]] per segment.
	var walls: Array = _flatten(ov.get_wall_segments_world()) \
		if ov.has_method("get_wall_segments_world") else []
	var line := {"cells": cells, "sandbox": sandbox, "walls": walls,
		"cell_params": {"table_size_feet": [ov.table_size_feet.x, ov.table_size_feet.y],
			"grid_rotation_degrees": float(ov.grid_rotation_degrees),
			"grid_size_inches": ov.GRID_SIZE_INCHES, "inches_to_meters": ov.INCHES_TO_METERS}}
	if rules_epoch >= EPOCH_73_V36:
		line["containers"] = _container_boxes(ov)
	line.merge(_tiers_for_line(ov, rules_epoch))
	_add_board_cells(line)
	return line


## GEN-8: the generated board's cover cells (`board_cells` of `tiers_of_board`) join the line's `cells`; the overlay's
## own cell wins on the same grid cell. No board = no key: the line keeps its bytes.
static func _add_board_cells(line: Dictionary) -> void:
	var board: Array = line.get("board_cells", [])
	line.erase("board_cells")
	if board.is_empty():
		return
	var own := {}
	for c: Array in line["cells"]:
		own[Vector2i(int(c[0]), int(c[1]))] = true
	for c: Array in board:
		if not own.has(Vector2i(int(c[0]), int(c[1]))):
			(line["cells"] as Array).append([int(c[0]), int(c[1]), int(c[2])])


## Plan step 27-pre: a generated board's ledges for the terrain line - `{"tiers", "solid_cells"}` of the board on the table
## (main's `generated_board()`, main being the overlay's ancestor: its seed and theme, through `NmlCore.boardgen_tiers`, the
## core's `to_plain`) from
## `EPOCH_106_CORE_TIERS`; {} below it or with no generated board, so that line keeps its bytes.
static func _tiers_for_line(ov: Object, epoch: int) -> Dictionary:
	# main owns the overlay: the nearest ancestor that answers `generated_board` (the tree's current scene is not main
	# under every runner, so it is not asked)
	return tiers_at_epoch(generated_board_of(ov), epoch)


## The generated board on the table `ov` stands on (main's `generated_board()`), {} for none.
static func generated_board_of(ov: Object) -> Dictionary:
	var n: Node = ov as Node if ov is Node else null
	while n != null and not n.has_method("generated_board"):
		n = n.get_parent()
	return n.call("generated_board") if n != null else {}


## `tiers_of_board` from `EPOCH_106_CORE_TIERS` on; {} below it (the line a record before it played keeps its bytes).
static func tiers_at_epoch(board: Dictionary, epoch: int) -> Dictionary:
	return tiers_of_board(board) if epoch >= EPOCH_106_CORE_TIERS else {}


## The ledges of `board` (`{"seed", "theme"}`, main's `generated_board()`) and its cover cells as `board_cells` (GEN-8):
## {} for no board or a result without tiers.
static func tiers_of_board(board: Dictionary) -> Dictionary:
	if board.is_empty():
		return {}
	var core := ClassDB.instantiate("NmlCore") as Object
	var t: Dictionary = core.call("boardgen_tiers_of", str(board.get("layout", "")), int(board.get("version", -1))) \
		if bool(board.get("from_layout", false)) else GeneratedBoard.tiers(board)   # GEN-15: a board laid from its carried
	# layout, else its seed - both as the board's generator version reads them (an older board code keeps its board)
	if not t.has("tiers"):
		return {}
	var out := {"tiers": t["tiers"], "solid_cells": t["solid_cells"]}
	if not (t.get("cells", []) as Array).is_empty():   # GEN-8: the board's cover classes, for _add_board_cells
		out["board_cells"] = t["cells"]
	return out


## F-CONT (rules 3.6, EPOCH_73_V36, lead ruling D5): the placed containers' exact 6x3 boxes `{c, he, yaw}` in world
## metres — `TerrainOverlay._blocker_obbs`, the list the table's sight keeps while it drops the painted cells under
## each box. The core (sight.rs `zones_of_at`) builds a solid 2.5" volume from them. An overlay without the list = [].
static func _container_boxes(ov: Object) -> Array:
	var out: Array = []
	for ob in (ov.get("_blocker_obbs") if "_blocker_obbs" in ov else []):
		var c: Vector2 = ob["c"]
		var he: Vector2 = ob["he"]
		out.append({"c": [c.x, c.y], "he": [he.x, he.y], "yaw": float(ob["yaw"])})
	return out


## NML-1073 M3-0: core_selfplay has no TerrainOverlay node — its board is a
## SchoolTerrain world dict (school_terrain.gd:generate, cells/n over the FIXED
## 6x4ft school table). Same header SHAPE as the overlay branch above (so
## act_recheck's terrain_at_from_plain reads either the same way): no sandbox
## (SchoolTerrain has none), no rotation (the school layout never rotates).
## Walls (table-realism, 04.10.): the same layout raises the table's ruin walls on
## an overlay, but a SchoolTerrain world carries none, so this line wrote `[]` and a
## trainer reading the bank planned and moved on a wall-less table. A world that
## brings its overlay's walls (`world["walls"]`, the overlay branch's exact shape:
## get_wall_segments_world() flattened, world metres) hands them through; a world
## without the key keeps `[]`, so every board and corpus written before is unchanged.
static func _school_terrain_line(world: Dictionary) -> Variant:
	if world.is_empty():
		return null
	var cells: Array = []
	for k in (world["cells"] as Dictionary):
		var c := k as Vector2i
		cells.append([c.x, c.y, int(world["cells"][k])])
	return {"cells": cells, "sandbox": [], "walls": world.get("walls", []),
		"cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
			"grid_size_inches": SchoolTerrain.CELL_IN, "inches_to_meters": SchoolTerrain.IN2M}}


## charge_illegal(attacker, victim, gap_in, attacker_centre, victim_centre) for
## every ordered pair of distinct alive units on opposite sides — the exact
## call shape AiPlanner._best_charge uses (ai_planner.gd ~:1190-1200). {} when
## the state carries no charge_illegal seam (lab fixtures, old snapshots).
static func _charge_illegal_matrix(state: Dictionary) -> Dictionary:
	var out := {}
	var cb: Callable = state.get("charge_illegal", Callable())
	if not cb.is_valid():
		return out
	for ak in state["units"]:
		var asu: Dictionary = state["units"][ak]
		if int(asu["alive"]) <= 0:
			continue
		for vk in state["units"]:
			if vk == ak:
				continue
			var vsu: Dictionary = state["units"][vk]
			if int(vsu["alive"]) <= 0 or int(vsu["player"]) == int(asu["player"]):
				continue
			var gap := maxf(BattleSim.dist_in(asu["positions"], vsu["positions"]) - BattleSim.CONTACT_IN, 0.0)
			out["%s|%s" % [str(ak), str(vk)]] = bool(cb.call(asu["unit"], vsu["unit"], gap,
				AiPlanner._centre(asu), AiPlanner._centre(vsu)))
	return out


## Snapshot each army once. Earlier recordings repeated the computer's count on every unit.
static func second_wind_counts(rule_state: Dictionary, round_no: int, computer: int) -> Dictionary:
	var counts := {}
	for slot in rule_state["second_wind_start"]:
		var seat := int(slot) if rules_epoch >= EPOCH_199_MARK_GRANTS else computer
		counts[slot] = SoloController.second_wind_uses(rule_state, round_no, seat, computer)
	return counts


## NML-1073 M2-0d: the per-unit LIVE reads SoloController.charge_candidate_illegal makes
## (solo_controller.gd:1434-1447) that state_to_plain does not already carry, written into the
## PLAIN unit dicts so BattleSim.charge_illegal_plain can answer the gate for an ARBITRARY
## imagined gap — the root pair matrix below can only answer the root one.
##   charge_probe_r      _move_base_radius_m(_moving_models(u)) (:4735/:4915). NOT state["radii"]:
##                       capture (:1176) writes the unit's OWN alive models, the gate measures
##                       unit + attached heroes and floors at DEFAULT_BASE_RADIUS_M.
##   charge_no_difficult the core's Strider/Flying exemption (GF v3.6.1 pp.1-2).
##   shroud              [penalty_in, floor_in] the core applies (activation::target_shroud); absent when
##                       the victim carries no rule of the Melee-Shrouding family.
## Per ACT, not in the once-written header: all three drift in a live game (models die, an
## attached hero joins or falls), and the gate reads them fresh on every activation.
##
## NML-1073 M2-5b: `prof` joins them — BattleSim.unit_profile_dyn, the DYNAMIC half of the
## header profile (special_rules, tough, caster_value, item_grants, attached_hero_rules,
## shooting_range_bonus). Same argument, one level up: the
## header is written once per GAME, and a hero that dies mid-game silently froze the host's
## inherited rules in it. Written for EVERY unit of every act, so a reader never has to guess
## whether an absent key means "unchanged" or "not recorded".
static func _stamp_gate_reads(state: Dictionary, plain: Dictionary) -> void:
	var units: Dictionary = plain["units"]
	for key in state["units"]:
		var pu: Dictionary = units.get(str(key), {})
		if pu.is_empty():
			continue
		var u: GameUnit = (state["units"][key] as Dictionary)["unit"]
		pu["charge_probe_r"] = _move_base_radius_of(u)
		# Live rosters carry Array[String]. The binding also accepts dictionary entries in an untyped array.
		var rules: Array = []
		rules.assign(AuraPicks.kept_rules(u))
		pu["charge_no_difficult"] = CoreActivation.rules_core().charge_ignores_difficult(rules)
		pu["prof"] = BattleSim.unit_profile_dyn(u)
		var sh := _melee_shroud_params(u, pu["prof"]["item_grants"])
		if not sh.is_empty():
			pu["shroud"] = sh
		pu["ledger"] = _ledger_of(u)
		var su: Dictionary = state["units"][key]
		var slot := str(int(su.get("owner", u.unit_properties.get("player_id", 0))))
		if state.get("second_wind_start", {}).has(slot):
			pu.ledger["second_wind_start"] = int(state.second_wind_start[slot])
			pu.ledger["second_wind_uses"] = state.second_wind_uses[slot]


## NML-1152 step 10: the per-unit LEDGERS the table keeps BETWEEN activations — absent from
## every other part of state_before, which is one activation's plain snapshot. dice_gate.py
## replays one act at a time from a fresh Rust `State`, whose matching fields (`State.buffs`
## #489, `hit_and_run_round` #493, `vs_mark_round`) always start EMPTY/-1, so an accumulating
## rule (a buff banked two activations ago, a once-per-round move already spent) silently
## vanishes on replay — Growth Markers' first divergence ("port target 5 vs table 4", #498)
## is exactly one missing marker. {} (never a missing key) for a unit with nothing recorded,
## the SAME "written for every unit of every act" contract `_stamp_gate_reads` already keeps
## above — append-only, so a reader built before this key exists still parses every old line.
##   buffs              the durable mirror of main._solo_spell_mods (main.gd:3521-3560,
##                       unit_properties["spell_records"]) verbatim — the table's own record
##                       shape, so recording it needs no translation.
##   hit_and_run_round  unit_properties["hit_and_run_round"] (solo_controller.gd:9657) — Hit &
##                       Run's once-per-round consumption flag (#493).
##   vs_mark_round      unit_properties["vs_mark_round"] (main.gd:16751) — Unstoppable Mark's
##                       once-per-round flag, the utility-buff bridge's enemy-side seam (#489).
##   delayed_action_round  unit_properties[DELAYED_ACTION_STAMP] (solo_controller.gd:7969) —
##                       Delayed Action's once-per-round Pass Turn stamp. Without it the core's
##                       own pass step (rollout.rs) replays every act with the pass UNSPENT and
##                       may grant a second one in a round this table already closed — the #493
##                       shape, one layer over.
##   growth             sum of every "Growth Markers" rule's marker count the unit carries
##                       (unit_properties["growth_<rule>"]). From epoch 145 the ledger also
##                       identifies the Regenerative Strength share of that total.
##                       No "round" here on purpose: a fold can tell "already
##                       ticked this round" from `ambush_arrived_round`/`attached_to`/`round`,
##                       already on state_before without this key's help.
##   second_wind_used   unit_properties["second_wind_used"] (solo_controller.gd:10474) — Second
##                       Wind's ONCE-per-game flag (block B8), the simplest ledger shape here:
##                       no round derivation, it never resets.
##   reinforcement_used unit_properties["reinforcement_spent"] (main.gd:10344) — Reinforcement's
##                       once-per-GAME promise, the second_wind_used shape (no round derivation,
##                       it never resets). Recorded under the CORE's field name: the table keeps
##                       the flag on the original and hands the copy a rules list without the
##                       rule, while the core has one roster index for both.
##   activated_via_coordinate
##                      unit_properties["activated_via_coordinate"] (game_unit.gd:324) —
##                       Coordinate's anti-chain stamp, a bool the round reset erases, so it
##                       always means "this round".
static func _ledger_of(u: GameUnit) -> Dictionary:
	var ledger := {}
	var buffs: Array = u.unit_properties.get("spell_records", [])
	if not buffs.is_empty():
		ledger["buffs"] = buffs
	var hnr := int(u.unit_properties.get("hit_and_run_round", -1))
	if hnr != -1:
		ledger["hit_and_run_round"] = hnr
	var fired := int(u.unit_properties.get("fired_round", -1))   # the core's note who fired in a joined unit; older rules leave none
	if fired != -1:
		ledger["fired_round"] = fired
	var dr := int(u.unit_properties.get("dash_round", -1))
	if dr != -1:
		ledger["dash_round"] = dr
	var vsm := int(u.unit_properties.get("vs_mark_round", -1))
	if vsm != -1:
		ledger["vs_mark_round"] = vsm
	# Wave 6 — the PRECISION MARKERS trio (`EPOCH_61_PRECISION_MARKERS`): the
	# two marker pools ON the unit (Spotter's `spot_markers`, Tag's
	# `tag_markers`), the spotter's once-per-activation round stamp, and the
	# once-per-game latches recorded as the DISPLAY names whose flag stands
	# (the storm_used shape — the core's `State.precision_used` matches the
	# registry's own names without a snake-case round trip).
	var sm := int(u.unit_properties.get("spot_markers", 0))
	if sm > 0:
		ledger["spot_markers"] = sm
	var tm := int(u.unit_properties.get("tag_markers", 0))
	if tm > 0:
		ledger["tag_markers"] = tm
	var sr := int(u.unit_properties.get("spotted_round", -1))
	if sr != -1:
		ledger["spot_round"] = sr
	# Wave 3 batch D (D42 a, EPOCH_67_MARKERS_BURSTS) — the Piercing-Tag family's marker pool ON
	# the tagged unit, and which name placed it last: only "Piercing Target" keeps the core from
	# spending it whole (sim.rs `piercing_tag_spend`).
	var ptm := int(u.unit_properties.get("piercing_tag_markers", 0))
	if ptm > 0:
		ledger["piercing_tag_markers"] = ptm
		ledger["piercing_tag_source"] = str(u.unit_properties.get("piercing_tag_source", ""))
	# EPOCH_199_MARK_GRANTS: Piercing Spotter's own pool (an attack removes any number of these, one of the Tag's)
	var psm := int(u.unit_properties.get("piercing_spot_markers", 0))
	if psm > 0:
		ledger["piercing_spot_markers"] = psm
	# C-12: the bearer's once-per-game placement latch (main.gd _solo_apply_piercing_tag), the
	# second_wind_used shape: without it the core places the tag again on every activation.
	if bool(u.unit_properties.get("piercing_tag_used", false)):
		ledger["piercing_tag_used"] = true
	var pu: Array = []
	if bool(u.unit_properties.get("precision_tag_used", false)):
		pu.append("Precision Tag")
	if bool(u.unit_properties.get("precision_target_used", false)):
		pu.append("Precision Target")
	if not pu.is_empty():
		ledger["precision_used"] = pu
	var dar := int(u.unit_properties.get(SoloController.DELAYED_ACTION_STAMP, -1))
	if dar != -1:
		ledger["delayed_action_round"] = dar
	if bool(u.unit_properties.get("second_wind_used", false)):
		ledger["second_wind_used"] = true
	# D19 (a), EPOCH_67_MARKERS_BURSTS — Surprise Attack's once-per-game "first activation"
	# latch (main.gd `_solo_apply_surprise_attack`), the second_wind_used shape: burns whether
	# or not a target was found, never resets.
	if bool(u.unit_properties.get("surprise_attack_used", false)):
		ledger["surprise_attack_used"] = true
	# Wave 4 — Reinforcement's once-per-game promise (main.gd:10344). Without it the core
	# replays every act with the rule UNSPENT and could withdraw a unit the table has already
	# brought back — the #493/#498 divergence shape, one seam over. The key is renamed to the
	# core's own field: on the table the flag sits on the ORIGINAL, which stays off the table,
	# while the core has one roster index for the original and its copy.
	if bool(u.unit_properties.get("reinforcement_spent", false)):
		ledger["reinforcement_used"] = true
	# Wave 4 — Coordinate's anti-chain stamp (GameUnit.was_activated_via_coordinate,
	# game_unit.gd:328). A BOOL, erased at the round reset, so its presence already
	# means "this round"; the core folds it into its own round stamp. Without it a
	# replayed act could hand off a second time in a round the table already closed
	# — the #493/#498 divergence shape. The table keeps it on the unit a member acts as, and every member carries it:
	# a joined Hero left alone is the row the core asks.
	if CoreActivation.acting(u).was_activated_via_coordinate():
		ledger["activated_via_coordinate"] = true
	# Wave 3 — the Storm Attack family's once-per-game flags (main.gd:17244
	# writes `storm_used_<snake>` per rule): recorded as the DISPLAY names
	# whose flag stands, so the core's `State.storm_used` (per unit, the
	# names already fired this game) matches the registry's own names without
	# a snake-case round trip.
	var storm: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(u, "Storm Attack"):
		var rn := str((e as Dictionary)["name"])
		if bool(u.unit_properties.get("storm_used_%s" % rn.to_snake_case(), false)):
			storm.append(rn)
	if not storm.is_empty():
		ledger["storm_used"] = storm
	# Wave 5 group (b) — the once-per-game FEAT latch (FEAT PR 1). The Speed
	# Feat family's spend flags (solo_controller.gd:1712 writes
	# `speed_feat_used_<snake>` per rule): recorded as the DISPLAY names whose
	# flag stands, the Storm Attack shape — the core's `State.feats_used` (per
	# unit, the names already declared this game) matches the registry's own
	# names without a snake-case round trip. `uses_per_game > 0` picks the
	# family's entries ("Speed Feat", "Speed Feat Aura"); from 130 the core
	# reads either name as the unit's one feat spent.
	var feats: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(u, "Quick"):
		var fn := str((e as Dictionary)["name"])
		var spq: Dictionary = (e as Dictionary).get("params", {})
		if int(spq.get("uses_per_game", 0)) <= 0:
			continue
		if bool(u.unit_properties.get("speed_feat_used_%s" % fn.to_snake_case(), false)):
			feats.append(fn)
	# FEAT PR 2 — the Takedown family's spends ride the same ledger: the
	# synthetic bonus groups' flags (main.gd:17021 writes
	# `takedown_bonus_used_<name>` per rule, RAW display name — no snake
	# round trip there), the Storm Attack shape, so the core's volley seam
	# (sim.rs `takedown_shot_gate`) replays the volley with the latch CLOSED.
	for e in RulesRegistry.unit_rules_of_primitive(u, "Takedown"):
		var tn := str((e as Dictionary)["name"])
		var spt: Dictionary = (e as Dictionary).get("params", {})
		if int(spt.get("uses_per_game", 0)) <= 0:
			continue
		if bool(u.unit_properties.get("takedown_bonus_used_%s" % tn, false)):
			feats.append(tn)
	# G4-R3 X1a (EPOCH_73_V36): the Precision Feat's latch, shared by shooting and melee (main.gd
	# `_solo_spend_shot_feats`) — the same ledger name list, so the core replays the attack with the latch closed.
	for e in RulesRegistry.unit_rules_of_primitive(u, "Shot Modifier"):
		if CoreActivation.shot_feat_spent(u, e as Dictionary):
			feats.append(str((e as Dictionary)["name"]))
	# T-1: the Piercing Feat rides the same latch and the same ledger name list.
	for e in RulesRegistry.unit_rules_of_primitive(u, "Piercing Assault"):
		if CoreActivation.shot_feat_spent(u, e as Dictionary):
			feats.append(str((e as Dictionary)["name"]))
	if not feats.is_empty():
		ledger["feats_used"] = feats
	# G4-H-LIM (EPOCH_73_V36) — the once-per-game LIMITED ledger: the weapon names this unit has already
	# fired (unit_properties["limited_used"], SoloController.mark_limited_used). The table skips a spent
	# weapon (main.gd _run_ai_shooting); without the names the core prices and rolls it again.
	var spent_limited: Array = u.unit_properties.get("limited_used", [])
	if rules_epoch >= EPOCH_73_V36 and not spent_limited.is_empty():
		ledger["limited_used"] = spent_limited.duplicate()
	# G4-H-MOVED (EPOCH_73_V36) — the round the unit last executed a move (unit_properties["moved_round"],
	# stamped by main.gd _solo_animate_move). The table reads it for Artillery's -1 to hit, Entrenched and the
	# stationary alias penalty; without it the core reads every unit as "never moved".
	var moved_round := int(u.unit_properties.get("moved_round", -1))
	if rules_epoch >= EPOCH_73_V36 and moved_round != -1:
		ledger["moved_round"] = moved_round
	# Lead ruling R2 (EPOCH_110_EDITION_361): the round of the unit's last move in its OWN activation (the core's stamp,
	# landed by CoreActivation) - the not-moved rules of the 3.6.1 books read it, not moved_round.
	var act_moved := int(u.unit_properties.get("act_moved_round", -1))
	if rules_epoch >= EPOCH_110_EDITION_361 and act_moved != -1:
		ledger["act_moved_round"] = act_moved
	var markers := 0
	for e in RulesRegistry.unit_rules_of_primitive(u, "Growth Markers"):
		var rule_name := str((e as Dictionary)["name"])
		var count := int(u.unit_properties.get("growth_%s" % rule_name.to_snake_case(), 0))
		markers += count
		if rules_epoch >= EPOCH_145_GROWTH_BALANCES and rule_name == "Regenerative Strength" and count > 0:
			ledger["growth_regenerative_strength"] = count
	if markers > 0:
		ledger["growth"] = markers
	# Wave 4 follow-up — Vengeance's marker pool ON the unit (main.gd:5898,
	# banked by the destroyer when a Vengeance unit fully dies). Without it the
	# core replays every act unmarked and the to-hit bonus vanishes between
	# activations — the #498 divergence shape.
	var vg := int(u.unit_properties.get("vengeance_markers", 0))
	if vg > 0:
		ledger["vengeance_markers"] = vg
	# Wave 4 — Teleport / Ethereal (design #816, PR 1): the discretionary before-attack
	# reposition. A bare flag would leave the core's replay without the landing — so the
	# block carries BOTH: the latch and the landing centroid the handler wrote. PR 2's
	# replay applies the placement and re-arms the latch from these two keys.
	if bool(u.unit_properties.get("teleport_used_this_activation", false)):
		ledger["teleport"] = {"used": true, "to": u.unit_properties.get("teleport_to", Vector2.ZERO)}
	return ledger


## SoloController._move_base_radius_m(_moving_models(u)) (:4735 over :4915) mirrored statically:
## alive models INCLUDING attached heroes, node-filtered exactly as _moving_models filters them,
## floored at the shared SeparationChecker default.
static func _move_base_radius_of(u: GameUnit) -> float:
	var r := SeparationChecker.DEFAULT_BASE_RADIUS_M
	var raw: Array = u.get_alive_models_with_attached() if u.has_method("get_alive_models_with_attached") \
		else u.get_alive_models()
	for m in raw:
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			r = maxf(r, SoloController.model_base_radius_m(m as ModelInstance))
	return r


## The [penalty_in, floor_in] the core's charge band (activation::target_shroud) applies against
## `target`, resolved in this order: the named rule first, then the DATA aliases of the
## Melee-/Ranged-Shrouding primitives. [] = no rule of the family fires (reach = the raw band).
static func _melee_shroud_params(target: GameUnit, grants: Variant = null) -> Array:
	if target == null:
		return []
	var view := AiEv.rules_view(target)
	view["game_system"] = RulesRegistry.system_of_unit(target)
	view["faction_folder"] = RulesRegistry.faction_of_unit(target)
	view["item_grants"] = grants if grants != null else BattleSim._granted_rules(target)
	return CoreActivation.rules_core().captured_melee_shroud(view, rules_epoch)


## NML-1073 M2-0d ORACLE: the LIVE gate's answer for every ordered opposite-side pair over a
## GAP GRID — 0", 0.5", … 14" — called exactly the way AiPlanner._best_charge calls it (same
## argument shape, the pair's own root centres as from/to). The pair matrix above records one
## point of this curve; the grid records the whole thing, so a replay's PURE gate can be diffed
## against the live one at every gap the rollouts actually ask about. ~84 pairs x 29 per act.
const GATE_GRID_STEPS := 29
const GATE_GRID_STEP_IN := 0.5


static func _charge_illegal_grid(state: Dictionary) -> Dictionary:
	var out := {}
	var cb: Callable = state.get("charge_illegal", Callable())
	if not cb.is_valid():
		return out
	for ak in state["units"]:
		var asu: Dictionary = state["units"][ak]
		if int(asu["alive"]) <= 0:
			continue
		var ca := AiPlanner._centre(asu)
		for vk in state["units"]:
			if vk == ak:
				continue
			var vsu: Dictionary = state["units"][vk]
			if int(vsu["alive"]) <= 0 or int(vsu["player"]) == int(asu["player"]):
				continue
			var cv := AiPlanner._centre(vsu)
			var row: Array = []
			for i in range(GATE_GRID_STEPS):
				row.append(bool(cb.call(asu["unit"], vsu["unit"],
					float(i) * GATE_GRID_STEP_IN, ca, cv)))
			out["%s|%s" % [str(ak), str(vk)]] = row
	return out


## Recursive Vector2/Vector2i -> [x,y] flattener for JSON headers (moved verbatim from retired move_recorder.gd).
static func _flatten(v: Variant) -> Variant:
	if v is Vector2:
		return [(v as Vector2).x, (v as Vector2).y]
	if v is Vector2i:
		return [(v as Vector2i).x, (v as Vector2i).y]
	if v is Dictionary:
		var out := {}
		for k in (v as Dictionary):
			out[str(k)] = _flatten((v as Dictionary)[k])
		return out
	if v is Array:
		var out: Array = []
		for e in (v as Array):
			out.append(_flatten(e))
		return out
	return v
