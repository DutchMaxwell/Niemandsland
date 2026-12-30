extends GdUnitTestSuite
## Command-channel frame validation in network_manager.gd (_on_raw_command).
## Only listed handlers may run, host-only handlers accept frames from the host peer (1) only,
## and legitimate frames still dispatch. Frames are fed straight into _on_raw_command, exactly as
## the relay transport would deliver them, with the stamped sender id.

const NetworkManagerScript := preload("res://scripts/network_manager.gd")
const HOST := 1
const GUEST := 2


func _make_manager() -> Node:
	# In the tree so Node.multiplayer is valid (no transport: get_unique_id() == 1).
	var nm: Node = auto_free(NetworkManagerScript.new())
	add_child(nm)
	return nm


func _rpc_frame(method: String, args: Array, number: Array = []) -> PackedByteArray:
	return MPCommand.encode("rpc", 1, {"m": method, "a": args}, number)


## A full table of the host; `attempt` keeps two of them apart.
func _table_frame(number: Array = ["a room", 1], attempt := 1) -> PackedByteArray:
	return MPCommand.encode("sync_game_state", 2, {"state": {"table_number": number, "attempt": attempt}})


# ===== a guest that is rebuilding its table holds what changes it =====

## A guest's manager with one unit of one model, and a switch for "the table is being rebuilt".
func _guest_with_unit(rebuilding: Array) -> Array:
	var nm := _make_manager()
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "u1"
	var model := ModelInstance.new()
	model.unit = unit
	model.wounds_max = 3
	model.wounds_current = 3
	unit.models.append(model)
	army.game_units["u1"] = unit
	nm.army_manager = army
	nm.table_rebuilding = func() -> bool: return rebuilding[0]
	return [nm, model]


func test_wounds_that_arrive_during_a_rebuild_are_applied_after_it_in_order() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 2, true]))
	nm._process(0.0)
	assert_int(model.wounds_current).override_failure_message("applied to a half-built table").is_equal(3)
	rebuilding[0] = false
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))   # arrives before the held one ran
	nm._process(0.0)
	assert_int(model.wounds_current).override_failure_message("the held frame was lost or laid over the newer").is_equal(1)


func test_the_return_and_both_marks_arrive_before_the_guest_hears_the_new_round() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var unit := model.unit as GameUnit
	nm.army_manager.current_round = 1
	model.is_alive = false
	model.wounds_current = 0
	nm._on_raw_command(HOST, _rpc_frame("sync_reanimation", ["u1", 2, [["u1", 0, 2, null]]]))
	assert_bool(model.is_alive).is_true()
	assert_int(model.wounds_current).is_equal(2)
	assert_int(unit.unit_properties.get("reanimated_round", -1)).is_equal(2)
	assert_int(unit.unit_properties.get("activation_started_round", -1)).is_equal(2)
	assert_int(nm.army_manager.current_round).is_equal(1)


