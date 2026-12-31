extends GdUnitTestSuite
## Online, the winner of a melee, or the owner of a pushed unit, drags loose figures while the host's table waits for the answer, and every step of that drag
## is sent as it goes. A place that is not confirmed was only shown: the figures stand on every table where they stood when
## the question came, whether the player lets the table choose, stays, is gone, or has not answered in time.
## Real: main.tscn, the drag, the keys and both sides of the question. One table plays both sides, one after the other; what
## the guest's side has sent is handed to the host's side in the order in which it was sent.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const HandWounds := preload("res://test/support/hand_wounds_facade.gd")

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


## The question of the host is at the winner's player.
func _asked(kind: String) -> void:
	_ask.call_deferred(kind)
	await _t.runner.simulate_frames(3)
	var asked := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")
	assert_int(asked.size()).is_equal(1)
	_t.net.wire.clear()
	_sit(true)
	RoundHarness.network_command(_t.main, "request_roll", asked[0].p, 2)
	await _t.runner.simulate_frames(3)


## Both sides once more: the question of the host, and the winner's player who drags two inches for it (`drags`).
func _dragged(kind: String, drags := true) -> void:
	await _asked(kind)
	if kind != "push":
		if drags:
			await _t.walk(_winner, 2.0, 0.0, CoreActivation.CAP_ADVANCE)
		return
	for card in _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and c.title == "Place the rest"):
		card.resolve(true)   # "I place"
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the player is not asked").is_false()
	await _hold(2.0, _winner.models.slice(1))   # all but the pushed model
	_t.main.object_manager._stop_dragging()
	await _t.runner.simulate_frames(3)


