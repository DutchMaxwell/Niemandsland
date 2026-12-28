extends GdUnitTestSuite
## E2E — audit S1-16: a saved Solo game must remember WHICH army NACHTMAHR plays. The designation
## (main.solo_ai_slots) lived only in RAM, so CONTINUE / Load Game handed back a table with no AI slot:
## no grade on the controller, no round-start sequence, and the implicit "P2 = AI" default for a human
## who sat at P2. Proven on the REAL scenes/main.tscn through save_manager's own save_game / load_game.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")

## Let the real round autosave write a temporary file instead of rotating a player's slots.
class RoundSave extends Node:
	var manager: SaveManager
	var file: String

	func save_game(_path: String) -> Error:
		return manager.save_game(file)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _tmp_saves: Array[String] = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	for p in _tmp_saves:
		DirAccess.remove_absolute(p)
	_tmp_saves.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _save_to_tmp() -> String:
	var path := "user://e2e_solo_ai_slots_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(path)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	return path


## The AI plays P1 (the human sits at P2 — the case the implicit "P2 = AI" default gets wrong). The
## save goes to disk, the designation is wiped to what a fresh process holds, then the real load runs.
func test_a_loaded_solo_game_keeps_the_ai_slot() -> void:
	_main.solo_ai_slots = {1: true}
	var path := _save_to_tmp()
	_main.solo_ai_slots = {}   # a fresh process after CONTINUE: nothing designated yet

	await _main.save_manager.load_game(path)

	assert_array(_main.solo_ai_slots.keys()) \
		.override_failure_message("the save never stored solo_ai_slots: a loaded Solo game has no designated AI army (got %s)" % str(_main.solo_ai_slots)) \
		.is_equal([1])
	assert_int(_main._solo_ai_slot()) \
		.override_failure_message("the AI's side after the load must be P1 (the saved designation), not the implicit P2") \
		.is_equal(1)
	await E2EBoot.settle(get_tree())


## What the restored designation buys: the controller built after the load is graded for the AI's slot
## (no grade = the naive baseline the live playtest exposed), and the unit check follows the saved side.
func test_the_restored_slot_is_graded_and_drives_the_unit_check() -> void:
	_main.solo_ai_slots = {1: true}
	var path := _save_to_tmp()
	_main.solo_ai_slots = {}

	await _main.save_manager.load_game(path)
	SoloHarness.controller(_main)

	assert_bool(_main.solo_controller != null and _main.solo_controller.difficulty_by_slot.has(1)) \
		.override_failure_message("the controller of a loaded Solo game carries no difficulty grade for the AI slot") \
		.is_true()
	var ai_unit := E2EBoot.make_unit(_main, 1, "AiSide", [Vector3(-0.2, 0, 0.2)])
	var human_unit := E2EBoot.make_unit(_main, 2, "HumanSide", [Vector3(0.2, 0, 0.2)])
	assert_bool(_main._solo_is_ai_unit(ai_unit)).is_true()
	assert_bool(_main._solo_is_ai_unit(human_unit)) \
		.override_failure_message("the human's army (P2) is treated as the AI's after the load") \
		.is_false()
	await E2EBoot.settle(get_tree())


## CONTROL: a save from an older build carries no "solo_ai_slots" key. It must leave the live
## designation exactly as it was (an absent key is not an empty designation).
func test_a_save_without_the_key_leaves_the_designation_alone() -> void:
	var state: Dictionary = _main.save_manager.serialize_game_state()
	state.erase("solo_ai_slots")
	var path := "user://e2e_solo_ai_slots_old_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(path)
	assert_int(_main.save_manager.save_state_to_file(state, path)).is_equal(OK)
	_main.solo_ai_slots = {2: true}

	await _main.save_manager.load_game(path)

	assert_array(_main.solo_ai_slots.keys()).is_equal([2])
	await E2EBoot.settle(get_tree())


func test_round_autosave_resumes_one_reserve_roll_and_the_pending_human_choice(timeout := 120000) -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(
		FileAccess.get_file_as_string("res://assets/tutorial/tutorial_army_p1.json"))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	var controller := SoloHarness.start(_main)
	SoloHarness.instant(_main)
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	Reserve.set_mission(_main, "the_rescue")
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var units := am.get_all_game_units()
	units[0].unit_properties["ambush_reserve"] = true
	controller.mission_reserve_set([units[1]])
	var fielded_id := units[2].unit_id
	E2EBoot.place_unit_at(units[2], Vector3.ZERO)
	# The AI places first. Its restored list must be ready before the human prompt can suspend the round.
	var ai := units[3]
	ai.unit_properties["player_id"] = 2
	ai.unit_properties["ambush_reserve"] = true
	controller.ambush_reserve.append(ai)
	am.rule_state["ai_took_last_activation"] = false
	RoundHarness.hold_ai_reply_from(_main, am.round_advanced)
	var rolls: Array = []
	_main.battle_log.entry_added.connect(func(e):
		if str(e.text).begins_with("Reserve roll:"):
			rolls.append(e.text))
	var save: RoundSave = auto_free(RoundSave.new())
	save.manager = _main.save_manager
	save.file = "user://e2e_round_start_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(save.file)
	SoloHarness.autosave(_main)._save_manager = save
	SoloHarness.autosave(_main).test_slot_dir = "user://"
	Reserve.next_round(_main)
	await _runner.simulate_frames(5)
	assert_bool(FileAccess.file_exists(save.file)).is_true()
	assert_int(rolls.size()).is_equal(1)
	assert_bool(Reserve.prompt_open(_main)).is_true()
	if Reserve.prompt_open(_main):
		Reserve.keep_waiting(_main)
	await _runner.simulate_frames(5)
	rolls.clear()
	assert_int(await save.manager.load_game(save.file)).is_equal(OK)
	await _runner.simulate_frames(5)
	var arrival := am.get_game_unit_by_id(ai.unit_id)
	assert_int(int(arrival.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	# A second notification while the player decides must not run the arrival dice twice.
	save.manager.load_completed.emit(0)
	await _runner.simulate_frames(3)
	assert_int(am.current_round).is_equal(2)
	assert_int(rolls.size()).is_equal(1)
	assert_bool(Reserve.prompt_open(_main)).is_true()
	var model := am.get_game_unit_by_id(fielded_id).models[0] as ModelInstance
	assert_bool(_main.object_manager.is_object_locked(model.node)).is_true()
	if Reserve.prompt_open(_main):
		Reserve.keep_waiting(_main)
	await _runner.simulate_frames(5)
	assert_bool(_main.object_manager.is_object_locked(model.node)).is_false()
	var answered := _save_to_tmp()
	assert_int(await save.manager.load_game(answered)).is_equal(OK)
	await _runner.simulate_frames(5)
	assert_bool(Reserve.prompt_open(_main)).is_false()
	assert_int(rolls.size()).is_equal(1)
	await E2EBoot.settle(get_tree())
