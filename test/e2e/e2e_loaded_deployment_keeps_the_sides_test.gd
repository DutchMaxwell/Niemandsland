extends GdUnitTestSuite
## A game saved during deployment against the computer comes back with the sides as they were picked, on every screen in
## the room: the file and the host's state push carry them. A table that is replaced starts with a new table's sides.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/roll_off_facade.gd")
const Sides := preload("res://test/support/deployment_sides_facade.gd")
const Room := preload("res://test/support/skirmish_table.gd")
const CONTROLLER := "res://scripts/solo/solo_controller.gd"
const SAVE := "user://loaded_deployment_sides_test.nml"
const NEXT := "user://loaded_deployment_sides_next_test.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _system_before: String
var _net: Variant = null
var _real_net: Variant = null


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	SoloController.ai_deploy_edge = "pos_z"   # what the table before this one left behind
	_statics().set("deploy_sides", {"axis": "x", "flipped": true})
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_system_before = _main.opr_army_manager.table_system
	_real_net = _main.network_manager


func after_test() -> void:
	if is_instance_valid(_main):
		_main.network_manager = _real_net
		_main.opr_army_manager.table_system = _system_before
	SoloController.mission_reset("end", {})
	SoloController.ai_deploy_edge = ""
	_statics().set("deploy_sides", {})
	_net = null
	for path in [SAVE, NEXT]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The script as an object: its statics are reached by name, so this suite also runs on a build without the newest one.
func _statics() -> Object:
	return load(CONTROLLER)


## The computer on `ai_slot`; the human picks a side as the roll-off winner does ("swap", or an edge name).
func _pick(ai_slot: int, choice: String) -> void:
	_main.terrain_overlay.set_deployment_colors_flipped(false)
	Sides.set_fsm(_main, {"phase": "side", "winner_is_ai": false, "w": 1.8, "d": 1.2, "objectives": [], "seed": 17})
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
	Sides.check_loaded_zones(_main)
	SoloController.ai_deploy_edge = ""
	_statics().set("deploy_sides", {})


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


## This table hosts a room; `seated` = a human guest already holds slot 2.
func _host_room(seated := false) -> void:
	_net = auto_free(Room.WireNet.new())
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	if seated:
		_net.connected_peers.append(2)
		_net.human_slots = [2]
	_main.network_manager = _net


## The last full state the host sent.
func _pushed() -> Dictionary:
	var state := {}
	for frame in _net.wire:
		if str(frame.t) == "sync_game_state":
			state = frame.p.state
	assert_bool(state.is_empty()).override_failure_message("the host sent no state").is_false()
	return state.duplicate(true)


## The same scene as the guest's table: `own_table` draws it as a fresh program first, as a first join finds it.
func _guest_receives(state: Dictionary, own_table := true) -> void:
	if own_table:
		_draw_as_a_fresh_program()
	_main.solo_ai_slots = {}
	_net.is_host = false
	_net.my_slot = 2
	await Sides.receive_state(_main, state.duplicate(true))
	await _runner.simulate_frames(2)


func _drop_sides(state: Dictionary, keep_edge: bool) -> void:
	var mission: Dictionary = state.game_state.solo_mission
	mission.erase("sides")
	if not keep_edge:
		mission.erase("ai_edge")


@warning_ignore("unused_parameter")
func test_a_guest_who_joins_after_the_load_sees_the_hosts_sides(ai_slot: int, choice: String, axis: String, older: bool, test_parameters := [
	[2, "swap", "z", false],
	[2, "pos_x", "x", false],
	[3, "swap", "z", false],
	[2, "swap", "z", true],
	[3, "pos_x", "x", true],
]) -> void:
	await _pick(2, choice)
	_main.solo_ai_slots = {ai_slot: true}   # seat 3 is set after the pick: deploying against it errors today, a fault of its own
	_save(SAVE, _drop_sides.bind(true) if older else Callable())
	_host_room()
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).override_failure_message("the host").is_equal([axis, true, true])
	Sides.release_slot_to_human(_main, 2)
	Sides.push_state_to(_main, 2)
	var state := _pushed()
	await _guest_receives(state)
	assert_array(_drawn()).override_failure_message("the guest after the join").is_equal([axis, true, true])
	await _guest_receives(state, false)
	assert_array(_drawn()).override_failure_message("the guest after a rejoin").is_equal([axis, true, true])


func test_a_seated_guest_sees_the_sides_of_the_file_the_host_loads(timeout := 120000) -> void:
	await _pick(2, "swap")
	_save(SAVE)
	_host_room(true)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).override_failure_message("the host").is_equal(["z", true, true])
	await _guest_receives(_pushed())
	assert_array(_drawn()).override_failure_message("the guest").is_equal(["z", true, true])


