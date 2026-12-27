extends GdUnitTestSuite
## Exercise paste, its receiver, and a fresh table built only from the saved records.

class Room extends Node:
	var save_manager: SaveManager

class Wire extends Node:
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1

	func broadcast_object_data_spawn(record: Dictionary) -> void:
		sent.append(record.duplicate(true))


func _table() -> SaveManager:
	var sm: SaveManager = auto_free(SaveManager.new())
	add_child(sm)
	sm.object_manager = ObjectManager.new()
	sm.add_child(sm.object_manager)
	sm.army_manager = OPRArmyManager.new()
	sm.army_manager.object_manager = sm.object_manager
	sm.add_child(sm.army_manager)
	return sm


func _source(sm: SaveManager, count: int) -> Node3D:
	var unit := GameUnit.new()
	unit.unit_id = "source"
	unit.unit_properties = {"name": "Riders", "faction_folder": "test", "player_id": 1,
		"base_is_oval": true, "base_width_mm": 75, "base_depth_mm": 42, "size": count}
	sm.army_manager.game_units[unit.unit_id] = unit
	var members := []
	for i in count:
		var figure: Node3D = sm.army_manager.create_model_from_properties(unit.unit_properties, 0, "Rider%d" % i)
		sm.object_manager.add_child(figure)
		var model := ModelInstance.new()
		model.unit = unit
		model.model_index = i
		model.node = figure
		unit.models.append(model)
		figure.set_meta("game_unit", unit)
		figure.set_meta("model_instance", model)
		figure.set_meta("model_index", i)
		figure.set_meta("network_id", 100 + i)
		members.append(figure)
	if count == 1:
		return members[0]
	var tray := RegimentTray.new()
	sm.object_manager.add_child(tray)
	tray.form(members, [Vector2(0.075, 0.042), Vector2(0.075, 0.042)], 2)
	tray.set_meta("network_id", 99)
	tray.set_meta("regiment", Regiment.new(unit, tray, 2))
	members[1].rotation.y = 0.45
	tray.rotation.y = 0.9
	return tray


func _check_prop(sm: SaveManager, id: int, poses: Array) -> void:
	var piece: Node3D = sm.object_manager.find_by_network_id(id)
	assert_object(piece).is_not_null()
	if piece == null:
		return
	assert_bool(piece is RegimentTray or piece.has_meta("opr_player_id")).is_false()
	assert_object(UnitUtils.get_game_unit(piece)).is_null()
	var models := [piece] if poses.is_empty() else piece.get_children().filter(func(n): return n.has_meta("glb_name"))
	assert_int(models.size()).is_equal(maxi(1, poses.size()))
	for i in models.size():
		var model: Node3D = models[i]
		assert_str(model.get_meta("glb_name", "")).is_equal("Rider%d" % i)
		assert_bool(model.is_in_group("opr_unit") or model.has_meta("game_unit")).is_false()
		if not poses.is_empty():
			assert_bool(model.has_meta("network_id") or model.is_in_group("selectable")).is_false()
			assert_bool(model.transform.is_equal_approx(poses[i])).is_true()
	var shapes := piece.get_children().filter(func(n): return n is CollisionShape3D)
	assert_int(shapes.size()).is_equal(models.size())
	for shape in shapes:
		assert_float(shape.shape.radius).is_equal_approx(0.0375, 0.00001)


func _round_trip(count: int) -> void:
	var host := _table()
	var guest := _table()
	var room: Room = auto_free(Room.new())
	room.name = "Main"
	room.save_manager = host
	get_tree().root.add_child(room)
	var wire: Wire = auto_free(Wire.new())
	var om: ObjectManager = host.object_manager
	var source := _source(host, count)
	var unit: GameUnit = host.army_manager.game_units.source
	var poses: Array = []
	if count > 1:
		for model in unit.models:
			poses.append(model.node.transform)
	om.select_objects([source])
	om.copy_to_clipboard()
	om.set("_network_manager", wire)
	om.paste_from_clipboard(Vector3(0.2, 0, 0.1))
	om.set("_network_manager", null)
	var prop := om.get_selected_objects()[0]
	var id := int(prop.get_meta("network_id"))
	_check_prop(host, id, poses)
	var state := host.serialize_game_state()
	assert_int(state.game_units.size()).is_equal(1)
	assert_int(state.objects.size()).is_equal(count + 1)
	assert_int(wire.sent.size()).is_equal(1)
	if wire.sent.is_empty():
		return
	var record: Dictionary = wire.sent.front()
	assert_bool(state.objects.has(record)).is_true()
	assert_bool(record.has("game_unit_id")).is_false()
	room.save_manager = guest
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	await receiver.spawn_object_data_networked(record)
	_check_prop(guest, id, poses)
	var history: UndoManager = auto_free(UndoManager.new())
	var action := UndoManager.DeleteAction.new([], [], [], [prop], null)
	action.redo()
	history.push(action)
	assert_bool(prop.visible).is_false()
	history.undo()
	assert_bool(prop.visible).is_true()
	for model in unit.models:
		assert_object(UnitUtils.get_game_unit(model.node)).is_same(unit)
		assert_bool(model.is_alive).is_true()
	# The army can be removed entirely before a later join or file load.
	state.objects = [record]
	state.game_units = []
	assert_int(ScenarioLoader.model_specs(state).size()).is_equal(count)
	for pass_index in 2:
		state = JSON.parse_string(JSON.stringify(state))
		assert_int(await guest.restore_state(state)).is_equal(OK)
		await get_tree().process_frame
		_check_prop(guest, id, poses)
		state = guest.serialize_game_state()
		assert_int(state.objects.size()).is_equal(1)
		assert_array(state.game_units).is_empty()


func test_single_copy_keeps_the_resolved_variant_and_oval() -> void:
	await _round_trip(1)


func test_tray_copy_is_one_prop_with_local_member_poses() -> void:
	await _round_trip(2)


func test_old_miniature_still_loads_as_a_pawn() -> void:
	var sm := _table()
	var state := sm.serialize_game_state()
	state.objects = [{"type": "miniature", "network_id": 61}]
	assert_int(await sm.restore_state(state)).is_equal(OK)
	assert_bool(sm.object_manager.find_by_network_id(61).is_in_group("miniature")).is_true()
