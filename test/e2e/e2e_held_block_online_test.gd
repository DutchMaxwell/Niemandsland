extends GdUnitTestSuite
## A regiment block that is held in a drag stands at the same place on the other table, and a drop the game refuses takes
## the figure's turn back there too.
## Real: the main scene, NmlCore, the Start door, the drag machine, the shot lock. Constructed: the units, a recording
## network; "it shot" is stamped (after a real volley the activation is over and another gate answers first).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TOL_M := 0.001   # 1 mm

var _t: SkirmishTable
var _held: Node3D


## In the test itself: a scene that is still going when the next one starts would keep the name the drag machine asks for.
func _table(as_block: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	var block := _t.unit("aofr", 1, "Block", 10, 1, 0.0, -12.0, {})
	_t.unit("aofr", 2, "Foe", 1, 1, 0.0, 14.0)
	block.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	_held = _t.main.opr_army_manager.form_regiment(block).tray if as_block else block.models[0].node
	_t.main.object_manager._network_manager = _t.net   # the drag machine's own messages
	assert_bool(await _t.start(block)).override_failure_message("fixture: the activation did not open").is_true()


func _done() -> void:
	_t.main.object_manager._network_manager = _t.real_net()
	_t.teardown()


func _screen(at: Vector3) -> Vector2:
	return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(at.x, 0.0, at.z))


## The arguments of the last message `methods` name, for the tray.
func _last_told(methods: Array, step: int) -> Array:
	var id := int(_held.get_meta("network_id"))
	var told: Array = []
	for f: Dictionary in _t.net.wire.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "rpc" and methods.has(str(e["p"]["m"]))):
		var a: Array = f["p"]["a"]
		a = a[0] if a[0] is Array else a
		for i in range(0, a.size(), step):
			if int(a[i]) == id:
				told = a.slice(i + 1, i + step)
	return told


func _hold(dx_in: float) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_held)
	_t.net.wire.clear()
	om._start_dragging(_screen(_held.global_position))
	assert_bool(om._is_dragging).override_failure_message("fixture: the block was not lifted").is_true()
	om._update_drag(_screen(_held.global_position + Vector3(dx_in * INCH, 0.0, 0.0)))
	await get_tree().create_timer(0.3).timeout   # the mouse rests


func test_the_other_table_sees_where_a_held_block_rests() -> void:
	await _table(true)
	var from := _held.global_position
	await _hold(3.0)
	assert_float(_held.global_position.distance_to(from)).override_failure_message("fixture: the block did not move").is_greater(2.0 * INCH)
	var told := _last_told(["move_object_networked", "move_objects_batch_networked"], 4)
	assert_array(told).override_failure_message("the other table was told nothing").is_not_empty()
	told = told if told.size() == 3 else [INF, 0.0, INF]
	assert_float(Vector2(told[0], told[2]).distance_to(Vector2(_held.global_position.x, _held.global_position.z))) \
		.override_failure_message("told %s, the block rests at %s" % [told, _held.global_position]).is_less(TOL_M)
	_t.main.object_manager._cancel_drag()
	_done()


## R is held for one frame, shorter than the preview's 66 ms: the angle it ends at is told all the same.
func test_the_last_angle_of_a_turn_is_told(as_block: bool, test_parameters := [[true], [false]]) -> void:
	await _table(as_block)
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_held)
	om.begin_rotation_capture()
	_t.net.wire.clear()
	_held.rotation.y += 0.7
	om.commit_rotation_capture()
	var told := _last_told(["rotate_object_networked", "rotate_objects_batch_networked"], 2)
	assert_array(told).override_failure_message("the other table keeps an older angle").is_not_empty()
	assert_float(float((told + [INF])[0])).is_equal_approx(_held.rotation.y, 0.001)
	_done()


## Shift+R turns a group around its first piece and moves the others: the place they end at is told too, also when Ctrl has
## turned them back to where they began, for the other table has seen them on the way.
func test_the_last_place_of_a_group_turn_is_told(and_back: bool, test_parameters := [[false], [true]]) -> void:
	await _table(false)
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_held)
	_held = ((_held.get_meta("game_unit") as GameUnit).models[1] as ModelInstance).node
	om._add_to_selection(_held)
	var from := _held.global_position
	om.begin_rotation_capture()
	_t.net.wire.clear()
	om.rotate_selected_group(40.0)
	assert_float(_held.global_position.distance_to(from)).override_failure_message("fixture: the turn moved nothing").is_greater(0.3 * INCH)
	if and_back:
		om.rotate_selected_group(-40.0)
		assert_float(_held.global_position.distance_to(from)).override_failure_message("fixture: it is not back").is_less(TOL_M)
	om.commit_rotation_capture()
	var told := _last_told(["move_object_networked", "move_objects_batch_networked"], 4)
	assert_array(told).override_failure_message("the other table keeps an older place").is_not_empty()
	told = told if told.size() == 3 else [INF, 0.0, INF]
	assert_float(Vector2(told[0], told[2]).distance_to(Vector2(_held.global_position.x, _held.global_position.z))).is_less(TOL_M)
	_done()