func test_a_guest_with_sides_from_an_earlier_game_sees_the_rooms_sides(timeout := 120000) -> void:
	_host_room()
	Sides.push_state_to(_main, 2)
	var state := _pushed()   # a room without a pick
	_main.network_manager = _real_net
	await _pick(2, "swap")   # this screen's own earlier game
	_main.network_manager = _net
	await _guest_receives(state, false)
	assert_array(_drawn()).is_equal(["z", false, false])


## A colour swap made only on this screen is no pick: a save at the next roll-off does not carry it.
func test_a_swap_by_hand_before_the_roll_off_is_not_saved(timeout := 120000) -> void:
	_main.table.setup_table(Vector2(6, 4))
	SoloHarness.start(_main, [2], 1)
	Sides.flip_zone_colours(_main, true)
	await Sides.press_start_deployment(_main)
	assert_str(str(Sides.fsm(_main).get("phase", ""))).is_equal("rolloff")
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["z", false, false])


## A new roll-off after a finished deployment forgets the last pick, the computer's edge with it.
func test_a_new_roll_off_forgets_the_last_pick(timeout := 120000) -> void:
	await _pick(2, "pos_x")
	Sides.set_fsm(_main, {"phase": "done"})
	await Sides.press_start_deployment(_main)
	assert_str(str(Sides.fsm(_main).get("phase", ""))).is_equal("rolloff")
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["z", false, false])


## "Start Deployment" pressed while a deployment runs changes nothing, on screen or in the file.
func test_start_deployment_again_keeps_the_picked_left_and_right(timeout := 120000) -> void:
	await _pick(2, "pos_x")
	Sides.fsm(_main)["phase"] = "main"
	await Sides.press_start_deployment(_main)
	assert_array(_drawn().slice(0, 2)).override_failure_message("on screen").is_equal(["x", true])
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["x", true, true])


func test_clear_table_gives_a_new_tables_sides(timeout := 120000) -> void:
	await _pick(2, "swap")
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	await Sides.clear_table(_main)
	await _runner.simulate_frames(2)
	assert_array(_drawn()).is_equal(["z", false, false])
	assert_str(SoloController.ai_deploy_edge).is_empty()


func test_the_hand_switch_is_not_part_of_the_game(timeout := 120000) -> void:
	await _pick(2, "swap")
	Sides.flip_zone_colours(_main, false)
	_save(SAVE)
	_draw_as_a_fresh_program()
	await _open(SAVE)
	assert_array(_drawn()).is_equal(["z", true, true])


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
	_save(NEXT, _drop_sides.bind(false))
	_draw_as_a_fresh_program()
	await _open(NEXT)
	assert_array(_drawn()).override_failure_message("a fresh program").is_equal(["z", false, false])
	await _open(SAVE)
	await _open(NEXT)
	assert_array(_drawn()).override_failure_message("after a file that carries the edge").is_equal(["z", false, false])


func test_the_next_file_of_two_people_gets_a_new_tables_sides(timeout := 120000) -> void:
	await _pick(2, "pos_x")
	_save(SAVE)
	_save(NEXT, func(state: Dictionary) -> void:
		state["solo_ai_slots"] = []
		_drop_sides(state, false))
	_draw_as_a_fresh_program()
	await _open(SAVE)
	await _open(NEXT)
	assert_array(_drawn()).is_equal(["z", false, false])


func test_a_new_table_forgets_the_last_games_edge(timeout := 120000) -> void:
	assert_str(SoloController.ai_deploy_edge).is_empty()
	assert_bool(_statics().get("deploy_sides") in [null, {}]).override_failure_message("the last game's sides").is_true()


const PRACTICE := "res://assets/tutorial/tutorial_army_p%d.json"


func _spawn_practice(pid: int) -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE % pid))
	army.player_id = pid
	am.armies[pid] = army
	await am.spawn_army(army)


## Every model of `unit` in a block of rows on the side `z_sign`, the units side by side.
func _stand(unit: GameUnit, column: int, z_sign: float) -> void:
	for i in unit.models.size():
		var model: ModelInstance = unit.models[i]
		model.node.global_position = Vector3(-0.66 + column * 0.4 + (i % 5) * 0.045, 0.0, z_sign * (0.42 + (i / 5) * 0.045))


## A guided deployment against the computer, started: the armies on the trays, the side picked.
func _start_the_guide(winner_is_ai: bool, mission := "", custom_zones := false) -> void:
	var roll := Facade.new(_main)
	_main.table.setup_table(Vector2(6, 4))
	for pid in [1, 2]:
		await _spawn_practice(pid)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.start(_main, [2], 1)
	SoloHarness.fast(_main)
	if custom_zones:
		_draw_triangles()
	await roll.press_start_deployment()
	if not mission.is_empty():
		SoloController.mission_roles = {"attacker": 2, "defender": 1} if winner_is_ai else {"attacker": 1, "defender": 2}
		roll.arm_mission(mission)
	Sides.fsm(_main).merge({"phase": "side", "winner_is_ai": winner_is_ai}, true)
	await roll.begin_side(winner_is_ai)


