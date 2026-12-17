extends GdUnitTestSuite
## The ready-made table is gone: no layout picker or map editor entry offers it, and a saved setup or pending
## table naming it falls back to the auto-generated layout with one log line.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SETUP_KEY := "niemandsland/pending_table_setup"
const LAYOUT_KEY := "niemandsland/pending_table_layout"
const HARNESS_KEY := "niemandsland/harness_mode"
const REMOVED_LOG := "The Ruined Borderland table was removed; an auto-generated table is used instead."
const MAX_FRAMES := 900


class LineLogger extends Logger:
	var lines: PackedStringArray = PackedStringArray()

	func _log_message(message: String, _error: bool) -> void:
		lines.append(message.strip_edges())


var _roots: Array
var _prev: Dictionary = {}


func before_test() -> void:
	for key: String in [SETUP_KEY, LAYOUT_KEY, HARNESS_KEY]:
		_prev[key] = ProjectSettings.get_setting(key, null)
	ProjectSettings.set_setting(HARNESS_KEY, false)
	ProjectSettings.set_setting(SETUP_KEY, {"size": Vector2(6, 4), "biome": "urban_ruins"})
	_roots = E2EBoot.root_children(get_tree())


func after_test() -> void:
	for key: String in _prev:
		ProjectSettings.set_setting(key, _prev[key])
	E2EBoot.free_stray_root_nodes(get_tree(), _roots)


func _boot() -> Node:
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	var frames := 0
	while not main.get_node("UI").visible and frames < MAX_FRAMES:
		await runner.simulate_frames(10, 100)
		frames += 10
	return main


func test_no_layout_picker_or_editor_entry_offers_the_removed_table() -> void:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(Vector2(6, 4), "gf")
	assert_bool(layout.offers("theme")).override_failure_message("SetupLayout still offers the removed way").is_false()
	assert_bool(layout.choose("theme")).override_failure_message("SetupLayout still chooses the removed way").is_false()
	var step: Control = auto_free((load("res://scripts/setup_layout_step.gd") as GDScript).new())
	step.size = Vector2(1920, 1080)
	add_child(step)
	step.call("setup", layout, ["Grimdark Future", "Urban ruins", "72 × 48 in", "Two players, one screen"])
	assert_object(step.find_child("Way_theme", true, false)).override_failure_message("a layout card still stands").is_null()
	var offered: Array = step.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text) \
		+ step.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	assert_bool(offered.any(func(t: String) -> bool: return t.contains("Ruined Borderland"))) \
		.override_failure_message("a layout card still names it: %s" % [offered]).is_false()
	var editor: Control = auto_free((load("res://scenes/map_layout.tscn") as PackedScene).instantiate())
	add_child(editor)
	assert_object(editor.find_child("ThemeBorderlandBtn", true, false)).override_failure_message("the editor still has the entry").is_null()
	var texts: Array = editor.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text) \
		+ editor.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	assert_bool(texts.any(func(t: String) -> bool: return t.contains("Ruined Borderland"))) \
		.override_failure_message("the editor still names it").is_false()


func test_a_saved_setup_naming_it_falls_back_to_auto_generated_with_one_log_line() -> void:
	ProjectSettings.set_setting(LAYOUT_KEY, {"theme": "ruined_borderland"})
	var logger := LineLogger.new()
	OS.add_logger(logger)
	var main := await _boot()
	OS.remove_logger(logger)
	var matches: Array = Array(logger.lines).filter(func(l: String) -> bool: return l == REMOVED_LOG)
	assert_int(matches.size()).override_failure_message("log lines:\n%s" % ["\n".join(logger.lines)]).is_equal(1)
	assert_int(main.map_layout_editor.placed_pieces.size()).override_failure_message("the auto-generated table is empty").is_greater(0)
	assert_int(main.map_layout_editor.grid_cells.size()).is_greater(0)
	assert_object(ProjectSettings.get_setting(LAYOUT_KEY, null)).override_failure_message("not cleared").is_null()
