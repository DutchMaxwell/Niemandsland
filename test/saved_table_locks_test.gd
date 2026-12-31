extends GdUnitTestSuite
## A player-set lock belongs to a piece. A temporary placement gate belongs to this turn.

class Room extends Node:
	var save_manager: SaveManager

class Wire extends Node:
	var sent := []

	func broadcast_object_data_spawn(record: Dictionary) -> void:
		sent.append(record.duplicate(true))

	var changes := []
	var moves := []
	var turns := []

	func broadcast_move_batch(batch: Array) -> void:
		moves.append(batch)

	func broadcast_rotation_batch(batch: Array) -> void:
		turns.append(batch)

	func is_multiplayer_active() -> bool:
		return true

	func follows_a_host() -> bool:
		return false

	func get_my_player_slot() -> int:
		return 1

	func broadcast_object_lock(id: int, locked: bool) -> void:
		changes.append([id, locked])


func _table() -> SaveManager:
	var sm: SaveManager = auto_free(SaveManager.new())
	add_child(sm)
	sm.object_manager = ObjectManager.new()
	sm.object_manager.name = "ObjectManager"
	sm.add_child(sm.object_manager)
	return sm


func _camera_over(piece: Node3D) -> Camera3D:
	var camera: Camera3D = auto_free(Camera3D.new())
	add_child(camera)
	camera.global_position = piece.global_position + Vector3(0, 0.4, 0)
	camera.rotation.x = -PI / 2
	camera.make_current()
	await get_tree().physics_frame
	await get_tree().physics_frame
	return camera


func _press(om: ObjectManager, piece: Node3D) -> void:
	var camera := await _camera_over(piece)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = camera.unproject_position(piece.global_position)
	om.call("_unhandled_input", press)
	assert_bool(om.get("_is_dragging")).is_false()
	assert_array(om.get_selected_objects()).is_empty()
	press.pressed = false
	om.call("_unhandled_input", press)


func _toggle(om: ObjectManager, wire: Wire) -> void:
	om.set("_network_manager", wire)
	om.toggle_lock_selected()
	om.set("_network_manager", null)


func test_lock_click_and_unlock_on_both_tables() -> void:
	var host := _table()
	var guest := _table()
	guest.name = "Main"
	guest.reparent(get_tree().root)
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	var wire: Wire = auto_free(Wire.new())
	var om: ObjectManager = host.object_manager
	var figure: Node3D = om.spawn_miniature(Vector3.ZERO, false, 44)
	var other: Node3D = guest.object_manager.spawn_miniature(Vector3.RIGHT, false, 44)
	om.select_objects([figure])
	_toggle(om, wire)
	await _press(om, figure)
	assert_array(wire.changes).contains_exactly([[44, true]])
	if wire.changes.is_empty():
		_toggle(om, wire)
		assert_bool(om.is_object_locked(figure)).is_false()
		return
	var before: Color = other.get_child(0).material_override.albedo_color
	for delivery in 2:
		receiver.callv("sync_object_lock", wire.changes.front())
	assert_bool(guest.object_manager.is_object_locked(other)).is_true()
	assert_bool(other.get_child(0).material_override.albedo_color.is_equal_approx(before.darkened(0.3))).is_true()
	await _press(guest.object_manager, other)
	_toggle(om, wire)
	assert_array(wire.changes).contains_exactly([[44, true], [44, false]])
	receiver.callv("sync_object_lock", wire.changes.back())
	assert_bool(guest.object_manager.is_object_locked(other)).is_false()
	assert_bool(other.get_child(0).material_override.albedo_color.is_equal_approx(before)).is_true()
	var state := host.serialize_game_state()
	assert_int(await guest.restore_state(state)).is_equal(OK)
	await get_tree().process_frame
	assert_bool(guest.object_manager.is_object_locked(guest.object_manager.find_by_network_id(44))).is_false()


func test_only_manual_lock_survives_two_loads_and_a_join() -> void:
	var host := _table()
	var om: ObjectManager = host.object_manager
	var piece := om.spawn_miniature(Vector3.ZERO, false, 14)
	var held := om.spawn_miniature(Vector3.RIGHT, false, 15)
	om.select_objects([piece])
	om.toggle_lock_selected()
	om.placement_only_nodes[piece] = true
	assert_bool(om.is_object_locked(held)).is_true()
	var state := host.serialize_game_state()
	var guest := _table()
	for pass_index in 2:
		state = JSON.parse_string(JSON.stringify(state))
		assert_int(await guest.restore_state(state)).is_equal(OK)
		await get_tree().process_frame
		var loaded: Node3D = guest.object_manager.find_by_network_id(14)
		assert_bool(guest.object_manager.is_object_locked(loaded)).is_true()
		assert_bool(loaded.is_in_group("locked")).is_true()
		assert_bool(loaded.get_child(0).material_override.albedo_color.is_equal_approx(Color(0.07, 0.07, 0.07))).is_true()
		assert_bool(guest.object_manager.is_object_locked(guest.object_manager.find_by_network_id(15))).is_false()
		state = guest.serialize_game_state()


