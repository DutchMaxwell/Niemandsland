extends GdUnitTestSuite
## GF / AoF / GFF / AoFS Core Rules v3.6.1, Ambush. Arrivals precede the round's first activation.
## Use the real placement buttons and Activate on the unit card. Activating before the handover
## used to let a player take a turn that the round opener would then overwrite.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const Host := preload("res://test/support/roll_off_facade.gd")
const GUEST := 2
const SAVE := "user://ambush_round_start.nml"

var _t: SkirmishTable
var _mine: GameUnit
var _theirs: GameUnit
var _held: GameUnit


func after_test() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	if _t != null:
		_t.teardown()
	_t = null


## Round 2 with a ready unit on each side and a reserve for `owner`. The table plays side 1.
## Seats are shared (H), online host (O), guest (G) and solo (S).
func _table(seat: String, owner: int, sys := "gff") -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "O":
		_t.seat_guest(5.0)
	elif seat == "G":
		_t.net.is_host = false
		_t.net.peer_to_slot = {1: 2, GUEST: 1}
	_t.main.opr_army_manager.current_round = 2
	_mine = _t.unit(sys, 1, "Mine", 1, 3, -8.0, 0.0)
	_theirs = _t.unit(sys, 2, "Theirs", 1, 3, 8.0, 0.0)
	_held = _t.unit(sys, owner, "Reserve", 1, 3, 60.0, 0.0, {}, ["Ambush"])
	_held.unit_properties["ambush_reserve"] = true


func _refused(gu: GameUnit, side: int) -> void:
	var started := await _t.start(gu)
	assert_bool(started).override_failure_message(
		"%s activated during placement.\n%s" % [gu.get_name(), "\n".join(_t.lines)]
	).is_false()
	var who := "P%d is still placing" % side
	assert_bool(_t.toast_shows(who) or _t.toast_text().contains(who)).override_failure_message(
		"the refusal does not name P%d" % side
	).is_true()


## Against the computer the player's own question holds the player's units too.
func test_solo_waits_for_the_player_who_places() -> void:
	await _table("S", 1)
	Reserve.solo_round_start(_t.main, 2)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 1)
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(6)
	assert_bool(await _t.start(_mine)).is_true()


@warning_ignore("unused_parameter")
func test_one_table_waits_for_the_side_that_places(
		sys: String, opener: int, owner: int, test_parameters := [
		["gff", 2, 2], ["gff", 1, 2], ["aofs", 2, 1], ["gf", 2, 2], ["aof", 1, 1]]) -> void:
	await _table("H", owner, sys)
	Reserve.start_round(_t.main, opener)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, owner)
	await _refused(_theirs, owner)
	assert_int(_t.count("P%d is still placing from Ambush." % owner)).is_equal(2)
	assert_int(_t.count("Wait for the round to start.")).is_zero()
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(6)
	assert_bool(await _t.start(_theirs if opener == 1 else _mine)).is_false()
	assert_bool(await _t.start(_mine if opener == 1 else _theirs)).is_true()