func test_a_held_start_uses_the_senders_seat_when_it_arrived(known: bool, test_parameters := [[true], [false]]) -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var unit := model.unit as GameUnit
	nm.army_manager.current_round = 1
	model.wounds_current = 1
	if known:
		nm.peer_to_slot[GUEST] = 3
	nm._on_raw_command(GUEST, _rpc_frame("sync_reanimation", ["u1", 1, [["u1", 0, 3, null]]]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_unit_activation", ["u1", true, 1]))
	var seats := {1: 1, 23: 2}
	if not known:
		seats[GUEST] = 3
	nm._on_raw_command(HOST, _rpc_frame("sync_slot_table", [seats]))
	assert_bool(nm.peer_to_slot.has(GUEST)).is_equal(not known)
	assert_int(model.wounds_current).is_equal(1)
	unit.unit_properties["player_id"] = 3
	rebuilding[0] = false
	nm._process(0.0)
	assert_int(model.wounds_current).is_equal(3 if known else 1)
	assert_bool(unit.unit_properties.has("reanimated_round")).is_equal(known)
	assert_bool(unit.unit_properties.has("activation_started_round")).is_equal(known)
	assert_bool(unit.is_activated).is_equal(known)


func test_a_return_for_another_acting_unit_refuses_the_whole_start() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var other := GameUnit.new()
	other.unit_id = "u2"
	var target := ModelInstance.new()
	target.unit = other
	target.wounds_max = 3
	target.wounds_current = 1
	other.models.append(target)
	nm.army_manager.game_units[other.unit_id] = other
	model.wounds_current = 1
	var logger := LineLogger.new()
	OS.add_logger(logger)
	nm._on_raw_command(HOST, _rpc_frame("sync_reanimation", ["u1", 1, [["u1", 0, 3, null], ["u2", 0, 3, null]]]))
	OS.remove_logger(logger)
	assert_array(logger.warnings).has_size(1)
	assert_str(str(logger.warnings)).contains("u2 belongs to a different unit")
	assert_int(model.wounds_current).is_equal(1)
	assert_int(target.wounds_current).is_equal(1)
	assert_bool(model.unit.unit_properties.has("activation_started_round")).is_false()


func test_a_start_arrives_whole_on_the_right_table_or_leaves_it_untouched() -> void:
	var rebuilding := [false]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var unit := model.unit as GameUnit
	unit.unit_properties["player_id"] = 1
	nm.peer_to_slot[GUEST] = 2
	nm.army_manager.current_round = 2
	model.wounds_current = 1
	var healed := ["u1", 0, 3, null]
	var frame := _rpc_frame("sync_reanimation", ["u1", 2, [healed]])
	var logger := LineLogger.new()
	OS.add_logger(logger)
	for bad in [["missing", 0, 1, null], ["u1", 9, 1, null], ["u1", 0, 0, null], ["u1", 0, 4, null]]:
		nm._on_raw_command(HOST, _rpc_frame("sync_reanimation", ["u1", 2, [healed, bad]]))
	nm._on_raw_command(GUEST, frame)
	OS.remove_logger(logger)
	assert_array(logger.warnings).has_size(5)
	for warning in logger.warnings:
		assert_str(warning).contains("u1")
	rebuilding[0] = true
	nm._on_raw_command(HOST, frame)
	nm._process(0.0)
	assert_int(model.wounds_current).is_equal(1)
	assert_bool(unit.unit_properties.has("reanimated_round")).is_false()
	assert_bool(unit.unit_properties.has("activation_started_round")).is_false()
	rebuilding[0] = false
	nm._process(0.0)
	assert_int(model.wounds_current).is_equal(3)
	assert_int(unit.unit_properties.get("reanimated_round", -1)).is_equal(2)
	assert_int(unit.unit_properties.get("activation_started_round", -1)).is_equal(2)
	nm.army_manager.current_round = 3
	nm._on_raw_command(HOST, _rpc_frame("sync_reanimation", ["u1", 3, []]))
	assert_int(unit.unit_properties.get("reanimated_round", -1)).is_equal(3)
	assert_int(unit.unit_properties.get("activation_started_round", -1)).is_equal(3)


func test_frames_held_for_an_overtaken_rebuild_are_dropped_with_the_next_state() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, _table_frame())
	rebuilding[0] = false
	nm._process(0.0)
	assert_int(model.wounds_current).override_failure_message("an older frame was laid over the newer state").is_equal(3)


func test_a_question_waits_behind_the_casualties_sent_before_it() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var seen: Array = []
	nm.command_received.connect(func(type: String, _p: Variant, _f: int) -> void: seen.append([type, model.wounds_current]))
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, MPCommand.encode("request_roll", 2, {"req": 1}))
	assert_array(seen).override_failure_message("asked about a half-built table").is_empty()
	rebuilding[0] = false
	nm._process(0.0)
	assert_array(seen).override_failure_message("the question overtook the casualties").is_equal([["request_roll", 1]])


func test_the_phase_waits_too_and_a_stranger_cannot_empty_the_queue() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	var phases: Array = []
	nm.remote_game_phase_changed.connect(func(phase: int) -> void: phases.append(phase))
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, _rpc_frame("_rpc_set_game_phase", [1]))
	nm._on_raw_command(GUEST, _table_frame())
	assert_array(phases).override_failure_message("the older phase of the state would be laid over it").is_empty()
	rebuilding[0] = false
	nm._process(0.0)
	assert_array(phases).is_equal([1])
	assert_int(model.wounds_current).override_failure_message("another guest's frame emptied the queue").is_equal(1)


## Commands of their own that name a unit or carry table state wait like the rest.
func test_every_command_that_names_table_state_waits() -> void:
	for type: String in ["request_ambush_turn", "second_wind_request", "second_wind_close", "second_wind_spent",
			"activation_check", "activation_mismatch", "correct_unit_activated", "correct_joins", "sync_ai_slots", "redeploy_step",
			"ambush_placing", "aura_ready", "aura_picks"]:
		var rebuilding := [true]
		var nm: Node = _guest_with_unit(rebuilding)[0]
		var seen: Array = []
		nm.command_received.connect(func(t: String, _p: Variant, _f: int) -> void: seen.append(t))
		nm._on_raw_command(HOST, MPCommand.encode(type, 1, {}))
		assert_array(seen).override_failure_message("%s ran on a half-built table" % type).is_empty()
		rebuilding[0] = false
		nm._process(0.0)
		assert_array(seen).override_failure_message("%s was lost" % type).is_equal([type])


