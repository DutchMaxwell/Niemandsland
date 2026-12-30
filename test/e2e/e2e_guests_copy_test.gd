extends GdUnitTestSuite
## The room is over for a guest: the host did not come back, or left. What stands at the guest is a copy of the host's game.
## It can be looked at and saved, nobody plays on in it, a computer neither. The game goes on when the save is opened as host.
## Real: the main scene and its own network manager, the list import, the mouse drags, the card's Activate, save and load.
## Constructed: the room. This table was told a table number as a guest is, no other game runs.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const INCH := 0.0254
const SAVE := "user://guests_copy_test.json"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if _t.net != null:
			Reserve.connect_drag_owner(_t.main, _t.real_net())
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


## This guest's net reaches nobody, so the word of the host is given at this table.
func _host_lets_start(called: String) -> bool:
	_t.main.network_manager.is_host = true
	var begun: bool = await _t.start(_unit(called))
	_t.main.network_manager.is_host = false
	return begun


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
			return [m.is_alive, m.wounds_current, n.global_position.snappedf(0.0001), snappedf(n.rotation.y, 0.001), n.get_meta("locked", false)])) \
		+ [get_tree().get_nodes_in_group("sandbox_terrain").size()]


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
	await _try(way)
	await _t.runner.simulate_frames(3)
	assert_array(_all_of_it()).override_failure_message("%s changed the copy" % way).is_equal(before)
	assert_bool(_t.main.is_radial_menu_open()).is_false()
	assert_bool(_t.main.radial_menu_controller.wounds_dialog.visible).is_false()
	assert_bool(_t.toast_shows("This is a copy of the host's game")).override_failure_message("%s: no word to the player" % way).is_true()


func _try(way: String) -> void:
	var om: Node = _t.main.object_manager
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
		"round": _t.main.next_round_btn.pressed.emit()
		"clear": await ReplacedTable.clear_table(_t.main)
		"terrain":
			var shelf := ReplacedTable.terrain_shelf(_t.main)
			shelf.open()
			var list: ItemList = shelf.find_children("*", "ItemList", true, false)[0]
			list.select(0)
			list.item_selected.emit(0)   # a pick
			list.item_activated.emit(0)   # Place
		"drag": om._start_dragging(Vector2(400, 300))
		"menu": om.context_menu_requested.emit(Vector2(300, 300), om.get_selected_objects())
		"army": await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Mine")]}, 1)
		_:
			_t.main.unit_dock._presented_unit = _unit("Mine")
			_t.main.unit_dock._card_action(way)


## The own link or the host's is lost: nothing changes on the guest's table, and the player hears why. Once the host's table
## stands here again it can be changed.
func test_nothing_changes_while_the_host_is_away(whose: String, way: String, test_parameters := [["own", "delete"], ["host", "turn"],
		["own", "wounds"], ["host", "drag"], ["own", "round"], ["host", "menu"], ["own", "army"], ["own", "clear"]]) -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	var om: Node = _t.main.object_manager
	var state := _hosts_table()
	if whose == "own":
		ReplacedTable.link_drops(_t.main)
	else:
		ReplacedTable.host_pauses(_t.main)
	await _pick_mine()
	var before := _all_of_it()
	await _try(way)
	assert_array(_all_of_it()).override_failure_message("%s changed the table" % way).is_equal(before)
	assert_bool(om._is_dragging or _t.main.is_radial_menu_open() or _t.main.radial_menu_controller.wounds_dialog.visible).is_false()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
	if way != "drag":
		assert_bool(_t.toast_shows("Wait until the host's table stands")).override_failure_message("%s: no word to the player" % way).is_true()
	await _arrives(state)
	await _pick_mine()
	before = _all_of_it()
	await _try("delete")
	assert_array(_all_of_it()).override_failure_message("the table stands and is still closed").is_not_equal(before)


## The computer's turn on F11 and the vote for the start are entries too.
func test_no_turn_and_no_vote_while_the_host_is_away(key: bool, test_parameters := [[true], [false]]) -> void:
	await _table("S", RulesAutomation.Level.AUTOMATIC)
	if not key:
		_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	ReplacedTable.link_drops(_t.main)
	var before := _all_of_it()
	if key:
		await _key(KEY_F11)
	else:
		(_t.main.find_child("StartGameButton", true, false) as Button).pressed.emit()
	await _t.runner.simulate_frames(60)
	assert_array(_all_of_it()).override_failure_message("\n".join(_t.lines)).is_equal(before)
	assert_bool(_t.toast_shows("Wait until the host's table stands")).is_true()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_equal(not key)


