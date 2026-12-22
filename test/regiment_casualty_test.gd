extends GdUnitTestSuite
## Regiment casualties: collect_members skips the dead, reform_from_unit closes the
## rear rank on a kill and re-opens it on a revive. Pure node math, no network.

const CELL := 0.025
const APPROX := Vector3(0.0001, 0.0001, 0.0001)


func _fps(n: int) -> Array:
	var a: Array = []
	for i in range(n):
		a.append(Vector2(CELL, CELL))
	return a


func _game_unit(n: int) -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_id = "test_regiment"
	gu.unit_properties = {"base_width_mm": 25, "base_depth_mm": 25, "regiment_mode": true}
	for i in range(n):
		var mi := ModelInstance.new()
		var node := Node3D.new()
		add_child(node)
		auto_free(node)
		mi.node = node
		mi.is_alive = true
		mi.unit = gu
		gu.models.append(mi)
	return gu


func _tray() -> RegimentTray:
	var t := RegimentTray.new()
	add_child(t)
	return auto_free(t)


func test_collect_members_skips_dead() -> void:
	var gu := _game_unit(10)
	gu.models[9].is_alive = false
	var m := RegimentTray.collect_members(gu)
	assert_int(m.nodes.size()).is_equal(9)
	assert_int(m.footprints.size()).is_equal(9)


func test_reform_from_unit_closes_rank_on_casualty() -> void:
	var gu := _game_unit(10)
	var tray := _tray()
	var m0 := RegimentTray.collect_members(gu)
	tray.form(m0.nodes, m0.footprints, 5)
	gu.models[8].is_alive = false
	gu.models[9].is_alive = false
	tray.reform_from_unit(gu)

	var alive: Array = gu.get_alive_models()
	assert_int(alive.size()).is_equal(8)
	var offs := RegimentFormation.local_offsets(_fps(8), 5, 10)
	assert_vector((alive[7].node as Node3D).position).is_equal_approx(offs[7], APPROX)
	assert_vector((alive[7].node as Node3D).position).is_equal_approx(
		Vector3(CELL, 0.0, -CELL / 2.0), APPROX
	)


func test_revive_reopens_rank() -> void:
	var gu := _game_unit(10)
	var tray := _tray()
	var m0 := RegimentTray.collect_members(gu)
	tray.form(m0.nodes, m0.footprints, 5)
	gu.models[9].is_alive = false
	tray.reform_from_unit(gu)
	assert_int(gu.get_alive_models().size()).is_equal(9)

	gu.models[9].is_alive = true
	tray.reform_from_unit(gu)
	assert_int(gu.get_alive_models().size()).is_equal(10)
	var offs := RegimentFormation.local_offsets(_fps(10), 5)
	assert_vector((gu.models[9].node as Node3D).position).is_equal_approx(offs[9], APPROX)


func _reformed_10(alive: int) -> Array:
	var gu := _game_unit(10)
	var tray := _tray()
	var m0 := RegimentTray.collect_members(gu)
	tray.form(m0.nodes, m0.footprints, 5)
	for i in range(alive, 10):
		gu.models[i].is_alive = false
	tray.reform_from_unit(gu)
	var positions: Array = []
	for m in gu.get_alive_models():
		positions.append((m.node as Node3D).position)
	return positions


func test_short_last_rank_after_casualties_keeps_rg_01c_and_front_z() -> void:
	var cases := [
		{"alive": 8, "last_x": [-CELL, 0.0, CELL]},
		{"alive": 7, "last_x": [0.0, CELL]},
		{"alive": 3, "last_x": [-CELL, 0.0, CELL]},
	]
	for c in cases:
		var alive := int(c["alive"])
		var pos := _reformed_10(alive)
		assert_int(pos.size()).is_equal(alive)
		assert_float((pos[0] as Vector3).z).is_equal_approx(CELL / 2.0, 0.0001)
		var last_x: Array = c["last_x"]
		var first := 0 if alive <= 5 else 5
		for i in range(last_x.size()):
			assert_float((pos[first + i] as Vector3).x).is_equal_approx(float(last_x[i]), 0.0001)
		if alive > 5:
			assert_float((pos[5] as Vector3).z).is_equal_approx(-CELL / 2.0, 0.0001)
	var five := _reformed_10(5)
	for i in range(5):
		assert_float((five[i] as Vector3).x).is_equal_approx(float(i - 2) * CELL, 0.0001)
		assert_float((five[i] as Vector3).z).is_equal_approx(CELL / 2.0, 0.0001)


func test_casualties_keep_the_front_rank_fixed() -> void:
	var gu := _game_unit(10)
	var tray := _tray()
	var m0 := RegimentTray.collect_members(gu)
	tray.form(m0.nodes, m0.footprints, 5)
	var front_before: Array = []
	for i in range(5):
		front_before.append((gu.models[i].node as Node3D).position)
	for i in range(5, 10):
		gu.models[i].is_alive = false
	tray.reform_from_unit(gu)

	var alive: Array = gu.get_alive_models()
	assert_int(alive.size()).is_equal(5)
	var offs := RegimentFormation.local_offsets(_fps(5), 5, 10)
	assert_float(offs[0].z).is_equal_approx(CELL / 2.0, 0.0001)
	for i in range(5):
		assert_vector((alive[i].node as Node3D).position).is_equal_approx(front_before[i], APPROX)
		assert_vector((alive[i].node as Node3D).position).is_equal_approx(offs[i], APPROX)
