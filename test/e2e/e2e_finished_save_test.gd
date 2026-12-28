extends GdUnitTestSuite
## A save made after the final scoring keeps the battle over, on the REAL scenes/main.tscn.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const RoundHarness := preload("res://test/support/round_harness.gd")
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"
const RUNNING := "user://e2e_finished_save_running.nml"
const FINISHED := "user://e2e_finished_save_finished.nml"

var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	for p in [RUNNING, FINISHED]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _result_words() -> String:
	var layer: Node = _main.find_child("GameOverLayer", true, false)
	return "" if layer == null else (layer.find_child("Summary", true, false) as Label).text


func _close_result() -> void:
	var layer: Node = _main.find_child("GameOverLayer", true, false)
	if layer != null:
		layer.free()


## A solo battle in its last round with one list on the table.
func _battle() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE_ARMY))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	SoloHarness.start(_main)
	am.start_game()
	am.current_round = 4
	await Boot.settle(get_tree(), 4)


func test_a_finished_battle_stays_finished_after_a_load(timeout := 90000) -> void:
	await _battle()
	assert_int(_main.save_manager.save_game(RUNNING)).is_equal(OK)
	RoundHarness.finish_match(_main)
	await Boot.settle(get_tree(), 4)
	var words := _result_words()
	assert_str(words).contains("rounds played")
	assert_int(_main.save_manager.save_game(FINISHED)).is_equal(OK)

	# a running battle's file: no result, the round goes on
	_close_result()
	await SoloHarness.load_file(_main, RUNNING)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_str(_result_words()).is_equal("")

	# the finished battle's file: over again, with the same words
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_true()
	assert_str(_main.next_round_btn.text).is_equal("Game over")
	assert_bool(_main.next_round_btn.disabled).is_true()
	assert_str(_result_words()).is_equal(words)
