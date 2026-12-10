class_name CoherencyChecker
extends RefCounted
## Checks unit coherency according to OPR rules.
## - Model-to-model: 1" (or 3" if elevated)
## - Max chain length: 9" (a skirmish unit: its rules book's chain, RulesRegistry.book_chain_in)

# ===== Constants =====

## Standard coherency distance in inches
const COHERENCY_DISTANCE_INCHES := 1.0

## Maximum chain distance in inches (standard game)
const MAX_CHAIN_DISTANCE_INCHES := 9.0


## Elevated coherency distance (different heights)
const ELEVATED_COHERENCY_INCHES := 3.0

## What a tape measure cannot resolve (0.25 mm). The AI places bodies exactly on 1.000", so a link that reads 1.003" is
## common and invisible on the table; decisions that ask "is the unit still coherent?" (LinkTable) allow this much.
const MEASURING_SLACK_INCHES := 0.01

## Height difference above which models count as being at "different elevation"
## (GF p.11: short terrain up to 1" tall is not elevation; anything taller is).
## Each node's "drag_lift" meta (set by ObjectManager while the model is being
## dragged, default 0.0) is subtracted before comparing, so a drag pickup is
## never mistaken for standing on elevated terrain.
const ELEVATION_THRESHOLD := 0.0254  # 1 inch (GF p.11)

## Inches to meters conversion
const INCHES_TO_METERS := 0.0254


# ===== Issue Types =====

enum IssueType {
	ISOLATED,           # Model has no neighbor within coherency
	CHAIN_TOO_LONG,     # Unit spread exceeds max chain distance
}


# ===== Check Result =====

class CoherencyResult:
	var valid: bool = true
	var issues: Array = []  # Array of issue dictionaries
	var links: Array = []   # [i, j] index pairs (into get_alive_models_with_attached) the core reads as linked

	func add_issue(type: IssueType, model: ModelInstance, message: String, extra: Dictionary = {}) -> void:
		var issue = {
			"type": type,
			"model": model,
			"message": message
		}
		issue.merge(extra)
		issues.append(issue)
		valid = false


# ===== Main Check Method =====

static var _core: Object = null

## The unit's coherency as the rules core judges it (`NmlCore.unit_coherency`, nml_core::coherency::unit_report): GF/AoF
## v3.6.0 p.11, one uninterrupted chain of 1" links and every model within 9" (a skirmish unit: its rules book's chain,
## `RulesRegistry.book_chain_in`) of all others; p.12, 3" links between models at a different elevation (heights more
## than 1" apart). The isolated models are those outside the largest link group (on a tie, the group holding the first
## model). Joined Heroes count as models of the unit. This packs the bases and words the answer; it decides nothing.
static func check_unit_coherency(game_unit: GameUnit, is_skirmish: bool = false) -> CoherencyResult:
	var result = CoherencyResult.new()
	var models = game_unit.get_alive_models_with_attached()
	if models.size() <= 1:
		return result
	var bases: Array = []
	var lost: Array = []   # alive models whose node is gone: INF from everything, as the old table read them
	for m in models:
		if SeparationChecker.shape_for_model(m) == null:
			lost.append(bases.size())
		bases.append(_base_row(m, bases.size()))
	var max_chain := RulesRegistry.book_chain_in(game_unit) if is_skirmish else MAX_CHAIN_DISTANCE_INCHES
	if _core == null:
		_core = ClassDB.instantiate("NmlCore")
	var q := {"bases": bases, "max_chain_in": max_chain, "slack_in": 0.0}
	var rep: Dictionary = _core.call("unit_coherency", JSON.stringify(q, "", false, true))
	result.links = rep.get("links", [])
	for row in rep.get("isolated", []):
		var model: ModelInstance = models[int(row[0])]
		var far: bool = lost.has(int(row[0])) or lost.has(int(row[1]))   # a node-less model has no nearest (INF)
		var nearest: ModelInstance = models[int(row[1])] if int(row[1]) >= 0 and not far else null
		var dist: float = float(row[2]) if nearest else INF
		var who := ("Hero %s" % model.unit.get_name()) if (model.unit and model.unit != game_unit) else ("Model %d" % (model.model_index + 1))
		result.add_issue(IssueType.ISOLATED, model, "%s is out of coherency (nearest unit model: %.1f\")" % [who, dist],
			{"nearest_distance": dist, "nearest_model": nearest})
	var spread: Array = rep.get("spread", [])
	if not lost.is_empty():   # the old spread: the first pair holding a node-less model, INF apart
		spread = [0, lost[0] if lost[0] > 0 else 1, INF]
	if not spread.is_empty():
		result.add_issue(IssueType.CHAIN_TOO_LONG, null, "Unit spread exceeds %.0f\" (%.1f\")" % [max_chain, float(spread[2])],
			{"chain_distance": float(spread[2]), "max_allowed": max_chain, "model_a": models[int(spread[0])],
			"model_b": models[int(spread[1])]})
	return result


