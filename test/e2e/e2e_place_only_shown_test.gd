extends GdUnitTestSuite
## Online, the winner of a melee, or the owner of a pushed unit, drags loose figures while the host's table waits for the answer, and every step of that drag
## is sent as it goes. A place that is not confirmed was only shown: the figures stand on every table where they stood when
## the question came, whether the player lets the table choose, stays, is gone, or has not answered in time.
## Real: main.tscn, the drag, the keys and both sides of the question. One table plays both sides, one after the other; what
## the guest's side has sent is handed to the host's side in the order in which it was sent.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const INCH := 0.0254

var _t: SkirmishTable
var _winner: GameUnit
var _answer: Array = []
var _stood: Array = []   # where the winner stands when the question comes


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## This table is the host's (player 1), or the guest's (player 2) who owns the winner.
func _sit(guest: bool) -> void:
	_t.net.is_host = not guest
	_t.net.my_slot = 2 if guest else 1
	_t.net.peer_to_slot = {1: 2, 2: 1} if guest else {1: 1, 2: 2}
	_t.net.slot_to_peer = {2: 1, 1: 2} if guest else {1: 1, 2: 2}


func _ask(kind: String) -> void:
	var id := "push_replace:" if kind == "push" else "post_melee:"
	_answer.append(await SoloHarness.owner_choice(_t.main, _winner, id + _winner.unit_id + (":step" if kind == "step" else ""),
		{"consolidate": ["3", "consolidate"], "step": ["3", "step", "Hit & Run Fighter"], "push": ["pushed:0"]}[kind], {}))


func _spots() -> Array:
	return _winner.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


## The farthest a figure stands from `spots`, in inches on the table.
func _off(spots: Array) -> float:
	var far := 0.0
	for i in spots.size():
		var way: Vector3 = _winner.models[i].node.global_position - spots[i]
		far = maxf(far, Vector2(way.x, way.z).length() / INCH)
	return far


func _batches() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.p is Dictionary and f.p.get("m") == "move_objects_batch_networked").map(func(f: Dictionary) -> Array: return f.p.a[0])


## A drag of `x` inches that is not let go.
func _hold(x: float, models: Array = _winner.models) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for m: ModelInstance in models:
		om._add_to_selection(m.node)
	var a: Vector3 = models[0].node.global_position
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._start_dragging(cam.unproject_position(Vector3(a.x, 0.0, a.z)))
	om._update_drag(cam.unproject_position(Vector3(a.x + x * INCH, 0.0, a.z)))
	await _t.runner.simulate_frames(10)


## Both sides once more: the question of the host, and the winner's player who drags two inches for it.
func _dragged(kind: String) -> void:
	_ask.call_deferred(kind)
	await _t.runner.simulate_frames(3)
	var asked := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")
	assert_int(asked.size()).is_equal(1)
	_t.net.wire.clear()
	_sit(true)
	RoundHarness.network_command(_t.main, "request_roll", asked[0].p, 2)
	await _t.runner.simulate_frames(3)
	if kind != "push":
		await _t.walk(_winner, 2.0, 0.0, CoreActivation.CAP_ADVANCE)
		return
	for card in _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and c.title == "Place the rest"):
		card.resolve(true)   # "I place"
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the player is not asked").is_false()
	await _hold(2.0, _winner.models.slice(1))   # all but the pushed model
	_t.main.object_manager._stop_dragging()
	await _t.runner.simulate_frames(3)


func _seat_both() -> Array:
	_answer = []
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(12.0)
	SoloHarness.instant(_t.main, false)   # a batch table asks no question
	_t.main.object_manager._network_manager = _t.net   # the drag's own messages
	_winner = _t.unit("gf", 2, "Winner", 3, 1, 0.0, 0.0)
	for m: ModelInstance in _winner.models:   # where the other table looks for them by their number
		m.node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(4)
	_stood = _spots()
	return _stood