## What is open when the host is lost closes without an answer: the question about the next round, the choice of a target,
## the Sort Table confirmation, a Second Wind card.
func test_what_is_open_closes_with_the_hosts_link(what: String, test_parameters := [["round"], ["target"], ["sort"],
		["second wind"]]) -> void:
	await _table("O" if what == "second wind" else "H", RulesAutomation.Level.AUTOMATIC if what in ["target", "second wind"] else RulesAutomation.Level.MANUAL)
	var is_open := func() -> bool: return SoloHarness.targeting_unit(_t.main) != null if what == "target" \
			else _t.main.get_children().any(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	match what:
		"round":
			await _try("round")
		"sort":
			ReplacedTable.open_sort_question(_t.main)
		"second wind":
			SecondWindPrompt.on_command(_t.main, "second_wind_request",
					{"slot": _t.main._local_slot(), "round": _t.main.opr_army_manager.current_round, "units": [_unit("Mine").unit_id]}, 1)
		"target":
			_put("Foe", 0.0, -4.0)
			assert_bool(await _host_lets_start("Mine")).is_true()
			await _t.main.solo_begin_targeting(_unit("Mine"), false)
	await _t.runner.simulate_frames(3)
	assert_bool(is_open.call()).override_failure_message("fixture: nothing is open:\n" + "\n".join(_t.lines)).is_true()
	ReplacedTable.host_pauses(_t.main)
	await _t.runner.simulate_frames(3)
	assert_bool(is_open.call()).is_false()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)


## Sort Table changes nothing on a table that is only to look at, and says why.
func test_sort_table_does_nothing_while_the_host_is_away() -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	ReplacedTable.host_pauses(_t.main)
	var before := _all_of_it()
	ReplacedTable.sort_table(_t.main)
	await _t.runner.simulate_frames(3)
	assert_array(_all_of_it()).override_failure_message("sorted a table that is only to look at").is_equal(before)
	assert_bool(_t.toast_shows("Wait until the host's table stands")).is_true()


## The room ends while the host's table is being built here, before its first unit stands or in the middle: the table has come
## whole, so the build goes on, and what stands then is the copy. The player is told once it stands.
func test_the_room_ends_while_the_hosts_table_is_built(units: int, how: String, test_parameters := [[0, "left"], [1, "left"], [0, "server"]]) -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	var before := _all_of_it()
	ReplacedTable.build_full_table(_t.main, _hosts_table())
	for i in 300:
		if _t.main.opr_army_manager.get_all_game_units().size() >= units:
			break
		await get_tree().process_frame
	assert_bool(_t.main.save_manager.is_restore_in_flight()).override_failure_message("fixture: the build is over").is_true()
	assert_int(_t.main.opr_army_manager.get_all_game_units().size()).override_failure_message("fixture: too many units stand").is_less(3).is_greater_equal(units)
	if how == "left":
		RoundHarness.peer_session_ended(_t.main, 1)
	else:
		ReplacedTable.server_gone(_t.main)
	assert_bool(_t.press_button("Stay")).override_failure_message("the offer came before the table").is_false()
	await _t.main.save_manager.restore_settled()
	await _t.runner.simulate_frames(6)
	assert_array(_all_of_it()).override_failure_message("the host's table did not come to stand").is_equal(before)
	await _stay()
	await _pick_mine()
	await _try("delete")
	assert_array(_all_of_it()).override_failure_message("the copy can be played on").is_equal(before)
	assert_bool(_t.toast_shows("This is a copy of the host's game")).is_true()