# ===== Measuring helpers (the casualty what-if table and the visualiser's lines) =====

## Calculates distance between two models in inches (edge-to-edge, not center-to-center).
## For oval bases, calculates actual edge distance in the direction between models.
static func _distance_between_models(model_a: ModelInstance, model_b: ModelInstance) -> float:
	if not model_a.node or not model_b.node:
		return INF
	if not is_instance_valid(model_a.node) or not is_instance_valid(model_b.node):
		return INF

	var pos_a = model_a.node.global_position
	var pos_b = model_b.node.global_position

	# 2D positions (ignore Y)
	var pos_a_2d = Vector2(pos_a.x, pos_a.z)
	var pos_b_2d = Vector2(pos_b.x, pos_b.z)
	var dist_2d = pos_a_2d.distance_to(pos_b_2d)

	if dist_2d < 0.001:
		return 0.0  # Models at same position

	# Direction from A to B (normalized)
	var dir = (pos_b_2d - pos_a_2d).normalized()

	# Get edge distance from each model's center in the direction of the other
	var edge_dist_a = _get_edge_distance_in_direction(model_a, dir.x, dir.y)
	var edge_dist_b = _get_edge_distance_in_direction(model_b, -dir.x, -dir.y)

	var edge_to_edge = dist_2d - edge_dist_a - edge_dist_b

	# Ensure non-negative (bases can overlap)
	edge_to_edge = maxf(0.0, edge_to_edge)

	# Convert meters to inches
	return edge_to_edge / INCHES_TO_METERS


## Gets the edge distance from center in a specific direction for a model.
## For oval bases, calculates actual ellipse edge distance.
static func _get_edge_distance_in_direction(model: ModelInstance, dir_x: float, dir_z: float) -> float:
	if not model.unit:
		return 0.016  # Default 32mm diameter

	var game_unit = model.unit as GameUnit
	if not game_unit or not game_unit.unit_properties:
		return 0.016

	var props = game_unit.unit_properties

	# Per-model base: a weapon-team / Tough upgrade enlarges THIS model's base above the unit
	# baseline (never shrinks). Plain models have tough 1 -> scale 1.0 -> identical to before.
	var unit_long: int = int(max(int(props.get("base_width_mm", 32)), int(props.get("base_depth_mm", 32)))) if props.get("base_is_oval", false) else int(props.get("base_size_round", 32))
	var model_tough: int = int(model.properties.get("tough", 1)) if model.properties else 1
	var base_scale: float = float(OPRArmyManager.model_base_long_mm(unit_long, model_tough)) / float(maxi(1, unit_long))

	if props.get("base_is_oval", false):
		# Oval base - calculate actual ellipse edge distance
		var width_mm = props.get("base_width_mm", 32)
		var depth_mm = props.get("base_depth_mm", 32)
		var a = (width_mm / 2.0) * 0.001 * base_scale  # Semi-axis X (width/2) in meters
		var b = (depth_mm / 2.0) * 0.001 * base_scale  # Semi-axis Z (depth/2) in meters

		# Distance to ellipse edge in direction (dir_x, dir_z):
		# r = (a * b) / sqrt(b² * dir_x² + a² * dir_z²)
		var denominator = sqrt(b * b * dir_x * dir_x + a * a * dir_z * dir_z)
		if denominator < 0.0001:
			return (a + b) / 2.0  # Fallback to average
		return (a * b) / denominator
	else:
		# Round base - simple radius
		var base_mm = props.get("base_size_round", 32)
		return (base_mm / 2.0) * 0.001 * base_scale


## Returns the point on a model's base edge facing another world position,
## projected onto the table surface (fixed height). Used to draw measurement
## lines base-edge to base-edge - matching the in-game measurement tool - so the
## visible line equals the base-to-base gap instead of connecting centers.
static func get_ground_edge_point(model: ModelInstance, toward: Vector3, ground_y: float = 0.02) -> Vector3:
	if not model.node or not is_instance_valid(model.node):
		return toward

	var center = model.node.global_position
	var dir := Vector2(toward.x - center.x, toward.z - center.z)
	if dir.length() < 0.001:
		dir = Vector2(1.0, 0.0)
	else:
		dir = dir.normalized()

	var edge = _get_edge_distance_in_direction(model, dir.x, dir.y)
	return Vector3(center.x + dir.x * edge, ground_y, center.z + dir.y * edge)


