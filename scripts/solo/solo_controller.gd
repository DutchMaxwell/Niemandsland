class_name SoloController
extends Node
## Solo/AI controller — the in-game brain of the AI army (goal 001 + goal 003 P3). Each activation runs
## the OFFICIAL OPR Solo & Co-Op v3.5.0 flow through the SAME pure modules the headless self-play sim
## proved: the D6-section unit pick (Shaken last), AiArchetype + the objective-driven AiDecision.decide_solo
## tree, terrain-aware movement (TerrainRules Difficult/Dangerous on real overlay data; rules core move door
## steering around real walls for loose units), and a report main.gd resolves with REAL tray dice
## (split fire / overlays / melee). Deployment + ambush arrival follow the official rules (AiDeployment).
##
## It REUSES: MoveIntent (rigid-move planning), MovementRangeController (move bands),
## GameUnit / OPRArmyManager (state), and NetworkManager
## broadcast_move_batch / broadcast_unit_activation (MP sync).

signal ai_unit_activated(unit: GameUnit)   # emitted after the AI moves + activates a unit (for UI/log)
signal deploy_settle_illegal(offenders: Array)   # [{unit: GameUnit, reasons: PackedStringArray}] after a finish

const BOUNDS_MARGIN_M := 0.02   # keep models a hair inside the table edge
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
## The edge the AI side deployed along ("neg_z", "pos_z", "neg_x", "pos_x"; "" = no deployment ran): the activation
## sections run along it. Set when the side's deployment begins; carried by the save with the mission state.
static var ai_deploy_edge: String = ""
## The sides as picked at the roll-off ({"axis", "flipped"}; {} = none), for the save and the state push to a guest.
## The hand switch "Flip Zone Colours" is each screen's own view and never comes here.
static var deploy_sides: Dictionary = {}


## R7a: the AI roll-off winner takes the +25 % side where the mission grants one, else defends.
static func roles_ai_pick(mission: Dictionary) -> String:
	return "attacker" if float(mission.get("attacker_points_factor", 1.0)) > 1.0 else "defender"


## Advice for the AI list size in both Attack & Defend roles, decided by the rules core.
static func points_advice(factor: float, human_points: int) -> Dictionary:
	return CoreActivation.rules_core().points_advice(factor, human_points)


## The two slots by role, from the roll-off winner's pick, decided by the rules core.
static func roles_assign(winner_slot: int, other_slot: int, winner_role: String) -> Dictionary:
	return CoreActivation.rules_core().roles_assign(winner_slot, other_slot, winner_role)


## Initial per-marker metadata in marker order from a mission's marker specification, decided by the rules core.
static func marker_metadata(spec: Dictionary) -> Array:
	return CoreActivation.rules_core().marker_metadata(spec)


## The legal deployment edges and their opposites, decided by the rules core (`NmlCore.deploy_edges`).
static func deploy_edges(system: String, epoch: int) -> Array:
	var core: Object = ClassDB.instantiate("NmlCore")
	var answer: Dictionary = core.call("deploy_edges", system, epoch)
	var edges: Array = answer.get("edges", [])
	if edges.is_empty():
		push_error("NmlCore.deploy_edges refused: %s" % str(core.call("last_error")))
	return edges


## P-4 adapter: one side's deployment setup is the rules core's (`NmlCore.deploy_side_setup`): the side's strip at its
## edge (`zone`, [x, z, w, h] metres, the core's 12" deep) and who owns the first / second edge marker of an owned-marker mission, written into
## `mission_markers` here. `ai_edge` is empty for the old long-edge callers; `system` + `epoch` open AoFS's any edge at 175.
## Returns the answer; {} (pushed) when the core refuses: no strip, so the side queues nothing.
static func deploy_side_setup(mission: String, ai_neg_z: bool, ai_slot: int, human_slot: int, w: float, d: float,
		ai_edge: String = "", system: String = "", epoch: int = 0) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var setup: Dictionary = core.call("deploy_side_setup", JSON.stringify({"mission": mission, "ai_neg_z": ai_neg_z,
		"ai_slot": ai_slot, "human_slot": human_slot, "w_m": w, "d_m": d, "edge": ai_edge,
		"system": system, "rules_epoch": epoch}, "", false, true))
	if setup.is_empty():
		push_error("NmlCore.deploy_side_setup refused: %s" % str(core.call("last_error")))
		return {}
	var owners: PackedInt64Array = setup["marker_owners"]
	if owners.size() == 2 and mission_markers.size() >= 2:
		for i in 2:
			var marker: Dictionary = mission_markers[i]
			marker["owned_by"] = owners[i]
			mission_markers[i] = marker
	return setup


## D10a (R10a): a human defender's VIP marker click reach (the walk itself is the rules core's `vip_walk_z`).
const VIP_MOVE_IN := 12.0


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
		"ai_edge": ai_deploy_edge,
		"sides": deploy_sides.duplicate(),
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
				var m: Dictionary = _ints_from_json(mk)
				if int(m.get("owned_by", 0)) == 3:
					m["owned_by"] = 2   # old co-op save stored computer seat 3 instead of side 2
				markers.append(m)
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
	var edge: Variant = data.get("ai_edge", "")
	ai_deploy_edge = edge if edge is String and edge in ["neg_z", "pos_z", "neg_x", "pos_x"] else ""
	var sides: Variant = data.get("sides")
	var drawn: bool = sides is Dictionary and sides.get("axis") in ["z", "x"] and sides.get("flipped") is bool
	deploy_sides = (sides as Dictionary).duplicate() if drawn else {}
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
const MELEE_VERTICAL_IN := 4.0      # OPR "Who Can Strike" (GF p.9): ... and within 4" vertically ... may attack it
const MELEE_VERTICAL_IN_V36 := 3.0  # rules 3.6 strike reach up or down (MEL-08, EPOCH_73_V36)
## A charge closes the REAL base-to-base gap plus this hair so the nearest models land firmly in contact
## (the target's body-only planner zone clamps them to exact contact; the core door's charge snap clears any residual).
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
## Difficult-terrain move cap (GF Advanced Rules v3.5.1 p.11): when any model in a unit enters or
## crosses difficult terrain during its move, the whole unit's move is capped at 6” — a cap on the
## movement, NOT a halving.
const DIFFICULT_MOVE_CAP_IN := 6.0
## Unit spacing (GF/AoF Advanced Rules v3.5.1 p.7 "General Movement": "Models may never be within 1” of
## models from OTHER UNITS, unless they are taking a Charge action, and may never move through other
## models or units (friendly or enemy), even if they are taking a Charge action.") — applies to ALL
## other units, FRIENDLY included; only the moving unit's own models (and its attached heroes) are
## exempt. Edge-to-edge, so planner zones are inflated by both bases' radii
## (== SeparationChecker.SEPARATION_DISTANCE_INCHES, the shared distance module).
const UNIT_SPACING_IN := 1.0
## Target candidates within the same 1" distance band count as "equally near" — tabletop measuring
## precision for the official nearest-target key. A GENUINE tie is where the official rules would roll a
## die; the hybrid policy (docs/archive/SOLO_AI_PLAN.md) ranks it by the EV metric instead. A documented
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
## NML-230 Breach A: free epsilon (inches) on top of a model's band slack for the gate's physical
## corrections — packed formations sit at edge ≈ 0 by design, so a full-band mover ALWAYS needs a
## mm-scale un-stack nudge; a strict slack=0 cap would route every packed full-band move into the
## shorten/ladder (the trip-band freeze). Matches the core move planner's 0.05" contact slide epsilon.
const GATE_SLACK_EPS_IN := 0.05
## #183, pending a maintainer decision: a charge that lands out of coherency is only LOGGED (GF p.9 "as close as
## possible"). true = the declaration probe refuses such a charge instead.
const CHARGE_CAP_COHERENCY_REFUSES := false

var army_manager: OPRArmyManager = null
var network_manager: Node = null
var movement_range: MovementRangeController = null
var human_slot: int = 1
var ai_slot: int = 2
var side_units_of: Callable = Callable()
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
## What the last activate_next_ai_unit did: {unit, target, action, can_shoot, dist_in} — main reads it
## to resolve shooting (P3) and the charge melee (P4).
var last_report: Dictionary = {}
## Pick already drawn by peek_next_ai_unit(), waiting to be consumed by activate_next_ai_unit().
var _peeked_unit: GameUnit = null
## Per-model routes of the last AI move: Array of {model: ModelInstance, path: Array[Vector3] (world
## waypoints, start … final), radius_m: float (the model's base radius — the swept-corridor half-width)}.
## The presentation layer replays them as glide animation + base-width corridors; purely observational —
## positions are applied/broadcast before this is read.
var last_move_paths: Array = []:
	set(value):
		last_move_paths = value
		last_move_block = {}
## A free pivot can precede the first trail or have no trail at all. The move owns both poses.
var last_move_block: Dictionary = {}
## Deploy context stashed by deploy_begin so the round-2 ambush arrival reuses the same objectives
## (goal 003 P1).
var _deploy_objectives: Array = []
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
var last_move_budget_own: Dictionary = {}   # the same per unit key, where a joined Hero and his squad charged each their own distance
var _charge_own: Dictionary = {}   # the intent's `charge_own` while execute_intent runs a charge
var _walk_start: Variant = 0.0   # the inches rolled at the start of the activation, until execute_intent has moved the unit (`CoreActivation.start_inches`)
var last_dangerous_dice: int = 0   # Bug 23: Tough-weighted dice for the move's dangerous tests (p.12)
## The unit whose last move took the Dangerous test ONLY through Unstable ruins (rules 3.6: over 6" into or through a
## ruin), null otherwise. Read once by the battle-log line of the test (take_unstable_cause), so it names its cause.
var last_dangerous_unstable_unit: GameUnit = null
var last_move_toll_note: String = ""   # stall-escalation crossing verdict of the last move ("" = none), logged by execute_intent
## > 0 while preview_intent runs the executor in a sandbox: no broadcast, no recorded decision, no move record.
var _preview_depth := 0
var _player_move := false   # true while execute_intent runs a player-sourced intent: the toll gate never overrides it
## Per-game expansion cap passed to the core move planner (`NmlCore.unit_move`).
static var fast_planner: bool = false
const FAST_PLANNER_GUARD := 320
static var fast_planner_guard: int = FAST_PLANNER_GUARD
## Moves the door landed this game, and its refusals by class (the core's reason or the first broken rule): each held its unit.
var core_move_landed := 0
var core_move_holds: Dictionary = {}
## main's battle log for a door hold (one line, whatever moved the unit); unset = the activation's board notes.
var move_log: Callable = Callable()
## main's battle log for the official activation pick (one "Activation Order" line per pick from the sections epoch).
var activation_log: Callable = Callable()
var _door_only_turned := false
var _door_kind := CoreActivation.CAP_ADVANCE   # the move door's kind of a plain move (separate_from_melee sets its own)
## #215: one line per activation whose planned positions had to be pulled back onto the table. main
## prints these to the battle log (its single printing point, next to the rule notes) — a silent
## correction reads like a broken game, and the reporter of #215 should see the fix work.
var board_clamp_notes: Array = []
## Vanguard family: one battle-log line per free placement, naming the BOOK entry that granted it.
var vanguard_notes: Array = []
## AI units the rules core set up after its zone ran out of free room (main logs one line each, then clears).
var deploy_no_room: Array = []
## The core's trace rule for that placement (`deployment.rs` NO_ROOM_RULE_TEXT), compared exactly to find the event.
const NO_ROOM_RULE_TEXT := "Deployment: units deploy wholly within the deployment zone - no free spot is left, so the unit takes the spot that overlaps the fewest placed models"
## Albtraum v2 — the OVERKILL LEDGER (per round): expected wounds committed against each target by the
## earlier activations of THIS round (target instance_id → claimed EV). Focus fire stays the doctrine,
## but a volley is only worth the wounds the target's pool can still absorb — the third unit piling
## onto an on-expectation-dead target is redirected to live work. Reset by main at every round start.
var _round_claims: Dictionary = {}
var _sidestep_budget: int = SIDESTEP_BUDGET_PER_ROUND   # remaining lateral-escape replans this round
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
var redeploy_stays: Array = []   # Re-Deployment: what the last answer left where it stands, written when the alternation ends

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
var range_view: Callable
var unit_los_checker: Callable = Callable()
## Injected by main: Callable() -> Variant, the board's terrain revision as the sight check reads it. Wired, it lets
## BattleSim.capture reuse line-of-sight answers across snapshots (los_env_key); unwired (tests, tools) = no reuse.
var sight_revision: Callable = Callable()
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
## Injected by main: Callable(owner_slot: int) -> int mapping a seat to its team side (1|2 in co-op, owner_slot outside).
var side_for_slot_fn: Callable = Callable()
## Co-op side context: Callable() -> {"coop": bool, "ai_slots": Array}. Invalid outside co-op.
var coop_ctx: Callable = Callable()


func _coop() -> Dictionary:
	return coop_ctx.call() if coop_ctx.is_valid() else {}


## Team side for `slot` (1 = human partners, 2 = computer in co-op; `slot` itself outside co-op).
func side_for(slot: int) -> int:
	if side_for_slot_fn.is_valid():
		return int(side_for_slot_fn.call(slot))
	var c := _coop()
	return TeamSides.side_for(slot, bool(c.get("coop", false)), c.get("ai_slots", []))


func _side_units(slot: int) -> Array:
	return side_units_of.call(slot) if side_units_of.is_valid() else army_manager.get_game_units_for_player(slot)
## Climbing (heights B2, GF p.11 — a piece up to 3" tall may be climbed as part of a move):
##   ledges_provider    : Callable() -> Array   ({"a","b": Vector2 world m, "dy_in": float} climbable edges)
##   surface_y_provider : Callable(Vector2) -> float   (height in metres a model standing at the world XZ stands on)
## A ledge's edge leaves the walls and is priced as a climb by the planner; the AI settles on the surface.
var ledges_provider: Callable = Callable()
var surface_y_provider: Callable = Callable()
## Largest climb (inches) any model of the last move paid — main logs it.
var last_move_climb_in: float = 0.0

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
	if army_manager != null and not army_manager.game_phase_changed.is_connected(_on_army_phase_changed):
		army_manager.game_phase_changed.connect(_on_army_phase_changed)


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


# === Activation eligibility ===

## Live single-unit checks and the fallback for a refused pool. A null ride flag means no transport.
func is_eligible(unit) -> bool:
	var u := unit as GameUnit
	if u == null:
		return false
	var host := u.get_attached_to() as GameUnit
	var ride := army_manager.ride_of(u) if army_manager != null else null
	return CoreActivation.rules_core().live_unit_eligible(u.is_activated, u.get_alive_count(),
		host.get_alive_count() if host != null else -1, waits_in_reserve(u) or on_army_tray(u, army_manager),
		unit_in_reserve(ride) if ride != null else null, int(u.unit_properties.get("player_id", 0)) == ai_slot)


## Whether a unit is still HELD in Ambush reserve (off-table, not yet arrived — GF/AoF v3.5.1 p.13). The
## single truth used everywhere a reserve unit must be invisible to the game: activation eligibility,
## movement/LOS obstacles, and target validity. Field-test finding 3: a reserve unit leaked into play.
## Which victim the TEACHER'S RECORDED MOVE fired at — "" when it did not fire.
## NML-1030 (body campaign F5): the honesty alarm. Env-gated contract probe —
## delivered-vs-decided breaks scream instead of hiding for months. Live games
## log loudly; the trainings harness may later promote this to an abort.
static var _honesty_env := -1
static var honesty_sink: Callable = Callable()
static func honesty_alarm(tag: String, detail: String) -> void:
	if honesty_sink.is_valid():
		honesty_sink.call(tag, detail)
	if _honesty_env == -1:
		_honesty_env = 1 if OS.get_environment("NML_HONESTY_ASSERT") == "1" else 0
	if _honesty_env == 1:
		printerr("[HONESTY] %s — %s" % [tag, detail])


## NML-1035: per-profile scaled attacks and silence cause from `NmlCore.combat_scaled_attacks_report`.
static func scaled_attacks_report(member: GameUnit, profile: Dictionary, sighted: int, max_models: int) -> Dictionary:
	var has_loadout := false
	var names := PackedStringArray()
	var atks := PackedInt64Array()
	for m in (member.models if member != null else []):
		var ws: Array = (m as ModelInstance).properties.get("weapons", []) if m is ModelInstance else []
		has_loadout = has_loadout or not ws.is_empty()
		for w in (ws if m is ModelInstance and (m as ModelInstance).is_alive else []):
			names.append(str(w.get("name", "")) if w is Dictionary else (str(w.name) if "name" in w else ""))
			atks.append(int(w.get("attacks", 0)) if w is Dictionary else (int(w.attacks) if "attacks" in w else 0))
	var ans: Dictionary = CoreActivation.rules_core().combat_scaled_attacks_report(int(profile.get("attacks", 0)),
		int(profile.get("count", 1)), sighted, max_models, str(profile.get("name", "")), has_loadout, names, atks)
	if str(ans.get("silence", "")) == "no_living_bearers" and member != null:
		honesty_alarm("dead-weapon volley", "%s tried to fire '%s' with zero living bearers" % [member.get_name(), str(profile.get("name", ""))])
	return {"attacks": int(ans["attacks"]), "bearers": int(ans["bearers"]), "silent": _volley_silence(str(ans["silence"]))}


static func _volley_silence(code: String) -> String:
	return {"no_living_bearers": "no living bearers", "no_sighted": "no models in range or sight", "no_attacks": "no attacks"}.get(code, "")


## Transport (GF Core Rules 3.6.1 p.2). Passengers still activate. A joined Hero follows its host.
static func is_passenger(u: GameUnit) -> bool:
	if u == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_199_MARK_GRANTS:
		return false
	var host: GameUnit = u.get_attached_to() if u.is_attached() else u
	return host != null and not str(host.unit_properties.get("embarked_in", "")).is_empty()


## Not on the table: held in reserve, inside a transport, or still standing on an army tray while in play.
static func off_field(u: GameUnit) -> bool:
	return is_passenger(u) or waits_off_table(u) or (waits_in_reserve(u) if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS else unit_in_reserve(u)) or on_army_tray(u)


## True while the battle is in PLAYING phase and every living model of `u` stands on an army tray.
## A unit dragged past the table edge (not on a tray) stays on the field.
static func on_army_tray(u: GameUnit, army: OPRArmyManager = null) -> bool:
	if u == null or is_passenger(u) or waits_in_reserve(u):
		return false
	var living: Array = u.get_alive_models()
	if living.is_empty():
		return false
	if army == null:
		var p: Node = (living[0] as ModelInstance).node if living[0] is ModelInstance else null
		while p != null and is_instance_valid(p) and not (p.get("opr_army_manager") is OPRArmyManager):
			p = p.get_parent()
		army = p.get("opr_army_manager") as OPRArmyManager if p != null and is_instance_valid(p) else null
	if army == null or army.is_deployment_phase() or army.army_trays.is_empty():
		return false
	return living.all(func(m: ModelInstance) -> bool:
		return m.node != null and is_instance_valid(m.node) and army.army_trays.values().any(func(t: Variant) -> bool:
			if not (t is Node3D and is_instance_valid(t) and (t as Node3D).has_meta("tray_size")):
				return false
			var sz: Vector2 = (t as Node3D).get_meta("tray_size")
			var d: Vector3 = m.node.global_position - (t as Node3D).global_position
			return absf(d.x) <= sz.x * 0.5 and absf(d.z) <= sz.y * 0.5))


## The reserve mark sits on the unit that arrives. A Hero joined to it waits with it (GF Core Rules 3.6.1 p.2, Hero).
static func waits_in_reserve(u: GameUnit) -> bool:
	return unit_in_reserve(u) or (u != null and unit_in_reserve(u.get_attached_to()))


static func unit_in_reserve(u: GameUnit) -> bool:
	return u != null and bool(u.unit_properties.get("ambush_reserve", false))


static func waits_off_table(u: GameUnit) -> bool:
	if u == null:
		return false
	var host: GameUnit = u.get_attached_to() if u.is_attached() else u
	return host != null and bool(host.unit_properties.get("waits_off_table", false))


## Surprise Attack, the first-activation latch (STANDALONE_SWEEP_D 2026-09-14 — the human seat):
## a living bearer that has not burst yet is READY, whatever seat it belongs to. The once-per-game
## `surprise_attack_used` stamp (main.gd writes it when the burst resolves) IS the "first time this
## unit is activated" trigger; the seat never gates it — the core fires the burst for both seats
## (sim.rs:5128-5132) and the table must read the same.
func surprise_attack_bearer_ready(bu: GameUnit) -> bool:
	return not CoreActivation.surprise_hold_delta(bu).is_empty()


func mark_activated(unit) -> void:
	var u := unit as GameUnit
	if u != null:
		u.activate(army_manager.current_round if army_manager != null else 1)


# === AI turn ===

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
	else:
		# The rules core picks the compulsory start (CoreActivation.solo_activation_start): a Shaken unit idles to
		# recover, a ready passenger tries its exit, an Aircraft flies even Shaken; the lesson hold above stays first.
		var start := CoreActivation.solo_activation_start(self, unit)
		match str(start.get("route", "")):
			"idle":
				last_report = {"unit": unit, "target": null, "action": int(start["action"]),
					"toward": AiDecision.Toward.ENEMY, "shoot": false, "can_shoot": false,
					"dist_in": INF, "dangerous_models": 0, "idle_shaken": true}
			"disembark":
				last_report = _act_disembark(unit)
			_:
				last_report = _act(unit, start)
				_walk_start = 0.0
				if bool(start.get("idle_shaken", false)):
					# The mandatory flight happened; the core's gate kept a Shaken aircraft's shot.
					last_report["idle_shaken"] = true
	if not last_move_paths.is_empty():   # it moved: face the enemy (a reached charge: the charged unit)
		var foe := last_report.get("target") as GameUnit
		face_nearest_enemy(unit, foe if foe != null and int(last_report.get("action", -1)) == AiDecision.Action.CHARGE
			and CoreActivation.melee_gap_in(unit, foe) <= MELEE_ENGAGE_IN else null)
	_record_standing_dangerous(unit)
	if act_wall_enabled():
		_phase_mark("act", _ph_act)
	var _ph_book := 0
	if act_wall_enabled():
		_ph_book = _phase_enter()
	mark_activated(unit)
	if network_manager != null and network_manager.has_method("broadcast_unit_activation"):
		network_manager.broadcast_unit_activation(unit)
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
func peek_next_ai_unit(restart: GameUnit = null) -> GameUnit:
	if restart != null:
		_peeked_unit = restart if is_eligible(restart) else null
		return _peeked_unit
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
	var foe := _nearest_enemy_of(tr if is_passenger(unit) else unit)
	var toward: Vector3 = unit_centre(foe) if foe != null else Vector3.INF
	# GF 3.6.1 p.2, Transport. Require a whole exit formation before unloading.
	# The manager's fallback restores saved positions even when no formation fits.
	var spots := army_manager.solo_disembark_positions(tr, unit, toward)
	var fits := not spots.is_empty()
	var placed := fits and _set_embarked(unit, tr, false, toward, spots)
	# The rules core reports the exit and its shot window (`NmlCore.passenger_action`; GF 3.6.1 pp.1-2, Solo p.60).
	# Advance is the AI's move preference; range and sight stay with the volley checks.
	var answer: Dictionary = CoreActivation.rules_core().passenger_action(fits, placed, foe != null,
		AiDecision.Action.ADVANCE)
	var ok := bool(answer.get("disembarked", false))
	if ok != placed:
		push_error("passenger_action: core exit %s disagrees with the placement %s for %s" % [ok, placed, unit.get_name()])
	record_decision({"kind": "mission", "unit": unit.get_name(),
		"rule": "Official Solo rules p.58: units inside transports always disembark on their first activation (if possible); the exit is an Advance move action — the shot window stays open",
		"candidates": [],
		"chosen": ("disembarks from %s" % (tr.get_name() if tr != null else "transport")) if ok else "no room — stays inside",
		"why": "cargo first-activation disembark" if ok else "no legal exit spot", "data": {}})
	var action := int(answer.get("action", AiDecision.Action.HOLD))
	var moved := action != AiDecision.Action.HOLD and foe != null
	return {"unit": unit, "target": foe if moved else null, "action": action, "disembarked": ok,
		"toward": AiDecision.Toward.ENEMY, "shoot": bool(answer.get("shoot", false)),
		"can_shoot": bool(answer.get("can_shoot", false)),
		"dist_in": CoreActivation.melee_gap_in(unit, foe) if moved else INF, "dangerous_models": 0}


## The computer loads or unloads a transport, here and at the other tables. Who gets out stands there where they stand here.
## An exit is a move (GF / AoF Core Rules v3.6.1, Transport) and does not glide: a walk is marked there.
func _set_embarked(unit: GameUnit, transport: GameUnit, embarked: bool, toward := Vector3.INF, spots := []) -> bool:
	if not army_manager.set_unit_embarked(unit, transport, embarked, toward, spots):
		return false
	for member: GameUnit in [] if embarked else [unit] + unit.get_attached_heroes().filter(func(h: GameUnit) -> bool: return h.get_alive_count() > 0):
		for key: String in ["moved_round", "act_moved_round"]:
			member.unit_properties[key] = _current_round()
	tell_embarked(network_manager, unit, transport, embarked)
	return true


func eligible_ai_units() -> Array:
	return eligible_units_for(ai_slot)


## Eligible (alive, not-yet-activated) units of any player slot — the round-over check reads both sides. `allies`: of its whole side.
func eligible_units_for(slot: int, allies := false) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	var units: Array = _side_units(slot) if allies else army_manager.get_game_units_for_player(slot)
	var batch := CoreActivation.activation_pool(army_manager, units)
	if batch.ok:
		return Array(batch.ids).map(army_manager.get_game_unit_by_id)
	for u in units:
		if is_eligible(u):
			out.append(u)
	return out


## #315: resolve the roll-off side pick RELATIVE to the zones the table is drawing
## right now. The flip state persists across games in a session — an absolute
## "swap == ai_neg_z" shortcut handed the player the exact zone he clicked away
## from whenever the previous game left the colours flipped. Pure math, one truth
## for the AI edge and the drawn-colour flip (flipped means P1 is on +Z).
static func deploy_side_resolve(human_neg_z_now: bool, swap: bool, human_slot: int = 1) -> Dictionary:
	return deploy_edge_resolve("z", human_neg_z_now, swap, human_slot)


## Resolve the roll-off side pick for an edge pair (`axis` "z" long, "x" short). `swap` is relative to the
## edge the table is drawing for the human now; the AI always takes the opposite edge of the same pair.
static func deploy_edge_resolve(axis: String, human_first_now: bool, swap: bool, human_slot: int = 1) -> Dictionary:
	var human_first_after := (not human_first_now) if swap else human_first_now
	var human_edge := ("neg_" if human_first_after else "pos_") + axis
	var ai_edge := ("pos_" if human_first_after else "neg_") + axis
	return {"human_edge": human_edge, "ai_edge": ai_edge, "ai_neg_z": ai_edge == "neg_z",
		"flipped": (human_slot == 1) != human_first_after}


## The opposite table edge of the same axis.
static func opposite_edge(edge: String) -> String:
	return ("pos_" if edge.begins_with("neg_") else "neg_") + edge.right(1)


## The axis of an edge name: "z" (long edges) or "x" (short edges).
static func edge_axis(edge: String) -> String:
	return edge.right(1)


## #338: HUMAN cargo that still owns an activation this round — alive, not activated,
## embarked in an ON-TABLE transport. Deliberately NOT part of is_eligible: nothing may
## ever auto-activate it (it acts through the radial — disembark, or "Stay aboard").
## The round-over check waits on this list instead of closing the round over it.
func human_cargo_pending() -> Array:
	return _activation_supplement(human_slot, 0).pending


func _activation_supplement(slot: int, pool: int) -> Dictionary:
	if army_manager == null:
		return {"pending": [], "total": pool}
	var units := army_manager.get_game_units_for_player(slot)
	var ids := PackedStringArray()
	var rows := PackedInt64Array()
	for u in units:
		var ride := army_manager.transport_of(u)
		ids.append(u.unit_id)
		rows.append(int(u.is_activated))
		rows.append(u.get_alive_count())
		rows.append(int(u.is_attached()))
		rows.append(int(unit_in_reserve(ride)) if ride != null else -1)
	var result: Dictionary = CoreActivation.rules_core().activation_supplement(ids, rows, slot != ai_slot, pool)
	var pending: Array = []
	for i in result.indices:
		pending.append(units[i])
	return {"pending": pending, "total": result.total}


## How many units a side can still activate, as the ALTERNATION counts them: the eligible pool, plus the human's
## passengers (they are not in the pool - nothing may auto-activate them - but a unit leaves its transport with any
## move action of its own, so an embarked unit can still activate: GF Core Rules v3.6.1 p.2, Transport). The AI's own
## cargo is already in the pool (#230). Counting only the pool made the AI play out its whole army in a row (and open
## the next round) while a passenger of the human was still owed its activation.
func units_left_for(slot: int) -> int:
	return int(_activation_supplement(slot, eligible_units_for(slot).size()).total)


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
	var shoot_range := AiArchetype.max_range_inches(weapons) + CoreActivation.range_bonus_in(self, unit)
	var centre := unit_centre(unit)
	var profiles := AiEv.stamp_sergeant(filter_limited(unit, AiShooting.profiles_in_range(weapons, 0.0)), unit)
	var us := AiEv.ctx_for(unit, false, 0)
	for e in _side_units(human_slot):
		var enemy := e as GameUnit
		if enemy == null or enemy.get_alive_count() <= 0 or off_field(enemy):
			continue
		if enemy.has_method("is_attached") and enemy.is_attached():
			continue
		var dist := MoveIntent.distance_inches(centre, unit_centre(enemy)) - CoreActivation.aircraft_cut_in(self, enemy, unit, float(shoot_range))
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
			var them := AiEv.ctx_for(enemy, CoreActivation.unit_in_cover(enemy, self), 0, _held_now(enemy))
			score = maxf(score, minf(AiEv.shoot_ev(profiles, us, them, maxf(dist - advance, 0.0)), pool_cap) * denial)
		# The core's charge band against this enemy (its Rapid Charge grant, its Melee Shrouding), the fold _act reads.
		var vs := CoreActivation.charge_band_vs(self, unit, enemy, float(bands.get("charge", rush)))
		var gap := float(vs.get("gap_in", CoreActivation.melee_gap_in(unit, enemy)))
		if gap <= float(vs["charge_band"]) \
				and not is_aircraft(enemy):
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
# The rule in our words: when this unit's activation ends, another friendly unit within 12" that is
# still unactivated may activate right away; a bearer that was itself activated via Coordinate cannot
# use it.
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
static func coordinate_refusal(bearer_alive: bool, bearer_via_coordinate: bool, candidates: int, bearer_shaken := false) -> String:
	return CoreActivation.rules_core().coordinate_refusal(bearer_alive, bearer_via_coordinate, candidates, bearer_shaken, AiActRecorder.rules_epoch)


## The Coordinate reach of a bearer, in inches (registry param, 12" fallback).
static func coordinate_range_of(bearer: GameUnit) -> float:
	for e in _coordinate_rows(bearer):
		return float(((e as Dictionary).get("params", {}) as Dictionary).get("range_in", COORDINATE_RANGE_IN))
	return COORDINATE_RANGE_IN


## Whether `bearer`'s unit carries Coordinate for its own (system, faction) — the data gate.
static func carries_coordinate(bearer: GameUnit) -> bool:
	return not _coordinate_rows(bearer).is_empty()


## The Coordinate rows of one LIVING carrier in the unit: itself or a joined Hero (the books give the rule to Heroes
## only, and a Hero usually joins a unit). With nobody left alive the dead count, so the gate can still say why
## nothing follows. Below 199 the unit's own rules alone, as recorded.
static func _coordinate_rows(bearer: GameUnit) -> Array:
	return RulesRegistry.unit_rules_of_primitive(_coordinate_giver(bearer), RULE_COORDINATE)


static func _coordinate_giver(bearer: GameUnit) -> GameUnit:
	if bearer == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_199_MARK_GRANTS:
		return bearer
	var members: Array = [bearer] + bearer.get_attached_heroes()
	var living := members.filter(func(m: GameUnit) -> bool: return m.get_alive_count() > 0)
	for member: GameUnit in (members if living.is_empty() else living):
		if not RulesRegistry.unit_rules_of_primitive(member, RULE_COORDINATE).is_empty():
			return member
	return bearer if living.is_empty() else living[0]


func coordinate_distance_in(bearer: GameUnit, receiver: GameUnit, reach := INF) -> float:
	var source := _coordinate_giver(bearer) if CoreActivation.block_unit(bearer) else bearer
	return _link(source, receiver, reach)


## Every friendly unit that may take the hand-off from `bearer`: same side, still eligible to
## activate (is_eligible already excludes activated / destroyed / attached / reserve / parked
## cargo) and within the rule's range measured BASE EDGE to base edge — never centre-to-centre,
## the house measurement truth (a 12" reading off a vehicle oval's centre is simply wrong).
func coordinate_candidates(bearer: GameUnit) -> Array:
	if bearer == null or army_manager == null:
		return []
	var slot := int(bearer.unit_properties.get("player_id", 0))
	var pool := eligible_units_for(slot, true).filter(func(u: GameUnit) -> bool:   # the turn is the side's: an ally's unit is a friend too
		var host := u.get_attached_to() as GameUnit
		return not off_field(u) and (host == null or not unit_in_reserve(host)))
	var gaps := PackedFloat64Array()
	for unit: GameUnit in pool:
		gaps.append(coordinate_distance_in(bearer, unit, coordinate_range_of(bearer)))
	var indices: PackedInt64Array = CoreActivation.rules_core().coordinate_receivers(
		not unit_gone(bearer), pool.find(bearer), coordinate_range_of(bearer), gaps)
	var out: Array = []
	for index in indices:
		out.append(pool[index])
	return out


## The AI's Coordinate pick: the most valuable un-activated friend in range, valued by the SAME
## activation-payoff evaluation the activation-order lookahead uses (maintainer brief). Ties break
## on the deterministic candidate order, so a seeded run reproduces. null when nobody is legal.
## Writes one decision record so the dev lane can explain the hand-off.
func coordinate_candidate(bearer: GameUnit, cands: Array = coordinate_candidates(bearer)) -> GameUnit:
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


## Reserve the chosen receiver from the original offer. A forced AI pick bypasses the
## section draw and consumes no RNG. A human holds the reply until the receiver acts.
func coordinate_hand_off(bearer: GameUnit, offered: Array, unit: GameUnit, ai: bool) -> Dictionary:
	var ids := PackedInt64Array()
	for candidate: GameUnit in offered:
		ids.append(candidate.get_instance_id())
	var reservation: Dictionary = CoreActivation.rules_core().coordinate_reservation(ids, unit.get_instance_id(), ai)
	if reservation.is_empty():
		return {}
	var taker := CoreActivation.acting(unit)   # a Hero left alone takes it as the unit they joined: hold and mark go there
	if reservation.hold != 0:
		reservation.hold = taker.get_instance_id()
	if reservation.via_coordinate:
		# Two human opponents send the pick to the host for validation. Against the computer the host alone tells the others: a guest's
		# word on the pick the host has just agreed to could come after Next Round, and nobody would take that mark away.
		var guest: bool = network_manager != null and network_manager.follows_a_host()
		if not guest and (ai or (is_ai_seat.is_valid() and is_ai_seat.call(ai_slot))):
			_sync_unit_latch(taker, "coordinate_bearer", bearer.unit_id)   # ahead of the mark: no save holds a mark without it
			_sync_unit_latch(taker, "activated_via_coordinate", true)
		else:
			taker.unit_properties["coordinate_bearer"] = bearer.unit_id
			taker.mark_activated_via_coordinate()
	if reservation.forced != 0:
		_peeked_unit = instance_from_id(reservation.forced) as GameUnit
	return reservation


# === Wave 4 — Extended Buff Range (army-book upgrade, HDF / Human Empire, all five systems) =====
#
# GF / AoF / AoFR: while this unit sits inside 24" of another friendly unit that carries this rule
# and has a Hero in it, that Hero may apply special rules that select friendly units within 12"
# (spells excluded) to this unit as though it stood in range.
# GFF / AoFS print the same rule with "that is within 6" of a friendly Hero" instead — a data
# difference (params.hero_link_in), not a second code path.
#
# MAINTAINER RULINGS baked in here:
#   • ONE living carrier model is enough for "a unit with this rule"; when the last carrier dies
#     the unit stops relaying (the unit-level rule read follows the unit's live models),
#   • EXACTLY ONE HOP — never a daisy chain. The registry's old "daisy-chain" note was an
#     over-reading and is corrected with this wave.
# The rules core answers the relay (sim.rs ebr_relayed via CoreActivation.ebr_relayed); the table
# keeps the rule name for its log line.

