extends RefCounted
## TEST ONLY: the table's casualty what-if table (CoherencyChecker.LinkTable, deleted when the casualty order moved to the
## core) frozen word for word, so the door tests can hold the core to the law it replaced. Pairwise 1" links (3" across a
## height step over 1"), edge to edge on the axis-aligned ellipse, measured once; `slack` is added to every limit.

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
			var d := _distance_between_models(models[i], models[j])
			if is_inf(d):
				valid = false
			_gap[i * n + j] = d
			_gap[j * n + i] = d
			var limit := CoherencyChecker.COHERENCY_DISTANCE_INCHES
			if _is_elevated_different(models[i], models[j]):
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
	var edge_dist_a = CoherencyChecker._get_edge_distance_in_direction(model_a, dir.x, dir.y)
	var edge_dist_b = CoherencyChecker._get_edge_distance_in_direction(model_b, -dir.x, -dir.y)

	var edge_to_edge = dist_2d - edge_dist_a - edge_dist_b

	# Ensure non-negative (bases can overlap)
	edge_to_edge = maxf(0.0, edge_to_edge)

	# Convert meters to inches
	return edge_to_edge / CoherencyChecker.INCHES_TO_METERS


static func _is_elevated_different(model_a: ModelInstance, model_b: ModelInstance) -> bool:
	if not model_a.node or not model_b.node:
		return false

	var lift_a: float = model_a.node.get_meta("drag_lift", 0.0)
	var lift_b: float = model_b.node.get_meta("drag_lift", 0.0)
	var y_a := model_a.node.global_position.y - lift_a
	var y_b := model_b.node.global_position.y - lift_b
	var height_diff = abs(y_a - y_b)
	return height_diff > CoherencyChecker.ELEVATION_THRESHOLD
