extends GdUnitTestSuite
## Tests the UndoManager history and its Move / Rotate / Delete actions.
## A null network manager is passed throughout; broadcasts are guarded and skipped.


func _make_node() -> Node3D:
	var n := Node3D.new()
	add_child(n)
	return auto_free(n)


func _make_manager() -> UndoManager:
	var mgr := UndoManager.new()
	add_child(mgr)
	return auto_free(mgr)


func _move_action(node: Node3D, from_pos: Vector3, to_pos: Vector3) -> UndoManager.MoveAction:
	var objects: Array[Node3D] = [node]
	var froms: Array[Vector3] = [from_pos]
	var tos: Array[Vector3] = [to_pos]
	return UndoManager.MoveAction.new(objects, froms, tos, null)


func test_initial_state_has_no_history() -> void:
	var mgr := _make_manager()
	assert_bool(mgr.can_undo()).is_false()
	assert_bool(mgr.can_redo()).is_false()
	assert_str(mgr.undo()).is_equal("")
	assert_str(mgr.redo()).is_equal("")


func test_move_action_undo_redo() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	# Simulate the move that already happened.
	node.global_position = Vector3(1.0, 0.0, 2.0)
	mgr.push(_move_action(node, Vector3.ZERO, Vector3(1.0, 0.0, 2.0)))

	assert_bool(mgr.can_undo()).is_true()
	assert_bool(mgr.can_redo()).is_false()

	mgr.undo()
	assert_float(node.global_position.x).is_equal_approx(0.0, 0.001)
	assert_float(node.global_position.z).is_equal_approx(0.0, 0.001)
	assert_bool(mgr.can_redo()).is_true()

	mgr.redo()
	assert_float(node.global_position.x).is_equal_approx(1.0, 0.001)
	assert_float(node.global_position.z).is_equal_approx(2.0, 0.001)


func test_rotate_action_undo_redo() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	node.rotation.y = 1.0
	var objects: Array[Node3D] = [node]
	var froms: Array[float] = [0.0]
	var tos: Array[float] = [1.0]
	mgr.push(UndoManager.RotateAction.new(objects, froms, tos, null))

	mgr.undo()
	assert_float(node.rotation.y).is_equal_approx(0.0, 0.0001)
	mgr.redo()
	assert_float(node.rotation.y).is_equal_approx(1.0, 0.0001)


func test_delete_action_restores_model() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	var model := ModelInstance.new()
	model.node = node
	model.wounds_max = 2
	model.wounds_current = 2
	model.is_alive = true

	var models: Array[ModelInstance] = [model]
	var prev_wounds: Array[int] = [2]
	var prev_alive: Array[bool] = [true]
	var no_nodes: Array[Node3D] = []
	var action := UndoManager.DeleteAction.new(models, prev_wounds, prev_alive, no_nodes, null)

	action.redo()  # perform the deletion (casualty semantics)
	assert_bool(model.is_alive).is_false()
	assert_int(model.wounds_current).is_equal(0)
	assert_bool(node.visible).is_false()
	assert_bool(node.get_meta("deleted", false)).is_true()

	mgr.push(action)
	mgr.undo()  # restore
	assert_bool(model.is_alive).is_true()
	assert_int(model.wounds_current).is_equal(2)
	assert_bool(node.visible).is_true()
	assert_bool(node.get_meta("deleted", true)).is_false()


func test_delete_action_hides_generic_node() -> void:
	var node := _make_node()
	node.visible = true
	var no_models: Array[ModelInstance] = []
	var no_wounds: Array[int] = []
	var no_alive: Array[bool] = []
	var nodes: Array[Node3D] = [node]
	var action := UndoManager.DeleteAction.new(no_models, no_wounds, no_alive, nodes, null)

	action.redo()
	assert_bool(node.visible).is_false()
	assert_bool(node.get_meta("deleted", false)).is_true()

	action.undo()
	assert_bool(node.visible).is_true()
	assert_bool(node.get_meta("deleted", true)).is_false()


