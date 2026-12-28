extends GdUnitTestSuite
## The room is over for a guest: the host did not come back, or left. What stands at the guest is a copy of the host's game.
## It can be looked at and saved, nobody plays on in it, a computer neither. The game goes on when the save is opened as host.
## Real: the main scene and its own network manager, the list import, the mouse drags, the card's Activate, save and load.
## Constructed: the room. This table was told a table number as a guest is, no other game runs.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const INCH := 0.0254
const SAVE := "user://guests_copy_test.json"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	DirAccess.remove_absolute(SAVE)


func _row(id: String, called: String) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}]}


## A guest's table in round 1: Mine and Other in front, Foe on the far side, out of reach.
func _table(seat: String, level: int) -> void:
	_t = await SkirmishTable.boot(self, seat)
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Mine"), _row("c", "Other")]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("b", "Foe")]}, 2, seat == "S")
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = level
	_put("Mine", 0.0, 14.0)
	_put("Other", 14.0, 14.0)
	_put("Foe", 0.0, -20.0)
	_t.main.network_manager.is_host = false
	_t.main.network_manager.table_number.take_over(["room", 1])
	await _t.runner.simulate_frames(5)


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _put(called: String, x_in: float, z_in: float) -> void:
	var u := _unit(called)
	for i in u.models.size():
		var n: Node3D = (u.models[i] as ModelInstance).node
		n.global_position = Vector3((x_in + i * 1.5 - 3.0) * INCH, n.global_position.y, z_in * INCH)


func _at(called: String) -> Array:
	return _unit(called).get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z).snapped(Vector2(0.0001, 0.0001)))


func _table_now() -> Array:
	return ["Mine", "Other", "Foe"].map(func(n: String) -> Array: return [n, _at(n), _unit(n).is_activated])


func _host_is_gone(how: String) -> void:
	if how == "left":
		RoundHarness.peer_session_ended(_t.main, 1)
	else:
		ReplacedTable.lose_the_link(_t.main, "rejoin fails")
	await _t.runner.simulate_frames(4)


## The card takes every key until it is gone.
func _stay() -> void:
	assert_bool(_t.press_button("Stay")).override_failure_message("the guest was not told").is_true()
	await _t.runner.simulate_frames(4)


## What a player tries: Activate, a drag, End, Next round. Then the computer would answer.
func _play_on() -> void:
	if await _t.start(_unit("Other")):
		await _t.walk(_unit("Other"), 0.0, -4.0, CoreActivation.CAP_ADVANCE)
		await _t.end(_unit("Other"))
	await _t.walk(_unit("Mine"), 0.0, -4.0, CoreActivation.CAP_ADVANCE)
	_t.main.next_round_btn.pressed.emit()
	await _t.runner.simulate_frames(2)
	for card: Node in _t.main.get_children():
		if card is PromptCard and not card.is_queued_for_deletion():
			card.ok_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	await RoundHarness.after_activation(_t.main)
	await _t.runner.simulate_frames(4)


func test_nobody_plays_on_in_the_copy(seat: String, level: int, how: String, test_parameters := [
		["H", RulesAutomation.Level.AUTOMATIC, "lost"], ["H", RulesAutomation.Level.MANUAL, "left"], ["S", RulesAutomation.Level.AUTOMATIC, "lost"]]) -> void:
	await _table(seat, level)
	await _host_is_gone(how)
	assert_bool(_t.press_button("Stay")).override_failure_message("the guest was not told").is_true()
	var before := _table_now()
	await _play_on()
	assert_array(_table_now()).override_failure_message("somebody played on:\n%s" % "\n".join(_t.lines)).is_equal(before)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
	assert_bool(_t.main.next_round_btn.disabled).override_failure_message("Next round is offered").is_true()


## Everything of the table that a save holds of a unit: places, turns, who lives, wounds, marks.
func _all_of_it() -> Array:
	return _t.main.opr_army_manager.get_all_game_units().map(func(u: GameUnit) -> Array:
		return [u.get_name(), u.is_activated, u.is_fatigued, u.is_shaken, u.casts_current] + u.models.map(func(m: ModelInstance) -> Array:
			var n: Node3D = m.node
			return [m.is_alive, m.wounds_current, n.global_position.snappedf(0.0001), snappedf(n.rotation.y, 0.001), n.get_meta("locked", false)]))


func _key(code: Key, ctrl := false, shift := false) -> void:
	for down: bool in [true, false]:
		var k := InputEventKey.new()
		k.keycode = code
		k.ctrl_pressed = ctrl
		k.shift_pressed = shift
		k.pressed = down
		_t.main.get_viewport().push_input(k)
		await _t.runner.simulate_frames(6)


## Every way that changes a figure or a counter is held, and the player hears the same sentence each time.
func test_nothing_changes_in_the_copy(way: String, test_parameters := [["delete"], ["backspace"], ["rows"], ["arrow"], ["lock"], ["turn"],
		["group turn"], ["quarter turn"], ["paste"], ["undo"], ["menu"], ["wounds"], ["shaken"], ["fatigued"], ["army"]]) -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	var om: Node = _t.main.object_manager
	var figures := _unit("Mine").models.map(func(m: ModelInstance) -> Node3D: return m.node)
	om.copy_to_clipboard()
	await _host_is_gone("left")
	await _stay()
	om.deselect_all()
	for n: Node3D in figures:
		om._add_to_selection(n)
	assert_int(om.get_selected_objects().size()).override_failure_message("nothing can be selected in the copy").is_equal(5)
	var before := _all_of_it()
	match way:
		"delete": await _key(KEY_DELETE)
		"backspace": await _key(KEY_BACKSPACE)
		"rows": await _key(KEY_3)
		"arrow": await _key(KEY_A, false, true)
		"lock": await _key(KEY_L)
		"turn": await _key(KEY_R)
		"group turn": await _key(KEY_R, false, true)
		"quarter turn": await _key(KEY_R, true)
		"paste": await _key(KEY_V, true)
		"undo": await _key(KEY_Z, true)
		"menu": om.context_menu_requested.emit(Vector2(300, 300), om.get_selected_objects())
		"army": await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Mine")]}, 1)
		_:
			_t.main.unit_dock._presented_unit = _unit("Mine")
			_t.main.unit_dock._card_action(way)
	await _t.runner.simulate_frames(3)
	assert_array(_all_of_it()).override_failure_message("%s changed the copy" % way).is_equal(before)
	assert_bool(_t.main.is_radial_menu_open()).is_false()
	assert_bool(_t.main.radial_menu_controller.wounds_dialog.visible).is_false()
	assert_bool(_t.toast_shows("This is a copy of the host's game")).override_failure_message("%s: no word to the player" % way).is_true()


