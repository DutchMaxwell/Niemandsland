extends GdUnitTestSuite
## The core's search always stops a root rollout right after the opener (search A/B +5.74 pts, faster), so no header
## carries leaf_opener_only any more - brain wired or not, whatever the preset or NML_LEAF_OPENER says.


func after_test() -> void:
	OS.unset_environment("NML_LEAF_OPENER")
	auto_free(SoloController.new())._apply_aifix(null)   # resets the per-pick statics (brain_knobs off)
	BattleSim._core_env = -1


## A solo controller that reads as "core wanted + loaded + brain accepted" without a real GDExtension.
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


func _has_leaf(k: Dictionary) -> bool:
	return k.has("leaf_opener_only")


func test_no_header_stamps_leaf_opener_only() -> void:
	var wired := _brain_wired_solo()
	wired._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	assert_bool(_has_leaf(_knobs())).override_failure_message("brain wired").is_false()
	OS.set_environment("NML_LEAF_OPENER", "1")
	wired._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	assert_bool(_has_leaf(_knobs())).override_failure_message("env forced on").is_false()
	wired._apply_aifix(SoloDifficulty.for_grade("nachtmahr"))
	assert_bool(_has_leaf(_knobs())).override_failure_message("nachtmahr").is_false()


func test_the_existing_brain_stamp_is_unchanged() -> void:
	var solo := _brain_wired_solo()
	solo._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	var k := _knobs()
	assert_int(int(k.get("menu_all_targets", 0))).is_equal(3)
	assert_bool(bool(k.get("menu_advance_obj_shoot", false))).is_true()
	assert_bool(bool(k.get("strength_by_points", false))).is_true()
