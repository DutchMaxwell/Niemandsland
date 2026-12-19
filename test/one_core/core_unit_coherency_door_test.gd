extends GdUnitTestSuite
## CoherencyChecker.check_unit_coherency asks the rules core (`NmlCore.unit_coherency`). GF/AoF v3.6.0 p.11: one
## uninterrupted chain of 1" links, every model within 9" of all others; p.12: 3" between models at a different elevation.
## The parity sweep holds the door to the table law it replaced (the old BFS over the LinkTable's own measure); the
## turned oval is the one deliberate change: the core measures a base as it stands, like the measuring tool.

const INCH := 0.0254
const FrozenLinkTable := preload("res://test/one_core/frozen_link_table.gd")
## The core's `EPOCH_162_ELEVATION_COHERENCY` (acts.rs).
const ELEVATION_EPOCH := 162


func _model_at(unit: GameUnit, index: int, pos: Vector3, yaw := 0.0) -> ModelInstance:
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.global_position = pos
	node.rotation.y = yaw
	var model := ModelInstance.new()
	model.model_index = index
	model.is_alive = true
	model.node = node
	model.unit = unit
	return model


func _unit(props: Dictionary, positions: Array, yaw := 0.0) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_properties = props
	for i in range(positions.size()):
		unit.models.append(_model_at(unit, i, positions[i], yaw))
	return unit


func _isolated_indices(result) -> Array:
	var out: Array = []
	for issue in result.issues:
		if issue.type == CoherencyChecker.IssueType.ISOLATED:
			out.append((issue.model as ModelInstance).model_index)
	out.sort()
	return out


## The table law the door replaced, frozen: BFS over the 1" / 3" links (pop_back, discovery order), the first-found
## largest group is the chain, every model outside it is isolated.
func _frozen_isolated(table: FrozenLinkTable) -> Array:
	var seen := {}
	var best: Array = []
	for start in range(table.n):
		if seen.has(start):
			continue
		var comp: Array = []
		var queue: Array = [start]
		seen[start] = true
		while not queue.is_empty():
			var cur: int = queue.pop_back()
			comp.append(cur)
			for other in range(table.n):
				if not seen.has(other) and table._linked[cur * table.n + other] == 1:
					seen[other] = true
					queue.append(other)
		if comp.size() > best.size():
			best = comp
	var out: Array = []
	for i in range(table.n):
		if not best.has(i):
			out.append(i)
	return out


func test_the_checker_hands_over_the_cores_linked_pairs() -> void:
	var unit := _unit({"base_size_round": 0, "base_is_oval": false},
		[Vector3.ZERO, Vector3(0.9 * INCH, 0, 0), Vector3(1.8 * INCH, 0, 0), Vector3(5.0 * INCH, 0, 0)])
	var result := CoherencyChecker.check_unit_coherency(unit)
	assert_array(result.links).is_equal([[0, 1], [1, 2]])
	assert_array(_isolated_indices(result)).is_equal([3])


func test_a_turned_oval_base_is_measured_as_it_stands() -> void:
	# 35 x 60 mm ovals turned a quarter: their 60 mm axis lies along the line between them. Centres 60 mm + 0.8" apart:
	# 0.8" edge to edge as they stand (linked), 1.78" if the turn were ignored (the old table reading).
	var props := {"base_is_oval": true, "base_width_mm": 35, "base_depth_mm": 60}
	var unit := _unit(props, [Vector3.ZERO, Vector3(0.060 + 0.8 * INCH, 0, 0)], PI / 2.0)
	var models := unit.get_alive_models_with_attached()
	var tool_gap := SeparationChecker.edge_distance(SeparationChecker.shape_for_model(models[0]),
		SeparationChecker.shape_for_model(models[1]))
	assert_float(tool_gap).is_equal_approx(0.8, 0.01)
	var result := CoherencyChecker.check_unit_coherency(unit)
	assert_bool(result.valid).override_failure_message("the measuring tool reads 0.8 in: linked").is_true()
	assert_array(result.links).is_equal([[0, 1]])


