extends GdUnitTestSuite
## E2E proof for co-op team-side pinning, live toggle broadcast, disconnect survival,
## full-state catch-up, offline reload and legacy save handling.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const CoopFacade := preload("res://test/support/coop_sides_facade.gd")


class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var human_slots: Array[int] = [1, 2]

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		sent.append({"t": "rpc", "p": {"m": method, "a": args}, "to": target_peer})

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass

	func broadcast_table_settings(_settings: Dictionary, _target_peer: int = 0) -> void:
		pass

	func slot_has_human_peer(slot: int) -> bool:
		return human_slots.has(slot)

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot


var _tables: Array = []
var _root_before: Array
var _tmp_saves: Array[String] = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_tmp_saves.clear()


func after_test() -> void:
	for p in _tmp_saves:
		DirAccess.remove_absolute(p)
	_tmp_saves.clear()
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["fake"]):
			t["fake"].free()
	_tables.clear()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot(slot: int, host: bool, active := true) -> Dictionary:
	var runner: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	var real_net: Node = main.network_manager
	var fake: FakeNet = auto_free(FakeNet.new())
	fake.my_slot = slot
	fake.my_peer = 1 if host else 42
	fake.is_host = host
	fake.active = active
	fake.army_manager = main.opr_army_manager
	fake.peer_to_slot = {1: 1, 42: 2}
	main.network_manager = fake
	main.radial_menu_controller.network_manager = fake
	main.object_manager._network_manager = fake
	var table := {"runner": runner, "main": main, "fake": fake, "real_net": real_net}
	_tables.append(table)
	return table


func _last_sent(fake: FakeNet, cmd_type: String) -> Dictionary:
	for i in range(fake.sent.size() - 1, -1, -1):
		if str(fake.sent[i]["t"]) == cmd_type:
			return fake.sent[i]
	return {}


func _sent_of(fake: FakeNet, cmd_type: String) -> Array:
	return fake.sent.filter(func(e: Dictionary) -> bool: return str(e["t"]) == cmd_type)


func test_host_toggle_pins_coop_and_broadcasts_ai_slots_to_guest() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)

	var msg := _last_sent(hnet, "sync_ai_slots")
	assert_bool(msg.is_empty()).override_failure_message(
		"toggling AI plays P3 must broadcast sync_ai_slots to the room at once").is_false()
	assert_array(msg["p"]["slots"]).is_equal([3])
	assert_bool(bool(msg["p"].get("coop", false))).is_true()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", msg["p"], 1)
	assert_array(gmain.solo_ai_slots.keys()).is_equal([3])
	assert_bool(hmain.is_coop_table()).is_true()
	assert_bool(gmain.is_coop_table()).is_true()
	for m in [hmain, gmain]:
		assert_int(m.side_for_slot(0)).is_equal(0)
		assert_int(m.side_for_slot(1)).is_equal(1)
		assert_int(m.side_for_slot(2)).is_equal(1)
		assert_int(m.side_for_slot(3)).is_equal(2)

	# Swapping AI to slot 1 flips computer side to slot 1 and keeps human partners on side 1.
	hnet.human_slots = [2, 3]
	CoopFacade.toggle_ai_seat(hmain, false, 3)
	CoopFacade.toggle_ai_seat(hmain, true, 1)
	var swap_msg := _last_sent(hnet, "sync_ai_slots")
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", swap_msg["p"], 1)
	for m in [hmain, gmain]:
		assert_int(m.side_for_slot(1)).is_equal(2)
		assert_int(m.side_for_slot(2)).is_equal(1)
		assert_int(m.side_for_slot(3)).is_equal(1)


