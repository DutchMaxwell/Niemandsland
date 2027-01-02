extends GdUnitTestSuite
## A still right click on the empty army tray opens its menu wherever on the tray it falls, near by and from far off. A model on the tray
## keeps its own menu, and beside the tray there is none. Real button events, so the ray and its first hit are the game's own.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const SPOTS := 7   # in a row, and as many rows

var _t: SkirmishTable
var _asked: Array = []   # what the menu was asked for


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _tray(seat: int) -> Node3D:
	_t = await SkirmishTable.boot(self, "H", false)
	_t.main.object_manager.context_menu_requested.connect(func(_at: Vector2, nodes: Array) -> void: _asked.append_array(nodes))
	var tray: Node3D = _t.main.opr_army_manager._create_army_tray(seat, "Army", Color(0.75, 0.35, 0.2))
	await _t.runner.simulate_frames(3)
	return tray


func _look_at(tray: Node3D, zoom: float) -> void:
	_t.main.camera_pivot.frame_view(tray.global_position, zoom)
	await _t.runner.simulate_frames(3)


## What a press and a release at `spot` (world) ask the menu for.
func _right_click(spot: Vector3) -> Array:
	var view: Viewport = _t.main.get_viewport()
	var at := view.get_camera_3d().unproject_position(spot)
	assert_bool(view.get_visible_rect().has_point(at)).override_failure_message("fixture: %s is off the screen" % spot).is_true()
	E2EBoot.motion_canvas(view, at)
	_asked.clear()
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_RIGHT
		click.pressed = pressed
		click.position = view.get_screen_transform() * at
		click.global_position = click.position
		view.push_input(click)
	await _t.runner.simulate_frames(1)
	_t.main.radial_menu_controller.radial_menu.close()
	await _t.runner.simulate_frames(1)
	return _asked.duplicate()


## RED: the table's collision reaches a metre past its edges, under the tray, and its top lies at the same height. The ray met one of the two
## by chance, and most spots were dead.
func test_every_spot_of_the_empty_tray_opens_its_menu(seat: int, zoom: float, test_parameters := [[1, 1.6], [2, 2.0], [1, 4.0]]) -> void:
	var tray := await _tray(seat)
	await _look_at(tray, zoom)
	var size: Vector2 = tray.get_meta("tray_size")
	var dead: Array = []
	for row in SPOTS:
		for column in SPOTS:
			var on := Vector2(column, row) / (SPOTS - 1) * 0.92 - Vector2(0.46, 0.46)
			if await _right_click(tray.global_position + Vector3(on.x * size.x, 0.0, on.y * size.y)) != [tray]:
				dead.append(on.snapped(Vector2(0.01, 0.01)))
	assert_array(dead).override_failure_message("%d of %d spots are dead: %s" % [dead.size(), SPOTS * SPOTS, dead]).is_empty()


## The tray answers for itself only: a model on it has the menu of its unit, and the ground beside it and the table have none.
func test_what_is_not_the_empty_tray_keeps_its_own_answer() -> void:
	var tray := await _tray(1)
	await _look_at(tray, 1.6)
	var size: Vector2 = tray.get_meta("tray_size")
	var model: Node3D = _t.main.object_manager.spawn_miniature(tray.global_position + Vector3(0.1, 0.0, 0.1), false)
	await _t.runner.simulate_frames(3)
	assert_array(await _right_click(model.global_position + Vector3(0.0, 0.01, 0.0))).is_equal([model])
	for beside: Vector3 in [Vector3(size.x / 2.0 + 0.025, 0.0, 0.0), Vector3(0.0, 0.0, size.y / 2.0 + 0.025), Vector3(size.x / 2.0 + 0.3, 0.0, 0.0)]:
		assert_array(await _right_click(tray.global_position + beside)).override_failure_message("a click %s from the tray" % beside).is_empty()


## A low camera looks over the table at the tray behind its edge: the last inch of the table is table, and behind the gap the tray begins.
func test_the_edge_of_the_table_before_the_tray_is_table() -> void:
	var tray := await _tray(1)
	var pivot: Node3D = _t.main.camera_pivot
	pivot._yaw = 90.0
	pivot._pitch = -12.0
	await _look_at(tray, 1.6)
	var edge: float = tray.global_position.x + tray.get_meta("tray_size").x / 2.0
	assert_float(pivot.get_node("Camera3D").global_position.x).override_failure_message("fixture: it does not look over the table").is_greater(edge)
	assert_array(await _right_click(Vector3(edge + OPRArmyManager.TRAY_MARGIN + 0.01, 0.0, 0.0))).is_empty()
	assert_array(await _right_click(Vector3(edge - 0.02, 0.0, 0.0))).is_equal([tray])
