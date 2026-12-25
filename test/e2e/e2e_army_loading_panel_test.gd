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


## The panels on screen, once any that was told to close has faded out.
func _panels() -> int:
	await get_tree().create_timer(1.0).timeout
	return get_tree().root.find_children("*", "LoadingOverlay", true, false).size()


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
	_main._on_remote_army_header(2, "Remote Army", 0)
	await FLOW.accept(_main, _list(1, "Own"))
	assert_int(await _panels()).override_failure_message("the other army is still coming: one panel").is_equal(1)
	await _main._on_remote_army_complete(2, {})
	assert_int(await _panels()).override_failure_message("both are done: no panel").is_equal(0)


func test_the_other_army_landing_first_keeps_the_panel_for_the_own_import() -> void:
	_main._on_remote_army_header(2, "Remote Army", 0)
	var lock: int = await _main.save_manager.begin_restore()   # the own import waits its turn to build
	FLOW.accept(_main, _list(1, "Own"))
	_main._abort_import_await(2)   # the wait for the other army runs out
	assert_int(await _panels()).override_failure_message("the own import still runs: one panel").is_equal(1)
	_main.save_manager.end_restore(lock)
	assert_int(await _panels()).override_failure_message("both are done: no panel").is_equal(0)


func test_the_other_player_leaving_closes_the_panel_of_their_army() -> void:
	_main._on_remote_army_header(2, "Remote Army", 1)
	await _main._on_player_left(0)   # offline the sender of the header is peer 0
	await _runner.simulate_frames(3)
	assert_int(await _panels()).is_equal(0)


func test_leaving_the_table_takes_the_panel_with_it() -> void:
	_main._on_remote_army_header(2, "Remote Army", 1)
	_main._exit_tree()
	assert_int(await _panels()).is_equal(0)


func test_loading_a_save_while_an_army_arrives_leaves_no_panel() -> void:
	await FLOW.accept(_main, _list(1, "Saved"))
	for unit: GameUnit in _main.opr_army_manager.get_all_game_units():
		unit.unit_properties["faction_folder"] = "no_such_faction"   # so the load shows its own full screen
	var path := "user://army_loading_panel_test.json"
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	_main._on_remote_army_header(2, "Remote Army", 0)
	assert_int(await _main._load_player_save(path)).is_equal(OK)
	await _main._on_remote_army_complete(2, {})
	assert_int(await _panels()).is_equal(0)
	DirAccess.remove_absolute(path)
