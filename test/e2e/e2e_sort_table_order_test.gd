extends GdUnitTestSuite
## Sort Table heals, revives and puts back everybody, at every table of the room. So its place among the other words must be the same at
## every table: the host gives it. A guest's press is a wish that goes to the host alone, and the host's word sorts all tables.
## Real: main.tscn, the list import, the question's OK, the frames as they arrive, the build of the host's full table.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const ROOM := ["room", 1]

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


func _row(id: String, called: String) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}]}


## This table is the host's or a guest's, with the unit of each player. Two guests, peers 2 and 3, are in the room beside the host, peer 1.
func _table(host: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("a", "Mine")]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("b", "Foe")]}, 2)
	_t.main.object_manager._network_manager = _t.net   # the word of a sort goes out over it
	_t.net.is_host = host
	_t.net.peer_to_slot = {1: 1, 2: 2, 3: 3}
	_t.net.slot_to_peer = {1: 1, 2: 2, 3: 3}
	_t.net.table_number.take_over(ROOM)
	_t.net.table_rebuilding = _t.real_net().table_rebuilding
	await _t.runner.simulate_frames(5)
	_t.net.wire.clear()


## `number` when the sender knows more, or another table, than this one.
func _says(from: int, what: String, args: Array = [], number: Array = _t.net.table_number.stamp()) -> void:
	_t.net._on_raw_command(from, MPCommand.encode("rpc", 1, {"m": what, "a": args}, number))


func _foe() -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == "Foe":
			return u
	return null


## Which figures of Foe stand.
func _stand() -> Array:
	return _foe().models.map(func(m: ModelInstance) -> bool: return m.is_alive)


## The sorts this table has sent: to whom.
func _sorts() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_sort_table").map(func(f: Dictionary) -> int: return f.to)


## The host's answer to a wish, the first one of this table (peer 2).
func _answer(sorted := true, asked_by := 2, nr := 1) -> void:
	_says(1, "sync_sort_table", [asked_by, sorted, nr])


func _the_table_stands() -> void:
	await _t.main.save_manager.restore_settled()
	await _t.runner.simulate_frames(4)
	_t.net.hand_out_held()
	await _t.runner.simulate_frames(6)


## The host's table as it goes out, with the figures `off` of Foe gone.
func _full_table(off: Array, number: Array, attempt: int) -> Dictionary:
	var there := _stand()
	for i: int in off:
		(_foe().models[i] as ModelInstance).is_alive = false
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	for i: int in there.size():
		(_foe().models[i] as ModelInstance).is_alive = there[i]
	return state.merged({"_host_version": _t.net.get_game_version(), "table_number": number, "attempt": attempt}, true)


## A guest presses OK. Its own table stays as it is until the host's word comes. When the link is down, it hears that nothing was sorted.
func test_a_guest_asks_the_host(link: bool, test_parameters := [[true], [false]]) -> void:
	await _table(false)
	_says(1, "sync_model_wounds", [_foe().unit_id, 4, 0, false])
	_t.net.sends = link
	ReplacedTable.sort_table(_t.main)
	await _t.runner.simulate_frames(3)
	assert_array(_sorts()).is_equal([1])
	assert_array(_stand()).override_failure_message("the guest has sorted its own table").is_equal([true, true, true, true, false])
	assert_bool(_t.toast_shows("The table is not sorted: no connection to the host.")).is_equal(not link)
	if link:
		_says(1, "sync_sort_table")
		assert_array(_stand()).is_equal([true, true, true, true, true])
		assert_array(_sorts()).override_failure_message("the guest sends the word on").is_equal([1])


## Player 2's seat in a running game with Manual rules: Foe is its own, and a hand may do everything.
func _guests_seat() -> void:
	await _table(false)
	_t.net.my_peer = 2
	_t.net.my_slot = 2
	_t.net.remote_log_event_received.connect(_t.main._on_remote_log_event)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _t.runner.simulate_frames(3)


## What has gone out but where this player looks and points.
func _sent() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		var what := str(f.p.get("m", "")) if f.p is Dictionary else ""
		return not what.begins_with("sync_camera") and not what.begins_with("sync_cursor"))


