extends GdUnitTestSuite
## Exercise paste, its receiver, and a fresh table built only from the saved records.

class Room extends Node:
	var save_manager: SaveManager

class Wire extends Node:
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return true

	func follows_a_host() -> bool:
		return false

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


func _source(sm: SaveManager, count: int, rectangular := false) -> Node3D:
	var unit := GameUnit.new()
	unit.unit_id = "source"
	unit.unit_properties = {"name": "Riders", "faction_folder": "test", "player_id": 1,
		"base_is_oval": true, "base_width_mm": 75, "base_depth_mm": 42, "size": count}
	if rectangular:
		unit.unit_properties.merge({"base_is_oval": false, "base_is_square": true, "base_width_mm": 25, "base_depth_mm": 50}, true)
	sm.army_manager.game_units[unit.unit_id] = unit
	var members := []
	for i in count:
		var figure: Node3D = sm.army_manager.create_model_from_properties(unit.unit_properties, 0, "Rider%d" % i)
		if rectangular:
			# Imports have rectangular colliders even when the save loader would choose a cylinder.
			var shape := BoxShape3D.new()
			shape.size = Vector3(0.025, 0.045, 0.050)
			figure.find_children("*", "CollisionShape3D", false, false)[0].shape = shape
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
	var base := Vector2(0.025, 0.050) if rectangular else Vector2(0.075, 0.042)
	tray.form(members, [base, base], 2)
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
	var models := piece.get_children().filter(func(n): return n.has_meta("glb_name"))
	if poses.is_empty() and models.is_empty():
		models = [piece]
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
	# Slot 1 may reach 50,000 more army allocations without hitting this copy.
	assert_bool(id >= 1_000_000 and id < 2_000_000).is_false()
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


class ColdLibrary extends ModelLibrary:
	signal loaded
	var requested := []

	func ensure_models(specs: Array) -> void:
		requested.append_array(specs)
		await loaded


func _room(sm: SaveManager) -> Room:
	var room: Room = auto_free(Room.new())
	room.name = "Main"
	room.save_manager = sm
	get_tree().root.add_child(room)
	sm.object_manager.name = "ObjectManager"
	sm.object_manager.reparent(room)
	return room


func _click(om: ObjectManager, pos: Vector3) -> void:
	var camera: Camera3D = auto_free(Camera3D.new())
	add_child(camera)
	camera.global_position = pos + Vector3.UP * 0.4
	camera.rotation.x = -PI / 2
	camera.make_current()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = camera.unproject_position(pos)
	om.call("_unhandled_input", press)
	press.pressed = false
	om.call("_unhandled_input", press)


func test_guest_can_click_after_join_between_delete_and_undo() -> void:
	var host := _table()
	var om: ObjectManager = host.object_manager
	var room := _room(host)
	om.select_objects([_source(host, 1)])
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3.RIGHT)
	var prop := om.get_selected_objects()[0]
	var id := int(prop.get_meta("network_id"))
	var deletion := UndoManager.DeleteAction.new([], [], [], [prop], null)
	deletion.redo()
	var state := host.serialize_game_state()
	state.game_units = []
	state.objects = state.objects.filter(func(r): return r.network_id == id)
	var guest := _table()
	om.name = "HostObjects"
	guest.object_manager.name = "ObjectManager"
	guest.object_manager.reparent(room)
	room.save_manager = guest
	assert_int(await guest.restore_state(state)).is_equal(OK)
	await get_tree().process_frame
	var joined: Node3D = guest.object_manager.find_by_network_id(id)
	assert_bool(joined.visible).is_false()
	assert_int(joined.collision_layer).is_zero()
	deletion.undo()
	prop.global_position = Vector3.LEFT
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	receiver.sync_object_visibility(id, true)
	assert_bool(joined.visible).is_true()
	await _click(guest.object_manager, joined.global_position)
	assert_array(guest.object_manager.get_selected_objects()).contains_exactly([joined])


func test_live_variant_prepares_without_losing_a_move_and_delete() -> void:
	var guest := _table()
	_room(guest)
	var library: ColdLibrary = auto_free(ColdLibrary.new())
	guest.army_manager.model_library = library
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	var look := {"name": "Riders", "glb_name": "Rider1", "faction_folder": "test"}
	receiver.spawn_object_data_networked({"type": "model_prop", "network_id": 88, "prop_models": [look]})
	var piece: Node3D = guest.object_manager.find_by_network_id(88)
	assert_object(piece).is_not_null()
	assert_array(library.requested).contains_exactly([{"faction": "test", "unit_name": "Rider1"}])
	if not piece:
		return
	receiver.move_object_networked(88, 0.6, 0.0, 0.3)
	receiver.sync_object_visibility(88, false)
	library.loaded.emit()
	await get_tree().process_frame
	assert_bool(piece.visible).is_false()
	assert_int(piece.collision_layer).is_zero()
	assert_bool(piece.global_position.is_equal_approx(Vector3(0.6, 0, 0.3))).is_true()
	receiver.sync_object_visibility(88, true)
	assert_int(piece.collision_layer).is_equal(OPRArmyManager.MINIATURE_COLLISION_LAYER)
	assert_int(piece.find_children("*", "CollisionShape3D", false, false).size()).is_equal(1)


