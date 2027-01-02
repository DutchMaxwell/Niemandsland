extends "res://test/support/loaded_deployment_suite.gd"
## A saved game that is picked while another one still loads: the table holds what the second file says, and nothing of the first.

const Room := preload("res://test/support/skirmish_table.gd")
const TwoFiles := preload("res://test/support/two_files_facade.gd")
## The same two lists: half way through the guided deployment, before the roll-off, in the battle, without a computer, at the start of round 2.
const FILES := {"guide": "user://two_files_guide.nml", "before": "user://two_files_before.nml", "battle": "user://two_files_battle.nml",
	"two players": "user://two_files_players.nml", "round 2": "user://two_files_round.nml"}


func before() -> void:
	_remove_the_files()


func after() -> void:
	_remove_the_files()


func _remove_the_files() -> void:
	for path: String in FILES.values():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Once for the suite: the first case that needs them plays them.
func _save_the_files() -> void:
	if FILES.values().all(FileAccess.file_exists):
		return
	await _arm_the_table()
	_save(FILES["before"])
	_save(FILES["battle"], func(state: Dictionary) -> void: state["game_state"]["game_phase"] = OPRArmyManager.GamePhase.PLAYING)
	_save(FILES["two players"], func(state: Dictionary) -> void: state["solo_ai_slots"] = [])
	_save(FILES["round 2"], func(state: Dictionary) -> void:
		state["game_state"].merge({"game_phase": OPRArmyManager.GamePhase.PLAYING, "current_round": 2, "rule_state": {"pending_round_start": 2}}, true))
	await _pick_the_side(true)
	_stand(_main.opr_army_manager.get_game_units_for_player(1)[0], 0, 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0)
	Facade.new(_main).human_done_one()
	await _runner.simulate_frames(2)
	_save(FILES["guide"])


## The files are picked a frame apart, on a cleared table; returns when nothing loads any more. `link_lost`: the host's link drops meanwhile.
func _pick(files: Array, link_lost := false) -> void:
	await Sides.clear_table(_main)
	await _runner.simulate_frames(2)
	for file: String in files:
		TwoFiles.pick_file(_main, FILES[file])
		await get_tree().process_frame
	assert_int(_main.save_manager.loads).override_failure_message("fixture: the files did not meet").is_equal(files.size())
	if link_lost:
		TwoFiles.lose_the_link(_main)
	await _all_loaded()


func _all_loaded() -> void:
	for i in 1200:
		if _main.save_manager.loads == 0:
			break
		await get_tree().process_frame
	assert_int(_main.save_manager.loads).override_failure_message("a file still loads").is_equal(0)
	_main.opr_army_manager.settle_spawn_drop()
	await _runner.simulate_frames(10)


func test_the_second_file_is_what_the_table_holds(timeout := 240000) -> void:
	await _save_the_files()
	var alone := {}
	for pair: Array in [["guide", "before"], ["guide", "battle"], ["guide", "two players"], ["round 2", "before"],
			["before", "guide"], ["battle", "guide"], ["two players", "guide"], ["guide", "before", "link lost"]]:
		if not alone.has(pair[1]):
			await _pick([pair[1]])
			alone[pair[1]] = TwoFiles.picture(_main)
		await _pick(pair.slice(0, 2), pair.size() == 3)
		var both := TwoFiles.picture(_main)
		for what: String in both:
			assert_str(str(both[what])).override_failure_message("%s: %s is %s, and %s when the second file is opened alone"
				% [", then ".join(pair), what, str(both[what]).left(200), str(alone[pair[1]][what]).left(200)]).is_equal(str(alone[pair[1]][what]))
	assert_str(alone["guide"]["guide"]).is_equal("main")   # the pictures do tell the files apart
	assert_str(alone["before"]["guide"]).is_empty()


## The host's table goes out after every load: each one as its file holds it, never the cleared table of the next load.
func test_the_guests_get_no_half_table(timeout := 120000) -> void:
	await _save_the_files()
	_net = auto_free(Room.WireNet.new())
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_net.connected_peers.append(2)
	_net.human_slots = [2]
	_main.network_manager = _net
	for pair: Array in [["before", "before"], ["guide", "battle"]]:
		_net.wire.clear()
		await _pick(pair)
		assert_array(_tables_sent()).override_failure_message("%s: units and figures in the tables sent: %s" % [pair, _tables_sent()]) \
			.is_equal([[10, 54], [10, 54]])
	# The link drops during a load, and the guest is back before the file stands.
	_net.wire.clear()
	TwoFiles.pick_file(_main, FILES["guide"])
	for i in 5:
		await get_tree().process_frame
	TwoFiles.lose_the_link(_main)
	Sides.push_state_to(_main, 2)
	await _all_loaded()
	assert_array(_tables_sent()).override_failure_message("units and figures in the tables sent: %s" % [_tables_sent()]).is_not_empty()
	assert_array(_tables_sent().filter(func(t: Array) -> bool: return t != [10, 54])).override_failure_message("half a table for the guest who is back").is_empty()


func _tables_sent() -> Array:
	return _net.wire.filter(func(f: Dictionary) -> bool: return str(f.t) == "sync_game_state").map(
		func(f: Dictionary) -> Array: return [f.p.state.game_units.size(), f.p.state.objects.size()])


## Clear Table waits for both files and leaves an empty table that takes the next one.
func test_clear_table_waits_for_both_files(timeout := 120000) -> void:
	await _save_the_files()
	await Sides.clear_table(_main)
	for file: String in ["guide", "before"]:
		TwoFiles.pick_file(_main, FILES[file])
		await get_tree().process_frame
	await Sides.clear_table(_main)
	assert_int(_main.save_manager.loads).is_equal(0)
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	assert_array(_main.opr_army_manager.get_all_game_units()).is_empty()
	await _pick(["guide"])
	assert_str(TwoFiles.picture(_main)["guide"]).is_equal("main")


## A list that is confirmed while a file loads waits as well, and is then asked as after the load: a running guide locks the lists.
func test_a_list_that_waits_behind_a_file_finds_its_guide(timeout := 120000) -> void:
	await _save_the_files()
	var army: OPRApiClient.OPRArmy = await _main.opr_army_manager.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE % 2))
	army.player_id = 2
	await Sides.clear_table(_main)
	TwoFiles.pick_file(_main, FILES["guide"])
	for i in 600:   # the units come one by one, and a list for an army that still grows is dropped anyway
		if _main.opr_army_manager.get_all_game_units().size() == 10:
			break
		await get_tree().process_frame
	var from_the_file: Array = _main.opr_army_manager.get_game_units_for_player(2)
	TwoFiles.import_over(_main, army, 2)
	assert_int(_main.save_manager.loads).override_failure_message("fixture: the file was over").is_equal(1)
	assert_int(from_the_file.size()).is_equal(6)
	await _all_loaded()
	await get_tree().create_timer(1.0).timeout   # a list that is let in spawns its figures now
	assert_array(_main.opr_army_manager.get_game_units_for_player(2)).override_failure_message("the army of the file").is_equal(from_the_file)
	assert_str(TwoFiles.picture(_main)["guide"]).is_equal("main")
	assert_int(_log_count("Armies are locked once deployment starts")).is_equal(1)
