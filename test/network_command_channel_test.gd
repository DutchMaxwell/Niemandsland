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


func _rpc_frame(method: String, args: Array) -> PackedByteArray:
	return MPCommand.encode("rpc", 1, {"m": method, "a": args})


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


func test_frames_held_for_an_overtaken_rebuild_are_dropped_with_the_next_state() -> void:
	var rebuilding := [true]
	var made := _guest_with_unit(rebuilding)
	var nm: Node = made[0]
	var model: ModelInstance = made[1]
	nm._on_raw_command(HOST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, MPCommand.encode("sync_game_state", 2, {"state": {}}))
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
	nm._on_raw_command(GUEST, MPCommand.encode("sync_game_state", 3, {"state": {}}))
	assert_array(phases).override_failure_message("the older phase of the state would be laid over it").is_empty()
	rebuilding[0] = false
	nm._process(0.0)
	assert_array(phases).is_equal([1])
	assert_int(model.wounds_current).override_failure_message("another guest's frame emptied the queue").is_equal(1)


## Commands of their own that name a unit or carry table state wait like the rest.
func test_every_command_that_names_table_state_waits() -> void:
	for type: String in ["request_ambush_turn", "second_wind_request", "second_wind_close", "second_wind_spent",
			"activation_check", "activation_mismatch", "correct_unit_activated", "sync_ai_slots", "redeploy_step",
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


func test_a_newer_state_keeps_only_another_guests_army_on_its_way() -> void:
	var rebuilding := [true]
	var nm: Node = _guest_with_unit(rebuilding)[0]
	nm._on_raw_command(GUEST, _rpc_frame("sync_army_header", [3, "Other", 1]))
	nm._on_raw_command(HOST, _rpc_frame("sync_army_header", [1, "Host", 1]))
	nm._on_raw_command(GUEST, _rpc_frame("sync_model_wounds", ["u1", 0, 1, true]))
	nm._on_raw_command(HOST, MPCommand.encode("sync_game_state", 2, {"state": {}}))
	assert_array(nm._held_frames.map(func(f: Array) -> Array: return [f[0], f[1]["p"]["m"]])) \
		.is_equal([[GUEST, "sync_army_header"]])
	nm.drop_held_frames()   # this table's own link drop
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
	nm._on_raw_command(GUEST, MPCommand.encode("sync_game_state", 1, {"state": {}}))
	assert_int(seen.size()).is_equal(0)


func test_sync_game_state_from_host_is_forwarded() -> void:
	var nm := _make_manager()
	var seen: Array = []
	nm.command_received.connect(func(type: String, _payload: Variant, _from: int) -> void:
		seen.append(type))
	nm._on_raw_command(HOST, MPCommand.encode("sync_game_state", 1, {"state": {}}))
	assert_array(seen).is_equal(["sync_game_state"])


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
