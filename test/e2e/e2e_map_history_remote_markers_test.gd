extends GdUnitTestSuite
## Map edit history, remote markers: the real receive handler feeds the Map Layout editor without an echo,
## in the received order and with the received owners. A list accepted from outside leaves the editor's
## stored steps (both stacks, open stroke, open turn); Clear Table retires history.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_ed().point_symmetry_enabled = false


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _ed() -> Control:
	return _main.map_layout_editor


func _overlay() -> Node:
	return _main.terrain_overlay


func _center_inches() -> Vector2:
	var valid_range: Rect2i = _ed()._get_valid_cell_range()
	return Vector2((valid_range.position.x + valid_range.size.x / 2.0) * 3.0,
		(valid_range.position.y + valid_range.size.y / 2.0) * 3.0)


func _entry(world: Vector3, owner: int = 0) -> Array:
	return [world.x, world.y, world.z, owner]


func _receive(entries: Array) -> void:
	MapHost.remote_table_settings(_main, {"objectives": entries})


func _assert_table_markers(expected: Array, owners: Array, why: String) -> void:
	var world: Array = _overlay().get_objectives()
	assert_int(world.size()).override_failure_message("%s — table markers" % why).is_equal(expected.size())
	assert_array(_overlay().get_objective_owners()).override_failure_message("%s — owners" % why).is_equal(owners)
	for i in range(mini(world.size(), expected.size())):
		assert_float((world[i] as Vector3).distance_to(expected[i] as Vector3)) \
			.override_failure_message("%s — place" % why).is_less_equal(0.001)


func test_a_received_objective_list_reaches_the_editor_in_order_with_its_owners_and_no_echo(timeout := 120000) -> void:
	var first := Vector3(0.254, 0.0, 0.254)
	var second := Vector3(-0.508, 0.0, 0.254)
	var echoes: Array = []
	_ed().objectives_changed.connect(func(o: Array) -> void: echoes.append(o.duplicate()))
	_receive([_entry(first, 2), _entry(second, 1)])
	assert_int(_ed().mission_objectives.size()).override_failure_message("the received list did not reach the editor").is_equal(2)
	assert_array(_overlay().get_objective_owners()).override_failure_message("the received owners were not kept in order").is_equal([2, 1])
	var editor_world: Array = _ed().get_objectives_for_overlay()
	var overlay_world: Array = _overlay().get_objectives()
	assert_int(editor_world.size()).is_equal(2)
	assert_int(overlay_world.size()).is_equal(2)
	assert_float((editor_world[0] as Vector3).distance_to(overlay_world[0] as Vector3)).is_less_equal(0.001)
	assert_float((editor_world[1] as Vector3).distance_to(overlay_world[1] as Vector3)).is_less_equal(0.001)
	assert_float((editor_world[0] as Vector3).distance_to(first)).is_less_equal(0.001)
	assert_float((editor_world[1] as Vector3).distance_to(second)).is_less_equal(0.001)
	assert_int(echoes.size()).override_failure_message("receiving a list echoed an objectives change").is_equal(0)


func test_a_received_marker_survives_host_undo_and_a_removed_one_stays_gone_on_redo(timeout := 120000) -> void:
	var spot := Vector3(0.3, 0.0, 0.2)
	_ed().place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(_ed()._undo_stack.size()).is_equal(1)
	_receive([_entry(spot, 2)])
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	_ed().undo()
	assert_int(_ed().placed_pieces.size()).is_equal(0)
	_assert_table_markers([spot], [2], "Undo of terrain")
	_ed().redo()
	assert_int(_ed().placed_pieces.size()).is_equal(1)
	_receive([])
	_assert_table_markers([], [], "guest removal")
	_ed().undo()
	assert_int(_ed().placed_pieces.size()).is_equal(0)
	_assert_table_markers([], [], "Undo after guest removal")
	_ed().redo()
	assert_int(_ed().placed_pieces.size()).is_equal(1)
	_assert_table_markers([], [], "Redo after guest removal")