## The host's question about the reserves waits behind the table it belongs to. When the host is gone before that table stands,
## nobody is asked on the closed table. After its return the host asks again, and then the player is asked.
func test_a_question_that_waits_for_the_table(lost: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O", RulesAutomation.Level.AUTOMATIC)
	_t.main.opr_army_manager.current_round = 2
	var reserve := _t.unit("gf", 1, "Reserve", 1, 1, 60.0, 0.0, {}, ["Ambush"])
	reserve.unit_properties["ambush_reserve"] = true
	var figure: Node3D = (reserve.models[0] as ModelInstance).node   # only one that stands as a spawned one does is in the table
	figure.reparent(_t.main.object_manager)
	figure.add_to_group("selectable")
	figure.add_to_group("opr_unit")
	_t.net.table_rebuilding = _t.real_net().table_rebuilding
	var state := _hosts_table()
	assert_int((state["objects"] as Array).size()).override_failure_message("fixture: the reserve is not in the host's table").is_equal(16)
	var table_and_question := func() -> void:   # as the host pushes them to a player who is back
		ReplacedTable.build_full_table(_t.main, state)
		_t.net._on_raw_command(1, MPCommand.encode("restore_rules_automation", 1, {}, state["table_number"]))
		_t.net._on_raw_command(1, MPCommand.encode("request_ambush_turn", 1, {"round": 2, "slot": 1}, state["table_number"]))
	table_and_question.call()
	assert_bool(Reserve.prompt_open(_t.main) or _t.net._held_frames.is_empty()).override_failure_message("fixture: the question did not wait").is_false()
	if lost:
		ReplacedTable.host_pauses(_t.main)
	await _the_table_stands()
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("asked on a closed table, or not at all").is_equal(not lost)
	if lost:
		table_and_question.call()
		await _the_table_stands()
		assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("the question after the return is lost").is_true()


## Sort Table heals and revives everybody. Pressed at another table while the host's table is being built here, it waits for the units it
## is meant for, and a figure that falls after it stays off.
func test_sort_table_waits_for_the_table() -> void:
	await _table("O", RulesAutomation.Level.AUTOMATIC)
	_t.net.table_rebuilding = _t.real_net().table_rebuilding
	var says := func(what: String, args: Array) -> void:
		_t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": what, "a": args}, ["room", 1]))
	for m: ModelInstance in _unit("Mine").models:   # only one that stands as a spawned one does is in the table
		m.node.add_to_group("selectable")
		m.node.add_to_group("opr_unit")
	var id := _unit("Mine").unit_id   # the table is empty while it is built
	says.call("sync_model_wounds", [id, 4, 0, false])
	assert_int(_unit("Mine").get_alive_count()).override_failure_message("fixture: no casualty").is_equal(4)
	var state := _hosts_table()
	ReplacedTable.build_full_table(_t.main, state)
	says.call("sync_sort_table", [])
	says.call("sync_model_wounds", [id, 1, 0, false])
	await _the_table_stands()
	assert_array(_unit("Mine").models.map(func(m: ModelInstance) -> bool: return m.is_alive)).is_equal([true, false, true, true, true])


func _the_table_stands() -> void:
	await _t.main.save_manager.restore_settled()
	await _t.runner.simulate_frames(4)
	_t.net.hand_out_held()
	await _t.runner.simulate_frames(6)


## A build that has not even begun yet (another restore holds the turn) does not lose the table that stands already: that one
## becomes the copy, not an empty lobby.
func test_the_room_ends_before_the_waiting_table_is_even_started() -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	var before := _all_of_it()
	var gen: int = await _t.main.save_manager.begin_restore()   # stands in for an army stream that holds the turn
	var state := _hosts_table()
	ReplacedTable.build_full_table(_t.main, state)
	RoundHarness.peer_session_ended(_t.main, 1)
	_t.main.save_manager.end_restore(gen)
	await _t.runner.simulate_frames(60)
	assert_array(_all_of_it()).override_failure_message("the table that stood is gone").is_equal(before)
	assert_bool(_t.main.copy_refuses()).is_true()
	assert_bool(_t.toast_shows("This is a copy of the host's game")).is_true()


## Nothing ever stood on this guest's table: the host going away is no copy to look at or to save, only the plain word that
## the room is over.
func test_the_room_ends_in_an_empty_lobby() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.network_manager.is_host = false
	_t.main.network_manager.table_number.take_over(["room", 1])
	RoundHarness.peer_session_ended(_t.main, 1)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main.copy_refuses()).is_false()
	assert_bool(_t.press_button("Back to menu")).override_failure_message("the lobby was not told the host left").is_true()


## The guest is choosing a reserve for Ambush when the host is lost: the question closes, and no answer goes out.
func test_the_ambush_question_closes_with_the_hosts_link() -> void:
	await _table("O", RulesAutomation.Level.AUTOMATIC)
	_t.main.opr_army_manager.current_round = 2
	var reserve := _t.unit("gf", 1, "Reserve", 1, 1, 60.0, 0.0, {}, ["Ambush"])
	reserve.unit_properties["ambush_reserve"] = true
	Reserve.online_owner_turn(_t.main, 2, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("fixture: nobody is asked").is_true()
	ReplacedTable.host_pauses(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("the question is still open").is_false()
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(10)
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "ambush_turn_done").size()).is_zero()
	assert_bool(SoloController.unit_in_reserve(reserve)).is_true()


