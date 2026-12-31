extends GdUnitTestSuite
## E2E — Online co-op R3b: per-seat deployment closing (`out_seats`), cross-seat Ambush safety,
## invalid-close refusal with zero side effects, Ready-as-close, departing partner unblock,
## pre-start Ambush reconciliation, host reconnect seat scope, and empty-FSM battle strips.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")


class WiredNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var owner_main: Node = null
	var peers_by_id: Dictionary = {}
	var _sender_override := 0

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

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

	func move_objects_batch_networked(batch: Array, _preview := false) -> void:
		if owner_main == null or owner_main.object_manager == null:
			return
		var id_to_node: Dictionary = owner_main.object_manager.pieces_by_number()
		var i := 0
		while i + 3 < batch.size():
			var node: Node3D = id_to_node.get(int(batch[i]))
			if node != null:
				node.global_position = Vector3(float(batch[i + 1]), float(batch[i + 2]), float(batch[i + 3]))
			i += 4

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass

	func rotate_objects_batch_networked(_batch: Array, _preview := false) -> void:
		pass

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id := 3100


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_net_id = 3100


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
			if t["main"].solo_controller != null:
				t["main"].solo_controller.network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_pair() -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var gmain: Node = grun.scene()
	await hrun.simulate_frames(4)
	var hreal: Node = hmain.network_manager
	var greal: Node = gmain.network_manager
	var hnet: WiredNet = auto_free(WiredNet.new())
	var gnet: WiredNet = auto_free(WiredNet.new())
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.owner_main = hmain
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.army_manager = hmain.opr_army_manager
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.owner_main = gmain
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.army_manager = gmain.opr_army_manager
	gnet.table_number.take_over(hnet.table_number.wire())
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	Facade.wire_net_signals(hmain, hnet)
	Facade.wire_net_signals(gmain, gnet)
	for entry in [[hmain, hnet], [gmain, gnet]]:
		var m: Node = entry[0]
		var n: WiredNet = entry[1]
		m.network_manager = n
		m.radial_menu_controller.network_manager = n
		m.object_manager._network_manager = n
		m.solo_coop_table = true
		m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		for pid in [1, 2, 3]:
			var a := OPRApiClient.OPRArmy.new()
			a.id = "army_%d" % pid
			a.name = "Army %d" % pid
			a.game_system = "gf"
			m.opr_army_manager.armies[pid] = a
		SoloHarness.start(m, [3], 1)
		m.solo_controller.network_manager = n
		Facade.set_fast_batch(m)
	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	return {"hrun": hrun, "hmain": hmain, "hnet": hnet, "grun": grun, "gmain": gmain, "gnet": gnet}


func _add_unit(pair: Dictionary, pid: int, uid: String, title: String, pos: Vector3,
		extra_rules: Array = [], model_count: int = 1) -> Dictionary:
	var out := {}
	var base_net := _next_net_id
	_next_net_id += model_count + 2
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
		var positions: Array = []
		for i in range(model_count):
			positions.append(pos + Vector3(0.03 * i, 0.0, 0.0))
		var gu := E2EBoot.make_unit(m, pid, title, positions)
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = pid
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["special_rules"] = extra_rules.duplicate()
		gu.unit_properties["game_system"] = "gf"
		gu.unit_properties["faction_folder"] = "battle_brothers"
		m.opr_army_manager.game_units[uid] = gu
		for i in range(gu.models.size()):
			var mi: ModelInstance = gu.models[i]
			mi.model_index = i
			mi.node.set_meta("network_id", base_net + i)
			if m.object_manager != null and mi.node.get_parent() != m.object_manager:
				mi.node.reparent(m.object_manager)
		out[key] = gu
	return out


func _move_both(pair: Dictionary, u: Dictionary, pos: Vector3) -> void:
	for key in ["hmain", "gmain"]:
		var gu: GameUnit = u[key]
		for i in range(gu.models.size()):
			(gu.models[i] as ModelInstance).node.global_position = pos + Vector3(0.03 * i, 0.0, 0.0)