func _seat_both(lone_hero := false) -> Array:
	_answer = []
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(12.0)
	SoloHarness.instant(_t.main, false)   # a batch table asks no question
	_t.main.object_manager._network_manager = _t.net   # the drag's own messages
	if lone_hero:
		var squad := _t.unit("gf", 2, "Squad", 1, 3, -8.0, 0.0)
		_winner = _t.unit("gf", 2, "Winner", 1, 3, 0.0, 0.0,
			{"name": "Blade", "range_in": 0, "attacks": 3, "count": 1, "rules": []}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(_winner, squad)
		for m: ModelInstance in squad.models:
			HandWounds.remove(_t.main, m)
		for m: ModelInstance in _winner.models:   # where the other table looks for them by their number
			m.node.reparent(_t.main.object_manager)
		await _t.runner.simulate_frames(5)
		assert_int(squad.get_alive_count()).override_failure_message("premise: the squad is dead").is_zero()
		assert_bool(_winner.is_attached()).override_failure_message("premise: the Hero still belongs to the squad").is_true()
	else:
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
	await _until_answered()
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


## R or Shift+R is held when the question is withdrawn, or was let go before. Each table keeps its own figures here: the angle on its way reaches the
## host's, the player's side takes it back in silence, and the host's word brings to both the place and the facing the figures had when the
## question came. A drag alone turns them too, the way they went.
@warning_ignore("unused_parameter")
func test_both_tables_face_the_same_after_a_withdrawal(kind: String, group: bool, held: bool, test_parameters := [["consolidate", false, true],
		["consolidate", true, true], ["step", false, true], ["push", false, true], ["step", false, false]]) -> void:
	await _seat_both()
	var asked := _poses()
	await _dragged(kind)
	var turns := 0 if group else _winner.models.size() - 1   # a group turns around its first figure, and the others keep their facing
	var figure: Node3D = _winner.models[turns].node
	var faced := figure.rotation.y
	_t.net.wire.clear()
	await _hold_a_turn(_winner.models if group else [_winner.models[-1]], group)
	if not held:
		_t.runner.simulate_key_release(KEY_R)
		await _t.runner.simulate_frames(3)
	assert_float(absf(angle_difference(faced, figure.rotation.y))).override_failure_message("fixture: nothing turns").is_greater(0.05)
	var players := _poses()
	var hosts := players.duplicate()   # the host's table: what has reached it
	_deliver(_t.net.wire, hosts)
	assert_float(absf(angle_difference(faced, hosts[turns][1]))).override_failure_message("fixture: no angle has reached the host").is_greater(0.05)
	_t.net.wire.clear()
	_pose(hosts)
	await _the_host_waits_no_longer()
	hosts = _poses()
	var told := _t.net.wire.duplicate()
	_t.net.wire.clear()
	_sit(true)
	_pose(players)
	for f: Dictionary in told:
		if f.t == "request_cancelled":
			RoundHarness.network_command(_t.main, "request_cancelled", f.p, 1)
	players = _poses()
	_deliver(told, players)
	_pose(players)
	_t.runner.simulate_key_release(KEY_R)
	if group:
		_t.runner.simulate_key_release(KEY_SHIFT)
	await _t.runner.simulate_frames(10)
	players = _poses()
	_deliver(_t.net.wire, hosts)
	for i in _stood.size():
		if ObjectManager.is_parked(_winner.models[i].node):
			continue
		for table: Array in [["host", hosts], ["player", players]]:
			assert_float((table[1][i][0] as Vector3).distance_to(_stood[i]) / INCH).override_failure_message("%s: place of figure %d" % [table[0], i]) \
				.is_equal_approx(0.0, 0.01)
			assert_float(absf(angle_difference(asked[i][1], table[1][i][1]))).override_failure_message("%s: figure %d faces another way, %.3f at the host's, %.3f at the player's, %.3f when asked" % [
				table[0], i, hosts[i][1], players[i][1], asked[i][1]]) \
				.is_equal_approx(0.0, 0.001)


## The table that asked is gone, and its last word with it: nobody corrects the player's own figures. They go back there all the same, place and facing.
@warning_ignore("unused_parameter")
func test_the_figures_go_back_when_the_one_who_asked_is_gone(kind: String, turns: bool, test_parameters := [["consolidate", false],
		["consolidate", true], ["step", false], ["push", false]]) -> void:
	await _seat_both()
	var asked := _poses()
	await _dragged(kind)
	if turns:
		await _turn_the_last()
	var players := _poses()
	assert_float(absf(angle_difference(asked[-1][1], players[-1][1]))).override_failure_message("fixture: nothing has turned").is_greater(0.05)
	await _the_host_waits_no_longer()   # one table plays both sides: the host's own way back is over first
	_t.net.wire.clear()
	_sit(true)
	_pose(players)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("fixture: the player is not asked any more").is_false()
	_t.net.command_received.emit("session_ended", {}, 1)
	await _t.runner.simulate_frames(10)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the question stands").is_true()
	_stand_as(asked, _poses(), "player")


## Only who confirms a place keeps the way the figures were turned meanwhile, a turn on the spot too. Whoever stays, or lets the game place them,
## has them back as they were: at the player's before any word of the host, and at the host's.
@warning_ignore("unused_parameter")
func test_only_a_confirmed_place_keeps_the_facing(how: String, kind: String, drags: bool, turns: bool, test_parameters := [
		["Stay", "consolidate", true, false], ["Stay", "consolidate", false, true], ["Stay", "consolidate", true, true],
		["Esc", "push", true, false], ["Esc", "push", true, true], ["Confirm place", "consolidate", false, true]]) -> void:
	await _seat_both()
	var asked := _poses()
	var hosts := asked.duplicate()
	await _dragged(kind, drags)
	if turns:
		await _turn_the_last()
	var turned := _poses()
	assert_float(absf(angle_difference(asked[-1][1], turned[-1][1]))).override_failure_message("fixture: nothing has turned").is_greater(0.05)
	if how == "Esc":
		_t.runner.simulate_key_pressed(KEY_ESCAPE)
	else:
		assert_bool(_t.press_button(how)).override_failure_message("fixture: no button %s" % how).is_true()
	await _t.runner.simulate_frames(10)
	var stand: Array = asked.duplicate()
	if how == "Confirm place":
		stand = range(asked.size()).map(func(i: int) -> Array: return [asked[i][0], turned[i][1]])
	_stand_as(stand, _poses(), "player")
	var sent := _t.net.wire.duplicate()
	_deliver(sent, hosts)
	_t.net.wire.clear()
	_sit(false)
	_pose(hosts)
	for f: Dictionary in sent:
		if f.t == "roll_result":
			RoundHarness.network_command(_t.main, "roll_result", f.p, 2)
	await _t.runner.simulate_frames(20)
	assert_int(_answer.size()).override_failure_message("the host has no answer").is_equal(1)
	_stand_as(stand, _poses(), "host")


## Turned while the question was open, and taken back or not: with the question the turn has left Undo and Redo. A turn from before is still the
## player's to take back.
@warning_ignore("unused_parameter")
func test_undo_and_redo_do_not_turn_the_figures_for_a_question_that_is_over(undone: bool, test_parameters := [[false], [true]]) -> void:
	await _seat_both()
	var last: Node3D = _winner.models[-1].node
	var before := last.rotation.y
	last.rotation.y = before + 0.5
	var nodes: Array[Node3D] = [last]
	_t.main.undo_manager.push(UndoManager.RotateAction.new(nodes, [before] as Array[float], [before + 0.5] as Array[float], _t.net, _t.net.get_my_peer_id()))
	var asked := _poses()
	await _dragged("step")
	await _turn_the_last()
	var turned := last.rotation.y
	if undone:
		_t.runner.simulate_key_pressed(KEY_Z, false, true)
		await _t.runner.simulate_frames(3)
		assert_float(absf(angle_difference(turned, last.rotation.y))).override_failure_message("fixture: the turn is not taken back").is_greater(0.05)
	await _time_is_over("step")
	_pose(asked)
	_t.runner.simulate_key_pressed(KEY_Y, false, true)
	await _t.runner.simulate_frames(5)
	_stand_as(asked, _poses(), "after Redo")
	_t.runner.simulate_key_pressed(KEY_Z, false, true)
	await _t.runner.simulate_frames(5)
	asked[-1] = [asked[-1][0], before]
	_stand_as(asked, _poses(), "after Undo")


## The host's withdrawal comes in the frame in which the player presses "I place": nobody waits for the places any more, and nothing is asked.
func test_a_push_withdrawn_with_the_press_opens_nothing() -> void:
	await _seat_both()
	var rings := func() -> int: return _t.main.find_children("*", "MeshInstance3D", true, false).filter(func(n: MeshInstance3D) -> bool: return n.mesh is TorusMesh).size()
	await _asked("push")
	var before: int = rings.call()
	_t.net.wire.clear()
	await _the_host_waits_no_longer()
	var told := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_cancelled")
	assert_int(told.size()).is_equal(1)
	_sit(true)
	assert_int(_t.main._solo_owner_open.size()).override_failure_message("fixture: no question is open").is_equal(1)
	assert_bool(_t.press_button("I place")).override_failure_message("fixture: no card").is_true()
	RoundHarness.network_command(_t.main, "request_cancelled", told[0].p, 1)
	await _t.runner.simulate_frames(2)
	assert_bool(CoreActivation.replace_pick.is_empty()).override_failure_message("the player may drag for it").is_true()
	assert_int(rings.call()).override_failure_message("a ring stands").is_equal(before)
	assert_dict(_t.main._solo_owner_open).override_failure_message("the question is still open").is_empty()


## A figure of another unit is selected with those that are asked. It does not turn with them, and keeps the Undo of its own last turn. A drag
## of both does not move it either.
@warning_ignore("unused_parameter")
func test_only_the_asked_figures_move_for_the_question(how: String, kind: String, test_parameters := [["R", "consolidate"], ["Shift+R", "consolidate"],
		["Ctrl+R", "consolidate"], ["R", "push"], ["Shift+R", "push"], ["Ctrl+R", "push"], ["drag", "consolidate"], ["drag", "push"]]) -> void:
	await _seat_both()
	var other := _t.unit("gf", 2, "Other", 1, 1, 0.0, 6.0)
	var node: Node3D = other.models[0].node
	node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(3)
	node.rotation.y = 0.5
	var nodes: Array[Node3D] = [node]
	_t.main.undo_manager.push(UndoManager.RotateAction.new(nodes, [0.0] as Array[float], [0.5] as Array[float], _t.net, _t.net.get_my_peer_id()))
	var there := node.global_position
	var asked := _poses()
	await _dragged(kind)   # turned by the way it went, so a quarter turn is not where it stands
	var figure: Node3D = _winner.models[1].node
	var was: Array = _poses()[1]
	var three: Array = [_winner.models[2], _winner.models[1], other.models[0]]
	match how:
		"drag":
			await _hold(0.5, three)
			_t.main.object_manager._stop_dragging()
		"Ctrl+R":
			_t.main.object_manager._deselect_all()
			for m: ModelInstance in three:
				_t.main.object_manager._add_to_selection(m.node)
			_t.runner.simulate_key_pressed(KEY_R, false, true)
		_:
			await _hold_a_turn(three, how == "Shift+R")
			_t.runner.simulate_key_release(KEY_R)
			if how == "Shift+R":
				_t.runner.simulate_key_release(KEY_SHIFT)
	await _t.runner.simulate_frames(5)
	_t.runner._last_input_event = null   # the runner gives every later key the Shift of the last one
	var way: Vector3 = figure.global_position - was[0]   # on the table: let go, a figure still sinks
	var turned := maxf(Vector2(way.x, way.z).length() / INCH, absf(angle_difference(was[1], figure.rotation.y)))
	print("TOGETHER %s %s: asked %.3f, other %.2f in, %.3f rad" % [how, kind, turned, node.global_position.distance_to(there) / INCH, node.rotation.y])
	assert_float(node.global_position.distance_to(there) / INCH).override_failure_message("the other figure has moved").is_equal_approx(0.0, 0.01)
	assert_float(node.rotation.y).override_failure_message("the other figure has turned").is_equal_approx(0.5, 0.001)
	if how != "drag":
		assert_float(turned).override_failure_message("the asked figure does not turn").is_greater(0.02)
	if kind == "push":
		_t.runner.simulate_key_pressed(KEY_ESCAPE)
	else:
		assert_bool(_t.press_button("Stay")).is_true()
	await _t.runner.simulate_frames(10)
	_stand_as(asked, _poses(), "player")
	_t.runner.simulate_key_pressed(KEY_Z, false, true)
	await _t.runner.simulate_frames(5)
	assert_float(node.rotation.y).override_failure_message("its own last turn is not taken back").is_equal_approx(0.0, 0.001)
	_stand_as(asked, _poses(), "after Undo")


## Each figure stands and faces as in `right`.
func _stand_as(right: Array, poses: Array, table: String) -> void:
	for i in right.size():
		assert_float((poses[i][0] as Vector3).distance_to(right[i][0]) / INCH).override_failure_message("%s: place of figure %d" % [table, i]) \
			.is_equal_approx(0.0, 0.01)
		assert_float(absf(angle_difference(right[i][1], poses[i][1]))).override_failure_message("%s: figure %d faces %.3f, not %.3f" % [
			table, i, poses[i][1], right[i][1]]).is_equal_approx(0.0, 0.001)


## R (`group`: Shift+R) is held on `models`, and the mouse goes on.
func _hold_a_turn(models: Array, group := false) -> void:
	_t.main.object_manager._deselect_all()
	for m: ModelInstance in models:
		_t.main.object_manager._add_to_selection(m.node)
	if group:
		_t.runner.simulate_key_press(KEY_SHIFT)
	_t.runner.simulate_key_press(KEY_R)
	await _t.runner.simulate_frames(3)
	Boot.motion_canvas(_t.main.get_viewport(), Vector2(900, 300))
	await get_tree().create_timer(0.4).timeout


func _turn_the_last() -> void:
	var node: Node3D = _winner.models[-1].node
	var faced := node.rotation.y
	await _hold_a_turn([_winner.models[-1]])
	_t.runner.simulate_key_release(KEY_R)
	await _t.runner.simulate_frames(3)
	assert_float(absf(angle_difference(faced, node.rotation.y))).override_failure_message("fixture: R turns nothing").is_greater(0.05)


func _the_host_waits_no_longer() -> void:
	_sit(false)
	_t.main._owner_requests_instance().timeout_s = 0.0
	await _until_answered()


## The table that asks looks every 0.1 seconds whether its question still stands: that is no number of frames.
func _until_answered() -> void:
	var until := Time.get_ticks_msec() + 5000
	while _answer.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _poses() -> Array:
	return _winner.models.map(func(m: ModelInstance) -> Array: return [m.node.global_position, m.node.rotation.y])


func _pose(poses: Array) -> void:
	for i in poses.size():
		_winner.models[i].node.global_position = poses[i][0]
		_winner.models[i].node.rotation.y = poses[i][1]


## The places and angles of `frames`, in their order, arrive at a table where the figures stand as in `poses`.
func _deliver(frames: Array, poses: Array) -> void:
	for f: Dictionary in frames:
		var kind := str(f.p.get("m")) if f.p is Dictionary else ""
		var wide := 4 if kind == "move_objects_batch_networked" else 2 if kind == "rotate_objects_batch_networked" else 0
		for i in (f.p.a[0] as Array).size() / wide if wide > 0 else 0:
			var row: Array = f.p.a[0].slice(i * wide, (i + 1) * wide)
			for k in poses.size():
				if int(_winner.models[k].node.get_meta("network_id", -1)) == int(row[0]):
					poses[k] = [Vector3(row[1], row[2], row[3]), poses[k][1]] if wide == 4 else [poses[k][0], row[1]]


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


## The other table's word that a figure has fallen: it lies beside the table here too. Returns where.
func _falls(gone: ModelInstance) -> Vector3:
	_t.net.sync_model_wounds(_winner.unit_id, gone.model_index, 0, false)
	await _t.runner.simulate_frames(10)
	assert_bool(gone.is_alive).is_false()
	assert_bool(ObjectManager.is_parked(gone.node)).override_failure_message("fixture: it is not beside the table").is_true()
	return gone.node.global_position


## Enter after a figure has fallen: the others' places are the answer, and the one beside the table has none in it.
func test_a_fallen_figure_has_no_place_in_the_answer() -> void:
	await _seat_both()
	await _dragged("consolidate")
	var gone: ModelInstance = _winner.models[1]
	var beside: Vector3 = await _falls(gone)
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


## The attack is open until this question is answered, so Delete takes no figure off yet: every figure stays where the player has put it, a drag
## that is still held goes back to where it was picked up, and the answer names every place. Right after the answer the figure can go.
func test_delete_waits_for_the_answer(kind: String, held: bool, test_parameters := [["consolidate", false], ["consolidate", true], ["step", false]]) -> void:
	await _seat_both()
	await _dragged(kind)
	var put := _spots()
	var om: Node3D = _t.main.object_manager
	var pick := func() -> void:
		om._deselect_all()
		om._add_to_selection(_winner.models[1].node)
	if held:
		await _hold(0.5)
	else:
		pick.call()
	_t.runner.simulate_key_pressed(KEY_DELETE)
	await _t.runner.simulate_frames(10)
	assert_int(_winner.get_alive_count()).override_failure_message("a figure went under the open question").is_equal(3)
	assert_bool(_t.toast_shows("Wounds can be changed by hand once this attack is done.")).override_failure_message("nobody says why").is_true()
	assert_bool(om._is_dragging).override_failure_message("the drag goes on").is_false()
	assert_float(_off(put)).override_failure_message("the figures do not stand where they were put").is_equal_approx(0.0, 0.01)
	_t.net.wire.clear()
	_t.runner.simulate_key_pressed(KEY_ENTER)
	await _t.runner.simulate_frames(10)
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).is_equal(1)
	var slots := Array(str(replies[0].p["faces"][0]).split(";")).map(func(spot: String) -> String: return spot.get_slice(":", 0))
	assert_array(slots).override_failure_message("the places in the answer: %s" % [slots]).contains_exactly(["0", "1", "2"])
	pick.call()
	_t.runner.simulate_key_pressed(KEY_DELETE)
	await _t.runner.simulate_frames(10)
	assert_int(_winner.get_alive_count()).override_failure_message("still refused after the answer").is_equal(2)


