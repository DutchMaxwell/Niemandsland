extends GdUnitTestSuite
## E2E — a right-drag over an army tray must move the camera, exactly as it does over the table.
##
## The maintainer: "Es soll so wie auf dem Tisch sein". Over open table a right press falls through
## ObjectManager to the camera, so a right-drag orbits. Over an army tray ObjectManager opened the tray
## radial ON THE PRESS and consumed it, so the camera never saw the button: the drag the player meant
## as camera movement popped the "No destroyed units" wheel instead.
##
## The rule now: a right press over a tray reaches the camera like a press over the table. The tray
## menu ("Return destroyed units" — reachable nowhere else) only opens on a STILL right-click, i.e. a
## release that never left the click slop.
##
## WHAT THIS SUITE DRIVES: the real main.tscn, a real tray built by the real _create_army_tray, real
## InputEventMouseButton/Motion pushed through the real Viewport, the real ObjectManager raycast and
## the real CameraController. Constructed: only the tray's position (moved under the camera's aim so
## it is on screen) and the gesture coordinates.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(10)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _vp() -> Viewport:
	return _main.get_viewport()


func _pivot() -> Node3D:
	return _main.get_node("CameraPivot") as Node3D


func _push_right(canvas_pos: Vector2, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = pressed
	ev.position = _vp().get_screen_transform() * canvas_pos
	ev.global_position = ev.position
	_vp().push_input(ev)


## Press, sweep `delta` in `steps` motion events, release at the end point.
func _right_gesture(start: Vector2, delta: Vector2, steps: int) -> void:
	_push_right(start, true)
	await _runner.simulate_frames(1)
	var step := delta / float(maxi(steps, 1))
	var p := start
	for i in steps:
		p += step
		E2EBoot.motion_canvas(_vp(), p, step)
		await _runner.simulate_frames(1)
	_push_right(p, false)
	await _runner.simulate_frames(2)


## A tray placed right under the camera's aim, and the canvas point where the ray hits it first.
func _tray_on_screen() -> Vector2:
	var tray: Node3D = _main.opr_army_manager._create_army_tray(1, "Tray camera test", Color(0.8, 0.4, 0.1))
	# Above the table surface so the tray, not the table, is the first collider under the cursor.
	tray.global_position = _pivot().global_position + Vector3(0.0, 0.03, 0.0)
	await _runner.simulate_frames(3)
	var cam := _vp().get_camera_3d()
	var canvas_pt := cam.unproject_position(tray.global_position)
	var hit: Node3D = _main.object_manager._army_tray_at_position(canvas_pt)
	assert_object(hit) \
		.override_failure_message("the test point is not over the tray — every assertion below would test the table instead") \
		.is_same(tray)
	return canvas_pt


func test_right_drag_on_open_table_moves_the_camera(timeout := 120000) -> void:
	# Positive control: the table rule the tray must copy.
	var cam := _vp().get_camera_3d()
	var pt := cam.unproject_position(_pivot().global_position)
	assert_object(_main.object_manager._army_tray_at_position(pt)).is_null()
	var yaw_before: float = float(_main.camera_pivot.get("_yaw"))
	await _right_gesture(pt, Vector2(80, 0), 8)
	assert_float(absf(float(_main.camera_pivot.get("_yaw")) - yaw_before)).is_greater(0.5)
	assert_bool(_main.is_radial_menu_open()).is_false()


func test_right_drag_over_a_tray_moves_the_camera_and_opens_no_wheel(timeout := 120000) -> void:
	var pt := await _tray_on_screen()
	var yaw_before: float = float(_main.camera_pivot.get("_yaw"))
	await _right_gesture(pt, Vector2(80, 0), 8)
	assert_float(absf(float(_main.camera_pivot.get("_yaw")) - yaw_before)) \
		.override_failure_message("a right-drag over the army tray did not move the camera — the tray swallowed the press") \
		.is_greater(0.5)
	assert_bool(_main.is_radial_menu_open()) \
		.override_failure_message("a right-DRAG over the army tray opened the tray wheel") \
		.is_false()


func test_a_drag_that_returns_to_its_start_opens_no_wheel(timeout := 120000) -> void:
	# The slop is measured over the whole gesture, not only at the release point.
	var pt := await _tray_on_screen()
	_push_right(pt, true)
	await _runner.simulate_frames(1)
	E2EBoot.motion_canvas(_vp(), pt + Vector2(60, 0), Vector2(60, 0))
	await _runner.simulate_frames(1)
	E2EBoot.motion_canvas(_vp(), pt, Vector2(-60, 0))
	await _runner.simulate_frames(1)
	_push_right(pt, false)
	await _runner.simulate_frames(2)
	assert_bool(_main.is_radial_menu_open()).is_false()


func test_a_still_right_click_on_a_tray_still_opens_the_tray_menu(timeout := 120000) -> void:
	# "Return destroyed units" lives only in this menu — a still click must keep reaching it.
	var pt := await _tray_on_screen()
	await _right_gesture(pt, Vector2.ZERO, 0)
	assert_bool(_main.is_radial_menu_open()) \
		.override_failure_message("a still right-click on the army tray no longer opens the tray menu") \
		.is_true()