func _settle_both(pair: Dictionary, frames: int = 4) -> void:
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(frames)
	await (pair["grun"] as GdUnitSceneRunner).simulate_frames(frames)


## 1. Per-seat close in BOTH orders: closing seat 1 first books/releases ONLY seat 1 and keeps
##    partner's dragged Ambush unit untouched until seat 2 closes (and vice versa).
func test_per_seat_close_works_in_both_orders_and_protects_other_seats_ambush() -> void:
	# Order A: Host (seat 1) closes first, Partner (seat 2) closes second.
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_h1", "HostTroop", tray)
	var p1 := _add_unit(pair, 2, "u_p1", "PartnerTroop", tray)
	var pamb := _add_unit(pair, 2, "u_pamb", "PartnerAmbush", tray, ["Ambush"])
	var _ai1 := _add_unit(pair, 3, "u_ai1", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, pamb, Vector3(0.3, 0.0, 0.3))   # partner dragged Ambush onto table, not closed yet

	assert_str(Facade.close_seat(hmain, 1)).is_empty()
	await _settle_both(pair)
	var fsm := Facade.deploy_fsm(hmain)
	assert_bool((fsm.get("out_seats", []) as Array).has(1)).is_true()
	assert_bool(bool(fsm.get("human_turn", false))).override_failure_message(
		"Stage must stay open while seat 2 has not closed").is_true()
	assert_bool((fsm.get("human_placed", {}) as Dictionary).has("u_h1")).is_true()
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).override_failure_message(
		"Host closing seat 1 must not prematurely release partner's dragged Ambush unit").is_true()

	_move_both(pair, p1, Vector3(0.1, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("done")
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).override_failure_message(
		"Partner closing seat 2 must release partner's on-board Ambush unit").is_false()
	assert_bool(SoloController.unit_in_reserve(pamb["gmain"])).override_failure_message(
		"Guest must also see partner's Ambush unit released").is_false()

	# Order B: Partner (seat 2) closes first, Host (seat 1) closes second.
	var pair2 := await _boot_pair()
	var hmain2: Node = pair2["hmain"]
	var h2 := _add_unit(pair2, 1, "u_h2", "HostTroop2", tray)
	var hamb2 := _add_unit(pair2, 1, "u_hamb2", "HostAmbush2", tray, ["Ambush"])
	var p2 := _add_unit(pair2, 2, "u_p2", "PartnerTroop2", tray)
	var _ai2 := _add_unit(pair2, 3, "u_ai2", "Nacht2", tray)
	await Facade.deploy_begin_side(hmain2, "south", false)
	await _settle_both(pair2)
	Facade.set_human_deploy(hmain2)

	_move_both(pair2, p2, Vector3(0.3, 0.0, 0.3))
	_move_both(pair2, hamb2, Vector3(-0.3, 0.0, 0.3))

	assert_str(Facade.close_seat(hmain2, 2)).is_empty()
	await _settle_both(pair2)
	var fsm2 := Facade.deploy_fsm(hmain2)
	assert_bool((fsm2.get("out_seats", []) as Array).has(2)).is_true()
	assert_bool(bool(fsm2.get("human_turn", false))).override_failure_message(
		"Stage must stay open while seat 1 has not closed").is_true()
	assert_bool(SoloController.unit_in_reserve(hamb2["hmain"])).override_failure_message(
		"Partner closing seat 2 must not prematurely release host's dragged Ambush unit").is_true()

	_move_both(pair2, h2, Vector3(-0.1, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain2, 1)).is_empty()
	await _settle_both(pair2)
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("done")
	assert_bool(SoloController.unit_in_reserve(hamb2["hmain"])).is_false()
	assert_bool(SoloController.unit_in_reserve(hamb2["gmain"])).is_false()


## 2. Invalid close on seat 1 OR seat 2 (tray unit or stacked unit) refuses naming the unit
##    and changes NOTHING: no booking, no Ambush release, no visibility broadcast, seat stays open.
func test_invalid_close_refuses_naming_unit_and_changes_nothing_for_either_seat() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_h1", "HostOnTray", tray)
	var hamb := _add_unit(pair, 1, "u_hamb", "HostAmbush", tray, ["Ambush"])
	var p1 := _add_unit(pair, 2, "u_p1", "PartnerOnTray", tray)
	var pamb := _add_unit(pair, 2, "u_pamb", "PartnerAmbush", tray, ["Ambush"])
	var _ai1 := _add_unit(pair, 3, "u_ai1", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	_move_both(pair, hamb, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, pamb, Vector3(0.3, 0.0, 0.3))
	hnet.sent.clear()
	Facade.clear_toast(hmain)

	# Seat 1 refused: HostOnTray still on tray
	var why1 := Facade.close_seat(hmain, 1)
	assert_str(why1).contains("HostOnTray")
	assert_str(Facade.toast_text(hmain)).contains("HostOnTray")
	assert_bool(SoloController.unit_in_reserve(hamb["hmain"])).is_true()
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_hamb")).is_false()
	assert_bool((Facade.deploy_fsm(hmain).get("out_seats", []) as Array).has(1)).is_false()

	# Seat 2 refused: PartnerOnTray still on tray (must NOT toast host!)
	Facade.clear_toast(hmain)
	var why2 := Facade.close_seat(hmain, 2)
	assert_str(why2).contains("PartnerOnTray")
	assert_str(Facade.toast_text(hmain)).is_empty()
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).is_true()
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_pamb")).is_false()
	assert_bool((Facade.deploy_fsm(hmain).get("out_seats", []) as Array).has(2)).is_false()

	# Stacked unit on seat 2: PartnerOnTray placed right on top of HostOnTray -> refused!
	_move_both(pair, h1, Vector3(-0.1, 0.0, 0.3))
	_move_both(pair, p1, Vector3(-0.1, 0.0, 0.3))
	var why_stack := Facade.close_seat(hmain, 2)
	assert_str(why_stack).is_not_empty()
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).is_true()
	assert_bool((Facade.deploy_fsm(hmain).get("out_seats", []) as Array).has(2)).is_false()


