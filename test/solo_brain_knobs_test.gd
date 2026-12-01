extends GdUnitTestSuite
## The shipped menu legs (menu_all_targets 3 + menu_advance_obj_shoot, T2b BETTER on Erlkoenig, 08.10.2026) are the core's
## own menu now, so no header stamps them - brain wired or not, whatever the preset or NML_BRAIN_KNOBS says.

const KEYS := ["menu_all_targets", "menu_advance_obj_shoot"]


func after_test() -> void:
	OS.unset_environment("NML_BRAIN_KNOBS")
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


func _assert_absent(k: Dictionary) -> void:
	for key in KEYS:
		assert_bool(k.has(key)).override_failure_message("key %s must be absent" % key).is_false()


func test_no_header_stamps_the_menu_legs() -> void:
	var solo := _brain_wired_solo()
	solo._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	_assert_absent(_knobs())
	OS.set_environment("NML_BRAIN_KNOBS", "1")
	solo._apply_aifix(SoloDifficulty.for_grade("planner_v0"))
	_assert_absent(_knobs())
	solo._apply_aifix(SoloDifficulty.for_grade("nachtmahr"))
	_assert_absent(_knobs())
