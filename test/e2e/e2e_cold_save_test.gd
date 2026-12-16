extends GdUnitTestSuite
## A file chosen in game and a battle resumed at startup must resolve the same miniature keys.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://cold_save_test.nml"
const SOURCE := "res://assets/tutorial/scenarios/s04_activate_and_move.nml"

class EmptyLibrary extends ModelLibrary:
	var batches := []
	func _refresh_remote_manifest() -> void:
		apply_manifest_text('{"models":{}}')

	func ensure_models(specs: Array) -> void:
		batches.append(specs.duplicate(true))
		await get_tree().process_frame


var _before: Array
var _pending: Variant
var _harness: Variant
var _runner: GdUnitSceneRunner


func before_test() -> void:
	_before = Boot.root_children(get_tree())
	_pending = ProjectSettings.get_setting("niemandsland/pending_load_path")
	_harness = ProjectSettings.get_setting("niemandsland/harness_mode")


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/harness_mode", _harness)
	ProjectSettings.set_setting("niemandsland/pending_load_path", _pending)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	Boot.free_stray_root_nodes(get_tree(), _before)
	_runner = null


func test_resume_explains_missing_models(timeout := 90000) -> void:
	await _check_cold_load(true)


func test_open_explains_missing_models(timeout := 90000) -> void:
	await _check_cold_load(false)


func _check_cold_load(startup: bool) -> void:
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SOURCE))
	# Ignore legacy junk rows just as the save deserializer does.
	state.game_units.append(null)
	state.objects.append(null)
	state.objects[0].glb_name = "Missing variant"
	var out := FileAccess.open(SAVE, FileAccess.WRITE)
	out.store_string(JSON.stringify(state))
	out.close()
	ProjectSettings.set_setting("niemandsland/pending_load_path", SAVE if startup else "")
	ProjectSettings.set_setting("niemandsland/harness_mode", not startup)
	_runner = scene_runner(Boot.MAIN_SCENE)
	var main := _runner.scene()
	var library := EmptyLibrary.new()
	main.add_child(library)
	main.opr_army_manager.model_library = library
	if startup:
		await main.save_manager.load_completed
		await get_tree().process_frame
		if not main.get_node("UI").visible:
			assert_object(main.get_node_or_null("UI/SoloActionToast")).is_null()
			await main.get_node("TableRevealGate").revealed
	else:
		await Boot.settle(get_tree())
		await SoloHarness.load_file(main, SAVE)
	await Boot.settle(get_tree())
	assert_array(library.batches).has_size(1)
	if library.batches.size() == 1:
		var names: Array = library.batches[0].map(func(spec: Dictionary) -> String: return spec.unit_name)
		assert_array(names).contains(["Missing variant"])
	assert_int(main.opr_army_manager.get_all_game_units().size()).is_equal(state.game_units.size() - 1)
	assert_bool(library.defer_refresh_until.is_null()).is_true()
	var notice := main.get_node_or_null("UI/SoloActionToast") as Label
	assert_object(notice).is_not_null()
	if notice != null:
		assert_bool(notice.is_visible_in_tree()).is_true()
		assert_str(notice.text).contains("stand-ins")
	if startup:
		return
	# Immediately opening a table without miniatures must retire the previous warning.
	state.game_units.clear()
	state.objects.clear()
	out = FileAccess.open(SAVE, FileAccess.WRITE)
	out.store_string(JSON.stringify(state))
	out.close()
	await SoloHarness.load_file(main, SAVE)
	await Boot.settle(get_tree())
	assert_array(library.batches).has_size(1)
	if notice != null:
		assert_bool(notice.is_visible_in_tree() and "stand-ins" in notice.text).is_false()
