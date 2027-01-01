extends GdUnitTestSuite
## Online co-op host link-waiting guard and per-credit deploy step bump (preserving existing closes).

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
var _next_net_id: int = 7200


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
	hnet.connected_peers.assign([42])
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
	return {"hmain": hmain, "hnet": hnet, "gmain": gmain, "gnet": gnet}


func _add_unit(pair: Dictionary, pid: int, uid: String, title: String, pos: Vector3) -> Dictionary:
	var out := {}
	var nid := _next_net_id
	_next_net_id += 4
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
		var gu := E2EBoot.make_unit(m, pid, title, [pos])
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = pid
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["game_system"] = "gf"
		gu.unit_properties["faction_folder"] = "battle_brothers"
		m.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		mi.node.set_meta("network_id", nid)
		if m.object_manager != null and mi.node.get_parent() != m.object_manager:
			mi.node.reparent(m.object_manager)
		out[key] = gu
	return out


func _move_both(pair: Dictionary, units: Dictionary, pos: Vector3) -> void:
	for key in ["hmain", "gmain"]:
		var gu: GameUnit = units[key]
		for m in gu.models:
			(m as ModelInstance).node.global_position = pos


## 1. Host link down: closing refuses with toast AND updates the strip label to explain why;
##    no seat close is recorded until the connection is back.
func test_host_link_waiting_updates_strip_and_blocks_closes_until_link_returns() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_ls1_h1", "HostLink", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_ls1_p1", "PartnerLink", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_ls1_ai", "NachtLink", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	hnet.connected = false
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)

	assert_str(Facade.toast_text(hmain)).contains("connection")
	assert_str(Facade.deploy_panel_text(hmain)).override_failure_message(
		"Host strip must explain why action is held while link is down").contains("connection")
	assert_bool(Facade.seat_has_close(hmain, 1)).is_false()
	assert_object(h1["hmain"]).is_not_null()

	hnet.connected = true
	hmain.call("_coop_try_close_stage")
	await E2EBoot.settle(get_tree(), 4)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()


## 2. Every credited placement bumps the deploy step while keeping already-closed seats valid
##    and without showing a false refusal toast on a partner who still has units on the tray.
func test_credited_placement_bumps_step_preserves_existing_closes_and_avoids_false_guest_toast() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_ls2_h1", "HostStep", tray)
	var p1 := _add_unit(pair, 2, "u_ls2_p1", "PartnerStepA", tray)
	_add_unit(pair, 2, "u_ls2_p2", "PartnerStepB", tray)
	_add_unit(pair, 3, "u_ls2_ai1", "NachtStepA", tray)
	_add_unit(pair, 3, "u_ls2_ai2", "NachtStepB", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	var step0 := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(step0).is_greater(0)

	# Host places h1 and credits it -> step must bump, and guest with tray units gets no false toast.
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	Facade.clear_toast(gmain)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)

	var step1 := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(step1).override_failure_message(
		"Crediting a placement must bump the deploy step").is_greater(step0)
	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"Step bump from a credited placement must not show a refusal toast on guest").is_empty()

	# Host closes seat 1, then partner credits p1 -> step bumps again and seat 1 stays closed.
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()

	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	Facade.clear_toast(gmain)
	hmain.call("_solo_deploy_human_done_one", 2, [p1["hmain"]])
	await E2EBoot.settle(get_tree(), 6)

	var step2 := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(step2).is_greater(step1)
	assert_bool(Facade.seat_has_close(hmain, 1)).override_failure_message(
		"Already-closed host seat must stay closed across a partner's credited placement").is_true()
	assert_str(Facade.toast_text(gmain)).is_empty()


