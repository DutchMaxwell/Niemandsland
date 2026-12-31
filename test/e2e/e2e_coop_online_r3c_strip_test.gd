extends GdUnitTestSuite
## Partner deployment strip and per-seat hand-over in online co-op: each human seat places and
## closes via its own strip, closed seats wait without buttons, refusals toast only the acting
## peer, watchers have no buttons, and stale/post-guide actions are ignored.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")


class WiredNet extends "res://scripts/network_manager.gd":
	var peers_by_id: Dictionary = {}
	var my_peer: int = 1
	var my_slot: int = 1
	var _remote_sender: int = 0
	var connected: bool = true

	func is_multiplayer_active() -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _remote_sender

	func send_command(cmd_type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		var targets: Array = [target_peer] if target_peer > 0 else peers_by_id.keys()
		for pid in targets:
			if int(pid) == my_peer:
				continue
			var raw: Variant = peers_by_id.get(int(pid))
			if is_instance_valid(raw) and (raw as WiredNet).connected:
				(raw as WiredNet).command_received.emit(cmd_type, payload, my_peer)
		return true

	func _remote_call(method: String, args: Array = [], target_peer: int = 0) -> void:
		if not connected:
			return
		var targets: Array = [target_peer] if target_peer > 0 else peers_by_id.keys()
		for pid in targets:
			if int(pid) == my_peer:
				continue
			var raw: Variant = peers_by_id.get(int(pid))
			if not is_instance_valid(raw) or not (raw as WiredNet).connected:
				continue
			var dst := raw as WiredNet
			var prev := dst._remote_sender
			dst._remote_sender = my_peer
			dst.callv(method, args)
			dst._remote_sender = prev

	func _remote_call_unreliable(_method: String, _args: Array = [], _target_peer: int = 0) -> void:
		pass


class StubLobby extends "res://scripts/internet_lobby.gd":
	var unnamed: bool = false

	func has_unnamed_peers() -> bool:
		return unnamed


var _tables: Array = []
var _root_before: Array
var _next_net_id: int = 5100


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	ActionReservation.reset()
	SoloController.mission_reset("end", {})


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			if t["net"].get_parent() != null:
				t["net"].get_parent().remove_child(t["net"])
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_room(with_watcher := false) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var gmain: Node = grun.scene()
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	var wmain: Node = null
	var wnet: WiredNet = null
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.army_manager = hmain.opr_army_manager
	hnet.connected_peers.assign([42, 44] if with_watcher else [42])
	hnet.validated_peers = {42: true, 44: true} if with_watcher else {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2, 44: 4} if with_watcher else {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42, 4: 44} if with_watcher else {1: 1, 2: 42}
	hnet.player_names = {1: "HostName", 42: "PartnerName"}
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.army_manager = gmain.opr_army_manager
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.player_names = hnet.player_names.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	var entries: Array = [[hmain, hnet], [gmain, gnet]]
	var peer_map := {1: hnet, 42: gnet}
	if with_watcher:
		var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		wmain = wrun.scene()
		wnet = WiredNet.new()
		wnet.is_host = false
		wnet.host_seat = 1
		wnet.my_slot = 4
		wnet.my_peer = 44
		wnet.army_manager = wmain.opr_army_manager
		wnet.peer_to_slot = hnet.peer_to_slot.duplicate()
		wnet.slot_to_peer = hnet.slot_to_peer.duplicate()
		wnet.player_names = hnet.player_names.duplicate()
		wnet.table_number.take_over(hnet.table_number.wire())
		peer_map[44] = wnet
		entries.append([wmain, wnet])
	for entry in entries:
		(entry[1] as WiredNet).peers_by_id = peer_map.duplicate()
	await hrun.simulate_frames(4)
	for entry in entries:
		var m: Node = entry[0]
		var n: WiredNet = entry[1]
		var real_net: Node = m.network_manager
		m.add_child(n)
		n.table_rebuilding = func() -> bool: return m.save_manager != null and m.save_manager.is_restore_in_flight()
		Facade.wire_net_signals(m, n)
		m.network_manager = n
		m.radial_menu_controller.network_manager = n
		m.object_manager._network_manager = n
		_tables.append({"main": m, "net": n, "real_net": real_net})
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		m.opr_army_manager.model_library = null
		for seat in [1, 2, 3]:
			var a := OPRApiClient.OPRArmy.new()
			a.id = "army_%d" % seat
			a.name = "Army %d" % seat
			a.game_system = "gf"
			a.game_system_abbrev = "gf"
			a.faction_folder = "battle_brothers"
			m.opr_army_manager.armies[seat] = a
		m.solo_coop_table = true
		m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.start(m, [3], 1)
		m.solo_controller.network_manager = n
		Facade.set_fast_batch(m)
	return {"hmain": hmain, "hnet": hnet, "gmain": gmain, "gnet": gnet, "wmain": wmain, "wnet": wnet}


func _add_unit(room: Dictionary, pid: int, uid: String, title: String, pos: Vector3, extra_rules: Array = []) -> Dictionary:
	var out := {}
	var base_net := _next_net_id
	_next_net_id += 4
	for key in ["hmain", "gmain", "wmain"]:
		var m: Node = room.get(key)
		if m == null:
			continue
		var gu := E2EBoot.make_unit(m, pid, title, [pos])
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = pid
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["special_rules"] = extra_rules.duplicate()
		gu.unit_properties["game_system"] = "gf"
		gu.unit_properties["faction_folder"] = "battle_brothers"
		m.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		mi.node.set_meta("network_id", base_net)
		if m.object_manager != null and mi.node.get_parent() != m.object_manager:
			mi.node.reparent(m.object_manager)
		out[key] = gu
	return out


func _move_all(u: Dictionary, pos: Vector3) -> void:
	for key in u:
		((u[key] as GameUnit).models[0] as ModelInstance).node.global_position = pos


## 1. Partner places via partner's own strip; host cannot hand over a connected partner's unit.
func test_partner_strip_places_own_unit_and_refuses_host_taking_connected_partners_unit() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var _h1 := _add_unit(room, 1, "u_c1_h1", "HostOne", tray)
	var p1 := _add_unit(room, 2, "u_c1_p1", "PartnerDrop", tray, ["Ambush"])
	var _ai1 := _add_unit(room, 3, "u_c1_ai1", "NachtA", tray)
	var _ai2 := _add_unit(room, 3, "u_c1_ai2", "NachtB", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	# Partner places P2's Ambush unit on the table; host presses host's "Unit placed" -> refused.
	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c1_p1")).override_failure_message(
		"Host 'Unit placed' must not hand over a connected partner's unit").is_false()
	assert_str(Facade.toast_text(hmain)).contains("Nothing new")

	# Partner's strip shows both "Unit placed" and "No units left" and hands over P2's unit.
	var gbtn1 := Facade.deploy_panel_btn1(gmain)
	var gbtn2 := Facade.deploy_panel_btn2(gmain)
	assert_bool(gbtn1 != null and gbtn1.visible).override_failure_message(
		"Partner strip must show Unit placed button").is_true()
	assert_bool(gbtn2 != null and gbtn2.visible).override_failure_message(
		"Partner strip must show No units left button while AI has units left").is_true()
	gbtn1.pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c1_p1")).override_failure_message(
		"Partner's Unit placed button must record partner's placed unit at host").is_true()
	assert_bool(SoloController.unit_in_reserve(p1["hmain"] as GameUnit)).is_false()
	assert_bool(SoloController.unit_in_reserve(p1["gmain"] as GameUnit)).is_false()


