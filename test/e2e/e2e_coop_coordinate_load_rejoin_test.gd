extends GdUnitTestSuite
## E2E — Online co-op Coordinate hand-off across load and guest rejoin.
## Proves:
## 1. Host hands off via Coordinate to a host unit (1 owed reply); guest rejoins and receives
##    sync_game_state -> guest keeps pending_replies == 1, restores the Coordinate hold and bearer,
##    and clears both when the receiver ends normally over the real activation message.
## 2. Host hands off A to B, guest rejoins before B acts, B ends normally, computer answers, and
##    host later unticks A without any guest polling in between -> B keeps its Coordinate stamp
##    equally on both tables.
## 3. Two-human Automatic room, live path without save or rejoin: guest finishes A with Coordinate,
##    picks ready B via guest's own pick, receives yes + A's activation echo -> Start on a third
##    ready unit C is refused with "B activates next" and both tables still name the same pair.
## 4. Guest hands off via Coordinate to a guest unit via guest's own pick, rejoins, and undoes the
##    bearer -> both host and guest cancel the hold, clear the Coordinate mark, and drop
##    pending_replies to 0 on both.
## 5. Guest hands off via guest's own pick and starts its Coordinate receiver via the real radial
##    door (asserting Start succeeded), host saves mid-activation and reloads online with the same
##    seats -> host restores the hold on the guest's receiver without spending the reply early,
##    then pays exactly 1 AI reply when the guest ends its receiver.
## 6. Two-human room without an AI seat still zeroes pending_replies on sync_game_state.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Facade := preload("res://test/support/coop_coordinate_facade.gd")
const SAVE := "user://coop_coordinate_load_rejoin_test.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}


class WiredNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var peers_by_id: Dictionary = {}
	var pieces: Node = null   # the ObjectManager of this net's table: only one of two tables stands under /root/Main
	var _sender_override := 0

	func is_multiplayer_active() -> bool:
		return active

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func _object_manager() -> Node:
		return pieces

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _sender_override if _sender_override > 0 else super._get_sender()

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		var copy: Variant = payload.duplicate(true) if payload is Dictionary or payload is Array else payload
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var other: WiredNet = peers_by_id[pid]
			other.call_deferred("_deliver_command", type, copy, my_peer)
		return true

	func _deliver_command(type: String, payload: Variant, from_peer: int) -> void:
		command_received.emit(type, payload, from_peer)

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		var copy := args.duplicate(true)
		sent.append({"t": "rpc", "m": method, "a": copy, "to": target_peer})
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var other: WiredNet = peers_by_id[pid]
			if other.has_method(method):
				other.call_deferred("_deliver_rpc", method, copy, my_peer)

	func _deliver_rpc(method: String, args: Array, from_peer: int) -> void:
		_sender_override = from_peer
		callv(method, args)
		_sender_override = 0

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_nid: int = 9000


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_nid = 9000
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.ai_deploy_edge = ""
	SoloController.deploy_sides = {}


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			Facade.restore_net(t["main"], t["real_net"])
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.ai_deploy_edge = ""
	SoloController.deploy_sides = {}
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_pair(coop := true) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var gmain: Node = grun.scene()
	await hrun.simulate_frames(4)
	await grun.simulate_frames(4)

	var hreal: Node = hmain.network_manager
	var greal: Node = gmain.network_manager
	var hnet: WiredNet = auto_free(WiredNet.new())
	var gnet: WiredNet = auto_free(WiredNet.new())
	hnet.is_host = true
	hnet.my_peer = 1
	hnet.my_slot = 1
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.table_number.open_room()
	gnet.is_host = false
	gnet.my_peer = 42
	gnet.my_slot = 2
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.table_number.take_over(hnet.table_number.wire())
	var peers := {1: hnet, 42: gnet}
	hnet.peers_by_id = peers
	gnet.peers_by_id = peers

	if coop:
		SoloHarness.start(hmain, [3], 1)
		hmain.solo_coop_table = true
		gmain.solo_ai_slots = {3: true}
		gmain.solo_coop_table = true
		hmain.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		gmain.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	else:
		hmain.solo_ai_slots = {}
		gmain.solo_ai_slots = {}
		hmain.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		gmain.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.controller(hmain)
		SoloHarness.controller(gmain)

	for main: Node in [hmain, gmain]:
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		SoloHarness.instant(main)
		SoloHarness.fast(main)
		SoloHarness.auto_saves(main)
		SoloHarness.lesson_paused(main)

	Facade.wire_net(hmain, hnet)
	Facade.wire_net(gmain, gnet)
	hnet.pieces = hmain.object_manager
	gnet.pieces = gmain.object_manager

	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet, "hrun": hrun, "grun": grun}