## What a hand can change on Foe and what the sort takes back: figures, places, counters, markers.
func _all_of_foe() -> Array:
	var foe := _foe()
	return [foe.is_activated, foe.is_fatigued, foe.is_shaken, foe.casts_current] + foe.models.map(func(m: ModelInstance) -> Array:
		return [m.is_alive, m.wounds_current, m.markers.duplicate(), m.node.global_position.snappedf(0.001), snappedf(m.node.rotation.y, 0.001)])


func _key(code: Key, down: bool, shift := false) -> void:
	var k := InputEventKey.new()
	k.keycode = code
	k.shift_pressed = shift
	k.pressed = down
	_t.main.get_viewport().push_input(k)
	await _t.runner.simulate_frames(6)


func _pick_foe() -> void:
	_t.main.object_manager.deselect_all()
	for m: ModelInstance in _foe().models:
		_t.main.object_manager._add_to_selection(m.node)
	await _t.runner.simulate_frames(1)


## One press that changes Foe, as far as the table lets it.
func _hand(way: String) -> void:
	await _pick_foe()
	match way:
		"delete":
			await _key(KEY_DELETE, true)
			await _key(KEY_DELETE, false)
		"minus":
			_t.main.radial_menu_controller.card_open_wounds(_foe())
			_t.main.radial_menu_controller.wounds_dialog.minus_button.pressed.emit()
			_t.main.radial_menu_controller.wounds_dialog.close()
		"turn":
			await _key(KEY_R, true, true)
			await _key(KEY_R, false)
		"drag": await _t.walk(_foe(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
		_:
			_t.main.unit_dock._presented_unit = _foe()
			_t.main.unit_dock._card_action(way)
	await _t.runner.simulate_frames(6)


## From the wish to the host's word no hand changes a guest's table: at the host the change would follow the sort and stay, and here the word
## would take it back. The next press after the word counts, and goes out.
func test_no_hand_changes_the_table_before_the_hosts_word(way: String, test_parameters := [["delete"], ["minus"], ["drag"], ["turn"],
		["fatigued"], ["shaken"]]) -> void:
	await _guests_seat()
	ReplacedTable.sort_table(_t.main)
	await _t.runner.simulate_frames(3)
	var before := _all_of_foe()
	_t.net.wire.clear()
	await _hand(way)
	assert_array(_all_of_foe()).override_failure_message("%s changed the table" % way).is_equal(before)
	assert_array(_sent()).override_failure_message("%s went out behind the wish: %s" % [way, _sent()]).is_empty()
	assert_bool(_t.toast_shows("Wait until the host has sorted the table.")).is_equal(way != "drag")
	_answer()
	assert_array(_all_of_foe()).is_equal(before)
	await get_tree().create_timer(1.7, true, false, true).timeout   # the figures have glided home
	await _hand(way)
	assert_array(_all_of_foe()).override_failure_message("%s is still held" % way).is_not_equal(before)


## What a guest holds or has open when it presses OK is put back and closed first: nothing of it comes behind the wish.
func test_what_is_in_the_hand_goes_back_before_the_wish(what: String, test_parameters := [["drag"], ["turn"], ["wounds"], ["casts"]]) -> void:
	await _guests_seat()
	var om: Node = _t.main.object_manager
	var radial: Node = _t.main.radial_menu_controller
	var before := _all_of_foe()
	var is_open := func() -> bool: return om._is_dragging or om.group_turn_is_held() or radial.wounds_dialog.visible or radial.casts_dialog.visible
	await _pick_foe()
	match what:
		"drag":
			var at: Vector2 = _t.main.get_viewport().get_camera_3d().unproject_position((_foe().models[0] as ModelInstance).node.global_position)
			om._start_dragging(at)
			om._update_drag(at + Vector2(30, 20))
		"turn": await _key(KEY_R, true, true)
		"wounds": radial.card_open_wounds(_foe())
		"casts": radial.card_open_casts(_foe())
	await _t.runner.simulate_frames(3)
	assert_bool(is_open.call()).override_failure_message("fixture: nothing is held or open").is_true()
	ReplacedTable.sort_table(_t.main)
	_t.net.wire.clear()
	assert_bool(is_open.call()).is_false()
	om._stop_dragging()
	await _key(KEY_R, false)
	assert_array(_all_of_foe()).is_equal(before)
	assert_array(_sent()).override_failure_message("behind the wish: %s" % [_sent()]).is_empty()


## The hand is free again with the host's answer, sorted or refused, with a table that replaces the one the wish was for, with the host's table
## after a lost link, and at the latest after five seconds.
func test_the_wait_ends(how: String, test_parameters := [["sorted"], ["refused"], ["replaced"], ["link"], ["time"]]) -> void:
	await _guests_seat()
	var state := _full_table([], ["room", 2] if how == "replaced" else ROOM, 1)
	ReplacedTable.sort_table(_t.main)
	assert_bool(_t.main.copy_refuses()).is_true()
	assert_str(_t.main.only_to_look_at()).override_failure_message("another seat's answer waits too").is_empty()
	match how:
		"sorted":
			_answer()
			assert_bool(_t.main.copy_refuses()).is_false()
			await get_tree().create_timer(1.7, true, false, true).timeout   # the figures have glided home
		"refused": _answer(false)
		"replaced", "link":
			if how == "link":
				ReplacedTable.link_drops(_t.main)
			ReplacedTable.build_full_table(_t.main, state)
			await _the_table_stands()
		"time":
			await get_tree().create_timer(4.0, true, false, true).timeout
			assert_bool(_t.main.copy_refuses()).override_failure_message("free before the host has answered").is_true()
			await get_tree().create_timer(1.2, true, false, true).timeout
	assert_bool(_t.main.copy_refuses()).is_false()
	var before := _all_of_foe()
	await _hand("drag")
	assert_array(_all_of_foe()).override_failure_message("the drag is still held").is_not_equal(before)


## The host has pressed Sort Table itself, or answers another guest, before it handles this wish. Its word sorts here too, and the hands go on
## waiting for the own answer: a figure removed between the two would be back here with the second one, and off at the host.
func test_only_the_own_answer_ends_the_wait(asked_by: int, sorted: bool, test_parameters := [[0, true], [3, true], [3, false]]) -> void:
	await _guests_seat()
	ReplacedTable.sort_table(_t.main)
	_t.net.wire.clear()
	_answer(sorted, asked_by)
	await _hand("delete")
	assert_array(_stand()).override_failure_message("a figure is off between the two words").is_equal([true, true, true, true, true])
	assert_array(_sent()).is_empty()
	_answer()
	await _hand("delete")
	assert_array(_stand()).is_equal([false, false, false, false, false])


## The first answer comes after its five seconds, and this player has pressed again meanwhile: it sorts, and the hands go on waiting for the
## second one. The times are those of a slow host.
func test_a_late_answer_does_not_end_a_newer_wait() -> void:
	await _guests_seat()
	var pause := func(s: float) -> void: await get_tree().create_timer(s, true, false, true).timeout
	ReplacedTable.sort_table(_t.main)
	await pause.call(5.2)
	assert_bool(_t.main.copy_refuses()).override_failure_message("fixture: the first wait is not over").is_false()
	_t.net.wire.clear()
	ReplacedTable.sort_table(_t.main)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_sort_table").map(
			func(f: Dictionary) -> Array: return f.p.a)).is_equal([[0, true, 2]])
	_t.net.wire.clear()
	await pause.call(0.8)
	_answer(true, 2, 1)
	await pause.call(2.0)
	await _hand("delete")
	assert_array(_stand()).override_failure_message("the late answer has freed the hands").is_equal([true, true, true, true, true])
	assert_array(_sent()).is_empty()
	_answer(true, 2, 2)
	await _hand("delete")
	assert_array(_stand()).is_equal([false, false, false, false, false])