## The host's table is replaced while the question is open: the old places are nobody's any more. They are neither set nor sent,
## for a loaded table has figures with the same numbers.
func test_a_replaced_table_does_not_get_the_old_places() -> void:
	var stood: Array = await _seat_both()
	await _dragged("consolidate")
	_t.runner.simulate_key_pressed(KEY_ESCAPE)   # one table plays both sides: the player's own question is over first
	await _t.runner.simulate_frames(10)
	var shown := _batches()
	_t.net.wire.clear()
	_sit(false)
	for batch: Array in shown:
		_t.real_net().move_objects_batch_networked(batch)
	assert_float(_off(stood)).override_failure_message("the host's side never saw the drag").is_equal_approx(2.0, 0.1)
	assert_array(_answer).is_empty()
	ReplacedTable.replace_table(_t.main)
	await _t.runner.simulate_frames(10)
	assert_array(_answer).contains_exactly([""])
	assert_array(_batches()).override_failure_message("the old places went to every table").is_empty()
	assert_float(_off(stood)).override_failure_message("the old places are set on another table").is_equal_approx(2.0, 0.1)


## The host waits no longer: the question ends at its table, and what it sends for that is handed to the player's side in its order.
func _time_is_over(kind: String, lets_go := false) -> void:
	_t.net.wire.clear()
	_sit(false)
	_t.main._owner_requests_instance().timeout_s = 0.0
	for i in 200:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	assert_array(_answer).contains_exactly(["stay" if kind == "step" else ""])
	var told := _t.net.wire.duplicate()
	assert_array(told.filter(func(f: Dictionary) -> bool: return f.t == "request_cancelled")).has_size(1)
	_t.net.wire.clear()
	_sit(true)
	for f: Dictionary in told:
		if f.t == "request_cancelled":
			if lets_go:   # in the same moment
				_t.main.object_manager._stop_dragging()
			RoundHarness.network_command(_t.main, "request_cancelled", f.p, 1)
			for i in _stood.size():
				var node: Node3D = _winner.models[i].node
				if not ObjectManager.is_parked(node):
					assert_float(node.global_position.distance_to(_stood[i]) / INCH) \
						.override_failure_message("a place only shown waits for the host's word").is_equal_approx(0.0, 0.01)
		elif f.p is Dictionary and f.p.get("m") == "move_objects_batch_networked":
			_t.real_net().move_objects_batch_networked(f.p.a[0])
	await _t.runner.simulate_frames(10)


## The time runs out while the player still holds the figures: the question closes there, and nothing can be dragged for it.
@warning_ignore("unused_parameter")
func test_a_question_out_of_time_takes_the_drag_with_it(kind: String, test_parameters := [["consolidate"], ["step"], ["push"]]) -> void:
	var stood: Array = await _seat_both()
	await _dragged(kind)
	await _hold(0.8)
	assert_bool(_t.main.object_manager._is_dragging).is_true()
	assert_float(_off(stood)).override_failure_message("nothing is held").is_greater(2.3)
	await _time_is_over(kind)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the player may still drag for it").is_true()
	assert_bool(_t.main.object_manager._is_dragging).override_failure_message("the drag goes on").is_false()
	assert_float(_off(stood)).override_failure_message("a place only shown stays").is_equal_approx(0.0, 0.01)
	assert_array(_batches()).override_failure_message("the player's side has sent a place after the host's word").is_empty()


## The figures stand two inches above the table and are let go over the table just when the question is withdrawn. They are back at once, and no
## later frame lowers them.
func test_a_withdrawn_question_ends_the_lowering(kind: String, test_parameters := [["consolidate"], ["step"], ["push"]]) -> void:
	await _seat_both()
	for m: ModelInstance in _winner.models:
		m.node.global_position.y = 2.0 * INCH
	_stood = _spots()
	await _dragged(kind)
	await _hold(0.8)
	await _time_is_over(kind, true)
	await get_tree().create_timer(0.3).timeout
	for i in _stood.size():
		assert_float((_winner.models[i].node as Node3D).global_position.distance_to(_stood[i]) / INCH).override_failure_message("figure %d stands at %s, not at %s" % [
			i, _winner.models[i].node.global_position, _stood[i]]).is_equal_approx(0.0, 0.01)


