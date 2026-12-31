extends GdUnitTestSuite
## Online co-op guided deployment step ownership, disconnect ordering, host Done scope, and Ready isolation:
## 1. Disconnecting the only busy player marks its seat away BEFORE session_busy_changed(false) fires,
##    and seat_is_settled emits seat_settled without bypassing guided deployment into PLAYING.
## 2. Host Done and Host Ready sign only for host's own seat + settled unoccupied seats — never for a
##    connected partner, never for a departed partner still in grace, and never while host link is down.
## 3. Step-scoped closes: each stage bumps step, clears closes, syncs step/closes in room state, and
##    rejects stale-step close entries.
## 4. Guide entry clears existing Ready votes silently; guest Ready is suppressed locally and refused
##    silently on the host without producing "Press Ready again".
## 5. start_game_networked(from_guide) returns bool: refuses non-guide calls while guide runs, refuses
##    when a seat is away or a seated unit stays on tray, and returns true only when play actually starts.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var connected := true
	var hold_outbound := false
	var held_outbound: Array = []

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

	func flush_outbound() -> void:
		hold_outbound = false
		var pending := held_outbound.duplicate()
		held_outbound.clear()
		for item in pending:
			var raw: Variant = peers_by_id.get(int(item["pid"]))
			if is_instance_valid(raw) and (raw as WiredNet).connected:
				(raw as WiredNet)._on_raw_command(my_peer, item["frame"])

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		sent.append({"t": type, "p": payload, "to": target_peer})
		_command_seq += 1
		var frame: PackedByteArray = MPCommand.encode(type, _command_seq, payload, number_for(type, payload))
		for pid in peers_by_id:
			if pid == my_peer or (target_peer != 0 and pid != target_peer):
				continue
			if hold_outbound:
				held_outbound.append({"pid": pid, "frame": frame})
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
var _next_net_id := 8100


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
			m.opr_army_manager.armies[seat] = a
		SoloHarness.start(m, [3], n.my_slot)
		m.solo_coop_table = true
		Facade.set_human_deploy(m)
		m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	return {"hrun": hrun, "grun": grun, "hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet}


func _add_unit(pair: Dictionary, seat: int, uid: String, title: String, pos: Vector3, rules: Array = []) -> Dictionary:
	var nid := _next_net_id
	_next_net_id += 1
	var nodes := {}
	for k in ["hmain", "gmain"]:
		var m: Node = pair[k]
		var gu := E2EBoot.make_unit(m, seat, title, [pos])
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = seat
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["special_rules"] = rules.duplicate()
		gu.unit_properties["game_system"] = "gf"
		gu.unit_properties["faction_folder"] = "battle_brothers"
		m.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		mi.node.set_meta("network_id", nid)
		if m.object_manager != null and mi.node.get_parent() != m.object_manager:
			mi.node.reparent(m.object_manager)
		nodes[k] = mi.node
	return nodes


func _move_both(pair: Dictionary, nodes: Dictionary, pos: Vector3) -> void:
	for k in ["hmain", "gmain"]:
		(nodes[k] as Node3D).global_position = pos


func _settle(pair: Dictionary, frames := 6) -> void:
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(frames)
	await (pair["grun"] as GdUnitSceneRunner).simulate_frames(frames)


## 1. Disconnecting the only busy player marks its seat away BEFORE session_busy_changed(false) fires,
##    and seat_is_settled emits seat_settled without bypassing guided deployment.
func test_disconnect_marks_seat_away_before_busy_clears_and_seat_settled_emits() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	var _p1 := _add_unit(pair, 2, "u_p1", "PartnerUnit", Vector3(0.3, 0.0, 0.3))
	var _ai1 := _add_unit(pair, 3, "u_ai1", "AIUnit", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle(pair)
	Facade.set_human_deploy(hmain)

	Facade.set_remote_peer_busy(hnet, 42, true)
	assert_bool(hnet.is_any_remote_peer_busy()).is_true()

	var away_at_idle := []
	hnet.session_busy_changed.connect(func(busy: bool) -> void:
		if not busy:
			away_at_idle.append(hnet.seats_away.has(2)))
	Facade.peer_disconnected(hnet, 42)
	assert_array(away_at_idle).override_failure_message(
		"seats_away must already hold seat 2 when session_busy_changed(false) fires on disconnect").is_equal([true])

	var settled_slots := []
	if hnet.has_signal("seat_settled"):
		hnet.seat_settled.connect(func(s: int) -> void: settled_slots.append(s))
	# Even if host voted Ready earlier, settling during guided deployment must emit seat_settled and NOT bypass the guide.
	hnet.set_local_ready(true)
	hnet.seat_is_settled(2)
	await _settle(pair)
	assert_array(settled_slots).override_failure_message(
		"seat_is_settled must emit seat_settled(2)").is_equal([2])
	assert_int(int(hmain.opr_army_manager.game_phase)).override_failure_message(
		"seat_is_settled must not bypass guided deployment into PLAYING").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_object(h1["hmain"]).is_not_null()


## 2. Host Done / Host Ready never signs for a connected partner, never signs during an outage,
##    never signs for a departed seat still in grace, and signs settled unoccupied seats once grace ends.
func test_host_done_and_ready_scope_respects_partner_outage_and_grace() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_p1", "PartnerUnit", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_ai1", "AIUnit", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle(pair)
	Facade.set_human_deploy(hmain)

	# Outage: host link drops with known table -> Done refuses and records ZERO closes.
	hnet.connected = false
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle(pair)
	assert_str(Facade.toast_text(hmain)).contains("connection")
	assert_bool(Facade.seat_has_close(hmain, 1)).override_failure_message(
		"Host Done during outage must not record even host's own seat").is_false()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	# Link back, partner connected: Host Done & Host Ready sign ONLY seat 1, never seat 2.
	hnet.connected = true
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle(pair)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).override_failure_message(
		"Host Done must never sign for a connected partner").is_false()
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	Facade.start_game_pressed(hmain)
	await _settle(pair)
	assert_bool(Facade.seat_has_close(hmain, 2)).override_failure_message(
		"Host Ready during guide must never sign for a connected partner").is_false()

	# Partner disconnects (grace open in seats_away): Host Done still must NOT sign seat 2.
	Facade.peer_disconnected(hnet, 42)
	assert_bool(hnet.seats_away.has(2)).is_true()
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle(pair)
	assert_bool(Facade.seat_has_close(hmain, 2)).override_failure_message(
		"Host Done must not sign seat 2 while partner is still in seats_away grace").is_false()

	# Partner grace settles -> Host Done now signs settled unoccupied seat 2 and closes stage.
	hnet.seat_is_settled(2)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("done")


## 3. Step-scoped closes: entering Scout bumps step, clears closes, syncs step/closes to partner,
##    and old-step closes do not count on the new step.
func test_step_scoped_closes_bump_and_clear_on_scout_transition() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_h1", "HostMain", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_p1", "PartnerMain", Vector3(0.3, 0.0, 0.3))
	var hscout := _add_unit(pair, 1, "u_hs", "HostScout", tray, ["Scout"])
	_add_unit(pair, 3, "u_ai1", "AIUnit", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle(pair)
	Facade.set_human_deploy(hmain)

	var main_step := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(main_step).override_failure_message("Main stage must have step > 0").is_greater(0)
	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	await _settle(pair)
	assert_int(int(Facade.deploy_fsm(gmain).get("step", 0))).is_equal(main_step)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()

	# Close seat 2 -> transitions into scout, bumps step, clears closes!
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("scout")
	var scout_step := int(Facade.deploy_fsm(hmain).get("step", 0))
	assert_int(scout_step).override_failure_message("Scout stage must bump step").is_greater(main_step)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_false()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()

	# Injecting a stale-step close must NOT satisfy seat_has_close on scout_step.
	var fsm := Facade.deploy_fsm(hmain)
	fsm["closes"] = {1: main_step}
	Facade.set_deploy_fsm(hmain, fsm)
	assert_bool(Facade.seat_has_close(hmain, 1)).override_failure_message(
		"Stale-step close entry must not satisfy current scout step").is_false()
	_move_both(pair, hscout, Vector3(-0.3, 0.0, 0.3))


## 4. Guide entry clears prior Ready votes silently; guest Ready is suppressed locally and refused
##    silently at the host without "Press Ready again".
func test_ready_cleared_at_guide_entry_and_suppressed_silently_during_guide() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	_add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_p1", "PartnerUnit", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_ai1", "AIUnit", Vector3(0.0, 0.0, -0.3))

	# Pre-guide Ready vote on host is cleared when Deploy starts the guide, with no "Press Ready again".
	hnet.set_local_ready(true)
	assert_bool(hnet.is_local_ready()).is_true()
	Facade.start_deploy_pressed(hmain)
	await _settle(pair)
	assert_bool(hnet.is_local_ready()).override_failure_message(
		"Guide entry must clear prior Ready votes").is_false()
	assert_str(Facade.ready_asked_again(hmain)).is_empty()
	assert_str(Facade.ready_asked_again(gmain)).is_empty()

	# Guest pressing Ready during guided deployment is suppressed locally (no wire Ready sent).
	gnet.sent.clear()
	Facade.clear_toast(gmain)
	Facade.start_game_pressed(gmain)
	await _settle(pair)
	assert_bool(gnet.is_local_ready()).override_failure_message(
		"Guest Ready must be suppressed locally during guided deployment").is_false()
	var ready_rpcs := gnet.sent.filter(func(f): return f["t"] == "rpc" and f["p"].get("m") == "_rpc_report_ready")
	assert_array(ready_rpcs).is_empty()

	# Even if a guest sends _rpc_report_ready(true) directly over the wire, host rejects & takes it back silently.
	gnet.set_local_ready(true)
	await _settle(pair)
	assert_bool(gnet.is_local_ready()).override_failure_message(
		"Host must refuse and take back guest Ready while guide runs").is_false()
	assert_str(Facade.ready_asked_again(gmain)).override_failure_message(
		"Taken-back Ready during guide must stay silent without 'Press Ready again'").is_empty()


