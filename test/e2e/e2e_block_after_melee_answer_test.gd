extends GdUnitTestSuite
## After a melee a Regiments block is asked as ONE: the player drags its tray or turns it, and the answer carries the
## block's new pose instead of one spot per model. The core decides whether that step is legal, not the table.
## Real: main.tscn, a tray formed by the army manager, the object manager's drag, the card's question.

const AutosaveRecorder := preload("res://test/support/autosave_recorder.gd")
const INCH := 0.0254
const HINTS := ["3", "consolidate", "block"]

var _t: SkirmishTable
var _squad: GameUnit
var _tray: RegimentTray
var _answer: Array = []
var _enforce := false


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true   # a player's table: the drag stops at what is allowed

func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null


func _ask(hints: Array = HINTS) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_squad = _t.unit("aofr", 1, "Block", 10, 1, 0.0, 0.0)
	for m: ModelInstance in _squad.models:
		m.node.add_to_group("miniature")
	_squad.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_squad).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	_answer = []
	_keep(hints)   # runs on to its first wait
	await _t.runner.simulate_frames(2)


func _keep(hints: Array) -> void:
	_answer.append(await CoreActivation.pick_post_melee(_t.main, _squad, hints))


func _confirm(done := true) -> String:
	CoreActivation.finish_replace_pick(done)
	for i in 6:
		await _t.runner.simulate_frames(1)
	assert_int(_answer.size()).is_equal(1)
	return str(_answer[0]) if not _answer.is_empty() else "?"


## [facing rad, anchor x, anchor z] of a `pose:` answer.
func _pose(answer: String) -> Array:
	assert_str(answer).starts_with("pose:")
	var parts := answer.trim_prefix("pose:").replace(";", ",").split(",")
	return [float(parts[0]), float(parts[1]), float(parts[2])] if parts.size() == 3 else [0.0, 0.0, 0.0]


func _stands() -> Array:
	return [_tray.global_transform, _squad.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)]


func _assert_unmoved(was: Array) -> void:
	assert_bool(_tray.global_transform.is_equal_approx(was[0])).override_failure_message("the tray stayed moved").is_true()
	for i in _squad.models.size():
		var node: Node3D = (_squad.models[i] as ModelInstance).node
		assert_bool(node.global_position.is_equal_approx(was[1][i])).override_failure_message("model %d stayed moved" % i).is_true()


func test_a_dragged_block_answers_with_its_pose_and_goes_back() -> void:
	await _ask()
	var was := _stands()
	var old := _tray.core_pose()
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := _tray.global_position * Vector3(1, 0, 1)
	om._deselect_all()
	om._add_to_selection(_tray)
	om._start_dragging(cam.unproject_position(at))
	for i in 4:
		om._update_drag(cam.unproject_position(at + Vector3(0, 0, 5) * INCH * (i + 1) / 4.0))
		await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	var pose := _pose(await _confirm())
	var gone := Vector2(pose[1] - (old["anchor"] as Vector3).x, pose[2] - (old["anchor"] as Vector3).z) / INCH
	assert_float(gone.length()).override_failure_message("moved %.2f in" % gone.length()).is_between(2.5, 3.01)
	assert_float(pose[0]).is_equal_approx(float(old["facing"]), 0.001)
	_assert_unmoved(was)


func test_a_turned_block_answers_with_the_new_facing() -> void:
	await _ask()
	var was := _stands()
	var old := _tray.core_pose()
	_tray.rotation.y += PI * 0.5
	var turned := _tray.core_pose()
	var pose := _pose(await _confirm())
	assert_float(angle_difference(float(old["facing"]), pose[0])).is_equal_approx(PI * 0.5, 0.001)
	assert_float(pose[1]).is_equal_approx((turned["anchor"] as Vector3).x, 0.001)
	assert_float(pose[2]).is_equal_approx((turned["anchor"] as Vector3).z, 0.001)
	_assert_unmoved(was)


func test_confirming_an_untouched_block_stays() -> void:
	await _ask()
	var old := _tray.core_pose()
	var pose := _pose(await _confirm())
	assert_float(pose[0]).is_equal_approx(float(old["facing"]), 0.001)
	assert_float(pose[1]).is_equal_approx((old["anchor"] as Vector3).x, 0.001)


## Without an answer the block is left to the computer: "" would be asked again, up to the runner's step limit.
func test_esc_leaves_the_block_to_the_computer() -> void:
	await _ask()
	assert_str(await _confirm(false)).is_equal("auto")


func test_a_discarded_question_leaves_the_block_to_the_computer() -> void:
	await _ask()
	CoreActivation.replace_pick = {}   # what a load or a teardown does to the open question
	for i in 6:
		await _t.runner.simulate_frames(1)
	assert_array(_answer).contains_exactly(["auto"])


func test_an_owner_who_is_gone_leaves_the_block_to_the_computer() -> void:
	_t = await SkirmishTable.boot(self, "O")   # online, nobody sits in player 2's seat
	var theirs := _t.unit("aofr", 2, "Theirs", 5, 1, 0.0, 0.0)
	var id := "post_melee:%s" % theirs.unit_id
	assert_str(await _t.main._owner_choice(theirs, id, HINTS, "post-melee move")).is_equal("auto")
	assert_str(await _t.main._owner_choice(theirs, id, ["3", "consolidate"], "post-melee move")).is_equal("")