func test_the_host_waits_for_the_guest_who_places() -> void:
	await _table("O", 2)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	_t.net.command_received.emit("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, GUEST)
	await get_tree().create_timer(0.3).timeout
	assert_bool(await _t.start(_mine)).is_true()


## A guest who gives no answer is passed after the wait: the table opens again.
func test_the_skipped_question_opens_the_table() -> void:
	await _table("O", 2)
	RoundHarness.set_online_wait_bound(_t.main, 0.5)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	await get_tree().create_timer(1.0).timeout
	assert_int(_t.count("P2 Ambush (round 2): no answer")).is_equal(1)
	assert_bool(await _t.start(_mine)).is_true()


func test_solo_can_still_place_the_reserve_then_activate_it() -> void:
	await _table("S", 1)
	Reserve.solo_round_start(_t.main, 2)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	assert_bool(await _t.drop(_mine.models[0], Vector3.ZERO, 8.0)).is_false()
	var to := Vector3(0, 0, -12.0 * SkirmishTable.INCH)
	var model: ModelInstance = _held.models[0]
	var inches := model.node.global_position.distance_to(to) / SkirmishTable.INCH
	assert_bool(await _t.drop(model, to, inches)).is_true()
	Reserve.confirm_placed(_t.main)
	await _t.runner.simulate_frames(4)
	assert_int(int(_held.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	assert_bool(await _t.start(_held)).is_true()


func test_rapid_ambush_holds_round_one() -> void:
	await _table("H", 2)
	_t.main.opr_army_manager.current_round = 1
	_held.unit_properties["special_rules"] = ["Rapid Ambush"]
	Reserve.local_arrivals(_t.main, 1, 1, false)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(_mine)).is_true()


func _press_next_round() -> void:
	var bar := _t.main.get_node("UI/HUD/TopBar") as TopBar
	var button: Button = bar.items()["next"]
	button.pressed.emit()
	await _t.runner.simulate_frames(2)
	SoloHarness.action_confirm(_t.main).resolve(true)
	await _t.runner.simulate_frames(4)


func test_next_round_waits_for_the_open_question() -> void:
	await _table("H", 1)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	await _press_next_round()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(_mine)).is_true()


func test_disconnect_passes_the_guest_without_waiting_for_the_deadline() -> void:
	await _table("O", 2)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	_t.guest_leaves()
	await get_tree().create_timer(0.35).timeout
	assert_int(_t.count("P2 Ambush (round 2): no answer")).is_equal(1)
	assert_bool(await _t.start(_mine)).is_true()


func test_manual_play_never_opens_or_holds_a_question() -> void:
	await _table("H", 1)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_bool(await _t.drop(_mine.models[0], Vector3.ZERO, 8.0)).is_true()


func test_a_lost_prompt_releases_the_table() -> void:
	await _table("H", 2)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	_t.main.set("_solo_strip_cb2", Callable())
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_false()
	assert_bool(await _t.start(_mine)).is_true()


## The old question goes with the old table and leaves no lock. The file was saved during the arrivals, so the loaded table asks again.
## The side that was to open the round opens it after the load too.
@warning_ignore("unused_parameter")
func test_save_during_placement_asks_again_after_the_load(opener: int, test_parameters := [[1], [2]]) -> void:
	await _table("H", 2)
	_prepare_save()
	var ready := _mine.unit_id if opener == 1 else _theirs.unit_id
	Reserve.start_round(_t.main, opener)
	await _t.runner.simulate_frames(4)
	await _refused(_mine, 2)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	# Inspect the handover itself. The old prompt may wake a frame later and hide the stale lock.
	var locked_at_replacement := []
	_t.main.save_manager.table_replacing.connect(func() -> void:
		locked_at_replacement.append(CoreActivation.result_pending(_t.main)), CONNECT_ONE_SHOT)
	await SoloHarness.load_file(_t.main, SAVE)
	assert_array(locked_at_replacement).is_equal([false])
	await E2EBoot.settle(get_tree())
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	var restored: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(ready)
	assert_object(restored).is_not_null()
	if restored != null:
		await _refused(restored, 2)
		Reserve.keep_waiting(_t.main)
		await _t.runner.simulate_frames(6)
		assert_bool(Reserve.prompt_open(_t.main)).is_false()
		assert_bool(CoreActivation.result_pending(_t.main)).is_false()
		assert_bool(await _t.start(restored)).is_true()


func test_solo_replacement_does_not_open_the_old_round() -> void:
	await _table("S", 1)
	Reserve.solo_round_and_opener(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	# Replace the round between the prompt and the next frame, as on a load.
	_t.main.save_manager.table_replacing.emit()
	_t.main.opr_army_manager.rule_state["replied_ids"] = {_mine.unit_id: 2}
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_bool(_t.main.opr_army_manager.rule_state["replied_ids"].has(_mine.unit_id)) \
		.override_failure_message("The old opener cleared the new table's reply history.").is_true()


## The joining human takes P2's seat before the round starts or while P1 is placing.
@warning_ignore("unused_parameter")
func test_last_ai_seat_released_at_round_start(during: bool, test_parameters := [[false], [true]]) -> void:
	await _table("S", 1)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if during:
		Reserve.solo_round_and_opener(_t.main)
		await _t.runner.simulate_frames(4)
		assert_bool(Reserve.prompt_open(_t.main)).is_true()
	Reserve.release_seat(_t.main, 2)
	if not during:
		Reserve.solo_round_and_opener(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).is_equal(1)
	assert_bool(await _t.start(_mine)).is_true()


## The host ends round one with reserves waiting. The guest's deadline never expires a local
## question. Even offline, answering the host's own prompt must hand round two to its opener.
@warning_ignore("unused_parameter")
func test_ambush_hands_the_round_to_its_opener(
		opener: int, owner: int, event: String, test_parameters := [
		[1, 1, "link lost"], [2, 1, "link lost"], [1, 2, "link lost"], [2, 2, "link lost"],
		[1, 1, "guest leaves"], [2, 1, "guest leaves"], [1, 2, "guest leaves"], [2, 2, "guest leaves"],
		[1, 1, "timeout"], [2, 1, "timeout"], [1, 2, "timeout"], [2, 2, "timeout"],
		[1, 1, "reply"], [2, 1, "reply"], [1, 2, "reply"], [2, 2, "reply"]]) -> void:
	await _table("O", owner)
	if opener == 1 and owner == 1 and event == "link lost":
		# The next offer must pass the absent guest even if its old slot binding survives.
		var other := _t.unit("gff", 2, "Guest reserve", 1, 3, 64.0, 0.0, {}, ["Ambush"])
		other.unit_properties["ambush_reserve"] = true
	_t.main.opr_army_manager.current_round = 1
	_mine.activate(1)
	if opener == 1:
		await _t.main.hotseat_record_activation(1)
	_theirs.activate(1)
	_t.net.wire.clear()
	_t.main.hotseat_record_activation(3 - opener)
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(CoreActivation.result_pending(_t.main)).is_true()
	assert_bool(Reserve.prompt_open(_t.main)).is_equal(owner == 1)
	assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool:
		return f.t == "request_ambush_turn" and f.to == GUEST)).is_equal(owner == 2)
	match event:
		"link lost":
			_t.net.active = false
			_t.net.is_host = false
			RoundHarness.network_disconnected(_t.main)
		"guest leaves":
			_t.guest_leaves()
		"timeout":
			RoundHarness.set_online_wait_bound(_t.main, 0.3)
			await get_tree().create_timer(0.5).timeout
		"reply":
			if owner == 2:
				_t.net.command_received.emit("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, GUEST)
	if owner == 1:
		await _t.runner.simulate_frames(4)
		assert_bool(Reserve.prompt_open(_t.main)).is_true()
		assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_true()
		assert_bool(CoreActivation.result_pending(_t.main)).is_true()
		if Reserve.prompt_open(_t.main):
			Reserve.keep_waiting(_t.main)
	for _tick in 15:
		if Reserve.round_opener(_t.main) in [1, 2]:
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_false()
	assert_bool(Reserve.awaiting_answer(_t.main)).is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_int(_t.count("P2 Ambush (round 2): no answer")).is_equal(1 if owner == 2 and event != "reply" else 0)
	assert_int(Reserve.round_opener(_t.main)).is_equal(opener)
	if event == "link lost":
		assert_bool(await _t.start(_mine if opener == 1 else _theirs)).is_true()
	else:
		assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "sync_turn_state" and f.p.a == [opener])).is_true()


