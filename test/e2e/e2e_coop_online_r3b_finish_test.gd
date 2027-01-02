extends GdUnitTestSuite
## Online co-op final deployment start gate and empty-human-roster recovery:
## 1. Final start waits when a seat is in return grace (does NOT publish phase "done" or hide the
##    panel) and enters PLAYING on both tables only once start_game_networked(true) succeeds.
## 2. Final start refuses when a partner unit is still on the tray, keeps the guide open with
##    phase != "done" and drops only the bad close so the room can fix placement and enter PLAYING.
## 3. Deleting/retiring the last living human army during guided deployment ends the guide cleanly
##    and unlocks imports on both host and guest tables.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var _remote_sender := 0
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var connected := true
	var held_methods: Array[String] = []
	var held_calls: Array = []
	var drop_methods: Array[String] = []

	func is_multiplayer_active() -> bool:
		return connected

	func _is_session_host() -> bool:
		return is_host and connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _remote_sender

	func _validate_rpc_ready(_ctx := "") -> bool:
		return connected

	func _object_manager() -> Node:
		return get_parent().get_node_or_null("ObjectManager") if get_parent() != null else null

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		if not connected:
			return
		if drop_methods.has(method):
			return
		if held_methods.has(method):
			held_calls.append({"m": method, "a": args.duplicate(true), "to": target_peer})
			return
		for pid in peers_by_id:
			if pid == my_peer or (target_peer != 0 and pid != target_peer):
				continue
			var raw: Variant = peers_by_id[pid]
			if not is_instance_valid(raw):
				continue
			var dst: WiredNet = raw
			if dst.connected and dst.has_method(method):
				var prev := dst._remote_sender
				dst._remote_sender = my_peer
				dst.callv(method, args)
				dst._remote_sender = prev

	func flush_held(method: String = "") -> void:
		var remaining: Array = []
		for call_entry: Dictionary in held_calls:
			if not method.is_empty() and str(call_entry["m"]) != method:
				remaining.append(call_entry)
				continue
			var prev_held := held_methods.duplicate()
			held_methods.erase(str(call_entry["m"]))
			_remote_call(str(call_entry["m"]), call_entry["a"], int(call_entry["to"]))
			held_methods = prev_held
		held_calls = remaining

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
var _next_net_id := 8500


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


func _boot_pair() -> Dictionary:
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
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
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


func _add_unit(pair: Dictionary, pid: int, uid: String, title: String, pos: Vector3, extra_rules: Array = []) -> Dictionary:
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


## 1. Final start waits while a seat is in return grace (phase stays != "done", panel visible with
##    waiting text), then flips both tables to PLAYING and publishes "done" once the seat settles.
func test_deferred_final_start_waits_for_away_seat_then_enters_playing_and_publishes_done() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f1_h1", "HostFinal", tray)
	var p1 := _add_unit(pair, 2, "u_f1_p1", "PartnerFinal", tray)
	var _ai1 := _add_unit(pair, 3, "u_f1_ai", "NachtFinal", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, _ai1, Vector3(0.0, 0.0, -0.3))
	hnet.seats_away[2] = Time.get_ticks_msec()
	Facade.deploy_done_tail(hmain)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Blocked final start must NOT publish phase done").is_equal("main")
	assert_bool(Facade.deploy_panel_visible(hmain)).is_true()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Player 2")
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	# Seat settles -> pending final start wakes, flips room to PLAYING, publishes done, hides panel.
	hnet.seat_is_settled(2)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Host must enter PLAYING once start_game_networked(true) succeeds").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).override_failure_message(
		"Guest must also enter PLAYING once start_game_networked(true) succeeds").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("done")
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_int(Facade.log_text(hmain).count("Deployment complete — the battle begins")).override_failure_message(
		"Battle start line must appear exactly once in the battle log").is_equal(1)


