extends GdUnitTestSuite
## A game saved during deployment against the computer comes back with the sides as they were drawn: the file carries the
## computer's edge, and the drawn axis and zone colours follow from it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/roll_off_facade.gd")
const SAVE := "user://loaded_deployment_sides_test.nml"
const NEXT := "user://loaded_deployment_sides_next_test.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _system_before: String


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	SoloController.ai_deploy_edge = "pos_z"   # what the table before this one left behind
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_system_before = _main.opr_army_manager.table_system


func after_test() -> void:
	if is_instance_valid(_main):
		_main.opr_army_manager.table_system = _system_before
	SoloController.mission_reset("end", {})
	SoloController.ai_deploy_edge = ""
	for path in [SAVE, NEXT]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The computer on `ai_slot`; the human picks a side as the roll-off winner does ("swap", or an edge name).
func _pick(ai_slot: int, choice: String) -> void:
	_main.terrain_overlay.set_deployment_colors_flipped(false)
	_main._solo_deploy_fsm = {"phase": "side", "winner_is_ai": false, "w": 1.8, "d": 1.2, "objectives": [], "seed": 17}
	SoloHarness.start(_main, [ai_slot], 3 - ai_slot)
	var roll := Facade.new(_main)
	if choice == "swap":
		await roll.pick_side(true)
		return
	_main.table.setup_table(Vector2(6, 4))
	_main.opr_army_manager.table_system = "aofs"
	await roll.pick_edge(choice)


func _save(path: String, edit: Callable = Callable()) -> void:
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	if edit.is_valid():
		var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		edit.call(state)
		var out := FileAccess.open(path, FileAccess.WRITE)
		out.store_string(JSON.stringify(state))
		out.close()


func _open(path: String) -> void:
	await SoloHarness.load_file(_main, path)
	await _runner.simulate_frames(4)


## What a fresh program draws before any file is opened.
func _draw_as_a_fresh_program() -> void:
	_main.terrain_overlay.set_deployment_axis("z")
	_main.terrain_overlay.set_deployment_colors_flipped(false)
	_main._sync_loaded_zone_check()
	SoloController.ai_deploy_edge = ""


func _drawn() -> Array:
	return [str(_main.terrain_overlay.deployment_axis), bool(_main.terrain_overlay.deployment_colors_flipped),
		bool(_main.deployment_flip_check.button_pressed)]


## The warning for a unit of player `pid` standing by the named table edge.
func _warning_at(pid: int, edge: String) -> String:
	var half: Vector2 = _main.table.table_size * 0.3048 / 2.0
	var at := Vector3.ZERO
	var toward := -1.0 if edge.begins_with("neg_") else 1.0
	if edge.ends_with("x"):
		at.x = toward * (half.x - 0.15)
	else:
		at.z = toward * (half.y - 0.15)
	var unit := E2EBoot.make_unit(_main, pid, "warned_%s" % edge, [at])
	return _main.table_deploy_break(unit)


@warning_ignore("unused_parameter")
func test_the_drawn_sides_come_back(ai_slot: int, choice: String, human_edge: String, flipped: bool, test_parameters := [
	[2, "swap", "pos_z", true],
	[1, "swap", "neg_z", true],
	[2, "neg_z", "neg_z", false],
	[2, "pos_z", "pos_z", true],
	[2, "neg_x", "neg_x", false],
	[2, "pos_x", "pos_x", true],
	[1, "neg_z", "neg_z", true],
	[1, "pos_z", "pos_z", false],
	[1, "neg_x", "neg_x", true],
	[1, "pos_x", "pos_x", false],
]) -> void:
	var axis := human_edge.right(1)
	await _pick(ai_slot, choice)
	assert_array([str(_main.terrain_overlay.deployment_axis), bool(_main.terrain_overlay.deployment_colors_flipped)]) \
		.override_failure_message("the pick itself").is_equal([axis, flipped])
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal([axis, flipped, flipped])
	assert_str(_warning_at(3 - ai_slot, human_edge)).is_empty()
	assert_str(_warning_at(3 - ai_slot, SoloController.opposite_edge(human_edge))) \
		.contains("table edge")


func test_the_next_file_brings_its_own_sides(timeout := 120000) -> void:
	await _pick(2, "swap")
	_save(SAVE)
	await _pick(2, "neg_z")
	_save(NEXT)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["z", true, true])
	await _open(NEXT)
	assert_array(_drawn()).is_equal(["z", false, false])


func test_a_save_without_the_edge_does_not_inherit_the_colours(timeout := 120000) -> void:
	await _pick(2, "swap")
	_save(SAVE)
	_save(NEXT, func(state: Dictionary) -> void: (state.game_state.solo_mission as Dictionary).erase("ai_edge"))
	_draw_as_a_fresh_program()
	await _open(NEXT)
	assert_array(_drawn()).override_failure_message("a fresh program").is_equal(["z", false, false])
	await _open(SAVE)
	await _open(NEXT)
	assert_array(_drawn()).override_failure_message("after a file that carries the edge").is_equal(["z", false, false])


func test_a_table_without_a_computer_keeps_its_own_colours(timeout := 120000) -> void:
	await _pick(2, "swap")
	_save(SAVE, func(state: Dictionary) -> void: state["solo_ai_slots"] = [])
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["z", false, false])


func test_a_new_table_forgets_the_last_games_edge(timeout := 120000) -> void:
	assert_str(SoloController.ai_deploy_edge).is_empty()
