extends GdUnitTestSuite
## E2E — Online co-op deployment when a partner leaves (real viewport mouse/key events, real grace
## timeout, real token rejoin):
## 1. After return grace expires, the co-op host can pick up (real LMB press), drag (real mouse
##    motion), and place (real LMB release) the absent partner's units offered by the core for the
##    open step, logs once, and finishes deployment into PLAYING. No guide open = no takeover;
##    absent partner's Ambush and Scout+Ambush units stay in reserve (refused by real press);
##    PLAYING drags and activations remain locked.
## 2. Ambush phase 1 (defenders with 2 main units + 1 partner Scout): real press on set-aside Scout
##    refused, and pressing Unit placed never counts or locks the Scout in phase 1.
## 3. Partner returns via real token rejoin mid-drag: host's drag is cancelled, resting place is
##    restored on both tables, previews clear, and the partner's own real mouse drag + Unit placed
##    counts and finishes deployment.
## 4. Partner returns via real token rejoin while host holds real KEY_R (turn without lift) seen by
##    a watcher: host's held turn ends and the watcher snaps back to resting facing with preview gone.
## 5. Break shorter than return grace gives no drag right (real LMB press refused); two-human table
##    without a computer keeps absent partner locked; enemy Push drag survives a slot refresh.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")
const PARTNER_TOKEN := "tok_coop_partner_510"


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var _remote_sender := 0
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

	func _get_sender() -> int:
		return _remote_sender

	func _validate_rpc_ready(_ctx := "") -> bool:
		return connected

	func _object_manager() -> Node:
		return get_parent().get_node_or_null("ObjectManager") if get_parent() != null else null

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		if not connected:
			return
		for pid in peers_by_id:
			if int(pid) == my_peer or (target_peer != 0 and int(pid) != target_peer):
				continue
			var raw: Variant = peers_by_id[pid]
			if not is_instance_valid(raw):
				continue
			var dst: WiredNet = raw
			if dst.connected and dst.has_method(method):
				var prev := dst._remote_sender
				dst._remote_sender = my_peer
				dst.callv(method, args.duplicate(true))
				dst._remote_sender = prev

	func _remote_call_unreliable(method: String, args: Array = [], target_peer: int = 0) -> void:
		_remote_call(method, args, target_peer)

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		sent.append({"t": type, "p": payload, "to": target_peer})
		_command_seq += 1
		var frame: PackedByteArray = MPCommand.encode(type, _command_seq, payload, number_for(type, payload))
		for pid in peers_by_id:
			if int(pid) == my_peer or (target_peer != 0 and int(pid) != target_peer):
				continue
			var raw: Variant = peers_by_id[pid]
			if not is_instance_valid(raw):
				continue
			var dst: WiredNet = raw
			if dst.connected:
				dst._on_raw_command(my_peer, frame)
		return true

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass


var _root_before: Array = []
var _tables: Array = []
var _next_nid := 9600


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_nid = 9600
	Facade.clear_push_pick()
	ActionReservation.reset()
	SoloController.deploy_sides = {}
	SoloController.ai_deploy_edge = ""
	SoloController.mission_roles = {}
	SoloController.mission_reset("end", {})