## 3. While the host link is down, Unit placed is blocked at the same link door as No units left:
##    neither records a unit, bumps the step, nor hands over to NACHTMAHR until the link is back.
func test_host_link_waiting_blocks_unit_placed_and_ai_handover_until_link_returns() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_ls3_h1", "HostLinkPlace", tray)
	_add_unit(pair, 2, "u_ls3_p1", "PartnerLinkPlace", tray)
	_add_unit(pair, 3, "u_ls3_ai1", "NachtLinkA", tray)
	_add_unit(pair, 3, "u_ls3_ai2", "NachtLinkB", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	var ai_before: int = hmain.solo_controller.deploy_pending()
	assert_int(ai_before).is_greater(0)
	var step0 := int(Facade.deploy_fsm(hmain).get("step", 0))
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))

	# Lose the relay before pressing either button, press No units left, then try Unit placed.
	hnet.connected = false
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(hmain)).contains("connection")

	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	var fsm_after := Facade.deploy_fsm(hmain)
	var recorded: Dictionary = fsm_after.get("human_placed", {})
	assert_bool(recorded.has("u_ls3_h1")).override_failure_message(
		"Unit placed while link is down must not record the unit").is_false()
	assert_int(int(fsm_after.get("step", 0))).override_failure_message(
		"Unit placed while link is down must not advance the deploy step").is_equal(step0)
	assert_int(hmain.solo_controller.deploy_pending()).override_failure_message(
		"Unit placed while link is down must not hand over to NACHTMAHR").is_equal(ai_before)
	assert_str(Facade.toast_text(hmain)).contains("connection")

	# Direct call to the recording door while link is still down must also wait.
	hmain.call("_solo_deploy_human_done_one", 1, [h1["hmain"]])
	await E2EBoot.settle(get_tree(), 4)
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_ls3_h1")).is_false()
	assert_int(hmain.solo_controller.deploy_pending()).is_equal(ai_before)

	# Reconnect -> host strip recovers and Unit placed now records and hands over cleanly.
	hnet.connected = true
	hmain.call("_coop_try_close_stage")
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn1(hmain).visible).is_true()
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_ls3_h1")).is_true()
	assert_int(int(Facade.deploy_fsm(hmain).get("step", 0))).is_greater(step0)


## 4. link_waiting is carried as a boolean fact in room state: while the host waits for a roster
##    that settles later than a guest rejoin, buttons on host & guest stay disabled, turn text
##    is never overwritten with the warning, and roster settle clears the warning on both tables.
func test_link_waiting_flag_disables_buttons_preserves_turn_text_and_clears_on_roster_settle() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_ls4_h1", "HostRaid", tray)
	_add_unit(pair, 2, "u_ls4_p1", "PartnerRaid", tray)
	_add_unit(pair, 3, "u_ls4_ai1", "NachtRaid", tray)
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)
	var orig_host_text := Facade.deploy_panel_text(hmain)
	assert_str(orig_host_text).not_contains("connection")

	# Host disconnects, presses Unit placed -> warning shown, buttons disabled, room state carries link_waiting=true
	# WITHOUT copying the warning into deploy_prompt.
	hnet.connected = false
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(hmain)).contains("connection")
	assert_bool(Facade.deploy_panel_btn1(hmain).is_visible_in_tree()).override_failure_message(
		"Host button 1 must be hidden while link_waiting is true").is_false()
	assert_bool(Facade.deploy_panel_btn2(hmain).is_visible_in_tree()).override_failure_message(
		"Host button 2 must be hidden while link_waiting is true").is_false()

	# Host reconnects while roster is still settling (unnamed peers), guest receives targeted room state.
	lobby.unnamed = true
	hnet.connected = true
	var snap: Dictionary = hmain.call("_build_coop_room_state")
	assert_bool(bool(snap.get("link_waiting", false))).override_failure_message(
		"Room state must carry link_waiting=true while host waits for roster").is_true()
	var prompt_text := str((snap.get("deploy_prompt", {}) as Dictionary).get("text", ""))
	assert_str(prompt_text).override_failure_message(
		"Warning text must never be copied into deploy_prompt turn instructions").not_contains("connection")

	hmain.call("_broadcast_coop_room_state", 42)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(gmain)).override_failure_message(
		"Guest must render connection warning from link_waiting flag").contains("connection")

	# Roster settles later -> host clears link_waiting, shows buttons again, and broadcasts so guest clears too.
	lobby.unnamed = false
	lobby.room_roster_settled.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Facade.deploy_panel_btn1(hmain).is_visible_in_tree()).override_failure_message(
		"Host button 1 must be visible again after roster settles").is_true()
	assert_str(Facade.deploy_panel_text(hmain)).not_contains("connection")
	assert_str(Facade.deploy_panel_text(gmain)).override_failure_message(
		"Guest must clear connection warning once host roster settles").not_contains("connection")
	assert_bool(bool((hmain.call("_build_coop_room_state") as Dictionary).get("link_waiting", false))).is_false()

	hmain.internet_lobby = old_lobby
	lobby.queue_free()