## A block with one survivor turns about his own centre, so no model position says that it turned. The pose the core
## hands back with the landing turns the block at the host, and the guest gets it in one reliable tray update.
func test_a_turned_survivor_lands_facing_the_new_way_at_host_and_guest() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var last := _t.unit("aofr", 1, "Last", 1, 1, 0.0, 0.0)
	last.unit_properties["regiment_mode"] = true
	var tray := _t.main.opr_army_manager.form_regiment(last).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	var model := last.models[0] as ModelInstance
	var old := tray.core_pose()
	var stood := tray.global_transform
	var centre := model.node.global_position
	var yaw := float(old["facing"]) + PI * 0.5
	var at := Vector3(tray.global_position.x, (old["anchor"] as Vector3).y, tray.global_position.z)
	var pose := {"unit": last.unit_id, "facing": yaw,
		"anchor": at + Vector3(sin(yaw), 0.0, cos(yaw)) * tray.front_edge_offset(last)}
	_t.net.wire.clear()
	await CoreActivation.land_step(_t.main, last, [{"unit": last.unit_id, "moved_to": [centre], "models": [], "pose": pose}],
		[{"model": model, "at": centre}], {})
	_assert_turned(tray, model, yaw, centre, "host")
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_regiment_pose")
	assert_int(sent.size()).is_equal(1)
	if sent.size() != 1:
		return
	tray.global_transform = stood   # the guest's table: the block still stands the old way
	_t.net.sync_regiment_pose.callv(sent[0]["p"]["a"])
	_assert_turned(tray, model, yaw, centre, "guest")


func _assert_turned(tray: RegimentTray, model: ModelInstance, yaw: float, centre: Vector3, where: String) -> void:
	assert_float(absf(angle_difference(float(tray.core_pose()["facing"]), yaw))).override_failure_message("%s: not turned" % where).is_less(0.001)
	assert_float(model.node.global_position.distance_to(centre)).override_failure_message("%s: the survivor moved" % where).is_less(0.0001)


## The drag itself was already sent to the other table. Taking the block back has to be sent too, or that table keeps
## the dragged block whenever the step then lands nothing (Esc with nothing to turn to, a refused step).
func test_the_other_table_gets_a_dragged_block_back() -> void:
	var stood := await _dragged_at_the_host()
	_t.net.wire.clear()
	assert_str(await _confirm(false)).is_equal("auto")
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_regiment_pose")
	assert_int(sent.size()).override_failure_message("the other table keeps the drag").is_equal(1)
	if sent.size() == 1:
		assert_float((sent[0]["p"]["a"][1] as Vector3).distance_to(stood)).is_less(0.001)


## The block is shown two inches ahead for a guest's attack when the host's autosave is due: it is written after the guest's
## End, with the block at its place.
func test_an_autosave_waits_while_a_block_is_shown() -> void:
	var start := {"unit": "theirs", "nr": 1}
	var stood := await _dragged_at_the_host(start)
	var saves := AutosaveRecorder.attach(_t.main, func() -> float: return _tray.global_position.distance_to(stood))
	assert_float(_tray.global_position.distance_to(stood)).override_failure_message("fixture: not dragged").is_greater(INCH)
	saves.tick()
	await _t.runner.simulate_frames(5)
	assert_array(saves.written).override_failure_message("written with the block where it is only shown").is_empty()
	assert_str(await _confirm(false)).is_equal("auto")
	assert_array(saves.written).override_failure_message("written before the guest's End").is_empty()
	_t.net.command_received.emit("activation_start", {"over": 1, "table": _t.net.table_number.wire()}, 2)
	await _t.runner.simulate_frames(5)
	assert_int(saves.written.size()).is_equal(1)
	assert_float(saves.written[0] if not saves.written.is_empty() else 1.0).is_less(0.001)


## The host's block is asked and dragged two inches, `start`: in the guest's activation. Returns where the block stood.
func _dragged_at_the_host(start := {}) -> Vector3:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(30.0)
	_t.main.object_manager._network_manager = _t.net
	_squad = _t.unit("aofr", 1, "Block", 10, 1, 0.0, 0.0)
	for m: ModelInstance in _squad.models:
		m.node.add_to_group("miniature")
	_squad.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_squad).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	if not start.is_empty():
		_t.net.command_received.emit("activation_start", start.merged({"table": _t.net.table_number.wire()}), 2)
	_answer = []
	_keep(HINTS)
	await _t.runner.simulate_frames(2)
	var stood := _tray.global_position
	await _drag_tray(Vector3(0, 0, 2) * INCH)
	return stood


func _drag_tray(by: Vector3) -> void:
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := _tray.global_position * Vector3(1, 0, 1)
	om._deselect_all()
	om._add_to_selection(_tray)
	om._start_dragging(cam.unproject_position(at))
	for i in 4:
		om._update_drag(cam.unproject_position(at + by * (i + 1) / 4.0))
		await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
