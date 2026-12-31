extends GdUnitTestSuite
## After Sort Table the figures glide home for about a second and a half. Whoever moves, turns or removes one meanwhile has the last word: the
## rest of the way must not take it off its new place, at this table or at another one. But what a player sends before they have seen the sort
## does not pass it: the sort takes the figure home at their own table too.
## Real: main.tscn, the list import, the sort, the drag, the keys, and the frames of one table as they arrive at the other.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const AWAY := Vector3(0.0, 0.0, 6.0 * 0.0254)   # where Foe stands before the sort, seen from its home
## KNOWN LIMIT: these pass a sort their sender had not seen, as they always did. So a passenger of a wreck can stay Shaken, and a unit that has
## boarded can stay activated, on one table only, until the next sort or until the mark is taken off by hand.
const PASSES_A_SORT := ["sync_unit_marker", "sync_unit_activation"]

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
			_t.real_net().table_number = TableNumber.new()
			_t.real_net().peer_to_slot = {}
			_t.real_net().is_host = false
		_t.teardown()
	_t = null


func _row(id: String, called: String) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}]}


func _import(more: Array = []) -> void:
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("b", "Foe")] + more}, 2)


## `more`: units of the same player beside Foe.
func _table(more: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _import(more)
	_t.main.object_manager._network_manager = _t.net
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.table_number.take_over(["room", 1])
	_t.real_net().table_number = _t.net.table_number   # the frames come in there: turns look for the pieces in the tree, the swapped net stands outside
	_t.real_net().peer_to_slot = _t.net.peer_to_slot
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _t.runner.simulate_frames(5)


func _foe(called := "Foe") -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


func _node(i: int) -> Node3D:
	return (_foe().models[i] as ModelInstance).node


## Where each figure of Foe stands and which way it faces.
func _places() -> Array:
	return range(5).map(func(i: int) -> Array: return [_node(i).global_position.snappedf(0.001), snappedf(_node(i).rotation.y, 0.001)])


func _homes() -> Array:
	return _foe().models.map(func(m: ModelInstance) -> Vector3: return Vector3(m.import_position.x, 0.0, m.import_position.z).snappedf(0.001))


## What else the sort and the messages before it decide about Foe: the wounds and who has fallen, the marks, and whether it is aboard.
func _marks() -> Array:
	var figures := _foe().models.map(func(m: ModelInstance) -> Array:
		return [m.wounds_current, m.is_alive, m.node.visible, m.node.get_meta("deleted", false), m.node.has_meta("embarked"), m.markers.size()])
	return [figures, _t.main.opr_army_manager.transport_of(_foe()) == null, _foe().is_shaken, _foe().is_fatigued, _foe().is_activated,
		_foe().unit_properties.get("reanimated_round", 0), _foe().unit_properties.get("activation_started_round", 0)]


## This table is the one of peer `seat`: the host (1), the guest who owns Foe (2), another guest (3). Foe stands away from home, and nobody has
## sorted yet.
func _away_at(seat: int) -> void:
	_t.net.is_host = seat == 1
	_t.real_net().is_host = seat == 1
	_t.net.my_peer = seat
	_t.net.my_slot = seat
	_t.net.table_number.sorts = 0
	for i in 5:
		var m: ModelInstance = _foe().models[i]
		m.reset_wounds()
		_t.main.opr_army_manager.set_loose_model_dead(m.node, 2, false)   # the case before has removed it at this table
		_node(i).global_position = _homes()[i] + AWAY
		_node(i).rotation.y = 0.5


func _arrives(from_peer: int, frame: Dictionary) -> void:
	_t.real_net()._on_raw_command(from_peer, MPCommand.encode(frame.t, 1, frame.p, frame.n))


## The host presses Sort Table, or its word comes to a guest.
func _sort_comes() -> void:
	if _t.net.is_host:
		_t.main.object_manager.sort_table()
	else:
		_arrives(1, {"t": "rpc", "p": {"m": "sync_sort_table", "a": []}, "n": ["room", 1]})


## The sort sends Foe home at the table of `seat`: it is on its way.
func _on_its_way(seat: int) -> void:
	_away_at(seat)
	_sort_comes()
	await _t.runner.simulate_frames(4)
	assert_bool(range(5).any(func(i: int) -> bool: return _node(i).global_position.distance_to(_homes()[i]) < 0.03)) \
		.override_failure_message("fixture: Foe is home already").is_false()
	_t.net.wire.clear()


func _at_rest() -> Array:
	await get_tree().create_timer(1.8).timeout   # the clock of the glide itself
	return _places()


func _pick() -> void:
	_t.main.object_manager.deselect_all()
	for i in 5:
		_t.main.object_manager._add_to_selection(_node(i))


func _key(code: Key, down: bool, shift := false) -> void:
	var k := InputEventKey.new()
	k.keycode = code
	k.shift_pressed = shift
	k.pressed = down
	_t.main.get_viewport().push_input(k)
	await _t.runner.simulate_frames(3)


## Foe is taken up and held long enough to be shown at the other tables.
func _hold() -> void:
	var om: Node = _t.main.object_manager
	_pick()
	var at: Vector2 = _t.main.get_viewport().get_camera_3d().unproject_position(_node(0).global_position)
	om._start_dragging(at)
	for step in 8:
		om._update_drag(at + Vector2(10 * step, 5 * step))
		await _t.runner.simulate_frames(2)


func _hand(way: String) -> void:
	var om: Node = _t.main.object_manager
	match way:
		"drag": await _t.walk(_foe(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
		"drag given up":
			await _hold()
			om.put_down(true, true)
		"turn", "turned home":
			_pick()
			await _key(KEY_R, true, true)
			await _key(KEY_R, false)
		"rows":
			_pick()
			await _key(KEY_2, true)
			await _key(KEY_2, false)
		"delete":
			_pick()
			await _key(KEY_DELETE, true)
			await _key(KEY_DELETE, false)


## The player who owns Foe touches it on its way home. After that both tables stand still, and they show the same: the place the hand gave it, or
## home when the drag was given up. `late`: the frames come when the unit is home already at the other table.
func test_the_hand_has_the_last_word_at_both_tables(way: String, late: bool, test_parameters := [["drag", false], ["drag", true],
		["drag given up", false], ["turn", false], ["turn", true], ["rows", false], ["rows", true], ["delete", false], ["delete", true]]) -> void:
	await _table()
	await _on_its_way(2)
	await _hand(way)
	var sent: Array = _t.net.wire.duplicate(true)
	var here: Array = await _at_rest()
	var homes := here.map(func(p: Array) -> Vector3: return p[0] * Vector3(1, 0, 1)) == _homes()
	assert_bool(homes).override_failure_message("%s: %s, home is %s" % [way, here, _homes()]).is_equal(way == "drag given up")
	await _on_its_way(1)
	if late:
		await _at_rest()
	for frame: Dictionary in sent:
		_arrives(2, frame)
	var there: Array = await _at_rest()
	assert_array(there).override_failure_message("after %s the tables differ:\nhere  %s\nthere %s" % [way, here, there]).is_equal(here)


## The guest who owns Foe moves, turns, holds or removes it, and the host has sorted already: what the guest sends comes in after the sort at the
## host and at another guest, in the glide or later. The sort reaches the guest too and takes the unit home, so it is home at every table, and it
## faces the same way at each: as at its import when that gave it a facing ("turned home"), else as its player has turned it.
func test_nothing_passes_a_sort_its_sender_had_not_seen(way: String, seat: int, late: bool, test_parameters := [["drag", 1, false], ["drag", 1, true],
		["drag", 3, false], ["held", 1, false], ["held", 1, true], ["held", 3, false], ["turn", 1, false], ["turn", 3, true],
		["turned home", 1, false], ["rows", 1, false], ["delete", 1, false], ["delete", 3, true]]) -> void:
	await _table()
	if way == "turned home":
		for m: ModelInstance in _foe().models:
			m.import_rotation = Vector3(0.0, 0.3, 0.0)
	_away_at(2)
	_t.net.wire.clear()
	if way == "held":
		await _hold()
	else:
		await _hand(way)
	assert_array(_t.net.wire).override_failure_message("fixture: nothing was sent").is_not_empty()
	var om: Node = _t.main.object_manager
	if way == "held":   # the last step of the mouse is not sent yet
		om._update_drag(_t.main.get_viewport().get_camera_3d().unproject_position(_homes()[2]))
	_sort_comes()
	if way == "held":
		await _t.runner.simulate_frames(6)
		om._stop_dragging()
	var here: Array = await _at_rest()
	var marks := _marks()
	var sent: Array = _t.net.wire.duplicate(true)
	await _on_its_way(seat)
	if late:
		await _at_rest()
	for frame: Dictionary in sent:
		_arrives(2, frame)
	var there: Array = await _at_rest()
	for places: Array in [here, there]:
		assert_array(places.map(func(p: Array) -> Vector3: return p[0])).override_failure_message("%s: %s" % [way, places]).is_equal(_homes())
	assert_array(there).is_equal(here)
	assert_array(_marks()).override_failure_message("%s: the marks and wounds differ:\nhere  %s\nthere %s" % [way, marks, _marks()]).is_equal(marks)


## Foe boards a transport, or sits in one that is destroyed, and the host has sorted already. A sort leaves nobody aboard, so Foe stands at home at
## both tables and can be taken up. The marks that boarding and a wreck set are left out here: they are the known limit (`PASSES_A_SORT`).
func test_a_sort_leaves_nobody_aboard(what: String, test_parameters := [["boards"], ["wreck"]]) -> void:
	var truck := _row("t", "Truck")
	truck.merge({"size": 1, "rules": [{"name": "Transport", "rating": 11}]}, true)
	await _table([truck])
	_t.real_net().peer_to_slot = {1: 1, 2: 2}   # the host takes only what the owner of a unit sends about it
	var tables := []
	for seat: int in [2, 1]:
		_away_at(seat)
		var am: Node = _t.main.opr_army_manager
		var wreck: ModelInstance = _foe("Truck").models[0]
		wreck.reset_wounds()
		am.set_loose_model_dead(wreck.node, 2, false)
		wreck.node.global_position = _homes()[0] + 2.0 * AWAY
		if what == "wreck":
			assert_bool(am.set_unit_embarked(_foe(), _foe("Truck"), true)).override_failure_message("fixture: Foe cannot board").is_true()
		if seat == 2:
			_t.net.wire.clear()
			if what == "boards":
				_t.main.radial_menu_controller._embark_unit({"game_unit": _foe(), "embark_target": _foe("Truck")})
			else:
				_t.main.object_manager.deselect_all()
				_t.main.object_manager._add_to_selection(wreck.node)
				await _key(KEY_DELETE, true)
				await _key(KEY_DELETE, false)
			assert_bool(am.transport_of(_foe()) == null).override_failure_message("fixture: %s" % what).is_equal(what == "wreck")
		_sort_comes()
		if seat == 1:
			for frame: Dictionary in tables[0][2].filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m not in PASSES_A_SORT):
				_arrives(2, frame)
		var sent: Array = _t.net.wire.duplicate(true)
		var stands: Array = await _at_rest()
		tables.append([stands, _marks(), sent])
		assert_array(stands.map(func(p: Array) -> Vector3: return p[0])).override_failure_message("%s, seat %d" % [what, seat]).is_equal(_homes())
		assert_array([am.transport_of(_foe()) == null, _node(0).has_meta("embarked"), _foe("Truck").unit_properties.get("cargo_unit_ids", [])]) \
			.override_failure_message("%s, seat %d: still aboard" % [what, seat]).is_equal([true, false, []])
	assert_array(tables[1].slice(0, 2)).is_equal(tables[0].slice(0, 2))


## A save, an autosave or the full table for a player who joins, written while Foe glides home, holds Foe at home and facing as it will. On the
## screen it glides on.
func test_a_table_written_on_the_way_holds_the_end_of_it() -> void:
	await _table()
	for m: ModelInstance in _foe().models:
		m.import_rotation = Vector3(0.0, 0.3, 0.0)
	await _on_its_way(1)
	var shown := _places()
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	ReplacedTable.send_table(_t.main, false)
	assert_array(_places()).override_failure_message("the glide has jumped").is_equal(shown)
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.t) == "sync_game_state")
	assert_array(sent).override_failure_message("fixture: no full table went out").is_not_empty()
	var home: Array = await _at_rest()
	assert_array(home.map(func(p: Array) -> Vector3: return p[0])).override_failure_message("the glide has stopped").is_equal(_homes())
	assert_array(state.game_units[0].model_positions).override_failure_message("the save differs from the full table") \
		.is_equal(sent[-1].p.state.game_units[0].model_positions)
	_away_at(2)
	await ReplacedTable.build_full_table(_t.main, sent[-1].p.state)
	await _t.main.save_manager.restore_settled()
	assert_array(_places()).is_equal(home)