## RED: a held figure's place was shown after its player had gone, and no release came for it.
func test_a_preview_that_waits_goes_with_its_sender() -> void:
	var nm: Node = _guest_with_unit([true])[0]
	var at := [7, 0.5, 0.0, 0.5]
	for sent: Array in [[GUEST, [at, true]], [GUEST, [at, false]], [GUEST, [at]], [HOST, [at, true]]]:
		nm._on_raw_command(sent[0], _rpc_frame("move_objects_batch_networked", sent[1]))
	nm._on_peer_disconnected(GUEST)
	assert_array(nm._held_frames.map(func(f: Array) -> Array: return [f[0], f[1]["p"]["a"].size(), f[1]["p"]["a"].size() > 1 and f[1]["p"]["a"][1]])) \
		.is_equal([[GUEST, 2, false], [GUEST, 1, false], [HOST, 2, true]])


func test_a_newer_state_keeps_only_another_guests_army_on_its_way() -> void:
	var rebuilding := [true]
	var nm: Node = _guest_with_unit(rebuilding)[0]
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [3, "Other", 1]))
	nm._on_raw_command(HOST, _rpc_frame("sync_army_header", [1, "Host", 1]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, _table_frame())
	assert_array(nm._held_frames.map(func(f: Array) -> Array: return [f[0], f[1]["p"]["m"]])) \
		.is_equal([[GUEST, "sync_army_header"]])
	nm.drop_held_frames()   # this table's own link drop
	assert_array(nm._held_frames).is_empty()


func _list_unit(seat: int) -> Dictionary:
	return {"unit_id": "new", "unit_properties": {"player_id": seat}, "models": [{"properties": {"player_id": seat}}]}


func _list_object(seat: int) -> Dictionary:
	return {"type": "opr_unit", "game_unit_id": "new", "network_id": seat * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 1, "model_index": 0}


## The own table is free again before the list has reached the others: what its owner does then names units that nobody else
## has built yet. It waits for the army, at the host too, and runs in order once the army stands.
func test_what_an_owner_does_waits_until_the_army_stands() -> void:
	for host: bool in [true, false]:
		var sender := GUEST if host else HOST
		var seat := 2 if host else 1
		var made := _guest_with_unit([false])
		var nm: Node = made[0]
		var model: ModelInstance = made[1]
		nm.is_host = host
		nm.peer_to_slot = {HOST: 1, GUEST: 2, 4: 3}
		var seen: Array = []
		nm.remote_army_unit_received.connect(func(_u: Dictionary, _o: Array, _s: int) -> void: seen.append("unit"))
		nm.remote_army_complete_received.connect(func(_s: int, _r: Dictionary, _p: Array) -> void: seen.append("complete"))
		nm.remote_move_log_received.connect(func(_s: Array) -> void: seen.append("not held"))
		nm._on_raw_command(sender, _rpc_frame("sync_army_header", [seat, "List", 1]))
		nm._on_raw_command(sender, _rpc_frame("sync_model_wounds", ["u1", 0, 2, true]))
		nm._on_raw_command(sender, _rpc_frame("sync_army_unit", [_list_unit(seat), [_list_object(seat)], seat]))
		nm._on_raw_command(sender, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
		nm._on_raw_command(sender, _rpc_frame("sync_army_complete", [seat, {}, []]))
		nm._process(0.0)
		assert_array(seen).override_failure_message("host=%s: the army waited behind its owner's moves" % host) \
			.is_equal(["unit", "complete"])
		assert_int(model.wounds_current).override_failure_message(
			"host=%s: played before the army stood, it is lost" % host).is_equal(3)
		nm.army_is_over(seat, true)   # main: the army stands
		nm._process(0.0)
		assert_int(model.wounds_current).override_failure_message("host=%s: lost or out of order" % host).is_equal(1)
		assert_array(nm._held_frames).is_empty()


## Ready counts once the army stands, and nobody else waits for a list that is not theirs.
func test_ready_waits_for_the_army_and_the_others_do_not() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.is_host = true
	nm.peer_to_slot = {HOST: 1, GUEST: 2, 4: 3}
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "List", 1]))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true]))
	nm._on_raw_command(4, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	assert_int(model.wounds_current).override_failure_message("the third player waited").is_equal(1)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("ready without its army").is_false()
	nm.army_is_over(2, true)
	nm._process(0.0)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).is_true()


## A player who replaces an army that still loads at the host takes their Ready back first and waits for the host's answer: the
## answer comes at once, and the older vote does not count when that army stands. A new vote counts.
func test_a_vote_is_taken_back_while_the_army_still_loads() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.is_host = true
	nm.peer_to_slot = {HOST: 1, GUEST: 2, 4: 3}
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "List", 1]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true]))
	nm._ready_by_slot[2] = true
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [false, 7]))
	assert_bool(bool(nm._ready_by_slot[2])).override_failure_message("the withdrawal waits for the old army").is_false()
	assert_int(model.wounds_current).override_failure_message("what names a unit overtook its army").is_equal(3)
	nm.army_is_over(2, true)
	nm._process(0.0)
	assert_int(model.wounds_current).is_equal(1)
	assert_bool(bool(nm._ready_by_slot[2])).override_failure_message("the vote for the old army counted after all").is_false()
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true]))
	assert_bool(bool(nm._ready_by_slot[2])).is_true()


