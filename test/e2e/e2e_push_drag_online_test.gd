extends GdUnitTestSuite
## Online, the player who has a push or Mind Control pick drags a model of the ENEMY unit (GF Core Rules v3.6.1: the
## attacker places the pushed model). Nothing else of the enemy moves, and the unit is locked again once the pick ends.
## Real: main.tscn, the object manager's drag machine, CoreActivation's push pick, the NetworkManager with its transport
## swapped (every frame to the other table lands in `net.wire`).

const INCH := 0.0254

var _t: SkirmishTable
var _mine: GameUnit
var _theirs: GameUnit
var _other: GameUnit
var _answer := ""


func after_test() -> void:
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null


## An online table in the host's (`seat` "O") or the guest's ("G") seat, or one computer's: hot-seat ("H"), against the
## computer ("S"). This table plays side 1.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "O":
		_t.seat_guest(5.0)
	elif seat == "G":
		_t.net.is_host = false
		_t.net.peer_to_slot = {1: 2, 2: 1}
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)   # a batch table asks no question
	if seat in ["O", "G"]:
		_t.main.object_manager._network_manager = _t.net   # arms the ownership lock
	_mine = _t.unit("gf", 1, "Mine", 1, 3, -8.0, 0.0)
	_theirs = _t.unit("gf", 2, "Theirs", 3, 1, 8.0, 0.0)
	_other = _t.unit("gf", 2, "Other", 1, 3, 8.0, 8.0)
	_answer = ""


func _ask(kind: String) -> void:
	var id := "%s:%s:%s" % ["push_to" if kind == "push" else "mind_control", _mine.unit_id, _theirs.unit_id]
	var options := [] if kind == "push" else ["6", "Mind Control" if kind == "mind" else "Spell"]
	var go := func() -> void: _answer = await SoloHarness.owner_choice(_t.main, _mine, id, options, {})
	go.call()
	await _t.runner.simulate_frames(3)
	assert_object(CoreActivation.push_pick.get("target")).is_same(_theirs)


## A real drag of `model` by `dx_in` inches; true when the model was lifted.
func _drag(model: ModelInstance, dx_in := 1.0) -> bool:
	return await _drag_all([model], dx_in)


## The same with every model of `models` selected at once; the pointer holds the first one.
func _drag_all(models: Array, dx_in := 1.0) -> bool:
	var om: Node3D = _t.main.object_manager
	var model: ModelInstance = models[0]
	var at: Vector3 = model.node.global_position
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._deselect_all()
	for m in models:
		om._add_to_selection((m as ModelInstance).node)
	om._start_dragging(cam.unproject_position(Vector3(at.x, 0, at.z)))
	var lifted: bool = om._is_dragging
	if lifted:
		for i in 8:   # long enough for the throttled stream to the other table
			om._update_drag(cam.unproject_position(Vector3(at.x + dx_in * INCH * (i + 1) / 8.0, 0, at.z)))
			await _t.runner.simulate_frames(1)
		om._stop_dragging()
	await _t.runner.simulate_frames(30)   # the drop settles
	return lifted


## Every position of `model` this table sent to the other one, in order.
func _sent(model: ModelInstance) -> Array:
	var id := int(model.node.get_meta("network_id"))
	var out: Array = []
	for frame in _t.net.wire:
		if not (frame.p is Dictionary):
			continue
		var a: Array = frame.p.get("a", [])
		if frame.p.get("m") == "move_object_networked" and int(a[0]) == id:
			out.append(Vector3(a[1], a[2], a[3]))
		elif frame.p.get("m") == "move_objects_batch_networked":
			var batch: Array = a[0]
			for i in range(0, batch.size(), 4):
				if int(batch[i]) == id:
					out.append(Vector3(batch[i + 1], batch[i + 2], batch[i + 3]))
	return out


## A Hero joined to "Theirs", two inches behind it.
func _join_hero() -> GameUnit:
	var hero := _t.unit("gf", 2, "Hero", 1, 3, 10.0, -3.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, _theirs)
	return hero


func _spots(unit: GameUnit) -> Array:
	return unit.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