## 2. Final start refuses when a partner unit is still on the tray: keeps phase != "done" and drops
##    only the bad close so the room can fix placement and enter PLAYING cleanly.
func test_final_start_refuses_partner_tray_unit_keeps_guide_open_then_succeeds_after_fix() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f2_h1", "HostReady", tray)
	var p1 := _add_unit(pair, 2, "u_f2_p1", "PartnerLeftOnTray", tray)
	var _ai1 := _add_unit(pair, 3, "u_f2_ai", "NachtReady", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, _ai1, Vector3(0.0, 0.0, -0.3))
	var hnet: WiredNet = pair["hnet"]
	Facade.set_remote_peer_busy(hnet, 42, true)
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	# Partner unit returns to tray right before the final start gate runs.
	_move_both(pair, p1, tray)
	hnet.busy_remote_peers.clear()
	Facade.clear_toast(gmain)
	Facade.deploy_done_tail(hmain)
	await _settle_both(pair)

	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Partner unit on tray must keep guide open instead of stranding phase done").is_equal("main")
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(Facade.deploy_panel_visible(hmain)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	# Partner places unit and closes (closed through the facade until the partner's own close button lands)
	# -> enters PLAYING cleanly on both tables.
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("done")


## 3. Retiring the last living human army during guided deployment ends the guide cleanly and
##    unlocks imports on both host and partner tables.
func test_retiring_last_human_army_during_guide_ends_guide_and_unlocks_both_tables() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var _h1 := _add_unit(pair, 1, "u_f3_h1", "HostLast", tray)
	var _p1 := _add_unit(pair, 2, "u_f3_p1", "PartnerLast", tray)
	var _ai1 := _add_unit(pair, 3, "u_f3_ai", "NachtOnly", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	assert_bool(Facade.army_import_allowed(hmain, 1)).is_false()
	assert_bool(Facade.army_import_allowed(gmain, 2)).is_false()

	# Retire both human armies so only the computer army remains; press host Done.
	hmain.opr_army_manager.retire_army(1)
	hmain.opr_army_manager.retire_army(2)
	gmain.opr_army_manager.retire_army(1)
	gmain.opr_army_manager.retire_army(2)
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle_both(pair)

	assert_bool(Facade.deploy_fsm(hmain).is_empty()).override_failure_message(
		"Host guide must end when no living human units remain").is_true()
	assert_bool(Facade.deploy_fsm(gmain).is_empty()).override_failure_message(
		"Guest guide must also clear when host ends guide").is_true()
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_bool(Facade.deploy_panel_visible(gmain)).is_false()
	assert_str(Facade.toast_text(hmain)).contains("No human units left")
	assert_bool(Facade.army_import_allowed(hmain, 1)).override_failure_message(
		"Host imports must unlock once guide ends for empty human roster").is_true()
	assert_bool(Facade.army_import_allowed(gmain, 2)).override_failure_message(
		"Partner imports must unlock once guide ends for empty human roster").is_true()


## 4. Host Rapid Ambush as the sole round-1 arrival: finishing the guide hides the guide panel
##    BEFORE starting play so the Rapid Ambush placement strip stays open and its answer counts.
func test_host_rapid_ambush_strip_stays_open_and_answer_counts_at_guide_finish() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f4_h1", "HostLine", tray)
	var hr := _add_unit(pair, 1, "u_f4_hr", "HostRapid", tray, ["Rapid Ambush"])
	var p1 := _add_unit(pair, 2, "u_f4_p1", "PartnerLine", tray)
	var ai1 := _add_unit(pair, 3, "u_f4_ai", "NachtLine", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(Facade.deploy_panel_visible(hmain)).override_failure_message(
		"Host Rapid Ambush placement strip must remain visible after guide finish").is_true()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Ambush")

	# Place the Rapid Ambush unit legally (>9" from enemy) and confirm via the open strip.
	_move_both(pair, hr, Vector3(-0.4, 0.0, 0.4))
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await _settle_both(pair)
	assert_bool(SoloController.unit_in_reserve(hr["hmain"] as GameUnit)).override_failure_message(
		"Confirming host Rapid Ambush strip must land the unit out of reserve").is_false()
	assert_int(int((hr["hmain"] as GameUnit).unit_properties.get("ambush_arrived_round", 0))).is_equal(1)


## 5. Guest Rapid Ambush as the sole round-1 arrival: host broadcasts final room state BEFORE
##    starting play so the guest's Rapid Ambush strip stays open and its answer counts.
func test_guest_rapid_ambush_strip_stays_open_and_answer_counts_at_guide_finish() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f5_h1", "HostLine5", tray)
	var p1 := _add_unit(pair, 2, "u_f5_p1", "PartnerLine5", tray)
	var pr := _add_unit(pair, 2, "u_f5_pr", "PartnerRapid", tray, ["Rapid Ambush"])
	var ai1 := _add_unit(pair, 3, "u_f5_ai", "NachtLine5", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(Facade.deploy_panel_visible(gmain)).override_failure_message(
		"Guest Rapid Ambush placement strip must remain visible after final room state").is_true()
	assert_str(Facade.deploy_panel_text(gmain)).contains("Ambush")

	# Guest places its Rapid Ambush unit legally and confirms via the open strip.
	_move_both(pair, pr, Vector3(0.4, 0.0, 0.4))
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await _settle_both(pair)
	assert_bool(SoloController.unit_in_reserve(pr["gmain"] as GameUnit)).override_failure_message(
		"Confirming guest Rapid Ambush strip must land the unit out of reserve").is_false()
	assert_bool(SoloController.unit_in_reserve(pr["hmain"] as GameUnit)).is_false()
	assert_int(int((pr["hmain"] as GameUnit).unit_properties.get("ambush_arrived_round", 0))).is_equal(1)


## 6. Pending start reads every human seat at rest: a partner remote preview held over a legal
##    spot while the start waits (even with zero prior closes) cannot start play; dropping it
##    back on the tray keeps the table in DEPLOYMENT with the guide open.
func test_pending_start_rejects_remote_preview_over_board_and_holds_deployment() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f6_h1", "HostSix", tray)
	var p1 := _add_unit(pair, 2, "u_f6_p1", "PartnerPreviewSix", tray)
	var ai1 := _add_unit(pair, 3, "u_f6_ai", "NachtSix", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	# Hold pending start on a watcher grace with zero closes (as at phased-mission end).
	Facade.set_host_seat_away(hnet, 4)
	Facade.set_pending_advance(hmain, "start")
	# Partner holds a remote preview of its tray unit over a legal spot on the board.
	var p_mod: ModelInstance = (p1["hmain"] as GameUnit).models[0]
	var p_nid := int(p_mod.node.get_meta("network_id"))
	Facade.note_remote_preview(hmain, p_nid, p_mod.node, 42, Vector3(0.3, 0.0, 0.3))

	# Watcher settles -> pending start waits while partner holds preview, then after cancel
	# sees p1 on tray, refuses start, and notifies partner locally without prior close!
	var gmain: Node = pair["gmain"]
	Facade.clear_toast(gmain)
	hnet.seat_is_settled(4)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Pending start must hold while partner holds a remote preview").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	Facade.restore_remote_previews(hmain, 42)
	await _settle_both(pair)

	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Pending start must read remote previews at rest and refuse play").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")
	assert_bool(Facade.deploy_panel_visible(hmain)).is_true()
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Refused partner must be told which unit is still on the tray even without a prior close").contains("PartnerPreviewSix")


## 7. Deleting the sole human regiment during a roll-off pause ends the guide permanently;
##    when the roll-off timer finishes it must not write back into the cleared guide or re-lock lists.
func test_deleting_only_human_regiment_during_rolloff_keeps_guide_cleared_and_lists_open() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f7_h1", "OnlyRegiment", tray)
	var _ai1 := _add_unit(pair, 3, "u_f7_ai", "NachtSeven", tray)
	hmain.opr_army_manager.regiments["u_f7_h1"] = true

	Facade.set_paced_fast(hmain)
	Facade.press_deploy(hmain)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")
	assert_bool(Facade.army_import_allowed(hmain, 1)).is_false()

	# Start the paced roll-off, then delete the sole human regiment during its wait.
	Facade.start_roll_off(hmain)
	await E2EBoot.settle(get_tree(), 2)
	Facade.delete_unit(hmain, h1["hmain"] as GameUnit)
	Facade.delete_unit(gmain, h1["gmain"] as GameUnit)

	# Let the roll-off pace timers expire completely -> guide ends cleanly and stays cleared.
	await get_tree().create_timer(1.2).timeout
	await _settle_both(pair)

	assert_bool(Facade.deploy_fsm(hmain).is_empty()).override_failure_message(
		"Cleared guide must stay empty after roll-off timers finish").is_true()
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_bool(Facade.army_import_allowed(hmain, 1)).override_failure_message(
		"Host army lists must remain unlocked after roll-off timers finish").is_true()
	assert_bool(Facade.army_import_allowed(gmain, 2)).override_failure_message(
		"Guest army lists must remain unlocked after roll-off timers finish").is_true()


## 8. Rapid Ambush held over the board by partner while pending start waits: start holds until
##    the preview is cancelled back to the tray, keeping Rapid Ambush in reserve so it arrives in round 1.
func test_held_rapid_ambush_preview_holds_start_and_still_arrives_in_round_one_after_cancel() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f8_h1", "HostEight", tray)
	var p1 := _add_unit(pair, 2, "u_f8_p1", "PartnerEight", tray)
	var pr := _add_unit(pair, 2, "u_f8_pr", "PartnerRapidHeld", tray, ["Rapid Ambush"])
	var ai1 := _add_unit(pair, 3, "u_f8_ai", "NachtEight", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	Facade.set_host_seat_away(hnet, 4)
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	# Partner holds its Rapid Ambush unit over the board when the watcher settles.
	var pr_mod: ModelInstance = (pr["hmain"] as GameUnit).models[0]
	var pr_nid := int(pr_mod.node.get_meta("network_id"))
	Facade.note_remote_preview(hmain, pr_nid, pr_mod.node, 42, Vector3(0.4, 0.0, 0.4))
	hnet.seat_is_settled(4)
	await _settle_both(pair)

	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Pending start must wait while partner holds Rapid Ambush preview").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_str(Facade.deploy_panel_text(hmain)).contains("Player 2 is moving a unit")
	assert_str(Facade.deploy_panel_text(gmain)).contains("Put down the units you hold first")

	# Partner cancels preview back to tray -> start runs and Rapid Ambush is STILL in reserve for round 1!
	Facade.restore_remote_previews(hmain, 42)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(pr["hmain"] as GameUnit)).override_failure_message(
		"Cancelled Rapid Ambush preview must keep ambush_reserve so round-1 arrival opens").is_true()
	assert_bool(Facade.deploy_panel_visible(gmain)).override_failure_message(
		"Guest Rapid Ambush strip must open in round 1 after cancelled preview").is_true()
	assert_str(Facade.deploy_panel_text(gmain)).contains("Ambush")


## 9. Two people without a guide: P2 readies with its unit on the board then holds a preview over
##    the tray while P1 presses Ready -> Ready must NOT start play and P2's Ready is taken back.
func test_ordinary_ready_refuses_start_while_partner_holds_unit_preview_over_tray() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	# Plain two-human online room (no AI, no deployment guide).
	for m in [hmain, pair["gmain"]]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f9_h1", "HumanOne", Vector3(-0.3, 0.0, 0.3))
	var p1 := _add_unit(pair, 2, "u_f9_p1", "HumanTwo", Vector3(0.3, 0.0, 0.3))
	assert_object(h1["hmain"]).is_not_null()

	# P2 readies while its unit stands on the board, then holds a remote preview over the tray.
	gnet.set_local_ready(true)
	await _settle_both(pair)
	assert_bool(gnet.is_local_ready()).is_true()
	var p_mod: ModelInstance = (p1["hmain"] as GameUnit).models[0]
	var p_nid := int(p_mod.node.get_meta("network_id"))
	Facade.note_remote_preview(hmain, p_nid, p_mod.node, 42, tray)

	# P1 presses Ready -> must refuse start and take back P2's Ready!
	hnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Ordinary Ready must not start play while partner holds a unit over the tray").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(gnet.is_local_ready()).override_failure_message(
		"Partner holding a unit over the tray must have its Ready vote taken back").is_false()


## 10. Arrival question open on guest while a full room-state snapshot arrives: snapshot must
##     NOT hide the guest's active Rapid Ambush placement strip.
func test_full_room_state_snapshot_does_not_hide_open_guest_ambush_strip() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f10_h1", "HostTen", tray)
	var p1 := _add_unit(pair, 2, "u_f10_p1", "PartnerTen", tray)
	var pr := _add_unit(pair, 2, "u_f10_pr", "PartnerRapidTen", tray, ["Rapid Ambush"])
	var ai1 := _add_unit(pair, 3, "u_f10_ai", "NachtTen", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_bool(Facade.deploy_panel_visible(gmain)).is_true()
	assert_str(Facade.deploy_panel_text(gmain)).contains("Ambush")

	# Apply a fresh full room-state snapshot (with empty deploy_prompt in PLAYING) while Ambush strip is open.
	Facade.apply_room_state(gmain, Facade.build_room_state(hmain))
	await _settle_both(pair)
	assert_bool(Facade.deploy_panel_visible(gmain)).override_failure_message(
		"Room-state snapshot during play must never hide an open Ambush placement strip").is_true()
	assert_str(Facade.deploy_panel_text(gmain)).contains("Ambush")
	assert_object(pr["gmain"]).is_not_null()


## 11. Same-second restart of roll-off: clearing the guide, reviving, and starting a new roll-off
##     within the same second must not let the earlier roll-off's timer finish the new guide early.
func test_same_second_restart_rolloff_is_not_corrupted_by_earlier_rolloff_timer() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f11_h1", "HostEleven", tray)
	var _ai1 := _add_unit(pair, 3, "u_f11_ai", "NachtEleven", tray)

	Facade.set_paced_fast(hmain)
	Facade.press_deploy(hmain)
	await _settle_both(pair)
	var shared_seed := int(Facade.deploy_fsm(hmain).get("seed", 0))
	Facade.start_roll_off(hmain)
	# Wait past the first half of the first roll-off, then clear, revive, and start a fresh roll-off with the SAME seed.
	await get_tree().create_timer(0.15).timeout
	((h1["hmain"] as GameUnit).models[0] as ModelInstance).is_alive = false
	Facade.close_all_seats(hmain)
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(Facade.deploy_fsm(hmain).is_empty()).is_true()

	((h1["hmain"] as GameUnit).models[0] as ModelInstance).is_alive = true
	Facade.press_deploy(hmain)
	Facade.set_roll_off_seed(hmain, shared_seed)
	var second_step := int(Facade.deploy_fsm(hmain).get("step", 0))
	# Leave the restarted guide waiting in "rolloff" while the first roll-off's timers fire.
	await get_tree().create_timer(1.0).timeout
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Earlier roll-off timer with the same seed must not advance the restarted roll-off").is_equal("rolloff")
	assert_int(int(Facade.deploy_fsm(hmain).get("step", 0))).is_equal(second_step)


## 12. Guest removes the last living loose human model during the roll-off: after the roll-off
##     waits, the guide ends cleanly and unlocks imports on both tables without a deletion hook.
func test_guest_removing_last_loose_model_during_rolloff_ends_guide_and_unlocks_lists() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var p1 := _add_unit(pair, 2, "u_f12_p1", "OnlyGuestLoose", tray)
	var _ai1 := _add_unit(pair, 3, "u_f12_ai", "NachtTwelve", tray)

	Facade.set_paced_fast(hmain)
	Facade.press_deploy(hmain)
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")
	Facade.start_roll_off(hmain)
	await E2EBoot.settle(get_tree(), 2)

	# Simulate guest removing its last loose model (model dead synced over wire, NO host unit_deleted signal).
	for key in ["hmain", "gmain"]:
		((p1[key] as GameUnit).models[0] as ModelInstance).is_alive = false
	await get_tree().create_timer(1.2).timeout
	await _settle_both(pair)

	assert_bool(Facade.deploy_fsm(hmain).is_empty()).override_failure_message(
		"Guide must end after roll-off wait when guest removed the last loose human model").is_true()
	assert_bool(Facade.deploy_fsm(gmain).is_empty()).is_true()
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_bool(Facade.army_import_allowed(hmain, 1)).is_true()
	assert_bool(Facade.army_import_allowed(gmain, 2)).is_true()


## 13. P2 lifts a deployed unit locally without motion (no preview sent yet) right as play starts:
##     both tables put down held drags on entry to PLAYING so the figure stands at its deployed spot.
func test_battle_start_puts_down_unmoved_guest_lift_at_deployed_place_on_both_tables() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	for m in [hmain, gmain]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var p_deployed := Vector3(0.3, 0.0, 0.3)
	var _h1 := _add_unit(pair, 1, "u_f13_h1", "HostLift", Vector3(-0.3, 0.0, 0.3))
	var p1 := _add_unit(pair, 2, "u_f13_p1", "PartnerLift", p_deployed)

	gnet.set_local_ready(true)
	await _settle_both(pair)
	# P2 lifts locally (no motion/preview sent to host), then P1 readies and play starts.
	var g_node: Node3D = ((p1["gmain"] as GameUnit).models[0] as ModelInstance).node
	Facade.begin_local_drag(gmain, g_node, Vector3(0.3, 0.15, 0.3))
	assert_bool(gmain.object_manager.is_dragging()).is_true()

	hnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(gmain.object_manager.is_dragging()).override_failure_message(
		"Guest must put down an unmoved lift when battle starts").is_false()
	assert_float(g_node.global_position.distance_to(p_deployed)).override_failure_message(
		"Guest figure must return to its deployed spot at battle start").is_less(0.001)
	var h_node: Node3D = ((p1["hmain"] as GameUnit).models[0] as ModelInstance).node
	assert_float(h_node.global_position.distance_to(p_deployed)).is_less(0.001)


## 14. P2 holds a Shift+R group turn on two loose models until the live broadcast reaches the host,
##     then play starts: entering PLAYING commits the turn so both tables match in place and heading.
func test_battle_start_commits_held_group_turn_matching_both_tables() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	for m in [hmain, gmain]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var _h1 := _add_unit(pair, 1, "u_f14_h1", "HostTurn", Vector3(-0.3, 0.0, 0.3))
	var p_a_pos := Vector3(0.25, 0.0, 0.3)
	var p_b_pos := Vector3(0.35, 0.0, 0.3)
	var p_a := _add_unit(pair, 2, "u_f14_pa", "PartnerTurnA", p_a_pos)
	var p_b := _add_unit(pair, 2, "u_f14_pb", "PartnerTurnB", p_b_pos)

	gnet.set_local_ready(true)
	await _settle_both(pair)
	var ha: Node3D = ((p_a["hmain"] as GameUnit).models[0] as ModelInstance).node
	var hb: Node3D = ((p_b["hmain"] as GameUnit).models[0] as ModelInstance).node
	var ga: Node3D = ((p_a["gmain"] as GameUnit).models[0] as ModelInstance).node
	var gb: Node3D = ((p_b["gmain"] as GameUnit).models[0] as ModelInstance).node
	gmain.object_manager.select_objects([ga, gb])
	gmain.object_manager.begin_rotation_capture(true)
	# Let main._process drive the held group turn long enough for a real throttled broadcast to reach host.
	await get_tree().create_timer(0.20).timeout
	await _settle_both(pair, 2)
	assert_bool(gmain.object_manager.turn_is_held()).is_true()
	assert_float(hb.global_position.distance_to(p_b_pos)).override_failure_message(
		"Host must already show the turned group position before battle start").is_greater(0.005)
	assert_float(absf(angle_difference(ha.rotation.y, 0.0))).override_failure_message(
		"Host must already show the turned pivot heading before battle start").is_greater(0.05)

	# While partner's held group-turn preview is live on host, host Ready waits.
	hnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Host Ready must wait while partner's held group-turn preview is live").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(hmain.object_manager.remote_preview_peers().has(42)).is_true()

	# Once the earlier preview clears, seat 1 is still Ready; a new turn begun right before seat 2
	# presses Ready (before its preview reaches host) commits cleanly on both tables when PLAYING arrives.
	gmain.object_manager.commit_rotation_capture()
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	gmain.object_manager.begin_rotation_capture(true)
	gmain.object_manager.rotate_selected_group(18.0)
	gnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(gmain.object_manager.turn_is_held()).override_failure_message(
		"Guest must end a held group turn when battle starts").is_false()
	assert_float(ga.global_position.distance_to(ha.global_position)).override_failure_message(
		"First turned model must match host position after battle start").is_less(0.001)
	assert_float(gb.global_position.distance_to(hb.global_position)).override_failure_message(
		"Second turned model must match host position after battle start").is_less(0.001)
	assert_float(absf(angle_difference(ga.rotation.y, ha.rotation.y))).override_failure_message(
		"First turned model must match host heading after battle start").is_less(0.001)
	assert_float(absf(angle_difference(gb.rotation.y, hb.rotation.y))).override_failure_message(
		"Second turned model must match host heading after battle start").is_less(0.001)


## 15. P2 holds an R turn on a deployed regiment whose heading reached the host before start:
##     entering PLAYING commits the turn so both tables match in place and heading.
func test_battle_start_commits_held_regiment_turn_matching_both_tables() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	for m in [hmain, gmain]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var _h2 := _add_unit(pair, 1, "u_f14b_h1", "HostRegTurn", Vector3(-0.3, 0.0, 0.3))
	var reg_pos := Vector3(0.3, 0.0, 0.3)
	var reg_units := _add_unit(pair, 2, "u_f14b_p1", "PartnerRegiment", reg_pos)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var trays := {}
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
		var gu: GameUnit = reg_units[key]
		gu.unit_properties.merge({"regiment_mode": true, "base_is_square": true,
			"base_width_mm": 25, "base_depth_mm": 25, "base_size_round": 25}, true)
		var rtray := RegimentTray.new()
		m.object_manager.add_child(rtray)
		rtray.form([(gu.models[0] as ModelInstance).node], [Vector2(0.025, 0.025)], 1)
		rtray.global_position = reg_pos
		rtray.set_meta("network_id", tray_nid)
		var reg := Regiment.new(gu, rtray, 1)
		rtray.set_meta("regiment", reg)
		m.opr_army_manager.regiments[gu.unit_id] = reg
		trays[key] = rtray
	var htray: RegimentTray = trays["hmain"]
	var gtray: RegimentTray = trays["gmain"]

	gnet.set_local_ready(true)
	await _settle_both(pair)
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.begin_rotation_capture(false)
	gtray.rotation.y += 0.8
	gnet.broadcast_rotation_batch([tray_nid, gtray.rotation.y])
	await _settle_both(pair)
	assert_bool(gmain.object_manager.turn_is_held()).is_true()
	assert_float(absf(angle_difference(htray.rotation.y, gtray.rotation.y))).override_failure_message(
		"Host must already show the turned regiment heading before battle start").is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, 0.0))).is_greater(0.5)
	# While partner's held regiment-turn preview is live on host, host Ready waits.
	hnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Host Ready must wait while partner's held regiment-turn preview is live").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(hmain.object_manager.remote_preview_peers().has(42)).is_true()

	# Once the earlier preview clears, seat 1 is still Ready; a new regiment turn begun right before
	# seat 2 presses Ready (before its preview reaches host) commits the final heading to host on PLAYING.
	gmain.object_manager.commit_rotation_capture()
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	gmain.object_manager.begin_rotation_capture(false)
	gtray.rotation.y = 1.0
	gnet.set_local_ready(true)
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(gmain.object_manager.turn_is_held()).override_failure_message(
		"Guest must end a held regiment turn when battle starts").is_false()
	assert_float(gtray.global_position.distance_to(htray.global_position)).is_less(0.001)
	assert_float(absf(angle_difference(gtray.rotation.y, htray.rotation.y))).override_failure_message(
		"Regiment heading must match host after battle start").is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, 1.0))).override_failure_message(
		"Host already in PLAYING must accept the guest's final committed regiment heading").is_less(0.001)