## What waits for an army belongs to the table it was written for: when the host has loaded another one meanwhile, a Ready that
## waited, or one taken back late, says nothing about the new table.
func test_what_waited_for_an_army_ends_with_its_table() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.is_host = true
	nm.peer_to_slot = {HOST: 1, GUEST: 2, 4: 3}
	nm.table_number.take_over(["a room", 5])
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "List", 1], ["a room", 5]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true], ["a room", 5]))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true], ["a room", 5]))
	assert_int(nm._held_frames.size()).is_equal(2)
	nm.table_number.raise()
	nm.army_is_over(2, true)
	nm._process(0.0)
	assert_array(nm._held_frames).is_empty()
	assert_int(model.wounds_current).override_failure_message("a wound of the old table").is_equal(3)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("a vote for the old table").is_false()
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true], ["a room", 6]))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [false, 7], ["a room", 5]))
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("taken back for the old table").is_true()


## The answer to a withdrawal does not wait for the host's own army to stand at the guest.
func test_the_answer_to_a_withdrawal_passes_the_hosts_army() -> void:
	var nm: Node = _guest_with_unit([false])[0]
	var answers: Array = []
	nm._withdrawal_answer.connect(func(accepted: bool) -> void: answers.append(accepted))
	nm._withdrawal_ticket = 7
	nm._on_raw_command(HOST, _rpc_frame("sync_army_header", [1, "Host", 1]))
	nm._on_raw_command(HOST, _rpc_frame("_rpc_ready_withdrawn", [7]))
	assert_array(answers).override_failure_message("the answer waits for the host's army").is_equal([true])


## An End that is told again after a lost connection passes the turn on once; taken back and given again, it counts anew.
func test_the_same_end_twice_counts_once_at_the_host() -> void:
	var nm: Node = _guest_with_unit([false])[0]
	nm.is_host = true
	nm.peer_to_slot[GUEST] = 2
	nm.army_manager.get_game_unit_by_id("u1").unit_properties["player_id"] = 2
	var heard: Array = []
	nm.remote_activation_updated.connect(func(gu: GameUnit) -> void: heard.append(gu.is_activated))
	for activated: bool in [true, true, false, true]:
		nm._on_raw_command(GUEST, _rpc_frame("sync_unit_activation", ["u1", activated, 1 if activated else 0]))
	assert_array(heard).is_equal([true, false, true])