func after_test() -> void:
	Facade.clear_push_pick()
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			Facade.restore_net(t["main"], t["real_net"])
		if is_instance_valid(t["net"]):
			t["net"].queue_free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.deploy_sides = {}
	SoloController.ai_deploy_edge = ""
	SoloController.mission_roles = {}
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_room(coop := true, with_watcher := false) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var gmain: Node = grun.scene()
	await hrun.simulate_frames(4)
	await grun.simulate_frames(4)
	var wmain: Node = null
	var wnet: WiredNet = null
	var wreal: Node = null
	if with_watcher:
		var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		wmain = wrun.scene()
		await wrun.simulate_frames(4)
		wreal = wmain.network_manager

	var hreal: Node = hmain.network_manager
	var greal: Node = gmain.network_manager
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	hmain.add_child(hnet)
	gmain.add_child(gnet)
	hnet.is_host = true
	hnet.my_peer = 1
	hnet.my_slot = 1
	hnet.connected_peers.assign([42, 77] if with_watcher else [42])
	hnet.validated_peers = {42: true, 77: true} if with_watcher else {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2, 77: 4} if with_watcher else {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42, 4: 77} if with_watcher else {1: 1, 2: 42}
	hnet.token_to_slot = {"tok_host": 1, PARTNER_TOKEN: 2}
	hnet.table_number.open_room()
	gnet.is_host = false
	gnet.my_peer = 42
	gnet.my_slot = 2
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	var peers := {1: hnet, 42: gnet}
	if with_watcher:
		wnet = WiredNet.new()
		wmain.add_child(wnet)
		wnet.is_host = false
		wnet.my_peer = 77
		wnet.my_slot = 4
		wnet.peer_to_slot = hnet.peer_to_slot.duplicate()
		wnet.slot_to_peer = hnet.slot_to_peer.duplicate()
		wnet.table_number.take_over(hnet.table_number.wire())
		peers[77] = wnet
	hnet.peers_by_id = peers
	gnet.peers_by_id = peers
	if wnet != null:
		wnet.peers_by_id = peers

	Facade.swap_net(hmain, hnet)
	Facade.swap_net(gmain, gnet)
	if wmain != null:
		Facade.swap_net(wmain, wnet)

	var all_mains: Array = [hmain, gmain]
	if wmain != null:
		all_mains.append(wmain)
	for main: Node in all_mains:
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		main.opr_army_manager.current_round = 1
		if coop:
			main.solo_ai_slots = {3: true}
			main.solo_coop_table = true
		else:
			main.solo_ai_slots = {}
			main.solo_coop_table = false
		SoloHarness.instant(main)
		SoloHarness.fast(main)
		SoloHarness.auto_saves(main)
		SoloHarness.lesson_paused(main)
	if coop:
		SoloHarness.start(hmain, [3], 1)
		hmain.solo_coop_table = true

	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	if wmain != null:
		_tables.append({"main": wmain, "net": wnet, "real_net": wreal})
	return {"hmain": hmain, "gmain": gmain, "wmain": wmain, "hnet": hnet, "gnet": gnet, "wnet": wnet, "mains": all_mains}


func _unit(main: Node, pid: int, uid: String, uname: String, pos: Vector3, nid: int,
		rules: Array = [], extra_positions: Array = [], base_mm: int = 32) -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_id = uid
	gu.unit_properties = {
		"unit_id": uid, "name": uname, "player_id": pid, "game_system": "gf",
		"special_rules": rules.duplicate(), "base_size_round": base_mm,
	}
	var all_pos: Array = [pos]
	all_pos.append_array(extra_positions)
	for i in all_pos.size():
		var p: Vector3 = all_pos[i]
		var node := StaticBody3D.new()
		node.name = "%s_%d" % [uid, i]
		var col := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.04
		cyl.height = 0.08
		col.shape = cyl
		col.position = Vector3(0.0, 0.04, 0.0)
		node.add_child(col)
		main.object_manager.add_child(node)
		node.add_to_group("selectable")
		node.add_to_group("opr_unit")
		node.global_position = p
		node.set_meta("network_id", nid + i)
		node.set_meta("opr_unit_id", uid)
		node.set_meta("opr_player_id", pid)
		node.set_meta("game_unit", gu)
		var mi := ModelInstance.new()
		mi.unit = gu
		mi.node = node
		mi.is_alive = true
		mi.model_index = i
		mi.import_position = p
		node.set_meta("model_instance", mi)
		node.set_meta("model_index", i)
		gu.models.append(mi)
	main.opr_army_manager.game_units[uid] = gu
	return gu