## The host is lost while the arrivals of a round are open. This table goes on saying who places, and its save, made while the
## host is away or from the copy, asks for the reserve again when it is opened as host.
func test_the_open_arrivals_stay_in_the_save(room_over: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O", RulesAutomation.Level.AUTOMATIC)
	_t.main.opr_army_manager.current_round = 2
	var reserve := _t.unit("gf", 1, "Reserve", 1, 1, 60.0, 0.0, {}, ["Ambush"])
	reserve.unit_properties["ambush_reserve"] = true
	for m: ModelInstance in reserve.models:
		m.node.reparent(_t.main.object_manager)
		m.node.add_to_group("selectable")
		m.node.add_to_group("opr_unit")
	_t.main.opr_army_manager.rule_state["open_arrivals"] = {"round": 2, "last": 2, "passed": [], "growth": false, "opener": 1}
	await _arrives(_hosts_table().merged({"ambush_placing": 1, "turn_state": 0}))   # nobody is on turn yet
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC   # the agreed level comes behind the table
	assert_bool(ReplacedTable.arrivals_noted(_t.main)).override_failure_message("fixture: the host's table names no arrivals").is_true()
	ReplacedTable.host_pauses(_t.main)
	await _t.runner.simulate_frames(4)
	assert_str(_t.main.hotseat_turn_refusal(1)).is_equal("P1 is still placing from Ambush.")
	if room_over:
		await _host_is_gone("left")
		await _stay()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if not room_over:
		await _host_is_gone("left")
		await _stay()
	assert_int(await ArmyImportFlow.load_save(_t.main, SAVE)).is_equal(OK)
	await _t.runner.simulate_frames(20)
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("the save has lost the arrivals:\n%s" % "\n".join(_t.lines)).is_true()
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(10)
	assert_str(_t.main.hotseat_turn_refusal(1)).is_empty()


## A figure or a block that is being turned, alone or in a drag, stands as it was picked up when the host is lost or the room is
## over. Nothing of it can be undone, and no other table hears of it.
func test_a_held_turn_goes_back(what: String, dragged: bool, how: String, test_parameters := [["figure", false, "pause"],
		["figure", true, "pause"], ["block", true, "pause"], ["figure", false, "left"], ["figure", true, "server gone"]]) -> void:
	await _table("O" if how == "pause" else "H", RulesAutomation.Level.MANUAL)
	var om: Node = _t.main.object_manager
	if how == "pause":
		Reserve.connect_drag_owner(_t.main, _t.net)
	var held: Node3D = (_unit("Mine").models[0] as ModelInstance).node
	if what == "block":
		var guard := _t.unit("aofr", 1, "Guard", 5, 1, -14.0, 14.0)
		guard.unit_properties["regiment_mode"] = true
		held = _t.main.opr_army_manager.form_regiment(guard).tray
		await _t.runner.simulate_frames(4)
	om.deselect_all()
	om._add_to_selection(held)
	var before := _all_of_it()
	var stood := held.global_transform
	var could_undo: bool = _t.main.undo_manager.can_undo()
	if dragged:
		om._start_dragging(Vector2(400, 300))
		held.global_position.x += 3.0 * INCH
	var hold := InputEventKey.new()
	hold.keycode = KEY_R
	hold.shift_pressed = true
	hold.pressed = true
	_t.main.get_viewport().push_input(hold)
	await _t.runner.simulate_frames(10)
	assert_bool(held.global_transform.is_equal_approx(stood)).override_failure_message("fixture: nothing turns").is_false()
	if _t.net != null:
		_t.net.wire.clear()
	match how:
		"pause": ReplacedTable.host_pauses(_t.main)
		"left": RoundHarness.peer_session_ended(_t.main, 1)
		"server gone": ReplacedTable.server_gone(_t.main)
	await _t.runner.simulate_frames(10)
	assert_array(_all_of_it()).override_failure_message("it stayed turned, or turns on").is_equal(before)
	assert_vector(held.global_position).is_equal_approx(stood.origin, Vector3.ONE * 0.0001)
	assert_float(angle_difference(held.global_rotation.y, stood.basis.get_euler().y)).is_equal_approx(0.0, 0.001)
	var up: InputEventKey = hold.duplicate()
	up.pressed = false
	_t.main.get_viewport().push_input(up)
	await _t.runner.simulate_frames(3)
	assert_array(_all_of_it()).is_equal(before)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("a turn nobody finished can be undone").is_equal(could_undo)
	if _t.net != null:
		assert_array(_told()).override_failure_message("the other tables hear of it").is_empty()


## The moves and turns this table has sent.
func _told() -> Array:
	return _t.net.wire.map(func(f: Dictionary) -> String: return str(f.p.get("m", "")) if f.p is Dictionary else "").filter(func(m: String) -> bool:
		return m.begins_with("move_") or m.begins_with("sync_move") or m.begins_with("rotate_") or m == "sync_regiment_pose")


## A server that is gone ends the room as well: the table is a copy, and a game that is opened afterwards is played with no host.
func test_a_server_that_is_gone_ends_the_wait() -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	ReplacedTable.host_pauses(_t.main)
	ReplacedTable.server_gone(_t.main)
	await _t.runner.simulate_frames(4)
	await _pick_mine()
	assert_bool(_t.main.copy_refuses()).override_failure_message("the copy can be played on").is_true()
	assert_bool(_t.toast_shows("This is a copy of the host's game")).is_true()
	await _stay()
	assert_int(await ArmyImportFlow.load_save(_t.main, SAVE)).is_equal(OK)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main.copy_refuses()).override_failure_message("the opened game still waits for a host").is_false()


