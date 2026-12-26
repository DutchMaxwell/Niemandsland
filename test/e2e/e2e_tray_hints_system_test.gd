extends GdUnitTestSuite
## The table's hints that cite a rules book follow the system the table plays, whichever way the table got it: picked in the
## table setup, picked at the table, loaded from a save, taken from the first imported list or from the host. Over the real
## scenes/main.tscn, because the hints are built once in main's own _ready, before any of those ways has run.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SETUP_KEY := "niemandsland/pending_table_setup"
const SAVE_PATH := "user://e2e_tray_hints_system.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _setup_backup: Variant


func before_test() -> void:
	_setup_backup = ProjectSettings.get_setting(SETUP_KEY, null)
	_root_before = E2EBoot.root_children(get_tree())


func after_test() -> void:
	ProjectSettings.set_setting(SETUP_KEY, _setup_backup)
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _boot(system: String = "") -> void:
	E2EBoot.arm_harness_mode()
	ProjectSettings.set_setting(SETUP_KEY, {} if system.is_empty() else {"system": system})
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func _army(abbrev: String) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Hint List"
	army.game_system_abbrev = abbrev
	return army


## The hints the table builds that name a book: the 6s re-roll chip, the modifier stepper and, once an army is seated,
## Start Deployment.
func _hints() -> Array[String]:
	var out: Array[String] = [
		(_main._reroll_buttons[DiceRules.RerollMode.SIXES] as Button).tooltip_text,
		(_main._modifier_value_label as Label).tooltip_text,
	]
	for button: Button in _main.find_children("*", "Button", true, false):
		if button.text == "Start Deployment" and not button.is_queued_for_deletion():
			out.append(button.tooltip_text)
	return out


func _assert_hints_cite(system: String, way: String, count: int = 2) -> void:
	var want := OPRApiClient.rules_cite(system)
	var hints := _hints()
	assert_int(hints.size()).override_failure_message("%s: a hint is missing" % way).is_equal(count)
	for hint: String in hints:
		assert_bool(hint.contains(want + ")") or hint.contains(want + ":")) \
			.override_failure_message("%s: the hint does not cite %s: %s" % [way, want, hint]).is_true()


func test_the_hints_cite_the_system_of_the_table_setup() -> void:
	await _boot("aofr")
	_assert_hints_cite("aofr", "table setup")


func test_the_hints_follow_a_pick_at_the_table() -> void:
	await _boot()
	_assert_hints_cite("gf", "nothing picked")
	assert_bool(_main.set_table_system("gff", "test")).is_true()
	_assert_hints_cite("gff", "picked at the table")


func test_the_hints_follow_a_loaded_game() -> void:
	await _boot("aof")
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	assert_bool(_main.set_table_system("aofs", "test")).is_true()
	assert_int(await _main.save_manager.load_game(SAVE_PATH)).is_equal(OK)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aof", "loaded game")


## A save without a system key resolves it from its lists: nothing sets the table's system then.
func test_the_hints_follow_the_lists_of_a_save_without_a_system() -> void:
	await _boot()
	_main.opr_army_manager.armies[1] = _army("aof")
	_main.save_manager.load_completed.emit(0)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aof", "lists of a loaded game", 3)


func test_the_hints_follow_the_first_imported_list() -> void:
	await _boot()
	await _main._on_opr_army_imported(_army("aofs"), 1, false)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aofs", "first list", 3)


func test_the_hints_follow_the_hosts_table() -> void:
	await _boot("gf")
	_main._on_remote_table_settings_changed({"game_system": "aofr"})
	_assert_hints_cite("aofr", "host's table")