func test_passenger_and_casualty_are_plain_live_copies() -> void:
	var host := _table()
	_room(host)
	var om: ObjectManager = host.object_manager
	var model := _source(host, 1)
	for restricted in ["embarked", "deleted"]:
		om.select_objects([model])
		om.copy_to_clipboard()
		model.set_meta(restricted, true)
		model.set_meta("dead_slot", 2)
		om.paste_from_clipboard(Vector3.RIGHT)
		var prop := om.get_selected_objects()[0]
		assert_bool(om.is_object_locked(prop)).is_false()
		assert_bool(prop.get_meta("deleted", false)).is_false()
		assert_bool(prop.has_meta("dead_slot")).is_false()
		assert_bool(model.get_meta(restricted)).is_true()
		model.remove_meta(restricted)


func test_rectangular_members_keep_their_edges() -> void:
	var host := _table()
	_room(host)
	var om: ObjectManager = host.object_manager
	var tray := _source(host, 2, true)
	om.select_objects([tray])
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3.RIGHT)
	var copy := om.get_selected_objects()[0]
	var state := host.serialize_game_state()
	var id := int(copy.get_meta("network_id"))
	state.game_units = []
	state.objects = state.objects.filter(func(r): return r.network_id == id)
	var guest := _table()
	for pass_index in 3:
		var shapes := copy.find_children("*", "CollisionShape3D", false, false)
		assert_int(shapes.size()).is_equal(2)
		for collider in shapes:
			var box := collider.shape as BoxShape3D
			assert_object(box).is_not_null()
			if box:
				assert_float(box.size.x).is_equal_approx(0.025, 0.00001)
				assert_float(box.size.z).is_equal_approx(0.050, 0.00001)
		if pass_index < 2:
			assert_int(await guest.restore_state(JSON.parse_string(JSON.stringify(state)))).is_equal(OK)
			await get_tree().process_frame
			copy = guest.object_manager.find_by_network_id(id)
			state = guest.serialize_game_state()


func test_missing_mesh_keeps_the_same_stand_in_on_both_tables() -> void:
	var host := _table()
	var room := _room(host)
	var source := _source(host, 1)
	var height: float = source.find_children("*", "CollisionShape3D", false, false)[0].shape.height
	host.object_manager.select_objects([source])
	host.object_manager.copy_to_clipboard()
	host.object_manager.paste_from_clipboard(Vector3.RIGHT)
	var copy: Node3D = host.object_manager.get_selected_objects()[0]
	var id := int(copy.get_meta("network_id"))
	assert_float(copy.find_children("*", "CollisionShape3D", false, false)[0].shape.height).is_equal_approx(height, 0.000001)
	var guest := _table()
	room.save_manager = guest
	var record: Dictionary = host.serialize_game_state().objects.filter(func(r): return r.network_id == id).front()
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	await receiver.spawn_object_data_networked(record)
	var received: Node3D = guest.object_manager.find_by_network_id(id)
	assert_float(received.find_children("*", "CollisionShape3D", false, false)[0].shape.height).is_equal_approx(height, 0.000001)


func test_lock_while_waiting_for_a_live_model_dims_the_arriving_figure() -> void:
	var guest := _table()
	var library: ColdLibrary = auto_free(ColdLibrary.new())
	guest.army_manager.model_library = library
	var om: ObjectManager = guest.object_manager
	var look := {"name": "Riders", "glb_name": "Rider1", "faction_folder": "test"}
	var piece := om.detached_prop([look], guest.army_manager)
	om.add_child(piece)
	om.select_objects([piece])
	om.toggle_lock_selected()
	library.loaded.emit()
	await get_tree().process_frame
	var heads := piece.find_children("*", "MeshInstance3D", true, false).filter(func(n): return n.mesh is SphereMesh)
	assert_int(heads.size()).is_equal(1)
	if heads.size() == 1:
		var color: Color = heads[0].material_override.albedo_color
		assert_bool(color.is_equal_approx(Color(0.9, 0.75, 0.6).darkened(0.3))).is_true()