## The guest holds Foe when the host sorts, and then leaves without another word: the figures were in that hand, and they are home all the same.
func test_a_held_unit_is_home_when_its_player_leaves() -> void:
	await _table()
	_away_at(2)
	_t.net.wire.clear()
	await _hold()
	var sent: Array = _t.net.wire.duplicate(true)
	_t.main.object_manager.put_down(true)
	_away_at(1)
	for frame: Dictionary in sent:
		_arrives(2, frame)
	assert_float(_node(0).global_position.y).override_failure_message("fixture: the host does not see it held").is_greater(0.0)
	_sort_comes()
	_t.main.object_manager.restore_remote_previews(2)
	assert_array((await _at_rest()).map(func(p: Array) -> Vector3: return p[0])).is_equal(_homes())


## A sort takes home units, no terrain: the host's piece that was moved before the host had seen a guest's sort lies where the host put it.
func test_terrain_moved_before_the_sort_was_seen_stays_moved() -> void:
	await _table()
	var piece: Node3D = _t.main.object_manager.spawn_terrain(Vector3(0.3, 0.0, 0.3), false, 990)
	piece.set_meta("network_id", 990)
	await _on_its_way(3)
	_arrives(1, {"t": "rpc", "p": {"m": "move_objects_batch_networked", "a": [[990, 0.1, 0.0, 0.2]]}, "n": ["room", 1]})
	assert_vector(piece.global_position).is_equal_approx(Vector3(0.1, 0.0, 0.2), Vector3.ONE * 0.001)


