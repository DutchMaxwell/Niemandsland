class_name SoloController
extends Node
## Solo/AI controller — the in-game brain of the AI army (goal 001 + goal 003 P3). Each activation runs
## the OFFICIAL OPR Solo & Co-Op v3.5.0 flow through the SAME pure modules the headless self-play sim
## proved: the D6-section unit pick (Shaken last), AiArchetype + the objective-driven AiDecision.decide_solo
## tree, terrain-aware movement (TerrainRules Difficult/Dangerous on real overlay data; MovementPlanner
## steering around real walls for loose units), and a report main.gd resolves with REAL tray dice
## (split fire / overlays / melee). Deployment + ambush arrival follow the official rules (AiDeployment).
##
## It REUSES: MoveIntent (rigid-move planning), MovementRangeController (move bands), TurnManager
## (alternating-activation engine), GameUnit / OPRArmyManager (state), and NetworkManager
## broadcast_move_batch / broadcast_unit_activation (MP sync).

signal ai_unit_activated(unit: GameUnit)   # emitted after the AI moves + activates a unit (for UI/log)

const BOUNDS_MARGIN_M := 0.02   # keep models a hair inside the table edge
## #215: only a clamp that actually MOVED a model (> 1 cm) is worth a battle-log line — the routine
## margin nudge at the very edge is not news.
const BOARD_CLAMP_NOTE_EPS_M := 0.01
const INCHES_TO_METERS := 0.0254
const OBJECTIVE_CONTROL_IN := 3.0   # OPR objective seize/hold radius (Solo & Co-Op v3.5.0 p.6)

## NML-1010 W2 — the live mission-VP ledger (progressive missions). Statics
## so the arena harness, main's round-end bookkeeping and BattleSim.capture
## all read the same account without plumbing a node reference through four
## seams; "end" keeps every existing consumer byte-identical.
static var mission_scoring: String = "end"
static var mission_vp_flavour: Dictionary = {}
static var mission_vp: Array = [0, 0]
static var mission_vp_memo: Dictionary = {}


## W3: per-marker mission state ({owned_by, destructible, destroyed,
## destroyed_seq}) + the destruction sequence counter (one-element array so
## BattleSim.apply_destroy_step can advance it by reference).
static var mission_markers: Array = []
static var mission_destroy_seq: Array = [0]
## NML-1010 D2a: Attack & Defend roles, {"attacker": slot, "defender": slot}; {} = no roles.
static var mission_roles: Dictionary = {}


## R7a: the AI roll-off winner takes the +25 % side where the mission grants one, else defends.
static func roles_ai_pick(mission: Dictionary) -> String:
	return "attacker" if float(mission.get("attacker_points_factor", 1.0)) > 1.0 else "defender"


## R6a advice: the AI list size for both roles from the human list's points. The AI defends against
## a human attacker with points / factor, and attacks a human defender with points * factor.
static func points_advice(factor: float, human_points: int) -> Dictionary:
	return {"ai_defends": int(round(human_points / factor)), "ai_attacks": int(round(human_points * factor))}


## Index of the smallest bracket >= target, else of the largest; -1 for no brackets.
static func bracket_at_or_above(brackets: Array, target: int) -> int:
	var best := -1
	for i in brackets.size():
		var p := int(brackets[i])
		if p >= target and (best < 0 or p < int(brackets[best])):
			best = i
	if best < 0:
		for i in brackets.size():
			if best < 0 or int(brackets[i]) > int(brackets[best]):
				best = i
	return best


## The two slots by role, from the roll-off winner's pick.
static func roles_assign(winner_slot: int, other_slot: int, winner_role: String) -> Dictionary:
	if winner_role == "attacker":
		return {"attacker": winner_slot, "defender": other_slot}
	return {"attacker": other_slot, "defender": winner_slot}


static func marker_metadata(spec: Dictionary) -> Array:
	var owned := bool(spec.get("owned", false))
	var carry := bool(spec.get("carry", false))
	var mobile := bool(spec.get("mobile", false))
	var secret := bool(spec.get("secret", false))
	if not owned and not carry and not mobile and not secret:
		return []
	var markers: Array = []
	# A dice-term count ("d3+2") is NOT a number here: String.to_int would strip the letters and read
	# 32. Its markers are sized once they are on the table (main._solo_secret_markers_assign).
	var raw_count: Variant = spec.get("count", 2)
	for i in range(int(raw_count) if raw_count is int or raw_count is float else 0):
		var marker: Dictionary = {}
		if owned:
			marker = {"owned_by": i + 1, "destructible": bool(spec.get("destructible", false)),
				"destroyed": false, "destroyed_seq": 0}
		if carry:
			marker["carry"] = true
			marker["carried_by"] = ""
			if spec.has("drop_in"):   # D14.5: this mission's relic drops this far (inches) past the carrier
				marker["drop_in"] = float(spec["drop_in"])
			if str(spec.get("carry_by", "")) == "attacker":   # D14.5d: only attacking units carry it
				marker["attacker_only"] = true
		if secret:
			marker["secret"] = ""
			marker["revealed"] = false
		if mobile:
			marker["mobile"] = true
			marker["deploy_edge"] = int(spec.get("deploy_edge", 0))
		markers.append(marker)
	return markers


## D10a (R10a): the VIP marker moves up to 12" and stops 6" from the target edge, which is the
## edge OPPOSITE `deploy_edge` (its z sign). Returns the new z in inches; x is unchanged.
const VIP_MOVE_IN := 12.0
static func vip_walk_z(z_in: float, deploy_edge: int, depth_in: float) -> float:
	var dir := -float(signi(deploy_edge))
	var to_stop := (depth_in / 2.0 - 6.0) * dir - z_in
	var step := clampf(to_stop * dir, 0.0, VIP_MOVE_IN)
	return z_in + dir * step


static func mission_reset(scoring: String, flavour: Dictionary, markers: Array = []) -> void:
	mission_scoring = scoring
	mission_vp_flavour = flavour
	mission_vp = [0, 0]
	mission_vp_memo = {}
	mission_markers = markers
	mission_destroy_seq = [0]
	mission_roles = {}


## S1-15: the live mission state above as JSON-safe data, for the save and the MP full-state push.
## `mission_id` is main's _solo_mission_id ("" = Duel) — it rides along so one key holds the mission.
static func mission_state_to_dict(mission_id: String) -> Dictionary:
	return {
		"id": mission_id,
		"scoring": mission_scoring,
		"vp_flavour": mission_vp_flavour.duplicate(true),
		"vp": mission_vp.duplicate(),
		"vp_memo": mission_vp_memo.duplicate(true),
		"markers": mission_markers.duplicate(true),
		"destroy_seq": mission_destroy_seq.duplicate(),
		"roles": mission_roles.duplicate(),
	}


## Inverse of mission_state_to_dict: REPLACES every static and returns the mission id. {} (a save
## written before S1-15) yields no mission and the declared defaults. A garbled field falls back to its
## default instead of aborting the load (never int() an unknown Variant: int(null) is a runtime error).
static func mission_state_from_dict(data: Dictionary) -> String:
	var scoring: Variant = data.get("scoring", "end")
	var flavour: Variant = data.get("vp_flavour", {})
	var markers: Array = []
	var raw_markers: Variant = data.get("markers", [])
	if raw_markers is Array:
		for mk in raw_markers:
			if mk is Dictionary:
				markers.append(_ints_from_json(mk))
	mission_reset(scoring if scoring is String else "end",
		(flavour as Dictionary).duplicate(true) if flavour is Dictionary else {}, markers)
	var vp: Variant = _ints_from_json(data.get("vp"))
	if vp is Array and (vp as Array).size() == 2 and vp[0] is int and vp[1] is int:
		mission_vp = vp
	var memo: Variant = _ints_from_json(data.get("vp_memo"))
	if memo is Dictionary:
		mission_vp_memo = memo
	var seq: Variant = _ints_from_json(data.get("destroy_seq"))
	if seq is Array and not (seq as Array).is_empty() and seq[0] is int:
		mission_destroy_seq = [seq[0]]
	var roles: Variant = _ints_from_json(data.get("roles"))
	if roles is Dictionary and roles.get("attacker") is int and roles.get("defender") is int:
		mission_roles = {"attacker": roles["attacker"], "defender": roles["defender"]}
	var id: Variant = data.get("id", "")
	return id if id is String else ""


## JSON hands every number back as a float (1 -> 1.0), but the ledger, the destruction counter and the
## marker fields are ints in play. A whole float goes back to the int the bookkeeping wrote; every other
## value passes through untouched.
static func _ints_from_json(v: Variant) -> Variant:
	if v is float:
		return int(v) if is_finite(v) and v == floorf(v) else v
	if v is Array:
		var arr: Array = []
		for e in v:
			arr.append(_ints_from_json(e))
		return arr
	if v is Dictionary:
		var dict: Dictionary = {}
		for k in v:
			dict[k] = _ints_from_json(v[k])
		return dict
	return v


const CONTACT_IN := 2.0            # centre-to-centre "in melee" distance a charge closes to
const MELEE_REACH_IN := 2.0         # OPR "Who Can Strike" (GF Advanced Rules v3.5.1 p.9): only models within 2" strike
const MELEE_VERTICAL_IN := 4.0      # OPR "Who Can Strike" (GF p.9): ... and within 4" vertically ... may attack it
const MELEE_REACH_IN_V36 := 3.0     # rules 3.6 strike reach across (MEL-08, EPOCH_73_V36)
const MELEE_VERTICAL_IN_V36 := 3.0  # rules 3.6 strike reach up or down (MEL-08, EPOCH_73_V36)
const BASE_CONTACT_IN := 1.0       # nominal centre-to-centre gap of two standard ~25 mm bases at contact (~1")
## A charge closes the REAL base-to-base gap plus this hair so the nearest models land firmly in contact
## (the target's body-only planner zone clamps them to exact contact; snap_charge clears any residual).
## Not a rule value — a contact epsilon (field-test finding 3: a charge within band fell short of contact).
const CHARGE_CONTACT_MARGIN_IN := 0.25
## THE table's engage distance (GF/AoF Advanced Rules v3.5.1 p.8/p.9): the base-edge gap within which
## a Fight may be declared — the charge then SNAPS to clean contact; beyond it the charge falls short
## (main.gd:7971-7986, :8990-8993). One truth for the table, the imagination and the Rust twin.
const MELEE_ENGAGE_IN := 1.0
## Kite margin: the "Advancing" step-back stops this hair INSIDE max range instead of exactly ON the
## edge — a move ending at 24.000…1" of a 24" gun lost its shot to float noise (AI plausibility wave 1).
## A measuring margin in the CHARGE_CONTACT_MARGIN_IN spirit, not a rule value.
const KITE_RANGE_MARGIN_IN := 0.25
const IN_THE_WAY_IN := 6.0          # OPR: an enemy within 6" of the unit→objective line is "in the way" (p.58)
const NO_OBJECTIVE := Vector3(INF, INF, INF)   # _nearest_uncontrolled_objective sentinel: no uncontrolled objective
## Difficult-terrain move cap (GF Advanced Rules v3.5.1 p.11): "If any model in a unit moves in or
## through difficult terrain at any point of its move, then all models in the unit may not move more
## than 6” for that movement." — a 6" CAP on the whole move, NOT a halving.
const DIFFICULT_MOVE_CAP_IN := 6.0
## #3090 (EPOCH_93_DANGER_RULES_RIDER): the sideways goal shifts `_execute_move` tries, in order (core twin `DANGER_SIDESTEP_IN`).
const DANGER_SIDESTEP_IN: Array[float] = [0.5, -0.5, 1.0, -1.0, 1.5, -1.5, 2.0, -2.0, 2.5, -2.5, 3.0, -3.0,
	3.5, -3.5, 4.0, -4.0, 4.5, -4.5, 5.0, -5.0, 5.5, -5.5, 6.0, -6.0]
const DANGER_SIDESTEP_PLANS := 2   # full plans at most; the rest is the cheap rigid sweep
const DANGER_STOP_STEP_IN := 0.5   # the stop-short reach steps down by this much
const DANGER_INCHES_PER_WOUND := 6.0   # gain proxy: one expected wound is worth this much forward distance
## Unit spacing (GF/AoF Advanced Rules v3.5.1 p.7 "General Movement": "Models may never be within 1” of
## models from OTHER UNITS, unless they are taking a Charge action, and may never move through other
## models or units (friendly or enemy), even if they are taking a Charge action.") — applies to ALL
## other units, FRIENDLY included; only the moving unit's own models (and its attached heroes) are
## exempt. Edge-to-edge, so planner zones are inflated by both bases' radii
## (== SeparationChecker.SEPARATION_DISTANCE_INCHES, the shared distance module).
const UNIT_SPACING_IN := 1.0
## Post-melee separation (GF Advanced Rules v3.5.1 p.9 "Consolidation Moves"): "If neither of the units
## was destroyed, then the charging unit must move back by 1” (if possible), to keep the separation
## between units clear."
const MELEE_SEPARATION_IN := 1.0
const PILE_IN_MAX_IN := 3.0   # GF v3.5.1 p.9: defender models without contact pile in up to 3"
## Winner consolidation (GF Advanced Rules v3.5.1 p.9 "Consolidation Moves"): "If one of the two units was
## destroyed (by removing all models as casualties, or by routing due to a failed morale test), then the
## other unit may move by up to 3”." — verified identical across GF / AoF / AoFS / GFF / AoFR v3.5.1, so one
## shared constant (no system scoping needed; re-check on errata).
const CONSOLIDATION_WIN_IN := 3.0
## Safety margin added to the moving base's radius when inflating obstacles (inches) — guards float
## shaving at wall corners; not a rule value.
const CLEARANCE_EPS_IN := 0.1
## A planned move achieving less than this fraction of its budget counts as STALLED and is re-planned
## straight through the terrain it tried to route around (round 7, finding 2 — mirrors the planner's
## STUCK_FRACTION). A convention, not a rule value.
const STALL_REPLAN_FRACTION := 0.25
## Target candidates within the same 1" distance band count as "equally near" — tabletop measuring
## precision for the official nearest-target key. A GENUINE tie is where the official rules would roll a
## die; the hybrid policy (docs/SOLO_AI_PLAN.md) ranks it by the EV metric instead. A documented
## convention, not an official value.
const TARGET_TIE_BAND_IN := 1.0
## How many target candidates one 'target' record writes down. Capped so a long enemy line cannot
## inflate every record: the TIE GROUP stays complete (it is what the EV tie-break ranked), the losing
## candidates fill the rest in army order. data.considered keeps the true total and data.listed says
## how many names were written, so a capped record admits it instead of looking like a short list.
const TARGET_RECORD_CAND_CAP := 8

# --- Aircraft (GF Advanced Rules v3.5.1 special rule; AI plausibility wave 1) ---
## Fallback values for the RulesRegistry "Aircraft" params (the committed gf mechanics map carries the
## same numbers; these keep headless tests without assets byte-identical). Per the rulebook: Advance-only,
## straight line, the move is mandatory and at least this long (a table edge may not shorten it below),
## and enemies targeting the aircraft get the range penalty. The solo-AI section fixes the AI's aircraft
## move at exactly 30".
const AIRCRAFT_MOVE_IN := 30.0
const AIRCRAFT_TARGET_RANGE_PENALTY_IN := 12.0
## Compass headings sampled when no enemy-directed aircraft lane is legal/scoring (evenly spread, fixed
## order ⇒ deterministic tie behaviour).
const AIRCRAFT_HEADINGS := 16

# --- Big-base maneuvering (AI plausibility wave 1) ---
## A model whose base bounding radius reaches this counts as LARGE (Carnivo-Rex class, ≥ ~75 mm across):
## it gets the boxed-reposition fallback and, at high coordination grades, activates before smaller
## friends fill the lanes. A planning convention, not a rule value.
const LARGE_BASE_RADIUS_IN := 1.5
## DEPLOYLARGE: when a LARGE base's section-confined deploy spot lands more than this far behind the
## zone's forward edge while the switch is on, ONE extra whole-zone search takes a nearer forward
## spot from a neighbour section (static test switch: false = byte-identical to today).
const LARGE_ZONE_SPOT_BEHIND_M := 0.1524   # 6"
static var large_zone_search := true
## DEPLOYTHREAT (tactics canon principle 7 — "measure threat ranges at deployment"): each enemy unit
## already on the table whose first-activation envelope (advance band + longest weapon range +
## shooting bonus) covers a candidate spot costs `deploy_threat_in` inches of objective distance in
## `AiDeployment.best_spot`. 0 = off (today). `deploy_threat_seat` 0 = every AI seat, 1/2 = only that
## slot (paired A/B: tree vs tree with the term on one side). Read once from NML_DEPLOY_THREAT_IN /
## NML_DEPLOY_THREAT_SEAT; tests set the statics directly. Enemy units count only once the AI deploy
## path placed them (`_deploy_zone_of`) — a human's hand-placed units are not yet seen (no deployed
## flag on GameUnit), so against a human the term is a no-op today.
static var deploy_threat_in := 0.0
static var deploy_threat_seat := 0
## `deploy_threat_preset` (NML_DEPLOY_THREAT_PRESET): when set, the term applies only to the slot
## whose CONFIGURED difficulty (`set_difficulty`, `SoloDifficulty.grade_name`) has that name — the
## paired A/B "planner_v0 + term vs tree" on both seat orders without the seat confound. The
## controller's own record, not an env var: the box runner hands presets to the arena as cmdline
## args, so NML_AI_P<slot> is never set there (false start 21.09.).
static var deploy_threat_preset := ""
static var _dt_env := -1
## A completed move that displaced the unit less than this counts as BOXED for the reposition fallback
## and the plausibility metric ("no large model idles >2 activations unless surrounded").
const BOXED_ACHIEVED_IN := 1.0
## Lateral goal rotations (degrees, tried in order) of the boxed-reposition fallback: when even the
## gate-collapse ladder left a LARGE base at a token step, re-aim the same band sideways to find an open
## lane instead of grinding into the jam. Both signs of each magnitude are tried (+ then -); the fan
## reaches all the way to a pure BACK-OUT (180°) — a deployment-crowd-boxed monster that waddles free
## backward beats one twitching half an inch into the jam (rekrut showcase: Carnivo-Rex R1).
const BOXED_REPOSITION_DEGREES: Array[float] = [35.0, 70.0, 110.0, 145.0, 180.0]
const SIDESTEP_DEGREES_SMALL: Array[float] = [55.0, 110.0]   # 2-angle sweep for small-base hordes (cheap)
const SIDESTEP_BUDGET_PER_ROUND := 8   # cap the expensive lateral-escape replans per AI round: normal
                                       # games rarely hit it; the pathological horde-pileup (Ratmen vs a
                                       # static Dwarf line) can't blow up runtime — later jams accept the
                                       # stub once the budget is spent (the freed early units opened lanes)

# --- Fast-unit flanking doctrine (AI plausibility wave 1) ---
## A ranged unit whose Advance band reaches this (Fast bikes and similar) prefers a FLANKING firing
## position over walking straight at its target: stand-off points on the target's flanks that keep
## range + LOS score an EV bonus. Conventions, not rule values (movement placement is officially open).
const FLANK_MIN_ADVANCE_IN := 7.0
## Flank candidate bearings (degrees off the straight approach line, tried symmetrically ±).
const FLANK_ANGLES: Array[float] = [0.0, 35.0, 70.0, 100.0]
## Stand-off gap kept inside max weapon range at the flank anchor (measuring slack + a step of kite room).
const FLANK_RANGE_SLACK_IN := 2.0
## Tie-break EV bonus per 90° of flank offset — enough to prefer a flank among near-equal shots, never
## enough to override a materially better straight-line volley.
const FLANK_EV_BONUS_PER_90 := 0.15

# --- Hard final placement gate (field-test findings 3 + 6; real-game loose-unit path only) ---
const OVERLAP_GATE_PASSES := 4        # Gauss-Seidel passes of the per-model absolute overlap resolution
const COH_SHORTEN_BISECT := 16        # bisection depth of the coherency move-shorten (2^-16 ≈ 0.0015%)
const TERRAIN_OUT_STEP_M := 0.01      # radial search granularity when projecting a model OUT of impassable
const TERRAIN_OUT_MAX_M := 0.20       # max radial reach of the impassable-out projection (~8")
const TERRAIN_OUT_DIRS := 16          # compass directions sampled for the impassable-out projection
const OVERLAP_EPS_M := 0.0005         # sub-0.5 mm world moves are noise (matches the animation snap tolerance)
## NML-230 Breach A: free epsilon (inches) on top of a model's band slack for the gate's physical
## corrections — packed formations sit at edge ≈ 0 by design, so a full-band mover ALWAYS needs a
## mm-scale un-stack nudge; a strict slack=0 cap would route every packed full-band move into the
## shorten/ladder (the trip-band freeze). Mirrors MovementPlanner.CONTACT_SLIDE_EPS_IN.
const GATE_SLACK_EPS_IN := 0.05
## #183 (EPOCH_77_CHARGE_CAP): a charging model's retraced trail is cut back to band + contact epsilon minus this
## margin (inches), so it ends strictly inside the declaration's band tolerance (no float flicker).
const CHARGE_CAP_MARGIN_IN := 0.001
const CHARGE_CAP_BISECT := 12   # bisections on the planned -> gated segment (~0.03 mm on a 12" correction)
## #183, pending a maintainer decision: a charge that lands out of coherency is only LOGGED (GF p.9 "as close as
## possible"). true = the declaration probe refuses such a charge instead.
const CHARGE_CAP_COHERENCY_REFUSES := false

var army_manager: OPRArmyManager = null
var network_manager: Node = null
var movement_range: MovementRangeController = null
var human_slot: int = 1
var ai_slot: int = 2
## Lesson seam (D3, default OFF): when true, every AI activation is a HOLD — the unit is marked
## activated but does not move or shoot. Arena and selfplay never set it, so their numbers are
## unchanged; only a tutorial step sets it (main._start_lesson, ai_mode == "hold").
var lesson_hold := false
## Units held back by their Ambush rule during deploy_army — they arrive at the start of round 2
## following the same deployment rules (goal 003 P1: arrive_ambush_reserve wires the arrival).
var ambush_reserve: Array = []
## Battle-log line the LAST reserve arrival owes (Ambush Beacon applied / a nearby beacon that did not
## apply); "" when the arrival was plain. The presentation layer prints it — the controller never logs.
var last_arrival_note: String = ""
## Deploy context stashed by deploy_army so the round-2 ambush arrival reuses the same objectives +
## terrain classification (goal 003 P1).
var _deploy_objectives: Array = []
var _deploy_blocked_normal: Callable = Callable()
var _deploy_blocked_flying: Callable = Callable()
## What the last activate_next_ai_unit did: {unit, target, action, can_shoot, dist_in} — main reads it
## to resolve shooting (P3) and the charge melee (P4).
var last_report: Dictionary = {}
## Pick already drawn by peek_next_ai_unit(), waiting to be consumed by activate_next_ai_unit().
var _peeked_unit: GameUnit = null
## Per-model routes of the last AI move: Array of {model: ModelInstance, path: Array[Vector3] (world
## waypoints, start … final), radius_m: float (the model's base radius — the swept-corridor half-width)}.
## The presentation layer replays them as glide animation + base-width corridors; purely observational —
## positions are applied/broadcast before this is read.
var last_move_paths: Array = []
var _cargo_wait_logged: Dictionary = {}   # TC-081: one "waits inside" record per unit+round
var _planner_intent: Dictionary = {}      # R3: rollout pick cached unit->act (consumed by _solve_planner)
var _round_first_slot: Dictionary = {}    # D-wave: round -> slot that activated FIRST (seat detection)
## Flow order (MODEL indices, nearest-to-destination first) of the last loose AI move — the sequential
## per-model flow (field-test round 6, finding 7). last_move_paths is reordered into this order so the
## presentation glides each model individually in the order it filed to its slot. Empty for a regiment / a
## move that produced no plan.
var last_flow_order: Array = []
## NML-1073 M4-0a: bumped once per ACTIVATION — MoveRecorder's "act" field, so a corpus reader can
## group the several plan_unit_step calls (rungs) one activation's move can produce.
## M5: the bump lives at the top of _select_ai_unit, NOT in _planner_pick_unit. It used to sit inside
## the planner pick, so the ~20% of activations that take the one-unit shortcut (:978) never advanced
## it and their dice/move records were filed under the PREVIOUS pick's number. _select_ai_unit runs
## exactly once per activation (peek_next_ai_unit caches its draw, activate_next_ai_unit consumes it),
## so the ordinal now means what its name says.
var _move_act_seq := 0
## Ordinal whose FULL act line AiActRecorder already wrote (set right after finish()). Anything else
## reaching the end of an activation gets the minimal "auto" line instead — never both.
var _act_line_seq := -1


## NML-1073 M5 D1-B1: read-only accessor — main.gd's tray-roll tap stamps this same ordinal onto
## every dice record (AiDiceRecorder's "act" field), so a reader can group dice.jsonl by activation
## exactly the way MoveRecorder's "act" field already groups moves_calls.jsonl.
func move_act_seq() -> int:
	return _move_act_seq
## Move budget (inches) actually granted to the last AI move (band, difficult-capped when the route
## entered difficult terrain) — the denominator of the corridor's distance label.
var last_move_budget_in: float = 0.0
var last_dangerous_dice: int = 0   # Bug 23: Tough-weighted dice for the move's dangerous tests (p.12)
## The unit whose last move took the Dangerous test ONLY through Unstable ruins (rules 3.6: over 6" into or through a
## ruin), null otherwise. Read once by the battle-log line of the test (take_unstable_cause), so it names its cause.
var last_dangerous_unstable_unit: GameUnit = null
var last_move_toll_note: String = ""   # stall-escalation crossing verdict of the last move ("" = none), logged by execute_intent
## > 0 while preview_intent runs the executor in a sandbox: no broadcast, no recorded decision, no move record.
var _preview_depth := 0
var _player_move := false   # true while execute_intent runs a player-sourced intent: the toll gate never overrides it
## one-core-move B1: every automatic move that is not the player's lands through the core's move door
## (`CoreActivation.unit_move`). Only tools/position_parity.gd clears it: its table half measures the executor below
## against the core and must never compare the core with itself.
var core_move_door := true
## Moves the door landed this game, and its refusals by class (the core's reason or the first broken rule): each held its unit.
var core_move_landed := 0
var core_move_holds: Dictionary = {}
## main's battle log for a door hold (one line, whatever moved the unit); unset = the activation's board notes.
var move_log: Callable = Callable()
var _door_kind := CoreActivation.CAP_ADVANCE   # the move door's kind of a plain move (separate_from_melee sets its own)
## NML-230: model indices whose gate correction was clamped to the band slack during the LAST
## _finalize_placement call — the accepted gate call's count feeds the one-line battle log.
var _gate_clamped_models: Dictionary = {}
## #215: one line per activation whose planned positions had to be pulled back onto the table. main
## prints these to the battle log (its single printing point, next to the rule notes) — a silent
## correction reads like a broken game, and the reporter of #215 should see the fix work.
var board_clamp_notes: Array = []
## Vanguard family: one battle-log line per free placement, naming the BOOK entry that granted it.
var vanguard_notes: Array = []
## Limited weapons already fired this game (wave 5, core v3.5.1: "may only be used once per game").
## Key: "<unit_id>::<weapon name>" (limited_key). Tracked for EVERY unit — AI and human — since both
## resolve through the shared profile paths; lives with the controller (one game = one controller).
var limited_used: Dictionary = {}
## Albtraum v2 — the OVERKILL LEDGER (per round): expected wounds committed against each target by the
## earlier activations of THIS round (target instance_id → claimed EV). Focus fire stays the doctrine,
## but a volley is only worth the wounds the target's pool can still absorb — the third unit piling
## onto an on-expectation-dead target is redirected to live work. Reset by main at every round start.
var _round_claims: Dictionary = {}
var _sidestep_budget: int = SIDESTEP_BUDGET_PER_ROUND   # remaining lateral-escape replans this round
## Speculative-prewarm plan cache (Task 16, interactive-only): input-signature → {planned, trails,
## flow_order}. Filled during the human's turn, hit on the AI's turn. Batch play never touches it.
var _plan_cache: Dictionary = {}
var _plan_cache_order: Array = []       # insertion order for drop-oldest eviction
var _plan_cache_hits: int = 0
const PLAN_CACHE_CAP := 64
## Interactive-only master switch for the prewarm cache (main sets it true ONLY for human-watched solo
## play; false in batch/self-play and the fairness SIM). Default false = the cache is completely inert
## (no read, no write) → every path is byte-identical to before until the prewarm-fill is wired up.
var prewarm_enabled: bool = false
## Albtraum v2 — the RUNNER LEDGER (per round): markers already assigned an objective-bound unit this
## round (quantised-position key → runner count). With it, three spare units fan out to three different
## unheld markers instead of stacking on the shared nearest one (mirror-ladder draws: 3/5 ended neutral).
var _marker_runners: Dictionary = {}
## Structured AI decision records (the developer-mode lane + the foundation for future introspection-
## driven AI). Each record is a typed Dictionary built AT DECISION TIME — cheap fields only, no string
## formatting (rendering happens in render_decision, and only when the dev toggle is on):
##   kind       : String — "deploy" | "pick" | "action" | "target" | "move" | "separate"
##   unit       : String — acting unit's name
##   rule       : String — the official tree node / rule that fired, with its citation (a literal)
##   candidates : Array of {name: String, ev: float, key: Array} — the option list with EV scores
##   chosen     : String — the picked option
##   why        : String — decisive key / tie-break reason (a literal, no formatting)
##   data       : Dictionary — kind-specific numbers (distances, bands, rolls)
## Ring-buffered at DECISION_LOG_CAP (drop-oldest) so an undrained log never grows unbounded.
var decision_log: Array = []
const DECISION_LOG_CAP := 200

# === COMMANDER LAYER (AI plausibility Stage 3, Part B) ===============================================
## A thin per-round commander (research §3 SCHICHT 1; Killzone full-assignment): EVERY graded AI unit gets
## a weighted ROLE + a standing order so nothing structurally idles. The load-bearing effect is a PERSISTENT
## close-and-fight target for melee/monster roles: a unit keeps closing on ONE enemy across rounds instead of
## re-chasing whoever is momentarily "nearest, not-yet-activated" — the Carnivo-Rex flip-chase (enemy gap
## 34→22→34→31 over four rounds) that left a 295-pt monster idle at the board edge. Orders PERSIST and are
## re-validated each activation (Killzone continue-task: keep unless the target died or a certain charge on a
## nearer enemy appears). Difficulty scales the SCOPE via the (previously dead) coordination knob:
##   FULL  (kriegsherr/albtraum, coord ≥ 0.9): every close-role unit is driven with a standing target.
##   BASIC (veteran, coord ≥ COORD_THRESHOLD): every close-role unit is driven.
##   MINIMAL (rekrut, coord < COORD_THRESHOLD): ONLY big monsters get a standing order — the rest act
##           locally (re-pick nearest each round = rekrut's characteristic idle-prone weakness).
## Only consulted under a difficulty (arena / graded human-vs-AI); the default null-AI never enters it,
## so its planned decisions stay byte-identical. Every assignment is a reasoning record.
enum CmdRole { CLOSE_AND_FIGHT, RANGED_LINE, FLANK, CASTER, AIRCRAFT }
const CMD_ROLE_NAMES := ["close-and-fight", "ranged line", "flanker", "caster", "aircraft"]
const COMMANDER_FULL_COORD := 0.9   # coordination at/above which the commander drives EVERY close-role unit
## Standing orders keyed by unit_id → {role:int, kind:String, target_id:String, round:int,
## since_round:int, driven:bool}. One game = one controller, so this persists for the whole match. Each
## activation RE-VALIDATES the order (Stage 4 continue/abort) rather than re-deriving it: `since_round` is
## the round the current order KIND was first issued (multi-round persistence — how long the unit has held
## the plan), reset only when the order changes or is aborted (target died / no shot / a strictly better
## play). `kind` ∈ {"close","hold_fire","flank","caster","aircraft","local"}.
var commander_orders: Dictionary = {}
## Optional mirror of EVERY decision record (Callable(rec: Dictionary) -> void), invoked at record time
## BEFORE ring-buffer eviction — the rating-ladder harness captures the full stream for its per-game
## result JSON without touching the dev-toggle drain path. Invalid (default) ⇒ zero cost, no behaviour change.
var decision_sink: Callable = Callable()
## Injected by main: Callable() -> int returning the CURRENT round number, plus the match length —
## the final-round objective urgency (AI plausibility wave 1) pivots on "is this the last round?".
## Invalid/0 ⇒ the urgency never fires (headless tests, endless sandbox play).
var round_provider: Callable = Callable()
var game_rounds: int = 0
## Kind-specific extras merged into the NEXT move decision record (_execute_move) — the acting layer
## (_act) knows the enemy gap / objective intent the executor doesn't; cleared after each merge.
var _move_extra: Dictionary = {}
## Injected by main: Callable(from: Vector3, to: Vector3) -> bool for terrain line of sight.
var los_checker: Callable = Callable()
## Injected by main: Callable(shooter: GameUnit, target: GameUnit) -> bool — the GEOMETRIC PER-MODEL line
## of sight (terrain + walls + other units' bases, GF/AoF v3.5.1 p.5/p.8). When wired it OVERRIDES the
## coarse unit-centre los_checker so the AI's shoot decision matches the resolution's per-model gate
## (field-test finding 6: a shooter with a clear per-model line, but a blocked centre-to-centre line, was
## wrongly held from firing; finding 2 is the reverse — a blocked line must never fire).
var unit_los_checker: Callable = Callable()
## Injected by main (goal 003 P3 — real terrain feeds the shared pure modules):
##   terrain_type_at    : Callable(world: Vector3) -> int   (TerrainRules/overlay TerrainType at a point)
##   walls_provider     : Callable() -> Array               (world-space [Vector2 a, Vector2 b] wall segments, metres)
##   objectives_provider: Callable() -> Array               (objective world positions, Array[Vector3])
##   objective_owner_of : Callable(index: int) -> int       (owner player_id, 0 = neutral)
## All optional; an invalid Callable degrades gracefully (no terrain / no walls / no objectives).
var terrain_type_at: Callable = Callable()
var walls_provider: Callable = Callable()
var objectives_provider: Callable = Callable()
var objective_owner_of: Callable = Callable()
## Climbing (heights B2, GF p.11 — a piece up to 3" tall may be climbed as part of a move):
##   ledges_provider    : Callable() -> Array   ({"a","b": Vector2 world m, "dy_in": float} climbable edges)
##   surface_y_provider : Callable(Vector2) -> float   (height in metres a model standing at the world XZ stands on)
## A ledge's edge leaves the walls and is priced as a climb by the planner; the AI settles on the surface.
var ledges_provider: Callable = Callable()
var surface_y_provider: Callable = Callable()
## Heights B2: the AI climbs from EPOCH_70_TRAY_EXACT (the one bump of the tray-exact series, which also turns
## `Seams::tray_exact` on). Below it every move plays the recorded rules: container edges are walls, y preserved.
static func climb_on() -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_70_TRAY_EXACT
## EPOCH_74_CLIMB_COST (#2608): the trims after the priced walk (coherency pull, untangle, solver leg, distance
## truth, gate slack) pay the climb too. Below it they measure flat length, as every record stamped 73 was made.
static func climb_cost_on() -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_74_CLIMB_COST
## #183 EPOCH_77_CHARGE_CAP: no charging model's retraced trail outruns its band (GF p.9 "up to 12\"").
static func charge_cap_on() -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_77_CHARGE_CAP
## Largest climb (inches) any model of the last move paid — main logs it.
var last_move_climb_in: float = 0.0

var turn_manager: TurnManager = null
var _rng := RandomNumberGenerator.new()
## M0-2 (NML-1073): the controller-side rng tap is ON by default — every _draw_traced() call emits an
## "rng" decision record alongside the die draw. env NML_TRACE=0 disables it (byte-identical games
## either way), matching the M0-1 dice-tap guard in main.gd (_solo_dice_trace_enabled).
var _rng_trace_enabled: bool = OS.get_environment("NML_TRACE") != "0"
## NML-1073 M5 (EXPERIMENT, DEFAULT OFF): env NML_POOL1_ROLLOUT=1 routes a side's LAST un-activated
## unit through _planner_pick_unit instead of _select_ai_unit's one-unit shortcut. Read ONCE per
## controller, the same shape as the trace gate above, so the check costs nothing per activation.
var _pool1_rollout_env: bool = OS.get_environment("NML_POOL1_ROLLOUT") == "1"

# === AI ARENA difficulty (policy knobs; see SoloDifficulty) ===
## Per-side difficulty presets: player-slot → SoloDifficulty. Empty ⇒ the DEFAULT AI (the human-vs-AI flow
## is byte-identical to before — no knob code runs when active_difficulty() returns null). Set per side so a
## both-AI arena match can pit e.g. Rekrut (P1) vs Kriegsherr (P2). The knobs shape only the discretionary
## hybrid-policy zones; legality is never affected (SoloDifficulty).
var difficulty_by_slot: Dictionary = {}
## Game-level base seed folded into every knob draw, so a whole match's "mistakes" replay identically.
var difficulty_seed: int = 0
## Monotonic activation counter (never reset) — the per-activation seed part that makes each decision's
## deterministic draw unique while staying fully reproducible for a fixed seed.
var _activation_seq: int = 0


func setup(p_army_manager: OPRArmyManager, p_network_manager: Node, p_movement_range: MovementRangeController,
		p_human_slot: int = 1, p_ai_slot: int = 2) -> void:
	army_manager = p_army_manager
	network_manager = p_network_manager
	movement_range = p_movement_range
	human_slot = p_human_slot
	ai_slot = p_ai_slot
	turn_manager = TurnManager.new()
	add_child(turn_manager)
	turn_manager.configure(human_slot, ai_slot, self)
	if not turn_manager.activation_required.is_connected(_on_activation_required):
		turn_manager.activation_required.connect(_on_activation_required)
	if army_manager != null and not army_manager.game_phase_changed.is_connected(_on_army_phase_changed):
		army_manager.game_phase_changed.connect(_on_army_phase_changed)


func _on_activation_required(side: int) -> void:
	if side == TurnManager.Side.AI:
		activate_next_ai_unit()


## Assign a difficulty preset to one player slot (the arena's per-side grading). `diff == null` clears it
## (that slot reverts to the DEFAULT sharp AI). The base seed is stamped onto every assigned preset so all
## sides draw from the same reproducible game seed.
func set_difficulty(slot: int, diff: SoloDifficulty) -> void:
	if diff == null:
		difficulty_by_slot.erase(slot)
		return
	diff.base_seed = difficulty_seed
	difficulty_by_slot[slot] = diff


## The difficulty steering the CURRENTLY-acting AI side (ai_slot), or null when none is configured — in
## which case every knob site falls through to the original, byte-identical decision path.
func active_difficulty() -> SoloDifficulty:
	return difficulty_by_slot.get(ai_slot, null)


## The deterministic seed parts for a knob draw on `unit` this activation: the game seed is folded in by
## SoloDifficulty; here we add the acting side, the monotonic activation index and the unit's name hash so
## two units (or two sides) in the same activation slot never share a draw.
func _knob_seed_parts(unit: GameUnit) -> Array:
	return [ai_slot, _activation_seq, str(unit.get_name()).hash()]


# === TurnManager delegate contract ===

func units() -> Array:
	return army_manager.get_all_game_units() if army_manager != null else []


func slot_of(unit) -> int:
	return int((unit as GameUnit).unit_properties.get("player_id", 0)) if unit != null else 0


## Eligible = alive, not yet activated, and NOT an attached hero: a joined hero deploys, activates and
## moves WITH its host unit (GF Advanced Rules v3.5.1 "Hero": "may deploy as part of one multi-model
## unit" — one unit, one activation; GameUnit.activate() already cascades to attached heroes). Letting
## the hero count as its own activation made the AI's D6 pick move him SOLO out of his unit
## (maintainer field-test bug) and made the round-over check wait for a phantom second activation.
func is_eligible(unit) -> bool:
	var u := unit as GameUnit
	if u == null or u.is_activated or u.is_destroyed():
		return false
	# A unit still HELD in Ambush reserve is off the table and cannot be activated until it arrives
	# (GF/AoF Advanced Rules v3.5.1 p.13: "May be set aside before deployment. At the start of any round
	# after the first, may be deployed…"). Field-test finding 5: reserve units were eligible in round 1
	# (the AI activated a not-yet-arrived unit); arrival then read as if it had already spent its turn.
	if unit_in_reserve(u):
		return false
	# Embarked cargo is parked off-table inside its transport (S1.5, community #160). The
	# HUMAN's cargo can never be auto-activated (it exits via the radial; phantom eligibility
	# would stall the round-over check forever) — but #230 makes the AI's OWN cargo eligible:
	# its activation IS the mandatory first-activation disembark (official Solo rules p.58).
	if army_manager != null:
		var tr := army_manager.transport_of(u)
		if tr != null:
			if int(u.unit_properties.get("player_id", 0)) != ai_slot:
				return false
			# TC-081 side-fix: cargo inside a RESERVE transport is off the table WITH it
			# (S1.5: "it rides its transport's reserve and arrives inside it") — activating
			# it would disembark at tray coordinates.
			if unit_in_reserve(tr):
				return false
	# A joined hero has no activation of its own — it acts inside its host. The ONE exception is the
	# host being wiped: "fights on alone" (GF v3.5.1 p.14) means the hero IS the unit now, and refusing
	# it an activation strands a living unit for the rest of the game. NML-1087 (maintainer game
	# 27.08.): two AI units never activated again after the volley that killed their last host model,
	# and one of them stayed Shaken to the end — recovery needs the activation it never got.
	# Exactly one of host/hero is eligible at any time (a live host refuses the hero; a dead host is
	# is_destroyed above), so this can never hand the side a second activation.
	if u.has_method("is_attached") and u.is_attached():
		var host := u.get_attached_to() as GameUnit
		return host != null and host.get_alive_count() <= 0
	return true


## Whether a unit is still HELD in Ambush reserve (off-table, not yet arrived — GF/AoF v3.5.1 p.13). The
## single truth used everywhere a reserve unit must be invisible to the game: activation eligibility,
## movement/LOS obstacles, and target validity. Field-test finding 3: a reserve unit leaked into play.
## Which victim the TEACHER'S RECORDED MOVE fired at — "" when it did not fire.
## Lifted out of _menu_probe on 17.08. so the seam is testable at all: it used
## to be an expression buried in a scene-bound method, it read
## `do_shoot and action == HOLD`, and that quietly threw away the shot of every
## move that fired WHILE ADVANCING. Measured consequence: the teacher fires in
## 39.4% of activations and the transcript admitted a shoot-capable action in
## 13.7%, so the clone could not learn the teacher's most common combined move.
## A CHARGE's victim rides in the separate "charge" field; only shooting here.
static func label_shoot_for(action: int, victim: String, do_shoot: bool) -> String:
	if not do_shoot or victim == "" or action == AiDecision.Action.CHARGE:
		return ""
	return victim


## NML-1030 (body campaign F5): the honesty alarm. Env-gated contract probe —
## delivered-vs-decided breaks scream instead of hiding for months. Live games
## log loudly; the trainings harness may later promote this to an abort.
static var _honesty_env := -1
static func honesty_alarm(tag: String, detail: String) -> void:
	if _honesty_env == -1:
		_honesty_env = 1 if OS.get_environment("NML_HONESTY_ASSERT") == "1" else 0
	if _honesty_env == 1:
		printerr("[HONESTY] %s — %s" % [tag, detail])


## NML-1025 (body campaign F1): ONE attack-scaling truth for every volley
## path. A dead bearer's weapon dies with it — special weapons (fewer copies
## than models) fire per-copy attacks x LIVING bearers (capped by the sighted
## count); base weapons and units without per-model loadout data keep the
## alive/max ratio (alive_bearers_of signals -1 there).
static func bearer_scaled_attacks(member: GameUnit, profile: Dictionary,
		sighted: int, max_models: int) -> int:
	return int(scaled_attacks_report(member, profile, sighted, max_models)["attacks"])


## NML-1035: a zero-attack weapon must be loggable, not just droppable — the
## report carries WHY it stays silent ("silent" is "" when it fires), so the
## volley caller can write the battle-log line instead of an invisible skip.
static func scaled_attacks_report(member: GameUnit, profile: Dictionary,
		sighted: int, max_models: int) -> Dictionary:
	var copies: int = maxi(int(profile.get("count", 1)), 1)
	if copies < max_models:
		var per_copy: int = maxi(int(profile.get("attacks", 0)) / copies, 0)
		var bearers: int = alive_bearers_of(member, str(profile.get("name", "")), per_copy)
		if bearers >= 0:
			if bearers == 0:
				honesty_alarm("dead-weapon volley", "%s tried to fire '%s' with zero living bearers" % [
					member.get_name(), str(profile.get("name", ""))])
				return {"attacks": 0, "silent": "no living bearers"}
			var scaled: int = per_copy * mini(bearers, sighted)
			return {"attacks": scaled, "silent": "" if scaled > 0 else _volley_silence(sighted)}
	var flat: int = effective_attacks(int(profile.get("attacks", 0)), sighted, max_models)
	return {"attacks": flat, "silent": "" if flat > 0 else _volley_silence(sighted)}


static func _volley_silence(sighted: int) -> String:
	return "no models in range or sight" if sighted <= 0 else "no attacks"


static func unit_in_reserve(u: GameUnit) -> bool:
	return u != null and bool(u.unit_properties.get("ambush_reserve", false))


## Surprise Attack, the first-activation latch (STANDALONE_SWEEP_D 2026-09-14 — the human seat):
## a living bearer that has not burst yet is READY, whatever seat it belongs to. The once-per-game
## `surprise_attack_used` stamp (main.gd writes it when the burst resolves) IS the "first time this
## unit is activated" trigger; the seat never gates it — the core fires the burst for both seats
## (sim.rs:5128-5132) and the table must read the same.
func surprise_attack_bearer_ready(bu: GameUnit) -> bool:
	return bu != null and bu.get_alive_count() > 0 and bu.has_special_rule("Surprise Attack") \
		and not bool(bu.unit_properties.get("surprise_attack_used", false))


func mark_activated(unit) -> void:
	var u := unit as GameUnit
	if u != null:
		u.activate(army_manager.current_round if army_manager != null else 1)


func reset_round() -> void:
	# OPRArmyManager.advance_round() already clears activation flags for the whole table; only the
	# unconsumed activation peek is ours to drop (a new round re-draws the pick).
	_peeked_unit = null


# === AI turn ===

## Activates every eligible AI unit in sequence — the visible M1 "AI advances its army" turn. Returns
## the number of units moved. (One-unit-per-press is activate_next_ai_unit(); alternating flow is driven
## by TurnManager for when the human side is also wired.)
func run_ai_turn() -> int:
	var moved := 0
	while activate_next_ai_unit() != null:
		moved += 1
	return moved


## Move + activate the next eligible AI unit. Selection is the official OPR Solo & Co-Op v3.5.0 pick:
## D6 → table section (1–3 = west half, 4–6 = east half; empty section → the other), a random eligible
## unit within it — with SHAKEN units always LAST (they activate last and stay idle to recover, p.2).
## A Shaken unit's activation is an IDLE (no move/attack) reported as {"idle_shaken": true}; the caller
## clears the Shaken state through its marker/broadcast seam. Returns the unit, or null when none left.
func activate_next_ai_unit() -> GameUnit:
	var _ph_sel := 0
	if act_wall_enabled():
		_phase_begin()
		_ph_sel = _phase_enter()
	var unit := _take_peeked_unit()
	if unit == null:
		var eligible := eligible_ai_units()
		if eligible.is_empty():
			return null
		unit = _select_ai_unit(eligible)
	if act_wall_enabled():
		_phase_mark("select", _ph_sel)
	if unit == null:
		return null
	_activation_seq += 1   # monotonic per-activation index for the deterministic difficulty draws
	AiActRecorder.activation_serial = _activation_seq   # the live identity the band pass prices against
	if not _round_first_slot.has(_current_round()):
		_round_first_slot[_current_round()] = ai_slot   # D-wave: this round's opener
	last_move_paths = []   # cleared per activation — HOLD / Shaken idle replays nothing
	last_dangerous_dice = 0
	board_clamp_notes = []   # #215: per-activation, drained by main into the battle log
	var _ph_act := 0
	if act_wall_enabled():
		_ph_act = _phase_enter()
	if lesson_hold:
		# Tutorial puppet (D3): the AI takes its activation but holds — no move, no shot — so a
		# lesson unit stays a stationary target. Same shape as the Shaken idle, flagged lesson_hold.
		last_report = {"unit": unit, "target": null, "action": AiDecision.Action.HOLD,
			"toward": AiDecision.Toward.ENEMY, "shoot": false, "can_shoot": false,
			"dist_in": INF, "dangerous_models": 0, "idle_shaken": false, "lesson_hold": true}
	elif unit.is_shaken:
		# OPR (p.10): a Shaken unit spends its activation idle, which lets it recover. An AIRCRAFT still
		# makes its MANDATORY straight move first (GF v3.5.1: the move happens even Shaken, and it does
		# not break the staying-idle requirement) — _act_aircraft skips targeting/shooting while Shaken.
		if is_aircraft(unit):
			last_report = _act(unit)
			last_report["idle_shaken"] = true
			last_report["shoot"] = false
			last_report["can_shoot"] = false
		else:
			last_report = {"unit": unit, "target": null, "action": AiDecision.Action.HOLD,
				"toward": AiDecision.Toward.ENEMY, "shoot": false, "can_shoot": false,
				"dist_in": INF, "dangerous_models": 0, "idle_shaken": true}
	elif army_manager != null and army_manager.transport_of(unit) != null:
		# #230 (official Solo rules p.58): "units inside must always disembark on their
		# first activation (if possible)" — the exit is an Advance move action (#209
		# semantics), so the shot window stays open; Shaken cargo idles inside (rules
		# priority: Shaken forbids actions — the branch above wins).
		last_report = _act_disembark(unit)
	else:
		last_report = _act(unit)
	if not last_move_paths.is_empty():   # it moved: face the enemy (a reached charge: the charged unit)
		var foe := last_report.get("target") as GameUnit
		face_nearest_enemy(unit, foe if foe != null and int(last_report.get("action", -1)) == AiDecision.Action.CHARGE
			and nearest_melee_gap_in(unit, foe) <= MELEE_ENGAGE_IN else null)
	if last_move_paths.is_empty():
		var standing: Dictionary = _dangerous_standing_counts(unit)
		last_report["dangerous_models"] = int(standing["models"])
		last_report["dangerous_dice"] = int(standing["dice"])
	if act_wall_enabled():
		_phase_mark("act", _ph_act)
	var _ph_book := 0
	if act_wall_enabled():
		_ph_book = _phase_enter()
	mark_activated(unit)
	if network_manager != null and network_manager.has_method("broadcast_unit_activation"):
		network_manager.broadcast_unit_activation(unit)
	if turn_manager != null:
		turn_manager.notify_activated(unit)
	_terrain_meter(unit, last_report)
	# NML-1073 M5: an activation the planner never PICKED (a one-unit pool returns above the planner
	# block, so begin()/finish() never ran) still gets a MINIMAL act line — no state, no search trace,
	# because there is none. It exists so acts.jsonl covers EVERY activation and the dice tap's "act"
	# ordinal always resolves to a line. The ordinal guard is what keeps a planner-picked activation
	# from being written twice. No-op when NML_ACT_DUMP is unset.
	if _act_line_seq != _move_act_seq:
		AiActRecorder.auto(_move_act_seq, _current_round(),
			int(unit.unit_properties.get("player_id", 0)), unit.get_name(),
			int(last_report.get("action", -1)))
	AiActRecorder.played(_move_act_seq)   # F-PHANTOM (rules 3.6): this activation RAN; a pick with no marker never did
	ai_unit_activated.emit(unit)
	# M0-3 (NML-1073): one state fingerprint per activation, after every kind (normal act, disembark,
	# Shaken idle, aircraft) has fully resolved and returned — cheap (one sha256 per activation, not
	# per roll) and gated by the same NML_TRACE guard as the dice/rng taps (write-only, no reader).
	if _rng_trace_enabled:
		record_decision({"kind": "digest", "seq": _activation_seq, "sha": state_digest()})
	if act_wall_enabled():
		_phase_mark("book", _ph_book)
		_phase_print()
	return unit


## The unit the NEXT activate_next_ai_unit() will take, WITHOUT resolving its activation. Rules that
## trigger "when a unit is activated" and need the real dice tray (Reanimation) have to fire before
## the decision tree plans the move — otherwise a restored model would stand where its unit no longer
## is. The pick is CACHED, so the following activate_next_ai_unit() consumes it instead of drawing a
## second time: the seeded selection stream stays byte-identical to a run without any peek.
func peek_next_ai_unit() -> GameUnit:
	if _peeked_unit != null and is_eligible(_peeked_unit):
		return _peeked_unit
	_peeked_unit = null
	var eligible := eligible_ai_units()
	if eligible.is_empty():
		return null
	_peeked_unit = _select_ai_unit(eligible)
	return _peeked_unit


## Consume a cached peek (null when there is none, or when the peeked unit stopped being eligible).
func _take_peeked_unit() -> GameUnit:
	var unit := _peeked_unit
	_peeked_unit = null
	return unit if unit != null and is_eligible(unit) else null


## #230 — the cargo's first activation: exit toward the nearest enemy (auto-formation,
## fully within 6\" — the placer owns legality), then the normal volley machinery may fire
## (main re-gates range + LOS as ever). No legal exit spot → the unit holds inside.
func _act_disembark(unit: GameUnit) -> Dictionary:
	var tr: GameUnit = army_manager.transport_of(unit)
	var foe := _nearest_enemy_of(unit)
	var toward: Vector3 = unit_centre(foe) if foe != null else Vector3.INF
	var ok: bool = army_manager.set_unit_embarked(unit, null, false, toward)
	record_decision({"kind": "mission", "unit": unit.get_name(),
		"rule": "Official Solo rules p.58: units inside transports always disembark on their first activation (if possible); the exit is an Advance move action — the shot window stays open",
		"candidates": [],
		"chosen": ("disembarks from %s" % (tr.get_name() if tr != null else "transport")) if ok else "no room — stays inside",
		"why": "cargo first-activation disembark" if ok else "no legal exit spot", "data": {}})
	if not ok or foe == null:
		return {"unit": unit, "target": null, "action": AiDecision.Action.HOLD,
			"toward": AiDecision.Toward.ENEMY, "shoot": false, "can_shoot": false,
			"dist_in": INF, "dangerous_models": 0}
	return {"unit": unit, "target": foe, "action": AiDecision.Action.ADVANCE,
		"toward": AiDecision.Toward.ENEMY, "shoot": true, "can_shoot": true,
		"dist_in": nearest_melee_gap_in(unit, foe), "dangerous_models": 0}


func eligible_ai_units() -> Array:
	return eligible_units_for(ai_slot)


## Eligible (alive, not-yet-activated) units of any player slot — the round-over check reads both sides.
func eligible_units_for(slot: int) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(slot):
		if is_eligible(u):
			out.append(u)
	return out


## #315: resolve the roll-off side pick RELATIVE to the zones the table is drawing
## right now. The flip state persists across games in a session — an absolute
## "swap == ai_neg_z" shortcut handed the player the exact zone he clicked away
## from whenever the previous game left the colours flipped. Pure math, one truth
## for the AI edge and the drawn-colour flip (flipped == human on +Z).
static func deploy_side_resolve(human_neg_z_now: bool, swap: bool) -> Dictionary:
	var human_neg_z_after := (not human_neg_z_now) if swap else human_neg_z_now
	return {"ai_neg_z": not human_neg_z_after, "flipped": not human_neg_z_after}


## #338: HUMAN cargo that still owns an activation this round — alive, not activated,
## embarked in an ON-TABLE transport. Deliberately NOT part of is_eligible: nothing may
## ever auto-activate it (it acts through the radial — disembark, or "Stay aboard").
## The round-over check waits on this list instead of closing the round over it.
func human_cargo_pending() -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(human_slot):
		var gu := u as GameUnit
		if gu == null or gu.is_activated or gu.is_destroyed():
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		var tr: GameUnit = army_manager.transport_of(gu)
		if tr == null or unit_in_reserve(tr):
			continue
		out.append(gu)
	return out


## How many units a side can still activate, as the ALTERNATION counts them: the eligible pool, plus the human's
## passengers (they are not in the pool - nothing may auto-activate them - but a unit leaves its transport with any
## move action of its own, so an embarked unit can still activate: GF Core Rules v3.6.0 p.2, Transport). The AI's own
## cargo is already in the pool (#230). Counting only the pool made the AI play out its whole army in a row (and open
## the next round) while a passenger of the human was still owed its activation.
func units_left_for(slot: int) -> int:
	var n := eligible_units_for(slot).size()
	if slot == human_slot:
		n += human_cargo_pending().size()
	return n


## The official unit pick: Shaken last; then D6 → 2 table sections split along the AI's deployment edge
## (west/east half by centre X), rotating to the other section when the rolled one has no eligible unit;
## then a random eligible unit in that section (seeded _rng → reproducible), with the section's Counter
## units activated only after its non-Counter units (the official Counter overlay).
## Albtraum-only activation-order lookahead: score = the unit's best immediate payoff this activation.
##   shoot: max EV over living enemies within (shoot_range + advance), Sergeant-stamped, Limited-filtered
##   charge: charge_score when the real base gap is within the rush band
##   objective: +OBJ_SEIZE_WORTH when an uncontrolled marker is reachable within the rush band
##              (doubled in the final round — a held marker decides the game, not a wound)
## Ties fall back to the official ordering via the deterministic index. Pure reads only — no state change.
const OBJ_SEIZE_WORTH := 2.5   # activation value of seizing a marker, in expected-wounds currency
const SHOOT_EV_FLOOR := 0.25    # NML-007: a volley under this expected-wounds value never justifies Advance over Rush
const CHARGE_THREAT_IN := 12.0  # NML-007: standard enemy rush/charge band — the safety margin the EV-floor rush keeps
func _select_unit_lookahead(pool: Array) -> GameUnit:
	var best: GameUnit = null
	var best_score := -1.0
	var scores: Array = []
	for u in pool:
		var unit := u as GameUnit
		var score := activation_payoff(unit)
		scores.append({"name": unit.get_name(), "ev": snappedf(score, 0.01)})   # record contract: {name, ev} (line ~179)
		if score > best_score + 0.001:
			best_score = score
			best = unit
	record_decision({"kind": "lookahead", "unit": best.get_name() if best != null else "?",
		"rule": "Albtraum lookahead: activate the unit with the highest immediate payoff (shoot/charge EV + marker worth) — beyond the official random section pick",
		"candidates": scores, "chosen": best.get_name() if best != null else "?",
		"why": "activation-order lookahead", "data": {"best_score": snappedf(best_score, 0.01)}})
	return best if best != null else pool[0]


## ONE unit's immediate activation payoff, in expected-wounds currency — the lookahead's per-unit
## score, extracted so a SECOND consumer can ask the same question. Wave 4: Coordinate's AI policy
## ("activate the most valuable un-activated friend within 12\"") is exactly that question, and the
## maintainer's brief asks for the existing evaluation rather than a private heuristic. Pure reads
## only, no state change — extraction is behaviour-identical for _select_unit_lookahead.
func activation_payoff(unit: GameUnit) -> float:
	if unit == null or army_manager == null:
		return 0.0
	var score := 0.0
	var weapons := _unit_weapons(unit)
	var bands: Dictionary = move_bands_for_unit(unit, movement_range)
	var advance := float(bands.get("advance", 6))
	var rush := float(bands.get("rush", 12))
	var shoot_range := AiArchetype.max_range_inches(weapons) + shooting_range_bonus(unit)
	var centre := unit_centre(unit)
	var profiles := AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(weapons, 0.0)), unit)
	var us := AiEv.ctx_for(unit, false, 0)
	for e in army_manager.get_game_units_for_player(human_slot):
		var enemy := e as GameUnit
		if enemy == null or enemy.get_alive_count() <= 0 or unit_in_reserve(enemy):
			continue
		if enemy.has_method("is_attached") and enemy.is_attached():
			continue
		var dist := MoveIntent.distance_inches(centre, unit_centre(enemy)) - target_range_penalty_in(enemy)
		# DENIAL weighting (ladder round 1 lesson: raw best-payoff-first measured ~0 vs the official
		# pick): the REAL value of choosing the activation order is tempo — hit targets that have NOT
		# acted yet (a kill denies their activation outright), and FINISH damaged units (a dead unit
		# contributes nothing; a hurt one still fights). Both multiply the immediate EV.
		var denial := 1.0
		if not enemy.is_activated:
			denial *= 1.4                              # kill/cripple it BEFORE it acts
		if enemy.get_alive_count() < enemy.models.size():
			denial *= 1.25                             # finishing damaged units converts EV into removals
		# albtraum v2 (avoid_overkill): payoff against a target is capped at what its pool can still
		# absorb after this round's claims — an on-expectation-dead enemy contributes no payoff, so
		# the activation order stops burning early activations on corpses-to-be.
		var pool_cap := INF
		var diff_k := active_difficulty()
		if diff_k != null and diff_k.avoids_overkill():
			pool_cap = maxf(0.0, remaining_pool(enemy))
		if shoot_range > 0 and dist - advance <= float(shoot_range) and not profiles.is_empty():
			var them := AiEv.ctx_for(enemy, majority_in_cover(enemy), 0, _held_now(enemy))
			score = maxf(score, minf(AiEv.shoot_ev(profiles, us, them, maxf(dist - advance, 0.0)), pool_cap) * denial)
		var gap := nearest_melee_gap_in(unit, enemy)
		# #845 option (b): an enemy carrying the attackers-side Rapid Charge grant is in charge
		# range for the lookahead at the extended band too (the same fold _act performs).
		var enemy_band := float(bands.get("charge", rush)) + rapid_charge_reach_bonus_in(unit, enemy)
		if gap <= melee_shroud_charge_in(enemy_band, enemy, _round_now()) and not is_aircraft(enemy):
			var melee := AiEv.stamp_sergeant(filter_limited(unit, AiShooting.melee_profiles(weapons)), unit)
			if not melee.is_empty():
				var their_melee := AiEv.stamp_sergeant(filter_limited(enemy, AiShooting.melee_profiles(_unit_weapons(enemy))), enemy)
				var them2 := AiEv.ctx_for(enemy, false, 0, _held_now(enemy))
				score = maxf(score, minf(AiEv.charge_score(melee, us, their_melee, them2, gap), pool_cap) * denial)
	var obj := _nearest_uncontrolled_objective(centre, unit)
	if obj != NO_OBJECTIVE:
		var od := MoveIntent.distance_inches(centre, obj)
		if od <= rush + OBJECTIVE_CONTROL_IN:
			score += OBJ_SEIZE_WORTH * (2.0 if _is_final_round() else 1.0)
	return score


# === Wave 4 — Coordinate (army-book upgrade, HDF / Human Empire, all five systems) ===============
#
# Official text: "At the end of this unit's activation, another friendly unit within 12" that
# hasn't activated yet may be activated immediately. May not be used if this unit was activated
# via Coordinate."
#
# MAINTAINER RULINGS baked in here:
#   • a bearer that DIED during its own activation hands nothing off (no ghost order),
#   • reserve units are invisible to the hand-off (no target — the unit_in_reserve exclusion that
#     is_eligible() already owns),
#   • ANTI-CHAIN: a unit activated via Coordinate may not hand off again, so at most TWO
#     activations ever ride one hand-off.

const RULE_COORDINATE := "Coordinate"
const COORDINATE_RANGE_IN := 12.0


## Pure refusal reason for a Coordinate hand-off — "" when it may proceed. Kept free of any board
## state so the three refusals are red/green testable without a table (the log lines quote them).
##   "dead"  — the bearer did not survive its own activation
##   "chain" — the bearer was ITSELF activated via Coordinate ("May not be used …")
##   "none"  — nobody legal within range
static func coordinate_refusal(bearer_alive: bool, bearer_via_coordinate: bool, candidates: int) -> String:
	if not bearer_alive:
		return "dead"
	if bearer_via_coordinate:
		return "chain"
	if candidates <= 0:
		return "none"
	return ""


## The Coordinate reach of a bearer, in inches (registry param, 12" fallback).
static func coordinate_range_of(bearer: GameUnit) -> float:
	for e in RulesRegistry.unit_rules_of_primitive(bearer, RULE_COORDINATE):
		return float(((e as Dictionary).get("params", {}) as Dictionary).get("range_in", COORDINATE_RANGE_IN))
	return COORDINATE_RANGE_IN


## Whether `bearer` carries Coordinate for its own (system, faction) — the data gate.
static func carries_coordinate(bearer: GameUnit) -> bool:
	return not RulesRegistry.unit_rules_of_primitive(bearer, RULE_COORDINATE).is_empty()


## Every friendly unit that may take the hand-off from `bearer`: same side, still eligible to
## activate (is_eligible already excludes activated / destroyed / attached / reserve / parked
## cargo) and within the rule's range measured BASE EDGE to base edge — never centre-to-centre,
## the house measurement truth (a 12" reading off a vehicle oval's centre is simply wrong).
func coordinate_candidates(bearer: GameUnit) -> Array:
	var out: Array = []
	if bearer == null or army_manager == null or bearer.is_destroyed():
		return out
	var range_in := coordinate_range_of(bearer)
	var slot := int(bearer.unit_properties.get("player_id", 0))
	for u in eligible_units_for(slot):
		var gu := u as GameUnit
		if gu == null or gu == bearer:
			continue
		if nearest_melee_gap_in(bearer, gu) <= range_in:
			out.append(gu)
	return out


## The AI's Coordinate pick: the most valuable un-activated friend in range, valued by the SAME
## activation-payoff evaluation the activation-order lookahead uses (maintainer brief). Ties break
## on the deterministic candidate order, so a seeded run reproduces. null when nobody is legal.
## Writes one decision record so the dev lane can explain the hand-off.
func coordinate_candidate(bearer: GameUnit) -> GameUnit:
	var cands := coordinate_candidates(bearer)
	if cands.is_empty():
		return null
	var best: GameUnit = null
	var best_v := -1.0
	var scores: Array = []
	for c in cands:
		var gu := c as GameUnit
		var v := activation_payoff(gu) + float(gu.get_alive_count()) * 0.1
		scores.append({"name": gu.get_name(), "ev": snappedf(v, 0.01)})
		if v > best_v + 0.001:
			best_v = v
			best = gu
	if best == null:
		best = cands[0] as GameUnit
	record_decision({"kind": "coordinate", "unit": bearer.get_name(),
		"rule": "Coordinate: at the end of this unit's activation another un-activated friendly unit within %d\" may activate immediately" % int(coordinate_range_of(bearer)),
		"candidates": scores, "chosen": best.get_name(),
		"why": "hand the activation to the highest immediate payoff in range",
		"data": {"best_score": snappedf(best_v, 0.01)}})
	return best


## Force the NEXT AI activation onto `unit` (the Coordinate receiver) and stamp its hand-off
## marker. The forced pick bypasses the seeded section draw on purpose — the rule names the unit,
## the D6 does not — and consumes no RNG, so the rest of the seeded stream is untouched.
func coordinate_hand_off(unit: GameUnit) -> void:
	if unit == null:
		return
	unit.mark_activated_via_coordinate()
	_peeked_unit = unit


# === Wave 4 — Extended Buff Range (army-book upgrade, HDF / Human Empire, all five systems) =====
#
# GF / AoF / AoFR: "If this unit is within 24" of another friendly unit with this rule that has a
# Hero in it, then that Hero may use special rules that allow it to pick friendly units within 12"
# (except for spells) on this unit as if it was in range."
# GFF / AoFS print the same rule with "that is within 6" of a friendly Hero" instead — a data
# difference (params.hero_link_in), not a second code path.
#
# MAINTAINER RULINGS baked in here:
#   • ONE living carrier model is enough for "a unit with this rule"; when the last carrier dies
#     the unit stops relaying (the unit-level rule read follows the unit's live models),
#   • EXACTLY ONE HOP — never a daisy chain. The registry's old "daisy-chain" note was an
#     over-reading and is corrected with this wave.

const RULE_EXTENDED_BUFF_RANGE := "Extended Buff Range"
const EBR_RELAY_RANGE_IN := 24.0
const EBR_PICK_RANGE_IN := 12.0


## Pure relay predicate — the whole rule in one line, so each clause is red/green testable without
## a table. `relay_gap_in` is measured BASE EDGE to base edge (see coordinate_candidates for why).
static func ebr_relay_ok(target_carries_rule: bool, relay_carries_rule: bool,
		relay_has_hero: bool, relay_gap_in: float, relay_range_in: float) -> bool:
	return target_carries_rule and relay_carries_rule and relay_has_hero \
		and relay_gap_in <= relay_range_in


## Whether `unit` counts as "a unit with this rule": ANY living member of its joined chain carries
## Extended Buff Range for its own (system, faction). Maintainer ruling 1 — one living radio
## operator is enough, and the unit loses the relay when its last carrier dies. Item-granted
## carriers ride along: RulesRegistry.unit_rules_of_primitive reads item_grants too. HONEST
## APPROXIMATION (same one the Ambush Beacon documents): the import records grants per UNIT, not
## per model index, so an item-granted rule lives as long as the unit does.
static func unit_carries_ebr(unit: GameUnit) -> bool:
	if unit == null:
		return false
	for m in joined_chain_of(unit):
		var gu := m as GameUnit
		if gu.get_alive_count() > 0 \
				and not RulesRegistry.unit_rules_of_primitive(gu, RULE_EXTENDED_BUFF_RANGE).is_empty():
			return true
	return false


## The living joined unit (host + attached heroes, deduped) — the same chain main._solo_joined_chain
## walks, as a static so the pure rule readers above need no main.
static func joined_chain_of(unit: GameUnit) -> Array:
	var out: Array = []
	if unit == null:
		return out
	var cands: Array = [unit]
	if unit.has_method("get_attached_to"):
		cands.append(unit.get_attached_to())
	if unit.has_method("get_attached_heroes"):
		cands.append_array(unit.get_attached_heroes())
	for c in cands:
		var gu := c as GameUnit
		if gu != null and is_instance_valid(gu) and not out.has(gu):
			out.append(gu)
	return out


## Whether the relay unit satisfies the rule's HERO clause. hero_link_in == 0 (GF/AoF/AoFR) means
## the Hero must be IN the unit; hero_link_in > 0 (GFF/AoFS skirmish wording) means any friendly
## Hero standing within that many inches of the relay unit will do. Dead heroes never count.
func ebr_relay_has_hero(relay: GameUnit, hero_link_in: float) -> bool:
	if relay == null:
		return false
	for m in joined_chain_of(relay):
		var gu := m as GameUnit
		if gu.get_alive_count() > 0 and gu.is_hero():
			return true
	if hero_link_in <= 0.0 or army_manager == null:
		return false
	var slot := int(relay.unit_properties.get("player_id", 0))
	for u in army_manager.get_game_units_for_player(slot):
		var gu2 := u as GameUnit
		if gu2 == null or gu2 == relay or gu2.get_alive_count() <= 0 or unit_in_reserve(gu2):
			continue
		if not gu2.is_hero():
			continue
		if nearest_melee_gap_in(relay, gu2) <= hero_link_in:
			return true
	return false


## The Extended Buff Range params of a unit (its own entry, so the skirmish books' hero_link_in
## rides along), with the printed GF numbers as fallback.
static func ebr_params_of(unit: GameUnit) -> Dictionary:
	for e in RulesRegistry.unit_rules_of_primitive(unit, RULE_EXTENDED_BUFF_RANGE):
		var p: Dictionary = (e as Dictionary).get("params", {})
		return {"relay_range_in": float(p.get("relay_range_in", EBR_RELAY_RANGE_IN)),
			"pick_range_in": float(p.get("pick_range_in", EBR_PICK_RANGE_IN)),
			"hero_link_in": float(p.get("hero_link_in", 0.0)),
			"excludes_spells": bool(p.get("excludes_spells", true))}
	return {}


## TC-081 (maintainer 31.07.): cargo that activates BEFORE its ride has moved throws the
## ride away — the mandatory first-activation disembark (p.58) would exit at the deploy
## spot. True while the transport is alive, same-side and still un-activated this round.
func _cargo_should_wait_for_ride(u: GameUnit) -> bool:
	if u == null or army_manager == null:
		return false
	var tr: GameUnit = army_manager.transport_of(u)
	if tr == null or tr.is_destroyed() or tr.is_activated:
		return false
	return int(tr.unit_properties.get("player_id", 0)) == int(u.unit_properties.get("player_id", 0))


## Whether THIS activation lets a one-unit pool reach the rollout (NML-1073 M5 experiment). The env
## bit and the preset bit are OR'd, exactly like the other research seams; the planner must be live
## either way, because there is nothing else for a one-unit pool to be routed INTO.
func _pool1_rollout_active() -> bool:
	var diff := active_difficulty()
	return (_pool1_rollout_env or (diff != null and diff.pool1_rollout)) and _planner_active()


func _select_ai_unit(eligible: Array) -> GameUnit:
	_move_act_seq += 1   # NML-1073 M5: ONE bump per activation, above every exit (see _move_act_seq)
	# TC-081: defer embarked cargo while its transport has not acted — the transport sits in
	# the same pool, so it always comes first; the deferral yields when ONLY cargo is left
	# (never a stall). One decision record per unit and round keeps it explainable.
	var undeferred: Array = []
	for u0 in eligible:
		var cu := u0 as GameUnit
		if _cargo_should_wait_for_ride(cu):
			var rkey := "%s#%d" % [cu.get_name(), army_manager.current_round if army_manager != null else 0]
			if not _cargo_wait_logged.has(rkey):
				_cargo_wait_logged[rkey] = true
				var wtr: GameUnit = army_manager.transport_of(cu)
				record_decision({"kind": "mission", "unit": cu.get_name(),
					"rule": "cargo activates after its transport — disembarking before the ride moves wastes the lift (TC-081)",
					"candidates": [], "chosen": "waits inside %s" % (wtr.get_name() if wtr != null else "transport"),
					"why": "transport has not acted yet", "data": {}})
			continue
		undeferred.append(u0)
	if not undeferred.is_empty():
		eligible = undeferred
	var fresh: Array = []
	var shaken: Array = []
	for u in eligible:
		if (u as GameUnit).is_shaken:
			shaken.append(u)
		else:
			fresh.append(u)
	var pool: Array = fresh if not fresh.is_empty() else shaken
	# NML-1073 M5 (EXPERIMENT, default off): with the knob OFF this is the shipped shortcut, byte for
	# byte — a one-unit pool returns here, above everything. With it ON the unit falls through to the
	# planner block: no choice of UNIT is left, but there is still a choice of ACTION, and with the knob OFF
	# the decision tree makes it (the 1-ply plan() that used to answer in _solve_planner is gone).
	var one_left := pool.size() == 1
	if one_left and not _pool1_rollout_active():
		return pool[0]
	# PLANNER_V0 (NML-995): WHICH unit activates becomes part of the pick — plan()
	# ranks every pool unit's best action in mission currency. Sits above the
	# ALBTRAUM lookahead (the planner difficulty subsumes it); consumes no RNG,
	# so a null fallback leaves the seeded draw byte-identical.
	if _planner_active():
		var planned := _planner_pick_unit(pool)
		if planned != null:
			return planned
	# A DECLINE on a one-unit pool lands EXACTLY where the shortcut landed: return the unit, above the
	# ALBTRAUM lookahead and above the D6 section roll. Falling through would reach the lookahead pick
	# (its own seeded noisy_pick) or the "deploy_side"/"section_pick" draws off _rng — decisions the
	# shipped path never makes, which would shift every later roll in the game.
	if one_left:
		return pool[0]
	# ALBTRAUM LOOKAHEAD (the grade's first REAL engine differentiator — before this, albtraum ==
	# kriegsherr): instead of the official random D6-section pick, evaluate every eligible unit's IMMEDIATE
	# activation value (best shoot/charge EV + objective-seize worth, final-round weighted) and activate
	# the most valuable one first. Deterministic + explainable (a "lookahead" record carries the scores);
	# Shaken units still activate last (they can only idle). Kriegsherr and below keep the official pick.
	var la_diff := active_difficulty()
	if la_diff != null and la_diff.lookahead and not fresh.is_empty() and pool == fresh:
		return _select_unit_lookahead(pool)
	var west: Array = []
	var east: Array = []
	for u in pool:
		if unit_centre(u).x < 0.0:
			west.append(u)
		else:
			east.append(u)
	var roll_west: bool = _draw_traced(1, 6, "deploy_side") <= 3
	var section: Array = west if roll_west else east
	if section.is_empty():
		section = east if roll_west else west   # rotate to the other section (rule: no eligible unit there)
	# Counter overlay (GF/AoF v3.5.1 solo rules p.57: "AI units with Counter are always activated after all
	# other friendly non-Counter units in their section have been activated") — pick among the section's
	# non-Counter units first; Counter units only when none remain.
	var non_counter: Array = []
	for u in section:
		if not has_counter(AiShooting.melee_profiles(_unit_weapons(u)), (u as GameUnit).get_special_rules()):
			non_counter.append(u)
	var counter_deferred: bool = not non_counter.is_empty() and non_counter.size() < section.size()
	if not non_counter.is_empty():
		section = non_counter
	# LARGE-BASES-FIRST (AI plausibility wave 1, big-model maneuvering): the official pick draws a RANDOM
	# eligible unit from the section — a die roll the hybrid policy may fill with judgment. At high
	# coordination grades the section's LARGE bases (Carnivo-Rex class) activate before small friends
	# fill the lanes, so the big model still has room to plan its move. The pick stays random WITHIN the
	# preferred pool (same seeded stream); the Shaken/Counter overlays keep their precedence above.
	var diff := active_difficulty()
	var large_first := false
	if diff != null and diff.focus_fires() and section.size() > 1:
		var large: Array = []
		for u in section:
			if _move_base_radius_m(_moving_models(u as GameUnit)) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS:
				large.append(u)
		if not large.is_empty() and large.size() < section.size():
			section = large
			large_first = true
	var picked: GameUnit = section[_draw_traced(0, section.size() - 1, "section_pick")]
	record_decision({"kind": "pick", "unit": picked.get_name(),
		"rule": "Solo v3.5.0: D6 section roll, random eligible; Shaken last; Counter last in section (p.57)",
		"candidates": [], "chosen": picked.get_name(),
		"why": ("large bases first" if large_first else ("counter units deferred" if counter_deferred
			else ("shaken pool" if fresh.is_empty() else "section roll"))),
		"data": {"west": west.size(), "east": east.size(), "rolled_west": roll_west,
			"eligible": eligible.size(), "large_first": large_first}})
	return picked


## The move/charge target for an AI unit — the OPR Solo & Co-Op v3.5.0 targeting rule (p.2 / p.57):
## the NEAREST valid enemy, preferring not-yet-activated targets. Distances are compared in 1" bands
## (TARGET_TIE_BAND_IN); a GENUINE tie — where the official rules would roll a die — is ranked by the EV
## metric instead (hybrid policy): the charge matchup score for a unit with melee weapons (Furious /
## Thrust / Impact in; the defender's Counter reduces it; our Fearless raises risk tolerance), else the
## shooting EV at that distance. Deterministic; the decision is recorded for the dev-mode lane.
## POST-MOVE RETARGET (Bug 27/28): the shooting eligibility below is judged against the pre-move DECISION
## target, so an Advance toward an objective (do_shoot false) or a decided target left out of range by the
## move suppressed a legal shot the unit still had against ANOTHER enemy. Per OPR an Advance always allows
## shooting — so after the move we scan EVERY enemy from the CURRENT position and return the best one in
## range + line of sight (highest shoot EV; Indirect waives LOS). null = genuinely nothing to shoot.
## B6 slot fix (test-game diagnosis): the enemy side derives from the ACTOR's player id, never from
## the session's human_slot — in both-AI games a retarget computed for the non-active side searched
## its OWN army for targets and found nothing (a silent no-shot).
func enemy_slot_of(actor: GameUnit) -> int:
	var pid: int = int(actor.unit_properties.get("player_id", ai_slot)) if actor != null else ai_slot
	return human_slot if pid == ai_slot else ai_slot


## B2/B6: WHY does this armed unit end its activation without a volley? One human-readable reason
## from the same gates best_shoot_target_now applies — range, line of sight, or an empty board.
func _no_shot_reason(unit: GameUnit, base_range: int) -> String:
	if army_manager == null:
		return "no enemies"
	var from := unit_centre(unit)
	var nearest := INF
	var in_range_no_los := 0
	var standing := 0
	for h in army_manager.get_game_units_for_player(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu == null or hu.is_destroyed() or unit_in_reserve(hu):
			continue
		if hu.has_method("is_attached") and hu.is_attached():
			continue
		standing += 1
		var reach: int = int(effective_shoot_reach_in(float(base_range), hu))
		var d := shoot_reach_gap_in(unit, hu, MoveIntent.distance_inches(from, unit_centre(hu)))
		nearest = minf(nearest, d)
		if reach > 0 and d <= float(reach) and not _has_los(unit, hu):
			in_range_no_los += 1
	if standing == 0:
		return "no enemies on the table"
	if in_range_no_los > 0:
		return "%d enem%s in range but none in line of sight" % [in_range_no_los, ("y" if in_range_no_los == 1 else "ies")]
	return "nearest enemy %.1f\" away, weapon reach %d\"" % [nearest, base_range]


## The table's Hold read for a TARGET context: the unit has not moved this round (`moved_round`
## stamp vs the army manager's round — the same source main.gd's `_solo_unit_held` uses). No stamp,
## no unit or no manager means held, the old default.
func _held_now(unit: GameUnit) -> bool:
	if unit == null or army_manager == null:
		return true
	return int(unit.unit_properties.get("moved_round", -1)) != army_manager.current_round


func best_shoot_target_now(ai_unit: GameUnit, held: bool = true) -> GameUnit:
	if army_manager == null:
		return null
	var weapons := _unit_weapons(ai_unit)
	var base_range: int = _gate_reach_in(ai_unit)
	if base_range <= 0:
		return null
	var indirect: bool = has_indirect_ranged(weapons) and indirect_ignores_los(ai_unit, held)
	var from := unit_centre(ai_unit)
	var profiles := AiEv.stamp_sergeant(filter_limited(ai_unit, AiShooting.profiles_in_range(weapons, 0.0)), ai_unit)
	var us := AiEv.ctx_for(ai_unit, majority_in_cover(ai_unit), counter_models_of(ai_unit), held)
	var best: GameUnit = null
	var best_ev := 0.0
	for h in army_manager.get_game_units_for_player(enemy_slot_of(ai_unit)):
		var hu := h as GameUnit
		if hu == null or unit_in_reserve(hu):
			continue
		# G4R5 R8 (EPOCH_73_V36, Hero rule): a chain whose host models are all dead but whose joined hero lives is
		# not destroyed - the hero IS the unit now and stays a target through its host.
		if hu.is_destroyed() and not (AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 and combined_alive(hu) > 0):
			continue
		if hu.has_method("is_attached") and hu.is_attached():
			continue
		var reach: int = int(effective_shoot_reach_in(float(base_range), hu))   # Aircraft -12" + Ranged Shrouding
		if reach <= 0:
			continue
		var d := shoot_reach_gap_in(ai_unit, hu, MoveIntent.distance_inches(from, unit_centre(hu)))
		if d > float(reach):
			continue
		if not indirect and not _has_los(ai_unit, hu) \
				and not grants_indirect_to_attackers(hu):   # wave 6 — the Indirect Mark's once-grant
			continue
		var them := AiEv.ctx_for(hu, majority_in_cover(hu), counter_models_of(hu), _held_now(hu))
		var ev: float = AiEv.shoot_ev(profiles, us, them, d) if not profiles.is_empty() else (100.0 - d)
		if best == null or ev > best_ev:
			best = hu
			best_ev = ev
	return best


## True when the LAST nearest_human_unit pick walked past a strictly nearer enemy because
## that enemy had already acted (the official not-activated-first key, Solo v3.5.0 p.2).
## Community #164: this is the by-the-book choice that READS irrational without a reason —
## the battle log tags exactly these picks. Transient: valid right after the call.
var last_target_passed_activated: bool = false


func nearest_human_unit(ai_unit: GameUnit) -> GameUnit:
	last_target_passed_activated = false
	if army_manager == null:
		return null
	var from := unit_centre(ai_unit)
	# An Aircraft can't be charged (GF v3.5.1) — for a unit with NO ranged weapons it is no valid
	# target at all (it can never attack it), so the nearest-target key skips it.
	var melee_only: bool = AiShooting.profiles_in_range(_unit_weapons(ai_unit), 0.0).is_empty()
	var cands: Array = []
	for h in army_manager.get_game_units_for_player(enemy_slot_of(ai_unit)):   # B6: actor-derived side
		var hu := h as GameUnit
		if hu == null or unit_in_reserve(hu):
			continue   # skip any unit still off-table in Ambush reserve (findings 3/4)
		# G4R5 R8b (EPOCH_73_V36, Hero rule): a chain whose host models are all dead but whose joined hero lives is
		# not destroyed - the hero IS the unit now and stays the target through its host.
		if hu.is_destroyed() and not (AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 and combined_alive(hu) > 0):
			continue   # skip destroyed units
		if hu.has_method("is_attached") and hu.is_attached():
			continue   # a joined hero is PART of its host unit — you target the unit, never the hero alone
		if melee_only and is_aircraft(hu):
			continue   # unchargeable and out of reach for a pure melee unit — never "the nearest valid target"
		var d := MoveIntent.distance_inches(from, unit_centre(hu))
		cands.append({"unit": hu, "d": d, "band": int(floorf(d / TARGET_TIE_BAND_IN)),
			"activated": hu.is_activated, "ev": 0.0})
	if cands.is_empty():
		return null
	# Official key: not-yet-activated first, then nearest (banded).
	var tied: Array = [cands[0]]
	for i in range(1, cands.size()):
		var cmp := _target_key_compare(cands[i], tied[0])
		if cmp < 0:
			tied = [cands[i]]
		elif cmp == 0:
			tied.append(cands[i])
	var why := "official: nearest, not-activated first"
	var chosen: Dictionary = tied[0]
	if tied.size() >= 1:   # EV fill even for a single candidate — the [target] log line showed EV 0.00 (maintainer 2026-07-22)
		# A genuine tie: rank by EV (utility instead of the rules' die roll — hybrid policy). Wave 5:
		# expended Limited profiles are filtered out and the Sergeant facet is stamped on BOTH sides,
		# so the score sees the same weapon state the dice would roll.
		var our_weapons := _unit_weapons(ai_unit)
		var our_melee := AiEv.stamp_sergeant(filter_limited(ai_unit, AiShooting.melee_profiles(our_weapons)), ai_unit)
		var us := AiEv.ctx_for(ai_unit, majority_in_cover(ai_unit), counter_models_of(ai_unit))
		for t in tied:
			var td := t as Dictionary
			var hu := td["unit"] as GameUnit
			# Real terrain cover feeds the EV (field-test finding 6): a defender whose majority sits in
			# woods/ruins is worth less to shoot — the EV must see it, not a hardcoded false.
			var them := AiEv.ctx_for(hu, majority_in_cover(hu), counter_models_of(hu), _held_now(hu))
			if our_melee.is_empty():
				# Targeting an Aircraft costs -12" of range — fold it into the EV distance so the
				# range gates inside shoot_ev see the effective reach (system-scoped; 0 otherwise).
				td["ev"] = AiEv.shoot_ev(AiEv.stamp_sergeant(
					filter_limited(ai_unit, AiShooting.profiles_in_range(our_weapons, 0.0)), ai_unit), us, them,
					float(td["d"]) + target_range_penalty_in(hu))
			else:
				td["ev"] = AiEv.charge_score(our_melee, us,
					AiEv.stamp_sergeant(filter_limited(hu, AiShooting.melee_profiles(_unit_weapons(hu))), hu), them,
					nearest_melee_gap_in(ai_unit, hu))
		var diff := active_difficulty()
		if tied.size() == 1:
			pass   # single candidate: EV computed for the log, selection trivial
		elif diff == null:
			# DEFAULT AI (and human-vs-AI): the sharp pick — the earliest maximum-EV tied target. Byte-identical.
			for t in tied:
				if float((t as Dictionary)["ev"]) > float(chosen["ev"]):
					chosen = t
			why = "ev tie-break"
		else:
			# ARENA: the difficulty knobs shape which of the (equally legal) tied targets is taken.
			chosen = _difficulty_target_pick(ai_unit, tied, diff)
			why = "ev tie-break (%s)" % diff.grade_name
	# The official key can walk PAST a nearer enemy that has already acted — the surprising
	# case the battle log must explain (community #164). Exact test: the chosen target has
	# not acted yet AND a strictly nearer band exists — that nearer candidate must have been
	# activated, else it would have won the key itself.
	if not bool(chosen["activated"]):
		for c in cands:
			if int((c as Dictionary)["band"]) < int(chosen["band"]):
				last_target_passed_activated = true
				break
	# Write down the SET the official key ranked, not just its winner: a rule that claims "nearest of N"
	# is neither provable nor refutable while the record names one unit and claims N. The TIE GROUP goes
	# first (tools/tactic_audit.py looks the chosen name up here, and a same-named also-ran must not
	# shadow it), then the also-rans. Every entry carries the key it was ranked by, but only a tie-group
	# member carries an "ev" — the rest were never scored, and a 0.00 would read as a computed verdict.
	# Record-only: `chosen` was decided above and nothing below feeds back into it.
	var rec_cands: Array = []
	for t in tied:
		var td := t as Dictionary
		rec_cands.append({"name": (td["unit"] as GameUnit).get_name(), "ev": float(td["ev"]),
			"key": [td["activated"], td["band"]], "tied": true})
	for c in cands:
		if rec_cands.size() >= TARGET_RECORD_CAND_CAP:
			break   # capped — the tie group above stays complete, the also-rans fill what is left
		var cd := c as Dictionary
		if _target_key_compare(cd, tied[0] as Dictionary) == 0:
			continue   # already written above as a tie-group member
		rec_cands.append({"name": (cd["unit"] as GameUnit).get_name(),
			"key": [cd["activated"], cd["band"]], "tied": false})
	record_decision({"kind": "target", "unit": ai_unit.get_name(),
		"rule": "Solo v3.5.0 p.2: nearest valid target, not-activated first",
		"candidates": rec_cands, "chosen": (chosen["unit"] as GameUnit).get_name(), "why": why,
		"data": {"considered": cands.size(), "listed": rec_cands.size(), "dist_in": float(chosen["d"]),
			"passed_nearer_activated": last_target_passed_activated}})
	return chosen["unit"] as GameUnit


## ARENA — pick the taken target from a set of GENUINELY TIED candidates (same official key; EV already
## filled) under a difficulty. Every candidate here is an equally-legal choice, so the knobs shape only
## CLEVERNESS: rule_exploitation narrows by the weapon overlay (Deadly→Tough…), coordination orders for
## focus-fire vs spread, ev_noise deviates to the 2nd/3rd-best. Deterministic; each application is recorded.
func _difficulty_target_pick(ai_unit: GameUnit, tied: Array, diff: SoloDifficulty) -> Dictionary:
	var pool: Array = tied.duplicate()
	# rule_exploitation: press the weapon overlay to narrow the tie (Solo & Co-Op v3.5.0 p.2 targeting keys).
	# Lower grades skip it — they leave the Deadly-onto-Tough / AP-onto-armour optimisation unused.
	var exploited := false
	if diff.exploits_rules() and pool.size() > 1:
		var overlay: int = AiTargeting.weapon_overlay(_all_weapon_rules(ai_unit))
		if overlay != AiTargeting.Overlay.NONE:
			var descs: Array = []
			for t in pool:
				descs.append(_overlay_descriptor(t as Dictionary))
			var keep: Array = AiTargeting.tied_with_best(descs, overlay, AiTargeting.best_index(descs, overlay))
			if not keep.is_empty() and keep.size() < pool.size():
				var narrowed: Array = []
				for i in keep:
					narrowed.append(pool[i])
				pool = narrowed
				exploited = true
	# coordination: order best-first for FOCUS FIRE (highest EV first) or worst-first to SPREAD onto another
	# tied target. A total order (EV, then original tie index) keeps it deterministic regardless of sort stability.
	# albtraum v2 (avoid_overkill): the ranking EV is CAPPED at the target's remaining wound pool minus the
	# round's claims — a tied target that earlier activations already kill on expectation ranks by its
	# absorbable remainder (usually 0), so the focus fire rolls onto the next live target instead of stacking.
	var focus := diff.focus_fires()
	var cap_overkill := diff.avoids_overkill()
	for i in range(pool.size()):
		var pd := pool[i] as Dictionary
		pd["_i"] = i
		var ev := float(pd["ev"])
		pd["_rank_ev"] = minf(ev, maxf(0.0, remaining_pool(pd["unit"] as GameUnit))) if cap_overkill else ev
	pool.sort_custom(func(a, b) -> bool:
		var ea := float((a as Dictionary)["_rank_ev"])
		var eb := float((b as Dictionary)["_rank_ev"])
		if ea != eb:
			return (ea > eb) if focus else (ea < eb)
		return int((a as Dictionary)["_i"]) < int((b as Dictionary)["_i"]))
	# ev_noise: deviate to the 2nd/3rd-best of the coordination ordering with the seeded probability.
	var idx: int = diff.noisy_pick(pool.size(), _knob_seed_parts(ai_unit))
	var chosen: Dictionary = pool[idx]
	record_decision({"kind": "difficulty", "unit": ai_unit.get_name(),
		"rule": "ARENA target knobs (%s): overlay/coordination/ev_noise on a genuine tie — always legal" % diff.grade_name,
		"candidates": [], "chosen": (chosen["unit"] as GameUnit).get_name(),
		"why": ("focus-fire" if focus else "spread") + (" +noise" if idx > 0 else ""),
		"data": {"grade": diff.grade_name, "exploited": exploited, "spread": not focus,
			"deviation": idx, "tied": tied.size(), "pool": pool.size(),
			"overkill_capped": cap_overkill}})
	return chosen


## Every special-rule string carried by the unit's weapons — the input to the dominant targeting overlay.
func _all_weapon_rules(unit: GameUnit) -> Array:
	var out: Array = []
	for w in _unit_weapons(unit):
		var rules: Array = []
		if w is Object and (w as Object).get("special_rules") != null:
			rules = (w as Object).special_rules
		elif w is Dictionary:
			rules = (w as Dictionary).get("special_rules", [])
		for r in rules:
			out.append(r)
		var reach := int((w as Object).get("range_value")) if w is Object else int((w as Dictionary).get("range_value", 0))
		var takedown_name := AiEv.takedown_rule_for_profile(unit, reach)
		if not takedown_name.is_empty() and not out.has(takedown_name):
			out.append(takedown_name)
	return out


## Build the AiTargeting candidate descriptor for one tied enemy (for the overlay narrowing). Upgrade-cost
## tiers are not representable in this data (flagged in docs/SOLO_AI_RULES_COVERAGE.md) → defaults.
func _overlay_descriptor(td: Dictionary) -> Dictionary:
	var hu := td["unit"] as GameUnit
	var tough: int = maxi(AiEv.unit_rating(hu, "Tough"), 1)
	var alive: int = maxi(hu.get_alive_count(), 1)
	return {"dist": float(td["d"]), "activated": bool(td.get("activated", false)),
		"in_cover": majority_in_cover(hu), "defense": hu.get_defense(),
		"is_hero": hu.is_hero(), "has_upgrade": false, "upgrade_cost": 0,
		"single_tough": alive == 1 and tough > 1, "has_tough": tough > 1,
		"remaining_tough": tough * alive,
		# #339: the unit-level tie path has no single weapon profile, so the Blast
		# overlay stays neutral here (0 for every candidate = the base key decides).
		"blast_pref": 0}


## Official target ordering: not-yet-activated before activated, then the nearer 1" distance band.
## Returns <0 when `a` outranks `b`, 0 on a genuine tie, >0 otherwise.
static func _target_key_compare(a: Dictionary, b: Dictionary) -> int:
	var aa := 1 if bool(a.get("activated", false)) else 0
	var bb := 1 if bool(b.get("activated", false)) else 0
	if aa != bb:
		return aa - bb
	return int(a.get("band", 0)) - int(b.get("band", 0))


## How many D3 a Bounding-family placement rolls (NML-937). v3.5.3 raised the boosted blink/step
## upgrades from "within D3\"" to "within 2D3\"", and the registry carries that as `dice_count`
## (the GF/GFF books) or as the "NdM" shape in `place_die` (the AoF books) — both are read here, so
## the number of dice is DATA. 1 when neither key is present: the pre-3.5.3 single die, i.e. a
## missing map leaves the shipped behaviour byte-identical.
static func bounding_dice_count(params: Dictionary) -> int:
	if params.has("dice_count"):
		return maxi(int(params["dice_count"]), 1)
	var pd := str(params.get("place_die", "")).to_lower()
	if pd.contains("d"):
		var head := pd.get_slice("d", 0).strip_edges()
		if head.is_valid_int():
			return maxi(int(head), 1)
	return 1


## One activation by the FULL official OPR Solo & Co-Op v3.5.0 decision tree (goal 003 P3 — the sim's brain
## wired into the real game). Classify the archetype, pick the nearest un-activated enemy AND the nearest
## objective this side does not control, build the tree context, resolve the action toward the objective or
## the enemy, and execute a terrain-aware move (Difficult halves, walls are steered around, Dangerous is
## surfaced for main to roll on the real dice tray). Reports {unit, target, action, toward, shoot, can_shoot,
## dist_in, dangerous_models} so main resolves shooting / the charge melee / the Dangerous test with real dice.
## G5 (NML-963): every rule note carries its channel decision at creation. `travels` marks a
## rule applied or refused at a point the opponent cannot observe (#291 yardstick) — main's
## printing point routes exactly those through the MP log channel; the rest stay local.
static func _rule_note(report: Dictionary, text: String, travels: bool) -> void:
	(report["rule_notes"] as Array).append({"text": text, "travels": travels})


## #319 — movement-commitment hysteresis: a NON-driven unit (the commander only persists targets
## for close-and-fight roles) re-picked "the nearest enemy" fresh every activation, so units
## oscillated between similar-distance targets round after round (community log: Iron Veterans
## rushing a different thing five activations straight). The committed target is kept unless the
## fresh pick is MEANINGFULLY closer — under this factor of the committed target's distance.
const STICKY_SWITCH_FACTOR := 0.8

## unit_id -> the unit_id of the movement target committed at its last activation.
var _move_commitments: Dictionary = {}


## The commitment filter: keep last activation's movement target over a same-ish-distance fresh
## pick; release it when it died, left the table, or the fresh pick is meaningfully closer. The
## caller stores the FINAL pick (after the futility retarget) back into the commitment.
func _sticky_move_target(unit: GameUnit, new_target: GameUnit, report: Dictionary) -> GameUnit:
	if new_target == null:
		_move_commitments.erase(unit.unit_id)
		return null
	var prev_id := str(_move_commitments.get(unit.unit_id, ""))
	if prev_id == "" or prev_id == new_target.unit_id or army_manager == null:
		return new_target
	var prev: GameUnit = null
	for h in army_manager.get_game_units_for_player(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu != null and hu.unit_id == prev_id:
			prev = hu
			break
	if prev == null or prev.is_destroyed() or unit_in_reserve(prev):
		return new_target   # commitment released — the target is gone
	var from := unit_centre(unit)
	var d_new := MoveIntent.distance_inches(from, unit_centre(new_target))
	var d_prev := MoveIntent.distance_inches(from, unit_centre(prev))
	if d_new < d_prev * STICKY_SWITCH_FACTOR:
		return new_target   # meaningfully closer — a real reason to switch
	_rule_note(report, "%s: stays on %s — %s is not meaningfully closer (%.1f\" vs %.1f\")" % [
		unit.get_name(), prev.get_name(), new_target.get_name(), d_new, d_prev], true)
	record_decision({"kind": "target", "unit": unit.get_name(),
		"rule": "#319 commitment hysteresis: keep the committed movement target unless the fresh nearest is meaningfully closer (under %.0f%% of the committed distance)" % (STICKY_SWITCH_FACTOR * 100.0),
		"candidates": [], "chosen": prev.get_name(), "why": "committed target held",
		"data": {"fresh": new_target.get_name(), "d_fresh_in": snappedf(d_new, 0.1), "d_committed_in": snappedf(d_prev, 0.1)}})
	return prev


## #321 — the futility floor: a charge expected to deal fewer wounds than this is no plan, it is a
## wasted activation walking into counter-strikes (community log: Q6 melee vs a Tough-15 Def-2 tank,
## ~0.08 expected wounds a charge, rushed at for three rounds). Value in expected wounds; ordinary
## infantry-vs-infantry charges sit far above it (a 10-man 4+/4+ trade computes to ~2.5).
const FUTILE_CHARGE_EV := 0.2


## True when `unit`'s best charge into `target_unit` computes under the futility floor (sergeant-
## stamped, limited-filtered melee profiles — the same context the Versatile Reach EV judge uses).
## A unit with NO melee profiles is NOT gated: missing loadout data proves nothing (test fixtures
## and data-less imports charge exactly as before — the same missing-data discipline as the
## split-fire bearer fix). The gate refuses only what the data AFFIRMATIVELY shows is hopeless.
## NML-1026 (body campaign F2): ONE charge-legality truth for every adoption
## path (clone/planner/position solver). Mirrors the tree's RULE gates — band
## (incl. Melee Shrouding), aircraft, and the p.11 difficult cap. Futility and
## the dangerous toll are EV PREFERENCES, not legality — the adopting brain may
## overrule those knowingly; it may never break a rule.
func charge_illegal_why(unit: GameUnit, tgt: GameUnit, band_in: float) -> String:
	if is_aircraft(tgt):
		return "aircraft cannot be charged"
	var gap := nearest_melee_gap_in(unit, tgt)
	# #845 option (b): the target's attackers-side Rapid Charge grant (Mark record) extends the
	# band for THIS charge by the granting rule's own rush_mod.
	var band := melee_shroud_charge_in(band_in + rapid_charge_reach_bonus_in(unit, tgt), tgt, _round_now())
	if gap > band:
		return "out of charge band (%.1f\" > %.1f\")" % [gap, band]
	if _charge_capped_by_difficult(unit, unit_centre(unit), unit_centre(tgt), gap):
		return "difficult cap (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
	var probe := charge_path_probe(unit, tgt, band)
	if not bool(probe.get("reachable", true)):
		return "corridor cannot reach contact within %.1f\"" % float(probe["effective_band_in"])
	return ""


## Head wave 1: the same RULE gates for the planner's IMAGINATION. The adoption
## re-gate (NML-1026) stopped illegal charges from executing, but the planner kept
## proposing them (~1.3/game across the cycle-7 book, 1268x difficult cap) and burned
## search budget on fantasies. Coordinates come from the SIM state (valid for imagined
## positions too — the corridor probe takes arbitrary points); unit-static facts
## (aircraft, Shrouding, Strider/Flying, base radius) read the live units.
## NML-1038: the p.11 difficult cap applied to a MOVE-TO-POINT reach test — the
## urgency/round-planner twin of _charge_capped_by_difficult (match 22.08.: the
## final-round urgency rushed at a 13" marker the cap held to 6" and stranded
## 10.4" short — a volley traded for nothing).
func reach_capped_by_difficult(unit: GameUnit, to: Vector3, dist_in: float) -> bool:
	if dist_in <= DIFFICULT_MOVE_CAP_IN or dist_in == INF:
		return false
	if unit.has_special_rule("Strider") or unit.has_special_rule("Flying"):
		return false
	var probe_r := _move_base_radius_m(_moving_models(unit))
	return _corridor_forced_through(unit_centre(unit), to, TerrainRules.PathCheck.DIFFICULT, probe_r)


## Per-seat gate for net-guided playouts: NML_PLAYOUT_NET_P<slot> wins over the
## global NML_PLAYOUT_NET — the same per-seat pattern as the amplifier knobs.
func _playout_net_gate() -> bool:
	var e := OS.get_environment("NML_PLAYOUT_NET_P%d" % int(ai_slot))
	if e == "":
		e = OS.get_environment("NML_PLAYOUT_NET")
	return e == "1"


func charge_candidate_illegal(unit: GameUnit, tgt: GameUnit, gap_in: float,
		from: Vector3, to: Vector3) -> bool:
	if is_aircraft(tgt):
		return true
	# Review find (workflow 22.08.): the menu's truth is the SIM world — sim_move_bands
	# (Musician-aware, "THE band truth for the LAB"), not the raw MRC band; a raw band
	# silently dropped legal Musician/Teleport charges from the AI's imagination. The
	# adoption re-gate stays the DICE truth for once-per-game boosts the sim cannot land.
	# #845 option (b): the target's attackers-side Rapid Charge grant extends the imagined
	# charge's reach by the granting rule's own rush_mod.
	var band := float(sim_move_bands(unit).get("charge", 12)) + rapid_charge_reach_bonus_in(unit, tgt)
	if gap_in > melee_shroud_charge_in(band, tgt, _round_now()):
		return true
	return _charge_capped_by_difficult(unit, from, to, gap_in)


## NML-1027 (body campaign F3): when must the shorter-reach rescue ladder fire?
## Old rule: only on near-total collapse (<25%) or torn coherency — the 25-100%
## dead zone let a 6" rush deliver 2" unchallenged (the corpus's 1.6-3.0" band).
## New: a COMMITTED distant-goal move that lost >20% to the gate also retries.
static func rescue_should_fire(achieved_m: float, planned_m: float,
		post_coherent: bool, start_coherent: bool,
		goal_gap_in: float, reach_in: float) -> bool:
	if planned_m <= 0.01:
		return false
	if achieved_m < planned_m * STALL_REPLAN_FRACTION:
		return true
	if not post_coherent and start_coherent:
		return true
	return achieved_m < planned_m * 0.8 and goal_gap_in > reach_in


func melee_futile_against(unit: GameUnit, target_unit: GameUnit) -> bool:
	if target_unit == null:
		return true
	var our_melee: Array = AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.melee_profiles(_unit_weapons(unit))), unit)
	if our_melee.is_empty():
		return false
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target_unit, majority_in_cover(target_unit), counter_models_of(target_unit))
	return AiEv.melee_ev(our_melee, us, them, true, nearest_melee_gap_in(unit, target_unit)) < FUTILE_CHARGE_EV


## The nearest living enemy this unit's melee CAN plausibly hurt (same exclusions as
## nearest_human_unit: reserves, joined heroes, aircraft for melee-only units). Null when every
## enemy is beyond the floor — the caller then keeps its original target (contest beats idle).
func nearest_hurtable_enemy(unit: GameUnit) -> GameUnit:
	if army_manager == null:
		return null
	var from := unit_centre(unit)
	var best: GameUnit = null
	var best_d := INF
	for h in army_manager.get_game_units_for_player(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu == null or hu.is_destroyed() or unit_in_reserve(hu):
			continue
		if hu.has_method("is_attached") and hu.is_attached():
			continue
		if is_aircraft(hu):
			continue   # unchargeable (GF v3.5.1)
		if melee_futile_against(unit, hu):
			continue
		var d := MoveIntent.distance_inches(from, unit_centre(hu))
		if d < best_d:
			best_d = d
			best = hu
	return best


func _act(unit: GameUnit) -> Dictionary:
	# A charge with no travel still owns a fresh activation budget: its snap may
	# not spend movement left by the previous unit or previous round.
	last_move_budget_in = 0.0
	last_move_paths.clear()
	var report := ActIntent.blank_report(unit)   # {text, travels} rule_notes — every applied special rule surfaces in the battle log
	if alive_positions(unit).is_empty():
		return report
	# Aircraft (GF v3.5.1, system-scoped): mandatory straight Advance on an EV-picked strafing lane —
	# a completely separate action shape (no decision tree, no objectives, no charge).
	if is_aircraft(unit):
		return _act_aircraft(unit, report)
	# REGROUP (GF v3.5.1 p.7, mandatory): "If a model is not in coherency with its unit at the beginning of
	# its activation, then you must take an action so that the model gets back into coherency." A unit torn
	# by CASUALTIES starts its activation split (the only coherency class movement can't prevent) — its
	# action this activation is to GATHER, overriding fight/objective. Shooting after is still allowed.
	if not _is_regiment(unit) and _moving_models(unit).size() > 1 and not unit_coherent_now(unit):
		return _act_regroup(unit, report)
	var target_unit := nearest_human_unit(unit)
	if target_unit == null:
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:   # G4R5 R8b: no activation passes without a line
			_rule_note(report, "%s: no enemy unit to act against — it holds" % unit.get_name(), false)
		return report
	# Capture the passed-a-nearer-enemy flag BEFORE _commander_apply may re-query targets and
	# clobber the transient member (community #164 narration).
	var base_target := target_unit
	var acts_soon := last_target_passed_activated
	# COMMANDER (Stage 3, Part B): a graded standing order. For a close-and-fight role it PERSISTS the target
	# across rounds so the unit keeps closing on ONE enemy instead of re-chasing the momentary nearest (the
	# idle monster). Returns the default target unchanged for the null-AI / non-driven roles (byte-identical).
	target_unit = _commander_apply(unit, target_unit)
	# #319 — commitment hysteresis AFTER the commander (driven roles carry their own persistence and
	# come out unchanged: prev == chosen), BEFORE the futility retarget (a futile commitment must
	# still be dropped). The FINAL pick is committed below, after every filter has spoken.
	target_unit = _sticky_move_target(unit, target_unit, report)
	# #321 — a PURE MELEE unit pointed at a target it cannot plausibly hurt (Q6 hands vs a Tough-15
	# Def-2 tank: ~0.08 expected wounds a charge) walks rounds toward a fight it can never win. When a
	# hurtable enemy exists, close on the nearest of THOSE instead. Ranged/hybrid units keep the target
	# (they shoot it or tie it up by choice); with no alternative the melee unit keeps it too (contest
	# is better than idle).
	if AiShooting.profiles_in_range(_unit_weapons(unit), 0.0).is_empty() \
			and melee_futile_against(unit, target_unit):
		var alt := nearest_hurtable_enemy(unit)
		if alt != null and alt != target_unit:
			_rule_note(report, "%s: retargets %s — %s is beyond its melee (under %.1f expected wounds a charge)" % [
				unit.get_name(), alt.get_name(), target_unit.get_name(), FUTILE_CHARGE_EV], true)
			record_decision({"kind": "target", "unit": unit.get_name(),
				"rule": "#321 futile-melee retarget: a pure melee unit never closes on a target under the futility floor while a hurtable enemy exists",
				"candidates": [], "chosen": alt.get_name(), "why": "futile melee target",
				"data": {"dropped": target_unit.get_name(), "floor_ev": FUTILE_CHARGE_EV}})
			target_unit = alt
	_move_commitments[unit.unit_id] = target_unit.unit_id   # #319: commit the final pick
	report["target"] = target_unit
	# A commander-persisted target is a different reason — it must not inherit the stale tag.
	report["target_acts_soon"] = acts_soon and target_unit == base_target
	var weapons := _unit_weapons(unit)
	var bands: Dictionary = move_bands_for_unit(unit, movement_range)
	var advance := float(bands.get("advance", 6))
	var rush := float(bands.get("rush", 12))
	# Musician (wave 5, system-scoped via RulesRegistry — the full games grant the bearer's unit +1" on
	# move actions; GFF/AoFS scope it to the bearer + up to 3 picked units, of which the automation
	# applies the bearer facet): +1" on every move band (Advance AND Rush/Charge are move actions).
	var musician_in := musician_move_bonus_in(unit)
	if musician_in > 0.0:
		advance += musician_in
		rush += musician_in
	# Read the permanent charge band before applying activation bonuses.
	var charge_reach := float(bands.get("charge", bands.get("rush", 12))) + musician_in
	# Bounding (grill round 2 cut C — "when this unit is activated, you may place all models … anywhere
	# fully within D3+1\" of their position"): valued as a move-band bonus on the WHOLE plan, so the EV
	# solver, the decision tree and the executor all see the longer reach (documented simplification:
	# the placement's terrain-ignoring facet is not modelled). The D3 rolls on the controller's seeded
	# RNG — the placement precedes any tray-visible action — and lands in the decision record.
	var bounding_rule := ""
	var bounding_plus := 1
	var bounding_dice := 1
	if RulesRegistry.unit_rule_active(unit, "Bounding"):
		bounding_rule = "Bounding"
		bounding_plus = int(RulesRegistry.unit_param(unit, "Bounding", "place_d3_plus", 1))
		bounding_dice = bounding_dice_count(RulesRegistry.lookup(RulesRegistry.system_of_unit(unit),
			RulesRegistry.faction_of_unit(unit), "Bounding").get("params", {}))
	else:
		# Coverage wave: DATA aliases (Wolfborn, Rapid Blink — "place all models within D3\"", the
		# +0 form) via the generic primitive layer. NML-937: a unit that carries BOTH the base rule
		# and its boosted upgrade (Rapid Blink + Rapid Blink Boost, Wave-Step + Wave-Step Boost) must
		# use the UPGRADE — the first alias in rule order used to win, which could pick the weaker
		# leg — so the family is scanned for the longest placement (dice ×2 average, plus the flat).
		var best_reach := -1.0
		for e in RulesRegistry.unit_rules_of_primitive(unit, "Bounding"):
			var ed := e as Dictionary
			if str(ed["name"]) == "Bounding":
				continue
			var sp: Dictionary = ed.get("params", {})
			var d := bounding_dice_count(sp)
			var p := int(sp.get("place_d3_plus", 0))
			var reach := float(d) * 2.0 + float(p)
			if reach > best_reach:
				best_reach = reach
				bounding_rule = str(ed["name"])
				bounding_plus = p
				bounding_dice = d
	if not bounding_rule.is_empty():
		var bounding_in := float(bounding_plus)
		var bounding_faces: Array = []
		for _d in bounding_dice:
			var bounding_face := _draw_traced(1, 3, "bounding_d3")
			bounding_faces.append(bounding_face)
			bounding_in += float(bounding_face)
		advance += bounding_in
		rush += bounding_in
		charge_reach += bounding_in
		var die_text := "%s%s" % ["%dD3" % bounding_dice if bounding_dice > 1 else "D3",
			("+%d" % bounding_plus if bounding_plus > 0 else "")]
		# Rules 3.6 (EPOCH_73_V36, UX-17/UX-18): every Bounding-primitive carrier MOVES the rolled
		# inches instead of being placed. The band bonus above already is that move, so only the
		# record's words change.
		var moves_d3 := AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36
		record_decision({"kind": "move", "unit": unit.get_name(),
			"rule": ("%s: on activation the unit moves up to %s\" — a bonus on every move band" if moves_d3
				else "%s: on activation the unit may be placed within %s\" — valued as a bonus on every move band") % [
				bounding_rule, die_text],
			"candidates": [], "chosen": "+%.0f\" bands" % bounding_in, "why": "bounding placement",
			"data": {"bonus_in": bounding_in, "rule": bounding_rule, "dice": bounding_dice, "plus": bounding_plus}})
		_rule_note(report, "%s: rolled %.0f\" of %s\" — every move band +%.0f\" this activation" % [
			bounding_rule, bounding_in, die_text, bounding_in], true)   # seeded-RNG roll, no tray — travels
		# NML-1152 B14 step 1: the ONE d3 the fast core needs to replay this activation
		# byte-identical — everything above (report/record_decision) is developer-mode
		# introspection the twin never reads.
		AiActRecorder.traced(_move_act_seq, "bounding_d3", bounding_faces, bounding_plus, bounding_in)
	# Coverage wave: Speed Feat family — once per GAME, +2\"/+2\" on one move (registry aliases of
	# Quick carrying uses_per_game). NACHTMAHR spends it in the last two rounds' first move (the
	# endgame push, where an extra 2\" buys arrivals), logged + recorded; the flag pins the once.
	# E2 (EPOCH_76_MOVE_FIXES): the bonus still rides the planning bands, but the spend waits for the
	# settled action (_settle_speed_feat) — a later re-gate may still turn this activation into a Hold.
	var feats_pending: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Quick"):
		var edq := e as Dictionary
		var spq: Dictionary = edq.get("params", {})
		if int(spq.get("uses_per_game", 0)) <= 0:
			continue
		var flag := "speed_feat_used_%s" % str(edq["name"]).to_snake_case()
		if bool(unit.unit_properties.get(flag, false)):
			continue
		if _rounds_left() > 2:
			continue
		var adv_b := float(spq.get("advance_mod", 2))
		var rush_b := float(spq.get("rush_mod", 2))
		advance += adv_b
		rush += rush_b
		charge_reach += rush_b
		var taken := {"name": str(edq["name"]), "advance": adv_b, "rush": rush_b}
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_76_MOVE_FIXES:
			feats_pending.append(taken)
		else:
			_spend_speed_feat(unit, report, taken)
	# Teleport (cut C — "once per activation, before attacking, place this model within 3\" of its
	# position on Advance/Charge actions, or within 6\" on Rush actions"): this is a
	# separate before-attack reposition, never extra movement in the action band.
	var tele_rule := "Teleport" if RulesRegistry.unit_rule_active(unit, "Teleport") else ""
	if tele_rule.is_empty():
		# Coverage wave (resolver audit): Teleport DATA aliases (Ethereal net-zero valuation, …).
		for te in RulesRegistry.unit_rules_of_primitive(unit, "Teleport"):
			if str((te as Dictionary)["name"]) != "Teleport":
				tele_rule = str((te as Dictionary)["name"])
				break
	if not tele_rule.is_empty():
		var t_adv := float(RulesRegistry.unit_param(unit, tele_rule, "advance_bonus_in", 3.0))
		var t_rush := float(RulesRegistry.unit_param(unit, tele_rule, "rush_bonus_in", 6.0))
		if t_adv != 0.0 or t_rush != 0.0:
			_rule_note(report, "%s: repositions up to %.0f\" after Advance/Charge or %.0f\" after Rush" % [tele_rule, t_adv, t_rush], true)
	var centre := unit_centre(unit)
	var tcentre := unit_centre(target_unit)
	var enemy_dist := MoveIntent.distance_inches(centre, tcentre)
	var shoot_range := _gate_reach_in(unit)   # +Royal Legion (wave 4); the living chain's longest gun from 73
	# Targeting an Aircraft costs -12" of range (GF v3.5.1, system-scoped) and Ranged Shrouding another
	# -6" floored at 6" — every range gate below measures against THIS target, so both fold into the
	# working range once, here.
	var target_is_aircraft := is_aircraft(target_unit)
	if shoot_range > 0:
		shoot_range = int(effective_shoot_reach_in(float(shoot_range), target_unit))
	# The archetype's "better than" (Solo & Co-Op v3.5.0 p.1) is filled with the EV metric in the REAL
	# game (AiEv.classify — Furious/Thrust/Impact weigh the melee side); the sim keeps the frozen
	# AiArchetype.classify heuristic, so its fairness oracle is untouched.
	var archetype := AiEv.classify(weapons, AiEv.ctx_for(unit, false, 0))
	# Nearest objective NOT controlled by this AI side — the official trees pivot on it. Control follows the
	# official "Controlling Objectives" rule (Solo & Co-Op v3.5.0 p.2), and among the un-held ones the tree
	# prefers a HOLDABLE marker over a contested one so units peel off to open flanks (field-test finding 1).
	var obj_pos := _nearest_uncontrolled_objective(centre, unit)
	var has_obj: bool = obj_pos != NO_OBJECTIVE
	# ARENA mission_focus knob: a lower grade may deliberately IGNORE an uncontrolled objective and just fight
	# the enemy (always a legal play). Deterministic + reproducible; at full focus (Kriegsherr/Albtraum, or the
	# default null AI) this never fires, so the official tree is untouched. Every application is explainable.
	var diff := active_difficulty()
	if diff != null and has_obj and diff.skips_objective(_knob_seed_parts(unit)):
		has_obj = false
		record_decision({"kind": "difficulty", "unit": unit.get_name(),
			"rule": "ARENA mission_focus (%s): weaker grades fight instead of holding — legal, never forced" % diff.grade_name,
			"candidates": [], "chosen": "ignore objective, engage enemy", "why": "mission_focus knob",
			"data": {"grade": diff.grade_name, "mission_focus": diff.mission_focus}})
	var obj_dist: float = MoveIntent.distance_inches(centre, obj_pos) if has_obj else INF
	# Objective REACHABILITY sanity (Windows playtest bug 5): a marker that cannot be reached within the
	# REMAINING rounds is no mission — the tree walked units at a 33" marker in the FINAL round while enemies
	# stood in charge range, wasting whole activations on 0" grinds. Rounds-aware and conservative
	# (remaining rounds × full rush band + control radius); early-game long marches stay legitimate.
	if has_obj and game_rounds > 0 and round_provider.is_valid():
		var rounds_left: int = maxi(1, game_rounds - int(round_provider.call()) + 1)
		var reach_in: float = float(rounds_left) * rush + OBJECTIVE_CONTROL_IN
		if obj_dist > reach_in:
			has_obj = false
			obj_dist = INF
			record_decision({"kind": "mission", "unit": unit.get_name(),
				"rule": "Objective reachability: a marker beyond remaining-rounds reach is no mission — fight/hold instead",
				"candidates": [], "chosen": "ignore unreachable objective",
				"why": "marker out of reach (%d round(s) left)" % rounds_left,
				"data": {"rounds_left": rounds_left, "reach_in": reach_in}})
	# The charge gate measures the REAL base-to-base gap, not the coarse centre-to-centre distance (finding
	# 3): a wide/offset unit whose centres are >12" apart can still have bases inside the 12" charge band —
	# and must never DECLARE a charge whose true gap exceeds the band (GF/AoF v3.5.1 p.8).
	var charge_gap := nearest_melee_gap_in(unit, target_unit)
	# Versatile Reach (wahl-effect wave — official text: "When this unit is activated, pick one effect:
	# until the end of the activation all models with this rule in it either get +4\" range when
	# shooting, or move +2\" when charging."): the AI picks the CHARGE mode exactly when the +2" turns
	# its target's charge from out-of-reach into reachable (the one case where the choice flips the
	# decision — documented heuristic); otherwise the +4" range mode (re-derived through the working-
	# reach seam so Aircraft/Shrouding penalties apply to the boosted base).
	if RulesRegistry.unit_rule_active(unit, "Versatile Reach"):
		var vr_charge_in := float(RulesRegistry.unit_param(unit, "Versatile Reach", "charge_bonus_in", 2.0))
		var vr_range_in := float(RulesRegistry.unit_param(unit, "Versatile Reach", "range_bonus_in", 4.0))
		var vr_unlocks: bool = charge_gap > charge_reach and charge_gap <= charge_reach + vr_charge_in \
				and not AiShooting.melee_profiles(weapons).is_empty()
		# Maintainer live-test finding (2026-07-19): the unlock must not blindly flip the plan into a
		# charge — pistols at (range +4") after an Advance can be the BETTER use of the pick. Compare
		# both modes' EV and choose like the Versatile Attack chooser does: unlocked-charge score vs
		# shooting at the post-Advance distance with every ranged profile's range boosted by +4".
		var vr_charge_better := false
		if vr_unlocks:
			var us := AiEv.ctx_for(unit, false, 0)
			var them := AiEv.ctx_for(target_unit, majority_in_cover(target_unit), counter_models_of(target_unit), _held_now(target_unit))
			var our_melee: Array = AiEv.stamp_sergeant(filter_limited(unit, AiShooting.melee_profiles(weapons)), unit)
			var their_melee: Array = AiEv.stamp_sergeant(filter_limited(target_unit, AiShooting.melee_profiles(_unit_weapons(target_unit))), target_unit)
			var charge_ev := AiEv.charge_score(our_melee, us, their_melee, them, nearest_melee_gap_in(unit, target_unit))
			var boosted: Array = []
			for pr in AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(weapons, 0.0)), unit):
				var bp := (pr as Dictionary).duplicate()
				bp["range"] = int(bp.get("range", 0)) + int(vr_range_in)
				boosted.append(bp)
			var shoot_ev := AiEv.shoot_ev(boosted, us, them, maxf(enemy_dist - advance, 0.0))
			vr_charge_better = charge_ev > shoot_ev
			_rule_note(report, "Versatile Reach: %s (charge EV %.2f vs shoot EV %.2f)" % [
				("+2\" charge picked" if vr_charge_better else "+4\" range picked"), charge_ev, shoot_ev], false)   # solver decision record (exclusion 2) — stays
			record_decision({"kind": "move", "unit": unit.get_name(),
				"rule": "Versatile Reach: pick one — EV judge between the +2\"-unlocked charge and +4\"-range shooting after an Advance",
				"candidates": [{"mode": "charge", "ev": snappedf(charge_ev, 0.01)}, {"mode": "range", "ev": snappedf(shoot_ev, 0.01)}],
				"chosen": ("+%.0f\" charge" % vr_charge_in) if vr_charge_better else ("+%.0f\" range" % vr_range_in),
				"why": "versatile reach: EV judge",
				"data": {"charge_gap_in": charge_gap, "charge_ev": snappedf(charge_ev, 0.01), "shoot_ev": snappedf(shoot_ev, 0.01)}})
		if vr_unlocks and vr_charge_better:
			charge_reach += vr_charge_in
		elif shoot_range > 0:
			shoot_range = int(effective_shoot_reach_in(
				float(_gate_reach_in(unit)) + vr_range_in, target_unit))
			if not vr_unlocks:
				record_decision({"kind": "target", "unit": unit.get_name(),
					"rule": "Versatile Reach: pick one — +4\" range when shooting chosen (no charge is unlocked by the +2\")",
					"candidates": [], "chosen": "+%.0f\" range" % vr_range_in, "why": "versatile reach: range mode",
					"data": {"shoot_range_in": shoot_range}})
	# Melee Shrouding on the TARGET shortens the working charge band (-3" to a min. of 6") — every
	# charge gate below measures against this target, so the denial folds into the band once, here.
	# #845 option (b): a target carrying the attackers-side Rapid Charge grant (Mark record) first
	# extends THIS charge's reach by the granting rule's own registry rush_mod — target-aware, so
	# the shared bands and the human's UI rings never move.
	var rcm_bonus := rapid_charge_reach_bonus_in(unit, target_unit)
	if rcm_bonus > 0.0:
		charge_reach += rcm_bonus
		_rule_note(report, "Rapid Charge: %s gains %+.0f\" charge reach against the marked %s" % [
			unit.get_name(), rcm_bonus, target_unit.get_name()], true)   # dice-less reach grant — travels
	var charge_band := melee_shroud_charge_in(charge_reach, target_unit, _round_now())
	if charge_band < charge_reach and charge_gap <= charge_reach and charge_gap > charge_band:
		_rule_note(report, "Melee Shrouding: %s denies the charge — band %.0f\" instead of %.0f\" (gap %.1f\")" % [
			target_unit.get_name(), charge_band, charge_reach, charge_gap], true)   # dice-less refusal — travels
	# Bug 22 (PDF p.11): a charge needing more than the 6" difficult cap whose every corridor to the
	# target crosses difficult terrain would be CAPPED SHORT — it is no legal intent, so the tree never
	# sees it as available (the wasted "charge falls short" activations from the live tests).
	var charge_capped := _charge_capped_by_difficult(unit, centre, tcentre, charge_gap)
	if charge_capped and charge_gap <= charge_band:
		record_decision({"kind": "mission", "unit": unit.get_name(),
			"rule": "Difficult cap (%s): every charge corridor crosses difficult terrain and the gap exceeds 6\" — the charge cannot reach, the tree fights on without it" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "charge unavailable (difficult cap)", "why": "difficult-capped charge",
			"data": {"gap_in": charge_gap, "cap_in": DIFFICULT_MOVE_CAP_IN}})
	# #183: deterministic charges get one real-corridor proof before the tree may
	# see them. Cheap rule gates stay first; the pure probe neither moves models nor
	# consumes planner/RNG/log state.
	var charge_probe: Dictionary = {}
	var charge_corridor_blocked := false
	if charge_gap <= charge_band and not target_is_aircraft and not charge_capped:
		charge_probe = charge_path_probe(unit, target_unit, charge_band)
		charge_corridor_blocked = not bool(charge_probe.get("reachable", true))
	# Quick Shot (army-book, grill round 2 cut A: "may shoot after using Rush actions"): the unit's
	# move-and-shoot band is its RUSH distance, so the tree, the solver and the post-move gates all
	# measure the same working reach. GH #325 — a spell-granted Quick Shot (the target's
	# attackers-side token, e.g. Combat Ecstasy) reaches the same seam via the shared query.
	var quick_shot: bool = (unit.has_special_rule("Quick Shot") and RulesRegistry.unit_rule_active(unit, "Quick Shot")) \
		or AiSpell.granted_rules_of(unit, target_unit).has("Quick Shot")
	# #321 rules-must-log: an in-range charge the futility floor refuses gets its own line — a unit
	# standing next to an enemy and NOT charging must name why, or it reads as a stuck AI.
	var charge_futile := melee_futile_against(unit, target_unit)
	if charge_futile and charge_gap <= charge_band and not target_is_aircraft and not charge_capped:
		_rule_note(report, "%s: no charge on %s — its melee cannot plausibly hurt it (under %.1f expected wounds)" % [
			unit.get_name(), target_unit.get_name(), FUTILE_CHARGE_EV], true)
	# #316: the router already skirts Dangerous when a detour exists — this gate covers the
	# FORCED crossing, where the only corridors all pay the minefield toll. If the expected
	# toll >= the charge's expected value, the charge is off the menu, and the log says why.
	var charge_toll_blocked := false
	if charge_gap <= charge_band and not target_is_aircraft and not charge_capped and not charge_futile:
		var toll: Dictionary = charge_dangerous_toll(unit, target_unit, centre, tcentre)
		charge_toll_blocked = bool(toll["refused"])
		if charge_toll_blocked:
			_rule_note(report, "%s: no charge on %s — every corridor crosses DANGEROUS ground and the expected toll (%.1f wounds) eats the charge's value (EV %.1f)" % [
				unit.get_name(), target_unit.get_name(), float(toll["toll"]), float(toll["cev"])], true)
			record_decision({"kind": "mission", "unit": unit.get_name(),
				"rule": "#316 dangerous toll: forced minefield crossing prices in (%s: one die per wound, 1s wound) — toll >= charge EV refuses the charge" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
				"candidates": [], "chosen": "charge unavailable (dangerous toll)",
				"why": "dangerous-toll charge refusal",
				"data": {"toll_ev": snappedf(float(toll["toll"]), 0.01), "charge_ev": snappedf(float(toll["cev"]), 0.01)}})
	var ctx := {
		"arch": archetype, "objective": has_obj, "in_way": has_obj and _enemy_in_way(centre, obj_pos),
		"obj_in_advance": obj_dist <= advance + OBJECTIVE_CONTROL_IN,
		"obj_in_rush": obj_dist <= rush + OBJECTIVE_CONTROL_IN,
		# An Aircraft can't be charged (GF v3.5.1) — the tree must never see it "in charge range".
		# Bug 22: nor a target only reachable through difficult terrain past the 6" cap.
		# #321: nor a target the unit's melee cannot plausibly hurt — the charge would be a wasted
		# activation walking into counter-strikes (the futility floor, rule-noted above).
		"enemy_in_charge": charge_gap <= charge_band and not target_is_aircraft and not charge_capped \
			and not charge_corridor_blocked \
			and not charge_futile and not charge_toll_blocked,
		"shoot_after_advance": shoot_range > 0 and (enemy_dist - (rush if quick_shot else advance)) <= float(shoot_range),
	}
	# Attribute a fallback to #183 only if removing this gate changes the tree's
	# choice from CHARGE. Preserve every other legality and preference gate.
	var corridor_replaced_charge := false
	if charge_corridor_blocked:
		var unblocked_ctx := ctx.duplicate()
		unblocked_ctx["enemy_in_charge"] = charge_gap <= charge_band and not target_is_aircraft \
			and not charge_capped and not charge_futile and not charge_toll_blocked
		corridor_replaced_charge = int(AiDecision.decide_solo(unblocked_ctx)["action"]) == AiDecision.Action.CHARGE
	var dec := AiDecision.decide_solo(ctx)
	var action: int = int(dec["action"])
	var do_shoot: bool = bool(dec["shoot"])
	var action_why := "decision tree"
	var cumb_named := false   # the Cumbersome rule speaks once per activation (the settled gate below)
	# NML-007 EV floor: is the advance's follow-up volley actually worth its 6" of board? (Computed
	# up front so the overlay chain below stays a clean if/elif; pure reads, no behaviour on its own.)
	var advance_shot_worth: bool = bool(ctx["shoot_after_advance"]) and target_unit != null \
		and _shoot_ev_now(unit, target_unit, enemy_dist) >= SHOOT_EV_FLOOR
	# FINAL-ROUND OBJECTIVE URGENCY (AI plausibility wave 1): in the match's LAST round, a full-focus
	# grade (kriegsherr/albtraum — and the default AI) that can still REACH seize range of an
	# uncontrolled marker goes for it instead of a marginal fight: after this activation there is no
	# later turn where the fight pays off, only the markers score. Never fires when the unit is already
	# in seize range, when the charge target itself contests that marker (fighting there IS holding it),
	# or mid-match. Overlays below (Relentless/Immobile hold) keep their precedence.
	var diff2 := active_difficulty()
	# NML-1038: urgency must promise only what the legs can deliver — a corridor forced
	# through difficult ground caps this activation's reach at 6" (p.11).
	var seize_reach := rush
	if has_obj and reach_capped_by_difficult(unit, obj_pos, obj_dist):
		seize_reach = DIFFICULT_MOVE_CAP_IN
	if _is_final_round() and has_obj and (diff2 == null or diff2.mission_focus >= 1.0) \
			and int(dec["toward"]) == AiDecision.Toward.ENEMY \
			and obj_dist <= seize_reach + OBJECTIVE_CONTROL_IN \
			and _nearest_model_gap_to_in(unit, obj_pos) > OBJECTIVE_CONTROL_IN \
			and not (bool(ctx["enemy_in_charge"]) \
				and MoveIntent.distance_inches(tcentre, obj_pos) <= OBJECTIVE_CONTROL_IN + CONTACT_IN):
		action = AiDecision.Action.RUSH
		do_shoot = false
		if obj_dist <= minf(advance, seize_reach) + OBJECTIVE_CONTROL_IN and bool(ctx["shoot_after_advance"]):
			action = AiDecision.Action.ADVANCE   # the marker is close enough to seize AND still shoot
			do_shoot = true
		dec["toward"] = AiDecision.Toward.OBJECTIVE
		action_why = "final-round urgency: seize range beats a marginal fight"
		record_decision({"kind": "urgency", "unit": unit.get_name(),
			"rule": "Final round: only held markers score — a reachable uncontrolled marker outranks a fight that cannot pay off later",
			"candidates": [], "chosen": AiDecision.action_name(action) + " toward objective",
			"why": "final-round urgency",
			"data": {"round": _current_round(), "obj_dist_in": obj_dist, "rush_in": rush,
				"reach_in": seize_reach}})
	# ENDGAME CONVERGENCE (albtraum v2): the urgency above can only grab markers ALREADY in this
	# activation's reach — mirror-ladder draws showed 3 of 5 markers ending neutral because nobody
	# ever STARTED the trip. From the second-to-last round, a unit whose fight this activation is
	# marginal (no charge available, shoot EV under the marker's worth) begins the walk to a marker
	# still reachable in the remaining rounds; the runner ledger below fans parallel trips out.
	elif diff2 != null and diff2.converges_endgame() and has_obj \
			and not _is_final_round() and _rounds_left() <= 2 \
			and int(dec["toward"]) == AiDecision.Toward.ENEMY \
			and not bool(ctx["enemy_in_charge"]) \
			and _nearest_model_gap_to_in(unit, obj_pos) > OBJECTIVE_CONTROL_IN \
			and _shoot_ev_now(unit, target_unit, enemy_dist) < OBJ_SEIZE_WORTH:
		action = AiDecision.Action.RUSH
		do_shoot = false
		if obj_dist <= advance + OBJECTIVE_CONTROL_IN and bool(ctx["shoot_after_advance"]):
			action = AiDecision.Action.ADVANCE   # marker close enough to seize AND still shoot
			do_shoot = true
		dec["toward"] = AiDecision.Toward.OBJECTIVE
		action_why = "endgame convergence: start the marker trip now"
		record_decision({"kind": "urgency", "unit": unit.get_name(),
			"rule": "Endgame convergence (NACHTMAHR): from the second-to-last round a marginal fighter walks to a reachable unheld marker — only held markers score",
			"candidates": [], "chosen": AiDecision.action_name(action) + " toward objective",
			"why": "endgame convergence",
			"data": {"round": _current_round(), "rounds_left": _rounds_left(), "obj_dist_in": obj_dist}})
	# EV-FLOOR TEMPO OVERLAY (NML-007; stat100 measurement: 333 of 1248 advances sat far from the
	# marker with no charge threat while the follow-up volley was impossible or EV < the floor — an
	# Advance only beats a Rush through its shot, so each of those gave away 6" of board; slow armies
	# feel it double). When the shot is worthless, the marker is beyond advance-seize reach and the
	# extra 6" cannot walk into a charge band, the unit RUSHES instead — the p.1 "better than"
	# judgment the tree already delegates to EV. Same grade gate as the final-round urgency; the
	# hold-and-shoot / Immobile overlays below keep their precedence.
	elif (diff2 == null or diff2.mission_focus >= 1.0) and action == AiDecision.Action.ADVANCE \
			and has_obj and obj_dist > advance + OBJECTIVE_CONTROL_IN \
			and not bool(ctx["enemy_in_charge"]) \
			and enemy_dist > rush + CHARGE_THREAT_IN \
			and not advance_shot_worth:
		action = AiDecision.Action.RUSH
		do_shoot = false
		action_why = "EV floor: the advance's shot is worthless — rush the extra 6\""
		record_decision({"kind": "urgency", "unit": unit.get_name(),
			"rule": "EV floor (p.1 'better than'): an Advance only beats a Rush through its shot — with no worthwhile shot (EV < %.2f), no charge threat and the marker beyond advance reach, the unit rushes" % SHOOT_EV_FLOOR,
			"candidates": [], "chosen": "rushes (EV floor)", "why": "ev-floor tempo",
			"data": {"obj_dist_in": obj_dist, "enemy_dist_in": enemy_dist,
				"shoot_after_advance": bool(ctx["shoot_after_advance"])}})
	# NML-210 PLAN ENFORCEMENT: the official tree parks a shooter with a target in range (HOLD) —
	# but a PROMISED runner off its marker must march, or the plan's feasible arrival dissolves
	# back into the baseline's 82%-short pathology. The planner already priced the volley trade.
	# Rule-driven holds (Relentless / Immobile) still override below; on the marker it holds fine.
	elif diff2 != null and action == AiDecision.Action.HOLD and has_obj \
			and str((_plan_for_round().get(unit.unit_id, {}) as Dictionary).get("kind", "")) == "seize" \
			and obj_dist > OBJECTIVE_CONTROL_IN:
		# (No enemy_in_charge guard: a HOLD here is never a foregone charge — a charging unit's
		# action is CHARGE, not HOLD. The planner priced the threat when it promised the arrival.)
		action = AiDecision.Action.RUSH
		do_shoot = false
		if obj_dist <= advance + OBJECTIVE_CONTROL_IN and bool(ctx["shoot_after_advance"]):
			action = AiDecision.Action.ADVANCE
			do_shoot = true
		dec["toward"] = AiDecision.Toward.OBJECTIVE
		action_why = "round plan: the promised arrival beats the hold"
		record_decision({"kind": "plan", "unit": unit.get_name(),
			"rule": "Round planner (NML-210): a seize-task unit off its marker marches — the promised arrival outbids the tree's hold",
			"candidates": [], "chosen": AiDecision.action_name(action) + " toward objective",
			"why": "plan enforcement", "data": {"obj_dist_in": obj_dist}})
	# Relentless / Indirect overlay (Solo & Co-Op AI overlays; Indirect is wave 5): a Relentless or
	# Indirect ranged weapon with an enemy in range → Hold and shoot. The record names the trigger.
	var hold_rule := hold_and_shoot_rule(weapons, shoot_range > 0 and enemy_dist <= float(shoot_range), unit)
	if not hold_rule.is_empty():
		action = AiDecision.Action.HOLD
		do_shoot = true
		action_why = "%s hold-and-shoot overlay" % hold_rule
	# Immobile / Artillery (GF/AoF v3.5.1 p.13): "may only use Hold actions" — the tree's move is overridden
	# to HOLD unconditionally; the unit still shoots when a target is in range (Artillery solo overlay p.57:
	# "If they are in range of enemies, they always use Hold and shoot"; can_shoot re-gates on range + LOS).
	if forces_hold(unit.get_special_rules()) and hold_only_param(unit):
		action = AiDecision.Action.HOLD
		do_shoot = shoot_range > 0
		action_why = "%s hold-only" % hold_only_rule(unit.get_special_rules())
	# Rules 3.6 (SHO-16) Cumbersome: Rush, Charge and every other move but a plain Advance are closed;
	# a chosen Advance keeps its move and loses the shot. Holding stays open (it may shoot from here).
	if cumbersome_active(unit) and action != AiDecision.Action.HOLD:
		if action == AiDecision.Action.ADVANCE:
			do_shoot = false
			action_why = "Cumbersome: %s advances but fires nothing" % unit.get_name()
		else:
			action = AiDecision.Action.HOLD
			do_shoot = shoot_range > 0
			action_why = "Cumbersome: %s's move is cut to Hold" % unit.get_name()
		_rule_note(report, "Cumbersome: %s may only Hold or take a plain Advance without a volley (rules 3.6)" % unit.get_name(), true)
		cumb_named = true
	# COMMANDER RANGED DISCIPLINE (AI plausibility Stage 4, Part B): a ranged-line unit with a clean shot is
	# NOT dragged off it toward a marker it cannot seize this move — it holds and shoots (the Stage-3 firepower
	# fix). Standing order, re-validated (continue while the shot holds, abort with a reason when it does not).
	# Runs before the position solver / flank hooks so a held shot short-circuits any repositioning. Charges,
	# the final round, and the null-AI path (diff2 == null) are untouched — byte-identical there.
	var ranged_hold := _commander_ranged_hold(unit, target_unit, weapons, action, int(dec["toward"]),
		float(shoot_range), enemy_dist, ctx, diff2, rush)
	if not ranged_hold.is_empty():
		action = AiDecision.Action.HOLD
		do_shoot = true
		dec["toward"] = AiDecision.Toward.ENEMY
		action_why = str(ranged_hold["why"])
	# STAGE 1 POSITION SOLVER (AI plausibility): the dedicated joint move×target position pipeline replaces
	# the naive single-destination pick for GRADED games (arena + graded human-vs-AI). It generalises the
	# Wave-1 flank/anchor/yield single-hooks to EVERY archetype and BOTH channels (enemy + objective); when
	# it overrides the plan the Wave-1 single-hooks below are skipped (their behaviour is subsumed). The
	# default null-AI path never enters it (byte-identical). Charges/holds untouched.
	var solver_goal := NO_OBJECTIVE
	var solver_used := false
	# STEP-6 PLANNER HOOK (NML-995, plan D6): the 1-ply mission planner overrides the whole tree
	# decision (action, target, shot, destination) when its preset is live; the position solver and
	# the Wave-1 single-hooks below are subsumed and skipped. {} keeps everything byte-identical.
	# CLONE HOOK (NML-1009, Plan B v2 P4): with a policy loaded (NML_CLONE_PATH)
	# the clone replaces the MOVE and nothing else — WHICH unit acts stays the
	# tree's section draw, because that is all the imitation corpus ever taught.
	# No policy loaded => {} => byte-identical tree.
	var planner_used := false
	var planned_verb := -1   # the verb the adopted plan picked (-1: no plan)
	var pl := {}
	var _ph_plan := 0
	if act_wall_enabled():
		_ph_plan = _phase_enter()
	if _planner_active():
		pl = _solve_planner(unit)
	elif _clone_active():
		pl = _solve_clone(unit)
	if act_wall_enabled():
		_phase_mark("plan", _ph_plan)
	if bool(pl.get("used", false)):
		planner_used = true
		action = int(pl["action"])
		planned_verb = action
		do_shoot = bool(pl["shoot"])
		dec["toward"] = int(pl["toward"])
		action_why = str(pl["why"])
		var ptarget := pl.get("target", null) as GameUnit
		if ptarget != null and ptarget != target_unit:
			target_unit = ptarget
			report["target"] = target_unit
			tcentre = unit_centre(target_unit)
			enemy_dist = MoveIntent.distance_inches(centre, tcentre)
		if pl.has("goal"):
			solver_used = true
			solver_goal = pl["goal"]
		# NML-1020 (parity-workflow bycatch): the hook just adopted a plan OVER the
		# tree's Immobile/Artillery override — the book allows Hold ONLY (p.13 /
		# solo p.57). Re-gate here: the shot survives, the move dies loudly.
		if forces_hold(unit.get_special_rules()) and hold_only_param(unit) and action != AiDecision.Action.HOLD:
			action = AiDecision.Action.HOLD
			do_shoot = shoot_range > 0
			solver_used = false
			var held_by := hold_only_rule(unit.get_special_rules())
			action_why = "%s hold-only (re-gated over the adopted plan)" % held_by
			_rule_note(report, "%s: the adopted plan wanted to MOVE an %s unit — re-gated to Hold (%s)" % [unit.get_name(), held_by, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))], true)
		# Rules 3.6 (SHO-16) Cumbersome: the adopted plan obeys the same Hold-or-plain-Advance limit,
		# and its advance carries no volley. The move survives, the illegal leg dies loudly.
		if cumbersome_active(unit) and action != AiDecision.Action.HOLD:
			if action == AiDecision.Action.ADVANCE:
				do_shoot = false
				action_why = "Cumbersome: adopted plan's advance carries no shot"
			else:
				action = AiDecision.Action.HOLD
				do_shoot = shoot_range > 0
				solver_used = false
				action_why = "Cumbersome: adopted plan re-gated to Hold"
			_rule_note(report, "Cumbersome: %s may only Hold or take a plain Advance without a volley (rules 3.6)" % unit.get_name(), true)
			cumb_named = true
		# NML-1026 (body F2): the adopted plan may carry a CHARGE the tree's own
		# rule gates just refused (they lived tree-side only). Re-gate here; an
		# illegal charge becomes a RUSH toward the same enemy — the move
		# survives, the doomed charge dies loudly (rules-must-log).
		if action == AiDecision.Action.CHARGE and target_unit != null:
			# G4-T7 (EPOCH_73_V36): an adopted CHARGE is measured against the unit's CHARGE band (the
			# declaration probe's `charge_reach`; charge_illegal_why re-adds the Rapid Charge bonus itself),
			# not the rush band; below 73 the rush band stands.
			var regate_band: float = rush if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 else charge_reach - rcm_bonus
			var charge_deny := charge_illegal_why(unit, target_unit, regate_band)
			if charge_deny != "":
				action = AiDecision.Action.RUSH
				action_why = "adopted charge re-gated (%s) — rushing instead" % charge_deny
				honesty_alarm("illegal charge adopted", "%s -> %s: %s" % [
					unit.get_name(), target_unit.get_name(), charge_deny])
				_rule_note(report, "%s: the adopted charge on %s was rejected (%s); rushes instead" % [
					unit.get_name(), target_unit.get_name(), charge_deny], true)
		_rule_note(report, str(pl["why"]), false)
	if not planner_used and (action == AiDecision.Action.RUSH or action == AiDecision.Action.ADVANCE) and _position_solver_active():
		var sol := _solve_position(unit, target_unit, weapons, archetype, advance, rush, obj_pos, has_obj, int(dec["toward"]), do_shoot)
		if bool(sol.get("used", false)):
			solver_used = true
			action = int(sol["action"])
			do_shoot = bool(sol["shoot"])
			dec["toward"] = int(sol["toward"])
			action_why = str(sol["why"])
			var new_target := sol.get("target", target_unit) as GameUnit
			if new_target != null and new_target != target_unit:
				target_unit = new_target
				report["target"] = target_unit
				tcentre = unit_centre(target_unit)
				enemy_dist = MoveIntent.distance_inches(centre, tcentre)
			solver_goal = sol["goal"]
	# FAST-UNIT FLANKING DOCTRINE (AI plausibility wave 1): a fast ranged unit that would walk toward an
	# enemy it can't shoot THIS activation (out of range, or range without line of sight) instead heads
	# for a FLANK firing anchor — a stand-off point on the target's flank with range + LOS. Reachable
	# with an Advance → advance there and SHOOT; further → rush the approach lane (the deferred shot).
	# Placement of a legal move is officially the player's open choice, so this is pure doctrine — the
	# hold overlays below keep their precedence, charges and objective moves are untouched. Skipped when
	# the general position solver already chose a position (it subsumes this single-hook).
	var flank_goal := NO_OBJECTIVE
	if not solver_used and (action == AiDecision.Action.RUSH or action == AiDecision.Action.ADVANCE) \
			and int(dec["toward"]) == AiDecision.Toward.ENEMY and not bool(ctx["enemy_in_charge"]) \
			and shoot_range > 0 and (advance >= FLANK_MIN_ADVANCE_IN or unit.has_special_rule("Fast")) \
			and (enemy_dist > float(shoot_range) or not _has_los(unit, target_unit)):
		var fl := _flank_goal(unit, target_unit, float(shoot_range), advance)
		if bool(fl.get("found", false)):
			flank_goal = fl["goal"] as Vector3
			if bool(fl.get("within_advance", false)):
				action = AiDecision.Action.ADVANCE
				do_shoot = true
				action_why = "flank: firing position with range and line of sight"
			else:
				action = AiDecision.Action.RUSH
				do_shoot = false
				action_why = "flank: approach run toward a firing lane"
			record_decision({"kind": "flank", "unit": unit.get_name(),
				"rule": "Fast-unit doctrine: move placement is the player's choice — a flank anchor with range+LOS beats walking blind at the target",
				"candidates": [], "chosen": AiDecision.action_name(action) + " to flank",
				"why": ("reaches firing position" if bool(fl.get("within_advance", false)) else "approach toward firing lane"),
				"data": {"angle_deg": float(fl.get("angle_deg", 0.0)), "anchor_dist_in": float(fl.get("dist_in", 0.0)),
					"ring_in": float(fl.get("ring_in", 0.0)), "ev": float(fl.get("ev", 0.0))}})
	if corridor_replaced_charge:
		var fallback_name := AiDecision.action_name(action)
		_rule_note(report, "%s: charge on %s rejected — the executable corridor cannot reach contact within %.1f\"; %s instead" % [
			unit.get_name(), target_unit.get_name(), float(charge_probe.get("effective_band_in", charge_band)),
			fallback_name], true)
		record_decision({"kind": "mission", "unit": unit.get_name(),
			"rule": "#183 charge declaration: the executable movement corridor must reach base contact inside the granted band",
			"candidates": [], "chosen": "%s instead" % fallback_name,
			"why": str(charge_probe.get("reason", "charge corridor falls short")),
			"data": {"gap_in": charge_gap, "band_in": charge_band,
				"effective_band_in": float(charge_probe.get("effective_band_in", charge_band)),
				"arc_in": float(charge_probe.get("arc_in", -1.0)),
				"remaining_in": float(charge_probe.get("remaining_in", -1.0)),
				"residual_in": float(charge_probe.get("residual_in", -1.0)),
				"failed_clauses": str(charge_probe.get("failed_clauses", ""))}})
	var action_data := {"arch": archetype, "role": archetype_role_label(archetype),
		"objective": bool(ctx["objective"]), "in_way": bool(ctx["in_way"]),
		"enemy_in_charge": bool(ctx["enemy_in_charge"]), "shoot_after_advance": bool(ctx["shoot_after_advance"]),
		"enemy_dist_in": enemy_dist, "charge_gap_in": charge_gap, "obj_dist_in": obj_dist,
		"toward_objective": int(dec["toward"]) == AiDecision.Toward.OBJECTIVE}
	if musician_in > 0.0:
		# Dev-mode visibility (wave 5): the Musician bonus changed this unit's move reach.
		action_data["musician_bonus_in"] = musician_in
	record_decision({"kind": "action", "unit": unit.get_name(),
		"rule": "Solo v3.5.0 decision tree (archetype branch; EV fills the p.1 'better than')",
		"candidates": [], "chosen": AiDecision.action_name(action), "why": action_why, "data": action_data})
	report["action"] = action
	report["shoot"] = do_shoot
	report["toward"] = int(dec["toward"])
	var to_obj: bool = int(dec["toward"]) == AiDecision.Toward.OBJECTIVE and has_obj
	report["to_objective"] = to_obj   # main narrates "→ objective" instead of the enemy name (finding 1 label)
	if to_obj:
		claim_marker(obj_pos)   # runner ledger: the NEXT spare unit this round fans to a different marker
	# The general position solver (when it fired) already chose a filtered, dual-channel-scored destination
	# that subsumes the flank anchor; otherwise fall back to the Wave-1 goal (objective / flank / enemy).
	var to_flank: bool = (solver_used or flank_goal != NO_OBJECTIVE) and not to_obj
	var goal: Vector3 = solver_goal if solver_used else (obj_pos if to_obj else (flank_goal if to_flank else tcentre))
	# OBJECTIVE FIRING ANCHOR (AI plausibility wave 1): an objective-bound SHOOTER whose tree promised a
	# shot (Advance toward marker + shoot) stops at a spot INSIDE the seize ring that keeps range + line
	# of sight to its target — the marker CENTRE is only a placement convention, and walking onto it
	# regularly broke the post-move shot (kriegsherr showcase: the bikers held markers but never fired).
	# Skipped when the general solver already placed the unit (its seize-ring candidates cover this).
	if not solver_used and to_obj and do_shoot and shoot_range > 0 and action == AiDecision.Action.ADVANCE:
		var fire_anchor := _objective_fire_anchor(unit, target_unit, goal, float(shoot_range))
		if fire_anchor != NO_OBJECTIVE:
			goal = fire_anchor
			record_decision({"kind": "flank", "unit": unit.get_name(),
				"rule": "Objective firing anchor: any spot within 3\" seizes — prefer one that keeps range and line of sight to the target",
				"candidates": [], "chosen": "seize-ring firing spot", "why": "keeps the promised shot while seizing",
				"data": {"anchor_dist_in": MoveIntent.distance_inches(centre, fire_anchor)}})
	# Coordination first slice (round 7, finding 6): a RUSH/ADVANCE mover that would PARK in a bigger,
	# not-yet-activated friendly shooter's line of fire side-steps to an equivalent position (equal
	# progress, small/cheap units defer). Charges are exempt (they must reach their target), and so is a
	# move that reaches seize range of its objective (holding the marker beats keeping a lane clear).
	# Skipped when the general solver already ran — its blocks_friend hard filter covers the same lane.
	if not solver_used and (action == AiDecision.Action.RUSH or action == AiDecision.Action.ADVANCE) \
			and not (to_obj and (bool(ctx["obj_in_rush"]) or bool(ctx["obj_in_advance"]))):
		var corridors := _friendly_fire_corridors(unit)
		if not corridors.is_empty():
			var band_m: float = (rush if action == AiDecision.Action.RUSH else advance) * INCHES_TO_METERS
			var clear_m: float = _deploy_footprint_radius(unit) + LANE_CLEAR_MARGIN_IN * INCHES_TO_METERS
			var offsets_m: Array = []
			for o in LANE_OFFSET_STEPS_IN:
				offsets_m.append(float(o) * INCHES_TO_METERS)
			var yg := yielded_goal_2d(Vector2(centre.x, centre.z), Vector2(goal.x, goal.z), band_m,
				corridors, clear_m, offsets_m, LANE_PROGRESS_TOL_IN * INCHES_TO_METERS)
			if bool(yg["yielded"]):
				var g2: Vector2 = yg["goal"]
				goal = Vector3(g2.x, goal.y, g2.y)
				record_decision({"kind": "yield_lof", "unit": unit.get_name(),
					"rule": "Coordination: don't end a move in a bigger friendly shooter's line of fire when an equivalent spot exists (small/cheap units defer)",
					"candidates": [], "chosen": "side-step %.1f\"" % (float(yg["offset"]) / INCHES_TO_METERS),
					"why": "clears %s's line of fire" % str(yg["friend"]),
					"data": {"friend": str(yg["friend"]),
						"offset_in": float(yg["offset"]) / INCHES_TO_METERS, "role": archetype_role_label(archetype)}})
	var goal_dist := MoveIntent.distance_inches(centre, goal)
	# Extras for the MOVE decision record (_execute_move merges + clears them): the plausibility metrics
	# need the acting context the executor doesn't know — how boxed-in by enemies the unit was, whether
	# the move was mission play, and whether the base counts as LARGE (big-model maneuver acceptance).
	_move_extra = {"enemy_gap_in": charge_gap, "to_objective": to_obj, "flank": to_flank,
		"large": _move_base_radius_m(_moving_models(unit)) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS}
	# KITE OBJECTIVE GUARD (maintainer ruling): the naive "step back to the range edge" kite in the ADVANCE
	# branch below must not carelessly vacate a marker this unit already holds. Suppress it — HOLD and shoot
	# from the held spot — when an enemy could seize the emptied marker this round (one already contesting it,
	# or a not-yet-activated non-Shaken enemy that can still move into 3"). Most decisive in the final round.
	# Only the naive kite reaches here (solver/objective/flank paths preserve the marker already).
	if action == AiDecision.Action.ADVANCE and not to_obj and not to_flank \
			and shoot_range > 0 and enemy_dist <= float(shoot_range) \
			and _kite_would_abandon_objective(unit):
		action = AiDecision.Action.HOLD
		report["action"] = action
		record_decision({"kind": "kite_guard", "unit": unit.get_name(),
			"rule": "Hold the marker: don't kite back off a held objective when an enemy could seize the emptied marker this round (decisive in the final round)",
			"candidates": [], "chosen": "HOLD and shoot in place",
			"why": "kite would abandon a held objective under threat",
			"data": {"final_round": _is_final_round()}})
	# #812 TABLE HALF (GF v3.5.1 p.7): a RUSH whose executable budget is capped to the unit's Advance
	# distance (p.11 difficult cap on the corridor toward the goal) forfeits the shot for ZERO extra
	# inches — a dominated action. With a ranged weapon and a legal target in range + LOS after the
	# capped move, demote to ADVANCE and take the volley. Quick Shot units keep the Rush (they may
	# shoot after it); a Slow unit's Advance is shorter than the cap, so the Rush still gains ground.
	if action == AiDecision.Action.RUSH and not quick_shot and shoot_range > 0 \
			and goal_dist > DIFFICULT_MOVE_CAP_IN \
			and reach_capped_by_difficult(unit, goal, goal_dist) \
			and DIFFICULT_MOVE_CAP_IN <= advance \
			and target_unit != null and enemy_dist - DIFFICULT_MOVE_CAP_IN <= float(shoot_range) \
			and _has_los(unit, target_unit):
		action = AiDecision.Action.ADVANCE
		do_shoot = true
		report["action"] = action
		report["shoot"] = do_shoot
		action_why = "rush demoted: capped to the advance distance"
		record_decision({"kind": "action", "unit": unit.get_name(),
			"rule": "%s: a rush capped to the advance distance forfeits the shot for nothing — chose advances (demoted)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "advances (demoted)",
			"why": "rush capped to advance distance",
			"data": {"budget_in": DIFFICULT_MOVE_CAP_IN, "advance_in": advance,
				"target": target_unit.get_name()}})
	# Rules 3.6 (SHO-16) SETTLED Cumbersome gate: the position solver, the flank doctrine and the
	# rush demote above rewrite the action AFTER the tree/plan gates, so settle it once more. A
	# Cumbersome unit ends on HOLD or a plain ADVANCE, never a volley after moving; the rule line
	# is emitted once per activation (the earlier gates may already have named it).
	var settled := cumbersome_settle(unit, action, do_shoot, shoot_range)
	if bool(settled["changed"]):
		action = int(settled["action"])
		do_shoot = bool(settled["shoot"])
		report["action"] = action
		report["shoot"] = do_shoot
		action_why = "Cumbersome: %s keeps only Hold or a plain Advance without a volley" % unit.get_name()
		if not cumb_named:
			_rule_note(report, "Cumbersome: %s may only Hold or take a plain Advance without a volley (rules 3.6)" % unit.get_name(), true)
	# P0 MENU-COVERAGE PROBE (NML-1009, env-gated NML_MENU_PROBE=1): the tree's
	# activation is settled HERE — action, destination and victim are final and
	# nothing has moved yet, so the board still matches what the planner would
	# have seen. Pure measurement: it only records.
	if _menu_probe_on() and not planner_used:
		var kite: bool = action == AiDecision.Action.ADVANCE and not to_obj and not to_flank \
			and shoot_range > 0 and enemy_dist <= float(shoot_range)
		_menu_probe(unit, action, goal, target_unit, do_shoot,
			(rush if action == AiDecision.Action.RUSH else advance), kite)
	# E2 (EPOCH_76_MOVE_FIXES): every re-gate above has spoken — only a move spends the Speed Feat.
	for taken in feats_pending:
		_settle_speed_feat(unit, action, report, taken)
	# TR (NML-1009): the clone's imitation row is settled by the SAME point —
	# every re-gate above has spoken and nothing has moved yet, so the row can
	# carry the action the body is about to play instead of the one it wanted.
	_flush_teacher_row(action)
	# A0 (NML-202): the AI feeds execute_intent() the SAME intent shape the player's
	# player_intent() will (PR 2) — one executor, no second truth for the move/shoot gates.
	var band_in: float = (rush if action == AiDecision.Action.RUSH
		else (advance if action == AiDecision.Action.ADVANCE else 0.0))
	var charge_band_in := melee_shroud_charge_in(charge_reach, target_unit, _round_now())
	if planned_verb >= 0 and action != planned_verb:
		AiActRecorder.executed_verb(_move_act_seq, action, planned_verb)   # the verb that RAN
	var intent := ActIntent.make(unit, action, target_unit, goal, band_in, do_shoot, {
		"charge_band_in": charge_band_in, "shoot_range_in": shoot_range, "quick_shot": quick_shot,
		"enemy_dist_in": enemy_dist, "to_objective": to_obj, "to_flank": to_flank,
		"source": "ai", "why": action_why})
	return execute_intent(intent, report)


## A0 (NML-202) — the ONE executor both feeders call: `_act` (source "ai") and the player's
## player_intent (PR 2, source "player") hand it the same ActIntent shape and get the same move,
## the same post-move shot gate and the same log lines back. No behaviour change on the AI path —
## this is the `_act` tail moved verbatim, reading its working variables from the intent instead of
## the enclosing closure (digest-identical proof: step 4).
func execute_intent(intent: Dictionary, report: Dictionary) -> Dictionary:
	var unit := intent["unit"] as GameUnit
	var action: int = int(intent["action"])
	var target := intent.get("target") as GameUnit
	var goal: Vector3 = intent.get("goal", Vector3.ZERO)
	var band_in: float = float(intent.get("band_in", 0.0))
	var charge_band_in: float = float(intent.get("charge_band_in", 0.0))
	var to_objective: bool = bool(intent.get("to_objective", false))
	var to_flank: bool = bool(intent.get("to_flank", false))
	var enemy_dist_in: float = float(intent.get("enemy_dist_in", 0.0))
	var shoot_range_in: float = float(intent.get("shoot_range_in", 0.0))
	var do_shoot: bool = bool(intent.get("shoot", false))
	var quick_shot: bool = bool(intent.get("quick_shot", false))
	var source: String = str(intent.get("source", "ai"))
	var goal_dist := MoveIntent.distance_inches(unit_centre(unit), goal)   # nothing has moved yet
	var charge_from := charge_from_in(unit, target, enemy_dist_in) if action == AiDecision.Action.CHARGE else enemy_dist_in
	var tcentre := unit_centre(target) if target != null else unit_centre(unit)
	_player_move = (source == "player")
	var dang := 0
	var move_inches := 0.0   # A4: what THIS move actually requested — not the raw band (the kite/
			# arrival branches deliberately ask for less; only a further, gate-driven shortfall is a cap)
	var chain_before := chain_positions(unit)   # for `moved`: did the move below really shift a model
	match action:
		AiDecision.Action.RUSH:
			move_inches = minf(band_in, goal_dist) if (to_objective or to_flank) else band_in
			dang = _move_toward(unit, goal, move_inches, false)
		AiDecision.Action.CHARGE:
			# Close the REAL base-to-base gap to base contact, capped at the band (field-test finding 3): the
			# former "move toward the enemy centre, capped at rush" under-shot for wide/offset units and the
			# charge fell short within band. Charge is the one action exempt from steering easing.
			# The band is the Melee-Shrouding-adjusted CHARGE reach (same gate that declared the charge legal).
			dang = _charge_move(unit, target, charge_band_in)
		AiDecision.Action.ADVANCE:
			if to_objective or to_flank:
				move_inches = minf(band_in, goal_dist)
				dang = _move_toward(unit, goal, move_inches, false)
			elif enemy_dist_in <= shoot_range_in:
				# "Advancing" (p.58): a shooter already in range steps BACK toward the range edge, still
				# shooting — held a measuring hair INSIDE range so the post-move gate never flips on floats.
				move_inches = minf(band_in, maxf(shoot_range_in - enemy_dist_in - KITE_RANGE_MARGIN_IN, 0.0))
				dang = _move_away(unit, tcentre, move_inches)
			else:
				move_inches = band_in
				dang = _move_toward(unit, goal, move_inches, false)
		_:
			pass   # HOLD
	_player_move = false
	_move_extra = {}
	# A4 (NML-202): capped-move honesty — a player who watched their unit stop short of the
	# reach they were shown deserves the reason, not silence. AI intents never source this note
	# (its own narration already carries these reasons through record_decision).
	if source == "player" and move_inches > 0.05:
		var mv: Dictionary = decision_log.back() if not decision_log.is_empty() else {}
		if str(mv.get("kind", "")) == "move":
			var mv_data: Dictionary = mv.get("data", {})
			var why := str(mv.get("why", ""))
			var achieved_in := float(mv_data.get("achieved_in", last_move_budget_in))
			var capped: bool = last_move_budget_in < move_inches - 0.05 \
				or (why in ["difficult cap", "gate-legal shorten", "boxed reposition"] \
					and achieved_in < last_move_budget_in - 0.05)
			if capped:
				_rule_note(report, "Auto: moved %.1f\" of %.1f\" — %s" % [achieved_in, move_inches, why], true)
	if last_move_toll_note != "":
		_rule_note(report, last_move_toll_note, true)
	report["dangerous_models"] = dang
	report["dangerous_dice"] = last_dangerous_dice   # Bug 23: Tough-weighted (p.12 "as many dice as Tough")
	# Instrument the objective outcome (field-test finding 1: the harness logged enemy distance but NEVER the
	# model-to-marker distance, so "did the AI actually contest?" was unmeasurable). Record the post-move gap
	# from the unit's NEAREST model to its NEAREST marker and whether it now sits in seize range (≤3", p.2).
	if objectives_provider.is_valid():
		var obj_gap_after := _nearest_objective_model_gap_in(unit)
		if obj_gap_after < INF:
			report["obj_gap_after_in"] = obj_gap_after
			record_decision({"kind": "seize_check", "unit": unit.get_name(),
				"rule": "Solo & Co-Op v3.5.0 p.2: a marker is held by non-Shaken models within 3\"",
				"candidates": [], "chosen": ("in seize range" if obj_gap_after <= OBJECTIVE_CONTROL_IN else "short of marker"),
				"why": ("toward objective" if to_objective else "toward enemy"),
				"data": {"obj_gap_after_in": obj_gap_after, "toward_objective": to_objective,
					"in_seize_range": obj_gap_after <= OBJECTIVE_CONTROL_IN}})
	# Shooting eligibility is measured AFTER the move; only actions the tree marked shoot=true actually
	# fire. Indirect (wave 5) may target enemies out of line of sight, so an Indirect ranged weapon
	# waives the LOS gate here (the volley's per-model sighting then counts range-only for it).
	var weapons := _unit_weapons(unit)
	var d2 := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target)) if target != null else INF
	report["dist_in"] = d2
	report["charge_from_in"] = charge_from   # pre-move distance — the charge gates' measure (edge gap from 73)
	report["moved"] = action != AiDecision.Action.HOLD   # Indirect's -1 to hit fires when shooting after moving
	# Not moving is a Hold (the human drop floor; the core's `effective_kind` reads the placement, not the declaration): an Advance or
	# Rush the planner clamped to nothing left every model in place, so the volley after it is a held one on the table too.
	if bool(report["moved"]) and (action == AiDecision.Action.ADVANCE or action == AiDecision.Action.RUSH) \
			and not chain_moved_since(unit, chain_before):
		report["moved"] = false
	# Rules-must-log (DAT-16a): the AI's committed move names the move-band rules that widened it.
	if bool(report["moved"]):
		var widened := MovementRangeController.move_band_rule_names_for_props(unit.unit_properties)
		if not widened.is_empty():
			_rule_note(report, "%s: move bands widened by %s" % [unit.get_name(), ", ".join(widened)], true)
	# Traversal (army-book: "May move through friendly and enemy units"): the move itself crossed bases
	# the planner/gate would otherwise have routed around or clamped — that is invisible to the opponent,
	# so it travels. Terrain and the rest-position spacing rule are both still enforced (unlike Flying),
	# which is a local clarification, not a hidden decision — those two notes stay local.
	if is_traversal(unit) and bool(report["moved"]):
		_rule_note(report, "Traversal: moves through friendly and enemy units", true)   # invisible move-through — travels
		_rule_note(report, "Traversal: terrain is NOT ignored (unlike Flying)", false)   # local clarification — no travel
		_rule_note(report, "Traversal: may not end inside another unit — end stays clear", false)   # local clarification — no travel
	if flies_through_units(unit) and bool(report["moved"]):
		_rule_note(report, "Flying: moves through friendly and enemy units", true)   # invisible move-through — travels
	# Rules 3.6 (EPOCH_73_V36): Artillery is no longer held to Hold actions — a moved gun says why it could.
	if bool(report["moved"]) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 \
			and unit.has_special_rule("Artillery"):
		_rule_note(report, "Artillery: moves like any unit under rules 3.6", true)
	report["can_shoot"] = (do_shoot or (quick_shot and action == AiDecision.Action.RUSH)) \
		and shoot_range_in > 0 and shoot_reach_gap_in(unit, target, d2) <= shoot_range_in \
		and (_has_los(unit, target) or (has_indirect_ranged(weapons) and indirect_ignores_los(unit, action == AiDecision.Action.HOLD)) \
			or granted_indirect_of(unit)   # GH #325 — the shooter's own Indirect token
			or grants_indirect_to_attackers(target))   # wave 6 — the Indirect Mark's once-grant
	if bool(report["can_shoot"]) and target != null:
		_note_nearest_model_reach(report, unit, target, shoot_range_in)
		_note_chain_reach(report, unit, target)
	if bool(report["can_shoot"]) and quick_shot and action == AiDecision.Action.RUSH:
		_rule_note(report, "Quick Shot: shoots after its Rush action", true)   # explains otherwise-impossible shots — travels
	# POST-MOVE RETARGET (Bug 27/28): a HOLD/ADVANCE always MAY shoot (OPR) — so if the decided target is
	# now out of range/LOS (or the objective-advance never set do_shoot), but the unit can still hit ANOTHER
	# enemy from here, shoot that one instead of wasting the volley. A Quick Shot unit's RUSH may shoot
	# too (army-book); a plain Rush and Charge (melee) are untouched. The move narration keeps its own
	# target; report["shoot_target"] drives the volley. A PLAYER intent never retargets (Automodus
	# "target only"): the player chose ONE target, so out of reach means "no shot" with its reason.
	if not bool(report["can_shoot"]) and shoot_range_in > 0 \
			and not (cumbersome_active(unit) and action != AiDecision.Action.HOLD) \
			and (action == AiDecision.Action.HOLD or action == AiDecision.Action.ADVANCE \
				or (quick_shot and action == AiDecision.Action.RUSH)):
		# _run_ai_shooting split-fires — each weapon picks its OWN in-range+LOS target — so opening the
		# can_shoot gate is enough; no need to thread a specific target through.
		var retgt: GameUnit = null if source == "player" else best_shoot_target_now(unit, action == AiDecision.Action.HOLD)
		if retgt != null:
			report["can_shoot"] = true
			_note_nearest_model_reach(report, unit, retgt, effective_shoot_reach_in(float(shoot_range_in), retgt))
			_note_chain_reach(report, unit, retgt)
			record_decision({"kind": "target", "unit": unit.get_name(),
				"rule": "Post-move retarget: an Advance/Hold may always shoot — the decided target is out of range/LOS, so fire on the best reachable enemy instead (Bug 27/28)",
				"candidates": [], "chosen": retgt.get_name(), "why": "post-move retarget to a reachable enemy",
				"data": {"orig_target": target.get_name() if target != null else "-",
					"orig_dist_in": d2, "shoot_range_in": shoot_range_in}})
		else:
			# B2/B6 transparency (test games 1+2, "Einheiten advancen aber schießen nicht"): a unit
			# WITH ranged weapons that ends its move without any shot names the reason in the log —
			# a silent no-shot reads like a bug (rules-must-log). Feeds the D7 detector.
			_rule_note(report, "%s: no shot — %s" % [unit.get_name(), _no_shot_reason(unit, shoot_range_in)], true)   # missing-dice explanation — travels
	# Wave 6 — Caster(X): the official Solo v3.5.0 procedure casts AFTER moving, BEFORE attacking, so
	# the cast plan is drawn from the post-move geometry here; main resolves the cast rolls on the real
	# dice tray before the shooting/melee it already resolves (spells are ADDITIONAL to the attack).
	# Player intents (V1, NML-202) skip both: spells stay a manual player action, and the overkill
	# ledger is the AI's own lookahead bookkeeping — a player click never claims against it. A preview
	# (step 1.2) skips both too: a cast plan spends tokens and broadcasts them.
	if source != "player" and _preview_depth == 0:
		var casts := _plan_casts(unit, report)
		if not casts.is_empty():
			report["casts"] = casts
		_book_attack_claims(unit, report)
	return report


## Automodus step 1.2: the executor scratch fields a preview_intent run may touch, restored afterwards.
const PREVIEW_STATE := ["last_move_paths", "last_flow_order", "last_move_budget_in", "last_dangerous_dice", "last_dangerous_unstable_unit",
	"last_move_toll_note", "last_move_climb_in", "board_clamp_notes", "_gate_clamped_models", "_rest_walls_cache",
	"_rest_walls_frame", "_core_move_warned", "_core_move_checks", "_core_move_diffs", "_move_extra", "_sidestep_budget"]


## Automodus step 1.2 (#1828): the landing preview is the ONE executor in a sandbox, never a second
## truth. execute_intent (plus the charge snap main's _run_human_attack makes when the charge reaches)
## runs under _preview_depth: no broadcast, no decision record, no move record, no cast plan. The
## landing is read, `probe` reads its lines while the models still stand there, then the models and
## every executor scratch field go back. Returns {landing: [{model, pos, radius_m}], can_shoot, lines}.
func preview_intent(intent: Dictionary, probe := Callable()) -> Dictionary:
	var unit := intent["unit"] as GameUnit
	var target := intent.get("target") as GameUnit
	var models := _moving_models(unit)
	var spots := _positions_of(models)
	var saved := {}
	for field in PREVIEW_STATE:
		var value: Variant = get(field)
		saved[field] = value.duplicate(true) if value is Array or value is Dictionary else value
	_preview_depth += 1
	var report := execute_intent(intent.duplicate(), ActIntent.blank_report(unit))
	if int(intent["action"]) == AiDecision.Action.CHARGE and target != null \
			and nearest_melee_gap_in(unit, target) <= MELEE_ENGAGE_IN:
		snap_charge(unit, target)
	var landing: Array = []
	for m in models:
		landing.append({"model": m, "pos": (m as ModelInstance).node.global_position,
			"radius_m": model_base_radius_m(m as ModelInstance)})
	var lines: Array = probe.call(report) if probe.is_valid() else []
	for i in models.size():
		(models[i] as ModelInstance).node.global_position = spots[i]
	for field in saved:
		set(field, saved[field])
	_preview_depth -= 1
	return {"landing": landing, "can_shoot": bool(report.get("can_shoot", false)), "lines": lines}


## A1 (NML-202, automodus PR 2) — the player's feeder into execute_intent(): one enemy click decides a
## whole legal activation (Charge / Advance & Shoot / Rush). Refusals come FIRST and move nothing
## ({"refused": <why>}, the caller narrates it and leaves the unit free); a legal intent is the SAME
## ActIntent shape _act builds, source "player", so execute_intent runs one gate for both feeders — no
## second truth for the move/shoot rules. quick_shot is computed the same way _act does (not listed in
## the plan's step 5 field list, but PR 3's Quick-Shot-after-Rush test needs it wired here to fire).
func player_intent(unit: GameUnit, verb: int, target: GameUnit, point: Variant = null) -> Dictionary:
	if unit.is_shaken:
		return {"refused": "Shaken — spends its activation idle (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))}
	if forces_hold(unit.get_special_rules()) and hold_only_param(unit) and verb != AiDecision.Action.HOLD:
		return {"refused": "may only use Hold actions (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))}
	if cumbersome_active(unit) and verb != AiDecision.Action.HOLD and verb != AiDecision.Action.ADVANCE:
		return {"refused": "Cumbersome: may only Hold or Advance (rules 3.6)"}
	if is_aircraft(unit) or _is_regiment(unit) or army_manager.transport_of(unit) != null:
		return {"refused": "moves by hand in this version"}
	var bands: Dictionary = move_bands_for_unit(unit, movement_range)
	var musician_in := musician_move_bonus_in(unit)
	var advance := float(bands.get("advance", 6)) + musician_in
	var rush := float(bands.get("rush", 12)) + musician_in
	var charge := float(bands.get("charge", bands.get("rush", 12))) + musician_in
	# Automodus 1.8b/1.8f (OD 5, OD 13): a Rush or an Advance to a FREE POINT is the AI's own move-to-position
	# intent — with to_objective, execute_intent steers at the goal and stops at the reach or the point, whichever
	# is nearer. It never shoots by itself: main lights the targets from the landing and the player picks the shot.
	if point is Vector3 and (verb == AiDecision.Action.RUSH or verb == AiDecision.Action.ADVANCE):
		var rushes := verb == AiDecision.Action.RUSH
		return ActIntent.make(unit, verb, null, point, rush if rushes else advance, false, {"to_objective": true,
			"source": "player", "why": "player intent: rushes to a point" if rushes else "player intent: advances to a point"})
	var shoot_range_in := effective_shoot_reach_in(float(_gate_reach_in(unit)), target)
	var enemy_dist_in := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target))
	var quick_shot: bool = (unit.has_special_rule("Quick Shot") and RulesRegistry.unit_rule_active(unit, "Quick Shot")) \
		or AiSpell.granted_rules_of(unit, target).has("Quick Shot")
	var extra := {"shoot_range_in": shoot_range_in, "enemy_dist_in": enemy_dist_in, "quick_shot": quick_shot,
		"to_objective": false, "to_flank": false, "source": "player",
		"why": "player intent: " + AiDecision.action_name(verb)}
	var action := verb
	var band_in := 0.0
	var do_shoot := true   # HOLD default (p.1: a Hold unit may always shoot)
	match verb:
		AiDecision.Action.CHARGE:
			# charge_illegal_why re-applies Melee Shrouding + Rapid Charge internally (its only other
			# call site, :2226, passes the same pre-adjustment band) — passing it the ALREADY-adjusted
			# charge_band_in would double-count both. The intent's execution band still gets the full
			# adjustment; only the legality check reads the raw pre-adjustment band.
			var charge_band_in := melee_shroud_charge_in(charge + rapid_charge_reach_bonus_in(unit, target), target, _round_now())
			var deny := charge_illegal_why(unit, target, charge)
			if deny != "":
				return {"refused": deny}
			do_shoot = false
			extra["charge_band_in"] = charge_band_in
		AiDecision.Action.ADVANCE:
			do_shoot = shoot_range_in > 0.0 and not cumbersome_active(unit)
			band_in = advance
		AiDecision.Action.RUSH:
			do_shoot = false
			band_in = rush
		_:
			action = AiDecision.Action.HOLD
	return ActIntent.make(unit, action, target, unit_centre(target), band_in, do_shoot, extra)


## A2 (NML-202) — the suggested target for the radial's Charge / Advance & Shoot / Rush click: named
## in the log (main.solo_begin_auto) and taken by a PICK on the unit's own base. Pure read, no state
## change. Charge picks the nearest enemy the charge gate would actually accept; Rush picks by the
## same base-to-base gap the charge gate itself measures; Advance/Hold prefer whatever the AI's own
## volley picker would shoot right now, falling back to the nearest enemy when nothing is in reach.
func suggest_target(unit: GameUnit, verb: int) -> GameUnit:
	match verb:
		AiDecision.Action.CHARGE:
			return _nearest_enemy_where(unit, func(gu: GameUnit) -> bool:
				var bands: Dictionary = move_bands_for_unit(unit, movement_range)
				var charge := float(bands.get("charge", bands.get("rush", 12))) + musician_move_bonus_in(unit)
				return charge_illegal_why(unit, gu, charge) == "")
		AiDecision.Action.RUSH:
			return _nearest_enemy_where(unit, func(_gu: GameUnit) -> bool: return true)
		_:
			var shot := best_shoot_target_now(unit, verb == AiDecision.Action.HOLD)
			return shot if shot != null else _nearest_enemy_of(unit)


## The nearest (base-to-base gap) enemy of `unit` for which `accept` returns true, or null.
func _nearest_enemy_where(unit: GameUnit, accept: Callable) -> GameUnit:
	if army_manager == null or unit == null:
		return null
	var own_pid: int = int(unit.unit_properties.get("player_id", 0))
	var best: GameUnit = null
	var best_d := INF
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) == own_pid:
			continue
		if not accept.call(gu):
			continue
		var d := nearest_melee_gap_in(unit, gu)
		if d < best_d:
			best_d = d
			best = gu
	return best


## A3 (NML-202) — pure rule behind "roll my saves without the prompt": the switch turns ON the
## first time a player's auto intent actually executes and never turns itself back off (a refusal
## never reaches this call at all — see main._run_player_intent).
static func auto_saves_after_intent(current: bool, executed: bool) -> bool:
	return current or executed


## albtraum v2 — book the COMMITTED plan's expected shooting damage into the overkill ledger. One call
## per activation, at the end of _act/_act_aircraft; the lookahead and the tie-break only READ claims.
## Shooting only for now: charge_score is a net dealt-minus-taken ranking key, not an expected-wounds
## figure, so booking it would poison the ledger — melee claims need a dealt-only EV first (follow-up).
func _book_attack_claims(unit: GameUnit, report: Dictionary) -> void:
	var diff := active_difficulty()
	if diff == null or not diff.avoids_overkill():
		return
	if not bool(report.get("can_shoot", false)):
		return
	var target := report.get("target") as GameUnit
	if target == null:
		return
	var profiles := AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.profiles_in_range(_unit_weapons(unit), 0.0)), unit)
	if profiles.is_empty():
		return
	var us := AiEv.ctx_for(unit, majority_in_cover(unit), counter_models_of(unit))
	var them := AiEv.ctx_for(target, majority_in_cover(target), counter_models_of(target), _held_now(target))
	claim_expected(target, AiEv.shoot_ev(profiles, us, them, float(report.get("dist_in", 0.0))))


# ===== Aircraft activation (GF Advanced Rules v3.5.1 "Aircraft"; AI plausibility wave 1) =====

## One aircraft activation: the ONLY legal action is an Advance along a STRAIGHT line whose full length
## (the AI-section 30") must fit on the table — the aircraft may not use an edge to move less. It ignores
## every unit and all terrain while moving and stopping, can never seize or contest a marker, and shoots
## after the move like any advancing unit (targets get their range against IT reduced, not the reverse).
## The open choice — WHICH straight lane — is filled by the EV metric: the heading whose endpoint offers
## the best expected volley (a strafing run), with "stay away from the edges" as the no-shot fallback.
## REGROUP action (GF v3.5.1 p.7): a casualty-torn unit spends its activation gathering back into
## coherency. The stragglers are pulled into the largest link component via the canonical placement
## legaliser (_finalize_placement runs the per-model straggler pull for a torn config), the move is
## applied + broadcast + drawn, and — because an Advance may always shoot — the post-move retarget still
## lets it fire on anything it can now reach. No charge/objective this activation; coherency comes first.
func _act_regroup(unit: GameUnit, report: Dictionary) -> Dictionary:
	var models := _moving_models(unit)
	var positions := _positions_of(models)
	# planned == current positions → _finalize_placement legalises the torn config by pulling stragglers.
	var gathered := _finalize_placement(unit, models, positions, positions.duplicate(), false, null)
	_apply_model_positions(models, gathered)
	_broadcast_positions(unit)
	var radii := _model_radius_map(models)
	last_move_paths = []
	for i in range(mini(models.size(), gathered.size())):
		last_move_paths.append({"model": models[i], "path": [positions[i], gathered[i]],
			"radius_m": float(radii.get(models[i], SeparationChecker.DEFAULT_BASE_RADIUS_M))})
	report["action"] = AiDecision.Action.ADVANCE   # a MOVE action → shooting after is allowed (post-move retarget)
	report["moved"] = true
	report["regroup"] = true
	# G4R3 F-T-REGROUP-LOG (EPOCH_73_V36): the Regroup rule names itself — it used to act silently.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		_rule_note(report, "Regroup: %s starts its activation out of coherency — it gathers back first" % unit.get_name(), false)
	var chain_in: float = CoherencyChecker.book_chain_in(unit)
	record_decision({"kind": "action", "unit": unit.get_name(),
		"rule": "%s: a unit out of coherency at activation start MUST act to regroup — gather the stragglers before anything else" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "regroup", "why": "torn at activation start (casualties)",
		"data": {"models": models.size(), "now_coherent": _config_coherent_world(models, gathered, chain_in)}})
	# Post-move shooting: an Advance may fire — open the gate against whatever is now reachable.
	var shoot_range := _gate_reach_in(unit)
	if shoot_range > 0:
		var retgt := best_shoot_target_now(unit, false)   # a regroup move never Holds
		if retgt != null:
			report["target"] = retgt
			report["can_shoot"] = true
	var casts := _plan_casts(unit, report)
	if not casts.is_empty():
		report["casts"] = casts
	return report


func _act_aircraft(unit: GameUnit, report: Dictionary) -> Dictionary:
	var weapons := _unit_weapons(unit)
	var move_in := aircraft_move_in(unit)
	var centre := unit_centre(unit)
	var pick := _aircraft_heading(unit, centre, move_in, weapons)
	var dir2: Vector2 = pick.get("dir", Vector2(0, 1))
	record_decision({"kind": "action", "unit": unit.get_name(),
		"rule": "%s Aircraft: straight Advance-only, mandatory length, ignores units/terrain, no seizing, uncharged" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "flies a strafing run",
		"why": str(pick.get("why", "best strafing lane")),
		"data": {"move_in": move_in, "heading_deg": rad_to_deg(dir2.angle()),
			"strafe_ev": float(pick.get("ev", 0.0)), "legal_headings": int(pick.get("legal", 0))}})
	_move_extra = {"aircraft": true, "large": true}
	_aircraft_move(unit, dir2, move_in)
	_move_extra = {}
	report["action"] = AiDecision.Action.ADVANCE
	report["aircraft"] = true   # main narrates "flies" and skips ground-move framing
	report["moved"] = true
	# Post-move targeting/shooting exactly like a ground advance: nearest valid target from the NEW
	# position; the aircraft's own shooting suffers no penalty (the -12" applies only AGAINST it).
	if unit.is_shaken:
		return report   # the mandatory move happened; a Shaken aircraft still spends the turn recovering
	var target_unit := nearest_human_unit(unit)
	if target_unit == null:
		return report
	report["target"] = target_unit
	var shoot_range := AiArchetype.max_range_inches(weapons) + shooting_range_bonus(unit)
	if shoot_range > 0:
		shoot_range = int(effective_shoot_reach_in(float(shoot_range), target_unit))   # Aircraft + Shrouding
	var d2 := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target_unit))
	report["dist_in"] = d2
	report["shoot"] = shoot_range > 0
	report["can_shoot"] = shoot_range > 0 and d2 <= float(shoot_range) \
		and (_has_los(unit, target_unit) or (has_indirect_ranged(weapons) and indirect_ignores_los(unit, false)))
	# Post-move retarget for the strafing aircraft too (Bug 27/28): after the mandatory straight run its
	# decided target may be out of arc — fire on whatever it CAN now reach.
	if not bool(report["can_shoot"]) and shoot_range > 0 and best_shoot_target_now(unit, false) != null:
		report["can_shoot"] = true
	var casts := _plan_casts(unit, report)
	if not casts.is_empty():
		report["casts"] = casts
	_book_attack_claims(unit, report)
	return report


## Pick the aircraft's straight lane: candidate headings toward every living enemy centre plus a fixed
## compass fan; a heading is LEGAL when the whole straight move keeps every model of the aircraft on the
## table (the rulebook forbids shortening the mandatory move into an edge). Among legal headings the best
## expected post-move volley wins; with no shot anywhere, the endpoint furthest from the edges (keeps
## every next-turn lane open). Returns {dir, ev, why, legal}.
func _aircraft_heading(unit: GameUnit, centre: Vector3, move_in: float, weapons: Array) -> Dictionary:
	var half := _table_half_extents()
	var own_r := _deploy_footprint_radius(unit)
	var move_m := move_in * INCHES_TO_METERS
	var candidates: Array = []   # Vector2 headings, enemy-directed first (deterministic order)
	var enemies: Array = []
	if army_manager != null:
		for h in army_manager.get_game_units_for_player(human_slot):
			var hu := h as GameUnit
			if hu == null or hu.is_destroyed() or unit_in_reserve(hu):
				continue
			if hu.has_method("is_attached") and hu.is_attached():
				continue
			enemies.append(hu)
			var to_enemy := Vector2(unit_centre(hu).x - centre.x, unit_centre(hu).z - centre.z)
			if to_enemy.length() > 0.001:
				candidates.append(to_enemy.normalized())
	for i in range(AIRCRAFT_HEADINGS):
		candidates.append(Vector2.from_angle(TAU * float(i) / float(AIRCRAFT_HEADINGS)))
	var us := AiEv.ctx_for(unit, false, 0)
	var profiles := AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(weapons, 0.0)), unit)
	var best_dir := Vector2.ZERO
	var best_ev := -1.0
	var best_margin := -INF
	var legal := 0
	for c in candidates:
		var dir := c as Vector2
		var endpoint := centre + Vector3(dir.x, 0.0, dir.y) * move_m
		# Legality: the FULL straight move stays on the table (endpoint in bounds ⇒ the whole straight
		# segment is, by convexity), measured to the base's bounding radius like every bounds clamp.
		var lim_x := half.x - BOUNDS_MARGIN_M - own_r
		var lim_z := half.y - BOUNDS_MARGIN_M - own_r
		if absf(endpoint.x) > lim_x or absf(endpoint.z) > lim_z:
			continue
		legal += 1
		var ev := 0.0
		for e in enemies:
			var them := AiEv.ctx_for(e as GameUnit, majority_in_cover(e as GameUnit), 0, _held_now(e as GameUnit))
			var dist := MoveIntent.distance_inches(endpoint, unit_centre(e as GameUnit))
			var e_los: bool = not los_checker.is_valid() \
				or bool(los_checker.call(Vector3(endpoint.x, centre.y, endpoint.z), unit_centre(e as GameUnit)))
			if e_los:
				ev = maxf(ev, AiEv.shoot_ev(profiles, us, them, dist))
		var margin := minf(lim_x - absf(endpoint.x), lim_z - absf(endpoint.z))
		if ev > best_ev + 0.0001 or (absf(ev - best_ev) <= 0.0001 and margin > best_margin):
			best_ev = ev
			best_dir = dir
			best_margin = margin
	if best_dir == Vector2.ZERO:
		# Degenerate board (no legal full-length lane — impossible on a standard table): fly toward the
		# centre, the direction with the longest clear run; the bounds clamp keeps it on the table.
		best_dir = Vector2(-centre.x, -centre.z).normalized() if Vector2(centre.x, centre.z).length() > 0.001 else Vector2(0, 1)
		return {"dir": best_dir, "ev": 0.0, "why": "no legal full-length lane — inward fallback", "legal": 0}
	return {"dir": best_dir, "ev": maxf(best_ev, 0.0),
		"why": ("strafing run (best expected volley)" if best_ev > 0.0 else "no shot anywhere — keep lanes open"),
		"legal": legal}


## Execute the aircraft's straight move: every model shifts by the same delta — no planner, no spacing
## zones, no terrain gates, no dangerous tests (the rule ignores units and terrain while moving and
## stopping; only the actual model counts, bases block nothing). State is applied + broadcast like any
## AI move and the trails feed the same glide presentation.
func _aircraft_move(unit: GameUnit, dir: Vector2, move_in: float) -> void:
	var models := _moving_models(unit)
	var positions := _positions_of(models)
	if positions.is_empty():
		return
	var delta := Vector3(dir.x, 0.0, dir.y) * move_in * INCHES_TO_METERS
	# Defensive clamp only (the heading pick already guarantees the full length fits).
	delta = _clamp_delta_to_bounds(positions, delta)
	var new_positions: Array = []
	for p in positions:
		new_positions.append((p as Vector3) + delta)
	var trails: Array = []
	_fill_straight_trails(trails, positions, new_positions)
	_apply_model_positions(models, new_positions)
	last_move_budget_in = move_in
	last_flow_order = []
	var radii := _model_radius_map(models)
	last_move_paths = []
	for i in range(mini(models.size(), trails.size())):
		last_move_paths.append({"model": models[i], "path": trails[i],
			"radius_m": float(radii.get(models[i], SeparationChecker.DEFAULT_BASE_RADIUS_M))})
	var achieved_m := _achieved_m(positions, new_positions)
	# Straight move: every model shares the same delta, so centroid == per-model arc (schema-uniform keys).
	var rec_data := {"band_in": move_in, "budget_in": move_in,
		"arc_in": achieved_m / INCHES_TO_METERS, "achieved_in": achieved_m / INCHES_TO_METERS,
		"centroid_in": achieved_m / INCHES_TO_METERS, "dangerous_models": 0, "straight": true}
	for k in _move_extra:
		rec_data[k] = _move_extra[k]
	record_decision({"kind": "move", "unit": unit.get_name(),
		"rule": "%s Aircraft: mandatory straight move, ignores all units and terrain while moving and stopping" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "", "why": "aircraft lane", "data": rec_data})


## Final-round helpers (objective urgency): round data is injected by main (round_provider +
## game_rounds); without it the urgency never fires (sandbox play, headless tests).
func _current_round() -> int:
	return int(round_provider.call()) if round_provider.is_valid() else 0


## NML-1010 wave C gate (C9.2): the board exactly as the planner captures it before a pick
## (the capture call in the activation path), for the round-end referee record
## (AiActRecorder.round_end) — main takes it BEFORE the table's round-end referee runs.
func capture_board() -> Dictionary:
	return BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), majority_in_cover, _has_los,
		terrain_type_at, int(ai_slot))


## D14.0: THE end-of-game referee for every consumer (summary, arena result). The role missions
## (`escort`, `extract`) are decided on the board (BattleSim.role_winner needs the marker spots, the
## carriers, the attacker and the table); every other scoring id keeps BattleSim.mission_winner's
## arguments exactly as before. Returns "p1" / "p2" / "draw".
func end_verdict(owners: Array, alive1: int, alive2: int) -> String:
	if mission_scoring == "escort" or mission_scoring == "extract":
		var edge := 0
		for mk in mission_markers:
			if edge == 0:
				edge = int((mk as Dictionary).get("deploy_edge", 0))
		var table_in := _table_half_extents() * 2.0 / INCHES_TO_METERS
		var verdict := BattleSim.role_winner(mission_scoring, capture_board(), edge, table_in.x, table_in.y)
		if verdict != "":
			return verdict
	return BattleSim.mission_winner(mission_scoring, owners, mission_vp, mission_markers, alive1, alive2)


## The ONE mission-referee read the finale lesson verdict and the game summary share, so the two can
## never name different winners (NML-1048 was exactly that drift). A live controller's end_verdict is
## authoritative — it folds the role missions and the progressive VP ledger; only a room that never
## built a controller (plain MP/hotseat) falls back to BattleSim's pure referee. `controller` stays
## untyped so tests can pass a double. Returns "p1" / "p2" / "draw".
static func winner_side(controller, owners: Array, alive1: int, alive2: int) -> String:
	if controller != null:
		return controller.end_verdict(owners, alive1, alive2)
	return BattleSim.mission_winner(mission_scoring, owners, mission_vp, mission_markers, alive1, alive2)


func _is_final_round() -> bool:
	return game_rounds > 0 and _current_round() >= game_rounds


## Rounds still to play INCLUDING the current one (1 = final round); 99 without round data, so every
## rounds_left gate stays silent in sandbox/tests exactly like _is_final_round does.
func _rounds_left() -> int:
	if game_rounds <= 0 or not round_provider.is_valid():
		return 99
	return maxi(1, game_rounds - _current_round() + 1)


## This unit's expected shooting wounds against `target` at `dist_in` — the endgame-convergence
## "is this fight marginal?" probe (same stamped profiles + ctx the tie-break EV uses; pure read).
func _shoot_ev_now(unit: GameUnit, target: GameUnit, dist_in: float) -> float:
	if target == null:
		return 0.0
	var profiles := AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.profiles_in_range(_unit_weapons(unit), 0.0)), unit)
	if profiles.is_empty():
		return 0.0
	var us := AiEv.ctx_for(unit, majority_in_cover(unit), counter_models_of(unit))
	var them := AiEv.ctx_for(target, majority_in_cover(target), counter_models_of(target), _held_now(target))
	return AiEv.shoot_ev(profiles, us, them, dist_in)


# === Commander layer (Stage 3, Part B) ==============================================================

## The commander's decision for `unit` this activation: classify a weighted ROLE, and for a DRIVEN
## close-and-fight role return a PERSISTENT target (kept across rounds) in place of the momentary nearest,
## so a melee/monster keeps closing on ONE enemy instead of flip-chasing. Records the order (every unit is
## assigned — Killzone: no structural idle). Returns `default_target` unchanged when no difficulty is
## configured (null-AI — byte-identical) or when the role is not driven at this grade's scope.
func _commander_apply(unit: GameUnit, default_target: GameUnit) -> GameUnit:
	var diff := active_difficulty()
	if diff == null:
		return default_target
	var role := _commander_role(unit)
	var scope := _commander_scope(diff)
	var is_big: bool = _move_base_radius_m(_moving_models(unit)) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS
	# Driven = a close-combat role the commander steers with a standing target. FULL/BASIC drive every close
	# role; MINIMAL (rekrut) drives ONLY big monsters (the anti-idle floor) — small melee act locally, which
	# is rekrut's characteristic idle-prone weakness.
	var driven: bool = role == CmdRole.CLOSE_AND_FIGHT and (scope >= 1 or is_big)
	# The standing order KIND is fixed by the role (a unit's composition doesn't change round to round): a
	# driven close role holds a "close" order (a persistent target), a ranged line holds a "hold_fire" order
	# (re-validated as an action overlay in _act — _commander_ranged_hold). The others carry a role label.
	var kind := "local"
	if driven:
		kind = "close"
	elif role == CmdRole.RANGED_LINE:
		kind = "hold_fire"
	elif role == CmdRole.FLANK:
		kind = "flank"
	elif role == CmdRole.CASTER:
		kind = "caster"
	elif role == CmdRole.AIRCRAFT:
		kind = "aircraft"
	# Re-validate the STANDING order against last activation's (Stage 4 continue/abort). continuity ∈
	# {"issue","continue","abort"}; `since_round` carries the round the order KIND was first held so the
	# reasoning record can report multi-round persistence (how long the unit has kept the plan).
	var prev: Dictionary = commander_orders.get(unit.unit_id, {})
	var prev_kind: String = str(prev.get("kind", ""))
	var chosen := default_target
	var continuity := "issue"
	var why := "role assigned; acts on the local nearest target"
	if driven:
		var res := _commander_close_order(unit, default_target, prev)
		chosen = res["target"]
		continuity = str(res["continuity"])
		why = str(res["why"])
	elif prev_kind == kind:
		continuity = "continue"
		why = "%s role held" % _cmd_role_name(role)
	var round_now := _current_round()
	# since_round persists while the order KIND holds and was not aborted; otherwise it resets to now.
	var since: int = int(prev.get("since_round", round_now))
	if prev_kind != kind or continuity == "abort" or continuity == "issue":
		since = round_now
	var held: int = round_now - since + 1
	# `persisted` reports whether THIS order carried over from a prior round (re-validated + CONTINUED, held
	# for more than one round) — the truthful multi-round-persistence signal for the reasoning log. It is NOT
	# "the standing target differs from the momentary nearest" (an order that keeps closing on the SAME enemy
	# that is still the nearest has genuinely persisted, yet that enemy == default_target). Tied to continuity.
	var persisted: bool = continuity == "continue" and held > 1
	commander_orders[unit.unit_id] = {"role": role, "kind": kind,
		"target_id": (chosen.unit_id if chosen != null else ""),
		"round": round_now, "since_round": since, "driven": driven}
	record_decision({"kind": "commander", "unit": unit.get_name(),
		"rule": "Commander (%s): weighted role for EVERY unit; standing order re-validated each activation (Killzone continue/abort)" % diff.grade_name,
		"candidates": [], "chosen": _cmd_role_name(role) + ((" → " + chosen.get_name()) if (driven and chosen != null) else ""),
		"why": why, "data": {"grade": diff.grade_name, "scope": scope, "role": _cmd_role_name(role),
			"order": kind, "continuity": continuity, "since_round": since, "rounds_held": held,
			"driven": driven, "big_monster": is_big, "persisted": persisted}})
	return chosen if chosen != null else default_target


## Commander scope from the (previously dead) coordination knob: 2=FULL (kriegsherr/albtraum, coord ≥ 0.9),
## 1=BASIC (veteran, coord ≥ COORD_THRESHOLD), 0=MINIMAL (rekrut — only big monsters driven).
func _commander_scope(diff: SoloDifficulty) -> int:
	if diff.coordination >= COMMANDER_FULL_COORD:
		return 2
	if diff.coordination >= SoloDifficulty.COORD_THRESHOLD:
		return 1
	return 0


## Classify the unit's commander ROLE (research §3 role packages; Days-Gone pattern — a role slots onto the
## existing decision tree without rewriting it). Aircraft and casters are their own packages; a melee-only or
## MELEE-archetype unit closes-and-fights; a Fast ranged unit flanks; everything else holds the ranged line.
func _commander_role(unit: GameUnit) -> int:
	if is_aircraft(unit):
		return CmdRole.AIRCRAFT
	if _unit_has_caster(unit):
		return CmdRole.CASTER
	# NML-1041 (match 22.08.): the role reads the SURVIVING chain, not the printed
	# loadout — a squad whose every gunner had died kept "ranged line / hold_fire",
	# and its lone joined sword hero stood watch over corpses for two rounds. A
	# weapon with zero living bearers does not exist for classification; an empty
	# host defers to its living attached heroes.
	var weapons := _living_chain_weapons(unit)
	if AiShooting.profiles_in_range(weapons, 0.0).is_empty():
		return CmdRole.CLOSE_AND_FIGHT   # no LIVING ranged weapon → pure melee
	var ctx_unit := unit
	if unit.get_alive_count() <= 0 and unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h is GameUnit and (h as GameUnit).get_alive_count() > 0:
				ctx_unit = h
				break
	if AiEv.classify(weapons, AiEv.ctx_for(ctx_unit, false, 0)) == AiArchetype.Type.MELEE:
		return CmdRole.CLOSE_AND_FIGHT
	if unit.has_special_rule("Fast"):
		return CmdRole.FLANK
	return CmdRole.RANGED_LINE


## NML-1041: every chain member's weapons whose bearers still breathe. alive_bearers_of
## returns -1 for missing per-model loadout data — the weapon stays (missing data proves
## nothing, the volley scaler's discipline); 0 = affirmatively dead → dropped. Members
## with no living body contribute nothing.
func _living_chain_weapons(unit: GameUnit) -> Array:
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	var out: Array = []
	for mem in members:
		out.append_array(_living_member_weapons(mem as GameUnit))
	return out


## One chain member's weapons whose bearers still breathe (the per-member half of `_living_chain_weapons`).
func _living_member_weapons(gm: GameUnit) -> Array:
	var out: Array = []
	if gm == null or gm.get_alive_count() <= 0:
		return out
	for w in _unit_weapons(gm):
		var ow := w as OPRApiClient.OPRWeapon
		if ow == null:
			continue
		if alive_bearers_of(gm, ow.name) == 0:
			continue
		out.append(ow)
	return out


## G4R2 F-T-SLACK (EPOCH_73_V36): the reach the shooting gates read — the longest gun of the LIVING chain (host
## plus joined heroes), the list the volley itself fires (main._solo_all_weapons). Below 73 the host's own list.
## AIG-G2 R4 (EPOCH_73_V36): each member's gun carries that MEMBER's own range bonus (the pairing the volley fires),
## so a joined hero's own Increased Shooting Range lifts the gate for his gun and never for the host's.
func _gate_reach_in(unit: GameUnit) -> int:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return AiArchetype.max_range_inches(_unit_weapons(unit)) + shooting_range_bonus(unit)
	var best := 0
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	for mem in members:
		var own_in := AiArchetype.max_range_inches(_living_member_weapons(mem as GameUnit))
		if own_in > 0:
			best = maxi(best, own_in + shooting_range_bonus(mem as GameUnit))
	return best


## Rules-must-log (Hero): when ONLY a joined hero's gun puts `target` in reach — the unit's own guns stop short of
## the nearest-model gap — the battle log names the book rule. Silent below EPOCH_73_V36.
func _note_chain_reach(report: Dictionary, unit: GameUnit, target: GameUnit) -> void:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 or target == null:
		return
	var own_in := int(effective_shoot_reach_in(float(AiArchetype.max_range_inches(_unit_weapons(unit)) + shooting_range_bonus(unit)), target))
	var gap_in := shoot_reach_gap_in(unit, target, MoveIntent.distance_inches(unit_centre(unit), unit_centre(target)))
	if gap_in > float(own_in):
		_rule_note(report, "%s: Hero — the joined hero's gun reaches %s (%.1f\" away, the unit's own guns reach %d\")" % [
			unit.get_name(), target.get_name(), gap_in, own_in], true)


## The persistent close-and-fight standing order: keep the SAME enemy the unit was closing on (Killzone
## continue-task) while it is alive and on the table, so the monster stops flip-chasing the momentary
## nearest and can mount a MULTI-ROUND charge approach. Re-validated each activation. Returns
## {target, continuity, why}: continuity ∈ {"issue","continue","abort"}. Two legal aborts — the standing
## target died / left the table, or a NEARER enemy is now in charge range while the standing one is not (a
## certain charge THIS turn is the strictly better plan). The target selection is identical to Stage 3.
func _commander_close_order(unit: GameUnit, default_target: GameUnit, prev: Dictionary) -> Dictionary:
	var prev_id: String = str(prev.get("target_id", ""))
	if prev_id == "" or str(prev.get("kind", "")) != "close":
		return {"target": default_target, "continuity": "issue",
			"why": "issue standing close order — adopt an enemy and keep closing across rounds"}
	var pu := _unit_by_id(prev_id)
	if pu == null or pu.is_destroyed() or unit_in_reserve(pu) \
			or (pu.has_method("is_attached") and pu.is_attached()):
		return {"target": default_target, "continuity": "abort",
			"why": "abort standing close order: target gone — re-adopt the nearest enemy"}
	if default_target != null and default_target != pu:
		var bands: Dictionary = move_bands_for_unit(unit, movement_range)
		var rush: float = float(bands.get("charge", bands.get("rush", 12)))
		# #845 option (b): an enemy carrying the attackers-side Rapid Charge grant is in charge
		# range at the extended band (per-target, the same fold _act performs).
		var fresh_band := rush + rapid_charge_reach_bonus_in(unit, default_target)
		var standing_band := rush + rapid_charge_reach_bonus_in(unit, pu)
		if nearest_melee_gap_in(unit, default_target) <= melee_shroud_charge_in(fresh_band, default_target, _round_now()) \
				and nearest_melee_gap_in(unit, pu) > melee_shroud_charge_in(standing_band, pu, _round_now()):
			return {"target": default_target, "continuity": "abort",
				"why": "abort standing close order: a certain charge on a nearer enemy beats closing on the far one"}
	return {"target": pu, "continuity": "continue",
		"why": "continue standing close order — keep closing on one enemy across rounds"}


## The registry-gated Caster gate: "Caster(X)" OR the army-book "Caster Group" pool — the two forms
## GameUnit.is_caster() accepts. NML-1112: the lookup no longer prefix-matches, so the Group form has
## to be named here; before, a "Caster Group" unit (AoF goblin Shaman Circle) passed as plain "Caster".
static func _caster_rule_active(gu: GameUnit) -> bool:
	if gu == null:
		return false
	return RulesRegistry.unit_rule_active(gu, "Caster") \
		or RulesRegistry.unit_rule_active(gu, "Caster Group")


## Whether ANY member of the unit (itself or an attached hero) is a Caster — the caster role package.
func _unit_has_caster(unit: GameUnit) -> bool:
	if _caster_rule_active(unit):
		return true
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if _caster_rule_active(h):
				return true
	return false


## Look up a live GameUnit by its unit_id (any slot), or null — re-resolves a standing target each round.
func _unit_by_id(id: String) -> GameUnit:
	if army_manager == null or id == "":
		return null
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu != null and gu.unit_id == id:
			return gu
	return null


func _cmd_role_name(role: int) -> String:
	return CMD_ROLE_NAMES[role] if role >= 0 and role < CMD_ROLE_NAMES.size() else "?"


## LANE HOLD (battle log 2026-09-21): a ranged line does not CHASE a firing lane it cannot reach.
## The hold's abort let the tree rush shooters toward targets beyond even two full moves (56.3"
## away, dead by round 3 without firing once). Beyond shoot_range + 2 * rush the commander HOLDS
## instead; the abort-reposition path stays for reachable lanes. lane_hold = false: old behaviour.
static var lane_hold := true


static func lane_within_two_moves(enemy_dist: float, shoot_range: float, rush_in: float) -> bool:
	return enemy_dist <= shoot_range + 2.0 * rush_in


## RANGED-LINE standing order (Stage 4, Part B — preserve firepower): a shooter's order is to HOLD a firing
## position with LOS + range, NOT be dragged into an objective run that costs its shot (the Stage-3 firepower
## dip: the commander pulled units toward combat/objectives and shooters fired less). When the unit's role is
## the ranged line, it ALREADY has a clean shot from where it stands, and the tree would walk it TOWARD a
## marker it cannot seize this move (a pure loss — drops the shot, gains no objective), keep the shot instead.
## Persistent + re-validated (Killzone continue/abort): CONTINUE while the shot holds; ABORT when no target is
## in range/LOS (→ reposition via the tree) so the shooter is never frozen out of a firing lane. Difficulty:
## FULL (kriegsherr/albtraum) holds whenever the marker is not seizable with THIS move (not obj_in_advance);
## BASIC (veteran) holds only when it is out of even a Rush (not obj_in_rush) — weaker discipline; NONE
## (rekrut) never. Never overrides a CHARGE (melee-connects stays) and NEVER touches the FINAL round (markers
## are all that scores then — decisiveness/urgency win). Empty return ⇒ no override (null-AI: diff==null).
## Returns {} to leave the plan, or {"why": ...} to force HOLD + shoot toward the enemy.
func _commander_ranged_hold(unit: GameUnit, target: GameUnit, weapons: Array, action: int,
		toward: int, shoot_range: float, enemy_dist: float, ctx: Dictionary, diff: SoloDifficulty,
		rush_in: float) -> Dictionary:
	if diff == null or target == null:
		return {}
	if _commander_role(unit) != CmdRole.RANGED_LINE:
		return {}
	# NML-210: a unit the ROUND PLANNER sent to a marker is never frozen by the hold — the plan
	# already priced the volley trade (feasible arrival beats it), and freezing a promised runner
	# would rebuild the baseline's 82%-short pathology overlay by overlay.
	var plan_task: Dictionary = _plan_for_round().get(unit.unit_id, {}) if active_difficulty() != null else {}
	if str(plan_task.get("kind", "")) == "seize":
		return {}
	var tier := diff.persistence_tier()
	if tier <= 0:
		return {}
	# The final round is objective-decisive — never freeze a shooter out of a reachable marker there.
	if _is_final_round():
		return {}
	# Only intervene on a non-charge MOVE: pulled toward an objective, or (NML-210) walking INTO an
	# enemy it can already shoot from here — the round planner's "fight" units carry no objective,
	# and without this the tree traded 6" of stand-off for nothing (the ranged line holds instead).
	if not (action == AiDecision.Action.RUSH or action == AiDecision.Action.ADVANCE):
		return {}
	if toward != AiDecision.Toward.OBJECTIVE and toward != AiDecision.Toward.ENEMY:
		return {}
	var prev: Dictionary = commander_orders.get(unit.unit_id, {})
	var since: int = int(prev.get("since_round", _current_round()))
	var held: int = _current_round() - since + 1
	# Does the unit have a REAL shot from HERE right now (range + LOS, or Indirect waives LOS)?
	var has_shot: bool = shoot_range > 0.0 and enemy_dist <= shoot_range \
			and (_has_los(unit, target) or (has_indirect_ranged(weapons) and indirect_ignores_los(unit)))
	if not has_shot:
		# LANE HOLD (battle log 2026-09-21): no target in range/LOS AND none within even two full
		# rushes — walking toward a firing lane we cannot reach is pure exposure (the line rushed
		# 9" toward snipers 56.3" out and died by round 3 without a single shot). HOLD instead;
		# the tree's rush never starts. lane_hold = false keeps today's abort byte-identical.
		if lane_hold and not lane_within_two_moves(enemy_dist, shoot_range, rush_in):
			record_decision({"kind": "commander", "unit": unit.get_name(),
				"rule": "Ranged-line standing order re-validated: hold a firing position with LOS + range",
				"candidates": [], "chosen": "hold — no firing lane within two moves",
				"why": "hold position: the nearest target is beyond range even after two rushes — walking there only exposes the line",
				"data": {"grade": diff.grade_name, "order": "hold_fire", "continuity": "hold_no_lane",
					"enemy_dist_in": enemy_dist, "shoot_range_in": shoot_range, "rush_in": rush_in}})
			return {"why": "commander hold — no firing lane within two moves"}
		# Abort the hold-fire order for this activation: no target in range/LOS → let the tree reposition.
		record_decision({"kind": "commander", "unit": unit.get_name(),
			"rule": "Ranged-line standing order re-validated: hold a firing position with LOS + range",
			"candidates": [], "chosen": "abort hold — reposition",
			"why": "abort hold-fire: no target in range and line of sight — reposition to a firing lane",
			"data": {"grade": diff.grade_name, "order": "hold_fire", "continuity": "abort",
				"rounds_held": held, "has_shot": false}})
		return {}
	# The unit has a clean shot but is being walked at a marker. Is that marker seizable with THIS move? If so,
	# grabbing it scores (and the objective firing anchor keeps the shot) — let it go, decisiveness wins. Only
	# when the marker is NOT reachable this move is the walk a pure firepower loss → hold the shot.
	var marker_reachable: bool = bool(ctx.get("obj_in_advance", false)) if tier >= 2 else bool(ctx.get("obj_in_rush", false))
	if marker_reachable:
		return {}
	# ENDGAME CONVERGENCE (albtraum v2 — mirror-ladder draw diagnosis, seed 17005): the FULL-tier hold froze
	# exactly the spare shooters 11-14" from still-neutral markers in the second-to-last round; the caller's
	# reachability gate already proved the marker is reachable within the REMAINING rounds, and only held
	# markers score. From the second-to-last round the trip outranks the clean shot — release the hold.
	if diff.converges_endgame() and _rounds_left() <= 2:
		record_decision({"kind": "commander", "unit": unit.get_name(),
			"rule": "Endgame convergence (NACHTMAHR): last two rounds — a remaining-rounds-reachable unheld marker outranks the clean shot",
			"candidates": [], "chosen": "release hold — start the marker trip",
			"why": "endgame convergence releases hold-fire",
			"data": {"grade": diff.grade_name, "order": "hold_fire", "rounds_left": _rounds_left()}})
		return {}
	var continuity: String = "continue" if str(prev.get("kind", "")) == "hold_fire" and held > 1 else "issue"
	record_decision({"kind": "commander", "unit": unit.get_name(),
		"rule": "Ranged-line standing order: hold a firing position with LOS + range — don't drop a clean shot to chase an out-of-reach marker",
		"candidates": [], "chosen": "hold and shoot",
		"why": "commander hold-and-shoot: keep the clear shot rather than walk at a marker out of reach this turn",
		"data": {"grade": diff.grade_name, "order": "hold_fire", "continuity": continuity,
			"since_round": since, "rounds_held": held, "tier": tier, "target": target.get_name()}})
	return {"why": "commander hold-and-shoot standing order — keep the clean shot"}


## Bug 22 (GF v3.5.1 p.11, wording verified): "if ANY model in a unit moves in or through difficult
## terrain at any point of its move, then ALL models may not move more than 6"" — a charge needing
## more than the cap whose EVERY corridor to the target crosses difficult terrain cannot reach.
## Probes the straight corridor plus two ±4" dogleg corridors; any difficult-free corridor keeps the
## charge available (the planner then routes around). Strider/Flying ignore difficult (p.13).
func _charge_capped_by_difficult(unit: GameUnit, from: Vector3, to: Vector3, gap_in: float) -> bool:
	if gap_in <= DIFFICULT_MOVE_CAP_IN or gap_in == INF:
		return false
	if unit.has_special_rule("Strider") or unit.has_special_rule("Flying"):
		return false
	# Edge-aware probes (2026-07-22 gate refinement): since the cap trigger keys on the BASE EDGE,
	# the declaration gate must probe with the same radius — a corridor whose centre line is clear
	# but whose base-width grazes difficult ground WILL be capped, so the tree must not call the
	# charge available (the honest falls-short from the field validation, seed 21002 R2).
	var probe_r := _move_base_radius_m(_moving_models(unit))
	return _corridor_forced_through(from, charge_probe_end(from, to, gap_in), TerrainRules.PathCheck.DIFFICULT, probe_r)


## G4-T8 (EPOCH_73_V36): the far end of the cap gate corridor is the CONTACT point (gap_in along the line from
## `from` toward `to`), not the target centre: forest under the target own base is no part of the charger leg.
## Below 73, and when the target is nearer than the gap, the centre stands. Twins: BattleSim.charge_illegal_plain,
## core gate::charge_illegal_tuned.
static func charge_probe_end(from: Vector3, to: Vector3, gap_in: float) -> Vector3:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return to
	var dist := Vector2(to.x - from.x, to.z - from.z).length()
	var reach := gap_in * INCHES_TO_METERS
	return to if dist <= reach else from.lerp(to, reach / dist)


## Shared corridor probe (#316 extraction — the difficult cap's exact geometry): the straight
## line AND both 4"-offset detours cross `check` terrain -> the move cannot skirt it.
func _corridor_forced_through(from: Vector3, to: Vector3, check: int, probe_r: float) -> bool:
	if not _path_crosses_terrain(from, to, check, probe_r):
		return false
	var dirv := Vector2(to.x - from.x, to.z - from.z)
	if dirv.length() < 0.001:
		return false
	var perp := Vector2(-dirv.y, dirv.x).normalized()
	var mid := (from + to) * 0.5
	for side in [1.0, -1.0]:
		var off := perp * (4.0 * INCHES_TO_METERS) * float(side)
		var m2 := Vector3(mid.x + off.x, mid.y, mid.z + off.y)
		if not _path_crosses_terrain(from, m2, check, probe_r) \
				and not _path_crosses_terrain(m2, to, check, probe_r):
			return false
	return true


## #316: refuse a charge whose EVERY corridor crosses DANGEROUS ground when the expected
## toll matches or beats the charge's own expected value — walking in would be a net gift.
## Toll (p.12, Bug 23 weighting): one die per wound of every crossing model, a 1 wounds ->
## expected toll = dice/6, in the SAME expected-wounds currency charge_score speaks. Only
## Flying ignores Dangerous (Strider does not — GF/AoF v3.5.1 p.13/p.14). Pure reads;
## returns {refused, toll, cev} so the caller can log honest numbers.
func charge_dangerous_toll(unit: GameUnit, target_unit: GameUnit, from: Vector3, to: Vector3) -> Dictionary:
	var out := {"refused": false, "toll": 0.0, "cev": 0.0}
	if unit == null or target_unit == null or unit.has_special_rule("Flying"):
		return out
	var models := _moving_models(unit)
	var probe_r := _move_base_radius_m(models)
	if not _corridor_forced_through(from, to, TerrainRules.PathCheck.DANGEROUS, probe_r):
		return out
	var dice := 0
	for m in models:
		dice += maxi(1, int((m as ModelInstance).wounds_max))
	# UX-21 (EPOCH_73_V36, rules 3.6): the whole joined unit tests once, for the wounds it has left.
	if dice > 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		dice = OPRArmyManager.dangerous_dice_for(unit)
	out["toll"] = float(dice) / 6.0
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target_unit, majority_in_cover(target_unit), counter_models_of(target_unit))
	var our_melee: Array = AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.melee_profiles(_unit_weapons(unit))), unit)
	var their_melee: Array = AiEv.stamp_sergeant(
		filter_limited(target_unit, AiShooting.melee_profiles(_unit_weapons(target_unit))), target_unit)
	out["cev"] = AiEv.charge_score(our_melee, us, their_melee, them, nearest_melee_gap_in(unit, target_unit))
	out["refused"] = float(out["toll"]) >= float(out["cev"])
	return out


## CHEAP boxed-in probe (stub-fix runtime guard): is there open lateral room the sidestep sweep could
## actually use? Samples 8 compass points at half-reach around the unit anchor and asks whether any is
## clear of every OTHER unit's model bases (point-distance only, no planning). True = worth the sweep;
## false = the unit is walled in, accept the stub. Own-unit models are ignored (they move WITH it).
func _has_lateral_room(unit: GameUnit, models: Array, positions: Array, reach_in: float) -> bool:
	if is_traversal(unit) or flies_through_units(unit):
		return true   # Traversal / Flying move through other units' bases — the sweep is never boxed in by them
	var anchor := MoveIntent.anchor_of(positions)
	var probe: float = reach_in * 0.5 * INCHES_TO_METERS
	var own_r := _move_base_radius_m(models)
	# Collect other units' live model centres once (cheap; centres only).
	var others: Array = []
	for pid in [human_slot, ai_slot]:
		for u in army_manager.get_game_units_for_player(pid):
			var gu := u as GameUnit
			if gu == null or gu == unit:
				continue
			if gu.has_method("is_attached") and gu.is_attached():
				continue
			for m in gu.get_alive_models():
				var node := (m as ModelInstance).node
				if node != null and is_instance_valid(node):
					others.append(Vector2(node.global_position.x, node.global_position.z))
	for k in range(8):
		var ang := TAU * float(k) / 8.0
		var p := Vector2(anchor.x + cos(ang) * probe, anchor.z + sin(ang) * probe)
		var clear := true
		for o in others:
			if (p - o).length() < own_r + LANE_CLEAR_MARGIN_IN * INCHES_TO_METERS * 0.5:
				clear = false
				break
		if clear:
			return true
	return false


## Nearest alive-model distance (inches) from `unit` to a world position.
func _nearest_model_gap_to_in(unit: GameUnit, pos: Vector3) -> float:
	var best := INF
	for p in alive_positions(unit):
		best = minf(best, MoveIntent.distance_inches(p as Vector3, pos))
	return best


## OBJECTIVE FIRING ANCHOR: a stop INSIDE the marker's seize ring (2" of 3" — a measuring margin) that
## keeps range + LOS to `target`. Candidates: the marker centre plus 8 ring bearings; each must be on
## the table, out of impassable rest terrain, clear of other units' spacing zones, within
## `range_in − KITE_RANGE_MARGIN_IN` of the target and sighted. The nearest-travel candidate wins
## (deterministic bearing order breaks ties). NO_OBJECTIVE when nothing qualifies (keep the centre).
func _objective_fire_anchor(unit: GameUnit, target: GameUnit, obj_pos: Vector3, range_in: float) -> Vector3:
	if target == null or range_in <= 0.0:
		return NO_OBJECTIVE
	var centre := unit_centre(unit)
	var tcentre := unit_centre(target)
	var own_r := _deploy_footprint_radius(unit)
	var zones := _spacing_zones_world(unit, own_r, null)
	var ring_m: float = (OBJECTIVE_CONTROL_IN - 1.0) * INCHES_TO_METERS   # 2" of the 3" seize bubble
	var candidates: Array = [obj_pos]
	for i in range(8):
		var ang := TAU * float(i) / 8.0
		candidates.append(obj_pos + Vector3(cos(ang), 0.0, sin(ang)) * ring_m)
	var best := NO_OBJECTIVE
	var best_travel := INF
	for c in candidates:
		var anchor := c as Vector3
		if _clamp_to_bounds(anchor).distance_to(anchor) > 0.0005:
			continue
		if _world_forbidden(anchor, own_r):
			continue
		var blocked := false
		var a2 := Vector2(anchor.x, anchor.z)
		for z in zones:
			if ((z as Dictionary)["c"] as Vector2).distance_to(a2) < float((z as Dictionary)["r"]):
				blocked = true
				break
		if blocked:
			continue
		if MoveIntent.distance_inches(anchor, tcentre) > range_in - KITE_RANGE_MARGIN_IN:
			continue
		if los_checker.is_valid() and not bool(los_checker.call(anchor, tcentre)):
			continue
		var travel := MoveIntent.distance_inches(centre, anchor)
		if travel < best_travel - 0.001:
			best_travel = travel
			best = anchor
	return best


## FLANK ANCHOR search (fast-unit doctrine): stand-off points on a ring just inside max weapon range
## around the target, at bearings fanned off the straight approach line — each must be ON the table,
## outside impassable rest terrain, clear of every other unit's spacing zone, and have line of sight to
## the target. Scored by the shared volley EV at ring distance, discounted when only reachable as an
## approach run, plus a small bonus per degree of flank offset (the doctrine's tie-break). Returns
## {found, goal, within_advance, angle_deg, dist_in, ring_in, ev} or {found: false}.
func _flank_goal(unit: GameUnit, target: GameUnit, range_in: float, advance_in: float) -> Dictionary:
	var none := {"found": false}
	if range_in <= 0.0 or target == null:
		return none
	var centre := unit_centre(unit)
	var tcentre := unit_centre(target)
	var approach := Vector2(centre.x - tcentre.x, centre.z - tcentre.z)   # target → us
	if approach.length() < 0.001:
		return none
	var profiles := AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(_unit_weapons(unit), 0.0)), unit)
	if profiles.is_empty():
		return none
	var ring_in: float = maxf(range_in - FLANK_RANGE_SLACK_IN, minf(range_in, 6.0))
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target, majority_in_cover(target), counter_models_of(target), _held_now(target))
	var ring_ev := AiEv.shoot_ev(profiles, us, them, ring_in + target_range_penalty_in(target))
	if ring_ev <= 0.0:
		return none
	var base_ang := approach.angle()
	var own_r := _deploy_footprint_radius(unit)
	var zones := _spacing_zones_world(unit, own_r, null)
	var t2 := Vector2(tcentre.x, tcentre.z)
	var best := none
	var best_score := 0.0
	for mag in FLANK_ANGLES:
		var sides: Array = [1.0] if is_zero_approx(float(mag)) else [1.0, -1.0]
		for side in sides:
			var ang := base_ang + deg_to_rad(float(mag) * float(side))
			var p2 := t2 + Vector2.from_angle(ang) * (ring_in * INCHES_TO_METERS)
			var anchor := Vector3(p2.x, centre.y, p2.y)
			if _clamp_to_bounds(anchor).distance_to(anchor) > 0.0005:
				continue   # off the table
			if _world_forbidden(anchor, own_r):
				continue   # would rest in impassable terrain
			var blocked := false
			for z in zones:
				if ((z as Dictionary)["c"] as Vector2).distance_to(p2) < float((z as Dictionary)["r"]):
					blocked = true
					break
			if blocked:
				continue   # inside another unit's 1" spacing zone — not a legal rest spot
			if los_checker.is_valid() and not bool(los_checker.call(anchor, tcentre)):
				continue   # no line of sight from the anchor — pointless as a firing position
			var dist_to := MoveIntent.distance_inches(centre, anchor)
			var reach_now := dist_to <= advance_in
			var score := ring_ev * (1.0 if reach_now else 0.5) \
				+ ring_ev * FLANK_EV_BONUS_PER_90 * (float(mag) / 90.0)
			if score > best_score + 0.0001:
				best_score = score
				best = {"found": true, "goal": anchor, "within_advance": reach_now,
					"angle_deg": float(mag) * float(side), "dist_in": dist_to, "ring_in": ring_in, "ev": ring_ev}
	return best


# ===== AI plausibility stage 1 — the dedicated POSITION SOLVER adapter (AiPosition) =====

## Whether the joint move×target position pipeline is live for THIS activation: only when a difficulty is
## configured (arena / a graded human-vs-AI solo game) AND the geometry callables are wired. The default
## null-AI path never enters here, so it stays byte-identical (§ the
## opts-pattern discipline). Headless unit tests without injected LOS also fall through untouched.
func _position_solver_active() -> bool:
	return active_difficulty() != null and (los_checker.is_valid() or unit_los_checker.is_valid())


## Whether THIS activation routes through the 1-ply mission planner (NML-995, plan D6). Only the
## PLANNER_V0 preset sets the flag — null-AI and NACHTMAHR never enter (the
## check is the only new code on their paths, so they stay byte-identical).
func _planner_active() -> bool:
	var diff := active_difficulty()
	return diff != null and diff.planner


## PLANNER_V0 unit pick (NML-995): plan() ranges over the WHOLE eligible pool at
## once — everything of ours outside the pool is marked activated on the captured
## copy, so the winning (unit, action) pair decides who activates next instead of
## the tree's seeded section draw. null → the caller keeps its draw untouched.
func _planner_pick_unit(pool: Array) -> GameUnit:
	var diff := active_difficulty()
	AiMissionEval.fit_mode = diff != null and diff.eval_fit   # E4: leaf choice per preset
	AiPlanner.playout_search = diff != null and diff.playout_search   # S-wave: per preset
	# NML-1073 M5 BUG-3: the joined-hero fold is a PER-SEAT knob, so it is stamped here, per
	# pick, exactly like the line above. env NML_HERO_FOLD=1 pins it on for headless runs.
	BattleSim.hero_fold = diff != null and diff.hero_fold
	AiMissionEval.eval_variant = _eval_variant_for(diff)
	_apply_aifix(diff)
	# Net-guided playouts (research gate NML_PLAYOUT_NET=1): the loaded clone
	# steers every imagined activation; OFF or no net = byte-identical heuristics.
	# NML_PLAYOUT_NET_P<slot> overrides per seat (improvement-operator pattern,
	# like NML_CLONE_SEARCH_P<slot>) so one process can duel guided vs heuristic.
	AiPlanner.playout_net = AiClone.net_for(int(ai_slot)) \
		if _playout_net_gate() else {}
	# D-wave: seat-aware depth — opener when OUR side made this round's first
	# activation (or nobody acted yet, i.e. we are about to open it).
	AiPlanner.opener_seat = int(_round_first_slot.get(_current_round(), ai_slot)) == int(ai_slot)
	var _ph_cap := 0
	if act_wall_enabled():
		_ph_cap = _phase_enter()
	var _prof_cap_t0 := BattleSim.prof_t0()
	var state := BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), majority_in_cover, _has_los,
		terrain_type_at, int(ai_slot))
	BattleSim.prof_mark("capture", _prof_cap_t0)
	if act_wall_enabled():
		_phase_mark("capture", _ph_cap)
	state["charge_illegal"] = charge_candidate_illegal   # head wave 1: menu-side rule gates
	state["los_at"] = los_checker   # review find: playout tuples need the trained sight feature
	var me: int = int((pool[0] as GameUnit).unit_properties.get("player_id", 0))
	for k in state["units"]:
		var su: Dictionary = state["units"][k]
		if int(su["player"]) == me and not pool.has(su["unit"]):
			su["activated"] = true
	# NML-1073 M2-0a: env NML_ACT_DUMP=<dir> records this activation's FULL
	# input + the pick it returns (acts.jsonl) — the Rust port's per-
	# activation contract. Unset (default) = begin() returns {} and finish()
	# no-ops: byte-identical pick either way.
	var act_rec := AiActRecorder.begin(state, me, pool, terrain_type_at)
	var pick := {}
	var seam_leaf := {}
	# NML-1072: ONE timer around the whole decision — the search seam (Rust,
	# _core_plan) or the GDScript fallback, whichever ran — so the split reads
	# "search total" regardless of NML_CORE.
	var _prof_srch_t0 := BattleSim.prof_t0()
	# NML-1073 M2-5: the SEARCH SEAM. With NML_CORE=1 AND the GDExtension loaded
	# (BattleSim.core_enabled(), R1+R2) this activation is decided by the Rust
	# core instead of the loop below; a DECLINE (net playout, fitted eval, an
	# unported branch) falls straight through to the GDScript search, unchanged.
	if not bool(pick.get("used", false)) and BattleSim.core_enabled():
		var _ph_core := 0
		if act_wall_enabled():
			_ph_core = _phase_enter()
		var seam := _core_plan(state, me)
		if act_wall_enabled():
			_phase_mark("core", _ph_core)
		if bool(seam.get("used", false)):
			seam_leaf = seam.get("leaf", {})
			seam.erase("leaf")
			pick = seam
	if not bool(pick.get("used", false)):
		var _ph_gd := 0
		if act_wall_enabled():
			_ph_gd = _phase_enter()
		pick = AiPlanner.plan_with_rollout(state, me)
		note_plan("rollout:used" if bool(pick.get("used", false)) else "rollout:unused")
		if act_wall_enabled():
			_phase_mark("gdsearch", _ph_gd)
	BattleSim.prof_mark("search", _prof_srch_t0)
	AiActRecorder.finish(act_rec, pick)
	if pick.has("brain"):
		record_decision({"kind": "brain", "unit": "", "rule": "developer leaf evaluator",
			"candidates": [], "chosen": "", "why": "Rust search consumed leaf values",
			"data": pick["brain"]})
	if not act_rec.is_empty():
		_act_line_seq = _move_act_seq   # this activation already has its FULL line
	if not bool(pick.get("used", false)):
		return null
	var chosen: GameUnit = (state["units"][pick["unit_key"]] as Dictionary)["unit"]
	# R3: the rollout decided unit AND action together — cache the intent so
	# _solve_planner executes it instead of re-deriving 1-ply (which would
	# undo the tempo choice). Target keys resolve to refs NOW, at pick time.
	var act: Dictionary = pick["action"]
	var victim_key := str(act.get("charge", act.get("shoot", "")))
	_planner_intent = {"unit": chosen, "round": _current_round(), "action": act,
		"target": (state["units"][victim_key] as Dictionary)["unit"] \
			if victim_key != "" and state["units"].has(victim_key) else null,
		"why": str(pick["intent"]), "expectation": pick["expectation"]}
	# the position-feature vector is computed only for a consumer (see _pick_features_wanted).
	var want_features := _pick_features_wanted()
	var pick_features: Dictionary = AiMissionEval.features(_with_reserves(state), me,
		BattleSim.reply_threat(state, me), true) if want_features else {}
	var pick_data := {"kept_back": int(pick.get("waits", 0)),
		# Distillation v2: the planner's OWN win estimate for THIS position
		# (expectation.before) — the per-position teacher value the round-
		# coarse planner_calib join cannot provide.
		"value": float((pick.get("expectation", {}) as Dictionary).get("before", -1.0))}
	if want_features:
		# E1 (eval-tuning wave): the position's raw feature vector — the
		# arena logs the first per (side, round) as offline-fit input.
		# Feature wave: stamp off-table reserves so the deploy state is a
		# visible signal (the rollout itself never changes it).
		pick_data["features"] = pick_features
	record_decision({"kind": "planner", "unit": chosen.get_name(),
		"rule": "PLANNER_V0 unit pick (NML-995): the round is played out for the best openers; the strongest end-of-round position activates first",
		"candidates": [], "chosen": "activates next", "why": str(pick["intent"]), "data": pick_data})
	# Leaf row (glasses v4): the winning candidate's horizon-end state — the
	# distribution the leaf eval actually judges. Same record kind, flagged.
	# NML-1073 M2-0b: TAKE it — the leaf is a live state (GameUnit refs, this
	# controller's charge_illegal/los_at Callables) and must not stay parked in
	# a script static, where process teardown frees it after its bound objects
	# are already gone (measured: heap corruption, exit 134).
	# M2-5: the seam's leaf comes back as a plain dictionary and is re-hydrated
	# above; the GDScript search parks its own in a script static. Whichever
	# search ran, the record below is computed from the SAME live leaf state.
	var leaf: Dictionary = seam_leaf if not seam_leaf.is_empty() else AiPlanner.take_last_leaf()
	if want_features and not leaf.is_empty():
		record_decision({"kind": "planner", "unit": chosen.get_name(),
			"rule": "leaf row: winning candidate's horizon-end position (training data)",
			"candidates": [], "chosen": "", "why": "leaf",
			"data": {"leaf": true,
				"features": AiMissionEval.features(_with_reserves(leaf), me,
					BattleSim.reply_threat(leaf, me), true)}})
	return chosen


## === NML-1073 M2-5: the SEARCH SEAM ==========================================
## One live NmlCore node per controller, one game header per game, one call per
## activation. Every input is built by the SAME helper the act recorder uses, so
## the corpus the parity gate replays and the dictionary the live game hands over
## are one shape, not two.
var _core_node: Object = null
var _core_header_done := false
var _core_terrain_sig := 0                # hash of the table board last handed to the core (the header's, or a refresh)
var _core_declines := {}                  # reason -> already warned (once per game)
var _core_calls := 0
var _core_us_total := 0
var _core_us_max := 0
var _core_statics_builds := 0     # M2-5b: profile-closure rebuilds seen so far
var shipped_brain_sha := ""       # ship path 22.09.: sha256 of the packed brain the node accepted, "" = none
## S4 wait-time instrument: NML_ACT_WALL=1 prints one "[ACT_WALL] <driver> r<round> p<side> us=<n>"
## line per activation around activate_next_ai_unit() in both drivers (interactive + harness).
static var _act_wall := -1
static func act_wall_enabled() -> bool:
	if _act_wall < 0:
		_act_wall = 1 if OS.get_environment("NML_ACT_WALL") == "1" else 0
	return _act_wall == 1
## PHASE instrument — behind the SAME NML_ACT_WALL switch as the [ACT_WALL] line above. One
## "[ACT_PHASE] r<round> p<side> total_us=<n> select=<us> act=<us> book=<us> other=<us>
## plan=<us> core=<us> gdsearch=<us> capture=<us> move=<us>" line per activation. select/act/book are
## the three DISJOINT top-level stretches (they sum with other to total); plan/core/gdsearch/capture/
## move are NESTED probes inside those stretches (they may overlap) and exist to localise the tail.
## Switch off = every probe call is skipped: no allocation, no print, byte-identical output.
var _phase_us := {}
var _phase_t0 := 0

func _phase_begin() -> void:
	_phase_us = {}
	_phase_t0 = Time.get_ticks_usec()

func _phase_mark(name: String, t0: int) -> void:
	_phase_us[name] = int(_phase_us.get(name, 0)) + (Time.get_ticks_usec() - t0)

func _phase_enter() -> int:
	return Time.get_ticks_usec()

func _phase_print() -> void:
	var total := Time.get_ticks_usec() - _phase_t0
	var parts: Array = []
	for k in ["select", "act", "book"]:
		parts.append("%s=%d" % [k, int(_phase_us.get(k, 0))])
	parts.append("other=%d" % maxi(total - int(_phase_us.get("select", 0)) \
		- int(_phase_us.get("act", 0)) - int(_phase_us.get("book", 0)), 0))
	for k in ["plan", "core", "gdsearch", "capture", "move"]:
		parts.append("%s=%d" % [k, int(_phase_us.get(k, 0))])
	print("[ACT_PHASE] r%d p%d total_us=%d %s" % [_current_round(), ai_slot, total, " ".join(parts)])
## SHADOW MENU (22.09., second opinion: Δ = p·g): a SECOND core node whose header carries the menu
## knobs named in NML_SHADOW_MENU (comma list of `menu_holders`/`menu_wide` to set TRUE, every other
## menu knob FALSE; "off" = both false) plans the SAME activation after the live node. The first
## activation per game where the two picks differ is recorded once ("shadow_first"), every
## divergence counts ("shadow") — so a result file yields p, the share of games the switch touched,
## and the diverging activations are the branching-diagnostics corpus. Measurement only: the shadow
## pick is never executed. Empty env = no shadow node, byte-identical.
var _shadow_node: Object = null
var _shadow_header_done := false
var _shadow_first_seen := {}      # side -> true once the first divergence of that side is recorded
var _shadow_env := -1             # -1 unread, 0 off, 1 on


## The ONE live NmlCore node per controller — the search seam (M2-5) and the
## move seam (M4-6a) share it: one instantiation, one repo root, one A/B pair.
## null = the class is absent or would not instantiate (warned once).
func _core_node_ready() -> Object:
	if _core_node == null:
		_core_node = ClassDB.instantiate("NmlCore")
		if _core_node == null:
			_core_warn_once("NmlCore could not be instantiated")
			return null
		# CoreAssets: res:// in the editor, the staged user:// copy in an export — the
		# core reads its rules with std::fs and a PCK is not a directory (rule-blind
		# search otherwise, with no error at all).
		_core_node.set_repo_root(CoreAssets.root())
		_core_node.set_seams(BattleSim.spacing_enabled(), BattleSim.cast_phase_enabled())
		# The shipped brain travels as bytes; a node built without the evaluator answers false.
		var brain := "res://" + CoreAssets.FILES[CoreAssets.FILES.size() - 2]
		if _core_node.has_method("set_brain_onnx") and FileAccess.file_exists(brain):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(brain.get_basename() + ".json"))
			var meta: Dictionary = parsed if parsed is Dictionary else {}
			if bool(_core_node.set_brain_onnx(FileAccess.get_file_as_bytes(brain), str(meta.get("sha256", "")))):
				shipped_brain_sha = str(meta.get("sha256", ""))
			else:
				_core_warn_once("shipped brain refused: " + str(_core_node.last_error()))
	return _core_node


## The hand-leaf arm for this pick: the preset's `eval_variant` only while NO brain is wired (the net was
## calibrated on arm 0, D100). env NML_EVAL_VARIANT=<n> overrides it — the net-enabled A/B's arm switch.
func _eval_variant_for(diff: SoloDifficulty) -> int:
	var forced := OS.get_environment("NML_EVAL_VARIANT")
	if forced != "":
		return int(forced)
	var v := diff.eval_variant if diff != null and not shipped_brain_ready() else 0
	if _aifix_on(diff) and (v == 3 or shipped_brain_ready()):
		return 4   # A3 (score.rs score_hand_vp_hold): composes with 3 on the hand planner; the brain takes it directly (T2a ran 4 over the arm-0 net)
	return v


## aifix_all for this pick: the preset's `aifix` bundle, with or without the brain (measured NOT_WORSE on the hand
## planner (#1631) and on the shipped Erlkoenig (T2a 08.10.2026)). env NML_AIFIX=0/1 forces it either way (the A/B's arm switch).
func _aifix_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_AIFIX")
	if forced != "":
		return forced == "1"
	return diff != null and diff.aifix


## Shipped-brain header knobs for this pick: the preset's `brain_knobs` flag AND the brain wired for this game.
## env NML_BRAIN_KNOBS=0/1 forces it either way (the A/B's arm switch).
func _brain_knobs_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_BRAIN_KNOBS")
	if forced != "":
		return forced == "1"
	return diff != null and diff.brain_knobs and shipped_brain_ready()


## Search leaf_opener_only: the preset's `leaf_opener` flag AND the brain wired. env NML_LEAF_OPENER=0/1 forces it (A/B arm switch).
func _leaf_opener_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_LEAF_OPENER")
	if forced != "":
		return forced == "1"
	return diff != null and diff.leaf_opener and shipped_brain_ready()


## Shipped-brain search breadth: the preset's `brain_breadth` AND the brain wired (the hand planner keeps the core default 10/3,
## its breadth was not measured). env NML_BRAIN_BREADTH=<int> forces it (0 = core default).
func _brain_breadth(diff: SoloDifficulty) -> int:
	return _breadth_of(diff, shipped_brain_ready())


static func _breadth_of(diff: SoloDifficulty, brain_ready: bool) -> int:
	var forced := OS.get_environment("NML_BRAIN_BREADTH")
	if forced != "":
		return maxi(int(forced), 0)
	if diff != null and diff.brain_knobs and brain_ready:
		return diff.brain_breadth
	return 0


## The search breadth the console header announces: the stamped brain breadth when one reaches the core,
## else the live GDScript/core default (AiPlanner.top_k_default, 10 on the ship budget).
static func header_top_k(diff: SoloDifficulty, brain_ready: bool) -> int:
	var b := _breadth_of(diff, brain_ready)
	return b if b > 0 else AiPlanner.top_k_default()


## Hand-planner strength_by_points (A/B 08.10.2026, NOT_WORSE): the preset's `points_strength` flag AND no brain
## (the brain path stamps it through brain_knob_stamp). env NML_POINTS=0/1 forces it either way.
func _points_strength_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_POINTS")
	if forced != "":
		return forced == "1"
	return diff != null and diff.points_strength and not shipped_brain_ready()


## Table fidelity (seven rule-fix knobs, not brain-dependent): the preset's `table_fidelity` flag. env NML_TABLE_FIDELITY=0/1 forces it.
func _table_fidelity_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_TABLE_FIDELITY")
	if forced != "":
		return forced == "1"
	return diff != null and diff.table_fidelity


## Stamps the six planner statics of the aifix_all bundle for this pick (the header the live core reads carries
## them too: act_recorder `_header_line`). eval_variant 4 rides `_eval_variant_for`.
func _apply_aifix(diff: SoloDifficulty) -> void:
	var on := _aifix_on(diff)
	AiPlanner.opener_by_finish = on
	AiPlanner.no_end_threat = on
	BattleSim.morale_by_probability = on
	BattleSim.reply_v2 = on
	BattleSim.reply_skip_activated = on
	BattleSim.reply_hold_gate = on
	AiPlanner.brain_knobs = _brain_knobs_on(diff)
	AiPlanner.leaf_opener = _leaf_opener_on(diff)
	AiPlanner.brain_breadth = _brain_breadth(diff)
	AiPlanner.points_strength = _points_strength_on(diff)
	AiPlanner.table_fidelity = _table_fidelity_on(diff)


## Ship path (22.09.): true when the core is wanted AND loaded AND the packed brain was
## accepted — the three things a player's Erlkönig needs. Builds the node on first call.
func shipped_brain_ready() -> bool:
	if not BattleSim.core_enabled():
		return false
	return _core_node_ready() != null and not shipped_brain_sha.is_empty()


## Step 22c: the core reads the board it was handed (the game header, sent once); the table reads its terrain live - a
## free piece dragged, rotated, added or deleted, a container placed. Hands the core the board again when it differs from
## the one it holds. Called at every capture after the header (the AI's `_core_plan` and `CoreActivation.capture`).
func _core_refresh_terrain() -> void:
	var line: Variant = AiActRecorder._terrain_line(terrain_type_at)
	var sig := hash(line)
	if line != null and sig != _core_terrain_sig and bool(_core_node.set_terrain(line)):
		_core_terrain_sig = sig


## The game header is sent once; a unit that joins the game after it (a Spawn or Split unit, a Reinforcement copy, a
## Last Stand recycle copy) has no profile there, and the core refused every later activation of the game as a "stale
## game header". Hands the core the profiles of the joined units (`BattleSim._unit_profile`, the header's own reading)
## and says so in one line. Returns how many joined.
static func core_join_units(node: Object, state: Dictionary) -> int:
	if node == null or not node.has_method("header_missing"):
		return 0
	var keys := PackedStringArray()
	for key in state["units"]:
		keys.append(str(key))
	var missing: PackedStringArray = node.header_missing(keys)
	if missing.is_empty():
		return 0
	var add := {}
	for key in state["units"]:
		if missing.has(str(key)):
			add[str(key)] = BattleSim._unit_profile((state["units"][key] as Dictionary)["unit"])
	var n := int(node.add_header_profiles(add))
	if n > 0:
		print("[CORE] HEADER +%d joined unit(s) (%s) - the search reads their profiles from now on" % [n, ", ".join(missing)])
	return n


## Asks the Rust core for THIS activation. {} = declined (or the node could not
## be built) and the caller runs the GDScript search — R1: the seam is never
## load-bearing. Only ever entered when BattleSim.core_enabled() is true.
func _core_plan(state: Dictionary, me: int) -> Dictionary:
	if _core_node_ready() == null:
		note_plan("core:no_node")
		return {}
	if not _core_header_done:
		# AiActRecorder._header_line IS the contract (profiles + terrain + knobs);
		# a second copy here would be a second thing to keep in step with acts.jsonl.
		var head := AiActRecorder._header_line(state, terrain_type_at)
		if not bool(_core_node.set_game_header(head)):
			_core_warn_once(str(_core_node.last_error()))
			note_plan("core:header_refused")
			return {}
		_core_header_done = true
		_core_terrain_sig = hash(head["terrain"])
		# The header's own closure IS build #1; start the counter there so the
		# line below only ever announces a REAL mid-game rebuild.
		_core_statics_builds = int(_core_node.statics_builds())
		if OS.get_environment("NML_CORE_SELFCHECK") == "1":
			_core_header_report(head)
	else:
		_core_refresh_terrain()
		core_join_units(_core_node, state)
	var plain: Dictionary = BattleSim.state_to_plain(state, false)
	AiActRecorder._stamp_gate_reads(state, plain)   # M2-0d per-unit charge-gate reads
	var statics := {"opener_seat": AiPlanner.opener_seat,
		"playout_search": AiPlanner.playout_search,
		"fit_mode": AiMissionEval.fit_mode, "playout_net": AiPlanner.playout_net}
	# _playout_sig walks the whole board (ai_planner.gd:1345-1347); the core only
	# ever reads it on a CLOSE top-2 under playout_search, so it is paid for then.
	var sig := AiPlanner._playout_sig(state, me) if AiPlanner.playout_search else 0
	var t0 := Time.get_ticks_usec()
	var out: Dictionary = _core_node.plan_with_rollout(plain, me, statics, sig)
	var dt := Time.get_ticks_usec() - t0
	if not bool(out.get("used", false)):
		var why := str(out.get("unsupported", "no reason given"))
		_core_warn_once(why)
		note_plan("core:" + why)
		return {}
	_core_calls += 1
	note_plan("core:used")
	_core_us_total += dt
	_core_us_max = maxi(_core_us_max, dt)
	# NML-1073 M2-5b: the port rebuilds its per-unit closure when an activation's
	# DYNAMIC profile reading moves (an attached hero fell, a spell granted or
	# expired a rule). Say so — a silent rebuild looks like a stale replay.
	var rebuilds := int(_core_node.statics_builds())
	if rebuilds != _core_statics_builds:
		_core_statics_builds = rebuilds
		print("[CORE] PROFILE rebuild #%d — a live profile read changed (r%d p%d)"
			% [rebuilds, _current_round(), me])
	if OS.get_environment("NML_CORE_SELFCHECK") == "1":
		_core_selfcheck(state, me, out)
	print("[CORE] ACT r%d p%d us=%d n=%d mean_us=%d max_us=%d" % [_current_round(), me,
		dt, _core_calls, _core_us_total / maxi(_core_calls, 1), _core_us_max])
	# Tree search knob (rules-must-log): a pick the tree made says how far it searched.
	if out.has("tree"):
		var tree: Dictionary = out["tree"]
		print("[CORE] TREE completed=%d deadline=%s" % [int(tree.get("completed", 0)),
			str(tree.get("deadline_hit", false))])
	if _shadow_on():
		_shadow_plan(state, me, plain, statics, sig, out)
	return _core_pick_of(out, state)


static func shadow_menu_knobs(env: String) -> Dictionary:
	## The shadow header's menu knobs from NML_SHADOW_MENU: names listed = true, the rest false.
	var want := {"menu_holders": false, "menu_wide": false}
	for tok in env.split(","):
		var t := tok.strip_edges()
		if want.has(t):
			want[t] = true
	return want


func _shadow_on() -> bool:
	if _shadow_env < 0:
		_shadow_env = 1 if OS.get_environment("NML_SHADOW_MENU").strip_edges() != "" else 0
	return _shadow_env == 1


## Two core picks are the SAME activation when unit, action kind, target and destination (to the
## millimetre) agree; anything else is a divergence. Pure and static so it is unit-testable.
static func shadow_diverges(live: Dictionary, shadow: Dictionary) -> bool:
	if str(live.get("unit_key", "")) != str(shadow.get("unit_key", "")):
		return true
	var a: Dictionary = live.get("action", {})
	var b: Dictionary = shadow.get("action", {})
	for k in ["kind", "unit", "shoot", "charge", "at"]:
		if str(a.get(k, "")) != str(b.get(k, "")):
			return true
	var da: Array = a.get("dest", [])
	var db: Array = b.get("dest", [])
	if da.size() != db.size():
		return true
	for i in range(da.size()):
		if absf(float(da[i]) - float(db[i])) > 0.001:
			return true
	return false


func _shadow_plan(state: Dictionary, me: int, plain: Dictionary, statics: Dictionary, sig: int,
		live: Dictionary) -> void:
	if _shadow_node == null:
		_shadow_node = ClassDB.instantiate("NmlCore")
		if _shadow_node == null:
			return
		_shadow_node.set_repo_root(CoreAssets.root())
		_shadow_node.set_seams(BattleSim.spacing_enabled(), BattleSim.cast_phase_enabled())
	if not _shadow_header_done:
		var head := AiActRecorder._header_line(state, terrain_type_at)
		var knobs: Dictionary = (head["knobs"] as Dictionary).duplicate()
		var want := shadow_menu_knobs(OS.get_environment("NML_SHADOW_MENU"))
		for k in want:
			knobs[k] = want[k]
		head["knobs"] = knobs
		if not bool(_shadow_node.set_game_header(head)):
			_core_warn_once("shadow: " + str(_shadow_node.last_error()))
			return
		_shadow_header_done = true
	core_join_units(_shadow_node, state)
	var out: Dictionary = _shadow_node.plan_with_rollout(plain, me, statics, sig)
	if not bool(out.get("used", false)):
		return
	if not shadow_diverges(live, out):
		return
	var la: Dictionary = live.get("action", {})
	var sa: Dictionary = out.get("action", {})
	var summary := "live %s:%s -> shadow %s:%s" % [str(live.get("unit_key", "")), str(la.get("kind", "")),
		str(out.get("unit_key", "")), str(sa.get("kind", ""))]
	if not _shadow_first_seen.has(me):
		_shadow_first_seen[me] = true
		record_decision({"kind": "shadow_first", "unit": str(live.get("unit_key", "")),
			"rule": "shadow menu: first activation of this side where the live and the shadow menu pick differently",
			"candidates": [], "chosen": summary, "why": "NML_SHADOW_MENU=" + OS.get_environment("NML_SHADOW_MENU"),
			"data": {"round": _current_round(), "side": me, "live": la, "shadow": sa}})
	record_decision({"kind": "shadow", "unit": str(live.get("unit_key", "")),
		"rule": "shadow menu: the live and the shadow menu pick differently on this activation",
		"candidates": [], "chosen": summary, "why": "",
		"data": {"round": _current_round(), "side": me}})


## The core's answer as the dictionary AiPlanner.plan_with_rollout returns —
## Vector3 destinations, the composed intent sentence, plus "leaf" (the winning
## rollout's horizon end, re-hydrated with the LIVE GameUnits) for the caller.
func _core_pick_of(out: Dictionary, state: Dictionary) -> Dictionary:
	var act := _core_action_of(out.get("action", {}))
	var runner: Dictionary = out.get("runner_up", {})
	if not runner.is_empty():
		runner = {"unit_key": str(runner["unit_key"]),
			"action": _core_action_of(runner.get("action", {})),
			"score": float(runner["score"])}
	var exp: Dictionary = out.get("expectation", {})
	var base := float(exp.get("before", 0.0))
	var after := float(exp.get("after", 0.0))
	var waits := int(out.get("waits", 0))
	var best := {"unit_key": str(out["unit_key"]), "action": act, "score": after}
	# ai_planner.gd:255-256 — the note is composed AFTER the swap, so it names
	# the branch that actually won.
	var note := ""
	var arb: Variant = out.get("arbitration")
	if arb != null:
		var ad: Dictionary = arb
		var done := int(ad["n"])
		var sum_b := float(ad["sum_b"])
		var sum_r := float(ad["sum_r"])
		note = " [playout %d/side: %.2f vs %.2f -> %s]" % [done,
			maxf(sum_b, sum_r) / done, minf(sum_b, sum_r) / done, str(best["unit_key"])]
	var rolled: Array = []
	for k in (out.get("rolled_units", []) as Array):
		rolled.append(str(k))
	if AiActRecorder.active() or AiPlanner.trace_enabled:
		# The recorder reads AiPlanner.trace once per activation; the seam never
		# entered plan_with_rollout, so it fills the same dict itself.
		AiPlanner.trace = {"menus": {}, "scored": out.get("scored", []),
			"pool_idx": out.get("pool_idx", []), "rs": out.get("rs", []),
			"best_idx": int(out.get("best_idx", -1)),
			"runner_idx": int(out.get("runner_idx", -1)),
			"arbitration": out.get("arbitration")}
	var pick := {"used": true, "unit_key": str(best["unit_key"]), "action": act,
		"intent": AiPlanner.intent_line(state, best, runner, base, waits, note),
		"expectation": {"before": base, "after": after},
		"runner_up": runner, "waits": waits, "rolled_units": rolled}
	var leaf_plain: Dictionary = out.get("leaf_state", {})
	if out.has("brain"):
		pick["brain"] = out["brain"]
	if not (leaf_plain.get("units", {}) as Dictionary).is_empty():
		pick["leaf"] = BattleSim.state_from_plain(leaf_plain, army_manager)
	return pick


## A candidate dictionary as AiPlanner.candidates builds it: the core writes the
## destination as [x, y, z] (a plain state carries no Vector3), everything else
## verbatim — key PRESENCE is load-bearing (_solve_planner :3423-3428 asks has()).
func _core_action_of(a: Dictionary) -> Dictionary:
	var out := {}
	for k in a:
		out[k] = a[k]
	if a.has("dest"):
		out["dest"] = BattleSim._vec3_of(a["dest"])
	return out


## NML-1073 M2-5 BISECT: the SAME counts off the dictionary the seam SENT and
## off what the port PARSED. A typed Godot array (Array[String], a Packed*Array)
## is a different Variant type from an untyped one and can read as empty on the
## far side; the JSONL corpus cannot carry that distinction, so only a live run
## can catch it.
func _core_header_report(h: Dictionary) -> void:
	var profs: Dictionary = h.get("profiles", {})
	var rules := 0
	var weapons := 0
	var wrules := 0
	var grants := 0
	var heroes := 0
	var wmax := 0
	var bands := 0.0
	for k in profs:
		var p: Dictionary = profs[k]
		rules += (p.get("special_rules", []) as Array).size()
		for w in (p.get("weapons", []) as Array):
			weapons += 1
			wrules += ((w as Dictionary).get("rules", []) as Array).size()
		grants += (p.get("item_grants", []) as Array).size()
		for hr in (p.get("attached_hero_rules", []) as Array):
			heroes += (hr as Array).size()
		for wm in (p.get("wounds_max", []) as Array):
			wmax += int(wm)
		var mb: Dictionary = p.get("move_bands", {})
		bands += float(mb.get("advance", 0.0)) + float(mb.get("rush", 0.0))
	var t: Variant = h.get("terrain")
	print("[CORE] HEADER sent profiles=%d rules=%d weapons=%d weapon_rules=%d grants=%d hero_rules=%d wmax=%d bands=%.3f terrain=%s"
		% [profs.size(), rules, weapons, wrules, grants, heroes, wmax, bands,
			"null" if t == null else str((t as Dictionary).get("cells", []).size())])
	print("[CORE] HEADER read %s" % str(_core_node.header_digest()))


## NML-1073 M2-5 BISECT (env NML_CORE_SELFCHECK=1, never on a shipped path):
## run the GDScript search on the SAME state, right after the core, and print
## the FIRST field the two disagree on. A corpus gate can only judge the states
## a corpus happens to hold; this judges every activation of a live game, which
## is the only place a live-read gap shows itself.
func _core_selfcheck(state: Dictionary, me: int, out: Dictionary) -> void:
	var trace_was_on := AiPlanner.trace_enabled
	AiPlanner.trace_enabled = true
	var ref := AiPlanner.plan_with_rollout(state, me)
	var rt: Dictionary = AiPlanner.trace
	AiPlanner.trace = {}
	AiPlanner.trace_enabled = trace_was_on
	AiPlanner.take_last_leaf()   # never leave a live state parked in the static
	var bad: Array = []
	if str(ref.get("unit_key", "")) != str(out.get("unit_key", "")):
		bad.append("unit_key %s vs %s" % [str(ref.get("unit_key")), str(out.get("unit_key"))])
	var re: Dictionary = ref.get("expectation", {})
	var oe: Dictionary = out.get("expectation", {})
	for k in ["before", "after"]:
		if absf(float(re.get(k, 0.0)) - float(oe.get(k, 0.0))) > 1e-9:
			bad.append("expectation.%s %s vs %s" % [str(k),
				String.num(float(re.get(k, 0.0)), 12), String.num(float(oe.get(k, 0.0)), 12)])
	if int(ref.get("waits", -1)) != int(out.get("waits", -2)):
		bad.append("waits %d vs %d" % [int(ref.get("waits", -1)), int(out.get("waits", -2))])
	var rru: Dictionary = ref.get("runner_up", {})
	var oru: Dictionary = out.get("runner_up", {})
	if str(rru.get("unit_key", "")) != str(oru.get("unit_key", "")):
		bad.append("runner %s vs %s" % [str(rru.get("unit_key", "")), str(oru.get("unit_key", ""))])
	elif absf(float(rru.get("score", 0.0)) - float(oru.get("score", 0.0))) > 1e-9:
		bad.append("runner.score %s vs %s" % [String.num(float(rru.get("score", 0.0)), 12),
			String.num(float(oru.get("score", 0.0)), 12)])
	# The trace is where a divergence STARTS: the prefilter first, then the pool,
	# then the rollout values. Printing the first row that moves names the stage.
	var rsc: Array = rt.get("scored", [])
	var osc: Array = out.get("scored", [])
	if rsc.size() != osc.size():
		bad.append("scored.size %d vs %d" % [rsc.size(), osc.size()])
	else:
		for i in rsc.size():
			var a: Dictionary = rsc[i]
			var b: Dictionary = osc[i]
			if int(a["idx"]) != int(b["idx"]) or absf(float(a["score"]) - float(b["score"])) > 1e-9:
				bad.append("scored[%d] idx %d/%d kind %d/%d unit %s/%s score %s vs %s"
					% [i, int(a["idx"]), int(b["idx"]), int(a["kind"]), int(b["kind"]),
						str(a["unit"]), str(b["unit"]),
						String.num(float(a["score"]), 12), String.num(float(b["score"]), 12)])
				break
	var rpi: Array = rt.get("pool_idx", [])
	var opi: Array = out.get("pool_idx", [])
	if str(rpi) != str(opi):
		bad.append("pool_idx %s vs %s" % [str(rpi), str(opi)])
	var rrs: Array = rt.get("rs", [])
	var ors: Array = out.get("rs", [])
	if rrs.size() != ors.size():
		bad.append("rs.size %d vs %d" % [rrs.size(), ors.size()])
	else:
		for i in rrs.size():
			var a2: Dictionary = rrs[i]
			var b2: Dictionary = ors[i]
			if int(a2["idx"]) != int(b2["idx"]) or absf(float(a2["rs"]) - float(b2["rs"])) > 1e-9:
				bad.append("rs[%d] idx %d/%d %s vs %s" % [i, int(a2["idx"]), int(b2["idx"]),
					String.num(float(a2["rs"]), 12), String.num(float(b2["rs"]), 12)])
				break
	print("[CORE] SELFCHECK r%d p%d %s" % [_current_round(), me,
		"OK" if bad.is_empty() else "DIFF " + str(bad.slice(0, 5))])


## === NML-1073 M4-6a: the MOVE SEAM ==========================================
## With the core loaded (mandatory at runtime) and NML_CORE_MOVE not "0", each
## MovementPlanner.plan_unit_step call routes through NmlCore.plan_unit_step;
## a decline falls back to the GDScript planner and is logged ONCE per game.
## NML_CORE_SELFCHECK=1 runs BOTH and always keeps the GDScript answer, printing
## the first field the two disagree on. NML_CORE_MOVE=0 (or the tests' seam) = the
## GDScript path, byte for byte: one cached bool read and nothing else.
static var _move_seam_env := -1
static var _move_check_env := -1
const MOVE_SEAM_EPS := 1e-9
var _core_move_warned := false
var _core_move_checks := 0        # selfcheck: plan_unit_step calls compared this game
var _core_move_diffs := 0         # selfcheck: how many of them disagreed


static func _move_seam_on() -> bool:
	if _move_seam_env < 0:
		_move_seam_env = 1 if (BattleSim.core_enabled()
			and move_seam_wanted(OS.get_environment("NML_CORE_MOVE"), OS.is_debug_build())) else 0
	return _move_seam_env == 1


## S7 (22.09.): the move seam as a pure switch (its NML_CORE twin is retired) — EVERY
## build routes plan_unit_step through the core unless NML_CORE_MOVE=0, so the tests play
## the path the player's game plays. Measured 22.09. (phase instrument, 2 seeds, 57
## activations): the GDScript movement planner owned 76 % of the AI decision time,
## p90 4,255 ms → 650 ms with the seam; the self-check (NML_CORE_SELFCHECK) compared
## 2,532 plan_unit_step calls over 40 games, both grades, 0 disagreements — same moves,
## ~15x less waiting.
static func move_seam_wanted(env: String, _debug_build: bool) -> bool:
	return env.is_empty() or env == "1"


static func _move_check_on() -> bool:
	if _move_check_env < 0:
		_move_check_env = 1 if OS.get_environment("NML_CORE_SELFCHECK") == "1" else 0
	return _move_check_env == 1


## ONE plan_unit_step call with the port asked first. Only ever entered from
## _plan_positions under _move_seam_on(); the default path never reaches here.
## Returns the planned per-model positions and, on the GDScript branch, has
## filled plan_trails + opts["flow_order"] exactly as the direct call would.
func _core_move_plan(mctx: Dictionary, mpos: Array, mdelta: Vector2, walls_in: Array,
		grid: Dictionary, allow_contact: bool, board_in: float, plan_trails: Array,
		opts: Dictionary) -> Array:
	var seam := _core_move_step(mctx)
	if seam.is_empty() or _move_check_on():
		var planned: Array = MovementPlanner.plan_unit_step(mpos, mdelta, walls_in, grid,
			allow_contact, board_in, plan_trails, opts)
		if not seam.is_empty():
			# One census line per CALL, the way the search selfcheck prints one
			# per activation: a silent green proves nothing about how many calls
			# were actually compared.
			_core_move_checks += 1
			var bad := _core_move_diff(seam, planned, plan_trails, opts)
			if bad != "":
				_core_move_diffs += 1
			print("[core] MOVE SELFCHECK #%d (%s act=%d r=%d models=%d) %s"
				% [_core_move_checks, str(mctx["unit"]), int(mctx["act"]),
					int(mctx["round"]), planned.size(),
					"OK" if bad == "" else "DIFF[%d] %s" % [_core_move_diffs, bad]])
		return planned
	plan_trails.assign(seam["trails"])
	opts["flow_order"] = seam["flow_order"]
	return seam["planned"]


## The port's answer, or {} when it declined. mctx is the SAME dictionary
## MoveRecorder.begin receives, so the recorded corpus and the live call are one
## shape and cannot drift apart.
func _core_move_step(mctx: Dictionary) -> Dictionary:
	var node := _core_node_ready()
	if node == null:
		return {}
	# fast_planner/fast_planner_guard are MovementPlanner class statics, per GAME
	# and not per call (main.gd:2276-2282 — fast_planner is FALSE in interactive
	# play with difficulty grades). The port cannot read them, so they travel
	# beside the call rather than being assumed.
	var out: Dictionary = node.plan_unit_step(mctx, MovementPlanner.fast_planner,
		MovementPlanner.fast_planner_guard)
	if bool(out.get("ok", false)):
		return out
	if not _core_move_warned:
		_core_move_warned = true
		print("[core] move seam fell back: %s" % str(out.get("error", "no reason given")))
	return {}


## The FIRST field the two plans disagree on, "" when they agree. Positions are
## the planner's own f32 frame, so 1e-9 is a "bit for bit" comparison with room
## for the promotion to double, not a tolerance.
func _core_move_diff(seam: Dictionary, planned: Array, trails: Array, opts: Dictionary) -> String:
	var sp: Array = seam.get("planned", [])
	if sp.size() != planned.size():
		return "planned.size %d vs %d" % [sp.size(), planned.size()]
	for i in planned.size():
		if not _move_v2_same(sp[i], planned[i]):
			return "planned[%d] %s vs %s" % [i, str(sp[i]), str(planned[i])]
	var st: Array = seam.get("trails", [])
	if st.size() != trails.size():
		return "trails.size %d vs %d" % [st.size(), trails.size()]
	for i in trails.size():
		var a: Array = st[i]
		var b: Array = trails[i]
		if a.size() != b.size():
			return "trails[%d].size %d vs %d" % [i, a.size(), b.size()]
		for j in b.size():
			if not _move_v2_same(a[j], b[j]):
				return "trails[%d][%d] %s vs %s" % [i, j, str(a[j]), str(b[j])]
	var sf: Array = seam.get("flow_order", [])
	var gf: Array = opts.get("flow_order", [])
	if sf.size() != gf.size():
		return "flow_order.size %d vs %d" % [sf.size(), gf.size()]
	for i in gf.size():
		if int(sf[i]) != int(gf[i]):
			return "flow_order[%d] %d vs %d" % [i, int(sf[i]), int(gf[i])]
	return ""


func _move_v2_same(a: Vector2, b: Vector2) -> bool:
	return absf(a.x - b.x) <= MOVE_SEAM_EPS and absf(a.y - b.y) <= MOVE_SEAM_EPS


## One line per REASON per game — a decline is normal (the core declines what it
## has not ported), a decline STORM is a finding, and 200 identical lines hide it.
## Who still reaches the GDScript search (inert), counted into CoreActivation.legacy["plan_decline"] (the
## NML_TABLE_CENSUS dump). "core:used" = `_core_plan` answered; "core:<reason>" = it declined; "rollout:used|unused" =
## what AiPlanner.plan_with_rollout then answered (with NML_CORE=1 every rollout follows a decline). The 1-ply
## "plan1:*" key of the soak (0 of 13 used) went with the fallback it counted. Counting only: no RNG, no log line, no game state.
static func note_plan(what: String) -> void:
	var d: Dictionary = CoreActivation.legacy.get("plan_decline", {})
	d[what] = int(d.get(what, 0)) + 1
	CoreActivation.legacy["plan_decline"] = d


func _core_warn_once(reason: String) -> void:
	if _core_declines.has(reason):
		return
	_core_declines[reason] = true
	push_warning("[CORE] the Rust search declined this activation (%s) — "
		% reason + "the GDScript search decides it (NML-1073 R1).")


## The per-pick position features (AiMissionEval.features + BattleSim.reply_threat) feed only the
## harness capture (`decision_sink`: the arena's position rows). The player's log strips them
## (render_decision_for_player) and the shipped game attaches no sink, so it never computes them.
func _pick_features_wanted() -> bool:
	return decision_sink.is_valid()


## Feature wave: annotate a captured state with per-side off-table reserve
## counts (ambushers waiting to arrive). Read-only stamp for features().
func _with_reserves(state: Dictionary) -> Dictionary:
	var counts := {1: 0, 2: 0}
	for u in ambush_reserve:
		var gu := u as GameUnit
		if gu != null and not gu.is_destroyed():
			var side := int(gu.unit_properties.get("player_id", 0))
			if counts.has(side):
				counts[side] = int(counts[side]) + 1
	state["reserves"] = counts
	return state


## P0 MENU-COVERAGE PROBE (NML-1009, Plan B v2): before we clone the tree we
## measure whether the planner's candidate menu can EXPRESS what the tree
## plays. Env-gated (NML_MENU_PROBE=1) because it captures the board a second
## time per activation; it only records — no decision reads it.
static var _menu_probe_env := -1
func _menu_probe_on() -> bool:
	if _menu_probe_env == -1:
		# NML_TEACHER_ROWS implies the probe: the rows are built from its work.
		_menu_probe_env = 1 if (OS.get_environment("NML_MENU_PROBE") == "1"
			or OS.get_environment("NML_TEACHER_ROWS") == "1") else 0
	return _menu_probe_env == 1


func _menu_probe(unit: GameUnit, action: int, goal: Vector3, target_unit: GameUnit,
		do_shoot: bool, band_in: float, kite: bool) -> void:
	var state := BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), majority_in_cover, _has_los,
		terrain_type_at, int(ai_slot))
	state["charge_illegal"] = charge_candidate_illegal   # head wave 1: menu-side rule gates
	state["los_at"] = los_checker   # review find: playout tuples need the trained sight feature
	var key := _state_key_of(state, unit)
	if key == "":
		# Never lose an activation silently (the ledger must close against the
		# "action" record count): an unmappable actor is its own class.
		record_decision({"kind": "menu_probe", "unit": unit.get_name(),
			"rule": "P0 (NML-1009): actor not in the captured board", "candidates": [],
			"chosen": "not measured", "why": "unmapped",
			"data": {"class": "unmapped", "covered": false, "loose": false,
				"best_in": -1.0, "menu": 0}})
		return
	var victim := _state_key_of(state, target_unit)
	var eff_goal := goal
	if kite and target_unit != null:
		# The kite moves AWAY from its target: hand over the real direction, or
		# the probe reads a retreat as a walk into the enemy's face.
		var centre := unit_centre(unit)
		var away := centre - unit_centre(target_unit)
		if away.length() > 0.001:
			eff_goal = centre + away.normalized() * band_in * INCHES_TO_METERS
	var mv := {"kind": action, "goal": eff_goal, "band_m": band_in * INCHES_TO_METERS,
		"shoot": label_shoot_for(action, victim, do_shoot),
		"charge": victim if action == AiDecision.Action.CHARGE else ""}
	var cov := AiPlanner.menu_covers(state, key, mv)
	# P0b: the SAME move against the wide teacher menu — the pair is the
	# red-green of the widening (narrow = the RED reading, measured 15.08.).
	var cands := AiPlanner.candidates_wide(state, key)
	var wide := AiPlanner.menu_covers_in(cands, state, key, mv)
	cov["covered_wide"] = bool(wide["covered"])
	cov["loose_wide"] = bool(wide["loose"])
	cov["menu_wide"] = int(wide["menu"])
	if _teacher_rows_on():
		record_decision(_teacher_row(state, key, cands, int(wide.get("idx", -1)), str(cov["class"])))
	record_decision({"kind": "menu_probe", "unit": unit.get_name(),
		"rule": "P0 (NML-1009): is the teacher's move even on the planner's candidate menu?",
		"candidates": [], "chosen": ("on the menu" if bool(cov["covered"]) else "not offered"),
		"why": str(cov["class"]), "data": cov})


## THE BEHAVIOUR METERS (terrain grill D9, 16.08.): the maintainer's own
## acceptance test, and it deliberately contains no winrate — "would I, watching
## the table, say it uses terrain properly?". Four numbers per activation:
## does it END IN COVER, did it SHOOT, how many enemies have a clear lane to it
## afterwards, and did it enter terrain at all. Env-gated (NML_TERRAIN_METER=1)
## because the lane count costs one LOS check per enemy. Measurement only.
static var _meter_env := -1
func _terrain_meter_on() -> bool:
	if _meter_env == -1:
		_meter_env = 1 if OS.get_environment("NML_TERRAIN_METER") == "1" else 0
	return _meter_env == 1


## THE `shot` FIELD READS report["can_shoot"], NOT report["shoot"] (16.08.): the two brains
## fill "shoot" with answers to DIFFERENT questions — the tree writes "this unit fires"
## (do_shoot), the clone/planner overlay writes "the chosen menu entry carried a shoot key"
## (act.has("shoot")). Measured: tree 37.1% did-shoot per activation, clone 1.8-3.6%, and the
## 3.6% is exactly the rate at which a picked entry carries that key — the two readings were
## never comparable, so the meter could not serve as an acceptance criterion.
## "can_shoot" is the ONE post-move gate BOTH brains flow through (_act re-gates range + line
## of sight from the settled position, and the Bug-27/28 retarget opens it even when the plan
## said no), and it is the exact predicate every driver fires on (main._solo_activate_one_ai
## and the arena harness: can_shoot ⇒ _run_ai_shooting). A meter reading the planner's
## intention keeps drifting from what happens on the table; this one reads the trigger.
## Residual (named, not hidden): _run_ai_shooting can still find no per-weapon target at
## resolution time, so "shot" is "the volley was opened", one step short of "dice rolled".
func _terrain_meter(unit: GameUnit, report: Dictionary) -> void:
	if not _terrain_meter_on() or unit == null or unit.is_destroyed():
		return
	var in_cover := majority_in_cover(unit)
	var terrain := -1
	if terrain_type_at.is_valid():
		terrain = int(terrain_type_at.call(unit_centre(unit)))
	var exposed := 0
	if army_manager == null:
		return
	for other in army_manager.get_game_units_for_player(enemy_slot_of(unit)):
		var gu := other as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		var rng := AiArchetype.max_range_inches(_unit_weapons(gu)) + shooting_range_bonus(gu)
		if rng <= 0:
			continue
		if MoveIntent.distance_inches(unit_centre(gu), unit_centre(unit)) <= float(rng) \
				and _has_los(gu, unit):
			exposed += 1
	record_decision({"kind": "terrain_meter", "unit": unit.get_name(),
		"rule": "Behaviour meters (grill D9): cover, fire, exposure, terrain use — the acceptance test that is not a winrate",
		"candidates": [], "chosen": "in cover" if in_cover else "in the open",
		"why": "after activation",
		"data": {"in_cover": in_cover, "shot": bool(report.get("can_shoot", false)),
			"exposed_to": exposed, "terrain": terrain,
			"in_terrain": terrain > 0}})


## P4 (NML-1009): is a clone policy loaded? Env-driven (NML_CLONE_PATH), and a
## net whose selftest disagrees with its trainer is refused, so "loaded" always
## means "provably the brain that was trained".
func _clone_active() -> bool:
	# NML_CLONE_SIDE=1|2 confines the clone to ONE seat — the P4 gate needs the
	# tree in the other chair, and both-AI runs share this controller.
	var seat := OS.get_environment("NML_CLONE_SIDE").strip_edges()
	if seat.is_valid_int() and int(seat) != int(ai_slot):
		return false
	return not AiClone.net_for(int(ai_slot)).is_empty()


## The clone's move for THIS unit: score the wide menu, take the argmax, and
## hand it back in the same shape the planner overlay uses.
func _solve_clone(unit: GameUnit) -> Dictionary:
	var net := AiClone.net_for(int(ai_slot))
	# Net-guided playouts ride the deep-teacher path too (rollout_boundaries ->
	# _policy_step reads the static); same research gate, same byte-identical off.
	AiPlanner.playout_net = net if _playout_net_gate() else {}
	var state := BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), majority_in_cover, _has_los,
		terrain_type_at, int(ai_slot))
	state["charge_illegal"] = charge_candidate_illegal   # head wave 1: menu-side rule gates
	state["los_at"] = los_checker   # review find: playout tuples need the trained sight feature
	var key := _state_key_of(state, unit)
	if key == "":
		return {}
	var cands := AiPlanner.candidates_wide(state, key)
	var menu := AiClone.menu_tuples(state, key, cands, terrain_type_at, los_checker)
	# SPEED L1 (NML-1024): env-gated phase stopwatch — one line per clone
	# activation, printed only under NML_CLONE_TIMING=1; off = byte-identical.
	var _ct_on := OS.get_environment("NML_CLONE_TIMING") == "1"
	var _ct0 := Time.get_ticks_msec() if _ct_on else 0
	var sc := AiClone.scores(net, BattleSim.board_rows(state), int(ai_slot), menu)
	var _ct_net := (Time.get_ticks_msec() - _ct0) if _ct_on else 0
	if sc.size() != cands.size() or sc.is_empty():
		return {}
	var best := 0
	for i in range(1, sc.size()):
		if float(sc[i]) > float(sc[best]):
			best = i
	# AMPLIFIER (NML_CLONE_SEARCH=k, the Gen-1 rung): the policy PROPOSES, the
	# simulation DECIDES. Roll out only the k best-liked candidates and keep the
	# one that scores highest in mission currency — cheaper than the planner's
	# broad rollout (k instead of the whole menu) and pointed at the moves a
	# teacher-like player would actually consider. k <= 1 = pure Gen-0 argmax.
	# amplifier A/B (18.08.): NML_CLONE_SEARCH_P<slot> overrides per seat so
	# the SAME net can play searched vs bare against itself — the improvement-
	# operator experiment. Fallback: the global knob, unchanged behaviour.
	var k_env := OS.get_environment("NML_CLONE_SEARCH_P%d" % int(ai_slot))
	if k_env == "":
		k_env = OS.get_environment("NML_CLONE_SEARCH")
	var k := int(k_env)
	var _ct_k := 0
	var _ct_deep := 0
	if k > 1:
		var _ctk0 := Time.get_ticks_msec() if _ct_on else 0
		var order: Array = []
		for i in range(sc.size()):
			order.append(i)
		order.sort_custom(func(x: int, y: int) -> bool: return float(sc[x]) > float(sc[y]))
		var top: Array = order.slice(0, mini(k, order.size()))
		var best_score := -INF
		for i in top:
			var next := BattleSim.resolve(state, cands[i])
			var s := AiMissionEval.score(next, int(ai_slot), BattleSim.reply_threat(next, int(ai_slot)))
			if s > best_score:
				best_score = s
				best = i
		# DEEP TEACHER (turn 4, NML_CLONE_SEARCH_DEPTH=r): the 1-ply pass above is
		# only the SORTER now — the best DEEP_TOP candidates get a bounded PLAYOUT
		# to the round horizon (AiPlanner.rollout_boundaries — the planner's own
		# machinery, deterministic policy steps) and a LOCAL discount blend prices
		# the boundaries. Deliberately not _blend_score: that consults the
		# opener_seat static, and today's CI leak taught us what statics in a
		# scoring identity cost. depth=0 (default) leaves the block above as the
		# whole verdict — byte-identical to every corpus before turn 4.
		var d_env := OS.get_environment("NML_CLONE_SEARCH_DEPTH_P%d" % int(ai_slot))
		if d_env == "":
			d_env = OS.get_environment("NML_CLONE_SEARCH_DEPTH")
		var depth := int(d_env)
		if _ct_on:
			_ct_k = Time.get_ticks_msec() - _ctk0
		if depth > 0:
			var _ctd0 := Time.get_ticks_msec() if _ct_on else 0
			var m_env := OS.get_environment("NML_CLONE_SEARCH_DEEP_TOP")
			var deep_top: int = maxi(int(m_env) if m_env != "" else 8, 2)
			var deep: Array = top.slice(0, mini(deep_top, top.size()))
			var best_deep := -INF
			for i in deep:
				var ends: Array = AiPlanner.rollout_boundaries(state, cands[i], int(ai_slot), depth)
				var total := 0.0
				var weights := 0.0
				var w := 1.0
				for e in ends:
					total += w * AiMissionEval.score(e, int(ai_slot), BattleSim.reply_threat(e, int(ai_slot)))
					weights += w
					w *= 0.5
				var ds := total / maxf(weights, 0.0001)
				if ds > best_deep:
					best_deep = ds
					best = i
			if _ct_on:
				_ct_deep = Time.get_ticks_msec() - _ctd0
	if _ct_on:
		printerr("[CTIME] R%d %s menu=%d net=%dms k=%dms deep=%dms total=%dms" % [
			int(state.get("round", 0)), key, cands.size(), _ct_net, _ct_k, _ct_deep,
			Time.get_ticks_msec() - _ct0])
	if _teacher_rows_on():
		# EXPERT ITERATION: what the amplified clone chose is the training
		# signal for the NEXT generation — the same row shape as the teacher's.
		# TR: held back, not recorded — _act may still re-gate this pick, and
		# _flush_teacher_row stamps the row with what the body actually plays.
		_pending_teacher_row = _teacher_row(state, key, cands, best, "clone")
	var act: Dictionary = cands[best]
	var kind := int(act["kind"])
	record_decision({"kind": "clone", "unit": unit.get_name(),
		"rule": "CLONE (NML-1009): the move the teacher would most likely have played, scored over the whole menu",
		"candidates": [], "chosen": AiDecision.action_name(kind),
		"why": "learned from the tree", "data": {"menu": menu.size(),
			"score": float(sc[best]), "runner_up": float(sc[best - 1 if best > 0 else mini(1, sc.size() - 1)])}})
	var out := {"used": true, "action": kind, "shoot": act.has("shoot"),
		"toward": AiDecision.Toward.OBJECTIVE if kind == AiDecision.Action.RUSH \
			else AiDecision.Toward.ENEMY, "why": "learned from the tree"}
	if act.has("dest"):
		out["goal"] = act["dest"]
	var victim_key := str(act.get("charge", act.get("shoot", "")))
	if victim_key != "" and (state["units"] as Dictionary).has(victim_key):
		out["target"] = (state["units"][victim_key] as Dictionary)["unit"]
	return out


## P1 (NML-1009): one IMITATION ROW per teacher activation — the position the
## net reads, the menu it chooses from, and WHICH entry the teacher took. Rows
## with teacher = -1 (the P0 miss class) are written too: dropping them would
## quietly flatter the corpus. Gated separately from the probe because the
## rows are large (NML_TEACHER_ROWS=1).
static var _teacher_rows_env := -1
func _teacher_rows_on() -> bool:
	if _teacher_rows_env == -1:
		_teacher_rows_env = 1 if OS.get_environment("NML_TEACHER_ROWS") == "1" else 0
	return _teacher_rows_env == 1


## Builds the row; the CALLER decides when it is recorded. The tree probe is
## already settled when it calls (its own gates spoke long before), so it
## records at once; the clone holds its row back until _act has re-gated.
func _teacher_row(state: Dictionary, key: String, cands: Array, idx: int,
		cls: String) -> Dictionary:
	# ONE source for the tuples (AiClone.menu_tuples): what the corpus records
	# must be exactly what the clone later scores in play.
	var menu := AiClone.menu_tuples(state, key, cands, terrain_type_at, los_checker)
	return {"kind": "teacher_row", "unit": str(key),
		"rule": "P1 (NML-1009): the teacher's pick, the menu it came from, and the position it was made in",
		"candidates": [], "chosen": str(idx), "why": cls,
		"data": {"side": int(ai_slot), "round": _current_round(), "class": cls,
			"teacher": idx, "menu": menu,
			"board": BattleSim.board_rows(state)}}


## TR (NML-1009): the clone's row, held back and stamped with the action the
## BODY plays. _solve_clone writes its argmax; _act's re-gates may then rewrite
## it (Immobile/Artillery -> Hold, an illegal charge -> Rush), and a row emitted
## before that teaches the next generation a move the game refused. Re-point at
## the nearest menu entry of the EXECUTED kind; with none, -1 — the miss class
## the trainer already drops, which is honest where inventing a label is not.
var _pending_teacher_row: Dictionary = {}
## E2 (EPOCH_76_MOVE_FIXES): the once-per-game Speed Feat is spent only when the settled action moves the unit
## (ADVANCE, RUSH or CHARGE), as the core grants and stamps it (sim.rs speed_feat_band_in). A Hold keeps it.
func _settle_speed_feat(unit: GameUnit, action: int, report: Dictionary, taken: Dictionary) -> void:
	if action in [AiDecision.Action.ADVANCE, AiDecision.Action.RUSH, AiDecision.Action.CHARGE]:
		_spend_speed_feat(unit, report, taken)


## MP (online co-op): the AI answers each human on that human's machine, so a latch the controller writes has to
## reach the other table or its AI repeats a once-per-game rule. Writes `value` (null erases) and sends it; silent
## offline and under a preview. The key must be on NetworkManager's allow-list.
func _sync_unit_latch(unit: GameUnit, key: String, value: Variant) -> void:
	if unit == null:
		return
	if value == null:
		unit.unit_properties.erase(key)
	else:
		unit.unit_properties[key] = value
	if _preview_depth == 0 and network_manager != null and network_manager.has_method("broadcast_unit_property") \
			and network_manager.is_multiplayer_active():
		network_manager.broadcast_unit_property(unit, key, value)


## The Speed Feat spend: the once flag, the decision record and the travelling log line.
func _spend_speed_feat(unit: GameUnit, report: Dictionary, taken: Dictionary) -> void:
	var feat_name := str(taken["name"])
	var adv_b := float(taken["advance"])
	var rush_b := float(taken["rush"])
	_sync_unit_latch(unit, speed_feat_flag(feat_name), true)
	record_decision({"kind": "move", "unit": unit.get_name(),
		"rule": "%s: once per game +%.0f\" Advance / +%.0f\" Rush-Charge — spent on the endgame push" % [
			feat_name, adv_b, rush_b],
		"candidates": [], "chosen": "use now", "why": "once-per-game speed feat (endgame)",
		"data": {"advance_bonus": adv_b, "rush_bonus": rush_b}})
	_rule_note(report, "%s: %s spends its once-per-game move bonus (+%.0f\"/+%.0f\")" % [feat_name, unit.get_name(), adv_b, rush_b], true)   # once-per-game spend — travels


func _flush_teacher_row(action: int) -> void:
	if _pending_teacher_row.is_empty():
		return
	var row := _pending_teacher_row
	_pending_teacher_row = {}
	var data: Dictionary = row["data"]
	var menu: Array = data["menu"]
	var idx := int(data["teacher"])
	if idx >= 0 and idx < menu.size() and int((menu[idx] as Dictionary)["kind"]) != action:
		var refused: Dictionary = menu[idx]
		idx = _nearest_menu_entry(menu, action, float(refused["dest_x"]), float(refused["dest_z"]))
		data["teacher"] = idx
		data["regated"] = true
		data["refused"] = int(refused["kind"])
		row["chosen"] = str(idx)
		row["why"] = "%s (re-gated)" % str(row["why"])
	record_decision(row)


## The entry of `kind` whose destination sits closest to (x, z) in inches; -1
## when the menu holds no such entry at all.
static func _nearest_menu_entry(menu: Array, kind: int, x: float, z: float) -> int:
	var best := -1
	var best_d := INF
	for i in range(menu.size()):
		var e: Dictionary = menu[i]
		if int(e["kind"]) != kind:
			continue
		var d := pow(float(e["dest_x"]) - x, 2.0) + pow(float(e["dest_z"]) - z, 2.0)
		if d < best_d:
			best_d = d
			best = i
	return best


## The captured state's key for a live unit ("" when it is not on the board).
func _state_key_of(state: Dictionary, unit: GameUnit) -> String:
	if unit == null:
		return ""
	for k in state["units"]:
		if (state["units"][k] as Dictionary)["unit"] == unit:
			return str(k)
	return ""


## The planner as a position-solver-style overlay: executes the rollout intent the unit pick cached (R3) and maps it onto
## the solver-adoption shape. {} (no valid cached intent) => the caller keeps the decision-tree plan byte-identically.
## Emits the "planner" explainability record (intent sentence + expectation numbers).
func _solve_planner(unit: GameUnit) -> Dictionary:
	var sp_diff := active_difficulty()
	AiMissionEval.fit_mode = sp_diff != null and sp_diff.eval_fit   # E4: leaf choice per preset
	AiPlanner.playout_search = sp_diff != null and sp_diff.playout_search   # S-wave: per preset
	BattleSim.hero_fold = sp_diff != null and sp_diff.hero_fold   # NML-1073 M5 BUG-3: per preset
	AiMissionEval.eval_variant = _eval_variant_for(sp_diff)
	_apply_aifix(sp_diff)
	# R3: execute the rollout intent when it is still valid (same unit, same
	# round, target still alive) — re-deriving 1-ply would undo the tempo choice the
	# unit pick just made. Any mismatch falls through to the decision tree ({}).
	if not _planner_intent.is_empty() and _planner_intent["unit"] == unit \
			and int(_planner_intent["round"]) == _current_round():
		var cached: Dictionary = _planner_intent
		_planner_intent = {}
		var tgt: GameUnit = cached["target"]
		if tgt == null or not tgt.get_alive_models().is_empty():
			var cact: Dictionary = cached["action"]
			var ckind := int(cact.get("kind", AiDecision.Action.HOLD))
			var cexp: Dictionary = cached["expectation"]
			record_decision({"kind": "planner", "unit": unit.get_name(),
				"rule": "PLANNER_V0 (NML-995): executes the round-rollout intent decided at the unit pick",
				"candidates": [], "chosen": AiDecision.action_name(ckind),
				"why": str(cached["why"]),
				"data": {"win_before": float(cexp["before"]), "win_after": float(cexp["after"])}})
			var cout := {"used": true, "action": ckind, "shoot": cact.has("shoot"),
				"toward": AiDecision.Toward.OBJECTIVE if ckind == AiDecision.Action.RUSH \
					else AiDecision.Toward.ENEMY,
				"why": str(cached["why"])}
			if cact.has("dest"):
				cout["goal"] = cact["dest"]
			if tgt != null:
				cout["target"] = tgt
			return cout
	# No cached rollout intent for this unit: the search declined it (or none was asked), so the decision tree plays the
	# activation. The GDScript 1-ply AiPlanner.plan that used to answer here said `used:false` in 13 of 13 soak cases.
	_planner_intent = {}
	return {}


## Difficulty → position-band width: the ev_noise knob finally gets a real surface (POSITION choice). A
## wide band at Rekrut (2nd/3rd-best firing spot allowed), narrowing to argmax at Kriegsherr/Albtraum.
func _position_band_frac(diff: SoloDifficulty) -> float:
	return diff.ev_noise if diff != null else 0.0


## Build the AiPosition params from live units and run the solver. Returns {} (no override) when the
## solver is inactive or finds nothing worth changing; otherwise the mapped result the caller applies:
## {used, action:int(AiDecision.Action), shoot:bool, toward:int(AiDecision.Toward), target:GameUnit,
##  goal:Vector3, why:String}. Pure of side effects apart from the one explainability record it emits.
func _solve_position(unit: GameUnit, primary_target: GameUnit, weapons: Array, archetype: int,
		advance: float, rush: float, obj_pos: Vector3, has_obj: bool, dec_toward: int, do_shoot: bool) -> Dictionary:
	var diff := active_difficulty()
	if diff == null or unit == null or primary_target == null:
		return {}
	var centre := unit_centre(unit)
	var yy := centre.y
	var in_per_m := 1.0 / INCHES_TO_METERS
	var own_pid: int = int(unit.unit_properties.get("player_id", 0))
	var to_obj: bool = dec_toward == AiDecision.Toward.OBJECTIVE and has_obj
	var is_shooter: bool = (archetype == AiArchetype.Type.SHOOTING or archetype == AiArchetype.Type.HYBRID) \
		and not AiShooting.profiles_in_range(weapons, 0.0).is_empty()

	# Attacker channel: OUR ranged volley (Sergeant-stamped, expended-Limited filtered) + context.
	var our_profiles: Array = AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(weapons, 0.0)), unit)
	var our_ctx: Dictionary = AiEv.ctx_for(unit, false, 0)
	var base_range_in: float = float(AiArchetype.max_range_inches(weapons)) + shooting_range_bonus(unit)

	# Target + threat lists — every LIVE enemy of THIS unit's side (side-agnostic: both-AI arena defenders
	# target their own enemies). Aircraft are unshootable-for-free targets but valid firing targets.
	var targets: Array = []
	var threats: Array = []
	if army_manager != null:
		for g in army_manager.get_all_game_units():
			var gu := g as GameUnit
			if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
				continue
			if int(gu.unit_properties.get("player_id", 0)) == own_pid:
				continue
			if gu.has_method("is_attached") and gu.is_attached():
				continue
			var gc := unit_centre(gu)
			var g2 := Vector2(gc.x, gc.z)
			var pen: float = target_range_penalty_in(gu) if is_aircraft(gu) else 0.0
			targets.append({"centre": g2,
				"def_ctx": AiEv.ctx_for(gu, majority_in_cover(gu), counter_models_of(gu)),
				"range_penalty_in": pen})
			threats.append({"centre": g2, "range_in": float(AiArchetype.max_range_inches(_unit_weapons(gu)))})
	if is_shooter and targets.is_empty():
		return {}

	# Legality + geometry closures (capture the acting unit's footprint + the live spacing zones once).
	var own_r := _deploy_footprint_radius(unit)
	var zones := _spacing_zones_world(unit, own_r, null)
	# The coarse centre-to-centre terrain LOS is the hypothetical-spot gate (per-model LOS needs real units
	# placed at the candidate — the same gate Wave-1's flank/anchor already validate candidates with).
	var los_at := func(a: Vector2, b: Vector2) -> bool:
		if los_checker.is_valid():
			return bool(los_checker.call(Vector3(a.x, yy, a.y), Vector3(b.x, yy, b.y)))
		return true
	var cover_at := func(pt: Vector2) -> bool:
		if not terrain_type_at.is_valid():
			return false
		return TerrainRules.gives_cover(int(terrain_type_at.call(Vector3(pt.x, yy, pt.y))))
	var legal_at := func(pt: Vector2) -> bool:
		var w := Vector3(pt.x, yy, pt.y)
		if _clamp_to_bounds(w).distance_to(w) > 0.0005:
			return false
		if _world_forbidden(w, own_r):
			return false
		for z in zones:
			if ((z as Dictionary)["c"] as Vector2).distance_to(pt) < float((z as Dictionary)["r"]):
				return false
		return true
	# Friendly firing lanes to yield (Wave-1 coordination, extended to the whole candidate set).
	var corridors := _friendly_fire_corridors(unit)
	var lane_clear_m: float = _deploy_footprint_radius(unit) + LANE_CLEAR_MARGIN_IN * INCHES_TO_METERS
	var blocks_friend := func(pt: Vector2) -> bool:
		for c in corridors:
			var cd := c as Dictionary
			if MovementPlanner.point_seg_distance(pt, cd["a"], cd["b"]) < lane_clear_m:
				return true
		return false

	var naive_goal := obj_pos if to_obj else unit_centre(primary_target)
	var params := {
		"from": Vector2(centre.x, centre.z),
		"toward": Vector2(naive_goal.x, naive_goal.z),
		"advance_m": advance * INCHES_TO_METERS,
		"rush_m": rush * INCHES_TO_METERS,
		"quick_shot": (unit.has_special_rule("Quick Shot") and RulesRegistry.unit_rule_active(unit, "Quick Shot")) \
			or AiSpell.granted_rules_of(unit, primary_target).has("Quick Shot"),   # GH #325 spell grant
		"our_profiles": our_profiles, "our_ctx": our_ctx, "shoot_range_in": base_range_in,
		"targets": targets, "threats": threats, "in_per_m": in_per_m, "is_shooter": is_shooter,
		"objective": ({"pos": Vector2(obj_pos.x, obj_pos.z),
			"seize_ring_m": OBJECTIVE_CONTROL_IN * INCHES_TO_METERS,
			"to_objective": to_obj, "final_round": _is_final_round()} if has_obj else {}),
		"los": los_at, "cover_at": cover_at, "legal_at": legal_at, "blocks_friend": blocks_friend,
		"band_frac_pick": _position_band_frac(diff),
		# A distinct seed part (7331) decorrelates the POSITION band draw from the target-tie draw, which
		# also runs noisy_pick on the same activation seed — same reproducibility, independent deviations.
		"pick": func(n: int) -> int: return diff.noisy_pick(n, _knob_seed_parts(unit) + [7331]),
	}
	var sol := AiPosition.solve(params)
	if not bool(sol.get("used", false)):
		return {}

	var ti: int = int(sol.get("target_index", -1))
	var chosen_target: GameUnit = primary_target
	if ti >= 0 and ti < targets.size() and army_manager != null:
		# Map the winning target descriptor back to its GameUnit (re-walk in the same order it was built).
		chosen_target = _enemy_by_centre(unit, (targets[ti] as Dictionary)["centre"])
		if chosen_target == null:
			chosen_target = primary_target
	var goal2: Vector2 = sol["goal"]
	var goal := Vector3(goal2.x, yy, goal2.y)
	var act: int = AiDecision.Action.ADVANCE if str(sol["action"]) == "advance" else AiDecision.Action.RUSH
	var toward: int = AiDecision.Toward.OBJECTIVE if str(sol["toward"]) == "objective" else AiDecision.Toward.ENEMY
	record_decision({"kind": "position", "unit": unit.get_name(),
		"rule": "Stage 1 position solver: joint move×target enumeration → hard filters (LOS/range/cover/lane) → dual-channel (EV + location veto) → argmax within the %s band" % diff.grade_name,
		"candidates": [], "chosen": AiDecision.action_name(act) + (" and shoots" if bool(sol["shoot"]) else ""),
		"why": str(sol.get("why", "")),
		"data": {"considered": int(sol.get("considered", 0)), "shooters": int(sol.get("shooters", 0)),
			"filtered": sol.get("filtered", {}), "chosen_ev": float(sol.get("chosen_ev", 0.0)),
			"chosen_loc": float(sol.get("chosen_loc", 0.0)), "deviation": int(sol.get("deviation", 0)),
			"grade": diff.grade_name}})
	return {"used": true, "action": act, "shoot": bool(sol["shoot"]), "toward": toward,
		"target": chosen_target, "goal": goal, "why": str(sol.get("why", ""))}


## Map a target descriptor's world-plane centre back to its live GameUnit (nearest enemy centre match). The
## descriptor list is built from live units in one pass, so an exact-centre match recovers the unit.
func _enemy_by_centre(unit: GameUnit, centre2: Vector2) -> GameUnit:
	if army_manager == null:
		return null
	var own_pid: int = int(unit.unit_properties.get("player_id", 0))
	var best: GameUnit = null
	var best_d := INF
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) == own_pid:
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		var gc := unit_centre(gu)
		var d := Vector2(gc.x, gc.z).distance_to(centre2)
		if d < best_d:
			best_d = d
			best = gu
	return best


# ===== Wave 6 — the Caster(X) cast phase (official Solo & Co-Op v3.5.0 "Caster" procedure) =====

## Whether the OTHER side's interference tokens are auto-planned (native both-AI mode: the defending
## AI decides + spends deterministically at plan time — no dialogs). In human-vs-AI games this stays
## false and main.gd offers the human a resist prompt at resolution time instead.
var auto_interference: bool = false

## Plan the activation's casts for every Caster member of `unit` (the unit itself + attached heroes
## — each is its own caster with its own tokens and D3+X pick). Follows the official procedure
## verbatim: one selection cycle per caster, first valid spell or nothing; the EV metric fills ONLY
## the officially-open choices (which target, boost/interference tokens). Spell tokens are SPENT here
## (the official cost is paid on the ATTEMPT, before rolling); main rolls the 4+ cast die on the real
## tray and applies the effect. Every decision is recorded (kind "cast" / "cast_skip").
func _plan_casts(unit: GameUnit, report: Dictionary = {}) -> Array:
	var casts: Array = []
	if army_manager == null:
		return casts
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	for m in members:
		var member := m as GameUnit
		if member == null or member.get_alive_count() == 0 or not member.is_caster():
			continue
		if not _caster_rule_active(member):
			continue   # system-scoped gate: the rule only fires where the book fields it
		var hold: Array = []
		var plan := _plan_member_cast(unit, member, hold)
		if not plan.is_empty():
			casts.append(plan)
		elif not hold.is_empty() and not report.is_empty():
			# #320 rules-must-log — a caster that HOLDS said so only in dev telemetry; a whole game
			# without one AI cast line reads as "the AI can't cast", not as N legitimate holds.
			_rule_note(report, "%s holds its spell tokens — %s" % [member.get_name(), str(hold[0])], true)
	return casts


## The caster's casting net: mirrored casting records + weapon-borne Spell Amplifier +
## the conduit the cast rides. One fold for the table, the planner and BattleSim.
static func caster_casting_net(unit: GameUnit, conduit_mod: int = 0) -> Dictionary:
	var net := conduit_mod
	var notes: PackedStringArray = []
	if conduit_mod != 0: notes.append("Spell Conduit %+d" % conduit_mod)
	if unit != null:
		var chain: Array = [unit]
		if unit.has_method("get_attached_to") and unit.get_attached_to() != null:
			chain.append(unit.get_attached_to())
		for u in chain:
			for rd in AiSpell.mods_for((u as GameUnit).unit_properties.get("spell_records", []), "casting", false):
				net += int((rd as Dictionary).get("casting_mod", 0))
				notes.append("%s %+d" % [str((rd as Dictionary).get("spell", "")), int((rd as Dictionary).get("casting_mod", 0))])
	var amp := AiSpell.spell_amplifier_mod(unit)
	if amp != 0:
		net += amp
		notes.append("Spell Amplifier %+d" % amp)
	var base := int(RulesRegistry.unit_param(unit, "Caster", "cast_target", AiSpell.CAST_BASE_TARGET))
	return {"net": net, "notes": notes, "target": clampi(base - net, 2, 6)}


## The first friendly Spell Conduit the caster may cast through, plus the Shaken ones that sat it out.
func caster_conduit(unit: GameUnit) -> Dictionary:
	var shaken: Array = []
	if army_manager == null or unit == null:
		return {"shaken": shaken}
	var pid := int(unit.unit_properties.get("player_id", 0))
	for u in army_manager.get_game_units_for_player(pid):
		var cu := u as GameUnit
		if cu == null or cu == unit or cu.get_alive_count() == 0 or unit_in_reserve(cu):
			continue
		for e in RulesRegistry.unit_rules_of_primitive(cu, "Spell Conduit"):
			var sp: Dictionary = (e as Dictionary).get("params", {})
			if nearest_melee_gap_in(cu, unit) > float(sp.get("range_in", 12.0)):
				continue
			if bool(sp.get("requires_not_shaken", true)) and cu.is_shaken:
				shaken.append({"rule": e, "unit": cu})
				continue
			return {"mod": int(sp.get("casting_mod", 1)), "unit": cu, "rule": e, "shaken": shaken}
	return {"shaken": shaken}


## MOR-15b — the AI planner prices at the real cast target from EPOCH_73_V36; below it
## the plan stays blind (`priced_net = 0`). The human resolver always folds.
func caster_cast_target(unit: GameUnit, from_73_only := false) -> int:
	if unit == null or (from_73_only and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36):
		return AiSpell.CAST_BASE_TARGET
	var conduit := caster_conduit(unit)
	return int(caster_casting_net(unit, int(conduit.get("mod", 0)))["target"])


## BattleSim's static planner twin, the origin's conduit_mod already known.
static func planned_cast_target(unit: GameUnit, conduit_mod: int = 0) -> int:
	if unit == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return AiSpell.CAST_BASE_TARGET
	return int(caster_casting_net(unit, conduit_mod)["target"])


## The one cast attempt of a single caster member: D3+X over the faction's BOOK-ORDERED spell list,
## cycle to the first valid spell (official); target + token economy filled by EV. Returns {} when
## the caster holds (no valid spell / no spell data), with the decision recorded either way.
## #320: `hold_out` (optional) receives ONE human-readable reason string on every hold path, so the
## caller can surface the decision in the battle log — a silent hold reads as a broken cast layer.
func _plan_member_cast(unit: GameUnit, member: GameUnit, hold_out: Array = []) -> Dictionary:
	var tokens: int = member.casts_current
	if tokens <= 0:
		hold_out.append("no spell tokens left this round")
		return {}
	var spells := SpellsRegistry.spells_for_unit(member)
	if spells.is_empty():
		# No committed spell data for this (system, faction): casting stays fully manual (the honest
		# pre-wave-6 behaviour) — recorded once per activation so the gap is visible in dev mode.
		record_decision({"kind": "cast_skip", "unit": member.get_name(),
			"rule": "Solo v3.5.0 'Caster' — no spell data for this faction/system; casting stays manual",
			"candidates": [], "chosen": "hold tokens", "why": "no spell map",
			"data": {"tokens": tokens, "system": RulesRegistry.system_of_unit(member),
				"faction": RulesRegistry.faction_of_unit(member)}})
		hold_out.append("no spell data for this faction — casting stays manual")
		return {}
	var caster_x: int = member.get_caster_value()
	var d3: int = _draw_traced(1, 3, "d3")
	var order: Array = AiSpell.official_pick_order(spells.size(), d3, caster_x)
	var diff := active_difficulty()
	# Difficulty ladder (design table): Rekrut/default follow the official D3+X die exactly; Veteran
	# cycles past valid-but-worthless (0-EV) spells; Kriegsherr/Albtraum replace the die with the
	# EV-best castable spell (the same die-replacement licence as the targeting tie-break).
	var skip_zero_ev: bool = diff != null and diff.rule_exploitation > 0.0 and not diff.exploits_rules()
	var ev_best_pick: bool = diff != null and diff.exploits_rules()
	var candidates_rec: Array = []
	var chosen: Dictionary = {}
	var chosen_targets: Array = []
	var chosen_ev := 0.0
	var fallback: Dictionary = {}      # first officially-valid spell (kept when better filters find nothing)
	var fallback_targets: Array = []
	var fallback_ev := 0.0
	for idx in order:
		var entry: Dictionary = spells[idx]
		var threshold := int(entry.get("threshold", 0))
		var status := str(entry.get("status", "unmodeled"))
		var valid := true
		var why := ""
		var targets: Array = []
		var ev := 0.0
		if status == "unmodeled":
			valid = false
			why = "unmodeled"
		elif threshold > tokens:
			valid = false
			why = "not enough tokens"
		else:
			targets = _spell_targets(unit, member, entry)
			if targets.is_empty():
				valid = false
				why = "no valid target"
			else:
				ev = _targets_ev(targets)
		candidates_rec.append({"name": str(entry.get("name", "?")), "ev": ev,
			"key": [threshold, valid, why]})
		if not valid:
			continue
		if fallback.is_empty():
			fallback = entry
			fallback_targets = targets
			fallback_ev = ev
			if not skip_zero_ev and not ev_best_pick:
				break   # official: the FIRST valid spell in cycle order is cast
		if skip_zero_ev and ev > 0.0 and chosen.is_empty():
			chosen = entry
			chosen_targets = targets
			chosen_ev = ev
			break   # Veteran: first valid spell with a real payoff
		if ev_best_pick and ev > chosen_ev:
			chosen = entry
			chosen_targets = targets
			chosen_ev = ev
	if chosen.is_empty():
		chosen = fallback
		chosen_targets = fallback_targets
		chosen_ev = fallback_ev
	if chosen.is_empty():
		record_decision({"kind": "cast_skip", "unit": member.get_name(),
			"rule": "Solo v3.5.0 'Caster': D3+X pick, cycle-to-valid — no valid spell, don't cast",
			"candidates": candidates_rec, "chosen": "hold tokens", "why": "no castable spell",
			"data": {"d3": d3, "caster_x": caster_x, "tokens": tokens}})
		hold_out.append("no castable spell (out of range, unaffordable, or not yet modeled)")
		return {}
	# — Token economy (officially open — the EV heuristics fill it): boost from OTHER friendly casters
	#   within 18" LoS (+1 each), gated by the difficulty's spend_boosts (default sharp AI spends). —
	var threshold := int(chosen.get("threshold", 0))
	var base_target := int(RulesRegistry.unit_param(member, "Caster", "cast_target", AiSpell.CAST_BASE_TARGET))
	# MOR-15b — the AI prices the same casting net the table folds (records + conduit +
	# amplifier from epoch 73), but returns the raw `base_target` so the resolver does not
	# fold it twice.
	var priced_target := caster_cast_target(member, true)
	var boost := 0
	var boost_sources: Array = []
	var spend_boosts: bool = diff == null or diff.spend_boosts()
	var helpers := _aura_casters(ai_slot, unit, member)
	# NML-210 R3 — the caster's OWN leftover tokens are the FIRST boost source (Caster(X) v3.5.1:
	# "may spend any number of spell tokens"): the aura exclusion dropped them, so a LONE caster
	# never boosted and re-rolled 50% coin flips forever (maintainer log: Terror, 2×, boost 0).
	# Own tokens sit at the FRONT of the draw order — boosting yourself costs no coordination.
	var own_left: int = maxi(tokens - threshold, 0)
	if own_left > 0:
		helpers.insert(0, {"unit": member, "tokens": own_left})
	# The boost decision states its own reason in the decision log (AI policy — no battle-log line:
	# nothing here is a rule the player must be shown, only how the AI priced its tokens).
	# A cast this chain cannot price ("castable" status, or a rule grant spell_modifier_delta does
	# not model) is NOT treated as worthless here: the AI has already paid the spell's tokens, so
	# the effect is worth landing — boost_value_of prices it just high enough to buy the one token
	# that lifts it out of the coin flip, and never a second.
	var boost_value := AiSpell.boost_value_of(chosen_ev)
	var boost_pool := 0
	var boost_why := "no boost: this difficulty never spends helper tokens"
	if spend_boosts:
		boost_why = "no boost: no payable token within 18\""
	if spend_boosts and not helpers.is_empty():
		for h in helpers:
			boost_pool += int((h as Dictionary)["tokens"])
		boost = AiSpell.plan_boost(boost_value, boost_pool, 0, priced_target)
		boost_sources = _draw_aura_tokens(helpers, boost)
		if boost > 0:
			# Name the reason PRECISELY: the coin-flip clause only gets the credit when the plain
			# token floor would have bought nothing — i.e. the FIRST token's marginal EV sits under
			# it. A fat cast (5 wounds) boosts on the ordinary floor and must not read as one.
			var p_unboosted := AiSpell.cast_success_chance(0, 0, priced_target)
			var first_gain := (AiSpell.cast_success_chance(1, 0, priced_target) - p_unboosted) * boost_value
			if chosen_ev <= 0.0:
				boost_why = "coin-flip boost on an unpriced effect: the spell's tokens are already paid, so the cast is worth landing"
			elif p_unboosted <= AiSpell.COIN_FLIP_P and first_gain <= AiSpell.TOKEN_VALUE_EPS:
				boost_why = ("coin-flip boost: at %.0f%% any positive marginal EV beats holding the token"
					% (p_unboosted * 100.0))
			else:
				boost_why = "boost: marginal EV per token above the token floor"
		else:
			boost_why = "no boost: the next token's marginal EV stays under the token floor"
	# — Interference (the enemy's officially-open counter-choice): auto-planned ONLY in both-AI mode
	#   (the defending AI spends deterministically); in human-vs-AI main prompts the human instead. —
	var interference := 0
	var interference_sources: Array = []
	var enemy_helpers := _aura_casters(human_slot, unit, null)
	if auto_interference and not enemy_helpers.is_empty():
		var ediff: SoloDifficulty = difficulty_by_slot.get(human_slot)
		if ediff == null or ediff.spend_boosts():
			var epool := 0
			for h in enemy_helpers:
				epool += int((h as Dictionary)["tokens"])
			interference = AiSpell.plan_interference(chosen_ev, epool, boost, priced_target)
			interference_sources = _draw_aura_tokens(enemy_helpers, interference)
	# — SPEND (the attempt's cost is paid before the roll — v3.5.1; one try per spell): the caster's
	#   threshold, the helpers' boost tokens, the enemy's interference tokens. —
	var tokens_before := member.casts_current
	member.spend_caster_points(threshold)
	_broadcast_casts(member)
	for src in boost_sources + interference_sources:
		var su := (src as Dictionary)["unit"] as GameUnit
		su.spend_caster_points(int((src as Dictionary)["tokens"]))
		_broadcast_casts(su)
	var p_cast := AiSpell.cast_success_chance(boost, interference, priced_target)
	var target_names: Array = []
	for t in chosen_targets:
		target_names.append(((t as Dictionary)["unit"] as GameUnit).get_name())
	record_decision({"kind": "cast", "unit": member.get_name(),
		"rule": "Solo v3.5.0 'Caster' (D3+X, cycle-to-valid) + Caster(X) %s (4+, boost/interference within 18\")" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(member)),
		"candidates": candidates_rec, "chosen": str(chosen.get("name", "?")),
		"why": ("ev-best pick" if ev_best_pick else ("skip 0-EV" if skip_zero_ev and chosen_ev > 0.0 else "official D3+X cycle")),
		"data": {"d3": d3, "caster_x": caster_x, "targets": ", ".join(PackedStringArray(target_names)),
			"ev": chosen_ev, "boost": boost, "interference": interference, "p_cast": p_cast,
			"boost_pool": boost_pool, "boost_why": boost_why,
			"tokens_before": tokens_before, "tokens_after": member.casts_current}})
	var target_units: Array = []
	for t in chosen_targets:
		target_units.append((t as Dictionary)["unit"])
	# CC-10a: what the core's cast input needs and the table already computed here — who paid the boost and the
	# interference (in draw order), the conduit the cast rides (its unit, or none) with the Shaken ones that sat
	# it out, and the foe slot's eligible interferers. Nothing reads them through a door yet (CC-13).
	var conduit := caster_conduit(member)
	return {"caster": member, "caster_unit": unit, "spell": chosen,
		"name": str(chosen.get("name", "?")), "threshold": threshold,
		"targets": target_units, "ev": chosen_ev, "boost": boost, "interference": interference,
		"target_num": AiSpell.cast_target(boost, interference, priced_target), "base_target": base_target,
		"interference_open": not auto_interference and not enemy_helpers.is_empty(),
		"boost_sources": boost_sources, "interference_sources": interference_sources,
		"conduit": conduit.get("unit"), "conduit_shaken": conduit.get("shaken", []),
		"pools": [[human_slot, enemy_helpers]],
		"tokens_before": tokens_before, "tokens_after": member.casts_current}


## The legal targets of one spell for this caster, EV-ranked best-first: side/count/range from the
## committed entry, distances from the CASTER UNIT's centre (the spell projects from the unit), line
## of sight through the same seam the shoot decision uses (v3.5.1: "a target in line of sight").
## Returns up to target.count entries {unit, ev} (multi-target spells hit the N best). The EV per
## kind fills the officially-open target choice: damage → P2 expected wounds; buff → P3 delta on the
## candidate's own attack; debuff → P3 delta for our attacks against it (or the reduction of ITS
## attack when the penalty lands on the target itself); "castable"-status spells value 0 (still
## legally castable — the official procedure needs only a valid target, not a payoff).
## ALL legal target units of a spell from an arbitrary caster side (spell wave F2: the human
## cast flow highlights these and lets the PLAYER choose; the AI path ranks them by EV below).
## own_slot/other_slot define the perspective — side "friendly" draws from own_slot.
func spell_candidates(unit: GameUnit, entry: Dictionary, own_slot: int, other_slot: int) -> Array:
	var target_spec: Dictionary = entry.get("target", {})
	var side := str(target_spec.get("side", "enemy"))
	var range_in := float(entry.get("range_in", 0))
	var pool_slot: int = own_slot if side == "friendly" else other_slot
	var from := unit_centre(unit)
	# Wave B — Spell Conduit (army-book): "casters within 12\" that are from other friendly
	# units may cast spells as if they were in this model's position" — every friendly
	# conduit bearer within 12\" of the caster is an ALTERNATIVE origin for range + sight.
	# No conduits on the table → origins = [caster] and the walk below is byte-identical.
	var origins: Array = [unit]
	for c0 in army_manager.get_game_units_for_player(own_slot):
		var co := c0 as GameUnit
		if co == null or co == unit or co.is_destroyed() or unit_in_reserve(co):
			continue
		if not (co.has_special_rule("Spell Conduit") \
				or not RulesRegistry.unit_rules_of_primitive(co, "Spell Conduit").is_empty()):
			continue
		# Design #824 §4 PR 1: the reach comes from the rule's OWN range_in param,
		# not the shared hardcoded battery constant (same number today, a
		# divergence the moment the registry value moves; fallback keeps the
		# pre-map byte-identical behaviour).
		if nearest_melee_gap_in(unit, co) <= float(RulesRegistry.unit_param(co,
				"Spell Conduit", "range_in", SPELL_ACCUMULATOR_REACH_IN)):
			origins.append(co)
	var out: Array = []
	for c in army_manager.get_game_units_for_player(pool_slot):
		var cu := c as GameUnit
		if cu == null or cu.is_destroyed() or unit_in_reserve(cu):
			continue
		if cu.has_method("is_attached") and cu.is_attached():
			continue   # a joined hero is part of its host unit — the unit is the target
		# NML-206: range is measured BASE EDGE to base edge (nearest models), not centre-to-centre —
		# the centre reading rejected legal targets on wide units (maintainer live-test finding).
		if cu != unit:
			# Rules 3.6 (D-SPELL-LOS): from EPOCH_73_V36 sight binds only when
			# the entry says so; below the epoch every spell still needs it.
			var sight_required: bool = bool(entry.get("needs_los", false)) \
					or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36
			var reachable := false
			for o in origins:
				var ou := o as GameUnit
				if cu == ou or (nearest_melee_gap_in(ou, cu) <= range_in \
						and (not sight_required or _has_los(ou, cu))):
					reachable = true
					break
			if not reachable:
				continue
		out.append(cu)
	return out


func _spell_targets(unit: GameUnit, member: GameUnit, entry: Dictionary) -> Array:
	var target_spec: Dictionary = entry.get("target", {})
	var count := maxi(int(target_spec.get("count", 1)), 1)
	var cands: Array = []
	for cu in spell_candidates(unit, entry, ai_slot, human_slot):
		cands.append({"unit": cu, "ev": _spell_ev_for(unit, member, entry, cu)})
	if cands.is_empty():
		return []
	cands.sort_custom(func(a, b) -> bool:
		return float((a as Dictionary)["ev"]) > float((b as Dictionary)["ev"]))
	return cands.slice(0, count)


## The EV of one spell against/for ONE candidate unit (the metric that ranks the open target choice).
func _spell_ev_for(unit: GameUnit, _member: GameUnit, entry: Dictionary, cand: GameUnit) -> float:
	var effect: Dictionary = entry.get("effect", {})
	var kind := str(effect.get("kind", ""))
	if str(entry.get("status", "")) != "modeled":
		return 0.0
	if kind == "damage":
		var facets := AiSpell.spell_facets(effect.get("weapon_rules", []), AiActRecorder.rules_epoch)
		var def_ctx := AiEv.ctx_for(cand, false, 0)   # cover irrelevant: spells ignore Cover AND Shielded
		if str((entry.get("target", {}) as Dictionary).get("kind", "unit")) == "model":
			def_ctx["models"] = 1   # "resolved as if the target was a unit of [1]" — no Blast fan-out
		return AiSpell.spell_damage_ev(int(effect.get("hits", 0)), def_ctx, facets)
	if kind == "buff":
		# Buff value = expected delta on the buffed unit's OWN next attack (design §4): the better of
		# its shooting (at its current enemy gap) and its melee swing — D-MAGIC step 2b, parity with
		# the core's #1012 `modifier_cast_ev_of`: a `def_mod` buff is priced in its DEFENSE ROLE
		# (the nearest enemy's attack INTO the bearer, sign-flipped to bearer gain) and SUMMED with
		# the hit leg. Folding def_mod onto the NEAREST ENEMY's own defense priced a friendly +1
		# def buff NEGATIVE, so the table AI never boosted it (the core is right: a def buff helps
		# the bearer when it is attacked). Debuffs keep the whole-modifier fold below, untouched.
		var modifier: Dictionary = effect.get("modifier", {})
		var hit_effect := effect
		if modifier.has("def_mod"):
			hit_effect = effect.duplicate()
			var m := (hit_effect["modifier"] as Dictionary).duplicate()
			m.erase("def_mod")
			hit_effect["modifier"] = m
		var value := _modifier_value_on_attack(cand, hit_effect, false)
		if modifier.has("def_mod"):
			var def_effect := effect.duplicate()
			def_effect["modifier"] = {"def_mod": modifier["def_mod"]}
			value += _modifier_value_on_defense(cand, def_effect)
		return value
	if kind == "debuff":
		if str(effect.get("beneficiary", "")) == "attackers":
			# Our attackers gain the effect against the target: proxy = the ACTIVATING unit's own
			# attack into that target (the nearest attacker the AI controls this activation).
			return _modifier_delta(unit, cand, effect)
		# The penalty lands on the target's OWN attacks. D-MAGIC step 2c: the hit/grant leg picks
		# the mode by BASELINE (max over modes of baseline minus same-mode malus); a `def_mod`
		# debuff lands on the DEFENDER of that attack (= our unit), so folding it there priced a
		# good debuff NEGATIVE — the bug class #1014 fixed for buffs. It is priced from OUR side
		# instead (our nearest unit's attack INTO the target, target's defense worsened) and
		# summed with the hit leg.
		var modifier: Dictionary = effect.get("modifier", {})
		var hit_effect := effect
		if modifier.has("def_mod"):
			hit_effect = effect.duplicate()
			var m := (hit_effect["modifier"] as Dictionary).duplicate()
			m.erase("def_mod")
			hit_effect["modifier"] = m
		var value := _debuff_value_on_target_attack(cand, hit_effect)
		if modifier.has("def_mod"):
			var def_effect := effect.duplicate()
			def_effect["modifier"] = {"def_mod": modifier["def_mod"]}
			value += _debuff_value_on_target_defense(cand, def_effect)
		return value
	return 0.0


## P3 wrapper: the EV delta `effect` causes on `attacker`'s attack into `defender` (shooting at the
## current gap when it has ranged reach, else its melee swing).
func _modifier_delta(attacker: GameUnit, defender: GameUnit, effect: Dictionary) -> float:
	var weapons := _unit_weapons(attacker)
	var att := AiEv.ctx_for(attacker, false, 0)
	var def_ctx := AiEv.ctx_for(defender, majority_in_cover(defender), 0)
	var dist := MoveIntent.distance_inches(unit_centre(attacker), unit_centre(defender))
	var ranged := AiEv.stamp_sergeant(filter_limited(attacker, AiShooting.profiles_in_range(weapons, dist)), attacker)
	if not ranged.is_empty():
		return AiSpell.spell_modifier_delta(ranged, att, def_ctx, effect, true, dist, false)
	var melee := AiEv.stamp_sergeant(filter_limited(attacker, AiShooting.melee_profiles(weapons)), attacker)
	return AiSpell.spell_modifier_delta(melee, att, def_ctx, effect, false, 0.0, true)


## The nearest live enemy of `cand` on the relevant side (`flip_sides`: for a debuff ON an enemy
## unit, "its enemy" is OUR side's nearest unit). Shared by both modifier-value wrappers; the gap
## the caller needs is the centre distance to the returned unit (deterministic).
func _nearest_enemy_by_slot(cand: GameUnit, flip_sides: bool) -> GameUnit:
	var enemy_slot: int = human_slot if not flip_sides else ai_slot
	var nearest: GameUnit = null
	var best := INF
	for e in army_manager.get_game_units_for_player(enemy_slot):
		var eu := e as GameUnit
		if eu == null or eu.is_destroyed() or unit_in_reserve(eu):
			continue
		if eu.has_method("is_attached") and eu.is_attached():
			continue
		var d := MoveIntent.distance_inches(unit_centre(cand), unit_centre(eu))
		if d < best:
			best = d
			nearest = eu
	return nearest


## The value of a modifier/grant on `cand`'s OWN attack (vs its nearest enemy): max of the shooting
## delta (when in reach) and the melee delta. `flip_sides` evaluates the effect on an ENEMY unit's
## attack (debuffs on the target itself) — the enemy of that unit is then OUR side's nearest unit.
func _modifier_value_on_attack(cand: GameUnit, effect: Dictionary, flip_sides: bool) -> float:
	var nearest := _nearest_enemy_by_slot(cand, flip_sides)
	if nearest == null:
		return 0.0
	var best := MoveIntent.distance_inches(unit_centre(cand), unit_centre(nearest))
	var weapons := _unit_weapons(cand)
	var att := AiEv.ctx_for(cand, false, 0)
	var def_ctx := AiEv.ctx_for(nearest, majority_in_cover(nearest), 0)
	var ranged := AiEv.stamp_sergeant(filter_limited(cand, AiShooting.profiles_in_range(weapons, best)), cand)
	var shoot_delta := AiSpell.spell_modifier_delta(ranged, att, def_ctx, effect, true, best, false) \
		if not ranged.is_empty() else 0.0
	var melee := AiEv.stamp_sergeant(filter_limited(cand, AiShooting.melee_profiles(weapons)), cand)
	var melee_delta := AiSpell.spell_modifier_delta(melee, att, def_ctx, effect, false, 0.0, true) \
		if not melee.is_empty() else 0.0
	return maxf(shoot_delta, melee_delta)


## D-MAGIC step 2b (parity with the core's #1012 `modifier_cast_ev_of`): the DEFENSE-ROLE leg of a
## `def_mod` buff — the nearest enemy's attack INTO the bearer (its shooting at the current gap and
## its melee swing, the better of the two = the bearer's larger damage reduction), sign-flipped from
## the attacker's delta to bearer gain: `maxf(-shoot, -melee)`, the core's `(-sh).max(-ml)`. A maxf
## over the ATTACKER's deltas would pick the empty mode's 0.0 and price every def buff 0.
func _modifier_value_on_defense(cand: GameUnit, effect: Dictionary, flip_sides: bool = false) -> float:
	var nearest := _nearest_enemy_by_slot(cand, flip_sides)
	if nearest == null:
		return 0.0
	var best := MoveIntent.distance_inches(unit_centre(nearest), unit_centre(cand))
	var weapons := _unit_weapons(nearest)
	var att := AiEv.ctx_for(nearest, false, 0)
	var def_ctx := AiEv.ctx_for(cand, majority_in_cover(cand), 0)
	var ranged := AiEv.stamp_sergeant(filter_limited(nearest, AiShooting.profiles_in_range(weapons, best)), nearest)
	var shoot_delta := AiSpell.spell_modifier_delta(ranged, att, def_ctx, effect, true, best, false) \
		if not ranged.is_empty() else 0.0
	var melee := AiEv.stamp_sergeant(filter_limited(nearest, AiShooting.melee_profiles(weapons)), nearest)
	var melee_delta := AiSpell.spell_modifier_delta(melee, att, def_ctx, effect, false, 0.0, true) \
		if not melee.is_empty() else 0.0
	return maxf(-shoot_delta, -melee_delta)


## D-MAGIC step 2c: how much WORSE the TARGET's own attack (its hit/grant leg) gets from `effect`
## — the max over the target's USABLE attack modes of (its baseline EV into our nearest unit minus
## the SAME mode's EV with the malus), i.e. pick the mode by baseline, then take that mode's delta
## (for a hit malus the deltas scale with the baseline, so this is also the max delta). The old
## maxf(shoot_delta, melee_delta) was built for BUFFS (best improvement); for a debuff's negative
## deltas it picks the mode that LOSES LEAST, and an empty ranged mode's hard-coded 0.0 masked the
## melee leg (a CCW-only target priced -0.0 at any gap). An empty ranged mode is not a mode; the
## melee mode only counts when the target can actually strike ("Who Can Strike",
## striking_models_for). BOTH modes unusable (e.g. a CCW-only target out of strike reach) is
## legitimately 0.0 — a target that cannot attack us cannot be made worse.
func _debuff_value_on_target_attack(cand: GameUnit, effect: Dictionary) -> float:
	var nearest := _nearest_enemy_by_slot(cand, true)
	if nearest == null:
		return 0.0
	var best := MoveIntent.distance_inches(unit_centre(cand), unit_centre(nearest))
	var weapons := _unit_weapons(cand)
	var att := AiEv.ctx_for(cand, false, 0)
	var def_ctx := AiEv.ctx_for(nearest, majority_in_cover(nearest), 0)
	var value := -INF
	var ranged := AiEv.stamp_sergeant(filter_limited(cand, AiShooting.profiles_in_range(weapons, best)), cand)
	if not ranged.is_empty():
		value = maxf(value, -AiSpell.spell_modifier_delta(ranged, att, def_ctx, effect, true, best, false))
	var melee := AiEv.stamp_sergeant(filter_limited(cand, AiShooting.melee_profiles(weapons)), cand)
	if not melee.is_empty() and striking_models_for(cand, nearest) > 0:
		value = maxf(value, -AiSpell.spell_modifier_delta(melee, att, def_ctx, effect, false, 0.0, true))
	return 0.0 if value == -INF else value


## D-MAGIC step 2c: the DEFENSE-ROLE leg of a `def_mod` DEBUFF — the mirror of #1014's def-buff
## leg. The malus lands on the DEFENDER of the target's attack (= our unit), so it must be priced
## from OUR side: our nearest unit's attack INTO the target with the target's defense worsened
## (the `def_mod` term in AiSpell.spell_modifier_delta), sign = caster gain. Mode = the one with
## the larger damage gain (the def-buff leg's maxf(-shoot, -melee), sign-flipped); an empty mode
## is not a mode, and the melee mode only counts when our unit can actually strike the target
## ("Who Can Strike", striking_models_for). Both modes unusable → 0.0.
func _debuff_value_on_target_defense(cand: GameUnit, effect: Dictionary) -> float:
	var striker := _nearest_enemy_by_slot(cand, true)
	if striker == null:
		return 0.0
	var best := MoveIntent.distance_inches(unit_centre(striker), unit_centre(cand))
	var weapons := _unit_weapons(striker)
	var att := AiEv.ctx_for(striker, false, 0)
	var def_ctx := AiEv.ctx_for(cand, majority_in_cover(cand), 0)
	var value := -INF
	var ranged := AiEv.stamp_sergeant(filter_limited(striker, AiShooting.profiles_in_range(weapons, best)), striker)
	if not ranged.is_empty():
		value = maxf(value, AiSpell.spell_modifier_delta(ranged, att, def_ctx, effect, true, best, false))
	var melee := AiEv.stamp_sergeant(filter_limited(striker, AiShooting.melee_profiles(weapons)), striker)
	if not melee.is_empty() and striking_models_for(striker, cand) > 0:
		value = maxf(value, AiSpell.spell_modifier_delta(melee, att, def_ctx, effect, false, 0.0, true))
	return 0.0 if value == -INF else value


## The caster units of `slot` holding spell tokens within the 18" boost/interference aura of
## `caster_unit`, in line of sight (v3.5.1: "Models within 18\" in line of sight of the caster's
## unit may spend any number of spell tokens"); from rules 3.6 (EPOCH_73_V36, lead ruling D-SPELL-LOS)
## the reach alone decides, seen or not. `exclude` drops the casting member itself (the ±1
## comes from OTHER models). Returns [{unit, tokens}] nearest-first (a deterministic draw order).
const SPELL_ACCUMULATOR_REACH_IN := 12.0   # wave B: the battery's own lend radius

func _aura_casters(slot: int, caster_unit: GameUnit, exclude: GameUnit) -> Array:
	var aura_in := float(RulesRegistry.unit_param(caster_unit, "Caster", "aura_in", AiSpell.AURA_RANGE_IN))
	var from := unit_centre(caster_unit)
	var out: Array = []
	# X3 (test game 2, B7): an ATTACHED caster hero appears TWICE in this walk — through its host's
	# member list AND as its own game_units entry — so the boost/interference pool offered more
	# tokens than existed and the draw "spent" phantom ones. Dedup by instance (a blanket skip of
	# attached entries would lose the hero of a destroyed host, which only its own entry reaches).
	var seen := {}
	for c in army_manager.get_game_units_for_player(slot):
		var cu := c as GameUnit
		if cu == null or cu.is_destroyed() or unit_in_reserve(cu):
			continue
		var members: Array = [cu]
		if cu.has_method("get_attached_heroes"):
			members = members + cu.get_attached_heroes()
		for m in members:
			var member := m as GameUnit
			if member == null or member == exclude or member.get_alive_count() == 0:
				continue
			if seen.has(member.get_instance_id()):
				continue
			# Wave B — Spell Accumulator: a token battery joins the pool too ("casters from
			# other friendly units within 12\" may spend this model's accumulator tokens as
			# if they were their own"); its reach is the rule's own 12\", not the caster aura.
			var is_battery: bool = member.has_special_rule("Spell Accumulator") \
					or not RulesRegistry.unit_rules_of_primitive(member, "Spell Accumulator").is_empty()
			if (not member.is_caster() and not is_battery) or member.casts_current <= 0:
				continue
			# NML-936 (v3.5.3 audit): "Friendly casters may only use this rule if this unit isn't
			# Shaken". The battery's own params carried that condition all along, but nothing read
			# it — a Shaken battery kept feeding everyone else's spells. Only the lending the
			# BATTERY rule grants is blocked; a real caster's own tokens are not this rule's.
			if not member.is_caster() and is_battery and not lending_blocked_by_shaken(member).is_empty():
				continue
			seen[member.get_instance_id()] = true
			var d := MoveIntent.distance_inches(from, unit_centre(member if member.models.size() > 0 else cu))
			if d > (SPELL_ACCUMULATOR_REACH_IN if (is_battery and not member.is_caster()) else aura_in):
				continue
			if cu != caster_unit and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 \
					and not _has_los(caster_unit, cu):
				continue
			out.append({"unit": member, "tokens": member.casts_current, "d": d})
	out.sort_custom(func(a, b) -> bool:
		return float((a as Dictionary)["d"]) < float((b as Dictionary)["d"]))
	return out


## NML-936 (v3.5.3 audit) — the token-lending rule that is DEAD on `member` because it is Shaken
## ("Friendly casters may only use this rule if this unit isn't Shaken"). Returns the blocking
## rule's NAME so a caller can name the refusal in the battle log, or "" when nothing blocks it.
## The pool builder and the log read this one predicate, so the line can never drift from the pool.
static func lending_blocked_by_shaken(member: GameUnit) -> String:
	if member == null or not member.is_shaken:
		return ""
	for e in RulesRegistry.unit_rules_of_primitive(member, "Spell Accumulator"):
		var ed := e as Dictionary
		if bool((ed.get("params", {}) as Dictionary).get("requires_not_shaken", false)):
			return str(ed["name"])
	return ""


## NML-936 — every token battery of `slot` whose stock the pool refuses because the unit is
## Shaken, as [{unit, rule}]. main names them in the battle log so a boost that came out smaller
## than expected is answerable from the log instead of looking like a bug.
func shaken_lenders(slot: int) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for c in army_manager.get_game_units_for_player(slot):
		var cu := c as GameUnit
		if cu == null or cu.is_destroyed() or unit_in_reserve(cu):
			continue
		var members: Array = [cu]
		if cu.has_method("get_attached_heroes"):
			members = members + cu.get_attached_heroes()
		for m in members:
			var member := m as GameUnit
			if member == null or member.get_alive_count() == 0 or member.casts_current <= 0:
				continue
			if member.is_caster():
				continue
			var rule := lending_blocked_by_shaken(member)
			if not rule.is_empty():
				out.append({"unit": member, "rule": rule})
	return out


## Distribute a total token spend across the aura helpers nearest-first. Returns [{unit, tokens}]
## for the units that actually pay (deterministic; the caller spends them).
static func _draw_aura_tokens(helpers: Array, total: int) -> Array:
	var out: Array = []
	var left := total
	for h in helpers:
		if left <= 0:
			break
		var hd := h as Dictionary
		var take: int = mini(int(hd["tokens"]), left)
		if take > 0:
			out.append({"unit": hd["unit"], "tokens": take})
			left -= take
	return out


## Sum of the ranked targets' EVs (multi-target spells add up — each picked unit takes the effect).
static func _targets_ev(targets: Array) -> float:
	var total := 0.0
	for t in targets:
		total += float((t as Dictionary)["ev"])
	return total


## Broadcast a unit's token count to MP peers (the same seam the manual casts dialog uses).
func _broadcast_casts(member: GameUnit) -> void:
	if network_manager != null and network_manager.has_method("broadcast_unit_casts"):
		network_manager.broadcast_unit_casts(member)


## Rigid move toward `goal_world`, capped at `inches`, table-clamped; Difficult terrain on the straight path
## halves it. Loose units steer around walls via MovementPlanner (regiments keep the rigid block slide).
## Returns the number of alive models whose path crossed Dangerous terrain (main rolls the real tests).
func _move_toward(unit: GameUnit, goal_world: Vector3, inches: float, allow_contact: bool,
		charge_target: GameUnit = null) -> int:
	if is_zero_approx(inches):
		return 0
	return _execute_move(unit, _clamp_to_bounds(goal_world), inches, allow_contact, charge_target)


## Post-melee separation move (GF Advanced Rules v3.5.1 p.9 "Consolidation Moves": "If neither of the
## units was destroyed, then the charging unit must move back by 1” (if possible)"): back the charger
## straight away from the defender by MELEE_SEPARATION_IN. Returns the Dangerous-crossing model count;
## publishes last_move_paths so the separation replays as a visible corridor.
func separate_from_melee(charger: GameUnit, defender_centre: Vector3) -> int:
	_door_kind = CoreActivation.KIND_SEPARATION   # the move door reads the book's 1" back-off from the unit it fought
	var dang := _move_away(charger, defender_centre, MELEE_SEPARATION_IN)
	_door_kind = CoreActivation.CAP_ADVANCE
	return dang


## Where the unit's models (host + joined heroes) stand now — the "before" of `chain_moved_since`.
func chain_positions(unit: GameUnit) -> Array:
	return _positions_of(_moving_models(unit))


## True when any model of the unit's chain stands somewhere else than in `before` (taken with `chain_positions`;
## the move executor's own 0.0005 m "nothing moved" threshold). `_execute_move` publishes its route in
## `last_move_paths` even when the placement gate then hands every model back to its start (a dense rank has no
## legal end spot for the per-model flow), so "a route was published" does not mean "the unit moved": the
## consolidation log reads this instead and says what really happened.
func chain_moved_since(unit: GameUnit, before: Array) -> bool:
	var now := _positions_of(_moving_models(unit))
	if now.size() != before.size():
		return true
	for i in range(now.size()):
		if ((now[i] as Vector3) - (before[i] as Vector3)).length() > 0.0005:
			return true
	return false


## Winner consolidation (GF Advanced Rules v3.5.1 p.9: the enemy unit was destroyed in melee → the survivor
## "may move by up to 3”") — round 7, finding 4. A MAY, so the AI takes it when it helps: EV-aware goal =
## the nearest objective this side doesn't control (seize-range progress wins games), else the nearest
## living enemy (sets up the next charge/volley). No goal → the unit stays (the honest "may"). Slot-aware
## (reads the unit's OWN player_id), so the arena's defender consolidates toward ITS enemy, never its own
## side. Returns the Dangerous-crossing model count; last_move_paths carries the replay corridor.
func consolidate_after_melee_win(unit: GameUnit) -> int:
	if unit == null or unit.get_alive_count() <= 0:
		return 0
	# The consolidating unit may be the DEFENDER — the side the controller currently calls human_slot
	# (both-AI arena) — while the objective seam (_nearest_uncontrolled_objective) is ai/human oriented.
	# Flip the orientation to the unit's OWN side for the goal choice, restore after (non-destructive,
	# the same probe pattern as _solo_side_has_eligible).
	var prev_ai := ai_slot
	var prev_human := human_slot
	var own_pid: int = int(unit.unit_properties.get("player_id", ai_slot))
	if own_pid != ai_slot:
		ai_slot = own_pid
		human_slot = prev_ai
	var centre := unit_centre(unit)
	var goal := _nearest_uncontrolled_objective(centre, unit)
	var why := "toward objective"
	if goal == NO_OBJECTIVE:
		var enemy := _nearest_enemy_of(unit)
		if enemy == null:
			ai_slot = prev_ai
			human_slot = prev_human
			last_move_paths = []
			return 0
		goal = unit_centre(enemy)
		why = "toward next target"
	var before := chain_positions(unit)
	var dang := _move_toward(unit, goal, CONSOLIDATION_WIN_IN, false)
	ai_slot = prev_ai
	human_slot = prev_human
	face_nearest_enemy(unit)
	record_decision({"kind": "consolidate", "unit": unit.get_name(),
		"rule": "%s consolidation: enemy destroyed in melee — the survivor may move up to 3\"" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": why, "why": "melee winner consolidation",
		"data": {"band_in": CONSOLIDATION_WIN_IN, "moved": chain_moved_since(unit, before)}})
	return dang


# === AI coordination — friendly line-of-fire yielding (round 7, finding 6, FIRST SLICE) =============
# "Small units yield space to bigger ones": a cheap mover side-steps rather than PARKING in a bigger,
# not-yet-activated friendly shooter's line of fire — when an equally-good position exists. Deliberately
# narrow: end-position awareness only (the route itself may still cross a lane — models keep moving),
# nearest-enemy proxy for the friend's intended target, centre-line corridors. The wider role-aware
# coordination (screening, focus-fire lanes, terrain-anchored roles) is documented as future work in
# docs/SOLO_AI_RULES_COVERAGE.md.

const LANE_CLEAR_MARGIN_IN := 1.0            # clearance beyond the mover's footprint radius
const LANE_OFFSET_STEPS_IN: Array[float] = [2.0, 4.0]   # lateral side-step magnitudes tried, small first
const LANE_PROGRESS_TOL_IN := 1.0            # a side-step may cost at most this much goal progress
const LANE_TARGET_SLACK_IN := 2.0            # corridor counts while the friend's target is near its range


## PURE lane-yield decision (unit-agnostic: pass metres or inches consistently). `corridors` =
## [{a: Vector2, b: Vector2, friend: String}] — friendly shooter centre → its intended target centre.
## The mover's END anchor (centre advanced toward `goal`, capped at `band`) must keep `clear` distance
## from every corridor segment; when it doesn't, lateral offsets of the GOAL are tried (smallest first,
## +perp then -perp — deterministic) and the first candidate that clears every corridor while losing at
## most `progress_tol` of forward progress wins. Returns {goal, yielded, offset, friend}.
static func yielded_goal_2d(centre: Vector2, goal: Vector2, band: float, corridors: Array,
		clear: float, offsets: Array, progress_tol: float) -> Dictionary:
	var to_goal := goal - centre
	if to_goal.length() < 0.0001 or corridors.is_empty():
		return {"goal": goal, "yielded": false, "offset": 0.0, "friend": ""}
	var dirn := to_goal.normalized()
	var end := centre + dirn * minf(band, to_goal.length())
	var blocked_idx := _nearest_corridor(end, corridors)
	if blocked_idx < 0 or _corridor_distance(end, corridors[blocked_idx]) >= clear:
		return {"goal": goal, "yielded": false, "offset": 0.0, "friend": ""}
	var base_progress := (end - centre).dot(dirn)
	var perp := Vector2(-dirn.y, dirn.x)
	for mag in offsets:
		for side in [1.0, -1.0]:
			var g2: Vector2 = goal + perp * (float(mag) * side)
			var to2 := g2 - centre
			if to2.length() < 0.0001:
				continue
			var end2 := centre + to2.normalized() * minf(band, to2.length())
			var ok := true
			for c in corridors:
				if _corridor_distance(end2, c as Dictionary) < clear:
					ok = false
					break
			if not ok:
				continue
			if (end2 - centre).dot(dirn) < base_progress - progress_tol:
				continue   # the side-step gives up too much progress — not an "equivalent position"
			return {"goal": g2, "yielded": true, "offset": float(mag) * side,
				"friend": str((corridors[blocked_idx] as Dictionary).get("friend", ""))}
	return {"goal": goal, "yielded": false, "offset": 0.0, "friend": ""}


static func _corridor_distance(p: Vector2, corridor: Dictionary) -> float:
	return MovementPlanner.point_seg_distance(p, corridor.get("a", Vector2.ZERO), corridor.get("b", Vector2.ZERO))


static func _nearest_corridor(p: Vector2, corridors: Array) -> int:
	var best := -1
	var best_d := INF
	for i in range(corridors.size()):
		var d := _corridor_distance(p, corridors[i] as Dictionary)
		if d < best_d:
			best_d = d
			best = i
	return best


## The fire corridors this mover must respect (world XZ metres): one segment per friendly unit that
## (a) has NOT yet activated (its shot is still to come), (b) has ranged weapons with its nearest enemy
## around range, and (c) represents an EQUAL-OR-BIGGER investment than the mover (points; alive-model
## count when points are absent) — the "small/cheap units defer" rule. The friend's intended target is
## approximated by its nearest enemy (the official solo targeting default).
func _friendly_fire_corridors(mover: GameUnit) -> Array:
	var out: Array = []
	if army_manager == null or mover == null:
		return out
	var own_pid: int = int(mover.unit_properties.get("player_id", 0))
	var mover_weight: int = mover.get_cost() if mover.get_cost() > 0 else mover.get_alive_count()
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or gu == mover or gu.is_destroyed() or gu.is_shaken or unit_in_reserve(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) != own_pid or gu.is_activated:
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		var rng_in: int = AiArchetype.max_range_inches(_unit_weapons(gu))
		if rng_in <= 0:
			continue
		var friend_weight: int = gu.get_cost() if gu.get_cost() > 0 else gu.get_alive_count()
		if friend_weight < mover_weight:
			continue   # the mover outweighs this friend — the smaller unit defers, not us
		var target := _nearest_enemy_of(gu)
		if target == null:
			continue
		var fc := unit_centre(gu)
		var tc := unit_centre(target)
		if MoveIntent.distance_inches(fc, tc) > float(rng_in) + LANE_TARGET_SLACK_IN:
			continue   # its target is way out of range — no live lane to protect
		out.append({"a": Vector2(fc.x, fc.z), "b": Vector2(tc.x, tc.z), "friend": gu.get_name()})
	return out


## The nearest living enemy unit measured from `unit`'s OWN side (player_id), not from the controller's
## current ai/human orientation — consolidation runs for defenders too (both-AI arena), where the acting
## side and `unit`'s side differ. Reserve units are off-table; attached heroes are part of their host.
func _nearest_enemy_of(unit: GameUnit) -> GameUnit:
	if army_manager == null or unit == null:
		return null
	var own_pid: int = int(unit.unit_properties.get("player_id", 0))
	var from := unit_centre(unit)
	var best: GameUnit = null
	var best_d := INF
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) == own_pid:
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		var d := MoveIntent.distance_inches(from, unit_centre(gu))
		if d < best_d:
			best_d = d
			best = gu
	return best


## Rigid move directly AWAY from `from_world` by `inches` (the shooter "stay at range edge" step), clamped.
func _move_away(unit: GameUnit, from_world: Vector3, inches: float) -> int:
	if is_zero_approx(inches):
		return 0
	var centre := unit_centre(unit)
	var goal := centre + (centre - _clamp_to_bounds(from_world))
	return _execute_move(unit, _clamp_to_bounds(goal), inches, false)


## Shared move executor — rule-true, glass-clear movement:
##   • Difficult terrain (GF Advanced Rules v3.5.1 p.11: "If any model in a unit moves in or through
##     difficult terrain at any point of its move, then all models in the unit may not move more than 6”
##     for that movement."): the planner first tries to go AROUND difficult terrain at the FULL band
##     (solo overlay p.57: AI units "must always move around it" unless the destination lies inside);
##     only when the actual planned route still crosses difficult terrain does the 6" CAP apply and the
##     move is re-planned through it. This replaces the former ×0.5 halving, which matched the rule only
##     for a 12" band. Strider/Flying are exempt (p.14/p.13, wave 3).
##   • Distance truth (p.7: "no part of their bases move further than the total movement distance"):
##     every model's ACTUAL polyline is measured and trimmed to the granted budget — the drawn corridor
##     length always equals the distance moved.
##   • Dangerous tests count the models whose actual route crossed dangerous cells (Flying ignores, p.13).
## A non-moving activation still tests each model whose base is in Dangerous terrain.
func _dangerous_standing_counts(unit: GameUnit) -> Dictionary:
	var models := 0
	var dice := 0
	if is_aircraft(unit) or unit_in_reserve(unit) \
			or (army_manager != null and army_manager.transport_of(unit) != null):
		return {"models": models, "dice": dice}
	var debuffed: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_27_TERRAIN_DEBUFF \
		and _chain_has_special_rule(unit, "Dangerous Terrain")
	if unit.has_special_rule("Flying"):
		return {"models": models, "dice": dice}
	for raw in _moving_models(unit):
		var model := raw as ModelInstance
		if debuffed or (terrain_type_at.is_valid() and TerrainRules.base_in_terrain(
				model.node.global_position, model_base_radius_m(model), terrain_type_at,
				TerrainRules.is_dangerous)):
			models += 1
			dice += maxi(1, int(model.wounds_max))
	# UX-20 (EPOCH_73_V36, rules 3.6): one model in it is enough - the whole joined unit takes ONE test.
	if models > 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		dice = OPRArmyManager.dangerous_dice_for(unit)
	return {"models": models, "dice": dice}


## Toll gate of the stall escalation's THROUGH-plan (same currency as charge_dangerous_toll): Tough-weighted
## dangerous dice / 6 of the models whose route crosses DANGEROUS ground, against max(1.0, 10 % of the unit's
## current wounds). Returns {refused, toll, cap, note}; note "" = the route crosses nothing. A move the player
## ordered (`player_ordered`) is only reported, never refused.
func through_toll_verdict(models: Array, trails: Array, trail_radii_m: Array, unit_name: String,
		player_ordered: bool) -> Dictionary:
	var out := {"refused": false, "toll": 0.0, "cap": 0.0, "note": ""}
	var dice := 0
	var flags := _dangerous_trail_flags(trails, trail_radii_m)
	for i in range(models.size()):
		if i < flags.size() and bool(flags[i]):
			dice += maxi(1, int((models[i] as ModelInstance).wounds_max))
	if dice == 0:
		return out
	# UX-21 (EPOCH_73_V36, rules 3.6): the whole joined unit tests once, for the wounds it has left.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		dice = OPRArmyManager.dangerous_dice_for((models[0] as ModelInstance).unit)
	var wounds_now := 0
	for m in models:
		wounds_now += maxi(0, int((m as ModelInstance).wounds_current))
	var toll := float(dice) / 6.0
	var cap := maxf(1.0, 0.1 * float(wounds_now))
	out["toll"] = toll
	out["cap"] = cap
	if toll >= cap and not player_ordered:
		out["refused"] = true
		out["note"] = "%s: no crossing through DANGEROUS ground - expected toll %.1f wounds >= cap %.1f" % [unit_name, toll, cap]
	elif toll >= cap:
		out["note"] = "%s: crossing DANGEROUS ground as ordered - expected toll %.1f wounds >= cap %.1f" % [unit_name, toll, cap]
	else:
		out["note"] = "%s: crossing DANGEROUS ground - expected toll %.1f wounds < cap %.1f" % [unit_name, toll, cap]
	return out


func _unit_wounds_now(models: Array) -> int:
	var n := 0
	for m in models:
		n += maxi(0, int((m as ModelInstance).wounds_current))
	return n


## Moves the host's models AND its attached heroes' as ONE formation (GF v3.5.1 "Hero"). Publishes
## last_move_paths ({model, path, radius_m}) + last_move_budget_in for the corridor presentation.
## Returns the Dangerous-crossing model count (main rolls the real tests).
func _execute_move(unit: GameUnit, goal: Vector3, inches: float, allow_contact: bool,
		charge_target: GameUnit = null) -> int:
	last_dangerous_dice = 0
	last_dangerous_unstable_unit = null
	last_move_toll_note = ""
	if core_move_door and not _player_move and _move_seam_on() and _core_has_board():
		return _door_move(unit, goal, inches, allow_contact, charge_target)
	var models := _moving_models(unit)
	var positions := _positions_of(models)
	if positions.is_empty():
		return 0
	var flying: bool = unit.has_special_rule("Flying")
	var ignores_difficult: bool = flying or unit.has_special_rule("Strider")
	# EPOCH_27_TERRAIN_DEBUFF (sweep A, rows Dangerous/Difficult Terrain Debuff): a rule the
	# unit CARRIES bites the same way the cell it crosses does — the once-per-move Dangerous
	# test (p.12) and the p.11 difficult cap. Below the gate the debuff stays inert.
	var debuffs_on: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_27_TERRAIN_DEBUFF
	var difficult_debuff: bool = debuffs_on and _chain_has_special_rule(unit, "Difficult Terrain")
	var dangerous_debuff: bool = debuffs_on and _chain_has_special_rule(unit, "Dangerous Terrain")
	var reach := inches
	var own_r_m := _move_base_radius_m(models)   # base radius for the EDGE-AWARE destination-terrain tests (finding 6)
	# Coherency baseline at activation START (coherency batch): MOVEMENT must never CREATE a tear —
	# but a unit that already starts torn (casualties, a legacy save) keeps its best-effort move
	# instead of freezing in the hold-invariant below. (A regroup-by-goal override was tried and
	# reverted: the rigid unit delta cannot walk individual stragglers home, it only vetoed the
	# real move — deploy-side repair keeps units from ever STARTING torn instead.)
	var chain_in: float = CoherencyChecker.book_chain_in(unit)
	var start_coherent: bool = allow_contact or models.size() <= 1 \
		or _config_coherent_world(models, positions, chain_in)
	# Pass 1: full band, going AROUND difficult terrain — unless the unit ignores it or its destination
	# lies inside difficult terrain (objective/charge into a forest — the p.57 overlay exceptions).
	var avoid: bool = not ignores_difficult and not _targets_in_difficult(positions, goal, reach, own_r_m)
	# DANGEROUS terrain is also routed AROUND when a clear path exists (field-test finding 4). Only Flying
	# ignores it (Strider ignores Difficult but NOT Dangerous — GF/AoF v3.5.1 p.13/p.14); if the destination
	# itself is dangerous, going around is impossible, so the model routes in and takes its dangerous test.
	# #3090 (EPOCH_93_DANGER_RULES_RIDER, core twin `plain_move_fresh`): a plain move reads the unit's GOAL, not one model's
	# rigid corner; a charge keeps the per-model test (its front models must reach a target standing in it).
	var danger_avoid: bool = not allow_contact and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_93_DANGER_RULES_RIDER
	var goal_in_danger: bool = not flying and (_goal_in_dangerous(positions, goal, reach, own_r_m) if danger_avoid
		else _targets_in_dangerous(positions, goal, reach, own_r_m))
	var avoid_dangerous: bool = not flying and not goal_in_danger
	# Rules 3.6 ruins: the delta _plan_positions judges, to NAME the regime in the move record.
	var delta0 := _clamp_delta_to_bounds(positions, MoveIntent.plan_unit_move(positions, goal, reach))
	var unstable_long := _long_unstable_move(unit, delta0)
	var goal_in_unstable := unstable_long and _rigid_targets_unstable(positions, delta0, own_r_m)
	var stall_through := false   # the stall escalation's through-plan was accepted (logged as the dangerous_why cause)
	var trails: Array = []
	var trail_radii_m: Array = []
	for m in models:
		trail_radii_m.append(model_base_radius_m(m as ModelInstance))
	var new_positions := _plan_move(unit, models, positions, goal, reach, allow_contact, avoid, avoid_dangerous, trails, charge_target)
	var capped := false
	if not ignores_difficult and (_trails_cross_difficult(trails, trail_radii_m) or difficult_debuff):
		# The actual route enters difficult terrain → the 6" cap applies (p.11); re-plan through it so the
		# budget math and the drawn corridor agree. Dangerous is STILL routed around on this pass.
		reach = minf(inches, DIFFICULT_MOVE_CAP_IN)
		capped = true
		trails = []
		new_positions = _plan_move(unit, models, positions, goal, reach, allow_contact, false, avoid_dangerous, trails, charge_target)
	# #3090 (EPOCH_93_DANGER_RULES_RIDER, core twin `Move::execute`): a plan that still crosses Dangerous ground first tries
	# a sideways goal shift, then stopping short (`_danger_detour`). A player's order is never re-aimed.
	var route_kinds: Array = _dangerous_trail_kinds(trails, trail_radii_m) \
		if danger_avoid and avoid_dangerous and not flying and not _player_move else []
	if route_kinds.any(func(k: int) -> bool: return k != TRAIL_CLEAR):
		var det := _danger_detour(unit, models, positions, goal, delta0, reach, avoid and not capped,
			not ignores_difficult and not capped, trail_radii_m, charge_target,
			"Dangerous ground" if route_kinds.has(TRAIL_DANGEROUS) else "Unstable ruins")
		if not det.is_empty():
			goal = det["goal"]
			reach = float(det["reach"])
			new_positions = det["positions"]
			trails = det["trails"]
	# STALL ESCALATION as its OWN gate, not an elif (Windows playtest bug 4b): chained behind the
	# difficult-cap branch it was UNREACHABLE whenever that branch fired — and the capped re-plan still
	# avoids DANGEROUS cells, so a route hard-blocked by a dangerous field kept its bounded-search stub and
	# the unit ended at ~0" ("GATE-COLLAPSE ... avoid_dang=true" in every diagnosed case). Running it after
	# BOTH pass-1 variants lets the through-plan (difficult 6" cap + dangerous tests, both legal) rescue.
	if not allow_contact and (avoid or avoid_dangerous) \
			and stall_progress_m(positions, new_positions, goal) < reach * INCHES_TO_METERS * STALL_REPLAN_FRACTION:
		# STALL ESCALATION (round 7, finding 2): routing AROUND difficult/dangerous terrain hemmed the unit
		# in (avoided cells walling its start) and the whole move collapsed to a token step — the maintainer's
		# "half an inch toward something". Going THROUGH is always legal — difficult costs the 6" cap (p.11),
		# dangerous costs the tests (p.12) — and a unit that decided to advance must actually cover distance
		# unless genuinely blocked. Keep the through-plan only when it really gets further.
		var t2: Array = []
		var p2 := _plan_move(unit, models, positions, goal, reach, allow_contact, false, false, t2, charge_target)
		var r2 := reach
		if not ignores_difficult and (_trails_cross_difficult(t2, trail_radii_m) or difficult_debuff):
			r2 = minf(inches, DIFFICULT_MOVE_CAP_IN)
			t2 = []
			p2 = _plan_move(unit, models, positions, goal, r2, allow_contact, false, false, t2, charge_target)
		var through_ok := _achieved_m(positions, p2) > _achieved_m(positions, new_positions) + 0.01
		if through_ok and not flying:
			# Toll gate (playtest 14.10.): AI-planned moves only. A move the PLAYER ordered is never overridden.
			var verdict := through_toll_verdict(models, t2, trail_radii_m, unit.get_name(), _player_move)
			if str(verdict["note"]) != "":
				last_move_toll_note = str(verdict["note"])
			if bool(verdict["refused"]):
				through_ok = false
		if through_ok:
			reach = r2
			new_positions = p2
			trails = t2
			avoid = false   # the move goes through — the decision record's label follows suit
			avoid_dangerous = false   # NML-1027 wave: retries must keep the accepted THROUGH regime
			stall_through = true
	# Distance truth (p.7): no model's polyline may exceed the granted budget — the coherency easing is
	# best-effort and may not stretch a route past its legal length. A climb is movement spent (p.11).
	var ledges_w := _ledges_world(unit)
	var ledges_paid: Array = ledges_w if climb_cost_on() else []   # empty: the flat trims of epoch 73
	var budget_m := reach * INCHES_TO_METERS
	for i in range(mini(trails.size(), new_positions.size())):
		var t := trails[i] as Array
		if _priced_len_m(t, ledges_paid) > budget_m + 0.0005:
			var cut := MovementPlanner.trim_polyline_priced(t, budget_m, ledges_paid, INCHES_TO_METERS)
			trails[i] = cut
			if not cut.is_empty():
				var fin := cut.back() as Vector3
				new_positions[i] = Vector3(fin.x, (new_positions[i] as Vector3).y, fin.z)
	# Flying (GF 3.6): may move through units and terrain, but a base may not END on impassable ground
	# (a container, a wall line). Cut each flier's OWN route back to its first rest-legal spot BEFORE the
	# gate, so the gate sees legal ends and keeps the formation instead of shortening it whole.
	if flying and not allow_contact:
		var fly_cut := _cut_fliers_to_rest_legal(models, new_positions, trails)
		if fly_cut > 0:   # rules-must-log: the cut models say which book rule held them
			board_clamp_notes.append("%s: %d model%s stop short of a container or wall (Flying: may move through terrain, but may not end a move on it)"
				% [unit.get_name(), fly_cut, "" if fly_cut == 1 else "s"])
	# Nothing actually moved (clamped to zero) → keep the old early-out (no state write, no broadcast).
	var moved := false
	for i in range(mini(positions.size(), new_positions.size())):
		if ((new_positions[i] as Vector3) - (positions[i] as Vector3)).length() > 0.0005:
			moved = true
			break
	if not moved:
		last_move_paths = []
		return 0
	# HARD FINAL PLACEMENT GATE (field-test findings 3 + 6), applied HERE — AFTER the distance-truth trim — so
	# the trim can never cut a gate-corrected (coherency-shortened) endpoint off its trail (the trim runs on the
	# pre-gate route). Resolves impassable-terrain rest → base overlap → coherency to a bounded fixed point.
	# Skipped for a REGIMENT: its rigid tray slide preserves coherency + internal spacing by construction, and
	# the per-model overlap push would break the block (regiments plan as a rigid body, not individual models).
	var gate_shortened := false
	var band_clamp_models := 0
	# NML-935 (boxed play): the band the unit was actually GRANTED for this move — after the p.11
	# difficult cap and the stall escalation, before the gate-collapse ladder starts cutting it down.
	# The ladder shortens because the STRAIGHT lane has no legal end state; that says nothing about how
	# far the unit may legally walk SIDEWAYS, so the lateral escape below measures itself against this
	# number rather than against the ladder's remnant (see there).
	var granted_reach := reach
	var pre_gate: Array = []
	if not _is_regiment(unit):
		var planned_m := _achieved_m(positions, new_positions)   # pre-gate displacement, post-trim
		# NML-230 Breach A: hand the gate per-model displacement budgets (band slack after the walked
		# route) so its physical un-stack can never stretch a retraced trail past the band. A charge
		# keeps the unbounded contact push (the snap owns the endpoint, pushing back off the target).
		var gate_caps: Array = [] if allow_contact else _gate_disp_caps_m(trails, trail_radii_m, reach, ignores_difficult, ledges_paid)
		if allow_contact:
			pre_gate = new_positions.duplicate()   # #183: the charge arc cap slides back toward these
		new_positions = _finalize_placement(unit, models, positions, new_positions, allow_contact, charge_target, gate_caps)
		band_clamp_models = _gate_clamped_models.size()
		# GATE-COLLAPSE LADDER (round 7, finding 2 — "a constraint gate truncates the whole move"): the gate
		# legalizes by shortening the WHOLE move toward its start, so a full-length plan with no nearby legal
		# end state can collapse to ~zero even though the route itself was fine (self-play: arc_in 6.0,
		# achieved_in 0.0). A SHORTER advance along the same line usually has a legal end state — re-plan at
		# half, then a quarter of the reach, gate each, and keep the best POST-GATE displacement. Bounded
		# (two retries, collapsed moves only); a charge is exempt (its contact snap owns the endpoint).
		# COHERENCY DEBT (live-test 7c3b282, Bug 20 "Quatschformationen"): the gate's wall clamp may revert
		# single models to their route endpoints AFTER the coherency repair ran — that debt was never
		# settled, and units ended torn apart. The post-gate coherency check now feeds the SAME
		# shorter-reach ladder as the collapse case; the ladder prefers COHERENT results outright.
		var post_coherent: bool = _config_coherent_world(models, new_positions, chain_in)
		if not allow_contact and rescue_should_fire(_achieved_m(positions, new_positions),
				planned_m, post_coherent, start_coherent,
				MoveIntent.distance_inches(MoveIntent.anchor_of(positions), goal), reach):
			var best_pos := new_positions
			var best_trails := trails
			var best_ach := _achieved_m(positions, new_positions)
			var best_reach := reach
			var best_coherent := post_coherent
			for frac in [0.75, 0.5, 0.25]:   # NML-1027: no rung between 100% and 50% was the dead zone
				var r3: float = reach * float(frac)
				var t3: Array = []
				var p3 := _plan_move(unit, models, positions, goal, r3, allow_contact, avoid, avoid_dangerous, t3, charge_target)
				var b3 := r3 * INCHES_TO_METERS
				for i in range(mini(t3.size(), p3.size())):
					var leg3 := t3[i] as Array
					if _priced_len_m(leg3, ledges_paid) > b3 + 0.0005:
						var cut3 := MovementPlanner.trim_polyline_priced(leg3, b3, ledges_paid, INCHES_TO_METERS)
						t3[i] = cut3
						if not cut3.is_empty():
							var fin3 := cut3.back() as Vector3
							p3[i] = Vector3(fin3.x, (p3[i] as Vector3).y, fin3.z)
				p3 = _finalize_placement(unit, models, positions, p3, allow_contact, charge_target,
					_gate_disp_caps_m(t3, trail_radii_m, r3, ignores_difficult, ledges_paid))
				var a3 := _achieved_m(positions, p3)
				var c3 := _config_coherent_world(models, p3, chain_in)
				# Lexicographic: coherent beats torn at ANY displacement; within a class more distance wins.
				if (c3 and not best_coherent) or (c3 == best_coherent and a3 > best_ach + 0.005):
					best_pos = p3
					best_trails = t3
					best_ach = a3
					best_reach = r3
					best_coherent = c3
					gate_shortened = true
					band_clamp_models = _gate_clamped_models.size()   # the accepted gate call's count
				if a3 >= b3 * 0.75 and c3:
					break   # a committed, COHERENT shorter move — good enough, stop retrying
			# Torn at every reach FROM A COHERENT START → the unit HOLDS: movement never CREATES a tear
			# (GF v3.5.1 p.7 — the maintainer's live-test invariant). A unit that already started torn
			# keeps its best-effort move instead (freezing it forever would be worse than the tear).
			#
			# NML-935 measured this seam and deliberately left it alone. Deferring the hold past the
			# lateral escape below — so a rotated goal could settle the tear — was built and run over
			# the 9 fixed seeds: it rescued ZERO units, left the same four frozen for whole games
			# (t61002 Operators/Elite Operators, t61008 Rebels/Strikers), and made things slightly
			# worse by spending the per-round sidestep budget the working escape needs (8 of 19 holds
			# then reported no budget left). Unproven mechanism — not shipped. The tear itself needs
			# its own diagnosis: these units plan 1-4" and the gate tears them at every reach.
			if not best_coherent and start_coherent:
				record_decision({"kind": "move", "unit": unit.get_name(),
					"rule": "Coherency invariant: every reach retry ended torn (gate/wall-clamp debt) — hold instead",
					"candidates": [], "chosen": "hold (coherency)", "why": "coherency debt unresolved at all reaches",
					"data": {"planned_in": planned_m / INCHES_TO_METERS, "reaches_tried": [reach, reach * 0.5, reach * 0.25]}})
				last_move_paths = []
				return 0
			new_positions = best_pos
			trails = best_trails
			reach = best_reach
	# BOXED REPOSITION (AI plausibility wave 1, big-base maneuvering): even the gate-collapse ladder can
	# leave a LARGE base (Carnivo-Rex class) at a token step when small units filled every straight lane —
	# the maintainer's "big models had no room to maneuver". A boxed large model re-aims its SAME band
	# sideways (rotated goals, both signs, small first) and keeps the best post-gate displacement: getting
	# OUT of the jam this activation buys the room the next activation needs. Bounded, large bases only,
	# never a charge (its contact snap owns the endpoint).
	# BOXED / SIDESTEP REPOSITION: extended from big bases to EVERY unit (stub-reduction, live-test G4
	# horde 56% stubs): at 3000pt the packed friendly wall collapses a straight advance to a token step
	# for small-based hordes too, but only large bases used to get the lateral escape — small units just
	# stubbed. Large bases keep the full 5-angle sweep; small bases use a LEANER 3-angle set (fewer
	# replans → bounded horde runtime) and an early-out the moment one angle clears the jam.
	var boxed_repositioned := false
	var is_big_base: bool = _move_base_radius_m(models) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS
	# CHEAP pre-check (runtime guard — the sidestep sweep pushed the hard horde game 512s→915s because
	# it ran full replans for EVERY stubbed unit, most of them truly boxed-in and doomed to fail). Only
	# enter the expensive sweep when a coarse perimeter probe finds actual open lateral room; a unit
	# walled on all sides by friendly/enemy bases accepts the stub instead of burning replans.
	# Big bases always get the escape (few of them, scarce maneuver room); small-base hordes draw from
	# the per-round budget so a pileup can't blow up runtime (stub-fix fluidity trade — see the const).
	# NML-935: BOTH the probe and the sweep measure themselves against the GRANTED band, not against
	# `reach` — which the gate-collapse ladder may have cut to a quarter. That starved the escape by
	# exactly the amount it was needed: a unit whose 14" advance collapsed to 3.5" probed for lateral
	# room at 1.75" (inside its own friendly wall by construction), found none, and stubbed. The
	# straight lane being jammed is not a reason to walk a shorter distance sideways.
	var sidestep_allowed: bool = is_big_base or _sidestep_budget > 0
	if not _is_regiment(unit) and not allow_contact \
			and granted_reach >= 2.0 \
			and _achieved_m(positions, new_positions) < BOXED_ACHIEVED_IN * INCHES_TO_METERS \
			and sidestep_allowed \
			and _has_lateral_room(unit, models, positions, granted_reach):
		if not is_big_base:
			_sidestep_budget -= 1
		var anchor := MoveIntent.anchor_of(positions)
		var to_goal := Vector2(goal.x - anchor.x, goal.z - anchor.z)
		if to_goal.length() > 0.001:
			var best_pos2 := new_positions
			var best_trails2 := trails
			var best_ach2 := _achieved_m(positions, new_positions)
			# Coherency-aware selection (stub-fix regression guard): a sidestep must never TRADE a
			# coherent config for a torn one that merely moved further — the escape keeps the unit
			# together (lexicographic: coherent first, then displacement), exactly like the gate ladder.
			var best_coh2: bool = _config_coherent_world(models, best_pos2, chain_in)
			var angle_set: Array = BOXED_REPOSITION_DEGREES if is_big_base else SIDESTEP_DEGREES_SMALL
			for mag in angle_set:
				for side in [1.0, -1.0]:
					var rotated := to_goal.rotated(deg_to_rad(float(mag) * float(side)))
					var goal4 := Vector3(anchor.x + rotated.x, goal.y, anchor.z + rotated.y)
					var t4: Array = []
					var p4 := _plan_move(unit, models, positions, _clamp_to_bounds(goal4), granted_reach,
						allow_contact, avoid, avoid_dangerous, t4, charge_target)
					var b4 := granted_reach * INCHES_TO_METERS
					for i in range(mini(t4.size(), p4.size())):
						var leg4 := t4[i] as Array
						if _priced_len_m(leg4, ledges_paid) > b4 + 0.0005:
							var cut4 := MovementPlanner.trim_polyline_priced(leg4, b4, ledges_paid, INCHES_TO_METERS)
							t4[i] = cut4
							if not cut4.is_empty():
								var fin4 := cut4.back() as Vector3
								p4[i] = Vector3(fin4.x, (p4[i] as Vector3).y, fin4.z)
					p4 = _finalize_placement(unit, models, positions, p4, allow_contact, charge_target,
						_gate_disp_caps_m(t4, trail_radii_m, granted_reach, ignores_difficult, ledges_paid))
					var a4 := _achieved_m(positions, p4)
					var c4 := _config_coherent_world(models, p4, chain_in)
					# Lexicographic: a coherent sidestep beats a torn one at any distance; within a
					# class more displacement wins. Never regress an already-coherent best to a torn one.
					if (c4 and not best_coh2) or (c4 == best_coh2 and a4 > best_ach2 + 0.005):
						best_pos2 = p4
						best_trails2 = t4
						best_ach2 = a4
						best_coh2 = c4
						boxed_repositioned = true
						band_clamp_models = _gate_clamped_models.size()   # the accepted gate call's count
					# Early-out for small bases (bounded horde runtime): the first COHERENT angle that
					# clears the jam is enough — the unit is unstuck, the next activation has room.
					if not is_big_base and best_coh2 and best_ach2 >= BOXED_ACHIEVED_IN * INCHES_TO_METERS:
						break
				if is_big_base and best_ach2 >= BOXED_ACHIEVED_IN * INCHES_TO_METERS * 2.0:
					break   # clearly out of the box — smaller rotation preferred, stop widening
				if not is_big_base and best_coh2 and best_ach2 >= BOXED_ACHIEVED_IN * INCHES_TO_METERS:
					break
			if boxed_repositioned:
				new_positions = best_pos2
				trails = best_trails2
				# The escape walked the GRANTED band, so that is the budget this move actually had —
				# the record must say so, and the distance-truth caps below measure against it.
				reach = granted_reach
	# Flying ignores terrain effects whilst moving (p.13) — no Dangerous tests for its crossings. Counted on
	# the ROUTE (pre-gate endpoints of the CHOSEN plan): the model still traversed those cells even if the
	# gate nudges its rest spot. From EPOCH_87_WALKED_DANGEROUS the count is redone below on the route the models WALKED
	# (the retraced trails), because a gate that holds a model back at a container or wall cancels the crossing.
	var counted := {"models": 0, "dice": 0, "stood": 0}
	if not flying:
		counted = _dangerous_count(unit, models, positions, _dangerous_trail_kinds(trails, trail_radii_m), dangerous_debuff)
	# The decision-log / label arc is the PLANNED within-budget move (pre-gate route), so the move-band audit
	# and the "X / Y" label stay truthful; the gate's physical un-stack nudge is not counted as extra distance.
	var longest_arc_m := 0.0
	# ledges_w (above): the climb is movement spent, so it joins the arc (GF p.11)
	last_move_climb_in = 0.0
	for t in trails:
		var climb_in := _trail_climb_in(t as Array, ledges_w) if not ledges_w.is_empty() else 0.0
		last_move_climb_in = maxf(last_move_climb_in, climb_in)
		longest_arc_m = maxf(longest_arc_m, MovementPlanner.polyline_length(t as Array) + climb_in * INCHES_TO_METERS)
	if not _is_regiment(unit):
		# Retrace each animation trail to its GATED endpoint so the glide ends exactly where the state now is.
		var wall_kept := 0
		var container_cut := 0
		var charge_cut := 0
		for i in range(mini(trails.size(), new_positions.size())):
			var route := trails[i] as Array
			var kept := _retrace_wall_true(unit, route, positions[i] as Vector3, new_positions[i] as Vector3,
				model_base_radius_m(models[i] as ModelInstance))
			if allow_contact and charge_cap_on() and i < pre_gate.size():
				kept = _charge_arc_cap(unit, route, positions[i], pre_gate[i], new_positions[i], kept,
					model_base_radius_m(models[i] as ModelInstance),
					_charge_band_in(route, float(trail_radii_m[i]), reach, ignores_difficult), ledges_paid)
				if bool(kept[3]):
					charge_cut += 1
					new_positions[i] = kept[1]
			trails[i] = kept[0]
			if (kept[1] as Vector3) != (new_positions[i] as Vector3):
				new_positions[i] = kept[1]
				if bool(kept[2]):
					container_cut += 1
				else:
					wall_kept += 1
		if charge_cut > 0:   # rules-must-log (#183)
			board_clamp_notes.append("%s: %d model%s stop at the %.0f\" charge band (Charge: move up to the band, or as close as possible)"
				% [unit.get_name(), charge_cut, "" if charge_cut == 1 else "s", reach])
		if allow_contact and charge_cap_on() and not _config_coherent_world(models, new_positions, chain_in):
			board_clamp_notes.append("%s: out of Unit Coherency after the charge (Coherency: or as close as possible)" % unit.get_name())
		if wall_kept > 0:   # rules-must-log (AIG-L6): the kept-back models say which book rule held them
			board_clamp_notes.append("%s: %d model%s stay on their own side of a wall (Charge: no moving through walls; Unit Coherency waits)"
				% [unit.get_name(), wall_kept, "" if wall_kept == 1 else "s"])
		if container_cut > 0:   # rules-must-log (AIG-L6b): the pulled-back models say which book rule held them
			board_clamp_notes.append("%s: %d model%s stop short of a container or wall (Terrain height: a base may not end its move on a container or its wall; Unit Coherency waits)"
				% [unit.get_name(), container_cut, "" if container_cut == 1 else "s"])
	if not flying and not _is_regiment(unit) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_87_WALKED_DANGEROUS:
		counted = _dangerous_count(unit, models, positions, _dangerous_trail_kinds(trails, trail_radii_m), dangerous_debuff)
	var dang := int(counted["models"])
	var dang_dice := int(counted["dice"])
	var stood_n := int(counted["stood"])   # models counted only because they stood in/at the field at activation start
	last_dangerous_dice = dang_dice
	last_dangerous_unstable_unit = unit if dang > 0 and bool(counted.get("unstable", false)) else null
	_apply_model_positions(models, new_positions)
	# Publish the per-model routes + base radii for the presentation layer (glide + swept corridor +
	# distance label) — the STATE is already final (applied + broadcast above); the replay is local.
	last_move_budget_in = reach
	var radii := _model_radius_map(models)
	last_move_paths = []
	for i in range(mini(models.size(), trails.size())):
		last_move_paths.append({"model": models[i], "path": trails[i],
			"radius_m": float(radii.get(models[i], SeparationChecker.DEFAULT_BASE_RADIUS_M)),
			# Where the placement gate left the model (the state `_apply_model_positions` just wrote): the glide ends HERE. The retraced trail may
			# end up to OVERLAP_EPS_M (0.0005 m) short of it (`_retrace_to` keeps the trimmed route's own end inside that window).
			"end": new_positions[i] if i < new_positions.size() else (trails[i] as Array).back()})
	# Present the models in the SEQUENTIAL FLOW ORDER (finding 7): each glides individually, nearest-to-
	# destination first, so the step-by-step flow the planner produced is visible (main glides them in
	# last_move_paths order). Only reorder when the order is a valid 1:1 permutation of the built paths.
	if last_flow_order.size() == last_move_paths.size():
		var reordered: Array = []
		var seen := {}
		for oi in last_flow_order:
			var k := int(oi)
			if k >= 0 and k < last_move_paths.size() and not seen.has(k):
				reordered.append(last_move_paths[k])
				seen[k] = true
		if reordered.size() == last_move_paths.size():
			last_move_paths = reordered
	# Achieved-distance truth (round 7, finding 2 regression metric; NML-008 honesty fix): achieved_in
	# is now the POST-GATE longest MODEL arc — "how far did a model actually walk". The old centroid
	# reading understated pivots/fans (models legitimately walk their arcs while the centroid barely
	# moves) and raised false stall alarms. The centroid stays available as centroid_in, so the
	# flow-collapse audits (token moves ⇒ BOTH numbers tiny) keep their signal.
	var achieved_arc_m := 0.0
	for t in trails:
		var climb_in := _trail_climb_in(t as Array, ledges_w) if not ledges_w.is_empty() else 0.0
		achieved_arc_m = maxf(achieved_arc_m, MovementPlanner.polyline_length(t as Array) + climb_in * INCHES_TO_METERS)
	var centroid_m := _achieved_m(positions, new_positions)
	var why := "difficult cap" if reach < inches else ("around difficult" if avoid else "direct")
	var unstable_avoid := unstable_long and avoid_dangerous and not goal_in_unstable   # the avoid held for the accepted route
	if unstable_avoid and why in ["direct", "around difficult"]:
		why = ("around difficult + " if avoid else "around ") + "unstable ruins (move over 6\")"
	if gate_shortened:
		why = "gate-legal shorten"   # the collapse ladder chose a shorter move with a LEGAL end state
	if boxed_repositioned:
		why = "boxed reposition"     # the straight lane was jammed — the band re-aimed to an open one
	# goal_gap_in (plausibility metric): how far the intended goal was — an "arrival" (goal within reach)
	# legitimately uses less than its band, an open-field move toward a distant goal must not.
	var move_data := {"band_in": inches, "budget_in": reach, "arc_in": longest_arc_m / INCHES_TO_METERS,
		"achieved_in": achieved_arc_m / INCHES_TO_METERS, "centroid_in": centroid_m / INCHES_TO_METERS,
		"dangerous_models": dang,
		"goal_gap_in": MoveIntent.distance_inches(MoveIntent.anchor_of(positions), goal)}
	if unstable_avoid:
		move_data["unstable_avoid"] = true
	if dang > 0:
		# rules-must-log: WHY avoidance was off or did not hold (playtest 14.10., the R2 cause was unreadable).
		var why_parts: Array = []
		if goal_in_danger:
			why_parts.append("goal inside DANGEROUS ground")
		if goal_in_unstable:
			why_parts.append("goal inside an Unstable ruin")
		if stall_through:
			why_parts.append("stall through-plan (toll %.1f, cap %.1f)" % [float(dang_dice) / 6.0, maxf(1.0, 0.1 * float(_unit_wounds_now(models)))])
		if stood_n > 0:
			why_parts.append("stood in/at the field edge at start")
		if dangerous_debuff:
			why_parts.append("carries the Dangerous Terrain rule")
		move_data["dangerous_why"] = "; ".join(why_parts) if not why_parts.is_empty() \
			else "route crossed despite avoidance"
	for k in _move_extra:
		move_data[k] = _move_extra[k]
	_move_extra = {}
	# F5 probe: a committed distant-goal move that delivered under half its
	# budget must have a documented gate reason — silence here is the disease.
	if float(move_data["goal_gap_in"]) > reach \
			and achieved_arc_m / INCHES_TO_METERS < reach * 0.5:
		honesty_alarm("move shortfall", "%s delivered %.1f\" of %.1f\" toward a %.1f\"-away goal (%s)" % [
			unit.get_name(), achieved_arc_m / INCHES_TO_METERS, reach,
			float(move_data["goal_gap_in"]), why])
	if band_clamp_models > 0:
		# NML-230 (rules-must-log): the placement gate's physical correction hit the band-slack cap
		# this move — ONE line, only when the clamp actually bit; residual overlap/coherency debt (if
		# any) was settled through the shorten/ladder, never as free distance.
		record_decision({"kind": "move", "unit": unit.get_name(),
			"rule": "%s distance truth: placement-gate nudge clamped to band slack (NML-230)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "", "why": "band clamp",
			"data": {"models": band_clamp_models, "budget_in": reach}})
	record_decision({"kind": "move", "unit": unit.get_name(),
		"rule": "%s move bands, difficult 6\" cap; Solo v3.5.0 move around difficult" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "", "why": why,
		"data": move_data})
	return dang


## one-core-move B1: the move through the core's door. A refusal HOLDS the unit - one battle-log line naming the core's
## reason, counted by class in `core_move_holds` - and is never re-solved here (D-PAR1: an illegal optional step is not
## landed). Returns the Dangerous-crossing model count, as the executor below does.
func _door_move(unit: GameUnit, goal: Vector3, inches: float, allow_contact: bool, charge_target: GameUnit) -> int:
	var kind := CoreActivation.CAP_CHARGE if allow_contact else _door_kind
	var r := CoreActivation.unit_move(self, unit, kind, goal, charge_target, inches)
	if bool(r.get("ok", false)):
		core_move_landed += 1
		return int(r["dangerous"])
	var illegal: Array = r.get("illegal", [])
	var cls := str(r.get("reason", "no reason given")) if illegal.is_empty() \
		else "illegal %s" % str((illegal[0] as Dictionary).get("kind", "?"))
	core_move_holds[cls] = int(core_move_holds.get(cls, 0)) + 1
	last_move_paths = []
	var line := "%s holds: the rules core refused the move (%s)" % [unit.get_name(), cls]
	if move_log.is_valid():
		move_log.call(line)
	else:
		board_clamp_notes.append(line)
	print("[core] MOVE DOOR HOLD %s: %s %s" % [unit.get_name(), cls, str(illegal.slice(0, 2))])
	record_decision({"kind": "move", "unit": unit.get_name(), "rule": "D-PAR1: an illegal move of the core is not landed",
		"candidates": [], "chosen": "hold (core refused)", "why": cls, "data": {"band_in": inches, "door": "core", "illegal": illegal}})
	return 0


## Does the core get this controller's board? The header's terrain line is main's overlay (`AiActRecorder._terrain_line`);
## a fixture controller built without one cannot ask the door and keeps the executor below until it is deleted (B3).
func _core_has_board() -> bool:
	var owner: Object = terrain_type_at.get_object() if terrain_type_at.is_valid() else null
	return owner != null and "terrain_overlay" in owner and owner.get("terrain_overlay") != null


## Centroid displacement (metres) between two same-length position sets — the "how far did the unit
## actually go" measure behind the stall re-plan and the achieved_in metric (round 7, finding 2).
static func _achieved_m(before: Array, after: Array) -> float:
	return (MoveIntent.anchor_of(after) - MoveIntent.anchor_of(before)).length()


## The progress the STALL check measures: how far the FRONT RANK advanced toward the goal (the leading edge of
## the unit projected on the centroid->goal direction). The centroid displacement used before was fooled by a
## rear model shuffling sideways in the avoiding stub: the centroid moved past the bar while the front stood
## still, so the escalation never fired (CI trace 14.10.). Falls back to the centroid displacement when the
## unit already sits on its goal (no direction).
static func stall_progress_m(before: Array, after: Array, goal: Vector3) -> float:
	if before.is_empty() or after.is_empty():
		return 0.0
	var dir := goal - MoveIntent.anchor_of(before)
	dir.y = 0.0
	if dir.length() < 0.0001:
		return _achieved_m(before, after)
	dir = dir.normalized()
	var front_before := -INF
	for p: Vector3 in before:
		front_before = maxf(front_before, p.dot(dir))
	var front_after := -INF
	for p: Vector3 in after:
		front_after = maxf(front_after, p.dot(dir))
	return maxf(0.0, front_after - front_before)


## One planning pass: rigid clamp to the table, then obstacle-aware per-model planning. Returns the new
## positions; `trails` receives one world polyline per model.
func _plan_move(unit: GameUnit, models: Array, positions: Array, goal: Vector3, reach_in: float,
		allow_contact: bool, avoid_difficult: bool, avoid_dangerous: bool, trails: Array,
		charge_target: GameUnit, dry_run: bool = false) -> Array:
	var delta := MoveIntent.plan_unit_move(positions, goal, reach_in)
	delta = _clamp_delta_to_bounds(positions, delta)
	if delta == Vector3.ZERO:
		_fill_straight_trails(trails, positions, positions)
		return positions.duplicate()
	var _ph_move := 0
	if act_wall_enabled():
		_ph_move = _phase_enter()
	var _planned := _plan_positions(unit, models, positions, delta, allow_contact, trails,
		avoid_difficult, avoid_dangerous, charge_target, reach_in, dry_run)
	if act_wall_enabled():
		_phase_mark("move", _ph_move)
	return _planned


## Would the rigid move's per-model TARGETS land inside difficult terrain? (Objective or charge target
## inside a forest — then going around is impossible and the 6" cap path is taken directly.)
func _targets_in_difficult(positions: Array, goal: Vector3, reach_in: float, radius_m: float = 0.0) -> bool:
	if not terrain_type_at.is_valid():
		return false
	var delta := _clamp_delta_to_bounds(positions, MoveIntent.plan_unit_move(positions, goal, reach_in))
	for p in positions:
		# Edge-aware via the single containment predicate: a base whose EDGE lands in difficult terrain by any
		# amount is IN it (finding 6; the effect trigger keys on the base edge, not the centre).
		if TerrainRules.base_in_terrain((p as Vector3) + delta, radius_m, terrain_type_at, TerrainRules.is_difficult):
			return true
	return false


## Would the rigid move's per-model TARGETS land inside DANGEROUS terrain? Then going around is impossible
## (the destination itself is dangerous — e.g. an objective sitting in a lava pool), so the planner routes
## straight in and the model simply takes its dangerous test. Otherwise dangerous cells are routed AROUND
## (field-test finding 4: the AI walked through dangerous terrain when a clear route existed).
func _targets_in_dangerous(positions: Array, goal: Vector3, reach_in: float, radius_m: float = 0.0) -> bool:
	if not terrain_type_at.is_valid():
		return false
	var delta := _clamp_delta_to_bounds(positions, MoveIntent.plan_unit_move(positions, goal, reach_in))
	for p in positions:
		# Edge-aware via the single containment predicate (finding 6): a base whose EDGE lands in dangerous
		# terrain by any amount is IN it, so the dangerous-terrain routing/test triggers.
		if TerrainRules.base_in_terrain((p as Vector3) + delta, radius_m, terrain_type_at, TerrainRules.is_dangerous):
			return true
	return false


## #3090 (EPOCH_93_DANGER_RULES_RIDER, core twin `rigid_sweep_dangerous`): how many models' RIGID straight legs toward
## `g` (reach `r_in`) would take the p.12 test? Cheap: one straight leg per model, no planner.
func _rigid_sweep_dangerous(positions: Array, g: Vector3, r_in: float, radii_m: Array) -> int:
	var d := _clamp_delta_to_bounds(positions, MoveIntent.plan_unit_move(positions, g, r_in))
	var legs: Array = []
	for p in positions:
		legs.append([p, (p as Vector3) + d])
	return _dangerous_trail_flags(legs, radii_m).count(true)


## #3090 (EPOCH_93_DANGER_RULES_RIDER, core twin `Move::danger_detour`): the planned route still crosses Dangerous ground.
## A: shift the goal sideways (perpendicular to the move, + = right of travel); rank the DANGER_SIDESTEP_IN shifts by how
## many models' rigid straight sweep crosses (fewest first, then list order), full-plan the best DANGER_SIDESTEP_PLANS,
## first clean plan wins.
## C: else stop at the farthest clear rigid reach (DANGER_STOP_STEP_IN steps) when the expected toll (whole unit, one die
## per wound left, 1/6 each) times DANGER_INCHES_PER_WOUND is at least the distance given up. A plan is clean when it
## crosses no Dangerous ground and, on an uncapped move (`difficult_check`), no difficult ground. {} = keep today's plan.
## `ground` names what the planned route crossed in the notes ("Unstable ruins" when only a ruin made it Dangerous).
func _danger_detour(unit: GameUnit, models: Array, positions: Array, goal: Vector3, delta0: Vector3, reach: float,
		avoid_difficult: bool, difficult_check: bool, radii_m: Array, charge_target: GameUnit,
		ground := "Dangerous ground") -> Dictionary:
	var side := Vector2(-delta0.z, delta0.x).normalized()
	var ranked: Array[int] = []   # crossers * 1000 + list index: fewest crossers first, ties in list order
	for i in range(DANGER_SIDESTEP_IN.size() if side != Vector2.ZERO else 0):
		var gi := goal + Vector3(side.x, 0.0, side.y) * (DANGER_SIDESTEP_IN[i] * INCHES_TO_METERS)
		ranked.append(_rigid_sweep_dangerous(positions, gi, reach, radii_m) * 1000 + i)
	ranked.sort()
	for key in ranked.slice(0, DANGER_SIDESTEP_PLANS):
		var k: float = DANGER_SIDESTEP_IN[key % 1000]
		var g5 := goal + Vector3(side.x, 0.0, side.y) * (k * INCHES_TO_METERS)
		var t5: Array = []
		var p5 := _plan_move(unit, models, positions, g5, reach, false, avoid_difficult, true, t5, charge_target)
		if not _dangerous_trail_flags(t5, radii_m).has(true) and not (difficult_check and _trails_cross_difficult(t5, radii_m)):
			board_clamp_notes.append("%s sidesteps %s (%.1f\" %s)" % [unit.get_name(), ground, absf(k), "right" if k > 0.0 else "left"])
			return {"goal": g5, "reach": reach, "positions": p5, "trails": t5}
	var dice := 0
	for m in models:
		dice += maxi(1, int((m as ModelInstance).wounds_current))
	var steps := 1
	while reach - float(steps) * DANGER_STOP_STEP_IN >= DANGER_STOP_STEP_IN \
			and _rigid_sweep_dangerous(positions, goal, reach - float(steps) * DANGER_STOP_STEP_IN, radii_m) > 0:
		steps += 1
	var r_free := reach - float(steps) * DANGER_STOP_STEP_IN
	if r_free < DANGER_STOP_STEP_IN or float(dice) / 6.0 * DANGER_INCHES_PER_WOUND < reach - r_free:
		return {}
	var t6: Array = []
	var p6 := _plan_move(unit, models, positions, goal, r_free, false, avoid_difficult, true, t6, charge_target)
	if _dangerous_trail_flags(t6, radii_m).has(true) or (difficult_check and _trails_cross_difficult(t6, radii_m)):
		return {}
	board_clamp_notes.append("%s stops short of %s (%.1f\" of %.1f\", expected toll %.1f wounds)"
		% [unit.get_name(), ground, r_free, reach, float(dice) / 6.0])
	return {"goal": goal, "reach": r_free, "positions": p6, "trails": t6}


## #3090 (EPOCH_93_DANGER_RULES_RIDER, core twin `goal_in`): does the unit's own GOAL, its centre at the end of the rigid
## move, land (base edge included) in DANGEROUS terrain? One model's rigid corner no longer turns avoidance off.
func _goal_in_dangerous(positions: Array, goal: Vector3, reach_in: float, radius_m: float = 0.0) -> bool:
	if not terrain_type_at.is_valid() or positions.is_empty():
		return false
	var delta := _clamp_delta_to_bounds(positions, MoveIntent.plan_unit_move(positions, goal, reach_in))
	return TerrainRules.base_in_terrain(MoveIntent.anchor_of(positions) + delta, radius_m, terrain_type_at, TerrainRules.is_dangerous)


## Rules 3.6: is the rigid move over 6" for a non-Flying unit? Same slack as `_dangerous_trail_flags` (`UNSTABLE_SLACK_IN`).
func _long_unstable_move(unit: GameUnit, delta: Vector3) -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 and not unit.has_special_rule("Flying") \
		and Vector2(delta.x, delta.z).length() > (MovementPlanner.UNSTABLE_MOVE_IN + MovementPlanner.UNSTABLE_SLACK_IN) * INCHES_TO_METERS


## Would the rigid move's per-model TARGETS land in UNSTABLE (ruin) ground? A destination INSIDE a ruin is
## legal rest, so avoidance must not wall it off (same exception as `_targets_in_dangerous`).
func _rigid_targets_unstable(positions: Array, delta: Vector3, radius_m: float) -> bool:
	if not terrain_type_at.is_valid():
		return false
	for p in positions:
		if TerrainRules.base_in_terrain((p as Vector3) + delta, radius_m, terrain_type_at, TerrainRules.is_unstable):
			return true
	return false


## EPOCH_27_TERRAIN_DEBUFF (sweep A) — the granted-terrain-debuff read over the JOINED chain
## (host + attached heroes), the same walk the core's `mods::granted` chain read does: a debuff
## cast on ANY member of the moving formation marks the whole move.
func _chain_has_special_rule(unit: GameUnit, rule: String) -> bool:
	if unit == null:
		return false
	if unit.has_special_rule(rule):
		return true
	for h in unit.get_attached_heroes():
		if h is GameUnit and (h as GameUnit).has_special_rule(rule):
			return true
	return false


## Whether any model's ACTUAL planned route crosses difficult terrain (the p.11 cap trigger — checked on
## the real polyline, not the straight line, so the budget math always matches the drawn corridor).
func _trails_cross_difficult(trails: Array, radii_m: Array = []) -> bool:
	for ti in range(trails.size()):
		var leg := trails[ti] as Array
		var r: float = float(radii_m[ti]) if ti < radii_m.size() else 0.0
		for i in range(1, leg.size()):
			if _path_crosses_terrain(leg[i - 1], leg[i], TerrainRules.PathCheck.DIFFICULT, r):
				return true
	return false


## A model's base bounding radius (metres) via the SHARED distance module (one radius truth:
## SeparationChecker.shape_for_model — round exact, oval/rect circumscribed), with the module's 32 mm
## fallback when the shape cannot be built.
static func model_base_radius_m(model: ModelInstance) -> float:
	var shape := SeparationChecker.shape_for_model(model)
	if shape == null:
		return SeparationChecker.DEFAULT_BASE_RADIUS_M
	return shape.bounding_radius()


## The largest base radius among the moving models (unit + attached heroes) — the planner clearance.
func _move_base_radius_m(models: Array) -> float:
	var r := SeparationChecker.DEFAULT_BASE_RADIUS_M
	for m in models:
		r = maxf(r, model_base_radius_m(m as ModelInstance))
	return r


## Per-model base radius (metres) keyed by ModelInstance — each corridor is exactly one base-width wide.
func _model_radius_map(models: Array) -> Dictionary:
	var map := {}
	for m in models:
		map[m] = model_base_radius_m(m as ModelInstance)
	return map


## Unit-spacing no-go zones for an AI move (GF/AoF v3.5.1 p.7 — see UNIT_SPACING_IN): one circle per
## alive model of EVERY other unit, friendly or enemy (only the moving unit + its attached heroes are
## exempt), radius = that base's bounding radius + 1" + the mover's radius (world metres; the caller
## converts to the planner's inch frame). On a Charge, `charge_target` (and its attached heroes) instead
## get BODY-ONLY zones (both radii, no 1" buffer): the charge may end at base contact with its target
## but may never move THROUGH it — and every other unit keeps its full 1" zone (the amendment ruling:
## the Charge exception applies only toward the charge target). Radii come from the shared
## SeparationChecker shapes (circles: exact for round bases, circumscribed for oval/rect trays).
func _spacing_zones_world(unit: GameUnit, own_radius_m: float, charge_target: GameUnit) -> Array:
	var zones: Array = []
	if army_manager == null:
		return zones
	var own := {}
	var own_members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		own_members = own_members + unit.get_attached_heroes()
	for m in own_members:
		if m != null:
			own[m] = true
	var target_members := {}
	if charge_target != null:
		target_members[charge_target] = true
		if charge_target.has_method("get_attached_heroes"):
			for h in charge_target.get_attached_heroes():
				if h != null:
					target_members[h] = true
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or own.has(gu) or unit_in_reserve(gu):
			continue   # a reserve unit is off-table — never a movement obstacle (field-test findings 3/4)
		if is_aircraft(gu):
			continue   # an Aircraft flies high — units may move under it; its base blocks no movement (GF v3.5.1)
		var buffer_m: float = 0.0 if target_members.has(gu) else UNIT_SPACING_IN * INCHES_TO_METERS
		for model in gu.get_alive_models():
			var shape := SeparationChecker.shape_for_model(model as ModelInstance)
			if shape == null:
				continue
			zones.append({"c": shape.center, "r": shape.bounding_radius() + buffer_m + own_radius_m})
	return zones


## Sample the REAL overlay into the planner's typed 3" cell grid (inch frame). Returns
## {"grid": {Vector2i: TerrainType}, "avoid": {Vector2i: true}} — Impassable cells are always avoided;
## Difficult cells only when the route should go around them (solo overlay p.57).
func _terrain_grid_in(board_in: float, off: Vector2, avoid_difficult: bool, avoid_dangerous: bool = false,
		board_y_in: float = 0.0, avoid_unstable: bool = false) -> Dictionary:
	var grid := {}
	var avoid := {}
	if not terrain_type_at.is_valid():
		return {"grid": grid, "avoid": avoid}
	# Per-axis cell counts (#215): a square sweep over a rectangular table samples phantom ground past
	# the short edge and misses none of the real board only by accident. board_y_in <= 0 means square.
	var nx := maxi(1, int(ceil(board_in / TerrainRules.CELL_IN)))
	var ny := maxi(1, int(ceil((board_y_in if board_y_in > 0.0 else board_in) / TerrainRules.CELL_IN)))
	for cy in range(ny):
		for cx in range(nx):
			var centre_in := Vector2((float(cx) + 0.5) * TerrainRules.CELL_IN, (float(cy) + 0.5) * TerrainRules.CELL_IN)
			var world := centre_in * INCHES_TO_METERS - off
			var t: int = int(terrain_type_at.call(Vector3(world.x, 0.0, world.y)))
			if t == TerrainRules.TerrainType.NONE:
				continue
			var cell := Vector2i(cx, cy)
			grid[cell] = t
			# Impassable is always avoided; Difficult and Dangerous are routed AROUND when the caller asks
			# (a clear route exists — solo overlay p.57 for Difficult, field-test finding 4 for Dangerous).
			# Container wave (2026-07-22): CONTAINER leaves the cell-avoid layers — its exact OBB
			# edges now live in the WALL channel (base-inflated swept checks), so the quantised
			# 3" cells no longer fatten a 6x3 box into a ~9x6 no-go field. Difficult/Dangerous
			# keep cell avoidance (they are areas, not solid boxes).
			if (avoid_difficult and TerrainRules.is_difficult(t)) \
					or (avoid_dangerous and TerrainRules.is_dangerous(t)) \
					or (avoid_unstable and TerrainRules.is_unstable(t)):
				avoid[cell] = true
	return {"grid": grid, "avoid": avoid}


## Fine (MovementPlanner.PLAN_CELL_IN, ~1") set of cells NO model may REST in — CONTAINER/RUINS (the
## self-play geometry audit's "impassable" class) and DANGEROUS — sampled from the REAL overlay only over the
## move's local AABB (start + target + margin) so it stays cheap, in the planner's 0-origin inch frame. The
## unified solver projects any model resting in one of these cells back out (GF/AoF v3.5.1 p.7 movement).
## Keyed by TerrainRules.cell_of(centre, PLAN_CELL_IN) so it matches the solver's lookup exactly. Empty when
## no terrain provider is wired (headless unit tests).
## C-space-inflated FINE avoid set (PLAN_CELL_IN grid, planner inch frame): a cell is avoided when a
## base of `clearance_m` centred there would TOUCH avoided terrain (edge predicate — maintainer
## 2026-07-22: routes must keep the whole BASE clear of Difficult/Dangerous ground, not just the path
## centre). Sampled over the move AABB only (the _forbid_cells_in pattern); ADDITIVE — the coarse
## 3" avoid set and its consumers stay untouched, this feeds the planner's fine checks.
func _avoid_fine_cells_in(mpos: Array, mdelta: Vector2, board_in: float, off: Vector2,
		clearance_m: float, avoid_difficult: bool, avoid_dangerous: bool, board_y_in: float = 0.0,
		avoid_unstable: bool = false) -> Dictionary:
	var fine := {}
	if not terrain_type_at.is_valid() or mpos.is_empty():
		return fine
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in mpos:
		var v := p as Vector2
		for q in [v, v + mdelta]:
			var w := q as Vector2
			lo.x = minf(lo.x, w.x)
			lo.y = minf(lo.y, w.y)
			hi.x = maxf(hi.x, w.x)
			hi.y = maxf(hi.y, w.y)
	var margin: float = clearance_m / INCHES_TO_METERS + TerrainRules.CELL_IN
	lo -= Vector2(margin, margin)
	hi += Vector2(margin, margin)
	var cell: float = MovementPlanner.PLAN_CELL_IN
	# Per-axis cell counts (#215); board_y_in <= 0 means a square board.
	var nx := maxi(1, int(ceil(board_in / cell)))
	var ny := maxi(1, int(ceil((board_y_in if board_y_in > 0.0 else board_in) / cell)))
	var cx0 := clampi(int(floor(lo.x / cell)), 0, nx - 1)
	var cx1 := clampi(int(floor(hi.x / cell)), 0, nx - 1)
	var cy0 := clampi(int(floor(lo.y / cell)), 0, ny - 1)
	var cy1 := clampi(int(floor(hi.y / cell)), 0, ny - 1)
	var pred := func(t: int) -> bool:
		# CONTAINER handled by the exact wall channel (container wave) — cells only for areas.
		return (avoid_difficult and TerrainRules.is_difficult(t)) \
			or (avoid_dangerous and TerrainRules.is_dangerous(t)) \
			or (avoid_unstable and TerrainRules.is_unstable(t))
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var centre_in := Vector2((float(cx) + 0.5) * cell, (float(cy) + 0.5) * cell)
			var world := centre_in * INCHES_TO_METERS - off
			if TerrainRules.base_in_terrain(Vector3(world.x, 0.0, world.y), clearance_m, terrain_type_at, pred):
				fine[Vector2i(cx, cy)] = true
	return fine


func _forbid_cells_in(mpos: Array, mdelta: Vector2, board_in: float, off: Vector2, own_r_m: float,
		board_y_in: float = 0.0) -> Dictionary:
	var forbid := {}
	if not terrain_type_at.is_valid() or mpos.is_empty():
		return forbid
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in mpos:
		var v := p as Vector2
		for q in [v, v + mdelta]:
			var w := q as Vector2
			lo.x = minf(lo.x, w.x)
			lo.y = minf(lo.y, w.y)
			hi.x = maxf(hi.x, w.x)
			hi.y = maxf(hi.y, w.y)
	var margin: float = own_r_m / INCHES_TO_METERS + TerrainRules.CELL_IN   # base radius + one coarse cell
	lo -= Vector2(margin, margin)
	hi += Vector2(margin, margin)
	var cell: float = MovementPlanner.PLAN_CELL_IN
	# Per-axis cell counts (#215); board_y_in <= 0 means a square board.
	var nx := maxi(1, int(ceil(board_in / cell)))
	var ny := maxi(1, int(ceil((board_y_in if board_y_in > 0.0 else board_in) / cell)))
	var cx0 := clampi(int(floor(lo.x / cell)), 0, nx - 1)
	var cx1 := clampi(int(floor(hi.x / cell)), 0, nx - 1)
	var cy0 := clampi(int(floor(lo.y / cell)), 0, ny - 1)
	var cy1 := clampi(int(floor(hi.y / cell)), 0, ny - 1)
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var centre_in := Vector2((float(cx) + 0.5) * cell, (float(cy) + 0.5) * cell)
			var world := centre_in * INCHES_TO_METERS - off
			var t: int = int(terrain_type_at.call(Vector3(world.x, 0.0, world.y)))
			if t == TerrainRules.TerrainType.CONTAINER or t == TerrainRules.TerrainType.RUINS \
					or t == TerrainRules.TerrainType.DANGEROUS:
				forbid[Vector2i(cx, cy)] = true
	return forbid


## The models an AI move displaces: the unit's own alive models PLUS its attached heroes' (one unit,
## one move — coherency). Filtered to models with a live node so the list aligns 1:1 with the
## position arrays the planner produces (no index drift on a freed node).
func _moving_models(unit: GameUnit) -> Array:
	var raw: Array = unit.get_alive_models_with_attached() if unit.has_method("get_alive_models_with_attached") \
		else unit.get_alive_models()
	var out: Array = []
	for m in raw:
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			out.append(m)
	return out


## World positions of an already node-filtered ModelInstance list (1:1, order preserved).
func _positions_of(models: Array) -> Array:
	var out: Array = []
	for m in models:
		out.append(((m as ModelInstance).node as Node3D).global_position)
	return out


## The unit's OPR weapons (empty when it has no OPR source — counts as melee-only).
func _unit_weapons(unit: GameUnit) -> Array:
	if unit.source_type == "opr" and unit.source_data is OPRApiClient.OPRUnit:
		return (unit.source_data as OPRApiClient.OPRUnit).weapons
	return []


## The unit's Advance/Rush move bands from the SAME source as the human player's reach rings
## (Fast/Slow/Swift + aura- and base-upgrade-aware — GF/AoF Advanced Rules v3.5.1 p.13 Fast +2"/+4",
## Slow -2"/-4"). With a MovementRangeController wired, use its per-model resolution (bands_for_model —
## picks up aura-granted movement rules and per-model base upgrades, exactly the human's rings); without
## one, fall back to the STATIC pure band computation on the unit's own props. NEVER a hardcoded 6"/12":
## the old fallback silently dropped Slow when no controller was injected (field-test finding 1 — a
## Robot Legions Slow unit advanced the full 6"). Static so it is unit-testable without a scene.
static func move_bands_for_unit(unit: GameUnit, mrc: MovementRangeController) -> Dictionary:
	if unit == null:
		return {"advance": 6, "rush": 12, "charge": 12}
	if mrc != null:
		# E3 (EPOCH_76_MOVE_FIXES): a terrain-gated band rule (Grounded Speed) asks the MAJORITY of the unit — every
		# alive model's activation-start spot and base, the board the core reads (sim.rs grounded_speed_bonus_in over
		# state.positions/radii). Below 76 the first alive model decides alone (the frozen replay reading).
		var majority := AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_76_MOVE_FIXES
		var nodes: Array = []
		var radii: Array = []
		for m in unit.get_alive_models():
			var node := (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				if not majority:
					return mrc.bands_for_model(node)
				nodes.append(node)
				radii.append(model_base_radius_m(m as ModelInstance))
		if not nodes.is_empty():
			return mrc.bands_for_unit_board(nodes, radii)
	return MovementRangeController.move_bands_for_props(unit.unit_properties)


## Shooting-range bonus (inches) a unit's special rules grant its ranged weapons — the wave-4 army-book
## "Royal Legion" (Mummified Undead; official Army Forge text: "This model gets +4" range when shooting and
## moves +2" when using Charge actions." — the +2" Charge flows through move_bands_for_props). Applied to
## the AI's shoot decision + reach AND the human's target validity/preview, so both directions honour it.
## Static + pure (unit-testable). Wave 5: the inch value is DATA (RulesRegistry "Royal Legion"
## .range_bonus_in for the unit's system/faction); this constant is the byte-identical fallback.
const ROYAL_LEGION_RANGE_BONUS_IN := 4
static func shooting_range_bonus(unit: GameUnit) -> int:
	if unit == null:
		return 0
	# NML-006: active spell tokens with '+X" shooting range' (once) are stamped into unit_properties
	# as "spell_range_mod" by the solo layer — read here so every consumer (AI reach/plan, human
	# target validity, the sight fan's ring) honours them through this ONE bonus source.
	var spell_in := int(unit.unit_properties.get("spell_range_mod", 0))
	if unit.has_special_rule("Royal Legion"):
		return spell_in + int(RulesRegistry.unit_param(unit, "Royal Legion", "range_bonus_in", ROYAL_LEGION_RANGE_BONUS_IN))
	# Coverage wave: DATA aliases of the family (Lustbound — "+4\" range when shooting and +2\" when
	# using Charge actions") via the generic primitive layer; the charge half rides the move bands.
	var alias_in := int(RulesRegistry.best_primitive_param(unit, "Royal Legion", "range_bonus_in", 0))
	return spell_in + alias_in


## Musician move-action bonus (inches) for a unit (wave 5, system-scoped): +1" on move actions when the
## unit carries Musician AND its book fields the rule (RulesRegistry gate — the GFF/AoFS picked-units
## variant still grants the bearer's own move; the pick facet is manual). 0.0 otherwise.
## W-P1 parity (coverage table 20.08.): THE band truth for the LAB. The game
## applies the Musician +1" inside _act() on top of move_bands_for_unit — the
## seven sim sites read the raw bands and were 1" short for carriers. One
## wrapper, one future seam for further band-affecting rules.
static func sim_move_bands(unit: GameUnit) -> Dictionary:
	var bands: Dictionary = move_bands_for_unit(unit, null).duplicate()
	var bonus := musician_move_bonus_in(unit)
	if bonus > 0.0:
		bands["advance"] = float(bands.get("advance", 6)) + bonus
		bands["charge"] = float(bands.get("charge", bands.get("rush", 12))) + bonus
		bands["rush"] = float(bands.get("rush", 12)) + bonus
	return bands


static func musician_move_bonus_in(unit: GameUnit) -> float:
	if unit == null or not RulesRegistry.unit_rule_active(unit, "Musician"):
		return 0.0
	return float(RulesRegistry.unit_param(unit, "Musician", "move_bonus_in", AiCombatMath.MUSICIAN_MOVE_BONUS_IN))


## The Bounding family's carried rule names (Bounding, Wolfborn, Wave-Step, Rapid Blink ...), [] without one.
static func bounding_rule_names(unit: GameUnit) -> Array:
	var out: Array = []
	if unit == null:
		return out
	if RulesRegistry.unit_rule_active(unit, "Bounding"):
		out.append("Bounding")
		return out
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Bounding"):
		out.append(str((e as Dictionary).get("name", "")))
	return out


## The WORST (largest) roll of the Bounding family's on-activation move: 3" per D3 plus the flat inches,
## the same figure as the Bounding leg of `max_activation_advance_bonus_in`. Only the HUMAN's move rings
## and strict cap read it (the player rolls the D3 by hand, so the table shows the best roll); the AI
## rolls its own seeded D3 in `_act` and never reads this.
static func bounding_worst_reach_in(unit: GameUnit) -> float:
	if unit == null:
		return 0.0
	if RulesRegistry.unit_rule_active(unit, "Bounding"):
		return float(bounding_dice_count(RulesRegistry.lookup(RulesRegistry.system_of_unit(unit),
			RulesRegistry.faction_of_unit(unit), "Bounding").get("params", {}))) * 3.0 \
			+ float(RulesRegistry.unit_param(unit, "Bounding", "place_d3_plus", 1))
	var best := 0.0
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Bounding"):
		var sp: Dictionary = (e as Dictionary).get("params", {})
		best = maxf(best, float(bounding_dice_count(sp)) * 3.0 + float(sp.get("place_d3_plus", 0)))
	return best


## Rules 3.6: the Bravery rule's two spellings (see `morale_bonus_of`).
const BRAVERY_FAMILY: Array = ["Bravery Aura", "Bravery"]


## Banner's morale-test bonus for a unit (wave 5): +1 when the unit or an attached hero carries Banner
## AND its book fields the rule for this system (RulesRegistry gate; the bonus value is data with the
## constant fallback). Coverage wave: DATA aliases of the family (Courage Aura, Hold the Line, Hive
## Bond, …) resolve through the generic primitive layer — the strongest single bonus applies (rule
## effects of the same name never stack; different names are one family here, best-of keeps it sane).
## Rules 3.6 (EPOCH_73_V36): Bravery Aura is the one exception — it is its own source and ADDS to the best
## of the rest (Banner + Bravery Aura = +2); its carrier name and the bare base the aura expansion stamps
## beside it are ONE rule, so they share one best-of.
## Gap 18a: moved here from main.gd so the dice path and BattleSim read ONE truth (the sim stamps it
## at capture time — this walks the registry, far too costly per activation).
static func morale_bonus_of(unit: GameUnit) -> int:
	return int(morale_bonus_named_of(unit).get("bonus", 0))


## FAB-C20: same walk, plus the Banner-family entry that supplied the winning bonus. The number stays
## the ONE truth; callers that need the entry's name read it here instead of re-walking the family.
static func morale_bonus_named_of(unit: GameUnit) -> Dictionary:
	var best := 0
	var best_name := ""
	var bravery := 0
	var bravery_name := ""
	var members: Array = [unit]
	if unit != null and unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	var valiant_majority: bool = AiEv.rule_on_most_models(unit, "Valiant")
	for m in members:
		var member := m as GameUnit
		if member == null or member.get_alive_count() == 0:
			continue
		if RulesRegistry.unit_rule_active(member, "Banner"):
			var plain := int(RulesRegistry.unit_param(member, "Banner", "morale_bonus",
				AiCombatMath.BANNER_MORALE_BONUS))
			if plain > best:
				best = plain
				best_name = "Banner"
		for e in RulesRegistry.unit_rules_of_primitive(member, "Banner"):
			var ed := e as Dictionary
			var rule_name := str(ed["name"])
			if rule_name == "Banner":
				continue
			# MOR-09 Valiant (rules 3.6): "Valiant" needs a strict model majority; the 3.5 spellings
			# (Hold the Line, Hive Bond) keep their printed shape and always count.
			if rule_name == "Valiant" and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 \
					and not valiant_majority:
				continue
			var entry_bonus := int((ed.get("params", {}) as Dictionary).get("morale_bonus", 0))
			if rule_name in BRAVERY_FAMILY and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
				if entry_bonus > bravery:
					bravery = entry_bonus
					bravery_name = rule_name
				continue
			if entry_bonus > best:
				best = entry_bonus
				best_name = rule_name
	var shown := best_name if not best_name.is_empty() else "Banner"
	if bravery > 0:
		shown = bravery_name if best == 0 else shown + " + " + bravery_name
	return {"bonus": best + bravery + morale_rating_of(unit), "name": shown}


## MOR-09 Valiant — the Banner-family share that only counts beyond the distance gate. MAX, never a sum.
const VALIANT_FAMILY: Array = ["Valiant", "Hold the Line", "Hive Bond"]
static func valiant_bonus_of(unit: GameUnit) -> int:
	var best := 0
	var members: Array = [unit]
	if unit != null and unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	var valiant_majority: bool = AiEv.rule_on_most_models(unit, "Valiant")
	for m in members:
		var member := m as GameUnit
		if member == null or member.get_alive_count() == 0:
			continue
		for e in RulesRegistry.unit_rules_of_primitive(member, "Banner"):
			var ed := e as Dictionary
			var rule_name := str(ed["name"])
			if not (rule_name in VALIANT_FAMILY):
				continue
			if rule_name == "Valiant" and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 \
					and not valiant_majority:
				continue
			best = maxi(best, int((ed.get("params", {}) as Dictionary).get("morale_bonus", 0)))
	return best


static func morale_rating_of(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var best := 0
	for value in [unit] + unit.get_attached_heroes():
		var member := value as GameUnit
		if member == null or member.get_alive_count() == 0:
			continue
		for entry in RulesRegistry.unit_rules_of_primitive(member, "Morale"):
			if str((entry.get("params", {}) as Dictionary).get("rating", "")) == "X":
				best = maxi(best, int(entry.get("rating", 0)))
	return best

## A1b-1 — NET of a unit's currently active spell/token modifiers, for BattleSim's snapshot.
## scripts/solo reads the DURABLE mirror (unit.unit_properties["spell_records"], main.gd:3530-3563)
## rather than main.gd's live _solo_spell_mods — BattleSim runs off a cloned board, no main.gd instance to ask.
static func active_mod_net_of(unit: GameUnit) -> Dictionary:
	var net := {"hit": 0, "def": 0, "morale": 0, "range_in": 0.0, "advance": 0.0, "rush": 0.0}
	if unit == null:
		return net
	var records: Array = unit.unit_properties.get("spell_records", [])
	if records.is_empty():
		return net
	# scope ("melee"/"shooting") splits some records and a capture-time snapshot doesn't know
	# which attack type is coming, so each role is read for both and deduped — the same union
	# main.gd:5514 uses to name what a defense mod WOULD have given either attack type.
	var union := func(role: String) -> Array:
		var seen: Array = []
		for melee in [false, true]:
			for rd in AiSpell.mods_for(records, role, melee):
				if not seen.has(rd):
					seen.append(rd)
		return seen
	for rd in union.call("attacker_own"):
		net["hit"] += int((rd as Dictionary).get("hit_mod", 0))
	for rd in union.call("defense"):
		net["def"] += int((rd as Dictionary).get("def_mod", 0))
	for rd in union.call("morale"):
		net["morale"] += int((rd as Dictionary).get("morale_mod", 0))
	for rd in union.call("range"):
		net["range_in"] += float((rd as Dictionary).get("range_in", 0))
	for rd in union.call("speed"):
		net["advance"] += float((rd as Dictionary).get("advance_in", 0))
		net["rush"] += float((rd as Dictionary).get("rush_in", 0))
	return net


## NML-1049: the LARGEST extra Advance inches an activation can put on top of
## sim_move_bands — Bounding's placement (worst roll: 3" per die + the flat), the
## once-per-game Speed-Feat family and Teleport, exactly what _act() adds to
## `advance` before handing the band to _flank_goal. For REACH GATES only: worst
## case on purpose, since over-estimating only over-offers while under-estimating
## silently deletes a legal move. Deliberately NOT folded into sim_move_bands —
## that is the band the sim EXECUTES with, and these are rolled per activation.
static func max_activation_advance_bonus_in(unit: GameUnit) -> float:
	if unit == null:
		return 0.0
	var bonus := 0.0
	if RulesRegistry.unit_rule_active(unit, "Bounding"):
		bonus += float(bounding_dice_count(RulesRegistry.lookup(RulesRegistry.system_of_unit(unit),
			RulesRegistry.faction_of_unit(unit), "Bounding").get("params", {}))) * 3.0 \
			+ float(RulesRegistry.unit_param(unit, "Bounding", "place_d3_plus", 1))
	else:
		var best := 0.0
		for e in RulesRegistry.unit_rules_of_primitive(unit, "Bounding"):
			var sp: Dictionary = (e as Dictionary).get("params", {})
			best = maxf(best, float(bounding_dice_count(sp)) * 3.0 + float(sp.get("place_d3_plus", 0)))
		bonus += best
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Quick"):
		var spq: Dictionary = (e as Dictionary).get("params", {})
		if int(spq.get("uses_per_game", 0)) > 0:
			bonus += maxf(0.0, float(spq.get("advance_mod", 2)))
	var tele := "Teleport" if RulesRegistry.unit_rule_active(unit, "Teleport") else ""
	if tele.is_empty():
		for te in RulesRegistry.unit_rules_of_primitive(unit, "Teleport"):
			if str((te as Dictionary)["name"]) != "Teleport":
				tele = str((te as Dictionary)["name"])
				break
	if not tele.is_empty():
		bonus += maxf(0.0, float(RulesRegistry.unit_param(unit, tele, "advance_bonus_in", 3.0)))
	return bonus


# ===== Aircraft (GF Advanced Rules v3.5.1; system-scoped via RulesRegistry — AI plausibility wave 1) =====

## Whether the unit flies as an Aircraft — system-scoped: the rule only fires where the unit's book
## fields it (the committed mechanics maps automate it for GF v3.5.1 only; AoF/AoFS/AoFR/GFF v3.5.1
## print no such rule, verified against the official PDFs).
static func is_aircraft(unit: GameUnit) -> bool:
	return unit != null and RulesRegistry.unit_rule_active(unit, "Aircraft")


## Whether the unit may move through friendly and enemy units — system-scoped (Goblins/Ghostly
## Undead, aof/aofs/aofr): the committed mechanics maps resolve this only where the army books
## print the rule (Traversal: "May move through friendly and enemy units").
static func is_traversal(unit: GameUnit) -> bool:
	return unit != null and RulesRegistry.unit_rule_active(unit, "Traversal")


## Flying (GF/AoF Core Rules 3.6.0 p.2) may move through units: from EPOCH_75_TABLE_FIXES the AI's route ignores
## other units' spacing zones like Traversal (the rest position keeps the 1" spacing). Below it, replays
## keep the old walker routing.
static func flies_through_units(unit: GameUnit) -> bool:
	return unit != null and unit.has_special_rule("Flying") and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_75_TABLE_FIXES


## Range penalty (inches) a shooter suffers when targeting `target` — the Aircraft rule reduces every
## enemy's range against it (system-scoped data; 0 for anything that is not an aircraft).
static func target_range_penalty_in(target: GameUnit) -> float:
	if not is_aircraft(target):
		return 0.0
	return float(RulesRegistry.unit_param(target, "Aircraft", "target_range_penalty_in", AIRCRAFT_TARGET_RANGE_PENALTY_IN))


static func ranged_shroud_spec(target: GameUnit) -> Dictionary:
	if target == null:
		return {}
	if AiEv.most_models_family_on(target, "Ranged Shrouding"):
		return {"name": "Ranged Shrouding",
			"range_penalty_in": RulesRegistry.unit_param(target, "Ranged Shrouding", "range_penalty_in", AiCombatMath.SHROUD_RANGE_PENALTY_IN),
			"floor_in": RulesRegistry.unit_param(target, "Ranged Shrouding", "floor_in", AiCombatMath.SHROUD_FLOOR_IN)}
	for e in RulesRegistry.unit_rules_of_primitive(target, "Ranged Shrouding"):
		var name := str((e as Dictionary).get("name", ""))
		if name == "Ranged Shrouding" or not AiEv.rule_on_all_models(target, name):
			continue
		var params: Dictionary = (e as Dictionary).get("params", {})
		return {"name": name,
			"range_penalty_in": params.get("range_penalty_in", AiCombatMath.SHROUD_RANGE_PENALTY_IN),
			"floor_in": params.get("floor_in", AiCombatMath.SHROUD_FLOOR_IN)}
	return {}


## Ranged Shrouding (army-book: "-6\" range to a min. of 6\" when trying to shoot units where all models
## have this rule"): the working reach against `target` — untouched when the rule is absent. Registry-
## tuned penalty/floor; the aura-granted form is expanded at import (aura wave), so the plain rule check
## sees it too.
static func ranged_shroud_reach_in(reach_in: float, target: GameUnit) -> float:
	var spec := ranged_shroud_spec(target)
	if spec.is_empty():
		return reach_in
	return AiCombatMath.shrouded_reach(reach_in, float(spec["range_penalty_in"]), float(spec["floor_in"]))


## #845 option (b) — the ONE-charge reach bonus a friendly unit gets against a TARGET carrying an
## attackers-side "Rapid Charge" grant (the Mark's record on the marked enemy): the granting rule's
## own registry `rush_mod` for the CHARGER's book, never a literal 4. 0.0 when the target carries
## none. Target-aware only: callers fold it into the one charge's working reach, never into the
## permanent bands / the shared spell_move_mod stamp / the human UI rings.
static func rapid_charge_reach_bonus_in(unit: GameUnit, target: GameUnit) -> float:
	if unit == null or target == null:
		return 0.0
	var records: Array = target.unit_properties.get("spell_records", [])
	if not AiSpell.attacker_grants_from_target(records).has("Rapid Charge"):
		return 0.0
	var system := RulesRegistry.system_of_unit(unit)
	var faction := RulesRegistry.faction_of_unit(unit)
	return float(RulesRegistry.lookup(system, faction, "Rapid Charge").get("params", {}).get("rush_mod", 0))


## Army books 3.6.1 (EPOCH_110_EDITION_361): a not-moved shrouding row (`unmoved`) is gone for the round once the target
## activated and moved in its OWN activation (`act_moved_round` == `round_now`, lead ruling R2; the core's melee_shroud_unmoved).
## `round_now` < 0 = no round known: the penalty stands.
static func _shroud_gone(target: GameUnit, params: Dictionary, round_now: int) -> bool:
	return round_now >= 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_110_EDITION_361 and bool(params.get("unmoved", false)) \
		and int(target.unit_properties.get("act_moved_round", -1)) == round_now


## The round the not-moved rows compare against (-1 without an army manager).
func _round_now() -> int:
	return army_manager.current_round if army_manager != null else -1


## Melee Shrouding (army-book: "-3\" movement to a min. of 6\" when trying to charge units where all
## models have this rule"): the working charge reach against `target`.
static func melee_shroud_charge_in(rush_in: float, target: GameUnit, round_now := -1) -> float:
	if target == null:
		return rush_in
	if AiEv.most_models_family_on(target, "Melee Shrouding") and not _shroud_gone(target, RulesRegistry.lookup(
			RulesRegistry.system_of_unit(target), RulesRegistry.faction_of_unit(target), "Melee Shrouding").get("params", {}), round_now):
		return AiCombatMath.shrouded_reach(rush_in,
			float(RulesRegistry.unit_param(target, "Melee Shrouding", "move_penalty_in", AiCombatMath.SHROUD_CHARGE_PENALTY_IN)),
			float(RulesRegistry.unit_param(target, "Melee Shrouding", "floor_in", AiCombatMath.SHROUD_FLOOR_IN)))
	# Coverage wave: Melee-Shrouding aliases AND the melee half of composite Ranged-Shrouding
	# aliases (Darkborn: "-2\" movement to a min. of 6\" when trying to charge").
	for prim in ["Melee Shrouding", "Ranged Shrouding"]:
		for e in RulesRegistry.unit_rules_of_primitive(target, prim):
			var ed := e as Dictionary
			var n := str(ed["name"])
			if n == "Melee Shrouding" or n == "Ranged Shrouding" or not AiEv.rule_on_all_models(target, n):
				continue
			var sp: Dictionary = ed.get("params", {})
			var pen := float(sp.get("move_penalty_in", sp.get("melee_move_penalty_in", 0.0)))
			if pen <= 0.0 or _shroud_gone(target, sp, round_now):
				continue
			return AiCombatMath.shrouded_reach(rush_in, pen,
				float(sp.get("melee_floor_in", sp.get("floor_in", AiCombatMath.SHROUD_FLOOR_IN))))
	return rush_in


## The effective shooting reach against `target`: the Aircraft target penalty (flat -12") and Ranged
## Shrouding (-6" floored at 6") folded into ONE seam, so every range gate measures the same reach.
static func effective_shoot_reach_in(reach_in: float, target: GameUnit) -> float:
	return ranged_shroud_reach_in(maxf(reach_in - target_range_penalty_in(target), 0.0), target)


## The AI's fixed aircraft move length (inches) — the solo-AI section pins aircraft at a straight 30"
## every activation (which also satisfies the core rule's mandatory minimum).
static func aircraft_move_in(unit: GameUnit) -> float:
	return float(RulesRegistry.unit_param(unit, "Aircraft", "solo_move_in", AIRCRAFT_MOVE_IN))


## Alive models of a unit INCLUDING its attached heroes — a unit with a joined hero is destroyed only
## when BOTH are gone (GF/AoF v3.5.1 "Heroes": the hero is part of the unit). The shared truth behind
## the battle log's destroyed-check and main's wound summaries.
static func combined_alive(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var n: int = unit.get_alive_count()
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			# `is GameUnit`, not a null check: mid-load these entries can still be the serialized
			# unit_id STRINGS, and casting one is a hard error (see save_manager's load order).
			if h is GameUnit:
				n += (h as GameUnit).get_alive_count()
	return n


# === Reanimation (army-book, Robot Legions 3.5.2) ===========================================
# Official text: "When a unit where all models have this rule is activated, roll as many dice as the
# max. number of models/wounds it could restore. For each 5+ you may restore one model/wound. Note
# that new models may only be restored if they can be placed in coherency with non-restored models."
# The rule reaches the table ONLY through the hero upgrade "Reanimation Aura" ("This model and its
# unit get Reanimation"), which the army import expands onto the unit + every attached hero.
#
# The three pure halves live here so they are testable without the scene: who carries the rule right
# now, how big the die pool is, and how the successes are spent. main.gd owns the tray roll, the
# placement and the log lines.

const REANIMATION_RULE := "Reanimation"
const REANIMATION_AURA := "Reanimation Aura"
## Each 5+ restores one model or one wound (registry-parametrised in main).
const REANIMATION_TARGET := 5


## Exact-name rule check — NEVER GameUnit.has_special_rule here: that one is PREFIX based, so a unit
## carrying only "Reanimation Aura" would answer true for "Reanimation" and the aura could never end.
static func has_exact_rule(unit: GameUnit, rule_name: String) -> bool:
	if unit == null:
		return false
	for r in unit.get_special_rules():
		var n := str(r) if r is String else str((r as Dictionary).get("name", ""))
		if n.strip_edges() == rule_name:
			return true
	return false


## Whether `rule_name` sits on `unit` only because an aura carrier granted it at import
## (OPRArmyManager._expand_auras stamps the provenance). An aura-granted rule dies with its carrier;
## a rule the unit owns itself does not.
static func rule_is_aura_granted(unit: GameUnit, rule_name: String) -> bool:
	if unit == null:
		return false
	return (unit.unit_properties.get("aura_granted", []) as Array).has(rule_name)


## The chain (unit + attached heroes) whose models Reanimation may restore RIGHT NOW.
## A LIVING aura carrier projects the rule over the whole chain ("this model and its unit"); without
## one, only members that own the base rule themselves qualify — so a fallen Re-Animator takes the
## rule with him even though the import stamped "Reanimation" onto the unit. REVIVE-MEMBERS (lead
## ruling): the rule needs EVERY model of the unit to carry it, a joined hero included — a standing
## member without its own rule means no reanimation for the chain. Empty = no reanimation.
static func reanimation_members(unit: GameUnit) -> Array:
	if unit == null:
		return []
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h is GameUnit:
				chain.append(h)
	for c in chain:
		var member := c as GameUnit
		if member != null and member.get_alive_count() > 0 and has_exact_rule(member, REANIMATION_AURA):
			return chain
	var out: Array = []
	for c in chain:
		var member := c as GameUnit
		if member != null and has_exact_rule(member, REANIMATION_RULE) \
				and not rule_is_aura_granted(member, REANIMATION_RULE):
			out.append(member)
		elif member != null and member.get_alive_count() > 0:
			return []
	return out


## REVIVE-MEMBERS: a standing member of the chain owns no Reanimation (its rule is not its own) while no Aura bearer, living or
## fallen, is in the chain - the "a joined model lacks the rule" refusal. A fallen Aura bearer is the Aura-ends case instead.
static func reanimation_member_lacks_rule(unit: GameUnit) -> bool:
	var chain: Array = [unit] + (unit.get_attached_heroes() if unit != null and unit.has_method("get_attached_heroes") else [])
	if unit == null or chain.any(func(c) -> bool: return c is GameUnit and has_exact_rule(c, REANIMATION_AURA)):
		return false
	return chain.any(func(c) -> bool: return c is GameUnit and (c as GameUnit).get_alive_count() > 0 \
		and (not has_exact_rule(c, REANIMATION_RULE) or rule_is_aura_granted(c, REANIMATION_RULE)))


## Something in the chain to restore: a fallen or a wounded model.
static func reanimation_chain_missing(unit: GameUnit) -> bool:
	var chain: Array = [unit] + (unit.get_attached_heroes() if unit != null and unit.has_method("get_attached_heroes") else [])
	for c in chain:
		for m in (c as GameUnit).models if c is GameUnit else []:
			if m is ModelInstance and (not (m as ModelInstance).is_alive or (m as ModelInstance).wounds_current < (m as ModelInstance).wounds_max):
				return true
	return false


## A member that carries the aura (alive when `alive_only`) — the carrier named in the aura-ends line.
static func reanimation_aura_carrier(unit: GameUnit, alive_only: bool) -> GameUnit:
	if unit == null:
		return null
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h is GameUnit:
				chain.append(h)
	for c in chain:
		var member := c as GameUnit
		if member == null or not has_exact_rule(member, REANIMATION_AURA):
			continue
		if alive_only and member.get_alive_count() <= 0:
			continue
		return member
	return null


## "The max. number of models/wounds it could restore" — maintainer reading (2026-07-31): the WOUND
## is the currency. A dead model is worth its full wounds_max (a Tough(3) casualty = 3 dice), a living
## wounded model its missing wounds. One die per missing wound, no cap beyond the unit's own shortfall.
static func reanimation_pool(unit: GameUnit) -> int:
	var n := 0
	for m in reanimation_models(unit):
		var mi := m as ModelInstance
		if mi.is_alive:
			n += maxi(mi.wounds_max - mi.wounds_current, 0)
		else:
			n += maxi(mi.wounds_max, 1)
	return n


## Every model of the carrying chain, in a stable order (chain order, then model order).
static func reanimation_models(unit: GameUnit) -> Array:
	var out: Array = []
	for c in reanimation_members(unit):
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.models:
			if m is ModelInstance:
				out.append(m)
	return out


## How `successes` restores are spent — v1 is AUTOMATIC for both sides (owner-click allocation is a
## follow-up ticket). Priority (maintainer decision): top the LIVING wounded up first (heroes before
## rank and file, most-wounded first), then bring casualties back cheapest-first (a Tough(1) trooper
## before a Tough(3) elite) at one wound each, and only then heal the returned models up.
## Returns [{model: ModelInstance, wounds: int, revive: bool}] — deterministic, never over-spending.
static func reanimation_plan(unit: GameUnit, successes: int) -> Array:
	var left := maxi(successes, 0)
	var plan: Array = []
	if left <= 0:
		return plan
	var models: Array = reanimation_models(unit)
	# Phase A — living wounded, topped up. Heroes first, then the biggest gap; index breaks ties so
	# the same board always produces the same allocation.
	var wounded: Array = []
	for i in models.size():
		var mi := models[i] as ModelInstance
		if mi.is_alive and mi.wounds_current < mi.wounds_max:
			wounded.append({"model": mi, "i": i, "gap": mi.wounds_max - mi.wounds_current,
				"hero": 1 if _reanimation_is_hero(mi) else 0})
	wounded.sort_custom(func(a, b):
		if int(a["hero"]) != int(b["hero"]):
			return int(a["hero"]) > int(b["hero"])
		if int(a["gap"]) != int(b["gap"]):
			return int(a["gap"]) > int(b["gap"])
		return int(a["i"]) < int(b["i"]))
	for w in wounded:
		if left <= 0:
			break
		var take: int = mini(int(w["gap"]), left)
		left -= take
		plan.append({"model": w["model"], "wounds": take, "revive": false})
	# Phase B/C — casualties: one wound buys the model back, further wounds heal it up.
	var dead: Array = []
	for i in models.size():
		var mi := models[i] as ModelInstance
		if not mi.is_alive:
			dead.append({"model": mi, "i": i, "cost": maxi(mi.wounds_max, 1)})
	dead.sort_custom(func(a, b):
		if int(a["cost"]) != int(b["cost"]):
			return int(a["cost"]) < int(b["cost"])
		return int(a["i"]) < int(b["i"]))
	var revived: Array = []
	for d in dead:
		if left <= 0:
			break
		left -= 1
		var entry := {"model": d["model"], "wounds": 1, "revive": true}
		plan.append(entry)
		revived.append(entry)
	for entry in revived:
		if left <= 0:
			break
		var mi := (entry as Dictionary)["model"] as ModelInstance
		var top: int = mini(maxi(mi.wounds_max, 1) - 1, left)
		if top > 0:
			left -= top
			(entry as Dictionary)["wounds"] = int((entry as Dictionary)["wounds"]) + top
	return plan


## NML-924 — what a Reanimation success may be spent on RIGHT NOW, in reanimation_models order:
## [{model, revive, capacity}]. `capacity` is how many successes that model can still absorb — a
## casualty is worth its full wounds_max (one success buys it back, further ones heal it up), a living
## wounded model its missing wounds. Two readers: the owner's click prompt draws its targets from this,
## and the "does the owner get a choice at all?" gate counts it. Empty = nothing left to restore.
static func reanimation_candidates(unit: GameUnit) -> Array:
	var out: Array = []
	for m in reanimation_models(unit):
		var mi := m as ModelInstance
		if mi == null:
			continue
		if not mi.is_alive:
			out.append({"model": mi, "revive": true, "capacity": maxi(mi.wounds_max, 1)})
			continue
		var gap: int = mi.wounds_max - mi.wounds_current
		if gap > 0:
			out.append({"model": mi, "revive": false, "capacity": gap})
	return out


## NML-924 — ONE click of the owner's Reanimation allocation: spend a single success on `choice`.
## The cast_pick_step pattern — PURE (it reads the model's own wound fields and nothing else), so every
## branch of the allocation is reachable in a test without a scene, a camera or a die.
##
## Returns {"spent", "revive", "left", "done", "reason"}. A click that buys nothing comes back with
## `spent` false and a `reason` the caller can log (rules-must-log: a refusal that says nothing reads
## like a broken click); `revive` marks the success that puts a casualty back on the table, which is
## the one the placement rule ("in coherency with non-restored models") applies to.
static func reanimation_pick_step(left: int, choice: ModelInstance) -> Dictionary:
	if left <= 0:
		return {"spent": false, "revive": false, "left": 0, "done": true, "reason": "no successes left"}
	if choice == null:
		return {"spent": false, "revive": false, "left": left, "done": false, "reason": "not a model of this unit"}
	if choice.is_alive and choice.wounds_current >= maxi(choice.wounds_max, 1):
		return {"spent": false, "revive": false, "left": left, "done": false, "reason": "it is at full health"}
	var rest: int = left - 1
	return {"spent": true, "revive": not choice.is_alive, "left": rest, "done": rest <= 0, "reason": ""}


## Whether a model belongs to a Hero unit (the plan's first priority band).
static func _reanimation_is_hero(model: ModelInstance) -> bool:
	if model == null or not (model.unit is GameUnit):
		return false
	return (model.unit as GameUnit).is_hero()


# === Reinforcement (army-book, v3.5.3 — byte-identical in all 12 books that field it) ===========
# "When a unit where all models have this rule is Shaken or fully destroyed, you may remove it from
# the table as destroyed and place a new copy of it fully within 12" of any table edge at the
# beginning of the next round after Ambushers have been deployed. Units that deploy via Reinforcement
# can't seize or contest objectives on the round they deploy, and this rule doesn't apply to the new
# copy of the unit."
#
# Maintainer readings pinned here so they are not re-litigated at each call site:
#  - "IS Shaken", not "becomes Shaken": the offer stands for as long as the unit is Shaken.
#  - The landing zone is LITERAL — the band of ANY edge, the enemy's included. Below rules epoch 73
#    (3.5) the book names no enemy distance here, so we use none; from 73 (3.6) the copy also stands
#    over 9" from every enemy model, the Ambush ring.
#  - "all models have this rule": a joined hero is one of the unit's models, so a hero without the
#    rule blocks it — loudly, with a log line, never silently.
#  - The copy loses the rule for real (gone from special_rules, gone from the unit card), rather than
#    being tracked as an invisible "already used" flag.

const REINFORCEMENT_RULE := "Reinforcement"
## The landing strip: the copy must stand FULLY within this many inches of some table edge. The map's
## `within_in` rules (3.6: 9"); this is only the fallback for a missing map.
const REINFORCEMENT_EDGE_IN := 9.0


## The landing strip's depth for `unit` in metres, read from the map's `within_in`.
static func reinforcement_edge_m(unit: GameUnit) -> float:
	return float(RulesRegistry.unit_param(unit, REINFORCEMENT_RULE, "within_in", REINFORCEMENT_EDGE_IN)) * INCHES_TO_METERS


## The no-go ring around every enemy model for a returning copy, in metres: 0 below rules epoch 73
## (3.5 named no enemy distance), the Ambush ring (9") from 73 (3.6).
static func reinforcement_enemy_ring_m() -> float:
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		return AMBUSH_MIN_ENEMY_DIST_M
	return 0.0


## Where the copy may land, in the battle log's words: `within 9" of a table edge`, plus
## ` and over 9" from every enemy` once the ring applies.
static func reinforcement_zone_text(band_m: float) -> String:
	var text := "within %d\" of a table edge" % roundi(band_m / INCHES_TO_METERS)
	if reinforcement_enemy_ring_m() > 0.0:
		text += " and over %d\" from every enemy" % roundi(reinforcement_enemy_ring_m() / INCHES_TO_METERS)
	return text

## The chain that must ALL carry the rule: the unit plus every attached hero.
static func reinforcement_chain(unit: GameUnit) -> Array:
	if unit == null:
		return []
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h is GameUnit:
				chain.append(h)
	return chain


## Whether the rule is present on the unit at all — the gate for SHOWING the radial entry. A carrier
## that cannot use it right now still shows the entry and is refused with a reason (#224 transparency:
## an entry that vanishes reads exactly like a missing rule).
static func reinforcement_offered(unit: GameUnit) -> bool:
	return has_exact_rule(unit, REINFORCEMENT_RULE)


## "" when the rule may fire on `unit` right now; otherwise the reason, ready to be logged verbatim.
## Pure: everything it reads sits on the GameUnit.
static func reinforcement_refusal(unit: GameUnit) -> String:
	if unit == null:
		return "no unit"
	if not has_exact_rule(unit, REINFORCEMENT_RULE):
		return "%s does not have Reinforcement" % unit.get_name()
	# "a unit where ALL MODELS have this rule" — a joined hero counts as one of them.
	for member in reinforcement_chain(unit):
		var m := member as GameUnit
		if m == null or m == unit:
			continue
		if not has_exact_rule(m, REINFORCEMENT_RULE):
			return "%s is joined to %s, who does not have Reinforcement — \"all models have this rule\" is not met" % [
				unit.get_name(), m.get_name()]
	if reinforcement_due_round(unit) > 0:
		return "%s already left the table — its copy is on the way" % unit.get_name()
	if bool(unit.unit_properties.get("reinforcement_spent", false)):
		return "%s has already used Reinforcement" % unit.get_name()
	# "is Shaken or fully destroyed" — the offer stands for as long as the unit IS Shaken.
	if not unit.is_shaken and not unit.is_destroyed():
		return "%s is neither Shaken nor destroyed" % unit.get_name()
	return ""


## The round the copy of a unit sacrificed in `round_no` arrives in: "the beginning of the NEXT round".
static func reinforcement_arrival_round(round_no: int) -> int:
	return round_no + 1


## The round `unit` is waiting for its copy in, or -1 when it is not waiting.
static func reinforcement_due_round(unit: GameUnit) -> int:
	if unit == null:
		return -1
	return int(unit.unit_properties.get("reinforcement_due_round", -1))


## Every unit whose copy is due at the beginning of `round_no` (or earlier — a copy that found no
## room at all keeps its date rather than evaporating). Stable order: registration order.
static func reinforcement_due(all_units: Array, round_no: int) -> Array:
	var out: Array = []
	for u in all_units:
		var gu := u as GameUnit
		if gu == null:
			continue
		var due: int = reinforcement_due_round(gu)
		if due > 0 and due <= round_no:
			out.append(gu)
	return out


## The returning copy's special rules: the same list, with Reinforcement removed. "This rule doesn't
## apply to the new copy" — so it leaves the card, which is what the player actually reads.
static func reinforcement_copy_rules(rules: Array) -> Array:
	var out: Array = []
	for r in rules:
		var n := str(r) if r is String else str((r as Dictionary).get("name", ""))
		if n.strip_edges() == REINFORCEMENT_RULE:
			continue
		out.append(r)
	return out


## The arrival formation as cursor-relative offsets — one row, edge to edge with the standard gap,
## centred on the cursor. Feeds both the human's placement ghost and the automatic spot search, so
## the two never disagree about the unit's footprint. `radii` are the models' base radii in metres.
static func reinforcement_shape(radii: Array, gap_m: float) -> Array:
	var shape: Array = []
	if radii.is_empty():
		return shape
	var width: float = 0.0
	for i in radii.size():
		width += float(radii[i]) * 2.0
		if i > 0:
			width += gap_m
	var cursor: float = -width * 0.5
	for i in radii.size():
		var r: float = float(radii[i])
		cursor += r
		shape.append({"off": Vector2(cursor, 0.0), "r": r})
		cursor += r + gap_m
	return shape


## Whether a base of radius `r` centred at `p` stands FULLY on the table AND FULLY within `margin_m`
## of at least one table edge. Kept here as well as in PlacementGhost.zone_contains so the automatic
## path and the interactive ghost are provably measuring the same strip (both are pinned by tests).
static func reinforcement_spot_in_strip(p: Vector3, r: float, table: Rect2, margin_m: float) -> bool:
	if p.x - r < table.position.x or p.x + r > table.end.x:
		return false
	if p.z - r < table.position.y or p.z + r > table.end.y:
		return false
	# "Fully within m of edge E" = the point of the base FARTHEST from E is still within m of E.
	return (p.x + r) - table.position.x <= margin_m \
		or table.end.x - (p.x - r) <= margin_m \
		or (p.z + r) - table.position.y <= margin_m \
		or table.end.y - (p.z - r) <= margin_m


## The automatic landing spots for a returning copy — the AI's arrival and the human's fallback when
## he cancels the placement ghost. Walks a deterministic lattice over the whole 12" border strip,
## orders it by distance to `prefer`, and greedily takes the first free slot per model.
## `blockers` are [{p: Vector3, r: float}] (every standing base). Returns one position per PLACED
## model, in model order — SHORTER than `radii` when the strip is too crowded, which is the caller's
## cue to forfeit the rest with a log line rather than refusing the whole arrival.
static func reinforcement_spots(radii: Array, table: Rect2, margin_m: float, blockers: Array,
		prefer: Vector3, step_m: float) -> Array:
	var out: Array = []
	if radii.is_empty() or step_m <= 0.0:
		return out
	var taken: Array = []
	for i in radii.size():
		var r: float = float(radii[i])
		var best: Vector3 = Vector3.INF
		var best_d: float = INF
		# The lattice is generated per model because the legal band depends on the model's own radius.
		var x: float = table.position.x + r
		while x <= table.end.x - r + 0.0001:
			var z: float = table.position.y + r
			while z <= table.end.y - r + 0.0001:
				var p := Vector3(x, 0.0, z)
				if reinforcement_spot_in_strip(p, r, table, margin_m):
					var free := true
					for b in blockers:
						var bd := b as Dictionary
						var bp: Vector3 = bd["p"]
						if Vector2(p.x, p.z).distance_to(Vector2(bp.x, bp.z)) < r + float(bd["r"]):
							free = false
							break
					if free:
						for t in taken:
							var td := t as Dictionary
							var tp: Vector3 = td["p"]
							if Vector2(p.x, p.z).distance_to(Vector2(tp.x, tp.z)) < r + float(td["r"]):
								free = false
								break
					if free:
						var d: float = Vector2(p.x, p.z).distance_squared_to(Vector2(prefer.x, prefer.z))
						# Ties break on the lattice walk order, so the same board always answers the same.
						if d < best_d:
							best_d = d
							best = p
				z += step_m
			x += step_m
		if best == Vector3.INF:
			break   # the strip is full — the remaining models are forfeit (caller logs it)
		out.append(best)
		taken.append({"p": best, "r": r})
	return out


## Total model count of a unit INCLUDING its attached heroes (the denominator shown next to
## combined_alive in log lines — "(alive/total)" must count the same pool on both sides).
static func combined_total(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var n: int = unit.models.size()
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h is GameUnit:
				n += (h as GameUnit).models.size()
	return n


## Wounds it would take to FULLY DESTROY a unit including its attached heroes (No Retreat's self-wound
## dice count): the sum of every alive model's remaining wounds. Regiments keep wounds_current in sync
## with the pooled counter (apply_regiment_wounds), so one sum covers loose units and regiments alike;
## the per-model max(…,1) guards a desynced 0 on a model still flagged alive.
static func wounds_to_destroy(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var n: int = 0
	for m in unit.get_alive_models():
		n += maxi(int((m as ModelInstance).wounds_current), 1)
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h != null:
				for m in (h as GameUnit).get_alive_models():
					n += maxi(int((m as ModelInstance).wounds_current), 1)
	return n


## Line of sight between two units via the injected checker (main wires terrain LOS); no checker = clear.
func _has_los(unit: GameUnit, target_unit: GameUnit) -> bool:
	# Prefer the geometric per-model check (matches the shooting resolution's per-model gate); fall back to
	# the coarse unit-centre terrain callable only when no per-model checker is wired (headless tests).
	if unit_los_checker.is_valid():
		return bool(unit_los_checker.call(unit, target_unit))
	if not los_checker.is_valid():
		return true
	return bool(los_checker.call(unit_centre(unit), unit_centre(target_unit)))


## Set each model node to its planned world position (Y preserved) + broadcast the batch. `models` is the
## node-filtered list the positions were planned from (_moving_models), so indices align 1:1.
func _apply_model_positions(models: Array, new_positions: Array, floors: Array = []) -> void:
	var batch: Array = []
	for i in range(mini(models.size(), new_positions.size())):
		var node := (models[i] as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		var np: Vector3 = new_positions[i]
		# Y is preserved unless climbing is wired: then the AI settles on the surface like the drop probe.
		var ny: float = surface_y_provider.call(Vector2(np.x, np.z)) if surface_y_provider.is_valid() \
				and climb_on() else node.global_position.y
		if i < floors.size():   # the move door: the tier the core climbed onto (a generated board's heights are the core's)
			ny = maxf(ny, float(floors[i]))
		node.global_position = Vector3(np.x, ny, np.z)
		if node.has_meta("network_id"):
			batch.append(node.get_meta("network_id"))
			batch.append(node.global_position.x)
			batch.append(node.global_position.y)
			batch.append(node.global_position.z)
	if _preview_depth == 0 and network_manager != null and not batch.is_empty() \
			and network_manager.has_method("broadcast_move_batch"):
		network_manager.broadcast_move_batch(batch)


## Automodus decision 14 (maintainer play test 29.10.2026): after an AI unit is deployed and after every
## move, each model turns (yaw only, +Z forward like ObjectManager.facing_rotation_to) to the nearest enemy
## model on the table plane; in a melee to the nearest model of the `engaged` unit. No enemy on the table:
## the facing stays. Presentation only, so nothing is logged (OPR has no facing rules): only ROUND bases
## turn — an oval's footprint turns with its yaw (SeparationChecker.shape_for_model) and a regiment tray's
## facing is an AoF:R rule, so both keep theirs. Player units and previews are never turned.
var face_enemy := true   # false = the old path (the outcome-identity test runs both)
## Callable(slot) -> bool, main wires solo_ai_slots.has: a hotseat/online Automatic table builds this
## controller for geometry with ai_slot on a HUMAN side. Invalid (tests, tools) = ai_slot is a seat.
var is_ai_seat := Callable()


func face_nearest_enemy(unit: GameUnit, engaged: GameUnit = null) -> void:
	if not face_enemy or _preview_depth > 0 or unit == null or army_manager == null or _is_regiment(unit) \
			or unit_in_reserve(unit) or int(unit.unit_properties.get("player_id", 0)) != ai_slot \
			or (is_ai_seat.is_valid() and not bool(is_ai_seat.call(ai_slot))):
		return
	var pool: Array = army_manager.get_all_game_units() if engaged == null else [engaged] + \
		(engaged.get_attached_heroes() if engaged.has_method("get_attached_heroes") else [])
	var half := _table_half_extents()
	var foes: Array = []
	for g in pool:
		var gu := g as GameUnit
		if gu == null or unit_in_reserve(gu) or int(gu.unit_properties.get("player_id", 0)) == ai_slot:
			continue
		for p in alive_positions(gu):   # the army trays (reserves, the undeployed, cargo) stand off the table
			if absf((p as Vector3).x) <= half.x and absf((p as Vector3).z) <= half.y:
				foes.append(p)
	if foes.is_empty():
		return
	var batch: Array = []
	for m in _moving_models(unit):   # incl. attached heroes, each judged by its own base
		var mu: Variant = (m as ModelInstance).unit
		if bool(((mu as GameUnit) if mu is GameUnit else unit).unit_properties.get("base_is_oval", false)):
			continue
		var node := (m as ModelInstance).node
		var f: Vector3 = foes[nearest_index(node.global_position, foes)]
		node.rotation.y = atan2(f.x - node.global_position.x, f.z - node.global_position.z)
		if node.has_meta("network_id"):
			batch.append_array([node.get_meta("network_id"), node.rotation.y])
	if network_manager != null and not batch.is_empty() and network_manager.has_method("broadcast_rotation_batch"):
		network_manager.broadcast_rotation_batch(batch)


## Every AI unit faces the enemy: the deployment settled, or the battle begins (all doors start_game()).
func face_army_at_enemy() -> void:
	if army_manager != null:
		for u in army_manager.get_game_units_for_player(ai_slot):
			face_nearest_enemy(u as GameUnit)


func _on_army_phase_changed(phase: int) -> void:
	if phase == OPRArmyManager.GamePhase.PLAYING:
		face_army_at_enemy()


## Plan the per-model destination positions for a move by rigid `delta`. A regiment keeps the rigid tray
## slide (documented gap: its block is not obstacle-planned). A LOOSE unit plans base-aware: walls are
## inflated by the moving base's radius (no clipping, no edge-shaving), every OTHER unit's models —
## friendly or enemy — carry a 1" no-go zone (GF/AoF v3.5.1 p.7; on a Charge the target's models are
## body-only so the charge ends at base contact but never passes through, and all other units keep the
## full zone), and difficult/impassable cells are routed around (solo overlay p.57) via the shared
## MovementPlanner in its 0-origin inch frame. The fast path (nothing in the way) stays the exact rigid
## slide. `world_trails` (optional out): one WORLD-space waypoint list per model — the real route taken.
func _plan_positions(unit: GameUnit, models: Array, positions: Array, delta: Vector3, allow_contact: bool,
		world_trails: Array = [], avoid_difficult: bool = true, avoid_dangerous: bool = false,
		charge_target: GameUnit = null, charge_arc_in: float = 0.0, dry_run: bool = false) -> Array:
	if not dry_run:
		last_flow_order = []
	var rigid: Array = []
	for p in positions:
		rigid.append((p as Vector3) + delta)
	if _is_regiment(unit):
		_fill_straight_trails(world_trails, positions, rigid)
		return rigid   # a regiment moves as its rigid tray block — no individual steering
	# Map world XZ (metres, centred at 0) into the planner's non-negative inch frame: shift by the table
	# half-extents, then divide by the inch scale. BOTH extents travel (#215): this used to fold the two
	# axes into one scalar via maxf(half.x, half.y), so on the shipped 6x4 ft table (72"x48") the planner
	# was told the short axis also ran to 72" and happily routed models up to 24" past the table edge.
	# FLYING ignores walls while moving (GF v3.5.1) — planning around ruin walls both wasted movement
	# and fed the gate's wall clamp spurious reverts (live-test Bug 20: the torn winged unit). The
	# REST legality (not ending inside a container) stays with the terrain projection, which is exact.
	var walls_world: Array = [] if unit.has_special_rule("Flying") else _walls_world()
	var ledges_world := _ledges_world(unit)
	if not ledges_world.is_empty():
		walls_world = walls_world.filter(func(w): return not _is_ledge_edge(w, ledges_world))
	var half := _table_half_extents()
	var off := Vector2(half.x, half.y)
	var board_in: float = (half.x * 2.0) / INCHES_TO_METERS      # X extent (long side on a 6x4)
	var board_y_in: float = (half.y * 2.0) / INCHES_TO_METERS    # Y extent (short side on a 6x4)
	var mpos: Array = []
	for p in positions:
		mpos.append((Vector2((p as Vector3).x, (p as Vector3).z) + off) / INCHES_TO_METERS)
	var mdelta := Vector2(delta.x, delta.z) / INCHES_TO_METERS
	var walls_in: Array = []
	for w in walls_world:
		var wa: Vector2 = w[0]
		var wb: Vector2 = w[1]
		walls_in.append([(wa + off) / INCHES_TO_METERS, (wb + off) / INCHES_TO_METERS])
	# Base-aware planner opts: wall clearance = the moving base's radius + epsilon; unit-spacing zones
	# for EVERY other unit (p.7; on a Charge the target is body-only); difficult/impassable cells to
	# route around (p.57 overlay).
	var own_r_m := _move_base_radius_m(models)
	var opts := {"clearance": own_r_m / INCHES_TO_METERS + CLEARANCE_EPS_IN,
		"board_y_in": board_y_in}   # the planner's second axis; without it every bound would be square
	# rules 3.6: a Flying unit flies over ruin ground, so the long-ruin Dangerous price is skipped.
	opts["flying"] = unit.has_special_rule("Flying")
	if not ledges_world.is_empty():
		var ledges_in: Array = []
		for l in ledges_world:
			ledges_in.append({"a": ((l["a"] as Vector2) + off) / INCHES_TO_METERS,
				"b": ((l["b"] as Vector2) + off) / INCHES_TO_METERS, "dy_in": float(l["dy_in"])})
		opts["ledges"] = ledges_in
		if climb_cost_on():
			opts["climb_cost"] = true
	# EPOCH_27_TERRAIN_DEBUFF (sweep A): the carried terrain debuffs ride the SAME opts the
	# planner reads cells from — _terrain_cost_at prices them exactly like a Dangerous/Difficult cell.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_27_TERRAIN_DEBUFF:
		if _chain_has_special_rule(unit, "Dangerous Terrain"):
			opts["dangerous_debuff"] = true
		if _chain_has_special_rule(unit, "Difficult Terrain"):
			opts["difficult_debuff"] = true
	var zones_in: Array = []
	for z in _spacing_zones_world(unit, own_r_m, charge_target if allow_contact else null):
		var zd := z as Dictionary
		zones_in.append({"c": ((zd["c"] as Vector2) + off) / INCHES_TO_METERS,
			"r": float(zd["r"]) / INCHES_TO_METERS})
	if not zones_in.is_empty():
		opts["zones"] = zones_in
	if is_traversal(unit) or flies_through_units(unit):
		opts["zones_rest_only"] = true   # Traversal / Flying: unit-spacing zones stop blocking the ROUTE; rest legality stays strict
	# Rules 3.6 ruins: a move over 6" through one takes the Dangerous test, so route around it like Dangerous
	# ground; a destination inside a ruin stays reachable and the stall escalation can lift it (avoid_dangerous).
	var avoid_unstable := avoid_dangerous and _long_unstable_move(unit, delta) \
		and not _rigid_targets_unstable(positions, delta, own_r_m)
	var sampled := _terrain_grid_in(board_in, off, avoid_difficult, avoid_dangerous, board_y_in, avoid_unstable)
	opts["avoid_cells"] = sampled["avoid"]
	if avoid_difficult or avoid_dangerous or avoid_unstable:
		# Fine, base-radius-inflated avoidance so the routed BASE EDGE clears the terrain too.
		opts["avoid_fine"] = _avoid_fine_cells_in(mpos, mdelta, board_in, off, own_r_m, avoid_difficult, avoid_dangerous, board_y_in, avoid_unstable)
	# Unified-solver inputs (real-game path only): the presence of "radii" selects the C-space / Theta* /
	# funnel + unified-constraint-solver pipeline inside plan_unit_step. Without it the
	# steer+A* path stays byte-identical. radii = per-model base radius (inches)
	# for the anti-overlap constraint; forbid_cells = the fine (1") no-rest terrain set (Impassable +
	# Dangerous) the solver keeps every model out of. Every move runs the solver (no rigid fast-return here)
	# so even a straight slide can never park a model inside forbidden terrain.
	var radii_in: Array = []
	for m in models:
		radii_in.append(model_base_radius_m(m as ModelInstance) / INCHES_TO_METERS)
	opts["radii"] = radii_in
	opts["forbid_cells"] = _forbid_cells_in(mpos, mdelta, board_in, off, own_r_m, board_y_in)
	# NML-230 Breach B: hand the planner the p.11 cap so EVERY generated polyline that enters difficult
	# terrain is trimmed to 6" at the source — the gate-collapse-ladder and boxed/sidestep replans (and
	# the solver's projections) bypass the unit-wide pre-plan reach clamp in _execute_move, which only
	# ever re-checks the pass-1 trails. Strider/Flying ignore difficult (p.13/p.14) and stay uncapped.
	if not (unit.has_special_rule("Flying") or unit.has_special_rule("Strider")):
		opts["difficult_cap_in"] = DIFFICULT_MOVE_CAP_IN
	# CHARGE arc budget (field-test finding 3, charge-reach fix): a charge whose nearest models must DETOUR
	# around obstacles or a LARGE enemy base needs more ARC than the straight-line gap; the delta (aimed at
	# contact) is short, so we hand the planner the FULL charge band as the per-model arc allowance. The
	# target's body-only zone (built above) still clamps the stop AT base contact — the extra budget only
	# lets the route bend around, never overshoot. Non-charge moves pass 0 ⇒ the delta-length allowance.
	if allow_contact and charge_target != null and charge_arc_in > 0.0:
		opts["charge_allowance"] = charge_arc_in   # inches (the planner's frame) — the full charge band
		# The enemy BODY as the reach goal (planner inch frame): a charging model routes toward the target
		# centre and, blocked by its body-only zone, stops at base contact — bending around obstacles to the
		# nearest open face rather than stalling on the along-the-line point (charge-reach fix).
		var tc := unit_centre(charge_target)
		opts["charge_goal"] = (Vector2(tc.x, tc.z) + off) / INCHES_TO_METERS
		# Bug-31: the target's bases in the planner frame — (a) per-model CONTACT SLOTS along the
		# near face (battle line instead of a column at the shared centre), (b) hard no-through
		# zones whose boundary is the legal kiss (a charge may IGNORE 1" spacing to its target,
		# but may never move THROUGH models — GF v3.5.1 p.7).
		var tgt_bases_in: Array = []
		for tm in charge_target.models:
			var tmi := tm as ModelInstance
			if tmi != null and tmi.is_alive and tmi.node != null and is_instance_valid(tmi.node):
				var tp := tmi.node.global_position
				tgt_bases_in.append([(Vector2(tp.x, tp.z) + off) / INCHES_TO_METERS,
					model_base_radius_m(tmi) / INCHES_TO_METERS])
		if not tgt_bases_in.is_empty():
			opts["charge_tgt_bases"] = tgt_bases_in
			opts["charge_slots"] = MovementPlanner.charge_contact_slots(mpos, radii_in, tgt_bases_in)
	var plan_trails: Array = []
	# SPECULATIVE-PREWARM CACHE (Task 16): the planner is pure over its inputs, so a plan computed for an
	# exact input signature is reusable verbatim. Interactive play pre-plans the next activations during
	# the HUMAN's turn (prewarm_plan below) and fills this cache; a hit here makes the AI's own turn
	# instant. INERT IN BATCH (_solo_batch) → self-play stays byte-identical + deterministic (verifiable).
	# A miss always recomputes exactly as before, so a cache miss can never change the result.
	var plan_key := ""
	if prewarm_enabled and not dry_run:
		plan_key = _plan_signature(mpos, mdelta, walls_in, sampled["grid"], allow_contact, board_in, opts)
		var hit: Dictionary = _plan_cache.get(plan_key, {})
		if not hit.is_empty():
			plan_trails.assign((hit["trails"] as Array).duplicate(true))
			last_flow_order = (hit["flow_order"] as Array).duplicate()
			_plan_cache_hits += 1
			return (hit["planned"] as Array).duplicate(true)
	# NML-1072: real-move pathfinding (C-space/Theta*/funnel) — the LIVE
	# activation's execution, distinct from the imagined rollout's resolve().
	# NML-1073 M4-0a: env NML_MOVE_DUMP=<dir> records this call's FULL input + the plan it returns
	# (moves_calls.jsonl) — the Rust port's per-plan-call contract. Unset (default) = begin() returns
	# {} and finish() no-ops: byte-identical plan either way.
	# NML-1073 M4-6a: ONE dictionary, both readers — the recorder and the Rust
	# move seam receive the identical object, so neither can describe the call
	# differently from the other.
	var mctx := {"unit": unit.get_name(), "act": _move_act_seq, "round": _current_round(),
		"rung": "reach_in=%.4f avoid_difficult=%s avoid_dangerous=%s allow_contact=%s" % [
			charge_arc_in, avoid_difficult, avoid_dangerous, allow_contact],
		"model_pos": mpos, "delta": mdelta, "walls": walls_in, "grid": sampled["grid"],
		"allow_contact": allow_contact, "board_in": board_in, "opts": opts, "terrain_cb": terrain_type_at}
	var mrec := MoveRecorder.begin(mctx) if not dry_run and _preview_depth == 0 else {}
	var _prof_mv_t0 := BattleSim.prof_t0() if not dry_run else 0
	var trace_before: bool = MovementPlanner.trace_on
	if dry_run:
		MovementPlanner.trace_on = false
	var planned: Array
	if _move_seam_on():
		planned = _core_move_plan(mctx, mpos, mdelta, walls_in, sampled["grid"],
			allow_contact, board_in, plan_trails, opts)
	else:
		planned = MovementPlanner.plan_unit_step(mpos, mdelta, walls_in, sampled["grid"],
			allow_contact, board_in, plan_trails, opts)
	if dry_run:
		MovementPlanner.trace_on = trace_before
	else:
		BattleSim.prof_mark("move", _prof_mv_t0)
		MoveRecorder.finish(mrec, planned, plan_trails, opts)
	if prewarm_enabled and not dry_run and not plan_key.is_empty():
		_plan_cache_store(plan_key, planned, plan_trails, opts.get("flow_order", []))
	# The sequential per-model flow (finding 7) writes back the order its models filed to their slots, so the
	# presentation glides each model individually in that order (main._solo_animate_move).
	if not dry_run:
		last_flow_order = (opts.get("flow_order", []) as Array).duplicate()
	# The unified solver (solve_formation, inside plan_unit_step) resolves unit-spacing, own-base separation,
	# coherency and terrain-avoidance TOGETHER — but its least-violating fallback can still KEEP a residual
	# violation. The HARD final gate (findings 3 + 6) that guarantees them is applied by the CALLER
	# (_execute_move) AFTER the distance-truth trim, so the trim can never cut a gate-corrected (pulled-back)
	# endpoint off its trail. Here we only convert the solver's inch positions to world + build the route trail.
	var out: Array = []
	if world_trails != null:
		world_trails.clear()
	for i in range(positions.size()):
		var pi: Vector2 = planned[i] if i < planned.size() else mpos[i]
		var world := (pi * INCHES_TO_METERS) - off
		var src: Vector3 = positions[i]
		out.append(Vector3(world.x, src.y, world.y))
		if world_trails != null:
			var leg: Array = []
			if i < plan_trails.size():
				for wp in plan_trails[i]:
					var wv := ((wp as Vector2) * INCHES_TO_METERS) - off
					leg.append(Vector3(wv.x, src.y, wv.y))
			if leg.is_empty() or (leg.back() as Vector3).distance_to(out[i]) > OVERLAP_EPS_M:
				leg.append(out[i])
			if leg.size() < 2:
				leg = [src, out[i]]
			world_trails.append(leg)
	return out


# === HARD final placement gate (field-test findings 3 + 6 — real-game loose-unit path only) ==========
# The formation solver only APPROXIMATES the placement rules; its least-violating fallback can keep a
# residual violation the self-play audit still flags. This gate ENFORCES three invariants after every loose
# AI move, in the order the maintainer specified — terrain → overlap → coherency-shorten — iterated to a
# bounded fixed point, using the SAME base geometry (SeparationChecker) and coherency thresholds
# (CoherencyChecker) the audit measures, so the numbers actually drop:
#   (3a) NO model rests in impassable terrain (CONTAINER/RUINS — GF/AoF v3.5.1 p.7 "may never move through");
#   (3b) NO base overlaps ANY other base — same unit, other units, enemies (p.7; ported
#        SeparationResolver.resolve_overlaps, escape-scan-guaranteed to reach edge ≥ 0);
#   (6)  the unit ENDS in coherency (p.7; shorten the whole move back along its taut line toward the
#        coherent START until coherency holds — the unit began coherent, so a coherent result always exists).
# A CHARGE (allow_contact) must reach base contact with its target, so it skips the coherency + terrain
# shorten but STILL resolves overlap to CONTACT (edge ≥ 0): it touches, never moves through (p.7/p.8).
# The sim never calls this (it plans through MovementPlanner directly), so the fairness oracle is untouched.

## XZ distance (metres) between two world points — the gate's displacement measure (Y is height).
static func _xz_dist_m(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## NML-230 Breach A: per-model gate-displacement budgets (metres) for _finalize_placement — how far the
## gate's physical corrections may still displace each model beyond its planned endpoint before the
## RETRACED trail (which appends the correction — _retrace_to) would exceed the model's legal band.
## Budget = the granted reach, difficult-capped for a model whose OWN route entered difficult terrain
## (p.11 — the compound class: 6"-capped route + multi-inch gate pull); slack = budget − walked arc +
## the packed-contact epsilon (full-band movers in a deploy-packed line always need a mm-scale
## un-stack — the trip-band lesson: never route every packed advance into the shorten/ladder).
func _gate_disp_caps_m(trails: Array, trail_radii_m: Array, reach_in: float, ignores_difficult: bool,
		ledges_w: Array = []) -> Array:
	var caps: Array = []
	for i in range(trails.size()):
		var leg := trails[i] as Array
		var budget_in := reach_in
		if not ignores_difficult \
				and _trails_cross_difficult([leg], [float(trail_radii_m[i]) if i < trail_radii_m.size() else 0.0]):
			budget_in = minf(budget_in, DIFFICULT_MOVE_CAP_IN)
		var walked_in: float = _priced_len_m(leg, ledges_w) / INCHES_TO_METERS   # a climb paid is walked (p.11)
		caps.append((maxf(0.0, budget_in - walked_in) + GATE_SLACK_EPS_IN) * INCHES_TO_METERS)
	return caps


## Truncate one gate correction to the model's band-slack circle around its planned endpoint (XZ, Y
## kept). Marks the model in _gate_clamped_models when the truncation actually bit (the accepted gate
## call's count feeds the one-line battle log — rules-must-log doctrine).
func _cap_gate_disp(cand: Vector3, planned: Vector3, cap_m: float, idx: int) -> Vector3:
	var off := Vector2(cand.x - planned.x, cand.z - planned.z)
	if off.length() <= cap_m:
		return cand
	_gate_clamped_models[idx] = true
	var lim := off.normalized() * cap_m
	return Vector3(planned.x + lim.x, cand.y, planned.z + lim.y)


## Resolve the placement invariants for one loose move. `start_world` = the coherent, overlap-free pre-move
## positions (a legal fallback the coherency-shorten can always retreat to); `planned_world` = the solver's
## output. Returns NEW world positions. Reads live obstacle node positions; mutates nothing on the scene.
func _finalize_placement(unit: GameUnit, models: Array, start_world: Array, planned_world: Array,
		allow_contact: bool, _charge_target: GameUnit, disp_caps_m: Array = []) -> Array:
	var cfg: Array = planned_world.duplicate()
	var n := models.size()
	_gate_clamped_models = {}
	if n == 0:
		return cfg
	# BELT AND BRACES (#215). The planner is axis-correct now, but this gate is the LAST seam before a plan
	# becomes real positions, and it only ever clamped its OWN correction candidates — an incoming plan was
	# taken on trust. Clamp it per axis FIRST, so no future planner regression can put a model off the table
	# again, and every later correction starts from a legal configuration. Same rule the rest of the
	# controller applies (_clamp_to_bounds keeps models a hair inside the edge).
	var clamped_by_m := 0.0
	for i in range(cfg.size()):
		var inb := _clamp_to_bounds(cfg[i] as Vector3)
		clamped_by_m = maxf(clamped_by_m, _xz_dist_m(inb, cfg[i] as Vector3))
		cfg[i] = inb
	if clamped_by_m > BOARD_CLAMP_NOTE_EPS_M:
		board_clamp_notes.append("AI path clamped to the table edge (%s)" % unit.get_name())
	var gate_flying := unit.has_special_rule("Flying")   # Bug 20: wall clamp must not revert legal fly-overs
	var gate_traversal := is_traversal(unit)   # Traversal: the gate chord may cut through another unit's base; walls/terrain still clamp
	var obstacles := _external_obstacle_shapes(unit)
	# The wall board, captured ONCE for this gate call and handed to the coherency repair (terrain rest
	# checks + projections). Empty when no provider is wired; identical to the repair's own cache read.
	var gate_walls: Array = _rest_walls()
	# NML-230 Breach A: the gate's physical corrections (terrain projection + overlap push + straggler
	# pull) share ONE per-model displacement budget — the band slack the walked route left over
	# (disp_caps_m, metres, from _gate_disp_caps_m) — because _retrace_to appends the total
	# planned→final displacement to the walked trail (probe games: models at band+2.0" exactly).
	# A charge passes none (its contact push owns the endpoint and pushes back off the target); the
	# regroup legaliser passes none (regroup is un-banded gathering, its own action).
	var caps: Array = disp_caps_m if (not allow_contact and disp_caps_m.size() == n) else []
	# (terrain) Project every model out of forbidden terrain (impassable CONTAINER/RUINS + DANGEROUS — a model
	# should not REST in either). A charge keeps its CONTACT models untouched (base contact owns their
	# spot), but every NON-contact model still may not rest inside a container (container wave: a charge
	# next to a box parked bases edge-in — "may never move through", and resting inside is worse).
	if not allow_contact:
		for i in range(n):
			var proj := _project_out_forbidden_world(cfg[i], model_base_radius_m(models[i] as ModelInstance))
			if not caps.is_empty() and _xz_dist_m(proj, planned_world[i] as Vector3) > float(caps[i]):
				# Projection beyond the band slack: keep the route-true spot (a PARTIAL projection would
				# still rest in forbidden ground) — the predicates below hand the debt to the
				# shorten/ladder at a shorter reach (the wall-clamp discipline: route truth wins).
				_gate_clamped_models[i] = true
			else:
				cfg[i] = proj
	elif _charge_target != null:
		var eps_m: float = SeparationChecker.BASE_CONTACT_EPSILON_INCHES * INCHES_TO_METERS
		for i in range(n):
			var mi := models[i] as ModelInstance
			var in_contact := false
			for tm in _moving_models(_charge_target):
				var tmi := tm as ModelInstance
				if tmi == null or tmi.node == null or not is_instance_valid(tmi.node):
					continue
				var gap: float = (cfg[i] as Vector3).distance_to(tmi.node.global_position) \
					- model_base_radius_m(mi) - model_base_radius_m(tmi)
				if gap <= eps_m * 4.0:
					in_contact = true
					break
			if not in_contact:
				cfg[i] = _project_out_forbidden_world(cfg[i], model_base_radius_m(mi))
	# (overlap) Push every base off every other base — own unit, other units, enemies (SeparationResolver,
	# escape-scan-guaranteed to edge ≥ 0). On a charge this pushes exactly to CONTACT with the target, never through.
	_resolve_overlaps_world(models, cfg, obstacles, planned_world if not caps.is_empty() else [], caps)
	if allow_contact or n == 1:
		if allow_contact and n > 1:
			# CHARGE COHERENCY (GF v3.5.1 p.9, wording verified: "…whilst still maintaining unit
			# coherency" — live-test audit act37/42): a charge is NOT exempt from the chain. The
			# straggler pull walks non-contact models back into link range; contact models are the
			# largest component and stay put, so the reached contact is never undone.
			var charge_chain: float = CoherencyChecker.book_chain_in(unit)
			if not _config_coherent_world(models, cfg, charge_chain):
				_pull_stragglers_coherent_world(models, cfg, obstacles, charge_chain, [], [], gate_walls)
		return _clamp_gate_walls(planned_world, cfg, models, gate_flying, gate_traversal, obstacles)   # charge: contact reached; single model: done
	# (coherency) If the unit is coherent AND overlap-free, keep the full move. Otherwise shorten the whole
	# move back along its taut line toward the coherent, overlap-free START until BOTH hold — the unit began
	# legal, so a legal factor always exists (t = 0), and the search takes the largest one (GF/AoF v3.5.1 p.7:
	# "or as close as possible"). Making the shorten OVERLAP-AWARE stops the coherency pull-back from dragging a
	# model back INTO a friendly unit near its start (self-play: the residual inter/intra overlap after v1).
	var max_chain: float = CoherencyChecker.book_chain_in(unit)
	if _config_coherent_world(models, cfg, max_chain) and _config_overlap_free(models, cfg, obstacles) \
			and _config_terrain_clear(models, cfg, gate_walls):
		return _clamp_gate_walls_keep_coherent(planned_world, cfg, models, gate_flying, gate_traversal, obstacles, start_world, max_chain)
	# MINIMAL per-model coherency repair FIRST (field-test round 6 findings 2/3): pull only the stragglers into
	# the coherent set, leaving the models that advanced correctly at their FULL move. The whole-unit shorten
	# below blends the ENTIRE unit back toward the start, which systematically under-moved the advance (and so
	# left the unit short of shooting range — finding 3). With finding 7's sequential flow the unit usually
	# arrives coherent, so this rarely fires; when it does it is a nudge, not a retreat. Fall back to the
	# whole-unit shorten only if the minimal repair can't restore a legal config (guarantees coherency: t=0 is
	# the coherent start).
	_pull_stragglers_coherent_world(models, cfg, obstacles, max_chain, planned_world if not caps.is_empty() else [], caps, gate_walls)
	if _config_coherent_world(models, cfg, max_chain) and _config_overlap_free(models, cfg, obstacles) \
			and _config_terrain_clear(models, cfg, gate_walls):
		return _clamp_gate_walls_keep_coherent(planned_world, cfg, models, gate_flying, gate_traversal, obstacles, start_world, max_chain)
	return _clamp_gate_walls_keep_coherent(planned_world, _shorten_world_to_legal(start_world, cfg, models, obstacles, max_chain, gate_walls),
		models, gate_flying, gate_traversal, obstacles, start_world, max_chain)


## The wall clamp for a REPAIRED gate result, with a coherency guard (Stalkers coherency hold, playtest 1116). The
## strict clamp reverts every model whose planned -> repaired chord crosses a wall to its FULL-plan endpoint; mixed
## with repaired peers that can tear the chain again, and the collapse ladder then holds the unit. When the strict
## result is torn, retry as a PARTIAL revert (a model keeps its repaired endpoint when its straight start -> endpoint
## chord keeps clear of every wall, so it is no tunnel) and take that only if it is coherent. Never worse: a
## coherent strict result is returned untouched, and a still-torn partial falls back to the strict one.
func _clamp_gate_walls_keep_coherent(planned_world: Array, cfg: Array, models: Array, flying: bool,
		traversal: bool, obstacles: Array, start_world: Array, max_chain: float) -> Array:
	var strict := _clamp_gate_walls(planned_world, cfg.duplicate(), models, flying, traversal, obstacles)
	if _config_coherent_world(models, strict, max_chain):
		return strict
	var partial := _clamp_gate_walls(planned_world, cfg.duplicate(), models, flying, traversal, obstacles, start_world)
	return partial if _config_coherent_world(models, partial, max_chain) else strict


## GATE CLAMP on the placement gate (watch-loop bug 12a; bases: NML-009): the gate's own displacements —
## overlap pushes, straggler pulls and especially the whole-unit shorten, which blends along straight
## CHORDS rather than the planned route — could drag a model THROUGH a ruin/container wall (the wall
## audit's 0.0cm trail crossings) or THROUGH another unit's base (ladder g51003: a Gene-Warriors charger
## kissed its neighbour at the planner endpoint, then the gate chord cut across a Storm Troopers base to
## its rest spot — the one passthrough in 83 movers). No gate step may tunnel: a model whose gate
## displacement (planned → final) crosses a wall segment or cuts through an external base is reverted to
## its planned (route-true, legal) endpoint. The residual overlap/coherency debt is the caller ladder's
## to settle at a shorter reach — route truth wins.
## With `start_world` (PARTIAL REVERT, see _clamp_gate_walls_keep_coherent) a model whose straight start -> endpoint
## chord keeps clear of every wall keeps its endpoint instead of snapping back to the full plan; without it the revert is strict.
func _clamp_gate_walls(planned_world: Array, cfg: Array, models: Array = [], flying: bool = false,
		traversal: bool = false, obstacles: Array = [], start_world: Array = []) -> Array:
	if flying:
		return cfg   # Flying crosses walls legally (GF v3.5.1) — a wall-crossing gate push is no tunnel
	var walls := _rest_walls()
	if walls.is_empty() and obstacles.is_empty():
		return cfg
	for i in range(mini(planned_world.size(), cfg.size())):
		var a: Vector3 = planned_world[i]
		var b: Vector3 = cfg[i]
		if ((b - a) as Vector3).length() <= 0.0005:
			continue
		# EDGE-AWARE (five-game study E1): crossing alone missed the last leg SLIDING ALONG a wall inside
		# the base radius (grazes of 0-2.4cm on 1.6-3cm bases). The displacement segment must keep the
		# base radius clear of every wall, not merely not cross one.
		var r_m: float = model_base_radius_m(models[i] as ModelInstance) if i < models.size() else 0.0
		var a2 := Vector2(a.x, a.z)
		var b2 := Vector2(b.x, b.z)
		var clamped := not _chord_clear_of_walls(a2, b2, r_m, walls)
		if clamped and i < start_world.size():
			var s0: Vector3 = start_world[i]
			clamped = not _chord_clear_of_walls(Vector2(s0.x, s0.z), b2, r_m, walls)   # partial revert: keep `b`
		if clamped:
			cfg[i] = a
		elif not traversal and gate_chord_crosses_base(a2, b2, r_m, obstacles):
			cfg[i] = a   # Traversal: a base-crossing chord is legal (walls above still clamped it)
	return cfg


## True when the chord a -> b keeps `r_m` (+1 mm) clear of every wall segment — neither crossing nor sliding along one.
static func _chord_clear_of_walls(a: Vector2, b: Vector2, r_m: float, walls: Array) -> bool:
	for wseg in walls:
		if MovementPlanner.seg_seg_distance(a, b, wseg[0] as Vector2, wseg[1] as Vector2) < r_m + 0.001:
			return false
	return true


## NML-009 — does the straight gate chord a→b (a base of radius r_m, metres) cut THROUGH one of the
## external bases? "Through" means the chord dips deeper into a base than legal contact ever reaches:
## a chord that merely ENDS in base contact touches at edge ≈ -epsilon and stays outside the slackened
## limit; a passthrough crosses near the centre. A chord STARTING inside a base is the overlap push
## escaping — outward motion is exactly the gate's job, so it never counts. Pure + unit-tested with
## the real g51003 geometry.
static func gate_chord_crosses_base(a: Vector2, b: Vector2, r_m: float, obstacles: Array) -> bool:
	var slack_m: float = SeparationChecker.BASE_CONTACT_EPSILON_INCHES * INCHES_TO_METERS * 4.0
	for o in obstacles:
		var sh := o as SeparationChecker.BaseShape
		if sh == null:
			continue
		var lim: float = r_m + sh.bounding_radius() - slack_m
		if lim <= 0.0:
			continue
		if a.distance_to(sh.center) < lim:
			continue   # started overlapping this base — the gate push is ESCAPING it
		if MovementPlanner.point_seg_distance(sh.center, a, b) < lim:
			return true
	return false


## The indices of the LARGEST 1"-edge-link component among `shapes` (CoherencyChecker's link graph, BFS).
func _largest_link_component_world(shapes: Array) -> Array:
	var n := shapes.size()
	var best: Array = []
	var seen: Array[bool] = []
	seen.resize(n)
	seen.fill(false)
	for start in range(n):
		if seen[start]:
			continue
		var comp: Array = [start]
		var queue: Array = [start]
		seen[start] = true
		while not queue.is_empty():
			var cur: int = queue.pop_back()
			for other in range(n):
				if seen[other]:
					continue
				if SeparationChecker.edge_distance(shapes[cur], shapes[other]) <= CoherencyChecker.COHERENCY_DISTANCE_INCHES:
					seen[other] = true
					queue.append(other)
					comp.append(other)
		if comp.size() > best.size():
			best = comp
	return best


const COH_REPAIR_PASSES := 12   # bounded per-model coherency-repair sweeps (finding 2 minimal-shorten)

## Pull only the STRAGGLERS into coherency (field-test round 6 findings 2/3): each model outside the unit's
## largest 1"-link component is stepped toward its nearest in-component neighbour (stopping at a 1" edge link
## so no overlap is created), and the single model furthest from the centroid is pulled in when the unit
## over-spreads. Every nudge is table-clamped and projected out of forbidden terrain; a final overlap pass
## clears any residual stack. A MINIMAL correction — the models that advanced correctly keep their full move
## (unlike the whole-unit shorten). Mutates `cfg`; returns true when it ends coherent.
func _pull_stragglers_coherent_world(models: Array, cfg: Array, obstacles: Array, max_chain: float,
		planned_world: Array = [], disp_caps_m: Array = [], walls: Array = []) -> bool:
	var n := models.size()
	if n <= 1:
		return true
	# NML-230 Breach A: a pull is a gate correction too — it may not displace a model past its band
	# slack (up to 12 × 1" cumulative in pathological configs; the retrace appends the displacement).
	# A true straggler lags its route and so carries LARGE slack — the cap rarely bites here.
	var capped: bool = planned_world.size() == n and disp_caps_m.size() == n
	var link_step: float = CoherencyChecker.COHERENCY_DISTANCE_INCHES * INCHES_TO_METERS
	for _pass in range(COH_REPAIR_PASSES):
		if _config_coherent_world(models, cfg, max_chain):
			return true
		var shapes := _moving_shapes_at(models, cfg)
		var main := _largest_link_component_world(shapes)
		var in_main := {}
		for k in main:
			in_main[k] = true
		var moved := false
		# (a) Reconnect: each out-of-component model steps toward its nearest in-component neighbour, capped so
		# it stops at ~a 1" edge link (never overshoots into an overlap).
		for i in range(n):
			if in_main.has(i):
				continue
			var nearest := -1
			var nd := INF
			for m in main:
				var d: float = SeparationChecker.edge_distance(shapes[i], shapes[m])
				if d < nd:
					nd = d
					nearest = m
			if nearest < 0:
				continue
			var pi := Vector2((cfg[i] as Vector3).x, (cfg[i] as Vector3).z)
			var pn := Vector2((cfg[nearest] as Vector3).x, (cfg[nearest] as Vector3).z)
			var to_n := pn - pi
			var dist := to_n.length()
			if dist < OVERLAP_EPS_M:
				continue
			# Close the edge gap to the 1" link, capped at one link_step per pass (bounded, monotonic-inward).
			var close: float = minf(minf(nd - CoherencyChecker.COHERENCY_DISTANCE_INCHES * INCHES_TO_METERS, dist), link_step)
			if close <= OVERLAP_EPS_M:
				continue
			var cand := _clamp_to_bounds(Vector3((cfg[i] as Vector3).x + to_n.x / dist * close,
				(cfg[i] as Vector3).y, (cfg[i] as Vector3).z + to_n.y / dist * close))
			cand = _project_out_forbidden_world(cand, model_base_radius_m(models[i] as ModelInstance), walls)
			if capped:
				cand = _cap_gate_disp(cand, planned_world[i] as Vector3, float(disp_caps_m[i]), i)
				if _xz_dist_m(cand, cfg[i] as Vector3) <= OVERLAP_EPS_M:
					continue   # the band leaves no room to pull this model — the shorten/ladder settles it
			cfg[i] = cand
			moved = true
		# (b) Over-spread: pull the model furthest from the centroid inward.
		if _config_overspread_world(shapes, max_chain):
			var c := _config_centroid_world(cfg)
			var far := _furthest_from_world(cfg, c)
			if far >= 0:
				var pf := Vector2((cfg[far] as Vector3).x, (cfg[far] as Vector3).z)
				var to_c := Vector2(c.x, c.z) - pf
				var dc := to_c.length()
				if dc > OVERLAP_EPS_M:
					var stepc: float = minf(link_step, dc)
					var cand := _clamp_to_bounds(Vector3((cfg[far] as Vector3).x + to_c.x / dc * stepc,
						(cfg[far] as Vector3).y, (cfg[far] as Vector3).z + to_c.y / dc * stepc))
					cand = _project_out_forbidden_world(cand, model_base_radius_m(models[far] as ModelInstance), walls)
					if capped:
						cand = _cap_gate_disp(cand, planned_world[far] as Vector3, float(disp_caps_m[far]), far)
					if not capped or _xz_dist_m(cand, cfg[far] as Vector3) > OVERLAP_EPS_M:
						cfg[far] = cand
						moved = true
		if not moved:
			break
	# Clear any residual overlap the inward pulls introduced, then report the final coherency.
	_resolve_overlaps_world(models, cfg, obstacles, planned_world if capped else [], disp_caps_m if capped else [])
	return _config_coherent_world(models, cfg, max_chain)


## True when the widest edge-to-edge spread of `shapes` exceeds `max_chain` (the unit over-spreads, p.7).
func _config_overspread_world(shapes: Array, max_chain: float) -> bool:
	for i in range(shapes.size()):
		for j in range(i + 1, shapes.size()):
			if SeparationChecker.edge_distance(shapes[i], shapes[j]) > max_chain:
				return true
	return false


## Centroid (world) of a config's XZ positions (Y from the first entry).
func _config_centroid_world(cfg: Array) -> Vector3:
	if cfg.is_empty():
		return Vector3.ZERO
	var s := Vector2.ZERO
	for p in cfg:
		s += Vector2((p as Vector3).x, (p as Vector3).z)
	s /= float(cfg.size())
	return Vector3(s.x, (cfg[0] as Vector3).y, s.y)


## Index of the config model furthest (centre distance) from `c`.
func _furthest_from_world(cfg: Array, c: Vector3) -> int:
	var far := -1
	var fd := -1.0
	for i in range(cfg.size()):
		var d: float = Vector2((cfg[i] as Vector3).x, (cfg[i] as Vector3).z).distance_to(Vector2(c.x, c.z))
		if d > fd:
			fd = d
			far = i
	return far


## Every OTHER on-table unit's alive-model BaseShapes (at their live positions) — the obstacle set the
## moving unit's bases may never overlap. Excludes the moving unit + its attached heroes (coherency owns
## their internal spacing) and any Ambush-reserve unit (off-table — GF/AoF v3.5.1 p.13). Enemies AND
## friendlies both count: the no-through rule binds against any base (p.7).
func _external_obstacle_shapes(unit: GameUnit) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	var own := {unit: true}
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h != null:
				own[h] = true
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or own.has(gu) or unit_in_reserve(gu):
			continue
		if is_aircraft(gu):
			continue   # an Aircraft's base blocks nothing on the ground (GF v3.5.1 — only the model counts)
		for m in gu.get_alive_models():
			var sh := SeparationChecker.shape_for_model(m as ModelInstance)
			if sh != null:
				out.append(sh)
	return out


## BaseShapes for the moving models re-centred at the config positions `cfg` (world). The shape kind /
## extents / yaw come from each live model (round exact, oval/rect circumscribed); only the centre is
## overridden to the planned XZ, so the overlap + coherency math runs on the REAL base footprints.
func _moving_shapes_at(models: Array, cfg: Array) -> Array:
	var out: Array = []
	for i in range(models.size()):
		var sh := SeparationChecker.shape_for_model(models[i] as ModelInstance)
		if sh == null:
			sh = SeparationChecker.BaseShape.make_round(Vector2.ZERO, SeparationChecker.DEFAULT_BASE_RADIUS_M)
		sh.center = Vector2((cfg[i] as Vector3).x, (cfg[i] as Vector3).z)
		out.append(sh)
	return out


## Push every moving model out until NO base overlaps another (own unit, other units, enemies) — the
## ported SeparationResolver.resolve_overlaps applied per model (Gauss-Seidel: each model treated as the
## item, all OTHER bases as obstacles), a few passes so mutual pushes converge. Writes the cleared centres
## back into `cfg`. resolve_overlaps' escape-scan guarantees a finite obstacle set is always cleared.
func _resolve_overlaps_world(models: Array, cfg: Array, external_obstacles: Array,
		planned_world: Array = [], disp_caps_m: Array = []) -> void:
	var n := models.size()
	if n == 0:
		return
	var shapes := _moving_shapes_at(models, cfg)
	# NML-230 Breach A: with band budgets the push is SLACK-AWARE — models with remaining slack resolve
	# first (the un-stack lands on a party that can still legally move), a model at its cap is frozen
	# (it stays in every neighbour's obstacle set, so the crowd walks around it), and each push is
	# truncated to the cap circle around the planned endpoint so the retraced trail stays within the
	# band (p.7 distance truth). Residual overlap between two capped models is deliberately LEFT: the
	# gate predicates fail and the shorten/ladder settles it at a shorter reach (the wall clamp's
	# residual-debt discipline) — the physical nudge is never a free distance bonus.
	var capped: bool = planned_world.size() == n and disp_caps_m.size() == n
	for _pass in range(OVERLAP_GATE_PASSES):
		var moved := false
		var order: Array = range(n)
		if capped:
			var rem: Array = []
			for i in range(n):
				rem.append(float(disp_caps_m[i]) - (shapes[i] as SeparationChecker.BaseShape).center.distance_to(
					Vector2((planned_world[i] as Vector3).x, (planned_world[i] as Vector3).z)))
			order.sort_custom(func(a: int, b: int) -> bool:
				if absf(float(rem[a]) - float(rem[b])) > OVERLAP_EPS_M:
					return float(rem[a]) > float(rem[b])
				return a < b)
		for i in order:
			var sh := shapes[i] as SeparationChecker.BaseShape
			if capped:
				var pl := Vector2((planned_world[i] as Vector3).x, (planned_world[i] as Vector3).z)
				if float(disp_caps_m[i]) - sh.center.distance_to(pl) <= OVERLAP_EPS_M:
					continue   # band-frozen: stays put; the pass resolves its neighbours around it
			var obstacles: Array = external_obstacles.duplicate()
			for j in range(n):
				if j != i:
					obstacles.append(shapes[j])
			var delta := SeparationResolver.resolve_overlaps([sh], obstacles)
			if delta.length_squared() > 0.0:
				moved = true
				if capped:
					var pl2 := Vector2((planned_world[i] as Vector3).x, (planned_world[i] as Vector3).z)
					var off: Vector2 = sh.center - pl2
					if off.length() > float(disp_caps_m[i]):
						sh.center = pl2 + off.normalized() * float(disp_caps_m[i])
						_gate_clamped_models[i] = true
		if not moved:
			break
	for i in range(n):
		cfg[i] = Vector3((shapes[i] as SeparationChecker.BaseShape).center.x, (cfg[i] as Vector3).y,
			(shapes[i] as SeparationChecker.BaseShape).center.y)


## True when a model's BASE (radius `radius_m`) OVERLAPS forbidden-to-rest terrain it must not END on:
## impassable CONTAINER, RUINS (impassable internal walls) or DANGEROUS (the route planner routes around it; a
## model should not stand in it). Edge-aware via the SINGLE containment predicate (field-test round 6, finding
## 6; GF/AoF Advanced Rules v3.5.1 terrain guidelines — any part of the base in the terrain counts as in it):
## a base whose outer edge dips into the terrain by any amount is forbidden even when its centre sits outside.
## The move-through of Dangerous mid-route still triggers its test (counted from the route), independently of
## where the model finally rests.
const WALL_REST_CLEARANCE_M := 0.002   # slack beyond the base radius for the wall-rest test (2 mm)
var _rest_walls_cache: Array = []
var _rest_walls_frame: int = -1


## Wall segments for the rest/projection tests, cached per frame — get_wall_segments_world() rebuilds its
## array on every call, and _world_forbidden runs inside 16-direction × ring projection loops.
func _rest_walls() -> Array:
	var f := Engine.get_process_frames()
	if f != _rest_walls_frame:
		_rest_walls_frame = f
		_rest_walls_cache = walls_provider.call() if walls_provider.is_valid() else []
	return _rest_walls_cache


## `walls` = the caller's captured wall board; empty means "read the live board" (the per-frame cache).
func _world_forbidden(pos: Vector3, radius_m: float = 0.0, walls: Array = []) -> bool:
	if TerrainRules.base_in_terrain(pos, radius_m, terrain_type_at, TerrainRules.is_forbidden_rest):
		return true
	# A base overlapping a ruin/container WALL SEGMENT is forbidden rest too. The ruin FLOOR became legal
	# rest (2026-07-16), which exposed that nothing pushed a shifted unit off the WALLS — the deploy
	# overlap cleanup translated a whole unit into a ruin and parked models on the wall line (Windows
	# playtest bug 1). A model may stand IN a ruin, never ON its wall.
	for wseg in (walls if not walls.is_empty() else _rest_walls()):
		if MovementPlanner.point_seg_distance(Vector2(pos.x, pos.z), wseg[0], wseg[1]) <= radius_m + WALL_REST_CLEARANCE_M:
			return true
	return false


## Project a model (base radius `radius_m`) resting in / OVERLAPPING forbidden terrain out to the nearest spot
## whose whole BASE is clear (16 compass directions × expanding 1 cm rings; edge-aware — finding 6), world-frame
## tie-break within a ring for determinism. A model with no clear point in range is left where it is (the
## overlap pass + coherency-shorten still act on it). No-op when the base is already clear.
func _project_out_forbidden_world(pos: Vector3, radius_m: float = 0.0, walls: Array = []) -> Vector3:
	if not _world_forbidden(pos, radius_m, walls):
		return pos
	var dist := TERRAIN_OUT_STEP_M
	while dist <= TERRAIN_OUT_MAX_M + OVERLAP_EPS_M:
		var best := pos
		var found := false
		for k in range(TERRAIN_OUT_DIRS):
			var ang := TAU * float(k) / float(TERRAIN_OUT_DIRS)
			var c := _clamp_to_bounds(pos + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist))
			if _world_forbidden(c, radius_m, walls):
				continue
			if not found or (c.x < best.x - OVERLAP_EPS_M or (absf(c.x - best.x) <= OVERLAP_EPS_M and c.z < best.z - OVERLAP_EPS_M)):
				best = c
				found = true
		if found:
			return best
		dist += TERRAIN_OUT_STEP_M
	return pos


## OPR coherency of a config (GF/AoF v3.5.1 p.7), measured on REAL base geometry exactly as the audit's
## CoherencyChecker does: models LINK when their bases are within COHERENCY_DISTANCE (1") edge-to-edge, the
## link graph must be a SINGLE connected chain, and the widest edge-to-edge spread must be ≤ `max_chain`
## (9", or 6" Skirmish). A unit of ≤1 model is trivially coherent.
func _config_coherent_world(models: Array, cfg: Array, max_chain: float) -> bool:
	var n := models.size()
	if n <= 1:
		return true
	var shapes := _moving_shapes_at(models, cfg)
	# Single connected 1"-link component (BFS).
	var visited: Array[bool] = []
	visited.resize(n)
	visited.fill(false)
	var queue: Array = [0]
	visited[0] = true
	var seen := 1
	while not queue.is_empty():
		var cur: int = queue.pop_back()
		for other in range(n):
			if visited[other]:
				continue
			if SeparationChecker.edge_distance(shapes[cur], shapes[other]) <= CoherencyChecker.COHERENCY_DISTANCE_INCHES:
				visited[other] = true
				seen += 1
				queue.append(other)
	if seen < n:
		return false
	# Widest edge-to-edge spread within max_chain.
	for i in range(n):
		for j in range(i + 1, n):
			if SeparationChecker.edge_distance(shapes[i], shapes[j]) > max_chain:
				return false
	return true


## True when NO model in the config has its BASE in forbidden terrain (impassable + dangerous), edge-aware:
## each model is tested at its real base radius (finding 6), so a base whose edge overlaps a container counts.
func _config_terrain_clear(models: Array, cfg: Array, walls: Array = []) -> bool:
	for i in range(cfg.size()):
		var r: float = model_base_radius_m(models[i] as ModelInstance) if i < models.size() else 0.0
		if _world_forbidden(cfg[i] as Vector3, r, walls):
			return false
	return true


## True when NO moving base overlaps another moving base or any external obstacle base (edge ≥ 0, within a
## tiny epsilon so base CONTACT is allowed). The audit's no-stack invariant (GF/AoF v3.5.1 p.7), shape-exact.
func _config_overlap_free(models: Array, cfg: Array, obstacles: Array) -> bool:
	var n := models.size()
	var shapes := _moving_shapes_at(models, cfg)
	var tol := -SeparationResolver.RESOLVE_EPSILON_INCHES
	for i in range(n):
		for j in range(i + 1, n):
			if SeparationChecker.edge_distance(shapes[i], shapes[j]) < tol:
				return false
		for o in obstacles:
			if SeparationChecker.edge_distance(shapes[i], o as SeparationChecker.BaseShape) < tol:
				return false
	return true


## Shorten a move back along its taut line toward the legal START until the unit is BOTH coherent AND
## overlap-free (findings 3 + 6). Bisects the whole-unit blend factor: t = 0 is the start (coherent and
## overlap-free by the move invariant), t = 1 the planned config (illegal here), so the search always returns
## a legal placement, as far forward as the rules allow and no further ("or as close as possible" — GF/AoF
## v3.5.1 p.7). Retreating toward the start also moves the unit AWAY from whatever it overlapped, so making
## the predicate overlap-aware stops the pull-back from dragging a model back into a friendly unit.
func _shorten_world_to_legal(start_world: Array, cfg: Array, models: Array, obstacles: Array, max_chain: float,
		walls: Array = []) -> Array:
	if _config_coherent_world(models, cfg, max_chain) and _config_overlap_free(models, cfg, obstacles) \
			and _config_terrain_clear(models, cfg, walls):
		return cfg.duplicate()
	var lo := 0.0
	var hi := 1.0
	for _b in range(COH_SHORTEN_BISECT):
		var mid := (lo + hi) * 0.5
		var blended := _blend_world(start_world, cfg, mid)
		if _config_coherent_world(models, blended, max_chain) and _config_overlap_free(models, blended, obstacles) \
				and _config_terrain_clear(models, blended, walls):
			lo = mid
		else:
			hi = mid
	return _blend_world(start_world, cfg, lo)


## Per-model linear blend of two same-length world-position arrays at t (0 = a, 1 = b); Y from `a`.
func _blend_world(a: Array, b: Array, t: float) -> Array:
	var out: Array = []
	for i in range(a.size()):
		var pa: Vector3 = a[i]
		var pb: Vector3 = b[i]
		out.append(Vector3(lerpf(pa.x, pb.x, t), pa.y, lerpf(pa.z, pb.z, t)))
	return out


## Retrace a model's route trail so it ENDS at the gate-corrected endpoint (findings 3/6). The route is the
## taut path the model walked; the gate then adjusted its rest position (coherency pull-back / overlap push /
## terrain-out). Trimming the route to the straight start→gated distance keeps the path monotonic and within
## the arc it actually needs (a pull-back is shorter than the route arc), then the exact gated point is
## snapped on — so the glide follows the route's shape and lands precisely on the applied state. Pure.
func _retrace_to(route: Array, start: Vector3, gated: Vector3) -> Array:
	var straight := Vector2(gated.x - start.x, gated.z - start.z).length()
	if straight < OVERLAP_EPS_M:
		return [start]   # ended at (or pulled fully back to) the start — no visible glide
	if route.size() < 2:
		return [start, gated]
	var trimmed := MovementPlanner.trim_polyline(route, straight)
	if trimmed.is_empty():
		trimmed = [start]
	if (trimmed.back() as Vector3).distance_to(gated) > OVERLAP_EPS_M:
		trimmed.append(gated)
	return trimmed


## #183 EPOCH_77_CHARGE_CAP: the model's band — the granted reach, 6" when its own route entered difficult (p.11).
func _charge_band_in(route: Array, radius_m: float, reach_in: float, ignores_difficult: bool) -> float:
	if not ignores_difficult and _trails_cross_difficult([route], [radius_m]):
		return minf(reach_in, DIFFICULT_MOVE_CAP_IN)
	return reach_in


## #183 EPOCH_77_CHARGE_CAP (GF p.9 "up to 12\""): when the gate's correction stretched a charging model's retraced
## trail past band + contact epsilon, its end slides back along planned -> gated to the farthest point whose
## retraced trail still fits (t = 0 is the trimmed route end). Backward pulls never lengthen the trail and stay.
## Returns `kept` ([trail, end, container_cut]) plus a 4th entry: true when the cap cut.
func _charge_arc_cap(unit: GameUnit, route: Array, start: Vector3, planned: Vector3, gated: Vector3, kept: Array,
		radius_m: float, band_in: float, ledges: Array) -> Array:
	var limit_m := (band_in + SeparationChecker.BASE_CONTACT_EPSILON_INCHES - CHARGE_CAP_MARGIN_IN) * INCHES_TO_METERS
	if _priced_len_m(kept[0], ledges) <= limit_m:
		return kept + [false]
	var best := _retrace_wall_true(unit, route, start, planned, radius_m)
	var lo := 0.0
	var hi := 1.0
	for _b in range(CHARGE_CAP_BISECT):
		var mid := (lo + hi) * 0.5
		var cand := _retrace_wall_true(unit, route, start, planned.lerp(gated, mid), radius_m)
		if _priced_len_m(cand[0], ledges) <= limit_m:
			lo = mid
			best = cand
		else:
			hi = mid
	return best + [true]


## AIG-L6 (EPOCH_73_V36): `_retrace_to` closes the trimmed route with ONE straight leg to the gate-corrected end,
## and when the gate moved that end off the route (a charge's coherency pull) the leg can run through a wall the
## route had bent around. The model then keeps its route-true endpoint, the wall clamp's own discipline ("route
## truth wins"); a ledge the unit may climb (<= 3") is no wall.
## AIG-L6b (EPOCH_73_V36): a model never ends with its base where it may not rest (a container, its wall). The gate's
## push-out is reverted by `_clamp_gate_walls` when it starts inside the wall clearance, so a climber that came down a
## container edge stayed ON it; it now stops at the first rest-legal point of its own route instead.
## Returns [trail, end, pulled_back_from_a_container].
func _retrace_wall_true(unit: GameUnit, route: Array, start: Vector3, gated: Vector3, radius_m: float) -> Array:
	var trail := _retrace_to(route, start, gated)
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 or route.is_empty() or trail.size() < 2 \
			or unit.has_special_rule("Flying"):
		return [trail, gated, false]
	var ledges := _ledges_world(unit).filter(func(l): return float(l["dy_in"]) <= MovementPlanner.LEDGE_CLIMB_MAX_IN)
	var a := Vector2((trail[trail.size() - 2] as Vector3).x, (trail[trail.size() - 2] as Vector3).z)
	var b := Vector2((trail[trail.size() - 1] as Vector3).x, (trail[trail.size() - 1] as Vector3).z)
	for w in _rest_walls():
		if not _is_ledge_edge(w, ledges) and MovementPlanner.segments_cross(a, b, w[0], w[1]):
			var back := route.back() as Vector3
			return [route, Vector3(back.x, gated.y, back.z), false]
	# Only an OVERLAP on the GROUND is pulled back: a base that merely touches the block (inside the 2 mm rest clearance,
	# as a model landing a base-radius beyond a container does) stays - the base is shrunk by the clearance + the
	# overlap epsilon - and so does a model standing on the roof it climbed (Heights B2: the AI settles on the roof).
	var on_roof: bool = terrain_type_at.is_valid() and int(terrain_type_at.call(gated)) == int(TerrainRules.TerrainType.CONTAINER)
	if route.size() >= 2 and not on_roof and _world_forbidden(gated, radius_m - WALL_REST_CLEARANCE_M - OVERLAP_EPS_M):
		var cut := _rest_legal_cut(route, radius_m)
		if not cut.is_empty():
			var end := cut.back() as Vector3
			return [cut, Vector3(end.x, gated.y, end.z), true]
	return [trail, gated, false]


## Flying: cut every model whose end rests on forbidden ground back along its OWN route to the first
## rest-legal spot (`_rest_legal_cut`, the gate's own predicate). Mutates both arrays; returns the models cut.
func _cut_fliers_to_rest_legal(models: Array, new_positions: Array, trails: Array) -> int:
	var cut_n := 0
	for i in range(mini(trails.size(), new_positions.size())):
		var r := model_base_radius_m(models[i] as ModelInstance)
		if not _world_forbidden(new_positions[i] as Vector3, r):
			continue
		var cut := _rest_legal_cut(trails[i] as Array, r)
		if cut.is_empty():
			continue
		trails[i] = cut
		var end := cut.back() as Vector3
		new_positions[i] = Vector3(end.x, (new_positions[i] as Vector3).y, end.z)
		cut_n += 1
	return cut_n


## AIG-L6b (EPOCH_73_V36): walk a route back from its end to the first point a base of `radius_m` may rest on - 1 cm
## steps (the projection's own ring), then four bisections that keep the legal side (~0.6 mm). The route cut there, or
## [] when no point of it is rest-legal. Core twin: `gate::rest_legal_cut`.
func _rest_legal_cut(route: Array, radius_m: float) -> Array:
	var hi := MovementPlanner.polyline_length(route)   # arc length of a spot known to be forbidden
	while hi > 0.0:
		var lo := maxf(0.0, hi - TERRAIN_OUT_STEP_M)
		if not _world_forbidden(MovementPlanner.trim_polyline(route, lo).back() as Vector3, radius_m):
			for _k in range(4):
				var mid := (lo + hi) * 0.5
				if _world_forbidden(MovementPlanner.trim_polyline(route, mid).back() as Vector3, radius_m):
					hi = mid
				else:
					lo = mid
			return MovementPlanner.trim_polyline(route, lo)
		hi = lo
	return []


## Straight one-leg trails for a rigid slide (start → end per model).
static func _fill_straight_trails(world_trails: Array, from_pos: Array, to_pos: Array) -> void:
	if world_trails == null:
		return
	world_trails.clear()
	for i in range(from_pos.size()):
		world_trails.append([from_pos[i], to_pos[i]])


## Count models whose ACTUAL planned route (polyline legs, not the straight line) crossed Dangerous
## terrain — one test per model (GF Advanced Rules v3.5.1 p.12); main rolls the real tray dice.
func _count_dangerous_trails(trails: Array) -> int:
	var n := 0
	for f in _dangerous_trail_flags(trails):
		if bool(f):
			n += 1
	return n


## Per-trail-index dangerous-crossing flags (Bug 23: the union with the activated-in-it trigger needs
## per-MODEL identity, not just a count — trail order matches the moving-models order).
## One move's Dangerous count (Bug 23, UX-20): per model its route flag (`flags`) OR standing in the field at activation start, one test per
## model; the dice are the Tough dice of the models counted, or the whole unit's from EPOCH_73_V36 (one test for the joined unit).
## Returns {models, dice, stood, unstable}: `stood` = models counted only because they stood in/at the field; `unstable` =
## every counted model was counted only for an Unstable ruin (`flags` from _dangerous_trail_kinds; plain bools never are).
func _dangerous_count(unit: GameUnit, models: Array, positions: Array, flags: Array, debuffed: bool) -> Dictionary:
	var dang := 0
	var dice := 0
	var stood_n := 0
	var other := debuffed   # a counted model with a cause other than an Unstable ruin
	for i in range(models.size()):
		# EPOCH_27_TERRAIN_DEBUFF: the carried rule is a hazard the cells never are —
		# the debuffed unit counts as being in Dangerous Terrain whatever it walks.
		var affected: bool = debuffed or (i < flags.size() and bool(flags[i]))
		if i < flags.size() and bool(flags[i]) and not (flags[i] is int and int(flags[i]) == TRAIL_UNSTABLE):
			other = true
		if terrain_type_at.is_valid():
			var p0: Vector3 = positions[i]
			# Edge-aware (2026-07-22): standing with the base EDGE in the minefield counts.
			var stood: bool = TerrainRules.base_in_terrain(p0, model_base_radius_m(models[i] as ModelInstance),
				terrain_type_at, TerrainRules.is_dangerous)
			if stood:
				stood_n += 1
				other = true
			affected = affected or stood
		if affected:
			dang += 1
			dice += maxi(1, int((models[i] as ModelInstance).wounds_max))
	# UX-20 (EPOCH_73_V36, rules 3.6): one affected model is enough - the whole joined unit takes ONE test.
	if dang > 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		dice = OPRArmyManager.dangerous_dice_for(unit)
	return {"models": dang, "dice": dice, "stood": stood_n, "unstable": dang > 0 and not other}


## The log line of a Dangerous test asks once whether `unit`'s last move took it only for Unstable ruins (and forgets it).
func take_unstable_cause(unit: GameUnit) -> bool:
	var hit := unit != null and last_dangerous_unstable_unit == unit
	last_dangerous_unstable_unit = null
	return hit


## Per-trail Dangerous flags: true when the route takes the test (p.12), for either cause.
func _dangerous_trail_flags(trails: Array, radii_m: Array = []) -> Array:
	return _dangerous_trail_kinds(trails, radii_m).map(func(k: int) -> bool: return k != TRAIL_CLEAR)


const TRAIL_CLEAR := 0       # the route takes no Dangerous test
const TRAIL_DANGEROUS := 1   # it crosses Dangerous terrain
const TRAIL_UNSTABLE := 2    # it takes the test only for an Unstable ruin (rules 3.6: over 6" into or through it)


## Per-trail cause of the Dangerous test (TRAIL_*), so the battle log can name it.
func _dangerous_trail_kinds(trails: Array, radii_m: Array = []) -> Array:
	var flags: Array = []
	var unstable_epoch: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36
	for ti in range(trails.size()):
		var leg := trails[ti] as Array
		var r: float = float(radii_m[ti]) if ti < radii_m.size() else 0.0
		var hit := TRAIL_CLEAR
		for i in range(1, leg.size()):
			if _path_crosses_terrain(leg[i - 1], leg[i], TerrainRules.PathCheck.DANGEROUS, r):
				hit = TRAIL_DANGEROUS
				break
		# Rules 3.6 (EPOCH_73_V36): Unstable ruins — a model whose OWN move is over 6 inches and whose
		# route goes into or through a ruin takes the same unit-level test. Flying is filtered upstream.
		# The slack keeps a 6" Advance (float32 Vector3 geometry, summed over a bent route) on the safe side; it is the
		# core's own (`mv::step` UNSTABLE_SLACK_IN). C-19 s3: 1e-6 m read a 6.00005" Advance as over 6".
		if hit == TRAIL_CLEAR and unstable_epoch and MovementPlanner.polyline_length(leg) \
				> (MovementPlanner.UNSTABLE_MOVE_IN + MovementPlanner.UNSTABLE_SLACK_IN) * INCHES_TO_METERS:
			for i in range(1, leg.size()):
				if _path_crosses_terrain(leg[i - 1], leg[i], TerrainRules.PathCheck.UNSTABLE, r):
					hit = TRAIL_UNSTABLE
					break
		flags.append(hit)
	return flags


## True when the straight world path a→b crosses a terrain cell matching `check` (TerrainRules.PathCheck),
## sampled against the REAL overlay via the injected terrain_type_at, with TerrainRules as the predicate.
func _path_crosses_terrain(a: Vector3, b: Vector3, check: int, radius_m: float = 0.0) -> bool:
	if not terrain_type_at.is_valid():
		return false
	var span := Vector2(b.x - a.x, b.z - a.z).length()
	var cell_m := TerrainRules.CELL_IN * INCHES_TO_METERS
	var steps := maxi(1, int(ceil(span / (cell_m * 0.5))))
	# Edge-aware (maintainer 2026-07-22): the trigger keys on the base EDGE, not the path centre —
	# a base grazing difficult/dangerous ground IS in it (same predicate as the rest/target checks).
	var pred := TerrainRules.is_difficult if check == TerrainRules.PathCheck.DIFFICULT \
		else (TerrainRules.is_unstable if check == TerrainRules.PathCheck.UNSTABLE else TerrainRules.is_dangerous)
	for i in range(steps + 1):
		var p := a.lerp(b, float(i) / float(steps))
		if radius_m > 0.0:
			if TerrainRules.base_in_terrain(p, radius_m, terrain_type_at, pred):
				return true
		elif _terrain_matches(int(terrain_type_at.call(p)), check):
			return true
	return false


static func _terrain_matches(t: int, check: int) -> bool:
	match check:
		TerrainRules.PathCheck.DIFFICULT:
			return TerrainRules.is_difficult(t)
		TerrainRules.PathCheck.DANGEROUS:
			return TerrainRules.is_dangerous(t)
		TerrainRules.PathCheck.IMPASSABLE:
			return TerrainRules.is_impassable(t)
		TerrainRules.PathCheck.UNSTABLE:
			return TerrainRules.is_unstable(t)
	return false


## Whether the unit is a regiment (rigid tray) — those keep the block slide, not individual steering.
func _is_regiment(unit: GameUnit) -> bool:
	return army_manager != null and army_manager.regiments is Dictionary and army_manager.regiments.has(unit.unit_id)


## World-space wall segments ([Vector2 a, Vector2 b], metres) from the injected provider, or empty.
func _walls_world() -> Array:
	if not walls_provider.is_valid():
		return []
	var w: Variant = walls_provider.call()
	if w is Array:
		var arr: Array = w
		return arr
	return []


## Climbable edges (world metres) from the provider; Flying ignores terrain while moving (GF p.13) → none.
## Below epoch 70 (`climb_on` false): the container edges stay walls and y stays preserved — byte-identical.
func _ledges_world(unit: GameUnit) -> Array:
	if not ledges_provider.is_valid() or unit.has_special_rule("Flying") \
			or not climb_on():
		return []
	var l: Variant = ledges_provider.call()
	return l if l is Array else []


## True if wall segment `w` is the same edge as one of the ledges (either direction).
static func _is_ledge_edge(w: Array, ledges: Array) -> bool:
	for l in ledges:
		var a: Vector2 = l["a"]
		var b: Vector2 = l["b"]
		if (a.is_equal_approx(w[0]) and b.is_equal_approx(w[1])) or (a.is_equal_approx(w[1]) and b.is_equal_approx(w[0])):
			return true
	return false


## Climb inches (GF p.11) a world-space trail pays over `ledges`.
static func _trail_climb_in(trail: Array, ledges: Array) -> float:
	var total := 0.0
	var opts := {"ledges": ledges}
	for i in range(1, trail.size()):
		var p: Vector3 = trail[i - 1]
		var q: Vector3 = trail[i]
		total += MovementPlanner.ledge_cost(Vector2(p.x, p.z), Vector2(q.x, q.z), opts)
	return total


## Movement a world-space trail spends (metres): its ground length plus the climb it pays over `ledges` (GF p.11).
static func _priced_len_m(trail: Array, ledges: Array) -> float:
	var flat := MovementPlanner.polyline_length(trail)
	return flat if ledges.is_empty() else flat + _trail_climb_in(trail, ledges) * INCHES_TO_METERS


## The objective the activating unit should head for — the nearest marker this AI side does NOT control,
## with a HOLDABLE marker (no enemy contesting it) preferred over a contested one. NO_OBJECTIVE when none.
##
## Control follows the official "Controlling Objectives" rule (Solo & Co-Op v3.5.0 p.2): an objective counts
## as under the AI's control if the AI already OWNS it (persistent round-end owner) OR more non-shaken AI
## units than enemy units are within 3" of it. Crucially we EXCLUDE the activating unit from that AI count,
## so a lone holder does not read itself as "controlling" and wander off — but the moment a SECOND AI unit
## is on the marker, a third treats it as held and peels off to an open one.
##
## Among the markers the AI does not control the tree prefers a HOLDABLE one — no enemy unit within 3", so a
## unit sent there can seize and keep it — over a contested one, then the nearest. This is the round-5 field
## finding: both armies piled onto the contested centre marker and no unit ever peeled off to hold an open
## flank, so every game stalled 0-0-3. Nearest-uncontrolled alone (the letter of the tree) never distributes;
## the holdable-first ordering is the documented refinement that makes the AI actually contest the mission.
func _nearest_uncontrolled_objective(from: Vector3, activating_unit: GameUnit = null) -> Vector3:
	if not objectives_provider.is_valid():
		return NO_OBJECTIVE
	var objs: Variant = objectives_provider.call()
	if not (objs is Array):
		return NO_OBJECTIVE
	var arr: Array = objs
	# NML-210 ROUND PLANNER (NACHTMAHR): the greedy per-unit pick below is replaced by the round's
	# GLOBAL assignment — the unit goes to ITS promised marker (lane-spread for pairs), a planned
	# fighter gets none. The null-difficulty path never enters and keeps
	# the official greedy byte-identically.
	if activating_unit != null and active_difficulty() != null:
		var tasks := _plan_for_round()
		if tasks.has(activating_unit.unit_id):
			var task: Dictionary = tasks[activating_unit.unit_id]
			if str(task.get("kind", "")) == "seize":
				var mi: int = int(task.get("marker", -1))
				if mi >= 0 and mi < arr.size():
					var mpos: Vector3 = arr[mi]
					# Promise done (a runner arrived earlier this round)? Re-purpose: fight on.
					if _units_controlling(mpos, ai_slot, activating_unit) > _units_controlling(mpos, human_slot, null):
						return NO_OBJECTIVE
					var lane: int = int(task.get("lane", 0))
					if lane > 0:
						# Lateral lane spread for the contested pair: stay inside the 3" seize ring.
						var dirv: Vector3 = mpos - from
						dirv.y = 0.0
						var perp := Vector3(-dirv.z, 0.0, dirv.x).normalized()
						return mpos + perp * (2.5 * 0.0254)
					return mpos
			elif str(task.get("kind", "")) == "fight":
				# GARRISON LOCK (maintainer: "wieder bleiben einheiten doof stehen oder ruckeln blöd
				# herum"; trace g61005: a unit stands ON its marker in R1 and walks away in R2, then
				# never returns — 22 such A-B-A swings across 8 games). A "fight" task used to drop
				# the objective entirely, so a unit already HOLDING a marker was sent hunting and gave
				# the marker up for free. If this unit is the only reason we hold a marker, that
				# marker stays its objective: obj_dist ≈ 0, _move_toward bails on is_zero_approx, and
				# the unit simply stands its ground and keeps shooting.
				var garrison := _garrisoned_marker(activating_unit, arr)
				if garrison != NO_OBJECTIVE:
					record_decision({"kind": "garrison", "unit": activating_unit.get_name(),
						"rule": "holds the objective it is standing on instead of leaving it uncontested",
						"candidates": [], "chosen": "stay", "why": "sole holder", "data": {}})
					return garrison
				return NO_OBJECTIVE
	# albtraum v2 (endgame_convergence): a marker that already has a runner this round ranks a tier
	# below an unclaimed one — simultaneous objective trips FAN OUT across different markers instead
	# of stacking on the shared nearest. Inactive (tier contribution 0) for every other grade/default,
	# so the official tree stays byte-identical there.
	var diff := active_difficulty()
	var spread: bool = diff != null and diff.converges_endgame()
	var best := NO_OBJECTIVE
	var best_tier := -1
	var best_d := INF
	for i in range(arr.size()):
		var o: Vector3 = arr[i]
		var owner: int = int(objective_owner_of.call(i)) if objective_owner_of.is_valid() else 0
		var enemy_near: int = _units_controlling(o, human_slot, null)
		# The AI controls it (skip) when it already owns it, or has a strict non-shaken majority within 3"
		# (excluding the unit deciding right now, so it never abandons a marker only it is holding).
		if owner == ai_slot or _units_controlling(o, ai_slot, activating_unit) > enemy_near:
			continue
		var holdable: bool = enemy_near == 0   # no enemy contesting → a unit here can seize and keep it
		var unclaimed: bool = not spread or runners_on(o) == 0
		# Tier order: holdable+unclaimed > holdable+claimed > contested+unclaimed > contested+claimed;
		# within a tier the nearer marker wins (spread=false collapses this to the original two tiers).
		var tier := (2 if holdable else 0) + (1 if unclaimed else 0)
		var d := MoveIntent.distance_inches(from, o)
		if best == NO_OBJECTIVE or tier > best_tier or (tier == best_tier and d < best_d):
			best = o
			best_tier = tier
			best_d = d
	return best


## NML-210 — per-(round, side) plan cache: the global assignment is built ONCE per round per acting
## side and re-read by every activation (the seize branch above re-validates arrivals live).
var _round_plans := {}

## Build (or fetch) the acting side's round plan. Explainable by construction: the plan line lands
## as an "AI [plan]" record → battle log (rules-must-log).
func _plan_for_round() -> Dictionary:
	var rnd := _current_round()
	var cached: Dictionary = _round_plans.get(ai_slot, {})
	if int(cached.get("round", -1)) == rnd:
		return cached.get("tasks", {})
	var markers_in: Array = []
	if objectives_provider.is_valid():
		var objs: Variant = objectives_provider.call()
		if objs is Array:
			for i in range((objs as Array).size()):
				var mpos: Vector3 = (objs as Array)[i]
				var owner: int = int(objective_owner_of.call(i)) if objective_owner_of.is_valid() else 0
				var ai_holds: bool = owner == ai_slot \
					or _units_controlling(mpos, ai_slot, null) > _units_controlling(mpos, human_slot, null)
				var enemy_holds: bool = not ai_holds and (owner == human_slot \
					or _units_controlling(mpos, human_slot, null) > _units_controlling(mpos, ai_slot, null))
				markers_in.append({"index": i, "pos": mpos, "ai_owned": ai_holds,
					"enemy_owned": enemy_holds,
					"enemy_near": _units_controlling(mpos, human_slot, null)})
	var units_in: Array = []
	for g in army_manager.get_game_units_for_player(ai_slot):
		var gu := g as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		# NML-1038: markers whose corridor is forced through difficult ground get a
		# capped FIRST leg in the planner's arrival math (p.11) — data, not a callable,
		# so the pure core stays pure.
		var capped: Array = []
		for m in markers_in:
			var md: Dictionary = m
			var d_in := MoveIntent.distance_inches(unit_centre(gu), md["pos"] as Vector3)
			if reach_capped_by_difficult(gu, md["pos"] as Vector3, d_in):
				capped.append(int(md["index"]))
		units_in.append({"key": gu.unit_id, "name": gu.get_name(), "centre": unit_centre(gu),
			"band_in": float(move_bands_for_unit(gu, movement_range).get("rush", 12.0)),
			"ev_best": _plan_ev_of(gu), "capped_markers": capped})
	# game_rounds is 0 until a game configures it (fixtures, casual flows) — the OPR standard is
	# 4 rounds; without the default every arrival reads infeasible and the whole army "fights".
	var total_rounds: int = game_rounds if game_rounds > 0 else 4
	# Lone-runner guard input: the enemy's off-table reserves (on the tray for both players).
	var enemy_reserves := 0
	for r in ambush_reserve:
		var ru := r as GameUnit
		if ru != null and not ru.is_destroyed() and int(ru.unit_properties.get("player_id", 0)) == human_slot:
			enemy_reserves += 1
	var sol := AiRoundPlanner.solve({"units": units_in, "markers": markers_in,
		"rounds_left": maxi(total_rounds - rnd + 1, 1), "current_round": rnd,
		"enemy_reserves": enemy_reserves})
	_round_plans[ai_slot] = {"round": rnd, "tasks": sol.get("tasks", {})}
	# E2 (test game 1): the plan record fires EVERY round — an all-fight round logs its own line
	# ("everyone fights"), so a silent round never reads like a dead planner again.
	record_decision({"kind": "plan", "unit": "NACHTMAHR",
		"rule": "Round planner (NML-210): ONE global unit×marker assignment per round — feasible arrivals only, one runner per free marker, pairs+lanes on enemy-held markers, shooters pay their volley EV to walk",
		"candidates": [], "chosen": str(sol.get("log", "")), "why": "round plan",
		"data": {"round": rnd, "rounds_left": maxi(total_rounds - rnd + 1, 1)}})
	return sol.get("tasks", {})


## Cheap fight-opportunity proxy for the planner: the unit's volley EV against its nearest enemy.
func _plan_ev_of(gu: GameUnit) -> float:
	var tgt := nearest_human_unit(gu)
	if tgt == null:
		return 0.0
	return _shoot_ev_now(gu, tgt, MoveIntent.distance_inches(unit_centre(gu), unit_centre(tgt)))


## Count of a side's non-shaken, on-table units with at least one alive model within 3" of `obj` (the
## official "Controlling Objectives" presence, Solo & Co-Op v3.5.0 p.2 — counted per UNIT, not per model).
## `exclude` drops one unit from the tally (the unit currently deciding its own move). Reserve/attached
## units never count (they are not free-standing on the table).
## The marker this unit is currently the SOLE reason we hold — i.e. one of its live models sits
## inside the control ring and, without this unit, our side controls it with nobody. Returns
## NO_OBJECTIVE when the unit holds nothing, or when a friend would keep the marker anyway (then it
## is free to go fight). Ties are broken by the nearest model, so a unit straddling two rings keeps
## the one it is deepest in.
func _garrisoned_marker(unit: GameUnit, arr: Array) -> Vector3:
	if unit == null or unit.is_destroyed() or unit.is_shaken or is_aircraft(unit):
		return NO_OBJECTIVE
	var best := NO_OBJECTIVE
	var best_d := INF
	for o in arr:
		var marker: Vector3 = o
		var gap := INF
		for p in alive_positions(unit):
			gap = minf(gap, MoveIntent.distance_inches(p, marker))
		if gap > OBJECTIVE_CONTROL_IN + 0.001:
			continue
		if _units_controlling(marker, ai_slot, unit) > 0:
			continue   # a friend holds it too — this unit is not needed here
		if gap < best_d:
			best_d = gap
			best = marker
	return best


func _units_controlling(obj: Vector3, slot: int, exclude: GameUnit) -> int:
	if army_manager == null:
		return 0
	var n := 0
	for u in army_manager.get_game_units_for_player(slot):
		var gu := u as GameUnit
		if gu == null or gu == exclude or gu.is_destroyed() or gu.is_shaken or unit_in_reserve(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		if is_aircraft(gu):
			continue   # an Aircraft can neither seize nor contest objectives (GF v3.5.1)
		for p in alive_positions(gu):
			if MoveIntent.distance_inches(p, obj) <= OBJECTIVE_CONTROL_IN + 0.001:
				n += 1
				break
	return n


## Smallest distance (inches) from any alive model of `unit` to its nearest objective marker — the
## measurable "did the unit reach seize range?" number for the decision log (field-test finding 1). INF
## when there are no markers or no live models.
func _nearest_objective_model_gap_in(unit: GameUnit) -> float:
	if not objectives_provider.is_valid():
		return INF
	var objs: Variant = objectives_provider.call()
	if not (objs is Array):
		return INF
	var arr: Array = objs
	var best := INF
	for p in alive_positions(unit):
		for o in arr:
			best = minf(best, MoveIntent.distance_inches(p, o as Vector3))
	return best


## Kite guard (maintainer ruling): would the naive "step back to the range edge" kite vacate a marker this
## unit currently holds, and could an enemy then seize the emptied marker THIS round? True when the unit sits
## in an objective's 3" control radius AND an enemy either already contests that marker or — not yet activated
## and non-Shaken — can still move a model into 3" of it (its Rush band + control). Decisive in the final
## round. Only the naive kite branch consults this; the solver/objective/flank paths preserve markers already.
func _kite_would_abandon_objective(unit: GameUnit) -> bool:
	if not objectives_provider.is_valid() or army_manager == null or unit == null:
		return false
	var objs: Variant = objectives_provider.call()
	if not (objs is Array):
		return false
	var arr: Array = objs
	# The marker this unit currently holds (a live model within the 3" control radius).
	var held := NO_OBJECTIVE
	var held_gap := INF
	for p in alive_positions(unit):
		for o in arr:
			var d := MoveIntent.distance_inches(p, o as Vector3)
			if d <= OBJECTIVE_CONTROL_IN and d < held_gap:
				held_gap = d
				held = o as Vector3
	if held == NO_OBJECTIVE:
		return false   # holding nothing — kite freely
	# Would the emptied marker fall to the enemy this round?
	var own_pid: int = int(unit.unit_properties.get("player_id", 0))
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or gu == unit or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) == own_pid:
			continue   # friendly
		if gu.is_shaken:
			continue   # Shaken models cannot hold a marker (Solo & Co-Op v3.5.0 p.2)
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		# Already contesting it? Leaving hands the marker straight over.
		for p in alive_positions(gu):
			if MoveIntent.distance_inches(p, held) <= OBJECTIVE_CONTROL_IN:
				return true
		# Not yet activated → it can still move a model onto the emptied marker this round.
		if not gu.is_activated:
			var reach_in: float = float(move_bands_for_unit(gu, movement_range).get("rush", 12.0)) + OBJECTIVE_CONTROL_IN
			for p in alive_positions(gu):
				if MoveIntent.distance_inches(p, held) <= reach_in:
					return true
	return false


## Any living enemy within 6" of the straight unit→objective line ("in the way", p.58). Inch-space segment test.
func _enemy_in_way(from: Vector3, obj: Vector3) -> bool:
	if army_manager == null:
		return false
	var a := Vector2(from.x, from.z)
	var b := Vector2(obj.x, obj.z)
	var reach_m := IN_THE_WAY_IN * INCHES_TO_METERS
	for h in army_manager.get_game_units_for_player(human_slot):
		var hu := h as GameUnit
		if hu == null or hu.is_destroyed() or unit_in_reserve(hu):
			continue   # an Ambush-reserve unit is off-table — it blocks no path (findings 4/5)
		var c := unit_centre(hu)
		if _seg_dist(a, b, Vector2(c.x, c.z)) <= reach_m:
			return true
	return false


## Distance (metres) from point p to segment a→b in the table plane. Pure.
static func _seg_dist(a: Vector2, b: Vector2, p: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < 0.0000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Relentless / Indirect "Hold and shoot" overlay (Solo & Co-Op AI overlays: an AI unit whose Relentless —
## or, wave 5, Indirect — ranged weapon has an enemy in range always uses Hold and shoots instead of
## manoeuvring). Returns the triggering rule name ("" when none) so the decision record names WHICH rule
## overrode the tree.
static func hold_and_shoot_rule(weapons: Array, enemy_in_range: bool, unit: GameUnit = null) -> String:
	if not enemy_in_range:
		return ""
	for w in weapons:
		var rng_in: int = int((w as Object).range_value) if (w is Object and (w as Object).get("range_value") != null) else 0
		if rng_in <= 0:
			continue
		var rules: Array = (w as Object).special_rules if (w is Object and (w as Object).get("special_rules") != null) else []
		for r in rules:
			var s := str(r).strip_edges()
			if GameUnit.rule_name_matches(s, "Relentless"):   # exact (NML-1112): "Relentless Mark" / "Relentless Aura" label a grant, not the rule
				return "Relentless"
			# The Indirect trigger's hold_and_shoot param (dead-parameter fold, twin of #1006):
			# with no unit in scope (the pre-wave-5 callers/tests) the recorded true stands.
			if GameUnit.rule_name_matches(s, "Indirect") and (unit == null \
					or bool(RulesRegistry.unit_param(unit, "Indirect", "hold_and_shoot", true))):
				return "Indirect"
	return ""


## Boolean form of hold_and_shoot_rule (the pre-wave-5 predicate, kept for the tests/callers).
static func _forces_hold_and_shoot(weapons: Array, enemy_in_range: bool) -> bool:
	return not hold_and_shoot_rule(weapons, enemy_in_range).is_empty()


## Whether any RANGED weapon carries Indirect (wave 5: "may target enemies that are not in line of
## sight") — the LOS waiver for the post-move can_shoot gate. Accepts OPRWeapon objects.
static func has_indirect_ranged(weapons: Array) -> bool:
	for w in weapons:
		var rng_in: int = int((w as Object).range_value) if (w is Object and (w as Object).get("range_value") != null) else 0
		if rng_in <= 0:
			continue
		var rules: Array = (w as Object).special_rules if (w is Object and (w as Object).get("special_rules") != null) else []
		for r in rules:
			if GameUnit.rule_name_matches(str(r), "Indirect"):
				return true
	return false


## GH #325 — the shooter's OWN spell-token store grants Indirect ("Indirect when Shooting" —
## Ancestral Guidance): the targeting-time seam reads the attacker's own `spell_records` mirror,
## NOT a per-target bridge (the volley's target does not exist yet — the issue's chicken-egg).
## An `beneficiary: "attackers"` record on the unit's own store names the units attacking IT,
## never the unit itself; a melee-scoped grant stays out of the shooting read.
static func granted_indirect_of(unit: GameUnit) -> bool:
	if unit == null:
		return false
	for rd in (unit.unit_properties.get("spell_records", []) as Array):
		var rec := rd as Dictionary
		if str(rec.get("beneficiary", "")) == "attackers" or str(rec.get("scope", "")) == "melee":
			continue
		var base := RulesRegistry.base_rule_name(str(rec.get("grants_rule", "")))
		var cut := base.find(" when ")
		if cut >= 0:
			base = base.substr(0, cut)
		if base == "Indirect":
			return true
	return false


## Indirect Mark (wave 6) — the mark-family consumer the pick was missing: the once-record
## `_solo_apply_vs_marks` lands on the MARKED ENEMY (beneficiary "attackers", the entry's own
## scope) names "Indirect", so every friendly unit's shooting at THIS target is Indirect — the
## LOS waiver at the targeting seams here, the volley facets (cover ignored, moved -1, per-model
## sight waiver) ride the profile bridge (AiSpell.BRIDGE_FLAGS). Target-aware mirror of
## `granted_indirect_of`'s own-store read, reading the durable NML-949 mirror; the way the core
## consumes the mark (`mods::granted_vs(state, ti, "Indirect")`, sim.rs AI targeting gate).
static func grants_indirect_to_attackers(target: GameUnit) -> bool:
	if target == null:
		return false
	for rd in (target.unit_properties.get("spell_records", []) as Array):
		var rec := rd as Dictionary
		if str(rec.get("beneficiary", "")) != "attackers" or str(rec.get("scope", "")) == "melee":
			continue
		var base := RulesRegistry.base_rule_name(str(rec.get("grants_rule", "")))
		var cut := base.find(" when ")
		if cut >= 0:
			base = base.substr(0, cut)
		if base == "Indirect":
			return true
	return false


## Hold-only unit rules (GF/AoF Advanced Rules v3.5.1 p.13): Immobile — "may only use Hold actions";
## Artillery — "May only use Hold actions." (its solo overlay p.57 adds "If they are in range of enemies,
## they always use Hold and shoot", which the caller honours by keeping the shoot flag). Pure predicate on
## the unit's special-rule strings. Rules 3.6 (EPOCH_73_V36): Artillery may move like any unit, so
## from that epoch on only Immobile keeps a unit to Hold (core twin: menu.rs `forces_hold_at`).
static func forces_hold(unit_rules: Array) -> bool:
	return hold_only_rule(unit_rules) != ""


## Rules 3.6 (SHO-16) Cumbersome: on the map's rule entry, live from the 3.6 epoch on. Such a unit
## may take Hold or a plain Advance and loses the volley after moving. Twin of the core's
## `cumbersome_at` (menu.rs) and of main.gd's helper.
static func cumbersome_active(unit: GameUnit) -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 and RulesRegistry.unit_rule_active(unit, "Cumbersome")


## Rules 3.6 (SHO-16) SETTLED action: the last word after every hook that can rewrite the tree's
## action (the position solver, the flank doctrine, the rush demote). A Cumbersome unit ends on
## HOLD or a plain ADVANCE, never a volley after moving. `changed` says whether this read altered
## the action or the shot, so `_act` emits the rule line once per activation.
func cumbersome_settle(unit: GameUnit, action: int, do_shoot: bool, shoot_range: float) -> Dictionary:
	if not cumbersome_active(unit) or action == AiDecision.Action.HOLD:
		return {"action": action, "shoot": do_shoot, "changed": false}
	if action == AiDecision.Action.ADVANCE:
		return {"action": action, "shoot": false, "changed": do_shoot}
	return {"action": AiDecision.Action.HOLD, "shoot": shoot_range > 0.0, "changed": true}


## The rule name that keeps a unit to Hold actions at the live rules epoch, or "" — the name the
## hold-only battle-log lines carry, so a rules 3.6 game never blames Artillery.
static func hold_only_rule(unit_rules: Array) -> String:
	var artillery_holds := AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36
	for r in unit_rules:
		if GameUnit.rule_name_matches(str(r), "Immobile"):
			return "Immobile"
		if artillery_holds and GameUnit.rule_name_matches(str(r), "Artillery"):
			return "Artillery"
	return ""


## Dead-parameter fold (the table twin of core #1006): the registry-driven halves of the
## Immobile/Artillery menu gate, the Indirect LOS waiver and the Counter strike-first gate.
## Each fallback equals the old hard-coded constant, so a real-book replay is byte-identical.
## The menu gate's twin of core menu.rs (`forces_hold && hold_only.unwrap_or(true)`) — the
## name-driven forces_hold stays the gate's first half, the entry's param is the second.
static func hold_only_param(unit: GameUnit) -> bool:
	if unit == null:
		return true
	for r in unit.get_special_rules():
		if GameUnit.rule_name_matches(str(r), "Immobile"):
			return bool(RulesRegistry.unit_param(unit, "Immobile", "hold_only", true))
		if GameUnit.rule_name_matches(str(r), "Artillery"):
			return bool(RulesRegistry.unit_param(unit, "Artillery", "hold_only", true))
	return true


## The Indirect LOS-waiver half: the entry's ignores_los param (default true) gates the
## WEAPON-INDIRECT term only — spell/mark grants stay unconditional (core:
## `(p.indirect && indirect_ignores_los.unwrap_or(true)) || mark_indirect`).
## Rules 3.6 (SHO-01a): `held` = the activation's action is Hold (the waiver may need it, see below).
static func indirect_ignores_los(unit: GameUnit, held: bool = true) -> bool:
	if unit == null:
		return true
	return bool(RulesRegistry.unit_param(unit, "Indirect", "ignores_los", true)) \
		and (held or not indirect_needs_hold(unit, "los_needs_hold"))


## Rules 3.6 (SHO-01a): an Indirect waiver needs Hold when the "Indirect" entry's `key` says so and no
## Indirect-family rule of the unit prints it false. Core twin: unit.rs build_for's EPOCH_73_V36 stamp.
static func indirect_needs_hold(unit: GameUnit, key: String) -> bool:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 or unit == null \
			or not bool(RulesRegistry.unit_param(unit, "Indirect", key, false)):
		return false
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Indirect"):
		if ((e as Dictionary).get("params", {}) as Dictionary).get(key, true) == false:
			return false
	return true


## The Counter strike-first half (core `strikes_first.unwrap_or(true)`): the entry can opt a
## Counter weapon OUT of the strike-first slot (default true = strikes first when charged).
## Rules 3.6 (`EPOCH_73_V36`): the AI Counters only when the unit will strike back at all, and
## never while Fatigued/Shaken (a Shaken strike-back counts as Fatigued).
static func counter_strikes_first(unit: GameUnit) -> bool:
	if unit == null:
		return true
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 \
			and (unit.is_fatigued or unit.is_shaken or not strikes_back_at_all(unit)):
		return false
	return bool(RulesRegistry.unit_param(unit, "Counter", "strikes_first", true))


## Rules 3.6: an unspent melee weapon on the host or a living attached hero (a unit that cannot
## strike back never Counters first).
static func strikes_back_at_all(unit: GameUnit) -> bool:
	var members: Array = [unit] if unit != null else []
	if unit != null and unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	for m in members:
		var member := m as GameUnit
		if member == null or member.get_alive_count() <= 0:
			continue
		var weapons: Array = member.source_data.weapons if member.source_type == "opr" \
			and member.source_data is OPRApiClient.OPRUnit else []
		var spent: Array = member.unit_properties.get("limited_used", [])
		for p in AiShooting.melee_profiles(weapons):
			var profile := p as Dictionary
			if bool(profile.get("limited", false)) and spent.has(str(profile.get("name", "?"))):
				continue
			return true
	return false


## Whether a unit fights with Counter (GF/AoF v3.5.1 p.13) — a Counter melee weapon among `melee_profiles`
## (AiShooting.melee_profiles output), or the rule granted unit-wide in `unit_rules`. Input to the official
## Counter activation-order overlay (solo rules p.57: Counter units activate after all other friendly
## non-Counter units in their section) and to the strike-first melee phase.
static func has_counter(melee_profiles: Array, unit_rules: Array) -> bool:
	for r in unit_rules:
		# The rule, or one of its two data aliases the core stamps by name (unit.rs: "Counter-Attack", "Counter in Melee"); a Counter Aura / Buff label only grants it.
		if GameUnit.rule_name_matches(str(r), "Counter") or GameUnit.rule_name_matches(str(r), "Counter-Attack") or GameUnit.rule_name_matches(str(r), "Counter in Melee"):
			return true
	for p in melee_profiles:
		if bool((p as Dictionary).get("counter", false)):
			return true
	return false


## Alive models of a unit (incl. attached heroes) that fight with Counter — the Impact-reduction /
## charge-EV input (GF/AoF v3.5.1 p.13: "-1 total Impact rolls per model with Counter"). A unit-wide
## Counter rule counts every alive model; otherwise the count of Counter melee-weapon copies, capped at
## the member's alive models (dead models' weapons no longer counter).
static func counter_models_of(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	var total := 0
	for m in members:
		var member := m as GameUnit
		if member == null:
			continue
		var alive: int = member.get_alive_count()
		if alive <= 0:
			continue
		var unit_counter: Array = RulesRegistry.unit_rules_of_primitive(member, "Counter")
		if not unit_counter.is_empty():
			var entry := unit_counter[0] as Dictionary
			total += alive * int((entry.get("params", {}) as Dictionary).get("impact_reduction_per_model", 1))
			continue
		var weapons: Array = []
		if member.source_type == "opr" and member.source_data is OPRApiClient.OPRUnit:
			weapons = (member.source_data as OPRApiClient.OPRUnit).weapons
		var bearers := 0
		for w in weapons:
			if not (w is Object) or (w as Object).get("range_value") == null or int((w as Object).range_value) > 0:
				continue   # Counter strikes "with this weapon" — a melee-weapon rule
			var rules: Array = (w as Object).special_rules if (w as Object).get("special_rules") != null else []
			for r in rules:
				if GameUnit.rule_name_matches(str(r), "Counter"):
					bearers += maxi(int((w as Object).count) if (w as Object).get("count") != null else 1, 1)
					break
		total += mini(bearers, alive) * int(RulesRegistry.unit_param(member, "Counter", "impact_reduction_per_model", 1))
	return total


## NML-980 — alive models of a unit (incl. attached heroes) that carry "Precision Spotter"
## (the army-book text: "…in line of sight of THIS MODEL and roll one die" — a model rule, the
## `counter_models_of` shape above: a unit-wide print counts every alive model, one laser each).
## The spot roll is `dice = this` — one die per laser, not one per spot action.
static func precision_spot_dice_of(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	var total := 0
	for m in members:
		var member := m as GameUnit
		if member == null:
			continue
		var alive: int = member.get_alive_count()
		if alive <= 0:
			continue
		if member.has_special_rule("Precision Spotter") \
				or not RulesRegistry.unit_rules_of_primitive(member, "Precision Spotter").is_empty():
			total += alive
	return total


# ===== AI decision records (developer mode — introspection first, then intelligence) =====

## Append one structured decision record (see decision_log). Ring-buffered: the oldest record is
## dropped past DECISION_LOG_CAP, so an undrained buffer stays bounded in long games. A configured
## decision_sink sees every record first (lossless — the harness capture is not subject to eviction).
## Idempotent round-plan primer (community #163): builds — or returns the cached — whole-
## army round plan so the async drivers pay the round-start compute on its OWN frame
## instead of compounding it onto the first unit's activation burst. The plan is cached
## per (round, slot) and its inputs (unit positions, objective ownership) do not change
## between round start and the first activation, so priming early yields the identical
## plan the first activation would have built lazily. No-op without a graded difficulty.
func prime_round_plan() -> void:
	if active_difficulty() != null:
		_plan_for_round()


## M0-2 (NML-1073): the controller-side rng tap — draws _rng.randi_range(lo, hi) exactly as every call
## site below already did, and (when tracing is on) appends an "rng" decision record. Write-only:
## nothing downstream reads the record back, so the draw itself is unchanged whether tracing is on or off.
func _draw_traced(lo: int, hi: int, tag: String) -> int:
	var v: int = _rng.randi_range(lo, hi)
	if _rng_trace_enabled:
		record_decision({"kind": "rng", "tag": tag, "value": v, "lo": lo, "hi": hi})
	return v


func record_decision(rec: Dictionary) -> void:
	if _preview_depth > 0:
		return
	if decision_sink.is_valid():
		decision_sink.call(rec)
	decision_log.append(rec)
	if decision_log.size() > DECISION_LOG_CAP:
		decision_log.pop_front()


## Deterministic per-unit identity for state_digest(): GameUnit.unit_id is NOT usable here — it is
## Time.get_unix_time_from_system() + randi() (game_unit.gd:563-564, unseeded), so it differs on every
## run even of the identical seed (found live: two seed-7 runs gave byte-identical moves.json/
## battlelog.txt but every digest differed until this switch). The army list's OWN selectionId
## (OPRUnit.selection_id, opr_api_client.gd:61) is fixed content from the army JSON — use that when the
## unit came from an OPR import; fall back to player+name for a non-OPR source (not exercised by the
## arena harness, which always loads OPR army lists).
func _digest_unit_key(u: GameUnit) -> String:
	var player_id: int = int(u.unit_properties.get("player_id", 0))
	if u.source_type == "opr" and u.source_data is OPRApiClient.OPRUnit:
		var sel: String = (u.source_data as OPRApiClient.OPRUnit).selection_id
		if not sel.is_empty():
			return "p%d:s:%s" % [player_id, sel]
	return "p%d:n:%s" % [player_id, u.get_name()]


## M0-3 (NML-1073): a pure text fingerprint of the state the RULES care about — unit/model flags,
## wounds, markers, positions, round, activation index, objective owners. Rotation and visibility are
## presentation and excluded on purpose (design calls). Deterministic field
## order (units sorted by _digest_unit_key — get_all_game_units() iterates a Dictionary — models kept
## in their stored array order, markers sorted) so two runs of the same seeds never diverge on
## hash-map ordering alone, only on actual rules state. Positions are model.node.global_position
## (Godot world units = metres, solo_controller.gd:7829 "World positions in METRES"), rounded to 0.01
## via %.2f. y is included at 0.001 m (%.3f) because a spawn-drop animation moves height by only a
## couple of millimetres — invisible at 0.01 m (found live: golden corpus idx 83, M0-4).
func state_digest() -> String:
	var parts: Array[String] = []
	parts.append("round=%d|seq=%d" % [_current_round(), _activation_seq])
	var raw: Array[GameUnit] = army_manager.get_all_game_units() if army_manager != null else []
	var keyed: Array = []
	for u in raw:
		keyed.append({"key": _digest_unit_key(u), "unit": u})
	keyed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.key < b.key)
	for entry in keyed:
		var u: GameUnit = entry.unit
		parts.append("u:%s|sh=%d|fa=%d|ac=%d|ca=%d" % [
			entry.key, int(u.is_shaken), int(u.is_fatigued), int(u.is_activated), u.casts_current])
		for m in u.models:
			var model: ModelInstance = m
			var pos: Vector3 = model.node.global_position \
				if model.node and is_instance_valid(model.node) else Vector3.ZERO
			var mk: Array[String] = model.markers.duplicate()
			mk.sort()
			parts.append("  m:al=%d|wo=%d|mk=%s|x=%.2f|y=%.3f|z=%.2f" % [
				int(model.is_alive), model.wounds_current, ", ".join(mk), pos.x, pos.y, pos.z])
	if objectives_provider.is_valid():
		var objs: Variant = objectives_provider.call()
		if objs is Array:
			for i in range((objs as Array).size()):
				var owner: int = int(objective_owner_of.call(i)) if objective_owner_of.is_valid() else 0
				parts.append("o:%d|ow=%d" % [i, owner])
	return "\n".join(parts).sha256_text()


## Official ROLL-OFF procedure (core rules): each player rolls a die, the higher result wins, and tied
## results are rolled again until someone wins. Returns the winning player slot (1 or 2). `roller` is an
## optional Callable() -> int producing one die result per call (tests script it); the default draws d6s
## from the controller's seeded _rng, so a fixed seed reproduces the roll-off. The rulebook couples this
## to match start: the roll-off winner deploys first AND opens round 1 — the both-AI driver passes the
## winner through as `first_opener`. A defensive cap guards against a degenerate roller that ties forever.
func roll_off(roller: Callable = Callable()) -> int:
	if not roller.is_valid():
		var r := DeploymentRollOff.core_roll(_rng)   # the rules core draws the dice on this controller's stream
		for pair: Array in r["attempts"]:
			_record_roll_off(int(pair[0]), int(pair[1]))
		return int(r["winner"])
	const ROLL_OFF_CAP := 100
	for _attempt in range(ROLL_OFF_CAP):
		var d1: int = int(roller.call())
		var d2: int = int(roller.call())
		_record_roll_off(d1, d2)
		if d1 != d2:
			return 1 if d1 > d2 else 2
	return 1   # unreachable with fair dice; deterministic fallback for a broken scripted roller


func _record_roll_off(d1: int, d2: int) -> void:
	record_decision({"kind": "roll_off", "unit": "-",
		"rule": "roll-off (core rules): higher die wins, tied dice roll again",
		"candidates": [], "chosen": ("P1" if d1 > d2 else ("P2" if d2 > d1 else "tie — re-roll")),
		"why": "deployment/first-turn roll-off", "data": {"p1": d1, "p2": d2}})


## Hand the pending records to the renderer and clear the buffer. The caller (main) renders them into
## the battle log when the dev toggle is ON, or discards them (records stay cheap either way).
func drain_decisions() -> Array:
	var out := decision_log
	decision_log = []
	return out


## Render one decision record as a battle-log line — the ONLY place record fields become formatted
## strings (zero formatting cost while the dev toggle is off). Pure + static (testable).
## #227 — one click of a pick-up-to-N spell: append the target, drop it from the legal
## set, report whether the cast is ready (all N picked, or the set ran dry). Pure.
static func cast_pick_step(picked: Array, want: int, valid: Array, target) -> Dictionary:
	# Maintainer UX (31.07.): re-clicking an ALREADY-PICKED unit takes the pick BACK (toggle,
	# not refusal) — the unit returns to the valid pool and the cast never auto-completes here.
	if picked.has(target):
		var p0 := picked.duplicate()
		p0.erase(target)
		var v0 := valid.duplicate()
		if not v0.has(target):
			v0.append(target)
		return {"picked": p0, "valid": v0, "done": false, "unpicked": true}
	var p2 := picked.duplicate()
	p2.append(target)
	var v2 := valid.duplicate()
	v2.erase(target)
	return {"picked": p2, "valid": v2, "done": p2.size() >= maxi(want, 1) or v2.is_empty(),
		"unpicked": false}


## Maintainer rules check (31.07.): a spell marker's duration comes from the spell's OWN text.
## "next time ..." wording persists until the effect applies; "until the end of ..." — and any
## unrecognized wording — expires with the round (the safe old behavior).
static func spell_text_lasts_once(text: String) -> bool:
	var t := text.to_lower()
	if t.find("until the end of") >= 0:
		return false
	return t.find("next time") >= 0


## Stage 3 (transparency, grilled 2026-07-30): the unit's newest decision as ONE plain
## sentence — the live banner and the expandable log line speak this, not the raw record.
func plain_reason_for(unit: GameUnit) -> String:
	if unit == null:
		return ""
	for i in range(decision_log.size() - 1, -1, -1):
		var r := decision_log[i] as Dictionary
		if str(r.get("unit", "")) != unit.get_name():
			continue
		var kind := str(r.get("kind", ""))
		if kind == "action":
			return plain_action_sentence(r)
		if kind in ["commander", "position", "flank", "kite_guard", "mission", "yield_lof", "planner"]:
			var why := str(r.get("why", ""))
			if not why.is_empty() and why != "decision tree":
				return why
	return ""


## The 'action' record as a sentence: verb + destination + distance (+ a non-generic why).
static func plain_action_sentence(r: Dictionary) -> String:
	var bits := PackedStringArray()
	var chosen := str(r.get("chosen", ""))
	if not chosen.is_empty():
		bits.append(chosen)
	var d: Dictionary = r.get("data", {})
	if bool(d.get("objective", false)) and float(d.get("obj_dist_in", 0.0)) > 0.0:
		bits.append("toward the objective (%.0f\" away)" % float(d.get("obj_dist_in", 0.0)))
	elif float(d.get("enemy_dist_in", 0.0)) > 0.0:
		bits.append("at the enemy (%.0f\")" % float(d.get("enemy_dist_in", 0.0)))
	var why := str(r.get("why", ""))
	if not why.is_empty() and why != "decision tree":
		bits.append("— " + why)
	return " ".join(bits)


static func render_decision(rec: Dictionary) -> String:
	var parts: PackedStringArray = ["AI [%s] %s" % [str(rec.get("kind", "?")), str(rec.get("unit", "?"))]]
	var rule := str(rec.get("rule", ""))
	if not rule.is_empty():
		parts.append("rule: %s" % rule)
	var cands: Array = rec.get("candidates", [])
	if not cands.is_empty():
		var listed: PackedStringArray = []
		for c in cands:
			var cd := c as Dictionary
			# EV is expected wounds — never render it negative (finding 2): a net charge score below zero is a
			# ranking artefact, not a real "negative expected damage". Floored here as the final display guard.
			# An entry WITHOUT an "ev" was never scored (an also-ran outside the tie group): name only, because
			# printing 0.00 for it would read as a computed verdict.
			if cd.has("ev"):
				listed.append("%s EV %.2f" % [str(cd.get("name", "?")), maxf(0.0, float(cd.get("ev", 0.0)))])
			else:
				listed.append(str(cd.get("name", "?")))
		parts.append("options: " + ", ".join(listed))
	var chosen := str(rec.get("chosen", ""))
	if not chosen.is_empty():
		parts.append("chose %s" % chosen)
	var why := str(rec.get("why", ""))
	if not why.is_empty():
		parts.append("(%s)" % why)
	var data: Dictionary = rec.get("data", {})
	if not data.is_empty():
		var kv: PackedStringArray = []
		for k in data:
			var v: Variant = data[k]
			kv.append("%s=%s" % [str(k), ("%.1f" % float(v)) if (v is float) else str(v)])
		parts.append("[" + ", ".join(kv) + "]")
	return " — ".join(parts)


## The PLAYER's view of one decision record — "" means the player does not see it. The "AI reasoning
## in the log" toggle is a player option (NML-1084), so the panel and the export are player text: plain
## words, no working names. render_decision above stays the developer renderer (self-play harness) and
## the raw records stay untouched (decision_sink capture). Text and routing only — no record changes.
##   - trace taps (dice / digest / rng) carry no rule, choice or reason: nothing for a player to read;
##   - the leaf row is a training-data sample of the search, not a decision;
##   - the brain record names the evaluator the look-ahead consulted: one plain sentence instead;
##   - a feature vector (training input) leaves the numbers; the rule line itself stays.
static func render_decision_for_player(rec: Dictionary) -> String:
	var cands: Array = rec.get("candidates", [])
	if str(rec.get("rule", "")).is_empty() and str(rec.get("chosen", "")).is_empty() \
			and str(rec.get("why", "")).is_empty() and cands.is_empty():
		return ""
	var data: Dictionary = rec.get("data", {})
	if bool(data.get("leaf", false)):
		return ""
	if str(rec.get("kind", "")) == "brain":
		var evaluator := "its trained evaluator" if str(data.get("name", "")) == "onnx" else "an external evaluator"
		return "AI [look-ahead] NACHTMAHR — thinks ahead with %s" % evaluator
	if data.has("features"):
		var shown := rec.duplicate()
		var numbers := data.duplicate()
		numbers.erase("features")
		shown["data"] = numbers
		return render_decision(shown)
	return render_decision(rec)


## The player lines for a batch of records, hidden records skipped — what the battle-log panel shows
## and what its export appends.
static func player_decision_lines(records: Array) -> Array:
	var out: Array = []
	for rec in records:
		var line := render_decision_for_player(rec as Dictionary)
		if not line.is_empty():
			out.append(line)
	return out


# ===== Army rule inventory (the AI-handoff transparency scan) =====

## Classify an army's special-rule occurrences into the three transparency classes the maintainer asked
## for: "resolved" (mechanically implemented — the caller passes main's SOLO_MODELED_RULES, no second
## hand-maintained list), of which the "decision" subset ALSO steers behaviour choices (targeting
## overlays / EV inputs / activation order / movement), and "unknown" (kept in the once-per-session
## un-automated battle-log flow). `rule_names` may repeat (one entry per bearing unit/weapon) — the
## values are occurrence counts. The modeled test is an EXACT name (NML-1112, rated / "(spell)" forms
## included), mirroring _solo_log_unmodeled_rules — a prefix would file "Fearsome X" under "Fear".
static func classify_rule_inventory(rule_names: Array, modeled: Array, decision_relevant: Array) -> Dictionary:
	var resolved := {}
	var decision := {}
	var unknown := {}
	for r in rule_names:
		var name := RulesRegistry.base_rule_name(str(r))
		if name.is_empty():
			continue
		var is_modeled := false
		for known in modeled:
			if GameUnit.rule_name_matches(name, str(known)):
				is_modeled = true
				break
		if not is_modeled:
			unknown[name] = int(unknown.get(name, 0)) + 1
			continue
		resolved[name] = int(resolved.get(name, 0)) + 1
		for d in decision_relevant:
			if name.begins_with(str(d)):
				decision[name] = int(decision.get(name, 0)) + 1
				break
	return {"resolved": resolved, "decision": decision, "unknown": unknown}


## The expenditure key of a Limited weapon profile for a unit (wave 5): unit identity + weapon name —
## a unit's Limited weapon fires once per GAME, whatever target it picked.
static func limited_key(unit: GameUnit, profile: Dictionary) -> String:
	return "%s::%s" % [unit.unit_id if unit != null else "?", str(profile.get("name", "?"))]


## Whether this unit's Limited profile is already spent. NML-949: the unit's own props are
## the durable record — the controller dict is a session cache and is rebuilt (slot change,
## a human taking the AI slot) and lost on a load, which used to re-arm every spent weapon.
func is_limited_used(unit: GameUnit, profile: Dictionary) -> bool:
	if limited_used.has(limited_key(unit, profile)):
		return true
	if unit == null:
		return false
	return (unit.unit_properties.get("limited_used", []) as Array).has(str(profile.get("name", "?")))


## Mark a Limited profile spent (called after its dice actually rolled) + a dev-mode decision record —
## the once-per-game state is a DECISION input (an expended weapon stops shaping targeting/EV).
func mark_limited_used(unit: GameUnit, profile: Dictionary) -> void:
	limited_used[limited_key(unit, profile)] = true
	if unit != null:
		# NML-949: durable half of the record — travels with the unit into the save and the MP state.
		var spent: Array = unit.unit_properties.get("limited_used", [])
		var wname := str(profile.get("name", "?"))
		if not spent.has(wname):
			_sync_unit_latch(unit, "limited_used", spent + [wname])   # a NEW array: the sent value must not alias the stored one
	record_decision({"kind": "action", "unit": unit.get_name() if unit != null else "?",
		"rule": "Limited (%s): may only be used once per game" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": str(profile.get("name", "?")), "why": "limited weapon expended",
		"data": {"weapon": str(profile.get("name", "?"))}})


## Drop the Limited profiles a unit has already fired (wave 5) — the shared pre-filter of BOTH the dice
## resolution and the EV metric, so an expended weapon neither rolls nor sways targeting. Non-Limited
## profiles pass through untouched; with no expenditure this is the identity (byte-identical seam).
func filter_limited(unit: GameUnit, profiles: Array) -> Array:
	var out: Array = []
	for p in profiles:
		var profile := p as Dictionary
		if bool(profile.get("limited", false)) and is_limited_used(unit, profile):
			continue
		out.append(p)
	return out


## OPR "Determine Attacks": only living models' weapons count, so scale
## a weapon group's attacks by alive/max. Pure — used by the real combat path to stop dead models attacking.
static func effective_attacks(base_attacks: int, alive: int, max_models: int) -> int:
	if max_models <= 0:
		return base_attacks
	return maxi(0, int(round(float(base_attacks) * float(alive) / float(max_models))))


## X2 (test game 2, B15 — dead bearers kept fighting): copies of the named weapon in LIVING models'
## hands, from the per-model loadout EquipmentDistributor pinned (the same truth the base ring and the
## bearer-aware casualty order read). "Models must strike with all of THEIR melee weapons" (GF v3.5.1
## p.9) — a weapon whose bearer died must die with it, which the unit-wide alive/max ratio scaling
## cannot express. Returns -1 when the unit carries NO per-model loadout data at all (older saves,
## ad-hoc units) so the caller falls back to ratio scaling instead of silently zeroing the volley.
## `attacks_per_copy` >= 0 counts only copies of THAT profile (same name AND same per-weapon attacks —
## P1: two same-name profiles each counted every bearer); an item without an attacks value still
## matches by name, so thin per-model data never silences a volley.
static func alive_bearers_of(member: GameUnit, weapon_name: String, attacks_per_copy: int = -1) -> int:
	if member == null or weapon_name.is_empty():
		return -1
	var any_loadout := false
	var copies := 0
	for m in member.models:
		var mi := m as ModelInstance
		if mi == null:
			continue
		var weapons: Array = mi.properties.get("weapons", [])
		if weapons.is_empty():
			continue
		any_loadout = true
		if not mi.is_alive:
			continue
		for w in weapons:
			var w_name := ""
			var w_attacks := 0
			if w is Dictionary:
				w_name = str((w as Dictionary).get("name", ""))
				w_attacks = int((w as Dictionary).get("attacks", 0))
			elif "name" in w:
				w_name = str(w.name)
				w_attacks = int(w.attacks) if "attacks" in w else 0
			if w_name == weapon_name and (attacks_per_copy < 0 or w_attacks <= 0 or w_attacks == attacks_per_copy):
				copies += 1
	return copies if any_loadout else -1


## OPR "Who Can Shoot" (GF Advanced Rules v3.5.1 p.8): "All models in a unit with line of sight to the
## target, and that have a weapon that is within range of it, may fire at it." — shooting is PER MODEL:
## count the shooter models that have BOTH range and LOS to at least one target model (the rulebook's
## Dynasty Warriors example: 3 of 5 in range+LOS → 3 attacks). `los` is injected (terrain_overlay in the
## game, a TerrainRules grid in tests) so this stays pure. Nearest-target-model first + early-out keeps
## the check cheap; range gates before the LOS call (the expensive half).
## `pairs_out` (optional, VFX volley cue): receives [shooter_pos, target_pos] for every model that counted —
## the very pair whose LOS call said yes, so a tracer follows the segment the rule tested. The count never changes.
## `first_hit` (step 2.3a, the drag's yes/no): stop at the first model that counts (1 or 0, same verdict).
static func sighted_models(shooter_positions: Array, target_positions: Array, range_m: float, los: Callable,
		pairs_out = null, first_hit := false) -> int:
	if shooter_positions.is_empty() or target_positions.is_empty():
		return 0
	var range2 := range_m * range_m
	var n := 0
	for s in shooter_positions:
		var sp := s as Vector3
		# Nearest target model first: it is the most likely to be visible AND the cheapest to confirm.
		var order: Array = target_positions.duplicate()
		order.sort_custom(func(a, b) -> bool:
			var da := Vector2(a.x - sp.x, a.z - sp.z).length_squared()
			var db := Vector2(b.x - sp.x, b.z - sp.z).length_squared()
			return da < db)
		for t in order:
			var tp := t as Vector3
			if Vector2(tp.x - sp.x, tp.z - sp.z).length_squared() > range2:
				break   # sorted by distance — everything after is farther still
			if not los.is_valid() or bool(los.call(sp, tp)):
				n += 1
				if pairs_out != null:
					(pairs_out as Array).append([sp, tp])
				break
		if first_hit and n > 0:
			return n
	return n


## The alternating-activation pump's next step (pure state machine — goal 003 P2 + the auto-tail fix).
## OPR alternation: each human activation is answered by ONE AI activation (REPLY, queued in `pending`);
## once the human side is exhausted the AI plays out its remaining units AUTOMATICALLY (TAIL — the rule's
## "the other side keeps activating"; the maintainer previously had to press F11); both sides exhausted
## ends the round (END_ROUND); otherwise the AI waits for the human (WAIT).
enum AltStep { WAIT, REPLY, TAIL, END_ROUND }


## Human-readable role of an AiArchetype.Type — the decision records carry it so the dev lane shows the
## ROLE reasoning behind an action, not just the branch index (round 7, finding 6b).
static func archetype_role_label(archetype: int) -> String:
	match archetype:
		AiArchetype.Type.MELEE:
			return "melee"
		AiArchetype.Type.HYBRID:
			return "hybrid"
		_:
			return "shooting"


static func alternation_next(pending_replies: int, human_eligible: int, ai_eligible: int) -> AltStep:
	if ai_eligible <= 0:
		return AltStep.END_ROUND if human_eligible <= 0 else AltStep.WAIT
	if pending_replies > 0:
		return AltStep.REPLY
	if human_eligible <= 0:
		return AltStep.TAIL
	return AltStep.WAIT


## OPR round-opener rule (GF/AoF Advanced Rules v3.5.1, "Rounds, Turns & Activations": "On each new round
## the player that finished activating first on the last round gets to activate first."). The side that
## took the LAST activation of a round is precisely the one that finished LAST, so the OTHER side opens the
## next round — which forbids the same side taking a round's last activation AND the next round's first
## (field-test finding 7: the AI activated back-to-back across the round boundary). The former round-parity
## opener ignored who actually went last. If the designated opener has been wiped, the side that still has
## units opens instead. Returns true when the AI should take the FIRST activation of the next round.
static func ai_opens_next_round(ai_took_last_activation: bool, human_has_units: bool, ai_has_units: bool) -> bool:
	if ai_took_last_activation:
		# The human finished first → the human opens; but if the human is wiped, the AI opens.
		return (not human_has_units) and ai_has_units
	# The AI finished first → the AI opens, provided it still has units.
	return ai_has_units


## The owed-AI-reply count at the START of a fresh round (field-test finding 7). Pending replies are a
## PER-ROUND quantity: a new round begins owing ZERO, plus exactly one grant if the AI opens it. The former
## code INCREMENTED a member that could still carry an undeliverable reply from the previous round (the
## human took a round's last activation while the AI was already exhausted), so the opener's grant stacked
## and the AI activated twice back-to-back. Deriving the fresh count from scratch makes that impossible —
## strict one-for-one alternation (GF/AoF v3.5.1 "Rounds, Turns & Activations"). Returns 1 iff the AI opens.
static func pending_replies_at_round_start(ai_opens: bool) -> int:
	return 1 if ai_opens else 0


# === PRIMITIVE "Pass Turn" + its first user, Delayed Action ====================================
#
# THE PRIMITIVE. "Pass Turn" is the missing step in the alternation: the side whose turn it is
# declines to activate, the turn goes to the opponent, and NOTHING about any unit changes — the
# unit that passed is still un-activated and may take its turn later in the same round. Until now
# an activation could only ever be SPENT (GameUnit.activate()), so there was no way to model this.
# It is a primitive rather than a one-off because the rulebook has a second user: the optional
# fog-of-war module Combat Hesitation (GF Advanced Rules v3.5.1 p.41) is the same mechanic behind a
# dice roll. The alternation bookkeeping lives in main (see _solo_pass_turn); everything that can
# be decided without touching the tree is here, pure and unit-testable.
#
# THE USER. Delayed Action, word-identical in all 21 army books that carry it:
#   "Once per round, if your opponent has more units left to activate than you, then this model's
#    unit may pass its turn instead of activating (may still be activated later)."
#
# MAINTAINER RULINGS baked in below:
#   1. "units left to activate" = units left ON THE TABLE. A unit still held in Ambush reserve does
#      not count — is_eligible() already refuses reserve units, so both sides of the comparison are
#      read through it (verified: is_eligible → unit_in_reserve → false).
#   2. "Once per round" binds the CARRIER UNIT, exactly as the wording says ("this model's unit").
#      There is no army-wide cap; several carriers may each pass once in the same round. The strict
#      surplus condition is the natural brake.
#   3. A unit sitting on an OPEN second activation (Second Wind / Inquisitorial Agent) counts only
#      while it is un-activated. spend_second_wind() clears is_activated at the moment the second
#      turn is granted, so an open-but-unspent second activation is invisible in the balance —
#      which is what is_eligible() reports anyway.
const RULE_DELAYED_ACTION := "Delayed Action"
## The registry primitive both users share. Delayed Action is the free version, Combat Hesitation
## (p.41, not shipped) the dice-gated one.
const PRIMITIVE_PASS_TURN := "Pass Turn"
## unit_properties stamp carrying the round this carrier already passed in (the spotted_round pattern).
const DELAYED_ACTION_STAMP := "delayed_action_round"


## "if your opponent has more units left to activate than you" — STRICTLY more.
##
## TERMINATION GUARD (a). The condition is antisymmetric: opponent > own for one side is exactly
## own >= opponent for the other, so it can NEVER be true for both sides at the same instant. Two
## carriers can therefore not pass each other back and forth forever, and a pass always ends with
## the opponent actually activating. Equality refuses — that is the guard, not a rounding detail.
static func delayed_action_surplus(opponent_left: int, own_left: int) -> bool:
	return opponent_left > own_left


## TERMINATION GUARD (b). "Once per round" per carrier unit (ruling 2): a carrier that already
## passed this round activates normally instead, so one carrier cannot pass a round into a loop.
static func delayed_action_used_this_round(gu: GameUnit, round_no: int) -> bool:
	return gu != null and int(gu.unit_properties.get(DELAYED_ACTION_STAMP, -1)) == round_no


## Stamp the carrier as having spent its once-per-round pass.
static func delayed_action_stamp(gu: GameUnit, round_no: int) -> void:
	if gu != null:
		gu.unit_properties[DELAYED_ACTION_STAMP] = round_no


## The member (the unit itself or a joined hero) that carries Delayed Action, or null. "This model's
## unit" — one model with the rule is enough, and a joined hero brings it to its host, the same
## reading _spotter_member_of / _caster_member_of use for the other per-model radial rules.
static func delayed_action_member_of(gu: GameUnit) -> GameUnit:
	if gu == null:
		return null
	var members: Array = [gu]
	if gu.has_method("get_attached_heroes"):
		members = members + gu.get_attached_heroes()
	for m in members:
		var mu := m as GameUnit
		if mu == null or mu.get_alive_count() <= 0:
			continue
		if unit_carries_rule(mu, RULE_DELAYED_ACTION) \
				or not RulesRegistry.unit_rules_of_primitive(mu, PRIMITIVE_PASS_TURN).is_empty():
			return mu
	return null


## D22 (NML-984): the Speed Feat family entries (Quick primitive with `uses_per_game`) the unit has
## NOT spent yet. The latch is the one NACHTMAHR's own endgame spend writes, so the radial entry, the
## AI and the act ledger's feats_used all read one flag.
static func unspent_speed_feats(gu: GameUnit) -> Array:
	var out: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(gu, "Quick"):
		var ed := e as Dictionary
		if int((ed.get("params", {}) as Dictionary).get("uses_per_game", 0)) > 0 \
				and not bool(gu.unit_properties.get(speed_feat_flag(str(ed["name"])), false)):
			out.append(ed)
	return out


static func speed_feat_flag(rule_name: String) -> String:
	return "speed_feat_used_%s" % rule_name.to_snake_case()


## G4-R3 X1a (EPOCH_73_V36): the Precision Feat's and the Piercing Feat's once-per-game latch (a Shot Modifier or
## Piercing Assault entry with `uses_per_game`).
## ONE flag per rule, shared by shooting and melee: main `_solo_spend_shot_feats` closes it, the hit modifier and
## the act ledger read it.
static func shot_feat_flag(rule_name: String) -> String:
	return "shot_feat_used_%s" % rule_name.to_snake_case()


## True when `entry` is a once-per-game Shot Modifier whose latch `unit` has already spent.
static func shot_feat_spent(unit: GameUnit, entry: Dictionary) -> bool:
	if unit == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return false
	if int((entry.get("params", {}) as Dictionary).get("uses_per_game", 0)) <= 0:
		return false
	return bool(unit.unit_properties.get(shot_feat_flag(str(entry["name"])), false))


## The verdict on one pass attempt. "" = the pass is legal; anything else is the REASON it is not,
## ready to be printed. Transparency doctrine (#224): the radial entry is offered even when the
## rule cannot be used right now, and the refusal explains itself instead of vanishing from the menu.
## `own_left` never reaches 0 on a legal pass, and this is where that is enforced rather than assumed:
## with no units left to activate, the carrier itself must be one of the activated ones, and the
## already-activated branch refuses. A pass REPLACES an activation, it cannot follow one.
static func delayed_action_refusal(has_carrier: bool, already_activated: bool, already_passed: bool,
		opponent_left: int, own_left: int) -> String:
	if not has_carrier:
		return "no model in the unit has Delayed Action"
	if already_activated:
		return "it has already activated this round — a pass replaces an activation, it cannot follow one"
	if already_passed:
		return "it already passed a turn this round — Delayed Action is once per round"
	if not delayed_action_surplus(opponent_left, own_left):
		return "your opponent has %d units left to activate, you have %d — the rule needs them to have MORE than you" % [
			opponent_left, own_left]
	return ""


## Whether an enemy that has NOT activated yet can reach `gap_in` inches with `reach_in` (the larger
## of its shooting range and its Rush/Charge band) while seeing the target. The AI's pass heuristic
## rests on exactly this: pure, so the threat call is testable without a table.
static func delayed_action_threatened(gap_in: float, reach_in: float, has_los: bool) -> bool:
	return has_los and reach_in > 0.0 and gap_in <= reach_in


## How far `gu` can hurt something THIS activation: the larger of its shooting range and its
## Rush/Charge band (the same bands the decision tree moves on). Used only as a threat radius.
func delayed_action_reach_in(gu: GameUnit) -> float:
	if gu == null:
		return 0.0
	var bands: Dictionary = move_bands_for_unit(gu, movement_range)
	var shoot := float(AiArchetype.max_range_inches(_unit_weapons(gu)) + shooting_range_bonus(gu))
	return maxf(float(bands.get("rush", 12)), shoot)


## The unit's worth for the pass heuristic: its points, falling back to model count for fixtures and
## hand-built lists that carry no cost (the same cost-or-models weighting the separation pass uses).
static func delayed_action_worth(gu: GameUnit) -> float:
	if gu == null:
		return 0.0
	return float(gu.get_cost()) if gu.get_cost() > 0 else float(gu.get_alive_count())


## THE AI SIDE, decided in the activation CHOOSER — passing IS the activation choice, so it cannot
## live in a resolver that runs after a unit was already picked and moved.
##
## The heuristic, deliberately small and explainable: pass when the rule's condition stands AND the
## pass actually buys something — our most valuable un-activated unit stands inside the reach of an
## enemy unit that has NOT activated yet and can see it. Then making the opponent commit that unit
## first is worth a turn; otherwise the AI activates normally. Both branches leave a decision record,
## so the dev lane can always say why the rule did or did not fire.
##
## Returns {"unit": GameUnit|null, "why": String, "opponent_left": int, "own_left": int}. `unit` is
## the carrier that passes, null when the AI activates instead.
func delayed_action_pass_choice() -> Dictionary:
	var own_pool := eligible_ai_units()
	var opp_pool := eligible_units_for(human_slot)   # on the table: the threats
	var opp_left := units_left_for(human_slot)       # the count: passengers still owe an activation too
	var out := {"unit": null, "why": "", "opponent_left": opp_left, "own_left": own_pool.size()}
	if army_manager == null:
		return out
	var round_no := _current_round()
	# Guard (b) up front: carriers that have not spent their once-per-round pass yet. With no
	# carrier there is nothing to decide and nothing to say — the rule is simply not in this army.
	var carriers: Array = []
	for u in own_pool:
		var gu := u as GameUnit
		if delayed_action_member_of(gu) != null and not delayed_action_used_this_round(gu, round_no):
			carriers.append(gu)
	if carriers.is_empty():
		return out
	# Guard (a): strictly more. own_pool always holds at least the carrier, so own_left >= 1 here —
	# the AI can never pass away the last activation it owes (there is no carrier when own_left is 0).
	if not delayed_action_surplus(opp_left, own_pool.size()):
		out["why"] = "the opponent does not have more units left to activate"
		record_decision({"kind": "pick", "unit": (carriers[0] as GameUnit).get_name(),
			"rule": "Delayed Action: once per round, if your opponent has more units left to activate than you, this unit may pass its turn instead of activating",
			"candidates": [], "chosen": "activates normally", "why": "condition not met — no surplus",
			"data": {"opponent_left": opp_left, "own_left": own_pool.size()}})
		return out
	# The prize: our most valuable un-activated unit — the one a pass is meant to protect.
	var prize: GameUnit = null
	var prize_worth := -1.0
	for u in own_pool:
		var w := delayed_action_worth(u as GameUnit)
		if w > prize_worth:
			prize_worth = w
			prize = u as GameUnit
	# Is it under threat from an enemy that has not committed yet? eligible_units_for() IS the
	# "not yet activated" pool, so no separate activation test is needed here.
	var threat: GameUnit = null
	var threat_gap := 0.0
	for e in opp_pool:
		var eu := e as GameUnit
		var gap := nearest_melee_gap_in(eu, prize)
		if delayed_action_threatened(gap, delayed_action_reach_in(eu), _has_los(eu, prize)):
			threat = eu
			threat_gap = gap
			break
	if threat == null:
		out["why"] = "nothing of ours is under threat from an enemy that has yet to act"
		record_decision({"kind": "pick", "unit": (carriers[0] as GameUnit).get_name(),
			"rule": "Delayed Action: pass only when the delay buys something — otherwise the tempo is thrown away",
			"candidates": [], "chosen": "activates normally", "why": "no threat to wait out",
			"data": {"opponent_left": opp_left, "own_left": own_pool.size(),
				"prize": prize.get_name() if prize != null else "?"}})
		return out
	# The threatened unit delays itself when it carries the rule; otherwise the first carrier does.
	var passer: GameUnit = carriers[0] as GameUnit
	if carriers.has(prize):
		passer = prize
	out["unit"] = passer
	out["why"] = "%s is within %.1f\" of %s, which has not activated yet" % [
		prize.get_name(), threat_gap, threat.get_name()]
	record_decision({"kind": "pick", "unit": passer.get_name(),
		"rule": "Delayed Action: once per round, if your opponent has more units left to activate than you, this unit may pass its turn instead of activating (may still be activated later)",
		"candidates": [], "chosen": "passes the turn", "why": "waits out a threat that has yet to commit",
		"data": {"opponent_left": opp_left, "own_left": own_pool.size(),
			"prize": prize.get_name(), "threat": threat.get_name(), "gap_in": snappedf(threat_gap, 0.1)}})
	return out


## X1 (test game 2, double-shoot exploit): a RESOLVED human attack always completes that unit's
## activation — survivors and wiped attackers alike. The old rule (finding 5) auto-completed only
## wiped units; a surviving shooter stayed un-activated, so the radial happily offered a second
## volley (and a joined hero could fire alone, then again with the unit). Guarded on
## `already_activated` so a unit the player pre-toggled (the AI already replied) is never
## double-counted. Pure + unit-testable.
static func human_attack_completes_activation(already_activated: bool) -> bool:
	return not already_activated


## Apply `wounds` whole-wounds to a unit's models back-rank-first (Tough models absorb damage before
## dying — GF v3.5.1 p.9 casualty removal, defender-optimal). The TESTABLE core of the solo damage
## application (maintainer field-test: an AI Tough hero soaked wounds with no visible tick — main's seams
## do the marker/broadcast/park work through the callbacks):
##   on_changed : Callable(model)         — wounds_current changed and the model is STILL ALIVE
##   on_died    : Callable(model)         — the model just died
## Returns the wounds left over (spill into an attached hero is the caller's job).
## Bug 24 (GF v3.5.1 p.8, wording verified: "the defending player may remove models in any order,
## keeping unit coherency in mind"): the automated owner removes DEFENDER-OPTIMALLY — plain models
## first, carriers of special (non-universal) weapons/equipment and elevated Tough as late as
## possible; among equals the OUTERMOST model goes first, so the survivors' chain never tears from
## a removal. Deterministic; universal loadout cancels out of the comparison by construction.
static func casualty_order(unit: GameUnit) -> Array:
	var alive: Array = []
	var base_tough := 99
	for i in range(unit.models.size()):
		var m: ModelInstance = unit.models[i]
		if m == null or not m.is_alive:
			continue
		alive.append(i)
		base_tough = mini(base_tough, maxi(1, int(m.wounds_max)))
	if alive.size() <= 1:
		return alive
	var cx := 0.0
	var cz := 0.0
	var n := 0
	for i in alive:
		var node := (unit.models[i] as ModelInstance).node
		if node != null and is_instance_valid(node):
			cx += node.global_position.x
			cz += node.global_position.z
			n += 1
	if n > 0:
		cx /= float(n)
		cz /= float(n)
	# NML-1034 (match 22.08.): value by weapon COUNT let a Missile Launcher bearer tie a
	# Rifle body slot-for-slot — the outermost tiebreak then fed the specials to the guns
	# first (five dead-weapon catches in ONE game). RARITY is the real signal: a weapon
	# few bodies carry is the one the squad cannot replace.
	var freq := {}
	for i in alive:
		for w in (unit.models[i] as ModelInstance).properties.get("weapons", []) as Array:
			var wn := str((w as Dictionary).get("name", ""))
			freq[wn] = int(freq.get(wn, 0)) + 1
	var rare_cap: int = maxi(alive.size() / 2, 1)
	var rank := func(idx: int) -> float:
		var m: ModelInstance = unit.models[idx]
		var v := float((m.properties.get("weapons", []) as Array).size()) * 2.0 \
			+ float((m.properties.get("equipment", []) as Array).size()) * 2.0
		for w in (m.properties.get("weapons", []) as Array):
			if int(freq.get(str((w as Dictionary).get("name", "")), 0)) <= rare_cap:
				v += 3.0   # rare weapon: protected like the upgrade it is
				break      # once per body — rarity marks the bearer, it does not stack
		if int(m.wounds_max) > base_tough:
			v += 8.0   # weapon-team / upgraded-Tough: the TOP rung — above any single
			           # special bearer (count 2x2 + rare 3 = 7 < 8), ladder intact
		# GF v3.5.1 p.14 Tough(X): "continue to put wounds on the tough model with most wounds in the
		# unit until it is killed, before starting to put them on the next" — a body an EARLIER volley
		# already wounded dies first, most wounds taken first, above every value rung (maintainer test
		# game 21.09.: three Tough(3) mortars took 4 then 2 wounds and still stood at 2/3 — the second
		# volley landed on a fresh body instead of finishing the wounded one). The core's land_wounds
		# empties one slot before the next — parity.
		var taken: int = maxi(int(m.wounds_max) - int(m.wounds_current), 0)
		var d := 0.0
		var node := m.node
		if node != null and is_instance_valid(node):
			d = Vector2(node.global_position.x - cx, node.global_position.z - cz).length()
		# lowest rank dies first: already-wounded Tough bodies, then plain models, outermost of them first
		return v * 1000.0 - d - float(taken) * 1000000.0
	# Equal ranks (mirror models of a symmetric grid) fall back to the slot index: Godot's sort_custom is unstable from 17
	# elements, the core's sort is stable (casualty.rs), so without the index a 20-model unit lost a different body (shootpos).
	var ranks := {}
	for i in alive:
		ranks[i] = float(rank.call(i))
	alive.sort_custom(func(a, b) -> bool: return ranks[a] < ranks[b] or (ranks[a] == ranks[b] and int(a) < int(b)))
	return alive


## `casualty_order` with the survivors' chain kept (GF/AoF v3.5.1 p.8 "keeping unit coherency in mind", p.7 the 1"
## chain + 9" spread). Greedy, one removal at a time: a wounded Tough body is still finished first (p.14 — no choice);
## otherwise the first body in the value order whose removal leaves the survivors (joined heroes included) coherent
## goes; when no removal can (the unit is already torn) the value order stands. "Coherent" allows the tape slack
## (MEASURING_SLACK_INCHES): the AI places bodies exactly on 1.000", so a 1.003" hair must not read as already torn
## (arena seed 2 replay: it switched the rule off and four casualties stranded the survivors). `max_picks` = how many leading picks
## the caller can use (the wounds to land; 1 for a Deadly pick), the tail keeps the value order.
## Measured 26.09.: 5 of 8 coherency violations after an AI move were casualty removal tearing the chain.
## Rust twin: `casualty::chain_casualty_order` (casualty.rs), pinned to this one by the shared fixture's `chains`
## (core/nml-core/tests/fixtures/casualty_order.json).
static func chain_casualty_order(unit: GameUnit, max_picks: int = -1) -> Array:
	var order: Array = casualty_order(unit)
	if order.size() <= 2:
		return order   # one body left is coherent whichever goes
	var host: GameUnit = unit
	if unit.get_attached_to() is GameUnit:
		host = unit.get_attached_to() as GameUnit   # a joined hero's losses are judged against the host's chain
	var group: Array[ModelInstance] = host.get_alive_models_with_attached()
	var table := CoherencyChecker.LinkTable.new(group, CoherencyChecker.MEASURING_SLACK_INCHES)
	if not table.valid:
		return order   # a node is gone (headless / mid-teardown) — nothing to measure
	var max_chain: float = CoherencyChecker.book_chain_in(host)
	var picks: int = order.size() if max_picks < 0 else mini(max_picks, order.size())
	var gone := {}
	var out: Array = []
	var todo: Array = order.duplicate()
	while out.size() < picks and not todo.is_empty():
		var at := 0
		var lead := unit.models[int(todo[0])] as ModelInstance
		if not (int(lead.wounds_max) > 1 and int(lead.wounds_current) < int(lead.wounds_max)):
			for k in range(todo.size()):
				var slot := group.find(unit.models[int(todo[k])])
				gone[slot] = true
				var keeps := table.coherent_without(gone, max_chain)
				gone.erase(slot)
				if keeps:
					at = k
					break
		out.append(int(todo[at]))
		gone[group.find(unit.models[int(todo[at])])] = true
		todo.remove_at(at)
	out.append_array(todo)
	return out


## Bug 25 (Takedown, GF v3.5.1 p.14): the ATTACKER's pick — the most valuable alive model in the
## target (hero-grade loadout > special weapon > elevated Tough). The exact inverse of casualty_order's
## defender-optimal ranking: highest rank first. -1 when the unit has no alive model. Attached heroes
## are their OWN units in this engine, so a Takedown that targets a joined hero picks it as that unit.
static func attacker_pick_model(unit: GameUnit) -> int:
	var order := casualty_order(unit)   # defender-optimal: cheapest → most valuable
	return int(order.back()) if not order.is_empty() else -1


## TC-023 (Takedown, GF v3.5.1 p.14: "may pick ANY model in the target unit") — the attacker's pick over
## the WHOLE joined chain: the host unit's models AND every attached hero's. A joined hero is its own
## GameUnit in this engine, so the models-only pick above could never name the rulebook's flagship victim
## (the Stealth hero inside a plain squad). A living attached hero outranks every host body by
## construction — the same hero-first tiering AiTargeting's Takedown overlay already applies to units —
## and INSIDE a unit the ranking stays casualty_order's inverse. Returns {"unit": GameUnit, "index": int},
## {} when nothing in the chain is alive.
static func attacker_pick_target(unit: GameUnit) -> Dictionary:
	if unit == null:
		return {}
	# NO hero-first preference: an 8-seed Schmiede A/B (td_hero_off vs td_hero_on, 27.07.) REJECTED
	# always-snipe-the-hero for the AI — 8 detectors worse (seized 90->86, congestion .372->.382,
	# zero-volley .197->.22, neutral 8->5 ...) against only held 16->19. The value ranking below is the
	# measured arm-A behaviour. The RULES rework stands regardless: whoever is picked is resolved as a
	# unit of [1] with their own to-hit, cover and Defense. A smarter EV-based hero-vs-host choice
	# would be NEW behaviour and needs its own A/B before it may replace this.
	var idx := attacker_pick_model(unit)
	return {} if idx < 0 else {"unit": unit, "index": idx}


## Apply `wounds` to ONE model index (Takedown "resolved as a unit of [1]"): the model soaks its Tough
## then dies; overflow does NOT spill to the unit (a unit of [1] has nowhere to spill). Returns the
## unspent wounds (always ≥ 0 for a single model — the caller discards Takedown overkill).
static func apply_wounds_to_model(unit: GameUnit, idx: int, wounds: int, on_changed: Callable, on_died: Callable) -> int:
	if idx < 0 or idx >= unit.models.size():
		return wounds
	var m: ModelInstance = unit.models[idx]
	if m == null or not m.is_alive:
		return wounds
	var remaining := wounds
	var died := false
	while remaining > 0 and m.is_alive:
		died = m.apply_damage(1)
		remaining -= 1
	if died and on_died.is_valid():
		on_died.call(m)
	elif on_changed.is_valid():
		on_changed.call(m)
	return remaining


## D17 (Q8, GF v3.5.1 p.13 Deadly + p.15 Tough) — where the NEXT Deadly wound lands: {"unit": GameUnit, "index": int,
## "forced": bool}, {} once nothing in the joined chain is alive. The unit's own models come first and a joined hero
## only when none of them is alive (p.15 "heroes must be assigned wounds last, even if already wounded"). Inside
## the unit `casualty_order` ranks the models: an already-wounded Tough model first, most wounds taken first
## ("continue to put wounds on the tough model with most wounds … until it is killed"), then the defender-optimal
## removal order. `forced` = that first model is a wounded Tough one — the wound MUST go there, nobody chooses;
## otherwise a FRESH model is about to be hit and the DEFENDER picks (a human clicks, the AI takes this order).
static func deadly_pick(unit: GameUnit) -> Dictionary:
	if unit == null:
		return {}
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	for member in chain:
		var gu := member as GameUnit
		if gu == null or gu.get_alive_count() <= 0:
			continue
		var idx := int(chain_casualty_order(gu, 1)[0])
		var m: ModelInstance = gu.models[idx]
		return {"unit": gu, "index": idx, "forced": int(m.wounds_max) > 1 and int(m.wounds_current) < int(m.wounds_max)}
	return {}


## ONE Deadly(X) wound on `victim` (p.13): X wounds capped at what the model has left — the excess is lost, no
## carry-over. Returns the wounds actually dealt.
static func apply_deadly_hit(victim: ModelInstance, deadly_x: int, on_changed: Callable, on_died: Callable) -> int:
	var absorb: int = mini(maxi(1, deadly_x), int(victim.wounds_current))
	var died := false
	for _d in range(absorb):
		died = victim.apply_damage(1)
	if died and on_died.is_valid():
		on_died.call(victim)
	elif on_changed.is_valid():
		on_changed.call(victim)
	return absorb


## Deadly(X) applied to game models (GF v3.5.1 p.13): each unsaved wound lands where `deadly_pick` says (the
## wounded Tough model first, then the defender-optimal order, a joined hero last), dealing X capped at that
## model — no carry-over. This is the AUTOMATIC allocation (the AI defender, batch runs, tests); a human
## defender's fresh hits are clicked in main._solo_land_deadly_wounds. Returns the wounds actually dealt (for
## the melee comparison + summary).
static func apply_deadly_wounds(unit: GameUnit, unsaved: int, deadly_x: int, on_changed: Callable, on_died: Callable) -> int:
	var dealt := 0
	for _w in range(maxi(0, unsaved)):
		var pick := deadly_pick(unit)
		if pick.is_empty():
			break   # everything in the joined chain is dead — the remaining Deadly wounds are wasted
		dealt += apply_deadly_hit((pick["unit"] as GameUnit).models[int(pick["index"])], deadly_x, on_changed, on_died)
	return dealt


static func apply_wounds_to_models(unit: GameUnit, wounds: int, on_changed: Callable, on_died: Callable) -> int:
	var remaining := wounds
	for i in chain_casualty_order(unit, wounds):
		if remaining <= 0:
			break
		var m: ModelInstance = unit.models[i]
		if m == null or not m.is_alive:
			continue
		var touched := false
		var died := false
		while remaining > 0 and m.is_alive:
			died = m.apply_damage(1)
			touched = true
			remaining -= 1
		if died and on_died.is_valid():
			on_died.call(m)
		elif touched and on_changed.is_valid():
			on_changed.call(m)
	return remaining


## #590 (GF v3.5.1 p.14): a joined hero counts as part of the unit — the unit's own (non-hero)
## models take wounds FIRST, the hero only once every one of them is a casualty. `target` is the
## host GameUnit the wound batch landed on (the automatic path already reads it this way, see
## _solo_apply_wounds); `picked` is the model's owning GameUnit the player just clicked. Pure/
## testable: the SAME predicate backs the interactive click gate and its regression tests, so the
## automatic and interactive paths can never legalise a different casualty order.
## Re-evaluate this on EVERY click (never cache it across the allocation prompt) — the host may be
## destroyed by an earlier click in the very same batch, at which point the hero becomes eligible
## immediately.
static func wound_pick_eligible(target: GameUnit, picked: GameUnit) -> bool:
	if target == null or picked == null or picked == target:
		return true   # the host's own models are always eligible
	if not target.has_method("get_attached_heroes") or not target.get_attached_heroes().has(picked):
		return true   # not an attached hero of this host — no host-before-hero restriction applies
	return target.get_alive_count() <= 0   # eligible only once every host model is a casualty


## What the P8 targeting mode does with one input event (pure, testable — the event→action resolution).
## The mode owns the MOUSE while active: LMB picks the hovered enemy, RMB/ESC cancels, motion tracks the
## live LOS line. There is no "is the pointer over UI?" parameter any more: main forwards these events
## from _unhandled_input, which runs AFTER the GUI, so a click an interactive HUD control owns has
## already been consumed and never reaches this router.
## REGRESSION GUARD (maintainer field-test bug): the original P8 wiring fed the handler only from
## _unhandled_key_input, which never receives mouse events in Godot 4 — the enemy click landed nowhere
## (object_manager defers the mouse while targeting). Mouse events MUST be first-class targeting input;
## main._unhandled_input forwards them through this router.
enum TargetingRoute { IGNORE, CANCEL, PICK, TRACK }


static func targeting_route(event: InputEvent) -> TargetingRoute:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and k.keycode == KEY_ESCAPE:
			return TargetingRoute.CANCEL
		return TargetingRoute.IGNORE
	if event is InputEventMouseMotion:
		return TargetingRoute.TRACK
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return TargetingRoute.IGNORE
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			return TargetingRoute.CANCEL
		if mb.button_index == MOUSE_BUTTON_LEFT:
			return TargetingRoute.PICK
	return TargetingRoute.IGNORE


## The AI-action presentation pacing (goal 003 game-feel): every AI action steps through
## ANNOUNCE (who acts on whom — highlights + banner hold) → EXECUTE (animated movement / dice thrown) →
## RESOLVE (event-gated: the tray's roll_finnished fires only after every die has been physically calm
## for its SETTLE_HOLD, plus a readable buffer here) → OUTCOME (the result summary holds on screen) →
## DONE. Pure + testable; main drives the awaits. Fast-forward scales the fixed holds down for veterans.
enum Pace { ANNOUNCE, EXECUTE, RESOLVE, OUTCOME, DONE }

const PACE_ANNOUNCE_S := 1.0            # attribution hold before anything happens
const PACE_OUTCOME_S := 1.8             # result summary hold after a combat resolves
const PACE_DICE_SETTLE_BUFFER_S := 0.6  # extra beat after the tray reports physical rest
const PACE_MOVE_SPEED_M_S := 0.20       # animated model speed (~8"/s — readable, not sluggish)
const PACE_SNAP_MAX_IN := 1.0           # sub-inch repositioning snaps into place instead of gliding
const PACE_TRAIL_FADE_S := 2.0          # movement trail ribbons fade out over this long
const PACE_FAST_SCALE := 0.15           # fast-forward multiplier on every fixed hold
## Activation-choreography attention beat (maintainer's explicit staging, field-test finding 7): the fixed
## pause held between each stage of an AI activation — camera focus → (beat) → movement corridors appear →
## (beat) → models glide → (beat) → attacks/abilities resolve. Fast-AI compresses it by PACE_FAST_SCALE
## like every other fixed hold, and it is fully skipped when a pace is 0 (auto-tail stays responsive).
const PACE_ATTENTION_S := 2.0


static func pace_next(phase: int) -> Pace:
	match phase:
		Pace.ANNOUNCE: return Pace.EXECUTE
		Pace.EXECUTE: return Pace.RESOLVE
		Pace.RESOLVE: return Pace.OUTCOME
		_: return Pace.DONE


## The FIXED hold of a phase in seconds (0 for the event-gated phases — EXECUTE ends when the animation
## or dice throw ends, RESOLVE when the tray settles; their buffers/durations come from their own events).
static func pace_seconds(phase: int, fast: bool) -> float:
	var base := 0.0
	match phase:
		Pace.ANNOUNCE: base = PACE_ANNOUNCE_S
		Pace.OUTCOME: base = PACE_OUTCOME_S
		Pace.RESOLVE: base = PACE_DICE_SETTLE_BUFFER_S
		_: base = 0.0
	return base * (PACE_FAST_SCALE if fast else 1.0)


## The activation-choreography attention beat in seconds (PACE_ATTENTION_S), Fast-AI-compressed by
## PACE_FAST_SCALE — the named 2s pause the maintainer asked for between focus → corridors → glide →
## attacks. Static + pure so the staging is unit-testable and the Fast-AI compression is provable.
static func pace_attention_seconds(fast: bool) -> float:
	return PACE_ATTENTION_S * (PACE_FAST_SCALE if fast else 1.0)


## Sub-inch kite steps SNAP into place instead of glide-animating (NML-224, visual only —
## the decision logic is untouched): true when even the LONGEST model arc of the move stays
## under PACE_SNAP_MAX_IN. Callers whose moves must stay visibly animated regardless of
## distance — pile-in and consolidation, where a teleport read as "nothing happened"
## (NML-208) — pass allow_snap=false. Static + pure so the threshold is unit-testable.
static func should_snap_move(longest_arc_m: float, allow_snap: bool) -> bool:
	return allow_snap and longest_arc_m < PACE_SNAP_MAX_IN * INCHES_TO_METERS


## The per-model ROUTE-START positions from a published last_move_paths list (each entry {model, path,
## radius_m}; path[0] is the model's staging position). Field-test finding 2: the model NODES must be
## returned to these START positions BEFORE the camera-focus + announce beat + corridor display, so the
## planned path is shown with the models still at their start — the END STATE must never leak first. The
## logical/broadcast state is already final (the controller applied + synced it); this drives only the
## local visual replay. Pure: returns one Vector3 per input path (skips paths shorter than 2 points).
static func presentation_start_positions(move_paths: Array) -> Array:
	var out: Array = []
	for entry in move_paths:
		var path: Array = (entry as Dictionary).get("path", [])
		if path.size() >= 2:
			out.append(path[0])
	return out


## OPR objective control at ROUND END (Solo & Co-Op v3.5.0 p.6): a marker
## is seized by the ONE player with a non-Shaken unit model within 3"; models of two (or more) players within
## 3" contest it → neutral (0); nobody near → the owner PERSISTS. Shaken units can neither seize nor contest.
## Pure + deterministic (goal 003 P2 — the auto-seize the manual radial pick can still override).
##   unit_infos : Array of {player: int, shaken: bool, positions: Array[Vector3] (alive models, metres)}
##   objectives : Array[Vector3] marker world positions
##   owners     : Array[int] current owner player ids (0 = neutral), same length as objectives
## Returns {"owners": Array[int], "changes": Array of {index: int, owner: int}} (changes only where the
## owner actually flipped — the caller logs + broadcasts exactly those).
static func objective_info_in_range(info: Dictionary, objective: Vector3) -> bool:
	var radii: Array = info.get("radii", [])
	var positions: Array = info.get("positions", [])
	for pi in range(positions.size()):
		var radius_in: float = (float(radii[pi]) / 0.0254) if pi < radii.size() else 0.0
		if MoveIntent.distance_inches(positions[pi], objective) - radius_in <= OBJECTIVE_CONTROL_IN + 0.001:
			return true
	return false


## The nearest base-edge gap in inches, same measure as objective_info_in_range's ring test — the
## live-table twin of BattleSim.control_gap_in, for the carry step's "nearest eligible unit" pick.
static func objective_gap_in(info: Dictionary, objective: Vector3) -> float:
	var radii: Array = info.get("radii", [])
	var positions: Array = info.get("positions", [])
	var best := INF
	for pi in range(positions.size()):
		var radius_in: float = (float(radii[pi]) / 0.0254) if pi < radii.size() else 0.0
		best = minf(best, MoveIntent.distance_inches(positions[pi], objective) - radius_in)
	return best


## NML-1010 wave C step C2 — the live-table twin of BattleSim.apply_carry_step: a `carry` marker
## just seized (owners[i] in (1,2)) and not yet carried is picked up by the seizing side's nearest
## eligible unit (not shaken, not ambush-locked, not aircraft); ties go to whichever `unit_infos`
## lists first. Mutates `markers` in place and returns one event per pickup for the caller to log
## and hide the overlay token.
static func carry_step(unit_infos: Array, objectives: Array, owners: Array, markers: Array) -> Array:
	var events: Array = []
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		if not bool(mk.get("carry", false)) or not String(mk.get("carried_by", "")).is_empty():
			continue
		if i >= owners.size() or i >= objectives.size():
			continue
		var side := int(owners[i])
		if side != 1 and side != 2:
			continue
		if bool(mk.get("attacker_only", false)) and side != int(mission_roles.get("attacker", 0)):
			continue   # D14.5d: Rescue — only an attacking unit picks the relic up
		var op: Vector3 = objectives[i]
		var best_id := ""
		var best_name := ""
		var best_gap := INF
		for info in unit_infos:
			var d := info as Dictionary
			if int(d.get("player", 0)) != side:
				continue
			if bool(d.get("shaken", false)) or bool(d.get("ambush_locked", false)) or bool(d.get("aircraft", false)):
				continue
			var gap := objective_gap_in(d, op)
			if gap < best_gap:
				best_gap = gap
				best_id = String(d.get("unit_id", ""))
				best_name = String(d.get("name", ""))
		if not best_id.is_empty():
			mk["carried_by"] = best_id
			events.append({"index": i, "unit_id": best_id, "name": best_name})
	return events


## D12a (R9a, AI defender): the relic is the marker FARTHEST from every table edge, the trap the
## NEAREST one (first index on a tie); the rest stay plain. `points_in` = marker spots in table inches.
static func secret_assign(points_in: Array, table_w_in: float, table_d_in: float) -> Array:
	var out: Array = []
	var best := -INF
	var worst := INF
	var relic := -1
	var trap := -1
	for i in range(points_in.size()):
		out.append("")
		var p: Vector2 = points_in[i]
		var gap := minf(table_w_in / 2.0 - absf(p.x), table_d_in / 2.0 - absf(p.y))
		if gap > best:
			best = gap
			relic = i
		if gap < worst:
			worst = gap
			trap = i
	if relic >= 0:
		out[relic] = "relic"
	if trap >= 0 and trap != relic:
		out[trap] = "trap"
	return out


## D12a: the round-end reveal. A secret marker the ATTACKER now holds is turned up by its nearest
## eligible unit: the relic stays (carry_step picks it up next), a trap or a plain marker is removed
## (`destroyed`, owner zeroed). Returns [{index, secret, unit_id, name}] in marker order.
static func secret_reveal_step(unit_infos: Array, objectives: Array, owners: Array, markers: Array,
		attacker: int) -> Array:
	var events: Array = []
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		if not mk.has("secret") or bool(mk.get("revealed", false)) or bool(mk.get("destroyed", false)):
			continue
		if i >= owners.size() or i >= objectives.size() or int(owners[i]) != attacker:
			continue
		var best: Dictionary = {}
		var best_gap := INF
		for info in unit_infos:
			var d := info as Dictionary
			if int(d.get("player", 0)) != attacker or bool(d.get("shaken", false)) \
					or bool(d.get("ambush_locked", false)) or bool(d.get("aircraft", false)):
				continue
			var gap := objective_gap_in(d, objectives[i])
			if gap < best_gap:
				best_gap = gap
				best = d
		if best.is_empty():
			continue
		mk["revealed"] = true
		if String(mk["secret"]) != "relic":
			mk["destroyed"] = true
			owners[i] = 0
		events.append({"index": i, "secret": String(mk["secret"]), "unit_id": String(best.get("unit_id", "")),
			"name": String(best.get("name", ""))})
	return events


## `drop_in` inches (default one) past the carrier's first base edge, toward the nearest opposing model.
## The first model stays available after destruction, when get_alive_models() is empty.
static func drop_point(carrier: GameUnit, opponent_units: Array, drop_in := 1.0) -> Vector3:
	if carrier == null or carrier.models.is_empty():
		return Vector3.ZERO
	var first := carrier.models[0] as ModelInstance
	if first == null or first.node == null:
		return Vector3.ZERO
	var centre: Vector3 = first.node.global_position
	var closest := INF
	var direction := Vector3.RIGHT
	for opponent in opponent_units:
		var enemy := opponent as GameUnit
		if enemy == null:
			continue
		for model in enemy.get_alive_models():
			var target := model as ModelInstance
			if target.node == null:
				continue
			var delta: Vector3 = target.node.global_position - centre
			delta.y = 0.0
			if delta.length_squared() < closest and delta.length_squared() > 0.000001:
				closest = delta.length_squared()
				direction = delta.normalized()
	return centre + direction * (model_base_radius_m(first) + drop_in * 0.0254)


static func seize_objectives(unit_infos: Array, objectives: Array, owners: Array,
		markers: Array = []) -> Dictionary:
	var new_owners: Array = []
	var changes: Array = []
	for i in range(objectives.size()):
		var current: int = int(owners[i]) if i < owners.size() else 0
		var near_players := {}
		# NML-1010 wave C, R1a — the live twin of BattleSim.playout_seize :358-371: a CARRIED
		# marker is held by the carrier's side while the carrier is alive and unshaken. Its overlay
		# spot is only where it was picked up, so the ring test is skipped for it.
		var carrier := _live_carrier(unit_infos, markers, i)
		if not carrier.is_empty():
			near_players[int(carrier.get("player", 0))] = true
		for info in (unit_infos if carrier.is_empty() else []):
			var d := info as Dictionary
			if bool(d.get("shaken", false)):
				continue   # Shaken units can neither seize nor contest
			if bool(d.get("ambush_locked", false)):
				continue   # arrived from Ambush THIS round → can't seize or contest (GF/AoF v3.5.1 p.13)
			if bool(d.get("aircraft", false)):
				continue   # an Aircraft can never seize or contest objectives (GF v3.5.1, system-scoped flag)
			var pid: int = int(d.get("player", 0))
			if near_players.has(pid):
				continue
			# BASE-EDGE measure (bug 11); the round-end log uses this same predicate to identify
			# nearby Ambush arrivals that were excluded from this verdict.
			if objective_info_in_range(d, objectives[i]):
				near_players[pid] = true
		var next: int = current
		if near_players.size() == 1:
			next = int(near_players.keys()[0])   # seized (or held) by the only side near
		elif near_players.size() > 1:
			next = 0                             # contested → neutral
		# nobody near → owner persists
		new_owners.append(next)
		if next != current:
			changes.append({"index": i, "owner": next})
	return {"owners": new_owners, "changes": changes}


## The live info of the unit carrying marker `i` while it can still hold it (listed = alive, not
## shaken); {} for an uncarried marker or a carrier that can no longer hold it.
static func _live_carrier(unit_infos: Array, markers: Array, i: int) -> Dictionary:
	if i >= markers.size() or not bool((markers[i] as Dictionary).get("carry", false)):
		return {}
	var key := String((markers[i] as Dictionary).get("carried_by", ""))
	for info in unit_infos:
		var d := info as Dictionary
		if not key.is_empty() and String(d.get("unit_id", "")) == key and not bool(d.get("shaken", false)):
			return d
	return {}


## The epoch's strike reach across, in inches: 3" for rules 3.6 records (EPOCH_73_V36), 2" before. Every
## strike count reads it (twin of combat::melee_reach_in); MELEE_ENGAGE_IN (charge contact) is separate.
static func melee_reach_in() -> float:
	return MELEE_REACH_IN_V36 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else MELEE_REACH_IN


## The epoch's strike reach up or down, in inches: 3" for rules 3.6 records (EPOCH_73_V36), 4" before.
static func melee_vertical_in() -> float:
	return MELEE_VERTICAL_IN_V36 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else MELEE_VERTICAL_IN


## True when two world Y coordinates (metres) are within the epoch's vertical melee reach (melee_vertical_in).
## Static/pure so both layers (and their tests) share one truth.
static func within_melee_height(y_a_m: float, y_b_m: float) -> bool:
	return absf(y_a_m - y_b_m) <= melee_vertical_in() * INCHES_TO_METERS


## OPR "Who Can Strike" — BASE-EDGE measure (field-test round 7, finding 3): count `member`'s alive models
## whose base EDGE is within 2" (MELEE_REACH_IN) and 4" vertically (MELEE_VERTICAL_IN, GF p.9) of ANY
## enemy base edge, via the shared SeparationChecker shapes. The official rule measures model-to-model
## distance — which OPR takes base to base — so the old centre-to-centre test with a fixed 1" contact
## allowance (striking_models, kept for the sim) excluded any BIG base from its own melee: a walker/vehicle
## base-touching its target had its centre >3" from the enemy's and rolled NOTHING while the small-based
## defender still struck back (the maintainer's one-sided charge).
## Models without a buildable shape fall back to the centre measure with their default radius folded in.
func striking_models_for(member: GameUnit, enemy: GameUnit) -> int:
	if member == null or enemy == null:
		return 0
	var enemy_shapes: Array = []
	var enemy_ys: Array = []
	for em in _moving_models(enemy):
		var es := SeparationChecker.shape_for_model(em as ModelInstance)
		if es != null:
			enemy_shapes.append(es)
			enemy_ys.append((em as ModelInstance).node.global_position.y)
	if enemy_shapes.is_empty():
		return striking_models(alive_positions(member), alive_positions(enemy))
	var n := 0
	for m in member.get_alive_models():
		var shape := SeparationChecker.shape_for_model(m as ModelInstance)
		if shape == null:
			continue
		var my: float = (m as ModelInstance).node.global_position.y
		for i in range(enemy_shapes.size()):
			if not within_melee_height(my, enemy_ys[i]):
				continue
			if SeparationChecker.edge_distance(shape, enemy_shapes[i]) <= melee_reach_in():
				n += 1
				break
	return n


## OPR "Who Can Strike" (GF Advanced Rules v3.5.1 p.9): count the striker's
## alive models within 2" (base contact folded in) of ANY enemy model. World positions in METRES. Falls back
## to the whole living set when either side has no positions (a focused test). The REAL-GAME path uses the
## base-edge striking_models_for above (round 7, finding 3); this centre-space form remains for the sim and
## for tests without scene shapes.
static func striking_models(striker_positions: Array, enemy_positions: Array) -> int:
	if striker_positions.is_empty() or enemy_positions.is_empty():
		return striker_positions.size()
	var reach := (BASE_CONTACT_IN + melee_reach_in()) * INCHES_TO_METERS
	var reach2 := reach * reach
	var n := 0
	for s in striker_positions:
		var sv := s as Vector3
		var sp := Vector2(sv.x, sv.z)
		for e in enemy_positions:
			var ev := e as Vector3
			if not within_melee_height(sv.y, ev.y):
				continue
			if sp.distance_squared_to(Vector2(ev.x, ev.z)) <= reach2:
				n += 1
				break
	return n


# === Albtraum v2 — overkill ledger (claims of expected wounds per round) ===

## Reset at every round start (main._solo_round_start) — claims never outlive the round they were made in.
func reset_round_claims() -> void:
	_round_claims.clear()
	_marker_runners.clear()
	_sidestep_budget = SIDESTEP_BUDGET_PER_ROUND


## A compact, EXACT signature of the pure planner inputs (Task 16 cache key). Positions/deltas are
## quantised to 0.1mm — finer than any meaningful board change, so float-identical snapshots collide
## and genuinely-different states do not. Only the opts fields the planner reads enter the key.
func _plan_signature(mpos: Array, mdelta: Vector2, walls_in: Array, grid: Dictionary,
		allow_contact: bool, board_in: float, opts: Dictionary) -> String:
	var parts: PackedStringArray = []
	parts.append("d%d,%d" % [roundi(mdelta.x * 10000.0), roundi(mdelta.y * 10000.0)])
	parts.append("c%d" % (1 if allow_contact else 0))
	parts.append("b%d" % roundi(board_in * 100.0))
	for p in mpos:
		parts.append("%d,%d" % [roundi((p as Vector2).x * 10000.0), roundi((p as Vector2).y * 10000.0)])
	parts.append("|w%d" % walls_in.size())
	parts.append("g%d" % grid.size())
	# The grid + zones + radii + forbid cells fully determine the route; hash their content cheaply.
	parts.append("h%d" % hash(grid))
	if opts.has("zones"):
		parts.append("z%d" % hash(opts["zones"]))
	if opts.has("radii"):
		parts.append("r%d" % hash(opts["radii"]))
	if opts.has("avoid_cells"):
		parts.append("a%d" % hash(opts["avoid_cells"]))
	if opts.has("forbid_cells"):
		parts.append("f%d" % hash(opts["forbid_cells"]))
	if opts.has("charge_goal"):
		var cg: Vector2 = opts["charge_goal"]
		parts.append("cg%d,%d" % [roundi(cg.x * 10000.0), roundi(cg.y * 10000.0)])
	if opts.has("charge_allowance"):
		parts.append("ca%d" % roundi(float(opts["charge_allowance"]) * 100.0))
	return "/".join(parts)


## Store a computed plan under its signature, drop-oldest past the cap (bounded memory).
func _plan_cache_store(key: String, planned: Array, trails: Array, flow_order: Array) -> void:
	if _plan_cache.has(key):
		return
	_plan_cache[key] = {"planned": planned.duplicate(true), "trails": trails.duplicate(true),
		"flow_order": (flow_order as Array).duplicate()}
	_plan_cache_order.append(key)
	if _plan_cache_order.size() > PLAN_CACHE_CAP:
		var oldest: String = _plan_cache_order.pop_front()
		_plan_cache.erase(oldest)


## Expected wounds already committed against `target` by this round's earlier activations.
func claimed_on(target: GameUnit) -> float:
	return float(_round_claims.get(target.get_instance_id(), 0.0))


## The wound pool `target` can still absorb ON EXPECTATION: remaining wounds of every live member
## (incl. attached heroes) minus the round's claims. ≤ 0 means "already dead on expectation".
func remaining_pool(target: GameUnit) -> float:
	var pool := 0.0
	var members: Array = [target]
	if target.has_method("get_attached_heroes"):
		members = members + target.get_attached_heroes()
	for mem in members:
		for m in (mem as GameUnit).get_alive_models():
			pool += float((m as ModelInstance).wounds_current)
	return pool - claimed_on(target)


## Book `ev` expected wounds against `target` (called once per COMMITTED attack plan, never from
## lookahead scoring — the lookahead only reads).
func claim_expected(target: GameUnit, ev: float) -> void:
	if target == null or ev <= 0.0:
		return
	var key := target.get_instance_id()
	_round_claims[key] = float(_round_claims.get(key, 0.0)) + ev


## Quantised-position key for the runner ledger (markers have no stable index at this layer).
static func _runner_key(pos: Vector3) -> String:
	return "%d_%d" % [roundi(pos.x * 100.0), roundi(pos.z * 100.0)]


## Runners already routed to the marker at `pos` this round.
func runners_on(pos: Vector3) -> int:
	return int(_marker_runners.get(_runner_key(pos), 0))


## Book one objective-bound unit onto the marker at `pos` (called at plan commit, like claim_expected).
func claim_marker(pos: Vector3) -> void:
	var key := _runner_key(pos)
	_marker_runners[key] = int(_marker_runners.get(key, 0)) + 1


## AUDIT/DEV probe (coherency batch): is `unit`'s CURRENT on-table configuration in coherency?
## Read by the arena's per-activation dump so ladders can count violations (target: zero).
func unit_coherent_now(unit: GameUnit) -> bool:
	var ms := _moving_models(unit)
	if ms.size() <= 1:
		return true
	var max_chain: float = CoherencyChecker.book_chain_in(unit)
	return _config_coherent_world(ms, _positions_of(ms), max_chain)


# === Geometry helpers (pure where possible) ===

func unit_centre(unit: GameUnit) -> Vector3:
	var pts := alive_positions(unit)
	# An attached hero can be the unit's sole survivor — the unit's OWN model list is then empty
	# and the anchor would collapse onto the removed models' spot (field-test Bug 14: the targeting
	# line/rings swung to the dead part). The live centre is the surviving members' centre.
	if pts.is_empty() and unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			pts += alive_positions(h as GameUnit)
	return MoveIntent.anchor_of(pts)


## Nearest base-to-base pair between ANY alive model of `a` (incl. attached heroes) and ANY of `b`, via
## the shared SeparationChecker shapes. `honor_height_reach` applies GF p.9's 4" vertical melee reach
## (false is used only to phrase a height-blocked refusal — see nearest_melee_gap_in below). Returns
## {"gap_in": edge gap or INF, "height_in": that pair's vertical separation in inches}. `start_xz` (network id ->
## world XZ, FAB-B4) measures a model of `a` from where it stood before a hand drag: same shape, moved centre.
func nearest_melee_pair_info(a: GameUnit, b: GameUnit, honor_height_reach: bool, start_xz: Dictionary = {}) -> Dictionary:
	var a_models := _moving_models(a)
	var b_models := _moving_models(b)
	var out := {"gap_in": INF, "height_in": 0.0}
	if a_models.is_empty() or b_models.is_empty():
		return out
	for am in a_models:
		var ashape := SeparationChecker.shape_for_model(am as ModelInstance)
		if ashape == null:
			continue
		var was: Variant = start_xz.get(int((am as ModelInstance).node.get_meta("network_id", 0)))
		if was != null:
			ashape.center = was
		var ay: float = (am as ModelInstance).node.global_position.y
		for bm in b_models:
			var bshape := SeparationChecker.shape_for_model(bm as ModelInstance)
			if bshape == null:
				continue
			var by: float = (bm as ModelInstance).node.global_position.y
			if honor_height_reach and not within_melee_height(ay, by):
				continue
			var gap := SeparationChecker.edge_distance(ashape, bshape)
			if gap < out["gap_in"]:
				out["gap_in"] = gap
				out["height_in"] = absf(ay - by) / INCHES_TO_METERS
	return out


## Smallest base-to-base EDGE gap (inches) between ANY alive model of `a` (incl. attached heroes) and ANY
## of `b`, honoring GF p.9's 4" vertical melee reach — the TRUE melee-contact measure via the shared
## SeparationChecker shapes, replacing the coarse unit-centre distance that missed base contact for
## wide/multi-model units (field-test finding 5: the player could not attack an enemy his models were
## touching). 0 = touching/overlapping; INF when either side has no live models, or no pair is in reach.
func nearest_melee_gap_in(a: GameUnit, b: GameUnit) -> float:
	return nearest_melee_pair_info(a, b, true)["gap_in"]


## D-GATE6 (rules 3.6): the distance a charge is measured from — before any model moves, closest model to
## closest model, base edge to base edge (the core's `modifier_distance_in`, no height filter). Below
## EPOCH_73_V36 the intent's unit-centre distance `centre_in` stands; a pair with no live shapes keeps it too.
func charge_from_in(unit: GameUnit, target: GameUnit, centre_in: float, start_xz: Dictionary = {}) -> float:
	if target == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return centre_in
	var gap: float = nearest_melee_pair_info(unit, target, false, start_xz)["gap_in"]
	return gap if gap != INF else centre_in


## AI-G4 (rules 3.6, Shooting): a model fires when its weapon reaches a MODEL of the target, so the AI's reach
## test measures the nearest model pair, base edge to base edge — the same pair as charge_from_in, which keeps
## the unit-centre `centre_in` below EPOCH_73_V36. The per-weapon range checks at the volley stay as they are.
func shoot_reach_gap_in(unit: GameUnit, target: GameUnit, centre_in: float) -> float:
	return charge_from_in(unit, target, centre_in)


## Rules-must-log: when ONLY the nearest-model reading puts `target` in reach (the unit centres are farther
## apart than `reach_in`), the battle log names the book rule. Below EPOCH_73_V36 the two readings coincide.
func _note_nearest_model_reach(report: Dictionary, unit: GameUnit, target: GameUnit, reach_in: float) -> void:
	var centre := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target))
	if centre <= reach_in:
		return
	_rule_note(report, "%s: Shooting — range is measured to the nearest model of %s (%.1f\" away, %.1f\" between the unit centres)" % [
		unit.get_name(), target.get_name(), shoot_reach_gap_in(unit, target, centre), centre], true)   # explains an otherwise-impossible shot — travels


## The nearest charger-model / enemy-model pair, as the base-to-base gap (inches) to close and the world
## table-plane direction (normalised Vector2 x,z) from the charger's nearest model toward the enemy's. Uses
## the shared SeparationChecker shapes — the ONE base-contact truth behind both the charge move (finding 3)
## and the snap. gap == INF / dir == ZERO when either side has no live shapes (degenerate).
func nearest_charge_vector(charger: GameUnit, target: GameUnit) -> Dictionary:
	var best_gap := INF
	var best_dir := Vector2.ZERO
	var enemy_shapes: Array = []
	for em in _moving_models(target):
		var es := SeparationChecker.shape_for_model(em as ModelInstance)
		if es != null:
			enemy_shapes.append(es)
	for cm in _moving_models(charger):
		var cs := SeparationChecker.shape_for_model(cm as ModelInstance)
		if cs == null:
			continue
		for es in enemy_shapes:
			var gap: float = SeparationChecker.edge_distance(cs, es)
			if gap < best_gap:
				best_gap = gap
				best_dir = ((es as SeparationChecker.BaseShape).center - (cs as SeparationChecker.BaseShape).center)
	if best_dir.length() < 0.00001:
		return {"gap": best_gap, "dir": Vector2.ZERO}
	return {"gap": best_gap, "dir": best_dir.normalized()}


## Charge the unit into base contact (field-test finding 3 + charge-reach fix): the former "move toward the
## enemy centre, capped at the band" closed the CENTRE gap but left the nearest bases short. Measure the REAL
## base-to-base gap and the nearest-pair direction, AIM the nearest models at exact base contact (goal =
## contact point along that line), and grant the move the FULL charge band as its arc budget — NOT the tight
## straight-line gap. The old code used `travel` (gap + a hair) as both the aim AND the arc budget, so any
## DETOUR around an obstacle / other unit / a large enemy base (arc > straight gap) starved the charge and it
## fell 1–5" short (worse for large bases: bigger detours). With the full band as the arc allowance the route
## bends around and still closes to contact; the target's body-only planner zone clamps the stop AT contact,
## never through (GF/AoF v3.5.1 p.8), and the contact-aimed slot stops a straight charge from overrunning.
## Difficult terrain on the forced path still caps the whole move at 6" (p.11). Returns the Dangerous count.
func _charge_move(unit: GameUnit, target: GameUnit, band_in: float) -> int:
	var nv := nearest_charge_vector(unit, target)
	var gap: float = float(nv.get("gap", INF))
	var dir: Vector2 = nv.get("dir", Vector2.ZERO)
	if gap == INF or dir == Vector2.ZERO:
		return _move_toward(unit, unit_centre(target), band_in, true, target)   # degenerate → old aim
	# AIM the nearest model at the target's contact boundary (gap closed), NOT 0.25" inside it: a slot INSIDE
	# the target's body-only zone is an unreachable Theta* goal, so the router returned a straight line and the
	# model STALLED at the first obstacle instead of bending around it (the detour never happened). Aimed at
	# the boundary the goal is reachable, the route bends around obstacles, and the model lands at contact; any
	# sub-epsilon residual is closed by the melee snap (snap_charge, within MELEE_ENGAGE_IN). Capped at the band.
	var travel := minf(band_in, gap)
	var centre := unit_centre(unit)
	var goal := centre + Vector3(dir.x, 0.0, dir.y) * (travel * INCHES_TO_METERS)
	return _move_toward(unit, goal, band_in, true, target)


## #183 declaration probe. A deterministic charge is available only when the same
## corridor and final-placement constraints used by _execute_move leave enough of
## the granted band to reach base contact. The result also carries the measured
## values used by the caller's rejection record.
##
## This facade is observationally pure. The planner's dry-run mode bypasses its
## cache, recorder, profiler and presentation writes; placement-only scratch state
## is restored after the calculation. Models, RNG, decisions and network state are
## never written.
func charge_path_probe(unit: GameUnit, target: GameUnit, band_in: float) -> Dictionary:
	var gate_before := _gate_clamped_models.duplicate(true)
	var notes_before := board_clamp_notes.duplicate()
	var walls_before := _rest_walls_cache.duplicate(true)
	var walls_frame_before := _rest_walls_frame
	var core_warn_before := _core_move_warned
	var core_checks_before := _core_move_checks
	var core_diffs_before := _core_move_diffs
	var result := _charge_path_probe_impl(unit, target, band_in)
	_gate_clamped_models = gate_before
	board_clamp_notes = notes_before
	_rest_walls_cache = walls_before
	_rest_walls_frame = walls_frame_before
	_core_move_warned = core_warn_before
	_core_move_checks = core_checks_before
	_core_move_diffs = core_diffs_before
	return result


static func charge_snap_fits_unit_budget(residual_in: float, longest_arc_in: float,
		band_in: float) -> bool:
	return charge_snap_failed_clauses(residual_in, longest_arc_in, band_in).is_empty()


## The three clauses of charge_snap_fits_unit_budget, by name, for the ones that fail
## (empty = fits). A rejected declaration logs this so the record says WHY.
static func charge_snap_failed_clauses(residual_in: float, longest_arc_in: float,
		band_in: float) -> PackedStringArray:
	var remaining_in := maxf(0.0, band_in - longest_arc_in)
	var failed := PackedStringArray()
	if longest_arc_in > band_in + SeparationChecker.BASE_CONTACT_EPSILON_INCHES:
		failed.append("arc_over_band")
	if residual_in > MELEE_ENGAGE_IN:
		failed.append("residual_over_engage")
	if residual_in > remaining_in + SeparationChecker.BASE_CONTACT_EPSILON_INCHES:
		failed.append("residual_over_remaining")
	return failed


## #183 EPOCH_77_CHARGE_CAP (GF 3.6 p.9 "Charging MODELS must move by up to 12\""): the model that closes the charge —
## among models whose own trail fits the band, within the engage ring, and whose OWN leftover covers its residual, the
## one with the smallest residual; -1 when none. Shared by the declaration probe and the snap (core twin `snap_pick`).
static func charge_snap_pick(residuals_in: Array, arcs_in: Array, band_in: float) -> int:
	var eps := SeparationChecker.BASE_CONTACT_EPSILON_INCHES
	var best := -1
	for i in range(mini(residuals_in.size(), arcs_in.size())):
		var res := float(residuals_in[i])
		var arc := float(arcs_in[i])
		if arc <= band_in + eps and res <= MELEE_ENGAGE_IN and res <= maxf(0.0, band_in - arc) + eps \
				and (best < 0 or res < float(residuals_in[best])):
			best = i
	return best


func _charge_path_probe_impl(unit: GameUnit, target: GameUnit, band_in: float) -> Dictionary:
	var nearest := nearest_charge_vector(unit, target)
	var gap_in: float = float(nearest.get("gap", INF))
	var direction: Vector2 = nearest.get("dir", Vector2.ZERO)
	var result := {
		"reachable": true,
		"gap_in": gap_in,
		"band_in": band_in,
		"effective_band_in": band_in,
		"direction": direction,
		"reason": "",
	}
	if gap_in == INF or direction == Vector2.ZERO:
		return result
	var models := _moving_models(unit)
	var positions := _positions_of(models)
	if positions.is_empty():
		return result

	var flying: bool = unit.has_special_rule("Flying")
	var ignores_difficult: bool = flying or unit.has_special_rule("Strider")
	var own_radius_m := _move_base_radius_m(models)
	var travel_in := minf(band_in, gap_in)
	var centre := unit_centre(unit)
	var goal := _clamp_to_bounds(centre
		+ Vector3(direction.x, 0.0, direction.y) * (travel_in * INCHES_TO_METERS))
	var avoid_difficult := not ignores_difficult \
		and not _targets_in_difficult(positions, goal, band_in, own_radius_m)
	var avoid_dangerous := not flying \
		and not _targets_in_dangerous(positions, goal, band_in, own_radius_m)
	var trails: Array = []
	var planned := _plan_move(unit, models, positions, goal, band_in, true,
		avoid_difficult, avoid_dangerous, trails, target, true)

	var radii_m: Array = []
	for model in models:
		radii_m.append(model_base_radius_m(model as ModelInstance))
	var effective_band := band_in
	# EPOCH_27_TERRAIN_DEBUFF: the charge runs the same p.11 cap a carried Difficult
	# Terrain rule earns as the crossing trigger does (the core's charge_move shares the cap).
	if not ignores_difficult and (_trails_cross_difficult(trails, radii_m)
			or (AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_27_TERRAIN_DEBUFF
				and _chain_has_special_rule(unit, "Difficult Terrain"))):
		effective_band = minf(band_in, DIFFICULT_MOVE_CAP_IN)
		trails = []
		planned = _plan_move(unit, models, positions, goal, effective_band, true,
			false, avoid_dangerous, trails, target, true)
	result["effective_band_in"] = effective_band

	# Match _execute_move's p.7 distance trim (climb priced, p.11) before the hard placement gate.
	var budget_m := effective_band * INCHES_TO_METERS
	var ledges_w: Array = _ledges_world(unit) if climb_cost_on() else []   # empty: the flat trim of epoch 73
	for i in range(mini(trails.size(), planned.size())):
		var trail := trails[i] as Array
		if _priced_len_m(trail, ledges_w) > budget_m + 0.0005:
			var trimmed := MovementPlanner.trim_polyline_priced(trail, budget_m, ledges_w, INCHES_TO_METERS)
			trails[i] = trimmed
			if not trimmed.is_empty():
				var endpoint := trimmed.back() as Vector3
				planned[i] = Vector3(endpoint.x, (planned[i] as Vector3).y, endpoint.z)
	var finalized := planned
	var charge_cut := false
	if not _is_regiment(unit):
		finalized = _finalize_placement(unit, models, positions, planned, true, target)
		for i in range(mini(trails.size(), finalized.size())):
			var kept := _retrace_wall_true(unit, trails[i] as Array, positions[i] as Vector3, finalized[i] as Vector3,
				model_base_radius_m(models[i] as ModelInstance))
			if charge_cap_on():   # #183: the SAME arc cap the execution applies
				kept = _charge_arc_cap(unit, trails[i], positions[i], planned[i], finalized[i], kept,
					model_base_radius_m(models[i] as ModelInstance),
					_charge_band_in(trails[i], float(radii_m[i]), effective_band, ignores_difficult), ledges_w)
				charge_cut = charge_cut or bool(kept[3])
			trails[i] = kept[0]
			finalized[i] = kept[1]

	var target_shapes: Array = []
	for target_model in _moving_models(target):
		var target_shape := SeparationChecker.shape_for_model(target_model as ModelInstance)
		if target_shape != null:
			target_shapes.append(target_shape)
	if target_shapes.is_empty():
		return result

	# snap_charge spends from last_move_remaining_in(), which is based on the
	# LONGEST route in the formation, not the route of the model that will make
	# contact. Mirror that shared unit budget here or a trailing model can consume
	# the snap allowance after the nearest model appeared able to finish.
	var longest_arc_in := 0.0
	for trail in trails:
		longest_arc_in = maxf(longest_arc_in,
			MovementPlanner.polyline_length(trail as Array) / INCHES_TO_METERS)
	var remaining_in := maxf(0.0, effective_band - longest_arc_in)
	result["arc_in"] = longest_arc_in
	result["remaining_in"] = remaining_in
	if charge_cap_on() and not _is_regiment(unit):
		# #183: a charge has no ladder to settle debts — an end the arc cap slid back may overlap another base.
		var refuse := "overlap" if charge_cut and not _config_overlap_free(models, finalized, _external_obstacle_shapes(unit)) else ""
		if refuse == "" and CHARGE_CAP_COHERENCY_REFUSES and not _config_coherent_world(models, finalized,
				CoherencyChecker.book_chain_in(unit)):
			refuse = "coherency"   # off by default: the execution logs the coherency debt instead
		if refuse != "":
			result["reachable"] = false
			result["failed_clauses"] = refuse
			result["reason"] = "charge placement fails %s" % refuse
			return result
	var best_residual_in := INF
	var best_model := -1
	var residuals: Array = []   # #183: per model, for the shared pick (INF = no shape)
	var arcs: Array = []
	for i in range(mini(models.size(), mini(finalized.size(), trails.size()))):
		var mover_shape := SeparationChecker.shape_for_model(models[i] as ModelInstance)
		residuals.append(INF)
		arcs.append(MovementPlanner.polyline_length(trails[i] as Array) / INCHES_TO_METERS)
		if mover_shape == null:
			continue
		var start: Vector3 = positions[i]
		var finish: Vector3 = finalized[i]
		mover_shape.center += Vector2(finish.x - start.x, finish.z - start.z)
		var residual_in := INF
		for target_shape in target_shapes:
			residual_in = minf(residual_in,
				SeparationChecker.edge_distance(mover_shape, target_shape as SeparationChecker.BaseShape))
		residuals[i] = residual_in
		if not charge_cap_on() and charge_snap_fits_unit_budget(residual_in, longest_arc_in, effective_band):
			result["contact_model"] = i
			result["residual_in"] = residual_in
			return result
		if residual_in < best_residual_in:
			best_residual_in = residual_in
			best_model = i

	var pick := charge_snap_pick(residuals, arcs, effective_band) if charge_cap_on() \
		and longest_arc_in <= effective_band + SeparationChecker.BASE_CONTACT_EPSILON_INCHES else -1
	if pick >= 0:   # #183: the closing model's OWN leftover pays its snap
		result["contact_model"] = pick
		result["residual_in"] = residuals[pick]
		return result
	# Why it was refused: the clause values of the model that came closest (-1 = no model shape).
	result["residual_in"] = best_residual_in if best_model >= 0 else -1.0
	result["residual_model"] = best_model
	result["failed_clauses"] = "no_model_shape" if best_model < 0 else ",".join(
		charge_snap_failed_clauses(best_residual_in, longest_arc_in, effective_band))
	result["reachable"] = false
	result["reason"] = "executable corridor cannot reach base contact within %.1f\"" % effective_band
	return result


## NML-002 Strafing — pure move-through test: did any of the mover's trail legs pass over one
## of the target unit's alive bases? (Only flyers legally move through enemies, but the test is
## carrier-agnostic — the caller gates on the weapon.) Trails/positions in world metres.
static func trails_cross_unit_bases(trails: Array, target_models: Array, extra_r_m: float = 0.0) -> bool:
	for t in trails:
		var leg := t as Array
		for i in range(1, leg.size()):
			var a3 := leg[i - 1] as Vector3
			var b3 := leg[i] as Vector3
			var a := Vector2(a3.x, a3.z)
			var b := Vector2(b3.x, b3.z)
			for m in target_models:
				var mi := m as ModelInstance
				if mi == null or not mi.is_alive or mi.node == null or not is_instance_valid(mi.node):
					continue
				var c := Vector2(mi.node.global_position.x, mi.node.global_position.z)
				var r := model_base_radius_m(mi) + extra_r_m
				var seg := b - a
				var L2 := seg.length_squared()
				var tt: float = 0.0 if L2 < 0.000001 else clampf((c - a).dot(seg) / L2, 0.0, 1.0)
				if (a + seg * tt).distance_to(c) <= r:
					return true
	return false


## Charge snap (field-test finding 5): rigidly translate the whole charging unit so its NEAREST model lands
## in clean base contact with the nearest enemy model, PRESERVING formation and thereby bringing the rest of
## the unit forward in coherency — GF/AoF v3.5.1 p.8: "Charging models must move … to get into base contact
## with an enemy model … or as close as possible, whilst still maintaining unit coherency." (The defender's
## own pull-in — "all models from the target unit that are not in base contact … must move by up to 3” to
## get into base contact … maintaining unit coherency", p.9 — is a SEPARATE rule, surfaced as a reminder.)
## A rigid translation keeps every relative spacing, so coherency is preserved by construction. Returns the
## snap distance in inches (0 when already in contact, or nothing to move). Positions broadcast for MP.
func snap_charge(charger: GameUnit, target: GameUnit, max_snap_in: float = -1.0) -> float:
	var models := _moving_models(charger)
	if models.is_empty():
		return 0.0
	var nv := nearest_charge_vector(charger, target)
	var best_gap: float = float(nv.get("gap", INF))
	var best_dir: Vector2 = nv.get("dir", Vector2.ZERO)
	if best_gap <= SeparationChecker.BASE_CONTACT_EPSILON_INCHES or best_gap == INF or best_dir == Vector2.ZERO:
		return 0.0   # already in clean contact (or degenerate) — nothing to snap
	# Budget clamp (maintainer 2026-07-22, the 6.8" finding): the snap is MOVEMENT and must fit the
	# remaining move budget. A clamped snap that cannot reach contact snaps nothing — the caller's
	# falls-short branch handles it (p.8 "or as close as possible": no contact, no fight).
	if max_snap_in >= 0.0 and best_gap > max_snap_in + SeparationChecker.BASE_CONTACT_EPSILON_INCHES:
		return -best_gap   # negative = residual gap, contact NOT reached within budget
	var delta2 := best_dir * (best_gap * INCHES_TO_METERS)
	var delta := Vector3(delta2.x, 0.0, delta2.y)
	var positions := _positions_of(models)
	var moved: Array = []
	for p in positions:
		moved.append((p as Vector3) + delta)
	_apply_model_positions(models, moved)
	face_nearest_enemy(charger, target)
	return best_gap


## #183 EPOCH_77_CHARGE_CAP: the snap per model. The picked model (`charge_snap_pick` over the last move's own trails)
## closes its residual; every model whose OWN leftover covers that snap moves with it, the rest stay at their band; a
## mover that would land on a staying or foreign base stays too (to a fixed point). Returns the snap in inches, 0 when
## already in contact, or minus the residual when the picked model cannot move. `last_snap_stayed` = models left behind.
var last_snap_stayed := 0
func snap_charge_per_model(charger: GameUnit, target: GameUnit) -> float:
	last_snap_stayed = 0
	var models := _moving_models(charger)
	var arc_of := {}
	for mp in last_move_paths:
		arc_of[(mp as Dictionary).get("model")] = MovementPlanner.polyline_length((mp as Dictionary).get("path", [])) / INCHES_TO_METERS
	var tshapes: Array = []
	for em in _moving_models(target):
		var es := SeparationChecker.shape_for_model(em as ModelInstance)
		if es != null:
			tshapes.append(es)
	var res: Array = []
	var arcs: Array = []
	var dirs: Array = []
	for m in models:
		var cs := SeparationChecker.shape_for_model(m as ModelInstance)
		var best := INF
		var dir := Vector2.ZERO
		for es in tshapes:
			var gap: float = INF if cs == null else SeparationChecker.edge_distance(cs, es)
			if gap < best:
				best = gap
				dir = (es as SeparationChecker.BaseShape).center - cs.center
		res.append(best)
		arcs.append(float(arc_of.get(m, 0.0)))
		dirs.append(dir.normalized() if dir.length() >= 0.00001 else Vector2.ZERO)
	var pick := charge_snap_pick(res, arcs, last_move_budget_in)
	if pick < 0 or dirs[pick] == Vector2.ZERO:
		return -float(res.min()) if not res.is_empty() and res.min() < INF else 0.0
	var gap: float = res[pick]
	if gap <= SeparationChecker.BASE_CONTACT_EPSILON_INCHES:
		return 0.0
	var delta := Vector3((dirs[pick] as Vector2).x, 0.0, (dirs[pick] as Vector2).y) * (gap * INCHES_TO_METERS)
	var positions := _positions_of(models)
	var moving := {}
	for i in range(models.size()):
		if maxf(0.0, last_move_budget_in - float(arcs[i])) + SeparationChecker.BASE_CONTACT_EPSILON_INCHES >= gap:
			moving[i] = true
	var obstacles := _external_obstacle_shapes(charger)
	var cfg: Array = []
	for _round in range(models.size() + 1):
		cfg = []
		for i in range(models.size()):
			cfg.append((positions[i] as Vector3) + delta if moving.has(i) else positions[i])
		var shapes := _moving_shapes_at(models, cfg)
		var drop := -1
		for i in moving.keys():
			for j in range(models.size()):
				if drop < 0 and not moving.has(j) and SeparationChecker.edge_distance(shapes[i], shapes[j]) < -SeparationResolver.RESOLVE_EPSILON_INCHES:
					drop = i
			for o in obstacles:
				if drop < 0 and SeparationChecker.edge_distance(shapes[i], o) < -SeparationResolver.RESOLVE_EPSILON_INCHES:
					drop = i
		if drop < 0:
			break
		if drop == pick:
			return -gap
		moving.erase(drop)
	last_snap_stayed = models.size() - moving.size()
	_apply_model_positions(models, cfg)
	face_nearest_enemy(charger, target)
	return gap


## Remaining move budget (inches) after the last executed move: the activation budget minus the
## LONGEST single-model path arc (the legality metric — p.11 difficult cap applies per model).
## The charge snap spends from this remainder; 0 when the paths already consumed the budget.
func last_move_remaining_in() -> float:
	var max_arc := 0.0
	for mp in last_move_paths:
		var pts: Array = (mp as Dictionary).get("path", [])
		var arc := 0.0
		for i in range(maxi(0, pts.size() - 1)):
			arc += MoveIntent.distance_inches(pts[i] as Vector3, pts[i + 1] as Vector3)
		max_arc = maxf(max_arc, arc)
	return maxf(0.0, last_move_budget_in - max_arc)


## PILE-IN (GF v3.5.1 p.9 "Determine Attacks", wording verified — live-test Bug 18): "Once all
## charging models have moved, all models from the target unit that are not in base contact with a
## charging model must move by up to 3" to get into base contact with a charging model, or as close
## as possible, maintaining unit coherency." Mandatory, so it is AUTOMATED for both sides. Greedy
## per-model step toward the nearest charger model, capped at 3"/contact; a step is legalised by a
## full→half→quarter ladder against walls (ground units), base overlap and the unit's own coherency
## (both the 1" chain and the 9" spread — a pile-in may never tear the defender). Returns moved count.
## NML-208 (maintainer live test: "ich sah keine Bewegung"): pile_in returns the executed MOVES
## ({model, path, radius_m} — the _solo_animate_move shape) instead of a bare count, so the caller
## GLIDES the models visibly along their pile-in step instead of teleporting them.
func pile_in(defender: GameUnit, charger: GameUnit) -> Array:
	var d_models := _moving_models(defender)
	var c_models := _moving_models(charger)
	if d_models.size() == 0 or c_models.is_empty() or _is_regiment(defender):
		return []
	var chain_in: float = CoherencyChecker.book_chain_in(defender)
	var flying := defender.has_special_rule("Flying")
	var walls := [] if flying else _rest_walls()
	var eps_m: float = SeparationChecker.BASE_CONTACT_EPSILON_INCHES * INCHES_TO_METERS
	# B4 (test game 1): SLOT-based pile-in — every model gets its OWN legal contact point around the
	# charger's bases (the Bug-31 charge-slot fan), instead of everyone marching at the same nearest
	# model and stalling on an occupied spot. ALL defender models feed the slot pick (contact models
	# claim their arcs first, so newcomers fan AROUND them); only the non-contact ones then step up
	# to 3" toward THEIR slot — "as close as possible" when the slot is farther than the allowance.
	var mpos: Array = []
	var radii_in: Array = []
	for m in d_models:
		var mi0 := m as ModelInstance
		var p0 := mi0.node.global_position if (mi0.node != null and is_instance_valid(mi0.node)) else Vector3.ZERO
		mpos.append(Vector2(p0.x, p0.z) / INCHES_TO_METERS)
		radii_in.append(model_base_radius_m(mi0) / INCHES_TO_METERS)
	var tgt_bases_in: Array = []
	for c in c_models:
		var ci := c as ModelInstance
		if ci.node == null or not is_instance_valid(ci.node):
			continue
		var cp := ci.node.global_position
		tgt_bases_in.append([Vector2(cp.x, cp.z) / INCHES_TO_METERS,
			model_base_radius_m(ci) / INCHES_TO_METERS])
	if tgt_bases_in.is_empty():
		return []
	var slots: Array = MovementPlanner.charge_contact_slots(mpos, radii_in, tgt_bases_in)
	# Execution order: the model CLOSEST to its own slot settles first (table etiquette) — a farther
	# model's partial step otherwise parks in a nearer model's lane and blocks its contact.
	var exec_order := range(d_models.size())
	exec_order.sort_custom(func(a, b) -> bool:
		var da := (mpos[a] as Vector2).distance_to(slots[a] as Vector2) if a < slots.size() else INF
		var db := (mpos[b] as Vector2).distance_to(slots[b] as Vector2) if b < slots.size() else INF
		if absf(da - db) > 0.0001:
			return da < db
		return int(a) < int(b))
	var moves: Array = []
	for i in exec_order:
		var mi := d_models[i] as ModelInstance
		var node := mi.node
		if node == null or not is_instance_valid(node):
			continue
		var r_i := model_base_radius_m(mi)
		var pos := node.global_position
		# Models already kissing a charger base stay put (their slot is claimed above).
		var nearest_gap := INF
		for c in c_models:
			var cn := (c as ModelInstance).node
			if cn == null or not is_instance_valid(cn):
				continue
			nearest_gap = minf(nearest_gap, Vector2(pos.x - cn.global_position.x, pos.z - cn.global_position.z).length() \
				- r_i - model_base_radius_m(c as ModelInstance))
		if nearest_gap <= eps_m or i >= slots.size():
			continue
		var slot2 := slots[i] as Vector2
		var to_slot := Vector2(slot2.x * INCHES_TO_METERS - pos.x, slot2.y * INCHES_TO_METERS - pos.z)
		if to_slot.length() <= 0.0005:
			continue
		var dir := to_slot.normalized()
		var full_step: float = minf(PILE_IN_MAX_IN * INCHES_TO_METERS, maxf(0.0, to_slot.length() - 0.001))
		if full_step <= 0.0005:
			continue
		# AS CLOSE AS POSSIBLE (GF v3.5.1 p.9 + maintainer TC-012: "die Modelle muessen so nah wie
		# moeglich an den Gegner ranruecken … damit so viele Modelle wie moeglich in den Nahkampf
		# kommen"). Three coarse fractions used to be the whole search, so a model whose full step
		# was blocked simply stayed put and sat out the fight. Now the step is scanned finely from
		# full down to a base-width nudge, and coherency is a PREFERENCE, not a veto: the best
		# coherent step wins, but if none exists the longest physically legal one is still taken —
		# touching a friendly base is explicitly fine, pile-in aims at contact.
		var fracs: Array = [1.0, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1, 0.05]
		var best_coherent: Vector3 = Vector3.INF
		var best_legal: Vector3 = Vector3.INF
		var old := node.global_position
		for frac in fracs:
			var step: float = full_step * float(frac)
			var cand := Vector3(pos.x + dir.x * step, pos.y, pos.z + dir.y * step)
			var wall_ok := true
			for wseg in walls:
				if MovementPlanner.seg_seg_distance(Vector2(pos.x, pos.z), Vector2(cand.x, cand.z),
						wseg[0] as Vector2, wseg[1] as Vector2) < r_i + 0.001:
					wall_ok = false
					break
			if not wall_ok:
				continue
			if not _pile_spot_free(cand, r_i, mi):
				continue
			if best_legal == Vector3.INF:
				best_legal = cand   # fractions descend, so the first legal one is the longest
			node.global_position = cand
			var ms2 := _moving_models(defender)
			var coherent := _config_coherent_world(ms2, _positions_of(ms2), chain_in)
			node.global_position = old
			if coherent:
				best_coherent = cand
				break
		var chosen: Vector3 = best_coherent if best_coherent != Vector3.INF else best_legal
		if chosen != Vector3.INF:
			node.global_position = chosen
			moves.append({"model": mi, "path": [old, chosen], "radius_m": r_i})
	if not moves.is_empty():
		_broadcast_positions(defender)
	face_nearest_enemy(defender, charger)   # engaged now, moved or already in contact
	return moves


## Overlap test for one pile-in step: no on-table base may overlap the candidate (contact allowed —
## the pile-in AIMS at base contact, so only true overlap blocks, not adjacency).
func _pile_spot_free(cand: Vector3, r: float, moving: ModelInstance) -> bool:
	for pid in [human_slot, ai_slot]:
		for u in army_manager.get_game_units_for_player(pid):
			var gu := u as GameUnit
			if gu == null:
				continue
			var members: Array = [gu]
			if gu.has_method("get_attached_heroes"):
				members = members + gu.get_attached_heroes()
			for mem in members:
				for m in (mem as GameUnit).get_alive_models():
					var mi := m as ModelInstance
					if mi == moving or mi.node == null or not is_instance_valid(mi.node):
						continue
					var gap := Vector2(cand.x - mi.node.global_position.x, cand.z - mi.node.global_position.z).length() \
						- r - model_base_radius_m(mi)
					if gap < -0.0005:   # true overlap only — base contact is the pile-in's goal
						return false
	return true


## Whether the MAJORITY of a unit's alive models sit in cover terrain (GF/AoF Advanced Rules v3.5.1 p.11:
## "If the majority of models in a unit are fully inside a piece of cover terrain … they get +1 to Defense
## rolls when blocking hits from shooting attacks."). Reads the REAL overlay via the injected
## terrain_type_at (the TerrainRules.gives_cover predicate — Forests + Ruins), so the EV metric sees true
## terrain instead of a constant (field-test finding 6). False when no terrain callback is wired.
func majority_in_cover(unit: GameUnit) -> bool:
	if unit == null or not terrain_type_at.is_valid():
		return false
	var models := unit.get_alive_models()
	if models.is_empty():
		return false
	# D15: a multi-model unit's model counts only when its whole base is inside ("fully inside"); a single-model
	# unit (one model as built, not one survivor of a squad) keeps the centre probe = "mostly inside".
	var single := unit.models.size() <= 1
	var n := 0
	for m in models:
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node) \
				and TerrainRules.base_fully_in_cover((node as Node3D).global_position,
					0.0 if single else model_base_radius_m(m as ModelInstance), terrain_type_at):
			n += 1
	return n * 2 > models.size()   # strict majority (p.11)


## TC-023 (Takedown, GF v3.5.1 p.14: the attack "is resolved as if it was a unit of [1]" and the other
## models "don't … provide cover to the target model in the unit") — ONE model's own cover state. It is
## deliberately the centre-point probe = p.11's "mostly inside" for a single-model unit (D15: majority_in_cover
## asks a multi-model unit's models to be FULLY inside, so a straddling model can differ between the two).
## This is the SHIPPED reader, not a test mirror: main._solo_model_in_cover (the Takedown resolution's only
## cover source) is a pure delegate to it, so the regression test below guards the code the dice run on.
func model_in_cover(m: ModelInstance) -> bool:
	if m == null or not terrain_type_at.is_valid():
		return false
	var node := m.node
	if node == null or not is_instance_valid(node):
		return false
	return TerrainRules.gives_cover(int(terrain_type_at.call((node as Node3D).global_position)))


## Pure given the unit: its alive models' world positions (static so the MP hover LOS path in
## main.gd can read the same truth without a controller instance — #675 item 1).
static func alive_positions(unit: GameUnit) -> Array:
	var out: Array = []
	for m in unit.get_alive_models():
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			out.append(node.global_position)
	return out


## Index of the nearest point in `candidates` to `from` (table-plane distance), or -1 if empty. Pure.
static func nearest_index(from: Vector3, candidates: Array) -> int:
	var best := -1
	var best_d := INF
	for i in candidates.size():
		var d := MoveIntent.distance_inches(from, candidates[i])
		if d < best_d:
			best_d = d
			best = i
	return best


## Table half-extents (metres) from the "table" node, or a 4×4 ft default if absent. Pure given a tree.
func _table_half_extents() -> Vector2:
	var t := get_tree().get_first_node_in_group("table") if is_inside_tree() else null
	var feet := Vector2(4, 4)
	if t != null and "table_size" in t:
		feet = t.table_size
	var m := feet * 0.3048
	return m * 0.5


func _clamp_to_bounds(p: Vector3) -> Vector3:
	var h := _table_half_extents()
	return Vector3(clampf(p.x, -h.x + BOUNDS_MARGIN_M, h.x - BOUNDS_MARGIN_M), p.y,
		clampf(p.z, -h.y + BOUNDS_MARGIN_M, h.y - BOUNDS_MARGIN_M))


## Shrink the move delta so no model leaves the table (crude M1 bounds — terrain avoidance is deferred).
func _clamp_delta_to_bounds(positions: Array, delta: Vector3) -> Vector3:
	var h := _table_half_extents()
	var scale := 1.0
	for p in positions:
		var dest: Vector3 = p + delta
		scale = min(scale, _axis_scale(p.x, delta.x, h.x - BOUNDS_MARGIN_M))
		scale = min(scale, _axis_scale(p.z, delta.z, h.y - BOUNDS_MARGIN_M))
	return delta * clampf(scale, 0.0, 1.0)


static func _axis_scale(start: float, d: float, limit: float) -> float:
	var dest := start + d
	if absf(dest) <= limit or is_zero_approx(d):
		return 1.0
	var bound := limit if dest > 0.0 else -limit
	return clampf((bound - start) / d, 0.0, 1.0)


# === AI deployment (goal 001 P2 — OPR Solo & Co-Op v3.5.0) ===

## Deploy the whole AI army by the official rules via the pure AiDeployment core: random 3-way group
## split, D3 section per group (all-same re-roll), then one random unit at a time placed in its section
## as close as possible to the nearest objective — Scouts last, Ambush units into ambush_reserve.
## `zone` = the AI deployment zone in table XZ; `objectives` = XZ points; `blocked_normal` /
## `blocked_flying` classify terrain for ground vs Strider/Flying units. Seeded → reproducible.
## Returns {deployed, reserved, seed}.
func deploy_army(zone: Rect2, objectives: Array, blocked_normal: Callable, blocked_flying: Callable, seed_value: int, zone_test: Callable = Callable(), gates: Dictionary = {}) -> Dictionary:
	deploy_begin(zone, objectives, blocked_normal, blocked_flying, seed_value, zone_test, gates)
	return deploy_remaining()


## Deployment wave (B1, alternating deployment): prepare the WHOLE deployment — order, sections,
## reserves — without placing anyone. deploy_next_one() then places ONE unit per call (the AI's
## alternating turn); deploy_remaining() drains the queue (the one-click fallback and the fill-up
## when the human is out of units). Same rng draw order as the old all-at-once deploy_army, so a
## fixed seed still produces byte-identical placements.
var _deploy_alt := {}   # {"zone", "queue", "all_units", "section_of", "occupied", "deployed", "seed", "forward_y", "blocked_normal", "blocked_flying"}
# M2b — arbitrary deployment zones: optional probe Callable(Vector2 world metres) -> bool
# (DeploymentCatalog.zone_test). Invalid = today's rect-only deployment, byte-identical.
var _deploy_zone_test := Callable()
# D6a — Attack & Defend distance gates for the AI's main placements: {"min_from_enemy_in",
# "max_from_friend_in", "min_from_marker_in"} in inches (a missing key = no such gate). {} = today's path.
var _deploy_gates := {}


func deploy_begin(zone: Rect2, objectives: Array, blocked_normal: Callable, blocked_flying: Callable, seed_value: int, zone_test: Callable = Callable(), gates: Dictionary = {}) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	_deploy_zone_test = zone_test
	_deploy_gates = gates
	# Stash the context so the round-2 ambush arrival reuses the same objectives + terrain rules.
	_deploy_objectives = objectives
	_deploy_blocked_normal = blocked_normal
	_deploy_blocked_flying = blocked_flying
	_deploy_alt = {"queue": [], "scout_queue": [], "deployed": 0, "seed": seed_value,
		"blocked_normal": blocked_normal, "blocked_flying": blocked_flying}
	# #230 (official Solo rules p.58): "the AI must always place random units in each
	# [transport], trying to fill up its cargo limit" — filled BEFORE the queue build, so
	# cargo rides its transport (S1.5) instead of deploying as its own drop. Lists without
	# transports draw NOTHING here — the rng sequence (and every existing seed) is untouched.
	var fill_transports: Array = []
	var fill_pool: Array = []
	for u0 in army_manager.get_game_units_for_player(ai_slot):
		if u0 == null or u0.get_alive_count() <= 0 or (u0.has_method("is_attached") and u0.is_attached()):
			continue
		if army_manager.transport_capacity(u0) > 0:
			fill_transports.append(u0)
		elif army_manager.transport_of(u0) == null:
			fill_pool.append(u0)
	for tr0 in fill_transports:
		var tries: Array = fill_pool.duplicate()
		while not tries.is_empty():
			var pick: GameUnit = tries.pop_at(rng.randi_range(0, tries.size() - 1))
			if bool(army_manager.can_embark(pick, tr0).get("ok", false)) \
					and army_manager.set_unit_embarked(pick, tr0, true):
				fill_pool.erase(pick)
				record_decision({"kind": "mission", "unit": tr0.get_name(),
					"rule": "Official Solo rules p.58: the AI fills each transport with random units up to its cargo limit",
					"candidates": [], "chosen": "loads %s" % pick.get_name(),
					"why": "transport fill at deployment", "data": {}})
	var all_units: Array = []
	for u in army_manager.get_game_units_for_player(ai_slot):
		# Attached heroes deploy WITH their host unit (coherency!), never as their own drop.
		# #230: embarked cargo rides its transport — never its own drop.
		if u != null and u.get_alive_count() > 0 and not (u.has_method("is_attached") and u.is_attached()) \
				and army_manager.transport_of(u) == null:
			all_units.append(u)
	if all_units.is_empty():
		return 0
	var groups := AiDeployment.split_into_groups(all_units.size(), rng)
	var sections := AiDeployment.assign_sections(groups.size(), rng)
	var section_of := {}
	for g in range(groups.size()):
		for i in groups[g]:
			section_of[int(i)] = int(sections[g])
	var flags: Array = []
	# Both-AI games share ONE controller: a side's (re-)begin may only reset
	# ITS OWN reserve. The unconditional clear() silently deleted the FIRST
	# deployer's Ambush units from every both-AI game (they stayed hidden and
	# non-activatable forever) — the campaign's whole "opener seat penalty"
	# was largely this missing unit, not game structure (NML-1002).
	var kept_reserve: Array = []
	for u0 in ambush_reserve:
		var gu0 := u0 as GameUnit
		if gu0 != null and int(gu0.unit_properties.get("player_id", 0)) != ai_slot:
			kept_reserve.append(gu0)
	ambush_reserve = kept_reserve
	for i in range(all_units.size()):
		var u: GameUnit = all_units[i]
		# Infiltrate (Bug 26) "counts as having Ambush" → same reserve/round-2 arrival as Ambush, only its
		# arrival ring is 3" not 9" (handled per-unit at arrival via _reserve_min_enemy_dist_m).
		# B12: item-granted Ambush/Scout count too (has_special_rule alone missed upgrade grants).
		# S1.5 (community #160): embarked cargo is never independently set aside — it rides
		# its transport's reserve and arrives inside it.
		var is_ambush: bool = unit_has_ambush(u) and army_manager.transport_of(u) == null
		flags.append({"id": i, "scout": unit_has_scout(u), "ambush": is_ambush})
		if is_ambush:
			u.unit_properties["ambush_reserve"] = true   # held off-table → not activatable until it arrives
			ambush_reserve.append(u)
	# NML-1003 (audit): same both-AI shape as NML-1002 — clear only OUR side's
	# zone records (Re-Deployment carriers of the FIRST deployer kept theirs).
	var kept_zones := {}
	for zk in _deploy_zone_of:
		var zu := zk as GameUnit
		if zu != null and int(zu.unit_properties.get("player_id", 0)) != ai_slot:
			kept_zones[zk] = _deploy_zone_of[zk]
	_deploy_zone_of = kept_zones   # Bug 8: the overlap cleanup constrains each unit to ITS recorded zone
	_redeploy_done = false    # Re-Deployment (wave 7) fires once, at the game-start transition
	# Forward-edge doctrine: the zone edge toward the table centre — every metre behind it is
	# first-turn movement given away (A/B-gated scoring term in AiDeployment.best_spot).
	var forward_y: float = zone.position.y if absf(zone.position.y) < absf(zone.end.y) else zone.end.y
	# B9 Scout (GF v3.5.1, PDF-verified): scouts deploy in their OWN phase after all other units
	# ("After all other units are deployed … fully within 12\" of their deployment zone") — so they
	# get a SEPARATE queue the caller drains via deploy_next_scout() once the main phase is done.
	var scout_ids := {}
	for f in flags:
		var fd := f as Dictionary
		if bool(fd.get("scout", false)) and not bool(fd.get("ambush", false)):
			scout_ids[int(fd["id"])] = true
	var main_queue: Array = []
	var scout_queue: Array = []
	for id in AiDeployment.placement_order(flags, rng):
		if scout_ids.has(int(id)):
			scout_queue.append(int(id))
		else:
			main_queue.append(int(id))
	_deploy_alt = {"zone": zone, "queue": main_queue, "scout_queue": scout_queue,
		"all_units": all_units, "section_of": section_of, "occupied": [], "deployed": 0,
		"seed": seed_value, "forward_y": forward_y, "scout_ids": scout_ids,
		"blocked_normal": blocked_normal, "blocked_flying": blocked_flying}
	_deploy_alt["main_total"] = main_queue.size()
	return main_queue.size() + scout_queue.size()


## UX-12 (EPOCH_73_V36): the Scout band's depth in inches — 9" from the rules 3.6 epoch on, 12" below
## it. One selector for the AI's band, its log line and the human's scout-phase texts (deployment.rs twin).
static func scout_band_in() -> float:
	return 9.0 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else 12.0


## UX-13 (EPOCH_73_V36): the 9" Scout gap to enemy units that are not Scouts (deployment.rs).
static func scout_gap_in() -> float:
	return 9.0 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else 0.0


## UX-14 (EPOCH_73_V36): the 9" Vanguard gap to enemy units that do not have Vanguard (deployment.rs).
static func vanguard_gap_in() -> float:
	return 9.0 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else 0.0


## True when no candidate base clears the Scout gap (`enemy` = [{"pos", "radius"}]).
static func scout_gap_clear(spot: Vector2, footprint: Array, base_r: float, enemy: Array) -> bool:
	var gap := scout_gap_in() * INCHES_TO_METERS
	for off in (footprint if not footprint.is_empty() else [Vector2.ZERO]):
		for e in enemy:
			if (spot + (off as Vector2)).distance_to((e as Dictionary)["pos"]) - base_r - float((e as Dictionary)["radius"]) <= gap:
				return false
	return true


## B9: the deployment zone extended toward the table centre by the Scout band (scout_band_in).
static func scout_extended_zone(zone: Rect2, forward_y: float) -> Rect2:
	var ext := scout_band_in() * INCHES_TO_METERS
	if absf(forward_y - zone.end.y) < absf(forward_y - zone.position.y):
		return Rect2(zone.position, zone.size + Vector2(0.0, ext))
	return Rect2(zone.position - Vector2(0.0, ext), zone.size + Vector2(0.0, ext))


## No AI without its tick (#1719): forget the AI side's deployment queues, its paced Ambush list and
## the recorded deployment zones — main calls this when the last tick comes off and on a cleared table.
func drop_ai_queues() -> void:
	_deploy_alt = {}
	ambush_reserve.clear()
	_deploy_zone_of = {}


## How many AI units still wait in the MAIN deployment queue (scouts have their own phase/queue).
func deploy_pending() -> int:
	return (_deploy_alt.get("queue", []) as Array).size()


## How many AI Scout units wait for the scout phase (GF v3.5.1: deployed after all other units).
func deploy_scouts_pending() -> int:
	return (_deploy_alt.get("scout_queue", []) as Array).size()


## Place the NEXT queued MAIN unit (one alternating AI deployment turn). Returns the unit, or null
## when the queue is empty. The finishing overlap/coherency repair runs when the LAST unit (incl.
## scouts) lands.
func deploy_next_one() -> GameUnit:
	var queue: Array = _deploy_alt.get("queue", [])
	if queue.is_empty():
		return null
	return _deploy_place_id(int(queue.pop_front()))


## D7a — deployment PHASES (Attack & Defend). Units a phase's share covers for a side with `total`
## main units of which `placed` already stand: half = floor(n / 2) (R5a), all, rest = what is left.
static func phase_quota(share: String, total: int, placed: int) -> int:
	match share:
		"half":
			return total / 2
		"rest":
			return maxi(0, total - placed)
	return total


## The catalog's phase list, [[role, share, zone_style_id], ...]; [] for a mission without phases.
static func deploy_phases_of(mission: Dictionary) -> Array:
	var raw: Variant = mission.get("deploy_phases", [])
	return (raw as Array).duplicate(true) if raw is Array else []


## Main units the AI side deploys in total (placed + still queued); set when the queue is built.
func deploy_main_total() -> int:
	return int(_deploy_alt.get("main_total", 0))


## R5a: queue the AI's most expensive units first, so a "half" phase deploys the floor(n / 2) highest
## points. Stable (equal costs keep their drawn order); returns the new queue as unit names.
func deploy_prioritise_by_points() -> Array:
	var queue: Array = _deploy_alt.get("queue", [])
	var all_units: Array = _deploy_alt.get("all_units", [])
	var cost := func(id: int) -> int:
		var sd: Variant = (all_units[id] as GameUnit).source_data
		return int(sd.cost) if sd != null and "cost" in sd else 0
	var keyed: Array = []
	for i in queue.size():
		keyed.append([int(queue[i]), i])
	keyed.sort_custom(func(a, b) -> bool:
		var ca: int = cost.call(a[0])
		var cb: int = cost.call(b[0])
		return ca > cb or (ca == cb and a[1] < b[1]))
	var names: Array = []
	for k in keyed.size():
		queue[k] = keyed[k][0]
		names.append((all_units[int(queue[k])] as GameUnit).get_name())
	return names


## A phase's zone for the AI's next placements: the bounding rect plus the optional shape probe.
func deploy_set_zone(zone: Rect2, zone_test: Callable = Callable()) -> void:
	_deploy_alt["zone"] = zone
	_deploy_alt["forward_y"] = zone.position.y if absf(zone.position.y) < absf(zone.end.y) else zone.end.y
	_deploy_zone_test = zone_test


## A phase's own distance gates for the AI's next placements (D7d); {} = none.
func deploy_set_gates(gates: Dictionary) -> void:
	_deploy_gates = gates


## Place up to `n` queued MAIN units (one phase's AI quota); returns the units placed.
func deploy_place_n(n: int) -> Array:
	var placed: Array = []
	for _i in n:
		var u := deploy_next_one()
		if u == null:
			break
		placed.append(u)
	return placed


## Place the NEXT queued SCOUT unit (the scout phase's AI turn — the Scout band ahead of the zone).
func deploy_next_scout() -> GameUnit:
	var queue: Array = _deploy_alt.get("scout_queue", [])
	if queue.is_empty():
		return null
	return _deploy_place_id(int(queue.pop_front()))


func _deploy_place_id(id: int) -> GameUnit:
	var zone: Rect2 = _deploy_alt["zone"]
	var all_units: Array = _deploy_alt["all_units"]
	var section_of: Dictionary = _deploy_alt["section_of"]
	var occupied: Array = _deploy_alt["occupied"]
	var objectives: Array = _deploy_objectives
	var forward_y: float = float(_deploy_alt.get("forward_y", INF))
	var blocked_normal: Callable = _deploy_alt["blocked_normal"]
	var blocked_flying: Callable = _deploy_alt["blocked_flying"]
	var unit: GameUnit = all_units[id]
	# B9 Scout: a scout searches the zone EXTENDED forward by its band (scout_band_in), whole-width — it
	# deploys after all others (queue order) and its forward edge is the band's edge.
	var is_scout: bool = (_deploy_alt.get("scout_ids", {}) as Dictionary).has(id)
	var scout_gap_fallback := bool(_deploy_alt.get("_scout_gap_fallback", false))
	var own_zone: Rect2 = zone
	if is_scout and not scout_gap_fallback:
		zone = scout_extended_zone(zone, forward_y)
		forward_y = zone.position.y if absf(zone.position.y) < absf(zone.end.y) else zone.end.y
	var sec := zone if (is_scout and not scout_gap_fallback) else AiDeployment.section_rect(zone, int(section_of.get(id, 2)))
	# Deployment REFORMS the unit into a compact grid at its spot — measuring the staging import
	# rows made wide units never fit their section and they were skipped silently (field test:
	# "only a few miniatures deploy"). The footprint is the grid the unit WILL take.
	var radius := _deploy_footprint_radius(unit)
	var footprint := _deploy_footprint_offsets(unit)   # exact per-model grid → checks every base (finding 1)
	var base_r := _deploy_base_radius(_deploy_models(unit))
	var ignores_terrain: bool = unit.has_special_rule("Strider") or unit.has_special_rule("Flying")
	var blocked := blocked_flying if ignores_terrain else blocked_normal
	var terrain_only := blocked   # Vanguard pushes measure TERRAIN only (may leave the zone by rule)
	# M2b — arbitrary deployment zones: outside the polygon counts as BLOCKED ground, so the
	# spot search zone-checks every candidate base inside the rect section. v0 limits, named:
	# scouts stay rect-only (their 12" forward band is legal past the zone by rule) and the
	# overlap-cleanup reshift stays rect-only. Invalid callable = today's path, byte-identical.
	if not is_scout and _deploy_zone_test.is_valid():
		var ztest := _deploy_zone_test
		# D5: wholly within the zone — every footprint base is probed, not only the centre
		var fp_offsets := footprint
		blocked = func(p: Vector2) -> bool:
			var outside: bool = not bool(ztest.call(p))
			for off in fp_offsets:
				outside = outside or not bool(ztest.call(p + off))
			return outside \
				or (terrain_only.is_valid() and bool(terrain_only.call(p)))
	# D6a — Attack & Defend distance gates (main placements only, like the zone shape): a disc per
	# enemy model / marker the search may not enter, and the friend reach as a blocked-ground test.
	var gate_occ: Array = []
	if not is_scout and not _deploy_gates.is_empty():
		var g_enemy := float(_deploy_gates.get("min_from_enemy_in", 0.0)) * INCHES_TO_METERS
		if g_enemy > 0.0:
			for e in bases_of_slot(human_slot):
				gate_occ.append({"pos": e["pos"], "radius": g_enemy + float(e["radius"])})
		var g_marker := float(_deploy_gates.get("min_from_marker_in", 0.0)) * INCHES_TO_METERS
		if g_marker > 0.0:
			for mk in objectives:
				gate_occ.append({"pos": mk, "radius": g_marker})
		var g_friend := float(_deploy_gates.get("max_from_friend_in", 0.0)) * INCHES_TO_METERS
		if g_friend > 0.0 and not occupied.is_empty():
			var inner_blocked := blocked
			var friends: Array = occupied.duplicate()
			blocked = func(p: Vector2) -> bool:
				for f in friends:
					if p.distance_to((f as Dictionary)["pos"]) <= radius + float((f as Dictionary)["radius"]) + g_friend:
						return bool(inner_blocked.call(p)) if inner_blocked.is_valid() else false
				return true
	# UX-13: a Scout's search rejects spots within 9" of a non-Scout enemy; an enemy Scout does not count.
	var gap_enemy: Array = []
	if is_scout and not scout_gap_fallback and scout_gap_in() > 0.0:
		gap_enemy = bases_of_slot(human_slot, null, true)
		for e in gap_enemy:
			gate_occ.append({"pos": e["pos"], "radius": scout_gap_in() * INCHES_TO_METERS + float(e["radius"])})
	var occ_len := occupied.size()
	var threat := _deploy_threat_cb(unit)
	var threat_w := deploy_threat_in * INCHES_TO_METERS if threat.is_valid() else 0.0
	var spot := AiDeployment.best_spot(sec, objectives, occupied + gate_occ, radius, blocked, 0.025, radius, footprint, base_r, forward_y, threat, threat_w)
	var spot_why := "best legal spot toward nearest objective (section, forward-edge doctrine)"
	if threat.is_valid() and spot != Vector2.INF:
		spot_why += " (threat-aware: %d enemy envelope(s) over the spot)" % int(threat.call(spot))
	# DEPLOYLARGE: a LARGE base confined to its section may sit far behind the zone's forward edge
	# while a neighbour section still holds a legal forward spot — ONE whole-zone re-search takes the
	# nearer spot. The candidate is chosen BEFORE the wall-bisect retry loop below, so the loop runs
	# on the final spot either way. Switch off = byte-identical to today.
	var sec_behind := absf(spot.y - forward_y)
	if (large_zone_search and not is_scout and spot != Vector2.INF and forward_y != INF
			and base_r >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS
			and sec_behind > LARGE_ZONE_SPOT_BEHIND_M):
		var zone_spot := AiDeployment.best_spot(zone, objectives, occupied + gate_occ, radius, blocked,
				0.025, radius, footprint, base_r, forward_y, threat, threat_w)
		if zone_spot != Vector2.INF and absf(zone_spot.y - forward_y) < sec_behind:
			spot = zone_spot
			spot_why = "large base — whole-zone forward spot (section spot was %.1f\" behind the forward edge)" % (sec_behind / INCHES_TO_METERS)
	# Wall-bisect retries (bug 12c): a spot whose formation grid a wall cuts in half is vetoed by
	# marking it occupied and re-searching — the unit must never START the game split across a wall.
	for _retry in range(4):
		if spot == Vector2.INF:
			break
		var bisected := _deploy_footprint_bisected(spot, footprint, base_r)
		if not bisected and not _deploy_footprint_boxed(spot, footprint, base_r):
			break
		occupied.append({"pos": spot, "radius": radius * 0.6})
		spot = AiDeployment.best_spot(sec, objectives, occupied + gate_occ, radius, blocked, 0.025, radius, footprint, base_r, forward_y, threat, threat_w)
		spot_why = "re-sited — wall bisected the formation" if bisected \
				else "re-sited — walls boxed the base in (no straight 12\" exit)"
	if spot == Vector2.INF:
		spot = AiDeployment.best_spot(zone, objectives, occupied + gate_occ, radius, blocked, 0.025, radius, footprint, base_r, forward_y, threat, threat_w)
		spot_why = "section full — whole-zone fallback"
	if spot == Vector2.INF:
		# Crowded out of every spaced spot: relax the 1" spacing (allow neighbours to bunch) but STILL
		# reject blocking/impassable terrain — the army MUST deploy, yet a legal footprint always beats
		# a spot inside a wall/forest (field-test finding 3: units deployed inside blocking terrain).
		spot = AiDeployment.best_spot(zone, objectives, gate_occ, radius, blocked, 0.025, radius, footprint, base_r, forward_y, threat, threat_w)
		spot_why = "crowded — nearest legal (non-terrain) spot, spacing relaxed"
	if spot == Vector2.INF:
		# Truly no fully terrain-legal cell anywhere (a terrain-choked table) — must still deploy, so pick
		# the CLEAREST ground: the spot with the fewest model bases in blocking/dangerous terrain (finding
		# 1: the old last resort dumped the unit blindly at the section centre, which sat inside a ruin).
		spot = AiDeployment.least_blocked_spot(zone, objectives, radius, blocked, 0.05, base_r, footprint)
		spot_why = "terrain-choked — clearest (least-blocked) ground in the zone"
	# UX-13: no band spot clears the gap — set up in its own zone (gap off); roll back search marks.
	if is_scout and not scout_gap_fallback and not gap_enemy.is_empty() \
			and not scout_gap_clear(spot, footprint, base_r, gap_enemy):
		occupied.resize(occ_len)
		_deploy_alt["_scout_gap_fallback"] = true
		var fallback := _deploy_place_id(id)
		_deploy_alt.erase("_scout_gap_fallback")
		return fallback
	_place_unit_at(unit, spot, true)
	_deploy_zone_of[unit] = zone   # containment for the cleanup (Bug 8)
	# Vanguard (sweeps A/C — official text: "After this model is deployed, it may be
	# placed anywhere fully within 9\" of its position."): from EPOCH_16_FREE_PLACEMENT
	# the placement is the rule's FREE choice within the radius (_vanguard_free_place —
	# the pushed spot may leave the deploy zone, and may now also step sideways or
	# backwards); below the gate the corpus's recorded directional push toward the
	# table centre replays (_vanguard_push). Terrain / own-army overlap / wall-bisect
	# are checked either way; enemy-model overlap is not (deployment separation makes
	# it moot in practice — documented edge).
	if RulesRegistry.unit_rule_active(unit, "Vanguard") \
			or not RulesRegistry.unit_rules_of_primitive(unit, "Vanguard").is_empty():
		var v_spot: Vector2
		# UX-14: from 73 the free placement also keeps the 9" gap to non-Vanguard enemies.
		var v_occ: Array = occupied
		if not is_scout and vanguard_gap_in() > 0.0:
			v_occ = occupied.duplicate()
			for e in bases_of_slot(human_slot, null, false, true):
				v_occ.append({"pos": e["pos"], "radius": vanguard_gap_in() * INCHES_TO_METERS + float(e["radius"])})
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_16_FREE_PLACEMENT:
			var push_m := float(RulesRegistry.unit_param(unit, "Vanguard", "place_in", 9.0)) * INCHES_TO_METERS
			v_spot = _vanguard_free_place(spot, objectives, v_occ, terrain_only, radius, footprint, base_r, push_m)
		else:
			v_spot = _vanguard_push(unit, spot, zone, v_occ, terrain_only, radius, footprint, base_r)
		if v_spot != spot:
			_place_unit_at(unit, v_spot, true)
			_deploy_zone_of.erase(unit)   # the placed spot MAY legally leave the zone
			var free := AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_16_FREE_PLACEMENT
			if free:
				vanguard_notes.append(_vanguard_note(unit))
			var rule_text := "Vanguard: after deploying, the unit may be placed anywhere fully within 9\" of its position"
			var chosen := "%.1f\" repositioned" % (spot.distance_to(v_spot) / INCHES_TO_METERS)
			var why := "vanguard free placement"
			if not free:
				rule_text = "Vanguard: after deploying, the unit may be placed within 9\" — pushed toward the enemy side"
				chosen = "+%.1f\" forward" % (spot.distance_to(v_spot) / INCHES_TO_METERS)
				why = "vanguard forward placement"
			if vanguard_gap_in() > 0.0:
				rule_text += ", more than %d\" from enemy units that do not have Vanguard" % int(vanguard_gap_in())
			record_decision({"kind": "deploy", "unit": unit.get_name(), "unit_id": id,
				"rule": rule_text,
				"candidates": [], "chosen": chosen, "why": why,
				"data": {"x_m": v_spot.x, "z_m": v_spot.y}})
			spot = v_spot
	var deploy_rule := "Solo v3.5.0 AI deployment: objective-near spot in the unit's section; Scout/Ambush overlays"
	if is_scout:   # rules-must-log: the Scout band and gap this placement used, in the epoch's inches
		if scout_gap_fallback:
			deploy_rule += " — Scout gap: no spot more than %d\" from enemy units that are not Scouts in the band; set up in its own zone" % int(scout_gap_in())
		else:
			deploy_rule += " — Scout: set up after the other units, at most %d\" ahead of its own zone" % int(scout_band_in())
			if scout_gap_in() > 0.0:
				deploy_rule += ", more than %d\" from enemy units that are not Scouts" % int(scout_gap_in())
	record_decision({"kind": "deploy", "unit": unit.get_name(), "unit_id": id,
		"rule": deploy_rule,
		"candidates": [], "chosen": "", "why": spot_why,
		"data": {"section": int(section_of.get(id, 2)), "x_m": spot.x, "z_m": spot.y}})
	occupied.append({"pos": spot, "radius": radius})
	_deploy_alt["deployed"] = int(_deploy_alt.get("deployed", 0)) + 1
	if deploy_pending() == 0 and deploy_scouts_pending() == 0:
		deploy_finish()   # the LAST unit overall (main or scout) triggers the settle pass
	return unit


## The finishing pass after the LAST placement: clear residual overlaps the relaxed "must deploy"
## fallbacks leave behind (self-play R0: two crowded units stacked), then the repair ↔ resolve loop
## (verification runs 4/5) so no unit STARTS the game overlapping or out of coherency.
func deploy_finish() -> void:
	var blocked_normal: Callable = _deploy_alt.get("blocked_normal", _deploy_blocked_normal)
	var blocked_flying: Callable = _deploy_alt.get("blocked_flying", _deploy_blocked_flying)
	_resolve_deploy_overlaps()
	for _repair_round in range(2):
		if _repair_deploy_coherency(blocked_normal, blocked_flying):
			_resolve_deploy_overlaps()
		else:
			break
	face_army_at_enemy()   # the cleanup nudged models; the human may have placed more since


## Drain BOTH queues (the one-click full deploy, the headless/batch path, and the out-of-units
## fill-up) and finish. Scouts still land in their band — the drain keeps the phase ORDER.
func deploy_remaining() -> Dictionary:
	var placed_any := deploy_pending() > 0 or deploy_scouts_pending() > 0
	while deploy_next_one() != null:
		pass
	while deploy_next_scout() != null:
		pass
	if not placed_any:
		deploy_finish()   # deploy_army on an empty army / re-press: still safe to (re)settle
	return {"deployed": int(_deploy_alt.get("deployed", 0)), "reserved": ambush_reserve.size(),
		"seed": int(_deploy_alt.get("seed", 0))}


## Drain only the MAIN queue (the human clicked "keine Einheiten mehr" during the main phase —
## the opponent deploys the rest; scouts stay for the scout phase).
func deploy_remaining_main() -> int:
	var n := 0
	while deploy_next_one() != null:
		n += 1
	return n


## Drain only the SCOUT queue (the human clicked "keine mehr" during the scout phase).
func deploy_remaining_scouts() -> int:
	var n := 0
	while deploy_next_scout() != null:
		n += 1
	return n


## Post-deploy COHERENCY repair (live-test Bug 20 root cause): the overlap cleanup's individual
## terrain nudges could leave ONE straggler >1" from its unit (a 21-model flyer unit started the
## game torn and stayed torn all game). At deployment placement is free — every model outside its
## unit's largest link component is re-placed onto the nearest legal free ring spot around the
## component, so no AI unit ever STARTS the game out of coherency.
## Brief deploycoh: the repair's re-placed stragglers must stay inside the unit's deployment zone
## and at least base_r + 1" from every table edge. Static kill switch (false = the shipped
## byte-identical path) so tests can pin both behaviours and the field can revert.
static var repair_in_zone := true


func _repair_deploy_coherency(blocked_normal: Callable, blocked_flying: Callable) -> bool:
	# EVERY AI-controlled slot, not just the side deploying right now (verification run 4): the SECOND
	# deploy's overlap cleanup can nudge a FIRST side's model back out of chain — the repair after the
	# later deploy re-heals both. Human slots are never touched (the player places his own models).
	# Because the pass crosses slots, each record NAMES its unit's own seat (data.slot) — the acting
	# slot would book the other side's repairs on the deployer's account.
	var forced_any := false
	var ai_slots: Array = difficulty_by_slot.keys()
	if ai_slots.is_empty():
		ai_slots = [ai_slot]
	var repair_units: Array = []
	for slot in ai_slots:
		repair_units += army_manager.get_game_units_for_player(int(slot))
	for u in repair_units:
		var unit := u as GameUnit
		if unit == null or unit.get_alive_count() == 0 or unit_in_reserve(unit) or _is_regiment(unit):
			continue
		if unit.has_method("is_attached") and unit.is_attached():
			continue
		var blocked := blocked_flying if (unit.has_special_rule("Strider") or unit.has_special_rule("Flying")) else blocked_normal
		var base_r := _deploy_base_radius(_deploy_models(unit))
		var unit_moved := false
		for _pass in range(8):   # each pass re-links one straggler or shrinks the span one step
			var ms := _moving_models(unit)
			if ms.size() <= 1 or unit_coherent_now(unit):
				break
			var pts := _positions_of(ms)
			var comp := _largest_link_component_world(_moving_shapes_at(ms, pts))
			var in_comp := {}
			for ci in comp:
				in_comp[int(ci)] = true
			var moved_one := false
			for i in range(ms.size()):
				if in_comp.has(i):
					continue
				var spot := _deploy_ring_spot(ms, pts, comp, i, blocked, true, unit, base_r)
				if spot == Vector3.INF:
					# Packed zone — FORCE contact beside the group (overlap allowed, terrain-legal);
					# the caller's follow-up resolve pass separates to contact, chain-preserving.
					spot = _deploy_ring_spot(ms, pts, comp, i, blocked, false, unit, base_r)
					if spot != Vector3.INF:
						forced_any = true
				if spot != Vector3.INF:
					var node: Node3D = (ms[i] as ModelInstance).node
					if node != null and is_instance_valid(node):
						node.global_position = Vector3(spot.x, node.global_position.y, spot.z)
						moved_one = true
			if not moved_one and in_comp.size() == ms.size():
				# SPREAD case (diagnosis run 8): link-coherent but wider than the max_chain span —
				# pull the farthest-out model to a forced contact spot beside the innermost one;
				# every pass shrinks the span until the unit passes its own gate.
				var anchor := MoveIntent.anchor_of(pts)
				var far_i := 0
				var near_j := 0
				var dmax := -1.0
				var dmin := INF
				for i in range(ms.size()):
					var dd: float = anchor.distance_to(pts[i])
					if dd > dmax:
						dmax = dd
						far_i = i
					if dd < dmin:
						dmin = dd
						near_j = i
				if far_i != near_j:
					var spot2 := _deploy_ring_spot(ms, pts, [near_j], far_i, blocked, false, unit, base_r)
					if spot2 != Vector3.INF:
						var node2: Node3D = (ms[far_i] as ModelInstance).node
						if node2 != null and is_instance_valid(node2):
							node2.global_position = Vector3(spot2.x, node2.global_position.y, spot2.z)
							moved_one = true
							forced_any = true
			if moved_one:
				unit_moved = true
				_broadcast_positions(unit)
				record_decision({"kind": "deploy", "unit": unit.get_name(),
					"rule": "Deploy coherency repair: stragglers re-placed into chain range of the unit's largest group (%s — a unit never starts torn)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
					"candidates": [], "chosen": "straggler re-placed", "why": "deploy left a model out of coherency",
					"data": {"pass": _pass, "slot": int(unit.unit_properties.get("player_id", 0))}})
			else:
				# Nothing placeable — make the failure VISIBLE (audits read this) instead of a silent break.
				record_decision({"kind": "deploy", "unit": unit.get_name(),
					"rule": "Deploy coherency repair FAILED: no free linked ring spot for the remaining straggler(s)",
					"candidates": [], "chosen": "still torn", "why": "deploy repair found no legal spot",
					"data": {"pass": _pass, "models": ms.size(), "comp": comp.size(),
						"stragglers": ms.size() - comp.size(),
						"slot": int(unit.unit_properties.get("player_id", 0))}})
				break   # avoid spinning
		if repair_in_zone and unit_moved:
			# Brief deploycoh: a repair may push the unit's own footprint AGAINST a table-edge wall.
			# Re-check the boxed verdict on the unit's NEW centroid; boxed -> say so, then ONE more
			# straggler pass biased toward the zone's forward edge. Two attempts, then stop.
			var cen := MoveIntent.anchor_of(_positions_of(_moving_models(unit)))
			if _deploy_footprint_boxed(Vector2(cen.x, cen.z), _deploy_footprint_offsets(unit), base_r):
				record_decision({"kind": "deploy", "unit": unit.get_name(),
					"rule": "Deploy coherency repair: re-check after the re-place — the unit's own footprint landed boxed at a table edge",
					"candidates": [], "chosen": "repair left the unit boxed",
					"why": "the repair moved the unit against a table-edge wall",
					"data": {"slot": int(unit.unit_properties.get("player_id", 0))}})
				var zone: Rect2 = _deploy_zone_of.get(unit, Rect2())
				var fwd_y := zone.position.y if absf(zone.position.y) < absf(zone.end.y) else zone.end.y
				_repair_once_toward_forward(unit, blocked, base_r, fwd_y)
	return forced_any


## Nearest legal free spot for straggler `idx` on rings around the component's models: linked
## (edge gap ≤ chain), terrain-legal for this unit, and free of EVERY on-table base.
func _deploy_ring_spot(ms: Array, pts: Array, comp: Array, idx: int, blocked: Callable,
		require_free: bool = true, zone_unit: GameUnit = null, zone_base_r := 0.0,
		forward_y := INF) -> Vector3:
	var r_i := model_base_radius_m(ms[idx] as ModelInstance)
	var straggler: Vector3 = pts[idx]
	var best := Vector3.INF
	var best_fwd := INF
	# Component models nearest to the straggler first — the smallest legal correction wins.
	var order := comp.duplicate()
	order.sort_custom(func(a, b) -> bool:
		return straggler.distance_to(pts[int(a)]) < straggler.distance_to(pts[int(b)]))
	for cj in order:
		var j := int(cj)
		var r_j := model_base_radius_m(ms[j] as ModelInstance)
		var centre: Vector3 = pts[j]
		# Two ring radii (both inside the 1" link band) × 24 angles — a crowded deploy cluster often
		# has exactly one free notch, and 12 coarse angles missed it (verification run 3: the repair
		# fixed one straggler, then broke off silently with the unit still torn).
		for slack_in in [0.5, 0.85]:
			var ring: float = r_i + r_j + float(slack_in) * INCHES_TO_METERS
			for step in range(24):
				var ang := TAU * float(step) / 24.0
				var cand := Vector3(centre.x + cos(ang) * ring, straggler.y, centre.z + sin(ang) * ring)
				# Zone + table-edge gate (brief deploycoh): a re-placed straggler stays inside its unit's
				# deployment zone and at least base_r + 1" off every table edge. The gate runs in FORCED
				# mode too — overlap is the one allowance, never off-zone or off-table.
				if repair_in_zone and zone_unit != null \
						and not _repair_spot_in_zone(zone_unit, Vector2(cand.x, cand.z), zone_base_r):
					continue
				# FORCED mode (require_free=false) is the last resort and skips BOTH gates: the component
				# itself already stands in/at that terrain (the "least blocked" deploy fallback), and the
				# caller's follow-up resolve pass settles overlap — a torn unit is worse than either.
				if require_free:
					if blocked.is_valid() and bool(blocked.call(Vector2(cand.x, cand.z))):
						continue
					if not _deploy_spot_free(cand, r_i, ms[idx] as ModelInstance):
						continue
				if is_finite(forward_y):
					var fwd := absf(cand.z - forward_y)
					if fwd < best_fwd:
						best_fwd = fwd
						best = cand
					continue
				return cand
	return best if is_finite(forward_y) else Vector3.INF


## D6a: which deployment distance gate a placement breaks, "" when none. `models`, `enemy` and
## `friends` are [{"pos": Vector2, "radius": float}] (world metres), `markers` [Vector2]. Distances
## are base edge to base edge; a marker is a point. `friends` empty = the side's FIRST unit, which is
## free of the friend gate (R12a).
static func gate_violation(gates: Dictionary, models: Array, enemy: Array, friends: Array, markers: Array) -> String:
	var gap: float = float(gates.get("min_from_enemy_in", 0.0))
	if gap > 0.0:
		for m in models:
			for e in enemy:
				if _gate_edge_gap(m, e) <= gap * INCHES_TO_METERS:
					return "must be more than %s\" from enemy units" % _gate_in(gap)
	var near: float = float(gates.get("min_from_marker_in", 0.0))
	if near > 0.0:
		for m in models:
			for mk in markers:
				if (m["pos"] as Vector2).distance_to(mk as Vector2) - float(m["radius"]) <= near * INCHES_TO_METERS:
					return "must be more than %s\" from the objective" % _gate_in(near)
	var reach: float = float(gates.get("max_from_friend_in", 0.0))
	if reach > 0.0 and not friends.is_empty():
		for m in models:
			for f in friends:
				if _gate_edge_gap(m, f) <= reach * INCHES_TO_METERS:
					return ""
		return "must be within %s\" of a friendly unit" % _gate_in(reach)
	return ""


static func _gate_edge_gap(a: Dictionary, b: Dictionary) -> float:
	return (a["pos"] as Vector2).distance_to(b["pos"] as Vector2) - float(a["radius"]) - float(b["radius"])


static func _gate_in(v: float) -> String:
	return str(int(v)) if is_equal_approx(v, floorf(v)) else "%.1f" % v


## Live bases of one slot's units on the table as [{"pos", "radius"}], optionally without one unit.
func bases_of_slot(slot: int, except_unit: GameUnit = null, non_scout_only: bool = false,
		non_vanguard_only: bool = false) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(slot):
		var gu := u as GameUnit
		if gu == null or gu == except_unit or gu.get_alive_count() <= 0 or unit_in_reserve(gu):
			continue
		if non_scout_only and unit_has_scout(gu):
			continue
		if non_vanguard_only and unit_has_vanguard(gu):
			continue
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var p := mi.node.global_position
				out.append({"pos": Vector2(p.x, p.z), "radius": model_base_radius_m(mi)})
	return out


## Zone + table-edge legality of a repair spot (brief deploycoh): the spot must sit inside the
## unit's recorded deployment zone (`_deploy_zone_of`, set by `_deploy_place_id` — no record, e.g.
## a scout band, means the ZONE rule is skipped but the table rule never is) and its centre at
## least base_r + 1" from every table edge.
func _repair_spot_in_zone(unit: GameUnit, p: Vector2, base_r: float) -> bool:
	if _deploy_zone_of.has(unit) and not (_deploy_zone_of[unit] as Rect2).has_point(p):
		return false
	if _deploy_zone_of.has(unit) and _deploy_zone_test.is_valid() and not bool(_deploy_zone_test.call(p)):
		return false   # D5: the catalog zone shape (a disc), not only its bounding rect
	var margin := base_r + INCHES_TO_METERS
	var h := _table_half_extents()
	return absf(p.x) <= h.x - margin and absf(p.y) <= h.y - margin


## Second repair attempt (brief deploycoh): the boxed re-check found the FIRST repair drove the
## unit's own footprint against a table-edge wall. ONE more straggler pass, biased toward the
## zone's forward edge, to pull the unit's centre back into free space. Bounded: a single pass.
func _repair_once_toward_forward(unit: GameUnit, blocked: Callable, base_r: float,
		forward_y: float) -> void:
	var ms := _moving_models(unit)
	if ms.size() <= 1 or unit_coherent_now(unit):
		return
	var pts := _positions_of(ms)
	var comp := _largest_link_component_world(_moving_shapes_at(ms, pts))
	var in_comp := {}
	for ci in comp:
		in_comp[int(ci)] = true
	var moved := false
	for i in range(ms.size()):
		if in_comp.has(i):
			continue
		var spot := _deploy_ring_spot(ms, pts, comp, i, blocked, true, unit, base_r, forward_y)
		if spot == Vector3.INF:
			continue
		var node: Node3D = (ms[i] as ModelInstance).node
		if node != null and is_instance_valid(node):
			node.global_position = Vector3(spot.x, node.global_position.y, spot.z)
			moved = true
	if moved:
		_broadcast_positions(unit)
		record_decision({"kind": "deploy", "unit": unit.get_name(),
			"rule": "Deploy coherency repair: stragglers re-placed into chain range of the unit's largest group (%s — a unit never starts torn)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "straggler re-placed", "why": "deploy left a model out of coherency",
			"data": {"attempt": 2, "slot": int(unit.unit_properties.get("player_id", 0))}})


## No on-table base (any unit, any side) overlaps a base of radius `r` at `cand` — placement-free test.
func _deploy_spot_free(cand: Vector3, r: float, moving: ModelInstance) -> bool:
	for pid in [human_slot, ai_slot]:
		for u in army_manager.get_game_units_for_player(pid):
			var gu := u as GameUnit
			if gu == null:
				continue
			var members: Array = [gu]
			if gu.has_method("get_attached_heroes"):
				members = members + gu.get_attached_heroes()
			for mem in members:
				for m in (mem as GameUnit).get_alive_models():
					var mi := m as ModelInstance
					if mi == moving or mi.node == null or not is_instance_valid(mi.node):
						continue
					var gap := Vector2(cand.x - mi.node.global_position.x, cand.z - mi.node.global_position.z).length()
					if gap < r + model_base_radius_m(mi) + 0.002:
						return false
	return true


## Post-deploy absolute overlap cleanup (field-test finding 3 — "ZERO overlapping bases after every AI
## move/deploy"). Each non-regiment on-table unit is un-stacked as a RIGID WHOLE-UNIT translation (all its
## models shifted by one vector via SeparationResolver, escape-scan-guaranteed) so it clears every other
## on-table base WITHOUT disturbing its own formation — a per-model push here would spread the compact deploy
## grid and break the unit's coherency (self-play v4 lesson). A few Gauss-Seidel sweeps let a cluster settle;
## a model the shift lands in forbidden terrain is nudged out individually (rare — deployment already avoids
## terrain). Regiments keep their rigid tray. Uses the REAL base shapes the audit measures.
var _deploy_zone_of := {}   # unit -> Rect2 (world XZ): the zone this unit MUST stay inside through cleanup
## Re-Deployment executed for this game (once per game). NML-949: today only accidentally safe
## because a foreign game_phase gate hides it; loosen that gate and it becomes exploitable — so
## it persists like the rest. Kept in the match rule state, not on this node, since the
## controller is rebuilt on an AI-slot change and dropped on a load.
var _redeploy_done: bool:
	get:
		var rs: Dictionary = army_manager.rule_state if army_manager != null else _rule_state_fallback
		return bool(rs.get("redeploy_done", false))
	set(value):
		if army_manager != null:
			army_manager.rule_state["redeploy_done"] = value
		else:
			_rule_state_fallback["redeploy_done"] = value
const REDEPLOY_MIN_GAIN_IN := 3.0     # re-place only when the new spot is at least this much nearer a marker


## Re-Deployment (wave 7 — official text: "After all other units are deployed (excluding units
## that were set aside), you may remove up to two friendly units from the table and deploy them
## again."): the AI deployed blind to the human's final arrangement — the game-start transition
## IS the rule's counter-deploy moment. Re-places up to max_units carriers whose recorded zone
## now offers a spot >= REDEPLOY_MIN_GAIN_IN closer to an objective. Returns [{unit, gain_in}].
func redeployment_pass() -> Array:
	var out: Array = []
	if _redeploy_done or army_manager == null:
		return out
	_redeploy_done = true
	var carriers: Array = []
	for u in army_manager.get_game_units_for_player(ai_slot):
		var gu := u as GameUnit
		if gu == null or gu.get_alive_count() <= 0 or unit_in_reserve(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		if RulesRegistry.unit_rule_active(gu, "Re-Deployment") and _deploy_zone_of.has(gu):
			carriers.append(gu)
	if carriers.is_empty():
		return out
	var max_units := int(RulesRegistry.unit_param(carriers[0], "Re-Deployment", "max_units", 2))
	var no_block := func(_p: Vector2) -> bool: return false
	for gu in carriers:
		if out.size() >= max_units:
			break
		var unit := gu as GameUnit
		var zone: Rect2 = _deploy_zone_of[unit]
		var radius := _deploy_footprint_radius(unit)
		var footprint := _deploy_footprint_offsets(unit)
		var base_r := _deploy_base_radius(_deploy_models(unit))
		var ignores_terrain: bool = unit.has_special_rule("Strider") or unit.has_special_rule("Flying")
		var blocked: Callable = _deploy_blocked_flying if ignores_terrain else _deploy_blocked_normal
		if not blocked.is_valid():
			blocked = no_block
		# Occupied = every OTHER on-table unit's footprint (both sides — current, post-arrangement truth).
		var occupied: Array = []
		for o in army_manager.get_all_game_units():
			var ou := o as GameUnit
			if ou == null or ou == unit or ou.get_alive_count() <= 0 or unit_in_reserve(ou):
				continue
			occupied.append({"pos": Vector2(unit_centre(ou).x, unit_centre(ou).z),
				"radius": _deploy_footprint_radius(ou)})
		var spot := AiDeployment.best_spot(zone, _deploy_objectives, occupied, radius, blocked, 0.025, radius, footprint, base_r)
		if spot == Vector2.INF:
			continue
		var cur := Vector2(unit_centre(unit).x, unit_centre(unit).z)
		var gain_m := _nearest_objective_dist_m(cur) - _nearest_objective_dist_m(spot)
		var gain_in := gain_m / INCHES_TO_METERS
		if gain_in < REDEPLOY_MIN_GAIN_IN:
			continue
		_place_unit_at(unit, spot, true)
		record_decision({"kind": "deploy", "unit": unit.get_name(),
			"rule": "Re-Deployment: after all other units are deployed, remove up to two friendly units and deploy them again",
			"candidates": [], "chosen": "re-placed %.1f\" nearer a marker" % gain_in,
			"why": "counter-deploy at game start", "data": {"gain_in": snappedf(gain_in, 0.1)}})
		out.append({"unit": unit, "gain_in": gain_in})
	if not out.is_empty():
		_resolve_deploy_overlaps()
	return out


func _nearest_objective_dist_m(p: Vector2) -> float:
	var best := INF
	for obj in _deploy_objectives:
		best = minf(best, p.distance_to(obj as Vector2))
	return best


## Whether every base of `cfg` sits fully inside the unit's recorded deploy zone (edge-aware:
## centre inset by its base radius). Units without a recorded zone (human, Vanguard-pushed,
## Ambush arrivals) are unconstrained.
func _deploy_cfg_in_zone(unit: GameUnit, models: Array, cfg: Array) -> bool:
	if not _deploy_zone_of.has(unit):
		return true
	var zone: Rect2 = _deploy_zone_of[unit]
	for i in range(cfg.size()):
		var p: Vector3 = cfg[i]
		var r := model_base_radius_m(models[i] as ModelInstance)
		if p.x - r < zone.position.x or p.x + r > zone.end.x \
				or p.z - r < zone.position.y or p.z + r > zone.end.y:
			return false
		if _deploy_zone_test.is_valid() and not bool(_deploy_zone_test.call(Vector2(p.x, p.z))):
			return false   # D5: the catalog zone shape, not only its bounding rect
	return true


## Minimal rigid shift that re-contains every base in the recorded zone (Vector2.ZERO when already
## inside or unconstrained). The cleanup applies it AFTER its pushes, so zone legality is restored
## as a whole-unit translation (formation intact) — Bug 8: the cleanup walked units out of the zone.
func _deploy_zone_reshift(unit: GameUnit, models: Array, cfg: Array) -> Vector2:
	if not _deploy_zone_of.has(unit):
		return Vector2.ZERO
	var zone: Rect2 = _deploy_zone_of[unit]
	var shift := Vector2.ZERO
	for i in range(cfg.size()):
		var p: Vector3 = cfg[i]
		var r := model_base_radius_m(models[i] as ModelInstance)
		shift.x = maxf(shift.x, zone.position.x - (p.x - r + shift.x))
		shift.x = minf(shift.x, zone.end.x - (p.x + r + shift.x))
		shift.y = maxf(shift.y, zone.position.y - (p.z - r + shift.y))
		shift.y = minf(shift.y, zone.end.y - (p.z + r + shift.y))
	if _deploy_zone_test.is_valid():
		# D5: a non-rectangular zone — walk the whole unit toward the zone's centre in 0.25" steps
		# until every base centre passes the shape test (convex zones; bounded).
		var to_centre := (zone.get_center() - Vector2(cfg[0].x, cfg[0].z) - shift).normalized() * 0.25 * INCHES_TO_METERS
		for _step in range(80):
			var all_in := true
			for i in range(cfg.size()):
				var q: Vector3 = cfg[i]
				if not bool(_deploy_zone_test.call(Vector2(q.x + shift.x, q.z + shift.y))):
					all_in = false
					break
			if all_in:
				break
			shift += to_centre
	return shift


func _resolve_deploy_overlaps() -> void:
	if army_manager == null:
		return
	for _sweep in range(OVERLAP_GATE_PASSES):
		for u in army_manager.get_all_game_units():
			var unit := u as GameUnit
			if unit == null or unit.get_alive_count() <= 0 or unit_in_reserve(unit):
				continue
			if _is_regiment(unit) or (unit.has_method("is_attached") and unit.is_attached()):
				continue
			var models := _moving_models(unit)
			if models.is_empty():
				continue
			var cfg: Array = _positions_of(models)
			# (a) INTERNAL: separate the unit's OWN overlapping bases just to contact (a tight deploy grid can
			# pack a large-based model into its neighbour). Pushing only to edge ≈ 0 keeps every pair within the
			# 1" coherency link, so it never spreads the unit out of coherency (unlike an unbounded per-model push).
			var own_shapes := _moving_shapes_at(models, cfg)
			for _p in range(OVERLAP_GATE_PASSES):
				for i in range(own_shapes.size()):
					var others: Array = []
					for j in range(own_shapes.size()):
						if j != i:
							others.append(own_shapes[j])
					SeparationResolver.resolve_overlaps([own_shapes[i]], others)
			for i in range(cfg.size()):
				var oc: Vector2 = (own_shapes[i] as SeparationChecker.BaseShape).center
				cfg[i] = Vector3(oc.x, (cfg[i] as Vector3).y, oc.y)
			# (b) EXTERNAL: shift the WHOLE unit as one rigid item to clear every OTHER unit's bases — one
			# translation, formation intact (a per-model external push would spread the grid out of coherency).
			var shapes := _moving_shapes_at(models, cfg)
			var delta := SeparationResolver.resolve_overlaps(shapes, _external_obstacle_shapes(unit))
			# Wall clamp (watch-loop bug 12a, deploy flavour): a rigid whole-unit shift must not drag ANY
			# model through a ruin/container wall — drop the shift entirely then (overlap debt stays for
			# the next sweep; a wall-tunnelled deploy is worse than a millimetre of overlap).
			if delta.length() > 0.0005:
				var walls := _rest_walls()
				for i in range(cfg.size()):
					var p0: Vector3 = cfg[i]
					if MovementPlanner.path_crosses_wall(Vector2(p0.x, p0.z), Vector2(p0.x + delta.x, p0.z + delta.y), walls):
						delta = Vector2.ZERO
						break
			for i in range(cfg.size()):
				var p: Vector3 = cfg[i]
				cfg[i] = _project_out_forbidden_world(Vector3(p.x + delta.x, p.y, p.z + delta.y),
					model_base_radius_m(models[i] as ModelInstance))
			# (c) The per-model terrain-out above pushes each base out of terrain by its own EDGE (finding 6), so
			# it can nudge two own bases into overlap. Re-separate the unit's OWN bases to contact so deploy NEVER
			# leaves an intra-unit stack (field-test finding 3) — a deploy overlap would otherwise persist every
			# round, because each move's coherency-shorten retreats toward the (overlapping) deploy START.
			var reshapes := _moving_shapes_at(models, cfg)
			for _q in range(OVERLAP_GATE_PASSES):
				for i in range(reshapes.size()):
					var others2: Array = []
					for j in range(reshapes.size()):
						if j != i:
							others2.append(reshapes[j])
					SeparationResolver.resolve_overlaps([reshapes[i]], others2)
			for i in range(cfg.size()):
				var rc: Vector2 = (reshapes[i] as SeparationChecker.BaseShape).center
				cfg[i] = Vector3(rc.x, (cfg[i] as Vector3).y, rc.y)
			# (d) ZONE containment (Bug 8): the pushes above are zone-blind — if any base ended outside
			# the unit's recorded deploy zone, shift the WHOLE unit minimally back in (formation intact),
			# unless that shift would drag a model through a wall (then keep the overlap-free positions —
			# a zone nick is the lesser illegality and the next sweep retries).
			if not _deploy_cfg_in_zone(unit, models, cfg):
				var zshift := _deploy_zone_reshift(unit, models, cfg)
				if zshift != Vector2.ZERO:
					var zwalls := _rest_walls()
					var wall_ok := true
					for i in range(cfg.size()):
						var p0: Vector3 = cfg[i]
						if MovementPlanner.path_crosses_wall(Vector2(p0.x, p0.z),
								Vector2(p0.x + zshift.x, p0.z + zshift.y), zwalls):
							wall_ok = false
							break
					if wall_ok:
						for i in range(cfg.size()):
							var p1: Vector3 = cfg[i]
							cfg[i] = Vector3(p1.x + zshift.x, p1.y, p1.z + zshift.y)
			_apply_model_positions(models, cfg)


## Deploy footprint wall-bisect test (watch-loop bug 12c): a chosen spot whose formation GRID is cut by a
## ruin/container wall (models on both sides) starts the unit split in half — it then wedges through the
## gap all game (render act006: 4 models above, 6 below the wall). Any neighbour LINK of the footprint
## crossing a wall segment = bisected. Cheap: pairs within one grid pitch only, walls cached per frame.
func _deploy_footprint_bisected(spot: Vector2, footprint: Array, base_r: float) -> bool:
	var walls := _rest_walls()
	if walls.is_empty() or footprint.size() <= 1:
		return false
	var link_max := base_r * 3.0 + 0.03   # one grid pitch + slack
	for i in range(footprint.size()):
		for j in range(i + 1, footprint.size()):
			var a: Vector2 = spot + (footprint[i] as Vector2)
			var b: Vector2 = spot + (footprint[j] as Vector2)
			if a.distance_to(b) > link_max:
				continue
			if MovementPlanner.path_crosses_wall(a, b, walls):
				return true
	return false


const DEPLOY_EXIT_REACH_M := 0.3048        # one 12" move: the ray a base must be able to slide along
const DEPLOY_EXIT_DIRS := 16
const DEPLOY_EXIT_CLEARANCE_PAD_M := 0.005  # below the 2 cm deploy wall margin: the base starts clear


## Deploy exit test (maintainer test game 2026-09-21): a Tactical Walker was set down between two ruin
## walls whose opening was narrower than its base and stayed boxed all game — the spot was legal for
## every deploy check (floor, walls at 2 cm, no bisect) and illegal for every move. A spot is vetoed
## when the unit's bases cannot slide one full move in ANY of 16 compass directions without the base
## edge clipping a wall — the movement planner's own swept-disc wall test at the moving base's
## clearance. Straight rays only: a cramped-but-escapable spot may be vetoed (conservative — the
## next-best spot is taken), a spot with no straight 12" exit is boxed for a base that cannot pass
## its walls. Mirrored in the core's deployment (footprint_boxed).
func _deploy_footprint_boxed(spot: Vector2, footprint: Array, base_r: float) -> bool:
	var walls := _rest_walls()
	if walls.is_empty():
		return false
	var offsets: Array = footprint if not footprint.is_empty() else [Vector2.ZERO]
	var clearance := base_r + DEPLOY_EXIT_CLEARANCE_PAD_M
	for k in range(DEPLOY_EXIT_DIRS):
		var ang := TAU * float(k) / float(DEPLOY_EXIT_DIRS)
		var ray := Vector2(cos(ang), sin(ang)) * DEPLOY_EXIT_REACH_M
		var clear := true
		for off in offsets:
			var p: Vector2 = spot + (off as Vector2)
			for w in walls:
				if MovementPlanner._wall_blocks(p, p + ray, MovementPlanner._wall_a(w), MovementPlanner._wall_b(w), clearance):
					clear = false
					break
			if not clear:
				break
		if clear:
			return false
	return true


const AMBUSH_MIN_ENEMY_DIST_M := 0.2286   # OPR: Ambush arrivals deploy MORE THAN 9" from enemy units
const INFILTRATE_MIN_ENEMY_DIST_M := 0.0762   # Bug 26 (army-book Infiltrate, API-verified): "Counts as
                                              # having Ambush, but may be deployed anywhere over 3" away
                                              # from enemy units" — 3" (not 9") arrival ring.


## Per-unit Ambush-arrival no-go radius from enemies: 3" for Infiltrate, 9" for plain Ambush (Bug 26).
## NML-937: the 3" is DATA now — v3.5.3's "may be deployed anywhere over 3\" away from enemy units"
## rides the registry's `min_enemy_dist_in`, so a book that ever moves the ring moves it here too.
## The constant stays as the fallback, which keeps a missing map byte-identical to the shipped 3".
## Infiltrate-family ALIASES (Surprise Attack, "grants": "Infiltrate" in the maps) count too — and
## an alias entry's own `min_enemy_dist_in` wins (aofr Surprise Attack: 1").
func _reserve_min_enemy_dist_m(unit: GameUnit) -> float:
	if unit == null or (not unit.has_special_rule(RULE_INFILTRATE) and not _carries_infiltrate_alias(unit)):
		return AMBUSH_MIN_ENEMY_DIST_M
	var fallback_in := INFILTRATE_MIN_ENEMY_DIST_M / INCHES_TO_METERS
	return float(RulesRegistry.best_primitive_param(unit, RULE_INFILTRATE, "min_enemy_dist_in", fallback_in)) * INCHES_TO_METERS


## Whether `unit` carries a NON-literal registry alias under the Infiltrate primitive that claims the
## reserve family (counts_as / grants) — e.g. Surprise Attack. A mechanics-only primitive stamp is
## NOT a claim (NML-1115's false-positive lesson).
static func _carries_infiltrate_alias(unit: GameUnit) -> bool:
	for e in RulesRegistry.unit_rules_of_primitive(unit, RULE_INFILTRATE):
		var ed := e as Dictionary
		if str(ed["name"]) != RULE_INFILTRATE and RulesRegistry.params_claim_ambush(ed.get("params", {}) as Dictionary):
			return true
	return false


## The battle-log line for one free placement, naming the BOOK entry that granted it.
static func _vanguard_note(unit: GameUnit) -> String:
	return "%s: %s takes its free 9\" placement after deploying" % [RulesRegistry.primitive_book_name(unit, "Vanguard"), unit.get_name()]


## Vanguard's forward push: candidate spots along the toward-table-centre line at 100/75/50/25% of the
## 9" placement, first legal one wins ({} checks: own-army occupied rings, blocking terrain under every
## model of the footprint, no wall-bisect). Returns the original spot when nothing forward is legal.
func _vanguard_push(unit: GameUnit, spot: Vector2, zone: Rect2, occupied: Array, blocked: Callable,
		radius: float, footprint: Array, base_r: float) -> Vector2:
	var fwd := Vector2.ZERO - zone.get_center()
	if fwd.length() < 0.001:
		return spot
	fwd = fwd.normalized()
	var push_m := float(RulesRegistry.unit_param(unit, "Vanguard", "place_in", 9.0)) * INCHES_TO_METERS
	for frac in [1.0, 0.75, 0.5, 0.25]:
		var cand := spot + fwd * (push_m * float(frac))
		if _deploy_spot_clear(cand, occupied, blocked, radius, footprint, base_r):
			return cand
	return spot


## The EPOCH_16 Vanguard FREE placement (sweeps A/C fix — "After this model is deployed, it may
## be placed anywhere fully within 9\" of its position"): a FREE choice within the radius, not
## the directional push toward the table centre (that law stays for the recorded corpora below
## the gate). THE SCAN LAW — the core's `vanguard_free_place` (deployment.rs) mirrored
## line-for-line, every float boundary included, or recorded games diverge: 0.025 m candidates
## over the disc's bounding box (scalar-ctor `Rect2` so the f64 arithmetic narrows at the same
## boundary, repeated `+= step` in f64, `<= end + 0.0001` bounds, candidates narrowed like the
## `Vector2` ctor, y-outer/x-inner — `best_spot`'s own scan law). Admissible = the base fits the
## radius (`distance_to + base_r <= push_m + 0.0001` — "fully within" honest), the centre stays
## on the table (the repo's own movement-bound law: half extents minus BOUNDS_MARGIN_M), and
## `_deploy_spot_clear` passes. The CURRENT spot is scored FIRST; a candidate wins on a STRICT
## `<` of the nearest-objective distance (first minimum in scan order) — the unit only moves
## when a legal spot is strictly closer to the nearest objective.
func _vanguard_free_place(spot: Vector2, objectives: Array, occupied: Array, blocked: Callable,
		radius: float, footprint: Array, base_r: float, push_m: float) -> Vector2:
	var half := _table_half_extents()
	var hx: float = half.x - BOUNDS_MARGIN_M
	var hy: float = half.y - BOUNDS_MARGIN_M
	var bounds := Rect2(spot.x - push_m, spot.y - push_m, 2.0 * push_m, 2.0 * push_m)
	var best := spot
	var best_score := _vanguard_objective_dist(spot, objectives, bounds)
	var end := bounds.end
	var y: float = bounds.position.y
	while y <= end.y + 0.0001:
		var x: float = bounds.position.x
		while x <= end.x + 0.0001:
			var cand := Vector2(x, y)
			if absf(cand.x) <= hx and absf(cand.y) <= hy \
					and cand.distance_to(spot) + base_r <= push_m + 0.0001 \
					and _deploy_spot_clear(cand, occupied, blocked, radius, footprint, base_r):
				var score := _vanguard_objective_dist(cand, objectives, bounds)
				if score < best_score:
					best_score = score
					best = cand
			x += 0.025
		y += 0.025
	return best


## The free placement's score: the nearest objective's table-plane distance
## (Vector2.distance_to, the f32 law), the bounding box's centre when no
## objective exists — the core's `nearest_objective_distance` verbatim.
func _vanguard_objective_dist(p: Vector2, objectives: Array, bounds: Rect2) -> float:
	if objectives.is_empty():
		return p.distance_to(bounds.get_center())
	var best_d := INF
	for o in objectives:
		best_d = minf(best_d, p.distance_to(o as Vector2))
	return best_d


## Whether a deploy spot is legal for a unit's footprint: clear of the occupied rings, every model of
## the formation off blocking terrain, and the formation not wall-bisected (the deploy invariants).
func _deploy_spot_clear(spot: Vector2, occupied: Array, blocked: Callable, radius: float,
		footprint: Array, base_r: float) -> bool:
	for o in occupied:
		var od := o as Dictionary
		if spot.distance_to(od["pos"]) < radius + float(od["radius"]):
			return false
	if blocked.is_valid():
		for off in footprint:
			if bool(blocked.call(spot + (off as Vector2))):
				return false
	return not _deploy_footprint_bisected(spot, footprint, base_r)


## Hit & Run (army-book, grill round 2 cut C — official text: "Once per round, units where all models
## have this rule may move by up to 3\" after shooting or being in melee."): the AI's post-attack step,
## EV-scored through the SAME position machinery as normal moves (the grill decision) at a 3" band —
## the cover/objective/threat channels pick the spot; the fallback steps straight away from the nearest
## enemy (kiting). Once per ROUND (unit_properties["hit_and_run_round"], consumed only when it actually
## moves). Returns true when the unit moved; the caller logs the battle-log line. Human bearers move
## manually (free movement).
const HIT_AND_RUN_MOVE_IN := 3.0
## The Hit & Run family name `unit` ITSELF carries for this trigger ("" = none): its own rules only.
func _hit_and_run_pick(unit: GameUnit, after_shoot: bool) -> String:
	if unit == null or army_manager == null or unit.is_destroyed() or unit.get_alive_count() <= 0:
		return ""
	# Full rule OR the matching half-variant (autonomous wave 2026-07-19: "Hit & Run Shooter" fires
	# only after shooting, "Hit & Run Fighter" only after melee). EXACT names — has_special_rule
	# matches by prefix, so a Shooter unit must never pass as the full rule (the Ferocious lesson).
	var rule := ""
	if AiEv.has_exact_rule(unit, "Hit & Run") and RulesRegistry.unit_rule_active(unit, "Hit & Run"):
		rule = "Hit & Run"
	else:
		var half := "Hit & Run Shooter" if after_shoot else "Hit & Run Fighter"
		if AiEv.has_exact_rule(unit, half) and RulesRegistry.unit_rule_active(unit, half):
			rule = half
	if rule.is_empty():
		# Coverage wave: DATA aliases of the full rule (Harassing, Guerrilla — byte-identical text)
		# via the generic primitive layer; the "after" param scopes half-variants if a book adds one.
		for e in RulesRegistry.unit_rules_of_primitive(unit, "Hit & Run"):
			var ed := e as Dictionary
			var n := str(ed["name"])
			if n.begins_with("Hit & Run"):
				continue
			var after := str((ed.get("params", {}) as Dictionary).get("after", ""))
			if after.is_empty() or (after == "shoot") == after_shoot:
				rule = n
				break
	return rule


## UX-19 (F10, ruling D-PERMODEL): from EPOCH_73_V36 EVERY model must carry the family, living joined heroes
## included (they move with the host); a unit where only some do stays put and leaves the refusal line in
## `last_hit_and_run_note` for main.gd's battle log. Below it the host's own rules decide alone, as before.
## The core's twin: sim.rs `hit_and_run_mixed`.
var last_hit_and_run_note: String = ""
## Rules 3.6 (A6b, lead 11:17): a HUMAN bearer makes the post-shoot step by dragging, so the table
## needs the same permission test without the AI's automatic move. True = this drag IS the one
## per-round Hit & Run step (stamps the round); the caller logs and lets the drop stand.
func hit_and_run_drag_allowed(unit: GameUnit, distance_in: float, after_shoot := true) -> bool:
	if unit == null or army_manager == null or unit.is_destroyed() or unit.get_alive_count() <= 0:
		return false
	var rule := _hit_and_run_pick(unit, after_shoot)
	if rule.is_empty():
		return false
	# UX-19 rule, human side: from 73 every model (living joined heroes included) must carry it.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		for h in unit.get_attached_heroes():
			var hero := h as GameUnit
			if hero != null and hero.get_alive_count() > 0 and _hit_and_run_pick(hero, after_shoot).is_empty():
				last_hit_and_run_note = "%s: %s stays put - not every model in the unit has the rule" % [rule, unit.get_name()]
				return false
	var move_in := float(RulesRegistry.unit_param(unit, rule, "move_in", HIT_AND_RUN_MOVE_IN))
	if distance_in > move_in + 0.05:
		return false
	var round_no := _current_round()
	if int(unit.unit_properties.get("hit_and_run_round", -1)) == round_no:
		return false   # one shared per-round use, same stamp the AI step writes
	unit.unit_properties["hit_and_run_round"] = round_no
	return true


func hit_and_run_move(unit: GameUnit, after_shoot: bool = true) -> bool:
	last_hit_and_run_note = ""
	if unit == null or army_manager == null or unit.is_destroyed() or unit.get_alive_count() <= 0:
		return false
	var rule := _hit_and_run_pick(unit, after_shoot)
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		var carriers := 0 if rule.is_empty() else 1
		var models := 1
		for h in unit.get_attached_heroes():
			var hero := h as GameUnit
			if hero != null and hero.get_alive_count() > 0:
				models += 1
				carriers += 0 if _hit_and_run_pick(hero, after_shoot).is_empty() else 1
		if carriers > 0 and carriers < models:
			last_hit_and_run_note = "Hit & Run: %s stays put - not every model in the unit has the rule" % unit.get_name()
			return false
	if rule.is_empty():
		return false
	var round_no := _current_round()
	if int(unit.unit_properties.get("hit_and_run_round", -1)) == round_no:
		return false   # one shared per-round use (a both-halves bearer is hypothetical — documented)
	var move_in := float(RulesRegistry.unit_param(unit, rule, "move_in", HIT_AND_RUN_MOVE_IN))
	var centre := unit_centre(unit)
	var enemy := _nearest_enemy_of(unit)
	var obj_pos := _nearest_uncontrolled_objective(centre, unit)
	var has_obj: bool = obj_pos != NO_OBJECTIVE
	var moved := false
	if _position_solver_active() and enemy != null:
		var weapons := _unit_weapons(unit)
		var archetype := AiEv.classify(weapons, AiEv.ctx_for(unit, false, 0))
		var sol := _solve_position(unit, enemy, weapons, archetype, move_in, move_in, obj_pos, has_obj,
			AiDecision.Toward.OBJECTIVE if has_obj else AiDecision.Toward.ENEMY, false)
		if bool(sol.get("used", false)):
			_move_toward(unit, sol.get("goal", centre) as Vector3, move_in, false)
			moved = true
	if not moved and enemy != null:
		_move_away(unit, unit_centre(enemy), move_in)
		moved = true
	if moved:
		unit.unit_properties["hit_and_run_round"] = round_no
		# DS-HR1 (lead ruling): a unit that stepped away has MOVED this round — the core stamps moved_round on its
		# Hit & Run step (sim.rs tray_hit_and_run), so Entrenched / Artillery / the stationary reads agree.
		_sync_unit_latch(unit, "moved_round", round_no)
		record_decision({"kind": "move", "unit": unit.get_name(),
			"rule": "Hit & Run: once per round, up to 3\" after shooting or being in melee — EV-scored spot, else a step away from the nearest enemy",
			"candidates": [], "chosen": "hit-and-run %.0f\"" % move_in, "why": "hit-and-run step",
			"data": {"round": round_no}})
	return moved


# === Teleport / Ethereal — the before-attack reposition (design #816, PR 1, table side) =========
# Official text (Teleport): "Once per activation, before attacking, you may place this model
# anywhere fully within 3\" of its position when using Advance/Charge actions, or fully within
# 6\" ... when using Rush actions." Common shape (design §1): dice-free discretionary
# reposition, ONCE per activation, AFTER the move/charge and BEFORE the strike; the anchor is
# the POST-MOVE position (coordinator decision on §5). The cap is keyed by NAME: every other
# Teleport-primitive name (Ethereal) is flat 6" — its params carry 0.0 bonuses that must never
# read as "no reposition".
const TELEPORT_EV_MARGIN := 0.5   # the fixed "may" margin: take the reposition only when the
#                                   best scored landing beats staying by at least this much

static func teleport_cap_in(rule: String, rush: bool) -> float:
	return 6.0 if rule != "Teleport" or rush else 3.0

## The bearer's rule NAME (the #782 read): the base name first, then a Teleport-primitive DATA
## alias (Ethereal). "" = the unit carries no teleport family name and never repositions.
static func teleport_rule_name(unit: GameUnit) -> String:
	if RulesRegistry.unit_rule_active(unit, "Teleport"):
		return "Teleport"
	for te in RulesRegistry.unit_rules_of_primitive(unit, "Teleport"):
		if str((te as Dictionary)["name"]) != "Teleport":
			return str((te as Dictionary)["name"])
	return ""

## PURE: the fixed probe set (design §3) around the post-move centre, every probe clamped to the
## cap circle: toward the nearest objective, away from the nearest threat, and (into cover) the
## first cap-circle bearing whose terrain gives cover. Probe 0 is "stay" — the margin scores
## against it. `cover_at` invalid (headless) skips the cover probe.
static func teleport_candidates(from: Vector2, cap_m: float, objective: Vector2, has_obj: bool,
		threat: Vector2, has_threat: bool, cover_at: Callable) -> Array:
	var out: Array = [from]
	if has_obj:
		out.append(from + (objective - from).limit_length(cap_m))
	if has_threat:
		out.append(from + (from - threat).normalized() * cap_m)
	if cover_at.is_valid():
		for k in range(8):
			var p := from + Vector2.from_angle(TAU * float(k) / 8.0) * cap_m
			if bool(cover_at.call(p)):
				out.append(p)
				break
	return out

## The policy probe (design §3, decisions 1-3): EV-score the candidate set with the SAME
## move-EV terms the position solver ranks by (AiPosition._evaluate — shot EV, cover, exposure,
## objective pull) and take the best only when it beats STAYING by TELEPORT_EV_MARGIN.
## Refusals are NAMED (rules-must-log). Returns {rule, used, why} (+ "to": Vector2 metres).
func teleport_decision(unit: GameUnit, rush: bool) -> Dictionary:
	var rule := teleport_rule_name(unit)
	if rule.is_empty():
		return {"rule": "", "used": false, "why": "no Teleport/Ethereal name on the unit"}
	if bool(unit.unit_properties.get("teleport_used_this_activation", false)):
		return {"rule": rule, "used": false, "why": "latch set — once per activation"}
	var cap_m := teleport_cap_in(rule, rush) * INCHES_TO_METERS
	var centre := unit_centre(unit)
	var from := Vector2(centre.x, centre.z)
	var yy := centre.y
	var own_r := _deploy_footprint_radius(unit)
	var zones := _spacing_zones_world(unit, own_r, null)
	var cover_at := func(pt: Vector2) -> bool:
		return terrain_type_at.is_valid() \
			and TerrainRules.gives_cover(int(terrain_type_at.call(Vector3(pt.x, yy, pt.y))))
	# The existing placement-legality test, called as-is (no shared-signature change): table
	# bounds, forbidden/wall terrain, and the live spacing zones (no overlap) — the SAME three
	# checks _solve_position gates its candidate set with.
	var legal_at := func(pt: Vector2) -> bool:
		var w := Vector3(pt.x, yy, pt.y)
		if _clamp_to_bounds(w).distance_to(w) > 0.0005 or _world_forbidden(w, own_r):
			return false
		for z in zones:
			if ((z as Dictionary)["c"] as Vector2).distance_to(pt) < float((z as Dictionary)["r"]):
				return false
		return true
	var obj := _nearest_uncontrolled_objective(centre, unit)
	var enemy := _nearest_enemy_of(unit)
	var thr := Vector2.INF
	var threats: Array = []
	if enemy != null:
		var ec := unit_centre(enemy)
		thr = Vector2(ec.x, ec.z)
		threats = [{"centre": thr, "range_in": float(AiArchetype.max_range_inches(_unit_weapons(enemy)))}]
	var obj2 := Vector2.INF
	var objective: Dictionary = {}
	if obj != NO_OBJECTIVE:
		obj2 = Vector2(obj.x, obj.z)
		objective = {"pos": obj2, "to_objective": true}
	var toward := thr if thr != Vector2.INF else (obj2 if obj2 != Vector2.INF else from)
	var los := func(_a: Vector2, _b: Vector2) -> bool: return true
	var ev_at := func(pt: Vector2) -> Dictionary:
		return AiPosition._evaluate(pt, from, toward, 1.0 / INCHES_TO_METERS, 0.0, false, [], {},
			0.0, [], threats, objective, los, cover_at, Callable())
	var stay: Dictionary = ev_at.call(from)
	var best_score := float(stay["ev"]) + float(stay["loc"]) + TELEPORT_EV_MARGIN
	var best := {}
	for pt: Vector2 in teleport_candidates(from, cap_m, obj2, obj2 != Vector2.INF,
			thr, thr != Vector2.INF, cover_at):
		if pt == from or not bool(legal_at.call(pt)):
			continue
		var e: Dictionary = ev_at.call(pt)
		if float(e["ev"]) + float(e["loc"]) > best_score:
			best_score = float(e["ev"]) + float(e["loc"])
			best = e
	if best.is_empty():
		return {"rule": rule, "used": false, "why": "no legal landing beats staying by the fixed margin"}
	return {"rule": rule, "used": true, "to": best["pos"], "why": "EV margin met"}


## Repel Ambushers (army-book, grill round 2 cut B — official text: "Enemy units using Ambush must be
## set up over 12\" away from this model's unit."): the arrival no-go radius (metres) an ENEMY unit
## projects onto arriving Ambushers — 0 for a unit without the rule. Registry-tuned distance.
const REPEL_AMBUSHERS_DIST_IN := 12.0
static func repel_ambush_dist_m(enemy: GameUnit) -> float:
	if enemy == null or not RulesRegistry.unit_rule_active(enemy, "Repel Ambushers"):
		return 0.0
	return float(RulesRegistry.unit_param(enemy, "Repel Ambushers", "min_dist_in", REPEL_AMBUSHERS_DIST_IN)) * INCHES_TO_METERS


# === Ambush variants, wave 1 (army-book rules, GF 3.5.2 / registry-tuned) ======================
#
# EXACT rule names everywhere below. GameUnit.has_special_rule matches by PREFIX, and both
# "Ambush Beacon" and "Ambush Re-Deployment" begin with "Ambush" — so the prefix reader answered
# true for their carriers and unit_has_ambush pulled them off the table into reserve, although
# both deploy NORMALLY (the Ferocious / Reanimation prefix lesson).
const RULE_AMBUSH := "Ambush"
const RULE_INFILTRATE := "Infiltrate"
const RULE_AMBUSH_BEACON := "Ambush Beacon"
const RULE_RAPID_AMBUSH := "Rapid Ambush"
const RULE_AMBUSH_REDEPLOY := "Ambush Re-Deployment"


## Whether `gu` carries EXACTLY `rule_name` — on its own rule line or through an item/upgrade grant.
## (The import folds granted rules into special_rules; the item_grants read is belt-and-braces for
## lists that predate that folding.) Ratings are stripped, so "Ambush(2)" still matches "Ambush".
static func unit_carries_rule(gu: GameUnit, rule_name: String) -> bool:
	if gu == null or rule_name.is_empty():
		return false
	for r in gu.get_special_rules():
		var n: String = (str((r as Dictionary).get("name", "")) if r is Dictionary else str(r))
		if RulesRegistry.base_rule_name(n) == rule_name:
			return true
	for granted_list in (gu.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			if RulesRegistry.base_rule_name(str(granted)) == rule_name:
				return true
	return false


# --- Ambush Beacon ---------------------------------------------------------------------------
# Official text: "Friendly units using Ambush may ignore distance restrictions from enemies if they
# are deployed within 6" of this model."
# MAINTAINER RULING: "distance restrictions" is PLURAL — inside the circle EVERY enemy distance
# restriction falls away, the base 9" (3" Infiltrate) arrival ring AND an enemy's Repel Ambushers
# 12". The waiver is keyed to the beacon MODEL, not to its unit.
const AMBUSH_BEACON_RADIUS_IN := 6.0
## A beacon this close to a spot that did NOT get the waiver is still NAMED (rules-must-log: a
## silently unapplied rule reads exactly like a broken one).
const AMBUSH_BEACON_NOTICE_IN := 12.0
const BEACON_EPS_M := 0.0005   # 0.5 mm ruler tolerance so "within 6\"" is not lost to float noise


## Waiver radius (metres) a beacon carrier projects — registry-tuned (params carry beacon_in = 6).
static func beacon_radius_m(carrier: GameUnit) -> float:
	return float(RulesRegistry.unit_param(carrier, RULE_AMBUSH_BEACON, "beacon_in",
		AMBUSH_BEACON_RADIUS_IN)) * INCHES_TO_METERS


## Every live beacon MODEL of `slot` that stands ON the table: [{pos: Vector2, radius_m, unit}].
## A carrier still held in Ambush reserve, or riding inside a transport, projects nothing — it is not
## on the table and the rule measures from the model. NOTE: an upgrade is recorded per UNIT (item
## grants carry no model index), so every model of a carrier projects the circle; for the usual
## single-model beacon carrier that is exact, for a squad it is the honest over-approximation.
func beacon_points(slot: int) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(slot):
		var gu := u as GameUnit
		if gu == null or gu.get_alive_count() <= 0 or unit_in_reserve(gu):
			continue
		if not unit_carries_rule(gu, RULE_AMBUSH_BEACON):
			continue
		if army_manager.transport_of(gu) != null:
			continue
		var r := beacon_radius_m(gu)
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var p := mi.node.global_position
				out.append({"pos": Vector2(p.x, p.z), "radius_m": r, "unit": gu.get_name()})
	return out


## PURE: the NEAREST beacon to `pos` — {name, dist_in, radius_in, covered}; {} when there is none.
## `covered` is the waiver itself: the position lies within that beacon's radius.
static func beacon_cover(pos: Vector2, beacons: Array) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for b in beacons:
		var bd := b as Dictionary
		var d: float = pos.distance_to(bd["pos"] as Vector2)
		if d >= best_d:
			continue
		best_d = d
		var r := float(bd.get("radius_m", AMBUSH_BEACON_RADIUS_IN * INCHES_TO_METERS))
		best = {"name": str(bd.get("unit", "beacon")), "dist_in": d / INCHES_TO_METERS,
			"radius_in": r / INCHES_TO_METERS, "covered": d <= r + BEACON_EPS_M}
	return best


## PURE: gap (inches) from `pos` to the nearest enemy entry of an arrival's `enemy_positions` list
## (Vector2 or {pos, pad_m} — the pad is the enemy model's base radius, so this is edge-true). INF
## when the list is empty. Used for the beacon log line ("lands X.X\" from the enemy").
static func nearest_enemy_gap_in(pos: Vector2, enemy_positions: Array) -> float:
	var best := INF
	for e in enemy_positions:
		var p: Vector2 = (e as Dictionary)["pos"] if e is Dictionary else (e as Vector2)
		var pad: float = float((e as Dictionary).get("pad_m", 0.0)) if e is Dictionary else 0.0
		best = minf(best, maxf(0.0, pos.distance_to(p) - pad))
	return best if best == INF else best / INCHES_TO_METERS


# --- Rapid Ambush ----------------------------------------------------------------------------
# Official text: "Counts as having Ambush, but may be deployed at the start of any round, including
# the first." MAINTAINER RULING: the AI plays this by the book and MAY arrive in round 1 — a
# specific army rule beats the general solo guideline "reserves arrive from round 2".

## The EARLIEST round a reserve unit may arrive in: 1 with Rapid Ambush, 2 for base Ambush /
## Infiltrate (GF/AoF v3.5.1 p.13 "any round after the first").
static func ambush_earliest_round(gu: GameUnit) -> int:
	return 1 if unit_carries_rule(gu, RULE_RAPID_AMBUSH) else 2


## Whether a held reserve unit may arrive in `round_number` RIGHT NOW. An Ambush Re-Deployment unit
## carries an exact return date (ambush_return_round) and arrives in THAT round only — not earlier
## ("at the beginning of the next round") and not later (it is not a fresh reserve choice).
static func may_arrive_this_round(gu: GameUnit, round_number: int) -> bool:
	if gu == null:
		return false
	if bool(gu.unit_properties.get("mission_reserve", false)):   # D8a: only after this round's winning roll
		return int(gu.unit_properties.get("mission_arrival_round", 0)) == round_number
	var due := int(gu.unit_properties.get("ambush_return_round", 0))
	if due > 0:
		return round_number == due
	return round_number >= ambush_earliest_round(gu)


## D8a — MISSION reserves (Attack & Defend: Rescue, Last Stand). The units a mission sets aside are
## flagged `mission_reserve` + `ambush_reserve` (off-table, never activatable) and arrive only on a
## winning die: from `from_round` on, each round every such unit rolls once and arrives on `arrive_on`+.

## How a mission reserve lands: {"zone_test": Callable(Vector2 metres) -> bool, "min_from_enemy_in",
## "min_from_marker_in"} (inches; a missing key = no such gate). Set by the round flow before the arrivals.
var _mission_arrival := {}


func mission_arrival_set(zone_test: Callable, gates: Dictionary) -> void:
	_mission_arrival = {"zone_test": zone_test, "min_from_enemy_in": float(gates.get("min_from_enemy_in", 0.0)),
		"min_from_marker_in": float(gates.get("min_from_marker_in", 0.0))}


## The AI's still-queued MAIN units, taken off the queue (what its phases did not deploy).
func deploy_take_queue() -> Array:
	var queue: Array = _deploy_alt.get("queue", [])
	var all_units: Array = _deploy_alt.get("all_units", [])
	var out: Array = []
	for id in queue:
		out.append(all_units[int(id)])
	queue.clear()
	return out


## Set `units` aside as mission reserves; the AI's join its paced arrival list, a human's are held by the flag.
func mission_reserve_set(units: Array) -> void:
	for u in units:
		var gu := u as GameUnit
		if gu == null:
			continue
		gu.unit_properties["ambush_reserve"] = true
		gu.unit_properties["mission_reserve"] = true
		if int(gu.unit_properties.get("player_id", 0)) == ai_slot and not ambush_reserve.has(gu):
			ambush_reserve.append(gu)


## Roll the round's arrival die once for every held mission reserve of `slot` (from `from_round` on):
## `die` is Callable() -> int (the real tray in a game). Returns [{unit, roll, arrives}] in held order.
func mission_arrival_rolls(slot: int, round_number: int, from_round: int, arrive_on: int, die: Callable) -> Array:
	var out: Array = []
	if round_number < from_round or army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(slot):
		var gu := u as GameUnit
		if gu == null or gu.is_destroyed() or not bool(gu.unit_properties.get("mission_reserve", false)) \
				or not bool(gu.unit_properties.get("ambush_reserve", false)):
			continue
		var roll: int = int(die.call())
		var ok: bool = roll >= arrive_on
		gu.unit_properties["mission_arrival_round"] = round_number if ok else 0
		out.append({"unit": gu, "roll": roll, "arrives": ok})
	return out


## How many of the AI's held reserves could arrive in `round_number` (the round-start gate: with
## nothing eligible the whole arrival beat is skipped instead of logging an empty pass).
func ambush_reserve_ready(round_number: int) -> int:
	var n := 0
	for u in ambush_reserve:
		var gu := u as GameUnit
		if gu != null and int(gu.unit_properties.get("player_id", 0)) != ai_slot:
			continue   # NML-1002: both-AI shares the array — count the ACTIVE side only
		if gu != null and gu.get_alive_count() > 0 and may_arrive_this_round(gu, round_number):
			n += 1
	return n


## How many of the HUMAN's held reserves could arrive in `round_number` (same gate, other side).
func human_reserve_ready(round_number: int) -> int:
	var n := 0
	for u in human_reserve_units():
		if may_arrive_this_round(u as GameUnit, round_number):
			n += 1
	return n


# --- Ambush Re-Deployment --------------------------------------------------------------------
# Official text: "Once per game, when a unit where all models have this rule ends its activation, you
# may immediately remove it from the table (dropping any objectives it might hold within 1"), and
# deploy it as if it had Ambush at the beginning of the next round."

## The AI's threat band for the withdraw decision: an enemy this close can charge it next round.
const AMBUSH_REDEPLOY_THREAT_IN := 12.0
## An objective this close counts as held/contested by the unit — walking off it throws the mission.
const AMBUSH_REDEPLOY_OBJECTIVE_IN := 3.0


## Whether every model of `gu` — attached heroes included — carries Ambush Re-Deployment. A joined
## hero WITHOUT the rule locks the whole unit out ("a unit where ALL models have this rule").
static func unit_all_models_ambush_redeploy(gu: GameUnit) -> bool:
	if gu == null or not unit_carries_rule(gu, RULE_AMBUSH_REDEPLOY):
		return false
	if gu.has_method("get_attached_heroes"):
		for h in gu.get_attached_heroes():
			var hero := h as GameUnit
			if hero != null and hero.get_alive_count() > 0 and not unit_carries_rule(hero, RULE_AMBUSH_REDEPLOY):
				return false
	return true


## Whether `gu` may use its Ambush Re-Deployment right now: the rule on every model, alive, on the
## table, and the once-per-game use still unspent.
static func can_ambush_redeploy(gu: GameUnit) -> bool:
	if gu == null or gu.is_destroyed() or gu.get_alive_count() <= 0:
		return false
	if bool(gu.unit_properties.get("ambush_redeploy_used", false)) or unit_in_reserve(gu):
		return false
	if gu.has_method("is_attached") and gu.is_attached():
		return false   # an attached hero has no activation of its own — its host decides
	return unit_all_models_ambush_redeploy(gu)


## PURE AI policy (documented heuristic, deliberately simple): withdraw when the unit is NOT sitting
## on a marker it would hand over, and it is under pressure — Shaken, or an enemy inside the 12"
## charge band. Holding ground beats a re-entry, and a safe unit gains nothing by leaving.
static func ambush_redeploy_ai_wants(nearest_enemy_in: float, holds_objective: bool, shaken: bool) -> bool:
	if holds_objective:
		return false
	return shaken or nearest_enemy_in <= AMBUSH_REDEPLOY_THREAT_IN


## The AI's withdraw decision for `gu` with the board's real inputs:
## {use, nearest_enemy_in, holds_objective, shaken, why}.
func ambush_redeploy_ai_decision(gu: GameUnit) -> Dictionary:
	var gap := INF
	var enemy := _nearest_enemy_of(gu)
	if enemy != null:
		gap = nearest_melee_gap_in(gu, enemy)
	var holds := false
	var centre := unit_centre(gu)
	for o in _deploy_objectives:
		if Vector2(centre.x, centre.z).distance_to(o as Vector2) <= AMBUSH_REDEPLOY_OBJECTIVE_IN * INCHES_TO_METERS:
			holds = true
			break
	var use := ambush_redeploy_ai_wants(gap, holds, gu.is_shaken)
	var why := "no pressure — staying"
	if holds:
		why = "holds a marker within %d\" — staying" % int(AMBUSH_REDEPLOY_OBJECTIVE_IN)
	elif use:
		why = "Shaken — leaving" if gu.is_shaken else "enemy %.1f\" away (charge band) — leaving" % gap
	return {"use": use, "nearest_enemy_in": gap, "holds_objective": holds, "shaken": gu.is_shaken, "why": why}


## Execute the withdrawal: the unit leaves the table into Ambush reserve and is DUE back at the start
## of the next round (arrive_one_ambush_unit honours ambush_return_round exactly). The once-per-game
## use is burned here. Returns the round the unit is due back in, or 0 when it may not use the rule.
##
## Carried objective markers: the rule says "dropping any objectives it might hold within 1\"" — our
## missions only ever have STATIC markers seized at round end (seize_objectives), never carried ones,
## so there is nothing to drop. TODO: when carry-the-relic missions ship, release the carried marker
## here before the unit leaves.
##
## Transports: the cargo travels with its transport. The existing reserve machinery already carries
## it — an embarked unit is inside the hull (not on the table) and only the transport holds a reserve
## flag — so the once-per-game use rides on the rule-bearing unit and the cargo simply comes along.
func ambush_redeploy_withdraw(gu: GameUnit, round_no: int) -> int:
	if not can_ambush_redeploy(gu):
		return 0
	_sync_unit_latch(gu, "ambush_redeploy_used", true)
	gu.unit_properties["ambush_reserve"] = true
	var due: int = round_no + 1
	_sync_unit_latch(gu, "ambush_return_round", due)
	gu.unit_properties.erase("ambush_arrived_round")   # a fresh arrival re-stamps the objective lock
	if int(gu.unit_properties.get("player_id", 0)) == ai_slot and not ambush_reserve.has(gu):
		ambush_reserve.append(gu)   # the AI's paced arrival list is its own truth (human side: the flag)
	record_decision({"kind": "deploy", "unit": gu.get_name(),
		"rule": "Ambush Re-Deployment: once per game, at the end of its activation the unit leaves the table and returns as if it had Ambush next round",
		"candidates": [], "chosen": "withdraw", "why": "re-deployment withdrawal",
		"data": {"round": round_no, "returns_round": due}})
	return due


## OPR Ambush (GF/AoF Advanced Rules v3.5.1 p.13): reserved units arrive at the start of ANY round after
## the first, placed by the same deploy rules (near the nearest objective, avoiding blocked terrain,
## reusing the context stashed by deploy_army) but strictly MORE THAN 9" from any enemy. A unit with no
## legal spot on a crowded table stays in reserve for a LATER round (the p.13 "any round after the first").
## Batch form (kept for headless tests): loops the paced per-unit arrival. `arrival_zone` is the whole
## table; `enemy_positions` are enemy unit centres in table XZ. Returns {arrived (count), arrived_units,
## still_reserved}.
func arrive_ambush_reserve(arrival_zone: Rect2, enemy_positions: Array, beacons: Array = []) -> Dictionary:
	var occupied: Array = []
	var round_no: int = army_manager.current_round if army_manager != null else 1
	var arrived: Array = []
	while true:
		var u := arrive_one_ambush_unit(arrival_zone, enemy_positions, occupied, round_no, beacons)
		if u == null:
			break
		arrived.append(u)
	return {"arrived": arrived.size(), "arrived_units": arrived, "still_reserved": ambush_reserve.size()}


## Bring in the NEXT reserve Ambush unit that has a legal spot — the PACED arrival step (field-test
## finding 4: arrival must be its own announced, camera-focused, paused beat, one unit at a time, not a
## silent simultaneous drop). Places the unit >9" from every enemy (AMBUSH_MIN_ENEMY_DIST_M), near an
## objective, out of blocking terrain (reusing the deploy context), then:
##   • clears its `ambush_reserve` flag so it becomes ACTIVATABLE this same round — arriving from Ambush is
##     DEPLOYMENT, NOT an activation (GF/AoF v3.5.1 p.13; field-test finding 5: the unit could act again);
##   • stamps `ambush_arrived_round` so seize_objectives can honour "Units that deploy via Ambush can't
##     seize or contest objectives on the round they deploy" (p.13).
## `occupied` accumulates placed footprints across calls (seeded once with the enemies' 9" no-go rings), so
## successive arrivals don't stack. Returns the arrived unit, or null when no remaining reserve unit fits
## right now (those stay reserved for a later round).
func arrive_one_ambush_unit(arrival_zone: Rect2, enemy_positions: Array, occupied: Array, round_no: int,
		beacons: Array = []) -> GameUnit:
	# NOTE (Bug 26): the enemy no-go rings are NO LONGER pre-seeded here at a fixed 9" — they are added
	# per-unit inside _try_place_reserve_unit at that unit's own ring (3" Infiltrate / 9" Ambush). `occupied`
	# now carries only ALREADY-PLACED unit footprints across calls.
	var remaining: Array = []
	var arrived: GameUnit = null
	for u in ambush_reserve:
		if u is GameUnit and int((u as GameUnit).unit_properties.get("player_id", 0)) != ai_slot:
			remaining.append(u)   # NML-1002: the other side's reserve waits for ITS beat
			continue
		var unit: GameUnit = u
		if unit == null or unit.get_alive_count() <= 0:
			continue   # a reserve unit destroyed before arrival is simply gone
		if arrived != null or not may_arrive_this_round(unit, round_no):
			# One arrival per call (the caller paces each), and a unit whose earliest round has not come
			# (base Ambush in round 1) or whose Re-Deployment return date is a different round waits.
			remaining.append(unit)
			continue
		if _try_place_reserve_unit(unit, arrival_zone, occupied, round_no, enemy_positions, beacons):
			arrived = unit
		else:
			remaining.append(unit)   # no legal spot this round — hold for a later one (p.13)
	ambush_reserve = remaining
	return arrived


## Place ONE reserve unit at a legal Ambush-arrival spot (GF/AoF v3.5.1 p.13): near an objective, out of
## blocking terrain (reusing the stashed deploy context), and — because the caller seeds `occupied` with the
## enemies' 9" no-go rings — strictly MORE THAN 9" from every enemy. On success clears the unit's reserve
## flag (activatable this round), stamps its arrival round (no seize/contest this round), appends its
## footprint to `occupied`, records the decision, and returns true. Returns false (the unit stays reserved)
## when no legal spot exists right now. Shared by the AI's paced arrival and the human's guided arrival.
##
## Ambush Beacon: `beacons` are the arriving side's own live beacon models (beacon_points). Their
## circles are tried FIRST and WITHOUT the enemy rings — that is the whole waiver, and trying them
## first is what makes the AI actually PLAY a rule it owns instead of only being allowed to. The
## normal ringed search stays the fallback. `last_arrival_note` carries the caller's battle-log line.
func _try_place_reserve_unit(unit: GameUnit, arrival_zone: Rect2, occupied: Array, round_no: int,
		enemy_positions: Array = [], beacons: Array = []) -> bool:
	last_arrival_note = ""
	var no_block := func(_p: Vector2) -> bool: return false
	var ignores_terrain: bool = unit.has_special_rule("Strider") or unit.has_special_rule("Flying")
	var blocked: Callable = _deploy_blocked_flying if ignores_terrain else _deploy_blocked_normal
	if not blocked.is_valid():
		blocked = no_block
	var radius := _deploy_footprint_radius(unit)
	var footprint := _deploy_footprint_offsets(unit)   # per-model footprint (finding 1)
	var base_r := _deploy_base_radius(_deploy_models(unit))
	var mission_land: bool = bool(unit.unit_properties.get("mission_reserve", false)) and not _mission_arrival.is_empty()
	var mission_zone: Callable = _mission_arrival.get("zone_test", Callable()) if mission_land else Callable()
	if mission_zone.is_valid():   # D8a: wholly inside the mission's arrival zone, every footprint base
		var inner := blocked
		var fp_offsets := footprint
		blocked = func(p: Vector2) -> bool:
			var outside: bool = not bool(mission_zone.call(p))
			for off in fp_offsets:
				outside = outside or not bool(mission_zone.call(p + off))
			return outside or bool(inner.call(p))
	# Ambush Beacon pass: land inside a friendly beacon's circle and EVERY enemy distance restriction is
	# waived (maintainer ruling — "distance restrictions", plural: the 9"/3" ring AND Repel Ambushers'
	# 12"), so the search runs against `occupied` alone (already-placed footprints / live bases). A box
	# corner outside the circle is rejected: only a spot truly within the radius is waived.
	for b in (beacons if not mission_land else []):   # a mission reserve has no beacon waiver
		var bd := b as Dictionary
		var bpos := bd["pos"] as Vector2
		var brad := float(bd.get("radius_m", AMBUSH_BEACON_RADIUS_IN * INCHES_TO_METERS))
		var bzone := Rect2(bpos - Vector2(brad, brad), Vector2(brad * 2.0, brad * 2.0)).intersection(arrival_zone)
		if bzone.size.x <= 0.0 or bzone.size.y <= 0.0:
			continue
		var bspot := AiDeployment.best_spot(bzone, _deploy_objectives, occupied, radius, blocked, 0.025, radius, footprint, base_r)
		if bspot == Vector2.INF or bspot.distance_to(bpos) > brad + BEACON_EPS_M:
			continue
		_finish_reserve_arrival(unit, bspot, occupied, radius, round_no)
		var gap_in := nearest_enemy_gap_in(bspot, enemy_positions)
		last_arrival_note = "Ambush Beacon: %s lands %s from the enemy — distance restrictions waived (within %d\" of %s)" % [
			unit.get_name(), ("%.1f\"" % gap_in if gap_in < INF else "clear"),
			int(round(brad / INCHES_TO_METERS)), str(bd.get("unit", "the beacon"))]
		record_decision({"kind": "deploy", "unit": unit.get_name(),
			"rule": "Ambush Beacon: friendly Ambushers deployed within %d\" of this model ignore distance restrictions from enemies" % int(round(brad / INCHES_TO_METERS)),
			"candidates": [], "chosen": "beacon drop", "why": "ambush arrival inside a friendly beacon circle",
			"data": {"round": round_no, "x_m": bspot.x, "z_m": bspot.y, "beacon": str(bd.get("unit", "")),
				"enemy_gap_in": (gap_in if gap_in < INF else -1.0)}})
		return true
	# Bug 26: this unit's enemy no-go rings at ITS OWN arrival distance (3" Infiltrate / 9" Ambush) —
	# added on top of the already-placed footprints in `occupied` so a mixed reserve arrives correctly.
	# Repel Ambushers (grill round 2 cut B): an enemy entry may be a Dictionary {pos, min_dist_m} —
	# its ring is the LARGER of the arriving unit's own distance and the enemy's projected one (the
	# rule's hard "must be set up over 12\" away" overrides even the 3" Infiltrate concession).
	var search_occupied: Array = occupied
	if mission_land:   # D8a: the markers' gate, as discs the search may not enter
		var g_marker: float = float(_mission_arrival.get("min_from_marker_in", 0.0)) * INCHES_TO_METERS
		if g_marker > 0.0:
			search_occupied = occupied.duplicate()
			for mk in _deploy_objectives:
				search_occupied.append({"pos": mk, "radius": g_marker})
	if not enemy_positions.is_empty():
		search_occupied = search_occupied.duplicate() if search_occupied == occupied else search_occupied
		var ring := _reserve_min_enemy_dist_m(unit)
		if mission_land:
			ring = float(_mission_arrival.get("min_from_enemy_in", 0.0)) * INCHES_TO_METERS
		for e in enemy_positions:
			if e is Dictionary:
				# pad_m = the enemy MODEL's base radius (maintainer field find: the ring is measured
				# closest point to closest point — the arriving side's spread is inside the caller's
				# footprint radius, the enemy's base edge rides in here).
				search_occupied.append({"pos": (e as Dictionary)["pos"],
					"radius": maxf(ring, float((e as Dictionary).get("min_dist_m", 0.0))) + float((e as Dictionary).get("pad_m", 0.0))})
			else:
				search_occupied.append({"pos": e, "radius": ring})
	var spot := AiDeployment.best_spot(arrival_zone, _deploy_objectives, search_occupied, radius, blocked, 0.025, radius, footprint, base_r)
	if spot == Vector2.INF:
		return false
	_finish_reserve_arrival(unit, spot, occupied, radius, round_no)
	# Rules-must-log (DAT-16a): an enemy's Repel Ambushers widened this arrival's no-go ring — name
	# the rule and the unit that carries it, or the placement reads as an unexplained push-out.
	var repel_note := _repel_ambush_note(unit, enemy_positions)
	if not repel_note.is_empty():
		last_arrival_note = repel_note if last_arrival_note.is_empty() else last_arrival_note + " · " + repel_note
	var min_in: int = roundi(_reserve_min_enemy_dist_m(unit) / INCHES_TO_METERS)
	# A beacon that stood near the chosen spot and did NOT apply is NAMED — a rule that quietly does
	# nothing reads exactly like a broken one (rules-must-log).
	var near := beacon_cover(spot, beacons)
	if not near.is_empty() and not bool(near["covered"]) and float(near["dist_in"]) <= AMBUSH_BEACON_NOTICE_IN:
		last_arrival_note = "Ambush Beacon: not used — %s landed %.1f\" from %s (the waiver needs %d\" or less)" % [
			unit.get_name(), float(near["dist_in"]), str(near["name"]), int(round(float(near["radius_in"])))]
	record_decision({"kind": "deploy", "unit": unit.get_name(),
		"rule": "%s Ambush (Infiltrate = 3\"): arrive start of a round after the first, >%d\" from enemies" % [OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)), min_in],
		"candidates": [], "chosen": "", "why": "ambush/infiltrate arrival (does not consume its activation)",
		"data": {"round": round_no, "x_m": spot.x, "z_m": spot.y, "min_enemy_in": min_in}})
	return true


## Rules-must-log (DAT-16a): the line an arrival owes when an enemy's wider Repel Ambushers ring
## steered it. Empty when no enemy entry carried a wider distance.
func _repel_ambush_note(unit: GameUnit, enemy_positions: Array) -> String:
	var wider := 0.0
	for e in enemy_positions:
		if e is Dictionary:
			wider = maxf(wider, float((e as Dictionary).get("min_dist_m", 0.0)))
	if wider <= 0.0 or army_manager == null:
		return ""
	var my_pid := int(unit.unit_properties.get("player_id", 0))
	var carriers: Array = []
	for u in army_manager.get_all_game_units():
		var gu := u as GameUnit
		if gu != null and gu != unit and gu.get_alive_count() > 0 and not unit_in_reserve(gu) \
				and int(gu.unit_properties.get("player_id", 0)) != my_pid and repel_ambush_dist_m(gu) > 0.0:
			carriers.append(gu.get_name())
	if carriers.is_empty():
		return ""
	return "Repel Ambushers: %s keeps %s's arrival outside its %d\" ring" % [
		", ".join(carriers), unit.get_name(), int(round(wider / INCHES_TO_METERS))]


## The shared tail of every reserve arrival: place the unit, book its footprint, clear the reserve flag
## (activatable this round — arriving from Ambush is DEPLOYMENT, not an activation) and stamp the
## arrival round (no seizing/contesting this round). Re-Deployment's return date is spent here.
func _finish_reserve_arrival(unit: GameUnit, spot: Vector2, occupied: Array, radius: float, round_no: int) -> void:
	_place_unit_at(unit, spot, true, AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT)
	occupied.append({"pos": spot, "radius": radius})
	unit.unit_properties["ambush_reserve"] = false
	# MP (online co-op): the table that ends the round, or runs the unit's next attack, is not always the one that closed the
	# last round, so the arrival stamp (the seize lock, Infiltrating / Ambushing bonuses) and the spent return date ride the wire.
	_sync_unit_latch(unit, "ambush_arrived_round", round_no)
	if unit.unit_properties.has("ambush_return_round"):
		_sync_unit_latch(unit, "ambush_return_round", null)
	unit.unit_properties.erase("mission_reserve")   # D8a: on the table now, an ordinary unit


# === Human Ambush reserves (field-test finding 5 — the game must ASK) ========================

## The human's units still HELD in Ambush reserve (off-table, undeployed). The `ambush_reserve` flag is the
## single truth for BOTH sides (unit_in_reserve); the AI keeps its own paced `ambush_reserve` LIST, while
## the human's reserves are queried on demand from the army. GF/AoF v3.5.1 p.13.
func human_reserve_units() -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(human_slot):
		var gu := u as GameUnit
		if gu != null and not gu.is_destroyed() and unit_in_reserve(gu):
			out.append(gu)
	return out


## Set aside the human's Ambush-rule units into reserve (GF/AoF v3.5.1 p.13: "May be set aside before
## deployment"), mirroring the AI's deploy_army handling so the human gets the same off-table reserve and
## round-2+ arrival prompt. Skips attached heroes (they deploy with their host) and already-reserved units.
## Returns the units newly set aside; the caller hides them + syncs. Idempotent.
func set_aside_human_ambush() -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_game_units_for_player(human_slot):
		var gu := u as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		if army_manager.transport_of(gu) != null:
			continue   # S1.5 (community #160): embarked cargo rides its transport's reserve
		if unit_has_ambush(gu):
			gu.unit_properties["ambush_reserve"] = true
			out.append(gu)
	return out


## B12 root (test game 2, "Ich wurde nicht abgefragt"): Ambush granted by an UPGRADE lives in
## item_grants, not in the unit's direct special_rules — has_special_rule missed it, so the unit was
## never set aside and the round-2 prompt had nothing to ask about. Direct rule OR item-granted.
##
## Wave 1 of the Ambush variants: the names are matched EXACTLY. has_special_rule matches by PREFIX,
## so an "Ambush Beacon" or "Ambush Re-Deployment" carrier passed this gate and was set aside off the
## table although both deploy normally. Rapid Ambush and Surprise Attack are the true aliases —
## "counts as having Ambush/Infiltrate" (the registry's claim decides, not the primitive stamp) —
## and only the arrival ROUND differs (ambush_earliest_round).
static func unit_has_ambush(gu: GameUnit) -> bool:
	if gu == null:
		return false
	if unit_carries_rule(gu, RULE_AMBUSH) or unit_carries_rule(gu, RULE_INFILTRATE) \
			or unit_carries_rule(gu, RULE_RAPID_AMBUSH):
		return true
	# Coverage wave (resolver audit): Ambush DATA aliases ("counts_as": Ambushing Piercing Shot …).
	# The CLAIM, not the primitive stamp alone: counts_as (Infiltrate, Infiltrate Aura, Rapid Ambush,
	# aofr Surprise Attack) or a family grant (gf/aof Surprise Attack → "grants": "Infiltrate").
	# Beacon / Re-Deployment / Ambushing Piercing Shot stamp the primitive without claiming the
	# family and stay OUT — the wave-1 tests pin that.
	for e in RulesRegistry.unit_rules_of_primitive(gu, RULE_AMBUSH) + RulesRegistry.unit_rules_of_primitive(gu, RULE_INFILTRATE):
		var ed := e as Dictionary
		if str(ed["name"]) != RULE_AMBUSH and str(ed["name"]) != RULE_INFILTRATE \
				and RulesRegistry.params_claim_ambush(ed.get("params", {}) as Dictionary):
			return true
	return false


## The reserve-alias claim of `gu`, for the rules-must-log arrival line: {rule, counts_as} when `gu`
## holds a NON-literal Ambush-family alias (Surprise Attack, …) — rule = the actual book name,
## counts_as = the family word its registry entry claims. {} for literal-only or non-carriers.
static func reserve_alias_claim(gu: GameUnit) -> Dictionary:
	if gu == null:
		return {}
	for e in RulesRegistry.unit_rules_of_primitive(gu, RULE_AMBUSH) + RulesRegistry.unit_rules_of_primitive(gu, RULE_INFILTRATE):
		var ed := e as Dictionary
		if str(ed["name"]) == RULE_AMBUSH or str(ed["name"]) == RULE_INFILTRATE:
			continue
		var p := ed.get("params", {}) as Dictionary
		if not RulesRegistry.params_claim_ambush(p):
			continue
		var family := str(p.get("counts_as", ""))
		if family.is_empty():
			family = str(p.get("grants", ""))
		return {"rule": str(ed["name"]), "counts_as": family}
	return {}


## Same item-grant-aware check for Scout (B9 scout phase).
static func unit_has_scout(gu: GameUnit) -> bool:
	if gu == null:
		return false
	if gu.has_special_rule("Scout"):
		return true
	for granted_list in (gu.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			if str(granted).split("(")[0].strip_edges() == "Scout":
				return true
	return false


## The Vanguard family test for the 3.6 gap (UX-14): the same registry gate the placement reads.
static func unit_has_vanguard(gu: GameUnit) -> bool:
	if gu == null:
		return false
	return RulesRegistry.unit_rule_active(gu, "Vanguard") \
		or not RulesRegistry.unit_rules_of_primitive(gu, "Vanguard").is_empty()


## B8 (test game 2, ambush landed ON own units): live per-model no-go footprints of EVERY standing
## unit on the table, both sides — the arrival search previously only repelled ENEMIES (the >9"
## ring), so a reserve unit could be placed straight onto its own army.
func occupied_from_live_bases() -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for u in army_manager.get_all_game_units():
		var gu := u as GameUnit
		if gu == null or gu.get_alive_count() <= 0 or unit_in_reserve(gu):
			continue
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var p := mi.node.global_position
				out.append({"pos": Vector2(p.x, p.z), "radius": model_base_radius_m(mi) + 0.005})
	return out


## Should the game PROMPT the human to deploy Ambush reserves? GF/AoF v3.5.1 p.13: reserve units MAY be
## deployed at the start of ANY round after the first. Pure decision so the trigger is unit-testable.
## `rapid_count` are the held reserves carrying Rapid Ambush ("may be deployed at the start of any
## round, INCLUDING THE FIRST") — with one of those the round-1 prompt is owed too.
static func should_prompt_human_ambush(round_number: int, undeployed_count: int, rapid_count: int = 0) -> bool:
	if undeployed_count <= 0:
		return false
	return round_number >= 2 or rapid_count > 0


## Guided arrival of ONE human Ambush-reserve unit (finding 5): seed `occupied` with the AI enemies' 9"
## no-go rings and place the unit >9" from them, near an objective, terrain-legal — the same legal core as
## the AI arrival. Returns true if placed (the caller reveals + syncs the unit). GF/AoF v3.5.1 p.13.
func arrive_human_reserve_unit(unit: GameUnit, arrival_zone: Rect2, enemy_positions: Array,
		occupied: Array, round_no: int, beacons: Array = []) -> bool:
	if unit == null or unit.get_alive_count() <= 0 or not unit_in_reserve(unit):
		return false
	# Bug 26: pass enemy_positions through so the ring uses the unit's own distance (3" Infiltrate / 9").
	return _try_place_reserve_unit(unit, arrival_zone, occupied, round_no, enemy_positions, beacons)


const DEPLOY_SPACING_M := 0.04   # compact deployment grid: model-centre spacing (~1.6", coherent)
const DEPLOY_COLS := 5           # models per rank in the deployment grid


## The models a deployment drop places: the unit's own alive models PLUS its attached heroes' — heroes
## deploy with their unit, in the same grid (coherency).
func _deploy_models(unit: GameUnit) -> Array:
	var out: Array = unit.get_alive_models()
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h != null:
				out = out + h.get_alive_models()
	return out


## Footprint radius of the COMPACT grid the unit takes at deployment (not its staging formation). Includes
## the outer models' BASE radius so the whole footprint — bases, not just centres — is measured for clear
## ground and spacing (field-test finding 1: a model centre cleared terrain but its base overlapped it).
func _deploy_footprint_radius(unit: GameUnit) -> float:
	var models: Array = _deploy_models(unit)
	var n: int = maxi(models.size(), 1)
	var cols: int = mini(n, DEPLOY_COLS)
	var rows: int = int(ceil(float(n) / float(DEPLOY_COLS)))
	var half_w: float = float(cols - 1) * DEPLOY_SPACING_M * 0.5
	var half_d: float = float(rows - 1) * DEPLOY_SPACING_M * 0.5
	return sqrt(half_w * half_w + half_d * half_d) + _deploy_base_radius(models) + 0.01


## The largest base radius (metres) among a unit's deployment models — the per-model base extent the
## footprint check inflates each grid cell by (SeparationChecker shape truth; 32 mm fallback).
## DEPLOYTHREAT: the envelope counter for `AiDeployment.best_spot`, or an invalid Callable when the
## term is off for this unit's seat. Enemy = every unit of another slot the AI deploy path has
## already placed; envelope radius = (advance band + longest weapon range + shooting bonus) inches,
## measured from the enemy's nearest model.
func _deploy_threat_cb(unit: GameUnit) -> Callable:
	if _dt_env < 0:
		_dt_env = 0
		var e := OS.get_environment("NML_DEPLOY_THREAT_IN")
		if e.is_valid_float() and float(e) > 0.0:
			deploy_threat_in = float(e)
			_dt_env = 1
		var se := OS.get_environment("NML_DEPLOY_THREAT_SEAT")
		if se.is_valid_int():
			deploy_threat_seat = int(se)
		deploy_threat_preset = OS.get_environment("NML_DEPLOY_THREAT_PRESET")
	if deploy_threat_in <= 0.0 or unit == null or army_manager == null:
		return Callable()
	var slot := int(unit.unit_properties.get("player_id", 0))
	if deploy_threat_seat != 0 and deploy_threat_seat != slot:
		return Callable()
	if deploy_threat_preset != "":
		var diff: SoloDifficulty = difficulty_by_slot.get(slot, null)
		if diff == null or diff.grade_name != deploy_threat_preset:
			return Callable()
	var envelopes: Array = []   # [positions: Array[Vector2], reach_m: float]
	for gu in army_manager.game_units.values():
		var eu := gu as GameUnit
		if eu == null or int(eu.unit_properties.get("player_id", 0)) == slot or not _deploy_zone_of.has(eu):
			continue
		var pts: Array = []
		for p3 in SoloController.alive_positions(eu):
			pts.append(Vector2((p3 as Vector3).x, (p3 as Vector3).z))
		if pts.is_empty():
			continue
		var bands: Dictionary = move_bands_for_unit(eu, movement_range)
		var reach_in := float(bands.get("advance", 6)) + float(AiArchetype.max_range_inches(_unit_weapons(eu))) \
				+ float(shooting_range_bonus(eu))
		envelopes.append([pts, reach_in * INCHES_TO_METERS])
	if envelopes.is_empty():
		return Callable()
	return func(p: Vector2) -> float:
		var n := 0
		for env in envelopes:
			var reach: float = env[1]
			for q in env[0]:
				if p.distance_to(q as Vector2) <= reach:
					n += 1
					break
		return float(n)


func _deploy_base_radius(models: Array) -> float:
	var r: float = SeparationChecker.DEFAULT_BASE_RADIUS_M
	for m in models:
		r = maxf(r, model_base_radius_m(m as ModelInstance))
	return r


## The model-local XZ offsets (metres, relative to the drop anchor) that the unit's models WILL occupy at
## deployment — the EXACT compact grid `_place_unit_at` builds, so the footprint check tests where each
## model actually lands. Empty for a regiment (its rigid tray reforms — the footprint circle covers it).
func _deploy_footprint_offsets(unit: GameUnit) -> Array:
	if _is_regiment(unit):
		return []
	var dm := _deploy_models(unit)
	var n: int = dm.size()
	var offsets: Array = []
	if n == 0:
		return offsets
	# SQUAREST grid + span-capped, base-aware spacing (coherency batch, deploy diagnosis runs 5-8):
	# the fixed 5-column/4cm grid (a) left 20-model units WIDER than the engine's own MAX_CHAIN
	# spread — link-coherent but a "Quatschformation" from the first second — and (b) OVERLAPPED
	# huge bases (4cm centre spacing < base diameter), which the contact separation then spread
	# right past the cap. Spacing adapts to the base, the grid to √n, and the whole footprint is
	# shrunk under the spread cap (contact floor) so a fresh deploy always passes its own gate.
	var base_r := _deploy_base_radius(dm)
	var spacing: float = maxf(DEPLOY_SPACING_M, 2.0 * base_r + 0.006)
	var cols: int = mini(n, DEPLOY_COLS) if n <= 2 * DEPLOY_COLS else int(ceil(sqrt(float(n))))
	var rows: int = int(ceil(float(n) / float(cols)))
	var chain_cap_in: float = CoherencyChecker.book_chain_in(unit)
	var span_cap: float = (chain_cap_in - 0.5) * INCHES_TO_METERS
	var grid_diag: float = sqrt(pow(float(cols - 1), 2.0) + pow(float(rows - 1), 2.0))
	if grid_diag > 0.001 and grid_diag * spacing + 2.0 * base_r > span_cap:
		spacing = maxf(2.0 * base_r + 0.002, (span_cap - 2.0 * base_r) / grid_diag)
	for i in range(n):
		var col: int = i % cols
		var row: int = i / cols
		offsets.append(Vector2(
			(float(col) - float(cols - 1) * 0.5) * spacing,
			(float(row) - float(rows - 1) * 0.5) * spacing))
	return offsets


## Put the unit AT the spot: a regiment moves as its tray and reforms its block there; a loose unit's
## models form a compact grid (ranks of DEPLOY_COLS). Positions broadcast so MP mirrors stay in sync.
func _place_unit_at(unit: GameUnit, spot: Vector2, checked := false, from_epoch := AiActRecorder.EPOCH_113_ZONE_LAYOUT) -> void:
	if army_manager != null and army_manager.regiments is Dictionary and army_manager.regiments.has(unit.unit_id):
		var reg = army_manager.regiments[unit.unit_id]
		if reg != null and is_instance_valid(reg.tray):
			reg.tray.global_position = Vector3(spot.x, reg.tray.global_position.y, spot.y)
			reg.tray.reform_from_unit(unit)
			# Heroes attached to the regiment stand directly behind the block (coherency).
			var back := 0.08 if spot.y > 0.0 else -0.08
			var hi := 0
			if unit.has_method("get_attached_heroes"):
				for h in unit.get_attached_heroes():
					if h == null:
						continue
					for m in h.get_alive_models():
						var hnode: Node3D = (m as ModelInstance).node
						if hnode != null and is_instance_valid(hnode):
							hnode.global_position = Vector3(spot.x + float(hi) * DEPLOY_SPACING_M, hnode.global_position.y, spot.y + back)
							hi += 1
			_broadcast_positions(unit)
			return
	var alive: Array = _deploy_models(unit)   # incl. attached heroes — they drop with their unit
	var n: int = alive.size()
	if n == 0:
		return
	# `checked`: a deployment or arrival spot was tested with `_deploy_footprint_offsets` - from `from_epoch` (the zone layout,
	# or the arrival layout for a reserve unit) the models stand
	# on exactly that footprint (whole bases in the zone, big bases apart), not on the fixed grid below.
	var offsets: Array = _deploy_footprint_offsets(unit) if checked and AiActRecorder.rules_epoch >= from_epoch else []
	if not offsets.is_empty() and offsets.size() != n:   # a joined hero rides along: the checked footprint is the host's
		record_decision({"kind": "deploy", "unit": unit.get_name(), "rule": "Placement: %d models, footprint of %d - the fixed grid" % [
			n, offsets.size()], "candidates": [], "chosen": "fixed grid", "why": "the checked footprint does not cover the group"})
	if offsets.size() == n:
		for i in range(n):
			var on: Node3D = (alive[i] as ModelInstance).node
			if on != null and is_instance_valid(on):
				var o: Vector2 = offsets[i]
				on.global_position = Vector3(spot.x + o.x, on.global_position.y, spot.y + o.y)
		_broadcast_positions(unit)
		face_nearest_enemy(unit)
		return
	var cols: int = mini(n, DEPLOY_COLS)
	var rows: int = int(ceil(float(n) / float(DEPLOY_COLS)))
	for i in range(n):
		var node: Node3D = (alive[i] as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		var col: int = i % DEPLOY_COLS
		var row: int = i / DEPLOY_COLS
		node.global_position = Vector3(
			spot.x + (float(col) - float(cols - 1) * 0.5) * DEPLOY_SPACING_M,
			node.global_position.y,
			spot.y + (float(row) - float(rows - 1) * 0.5) * DEPLOY_SPACING_M)
	_broadcast_positions(unit)
	face_nearest_enemy(unit)   # deployment, Re-Deployment, Ambush arrival


## Broadcast the unit's CURRENT model positions (incl. attached heroes) as one move batch (MP mirror).
func _broadcast_positions(unit: GameUnit) -> void:
	if network_manager == null or not network_manager.has_method("broadcast_move_batch"):
		return
	var batch: Array = []
	for m in _deploy_models(unit):
		var node: Node3D = (m as ModelInstance).node
		if node != null and is_instance_valid(node) and node.has_meta("network_id"):
			batch.append(node.get_meta("network_id"))
			batch.append(node.global_position.x)
			batch.append(node.global_position.y)
			batch.append(node.global_position.z)
	if not batch.is_empty():
		network_manager.broadcast_move_batch(batch)


## Coverage wave — a forced STRAIGHT shift of every model by up to `dist_in` along `dir` (table-
## plane, clamped to the table edge; Mind Control's "move it up to 6\" in a straight line").
## Returns the applied inches. No terrain legality (the rule moves THROUGH the open — dangerous
## terrain adjudication stays with the table owner); positions broadcast like every AI move.
func forced_straight_move(unit: GameUnit, dir: Vector2, dist_in: float) -> float:
	var models := _moving_models(unit)
	if models.is_empty() or dir.length() < 0.001 or dist_in <= 0.0:
		return 0.0
	var d := dir.normalized()
	var step_m: float = dist_in * INCHES_TO_METERS
	var positions := _positions_of(models)
	var planned: Array = []
	for p in positions:
		var v := p as Vector3
		planned.append(Vector3(v.x + d.x * step_m, v.y, v.z + d.y * step_m))
	# Clamp the SHARED step so the whole unit stays on the table (the _axis_scale edge logic).
	var half := _table_half_extents()
	var scale := 1.0
	for i in range(models.size()):
		var v := positions[i] as Vector3
		scale = minf(scale, _axis_scale(v.x, d.x * step_m, half.x))
		scale = minf(scale, _axis_scale(v.z, d.y * step_m, half.y))
	for i in range(planned.size()):
		var v0 := positions[i] as Vector3
		planned[i] = Vector3(v0.x + d.x * step_m * scale, v0.y, v0.z + d.y * step_m * scale)
	_apply_model_positions(models, planned)
	_broadcast_positions(unit)
	face_nearest_enemy(unit)
	return dist_in


## Coverage wave — Second Wind (Inquisitorial Agent / Martial Prowess): once per game a full-
## carrier unit may activate a SECOND time in a round (fatigue cleared); army cap = one third of
## the carriers (rounded up) per round. Candidate = the not-yet-used carrier with the best
## fight value; null when none/cap reached.
## Second Wind army cap per round (round key -> uses). NML-949: kept in the match rule state,
## not on this node — the controller is rebuilt on an AI-slot change and dropped on a load,
## which reset the cap to zero and allowed more Second Winds than the round permits.
## String keys: this dictionary goes through JSON, which has no integer keys.
var _second_wind_round_uses: Dictionary:
	get:
		var rs: Dictionary = army_manager.rule_state if army_manager != null else _rule_state_fallback
		if not rs.has("second_wind_round_uses"):
			rs["second_wind_round_uses"] = {}
		return rs["second_wind_round_uses"]
	set(value):
		if army_manager != null:
			army_manager.rule_state["second_wind_round_uses"] = value
		else:
			_rule_state_fallback["second_wind_round_uses"] = value

var _rule_state_fallback: Dictionary = {}   # pre-setup only (no army_manager yet)


## NML-949: the Second Wind army cap is keyed by the match's ACTUAL round counter
## (army_manager.current_round), not by `_current_round()` — that reads round_provider, which is
## wired by main for the (unrelated) final-round objective urgency and reads 0 whenever it is not
## injected (headless/unit tests included). A round-scoped cap that can never tell rounds apart
## outside a full Main is not testable and not correct, so it goes straight to army_manager.
func _second_wind_round_no() -> int:
	return army_manager.current_round if army_manager != null else _current_round()

## v3.5.3's army cap DENOMINATOR (3 = one third of the carriers, rounded up; the pre-3.5.3 books
## said half). Only the fallback — the live value comes from the registry's `army_cap_fraction`.
const SECOND_WIND_CAP_FRACTION := 3


func second_wind_candidate() -> GameUnit:
	if army_manager == null:
		return null
	var round_no := _second_wind_round_no()
	var carriers := 0
	var best: GameUnit = null
	var best_v := -1.0
	# NML-937: the per-round army cap is DATA — v3.5.3 cut the second activation from half the army
	# to ONE THIRD, and the registry says so with `army_cap_fraction` (the DENOMINATOR: 3 = a third,
	# 2 = the old half). The largest denominator any carrier NAMES wins, i.e. the most restrictive
	# book in a mixed force; the constant only steps in when no carrier names one at all, so a
	# missing map keeps the shipped third — and a map that says 2 is not overruled by the fallback.
	var frac := 0
	for u in army_manager.get_game_units_for_player(ai_slot):
		var gu := u as GameUnit
		if gu == null or gu.is_destroyed() or unit_in_reserve(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			continue
		var sw: Array = RulesRegistry.unit_rules_of_primitive(gu, "Second Wind")
		if sw.is_empty():
			continue
		carriers += 1
		for e in sw:
			frac = maxi(frac, int(((e as Dictionary).get("params", {}) as Dictionary).get("army_cap_fraction", 0)))
		if bool(gu.unit_properties.get("second_wind_used", false)) or not gu.is_activated:
			continue
		var v := _plan_ev_of(gu) + float(gu.get_alive_count()) * 0.1
		if v > best_v:
			best_v = v
			best = gu
	if best == null:
		return null
	if frac <= 0:
		frac = SECOND_WIND_CAP_FRACTION
	var cap: int = int(ceil(float(carriers) / float(frac)))
	# NML-949: String round key — the counter now rides a save, and JSON has no integer keys.
	if int(_second_wind_round_uses.get(str(round_no), 0)) >= cap:
		return null
	return best


func spend_second_wind(unit: GameUnit) -> String:
	var round_no := _second_wind_round_no()
	_second_wind_round_uses[str(round_no)] = int(_second_wind_round_uses.get(str(round_no), 0)) + 1
	_sync_unit_latch(unit, "second_wind_used", true)
	unit.is_activated = false
	unit.is_fatigued = false   # "stops being fatigued when activated for the second time"
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Second Wind"):
		return str((e as Dictionary)["name"])
	return "Second Wind"