## 3. Host Done signs for host's own seat while partner is connected (never signs for a connected
##    partner); once partner places and closes (or departs and settles), the stage closes cleanly.
func test_host_done_in_online_room_checks_both_armies_and_closes_stage() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_h1", "HostDoneUnit", tray)
	var p1 := _add_unit(pair, 2, "u_p1", "PartnerStillOnTray", tray)
	var _ai1 := _add_unit(pair, 3, "u_ai1", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	# Host places its unit while partner is connected -> host Done books only seat 1, never seat 2.
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle_both(pair)
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_bool(Facade.seat_has_close(hmain, 2)).is_false()
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Partner tries to close with PartnerStillOnTray on tray -> refused naming it; once placed, closes!
	assert_str(Facade.close_seat(hmain, 2)).contains("PartnerStillOnTray")
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Stage must close once both connected seats have closed").is_equal("done")


## 4. Final pre-start defence: on-board Ambush units of either seat are reconciled before Round 1
##    while tray Ambush units stay in reserve.
func test_pre_start_ambush_reconcile_releases_on_board_and_keeps_tray_in_reserve() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var hamb_on := _add_unit(pair, 1, "u_hamb_on", "HostAmbushOn", Vector3(-0.3, 0.0, 0.3), ["Ambush"])
	var pamb_on := _add_unit(pair, 2, "u_pamb_on", "PartnerAmbushOn", Vector3(0.3, 0.0, 0.3), ["Ambush"])
	var pamb_tray := _add_unit(pair, 2, "u_pamb_tray", "PartnerAmbushTray", tray, ["Ambush"])
	(hamb_on["hmain"] as GameUnit).unit_properties["ambush_reserve"] = true
	(pamb_on["hmain"] as GameUnit).unit_properties["ambush_reserve"] = true
	(pamb_tray["hmain"] as GameUnit).unit_properties["ambush_reserve"] = true

	Facade.finish_online_ai_start(hmain)
	await _settle_both(pair)
	assert_bool(SoloController.unit_in_reserve(hamb_on["hmain"])).is_false()
	assert_bool(SoloController.unit_in_reserve(pamb_on["hmain"])).is_false()
	assert_bool(SoloController.unit_in_reserve(pamb_on["gmain"])).is_false()
	assert_bool(SoloController.unit_in_reserve(pamb_tray["hmain"])).override_failure_message(
		"Ambush unit still on tray must stay in reserve").is_true()


## 5. Phased missions (The Raid): host and partner each credit their own human seat via their own
##    strip's "Unit placed" button before the attack phase finishes.
func test_the_raid_phase_panel_counts_both_human_units_in_r3b1() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var inch := 0.0254
	var h1 := _add_unit(pair, 1, "u_r_h1", "RaidHost", tray)
	var p1 := _add_unit(pair, 2, "u_r_p1", "RaidPartner", tray)
	var ai1 := _add_unit(pair, 3, "u_r_ai1", "RaidDef1", tray)
	var ai2 := _add_unit(pair, 3, "u_r_ai2", "RaidDef2", tray)
	await Facade.start_mission_deploy(hmain, "the_raid", {"attacker": 1, "defender": 3}, "neg_z")
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)
	await _settle_both(pair)
	var fsm := Facade.deploy_fsm(hmain)
	assert_bool(fsm.has("phases")).override_failure_message("The Raid must use phased deployment").is_true()
	assert_int(int(fsm.get("phase_left", 0))).is_equal(2)
	# Place both human units legally inside edge_band_12; host credits only seat 1, partner credits seat 2.
	_move_both(pair, h1, Vector3(-20.0 * inch, 0.0, -20.0 * inch))
	_move_both(pair, p1, Vector3(20.0 * inch, 0.0, -20.0 * inch))
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await _settle_both(pair)
	assert_bool(Facade.deploy_fsm(hmain).has("phases")).override_failure_message(
		"Host Unit placed in The Raid must credit only seat 1 while connected partner still has a unit"
	).is_true()
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_r_h1")).is_true()
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_r_p1")).is_false()
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await _settle_both(pair)
	assert_bool(Facade.deploy_fsm(hmain).has("phases")).override_failure_message(
		"Partner Unit placed in The Raid must credit seat 2 and finish the attack phase"
	).is_false()
	assert_bool((ai1["hmain"] as GameUnit).models[0].node.global_position.x < 1.5).is_true()
	assert_bool((ai2["hmain"] as GameUnit).models[0].node.global_position.x < 1.5).override_failure_message(
		"Second Raid defender must deploy after both humans are credited").is_true()