func test_guest_removal_during_an_open_turn_then_undo_keeps_the_removal(timeout := 120000) -> void:
	var spot := Vector3(12.0 * 0.0254, 0.0, 0.0)
	_receive([_entry(spot, 2)])
	_assert_table_markers([spot], [2], "received marker")
	_ed().rotation_slider.drag_started.emit()
	_ed().rotation_slider.value = 30.0
	_receive([])
	_assert_table_markers([], [], "guest removal during turn")
	_ed().rotation_slider.drag_ended.emit(true)
	assert_float(_ed().grid_rotation_degrees).is_equal(30.0)
	_ed().undo()
	assert_float(_ed().grid_rotation_degrees).is_equal(0.0)
	_assert_table_markers([], [], "Undo after open-turn removal")
	assert_int(_ed().mission_objectives.size()).is_equal(0)


func test_turn_undo_guest_removal_then_redo_keeps_the_removal(timeout := 120000) -> void:
	var spot := Vector3(12.0 * 0.0254, 0.0, 0.0)
	_receive([_entry(spot, 2)])
	_ed().rotation_slider.drag_started.emit()
	_ed().rotation_slider.value = 30.0
	_ed().rotation_slider.drag_ended.emit(true)
	_ed().undo()
	assert_float(_ed().grid_rotation_degrees).is_equal(0.0)
	_assert_table_markers([spot], [2], "Undo of turn")
	_receive([])
	_assert_table_markers([], [], "guest removal after turn undo")
	_ed().redo()
	assert_float(_ed().grid_rotation_degrees).is_equal(30.0)
	_assert_table_markers([], [], "Redo after guest removal")
	assert_int(_ed().mission_objectives.size()).is_equal(0)


func test_clear_by_host_then_undo_keeps_the_owner(timeout := 120000) -> void:
	MapHost.open_map(_main)
	await E2EBoot.settle(get_tree())
	var spot := Vector3(12.0 * 0.0254, 0.0, 0.0)
	_receive([_entry(spot, 2)])
	_ed()._on_objectives_clear()
	_assert_table_markers([], [], "Clear Objectives")
	_ed().undo()
	_assert_table_markers([spot], [2], "Undo Clear Objectives")
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	_ed().redo()
	_assert_table_markers([], [], "Redo Clear Objectives")


func test_same_place_other_owner_leaves_the_host_history(timeout := 120000) -> void:
	_ed()._toggle_objective_at_position(_center_inches() + Vector2(12.0, 0.0))
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	var spot: Vector3 = _ed().get_objectives_for_overlay()[0]
	_assert_table_markers([spot], [0], "host marker")
	assert_int(_ed()._undo_stack.size()).is_greater(0)
	_receive([_entry(spot, 2)])
	_assert_table_markers([spot], [2], "same place other owner")
	_ed().undo()
	_assert_table_markers([spot], [2], "Undo after same-place owner change")
	assert_int(_ed().mission_objectives.size()).is_equal(1)


func test_clear_table_retires_map_editor_history_so_undo_cannot_bring_markers_back(timeout := 120000) -> void:
	_ed()._toggle_objective_at_position(_center_inches() + Vector2(12.0, 0.0))
	_ed().place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(_ed()._undo_stack.size()).is_greater(0)
	await MapHost.clear_table(_main)
	await E2EBoot.settle(get_tree())
	assert_int(_ed()._undo_stack.size()).override_failure_message("Clear Table left the editor's undo stack").is_equal(0)
	assert_int(_ed()._redo_stack.size()).override_failure_message("Clear Table left the editor's redo stack").is_equal(0)
	assert_int(_ed().mission_objectives.size()).is_equal(0)
	assert_int(_overlay().get_objectives().size()).is_equal(0)
	_ed().undo()
	assert_int(_ed().mission_objectives.size()).override_failure_message("Undo after Clear Table brought a cleared marker back").is_equal(0)
	assert_int(_overlay().get_objectives().size()).is_equal(0)