func _mirror_unit(room: Dictionary, pid: int, uid: String, uname: String, pos: Vector3,
		rules: Array = [], extra_positions: Array = [], base_mm: int = 32) -> Dictionary:
	var nid := _next_nid + 1
	_next_nid += 1 + extra_positions.size()
	var out := {
		"h": _unit(room["hmain"], pid, uid, uname, pos, nid, rules, extra_positions, base_mm),
		"g": _unit(room["gmain"], pid, uid, uname, pos, nid, rules, extra_positions, base_mm),
		"nid": nid,
	}
	if room["wmain"] != null:
		out["w"] = _unit(room["wmain"], pid, uid, uname, pos, nid, rules, extra_positions, base_mm)
	return out


func _wait_grace_timeout(hnet: WiredNet, seat: int, max_ms := 1500) -> void:
	var deadline := Time.get_ticks_msec() + max_ms
	while hnet.seats_away.has(seat) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 3)


func _press_model(room: Dictionary, acting: Node, node: Node3D) -> bool:
	var cam := Facade.focus_table_for_input(acting, room["mains"], node.global_position)
	await E2EBoot.settle(get_tree(), 2)
	var vp := acting.get_viewport()
	var sp := cam.unproject_position(node.global_position + Vector3(0.0, 0.04, 0.0))
	E2EBoot.click_canvas(vp, sp, true)
	await E2EBoot.settle(get_tree(), 2)
	return Facade.is_dragging(acting)


func _release_mouse(acting: Node, target_world: Vector3) -> void:
	var cam := acting.get_viewport().get_camera_3d()
	var vp := acting.get_viewport()
	var sp := cam.unproject_position(target_world)
	E2EBoot.click_canvas(vp, sp, false)
	await E2EBoot.settle(get_tree(), 3)


func _drag_model_to(room: Dictionary, acting: Node, node: Node3D, target_world: Vector3) -> bool:
	var mid := (node.global_position + target_world) * 0.5
	var cam := Facade.focus_table_for_input(acting, room["mains"], mid)
	await E2EBoot.settle(get_tree(), 2)
	var vp := acting.get_viewport()
	var p0 := cam.unproject_position(node.global_position + Vector3(0.0, 0.04, 0.0))
	var p1 := cam.unproject_position(target_world)
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	if not Facade.is_dragging(acting):
		E2EBoot.click_canvas(vp, p0, false)
		await E2EBoot.settle(get_tree(), 2)
		return false
	E2EBoot.motion_canvas(vp, p1, p1 - p0, MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 3)
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 3)
	return true