## 6. After host seat 1 is booked while partner is away & settled with a tray unit (refused naming
##    it), placing the unit and retrying host Done closes the stage cleanly.
func test_refusal_followed_by_partner_departure_closes_on_host_retry() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_d_h1", "HostBooked", tray)
	var p1 := _add_unit(pair, 2, "u_d_p1", "PartnerLeft", tray)
	var _ai1 := _add_unit(pair, 3, "u_d_ai1", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)
	Facade.set_human_deploy(hmain)

	# Partner departs and settles while PartnerLeft is still on tray; host places legally and presses Done.
	hnet.connected_peers.erase(42)
	hnet.peer_to_slot.erase(42)
	hnet.slot_to_peer.erase(2)
	hnet.seats_away.erase(2)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle_both(pair)
	assert_str(Facade.toast_text(hmain)).contains("PartnerLeft")
	assert_bool(Facade.seat_has_close(hmain, 1)).is_true()
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Host places PartnerLeft for the settled unoccupied seat and retries Done -> stage closes.
	_move_both(pair, p1, Vector3(0.3, 0.0, 0.3))
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await _settle_both(pair)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Host retry after partner refusal and departure must close the stage").is_equal("done")


## 5. Host pressing during reconnect (`active == false`, `table_number.known() == true`) keeps
##    own seat scope (1), while one-screen co-op (`table_number.known() == false`) uses DEPLOY_ALL_SEATS.
func test_host_reconnect_keeps_own_seat_scope_and_one_screen_uses_all_seats() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredNet = pair["hnet"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(pair, 1, "u_h1", "HostReconnect", tray)
	var pamb := _add_unit(pair, 2, "u_pamb", "PartnerAmbushRec", tray, ["Ambush"])
	var _ai1 := _add_unit(pair, 3, "u_ai1", "Nacht1", tray)
	await Facade.deploy_begin_side(hmain, "south", false)
	await _settle_both(pair)

	# Simulate host transport briefly inactive while room table_number is still known
	hnet.active = false
	var seat := Facade.local_press_seat(hmain)
	assert_int(seat).override_failure_message(
		"Online room during reconnect must keep host's own seat, not DEPLOY_ALL_SEATS").is_equal(1)
	_move_both(pair, h1, Vector3(-0.3, 0.0, 0.3))
	_move_both(pair, pamb, Vector3(0.3, 0.0, 0.3))
	Facade.clear_toast(hmain)
	Facade.deploy_done_one_seat(hmain, seat)
	await _settle_both(pair)
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_h1")).override_failure_message(
		"Unit placed while host link is down must be refused without crediting any unit").is_false()
	assert_str(Facade.toast_text(hmain)).contains("Wait until the connection is back.")
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).override_failure_message(
		"Own-seat press during reconnect must not book or release partner's Ambush unit").is_true()

	# Once the link is back, own-seat press credits host's unit and still leaves partner's Ambush in reserve
	hnet.active = true
	Facade.deploy_done_one_seat(hmain, seat)
	await _settle_both(pair)
	assert_bool((Facade.deploy_fsm(hmain).get("human_placed", {}) as Dictionary).has("u_h1")).is_true()
	assert_bool(SoloController.unit_in_reserve(pamb["hmain"])).override_failure_message(
		"Own-seat press after reconnect must still keep partner's Ambush unit in reserve").is_true()

	# One-screen co-op (offline + room left -> table_number.known() == false) returns DEPLOY_ALL_SEATS
	hnet.active = false
	hnet.table_number.leave_room()
	assert_int(Facade.local_press_seat(hmain)).is_equal(Facade.all_seats(hmain))


## 6. Loaded battle (`_solo_deploy_fsm == {}`): showing any battle strip leaves `_solo_deploy_fsm`
##    completely empty so deployment-running checks still answer false.
func test_loaded_battle_strip_leaves_empty_deploy_fsm_untouched() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	Facade.reset_deploy_fsm(hmain)
	assert_bool(Facade.deploy_fsm(hmain).is_empty()).is_true()

	# Loaded battle: battle strip never populates empty _solo_deploy_fsm
	Facade.show_other_strip(hmain, "Reanimation: pick models", "Done")
	await _settle_both(pair)
	assert_bool(Facade.deploy_fsm(hmain).is_empty()).override_failure_message(
		"Showing a battle strip must never write into an empty _solo_deploy_fsm").is_true()
	# Un-guided deployment with a strip shown: army replace is not locked as a guided deployment
	hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	Facade.show_other_strip(hmain, "Split fire: pick target", "OK")
	await _settle_both(pair)
	assert_bool(Facade.deploy_fsm(hmain).is_empty()).is_true()
	assert_bool(Facade.army_replace_locked(hmain, 1)).override_failure_message(
		"An empty _solo_deploy_fsm with a strip shown must not be mistaken for a running deployment").is_false()
