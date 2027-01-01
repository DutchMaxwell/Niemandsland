extends GdUnitTestSuite
## E2E: The Raid, The Rescue and Last Stand have the defender set up the one marker within
## 12" of the table centre. Once the roles are known, an AI defender places it by the Solo & Co-op
## procedure (from its rules epoch), the battle log names the rule, and The Raid's first deployment
## phase (12" around the marker) follows it. Below the epoch, and for a human defender, the marker
## keeps the centre. Proven on the REAL scenes/main.tscn through the roles seam the table calls.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const RULE := "Solo & Co-op: Objectives Set Up"
## The pending epoch (acts.rs `EPOCH_190_MISSION_MARKER_SPOTS`).
const MARKER_SPOTS_EPOCH := 190
const DISC_IN := 12.0
const AI := 2
const HUMAN := 1

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _facade: RollOffFacade


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	var sc: SoloController = auto_free(SoloController.new())
	sc.ai_slot = AI
	sc.human_slot = HUMAN
	_main.solo_controller = sc
	_facade = RollOffFacade.new(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.mission_reset("end", {})  # statics: never leak this mission into the next suite
	SoloController.mission_roles = {}
	DeploymentCatalog.reset_cache()
	if _main != null:
		_main.solo_controller = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_facade = null
	_main = null
	_runner = null


## Apply the mission, then let `defender` win the roll-off as defender (layout seed 7).
func _play(mission_id: String, defender: int) -> Vector2:
	_facade.arm_mission(mission_id)
	_facade.apply_mission()
	_facade.set_solo_fsm({"seed": 7})
	_facade.set_solo_roles(defender, "defender")
	var markers: Array = _main.terrain_overlay.get_objectives()
	assert_int(markers.size()).override_failure_message("%s: no marker" % mission_id).is_equal(1)
	var m: Vector3 = markers[0] / SoloController.INCHES_TO_METERS
	return Vector2(m.x, m.z)


func _rule_lines() -> Array:
	var texts: Array = _main.battle_log.entries().map(
		func(e: Dictionary) -> String: return str(e["text"]))
	return texts.filter(func(t: String) -> bool: return t.contains(RULE))


## The centre of the registered "marker_disc_12" zone; INF when the style is missing (the catalog
## then falls back to front_line, whose zones are polygons).
func _disc_centre() -> Vector2:
	var zone: Variant = DeploymentCatalog.get_style("marker_disc_12")["zones"]["1"][0]
	if not zone is Dictionary or not (zone as Dictionary).has("disc"):
		return Vector2.INF
	var disc: Dictionary = zone["disc"]
	return Vector2(float(disc["c"][0]), float(disc["c"][1]))


func test_an_ai_defender_places_the_raid_marker_by_the_procedure() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH
	var spot := _play("the_raid", AI)
	assert_bool(spot.is_equal_approx(Vector2.ZERO)) \
		.override_failure_message("the AI defender left the marker on the centre").is_false()
	assert_float(spot.length()).override_failure_message("%s left the disc" % spot) \
		.is_less_equal(DISC_IN)
	assert_int(_rule_lines().size()).override_failure_message(str(_rule_lines())).is_equal(1)
	assert_bool(_disc_centre().is_equal_approx(spot)) \
		.override_failure_message("zone %s misses the marker %s" % [_disc_centre(), spot]) \
		.is_true()


func test_the_rescue_and_last_stand_markers_move_too() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH
	for id in ["the_rescue", "last_stand"]:
		_main.terrain_overlay.update_objectives([])
		var spot := _play(id, AI)
		assert_bool(spot.is_equal_approx(Vector2.ZERO)) \
			.override_failure_message("%s: the marker stayed on the centre" % id).is_false()


func test_below_the_epoch_the_marker_keeps_the_centre() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH - 1
	var spot := _play("the_raid", AI)
	assert_bool(spot.is_equal_approx(Vector2.ZERO)).override_failure_message("moved to %s" % spot) \
		.is_true()
	assert_array(_rule_lines()).is_empty()
	assert_bool(_disc_centre().is_equal_approx(Vector2.ZERO)).is_true()


func test_a_human_defender_keeps_the_centre() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH
	var spot := _play("the_raid", HUMAN)
	assert_bool(spot.is_equal_approx(Vector2.ZERO)).override_failure_message("moved to %s" % spot) \
		.is_true()
	assert_array(_rule_lines()).is_empty()


## On a co-op table the computer defends from seat 3, which has no zone in the core: the same seed
## gives the spot of a table with the computer in seat 2, and the log calls it by its name.
func test_on_a_co_op_table_the_computer_counts_from_its_own_edge() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH
	for id: String in ["the_raid", "the_rescue", "last_stand"]:
		var spots: Array = []
		for coop: bool in [false, true]:
			var computer := 3 if coop else AI
			_main.solo_coop_table = coop
			_main.solo_ai_slots = {computer: true}
			_main.solo_controller.ai_slot = computer
			_main.battle_log.clear()
			_main.terrain_overlay.update_objectives([])
			spots.append(_play(id, computer))
			assert_bool(_main.is_coop_table()).is_equal(coop)
			assert_str(str(_rule_lines())).contains(
				"%s: %s rolls cell" % [RULE, "NACHTMAHR" if coop else "player 2"]
			)
		assert_vector(spots[1]).override_failure_message("%s: %s" % [id, spots]).is_equal(spots[0])