## 5. start_game_networked(from_guide) returns bool: refuses non-guide calls during guide, refuses
##    when seats_away or tray units block start, and returns true only when play actually begins.
func test_start_game_networked_returns_bool_and_respects_guide_and_blockers() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	var p1 := _add_unit(pair, 2, "u_p1", "PartnerUnit", tray)
	_add_unit(pair, 3, "u_ai1", "AIUnit", Vector3(0.0, 0.0, -0.3))
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle(pair)
	Facade.set_human_deploy(hmain)

	# Non-guide call refused while guide runs.
	assert_bool(Facade.start_game_networked(hnet, false)).override_failure_message(
		"start_game_networked(false) must return false while guide runs").is_false()
	assert_int(int(hmain.opr_army_manager.game_phase)).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	# Guide call refused while partner's unit is still on tray.
	assert_bool(Facade.start_game_networked(hnet, true)).override_failure_message(
		"start_game_networked(true) must return false while a seated unit is on tray").is_false()
	assert_int(int(hmain.opr_army_manager.game_phase)).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	# Place partner unit, mark seat 2 away -> still refused.
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	hnet.seats_away[2] = Time.get_ticks_msec()
	assert_bool(Facade.start_game_networked(hnet, true)).override_failure_message(
		"start_game_networked(true) must return false while a seat is in seats_away").is_false()

	# Clear seats_away -> start_game_networked(true) succeeds, returns true, both tables flip to PLAYING.
	hnet.seats_away.erase(2)
	assert_bool(Facade.start_game_networked(hnet, true)).override_failure_message(
		"start_game_networked(true) must return true once unblocked").is_true()
	await _settle(pair)
	assert_int(int(hmain.opr_army_manager.game_phase)).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(int(gmain.opr_army_manager.game_phase)).is_equal(OPRArmyManager.GamePhase.PLAYING)


