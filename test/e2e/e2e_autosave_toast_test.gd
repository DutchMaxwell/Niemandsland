extends GdUnitTestSuite

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const AutosaveRecorder := preload("res://test/support/autosave_recorder.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")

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


## Due while an activation is open: written once, as soon as that is over.
func test_an_autosave_waits_for_the_end_of_an_activation() -> void:
	await _waits_for("activation")


## Due while an army is being built on this table: the same.
func test_an_autosave_waits_for_the_end_of_a_build() -> void:
	await _waits_for("build")


## The table is cleared while the autosave waits: no file is written for it.
func test_a_waiting_autosave_goes_with_its_table() -> void:
	var saves := _due_during("activation")
	ReplacedTable.clear_table(_main)
	_over("activation", saves)
	await _runner.simulate_frames(5)
	assert_int(saves.written.size()).is_equal(0)


func _waits_for(what: String) -> void:
	var saves := _due_during(what)
	await _runner.simulate_frames(5)
	if what == "build":  # what is half built is not written at the next one either
		saves.tick()
	assert_int(saves.written.size()).override_failure_message("written in the middle").is_equal(0)
	_over(what, saves)
	await _runner.simulate_frames(5)
	assert_int(saves.written.size()).is_equal(1)


func _due_during(what: String) -> Node:
	var piece: Node3D = auto_free(Node3D.new())
	piece.add_to_group("selectable")
	_main.object_manager.add_child(piece)
	var saves := AutosaveRecorder.attach(_main)
	saves.building = what == "build"
	if what == "activation":
		_main.save_manager.note_activation_start("Raiders")
	saves.tick()
	return saves


func _over(what: String, saves: Node) -> void:
	saves.building = false
	if what == "activation":
		_main.save_manager.note_activation_end()