const RULE_EXTENDED_BUFF_RANGE := "Extended Buff Range"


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
	var by_section := _section_pick(pool)
	if by_section != null:
		return by_section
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
		if not bool(CoreActivation.counter_facts(u as GameUnit)["has_counter"]):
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


## From the sections epoch the official pick is the rules core's (`NmlCore.ai_activation_section`; Solo & Co-op
## "Activation Order", GF / AoF Advanced 3.6.0, GF: Firefight / AoF: Skirmish Advanced 3.6.1): a D3 picks one of three
## sections along the AI's deployment-zone edge, an empty one passes clockwise, a die picks the unit, all on this
## stream. The pool is already Shaken-last. The large-bases-first preference stays the AI layer's: it only marks the
## units the die prefers within the section. null = below the epoch, where the two halves play as recorded.
func _section_pick(pool: Array) -> GameUnit:
	var diff := active_difficulty()
	var prefer_large := diff != null and diff.focus_fires()
	var units: Array = []
	for u in pool:
		var c := unit_centre(u)
		units.append({"id": (u as GameUnit).get_name(), "x_m": c.x, "z_m": c.z, "prefer": prefer_large
			and _move_base_radius_m(_moving_models(u as GameUnit)) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS})
	var half := _table_half_extents()
	var edge := _ai_section_edge(pool)
	var a: Dictionary = CoreActivation.rules_core().ai_activation_section(_rng, JSON.stringify({"edge": edge,
		"w_m": half.x * 2.0, "d_m": half.y * 2.0, "units": units}), AiActRecorder.rules_epoch)
	if a.is_empty():
		push_error("NmlCore.ai_activation_section refused: %s" % str(CoreActivation.rules_core().last_error()))
		return null
	if not bool(a["live"]):
		return null
	if _rng_trace_enabled:
		record_decision({"kind": "rng", "tag": "deploy_side", "value": int(a["rolled"]), "lo": 1, "hi": 3})
		record_decision({"kind": "rng", "tag": "section_pick", "value": int(a["die"]), "lo": 0, "hi": int(a["drawn_from"]) - 1})
	var picked: GameUnit = pool[int(a["picked"])]
	var sizes: PackedInt64Array = a["sizes"]
	var passed := "" if int(a["used"]) == int(a["rolled"]) else ", empty, passes clockwise to section %d" % int(a["used"])
	if activation_log.is_valid():
		activation_log.call("Activation Order: D3 rolls section %d of 3 along NACHTMAHR's table edge (%d/%d/%d eligible)%s; " % [
			int(a["rolled"]), sizes[0], sizes[1], sizes[2], passed] + "the die picks %s" % picked.get_name())
	var used := int(a["used"])
	var large_first := int(a["drawn_from"]) < sizes[used - 1]
	record_decision({"kind": "pick", "unit": picked.get_name(), "rule": "Solo 3.6 Activation Order: D3 section, clockwise, die",
		"candidates": [], "chosen": picked.get_name(),
		"why": "large bases first" if large_first else ("passes clockwise" if passed != "" else ("shaken pool"
			if (pool[0] as GameUnit).is_shaken else "section roll")),
		"data": {"edge": edge, "sizes": Array(sizes), "rolled": int(a["rolled"]), "used": used,
			"drawn_from": int(a["drawn_from"]), "eligible": pool.size(), "large_first": large_first}})
	return picked


## The AI's deployment edge the sections run along: the side's chosen edge (`ai_deploy_edge`), else, for a table that
## never ran the deployment (an older save), the long edge on the AI pool's side of the centre line (loud, CONVENTION).
func _ai_section_edge(pool: Array) -> String:
	if ai_deploy_edge != "":
		return ai_deploy_edge
	var z := 0.0
	for u in pool:
		z += unit_centre(u).z
	push_warning("[SOLO] no AI deployment edge recorded: the activation sections run along the long edge nearest the AI")
	return "neg_z" if z < 0.0 else "pos_z"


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


## B2/B6: WHY does this armed unit end its activation without a volley? The rules core decides
## (`NmlCore.no_shot_reason`; GF/AoF 3.6.1 pp. 1-2 Shooting: "Models in range and line of sight
## may fire all ranged weapons"); this packs the enemy rows and words the answer.
func _no_shot_reason(unit: GameUnit, base_range: int) -> String:
	if army_manager == null:
		var no_board: Dictionary = CoreActivation.rules_core().no_shot_reason(false, base_range, [],
			func(_i: int) -> bool: return false)
		return _no_shot_wording(no_board, base_range)
	var from := unit_centre(unit)
	var rows: Array = []
	var targets: Array = []
	var best := {}
	for h in _side_units(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu == null:
			continue
		var destroyed := unit_gone(hu)
		var reserve := off_field(hu)
		var attached := hu.has_method("is_attached") and hu.is_attached()
		var row := {"reach_in": 0, "gap_in": 0.0}
		if not destroyed and not reserve and not attached:
			row = _shot_row(unit, hu, _held_now(unit), from, base_range)
			if row.has("fires") and not is_finite(row.gap_in):
				return "no weapon left that can fire"
			if row.get("shortfall", INF) < best.get("shortfall", INF):
				best = row
		rows.append(row.merged({"destroyed": destroyed, "reserve": reserve, "attached": attached}))
		targets.append(hu)
	var sight := func(i: int) -> bool: return rows[i].fires if rows[i].has("fires") else _has_los(unit, targets[i])
	var answer: Dictionary = CoreActivation.rules_core().no_shot_reason(true, base_range, rows, sight)
	if not best.is_empty() and answer.cause == "out_of_reach":
		return "closest shot %.1f\" away, weapon reach %d\"" % [best.gap_in, best.reach_in]
	return _no_shot_wording(answer, base_range)


static func _no_shot_wording(answer: Dictionary, base_range: int) -> String:
	match str(answer.get("cause", "")):
		"no_enemies":
			return "no enemies"
		"empty":
			return "no enemies on the table"
		"no_line_of_sight":
			var n := int(answer.get("count", 0))
			return "%d enem%s in range but none in line of sight" % [n, ("y" if n == 1 else "ies")]
		"out_of_reach":
			return "nearest enemy %.1f\" away, weapon reach %d\"" % [float(answer.get("nearest_in", 0.0)), base_range]
	push_error("no_shot_reason: unknown cause '%s'" % str(answer.get("cause", "")))
	return ""


## The table's Hold read for a TARGET context: the rules core's answer (`NmlCore.unit_held`)
## over the unit's `moved_round` stamp and the army manager's round. No unit or no manager
## means held, the old default.
func _held_now(unit: GameUnit) -> bool:
	if unit == null or army_manager == null:
		return true
	return CoreActivation.unit_held(unit, army_manager.current_round)


## The rules core's verdict per fallback shot candidate (`NmlCore.fallback_shot_eligible`), in `rows` order. Packs
## the epoch, decides nothing.
func _fallback_shot_verdicts(rows: Array, sight: Callable, granted: Callable) -> Array:
	return CoreActivation.rules_core().fallback_shot_eligible(rows, AiActRecorder.rules_epoch, sight, granted)


func best_shoot_target_now(ai_unit: GameUnit, held: bool = true, rushed: bool = false) -> GameUnit:
	if army_manager == null or is_passenger(ai_unit):
		return null
	var weapons := _unit_weapons(ai_unit)
	var base_range: int = CoreActivation.joined_reach_in(self, ai_unit)
	if base_range <= 0:
		return null
	var indirect := CoreActivation.indirect_waives(ai_unit, held)
	var from := unit_centre(ai_unit)
	var profiles := AiEv.stamp_sergeant(filter_limited(ai_unit, AiShooting.profiles_in_range(weapons, 0.0)), ai_unit)
	var us := AiEv.ctx_for(ai_unit, CoreActivation.unit_in_cover(ai_unit, self), CoreActivation.counter_models(ai_unit), held)
	var pool: Array[GameUnit] = []
	var rows: Array = []
	for h in _side_units(enemy_slot_of(ai_unit)):
		var hu := h as GameUnit
		if hu == null:
			continue
		pool.append(hu)
		var row := _shot_row(ai_unit, hu, held, from, base_range, indirect)
		rows.append(row.merged({"reserve": off_field(hu), "destroyed": hu.is_destroyed(),
			"combined_alive": combined_alive(hu), "attached": hu.is_attached()}))
	# GF v3.6.1 pp. 1-2 Shooting, Hero, Aircraft, Indirect and the Indirect Mark: the rules core says which candidates
	# may be shot (`NmlCore.fallback_shot_eligible`, in pool order; sight, then the once-grant, asked only when needed).
	var ok := _fallback_shot_verdicts(rows, func(i: int) -> bool: return rows[i].fires if rows[i].has("fires") else _has_los(ai_unit, pool[i]),
		func(i: int) -> bool: return not rows[i].has("fires") and CoreActivation.indirect_granted(null, pool[i]))
	if ok.size() != pool.size():
		push_error("best_shoot_target_now: %d core verdicts for %d candidates" % [ok.size(), pool.size()])
		return null
	var ids := PackedStringArray()
	if CoreActivation.has_instinctive(ai_unit):
		for i in pool.size():
			if bool(ok[i]):
				ids.append(pool[i].unit_id)
	var inst_refused: Dictionary = {} if ids.is_empty() else \
		CoreActivation.instinctive_check(self, ai_unit, AiDecision.Action.HOLD, ids).get("refused", {})
	var best: GameUnit = null
	var best_ev := 0.0
	for i in pool.size():
		if not bool(ok[i]):
			continue
		var hu := pool[i]
		if inst_refused.has(hu.unit_id) or (rushed and not CoreActivation.quick_shot(ai_unit, hu)):
			continue
		var d: float = rows[i]["gap_in"]
		var them := AiEv.ctx_for(hu, CoreActivation.unit_in_cover(hu, self), CoreActivation.counter_models(hu), _held_now(hu))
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
	if army_manager == null or is_passenger(ai_unit):
		return null
	var from := unit_centre(ai_unit)
	# An Aircraft can't be charged (GF v3.5.1) — for a unit with NO ranged weapons it is no valid
	# target at all (it can never attack it), so the nearest-target key skips it.
	var melee_only: bool = AiShooting.profiles_in_range(_unit_weapons(ai_unit), 0.0).is_empty()
	var cands: Array = []
	for h in _side_units(enemy_slot_of(ai_unit)):   # B6: actor-derived side
		var hu := h as GameUnit
		if hu == null or off_field(hu):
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
		var us := AiEv.ctx_for(ai_unit, CoreActivation.unit_in_cover(ai_unit, self), CoreActivation.counter_models(ai_unit))
		for t in tied:
			var td := t as Dictionary
			var hu := td["unit"] as GameUnit
			# Real terrain cover feeds the EV (field-test finding 6): a defender whose majority sits in
			# woods/ruins is worth less to shoot — the EV must see it, not a hardcoded false.
			var them := AiEv.ctx_for(hu, CoreActivation.unit_in_cover(hu, self), CoreActivation.counter_models(hu), _held_now(hu))
			if our_melee.is_empty():
				# Targeting an Aircraft costs -12" of range — fold it into the EV distance so the
				# range gates inside shoot_ev see the effective reach (system-scoped; 0 otherwise).
				td["ev"] = AiEv.shoot_ev(AiEv.stamp_sergeant(
					filter_limited(ai_unit, AiShooting.profiles_in_range(our_weapons, 0.0)), ai_unit), us, them,
					float(td["d"]) + CoreActivation.aircraft_cut_in(self, hu, ai_unit, float(AiArchetype.max_range_inches(our_weapons))))
			else:
				td["ev"] = AiEv.charge_score(our_melee, us,
					AiEv.stamp_sergeant(filter_limited(hu, AiShooting.melee_profiles(_unit_weapons(hu))), hu), them,
					CoreActivation.melee_gap_in(ai_unit, hu))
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
## tiers are not representable in this data (flagged in docs/archive/SOLO_AI_RULES_COVERAGE.md) → defaults.
func _overlay_descriptor(td: Dictionary) -> Dictionary:
	var hu := td["unit"] as GameUnit
	var by := CoreActivation.rules_holder(hu)
	var tough: int = maxi(CoreActivation.rules_core().rules_unit_rating(AiEv.rules_view(by, false), "Tough"), 1)
	var alive: int = maxi(by.get_alive_count(), 1)
	return {"dist": float(td["d"]), "activated": bool(td.get("activated", false)),
		"in_cover": CoreActivation.unit_in_cover(by, self), "defense": by.get_defense(),
		"is_hero": by.is_hero(), "has_upgrade": false, "upgrade_cost": 0,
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
	for h in _side_units(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu != null and hu.unit_id == prev_id:
			prev = hu
			break
	if prev == null or unit_gone(prev) or off_field(prev):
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
## path (clone/planner/position solver): the rules core's charge gate (`NmlCore.charge_gate`: aircraft, the band
## incl. Melee Shrouding, the p.11 difficult cap, the executable corridor); this words its first failing clause.
## Futility and the dangerous toll are EV PREFERENCES, not legality — the adopting brain may
## overrule those knowingly; it may never break a rule.
func charge_illegal_why(unit: GameUnit, tgt: GameUnit, band_in: Variant) -> String:
	# The core's charge band against the target: its Rapid Charge grant added, its Melee Shrouding cut.
	var vs := CoreActivation.charge_band_vs(self, unit, tgt, band_in)
	var gap := float(vs.get("gap_in", CoreActivation.melee_gap_in(unit, tgt)))
	var gate := CoreActivation.charge_gate(self, unit, tgt, vs.get("charge_own", vs["charge_band"]), gap)
	match str(gate["clause"]):
		"": return ""
		"aircraft": return "aircraft cannot be charged"
		"band": return "out of charge band (%.1f\" > %.1f\")" % [gap, float(vs["charge_band"])]
		"difficult": return "difficult cap (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
		"corridor": return "corridor cannot reach contact within %.1f\"" % float(gate["effective_band_in"])
	return str(gate["reason"])


func melee_futile_against(unit: GameUnit, target_unit: GameUnit) -> bool:
	if target_unit == null:
		return true
	var our_melee: Array = AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.melee_profiles(_unit_weapons(unit))), unit)
	if our_melee.is_empty():
		return false
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target_unit, CoreActivation.unit_in_cover(target_unit, self), CoreActivation.counter_models(target_unit))
	return AiEv.melee_ev(our_melee, us, them, true, CoreActivation.melee_gap_in(unit, target_unit)) < FUTILE_CHARGE_EV


## The nearest living enemy this unit's melee CAN plausibly hurt (same exclusions as
## nearest_human_unit: reserves, joined heroes, aircraft for melee-only units). Null when every
## enemy is beyond the floor — the caller then keeps its original target (contest beats idle).
func nearest_hurtable_enemy(unit: GameUnit) -> GameUnit:
	if army_manager == null or is_passenger(unit):
		return null
	var from := unit_centre(unit)
	var best: GameUnit = null
	var best_d := INF
	for h in _side_units(enemy_slot_of(unit)):
		var hu := h as GameUnit
		if hu == null or unit_gone(hu) or off_field(hu):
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


## The roll at the activation start. Where the members of a joined unit roll for themselves (PENDING_EPOCH_JOINED_EXTRA_MOVES) the
## core rolls, each bearer his own, noted and recorded here: {"each": {unit key: inches}}. Else the one roll of the unit.
func _start_roll(board: int, unit: GameUnit, report: Dictionary) -> Dictionary:
	var each: Dictionary = _core_node_ready().roll_start_inches(board, unit.unit_id, _rng.state, AiActRecorder.rules_epoch) if board != 0 else {}
	if each.is_empty():
		var one := CoreActivation.bounding_roll(unit, _rng)
		_walk_start = float(one.get("inches", 0.0))   # the charge gate asks with the rolled inches
		return one
	var own: Dictionary = each["own"]
	_walk_start = own if not own.is_empty() else 0.0
	_rng.state = int(each["state"])
	if not own.is_empty():
		report["bounding_in"] = own   # `CoreActivation.ai_transcript` tells the core
	for line in each["lines"]:
		_rule_note(report, str(line), true)
	AiActRecorder.traced_rolls(_move_act_seq, own)
	return {"each": own}


func _act(unit: GameUnit, start: Dictionary = {}) -> Dictionary:
	# A charge with no travel still owns a fresh activation budget: its snap may
	# not spend movement left by the previous unit or previous round.
	last_move_budget_in = 0.0
	last_move_paths = []
	var report := ActIntent.blank_report(unit)   # {text, travels} rule_notes — every applied special rule surfaces in the battle log
	var route := str((start if not start.is_empty() else CoreActivation.solo_activation_start(self, unit, false)).route)
	if route != "ground":   # the core's start; empty holds, flight is its own straight Advance (no tree, no charge)
		if route != "empty" and route != "flight":
			push_error("SoloController._act: no ground start for %s: %s" % [unit.get_name(), start])
		return _act_aircraft(unit, report) if route == "flight" else report
	# REGROUP: the rules core rules whether the unit starts torn (GF Advanced 3.6.0 p.7, see the door). Its action this
	# activation is to GATHER, overriding fight/objective. Shooting after is still allowed.
	if CoreActivation.regroup_required(self, unit):
		return _act_regroup(unit, report)
	var target_unit := _ai_pick_move_target(unit, report)
	if target_unit == null:
		return report
	var weapons := _unit_weapons(unit)
	# The activation's ONE core board: the bands door, the Speed Feat door and the charge gate read it; it is freed right
	# after the charge gate (no return in between).
	var board := CoreActivation.capture_sc(self)
	# Bounding (army books 3.6: "When this unit is activated, you may move all models with this rule in it by up to
	# D3+1\""; Wolfborn / Rapid Blink / Wave-Step D3, their Enhanced forms 2D3): valued as a move-band bonus on the WHOLE
	# plan, so the EV solver, the decision tree and the executor all see the longer reach. Which member moves the unit and
	# its dice are the core's (`NmlCore.bounding_roll`), rolled on the controller's seeded stream; the records stay here.
	var bounding := _start_roll(board, unit, report)
	var bounding_in := float(bounding.get("inches", 0.0))
	if bounding.has("rule"):
		report["bounding_in"] = bounding_in   # `CoreActivation.ai_transcript` tells the core
		var bounding_rule := str(bounding["rule"])
		var bounding_dice := int(bounding["dice"])
		var bounding_plus := int(bounding["plus"])
		var bounding_faces: Array = Array(bounding["faces"])
		if _rng_trace_enabled:
			for face in bounding_faces:
				record_decision({"kind": "rng", "tag": "bounding_d3", "value": int(face), "lo": 1, "hi": 3})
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
	# Coverage wave: the Speed Feat — once per GAME, +2\"/+4\" on one move. NACHTMAHR spends it in the last two rounds'
	# first move (the endgame push, where an extra 2\" buys arrivals), logged + recorded; the flag pins the once. The core
	# answers whether the unit's ONE feat is still open (`NmlCore.speed_feat_spend`; a Speed Feat Aura hands the unit that
	# feat, EPOCH_130_SPEED_FEAT_FAMILY). E2 (EPOCH_76_MOVE_FIXES): the bonus still rides the planning bands, but the spend
	# waits for the settled action (_settle_speed_feat) — a later re-gate may still turn this activation into a Hold.
	var feats_pending: Array = []
	var feat := CoreActivation.speed_feat_spend(self, unit, board) if _rounds_left() <= 2 else {}
	if bool(feat.get("open", false)):
		var taken := {"name": str(feat["name"]), "advance": float(feat["advance_mod"]), "rush": float(feat["rush_mod"])}
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_76_MOVE_FIXES:
			feats_pending.append(taken)
		else:
			_spend_speed_feat(unit, report, taken)
	# The working bands are the core's (`NmlCore.activation_bands`): the printed bands with every band rule (Musician,
	# Grounded Speed, granted moves ...), the rolled Bounding inches and the spent feat; the target's Rapid Charge Mark
	# and Melee Shrouding below. `charge_reach` is the charge band before the Mark.
	var bands := CoreActivation.activation_bands(self, board, unit, target_unit, bounding.get("each", bounding_in), feat)
	for line in bands.get("lines", []):   # the core's band verdicts (Grounded Speed, Ethereal) - rules-must-log
		_rule_note(report, "%s — %s" % [unit.get_name(), str(line)], false)
	var advance := float(bands.get("advance", 0.0))
	var rush := float(bands.get("rush", 0.0))
	var charge_reach := float(bands.get("reach", 0.0))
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
	var shoot_range := CoreActivation.joined_reach_in(self, unit)   # +Royal Legion (wave 4); the living chain's longest gun from 73
	# Targeting an Aircraft costs -12" of range (GF v3.5.1, system-scoped) and Ranged Shrouding another
	# -6" floored at 6" — every range gate below measures against THIS target, so both fold into the
	# working range once, here.
	var target_is_aircraft := is_aircraft(target_unit)
	if shoot_range > 0:
		shoot_range = int(CoreActivation.reach_vs(self, float(shoot_range), target_unit, unit))
	# The archetype's "better than" (Solo & Co-Op v3.5.0 p.1) is filled with the EV metric in the REAL
	# game (AiEv.classify — Furious/Thrust/Impact weigh the melee side); the sim keeps the frozen
	# AiArchetype.classify heuristic, so its fairness oracle is untouched.
	var archetype := AiEv.classify(weapons, AiEv.ctx_for(unit, false, 0))
	var obj_pick := _ai_pick_objective(unit, centre, rush)
	var obj_pos: Vector3 = obj_pick["pos"]
	var has_obj: bool = obj_pick["has"]
	var obj_dist: float = obj_pick["dist"]
	# The charge gate measures the REAL base-to-base gap, not the coarse centre-to-centre distance (finding
	# 3): a wide/offset unit whose centres are >12" apart can still have bases inside the 12" charge band —
	# and must never DECLARE a charge whose true gap exceeds the band (GF/AoF v3.5.1 p.8).
	var charge_gap := float(bands.get("gap_in", CoreActivation.at_rest(self, CoreActivation.melee_gap_in.bind(unit, target_unit))))
	# Versatile Reach (wahl-effect wave): on activation the unit picks one effect for the rest of that
	# activation: every model in it with this rule either gets +4" shooting range or moves +2" when
	# charging. The AI picks the CHARGE mode exactly when the +2" turns
	# its target's charge from out-of-reach into reachable (the one case where the choice flips the
	# decision — documented heuristic); otherwise the +4" range mode, which every shot of the unit has anyway.
	if RulesRegistry.unit_rule_active(unit, "Versatile Reach") or float(bands.get("versatile_in", 0.0)) > 0.0:
		var vr_charge_in := float(RulesRegistry.unit_param(unit, "Versatile Reach", "charge_bonus_in", 2.0))
		var vr_range_in := float(CoreActivation.shoot_flags(unit)["versatile_reach_range_in"])
		var vr_unlocks: bool = (float(bands["versatile_in"]) > 0.0 if bands.has("versatile_in") else charge_gap > charge_reach and charge_gap <= charge_reach + vr_charge_in) \
				and not AiShooting.melee_profiles(weapons).is_empty()
		# Maintainer live-test finding (2026-07-19): the unlock must not blindly flip the plan into a
		# charge — pistols at (range +4") after an Advance can be the BETTER use of the pick. Compare
		# both modes' EV and choose like the Versatile Attack chooser does: unlocked-charge score vs
		# shooting at the post-Advance distance with every ranged profile's range boosted by +4".
		if vr_unlocks and _ai_versatile_reach_picks_charge(unit, target_unit, weapons, report, charge_gap,
				enemy_dist, advance, vr_charge_in, vr_range_in):
			bands = CoreActivation.activation_bands(self, board, unit, target_unit, bounding.get("each", bounding_in), feat, vr_charge_in)
			charge_gap = float(bands.get("gap_in", charge_gap))
		elif shoot_range > 0 and not vr_unlocks:   # shoot_range has the +4": the core's reach carries it from rules epoch 199
			record_decision({"kind": "target", "unit": unit.get_name(),
				"rule": "Versatile Reach: pick one — +4\" range when shooting chosen (no charge is unlocked by the +2\")",
				"candidates": [], "chosen": "+%.0f\" range" % vr_range_in, "why": "versatile reach: range mode",
				"data": {"shoot_range_in": shoot_range}})
	# The core folds the target's attackers-side Rapid Charge grant (Mark record, #845 option (b): this charge only) and
	# its Melee Shrouding (-3" to a min. of 6") into the working charge band; the table names both.
	var rcm_bonus := float(bands.get("rapid_mark_in", 0.0))
	charge_reach = float(bands.get("charge", 0.0))
	if rcm_bonus > 0.0:
		_rule_note(report, "Rapid Charge: %s gains %+.0f\" charge reach against the marked %s" % [
			unit.get_name(), rcm_bonus, target_unit.get_name()], true)   # dice-less reach grant — travels
	var charge_band := float(bands.get("charge_band", 0.0))
	if charge_band < charge_reach and charge_gap <= charge_reach and charge_gap > charge_band:
		_rule_note(report, "Melee Shrouding: %s denies the charge — band %.0f\" instead of %.0f\" (gap %.1f\")" % [
			target_unit.get_name(), charge_band, charge_reach, charge_gap], true)   # dice-less refusal — travels
	# Bug 22 (PDF p.11): a charge needing more than the 6" difficult cap whose every corridor to the
	# target crosses difficult terrain would be CAPPED SHORT — it is no legal intent, so the tree never
	# sees it as available (the wasted "charge falls short" activations from the live tests).
	# The rules core judges the cap and the corridor (`CoreActivation.charge_gate`), each clause on its own.
	var charge_gate := CoreActivation.charge_gate(self, unit, target_unit, bands.get("charge_own", charge_band), charge_gap, 0 if report.has("bounding_in") else board)
	if board != 0:
		_core_node_ready().release(board)
	var charge_capped := bool(charge_gate.get("difficult", false))
	if charge_capped and charge_gap <= charge_band:
		record_decision({"kind": "mission", "unit": unit.get_name(),
			"rule": "Difficult cap (%s): every charge corridor crosses difficult terrain and the gap exceeds 6\" — the charge cannot reach, the tree fights on without it" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "charge unavailable (difficult cap)", "why": "difficult-capped charge",
			"data": {"gap_in": charge_gap, "cap_in": DIFFICULT_MOVE_CAP_IN}})
	# #183: deterministic charges get one real-corridor proof before the tree may
	# see them. The gate probes the corridor only when the cheap rule clauses pass; the pure probe
	# neither moves models nor consumes planner/RNG/log state.
	var charge_probe: Dictionary = charge_gate if bool(charge_gate.get("probed", false)) else {}
	var charge_corridor_blocked := not bool(charge_gate.get("reachable", true))
	# Quick Shot (army-book, grill round 2 cut A: "may shoot after using Rush actions"): the unit's
	# move-and-shoot band is its RUSH distance, so the tree, the solver and the post-move gates all
	# measure the same working reach. GH #325 — a spell-granted Quick Shot (the target's
	# attackers-side token, e.g. Combat Ecstasy) reaches the same seam via the shared query.
	var quick_shot := CoreActivation.quick_shot(unit, target_unit)
	var refusals := _ai_charge_refusals(unit, target_unit, report, charge_gap, charge_band, target_is_aircraft,
		charge_capped, centre, tcentre)
	var charge_futile: bool = refusals["futile"]
	var charge_toll_blocked: bool = refusals["toll_blocked"]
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
	# through difficult ground caps this activation's reach at 6" (p.11) after the inches it rolled at its start.
	var seize_held: float = CoreActivation.reach_capped(self, unit, [obj_pos], [obj_dist], _walk_start)[0] if has_obj else 0.0
	var seize_reach := seize_held if seize_held > 0.0 else rush
	var overlay := _ai_mission_overlay(unit, target_unit, dec, ctx, action, do_shoot, action_why, has_obj, obj_pos,
		obj_dist, advance, rush, seize_reach, enemy_dist, tcentre, diff2, advance_shot_worth)
	action = int(overlay["action"])
	do_shoot = bool(overlay["shoot"])
	action_why = str(overlay["why"])
	# Keep the unit's adjusted reach for the Solo instruction (p.60). The planner can still replace this instruction.
	var instruction := CoreActivation.solo_hold_instruction(unit, weapons, shoot_range, enemy_dist, action, do_shoot)
	action = int(instruction["action"])
	do_shoot = bool(instruction["shoot"])
	var hold_rule := str(instruction["rule"])
	if not hold_rule.is_empty():
		action_why = "%s hold-and-shoot overlay" % hold_rule
	# Immobile / Artillery (GF/AoF v3.5.1 p.13): "may only use Hold actions" — the tree's move is overridden
	# to HOLD unconditionally; the unit still shoots when a target is in range (Artillery solo overlay p.57:
	# "If they are in range of enemies, they always use Hold and shoot"; can_shoot re-gates on range + LOS).
	# Rules 3.6 (SHO-16) Cumbersome: Rush, Charge and every other move but a plain Advance are closed;
	# a chosen Advance keeps its move and loses the shot. Holding stays open (it may shoot from here).
	var gate := CoreActivation.action_gate(unit, action, do_shoot, shoot_range > 0, true)
	var gated_by := str(gate["rule"])
	if not gated_by.is_empty():
		action = int(gate["action"])
		do_shoot = bool(gate["shoot"])
		action_why = "%s hold-only" % gated_by
	if gated_by == "Cumbersome":
		action_why = ("Cumbersome: %s advances but fires nothing" if action == AiDecision.Action.ADVANCE
			else "Cumbersome: %s's move is cut to Hold") % unit.get_name()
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
	# STEP-6 PLANNER HOOK (NML-995, plan D6): the core mission planner overrides the whole tree
	# decision (action, target, shot, destination) when its preset is live; the position solver and
	# the Wave-1 single-hooks below are subsumed and skipped. {} keeps everything byte-identical.
	var planner_used := false
	var planned_verb := -1   # the verb the adopted plan picked (-1: no plan)
	var pl := {}
	var _ph_plan := 0
	if act_wall_enabled():
		_ph_plan = _phase_enter()
	if _planner_active():
		pl = _solve_planner(unit, report)
	if act_wall_enabled():
		_phase_mark("plan", _ph_plan)
	if bool(pl.get("used", false)):
		if pl.has("declined"):
			_rule_note(report, "%s holds: the rules core declined the decision (%s)" % [unit.get_name(), str(pl["declined"])], true)
			record_decision({"kind": "action", "unit": unit.get_name(),
				"rule": "one-core-move MV-8: a core search decline in a shipped grade holds the unit",
				"candidates": [], "chosen": "HOLD", "why": str(pl["why"]), "data": {"declined": str(pl["declined"])}})
			report["action"] = AiDecision.Action.HOLD
			report["shoot"] = false
			report["can_shoot"] = false
			report["moved"] = false
			report["toward"] = AiDecision.Toward.ENEMY
			report["dist_in"] = enemy_dist
			return report
		planner_used = true
		action = int(pl["action"])
		planned_verb = action
		do_shoot = bool(pl["shoot"])
		dec["toward"] = int(pl["toward"])
		action_why = str(pl["why"])
		var ptarget := pl.get("target", null) as GameUnit
		if ptarget != null and ptarget != target_unit:
			target_unit = ptarget
			tcentre = unit_centre(target_unit)
			enemy_dist = MoveIntent.distance_inches(centre, tcentre)
		if pl.has("goal"):
			solver_used = true
			solver_goal = pl["goal"]
		# NML-1020 (parity-workflow bycatch): the hook just adopted a plan OVER the
		# tree's Immobile/Artillery override — the book allows Hold ONLY (p.13 /
		# solo p.57). Re-gate here: the shot survives, the move dies loudly.
		# Rules 3.6 (SHO-16) Cumbersome: the adopted plan obeys the same Hold-or-plain-Advance limit,
		# and its advance carries no volley. The move survives, the illegal leg dies loudly.
		var plan_gate := CoreActivation.action_gate(unit, action, do_shoot, shoot_range > 0, true) \
			if action != AiDecision.Action.HOLD else {"rule": ""}
		var held_by := str(plan_gate["rule"])
		if not held_by.is_empty():
			action = int(plan_gate["action"])
			do_shoot = bool(plan_gate["shoot"])
			solver_used = solver_used and action != AiDecision.Action.HOLD
		if not held_by.is_empty() and held_by != "Cumbersome":
			action_why = "%s hold-only (re-gated over the adopted plan)" % held_by
			_rule_note(report, "%s: the adopted plan wanted to MOVE an %s unit — re-gated to Hold (%s)" % [unit.get_name(), held_by, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))], true)
		elif held_by == "Cumbersome":
			action_why = "Cumbersome: adopted plan's advance carries no shot" if action == AiDecision.Action.ADVANCE \
				else "Cumbersome: adopted plan re-gated to Hold"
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
			var regate_band: Variant = rush if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 else bands.get("reach_own", bands.get("reach", 0.0))
			var charge_deny := charge_illegal_why(unit, target_unit, regate_band)
			if charge_deny != "":
				action = AiDecision.Action.RUSH
				action_why = "adopted charge re-gated (%s) — rushing instead" % charge_deny
				honesty_alarm("illegal charge adopted", "%s -> %s: %s" % [
					unit.get_name(), target_unit.get_name(), charge_deny])
				_rule_note(report, "%s: the adopted charge on %s was rejected (%s); rushes instead" % [
					unit.get_name(), target_unit.get_name(), charge_deny], true)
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
				tcentre = unit_centre(target_unit)
				enemy_dist = MoveIntent.distance_inches(centre, tcentre)
			solver_goal = sol["goal"]
	var flank := _ai_pick_flank(unit, target_unit, dec, ctx, action, do_shoot, action_why, solver_used, shoot_range,
		advance, enemy_dist)
	var flank_goal: Vector3 = flank["goal"]
	action = int(flank["action"])
	do_shoot = bool(flank["shoot"])
	action_why = str(flank["why"])
	if corridor_replaced_charge and not planner_used:   # a search plan replaced the tree: its probe says nothing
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
	report["toward"] = int(dec["toward"])
	var to_obj: bool = int(dec["toward"]) == AiDecision.Toward.OBJECTIVE and has_obj
	report["to_objective"] = to_obj   # main narrates "→ objective" instead of the enemy name (finding 1 label)
	report["target_acts_soon"] = report["target_acts_soon"] and report["target"] == target_unit and not target_unit.is_activated and not to_obj
	report["target"] = target_unit   # commit the final choice after checking the original pick above
	if to_obj:
		claim_marker(obj_pos)   # runner ledger: the NEXT spare unit this round fans to a different marker
	var placed := _ai_pick_goal(unit, target_unit, archetype, ctx, action, do_shoot, shoot_range, to_obj, solver_used,
		solver_goal, flank_goal, obj_pos, centre, tcentre, advance, rush, report)
	var to_flank: bool = placed["to_flank"]
	var goal: Vector3 = placed["goal"]
	var goal_dist := MoveIntent.distance_inches(centre, goal)
	# Extras for the MOVE decision record (_execute_move merges + clears them): the plausibility metrics
	# need the acting context the executor doesn't know — how boxed-in by enemies the unit was, whether
	# the move was mission play, and whether the base counts as LARGE (big-model maneuver acceptance).
	_move_extra = {"enemy_gap_in": charge_gap, "to_objective": to_obj, "flank": to_flank,
		"large": _move_base_radius_m(_moving_models(unit)) >= LARGE_BASE_RADIUS_IN * INCHES_TO_METERS}
	action = _ai_kite_guard(unit, action, to_obj, to_flank, shoot_range, enemy_dist)
	var demote := _ai_demote_capped_rush(unit, target_unit, action, do_shoot, action_why,
		shoot_range, goal, goal_dist, advance, enemy_dist)
	action = int(demote["action"])
	do_shoot = bool(demote["shoot"])
	action_why = str(demote["why"])
	# Rules 3.6 (SHO-16) SETTLED Cumbersome gate: the position solver, the flank doctrine and the
	# rush demote above rewrite the action AFTER the tree/plan gates, so settle it once more. A
	# Cumbersome unit ends on HOLD or a plain ADVANCE, never a volley after moving; the rule line
	# is emitted once per activation (the earlier gates may already have named it).
	var settled := CoreActivation.action_gate(unit, action, do_shoot, shoot_range > 0, false)
	if int(settled["action"]) != action or bool(settled["shoot"]) != do_shoot:
		action = int(settled["action"])
		do_shoot = bool(settled["shoot"])
		action_why = "Cumbersome: %s keeps only Hold or a plain Advance without a volley" % unit.get_name()
		if not cumb_named:
			_rule_note(report, "Cumbersome: %s may only Hold or take a plain Advance without a volley (rules 3.6)" % unit.get_name(), true)
	# A0 (NML-202): the AI feeds execute_intent() the SAME intent shape the player's
	# player_intent() will (PR 2) — one executor, no second truth for the move/shoot gates.
	var band_in: float = (rush if action == AiDecision.Action.RUSH
		else (advance if action == AiDecision.Action.ADVANCE else 0.0))
	var charge_own: Dictionary = CoreActivation.charge_band_vs(self, unit, target_unit, bands["reach_own"]).get("charge_own", {}) \
		if action == AiDecision.Action.CHARGE and bands.has("reach_own") else {}
	var intent := ActIntent.make(unit, action, target_unit, goal, band_in, do_shoot, {
		"charge_band_in": charge_band, "charge_own": charge_own, "shoot_range_in": shoot_range, "quick_shot": demote["quick_shot"],
		"enemy_dist_in": enemy_dist, "to_objective": to_obj, "to_flank": to_flank,
		"source": "ai", "why": action_why})
	var result := execute_intent(intent, report)
	# A turn can still settle the declared walk as a Hold. Only the settled action spends a Speed Feat.
	action = int(result["action"])
	if result.get("only_turned", false):
		action_why = "The block turned on the spot."
	_ai_record_action(unit, archetype, ctx, dec, action, action_why, enemy_dist, charge_gap, obj_dist)
	for taken in feats_pending:
		_settle_speed_feat(unit, action, report, taken)
	if planned_verb >= 0 and action != planned_verb:
		var shot_kind: bool = action in [AiDecision.Action.HOLD, AiDecision.Action.ADVANCE]
		var pick_shoot := str(pl.get("pick_shoot", ""))
		AiActRecorder.executed_verb(_move_act_seq, action, planned_verb)   # the verb that RAN
		if shot_kind and bool(report.get("can_shoot", false)):
			report["verb_corrected"] = true   # main records the volley targets it really fires at
			report["verb_pick_shoot"] = pick_shoot
		elif shot_kind and pick_shoot != "":
			AiActRecorder.executed_volley(_move_act_seq, [])   # no volley: the pick's own target does not stand
	return result


