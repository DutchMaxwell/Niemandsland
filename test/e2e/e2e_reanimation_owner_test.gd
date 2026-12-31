extends GdUnitTestSuite
## One success can return any of three casualties. A click on the second must
## travel back to the resolver as that model, including on the guest's turn.

const SAVE := "user://reanimation_owner.nml"
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")

var _t: SkirmishTable
var _host: SkirmishTable


func after_test() -> void:
	_t.teardown()
	if _host != null:
		_host.teardown()
		_host = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _setup(seat: String, owner: int, save_first := false) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	if save_first:
		_t.main.opr_army_manager.current_round = 2
		assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
		_t.main.opr_army_manager.current_round = 1
	var unit := _t.unit("gf", owner, "Specialists", 4, 1, 0, 0, {}, ["Reanimation"])
	for i in [1, 2, 3]:
		var mi: ModelInstance = unit.models[i]
		mi.node.reparent(_t.main.object_manager)
		mi.wounds_current = 0
		mi.is_alive = false
		mi.node.hide()
	if seat == "O":
		_t.seat_guest(3.0)
	_t.main._apply_turn_token(owner)
	return unit


func _seed_roll(successes: int, interactive := true) -> void:
	var rng := RandomNumberGenerator.new()
	for seed_value in range(1, 500):
		rng.seed = seed_value
		if rng.randi_range(1, 6) == 6 and (rng.randi_range(1, 6) >= 5) == (successes == 2) and rng.randi_range(1, 6) < 5:
			_t.main.seed_tray_rng(seed_value)
			break
	if not interactive:
		return
	_t.main.dice_roller_control.roll_finnished.connect(func(_total: int) -> void:
		SoloHarness.instant(_t.main, false), CONNECT_ONE_SHOT)


func _click(index: int) -> void:
	var event := InputEventMouseButton.new()
	event.pressed = true
	event.button_index = MOUSE_BUTTON_RIGHT
	for spot in _t.main._solo_model_pick.get("spots", []):
		if spot.index == index:
			event.button_index = MOUSE_BUTTON_LEFT
			event.position = _t.main.get_viewport().get_camera_3d().unproject_position(spot.p)
	assert_bool(event.button_index == MOUSE_BUTTON_LEFT).is_equal(index >= 0)
	_t.main.get_viewport().push_input(event, true)
	await _t.runner.simulate_frames(3)


func _expect_return(unit: GameUnit, index: int) -> void:
	for i in [1, 2, 3]:
		assert_bool(unit.models[i].is_alive).is_equal(i == index)
	assert_bool(_t.main._solo_model_pick.is_empty()).is_true()
	var mi: ModelInstance = unit.models[index]
	var at := mi.node.global_position
	# Rewind the unit to its peer's state, then deliver only the network updates.
	mi.node.global_position = Vector3(1, 0, 0)
	mi.is_alive = false
	mi.wounds_current = 0
	var peer: Node = _t.main.get_node("%NetworkManager")
	for frame in _t.net.wire:
		if frame.t == "rpc" and frame.p.m == "sync_reanimation":
			peer.callv(frame.p.m, frame.p.a)
	for i in [1, 2, 3]:
		assert_bool(unit.models[i].is_alive).is_equal(i == index)
	assert_vector(mi.node.global_position).is_equal(at)


func test_batch_spends_the_success_without_a_prompt() -> void:
	var unit := await _setup("O", 1)
	_seed_roll(1, false)
	_t.main.begin_activation(unit)
	await _t.runner.simulate_frames(6)
	_expect_return(unit, 1)


func test_host_interrupted(load_game: bool, test_parameters := [[true], [false]]) -> void:
	var unit := await _setup("O", 1, load_game)
	_seed_roll(1)
	_t.main.begin_activation(unit)
	await _t.runner.simulate_frames(6)
	assert_bool(_t.main._solo_model_pick.is_empty()).is_false()
	if load_game:
		await SoloHarness.load_file(_t.main, SAVE)
		assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
		assert_array(_t.main.opr_army_manager.get_all_game_units()).is_empty()
	else:
		_t.net.active = false
		_t.main._on_network_disconnected()
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main._solo_model_pick.is_empty()).is_true()
	for i in [1, 2, 3]:
		assert_bool(unit.models[i].is_alive).is_equal(not load_game and i == 1)