func test_parity_sweep_against_the_frozen_table_law() -> void:
	# Round 32 mm bases (no turn, so the old measure and the core's agree), 2-6 models in a 6 in box, some 2 in up.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4402
	var props := {"base_size_round": 32, "base_is_oval": false}
	var tested := 0
	var torn := 0
	for _k in range(300):
		var positions: Array = []
		for _i in range(rng.randi_range(2, 6)):
			var y := 2.0 * INCH if rng.randf() < 0.3 else 0.0
			positions.append(Vector3(rng.randf_range(0.0, 6.0) * INCH, y, rng.randf_range(0.0, 6.0) * INCH))
		var unit := _unit(props, positions)
		var models := unit.get_alive_models_with_attached()
		var table := FrozenLinkTable.new(models)
		var result := CoherencyChecker.check_unit_coherency(unit)
		assert_bool(result.valid).override_failure_message("case %d %s" % [_k, str(positions)]) \
			.is_equal(table.coherent_without({}, 9.0))
		assert_array(_isolated_indices(result)).override_failure_message("case %d %s" % [_k, str(positions)]) \
			.is_equal(_frozen_isolated(table))
		tested += 1
		torn += 0 if result.valid else 1
	# the sweep must reach both verdicts, or it proves nothing
	assert_int(torn).is_greater(30)
	assert_int(tested - torn).is_greater(30)


func test_node_less_models_stay_isolated_as_the_old_guard_read_them() -> void:
	# A model whose node is gone (mid-teardown, main.gd handles the state) measured INF from everything on the old table:
	# isolated with no nearest model, and the spread reads INF from the first pair that holds one. Two of them must not
	# link to each other.
	var props := {"base_size_round": 32, "base_is_oval": false}
	var both := _unit(props, [Vector3.ZERO, Vector3(5.0 * INCH, 0, 0)])
	both.models[0].node = null
	both.models[1].node = null
	var result := CoherencyChecker.check_unit_coherency(both)
	assert_bool(result.valid).override_failure_message("two node-less models are not a chain").is_false()
	assert_array(_isolated_indices(result)).is_equal([1])
	var mixed := _unit(props, [Vector3.ZERO, Vector3(0.5 * INCH, 0, 0), Vector3(1.0 * INCH, 0, 0), Vector3(1.5 * INCH, 0, 0)])
	mixed.models[2].node = null
	mixed.models[3].node = null
	result = CoherencyChecker.check_unit_coherency(mixed)
	assert_array(_isolated_indices(result)).is_equal([2, 3])
	for issue in result.issues:
		if issue.type == CoherencyChecker.IssueType.ISOLATED:
			assert_object(issue.nearest_model).is_null()
			assert_bool(is_inf(float(issue.nearest_distance))).is_true()
		else:
			assert_bool(is_inf(float(issue.chain_distance))).is_true()
			assert_array([issue.model_a, issue.model_b]).is_equal([mixed.models[0], mixed.models[2]])


## The activation's Regroup door (`NmlCore.regroup_required`) on the checker's own base rows. GF/AoF v3.6.0 p.12: two
## models 2" apart edge to edge, one standing 2" up on a ruin floor, are coherent from the elevation epoch; below it the
## moving chain is judged in the table plane and the unit must Regroup. A 1" step is the same elevation.
func test_the_regroup_door_reads_the_elevation_link_from_its_epoch() -> void:
	var props := {"base_size_round": 0, "base_is_oval": false}
	var rows := func(gap_in: float, up_in: float) -> String:
		var bases := []
		for model in _unit(props, [Vector3.ZERO, Vector3(gap_in * INCH, up_in * INCH, 0)]).models:
			bases.append(CoherencyChecker._base_row(model))
		return JSON.stringify({"bases": bases}, "", false, true)
	var core: Object = CoreActivation.rules_core()
	assert_bool(core.regroup_required(rows.call(2.0, 2.0), "gf", ELEVATION_EPOCH - 1, false)) \
		.override_failure_message("below the epoch: the flat 1 in link").is_true()
	assert_bool(core.regroup_required(rows.call(2.0, 2.0), "gf", ELEVATION_EPOCH, false)) \
		.override_failure_message("from the epoch: 3 in across elevation").is_false()
	assert_bool(core.regroup_required(rows.call(2.0, 2.0), "gf", AiActRecorder.rules_epoch, false)) \
		.override_failure_message("live epoch (%d) must use 3 in across elevation" % AiActRecorder.rules_epoch).is_false()
	assert_bool(core.regroup_required(rows.call(2.0, 1.0), "gf", ELEVATION_EPOCH, false)) \
		.override_failure_message("a 1 in step is the same elevation").is_true()