## Let go twice, then the time runs out: Ctrl+Z does not lead back to the first of the two places.
func test_ctrl_z_does_not_bring_a_place_back_after_the_time() -> void:
	var stood: Array = await _seat_both()
	await _dragged("step")
	await _t.walk(_winner, 0.5, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_off(stood)).is_equal_approx(2.5, 0.1)
	await _time_is_over("step")
	assert_float(_off(stood)).is_equal_approx(0.0, 0.01)
	_t.runner.simulate_key_pressed(KEY_Z, false, true)
	await _t.runner.simulate_frames(10)
	assert_float(_off(stood)).override_failure_message("a place only shown is back").is_equal_approx(0.0, 0.01)
	assert_array(_batches()).override_failure_message("a place only shown went to every table").is_empty()


## Enter while the figures are held: they are put down there, that is the answer, and nothing of the drag comes after it.
func test_enter_puts_down_what_is_held() -> void:
	var stood: Array = await _seat_both()
	await _dragged("consolidate")
	await _hold(0.8)
	_t.net.wire.clear()
	_t.runner.simulate_key_pressed(KEY_ENTER)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main.object_manager._is_dragging).override_failure_message("the drag goes on after the answer").is_false()
	_t.runner.simulate_mouse_move(Vector2(40.0, 40.0))
	await _t.runner.simulate_frames(10)
	var names: Array = _t.net.wire.map(func(f: Dictionary) -> String: return str(f.p.get("m", f.t)) if f.p is Dictionary else str(f.t))
	assert_int(names.count("roll_result")).is_equal(1)
	assert_int(names.rfind("move_objects_batch_networked")).override_failure_message("a step went out after the answer: %s" % [names]) \
		.is_less(names.find("roll_result"))
	var spot := str(_t.net.wire[names.find("roll_result")].p["faces"][0])
	assert_str(spot).starts_with("0:")
	assert_float((float(spot.get_slice(":", 1).get_slice(",", 0)) - stood[0].x) / INCH).is_equal_approx(2.8, 0.1)


## Enter after a figure was removed: the others' places are the answer, and the one beside the table has none in it.
func test_a_removed_figure_has_no_place_in_the_answer() -> void:
	await _seat_both()
	await _dragged("consolidate")
	var gone: ModelInstance = _winner.models[1]
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection(gone.node)
	_t.runner.simulate_key_pressed(KEY_DELETE)
	await _t.runner.simulate_frames(10)
	assert_bool(gone.is_alive).is_false()
	var beside: Vector3 = gone.node.global_position
	_t.net.wire.clear()
	_t.runner.simulate_key_pressed(KEY_ENTER)
	await _t.runner.simulate_frames(10)
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).is_equal(1)
	var slots := Array(str(replies[0].p["faces"][0]).split(";")).map(func(s: String) -> String: return s.get_slice(":", 0))
	assert_array(slots).override_failure_message("the places in the answer: %s" % [slots]).contains_exactly(["0", "2"])
	assert_vector(gone.node.global_position).is_equal(beside)


## A figure of the unit is gone for good when the owner of a pushed unit lets the table choose, or confirms the places of the
## others: the question is still answered.
@warning_ignore("unused_parameter")
func test_a_push_is_answered_when_a_figure_is_gone(key: Key, test_parameters := [[KEY_ESCAPE], [KEY_ENTER]]) -> void:
	var stood: Array = await _seat_both()
	await _dragged("push")
	_t.net.wire.clear()
	_t.main.object_manager._deselect_all()
	_winner.models[2].node.free()
	_t.runner.simulate_key_pressed(key)
	await _t.runner.simulate_frames(10)
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).override_failure_message("the question has no answer").is_equal(1)
	var slots := Array(str(replies[0].p["faces"][0]).split(";")).map(func(s: String) -> String: return s.get_slice(":", 0))
	assert_array(slots).contains_exactly(["auto"] if key == KEY_ESCAPE else ["1"])
	var until := Time.get_ticks_msec() + 3000   # let go, it still sinks onto the table
	while _winner.models[1].node.global_position.distance_to(stood[1]) > 0.001 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_vector(_winner.models[1].node.global_position).is_equal_approx(stood[1], Vector3.ONE * 0.001)