## Checks if two models are at significantly different heights.
static func _is_elevated_different(model_a: ModelInstance, model_b: ModelInstance) -> bool:
	if not model_a.node or not model_b.node:
		return false

	var lift_a: float = model_a.node.get_meta("drag_lift", 0.0)
	var lift_b: float = model_b.node.get_meta("drag_lift", 0.0)
	var y_a := model_a.node.global_position.y - lift_a
	var y_b := model_b.node.global_position.y - lift_b
	var height_diff = abs(y_a - y_b)
	return height_diff > ELEVATION_THRESHOLD


## One base as the unit_coherency door reads it, from the measuring tool's shape (SeparationChecker.shape_for_model);
## the standing height takes off the "drag_lift" meta a held model carries, so a pickup is never elevation.
static func _base_row(m: ModelInstance, k: int = 0) -> Array:
	var s := SeparationChecker.shape_for_model(m)
	if s == null:
		return [1.0e6 * (k + 1), 1.0e6, 0.0, 0.0, 0.0, 0.0, 0.0]   # no node: its own spot (k), far from everything
	var y := m.node.global_position.y - float(m.node.get_meta("drag_lift", 0.0))
	if s.kind == SeparationChecker.BaseShape.Kind.OVAL:   # [x_m, z_m, y_m, circumscribing r_m, w_mm, d_mm, yaw]
		return [s.center.x, s.center.y, y, Vector2(s.semi_x, s.semi_z).length(), s.semi_x * 2000.0, s.semi_z * 2000.0, s.yaw]
	return [s.center.x, s.center.y, y, s.radius, 0.0, 0.0, 0.0]


# ===== What-if table (casualty removal) =====

## The pairwise links of a FIXED model set, measured ONCE, so a caller can ask "would the unit still be coherent
## without these models?" per candidate without re-measuring (SoloController.chain_casualty_order asks it for every
## body it might remove). Same rule as check_unit_coherency: one connected 1" chain (3" across elevation) and every
## pair within `max_chain`. Distances stay doubles so a model placed exactly on 1.000" reads like the checker reads it.
## `slack` (inches, default 0 = exactly the checker) is added to the 1" / 3" link limit and to `max_chain`: a caller
## deciding what to remove passes MEASURING_SLACK_INCHES so one hair-over link does not make every removal look tearing.
class LinkTable:
	var n := 0
	var valid := true   # false when a pair could not be measured (a node is gone) - callers then skip the what-if
	var _slack := 0.0
	var _gap := PackedFloat64Array()   # n*n edge-to-edge inches
	var _linked := PackedByteArray()   # n*n, 1 = the pair is a coherency link

	func _init(models: Array[ModelInstance], slack: float = 0.0) -> void:
		n = models.size()
		_slack = slack
		_gap.resize(n * n)
		_linked.resize(n * n)
		for i in range(n):
			for j in range(i + 1, n):
				var d := CoherencyChecker._distance_between_models(models[i], models[j])
				if is_inf(d):
					valid = false
				_gap[i * n + j] = d
				_gap[j * n + i] = d
				var limit := CoherencyChecker.COHERENCY_DISTANCE_INCHES
				if CoherencyChecker._is_elevated_different(models[i], models[j]):
					limit = CoherencyChecker.ELEVATED_COHERENCY_INCHES
				var linked := 1 if d <= limit + slack else 0
				_linked[i * n + j] = linked
				_linked[j * n + i] = linked

	## True when the models NOT in `gone` ({table index: true}) still form one chain within `max_chain` of each other.
	func coherent_without(gone: Dictionary, max_chain: float) -> bool:
		var alive: Array[int] = []
		for i in range(n):
			if not gone.has(i):
				alive.append(i)
		if alive.size() <= 1:
			return true
		var seen := {alive[0]: true}
		var queue: Array[int] = [alive[0]]
		while not queue.is_empty():
			var cur: int = queue.pop_back()
			for other in alive:
				if not seen.has(other) and _linked[cur * n + other] == 1:
					seen[other] = true
					queue.append(other)
		if seen.size() < alive.size():
			return false
		for a in range(alive.size()):
			for b in range(a + 1, alive.size()):
				if _gap[alive[a] * n + alive[b]] > max_chain + _slack:
					return false
		return true