## The army never came (timeout, refused, its owner left): their Ready was for a table nobody else has. What names the lost
## army does nothing here, everything else they did is played, and so is what a third player sent.
func test_an_army_that_never_came_takes_its_ready_along() -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.is_host = true
	nm.peer_to_slot = {HOST: 1, GUEST: 2, 4: 3}
	nm.slot_to_peer = {1: HOST, 2: GUEST, 3: 4}
	var seen: Array = []
	nm.command_received.connect(func(kind: String, _p: Variant, _from: int) -> void: seen.append(kind))
	nm.armies_on_their_way[3] = 4   # the third player's own list is still on its way
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "List", 1, 7]))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_report_ready", [true, 1, 7]))   # ready with that very import
	nm._on_raw_command(GUEST, MPCommand.encode("aura_ready", 1, {}))
	nm._on_raw_command(GUEST, _rpc_frame("sync_unit_activation", ["new", true, 1]))
	nm._on_raw_command(GUEST, _rpc_frame("move_object_networked", [2 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 1, 0.1, 0.0, 0.1]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(GUEST, MPCommand.encode("request_cancelled", 1, {}))
	nm._on_raw_command(4, _rpc_frame("_rpc_report_ready", [true]))
	nm.army_is_over(2, false)
	nm._process(0.0)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("ready against the old table").is_false()
	assert_array(seen).is_equal(["request_cancelled"])
	assert_int(model.wounds_current).override_failure_message("the rest was lost").is_equal(1)
	assert_int(nm._held_frames.size()).override_failure_message("the third player's Ready went along").is_equal(1)
	nm.army_is_over(3, true)
	nm._process(0.0)
	assert_bool(bool(nm._ready_by_slot.get(3, false))).is_true()


## A request the host had sent before it paused (an Ambush turn question) is not asked again once it is back: its next
## full table is asked from scratch, and a stale answer would answer the wrong question. So does its word that its aura picks
## stand: it says it again when this table stands.
func test_a_held_request_of_the_host_goes_when_it_pauses() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var seen: Array = []
	nm.command_received.connect(func(kind: String, _p: Variant, _from: int) -> void: seen.append(kind))
	nm._on_raw_command(HOST, MPCommand.encode("request_ambush_turn", 1, {"round": 2, "slot": 1}))
	nm._on_raw_command(HOST, MPCommand.encode("aura_ready", 2, {}))
	nm.drop_held_of_host()
	rebuilding[0] = false
	nm._process(0.0)
	assert_array(seen).is_empty()


## The host had refused this guest's Ready and went away before that was handed out: it counts at once, or the way back would
## tell the refused Ready again. A Ready pressed since then stays.
func test_a_ready_the_host_refused_is_off_when_it_pauses(pressed_again: bool, test_parameters := [[false], [true]]) -> void:
	var nm: Node = _guest_with_unit([true])[0]
	nm._local_ready = true
	nm._my_vote = 3
	nm._on_raw_command(HOST, _rpc_frame("_rpc_ready_taken_back", [3]))
	assert_bool(nm.is_local_ready()).override_failure_message("fixture: it does not wait for the table").is_true()
	if pressed_again:
		nm._my_vote = 4
	nm.drop_held_of_host()
	assert_bool(nm.is_local_ready()).is_equal(pressed_again)
	assert_array(nm._held_frames).is_empty()


# ===== unlisted methods (inherited engine methods included) never run =====

func test_unlisted_engine_method_set_is_refused() -> void:
	var nm := _make_manager()
	nm._on_raw_command(GUEST, _rpc_frame("set", ["is_host", true]))
	assert_bool(nm.is_host).is_false()


func test_unlisted_engine_method_set_meta_is_refused() -> void:
	var nm := _make_manager()
	nm._on_raw_command(GUEST, _rpc_frame("set_meta", ["forged", 1]))
	assert_bool(nm.has_meta("forged")).is_false()


# ===== host-only handlers accept the host peer only =====

func test_reject_version_from_guest_is_refused() -> void:
	var nm := _make_manager()
	var rejected: Array = []
	nm.version_rejected.connect(func(host_version: String, _mine: String) -> void:
		rejected.append(host_version))
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_reject_version", ["0.0.0"]))
	assert_int(rejected.size()).is_equal(0)


func test_assign_slot_from_guest_is_refused() -> void:
	var nm := _make_manager()
	nm._on_raw_command(GUEST, _rpc_frame("_rpc_assign_slot", [7]))
	assert_int(nm._my_assigned_slot).is_not_equal(7)


func test_assign_slot_from_host_runs() -> void:
	var nm := _make_manager()
	nm._on_raw_command(HOST, _rpc_frame("_rpc_assign_slot", [7]))
	assert_int(nm._my_assigned_slot).is_equal(7)


# ===== any-peer handlers stay open =====

func test_any_peer_handler_from_guest_runs() -> void:
	var nm := _make_manager()
	nm._on_raw_command(GUEST, _rpc_frame("sync_peer_busy", [true]))
	assert_bool(nm.is_any_remote_peer_busy()).is_true()


# ===== main-owned host-only command types are forwarded from the host only =====

func test_sync_game_state_from_guest_is_not_forwarded() -> void:
	var nm := _make_manager()
	var seen: Array = []
	nm.command_received.connect(func(type: String, _payload: Variant, _from: int) -> void:
		seen.append(type))
	nm._on_raw_command(GUEST, _table_frame())
	assert_int(seen.size()).is_equal(0)


func test_sync_game_state_from_host_is_forwarded() -> void:
	var nm := _make_manager()
	var seen: Array = []
	nm.command_received.connect(func(type: String, _payload: Variant, _from: int) -> void:
		seen.append(type))
	nm._on_raw_command(HOST, _table_frame())
	assert_array(seen).is_equal(["sync_game_state"])


# ===== Clear Table belongs to the host =====

## Only the host's clear replaces the table; a guest's clear and a raw request are ignored, with no answer.
func test_only_the_host_clears_and_a_guest_cannot_ask() -> void:
	var nm := _make_manager()
	var cleared: Array = []
	nm.remote_table_clearing.connect(func() -> void: cleared.append(1))
	nm._on_raw_command(GUEST, _rpc_frame("clear_objects_networked", [["a room", 4], true]))
	assert_array(cleared).override_failure_message("a guest's clear emptied this table").is_empty()
	assert_array(nm.table_number.wire()).override_failure_message("a guest's clear named this table").is_empty()
	nm.is_host = true
	nm._on_raw_command(GUEST, _rpc_frame("request_clear_table", [["a room", 4]]))
	assert_array(cleared).override_failure_message("a guest's request cleared this table").is_empty()
	assert_array(nm.table_number.wire()).override_failure_message("a guest's request named this table").is_empty()
	assert_bool(nm.has_method("request_clear_table")).override_failure_message("the request handler still exists").is_false()
	nm.is_host = false
	nm._on_raw_command(HOST, _rpc_frame("clear_objects_networked", [["a room", 5], true]))
	assert_int(cleared.size()).is_equal(1)
	assert_array(nm.table_number.wire()).is_equal(["a room", 5])


class LineLogger extends Logger:
	var lines: Array[String] = []
	var warnings: Array[String] = []

	func _log_error(_fn: String, _file: String, _line: int, code: String, reason: String, _editor: bool,
			kind: int, _stack: Array) -> void:
		if kind == Logger.ERROR_TYPE_WARNING:
			warnings.append(reason if not reason.is_empty() else code)

	func _log_message(message: String, _error: bool) -> void:
		lines.append(message)


## A clear of another room, or one that names no table, leaves the table and its number, and writes one line. The clear with the
## next number of this room clears.
func test_a_clear_of_another_room_changes_nothing(number: Array, test_parameters := [[["another room", 6]], [[]]]) -> void:
	var nm := _make_manager()
	var seen: Array = []
	nm.remote_table_clearing.connect(func() -> void: seen.append("cleared"))
	nm.remote_table_cleared.connect(func() -> void: seen.append("empty"))
	nm.table_number.take_over(["a room", 5])
	var logger := LineLogger.new()
	OS.add_logger(logger)
	nm._on_raw_command(HOST, _rpc_frame("clear_objects_networked", [number, true]))
	OS.remove_logger(logger)
	assert_array(seen).override_failure_message("%s cleared the table" % [number]).is_empty()
	assert_array(nm.table_number.wire()).is_equal(["a room", 5])
	assert_int(logger.lines.filter(func(l: String) -> bool: return l.begins_with("[TableNumber]")).size()) \
		.override_failure_message("one line says so: %s" % [logger.lines]).is_equal(1)
	nm._on_raw_command(HOST, _rpc_frame("clear_objects_networked", [["a room", 6], true]))
	assert_array(seen).is_equal(["cleared", "empty"])
	assert_array(nm.table_number.wire()).is_equal(["a room", 6])


# ===== every message names the table it was written for =====

## What was written for a table that is gone, for another room, or for no table at all changes nothing, at the host and at
## a guest. The same message with this table's number does its work.
func test_a_message_for_another_table_does_nothing(at_the_host: bool, test_parameters := [[true], [false]]) -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.is_host = at_the_host
	nm.table_number.take_over(["a room", 5])
	for number: Array in [["a room", 4], ["another room", 5], ["another room", 6], []]:
		nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true], number))
		nm._process(0.0)
		assert_int(model.wounds_current).override_failure_message("%s changed the table" % [number]).is_equal(3)
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true], ["a room", 5]))
	assert_int(model.wounds_current).is_equal(1)


