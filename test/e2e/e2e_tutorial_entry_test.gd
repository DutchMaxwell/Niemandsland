extends GdUnitTestSuite
## E2E — tutorial entry routing (fix/tutorial-entry).
##
## WHY A REAL BOOT. --import does not compile main.gd, and no unit-level suite loads it
## either (test/startup_menu_test.gd only exercises startup_menu.gd) — so a static check
## can never prove which tutorial the startup menu's single TUTORIAL entry actually routes
## to at runtime. This suite arms the exact ProjectSettings flags
## StartupMenu._arm_tutorial_flags() sets, boots the REAL res://scenes/main.tscn, and reads
## the live Main node to confirm which track/lesson/board _ready() actually chose — plus
## the identity battle-log line a human tester relies on to answer the same question
## in-game.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _before: Array
var _saved_tutorial_mode: Variant
var _saved_tutorial_lesson: Variant
var _piece: Node3D


func before_test() -> void:
	_before = Boot.root_children(get_tree())
	# Process-global ProjectSettings — save whatever this suite is about to overwrite so a
	# later suite never inherits tutorial_mode still armed.
	_saved_tutorial_mode = ProjectSettings.get_setting("niemandsland/tutorial_mode", false)
	_saved_tutorial_lesson = ProjectSettings.get_setting("niemandsland/tutorial_lesson", "")


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/tutorial_mode", _saved_tutorial_mode)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson", _saved_tutorial_lesson)
	Boot.free_stray_root_nodes(get_tree(), _before)
	_piece = null
	_main = null
	_runner = null


## The pending load is deferred even when the director is disabled. Let it finish
## before teardown frees the scene and its save manager.
func _finish_board_load() -> void:
	var count: int = await _main.save_manager.load_completed
	assert_int(count).is_greater(0)
	await Boot.settle(get_tree())


func _click_pointer(vp: Viewport, c: Control) -> void:
	var at := c.get_global_rect().get_center()
	Boot.motion_canvas(vp, at)
	await get_tree().process_frame
	await get_tree().process_frame
	var under := vp.gui_get_hovered_control()
	assert_bool(under == c or (under != null and c.is_ancestor_of(under))).override_failure_message(
		"control '%s' is covered at %s by %s" % [c.name, at, under.get_path() if under != null else "nothing"]).is_true()
	Boot.click_canvas(vp, at, true)
	await get_tree().process_frame
	Boot.click_canvas(vp, at, false)
	for _i in 3:
		await get_tree().process_frame