func _unit(main: Node, pid: int, uid: String, uname: String, x_in: float, z_in: float,
		rules: Array = []) -> GameUnit:
	var gu := ParityTable._make_unit(main, {
		"player": pid, "name": uname, "models": 1, "x_in": x_in, "z_step_in": 1.2,
		"tough": 12, "quality": 4, "defense": 4, "game_system": "gff",
		"faction_folder": "human_defense_force", "rules": rules,
	}, BLADE)
	gu.unit_id = uid
	gu.unit_properties["unit_id"] = uid
	main.opr_army_manager.game_units.erase(gu.unit_id)
	for k in main.opr_army_manager.game_units.keys():
		if main.opr_army_manager.game_units[k] == gu:
			main.opr_army_manager.game_units.erase(k)
			break
	main.opr_army_manager.game_units[uid] = gu
	for i in gu.models.size():
		var mi := gu.models[i] as ModelInstance
		mi.node.reparent(main.object_manager)
		mi.node.add_to_group("selectable")
		mi.node.add_to_group("opr_unit")
		mi.node.global_position.z = z_in * 0.0254
		mi.node.set_meta("model_instance", mi)
		mi.node.set_meta("model_index", i)
		mi.node.set_meta("game_unit", gu)
		mi.node.set_meta("opr_unit_id", uid)
		mi.node.set_meta("opr_player_id", pid)
		if not mi.node.has_meta("network_id"):
			_next_nid += 1
			mi.node.set_meta("network_id", _next_nid)
	return gu


func _find_unit(main: Node, uid: String, uname: String) -> GameUnit:
	var by_id: GameUnit = main.opr_army_manager.get_game_unit_by_id(uid)
	if by_id != null:
		return by_id
	for gu: GameUnit in main.opr_army_manager.get_all_game_units():
		if gu.get_name() == uname:
			return gu
	return null


func _last_pushed_state(hnet: WiredNet) -> Dictionary:
	var state := {}
	for f in hnet.sent:
		if str(f.get("t", "")) == "sync_game_state":
			state = (f["p"] as Dictionary).get("state", {})
	assert_bool(state.is_empty()).override_failure_message("host sent no sync_game_state").is_false()
	return state.duplicate(true)


func _pull_state(hmain: Node, hnet: WiredNet) -> Dictionary:
	var saved_peers := hnet.peers_by_id
	hnet.peers_by_id = {1: hnet}
	hnet.sent.clear()
	await Facade.sync_state_to_peer(hmain, 42)
	hnet.peers_by_id = saved_peers
	return _last_pushed_state(hnet)


func test_guest_rejoin_during_host_coordinate_keeps_hold_and_pending_replies() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var h_bearer := _unit(hmain, 1, "u_h_bearer", "HostBearer", -20.0, 0.0, ["Coordinate"])
	var h_recv := _unit(hmain, 1, "u_h_recv", "HostRecv", -20.0, 6.0)
	_unit(hmain, 2, "u_g_other", "GuestSquad", -20.0, -10.0)
	_unit(hmain, 3, "u_ai_1", "NachtOne", 20.0, 0.0)
	_unit(hmain, 3, "u_ai_2", "NachtTwo", 20.0, 6.0)

	# Host finishes HostBearer and hands off to HostRecv: 1 pending reply held behind HostRecv.
	h_bearer.activate(1)
	await Facade.coordinate_pick(hmain, h_bearer, h_recv)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(h_recv.was_activated_via_coordinate()).is_true()
	assert_int(Facade.pending_replies(hmain)).is_equal(1)
	assert_bool(Facade.coordinate_hold_active(hmain)).is_true()

	# Guest rejoins and receives ONLY sync_game_state (before any separate turn/room message).
	var state := await _pull_state(hmain, hnet)
	await Facade.receive_game_state(gmain, state)
	await E2EBoot.settle(get_tree(), 4)

	var g_bearer: GameUnit = _find_unit(gmain, "u_h_bearer", "HostBearer")
	var g_recv: GameUnit = _find_unit(gmain, "u_h_recv", "HostRecv")
	assert_object(g_bearer).override_failure_message("synced guest missing HostBearer").is_not_null()
	assert_object(g_recv).override_failure_message("synced guest missing HostRecv").is_not_null()
	assert_int(Facade.pending_replies(gmain)).override_failure_message(
		"sync_game_state must not overwrite host's pending_replies to 0 on co-op guest").is_equal(1)
	assert_int(Facade.coordinate_hold_id(gmain)).override_failure_message(
		"rejoined co-op guest must restore host's active Coordinate hold").is_equal(g_recv.get_instance_id())
	assert_int(Facade.coordinate_bearer_id(gmain)).override_failure_message(
		"rejoined co-op guest must restore host's Coordinate bearer").is_equal(g_bearer.get_instance_id())
	assert_bool(Facade.coordinate_hold_active(gmain)).is_true()

	# Spend B by its real activation on the host: both tables clear the hold and mirror 0 owed replies.
	await Facade.end_activation_via_radial(hmain, gmain, h_recv)
	for _i in 40:
		if not Facade.ai_busy(hmain) and Facade.pending_replies(hmain) == 0:
			break
		await E2EBoot.settle(get_tree(), 2)
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(g_recv.is_activated).is_true()
	assert_bool(g_recv.was_activated_via_coordinate()).is_true()
	assert_int(Facade.coordinate_hold_id(gmain)).is_equal(0)
	assert_int(Facade.coordinate_bearer_id(gmain)).is_equal(0)
	assert_int(Facade.pending_replies(hmain)).is_equal(0)
	assert_int(Facade.pending_replies(gmain)).override_failure_message(
		"guest must mirror pending_replies == 0 after receiver ends and computer answers").is_equal(0)


