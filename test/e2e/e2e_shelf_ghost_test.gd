extends GdUnitTestSuite
## The scenery shelf on the booted table, driven by real mouse events: one pick puts down one piece, the hand is empty
## once the shelf is gone or the table takes no input, and scenery only lands on the table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const TerrainHost := preload("res://test/support/terrain_host_facade.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const Peers := preload("res://test/support/coop_online_r3_facade.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")

const SPOT := Vector3(0.2, 0.0, 0.1)
const OTHER := Vector3(0.45, 0.0, -0.2)
const SAVE := "user://e2e_shelf_ghost.json"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	await _open_shelf()


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _open_shelf() -> void:
	TerrainHost.terrain_button(_main).button_pressed = true
	await _runner.simulate_frames(3)


## A mouse event the way the window delivers it; `at` is a point of the 1920x1080 picture.
func _mouse(event: InputEventMouse, at: Vector2) -> void:
	event.position = _main.get_viewport().get_final_transform() * at
	event.global_position = event.position
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await _runner.simulate_frames(2)


func _move(at: Vector2, held := false) -> void:
	var event := InputEventMouseMotion.new()
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	await _mouse(event, at)


func _button(at: Vector2, down: bool, double := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.pressed = down
	event.double_click = double
	await _mouse(event, at)


func _click(at: Vector2) -> void:
	await _move(at)
	await _button(at, true)
	await _button(at, false)


func _screen(point: Vector3) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(point)


func _entry() -> Vector2:
	var list: ItemList = TerrainHost.shelf(_main)._list
	return list.get_global_rect().position + list.get_item_rect(0).get_center()


func _place_button() -> Vector2:
	var buttons := TerrainHost.shelf(_main).find_children("*", "Button", true, false)
	var place: Button = buttons.filter(func(b: Button) -> bool: return b.text == "Place")[0]
	return place.get_global_rect().get_center()


func _pick() -> void:
	await _click(_entry())
	assert_bool(_armed()).override_failure_message("fixture: the pick put nothing in the hand").is_true()


func _armed() -> bool:
	return TerrainHost.ghost_armed(_main)


func _pieces() -> Array:
	return _main.object_manager.get_children().filter(
		func(c: Node) -> bool: return c.is_in_group("terrain") and not c.is_queued_for_deletion())


func _on_the_table(at: Vector3) -> bool:
	var half: Vector2 = _main.table.table_size * 0.3048 * 0.5
	return absf(at.x) <= half.x and absf(at.z) <= half.y


func test_one_pick_puts_down_one_piece(timeout := 120000) -> void:
	await _pick()
	await _click(_screen(SPOT))
	assert_int(_pieces().size()).override_failure_message("a press on the table put down nothing").is_equal(1)
	assert_bool(_armed()).override_failure_message("the piece stayed in the hand").is_false()
	await _click(_screen(OTHER))
	assert_int(_pieces().size()).override_failure_message("a second press put down a second piece").is_equal(1)
	await _pick()   # the same entry again, at once


func test_place_and_a_drag_leave_one_piece_on_the_table(timeout := 120000) -> void:
	await _pick()
	await _click(_place_button())
	assert_int(_pieces().size()).is_equal(1)
	assert_bool(_armed()).override_failure_message("Place left the piece in the hand").is_false()
	var piece: Node3D = _pieces()[0]
	var from := piece.global_position
	assert_bool(_on_the_table(from)).override_failure_message("Place put the piece beside the table: %s" % from).is_true()
	await _move(_screen(from))
	await _button(_screen(from), true)
	await _move(_screen(OTHER), true)
	await _button(_screen(OTHER), false)
	assert_int(_pieces().size()).override_failure_message("the drag put down a second piece").is_equal(1)
	assert_float(piece.global_position.distance_to(from)).override_failure_message(
		"fixture: the drag did not move the piece").is_greater(0.05)


func test_a_double_click_puts_down_one_piece(timeout := 120000) -> void:
	await _click(_entry())
	await _button(_entry(), true, true)
	await _button(_entry(), false)
	assert_int(_pieces().size()).is_equal(1)
	assert_bool(_armed()).override_failure_message("the double click left the piece in the hand").is_false()


func test_one_pick_feeds_place_only_once(timeout := 120000) -> void:
	await _pick()
	await _click(_place_button())
	await _click(_place_button())
	assert_int(_pieces().size()).override_failure_message("a second Place put down a second piece").is_equal(1)
	await _pick()
	await _click(_screen(SPOT))
	await _click(_place_button())
	assert_int(_pieces().size()).override_failure_message("Place after the drop put down another piece").is_equal(2)


func test_esc_uses_up_the_pick(timeout := 120000) -> void:
	await _pick()
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_ESCAPE
		key.physical_keycode = KEY_ESCAPE
		key.pressed = down
		Input.parse_input_event(key)
		Input.flush_buffered_events()
		await _runner.simulate_frames(2)
	assert_bool(_armed()).is_false()
	await _click(_place_button())
	assert_int(_pieces().size()).override_failure_message("Place after Esc put down a piece").is_equal(0)


func test_terrain_mode_off_empties_the_hand(timeout := 120000) -> void:
	await _pick()
	TerrainHost.terrain_button(_main).button_pressed = false
	await _runner.simulate_frames(2)
	await _click(_screen(SPOT))
	assert_int(_pieces().size()).override_failure_message("a press with Terrain Mode off put down a piece").is_equal(0)
	assert_bool(_armed()).is_false()


func test_the_map_editor_empties_the_hand(timeout := 120000) -> void:
	await _pick()
	MapHost.open_map(_main)
	await _runner.simulate_frames(3)
	await _click(_screen(SPOT))
	assert_bool(_armed()).override_failure_message("the map editor kept the piece in the hand").is_false()
	assert_int(_pieces().size()).is_equal(0)


func test_nothing_is_put_down_while_a_player_is_still_loading(timeout := 120000) -> void:
	await _pick()
	Peers.set_remote_peer_busy(_main.network_manager, 2, true)
	await _runner.simulate_frames(2)
	assert_bool(_armed()).override_failure_message("the piece stayed in the hand while the table was frozen").is_false()
	await _click(_place_button())
	await _click(_entry())
	await _button(_entry(), true, true)
	await _button(_entry(), false)
	assert_int(_pieces().size()).override_failure_message("a piece was put down on the frozen table").is_equal(0)
	Peers.set_remote_peer_busy(_main.network_manager, 2, false)
	await _pick()
	await _click(_screen(SPOT))
	assert_int(_pieces().size()).is_equal(1)


func test_scenery_only_lands_on_the_table(timeout := 120000) -> void:
	var beside := Vector3(_main.table.table_size.x * 0.3048 * 0.5 + 0.12, 0.0, 0.25)
	await _pick()
	await _click(_screen(beside))
	assert_int(_pieces().size()).override_failure_message("a press beside the table put down a piece").is_equal(0)
	assert_bool(_armed()).override_failure_message("a press beside the table emptied the hand").is_true()
	await _click(_place_button())   # the cursor came from beside the table
	assert_int(_pieces().size()).is_equal(1)
	var at: Vector3 = _pieces()[0].global_position
	assert_bool(_on_the_table(at)).override_failure_message("Place put the piece beside the table: %s" % at).is_true()


func test_after_a_clear_and_a_load_one_press_still_puts_down_one_piece(timeout := 120000) -> void:
	_main.object_manager.clear_all_objects(false)
	await _pick()
	await _click(_screen(SPOT))
	assert_int(_pieces().size()).is_equal(1)
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_main, SAVE)
	await _runner.simulate_frames(4)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	assert_int(_pieces().size()).override_failure_message("fixture: the load brought back no piece").is_equal(1)
	TerrainHost.terrain_button(_main).button_pressed = false
	await _open_shelf()
	await _pick()
	await _click(_screen(OTHER))
	assert_int(_pieces().size()).is_equal(2)
	assert_bool(_armed()).is_false()