## 2. Closing in either order switches the closed player's strip to Waiting (no buttons) while
##    keeping the open player's strip active, and enters PLAYING when the second closes.
func test_both_orders_of_strip_close_show_waiting_panel_and_finish_to_playing() -> void:
	var tray := Vector3(5.0, 0.0, 0.0)
	# (a) Host closes first, then partner closes via partner's own strip.
	var room_a := await _boot_room()
	var hmain: Node = room_a["hmain"]
	var gmain: Node = room_a["gmain"]
	var h1 := _add_unit(room_a, 1, "u_c2a_h1", "HostTwoA", tray)
	var p1 := _add_unit(room_a, 2, "u_c2a_p1", "PartnerTwoA", tray)
	var ai1 := _add_unit(room_a, 3, "u_c2a_ai", "NachtTwoA", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	_move_all(h1, Vector3(-0.3, 0.0, 0.3))
	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	_move_all(ai1, Vector3(0.0, 0.0, -0.3))
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.deploy_panel_btn1(hmain).visible).override_failure_message(
		"Closed host strip must hide buttons while waiting for partner").is_false()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Waiting for")
	assert_bool(Facade.deploy_panel_btn2(gmain).visible).override_failure_message(
		"Open partner strip must keep its buttons after host closes").is_true()

	Facade.deploy_panel_btn2(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_bool(Facade.deploy_panel_visible(gmain)).is_false()

	# (b) Partner closes first via partner's own strip, then host closes.
	var room_b := await _boot_room()
	var hmain2: Node = room_b["hmain"]
	var gmain2: Node = room_b["gmain"]
	var h2 := _add_unit(room_b, 1, "u_c2b_h1", "HostTwoB", tray)
	var p2 := _add_unit(room_b, 2, "u_c2b_p1", "PartnerTwoB", tray)
	var ai2 := _add_unit(room_b, 3, "u_c2b_ai", "NachtTwoB", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain2)
	await E2EBoot.settle(get_tree(), 4)

	_move_all(h2, Vector3(-0.3, 0.0, 0.3))
	_move_all(p2, Vector3(0.3, 0.0, 0.3))
	_move_all(ai2, Vector3(0.0, 0.0, -0.3))
	Facade.deploy_panel_btn2(gmain2).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain2, 2)).is_true()
	assert_bool(Facade.deploy_panel_btn1(gmain2).visible).override_failure_message(
		"Closed partner strip must hide buttons while waiting for host").is_false()
	assert_str(Facade.deploy_panel_text(gmain2)).contains("Waiting for")
	assert_bool(Facade.deploy_panel_btn2(hmain2).visible).override_failure_message(
		"Open host strip must keep its buttons after partner closes").is_true()

	Facade.deploy_panel_btn2(hmain2).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)