## A guided deployment up to the last "Done": the computer has placed everything, so has the player.
func _deploy_all_but_done(winner_is_ai: bool, custom_zones := false) -> void:
	await _start_the_guide(winner_is_ai, "", custom_zones)
	var roll := Facade.new(_main)
	var mine: Array = _main.opr_army_manager.get_game_units_for_player(1)
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	var column := 0
	while SoloHarness.controller(_main).deploy_pending() > 0 and column < mine.size():
		_stand(mine[column], column, side)
		column += 1
		roll.human_done_one()
		await _runner.simulate_frames(2)
	while column < mine.size():
		_stand(mine[column], column, side)
		column += 1
	assert_int(SoloHarness.controller(_main).deploy_pending()).override_failure_message("the computer still has units").is_equal(0)


func _computer_has_activated() -> bool:
	return _main.opr_army_manager.get_game_units_for_player(2).any(func(u: GameUnit) -> bool: return u.is_activated)


func _log_count(words: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(words)).size()


## Saves before the last "Done", clears the table and opens the file again.
func _save_and_reopen(edit: Callable = Callable()) -> void:
	_save(SAVE, edit)
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout


func test_the_roll_off_winner_opens_after_a_load_before_the_last_done(winner_is_ai: bool, deploy_first: bool, test_parameters := [
	[true, false],
	[false, false],
	[true, true],
]) -> void:
	await _deploy_all_but_done(winner_is_ai)
	var memory := Sides.computer_memory(_main)
	assert_array(memory[1]).is_not_empty()
	await _save_and_reopen()
	assert_array(Sides.computer_memory(_main)).override_failure_message("what Re-Deployment reads").is_equal(memory)
	var roll := Facade.new(_main)
	if deploy_first:   # the panel's own button instead of Start Game: the resumed guide stays, nothing is rolled
		await roll.press_start_deployment()
		assert_str(roll.solo_phase()).is_equal("main")
	roll.press_start_game()
	for i in 240:
		if _computer_has_activated():
			break
		await _runner.simulate_frames(2)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("the battle did not open").is_false()
	assert_bool(_computer_has_activated()).override_failure_message("the first turn").is_equal(winner_is_ai)
	roll.press_start_game()
	await _runner.simulate_frames(4)
	assert_int(_log_count("Deployment complete")).override_failure_message("the opening runs once").is_equal(1)


func test_a_file_that_does_not_say_who_won_makes_the_roll_off_again() -> void:
	await _deploy_all_but_done(true)
	await _save_and_reopen(func(state: Dictionary) -> void: state.erase("setup"))
	_save(NEXT)   # saved again before Start Game: the copy says no more than the old file
	await Sides.clear_table(_main)
	await _open(NEXT)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var roll := Facade.new(_main)
	for press in 2:
		roll.press_start_game()
		await _runner.simulate_frames(6)
		assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("a winner was guessed").is_true()
		assert_str(roll.solo_phase()).is_equal("rolloff")
	assert_int(_log_count("roll-off is made again")).is_equal(1)


## The old file's verdict is about that table: it is gone once a guide starts or the table is set up anew.
func test_a_guide_started_or_a_new_table_forgets_the_old_file(cleared: bool, test_parameters := [[false], [true]]) -> void:
	await _deploy_all_but_done(true)
	await _save_and_reopen(func(state: Dictionary) -> void: state.erase("setup"))
	var roll := Facade.new(_main)
	if cleared:
		await Sides.clear_table(_main)
		SoloHarness.start(_main, [2], 1)
	else:
		await roll.press_start_deployment()
		roll.set_solo_fsm({"phase": "done"})   # that guide has finished
	roll.press_start_game()
	await _runner.simulate_frames(6)
	assert_int(_log_count("roll-off is made again")).is_equal(0)


func test_a_damaged_entry_makes_the_roll_off_again(damage: String, value: Variant, test_parameters := [
	["entry", "a word"],
	["deploy_fsm", "a word"],
	["winner_is_ai", "yes"],
	["human_scouts", "none"],
	["redeploy", {}],
	["computer_left", "no"],
	["zones", {}],   # a Re-Deployment is still open and the computer's units have no zone
]) -> void:
	await _deploy_all_but_done(true)
	await _save_and_reopen(func(state: Dictionary) -> void:
		if damage == "entry":
			state["setup"] = value
		elif state["setup"].has(damage):
			state["setup"][damage] = value
		else:
			state["setup"]["deploy_fsm"][damage] = value)
	Facade.new(_main).press_start_game()
	await _runner.simulate_frames(6)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).is_true()
	assert_str(Facade.new(_main).solo_phase()).is_equal("rolloff")