## A figure in the hand goes back to where it was picked up, and an open counter closes, when the room ends.
func test_what_is_in_the_hand_when_the_room_ends() -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	var om: Node = _t.main.object_manager
	var before := _all_of_it()
	var held: Node3D = (_unit("Mine").models[0] as ModelInstance).node
	om.deselect_all()
	om._add_to_selection(held)
	om._start_dragging(Vector2(400, 300))
	assert_bool(om._is_dragging).override_failure_message("fixture: nothing is in the hand").is_true()
	held.global_position.x += 3.0 * INCH
	_t.main.radial_menu_controller.card_open_wounds(_unit("Foe"))
	assert_bool(_t.main.radial_menu_controller.wounds_dialog.visible).override_failure_message("fixture: no counter is open").is_true()
	await _host_is_gone("left")
	assert_bool(_t.main.radial_menu_controller.wounds_dialog.visible).override_failure_message("the counter is still open").is_false()
	assert_bool(om._is_dragging).is_false()
	assert_array(_all_of_it()).is_equal(before)


## Looking stays: a unit can be selected, and F and the camera keys say nothing.
func test_looking_is_free_in_the_copy() -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	await _host_is_gone("left")
	await _stay()
	_t.main.object_manager._add_to_selection((_unit("Mine").models[0] as ModelInstance).node)
	for code: Key in [KEY_F, KEY_A, KEY_D, KEY_G, KEY_M]:
		await _key(code)
	assert_int(_t.main.object_manager.get_selected_objects().size()).is_equal(1)
	assert_bool(_t.toast_shows("This is a copy of the host's game")).is_false()


## The host was lost in the middle of an activation: the save holds that activation from its start, as every save does.
func test_the_save_of_the_copy_goes_on() -> void:
	await _table("H", RulesAutomation.Level.AUTOMATIC)
	var start := _at("Mine")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.walk(_unit("Mine"), 0.0, -4.0, CoreActivation.CAP_ADVANCE)
	assert_array(_at("Mine")).override_failure_message("fixture: it did not walk").is_not_equal(start)
	await _host_is_gone("lost")
	assert_int(_t.main.save_manager.save_game(SAVE)).override_failure_message("the copy cannot be saved").is_equal(OK)
	assert_int(await ArmyImportFlow.load_save(_t.main, SAVE)).is_equal(OK)
	await _t.runner.simulate_frames(10)
	assert_array(_at("Mine")).override_failure_message("\n".join(_t.lines)).is_equal(start)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message("the opened save cannot be played").is_true()
	await _t.walk(_unit("Mine"), 0.0, -4.0, CoreActivation.CAP_ADVANCE)
	assert_array(_at("Mine")).is_not_equal(start)


## The host asks for a new board and is gone before this player has answered. Nobody hears an answer any more: the question goes
## with the room, and the board stays. No army is on the table yet.
func test_the_question_about_a_board_goes_with_the_room(how: String, test_parameters := [["left"], ["lost"]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var board := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}
	assert_bool(_t.main.apply_generated_board(board)).override_failure_message("fixture: the board is laid").is_true()
	_t.main.network_manager.is_host = false
	_t.main.network_manager.table_number.take_over(["room", 1])
	_t.main.on_board_command("propose_new_board", {"board": GeneratedBoard.resolve("tiefwerk", 913825)}, 1)
	await _t.runner.simulate_frames(3)
	assert_int(_questions()).override_failure_message("fixture: nobody was asked").is_equal(1)
	await _host_is_gone(how)
	assert_int(_questions()).override_failure_message("the question still stands").is_equal(0)
	_t.press_button("Agree")
	assert_str(GeneratedBoard.code(_t.main.generated_board())).is_equal("TW-1-42")


func _questions() -> int:
	return get_tree().get_nodes_in_group(&"table_question").filter(func(card: Node) -> bool: return not card.is_queued_for_deletion()).size()


## The copy is that player's own table: Clear Table works there as offline.
func test_clear_table_works_in_the_copy() -> void:
	await _table("H", RulesAutomation.Level.AUTOMATIC)
	await _host_is_gone("lost")
	await _stay()
	_t.main.clear_all_btn.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Clear Table")).override_failure_message("the copy asked no question").is_true()
	await _t.runner.simulate_frames(6)
	assert_array(_t.main.opr_army_manager.get_all_game_units()).override_failure_message("the copy kept its units").is_empty()


## Another room replaces the copy, and there the guest plays.
func test_another_room_ends_the_copy() -> void:
	await _table("H", RulesAutomation.Level.AUTOMATIC)
	await _host_is_gone("lost")
	_t.main.object_manager.clear_all_objects(false)
	await _t.runner.simulate_frames(4)
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Mine")]}, 1)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_put("Mine", 0.0, 14.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
