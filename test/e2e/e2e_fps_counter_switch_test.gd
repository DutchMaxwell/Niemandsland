extends GdUnitTestSuite
## E2E: the top-centre FPS/Objects/zoom chip is off by default from 0.3.16; the Settings >
## Display toggle "Show FPS counter" shows it live and persists through GraphicsSettings.
## The Game School hide/exit restore is pinned by e2e_game_school_ch1_test.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const TOGGLE_LABEL := "Show FPS counter"
const SETTING_FIELD := "show_fps_counter"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _had_setting := false
var _saved_setting := false


func _has_setting(obj: Object) -> bool:
	for p: Dictionary in obj.get_property_list():
		if str(p.get("name", "")) == SETTING_FIELD:
			return true
	return false


func before_test() -> void:
	_had_setting = _has_setting(GraphicsSettings)
	_saved_setting = bool(GraphicsSettings.get(SETTING_FIELD)) if _had_setting else false
	if _had_setting:
		GraphicsSettings.set(SETTING_FIELD, false)
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	if _had_setting:
		GraphicsSettings.set(SETTING_FIELD, _saved_setting)
		GraphicsSettings.save_settings()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _toggle() -> CheckButton:
	var page: Node = (_main.lighting_panel as Node)._page("Display")
	for n: Node in page.find_children("*", "CheckButton", true, false):
		if (n as Button).text == TOGGLE_LABEL:
			return n as CheckButton
	return null


func test_fresh_profile_defaults_to_off_and_persists_round_trip() -> void:
	var fresh: Object = (GraphicsSettings.get_script() as Script).new()
	var exists := _has_setting(fresh)
	var default_val := bool(fresh.get(SETTING_FIELD)) if exists else true
	fresh.free()
	(
		assert_bool(exists)
		. override_failure_message("GraphicsSettings has no %s field" % SETTING_FIELD)
		. is_true()
	)
	(
		assert_bool(default_val)
		. override_failure_message("fresh profile must default %s to false" % SETTING_FIELD)
		. is_false()
	)
	if not exists:
		return
	GraphicsSettings.set(SETTING_FIELD, true)
	GraphicsSettings.save_settings()
	GraphicsSettings.set(SETTING_FIELD, false)
	GraphicsSettings.load_settings()
	(
		assert_bool(bool(GraphicsSettings.get(SETTING_FIELD)))
		. override_failure_message("%s did not persist across save/load" % SETTING_FIELD)
		. is_true()
	)
	GraphicsSettings.set(SETTING_FIELD, false)
	GraphicsSettings.save_settings()
	GraphicsSettings.set(SETTING_FIELD, true)
	GraphicsSettings.load_settings()
	(
		assert_bool(bool(GraphicsSettings.get(SETTING_FIELD)))
		. override_failure_message("%s=false did not persist across save/load" % SETTING_FIELD)
		. is_false()
	)


func test_chip_is_hidden_by_default_and_the_display_toggle_shows_it_live() -> void:
	(
		assert_bool(_main.performance_label.is_visible_in_tree())
		. override_failure_message("FPS chip visible on a fresh profile")
		. is_false()
	)
	(
		assert_bool(_had_setting)
		. override_failure_message("GraphicsSettings has no %s field" % SETTING_FIELD)
		. is_true()
	)
	if not _had_setting:
		return
	var toggle := _toggle()
	var page: Node = (_main.lighting_panel as Node)._page("Display")
	(
		assert_object(toggle)
		. override_failure_message("Settings > Display has no '%s' toggle" % TOGGLE_LABEL)
		. is_not_null()
	)
	if toggle == null:
		return
	assert_bool(page.is_ancestor_of(toggle)).is_true()
	(
		assert_bool(toggle.button_pressed)
		. override_failure_message("toggle does not show the saved off state")
		. is_false()
	)
	var help: Dictionary = _main.lighting_panel.get_script().get_script_constant_map().get(
		"HELP", {}
	)
	(
		assert_str(str(help.get(TOGGLE_LABEL, "")))
		. override_failure_message("no HELP line for '%s'" % TOGGLE_LABEL)
		. is_not_empty()
	)
	toggle.button_pressed = true
	await _runner.simulate_frames(2)
	(
		assert_bool(GraphicsSettings.show_fps_counter)
		. override_failure_message("toggle did not update GraphicsSettings")
		. is_true()
	)
	(
		assert_bool(_main.performance_label.is_visible_in_tree())
		. override_failure_message("toggling ON did not show the FPS chip live")
		. is_true()
	)
	var cfg := ConfigFile.new()
	assert_int(cfg.load("user://graphics_settings.cfg")).is_equal(OK)
	(
		assert_bool(bool(cfg.get_value("graphics", SETTING_FIELD, false)))
		. override_failure_message("toggling ON did not save to config")
		. is_true()
	)
	toggle.button_pressed = false
	await _runner.simulate_frames(2)
	assert_bool(GraphicsSettings.show_fps_counter).is_false()
	(
		assert_bool(_main.performance_label.is_visible_in_tree())
		. override_failure_message("toggling OFF did not hide the FPS chip live")
		. is_false()
	)