# Each mesh has its own vertical offset to keep the trunk on the pad.
func _scatter(group: TerrainGroupBase) -> Array:
	var layout := []
	for member in group.member_states():
		layout.append([member.position[0], member.position[2], member.rotation_y])
	return layout


func test_copies_keep_the_scatter_with_fresh_ids_even_after_two_loads() -> void:
	var host := _table()
	var om: ObjectManager = host.object_manager
	var guest := _table()
	var room: Room = auto_free(Room.new())
	room.name = "Main"
	get_tree().root.add_child(room)
	var wire: Wire = auto_free(Wire.new())
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	var expected := {}
	for kind in [ObjectManager.SandboxPropKind.FOREST, ObjectManager.SandboxPropKind.HAZARD_CLUSTER]:
		var prop := "forest_small" if kind == ObjectManager.SandboxPropKind.FOREST else "minefield"
		var group := om.spawn_sandbox_terrain(prop, kind, Vector3.ZERO, false) as TerrainGroupBase
		group.global_position.y = 0.07
		var original := _scatter(group)
		assert_array(original).is_not_empty()
		om.select_objects([group])
		om.copy_to_clipboard()
		room.save_manager = host
		om.set("_network_manager", wire)
		om.paste_from_clipboard(Vector3.RIGHT)
		om.set("_network_manager", null)
		var copy := om.get_selected_objects()[0] as TerrainGroupBase
		var id := int(copy.get_meta("network_id"))
		assert_int(id).is_not_equal(int(group.get_meta("network_id")))
		assert_array(_scatter(copy)).is_equal(original)
		room.save_manager = guest
		await receiver.spawn_object_data_networked(wire.sent.back())
		var received := guest.object_manager.find_by_network_id(id) as TerrainGroupBase
		assert_float(received.global_position.y).is_equal_approx(0.07, 0.0001)
		assert_array(_scatter(received)).is_equal(original)
		copy.retheme("desert_")
		assert_array(_scatter(copy)).is_equal(original)
		expected[id] = original
		expected[int(group.get_meta("network_id"))] = original
		var deletion := UndoManager.DeleteAction.new([], [], [], [copy], null)
		deletion.redo()
		assert_bool(copy.visible).is_false()
		deletion.undo()
		assert_bool(copy.visible).is_true()
	var state := host.serialize_game_state()
	# Original terrain in an older save has only its network ID.
	for record in state.objects:
		if record.network_id < 50000:
			record.erase("scatter_seed")
	for pass_index in 2:
		state = JSON.parse_string(JSON.stringify(state))
		assert_int(await guest.restore_state(state)).is_equal(OK)
		await get_tree().process_frame
		for id in expected:
			var cluster := guest.object_manager.find_by_network_id(id) as TerrainGroupBase
			assert_float(cluster.global_position.y).is_equal_approx(0.07, 0.0001)
			assert_array(_scatter(cluster)).is_equal(expected[id])
		state = guest.serialize_game_state()


func test_army_figure_and_formed_tray_keep_their_own_locks() -> void:
	for formed in [false, true]:
		var sm := _table()
		sm.army_manager = OPRArmyManager.new()
		sm.army_manager.object_manager = sm.object_manager
		sm.add_child(sm.army_manager)
		var unit := GameUnit.new()
		unit.unit_id = "guard"
		unit.unit_properties = {"name": "Guard", "base_width_mm": 25, "base_depth_mm": 25, "size": 1}
		var model := ModelInstance.new()
		model.unit = unit
		model.model_index = 0
		unit.models.append(model)
		var record := unit.to_dict()
		if formed:
			record["regiment"] = {"network_id": 33, "frontage": 1}
		var state := sm.serialize_game_state()
		state.game_units = [record]
		state.objects = [{"type": "opr_unit", "game_unit_id": "guard", "model_index": 0, "network_id": 34}]
		assert_int(await sm.restore_state(state)).is_equal(OK)
		await get_tree().process_frame
		var om: ObjectManager = sm.object_manager
		var id := 33 if formed else 34
		var piece := om.find_by_network_id(id)
		assert_object(piece).is_not_null()
		assert_bool(om.is_object_locked(piece)).is_false()
		om.select_objects([piece])
		om.toggle_lock_selected()
		assert_bool(om.is_object_locked(piece)).is_true()
		for pass_index in 2:
			state = JSON.parse_string(JSON.stringify(sm.serialize_game_state()))
			assert_int(await sm.restore_state(state)).is_equal(OK)
			await get_tree().process_frame
			assert_bool(om.is_object_locked(om.find_by_network_id(id))).is_true()


