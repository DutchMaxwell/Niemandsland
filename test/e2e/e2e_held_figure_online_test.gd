extends GdUnitTestSuite
## I6: a figure held in a drag when the link breaks, and a held figure another player moves.
## (a) The link breaks before the release: the table that holds it goes back to the drag's start.
## (b) A single figure or a group that is held is moved by the other table: release and Escape leave it on the moved place.
## Real: main.tscn, ObjectManager, NetworkManager with its transport swapped for WireNet, the drag frames and the keys.

const INCH := 0.0254
const TOL_M := 0.001   # 1 mm

var _t: SkirmishTable
var _unit: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.net.active = true
			_t.main.object_manager._cancel_drag()
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


func _table(models: int) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(20.0)
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.current_round = 2
	_t.main.object_manager._network_manager = _t.net
	_unit = _t.unit("gf", 1, "Mine", models, 3, 0.0, 0.0)
	for m: ModelInstance in _unit.models:
		m.node.reparent(_t.main.object_manager)
	_t.unit("gf", 2, "Foe", 1, 3, 20.0, 0.0)
	await _t.runner.simulate_frames(3)
	assert_bool(await _t.start(_unit)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()


func _screen(at: Vector3) -> Vector2:
	return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(at.x, 0.0, at.z))


func _hold(models: Array, dx_in: float) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for m: ModelInstance in models:
		om._add_to_selection(m.node)
	var at: Vector3 = (models[0] as ModelInstance).node.global_position
	om._start_dragging(_screen(at))
	assert_bool(om._is_dragging).override_failure_message("fixture: nothing was lifted").is_true()
	om._update_drag(_screen(at + Vector3(dx_in * INCH, 0.0, 0.0)))
	await get_tree().create_timer(0.3).timeout


func _last_told(id: int) -> Vector3:
	var told := Vector3.INF
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) != "rpc":
			continue
		var m := str(f["p"].get("m", ""))
		if m != "move_objects_batch_networked" and m != "move_object_networked":
			continue
		var a: Array = f["p"]["a"]
		a = a[0] if a[0] is Array else a
		for i in range(0, a.size() - 3, 4):
			if int(a[i]) == id:
				told = Vector3(a[i + 1], a[i + 2], a[i + 3])
	return told


func test_a_cut_drag_goes_back_on_the_table_that_holds_it() -> void:
	await _table(1)
	var model: ModelInstance = _unit.models[0]
	var from: Vector3 = model.node.global_position
	await _hold([model], 2.0)
	assert_bool(_t.main.object_manager._is_dragging).is_true()
	assert_float(model.node.global_position.distance_to(from) / INCH).is_greater(1.5)
	_t.net.active = false   # the link is gone before the release
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.object_manager._is_dragging).override_failure_message("still held after the link loss").is_false()
	assert_float(model.node.global_position.distance_to(from)).override_failure_message(
		"the cut drag stands at %s, not at %s" % [model.node.global_position, from]).is_less(TOL_M)


@warning_ignore("unused_parameter")
func test_a_held_figure_moved_by_the_other_table_keeps_that_place(how: String, group: bool,
		test_parameters := [["escape", false], ["release", false], ["escape", true], ["release", true]]) -> void:
	await _table(3)
	var held: Array = _unit.models.duplicate() if group else [_unit.models[0]]
	var starts: Array = held.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	await _hold(held, 1.5)
	var pushed: Array = []
	var batch: Array = []
	for i in held.size():
		var m: ModelInstance = held[i]
		var at := Vector3(m.node.global_position.x + (3.0 + i * 0.5) * INCH, (starts[i] as Vector3).y,
				m.node.global_position.z + 0.5 * INCH)
		pushed.append(at)
		batch.append_array([int(m.node.get_meta("network_id")), at.x, at.y, at.z])
	_t.real_net().move_objects_batch_networked(batch)
	for i in held.size():
		assert_float((held[i] as ModelInstance).node.global_position.distance_to(pushed[i])).override_failure_message(
			"the pushed figure did not land").is_less(TOL_M)
	_t.net.wire.clear()
	var lines_before: int = _t.lines.size()
	if how == "escape":
		_t.main.object_manager._cancel_drag()
		await _t.runner.simulate_frames(3)
	else:
		_t.main.object_manager._stop_dragging()
		await _t.runner.simulate_frames(20)
		assert_bool(_t.main.object_manager._is_dragging).is_false()
	assert_int(_t.lines.size()).override_failure_message(
		"%s: the push was logged as the holder's own move: %s" % [how, _t.lines.slice(lines_before)]).is_equal(lines_before)
	for i in held.size():
		var m: ModelInstance = held[i]
		var id := int(m.node.get_meta("network_id"))
		assert_float(m.node.global_position.distance_to(pushed[i])).override_failure_message(
			"%s: the held figure stands at %s, not at the pushed %s" % [how, m.node.global_position, pushed[i]]).is_less(TOL_M)
		var told := _last_told(id)
		assert_float(told.distance_to(pushed[i])).override_failure_message(
			"%s: the other table was told %s, not the pushed %s" % [how, told, pushed[i]]).is_less(TOL_M)