## The link is lost on the way into a room, before the host's first table: when the room is given up, this table waits for
## nobody. A saved game is opened and played, with no host.
func test_a_join_that_fails_leaves_no_closed_table(how: String, test_parameters := [["rejoin fails"], ["left"]]) -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	ReplacedTable.host_pauses(_t.main)   # of the room before
	ReplacedTable.join_begins(_t.main)
	ReplacedTable.link_drops(_t.main)
	if how == "left":
		ArmyImportFlow.leave_the_room(_t.main)
	else:
		ReplacedTable.lose_the_link(_t.main, how)
	assert_int(await ArmyImportFlow.load_save(_t.main, SAVE)).is_equal(OK)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main.copy_refuses()).override_failure_message("the opened game still waits for a host").is_false()
	await _pick_mine()
	var before := _all_of_it()
	await _try("delete")
	assert_array(_all_of_it()).override_failure_message("the table is closed with no host").is_not_equal(before)


## The same while the host's table is being built here, and a second loss in the middle of it leaves it closed.
func test_a_table_is_closed_while_it_is_built(lost_again: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H", RulesAutomation.Level.MANUAL)
	assert_bool(_t.main.copy_refuses()).is_false()
	var state := _hosts_table()
	ReplacedTable.build_full_table(_t.main, state)
	assert_bool(_t.main.copy_refuses()).override_failure_message("open while it is built").is_true()
	if lost_again:
		ReplacedTable.host_pauses(_t.main)
		await _t.runner.simulate_frames(30)
		assert_bool(_t.main.copy_refuses()).override_failure_message("open after the second loss").is_true()
	await _arrives(state)
	assert_bool(_t.main.copy_refuses()).override_failure_message("still closed").is_false()


func _hosts_table() -> Dictionary:
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	return state.merged({"_host_version": _t.main.network_manager.get_game_version(), "table_number": ["room", 1], "attempt": 1})


func _arrives(state: Dictionary) -> void:
	var ended: Array = []
	ReplacedTable.build_full_table(_t.main, state, ended)
	for i in 300:
		if not ended.is_empty():
			break
		await get_tree().process_frame
	assert_int(ended.size()).override_failure_message("fixture: the host's table does not stand").is_equal(1)


func _pick_mine() -> void:
	_t.main.object_manager.deselect_all()
	for m: ModelInstance in _unit("Mine").models:
		_t.main.object_manager._add_to_selection(m.node)
	await _t.runner.simulate_frames(1)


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
	assert_bool(await _host_lets_start("Mine")).is_true()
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
	ReplacedTable.board_command(_t.main, "ask_new_board", {"id": 1, "board": GeneratedBoard.resolve("tiefwerk", 913825), "by": 3}, 1)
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
