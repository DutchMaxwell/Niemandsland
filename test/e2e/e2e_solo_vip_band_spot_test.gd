extends GdUnitTestSuite
## E2E: in VIP Escort the defender sets up the VIP marker within 6" of any table edge. Once the
## roles are known, an AI defender places it by the Solo & Co-op procedure over that band (from its
## rules epoch), the battle log names the rule, the start edge follows the spot, and the defender's
## 12" disc zone follows the marker. Below the epoch the marker starts at the middle of its own
## edge.
## Proven on the REAL scenes/main.tscn through the roles seam the table calls.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const RULE := "Solo & Co-op: Objectives Set Up"
## The pending epoch (acts.rs `PENDING_EPOCH_MISSION_MARKER_SPOTS`).
const MARKER_SPOTS_EPOCH := 190
const BAND_IN := 6.0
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


## VIP Escort with NACHTMAHR (slot 2) defending, layout seed 7; returns the marker in table inches.
func _play() -> Vector2:
	_facade.arm_mission("vip_escort")
	_facade.apply_mission()
	_facade.set_solo_fsm({"seed": 7})
	_facade.set_solo_roles(AI, "defender")
	var markers: Array = _main.terrain_overlay.get_objectives()
	assert_int(markers.size()).override_failure_message("no VIP marker").is_equal(1)
	var m: Vector3 = markers[0] / SoloController.INCHES_TO_METERS
	return Vector2(m.x, m.z)


func _rule_lines() -> Array:
	var texts: Array = _main.battle_log.entries().map(
		func(e: Dictionary) -> String: return str(e["text"]))
	return texts.filter(func(t: String) -> bool: return t.contains(RULE))


## The centre of the registered "marker_disc_12" zone; INF when the style is missing.
func _disc_centre() -> Vector2:
	var zone: Variant = DeploymentCatalog.get_style("marker_disc_12")["zones"]["2"][0]
	if not zone is Dictionary or not (zone as Dictionary).has("disc"):
		return Vector2.INF
	var disc: Dictionary = zone["disc"]
	return Vector2(float(disc["c"][0]), float(disc["c"][1]))


func test_an_ai_defender_places_the_vip_by_the_procedure() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH
	var spot := _play()
	var half: Vector2 = _main.table.table_size * 6.0
	var gaps := half - spot.abs()
	assert_float(minf(gaps.x, gaps.y)) \
		.override_failure_message("%s is not within 6\" of an edge" % spot).is_between(0.0, BAND_IN)
	assert_bool(spot.is_equal_approx(Vector2(0, half.y - 3.0))) \
		.override_failure_message("the AI defender kept the fixed start").is_false()
	var lines := _rule_lines()
	assert_int(lines.size()).override_failure_message(str(lines)).is_equal(1)
	assert_str(str(lines)).contains("player 2 rolls cell")
	var edge := (2 if spot.x > 0 else -2) if gaps.x < gaps.y else (1 if spot.y > 0 else -1)
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(edge)
	assert_bool(_disc_centre().is_equal_approx(spot)) \
		.override_failure_message("zone %s misses the marker %s" % [_disc_centre(), spot]).is_true()


func test_below_the_epoch_the_vip_starts_at_the_middle_of_its_own_edge() -> void:
	AiActRecorder.rules_epoch = MARKER_SPOTS_EPOCH - 1
	var spot := _play()
	var half: Vector2 = _main.table.table_size * 6.0
	assert_bool(spot.is_equal_approx(Vector2(0, half.y - 3.0))) \
		.override_failure_message("moved to %s" % spot).is_true()
	assert_array(_rule_lines()).is_empty()
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(1)