## 3. Partner refusals toast only the partner (not the host) and remote previews cannot place.
func test_partner_refusal_toasts_partner_only_and_remote_preview_cannot_place() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var _h1 := _add_unit(room, 1, "u_c3_h1", "HostThree", tray)
	var p1 := _add_unit(room, 2, "u_c3_p1", "PartnerOnTray", tray)
	var _ai1 := _add_unit(room, 3, "u_c3_ai", "NachtThree", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	# Partner holds a remote preview over the board and presses "Unit placed" -> refused at rest.
	var p_mod: ModelInstance = (p1["hmain"] as GameUnit).models[0]
	var p_nid := int(p_mod.node.get_meta("network_id"))
	Facade.note_remote_preview(hmain, p_nid, p_mod.node, 42, Vector3(0.3, 0.0, 0.3))
	Facade.clear_toast(hmain)
	Facade.clear_toast(gmain)
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c3_p1")).override_failure_message(
		"Remote preview over board must not count for partner Unit placed").is_false()
	assert_str(Facade.toast_text(gmain)).contains("Nothing new")
	assert_str(Facade.toast_text(hmain)).override_failure_message(
		"Partner refusal must not toast the host").is_empty()

	# Partner presses "No units left" with unit still on tray -> refused, toasts partner only.
	Facade.clear_toast(hmain)
	Facade.clear_toast(gmain)
	Facade.deploy_panel_btn2(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()
	assert_str(Facade.toast_text(gmain)).contains("PartnerOnTray")
	assert_str(Facade.toast_text(hmain)).is_empty()


## 4. Watchers see no buttons; watcher, stale-step, and post-guide actions are ignored.
func test_watcher_sees_no_buttons_and_forged_or_stale_actions_are_ignored() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gnet: WiredNet = room["gnet"]
	var wmain: Node = room["wmain"]
	var wnet: WiredNet = room["wnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(room, 1, "u_c4_h1", "HostFour", tray)
	var p1 := _add_unit(room, 2, "u_c4_p1", "PartnerFour", tray)
	var ai1 := _add_unit(room, 3, "u_c4_ai", "NachtFour", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	assert_bool(Facade.deploy_panel_visible(wmain)).is_true()
	assert_bool(Facade.deploy_panel_btn1(wmain).visible).override_failure_message(
		"Watcher strip must not show buttons").is_false()
	assert_bool(Facade.deploy_panel_btn2(wmain).visible).is_false()

	_move_all(h1, Vector3(-0.3, 0.0, 0.3))
	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	_move_all(ai1, Vector3(0.0, 0.0, -0.3))
	var cur_step := int(Facade.deploy_fsm(hmain).get("step", 0))
	# Forged watcher action and stale-step partner action are both ignored.
	wnet.send_command("coop_deploy_action", {"action": "done", "step": cur_step}, 1)
	gnet.send_command("coop_deploy_action", {"action": "done", "step": cur_step - 1}, 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 4)).is_false()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	# After play begins, a late deploy action must not write into deploy state.
	hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var before_fsm := Facade.deploy_fsm(hmain)
	gnet.send_command("coop_deploy_action", {"action": "done", "step": cur_step}, 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_dict(Facade.deploy_fsm(hmain)).is_equal(before_fsm)


## 5. Phased mission: partner strip shows only Unit placed (no close button), rejects forged
##    close actions, and records partner placements toward the phase quota.
func test_phased_mission_partner_strip_places_own_unit_without_close_button() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var inch := 0.0254
	var _h1 := _add_unit(room, 1, "u_c5_h1", "HostFive", tray)
	var p1 := _add_unit(room, 2, "u_c5_p1", "PartnerFive", tray)
	var _ai1 := _add_unit(room, 3, "u_c5_ai", "NachtFive", tray)
	await Facade.start_mission_deploy(hmain, "the_raid", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	assert_bool(Facade.deploy_panel_btn1(gmain).visible).override_failure_message(
		"Phased partner strip must show Unit placed").is_true()
	assert_bool(Facade.deploy_panel_btn2(gmain).visible).override_failure_message(
		"Phased partner strip must not show a close button").is_false()

	var cur_step := int(Facade.deploy_fsm(hmain).get("step", 0))
	gnet.send_command("coop_deploy_action", {"action": "done", "step": cur_step}, 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	_move_all(p1, Vector3(20.0 * inch, 0.0, -20.0 * inch))
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c5_p1")).override_failure_message(
		"Partner phased Unit placed must record partner unit").is_true()


## 6. Settled departed partner: host Unit placed can hand over the settled unoccupied seat's unit.
func test_host_can_place_for_settled_departed_partner_seat() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var _h1 := _add_unit(room, 1, "u_c6_h1", "HostSix", tray)
	var p1 := _add_unit(room, 2, "u_c6_p1", "PartnerDeparted", tray)
	var _ai1 := _add_unit(room, 3, "u_c6_ai", "NachtSix", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	gnet.connected = false
	Facade.peer_disconnected(hnet, 42)
	hnet.seat_is_settled(2)
	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c6_p1")).override_failure_message(
		"Host Unit placed must accept a settled departed partner's unit").is_true()


## 7. Host closes own seat (strip enters Waiting with no buttons), then partner disconnects and
##    settles: host's strip automatically regains its buttons so host can finish seat 2.
func test_closed_host_regains_buttons_when_partner_departs_and_settles() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(room, 1, "u_c7_h1", "HostSeven", tray)
	var p1 := _add_unit(room, 2, "u_c7_p1", "PartnerSeven", tray)
	var ai1 := _add_unit(room, 3, "u_c7_ai", "NachtSeven", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	_move_all(h1, Vector3(-0.3, 0.0, 0.3))
	_move_all(ai1, Vector3(0.0, 0.0, -0.3))
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn1(hmain).visible).is_false()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Waiting for")

	gnet.connected = false
	Facade.peer_disconnected(hnet, 42)
	hnet.seat_is_settled(2)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn2(hmain).visible).override_failure_message(
		"Host must regain close button once departed partner's seat settles").is_true()

	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)


## 8. Host link drop during guided deployment: pressing Unit placed on the surviving host strip
##    must refuse before scanning any seat, explain why on the strip, and never spend a partner's
##    unconfirmed Ambush unit standing on the board.
func test_host_unit_placed_during_link_drop_refuses_and_preserves_partner_ambush() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var _h1 := _add_unit(room, 1, "u_c8_h1", "HostEight", tray)
	var p_amb := _add_unit(room, 2, "u_c8_pa", "PartnerAmbush", tray, ["Ambush"])
	var _ai1 := _add_unit(room, 3, "u_c8_ai", "NachtEight", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	var p_gu: GameUnit = p_amb["hmain"]
	assert_bool(SoloController.unit_in_reserve(p_gu)).is_true()
	# Partner puts the Ambush unit on the board (unconfirmed) while host's unit stays on tray.
	_move_all(p_amb, Vector3(0.3, 0.0, 0.3))

	# Host link drops with known table; host presses Unit placed on the surviving strip.
	hnet.connected = false
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)

	assert_str(Facade.toast_text(hmain)).contains("connection")
	assert_str(Facade.deploy_panel_text(hmain)).override_failure_message(
		"Host strip must explain why Unit placed was refused while link is down").contains("connection")
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c8_pa")).override_failure_message(
		"Host Unit placed during link drop must not credit partner's Ambush unit").is_false()
	assert_bool(SoloController.unit_in_reserve(p_gu)).override_failure_message(
		"Partner's unconfirmed Ambush unit must stay in reserve during host link drop").is_true()


## 9. Same-prompt press race: with two AI units left, both players put down a legal unit and press
##    on the same prompt; host's press is credited and bumps the step, so the delayed partner press
##    carrying the old step is refused with room state instead of spending the next turn. Existing
##    seat closes survive a credited placement's step bump.
func test_same_prompt_press_bumps_step_so_delayed_partner_press_cannot_spend_next_turn() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(room, 1, "u_c9_h1", "HostNine", tray)
	var p1 := _add_unit(room, 2, "u_c9_p1", "PartnerNine", tray)
	var _ai1 := _add_unit(room, 3, "u_c9_ai1", "NachtNineA", tray)
	var _ai2 := _add_unit(room, 3, "u_c9_ai2", "NachtNineB", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	var step_before := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(step_before).is_greater(0)

	# Both players place a legal unit on the same prompt; host acts first.
	_move_all(h1, Vector3(-0.3, 0.0, 0.3))
	_move_all(p1, Vector3(0.3, 0.0, 0.3))
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)

	var step_after := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c9_h1")).is_true()
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c9_p1")).is_false()
	assert_int(step_after).override_failure_message(
		"Crediting a placement must bump the deploy step").is_greater(step_before)

	# Delayed partner press carrying the old step must be refused and send fresh room state.
	var gfsm_old := Facade.deploy_fsm(gmain)
	gfsm_old["step"] = step_before
	Facade.set_deploy_fsm(gmain, gfsm_old)
	gnet.send_command("coop_deploy_action", {"action": "placed", "step": step_before}, 1)
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c9_p1")).override_failure_message(
		"Delayed partner press with old step must not credit partner's unit").is_false()
	assert_int(int(Facade.deploy_fsm(gmain).get("step", 0))).override_failure_message(
		"Refusing a stale-step press must refresh the guest with the current room state").is_equal(step_after)

	# Host closes seat 1, then partner credits p1 on the live strip: host seat 1 must stay closed.
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c9_p1")).is_true()
	assert_bool(Facade.seat_has_close(hmain, 1)).override_failure_message(
		"Partner's credited placement must keep host's already-closed seat closed").is_true()