func test_bearer_undo_after_spent_receiver_keeps_stamp_on_rejoined_guest() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var h_bearer := _unit(hmain, 1, "u_h_bearer", "HostBearer", -20.0, 0.0, ["Coordinate"])
	var h_recv := _unit(hmain, 1, "u_h_recv", "HostRecv", -20.0, 6.0)
	_unit(hmain, 2, "u_g_other", "GuestSquad", -20.0, -10.0)
	_unit(hmain, 3, "u_ai_1", "NachtOne", 20.0, 0.0)
	_unit(hmain, 3, "u_ai_2", "NachtTwo", 20.0, 6.0)

	# Host hands off A to B; guest rejoins before B acts.
	h_bearer.activate(1)
	await Facade.coordinate_pick(hmain, h_bearer, h_recv)
	await E2EBoot.settle(get_tree(), 4)
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	var g_recv: GameUnit = _find_unit(gmain, "u_h_recv", "HostRecv")
	assert_object(g_recv).is_not_null()

	# B finishes normally, computer replies, round stays open (GuestSquad still unactivated).
	# Deliberately DO NOT poll guest's hold through the facade between B's End and A's undo.
	await Facade.end_activation_via_radial(hmain, gmain, h_recv)
	for _i in 40:
		if not Facade.ai_busy(hmain) and Facade.pending_replies(hmain) == 0:
			break
		await E2EBoot.settle(get_tree(), 2)
	await E2EBoot.settle(get_tree(), 6)
	assert_int(hmain.opr_army_manager.current_round).is_equal(1)

	# Host unticks A's Activated marker over the real wire: B's Coordinate stamp must stay equal on both tables.
	await Facade.toggle_activation_via_radial(hmain, gmain, h_bearer)
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(h_bearer.is_activated).is_false()
	assert_bool(h_recv.was_activated_via_coordinate()).override_failure_message(
		"host must keep Coordinate stamp on already-spent receiver after later bearer undo").is_true()
	assert_bool(g_recv.was_activated_via_coordinate()).override_failure_message(
		"rejoined guest must keep Coordinate stamp on already-spent receiver equal to host after bearer undo").is_true()
	assert_int(Facade.coordinate_hold_id(gmain)).is_equal(0)
	assert_int(Facade.coordinate_bearer_id(gmain)).is_equal(0)


