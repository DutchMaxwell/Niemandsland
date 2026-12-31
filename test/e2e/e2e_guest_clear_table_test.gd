extends GdUnitTestSuite
## Clear Table belongs to the host: a guest's press is refused with a notice and changes nothing on either table, the
## host clears once for everybody, a raw request from a guest is ignored, and the copy a guest keeps after the host has
## gone for good is that player's own table.
## Real: the main scene in both roles, the menu's question, the host's door for a raw request, a load of a saved game.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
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


func _press_clear() -> void:
	_t.main.clear_all_btn.pressed.emit()
	await _t.runner.simulate_frames(2)


func _confirm_clear() -> void:
	await _press_clear()
	assert_bool(_t.press_button("Clear Table")).override_failure_message("fixture: Clear Table asked no question").is_true()
	await E2EBoot.settle(get_tree())


func _clear_question_open() -> bool:
	for child: Node in _t.main.get_children():
		if child is PromptCard and not child.is_queued_for_deletion():
			return true
	return false


func test_a_guest_clears_nothing_and_is_told_so() -> void:
	await _room("guest")
	_t.net.wire.clear()
	await _press_clear()
	assert_int(_units()).override_failure_message("the guest cleared its own table").is_equal(2)
	var stray: Array = PresenceFrames.without_presence(_t.net.wire)
	assert_array(stray).override_failure_message("the guest's Clear Table sent something other than presence: %s" % str(stray)).is_empty()
	assert_bool(_clear_question_open()).override_failure_message("the guest was asked to confirm").is_false()
	assert_bool(_t.toast_shows("Only the host clears the table.")).override_failure_message("nobody told the player: " + _t.toast_text()).is_true()
	assert_int(_t.count("Clear Table:")).override_failure_message("the guest wrote a clear line").is_equal(0)


func test_a_guest_without_a_link_clears_nothing() -> void:
	await _room("guest")
	_t.net.active = false   # the link is down, the way back is running
	_t.net.wire.clear()
	await _press_clear()
	assert_int(_units()).override_failure_message("the guest cleared its own copy of the host's table").is_equal(2)
	assert_array(_t.net.wire).is_empty()
	assert_bool(_t.toast_shows("Only the host clears the table.")).override_failure_message("nobody told the player: " + _t.toast_text()).is_true()


## The host clears once for everybody: one clear frame, one new number and one line naming who cleared.
func test_the_host_clears_once_for_everybody() -> void:
	await _room("host")
	var number: Array = _t.net.table_number.wire()
	_t.net.wire.clear()
	await _confirm_clear()
	assert_int(_units()).override_failure_message("the host did not clear").is_equal(0)
	var clears := _sent("clear_objects_networked")
	assert_int(clears.size()).is_equal(1)
	assert_array(_t.net.table_number.wire()).is_equal([number[0], int(number[1]) + 1])
	if clears.size() == 1:
		assert_int(clears[0]["to"]).override_failure_message("not everybody was told").is_equal(0)
		assert_array(clears[0]["p"]["a"]).is_equal([_t.net.table_number.wire(), true])
	assert_int(_t.count("Clear Table: Player 1 cleared the table")).override_failure_message("who cleared the table was not logged").is_equal(1)


## The host confirmed Clear Table while a file was still building its table: the load wins, the loaded units stand.
func test_a_load_that_replaces_the_table_during_the_clear_leaves_the_loaded_units() -> void:
	await _room("host")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var number: Array = _t.net.table_number.wire()
	var release := [false]
	var reached := [false]
	var loaded := [false]
	var real_hook: Callable = _t.main.save_manager.before_table_replaced
	_t.main.save_manager.before_table_replaced = func() -> void:
		reached[0] = true
		while not release[0]:
			await get_tree().process_frame
		await real_hook.call()
	_t.main.save_manager.load_completed.connect(func(_count: int) -> void: loaded[0] = true, CONNECT_ONE_SHOT)
	SoloHarness.load_file(_t.main, SAVE)
	for i in 120:
		if reached[0]:
			break
		await get_tree().process_frame
	assert_bool(reached[0]).override_failure_message("fixture: the load did not wait for its table").is_true()
	await _confirm_clear()
	assert_bool(reached[0]).override_failure_message("fixture: the load ended before the host confirmed").is_true()
	release[0] = true
	for i in 240:
		if loaded[0] and not _t.main.save_manager.is_restore_in_flight():
			break
		await get_tree().process_frame
	assert_bool(loaded[0]).override_failure_message("fixture: the load did not finish").is_true()
	await E2EBoot.settle(get_tree())
	assert_int(_units()).override_failure_message("the loaded table was cleared").is_equal(2)
	assert_array(_t.net.table_number.wire()).is_equal([number[0], int(number[1]) + 1])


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


## A raw request from a guest is ignored, also when it crosses a load: the loaded game stays.
func test_a_request_that_meets_a_load_leaves_the_loaded_game() -> void:
	await _room("host")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var asked: Array = []
	_t.main.save_manager.table_replacing.connect(func() -> void:   # the guest's raw request for the table being loaded
		_t.net._on_raw_command(2, MPCommand.encode("rpc", 1,
			{"m": "request_clear_table", "a": [_t.net.table_number.wire()]}, _t.net.table_number.wire()))
		asked.append(true), CONNECT_ONE_SHOT | CONNECT_DEFERRED)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_int(asked.size()).override_failure_message("fixture: the request was not sent").is_equal(1)
	assert_int(_units()).override_failure_message("the request cleared the game that was being loaded").is_equal(2)
	var state: Dictionary = (_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state").back()["p"] as Dictionary)["state"]
	_t.main._on_network_command("table_stands", {"attempt": state["attempt"]}, 2)
	var number: Array = _t.net.table_number.wire()
	_t.net._on_raw_command(2, MPCommand.encode("rpc", 1, {"m": "request_clear_table", "a": [number]}, number))
	await E2EBoot.settle(get_tree())
	assert_int(_units()).override_failure_message("a raw request cleared the table").is_equal(2)
	assert_array(_t.net.table_number.wire()).is_equal(number)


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