## 10. Partner returns to a settled seat after host recovered buttons: targeted join room state
##     must hide host's recovered buttons back to Waiting while partner gets its buttons.
func test_partner_return_to_settled_seat_hides_hosts_recovered_buttons() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(room, 1, "u_c10_h1", "HostTen", tray)
	var _p1 := _add_unit(room, 2, "u_c10_p1", "PartnerTen", tray)
	var ai1 := _add_unit(room, 3, "u_c10_ai", "NachtTen", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	# Host closes seat 1 -> buttons hidden; partner departs and settles -> host regains buttons.
	_move_all(h1, Vector3(-0.3, 0.0, 0.3))
	_move_all(ai1, Vector3(0.0, 0.0, -0.3))
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn2(hmain).visible).is_false()

	gnet.connected = false
	Facade.peer_disconnected(hnet, 42)
	hnet.seat_is_settled(2)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn2(hmain).visible).is_true()

	# Partner returns to settled seat 2 before host acts -> targeted join update goes to peer 42.
	gnet.connected = true
	hnet.connected_peers.append(42)
	hnet.validated_peers[42] = true
	hnet.peer_to_slot[42] = 2
	hnet.slot_to_peer[2] = 42
	hmain.call("_broadcast_coop_room_state", 42)
	await E2EBoot.settle(get_tree(), 4)

	assert_bool(Facade.deploy_panel_btn1(hmain).visible).override_failure_message(
		"Partner return must hide host's recovered buttons again").is_false()
	assert_bool(Facade.deploy_panel_btn2(hmain).visible).override_failure_message(
		"Partner return must hide host's recovered close button again").is_false()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Waiting for")
	assert_bool(Facade.deploy_panel_btn2(gmain).visible).override_failure_message(
		"Returning partner must see its own close button").is_true()


