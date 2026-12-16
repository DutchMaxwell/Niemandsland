extends GdUnitTestSuite
## NML-1010 wave D, D10a — the VIP marker (`mobile: true`) moves at round start while the defender
## controls it: a human defender clicks a free point within 12" (the C3 click flow), the AI walks it
## straight toward the target edge (R10a: 12" or until 6" from the edge). No shipped mission has the
## flag yet (D14.4), so the markers are set directly.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])   # plan 2.2: no implicit NACHTMAHR — this table designates player 2 explicitly
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.terrain_overlay.update_objectives([Vector3.ZERO], [2])
	SoloController.mission_markers = [{"mobile": true, "deploy_edge": 1}]
	SoloController.mission_roles = {"attacker": 1, "defender": 2}


func after_test() -> void:
	SoloController.mission_reset("end", {})
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _click_inch(editor: Control, inch_pos: Vector2) -> void:
	var canvas_pos: Vector2 = editor.grid_container.get_global_transform() * editor._inch_to_screen_pos(inch_pos)
	E2EBoot.motion_canvas(get_viewport(), canvas_pos)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, true)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, false)


func _z_in() -> float:
	return (_main.terrain_overlay.get_objectives()[0] as Vector3).z / 0.0254


## The walk is the rules core's (`NmlCore.vip_walk_z`). RED on a core without the door: the call returns nothing.
func test_vip_walk_point_is_twelve_inches_then_stops_six_from_the_edge() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("vip_walk_z")).override_failure_message("the core has no vip_walk_z door").is_true()
	assert_float(float(core.call("vip_walk_z", 0.0, 1, 48.0))).is_equal_approx(-12.0, 0.001)
	assert_float(float(core.call("vip_walk_z", -10.0, 1, 48.0))).is_equal_approx(-18.0, 0.001)
	assert_float(float(core.call("vip_walk_z", -18.0, 1, 48.0))).is_equal_approx(-18.0, 0.001)
	assert_float(float(core.call("vip_walk_z", 0.0, -1, 48.0))).is_equal_approx(12.0, 0.001)
	assert_bool(FileAccess.get_file_as_string("res://scripts/solo/solo_controller.gd").contains("func vip_walk_z(")) \
		.override_failure_message("the table's own VIP walk is back").is_false()


## Which markers walk is the rules core's (`NmlCore.marker_walks`, mission::marker_walks): a mobile, undestroyed marker
## with a deploy edge that the defender (3 - attacker) holds. RED on a core without the door.
func test_the_core_names_the_markers_that_walk() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("marker_walks")).override_failure_message("the core has no marker_walks door").is_true()
	assert_bool(bool(core.call("marker_walks", true, false, 1, 2, 1))).is_true()
	assert_bool(bool(core.call("marker_walks", true, false, 1, 1, 1))).is_false()   # the attacker holds it
	assert_bool(bool(core.call("marker_walks", true, false, 0, 2, 1))).is_false()   # no deploy edge
	assert_bool(bool(core.call("marker_walks", false, false, 1, 2, 1))).is_false()  # not mobile
	assert_bool(bool(core.call("marker_walks", true, true, 1, 2, 1))).is_false()    # destroyed
	assert_bool(bool(core.call("marker_walks", true, false, 1, 2, 0))).is_false()   # no roles


func test_ai_defender_walks_the_marker_and_logs_it() -> void:
	SoloHarness.start(_main, [2], 1)
	_main._solo_mobile_marker_round_start()
	assert_float(_z_in()).is_equal_approx(-12.0, 0.01)
	assert_str(str(_main.battle_log.entries().back().get("text", ""))).contains("moves the marker")


## one-core-beats 11.2: the both-AI round start runs the core's beat order with the mobile marker in it, so the defender's
## AI walks the VIP marker in an AI-vs-AI game as in a solo game. RED before the fix: the both-AI round start skipped it.
func test_the_both_ai_round_start_walks_the_marker() -> void:
	SoloHarness.start(_main, [2], 1)
	_main.set_both_ai(true)
	await ArrivalFacade.round_start(_main, 2)
	assert_float(_z_in()).override_failure_message("the both-AI round start left the VIP marker still").is_equal_approx(-12.0, 0.01)


func test_a_marker_the_attacker_holds_stays_put() -> void:
	_main.terrain_overlay.update_objectives([Vector3.ZERO], [1])
	SoloHarness.start(_main, [2])
	_main._solo_mobile_marker_round_start()
	assert_float(_z_in()).is_equal_approx(0.0, 0.01)


func test_human_defender_click_beyond_twelve_inches_is_refused() -> void:
	SoloController.mission_roles = {"attacker": 2, "defender": 1}
	_main.terrain_overlay.update_objectives([Vector3.ZERO], [1])
	SoloHarness.start(_main, [2], 1)
	_main._solo_mobile_marker_round_start()
	await _runner.simulate_frames(2)
	var editor: Control = _main.map_layout_editor
	assert_bool(editor.relic_drop_active).is_true()
	var centre: Vector2 = editor.relic_drop_centre
	_click_inch(editor, centre + Vector2(0, -13))
	assert_bool(editor.relic_drop_active).is_true()
	assert_float(_z_in()).is_equal_approx(0.0, 0.01)
	_click_inch(editor, centre + Vector2(0, -11))
	assert_bool(editor.visible).is_false()
	assert_float(_z_in()).is_equal_approx(-11.0, 0.05)


func test_default_walk_crosses_the_width_without_changing_the_other_coordinate() -> void:
	SoloHarness.start(_main, [2], 1)
	SoloController.mission_markers[0].deploy_edge = 2
	_main.terrain_overlay.update_objectives([Vector3(33, 0, 4) * 0.0254], [2])
	_main.set_both_ai(true)
	await ArrivalFacade.round_start(_main, 2)
	var moved: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_float(moved.x / 0.0254).is_equal_approx(21.0, 0.01)
	assert_float(_z_in()).is_equal_approx(4.0, 0.01)