func test_live_guest_coordinate_pick_survives_bearer_echo_and_blocks_third_unit() -> void:
	var pair := await _boot_pair(false)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	_unit(hmain, 1, "u_h1", "HostSquad", 20.0, 0.0)
	var h_a := _unit(hmain, 2, "u_g_a", "GuestA", -20.0, 0.0, ["Coordinate"])
	var h_b := _unit(hmain, 2, "u_g_b", "GuestB", -20.0, 6.0)
	_unit(hmain, 2, "u_g_c", "GuestC", -20.0, -6.0)

	# Initial table sync so guest has the units, then play live on guest's turn (no save/rejoin after pick).
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_turn_token(hmain, 2)
	Facade.set_turn_token(gmain, 2)
	Facade.set_interactive(gmain)
	Facade.clear_log(gmain)

	var g_a: GameUnit = _find_unit(gmain, "u_g_a", "GuestA")
	var g_b: GameUnit = _find_unit(gmain, "u_g_b", "GuestB")
	var g_c: GameUnit = _find_unit(gmain, "u_g_c", "GuestC")
	assert_object(g_a).is_not_null()
	assert_object(g_b).is_not_null()
	assert_object(g_c).is_not_null()

	# Guest finishes A and picks B through guest's own pick -> host sends coordinate_answer (yes) + A's activation echo.
	await Facade.end_activation_via_radial(gmain, hmain, g_a)
	await E2EBoot.settle(get_tree(), 4)
	await Facade.click_coordinate_receiver(gmain, g_b)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(h_a.is_activated).is_true()
	assert_bool(g_a.is_activated).is_true()

	# Press Start on C: refused with "GuestB activates next" and BOTH tables still name (hold=B, bearer=A).
	Facade.clear_log(gmain)
	await Facade.start_activation_via_radial(gmain, hmain, g_c)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(CoreActivation.session_open(g_c.unit_id)).override_failure_message(
		"Start on C must be refused while GuestB is reserved by Coordinate").is_false()
	assert_bool("GuestB activates next" in Facade.log_text(gmain)).override_failure_message(
		"guest must refuse C with 'GuestB activates next', got:\n%s" % Facade.log_text(gmain)).is_true()
	assert_int(Facade.coordinate_hold_id(hmain)).is_equal(h_b.get_instance_id())
	assert_int(Facade.coordinate_bearer_id(hmain)).is_equal(h_a.get_instance_id())
	assert_int(Facade.coordinate_hold_id(gmain)).override_failure_message(
		"guest must still hold GuestB after A's activation echo").is_equal(g_b.get_instance_id())
	assert_int(Facade.coordinate_bearer_id(gmain)).override_failure_message(
		"guest must still keep GuestA as bearer after A's activation echo").is_equal(g_a.get_instance_id())


func test_guest_rejoin_during_guest_coordinate_restores_bearer_so_undo_cancels_both_tables() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	_unit(hmain, 1, "u_h_other", "HostSquad", -20.0, -10.0)
	_unit(hmain, 2, "u_g_bearer", "GuestBearer", -20.0, 0.0, ["Coordinate"])
	var g_recv := _unit(hmain, 2, "u_g_recv", "GuestRecv", -20.0, 6.0)
	_unit(hmain, 3, "u_ai_1", "NachtOne", 20.0, 0.0)

	# Sync table to guest, then let the GUEST finish GuestBearer and pick GuestRecv through its own pick.
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_interactive(gmain)
	var g_bearer_live: GameUnit = _find_unit(gmain, "u_g_bearer", "GuestBearer")
	var g_recv_live: GameUnit = _find_unit(gmain, "u_g_recv", "GuestRecv")
	await Facade.end_activation_via_radial(gmain, hmain, g_bearer_live)
	await E2EBoot.settle(get_tree(), 4)
	await Facade.click_coordinate_receiver(gmain, g_recv_live)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(g_recv.was_activated_via_coordinate()).is_true()
	assert_int(Facade.pending_replies(hmain)).is_equal(1)

	# Guest rejoins via sync_game_state.
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)

	var gr_bearer: GameUnit = _find_unit(gmain, "u_g_bearer", "GuestBearer")
	var gr_recv: GameUnit = _find_unit(gmain, "u_g_recv", "GuestRecv")
	assert_object(gr_bearer).override_failure_message("synced guest missing GuestBearer").is_not_null()
	assert_object(gr_recv).override_failure_message("synced guest missing GuestRecv").is_not_null()
	assert_int(Facade.coordinate_hold_id(gmain)).is_equal(gr_recv.get_instance_id())
	assert_int(Facade.coordinate_bearer_id(gmain)).override_failure_message(
		"rejoined co-op guest must restore coordinate_bearer id for undo cancellation").is_equal(gr_bearer.get_instance_id())

	# Guest undoes bearer activation after rejoin: both tables clear the hold, mark, and owed reply.
	await Facade.toggle_activation_via_radial(gmain, hmain, gr_bearer)
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(gr_recv.was_activated_via_coordinate()).is_false()
	assert_bool(Facade.coordinate_hold_active(gmain)).is_false()
	assert_bool(g_recv.was_activated_via_coordinate()).is_false()
	assert_bool(Facade.coordinate_hold_active(hmain)).is_false()
	assert_int(Facade.pending_replies(hmain)).is_equal(0)
	assert_int(Facade.pending_replies(gmain)).override_failure_message(
		"guest must also mirror pending_replies == 0 after bearer undo cancels the hand-off").is_equal(0)