## Each kind of message there is, sent by the host and by a guest, planted with the number of the table before: none runs.
## With this table's number every one of them does.
func test_no_kind_of_message_reaches_another_table(at_the_host: bool, test_parameters := [[true], [false]]) -> void:
	var nm: Heard = auto_free(Heard.new())
	add_child(nm)
	nm.is_host = at_the_host
	nm.table_number.take_over(["a room", 5])
	var kinds: Array = []
	for method: String in Array(nm.ANY_PEER_HANDLERS) + ([] if at_the_host else Array(nm.HOST_ONLY_HANDLERS)):
		kinds.append(["rpc", method])
	var sends := RegEx.create_from_string("send_command\\(\"([a-z_]+)\"")
	for path: String in ["network_manager.gd", "main.gd", "owner_requests.gd", "solo/core_activation.gd",
			"solo/second_wind_prompt.gd", "solo/redeploy_setup.gd", "solo/solo_controller.gd", "hud/aura_pick_panel.gd"]:
		for found: RegExMatch in sends.search_all(FileAccess.get_file_as_string("res://scripts/" + path)):
			if found.get_string(1) != "rpc" and not (at_the_host and nm.HOST_ONLY_COMMAND_TYPES.has(found.get_string(1))):
				kinds.append([found.get_string(1), found.get_string(1)])
	kinds = kinds.filter(func(k: Array) -> bool: return not nm.WITHOUT_A_TABLE.has(k[1]))
	assert_int(kinds.size()).override_failure_message("fixture: %s" % [kinds]).is_greater(60)
	for number: Array in [["a room", 4], ["a room", 5]]:
		nm.ran.clear()
		for kind: Array in kinds:
			nm._on_raw_command(HOST if not at_the_host else GUEST, MPCommand.encode(kind[0], 1, {"m": kind[1], "a": []}, number))
		assert_array(nm.ran).is_equal([] if number[1] == 4 else kinds.map(func(k: Array) -> String: return k[1]))


