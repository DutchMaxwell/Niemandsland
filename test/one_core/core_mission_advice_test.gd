extends GdUnitTestSuite
## Mission setup facts from the rules core: rounded points advice (Attack & Defend +25%),
## roll-off role assignment, and ordered per-marker metadata across every caller.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _facade: RollOffFacade


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	_facade = RollOffFacade.new(_main)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	DeploymentCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_facade = null
	_main = null
	_runner = null


func _army(points: int, army_name: String) -> Object:
	var a := OPRApiClient.OPRArmy.new()
	a.points = points
	a.name = army_name
	return a


func _log_text() -> String:
	var lines: PackedStringArray = []
	for e in _main.battle_log.entries():
		lines.append(str((e as Dictionary).get("text", "")))
	return "\n".join(lines)


class MissionAdviceProbe extends NmlCore:
	var advice_calls: Array = []
	var roles_calls: Array = []
	var marker_calls: Array = []
	var planted_advice: Dictionary = {"ai_defends": 777, "ai_attacks": 1333}
	var planted_roles: Dictionary = {"attacker": 2, "defender": 1}
	var planted_markers: Array = [{"owned_by": 9, "destructible": true, "destroyed": false, "destroyed_seq": 0}]

	@warning_ignore("native_method_override")
	func points_advice(factor: float, human_points: int) -> Dictionary:
		advice_calls.append([factor, human_points])
		return planted_advice.duplicate()

	@warning_ignore("native_method_override")
	func roles_assign(winner_slot: int, other_slot: int, winner_role: String) -> Dictionary:
		roles_calls.append([winner_slot, other_slot, winner_role])
		return planted_roles.duplicate()

	@warning_ignore("native_method_override")
	func marker_metadata(spec: Dictionary) -> Array:
		marker_calls.append(spec.duplicate(true))
		return planted_markers.duplicate(true)


func test_points_advice_caller_takes_the_core_answer() -> void:
	_main.opr_army_manager.armies = {1: _army(1000, "Mine"), 2: null}
	_facade.arm_mission("the_raid")
	var probe := MissionAdviceProbe.new()
	var real := AiEv.core
	AiEv.core = probe
	var text := _facade.points_advice_text()
	var direct := SoloController.points_advice(1.25, 1000)
	AiEv.core = real
	assert_array(probe.advice_calls).is_equal([[1.25, 1000], [1.25, 1000]])
	assert_dict(direct).is_equal({"ai_defends": 777, "ai_attacks": 1333})
	assert_str(text).contains("Attacker +25 % points").contains("~777 pts").contains("~1333 pts")


func test_roles_assign_caller_takes_the_core_answer() -> void:
	_facade.arm_mission("the_raid")
	var probe := MissionAdviceProbe.new()
	var real := AiEv.core
	AiEv.core = probe
	_facade.set_solo_roles(1, "attacker")
	AiEv.core = real
	assert_array(probe.roles_calls).is_equal([[1, 2, "attacker"]])
	assert_dict(SoloController.mission_roles).is_equal({"attacker": 2, "defender": 1})
	assert_str(_log_text()).contains("Roll-off: P2 attacks, P1 defends")


func test_marker_metadata_callers_take_the_core_answer() -> void:
	var probe := MissionAdviceProbe.new()
	var real := AiEv.core
	AiEv.core = probe

	# 1. Mission application caller (_solo_apply_mission_if_chosen).
	_facade.arm_mission("sabotage")
	_facade.apply_mission()
	assert_int(probe.marker_calls.size()).is_equal(1)
	assert_array(SoloController.mission_markers).is_equal(probe.planted_markers)

	# 2. Secret marker sizing caller (_solo_secret_markers_assign).
	probe.marker_calls.clear()
	probe.planted_markers = [
		{"secret": "", "revealed": false, "tag": "a"},
		{"secret": "", "revealed": false, "tag": "b"},
		{"secret": "", "revealed": false, "tag": "c"},
	]
	_facade.arm_mission("smash_and_grab")
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	SoloController.mission_markers = []
	_main.terrain_overlay.update_objectives([Vector3.ZERO, Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0)])
	_facade.assign_secret_markers()
	assert_int(probe.marker_calls.size()).is_equal(1)
	if not probe.marker_calls.is_empty():
		assert_int(int((probe.marker_calls[0] as Dictionary).get("count", 0))).is_equal(3)
	assert_int(SoloController.mission_markers.size()).is_equal(3)
	assert_str(str((SoloController.mission_markers[0] as Dictionary).get("tag", ""))).is_equal("a")

	# 3. VIP marker setup caller (_solo_vip_apply).
	probe.marker_calls.clear()
	probe.planted_markers = [{"mobile": true, "deploy_edge": 0, "tag": "vip"}]
	_facade.arm_mission("vip_escort")
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	_facade.apply_vip(MissionCatalog.vip_start(2, _main.table.table_size.y * 12.0))
	AiEv.core = real
	assert_int(probe.marker_calls.size()).is_equal(1)
	assert_int(SoloController.mission_markers.size()).is_equal(1)
	assert_str(str((SoloController.mission_markers[0] as Dictionary).get("tag", ""))).is_equal("vip")
	assert_int(int((SoloController.mission_markers[0] as Dictionary).get("deploy_edge", 0))).is_equal(1)