## P1 acted last. P2 must be able to open even if the host goes offline.
@warning_ignore("unused_parameter")
func test_host_loses_the_link_while_waiting_for_the_opener(
		next_button: bool, answered: bool, test_parameters := [[true, false], [false, true]]) -> void:
	await _table("O", 2)
	_t.main.opr_army_manager.current_round = 1
	_mine.activate(1)
	if next_button:
		await _t.main.hotseat_record_activation(1)
		await _press_next_round()
	else:
		_theirs.activate(1)
		_t.main.hotseat_record_activation(1)
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(_t.net.wire.any(func(frame: Dictionary) -> bool:
		return frame.t == "request_ambush_turn" and frame.to == GUEST)).is_true()
	assert_bool(CoreActivation.result_pending(_t.main)).is_true()
	if answered:   # A reply just before the disconnect must still count.
		_t.net.command_received.emit("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, GUEST)
	_t.net.active = false
	_t.net.is_host = false
	RoundHarness.network_disconnected(_t.main)
	await get_tree().create_timer(0.35).timeout
	assert_int(_t.count("P2 Ambush (round 2): no answer")).is_equal(0 if answered else 1)
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).is_equal(2)
	assert_bool(await _t.start(_theirs)).is_true()


func test_guest_waits_for_host_then_uses_the_turn() -> void:
	await _table("G", 2)
	_t.net.command_received.emit("ambush_placing", {"slot": 2}, 1)
	await _refused(_mine, 2)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	_t.net.command_received.emit("ambush_placing", {"slot": 0}, 1)
	assert_bool(await _t.start(_mine)).is_true()


