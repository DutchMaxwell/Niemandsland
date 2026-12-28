extends GdUnitTestSuite
## Map edit history, remote markers: the real receive handler feeds the Map Layout editor without an echo,
## in the received order and with the received owners; each stored step keeps a remote marker in its own
## grid; Clear Table retires the editor's history.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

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


func test_a_received_objective_list_reaches_the_editor_in_order_with_its_owners_and_no_echo(timeout := 120000) -> void:
	var first := Vector3(0.254, 0.0, 0.254)
	var second := Vector3(-0.508, 0.0, 0.254)
	var echoes: Array = []
	_ed().objectives_changed.connect(func(o: Array) -> void: echoes.append(o.duplicate()))
	_main._on_remote_table_settings_changed({"objectives": [
		[first.x, first.y, first.z, 2],
		[second.x, second.y, second.z, 1],
	]})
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
	_main._on_remote_table_settings_changed({"objectives": [[spot.x, spot.y, spot.z, 2]]})
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	_ed().undo()
	assert_int(_ed().placed_pieces.size()).is_equal(0)
	assert_int(_ed().mission_objectives.size()).override_failure_message("Undo of the terrain lost the received marker").is_equal(1)
	assert_array(_overlay().get_objective_owners()).override_failure_message("the marker lost its owner on Undo").is_equal([2])
	_ed().redo()
	assert_int(_ed().placed_pieces.size()).is_equal(1)
	_main._on_remote_table_settings_changed({"objectives": []})
	assert_int(_ed().mission_objectives.size()).is_equal(0)
	_ed().undo()
	assert_int(_ed().placed_pieces.size()).is_equal(0)
	assert_int(_ed().mission_objectives.size()).is_equal(0)
	_ed().redo()
	assert_int(_ed().placed_pieces.size()).is_equal(1)
	assert_int(_ed().mission_objectives.size()).override_failure_message("Redo brought back the removed received marker").is_equal(0)
	assert_int(_overlay().get_objectives().size()).is_equal(0)


func test_a_marker_at_one_table_spot_stays_one_spot_and_owner_across_clear_rotate_undo(timeout := 120000) -> void:
	_ed()._toggle_objective_at_position(_center_inches() + Vector2(12.0, 0.0))
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	var world0: Vector3 = _ed().get_objectives_for_overlay()[0]
	_ed()._on_objectives_clear()
	assert_int(_ed().mission_objectives.size()).is_equal(0)
	_ed().rotation_slider.value = 90.0
	_main._on_remote_table_settings_changed({"objectives": [[world0.x, world0.y, world0.z, 2]]})
	assert_int(_ed().mission_objectives.size()).is_equal(1)
	assert_array(_overlay().get_objective_owners()).is_equal([2])
	_ed().undo()
	_ed().undo()
	assert_int(_ed().mission_objectives.size()).override_failure_message("Undo twice duplicated or lost the marker").is_equal(1)
	var editor_world: Array = _ed().get_objectives_for_overlay()
	var overlay_world: Array = _overlay().get_objectives()
	assert_int(editor_world.size()).is_equal(1)
	assert_int(overlay_world.size()).is_equal(1)
	assert_float((editor_world[0] as Vector3).distance_to(world0)).override_failure_message("the marker moved from its table spot").is_less_equal(0.001)
	assert_float((overlay_world[0] as Vector3).distance_to(world0)).override_failure_message("the table marker moved from its spot").is_less_equal(0.001)
	assert_array(_overlay().get_objective_owners()).override_failure_message("the marker lost its owner").is_equal([2])


func test_clear_table_retires_map_editor_history_so_undo_cannot_bring_markers_back(timeout := 120000) -> void:
	_ed()._toggle_objective_at_position(_center_inches() + Vector2(12.0, 0.0))
	_ed().place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(_ed()._undo_stack.size()).is_greater(0)
	_main._do_clear_all()
	await E2EBoot.settle(get_tree())
	assert_int(_ed()._undo_stack.size()).override_failure_message("Clear Table left the editor's undo stack").is_equal(0)
	assert_int(_ed()._redo_stack.size()).override_failure_message("Clear Table left the editor's redo stack").is_equal(0)
	assert_int(_ed().mission_objectives.size()).is_equal(0)
	assert_int(_overlay().get_objectives().size()).is_equal(0)
	_ed().undo()
	assert_int(_ed().mission_objectives.size()).override_failure_message("Undo after Clear Table brought a cleared marker back").is_equal(0)
	assert_int(_overlay().get_objectives().size()).is_equal(0)