func test_real_core_answers_points_roles_and_catalog_marker_metadata() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("points_advice")).is_true()
	assert_bool(core.has_method("roles_assign")).is_true()
	assert_bool(core.has_method("marker_metadata")).is_true()
	if not core.has_method("points_advice") or not core.has_method("roles_assign") or not core.has_method("marker_metadata"):
		return

	# Points advice: exact rounding and invalid guards.
	assert_dict(SoloController.points_advice(1.25, 1000)).is_equal({"ai_defends": 800, "ai_attacks": 1250})
	assert_dict(SoloController.points_advice(1.25, 750)).is_equal({"ai_defends": 600, "ai_attacks": 938})
	assert_dict(SoloController.points_advice(1.25, 1003)).is_equal({"ai_defends": 802, "ai_attacks": 1254})
	assert_dict(SoloController.points_advice(1.0, 1000)).is_equal({"ai_defends": 1000, "ai_attacks": 1000})
	assert_dict(SoloController.points_advice(0.0, 1000)).is_equal({"ai_defends": 0, "ai_attacks": 0})
	assert_dict(SoloController.points_advice(1.25, 0)).is_equal({"ai_defends": 0, "ai_attacks": 0})

	# Role allocation: both picks and default non-attacker fallback.
	assert_dict(SoloController.roles_assign(2, 1, "attacker")).is_equal({"attacker": 2, "defender": 1})
	assert_dict(SoloController.roles_assign(2, 1, "defender")).is_equal({"attacker": 1, "defender": 2})
	assert_dict(SoloController.roles_assign(1, 2, "attacker")).is_equal({"attacker": 1, "defender": 2})
	assert_dict(SoloController.roles_assign(1, 2, "defender")).is_equal({"attacker": 2, "defender": 1})
	assert_dict(SoloController.roles_assign(1, 2, "")).is_equal({"attacker": 2, "defender": 1})

	# Marker metadata across catalog specs and edge cases.
	assert_array(SoloController.marker_metadata({})).is_empty()
	assert_array(SoloController.marker_metadata(MissionCatalog.get_mission("duel")["markers"])).is_empty()
	assert_array(SoloController.marker_metadata(MissionCatalog.get_mission("seize_ground")["markers"])).is_empty()
	assert_array(SoloController.marker_metadata(MissionCatalog.get_mission("smash_and_grab")["markers"])).is_empty()

	var sab := SoloController.marker_metadata(MissionCatalog.get_mission("sabotage")["markers"])
	assert_array(sab).is_equal([
		{"owned_by": 1, "destructible": true, "destroyed": false, "destroyed_seq": 0},
		{"owned_by": 2, "destructible": true, "destroyed": false, "destroyed_seq": 0},
	])
	assert_array(SoloController.marker_metadata({"owned": true, "destructible": true})).is_equal(sab)

	var relics := SoloController.marker_metadata(MissionCatalog.get_mission("relic_hunt")["markers"])
	assert_int(relics.size()).is_equal(3)
	for m in relics:
		assert_dict(m).is_equal({"carry": true, "carried_by": ""})

	var rescue := SoloController.marker_metadata(MissionCatalog.get_mission("the_rescue")["markers"])
	assert_array(rescue).is_equal([{"carry": true, "carried_by": "", "drop_in": 6.0, "attacker_only": true}])

	var vip := SoloController.marker_metadata(MissionCatalog.get_mission("vip_escort")["markers"])
	assert_array(vip).is_equal([{"mobile": true, "deploy_edge": 0}])
	assert_array(SoloController.marker_metadata({"count": 1, "mobile": true, "deploy_edge": -2})).is_equal([
		{"mobile": true, "deploy_edge": -2},
	])

	var sized_secret := SoloController.marker_metadata({"count": 4, "secret": true})
	assert_int(sized_secret.size()).is_equal(4)
	for m in sized_secret:
		assert_dict(m).is_equal({"secret": "", "revealed": false})

	for bad in [0, -2, null, true, "d3+2"]:
		assert_array(SoloController.marker_metadata({"count": bad, "carry": true})).is_empty()
