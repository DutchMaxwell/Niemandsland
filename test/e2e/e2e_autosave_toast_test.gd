extends GdUnitTestSuite

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _autosave_toasts() -> Array:
	var out: Array = []
	for child in _main.get_node("UI").get_children():
		if child is Label and (child as Label).text.begins_with("Autosaved — "):
			out.append(child)
	return out


func _log_has_autosave() -> bool:
	for entry in _main.battle_log.entries():
		if str((entry as Dictionary)["text"]).contains("Autosaved (autosave_1.nml)"):
			return true
	return false


func test_autosave_does_not_cover_ai_explanation_during_battle() -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main._solo_show_explain("NACHTMAHR explains this activation")
	_main._autosave_controller.autosaved.emit("user://autosave_1.nml")
	assert_array(_autosave_toasts()).is_empty()
	assert_str((_main._solo_toast as Label).text).is_equal("NACHTMAHR explains this activation")
	assert_bool(_log_has_autosave()).is_true()


func test_autosave_before_battle_still_shows_one_notice() -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main._autosave_controller.autosaved.emit("user://autosave_1.nml")
	assert_int(_autosave_toasts().size()).is_equal(1)
	assert_bool(_log_has_autosave()).is_true()


## The save manager the table's autosave writes through, so a case never touches a slot on disk.
class RecordingSaveManager:
	extends Node
	var saved_paths: Array = []

	func save_game(path: String) -> Error:
		saved_paths.append(path)
		return OK


## A table with something worth saving, whose autosave writes into the recorder.
func _record_autosaves() -> RecordingSaveManager:
	var recorder: RecordingSaveManager = auto_free(RecordingSaveManager.new())
	SoloHarness.autosave(_main)._save_manager = recorder
	var piece: Node3D = auto_free(Node3D.new())
	piece.add_to_group("selectable")
	_main.object_manager.add_child(piece)
	return recorder


## A test board must never land in the player's rotating slots.
func test_a_test_table_writes_no_slot_on_a_new_round() -> void:
	var recorder := _record_autosaves()
	_main.opr_army_manager.round_advanced.emit(2)
	var wrote := "a test table wrote: %s" % [recorder.saved_paths]
	assert_array(recorder.saved_paths).override_failure_message(wrote).is_empty()


## The control: the same table writes once the suite names its own folder, so the silence above is
## the gate's, and the write goes there, not into the player's slots.
func test_a_suite_writes_its_slots_into_its_own_folder() -> void:
	var recorder := _record_autosaves()
	SoloHarness.autosave(_main).test_slot_dir = "user://"
	_main.opr_army_manager.round_advanced.emit(2)
	assert_int(recorder.saved_paths.size()).is_equal(1)
	if recorder.saved_paths.size() == 1:
		assert_str(str(recorder.saved_paths[0])).starts_with("user://autosave_")
