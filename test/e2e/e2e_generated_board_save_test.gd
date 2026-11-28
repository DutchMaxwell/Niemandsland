extends GdUnitTestSuite
## GEN-10: a generated board survives save and load on the real scenes/main.tscn - the save carries the board's record
## in the table block (the same block a joining peer gets), the load lays it again; a save without one takes a
## standing board away. Red before the step: the load left the table without its board.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE_PATH := "user://e2e_generated_board_save.nml"
const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.table.setup_table(Vector2(4, 4))


func after_test() -> void:
	var look: Variant = _main.get("_board_look")
	if is_instance_valid(look):   # the board leaves while the table is alive
		(look as Node).queue_free()
		await get_tree().process_frame
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _drop_board() -> void:
	(_main.get("_board_look") as Node).queue_free()
	await get_tree().process_frame
	assert_dict(_main.generated_board()).is_empty()


@warning_ignore('unused_parameter')
func test_a_saved_board_is_on_the_table_after_the_load(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	assert_bool(_main.apply_generated_board(BOARD)).is_true()
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	await _drop_board()
	await _main.save_manager.load_game(SAVE_PATH)
	await get_tree().process_frame
	var board: Dictionary = _main.generated_board()
	assert_str(GeneratedBoard.code(board)).is_equal("TW-1-42")
	assert_str(str(board.get("digest", ""))).is_equal(BOARD["digest"])
	assert_bool(AiActRecorder.tiers_of_board(board).has("tiers")).override_failure_message("the core gets no ledges").is_true()


@warning_ignore('unused_parameter')
func test_a_save_without_a_board_loads_flat(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	var table_block: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH)) as Dictionary).get("table", {})
	assert_bool(table_block.has("generated_board")).override_failure_message("a flat table wrote a board key").is_false()
	assert_bool(_main.apply_generated_board(BOARD)).is_true()
	await _main.save_manager.load_game(SAVE_PATH)
	await get_tree().process_frame
	assert_dict(_main.generated_board()).is_empty()


## Rewrites the saved board's record: `changes` replace its keys, a null value drops the key.
func _edit_saved_board(changes: Dictionary) -> void:
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	var record: Dictionary = state["table"]["generated_board"]
	for key: String in changes:
		if changes[key] == null:
			record.erase(key)
		else:
			record[key] = changes[key]
	FileAccess.open(SAVE_PATH, FileAccess.WRITE).store_string(JSON.stringify(state, "\t"))


## GEN-11: a save whose board digest is not this build's board and that carries no layout (a save before GEN-15) ->
## the board is NOT laid (and the line is logged).
@warning_ignore('unused_parameter')
func test_a_board_with_a_foreign_digest_is_not_laid(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	assert_bool(_main.apply_generated_board(BOARD)).is_true()
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	_edit_saved_board({"digest": "0000000000000000", "layout": null})
	var loaded: Array = []
	_main.save_manager.load_completed.connect(func(_n: int) -> void: loaded.append(true), CONNECT_ONE_SHOT)
	await _main.save_manager.load_game(SAVE_PATH)
	await get_tree().process_frame
	assert_int(loaded.size()).override_failure_message("the load itself was refused").is_equal(1)
	assert_dict(_main.generated_board()).override_failure_message("a foreign board was laid").is_empty()


## GEN-15, the layout fallback: a save whose seed this build makes into another board (the generator moved - planted
## here by naming seed 43 over seed 42's board) still loads seed 42's board, from the layout the save carries: the
## core's ledges are seed 42's, not seed 43's. Red before GEN-15: the board was refused (no layout in the save).
@warning_ignore('unused_parameter')
func test_a_foreign_board_is_laid_from_the_layout_the_save_carries(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	assert_bool(_main.apply_generated_board(BOARD)).is_true()
	var want := JSON.stringify(AiActRecorder.tiers_of_board(_main.generated_board()))
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	_edit_saved_board({"seed": 43})
	await _drop_board()
	await _main.save_manager.load_game(SAVE_PATH)
	await get_tree().process_frame
	var board: Dictionary = _main.generated_board()
	assert_bool(board.get("from_layout", false)).override_failure_message("not laid from the layout: %s" % str(board.keys())).is_true()
	var got := JSON.stringify(AiActRecorder.tiers_of_board(board))
	assert_str(got.sha256_text()).override_failure_message("the core does not get seed 42's board").is_equal(want.sha256_text())
	var seed_43 := JSON.stringify(AiActRecorder.tiers_of_board({"seed": 43, "theme": "deepworks"}))
	assert_str(got.sha256_text()).override_failure_message("the plant proved nothing").is_not_equal(seed_43.sha256_text())