## The host answers every wish by name: sorted, refused while an attack is open, and also on a table without units.
func test_every_wish_gets_its_answer(at: String, test_parameters := [["units"], ["terrain only"], ["attack"]]) -> void:
	if at == "terrain only":
		_t = await SkirmishTable.boot(self, "O")
		_t.net.is_host = true
		_t.net.table_number.take_over(ROOM)
		_t.main.object_manager._network_manager = _t.net
	else:
		await _table(true)
	_t.net.wire.clear()
	if at == "attack":
		_t.main._solo_ai_busy = true
	_says(2, "sync_sort_table", [0, true, 7])
	_t.main._solo_ai_busy = false
	var words: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_sort_table")
	assert_array(words.map(func(f: Dictionary) -> Array: return [f.to, f.p.a])).is_equal([[0, [2, at != "attack", 7]]])
	assert_int(_t.net.table_number.sorts).override_failure_message("only a sort counts").is_equal(int(at != "attack"))


## The host sorts when it handles a guest's wish, here behind the army of that guest, and tells everybody. A figure of another guest that
## falls while the wish waits is back at the host and at every guest, and one that falls after the word is off.
func test_every_table_has_the_hosts_order() -> void:
	await _table(true)
	var id := _foe().unit_id
	_t.net.armies_on_their_way[2] = 2
	_says(2, "sync_sort_table")
	_says(3, "sync_model_wounds", [id, 1, 0, false])
	assert_array(_stand()).is_equal([true, false, true, true, true])
	assert_array(_sorts()).override_failure_message("sorted before the army of that guest stands").is_empty()
	_t.net.army_is_over(2, true)
	_t.net.hand_out_held()
	assert_array(_stand()).is_equal([true, true, true, true, true])
	assert_array(_sorts()).override_failure_message("the host does not tell everybody").is_equal([0])
	_says(3, "sync_model_wounds", [id, 2, 0, false])
	var at_the_host := _stand()
	_t.net.is_host = false   # the same words at the third player's table
	_says(1, "sync_sort_table")
	_says(3, "sync_model_wounds", [id, 1, 0, false])
	_says(2, "sync_sort_table")
	assert_array(_stand()).override_failure_message("a guest's word has sorted another guest's table").is_equal([true, false, true, true, true])
	_says(1, "sync_sort_table")
	_says(3, "sync_model_wounds", [id, 2, 0, false])
	assert_array(_stand()).is_equal(at_the_host)