func _answered() -> bool:
	return _t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "ambush_turn_done")


func test_guest_cannot_activate_while_placing_and_loses_the_question_on_disconnect() -> void:
	await _table("G", 1)
	_t.net.command_received.emit("request_ambush_turn", {"slot": 1, "round": 2}, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	await _refused(_mine, 1)
	_t.net.active = false
	RoundHarness.network_disconnected(_t.main)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_false()
	assert_bool(CoreActivation.result_pending(_t.main)).is_false()
	assert_bool(_answered()).is_false()


func test_host_timeout_releases_the_guest_prompt_without_a_late_answer() -> void:
	await _table("G", 1)
	_t.net.command_received.emit("request_ambush_turn", {"slot": 1, "round": 2}, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	_t.net.command_received.emit("ambush_placing", {"slot": 0}, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_false()
	assert_bool(_answered()).is_false()
	assert_bool(await _t.start(_mine)).is_true()


func test_host_sends_its_question_to_present_and_returning_guests() -> void:
	await _table("O", 1)
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	Host.new(_t.main).sync_state_to_peer(GUEST)
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	var state: Dictionary = {}
	var changes: Array = []
	for frame: Dictionary in _t.net.wire:
		if frame.t == "sync_game_state" and frame.to == GUEST:
			state = frame.p.state
		if frame.t == "ambush_placing" and frame.to == 0:
			changes.append(int(frame.p.slot))
	assert_array(changes).is_equal([1, 0])
	assert_int(int(state.get("ambush_placing", -1))).is_equal(1)


func test_guest_takes_the_placing_side_from_the_full_table() -> void:
	await _table("G", 2)
	_prepare_save()
	var ready := _mine.unit_id
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	state["_host_version"] = _t.net.get_game_version()
	state["turn_state"] = 1
	state["ambush_placing"] = 2
	await Host.new(_t.main).adopt_state(JSON.parse_string(JSON.stringify(state)))
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""}, 1)
	await E2EBoot.settle(get_tree())
	var restored: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(ready)
	assert_object(restored).is_not_null()
	if restored != null:
		await _refused(restored, 2)
		_t.net.command_received.emit("ambush_placing", {"slot": 0}, 1)
		assert_bool(await _t.start(restored)).is_true()


func _cast(seer: GameUnit) -> bool:
	_t.main.solo_begin_cast(seer)
	for child in _t.main.get_children():
		if child is SpellPickerDialog and not child.is_queued_for_deletion():
			(child.get_child(0) as PromptCard).resolve({})
			return true
	return false


func test_cast_waits_for_the_guest_to_place() -> void:
	await _table("O", 2)
	var seer := _t.unit("gff", 1, "Seer", 1, 3, -6.0, 0.0, {}, ["Caster(2)"])
	seer.unit_properties["faction_folder"] = "human_inquisition"
	seer.casts_current = 2
	Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(_cast(seer)).is_false()
	assert_bool(_t.toast_shows("P2 is still placing") or _t.toast_text().contains("P2 is still placing")).is_true()
	_t.net.command_received.emit("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_t.main)}, GUEST)
	await get_tree().create_timer(0.3).timeout
	assert_bool(await _t.start(seer)).is_true()
	assert_bool(_cast(seer)).override_failure_message("\n".join(_t.lines) + _t.toast_text()).is_true()


## The save includes models on the table as spawned in play.
func _prepare_save() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
