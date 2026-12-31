extends GdUnitTestSuite
## I6 piece 2: the table that watches a drag. A preview is not a move: when the dragger's link
## goes, the host and every other table go back to the last accepted place, at once and without
## undoing a later move. Real: main.tscn, ObjectManager, NetworkManager with its transport swapped
## for WireNet, the drag frames and the peer-loss door.

const INCH := 0.0254
const TOL_M := 0.001  # 1 mm
const HOST := 1
const GUEST := 2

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
	(
		assert_bool(await _t.start(_unit))
		. override_failure_message("fixture: the activation did not open: %s" % [_t.lines])
		. is_true()
	)


func _watched_table(kind: String) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(5.0)
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.current_round = 2
	_t.main.object_manager._network_manager = _t.net
	_t.main.opr_army_manager.rules_automation = (
		RulesAutomation.Level.MANUAL if kind == "manual" else RulesAutomation.Level.AUTOMATIC
	)
	_t.main.opr_army_manager.game_phase = (
		OPRArmyManager.GamePhase.DEPLOYMENT
		if kind == "deployment"
		else OPRArmyManager.GamePhase.PLAYING
	)
	_unit = _t.unit("gf", 2, "Held", 1, 3, 0.0, 0.0)
	for m: ModelInstance in _unit.models:
		m.node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(3)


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


func _move_frames() -> Array:
	return _t.net.wire.filter(
		func(f: Dictionary) -> bool:
			return f.p is Dictionary and f.p.get("m") == "move_objects_batch_networked"
	)


func _at(start: Vector3, inches: float) -> Vector3:
	return Vector3(start.x + inches * INCH, start.y, start.z)


func _batch(model: ModelInstance, at: Vector3) -> Array:
	return [int(model.node.get_meta("network_id")), at.x, at.y, at.z]


func _raw(from_peer: int, method: String, args: Array) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": method, "a": args}, _t.net.table_number.wire())
	_t.net._on_raw_command(from_peer, frame)


func _guest_preview(model: ModelInstance, start: Vector3, inches: float) -> void:
	var batch := _batch(model, _at(start, inches))
	if _t.real_net().has_method("broadcast_move_preview_batch"):
		_raw(GUEST, "move_objects_batch_networked", [batch, true])
	else:
		_raw(GUEST, "move_objects_batch_networked", [batch])


func _guest_move(model: ModelInstance, start: Vector3, inches: float) -> void:
	_raw(GUEST, "move_objects_batch_networked", [_batch(model, _at(start, inches))])


func test_a_host_preview_goes_back_at_the_guest_when_the_host_pauses() -> void:
	await _table(1)
	var model: ModelInstance = _unit.models[0]
	var from: Vector3 = model.node.global_position
	await _hold([model], 2.0)
	var shown: Array = _move_frames()
	assert_array(shown).override_failure_message("the drag sent no preview").is_not_empty()
	# The guest's table: the host's previews arrive, then the host pauses before the release.
	_t.net.active = false
	_t.main.object_manager._cancel_drag()
	_t.net.active = true
	model.node.global_position = from
	_t.net.is_host = false
	_t.net.my_slot = 2
	var guest_net: Node = _t.real_net()
	guest_net.is_host = false
	for f: Dictionary in shown:
		guest_net.callv(str(f["p"]["m"]), f["p"]["a"])
	(
		assert_float(model.node.global_position.distance_to(from) / INCH)
		. override_failure_message("the guest never saw the preview")
		. is_greater(1.5)
	)
	_t.main.internet_lobby.host_paused.emit()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(from))
		. override_failure_message(
			"the guest keeps the preview at %s, not at %s" % [model.node.global_position, from]
		)
		. is_less(TOL_M)
	)


@warning_ignore("unused_parameter")
func test_a_lost_players_preview_goes_back_at_the_host(
	kind: String,
	# gdlint: ignore=unused-argument
	accepted: bool,
	agreed: float,
	held: float,
	# gdlint: ignore=unused-argument
	test_parameters := [
		["manual", true, 2.0, 5.0],
		["automatic, unit not started", false, 0.0, 3.0],
		["deployment", true, 2.0, 5.0]
	]
) -> void:
	await _watched_table(kind)
	var model: ModelInstance = _unit.models[0]
	var start: Vector3 = model.node.global_position
	# The first drag is let go: accepted at 2.00 in, or refused back to 0.00 in in an automatic game.
	_guest_preview(model, start, 2.0)
	_guest_move(model, start, agreed)
	(
		assert_float(model.node.global_position.distance_to(_at(start, agreed)))
		. override_failure_message("fixture: the first walk did not settle at %.2f in" % agreed)
		. is_less(TOL_M)
	)
	# The second drag is still held when the guest's link goes.
	_guest_preview(model, start, held)
	(
		assert_float(model.node.global_position.distance_to(_at(start, held)))
		. override_failure_message("fixture: the host never saw the held preview at %.2f in" % held)
		. is_less(TOL_M)
	)
	_t.guest_leaves()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(_at(start, agreed)))
		. override_failure_message(
			(
				"the host keeps the held preview at %s, not the agreed %.2f in"
				% [model.node.global_position, agreed]
			)
		)
		. is_less(TOL_M)
	)


func test_an_accepted_move_after_a_preview_keeps_its_place_when_the_link_goes() -> void:
	await _watched_table("manual")
	var model: ModelInstance = _unit.models[0]
	var start: Vector3 = model.node.global_position
	_guest_preview(model, start, 2.0)
	_guest_move(model, start, 2.0)
	_guest_move(model, start, 3.5)
	_t.guest_leaves()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(_at(start, 3.5)))
		. override_failure_message(
			"a stale preview pulled the accepted move back to %s" % model.node.global_position
		)
		. is_less(TOL_M)
	)


