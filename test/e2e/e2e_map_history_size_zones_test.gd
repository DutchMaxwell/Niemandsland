extends GdUnitTestSuite
## Map edit history, part two: a live table-size change retires the editor's history; an undone deployment
## choice or custom-zone clear reaches the table and a guest, the restored polygon with its vertices; an undo
## that changes no deployment says nothing and leaves hidden zones hidden.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")


class FakeNet extends "res://test/support/presence_stub_net.gd":
	var active := true
	var is_host := true
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func broadcast_table_settings(settings: Dictionary, _target_peer: int = 0) -> void:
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


func test_a_size_change_at_the_live_table_retires_the_editor_history(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(ed._undo_stack.size()).is_equal(1)
	MapHost.resize_table(main, Vector2(4, 4))
	await E2EBoot.settle(get_tree())
	assert_vector(main.table.table_size).override_failure_message("the live table did not take the new size").is_equal(Vector2(4, 4))
	assert_vector(ed.table_size_feet).is_equal(Vector2(4, 4))
	assert_int(ed._undo_stack.size()).override_failure_message("the live size change left Undo alive").is_equal(0)
	assert_int(ed._redo_stack.size()).is_equal(0)
	var notice := ed.find_child("TableSizeNotice", true, false) as Label
	assert_object(notice).override_failure_message("the live size change showed no notice").is_not_null()
	if notice != null:
		assert_bool(notice.visible).override_failure_message("the retired Undo notice stayed up").is_false()
	ed.undo()
	await E2EBoot.settle(get_tree())
	assert_vector(main.table.table_size).override_failure_message("Undo after the live size change resized the table").is_equal(Vector2(4, 4))
	assert_int(ed._undo_stack.size()).is_equal(0)


func test_undo_of_a_terrain_piece_keeps_hidden_zones_and_sends_no_settings(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	ed._on_deployment_type_selected(1)
	main.deployment_zone_check.button_pressed = false
	ed.deployment_check.button_pressed = false
	await E2EBoot.settle(get_tree())
	assert_int(_overlay().current_deployment_type).is_equal(1)
	assert_bool(_overlay().deployment_zones_visible).is_false()
	assert_bool(main.deployment_zone_check.button_pressed).is_false()
	ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	await E2EBoot.settle(get_tree())
	fake.sent.clear()
	ed.undo()
	await E2EBoot.settle(get_tree())
	assert_int(ed.placed_pieces.size()).is_equal(0)
	assert_bool(ed.show_deployment_zones).override_failure_message("Undo switched the editor's zones back on").is_false()
	assert_bool(_overlay().deployment_zones_visible).override_failure_message("Undo switched the table's zones back on").is_false()
	assert_bool(main.deployment_zone_check.button_pressed).override_failure_message("Undo ticked Show Deployment Zones again").is_false()
	assert_array(_settings("deployment_type")).override_failure_message("Undo sent a deployment settings message").is_empty()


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


func test_incoming_settings_refreshes_the_map_editors_zone_type_list(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	fake.is_host = false
	assert_int(ed.deployment_type_option.selected).is_equal(0)
	MapHost.remote_table_settings(main, {"deployment_type": 1})
	await E2EBoot.settle(get_tree())
	assert_int(ed.deployment_type_option.selected).override_failure_message(
		"zone type list kept %d after deployment type 1 arrived" % ed.deployment_type_option.selected).is_equal(1)
	assert_int(ed.deployment_type).is_equal(1)
	assert_int(_overlay().current_deployment_type).is_equal(1)
	assert_array(_settings("deployment_type")).override_failure_message(
		"the guest echoed the incoming deployment type").is_empty()


func test_incoming_layout_refreshes_the_rotation_slider_and_label(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	fake.is_host = false
	assert_float(ed.rotation_slider.value).is_equal(0.0)
	MapHost.remote_table_settings(main, {"terrain_layout": {
		"table_size": [4, 4], "grid_rotation": 30.0, "grid_cells": {}, "wall_segments": [], "placed_objects": []}})
	await E2EBoot.settle(get_tree())
	assert_float(ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(ed.rotation_slider.value).override_failure_message(
		"slider kept %.1f after an incoming map at 30 deg" % ed.rotation_slider.value).is_equal(30.0)
	assert_str(ed.rotation_label.text).override_failure_message(
		"label kept '%s' after an incoming map at 30 deg" % ed.rotation_label.text).contains("30")


func test_incoming_settings_converts_objectives_at_the_incoming_angle(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	fake.is_host = false
	var settings := {
		"table_size": [4, 4],
		"objectives": [[0.2, 0.05, 0.1, 0], [0.4, 0.05, -0.2, 0]],
		"terrain_layout": {
			"table_size": [4, 4], "grid_rotation": 30.0, "grid_cells": {}, "wall_segments": [], "placed_objects": []}}
	var inches: Array = [Vector2(0.2, 0.1) / 0.0254, Vector2(0.4, -0.2) / 0.0254]
	MapHost.remote_table_settings(main, settings)
	await E2EBoot.settle(get_tree())
	var before: Array = ed.mission_objectives.duplicate()
	ed.set_objectives_from_table_inches(inches, [0, 0])
	assert_array(before).override_failure_message(
		"objectives were converted with the old angle: %s vs %s" % [before, ed.mission_objectives]).is_equal(ed.mission_objectives)
	assert_str((ed._objectives_status_label as Label).text).override_failure_message(
		"objective count kept '%s'" % (ed._objectives_status_label as Label).text).contains("2 objectives")


func test_incoming_layout_cancels_a_half_drawn_zone_without_a_step(timeout := 120000) -> void:
	MapHost.open_map(main)
	var ed := _ed()
	ed.deployment_type = ed.DeploymentType.CUSTOM
	ed.custom_zone_editing = true
	ed.custom_zone_current_player = 1
	ed.custom_zone_vertices_p1.assign([Vector2(10, 10), Vector2(20, 10)])
	fake.is_host = false
	MapHost.remote_table_settings(main, {"terrain_layout": {
		"table_size": [4, 4], "grid_rotation": 0.0, "grid_cells": {}, "wall_segments": [], "placed_objects": []}})
	await E2EBoot.settle(get_tree())
	assert_bool(ed.custom_zone_editing).override_failure_message(
		"a half drawn zone stayed open across the incoming map").is_false()
	assert_int(ed._undo_stack.size()).is_equal(0)


func _custom_zones_fixture() -> Dictionary:
	return {
		"player1": [[1.5, -0.5], [2.5, -0.5], [2.0, 0.5]],
		"player2": [[-1.5, -0.5], [-2.5, -0.5], [-2.0, 0.5]]}


func _assert_custom_zones_at(context: String, zones: Dictionary) -> void:
	var ed := _ed()
	var got: Dictionary = ed.get_custom_zone_data()["wire"]
	for side in ["player1", "player2"]:
		var points: Array = got.get(side, [])
		var want: Array = zones[side]
		assert_int(points.size()).override_failure_message(
			"%s: editor %s has %d vertices" % [context, side, points.size()]).is_equal(want.size())
		for i in range(mini(points.size(), want.size())):
			assert_float(float(points[i][0])).override_failure_message(
				"%s: editor %s x[%d]" % [context, side, i]).is_equal_approx(float(want[i][0]), 0.02)
			assert_float(float(points[i][1])).override_failure_message(
				"%s: editor %s z[%d]" % [context, side, i]).is_equal_approx(float(want[i][1]), 0.02)
	var overlay: Dictionary = _overlay().get_custom_zones()
	for side in ["player1", "player2"]:
		var points: Array = overlay.get(side, [])
		var want: Array = zones[side]
		assert_int(points.size()).override_failure_message(
			"%s: overlay %s has %d vertices" % [context, side, points.size()]).is_equal(want.size())
		for i in range(mini(points.size(), want.size())):
			var p: Vector3 = points[i]
			assert_float(p.x).override_failure_message(
				"%s: overlay %s x[%d]" % [context, side, i]).is_equal_approx(float(want[i][0]), 0.001)
			assert_float(p.z).override_failure_message(
				"%s: overlay %s z[%d]" % [context, side, i]).is_equal_approx(float(want[i][1]), 0.001)


func test_guest_polygons_keep_their_place_when_terrain_arrives_after_type_and_polygons(timeout := 120000) -> void:
	MapHost.open_map(main)
	fake.is_host = false
	var zones := _custom_zones_fixture()
	MapHost.remote_table_settings(main, {"deployment_type": 2, "custom_zones": zones})
	await E2EBoot.settle(get_tree())
	MapHost.remote_table_settings(main, {"terrain_layout": {
		"table_size": [4, 4], "grid_rotation": 30.0, "grid_cells": {}, "wall_segments": [], "placed_objects": []}})
	await E2EBoot.settle(get_tree())
	MapHost.close_editor(main)
	await E2EBoot.settle(get_tree())
	_assert_custom_zones_at("two messages, after close", zones)
	fake.sent.clear()
	MapHost.remote_table_settings(main, {"deployment_type": 2})
	await E2EBoot.settle(get_tree())
	_assert_custom_zones_at("two messages, after type-only refresh", zones)
	assert_array(_settings("deployment_type")).override_failure_message(
		"the guest sent deployment settings back").is_empty()


func test_guest_polygons_keep_their_place_when_they_arrive_after_the_turned_terrain(timeout := 120000) -> void:
	MapHost.open_map(main)
	fake.is_host = false
	var zones := _custom_zones_fixture()
	MapHost.remote_table_settings(main, {"terrain_layout": {
		"table_size": [4, 4], "grid_rotation": 30.0, "grid_cells": {}, "wall_segments": [], "placed_objects": []}})
	await E2EBoot.settle(get_tree())
	MapHost.remote_table_settings(main, {"deployment_type": 2, "custom_zones": zones})
	await E2EBoot.settle(get_tree())
	MapHost.close_editor(main)
	await E2EBoot.settle(get_tree())
	_assert_custom_zones_at("terrain then polygons, after close", zones)
	fake.sent.clear()
	MapHost.remote_table_settings(main, {"deployment_type": 2})
	await E2EBoot.settle(get_tree())
	_assert_custom_zones_at("terrain then polygons, after type-only refresh", zones)
	assert_array(_settings("deployment_type")).override_failure_message(
		"the guest sent deployment settings back").is_empty()
