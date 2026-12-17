extends GdUnitTestSuite
## The back button of the table setup with a REAL mouse click at its centre (no pressed.emit): from Play
## Online, from Solo and in the local table's own chooser, and from the setup's inner pages. The inner pages
## used to lay a full-window Control over the header, which swallowed the click; only Esc got out.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MANIFEST := {"alien_hives": {"name": "Alien Hives", "lists": [{"points": 3000, "file": "a.json"}]}}

var _original_size: Vector2i
var _menu: Control
var _main_runner: GdUnitSceneRunner
var _saved_setup: Variant
var _saved_load: Variant
var _saved_harness: Variant


func before_test() -> void:
	_original_size = get_tree().root.size
	_saved_setup = ProjectSettings.get_setting("niemandsland/pending_table_setup", null)
	_saved_load = ProjectSettings.get_setting("niemandsland/pending_load_path", "")
	_saved_harness = ProjectSettings.get_setting("niemandsland/harness_mode", false)


func after_test() -> void:
	if is_instance_valid(_menu):
		_menu.queue_free()
	_menu = null
	ProjectSettings.set_setting("niemandsland/pending_table_setup", _saved_setup)
	ProjectSettings.set_setting("niemandsland/pending_load_path", _saved_load)
	ProjectSettings.set_setting("niemandsland/harness_mode", _saved_harness)
	get_tree().root.size = _original_size
	for _i in 3:
		await get_tree().process_frame


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _new_menu(window: Vector2i) -> Control:
	get_tree().root.size = window
	await _frames(1)
	_menu = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	add_child(_menu)
	_menu.setup_lists = false
	_menu.online_hub_lists = false
	await _frames(2)
	return _menu


func _open_from_play_online(window: Vector2i = Vector2i(1920, 1080)) -> TableSizeDialog:
	var menu := await _new_menu(window)
	menu._open_online_hub()
	await _frames(1)
	var hub := menu.view.page_open as OnlineHub
	assert_object(hub).is_not_null()
	hub.prepare_button.pressed.emit()
	await _frames(3)
	var dialog := menu._table_setup as TableSizeDialog
	assert_object(dialog).is_not_null()
	return dialog


func _open_from_solo(window: Vector2i = Vector2i(1280, 720)) -> TableSizeDialog:
	var menu := await _new_menu(window)
	menu._on_start_battle_pressed()
	await _frames(3)
	var dialog := menu._table_setup as TableSizeDialog
	assert_object(dialog).is_not_null()
	if dialog != null:
		dialog.opponent.set_manifest(MANIFEST)
		dialog.opponent.choose_who("solo")
	await _frames(1)
	return dialog


## One visible back button, the other one hidden (flat below 900 px of height, bordered from there).
func _visible_back(dialog: TableSizeDialog) -> Button:
	var flat := dialog._back.is_visible_in_tree()
	var wide := dialog._back_wide.is_visible_in_tree()
	assert_bool(flat != wide).override_failure_message("the setup must show exactly one back button").is_true()
	if wide:
		return dialog._back_wide.get_child(0) as Button
	return dialog._back


## A real left press and release through the root viewport (the embedded window receives it from there).
func _click_back(dialog: TableSizeDialog) -> void:
	var button := _visible_back(dialog)
	var at := button.get_global_rect().get_center()
	var root := get_tree().root
	var screen: Vector2 = root.get_screen_transform() * (Vector2(dialog.position) + dialog.get_final_transform() * at)
	var motion := InputEventMouseMotion.new()
	motion.position = screen
	motion.global_position = screen
	root.push_input(motion)
	await get_tree().process_frame
	var under := dialog.gui_get_hovered_control()
	assert_bool(under == button or (under != null and button.is_ancestor_of(under))).override_failure_message(
		"the back button is covered at %s by %s" % [at, under.get_path() if under != null else "nothing"]).is_true()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = screen
		event.global_position = screen
		root.push_input(event)
	await _frames(4)


func test_the_back_button_closes_the_setup_from_play_online() -> void:
	var dialog := await _open_from_play_online()
	await _click_back(dialog)
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu.view.visible).is_true()
	assert_bool(_menu.view.page_open is OnlineHub).is_true()


func test_the_back_button_closes_the_setup_from_play_online_on_its_who_page() -> void:
	var dialog := await _open_from_play_online()
	dialog._show_state("who")
	await _frames(2)
	await _click_back(dialog)
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu.view.visible).is_true()
	assert_bool(_menu.view.page_open is OnlineHub).is_true()


func test_the_back_button_closes_the_setup_from_solo() -> void:
	var dialog := await _open_from_solo()
	await _click_back(dialog)
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu.view.visible).is_true()
	assert_bool(_menu.view.page_open is OnlineHub).is_false()


func test_the_back_button_closes_the_setup_from_solo_on_its_layout_page() -> void:
	var dialog := await _open_from_solo()
	dialog._show_state("layout")
	await _frames(2)
	await _click_back(dialog)
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu.view.visible).is_true()


func test_keyboard_focus_and_enter_close_the_setup_from_an_inner_page() -> void:
	var dialog := await _open_from_play_online()
	dialog._show_state("who")
	await _frames(2)
	var button := _visible_back(dialog)
	button.grab_focus()
	await _frames(1)
	assert_bool(button.has_focus()).override_failure_message("the back button did not take focus").is_true()
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = pressed
		dialog.push_input(event)
	await _frames(4)
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu.view.visible).is_true()
	assert_bool(_menu.view.page_open is OnlineHub).is_true()


func test_the_back_button_closes_the_local_tables_chooser() -> void:
	get_tree().root.size = Vector2i(1280, 720)
	var before := E2EBoot.root_children(get_tree())
	ProjectSettings.set_setting("niemandsland/pending_table_setup", null)
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	ProjectSettings.set_setting("niemandsland/harness_mode", false)
	_main_runner = scene_runner(E2EBoot.MAIN_SCENE)
	await _frames(8)
	var dialog: TableSizeDialog = null
	for child in _main_runner.scene().get_children():
		if child is TableSizeDialog:
			dialog = child
	assert_object(dialog).override_failure_message("the local table did not open its chooser").is_not_null()
	if dialog == null:
		E2EBoot.free_stray_root_nodes(get_tree(), before)
		return
	await _click_back(dialog)
	assert_bool(dialog.visible).override_failure_message("the chooser stayed open").is_false()
	E2EBoot.free_stray_root_nodes(get_tree(), before)
	_main_runner = null