func test_host_saves_after_guest_receiver_starts_and_reloads_keeping_hold_and_one_reply() -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	_unit(hmain, 1, "u_h_other", "HostSquad", -20.0, -10.0)
	_unit(hmain, 2, "u_g_bearer", "GuestBearer", -20.0, 0.0, ["Coordinate"])
	var g_recv := _unit(hmain, 2, "u_g_recv", "GuestRecv", -20.0, 6.0)
	_unit(hmain, 3, "u_ai_1", "NachtOne", 20.0, 0.0)
	_unit(hmain, 3, "u_ai_2", "NachtTwo", 20.0, 6.0)

	# Sync table to guest, let GUEST hand off to GuestRecv via its own pick, and start GuestRecv via real radial door.
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_interactive(gmain)
	var g_bearer_on_guest: GameUnit = _find_unit(gmain, "u_g_bearer", "GuestBearer")
	var g_recv_on_guest: GameUnit = _find_unit(gmain, "u_g_recv", "GuestRecv")
	assert_object(g_bearer_on_guest).is_not_null()
	assert_object(g_recv_on_guest).is_not_null()
	await Facade.end_activation_via_radial(gmain, hmain, g_bearer_on_guest)
	await E2EBoot.settle(get_tree(), 4)
	await Facade.click_coordinate_receiver(gmain, g_recv_on_guest)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(g_recv.was_activated_via_coordinate()).is_true()

	await Facade.start_activation_via_radial(gmain, hmain, g_recv_on_guest)
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(CoreActivation.session_open(g_recv_on_guest.unit_id)).override_failure_message(
		"guest Start on GuestRecv before save must succeed").is_true()
	assert_bool(Facade.has_told_start(2, g_recv_on_guest.unit_id)).override_failure_message(
		"host must have recorded guest's start snapshot before save").is_true()
	assert_int(hmain.save_manager.save_game(SAVE)).is_equal(OK)

	# Host reloads online with the same seats and resyncs guest: hold on GuestRecv stays active, AI does NOT act first.
	await SoloHarness.load_file(hmain, SAVE)
	await E2EBoot.settle(get_tree(), 10)
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	var reloaded_recv: GameUnit = _find_unit(hmain, "u_g_recv", "GuestRecv")
	var guest_reloaded_recv: GameUnit = _find_unit(gmain, "u_g_recv", "GuestRecv")
	assert_object(reloaded_recv).override_failure_message("reloaded host missing GuestRecv").is_not_null()
	assert_object(guest_reloaded_recv).override_failure_message("resynced guest missing GuestRecv").is_not_null()
	var ai_done := func() -> int:
		return hmain.opr_army_manager.get_game_units_for_player(3).filter(func(u: GameUnit) -> bool: return u.is_activated).size()
	assert_int(Facade.coordinate_hold_id(hmain)).override_failure_message(
		"host reload online must keep Coordinate hold on guest's receiver").is_equal(reloaded_recv.get_instance_id())
	assert_int(Facade.pending_replies(hmain)).is_equal(1)
	assert_int(ai_done.call()).override_failure_message(
		"host must not spend owed AI reply before guest's Coordinate receiver acts").is_equal(0)

	# Now the GUEST starts and ends its own receiver after reload: host pays exactly 1 AI reply (not 0, not 2).
	await Facade.end_activation_via_radial(gmain, hmain, guest_reloaded_recv)
	await E2EBoot.settle(get_tree(), 10)
	assert_int(ai_done.call()).override_failure_message(
		"ending guest's Coordinate receiver after reload must pay exactly 1 AI reply").is_equal(1)
	assert_int(Facade.pending_replies(hmain)).is_equal(0)
	assert_int(Facade.pending_replies(gmain)).is_equal(0)


func test_non_coop_room_still_zeroes_pending_replies_on_sync_game_state() -> void:
	var pair := await _boot_pair(false)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	_unit(hmain, 1, "u_p1", "P1Unit", -20.0, 0.0)
	_unit(hmain, 2, "u_p2", "P2Unit", 20.0, 0.0)
	Facade.set_pending_replies(hmain, 2)
	await Facade.receive_game_state(gmain, await _pull_state(hmain, hnet))
	await E2EBoot.settle(get_tree(), 4)
	assert_int(Facade.pending_replies(gmain)).is_equal(0)


