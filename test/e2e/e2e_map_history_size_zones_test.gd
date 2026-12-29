extends GdUnitTestSuite
## Map edit history, part two: an undone table size change restores the physical table without the clear that
## comes with a size change by hand; an undone deployment choice or custom-zone clear reaches the table and a
## guest, the restored polygon with its vertices.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")


class FakeNet extends "res://test/support/presence_stub_net.gd":
	var active := true
	var is_host := true
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func broadcast_table_settings(settings: Dictionary) -> void:
		sent.append(settings.duplicate(true))
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func get_my_peer_id() -> int:
		return 1
	func get_my_player_slot() -> int:
		return 1


var _root_before: Array
var _runner: GdUnitSceneRunner
var main: Node
var fake: FakeNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	main = _runner.scene()
	await _runner.simulate_frames(4)
	fake = auto_free(FakeNet.new())
	main.network_manager = fake


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	main = null
	_runner = null
	fake = null


func _ed() -> Control:
	return main.map_layout_editor


func _overlay() -> Node3D:
	return main.terrain_overlay


func _last_settings(key: String) -> Dictionary:
	for i in range(fake.sent.size() - 1, -1, -1):
		var settings: Dictionary = fake.sent[i]
		if settings.has(key):
			return settings
	return {}


func _settings(key: String) -> Array:
	var out: Array = []
	for settings in fake.sent:
		if (settings as Dictionary).has(key):
			out.append(settings)
	return out


func test_undo_of_a_size_change_restores_the_physical_table_without_clearing_objects(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	MapHost.resize_table(main, Vector2(4, 4))
	await E2EBoot.settle(get_tree())
	assert_vector(main.table.table_size).is_equal(Vector2(4, 4))
	var prop: Node3D = main.object_manager.spawn_sandbox_terrain(
		"forest_small", ObjectManager.SandboxPropKind.FOREST, Vector3(0.5, 0.0, 0.5), false)
	assert_object(prop).is_not_null()
	fake.sent.clear()
	ed.undo()
	await E2EBoot.settle(get_tree())
	assert_vector(ed.table_size_feet).override_failure_message("the editor did not restore the old table size").is_equal(Vector2(6, 4))
	assert_vector(main.table.table_size).override_failure_message("the physical table kept the new size after Undo").is_equal(Vector2(6, 4))
	assert_vector(_overlay().table_size_feet).override_failure_message("the overlay kept the new size after Undo").is_equal(Vector2(6, 4))
	assert_int(ed.placed_pieces.size()).is_equal(1)
	assert_bool(is_instance_valid(prop) and prop.is_inside_tree()) \
		.override_failure_message("Undo of the size change cleared the objects on the table").is_true()
	var sizes: Array = _settings("table_size")
	assert_int(sizes.size()).override_failure_message("the restored size was not sent to a guest").is_greater(0)
	if sizes.is_empty():
		return
	var ts: Array = sizes.back()["table_size"]
	assert_vector(Vector2(float(ts[0]), float(ts[1]))).is_equal(Vector2(6, 4))
	fake.is_host = false
	main.table.setup_table(Vector2(4, 4))
	MapHost.remote_table_settings(main, sizes.back())
	assert_vector(main.table.table_size).override_failure_message("the guest table kept the new size").is_equal(Vector2(6, 4))


func test_undo_of_cleared_custom_zones_sends_the_polygon_vertices_to_a_guest(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	ed._on_deployment_type_selected(2)
	ed.custom_zone_vertices_p1.assign([Vector2(20, 30), Vector2(40, 30), Vector2(40, 50)])
	ed.custom_zone_vertices_p2.assign([Vector2(60, 50), Vector2(40, 50), Vector2(40, 30)])
	ed.deployment_type_changed.emit(2)
	await E2EBoot.settle(get_tree())
	var drawn: Dictionary = _overlay().get_custom_zones()
	assert_int(drawn["player1"].size()).is_equal(3)
	fake.sent.clear()
	ed._on_custom_zone_clear()
	await E2EBoot.settle(get_tree())
	assert_int(_overlay().get_custom_zones()["player1"].size()).is_equal(0)
	var cleared: Dictionary = _last_settings("deployment_type")
	assert_int(int(cleared.get("deployment_type", -1))).is_equal(2)
	assert_array((cleared.get("custom_zones", {}) as Dictionary).get("player1", [])).is_empty()
	fake.sent.clear()
	ed.undo()
	await E2EBoot.settle(get_tree())
	var restored: Dictionary = _overlay().get_custom_zones()
	assert_int(restored["player1"].size()).is_equal(3)
	assert_int(restored["player2"].size()).is_equal(3)
	var restored_settings: Dictionary = _last_settings("deployment_type")
	var sent_zones: Dictionary = restored_settings.get("custom_zones", {})
	assert_array(sent_zones.get("player1", [])).override_failure_message("the restored polygon was not sent with its vertices").is_not_empty()
	fake.is_host = false
	var no_zones: Array[Vector3] = []
	_overlay().set_custom_zones(no_zones, no_zones)
	_overlay().set_deployment_zones(0)
	MapHost.remote_table_settings(main, restored_settings)
	var guest: Dictionary = _overlay().get_custom_zones()
	assert_int(guest["player1"].size()).override_failure_message("the guest kept no vertices of the restored polygon").is_equal(3)
	for i in range(mini(guest["player1"].size(), drawn["player1"].size())):
		assert_float((guest["player1"][i] as Vector3).distance_to(drawn["player1"][i] as Vector3)).is_less_equal(0.001)
	assert_int(_overlay().current_deployment_type).is_equal(2)
	fake.sent.clear()
	fake.is_host = true
	ed.redo()
	await E2EBoot.settle(get_tree())
	var cleared_again: Dictionary = _last_settings("deployment_type")
	assert_array((cleared_again.get("custom_zones", {}) as Dictionary).get("player1", [])) \
		.override_failure_message("the cleared polygon left vertices on the guest").is_empty()
	fake.is_host = false
	MapHost.remote_table_settings(main, cleared_again)
	assert_int(_overlay().get_custom_zones()["player1"].size()).is_equal(0)


func test_choosing_a_deployment_type_is_one_step_and_undo_reaches_the_table_and_a_guest(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	assert_int(ed._undo_stack.size()).is_equal(0)
	fake.sent.clear()
	ed._on_deployment_type_selected(1)
	await E2EBoot.settle(get_tree())
	assert_int(ed._undo_stack.size()).is_equal(1)
	assert_int(ed.deployment_type).is_equal(1)
	assert_int(ed.deployment_type_option.selected).is_equal(1)
	assert_int(_overlay().current_deployment_type).is_equal(1)
	assert_int(int(_last_settings("deployment_type").get("deployment_type", -1))).is_equal(1)
	ed.undo()
	await E2EBoot.settle(get_tree())
	assert_int(ed._undo_stack.size()).is_equal(0)
	assert_int(ed.deployment_type).is_equal(0)
	assert_int(ed.deployment_type_option.selected).is_equal(0)
	assert_int(_overlay().current_deployment_type).override_failure_message("Undo did not take the deployment type off the table").is_equal(0)
	var undone: Dictionary = _last_settings("deployment_type")
	assert_int(int(undone.get("deployment_type", -1))).override_failure_message("Undo did not tell a guest the deployment type").is_equal(0)
	fake.is_host = false
	MapHost.remote_table_settings(main, undone)
	assert_int(_overlay().current_deployment_type).is_equal(0)