func test_local_owner_clicks(seat: String, owner: int, test_parameters := [["O", 1], ["H", 2]]) -> void:
	var unit := await _setup(seat, owner)
	_seed_roll(2 if seat == "H" else 1)
	_t.main.unit_dock.present_unit(unit)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Activate")).is_true()
	await _t.runner.simulate_frames(6)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).is_equal(3)
	if not _t.main._solo_model_pick.is_empty():
		var miss := InputEventMouseButton.new()
		miss.button_index = MOUSE_BUTTON_LEFT
		miss.pressed = true
		miss.position = Vector2(5, 5)
		_t.main.get_viewport().push_input(miss, true)
		await _t.runner.simulate_frames(2)
		assert_int(unit.get_alive_count()).is_equal(1)
		await _click(3 if seat == "H" else 2)
	if seat == "H":
		await _click(-1)
		assert_bool(unit.models[1].is_alive and unit.models[3].is_alive).is_true()
		assert_bool(unit.models[2].is_alive).is_false()
	else:
		assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "request_roll")).is_false()
		_expect_return(unit, 2)


func _frame(kind: String, request_kind := "") -> Dictionary:
	for frame in _t.net.wire:
		if frame.t == kind and str(frame.p.get("kind", "")) == request_kind:
			return frame
	return {}


func _wait_for_frame(kind: String, request_kind := "") -> Dictionary:
	for _i in 100:
		var frame := _frame(kind, request_kind)
		if not frame.is_empty():
			return frame
		await get_tree().create_timer(0.02).timeout
	return {}


func _deliver_to_guest(frame: Dictionary) -> void:
	var packet := MPCommand.decode(MPCommand.encode(frame.t, 1, frame.p))
	_t.net.command_received.emit(packet.t, packet.p, 1)
	await _t.runner.simulate_frames(3)


func _guest_response(question: Dictionary, answer: String) -> void:
	_t.net.my_slot = 2
	await _deliver_to_guest(question)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).is_equal(3)
	if answer in ["pick", "right"]:
		await _click(2 if answer == "pick" else -1)
		_t.net.my_slot = 1
		var reply := _frame("roll_result")
		assert_dict(reply).is_not_empty()
		if not reply.is_empty():
			_t.answer_owner(reply.p.req, reply.p.faces)
		return
	if answer == "timeout":
		_t.main._owner_requests_instance().timeout_s = 0.1
		var cancel := await _wait_for_frame("request_cancelled")
		assert_dict(cancel).is_not_empty()
		if not cancel.is_empty():
			await _deliver_to_guest(cancel)
	else:
		_t.net.active = false
		_t.main._on_network_disconnected()
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main._solo_model_pick.is_empty()).is_true()
	assert_dict(_frame("roll_result")).is_empty()
	_t.net.my_slot = 1
	if answer == "disconnect":
		_t.net.active = true
		_t.guest_leaves()


func _ask_guest(unit: GameUnit) -> Dictionary:
	_t.main.begin_activation(unit)
	await _t.runner.simulate_frames(3)
	var roll := _frame("request_roll", "attack")
	assert_dict(roll).is_not_empty()
	if roll.is_empty():
		return {}
	SoloHarness.instant(_t.main, false)
	_t.answer_owner(roll.p.req, [6, 2, 2])
	var question := await _wait_for_frame("request_roll", "choice")
	assert_bool(_t.main._solo_model_pick.is_empty()).is_true()
	assert_dict(question).is_not_empty()
	if question.is_empty():
		return {}
	assert_int(question.to).is_equal(2)
	return question


func test_host_load_while_guest_chooses(deliver_cancel: bool, test_parameters := [[true], [false]]) -> void:
	var unit := await _setup("O", 2, true)
	_t.main._owner_requests_instance().timeout_s = 30.0   # booting the second scene is outside play
	var question := await _ask_guest(unit)
	if question.is_empty():
		return
	_host = _t
	await _setup("O", 2)
	_t.net.my_slot = 2
	_t.net.is_host = false
	SoloHarness.instant(_t.main, false)
	await _deliver_to_guest(question)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).is_equal(3)
	await SoloHarness.load_file(_host.main, SAVE)
	var frames := _host.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t in ["request_cancelled", "sync_game_state"])
	assert_array(frames.map(func(f: Dictionary) -> String: return f.t)).contains_exactly([
		"request_cancelled", "sync_game_state"])
	if frames.size() != 2:
		return
	assert_int(frames[0].to).is_equal(2)
	assert_int(frames[0].p.req).is_equal(question.p.req)
	assert_bool(frames[1].p.state.table_replaced).is_true()
	if deliver_cancel:
		await _deliver_to_guest(frames[0])
		assert_dict(_t.main._solo_model_pick).is_empty()
	await _deliver_to_guest(frames[1])
	await get_tree().create_timer(0.2).timeout
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_dict(_t.main._solo_model_pick).is_empty()
	assert_dict(_t.main._solo_owner_open).is_empty()
	assert_dict(_t.main._solo_owner_answers).is_empty()
	assert_dict(_frame("roll_result")).is_empty()
	_host.answer_owner(question.p.req, [question.p.ask.choice.options[0]])
	assert_array(_host.main.opr_army_manager.get_all_game_units()).is_empty()
	assert_int(unit.get_alive_count()).is_equal(1)


