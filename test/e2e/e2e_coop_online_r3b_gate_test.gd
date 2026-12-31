extends GdUnitTestSuite
## Online co-op deployment stage gate, waiting panels, stale-close re-check, and wake-up transitions:
## 1. A busy watcher holds the closed stage with the same waiting text and no action buttons on
##    both host and partner tables, then advances once the watcher finishes loading.
## 2. A delayed move returning a credited unit to the tray while waiting invalidates ONLY that
##    seat's close (keeping the other seat's close and step), prevents entering Scout early, and
##    notifies the affected partner naming the unit.
## 3. Disconnecting the only busy partner switches the held stage to waiting for that player's
##    return window without advancing, and settling that seat wakes and advances the stage.
## 4. Host reconnect through RelayMultiplayerPeer waits until the relay finishes naming the room
##    before waking: both a partner leaving during the outage and a reused-ID reconnect mark seat 2
##    away before the stage can advance.
## 5. Held previews (remote preview via read_at_rest and host's own local drag cancelled back to
##    the tray) cannot hide a tray unit or falsely advance the stage.
## 6. A Scout that was dead when stages were dealt and revived while the stage waits is required
##    in the main stage (not exempted by live Scout trait).
## 7. A partner whose own close for the current step is taken back sees the reason once, gets no
##    stale toast on rejoin, and still sees a notice on a fresh room.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var connected := true

	func is_multiplayer_active() -> bool:
		return connected

	func _is_session_host() -> bool:
		return is_host and connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_ctx := "") -> bool:
		return connected

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		sent.append({"t": type, "p": payload, "to": target_peer})
		_command_seq += 1
		var frame: PackedByteArray = MPCommand.encode(type, _command_seq, payload, number_for(type, payload))
		for pid in peers_by_id:
			if pid == my_peer or (target_peer != 0 and pid != target_peer):
				continue
			var raw: Variant = peers_by_id[pid]
			if not is_instance_valid(raw):
				continue
			var dst: WiredNet = raw
			if dst.connected:
				dst._on_raw_command(my_peer, frame)
		return true


var _root_before: Array = []
var _tables: Array = []
var _next_net_id := 8300


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	ActionReservation.reset()
	SoloController.deploy_sides = {}
	SoloController.ai_deploy_edge = ""
	SoloController.mission_roles = {}
	SoloController.mission_reset("end", {})


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
	for t in _tables:
		if is_instance_valid(t["main"]):
			Facade.detach_relay_peer(t["main"])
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


func _boot_pair(with_watcher := false) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var gmain: Node = grun.scene()
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.army_manager = hmain.opr_army_manager
	hnet.connected_peers.assign([42, 44] if with_watcher else [42])
	hnet.validated_peers = {42: true, 44: true} if with_watcher else {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2, 44: 4} if with_watcher else {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42, 4: 44} if with_watcher else {1: 1, 2: 42}
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.army_manager = gmain.opr_army_manager
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	await hrun.simulate_frames(4)
	for entry in [[hmain, hnet], [gmain, gnet]]:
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
	return {"hrun": hrun, "hmain": hmain, "hnet": hnet, "grun": grun, "gmain": gmain, "gnet": gnet}


func _add_unit(pair: Dictionary, pid: int, uid: String, title: String, pos: Vector3,
		extra_rules: Array = []) -> Dictionary:
	var out := {}
	var base_net := _next_net_id
	_next_net_id += 4
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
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


func _move_both(pair: Dictionary, u: Dictionary, pos: Vector3) -> void:
	for key in ["hmain", "gmain"]:
		var gu: GameUnit = u[key]
		(gu.models[0] as ModelInstance).node.global_position = pos


func _settle_both(pair: Dictionary, frames: int = 4) -> void:
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(frames)
	await (pair["grun"] as GdUnitSceneRunner).simulate_frames(frames)


