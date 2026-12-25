extends GdUnitTestSuite
## The small "loading an army" panel is one for everything that loads at once: a player's own import and an army arriving
## from the other player. It closes when the last of them is done, on every way out, and no panel is ever left behind.
## (Both used to make their own into one variable, so the first one stayed in the middle of the screen for good.)
##
## Real: scenes/main.tscn, the real import handler, the real remote-army handlers and a real save load.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const FLOW := preload("res://test/support/army_import_flow.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _count() -> int:
	return get_tree().root.find_children("*", "LoadingOverlay", true, false).size()


## The panels on screen a second later: for the cases where one must still stand.
func _panels() -> int:
	await get_tree().create_timer(1.0).timeout
	return _count()


## The panels left once all have had the time to go: a build and the fade-out take as long as the machine needs (10 s).
func _panels_left() -> int:
	var deadline := Time.get_ticks_msec() + 10000
	while _count() > 0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return _count()


func _list(slot: int, title: String) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.player_id = slot
	army.name = title
	army.game_system_abbrev = "gf"
	var squad := OPRApiClient.OPRUnit.new()
	squad.name = "%s squad" % title
	squad.size = 3
	army.units.append(squad)
	return army


func test_an_import_while_the_other_army_arrives_leaves_no_panel() -> void:
	FLOW.army_header(_main, 2, "Remote Army", 0)
	await FLOW.accept(_main, _list(1, "Own"))
	assert_int(await _panels()).override_failure_message("the other army is still coming: one panel").is_equal(1)
	await FLOW.army_complete(_main, 2)
	assert_int(await _panels_left()).override_failure_message("both are done: no panel").is_equal(0)


func test_the_other_army_landing_first_keeps_the_panel_for_the_own_import() -> void:
	FLOW.army_header(_main, 2, "Remote Army", 0)
	var lock: int = await _main.save_manager.begin_restore()   # the own import waits its turn to build
	FLOW.accept(_main, _list(1, "Own"))
	FLOW.wait_runs_out(_main, 2)   # the wait for the other army runs out
	assert_int(await _panels()).override_failure_message("the own import still runs: one panel").is_equal(1)
	_main.save_manager.end_restore(lock)
	assert_int(await _panels_left()).override_failure_message("both are done: no panel").is_equal(0)


func test_the_other_player_leaving_closes_the_panel_of_their_army() -> void:
	FLOW.army_header(_main, 2, "Remote Army", 1)
	FLOW.player_left(_main, 0)   # offline the sender of the header is peer 0
	await _runner.simulate_frames(3)
	assert_str(FLOW.toast(_main)).override_failure_message("nobody says why the army is missing").contains("import again")
	assert_int(await _panels_left()).is_equal(0)


func test_leaving_the_table_takes_the_panel_with_it() -> void:
	FLOW.army_header(_main, 2, "Remote Army", 1)
	FLOW.leave_table(_main)
	assert_int(await _panels_left()).is_equal(0)


func test_loading_a_save_while_an_army_arrives_leaves_no_panel() -> void:
	await FLOW.accept(_main, _list(1, "Saved"))
	for unit: GameUnit in _main.opr_army_manager.get_all_game_units():
		unit.unit_properties["faction_folder"] = "no_such_faction"   # so the load shows its own full screen
	var path := "user://army_loading_panel_test.json"
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	FLOW.army_header(_main, 2, "Remote Army", 0)
	assert_int(await FLOW.load_save(_main, path)).is_equal(OK)
	await FLOW.army_complete(_main, 2)
	assert_int(await _panels_left()).is_equal(0)
	DirAccess.remove_absolute(path)


func test_our_own_link_dropping_ends_the_army_that_was_arriving() -> void:
	FLOW.army_header(_main, 2, "Remote Army", 3)
	FLOW.link_lost(_main)   # a guest: the whole table is pushed again after the re-join, nothing to say
	assert_int(await _panels_left()).is_equal(0)
	assert_bool(FLOW.army_syncing(_main)).override_failure_message("cursor and camera stay held back").is_false()
	assert_str(FLOW.toast(_main)).not_contains("import again")


func test_a_host_whose_link_drops_is_told_to_ask_again() -> void:
	_main.network_manager.is_host = true
	FLOW.army_header(_main, 2, "Remote Army", 3)
	FLOW.link_lost(_main)
	assert_str(FLOW.toast(_main)).override_failure_message("nobody says why the army is missing").contains("import again")
	assert_int(await _panels_left()).is_equal(0)


func test_the_host_dropping_ends_the_army_it_was_sending() -> void:
	FLOW.army_header(_main, 1, "Host Army", 3, 1)
	FLOW.host_paused(_main)
	assert_int(await _panels_left()).is_equal(0)


func test_an_import_refused_while_it_waits_leaves_no_panel() -> void:
	var lock: int = await _main.save_manager.begin_restore()   # two lists for one seat wait for their turn to build
	FLOW.accept(_main, _list(1, "First"))
	FLOW.accept(_main, _list(1, "Second"))
	await _runner.simulate_frames(4)
	_main.save_manager.end_restore(lock)
	assert_int(await _panels_left()).is_equal(0)
	assert_str(_main.opr_army_manager.armies[1].name).override_failure_message("fixture: the second list must be refused").is_equal("First")


## The state of a host with ten miniatures; applying it yields a frame per object.
func _join_state() -> Dictionary:
	var objects: Array = []
	for i in 10:
		objects.append({"type": "miniature", "position": [-0.4 + 0.08 * i, 0.0, 0.0], "rotation": [0, 0, 0],
			"network_id": 5000 + i})
	return {"_host_version": _main.network_manager.get_game_version(), "objects": objects, "game_units": [],
		"table": {}, "object_counter": 10, "game_state": {}}


func test_a_join_whose_link_drops_for_good_leaves_no_panel() -> void:
	FLOW.join(_main, _join_state())
	await _runner.simulate_frames(3)
	assert_int(_count()) \
		.override_failure_message("fixture: the join must still be loading").is_equal(1)
	FLOW.link_lost(_main)   # and no rejoin follows: no second state arrives
	await _runner.simulate_frames(30)
	assert_int(await _panels_left()).is_equal(0)