## 5. Room lost for good after a link-waiting refusal: a fresh private game's Roll off strip must
##    not inherit hidden/disabled buttons or the old warning.
func test_private_game_after_room_lost_for_good_allows_roll_off_button() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_ls5_h1", "HostPriv", tray)
	_add_unit(pair, 2, "u_ls5_p1", "PartnerPriv", tray)
	_add_unit(pair, 3, "u_ls5_ai1", "NachtPriv", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	# Lose link and press Unit placed -> link wait blocks the strip.
	hnet.connected = false
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)

	# Room is lost for good: clear room number / disconnect and open a private Roll off strip.
	hnet.table_number.leave_room()
	hnet.connected = false
	hmain.call("_solo_deploy_ui_hide")
	hmain.call("_solo_deploy_ui_show", "Roll off to decide deployment order.", "Roll off", Callable())
	await E2EBoot.settle(get_tree(), 4)

	var btn1: Button = Facade.deploy_panel_btn1(hmain)
	assert_bool(btn1.disabled).override_failure_message(
		"Roll off button in a fresh private game must not stay disabled after a lost room").is_false()
	assert_bool(btn1.is_visible_in_tree()).override_failure_message(
		"Roll off button in a fresh private game must be visible").is_true()
	assert_str(Facade.deploy_panel_text(hmain)).contains("Roll off")


## 6. Four-edge choice while the roster is open: all four edge buttons (including 3 and 4) are
##    blocked behind the warning, and settling the roster restores the edge prompt and all 4 buttons.
func test_four_edge_choice_blocks_all_four_edges_while_roster_open_and_restores_on_settle() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_ls6_h1", "HostEdge", tray)
	_add_unit(pair, 2, "u_ls6_p1", "PartnerEdge", tray)
	_add_unit(pair, 3, "u_ls6_ai1", "NachtEdge", tray)
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	var fsm := Facade.deploy_fsm(hmain)
	fsm["phase"] = "side"
	fsm["human_turn"] = false
	Facade.set_deploy_fsm(hmain, fsm)
	hmain.call("_solo_deploy_ui_show", "Pick your table edge.",
		"North", Callable(), "South", Callable(), false, "West", Callable(), "East", Callable())
	await E2EBoot.settle(get_tree(), 4)

	# Roster is open (unnamed peers): warning shows, edge label and ALL 4 buttons are hidden/blocked.
	lobby.unnamed = true
	hmain.call("_coop_try_close_stage")
	await E2EBoot.settle(get_tree(), 4)
	var btn1: Button = Facade.deploy_panel_btn1(hmain)
	var row: Control = btn1.get_parent() as Control
	assert_bool(row.visible).override_failure_message(
		"All four edge buttons (the whole button row) must be hidden while roster is open").is_false()

	# Roster settles -> edge prompt and all 4 buttons return cleanly even though human_turn is false.
	lobby.unnamed = false
	lobby.room_roster_settled.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(row.visible).override_failure_message(
		"All four edge buttons must become visible again once the roster settles").is_true()
	assert_str(Facade.deploy_panel_text(hmain)).override_failure_message(
		"Edge prompt text must still read 'Pick your table edge.' after roster settles").contains("Pick your table edge")

	hmain.internet_lobby = old_lobby
	lobby.queue_free()


