extends GdUnitTestSuite
## A piece is held in a drag when the other player starts to load: input is blocked from then on, the release of the button
## too. The piece goes back to where it was picked up, on both tables, and does not follow the mouse later.
## Real: the main scene, NmlCore, the drag machine, the busy message and its signal. Constructed: the units, a recording
## network, the mouse events.

const INCH := 0.0254
const TOL_M := 0.001   # 1 mm
const PEER := 2


func test_what_is_held_goes_back_when_the_other_player_loads(block: bool, test_parameters := [[true], [false]]) -> void:
	var t: SkirmishTable = await SkirmishTable.boot(self, "O")
	var system := "aofr" if block else "gf"
	var unit := t.unit(system, 1, "Mine", 10 if block else 1, 1, 0.0, -12.0, {})
	t.unit(system, 2, "Foe", 1, 1, 0.0, 14.0)
	var held: Node3D = unit.models[0].node
	if block:
		unit.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
		held = t.main.opr_army_manager.form_regiment(unit).tray
	var om: Node3D = t.main.object_manager
	om._network_manager = t.net
	t.net.session_busy_changed.connect(t.main._on_session_busy_changed)
	assert_bool(await t.start(unit)).override_failure_message("fixture: the activation did not open").is_true()
	var from := held.global_position
	om._deselect_all()
	om._add_to_selection(held)
	om._start_dragging(_screen(t, from))
	om._update_drag(_screen(t, from + Vector3(3.0 * INCH, 0.0, 0.0)))
	assert_float(held.global_position.distance_to(from)).override_failure_message("fixture: nothing is held").is_greater(2.0 * INCH)
	t.net.wire.clear()

	t.net.connected_peers.append(PEER)
	t.net._set_remote_peer_busy(PEER, true)
	om._unhandled_input(_button(t, from, false))
	t.net._set_remote_peer_busy(PEER, false)
	om._input(_motion(t, from + Vector3(6.0 * INCH, 0.0, 0.0)))
	assert_bool(om._is_dragging).override_failure_message("still held, with no button pressed").is_false()
	assert_float(held.global_position.distance_to(from)).override_failure_message("own table").is_less(TOL_M)
	var told := _last_told(t, int(held.get_meta("network_id")))
	assert_float(told.distance_to(from)).override_failure_message("the other table was told %s, not %s" % [told, from]).is_less(TOL_M)
	om._network_manager = t.real_net()
	t.teardown()


func _screen(t: SkirmishTable, at: Vector3) -> Vector2:
	return t.main.get_viewport().get_camera_3d().unproject_position(Vector3(at.x, 0.0, at.z))


func _button(t: SkirmishTable, at: Vector3, pressed: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = _screen(t, at)
	return ev


func _motion(t: SkirmishTable, at: Vector3) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.position = _screen(t, at)
	return ev


## The last place the other table was told for the piece `id`.
func _last_told(t: SkirmishTable, id: int) -> Vector3:
	var told := Vector3.INF
	for f: Dictionary in t.net.wire:
		if str(f["t"]) == "rpc" and str(f["p"]["m"]) in ["move_object_networked", "move_objects_batch_networked"]:
			var a: Array = f["p"]["a"]
			a = a[0] if a[0] is Array else a
			for i in range(0, a.size(), 4):
				if int(a[i]) == id:
					told = Vector3(a[i + 1], a[i + 2], a[i + 3])
	return told