## Two players sort at the same moment. Each has seen the own sort when they move on; only who has seen both can move a unit.
func test_two_sorts_at_once(seen: Array, counts: bool, test_parameters := [[["room", 1, 1], false], [["room", 1, 2], true]]) -> void:
	await _table()
	_away_at(1)
	for from_peer: int in [2, 3]:
		_arrives(from_peer, {"t": "rpc", "p": {"m": "sync_sort_table", "a": []}, "n": ["room", 1]})
	await _at_rest()
	var put := _homes()[0] as Vector3 + AWAY
	_arrives(2, {"t": "rpc", "p": {"m": "move_objects_batch_networked", "a": [[int(_node(0).get_meta("network_id")), put.x, put.y, put.z]]},
		"n": seen})
	var stands: Array = await _at_rest()
	assert_vector(stands[0][0]).is_equal((put if counts else _homes()[0] as Vector3).snappedf(0.001))


## The host sorts and then clears the table. The next table counts from the start at the host and at a guest, so a move and a wound that one of
## them tells there count at the other. The figures that were on their way home are gone, and so are their glides.
func test_a_new_table_starts_at_no_sort(host: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	_away_at(1 if host else 2)
	_sort_comes()
	assert_int(_t.net.table_number.sorts).override_failure_message("fixture: the sort does not count").is_equal(1)
	if host:
		await _t.main._do_clear_all()
	else:
		_arrives(1, {"t": "rpc", "p": {"m": "clear_objects_networked", "a": [["room", 2], true]}, "n": []})
	assert_array(_t.net.number_for("rpc", {"m": "move_objects_batch_networked", "a": []})).is_equal(["room", 2])
	await _t.runner.simulate_frames(2)
	assert_dict(_t.main.object_manager._glides).override_failure_message("a glide has outlived its figure").is_empty()
	await _import()
	var other := 2 if host else 1
	var put := _homes()[0] as Vector3 + AWAY
	_arrives(other, {"t": "rpc", "p": {"m": "move_objects_batch_networked", "a": [[int(_node(0).get_meta("network_id")), put.x, put.y, put.z]]},
		"n": ["room", 2]})
	_arrives(other, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [_foe().unit_id, 1, 0, false]}, "n": ["room", 2]})
	assert_vector(_places()[0][0]).override_failure_message("the move on the new table does not count").is_equal(put.snappedf(0.001))
	assert_bool(_foe().models[1].is_alive).override_failure_message("the wound on the new table does not count").is_false()