## 7. Closing the last seat while holding a unit, then losing and rejoining with an unsettled
##    roster: wait_reason and deploy_prompt must keep the table reason (never the link warning).
func test_pending_close_with_held_unit_never_copies_link_warning_into_wait_reason() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_ls7_h1", "HostHold", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_ls7_p1", "PartnerHold", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_ls7_ai1", "NachtHold", tray)
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	await Facade.deploy_begin_side(hmain, "south", false)
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	await E2EBoot.settle(get_tree(), 4)

	# Put the stage into a table-owned wait (pending_advance = "close", held unit wait_reason).
	var fsm := Facade.deploy_fsm(hmain)
	fsm["pending_advance"] = "close"
	fsm["wait_reason"] = "Player 1 is moving a unit."
	Facade.set_deploy_fsm(hmain, fsm)
	hmain.call("_solo_deploy_ui_show", "Player 1 is moving a unit.", "", Callable())
	await E2EBoot.settle(get_tree(), 4)

	# Lose link, then rejoin while roster is still open -> retry must NOT overwrite wait_reason with link warning.
	hnet.connected = false
	hmain.call("_coop_try_close_stage")
	lobby.unnamed = true
	hnet.connected = true
	hmain.call("_coop_try_close_stage")
	await E2EBoot.settle(get_tree(), 4)

	var snap: Dictionary = hmain.call("_build_coop_room_state")
	assert_bool(bool(snap.get("link_waiting", false))).is_true()
	var fsm_out: Dictionary = snap.get("deploy_fsm", {})
	assert_str(str(fsm_out.get("wait_reason", ""))).override_failure_message(
		"Link wait must never overwrite table wait_reason").not_contains("connection")
	assert_str(str((snap.get("deploy_prompt", {}) as Dictionary).get("text", ""))).override_failure_message(
		"Link wait must never be copied into deploy_prompt during a pending close").not_contains("connection")

	hmain.internet_lobby = old_lobby
	lobby.queue_free()


## 8. Guest rejoins during play before the host's roster settles (so the join snapshot carries
##    link_waiting=true in PLAYING), then receives an Ambush arrival prompt: the link warning
##    belongs to deployment only, so both Ambush buttons stay visible and the placement succeeds.
func test_ambush_prompt_in_play_after_unsettled_rejoin_keeps_buttons_and_places_unit() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_ls8_h1", "HostPlay", Vector3(-0.35, 0.0, 0.35))
	var p_units := _add_unit(pair, 2, "u_ls8_pa", "PartnerAmbush", tray)
	_add_unit(pair, 3, "u_ls8_ai1", "NachtPlay", Vector3(0.0, 0.0, -0.45))
	for gu_v in [p_units["hmain"], p_units["gmain"]]:
		var gu := gu_v as GameUnit
		gu.unit_properties["special_rules"] = [{"name": "Ambush"}]
		gu.unit_properties["ambush_reserve"] = true
	var old_lobby: Node = hmain.internet_lobby
	var lobby := StubLobby.new()
	hmain.add_child(lobby)
	lobby.room_roster_settled.connect(Callable(hmain, "_coop_try_close_stage"))
	hmain.internet_lobby = lobby

	hmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	gmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	hmain.opr_army_manager.current_round = 2
	gmain.opr_army_manager.current_round = 2
	await E2EBoot.settle(get_tree(), 4)

	# Host re-creates room and guest rejoins before roster settles -> join snapshot sends link_waiting=true in PLAYING.
	lobby.unnamed = true
	hmain.call("_broadcast_coop_room_state", 42)
	await E2EBoot.settle(get_tree(), 4)
	# Roster settles in PLAYING (does not rebroadcast room state).
	lobby.unnamed = false
	lobby.room_roster_settled.emit()
	await E2EBoot.settle(get_tree(), 4)

	# Host asks the guest for its round-2 Ambush arrival.
	hmain.call("_coop_ambush_human_turn", 2, [p_units["hmain"]], hmain.get("_ambush_generation"),
		{"human_passed": {}, "last_placer": 0, "last": 0, "passed": {}})
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.deploy_panel_text(gmain)).override_failure_message(
		"Ambush prompt in play must show Ambush instructions, never the deployment link warning").contains("Ambush")
	assert_bool(Facade.deploy_panel_btn1(gmain).is_visible_in_tree()).override_failure_message(
		"Ambush Unit placed button must be visible during play").is_true()
	assert_bool(Facade.deploy_panel_btn2(gmain).is_visible_in_tree()).override_failure_message(
		"Ambush keep-waiting button must be visible during play").is_true()

	# Place the Ambush unit on the table far from the AI enemy and press Unit placed: the host takes the answer and writes it at both.
	var g_pa: GameUnit = p_units["gmain"]
	_move_both(pair, p_units, Vector3(0.0, 0.0, 0.45))
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(SoloController.unit_in_reserve(g_pa)).override_failure_message(
		"Ambush placement must go through when Unit placed is pressed").is_false()
	assert_int(int(g_pa.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	assert_bool(SoloController.unit_in_reserve(p_units["hmain"])).is_false()

	hmain.internet_lobby = old_lobby
	lobby.queue_free()
