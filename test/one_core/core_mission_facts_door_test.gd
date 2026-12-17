extends GdUnitTestSuite
## Mission rule facts door tests: game length (`NmlCore.final_round`, `NmlCore.rounds_left`) and
## carried-marker drop placement (`NmlCore.drop_point` via `CoreActivation.drop_point`).
## Rulebook: GF/AoF Core Rules v3.6.1 p.1 (4 rounds); GF/AoF Advanced Rulebook v3.6.0 pp.24-26
## (4/6-round missions, carried marker dropped within 1" or 6").

var _stage: Node3D
var _sc: SoloController
var _real_core: Object


class MissionFactsProbe extends NmlCore:
	var final_calls: Array = []
	var rounds_left_calls: Array = []
	var drop_calls: Array = []
	var planted_final := false
	var planted_rounds_left := 7
	var planted_drop := Vector3(1.25, 0.05, -0.75)

	@warning_ignore("native_method_override")
	func final_round(round_no: int, rounds_total: int) -> bool:
		final_calls.append([round_no, rounds_total])
		return planted_final

	@warning_ignore("native_method_override")
	func rounds_left(round_no: int, rounds_total: int) -> int:
		rounds_left_calls.append([round_no, rounds_total])
		return planted_rounds_left

	@warning_ignore("native_method_override")
	func drop_point(centre: Vector3, radius_m: float, enemies_xz: PackedFloat64Array, drop_in: float) -> Vector3:
		drop_calls.append({
			"centre": centre,
			"radius_m": radius_m,
			"enemies_xz": enemies_xz.duplicate(),
			"drop_in": drop_in,
		})
		return planted_drop


func before_test() -> void:
	_real_core = AiEv.core
	_stage = auto_free(Node3D.new())
	add_child(_stage)
	_sc = auto_free(SoloController.new())
	add_child(_sc)


func after_test() -> void:
	AiEv.core = _real_core


func _unit_at(positions: Array, alive_flags: Array = [], base_mm := 32) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"base_size_round": base_mm}
	for i in range(positions.size()):
		var n := Node3D.new()
		_stage.add_child(n)
		n.global_position = positions[i]
		var m := ModelInstance.new()
		m.node = n
		m.is_alive = bool(alive_flags[i]) if i < alive_flags.size() else true
		u.models.append(m)
	return u


func test_is_final_round_asks_the_rules_core_and_guards_sandbox() -> void:
	var probe := MissionFactsProbe.new()
	AiEv.core = probe

	# Unconfigured game length (sandbox/tests): stays false without asking the core.
	_sc.game_rounds = 0
	_sc.round_provider = func() -> int: return 4
	assert_bool(_sc._is_final_round()).is_false()
	assert_array(probe.final_calls).is_empty()

	# Planted true on round 2 of 4: caller must take the core's answer.
	_sc.game_rounds = 4
	_sc.round_provider = func() -> int: return 2
	probe.planted_final = true
	assert_bool(_sc._is_final_round()).is_true()
	assert_array(probe.final_calls).is_equal([[2, 4]])

	# Planted false on round 4 of 4: caller must take the core's answer.
	_sc.round_provider = func() -> int: return 4
	probe.planted_final = false
	assert_bool(_sc._is_final_round()).is_false()
	assert_array(probe.final_calls).is_equal([[2, 4], [4, 4]])


func test_rounds_left_asks_the_rules_core_and_guards_sandbox() -> void:
	var probe := MissionFactsProbe.new()
	AiEv.core = probe

	# Sandbox / missing round provider returns the 99 sentinel without calling the core.
	_sc.game_rounds = 0
	_sc.round_provider = func() -> int: return 2
	assert_int(_sc._rounds_left()).is_equal(99)
	_sc.game_rounds = 6
	_sc.round_provider = Callable()
	assert_int(_sc._rounds_left()).is_equal(99)
	assert_array(probe.rounds_left_calls).is_empty()

	# Configured game: caller takes the core's planted count.
	_sc.round_provider = func() -> int: return 2
	probe.planted_rounds_left = 7
	assert_int(_sc._rounds_left()).is_equal(7)
	assert_array(probe.rounds_left_calls).is_equal([[2, 6]])


