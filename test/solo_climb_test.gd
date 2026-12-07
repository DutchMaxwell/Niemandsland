extends GdUnitTestSuite
## Heights B2 step 17 — the AI climbs a container up to 3" tall (GF p.11) through the rules core move door:
## the container edge becomes a climbable ledge from EPOCH_73_V36, the climb is movement spent, and the model
## settles on the roof surface.

const EDGE_X_M := 3.0 * 0.0254          # a container edge on a 3" grid boundary ahead of the model
const ROOF_M := 2.5 * 0.0254

var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch   # statics leak across gdUnit tests — restored in after_test
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_74_CLIMB_COST


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


func _setup(container_ground: bool) -> Array:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "climber"
	unit.unit_properties = {"player_id": 2, "name": "Climber", "quality": 4, "defense": 4, "base_size_round": 25,
		"special_rules": []}
	var model := ModelInstance.new()
	model.unit = unit
	model.is_alive = true
	model.properties = {"tough": 1}
	model.node = auto_free(Node3D.new())
	add_child(model.node)
	model.node.global_position = Vector3.ZERO
	unit.models.append(model)
	army.game_units = {unit.unit_id: unit}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var a := Vector2(EDGE_X_M, -0.5)
	var b := Vector2(EDGE_X_M, 0.5)
	solo.walls_provider = func() -> Array: return [[a, b]]
	if container_ground:
		solo.terrain_type_at = func(p: Vector3) -> int:
			return int(TerrainRules.TerrainType.CONTAINER) if p.x > EDGE_X_M and p.x < EDGE_X_M + 6.0 * 0.0254 \
				and absf(p.z) < 0.5 else int(TerrainRules.TerrainType.NONE)
		solo.surface_y_provider = func(p: Vector2) -> float: return ROOF_M if p.x > EDGE_X_M else 0.0
	return [solo, unit, model]


func test_ai_advance_climbs_a_ledge_pays_it_and_settles_on_the_roof() -> void:
	var s := _setup(true)
	var solo: SoloController = s[0]
	solo._move_toward(s[1], Vector3(1.0, 0, 0), 6.0, false)
	var node: Node3D = (s[2] as ModelInstance).node
	assert_float(node.global_position.x / 0.0254).is_equal_approx(3.5, 0.15)   # 3.0" + 0.5" after the 2.5" climb
	assert_float(node.global_position.y).is_equal_approx(ROOF_M, 0.0001)
	assert_float(solo.last_move_climb_in).is_equal_approx(2.5, 0.01)


func test_without_container_ground_the_edge_stays_a_wall() -> void:
	var s := _setup(false)
	var solo: SoloController = s[0]
	solo._move_toward(s[1], Vector3(6.0 * 0.0254, 0, 0), 6.0, false)
	var node: Node3D = (s[2] as ModelInstance).node
	assert_float(node.global_position.x).is_less(EDGE_X_M)


func test_below_epoch_73_the_container_edge_stays_a_wall() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var s := _setup(true)
	var solo: SoloController = s[0]
	solo._move_toward(s[1], Vector3(6.0 * 0.0254, 0, 0), 6.0, false)
	var node: Node3D = (s[2] as ModelInstance).node
	assert_float(node.global_position.x).is_less(EDGE_X_M)


# --- F3: a multi-model Rush over one closed container may not climb for free ---------------------------
# A 6"x3" container (2.5" tall) aligned to two 3" board cells (`x in [-3", 3"]`, `z in [0", 3"]`). The climb is
# movement spent (GF p.11), so after the core move door every model's published route must cost at most the 8"
# band as ground distance + climb paid.

const IN_M := 0.0254
const RUSH_IN := 8.0


func _box_edges_m() -> Array:
	var c := [Vector2(-3, 0), Vector2(3, 0), Vector2(3, 3), Vector2(-3, 3)]
	var out: Array = []
	for i in range(4):
		out.append([(c[i] as Vector2) * IN_M, (c[(i + 1) % 4] as Vector2) * IN_M])
	return out