## A Reanimation that crosses the sort of another player: the sort has healed and placed everybody, but the marks of the round stay as at the
## table of its player.
func test_a_reanimation_keeps_its_marks() -> void:
	await _table()
	_t.real_net().peer_to_slot = {1: 1, 2: 2}
	await _on_its_way(1)
	_arrives(2, {"t": "rpc", "p": {"m": "sync_reanimation", "a": [_foe().unit_id, 2, [[_foe().unit_id, 0, 1, _homes()[0] + AWAY]]]}, "n": ["room", 1]})
	assert_array(["reanimated_round", "activation_started_round"].map(func(k: String) -> int: return int(_foe().unit_properties.get(k, 0)))) \
		.is_equal([2, 2])
	assert_array((await _at_rest()).map(func(p: Array) -> Vector3: return p[0])).is_equal(_homes())


## Who joins after three sorts takes the host's count over with the full table: the first move counts at the others.
func test_the_count_comes_with_the_full_table() -> void:
	await _table()
	_away_at(1)
	_t.net.table_number.sorts = 3
	_t.net.wire.clear()
	ReplacedTable.send_table(_t.main, false)
	var states: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.t) == "sync_game_state")
	assert_array(states).override_failure_message("fixture: no full table went out").is_not_empty()
	_away_at(2)
	await ReplacedTable.build_full_table(_t.main, states[-1].p.state)
	await _t.main.save_manager.restore_settled()
	assert_array(_t.net.number_for("rpc", {"m": "move_objects_batch_networked", "a": []})).is_equal(["room", 1, 3])


