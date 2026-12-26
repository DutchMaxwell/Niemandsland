extends GdUnitTestSuite
## E2E — Save by name, the optional file browser and the two Load dialogs (UI inventory row 23).
## test_inventory_check_names_a_missing_filter proves the check can fail.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

class MenuProbe extends "res://scripts/startup_menu.gd":
	func _transition_to_game() -> void:
		pass

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _save_home := ""
var _xdg_before := ""
var _had_xdg := false


func before_test() -> void:
	_save_home = OS.get_temp_dir().path_join(
		"nml_file_dialogs_%s_%s" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(_save_home)
	_had_xdg = OS.has_environment("XDG_DATA_HOME")
	_xdg_before = OS.get_environment("XDG_DATA_HOME")
	OS.set_environment("XDG_DATA_HOME", _save_home)   # no save lands in the player's real folder
	if OS.get_name() in ["Linux", "FreeBSD"]:
		assert_bool(SaveManager.get_default_save_dir().begins_with(_save_home)).override_failure_message(
			"the test saves are not in their own folder: %s" % SaveManager.get_default_save_dir()).is_true()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	if _had_xdg:
		OS.set_environment("XDG_DATA_HOME", _xdg_before)
	else:
		OS.unset_environment("XDG_DATA_HOME")
	_remove_tree(_save_home)
	_save_home = ""


func _remove_tree(path: String) -> void:
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	for file in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	for dir in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(dir))
	DirAccess.remove_absolute(path)


func _filters_ok(d: FileDialog) -> bool:
	return str(d.filters).contains("*.nml")


func test_browse_files_keeps_the_nml_filter_folder_and_name() -> void:
	_main._on_save_game()
	await _runner.simulate_frames(2)
	var save: SaveGameDialog = _main.save_game_dialog
	save.browse_button.pressed.emit()
	await _runner.simulate_frames(2)
	var d := save.file_dialog
	assert_str(d.ok_button_text).is_equal("Save")
	assert_str(d.cancel_button_text).is_equal("Cancel")
	assert_str(d.current_file).is_equal(save.name_field.text)
	assert_bool(d.visible).is_true()
	assert_int(d.file_mode).is_equal(FileDialog.FILE_MODE_SAVE_FILE)
	assert_int(d.display_mode).is_equal(FileDialog.DISPLAY_LIST)
	assert_bool(_filters_ok(d)).is_true()
	assert_str(d.current_dir).is_equal(SaveManager.get_default_save_dir().replace("\\", "/").trim_suffix("/"))
	assert_bool(d.current_file.begins_with("game_") and d.current_file.ends_with(".nml")).is_true()
	var filename := "browse_%s_%s.nml" % [OS.get_process_id(), Time.get_ticks_usec()]
	d.current_dir = OS.get_user_data_dir()
	d.current_file = filename
	d.get_ok_button().pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(save.visible).is_false()
	assert_bool(d.visible).is_false()
	var path := OS.get_user_data_dir().path_join(filename)
	assert_bool(FileAccess.file_exists(path)).is_true()
	DirAccess.remove_absolute(path)


func test_game_load_dialog_is_an_open_dialog_with_the_nml_filter_and_folder() -> void:
	_main._on_load_game()
	await _runner.simulate_frames(2)
	var d: FileDialog = _main.load_game_dialog
	assert_bool(d.visible).is_true()
	assert_int(d.file_mode).is_equal(FileDialog.FILE_MODE_OPEN_FILE)
	assert_bool(_filters_ok(d)).is_true()
	d.hide()


func test_menu_load_dialog_pins_english_open_cancel_and_the_nml_filter() -> void:
	var menu: Control = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	menu.set_script(MenuProbe)
	add_child(menu)
	await _runner.simulate_frames(2)
	menu._on_load_battle_pressed()
	menu._save_browser.browse_button.pressed.emit()
	var d: FileDialog = menu._save_browser.file_dialog
	assert_int(d.file_mode).is_equal(FileDialog.FILE_MODE_OPEN_FILE)
	assert_str(d.ok_button_text).is_equal("Open")
	assert_str(d.cancel_button_text).is_equal("Cancel")
	assert_bool(_filters_ok(d)).is_true()
	assert_str(d.title).is_equal("Load game")


func test_all_three_dialogs_carry_the_house_theme() -> void:
	assert_object(_main.save_game_dialog.theme).is_same(HouseStyle.theme())
	assert_object(_main.load_game_dialog.theme).is_same(HouseStyle.theme())
	var menu: Control = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	menu.set_script(MenuProbe)
	add_child(menu)
	await _runner.simulate_frames(2)
	menu._on_load_battle_pressed()
	menu._save_browser.browse_button.pressed.emit()
	assert_object(menu._save_browser.file_dialog.theme).is_same(HouseStyle.theme())