func test_host_places_absent_partner_core_step_units_keeps_ambush_in_reserve_and_finishes() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var u_host := _mirror_unit(room, 1, "u_host", "HostGuard", Vector3(-0.15, 0.0, 0.90))
	var u_partner := _mirror_unit(room, 2, "u_partner", "PartnerSquad", Vector3(0.05, 0.0, 0.90))
	var u_partner_done := _mirror_unit(room, 2, "u_partner_done", "PartnerEarlier", Vector3(-0.35, 0.0, 0.45))
	var u_partner_scout := _mirror_unit(room, 2, "u_partner_scout", "PartnerScout", Vector3(0.25, 0.0, 0.90), ["Scout"])
	var u_partner_ambush := _mirror_unit(room, 2, "u_partner_ambush", "PartnerAmbush", Vector3(0.45, 0.0, 0.90), ["Ambush"])
	var u_partner_sa := _mirror_unit(room, 2, "u_partner_sa", "PartnerScoutAmbush", Vector3(0.65, 0.0, 0.90), ["Scout", "Ambush"])
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	# Before any guide step is open, partner leaves and grace times out -> NO guide = NO takeover.
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.08)
	await _wait_grace_timeout(hnet, 2)
	assert_bool(await _press_model(room, hmain, u_partner["h"].models[0].node)).override_failure_message(
		"without an open guide step, real mouse press must not pick up absent partner's models").is_false()
	await _release_mouse(hmain, u_partner["h"].models[0].node.global_position)

	# Start guided deployment: core sets Ambush & Scout+Ambush in reserve and Scout aside for Scout step.
	Facade.clear_log(hmain)
	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.set_human_placed(hmain, "u_partner_done")

	# Refused by real LMB press during main: already-placed, Scout, Ambush, Scout+Ambush.
	for pair_ref in [
		[u_partner_done, "already placed in an earlier step"],
		[u_partner_scout, "set-aside Scout during main"],
		[u_partner_ambush, "absent partner's Ambush unit in reserve"],
		[u_partner_sa, "absent partner's Scout+Ambush unit in reserve"],
	]:
		var nd: Node3D = pair_ref[0]["h"].models[0].node
		assert_bool(await _press_model(room, hmain, nd)).override_failure_message(
			"host must NOT pick up %s" % str(pair_ref[1])).is_false()
		await _release_mouse(hmain, nd.global_position)

	# Real LMB press + drag + release places absent partner's ordinary main unit in the zone.
	assert_bool(await _drag_model_to(room, hmain, u_partner["h"].models[0].node, Vector3(0.05, 0.0, 0.45))).override_failure_message(
		"host must pick up and drop absent partner's open-step main unit after grace").is_true()

	# Battle log names takeover ONCE.
	var log_lines := Array(Facade.log_text(hmain).split("\n"))
	var takeover_count: int = log_lines.filter(func(l: Variant) -> bool: return "absent player" in str(l).to_lower()).size()
	assert_int(takeover_count).override_failure_message(
		"battle log must state once that the host places the absent player's army, got %d:\n%s" % [takeover_count, Facade.log_text(hmain)]).is_equal(1)

	# Host places own unit via real mouse drag and closes main -> enters Scout step.
	assert_bool(await _drag_model_to(room, hmain, u_host["h"].models[0].node, Vector3(-0.15, 0.0, 0.45))).is_true()
	var btn2 := Facade.deploy_panel_btn2(hmain)
	if btn2 != null and btn2.visible:
		btn2.pressed.emit()
	else:
		Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)

	# Scout step: Scout is offered by the core, while reserved Ambush & Scout+Ambush stay locked in reserve!
	assert_bool(await _press_model(room, hmain, u_partner["h"].models[0].node)).is_false()
	await _release_mouse(hmain, u_partner["h"].models[0].node.global_position)
	assert_bool(await _press_model(room, hmain, u_partner_sa["h"].models[0].node)).override_failure_message(
		"Scout+Ambush unit held in reserve is not in core scouts_set_aside and must stay locked").is_false()
	await _release_mouse(hmain, u_partner_sa["h"].models[0].node.global_position)
	assert_bool(await _drag_model_to(room, hmain, u_partner_scout["h"].models[0].node, Vector3(0.25, 0.0, 0.35))).override_failure_message(
		"host must pick up and drop absent partner's Scout during Scout step").is_true()

	var close_btn := Facade.deploy_panel_btn2(hmain) if Facade.deploy_panel_btn2(hmain) != null and Facade.deploy_panel_btn2(hmain).visible else Facade.deploy_panel_btn1(hmain)
	close_btn.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_partner_ambush["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_partner_sa["h"])).is_true()

	# In PLAYING, host can neither pick up nor activate absent partner's units.
	assert_bool(await _press_model(room, hmain, u_partner["h"].models[0].node)).is_false()
	await _release_mouse(hmain, u_partner["h"].models[0].node.global_position)
	assert_bool(Facade.activation_owner_refused(hmain, u_partner["h"].models[0].node)).is_true()


func test_ambush_phase_one_keeps_absent_partners_scout_set_aside_for_drag_and_count() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	_mirror_unit(room, 1, "u_amb_h1", "DefHost", Vector3(-0.20, 0.0, 0.90))
	var u_p_main := _mirror_unit(room, 2, "u_amb_p1", "DefPartnerMain", Vector3(0.0, 0.0, 0.90))
	var u_p_scout := _mirror_unit(room, 2, "u_amb_pscout", "DefPartnerScout", Vector3(0.20, 0.0, 0.90), ["Scout"])
	_mirror_unit(room, 3, "u_amb_ai1", "AtkAI1", Vector3(-0.10, 0.0, -0.90))
	_mirror_unit(room, 3, "u_amb_ai2", "AtkAI2", Vector3(0.10, 0.0, -0.90))

	await Facade.start_mission_deploy(hmain, "ambush", {"attacker": 3, "defender": 1}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)

	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.08)
	await _wait_grace_timeout(hnet, 2)

	# Real LMB press picks up partner's ordinary unit, refuses partner's set-aside Scout in Ambush phase 1.
	assert_bool(await _press_model(room, hmain, u_p_main["h"].models[0].node)).override_failure_message(
		"host must pick up absent partner's ordinary unit in Ambush phase 1").is_true()
	await _release_mouse(hmain, u_p_main["h"].models[0].node.global_position)
	assert_bool(await _press_model(room, hmain, u_p_scout["h"].models[0].node)).override_failure_message(
		"host must NOT pick up absent partner's set-aside Scout during Ambush phase 1").is_false()
	await _release_mouse(hmain, u_p_scout["h"].models[0].node.global_position)

	# Even if the Scout stands inside the defender zone, pressing Unit placed must NOT count or lock it in phase 1.
	u_p_scout["h"].models[0].node.global_position = Vector3(0.0, 0.0, 0.0)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	var fsm: Dictionary = Facade.deploy_fsm(hmain)
	assert_bool((fsm.get("human_placed", {}) as Dictionary).has("u_amb_pscout")).override_failure_message(
		"Ambush phase 1 Unit placed must not count or lock a set-aside Scout in human_placed").is_false()
	assert_int(int(fsm.get("phase_done", 0))).override_failure_message(
		"Ambush phase 1 must not count a set-aside Scout toward phase_done").is_equal(0)