## 6. Same-table full-state recovery that drops a held Ready refusal still forgets the guest's
##    local Ready flag, "Cancel Ready" button text, and "Waiting for other player..." readout
##    when the accompanying room state carries a running guide.
func test_same_table_recovery_dropping_ready_refusal_forgets_guest_local_ready() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	_add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_p1", "PartnerUnit", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_ai1", "AIUnit", Vector3(0.0, 0.0, -0.3))

	# Start guided deployment on host so both tables run the guide.
	var card := Facade.open_invite_card(gmain)
	Facade.start_deploy_pressed(hmain)
	await _settle(pair)

	# Hold host outbound frames while guest sends Ready + requests the full table before refusal returns.
	hnet.hold_outbound = true
	gnet.set_local_ready(true)
	Facade.refresh_phase_ui(gmain)
	Facade.refresh_invite_card(card)
	assert_bool(gnet.is_local_ready()).is_true()
	assert_str(Facade.start_game_button_text(gmain)).is_equal("Cancel Ready")
	assert_str(Facade.game_phase_status_text(gmain)).contains("Waiting for other player")
	assert_str(Facade.invite_card_ready_button(card).text).is_equal("Cancel Ready")
	assert_str(Facade.invite_card_player_tag(card, 42)).is_equal("Ready")

	# Guest asks for the full table (sets table_is_owed -> held refusal is dropped on same-table reply).
	gnet.ask_for_the_table()
	await _settle(pair)
	hnet.flush_outbound()
	await _settle(pair)

	assert_bool(gnet.is_local_ready()).override_failure_message(
		"Room state with running guide must forget guest local Ready after dropped refusal").is_false()
	assert_str(Facade.start_game_button_text(gmain)).override_failure_message(
		"Guest button must revert from Cancel Ready back to Ready").is_equal("Ready")
	assert_str(Facade.game_phase_status_text(gmain)).not_contains("Waiting for other player")
	assert_str(Facade.invite_card_ready_button(card).text).override_failure_message(
		"Guest invite card button must revert to Ready after dropped refusal").is_equal("Ready")
	assert_str(Facade.invite_card_player_tag(card, 42)).override_failure_message(
		"Guest invite card tag must revert to Not ready after dropped refusal").is_equal("Not ready")
	assert_str(Facade.ready_asked_again(gmain)).is_empty()