func test_inventory_check_names_a_missing_filter() -> void:
	var d := FileDialog.new()
	assert_bool(_filters_ok(d)).is_false()
	d.filters = PackedStringArray(["*.nml ; Niemandsland Save"])
	assert_bool(_filters_ok(d)).is_true()
	d.free()


func test_save_dialog_warns_only_while_saving_the_activation_start() -> void:
	var dialog: SaveGameDialog = _main.save_game_dialog
	_main.save_manager.note_activation_start("Walker")
	_main.save_game_btn.pressed.emit()
	await _runner.simulate_frames(2)
	var warning := dialog.find_child("ActivationWarning", true, false) as Label
	assert_object(warning).is_not_null()
	if warning != null:
		assert_bool(warning.is_visible_in_tree()).is_true()
		assert_int(dialog.size.y).is_less_equal(int(_main.get_viewport().get_visible_rect().size.y))
		assert_str(warning.text).contains("restart").contains("activation").contains("moves")
	dialog.hide()
	_main.save_manager.note_activation_end()
	_main.save_game_btn.pressed.emit()
	await _runner.simulate_frames(2)
	if warning != null:
		assert_bool(warning.is_visible_in_tree()).is_false()
	dialog.hide()


func test_save_opens_on_a_name_without_a_file_browser_or_home_path() -> void:
	_main.save_game_btn.pressed.emit()
	await _runner.simulate_frames(2)
	var dialog: ConfirmationDialog = _main.save_game_dialog
	assert_bool(dialog.visible).is_true()
	assert_bool(dialog is FileDialog).override_failure_message("Save opened the engine file browser").is_false()
	for field: LineEdit in dialog.find_children("*", "LineEdit", true, false):
		if field.is_visible_in_tree():
			assert_bool(field.text.is_absolute_path()).override_failure_message("Save displays an absolute path").is_false()
	dialog.hide()


func _enter_name(field: LineEdit, value: String) -> void:
	field.text = value
	field.text_changed.emit(value)


func test_save_requires_a_name_inside_the_saves_folder() -> void:
	_main.save_game_btn.pressed.emit()
	var dialog: SaveGameDialog = _main.save_game_dialog
	assert_str(dialog.ok_button_text).is_equal("Save")
	assert_str(dialog.cancel_button_text).is_equal("Cancel")
	assert_str(dialog.browse_button.text).is_equal("Browse files…")
	for invalid: String in ["", "  ", ".nml", "..", "../test", "dir\\test", "/tmp/test"]:
		_enter_name(dialog.name_field, invalid)
		assert_bool(dialog.get_ok_button().disabled).override_failure_message("Accepted '%s'" % invalid).is_true()
	_enter_name(dialog.name_field, "Battle 1")
	assert_bool(dialog.get_ok_button().disabled).is_false()
	dialog.get_cancel_button().pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(dialog.visible).is_false()


func test_save_by_name_adds_the_extension_and_checks_before_replacing() -> void:
	var stem := "save_dialog_%s_%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	var path := SaveManager.get_default_save_dir().path_join(stem + ".nml")
	var dialog: SaveGameDialog = _main.save_game_dialog
	_main.save_game_btn.pressed.emit()
	_enter_name(dialog.name_field, stem)
	dialog.name_field.text_submitted.emit(stem)
	await _runner.simulate_frames(2)
	assert_bool(dialog.visible).is_false()
	assert_bool(FileAccess.file_exists(path)).is_true()
	var original := FileAccess.get_file_as_string(path)
	assert_bool(original.is_empty()).is_false()

	_main.opr_army_manager.current_round += 1
	_main.save_game_btn.pressed.emit()
	_enter_name(dialog.name_field, stem)
	dialog.get_ok_button().pressed.emit()
	await _runner.simulate_frames(2)
	var replace := dialog.find_child("ReplaceSave", false, false) as ConfirmationDialog
	assert_bool(replace.visible).is_true()
	assert_str(FileAccess.get_file_as_string(path)).is_equal(original)
	replace.get_cancel_button().pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(dialog.visible).is_true()
	assert_bool(replace.visible).is_false()
	assert_str(FileAccess.get_file_as_string(path)).is_equal(original)
	_enter_name(dialog.name_field, stem + ".nml")
	dialog.get_ok_button().pressed.emit()
	replace.get_ok_button().pressed.emit()
	assert_bool(dialog.visible).is_false()
	assert_str(FileAccess.get_file_as_string(path)).is_not_equal(original)
	DirAccess.remove_absolute(path)