func test_token_rejoin_mid_host_drag_cancels_drag_and_partner_drop_plus_press_finishes() -> void:
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var start_pos := Vector3(0.10, 0.0, 0.90)
	var drag_to := Vector3(0.10, 0.0, 0.45)
	_mirror_unit(room, 1, "u_host", "HostGuard", Vector3(-0.15, 0.0, 0.45))
	var u_partner := _mirror_unit(room, 2, "u_partner", "PartnerSquad", start_pos)
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.08)
	await _wait_grace_timeout(hnet, 2)

	var h_node: Node3D = u_partner["h"].models[0].node
	var w_node: Node3D = u_partner["w"].models[0].node

	# Host picks up partner's model via real LMB press + real mouse motion so watcher receives the live preview.
	var mid := (start_pos + drag_to) * 0.5
	var hcam := Facade.focus_table_for_input(hmain, room["mains"], mid)
	await E2EBoot.settle(get_tree(), 2)
	var vp := hmain.get_viewport()
	var p0 := hcam.unproject_position(start_pos + Vector3(0.0, 0.04, 0.0))
	var p1 := hcam.unproject_position(drag_to)
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(Facade.is_dragging(hmain)).is_true()
	E2EBoot.motion_canvas(vp, p1, p1 - p0, MOUSE_BUTTON_MASK_LEFT)
	for _i in 20:
		if w_node.global_position.distance_to(start_pos) > 0.05:
			break
		await get_tree().process_frame
	assert_float(w_node.global_position.distance_to(start_pos)).override_failure_message(
		"fixture: watcher did not receive live drag preview").is_greater(0.05)

	# Partner rejoins via real token rejoin on peer 43 while host still holds LMB!
	gnet.my_peer = 43
	gnet.connected = true
	hnet.peers_by_id.erase(42)
	hnet.peers_by_id[43] = gnet
	Facade.token_rejoin(hnet, 43, PARTNER_TOKEN)
	await E2EBoot.settle(get_tree(), 6)

	# Host releases the orphaned LMB (must be a no-op since drag was already cancelled).
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 2)

	assert_bool(Facade.is_dragging(hmain)).override_failure_message(
		"host drag must be cancelled the moment the partner returns by token rejoin").is_false()
	assert_vector(h_node.global_position).is_equal_approx(start_pos, Vector3(0.01, 0.01, 0.01))
	assert_vector(w_node.global_position).override_failure_message(
		"watcher must see partner model return to resting start immediately").is_equal_approx(start_pos, Vector3(0.01, 0.01, 0.01))
	assert_array(Facade.remote_preview_peers(wmain)).is_empty()
	assert_bool(await _press_model(room, hmain, h_node)).is_false()
	await _release_mouse(hmain, h_node.global_position)

	# Returned partner picks up and drops their own model via real mouse events, then presses Unit placed / Done.
	var g_rejoined_unit: GameUnit = gmain.opr_army_manager.get_game_unit_by_id("u_partner")
	assert_object(g_rejoined_unit).is_not_null()
	var g_rejoined_node: Node3D = g_rejoined_unit.models[0].node
	if g_rejoined_node.get_child_count() == 0:
		var col := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.04
		cyl.height = 0.08
		col.shape = cyl
		col.position = Vector3(0.0, 0.04, 0.0)
		g_rejoined_node.add_child(col)
	var partner_drop := Vector3(0.20, 0.0, 0.45)
	assert_bool(await _drag_model_to(room, gmain, g_rejoined_node, partner_drop)).override_failure_message(
		"returned partner must be able to drag and release their own model").is_true()
	await E2EBoot.settle(get_tree(), 4)
	assert_float(Vector2(h_node.global_position.x - partner_drop.x, h_node.global_position.z - partner_drop.z).length()).is_less(0.05)

	# Returned partner presses their deployment panel button (Done / Unit placed) and host finishes too -> PLAYING.
	var gbtn := Facade.deploy_panel_btn2(gmain) if Facade.deploy_panel_btn2(gmain) != null and Facade.deploy_panel_btn2(gmain).visible else Facade.deploy_panel_btn1(gmain)
	assert_object(gbtn).override_failure_message("returned partner must have an active deployment panel button").is_not_null()
	gbtn.pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	var hbtn := Facade.deploy_panel_btn2(hmain) if Facade.deploy_panel_btn2(hmain) != null and Facade.deploy_panel_btn2(hmain).visible else Facade.deploy_panel_btn1(hmain)
	if hbtn != null and hbtn.visible:
		hbtn.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"deployment must finish into PLAYING after returned partner drops and presses Done/Unit placed").is_equal(OPRArmyManager.GamePhase.PLAYING)


