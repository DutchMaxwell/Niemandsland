extends GdUnitTestSuite
## SoloController.chain_casualty_order asks the rules core (`NmlCore.casualty_chain_order`, casualty::chain_order_over,
## the pick the AI's own wound landing already uses): the defender removes casualties keeping the unit's chain (GF/AoF
## v3.6.0 p.11 coherency), a wounded Tough body is finished first. The parity sweep holds the door to the table pick it
## replaced (the old greedy pick over the LinkTable, frozen in frozen_link_table.gd) over round and oval bases, turned
## ovals (both read the axis-aligned ellipse), height steps, Tough bases, wounded bodies, joined heroes and pick counts.

const INCH := 0.0254
const FrozenLinkTable := preload("res://test/one_core/frozen_link_table.gd")


func _model(u: GameUnit, i: int, pos: Vector3, yaw := 0.0) -> ModelInstance:
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	m.model_index = i
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	n.global_position = pos
	n.rotation.y = yaw
	m.node = n
	return m


## `count` models in a random walk: each one 0.2-1.3" (plus its base) from an earlier one, a quarter of them 2" up,
## a random turn, a rare Flamer now and then; a Tough(3) unit has bigger bases and sometimes one wounded body.
func _unit(rng: RandomNumberGenerator, props: Dictionary, count: int, near := Vector3.INF) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "ccd_%d" % rng.randi()
	u.unit_properties = props.duplicate()
	u.unit_properties["player_id"] = 1
	var long_in := float(maxi(int(props.get("base_width_mm", 0)), int(props.get("base_size_round", 32)))) / 25.4
	var tough := 3 if rng.randf() < 0.25 else 1
	for i in range(count):
		var at := Vector3.ZERO if near == Vector3.INF else near
		if i > 0 or near != Vector3.INF:
			var from := at if i == 0 else u.models[rng.randi_range(0, i - 1)].node.global_position
			var step := Vector2.from_angle(rng.randf() * TAU) * (long_in * 1.3 + rng.randf_range(0.2, 1.3)) * INCH
			at = Vector3(from.x + step.x, 0.0, from.z + step.y)
		at.y = 2.0 * INCH if rng.randf() < 0.25 else 0.0
		var m := _model(u, i, at, rng.randf() * TAU)
		m.properties["weapons"] = [{"name": "Flamer"}] if rng.randf() < 0.2 else [{"name": "Rifle"}]
		m.properties["tough"] = tough
		m.wounds_max = tough
		m.wounds_current = tough
		u.models.append(m)
	if tough > 1 and rng.randf() < 0.5:
		u.models[rng.randi_range(0, count - 1)].wounds_current = rng.randi_range(1, tough - 1)
	return u


## The old table pick, frozen: the value order, then per pick the first body whose removal keeps the group coherent
## (a wounded Tough lead goes regardless); the tail keeps the value order.
func _frozen_chain_order(unit: GameUnit, max_picks: int) -> Array:
	var order: Array = SoloController.casualty_order(unit)
	if order.size() <= 2:
		return order
	var host: GameUnit = unit
	if unit.get_attached_to() is GameUnit:
		host = unit.get_attached_to() as GameUnit
	var group: Array[ModelInstance] = host.get_alive_models_with_attached()
	var table := FrozenLinkTable.new(group, CoherencyChecker.MEASURING_SLACK_INCHES)
	if not table.valid:
		return order
	var max_chain: float = RulesRegistry.book_chain_in(host)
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


func test_the_door_keeps_the_bridge_of_a_chain() -> void:
	# Three round 1" bases 0.9" apart edge to edge; the value order would take the middle body, the bridge.
	var q := {"bases": [[0.0, 0.0, 0.0, 0.5 * INCH, 0, 0], [1.9 * INCH, 0.0, 0.0, 0.5 * INCH, 0, 0],
		[3.8 * INCH, 0.0, 0.0, 0.5 * INCH, 0, 0]], "order": [1, 0, 2], "forced": [], "max_chain_in": 9.0, "max_picks": -1}
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("casualty_chain_order")).is_true()
	assert_array(Array(core.call("casualty_chain_order", JSON.stringify(q)))).is_equal([0, 1, 2])
	q["forced"] = [1]
	assert_array(Array(core.call("casualty_chain_order", JSON.stringify(q)))).is_equal([1, 0, 2])


func test_a_gone_node_keeps_the_value_order() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var u := _unit(rng, {"base_size_round": 32, "base_is_oval": false}, 5)
	u.models[3].node = null
	assert_array(SoloController.chain_casualty_order(u)).is_equal(SoloController.casualty_order(u))


func test_parity_sweep_against_the_frozen_table_pick() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4423
	var kinds: Array = [{"base_size_round": 25, "base_is_oval": false}, {"base_size_round": 32, "base_is_oval": false},
		{"base_is_oval": true, "base_width_mm": 35, "base_depth_mm": 60}, {"base_is_oval": true, "base_width_mm": 60, "base_depth_mm": 35}]
	var checked := 0
	var moved := 0
	for k in range(250):
		var host := _unit(rng, kinds[rng.randi_range(0, 3)], rng.randi_range(3, 8))
		var units: Array = [host]
		if rng.randf() < 0.3:
			var hero := _unit(rng, {"base_size_round": 40, "base_is_oval": false}, 1,
				host.models[rng.randi_range(0, host.models.size() - 1)].node.global_position)
			hero.unit_properties["attached_to"] = host
			host.unit_properties["attached_heroes"] = [hero]
			units.append(hero)
		for u in units:
			for picks in [-1, 1, 2]:
				var want := _frozen_chain_order(u, picks)
				assert_array(SoloController.chain_casualty_order(u, picks)) \
					.override_failure_message("case %d picks %d" % [k, picks]).is_equal(want)
				checked += 1
				moved += 0 if want == SoloController.casualty_order(u) else 1
	# the chain must move the value order often, or the sweep proves nothing
	assert_int(checked).is_greater(800)
	assert_int(moved).is_greater(100)
