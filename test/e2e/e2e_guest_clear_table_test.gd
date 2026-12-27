extends GdUnitTestSuite
## Clear Table by a guest goes through the host's table: the guest's own table waits for the host's clear, the host
## clears once for everybody, and only for the table the guest was asked about.
## Real: the main scene in both roles, the menu's question, the host's door for the request, a load of a saved game.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://guest_clear_table.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## One unit of each side, in a room with a guest.
func _room(role: String) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	_t.seat_guest(30.0)
	_t.net.is_host = role == "host"
	_t.net.my_slot = 1 if role == "host" else 2


func _units() -> int:
	return _t.main.opr_army_manager.get_all_game_units().size()


func _sent(method: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and str(f["p"]["m"]) == method)


func _confirm_clear() -> void:
	ReplacedTable.open_clear_question(_t.main)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Clear Table")).override_failure_message("fixture: Clear Table asked no question").is_true()
	await E2EBoot.settle(get_tree())


func test_a_guest_asks_the_host_and_its_table_waits() -> void:
	await _room("guest")
	var number: Array = _t.net.table_number.wire()
	await _confirm_clear()
	assert_int(_units()).override_failure_message("the guest cleared its own table").is_equal(2)
	assert_array(_sent("clear_objects_networked")).override_failure_message("the guest told the others to clear").is_empty()
	var asked := _sent("request_clear_table")
	assert_int(asked.size()).override_failure_message("the host was not asked").is_equal(1)
	if asked.size() == 1:
		assert_int(asked[0]["to"]).is_equal(1)
		assert_array(asked[0]["p"]["a"]).is_equal([number])


func test_a_guest_without_a_link_clears_nothing() -> void:
	await _room("guest")
	_t.net.active = false   # the link is down, the way back is running
	_t.net.wire.clear()
	await _confirm_clear()
	assert_int(_units()).override_failure_message("the guest cleared its own copy of the host's table").is_equal(2)
	assert_array(_t.net.wire).is_empty()
	assert_bool(_t.toast_shows("The table was not cleared")).override_failure_message("nobody told the player: " + _t.toast_text()).is_true()


## Two requests for the same table, or a request that crosses the host's own clear: one clear, one number.
func test_the_host_clears_once_for_everybody() -> void:
	await _room("host")
	var number: Array = _t.net.table_number.wire()
	_t.net.wire.clear()
	await ReplacedTable.guest_asks_to_clear(_t.main, number)
	await ReplacedTable.guest_asks_to_clear(_t.main, number, 3)
	await E2EBoot.settle(get_tree())
	assert_int(_units()).override_failure_message("the host did not clear").is_equal(0)
	var clears := _sent("clear_objects_networked")
	assert_int(clears.size()).is_equal(1)
	assert_array(_t.net.table_number.wire()).is_equal([number[0], int(number[1]) + 1])
	if clears.size() == 1:
		assert_int(clears[0]["to"]).override_failure_message("not everybody was told").is_equal(0)
		assert_array(clears[0]["p"]["a"]).is_equal([_t.net.table_number.wire(), true])


## The question stood open while the host replaced the table: the answer is about the old one.
func test_a_question_about_the_old_table_clears_no_new_one() -> void:
	await _room("host")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	ReplacedTable.open_clear_question(_t.main)
	await _t.runner.simulate_frames(2)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	_t.press_button("Clear Table")   # the card may be gone with its table, that is as good
	await E2EBoot.settle(get_tree())
	assert_int(_units()).override_failure_message("the loaded table was cleared").is_equal(2)


## A guest that has not built the host's newest table yet has not seen what it would clear.
func test_a_request_that_meets_a_load_leaves_the_loaded_game() -> void:
	await _room("host")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var asked: Array = []
	_t.main.save_manager.table_replacing.connect(func() -> void:   # the guest's request for the table being loaded
		ReplacedTable.guest_asks_to_clear.call_deferred(_t.main, _t.net.table_number.wire())
		asked.append(_t.net.table_number.wire()), CONNECT_ONE_SHOT | CONNECT_DEFERRED)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_int(asked.size()).override_failure_message("fixture: the request was not sent").is_equal(1)
	assert_int(_units()).override_failure_message("the request cleared the game that was being loaded").is_equal(2)
	var state: Dictionary = (_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state").back()["p"] as Dictionary)["state"]
	_t.main._on_network_command("table_stands", {"attempt": state["attempt"]}, 2)
	await ReplacedTable.guest_asks_to_clear(_t.main, _t.net.table_number.wire())
	await E2EBoot.settle(get_tree())
	assert_int(_units()).override_failure_message("a guest whose table stands could not clear").is_equal(0)


## The other screens end up like the one that cleared: no objective, no result of the old match.
func test_every_screen_shows_the_same_empty_table() -> void:
	await _room("guest")
	_t.main.terrain_overlay.update_objectives([Vector3(0.1, 0.0, 0.0), Vector3(-0.1, 0.0, 0.0)] as Array[Vector3], [1, 2])
	ReplacedTable.end_the_match(_t.main)
	var before: int = _t.main.battle_log.entries().size()
	ReplacedTable.remote_clear(_t, 7)
	await E2EBoot.settle(get_tree())
	assert_int(_units()).is_equal(0)
	assert_int(_t.main.terrain_overlay.get_objectives().size()).override_failure_message("objectives of the old table stand").is_equal(0)
	assert_bool(ReplacedTable.match_is_over(_t.main)).override_failure_message("the old match is still over").is_false()
	var said: Array = _t.main.battle_log.entries().slice(before).map(func(e: Dictionary) -> String: return str(e["text"]))
	assert_int(said.filter(func(line: String) -> bool: return line.begins_with("Objectives cleared")).size()).is_equal(1)
