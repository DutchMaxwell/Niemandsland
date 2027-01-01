extends GdUnitTestSuite
## Photo view enter/leave: the table's aids go away and come back, without the F9 entry yet.

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()
	t = null


func _table() -> void:
	t = await SkirmishTable.boot(self, "H")
	await t.runner.simulate_frames(3)


func _add_view() -> PhotoView:
	var view := PhotoView.new()
	t.main.add_child(view)
	await t.runner.simulate_frames(2)
	return view


func _line() -> MeshInstance3D:
	var ruler := PinnedRuler.new()
	t.main.add_child(ruler)
	ruler.setup(1, 1, Vector3.ZERO, Vector3(0.05, 0, 0), 2.0, false, Color.WHITE)
	return ruler.get_node("RulerLine") as MeshInstance3D


func test_enter_and_leave_hide_and_restore_the_aids() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	var cam := t.main.get_viewport().get_camera_3d() as Camera3D
	var cam_mask := cam.cull_mask
	var line := _line()
	var line_layers := line.layers
	assert_bool(line.is_in_group(PhotoView.MARK_GROUP)).is_false()
	var view := await _add_view()
	assert_bool(view.is_on()).is_false()
	view._enter()
	assert_bool(view.is_on()).is_true()
	assert_int(root.canvas_cull_mask).is_equal(0)
	assert_int(cam.cull_mask & PhotoView.MARK_LAYER).is_equal(0)
	assert_bool(line.is_in_group(PhotoView.MARK_GROUP)).is_true()
	assert_int(line.layers).is_equal(PhotoView.MARK_LAYER)
	assert_bool(t.main.camera_pivot._photo).is_true()
	assert_bool(t.main.object_manager._photo).is_true()
	var made := MeshInstance3D.new()
	made.mesh = BoxMesh.new()
	t.main.add_child(made)
	var made_layers := made.layers
	PhotoView.mark(made)
	assert_int(made.layers).is_equal(PhotoView.MARK_LAYER)
	view.leave()
	assert_bool(view.is_on()).is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_int(cam.cull_mask).is_equal(cam_mask)
	assert_int(line.layers).is_equal(line_layers)
	assert_int(made.layers).is_equal(made_layers)
	assert_bool(t.main.camera_pivot._photo).is_false()
	assert_bool(t.main.object_manager._photo).is_false()


func test_entry_releases_focus_and_leaving_drops_held_camera_buttons() -> void:
	await _table()
	t.main._set_chat_visible(true)
	var field := t.main._chat_input as LineEdit
	field.grab_focus()
	await t.runner.simulate_frames(2)
	assert_bool(field.has_focus()).is_true()
	var view := await _add_view()
	view._enter()
	assert_object(t.main.get_viewport().gui_get_focus_owner()).is_null()
	assert_bool(t.main.camera_pivot._photo).is_true()
	t.main.camera_pivot._is_rotating = true
	t.main.camera_pivot._is_panning = true
	view.leave()
	assert_bool(t.main.camera_pivot._is_rotating).is_false()
	assert_bool(t.main.camera_pivot._is_panning).is_false()
	t.main._set_chat_visible(false)


func test_selection_glow_hides_on_entry_and_returns_on_leave() -> void:
	await _table()
	var node: Node3D = (t.unit("gff", 1, "Leader", 1, 3, -6, 0).models[0] as ModelInstance).node
	var mesh := MeshInstance3D.new()
	mesh.name = "Body"
	mesh.mesh = BoxMesh.new()
	node.add_child(mesh)
	await t.runner.simulate_frames(2)
	t.main.object_manager.select_objects([node])
	assert_object(mesh.material_overlay).is_not_null()
	var view := await _add_view()
	view._enter()
	assert_object(mesh.material_overlay).is_null()
	assert_array(t.main.object_manager.get_selected_objects()).is_not_empty()
	view.leave()
	assert_object(mesh.material_overlay).is_not_null()
	assert_array(t.main.object_manager.get_selected_objects()).is_not_empty()


func test_placement_ghost_children_are_marked() -> void:
	var ghost: PlacementGhost = auto_free(PlacementGhost.new())
	add_child(ghost)
	ghost.begin(
		[{"off": Vector2.ZERO, "r": 0.1}],
		PlacementGhost.circle_zone(Vector3.ZERO, 1.0),
		[],
		Rect2(-2, -2, 4, 4),
		Callable(),
		Callable()
	)
	var visuals: Array = ghost.find_children("*", "VisualInstance3D", true, false)
	assert_array(visuals).is_not_empty()
	for visual in visuals:
		(
			assert_bool(visual.is_in_group(PhotoView.MARK_GROUP))
			. override_failure_message("%s is not marked" % visual.name)
			. is_true()
		)