func _wait_until(cond: Callable, ms := 8000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func test_tutorial_entry_routes_to_the_bundled_board_and_logs_it(timeout := 60000) -> void:
	# Arm the same flags StartupMenu._arm_tutorial_flags() sets. Must happen BEFORE the
	# scene is instantiated: main.gd reads-and-clears both settings synchronously inside
	# _ready() (the tutorial path takes the same chooser/intro-skip seam as harness_mode,
	# see main.gd's `if harness_mode or _tutorial_mode:`).
	ProjectSettings.set_setting("niemandsland/tutorial_mode", true)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson", "")

	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()

	# ASSERT IMMEDIATELY — BEFORE any frame simulation. scene_runner() mounts the scene with
	# a plain add_child(), which runs Main._ready() synchronously (no `await` precedes the
	# tutorial block), so _tutorial_mode / _tutorial_start_lesson / _tutorial_board_pending
	# and the battle-log identity line are already set right here. The bundled board itself
	# (two real armies, ~54 minis, real model loading) is only QUEUED at this point via
	# call_deferred("_load_pending_battle", ...) — it has not started. Simulating frames
	# before reading these would let that load actually begin, before the director is disabled.
	assert_bool(_main._tutorial_mode).is_true()
	assert_str(_main._tutorial_start_lesson).is_equal("")
	# Load-bearing: only true when _ready() routed the pending load to
	# TutorialDirector.BOARD_PATH — i.e. the boot really landed on the OLD bundled tutorial
	# board, not on no board / some other board.
	assert_bool(_main._tutorial_board_pending) \
		.override_failure_message("the boot did not route the pending load to the bundled tutorial board") \
		.is_true()
	assert_bool(ArmyImportFlow.tutorial_table(_main)) \
		.override_failure_message("the boot did not mark the table as the lessons' own board") \
		.is_true()

	var log_text := ""
	for e in _main.battle_log.entries():
		log_text += str((e as Dictionary)["text"]) + "\n"
	assert_str(log_text) \
		.override_failure_message("no battle-log line names which tutorial was loaded (log: %s)" % log_text.strip_edges()) \
		.contains("Tutorial started")
	assert_str(log_text).contains("tool track")

	# Disable the director before the deferred board load starts.
	_main._tutorial_mode = false

	await _finish_board_load()


func test_chapter_picker_logs_the_lesson_name(timeout := 60000) -> void:
	ProjectSettings.set_setting("niemandsland/tutorial_mode", true)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson", "T-09a")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	SoloHarness.tutorial_mode(_main, false)
	var log_text := ""
	for entry in _main.battle_log.entries():
		log_text += str(entry.text) + "\n"
	assert_str(log_text).contains("Casual terrain").not_contains("T-09a")
	await _finish_board_load()


## Records what the autosave gate would write instead of writing it. The gate itself runs for real,
## but nothing ever reaches the save directory, not even on a red run against an unfixed main.gd
## (that run would otherwise overwrite the oldest of the machine's real autosave slots).
class RecordingSaveManager extends Node:
	var saved_paths: Array = []

	func save_game(path: String) -> Error:
		saved_paths.append(path)
		return OK


## Boots the real main scene on the tutorial path (director kept out, as in the test above) and
## points its real AutosaveController at a recorder, with something worth saving on the table.
func _boot_tutorial_with_recorder() -> RecordingSaveManager:
	ProjectSettings.set_setting("niemandsland/tutorial_mode", true)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	var recorder: RecordingSaveManager = auto_free(RecordingSaveManager.new())
	var autosave := SoloHarness.autosave(_main)
	autosave._save_manager = recorder
	autosave.test_slot_dir = "user://"
	# The gate's "empty table stays silent" rule must not be what keeps the save out: one placed piece.
	_piece = Node3D.new()
	_piece.add_to_group("selectable")
	_main.object_manager.add_child(_piece)
	assert_bool(autosave._has_content()).is_true()
	return recorder


func test_the_tutorial_never_autosaves_into_a_real_slot(timeout := 60000) -> void:
	var recorder := _boot_tutorial_with_recorder()
	var autosave := SoloHarness.autosave(_main)
	var fired: Array = []
	autosave.autosaved.connect(func(path: String) -> void: fired.append(path))

	assert_bool(autosave._lesson_paused) \
		.override_failure_message("the tutorial did not pause autosave: its board would land in a real slot") \
		.is_true()
	autosave._try_autosave("periodic")
	autosave._try_autosave("round")
	assert_array(recorder.saved_paths) \
		.override_failure_message("a tutorial autosave was written to %s" % [recorder.saved_paths]) \
		.is_empty()
	assert_array(fired).is_empty()

	SoloHarness.tutorial_mode(_main, false)
	_piece.free()
	await _finish_board_load()


func test_finishing_the_tutorial_gives_the_table_its_autosave_back(timeout := 60000) -> void:
	var recorder := _boot_tutorial_with_recorder()
	var autosave := SoloHarness.autosave(_main)
	assert_bool(autosave._lesson_paused).is_true()

	# "The table is yours. Play on!": from here it is the player's game, so autosave runs again.
	SoloHarness.tutorial_finished(_main, true)
	assert_bool(autosave._lesson_paused) \
		.override_failure_message("autosave stayed paused after the tutorial ended: the played-on game has no safety net") \
		.is_false()
	# Positive control for the test above: the same recorder DOES see a save once the gate is open.
	autosave._try_autosave("periodic")
	assert_int(recorder.saved_paths.size()).is_equal(1)

	_piece.free()
	await _finish_board_load()


## Stands in for SaveManager on the in-game Load path: records the path and loads nothing, so the
## test reads the autosave gate right after the handler, with the queued tutorial board load untouched.
class StubLoader extends Node:
	var loaded_paths: Array = []

	func load_game(path: String, _prepare_models: Callable = Callable()) -> Error:
		loaded_paths.append(path)
		return OK


func test_loading_an_own_save_mid_tutorial_gives_it_autosave_back(timeout := 60000) -> void:
	var recorder := _boot_tutorial_with_recorder()
	var autosave := SoloHarness.autosave(_main)
	assert_bool(autosave._lesson_paused).is_true()

	# The player picks one of their own saves in the in-game Load dialog while the tutorial still runs.
	# That loaded game is theirs whether or not the tutorial goes on, so it keeps its safety net.
	var own_save := "user://saves/my_battle.nml"
	var real_manager: Node = _main.save_manager
	var loader: StubLoader = auto_free(StubLoader.new())
	_main.save_manager = loader
	await SoloHarness.load_file(_main, own_save)
	_main.save_manager = real_manager
	assert_array(loader.loaded_paths).is_equal([own_save])
	assert_bool(autosave._lesson_paused) \
		.override_failure_message("autosave stayed paused on the player's own save loaded mid-tutorial") \
		.is_false()
	autosave._try_autosave("periodic")
	assert_int(recorder.saved_paths.size()).is_equal(1)

	SoloHarness.tutorial_mode(_main, false)
	_piece.free()
	await _finish_board_load()


func test_unavailable_models_main_menu_returns_to_menu(timeout := 60000) -> void:
	ProjectSettings.set_setting("niemandsland/tutorial_mode", true)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	var library: ModelLibrary = _main.opr_army_manager.model_library
	library.apply_manifest_text('{"models":{}}')
	await Boot.settle(get_tree())
	var prompt: PromptCard
	for child in _main.get_children():
		if child is PromptCard and child.title == "Miniatures unavailable":
			prompt = child as PromptCard
	assert_object(prompt).override_failure_message("Miniatures unavailable card did not open").is_not_null()
	if prompt == null:
		return
	assert_str(prompt.cancel_button.text).is_equal("Main menu")
	await _click_pointer(_main.get_viewport(), prompt.cancel_button)
	assert_bool(await _wait_until(func() -> bool:
		return get_tree().current_scene != null and str(get_tree().current_scene.scene_file_path).ends_with("scenes/startup_menu.tscn"))).override_failure_message(
			"Main menu did not switch to the menu scene").is_true()
	if is_instance_valid(library):
		library.apply_manifest_text(FileAccess.get_file_as_string(ModelLibrary.BUNDLED_MANIFEST_PATH))
	var menu := get_tree().current_scene
	if menu != null:
		menu.queue_free()
	await get_tree().process_frame


func test_unavailable_models_hold_the_board_until_retry(timeout := 60000) -> void:
	ProjectSettings.set_setting("niemandsland/tutorial_mode", true)
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	var library: ModelLibrary = _main.opr_army_manager.model_library
	library.apply_manifest_text('{"models":{}}')
	await Boot.settle(get_tree())
	var prompt: PromptCard
	for child in _main.get_children():
		if child is PromptCard and child.title == "Miniatures unavailable":
			prompt = child
	assert_object(prompt).is_not_null()
	if prompt == null:
		return
	assert_bool(_main.opr_army_manager.game_units.is_empty()).is_true()
	assert_object(_main.get_node_or_null("TutorialDirector")).is_null()
	assert_str(prompt.cancel_button.text).is_equal("Main menu")
	library.apply_manifest_text(FileAccess.get_file_as_string(ModelLibrary.BUNDLED_MANIFEST_PATH))
	SoloHarness.tutorial_mode(_main, false)
	prompt.ok_button.pressed.emit()
	await _finish_board_load()
	# The base itself can have an ArrayMesh. Check the fallback body's sphere directly.
	for unit: GameUnit in _main.opr_army_manager.get_all_game_units():
		for model in unit.models:
			for child in model.node.get_children():
				if child is MeshInstance3D:
					assert_bool(child.mesh is SphereMesh).override_failure_message(unit.get_name()).is_false()