## The host's word comes while its full table is built here: it waits for the units it is meant for. One figure was off in that table, and
## another falls after the word.
func test_the_word_waits_while_the_table_is_built() -> void:
	await _table(false)
	var id := _foe().unit_id
	ReplacedTable.build_full_table(_t.main, _full_table([4], ROOM, 1))
	_says(1, "sync_sort_table")
	_says(1, "sync_model_wounds", [id, 1, 0, false], ROOM + [1])
	await _the_table_stands()
	assert_array(_stand()).is_equal([true, false, true, true, true])


## The host's next table is on its way here twice, and an army that is still built holds the turn. A sort and a figure that fell after it
## came between the two. The second one holds both already, whoever has pressed: the figure stays off.
func test_a_sort_goes_with_the_table_it_was_meant_for(from: int, test_parameters := [[3], [1]]) -> void:
	await _table(false)
	var id := _foe().unit_id
	var next := ["room", 2]
	var first := _full_table([], next, 1)
	var second := _full_table([1], next, 2)
	var turn: int = await _t.main.save_manager.begin_restore()
	_t.net._on_raw_command(1, MPCommand.encode("sync_game_state", 2, {"state": first}))
	_says(from, "sync_sort_table", [], next)
	_says(1, "sync_model_wounds", [id, 1, 0, false], next + [1])
	_t.net._on_raw_command(1, MPCommand.encode("sync_game_state", 3, {"state": second}))
	_t.main.save_manager.end_restore(turn)
	await _the_table_stands()
	assert_array(_t.net.table_number.wire()).override_failure_message("fixture: the second table does not stand").is_equal(next)
	assert_array(_stand()).is_equal([true, false, true, true, true])