## Delete while the mouse still holds the figures: they are let go and removed, and the end of the question brings none back.
func test_what_is_removed_while_held_stays_beside_the_table() -> void:
	await _seat_both()
	await _dragged("consolidate")
	await _hold(0.5)
	_t.runner.simulate_key_pressed(KEY_DELETE)
	await _t.runner.simulate_frames(10)
	assert_bool(_winner.models.any(func(m: ModelInstance) -> bool: return m.is_alive)).is_false()
	assert_bool(_t.main.object_manager._is_dragging).override_failure_message("the drag goes on").is_false()
	var beside := _spots()
	await _time_is_over("consolidate")
	assert_float(_off(beside)).override_failure_message("a removed figure is back on the table").is_equal_approx(0.0, 0.01)


## A figure the player removes while the question is open lies beside the table. No way back brings it onto the table again.
func test_a_removed_figure_stays_beside_the_table() -> void:
	await _seat_both()
	await _dragged("step")
	var gone: ModelInstance = _winner.models[2]
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection(gone.node)
	_t.runner.simulate_key_pressed(KEY_DELETE)
	await _t.runner.simulate_frames(10)
	assert_bool(gone.is_alive).is_false()
	var beside: Vector3 = gone.node.global_position
	_t.net.wire.clear()
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(10)
	assert_vector(gone.node.global_position).override_failure_message("it is back at the player's table").is_equal(beside)
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).is_equal(1)
	_t.net.wire.clear()
	_sit(false)
	RoundHarness.network_command(_t.main, "roll_result", replies[0].p, 2)
	await _t.runner.simulate_frames(20)
	assert_array(_answer).contains_exactly(["stay"])
	assert_vector(gone.node.global_position).override_failure_message("it is back at the host's table").is_equal(beside)
	var told := _batches()
	assert_array(told).is_not_empty()
	assert_bool(told.any(func(b: Array) -> bool: return int(gone.node.get_meta("network_id")) in range(0, b.size(), 4).map(func(i: int) -> int: return int(b[i])))) \
		.override_failure_message("its place went to every table").is_false()


@warning_ignore("unused_parameter")
func test_a_place_only_shown_goes_back(how: String, kind: String, test_parameters := [["lost", "consolidate"],
		["escape", "consolidate"], ["lost", "step"], ["escape", "step"], ["enter", "consolidate"], ["lost", "push"], ["escape", "push"]]) -> void:
	var stood: Array = await _seat_both()
	await _dragged(kind)
	assert_float(_off(stood)).override_failure_message("the guest's drag did not move the figures").is_equal_approx(2.0, 0.1)
	_t.runner.simulate_key_pressed(KEY_ENTER if how == "enter" else KEY_ESCAPE)
	await _t.runner.simulate_frames(10)
	var shown := _batches()
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).is_equal(1)
	assert_float(_off(stood)).override_failure_message("the guest's own table keeps the place").is_equal_approx(0.0, 0.01)
	# the host's side: the steps of the drag, then the answer or the lost link
	_t.net.wire.clear()
	_sit(false)
	assert_array(shown).is_not_empty()
	for batch: Array in shown:
		_t.real_net().move_objects_batch_networked(batch)
	var there := _off(stood)
	if how == "lost":
		_t.guest_leaves()
	else:
		RoundHarness.network_command(_t.main, "roll_result", replies[0].p, 2)
	for i in 200:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	await _t.runner.simulate_frames(20)
	print("SHOWN %s %s: %d batches, %.2f in, answer %s, then %.2f in" % [how, kind, shown.size(), there, _answer, _off(stood)])
	if how == "enter":
		assert_str(str(_answer[0])).starts_with("0:")
		return
	assert_float(there).override_failure_message("the host's side never saw the drag").is_equal_approx(2.0, 0.1)
	assert_array(_answer).contains_exactly(["stay" if kind == "step" else "auto" if [how, kind] == ["escape", "push"] else ""])
	assert_float(_off(stood)).override_failure_message("a place only shown stays on the host's table").is_equal_approx(0.0, 0.01)
	var told := _batches()
	assert_array(told).override_failure_message("a third table is not told").is_not_empty()