func test_delete_action_undo_removes_stain_and_guard() -> void:
	# Undo of a deletion must REMOVE the model's blood/oil residue and clear its "stained" guard, so a
	# later delete (e.g. after the player moves the model) stains the model's CURRENT position instead
	# of re-showing the old stain at its previous spot (#72).
	var node := _make_node()
	var model := ModelInstance.new()
	model.node = node
	model.wounds_max = 1
	model.wounds_current = 1
	model.is_alive = true

	var models: Array[ModelInstance] = [model]
	var prev_wounds: Array[int] = [1]
	var prev_alive: Array[bool] = [true]
	var no_nodes: Array[Node3D] = []
	var action := UndoManager.DeleteAction.new(models, prev_wounds, prev_alive, no_nodes, null)
	action.redo()  # delete; in the real flow the stain is created just AFTER this

	# Simulate the residue battlefield_stains leaves on the removed model node.
	var stain := Node3D.new()
	node.add_child(stain)
	auto_free(stain)
	var stain_nodes: Array[Node3D] = [stain]
	node.set_meta("stain_nodes", stain_nodes)
	node.set_meta("stained", true)

	action.undo()  # restore the model -> remove its residue and clear the guard
	assert_bool(node.has_meta("stain_nodes")).is_false()
	assert_bool(node.has_meta("stained")).is_false()


func test_new_push_clears_redo_stack() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	mgr.push(_move_action(node, Vector3.ZERO, Vector3.ONE))
	mgr.undo()
	assert_bool(mgr.can_redo()).is_true()
	# A fresh action starts a new branch and discards the redo stack.
	mgr.push(_move_action(node, Vector3.ZERO, Vector3.ONE))
	assert_bool(mgr.can_redo()).is_false()


func test_history_is_capped_at_max() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	for i in UndoManager.MAX_HISTORY + 5:
		mgr.push(_move_action(node, Vector3.ZERO, Vector3.ONE))
	var undone := 0
	while mgr.undo() != "":
		undone += 1
	assert_int(undone).is_equal(UndoManager.MAX_HISTORY)


func test_clear_empties_history() -> void:
	var mgr := _make_manager()
	var node := _make_node()
	mgr.push(_move_action(node, Vector3.ZERO, Vector3.ONE))
	mgr.clear()
	assert_bool(mgr.can_undo()).is_false()
	assert_bool(mgr.can_redo()).is_false()


func test_drop_gone_actions_removes_actions_whose_figures_are_gone_and_keeps_the_rest() -> void:
	var mgr := _make_manager()
	var live := _make_node()
	var gone := Node3D.new()
	add_child(gone)
	var tray := RegimentTray.new()
	var nodes: Array[Node3D] = [gone]
	var froms: Array[Vector3] = [Vector3.ZERO]
	var rotations: Array[float] = [0.0]
	var model := ModelInstance.new()
	model.node = gone
	var models: Array[ModelInstance] = [model]
	var alive: Array[bool] = [true]
	var wounds: Array[int] = [1]
	var no_models: Array[ModelInstance] = []
	var no_alive: Array[bool] = []
	var no_wounds: Array[int] = []
	var no_nodes: Array[Node3D] = []
	var regiment := Regiment.new(GameUnit.new(), tray)
	mgr.push(UndoManager.MoveAction.new(nodes, froms, froms, null))
	mgr.push(UndoManager.RotateAction.new(nodes, rotations, rotations, null))
	mgr.push(
		UndoManager.MoveTakebackAction.new(
			nodes, froms, rotations, 1, "u", "Unit", 1, null, null, null
		)
	)
	mgr.push(UndoManager.FrontageAction.new(tray, GameUnit.new(), 1, 2, null))
	mgr.push(UndoManager.RegimentWoundAction.new(regiment, 0, 1, null, null))
	mgr.push(UndoManager.DeleteAction.new(models, wounds, alive, no_nodes, null))
	mgr.push(UndoManager.DeleteAction.new(no_models, no_wounds, no_alive, nodes, null))
	mgr.push(_move_action(live, Vector3.ZERO, Vector3.ONE))
	gone.free()
	tray.free()
	mgr.drop_gone_actions()
	assert_int(mgr._undo_stack.size()).is_equal(1)
	assert_str(mgr.undo()).is_equal("Move 1 object(s)")
	assert_bool(mgr.can_undo()).is_false()


