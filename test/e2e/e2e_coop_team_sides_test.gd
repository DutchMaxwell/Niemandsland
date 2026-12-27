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

	func broadcast_table_settings(_settings: Dictionary) -> void:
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


func test_guest_ticking_ai_seat_lets_host_pin_coop_without_ring() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	CoopFacade.toggle_ai_seat(gmain, true, 3)
	var guest_msgs := _sent_of(gnet, "sync_ai_slots")
	assert_int(guest_msgs.size()).is_equal(1)

	await CoopFacade.deliver_command(hmain, "sync_ai_slots", guest_msgs[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_equal([3])
	assert_bool(hmain.is_coop_table()).override_failure_message(
		"host must pin co-op itself when a guest ticks an AI seat").is_true()
	var host_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(host_msgs.size()).override_failure_message(
		"host must broadcast the authoritative seats + coop result back to the room").is_equal(1)
	if host_msgs.is_empty():
		return
	assert_int(int(host_msgs[0]["to"])).is_equal(0)
	assert_bool(bool(host_msgs[0]["p"].get("coop", false))).is_true()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	for m in [hmain, gmain]:
		assert_array(m.solo_ai_slots.keys()).is_equal([3])
		assert_bool(m.is_coop_table()).is_true()
		assert_int(m.side_for_slot(1)).is_equal(1)
		assert_int(m.side_for_slot(2)).is_equal(1)
		assert_int(m.side_for_slot(3)).is_equal(2)
	assert_int(_sent_of(gnet, "sync_ai_slots").size()).is_equal(1)
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(1)


func test_guest_unticking_last_ai_seat_clears_coop_on_both_without_ring() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	assert_bool(hmain.is_coop_table()).is_true()
	assert_bool(gmain.is_coop_table()).is_true()
	hnet.sent.clear()
	gnet.sent.clear()

	CoopFacade.toggle_ai_seat(gmain, false, 3)
	var guest_msgs := _sent_of(gnet, "sync_ai_slots")
	assert_int(guest_msgs.size()).is_equal(1)

	await CoopFacade.deliver_command(hmain, "sync_ai_slots", guest_msgs[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).is_empty()
	assert_bool(hmain.is_coop_table()).is_false()
	var host_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(host_msgs.size()).override_failure_message(
		"host must broadcast the cleared seats + coop=false back to the room").is_equal(1)
	if host_msgs.is_empty():
		return
	assert_int(int(host_msgs[0]["to"])).is_equal(0)
	assert_bool(bool(host_msgs[0]["p"].get("coop", true))).is_false()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	for m in [hmain, gmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()
		assert_int(m.side_for_slot(2)).is_equal(2)
	assert_int(_sent_of(gnet, "sync_ai_slots").size()).is_equal(1)
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(1)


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
	assert_int(ai_msgs.size()).override_failure_message(
		"releasing the last AI seat to a joining human must broadcast sync_ai_slots to existing guests").is_equal(1)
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


func test_inflight_guest_ai_tick_for_human_occupied_seat_is_dropped_and_echoed() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var joiner := await _boot(3, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var jmain: Node = joiner["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	# Host already seats a human in P3, while P2 has not yet learned that P3 is occupied.
	hnet.peer_to_slot[99] = 3
	hnet.human_slots = [1, 2, 3]
	gnet.human_slots = [1, 2]

	# P2 ticks "AI plays P3" in flight; host must drop occupied seat 3 and echo empty + coop=false back.
	CoopFacade.toggle_ai_seat(gmain, true, 3)
	var guest_msgs := _sent_of(gnet, "sync_ai_slots")
	assert_int(guest_msgs.size()).is_equal(1)

	await CoopFacade.deliver_command(hmain, "sync_ai_slots", guest_msgs[0]["p"], 42)
	assert_array(hmain.solo_ai_slots.keys()).override_failure_message(
		"host must drop any seat occupied by a connected human from incoming sync_ai_slots").is_empty()
	assert_bool(hmain.is_coop_table()).is_false()
	var host_msgs := _sent_of(hnet, "sync_ai_slots")
	assert_int(host_msgs.size()).is_equal(1)
	if host_msgs.is_empty():
		return
	assert_array(host_msgs[0]["p"]["slots"]).is_empty()
	assert_bool(bool(host_msgs[0]["p"].get("coop", true))).is_false()

	await CoopFacade.deliver_command(gmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	await CoopFacade.deliver_command(jmain, "sync_ai_slots", host_msgs[0]["p"], 1)
	for m in [hmain, gmain, jmain]:
		assert_array(m.solo_ai_slots.keys()).is_empty()
		assert_bool(m.is_coop_table()).is_false()
		assert_int(m.side_for_slot(3)).is_equal(3)
	assert_int(_sent_of(gnet, "sync_ai_slots").size()).is_equal(1)
	assert_int(_sent_of(hnet, "sync_ai_slots").size()).is_equal(1)


func test_guest_unticking_last_ai_drops_host_ai_queues_and_mission_state() -> void:
	var host := await _boot(1, true)
	var guest := await _boot(2, false)
	var hmain: Node = host["main"]
	var gmain: Node = guest["main"]
	var hnet: FakeNet = host["fake"]
	var gnet: FakeNet = guest["fake"]

	CoopFacade.toggle_ai_seat(hmain, true, 3)
	await CoopFacade.deliver_command(gmain, "sync_ai_slots", _last_sent(hnet, "sync_ai_slots")["p"], 1)
	SoloHarness.start(hmain, [3], 1)
	var dummy_unit: GameUnit = auto_free(GameUnit.new())
	hmain.solo_controller.ambush_reserve.append(dummy_unit)
	hnet.sent.clear()
	gnet.sent.clear()

	CoopFacade.toggle_ai_seat(gmain, false, 3)
	# Seed host mission state after guest's local toggle (simulating two separate processes).
	SoloController.mission_reset("round", {"scoring": "round"})
	await CoopFacade.deliver_command(hmain, "sync_ai_slots", _last_sent(gnet, "sync_ai_slots")["p"], 42)
	assert_bool(hmain.solo_controller.ambush_reserve.is_empty()).override_failure_message(
		"host must drop AI queues when a guest unticks the last AI seat").is_true()
	assert_str(SoloController.mission_scoring).override_failure_message(
		"host must drop AI mission state when a guest unticks the last AI seat").is_equal("end")