## 7. An earlier "Press Ready again" hint recorded before guided deployment starts is cleared on
##    both guest and host once the host starts guided deployment.
func test_prior_press_ready_again_hint_is_cleared_when_guide_starts() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	_add_unit(pair, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.3))
	_add_unit(pair, 2, "u_p1", "PartnerUnit", Vector3(0.3, 0.0, 0.3))
	_add_unit(pair, 3, "u_p3", "ThirdArmyUnit", Vector3(0.0, 0.0, -0.3))

	# Hand-placed online table with no AI seat yet: guest readies from the open invite card, host unready.
	hmain.solo_ai_slots.clear()
	hmain.solo_coop_table = false
	gmain.solo_ai_slots.clear()
	gmain.solo_coop_table = false
	var card := Facade.open_invite_card(gmain)
	Facade.invite_card_ready_button(card).pressed.emit()
	await _settle(pair)
	assert_bool(gnet.is_local_ready()).is_true()
	assert_str(Facade.invite_card_ready_button(card).text).is_equal("Cancel Ready")
	assert_str(Facade.invite_card_player_tag(card, 42)).is_equal("Ready")

	# Host assigns the unoccupied third army to the computer -> takes guest Ready back BEFORE guide starts.
	Facade.toggle_ai_seat(hmain, 3, true)
	await _settle(pair)
	assert_str(Facade.ready_asked_again(gmain)).override_failure_message(
		"Pre-guide AI seat change should produce 'Press Ready again' on guest").contains("Press Ready again")
	assert_str(Facade.game_phase_status_text(gmain)).contains("Press Ready again")

	# Host starts guided deployment -> guest and host both clear the old hint, Ready state, and invite card.
	Facade.start_deploy_pressed(hmain)
	await _settle(pair)
	assert_str(Facade.ready_asked_again(gmain)).override_failure_message(
		"Starting guided deployment must clear prior 'Press Ready again' hint on guest").is_empty()
	assert_str(Facade.game_phase_status_text(gmain)).not_contains("Press Ready again")
	assert_str(Facade.ready_asked_again(hmain)).is_empty()
	assert_bool(hnet.is_local_ready()).is_false()
	assert_bool(gnet.is_local_ready()).is_false()
	assert_str(Facade.start_game_button_text(hmain)).is_equal("Ready")
	assert_str(Facade.start_game_button_text(gmain)).is_equal("Ready")
	assert_str(Facade.invite_card_ready_button(card).text).override_failure_message(
		"Guest invite card button must revert to Ready once guide starts").is_equal("Ready")
	assert_str(Facade.invite_card_player_tag(card, 42)).override_failure_message(
		"Guest invite card tag must revert to Not ready once guide starts").is_equal("Not ready")
