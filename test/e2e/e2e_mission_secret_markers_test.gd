extends GdUnitTestSuite
## NML-1010 wave D, D12a — Smash & Grab secret markers on the live table: the AI defender hides trap
## and relic (relic = farthest from every edge, trap = nearest); the attacker's round-end seize turns
## a marker up: relic stays and is picked up, a trap hits the seizer (D6+1 hits) and goes away, an
## empty marker goes away; a marker the defender holds stays hidden. No shipped mission has `secret`
## yet (D14.6), so the markers are set directly.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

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
	SoloHarness.instant(_main)
	_main.terrain_overlay.update_objectives([Vector3.ZERO])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}


func after_test() -> void:
	SoloController.mission_reset("end", {})
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var lines: PackedStringArray = []
	for entry in _main.battle_log.entries():
		lines.append(str((entry as Dictionary).get("text", "")))
	return "\n".join(lines)


func _seize_with(secret: String, side: int) -> GameUnit:
	SoloController.mission_markers = [{"secret": secret, "revealed": false}]
	if secret == "relic":
		SoloController.mission_markers[0]["carry"] = true
		SoloController.mission_markers[0]["carried_by"] = ""
	var u := E2EBoot.make_unit(_main, side, "Seizer", [Vector3.ZERO])
	_main.opr_army_manager.game_units[u.unit_id] = u
	RoundHarness.book_round_end(_main)
	return u


func test_ai_assignment_relic_farthest_trap_nearest_from_the_edges() -> void:
	var kinds := SoloController.secret_assign([Vector2(0, 0), Vector2(30, 0), Vector2(-34, 0)], 72.0, 48.0)
	assert_that(kinds).is_equal(["relic", "", "trap"])
	assert_that(SoloController.secret_assign([Vector2(0, 0)], 72.0, 48.0)).is_equal(["relic"])


func _assign_secrets(spots: Array, markers: Array) -> void:
	_main.terrain_overlay.update_objectives(spots)
	SoloController.mission_markers = markers
	_main._solo_secret_markers_assign()


func test_assignment_runs_when_the_roles_are_set() -> void:
	_assign_secrets([Vector3.ZERO, Vector3(30 * 0.0254, 0, 0), Vector3(-34 * 0.0254, 0, 0)],
		[{"secret": "", "revealed": false}, {"secret": "", "revealed": false}, {"secret": "", "revealed": false}])
	assert_str(String(SoloController.mission_markers[0]["secret"])).is_equal("relic")
	assert_bool(bool(SoloController.mission_markers[0]["carry"])).is_true()
	assert_str(String(SoloController.mission_markers[2]["secret"])).is_equal("trap")
	assert_bool(SoloController.mission_markers[1].has("carry")).is_false()


func test_an_empty_marker_is_removed_when_the_attacker_seizes_it() -> void:
	_seize_with("", 1)
	assert_bool(bool(SoloController.mission_markers[0]["revealed"])).is_true()
	assert_bool(bool(SoloController.mission_markers[0]["destroyed"])).is_true()
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_false()
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(0)
	assert_str(_log_text()).contains("revealed by Seizer")


func test_the_relic_stays_and_is_picked_up() -> void:
	var u := _seize_with("relic", 1)
	assert_bool(bool(SoloController.mission_markers[0]["revealed"])).is_true()
	assert_bool(bool(SoloController.mission_markers[0].get("destroyed", false))).is_false()
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(u.unit_id)


func test_a_trap_hits_the_seizer_and_goes_away() -> void:
	_seize_with("trap", 1)
	await _runner.simulate_frames(10)
	assert_bool(bool(SoloController.mission_markers[0]["destroyed"])).is_true()
	assert_str(_log_text()).contains("Trap: Seizer takes")


func test_a_marker_the_defender_holds_stays_hidden() -> void:
	_seize_with("trap", 2)
	assert_bool(bool(SoloController.mission_markers[0]["revealed"])).is_false()
	assert_bool(bool(SoloController.mission_markers[0].get("destroyed", false))).is_false()


## D12a-2: a HUMAN defender hides trap and relic with two clicks on the Map Tool (the C3 flow).
func _human_defender_with_three_markers() -> Control:
	SoloController.mission_roles = {"attacker": 2, "defender": 1}
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main, false)
	_main.terrain_overlay.update_objectives([Vector3.ZERO, Vector3(30 * 0.0254, 0, 0), Vector3(-34 * 0.0254, 0, 0)])
	SoloController.mission_markers = [{"secret": "", "revealed": false}, {"secret": "", "revealed": false},
		{"secret": "", "revealed": false}]
	_main._solo_secret_markers_assign()
	return _main.map_layout_editor