func _until(ready: Callable, limit_ms := 20000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


func _computer_done(main: Node) -> int:
	return main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Nacht") and u.is_activated).size()


## A table that was never there before joins while the host is asked who goes next, or has named HostRecv. Its player may not begin before
## that unit has acted, the computer answers once, then the newcomer plays; at the end both tables hold the same units in the same places.
func test_a_table_that_joins_during_a_hand_off_ends_the_same(named: bool, test_parameters := [[false], [true]]) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var h_bearer := _unit(hmain, 1, "u_h_bearer", "HostBearer", -20.0, 0.0, ["Coordinate"])
	var h_recv := _unit(hmain, 1, "u_h_recv", "HostRecv", -20.0, 6.0)
	_unit(hmain, 2, "u_g_other", "GuestSquad", -20.0, -10.0)
	_unit(hmain, 2, "u_g_last", "GuestLast", -20.0, -16.0)
	for i in 3:
		_unit(hmain, 3, "u_ai_%d" % i, "Nacht%d" % i, 20.0, 8.0 * i)
	hmain.terrain_overlay.update_objectives([Vector3(0.0, 0.0, 0.2)], [0])   # the computer walks there: its moves have to arrive too
	assert_array(gmain.opr_army_manager.get_all_game_units()).is_empty()
	Facade.set_interactive(hmain)
	await Facade.end_activation_via_radial(hmain, gmain, h_bearer)
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(hmain) == h_bearer)) \
		.override_failure_message("fixture: nobody is asked:\n" + Facade.log_text(hmain)).is_true()
	if named:
		await Facade.click_coordinate_receiver(hmain, h_recv)
		assert_bool(h_recv.was_activated_via_coordinate()).is_true()

	await Facade.receive_game_state(gmain, await _pull_state(hmain, pair["hnet"]))
	await E2EBoot.settle(get_tree(), 8)
	var guests := _find_unit(gmain, "u_g_other", "GuestSquad")
	assert_object(guests).override_failure_message("the newcomer sees no units").is_not_null()
	await Facade.start_activation_via_radial(gmain, hmain, guests)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(CoreActivation.session_open(guests.unit_id)).override_failure_message("the newcomer begins under the hand-off").is_false()
	assert_int(_computer_done(hmain)).override_failure_message("the computer plays under the hand-off:\n" + Facade.log_text(hmain)).is_zero()

	if not named:
		await Facade.click_coordinate_receiver(hmain, h_recv)
	await Facade.end_activation_via_radial(hmain, gmain, h_recv)
	assert_bool(await _until(func() -> bool: return _computer_done(hmain) == 1 and not Facade.ai_busy(hmain))) \
		.override_failure_message("no reply:\n" + Facade.log_text(hmain)).is_true()
	await get_tree().create_timer(1.0).timeout
	assert_int(_computer_done(hmain)).override_failure_message("one reply:\n" + Facade.log_text(hmain)).is_equal(1)
	await Facade.end_activation_via_radial(gmain, hmain, guests)
	assert_bool(await _until(func() -> bool: return _computer_done(hmain) == 2 and not Facade.ai_busy(hmain))) \
		.override_failure_message("the newcomer's turn earns no reply:\n" + Facade.log_text(hmain)).is_true()
	assert_int([0, 1, 2].filter(func(i: int) -> bool:
		return absf(_find_unit(hmain, "u_ai_%d" % i, "").models[0].node.global_position.x - 0.508) > 0.02).size()) \
		.override_failure_message("fixture: the computer moved nobody").is_greater(0)
	var rows := func(main: Node) -> Array: return CoreActivation.rows(main.opr_army_manager.get_all_game_units())
	await _until(func() -> bool: return CoreActivation.rows_match(rows.call(hmain), rows.call(gmain)), 6000)
	assert_bool(CoreActivation.rows_match(rows.call(hmain), rows.call(gmain))) \
		.override_failure_message("two tables:\n%s\n%s" % [rows.call(hmain), rows.call(gmain)]).is_true()
	for main: Node in [hmain, gmain]:
		assert_int(main.opr_army_manager.current_round).is_equal(1)
		assert_int(Facade.pending_replies(main)).is_zero()
		assert_int(Facade.coordinate_hold_id(main)).is_zero()