func test_drop_gone_actions_clears_a_gone_action_from_the_redo_stack_too() -> void:
	var mgr := _make_manager()
	var node := Node3D.new()
	add_child(node)
	mgr.push(
		UndoManager.MoveAction.new(
			[node] as Array[Node3D],
			[Vector3.ZERO] as Array[Vector3],
			[Vector3.ONE] as Array[Vector3],
			null
		)
	)
	mgr.undo()
	node.queue_free()
	mgr.drop_gone_actions()
	assert_bool(mgr.can_redo()).is_false()


func test_drop_gone_actions_keeps_a_mixed_move_and_skips_the_queued_member() -> void:
	var mgr := _make_manager()
	var live := _make_node()
	var queued := Node3D.new()
	add_child(queued)
	live.global_position = Vector3(1.0, 0.0, 1.0)
	queued.global_position = Vector3(9.0, 0.0, 9.0)
	var objects: Array[Node3D] = [live, queued]
	var froms: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var tos: Array[Vector3] = [Vector3(1.0, 0.0, 1.0), Vector3(9.0, 0.0, 9.0)]
	mgr.push(UndoManager.MoveAction.new(objects, froms, tos, null))
	queued.queue_free()
	mgr.drop_gone_actions()
	(
		assert_bool(mgr.can_undo())
		. override_failure_message("the mixed move was dropped with one queued member")
		. is_true()
	)
	assert_str(mgr.undo()).is_equal("Move 2 object(s)")
	assert_vector(live.global_position).is_equal_approx(Vector3.ZERO, Vector3.ONE * 0.001)
	assert_vector(queued.global_position).is_equal_approx(
		Vector3(9.0, 0.0, 9.0), Vector3.ONE * 0.001
	)
	assert_str(mgr.redo()).is_equal("Move 2 object(s)")
	assert_vector(live.global_position).is_equal_approx(Vector3(1.0, 0.0, 1.0), Vector3.ONE * 0.001)
	assert_vector(queued.global_position).is_equal_approx(
		Vector3(9.0, 0.0, 9.0), Vector3.ONE * 0.001
	)


func test_drop_gone_actions_keeps_a_mixed_rotate_and_skips_the_queued_member() -> void:
	var mgr := _make_manager()
	var live := _make_node()
	var queued := Node3D.new()
	add_child(queued)
	live.rotation.y = 0.5
	queued.rotation.y = 0.25
	var objects: Array[Node3D] = [live, queued]
	var froms: Array[float] = [0.0, 0.0]
	var tos: Array[float] = [0.5, 0.25]
	mgr.push(UndoManager.RotateAction.new(objects, froms, tos, null))
	queued.queue_free()
	mgr.drop_gone_actions()
	(
		assert_bool(mgr.can_undo())
		. override_failure_message("the mixed rotation was dropped with one queued member")
		. is_true()
	)
	assert_str(mgr.undo()).is_equal("Rotate 2 object(s)")
	assert_float(live.rotation.y).is_equal_approx(0.0, 0.001)
	assert_float(queued.rotation.y).is_equal_approx(0.25, 0.001)
	assert_str(mgr.redo()).is_equal("Rotate 2 object(s)")
	assert_float(live.rotation.y).is_equal_approx(0.5, 0.001)
	assert_float(queued.rotation.y).is_equal_approx(0.25, 0.001)


func test_drop_gone_actions_keeps_a_mixed_takeback_and_skips_the_queued_member() -> void:
	var mgr := _make_manager()
	var live := _make_node()
	var queued := Node3D.new()
	add_child(queued)
	live.global_position = Vector3(2.0, 0.0, 2.0)
	live.rotation.y = 0.4
	queued.global_position = Vector3(9.0, 0.0, 9.0)
	var models: Array[Node3D] = [live, queued]
	var from_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var from_rot: Array[float] = [0.0, 0.0]
	mgr.push(
		UndoManager.MoveTakebackAction.new(
			models, from_pos, from_rot, 1, "u", "Unit", 1, null, null, null
		)
	)
	queued.queue_free()
	mgr.drop_gone_actions()
	(
		assert_bool(mgr.can_undo())
		. override_failure_message("the mixed take-back was dropped with one queued member")
		. is_true()
	)
	assert_str(mgr.undo()).is_equal("Take back move (Unit)")
	assert_vector(live.global_position).is_equal_approx(Vector3.ZERO, Vector3.ONE * 0.001)
	assert_float(live.rotation.y).is_equal_approx(0.0, 0.001)
	assert_vector(queued.global_position).is_equal_approx(
		Vector3(9.0, 0.0, 9.0), Vector3.ONE * 0.001
	)
	assert_bool(mgr.can_redo()).is_false()