func _drag_band(om: ObjectManager, pawn: Node3D) -> InputEventMouseButton:
	var camera := await _camera_over(pawn)
	om.call("_start_box_selection", Vector2.ZERO, false)
	om.call("_update_box_selection", get_viewport().get_visible_rect().size)
	om.call("_finish_box_selection", false)
	assert_int(om.get_selected_objects().size()).is_equal(2)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = camera.unproject_position(pawn.global_position)
	om.call("_unhandled_input", press)
	assert_bool(pawn.has_meta("drag_lift")).is_true()
	press.pressed = false
	press.position += Vector2(0, 100)
	om.call("_update_drag", press.position)
	return press


func test_lock_during_drag_returns_both_pawns_on_both_tables() -> void:
	var guest := _table()
	guest.name = "Main"
	guest.reparent(get_tree().root)
	var om: ObjectManager = guest.object_manager
	var first := om.spawn_miniature(Vector3.ZERO, false, 41)
	var second := om.spawn_miniature(Vector3.RIGHT * 0.1, false, 42)
	var starts := [first.position, second.position]
	var release := await _drag_band(om, first)
	var host := _table()
	for pawn in [first, second]:
		assert_bool(pawn.has_meta("drag_lift")).is_true()
		host.object_manager.spawn_miniature(pawn.position, false, pawn.get_meta("network_id"))
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	var wire: Wire = auto_free(Wire.new())
	om.set("_network_manager", wire)
	receiver.sync_object_lock(42, true)
	om.set("_network_manager", null)
	om.call("_unhandled_input", release)
	assert_bool(om.get("_is_dragging")).is_false()
	assert_array(om.get_selected_objects()).is_empty()
	guest.name = "Guest"
	host.name = "Main"
	host.reparent(get_tree().root)
	for batch in wire.moves:
		receiver.move_objects_batch_networked(batch)
	for batch in wire.turns:
		receiver.rotate_objects_batch_networked(batch)
	for table in [guest, host]:
		for i in 2:
			var piece: Node3D = table.object_manager.find_by_network_id(41 + i)
			assert_bool(piece.has_meta("drag_lift")).is_false()
			assert_vector(piece.position).is_equal(starts[i])


func test_loaded_lock_survives_mixed_band_drag_and_turns() -> void:
	var sm := _table()
	var om: ObjectManager = sm.object_manager
	var fixed := om.spawn_miniature(Vector3(0.1, 0.04, 0), false, 51)
	om.spawn_miniature(Vector3.ZERO, false, 52)
	om.set_object_locked(fixed, true)
	assert_int(await sm.restore_state(sm.serialize_game_state())).is_equal(OK)
	await get_tree().process_frame
	fixed = om.find_by_network_id(51)
	var free := om.find_by_network_id(52)
	var before := fixed.transform
	var start := free.position
	var release := await _drag_band(om, free)
	assert_bool(fixed.has_meta("drag_lift")).is_false()
	om.call("_unhandled_input", release)
	await get_tree().create_timer(0.3).timeout
	assert_bool(free.position.is_equal_approx(start)).is_false()
	assert_bool(fixed.transform.is_equal_approx(before)).is_true()
	var facing := free.rotation.y
	om.begin_rotation_capture()
	om.call("_rotate_loose_to_cursor", 0.1)
	om.commit_rotation_capture()
	assert_bool(is_equal_approx(free.rotation.y, facing)).is_false()
	assert_bool(fixed.transform.is_equal_approx(before)).is_true()
	om.rotate_selected_group(45)
	assert_bool(fixed.transform.is_equal_approx(before)).is_true()
	assert_array(om.get_selected_objects()).contains([fixed])


class SlowSave extends SaveManager:
	signal downloaded

	func _spawn_tts_object(data: Dictionary, position: Vector3) -> Node3D:
		await downloaded
		return object_manager.spawn_miniature(position, false, data.network_id)


