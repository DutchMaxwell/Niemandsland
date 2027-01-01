extends GdUnitTestSuite
## A host can open the map editor during a mission battle and remove a marker; the mission's
## per-marker metadata must follow the marker list the editor left instead of staying stale.
## Real: the main scene, the mission apply seam, the map editor's own marker list and its button.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MarkerFacade := preload("res://test/support/coop_marker_readers_facade.gd")
const OnlineFacade := preload("res://test/support/coop_online_r2_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(6)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func test_removing_a_mission_marker_in_the_battle_editor_keeps_the_markers_in_step() -> void:
	MarkerFacade.set_mission_id(_main, "sabotage")
	OnlineFacade.apply_mission(_main)
	await E2EBoot.settle(get_tree())
	var before: Array = SoloController.mission_markers.duplicate(true)
	assert_int(before.size()).override_failure_message("fixture: the mission placed no metadata").is_greater(1)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await E2EBoot.settle(get_tree())
	(_main.find_child("MapLayoutBtn", true, false) as Button).pressed.emit()
	await E2EBoot.settle(get_tree())
	var ed: Control = _main.map_layout_editor
	assert_bool(ed.visible).override_failure_message("fixture: the host cannot open the map editor during the battle").is_true()
	assert_bool(ed._grid_locked).override_failure_message("fixture: the editor did not open locked").is_true()
	assert_bool(ed._objectives_clear_btn.disabled).override_failure_message("fixture: the objectives controls are not reachable").is_false()
	ed.point_symmetry_enabled = false
	ed._toggle_objective_at_position(ed.mission_objectives[1])
	await E2EBoot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("fixture: the marker was not removed from the table").is_equal(before.size() - 1)
	assert_int(SoloController.mission_markers.size()).override_failure_message(
		"the mission metadata still lists a marker the map editor removed").is_equal(before.size() - 1)
	assert_array(SoloController.mission_markers).override_failure_message(
		"the remaining marker lost its mission metadata").is_equal([before[0]])