@warning_ignore("unused_parameter")
func test_the_pick_lifts_the_picked_enemy_alone_and_the_other_table_follows(seat: String, kind: String,
		test_parameters := [["O", "push"], ["G", "push"], ["O", "mind"], ["G", "mind"], ["O", "spell"], ["G", "spell"]]) -> void:
	await _table(seat)
	var model: ModelInstance = _theirs.models[0]
	assert_bool(await _drag(model)).override_failure_message("locked before the question").is_false()
	await _ask(kind)
	assert_bool(await _drag(_other.models[0])).override_failure_message("another enemy unit stays locked").is_false()
	# Only the drag opens: a group turn and the two reforms leave the enemy where it stands.
	var before := _spots(_theirs)
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for m in _theirs.models:
		om._add_to_selection((m as ModelInstance).node)
	om.rotate_selected_group(45.0)
	om.arrange_selected_in_rows(2)
	om.arrange_selected_arrow()
	await _t.runner.simulate_frames(3)
	assert_array(_spots(_theirs)).is_equal(before)

	var from: Vector3 = model.node.global_position
	_t.net.wire.clear()
	assert_bool(await _drag(model)).override_failure_message("the picked model lifts").is_true()
	assert_str(_answer).starts_with("0:")
	var sent := _sent(model)
	assert_int(sent.size()).override_failure_message("streamed during the drag and at the end: %s" % [sent]).is_greater(2)
	assert_bool(sent.any(func(p: Vector3) -> bool: return p.x - from.x > 0.5 * INCH)).is_true()
	assert_vector(sent.back()).override_failure_message("back where it stood, on the table: %s from %s" % [sent.back(), from]) \
		.is_equal_approx(from, Vector3.ONE * 0.001)
	assert_vector(model.node.global_position).is_equal_approx(from, Vector3.ONE * 0.001)
	assert_bool(await _drag(model)).override_failure_message("locked again after the drop").is_false()


## Esc, and a table that is replaced (a load, or the state a rejoin after a lost link sends), end the pick.
@warning_ignore("unused_parameter")
func test_a_skipped_or_dropped_pick_locks_the_unit_again(way: String, test_parameters := [["esc"], ["replaced"]]) -> void:
	await _table("G")
	await _ask("push")
	if way == "esc":
		CoreActivation.skip_push_pick()
	else:
		CoreActivation.reset_all(_t.main)
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.push_pick.is_empty()).is_true()
	assert_bool(await _drag(_theirs.models[0])).is_false()


## A whole-unit move (Mind Control and its spell twins) takes any model of the unit as its handle, a joined Hero too: the
## answer is the same move named on the unit's own first model.
@warning_ignore("unused_parameter")
func test_a_joined_hero_is_a_handle_of_a_whole_unit_move(seat: String, kind: String,
		test_parameters := [["H", "mind"], ["S", "mind"], ["O", "mind"], ["G", "spell"]]) -> void:
	await _table(seat)
	var hero := _join_hero()
	var model: ModelInstance = hero.models[0]
	var from: Vector3 = model.node.global_position
	var first: Vector3 = (_theirs.models[0] as ModelInstance).node.global_position
	await _ask(kind)
	assert_bool(await _drag(model)).override_failure_message("the joined Hero lifts").is_true()
	assert_str(_answer).starts_with("0:")
	if not _answer.begins_with("0:"):
		return
	var xyz := _answer.get_slice(":", 1).split_floats(",")
	assert_vector(Vector2(xyz[0] - first.x, xyz[2] - first.z)).is_equal_approx(Vector2(INCH, 0.0), Vector2.ONE * 0.002)
	assert_vector(model.node.global_position).is_equal_approx(from, Vector3.ONE * 0.001)


## A unit dragged at once (box select, or a click that takes the unit): every model goes back where it stood, and the
## answer is the drag of the first one. A joined Hero in front of its unit counts the same drag once, not twice.
@warning_ignore("unused_parameter")
func test_a_dragged_unit_goes_back_whole(seat: String, kind: String,
		test_parameters := [["H", "push"], ["S", "push"], ["O", "push"], ["H", "mind"], ["O", "mind"], ["G", "spell"]]) -> void:
	await _table(seat)
	for k in _theirs.models.size():   # bases clear of each other, so no drop nudge moves the answer
		(_theirs.models[k] as ModelInstance).node.global_position.z = 2.0 * k * INCH
	var models: Array = _theirs.models.duplicate()
	var first: Vector3 = (_theirs.models[0] as ModelInstance).node.global_position
	if kind != "push":
		models.push_front(_join_hero().models[0])
	var from := models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	await _ask(kind)
	assert_bool(await _drag_all(models)).override_failure_message("the picked unit lifts").is_true()
	assert_str(_answer).starts_with("0:")
	if not _answer.begins_with("0:"):
		return
	var xyz := _answer.get_slice(":", 1).split_floats(",")
	assert_vector(Vector2(xyz[0] - first.x, xyz[2] - first.z)).is_equal_approx(Vector2(INCH, 0.0), Vector2.ONE * 0.002)
	for i in models.size():
		var m: ModelInstance = models[i]
		assert_vector(m.node.global_position).override_failure_message("model %d stands where it stood" % i) \
			.is_equal_approx(from[i], Vector3.ONE * 0.001)
		if seat in ["O", "G"]:
			assert_vector(_sent(m).back()).override_failure_message("model %d: the other table too" % i) \
				.is_equal_approx(from[i], Vector3.ONE * 0.001)