func _click_marker(editor: Control, index: int, offset := Vector2.ZERO) -> void:
	var spot: Vector2 = editor.objective_inches(editor.mission_objectives[index] + offset, true)
	var canvas_pos: Vector2 = editor.grid_container.get_global_transform() * editor._inch_to_screen_pos(spot)
	E2EBoot.motion_canvas(get_viewport(), canvas_pos)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, true)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, false)


func test_smash_and_grab_on_an_untouched_table_offers_the_defender_both_secrets() -> void:
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main, false)
	var roll := RollOffFacade.new(_main)
	roll.arm_mission("smash_and_grab")
	roll.set_solo_fsm({"seed": 1, "objectives": []})
	_main.terrain_overlay.update_objectives([])
	roll.choose_solo_role("defender", 6, 2)
	await _runner.simulate_frames(2)
	var spots: Array = _main.terrain_overlay.get_objectives()
	var editor: Control = _main.map_layout_editor
	assert_int(spots.size()).is_between(3, 5)
	assert_bool(editor.marker_pick_active).is_true()
	var displayed: Array = editor.get_objectives_for_overlay()
	assert_int(displayed.size()).is_equal(spots.size())
	assert_int(roll.solo_fsm().objectives.size()).is_equal(spots.size())
	assert_int(SoloController.mission_markers.size()).is_equal(spots.size())
	if spots.size() < 3 or not editor.marker_pick_active:
		return
	for i in spots.size():
		var point := Vector2(spots[i].x, spots[i].z)
		assert_that(roll.solo_fsm().objectives[i]).is_equal(point)
		assert_bool((spots[i] as Vector3).is_equal_approx(displayed[i])).is_true()
	_click_marker(editor, 1)
	_click_marker(editor, 0)
	assert_bool(editor.visible).is_false()
	assert_str(SoloController.mission_markers[1].secret).is_equal("relic")
	assert_bool(SoloController.mission_markers[1].carry).is_true()
	assert_str(SoloController.mission_markers[0].secret).is_equal("trap")
	assert_str(_log_text()).contains("D3+2 rolled")


func test_the_human_defender_clicks_the_relic_then_the_trap() -> void:
	var editor := _human_defender_with_three_markers()
	await _runner.simulate_frames(2)
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 1)                       # the relic
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 1)                       # the relic again: refused for the trap
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 2, Vector2(5, 5))        # nowhere near a marker: refused
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 2)                       # the trap
	assert_bool(editor.visible).is_false()
	var mm: Array = SoloController.mission_markers
	assert_str(String(mm[1]["secret"])).is_equal("relic")
	assert_bool(bool(mm[1]["carry"])).is_true()
	assert_str(String(mm[2]["secret"])).is_equal("trap")
	assert_str(String(mm[0]["secret"])).is_equal("")
	assert_str(_log_text()).contains("hides the trap and the relic")


func test_closing_the_pick_early_takes_the_ai_rule() -> void:
	var editor := _human_defender_with_three_markers()
	await _runner.simulate_frames(2)
	_click_marker(editor, 1)
	editor._on_close_pressed()
	var mm: Array = SoloController.mission_markers
	assert_str(String(mm[0]["secret"])).is_equal("relic")   # the AI rule: farthest from the edges
	assert_str(String(mm[2]["secret"])).is_equal("trap")


func test_short_assignment_only_clears_the_relic_carrier() -> void:
	var markers := [{"secret": "", "carried_by": "first"}, {"carried_by": "second"}, {"secret": "trap", "carried_by": "last"}]
	_assign_secrets([Vector3(30 * 0.0254, 0, 0), Vector3.ZERO], markers)
	assert_that(markers[0]).is_equal({"secret": "trap", "carried_by": "first"})
	assert_that(markers[1]).is_equal({"secret": "relic", "carry": true, "carried_by": ""})
	assert_that(markers[2]).is_equal({"secret": "trap", "carried_by": "last"})


class SecretProbe:
	func secret_pick(_relic, _index) -> String:
		return "duplicate"

	func secret_setup(_count, _defaults, _relic, _trap) -> Array:
		return [{"secret": "trap"}]


func test_the_core_can_refuse_a_different_click_and_supply_the_marker_changes() -> void:
	var editor := _human_defender_with_three_markers()
	await _runner.simulate_frames(2)
	_click_marker(editor, 1)
	var real := AiEv.core
	AiEv.core = SecretProbe.new()
	editor.marker_picked.emit(2)
	var refused: bool = editor.marker_pick_active
	if refused:
		editor._on_close_pressed()
	AiEv.core = real
	assert_bool(refused).is_true()
	assert_str(SoloController.mission_markers[0].secret).is_equal("trap")
	assert_bool(SoloController.mission_markers[0].has("carry")).is_false()
	assert_str(SoloController.mission_markers[1].secret).is_equal("")