## Another guest stands on the host's new table already. What it sends waits until that table stands here, also behind the
## host's own full table, and goes with it when a still newer one arrives first. A host waits for nothing.
func test_a_message_for_a_table_on_its_way_waits_for_it(overtaken: bool, test_parameters := [[false], [true]]) -> void:
	var made := _guest_with_unit([false])
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm.table_number.take_over(["a room", 5])
	nm._on_raw_command(GUEST + 1, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true], ["a room", 6]))
	nm._on_raw_command(GUEST + 1, MPCommand.encode("request_roll", 2, {"req": 1}, ["a room", 6]))
	var asked: Array = []
	nm.command_received.connect(func(type: String, _what: Variant, _from: int) -> void: asked.append(type))
	nm._process(0.0)
	assert_int(model.wounds_current).override_failure_message("it did not wait for its table").is_equal(3)
	nm._on_raw_command(HOST, _table_frame(["a room", 7 if overtaken else 6]))
	nm.table_number.take_over(["a room", 7 if overtaken else 6])
	nm._process(0.0)
	assert_int(model.wounds_current).is_equal(3 if overtaken else 1)
	assert_array(asked).is_equal(["sync_game_state"] if overtaken else ["sync_game_state", "request_roll"])
	nm.is_host = true
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 2, true], ["a room", 9]))
	nm.table_number.take_over(["a room", 9])
	nm._process(0.0)
	assert_int(model.wounds_current).override_failure_message("a host waited for a guest's table").is_equal(3 if overtaken else 1)


## A full table that names no number is not built: the guest asks the host for it again. A clear without one takes nothing.
func test_a_table_without_a_number_is_asked_for_again() -> void:
	var nm := _make_manager()
	var peer := Transport.of(nm)
	var seen: Array = []
	nm.command_received.connect(func(type: String, _what: Variant, _from: int) -> void: seen.append(type))
	nm.remote_table_clearing.connect(func() -> void: seen.append("cleared"))
	nm._on_raw_command(HOST, _table_frame([]))
	nm._on_raw_command(HOST, _rpc_frame("clear_objects_networked", [[], true]))
	assert_array(seen).is_empty()
	assert_array(peer.sent.map(func(f: Dictionary) -> String: return f["t"])).is_equal(["request_game_state"])
	nm._on_raw_command(HOST, _table_frame())
	assert_array(seen).is_equal(["sync_game_state"])


## The number leaves with every command that is about the table, and with none of the others.
func test_a_command_leaves_with_the_number_of_its_table() -> void:
	var nm := _make_manager()
	var peer := Transport.of(nm)
	nm.table_number.take_over(["a room", 5])
	nm.send_command("rpc", {"m": "sync_model_wounds", "a": []})
	nm.send_command("roll_result", {"req": 1})
	nm.send_command("rpc", {"m": "sync_chat_message", "a": ["hello"]})
	assert_array(peer.sent.map(func(f: Dictionary) -> Array: return f.get("n", []))).is_equal([["a room", 5], ["a room", 5], []])


## What needs no number is named one by one, and each name is one that travels.
func test_what_names_no_table_is_sent_by_somebody() -> void:
	var nm := _make_manager()
	var source := "".join(["network_manager", "main"].map(func(n: String) -> String:
		return FileAccess.get_file_as_string("res://scripts/%s.gd" % n)))
	for what: String in nm.WITHOUT_A_TABLE:
		assert_bool(source.contains("_remote_call(\"%s\"" % what) or source.contains("send_command(\"%s\"" % what)
			or source.contains("== \"%s\"" % what)).override_failure_message("nobody sends %s" % what).is_true()


## A manager that notes what would run instead of running it.
class Heard extends "res://scripts/network_manager.gd":
	var ran: Array = []

	func _deliver(_from_peer: int, env: Dictionary) -> void:
		ran.append(_name_of(env))


## The sender of an army with its real pauses; what it sends is noted instead of sent: [name, table number, import number].
class Paced extends "res://scripts/network_manager.gd":
	var said: Array = []

	func is_multiplayer_active() -> bool:
		return true

	func _is_session_host() -> bool:
		return true

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, _target_peer: int = 0) -> bool:
		said.append([_name_of({"t": type, "p": payload}), number_for(type, payload), (payload["a"] as Array)[-1]])
		return true


## An army goes out unit by unit. When its table is replaced in between, the rest of the old list is not sent: it would carry
## the new table's number and build the army there.
func test_an_army_is_sent_to_its_own_table_only(replaced: bool, test_parameters := [[true], [false]]) -> void:
	var nm := Paced.new()
	auto_free(nm)
	add_child(nm)
	nm.is_host = true
	nm.table_number.take_over(["a room", 5])
	var units: Array[Dictionary] = [_list_unit(1), _list_unit(1)]
	var objects: Array[Array] = [[_list_object(1)], [_list_object(1)]]
	nm.broadcast_army_batched(units, objects, 1, "List", {})
	await get_tree().create_timer(0.35).timeout
	var of := ["a room", 5]
	var tables := func() -> Array: return nm.said.map(func(f: Array) -> Array: return f.slice(0, 2))
	assert_array(tables.call()).override_failure_message("fixture: %s" % [nm.said]) \
		.is_equal([["sync_army_header", of], ["sync_army_unit", of]])
	if replaced:   # as Clear Table and a load do it
		nm.table_number.raise()
		nm.reset_ready_state()
	await get_tree().create_timer(0.7).timeout
	assert_array(tables.call().slice(2)).is_equal([] if replaced else [["sync_army_unit", of], ["sync_army_complete", of]])


