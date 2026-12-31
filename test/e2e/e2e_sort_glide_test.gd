extends GdUnitTestSuite
## After Sort Table the figures glide home for about a second and a half. Whoever moves, turns or removes one meanwhile has the last word: the
## rest of the way must not take it off its new place, at this table or at another one.
## Real: main.tscn, the list import, the sort, the drag, the keys, and the frames of one table as they arrive at the other.

const AWAY := Vector3(0.0, 0.0, 6.0 * 0.0254)   # where Foe stands before the sort, seen from its home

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


func _table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("b", "Foe")]}, 2)
	_t.main.object_manager._network_manager = _t.net
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.table_number.take_over(["room", 1])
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


## The table of the guest who owns Foe, or the host's. Foe stands away from home, and the sort sends it there: it is on its way.
func _on_its_way(guest: bool) -> void:
	_t.net.is_host = not guest
	_t.net.my_peer = 2 if guest else 1
	_t.net.my_slot = 2 if guest else 1
	for i in 5:
		var m: ModelInstance = _foe().models[i]
		m.reset_wounds()
		_t.main.opr_army_manager.set_loose_model_dead(m.node, 2, false)   # the case before has removed it at this table
		_node(i).global_position = _homes()[i] + AWAY
		_node(i).rotation.y = 0.5
	_t.main.object_manager.sort_table(false)
	await _t.runner.simulate_frames(4)
	assert_bool(range(5).any(func(i: int) -> bool: return _node(i).global_position.distance_to(_homes()[i]) < 0.03)) \
		.override_failure_message("fixture: Foe is home already").is_false()
	_t.net.wire.clear()


func _at_rest() -> Array:
	await get_tree().create_timer(1.8, true, false, true).timeout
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


func _hand(way: String) -> void:
	var om: Node = _t.main.object_manager
	match way:
		"drag": await _t.walk(_foe(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
		"drag given up":
			_pick()
			var at: Vector2 = _t.main.get_viewport().get_camera_3d().unproject_position(_node(0).global_position)
			om._start_dragging(at)
			for step in 8:   # long enough for a held drag to be shown at the other tables
				om._update_drag(at + Vector2(10 * step, 5 * step))
				await _t.runner.simulate_frames(2)
			om.put_down(true, true)
		"turn":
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
	await _on_its_way(true)
	await _hand(way)
	var sent: Array = _t.net.wire.duplicate(true)
	var here: Array = await _at_rest()
	var homes := here.map(func(p: Array) -> Vector3: return p[0] * Vector3(1, 0, 1)) == _homes()
	assert_bool(homes).override_failure_message("%s: %s, home is %s" % [way, here, _homes()]).is_equal(way == "drag given up")
	await _on_its_way(false)
	if late:
		await _at_rest()
	for frame: Dictionary in sent:
		if frame.t == "rpc" and frame.p.m == "rotate_objects_batch_networked":
			_t.real_net().rotate_objects_batch_networked(frame.p.a[0])   # it looks for the pieces in the tree, and the swapped net stands outside
		else:
			_t.net._on_raw_command(2, MPCommand.encode(frame.t, 1, frame.p, frame.n))
	var there: Array = await _at_rest()
	assert_array(there).override_failure_message("after %s the tables differ:\nhere  %s\nthere %s" % [way, here, there]).is_equal(here)


## The seat of the guest, whose Foe stands away from home.
func _guest_away() -> void:
	_t.net.my_peer = 2
	_t.net.my_slot = 2
	_t.net.is_host = false
	for i in 5:
		_node(i).global_position = _homes()[i] + AWAY


## Ctrl+Z on the way home takes back the drag before the sort: Foe stands where that drag began, and not at home.
func test_an_undo_on_the_way_home_counts() -> void:
	await _table()
	_guest_away()
	await _t.walk(_foe(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
	_t.main.object_manager.sort_table(false)
	await _t.runner.simulate_frames(4)
	assert_str(_t.main.undo_manager.undo_for(2)).override_failure_message("fixture: nothing to take back").is_not_empty()
	var stands: Array = (await _at_rest()).map(func(p: Array) -> Vector3: return p[0])
	assert_array(stands).is_equal(_homes().map(func(h: Vector3) -> Vector3: return (h + AWAY).snappedf(0.001)))


## Whoever sets a figure down on its way, by whatever door, ends its glide: no step and no end point comes after it.
func test_a_glide_gives_way_to_every_other_place() -> void:
	await _table()
	await _on_its_way(true)
	var put := _node(2).global_position + Vector3(0.1, 0.0, 0.1)
	_node(2).global_position = put
	var stands: Array = await _at_rest()
	assert_vector(_node(2).global_position).is_equal(put)
	assert_vector(stands[1][0]).override_failure_message("its neighbour has stopped too").is_equal(_homes()[1])


## The sort comes while a figure that was just put down is still being lowered onto the table: that is no other hand, and it goes home.
func test_a_figure_put_down_just_before_the_sort_goes_home() -> void:
	await _table()
	_guest_away()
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
	await _on_its_way(true)
	if again:
		_t.main.object_manager.sort_table(false)
	assert_array((await _at_rest()).map(func(p: Array) -> Vector3: return p[0])).is_equal(_homes())
	var home: Vector3 = (_foe().models[0] as ModelInstance).import_position
	assert_vector(_node(0).global_position).override_failure_message("not exactly at home").is_equal(Vector3(home.x, 0.0, home.z))