func test_drop_gone_actions_keeps_a_mixed_delete_and_restores_only_the_live_member() -> void:
	var mgr := _make_manager()
	var live_node := _make_node()
	var queued := Node3D.new()
	add_child(queued)
	var live_model := ModelInstance.new()
	live_model.node = live_node
	live_model.wounds_max = 2
	live_model.wounds_current = 2
	live_model.is_alive = true
	var queued_model := ModelInstance.new()
	queued_model.node = queued
	queued_model.wounds_max = 2
	queued_model.wounds_current = 2
	queued_model.is_alive = true
	var models: Array[ModelInstance] = [live_model, queued_model]
	var prev_wounds: Array[int] = [2, 2]
	var prev_alive: Array[bool] = [true, true]
	var no_nodes: Array[Node3D] = []
	var action := UndoManager.DeleteAction.new(models, prev_wounds, prev_alive, no_nodes, null)
	action.redo()
	queued.queue_free()
	mgr.push(action)
	mgr.drop_gone_actions()
	(
		assert_bool(mgr.can_undo())
		. override_failure_message("the mixed delete was dropped with one queued member")
		. is_true()
	)
	mgr.undo()
	assert_bool(live_model.is_alive).is_true()
	assert_int(live_model.wounds_current).is_equal(2)
	assert_bool(live_node.visible).is_true()
	assert_bool(queued_model.is_alive).is_false()
	mgr.redo()
	assert_bool(live_model.is_alive).is_false()
	assert_bool(live_node.visible).is_false()


func test_delete_action_undo_skips_a_node_that_is_gone() -> void:
	var gone := Node3D.new()
	add_child(gone)
	var live := _make_node()
	live.visible = true
	var no_models: Array[ModelInstance] = []
	var no_wounds: Array[int] = []
	var no_alive: Array[bool] = []
	var nodes: Array[Node3D] = [gone, live]
	var action := UndoManager.DeleteAction.new(no_models, no_wounds, no_alive, nodes, null)
	action.redo()
	assert_bool(live.visible).is_false()
	gone.free()
	action.undo()
	assert_bool(live.visible).is_true()
	assert_bool(live.get_meta("deleted", true)).is_false()


func test_delete_action_undo_skips_a_model_whose_figure_is_gone() -> void:
	var gone := Node3D.new()
	add_child(gone)
	var live := _make_node()
	var first := ModelInstance.new()
	first.node = gone
	first.wounds_max = 1
	first.wounds_current = 1
	first.is_alive = true
	var second := ModelInstance.new()
	second.node = live
	second.wounds_max = 1
	second.wounds_current = 1
	second.is_alive = true
	var models: Array[ModelInstance] = [first, second]
	var prev_wounds: Array[int] = [1, 1]
	var prev_alive: Array[bool] = [true, true]
	var no_nodes: Array[Node3D] = []
	var action := UndoManager.DeleteAction.new(models, prev_wounds, prev_alive, no_nodes, null)
	action.redo()
	assert_bool(live.visible).is_false()
	gone.free()
	action.undo()
	assert_bool(second.is_alive).is_true()
	assert_bool(live.visible).is_true()
	assert_bool(live.get_meta("deleted", true)).is_false()


func test_delete_action_undo_restores_model_without_a_figure() -> void:
	var model := ModelInstance.new()
	model.wounds_max = 1
	model.wounds_current = 1
	model.is_alive = true
	var models: Array[ModelInstance] = [model]
	var prev_wounds: Array[int] = [1]
	var prev_alive: Array[bool] = [true]
	var no_nodes: Array[Node3D] = []
	var action := UndoManager.DeleteAction.new(models, prev_wounds, prev_alive, no_nodes, null)
	action.redo()
	assert_bool(model.is_alive).is_false()
	action.undo()
	assert_bool(model.is_alive).is_true()
	assert_int(model.wounds_current).is_equal(1)