func test_disconnect_and_guest_leave_keep_coop_and_full_state_restores_it() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	assert_bool(hmain.is_coop_table()).is_true()

	# Guest leaves, then host link drops: pinned co-op must survive both.
	CoopFacade.notify_player_left(hmain, 42)
	hnet.active = false
	CoopFacade.notify_disconnected(hmain)
	assert_bool(hmain.is_coop_table()).is_true()
	assert_int(hmain.side_for_slot(1)).is_equal(1)
	assert_int(hmain.side_for_slot(2)).is_equal(1)
	assert_int(hmain.side_for_slot(3)).is_equal(2)

	# Room resumes and host pushes full state to a fresh guest: guest gets both slots and coop.
	hnet.active = true
	hnet.sent.clear()
	CoopFacade.push_state_to_peer(hmain, 42)
	var full := _last_sent(hnet, "sync_game_state")
	assert_bool(full.is_empty()).is_false()
	assert_bool(bool((full["p"]["state"] as Dictionary).get("coop_table", false))).is_true()
	await CoopFacade.deliver_command(gmain, "sync_game_state", full["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_array(gmain.solo_ai_slots.keys()).is_equal([3])
	assert_bool(gmain.is_coop_table()).is_true()
	assert_int(gmain.side_for_slot(2)).is_equal(1)
	assert_int(gmain.side_for_slot(3)).is_equal(2)


func test_coop_save_loads_offline_and_legacy_save_uses_host_setup() -> void:
	var host := await _boot(1, true)
	var hmain: Node = host["main"]
	var hnet: FakeNet = host["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	var coop_path := "user://e2e_coop_sides_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(coop_path)
	assert_int(hmain.save_manager.save_game(coop_path)).is_equal(OK)

	# Disconnect completely, wipe live state, reload offline: saved co-op mark survives offline.
	hnet.active = false
	hmain.solo_ai_slots.clear()
	hmain.solo_coop_table = false
	assert_int(await hmain.save_manager.load_game(coop_path)).is_equal(OK)
	assert_array(hmain.solo_ai_slots.keys()).is_equal([3])
	assert_bool(hmain.is_coop_table()).is_true()
	assert_int(hmain.side_for_slot(1)).is_equal(1)
	assert_int(hmain.side_for_slot(2)).is_equal(1)
	assert_int(hmain.side_for_slot(3)).is_equal(2)

	# Legacy save without "coop_table": offline load must NOT inherit leftover co-op state.
	var legacy_state: Dictionary = hmain.save_manager.serialize_game_state()
	legacy_state["solo_ai_slots"] = [2]
	legacy_state.erase("coop_table")
	var legacy_path := "user://e2e_coop_legacy_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(legacy_path)
	assert_int(hmain.save_manager.save_state_to_file(legacy_state, legacy_path)).is_equal(OK)
	assert_int(await hmain.save_manager.load_game(legacy_path)).is_equal(OK)
	assert_bool(hmain.is_coop_table()).is_false()
	assert_int(hmain.side_for_slot(1)).is_equal(1)
	assert_int(hmain.side_for_slot(2)).is_equal(2)

	# Same legacy save with AI in seat 3 loaded by an active host: host setup pins co-op.
	legacy_state["solo_ai_slots"] = [3]
	assert_int(hmain.save_manager.save_state_to_file(legacy_state, legacy_path)).is_equal(OK)
	hnet.active = true
	hnet.is_host = true
	assert_int(await hmain.save_manager.load_game(legacy_path)).is_equal(OK)
	CoopFacade.settle_room_after_load(hmain)
	assert_bool(hmain.is_coop_table()).is_true()
	assert_int(hmain.side_for_slot(1)).is_equal(1)
	assert_int(hmain.side_for_slot(2)).is_equal(1)
	assert_int(hmain.side_for_slot(3)).is_equal(2)

	# Loading a co-op save into a room where a human now holds seat 3 releases seat 3 and unpins co-op in the synced table.
	hnet.human_slots = [1, 2, 3]
	hnet.sent.clear()
	assert_int(await hmain.save_manager.load_game(coop_path)).is_equal(OK)
	CoopFacade.settle_room_after_load(hmain)
	CoopFacade.sync_loaded_state_to_clients(hmain)
	assert_array(hmain.solo_ai_slots.keys()).is_empty()
	assert_bool(hmain.is_coop_table()).is_false()
	var loaded_sync := _last_sent(hnet, "sync_game_state")
	assert_bool(loaded_sync.is_empty()).is_false()
	assert_bool(bool((loaded_sync["p"]["state"] as Dictionary).get("coop_table", true))).is_false()


func test_unticking_last_ai_clears_coop_and_broadcasts() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	assert_bool(gmain.is_coop_table()).is_true()

	CoopFacade.toggle_ai_seat(hmain, false, 3)
	var clear_msg := _last_sent(hnet, "sync_ai_slots")
	assert_array(clear_msg["p"]["slots"]).is_empty()
	assert_bool(bool(clear_msg["p"].get("coop", true))).is_false()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", clear_msg["p"], 1)
	assert_bool(hmain.is_coop_table()).is_false()
	assert_bool(gmain.is_coop_table()).is_false()


func test_guest_asks_host_to_toggle_ai_seat_and_ignores_non_host_sync() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var peer3 := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var pmain: Node = peer3["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	# Guest ticks P3: local table unchanged, sends one ask_ai_seat to host (peer 1).
	CoopFacade.toggle_ai_seat(gmain, true, 3)
	assert_array(gmain.solo_ai_slots.keys()).override_failure_message(
		"guest must not mutate solo_ai_slots locally before host answers").is_empty()
	assert_int(_sent_of(gnet, "sync_ai_slots").size()).is_equal(0)
	var asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(asks.size()).override_failure_message("guest must send ask_ai_seat to host").is_equal(1)
	if asks.is_empty():
		return
	assert_int(int(asks[0]["to"])).is_equal(1)
	assert_dict(asks[0]["p"]).is_equal({"slot": 3, "on": true})

	# Non-host sync_ai_slots must be ignored by host and other peers.
	await CoopFacade.deliver_command(hmain, "sync_ai_slots", {"slots": [3], "coop": false}, 42)
	assert_array(hmain.solo_ai_slots.keys()).override_failure_message(
		"host must ignore sync_ai_slots from non-host peer").is_empty()
	await CoopFacade.deliver_command(pmain, "sync_ai_slots", {"slots": [3], "coop": true}, 42)
	assert_array(pmain.solo_ai_slots.keys()).override_failure_message(
		"guest must ignore sync_ai_slots from non-host peer").is_empty()

	# Host processes guest's ask_ai_seat, pins co-op itself and broadcasts to everyone.
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", asks[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_equal([3])
	assert_bool(hmain.is_coop_table()).is_true()
	var host_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(host_msgs.size()).is_equal(1)
	if host_msgs.is_empty():
		return
	assert_int(int(host_msgs[0]["to"])).is_equal(0)
	assert_bool(bool(host_msgs[0]["p"].get("coop", false))).is_true()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	await CoopFacade.deliver_command(pmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	for m in [hmain, gmain, pmain]:
		assert_array(m.solo_ai_slots.keys()).is_equal([3])
		assert_bool(m.is_coop_table()).is_true()
		assert_int(m.side_for_slot(1)).is_equal(1)
		assert_int(m.side_for_slot(2)).is_equal(1)
		assert_int(m.side_for_slot(3)).is_equal(2)

	# Guest unticks last AI seat: local table unchanged until host confirms with drop_mission.
	SoloHarness.start(hmain, [3], 1)
	var dummy_unit: GameUnit = auto_free(GameUnit.new())
	hmain.solo_controller.ambush_reserve.append(dummy_unit)
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()
	CoopFacade.toggle_ai_seat(gmain, false, 3)
	assert_array(gmain.solo_ai_slots.keys()).is_equal([3])
	_assert_mission_kept("guest must not drop mission locally before host confirms untick")
	var unasks := _sent_of(gnet, "ask_ai_seat")
	assert_int(unasks.size()).is_equal(1)
	if unasks.is_empty():
		return
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", unasks[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_empty()
	assert_bool(hmain.is_coop_table()).is_false()
	assert_bool(hmain.solo_controller.ambush_reserve.is_empty()).is_true()
	_assert_mission_dropped("host must drop mission when guest asks to untick last AI seat")
	var clear_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(clear_msgs.size()).is_equal(1)
	if clear_msgs.is_empty():
		return
	assert_bool(bool(clear_msgs[0]["p"].get("drop_mission", false))).is_true()
	_seed_mission()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", clear_msgs[0]["p"], 1)
	_assert_mission_dropped("guest must drop mission on host confirmation with drop_mission")
	_seed_mission()
	await CoopFacade.deliver_command(pmain, "sync_ai_slots", clear_msgs[0]["p"], 1)
	_assert_mission_dropped("third peer must drop mission on host confirmation with drop_mission")
	for m in [hmain, gmain, pmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()


func test_human_joining_last_ai_seat_updates_existing_guest_and_joiner() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	assert_bool(hmain.is_coop_table()).is_true()
	assert_bool(gmain.is_coop_table()).is_true()
	hnet.sent.clear()

	# A third human takes seat 3: host releases P3, unpins co-op, syncs joiner and broadcasts to existing guests.
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)

	var ai_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(ai_msgs.size()).is_equal(1)
	var full := _last_sent(hnet, "sync_game_state")
	assert_bool(full.is_empty()).is_false()
	assert_bool(bool((full["p"]["state"] as Dictionary).get("coop_table", true))).is_false()
	if ai_msgs.is_empty():
		return
	assert_array(ai_msgs[0]["p"]["slots"]).is_empty()
	assert_bool(bool(ai_msgs[0]["p"].get("coop", true))).is_false()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", ai_msgs[0]["p"], 1)
	await CoopFacade.deliver_command(jmain, "sync_game_state", full["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()
		assert_int(m.side_for_slot(3)).is_equal(3)


func test_guest_asking_for_human_occupied_seat_is_refused_with_toast() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	gnet.human_slots = [1, 2]
	_seed_mission()

	CoopFacade.toggle_ai_seat(gmain, true, 3)
	assert_array(gmain.solo_ai_slots.keys()).is_empty()
	var asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(asks.size()).override_failure_message("guest must ask host via ask_ai_seat").is_equal(1)
	if asks.is_empty():
		return

	await CoopFacade.deliver_command(hmain, "ask_ai_seat", asks[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_empty()
	assert_bool(hmain.is_coop_table()).is_false()
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(0)
	var refusals := _sent_of(hnet, "ask_ai_seat")
	assert_int(refusals.size()).override_failure_message(
		"host must send refusal back to the asking guest").is_equal(1)
	if refusals.is_empty():
		return
	assert_int(int(refusals[0]["to"])).is_equal(42)
	assert_str(str(refusals[0]["p"].get("refused", ""))).contains("P3 is a connected human player")

	await CoopFacade.deliver_command(gmain, "ask_ai_seat", refusals[0]["p"], 1)
	var toast := gmain.get_node("UI/SoloActionToast") as Label
	assert_str(toast.text).contains("P3 is a connected human player")
	_assert_mission_kept("refused guest ask must keep mission intact on all tables")
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()


func test_crossing_1_release_p3_and_guest_unticks_p4_both_orders() -> void:
	# Order A: host releases P3 to human first (delayed broadcast), P2 still seeing [3,4] unticks P4.
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	SoloHarness.start(hmain, [4, 3], 1)
	hmain.solo_coop_table = true
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", {"slots": [3, 4], "coop": true}, 1)
	var p4_reserve: GameUnit = auto_free(GameUnit.new())
	hmain.solo_controller.ambush_reserve.append(p4_reserve)
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()

	# Person joins P3 on host (keeps P4 + ambush queue + mission); broadcast [4] is delayed.
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)
	var delayed_rel := _last_sent(hnet, "sync_ai_slots")
	assert_bool(delayed_rel.is_empty()).is_false()
	assert_array(hmain.solo_ai_slots.keys()).is_equal([4])
	assert_bool(hmain.solo_controller.ambush_reserve.is_empty()).is_false()
	hnet.sent.clear()

	# Guest still seeing [3,4] unticks P4 -> asks host; host drops last AI seat P4, its queue and mission!
	CoopFacade.toggle_ai_seat(gmain, false, 4)
	var asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(asks.size()).override_failure_message("crossing 1A: guest must ask host via ask_ai_seat").is_equal(1)
	if asks.is_empty():
		return
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", asks[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_empty()
	assert_bool(hmain.solo_controller.ambush_reserve.is_empty()).override_failure_message(
		"crossing 1A: host must drop P4 ambush queue when guest removes the last remaining AI seat").is_true()
	_assert_mission_dropped("crossing 1A: host must drop mission")
	var final_msg := _last_sent(hnet, "sync_ai_slots")
	assert_bool(bool(final_msg["p"].get("drop_mission", false))).is_true()

	# Delayed [4] arrives at guest first, then final [] + drop_mission arrives at both guest and joiner.
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", delayed_rel["p"], 1)
	_seed_mission()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", final_msg["p"], 1)
	_assert_mission_dropped("crossing 1A: guest must drop mission")
	_seed_mission()
	await CoopFacade.deliver_command(jmain, "sync_ai_slots", final_msg["p"], 1)
	_assert_mission_dropped("crossing 1A: joiner must drop mission")
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()

	# Order B: guest unticks P4 first (host keeps [3] + mission), THEN person takes P3 (all keep mission).
	hnet.human_slots = [1, 2]
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	CoopFacade.toggle_ai_seat(hmain, true, 4)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()

	CoopFacade.toggle_ai_seat(gmain, false, 4)
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", _last_sent(gnet, "ask_ai_seat")["p"], 42)
	var msg_p3 := _last_sent(hnet, "sync_ai_slots")
	assert_array(msg_p3["p"]["slots"]).is_equal([3])
	assert_bool(msg_p3["p"].has("drop_mission")).is_false()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", msg_p3["p"], 1)
	_assert_mission_kept("crossing 1B: removing P4 while P3 remains must keep mission")

	hnet.sent.clear()
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)
	var rel_p3 := _last_sent(hnet, "sync_ai_slots")
	assert_bool(rel_p3["p"].has("drop_mission")).is_false()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", rel_p3["p"], 1)
	await CoopFacade.deliver_command(jmain, "sync_game_state", _last_sent(hnet, "sync_game_state")["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	_assert_mission_kept("crossing 1B: person taking last seat P3 must keep mission on all three tables")
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()


func test_crossing_2_release_last_p3_and_stale_guest_unticks_p3_both_orders() -> void:
	# Order A: host releases last seat P3 first (keeps mission), broadcast delayed; stale P2 unticks P3.
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()

	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)
	var delayed_rel := _last_sent(hnet, "sync_ai_slots")
	var joiner_state := _last_sent(hnet, "sync_game_state")
	hnet.sent.clear()

	# Stale P2 unticks P3: must NOT drop mission locally!
	CoopFacade.toggle_ai_seat(gmain, false, 3)
	_assert_mission_kept("crossing 2A: stale guest unticking P3 must NOT drop mission locally")
	var asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(asks.size()).is_equal(1)
	if asks.is_empty():
		return
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", asks[0]["p"], 42)
	_assert_mission_kept("crossing 2A: host already has [] and must keep mission")
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(0)

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", delayed_rel["p"], 1)
	await CoopFacade.deliver_command(jmain, "sync_game_state", joiner_state["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	_assert_mission_kept("crossing 2A: all three tables must keep the mission")
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()

	# Order B: guest unticks P3 first (host drops mission + broadcasts drop_mission), THEN person joins P3.
	hnet.human_slots = [1, 2]
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()

	CoopFacade.toggle_ai_seat(gmain, false, 3)
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", _last_sent(gnet, "ask_ai_seat")["p"], 42)
	_assert_mission_dropped("crossing 2B: host drops mission on guest untick")
	var drop_msg := _last_sent(hnet, "sync_ai_slots")
	assert_bool(bool(drop_msg["p"].get("drop_mission", false))).is_true()
	_seed_mission()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", drop_msg["p"], 1)
	_assert_mission_dropped("crossing 2B: guest drops mission on host reply")

	hnet.sent.clear()
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)
	await CoopFacade.deliver_command(jmain, "sync_game_state", _last_sent(hnet, "sync_game_state")["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	_assert_mission_dropped("crossing 2B: joiner sees mission dropped")
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()


func _seed_mission() -> void:
	SoloController.mission_reset("round", {"scoring": "round"})
	SoloController.mission_roles = {"attacker": 1, "defender": 3}
	SoloController.mission_vp = [2, 1]
	SoloController.mission_markers = [{"id": 0, "owner": 1, "carried_by": ""}]


func _assert_mission_kept(why: String) -> void:
	assert_str(SoloController.mission_scoring).override_failure_message(why).is_equal("round")
	assert_dict(SoloController.mission_roles).override_failure_message(why).is_equal({"attacker": 1, "defender": 3})
	assert_array(SoloController.mission_vp).override_failure_message(why).is_equal([2, 1])
	assert_int(SoloController.mission_markers.size()).override_failure_message(why).is_equal(1)


func _assert_mission_dropped(why: String) -> void:
	assert_str(SoloController.mission_scoring).override_failure_message(why).is_equal("end")
	assert_dict(SoloController.mission_roles).override_failure_message(why).is_empty()
	assert_array(SoloController.mission_vp).override_failure_message(why).is_equal([0, 0])
	assert_array(SoloController.mission_markers).override_failure_message(why).is_empty()


func test_mission_cleanup_follows_reason_release_refusal_and_manual_untick() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	# (a) Person takes the last computer seat mid-battle: all three tables keep the same mission.
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	_seed_mission()
	hnet.sent.clear()
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	CoopFacade.peer_version_validated(hmain, 99)
	_assert_mission_kept("host must keep mission when a person takes the last AI seat")
	var rel_msg := _last_sent(hnet, "sync_ai_slots")
	assert_bool(rel_msg["p"].has("drop_mission")).is_false()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", rel_msg["p"], 1)
	_assert_mission_kept("existing guest must keep mission when a person takes the last AI seat")
	await CoopFacade.deliver_command(jmain, "sync_game_state", _last_sent(hnet, "sync_game_state")["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	_assert_mission_kept("joiner must keep mission when taking the last AI seat")

	# (b) Refused tick from guest for human-occupied P3: guest keeps mission.
	_seed_mission()
	hnet.sent.clear()
	gnet.sent.clear()
	gnet.human_slots = [1, 2]
	CoopFacade.toggle_ai_seat(gmain, true, 3)
	var ref_asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(ref_asks.size()).is_equal(1)
	if not ref_asks.is_empty():
		await CoopFacade.deliver_command(hmain, "ask_ai_seat", ref_asks[0]["p"], 42)
		await CoopFacade.deliver_command(gmain, "ask_ai_seat", _last_sent(hnet, "ask_ai_seat")["p"], 1)
	assert_array(gmain.solo_ai_slots.keys()).is_empty()
	_assert_mission_kept("guest must keep mission when host refuses an occupied-seat tick")

	# (c) Host unticks the last AI seat by hand: both host and guest drop mission.
	hnet.human_slots = [1, 2]
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	hnet.sent.clear()
	_seed_mission()
	CoopFacade.toggle_ai_seat(hmain, false, 3)
	_assert_mission_dropped("host must drop mission when unticking its own last AI seat")
	var host_untick := _last_sent(hnet, "sync_ai_slots")
	assert_bool(bool(host_untick["p"].get("drop_mission", false))).is_true()
	_seed_mission()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_untick["p"], 1)
	_assert_mission_dropped("guest must drop mission on host manual untick")

	# (d) Guest unticks the last AI seat by hand: host drops and broadcasts drop_mission to all guests.
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	hnet.sent.clear()
	gnet.sent.clear()
	_seed_mission()
	CoopFacade.toggle_ai_seat(gmain, false, 3)
	var guest_untick := _sent_of(gnet, "ask_ai_seat")
	assert_int(guest_untick.size()).is_equal(1)
	if guest_untick.is_empty():
		return
	await CoopFacade.deliver_command(hmain, "ask_ai_seat", guest_untick[0]["p"], 42)
	_assert_mission_dropped("host must drop mission when guest unticks the last AI seat")
	var host_echo := _last_sent(hnet, "sync_ai_slots")
	assert_bool(bool(host_echo["p"].get("drop_mission", false))).is_true()
	_seed_mission()
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_echo["p"], 1)
	_assert_mission_dropped("asking guest drops mission on host reply")
	_seed_mission()
	await CoopFacade.deliver_command(jmain, "sync_ai_slots", host_echo["p"], 1)
	_assert_mission_dropped("other guests drop mission on host reply")


func test_guest_untick_during_host_import_in_flight_is_refused_with_toast() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	hnet.sent.clear()
	gnet.sent.clear()

	# Host is mid-import / restore lock: guest's untick must be refused with a toast, leaving seat 3 intact.
	var gen: int = await hmain.save_manager.begin_restore()
	CoopFacade.toggle_ai_seat(gmain, false, 3)
	var asks := _sent_of(gnet, "ask_ai_seat")
	assert_int(asks.size()).is_equal(1)
	if not asks.is_empty():
		await CoopFacade.deliver_command(hmain, "ask_ai_seat", asks[0]["p"], 42)
	hmain.save_manager.end_restore(gen)

	assert_bool(hmain.solo_ai_slots.has(3)).override_failure_message(
		"guest untick during host import/restore must not clear AI seat 3").is_true()
	assert_bool(hmain.is_coop_table()).is_true()
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(0)
	var refusals := _sent_of(hnet, "ask_ai_seat")
	assert_int(refusals.size()).is_equal(1)
	if not refusals.is_empty():
		assert_int(int(refusals[0]["to"])).is_equal(42)
		assert_str(str(refusals[0]["p"].get("refused", ""))).contains("currently loading")
		await CoopFacade.deliver_command(gmain, "ask_ai_seat", refusals[0]["p"], 1)


func test_request_game_state_carries_coop_and_superseded_table_drops_coop() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]

	hnet.validated_peers = {42: true}
	CoopFacade.toggle_ai_seat(hmain, true, 3)
	hnet.sent.clear()

	# (a) Guest asks for the whole table via request_game_state -> receives solo_ai_slots + coop_table.
	await CoopFacade.deliver_command(hmain, "request_game_state", {}, 42)
	var full := _last_sent(hnet, "sync_game_state")
	assert_bool(full.is_empty()).override_failure_message(
		"request_game_state must answer with sync_game_state").is_false()
	if full.is_empty():
		return
	var coop_state: Dictionary = full["p"]["state"]
	assert_array(coop_state.get("solo_ai_slots", [])).is_equal([3])
	assert_bool(bool(coop_state.get("coop_table", false))).is_true()

	await CoopFacade.deliver_command(gmain, "sync_game_state", full["p"], 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(gmain.is_coop_table()).is_true()
	assert_bool(gmain.solo_ai_slots.has(3)).is_true()

	# (b) Two tables arrive in a row: older co-op table is superseded by newer plain table ->
	# newest table wins and co-op flag is cleared.
	var plain_state: Dictionary = coop_state.duplicate(true)
	plain_state["solo_ai_slots"] = []
	plain_state["coop_table"] = false
	plain_state["table_replaced"] = true
	var gen: int = await gmain.save_manager.begin_restore()
	CoopFacade.deliver_command(gmain, "sync_game_state", {"state": coop_state}, 1)
	CoopFacade.deliver_command(gmain, "sync_game_state", {"state": plain_state}, 1)
	gmain.save_manager.end_restore(gen)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(gmain.is_coop_table()).override_failure_message(
		"superseded co-op table must not re-enable coop after newer plain table wins").is_false()
	assert_array(gmain.solo_ai_slots.keys()).is_empty()