## 15. Sort Table while P2 holds a remote preview clears both the host's preview entry and P2's
##     drag so neither the deployment guide nor ordinary Ready is blocked afterward.
func test_sort_table_while_partner_holds_clears_preview_so_ready_and_guide_proceed() -> void:
	# (a) Guided co-op deployment proceeds after Sort Table while partner holds a preview.
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f15a_h1", "HostSortGuide", tray)
	var p1 := _add_unit(pair, 2, "u_f15a_p1", "PartnerSortGuide", tray)
	var ai1 := _add_unit(pair, 3, "u_f15a_ai", "NachtSortGuide", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	var hp_node: Node3D = ((p1["hmain"] as GameUnit).models[0] as ModelInstance).node
	var gp_node: Node3D = ((p1["gmain"] as GameUnit).models[0] as ModelInstance).node
	Facade.note_remote_preview(hmain, int(hp_node.get_meta("network_id")), hp_node, 42, Vector3(0.35, 0.0, 0.3))
	Facade.begin_local_drag(gmain, gp_node, Vector3(0.35, 0.0, 0.3))

	hmain.object_manager.sort_table(true)
	await _settle_both(pair)
	assert_array(hmain.object_manager.remote_preview_peers()).override_failure_message(
		"Sort Table must clear remote preview entries on host").is_empty()
	assert_bool(gmain.object_manager.is_dragging()).override_failure_message(
		"Synced Sort Table must put down the partner's held drag").is_false()

	for m in [hmain, gmain]:
		m.object_manager.end_glides()   # else the walk home brings a figure back after it is placed anew
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Deployment guide must start play after Sort Table cleared the held preview").is_equal(OPRArmyManager.GamePhase.PLAYING)

	# (b) Plain two-human ordinary Ready also proceeds after Sort Table while partner holds a preview.
	var pair2 := await _boot_pair()
	var hmain2: Node = pair2["hmain"]
	var gmain2: Node = pair2["gmain"]
	var hnet2: WiredNet = pair2["hnet"]
	var gnet2: WiredNet = pair2["gnet"]
	for m in [hmain2, gmain2]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var h2 := _add_unit(pair2, 1, "u_f15b_h1", "HostSortReady", Vector3(-0.3, 0.0, 0.3))
	var p2 := _add_unit(pair2, 2, "u_f15b_p1", "PartnerSortReady", Vector3(0.3, 0.0, 0.3))
	var hp2: Node3D = ((p2["hmain"] as GameUnit).models[0] as ModelInstance).node
	var gp2: Node3D = ((p2["gmain"] as GameUnit).models[0] as ModelInstance).node
	Facade.note_remote_preview(hmain2, int(hp2.get_meta("network_id")), hp2, 42, Vector3(0.35, 0.0, 0.3))
	Facade.begin_local_drag(gmain2, gp2, Vector3(0.35, 0.0, 0.3))

	hmain2.object_manager.sort_table(true)
	await _settle_both(pair2)
	for m in [hmain2, gmain2]:
		m.object_manager.end_glides()
	_move_both(pair2, h2, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	gnet2.set_local_ready(true)
	hnet2.set_local_ready(true)
	await _settle_both(pair2)
	assert_int(hmain2.opr_army_manager.game_phase).override_failure_message(
		"Ordinary Ready must start play after Sort Table cleared the held preview").is_equal(OPRArmyManager.GamePhase.PLAYING)


## 16. While the host holds a local drag as the stage waits, the host sees the own-hand sentence
##     and the empty-handed guest sees the numbered sentence naming Player 1.
func test_host_drag_shows_numbered_sentence_to_guest_and_own_sentence_to_host() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f16_h1", "HostHoldText", tray)
	var p1 := _add_unit(pair, 2, "u_f16_p1", "PartnerReadsText", tray)
	var ai1 := _add_unit(pair, 3, "u_f16_ai", "NachtText", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	var h_node: Node3D = ((h1["hmain"] as GameUnit).models[0] as ModelInstance).node
	Facade.begin_local_drag(hmain, h_node, Vector3(-0.25, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)

	assert_str(Facade.deploy_panel_text(hmain)).override_failure_message(
		"Host holding its own unit must see the own-hand sentence").is_equal("Put down the units you hold first.")
	assert_str(Facade.deploy_panel_text(gmain)).override_failure_message(
		"Empty-handed guest must see the numbered sentence naming Player 1").is_equal("Player 1 is moving a unit.")
	Facade.cancel_local_drag(hmain)


## 17. A drag preview of a loose reserve model that crosses Sort Table (arriving at host after its
##     local Sort and before the partner receives Sort) expires after the preview lease so the host's
##     seat entry clears and both guided deployment and ordinary Ready proceed.
func test_preview_crossing_sort_table_expires_after_lease_so_guide_and_ready_proceed() -> void:
	# (a) Guided co-op deployment: partner drags a loose Ambush reserve model while host sorts,
	#     one more preview arrives at host after local Sort, partner puts down on receiving Sort,
	#     the reserve stays off-table while other units deploy, and the lease expiry wakes the guide.
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_f17a_h1", "HostCrossGuide", tray)
	var p1 := _add_unit(pair, 2, "u_f17a_p1", "PartnerCrossGuide", tray)
	var p_res := _add_unit(pair, 2, "u_f17a_res", "PartnerCrossReserve", tray, ["Ambush"])
	var ai1 := _add_unit(pair, 3, "u_f17a_ai", "NachtCrossGuide", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	var hp_res: Node3D = ((p_res["hmain"] as GameUnit).models[0] as ModelInstance).node
	var gp_res: Node3D = ((p_res["gmain"] as GameUnit).models[0] as ModelInstance).node
	var res_nid := int(hp_res.get_meta("network_id"))
	Facade.begin_local_drag(gmain, gp_res, Vector3(4.85, 0.0, 0.05))
	gnet.broadcast_move_preview_batch([res_nid, 4.85, 0.0, 0.05])
	assert_bool(hmain.object_manager.remote_preview_peers().has(42)).is_true()

	# Host sorts locally while sync_sort_table is still in transit to guest; one more preview
	# arrives at host after host's local Sort and recreates the remote preview entry.
	hnet.held_methods.append("sync_sort_table")
	hmain.object_manager.sort_table(true)
	assert_array(hmain.object_manager.remote_preview_peers()).is_empty()
	gnet.broadcast_move_preview_batch([res_nid, 4.8, 0.0, 0.1])
	assert_bool(hmain.object_manager.remote_preview_peers().has(42)).override_failure_message(
		"Crossing preview arriving after host local Sort must recreate the preview entry").is_true()

	# Guest receives sync_sort_table and puts down; its pre-Sort cancel restore does not clear the
	# host's post-Sort entry (just as an overtaken pre-Sort frame is dropped on the wire).
	gnet.drop_methods.append_array(["move_objects_batch_networked", "rotate_objects_batch_networked"])
	hnet.flush_held("sync_sort_table")
	gnet.drop_methods.clear()
	await _settle_both(pair)
	assert_bool(gmain.object_manager.is_dragging()).is_false()
	assert_bool(hmain.object_manager.remote_preview_peers().has(42)).is_true()

	# Deploy the other units, leaving the Ambush reserve aside; before the lease expires, guide waits.
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	_move_both(pair, ai1, Vector3(0.0, 0.0, -0.3))
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Guide must still wait before the stale crossing preview's lease expires").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	# Advance host past PREVIEW_LEASE_S (3 s): entry clears and wakes the waiting guide into play.
	for _i in range(32):
		hmain.object_manager._process(0.1)
	await _settle_both(pair)
	assert_array(hmain.object_manager.remote_preview_peers()).override_failure_message(
		"Stale crossing preview entry must expire after the 3 s lease").is_empty()
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Guided deployment must proceed into PLAYING once the lease expires").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)

	# (b) Plain two-human ordinary Ready: same crossing preview blocks Ready until lease expiry,
	#     then clears so Ready starts play on both tables.
	var pair2 := await _boot_pair()
	var hmain2: Node = pair2["hmain"]
	var gmain2: Node = pair2["gmain"]
	var hnet2: WiredNet = pair2["hnet"]
	var gnet2: WiredNet = pair2["gnet"]
	for m in [hmain2, gmain2]:
		m.solo_ai_slots.clear()
		m.solo_coop_table = false
		Facade.set_deploy_fsm(m, {})
	var h2 := _add_unit(pair2, 1, "u_f17b_h1", "HostCrossReady", Vector3(-0.3, 0.0, 0.3))
	var p2 := _add_unit(pair2, 2, "u_f17b_p1", "PartnerCrossReady", Vector3(0.3, 0.0, 0.3))
	var p2_res := _add_unit(pair2, 2, "u_f17b_res", "PartnerCrossReadyRes", tray, ["Ambush"])
	var hp2_res: Node3D = ((p2_res["hmain"] as GameUnit).models[0] as ModelInstance).node
	var gp2_res: Node3D = ((p2_res["gmain"] as GameUnit).models[0] as ModelInstance).node
	var res2_nid := int(hp2_res.get_meta("network_id"))
	Facade.begin_local_drag(gmain2, gp2_res, Vector3(4.85, 0.0, 0.05))
	gnet2.broadcast_move_preview_batch([res2_nid, 4.85, 0.0, 0.05])

	hnet2.held_methods.append("sync_sort_table")
	hmain2.object_manager.sort_table(true)
	gnet2.broadcast_move_preview_batch([res2_nid, 4.8, 0.0, 0.1])
	assert_bool(hmain2.object_manager.remote_preview_peers().has(42)).is_true()
	gnet2.drop_methods.append_array(["move_objects_batch_networked", "rotate_objects_batch_networked"])
	hnet2.flush_held("sync_sort_table")
	gnet2.drop_methods.clear()
	await _settle_both(pair2)
	assert_bool(gmain2.object_manager.is_dragging()).is_false()

	_move_both(pair2, h2, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	gnet2.set_local_ready(true)
	hnet2.set_local_ready(true)
	await _settle_both(pair2)
	assert_int(hmain2.opr_army_manager.game_phase).override_failure_message(
		"Ordinary Ready must be held back before the stale crossing preview's lease expires").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	for _i in range(32):
		hmain2.object_manager._process(0.1)
	await _settle_both(pair2)
	assert_array(hmain2.object_manager.remote_preview_peers()).override_failure_message(
		"Stale crossing preview entry must expire after the 3 s lease (ordinary Ready)").is_empty()
	gnet2.set_local_ready(true)
	hnet2.set_local_ready(true)
	await _settle_both(pair2)
	assert_int(hmain2.opr_army_manager.game_phase).override_failure_message(
		"Ordinary Ready must proceed into PLAYING once the lease expires").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(gmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