## Ctrl+Z on the way home takes back the drag before the sort: Foe stands where that drag began, and not at home.
func test_an_undo_on_the_way_home_counts() -> void:
	await _table()
	_away_at(2)
	await _t.walk(_foe(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
	_t.main.object_manager.sort_table(false)
	await _t.runner.simulate_frames(4)
	assert_str(_t.main.undo_manager.undo_for(2)).override_failure_message("fixture: nothing to take back").is_not_empty()
	var stands: Array = (await _at_rest()).map(func(p: Array) -> Vector3: return p[0])
	assert_array(stands).is_equal(_homes().map(func(h: Vector3) -> Vector3: return (h + AWAY).snappedf(0.001)))


## Whoever sets a figure down on its way, by whatever door, ends its glide: no step and no end point comes after it.
func test_a_glide_gives_way_to_every_other_place() -> void:
	await _table()
	await _on_its_way(2)
	var put := _node(2).global_position + Vector3(0.1, 0.0, 0.1)
	_node(2).global_position = put
	var stands: Array = await _at_rest()
	assert_vector(_node(2).global_position).is_equal(put)
	assert_vector(stands[1][0]).override_failure_message("its neighbour has stopped too").is_equal(_homes()[1])


## The sort comes while a figure that was just put down is still being lowered onto the table: that is no other hand, and it goes home.
func test_a_figure_put_down_just_before_the_sort_goes_home() -> void:
	await _table()
	_away_at(2)
	var om: Node3D = _t.main.object_manager
	om.set_movement_cap(CoreActivation.CAP_ADVANCE)
	_pick()
	var stood := _node(0).global_position
	var camera: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._start_dragging(camera.unproject_position(stood))
	om._update_drag(camera.unproject_position(stood + Vector3(0.05, 0.0, 0.05)))
	await _t.runner.simulate_frames(1)
	om._stop_dragging()
	assert_float(_node(0).global_position.x).override_failure_message("fixture: the drag did not count").is_greater(stood.x + 0.02)
	assert_float(_node(0).global_position.y).override_failure_message("fixture: it is not being lowered").is_greater(0.0)
	om.sort_table(false)
	assert_array((await _at_rest()).map(func(p: Array) -> Vector3: return p[0])).is_equal(_homes())


## Nobody touches Foe: it is home at the end, also when a second sort comes on its way.
func test_the_way_home_ends_at_home(again: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	await _on_its_way(2)
	if again:
		_t.main.object_manager.sort_table(false)
	assert_array((await _at_rest()).map(func(p: Array) -> Vector3: return p[0])).is_equal(_homes())
	var home: Vector3 = (_foe().models[0] as ModelInstance).import_position
	assert_vector(_node(0).global_position).override_failure_message("not exactly at home").is_equal(Vector3(home.x, 0.0, home.z))
