extends GdUnitTestSuite
## GEN-19 (maintainer 29.11.): the table's "New board" button lays a fresh generated board of the standing board's theme -
## only before any unit is deployed (units on the tray are fine). Solo and hot-seat: immediate, one log line names the new
## board code. Once a unit stands on the table, or play has begun, the button refuses (or is gone) and the board stays.
## Real: the main scene, the deployment phase, the game-phase panel's button, the board's release door and the core.

const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}
const TRAY := Vector3(3.0, 0.0, 0.0)

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _button() -> Button:
	return _t.main.find_child("NewBoardButton", true, false) as Button


func _toast_shows(needle: String) -> bool:
	return _t.main.get_node("UI").get_children().any(func(c: Node) -> bool: return c is Label and (c as Label).text.contains(needle))


## A deployment table with seed 42's board and one P1 unit on its tray.
func _board_and_tray() -> GameUnit:
	assert_bool(_t.main.apply_generated_board(BOARD)).override_failure_message("seed 42's board is laid").is_true()
	var u := _t.unit("gff", 1, "Alpha", 1, 1, 0.0, 0.0)
	(u.models[0] as ModelInstance).node.global_position = TRAY
	return u


@warning_ignore('unused_parameter')
func test_new_board_before_deployment_lays_another_board(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_board_and_tray()
	assert_object(_button()).override_failure_message("the table offers New board").is_not_null()
	assert_bool(_button().visible).override_failure_message("New board shows in deployment").is_true()
	_button().pressed.emit()
	await _t.runner.simulate_frames(2)
	var board: Dictionary = _t.main.generated_board()
	assert_str(str(board.get("id", ""))).is_equal("tiefwerk")
	assert_int(int(board.get("seed", 42))).override_failure_message("another board").is_not_equal(42)
	assert_str(str(board.get("digest", ""))).override_failure_message("the new board names its digest").is_not_empty()
	assert_bool(AiActRecorder.tiers_of_board(board).has("tiers")).override_failure_message("the core gets its ledges").is_true()
	assert_int(_t.count("New board: %s" % GeneratedBoard.code(board))).override_failure_message("%s" % [_t.lines]).is_equal(1)


@warning_ignore('unused_parameter')
func test_new_board_after_a_unit_is_deployed_is_refused(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var u := _board_and_tray()
	(u.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, -18.0 * 0.0254)   # on the table
	_button().pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_str(GeneratedBoard.code(_t.main.generated_board())).override_failure_message("the board stays").is_equal("TW-1-42")
	assert_bool(_toast_shows("only before any unit is deployed")).override_failure_message("the refusal says why").is_true()


@warning_ignore('unused_parameter')
func test_new_board_is_gone_once_play_begins(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_board_and_tray()
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _t.runner.simulate_frames(2)
	assert_bool(_button() != null and _button().visible).override_failure_message("no New board in play").is_false()
	assert_str(_t.main.new_board_refusal()).contains("before any unit is deployed")