## 11. While host waits for the relay roster after a rejoin, BOTH Unit placed and No units left
##     from the guest are refused over the wire with the connection warning, guest buttons stay
##     disabled, no unit is credited, no seat closes, and on-board Ambush keeps its reserve.
func test_guest_placed_and_done_refused_while_host_waits_for_roster_keeping_ambush_reserve() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_c11_h1", "HostEleven", tray)
	var pa := _add_unit(room, 2, "u_c11_pa", "PartnerAmbushEleven", tray, ["Ambush"])
	_add_unit(room, 3, "u_c11_ai1", "NachtElevenA", tray)
	_add_unit(room, 3, "u_c11_ai2", "NachtElevenB", tray)
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)
	var p_gu: GameUnit = pa["hmain"]
	assert_bool(SoloController.unit_in_reserve(p_gu)).is_true()
	_move_all(pa, Vector3(0.3, 0.0, 0.3))

	# Host waits for roster after room recovery; guest rejoins and gets targeted room state.
	lobby.unnamed = true
	hmain.call("_broadcast_coop_room_state", 42)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn1(gmain).is_visible_in_tree()).override_failure_message(
		"Guest Unit placed button must be hidden while host waits for roster").is_false()
	assert_bool(Facade.deploy_panel_btn2(gmain).is_visible_in_tree()).override_failure_message(
		"Guest No units left button must be hidden while host waits for roster").is_false()
	assert_str(Facade.deploy_panel_text(gmain)).contains("connection")

	# Even raw wire Unit placed and No units left during roster wait must both be refused to guest.
	var step := int(Facade.deploy_fsm(hmain).get("step", 0))
	Facade.clear_toast(gmain)
	gnet.send_command("coop_deploy_action", {"action": "placed", "step": step}, 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Guest must receive refusal toast when pressing Unit placed during roster wait").contains("connection")
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c11_pa")).is_false()

	Facade.clear_toast(gmain)
	gnet.send_command("coop_deploy_action", {"action": "done", "step": step}, 1)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Guest must receive refusal toast when pressing No units left during roster wait").contains("connection")
	assert_bool(Facade.deploy_fsm(hmain).get("human_placed", {}).has("u_c11_pa")).override_failure_message(
		"No units left during roster wait must not credit the guest unit").is_false()
	assert_bool(Facade.seat_has_close(hmain, 2)).override_failure_message(
		"No units left during roster wait must not close the guest seat").is_false()
	assert_bool(SoloController.unit_in_reserve(p_gu)).override_failure_message(
		"On-board Ambush must keep its reserve when No units left is refused during roster wait").is_true()

	# Roster settles later -> both tables recover live enabled buttons.
	lobby.unnamed = false
	lobby.room_roster_settled.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn1(gmain).is_visible_in_tree()).is_true()
	assert_bool(Facade.deploy_panel_btn2(gmain).is_visible_in_tree()).is_true()
	assert_str(Facade.deploy_panel_text(gmain)).not_contains("connection")

	hmain.internet_lobby = old_lobby
	lobby.queue_free()