func test_live_locks_follow_only_the_pending_import_on_this_table() -> void:
	var room: Room = auto_free(Room.new())
	room.name = "Main"
	get_tree().root.add_child(room)
	var sm := SlowSave.new()
	room.save_manager = sm
	room.add_child(sm)
	var om := ObjectManager.new()
	om.name = "ObjectManager"
	room.add_child(om)
	sm.object_manager = om
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	for id in [71, 72]:
		receiver.spawn_object_data_networked({"type": "tts_import", "network_id": id, "locked": id == 72})
	receiver.sync_object_lock(71, true)
	receiver.sync_object_lock(72, false)
	receiver.sync_object_lock(71, false)
	receiver.sync_object_lock(71, true)
	sm.downloaded.emit()
	assert_bool(om.is_object_locked(om.find_by_network_id(71))).is_true()
	assert_bool(om.is_object_locked(om.find_by_network_id(72))).is_false()
	receiver.spawn_object_data_networked({"type": "tts_import", "network_id": 73})
	receiver.sync_object_lock(73, true)
	om.clear_all_objects(false)
	await get_tree().process_frame
	receiver.spawn_object_data_networked({"type": "tts_import", "network_id": 73})
	sm.downloaded.emit()
	await get_tree().process_frame
	assert_int(om.get_child_count()).is_equal(1)
	assert_bool(om.is_object_locked(om.find_by_network_id(73))).is_false()


class SlowTrees extends TreesLibrary:
	signal downloaded
	var scene: PackedScene

	func all_models_cached(_theme_prefix: String = "") -> bool:
		return scene != null

	func ensure_all_models(_theme_prefix: String = "") -> bool:
		await downloaded
		return true

	func get_model_scene(_variant: String) -> PackedScene:
		return scene


func test_locked_wood_dims_only_new_trees_after_retheme_and_download() -> void:
	var om: ObjectManager = _table().object_manager
	var trees: SlowTrees = auto_free(SlowTrees.new())
	var wood := TerrainGroupBase.new()
	wood.configure("forest_small", TerrainGroupBase.KIND_FOREST, Vector2(4, 4))
	om.add_child(wood)
	wood.build(20, trees)
	var floor_mesh := wood.get("_floor_mesh") as MeshInstance3D
	var original := floor_mesh.material_override
	om.set_object_locked(wood, true)
	var dim := floor_mesh.material_override
	wood.retheme("desert_")
	var trunk := wood.get_child(-1).get_child(0) as MeshInstance3D
	assert_bool(trunk.material_override.albedo_color.is_equal_approx(TerrainGroupBase.TREE_TRUNK_COLOR.darkened(0.3))).is_true()
	assert_object(floor_mesh.material_override).is_same(dim)
	# A downloaded tree stores its material on the shared mesh surface.
	var tree: Node3D = auto_free(Node3D.new())
	var mesh := MeshInstance3D.new()
	tree.add_child(mesh)
	mesh.owner = tree
	mesh.mesh = BoxMesh.new()
	var bark := StandardMaterial3D.new()
	mesh.mesh.surface_set_material(0, bark)
	trees.scene = PackedScene.new()
	assert_int(trees.scene.pack(tree)).is_equal(OK)
	trees.downloaded.emit()
	await get_tree().process_frame
	var grown := wood.get_child(-1).get_child(0) as MeshInstance3D
	assert_bool(grown.get_active_material(0).albedo_color.is_equal_approx(Color.WHITE.darkened(0.3))).is_true()
	assert_object(floor_mesh.material_override).is_same(dim)
	assert_object(mesh.get_active_material(0)).is_same(bark)
	assert_bool(bark.albedo_color.is_equal_approx(Color.WHITE)).is_true()
	om.set_object_locked(wood, false)
	assert_object(grown.get_active_material(0)).is_same(bark)
	assert_object(floor_mesh.material_override).is_same(original)


func test_paste_during_pickup_finishes_the_original_move_for_undo() -> void:
	var om: ObjectManager = _table().object_manager
	om.undo_manager = auto_free(UndoManager.new())
	var wood := om.spawn_sandbox_terrain("forest_small", ObjectManager.SandboxPropKind.FOREST, Vector3.ZERO, false)
	var camera := await _camera_over(wood)
	om.select_objects([wood])
	var grab := camera.unproject_position(wood.global_position)
	om.call("_start_dragging", grab)
	om.call("_update_drag", grab + Vector2(0, 100))
	assert_bool(wood.has_meta("drag_lift")).is_true()
	var moved := wood.global_position.z
	assert_float(absf(moved)).is_greater(0.001)
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3.RIGHT)
	var copy := om.get_selected_objects()[0]
	assert_bool(om.get("_is_dragging")).is_false()
	assert_bool(wood.has_meta("drag_lift")).is_false()
	assert_float(copy.global_position.y).is_equal_approx(0.0, 0.0001)
	om.call("_update_drag", grab + Vector2(0, 200))
	om.call("_stop_dragging")
	assert_float(wood.global_position.z).is_equal_approx(moved, 0.0001)
	assert_bool(om.undo_manager.can_undo()).is_true()
	om.undo_manager.undo()
	assert_vector(wood.global_position).is_equal(Vector3.ZERO)
	assert_vector(copy.global_position).is_equal(Vector3.RIGHT)
	om.undo_manager.redo()
	assert_float(wood.global_position.z).is_equal_approx(moved, 0.0001)