func test_the_scout_band_is_drawn_again_after_a_load_in_the_scout_stage() -> void:
	await _deploy_all_but_done(false)
	Sides.fsm(_main)["phase"] = "scout"
	await _save_and_reopen()
	assert_int(_main.terrain_overlay.scout_overlay_meshes.size()).is_greater(0)



## A triangle along each long edge as the player-drawn zones: its bounding rectangle holds ground the zone does not.
func _draw_triangles() -> void:
	var zones: Array = [-1.0, 1.0].map(func(side: float) -> Array[Vector3]:
		return [Vector3(-0.9, 0.0, side * 0.6), Vector3(0.9, 0.0, side * 0.6), Vector3(0.0, 0.0, side * 0.15)] as Array[Vector3])
	_main.terrain_overlay.set_custom_zones(zones[0], zones[1])
	_main.terrain_overlay.set_deployment_zones(2)


func test_a_drawn_zone_holds_the_computers_unit_after_a_load() -> void:
	await _deploy_all_but_done(false, true)
	await _save_and_reopen()
	var sc := SoloHarness.controller(_main)
	var unit: GameUnit = _main.opr_army_manager.get_game_units_for_player(2)[0]
	var side := -1.0 if unit.models[0].node.global_position.z < 0.0 else 1.0
	for i in unit.models.size():   # inside the triangle's bounding rectangle, outside the triangle
		unit.models[i].node.global_position = Vector3(0.6 + (i % 4) * 0.04, 0.0, side * (0.2 + (i / 4) * 0.04))
	sc.deploy_finish()
	await _runner.simulate_frames(2)
	for model: ModelInstance in unit.models:
		var at := model.node.global_position
		assert_bool(absf(at.x) <= 0.9 * (absf(at.z) - 0.15) / 0.45 + 0.01).override_failure_message("left outside the drawn zone at %s" % at).is_true()


## Every mission of the data file, in two halves: what its guide saves is read back, the open phase with it.
func test_every_missions_guide_survives_the_round_trip(half: int, test_parameters := [[0], [1]]) -> void:
	var missions: Array = MissionCatalog.mission_ids()
	assert_int(missions.size()).is_greater(10)
	var mid := missions.size() / 2
	for mission: String in (missions.slice(0, mid) if half == 0 else missions.slice(mid)):
		await Sides.clear_table(_main)
		await _start_the_guide(false, mission)
		var sc := SoloHarness.controller(_main)
		sc.deploy_place_n(sc.deploy_pending())   # the save of a half-done deployment is its own case
		while sc.deploy_next_scout() != null:
			pass
		var phase_i: int = int(Sides.fsm(_main).get("phase_i", -1))
		await _save_and_reopen()
		assert_bool(Sides.loaded_guide_lost(_main)).override_failure_message("%s: the file was given up" % mission).is_false()
		assert_int(int(Sides.fsm(_main).get("phase_i", -1))).override_failure_message("%s: the phase" % mission).is_equal(phase_i)


## Ambush with the data file's rows, saved in the defender's last phase: the player is the defender.
func test_an_ambush_saved_in_the_defenders_last_phase_keeps_winner_zone_and_gates() -> void:
	await _start_the_guide(true, "ambush")
	var mine: Array = _main.opr_army_manager.get_game_units_for_player(1)
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	var column := 0
	while int(Sides.fsm(_main)["phase_i"]) < 2 and column < mine.size():
		_stand(mine[column], column, side)
		column += 1
		Facade.new(_main).human_done_one()
		await _runner.simulate_frames(2)
	var before: Dictionary = Sides.fsm(_main).duplicate(true)
	assert_int(int(before["phase_i"])).override_failure_message("the last phase is not open").is_equal(2)
	var drawn: Dictionary = _main.terrain_overlay.style_zones().duplicate(true)
	_save(SAVE)
	await Sides.clear_table(_main)
	_main.terrain_overlay.set_style_zones({})
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_bool(Sides.loaded_guide_lost(_main)).is_false()
	assert_bool(bool(Sides.fsm(_main)["winner_is_ai"])).is_true()
	assert_dict(Sides.fsm(_main).get("phase_gates", {})).is_equal(before["phase_gates"])
	assert_dict(_main.terrain_overlay.style_zones()).is_equal(drawn)
	mine = _main.opr_army_manager.get_game_units_for_player(1)
	_stand(mine[column], column, side)
	Facade.new(_main).human_done_one()
	await _runner.simulate_frames(2)
	assert_int(int(Sides.fsm(_main)["phase_left"])).is_equal(int(before["phase_left"]) - 1)
