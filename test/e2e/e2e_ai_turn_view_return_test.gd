extends GdUnitTestSuite
## E2E - after NACHTMAHR's turn the camera comes back to the player's view (acceptance 0.3.16, maintainer 18.12.):
## each AI activation centres its unit so the player can watch it, but the view never came back and the player had to
## find their own units again. Now the player's centre returns when the AI's turn ends, unless the player moved the view
## during the turn: the player's own move wins. Real: main.tscn, its camera pivot and the alternation pump. Constructed:
## two small units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const HUMAN_AT := Vector3(-0.6, 0.0, 0.5)   # metres, the player's side
const AI_AT := Vector3(0.6, 0.0, -0.5)   # metres, NACHTMAHR's side, far out of any reach

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)   # player 2 = NACHTMAHR
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _pivot() -> Node3D:
	return _main.camera_pivot


func test_the_view_returns_to_the_player_after_the_ai_turn(timeout := 120000) -> void:
	_unit(1, "Wardens", HUMAN_AT)
	_unit(2, "Raiders", AI_AT)
	var mine := HUMAN_AT + Vector3(0.05, 0.0, 0.0)
	_pivot().focus_on(mine)
	await get_tree().process_frame
	var watched: Array[Vector3] = []
	_main.solo_controller.ai_unit_activated.connect(func(_gu: GameUnit) -> void: watched.append(_pivot().global_position))
	await SoloHarness.ai_reply(_main)
	await get_tree().process_frame
	assert_int(watched.size()).override_failure_message("NACHTMAHR did not act").is_equal(1)
	assert_bool(_pivot().global_position.is_equal_approx(mine)).override_failure_message(
		"the view stayed at %s after NACHTMAHR's turn, the player was at %s" % [_pivot().global_position, mine]).is_true()


func test_the_players_own_move_during_the_ai_turn_wins() -> void:
	var pivot := _pivot()
	pivot.focus_on(HUMAN_AT)
	pivot.begin_away()
	pivot.focus_away(AI_AT)   # NACHTMAHR watches its unit
	var chosen := Vector3(0.2, 0.0, 0.1)
	pivot.focus_on(chosen)   # the player looks elsewhere meanwhile
	pivot.end_away()
	await get_tree().process_frame
	assert_bool(pivot.global_position.is_equal_approx(chosen)).is_true()


func test_a_turn_without_an_ai_focus_leaves_the_view_alone() -> void:
	var pivot := _pivot()
	pivot.focus_on(HUMAN_AT)
	pivot.begin_away()
	var chosen := Vector3(0.2, 0.0, 0.1)
	pivot.focus_on(chosen)   # e.g. a unit card the player clicked while NACHTMAHR passed
	pivot.end_away()
	await get_tree().process_frame
	assert_bool(pivot.global_position.is_equal_approx(chosen)).is_true()