## 1. Busy watcher holds the closed stage with identical waiting text and no action buttons on
##    both host and partner tables, then advances as soon as the watcher clears busy.
func test_busy_watcher_holds_stage_with_waiting_panel_on_both_tables_no_button_then_advances() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g1_h1", "HostTroop", tray)
	var p1 := _add_unit(pair, 2, "u_g1_p1", "PartnerTroop", tray)
	var _ai1 := _add_unit(pair, 3, "u_g1_ai", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stage must wait while watcher peer 44 is busy loading").is_equal("main")
	assert_str(Facade.deploy_panel_text(hmain)).contains("finish loading")
	assert_str(Facade.deploy_panel_text(gmain)).is_equal(Facade.deploy_panel_text(hmain))
	assert_bool(Facade.deploy_panel_btn1(hmain).visible).is_false()
	assert_bool(Facade.deploy_panel_btn2(hmain).visible).is_false()
	assert_bool(Facade.deploy_panel_btn1(gmain).visible).is_false()

	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stage must advance once the busy watcher finishes loading").is_equal("done")


## 2. Delayed move returning a credited unit to the tray while waiting invalidates ONLY that seat's
##    close, keeps the other seat's close and step, prevents early Scout entry, and notifies partner.
func test_delayed_move_to_tray_while_waiting_invalidates_only_bad_seat_and_notifies_partner_no_early_scout() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g2_h1", "HostLine", tray)
	var p1 := _add_unit(pair, 2, "u_g2_p1", "PartnerReturnedUnit", tray)
	var _pscout := _add_unit(pair, 2, "u_g2_sc", "PartnerScout", tray, ["Scout"])
	var _ai1 := _add_unit(pair, 3, "u_g2_ai", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	var step_before := int(Facade.deploy_fsm(hmain).get("step", 0))
	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Delayed move puts P2's credited unit back on the tray before watcher clears busy.
	_move_both(pair, p1, tray)
	Facade.clear_toast(hmain)
	Facade.clear_toast(gmain)
	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stale close must NOT enter Scout early after P2 unit returned to tray").is_equal("main")
	assert_int(int(Facade.deploy_fsm(hmain).get("step", 0))).override_failure_message(
		"Invalidating one bad seat must keep the current step").is_equal(step_before)
	assert_bool(Facade.seat_has_close(hmain, 1)).override_failure_message(
		"Valid seat 1 close must stay recorded").is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).override_failure_message(
		"Bad seat 2 close must be dropped").is_false()
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Partner must see the reason naming its returned unit").contains("PartnerReturnedUnit")

	# Partner puts the unit back down and closes -> Scout stage opens cleanly.
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Fixing P2 placement and re-closing must open the Scout phase").is_equal("scout")


## 3. Disconnecting the last busy partner switches the held stage to waiting for its return window
##    (no advance), and settling that seat wakes and advances the stage.
func test_disconnecting_last_busy_partner_waits_for_return_window_then_advances_on_settle() -> void:
	var pair := await _boot_pair(false)
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g3_h1", "HostTroop", tray)
	var p1 := _add_unit(pair, 2, "u_g3_p1", "PartnerTroop", tray)
	var _ai1 := _add_unit(pair, 3, "u_g3_ai", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 42, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Real disconnect of the only busy peer: seats_away[2] is populated before busy clears.
	Facade.peer_disconnected(hnet, 42)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stage must wait for Player 2's return window rather than advancing on disconnect").is_equal("main")
	assert_str(Facade.deploy_panel_text(hmain)).contains("Player 2")
	assert_bool(Facade.deploy_panel_btn1(hmain).visible).is_false()

	# Return grace expires -> seat_settled wakes and advances the stage cleanly.
	hnet.seat_is_settled(2)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Settling Player 2 must wake and finish the held stage").is_equal("done")


## 4. Host reconnect through RelayMultiplayerPeer waits until the relay finishes naming the room:
##    (a) partner leaving during host's outage marks seat 2 away before waking; (b) reused peer ID
##    through _emit_peer_connected also marks seat 2 away before the stage can advance.
func test_host_reconnect_via_relay_waits_for_roster_on_missing_and_reused_partner() -> void:
	# (a) Partner leaves during host's outage while watcher grace expires offline.
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g4a_h1", "HostRecA", tray)
	var p1 := _add_unit(pair, 2, "u_g4a_p1", "PartnerRecA", tray)
	var _psc := _add_unit(pair, 2, "u_g4a_sc", "PartnerScoutA", tray, ["Scout"])
	var _ai1 := _add_unit(pair, 3, "u_g4a_ai", "NachtRecA", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	var relay := Facade.attach_relay_peer(hmain, hnet, {42: true})
	hnet.seats_away[4] = Time.get_ticks_msec()
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Host drops, watcher grace expires offline, then host rejoins relay without peer 42.
	Facade.set_reconnecting(hmain, true)
	hnet.seat_is_settled(4)
	Facade.relay_control(relay, {"type": "room_rejoined_host", "peer_id": 1})
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Host rejoin must NOT advance to Scout before relay finishes naming peers").is_equal("main")
	assert_str(Facade.deploy_panel_text(hmain)).contains("connection is back")

	# Relay heartbeat_ack fires _miss_unnamed -> peer 42 marked away BEFORE room_roster_settled wakes.
	Facade.relay_control(relay, {"type": "heartbeat_ack"})
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Missing partner during outage must hold stage for Player 2 return window").is_equal("main")
	assert_bool(hnet.seats_away.has(2)).is_true()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Player 2")

	# Settling seat 2 wakes and advances to Scout.
	hnet.seat_is_settled(2)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("scout")

	# (b) Reused peer ID 42 reconnects through RelayMultiplayerPeer._emit_peer_connected.
	var pair2 := await _boot_pair(true)
	var hmain2: Node = pair2["hmain"]
	var hnet2: WiredNet = pair2["hnet"]
	var h2 := _add_unit(pair2, 1, "u_g4b_h1", "HostRecB", tray)
	var p2 := _add_unit(pair2, 2, "u_g4b_p1", "PartnerRecB", tray)
	var _psc2 := _add_unit(pair2, 2, "u_g4b_sc", "PartnerScoutB", tray, ["Scout"])
	var _ai2 := _add_unit(pair2, 3, "u_g4b_ai", "NachtRecB", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await _settle_both(pair2)
	Facade.set_human_deploy(hmain2)

	var relay2 := Facade.attach_relay_peer(hmain2, hnet2, {42: true})
	hnet2.seats_away[4] = Time.get_ticks_msec()
	_move_both(pair2, h2, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 1)).is_empty()
	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	await _settle_both(pair2)

	Facade.set_reconnecting(hmain2, true)
	hnet2.seat_is_settled(4)
	Facade.relay_control(relay2, {"type": "room_rejoined_host", "peer_id": 1})
	Facade.relay_control(relay2, {"type": "peer_connected", "peer_id": 42})
	Facade.relay_control(relay2, {"type": "heartbeat_ack"})
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).override_failure_message(
		"Reused-ID peer_connected must mark seat 2 away before stage wakes").is_equal("main")
	assert_bool(hnet2.seats_away.has(2)).is_true()
	hnet2.seat_is_settled(2)
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("scout")


## 5. Held previews (remote preview held over a legal spot via read_at_rest, and host's own local
##    drag held over a legal spot then cancelled) cannot falsely advance the stage.
func test_held_remote_preview_and_cancelled_local_drag_cannot_advance_stage() -> void:
	# (a) Remote preview holds a tray unit over a legal spot while watcher grace expires.
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g5a_h1", "HostPrev", tray)
	var p1 := _add_unit(pair, 2, "u_g5a_p1", "PartnerPreviewed", tray)
	var _psc := _add_unit(pair, 2, "u_g5a_sc", "PartnerScoutPrev", tray, ["Scout"])
	var _ai1 := _add_unit(pair, 3, "u_g5a_ai", "NachtPrev", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	# Return P2's unit to tray, then hold a remote preview of it over a legal spot.
	_move_both(pair, p1, tray)
	var p_node: Node3D = (p1["hmain"] as GameUnit).models[0].node
	Facade.note_remote_preview(hmain, int(p_node.get_meta("network_id")), p_node, 42, Vector3(0.3, 0.0, 0.3))
	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stage must wait while a partner holds a remote preview").is_equal("main")
	assert_str(Facade.deploy_panel_text(hmain)).contains("Player 2 is moving a unit.")
	assert_str(Facade.deploy_panel_text(pair["gmain"])).contains("Put down the units you hold first.")

	# Cancel the remote preview back to the tray -> wakes stage, sees unit on tray, drops seat 2 close.
	Facade.restore_remote_previews(hmain, 42)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Cancelled remote preview returns to tray and must NOT enter Scout").is_equal("main")
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	# (b) Host's own local drag holds host's tray unit over a legal spot, then cancels.
	var pair2 := await _boot_pair(true)
	var hmain2: Node = pair2["hmain"]
	var hnet2: WiredNet = pair2["hnet"]
	var h2 := _add_unit(pair2, 1, "u_g5b_h1", "HostDraggedUnit", tray)
	var p2 := _add_unit(pair2, 2, "u_g5b_p1", "PartnerValid", tray)
	var _psc2 := _add_unit(pair2, 2, "u_g5b_sc", "PartnerScoutDrag", tray, ["Scout"])
	var _ai2 := _add_unit(pair2, 3, "u_g5b_ai", "NachtDrag", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await _settle_both(pair2)
	Facade.set_human_deploy(hmain2)

	Facade.set_remote_peer_busy(hnet2, 44, true)
	_move_both(pair2, h2, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 1)).is_empty()
	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	await _settle_both(pair2)

	# Host's unit returns to tray, host holds it in a local drag over a legal spot, watcher finishes.
	_move_both(pair2, h2, tray)
	var h_node: Node3D = (h2["hmain"] as GameUnit).models[0].node
	Facade.begin_local_drag(hmain2, h_node, Vector3(-0.3, 0.0, 0.3))
	Facade.set_remote_peer_busy(hnet2, 44, false)
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).override_failure_message(
		"Stage must wait while host holds a local drag").is_equal("main")
	assert_str(Facade.deploy_panel_text(hmain2)).contains("Put down the units you hold first.")

	# Cancel the drag back to the tray -> wakes stage, sees unit on tray, drops seat 1 close.
	Facade.clear_toast(hmain2)
	Facade.cancel_local_drag(hmain2)
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("main")
	assert_bool(Facade.seat_has_close(hmain2, 1)).is_false()
	assert_bool(Facade.seat_has_close(hmain2, 2)).is_true()
	assert_str(Facade.toast_text(hmain2)).contains("HostDraggedUnit")


## 6. A Scout that was dead when stages were dealt and revived while the stage waits is NOT in
##    the fixed human_scouts list and must be placed in the main stage.
func test_revived_scout_while_stage_waits_is_required_in_main_stage() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g6_h1", "HostLine", tray)
	var p1 := _add_unit(pair, 2, "u_g6_p1", "PartnerLine", tray)
	var psc := _add_unit(pair, 2, "u_g6_sc", "RevivedScout", tray, ["Scout"])
	var _ai1 := _add_unit(pair, 3, "u_g6_ai", "NachtNoScout", tray)
	# Kill the only Scout BEFORE deploy_begin_side deals the fixed human_scouts list.
	for key in ["hmain", "gmain"]:
		((psc[key] as GameUnit).models[0] as ModelInstance).is_alive = false
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	# Revive the Scout on its tray while the stage waits, then clear busy.
	for key in ["hmain", "gmain"]:
		((psc[key] as GameUnit).models[0] as ModelInstance).is_alive = true
	Facade.clear_toast(gmain)
	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Revived Scout not in fixed human_scouts must hold main stage instead of finishing").is_equal("main")
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()
	assert_str(Facade.toast_text(gmain)).contains("RevivedScout")


## 7. Own close taken back shows the reason once on the partner (no repeat on re-broadcast),
##    shows nothing stale after a rejoin into a later stage, and works on a fresh room.
func test_revoked_close_toasts_once_locally_and_stays_silent_after_rejoin() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g7_h1", "HostSeven", tray)
	var p1 := _add_unit(pair, 2, "u_g7_p1", "PartnerSeven", tray)
	var _psc := _add_unit(pair, 2, "u_g7_sc", "ScoutSeven", tray, ["Scout"])
	var _ai1 := _add_unit(pair, 3, "u_g7_ai", "NachtSeven", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	# Move P2 unit back to tray and clear busy -> P2's close is revoked -> P2 sees reason ONCE.
	_move_both(pair, p1, tray)
	Facade.clear_toast(gmain)
	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)
	assert_str(Facade.toast_text(gmain)).contains("PartnerSeven")

	# Re-broadcasting room state without P2 closing again must NOT repeat the toast.
	Facade.clear_toast(gmain)
	Facade.broadcast_room_state(hmain)
	await _settle_both(pair)
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Re-broadcasting room state must not repeat the revoked-close toast").is_empty()

	# (b) Partner disconnects BEFORE host revokes P2's close, host fixes P2 and enters Scout,
	# then P2 rejoins in Scout -> must NEVER see a stale resolved-error toast on first sight.
	var pair2 := await _boot_pair(true)
	var hmain2: Node = pair2["hmain"]
	var gmain2: Node = pair2["gmain"]
	var hnet2: WiredNet = pair2["hnet"]
	var gnet2: WiredNet = pair2["gnet"]
	var h2 := _add_unit(pair2, 1, "u_g7b_h1", "HostSevenB", tray)
	var p2 := _add_unit(pair2, 2, "u_g7b_p1", "PartnerSevenB", tray)
	var _psc2 := _add_unit(pair2, 2, "u_g7b_sc", "ScoutSevenB", tray, ["Scout"])
	var _ai2 := _add_unit(pair2, 3, "u_g7b_ai", "NachtSevenB", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await _settle_both(pair2)
	Facade.set_human_deploy(hmain2)

	Facade.set_remote_peer_busy(hnet2, 44, true)
	_move_both(pair2, h2, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 1)).is_empty()
	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	await _settle_both(pair2)

	# Partner leaves with delayed move back to tray BEFORE revocation; grace expires; host fixes & enters Scout.
	gnet2.connected = false
	Facade.peer_disconnected(hnet2, 42)
	_move_both(pair2, p2, tray)
	Facade.set_remote_peer_busy(hnet2, 44, false)
	hnet2.seat_is_settled(2)
	await _settle_both(pair2)
	assert_bool(Facade.seat_has_close(hmain2, 2)).is_false()

	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("scout")

	# Partner rejoins into Scout -> must NOT receive any stale revoked-close toast.
	gnet2.connected = true
	Facade.reset_deploy_fsm(gmain2)
	Facade.clear_toast(gmain2)
	Facade.broadcast_room_state(hmain2)
	await _settle_both(pair2)
	assert_str(Facade.toast_text(gmain2)).override_failure_message(
		"Rejoining into a later stage must never show a stale revoked-close toast").is_empty()


## 8. A regular unit sharing a display name with a Scout unit (across two armies or within
##    one army) must NOT inherit the Scout exemption and must be placed in the main stage.
func test_non_scout_with_same_name_as_scout_is_required_in_main_stage() -> void:
	var tray := Vector3(5.0, 0.0, 0.0)
	# (a) Across two armies: P1 has Scout "Rangers", P2 has regular "Rangers".
	var pair := await _boot_pair(false)
	var hmain: Node = pair["hmain"]
	var p1_line := _add_unit(pair, 1, "u_g8a_p1_line", "HostLine", tray)
	var p1_sc := _add_unit(pair, 1, "u_g8a_p1_sc", "Rangers", tray, ["Scout"])
	var p2_line := _add_unit(pair, 2, "u_g8a_p2_line", "PartnerLine", tray)
	var p2_reg := _add_unit(pair, 2, "u_g8a_p2_reg", "Rangers", tray)
	var _ai1 := _add_unit(pair, 3, "u_g8a_ai", "NachtLine", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	var scout_ids := Array(Facade.deploy_fsm(hmain).get("human_scout_ids", []))
	assert_bool(scout_ids.has((p1_sc["hmain"] as GameUnit).unit_id)).override_failure_message(
		"human_scout_ids must identify Scouts by unit_id").is_true()
	assert_bool(scout_ids.has("Rangers")).override_failure_message(
		"human_scout_ids must not store display names").is_false()

	_move_both(pair, p1_line, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p2_line, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).override_failure_message(
		"P2's non-Scout Rangers must block P2 from closing main stage").contains("Rangers")
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	_move_both(pair, p2_reg, Vector3(0.5, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("scout")

	# (b) Within one army: P1 has both Scout "Rangers" and non-Scout "Rangers".
	var pair2 := await _boot_pair(false)
	var hmain2: Node = pair2["hmain"]
	var _p1_sc2 := _add_unit(pair2, 1, "u_g8b_p1_sc", "Rangers", tray, ["Scout"])
	var p1_reg2 := _add_unit(pair2, 1, "u_g8b_p1_reg", "Rangers", tray)
	var p2_line2 := _add_unit(pair2, 2, "u_g8b_p2_line", "PartnerLineB", tray)
	var _ai2 := _add_unit(pair2, 3, "u_g8b_ai", "NachtLineB", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await _settle_both(pair2)
	Facade.set_human_deploy(hmain2)

	_move_both(pair2, p2_line2, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	assert_str(Facade.close_seat(hmain2, 1)).override_failure_message(
		"Non-Scout Rangers in the same army must block main-stage close").contains("Rangers")
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("main")

	_move_both(pair2, p1_reg2, Vector3(-0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 1)).is_empty()
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("scout")


## 9. When P2 is past grace with its only regular dead and P1's close waits on a watcher's
##    table that still loads, reviving P2's regular before it stands brings P2 back into the seat count and
##    must hold the main stage until P2's regular is placed and closed.
func test_revived_unit_for_settled_seat_during_wait_holds_main_stage() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_g9_h1", "HostNine", tray)
	var _hsc := _add_unit(pair, 1, "u_g9_hsc", "HostScoutNine", tray, ["Scout"])
	var p1 := _add_unit(pair, 2, "u_g9_p1", "PartnerRevived", tray)
	var _ai1 := _add_unit(pair, 3, "u_g9_ai", "NachtNine", tray)

	# P2 leaves past grace and its only regular is dead on its tray before the close.
	gnet.connected = false
	Facade.peer_disconnected(hnet, 42)
	hnet.seat_is_settled(2)
	for key in ["hmain", "gmain"]:
		((p1[key] as GameUnit).models[0] as ModelInstance).is_alive = false

	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	# The watcher's table loads (the stage waits); P1 places its regular and closes seat 1.
	Facade.set_remote_peer_busy(hnet, 44, true)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("wait_reason", ""))).contains("finish loading")

	# Revive P2's regular on its tray BEFORE the watcher's table stands, then let it stand.
	for key in ["hmain", "gmain"]:
		((p1[key] as GameUnit).models[0] as ModelInstance).is_alive = true
	Facade.set_remote_peer_busy(hnet, 44, false)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Revived unit for settled seat 2 must hold main stage instead of advancing").is_equal("main")
	assert_str(str(Facade.deploy_fsm(hmain).get("wait_reason", ""))).is_empty()
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()
	assert_str(Facade.close_seat(hmain, 2)).contains("PartnerRevived")

	# Place P2's revived regular and close seat 2 -> advances cleanly to Scout.
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("scout")
