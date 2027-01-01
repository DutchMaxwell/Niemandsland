extends GdUnitTestSuite
## A host can open the map editor during a mission battle and remove a marker; the mission's
## per-marker metadata must follow the marker list the editor left instead of staying stale.
## Real: the main scene, the mission apply seam, the map editor's own marker list and its button.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MarkerFacade := preload("res://test/support/coop_marker_readers_facade.gd")
const OnlineFacade := preload("res://test/support/coop_online_r2_facade.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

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


func test_a_marker_added_in_the_battle_editor_gets_the_missions_fresh_entry() -> void:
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
	ed.point_symmetry_enabled = false
	ed._toggle_objective_at_position(ed.mission_objectives[1])
	await E2EBoot.settle(get_tree())
	var add_at := Vector2(12.0, 24.0)
	for cand: Vector2 in [Vector2(12.0, 24.0), Vector2(60.0, 24.0), Vector2(36.0, 24.0), Vector2(12.0, 12.0), Vector2(60.0, 36.0)]:
		if ed.mission_objectives.all(func(p: Vector2) -> bool: return p.distance_to(cand) > 5.0):
			add_at = cand
			break
	ed._toggle_objective_at_position(add_at)
	await E2EBoot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message(
		"fixture: the replacement marker did not land").is_equal(before.size())
	assert_int(SoloController.mission_markers.size()).override_failure_message(
		"the mission metadata no longer matches the markers on the table").is_equal(before.size())
	assert_dict(SoloController.mission_markers[0]).override_failure_message(
		"the kept marker lost its mission metadata").is_equal(before[0])
	var spec: Dictionary = (MissionCatalog.get_mission("sabotage")["markers"] as Dictionary).duplicate()
	spec["count"] = 1
	assert_dict(SoloController.mission_markers[1]).override_failure_message(
		"the added marker did not get the mission's fresh metadata").is_equal(SoloController.marker_metadata(spec)[0])


func test_before_the_battle_editing_markers_keeps_the_relic_and_trap_for_the_start() -> void:
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	var roll := RollOffFacade.new(_main)
	roll.arm_mission("smash_and_grab")
	roll.apply_mission(7)
	var ed: Control = _main.map_layout_editor
	ed.set_objectives_from_table_inches([Vector2(0, 0), Vector2(20, 0), Vector2(-20, 0), Vector2(0, 12)])
	_main.terrain_overlay.update_objectives(ed.get_objectives_for_overlay())
	var centre: Vector2 = ed.mission_objectives[0]
	roll.set_solo_fsm({"phase": "side", "seed": 2})
	roll.set_solo_roles(2, "attacker")
	assert_int(SoloController.mission_markers.size()).override_failure_message(
		"fixture: the defender did not size the markers").is_equal(4)
	(_main.find_child("MapLayoutBtn", true, false) as Button).pressed.emit()
	await E2EBoot.settle(get_tree())
	ed.point_symmetry_enabled = false
	ed._toggle_objective_at_position(ed.mission_objectives[0])
	await E2EBoot.settle(get_tree())
	ed._toggle_objective_at_position(centre + Vector2(0, -10))
	await E2EBoot.settle(get_tree())
	assert_int(ed.mission_objectives.size()).override_failure_message(
		"fixture: the setup edit did not replace one marker with another").is_equal(4)
	assert_bool(SoloController.mission_markers.all(func(m: Variant) -> bool:
		return (m as Dictionary).has("secret") and (m as Dictionary).has("revealed"))).override_failure_message(
		"the setup edit left a marker without the mission's secret entries").is_true()
	roll.assign_secret_markers()
	var kinds: Array = SoloController.mission_markers.map(func(m: Variant) -> String: return str((m as Dictionary).get("secret", "")))
	assert_int(kinds.count("relic")).override_failure_message("the start hid no Relic").is_equal(1)
	assert_int(kinds.count("trap")).override_failure_message("the start hid no Trap").is_equal(1)