## The host survives a short outage while it waits for the guest's Reanimation pick: the same request is sent again,
## the guest replays its stored answer without a second prompt, and the host uses it once.
func test_host_survives_a_short_outage_with_the_same_faces_used_once() -> void:
	var host_unit := await _setup("O", 2)
	var host := _t
	_host = host
	host.main.name = "HostMain"   # the guest's /root/Main paths must clear its own table, not the host
	host.main._owner_requests_instance().timeout_s = 30.0   # booting the second scene is outside play
	var guest_unit := await _setup("O", 2)
	var guest := _t
	_t = host
	var question := await _ask_guest(host_unit)
	_t = guest
	if question.is_empty():
		return
	_t.net.my_slot = 2
	_t.net.is_host = false
	SoloHarness.instant(_t.main, false)
	assert_bool(host_unit.unit_properties.has("reanimated_round")).override_failure_message("Reanimation is stamped while the choice waits").is_false()
	assert_bool(host_unit.unit_properties.has("activation_started_round")).override_failure_message("the start is stamped while the choice waits").is_false()
	await _deliver_to_guest(question)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).is_equal(3)
	assert_bool(SoloHarness.click_model_pick(_t.main, guest_unit, 2)).is_true()
	await _t.runner.simulate_frames(3)
	var first := _frame("roll_result")
	assert_dict(first).override_failure_message("the guest did not answer after the click").is_not_empty()
	if first.is_empty():
		return
	var before_second: int = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result").size()

	var back := 3
	_host.net.slot_to_peer[2] = back
	_host.net.peer_to_slot.erase(2)
	_host.net.peer_to_slot[back] = 2
	_host.net.connected_peers.assign([back])
	var sent: int = _host.net.wire.size()
	SoloHarness.resend_owner_requests(_host.main, back)
	var resent := {}
	for frame: Dictionary in _host.net.wire.slice(sent):
		if str(frame["t"]) == "request_roll" and int(frame["p"]["req"]) == int(question["p"]["req"]):
			resent = frame
	assert_dict(resent).override_failure_message("the host did not send the same question again").is_not_empty()
	if resent.is_empty():
		return
	assert_int(int(resent["to"])).is_equal(back)
	await _deliver_to_guest(resent)
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("a replayed question opened the pick again").is_false()
	var replies: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	assert_int(replies.size() - before_second).override_failure_message("the guest did not replay its answer").is_equal(1)
	if replies.size() - before_second != 1:
		return
	var replay: Dictionary = replies.back()["p"]
	assert_array(replay["faces"]).override_failure_message("the replayed answer uses new faces").is_equal(first["p"]["faces"])
	_host.net.command_received.emit("roll_result",
		OwnerResendHarness.answer_frame(_host.main, int(question["p"]["req"]), replay["faces"]), back)
	var until := Time.get_ticks_msec() + 15000
	while host_unit.get_alive_count() < 2 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(host_unit.models[2].is_alive).override_failure_message("the clicked casualty did not stand up").is_true()
	assert_bool(host_unit.models[1].is_alive).is_false()
	assert_bool(host_unit.models[3].is_alive).is_false()
	assert_int(host_unit.get_alive_count()).override_failure_message("more than one model stood up").is_equal(2)
	assert_int(int(host_unit.unit_properties.get("reanimated_round", -1))).is_equal(_host.main.opr_army_manager.current_round)
	assert_int(int(host_unit.unit_properties.get("activation_started_round", -1))).is_equal(_host.main.opr_army_manager.current_round)


func test_guest_choice(answer: String, test_parameters := [
		["pick"], ["right"], ["empty"], ["left"], ["timeout"], ["disconnect"]]) -> void:
	var unit := await _setup("O", 2)
	var question := await _ask_guest(unit)
	if question.is_empty():
		return
	if answer == "left":
		_t.guest_leaves()
	elif answer == "empty":
		_t.answer_owner(question.p.req, [])
	else:
		await _guest_response(question, answer)
	for _i in 100:
		if unit.models[1].is_alive or unit.models[2].is_alive:
			break
		await get_tree().create_timer(0.02).timeout
	_expect_return(unit, 2 if answer == "pick" else 1)