func _trail_climb_in(path: Array, ledges: Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		var p: Vector3 = path[i - 1]
		var q: Vector3 = path[i]
		for l in ledges:
			if Geom2D.segments_cross(Vector2(p.x, p.z), Vector2(q.x, q.z), l["a"], l["b"]):
				total += float(l["dy_in"])
	return total


## Move a unit of n models (a 5-wide grid, 1.6" pitch, from `origin_in`) toward `goal_in` on an 8" Rush;
## returns [solo, ledges] after the move.
func _rush_over_box(n: int, origin_in: Vector2, goal_in: Vector2) -> Array:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "rusher"
	unit.unit_properties = {"player_id": 2, "name": "Rusher", "quality": 4, "defense": 4, "base_size_round": 25,
		"special_rules": []}
	for i in range(n):
		var p: Vector2 = origin_in + Vector2(float(i % 5) * 1.6, floorf(float(i) / 5.0) * 1.6)
		var model := ModelInstance.new()
		model.unit = unit
		model.is_alive = true
		model.properties = {"tough": 1}
		model.node = auto_free(Node3D.new())
		add_child(model.node)
		model.node.global_position = Vector3(p.x * IN_M, 0, p.y * IN_M)
		unit.models.append(model)
	army.game_units = {unit.unit_id: unit}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var box := _box_edges_m()
	var ledges: Array = []
	for w in box:
		ledges.append({"a": w[0], "b": w[1], "dy_in": 2.5})
	solo.walls_provider = func() -> Array: return box
	solo.terrain_type_at = func(p: Vector3) -> int:
		return int(TerrainRules.TerrainType.CONTAINER) if absf(p.x) < 3.0 * IN_M and p.z > 0.0 and p.z < 3.0 * IN_M \
			else int(TerrainRules.TerrainType.NONE)
	solo.surface_y_provider = func(p: Vector2) -> float:
		return ROOF_M if absf(p.x) < 3.0 * IN_M and p.y > 0.0 and p.y < 3.0 * IN_M else 0.0
	solo._move_toward(unit, Vector3(goal_in.x * IN_M, 0, goal_in.y * IN_M), RUSH_IN, false)
	return [solo, ledges]


## [worst flat + climb over all published routes, summed climb of all routes, nearest route end to the
## container in inches (0 = on or over it)].
func _worst_cost_in(solo: SoloController, ledges: Array) -> Array:
	var worst := 0.0
	var climbed := 0.0
	var nearest := INF
	for e in solo.last_move_paths:
		var path: Array = e["path"]
		var climb := _trail_climb_in(path, ledges)
		climbed += climb
		worst = maxf(worst, Geom2D.polyline_length(path) / IN_M + climb)
		var end := (path.back() as Vector3) / IN_M
		nearest = minf(nearest, Vector2(maxf(absf(end.x) - 3.0, 0.0), maxf(absf(end.z - 1.5) - 1.5, 0.0)).length())
	return [worst, climbed, nearest]


## Three unit shapes and approaches that each sent a model over a ledge it had no movement left for (shifted +1.5" in z
## with the 3"-grid-aligned container).
const OVER_THE_BOX := [[5, Vector2(-2.88, -6.05), Vector2(2.51, 4.10)],
	[5, Vector2(-4.61, -3.19), Vector2(2.12, 2.29)],
	[3, Vector2(2.98, 6.27), Vector2(0.92, -0.54)]]


func test_at_epoch_74_multi_model_rush_over_a_container_pays_every_climb_within_the_band() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_74_CLIMB_COST
	for c in OVER_THE_BOX:
		var r := _rush_over_box(int(c[0]), c[1], c[2])
		assert_dict((r[0] as SoloController).core_move_holds).is_empty()
		var cost := _worst_cost_in(r[0], r[1])
		# The scenario must still press the unit against the container (a model on it, or at its edge).
		assert_float(cost[2]).override_failure_message("case %s: the unit ended %.2f\" from the container — the scenario lost its ledge"
			% [str(c), cost[2]]).is_less_equal(1.0)
		assert_float(cost[0]).override_failure_message("case %s: a model spent %.2f\" (ground + climb) of an 8\" Rush"
			% [str(c), cost[0]]).is_less_equal(RUSH_IN + 0.02)


## The old leg (D-PAR1): at EPOCH_73_V36 the flat trims after the priced walk broke legality on the box rush, so
## the live move door holds the unit (`core_move_holds` non-empty) whereas EPOCH_74_CLIMB_COST lands every case legally.
func test_at_epoch_73_the_trims_after_the_walk_stay_flat() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var holds := 0
	for c in OVER_THE_BOX:
		var r := _rush_over_box(int(c[0]), c[1], c[2])
		holds += (r[0] as SoloController).core_move_holds.size()
	assert_int(holds).override_failure_message("at epoch 73 every case landed cleanly: the epoch-74 climb-cost gate leaked below 74") \
		.is_greater(0)


func test_control_rush_beside_the_container_climbs_nothing_and_keeps_the_full_band() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_74_CLIMB_COST
	var r := _rush_over_box(5, Vector2(-14.0, 6.0), Vector2(4.0, 6.0))
	var cost := _worst_cost_in(r[0], r[1])
	assert_float(cost[1]).is_equal(0.0)
	assert_float(cost[0]).is_equal_approx(RUSH_IN, 0.02)
