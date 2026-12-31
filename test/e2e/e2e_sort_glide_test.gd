extends GdUnitTestSuite
## After Sort Table the figures glide home for about a second and a half. Whoever moves, turns or removes one meanwhile has the last word: the
## rest of the way must not take it off its new place, at this table or at another one. But what a player sends before they have seen the sort
## does not pass it: the sort takes the figure home at their own table too.
## Real: main.tscn, the list import, the sort, the drag, the keys, and the frames of one table as they arrive at the other.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const AWAY := Vector3(0.0, 0.0, 6.0 * 0.0254)   # where Foe stands before the sort, seen from its home

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
			_t.real_net().table_number = TableNumber.new()
			_t.real_net().is_host = false
		_t.teardown()
	_t = null


func _row(id: String, called: String) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}]}


func _table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("b", "Foe")]}, 2)
	_t.main.object_manager._network_manager = _t.net
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.table_number.take_over(["room", 1])
	_t.real_net().table_number = _t.net.table_number   # the frames come in there: turns look for the pieces in the tree, the swapped net stands outside
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _t.runner.simulate_frames(5)


func _foe() -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units()[0]


func _node(i: int) -> Node3D:
	return (_foe().models[i] as ModelInstance).node


## Where each figure of Foe stands and which way it faces.
func _places() -> Array:
	return range(5).map(func(i: int) -> Array: return [_node(i).global_position.snappedf(0.001), snappedf(_node(i).rotation.y, 0.001)])


func _homes() -> Array:
	return _foe().models.map(func(m: ModelInstance) -> Vector3: return Vector3(m.import_position.x, 0.0, m.import_position.z).snappedf(0.001))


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


## A guest sorts and the host clears the table, each before hearing of the other. The next table counts from the start at both, so the host's
## moves on it count at the guest.
func test_a_new_table_starts_at_no_sort(host: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	_away_at(1 if host else 2)
	_t.main.object_manager.sort_table()
	assert_int(_t.net.table_number.sorts).override_failure_message("fixture: the sort does not count").is_equal(1)
	if host:
		await _t.main._do_clear_all()
	else:
		_arrives(1, {"t": "rpc", "p": {"m": "clear_objects_networked", "a": [["room", 2], true]}, "n": []})
	assert_array(_t.net.number_for("rpc", {"m": "move_objects_batch_networked", "a": []})).is_equal(["room", 2])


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