## The guest's Reanimation pick is open when its table is rebuilt from the host's state. The cut start leaves no stamp,
## the pick closes with the fallen models still down, and the next Activate rolls and offers the pick again.
func test_a_rebuilt_guest_table_rolls_reanimation_again() -> void:
	var unit := await _setup("O", 2)
	var question := await _ask_guest(unit)
	if question.is_empty():
		return
	assert_bool(unit.unit_properties.has("reanimated_round")).override_failure_message("Reanimation is stamped before the guest picks").is_false()
	assert_bool(unit.unit_properties.has("activation_started_round")).override_failure_message("the start is stamped before the guest picks").is_false()
	_t.net.my_slot = 2
	await _deliver_to_guest(question)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).is_equal(3)
	for model: ModelInstance in unit.models:
		var node: Node3D = model.node
		if node.get_parent() != _t.main.object_manager:
			node.reparent(_t.main.object_manager)
		if not node.is_in_group("selectable"):
			node.add_to_group("selectable")
		if not node.is_in_group("opr_unit"):
			node.add_to_group("opr_unit")
	_t.net.is_host = true
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state := {}
	for frame: Dictionary in _t.net.wire:
		if str(frame["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(frame["p"]["state"]))
	assert_dict(state).override_failure_message("the host sent no state while the pick was open").is_not_empty()
	if state.is_empty():
		return
	var sent_props := {}
	for row: Dictionary in state.get("game_units", []):
		if str(row.get("unit_id", "")) == unit.unit_id:
			sent_props = row.get("unit_properties", {})
	assert_dict(sent_props).override_failure_message("the host state does not hold the Reanimation unit").is_not_empty()
	assert_bool(sent_props.has("reanimated_round")).override_failure_message("the state carries Reanimation before the pick was answered").is_false()
	assert_bool(sent_props.has("activation_started_round")).override_failure_message("the state carries the start stamp before the pick was answered").is_false()
	await ArmyImportFlow.join(_t.main, state)
	await get_tree().create_timer(0.2).timeout
	assert_bool(_t.main._solo_model_pick.is_empty()).override_failure_message("the rebuilt table kept the old pick open").is_true()
	var loaded: GameUnit = null
	var until := Time.get_ticks_msec() + 3000
	while loaded == null and Time.get_ticks_msec() < until:
		loaded = _t.main.opr_army_manager.get_game_unit_by_id(unit.unit_id)
		if loaded == null:
			await get_tree().process_frame
	assert_bool(loaded != null).override_failure_message("the rebuilt table lost the unit").is_true()
	if loaded == null:
		return
	assert_bool(loaded.unit_properties.has("reanimated_round")).override_failure_message("the rebuilt unit kept a Reanimation stamp").is_false()
	assert_bool(loaded.unit_properties.has("activation_started_round")).override_failure_message("the rebuilt unit kept a start stamp").is_false()
	assert_int(loaded.get_alive_count()).override_failure_message("a fallen model stood before the pick was answered").is_equal(1)
	_t.net.my_slot = 2
	_t.net.is_host = false
	SoloHarness.instant(_t.main, true)
	_seed_roll(1)
	var rolls := [0]
	_t.main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var done := [false]
	(func() -> void:
		await _t.main.radial_menu_controller.card_start_activation(loaded)
		done[0] = true).call()
	until = Time.get_ticks_msec() + 15000
	while not SoloHarness.model_pick_open(_t.main) and not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(rolls[0]).override_failure_message("the next Activate rolled nothing").is_equal(1)
	assert_int(_t.main._solo_model_pick.get("spots", []).size()).override_failure_message("the next Activate did not offer the pick: done=%s pick=%s lines=%s" % [done[0], _t.main._solo_model_pick, _t.lines]).is_equal(3)
	if not SoloHarness.click_model_pick(_t.main, loaded, 2):
		return
	until = Time.get_ticks_msec() + 15000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the rebuilt table did not finish the new start: %s" % [_t.lines]).is_true()
	assert_bool(loaded.models[2].is_alive).override_failure_message("the picked model did not stand up").is_true()
	assert_int(loaded.get_alive_count()).override_failure_message("more than one model stood up").is_equal(2)
	assert_int(int(loaded.unit_properties.get("reanimated_round", -1))).is_equal(1)
	assert_int(int(loaded.unit_properties.get("activation_started_round", -1))).is_equal(1)