func test_the_hosts_own_move_after_a_preview_keeps_its_place_when_the_link_goes() -> void:
	await _watched_table("manual")
	var model: ModelInstance = _unit.models[0]
	var start: Vector3 = model.node.global_position
	_guest_preview(model, start, 2.0)
	model.node.global_position = _at(start, 1.5)
	_t.net.broadcast_move_batch(_batch(model, model.node.global_position))
	await _t.runner.simulate_frames(2)
	_t.guest_leaves()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(_at(start, 1.5)))
		. override_failure_message(
			"a stale preview undid the host's own move to %s" % model.node.global_position
		)
		. is_less(TOL_M)
	)


func _watched_regiment() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(5.0)
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.current_round = 2
	_t.main.object_manager._network_manager = _t.net
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_unit = _t.unit("aofr", 2, "Held", 2, 3, 0.0, 0.0)
	_unit.unit_properties["regiment_mode"] = true
	_unit.unit_properties.merge({"base_width_mm": 25, "base_depth_mm": 25}, true)
	assert_object(_t.main.opr_army_manager.form_regiment(_unit)).is_not_null()
	await _t.runner.simulate_frames(3)


func test_a_regiment_block_moved_by_sync_regiment_pose_keeps_its_place_when_the_link_goes() -> void:
	await _watched_regiment()
	var regiment: Regiment = _t.main.opr_army_manager.regiments[_unit.unit_id]
	var tray: RegimentTray = regiment.tray
	var model: ModelInstance = _unit.models[0]
	var start: Vector3 = model.node.global_position
	var offsets: Array = tray.member_offsets()
	_guest_preview(model, start, 5.0)
	var moved: Vector3 = tray.global_position + Vector3(2.0 * INCH, 0.0, 0.0)
	_raw(GUEST, "sync_regiment_pose", [_unit.unit_id, moved, tray.rotation.y, offsets])
	await _t.runner.simulate_frames(2)
	var expected := _at(start, 2.0)
	(
		assert_float(model.node.global_position.distance_to(expected))
		. override_failure_message("fixture: sync_regiment_pose did not move the block to 2.00 in")
		. is_less(TOL_M)
	)
	_t.guest_leaves()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(expected))
		. override_failure_message(
			(
				"the host keeps the held preview at %s, not the posed 2.00 in"
				% model.node.global_position
			)
		)
		. is_less(TOL_M)
	)


func test_the_hosts_own_broadcast_move_after_a_preview_keeps_its_place_when_the_link_goes() -> void:
	await _watched_table("manual")
	var model: ModelInstance = _unit.models[0]
	var start: Vector3 = model.node.global_position
	_guest_preview(model, start, 2.0)
	model.node.global_position = _at(start, 1.5)
	_t.net.broadcast_move(int(model.node.get_meta("network_id")), model.node.global_position)
	await _t.runner.simulate_frames(2)
	_t.guest_leaves()
	await _t.runner.simulate_frames(3)
	(
		assert_float(model.node.global_position.distance_to(_at(start, 1.5)))
		. override_failure_message(
			"a stale preview undid the host's own broadcast_move to %s" % model.node.global_position
		)
		. is_less(TOL_M)
	)


## Two figures of a unit are dragged, the first one up a step of 2". What the other table is sent makes the same number out of each way
## there: the first with the climb, the second without.
func test_the_watching_table_reads_the_climb_of_each_figure() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.current_round = 2
	var step := SandboxTerrainProp.new()
	step.configure("step_2in", ObjectManager.SandboxPropKind.RUIN, Vector2(9.0, 6.0), [0.0, 2.0])
	step.rotation.y = PI
	step.position = Vector3(2.9, 0.0, -1.75) * INCH   # its open edge is 2" before the first figure
	_t.main.object_manager.add_child(step)
	_unit = _t.unit("gf", 1, "Mine", 2, 3, 0.0, 0.0)
	(_unit.models[1] as ModelInstance).node.global_position.z = 3.5 * INCH
	await _t.runner.simulate_frames(3)
	assert_bool(await _t.start(_unit)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()
	await _t.walk(_unit, 5.0, 0.0, CoreActivation.CAP_RUSH)
	var ledger: MoveLedger = _t.main.move_trails.ledger
	var booked := ledger.entries_for_unit(_unit.unit_id)
	assert_array(booked.map(func(e: Dictionary) -> int: return roundi(float(e["climb_in"])))).override_failure_message(
		"fixture: %s\n%s" % [booked, _t.lines]).is_equal([2, 0])
	var sent: Array = _t.net.wire.filter(func(m: Dictionary) -> bool: return m["t"] == "rpc" and m["p"]["m"] == "sync_move_trails")
	assert_int(sent.size()).is_equal(1)
	var a: Array = sent[0]["p"]["a"].duplicate()
	a[1] = "as the other table books it"
	_t.real_net().callv("sync_move_trails", a)
	var there := ledger.entries_for_unit(a[1])
	assert_int(there.size()).is_equal(2)
	for i in 2:
		assert_int(there[i]["model"]).is_equal(booked[i]["model"])
		assert_float(there[i]["inches"]).override_failure_message("%s\n%s" % [booked[i], there[i]]).is_equal_approx(booked[i]["inches"], 0.001)