func test_a_refused_drop_takes_the_turn_back_on_both_tables() -> void:
	await _table(false)
	var from := _held.transform
	(_held.get_meta("game_unit") as GameUnit).unit_properties["shot_round"] = 1
	await _hold(3.0)
	_held.rotation.y += 0.5   # R while it is held
	_t.main.object_manager._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	assert_float(_held.position.distance_to(from.origin)).override_failure_message("fixture: the drop was accepted").is_less(TOL_M)
	assert_float(_held.rotation.y).is_equal_approx(from.basis.get_euler().y, 0.001)
	var told := _last_told(["rotate_object_networked", "rotate_objects_batch_networked"], 2)
	assert_array(told).override_failure_message("the other table keeps the refused turn").is_not_empty()
	assert_float(float((told + [INF])[0])).is_equal_approx(from.basis.get_euler().y, 0.001)
	_done()


## The mouse comes up first and the drop is refused while R, or Shift+R, is still down: the turn ends there too. The other
## table is told the old facing once, and nothing more when the key comes up.
func test_a_turn_held_past_a_refused_drop_ends_with_it(as_block: bool, group: bool, test_parameters := [[true, false], [false, false],
		[true, true], [false, true]]) -> void:
	await _table(as_block)
	var om: Node3D = _t.main.object_manager
	var yaw := _held.rotation.y
	UnitUtils.get_game_unit(_held).unit_properties["shot_round"] = 1
	Boot.motion_canvas(_t.main.get_viewport(), _screen(_held.global_position + Vector3(8.0, 0.0, 2.0) * INCH))
	await _hold(3.0)
	var press: Callable = _t.main._unhandled_key_input if group else om._unhandled_input
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.shift_pressed = group
	key.pressed = true
	press.call(key)
	await _t.runner.simulate_frames(4)
	assert_float(absf(_held.rotation.y - yaw)).override_failure_message("fixture: R did not turn it").is_greater(0.01)
	_t.net.wire.clear()
	om._stop_dragging()
	await _t.runner.simulate_frames(4)
	assert_float(_held.rotation.y).override_failure_message("it turns on after the refusal").is_equal_approx(yaw, 0.001)
	key.pressed = false
	press.call(key)
	await _t.runner.simulate_frames(2)
	assert_float(_held.rotation.y).is_equal_approx(yaw, 0.001)
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and str(f["p"]["m"]).begins_with("rotate_"))
	assert_int(told.size()).override_failure_message("told %s" % [told]).is_equal(1)
	assert_float(float((_last_told(["rotate_object_networked", "rotate_objects_batch_networked"], 2) + [INF])[0])).is_equal_approx(yaw, 0.001)
	assert_int(om.drag_drop_id()).override_failure_message("the next placement is filed under the refused turn").is_equal(-1)
	_done()


## R stays down while the player picks up another piece, and that drop is refused: the first piece keeps its last facing at
## both tables and can be turned back with undo, the second one goes back to its own.
func test_the_piece_turned_before_a_refused_drag_keeps_its_facing() -> void:
	await _table(false)
	var om: Node3D = _t.main.object_manager
	var unit := UnitUtils.get_game_unit(_held)
	var first := _held
	var second: Node3D = unit.models[1].node
	var before := first.rotation.y
	var yaw := second.rotation.y
	unit.unit_properties["shot_round"] = 1
	Boot.motion_canvas(_t.main.get_viewport(), _screen(first.global_position + Vector3(8.0, 0.0, 2.0) * INCH))
	om._deselect_all()
	om._add_to_selection(first)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = true
	om._unhandled_input(key)
	await _t.runner.simulate_frames(4)
	first.rotation.y += 0.3   # turned on after the last preview
	var stands := first.rotation.y
	_held = second
	await _hold(3.0)   # clears what was told, then picks the second one up
	om._stop_dragging()
	key.pressed = false
	om._unhandled_input(key)
	await _t.runner.simulate_frames(2)
	assert_float(second.rotation.y).is_equal_approx(yaw, 0.001)
	assert_float(float((_last_told(["rotate_object_networked", "rotate_objects_batch_networked"], 2) + [INF])[0])).is_equal_approx(yaw, 0.001)
	_held = first
	assert_float(first.rotation.y).is_equal_approx(stands, 0.001)
	assert_float(float((_last_told(["rotate_object_networked", "rotate_objects_batch_networked"], 2) + [INF])[0])) \
		.override_failure_message("the other table keeps an older facing of the first piece").is_equal_approx(stands, 0.001)
	om.undo_manager.undo()
	assert_float(first.rotation.y).override_failure_message("undo does not know the turn").is_equal_approx(before, 0.001)
	_done()