func test_token_rejoin_mid_host_held_turn_clears_watcher_preview_immediately() -> void:
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var wmain: Node = room["wmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var model_pos := Vector3(0.15, 0.0, 0.90)
	_mirror_unit(room, 1, "u_host", "HostGuard", Vector3(-0.15, 0.0, 0.45))
	var u_partner := _mirror_unit(room, 2, "u_partner", "PartnerSquad", model_pos)
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.08)
	await _wait_grace_timeout(hnet, 2)

	var h_node: Node3D = u_partner["h"].models[0].node
	var w_node: Node3D = u_partner["w"].models[0].node
	var rest_rot: float = h_node.rotation.y

	# Real LMB click (press + release without moving) selects partner's model without lifting it.
	var cam := Facade.focus_table_for_input(hmain, room["mains"], model_pos)
	await E2EBoot.settle(get_tree(), 2)
	var vp := hmain.get_viewport()
	var sp := cam.unproject_position(model_pos + Vector3(0.0, 0.04, 0.0))
	E2EBoot.click_canvas(vp, sp, true)
	await E2EBoot.settle(get_tree(), 1)
	E2EBoot.click_canvas(vp, sp, false)
	await E2EBoot.settle(get_tree(), 2)

	# Aim headless display pointer to the side and press real KEY_R so _process rotates and broadcasts preview.
	Facade.aim_headless_pointer_at(hmain, model_pos + Vector3(0.40, 0.0, 0.0))
	await E2EBoot.settle(get_tree(), 2)
	var key_r := InputEventKey.new()
	key_r.keycode = KEY_R
	key_r.physical_keycode = KEY_R
	key_r.pressed = true
	vp.push_input(key_r)
	for _i in 30:
		if absf(angle_difference(rest_rot, w_node.rotation.y)) > 0.2:
			break
		await get_tree().process_frame
	assert_bool(Facade.turn_is_held(hmain)).is_true()
	assert_float(absf(angle_difference(rest_rot, w_node.rotation.y))).override_failure_message(
		"fixture: watcher did not receive real held KEY_R turn preview").is_greater(0.2)

	# Partner rejoins via real token rejoin while KEY_R is still held (well before the 3 s lease).
	gnet.my_peer = 43
	gnet.connected = true
	hnet.peers_by_id.erase(42)
	hnet.peers_by_id[43] = gnet
	Facade.token_rejoin(hnet, 43, PARTNER_TOKEN)
	await E2EBoot.settle(get_tree(), 4)

	key_r.pressed = false
	vp.push_input(key_r)
	await E2EBoot.settle(get_tree(), 2)

	assert_bool(Facade.turn_is_held(hmain)).override_failure_message(
		"host held turn must end immediately on partner token rejoin").is_false()
	assert_float(absf(angle_difference(rest_rot, h_node.rotation.y))).is_less(0.02)
	assert_float(absf(angle_difference(rest_rot, w_node.rotation.y))).override_failure_message(
		"watcher must snap back to resting facing immediately on partner rejoin").is_less(0.02)
	assert_array(Facade.remote_preview_peers(wmain)).override_failure_message(
		"watcher must clear held-turn remote preview on partner rejoin").is_empty()