## The AI's move target this activation: the nearest enemy, the commander's persisted target, the #319
## commitment and the #321 futile-melee retarget; commits the pick. null = no enemy left (the unit holds).
func _ai_pick_move_target(unit: GameUnit, report: Dictionary) -> GameUnit:
	var target_unit := nearest_human_unit(unit)
	if target_unit == null:
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:   # G4R5 R8b: no activation passes without a line
			_rule_note(report, "%s: no enemy unit to act against — it holds" % unit.get_name(), false)
		return null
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
	return target_unit


## The marker the AI walks to: the nearest uncontrolled one, dropped by a lower grade's mission_focus knob or
## when the remaining rounds cannot reach it. {pos, has, dist}.
func _ai_pick_objective(unit: GameUnit, centre: Vector3, rush: float) -> Dictionary:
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
		var rounds_left: int = _rounds_left()
		var reach_in: float = float(rounds_left) * rush + OBJECTIVE_CONTROL_IN
		if obj_dist > reach_in:
			has_obj = false
			obj_dist = INF
			record_decision({"kind": "mission", "unit": unit.get_name(),
				"rule": "Objective reachability: a marker beyond remaining-rounds reach is no mission — fight/hold instead",
				"candidates": [], "chosen": "ignore unreachable objective",
				"why": "marker out of reach (%d round(s) left)" % rounds_left,
				"data": {"rounds_left": rounds_left, "reach_in": reach_in}})
	return {"pos": obj_pos, "has": has_obj, "dist": obj_dist}


## Versatile Reach, the AI's pick of the two book effects: true = the +2" charge (it unlocks a charge whose EV beats
## the +4"-range volley after an Advance). The bonuses themselves are applied by _act.
func _ai_versatile_reach_picks_charge(unit: GameUnit, target_unit: GameUnit, weapons: Array, report: Dictionary,
		charge_gap: float, enemy_dist: float, advance: float, vr_charge_in: float, vr_range_in: float) -> bool:
	var vr_charge_better := false
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target_unit, CoreActivation.unit_in_cover(target_unit, self), CoreActivation.counter_models(target_unit), _held_now(target_unit))
	var our_melee: Array = AiEv.stamp_sergeant(filter_limited(unit, AiShooting.melee_profiles(weapons)), unit)
	var their_melee: Array = AiEv.stamp_sergeant(filter_limited(target_unit, AiShooting.melee_profiles(_unit_weapons(target_unit))), target_unit)
	var charge_ev := AiEv.charge_score(our_melee, us, their_melee, them, CoreActivation.melee_gap_in(unit, target_unit))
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
	return vr_charge_better


## Charges the AI leaves off its menu by expected value: a melee that cannot plausibly hurt the target (#321) and a
## forced Dangerous crossing whose toll eats the charge's value (#316). {futile, toll_blocked}.
func _ai_charge_refusals(unit: GameUnit, target_unit: GameUnit, report: Dictionary, charge_gap: float,
		charge_band: float, target_is_aircraft: bool, charge_capped: bool, centre: Vector3, tcentre: Vector3) -> Dictionary:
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
	return {"futile": charge_futile, "toll_blocked": charge_toll_blocked}


## The AI's mission overlays on the tree's pick: final-round urgency, endgame convergence, the EV-floor rush and
## the round plan's promised arrival. Turns the move toward a marker (dec.toward); {action, shoot, why}.
func _ai_mission_overlay(unit: GameUnit, target_unit: GameUnit, dec: Dictionary, ctx: Dictionary, action: int,
		do_shoot: bool, action_why: String, has_obj: bool, obj_pos: Vector3, obj_dist: float, advance: float,
		rush: float, seize_reach: float, enemy_dist: float, tcentre: Vector3, diff2: SoloDifficulty,
		advance_shot_worth: bool) -> Dictionary:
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
			and str(_round_task(unit, _plan_for_round()).get("kind", "")) == "seize" \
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
	return {"action": action, "shoot": do_shoot, "why": action_why}


## Fast-unit flanking doctrine: a firing anchor with range and line of sight on the target's flank instead of
## walking blind at it. {goal (NO_OBJECTIVE = none), action, shoot, why}.
func _ai_pick_flank(unit: GameUnit, target_unit: GameUnit, dec: Dictionary, ctx: Dictionary, action: int,
		do_shoot: bool, action_why: String, solver_used: bool, shoot_range: int, advance: float,
		enemy_dist: float) -> Dictionary:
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
	return {"goal": flank_goal, "action": action, "shoot": do_shoot, "why": action_why}


## The decision record of the AI's settled action (developer mode): the tree's inputs and the reason.
func _ai_record_action(unit: GameUnit, archetype: int, ctx: Dictionary, dec: Dictionary, action: int,
		action_why: String, enemy_dist: float, charge_gap: float, obj_dist: float) -> void:
	var action_data := {"arch": archetype, "role": archetype_role_label(archetype),
		"objective": bool(ctx["objective"]), "in_way": bool(ctx["in_way"]),
		"enemy_in_charge": bool(ctx["enemy_in_charge"]), "shoot_after_advance": bool(ctx["shoot_after_advance"]),
		"enemy_dist_in": enemy_dist, "charge_gap_in": charge_gap, "obj_dist_in": obj_dist,
		"toward_objective": int(dec["toward"]) == AiDecision.Toward.OBJECTIVE}
	if musician_move_bonus_in(unit) > 0.0:
		# Dev-mode visibility (wave 5): the Musician bonus changed this unit's move reach.
		action_data["musician_bonus_in"] = musician_move_bonus_in(unit)
	record_decision({"kind": "action", "unit": unit.get_name(),
		"rule": "Solo v3.5.0 decision tree (archetype branch; EV fills the p.1 'better than')",
		"candidates": [], "chosen": AiDecision.action_name(action), "why": action_why, "data": action_data})


## Where the AI's move heads: the solver's spot, the marker, the flank anchor or the target; an objective-bound
## shooter keeps its shot from a seize-ring firing spot, and a mover side-steps a bigger friend's line of fire.
## {goal, to_flank}.
func _ai_pick_goal(unit: GameUnit, target_unit: GameUnit, archetype: int, ctx: Dictionary, action: int,
		do_shoot: bool, shoot_range: int, to_obj: bool, solver_used: bool, solver_goal: Vector3, flank_goal: Vector3,
		obj_pos: Vector3, centre: Vector3, tcentre: Vector3, advance: float, rush: float, report: Dictionary) -> Dictionary:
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
	return _naming_marker(report, action, {"goal": goal, "to_flank": to_flank})


## The AI keeps a held marker: no kite back off it while an enemy could seize the emptied marker (HOLD instead).
func _ai_kite_guard(unit: GameUnit, action: int, to_obj: bool, to_flank: bool,
		shoot_range: int, enemy_dist: float) -> int:
	# KITE OBJECTIVE GUARD (maintainer ruling): the naive "step back to the range edge" kite in the ADVANCE
	# branch below must not carelessly vacate a marker this unit already holds. Suppress it — HOLD and shoot
	# from the held spot — when an enemy could seize the emptied marker this round (one already contesting it,
	# or a not-yet-activated non-Shaken enemy that can still move into 3"). Most decisive in the final round.
	# Only the naive kite reaches here (solver/objective/flank paths preserve the marker already).
	if action == AiDecision.Action.ADVANCE and not to_obj and not to_flank \
			and shoot_range > 0 and enemy_dist <= float(shoot_range) \
			and _kite_would_abandon_objective(unit):
		action = AiDecision.Action.HOLD
		record_decision({"kind": "kite_guard", "unit": unit.get_name(),
			"rule": "Hold the marker: don't kite back off a held objective when an enemy could seize the emptied marker this round (decisive in the final round)",
			"candidates": [], "chosen": "HOLD and shoot in place",
			"why": "kite would abandon a held objective under threat",
			"data": {"final_round": _is_final_round()}})
	return action


## The AI's dominated-action check: a Rush capped to the Advance distance gains nothing, so a shooter with a
## target in range and sight after the capped move advances and shoots instead. {action, shoot, why}.
func _ai_demote_capped_rush(unit: GameUnit, target_unit: GameUnit, action: int,
		do_shoot: bool, action_why: String, shoot_range: int, goal: Vector3, goal_dist: float,
		advance: float, enemy_dist: float) -> Dictionary:
	# #812 TABLE HALF (GF v3.5.1 p.7): a RUSH whose executable budget is capped to the unit's Advance
	# distance (p.11 difficult cap on the corridor toward the goal) forfeits the shot for ZERO extra
	# inches — a dominated action. With a ranged weapon and a legal target in range + LOS after the
	# capped move, demote to ADVANCE and take the volley. Quick Shot units keep the Rush (they may
	# shoot after it), a joined one does not (maybe only one model may); a Slow unit's Advance is shorter than the cap.
	# To how many inches the corridor holds the Rush, 0 = not at all or no matter.
	var quick_shot := CoreActivation.quick_shot(unit, target_unit)   # asked of the FINAL target: a plan or the solver may have changed it
	var held_in: float = CoreActivation.reach_capped(self, unit, [goal], [goal_dist], _walk_start)[0] \
			if action == AiDecision.Action.RUSH and (not quick_shot or not unit.get_attached_heroes().is_empty()) \
			and shoot_range > 0 and goal_dist > DIFFICULT_MOVE_CAP_IN else 0.0
	if held_in > 0.0 and held_in <= advance and target_unit != null \
			and enemy_dist - held_in <= float(shoot_range) and _has_los(unit, target_unit):
		action = AiDecision.Action.ADVANCE
		do_shoot = true
		action_why = "rush demoted: capped to the advance distance"
		record_decision({"kind": "action", "unit": unit.get_name(),
			"rule": "%s: a rush capped to the advance distance forfeits the shot for nothing — chose advances (demoted)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
			"candidates": [], "chosen": "advances (demoted)",
			"why": "rush capped to advance distance",
			"data": {"budget_in": held_in, "advance_in": advance,
				"target": target_unit.get_name()}})
	return {"action": action, "shoot": do_shoot, "why": action_why, "quick_shot": quick_shot}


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
	var source: String = str(intent.get("source", "ai"))
	var goal_dist := MoveIntent.distance_inches(unit_centre(unit), goal)   # nothing has moved yet
	var charge_from := charge_from_in(unit, target, enemy_dist_in) if action == AiDecision.Action.CHARGE else enemy_dist_in
	var tcentre := unit_centre(target) if target != null else unit_centre(unit)
	_player_move = (source == "player")
	_charge_own = intent.get("charge_own", {})
	_walk_start = CoreActivation.start_inches(unit) if _player_move else report.get("bounding_in", 0.0)
	last_move_budget_own = {}
	last_charge_close_in = 0
	var log_from := decision_log.size()
	last_move_budget_in = 0.0
	last_move_climb_in = 0.0
	last_dangerous_dice = 0
	last_dangerous_unstable_unit = null
	last_move_toll_note = ""
	var dang := 0
	var move_inches := 0.0   # A4: what THIS move actually requested — not the raw band (the kite/
			# arrival branches deliberately ask for less; only a further, gate-driven shortfall is a cap)
	_door_only_turned = false
	var chain_before := chain_positions(unit)   # for `moved`: did the move below really shift a model
	match action:
		AiDecision.Action.RUSH:
			move_inches = minf(band_in, goal_dist) if (to_objective or to_flank) else band_in
			var previous_kind := _door_kind
			if not _player_move and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE and _is_regiment(unit):
				_door_kind = CoreActivation.CAP_RUSH
			dang = _move_toward(unit, goal, _marker_reach_in(goal, band_in, move_inches), false)
			_door_kind = previous_kind
		AiDecision.Action.CHARGE:
			# Close the REAL base-to-base gap to base contact, capped at the band (field-test finding 3): the
			# former "move toward the enemy centre, capped at rush" under-shot for wide/offset units and the
			# charge fell short within band. Charge is the one action exempt from steering easing.
			# The band is the Melee-Shrouding-adjusted CHARGE reach (same gate that declared the charge legal).
			dang = _charge_move(unit, target, charge_band_in)
		AiDecision.Action.ADVANCE:
			if to_objective or to_flank:
				move_inches = minf(band_in, goal_dist)
				dang = _move_toward(unit, goal, _marker_reach_in(goal, band_in, move_inches), false)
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
	# From the block-move epoch the core can settle a walk as a pivot. The volley and the transcript use that Hold.
	if not _player_move and _door_only_turned and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
		action = AiDecision.Action.HOLD
		report["only_turned"] = true
		intent = intent.merged({"action": action, "shoot": shoot_range_in > 0.0}, true)
	if not _player_move:
		report["action"] = action
		report["shoot"] = bool(intent.get("shoot", false))
	_player_move = false
	_charge_own = {}
	_walk_start = 0.0
	_move_extra = {}
	report["dangerous_models"] = dang
	report["dangerous_dice"] = last_dangerous_dice   # Bug 23: Tough-weighted (p.12 "as many dice as Tough")
	report["close_in"] = last_charge_close_in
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
	var d2 := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target)) if target != null else INF
	report["dist_in"] = d2
	report["charge_from_in"] = charge_from   # pre-move distance — the charge gates' measure (edge gap from 73)
	# The rules core's movement report (GF 3.6.1 pp. 1-2): Hold never moved, an Advance or Rush moved only when a model of
	# its chain shifted, every other action moved. It is a movement fact; Regroup and Aircraft write their own reports.
	report["moved"] = bool(CoreActivation.rules_core().intent_moved(action, PackedVector3Array(chain_before),
		PackedVector3Array(chain_positions(unit))))
	# A4 (NML-202): capped-move honesty — a player who watched their unit stop short of the
	# reach they were shown deserves the reason, not silence. AI intents never source this note
	# (its own narration already carries these reasons through record_decision). A move that
	# stayed put says so; its numbers never come from another action's record.
	if source == "player" and not bool(report["moved"]) \
			and (move_inches > 0.05 or action in [AiDecision.Action.ADVANCE, AiDecision.Action.RUSH]):
		_rule_note(report, "Auto: %s stays put" % unit.get_name(), true)
	elif source == "player" and move_inches > 0.05 and decision_log.size() > log_from:
		var mv: Dictionary = {}
		for i in range(decision_log.size() - 1, log_from - 1, -1):
			if str((decision_log[i] as Dictionary).get("kind", "")) == "move":
				mv = decision_log[i]
				break
		if not mv.is_empty():
			var mv_data: Dictionary = mv.get("data", {})
			var why := str(mv.get("why", ""))
			var achieved_in := float(mv_data.get("achieved_in", last_move_budget_in))
			var asked_in := float(mv_data.get("marker_band_in", move_inches))   # the core's grant for a marker order
			var capped: bool = last_move_budget_in < asked_in - 0.05 \
				or (why in ["difficult cap", "gate-legal shorten", "boxed reposition"] \
					and achieved_in < last_move_budget_in - 0.05)
			if capped:
				_rule_note(report, "Auto: moved %.1f\" of %.1f\" — %s" % [achieved_in, asked_in, why], true)
	if last_move_toll_note != "":
		_rule_note(report, last_move_toll_note, true)
	# Rules-must-log (DAT-16a): the AI's committed move names the move-band rules that widened it.
	var holder := CoreActivation.rules_holder(unit)   # the squad fallen, the move is the Hero's: his rules are named
	if bool(report["moved"]):
		var widened := MovementRangeController.move_band_rule_names_for_props(holder.unit_properties)
		for hero in unit.get_attached_heroes():   # a joined charge: the rules of everybody who had his own distance, once each
			if hero is GameUnit and last_move_budget_own.has(hero.unit_id):
				for rule in MovementRangeController.move_band_rule_names_for_props(hero.unit_properties):
					if not widened.has(rule):
						widened.append(rule)
		if not widened.is_empty():
			_rule_note(report, "%s: move bands widened by %s" % [unit.get_name(), ", ".join(widened)], true)
	# Traversal (army-book: "May move through friendly and enemy units"): the move itself crossed bases
	# the planner/gate would otherwise have routed around or clamped — that is invisible to the opponent,
	# so it travels. Terrain and the rest-position spacing rule are both still enforced (unlike Flying),
	# which is a local clarification, not a hidden decision — those two notes stay local.
	if is_traversal(holder) and bool(report["moved"]):
		_rule_note(report, "Traversal: moves through friendly and enemy units", true)   # invisible move-through — travels
		_rule_note(report, "Traversal: terrain is NOT ignored (unlike Flying)", false)   # local clarification — no travel
		_rule_note(report, "Traversal: may not end inside another unit — end stays clear", false)   # local clarification — no travel
	if CoreActivation.flies_through_units(holder) and bool(report["moved"]):
		_rule_note(report, "Flying: moves through friendly and enemy units", true)   # invisible move-through — travels
	# Rules 3.6 (EPOCH_73_V36): Artillery is no longer held to Hold actions — a moved gun says why it could.
	if bool(report["moved"]) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 \
			and holder.has_special_rule("Artillery"):
		_rule_note(report, "Artillery: moves like any unit under rules 3.6", true)
	# Pre-volley permission only. The core asks for sight and grants only when the settled gap allows a shot.
	var fire := _post_move_fire(intent, unit, target, d2)
	report["can_shoot"] = fire.direct
	if bool(report["can_shoot"]) and target != null:
		_note_nearest_model_reach(report, unit, target, shoot_range_in)
		_note_chain_reach(report, unit, target)
	if fire.quick:
		_rule_note(report, "Quick Shot: shoots after its Rush action", true)   # explains otherwise-impossible shots — travels
	# POST-MOVE RETARGET (Bug 27/28): a HOLD/ADVANCE always MAY shoot (OPR) — so if the decided target is
	# now out of range/LOS (or the objective-advance never set do_shoot), but the unit can still hit ANOTHER
	# enemy from here, shoot that one instead of wasting the volley. A Quick Shot unit's RUSH may shoot
	# too (army-book); a plain Rush and Charge (melee) are untouched. The move narration keeps its own
	# target; report["shoot_target"] drives the volley. A PLAYER intent never retargets (Automodus
	# "target only"): the player chose ONE target, so out of reach means "no shot" with its reason.
	if fire.retry:
		# _run_ai_shooting split-fires — each weapon picks its OWN in-range+LOS target — so opening the
		# can_shoot gate is enough; no need to thread a specific target through.
		var retgt: GameUnit = best_shoot_target_now(unit, action == AiDecision.Action.HOLD, action == AiDecision.Action.RUSH) if fire.pick else null
		if retgt != null:
			report["can_shoot"] = true
			_note_nearest_model_reach(report, unit, retgt, CoreActivation.reach_vs(self, float(shoot_range_in), retgt, unit))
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
const PREVIEW_STATE := ["last_move_paths", "last_move_block", "last_flow_order", "last_move_budget_in", "last_move_budget_own", "last_dangerous_dice", "last_dangerous_unstable_unit",
	"last_move_toll_note", "last_move_climb_in", "last_core_snap_in", "last_charge_close_in", "board_clamp_notes",
	"_rest_walls_cache", "_rest_walls_frame", "_move_extra", "_sidestep_budget", "_door_only_turned"]


## Automodus step 1.2 (#1828): the landing preview is the ONE executor in a sandbox, never a second
## truth. execute_intent (a charge lands on the core move door's snap) runs under _preview_depth: no
## broadcast, no decision record, no move record, no cast plan. The
## landing is read, `probe` reads its lines while the models still stand there, then the models and
## every executor scratch field go back. Returns {landing: [{model, pos, radius_m}], can_shoot, lines}.
func preview_intent(intent: Dictionary, probe := Callable()) -> Dictionary:
	var unit := intent["unit"] as GameUnit
	var models := _moving_models(unit)
	var spots := _positions_of(models)
	var saved := {}
	for field in PREVIEW_STATE:
		var value: Variant = get(field)
		saved[field] = value.duplicate(true) if value is Array or value is Dictionary else value
	_preview_depth += 1
	var report := execute_intent(intent.duplicate(), ActIntent.blank_report(unit))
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


## A drag spends the movement of this activation, including when a joined Hero was picked up.
static func auto_move_spent(main: Node, unit: GameUnit) -> bool:
	var host := CoreActivation.acting(unit)
	return main != null and CoreActivation.session_open(host.unit_id) \
		and (CoreActivation.session_of(host).has("auto_move") or CoreActivation.group_has_moved(main, host))


## A1 (NML-202, automodus PR 2) — the player's feeder into execute_intent(): one enemy click decides a
## whole legal activation (Charge / Advance & Shoot / Rush). Refusals come FIRST and move nothing
## ({"refused": <why>}, the caller narrates it and leaves the unit free); a legal intent is the SAME
## ActIntent shape _act builds, source "player", so execute_intent runs one gate for both feeders — no
## second truth for the move/shoot rules. quick_shot is computed the same way _act does (not listed in
## the plan's step 5 field list, but PR 3's Quick-Shot-after-Rush test needs it wired here to fire).
## Opening the picker and hovering build the same intent. Only the confirmed action logs the movement verdict.
func player_intent(unit: GameUnit, verb: int, target: GameUnit, point: Variant = null, log_verdict := false) -> Dictionary:
	var idle := CoreActivation.shaken_refusal(unit)
	if not idle.is_empty():
		return {"refused": idle}
	# The hold-only (Immobile; Artillery before rules 3.6) and Cumbersome limits are the core's (`NmlCore.action_gate`).
	var gate := CoreActivation.action_gate(unit, verb, true, true, true)
	var limit := str(gate["rule"])
	if (limit == "Immobile" or limit == "Artillery") and verb != AiDecision.Action.HOLD:
		return {"refused": "may only use Hold actions (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))}
	if limit == "Cumbersome" and int(gate["action"]) != verb:
		return {"refused": "Cumbersome: may only Hold or Advance (rules 3.6)"}
	if is_aircraft(unit) or _is_regiment(unit) or army_manager.transport_of(unit) != null:
		return {"refused": "moves by hand in this version"}
	if verb in [AiDecision.Action.ADVANCE, AiDecision.Action.RUSH, AiDecision.Action.CHARGE] and auto_move_spent(get_parent(), unit):
		return {"refused": "already moved this activation"}
	var bands: Dictionary = move_bands_for_unit(unit, movement_range, log_verdict)
	var more_in := musician_move_bonus_in(unit) + CoreActivation.rolled_inches(unit)
	var each := CoreActivation.bearer_bands(self, unit, target)   # each bearer's own start roll, else {}
	var advance := float(each.get("advance", float(bands.get("advance", 6)) + more_in))
	var rush := float(each.get("rush", float(bands.get("rush", 12)) + more_in))
	var charge := float(each.get("charge", float(bands.get("charge", bands.get("rush", 12))) + more_in))
	# Automodus 1.8b/1.8f (OD 5, OD 13): a Rush or an Advance to a FREE POINT is the AI's own move-to-position
	# intent — with to_objective, execute_intent steers at the goal and stops at the reach or the point, whichever
	# is nearer. It never shoots by itself: main lights the targets from the landing and the player picks the shot.
	if point is Vector3 and (verb == AiDecision.Action.RUSH or verb == AiDecision.Action.ADVANCE):
		var rushes := verb == AiDecision.Action.RUSH
		return ActIntent.make(unit, verb, null, point, rush if rushes else advance, false, {"to_objective": true,
			"source": "player", "why": "player intent: rushes to a point" if rushes else "player intent: advances to a point"})
	var shoot_range_in := CoreActivation.reach_vs(self, float(CoreActivation.joined_reach_in(self, unit)), target, unit)
	var enemy_dist_in := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target))
	var quick_shot := CoreActivation.quick_shot(unit, target)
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
			# Versatile Reach: a charge that needs the inches picks them (main says it when the charge runs).
			var vs := CoreActivation.charge_band_vs(self, unit, target, each.get("reach_own", charge))
			extra["versatile_in"] = float(vs["versatile_in"])
			var reach: Variant = vs.get("picked_own", charge + float(vs["versatile_in"]))
			vs = CoreActivation.charge_band_vs(self, unit, target, reach)
			extra["charge_own"] = vs.get("charge_own", {})
			var charge_band_in := float(vs["charge_band"])
			var deny := charge_illegal_why(unit, target, reach)
			if deny != "":
				return {"refused": deny}
			do_shoot = false
			extra["charge_band_in"] = charge_band_in
		AiDecision.Action.ADVANCE:
			do_shoot = shoot_range_in > 0.0 and limit != "Cumbersome"
			band_in = advance
		AiDecision.Action.RUSH:
			do_shoot = false
			band_in = rush
		_:
			action = AiDecision.Action.HOLD
	if target != null and action != AiDecision.Action.RUSH:
		var ref: Dictionary = CoreActivation.instinctive_check(
			self, unit, action, PackedStringArray([target.unit_id])).get("refused", {})
		var why := str(ref.get(target.unit_id, ""))
		if not why.is_empty():
			return {"refused": why}
	return ActIntent.make(unit, action, target, unit_centre(target), band_in, do_shoot, extra)


## Suggested target for the auto-verb pickers: highlights its ring and names it in the log for
## Charge (main.solo_begin_auto, where only a click on a lit enemy executes) and for the
## post-Advance shot (main._solo_open_shot_pick, where Enter or a click shoots it). Pure read, no
## state change. Charge picks the nearest enemy the charge gate would actually accept; Rush picks by
## the same base-to-base gap the charge gate itself measures; Advance/Hold prefer whatever the AI's
## own volley picker would shoot right now, falling back to the nearest enemy when nothing is in
## reach.
func suggest_target(unit: GameUnit, verb: int) -> GameUnit:
	if is_passenger(unit):
		return null
	match verb:
		AiDecision.Action.CHARGE:
			var bands: Dictionary = move_bands_for_unit(unit, movement_range, false)
			var more_in := musician_move_bonus_in(unit) + CoreActivation.rolled_inches(unit)
			var each := CoreActivation.bearer_bands(self, unit)
			var charge := float(each.get("charge", float(bands.get("charge", bands.get("rush", 12))) + more_in))
			return _nearest_enemy_where(unit, func(gu: GameUnit) -> bool:
				var vs := CoreActivation.charge_band_vs(self, unit, gu, each.get("reach_own", charge))
				var reach: Variant = vs.get("picked_own", charge + float(vs["versatile_in"]))
				return charge_illegal_why(unit, gu, reach) == "")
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
		if gu == null or unit_gone(gu) or off_field(gu):
			continue
		if int(gu.unit_properties.get("player_id", 0)) == own_pid:
			continue
		if not accept.call(gu):
			continue
		var d := CoreActivation.melee_gap_in(unit, gu)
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
	var us := AiEv.ctx_for(unit, CoreActivation.unit_in_cover(unit, self), CoreActivation.counter_models(unit))
	var them := AiEv.ctx_for(target, CoreActivation.unit_in_cover(target, self), CoreActivation.counter_models(target), _held_now(target))
	claim_expected(target, AiEv.shoot_ev(profiles, us, them, float(report.get("dist_in", 0.0))))


# ===== Aircraft activation (GF Advanced Rules v3.5.1 "Aircraft"; AI plausibility wave 1) =====

## One aircraft activation: the ONLY legal action is an Advance along a STRAIGHT line whose full length
## (the AI-section 30") must fit on the table — the aircraft may not use an edge to move less. It ignores
## every unit and all terrain while moving and stopping, can never seize or contest a marker, and shoots
## after the move like any advancing unit (targets get their range against IT reduced, not the reverse).
## The open choice — WHICH straight lane — is filled by the EV metric: the heading whose endpoint offers
## the best expected volley (a strafing run), with "stay away from the edges" as the no-shot fallback.
## REGROUP action (GF / AoF 3.6 p.7): a model out of coherency with its unit when the activation starts forces an
## action to bring it back into coherency. The gather is the rules core's
## (`NmlCore.unit_move` on the torn unit asked to stay put, rules epoch 133: the straggler pull capped by the action's band
## and the Difficult 6", short of an enemy's 1", as close as possible); which action carries it is the AI's pick
## (`_regroup_pick`: an Advance, or a Rush when the Advance gather stays torn). It lands through the move door's writer
## without a `move` record: the `regroup` action record below names it. An Advance may still shoot after (post-move
## retarget); a Rush may not. A gather the core refuses holds the unit with one line. No charge/objective this activation.
func _act_regroup(unit: GameUnit, report: Dictionary) -> Dictionary:
	var models := _moving_models(unit)
	var goal := MoveIntent.anchor_of(_positions_of(models))
	var pick := _regroup_pick(unit, goal)
	var rush := int(pick["kind"]) == CoreActivation.CAP_RUSH
	var r := _regroup_land(unit, pick, goal)
	report["action"] = AiDecision.Action.RUSH if rush else AiDecision.Action.ADVANCE   # a MOVE action
	report["moved"] = true   # a move action, as `_act` reads it (Indirect after moving)
	report["regroup"] = true
	report["dangerous_models"] = int(r.get("dangerous", 0))
	report["dangerous_dice"] = last_dangerous_dice
	# G4R3 F-T-REGROUP-LOG (EPOCH_73_V36): the Regroup rule names itself — it used to act silently.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		_rule_note(report, "Regroup: %s starts its activation out of coherency — it gathers back first%s" % [unit.get_name(),
			" (a Rush: an Advance cannot close the gap)" if rush else ""], false)
	record_decision({"kind": "action", "unit": unit.get_name(),
		"rule": "%s: a unit out of coherency at activation start MUST act to regroup — gather the stragglers before anything else" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "regroup (rush)" if rush else "regroup", "why": "torn at activation start (casualties)",
		"data": {"models": models.size(), "now_coherent": bool(r.get("ok", false)) and not bool(r.get("torn", true))}})
	# Regroup uses the chosen gather even when a best-effort move leaves the unit torn.
	if not CoreActivation.rules_core().rush_blocks_shooting(int(pick["kind"])):
		var retgt := best_shoot_target_now(unit, false)   # a regroup move never Holds
		if retgt != null:
			report["target"] = retgt
			report["can_shoot"] = true
	var casts := _plan_casts(unit, report)
	if not casts.is_empty():
		report["casts"] = casts
	return report


## Prefer Advance, then a longer Rush if the first gather is refused or still torn.
static func _regroup_prefers_rush(advance: Dictionary, bands: Dictionary) -> bool:
	return (not advance.ok or advance.get("torn", false)) and bands.gather_rush > bands.gather_advance


## Ask for both gathers on the same board. Only a successful Rush replaces the Advance answer.
func _regroup_pick(unit: GameUnit, goal: Vector3) -> Dictionary:
	var h := CoreActivation.move_board(self, unit)
	var bands := CoreActivation.activation_bands(self, h, unit, null, 0.0, {})
	if not bands.ok:
		if h != 0:
			_core_node_ready().release(h)
		return {"answer": bands, "kind": CoreActivation.CAP_ADVANCE, "band_in": 0.0}
	var adv := CoreActivation.ask_move(self, h, unit, CoreActivation.CAP_ADVANCE, goal, null, bands.gather_advance)
	var pick := {"answer": adv, "kind": CoreActivation.CAP_ADVANCE, "band_in": bands.gather_advance}
	if _regroup_prefers_rush(adv, bands):
		var rush := CoreActivation.ask_move(self, h, unit, CoreActivation.CAP_RUSH, goal, null, bands.gather_rush)
		if rush.ok:
			pick = {"answer": rush, "kind": CoreActivation.CAP_RUSH, "band_in": bands.gather_rush}
	_core_node_ready().release(h)
	return pick


## Lands the Regroup gather the core answered for the picked band through the move door's writer (no `move` record; the
## `regroup` action record names it), or holds the unit when the core refused it. Returns the landed answer.
func _regroup_land(unit: GameUnit, pick: Dictionary, goal: Vector3) -> Dictionary:
	var r: Dictionary = pick["answer"]
	last_move_paths = []
	if not bool(r.get("ok", false)):
		_regroup_hold(unit, r)
		return r
	core_move_landed += 1
	return CoreActivation.land_move(self, unit, r, float(pick["band_in"]), goal, false, false)