## A figure that has fallen while the question is open lies beside the table. No way back brings it onto the table again.
func test_a_fallen_figure_stays_beside_the_table() -> void:
	await _seat_both()
	await _dragged("step")
	var gone: ModelInstance = _winner.models[2]
	var beside: Vector3 = await _falls(gone)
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

## A lone joined Hero after the squad dies is restored the same way when no place is answered.
func test_a_place_only_shown_goes_back_for_a_lone_joined_hero(how: String, test_parameters := [["lost"], ["escape"]]) -> void:
	var stood: Array = await _seat_both(true)
	await _dragged("consolidate")
	assert_float(_off(stood)).override_failure_message("the guest's drag did not move the lone Hero").is_equal_approx(2.0, 0.1)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(10)
	var shown := _batches()
	var replies := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(replies.size()).is_equal(1)
	assert_float(_off(stood)).override_failure_message("the guest's own table keeps the place").is_equal_approx(0.0, 0.01)
	_t.net.wire.clear()
	_sit(false)
	assert_array(shown).is_not_empty()
	for batch: Array in shown:
		_t.real_net().move_objects_batch_networked(batch)
	assert_float(_off(stood)).override_failure_message("the host's side never saw the drag").is_equal_approx(2.0, 0.1)
	if how == "lost":
		_t.guest_leaves()
	else:
		RoundHarness.network_command(_t.main, "roll_result", replies[0].p, 2)
	for i in 200:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	await _t.runner.simulate_frames(20)
	assert_array(_answer).contains_exactly([""])
	assert_float(_off(stood)).override_failure_message("a place only shown stays on the host's table").is_equal_approx(0.0, 0.01)