## The relay's transport, reduced to what the manager hands it.
class Transport extends RelayMultiplayerPeer:
	var sent: Array = []

	static func of(nm: Node) -> Transport:
		var peer := Transport.new()
		var own := SceneMultiplayer.new()
		nm.get_tree().set_multiplayer(own, nm.get_path())
		own.multiplayer_peer = peer
		return peer

	func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
		return MultiplayerPeer.CONNECTION_CONNECTED

	func send_command(_target_peer: int, data: PackedByteArray) -> Error:
		sent.append(MPCommand.decode(data))
		return OK


# ===== the allow-list is complete and every entry is a real handler =====

func test_allow_list_covers_every_remote_call_and_exists() -> void:
	var nm := _make_manager()
	var script: Script = nm.get_script()
	var consts: Dictionary = script.get_script_constant_map()
	var host_only: Variant = consts.get("HOST_ONLY_HANDLERS")
	var any_peer: Variant = consts.get("ANY_PEER_HANDLERS")
	assert_that(host_only).is_not_null()
	assert_that(any_peer).is_not_null()
	if host_only == null or any_peer == null:
		return
	for name: String in host_only:
		assert_bool(nm.has_method(name)).override_failure_message("missing host-only handler " + name).is_true()
		assert_bool(any_peer.has(name)).override_failure_message("listed twice: " + name).is_false()
	for name: String in any_peer:
		assert_bool(nm.has_method(name)).override_failure_message("missing any-peer handler " + name).is_true()
	# Every name the code sends through _remote_call("...") must be listed.
	var source := FileAccess.get_file_as_string("res://scripts/network_manager.gd")
	var re := RegEx.new()
	re.compile("_remote_call\\(\"([A-Za-z_]+)\"")
	var sent: Array = []
	for m: RegExMatch in re.search_all(source):
		var name := m.get_string(1)
		if not sent.has(name):
			sent.append(name)
	assert_int(sent.size()).is_greater(50)
	for name: String in sent:
		assert_bool(host_only.has(name) or any_peer.has(name)) \
			.override_failure_message("sent but not allow-listed: " + name).is_true()


## A long list still goes out when its owner imports a short one: the rest of the long one is not sent, and every frame names
## its import.
func test_a_newer_list_ends_the_one_still_going_out() -> void:
	var nm := Paced.new()
	auto_free(nm)
	add_child(nm)
	nm.is_host = true
	var units: Array[Dictionary] = [_list_unit(1), _list_unit(1), _list_unit(1)]
	var objects: Array[Array] = [[_list_object(1)], [_list_object(1)], [_list_object(1)]]
	nm.broadcast_army_batched(units, objects, 1, "Long", {})
	await get_tree().create_timer(0.35).timeout
	assert_array(nm.said).override_failure_message("fixture: %s" % [nm.said]).has_size(2)
	nm.broadcast_army_batched(units.slice(0, 1), objects.slice(0, 1), 1, "Short", {})
	await get_tree().create_timer(1.2).timeout
	assert_array(nm.said.map(func(f: Array) -> String: return f[0])).is_equal(["sync_army_header", "sync_army_unit",
		"sync_army_header", "sync_army_unit", "sync_army_complete"])
	var numbers := nm.said.map(func(f: Array) -> int: return f[2])
	assert_array(numbers).is_equal([numbers[0], numbers[0], numbers[2], numbers[2], numbers[2]])
	assert_int(numbers[2]).is_greater(numbers[0])


## What is left of an older import neither fills nor ends the newer one.
func test_an_old_import_neither_fills_nor_ends_a_new_one() -> void:
	var nm := _make_manager()
	nm.is_host = true
	nm.peer_to_slot = {1: 1, GUEST: 2}
	var units: Array = []
	var ends: Array = []
	nm.remote_army_unit_received.connect(func(_unit: Dictionary, objects: Array, _slot: int) -> void: units.append(objects.size()))
	nm.remote_army_complete_received.connect(func(_slot: int, rules: Dictionary, _spells: Array) -> void: ends.append(rules))
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "Long", 2, 5]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [2, "Short", 1, 6]))
	for number: int in [5, 6]:
		nm._on_raw_command(GUEST, _rpc_frame("sync_army_unit", [_list_unit(2), [_list_object(2)], 2, number]))
		nm._on_raw_command(GUEST, _rpc_frame("sync_army_complete", [2, {"import": number}, [], number]))
	assert_array(units).is_equal([1])
	assert_array(ends).is_equal([{"import": 6}])