## A Regroup gather the rules core refused (D-PAR1: an illegal step is not landed): the unit holds, with one line naming
## the core's reason, counted with the move door's holds.
func _regroup_hold(unit: GameUnit, r: Dictionary) -> void:
	var illegal: Array = r.get("illegal", [])
	var cls := str(r.get("reason", "no reason given")) if illegal.is_empty() \
		else "illegal %s" % str((illegal[0] as Dictionary).get("kind", "?"))
	core_move_holds[cls] = int(core_move_holds.get(cls, 0)) + 1
	var line := "%s holds: the rules core refused the regroup (%s)" % [unit.get_name(), cls]
	if move_log.is_valid():
		move_log.call(line)
	else:
		board_clamp_notes.append(line)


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
	var notes := board_clamp_notes.size()
	var flew := _aircraft_move(unit, dir2, move_in)
	if AiActRecorder.rules_epoch >= 199 and board_clamp_notes.size() > notes:
		report["flight_logged"] = true
	_move_extra = {}
	report["aircraft"] = true   # main narrates "flies" and skips ground-move framing
	if not flew:   # the door refused the run: the activation ends where the unit stands (its hold line is logged)
		return report
	# The core's action limits (GF Core Rules v3.6.1 pp. 1–2, Aircraft and Shaken): Advance only, even Shaken; a
	# Shaken aircraft stays idle after its mandatory move, so no shot.
	var gate := CoreActivation.action_gate(unit, AiDecision.Action.ADVANCE, true, true, false)
	report["action"] = int(gate.action)
	report["moved"] = true
	# Post-move targeting/shooting exactly like a ground advance: nearest valid target from the NEW
	# position; the aircraft's own shooting suffers no penalty (the -12" applies only AGAINST it).
	if not bool(gate.shoot):
		return report
	var target_unit := nearest_human_unit(unit)
	if target_unit == null:
		return report
	report["target"] = target_unit
	var shoot_range := AiArchetype.max_range_inches(weapons) + CoreActivation.range_bonus_in(self, unit)
	if shoot_range > 0:
		shoot_range = int(CoreActivation.reach_vs(self, float(shoot_range), target_unit, unit))   # Aircraft + Shrouding
	var d2 := MoveIntent.distance_inches(unit_centre(unit), unit_centre(target_unit))
	report["dist_in"] = d2
	# The core chooses the post-flight gap. Keep the centre for the report and earlier recordings.
	# An Aircraft advances with the moving Indirect waiver and no grant or Cumbersome veto.
	var fire := _post_move_fire(
		{"action": AiDecision.Action.ADVANCE, "shoot": true, "shoot_range_in": shoot_range,
			"rules_epoch": AiActRecorder.rules_epoch, "aircraft_centre_in": d2}, unit, target_unit, d2, true)
	report["shoot"] = bool(fire.direct) or bool(fire.retry)
	report["can_shoot"] = bool(fire.direct)
	# Post-move retarget for the strafing aircraft too (Bug 27/28): after the mandatory straight run its
	# decided target may be out of arc — fire on whatever it CAN now reach.
	if bool(fire.pick) and best_shoot_target_now(unit, false) != null:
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
		for h in _side_units(human_slot):
			var hu := h as GameUnit
			if hu == null or hu.is_destroyed() or off_field(hu):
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
	var live := AiActRecorder.rules_epoch >= 199
	var bases := CoreActivation._contact_rows(unit, {}) if live else PackedFloat64Array()
	var longest := -1.0
	var fallback := Vector2.ZERO
	for c in candidates:
		var dir := c as Vector2
		var endpoint := centre + Vector3(dir.x, 0.0, dir.y) * move_m
		var margin := minf(half.x - BOUNDS_MARGIN_M - own_r - absf(endpoint.x), half.y - BOUNDS_MARGIN_M - own_r - absf(endpoint.z))
		if live:
			var lane: Vector2 = CoreActivation.rules_core().aircraft_lane(bases, dir * move_m, half, AiActRecorder.rules_epoch)
			margin = lane.y
			if lane.x > longest + 0.000001:
				longest = lane.x
				fallback = dir
		if margin < 0.0:
			continue
		legal += 1
		var ev := 0.0
		for e in enemies:
			var them := AiEv.ctx_for(e as GameUnit, CoreActivation.unit_in_cover(e as GameUnit, self), 0, _held_now(e as GameUnit))
			var dist := MoveIntent.distance_inches(endpoint, unit_centre(e as GameUnit))
			var e_los: bool = not los_checker.is_valid() \
				or bool(los_checker.call(Vector3(endpoint.x, centre.y, endpoint.z), unit_centre(e as GameUnit)))
			if e_los:
				ev = maxf(ev, AiEv.shoot_ev(profiles, us, them, dist))
		if ev > best_ev + 0.0001 or (absf(ev - best_ev) <= 0.0001 and margin > best_margin):
			best_ev = ev
			best_dir = dir
			best_margin = margin
	if best_dir == Vector2.ZERO:
		if live:
			return {"dir": fallback, "ev": 0.0, "why": "longest straight run on the table", "legal": 0}
		best_dir = Vector2(-centre.x, -centre.z).normalized() if Vector2(centre.x, centre.z).length() > 0.001 else Vector2(0, 1)
		return {"dir": best_dir, "ev": 0.0, "why": "no legal full-length lane — inward fallback", "legal": 0}
	return {"dir": best_dir, "ev": maxf(best_ev, 0.0),
		"why": ("strafing run (best expected volley)" if best_ev > 0.0 else "no shot anywhere — keep lanes open"),
		"legal": legal}


## Execute the aircraft's straight move through the move door (`CoreActivation.aircraft_move`, one-core-move MV-6): every
## model shifts by the same delta - no planner, no spacing zones, no terrain gates, no dangerous tests (the rule ignores
## units and terrain while moving and stopping; only the actual model counts, bases block nothing). The door's legality
## checker judges the landing; `land_move` applies + broadcasts it like any AI move and the trails feed the same glide
## presentation. A refused run holds the unit with one battle-log line and answers false (the activation then ends).
func _aircraft_move(unit: GameUnit, dir: Vector2, move_in: float) -> bool:
	var models := _moving_models(unit)
	var positions := _positions_of(models)
	if positions.is_empty():
		return false
	var extra := _move_extra.duplicate()
	var r := CoreActivation.aircraft_move(self, unit, dir, move_in)
	if not bool(r.get("ok", false)):
		board_clamp_notes.append("%s holds: the rules core refused the Aircraft run (%s)" % [unit.get_name(), str(r.get("reason", ""))])
		return false
	var achieved_m := _achieved_m(positions, _positions_of(models))
	if AiActRecorder.rules_epoch >= 199 and achieved_m / INCHES_TO_METERS + 0.00001 < move_in:
		board_clamp_notes.append('%s flies %.2f" straight to the table edge (Aircraft)' % [unit.get_name(), achieved_m / INCHES_TO_METERS])
	# Straight move: every model shares the same delta, so centroid == per-model arc (schema-uniform keys).
	var rec_data := {"band_in": move_in, "budget_in": move_in,
		"arc_in": achieved_m / INCHES_TO_METERS, "achieved_in": achieved_m / INCHES_TO_METERS,
		"centroid_in": achieved_m / INCHES_TO_METERS, "dangerous_models": 0, "straight": true, "door": "core"}
	for k in extra:
		rec_data[k] = extra[k]
	record_decision({"kind": "move", "unit": unit.get_name(),
		"rule": "%s Aircraft: mandatory straight move, ignores all units and terrain while moving and stopping" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"candidates": [], "chosen": "", "why": "aircraft lane", "data": rec_data})
	return true


## Final-round helpers (objective urgency): round data is injected by main (round_provider +
## game_rounds); without it the urgency never fires (sandbox play, headless tests).
func _current_round() -> int:
	return int(round_provider.call()) if round_provider.is_valid() else 0


## NML-1010 wave C gate (C9.2): the board exactly as the planner captures it before a pick
## (the capture call in the activation path), for the round-end referee record
## (AiActRecorder.round_end) — main takes it BEFORE the table's round-end referee runs.
func capture_board() -> Dictionary:
	return BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), CoreActivation.unit_in_cover.bind(self), _has_los,
		terrain_type_at, int(ai_slot), los_env_key(), bool(_coop().get("coop", false)), _coop().get("ai_slots", []))


## End-of-game referee via `NmlCore.mission_winner` across all scoring modes (`escort`, `extract`,
## `sabotage`, `round_vp`, objective majority, surviving models). Returns "p1" / "p2" / "draw".
func end_verdict(owners: Array, alive1: int, alive2: int) -> String:
	var core: Object = _core_node_ready()
	if core == null or not core.has_method("mission_winner"):
		return "draw"
	var args := {"scoring": mission_scoring, "owners": owners, "vp": mission_vp,
		"markers": mission_markers, "alive1": alive1, "alive2": alive2}
	var h := 0
	if (mission_scoring == "escort" or mission_scoring == "extract") and army_manager != null:
		var edge := 0
		for mk in mission_markers:
			if edge == 0:
				edge = int((mk as Dictionary).get("deploy_edge", 0))
		var table_in := _table_half_extents() * 2.0 / INCHES_TO_METERS
		args["deploy_edge"] = edge
		args["table_w_in"] = table_in.x
		args["table_d_in"] = table_in.y
		var st := BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
			_current_round(), maxi(game_rounds, _current_round()), CoreActivation.unit_in_cover.bind(self), _has_los,
			terrain_type_at, 0, los_env_key(), bool(_coop().get("coop", false)), _coop().get("ai_slots", []))
		if not _core_header_done and bool(core.set_game_header(AiActRecorder._header_line(st, terrain_type_at))):
			_core_header_done = true
			_core_header_by_planner = false
		if _core_header_done:
			h = int(core.capture_plain(BattleSim.state_to_plain(st)))
	var v := str(core.mission_winner(h, args))
	if h != 0:
		core.release(h)
	return v if v != "" else "draw"


## Shared end-of-game referee for summary and finale verdict: delegates to a live controller's
## `end_verdict`, or calls `NmlCore.mission_winner(0, ...)` directly when no controller exists.
static func winner_side(controller, owners: Array, alive1: int, alive2: int) -> String:
	if controller != null:
		return controller.end_verdict(owners, alive1, alive2)
	var core: Object = ClassDB.instantiate("NmlCore")
	if core != null and core.has_method("mission_winner"):
		var v := str(core.mission_winner(0, {"scoring": mission_scoring, "owners": owners,
			"vp": mission_vp, "markers": mission_markers, "alive1": alive1, "alive2": alive2}))
		if v != "":
			return v
	return "draw"


func _is_final_round() -> bool:
	return game_rounds > 0 and bool(CoreActivation.rules_core().final_round(_current_round(), game_rounds))


## Rounds still to play INCLUDING the current one (1 = final round), the rules core's answer
## (`NmlCore.rounds_left`); 99 without round data, so every rounds_left gate stays silent in sandbox/tests.
func _rounds_left() -> int:
	if game_rounds <= 0 or not round_provider.is_valid():
		return 99
	return int(CoreActivation.rules_core().rounds_left(_current_round(), game_rounds))


## This unit's expected shooting wounds against `target` at `dist_in` — the endgame-convergence
## "is this fight marginal?" probe (same stamped profiles + ctx the tie-break EV uses; pure read).
func _shoot_ev_now(unit: GameUnit, target: GameUnit, dist_in: float) -> float:
	if target == null:
		return 0.0
	var profiles := AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.profiles_in_range(_unit_weapons(unit), 0.0)), unit)
	if profiles.is_empty():
		return 0.0
	var us := AiEv.ctx_for(unit, CoreActivation.unit_in_cover(unit, self), CoreActivation.counter_models(unit))
	var them := AiEv.ctx_for(target, CoreActivation.unit_in_cover(target, self), CoreActivation.counter_models(target), _held_now(target))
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


## Rules-must-log (Hero): when ONLY a joined hero's gun puts `target` in reach — the unit's own guns stop short of
## the nearest-model gap — the battle log names the book rule. Silent below EPOCH_73_V36.
func _note_chain_reach(report: Dictionary, unit: GameUnit, target: GameUnit) -> void:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 or target == null:
		return
	var own_in := int(CoreActivation.shoot_reach(self, unit, target, float(AiArchetype.max_range_inches(_unit_weapons(unit))), true)["reach_in"])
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
	if pu == null or unit_gone(pu) or off_field(pu) \
			or (pu.has_method("is_attached") and pu.is_attached()):
		return {"target": default_target, "continuity": "abort",
			"why": "abort standing close order: target gone — re-adopt the nearest enemy"}
	if default_target != null and default_target != pu:
		var bands: Dictionary = move_bands_for_unit(unit, movement_range)
		var rush: float = float(bands.get("charge", bands.get("rush", 12)))
		# The core's charge band against each enemy (its Rapid Charge grant, its Melee Shrouding), the fold _act reads.
		var near := CoreActivation.charge_band_vs(self, unit, default_target, rush)
		var far := CoreActivation.charge_band_vs(self, unit, pu, rush)
		if float(near.get("gap_in", INF)) <= float(near["charge_band"]) and float(far.get("gap_in", INF)) > float(far["charge_band"]):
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
	var system := RulesRegistry.system_of_unit(gu)
	var faction := RulesRegistry.faction_of_unit(gu)
	return CoreActivation.rules_core().caster_rule_active(AuraPicks.has_rule(gu, "Caster"), AuraPicks.has_rule(gu, "Caster Group"),
		RulesRegistry.map_for(system).is_empty(), RulesRegistry.has_primitive(system, faction, "Caster"),
		RulesRegistry.has_primitive(system, faction, "Caster Group"))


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
func _commander_ranged_hold(unit: GameUnit, target: GameUnit, _weapons: Array, action: int,
		toward: int, shoot_range: float, enemy_dist: float, ctx: Dictionary, diff: SoloDifficulty,
		rush_in: float) -> Dictionary:
	if diff == null or target == null:
		return {}
	if _commander_role(unit) != CmdRole.RANGED_LINE:
		return {}
	# NML-210: a unit the ROUND PLANNER sent to a marker is never frozen by the hold — the plan
	# already priced the volley trade (feasible arrival beats it), and freezing a promised runner
	# would rebuild the baseline's 82%-short pathology overlay by overlay.
	var plan_task := _round_task(unit, _plan_for_round()) if active_difficulty() != null else {}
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
			and (_has_los(unit, target) or CoreActivation.indirect_waives(unit, true))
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
	if not CoreActivation.dangerous_corridor_forced(self, from, to, probe_r):
		return out
	var dice := 0
	for m in models:
		dice += maxi(1, int((m as ModelInstance).wounds_max))
	# UX-21 (EPOCH_73_V36, rules 3.6): the whole joined unit tests once, for the wounds it has left.
	if dice > 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		dice = OPRArmyManager.dangerous_dice_for(unit)
	out["toll"] = float(dice) / 6.0
	var us := AiEv.ctx_for(unit, false, 0)
	var them := AiEv.ctx_for(target_unit, CoreActivation.unit_in_cover(target_unit, self), CoreActivation.counter_models(target_unit))
	var our_melee: Array = AiEv.stamp_sergeant(
		filter_limited(unit, AiShooting.melee_profiles(_unit_weapons(unit))), unit)
	var their_melee: Array = AiEv.stamp_sergeant(
		filter_limited(target_unit, AiShooting.melee_profiles(_unit_weapons(target_unit))), target_unit)
	out["cev"] = AiEv.charge_score(our_melee, us, their_melee, them, CoreActivation.melee_gap_in(unit, target_unit))
	out["refused"] = float(out["toll"]) >= float(out["cev"])
	return out


## Nearest alive-model distance (inches) from `unit` to a world position, the rules core's answer
## (`CoreActivation.nearest_model_gap_in` over `NmlCore.nearest_model_gap_in`); this adapter decides nothing.
func _nearest_model_gap_to_in(unit: GameUnit, pos: Vector3) -> float:
	return CoreActivation.nearest_model_gap_in(unit, pos)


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
	var space := CoreActivation.rest_space(self, unit, _deploy_footprint_radius(unit))
	var ring_m: float = (OBJECTIVE_CONTROL_IN - 1.0) * INCHES_TO_METERS   # 2" of the 3" seize bubble
	var candidates: Array = [obj_pos]
	for i in range(8):
		var ang := TAU * float(i) / 8.0
		candidates.append(obj_pos + Vector3(cos(ang), 0.0, sin(ang)) * ring_m)
	var best := NO_OBJECTIVE
	var best_travel := INF
	for c in candidates:
		var anchor := c as Vector3
		if not CoreActivation.rest_spot_legal(self, space, Vector2(anchor.x, anchor.z), anchor.y):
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
	var them := AiEv.ctx_for(target, CoreActivation.unit_in_cover(target, self), CoreActivation.counter_models(target), _held_now(target))
	var ring_ev := AiEv.shoot_ev(profiles, us, them, ring_in + CoreActivation.aircraft_cut_in(self, target, unit, range_in))
	if ring_ev <= 0.0:
		return none
	var base_ang := approach.angle()
	var space := CoreActivation.rest_space(self, unit, _deploy_footprint_radius(unit))
	var t2 := Vector2(tcentre.x, tcentre.z)
	var best := none
	var best_score := 0.0
	for mag in FLANK_ANGLES:
		var sides: Array = [1.0] if is_zero_approx(float(mag)) else [1.0, -1.0]
		for side in sides:
			var ang := base_ang + deg_to_rad(float(mag) * float(side))
			var p2 := t2 + Vector2.from_angle(ang) * (ring_in * INCHES_TO_METERS)
			var anchor := Vector3(p2.x, centre.y, p2.y)
			if not CoreActivation.rest_spot_legal(self, space, p2, anchor.y):
				continue   # off the table, on impassable ground or inside another unit's 1" spacing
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
	if pool.is_empty():
		return null
	var diff := active_difficulty()
	AiPlanner.playout_search = diff != null and diff.playout_search   # S-wave: per preset
	BattleSim.hero_fold = diff != null and diff.hero_fold
	_apply_aifix(diff)
	# D-wave: seat-aware depth — opener when OUR side made this round's first
	# activation (or nobody acted yet, i.e. we are about to open it).
	AiPlanner.opener_seat = int(_round_first_slot.get(_current_round(), ai_slot)) == int(ai_slot)
	var _ph_cap := 0
	if act_wall_enabled():
		_ph_cap = _phase_enter()
	var _prof_cap_t0 := PhaseTimer.start()
	var state := BattleSim.capture(army_manager, objectives_provider, objective_owner_of,
		_current_round(), maxi(game_rounds, _current_round()), CoreActivation.unit_in_cover.bind(self), _has_los,
		terrain_type_at, int(ai_slot), los_env_key(), bool(_coop().get("coop", false)), _coop().get("ai_slots", []))
	PhaseTimer.mark("capture", _prof_cap_t0)
	if act_wall_enabled():
		_phase_mark("capture", _ph_cap)
	var me: int = side_for(int((pool[0] as GameUnit).unit_properties.get("player_id", 0)))
	for k in state["units"]:
		var su: Dictionary = state["units"][k]
		if int(su["player"]) == me and not pool.has(su["unit"]):
			su["activated"] = true
	var act_rec := AiActRecorder.begin(state, me, pool, terrain_type_at)
	var _prof_srch_t0 := PhaseTimer.start()
	var _ph_core := 0
	if act_wall_enabled():
		_ph_core = _phase_enter()
	var pick := _core_plan(state, me)
	if act_wall_enabled():
		_phase_mark("core", _ph_core)
	PhaseTimer.mark("search", _prof_srch_t0)
	AiActRecorder.finish(act_rec, pick)
	if pick.has("brain"):
		record_decision({"kind": "brain", "unit": "", "rule": "developer leaf evaluator",
			"candidates": [], "chosen": "", "why": "Rust search consumed leaf values",
			"data": pick["brain"]})
	if not act_rec.is_empty():
		_act_line_seq = _move_act_seq   # this activation already has its FULL line
	if not bool(pick.get("used", false)):
		var held: GameUnit = pool[0]
		var why := _core_last_decline if not _core_last_decline.is_empty() else "no reason given"
		_planner_intent = {"unit": held, "round": _current_round(), "declined": why,
			"action": {"kind": AiDecision.Action.HOLD}, "target": null,
			"why": "core search declined (%s)" % why, "expectation": {"before": 0.0, "after": 0.0}}
		return held
	var chosen: GameUnit = (state["units"][pick["unit_key"]] as Dictionary)["unit"]
	var act: Dictionary = pick["action"]
	var victim_key := str(act.get("charge", act.get("shoot", "")))
	_planner_intent = {"unit": chosen, "round": _current_round(), "action": act,
		"target": (state["units"][victim_key] as Dictionary)["unit"] \
			if victim_key != "" and state["units"].has(victim_key) else null,
		"why": str(pick["intent"]), "expectation": pick["expectation"]}
	var pick_data := {"kept_back": int(pick.get("waits", 0)),
		"value": float((pick.get("expectation", {}) as Dictionary).get("before", -1.0))}
	record_decision({"kind": "planner", "unit": chosen.get_name(),
		"rule": "PLANNER_V0 unit pick (NML-995): the round is played out for the best openers; the strongest end-of-round position activates first",
		"candidates": [], "chosen": "activates next", "why": str(pick["intent"]), "data": pick_data})
	return chosen


## === NML-1073 M2-5: the SEARCH SEAM ==========================================
## One live NmlCore node per controller, one game header per game, one call per
## activation. Every input is built by the SAME helper the act recorder uses, so
## the corpus the parity gate replays and the dictionary the live game hands over
## are one shape, not two.
var _core_node: Object = null
var _core_header_done := false
var _core_header_by_planner := false      # the header in the core was sent by `_core_plan`, after `_apply_aifix`
var _core_terrain_sig := 0                # hash of the table board last handed to the core (the header's, or a refresh)
var _core_declines := {}                  # reason -> already warned (once per game)
var _core_last_decline := ""              # most recent core search decline reason (one-core-move MV-8)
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
## plan=<us> core=<us> capture=<us> move=<us>" line per activation. select/act/book are
## the three DISJOINT top-level stretches (they sum with other to total); plan/core/capture/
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
	for k in ["plan", "core", "capture", "move"]:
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
	return diff != null and diff.brain_knobs and brain_in_play()


## Search leaf_opener_only: the preset's `leaf_opener` flag AND the brain wired. env NML_LEAF_OPENER=0/1 forces it (A/B arm switch).
func _leaf_opener_on(diff: SoloDifficulty) -> bool:
	var forced := OS.get_environment("NML_LEAF_OPENER")
	if forced != "":
		return forced == "1"
	return diff != null and diff.leaf_opener and brain_in_play()


## Shipped-brain search breadth: the preset's `brain_breadth` AND the brain wired (the hand planner keeps the core default 10/3,
## its breadth was not measured). env NML_BRAIN_BREADTH=<int> forces it (0 = core default).
func _brain_breadth(diff: SoloDifficulty) -> int:
	return _breadth_of(diff, brain_in_play())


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
	return diff != null and diff.points_strength and not brain_in_play()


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


## True when the packed brain was accepted. Builds the node on first call.
func shipped_brain_ready() -> bool:
	return _core_node_ready() != null and not shipped_brain_sha.is_empty()


## True when the value brain plays this table's game: the core's one routing (`NmlCore.brain_plays`, which the core's
## `set_game_header` applies to its own leaf from the units' systems) asked for the table's set system and for every unit's.
## An AoF: Regiments table searches without the brain.
func brain_plays_table() -> bool:
	var node := _core_node_ready()
	if node == null or army_manager == null or not node.has_method("brain_plays"):
		return node != null
	var systems := [str(army_manager.table_system)]
	for unit in army_manager.game_units.values():
		systems.append(str((unit as GameUnit).unit_properties.get("game_system", "")))
	return systems.all(func(s: String) -> bool: return bool(node.brain_plays(s)))


## True when the accepted packed brain plays this game (the search knobs and the game record read this).
func brain_in_play() -> bool:
	return shipped_brain_ready() and brain_plays_table()


## The opponent NACHTMAHR runs for this table (`GameRecordCollector.opponent_brain`), from the routing the search reads.
func opponent_record(grade: String, dev_brain: bool) -> Dictionary:
	return GameRecordCollector.opponent_brain(grade, dev_brain, shipped_brain_sha if brain_in_play() else "", not brain_plays_table())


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


## Asks the Rust core for this activation. {} = declined (or the node could not
## be built), and the caller holds the unit with one log line.
func _core_plan(state: Dictionary, me: int) -> Dictionary:
	_core_last_decline = ""
	if _core_node_ready() == null:
		_core_last_decline = "core node not ready"
		note_plan("core:no_node")
		return {}
	if _core_header_done and not _core_header_by_planner:
		# The move door (`CoreActivation.capture_sc`) or the mission tally sent the header before the planner's first
		# pick, i.e. before `_apply_aifix` stamped the search knobs (breadth, table fidelity, hero fold). The core would
		# search the whole game at the defaults (top_k 10 instead of 128), so the planner sends its own header once.
		print("[CORE] HEADER re-sent at the planner's first pick: the core held a header sent before the search knobs")
		_core_header_done = false
	if not _core_header_done:
		# AiActRecorder._header_line IS the contract (profiles + terrain + knobs);
		# a second copy here would be a second thing to keep in step with acts.jsonl.
		var head := AiActRecorder._header_line(state, terrain_type_at)
		if not bool(_core_node.set_game_header(head)):
			_core_last_decline = str(_core_node.last_error())
			_core_warn_once(_core_last_decline)
			note_plan("core:header_refused")
			return {}
		_core_header_done = true
		_core_header_by_planner = true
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
	CoreActivation.fill_casters_in_plain(_core_node, plain, state)   # the Caster Group caster the card shows, no stored default
	AiActRecorder.note_casters(plain)   # the recorded act carries the caster the core uses, also when nobody chose
	AiActRecorder._stamp_gate_reads(state, plain)   # M2-0d per-unit charge-gate reads
	plain["second_wind"] = CoreActivation.second_wind_plain(state, self)
	var statics := {"opener_seat": AiPlanner.opener_seat,
		"playout_search": AiPlanner.playout_search,
		"fit_mode": false, "playout_net": {}}
	var sig := hash("%d:%d:%s" % [int(state.get("round", 0)), me, str(plain)]) \
		if AiPlanner.playout_search else 0
	var t0 := Time.get_ticks_usec()
	var out: Dictionary = _core_node.plan_with_rollout(plain, me, statics, sig)
	var dt := Time.get_ticks_usec() - t0
	if not bool(out.get("used", false)):
		var why := str(out.get("unsupported", "no reason given"))
		_core_last_decline = why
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


## Shapes the core's search answer with Vector3 destinations and the composed intent sentence.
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
		AiPlanner.trace = {"menus": {}, "scored": out.get("scored", []),
			"pool_idx": out.get("pool_idx", []), "rs": out.get("rs", []),
			"best_idx": int(out.get("best_idx", -1)),
			"runner_idx": int(out.get("runner_idx", -1)),
			"arbitration": out.get("arbitration")}
	var pick := {"used": true, "unit_key": str(best["unit_key"]), "action": act,
		"intent": AiPlanner.intent_line(state, best, runner, base, waits, note),
		"expectation": {"before": base, "after": after},
		"runner_up": runner, "waits": waits, "rolled_units": rolled}
	if out.has("brain"):
		pick["brain"] = out["brain"]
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


## Counts search seam outcomes into CoreActivation.legacy["plan_decline"] (the NML_TABLE_CENSUS dump):
## "core:used" = `_core_plan` answered; "core:<reason>" = it declined (and the unit holds).
static func note_plan(what: String) -> void:
	var d: Dictionary = CoreActivation.legacy.get("plan_decline", {})
	d[what] = int(d.get(what, 0)) + 1
	CoreActivation.legacy["plan_decline"] = d


func _core_warn_once(reason: String) -> void:
	if _core_declines.has(reason):
		return
	_core_declines[reason] = true
	push_warning("[CORE] the Rust search declined this activation (%s) — holding the unit." % reason)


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
	var in_cover := CoreActivation.unit_in_cover(unit, self)
	var terrain := -1
	if terrain_type_at.is_valid():
		terrain = int(terrain_type_at.call(unit_centre(unit)))
	var exposed := 0
	if army_manager == null:
		return
	for other in _side_units(enemy_slot_of(unit)):
		var gu := other as GameUnit
		if gu == null or gu.is_destroyed() or off_field(gu):
			continue
		var rng := AiArchetype.max_range_inches(_unit_weapons(gu)) + CoreActivation.range_bonus_in(self, gu)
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


## E2 (EPOCH_76_MOVE_FIXES): the once-per-game Speed Feat is spent only when the settled action moves the unit
## (ADVANCE, RUSH or CHARGE), as the core grants and stamps it (sim.rs speed_feat_band_in). A Hold keeps it.
func _settle_speed_feat(unit: GameUnit, action: int, report: Dictionary, taken: Dictionary) -> void:
	if CoreActivation.rules_core().speed_feat_moves(action):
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


## The planner as a position-solver-style overlay: executes the rollout intent the unit pick cached (R3) and maps it onto
## the solver-adoption shape. {} (no valid cached intent) => the caller keeps the decision-tree plan byte-identically.
## Core `sim::REPOSITION` (5): standalone Ethereal placement on Hold (`core/nml-core/src/sim.rs`).
const CORE_ACTION_REPOSITION := 5