func test_drop_point_asks_the_rules_core_and_packs_living_opponents() -> void:
	var carrier := _unit_at([Vector3(0.1, 0.05, -0.2)], [false], 32)
	var opponent := _unit_at([Vector3(0.12, 0.0, -0.2), Vector3(0.1, 0.3, 0.8)], [false, true], 32)
	var probe := MissionFactsProbe.new()
	AiEv.core = probe

	# Null / empty carrier returns Vector3.ZERO without asking the core.
	assert_vector(SoloController.drop_point(null, [opponent])).is_equal(Vector3.ZERO)
	assert_array(probe.drop_calls).is_empty()

	# Destroyed carrier still uses model 0; dead opposing model is skipped, only living model is packed.
	var got := SoloController.drop_point(carrier, [opponent], 6.0)
	assert_vector(got).is_equal(probe.planted_drop)
	assert_int(probe.drop_calls.size()).is_equal(1)
	if not probe.drop_calls.is_empty():
		var call_args: Dictionary = probe.drop_calls[0]
		assert_vector(call_args["centre"]).is_equal_approx(Vector3(0.1, 0.05, -0.2), Vector3(0.0001, 0.0001, 0.0001))
		assert_float(float(call_args["radius_m"])).is_equal_approx(
			SoloController.model_base_radius_m(carrier.models[0] as ModelInstance), 0.0001)
		var packed: PackedFloat64Array = call_args["enemies_xz"]
		assert_int(packed.size()).is_equal(2)
		if packed.size() == 2:
			assert_float(packed[0]).is_equal_approx(0.1, 0.0001)
			assert_float(packed[1]).is_equal_approx(0.8, 0.0001)
		assert_float(float(call_args["drop_in"])).is_equal_approx(6.0, 0.0001)


func test_real_core_answers_game_length_and_drop_point() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("final_round")).is_true()
	assert_bool(core.has_method("rounds_left")).is_true()
	assert_bool(core.has_method("drop_point")).is_true()
	if not core.has_method("rounds_left") or not core.has_method("drop_point"):
		return

	# Standard 4-round and Attack & Defend 6-round missions.
	_sc.game_rounds = 4
	_sc.round_provider = func() -> int: return 3
	assert_bool(_sc._is_final_round()).is_false()
	assert_int(_sc._rounds_left()).is_equal(2)
	_sc.round_provider = func() -> int: return 4
	assert_bool(_sc._is_final_round()).is_true()
	assert_int(_sc._rounds_left()).is_equal(1)
	_sc.game_rounds = 6
	_sc.round_provider = func() -> int: return 4
	assert_bool(_sc._is_final_round()).is_false()
	assert_int(_sc._rounds_left()).is_equal(3)
	_sc.round_provider = func() -> int: return 6
	assert_bool(_sc._is_final_round()).is_true()
	assert_int(_sc._rounds_left()).is_equal(1)

	# Carried marker drop point: 1" default, 6" Rescue, dead enemy ignored, no-enemy +X fallback.
	var carrier := _unit_at([Vector3(0.2, 0.07, -0.3)], [false], 32)
	var radius := SoloController.model_base_radius_m(carrier.models[0] as ModelInstance)
	var opponent := _unit_at([Vector3(0.25, 0.0, -0.3), Vector3(0.2, 0.5, 0.2)], [false, true], 32)
	var p1 := SoloController.drop_point(carrier, [opponent])
	var p6 := SoloController.drop_point(carrier, [opponent], 6.0)
	assert_float(p1.x).is_equal_approx(0.2, 0.0001)
	assert_float(p1.y).is_equal_approx(0.07, 0.0001)
	assert_float(p1.z).is_equal_approx(-0.3 + radius + 0.0254, 0.0001)
	assert_float(p6.z - p1.z).is_equal_approx(5.0 * 0.0254, 0.0001)

	var fallback := SoloController.drop_point(carrier, [])
	assert_float(fallback.x).is_equal_approx(0.2 + radius + 0.0254, 0.0001)
	assert_float(fallback.y).is_equal_approx(0.07, 0.0001)
	assert_float(fallback.z).is_equal_approx(-0.3, 0.0001)