## 12. In The Raid (phased deployment), host presses Unit placed while disconnected and guest
##     rejoins before the roster settles: guest sees warning + disabled button, never copied into
##     turn instructions, and once the roster settles both tables clear the warning with live buttons.
func test_the_raid_rejoin_before_roster_settles_clears_guest_warning_once_roster_settles() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_c12_h1", "HostRaid", tray)
	_add_unit(room, 2, "u_c12_p1", "PartnerRaid", tray)
	_add_unit(room, 3, "u_c12_ai1", "NachtRaid", tray)
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	var fsm := Facade.deploy_fsm(hmain)
	fsm["phases"] = [["defender", "raid_defender", 1, "defender"], ["attacker", "raid_attacker", 1, "attacker"]]
	fsm["phase_i"] = 0
	fsm["phase_left"] = 1
	fsm["human_turn"] = true
	Facade.set_deploy_fsm(hmain, fsm)
	hmain.call("_solo_phase_panel")
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(hmain)).contains("Phase 1 of 2")

	# Host disconnects and presses Unit placed -> warning shown + button disabled.
	hnet.connected = false
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(hmain)).contains("connection")
	assert_bool(Facade.deploy_panel_btn1(hmain).is_visible_in_tree()).is_false()

	# Host reconnects with roster still settling; guest rejoins and receives targeted room state.
	lobby.unnamed = true
	hnet.connected = true
	hmain.call("_broadcast_coop_room_state", 42)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(gmain)).contains("connection")
	assert_bool(Facade.deploy_panel_btn1(gmain).is_visible_in_tree()).override_failure_message(
		"Guest Raid button must be hidden while host waits for roster").is_false()

	# Roster settles later -> both host and guest clear the warning and recover live Raid instructions.
	lobby.unnamed = false
	lobby.room_roster_settled.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(hmain)).contains("Phase 1 of 2")
	assert_bool(Facade.deploy_panel_btn1(hmain).is_visible_in_tree()).is_true()
	assert_str(Facade.deploy_panel_text(gmain)).override_failure_message(
		"Guest must clear connection warning and show Raid phase instructions once roster settles").contains("Phase 1 of 2")
	assert_bool(Facade.deploy_panel_btn1(gmain).is_visible_in_tree()).override_failure_message(
		"Guest Raid button must be visible again once host roster settles").is_true()

	hmain.internet_lobby = old_lobby
	lobby.queue_free()