func test_short_break_two_human_room_and_enemy_push_during_slot_refresh() -> void:
	# 1. Disconnect within return grace: real LMB press refused, no takeover log.
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	_mirror_unit(room, 1, "u_host", "HostGuard", Vector3(-0.15, 0.0, 0.90))
	var u_partner := _mirror_unit(room, 2, "u_partner", "PartnerSquad", Vector3(0.15, 0.0, 0.90))
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))
	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)

	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 10.0)
	await E2EBoot.settle(get_tree(), 3)
	assert_bool(hnet.seats_away.has(2)).is_true()
	assert_bool(await _press_model(room, hmain, u_partner["h"].models[0].node)).override_failure_message(
		"real LMB press must be refused while partner is still within return grace").is_false()
	await _release_mouse(hmain, u_partner["h"].models[0].node.global_position)
	assert_bool("absent player" in Facade.log_text(hmain).to_lower()).is_false()

	# 2. Guard: an enemy Push drag started by real LMB press stays alive across a slot_table_synced refresh.
	await after_test()
	before_test()
	var room2 := await _boot_room(false)
	var hmain2: Node = room2["hmain"]
	var hnet2: WiredNet = room2["hnet"]
	var gnet2: WiredNet = room2["gnet"]
	_mirror_unit(room2, 1, "u_p1", "P1Unit", Vector3(0.0, 0.0, 0.4))
	var u_p2 := _mirror_unit(room2, 2, "u_p2", "P2Unit", Vector3(0.2, 0.0, -0.4))
	Facade.clear_log(hmain2)

	Facade.open_push_pick(u_p2["h"])
	assert_bool(await _press_model(room2, hmain2, u_p2["h"].models[0].node)).is_true()
	hnet2.slot_table_synced.emit()
	await E2EBoot.settle(get_tree(), 3)
	assert_bool(Facade.is_dragging(hmain2)).override_failure_message(
		"slot refresh must not cancel an active enemy Push drag").is_true()
	await _release_mouse(hmain2, u_p2["h"].models[0].node.global_position)
	Facade.clear_push_pick()

	# 3. Two-human room without a computer: even after grace times out, real LMB press stays refused.
	gnet2.connected = false
	Facade.disconnect_with_short_grace(hnet2, 42, 2, 0.08)
	await _wait_grace_timeout(hnet2, 2)
	assert_bool(await _press_model(room2, hmain2, u_p2["h"].models[0].node)).override_failure_message(
		"two-human table without computer must keep absent partner's models locked").is_false()
	await _release_mouse(hmain2, u_p2["h"].models[0].node.global_position)
	assert_bool("absent player" in Facade.log_text(hmain2).to_lower()).is_false()
