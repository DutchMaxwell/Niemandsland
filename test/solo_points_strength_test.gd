extends GdUnitTestSuite
## Points weighting is part of the core's one leaf eval, so no header carries strength_by_points any more - hand
## planner, brain game, env switch or flagless preset alike. (The GDScript planner keeps its own points_strength.)


func after_test() -> void:
	OS.unset_environment("NML_POINTS")
	OS.unset_environment("NML_BRAIN_KNOBS")
	auto_free(SoloController.new())._apply_aifix(null)
	BattleSim._core_env = -1


func _brain_wired_solo() -> SoloController:
	var solo: SoloController = auto_free(SoloController.new())
	BattleSim._core_env = 1
	solo._core_node = auto_free(Node.new())
	solo.shipped_brain_sha = "test"
	assert_bool(solo.shipped_brain_ready()).is_true()
	return solo


func _armed(pid: int, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": []}
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_current = 1
	m.unit = u
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(float(pid), 0, 0)
	m.node = n
	u.models.append(m)
	var opr := OPRApiClient.OPRUnit.new()
	var ow := OPRApiClient.OPRWeapon.new()
	ow.name = "CCW"
	ow.range_value = 0
	ow.attacks = 4
	ow.count = 1
	opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


func _knobs() -> Dictionary:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": _armed(1, "A"), "B": _armed(2, "B")}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	state["charge_illegal"] = func(_at: GameUnit, _vt: GameUnit, _gap: float,
		_ca: Vector3, _cb: Vector3) -> bool: return false
	return AiActRecorder._header_line(state, Callable()).get("knobs", {})


func test_no_header_stamps_strength_by_points() -> void:
	var solo: SoloController = auto_free(SoloController.new())
	solo._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	assert_bool(_knobs().has("strength_by_points")).override_failure_message("hand planner").is_false()
	OS.set_environment("NML_POINTS", "1")
	solo._apply_aifix(SoloDifficulty.for_grade("nachtmahr"))
	assert_bool(_knobs().has("strength_by_points")).override_failure_message("env forced on").is_false()
	var wired := _brain_wired_solo()
	wired._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	assert_bool(AiPlanner.brain_knob_stamp().has("strength_by_points")).override_failure_message("brain stamp").is_false()
	assert_bool(_knobs().has("strength_by_points")).override_failure_message("brain wired").is_false()