## Emits the "planner" explainability record (intent sentence + expectation numbers).
func _solve_planner(unit: GameUnit, report: Dictionary = {}) -> Dictionary:
	var sp_diff := active_difficulty()
	AiPlanner.playout_search = sp_diff != null and sp_diff.playout_search   # S-wave: per preset
	BattleSim.hero_fold = sp_diff != null and sp_diff.hero_fold   # NML-1073 M5 BUG-3: per preset
	_apply_aifix(sp_diff)
	# R3: execute the rollout intent when it is still valid (same unit, same
	# round, target still alive) — re-deriving 1-ply would undo the tempo choice the
	# unit pick just made. Any mismatch falls through to the decision tree ({}).
	if not _planner_intent.is_empty() and _planner_intent["unit"] == unit \
			and int(_planner_intent["round"]) == _current_round():
		var cached: Dictionary = _planner_intent
		_planner_intent = {}
		if cached.has("declined"):
			record_decision({"kind": "planner", "unit": unit.get_name(),
				"rule": "one-core-move MV-8: a core search decline in a shipped grade holds the unit",
				"candidates": [], "chosen": "Hold (core declined)", "why": str(cached["why"]),
				"data": {"declined": str(cached["declined"])}})
			return {"used": true, "action": AiDecision.Action.HOLD, "shoot": false,
				"toward": AiDecision.Toward.ENEMY, "why": str(cached["why"]), "declined": str(cached["declined"])}
		var tgt: GameUnit = cached["target"]
		if tgt == null or not tgt.get_alive_models().is_empty():
			var cact: Dictionary = cached["action"]
			var raw_kind := int(cact.get("kind", AiDecision.Action.HOLD))
			var reposition := raw_kind == CORE_ACTION_REPOSITION
			var ckind := AiDecision.Action.HOLD if reposition else raw_kind
			var cexp: Dictionary = cached["expectation"]
			record_decision({"kind": "planner", "unit": unit.get_name(),
				"rule": "PLANNER_V0 (NML-995): executes the round-rollout intent decided at the unit pick",
				"candidates": [], "chosen": AiDecision.action_name(ckind),
				"why": str(cached["why"]),
				"data": {"win_before": float(cexp["before"]), "win_after": float(cexp["after"])}})
			var cout := {"used": true, "action": ckind, "shoot": cact.has("shoot"),
				"toward": AiDecision.Toward.OBJECTIVE if ckind == AiDecision.Action.RUSH \
					else AiDecision.Toward.ENEMY,
				"why": str(cached["why"]), "pick_shoot": str(cact.get("shoot", ""))}
			if reposition:
				if cact.has("dest") and cact["dest"] is Vector3:
					var d: Vector3 = cact["dest"]
					cout["teleport_to"] = Vector2(d.x, d.z)
					report["teleport_to"] = cout["teleport_to"]
					report["teleport_space"] = teleport_space_for(unit)
			elif cact.has("dest"):
				cout["goal"] = cact["dest"]
			if tgt != null:
				cout["target"] = tgt
			return cout
	# No cached rollout intent for this unit: the search declined it (or none was asked), so the decision tree plays the
	# activation. The GDScript 1-ply AiPlanner.plan that used to answer here said `used:false` in 13 of 13 soak cases.
	_planner_intent = {}
	var inst := CoreActivation.instinctive_check(self, unit, AiDecision.Action.HOLD)
	var mk := int(inst.get("mandatory_kind", -1))
	var mt: GameUnit = army_manager.get_game_unit_by_id(str(inst.get("mandatory_target", ""))) if mk >= 0 else null
	if mt != null:
		return {"used": true, "action": mk, "shoot": mk != AiDecision.Action.CHARGE,
			"toward": AiDecision.Toward.ENEMY, "target": mt, "why": "Instinctive"}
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
	var base_range_in: float = float(AiArchetype.max_range_inches(weapons)) + CoreActivation.range_bonus_in(self, unit)

	# Target + threat lists — every LIVE enemy of THIS unit's side (side-agnostic: both-AI arena defenders
	# target their own enemies). Aircraft are unshootable-for-free targets but valid firing targets.
	var bare := CoreActivation.quick_shot(unit, null)   # every enemy without a record of its own answers like this
	var targets: Array = []
	var threats: Array = []
	if army_manager != null:
		for g in army_manager.get_all_game_units():
			var gu := g as GameUnit
			if gu == null or unit_gone(gu) or off_field(gu):
				continue
			if int(gu.unit_properties.get("player_id", 0)) == own_pid:
				continue
			if gu.has_method("is_attached") and gu.is_attached():
				continue
			var gc := unit_centre(gu)
			var g2 := Vector2(gc.x, gc.z)
			var pen: float = CoreActivation.aircraft_cut_in(self, gu, unit, float(AiArchetype.max_range_inches(_unit_weapons(unit)))) if is_aircraft(gu) else 0.0
			targets.append({"centre": g2,
				"def_ctx": AiEv.ctx_for(gu, CoreActivation.unit_in_cover(gu, self), CoreActivation.counter_models(gu)),
				"range_penalty_in": pen, "quick": CoreActivation.quick_shot_among(unit, gu, bare)})
			threats.append({"centre": g2, "range_in": float(AiArchetype.max_range_inches(_unit_weapons(gu)))})
	if is_shooter and targets.is_empty():
		return {}

	# Legality + geometry closures (capture the acting unit's footprint + the live spacing zones once).
	var space := CoreActivation.rest_space(self, unit, _deploy_footprint_radius(unit))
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
		return CoreActivation.rest_spot_legal(self, space, pt, yy)
	# Friendly firing lanes to yield (Wave-1 coordination, extended to the whole candidate set).
	var corridors := _friendly_fire_corridors(unit)
	var lane_clear_m: float = _deploy_footprint_radius(unit) + LANE_CLEAR_MARGIN_IN * INCHES_TO_METERS
	var blocks_friend := func(pt: Vector2) -> bool:
		for c in corridors:
			var cd := c as Dictionary
			if Geom2D.point_seg_distance(pt, cd["a"], cd["b"]) < lane_clear_m:
				return true
		return false

	var naive_goal := obj_pos if to_obj else unit_centre(primary_target)
	var rush_shot := targets.any(func(t: Dictionary) -> bool: return t["quick"])
	for t: Dictionary in targets:
		t["advance_only"] = rush_shot and not bool(t["quick"])
	var params := {
		"quick_shot": rush_shot,   # a spot beyond the Advance band may be a shot at all
		"from": Vector2(centre.x, centre.z),
		"toward": Vector2(naive_goal.x, naive_goal.z),
		"advance_m": advance * INCHES_TO_METERS,
		"rush_m": rush * INCHES_TO_METERS,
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
		if gu == null or unit_gone(gu) or off_field(gu):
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


## The caster's casting net and its cast roll's base target, the rules core's (`NmlCore.casting_net`, the function its own
## cast reads): the casting records of the caster and the unit it joined, its weapon-borne Spell Amplifier and the conduit
## the cast rides, from `base` (the Caster entry's cast target when < 0). {net, target}.
static func caster_casting_net(unit: GameUnit, conduit_mod: int = 0, base: int = -1) -> Dictionary:
	if base < 0:
		base = int(RulesRegistry.unit_param(unit, "Caster", "cast_target", AiEv.core.spell_defaults()["cast_target"]))
	var chain: Array = []
	if unit != null:
		chain.append(unit.unit_properties.get("spell_records", []))
		if unit.get_attached_to() != null:
			chain.append((unit.get_attached_to() as GameUnit).unit_properties.get("spell_records", []))
	return CoreActivation.rules_core().casting_net(chain, CoreActivation.spell_amplifier_mod(unit), conduit_mod, base,
		AiActRecorder.rules_epoch)


## The first friendly Spell Conduit the caster may cast through, plus the Shaken ones that sat it out.
func caster_conduit(unit: GameUnit) -> Dictionary:
	if army_manager == null or unit == null or is_passenger(unit):
		return {"shaken": []}
	var rows: Array = []
	var sources: Array[Dictionary] = []
	var pid := int(unit.unit_properties.get("player_id", 0))
	var own: GameUnit = unit.get_attached_to() if unit.is_attached() else unit
	var caster_at: GameUnit = _caster_group_bearer_view(unit)
	if caster_at == null:
		caster_at = unit
	for cu: GameUnit in _side_units(pid):
		for rule: Dictionary in RulesRegistry.unit_rules_of_primitive(cu, "Spell Conduit"):
			sources.append({"rule": rule, "unit": cu})
			rows.append({"caster": cu == unit, "alive": cu.get_alive_count(), "reserve": off_field(cu),
				"gap_in": _link(AuraPicks.origin(cu, "Spell Conduit"), caster_at, rule.get("params", {}).get("range_in", SPELL_ACCUMULATOR_REACH_IN), true), "shaken": cu.is_shaken, "params": rule.get("params", {}),
				"same": (cu.get_attached_to() if cu.is_attached() else cu) == own})
	var answer: Dictionary = CoreActivation.rules_core().table_conduit(rows, AiActRecorder.rules_epoch)
	var shaken := Array(answer.shaken).map(func(i: int): return sources[i])
	if answer.source < 0:
		return {"shaken": shaken}
	var origin := sources[answer.source]
	return {"mod": answer.mod, "unit": origin.unit, "rule": origin.rule, "shaken": shaken}


## MOR-15b — the AI planner prices at the real cast target from EPOCH_73_V36; below it
## the plan stays blind (`priced_net = 0`). The human resolver always folds.
func caster_cast_target(unit: GameUnit, from_73_only := false) -> int:
	if unit == null or (from_73_only and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36):
		return int(AiEv.core.spell_defaults()["cast_target"])
	var conduit := caster_conduit(unit)
	return int(caster_casting_net(unit, int(conduit.get("mod", 0)))["target"])


func _apply_core_cast_payment(member: GameUnit, cost: int, threshold: int, spell_name: String,
		boost: int, boost_sources: Array, interference: int, interference_sources: Array, lent: Array = []) -> String:
	var payers: Dictionary = {}
	var order: Array[GameUnit] = [member]
	for src in lent + boost_sources + interference_sources:
		var su := (src as Dictionary)["unit"] as GameUnit
		if su != null and not order.has(su):
			order.append(su)
	var tokens: Array = []
	for u in order:
		payers[u.unit_id] = u
		tokens.append([u.unit_id, int(u.casts_current)])
	var boost_rows: Array = []
	for src in boost_sources:
		boost_rows.append([((src as Dictionary)["unit"] as GameUnit).unit_id, int((src as Dictionary)["tokens"])])
	var interference_rows: Array = []
	for src in interference_sources:
		interference_rows.append([((src as Dictionary)["unit"] as GameUnit).unit_id, int((src as Dictionary)["tokens"])])
	var answer: Dictionary = AiEv.core.cast_payment({
		"cost": cost, "spell": spell_name, "caster": member.unit_id,
		"threshold": threshold, "lent": CoreActivation._cast_payers(lent), "boost": boost, "boost_sources": boost_rows,
		"interference": interference, "interference_sources": interference_rows,
		"tokens": tokens, "rules_epoch": AiActRecorder.rules_epoch})
	if not bool(answer.get("ok", false)):
		return str(answer.get("why", "payment refused"))
	for row in answer.get("debits", []):
		var pair := row as Array
		var payer := payers.get(str(pair[0])) as GameUnit
		if payer == null:
			return "%s is not a payer of this cast" % str(pair[0])
		payer.spend_caster_points(int(pair[1]))
		_broadcast_casts(payer)
	return ""


## The one cast attempt of a single caster member: D3+X over the faction's BOOK-ORDERED spell list,
## cycle to the first valid spell (official); target + token economy filled by EV. Returns {} when
## the caster holds (no valid spell / no spell data), with the decision recorded either way.
## #320: `hold_out` (optional) receives ONE human-readable reason string on every hold path, so the
## caller can surface the decision in the battle log — a silent hold reads as a broken cast layer.
func _plan_member_cast(unit: GameUnit, member: GameUnit, hold_out: Array = []) -> Dictionary:
	var tokens: int = member.casts_current
	var spells := SpellsRegistry.spells_for_unit(member)
	var prices := CoreActivation.cast_payers(self, member, spells.map(func(s: Dictionary) -> int: return int(s.get("threshold", 0))))
	if tokens <= 0 and not prices.values().any(func(p: Array) -> bool: return not p.is_empty()):
		hold_out.append("no spell tokens left this round")
		return {}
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
	var unchanged: Array[String] = []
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
		elif (prices[threshold] as Array).is_empty():
			valid = false
			why = "not enough tokens"
		else:
			targets = _spell_targets(unit, member, entry, skip_zero_ev or ev_best_pick, unchanged)
			if targets.is_empty():
				valid = false
				why = "already active" if unchanged.has(entry["name"]) else "no valid target"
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
		var reason := ", ".join(unchanged) + " already active" if not unchanged.is_empty() else ""
		record_decision({"kind": "cast_skip", "unit": member.get_name(),
			"rule": "Hold tokens for unchanged effects" if not reason.is_empty() else "Solo v3.5.0 'Caster': D3+X pick, cycle-to-valid — no valid spell, don't cast",
			"candidates": candidates_rec, "chosen": "hold tokens", "why": reason if not reason.is_empty() else "no castable spell",
			"data": {"d3": d3, "caster_x": caster_x, "tokens": tokens}})
		hold_out.append(reason if not reason.is_empty() else "no castable spell (out of range, unaffordable, or not yet modeled)")
		return {}
	# — Token economy (officially open — the EV heuristics fill it): boost from OTHER friendly casters
	#   within 18" LoS (+1 each), gated by the difficulty's spend_boosts (default sharp AI spends). —
	var threshold := int(chosen.get("threshold", 0))
	var base_target := int(RulesRegistry.unit_param(member, "Caster", "cast_target", AiEv.core.spell_defaults()["cast_target"]))
	# MOR-15b — the AI prices the same casting net the table folds (records + conduit +
	# amplifier from epoch 73), but returns the raw `base_target` so the resolver does not
	# fold it twice.
	var priced_target := caster_cast_target(member, true)
	var boost := 0
	var boost_sources: Array = []
	var spend_boosts: bool = diff == null or diff.spend_boosts()
	var lent: Array = (prices[threshold] as Array).slice(1)   # what Spell Accumulators pay of the price no longer boosts
	var helpers := _aura_casters(ai_slot, unit, member, CoreActivation.left_after(lent), member)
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
		boost_sources = CoreActivation.draw_aura_tokens(helpers, boost)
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
	var target_units: Array = []
	for t in chosen_targets:
		target_units.append((t as Dictionary)["unit"])
	var interference := 0
	var interference_sources: Array = []
	var raw_enemy_helpers := _aura_casters(human_slot, unit, null, {}, member)
	var chosen_kind := str((chosen.get("effect", {}) as Dictionary).get("kind", ""))
	var enemy_helpers := CoreActivation.cap_interference_helpers(
		str(chosen.get("name", "")), chosen_kind, target_units, raw_enemy_helpers)
	if auto_interference and not enemy_helpers.is_empty():
		var ediff: SoloDifficulty = difficulty_by_slot.get(human_slot)
		if ediff == null or ediff.spend_boosts():
			var epool := 0
			for h in enemy_helpers:
				epool += int((h as Dictionary)["tokens"])
			interference = AiSpell.plan_interference(chosen_ev, epool, boost, priced_target)
			interference_sources = CoreActivation.draw_aura_tokens(enemy_helpers, interference)
	# — SPEND (GF 3.6.1 pp. 1-2 Caster(X): the attempt's cost is paid before the roll, boost and
	#   interference in listed order): the rules core rules on the payment and names the debits;
	#   this caller only applies them to the units and broadcasts each payer. —
	var tokens_before := member.casts_current
	var refusal := _apply_core_cast_payment(member, threshold, threshold, str(chosen.get("name", "")),
		boost, boost_sources, interference, interference_sources, lent)
	if not refusal.is_empty():
		record_decision({"kind": "cast_skip", "unit": member.get_name(),
			"rule": "GF 3.6.1 pp. 1-2 Caster(X): the rules core refuses this cast payment",
			"candidates": candidates_rec, "chosen": "hold tokens", "why": refusal,
			"data": {"d3": d3, "caster_x": caster_x, "tokens": tokens}})
		hold_out.append("cast payment refused: %s" % refusal)
		return {}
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
	# CC-10a: what the core's cast input needs and the table already computed here — who paid the boost and the
	# interference (in draw order), the conduit the cast rides (its unit, or none) with the Shaken ones that sat
	# it out, and the foe slot's eligible interferers. Nothing reads them through a door yet (CC-13).
	var conduit := caster_conduit(member)
	return {"caster": member, "caster_unit": unit, "spell": chosen,
		"name": str(chosen.get("name", "?")), "threshold": threshold,
		"targets": target_units, "ev": chosen_ev, "boost": boost, "interference": interference,
		"target_num": AiSpell.cast_target(boost, interference, priced_target), "base_target": base_target,
		"interference_open": not auto_interference and not raw_enemy_helpers.is_empty(),
		"interference_auto": auto_interference,
		"lent": lent, "boost_sources": boost_sources, "interference_sources": interference_sources,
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
func spell_candidates(unit: GameUnit, entry: Dictionary, own_slot: int, other_slot: int, member: GameUnit = null, chosen := -1) -> Array:
	if is_passenger(unit):
		return []
	var casting := member if member != null else unit
	var friendly := str(entry.get("target", {}).get("side", "enemy")) == "friendly"
	# Roster order: the caster's side, then the pool. Every friendly Spell Conduit bearer (army book)
	# carries its own reach as conduit_in; the core picks the origins and walks the targets.
	var units: Array = _side_units(own_slot).duplicate()
	var own_side := side_for(own_slot)
	var other_side := side_for(other_slot)
	if not friendly and other_side != own_side:
		units.append_array(_side_units(other_slot))
	var stray := not units.has(unit)   # a caster outside the roster is an origin, never a target
	if stray:
		units.append(unit)
	var rows := []
	for u: GameUnit in units:
		var row := {"side": -1 if stray and u == unit else side_for(int(u.unit_properties.get("player_id", 0))),
			"bases": CoreActivation._contact_rows(u, {}), "alive": not u.is_destroyed(),
			"reserve": off_field(u), "attached": u.is_attached(), "shaken": u.is_shaken,
			"of": (u.get_attached_to() if u.is_attached() else u).get_instance_id()}
		if u == unit and casting.caster_group_eligible():
			var bearer := CasterGroupPick.bearer_view(u, chosen)
			if bearer != null:
				row.source = bearer
				row.origin = CoreActivation._contact_rows(bearer, {})
		elif u == unit and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_CASTER_GROUP \
				and casting != unit and casting.get_attached_to() == unit:
			# Old table fault: the joined Hero's target list used the squad's bases; the core measures from him.
			row.source = casting
			row.origin = CoreActivation._contact_rows(casting, {})
		if AuraPicks.has_rule(u, "Spell Conduit") or not RulesRegistry.unit_rules_of_primitive(u, "Spell Conduit").is_empty():
			var origin := AuraPicks.origin(u, "Spell Conduit")
			if u != unit and origin != u:
				row.source = origin
				row.origin = CoreActivation._contact_rows(origin, {})
			row.conduit_in = float(RulesRegistry.unit_param(u, "Spell Conduit", "range_in", SPELL_ACCUMULATOR_REACH_IN))
			row.steady = bool(RulesRegistry.unit_param(u, "Spell Conduit", "requires_not_shaken", true))
		rows.append(row)
	var request := {"caster": units.find(unit), "own": own_side, "other": other_side, "friendly": friendly,
		"range_in": float(entry.get("range_in", 0)), "needs_los": bool(entry.get("needs_los", false)),
		"epoch": AiActRecorder.rules_epoch}
	var needs_sight: bool = request.needs_los
	request.pair = func(o: int, t: int, link: bool, reach: float) -> Variant:
		var a: GameUnit = rows[o].get("source", units[o])
		var b: GameUnit = rows[t].get("source", units[t]) if link else units[t]
		return _range_pair(a, b, reach, needs_sight and not link, true, link) if _blocks(a, b) else null
	var sight := func(o: int, t: int) -> bool:
		var a: GameUnit = rows[o].get("source", units[o])
		return _blocks(a, units[t]) or _has_los(a, units[t])
	return Array(CoreActivation.rules_core().table_spell_targets(rows, request, sight)).map(func(i: int): return units[i])


## Only a matching unspent record proves a repeat has no benefit. Zero estimated value alone does not.
## The rules core answers the check (`CoreActivation.spell_already_active` over `NmlCore.spell_already_active`).
static func _already_active(cand: GameUnit, fields: Dictionary) -> bool:
	return CoreActivation.spell_already_active(cand, fields)


func _spell_targets(unit: GameUnit, member: GameUnit, entry: Dictionary, graded: bool, unchanged: Array[String]) -> Array:
	var target_spec: Dictionary = entry.get("target", {})
	var count := maxi(int(target_spec.get("count", 1)), 1)
	var cands: Array = []
	var effect: Dictionary = entry.get("effect", {})
	var fields := {}
	if graded and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_95_PARITY_BATCH \
			and effect.get("kind") in ["buff", "debuff"] and not effect.get("no_live_grant", false):
		fields = SpellsRegistry.effect_fields(entry["name"], effect)
		if not fields.is_empty():
			fields["duration"] = spell_duration(army_manager, member, entry["name"], effect)["duration"]
	for cu in spell_candidates(unit, entry, ai_slot, human_slot, member):
		if not fields.is_empty() and _already_active(cu, fields):
			if not unchanged.has(entry["name"]):
				unchanged.append(entry["name"])
			continue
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
	var drain := CoreActivation.spell_token_drain(str(entry.get("name", "")), kind)
	if drain > 0:
		var held := 0
		for m in [cand] + (cand.get_attached_heroes() if cand.has_method("get_attached_heroes") else []):
			var mu := m as GameUnit
			if mu != null and not mu.is_destroyed() and mu.is_caster():
				held += maxi(int(mu.casts_current), 0)
		return 0.5 * float(mini(drain, held))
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
	var def_ctx := AiEv.ctx_for(defender, CoreActivation.unit_in_cover(defender, self), 0)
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
	for e in _side_units(enemy_slot):
		var eu := e as GameUnit
		if eu == null or eu.is_destroyed() or off_field(eu):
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
	var def_ctx := AiEv.ctx_for(nearest, CoreActivation.unit_in_cover(nearest, self), 0)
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
	var def_ctx := AiEv.ctx_for(cand, CoreActivation.unit_in_cover(cand, self), 0)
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
	var def_ctx := AiEv.ctx_for(nearest, CoreActivation.unit_in_cover(nearest, self), 0)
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
	var def_ctx := AiEv.ctx_for(cand, CoreActivation.unit_in_cover(cand, self), 0)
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
## comes from OTHER models). `priced` maps a member's instance id to the tokens the core's cast price left it
## (`NmlCore.spell_cast_price`). Returns [{unit, tokens}] nearest-first (a deterministic draw order).
## It is asked as the question opens, with every piece in its resting place: who may give tokens then pays, moved by hand meanwhile or not.
const SPELL_ACCUMULATOR_REACH_IN := 12.0   # wave B: the battery's own lend radius

func _aura_casters(slot: int, caster_unit: GameUnit, exclude: GameUnit, priced := {}, member: GameUnit = null) -> Array:
	var origin := member if member != null and CoreActivation.block_unit(caster_unit) else caster_unit
	return CoreActivation.at_rest(self, _aura_casters_now.bind(slot, origin, exclude, priced))


func _aura_casters_now(slot: int, caster_unit: GameUnit, exclude: GameUnit, priced: Dictionary) -> Array:
	if is_passenger(caster_unit):
		return []
	var aura_in := float(RulesRegistry.unit_param(caster_unit, "Caster", "aura_in", AiEv.core.spell_defaults()["aura_in"]))
	var caster_at: GameUnit = _caster_group_bearer_view(caster_unit)
	if caster_at == null:
		caster_at = caster_unit
	var from := unit_centre(caster_at)
	# A Shaken battery cannot lend. The core distinguishes it from a real caster's own tokens.
	var blocked := {}
	for e in CoreActivation.shaken_spell_lenders(self, slot):
		blocked[((e as Dictionary)["unit"] as GameUnit).get_instance_id()] = true
	# Keep both appearances of an attached hero. The core deduplicates by instance after the
	# host checks, so a destroyed host does not hide a surviving hero's own roster entry.
	var rows: Array = []
	for host: GameUnit in _side_units(slot):
		if host == null:
			continue
		var host_live := not host.is_destroyed()
		var held := off_field(host)
		for member: GameUnit in [host] + host.get_attached_heroes():
			if member == null:
				continue
			var owned := int(member.unit_properties.get("player_id", 0)) == slot
			var is_battery: bool = AuraPicks.has_rule(member, "Spell Accumulator") \
					or not RulesRegistry.unit_rules_of_primitive(member, "Spell Accumulator").is_empty()
			var id := member.get_instance_id()
			var at: GameUnit = member if member.models.size() > 0 else host
			var battery := AuraPicks.origin(at, "Spell Accumulator") if is_battery else at
			var partner_at: GameUnit = at
			if member.is_caster():
				var at_bearer: GameUnit = _caster_group_bearer_view(at)
				if at_bearer != null:
					partner_at = at_bearer
			rows.append({"host": host, "unit": member, "id": id,
				"tokens": int(priced.get(id, member.casts_current)) if owned else 0,
				"d": MoveIntent.distance_inches(from, unit_centre(partner_at)), "same": host == caster_unit, "at": partner_at, "source": battery,
				"of": (member.get_attached_to() if member.is_attached() else member).get_instance_id(),
				"gap": _lender_gap(caster_at, partner_at if member.is_caster() else battery),
				"host_live": host_live, "held": held, "live": member.get_alive_count() > 0,
				"caster": member.is_caster(), "battery": is_battery and (member.pool == null or member.is_caster()), "blocked": blocked.has(id)})
			if member.pool != null:
				rows.insert(-1, rows[-1].merged({"unit": member.pool, "id": member.pool.get_instance_id(), "caster": false, "battery": is_battery,
					"tokens": int(priced.get(member.pool.get_instance_id(), member.pool.casts_current)) if owned else 0}, true))
	# A battery row carries its base gap to every caster row: the core decides who may spend its tokens.
	for row: Dictionary in rows:
		if row.battery:
			row.near = PackedFloat64Array(rows.map(func(o: Dictionary) -> float:
				return _lender_gap(row.source, o.at) if o.caster else INF))
	var visible := func(i: int) -> bool: return _has_los(caster_at, rows[i].host)
	var indices: PackedInt64Array = AiEv.core.spell_lenders(rows,
		exclude.get_instance_id() if exclude != null else 0, aura_in, AiActRecorder.rules_epoch, visible)
	return Array(indices).map(func(i: int): return {"unit": rows[i].unit, "tokens": rows[i].tokens, "d": rows[i].d})


## The Caster Group's chosen caster alone as a unit view (spell range and reach), or null when none is named.
func _caster_group_bearer_view(u: GameUnit) -> GameUnit:
	return CasterGroupPick.bearer_view(u)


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


## The band the move door gets for a walk of `straight_in` inches to `goal`: from the way-to-marker epoch a marker goal
## gets the whole band, and the core stops the walk where the way to the marker ends.
func _marker_reach_in(goal: Vector3, band_in: float, straight_in: float) -> float:
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_WAY_TO_MARKER and objectives_provider.is_valid() \
			and not is_zero_approx(straight_in):
		for marker: Vector3 in objectives_provider.call():
			if Vector2(marker.x - goal.x, marker.z - goal.z).length() < 0.001:
				return band_in
	return straight_in


## Move toward `goal_world`, capped at `inches`, table-clamped, solved by the rules core move door.
## Returns the number of alive models whose path crossed Dangerous terrain (main rolls the real tests).
func _move_toward(unit: GameUnit, goal_world: Vector3, inches: float, allow_contact: bool,
		charge_target: GameUnit = null) -> int:
	if is_zero_approx(inches):
		return 0
	return _door_move(unit, CoreActivation.clamp_to_table(self, goal_world), inches, allow_contact, charge_target)


## Where the unit's living models (host + joined heroes, in table order) stand now, in metres: the before and
## after of the rules core's movement report (`intent_moved`).
func chain_positions(unit: GameUnit) -> Array:
	return _positions_of(_moving_models(unit))


# === AI coordination — friendly line-of-fire yielding (round 7, finding 6, FIRST SLICE) =============
# "Small units yield space to bigger ones": a cheap mover side-steps rather than PARKING in a bigger,
# not-yet-activated friendly shooter's line of fire — when an equally-good position exists. Deliberately
# narrow: end-position awareness only (the route itself may still cross a lane — models keep moving),
# nearest-enemy proxy for the friend's intended target, centre-line corridors. The wider role-aware
# coordination (screening, focus-fire lanes, terrain-anchored roles) is documented as future work in
# docs/archive/SOLO_AI_RULES_COVERAGE.md.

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
	return Geom2D.point_seg_distance(p, corridor.get("a", Vector2.ZERO), corridor.get("b", Vector2.ZERO))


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
		if gu == null or gu == mover or gu.is_destroyed() or gu.is_shaken or off_field(gu):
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
		if gu == null or unit_gone(gu) or off_field(gu):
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
	var goal := centre + (centre - CoreActivation.clamp_to_table(self, from_world))
	return _door_move(unit, CoreActivation.clamp_to_table(self, goal), inches, false, null)


func _record_standing_dangerous(unit: GameUnit) -> void:
	if last_move_paths.is_empty() or last_report.get("only_turned", false):
		var standing := _dangerous_standing_counts(unit, last_move_block.get("starts", {}))
		last_report["dangerous_models"] = int(standing["models"])
		last_report["dangerous_dice"] = int(standing["dice"])


## GF Core Rules v3.6.1 p.1, Dangerous Terrain. The core samples the standing bases.
## A living model without a node adds wounds to the joined total but cannot trigger the test. Each row says whether
## its own unit flies: the core asks a regiment block member by member (AoF: Regiments v3.6.1 p.16), and from
## EPOCH_JOINED_MOVEMENT a joined unit of GF / AoF too (Core Rules v3.6.1 p.2, Hero).
func _dangerous_standing_counts(unit: GameUnit, starts: Dictionary = {}) -> Dictionary:
	var flies := func(u: GameUnit) -> bool: return u.has_special_rule("Flying")
	var each := _is_regiment(unit) or (AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_JOINED_MOVEMENT
			and not unit.get_attached_heroes().is_empty() and str(unit.unit_properties.get("game_system", "")) in ["gf", "aof"])
	var flags := {"aircraft": is_aircraft(unit), "reserve": off_field(unit),
		"embarked": army_manager != null and army_manager.transport_of(unit) != null,
		"flying": flies.call(unit), "block": each, "debuff": CoreActivation.chain_has_special_rule(unit, "Dangerous Terrain")}
	var rows := PackedFloat64Array()
	for model: ModelInstance in unit.get_alive_models_with_attached():
		var placed := is_instance_valid(model.node)
		var pos: Vector3 = starts.get(model, model.node.global_position) if placed else Vector3.ZERO
		var radius := model_base_radius_m(model) if placed else 0.0
		rows.append_array(PackedFloat64Array([pos.x, pos.y, pos.z, radius,
			model.wounds_max, model.wounds_current, int(placed), int(flies.call(model.unit if model.unit != null else unit))]))
	return CoreActivation.rules_core().standing_dangerous(rows, flags, AiActRecorder.rules_epoch, terrain_type_at)


## Move through the rules core (`CoreActivation.unit_move`). A refusal holds the unit with one battle-log line
## naming the core's reason, counted by class in `core_move_holds` (D-PAR1: an illegal optional step is not landed).
## Returns the Dangerous-crossing model count (main rolls the real tests).
func _door_move(unit: GameUnit, goal: Vector3, inches: float, allow_contact: bool, charge_target: GameUnit) -> int:
	last_dangerous_dice = 0
	last_dangerous_unstable_unit = null
	last_move_toll_note = ""
	var kind := CoreActivation.CAP_CHARGE if allow_contact else _door_kind
	var r := CoreActivation.unit_move(self, unit, kind, goal, charge_target, inches, _player_move)
	if bool(r.get("ok", false)):
		_door_only_turned = bool(r.get("only_turned", false))
		if _preview_depth == 0:
			core_move_landed += 1
		return int(r["dangerous"])
	var illegal: Array = r.get("illegal", [])
	var cls := str(r.get("reason", "no reason given")) if illegal.is_empty() \
		else "illegal %s" % str((illegal[0] as Dictionary).get("kind", "?"))
	last_move_paths = []
	if _preview_depth > 0:
		return 0
	core_move_holds[cls] = int(core_move_holds.get(cls, 0)) + 1
	var line := "%s holds: the rules core refused the move (%s)" % [unit.get_name(), cls]
	if move_log.is_valid():
		move_log.call(line)
	else:
		board_clamp_notes.append(line)
	print("[core] MOVE DOOR HOLD %s: %s %s" % [unit.get_name(), cls, str(illegal.slice(0, 2))])
	record_decision({"kind": "move", "unit": unit.get_name(), "rule": "D-PAR1: an illegal move of the core is not landed",
		"candidates": [], "chosen": "hold (core refused)", "why": cls, "data": {"band_in": inches, "door": "core", "illegal": illegal}})
	return 0


## Centroid displacement (metres) between two same-length position sets — the "how far did the unit
## actually go" measure behind the stall re-plan and the achieved_in metric (round 7, finding 2).
static func _achieved_m(before: Array, after: Array) -> float:
	return (MoveIntent.anchor_of(after) - MoveIntent.anchor_of(before)).length()


## A model's base bounding radius (metres) via the SHARED distance module (one radius truth:
## SeparationChecker.shape_for_model — round exact, oval/rect circumscribed), with the module's 32 mm
## fallback when the shape cannot be built.
static func model_base_radius_m(model: ModelInstance) -> float:
	var shape := SeparationChecker.shape_for_model(model)
	if shape == null:
		return SeparationChecker.DEFAULT_BASE_RADIUS_M
	return shape.bounding_radius()


static func range_rows(unit: GameUnit, own := false) -> PackedFloat64Array:
	var rows := PackedFloat64Array()
	var chain: Array = [unit] + ([] if own else unit.get_attached_heroes())
	for k in chain.size():
		if chain[k] == null:
			continue
		for m in (chain[k] as GameUnit).get_alive_models():
			var node: Node3D = (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				rows.append_array(sight_row(m, k))
	return rows


static func _blocks(a: GameUnit, b: GameUnit) -> bool:
	return CoreActivation.block_unit(a) or CoreActivation.block_unit(b)


## Only a qualifying pair can supply the reported gap. Only strikes have a height limit.
func _range_pair(a: GameUnit, b: GameUnit, reach: float, sight := false, own := false, narrow := false) -> float:
	if a == null or b == null or is_passenger(a) or is_passenger(b):
		return INF
	var view: Object = null
	if sight and range_view.is_valid():
		view = range_view.call(a.get_meta(&"sight_source", a), b)
	if view == null:
		view = ClassDB.instantiate("NmlSight")
	return view.range_pair_in(range_rows(a, own), range_rows(b, narrow), reach, sight, is_aircraft(b), AiActRecorder.rules_epoch)


func _link(a: GameUnit, b: GameUnit, reach: float, own := false) -> float:
	return _range_pair(a, b, reach, false, true, own) if _blocks(a, b) else CoreActivation.melee_gap_in(a, b)


func _lender_gap(a: GameUnit, b: GameUnit) -> float:
	return _range_pair(a, b, INF, false, true, true) if _blocks(a, b) else CoreActivation.own_base_gap_in(a, b)


func _shot_row(unit: GameUnit, target: GameUnit, held: bool, at: Vector3, reach: int, indirect := false) -> Dictionary:
	var shot := CoreActivation.preview_fire(self, unit, target, held)
	if not shot.is_empty():
		return shot
	return {"reach_in": int(CoreActivation.reach_vs(self, float(reach), target, unit)), "indirect": indirect,
		"gap_in": shoot_reach_gap_in(unit, target, MoveIntent.distance_inches(at, unit_centre(target)))}


func _post_move_fire(intent: Dictionary, unit: GameUnit, target: GameUnit, centre: float, flight := false) -> Dictionary:
	var held := int(intent.action) == AiDecision.Action.HOLD
	var ask := intent.merged(CoreActivation.preview_fire(self, unit, target, held), true)
	var no := func() -> bool: return false
	return CoreActivation.rules_core().post_move_fire(ask, shoot_reach_gap_in.bind(unit, target, centre),
		_has_los.bind(unit, target), CoreActivation.indirect_waives.bind(unit, held),
		no if flight else CoreActivation.indirect_granted.bind(unit, target), no if flight else CoreActivation.cumbersome.bind(unit))


## One model's sight shape for the core (an `NmlSight` blocker row): where it stands, its circumscribing base radius (the
## one radius truth above) and its base axes in mm (0, 0 = round), so the core reads the height off its own table.
## With a chain index this is an endpoint snapshot, including the turn and the member.
static func sight_row(model: ModelInstance, member := -1) -> PackedFloat64Array:
	var node: Node3D = model.node if model != null else null
	var pos: Vector3 = node.global_position if node != null and is_instance_valid(node) else Vector3.ZERO
	var axes := sight_axes_mm(model)
	var row := PackedFloat64Array([pos.x, pos.y, pos.z, model_base_radius_m(model), axes.x, axes.y])
	if member >= 0:
		var block := CoreActivation.block_base(model)
		var yaw := node.global_rotation.y
		if not block.is_empty():
			row[4] = -block.width  # Negative width tags a rectangle in a sight snapshot.
			row[5] = block.depth
			yaw = block.yaw
		row.append_array([yaw, float(member)])
	return row


## The base axes (mm) of an OVAL model - its ACTUAL base, a per-model Tough upgrade included - else (0, 0) for round.
static func sight_axes_mm(model: ModelInstance) -> Vector2:
	if model == null or model.unit == null or model.unit.unit_properties == null:
		return Vector2.ZERO
	var props := OPRArmyManager.model_base_props(model.unit.unit_properties, model)
	if not props.get("base_is_oval", false):
		return Vector2.ZERO
	return Vector2(float(props.get("base_width_mm", 32)), float(props.get("base_depth_mm", 32)))


static func _sight_heights_for(epoch: int) -> Object:
	if _sight_heights == null:
		_sight_heights = ClassDB.instantiate("NmlSight")
		_sight_heights_epoch = -1
	if _sight_heights_epoch != epoch:
		_sight_heights.load_terrain({}, epoch)
		_sight_heights_epoch = epoch
	return _sight_heights


## A model's height (metres) off the core's base table at the game's rules epoch (`NmlSight.shaped_height_m`): the eye
## every sight caller uses. A null model is a 32 mm infantry model.
static func sight_height_m(model: ModelInstance) -> float:
	var axes := sight_axes_mm(model)
	return float(_sight_heights_for(AiActRecorder.rules_epoch).shaped_height_m(
		model_base_radius_m(model), axes.x, axes.y, AiActRecorder.rules_epoch))


static var _sight_heights: Object = null
static var _sight_heights_epoch: int = -1


## Representative sight height (METRES) of a unit: packs living model rows (host plus attached heroes) and asks
## `NmlSight.unit_shape` (core `sight::unit_height_m`: tallest living model, floored at 32 mm). The shooting gate's
## cylinder and the sight fan's eye both read it.
static func unit_sight_height_m(unit: GameUnit) -> float:
	var rows := PackedFloat64Array()
	if unit != null:
		for m in unit.get_alive_models_with_attached():
			rows.append_array(sight_row(m))
	return float(_sight_heights_for(AiActRecorder.rules_epoch).unit_shape(rows)[1])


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


## The spacing discs of every alive model for the rules core's rest and teleport answers (GF/AoF Core Rules v3.6.1
## p.1 Movement, 1" from other units): centre and base bounding radius (world metres, the SeparationChecker shapes) with the
## flags the core reads - the mover's own unit and joined heroes, reserve, Aircraft and the charge target's members. The core
## drops the exempt discs and adds the 1" and the mover's radius; this only packs.
func _spacing_zones_world(unit: GameUnit, charge_target: GameUnit) -> Array:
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
		if gu == null:
			continue
		var reserve := off_field(gu)
		var aircraft := is_aircraft(gu)
		for model in gu.get_alive_models():
			var shape := SeparationChecker.shape_for_model(model as ModelInstance)
			if shape == null:
				continue
			zones.append({"c": shape.center, "r": shape.bounding_radius(), "own": own.has(gu),
				"reserve": reserve, "aircraft": aircraft, "target": target_members.has(gu)})
	return zones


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
static func move_bands_for_unit(unit: GameUnit, mrc: MovementRangeController, log_verdict := true) -> Dictionary:
	if unit == null:
		return MovementRangeController.move_bands_for_props({})
	var models: Array = unit.get_alive_models()
	var holder := unit
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS and models.is_empty():
		models = unit.get_alive_models_with_attached()
		var chained := CoreActivation.chain_holder(unit)
		if chained != null:
			holder = chained
	if mrc != null:
		for m in models:
			if is_instance_valid(m.node):
				return mrc.bands_for_model(m.node, log_verdict)
	return MovementRangeController.move_bands_for_props(holder.unit_properties.merged({"special_rules": AuraPicks.live_rules(holder, holder.get_special_rules())}, true))


## Musician move-action bonus (inches) for a unit (wave 5, system-scoped): +1" on move actions when the
## unit carries Musician AND its book fields the rule (RulesRegistry gate — the GFF/AoFS picked-units
## variant still grants the bearer's own move; the pick facet is manual). 0.0 otherwise.
## W-P1 parity (coverage table 20.08.): THE band truth for the LAB. The game
## applies the Musician +1" inside _act() on top of move_bands_for_unit — the
## seven sim sites read the raw bands and were 1" short for carriers. One
## wrapper, one future seam for further band-affecting rules.
static func sim_move_bands(unit: GameUnit, movement: MovementRangeController = null) -> Dictionary:
	return CoreActivation.rules_core().simulation_bands(move_bands_for_unit(unit, movement), musician_move_bonus_in(unit))


static func musician_move_bonus_in(unit: GameUnit) -> float:
	unit = CoreActivation.rules_holder(unit)
	var system := RulesRegistry.system_of_unit(unit)
	# Live rosters can carry Array[String]. The binding accepts an untyped array including dictionary entries.
	var rules: Array = []
	rules.assign(unit.get_special_rules() if unit != null else [])
	return float(CoreActivation.rules_core().musician_bearer_bonus_in(rules,
		RulesRegistry.map_for(system).is_empty(), RulesRegistry.lookup(system, RulesRegistry.faction_of_unit(unit), "Musician")))


## The Bounding family's rule names (Bounding, Wolfborn, Wave-Step, Rapid Blink ...) behind `unit`'s free inches: in an open
## activation the one that rolled them (a rule cast after the start gave none), before it every one the unit has. [] without one.
static func bounding_rule_names(unit: GameUnit) -> Array:
	var out: Array = []
	if unit == null:
		return out
	if CoreActivation.session_open(CoreActivation.acting(unit).unit_id):
		if CoreActivation.rolled_inches(unit) <= 0.0:
			return out
		var kept: Dictionary = unit.unit_properties.get("bounding_roll", {})
		var rolled := "" if kept.get("in") is Dictionary else str(kept.get("rule", ""))
		if not rolled.is_empty():   # a roll kept by an older save has no name; members' rolls are each their own rules
			return [rolled]
	var by := CoreActivation.rules_holder(unit)
	if RulesRegistry.unit_rule_active(by, "Bounding"):
		out.append("Bounding")
		return out
	for e in RulesRegistry.unit_rules_of_primitive(by, "Bounding"):
		out.append(str((e as Dictionary).get("name", "")))
	return out


## Give the capture query its own staged book root in exports. It must not
## reset the registries or roster cache of a core running an activation.
static var _morale_core: Object = null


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
	if _morale_core == null:
		_morale_core = ClassDB.instantiate("NmlCore")
		_morale_core.set_repo_root(CoreAssets.root())
	return _morale_core.captured_morale(AiEv._facts_view(unit) if unit != null else {}, AiActRecorder.rules_epoch)


## A1b-1 — NET of a unit's currently active spell/token modifiers, for BattleSim's snapshot.
## scripts/solo reads the DURABLE mirror (unit.unit_properties["spell_records"], main.gd:3530-3563)
## rather than main.gd's live _solo_spell_mods — BattleSim runs off a cloned board, no main.gd instance to ask.
static func active_mod_net_of(unit: GameUnit) -> Dictionary:
	if unit == null:
		return {"hit": 0, "def": 0, "morale": 0, "range_in": 0.0, "advance": 0.0, "rush": 0.0}
	# The net is the core's (`NmlCore.spell_net`): the same spell effect counts once (GF Advanced 3.6.0, Stacking Effects).
	return CoreActivation.rules_core().spell_net(unit.unit_properties.get("spell_records", []))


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


## The AI's fixed aircraft move length (inches) — the solo-AI section pins aircraft at a straight 30"
## every activation (which also satisfies the core rule's mandatory minimum).
static func aircraft_move_in(unit: GameUnit) -> float:
	return float(RulesRegistry.unit_param(unit, "Aircraft", "solo_move_in", AIRCRAFT_MOVE_IN))


## Alive models of a unit INCLUDING its attached heroes — a unit with a joined hero is destroyed only
## when BOTH are gone (GF/AoF v3.5.1 "Heroes": the hero is part of the unit). The shared truth behind
## the battle log's destroyed-check and main's wound summaries. The count is the rules core's
## (`NmlCore.rules_combined_alive` over `AiEv.rules_view`); this only packs the view.
static func combined_alive(unit: GameUnit) -> int:
	if unit == null:
		return 0
	return int(CoreActivation.rules_core().rules_combined_alive(AiEv.rules_view(unit)))


static func unit_gone(unit: GameUnit) -> bool:
	if unit == null:
		return true
	if unit.get_alive_count() > 0:
		return false
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_199_MARK_GRANTS:
		return true
	return combined_alive(unit) <= 0


# === Reanimation (army-book, Robot Legions 3.5.2) ===========================================
# The rule in our words: when a unit whose models all carry this rule activates, roll one die for
# each model/wound it could restore at most; each 5+ lets you restore one model or wound. Fresh
# models may only come back where they fit in coherency with models that were not restored.


# === Reinforcement (army-book, v3.5.3 — byte-identical in all 12 books that field it) ===========
# In v3.5.3, when a unit whose models all carry this rule is Shaken or fully destroyed, its owner may
# remove it from the table as destroyed and place a fresh copy fully within 12" of any table edge
# at the start of the following round, after Ambushers deploy. A copy that arrives this way
# cannot seize or contest objectives in its arrival round, and the rule does not carry over to the
# new copy.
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


## D7-R12/R10 — the Reinforcement landing zone of `unit` (the ORIGINAL, never the rule-stripped copy) removed in
## `round_no`, asked of the rules core (`NmlCore.reinforcement_zone`): `edge_m` (the band from any table edge, 0 = not a
## carrier), `ring_m` (kept from every enemy base), `arrival_round`.
static func reinforcement_zone_of(unit: GameUnit, round_no: int = 0) -> Dictionary:
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	return _claim_core.reinforcement_zone(BattleSim._unit_profile(unit), round_no, AiActRecorder.rules_epoch)


## D7-R8 — "arrive" when every one of the copy's `size` models was placed, else "lost": the core's whole-copy judge
## (`NmlCore.reinforcement_place_outcome`, RULING 08.12.b).
static func reinforcement_place_outcome(placed: int, size: int) -> String:
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	return _claim_core.reinforcement_place_outcome(placed, size)


## Where the copy may land, in the battle log's words (the book's own "fully"): `fully within 9" of a table edge`, plus
## ` and over 9" from every enemy` once the ring applies. `zone` is the core's answer (`reinforcement_zone_of`).
static func reinforcement_zone_text(zone: Dictionary) -> String:
	var text := "fully within %d\" of a table edge" % roundi(float(zone["edge_m"]) / INCHES_TO_METERS)
	if float(zone["ring_m"]) > 0.0:
		text += " and over %d\" from every enemy" % roundi(float(zone["ring_m"]) / INCHES_TO_METERS)
	return text

## Whether the rule is present on the unit at all — the gate for SHOWING the radial entry. A carrier
## that cannot use it right now still shows the entry and is refused with a reason (#224 transparency:
## an entry that vanishes reads exactly like a missing rule).
static func reinforcement_offered(unit: GameUnit) -> bool:
	return CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(unit, false), REINFORCEMENT_RULE)


## "" when the rule may fire on `unit` right now; otherwise the reason, ready to be logged verbatim. D7 (D4): the rules
## core judges (`NmlCore.reinforcement_refusal`), the table words the reason.
## A fallen Hero is no model of a unit that still stands. Of a destroyed one nobody noted who fell last, so he counts there.
static func reinforcement_refusal(unit: GameUnit) -> String:
	if unit == null:
		return "no unit"
	var heroes: Array = []
	var hero_rules: Array = []
	for h in unit.get_attached_heroes():
		if h is GameUnit and h != unit and (h.get_alive_count() > 0 or unit_gone(unit)):
			heroes.append(h)
			hero_rules.append([] + (h as GameUnit).get_special_rules())
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	# A roster's rule list may be a typed Array[String]; the door takes untyped arrays, so each list is copied plain.
	var r: Dictionary = _claim_core.reinforcement_refusal([] + unit.get_special_rules(), hero_rules,
		reinforcement_due_round(unit) > 0, bool(unit.unit_properties.get("reinforcement_spent", false)),
		unit.is_shaken, unit_gone(unit))
	match str(r["reason"]):
		"no_rule":
			return "%s does not have Reinforcement" % unit.get_name()
		"hero_lacks":
			return "%s is joined to %s, who does not have Reinforcement — \"all models have this rule\" is not met" % [
				unit.get_name(), (heroes[int(r["hero"])] as GameUnit).get_name()]
		"on_the_way":
			return "%s already left the table — its copy is on the way" % unit.get_name()
		"spent":
			return "%s has already used Reinforcement" % unit.get_name()
		"not_shaken":
			return "%s is neither Shaken nor destroyed" % unit.get_name()
	return ""


## The round `unit` is waiting for its copy in, or -1 when it is not waiting.
static func reinforcement_due_round(unit: GameUnit) -> int:
	if unit == null:
		return -1
	return int(unit.unit_properties.get("reinforcement_due_round", -1))


## The returning copy's special rules: the core names the lines the copy does NOT keep ("this rule doesn't apply to the
## new copy"); the table removes exactly those indices and keeps every other entry (String or {name} Dictionary) as it was.
static func reinforcement_copy_rules(rules: Array) -> Array:
	# A roster's rule list may be a typed Array[String]; the door takes untyped arrays, so the list is copied plain.
	var drop: PackedInt64Array = CoreActivation.rules_core().reinforcement_copy_drop([] + rules)
	var out: Array = []
	for i in rules.size():
		if not drop.has(i):
			out.append(rules[i])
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


## Total model count of a unit INCLUDING its attached heroes (the denominator shown next to
## combined_alive in log lines — "(alive/total)" must count the same pool on both sides).
## The starting size is the core's (`NmlCore.rules_combined_total`); this only packs the model counts.
static func combined_total(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var heroes: Array = []
	for h in unit.get_attached_heroes():
		if h is GameUnit:
			heroes.append({"models": (h as GameUnit).models.size()})
	return int(CoreActivation.rules_core().rules_combined_total({"models": unit.models.size(), "heroes": heroes}))


## What _has_los reads outside the units, as BattleSim.capture's line-of-sight cache key: both wired checkers (as ids,
## never the Callables - the key lives in a static) and the terrain revision. null without a wired terrain revision =
## no cache, every snapshot asks again.
func los_env_key() -> Variant:
	if not sight_revision.is_valid():
		return null
	return [unit_los_checker.get_object_id(), unit_los_checker.hash(), los_checker.get_object_id(), los_checker.hash(),
		sight_revision.call()]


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
func _apply_model_positions(models: Array, new_positions: Array, floors: Array = [], pose: Dictionary = {}) -> void:
	var batch: Array = []
	var shifts := {}
	for i in range(mini(models.size(), new_positions.size())):
		var node := (models[i] as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		var np: Vector3 = new_positions[i]
		# Y is preserved unless climbing is wired: then the AI settles on the surface like the drop probe.
		var ny: float = surface_y_provider.call(Vector2(np.x, np.z)) if surface_y_provider.is_valid() \
				and CoreActivation.climb_on() else node.global_position.y
		if i < floors.size():   # the move door: the tier the core climbed onto (a generated board's heights are the core's)
			ny = maxf(ny, float(floors[i]))
		if _preview_depth == 0 and pose.is_empty() and node.get_parent() is RegimentTray:
			shifts[models[i]] = np - node.global_position
		node.global_position = Vector3(np.x, ny, np.z)
		if node.has_meta("network_id"):
			batch.append(node.get_meta("network_id"))
			batch.append(node.global_position.x)
			batch.append(node.global_position.y)
			batch.append(node.global_position.z)
	if _preview_depth == 0:   # a preview puts the members back itself (regiments reach none yet: "moves by hand")
		# Send one reliable tray update, including the resolved facing before the next strike.
		if pose.is_empty():
			RegimentTray.follow_landing(models, shifts)
			RegimentTray.broadcast_poses(network_manager, models)
		else:
			RegimentTray.stand_at_core_pose(models, pose, network_manager)
	if _preview_depth == 0 and network_manager != null and not batch.is_empty() \
			and network_manager.has_method("broadcast_move_batch"):
		network_manager.broadcast_move_batch(batch)


## Automodus decision 14 + #4642: during deployment (`across_zone = true`), each round-base AI model turns
## straight across the table toward the opposing deployment zone and keeps that facing through battle start
## until it moves; after any move, charge, pile-in, or Ambush arrival (`across_zone = false`), each model turns
## (yaw only, +Z forward like ObjectManager.facing_rotation_to) to the nearest enemy model on the table plane,
## or in a melee to the nearest model of `engaged`. Presentation only, so nothing is logged (OPR has no facing
## rules): only ROUND bases turn — an oval's footprint turns with its yaw (SeparationChecker.shape_for_model)
## and a regiment tray's facing is an AoF:R rule, so both keep theirs. Player units and previews are never turned.
var face_enemy := true   # false = the old path (the outcome-identity test runs both)
## Callable(slot) -> bool, main wires solo_ai_slots.has: a hotseat/online Automatic table builds this
## controller for geometry with ai_slot on a HUMAN side. Invalid (tests, tools) = ai_slot is a seat.
var is_ai_seat := Callable()


func face_nearest_enemy(unit: GameUnit, engaged: GameUnit = null, across_zone: bool = false) -> void:
	if not face_enemy or _preview_depth > 0 or unit == null or army_manager == null or _is_regiment(unit) \
			or off_field(unit) or int(unit.unit_properties.get("player_id", 0)) != ai_slot \
			or (is_ai_seat.is_valid() and not bool(is_ai_seat.call(ai_slot))):
		return
	var across_yaw := NAN
	var foes: Array = []
	if across_zone:
		var c := Vector2.ZERO
		if _deploy_zone_of.get(unit) is Rect2:
			c = (_deploy_zone_of[unit] as Rect2).get_center()
		if is_zero_approx(c.x) and is_zero_approx(c.y) and _deploy_alt.get("zone") is Rect2:
			c = (_deploy_alt["zone"] as Rect2).get_center()
		if is_zero_approx(c.x) and is_zero_approx(c.y):
			var uc := unit_centre(unit)
			c = Vector2(uc.x, uc.z)
		if is_zero_approx(c.x) and is_zero_approx(c.y):
			return
		across_yaw = (PI if c.y > 0.0 else 0.0) if absf(c.y) >= absf(c.x) else (-PI * 0.5 if c.x > 0.0 else PI * 0.5)
	else:
		var pool: Array = army_manager.get_all_game_units() if engaged == null else [engaged] + \
			(engaged.get_attached_heroes() if engaged.has_method("get_attached_heroes") else [])
		var half := _table_half_extents()
		for g in pool:
			var gu := g as GameUnit
			if gu == null or off_field(gu) or int(gu.unit_properties.get("player_id", 0)) == ai_slot:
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
		if across_zone:
			node.rotation.y = across_yaw
		else:
			var f: Vector3 = foes[nearest_index(node.global_position, foes)]
			node.rotation.y = atan2(f.x - node.global_position.x, f.z - node.global_position.z)
		if node.has_meta("network_id"):
			batch.append_array([node.get_meta("network_id"), node.rotation.y])
	if network_manager != null and not batch.is_empty() and network_manager.has_method("broadcast_rotation_batch"):
		network_manager.broadcast_rotation_batch(batch)


## Every AI unit faces straight across toward the opposing deployment zone: settlement and battle start.
func face_army_at_enemy() -> void:
	if army_manager != null:
		for u in army_manager.get_game_units_for_player(ai_slot):
			face_nearest_enemy(u as GameUnit, null, true)


func _on_army_phase_changed(phase: int) -> void:
	if phase == OPRArmyManager.GamePhase.PLAYING:
		face_army_at_enemy()


var _rest_walls_cache: Array = []
var _rest_walls_frame: int = -1


## Wall segments for the core's rest and teleport answers, cached per frame — get_wall_segments_world() rebuilds its
## array on every call.
func _rest_walls() -> Array:
	var f := Engine.get_process_frames()
	if f != _rest_walls_frame:
		_rest_walls_frame = f
		_rest_walls_cache = walls_provider.call() if walls_provider.is_valid() else []
	return _rest_walls_cache


## The log line of a Dangerous test asks once whether `unit`'s last move took it only for Unstable ruins (and forgets it).
func take_unstable_cause(unit: GameUnit) -> bool:
	var hit := unit != null and last_dangerous_unstable_unit != null and last_dangerous_unstable_unit in [unit, unit.get_attached_to()]
	last_dangerous_unstable_unit = null
	return hit


## Whether the unit is a regiment (rigid tray) — those keep the block slide, not individual steering.
func _is_regiment(unit: GameUnit) -> bool:
	return army_manager != null and army_manager.regiments is Dictionary and army_manager.regiments.has(unit.unit_id)


## The facing a deploy query sends: an AoF:R regiment's tray yaw, else the fallback model's yaw.
func _deploy_facing_rad(unit: GameUnit, fallback: Node3D = null) -> float:
	if _is_regiment(unit):
		var raw_reg: Variant = army_manager.regiments.get(unit.unit_id)
		if raw_reg is Regiment and is_instance_valid((raw_reg as Regiment).tray):
			return (raw_reg as Regiment).tray.global_rotation.y
	return fallback.rotation.y if fallback != null and is_instance_valid(fallback) else 0.0


## `placed` as it came; the report learns the number on the token (1..n) of the marker a move's goal stands on, so the
## move line can name it (`ActIntent.goal_label`). A charge steers at its target, never at a marker.
func _naming_marker(report: Dictionary, action: int, placed: Dictionary) -> Dictionary:
	var objs: Variant = objectives_provider.call() if objectives_provider.is_valid() else []
	var goal: Vector3 = placed["goal"]
	if action != AiDecision.Action.CHARGE and objs is Array:
		for i in (objs as Array).size():
			if Vector2(objs[i].x, objs[i].z).distance_to(Vector2(goal.x, goal.z)) < 0.005:   # 5 mm: the marker itself
				report["goal_marker"] = i + 1
				break
	return placed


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
		var task := _round_task(activating_unit, _plan_for_round())
		if not task.is_empty():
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
		if owner == side_for(ai_slot) or _units_controlling(o, ai_slot, activating_unit) > enemy_near:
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


## A plan made before the squad fell names the squad. A later plan names the surviving Hero.
static func _round_task(unit: GameUnit, tasks: Dictionary) -> Dictionary:
	if tasks.has(unit.unit_id):
		return tasks[unit.unit_id]
	var host := unit.get_attached_to() as GameUnit
	return tasks.get(host.unit_id, {}) if host != null and host.get_alive_count() == 0 else {}


## Build (or fetch) the acting side's round plan. Explainable by construction: the plan line lands
## as an "AI [plan]" record → battle log (rules-must-log).
func _plan_markers() -> Array:
	var markers_in: Array = []
	if objectives_provider.is_valid():
		var objs: Variant = objectives_provider.call()
		if objs is Array:
			for i in range((objs as Array).size()):
				var mpos: Vector3 = (objs as Array)[i]
				var owner: int = int(objective_owner_of.call(i)) if objective_owner_of.is_valid() else 0
				var ai_holds: bool = owner == side_for(ai_slot) \
					or _units_controlling(mpos, ai_slot, null) > _units_controlling(mpos, human_slot, null)
				var enemy_holds: bool = not ai_holds and (owner == side_for(human_slot) \
					or _units_controlling(mpos, human_slot, null) > _units_controlling(mpos, ai_slot, null))
				markers_in.append({"index": i, "pos": mpos, "ai_owned": ai_holds,
					"enemy_owned": enemy_holds,
					"enemy_near": _units_controlling(mpos, human_slot, null)})
	return markers_in


func _plan_for_round() -> Dictionary:
	var rnd := _current_round()
	var cached: Dictionary = _round_plans.get(ai_slot, {})
	if int(cached.get("round", -1)) == rnd:
		return cached.get("tasks", {})
	var markers_in := _plan_markers()
	var units_in: Array = []
	for g in army_manager.get_game_units_for_player(ai_slot):
		var gu := g as GameUnit
		if gu == null or gu.is_destroyed() or off_field(gu):
			continue
		if gu.has_method("is_attached") and gu.is_attached():
			var host := gu.get_attached_to() as GameUnit
			if host == null or host.get_alive_count() > 0 or SoloController.unit_gone(host):
				continue
		# NML-1038: markers whose corridor is forced through difficult ground get a
		# capped FIRST leg in the planner's arrival math (p.11) — data, not a callable,
		# so the pure core stays pure.
		var capped: Array = []
		var caps := CoreActivation.reach_capped(self, gu, markers_in.map(func(md: Dictionary) -> Vector3: return md["pos"]),
			markers_in.map(func(md: Dictionary) -> float: return MoveIntent.distance_inches(unit_centre(gu), md["pos"])))
		for k in markers_in.size():
			if bool(caps[k]):
				capped.append(int((markers_in[k] as Dictionary)["index"]))
		units_in.append({"key": gu.unit_id, "name": gu.get_name(), "centre": unit_centre(gu),
			"band_in": float(move_bands_for_unit(gu, movement_range).get("rush", 12.0)),
			"ev_best": _plan_ev_of(gu), "capped_markers": capped})
	# game_rounds is 0 until a game configures it (fixtures, casual flows) — the OPR standard is
	# 4 rounds; without the default every arrival reads infeasible and the whole army "fights".
	var rounds_rem: int = int(CoreActivation.rules_core().rounds_left(rnd, game_rounds if game_rounds > 0 else 4))
	# Lone-runner guard input: the enemy's off-table reserves (on the tray for both players).
	var enemy_reserves := 0
	for r in ambush_reserve:
		var ru := r as GameUnit
		if ru != null and not unit_gone(ru) and side_for(int(ru.unit_properties.get("player_id", 0))) == side_for(human_slot):
			enemy_reserves += 1
	var sol := AiRoundPlanner.solve({"units": units_in, "markers": markers_in,
		"rounds_left": rounds_rem, "current_round": rnd,
		"enemy_reserves": enemy_reserves})
	_round_plans[ai_slot] = {"round": rnd, "tasks": sol.get("tasks", {})}
	# E2 (test game 1): the plan record fires EVERY round — an all-fight round logs its own line
	# ("everyone fights"), so a silent round never reads like a dead planner again.
	record_decision({"kind": "plan", "unit": "NACHTMAHR",
		"rule": "Round planner (NML-210): ONE global unit×marker assignment per round — feasible arrivals only, one runner per free marker, pairs+lanes on enemy-held markers, shooters pay their volley EV to walk",
		"candidates": [], "chosen": str(sol.get("log", "")), "why": "round plan",
		"data": {"round": rnd, "rounds_left": rounds_rem}})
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
	if unit == null or unit_gone(unit) or unit.is_shaken or is_aircraft(unit):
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
	for u in _side_units(slot):
		var gu := u as GameUnit
		if gu == null or gu == exclude or unit_gone(gu) or gu.is_shaken or off_field(gu):
			continue
		if exclude != null and exclude.is_attached() and exclude.get_attached_to() == gu:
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
		if gu == null or gu == unit or unit_gone(gu) or off_field(gu):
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
	for h in _side_units(human_slot):
		var hu := h as GameUnit
		if hu == null or unit_gone(hu) or off_field(hu):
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
## results are rolled again until someone wins. Returns the winning player slot (1 or 2). The rules core
## draws the d6s on the controller's seeded _rng, so a fixed seed reproduces the roll-off. The rulebook couples this
## to match start: the roll-off winner deploys first AND opens round 1 — the both-AI driver passes the
## winner through as `first_opener`.
func roll_off() -> int:
	var r: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("roll_off_stream", _rng)   # the rules core draws the dice and advances _rng inside the binding
	for pair: Array in r["attempts"]:
		_record_roll_off(int(pair[0]), int(pair[1]))
	return int(r["winner"])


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


## Spell marker duration comes from the repo spell map (`once` / `duration` fields), never from
## runtime army-book prose.
static func spell_duration(_army: OPRArmyManager, _caster: GameUnit, _spell_name: String, effect: Dictionary) -> Dictionary:
	return spell_text_duration("", effect)


## Maintainer rules check (31.07.): a spell marker's duration comes from the spell's OWN text.
## "next time ..." wording persists until the effect applies; "until the end of ..." — and any
## unrecognized wording — expires with the round (the safe old behavior).
static func spell_text_duration(text: String, effect: Dictionary = {}) -> Dictionary:
	return CoreActivation.rules_core().spell_duration(text, effect.has("once"),
		bool(effect.get("once", false)), str(effect.get("duration", "")))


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


## Whether this unit's Limited profile is already spent (GF/AoF 3.6.1 core rules p. 2: "Limited: May only be
## used once per game"). The rules core answers from the unit's ledger, `unit_properties["limited_used"]`: the one
## durable record (NML-949: it travels into the save and the MP state) and the list the core resolves with.
func is_limited_used(unit: GameUnit, profile: Dictionary) -> bool:
	if unit == null:
		return false
	return bool(AiEv.core.limited_spent(bool(profile.get("limited", false)),
		PackedStringArray(unit.unit_properties.get("limited_used", [])), str(profile.get("name", "?"))))


## Mark a Limited profile spent (called after its dice actually rolled) + a dev-mode decision record —
## the once-per-game state is a DECISION input (an expended weapon stops shaping targeting/EV). The
## rules core returns the unit's ledger after the spend; this caller stores and broadcasts it.
func mark_limited_used(unit: GameUnit, profile: Dictionary) -> void:
	if unit != null:
		var spent: Array = unit.unit_properties.get("limited_used", [])
		var after: PackedStringArray = AiEv.core.limited_spend(PackedStringArray(spent), str(profile.get("name", "?")))
		if after != PackedStringArray(spent):
			_sync_unit_latch(unit, "limited_used", Array(after))   # a NEW array: the sent value must not alias the stored one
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
## The rules core answers the scaling (`NmlCore.combat_effective_attacks`, `combat::effective_attacks` — the same
## ratio the resolver already scales by); this stays the forwarding adapter its callers (the volley report and
## the tests) read: no bearer choice happens here, the core computes the number the table shows.
static func effective_attacks(base_attacks: int, alive: int, max_models: int) -> int:
	return int(CoreActivation.rules_core().combat_effective_attacks(base_attacks, alive, max_models))


## X2 (test game 2, B15 — dead bearers kept fighting): copies of the named weapon in LIVING models'
## hands, from the per-model loadout EquipmentDistributor pinned (the same truth the base ring and the
## bearer-aware casualty order read). "Models must strike with all of THEIR melee weapons" (GF v3.5.1
## p.9) — a weapon whose bearer died must die with it, which the unit-wide alive/max ratio scaling
## cannot express. Returns -1 when the unit carries NO per-model loadout data at all (older saves,
## ad-hoc units) so the caller falls back to ratio scaling instead of silently zeroing the volley.
## The rules core answers the count (`CoreActivation.alive_bearers_of` over `NmlCore.combat_alive_bearers_of`);
## this stays the forwarding adapter its callers read and decides nothing.
static func alive_bearers_of(member: GameUnit, weapon_name: String, attacks_per_copy: int = -1) -> int:
	return CoreActivation.alive_bearers_of(member, weapon_name, attacks_per_copy)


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
	return int(CoreActivation.rules_core().solo_turn(pending_replies, human_eligible, ai_eligible)) as AltStep


## The owed-AI-reply count at the START of a fresh round (field-test finding 7). Pending replies are a
## PER-ROUND quantity: a new round begins owing ZERO, plus exactly one grant if the AI opens it. The former
## code INCREMENTED a member that could still carry an undeliverable reply from the previous round (the
## human took a round's last activation while the AI was already exhausted), so the opener's grant stacked
## and the AI activated twice back-to-back. Deriving the fresh count from scratch makes that impossible —
## strict one-for-one alternation (GF/AoF v3.5.1 "Rounds, Turns & Activations"). Returns 1 iff the AI opens.
static func pending_replies_at_round_start(ai_opens: bool) -> int:
	return 1 if ai_opens else 0


## The beats of a round start after the first, in the order the rules core names for the game's rules epoch
## (`NmlCore.round_start_beats`), the same for every table that runs a round start.
static func round_start_beats() -> Array:
	return Array((ClassDB.instantiate("NmlCore") as Object).call("round_start_beats", AiActRecorder.rules_epoch))


## Whether the round-1 opening sweeps the growth markers after the Rapid Ambush arrivals (`NmlCore.opening_growth_after_arrivals`).
static func opening_growth_after_arrivals() -> bool:
	return bool((ClassDB.instantiate("NmlCore") as Object).call("opening_growth_after_arrivals", AiActRecorder.rules_epoch))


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
#   Once per round, this model's unit may pass its turn instead of activating when the opponent has
#   more units left to activate than you do; the unit may still activate later.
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
	return bool(CoreActivation.rules_core().delayed_action_surplus(opponent_left, own_left))


## TERMINATION GUARD (b). "Once per round" per carrier unit (ruling 2): a carrier that already
## passed this round activates normally instead, so one carrier cannot pass a round into a loop.
static func delayed_action_used_this_round(gu: GameUnit, round_no: int) -> bool:
	return gu != null and bool(CoreActivation.rules_core().delayed_action_spent(
		int(gu.unit_properties.get(DELAYED_ACTION_STAMP, -1)), round_no))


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
		if mu == null:
			continue
		var rules: Array = []
		rules.assign(mu.get_special_rules())
		for grants in (mu.unit_properties.get("item_grants", {}) as Dictionary).values():
			for grant in grants:
				rules.append(str(grant))
		var has_alias := not RulesRegistry.unit_rules_of_primitive(mu, PRIMITIVE_PASS_TURN).is_empty()
		if CoreActivation.rules_core().delayed_action_carrier(mu.get_alive_count(), rules, has_alias):
			return mu
	return null


## The once-per-game Speed Feat latch of `rule_name` (the core's door names the feat, `NmlCore.speed_feat_spend`; a flag
## written under "Speed Feat Aura" before EPOCH_130_SPEED_FEAT_FAMILY still closes the unit's one feat in the core).
static func speed_feat_flag(rule_name: String) -> String:
	return "speed_feat_used_%s" % rule_name.to_snake_case()


## G4-R3 X1a (EPOCH_73_V36): the Precision Feat's and the Piercing Feat's once-per-game latch (a Shot Modifier or
## Piercing Assault entry with `uses_per_game`).
## ONE flag per rule, shared by shooting and melee: main `_solo_spend_shot_feats` closes it, the hit modifier and
## the act ledger read it.
static func shot_feat_flag(rule_name: String) -> String:
	return "shot_feat_used_%s" % rule_name.to_snake_case()


## The verdict on one pass attempt. "" = the pass is legal; anything else is the REASON it is not,
## ready to be printed. Transparency doctrine (#224): the radial entry is offered even when the
## rule cannot be used right now, and the refusal explains itself instead of vanishing from the menu.
## `own_left` never reaches 0 on a legal pass, and this is where that is enforced rather than assumed:
## with no units left to activate, the carrier itself must be one of the activated ones, and the
## already-activated branch refuses. A pass REPLACES an activation, it cannot follow one.
static func delayed_action_refusal(has_carrier: bool, already_activated: bool, already_passed: bool,
		opponent_left: int, own_left: int) -> String:
	return str(CoreActivation.rules_core().delayed_action_refusal(
		has_carrier, already_activated, already_passed, opponent_left, own_left))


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
	var shoot := float(AiArchetype.max_range_inches(_unit_weapons(gu)) + CoreActivation.range_bonus_in(self, gu))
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
	if army_manager == null:
		return {"unit": null, "why": "", "opponent_left": 0, "own_left": 0}
	var own_pool := eligible_ai_units()
	var opp_slots := [human_slot]
	for u in _side_units(human_slot):
		var s := int((u as GameUnit).unit_properties.get("player_id", 0))
		if s > 0 and not opp_slots.has(s):
			opp_slots.append(s)
	var opp_pool: Array = opp_slots.reduce(func(a: Array, s: int) -> Array: return a + eligible_units_for(s), [])
	var opp_left: int = opp_slots.reduce(func(n: int, s: int) -> int: return n + units_left_for(s), 0)
	var out := {"unit": null, "why": "", "opponent_left": opp_left, "own_left": own_pool.size()}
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
		var gap := CoreActivation.melee_gap_in(eu, prize)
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


## Living model indices of `unit` in casualty removal order (GF/AoF Core Rules v3.6.1 p.1 Shooting,
## p.2 Tough): the rules core's answer (`CoreActivation.casualty_order`).
static func casualty_order(unit: GameUnit) -> Array:
	return CoreActivation.casualty_order(unit)


## Attacker's Takedown pick (GF/AoF Core Rules v3.6.1 p.2 Takedown): the model index chosen by the
## rules core (`CoreActivation.attacker_pick_model`), or -1 when the unit has no living model.
static func attacker_pick_model(unit: GameUnit) -> int:
	return CoreActivation.attacker_pick_model(unit)


## Attacker's Takedown target dictionary `{"unit": GameUnit, "index": int}` (GF/AoF Core Rules v3.6.1
## p.2 Takedown), or `{}` when nothing is alive: the rules core's answer (`CoreActivation.attacker_pick_target`).
static func attacker_pick_target(unit: GameUnit) -> Dictionary:
	return CoreActivation.attacker_pick_target(unit)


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


## `drop_in` inches (default one) past the carrier's first base edge, toward the nearest opposing model,
## decided by the rules core (`CoreActivation.drop_point` over `NmlCore.drop_point`).
static func drop_point(carrier: GameUnit, opponent_units: Array, drop_in := 1.0) -> Vector3:
	return CoreActivation.drop_point(carrier, opponent_units, drop_in)


## OPR "Who Can Strike" (GF/AoF Core Rules v3.6.1 p.1 Melee: "Models within 3” of enemies must strike"; 2" across
## and 4" up before rules 3.6), base EDGE to base edge: how many of `member`'s alive models can strike `enemy` (its
## joined heroes included). The rules core's answer (`CoreActivation.strikers`); the AI reads it, decides nothing here.
func striking_models_for(member: GameUnit, enemy: GameUnit) -> int:
	if member == null or enemy == null:
		return 0
	return CoreActivation.strikers(member, enemy)


## OPR "Who Can Strike" in centre space (world positions in METRES, the 1" base contact folded onto the epoch's
## reach): the form for positions without base shapes. The rules core's answer (`CoreActivation.strikers_centre`);
## either side empty keeps every striker.
static func striking_models(striker_positions: Array, enemy_positions: Array) -> int:
	return CoreActivation.strikers_centre(striker_positions, enemy_positions)


# === Albtraum v2 — overkill ledger (claims of expected wounds per round) ===

## Reset at every round start (main._solo_round_start) — claims never outlive the round they were made in.
func reset_round_claims() -> void:
	_round_claims.clear()
	_marker_runners.clear()
	_sidestep_budget = SIDESTEP_BUDGET_PER_ROUND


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


## AUDIT/DEV probe (coherency batch): is `unit`'s CURRENT on-table configuration in coherency? The rules core's answer
## (`CoreActivation.unit_coherent`). Read by the arena's per-activation dump so ladders can count violations (target: zero).
func unit_coherent_now(unit: GameUnit) -> bool:
	return CoreActivation.unit_coherent(self, unit)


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


## D-GATE6 (rules 3.6): pre-charge / nearest-model distance asked of `CoreActivation.charge_from_in` ->
## `NmlCore.charge_from_in` (`combat::charge_from_distance_in`); forwards living bases + `centre_in` + `start_xz`.
func charge_from_in(unit: GameUnit, target: GameUnit, centre_in: float, start_xz: Dictionary = {}) -> float:
	return CoreActivation.charge_from_in(unit, target, centre_in, start_xz)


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


## The nearest charger-model / enemy-model pair, as the base-to-base gap (inches) to close and the world table-plane
## direction (normalised Vector2 x,z) from the charger's nearest model toward the enemy's: the rules core's answer
## (`CoreActivation.nearest_pair`). gap == INF / dir == ZERO when either side has no live bases (degenerate).
func nearest_charge_vector(charger: GameUnit, target: GameUnit) -> Dictionary:
	return CoreActivation.nearest_pair(charger, target)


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
	# sub-epsilon residual is closed by the core move door's charge snap. Capped at the band.
	var travel := minf(band_in, gap)
	var centre := unit_centre(unit)
	var goal := centre + Vector3(dir.x, 0.0, dir.y) * (travel * INCHES_TO_METERS)
	return _move_toward(unit, goal, band_in, true, target)


## #183 charge declaration gate (one-core-move MV-9b): asks the rules core (`NmlCore.charge_reach`) whether the
## executable corridor reaches base contact within the granted band (after the Difficult cap). Pure read: models, RNG,
## decisions, move caches and network state are never written.
func charge_path_probe(unit: GameUnit, target: GameUnit, band_in: float) -> Dictionary:
	return CoreActivation.charge_reach(self, unit, target, band_in)


## The charge snap of the last move, in inches: the core move door (`NmlCore.unit_move`) snaps a charge into base
## contact itself (GF/AoF 3.6 Charge Moves) and reports `snap_in`; CoreActivation.unit_move stores it here.
var last_core_snap_in := 0.0
## The models the door's charge close-in moved on the last move (`close_in`); execute_intent reports it as `close_in`.
var last_charge_close_in := 0


## Pure given the unit: its alive models' world positions (static so the MP hover LOS path in
## main.gd can read the same truth without a controller instance — #675 item 1).
static func alive_positions(unit: GameUnit) -> Array:
	var out: Array = []
	for m in unit.get_alive_models():
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			out.append(node.global_position)
	if out.is_empty() and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS \
			and unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			out += alive_positions(h as GameUnit)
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


# === AI deployment (goal 001 P2 — OPR Solo & Co-Op v3.5.0) ===

## Deploy the whole AI army by the official rules via the pure AiDeployment core: random 3-way group
## split, D3 section per group (all-same re-roll), then one random unit at a time placed in its section
## as close as possible to the nearest objective — Scouts last, Ambush units into ambush_reserve.
## `zone` = the AI deployment zone in table XZ; `objectives` = XZ points; `blocked_normal` /
## `blocked_flying` are not read (the rules core places by its own terrain). Seeded → reproducible.
## Returns {deployed, reserved, seed}.
func deploy_army(zone: Rect2, objectives: Array, blocked_normal: Callable, blocked_flying: Callable, seed_value: int, gates: Dictionary = {}, zone_shapes: Array = []) -> Dictionary:
	deploy_begin(zone, objectives, blocked_normal, blocked_flying, seed_value, gates, zone_shapes)
	return deploy_remaining()


## Deployment wave (B1, alternating deployment): prepare the WHOLE deployment — order, sections,
## reserves — without placing anyone. deploy_next_one() then places ONE unit per call (the AI's
## alternating turn); deploy_remaining() drains the queue (the one-click fallback and the fill-up
## when the human is out of units). Same rng draw order as the old all-at-once deploy_army, so a
## fixed seed still produces byte-identical placements.
var _deploy_alt := {}   # {"zone", "queue", "all_units", "section_of", "occupied", "deployed", "seed"}
# D6a — Attack & Defend distance gates for the AI's main placements: {"min_from_enemy_in",
# "max_from_friend_in", "min_from_marker_in"} in inches (a missing key = no such gate). {} = today's path.
var _deploy_gates := {}
# The catalog shape of the AI's zone (`DeploymentCatalog.zone_shapes`, table inches) the rules core places in; [] = the rect.
var _deploy_zone_shapes: Array = []


func deploy_begin(zone: Rect2, objectives: Array, _blocked_normal: Callable, _blocked_flying: Callable, seed_value: int, gates: Dictionary = {}, zone_shapes: Array = []) -> int:
	redeploy_stays.clear()   # before the early return: a new deployment never inherits a pending line
	_deploy_zone_shapes = zone_shapes
	_deploy_gates = gates
	# Stash the context so the round-2 ambush arrival reuses the same objectives.
	_deploy_objectives = objectives
	_deploy_alt = {"queue": [], "scout_queue": [], "deployed": 0, "seed": seed_value}
	# #230 (official Solo rules p.58): "the AI must always place random units in each
	# [transport], trying to fill up its cargo limit" — filled BEFORE the queue build, so
	# cargo rides its transport (S1.5) instead of deploying as its own drop. Lists without
	# transports draw NOTHING here — the rng sequence (and every existing seed) is untouched.
	# The rules core seeds the side's stream from `seed_value` and draws the fill on it (`NmlCore.deploy_fill_seeded`),
	# counting SPACES like can_embark (each candidate's `unit_embark_spaces`); can_embark still gates the landing
	# (friendly, not riding, not destroyed). The table holds no generator: `stream` is the core's cursor after the fill.
	# Which units the fill may use and which deploy as their own drop is the core's (`NmlCore.deploy_side_units`): a
	# joined hero deploys with its host, cargo rides its transport, a destroyed unit stays off.
	var side: Array = army_manager.get_game_units_for_player(ai_slot)
	var core: Object = CoreActivation.rules_core()
	var picked: Dictionary = core.call("deploy_side_units", _deploy_side_rows(army_manager, side))
	if picked.is_empty():
		push_error("NmlCore.deploy_side_units refused: %s" % str(core.call("last_error")))
		return 0
	var fill_cands: Array = []
	var caps := PackedInt64Array()
	var needs := PackedInt64Array()
	for i in picked["fill"]:
		fill_cands.append(side[i])
		caps.append(army_manager.transport_capacity(side[i]))
		needs.append(army_manager.unit_embark_spaces(side[i]))
	var filled: Dictionary = core.call("deploy_fill_seeded", caps, needs, seed_value)
	if filled.is_empty():   # fail closed: without the core's stream the side draws no queue
		push_error("NmlCore.deploy_fill_seeded refused: %s" % str(core.call("last_error")))
		return 0
	var stream := int(filled["state"])
	var fills: PackedInt64Array = filled.get("fills", PackedInt64Array())
	for k in range(0, fills.size() - 1, 2):
		var tr0: GameUnit = fill_cands[fills[k]]
		var pick: GameUnit = fill_cands[fills[k + 1]]
		if _set_embarked(pick, tr0, true):
			record_decision({"kind": "mission", "unit": tr0.get_name(),
				"rule": "Official Solo rules p.58: the AI fills each transport with random units up to its cargo limit",
				"candidates": [], "chosen": "loads %s" % pick.get_name(),
				"why": "transport fill at deployment", "data": {}})
	var all_units: Array = []   # the core's own drops, asked again now that the cargo rides (#230)
	for i in (core.call("deploy_side_units", _deploy_side_rows(army_manager, side)) as Dictionary).get("drops", []):
		all_units.append(side[i])
	if all_units.is_empty():
		return 0
	# Ask the rules core for the side's Ambush reserve partition, Scout/main queues and sections before mutating
	# host bookkeeping so a core refusal fails closed without dirtying reserves or recorded side shapes.
	var rows: Array = []
	for u: GameUnit in all_units:
		rows.append([unit_has_scout(u), bool(reserve_claim_of(u)["reserve"])])
	var drawn: Dictionary = core.call("deploy_order", stream, JSON.stringify(rows))
	if drawn.is_empty():
		push_error("NmlCore.deploy_order refused: %s" % str(core.call("last_error")))
		return 0
	# Both-AI games share ONE controller: keep the OTHER side's reserves, zones and catalog shapes (NML-1002/1003).
	var kept_reserve: Array = []
	for u0 in ambush_reserve:
		var gu0 := u0 as GameUnit
		if gu0 != null and int(gu0.unit_properties.get("player_id", 0)) != ai_slot:
			kept_reserve.append(gu0)
		elif gu0 != null:
			gu0.unit_properties["ambush_reserve"] = false
			gu0.unit_properties.erase("waits_off_table")
	ambush_reserve = kept_reserve
	for rid in drawn.get("reserved", PackedInt64Array()):
		var ru: GameUnit = all_units[int(rid)]
		ru.unit_properties["ambush_reserve"] = true   # held off-table → not activatable until it arrives
		ambush_reserve.append(ru)
	var kept_zones := {}
	for zk in _deploy_zone_of:
		var zu := zk as GameUnit
		if zu != null and int(zu.unit_properties.get("player_id", 0)) != ai_slot:
			kept_zones[zk] = _deploy_zone_of[zk]
	_deploy_zone_of = kept_zones   # Bug 8: the overlap cleanup constrains each unit to ITS recorded zone
	var kept_shapes := {}
	for zk in kept_zones:
		if _deploy_zone_shapes_of.has(zk):
			kept_shapes[zk] = _deploy_zone_shapes_of[zk]
	_deploy_zone_shapes_of = kept_shapes
	_redeploy_done = false    # Re-Deployment (wave 7) fires once, at the game-start transition
	var section_of := {}
	var sections: PackedInt64Array = drawn["section_of"]
	for i in range(sections.size()):
		section_of[i] = int(sections[i])
	var main_queue: Array = Array(drawn["main"])
	var scout_queue: Array = Array(drawn["scouts"])
	var scout_ids := {}
	for id in scout_queue:
		scout_ids[int(id)] = true
	_deploy_alt = {"zone": zone, "queue": main_queue, "scout_queue": scout_queue,
		"all_units": all_units, "section_of": section_of, "occupied": [], "deployed": 0,
		"seed": seed_value, "scout_ids": scout_ids}
	_deploy_alt["main_total"] = main_queue.size()
	return main_queue.size() + scout_queue.size()


## A side as the core's `deploy_side_units` reads it: one `[alive, attached, riding, capacity, scout, reserved]` row per
## game unit in list order (`unit_in_reserve`, `am`'s transport facts). State facts only; static for the hotseat path.
static func _deploy_side_rows(am: OPRArmyManager, side: Array) -> String:
	var rows: Array = []
	for u in side:
		var gu := u as GameUnit
		rows.append([false, false, false, 0, false, false] if gu == null else [gu.get_alive_count() > 0,
			gu.has_method("is_attached") and gu.is_attached(), am.transport_of(gu) != null,
			am.transport_capacity(gu), unit_has_scout(gu), unit_in_reserve(gu)])
	return JSON.stringify(rows)


## The units of `side` the Scout stage holds back (the core's `deploy_side_units` "scouts_aside"), in list order;
## [] (pushed) when the core refuses.
func scouts_set_aside(side: Array) -> Array:
	var core: Object = CoreActivation.rules_core()
	var picked: Dictionary = core.call("deploy_side_units", _deploy_side_rows(army_manager, side))
	if picked.is_empty():
		push_error("NmlCore.deploy_side_units refused: %s" % str(core.call("last_error")))
		return []
	return Array(picked["scouts_aside"]).map(func(i: int) -> GameUnit: return side[i])


## The units of `side` that deploy in the main stage and count for the turn order (the core's `deploy_side_units`
## "main"), in list order; [] (pushed) when the core refuses. Static: hotseat asks it without a solo controller.
static func main_stage_units(am: OPRArmyManager, side: Array) -> Array:
	var core: Object = CoreActivation.rules_core()
	var picked: Dictionary = core.call("deploy_side_units", _deploy_side_rows(am, side))
	if picked.is_empty():
		push_error("NmlCore.deploy_side_units refused: %s" % str(core.call("last_error")))
		return []
	return Array(picked["main"]).map(func(i: int) -> GameUnit: return side[i])


## UX-12 (EPOCH_73_V36): the Scout band's depth in inches — 9" from the rules 3.6 epoch on, 12" below
## it. One selector for the AI's band, its log line and the human's scout-phase texts (deployment.rs twin).
static func scout_band_in() -> float:
	return float(((ClassDB.instantiate("NmlCore") as Object).call("scout_band", AiActRecorder.rules_epoch) as Dictionary)["band_in"])


## UX-13 (EPOCH_73_V36): the Scout gap to enemy units that are not Scouts, in inches (0 = none), the core's
## `NmlCore.scout_band` answer.
static func scout_gap_in() -> float:
	return float(((ClassDB.instantiate("NmlCore") as Object).call("scout_band", AiActRecorder.rules_epoch) as Dictionary)["gap_in"])


## No AI without its tick (#1719): forget the AI side's deployment queues, its paced Ambush list and
## the recorded deployment zones — main calls this when the last tick comes off and on a cleared table.
func drop_ai_queues() -> void:
	_deploy_alt = {}
	deploy_no_room.clear()
	ambush_reserve.clear()
	_deploy_zone_of = {}
	_deploy_zone_shapes_of = {}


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
	return int((ClassDB.instantiate("NmlCore") as Object).call("deploy_phase_quota", share, total, placed))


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


## A phase's zone for the AI's next placements: the bounding rect plus the catalog shape ([] = the rect).
func deploy_set_zone(zone: Rect2, zone_shapes: Array = []) -> void:
	_deploy_alt["zone"] = zone
	_deploy_zone_shapes = zone_shapes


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
	var unit: GameUnit = (_deploy_alt["all_units"] as Array)[id]
	var section: int = int((_deploy_alt["section_of"] as Dictionary).get(id, 2))
	var is_scout: bool = (_deploy_alt.get("scout_ids", {}) as Dictionary).has(id)
	var res := deploy_spot(unit, section, is_scout)
	if res.is_empty():
		return null   # fail closed: deploy_spot logged the core's refusal; the unit stays on its tray
	var spot: Vector2 = res["spot"]
	_land_core_models(unit, spot, res["models"], float(res.get("yaw", NAN)))
	(_deploy_alt.get_or_add("placed", []) as Array).append(unit)
	# containment for the cleanup (Bug 8), the core's answer: the side zone (under its catalog shape), a Scout's
	# band, or none for a Vanguard unit it pushed ahead
	var contain: PackedFloat64Array = res["contain"]
	if contain.is_empty():
		_deploy_zone_of.erase(unit)
		_deploy_zone_shapes_of.erase(unit)
	else:
		_deploy_zone_of[unit] = Rect2(contain[0], contain[1], contain[2], contain[3])
		_deploy_zone_shapes_of[unit] = _deploy_zone_shapes if bool(res["contain_shaped"]) else []
	var lacking := VanguardPlacement.lacking(unit)
	if not lacking.is_empty():   # the computer moves a joined unit only as one
		vanguard_notes.append("%s: %s stays where it was deployed (no %s on %s)" % [VanguardPlacement._rule(unit), unit.get_name(), VanguardPlacement._rule(unit), lacking])
	if bool(res["vanguard_note"]):
		vanguard_notes.append(_vanguard_note(unit))
	for e in res["events"]:
		var ev := e as Dictionary
		if str(ev["rule"]) == NO_ROOM_RULE_TEXT:
			deploy_no_room.append(unit.get_name())
		record_decision({"kind": "deploy", "unit": unit.get_name(), "unit_id": id, "rule": str(ev["rule"]),
			"candidates": [], "chosen": str(ev["chosen"]), "why": str(ev["why"]),
			"data": {"x_m": float(ev["x_m"]), "z_m": float(ev["z_m"])}})
	var deploy_rule := "Solo v3.5.0 AI deployment: objective-near spot in the unit's section; Scout/Ambush overlays"
	if is_scout:   # rules-must-log: the Scout band and gap this placement used, in the epoch's inches
		deploy_rule += " — Scout: set up after the other units, at most %d\" ahead of its own zone" % int(scout_band_in())
		if scout_gap_in() > 0.0:
			deploy_rule += ", more than %d\" from enemy units that are not Scouts" % int(scout_gap_in())
	record_decision({"kind": "deploy", "unit": unit.get_name(), "unit_id": id, "rule": deploy_rule,
		"candidates": [], "chosen": "", "why": "the rules core's deployment spot (NmlCore.deploy_place)",
		"data": {"section": section, "x_m": spot.x, "z_m": spot.y}})
	_deploy_alt["deployed"] = int(_deploy_alt.get("deployed", 0)) + 1
	if deploy_pending() == 0 and deploy_scouts_pending() == 0:
		deploy_finish()   # the LAST unit overall (main or scout) triggers the settle pass
	return unit


## One AI unit's deployment spot, decided by the rules core (`NmlCore.deploy_place`): the unit's models (host
## and joined heroes) as base rows, the side's zone and section, the mission gates, the side's own discs so far
## and the enemy's placed bases. Carries the core's disc list on. Empty = the core refused (logged, fail closed).
func deploy_spot(unit: GameUnit, section: int, is_scout: bool) -> Dictionary:
	if is_inside_tree() and multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		record_decision({"kind": "deploy", "unit": unit.get_name(), "rule": "AI deployment: host authority",
			"candidates": [], "chosen": "not placed", "why": "a guest never places the AI: the host decides and sends the positions",
			"data": {}})
		return {}
	var zone: Rect2 = _deploy_alt["zone"]
	var rows: Array = _deploy_base_rows(_deploy_models(unit))
	var first: Node3D = (_deploy_models(unit)[0] as ModelInstance).node if not rows.is_empty() else null
	var discs := func(list: Array) -> Array:
		var out: Array = []
		for o in list:
			var p: Vector2 = (o as Dictionary)["pos"]
			out.append([p.x, p.y, float((o as Dictionary)["radius"])])
		return out
	var friends: Array = []   # the side's model bases placed so far this deployment (the friend reach reads them)
	for p in _deploy_alt.get("placed", []):
		for m in _deploy_models(p as GameUnit):
			var node: Node3D = (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				friends.append({"pos": Vector2(node.global_position.x, node.global_position.z),
					"radius": model_base_radius_m(m as ModelInstance)})
	var half := _table_half_extents()
	var marks: Array = []
	for o in _deploy_objectives:
		marks.append([(o as Vector2).x, (o as Vector2).y])
	var kind := deploy_unit_kind(unit)
	var enemy_bases := bases_of_slot(human_slot)
	var query := {"unit": {"key": unit.get_name(), "models": rows, "scout": is_scout,
			"ignores_terrain": kind["ignores_terrain"], "vanguard": kind["vanguard"] and not VanguardPlacement.movers(unit).has(false), "place_in_in": kind["place_in_in"],
			"regiment": _is_regiment(unit), "skirmish": kind["skirmish"],
			"facing_rad": _deploy_facing_rad(unit, first), "block": _deploy_block_of(unit)},
		"section": section, "zone": [zone.position.x, zone.position.y, zone.size.x, zone.size.y],
		"zones": _deploy_zone_shapes, "gates": _deploy_gates,
		"occupied": discs.call(_deploy_alt["occupied"]), "friends": discs.call(friends),
		"enemy": discs.call(enemy_bases), "enemy_scouts": enemy_bases.map(func(o): return bool((o as Dictionary).get("scout", false))),
		"enemy_vanguards": enemy_bases.map(func(o): return bool((o as Dictionary).get("vanguard", false))),
		"objectives": marks, "table_ft": [half.x * 2.0 / 0.3048, half.y * 2.0 / 0.3048],
		"rules_epoch": AiActRecorder.rules_epoch}
	var core: Object = ClassDB.instantiate("NmlCore")
	var res: Dictionary = core.call("deploy_place", JSON.stringify(query, "", false, true), AiActRecorder._terrain_line(terrain_type_at))
	if res.is_empty():
		var why := str(core.call("last_error"))
		push_error("NmlCore.deploy_place refused %s: %s" % [unit.get_name(), why])
		record_decision({"kind": "deploy", "unit": unit.get_name(), "rule": "AI deployment through the rules core",
			"candidates": [], "chosen": "not placed", "why": "the rules core refused the query: %s" % why, "data": {}})
		return {}
	var carried: Array = []
	for o in res["occupied"]:
		var row: PackedFloat64Array = o
		carried.append({"pos": Vector2(row[0], row[1]), "radius": row[2]})
	_deploy_alt["occupied"] = carried
	return res


## A regiment's tray as the deploy doors read it: its own living models and its files; null for a loose unit.
func _deploy_block_of(unit: GameUnit) -> Variant:
	var reg := army_manager.regiments.get(unit.unit_id) as Regiment if _is_regiment(unit) else null
	return {"hosts": unit.get_alive_models().size(), "frontage": reg.tray.frontage} if reg != null and is_instance_valid(reg.tray) else null


## Land a placed unit on the core's model rows (host first, then joined heroes); a regiment reforms as its tray, turned
## to the core's `yaw` when it deploys as one block. `leg`: "arrival" from reserve.
func _land_core_models(unit: GameUnit, spot: Vector2, models: PackedVector2Array, yaw := NAN, leg := "deploy") -> void:
	var alive: Array = _deploy_models(unit)
	if _is_regiment(unit) or models.size() != alive.size():
		if _is_regiment(unit) and not is_nan(yaw):
			(army_manager.regiments[unit.unit_id] as Regiment).tray.global_rotation.y = yaw
		_place_unit_at(unit, spot, leg)
		return
	for i in range(alive.size()):
		var node: Node3D = (alive[i] as ModelInstance).node
		if node != null and is_instance_valid(node):
			node.global_position = Vector3(models[i].x, node.global_position.y, models[i].y)
	_broadcast_positions(unit)
	face_nearest_enemy(unit, null, leg != "arrival")


var deploy_settle_held := 0   # units the finish held this game (none since the core settles every form), left as placed


## The finishing pass after the LAST placement, decided by the rules core (`NmlCore.deploy_settle`): the overlap
## resolve and the coherency repair over every on-table unit. A player's units are fixed obstacles (never moved); a
## unit the core does not model yet comes back as held, is counted, logged and left as placed. Host only online.
func deploy_finish(dry_run: bool = false) -> Array:
	if army_manager == null or (not dry_run and is_inside_tree() and multiplayer.has_multiplayer_peer() and not multiplayer.is_server()):
		return []
	var half := _table_half_extents()
	var ai_slots: Array = difficulty_by_slot.keys() if not difficulty_by_slot.is_empty() else [ai_slot]
	var units: Array = []
	var rows: Array = []
	var tray: Array = []   # bases still on a side tray (reserves, undeployed): obstacles only
	var next_block := 0
	for u in army_manager.get_all_game_units():
		var unit := u as GameUnit
		var ms: Array = _moving_models(unit) if unit != null and unit.get_alive_count() > 0 else []
		if ms.is_empty() or waits_off_table(unit) or (unit.has_method("is_attached") and unit.is_attached()):
			continue   # an attached hero's models ride in its host's rows
		var c := unit_centre(unit)
		if unit_in_reserve(unit) or absf(c.x) > half.x or absf(c.z) > half.y:
			for m in ms:
				var tp: Vector3 = (m as ModelInstance).node.global_position
				tray.append([tp.x, tp.z, model_base_radius_m(m as ModelInstance)])
			continue
		var pos: Array = []
		for m in ms:
			pos.append([(m as ModelInstance).node.global_position.x, (m as ModelInstance).node.global_position.z])
		var zone: Rect2 = _deploy_zone_of.get(unit, Rect2(-half, half * 2.0))
		var pid := int(unit.unit_properties.get("player_id", 0))
		var kind := deploy_unit_kind(unit)
		var block := -1
		if _is_regiment(unit) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
			block = next_block
			next_block += 1
		rows.append({"models": _deploy_base_rows(ms), "blocks": _deploy_square_flags(ms, block), "pos": pos,
			"zone": [zone.position.x, zone.position.y, zone.size.x, zone.size.y], "side": pid,
			"fixed": not ai_slots.has(pid), "regiment": _is_regiment(unit),
			"flying": kind["ignores_terrain"], "skirmish": kind["skirmish"],
			"facing_rad": _deploy_facing_rad(unit, (ms[0] as ModelInstance).node),
			"zones": _deploy_zone_shapes_of.get(unit, []) if _deploy_zone_of.has(unit) else []})
		units.append(unit)
	if dry_run:
		for row in rows:
			(row as Dictionary)["fixed"] = true   # judge the table as it stands; never move a model
	var core: Object = ClassDB.instantiate("NmlCore")
	var q := {"units": rows, "tray": tray, "table_ft": [half.x * 2.0 / 0.3048, half.y * 2.0 / 0.3048], "rules_epoch": AiActRecorder.rules_epoch}
	var res: Dictionary = core.call("deploy_settle", JSON.stringify(q, "", false, true), AiActRecorder._terrain_line(terrain_type_at))
	if res.is_empty():
		push_error("NmlCore.deploy_settle refused the finish: %s" % str(core.call("last_error")))
		return []
	var offenders: Array = []
	for i in range(units.size()):
		var why: PackedStringArray = res["verdicts"][i]
		if not why.is_empty():
			offenders.append({"unit": units[i], "reasons": why})
	if dry_run:
		return offenders
	var held: Array = []
	for h in res["held"]:
		held.append(units[int(h[0])])
		deploy_settle_held += 1
		print("[CORE] deploy_settle holds %s: %s - left as placed, the table no longer repairs it" % [(units[int(h[0])] as GameUnit).get_name(), str(h[1])])
	var moved := 0
	for i in range(units.size()):
		var unit := units[i] as GameUnit
		if held.has(unit) or bool(rows[i]["fixed"]):
			continue
		var ms := _moving_models(unit)
		var pts: PackedVector2Array = res["units"][i]
		var any := false
		for k in range(ms.size()):
			var node: Node3D = (ms[k] as ModelInstance).node
			if Vector2(node.global_position.x, node.global_position.z).distance_to(pts[k]) > 0.0001:
				node.global_position = Vector3(pts[k].x, node.global_position.y, pts[k].y)
				any = true
		if any:
			moved += 1
			_broadcast_positions(unit)
			record_decision({"kind": "deploy", "unit": unit.get_name(), "rule": "Deployment finish (rules core)",
				"candidates": [], "chosen": "settled", "why": "overlap or coherency after the last placement",
				"data": {"slot": int(rows[i]["side"])}})
	var illegal: Array = []
	for entry in offenders:
		illegal.append("%s: %s" % [(entry["unit"] as GameUnit).get_name(), ", ".join(entry["reasons"])])
	print("[CORE] deploy_settle: %d units, %d moved, %d left illegal (%s), deploy_settle_held=%d" % [units.size(), moved,
		illegal.size(), "; ".join(illegal), deploy_settle_held])
	emit_signal("deploy_settle_illegal", offenders)
	face_army_at_enemy()   # the cleanup nudged models; the human may have placed more since
	return offenders


## One block number per model for the core finish: a regiment's own models and its joined Heroes carry the block's
## number (a square/rect base, measured as one rigid block); -1 marks a loose model.
func _deploy_square_flags(models: Array, block: int) -> Array:
	return models.map(func(_m: ModelInstance) -> int: return block)


## One `[is_oval, w_mm, d_mm, tough]` row per model, the base the core's deployment doors measure.
func _deploy_base_rows(models: Array) -> Array:
	var rows: Array = []
	for m in models:
		var mi := m as ModelInstance
		var props: Dictionary = (mi.unit as GameUnit).unit_properties if mi.unit is GameUnit else {}
		var round_mm := int(props.get("base_size_round", SeparationChecker.DEFAULT_BASE_MM))
		var sized := bool(props.get("base_is_oval", false)) or (bool(props.get("base_is_square", false)) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)   # as `_unit_profile`
		var w_mm := int(props.get("base_width_mm", SeparationChecker.DEFAULT_BASE_MM)) if sized else round_mm
		var d_mm := int(props.get("base_depth_mm", SeparationChecker.DEFAULT_BASE_MM)) if sized else round_mm
		var tough := int(mi.properties.get("tough", 1)) if mi.properties else 1
		rows.append([bool(props.get("base_is_oval", false)), w_mm, d_mm, tough if OPRArmyManager.model_base_long_mm(maxi(w_mm, d_mm), tough, int(props.get("base_stock_tough", 0))) > maxi(w_mm, d_mm) else 0])
	return rows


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


## D6a: which deployment distance gate a placement breaks, "" when none. `models`, `enemy` and
## `friends` are [{"pos": Vector2, "radius": float}] (world metres), `markers` [Vector2]. Distances
## are base edge to base edge; a marker is a point. `friends` empty = the side's FIRST unit, which is
## free of the friend gate (R12a). The rules core judges it (`NmlCore.deploy_gate_break`); this asks and words the answer.
static func gate_violation(gates: Dictionary, models: Array, enemy: Array, friends: Array, markers: Array) -> String:
	var base := func(b: Dictionary) -> Array: return [(b["pos"] as Vector2).x, (b["pos"] as Vector2).y, float(b["radius"])]
	var q := {"unit": models.map(base), "enemies": enemy.map(base), "friends": friends.map(base),
		"markers": markers.map(func(p: Vector2) -> Array: return [p.x, p.y]), "gates": gates}
	return gate_words((ClassDB.instantiate("NmlCore") as Object).call("deploy_gate_break", JSON.stringify(q)))


## The refusal text of a core gate answer {kind, limit_in} ("" = no gate broken).
static func gate_words(why: Dictionary) -> String:
	var limit := _gate_in(float(why.get("limit_in", 0.0)))
	match str(why.get("kind", "")):
		"enemy":
			return "must be more than %s\" from enemy units" % limit
		"marker":
			return "must be more than %s\" from the objective" % limit
		"friend":
			return "must be within %s\" of a friendly unit" % limit
	return ""


static func _gate_in(v: float) -> String:
	return str(int(v)) if is_equal_approx(v, floorf(v)) else "%.1f" % v


## Live bases of the units of `slot`'s side (`_side_units`: both partners in co-op) on the table as [{"pos", "radius", "scout",
## "vanguard"}], optionally without one unit. A model still on its side tray (off the table) is no deployed unit. `scout` and `vanguard` are the core
## doors' facts (`NmlCore.deploy_scout`, `NmlCore.deploy_unit_kind`); filtering enemy bases for a rule belongs to
## the core (`NmlCore.deploy_place`).
func bases_of_slot(slot: int, except_unit: GameUnit = null) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	var half := _table_half_extents()
	for u in _side_units(slot):
		var gu := u as GameUnit
		if gu == null or gu == except_unit or gu.get_alive_count() <= 0 or off_field(gu):
			continue
		var is_scout := unit_has_scout(gu)
		var is_vanguard := bool(deploy_unit_kind(gu)["vanguard"])
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var p := mi.node.global_position
				if absf(p.x) > half.x or absf(p.z) > half.y:
					continue   # on the side tray
				out.append({"pos": Vector2(p.x, p.z), "radius": model_base_radius_m(mi), "scout": is_scout,
						"vanguard": is_vanguard})
	return out


## Post-deploy absolute overlap cleanup (field-test finding 3 — "ZERO overlapping bases after every AI
## move/deploy"). Each non-regiment on-table unit is un-stacked as a RIGID WHOLE-UNIT translation (all its
## models shifted by one vector via SeparationResolver, escape-scan-guaranteed) so it clears every other
## on-table base WITHOUT disturbing its own formation — a per-model push here would spread the compact deploy
## grid and break the unit's coherency (self-play v4 lesson). A few Gauss-Seidel sweeps let a cluster settle;
## a model the shift lands in forbidden terrain is nudged out individually (rare — deployment already avoids
## terrain). Regiments keep their rigid tray. Uses the REAL base shapes the audit measures.
var _deploy_zone_of := {}   # unit -> Rect2 (world XZ): the zone this unit MUST stay inside through cleanup
var _deploy_zone_shapes_of := {}   # unit -> its catalog zone shape (DeploymentCatalog.zone_shapes), [] = the rect alone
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


## Re-Deployment at the game-start transition, decided by the rules core (`NmlCore.deploy_redeploy`; 3.6.1 army books:
## once all other units are deployed (not those set aside), its owner may take up to two friendly
## units off the table and deploy them again; Re-Deployment placements alternate, starting with
## the side that activates next. An AI side holding the rule (a carrier, or a hero joined to one) re-places up to two of its
## units on the table; the core says which, in which order (`first_side` 1|2 = the side that activates next) and where.
## A human side moves nothing here (main logs what the player may do). Host only online. Returns [{unit, gain_in}].
## Packs each row's geometry, its recorded zone (when stored) and the unit's profile only: `regiment` is the movement-tray
## layout, not a rule; the row's rule facts (Scout, Strider/Flying, skirmish, carrier and cap) come from the core door
## `redeploy_unit_facts`, and the core picks each side's zone (first recorded non-Scout row, else the full table).
func redeployment_pass(first_side: int = 1, limit: int = -1, done: Dictionary = {}) -> Array:
	var out: Array = []
	if (limit < 0 and _redeploy_done) or army_manager == null or (is_inside_tree() and multiplayer.has_multiplayer_peer() and not multiplayer.is_server()):
		return out
	_redeploy_done = _redeploy_done or limit < 0   # one unit at a time (the player's alternation) may ask again
	var half := _table_half_extents()
	var ai_slots: Array = difficulty_by_slot.keys() if not difficulty_by_slot.is_empty() else [ai_slot]
	var zones := [[-half.x, -half.y, half.x * 2.0, half.y * 2.0], [-half.x, -half.y, half.x * 2.0, half.y * 2.0]]
	var by_key := {}
	var own := {}   # the asking side's units
	var rows: Array = []
	var core: Object = ClassDB.instantiate("NmlCore")
	for u in army_manager.get_all_game_units():
		var unit := u as GameUnit
		var ms: Array = _deploy_models(unit) if unit != null and unit.get_alive_count() > 0 else []
		if ms.is_empty() or unit_in_reserve(unit) or (unit.has_method("is_attached") and unit.is_attached()):
			continue   # an attached hero's models ride in its host's rows
		var pid := int(unit.unit_properties.get("player_id", 0))
		var side := int(side_for_slot_fn.call(pid)) if side_for_slot_fn.is_valid() else pid
		if side != 1 and side != 2:
			continue
		var base_rows: Array = _deploy_base_rows(ms)
		var facts: Dictionary = core.call("redeploy_unit_facts", BattleSim._unit_profile(unit), AiActRecorder.rules_epoch)
		var c := unit_centre(unit)
		var row := {"key": unit.unit_id, "models": base_rows, "side": side, "pos": [c.x, c.z], "at": ms.map(func(m: ModelInstance) -> Array: return [m.node.global_position.x, m.node.global_position.z]),
			"scout": bool(facts["scout"]), "ignores_terrain": bool(facts["ignores_terrain"]),
			"regiment": _is_regiment(unit), "skirmish": bool(facts["skirmish"]),
			"facing_rad": _deploy_facing_rad(unit, (ms[0] as ModelInstance).node), "block": _deploy_block_of(unit), "shapes": _deploy_zone_shapes_of.get(unit, []) if _deploy_zone_of.has(unit) else [],
			"re_deploy": int(facts["hero_index"]) >= 0 and ai_slots.has(pid),
			"max_units": int(facts["max_units"]) if int(facts["hero_index"]) >= 0 else 2,
			"re_deployed": done.has(unit.unit_id)}
		if _deploy_zone_of.has(unit):
			var z: Rect2 = _deploy_zone_of[unit]   # the unit's recorded zone; a Scout's is its band
			row["zone"] = [z.position.x, z.position.y, z.size.x, z.size.y]
		rows.append(row)
		by_key[unit.unit_id] = unit
		if side == first_side: own[unit.unit_id] = true
	var marks: Array = []
	for o in _deploy_objectives:
		marks.append([(o as Vector2).x, (o as Vector2).y])
	var q := {"units": rows, "zones": zones, "objectives": marks, "first_side": first_side if first_side == 2 else 1,
		"table_ft": [half.x * 2.0 / 0.3048, half.y * 2.0 / 0.3048], "rules_epoch": AiActRecorder.rules_epoch}
	if limit >= 0:
		q["limit"] = limit
	var res: Dictionary = core.call("deploy_redeploy", JSON.stringify(q, "", false, true), AiActRecorder._terrain_line(terrain_type_at))
	if res.is_empty():
		push_error("NmlCore.deploy_redeploy refused Re-Deployment: %s" % str(core.call("last_error")))
		return out
	redeploy_stays.clear()   # "stays" is a word about the end: a later call of the alternation may still move that unit
	for e in res["events"]:
		var ev := e as Dictionary
		var ev_unit := by_key.get(str(ev["unit"])) as GameUnit
		var rec := {"kind": "deploy", "unit": ev_unit.get_name() if ev_unit != null else str(ev["unit"]),
			"rule": str(ev["rule"]), "candidates": [], "chosen": str(ev["chosen"]), "why": str(ev["why"]), "data": {}}
		if limit < 0 or not bool(ev["stays"]):
			record_decision(rec)
		elif own.has(str(ev["unit"])):   # a side says this of its own units only; the other side's turn brings its own
			redeploy_stays.append(rec)
	for r in res["re_placed"]:
		var rp := r as Dictionary
		var unit := by_key[str(rp["key"])] as GameUnit
		_land_core_models(unit, rp["spot"], rp["models"])
		out.append({"unit": unit, "gain_in": float(rp["gain_in"])})
	if not out.is_empty():
		deploy_finish()
	return out


## D7 (M4) — the unit's three arrival rings in metres, asked of the rules core (`NmlCore.arrival_rings`, read off the
## same registry data): {ring_m (kept from enemies when it arrives), repel_m (Repel Ambushers, 0 = none), beacon_m
## (Ambush Beacon waiver per model, 0 = none)}.
static func arrival_rings_of(gu: GameUnit) -> Dictionary:
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	return _claim_core.arrival_rings(BattleSim.arrival_profile(gu), AiActRecorder.rules_epoch)


## How the deployment doors treat the unit, asked of the rules core (`NmlCore.deploy_unit_kind`, read off the unit's
## rules, the registry and its book): {ignores_terrain (Strider / Flying), vanguard, place_in_in, place_gap_in, skirmish}.
static func deploy_unit_kind(gu: GameUnit) -> Dictionary:
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	return _claim_core.deploy_unit_kind(BattleSim._unit_profile(gu), AiActRecorder.rules_epoch)


## The battle-log line for one free placement, naming the BOOK entry that granted it.
static func _vanguard_note(bearer: GameUnit, unit: GameUnit = null) -> String:
	return "%s: %s takes its free 9\" placement after deploying" % [RulesRegistry.primitive_book_name(bearer, "Vanguard"), (unit if unit != null else bearer).get_name()]


## Hit & Run (army-book, grill round 2 cut C — 3.6.1: once per round a model may move up to 3" after
## shooting or fighting in melee; our gate needs every model in the unit to carry it): the AI's post-attack step,
## EV-scored through the SAME position machinery as normal moves (the grill decision) at a 3" band —
## the cover/objective/threat channels pick the spot; the fallback steps straight away from the nearest
## enemy (kiting). Once per ROUND (unit_properties["hit_and_run_round"], consumed only when it actually
## moves). Returns true when the unit moved; the caller logs the battle-log line. Human bearers move
## manually (free movement).
const HIT_AND_RUN_MOVE_IN := 3.0
## The Hit & Run family name `unit` carries for this trigger ("" = none): its own rules only, or a
## living attached Hero's from epoch 199 when the host's own models are dead.
func _hit_and_run_pick(unit: GameUnit, after_shoot: bool) -> String:
	if unit == null or army_manager == null or unit_gone(unit):
		return ""
	var holder := unit
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS:
		var chained := CoreActivation.chain_holder(unit)
		if chained != null:
			holder = chained
	# Full rule OR the matching half-variant (autonomous wave 2026-07-19: "Hit & Run Shooter" fires
	# only after shooting, "Hit & Run Fighter" only after melee). EXACT names — has_special_rule
	# matches by prefix, so a Shooter unit must never pass as the full rule (the Ferocious lesson).
	var rule := ""
	if CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(holder, false), "Hit & Run") and RulesRegistry.unit_rule_active(holder, "Hit & Run"):
		rule = "Hit & Run"
	else:
		var half := "Hit & Run Shooter" if after_shoot else "Hit & Run Fighter"
		if CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(holder, false), half) and RulesRegistry.unit_rule_active(holder, half):
			rule = half
	if rule.is_empty():
		# Coverage wave: DATA aliases of the full rule (Harassing, Guerrilla — byte-identical text)
		# via the generic primitive layer; the "after" param scopes half-variants if a book adds one.
		for e in RulesRegistry.unit_rules_of_primitive(holder, "Hit & Run"):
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


# === Teleport / Ethereal — the before-attack reposition (design #816, PR 1, table side) =========
# Teleport (book 3.6.1): once per activation, before it attacks, its owner may place the model
# anywhere fully within 3" of its position when using an Advance or Charge, or fully within 6" of its
# position when using a Rush; the move is optional. Common shape (design §1): dice-free discretionary
# reposition, ONCE per activation, AFTER the move/charge and BEFORE the strike; the anchor is
# the POST-MOVE position (coordinator decision on §5). The cap is keyed by NAME: every other
# Teleport-primitive name (Ethereal) is flat 6" — its params carry 0.0 bonuses that must never
# read as "no reposition".
const TELEPORT_EV_MARGIN := 0.5   # the fixed "may" margin: take the reposition only when the
#                                   best scored landing beats staying by at least this much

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

## Live clearance geometry for `Input::TeleportSpace` around the middle of who goes in an activation of `mode`.
func teleport_space_for(unit: GameUnit, mode := AiDecision.Action.HOLD) -> Dictionary:
	var goes: Array = TeleportLanding.party(unit, mode).goes
	return TeleportLanding.space(self, unit, goes, unit if goes.is_empty() else goes[0])


## The policy probe (design §3, decisions 1-3): EV-score the candidate set with the SAME
## move-EV terms the position solver ranks by (AiPosition._evaluate — shot EV, cover, exposure,
## objective pull) and take the best only when it beats STAYING by TELEPORT_EV_MARGIN.
## Refusals are NAMED (rules-must-log). Returns {rule, used, why} (+ "to": Vector2 metres).
func teleport_decision(unit: GameUnit, mode: int) -> Dictionary:
	var who_goes := TeleportLanding.party(unit, mode)
	var rule: String = who_goes.rule
	if rule.is_empty():
		return {"rule": "", "used": false, "why": "no Teleport/Ethereal name on the unit"}
	if who_goes.spent:
		return {"rule": rule, "used": false, "why": "latch set — once per activation"}
	var cap_in: float = who_goes.cap_in
	var cap_m := cap_in * INCHES_TO_METERS
	var centre := unit_centre(unit if who_goes.goes.is_empty() else who_goes.goes[0])
	var space := teleport_space_for(unit, mode)
	var from: Vector2 = space.from
	var yy := centre.y
	var cover_at := func(pt: Vector2) -> bool:
		return terrain_type_at.is_valid() \
			and TerrainRules.gives_cover(int(terrain_type_at.call(Vector3(pt.x, yy, pt.y))))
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
	# Where somebody stays the unit has to stand together afterwards. At full reach it mostly does not, so shorter steps are asked too.
	var together := func(pt: Vector2) -> bool: return who_goes.stays.is_empty() or _together_after(unit, who_goes.goes, pt - from)
	var points := PackedVector2Array()
	for part: float in ([1.0] if who_goes.stays.is_empty() else [1.0, 0.75, 0.5, 0.25]):
		points.append_array(PackedVector2Array(teleport_candidates(from, cap_m * part, obj2, obj2 != Vector2.INF,
			thr, thr != Vector2.INF, func(pt: Vector2) -> bool: return cover_at.call(pt) and together.call(pt))))
	var clear: Array = CoreActivation.rules_core().rest_spots_legal(points, yy, space.radius, space.walls, space.discs, _table_half_extents(),
		terrain_type_at)
	for i in points.size():
		var pt := points[i]
		if not CoreActivation.rules_core().teleport_candidate_in_range(cap_in, from, pt):
			continue
		if i >= clear.size() or not clear[i]:
			continue
		var e: Dictionary = ev_at.call(pt)
		if float(e["ev"]) + float(e["loc"]) > best_score and together.call(pt):
			best_score = float(e["ev"]) + float(e["loc"])
			best = e
	if best.is_empty():
		return {"rule": rule, "used": false, "why": "no legal landing beats staying by the fixed margin"}
	return {"rule": rule, "used": true, "to": best["pos"], "why": "EV margin met", "space": space}


## Whether `unit` stands together once `goes` are set down `by` (world metres) further.
func _together_after(unit: GameUnit, goes: Array, by: Vector2) -> bool:
	var at := {}
	for m: ModelInstance in TeleportLanding.movers(self, unit, goes):
		at[m] = m.node.global_position + Vector3(by.x, 0.0, by.y)
	return CoreActivation.unit_together_at(self, unit, at)


# === Ambush variants, wave 1 (army-book rules, GF 3.5.2 / registry-tuned) ======================
#
# EXACT rule names everywhere below. GameUnit.has_special_rule matches by PREFIX, and both
# "Ambush Beacon" and "Ambush Re-Deployment" begin with "Ambush" — so the prefix reader answered
# true for their carriers and unit_has_ambush pulled them off the table into reserve, although
# both deploy NORMALLY (the Ferocious / Reanimation prefix lesson).
const RULE_INFILTRATE := "Infiltrate"


# --- Ambush Beacon ---------------------------------------------------------------------------
# Official text: "Friendly units using Ambush may ignore distance restrictions from enemies if they
# are deployed within 6" of this model."
# MAINTAINER RULING: "distance restrictions" is PLURAL — inside the circle EVERY enemy distance
# restriction falls away, the base 9" (3" Infiltrate) arrival ring AND an enemy's Repel Ambushers
# 12". The waiver is keyed to the beacon MODEL, not to its unit.


## Every live beacon MODEL of `slot` that stands ON the table: [{pos: Vector2, radius_m, unit}], as the rules core
## projects it (`arrival_projection_of`).
func beacon_points(slot: int) -> Array:
	return arrival_projection_of(slot)["beacons"]


## D7 (M4) — what `slot`'s units project onto an Ambush arrival, asked of the rules core (`NmlCore.arrival_projection`):
## {enemies: [{pos, min_dist_m, pad_m}] (the per-model rings an arrival of the OTHER side keeps), enemy_units:
## [GameUnit] (the units casting them), beacons: [{pos, radius_m, unit (name)}] (the Ambush Beacon circles a FRIENDLY
## arrival may use)}. The table packs each unit's state, its alive models and its arrival rings; the core decides who
## casts what.
func arrival_projection_of(slot: int) -> Dictionary:
	if army_manager == null:
		return {"enemies": [], "enemy_units": [], "beacons": []}
	var units: Array = side_units_of.call(slot) if side_units_of.is_valid() else army_manager.get_game_units_for_player(slot)
	var packed: Array = []
	for gu: GameUnit in units:
		var models: Array = []
		var rings := {}
		if gu != null:
			var beacon := AuraPicks.origin(gu, "Ambush Beacon")
			for mi: ModelInstance in gu.get_alive_models():
				if mi != null and is_instance_valid(mi.node):
					models.append([Vector2(mi.node.global_position.x, mi.node.global_position.z), model_base_radius_m(mi), beacon.models.has(mi)])
			rings = arrival_rings_of(gu)
		packed.append({"alive": gu != null and gu.get_alive_count() > 0, "reserve": off_field(gu),
			"embarked": gu != null and army_manager.transport_of(gu) != null, "repel_m": float(rings.get("repel_m", 0.0)),
			"beacon_m": float(rings.get("beacon_m", 0.0)), "models": models})
	var got: Dictionary = CoreActivation.rules_core().arrival_projection(packed)
	got.enemy_units = Array(got.enemy_units).map(func(i: int): return units[i])
	for b: Dictionary in got.beacons:
		b.unit = (units[b.unit] as GameUnit).get_name()
	return got


## D7 (M5) — the Ambush Beacon reads of an arriving unit's model positions against `beacons` (beacon_points entries),
## asked of the rules core (`NmlCore.beacon_reads`): {cover: the first model read inside its nearest beacon's circle,
## nearest: the closest read}, each {name, dist_in, radius_in, covered} or {}.
static func beacon_reads_of(models: PackedVector2Array, beacons: Array) -> Dictionary:
	var door: Array = []
	for b in beacons:
		door.append([(b as Dictionary)["pos"] as Vector2, float((b as Dictionary)["radius_m"])])
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	var got: Dictionary = _claim_core.beacon_reads(models, door)
	var out := {}
	for k in ["cover", "nearest"]:
		var r: Dictionary = got[k]
		out[k] = {} if r.is_empty() else {"name": str((beacons[int(r["beacon"])] as Dictionary).get("unit", "beacon")),
			"dist_in": float(r["dist_in"]), "radius_in": float(r["radius_in"]), "covered": bool(r["covered"]),
			"notice": bool(r["notice"])}
	return out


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

## D7 adapter: the held unit's row for the core's arrival doors (arrival_window, arrival_turn): its Rapid Ambush flag
## (list data), its Ambush Re-Deployment return date and its mission roll (stamps the table wrote). Decides nothing.
static func held_reserve_row(gu: GameUnit) -> Dictionary:
	return {"key": str(gu.get_instance_id()), "rapid": bool(reserve_claim_of(gu)["rapid"]),
		"return_round": int(gu.unit_properties.get("ambush_return_round", 0)),
		"mission_round": int(gu.unit_properties.get("mission_arrival_round", 0))
			if bool(gu.unit_properties.get("mission_reserve", false)) else null}


## D7 adapter: asks the core door arrival_window for the held unit at `round_number`: {earliest, now}; {} with the
## door's error on a bad row. Decides nothing.
static func arrival_window_of(gu: GameUnit, round_number: int) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var w: Dictionary = core.call("arrival_window", JSON.stringify(held_reserve_row(gu)), round_number)
	if w.is_empty():
		push_error("arrival_window: %s" % str(core.call("last_error")))
	return w


## The round a held unit's arrival window opens (the snapshot's earliest_arrival_round), as the core door
## arrival_window answers it: 1 with Rapid Ambush, 2 for base Ambush / Infiltrate (GF v3.6 p.13 "any round after the
## first"), an Ambush Re-Deployment's return date, a mission reserve's rolled round (-1 = no winning roll yet).
static func ambush_earliest_round(gu: GameUnit) -> int:
	return int(arrival_window_of(gu, 0).get("earliest", -1))


## Whether a held reserve unit may arrive in `round_number` RIGHT NOW, as the core door arrival_window answers it. An
## Ambush Re-Deployment unit arrives in its return round only ("at the beginning of the next round"), a mission reserve
## only after this round's winning roll.
static func may_arrive_this_round(gu: GameUnit, round_number: int) -> bool:
	return gu != null and bool(arrival_window_of(gu, round_number).get("now", false))


## D8a — MISSION reserves (Attack & Defend: Rescue, Last Stand). The units a mission sets aside are
## flagged `mission_reserve` + `ambush_reserve` (off-table, never activatable) and arrive only on a
## winning die: from `from_round` on, each round every such unit rolls once and arrives on `arrive_on`+.

## How a mission reserve lands: {"zones": Array (catalog polygons/discs in inches), "min_from_enemy_in",
## "min_from_marker_in"} (inches; a missing key = no such gate). Set by the round flow before the arrivals.
var _mission_arrival := {}


func mission_arrival_set(zones: Array, gates: Dictionary) -> void:
	_mission_arrival = {"zones": zones, "min_from_enemy_in": float(gates.get("min_from_enemy_in", 0.0)),
		"min_from_marker_in": float(gates.get("min_from_marker_in", 0.0))}


## Whether a base of radius `base_r_m` at `point_m` stands fully inside `zones` (the core placer's own test).
static func base_in_deploy_zone(zones: Array, point_m: Vector2, base_r_m: float) -> bool:
	return bool((ClassDB.instantiate("NmlCore") as Object).call("deploy_zone_admits_base", JSON.stringify(zones), point_m,
		base_r_m, AiActRecorder.rules_epoch))


## Whether `point_m` (world XZ metres) lies inside `zones` (catalog polygons/discs in inches), judged by the rules core.
static func point_in_deploy_zone(zones: Array, point_m: Vector2) -> bool:
	return bool((ClassDB.instantiate("NmlCore") as Object).call("deploy_zone_contains", JSON.stringify(zones), point_m))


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
		_sync_unit_latch(gu, "mission_reserve", true)
		if network_manager != null and network_manager.has_method("broadcast_unit_visible"): network_manager.broadcast_unit_visible(gu, true)
		if int(gu.unit_properties.get("player_id", 0)) == ai_slot and not ambush_reserve.has(gu):
			ambush_reserve.append(gu)


## D8a/D11a adapter: packs every unit of both slots as `[side, alive, mission reserve, held]` for the core door
## mission_reserve_round and returns its answer with the row indices turned into units: {"arrive_on", "from_round",
## "open", "sides": [{"slot", "held", "on_table", "lost", "lost_units", "rolls"}]} (attacker first).
func mission_reserve_round(cfg: Dictionary, round_number: int) -> Dictionary:
	var units: Array = []
	var rows: Array = []
	for slot in [1, 2]:
		for u in (army_manager.get_game_units_for_player(slot) if army_manager != null else []):
			var gu := u as GameUnit
			if gu != null:
				units.append(gu)
				rows.append([slot, not gu.is_destroyed(), bool(gu.unit_properties.get("mission_reserve", false)), unit_in_reserve(gu)])
	var core: Object = ClassDB.instantiate("NmlCore")
	var ans: Dictionary = core.call("mission_reserve_round", JSON.stringify({"reserves": cfg, "round": round_number,
		"attacker": int(mission_roles.get("attacker", 0)), "defender": int(mission_roles.get("defender", 0)), "units": rows}))
	if ans.is_empty():
		push_error("NmlCore.mission_reserve_round refused: %s" % str(core.call("last_error")))
		return {"sides": []}
	for side: Dictionary in ans["sides"]:
		for k in ["held", "lost_units", "rolls"]:
			side[k] = Array(side[k]).map(func(i: int) -> GameUnit: return units[i])
	return ans


## D8a adapter: asks the rules core (`NmlCore.mission_arrivals_draw` when `die` is a stream-bound `NmlCore` instance,
## or `NmlCore.mission_arrivals` when a unit test supplies a `Callable() -> int`) for each held unit's arrival die and
## verdict, stamps `mission_arrival_round` (synced online via `_sync_unit_latch`), and returns `[{unit, roll, arrives}]`.
func mission_arrival_rolls(held: Array, round_number: int, from_round: int, arrive_on: int, die: Variant) -> Array:
	var out: Array = []
	var faces := PackedInt64Array()
	var arrives: Array = []
	if die is Callable:
		for gu in held:
			faces.append(int((die as Callable).call()))
		arrives = (ClassDB.instantiate("NmlCore") as Object).call("mission_arrivals", faces, round_number, from_round, arrive_on)
	elif die is Object:
		var ans: Dictionary = (die as Object).call("mission_arrivals_draw", held.size(), round_number, from_round, arrive_on)
		if ans.is_empty():
			push_error("NmlCore.mission_arrivals_draw refused: %s" % str((die as Object).call("last_error")))
			return out
		faces = ans["faces"]
		arrives = ans["arrives"]
	else:
		push_error("mission_arrival_rolls: expected NmlCore or die callable")
		return out
	for i in mini(held.size(), faces.size()):
		var ok: bool = i < arrives.size() and bool(arrives[i])
		_sync_unit_latch(held[i] as GameUnit, "mission_arrival_round", round_number if ok else 0)
		out.append({"unit": held[i], "roll": int(faces[i]), "arrives": ok})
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


## The players' held units that could arrive in `round_number` (same gate, every seat that `is_ai` does not name).
func human_reserve_ready(round_number: int, is_ai: Callable) -> Array:
	return army_manager.get_all_game_units().filter(func(gu: GameUnit) -> bool:
		return not is_ai.call(gu) and not unit_gone(gu) and unit_in_reserve(gu) and may_arrive_this_round(gu, round_number))


# --- Ambush Re-Deployment --------------------------------------------------------------------
# The rule in our words: once per game, at the end of a unit's activation where every model has this
# rule, its owner may immediately take it off the table (dropping any objective it holds within 1")
# and deploy it as though it had Ambush at the start of the next round.

## The AI's threat band for the withdraw decision: an enemy this close can charge it next round.
const AMBUSH_REDEPLOY_THREAT_IN := 12.0
## An objective this close counts as held/contested by the unit — walking off it throws the mission.
const AMBUSH_REDEPLOY_OBJECTIVE_IN := 3.0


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
		gap = CoreActivation.melee_gap_in(gu, enemy)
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
## of the next round (arrive_one_ambush_unit honours ambush_return_round exactly). The once-per-game use is burned
## here. Returns the round the core dates its return (`NmlCore.ambush_redeploy_return_round`), 0 when it may not.
##
## Carried objective markers: the rule says "dropping any objectives it might hold within 1\"" — our
## missions only ever have STATIC markers seized at round end, never carried ones,
## so there is nothing to drop. TODO: when carry-the-relic missions ship, release the carried marker
## here before the unit leaves.
##
## Transports: the cargo travels with its transport. The existing reserve machinery already carries
## it — an embarked unit is inside the hull (not on the table) and only the transport holds a reserve
## flag — so the once-per-game use rides on the rule-bearing unit and the cargo simply comes along.
func ambush_redeploy_withdraw(gu: GameUnit, round_no: int) -> int:
	if gu == null:
		return 0
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	var due: int = int(_claim_core.callv("ambush_redeploy_return_round", _ambush_redeploy_query(gu) + [round_no]))
	if due <= 0:
		return 0
	_sync_unit_latch(gu, "ambush_redeploy_used", true)
	gu.unit_properties["ambush_reserve"] = true
	_sync_unit_latch(gu, "ambush_return_round", due)
	gu.unit_properties.erase("ambush_arrived_round")   # a fresh arrival re-stamps the objective lock
	if int(gu.unit_properties.get("player_id", 0)) == ai_slot and not ambush_reserve.has(gu):
		ambush_reserve.append(gu)   # the AI's paced arrival list is its own truth (human side: the flag)
	record_decision({"kind": "deploy", "unit": gu.get_name(),
		"rule": "Ambush Re-Deployment: once per game, at the end of its activation the unit leaves the table and returns as if it had Ambush next round",
		"candidates": [], "chosen": "withdraw", "why": "re-deployment withdrawal",
		"data": {"round": round_no, "returns_round": due}})
	return due


## Bring in the NEXT reserve Ambush unit that has a legal spot — the PACED arrival step (field-test
## finding 4: arrival must be its own announced, camera-focused, paused beat, one unit at a time, not a
## silent simultaneous drop). Places the unit >9" from every enemy (AMBUSH_MIN_ENEMY_DIST_M), near an
## objective, out of blocking terrain (reusing the deploy context), then:
##   • clears its `ambush_reserve` flag so it becomes ACTIVATABLE this same round — arriving from Ambush is
##     DEPLOYMENT, NOT an activation (GF/AoF v3.5.1 p.13; field-test finding 5: the unit could act again);
##   • stamps `ambush_arrived_round` so round-end seize can honour "Units that deploy via Ambush can't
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
	var models := _deploy_models(unit)
	if models.is_empty():
		return false
	var rings: Dictionary = arrival_rings_of(unit)
	var query := {
		"zone": arrival_zone,
		"objectives": _deploy_objectives,
		"occupied": occupied,
		"enemies": enemy_positions,
		"beacons": beacons,
		"mission_reserve": bool(unit.unit_properties.get("mission_reserve", false)),
		"mission_arrival": _mission_arrival,
		"arrival_rings": rings,
		"special_rules": unit.get_special_rules(),
		"model_count": models.size(), "models": _deploy_base_rows(models),
		"base_r": _deploy_base_radius(models),
		"regiment": _is_regiment(unit), "block": _deploy_block_of(unit),
		"system": RulesRegistry.system_of_unit(unit),
		"rules_epoch": AiActRecorder.rules_epoch,
		"terrain": AiActRecorder._terrain_line(terrain_type_at),
	}
	var res: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("arrive_one", query)
	if not bool(res.get("placed", false)):
		return false
	var spot: Vector2 = res["spot"]
	var radius: float = float(res["radius"])
	var positions: PackedVector2Array = res["positions"]
	var beacon_idx: int = int(res.get("beacon_index", -1))
	_finish_reserve_arrival(unit, spot, occupied, radius, round_no, positions, float(res.get("yaw", NAN)))
	if beacon_idx >= 0 and beacon_idx < beacons.size():
		var bd := beacons[beacon_idx] as Dictionary
		var brad := float(bd["radius_m"])
		var gap_in := nearest_enemy_gap_in(spot, enemy_positions)
		last_arrival_note = "Ambush Beacon: %s lands %s from the enemy — distance restrictions waived (within %d\" of %s)" % [
			unit.get_name(), ("%.1f\"" % gap_in if gap_in < INF else "clear"),
			int(round(brad / INCHES_TO_METERS)), str(bd.get("unit", "the beacon"))]
		record_decision({"kind": "deploy", "unit": unit.get_name(),
			"rule": "Ambush Beacon: friendly Ambushers deployed within %d\" of this model ignore distance restrictions from enemies" % int(round(brad / INCHES_TO_METERS)),
			"candidates": [], "chosen": "beacon drop", "why": "ambush arrival inside a friendly beacon circle",
			"data": {"round": round_no, "x_m": spot.x, "z_m": spot.y, "beacon": str(bd.get("unit", "")),
				"enemy_gap_in": (gap_in if gap_in < INF else -1.0)}})
		return true
	var repel_note := _repel_ambush_note(unit, enemy_positions)
	if not repel_note.is_empty():
		last_arrival_note = repel_note if last_arrival_note.is_empty() else last_arrival_note + " · " + repel_note
	var min_in: int = roundi(float(rings["ring_m"]) / INCHES_TO_METERS)
	var near: Dictionary = beacon_reads_of(PackedVector2Array([spot]), beacons)["nearest"]
	if not near.is_empty() and bool(near["notice"]):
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
		if gu != null and gu != unit and gu.get_alive_count() > 0 and not off_field(gu) \
				and int(gu.unit_properties.get("player_id", 0)) != my_pid and float(arrival_rings_of(gu)["repel_m"]) > 0.0:
			carriers.append(gu.get_name())
	if carriers.is_empty():
		return ""
	return "Repel Ambushers: %s keeps %s's arrival outside its %d\" ring" % [
		", ".join(carriers), unit.get_name(), int(round(wider / INCHES_TO_METERS))]


## The shared tail of every reserve arrival: place the unit, book its footprint, clear the reserve flag
## (activatable this round — arriving from Ambush is DEPLOYMENT, not an activation) and stamp the
## arrival round (no seizing/contesting this round). Re-Deployment's return date is spent here.
func _finish_reserve_arrival(unit: GameUnit, spot: Vector2, occupied: Array, radius: float, round_no: int,
		positions: PackedVector2Array = PackedVector2Array(), yaw := NAN) -> void:
	_land_core_models(unit, spot, positions, yaw, "arrival")
	var ranked: Array = [] if is_nan(yaw) else _deploy_models(unit)
	for i in ranked.size():   # a block: base by base, each at its own size, as the board is read anew (`occupied_from_live_bases`)
		occupied.append({"pos": positions[i], "radius": model_base_radius_m(ranked[i]) + 0.005})
	if ranked.is_empty():
		occupied.append({"pos": spot, "radius": radius})
	AuraPicks.settle()   # a fallen aura's picks are decided while this one is still off the table
	unit.unit_properties["ambush_reserve"] = false
	unit.unit_properties.erase("waits_off_table")
	# MP (online co-op): the table that ends the round, or runs the unit's next attack, is not always the one that closed the
	# last round, so the arrival stamp (the seize lock, Infiltrating / Ambushing bonuses) and the spent return date ride the wire.
	_sync_unit_latch(unit, "ambush_arrived_round", round_no)
	if unit.unit_properties.has("ambush_return_round"):
		_sync_unit_latch(unit, "ambush_return_round", null)
	_sync_unit_latch(unit, "mission_reserve", null)   # D8a: on the table now, an ordinary unit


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
		if gu != null and not unit_gone(gu) and unit_in_reserve(gu):
			out.append(gu)
	return out


## Set aside the human's Ambush-rule units into reserve (GF/AoF v3.5.1 p.13: "May be set aside before deployment"),
## the same off-table reserve and round-2+ arrival prompt the AI's get. The guided deployment asks at the side pick,
## before it placed any unit of the side: "nothing deployed yet" (KNOWN DEVIATION D7: a unit the player put on the
## table earlier is not measured). Returns the units newly set aside; the caller hides them + syncs. Idempotent.
func set_aside_human_ambush() -> Array:
	if army_manager == null:
		return []
	return set_aside_ambush(army_manager, army_manager.get_game_units_for_player(human_slot),
		func(_gu: GameUnit) -> bool: return false)


## D7 adapter: the units of `units` set aside in Ambush reserve before deployment, asked of the core door
## deploy_side_units ("ambush_aside": alive, the reserve claim, not joined to a host, not riding a transport, not
## already held, not deployed). `deployed` = Callable(GameUnit) -> bool, whether the unit stands on the table (player
## input). Flags the answer held (`ambush_reserve`) and returns it in list order; [] (pushed) when the core refuses.
static func set_aside_ambush(am: OPRArmyManager, units: Array, deployed: Callable) -> Array:
	var rows: Array = []
	for u in units:
		var gu := u as GameUnit
		rows.append([false, false, false, 0, false, false, false, false] if gu == null else [gu.get_alive_count() > 0,
			gu.has_method("is_attached") and gu.is_attached(), am.transport_of(gu) != null, am.transport_capacity(gu),
			unit_has_scout(gu), unit_in_reserve(gu), bool(reserve_claim_of(gu)["reserve"]), bool(deployed.call(gu))])
	var core: Object = CoreActivation.rules_core()
	var picked: Dictionary = core.call("deploy_side_units", JSON.stringify(rows))
	if picked.is_empty():
		push_error("NmlCore.deploy_side_units refused: %s" % str(core.call("last_error")))
		return []
	var out: Array = []
	for i in picked["ambush_aside"]:
		var gu := units[i] as GameUnit
		gu.unit_properties["ambush_reserve"] = true
		out.append(gu)
	return out


## B12 root (test game 2, "Ich wurde nicht abgefragt"): Ambush granted by an UPGRADE lives in
## item_grants, not in the unit's direct special_rules — has_special_rule missed it, so the unit was
## never set aside and the round-2 prompt had nothing to ask about. Direct rule OR item-granted.
##
## D7 (M3) — the Ambush reserve claim, asked of the rules core (`NmlCore.reserve_claim`): {reserve, alias,
## counts_as, infiltrate_alias}. GF v3.6 Ambush: "May be set aside before deployment"; Rapid Ambush and the
## registry aliases that claim the family (Surprise Attack, …) count, Ambush Beacon / Re-Deployment do not.
static var _claim_core: Object = null
static func reserve_claim_of(gu: GameUnit) -> Dictionary:
	if gu == null:
		return {"reserve": false, "alias": "", "counts_as": "", "infiltrate_alias": false}
	return reserve_claim_of_profile(BattleSim._unit_profile(gu))


## The same claim for a bare profile dictionary (special_rules, item_grants, game_system, faction_folder): the tray
## stages units before any GameUnit exists.
static func reserve_claim_of_profile(profile: Dictionary) -> Dictionary:
	return CoreActivation.rules_core().call("reserve_claim", profile, AiActRecorder.rules_epoch) as Dictionary


## D7 (M6) — whether `gu` may use Ambush Re-Deployment now, asked of the rules core (`NmlCore.may_ambush_redeploy`):
## the rule on every model (each living joined hero's own and item-granted rules), alive, not attached, not in
## reserve, the once-per-game use unspent.
static func ambush_redeploy_allowed(gu: GameUnit) -> bool:
	if gu == null:
		return false
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	return bool(_claim_core.callv("may_ambush_redeploy", _ambush_redeploy_query(gu)))


## The Ambush Re-Deployment query of `gu` for the core doors: its profile with its living heroes' rules, alive, the use
## spent, in reserve, attached.
static func _ambush_redeploy_query(gu: GameUnit) -> Array:
	var profile := BattleSim._unit_profile(CoreActivation.rules_holder(gu))
	var heroes: Array = []
	for h in gu.get_attached_heroes():
		var hero := h as GameUnit
		if hero != null and hero.get_alive_count() > 0:
			heroes.append(AuraPicks.kept_rules(hero) + BattleSim._granted_rules(hero))
	profile["attached_hero_rules"] = heroes
	return [profile, not unit_gone(gu), bool(gu.unit_properties.get("ambush_redeploy_used", false)),
		bool(gu.unit_properties.get("ambush_reserve", false)), gu.is_attached()]


## The Scout flag for the deployment doors, asked of the core (`NmlCore.deploy_scout`); decides nothing.
static func unit_has_scout(gu: GameUnit) -> bool:
	if gu == null:
		return false
	return bool(CoreActivation.rules_core().call("deploy_scout", BattleSim._unit_profile(gu)))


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
		if gu == null or gu.get_alive_count() <= 0 or off_field(gu):
			continue
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var p := mi.node.global_position
				out.append({"pos": Vector2(p.x, p.z), "radius": model_base_radius_m(mi) + 0.005})
	return out


static func _deploy_models(unit: GameUnit) -> Array:
	# Joined heroes deploy in the same grid as their host.
	var out: Array = unit.get_alive_models()
	if unit.has_method("get_attached_heroes"):
		for h in unit.get_attached_heroes():
			if h != null:
				out = out + h.get_alive_models()
	return out


## Give the core the live grid size and the largest base radius, including joined heroes.
func _deploy_footprint_radius(unit: GameUnit) -> float:
	var models: Array = _deploy_models(unit)
	return CoreActivation.rules_core().deploy_footprint_radius(models.size(), _deploy_base_radius(models))


## The largest base radius (metres) among a unit's deployment models — the per-model base extent the
## footprint check inflates each grid cell by (SeparationChecker shape truth; 32 mm fallback).
func _deploy_base_radius(models: Array) -> float:
	var r: float = SeparationChecker.DEFAULT_BASE_RADIUS_M
	for m in models:
		r = maxf(r, model_base_radius_m(m as ModelInstance))
	return r


## Put the unit AT the spot as the core lays it out (`NmlCore.place_models` / `regiment_hero_spots`): a regiment's tray
## reforms there, its joined heroes in the core's row behind it; a loose unit (incl. joined heroes) on the footprint its
## `leg` checked ("deploy" / "arrival", each from its epoch) or the fixed grid. Positions broadcast for the MP mirrors.
func _place_unit_at(unit: GameUnit, spot: Vector2, leg := "") -> void:
	if _claim_core == null:
		_claim_core = ClassDB.instantiate("NmlCore")
	if army_manager != null and army_manager.regiments is Dictionary and army_manager.regiments.has(unit.unit_id):
		var reg = army_manager.regiments[unit.unit_id]
		if reg != null and is_instance_valid(reg.tray):
			reg.tray.global_position = Vector3(spot.x, reg.tray.global_position.y, spot.y)
			reg.tray.reform_from_unit(unit)
			var heroes: Array = unit.get_attached_heroes().filter(func(h) -> bool: return h != null) \
				if unit.has_method("get_attached_heroes") else []
			if reg.tray.seat_with_heroes(_claim_core, unit, heroes, AiActRecorder.rules_epoch):   # from the hero front-row epoch
				_broadcast_positions(unit)
				return
			var riders: Array = []
			for h in heroes:
				riders.append_array(h.get_alive_models())
			var row: PackedVector2Array = _claim_core.regiment_hero_spots(spot, riders.size())
			var hi := 0
			for m in riders:
				var hnode: Node3D = (m as ModelInstance).node
				if hnode != null and is_instance_valid(hnode):
					hnode.global_position = Vector3(row[hi].x, hnode.global_position.y, row[hi].y)
					hi += 1
			_broadcast_positions(unit)
			return
	var alive: Array = _deploy_models(unit)   # incl. attached heroes — they drop with their unit
	var n: int = alive.size()
	if n == 0:
		return
	var at: PackedVector2Array = _claim_core.place_models(spot, n, _deploy_base_radius(alive),
		str(unit.unit_properties.get("game_system", "")), _is_regiment(unit), leg, AiActRecorder.rules_epoch)
	for i in range(n):
		var node: Node3D = (alive[i] as ModelInstance).node
		if node != null and is_instance_valid(node):
			node.global_position = Vector3(at[i].x, node.global_position.y, at[i].y)
	_broadcast_positions(unit)
	face_nearest_enemy(unit, null, leg != "arrival")   # deployment / Re-Deployment face across; Ambush faces enemy


## Broadcast the unit's CURRENT model positions (incl. attached heroes) as one move batch (MP mirror).
func _broadcast_positions(unit: GameUnit) -> void:
	if network_manager == null or not network_manager.has_method("broadcast_move_batch"):
		return
	var places := TransportExit.places(_deploy_models(unit))
	if not places["at"].is_empty():
		network_manager.broadcast_move_batch(places["at"])
	for pose: Array in places["poses"]:
		network_manager.broadcast_regiment_pose.callv(pose)


## Tells the other tables that `unit` got into or out of `transport` here. Who got out stands there where they stand here.
static func tell_embarked(net: Object, unit: GameUnit, transport: GameUnit, embarked: bool) -> void:
	if net != null and net.has_method("broadcast_unit_embark"):
		net.broadcast_unit_embark(unit.unit_id, transport.unit_id, embarked, {} if embarked else TransportExit.of(unit))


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


static func capture_second_wind_start(army: OPRArmyManager) -> void:
	var starts := {}
	for unit in army.get_all_game_units():
		var slot := int(unit.unit_properties.get("player_id", 0))
		if not starts.has(str(slot)):
			starts[str(slot)] = _second_wind_pool(army.get_game_units_for_player(slot), 0, -1).starting
	army.rule_state["second_wind_start"] = starts


static func _second_wind_pool(units: Array[GameUnit], uses: int, starting: int, selected := -1) -> Dictionary:
	var rows: Array = []
	for gu in units:
		var row := PackedInt64Array([gu.get_alive_count(), int(unit_in_reserve(gu)), units.find(gu.get_attached_to()) + 1,
			int(gu.is_activated), int(bool(gu.unit_properties.get("second_wind_used", false)))])
		var heroes := gu.get_attached_heroes()
		row.append(heroes.size())
		for hero in heroes:
			row.append(hero.get_alive_count())
			row.append(RulesRegistry.unit_rules_of_primitive(hero, "Second Wind").size())
		for e in RulesRegistry.unit_rules_of_primitive(gu, "Second Wind"):
			row.append(int(e.get("params", {}).get("army_cap_fraction", 0)))
		rows.append(row)
	return CoreActivation.rules_core().second_wind_pool(rows, uses, starting, AiActRecorder.rules_epoch, selected)


## This round's Second Wind uses of side `seat` - the book's cap counts per army. A save from before the key named the
## side holds the computer's count under the plain round.
static func second_wind_uses(rule_state: Dictionary, round_no: int, seat: int, computer: int) -> int:
	var uses: Dictionary = rule_state.get("second_wind_round_uses", {})
	return int(uses.get("%d:%d" % [round_no, seat], uses.get(str(round_no), 0) if seat == computer else 0))


func _live_second_wind_pool(units: Array[GameUnit], selected := -1, seat := -1) -> Dictionary:
	var uses := second_wind_uses(army_manager.rule_state, _second_wind_round_no(), ai_slot if seat < 0 else seat, ai_slot)
	var starting := int(army_manager.rule_state.get("second_wind_start", {}).get(str(ai_slot if seat < 0 else seat), -1))
	return _second_wind_pool(units, uses, starting, selected)


func second_wind_candidate() -> GameUnit:
	if army_manager == null:
		return null
	var units := army_manager.get_game_units_for_player(ai_slot)
	var pool := _live_second_wind_pool(units)
	# Rank even at the cap. Target selection records the decisions and may draw for ties.
	var best: GameUnit = null
	var best_v := -1.0
	for i in pool.eligible:
		var gu := units[i]
		var v := _plan_ev_of(gu) + float(gu.get_alive_count()) * 0.1
		if v > best_v:
			best_v = v
			best = gu
	return best if pool.open else null


## The units of side `seat` the rules core lets use Second Wind now (the pool is open and they qualify).
func second_wind_eligible(seat: int) -> Array[GameUnit]:
	var out: Array[GameUnit] = []
	if army_manager == null:
		return out
	var units := army_manager.get_game_units_for_player(seat)
	var pool := _live_second_wind_pool(units, -1, seat)
	if pool.open:
		out.assign(Array(pool.eligible).map(func(i: int) -> GameUnit: return units[i]))
	return out


func spend_second_wind(unit: GameUnit) -> String:
	if army_manager == null or unit == null:
		return ""
	var seat := int(unit.unit_properties.get("player_id", ai_slot))
	var units := army_manager.get_game_units_for_player(seat)
	var spend: Dictionary = _live_second_wind_pool(units, units.find(unit), seat).get("reopen", {})
	if spend.is_empty():
		return ""
	var key := "%d:%d" % [_second_wind_round_no(), seat]
	_second_wind_round_uses[key] = spend.uses
	for mark in ["shot_round", "fought_round", "activated_via_coordinate", "activation_started_round", "reanimated_round", "start_landing"]:
		if unit.unit_properties.has(mark):
			_sync_unit_latch(unit, mark, null)
	_sync_unit_latch(unit, "second_wind_used", spend.used)
	_sync_unit_latch(unit, "bounding_roll", null)   # a new activation rolls its extra inches again (Bounding, Wolfborn, ...)
	if spend.locks_open:   # the core says so: "once per activation" rules (Spell Drain, the Marks) are free again
		for m: GameUnit in [unit] + unit.get_attached_heroes():
			if m.unit_properties.has("vs_mark_round"):
				_sync_unit_latch(m, "vs_mark_round", null)
	unit.is_activated = spend.activated
	unit.is_fatigued = spend.fatigued
	# In co-op the computer's spend has no prompt wrapper, so send it here (human spends go via SecondWindPrompt._spend).
	if _preview_depth == 0 and is_ai_seat.is_valid() and is_ai_seat.call(int(unit.unit_properties.get("player_id", 0))) \
			and network_manager != null and network_manager.is_multiplayer_active():
		network_manager.send_command("second_wind_spent", {"unit_id": unit.unit_id, "uses": _second_wind_round_uses.duplicate()}, 0)
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Second Wind"):
		return str((e as Dictionary)["name"])
	return "Second Wind"
